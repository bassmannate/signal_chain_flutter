import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/midi/midi_message.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/flst_backup_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_header_patcher.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zem_effect_database.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';
import 'package:signal_chain_flutter/protocols/zoom_onboard_effect_manager.dart';

import '../core/zd2/flst_seq_parser_test.dart';
import '../core/zd2/zd2_parser_test.dart';
import '../helpers/mock_zoom_flash_device.dart';

/// Throwing [FlstBackupRepository] used to verify backup-failure aborts before
/// any write or delete SysEx command is transmitted.
class _FailingBackupRepository extends InMemoryFlstBackupRepository {
  bool failFlstBackup;
  bool failZd2Backup = false;

  _FailingBackupRepository({
    this.failFlstBackup = false,
  });

  @override
  Future<FlstBackupEntry> saveBackup({
    required String modelName,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    if (failFlstBackup) {
      throw StateError('Simulated disk full on FLST backup');
    }
    return super.saveBackup(
      modelName: modelName,
      bytes: bytes,
      timestamp: timestamp,
    );
  }

  @override
  Future<Zd2BackupEntry> saveZd2Backup({
    required String modelName,
    required String zd2Filename,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    if (failZd2Backup) {
      throw StateError('Simulated disk full on ZD2 backup');
    }
    return super.saveZd2Backup(
      modelName: modelName,
      zd2Filename: zd2Filename,
      bytes: bytes,
      timestamp: timestamp,
    );
  }
}

Uint8List _buildValidZd2({
  int targetMask = 0x00000080, // MS-60B+ (zoomMsPlus)
  String version = '1.20',
  int groupByte = 0x04,
  int effectId = 0x04000999,
  String name = 'MY NAM',
  String groupName = 'PREAMP',
  int extraPayloadBytes = 640,
  bool validChecksum = true,
}) {
  final raw = buildSyntheticZd2(
    targetMask: targetMask,
    version: version,
    groupByte: groupByte,
    effectId: effectId,
    name: name,
    groupName: groupName,
    sections: [
      (
        tag: 'CODE',
        payload: Uint8List.fromList(
          List<int>.generate(extraPayloadBytes, (i) => (i * 13 + 7) & 0xFF),
        ),
      ),
    ],
    trailer: List<int>.filled(16, 0xA5),
  );
  if (validChecksum) {
    final crc = Zd2Parser.calculatePayloadChecksum(
      raw,
      exclude16ByteTrailer: true,
    );
    ByteData.sublistView(raw).setUint32(0x08, crc, Endian.little);
  }
  return raw;
}

Uint8List _buildBaseFlst({
  String deviceName = 'MS-60B+',
  bool includeProtectedEntry = false,
}) {
  return buildSyntheticFlstSeq(
    deviceName: deviceName,
    groups: [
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
          if (includeProtectedEntry)
            (
              filename: 'BYPASS.ZD2',
              version: '1.00',
              effectId: 0x010000FF,
              installed: true,
            ),
        ],
      ),
      const (
        groupByte: 0x04,
        includeCloseMarker: true,
        entries: [
          (
            filename: 'BASEAMP.ZD2',
            version: '1.10',
            effectId: 0x04000100,
            installed: true,
          ),
        ],
      ),
    ],
  );
}

bool _isWriteOrDeleteSysEx(MidiMessage msg) {
  if (!msg.isSysEx || msg.data.length < 7) return false;
  if (msg.data[1] != ZoomFileTransferService.manufacturerId ||
      msg.data[4] != ZoomFileTransferService.cmdFileTransfer) {
    return false;
  }
  final sub = msg.data[5];
  if (sub == ZoomFileTransferService.subCmdWriteChunk ||
      sub == ZoomFileTransferService.subCmdDelete) {
    return true;
  }
  if (sub == ZoomFileTransferService.subCmdOpen &&
      msg.data[6] == ZoomFileTransferService.openModeWrite) {
    return true;
  }
  return false;
}

