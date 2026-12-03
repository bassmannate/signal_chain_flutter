import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_metadata_cache.dart';
import 'package:signal_chain_flutter/core/storage/app_storage_paths.dart';

void main() {
  group('HglMetadataCache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgl_metadata_cache_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists per-model <modelDir>/<STEM> metadata to hgl_metadata_cache.json and reloads cleanly', () async {
      final cache = HglMetadataCache.inDirectory(tempDir);
      await cache.load();
      expect(cache.allEntries, isEmpty);

      final changed1 = cache.put(
        'HGL_for_MS60B_Plus',
        'shmr_plt',
        HglEffectMetadata(
          displayName: 'Shimmer Plate',
          description: 'Octave shimmer plate reverb.',
          updatedAt: DateTime.utc(2026, 12, 2, 18, 0, 0),
        ),
      );
      final changed2 = cache.put(
        'HGL_for_MS70CDR_Plus',
        'SHMR_PLT',
        const HglEffectMetadata(
          displayName: 'CDR Shimmer Plate',
          description: 'Stereo shimmer plate for MS-70CDR+.',
        ),
      );
      expect(changed1, isTrue);
      expect(changed2, isTrue);

      // Identical put is a no-op
      expect(
        cache.put(
          'HGL_for_MS60B_Plus',
          'SHMR_PLT',
          const HglEffectMetadata(
            displayName: 'Shimmer Plate',
            description: 'Octave shimmer plate reverb.',
          ),
        ),
        isFalse,
      );

      await cache.save();

      final jsonFile = File('${tempDir.path}/hgl_metadata_cache.json');
      expect(await jsonFile.exists(), isTrue);

      final rawDecoded = jsonDecode(await jsonFile.readAsString()) as Map<String, dynamic>;
      expect(rawDecoded['version'], equals(1));
      final entriesJson = rawDecoded['entries'] as Map<String, dynamic>;
      expect(entriesJson.containsKey('HGL_for_MS60B_Plus/SHMR_PLT'), isTrue);
      expect(entriesJson.containsKey('HGL_for_MS70CDR_Plus/SHMR_PLT'), isTrue);

      // Fresh instance reloads persisted entries with per-model isolation
      final reloaded = HglMetadataCache.inDirectory(tempDir);
      await reloaded.load();
      final ms60b = reloaded.get('HGL_for_MS60B_Plus', 'shmr_plt');
      final ms70cdr = reloaded.get('HGL_for_MS70CDR_Plus', 'SHMR_PLT');

      expect(ms60b?.displayName, equals('Shimmer Plate'));
      expect(ms60b?.description, equals('Octave shimmer plate reverb.'));
      expect(ms70cdr?.displayName, equals('CDR Shimmer Plate'));
      expect(ms70cdr?.description, equals('Stereo shimmer plate for MS-70CDR+.'));
      expect(reloaded.get('HGL_for_MS50G_Plus', 'SHMR_PLT'), isNull);
    });

    test('gracefully ignores missing, empty, corrupt, and malformed cache files', () async {
      // 1. Missing file
      final missingCache = HglMetadataCache.inDirectory(tempDir);
      expect(await missingCache.load(), isEmpty);

      // 2. Corrupt JSON
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      await cacheFile.writeAsString('{corrupt json!!! not closed');
      final corruptCache = HglMetadataCache(file: cacheFile);
      expect(await corruptCache.load(), isEmpty);

      // 3. Non-map root JSON
      await cacheFile.writeAsString('[1, 2, 3]');
      final listCache = HglMetadataCache(file: cacheFile);
      expect(await listCache.load(), isEmpty);

      // 4. Flat-map JSON with mix of valid & malformed entries
      await cacheFile.writeAsString(
        jsonEncode({
          'HGL_for_MS60B_Plus/valid_fx': {
            'displayName': 'Valid Effect',
            'description': 'Clean description',
          },
          'malformed_key_without_slash': {'displayName': 'Ignored'},
          'HGL_for_MS60B_Plus/EMPTY_FX': {'displayName': '   '},
          'HGL_for_MS60B_Plus/BAD_VAL': 'not a map',
        }),
      );
      final partialCache = HglMetadataCache(file: cacheFile);
      final loaded = await partialCache.load();
      expect(loaded.length, equals(1));
      expect(
        partialCache.get('HGL_for_MS60B_Plus', 'VALID_FX')?.displayName,
        equals('Valid Effect'),
      );
      expect(
        partialCache.get('HGL_for_MS60B_Plus', 'VALID_FX')?.description,
        equals('Clean description'),
      );
    });

    test('AppStoragePaths resolves <appStorageDir>/hgl_metadata_cache.json', () {
      final paths = AppStoragePaths.fromRoot(tempDir);
      expect(
        paths.hglMetadataCacheFile.path.replaceAll('\\', '/'),
        equals('${tempDir.path.replaceAll('\\', '/')}/hgl_metadata_cache.json'),
      );
    });

    test('automatically evicts stale CMN <n> entries on load, re-saves cleaned JSON immediately, and rejects CMN writes', () async {
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      await cacheFile.writeAsString(
        jsonEncode({
          'version': 1,
          'entries': {
            'HGL_for_MS200D_Plus/FAT_BST': {
              'displayName': 'CMN 0',
              'description': 'Stale PRME entry',
            },
            'HGL_for_MS200D_Plus/TS_DRV': {
              'displayName': 'cmn12',
            },
            'HGL_for_MS200D_Plus/GOLD_DRV': {
              'displayName': '  CMN   7 ',
            },
            'HGL_for_MS60B_Plus/SHMR_PLT': {
              'displayName': 'Shimmer Plate',
              'description': 'Valid reverb entry.',
            },
          },
        }),
      );

      final cache = HglMetadataCache(file: cacheFile);
      final loaded = await cache.load();

      // Stale CMN entries evicted in memory so they return to unresolved state
      expect(loaded.length, equals(1));
      expect(cache.get('HGL_for_MS200D_Plus', 'FAT_BST'), isNull);
      expect(cache.get('HGL_for_MS200D_Plus', 'TS_DRV'), isNull);
      expect(cache.get('HGL_for_MS200D_Plus', 'GOLD_DRV'), isNull);
      expect(
        cache.get('HGL_for_MS60B_Plus', 'SHMR_PLT')?.displayName,
        equals('Shimmer Plate'),
      );

      // Cleaned hgl_metadata_cache.json was immediately re-saved on disk
      final persisted =
          jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      final persistedEntries = persisted['entries'] as Map<String, dynamic>;
      expect(persistedEntries.keys.toList(), equals(['HGL_for_MS60B_Plus/SHMR_PLT']));

      // Storing new CMN <n> entries is rejected
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'FAT_BST',
          const HglEffectMetadata(
            displayName: 'CMN 0',
            description: 'Should not store',
          ),
        ),
        isFalse,
      );
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'TS_DRV',
          const HglEffectMetadata(displayName: 'cmn 3'),
          overwrite: true,
        ),
        isFalse,
      );
      expect(cache.get('HGL_for_MS200D_Plus', 'FAT_BST'), isNull);

      // inMemory factory also filters out CMN <n> entries
      final memCache = HglMetadataCache.inMemory(
        initialEntries: const {
          'HGL_for_MS200D_Plus/FAT_BST': HglEffectMetadata(displayName: 'CMN 0'),
          'HGL_for_MS200D_Plus/EP_DRV': HglEffectMetadata(displayName: 'EP DRIVE'),
        },
      );
      expect(memCache.get('HGL_for_MS200D_Plus', 'FAT_BST'), isNull);
      expect(
        memCache.get('HGL_for_MS200D_Plus', 'EP_DRV')?.displayName,
        equals('EP DRIVE'),
      );

      // overwrite: true replaces existing displayName and clears stale description
      expect(
        cache.put(
          'HGL_for_MS60B_Plus',
          'SHMR_PLT',
          const HglEffectMetadata(displayName: 'Shimmer Plate V2'),
          overwrite: true,
        ),
        isTrue,
      );
      final updated = cache.get('HGL_for_MS60B_Plus', 'SHMR_PLT');
      expect(updated?.displayName, equals('Shimmer Plate V2'));
      expect(updated?.description, isNull);
    });

    test('evicts/strips stem-identical displayName entries on load, persists description-only on put, and never overwrites human titles with stem codes', () async {
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      await cacheFile.writeAsString(
        jsonEncode({
          'version': 1,
          'entries': {
            'HGL_for_MS200D_Plus/COESC5G1': {
              'displayName': 'COESC5G1',
              'description': 'This booster creates a sound with a mid scoop.',
            },
            'HGL_for_MS200D_Plus/COEMC6G1': {
              'displayName': 'coemc6g1',
            },
            'HGL_for_MS200D_Plus/COEHC6G1': {
              'displayName': 'BRIGHT BOOST',
              'description': 'Adds sparkling treble.',
            },
          },
        }),
      );

      final cache = HglMetadataCache(file: cacheFile);
      await cache.load();

      // COESC5G1 had a valid description: stem-identical displayName is stripped, description preserved
      final coesc = cache.get('HGL_for_MS200D_Plus', 'COESC5G1');
      expect(coesc, isNotNull);
      expect(coesc!.displayName, isNull);
      expect(coesc.hasDisplayName, isFalse);
      expect(
        coesc.description,
        equals('This booster creates a sound with a mid scoop.'),
      );

      // COEMC6G1 had only a stem-identical displayName: completely evicted
      expect(cache.get('HGL_for_MS200D_Plus', 'COEMC6G1'), isNull);

      // COEHC6G1 had a distinct human-readable title: preserved intact
      final coehc = cache.get('HGL_for_MS200D_Plus', 'COEHC6G1');
      expect(coehc?.displayName, equals('BRIGHT BOOST'));
      expect(coehc?.description, equals('Adds sparkling treble.'));

      // Cleaned hgl_metadata_cache.json was immediately re-saved on disk without stem-identical names
      final persisted =
          jsonDecode(await cacheFile.readAsString()) as Map<String, dynamic>;
      final persistedEntries = persisted['entries'] as Map<String, dynamic>;
      expect(persistedEntries.containsKey('HGL_for_MS200D_Plus/COEMC6G1'), isFalse);
      final persistedCoesc =
          persistedEntries['HGL_for_MS200D_Plus/COESC5G1'] as Map<String, dynamic>;
      expect(persistedCoesc.containsKey('displayName'), isFalse);
      expect(
        persistedCoesc['description'],
        equals('This booster creates a sound with a mid scoop.'),
      );

      // Putting a stem-identical displayName without description is rejected
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'COEMC6G1',
          const HglEffectMetadata(displayName: 'COEMC6G1'),
        ),
        isFalse,
      );
      expect(cache.get('HGL_for_MS200D_Plus', 'COEMC6G1'), isNull);

      // Putting a stem-identical displayName WITH description stores ONLY description
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'COEMC6G1',
          const HglEffectMetadata(
            displayName: 'COEMC6G1',
            description: 'Punchy midrange boost.',
          ),
        ),
        isTrue,
      );
      final coemc = cache.get('HGL_for_MS200D_Plus', 'COEMC6G1');
      expect(coemc?.displayName, isNull);
      expect(coemc?.description, equals('Punchy midrange boost.'));

      // Upgrading COESC5G1 with human-readable title preserves existing description
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'COESC5G1',
          const HglEffectMetadata(displayName: 'V SHAPE BOOST'),
        ),
        isTrue,
      );
      expect(
        cache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.displayName,
        equals('V SHAPE BOOST'),
      );
      expect(
        cache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );

      // Even overwrite: true must NEVER overwrite a human-readable displayName with a stem-identical code
      expect(
        cache.put(
          'HGL_for_MS200D_Plus',
          'COESC5G1',
          const HglEffectMetadata(
            displayName: 'COESC5G1',
            description: 'Updated mid-scoop description.',
          ),
          overwrite: true,
        ),
        isTrue,
      );
      expect(
        cache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.displayName,
        equals('V SHAPE BOOST'),
      );
      expect(
        cache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.description,
        equals('Updated mid-scoop description.'),
      );
    });
  });
}

