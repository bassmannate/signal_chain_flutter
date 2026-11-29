import 'dart:convert';
import 'dart:io';

import '../diagnostics/app_diagnostics_log.dart';

/// Structured summary returned by [AndroidStorageMigrator.migrate].
class AndroidStorageMigrationResult {
  final int migratedCount;
  final int skippedCount;
  final int errorCount;
  final bool alreadyCompleted;
  final bool usedFallback;
  final String sourcePath;
  final String destinationPath;

  const AndroidStorageMigrationResult({
    required this.migratedCount,
    required this.skippedCount,
    required this.errorCount,
    required this.alreadyCompleted,
    required this.usedFallback,
    required this.sourcePath,
    required this.destinationPath,
  });
}

/// Performs a one-time, non-destructive migration of user data from the legacy
/// Android temp directory (`<temp>/signal_chain_flutter/`) into persistent
/// internal storage (`context.filesDir`).
class AndroidStorageMigrator {
  static const String markerFileName = '.android_temp_migration_v1';
  static const List<String> managedSubdirectories = [
    'presets',
    'setlists',
    'custom_effects',
  ];
  static const String preferencesFileName = 'preferences.json';
  static const String logCategory = 'Storage';

  final AppDiagnosticsLog _diagnosticsLog;
  final Future<void> Function(File source, File destination)? _copyFileOverride;
  int _tempCounter = 0;

  AndroidStorageMigrator({
    AppDiagnosticsLog? diagnosticsLog,
    Future<void> Function(File source, File destination)? copyFile,
  }) : _diagnosticsLog = diagnosticsLog ?? AppDiagnosticsLog.instance,
       _copyFileOverride = copyFile;

  /// Migrates `presets/`, `setlists/`, `custom_effects/`, and
  /// `preferences.json` from [legacyRoot] to [destinationRoot].
  ///
  /// Never deletes files from [legacyRoot]. Writes [markerFileName] into
  /// [destinationRoot] only when the pass completes with zero errors.
  Future<AndroidStorageMigrationResult> migrate({
    required Directory legacyRoot,
    required Directory destinationRoot,
    bool usedFallback = false,
  }) async {
    final sep = Platform.pathSeparator;

    if (usedFallback) {
      _diagnosticsLog.warn(
        logCategory,
        'Skipping Android storage migration because fallback temp storage is active (${destinationRoot.path}).',
      );
      return AndroidStorageMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        errorCount: 0,
        alreadyCompleted: false,
        usedFallback: true,
        sourcePath: legacyRoot.path,
        destinationPath: destinationRoot.path,
      );
    }

