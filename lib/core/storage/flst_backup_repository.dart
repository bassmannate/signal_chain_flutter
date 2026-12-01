import 'package:flutter/foundation.dart';

import '../../models/device_family.dart';

/// Metadata descriptor for an immutable `FLST_SEQ.ZT2` backup snapshot.
@immutable
class FlstBackupEntry {
  /// Immutable backup filename (`<sanitizedModel>_<utcTimestamp>_FLST_SEQ.ZT2`).
  final String filename;

  /// Sanitized hardware model identifier prefix (e.g., `'MS_60B_PLUS'`).
  final String sanitizedModel;

  /// UTC creation timestamp of this backup.
  final DateTime createdAt;

  /// Byte length of the backed-up `FLST_SEQ.ZT2` snapshot.
  final int byteLength;

  const FlstBackupEntry({
    required this.filename,
    required this.sanitizedModel,
    required this.createdAt,
    required this.byteLength,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FlstBackupEntry &&
          runtimeType == other.runtimeType &&
          filename == other.filename &&
          sanitizedModel == other.sanitizedModel &&
          createdAt == other.createdAt &&
          byteLength == other.byteLength;

  @override
  int get hashCode => Object.hash(
        filename,
        sanitizedModel,
        createdAt,
        byteLength,
      );

  @override
  String toString() =>
      'FlstBackupEntry($filename, $byteLength bytes, ${createdAt.toIso8601String()})';
}

/// Metadata descriptor for an immutable `.ZD2` effect binary backup snapshot.
@immutable
class Zd2BackupEntry {
  /// Immutable backup filename (`<sanitizedModel>_<utcTimestamp>_<FILENAME.ZD2>`).
  final String filename;

  /// Canonical uppercase `.ZD2` basename (e.g., `'BPM_MDL.ZD2'`).
  final String originalFilename;

  /// Sanitized hardware model identifier prefix (e.g., `'MS_60B_PLUS'`).
  final String sanitizedModel;

  /// UTC creation timestamp of this backup.
  final DateTime createdAt;

  /// Byte length of the backed-up `.ZD2` snapshot.
  final int byteLength;

  const Zd2BackupEntry({
    required this.filename,
    required this.originalFilename,
    required this.sanitizedModel,
    required this.createdAt,
    required this.byteLength,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Zd2BackupEntry &&
          runtimeType == other.runtimeType &&
          filename == other.filename &&
          originalFilename == other.originalFilename &&
          sanitizedModel == other.sanitizedModel &&
          createdAt == other.createdAt &&
          byteLength == other.byteLength;

  @override
  int get hashCode => Object.hash(
        filename,
        originalFilename,
        sanitizedModel,
        createdAt,
        byteLength,
      );

  @override
  String toString() =>
      'Zd2BackupEntry($filename, original: $originalFilename, '
      '$byteLength bytes, ${createdAt.toIso8601String()})';
}

/// Metadata descriptor for an immutable `.ZIC` companion icon backup snapshot.
@immutable
class ZicBackupEntry {
  /// Immutable backup filename (`<sanitizedModel>_<utcTimestamp>_<FILENAME.ZIC>`).
  final String filename;

  /// Canonical uppercase `.ZIC` basename (e.g., `'SHMR_PLT.ZIC'`).
  final String originalFilename;

  /// Sanitized hardware model identifier prefix (e.g., `'MS_60B_PLUS'`).
  final String sanitizedModel;

  /// UTC creation timestamp of this backup.
  final DateTime createdAt;

  /// Byte length of the backed-up `.ZIC` snapshot.
  final int byteLength;

  const ZicBackupEntry({
    required this.filename,
    required this.originalFilename,
    required this.sanitizedModel,
    required this.createdAt,
    required this.byteLength,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ZicBackupEntry &&
          runtimeType == other.runtimeType &&
          filename == other.filename &&
          originalFilename == other.originalFilename &&
          sanitizedModel == other.sanitizedModel &&
          createdAt == other.createdAt &&
          byteLength == other.byteLength;

  @override
  int get hashCode => Object.hash(
        filename,
        originalFilename,
        sanitizedModel,
        createdAt,
        byteLength,
      );

  @override
  String toString() =>
      'ZicBackupEntry($filename, original: $originalFilename, '
      '$byteLength bytes, ${createdAt.toIso8601String()})';
}

/// Abstract persistence interface for immutable `FLST_SEQ.ZT2`, `.ZD2`, and
/// `.ZIC` hardware backups.
abstract class FlstBackupRepository {
  static const String filenameSuffix = '_FLST_SEQ.ZT2';
  static const String zd2Extension = '.ZD2';
  static const String zicExtension = '.ZIC';

  const FlstBackupRepository();

  /// Returns the canonical concise hardware model name for [family] used as
  /// the backup filename prefix (sanitizing to e.g. `'MS_60B_PLUS'`,
  /// `'MS_50G_PLUS'`, `'B1X_FOUR'`).
  static String modelNameForDeviceFamily(DeviceFamily family) {
    switch (family) {
      case DeviceFamily.zoomMs50gPlus:
        return 'MS-50G+';
      case DeviceFamily.zoomMs60bPlus:
        return 'MS-60B+';
      case DeviceFamily.zoomMs70cdrPlus:
        return 'MS-70CDR+';
      case DeviceFamily.zoomMs200dPlus:
        return 'MS-200D+';
      case DeviceFamily.zoomB1xFour:
        return 'B1X FOUR';
      case DeviceFamily.zoomB1Four:
        return 'B1 FOUR';
      case DeviceFamily.zoomG1xFour:
        return 'G1X FOUR';
      case DeviceFamily.zoomG1Four:
        return 'G1 FOUR';
      case DeviceFamily.line6BassPodPro:
        return 'Bass Pod Pro';
      case DeviceFamily.unknown:
        return 'ZOOM';
    }
  }

  /// Sanitizes a hardware model label into a filesystem-safe uppercase token
  /// (e.g., `'MS-60B+'` -> `'MS_60B_PLUS'`, `'B1X FOUR'` -> `'B1X_FOUR'`).
  static String sanitizeModelName(String modelName) {
    final expanded = modelName.trim().replaceAll('+', '_PLUS_');
    final sanitized = expanded
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return sanitized.isEmpty ? 'ZOOM' : sanitized;
  }

  /// Formats [timestamp] in UTC as `YYYYMMDDTHHMMSS_uuuuuuZ`.
  static String formatUtcTimestamp(DateTime timestamp) {
    final utc = timestamp.toUtc();
    String p2(int n) => n.toString().padLeft(2, '0');
    String p4(int n) => n.toString().padLeft(4, '0');
    final micros = (utc.millisecond * 1000 + utc.microsecond)
        .toString()
        .padLeft(6, '0');
    return '${p4(utc.year)}${p2(utc.month)}${p2(utc.day)}'
        'T${p2(utc.hour)}${p2(utc.minute)}${p2(utc.second)}_${micros}Z';
  }

  /// Builds a canonical timestamped backup filename:
  /// `<sanitizedModel>_<utcTimestamp>_FLST_SEQ.ZT2`.
  static String buildBackupFilename(
    String modelName, {
    DateTime? timestamp,
    int? collisionOrdinal,
  }) {
    final sanitized = sanitizeModelName(modelName);
    final ts = formatUtcTimestamp((timestamp ?? DateTime.now()).toUtc());
    final ordinalPart =
        (collisionOrdinal != null && collisionOrdinal > 1)
            ? '_$collisionOrdinal'
            : '';
    return '${sanitized}_$ts$ordinalPart$filenameSuffix';
  }

  /// Parses `<sanitizedModel>_<utcTimestamp>_FLST_SEQ.ZT2` metadata when matching.
  static ({String sanitizedModel, DateTime? createdAt})? parseBackupFilename(
    String filename,
  ) {
    final upper = filename.trim();
    if (!upper.toUpperCase().endsWith(filenameSuffix)) return null;
    final stem = upper.substring(0, upper.length - filenameSuffix.length);
    final regex = RegExp(
      r'^([A-Z0-9_]+?)_(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(?:_(\d{6}))?Z(?:_\d+)?$',
      caseSensitive: false,
    );
    final match = regex.firstMatch(stem);
    if (match == null) {
      return (sanitizedModel: stem.isEmpty ? 'ZOOM' : stem.toUpperCase(), createdAt: null);
    }

    final model = match.group(1)!.toUpperCase();
    final year = int.parse(match.group(2)!);
    final month = int.parse(match.group(3)!);
    final day = int.parse(match.group(4)!);
    final hour = int.parse(match.group(5)!);
    final minute = int.parse(match.group(6)!);
    final second = int.parse(match.group(7)!);
    final microsTotal = int.tryParse(match.group(8) ?? '0') ?? 0;
    final ms = microsTotal ~/ 1000;
    final us = microsTotal % 1000;

    return (
      sanitizedModel: model,
      createdAt: DateTime.utc(year, month, day, hour, minute, second, ms, us),
    );
  }

  /// Validates that [filename] is a plain basename without directory separators
  /// or parent-directory traversal.
  static bool isSafeBackupFilename(String filename) {
    final trimmed = filename.trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return false;
    if (trimmed.contains('/') || trimmed.contains('\\') || trimmed.contains('..')) {
      return false;
    }
    return true;
  }

  /// Normalizes and validates an onboard `.ZD2` filename into an uppercase
  /// filesystem-safe `<FILENAME.ZD2>` token (e.g., `'bpm_mdl.zd2'` -> `'BPM_MDL.ZD2'`).
  static String sanitizeZd2Filename(String zd2Filename) {
    final normalized = zd2Filename.replaceAll('\\', '/').trim();
    final idx = normalized.lastIndexOf('/');
    final base = (idx == -1 ? normalized : normalized.substring(idx + 1)).trim();
    if (base.isEmpty || base == '.' || base == '..' || base.contains('..')) {
      throw ArgumentError.value(
        zd2Filename,
        'zd2Filename',
        'Invalid .ZD2 filename.',
      );
    }

    var upper = base.toUpperCase();
    if (upper.endsWith(zd2Extension)) {
      upper = upper.substring(0, upper.length - zd2Extension.length);
    }
    final cleanedStem = upper
        .replaceAll(RegExp(r'[^A-Z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
    if (cleanedStem.isEmpty) {
      throw ArgumentError.value(
        zd2Filename,
        'zd2Filename',
        'Invalid .ZD2 filename stem.',
      );
    }
    return '$cleanedStem$zd2Extension';
  }

  /// Builds a canonical timestamped `.ZD2` backup filename:
  /// `<sanitizedModel>_<utcTimestamp>_<FILENAME.ZD2>` (or
  /// `<sanitizedModel>_<utcTimestamp>_<ordinal>_<FILENAME.ZD2>` on collision).
  static String buildZd2BackupFilename(
    String modelName,
    String zd2Filename, {
    DateTime? timestamp,
    int? collisionOrdinal,
  }) {
    final sanitizedModel = sanitizeModelName(modelName);
    final sanitizedZd2 = sanitizeZd2Filename(zd2Filename);
    final ts = formatUtcTimestamp((timestamp ?? DateTime.now()).toUtc());
    final ordinalPart =
        (collisionOrdinal != null && collisionOrdinal > 1)
            ? '_$collisionOrdinal'
            : '';
    return '${sanitizedModel}_$ts${ordinalPart}_$sanitizedZd2';
  }

  /// Parses `<sanitizedModel>_<utcTimestamp>[_<ordinal>]_<FILENAME.ZD2>` metadata.
  static ({
    String sanitizedModel,
    String originalFilename,
    DateTime? createdAt,
  })? parseZd2BackupFilename(String filename) {
    final trimmed = filename.trim();
    if (!trimmed.toUpperCase().endsWith(zd2Extension)) return null;
    final regex = RegExp(
      r'^([A-Z0-9_]+?)_(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(?:_(\d{6}))?Z(?:_\d+)?_([A-Z0-9._-]+\.ZD2)$',
      caseSensitive: false,
    );
    final match = regex.firstMatch(trimmed);
    if (match == null) {
      return (
        sanitizedModel: 'ZOOM',
        originalFilename: trimmed.toUpperCase(),
        createdAt: null,
      );
    }

    final model = match.group(1)!.toUpperCase();
    final year = int.parse(match.group(2)!);
    final month = int.parse(match.group(3)!);
    final day = int.parse(match.group(4)!);
    final hour = int.parse(match.group(5)!);
    final minute = int.parse(match.group(6)!);
    final second = int.parse(match.group(7)!);
    final microsTotal = int.tryParse(match.group(8) ?? '0') ?? 0;
    final ms = microsTotal ~/ 1000;
    final us = microsTotal % 1000;
    final originalName = match.group(9)!.toUpperCase();

    return (
      sanitizedModel: model,
      originalFilename: originalName,
      createdAt: DateTime.utc(year, month, day, hour, minute, second, ms, us),
    );
  }

  /// Normalizes and validates an onboard `.ZIC` filename into an uppercase
  /// filesystem-safe `<FILENAME.ZIC>` token (e.g., `'shmr_plt.zic'` -> `'SHMR_PLT.ZIC'`).
  static String sanitizeZicFilename(String zicFilename) {
    final normalized = zicFilename.replaceAll('\\', '/').trim();
    final idx = normalized.lastIndexOf('/');
    final base = (idx == -1 ? normalized : normalized.substring(idx + 1)).trim();
    if (base.isEmpty || base == '.' || base == '..' || base.contains('..')) {
      throw ArgumentError.value(
        zicFilename,
        'zicFilename',
        'Invalid .ZIC filename.',
      );
    }

    var upper = base.toUpperCase();
    if (upper.endsWith(zicExtension)) {
      upper = upper.substring(0, upper.length - zicExtension.length);
    }
    final cleanedStem = upper
        .replaceAll(RegExp(r'[^A-Z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
    if (cleanedStem.isEmpty) {
      throw ArgumentError.value(
        zicFilename,
        'zicFilename',
        'Invalid .ZIC filename stem.',
      );
    }
    return '$cleanedStem$zicExtension';
  }

  /// Builds a canonical timestamped `.ZIC` backup filename:
  /// `<sanitizedModel>_<utcTimestamp>_<FILENAME.ZIC>` (or
  /// `<sanitizedModel>_<utcTimestamp>_<ordinal>_<FILENAME.ZIC>` on collision).
  static String buildZicBackupFilename(
    String modelName,
    String zicFilename, {
    DateTime? timestamp,
    int? collisionOrdinal,
  }) {
    final sanitizedModel = sanitizeModelName(modelName);
    final sanitizedZic = sanitizeZicFilename(zicFilename);
    final ts = formatUtcTimestamp((timestamp ?? DateTime.now()).toUtc());
    final ordinalPart =
        (collisionOrdinal != null && collisionOrdinal > 1)
            ? '_$collisionOrdinal'
            : '';
    return '${sanitizedModel}_$ts${ordinalPart}_$sanitizedZic';
  }

  /// Parses `<sanitizedModel>_<utcTimestamp>[_<ordinal>]_<FILENAME.ZIC>` metadata.
  static ({
    String sanitizedModel,
    String originalFilename,
    DateTime? createdAt,
  })? parseZicBackupFilename(String filename) {
    final trimmed = filename.trim();
    if (!trimmed.toUpperCase().endsWith(zicExtension)) return null;
    final regex = RegExp(
      r'^([A-Z0-9_]+?)_(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(?:_(\d{6}))?Z(?:_\d+)?_([A-Z0-9._-]+\.ZIC)$',
      caseSensitive: false,
    );
    final match = regex.firstMatch(trimmed);
    if (match == null) {
      return (
        sanitizedModel: 'ZOOM',
        originalFilename: trimmed.toUpperCase(),
        createdAt: null,
      );
    }

    final model = match.group(1)!.toUpperCase();
    final year = int.parse(match.group(2)!);
    final month = int.parse(match.group(3)!);
    final day = int.parse(match.group(4)!);
    final hour = int.parse(match.group(5)!);
    final minute = int.parse(match.group(6)!);
    final second = int.parse(match.group(7)!);
    final microsTotal = int.tryParse(match.group(8) ?? '0') ?? 0;
    final ms = microsTotal ~/ 1000;
    final us = microsTotal % 1000;
    final originalName = match.group(9)!.toUpperCase();

    return (
      sanitizedModel: model,
      originalFilename: originalName,
      createdAt: DateTime.utc(year, month, day, hour, minute, second, ms, us),
    );
  }

  /// Persists an immutable timestamped `FLST_SEQ.ZT2` backup and returns its descriptor.
  Future<FlstBackupEntry> saveBackup({
    required String modelName,
    required Uint8List bytes,
    DateTime? timestamp,
  });

  /// Lists all stored `FLST_SEQ.ZT2` backups sorted newest-first.
  Future<List<FlstBackupEntry>> listBackups();

  /// Reads raw bytes of a stored backup by [filename], or `null` if not found.
  Future<Uint8List?> readBackup(String filename);

  /// Persists an immutable timestamped `.ZD2` backup (`<sanitizedModel>_<utcTimestamp>_<FILENAME.ZD2>`)
  /// without ever overwriting an existing backup file.
  Future<Zd2BackupEntry> saveZd2Backup({
    required String modelName,
    required String zd2Filename,
    required Uint8List bytes,
    DateTime? timestamp,
  });

  /// Lists stored `.ZD2` backups sorted newest-first, optionally filtered by
  /// [originalFilename] (case-insensitive basename match).
  Future<List<Zd2BackupEntry>> listZd2Backups({String? originalFilename});

  /// Reads raw bytes of a stored `.ZD2` backup by [filename], or `null` if not found.
  Future<Uint8List?> readZd2Backup(String filename);

  /// Persists an immutable timestamped `.ZIC` backup (`<sanitizedModel>_<utcTimestamp>_<FILENAME.ZIC>`)
  /// without ever overwriting an existing backup file.
  Future<ZicBackupEntry> saveZicBackup({
    required String modelName,
    required String zicFilename,
    required Uint8List bytes,
    DateTime? timestamp,
  });

  /// Lists stored `.ZIC` backups sorted newest-first, optionally filtered by
  /// [originalFilename] (case-insensitive basename match).
  Future<List<ZicBackupEntry>> listZicBackups({String? originalFilename});

  /// Reads raw bytes of a stored `.ZIC` backup by [filename], or `null` if not found.
  Future<Uint8List?> readZicBackup(String filename);
}

/// Deterministic in-memory implementation of [FlstBackupRepository] for
/// `FLUTTER_TEST` isolation and sandboxed fallback.
class InMemoryFlstBackupRepository extends FlstBackupRepository {
  final Map<String, ({FlstBackupEntry entry, Uint8List bytes})> _backups = {};
  final Map<String, ({Zd2BackupEntry entry, Uint8List bytes})> _zd2Backups = {};
  final Map<String, ({ZicBackupEntry entry, Uint8List bytes})> _zicBackups = {};

  InMemoryFlstBackupRepository();

  @override
  Future<FlstBackupEntry> saveBackup({
    required String modelName,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    int ordinal = 1;
    String filename = FlstBackupRepository.buildBackupFilename(
      modelName,
      timestamp: createdAt,
    );
    while (_backups.containsKey(filename)) {
      ordinal++;
      filename = FlstBackupRepository.buildBackupFilename(
        modelName,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
    }

    final snapshot = Uint8List.fromList(bytes);
    final entry = FlstBackupEntry(
      filename: filename,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: snapshot.length,
    );
    _backups[filename] = (entry: entry, bytes: snapshot);
    return entry;
  }

  @override
  Future<List<FlstBackupEntry>> listBackups() async {
    final entries = _backups.values.map((v) => v.entry).toList();
    entries.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<FlstBackupEntry>.unmodifiable(entries);
  }

  @override
  Future<Uint8List?> readBackup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final record = _backups[filename.trim()];
    if (record == null) return null;
    return Uint8List.fromList(record.bytes);
  }

  @override
  Future<Zd2BackupEntry> saveZd2Backup({
    required String modelName,
    required String zd2Filename,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    final sanitizedZd2 = FlstBackupRepository.sanitizeZd2Filename(zd2Filename);
    int ordinal = 1;
    String filename = FlstBackupRepository.buildZd2BackupFilename(
      modelName,
      sanitizedZd2,
      timestamp: createdAt,
    );
    while (_zd2Backups.containsKey(filename)) {
      ordinal++;
      filename = FlstBackupRepository.buildZd2BackupFilename(
        modelName,
        sanitizedZd2,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
    }

    final snapshot = Uint8List.fromList(bytes);
    final entry = Zd2BackupEntry(
      filename: filename,
      originalFilename: sanitizedZd2,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: snapshot.length,
    );
    _zd2Backups[filename] = (entry: entry, bytes: snapshot);
    return entry;
  }

  @override
  Future<List<Zd2BackupEntry>> listZd2Backups({
    String? originalFilename,
  }) async {
    final targetOriginal = originalFilename == null || originalFilename.trim().isEmpty
        ? null
        : FlstBackupRepository.sanitizeZd2Filename(originalFilename);
    final entries = _zd2Backups.values
        .map((v) => v.entry)
        .where(
          (e) =>
              targetOriginal == null || e.originalFilename == targetOriginal,
        )
        .toList();
    entries.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<Zd2BackupEntry>.unmodifiable(entries);
  }

  @override
  Future<Uint8List?> readZd2Backup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final record = _zd2Backups[filename.trim()];
    if (record == null) return null;
    return Uint8List.fromList(record.bytes);
  }

  @override
  Future<ZicBackupEntry> saveZicBackup({
    required String modelName,
    required String zicFilename,
    required Uint8List bytes,
    DateTime? timestamp,
  }) async {
    final createdAt = (timestamp ?? DateTime.now()).toUtc();
    final sanitizedModel = FlstBackupRepository.sanitizeModelName(modelName);
    final sanitizedZic = FlstBackupRepository.sanitizeZicFilename(zicFilename);
    int ordinal = 1;
    String filename = FlstBackupRepository.buildZicBackupFilename(
      modelName,
      sanitizedZic,
      timestamp: createdAt,
    );
    while (_zicBackups.containsKey(filename)) {
      ordinal++;
      filename = FlstBackupRepository.buildZicBackupFilename(
        modelName,
        sanitizedZic,
        timestamp: createdAt,
        collisionOrdinal: ordinal,
      );
    }

    final snapshot = Uint8List.fromList(bytes);
    final entry = ZicBackupEntry(
      filename: filename,
      originalFilename: sanitizedZic,
      sanitizedModel: sanitizedModel,
      createdAt: createdAt,
      byteLength: snapshot.length,
    );
    _zicBackups[filename] = (entry: entry, bytes: snapshot);
    return entry;
  }

  @override
  Future<List<ZicBackupEntry>> listZicBackups({
    String? originalFilename,
  }) async {
    final targetOriginal =
        originalFilename == null || originalFilename.trim().isEmpty
            ? null
            : FlstBackupRepository.sanitizeZicFilename(originalFilename);
    final entries = _zicBackups.values
        .map((v) => v.entry)
        .where(
          (e) =>
              targetOriginal == null || e.originalFilename == targetOriginal,
        )
        .toList();
    entries.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.filename.compareTo(a.filename);
    });
    return List<ZicBackupEntry>.unmodifiable(entries);
  }

  @override
  Future<Uint8List?> readZicBackup(String filename) async {
    if (!FlstBackupRepository.isSafeBackupFilename(filename)) {
      return null;
    }
    final record = _zicBackups[filename.trim()];
    if (record == null) return null;
    return Uint8List.fromList(record.bytes);
  }
}
