import 'dart:convert';
import 'dart:io';

/// Resolved human-readable display metadata for a single Zoom Handy Guitar Lab
/// effect archive entry (`<modelDir>/<STEM>`).
class HglEffectMetadata {
  /// Full effect display name resolved from `.ZD2` headers (`0x64` / `NAME`)
  /// or Signal Chain's built-in effect catalog.
  final String? displayName;

  /// Optional English effect description parsed from `.ZD2` (`TXE1`).
  final String? description;

  /// Optional UTC timestamp recording when this cache entry was last updated.
  final DateTime? updatedAt;

  const HglEffectMetadata({
    this.displayName,
    this.description,
    this.updatedAt,
  });

  /// True when a non-empty, valid (non-`CMN <n>`) [displayName] is available.
  bool get hasDisplayName =>
      displayName != null &&
      displayName!.trim().isNotEmpty &&
      !HglMetadataCache.isInvalidDisplayName(displayName);

  /// True when a non-empty [description] is available.
  bool get hasDescription =>
      description != null && description!.trim().isNotEmpty;

  /// True when neither [displayName] nor [description] is populated.
  bool get isEmpty => !hasDisplayName && !hasDescription;

  /// True when both [displayName] and [description] are populated.
  bool get isComplete => hasDisplayName && hasDescription;

