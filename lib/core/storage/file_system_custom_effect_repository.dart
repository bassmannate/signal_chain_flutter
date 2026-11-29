import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'custom_effect_repository.dart';

/// Pure `dart:io` atomic JSON + `.ZD2` binary persistence for user-imported
/// custom effects (`<customEffectsDir>/custom_effects.json` and
/// `<customEffectsDir>/binaries/<sanitizedKey>.ZD2`).
class FileSystemCustomEffectRepository extends CustomEffectRepository {
  final File storageFile;
  static int _tempCounter = 0;

  const FileSystemCustomEffectRepository({required this.storageFile});

  /// Directory storing raw `.ZD2` binaries (`<customEffectsDir>/binaries`).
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

  Future<List<CustomEffectEntry>> _readEntries() async {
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

      final entries = <CustomEffectEntry>[];
      for (final item in items) {
        try {
          if (item is Map<String, dynamic>) {
            entries.add(CustomEffectEntry.fromJson(item));
          } else if (item is Map) {
            entries.add(
              CustomEffectEntry.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        } catch (_) {
          // Skip individual malformed entries while preserving valid ones.
        }
      }
      entries.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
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

  File _binaryFileForKey(String sanitizedKey) {
    return File(
      '${binariesDir.path}${Platform.pathSeparator}$sanitizedKey.ZD2',
    );
  }

  Future<File?> _resolveBinaryFile(
    String effectId, {
    String? generationTag,
  }) async {
    final exactKey = CustomEffectEntry.sanitizedBinaryKeyFor(
      effectId,
      generationTag: generationTag,
    );
    final exactFile = _binaryFileForKey(exactKey);
    if (await exactFile.exists()) {
      return exactFile;
    }

    if (generationTag == null && await binariesDir.exists()) {
      final prefix =
          '${CustomEffectEntry.normalizeEffectId(effectId).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}_';
      await for (final entity in binariesDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = _basename(entity.path);
        if (name.startsWith(prefix) && name.toUpperCase().endsWith('.ZD2')) {
          return entity;
        }
      }
    }
    return null;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }

  @override
  Future<List<CustomEffectEntry>> loadAll() => _readEntries();

  @override
  Future<void> upsert(CustomEffectEntry entry, {Uint8List? rawBytes}) async {
    final normalized = entry.copyWith(
      effectId: CustomEffectEntry.normalizeEffectId(entry.effectId),
    );
    final entries = await _readEntries();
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
  }

  @override
  Future<void> saveBinary(
    String effectId,
    Uint8List bytes, {
    String? generationTag,
  }) async {
    if (!await binariesDir.exists()) {
      await binariesDir.create(recursive: true);
    }
    final key = CustomEffectEntry.sanitizedBinaryKeyFor(
      effectId,
      generationTag: generationTag,
    );
    final targetFile = _binaryFileForKey(key);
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

  @override
  Future<Uint8List?> loadBinary(
    String effectId, {
    String? generationTag,
  }) async {
    final file = await _resolveBinaryFile(
      effectId,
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
    final file = await _resolveBinaryFile(
      effectId,
      generationTag: generationTag,
    );
    return file != null && await file.exists();
  }

  @override
  Future<void> deleteBinary(String effectId, {String? generationTag}) async {
    if (generationTag != null) {
      final key = CustomEffectEntry.sanitizedBinaryKeyFor(
        effectId,
        generationTag: generationTag,
      );
      final file = _binaryFileForKey(key);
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
    await for (final entity in binariesDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (name.startsWith(prefix) && name.toUpperCase().endsWith('.ZD2')) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> deleteById(String effectId, {String? generationTag}) async {
    final targetId = CustomEffectEntry.normalizeEffectId(effectId);
    final entries = await _readEntries();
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
  }

  @override
  Future<void> clear() async {
    await _writeEntries(const []);
    if (await binariesDir.exists()) {
      await for (final entity in binariesDir.list(followLinks: false)) {
        if (entity is File &&
            _basename(entity.path).toUpperCase().endsWith('.ZD2')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
  }
}

