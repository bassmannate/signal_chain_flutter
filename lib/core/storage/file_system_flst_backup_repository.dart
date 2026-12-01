import 'dart:io';
import 'dart:typed_data';

import 'flst_backup_repository.dart';

/// Pure `dart:io` filesystem implementation of [FlstBackupRepository] storing
/// immutable `FLST_SEQ.ZT2` snapshots under `<storageRoot>/backups/flst_seq`,
/// `.ZD2` snapshots under `<storageRoot>/backups/zd2`, and `.ZIC` snapshots
/// under `<storageRoot>/backups/zic` via atomic temp-file-then-rename writes.
class FileSystemFlstBackupRepository extends FlstBackupRepository {
  final Directory backupsDir;
  final Directory zd2BackupsDir;
  final Directory zicBackupsDir;
  static int _tempCounter = 0;

  FileSystemFlstBackupRepository({
    required this.backupsDir,
    Directory? zd2BackupsDir,
    Directory? zicBackupsDir,
  })  : zd2BackupsDir = zd2BackupsDir ??
            Directory(
              '${backupsDir.parent.path}${Platform.pathSeparator}zd2',
            ),
        zicBackupsDir = zicBackupsDir ??
            Directory(
              '${backupsDir.parent.path}${Platform.pathSeparator}zic',
            );

