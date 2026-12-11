import 'dart:convert';

import 'package:flutter/services.dart';

import '../../models/device_family.dart';
import '../archive/hgl_catalog.dart';
import 'zd2_parser.dart';

/// Supported Zoom hardware targets referenced in the Zoom Effect Manager (ZEM)
/// `.ZD2` compatibility, index-selection, priority, and type-mapping tables.
enum ZemPedalTarget {
  ms50gp('ms50gp', 'MS-50G+'),
  ms60bp('ms60bp', 'MS-60B+'),
  ms70cdrp('ms70cdrp', 'MS-70CDR+'),
  ms200dp('ms200dp', 'MS-200D+'),
  ms80irp('ms80irp', 'MS-80IR+'),
  g1Four('g1Four', 'G1 Four'),
  g1xFour('g1xFour', 'G1X Four'),
  b1Four('b1Four', 'B1 Four'),
  b1xFour('b1xFour', 'B1X Four'),
  a1Four('a1Four', 'A1 Four'),
  a1xFour('a1xFour', 'A1X Four'),
  g3n('g3n', 'G3n'),
  g3xn('g3xn', 'G3Xn'),
  b3n('b3n', 'B3n'),
  g5n('g5n', 'G5n'),
  g6('g6', 'G6'),
  b6('b6', 'B6'),
  g11('g11', 'G11'),
  h8('h8', 'H8'),
  r12('r12', 'R12'),
  r20('r20', 'R20');

  /// Canonical JSON key stored in `assets/data/zem_effects_zd2.json`.
  final String key;

  /// Human-readable pedal model name matching ZEM spreadsheet headers.
  final String displayName;

  const ZemPedalTarget(this.key, this.displayName);

  static final Map<String, ZemPedalTarget> _byKey = {
    for (final target in values) target.key: target,
  };

  /// Looks up a [ZemPedalTarget] by its canonical JSON [key], or returns `null`.
  static ZemPedalTarget? fromKey(String key) => _byKey[key];

  /// Maps Signal Chain's [DeviceFamily] to the corresponding [ZemPedalTarget],
  /// or returns `null` for non-Zoom / unknown devices.
  static ZemPedalTarget? fromDeviceFamily(DeviceFamily family) {
    switch (family) {
      case DeviceFamily.zoomMs50gPlus:
        return ZemPedalTarget.ms50gp;
      case DeviceFamily.zoomMs60bPlus:
        return ZemPedalTarget.ms60bp;
      case DeviceFamily.zoomMs70cdrPlus:
        return ZemPedalTarget.ms70cdrp;
      case DeviceFamily.zoomMs200dPlus:
        return ZemPedalTarget.ms200dp;
      case DeviceFamily.zoomG1Four:
        return ZemPedalTarget.g1Four;
      case DeviceFamily.zoomG1xFour:
        return ZemPedalTarget.g1xFour;
      case DeviceFamily.zoomB1Four:
        return ZemPedalTarget.b1Four;
      case DeviceFamily.zoomB1xFour:
        return ZemPedalTarget.b1xFour;
      case DeviceFamily.line6BassPodPro:
      case DeviceFamily.unknown:
        return null;
    }
  }

  /// Maps an [HglArchiveTarget] preset to the corresponding [ZemPedalTarget].
  static ZemPedalTarget? fromHglTarget(HglArchiveTarget target) {
    if (target.deviceFamily != null) {
      final byFamily = fromDeviceFamily(target.deviceFamily!);
      if (byFamily != null) return byFamily;
    }
    switch (target.id) {
      case 'ms50g_plus':
        return ZemPedalTarget.ms50gp;
      case 'ms60b_plus':
        return ZemPedalTarget.ms60bp;
      case 'ms70cdr_plus':
        return ZemPedalTarget.ms70cdrp;
      case 'ms200d_plus':
        return ZemPedalTarget.ms200dp;
      case 'ms80ir_plus':
        return ZemPedalTarget.ms80irp;
      default:
        return null;
    }
  }
}

/// Per-pedal compatibility classification from ZEM's `Effects ZD2` matrix.
enum ZemCompatibilityFlag {
  /// `✔` — Included in the stock firmware.
  stock,

  /// `c` — Compatible without modifications.
  compatible,

  /// `pc` — Likely compatible without modifications (works on sibling models in
  /// the same series, untested on this exact model).
  likelyCompatible,

