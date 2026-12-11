import 'dart:typed_data';

import '../../models/device_family.dart';
import 'zd2_parser.dart';

export 'zd2_header_patcher.dart';

/// Immutable descriptor for a native hardware category group on a Zoom `0x6E` pedal.
class ZoomDeviceCategory {
  /// Single-byte hardware group identifier used in `.ZD2` offset `0x5F` and
  /// `FLST_SEQ.ZT2` `>>>\0<groupByte>` block markers.
  final int groupByte;

  /// Canonical uppercase hardware category label displayed on the pedal and in
  /// install previews (e.g., `'REVERB'`, `'DELAY'`, `'SFX'`, `'MODULATION'`).
  final String hardwareName;

  /// Exact category label matching the device's stock Effect Palette catalog
  /// (e.g., `'Reverb'`, `'Delay'`, `'SFX'`, `'Overdrive/Distortion'`, `'Filter / EQ'`).
  final String paletteCategory;

  const ZoomDeviceCategory({
    required this.groupByte,
    required this.hardwareName,
    required this.paletteCategory,
  });

  /// Formats [groupByte] as uppercase `'0xXX'`.
  String get formattedGroupByte => formatGroupByte(groupByte);

  /// Formats any 8-bit group byte as uppercase `'0xXX'`.
  static String formatGroupByte(int byte) =>
      '0x${(byte & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ZoomDeviceCategory &&
          runtimeType == other.runtimeType &&
          groupByte == other.groupByte &&
          hardwareName == other.hardwareName &&
          paletteCategory == other.paletteCategory;

  @override
  int get hashCode => Object.hash(groupByte, hardwareName, paletteCategory);

  @override
  String toString() =>
      'ZoomDeviceCategory($hardwareName / $paletteCategory, $formattedGroupByte)';
}

/// Preview plan describing whether a parsed `.ZD2` effect maps to a different
/// native hardware category group byte on a target Zoom device family.
class Zd2CategoryRemapPlan {
  /// Original `.ZD2` header `0x5F` group byte.
  final int originalGroupByte;

  /// Original `.ZD2` header `0x6F..0x7A` group name string.
  final String originalGroupName;

  /// Matching native category on the target device family, or `null` if the
  /// target pedal has no equivalent category for [originalGroupName].
  final ZoomDeviceCategory? targetCategory;

  /// Target hardware family evaluated for this plan.
  final DeviceFamily targetFamily;

  const Zd2CategoryRemapPlan({
    required this.originalGroupByte,
    required this.originalGroupName,
    required this.targetCategory,
    required this.targetFamily,
  });

  /// True when [targetCategory] exists on [targetFamily] and its group byte
  /// differs from [originalGroupByte].
  bool get canRemap =>
      targetCategory != null &&
      (targetCategory!.groupByte & 0xFF) != (originalGroupByte & 0xFF);

  /// Group byte that would be written if remapping is applied (or
  /// [originalGroupByte] when no remapping applies).
  int get effectiveGroupByte =>
      canRemap ? targetCategory!.groupByte : originalGroupByte;
}

/// Immutable result of [Zd2CategoryRemapper.remapCategoryForDevice].
class Zd2CategoryRemapResult {
  /// Output `.ZD2` bytes: an in-memory patched copy when [wasRemapped] is
  /// `true`, or the exact original [Uint8List] untouched when `false`.
  final Uint8List bytes;

  /// Parsed & validated `.ZD2` metadata corresponding to [bytes].
  final ParsedZd2Effect parsedEffect;

  /// True when byte `0x5F` was updated and header CRC32 (`0x08`) recalculated.
  final bool wasRemapped;

  /// Original `.ZD2` header `0x5F` group byte prior to remapping.
  final int originalGroupByte;

  /// Resulting `.ZD2` header `0x5F` group byte in [bytes].
  final int targetGroupByte;

  /// Original `.ZD2` header `groupName`.
  final String originalGroupName;