  @override
  Future<FlstBackupEntry> saveBackup({
    required String modelName,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    if (!await backupsDir.exists()) {
      await backupsDir.create(recursive: true);
    }

    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    final sep = Platform.pathSeparator;

    int ordinal = 1;
    String filename = FlstBackupRepository.buildBackupFilename(
      modelName,
      timestamp: createdAt,
    );
    File targetFile = File('${backupsDir.path}$sep$filename');
    while (await targetFile.exists()) {
      ordinal++;
      filename = FlstBackupRepository.buildBackupFilename(
        modelName,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
      targetFile = File('${backupsDir.path}$sep$filename');
    }

    await _writeAtomically(targetFile, bytes);

    return FlstBackupEntry(
      filename: filename,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: bytes.length,
    );
  }

  @override
  Future<List<FlstBackupEntry>> listBackups() async {
    if (!await backupsDir.exists()) {
      return const [];
    }

    final results = <FlstBackupEntry>[];
    await for (final entity in backupsDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (!name.toUpperCase().endsWith(FlstBackupRepository.filenameSuffix)) {
        continue;
      }

      try {
        final stat = await entity.stat();
        final parsed = FlstBackupRepository.parseBackupFilename(name);
        results.add(FlstBackupEntry(
          filename: name,
          sanitizedModel: parsed?.sanitizedModel ?? 'ZOOM',
          createdAt: (parsed?.createdAt ?? stat.modified).toUtc(),
          byteLength: stat.size,
        ));
      } catch (_) {
        // Ignore unreadable or transient files.
      }
    }

    results.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<FlstBackupEntry>.unmodifiable(results);
  }

  @override
  Future<Uint8List?> readBackup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final target = File(
      '${backupsDir.path}${Platform.pathSeparator}${filename.trim()}',
    );
    if (!await target.exists()) {
      return null;
    }
    return target.readAsBytes();
  }

  @override
  Future<Zd2BackupEntry> saveZd2Backup({
    required String modelName,
    required String zd2Filename,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    if (!await zd2BackupsDir.exists()) {
      await zd2BackupsDir.create(recursive: true);
    }

    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    final sanitizedZd2 = FlstBackupRepository.sanitizeZd2Filename(zd2Filename);
    final sep = Platform.pathSeparator;

    int ordinal = 1;
    String filename = FlstBackupRepository.buildZd2BackupFilename(
      modelName,
      sanitizedZd2,
      timestamp: createdAt,
    );
    File targetFile = File('${zd2BackupsDir.path}$sep$filename');
    while (await targetFile.exists()) {
      ordinal++;
      filename = FlstBackupRepository.buildZd2BackupFilename(
        modelName,
        sanitizedZd2,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
      targetFile = File('${zd2BackupsDir.path}$sep$filename');
    }

    await _writeAtomically(targetFile, bytes);

    return Zd2BackupEntry(
      filename: filename,
      originalFilename: sanitizedZd2,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: bytes.length,
    );
  }

  @override
  Future<List<Zd2BackupEntry>> listZd2Backups({
    String? originalFilename,
  }) async {
    if (!await zd2BackupsDir.exists()) {
      return const [];
    }

    final targetOriginal = originalFilename == null || originalFilename.trim().isEmpty
        ? null
        : FlstBackupRepository.sanitizeZd2Filename(originalFilename);

    final results = <Zd2BackupEntry>[];
    await for (final entity in zd2BackupsDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (name.contains('.tmp_') ||
          !name.toUpperCase().endsWith(FlstBackupRepository.zd2Extension)) {
        continue;
      }

      try {
        final stat = await entity.stat();
        final parsed = FlstBackupRepository.parseZd2BackupFilename(name);
        final resolvedOriginal = parsed?.originalFilename ?? name.toUpperCase();
        if (targetOriginal != null && resolvedOriginal != targetOriginal) {
          continue;
        }
        results.add(Zd2BackupEntry(
          filename: name,
          originalFilename: resolvedOriginal,
          sanitizedModel: parsed?.sanitizedModel ?? 'ZOOM',
          createdAt: (parsed?.createdAt ?? stat.modified).toUtc(),
          byteLength: stat.size,
        ));
      } catch (_) {
        // Ignore unreadable or transient files.
      }
    }

    results.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<Zd2BackupEntry>.unmodifiable(results);
  }

  @override
  Future<Uint8List?> readZd2Backup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final target = File(
      '${zd2BackupsDir.path}${Platform.pathSeparator}${filename.trim()}',
    );
    if (!await target.exists()) {
      return null;
    }
    return target.readAsBytes();
  }

  @override
  Future<ZicBackupEntry> saveZicBackup({
    required String modelName,
    required String zicFilename,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    if (!await zicBackupsDir.exists()) {
      await zicBackupsDir.create(recursive: true);
    }

    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    final sanitizedZic = FlstBackupRepository.sanitizeZicFilename(zicFilename);
    final sep = Platform.pathSeparator;

    int ordinal = 1;
    String filename = FlstBackupRepository.buildZicBackupFilename(
      modelName,
      sanitizedZic,
      timestamp: createdAt,
    );
    File targetFile = File('${zicBackupsDir.path}$sep$filename');
    while (await targetFile.exists()) {
      ordinal++;
      filename = FlstBackupRepository.buildZicBackupFilename(
        modelName,
        sanitizedZic,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
      targetFile = File('${zicBackupsDir.path}$sep$filename');
    }

    await _writeAtomically(targetFile, bytes);

    return ZicBackupEntry(
      filename: filename,
      originalFilename: sanitizedZic,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: bytes.length,
    );
  }

  @override
  Future<List<ZicBackupEntry>> listZicBackups({
    String? originalFilename,
  }) async {
    if (!await zicBackupsDir.exists()) {
      return const [];
    }

    final targetOriginal =
        originalFilename == null || originalFilename.trim().isEmpty
            ? null
            : FlstBackupRepository.sanitizeZicFilename(originalFilename);

    final results = <ZicBackupEntry>[];
    await for (final entity in zicBackupsDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (name.contains('.tmp_') ||
          !name.toUpperCase().endsWith(FlstBackupRepository.zicExtension)) {
        continue;
      }

      try {
        final stat = await entity.stat();
        final parsed = FlstBackupRepository.parseZicBackupFilename(name);
        final resolvedOriginal = parsed?.originalFilename ?? name.toUpperCase();
        if (targetOriginal != null && resolvedOriginal != targetOriginal) {
          continue;
        }
        results.add(ZicBackupEntry(
          filename: name,
          originalFilename: resolvedOriginal,
          sanitizedModel: parsed?.sanitizedModel ?? 'ZOOM',
          createdAt: (parsed?.createdAt ?? stat.modified).toUtc(),
          byteLength: stat.size,
        ));
      } catch (_) {
        // Ignore unreadable or transient files.
      }
    }

    results.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<ZicBackupEntry>.unmodifiable(results);
  }

  @override
  Future<Uint8List?> readZicBackup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final target = File(
      '${zicBackupsDir.path}${Platform.pathSeparator}${filename.trim()}',
    );
    if (!await target.exists()) {
      return null;
    }
    return target.readAsBytes();
  }

  static Future<void> _writeAtomically(
    File targetFile,
    Uint8List bytes,
  ) async {
    final tempFile = File(
      '${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}_${++_tempCounter}',
    );
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      try {
        await tempFile.rename(targetFile.path);
      } catch (_) {
        await tempFile.copy(targetFile.path);
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    } catch (_) {
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }
}