  /// `rc` — Compatible after replacing the `0x0C` header target index.
  remap0xC,

  /// `prc` — Likely compatible after replacing the `0x0C` header target index.
  likelyRemap0xC,

  /// `n` — Known incompatible.
  incompatible,

  /// Missing or unrecognized compatibility cell.
  unknown;

  /// Parses a raw ZEM compatibility flag string (`✔`, `c`, `pc`, `rc`, `prc`,
  /// `n`, plus upstream typo `pprc`).
  static ZemCompatibilityFlag fromRaw(String? raw) {
    switch (raw?.trim()) {
      case '✔':
        return ZemCompatibilityFlag.stock;
      case 'c':
        return ZemCompatibilityFlag.compatible;
      case 'pc':
        return ZemCompatibilityFlag.likelyCompatible;
      case 'rc':
        return ZemCompatibilityFlag.remap0xC;
      case 'prc':
      case 'pprc':
        return ZemCompatibilityFlag.likelyRemap0xC;
      case 'n':
        return ZemCompatibilityFlag.incompatible;
      default:
        return ZemCompatibilityFlag.unknown;
    }
  }

  /// True when the effect is expected to be installable on the target pedal
  /// (either natively or after `0x0C` target-header patching).
  bool get isInstallable =>
      this == stock ||
      this == compatible ||
      this == likelyCompatible ||
      this == remap0xC ||
      this == likelyRemap0xC;

  /// True when the `.ZD2` header bytes at `0x0C..0x10` must be patched for
  /// this target pedal.
  bool get requires0xCPatch => this == remap0xC || this == likelyRemap0xC;

  /// True when compatibility is inferred from sibling models rather than
  /// directly verified on this exact pedal.
  bool get isLikelyOnly => this == likelyCompatible || this == likelyRemap0xC;

  /// Raw symbol from the ZEM spreadsheet (`✔`, `c`, `pc`, `rc`, `prc`, `n`, or `''`).
  String get rawCode {
    switch (this) {
      case ZemCompatibilityFlag.stock:
        return '✔';
      case ZemCompatibilityFlag.compatible:
        return 'c';
      case ZemCompatibilityFlag.likelyCompatible:
        return 'pc';
      case ZemCompatibilityFlag.remap0xC:
        return 'rc';
      case ZemCompatibilityFlag.likelyRemap0xC:
        return 'prc';
      case ZemCompatibilityFlag.incompatible:
        return 'n';
      case ZemCompatibilityFlag.unknown:
        return '';
    }
  }

  /// Concise UI-ready label.
  String get label {
    switch (this) {
      case ZemCompatibilityFlag.stock:
        return 'Stock';
      case ZemCompatibilityFlag.compatible:
        return 'Compatible';
      case ZemCompatibilityFlag.likelyCompatible:
        return 'Likely Compatible';
      case ZemCompatibilityFlag.remap0xC:
        return 'Requires 0xC Patch';
      case ZemCompatibilityFlag.likelyRemap0xC:
        return 'Likely Compatible (0xC Patch)';
      case ZemCompatibilityFlag.incompatible:
        return 'Incompatible';
      case ZemCompatibilityFlag.unknown:
        return 'Unknown';
    }
  }

  /// Full human-readable explanation of this compatibility status.
  String get explanation {
    switch (this) {
      case ZemCompatibilityFlag.stock:
        return 'Included in the stock firmware for this pedal.';
      case ZemCompatibilityFlag.compatible:
        return 'Compatible without header modifications.';
      case ZemCompatibilityFlag.likelyCompatible:
        return 'Likely compatible without modifications (works on sibling models in this series, untested on this exact model).';
      case ZemCompatibilityFlag.remap0xC:
        return 'Compatible after patching the 0x0C target index in the .ZD2 header.';
      case ZemCompatibilityFlag.likelyRemap0xC:
        return 'Likely compatible after patching the 0x0C target index (works on sibling models in this series, untested on this exact model).';
      case ZemCompatibilityFlag.incompatible:
        return 'Known incompatible with this pedal.';
      case ZemCompatibilityFlag.unknown:
        return 'Compatibility has not been recorded for this pedal.';
    }
  }
}

/// Whether ZEM selects the original (`O`) or alternative (`A`) 32-bit Effect ID
/// for a given variant on a specific pedal.
enum ZemIndexChoice {
  /// `O` — Use the variant's original 32-bit Effect ID (`index`).
  original,