  /// Matched native category on the target device, or `null` if unmapped.
  final ZoomDeviceCategory? targetCategory;

  const Zd2CategoryRemapResult({
    required this.bytes,
    required this.parsedEffect,
    required this.wasRemapped,
    required this.originalGroupByte,
    required this.targetGroupByte,
    required this.originalGroupName,
    required this.targetCategory,
  });
}

enum _SemanticCategory {
  dynamics,
  filter,
  eq,
  booster,
  overdrive,
  distortion,
  fuzz,
  drive,
  preamp,
  amp,
  cabinet,
  modulation,
  pitch,
  synth,
  sfx,
  delay,
  reverb,
  pedal,
}

/// Pure-Dart, zero-dependency category mapper and in-memory `.ZD2` group-byte
/// patcher for Zoom `0x6E` (MS+ and Zoom Four) pedals.
///
/// ### Binary Patch Contract
/// When remapping a cross-model `.ZD2` to a target pedal's native category:
/// - **ONLY** byte `0x5F` (`group`) and the 4-byte little-endian header CRC32
///   checksum at `0x08` are updated on a fresh in-memory copy.
/// - The 32-bit Effect ID at `0x60..0x64` and all DSP/parameter chunks remain
///   **100% unchanged** for full patch compatibility with Zoom Effect Manager
///   and other tools.
/// - The input buffer and any stored `.ZD2` files on disk are never mutated.
class Zd2CategoryRemapper {
  const Zd2CategoryRemapper._();

  /// Verified `.ZD2` header offset for the 1-byte hardware category group field.
  static const int groupByteOffset = 0x5F;

  /// Verified `.ZD2` header offset for the 32-bit LE header CRC32 checksum.
  static const int checksumOffset = 0x08;

  /// Verified `.ZD2` header offset for the 32-bit LE DSP Effect ID (never altered).
  static const int effectIdOffset = 0x60;

  static const List<ZoomDeviceCategory> _ms60bPlusCategories = [
    ZoomDeviceCategory(
      groupByte: 0x01,
      hardwareName: 'DYNAMICS',
      paletteCategory: 'Dynamics',
    ),
    ZoomDeviceCategory(
      groupByte: 0x02,
      hardwareName: 'FILTER',
      paletteCategory: 'Filter',
    ),
    ZoomDeviceCategory(
      groupByte: 0x03,
      hardwareName: 'DRIVE',
      paletteCategory: 'Overdrive/Distortion',
    ),
    ZoomDeviceCategory(
      groupByte: 0x04,
      hardwareName: 'PREAMP',
      paletteCategory: 'Preamp',
    ),
    ZoomDeviceCategory(
      groupByte: 0x05,
      hardwareName: 'AMPS',
      paletteCategory: 'Amps',
    ),
    ZoomDeviceCategory(
      groupByte: 0x06,
      hardwareName: 'MODULATION',
      paletteCategory: 'Modulation',
    ),
    ZoomDeviceCategory(
      groupByte: 0x07,
      hardwareName: 'PITCH',
      paletteCategory: 'Pitch',
    ),
    ZoomDeviceCategory(
      groupByte: 0x08,
      hardwareName: 'SYNTHS',
      paletteCategory: 'Synths',
    ),
    ZoomDeviceCategory(
      groupByte: 0x09,
      hardwareName: 'SFX',
      paletteCategory: 'SFX',
    ),
    ZoomDeviceCategory(
      groupByte: 0x0A,
      hardwareName: 'DELAY',
      paletteCategory: 'Delay',
    ),
    ZoomDeviceCategory(
      groupByte: 0x0B,
      hardwareName: 'REVERB',
      paletteCategory: 'Reverb',
    ),
  ];

