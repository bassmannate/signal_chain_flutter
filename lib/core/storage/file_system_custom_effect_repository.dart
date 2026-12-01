import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'custom_effect_repository.dart';

/// Pure `dart:io` atomic JSON + `.ZD2` / `.ZIC` binary persistence for
/// user-imported custom effects (`<customEffectsDir>/custom_effects.json`,
/// `<customEffectsDir>/binaries/<sanitizedKey>.ZD2`, and
/// `<customEffectsDir>/binaries/<sanitizedKey>.ZIC`).
class FileSystemCustomEffectRepository extends CustomEffectRepository {
  final File storageFile;
  static int _tempCounter = 0;

  const FileSystemCustomEffectRepository({required this.storageFile});

  /// Directory storing raw `.ZD2` and companion `.ZIC` binaries
  /// (`<customEffectsDir>/binaries`).
  Directory get binariesDir => Directory(
        '${storageFile.parent.path}${Platform.pathSeparator}binaries',
      );

  /// Convenience factory storing `custom_effects.json` inside [storageDir].
  factory FileSystemCustomEffectRepository.inDirectory(Directory storageDir) {
    return FileSystemCustomEffectRepository(
      storageFile: File(
        '${storageDir.path}${Platform.pathSeparator}custom_effects.json',
      ),
    );
  }

  Future<void> _migrateBinaryFileIfNeeded(
    String oldSanitizedKey,
    String newSanitizedKey,
    String extension,
  ) async {
    if (oldSanitizedKey == newSanitizedKey) return;
    final oldFile = File(
      '${binariesDir.path}${Platform.pathSeparator}$oldSanitizedKey$extension',
    );
    final newFile = File(
      '${binariesDir.path}${Platform.pathSeparator}$newSanitizedKey$extension',
    );
    if (!await oldFile.exists() || await newFile.exists()) return;
    try {
      await oldFile.rename(newFile.path);
    } catch (_) {
      try {
        await oldFile.copy(newFile.path);
        await oldFile.delete();
      } catch (_) {}
    }
  }

  Future<List<CustomEffectEntry>> _readEntries({bool autoHeal = true}) async {
    if (!await storageFile.exists()) {
      return [];
    }
    try {
      final raw = await storageFile.readAsString();
      final decoded = json.decode(raw);
      final List<dynamic> items;
      if (decoded is Map<String, dynamic> && decoded['effects'] is List) {
        items = decoded['effects'] as List<dynamic>;
      } else if (decoded is List) {
        items = decoded;
      } else {
        return [];
      }

      final byKey = <String, CustomEffectEntry>{};
      bool needsPersist = false;
      for (final item in items) {
        try {
          final CustomEffectEntry parsed;
          if (item is Map<String, dynamic>) {
            parsed = CustomEffectEntry.fromJson(item);
          } else if (item is Map) {
            parsed = CustomEffectEntry.fromJson(
              Map<String, dynamic>.from(item),
            );
          } else {
            continue;
          }

          CustomEffectEntry effective = parsed;
          if (autoHeal) {
            final healed = parsed.withHealedGenerationTag();
            if (healed.generationTag != parsed.generationTag ||
                healed.zicPath != parsed.zicPath) {
              needsPersist = true;
              await _migrateBinaryFileIfNeeded(
                parsed.sanitizedBinaryKey,
                healed.sanitizedBinaryKey,
                '.ZD2',
              );
              await _migrateBinaryFileIfNeeded(
                parsed.sanitizedBinaryKey,
                healed.sanitizedBinaryKey,
                '.ZIC',
              );
              effective = healed;
            }
          }

          final existing = byKey[effective.storageKey];
          if (existing != null) {
            needsPersist = true;
            if (!effective.importedAt.isBefore(existing.importedAt)) {
              byKey[effective.storageKey] = effective;
            }
          } else {
            byKey[effective.storageKey] = effective;
          }
        } catch (_) {
          // Skip individual malformed entries while preserving valid ones.
        }
      }
      final entries = byKey.values.toList()
        ..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      if (autoHeal && needsPersist) {
        try {
          await _writeEntries(entries);
        } catch (_) {
          // Best-effort persistence on read-only media.
        }
      }
      return entries;
    } catch (_) {
      // Gracefully recover from corrupted or truncated JSON.
      return [];
    }
  }

  Future<void> _writeEntries(List<CustomEffectEntry> entries) async {
    final parent = storageFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }

    final payload = <String, dynamic>{
      'version': 1,
      'effects': entries.map((e) => e.toJson()).toList(),
    };

    final tempFile = File(
      '${storageFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}',
    );
    const encoder = JsonEncoder.withIndent('  ');
    await tempFile.writeAsString(encoder.convert(payload), flush: true);