  /// `A` — Remap to the variant's collision-free alternative 32-bit Effect ID (`altIndex`).
  alternative;

  static ZemIndexChoice? fromRaw(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'O':
        return ZemIndexChoice.original;
      case 'A':
        return ZemIndexChoice.alternative;
      default:
        return null;
    }
  }

  String get rawCode => this == original ? 'O' : 'A';
}

/// Immutable representation of a single `.ZD2` effect variant row from ZEM.
class ZemEffectVariant {
  /// Priority sentinel indicating the variant is unavailable on a given pedal.
  static const int unavailablePriority = 255;

  /// Forward-filled ZEM logical effect group number (`№`).
  final int zemNo;

  /// Human-readable effect name from ZEM (e.g., `'Comp'`, `'OptComp'`).
  final String name;

  /// Program category label (e.g., `'Dynamics'`).
  final String type;

  /// Device hardware type string (e.g., `'DYNAMICS'`, `'PITCH SHIFT'`).
  final String typeInDevice;

  /// Original 32-bit unsigned Effect ID (`index`, e.g., `0x01000010`).
  final int index;

  /// Collision-free alternative 32-bit unsigned Effect ID (`alt. index`, e.g., `0x01FE0010`).
  final int altIndex;

  /// Target header 4-byte value at `.ZD2` offset `0x0C` (`0xC index`, e.g.,
  /// `0x07000000`, `0x90000000`) stored in ZEM's raw file-order (big-endian
  /// hex dump) notation.
  ///
  /// Use [targetMaskLe] to compare directly against `ParsedZd2Effect.targetMask`
  /// (which reads bytes `0x0C..0x10` as `uint32le`, e.g., `0x00000007` /
  /// `0x00000090`).
  final int index0xC;

  /// Version string from ZEM (e.g., `'1.40'`, `'1.10'`).
  final String version;

  /// Uppercase 8.3 `.ZD2` filename in device flash (e.g., `'COMP.ZD2'`).
  final String fileInDevice;

  /// Optional required `.ZIR` impulse-response filename, or `null` if none.
  final String? zir;

  /// Per-pedal compatibility flags from `Effects ZD2`.
  final Map<ZemPedalTarget, ZemCompatibilityFlag> compatibilityByPedal;

  /// Per-pedal `O` vs `A` Effect ID selection from `Effects ZD2 - index selection`.
  final Map<ZemPedalTarget, ZemIndexChoice> indexSelectionByPedal;

  /// Per-pedal variant selection priority (`0..255`; lower is higher priority,
  /// `255` = unavailable) from `Effects ZD2 - priority`.
  final Map<ZemPedalTarget, int> priorityByPedal;

  /// English effect description from ZEM.
  final String description;

  ZemEffectVariant({
    required this.zemNo,
    required this.name,
    required this.type,
    required this.typeInDevice,
    required this.index,
    required this.altIndex,
    required this.index0xC,
    required this.version,
    required this.fileInDevice,
    this.zir,
    required Map<ZemPedalTarget, ZemCompatibilityFlag> compatibilityByPedal,
    required Map<ZemPedalTarget, ZemIndexChoice> indexSelectionByPedal,
    required Map<ZemPedalTarget, int> priorityByPedal,
    required this.description,
  }) : compatibilityByPedal = Map.unmodifiable(compatibilityByPedal),
       indexSelectionByPedal = Map.unmodifiable(indexSelectionByPedal),
       priorityByPedal = Map.unmodifiable(priorityByPedal);

  /// Uppercase filename stem without the `.ZD2` extension (e.g., `'COMP'`).
  String get stem => ZemEffectDatabase.extractStem(fileInDevice);

  /// Formatted uppercase 32-bit hex string for [index].
  String get formattedIndex => _formatHex32(index);

  /// Formatted uppercase 32-bit hex string for [altIndex].
  String get formattedAltIndex => _formatHex32(altIndex);

  /// Formatted uppercase 32-bit hex string for [index0xC].
  String get formattedIndex0xC => _formatHex32(index0xC);

  /// Little-endian `uint32` representation of [index0xC] matching
  /// `ParsedZd2Effect.targetMask` (e.g., ZEM `0x07000000` -> raw bytes
  /// `07 00 00 00` -> `0x00000007`; ZEM `0x90000000` -> `90 00 00 00` ->
  /// `0x00000090`).
  int get targetMaskLe => ZemEffectDatabase.byteSwap32(index0xC);

