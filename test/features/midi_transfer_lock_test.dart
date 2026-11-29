import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/midi/midi_message.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/flst_backup_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';
import 'package:signal_chain_flutter/protocols/zoom_ms_plus_protocol.dart';
import 'package:signal_chain_flutter/protocols/zoom_onboard_effect_manager.dart';

import '../core/zd2/flst_seq_parser_test.dart';
import '../core/zd2/zd2_parser_test.dart';
import '../helpers/mock_zoom_flash_device.dart';

void main() {
  const port = MidiPortDescriptor(
    id: 'zoom_ms60bp',
    name: 'ZOOM MS-60B+',
    manufacturer: 'Zoom Corporation',
    isInput: true,
    isOutput: true,
  );

  setUp(() {
    EffectCatalogRegistry.ensureInitialized();
  });

  tearDown(() {
    EffectCatalogRegistry.clearCustomEffects();
    EffectCatalogRegistry.clearInstalledCrossModelEffects();
  });

  Patch sampleEditablePatch() {
    return Patch(
      id: 'editable_1',
      name: 'Lock Test',
      deviceFamily: DeviceFamily.zoomMs60bPlus,
      programNumber: 0,
      slots: [
        EffectSlot(
          slotIndex: 0,
          effectId: '0x01000010',
          effectName: 'DYN Comp',
          isEnabled: true,
          parameters: const [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'sens',
                name: 'Sense',
                min: 0,
                max: 10,
                defaultValue: 5,
              ),
              currentValue: 5,
            ),
          ],
        ),
        EffectSlot(
          slotIndex: 1,
          effectId: '0x02000010',
          effectName: 'BassAutoWah',
          isEnabled: true,
          parameters: const [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'sens',
                name: 'Sense',
                min: 0,
                max: 10,
                defaultValue: 4,
              ),
              currentValue: 4,
            ),
          ],
        ),
      ],
    );
  }

  group('Unified Exclusive MIDI Transfer Lock', () {
    test(
      'rejects syncAllBankSlots and duplicate scanInstalledEffects while a 0x60 scan session is active, and suppresses PatchEditorController outgoing MIDI',
      () async {
        final log = AppDiagnosticsLog(mirrorToDebugPrint: false);
        final transport = MockMidiTransport(initialPorts: [port]);
        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          diagnosticsLog: log,
          effectDiscoveryTimeoutOverride: const Duration(milliseconds: 500),
          isTest: true,
        );
        final editor = PatchEditorController(
          transport: transport,
          connectionController: connection,
          initialPatch: sampleEditablePatch(),
          diagnosticsLog: log,
        );
        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await transport.dispose();
        });

        await connection.connect(
          port,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoDiscoverEffects: false,
          autoSyncBank: false,
        );
        expect(connection.isMidiTransferActive, isFalse);
        expect(connection.isDeviceBusy, isFalse);

        final flstBytes = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
                  installed: true,
                ),
              ],
            ),
          ],
        );

        // Hold the open-poll response on a Completer so the 0x60 session stays active
        final openGate = Completer<void>();
        bool sentChunk = false;
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 5 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x52,
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x00, 0x00]),
        );
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x60 &&
              req.data[5] == 0x20,
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x00]),
        );
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x60 &&
              req.data[5] == 0x05,
          (_) {
            // Do not auto-reply synchronously while openGate is incomplete;
            // we inject the reply manually when releasing openGate.
            if (!openGate.isCompleted) {
              // Return a stray poll echo which isZoomReply ignores!
              return ZoomFileTransferService.buildPollMessage();
            }
            if (!sentChunk) {
              sentChunk = true;
              return ZoomFileTransferService.encodeChunkResponseMessage(
                flstBytes,
              );
            }
            return ZoomFileTransferService.encodeChunkResponseMessage(
              Uint8List(0),
            );
          },
        );
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x60 &&
              (req.data[5] == 0x22 || req.data[5] == 0x21),
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x00]),
        );
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x60 &&
              req.data[5] == 0x29,
          (_) => ZoomFileTransferService.buildErrorReplyMessage(code: -1),
        );

        transport.clearSentMessages();

        // Start scanInstalledEffects (blocks awaiting open-poll response)
        final scanFuture = connection.scanInstalledEffects();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(connection.isMidiTransferActive, isTrue);
        expect(connection.isDeviceBusy, isTrue);

        final sentCountWhilePaused = transport.sentMessages.length;

        // 1. Concurrent syncAllBankSlots must be rejected without sending 0x46
        await connection.syncAllBankSlots(slotCount: 3);
        expect(connection.isSyncingBank, isFalse);
        expect(
          transport.sentMessages
              .skip(sentCountWhilePaused)
              .where((m) => m.isSysEx && m.data.length >= 5 && m.data[4] == 0x46),
          isEmpty,
        );

        // 2. Concurrent scanInstalledEffects must be rejected immediately
        final duplicateScan = await connection.scanInstalledEffects();
        expect(duplicateScan.success, isFalse);

        // 3. PatchEditorController live edits & slot writes must NOT emit MIDI while lock is held
        final beforeEditorCalls = transport.sentMessages.length;
        await editor.updateParameter(0, 0, 9);
        editor.toggleSlotEnabled(0);
        editor.selectSlot(1);
        editor.setRightOutputTap(1);
        editor.swapEffectSlots(0, 1);
        editor.updatePatchName('Blocked');
        editor.updatePatchTempo(140);
        await editor.pushPatchToDevice();
        await editor.savePatchToDeviceSlot(2);
        final restoredCount = await editor.restoreBankSlots(
          patches: [sampleEditablePatch()],
        );
        expect(restoredCount, equals(0));

        // Zero MIDI frames emitted by any editor operation while lock is held!
        expect(transport.sentMessages.length, equals(beforeEditorCalls));
        // Local model state still updated cleanly
        expect(editor.patch!.name, equals('Blocked'));
        expect(editor.patch!.tempo, equals(140));
        // Concise diagnostic entries logged under 'Writes'
        expect(
          log.entries.any(
            (e) =>
                e.category == 'Writes' &&
                e.message.contains('while MIDI transfer is active'),
          ),
          isTrue,
        );

        // Release open-poll gate so scanInstalledEffects finishes cleanly
        openGate.complete();
        transport.simulateIncomingMessage(
          ZoomFileTransferService.buildStatusReplyMessage(code: 0),
        );
        final result = await scanFuture;

        expect(result.success, isTrue);
        expect(connection.isMidiTransferActive, isFalse);
        expect(connection.isDeviceBusy, isFalse);

        // After lock releases, outgoing parameter edits emit MIDI normally again
        final afterReleaseCount = transport.sentMessages.length;
        await editor.updateParameter(1, 0, 3);
        expect(transport.sentMessages.length, greaterThan(afterReleaseCount));
      },
    );

    test(
      'rejects scanInstalledEffects while syncAllBankSlots holds the MIDI transfer lock',
      () async {
        final log = AppDiagnosticsLog(mirrorToDebugPrint: false);
        const proto = ZoomMsPlusProtocol(defaultFamily: DeviceFamily.zoomMs60bPlus);
        final transport = MockMidiTransport(initialPorts: [port]);
        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          diagnosticsLog: log,
          isTest: true,
        );
        addTearDown(() async {
          connection.dispose();
          await transport.dispose();
        });

        await connection.connect(
          port,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoDiscoverEffects: false,
          autoSyncBank: false,
        );

        final slotGate = Completer<void>();
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 11 &&
              req.data[1] == 0x52 &&
              req.data[4] == 0x46,
          (req) {
            if (!slotGate.isCompleted) {
              // Emit non-matching message so sendSysExAndWait stays pending
              return MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x00]);
            }
            return proto.buildSavePatchToSlotMessage(
              Patch(
                id: 's0',
                name: 'Slot0',
                deviceFamily: DeviceFamily.zoomMs60bPlus,
                slots: const [],
              ),
              0,
            );
          },
        );

        final syncFuture = connection.syncAllBankSlots(
          slotCount: 1,
          perSlotTimeout: const Duration(milliseconds: 400),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(connection.isSyncingBank, isTrue);
        expect(connection.isMidiTransferActive, isTrue);

        final beforeScanCount = transport.sentMessages.length;
        final blockedScan = await connection.scanInstalledEffects();
        expect(blockedScan.success, isFalse);
        expect(blockedScan.failureReason, contains('MIDI transfer is active'));
        // Must NOT have sent PC Mode 0x52 or 0x60 during active bank sync!
        expect(
          transport.sentMessages
              .skip(beforeScanCount)
              .where((m) => m.isSysEx && m.data.length >= 5 && (m.data[4] == 0x52 || m.data[4] == 0x60)),
          isEmpty,
        );

        slotGate.complete();
        transport.simulateIncomingMessage(
          proto.buildSavePatchToSlotMessage(
            Patch(
              id: 's0',
              name: utf8.decode(ascii.encode('Slot0')),
              deviceFamily: DeviceFamily.zoomMs60bPlus,
              slots: const [],
            ),
            0,
          ),
        );
        await syncFuture;

        expect(connection.isSyncingBank, isFalse);
        expect(connection.isMidiTransferActive, isFalse);
      },
    );

    test(
      'installEffectOnPedal and removeEffectFromPedal acquire MIDI transfer lock, block concurrent operations, update inventory + flashStorageInfo, and cache custom .ZD2 bytes',
      () async {
        final log = AppDiagnosticsLog(mirrorToDebugPrint: false);
        final transport = MockMidiTransport(initialPorts: [port]);
        final customRepo = InMemoryCustomEffectRepository();
        final backupRepo = InMemoryFlstBackupRepository();

        final initialFlst = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x04,
              includeCloseMarker: true,
              entries: [],
            ),
          ],
        );

        final customZd2 = buildSyntheticZd2(
          targetMask: 0x00080000, // MS-60B+
          version: '1.30',
          groupByte: 0x04,
          effectId: 0x04000999,
          name: 'MY NAM',
          groupName: 'PREAMP',
          sections: [
            (
              tag: 'CODE',
              payload: Uint8List.fromList(List<int>.filled(600, 0x42)),
            ),
          ],
          trailer: List<int>.filled(16, 0x00),
        );
        final crc = Zd2Parser.calculatePayloadChecksum(
          customZd2,
          exclude16ByteTrailer: true,
        );
        ByteData.sublistView(customZd2).setUint32(0x08, crc, Endian.little);

        final device = MockZoomFlashDevice(
          initialFiles: {'FLST_SEQ.ZT2': initialFlst},
          usePolledAckMode: true,
        );

        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          customEffectRepository: customRepo,
          flstBackupRepository: backupRepo,
          diagnosticsLog: log,
          effectDiscoveryTimeoutOverride: const Duration(milliseconds: 500),
          isTest: true,
        );
        final editor = PatchEditorController(
          transport: transport,
          connectionController: connection,
          initialPatch: sampleEditablePatch(),
          diagnosticsLog: log,
        );
        connection.setEditorController(editor);
        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await transport.dispose();
        });

        // 1. Disconnected call must reject cleanly
        await expectLater(
          connection.installEffectOnPedal(
            filename: 'MY_NAM.ZD2',
            zd2Bytes: customZd2,
          ),
          throwsA(
            isA<ZoomEffectSafetyException>().having(
              (e) => e.code,
              'code',
              ZoomEffectSafetyErrorCode.notConnected,
            ),
          ),
        );
        expect(connection.onboardEffectOperationError, isNotNull);

        // Connect as Zoom MS-60B+
        await connection.connect(
          port,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoDiscoverEffects: false,
          autoSyncBank: false,
        );

        // Pause the first write-open (60 20 01) for MY_NAM.ZD2 so we can verify
        // lock exclusivity against scanInstalledEffects, syncAllBankSlots, and live edits.
        final pauseGate = Completer<void>();
        MidiMessage? deferredReply;
        transport.registerNullableResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[1] == ZoomFileTransferService.manufacturerId,
          (req) {
            final reply = device.handleMessage(req);
            if (!pauseGate.isCompleted &&
                req.data.length > 16 &&
                req.data[4] == ZoomFileTransferService.cmdFileTransfer &&
                req.data[5] == ZoomFileTransferService.subCmdOpen &&
                req.data[6] == ZoomFileTransferService.openModeWrite) {
              deferredReply = reply;
              // Return a stray poll echo which isZoomReply drops so the session stays paused
              return ZoomFileTransferService.buildPollMessage();
            }
            return reply;
          },
        );

        final installFuture = connection.installEffectOnPedal(
          filename: 'MY_NAM.ZD2',
          zd2Bytes: customZd2,
        );
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(connection.isManagingOnboardEffects, isTrue);
        expect(connection.isMidiTransferActive, isTrue);
        expect(connection.onboardEffectOperationStatus, isNotNull);

        // Concurrent scan, bank sync, and remove must all be rejected while locked
        final blockedScan = await connection.scanInstalledEffects();
        expect(blockedScan.success, isFalse);

        final beforeBlockedOps = transport.sentMessages.length;
        await connection.syncAllBankSlots(slotCount: 2);
        expect(connection.isSyncingBank, isFalse);

        await expectLater(
          connection.removeEffectFromPedal(intEffectId: 0x01000010),
          throwsA(
            isA<ZoomEffectSafetyException>().having(
              (e) => e.code,
              'code',
              ZoomEffectSafetyErrorCode.deviceBusy,
            ),
          ),
        );

        // Live editor edits must emit zero MIDI while lock is held
        await editor.updateParameter(0, 0, 8);
        editor.toggleSlotEnabled(0);
        expect(transport.sentMessages.length, equals(beforeBlockedOps));

        // Release paused install
        pauseGate.complete();
        transport.simulateIncomingMessage(deferredReply!);
        final installResult = await installFuture;

        expect(installResult.filename, equals('MY_NAM.ZD2'));
        expect(connection.isManagingOnboardEffects, isFalse);
        expect(connection.isMidiTransferActive, isFalse);
        expect(connection.onboardEffectOperationError, isNull);
        expect(connection.installedEffectIds, containsAll(['0x01000010', '0x04000999']));
        expect(connection.discoveredStockIds, contains('0x01000010'));
        expect(connection.discoveredCustomIds, contains('0x04000999'));
        expect(connection.flashStorageInfo, isNotNull);

        // Custom effect metadata + raw .ZD2 bytes cached in CustomEffectRepository
        expect(
          await customRepo.hasBinary('0x04000999', generationTag: 'zoomMsPlus'),
          isTrue,
        );
        expect(
          await customRepo.loadBinary('0x04000999', generationTag: 'zoomMsPlus'),
          equals(customZd2),
        );

        // Now remove the newly installed custom effect via controller
        final removeResult = await connection.removeEffectFromPedal(
          intEffectId: 0x04000999,
        );
        expect(removeResult.removedEntry.filename, equals('MY_NAM.ZD2'));
        expect(connection.isManagingOnboardEffects, isFalse);
        expect(connection.isMidiTransferActive, isFalse);
        expect(connection.installedEffectIds, equals({'0x01000010'}));
        expect(connection.discoveredCustomIds, isEmpty);
        expect(connection.flashStorageInfo, isNotNull);
        expect(device.hasFile('MY_NAM.ZD2'), isFalse);
      },
    );
  });
}