  static const List<ZoomDeviceCategory> _ms50gPlusCategories = [
    ZoomDeviceCategory(
      groupByte: 0x01,
      hardwareName: 'DYNAMICS',
      paletteCategory: 'Dynamics',
    ),
    ZoomDeviceCategory(
      groupByte: 0x02,
      hardwareName: 'FILTER',
      paletteCategory: 'Filter / EQ',
    ),
    ZoomDeviceCategory(
      groupByte: 0x03,
      hardwareName: 'DRIVE',
      paletteCategory: 'Drive / Distortion',
    ),
    ZoomDeviceCategory(
      groupByte: 0x04,
      hardwareName: 'AMP',
      paletteCategory: 'Amp Model',
    ),
    ZoomDeviceCategory(
      groupByte: 0x06,
      hardwareName: 'MODULATION',
      paletteCategory: 'Modulation',
    ),
    ZoomDeviceCategory(
      groupByte: 0x07,
      hardwareName: 'SFX',
      paletteCategory: 'Special / SFX',
    ),
    ZoomDeviceCategory(
      groupByte: 0x08,
      hardwareName: 'DELAY',
      paletteCategory: 'Delay',
    ),
    ZoomDeviceCategory(
      groupByte: 0x09,
      hardwareName: 'REVERB',
      paletteCategory: 'Reverb',
    ),
  ];

  static const List<ZoomDeviceCategory> _ms70cdrPlusCategories = [
    ZoomDeviceCategory(
      groupByte: 0x01,
      hardwareName: 'DYNAMICS',
      paletteCategory: 'Dynamics',
    ),
    ZoomDeviceCategory(
      groupByte: 0x02,
      hardwareName: 'FILTER',
      paletteCategory: 'Filter / EQ',
    ),
    ZoomDeviceCategory(
      groupByte: 0x06,
      hardwareName: 'MODULATION',
      paletteCategory: 'Modulation',
    ),
    ZoomDeviceCategory(
      groupByte: 0x07,
      hardwareName: 'SFX',
      paletteCategory: 'Special / SFX',
    ),
    ZoomDeviceCategory(
      groupByte: 0x08,
      hardwareName: 'DELAY',
      paletteCategory: 'Delay',
    ),
    ZoomDeviceCategory(
      groupByte: 0x09,
      hardwareName: 'REVERB',
      paletteCategory: 'Reverb',
    ),
  ];

  static const List<ZoomDeviceCategory> _ms200dPlusCategories = [
    ZoomDeviceCategory(
      groupByte: 0x01,
      hardwareName: 'BOOSTER',
      paletteCategory: 'Boost / Drive',
    ),
    ZoomDeviceCategory(
      groupByte: 0x02,
      hardwareName: 'OVERDRIVE',
      paletteCategory: 'Overdrive',
    ),
    ZoomDeviceCategory(
      groupByte: 0x03,
      hardwareName: 'DISTORTION',
      paletteCategory: 'Distortion',
    ),
    ZoomDeviceCategory(
      groupByte: 0x04,
      hardwareName: 'FUZZ',
      paletteCategory: 'Fuzz',
    ),
    ZoomDeviceCategory(
      groupByte: 0x05,
      hardwareName: 'AMP',
      paletteCategory: 'Amp Model',
    ),
    ZoomDeviceCategory(
      groupByte: 0x06,
      hardwareName: 'DYNAMICS',
      paletteCategory: 'Dynamics',
    ),
    ZoomDeviceCategory(
      groupByte: 0x07,
      hardwareName: 'SFX',
      paletteCategory: 'Special / SFX',
    ),
    ZoomDeviceCategory(
      groupByte: 0x1D,
      hardwareName: 'DRIVE',
      paletteCategory: 'Drive / Distortion',
    ),
  ];