  /// Returns the compatibility flag for [pedal], defaulting to
  /// [ZemCompatibilityFlag.unknown] when unrecorded.
  ZemCompatibilityFlag compatibilityFor(ZemPedalTarget pedal) =>
      compatibilityByPedal[pedal] ?? ZemCompatibilityFlag.unknown;

  /// Returns the `O` vs `A` index selection for [pedal], or `null` if unrecorded.
  ZemIndexChoice? indexSelectionFor(ZemPedalTarget pedal) =>
      indexSelectionByPedal[pedal];

  /// Returns the numeric priority (`0..255`) for [pedal], or `null` if unrecorded.
  int? priorityFor(ZemPedalTarget pedal) => priorityByPedal[pedal];

  /// True when [priorityFor] explicitly marks this variant unavailable (`255`)
  /// on [pedal].
  bool isUnavailableByPriorityFor(ZemPedalTarget pedal) =>
      priorityByPedal[pedal] == unavailablePriority;

  /// Returns the recommended 32-bit Effect ID for [pedal]: [altIndex] when
  /// ZEM specifies [ZemIndexChoice.alternative], otherwise [index].
  int recommendedEffectIdFor(ZemPedalTarget pedal) =>
      indexSelectionByPedal[pedal] == ZemIndexChoice.alternative
      ? altIndex
      : index;

  factory ZemEffectVariant.fromJson(Map<String, dynamic> json) {
    final compatMap = <ZemPedalTarget, ZemCompatibilityFlag>{};
    final rawCompat = json['compatibility'];
    if (rawCompat is Map) {
      for (final entry in rawCompat.entries) {
        final target = ZemPedalTarget.fromKey(entry.key.toString());
        if (target != null && entry.value is String) {
          compatMap[target] = ZemCompatibilityFlag.fromRaw(entry.value as String);
        }
      }
    }

    final indexSelMap = <ZemPedalTarget, ZemIndexChoice>{};
    final rawIndexSel = json['indexSelection'];
    if (rawIndexSel is Map) {
      for (final entry in rawIndexSel.entries) {
        final target = ZemPedalTarget.fromKey(entry.key.toString());
        if (target != null && entry.value is String) {
          final choice = ZemIndexChoice.fromRaw(entry.value as String);
          if (choice != null) {
            indexSelMap[target] = choice;
          }
        }
      }
    }

    final priorityMap = <ZemPedalTarget, int>{};
    final rawPriority = json['priority'];
    if (rawPriority is Map) {
      for (final entry in rawPriority.entries) {
        final target = ZemPedalTarget.fromKey(entry.key.toString());
        final value = entry.value;
        if (target != null && value is num) {
          priorityMap[target] = value.toInt();
        }
      }
    }

    return ZemEffectVariant(
      zemNo: (json['zemNo'] as num).toInt(),
      name: (json['name'] as String?)?.trim() ?? '',
      type: (json['type'] as String?)?.trim() ?? '',
      typeInDevice: ((json['typeInDevice'] as String?) ?? '').trim().toUpperCase(),
      index: _parseHexInt(json['index']),
      altIndex: _parseHexInt(json['altIndex']),
      index0xC: _parseHexInt(json['index0xC']),
      version: (json['version'] as String?)?.trim() ?? '',
      fileInDevice: ((json['fileInDevice'] as String?) ?? '').trim().toUpperCase(),
      zir: (json['zir'] as String?)?.trim(),
      compatibilityByPedal: compatMap,
      indexSelectionByPedal: indexSelMap,
      priorityByPedal: priorityMap,
      description: (json['description'] as String?)?.trim() ?? '',
    );
  }
}

/// Per-pedal hardware category group-byte mapping from ZEM's `Types ZD2` sheet.
class ZemTypeMapping {
  /// Uppercase `.ZD2` header type string (e.g., `'PITCH SHIFT'`, `'DYNAMICS'`).
  final String typeInDevice;

  /// Human-readable program category name (e.g., `'Modulation'`, `'Dynamics'`).
  final String typeInProgram;

  /// Per-pedal target hardware group byte (`0x00..0xFF`).
  final Map<ZemPedalTarget, int> groupByteByPedal;

