import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/file_system_custom_effect_repository.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';

void main() {
  group('FileSystemCustomEffectRepository', () {
    late Directory tempDir;
    late FileSystemCustomEffectRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('custom_fx_repo_test_');
      repo = FileSystemCustomEffectRepository.inDirectory(tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    CustomEffectEntry sampleEntry({
      String effectId = '0x04000999',
      String name = 'MY NAM',
      String? version = '1.00',
      String? generationTag = 'zoomMsPlus',
    }) {
      return CustomEffectEntry(
        effectId: effectId,
        name: name,
        version: version,
        description: 'Custom neural amp block',
        sourceFilename: 'MY_NAM.ZD2',
        groupByte: 0x04,
        rawGroupName: 'PREAMP',
        targetMask: 0x00000080,
        generationTag: generationTag,
        dspLoad: 22,
        parameters: const [
          ParameterDescriptor(
            id: 'gain_0',
            name: 'Gain',
            min: 0,
            max: 100,
            defaultValue: 55,
          ),
          ParameterDescriptor(
            id: 'mode_1',
            name: 'Mode',
            min: 0,
            max: 1,
            defaultValue: 0,
            labels: ['LO', 'HI'],
            valueLabels: ['LO', 'HI'],
          ),
        ],
        importedAt: DateTime.utc(2026, 11, 22, 12, 30, 0),
      );
    }

    test('performs atomic write/reload round-trip preserving all fields and parameters', () async {
      expect(await repo.loadAll(), isEmpty);

      final entry = sampleEntry(effectId: '04000999'); // unprefixed lowercase input
      await repo.upsert(entry);

      expect(await repo.storageFile.exists(), isTrue);

      // Reload from a fresh repository instance pointing at the same file
      final reloadedRepo = FileSystemCustomEffectRepository(storageFile: repo.storageFile);
      final loaded = await reloadedRepo.loadAll();

      expect(loaded.length, equals(1));
      final restored = loaded.first;
      expect(restored.effectId, equals('0x04000999'));
      expect(restored.name, equals('MY NAM'));
      expect(restored.version, equals('1.00'));
      expect(restored.description, equals('Custom neural amp block'));
      expect(restored.sourceFilename, equals('MY_NAM.ZD2'));
      expect(restored.groupByte, equals(0x04));
      expect(restored.rawGroupName, equals('PREAMP'));
      expect(restored.targetMask, equals(0x00000080));
      expect(restored.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(restored.dspLoad, equals(22));
      expect(restored.importedAt, equals(DateTime.utc(2026, 11, 22, 12, 30, 0)));
      expect(restored.parameters.length, equals(2));
      expect(restored.parameters[0].name, equals('Gain'));
      expect(restored.parameters[0].defaultValue, equals(55));
      expect(restored.parameters[1].labels, equals(['LO', 'HI']));
    });

    test('upsert overwrites existing entry with same ID and generation scope without duplication', () async {
      await repo.upsert(sampleEntry(name: 'NAM v1', version: '1.00'));
      await repo.upsert(sampleEntry(name: 'NAM v2', version: '2.00'));

      final loaded = await repo.loadAll();
      expect(loaded.length, equals(1));
      expect(loaded.first.name, equals('NAM v2'));
      expect(loaded.first.version, equals('2.00'));
    });

    test('supports deleteById and clear', () async {
      await repo.upsert(sampleEntry(effectId: '0x04000991', name: 'Alpha'));
      await repo.upsert(sampleEntry(effectId: '0x04000992', name: 'Beta'));

      expect((await repo.loadAll()).length, equals(2));

      await repo.deleteById('0x04000991');
      final afterDelete = await repo.loadAll();
      expect(afterDelete.length, equals(1));
      expect(afterDelete.first.effectId, equals('0x04000992'));

      await repo.clear();
      expect(await repo.loadAll(), isEmpty);
    });

    test('recovers gracefully from corrupted or truncated JSON file', () async {
      await repo.storageFile.parent.create(recursive: true);
      await repo.storageFile.writeAsString('{broken json [');

      expect(await repo.loadAll(), isEmpty);

      // Subsequent upsert overwrites the corrupt file cleanly
      await repo.upsert(sampleEntry(name: 'Recovered FX'));
      final loaded = await repo.loadAll();
      expect(loaded.length, equals(1));
      expect(loaded.first.name, equals('Recovered FX'));
    });

    test(
      'stores, loads, checks, and deletes raw .ZD2 binaries atomically while staying backwards-compatible with metadata-only entries',
      () async {
        final metaOnly = sampleEntry(effectId: '0x04000910', name: 'Legacy Meta');
        await repo.upsert(metaOnly);

        expect(await repo.hasBinary('0x04000910', generationTag: 'zoomMsPlus'), isFalse);
        expect(await repo.loadBinary('0x04000910', generationTag: 'zoomMsPlus'), isNull);

        final rawBytes = Uint8List.fromList(
          List<int>.generate(256, (i) => (i * 31 + 7) & 0xFF),
        );
        final withBinary = sampleEntry(effectId: '0x04000911', name: 'With Binary');
        await repo.upsert(withBinary, rawBytes: rawBytes);

        // Verify <customEffectsDir>/binaries/<sanitizedKey>.ZD2 exists on disk with zero leftover .tmp_
        expect(await repo.binariesDir.exists(), isTrue);
        final binFiles = repo.binariesDir.listSync();
        expect(binFiles.where((f) => f.path.contains('.tmp_')), isEmpty);
        expect(
          File(
            '${repo.binariesDir.path}${Platform.pathSeparator}0x04000911_zoomMsPlus.ZD2',
          ).existsSync(),
          isTrue,
        );

        expect(await repo.hasBinary('0x04000911', generationTag: 'zoomMsPlus'), isTrue);
        expect(await repo.hasBinary('0x04000911'), isTrue);
        expect(
          await repo.loadBinary('0x04000911', generationTag: 'zoomMsPlus'),
          equals(rawBytes),
        );

        // deleteBinary removes binary without removing metadata
        await repo.deleteBinary('0x04000911', generationTag: 'zoomMsPlus');
        expect(await repo.hasBinary('0x04000911', generationTag: 'zoomMsPlus'), isFalse);
        expect((await repo.loadAll()).length, equals(2));

        // saveBinary + deleteById cleans up both metadata and binary
        await repo.saveBinary('0x04000911', rawBytes, generationTag: 'zoomMsPlus');
        expect(await repo.hasBinary('0x04000911', generationTag: 'zoomMsPlus'), isTrue);
        await repo.deleteById('0x04000911');
        expect(await repo.hasBinary('0x04000911', generationTag: 'zoomMsPlus'), isFalse);
        expect((await repo.loadAll()).map((e) => e.effectId), equals(['0x04000910']));
      },
    );

    test(
      'serializes and deserializes companion .ZIC metadata/bytes with full backward compatibility for legacy entries',
      () async {
        // 1. Write a legacy v1 custom_effects.json with no zicFilename / zicPath fields
        await repo.storageFile.parent.create(recursive: true);
        await repo.storageFile.writeAsString(json.encode({
          'version': 1,
          'effects': [
            {
              'effectId': '0x04000777',
              'name': 'Legacy FX',
              'sourceFilename': 'LEGACY.ZD2',
              'groupByte': 4,
              'rawGroupName': 'PREAMP',
              'targetMask': 0x00000080,
              'generationTag': 'zoomMsPlus',
              'dspLoad': 15,
              'parameters': [],
              'importedAt': '2026-01-01T00:00:00.000Z',
            },
          ],
        }));

        final legacyLoaded = await repo.loadAll();
        expect(legacyLoaded.length, equals(1));
        expect(legacyLoaded.first.hasZic, isFalse);
        expect(legacyLoaded.first.zicFilename, isNull);
        expect(legacyLoaded.first.zicPath, isNull);

        // 2. Upsert a new entry paired with companion .ZIC bytes
        final zicBytes = Uint8List.fromList([0x5A, 0x49, 0x43, 0x31, 10, 20, 30, 40]);
        final zd2Bytes = Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46, 1, 2, 3, 4]);
        final withZic = sampleEntry(
          effectId: '0x04000888',
          name: 'Shimmer Plate',
        ).copyWith(
          sourceFilename: 'SHMR_PLT.ZD2',
          zicFilename: CustomEffectEntry.deriveZicFilename('SHMR_PLT.ZD2'),
        );
        await repo.upsert(withZic, rawBytes: zd2Bytes, zicBytes: zicBytes);

        expect(
          File(
            '${repo.binariesDir.path}${Platform.pathSeparator}0x04000888_zoomMsPlus.ZIC',
          ).existsSync(),
          isTrue,
        );

        final reloaded = await FileSystemCustomEffectRepository(
          storageFile: repo.storageFile,
        ).loadAll();
        final restored = reloaded.firstWhere((e) => e.effectId == '0x04000888');
        expect(restored.hasZic, isTrue);
        expect(restored.zicFilename, equals('SHMR_PLT.ZIC'));
        expect(restored.zicPath, equals('binaries/0x04000888_zoomMsPlus.ZIC'));
        expect(
          await repo.hasZic('0x04000888', generationTag: 'zoomMsPlus'),
          isTrue,
        );
        expect(
          await repo.loadZic('0x04000888', generationTag: 'zoomMsPlus'),
          equals(zicBytes),
        );

        // deleteById removes both .ZD2 and .ZIC binaries
        await repo.deleteById('0x04000888', generationTag: 'zoomMsPlus');
        expect(await repo.hasZic('0x04000888', generationTag: 'zoomMsPlus'), isFalse);
        expect(await repo.loadZic('0x04000888', generationTag: 'zoomMsPlus'), isNull);
      },
    );

    test(
      'auto-heals stale or mismatched generationTag from targetMask on load and persists healed JSON + migrates binaries',
      () async {
        await repo.storageFile.parent.create(recursive: true);
        await repo.binariesDir.create(recursive: true);

        final staleZd2Bytes = Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46, 9, 9]);
        final staleZicBytes = Uint8List.fromList([0x5A, 0x49, 0x43, 0x00, 7, 7]);
        await File(
          '${repo.binariesDir.path}${Platform.pathSeparator}0x04000501_zoomFour.ZD2',
        ).writeAsBytes(staleZd2Bytes);
        await File(
          '${repo.binariesDir.path}${Platform.pathSeparator}0x04000501_zoomFour.ZIC',
        ).writeAsBytes(staleZicBytes);

        await repo.storageFile.writeAsString(json.encode({
          'version': 1,
          'effects': [
            {
              // MS+ targetMask (0x0080) erroneously tagged as zoomFour
              'effectId': '0x04000501',
              'name': 'Stale MS Plus',
              'sourceFilename': 'STALE_MS.ZD2',
              'zicFilename': 'STALE_MS.ZIC',
              'zicPath': 'binaries/0x04000501_zoomFour.ZIC',
              'targetMask': 0x00000080,
              'generationTag': 'zoomFour',
              'parameters': [],
              'importedAt': '2026-01-01T00:00:00.000Z',
            },
            {
              // Zoom Four targetMask (0x0001) with missing/null generationTag
              'effectId': '0x04000502',
              'name': 'Stale Four',
              'sourceFilename': 'STALE_4.ZD2',
              'targetMask': 0x00000001,
              'parameters': [],
              'importedAt': '2026-01-01T00:00:00.000Z',
            },
            {
              // MS-200D+ / MS-80IR+ mask (0x0300) with null generationTag
              'effectId': '0x04000503',
              'name': 'Stale MS200',
              'sourceFilename': 'STALE_2.ZD2',
              'targetMask': 0x00000300,
              'parameters': [],
              'importedAt': '2026-01-01T00:00:00.000Z',
            },
          ],
        }));

        final loaded = await repo.loadAll();
        expect(loaded.length, equals(3));

        final ms = loaded.firstWhere((e) => e.effectId == '0x04000501');
        expect(ms.generationTag, equals('zoomMsPlus'));
        expect(ms.generation, equals(DeviceGeneration.zoomMsPlus));
        expect(ms.zicPath, equals('binaries/0x04000501_zoomMsPlus.ZIC'));
        expect(
          await repo.loadBinary('0x04000501', generationTag: 'zoomMsPlus'),
          equals(staleZd2Bytes),
        );
        expect(
          await repo.loadZic('0x04000501', generationTag: 'zoomMsPlus'),
          equals(staleZicBytes),
        );

        final four = loaded.firstWhere((e) => e.effectId == '0x04000502');
        expect(four.generationTag, equals('zoomFour'));
        expect(four.generation, equals(DeviceGeneration.zoomFour));

        final ms200 = loaded.firstWhere((e) => e.effectId == '0x04000503');
        expect(ms200.generationTag, equals('zoomMsPlus'));

        // Verify healed generationTag values were persisted back to disk!
        final rawJson =
            json.decode(await repo.storageFile.readAsString()) as Map<String, dynamic>;
        final persistedList =
            (rawJson['effects'] as List).cast<Map<String, dynamic>>();
        final persistedMs = persistedList.firstWhere(
          (m) => m['effectId'] == '0x04000501',
        );
        final persistedFour = persistedList.firstWhere(
          (m) => m['effectId'] == '0x04000502',
        );
        expect(persistedMs['generationTag'], equals('zoomMsPlus'));
        expect(persistedFour['generationTag'], equals('zoomFour'));
      },
    );
  });

  group('InMemoryCustomEffectRepository', () {
    test('supports loadAll, upsert overwrite, deleteById, clear, and defensive binary storage', () async {
      final repo = InMemoryCustomEffectRepository();
      final raw = Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46, 1, 2, 3]);
      final entry = CustomEffectEntry(
        effectId: '0x01000099',
        name: 'Mem FX',
        importedAt: DateTime.utc(2026, 1, 1),
      );
      await repo.upsert(entry, rawBytes: raw);
      raw[4] = 99; // Mutating caller buffer must not mutate persisted binary

      expect((await repo.loadAll()).length, equals(1));
      expect(await repo.hasBinary('0x01000099'), isTrue);
      expect(
        await repo.loadBinary('0x01000099'),
        equals(Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46, 1, 2, 3])),
      );

      await repo.upsert(entry.copyWith(name: 'Mem FX Updated'));
      final updated = await repo.loadAll();
      expect(updated.length, equals(1));
      expect(updated.first.name, equals('Mem FX Updated'));
      expect(await repo.hasBinary('0x01000099'), isTrue);

      await repo.deleteById('01000099');
      expect(await repo.loadAll(), isEmpty);
      expect(await repo.hasBinary('0x01000099'), isFalse);
      expect(await repo.loadBinary('0x01000099'), isNull);
    });
  });
}