  static const List<ZoomDeviceCategory> _zoomFourBaseCategories = [
    ZoomDeviceCategory(
      groupByte: 0x01,
      hardwareName: 'DYNAMICS',
      paletteCategory: 'Dynamics',
    ),
    ZoomDeviceCategory(
      groupByte: 0x02,
      hardwareName: 'FILTER',
      paletteCategory: 'Filter',
    ),
    ZoomDeviceCategory(
      groupByte: 0x03,
      hardwareName: 'DRIVE',
      paletteCategory: 'Overdrive / Distortion',
    ),
    ZoomDeviceCategory(
      groupByte: 0x04,
      hardwareName: 'AMP',
      paletteCategory: 'Amp',
    ),
    ZoomDeviceCategory(
      groupByte: 0x05,
      hardwareName: 'CABINET',
      paletteCategory: 'Cabinet',
    ),
    ZoomDeviceCategory(
      groupByte: 0x06,
      hardwareName: 'MODULATION',
      paletteCategory: 'Modulation',
    ),
    ZoomDeviceCategory(
      groupByte: 0x07,
      hardwareName: 'SFX',
      paletteCategory: 'SFX',
    ),
    ZoomDeviceCategory(
      groupByte: 0x08,
      hardwareName: 'DELAY',
      paletteCategory: 'Delay',
    ),
    ZoomDeviceCategory(
      groupByte: 0x09,
      hardwareName: 'REVERB',
      paletteCategory: 'Reverb',
    ),
  ];

  static const List<ZoomDeviceCategory> _zoomFourExpressionCategories = [
    ..._zoomFourBaseCategories,
    ZoomDeviceCategory(
      groupByte: 0x0B,
      hardwareName: 'PEDAL',
      paletteCategory: 'Pedal',
    ),
  ];

  /// Returns the ordered table of native hardware categories for [family].
  static List<ZoomDeviceCategory> categoriesForFamily(DeviceFamily family) {
    switch (family) {
      case DeviceFamily.zoomMs60bPlus:
        return _ms60bPlusCategories;
      case DeviceFamily.zoomMs50gPlus:
        return _ms50gPlusCategories;
      case DeviceFamily.zoomMs70cdrPlus:
        return _ms70cdrPlusCategories;
      case DeviceFamily.zoomMs200dPlus:
        return _ms200dPlusCategories;
      case DeviceFamily.zoomB1xFour:
      case DeviceFamily.zoomG1xFour:
        return _zoomFourExpressionCategories;
      case DeviceFamily.zoomB1Four:
      case DeviceFamily.zoomG1Four:
        return _zoomFourBaseCategories;
      case DeviceFamily.line6BassPodPro:
      case DeviceFamily.unknown:
        return const [];
    }
  }

  /// Looks up the native [ZoomDeviceCategory] for [groupByte] on [family],
  /// or returns `null` when [groupByte] does not match any stock category on
  /// [family].
  static ZoomDeviceCategory? categoryForGroupByte(
    DeviceFamily family,
    int groupByte,
  ) {
    final target = groupByte & 0xFF;
    for (final cat in categoriesForFamily(family)) {
      if (cat.groupByte == target) {
        return cat;
      }
    }
    return null;
  }

  /// Maps a hardware [groupByte] to its matching Effect Palette category label
  /// on [family], or returns `null` when no stock category matches.
  static String? paletteCategoryForGroupByte(
    DeviceFamily family,
    int groupByte,
  ) {
    return categoryForGroupByte(family, groupByte)?.paletteCategory;
  }

  /// Resolves a parsed `.ZD2` [groupName] (case-insensitive, supporting
  /// standard Zoom category names and cross-model aliases) to the matching
  /// native [ZoomDeviceCategory] on [targetFamily], or `null` if [targetFamily]
  /// has no equivalent category.
  static ZoomDeviceCategory? resolveTargetCategory({
    required String groupName,
    required DeviceFamily targetFamily,
  }) {
    final semantic = _parseSemanticCategory(groupName);
    if (semantic == null) return null;

    final int? targetGroupByte = _groupByteForSemantic(semantic, targetFamily);
    if (targetGroupByte == null) return null;
    return categoryForGroupByte(targetFamily, targetGroupByte);
  }

