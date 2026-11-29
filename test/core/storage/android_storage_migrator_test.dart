import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/storage/android_storage_migrator.dart';

void main() {
  late Directory testSandbox;
  late Directory legacyRoot;
  late Directory destRoot;
  late AppDiagnosticsLog log;

  setUp(() {
    testSandbox = Directory.systemTemp.createTempSync('sc_android_mig_test_');
    legacyRoot = Directory('${testSandbox.path}/legacy_temp/signal_chain_flutter');
    destRoot = Directory('${testSandbox.path}/files');
    log = AppDiagnosticsLog(mirrorToDebugPrint: false);
  });

  tearDown(() {
    if (testSandbox.existsSync()) {
      testSandbox.deleteSync(recursive: true);
    }
  });

  File writeFileSync(
    Directory root,
    String relativePath,
    String content, {
    DateTime? modified,
  }) {
    final file = File('${root.path}/$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content, flush: true);
    if (modified != null) {
      file.setLastModifiedSync(modified);
    }
    return file;
  }

  group('AndroidStorageMigrator', () {
    test('copies nested presets, setlists, custom_effects, and preferences.json non-destructively and writes marker', () async {
      writeFileSync(legacyRoot, 'presets/slap.json', '{"name":"Slap"}');
      writeFileSync(legacyRoot, 'presets/banks/bank_a.json', '{"name":"Bank A"}');
      writeFileSync(legacyRoot, 'setlists/gig_night.json', '{"name":"Gig"}');
      writeFileSync(legacyRoot, 'custom_effects/custom_effects.json', '{"effects":[]}');
      writeFileSync(legacyRoot, 'preferences.json', '{"defaultExportFormat":"nativeJson"}');

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final result = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );

      expect(result.migratedCount, equals(5));
      expect(result.skippedCount, equals(0));
      expect(result.errorCount, equals(0));
      expect(result.alreadyCompleted, isFalse);
      expect(result.usedFallback, isFalse);

      // Destination files exist with exact content
      expect(File('${destRoot.path}/presets/slap.json').readAsStringSync(), equals('{"name":"Slap"}'));
      expect(
        File('${destRoot.path}/presets/banks/bank_a.json').readAsStringSync(),
        equals('{"name":"Bank A"}'),
      );
      expect(
        File('${destRoot.path}/setlists/gig_night.json').readAsStringSync(),
        equals('{"name":"Gig"}'),
      );
      expect(
        File('${destRoot.path}/custom_effects/custom_effects.json').readAsStringSync(),
        equals('{"effects":[]}'),
      );
      expect(
        File('${destRoot.path}/preferences.json').readAsStringSync(),
        equals('{"defaultExportFormat":"nativeJson"}'),
      );

      // Legacy files remain untouched (non-destructive)
      expect(File('${legacyRoot.path}/presets/slap.json').existsSync(), isTrue);
      expect(File('${legacyRoot.path}/presets/banks/bank_a.json').existsSync(), isTrue);
      expect(File('${legacyRoot.path}/setlists/gig_night.json').existsSync(), isTrue);
      expect(File('${legacyRoot.path}/custom_effects/custom_effects.json').existsSync(), isTrue);
      expect(File('${legacyRoot.path}/preferences.json').existsSync(), isTrue);

      // Marker created and logged to diagnostics
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isTrue,
      );
      expect(log.entries.any((e) => e.category == 'Storage' && e.level == DiagnosticLogLevel.info), isTrue);
    });

    test('conflict handling preserves newer or equal destination files and overwrites older destination files', () async {
      final tOld = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final tMid = DateTime.utc(2026, 1, 1, 12, 0, 10);
      final tNew = DateTime.utc(2026, 1, 1, 12, 0, 20);

      // 1. Existing destination is strictly newer -> preserve destination
      writeFileSync(legacyRoot, 'presets/newer_dest.json', 'legacy_old', modified: tOld);
      writeFileSync(destRoot, 'presets/newer_dest.json', 'dest_new', modified: tNew);

      // 2. Existing destination is strictly older -> overwrite from legacy
      writeFileSync(legacyRoot, 'presets/newer_src.json', 'legacy_new', modified: tNew);
      writeFileSync(destRoot, 'presets/newer_src.json', 'dest_old', modified: tOld);

      // 3. Equal timestamp -> preserve destination
      writeFileSync(legacyRoot, 'preferences.json', 'legacy_eq', modified: tMid);
      writeFileSync(destRoot, 'preferences.json', 'dest_eq', modified: tMid);

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final result = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );

      expect(result.migratedCount, equals(1));
      expect(result.skippedCount, equals(2));
      expect(result.errorCount, equals(0));

      expect(
        File('${destRoot.path}/presets/newer_dest.json').readAsStringSync(),
        equals('dest_new'),
      );
      expect(
        File('${destRoot.path}/presets/newer_src.json').readAsStringSync(),
        equals('legacy_new'),
      );
      expect(
        File('${destRoot.path}/preferences.json').readAsStringSync(),
        equals('dest_eq'),
      );
    });

    test('idempotency prevents re-migration and does not resurrect user-deleted destination files', () async {
      writeFileSync(legacyRoot, 'presets/keep.json', 'keep');
      writeFileSync(legacyRoot, 'presets/delete_later.json', 'deleted');

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final first = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );
      expect(first.migratedCount, equals(2));
      expect(first.alreadyCompleted, isFalse);

      // User later deletes a migrated preset from persistent storage
      final deletedFile = File('${destRoot.path}/presets/delete_later.json');
      expect(deletedFile.existsSync(), isTrue);
      deletedFile.deleteSync();
      expect(deletedFile.existsSync(), isFalse);

      // Second run must be a no-op and must not resurrect the deleted file
      final second = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );
      expect(second.alreadyCompleted, isTrue);
      expect(second.migratedCount, equals(0));
      expect(second.skippedCount, equals(0));
      expect(second.errorCount, equals(0));
      expect(deletedFile.existsSync(), isFalse);
      expect(File('${destRoot.path}/presets/keep.json').existsSync(), isTrue);
    });

    test('no-ops cleanly when legacy directory is missing', () async {
      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final result = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );

      expect(result.migratedCount, equals(0));
      expect(result.skippedCount, equals(0));
      expect(result.errorCount, equals(0));
      expect(result.alreadyCompleted, isFalse);
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isFalse,
      );
    });

    test('handles empty legacy directory by writing completion marker', () async {
      legacyRoot.createSync(recursive: true);

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final first = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );

      expect(first.migratedCount, equals(0));
      expect(first.skippedCount, equals(0));
      expect(first.errorCount, equals(0));
      expect(first.alreadyCompleted, isFalse);
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isTrue,
      );

      final second = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );
      expect(second.alreadyCompleted, isTrue);
    });

    test('no-ops without marker when source and destination resolve to the same canonical path', () async {
      writeFileSync(legacyRoot, 'presets/a.json', 'a');

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final samePathResult = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: Directory('${legacyRoot.path}/.'),
      );

      expect(samePathResult.migratedCount, equals(0));
      expect(samePathResult.alreadyCompleted, isFalse);
      expect(
        File('${legacyRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isFalse,
      );
      expect(log.entries.any((e) => e.level == DiagnosticLogLevel.warn), isTrue);

      if (!Platform.isWindows) {
        final symlinkRoot = Directory('${testSandbox.path}/symlink_root');
        Link(symlinkRoot.path).createSync(legacyRoot.path);

        final symlinkResult = await migrator.migrate(
          legacyRoot: legacyRoot,
          destinationRoot: symlinkRoot,
        );
        expect(symlinkResult.migratedCount, equals(0));
        expect(
          File('${legacyRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
          isFalse,
        );
      }
    });

    test('no-ops without marker when usedFallback is true', () async {
      writeFileSync(legacyRoot, 'presets/a.json', 'a');

      final migrator = AndroidStorageMigrator(diagnosticsLog: log);
      final result = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
        usedFallback: true,
      );

      expect(result.usedFallback, isTrue);
      expect(result.migratedCount, equals(0));
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isFalse,
      );
      expect(log.entries.single.level, equals(DiagnosticLogLevel.warn));
    });

    test('continues past per-file errors and withholds marker until a clean run succeeds', () async {
      writeFileSync(legacyRoot, 'presets/good_1.json', 'good1');
      writeFileSync(legacyRoot, 'presets/bad.json', 'bad');
      writeFileSync(legacyRoot, 'setlists/good_2.json', 'good2');

      var failBadFile = true;
      final migrator = AndroidStorageMigrator(
        diagnosticsLog: log,
        copyFile: (source, destination) async {
          if (failBadFile && source.path.endsWith('bad.json')) {
            throw const FileSystemException('Simulated I/O failure');
          }
          await destination.parent.create(recursive: true);
          await destination.writeAsBytes(await source.readAsBytes(), flush: true);
        },
      );

      final first = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );

      expect(first.migratedCount, equals(2));
      expect(first.errorCount, equals(1));
      expect(first.alreadyCompleted, isFalse);
      expect(File('${destRoot.path}/presets/good_1.json').existsSync(), isTrue);
      expect(File('${destRoot.path}/setlists/good_2.json').existsSync(), isTrue);
      expect(File('${destRoot.path}/presets/bad.json').existsSync(), isFalse);
      // Marker must NOT be written when errors occurred
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isFalse,
      );
      expect(log.entries.any((e) => e.level == DiagnosticLogLevel.warn), isTrue);

      // Once the bad file recovers, a retry migrates it and writes the marker
      failBadFile = false;
      final retry = await migrator.migrate(
        legacyRoot: legacyRoot,
        destinationRoot: destRoot,
      );
      expect(retry.migratedCount, equals(1));
      expect(retry.skippedCount, equals(2));
      expect(retry.errorCount, equals(0));
      expect(File('${destRoot.path}/presets/bad.json').existsSync(), isTrue);
      expect(
        File('${destRoot.path}/${AndroidStorageMigrator.markerFileName}').existsSync(),
        isTrue,
      );
    });
  });
}