  ZemTypeMapping({
    required this.typeInDevice,
    required this.typeInProgram,
    required Map<ZemPedalTarget, int> groupByteByPedal,
  }) : groupByteByPedal = Map.unmodifiable(groupByteByPedal);

  /// Returns the hardware group byte for [pedal], or `null` if unmapped.
  int? groupByteFor(ZemPedalTarget pedal) => groupByteByPedal[pedal];

  factory ZemTypeMapping.fromJson(Map<String, dynamic> json) {
    final groupBytes = <ZemPedalTarget, int>{};
    final rawGroupBytes = json['groupBytes'];
    if (rawGroupBytes is Map) {
      for (final entry in rawGroupBytes.entries) {
        final target = ZemPedalTarget.fromKey(entry.key.toString());
        if (target != null && entry.value != null) {
          groupBytes[target] = _parseHexInt(entry.value) & 0xFF;
        }
      }
    }

    return ZemTypeMapping(
      typeInDevice: ((json['typeInDevice'] as String?) ?? '').trim().toUpperCase(),
      typeInProgram: (json['typeInProgram'] as String?)?.trim() ?? '',
      groupByteByPedal: groupBytes,
    );
  }
}

/// Zero-dependency offline lookup service for ZEM `.ZD2` effect metadata,
/// per-pedal compatibility, collision-free alternative Effect IDs, and
/// `Types ZD2` group byte mappings.
class ZemEffectDatabase {
  /// Default Flutter asset path registered in `pubspec.yaml`.
  static const String defaultAssetPath = 'assets/data/zem_effects_zd2.json';

  /// Schema version of the bundled JSON database.
  final int schemaVersion;

  /// Source workbook filename recorded by `tool/import_zem_zd2.py`.
  final String source;

  /// All `.ZD2` effect variants in spreadsheet order.
  final List<ZemEffectVariant> variants;

  /// All `Types ZD2` category-to-group-byte mappings.
  final List<ZemTypeMapping> typeMappings;

  /// O(1) lookup by composite key [fileAndIndexKey] (`'<FILE.ZD2>|<index>'`).
  final Map<String, List<ZemEffectVariant>> byFileAndIndex;

  /// O(1) lookup by original 32-bit [ZemEffectVariant.index].
  final Map<int, List<ZemEffectVariant>> byIndex;

  /// O(1) reverse lookup by unique 32-bit [ZemEffectVariant.altIndex].
  final Map<int, ZemEffectVariant> byAltIndex;

  /// O(1) lookup by uppercase [ZemEffectVariant.fileInDevice] (e.g., `'COMP.ZD2'`).
  final Map<String, List<ZemEffectVariant>> byFile;

  /// O(1) lookup by ZEM logical effect number ([ZemEffectVariant.zemNo]).
  final Map<int, List<ZemEffectVariant>> byZemNo;

  /// O(1) lookup by uppercase [ZemTypeMapping.typeInDevice].
  final Map<String, ZemTypeMapping> byTypeInDevice;

  ZemEffectDatabase._({
    required this.schemaVersion,
    required this.source,
    required List<ZemEffectVariant> variants,
    required List<ZemTypeMapping> typeMappings,
    required Map<String, List<ZemEffectVariant>> byFileAndIndex,
    required Map<int, List<ZemEffectVariant>> byIndex,
    required Map<int, ZemEffectVariant> byAltIndex,
    required Map<String, List<ZemEffectVariant>> byFile,
    required Map<int, List<ZemEffectVariant>> byZemNo,
    required Map<String, ZemTypeMapping> byTypeInDevice,
  }) : variants = List.unmodifiable(variants),
       typeMappings = List.unmodifiable(typeMappings),
       byFileAndIndex = Map.unmodifiable(byFileAndIndex),
       byIndex = Map.unmodifiable(byIndex),
       byAltIndex = Map.unmodifiable(byAltIndex),
       byFile = Map.unmodifiable(byFile),
       byZemNo = Map.unmodifiable(byZemNo),
       byTypeInDevice = Map.unmodifiable(byTypeInDevice);

  /// Loads the bundled database from Flutter's asset bundle (`rootBundle` by
  /// default).
  static Future<ZemEffectDatabase> loadFromAsset({
    String assetPath = defaultAssetPath,
    AssetBundle? bundle,
  }) async {
    final jsonString = await (bundle ?? rootBundle).loadString(assetPath);
    return ZemEffectDatabase.fromJsonString(jsonString);
  }