  /// Evaluates whether [parsed] maps to a different native category group byte
  /// on [targetFamily] without modifying any bytes.
  static Zd2CategoryRemapPlan planRemap(
    ParsedZd2Effect parsed,
    DeviceFamily targetFamily,
  ) {
    final targetCategory = resolveTargetCategory(
      groupName: parsed.groupName,
      targetFamily: targetFamily,
    );
    return Zd2CategoryRemapPlan(
      originalGroupByte: parsed.groupByte,
      originalGroupName: parsed.groupName,
      targetCategory: targetCategory,
      targetFamily: targetFamily,
    );
  }

  /// Produces an in-memory category-remapped copy of [zd2Bytes] when its parsed
  /// `groupName` maps to a different native category group byte on
  /// [targetFamily].
  ///
  /// - Updates **ONLY** byte `0x5F` (`group`) and recalculates the 32-bit LE
  ///   inverted IEEE 802.3 CRC32 header checksum at `0x08`.
  /// - Leaves the 32-bit Effect ID at `0x60..0x64` and all DSP/parameter chunks
  ///   completely untouched.
  /// - Validates the patched buffer with [Zd2Parser.parse] before returning it.
  /// - Returns [zd2Bytes] untouched (`wasRemapped == false`) if [targetFamily]
  ///   has no matching category for `groupName` or if the group byte already
  ///   matches.
  static Zd2CategoryRemapResult remapCategoryForDevice(
    Uint8List zd2Bytes, {
    required DeviceFamily targetFamily,
    String? sourceFilename,
  }) {
    final parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: sourceFilename);
    final targetCategory = resolveTargetCategory(
      groupName: parsed.groupName,
      targetFamily: targetFamily,
    );

    if (targetCategory == null ||
        (targetCategory.groupByte & 0xFF) == (parsed.groupByte & 0xFF)) {
      return Zd2CategoryRemapResult(
        bytes: zd2Bytes,
        parsedEffect: parsed,
        wasRemapped: false,
        originalGroupByte: parsed.groupByte,
        targetGroupByte: parsed.groupByte,
        originalGroupName: parsed.groupName,
        targetCategory: targetCategory,
      );
    }

    final sectionsEndOffset = findSectionsEndOffset(zd2Bytes);
    final origValidation = Zd2Parser.validateChecksum(
      zd2Bytes,
      sectionsEndOffset: sectionsEndOffset,
    );

    final bool exclude16ByteTrailer;
    if (origValidation.matchedRange == '0x0C..EOF-16') {
      exclude16ByteTrailer = true;
    } else if (origValidation.matchedRange == '0x0C..EOF') {
      exclude16ByteTrailer = false;
    } else {
      final has16ByteTrailer = sectionsEndOffset != null
          ? (zd2Bytes.length - sectionsEndOffset) == 16
          : zd2Bytes.length > (0x0C + 16);
      exclude16ByteTrailer = has16ByteTrailer && zd2Bytes.length > (0x0C + 16);
    }

    final patched = Uint8List.fromList(zd2Bytes);
    patched[groupByteOffset] = targetCategory.groupByte & 0xFF;

    final updatedChecksum = Zd2Parser.calculatePayloadChecksum(
      patched,
      exclude16ByteTrailer: exclude16ByteTrailer,
    );
    ByteData.sublistView(patched).setUint32(
      checksumOffset,
      updatedChecksum,
      Endian.little,
    );