  HglEffectMetadata copyWith({
    String? displayName,
    String? description,
    DateTime? updatedAt,
  }) {
    return HglEffectMetadata(
      displayName: displayName ?? this.displayName,
      description: description ?? this.description,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Merges non-empty fields from [incoming] on top of `this`, preserving
  /// existing values for any field omitted by [incoming].
  HglEffectMetadata mergeWith(HglEffectMetadata incoming) {
    final nextName = incoming.hasDisplayName
        ? incoming.displayName!.trim()
        : (hasDisplayName ? displayName!.trim() : null);
    final nextDesc = incoming.hasDescription
        ? incoming.description!.trim()
        : (hasDescription ? description!.trim() : null);
    return HglEffectMetadata(
      displayName: nextName,
      description: nextDesc,
      updatedAt: incoming.updatedAt ?? updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      if (hasDisplayName) 'displayName': displayName!.trim(),
      if (hasDescription) 'description': description!.trim(),
      if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    };
  }

  /// Parses a JSON map into [HglEffectMetadata], returning `null` if invalid,
  /// empty, or carrying a placeholder `CMN <n>` display name.
  static HglEffectMetadata? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final rawName = raw['displayName'];
    final rawDesc = raw['description'];
    final rawUpdated = raw['updatedAt'];

    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : null;
    if (HglMetadataCache.isInvalidDisplayName(name)) {
      return null;
    }
    final desc = rawDesc is String && rawDesc.trim().isNotEmpty
        ? rawDesc.trim()
        : null;
    final updatedAt = rawUpdated is String ? DateTime.tryParse(rawUpdated)?.toUtc() : null;

    if (name == null && desc == null) return null;
    return HglEffectMetadata(
      displayName: name,
      description: desc,
      updatedAt: updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HglEffectMetadata &&
          runtimeType == other.runtimeType &&
          displayName == other.displayName &&
          description == other.description &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(displayName, description, updatedAt);

  @override
  String toString() =>
      'HglEffectMetadata(displayName: $displayName, description: $description)';
}

/// Pure-Dart (`dart:convert` + `dart:io`) local JSON cache storing resolved
/// Handy Guitar Lab per-model effect metadata (`displayName`, `description`)
/// keyed by `<modelDir>/<STEM>` in `<appStorageDir>/hgl_metadata_cache.json`.
///
/// Missing or corrupt cache files are ignored gracefully without throwing.
class HglMetadataCache {
  /// Default cache filename stored under `<appStorageDir>`.
  static const String defaultFileName = 'hgl_metadata_cache.json';

  /// Placeholder parameter UI names (e.g., `"CMN 0"` from MS-200D+ `PRME`
  /// chunks) that must be stripped and ignored on load and write.
  static final RegExp invalidDisplayNamePattern = RegExp(
    r'^CMN\s*\d+$',
    caseSensitive: false,
  );

  /// Returns `true` when [displayName] is a stale/placeholder `CMN <n>` label.
  static bool isInvalidDisplayName(String? displayName) {
    if (displayName == null) return false;
    return invalidDisplayNamePattern.hasMatch(displayName.trim());
  }

  /// Returns `true` when [displayName] equals [stem] case-insensitively after
  /// trimming (e.g., `"COESC5G1"` for stem `"COESC5G1"`), indicating a raw
  /// internal code fallback rather than a human-readable title.
  static bool isStemIdenticalDisplayName(String? displayName, String stem) {
    if (displayName == null) return false;
    final cleanName = displayName.trim().toUpperCase();
    final cleanStem = stem.trim().toUpperCase();
    if (cleanName.isEmpty || cleanStem.isEmpty) return false;
    return cleanName == cleanStem;
  }

  /// Extracts the uppercase stem portion from a normalized `<modelDir>/<STEM>` key.
  static String stemFromKey(String normalizedKey) {
    final slashIdx = normalizedKey.indexOf('/');
    if (slashIdx < 0 || slashIdx >= normalizedKey.length - 1) return '';
    return normalizedKey.substring(slashIdx + 1).trim().toUpperCase();
  }

  static int _tempCounter = 0;

  /// Backing cache JSON file, or `null` when operating purely in memory.
  final File? file;

  final Map<String, HglEffectMetadata> _entries = <String, HglEffectMetadata>{};
  bool _loaded = false;

  HglMetadataCache({this.file});

  /// Creates a file-backed cache stored at `<appStorageDir>/hgl_metadata_cache.json`.
  factory HglMetadataCache.inDirectory(Directory appStorageDir) {
    final normalizedPath = _stripTrailingSeparators(appStorageDir.path);
    return HglMetadataCache(
      file: File('$normalizedPath${Platform.pathSeparator}$defaultFileName'),
    );
  }

  /// Creates an in-memory-only cache (no filesystem reads or writes).
  factory HglMetadataCache.inMemory({
    Map<String, HglEffectMetadata>? initialEntries,
  }) {
    final cache = HglMetadataCache(file: null);
    cache._loaded = true;
    if (initialEntries != null) {
      initialEntries.forEach((rawKey, value) {
        final normalizedKey = normalizeKey(rawKey);
        if (normalizedKey != null &&
            !value.isEmpty &&
            !isInvalidDisplayName(value.displayName)) {
          final stem = stemFromKey(normalizedKey);
          if (isStemIdenticalDisplayName(value.displayName, stem)) {
            if (value.hasDescription) {
              cache._entries[normalizedKey] = HglEffectMetadata(
                description: value.description!.trim(),
                updatedAt: value.updatedAt,
              );
            }
          } else {
            cache._entries[normalizedKey] = value;
          }
        }
      });
    }
    return cache;
  }

  /// Builds the canonical cache key `<modelDir>/<STEM>` (uppercase stem).
  static String keyFor(String modelDir, String stem) {
    final cleanModel = modelDir.trim();
    final cleanStem = stem.trim().toUpperCase();
    return '$cleanModel/$cleanStem';
  }

  /// Normalizes a raw `<modelDir>/<stem>` key, returning `null` if malformed.
  static String? normalizeKey(String rawKey) {
    final trimmed = rawKey.trim();
    final slashIdx = trimmed.indexOf('/');
    if (slashIdx <= 0 || slashIdx >= trimmed.length - 1) return null;
    final modelDir = trimmed.substring(0, slashIdx).trim();
    final stem = trimmed.substring(slashIdx + 1).trim().toUpperCase();
    if (modelDir.isEmpty || stem.isEmpty || stem.contains('/')) return null;
    return '$modelDir/$stem';
  }

  /// Loads persisted entries from [file] if not yet loaded (or when
  /// [forceReload] is `true`). Missing or corrupt JSON files are ignored
  /// gracefully, leaving an empty cache map.
  Future<Map<String, HglEffectMetadata>> load({bool forceReload = false}) async {
    if (_loaded && !forceReload) {
      return Map<String, HglEffectMetadata>.unmodifiable(_entries);
    }
    _loaded = true;

    final targetFile = file;
    if (targetFile == null) {
      return Map<String, HglEffectMetadata>.unmodifiable(_entries);
    }

    if (forceReload) {
      _entries.clear();
    }

    try {
      if (!await targetFile.exists()) {
        return Map<String, HglEffectMetadata>.unmodifiable(_entries);
      }
      final raw = await targetFile.readAsString();
      if (raw.trim().isEmpty) {
        return Map<String, HglEffectMetadata>.unmodifiable(_entries);
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return Map<String, HglEffectMetadata>.unmodifiable(_entries);
      }

      final Map<dynamic, dynamic> rawMap;
      if (decoded['entries'] is Map) {
        rawMap = decoded['entries'] as Map<dynamic, dynamic>;
      } else {
        rawMap = decoded;
      }

      bool evictedStaleEntries = false;
      for (final entry in rawMap.entries) {
        if (entry.key is! String) continue;
        final normalizedKey = normalizeKey(entry.key as String);
        if (normalizedKey == null) continue;
        final stem = stemFromKey(normalizedKey);
        if (entry.value is Map) {
          final rawEntryMap = entry.value as Map;
          final rawName = rawEntryMap['displayName'];
          if (rawName is String && isInvalidDisplayName(rawName)) {
            evictedStaleEntries = true;
            continue;
          }
          if (rawName is String && isStemIdenticalDisplayName(rawName, stem)) {
            evictedStaleEntries = true;
            final rawDesc = rawEntryMap['description'];
            final cleanDesc = rawDesc is String && rawDesc.trim().isNotEmpty
                ? rawDesc.trim()
                : null;
            if (cleanDesc != null) {
              final rawUpdated = rawEntryMap['updatedAt'];
              final updatedAt = rawUpdated is String
                  ? DateTime.tryParse(rawUpdated)?.toUtc()
                  : null;
              _entries[normalizedKey] = HglEffectMetadata(
                description: cleanDesc,
                updatedAt: updatedAt,
              );
            }
            continue;
          }
        }
        final parsed = HglEffectMetadata.fromJson(entry.value);
        if (parsed != null && !parsed.isEmpty) {
          _entries[normalizedKey] = parsed;
        }
      }

      if (evictedStaleEntries) {
        try {
          await save();
        } catch (_) {
          // Non-fatal: stale entries remain evicted in memory.
        }
      }
    } catch (_) {
      // Ignore corrupt, truncated, or unreadable cache files gracefully.
      if (forceReload) {
        _entries.clear();
      }
    }

    return Map<String, HglEffectMetadata>.unmodifiable(_entries);
  }

  /// Returns the cached metadata for `<modelDir>/<STEM>`, or `null` if absent.
  HglEffectMetadata? get(String modelDir, String stem) {
    final cleanModel = modelDir.trim();
    final cleanStem = stem.trim().toUpperCase();
    if (cleanModel.isEmpty || cleanStem.isEmpty) return null;
    return _entries[keyFor(cleanModel, cleanStem)];
  }

  /// Returns all cached metadata entries for [modelDir] keyed by uppercase stem.
  Map<String, HglEffectMetadata> getForModel(String modelDir) {
    final prefix = '${modelDir.trim()}/';
    final result = <String, HglEffectMetadata>{};
    _entries.forEach((key, value) {
      if (key.startsWith(prefix)) {
        final stem = key.substring(prefix.length);
        if (stem.isNotEmpty) {
          result[stem] = value;
        }
      }
    });
    return Map<String, HglEffectMetadata>.unmodifiable(result);
  }

  /// Returns an unmodifiable snapshot of all cached entries keyed by `<modelDir>/<STEM>`.
  Map<String, HglEffectMetadata> get allEntries =>
      Map<String, HglEffectMetadata>.unmodifiable(_entries);

  /// Inserts, merges, or (when [overwrite] is `true`) replaces [metadata] for
  /// `<modelDir>/<STEM>` in memory. Rejects placeholder `CMN <n>` display names
  /// and strips stem-identical `displayName` strings (persisting `description`
  /// alone when available, and never overwriting a human-readable `displayName`
  /// with a stem-identical value). Returns `true` if the stored entry changed.
  bool put(
    String modelDir,
    String stem,
    HglEffectMetadata metadata, {
    bool overwrite = false,
  }) {
    if (isInvalidDisplayName(metadata.displayName)) return false;
    final cleanModel = modelDir.trim();
    final cleanStem = stem.trim().toUpperCase();
    if (cleanModel.isEmpty || cleanStem.isEmpty) return false;

    final incomingName =
        (metadata.hasDisplayName &&
            !isStemIdenticalDisplayName(metadata.displayName, cleanStem))
        ? metadata.displayName!.trim()
        : null;
    final incomingDesc = metadata.hasDescription
        ? metadata.description!.trim()
        : null;
    final normalizedIncoming = HglEffectMetadata(
      displayName: incomingName,
      description: incomingDesc,
      updatedAt: metadata.updatedAt,
    );
    if (normalizedIncoming.isEmpty) return false;

    final key = keyFor(cleanModel, cleanStem);
    final existing = _entries[key];
    final HglEffectMetadata next;
    if (!overwrite && existing != null) {
      next = existing.mergeWith(normalizedIncoming);
    } else if (overwrite &&
        existing != null &&
        !normalizedIncoming.hasDisplayName &&
        existing.hasDisplayName) {
      next = HglEffectMetadata(
        displayName: existing.displayName!.trim(),
        description: normalizedIncoming.description,
        updatedAt: normalizedIncoming.updatedAt ?? existing.updatedAt,
      );
    } else {
      next = normalizedIncoming;
    }

    if (existing != null &&
        existing.displayName == next.displayName &&
        existing.description == next.description) {
      return false;
    }
    _entries[key] = next;
    return true;
  }

  /// Atomically persists the cache map to [file] (`<appStorageDir>/hgl_metadata_cache.json`).
  /// No-op for in-memory caches (`file == null`).
  Future<void> save() async {
    final targetFile = file;
    if (targetFile == null) return;

    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }

    final sortedKeys = _entries.keys.toList()..sort();
    final serializedEntries = <String, dynamic>{
      for (final key in sortedKeys) key: _entries[key]!.toJson(),
    };

    final payload = <String, dynamic>{
      'version': 1,
      'entries': serializedEntries,
    };

    final tempFile = File(
      '${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}_${++_tempCounter}',
    );
    const encoder = JsonEncoder.withIndent('  ');

    try {
      await tempFile.writeAsString(encoder.convert(payload), flush: true);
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

  /// Clears in-memory entries and deletes [file] if present.
  Future<void> clear() async {
    _entries.clear();
    _loaded = true;
    final targetFile = file;
    if (targetFile != null && await targetFile.exists()) {
      try {
        await targetFile.delete();
      } catch (_) {}
    }
  }

  static String _stripTrailingSeparators(String path) {
    if (path.length <= 1) return path;
    var end = path.length;
    while (end > 1 && (path[end - 1] == '/' || path[end - 1] == '\\')) {
      end--;
    }
    return path.substring(0, end);
  }
}