    try {
      await tempFile.rename(storageFile.path);
    } catch (_) {
      await tempFile.copy(storageFile.path);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  File _fileForKey(String sanitizedKey, String extension) {
    return File(
      '${binariesDir.path}${Platform.pathSeparator}$sanitizedKey$extension',
    );
  }

  Future<File?> _resolveStoredFile(
    String effectId,
    String extension, {
    String? generationTag,
  }) async {
    final exactKey = CustomEffectEntry.sanitizedBinaryKeyFor(
      effectId,
      generationTag: generationTag,
    );
    final exactFile = _fileForKey(exactKey, extension);
    if (await exactFile.exists()) {
      return exactFile;
    }

    if (generationTag == null && await binariesDir.exists()) {
      final prefix =
          '${CustomEffectEntry.normalizeEffectId(effectId).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_';
      final upperExt = extension.toUpperCase();
      await for (final entity in binariesDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = _basename(entity.path);
        if (name.startsWith(prefix) && name.toUpperCase().endsWith(upperExt)) {
          return entity;
        }
      }
    }
    return null;
  }

  Future<void> _writeBinaryAtomically(File targetFile, Uint8List bytes) async {
    if (!await binariesDir.exists()) {
      await binariesDir.create(recursive: true);
    }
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

  Future<void> _deleteStoredFile(
    String effectId,
    String extension, {
    String? generationTag,
  }) async {
    if (generationTag != null) {
      final key = CustomEffectEntry.sanitizedBinaryKeyFor(
        effectId,
        generationTag: generationTag,
      );
      final file = _fileForKey(key, extension);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      return;
    }

    if (!await binariesDir.exists()) return;
    final prefix =
        '${CustomEffectEntry.normalizeEffectId(effectId).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_';
    final upperExt = extension.toUpperCase();
    await for (final entity in binariesDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (name.startsWith(prefix) && name.toUpperCase().endsWith(upperExt)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }

  @override
  Future<List<CustomEffectEntry>> loadAll() => _readEntries(autoHeal: true);

  @override
  Future<void> upsert(
    CustomEffectEntry entry, {
    Uint8List? rawBytes,
    Uint8List? zicBytes,
  }) async {
    var normalized = entry.copyWith(
      effectId: CustomEffectEntry.normalizeEffectId(entry.effectId),
    );
    if (zicBytes != null) {
      final derivedName = normalized.zicFilename ??
          (normalized.sourceFilename != null &&
                  normalized.sourceFilename!.trim().isNotEmpty
              ? CustomEffectEntry.deriveZicFilename(normalized.sourceFilename!)
              : '${normalized.sanitizedBinaryKey}.ZIC');
      normalized = normalized.copyWith(
        zicFilename: derivedName,
        zicPath: normalized.zicPath ?? 'binaries/${normalized.sanitizedBinaryKey}.ZIC',
      );
    }
    final entries = await _readEntries(autoHeal: false);
    final idx = entries.indexWhere((e) => e.storageKey == normalized.storageKey);
    if (idx != -1) {
      entries[idx] = normalized;
    } else {
      entries.add(normalized);
    }
    entries.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    await _writeEntries(entries);
    if (rawBytes != null) {
      await saveBinary(
        normalized.effectId,
        rawBytes,
        generationTag: normalized.generationTag,
      );
    }
    if (zicBytes != null) {
      await saveZic(
        normalized.effectId,
        zicBytes,
        generationTag: normalized.generationTag,
      );
    }
  }

  @override
  Future<void> saveBinary(
    String effectId,
    Uint8List bytes, {
    String? generationTag,
  }) async {
    final key = CustomEffectEntry.sanitizedBinaryKeyFor(
      effectId,
      generationTag: generationTag,
    );
    await _writeBinaryAtomically(_fileForKey(key, '.ZD2'), bytes);
  }

  @override
  Future<Uint8List?> loadBinary(
    String effectId, {
    String? generationTag,
  }) async {
    final file = await _resolveStoredFile(
      effectId,
      '.ZD2',
      generationTag: generationTag,
    );
    if (file == null || !await file.exists()) {
      return null;
    }
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> hasBinary(String effectId, {String? generationTag}) async {
    final file = await _resolveStoredFile(
      effectId,
      '.ZD2',
      generationTag: generationTag,
    );
    return file != null && await file.exists();
  }

  @override
  Future<void> deleteBinary(String effectId, {String? generationTag}) async {
    await _deleteStoredFile(effectId, '.ZD2', generationTag: generationTag);
  }

  @override
  Future<void> saveZic(
    String effectId,
    Uint8List bytes, {
    String? generationTag,
  }) async {
    final key = CustomEffectEntry.sanitizedBinaryKeyFor(
      effectId,
      generationTag: generationTag,
    );
    await _writeBinaryAtomically(_fileForKey(key, '.ZIC'), bytes);
  }

  @override
  Future<Uint8List?> loadZic(
    String effectId, {
    String? generationTag,
  }) async {
    final file = await _resolveStoredFile(
      effectId,
      '.ZIC',
      generationTag: generationTag,
    );
    if (file == null || !await file.exists()) {
      return null;
    }
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> hasZic(String effectId, {String? generationTag}) async {
    final file = await _resolveStoredFile(
      effectId,
      '.ZIC',
      generationTag: generationTag,
    );
    return file != null && await file.exists();
  }

  @override
  Future<void> deleteZic(String effectId, {String? generationTag}) async {
    await _deleteStoredFile(effectId, '.ZIC', generationTag: generationTag);
  }

  @override
  Future<void> deleteById(String effectId, {String? generationTag}) async {
    final targetId = CustomEffectEntry.normalizeEffectId(effectId);
    final entries = await _readEntries(autoHeal: false);
    final before = entries.length;
    entries.removeWhere((entry) {
      if (CustomEffectEntry.normalizeEffectId(entry.effectId) != targetId) {
        return false;
      }
      if (generationTag != null && entry.generationTag != generationTag) {
        return false;
      }
      return true;
    });
    if (entries.length != before) {
      await _writeEntries(entries);
    }
    await deleteBinary(effectId, generationTag: generationTag);
    await deleteZic(effectId, generationTag: generationTag);
  }

  @override
  Future<void> clear() async {
    await _writeEntries(const []);
    if (await binariesDir.exists()) {
      await for (final entity in binariesDir.list(followLinks: false)) {
        if (entity is File) {
          final upper = _basename(entity.path).toUpperCase();
          if (upper.endsWith('.ZD2') || upper.endsWith('.ZIC')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    }
  }
}