    final validated = Zd2Parser.parse(patched, sourceFilename: sourceFilename);
    if (validated.groupByte != (targetCategory.groupByte & 0xFF)) {
      throw const Zd2ParseException(
        'Category remap validation failed: patched group byte did not match target.',
      );
    }
    if ((validated.intEffectId & 0xFFFFFFFF) !=
        (parsed.intEffectId & 0xFFFFFFFF)) {
      throw const Zd2ParseException(
        'Category remap validation failed: 32-bit Effect ID was unexpectedly altered.',
      );
    }
    if (!validated.checksumValid) {
      throw Zd2ParseException(
        'Category remap validation failed: recalculated header CRC32 is invalid '
        '(${validated.checksumWarning ?? 'checksum mismatch'}).',
      );
    }

    return Zd2CategoryRemapResult(
      bytes: patched,
      parsedEffect: validated,
      wasRemapped: true,
      originalGroupByte: parsed.groupByte,
      targetGroupByte: validated.groupByte,
      originalGroupName: parsed.groupName,
      targetCategory: targetCategory,
    );
  }

  static _SemanticCategory? _parseSemanticCategory(String rawGroupName) {
    final normalized = rawGroupName
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s_\-/]+'), ' ')
        .trim();
    if (normalized.isEmpty) return null;

    switch (normalized) {
      // Dynamics
      case 'DYNAMICS':
      case 'DYNAMIC':
      case 'DYN':
      case 'COMP':
      case 'COMPRESSOR':
      case 'LIMITER':
      case 'NOISE GATE':
      case 'NOISE REDUCTION':
        return _SemanticCategory.dynamics;

      // Filter
      case 'FILTER':
      case 'FLTR':
      case 'FILTER EQ':
      case 'FLT EQ':
      case 'WAH':
      case 'AUTO WAH':
        return _SemanticCategory.filter;

      // EQ
      case 'EQ':
      case 'EQUALIZER':
      case 'GRAPHIC EQ':
      case 'PARAMETRIC EQ':
        return _SemanticCategory.eq;

      // Drive / Overdrive / Distortion / Fuzz / Booster
      case 'BOOSTER':
      case 'BOOST':
      case 'BOOST DRIVE':
        return _SemanticCategory.booster;
      case 'OVERDRIVE':
      case 'OD':
        return _SemanticCategory.overdrive;
      case 'DISTORTION':
      case 'DIST':
        return _SemanticCategory.distortion;
      case 'FUZZ':
        return _SemanticCategory.fuzz;
      case 'DRIVE':
      case 'DRIVE DIST':
      case 'DRIVE DISTORTION':
      case 'OVERDRIVE DISTORTION':
      case 'OD DIST':
      case 'OD DISTORTION':
        return _SemanticCategory.drive;

      // Preamp
      case 'PREAMP':
      case 'PRE AMP':
      case 'BASS PREAMP':
        return _SemanticCategory.preamp;

      // Amp
      case 'AMP':
      case 'AMPS':
      case 'AMP MODEL':
      case 'AMP SIM':
      case 'BASS AMP':
      case 'BASS AMPS':
      case 'GUITAR AMP':
      case 'GUITAR AMPS':
        return _SemanticCategory.amp;

      // Cabinet
      case 'CABINET':
      case 'CABINETS':
      case 'CAB':
      case 'CABS':
        return _SemanticCategory.cabinet;

      // Modulation
      case 'MODULATION':
      case 'MOD':
      case 'CHORUS':
      case 'FLANGER':
      case 'PHASER':
      case 'TREMOLO':
      case 'VIBRATO':
        return _SemanticCategory.modulation;

      // Pitch Shift
      case 'PITCH':
      case 'PITCH SHIFT':
      case 'PITCH SHIF': // 10-char ZDLF header truncation of 'PITCH SHIFT'
      case 'PITCH SHIFTER':
      case 'PITCHSHIFT':
      case 'OCTAVE':
      case 'OCTAVER':
      case 'HARMONIZER':
        return _SemanticCategory.pitch;

      // Synth
      case 'SYNTH':
      case 'SYNTHS':
      case 'BASS SYNTH':
      case 'BASS SYNTHS':
      case 'SYNTHESIZER':
        return _SemanticCategory.synth;

      // SFX
      case 'SFX':
      case 'SPECIAL':
      case 'SPECIAL SFX':
      case 'SPECIAL FX':
      case 'FX':
      case 'BPM':
        return _SemanticCategory.sfx;

      // Delay
      case 'DELAY':
      case 'DELAYS':
      case 'DLY':
      case 'ECHO':
        return _SemanticCategory.delay;

      // Reverb
      case 'REVERB':
      case 'REVERBS':
      case 'REV':
      case 'RVB':
        return _SemanticCategory.reverb;

      // Pedal
      case 'PEDAL':
      case 'PDL':
      case 'EXPRESSION':
        return _SemanticCategory.pedal;

      default:
        return null;
    }
  }

  static int? _groupByteForSemantic(
    _SemanticCategory semantic,
    DeviceFamily family,
  ) {
    switch (family) {
      case DeviceFamily.zoomMs60bPlus:
        switch (semantic) {
          case _SemanticCategory.dynamics:
            return 0x01;
          case _SemanticCategory.filter:
          case _SemanticCategory.eq:
            return 0x02;
          case _SemanticCategory.booster:
          case _SemanticCategory.overdrive:
          case _SemanticCategory.distortion:
          case _SemanticCategory.fuzz:
          case _SemanticCategory.drive:
            return 0x03;
          case _SemanticCategory.preamp:
            return 0x04;
          case _SemanticCategory.amp:
            return 0x05;
          case _SemanticCategory.modulation:
            return 0x06;
          case _SemanticCategory.pitch:
            return 0x07;
          case _SemanticCategory.synth:
            return 0x08;
          case _SemanticCategory.sfx:
            return 0x09;
          case _SemanticCategory.delay:
            return 0x0A;
          case _SemanticCategory.reverb:
            return 0x0B;
          case _SemanticCategory.cabinet:
          case _SemanticCategory.pedal:
            return null;
        }

      case DeviceFamily.zoomMs50gPlus:
        switch (semantic) {
          case _SemanticCategory.dynamics:
            return 0x01;
          case _SemanticCategory.filter:
          case _SemanticCategory.eq:
            return 0x02;
          case _SemanticCategory.booster:
          case _SemanticCategory.overdrive:
          case _SemanticCategory.distortion:
          case _SemanticCategory.fuzz:
          case _SemanticCategory.drive:
            return 0x03;
          case _SemanticCategory.amp:
            return 0x04;
          case _SemanticCategory.modulation:
            return 0x06;
          case _SemanticCategory.sfx:
            return 0x07;
          case _SemanticCategory.delay:
            return 0x08;
          case _SemanticCategory.reverb:
            return 0x09;
          case _SemanticCategory.preamp:
          case _SemanticCategory.cabinet:
          case _SemanticCategory.pitch:
          case _SemanticCategory.synth:
          case _SemanticCategory.pedal:
            return null;
        }

      case DeviceFamily.zoomMs70cdrPlus:
        switch (semantic) {
          case _SemanticCategory.dynamics:
            return 0x01;
          case _SemanticCategory.filter:
          case _SemanticCategory.eq:
            return 0x02;
          case _SemanticCategory.modulation:
            return 0x06;
          case _SemanticCategory.sfx:
            return 0x07;
          case _SemanticCategory.delay:
            return 0x08;
          case _SemanticCategory.reverb:
            return 0x09;
          case _SemanticCategory.booster:
          case _SemanticCategory.overdrive:
          case _SemanticCategory.distortion:
          case _SemanticCategory.fuzz:
          case _SemanticCategory.drive:
          case _SemanticCategory.preamp:
          case _SemanticCategory.amp:
          case _SemanticCategory.cabinet:
          case _SemanticCategory.pitch:
          case _SemanticCategory.synth:
          case _SemanticCategory.pedal:
            return null;
        }

      case DeviceFamily.zoomMs200dPlus:
        switch (semantic) {
          case _SemanticCategory.booster:
            return 0x01;
          case _SemanticCategory.overdrive:
          case _SemanticCategory.drive:
            return 0x02;
          case _SemanticCategory.distortion:
            return 0x03;
          case _SemanticCategory.fuzz:
            return 0x04;
          case _SemanticCategory.amp:
            return 0x05;
          case _SemanticCategory.dynamics:
          case _SemanticCategory.filter:
          case _SemanticCategory.eq:
            return 0x06;
          case _SemanticCategory.sfx:
            return 0x07;
          case _SemanticCategory.preamp:
          case _SemanticCategory.cabinet:
          case _SemanticCategory.modulation:
          case _SemanticCategory.pitch:
          case _SemanticCategory.synth:
          case _SemanticCategory.delay:
          case _SemanticCategory.reverb:
          case _SemanticCategory.pedal:
            return null;
        }

      case DeviceFamily.zoomB1xFour:
      case DeviceFamily.zoomB1Four:
      case DeviceFamily.zoomG1xFour:
      case DeviceFamily.zoomG1Four:
        switch (semantic) {
          case _SemanticCategory.dynamics:
            return 0x01;
          case _SemanticCategory.filter:
          case _SemanticCategory.eq:
            return 0x02;
          case _SemanticCategory.booster:
          case _SemanticCategory.overdrive:
          case _SemanticCategory.distortion:
          case _SemanticCategory.fuzz:
          case _SemanticCategory.drive:
            return 0x03;
          case _SemanticCategory.amp:
            return 0x04;
          case _SemanticCategory.cabinet:
            return 0x05;
          case _SemanticCategory.modulation:
            return 0x06;
          case _SemanticCategory.sfx:
            return 0x07;
          case _SemanticCategory.delay:
            return 0x08;
          case _SemanticCategory.reverb:
            return 0x09;
          case _SemanticCategory.pedal:
            return family.hasExpressionPedal ? 0x0B : null;
          case _SemanticCategory.preamp:
          case _SemanticCategory.pitch:
          case _SemanticCategory.synth:
            return null;
        }

      case DeviceFamily.line6BassPodPro:
      case DeviceFamily.unknown:
        return null;
    }
  }

  /// Finds the byte offset immediately following the final valid tagged section
  /// in a `.ZD2` (`ZDLF`) binary, or `null` if the header is invalid/truncated.
  static int? findSectionsEndOffset(Uint8List bytes) {
    if (bytes.length < Zd2Parser.minHeaderBytes) return null;
    final bd = ByteData.sublistView(bytes);
    final headerLength = bd.getUint32(0x04, Endian.little);
    final int sectionsStart;
    if (headerLength == 0 || headerLength == Zd2Parser.defaultHeaderLength) {
      sectionsStart = Zd2Parser.minHeaderBytes;
    } else if (headerLength > Zd2Parser.defaultHeaderLength &&
        8 + headerLength <= bytes.length) {
      sectionsStart = 8 + headerLength;
    } else {
      return null;
    }

    int cursor = sectionsStart;
    while (cursor + 8 <= bytes.length) {
      bool validTag = true;
      for (int i = 0; i < 4; i++) {
        final b = bytes[cursor + i];
        final isUpper = b >= 0x41 && b <= 0x5A;
        final isLower = b >= 0x61 && b <= 0x7A;
        final isDigit = b >= 0x30 && b <= 0x39;
        final isSymbol = b == 0x5F || b == 0x20 || b == 0x2D;
        if (!isUpper && !isLower && !isDigit && !isSymbol) {
          validTag = false;
          break;
        }
      }
      if (!validTag) break;
      final payloadLen = bd.getUint32(cursor + 4, Endian.little);
      final payloadStart = cursor + 8;
      if (payloadLen > bytes.length - payloadStart) break;
      cursor = payloadStart + payloadLen;
    }
    return cursor;
  }
}

