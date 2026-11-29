import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/midi/midi_message.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';
import 'package:signal_chain_flutter/protocols/zoom_ms_plus_protocol.dart';

import '../core/zd2/flst_seq_parser_test.dart';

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
  });
}

