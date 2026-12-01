import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/storage/app_storage_paths.dart';
import 'package:signal_chain_flutter/core/storage/file_system_flst_backup_repository.dart';
import 'package:signal_chain_flutter/core/storage/flst_backup_repository.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

void main() {
  group('AppStoragePaths.flstBackupsDir & FlstBackupRepository', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('flst_backup_test_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('AppStoragePaths resolves <storageRoot>/backups/flst_seq, backups/zd2, and backups/zic', () {
      final sep = Platform.pathSeparator;
      final paths = AppStoragePaths.fromRoot(tempRoot);
      expect(
        paths.flstBackupsDir.path,
        equals('${tempRoot.path}${sep}backups${sep}flst_seq'),
      );
      expect(
        paths.zd2BackupsDir.path,
        equals('${tempRoot.path}${sep}backups${sep}zd2'),
      );
      expect(
        paths.zicBackupsDir.path,
        equals('${tempRoot.path}${sep}backups${sep}zic'),
      );
    });

    test('modelNameForDeviceFamily maps active device families to concise backup identifiers', () {
      expect(
        FlstBackupRepository.sanitizeModelName(
          FlstBackupRepository.modelNameForDeviceFamily(DeviceFamily.zoomMs60bPlus),
        ),
        equals('MS_60B_PLUS'),
      );
      expect(
        FlstBackupRepository.sanitizeModelName(
          FlstBackupRepository.modelNameForDeviceFamily(DeviceFamily.zoomMs50gPlus),
        ),
        equals('MS_50G_PLUS'),
      );
      expect(
        FlstBackupRepository.sanitizeModelName(
          FlstBackupRepository.modelNameForDeviceFamily(DeviceFamily.zoomMs70cdrPlus),
        ),
        equals('MS_70CDR_PLUS'),
      );
      expect(
        FlstBackupRepository.sanitizeModelName(
          FlstBackupRepository.modelNameForDeviceFamily(DeviceFamily.zoomB1xFour),
        ),
        equals('B1X_FOUR'),
      );
    });

    test(
      'FileSystemFlstBackupRepository writes atomic immutable timestamped backups, lists newest-first, reads bytes, and blocks traversal',
      () async {
        final paths = AppStoragePaths.fromRoot(tempRoot);
        final repo = FileSystemFlstBackupRepository(
          backupsDir: paths.flstBackupsDir,
        );

        expect(await repo.listBackups(), isEmpty);

        final payload1 = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
        final payload2 = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2]);
        final payloadCollision = Uint8List.fromList([42, 43]);

        final t1 = DateTime.utc(2026, 11, 29, 18, 0, 0, 123, 456);
        final t2 = DateTime.utc(2026, 11, 29, 19, 30, 0, 0, 0);

        final b1 = await repo.saveBackup(
          modelName: 'MS-60B+',
          bytes: payload1,
          timestamp: t1,
        );
        final b2 = await repo.saveBackup(
          modelName: 'B1X FOUR',
          bytes: payload2,
          timestamp: t2,
        );
        // Same timestamp & model must NOT overwrite b1 — gets immutable ordinal suffix
        final b1Dup = await repo.saveBackup(
          modelName: 'MS-60B+',
          bytes: payloadCollision,
          timestamp: t1,
        );

        expect(
          b1.filename,
          equals('MS_60B_PLUS_20261129T180000_123456Z_FLST_SEQ.ZT2'),
        );
        expect(
          b2.filename,
          equals('B1X_FOUR_20261129T193000_000000Z_FLST_SEQ.ZT2'),
        );
        expect(
          b1Dup.filename,
          equals('MS_60B_PLUS_20261129T180000_123456Z_2_FLST_SEQ.ZT2'),
        );

        // Verify no leftover .tmp_ files exist
        final rawDirFiles = paths.flstBackupsDir.listSync();
        expect(
          rawDirFiles.where((f) => f.path.contains('.tmp_')),
          isEmpty,
        );

        final listed = await repo.listBackups();
        expect(listed.length, equals(3));
        // Newest-first ordering: t2 before t1
        expect(listed.first.filename, equals(b2.filename));
        expect(listed.first.byteLength, equals(payload2.length));

        expect(await repo.readBackup(b1.filename), equals(payload1));
        expect(await repo.readBackup(b2.filename), equals(payload2));
        expect(await repo.readBackup(b1Dup.filename), equals(payloadCollision));

        // Path traversal / missing file returns null safely
        expect(await repo.readBackup('../secret.txt'), isNull);
        expect(await repo.readBackup('NON_EXISTENT_FLST_SEQ.ZT2'), isNull);
      },
    );

    test(
      'InMemoryFlstBackupRepository stores defensive copies without touching disk',
      () async {
        final repo = InMemoryFlstBackupRepository();
        final mutableInput = Uint8List.fromList([10, 20, 30]);
        final ts = DateTime.utc(2026, 11, 29, 20, 0, 0);

        final saved = await repo.saveBackup(
          modelName: 'MS-70CDR+',
          bytes: mutableInput,
          timestamp: ts,
        );
        // Mutating caller's buffer must not mutate stored backup
        mutableInput[0] = 99;

        final readBack = await repo.readBackup(saved.filename);
        expect(readBack, equals(Uint8List.fromList([10, 20, 30])));
        expect((await repo.listBackups()).single.sanitizedModel, equals('MS_70CDR_PLUS'));
        expect(await Directory('${tempRoot.path}/backups').exists(), isFalse);
      },
    );

    test(
      'FileSystemFlstBackupRepository atomically saves, lists, filters, and loads timestamped .ZD2 backups without overwriting collisions',
      () async {
        final paths = AppStoragePaths.fromRoot(tempRoot);
        final repo = FileSystemFlstBackupRepository(
          backupsDir: paths.flstBackupsDir,
          zd2BackupsDir: paths.zd2BackupsDir,
        );

        expect(await repo.listZd2Backups(), isEmpty);

        final zd2V1 = Uint8List.fromList(
          List<int>.generate(128, (i) => (i * 3 + 1) & 0xFF),
        );
        final zd2V2Collision = Uint8List.fromList(
          List<int>.generate(64, (i) => (0xFF - i) & 0xFF),
        );
        final otherZd2 = Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46, 0x01, 0x02]);

        final t1 = DateTime.utc(2026, 11, 29, 21, 15, 30, 654, 321);
        final t2 = DateTime.utc(2026, 11, 29, 22, 0, 0, 0, 0);

        final saved1 = await repo.saveZd2Backup(
          modelName: 'MS-60B+',
          zd2Filename: 'bpm_mdl.zd2',
          bytes: zd2V1,
          timestamp: t1,
        );
        final saved1Collision = await repo.saveZd2Backup(
          modelName: 'MS-60B+',
          zd2Filename: 'BPM_MDL.ZD2',
          bytes: zd2V2Collision,
          timestamp: t1,
        );
        final savedOther = await repo.saveZd2Backup(
          modelName: 'B1X FOUR',
          zd2Filename: 'COMP.ZD2',
          bytes: otherZd2,
          timestamp: t2,
        );

        expect(
          saved1.filename,
          equals('MS_60B_PLUS_20261129T211530_654321Z_BPM_MDL.ZD2'),
        );
        expect(saved1.originalFilename, equals('BPM_MDL.ZD2'));
        expect(saved1.sanitizedModel, equals('MS_60B_PLUS'));

        // Collision at identical timestamp + model + filename never overwrites saved1
        expect(
          saved1Collision.filename,
          equals('MS_60B_PLUS_20261129T211530_654321Z_2_BPM_MDL.ZD2'),
        );
        expect(
          savedOther.filename,
          equals('B1X_FOUR_20261129T220000_000000Z_COMP.ZD2'),
        );

        // Zero leftover .tmp_ files in backups/zd2
        final rawFiles = paths.zd2BackupsDir.listSync();
        expect(rawFiles.where((f) => f.path.contains('.tmp_')), isEmpty);
        expect(rawFiles.length, equals(3));

        // Both original and collision payloads remain intact on disk
        expect(await repo.readZd2Backup(saved1.filename), equals(zd2V1));
        expect(
          await repo.readZd2Backup(saved1Collision.filename),
          equals(zd2V2Collision),
        );
        expect(await repo.readZd2Backup(savedOther.filename), equals(otherZd2));

        // Newest-first listing & case-insensitive originalFilename filtering
        final allListed = await repo.listZd2Backups();
        expect(allListed.length, equals(3));
        expect(allListed.first.filename, equals(savedOther.filename));

        final filteredBpm = await repo.listZd2Backups(
          originalFilename: 'bpm_mdl.zd2',
        );
        expect(filteredBpm.length, equals(2));
        expect(
          filteredBpm.every((e) => e.originalFilename == 'BPM_MDL.ZD2'),
          isTrue,
        );

        // Traversal & missing file checks
        expect(await repo.readZd2Backup('../BPM_MDL.ZD2'), isNull);
        expect(await repo.readZd2Backup('MISSING.ZD2'), isNull);
      },
    );

    test(
      'InMemoryFlstBackupRepository isolates .ZD2 backups in memory with collision safety and defensive copies',
      () async {
        final repo = InMemoryFlstBackupRepository();
        final mutable = Uint8List.fromList([7, 8, 9, 10]);
        final ts = DateTime.utc(2026, 11, 29, 23, 0, 0);

        final first = await repo.saveZd2Backup(
          modelName: 'MS-50G+',
          zd2Filename: 'DRIVE.ZD2',
          bytes: mutable,
          timestamp: ts,
        );
        mutable[0] = 0xAA;

        final second = await repo.saveZd2Backup(
          modelName: 'MS-50G+',
          zd2Filename: 'DRIVE.ZD2',
          bytes: Uint8List.fromList([1, 2]),
          timestamp: ts,
        );

        expect(first.filename, isNot(equals(second.filename)));
        expect(
          await repo.readZd2Backup(first.filename),
          equals(Uint8List.fromList([7, 8, 9, 10])),
        );
        expect(
          await repo.readZd2Backup(second.filename),
          equals(Uint8List.fromList([1, 2])),
        );
        expect((await repo.listZd2Backups()).length, equals(2));
        expect(await Directory('${tempRoot.path}/backups').exists(), isFalse);
      },
    );

    test(
      'FileSystemFlstBackupRepository atomically saves, lists, filters, and loads timestamped .ZIC backups under backups/zic',
      () async {
        final paths = AppStoragePaths.fromRoot(tempRoot);
        final repo = FileSystemFlstBackupRepository(
          backupsDir: paths.flstBackupsDir,
          zd2BackupsDir: paths.zd2BackupsDir,
          zicBackupsDir: paths.zicBackupsDir,
        );

        expect(await repo.listZicBackups(), isEmpty);

        final zicV1 = Uint8List.fromList([0x5A, 0x49, 0x43, 1, 2, 3, 4]);
        final zicV2 = Uint8List.fromList([0x5A, 0x49, 0x43, 9, 8, 7]);
        final ts = DateTime.utc(2026, 11, 30, 12, 0, 0, 111, 222);

        final modelName = FlstBackupRepository.modelNameForDeviceFamily(
          DeviceFamily.zoomMs60bPlus,
        );
        final first = await repo.saveZicBackup(
          modelName: modelName,
          zicFilename: 'shmr_plt.zic',
          bytes: zicV1,
          timestamp: ts,
        );
        final collision = await repo.saveZicBackup(
          modelName: modelName,
          zicFilename: 'SHMR_PLT.ZIC',
          bytes: zicV2,
          timestamp: ts,
        );

        expect(
          first.filename,
          equals('MS_60B_PLUS_20261130T120000_111222Z_SHMR_PLT.ZIC'),
        );
        expect(first.sanitizedModel, equals('MS_60B_PLUS'));
        expect(first.originalFilename, equals('SHMR_PLT.ZIC'));
        expect(
          collision.filename,
          equals('MS_60B_PLUS_20261130T120000_111222Z_2_SHMR_PLT.ZIC'),
        );

        expect(await repo.readZicBackup(first.filename), equals(zicV1));
        expect(await repo.readZicBackup(collision.filename), equals(zicV2));
        expect(
          (await repo.listZicBackups(originalFilename: 'shmr_plt.zic')).length,
          equals(2),
        );
        expect(await repo.readZicBackup('../SHMR_PLT.ZIC'), isNull);
      },
    );
  });
}