void main() {
  const port = MidiPortDescriptor(
    id: 'zoom_ms60bp',
    name: 'ZOOM MS-60B+',
    manufacturer: 'Zoom Corporation',
    isInput: true,
    isOutput: true,
  );

  for (final polledMode in [false, true]) {
    final modeLabel = polledMode ? 'polled ACK mode (MS-60B+)' : 'direct reply mode';

    group('ZoomOnboardEffectManager ($modeLabel)', () {
      Future<({
        MockMidiTransport transport,
        MockZoomFlashDevice device,
        InMemoryFlstBackupRepository backups,
        AppDiagnosticsLog log,
        ZoomOnboardEffectManager manager,
      })> createHarness({
        Map<String, Uint8List>? initialFiles,
        FlstBackupRepository? backupRepo,
        int totalBytes = MockZoomFlashDevice.defaultTotalBytes,
      }) async {
        final transport = MockMidiTransport(initialPorts: [port]);
        await transport.connect(port.id);

        final compBytes = _buildValidZd2(
          effectId: 0x01000010,
          groupByte: 0x01,
          name: 'COMP',
          groupName: 'DYNAMICS',
          extraPayloadBytes: 300,
        );
        final baseAmpBytes = _buildValidZd2(
          effectId: 0x04000100,
          groupByte: 0x04,
          name: 'BASEAMP',
          groupName: 'PREAMP',
          extraPayloadBytes: 400,
        );

        final files = initialFiles ??
            {
              'FLST_SEQ.ZT2': _buildBaseFlst(),
              'COMP.ZD2': compBytes,
              'BASEAMP.ZD2': baseAmpBytes,
            };

        final device = MockZoomFlashDevice(
          initialFiles: files,
          totalBytes: totalBytes,
          usePolledAckMode: polledMode,
          transport: transport,
        );
        final backups =
            (backupRepo is InMemoryFlstBackupRepository)
                ? backupRepo
                : InMemoryFlstBackupRepository();
        final effectiveRepo = backupRepo ?? backups;
        final log = AppDiagnosticsLog(mirrorToDebugPrint: false);
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 500),
          pcModeAckTimeout: const Duration(milliseconds: 50),
          closeAckTimeout: const Duration(milliseconds: 50),
          diagnosticsLog: log,
        );
        final manager = ZoomOnboardEffectManager(
          fileTransferService: service,
          backupRepository: effectiveRepo,
          diagnosticsLog: log,
        );

        addTearDown(() async {
          await transport.dispose();
        });

        return (
          transport: transport,
          device: device,
          backups: backups,
          log: log,
          manager: manager,
        );
      }

      group('Happy Paths', () {
        test('installEffect installs new .ZD2 before FLST_SEQ.ZT2, saves backup, and logs checksum warning without failing', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final newZd2 = _buildValidZd2(
            effectId: 0x04000999,
            groupByte: 0x04,
            name: 'MY NAM',
            version: '1.25',
            validChecksum: false, // should warn, not fail
          );
          final progressStages = <String>[];

          final result = await h.manager.installEffect(
            filename: 'my_nam.zd2',
            zd2Bytes: newZd2,
            activeFamily: DeviceFamily.zoomMs60bPlus,
            onProgress: (p) => progressStages.add(p.stage),
          );

          expect(result.filename, equals('MY_NAM.ZD2'));
          expect(result.wasOverwrite, isFalse);
          expect(result.previousZd2Backup, isNull);
          expect(result.parsedEffect.effectId, equals('0x04000999'));
          expect(result.flashStorageInfo, isNotNull);
          expect(result.flstParseResult.installedEffectIds, contains('0x04000999'));

          // Step A (.ZD2) MUST happen before Step B (FLST_SEQ.ZT2).
          expect(h.device.uploadedFiles, equals(['MY_NAM.ZD2', 'FLST_SEQ.ZT2']));
          expect(h.device.readFile('MY_NAM.ZD2'), equals(newZd2));

          // Backup of original FLST_SEQ.ZT2 persisted byte-for-byte.
          final savedFlst = await h.backups.readBackup(result.flstBackup.filename);
          expect(savedFlst, equals(originalFlst));

          // Checksum warning logged under ZoomFileTransfer.
          expect(
            h.log.entries.any(
              (e) =>
                  e.category == ZoomFileTransferService.logCategory &&
                  e.level == DiagnosticLogLevel.warn &&
                  e.message.contains('MY_NAM.ZD2'),
            ),
            isTrue,
          );
          expect(progressStages, containsAll(['validating', 'uploading_zd2', 'updating_flst', 'complete']));
          expect(h.device.isPcModeEnabled, isFalse);
          expect(h.device.isParameterEditEnabled, isTrue);
        });

        test('installEffect overwrites existing .ZD2 when allowOverwrite is true and backs up both FLST_SEQ.ZT2 and prior .ZD2', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final originalAmp = h.device.readFile('BASEAMP.ZD2')!;
          final replacementAmp = _buildValidZd2(
            effectId: 0x04000100,
            groupByte: 0x04,
            name: 'BASEAMP2',
            version: '2.00',
            extraPayloadBytes: 700,
          );

          final result = await h.manager.installEffect(
            filename: 'BASEAMP.ZD2',
            zd2Bytes: replacementAmp,
            activeFamily: DeviceFamily.zoomMs60bPlus,
            allowOverwrite: true,
          );

          expect(result.wasOverwrite, isTrue);
          expect(result.previousZd2Backup, isNotNull);
          expect(
            await h.backups.readBackup(result.flstBackup.filename),
            equals(originalFlst),
          );
          expect(
            await h.backups.readZd2Backup(result.previousZd2Backup!.filename),
            equals(originalAmp),
          );
          expect(h.device.readFile('BASEAMP.ZD2'), equals(replacementAmp));
          final updatedEntry = result.flstParseResult.allEntries.firstWhere(
            (e) => e.intEffectId == 0x04000100,
          );
          expect(updatedEntry.version, equals('2.00'));
        });

        test('removeEffect backs up FLST_SEQ.ZT2 + .ZD2, updates FLST_SEQ.ZT2 first, then deletes .ZD2 last', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final originalAmp = h.device.readFile('BASEAMP.ZD2')!;

          final result = await h.manager.removeEffect(
            intEffectId: 0x04000100,
            activeFamily: DeviceFamily.zoomMs60bPlus,
          );

          expect(result.removedEntry.filename, equals('BASEAMP.ZD2'));
          expect(result.zd2Backup, isNotNull);
          expect(result.flashStorageInfo, isNotNull);
          expect(
            result.flstParseResult.installedEffectIds,
            isNot(contains('0x04000100')),
          );
          expect(
            await h.backups.readBackup(result.flstBackup.filename),
            equals(originalFlst),
          );
          expect(
            await h.backups.readZd2Backup(result.zd2Backup!.filename),
            equals(originalAmp),
          );
          expect(h.device.hasFile('BASEAMP.ZD2'), isFalse);

          // FLST_SEQ.ZT2 was deleted+uploaded before BASEAMP.ZD2 was deleted.
          final flstDeleteIdx = h.device.deletedFiles.indexOf('FLST_SEQ.ZT2');
          final zd2DeleteIdx = h.device.deletedFiles.indexOf('BASEAMP.ZD2');
          expect(flstDeleteIdx, greaterThanOrEqualTo(0));
          expect(zd2DeleteIdx, greaterThan(flstDeleteIdx));
        });

        test('removeEffect allows missing-file cleanup only when allowMissingFileCleanup is true and file is absent on flash', () async {
          final flst = _buildBaseFlst();
          final h = await createHarness(
            initialFiles: {
              'FLST_SEQ.ZT2': flst,
              'COMP.ZD2': _buildValidZd2(effectId: 0x01000010, groupByte: 0x01),
              // BASEAMP.ZD2 intentionally missing from flash
            },
          );

          await expectLater(
            h.manager.removeEffect(
              intEffectId: 0x04000100,
              activeFamily: DeviceFamily.zoomMs60bPlus,
              allowMissingFileCleanup: false,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.missingFileOnFlash,
              ),
            ),
          );
          // FLST_SEQ.ZT2 was untouched on rejected remove
          expect(h.device.readFile('FLST_SEQ.ZT2'), equals(flst));

          final cleanupResult = await h.manager.removeEffect(
            intEffectId: 0x04000100,
            activeFamily: DeviceFamily.zoomMs60bPlus,
            allowMissingFileCleanup: true,
          );
          expect(cleanupResult.zd2Backup, isNull);
          expect(
            cleanupResult.flstParseResult.installedEffectIds,
            isNot(contains('0x04000100')),
          );
        });

        test('restoreFlstBackup saves pre-restore safety backup and restores exact bytes', () async {
          final h = await createHarness();
          final liveFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final backupFlst = buildSyntheticFlstSeq(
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

          final result = await h.manager.restoreFlstBackup(
            backupFlstBytes: backupFlst,
            activeFamily: DeviceFamily.zoomMs60bPlus,
          );

          expect(
            await h.backups.readBackup(result.preRestoreBackup.filename),
            equals(liveFlst),
          );
          expect(h.device.readFile('FLST_SEQ.ZT2'), equals(backupFlst));
          expect(result.flstParseResult.installedEffectIds, equals({'0x01000010'}));
          expect(result.flashStorageInfo, isNotNull);
        });
      });

      group('Safety Guards', () {
        test('rejects all protected system filenames on install and remove', () async {
          final h = await createHarness(
            initialFiles: {
              'FLST_SEQ.ZT2': _buildBaseFlst(includeProtectedEntry: true),
              'COMP.ZD2': _buildValidZd2(effectId: 0x01000010, groupByte: 0x01),
              'BYPASS.ZD2': _buildValidZd2(effectId: 0x010000FF, groupByte: 0x01),
            },
          );
          final zd2 = _buildValidZd2();

          for (final protectedName in const [
            'FLST_SEQ.ZT2',
            'flst_seq.zt2',
            'BLANK.ZD2',
            'blank.zd2',
            'BYPASS.ZD2',
            'GUARD.ZT2',
          ]) {
            await expectLater(
              h.manager.installEffect(
                filename: protectedName,
                zd2Bytes: zd2,
                activeFamily: DeviceFamily.zoomMs60bPlus,
                allowOverwrite: true,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>().having(
                  (e) => e.code,
                  'code',
                  ZoomEffectSafetyErrorCode.protectedFilename,
                ),
              ),
            );
          }

          // Zero MIDI traffic sent for pre-flight protected filename rejections
          expect(h.transport.sentMessages, isEmpty);

          // Removing BYPASS.ZD2 from FLST_SEQ.ZT2 must also be blocked
          await expectLater(
            h.manager.removeEffect(
              intEffectId: 0x010000FF,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.protectedFilename,
              ),
            ),
          );
          expect(h.device.hasFile('BYPASS.ZD2'), isTrue);
        });

        test('rejects invalid 8.3 pedal filenames before opening PC Mode', () async {
          final h = await createHarness();
          final zd2 = _buildValidZd2();

          for (final badName in const [
            'TOOLONGNAME.ZD2',
            'BAD-NAME.ZD2',
            'SPACE 1.ZD2',
            'EFFECT.TXT',
            '../COMP.ZD2',
            '.ZD2',
          ]) {
            await expectLater(
              h.manager.installEffect(
                filename: badName,
                zd2Bytes: zd2,
                activeFamily: DeviceFamily.zoomMs60bPlus,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>().having(
                  (e) => e.code,
                  'code',
                  ZoomEffectSafetyErrorCode.invalidFilename,
                ),
              ),
            );
          }
          expect(h.transport.sentMessages, isEmpty);
        });

        test('enforces strict generation compatibility (rejects cross-generation and unknown/null generation)', () async {
          final h = await createHarness();
          final zoomFourZd2 = _buildValidZd2(targetMask: 0x00000007); // B1X FOUR
          final msPlusZd2 = _buildValidZd2(targetMask: 0x00000080); // MS-60B+
          final unknownGenZd2 = _buildValidZd2(targetMask: 0x00000000);

          // Zoom Four .ZD2 on MS-60B+
          await expectLater(
            h.manager.installEffect(
              filename: 'FOURFX.ZD2',
              zd2Bytes: zoomFourZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.incompatibleGeneration,
              ),
            ),
          );

          // MS+ .ZD2 on B1X FOUR
          await expectLater(
            h.manager.installEffect(
              filename: 'MSPLUS.ZD2',
              zd2Bytes: msPlusZd2,
              activeFamily: DeviceFamily.zoomB1xFour,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.incompatibleGeneration,
              ),
            ),
          );

          // Unknown / null generation (targetMask == 0) rejected strictly
          await expectLater(
            h.manager.installEffect(
              filename: 'AGNOSTIC.ZD2',
              zd2Bytes: unknownGenZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.incompatibleGeneration,
              ),
            ),
          );

          expect(h.transport.sentMessages, isEmpty);
        });

        test('rejects missing groupByte in live FLST_SEQ.ZT2 without inventing a group', () async {
          final h = await createHarness();
          final missingGroupZd2 = _buildValidZd2(
            groupByte: 0x0B, // REVERB not present in base FLST
            groupName: 'REVERB',
            effectId: 0x0B000123,
          );

          await expectLater(
            h.manager.installEffect(
              filename: 'NEWREV.ZD2',
              zd2Bytes: missingGroupZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.missingGroup,
              ),
            ),
          );
          expect(h.transport.sentMessages.where(_isWriteOrDeleteSysEx), isEmpty);
        });

        test('rejects partial ID/filename collisions and overwrite when allowOverwrite is false', () async {
          final h = await createHarness();

          // 1. Same ID + same filename with allowOverwrite: false
          await expectLater(
            h.manager.installEffect(
              filename: 'BASEAMP.ZD2',
              zd2Bytes: _buildValidZd2(effectId: 0x04000100, groupByte: 0x04),
              activeFamily: DeviceFamily.zoomMs60bPlus,
              allowOverwrite: false,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.alreadyInstalled,
              ),
            ),
          );

          // 2. Same ID with different filename -> hard collision even if allowOverwrite: true
          await expectLater(
            h.manager.installEffect(
              filename: 'OTHER.ZD2',
              zd2Bytes: _buildValidZd2(effectId: 0x04000100, groupByte: 0x04),
              activeFamily: DeviceFamily.zoomMs60bPlus,
              allowOverwrite: true,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.collision,
              ),
            ),
          );

          // 3. Different ID with same filename -> hard collision even if allowOverwrite: true
          await expectLater(
            h.manager.installEffect(
              filename: 'BASEAMP.ZD2',
              zd2Bytes: _buildValidZd2(effectId: 0x04000888, groupByte: 0x04),
              activeFamily: DeviceFamily.zoomMs60bPlus,
              allowOverwrite: true,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.collision,
              ),
            ),
          );

          expect(h.transport.sentMessages.where(_isWriteOrDeleteSysEx), isEmpty);
        });

        test('enforces 100 KB free-space floor for new install and overwrite, and fails closed when 60 29 returns null', () async {
          final h = await createHarness();
          final newZd2 = _buildValidZd2(extraPayloadBytes: 2048);

          // 1. Fail closed when 60 29 is unsupported/rejected
          h.device.disableFlashStorageQuery = true;
          await expectLater(
            h.manager.installEffect(
              filename: 'NEWFX.ZD2',
              zd2Bytes: newZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.flashStorageUnavailable,
              ),
            ),
          );
          h.device.disableFlashStorageQuery = false;

          // 2. New install below 100 KB floor
          h.device.overrideFreeBytes =
              ZoomFlashSafetyPolicy.minFreeSpaceBytes + newZd2.length - 1;
          await expectLater(
            h.manager.installEffect(
              filename: 'NEWFX.ZD2',
              zd2Bytes: newZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.insufficientFreeSpace,
              ),
            ),
          );

          // 3. Overwrite accounts for reclaimed existing file size
          final existingLen = h.device.readFile('BASEAMP.ZD2')!.length;
          final biggerAmp = _buildValidZd2(
            effectId: 0x04000100,
            groupByte: 0x04,
            extraPayloadBytes: 1200,
          );
          // Projected free = freeBytes + existingLen - biggerAmp.length
          h.device.overrideFreeBytes =
              ZoomFlashSafetyPolicy.minFreeSpaceBytes +
                  biggerAmp.length -
                  existingLen -
                  1;
          await expectLater(
            h.manager.installEffect(
              filename: 'BASEAMP.ZD2',
              zd2Bytes: biggerAmp,
              activeFamily: DeviceFamily.zoomMs60bPlus,
              allowOverwrite: true,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.insufficientFreeSpace,
              ),
            ),
          );

          // Zero write/delete frames emitted across all rejected attempts
          expect(h.transport.sentMessages.where(_isWriteOrDeleteSysEx), isEmpty);

          // Exactly at the 100 KB boundary -> succeeds!
          h.device.overrideFreeBytes =
              ZoomFlashSafetyPolicy.minFreeSpaceBytes +
                  biggerAmp.length -
                  existingLen;
          final okResult = await h.manager.installEffect(
            filename: 'BASEAMP.ZD2',
            zd2Bytes: biggerAmp,
            activeFamily: DeviceFamily.zoomMs60bPlus,
            allowOverwrite: true,
          );
          expect(okResult.wasOverwrite, isTrue);
        });

        test('aborts with zero write/delete SysEx frames when backup save fails', () async {
          final failingRepo = _FailingBackupRepository(failFlstBackup: true);
          final h = await createHarness(backupRepo: failingRepo);
          final newZd2 = _buildValidZd2();

          await expectLater(
            h.manager.installEffect(
              filename: 'NEWFX.ZD2',
              zd2Bytes: newZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.backupFailed,
              ),
            ),
          );
          expect(h.transport.sentMessages.where(_isWriteOrDeleteSysEx), isEmpty);

          // Also fail on ZD2 backup during remove -> zero write/delete SysEx sent
          failingRepo.failFlstBackup = false;
          failingRepo.failZd2Backup = true;
          h.transport.clearSentMessages();

          await expectLater(
            h.manager.removeEffect(
              intEffectId: 0x04000100,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>().having(
                (e) => e.code,
                'code',
                ZoomEffectSafetyErrorCode.backupFailed,
              ),
            ),
          );
          expect(h.transport.sentMessages.where(_isWriteOrDeleteSysEx), isEmpty);
          expect(h.device.hasFile('BASEAMP.ZD2'), isTrue);
        });
      });

      group('Fault-Injection & Automatic Rollback', () {
        test('corrupted .ZD2 read-back during new install cleans up partial .ZD2 and leaves FLST_SEQ.ZT2 untouched', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final newZd2 = _buildValidZd2(effectId: 0x04000777, groupByte: 0x04);

          h.device.corruptReadBackFilename = 'BADCRC.ZD2';

          await expectLater(
            h.manager.installEffect(
              filename: 'BADCRC.ZD2',
              zd2Bytes: newZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(isA<ZoomFileTransferException>()),
          );

          // Partial new file cleaned up from flash; FLST_SEQ.ZT2 never touched
          expect(h.device.hasFile('BADCRC.ZD2'), isFalse);
          expect(h.device.readFile('FLST_SEQ.ZT2'), equals(originalFlst));
          expect(h.device.uploadedFiles, isNot(contains('FLST_SEQ.ZT2')));
          expect(h.device.isPcModeEnabled, isFalse);
          expect(h.device.isParameterEditEnabled, isTrue);
        });

        test('FLST_SEQ.ZT2 write failure during install auto-rolls back FLST_SEQ.ZT2 to exact original bytes (rolledBack == true)', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final newZd2 = _buildValidZd2(effectId: 0x04000666, groupByte: 0x04);

          // Fail ONLY the first FLST_SEQ.ZT2 write attempt so the automatic rollback upload succeeds.
          int flstWriteOpenCount = 0;
          h.transport.clearResponders();
          h.transport.registerNullableResponder(
            (req) =>
                req.isSysEx &&
                req.data.length >= 6 &&
                req.data[1] == ZoomFileTransferService.manufacturerId,
            (req) {
              if (req.data.length > 16 &&
                  req.data[4] == ZoomFileTransferService.cmdFileTransfer &&
                  req.data[5] == ZoomFileTransferService.subCmdOpen &&
                  req.data[6] == ZoomFileTransferService.openModeWrite) {
                final openedName = ZoomFileTransferService.decodeOpenFilename(
                  req.data.sublist(16, req.data.length - 1),
                ).toUpperCase();
                if (openedName == 'FLST_SEQ.ZT2') {
                  flstWriteOpenCount++;
                  if (flstWriteOpenCount == 1) {
                    h.device.failWriteChunkIndex['FLST_SEQ.ZT2'] = 0;
                  } else {
                    h.device.failWriteChunkIndex.remove('FLST_SEQ.ZT2');
                  }
                }
              }
              return h.device.handleMessage(req);
            },
          );

          await expectLater(
            h.manager.installEffect(
              filename: 'ROLLFX.ZD2',
              zd2Bytes: newZd2,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>()
                  .having(
                    (e) => e.code,
                    'code',
                    ZoomEffectSafetyErrorCode.flstWriteFailed,
                  )
                  .having((e) => e.rolledBack, 'rolledBack', isTrue),
            ),
          );

          expect(flstWriteOpenCount, equals(2));
          expect(h.device.readFile('FLST_SEQ.ZT2'), equals(originalFlst));
          expect(
            h.log.entries.any(
              (e) =>
                  e.category == ZoomFileTransferService.logCategory &&
                  e.message.contains('rollback succeeded'),
            ),
            isTrue,
          );
          expect(h.device.isPcModeEnabled, isFalse);
          expect(h.device.isParameterEditEnabled, isTrue);
        });

        test('FLST_SEQ.ZT2 write failure during remove auto-rolls back FLST_SEQ.ZT2 and leaves target .ZD2 intact on flash', () async {
          final h = await createHarness();
          final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
          final originalAmp = h.device.readFile('BASEAMP.ZD2')!;

          int flstWriteOpenCount = 0;
          h.transport.clearResponders();
          h.transport.registerNullableResponder(
            (req) =>
                req.isSysEx &&
                req.data.length >= 6 &&
                req.data[1] == ZoomFileTransferService.manufacturerId,
            (req) {
              if (req.data.length > 16 &&
                  req.data[4] == ZoomFileTransferService.cmdFileTransfer &&
                  req.data[5] == ZoomFileTransferService.subCmdOpen &&
                  req.data[6] == ZoomFileTransferService.openModeWrite) {
                final openedName = ZoomFileTransferService.decodeOpenFilename(
                  req.data.sublist(16, req.data.length - 1),
                ).toUpperCase();
                if (openedName == 'FLST_SEQ.ZT2') {
                  flstWriteOpenCount++;
                  if (flstWriteOpenCount == 1) {
                    h.device.failWriteChunkIndex['FLST_SEQ.ZT2'] = 0;
                  } else {
                    h.device.failWriteChunkIndex.remove('FLST_SEQ.ZT2');
                  }
                }
              }
              return h.device.handleMessage(req);
            },
          );

          await expectLater(
            h.manager.removeEffect(
              intEffectId: 0x04000100,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            ),
            throwsA(
              isA<ZoomEffectSafetyException>()
                  .having(
                    (e) => e.code,
                    'code',
                    ZoomEffectSafetyErrorCode.flstWriteFailed,
                  )
                  .having((e) => e.rolledBack, 'rolledBack', isTrue),
            ),
          );

          expect(flstWriteOpenCount, equals(2));
          expect(h.device.readFile('FLST_SEQ.ZT2'), equals(originalFlst));
          // Target .ZD2 MUST remain intact on flash!
          expect(h.device.readFile('BASEAMP.ZD2'), equals(originalAmp));
          expect(h.device.deletedFiles, isNot(contains('BASEAMP.ZD2')));
        });
      });

      group('Companion .ZIC Icon Support & Active-Family Backup Filenames', () {
        test(
          'installEffect uploads & read-back verifies .ZIC before .ZD2, excludes .ZIC from FLST_SEQ.ZT2, and uses MS_60B_PLUS backup prefix even when FLST header has BLANK.ZD2',
          () async {
            final flstWithBlankHeader = _buildBaseFlst(deviceName: 'BLANK.ZD2');
            final h = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstWithBlankHeader,
                'COMP.ZD2': _buildValidZd2(
                  effectId: 0x01000010,
                  groupByte: 0x01,
                  name: 'COMP',
                  groupName: 'DYNAMICS',
                ),
                'BASEAMP.ZD2': _buildValidZd2(
                  effectId: 0x04000100,
                  groupByte: 0x04,
                  name: 'BASEAMP',
                  groupName: 'PREAMP',
                ),
              },
            );
            final newZd2 = _buildValidZd2(
              effectId: 0x040009A1,
              groupByte: 0x04,
              name: 'SHMR PLT',
              version: '1.00',
            );
            final zicBytes = Uint8List.fromList(
              List<int>.generate(768, (i) => (i * 29 + 5) & 0xFF),
            );

            final result = await h.manager.installEffect(
              filename: 'SHMR_PLT.ZD2',
              zd2Bytes: newZd2,
              zicBytes: zicBytes,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            );

            expect(result.filename, equals('SHMR_PLT.ZD2'));
            expect(result.zicFilename, equals('SHMR_PLT.ZIC'));

            // Exact upload order: .ZIC first -> .ZD2 second -> FLST_SEQ.ZT2 last.
            expect(
              h.device.uploadedFiles,
              equals(['SHMR_PLT.ZIC', 'SHMR_PLT.ZD2', 'FLST_SEQ.ZT2']),
            );
            expect(h.device.readFile('SHMR_PLT.ZIC'), equals(zicBytes));
            expect(h.device.readFile('SHMR_PLT.ZD2'), equals(newZd2));

            // Read-back verification ran for .ZIC before .ZD2 upload completed.
            expect(
              h.device.downloadedFiles.indexOf('SHMR_PLT.ZIC'),
              lessThan(h.device.downloadedFiles.indexOf('SHMR_PLT.ZD2')),
            );

            // FLST_SEQ.ZT2 must contain SHMR_PLT.ZD2 and NEVER SHMR_PLT.ZIC.
            expect(
              result.flstParseResult.allEntries.any(
                (e) => e.filename.toUpperCase() == 'SHMR_PLT.ZD2',
              ),
              isTrue,
            );
            expect(
              result.flstParseResult.allEntries.any(
                (e) => e.filename.toUpperCase().endsWith('.ZIC'),
              ),
              isFalse,
            );

            // Backup filename uses active connected device family (MS_60B_PLUS), never BLANK_ZD2.
            expect(result.flstBackup.sanitizedModel, equals('MS_60B_PLUS'));
            expect(result.flstBackup.filename, startsWith('MS_60B_PLUS_'));
            expect(result.flstBackup.filename, isNot(contains('BLANK_ZD2')));
          },
        );

        test(
          'installEffect includes .ZIC size in pre-install free-space floor check and aborts before writing',
          () async {
            final h = await createHarness();
            final newZd2 = _buildValidZd2(
              effectId: 0x040009A2,
              groupByte: 0x04,
              name: 'BIG ICON',
            );
            final largeZic = Uint8List(4096);
            // Enough free space for .ZD2 alone above 100 KiB floor, but NOT for .ZD2 + .ZIC!
            h.device.overrideFreeBytes =
                ZoomFlashSafetyPolicy.minFreeSpaceBytes + newZd2.length + 512;

            await expectLater(
              h.manager.installEffect(
                filename: 'BIG_ICON.ZD2',
                zd2Bytes: newZd2,
                zicBytes: largeZic,
                activeFamily: DeviceFamily.zoomMs60bPlus,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>().having(
                  (e) => e.code,
                  'code',
                  ZoomEffectSafetyErrorCode.insufficientFreeSpace,
                ),
              ),
            );

            expect(
              h.transport.sentMessages.where(_isWriteOrDeleteSysEx),
              isEmpty,
            );
          },
        );

        test(
          'installEffect aborts cleanly without uploading .ZD2 or modifying FLST_SEQ.ZT2 when .ZIC read-back fails',
          () async {
            final h = await createHarness();
            final originalFlst = h.device.readFile('FLST_SEQ.ZT2')!;
            final newZd2 = _buildValidZd2(
              effectId: 0x040009A3,
              groupByte: 0x04,
              name: 'BAD ZIC',
            );
            final zicBytes = Uint8List.fromList(
              List<int>.generate(256, (i) => i & 0xFF),
            );
            h.device.corruptReadBackFilename = 'BAD_ZIC.ZIC';

            await expectLater(
              h.manager.installEffect(
                filename: 'BAD_ZIC.ZD2',
                zd2Bytes: newZd2,
                zicBytes: zicBytes,
                activeFamily: DeviceFamily.zoomMs60bPlus,
              ),
              throwsA(isA<ZoomFileTransferException>()),
            );

            // Neither .ZD2 nor FLST_SEQ.ZT2 were uploaded, and partial .ZIC was cleaned up.
            expect(h.device.uploadedFiles, equals(['BAD_ZIC.ZIC']));
            expect(h.device.hasFile('BAD_ZIC.ZIC'), isFalse);
            expect(h.device.hasFile('BAD_ZIC.ZD2'), isFalse);
            expect(h.device.readFile('FLST_SEQ.ZT2'), equals(originalFlst));
          },
        );

        test(
          'removeEffect backs up matching .ZIC to backups/zic with MS_60B_PLUS prefix and deletes it after FLST_SEQ.ZT2 and .ZD2',
          () async {
            final flstWithBlankHeader = _buildBaseFlst(deviceName: 'BLANK.ZD2');
            final baseAmpBytes = _buildValidZd2(
              effectId: 0x04000100,
              groupByte: 0x04,
              name: 'BASEAMP',
              groupName: 'PREAMP',
            );
            final baseAmpZic = Uint8List.fromList([0x5A, 0x49, 0x43, 1, 2, 3, 4, 5]);
            final h = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstWithBlankHeader,
                'COMP.ZD2': _buildValidZd2(
                  effectId: 0x01000010,
                  groupByte: 0x01,
                  name: 'COMP',
                  groupName: 'DYNAMICS',
                ),
                'BASEAMP.ZD2': baseAmpBytes,
                'BASEAMP.ZIC': baseAmpZic,
              },
            );

            final result = await h.manager.removeEffect(
              intEffectId: 0x04000100,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            );

            expect(result.removedEntry.filename, equals('BASEAMP.ZD2'));
            expect(result.removedZicFilename, equals('BASEAMP.ZIC'));
            expect(result.flstBackup.sanitizedModel, equals('MS_60B_PLUS'));
            expect(result.zd2Backup, isNotNull);
            expect(result.zd2Backup!.sanitizedModel, equals('MS_60B_PLUS'));
            expect(result.zicBackup, isNotNull);
            expect(result.zicBackup!.sanitizedModel, equals('MS_60B_PLUS'));
            expect(result.zicBackup!.originalFilename, equals('BASEAMP.ZIC'));
            expect(
              result.zicBackup!.filename,
              startsWith('MS_60B_PLUS_'),
            );
            expect(
              await h.backups.readZicBackup(result.zicBackup!.filename),
              equals(baseAmpZic),
            );

            // Both .ZD2 and .ZIC removed from flash, with .ZIC deleted after .ZD2.
            expect(h.device.hasFile('BASEAMP.ZD2'), isFalse);
            expect(h.device.hasFile('BASEAMP.ZIC'), isFalse);
            expect(
              h.device.deletedFiles.indexOf('BASEAMP.ZD2'),
              lessThan(h.device.deletedFiles.indexOf('BASEAMP.ZIC')),
            );
          },
        );

        test(
          'removeEffect skips .ZIC backup and delete silently when no companion .ZIC exists on pedal',
          () async {
            final h = await createHarness();
            expect(h.device.hasFile('BASEAMP.ZIC'), isFalse);

            final result = await h.manager.removeEffect(
              intEffectId: 0x04000100,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            );

            expect(result.removedEntry.filename, equals('BASEAMP.ZD2'));
            expect(result.removedZicFilename, isNull);
            expect(result.zicBackup, isNull);
            expect(await h.backups.listZicBackups(), isEmpty);
            expect(h.device.hasFile('BASEAMP.ZD2'), isFalse);
            expect(h.device.deletedFiles, isNot(contains('BASEAMP.ZIC')));
          },
        );
      });

      group('Category-Only Native Remapping', () {
        test(
          'MS-60B+ installs SHMR_PLT.ZD2 (REVERB 0x09 -> 0x0B) with read-back verify, '
          'registers group 0x0B in FLST_SEQ.ZT2 with unchanged Effect ID, and cleanly removes with companion .ZIC',
          () async {
            final flstWithReverb = buildSyntheticFlstSeq(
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
                  groupByte: 0x09,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'BPM.ZD2',
                      version: '1.00',
                      effectId: 0x09000FF0,
                      installed: true,
                    ),
                  ],
                ),
                (
                  groupByte: 0x0B,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'HALL.ZD2',
                      version: '1.00',
                      effectId: 0x0B000010,
                      installed: true,
                    ),
                  ],
                ),
              ],
            );

            final h = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstWithReverb,
                'COMP.ZD2': _buildValidZd2(
                  effectId: 0x01000010,
                  groupByte: 0x01,
                  name: 'COMP',
                  groupName: 'DYNAMICS',
                ),
                'HALL.ZD2': _buildValidZd2(
                  effectId: 0x0B000010,
                  groupByte: 0x0B,
                  name: 'HALL',
                  groupName: 'REVERB',
                ),
              },
            );

            const shmrId = 0x090001A0;
            final originalShmrZd2 = _buildValidZd2(
              effectId: shmrId,
              groupByte: 0x09,
              name: 'ShimmerPlt',
              groupName: 'REVERB',
              version: '1.10',
            );
            final originalSnapshot = Uint8List.fromList(originalShmrZd2);
            final shmrZic = Uint8List.fromList(
              List<int>.generate(192, (i) => (i * 5 + 3) & 0xFF),
            );

            final installResult = await h.manager.installEffect(
              filename: 'SHMR_PLT.ZD2',
              zd2Bytes: originalShmrZd2,
              zicBytes: shmrZic,
              activeFamily: DeviceFamily.zoomMs60bPlus,
              remapCategoryToDevice: true,
            );

            expect(installResult.wasCategoryRemapped, isTrue);
            expect(installResult.originalGroupByte, equals(0x09));
            expect(installResult.targetGroupByte, equals(0x0B));
            expect(installResult.targetCategoryName, equals('REVERB'));
            expect(installResult.parsedEffect.intEffectId, equals(shmrId));
            expect(installResult.parsedEffect.groupByte, equals(0x0B));
            expect(installResult.zicFilename, equals('SHMR_PLT.ZIC'));
            expect(
              h.device.uploadedFiles,
              equals(['SHMR_PLT.ZIC', 'SHMR_PLT.ZD2', 'FLST_SEQ.ZT2']),
            );

            // Uploaded .ZIC is byte-for-byte unchanged
            expect(h.device.readFile('SHMR_PLT.ZIC'), equals(shmrZic));

            // Uploaded .ZD2 has 0x5F == 0x0B, valid CRC32, and untouched 32-bit Effect ID
            final uploadedZd2 = h.device.readFile('SHMR_PLT.ZD2')!;
            expect(uploadedZd2[0x5F], equals(0x0B));
            expect(
              ByteData.sublistView(uploadedZd2).getUint32(0x60, Endian.little),
              equals(shmrId),
            );
            final parsedUploaded = Zd2Parser.parse(
              uploadedZd2,
              sourceFilename: 'SHMR_PLT.ZD2',
            );
            expect(parsedUploaded.checksumValid, isTrue);
            expect(parsedUploaded.groupByte, equals(0x0B));
            expect(parsedUploaded.intEffectId, equals(shmrId));

            // Original caller buffer remains 100% unmodified
            expect(originalShmrZd2, equals(originalSnapshot));
            expect(originalShmrZd2[0x5F], equals(0x09));

            // FLST_SEQ.ZT2 registers SHMR_PLT.ZD2 under group 0x0B with unchanged Effect ID
            final flstEntry = installResult.flstParseResult.installedEntries
                .singleWhere((e) => e.filename == 'SHMR_PLT.ZD2');
            expect(flstEntry.groupByte, equals(0x0B));
            expect(flstEntry.intEffectId, equals(shmrId));
            expect(flstEntry.effectId, equals('0x090001A0'));

            // Clean remove backs up and deletes both SHMR_PLT.ZD2 and SHMR_PLT.ZIC
            final removeResult = await h.manager.removeEffect(
              intEffectId: shmrId,
              activeFamily: DeviceFamily.zoomMs60bPlus,
            );
            expect(removeResult.removedEntry.filename, equals('SHMR_PLT.ZD2'));
            expect(removeResult.removedEntry.groupByte, equals(0x0B));
            expect(removeResult.removedZicFilename, equals('SHMR_PLT.ZIC'));
            expect(h.device.hasFile('SHMR_PLT.ZD2'), isFalse);
            expect(h.device.hasFile('SHMR_PLT.ZIC'), isFalse);
            expect(
              removeResult.flstParseResult.installedEntries
                  .any((e) => e.intEffectId == shmrId),
              isFalse,
            );
          },
        );

        test(
          'keeps Effect ID collision checks intact without remapping colliding 32-bit Effect IDs (BITCRUSH vs HPS)',
          () async {
            const collidingId = 0x07000050;
            final flstWithHps = buildSyntheticFlstSeq(
              deviceName: 'MS-60B+',
              groups: const [
                (
                  groupByte: 0x07,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'HPS.ZD2',
                      version: '1.00',
                      effectId: collidingId,
                      installed: true,
                    ),
                  ],
                ),
                (
                  groupByte: 0x09,
                  includeCloseMarker: true,
                  entries: [],
                ),
              ],
            );

            final h = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstWithHps,
                'HPS.ZD2': _buildValidZd2(
                  effectId: collidingId,
                  groupByte: 0x07,
                  name: 'HPS',
                  groupName: 'PITCH',
                ),
              },
            );

            // BITCRUSH.ZD2 has groupName SFX (remaps 0x07 -> 0x09 on MS-60B+)
            // but collides on 32-bit Effect ID 0x07000050 with stock HPS.ZD2!
            final bitcrushZd2 = _buildValidZd2(
              effectId: collidingId,
              groupByte: 0x07,
              name: 'BitCrush',
              groupName: 'SFX',
            );

            await expectLater(
              h.manager.installEffect(
                filename: 'BITCRUSH.ZD2',
                zd2Bytes: bitcrushZd2,
                activeFamily: DeviceFamily.zoomMs60bPlus,
                remapCategoryToDevice: true,
                allowOverwrite: true,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>().having(
                  (e) => e.code,
                  'code',
                  ZoomEffectSafetyErrorCode.collision,
                ),
              ),
            );
            expect(
              h.transport.sentMessages.where(_isWriteOrDeleteSysEx),
              isEmpty,
            );
          },
        );
      });

      group('ZEM Remapping, O/A Collision Resolution & Incompatibility Guards', () {
        late ZemEffectDatabase zemDb;

        setUpAll(() {
          zemDb = ZemEffectDatabase.fromJsonString(
            File('assets/data/zem_effects_zd2.json').readAsStringSync(),
          );
        });

        test(
          'installs rc cross-pedal .ZD2 (0x07000000 -> 0x90000000, 0x5F Types ZD2, 0x60 altIndex) '
          'with valid CRC32, registers effective post-patch ID & group in FLST_SEQ.ZT2, and leaves input bytes untouched',
          () async {
            final flstWithSfx = buildSyntheticFlstSeq(
              deviceName: 'MS-60B+',
              groups: const [
                (
                  groupByte: 0x01,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'DYN_COMP.ZD2',
                      version: '1.10',
                      effectId: 0x01000010,
                      installed: true,
                    ),
                  ],
                ),
                (
                  groupByte: 0x09, // SFX on MS-60B+
                  includeCloseMarker: true,
                  entries: [],
                ),
              ],
            );

            final h = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstWithSfx,
              },
            );

            // BitCrush v1.00 (Zoom Four 0x07000000, 0x07000060, group 0x07 SFX)
            // ZEM MS-60B+: rc -> 0x90000000, A -> 0x07FE00F0, Types ZD2 SFX -> 0x09
            final bitcrushFourBytes = _buildValidZd2(
              targetMask: 0x00000007,
              version: '1.00',
              groupByte: 0x07,
              effectId: 0x07000060,
              name: 'BitCrush',
              groupName: 'SFX',
            );
            final inputSnapshot = Uint8List.fromList(bitcrushFourBytes);

            final result = await h.manager.installEffect(
              filename: 'BITCRUSH.ZD2',
              zd2Bytes: bitcrushFourBytes,
              activeFamily: DeviceFamily.zoomMs60bPlus,
              zemDatabase: zemDb,
            );

            expect(result.wasTargetMaskPatched, isTrue);
            expect(result.originalTargetMask, equals(0x00000007));
            expect(result.targetMask, equals(0x00000090));
            expect(result.wasCategoryRemapped, isTrue);
            expect(result.originalGroupByte, equals(0x07));
            expect(result.targetGroupByte, equals(0x09));
            expect(result.wasEffectIdPatched, isTrue);
            expect(result.originalEffectId, equals(0x07000060));
            expect(result.targetEffectId, equals(0x07FE00F0));

            // Uploaded .ZD2 on pedal flash has patched 0x0C, 0x5F, 0x60 & valid CRC32
            final uploaded = h.device.readFile('BITCRUSH.ZD2')!;
            final uploadedParsed = Zd2Parser.parse(
              uploaded,
              sourceFilename: 'BITCRUSH.ZD2',
            );
            expect(uploadedParsed.targetMask, equals(0x00000090));
            expect(uploadedParsed.generation, equals(DeviceGeneration.zoomMsPlus));
            expect(uploadedParsed.groupByte, equals(0x09));
            expect(uploadedParsed.intEffectId, equals(0x07FE00F0));
            expect(uploadedParsed.checksumValid, isTrue);

            // FLST_SEQ.ZT2 registers the effective post-patch ID (0x07FE00F0) & group (0x09)
            final entry = result.flstParseResult.installedEntries
                .singleWhere((e) => e.filename == 'BITCRUSH.ZD2');
            expect(entry.intEffectId, equals(0x07FE00F0));
            expect(entry.groupByte, equals(0x09));

            // Original caller buffer must never be mutated in place
            expect(bitcrushFourBytes, equals(inputSnapshot));
          },
        );

        test(
          'auto-resolves FLST_SEQ.ZT2 ID collision from O -> A when altIndex is free, '
          'and still throws collision when both O and A are occupied',
          () async {
            // BitCrush v1.00 (0x90000000, O = 0x07000050, A = 0x07FE00F1):
            // Default on MS-50G+ is O (0x07000050).
            final bitcrushMsBytes = _buildValidZd2(
              targetMask: 0x00000090,
              version: '1.00',
              groupByte: 0x07,
              effectId: 0x07000050,
              name: 'BitCrush',
              groupName: 'SFX',
            );

            // 1. Only O (0x07000050) is occupied by OTHER.ZD2 -> auto-switches to A (0x07FE00F1)
            final flstOneCollision = buildSyntheticFlstSeq(
              deviceName: 'MS-50G+',
              groups: const [
                (
                  groupByte: 0x07,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'OTHER.ZD2',
                      version: '1.00',
                      effectId: 0x07000050,
                      installed: true,
                    ),
                  ],
                ),
              ],
            );
            final h1 = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstOneCollision,
                'OTHER.ZD2': _buildValidZd2(
                  targetMask: 0x00000090,
                  groupByte: 0x07,
                  effectId: 0x07000050,
                  name: 'OtherFX',
                  groupName: 'SFX',
                ),
              },
            );

            final resolved = await h1.manager.installEffect(
              filename: 'BITCRUSH.ZD2',
              zd2Bytes: bitcrushMsBytes,
              activeFamily: DeviceFamily.zoomMs50gPlus,
              zemDatabase: zemDb,
            );
            expect(resolved.collisionResolvedWithAltIndex, isTrue);
            expect(resolved.wasEffectIdPatched, isTrue);
            expect(resolved.targetEffectId, equals(0x07FE00F1));
            final installedEntry = resolved.flstParseResult.installedEntries
                .singleWhere((e) => e.filename == 'BITCRUSH.ZD2');
            expect(installedEntry.intEffectId, equals(0x07FE00F1));

            // 2. Both O (0x07000050) and A (0x07FE00F1) are occupied -> throws collision
            final flstBothCollisions = buildSyntheticFlstSeq(
              deviceName: 'MS-50G+',
              groups: const [
                (
                  groupByte: 0x07,
                  includeCloseMarker: true,
                  entries: [
                    (
                      filename: 'OTHER.ZD2',
                      version: '1.00',
                      effectId: 0x07000050,
                      installed: true,
                    ),
                    (
                      filename: 'TAKEN_A.ZD2',
                      version: '1.00',
                      effectId: 0x07FE00F1,
                      installed: true,
                    ),
                  ],
                ),
              ],
            );
            final h2 = await createHarness(
              initialFiles: {
                'FLST_SEQ.ZT2': flstBothCollisions,
              },
            );

            await expectLater(
              h2.manager.installEffect(
                filename: 'BITCRUSH.ZD2',
                zd2Bytes: bitcrushMsBytes,
                activeFamily: DeviceFamily.zoomMs50gPlus,
                zemDatabase: zemDb,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>().having(
                  (e) => e.code,
                  'code',
                  ZoomEffectSafetyErrorCode.collision,
                ),
              ),
            );
            expect(
              h2.transport.sentMessages.where(_isWriteOrDeleteSysEx),
              isEmpty,
            );
          },
        );

        test(
          'rejects n / priority 255 (OPTCMP88.ZD2) by default with zero MIDI traffic and allows install when allowIncompatibleOverride is true',
          () async {
            final optCmp88Bytes = _buildValidZd2(
              targetMask: 0x00000008,
              version: '1.00',
              groupByte: 0x01,
              effectId: 0x01090080,
              name: 'OptComp',
              groupName: 'DYNAMICS',
            );
            final snapshot = Uint8List.fromList(optCmp88Bytes);

            final h = await createHarness();

            // Default: rejected pre-flight with incompatibleEffect and zero MIDI traffic
            await expectLater(
              h.manager.installEffect(
                filename: 'OPTCMP88.ZD2',
                zd2Bytes: optCmp88Bytes,
                activeFamily: DeviceFamily.zoomMs60bPlus,
                zemDatabase: zemDb,
              ),
              throwsA(
                isA<ZoomEffectSafetyException>()
                    .having(
                      (e) => e.code,
                      'code',
                      ZoomEffectSafetyErrorCode.incompatibleEffect,
                    )
                    .having(
                      (e) => e.message,
                      'message',
                      contains('incompatible'),
                    ),
              ),
            );
            expect(h.transport.sentMessages, isEmpty);

            // Explicit override: patches 0x0C to MS+ mask and installs cleanly
            final plan = Zd2HeaderPatcher.planRemap(
              parsed: Zd2Parser.parse(
                optCmp88Bytes,
                sourceFilename: 'OPTCMP88.ZD2',
              ),
              targetFamily: DeviceFamily.zoomMs60bPlus,
              zemDatabase: zemDb,
              sourceFilename: 'OPTCMP88.ZD2',
            );
            expect(plan.isIncompatible, isTrue);

            final overrideResult = await h.manager.installEffect(
              filename: 'OPTCMP88.ZD2',
              zd2Bytes: optCmp88Bytes,
              activeFamily: DeviceFamily.zoomMs60bPlus,
              zemDatabase: zemDb,
              remapPlan: plan,
              allowIncompatibleOverride: true,
            );

            expect(overrideResult.wasTargetMaskPatched, isTrue);
            expect(
              overrideResult.parsedEffect.generation,
              equals(DeviceGeneration.zoomMsPlus),
            );
            expect(overrideResult.parsedEffect.checksumValid, isTrue);
            expect(overrideResult.parsedEffect.intEffectId, equals(0x01FE0041));
            expect(
              overrideResult.flstParseResult.installedEntries.any(
                (e) =>
                    e.filename == 'OPTCMP88.ZD2' &&
                    e.intEffectId == 0x01FE0041,
              ),
              isTrue,
            );
            expect(optCmp88Bytes, equals(snapshot));
          },
        );
      });
    });
  }
}