    final canonicalSource = _canonicalDirectoryPath(legacyRoot);
    final canonicalDest = _canonicalDirectoryPath(destinationRoot);
    if (canonicalSource == canonicalDest) {
      _diagnosticsLog.warn(
        logCategory,
        'Skipping Android storage migration because source and destination resolve to the same path ($canonicalDest).',
      );
      return AndroidStorageMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        errorCount: 0,
        alreadyCompleted: false,
        usedFallback: false,
        sourcePath: legacyRoot.path,
        destinationPath: destinationRoot.path,
      );
    }

    final markerFile = File('${destinationRoot.path}$sep$markerFileName');
    if (markerFile.existsSync()) {
      _diagnosticsLog.info(
        logCategory,
        'Android storage migration already completed (${markerFile.path}).',
      );
      return AndroidStorageMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        errorCount: 0,
        alreadyCompleted: true,
        usedFallback: false,
        sourcePath: legacyRoot.path,
        destinationPath: destinationRoot.path,
      );
    }

    if (!legacyRoot.existsSync()) {
      _diagnosticsLog.info(
        logCategory,
        'No legacy Android temp storage directory found at ${legacyRoot.path}; nothing to migrate.',
      );
      return AndroidStorageMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        errorCount: 0,
        alreadyCompleted: false,
        usedFallback: false,
        sourcePath: legacyRoot.path,
        destinationPath: destinationRoot.path,
      );
    }

    var migratedCount = 0;
    var skippedCount = 0;
    var errorCount = 0;

    for (final subdir in managedSubdirectories) {
      final legacySubdir = Directory('${legacyRoot.path}$sep$subdir');
      if (!legacySubdir.existsSync()) {
        continue;
      }

      List<FileSystemEntity> entities;
      try {
        entities = legacySubdir.listSync(recursive: true, followLinks: false);
      } catch (e) {
        errorCount++;
        _diagnosticsLog.warn(
          logCategory,
          'Failed to list legacy subdirectory ${legacySubdir.path}: $e',
        );
        continue;
      }

      final legacySubdirPrefix = _withTrailingSeparator(legacySubdir.path);
      for (final entity in entities) {
        if (entity is! File) continue;
        final fileName = _basename(entity.path);
        if (fileName == markerFileName) continue;

        final relativePath = entity.path.startsWith(legacySubdirPrefix)
            ? entity.path.substring(legacySubdirPrefix.length)
            : fileName;
        final destFile = File('${destinationRoot.path}$sep$subdir$sep$relativePath');

        final outcome = await _migrateSingleFile(entity, destFile);
        switch (outcome) {
          case _FileMigrationOutcome.migrated:
            migratedCount++;
          case _FileMigrationOutcome.skipped:
            skippedCount++;
          case _FileMigrationOutcome.error:
            errorCount++;
        }
      }
    }

    final legacyPrefs = File('${legacyRoot.path}$sep$preferencesFileName');
    if (legacyPrefs.existsSync()) {
      final destPrefs = File('${destinationRoot.path}$sep$preferencesFileName');
      final outcome = await _migrateSingleFile(legacyPrefs, destPrefs);
      switch (outcome) {
        case _FileMigrationOutcome.migrated:
          migratedCount++;
        case _FileMigrationOutcome.skipped:
          skippedCount++;
        case _FileMigrationOutcome.error:
          errorCount++;
      }
    }

    if (errorCount == 0) {
      try {
        if (!destinationRoot.existsSync()) {
          await destinationRoot.create(recursive: true);
        }
        await _writeAtomicBytes(
          markerFile,
          utf8.encode(
            const JsonEncoder.withIndent('  ').convert({
              'version': 1,
              'migratedAt': DateTime.now().toUtc().toIso8601String(),
              'migratedCount': migratedCount,
              'skippedCount': skippedCount,
              'sourcePath': legacyRoot.path,
            }),
          ),
        );
      } catch (e) {
        errorCount++;
        _diagnosticsLog.warn(
          logCategory,
          'Failed to write migration completion marker ${markerFile.path}: $e',
        );
      }
    }

    final summary =
        'Android storage migration finished: migrated=$migratedCount, skipped=$skippedCount, errors=$errorCount '
        '(${legacyRoot.path} -> ${destinationRoot.path}).';
    if (errorCount > 0) {
      _diagnosticsLog.warn(logCategory, summary);
    } else {
      _diagnosticsLog.info(logCategory, summary);
    }

    return AndroidStorageMigrationResult(
      migratedCount: migratedCount,
      skippedCount: skippedCount,
      errorCount: errorCount,
      alreadyCompleted: false,
      usedFallback: false,
      sourcePath: legacyRoot.path,
      destinationPath: destinationRoot.path,
    );
  }

  Future<_FileMigrationOutcome> _migrateSingleFile(
    File sourceFile,
    File destFile,
  ) async {
    try {
      final sourceModified = sourceFile.lastModifiedSync();
      if (destFile.existsSync()) {
        final destModified = destFile.lastModifiedSync();
        if (!sourceModified.isAfter(destModified)) {
          return _FileMigrationOutcome.skipped;
        }
      }

      if (_copyFileOverride != null) {
        await _copyFileOverride(sourceFile, destFile);
      } else {
        await _atomicCopyFile(sourceFile, destFile, sourceModified);
      }
      return _FileMigrationOutcome.migrated;
    } catch (e) {
      _diagnosticsLog.warn(
        logCategory,
        'Failed migrating ${sourceFile.path} -> ${destFile.path}: $e',
      );
      return _FileMigrationOutcome.error;
    }
  }

  Future<void> _atomicCopyFile(
    File sourceFile,
    File destFile,
    DateTime sourceModified,
  ) async {
    final bytes = await sourceFile.readAsBytes();
    await _writeAtomicBytes(destFile, bytes, lastModified: sourceModified);
  }

  Future<void> _writeAtomicBytes(
    File destFile,
    List<int> bytes, {
    DateTime? lastModified,
  }) async {
    final parent = destFile.parent;
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }
    final tempFile = File(
      '${destFile.path}.mig_tmp_${DateTime.now().microsecondsSinceEpoch}_${++_tempCounter}',
    );
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      if (lastModified != null) {
        try {
          await tempFile.setLastModified(lastModified);
        } catch (_) {
          // Best-effort timestamp preservation on filesystems that disallow it.
        }
      }
      await tempFile.rename(destFile.path);
    } catch (_) {
      if (tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static String _canonicalDirectoryPath(Directory dir) {
    final normalized = _normalizePath(dir.absolute.path);
    if (dir.existsSync()) {
      try {
        return _normalizePath(dir.resolveSymbolicLinksSync());
      } catch (_) {
        return normalized;
      }
    }

    // Walk up to the nearest existing ancestor so symlinked parents resolve
    // consistently even before the leaf directory has been created.
    var current = dir.absolute;
    final trailingSegments = <String>[];
    while (true) {
      if (current.existsSync()) {
        try {
          var base = _normalizePath(current.resolveSymbolicLinksSync());
          for (final segment in trailingSegments.reversed) {
            base = base == Platform.pathSeparator
                ? '$base$segment'
                : '$base${Platform.pathSeparator}$segment';
          }
          return _normalizePath(base);
        } catch (_) {
          return normalized;
        }
      }
      final parent = current.parent;
      if (parent.path == current.path) {
        return normalized;
      }
      final name = _basename(current.path);
      if (name.isNotEmpty && name != '.') {
        trailingSegments.add(name);
      }
      current = parent;
    }
  }

  static String _normalizePath(String path) {
    final uriNormalized = Uri.file(path).normalizePath().toFilePath();
    if (uriNormalized.length <= 1) return uriNormalized;
    var end = uriNormalized.length;
    while (end > 1 &&
        (uriNormalized[end - 1] == '/' || uriNormalized[end - 1] == '\\')) {
      end--;
    }
    return uriNormalized.substring(0, end);
  }

  static String _withTrailingSeparator(String path) {
    if (path.endsWith('/') || path.endsWith('\\')) return path;
    return '$path${Platform.pathSeparator}';
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }
}

enum _FileMigrationOutcome { migrated, skipped, error }