  /// Parses the database synchronously from a raw JSON string (ideal for fast
  /// pure-Dart unit tests without Flutter asset bindings).
  factory ZemEffectDatabase.fromJsonString(String jsonString) {
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('ZEM database JSON root must be an object.');
    }
    return ZemEffectDatabase.fromJsonMap(decoded);
  }

  /// Builds a [ZemEffectDatabase] and all O(1) lookup indexes from a decoded
  /// JSON map.
  factory ZemEffectDatabase.fromJsonMap(Map<String, dynamic> json) {
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    final source = (json['source'] as String?) ?? '';

    final rawEffects = json['effects'];
    if (rawEffects is! List) {
      throw const FormatException('ZEM database JSON missing "effects" list.');
    }
    final rawTypes = json['types'];
    if (rawTypes is! List) {
      throw const FormatException('ZEM database JSON missing "types" list.');
    }

    final variants = <ZemEffectVariant>[
      for (final item in rawEffects)
        if (item is Map<String, dynamic>) ZemEffectVariant.fromJson(item),
    ];

    final typeMappings = <ZemTypeMapping>[
      for (final item in rawTypes)
        if (item is Map<String, dynamic>) ZemTypeMapping.fromJson(item),
    ];

    final byFileAndIndexMut = <String, List<ZemEffectVariant>>{};
    final byIndexMut = <int, List<ZemEffectVariant>>{};
    final byAltIndexMut = <int, ZemEffectVariant>{};
    final byFileMut = <String, List<ZemEffectVariant>>{};
    final byZemNoMut = <int, List<ZemEffectVariant>>{};

    for (final v in variants) {
      final fiKey = fileAndIndexKey(v.fileInDevice, v.index);
      byFileAndIndexMut.putIfAbsent(fiKey, () => <ZemEffectVariant>[]).add(v);
      byIndexMut.putIfAbsent(v.index, () => <ZemEffectVariant>[]).add(v);
      byAltIndexMut.putIfAbsent(v.altIndex, () => v);
      byFileMut.putIfAbsent(v.fileInDevice, () => <ZemEffectVariant>[]).add(v);
      byZemNoMut.putIfAbsent(v.zemNo, () => <ZemEffectVariant>[]).add(v);
    }

    final byTypeMut = <String, ZemTypeMapping>{
      for (final mapping in typeMappings) mapping.typeInDevice: mapping,
    };

    return ZemEffectDatabase._(
      schemaVersion: schemaVersion,
      source: source,
      variants: variants,
      typeMappings: typeMappings,
      byFileAndIndex: {
        for (final e in byFileAndIndexMut.entries)
          e.key: List.unmodifiable(e.value),
      },
      byIndex: {
        for (final e in byIndexMut.entries) e.key: List.unmodifiable(e.value),
      },
      byAltIndex: byAltIndexMut,
      byFile: {
        for (final e in byFileMut.entries) e.key: List.unmodifiable(e.value),
      },
      byZemNo: {
        for (final e in byZemNoMut.entries) e.key: List.unmodifiable(e.value),
      },
      byTypeInDevice: byTypeMut,
    );
  }

  /// Builds the composite key used by [byFileAndIndex].
  static String fileAndIndexKey(String fileInDevice, int index) =>
      '${normalizeFileName(fileInDevice)}|${index & 0xFFFFFFFF}';

  /// Normalizes a filename or stem (with or without path separators or `.ZD2`
  /// extension) to uppercase `<STEM>.ZD2` (e.g., `'comp'` -> `'COMP.ZD2'`).
  static String normalizeFileName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final slashIdx = trimmed.lastIndexOf('/');
    final backslashIdx = trimmed.lastIndexOf('\\');
    final sepIdx = slashIdx > backslashIdx ? slashIdx : backslashIdx;
    final base = (sepIdx >= 0 ? trimmed.substring(sepIdx + 1) : trimmed)
        .trim()
        .toUpperCase();
    if (base.isEmpty) return '';
    if (base.endsWith('.ZD2')) return base;
    if (base.endsWith('.ZIP')) {
      return '${base.substring(0, base.length - 4)}.ZD2';
    }
    return '$base.ZD2';
  }

  /// Extracts the uppercase stem without extension (e.g., `'COMP.ZD2'` -> `'COMP'`).
  static String extractStem(String raw) {
    final normalized = normalizeFileName(raw);
    if (normalized.endsWith('.ZD2')) {
      return normalized.substring(0, normalized.length - 4);
    }
    return normalized;
  }

  /// Resolves the best-matching [ZemEffectVariant] for a parsed `.ZD2` binary.
  ///
  /// Resolution order:
  /// 1. Reverse lookup on [byAltIndex] (handles `.ZD2` files already remapped
  ///    to a ZEM alternative Effect ID).
  /// 2. Composite `(fileInDevice, intEffectId)` lookup via [byFileAndIndex].
  /// 3. Fallback by `intEffectId` via [byIndex].
  /// 4. Fallback by `fileInDevice` via [byFile].
  ///
  /// When multiple variants share the same `(fileInDevice, index)` (e.g.,
  /// `COMP.ZD2` v1.40 `0x07000000` vs v1.10 `0x90000000`), disambiguates using
  /// [ParsedZd2Effect.targetMask] (`0x0C` bytes) and [ParsedZd2Effect.version],
  /// then [preferredPedal] priority if still tied.
  ZemEffectVariant? resolveVariant(
    ParsedZd2Effect parsed, {
    String? sourceFilename,
    ZemPedalTarget? preferredPedal,
  }) {
    final effectId = parsed.intEffectId & 0xFFFFFFFF;
    final altMatch = byAltIndex[effectId];
    if (altMatch != null) {
      return altMatch;
    }

    final rawFile = sourceFilename ?? parsed.sourceFilename;
    final normalizedFile =
        rawFile != null && rawFile.trim().isNotEmpty
            ? normalizeFileName(rawFile)
            : null;

    if (normalizedFile != null && normalizedFile.isNotEmpty) {
      final fiMatches = byFileAndIndex[fileAndIndexKey(normalizedFile, effectId)];
      if (fiMatches != null && fiMatches.isNotEmpty) {
        return _disambiguate(
          fiMatches,
          fileInDevice: normalizedFile,
          version: parsed.version,
          targetMask: parsed.targetMask,
          preferredPedal: preferredPedal,
        );
      }
    }

    final idxMatches = byIndex[effectId];
    if (idxMatches != null && idxMatches.isNotEmpty) {
      return _disambiguate(
        idxMatches,
        fileInDevice: normalizedFile,
        version: parsed.version,
        targetMask: parsed.targetMask,
        preferredPedal: preferredPedal,
      );
    }

    if (normalizedFile != null && normalizedFile.isNotEmpty) {
      final fileMatches = byFile[normalizedFile];
      if (fileMatches != null && fileMatches.isNotEmpty) {
        return _disambiguate(
          fileMatches,
          fileInDevice: normalizedFile,
          version: parsed.version,
          targetMask: parsed.targetMask,
          preferredPedal: preferredPedal,
        );
      }
    }

    return null;
  }

  /// Pre-download lookup by filename or stem (e.g., `'COMP'` or `'COMP.ZD2'`)
  /// and optional 32-bit [effectId], [version], [targetMask], or [preferredPedal].
  ///
  /// Useful in the HGL Archive Browser before a `.ZD2` binary has been
  /// downloaded and parsed.
  ZemEffectVariant? resolvePreDownload({
    required String stemOrFile,
    int? effectId,
    String? version,
    int? targetMask,
    ZemPedalTarget? preferredPedal,
  }) {
    final normalizedId = effectId != null ? (effectId & 0xFFFFFFFF) : null;
    if (normalizedId != null) {
      final altMatch = byAltIndex[normalizedId];
      if (altMatch != null) {
        return altMatch;
      }
    }

    final normalizedFile = normalizeFileName(stemOrFile);
    if (normalizedFile.isNotEmpty && normalizedId != null) {
      final fiMatches =
          byFileAndIndex[fileAndIndexKey(normalizedFile, normalizedId)];
      if (fiMatches != null && fiMatches.isNotEmpty) {
        return _disambiguate(
          fiMatches,
          fileInDevice: normalizedFile,
          version: version,
          targetMask: targetMask,
          preferredPedal: preferredPedal,
        );
      }
    }

    if (normalizedFile.isNotEmpty) {
      final fileMatches = byFile[normalizedFile];
      if (fileMatches != null && fileMatches.isNotEmpty) {
        return _disambiguate(
          fileMatches,
          fileInDevice: normalizedFile,
          version: version,
          targetMask: targetMask,
          preferredPedal: preferredPedal,
        );
      }
    }

    if (normalizedId != null) {
      final idxMatches = byIndex[normalizedId];
      if (idxMatches != null && idxMatches.isNotEmpty) {
        return _disambiguate(
          idxMatches,
          fileInDevice: normalizedFile.isNotEmpty ? normalizedFile : null,
          version: version,
          targetMask: targetMask,
          preferredPedal: preferredPedal,
        );
      }
    }

    return null;
  }

  /// Resolves the target hardware group byte (`0x00..0xFF`) for [typeInDevice]
  /// on [pedal] using ZEM's `Types ZD2` table, or returns `null` if unmapped.
  int? resolveGroupByte(String typeInDevice, ZemPedalTarget pedal) {
    final normalized = typeInDevice.trim().toUpperCase();
    if (normalized.isEmpty) return null;
    return byTypeInDevice[normalized]?.groupByteFor(pedal);
  }

  ZemEffectVariant _disambiguate(
    List<ZemEffectVariant> candidates, {
    String? fileInDevice,
    String? version,
    int? targetMask,
    ZemPedalTarget? preferredPedal,
  }) {
    if (candidates.length == 1) return candidates.first;

    var pool = candidates;

    if (fileInDevice != null && fileInDevice.isNotEmpty) {
      final fileFiltered =
          pool.where((v) => v.fileInDevice == fileInDevice).toList();
      if (fileFiltered.isNotEmpty) {
        pool = fileFiltered;
        if (pool.length == 1) return pool.first;
      }
    }

    final normalizedVersion = version?.trim();
    final hasVersion =
        normalizedVersion != null && normalizedVersion.isNotEmpty;
    final hasMask = targetMask != null;

    if (hasMask && hasVersion) {
      final exact = pool
          .where(
            (v) =>
                _matchesTargetMask(v.index0xC, targetMask) &&
                v.version == normalizedVersion,
          )
          .toList();
      if (exact.isNotEmpty) {
        pool = exact;
        if (pool.length == 1) return pool.first;
      }
    }

    if (hasMask) {
      final maskFiltered =
          pool.where((v) => _matchesTargetMask(v.index0xC, targetMask)).toList();
      if (maskFiltered.isNotEmpty) {
        pool = maskFiltered;
        if (pool.length == 1) return pool.first;
      }
    }

    if (hasVersion) {
      final versionFiltered =
          pool.where((v) => v.version == normalizedVersion).toList();
      if (versionFiltered.isNotEmpty) {
        pool = versionFiltered;
        if (pool.length == 1) return pool.first;
      }
    }

    if (preferredPedal != null) {
      final sorted = List<ZemEffectVariant>.of(pool)
        ..sort((a, b) {
          final pa =
              a.priorityFor(preferredPedal) ??
              ZemEffectVariant.unavailablePriority;
          final pb =
              b.priorityFor(preferredPedal) ??
              ZemEffectVariant.unavailablePriority;
          return pa.compareTo(pb);
        });
      return sorted.first;
    }

    return pool.first;
  }

  /// Byte-swaps a 32-bit unsigned integer between ZEM's raw file-order
  /// `index0xC` notation (e.g., `0x90000000`) and `Zd2Parser`'s `uint32le`
  /// `targetMask` representation (e.g., `0x00000090`).
  static int byteSwap32(int value) {
    final v = value & 0xFFFFFFFF;
    return ((v & 0x000000FF) << 24) |
        ((v & 0x0000FF00) << 8) |
        ((v & 0x00FF0000) >> 8) |
        ((v & 0xFF000000) >> 24);
  }

  static bool _matchesTargetMask(int index0xC, int targetMask) {
    final masked = targetMask & 0xFFFFFFFF;
    return byteSwap32(index0xC) == masked || (index0xC & 0xFFFFFFFF) == masked;
  }
}

int _parseHexInt(Object? raw) {
  if (raw is int) return raw & 0xFFFFFFFF;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('0x') || trimmed.startsWith('0X')) {
      return int.parse(trimmed.substring(2), radix: 16) & 0xFFFFFFFF;
    }
    return int.parse(trimmed, radix: 16) & 0xFFFFFFFF;
  }
  throw FormatException('Expected hex integer string, got: $raw');
}

String _formatHex32(int value) =>
    '0x${(value & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}';
