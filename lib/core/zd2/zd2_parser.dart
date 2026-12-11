import 'dart:convert';
import 'dart:typed_data';

import '../../models/device_family.dart';
import '../../models/parameter_descriptor.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../../protocols/sysex_codec.dart';

/// Shared hardware safety thresholds for Zoom onboard flash management.
class ZoomFlashSafetyPolicy {
  const ZoomFlashSafetyPolicy._();

  /// Minimum free flash headroom (`100 KiB` = `102,400` bytes) that MUST remain
  /// on a Zoom pedal after installing or replacing an onboard `.ZD2` file.
  static const int minFreeSpaceBytes = 100 * 1024;

  /// Returns true when writing [incomingFileBytes] (optionally reclaiming
  /// [replacedFileBytes]) preserves at least [minFreeSpaceBytes] of free flash.
  static bool hasSufficientFreeSpace({
    required int freeBytes,
    required int incomingFileBytes,
    int replacedFileBytes = 0,
  }) {
    final projectedFree = freeBytes + replacedFileBytes - incomingFileBytes;
    return projectedFree >= minFreeSpaceBytes;
  }
}

/// Structured result of verifying a Zoom `.ZD2` (`ZDLF`) header CRC32 checksum.
///
/// ### Zoom `.ZD2` Header CRC32 Convention
/// In `ZDLF` containers (`0x00..0x04` = `'ZDLF'`, `0x04..0x08` = `headerLength`,
/// `0x08..0x0C` = `checksum` `uint32le`, `0x0C..0x10` = `targetMask`):
/// - Zoom uses inverted IEEE 802.3 CRC32 (`~CRC32(slice)` = `CRC32(slice) ^ 0xFFFFFFFF`),
///   matching Zoom PTCF (`0x45`) and file-chunk (`0x60 0x04`) CRCs.
/// - Per `mungewell/zoom-zt2` (`decode_effect.py`), `.ZD2` files with the standard
///   16-byte binary trailer compute `~CRC32(bytes[0x0C .. length - 16])`
///   (`0x0C..EOF-16`), whereas trailer-less `.ZD2` containers cover `0x0C..EOF`.
/// - Both candidate values are exposed here so hardware captures can be verified
///   transparently without rejecting valid files during read-only inspection.
class Zd2ChecksumValidation {
  /// Checksum read from `.ZD2` header offset `0x08` (`uint32le`).
  final int headerChecksum;

  /// Primary expected checksum selected for this container (`0x0C..EOF-16` when
  /// a 16-byte trailer is present or matched, otherwise `0x0C..EOF`).
  final int computedChecksum;

  /// Inverted IEEE 802.3 CRC32 over `0x0C .. bytes.length - 16` (or `null` if
  /// buffer is shorter than `0x0C + 16`).
  final int? checksumExcluding16ByteTrailer;

  /// Inverted IEEE 802.3 CRC32 over `0x0C .. EOF`.
  final int checksumToEof;

  /// True when [headerChecksum] matches [checksumExcluding16ByteTrailer] or [checksumToEof].
  final bool isValid;

  /// Label describing which payload slice matched (`'0x0C..EOF-16'`, `'0x0C..EOF'`, or `null`).
  final String? matchedRange;

  /// Non-null human-readable diagnostic warning when [isValid] is `false`.
  final String? warningMessage;

  const Zd2ChecksumValidation({
    required this.headerChecksum,
    required this.computedChecksum,
    required this.checksumExcluding16ByteTrailer,
    required this.checksumToEof,
    required this.isValid,
    this.matchedRange,
    this.warningMessage,
  });

  static String formatHex32(int value) =>
      '0x${(value & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}';
}

/// Exception thrown when a binary buffer is not a valid Zoom `.ZD2` (`ZDLF`) file.
class Zd2ParseException implements Exception {
  final String message;

  const Zd2ParseException(this.message);

  @override
  String toString() => 'Zd2ParseException: $message';
}

/// Immutable representation of a parsed Zoom `.ZD2` (`ZDLF`) binary effect file.
class ParsedZd2Effect {
  /// Normalized uppercase 32-bit hex DSP ID (`'0xXXXXXXXX'`).
  final String effectId;

  /// Raw 32-bit unsigned integer DSP ID.
  final int intEffectId;

  /// Effect display name extracted from the 11-byte ZDLF header C-string (`0x64..0x6F`).
  final String name;

  /// Optional longer/full display name extracted from a `NAME` chunk when present.
  final String? fullName;

  /// True when a human-readable effect name was extracted from the `.ZD2`
  /// header (`0x64`) or `NAME` chunk (false when missing, a `CMN <n>`
  /// placeholder, or an internal 8-character code identical to the uppercase
  /// filename stem such as `'COESC5G1'` for `COESC5G1.ZD2`).
  final bool hasResolvedName;

  /// Raw hardware group name extracted from `0x6F..0x7A`.
  final String groupName;

  /// Raw hardware group byte from `0x5F`.
  final int groupByte;

  /// Optional 4-character ASCII version string from `0x59..0x5D`.
  final String? version;

  /// Optional English description decoded strictly from the `TXE1` chunk.
  final String? description;

  /// Optional original filename (e.g., `'MY_NAM.ZD2'`).
  final String? sourceFilename;

  /// Header checksum (`u32le` at `0x08`).
  final int checksum;

  /// Expected inverted IEEE 802.3 CRC32 computed over the `.ZD2` payload.
  final int computedChecksum;

  /// True when [checksum] matches the computed inverted IEEE 802.3 CRC32 payload checksum.
  final bool checksumValid;

  /// Non-fatal diagnostic warning when [checksumValid] is `false`, or `null` when valid.
  final String? checksumWarning;

  /// Hardware target bitmask (`u32le` at `0x0C`).
  final int targetMask;

  /// Inferred hardware generation hint (`zoomMsPlus`, `zoomFour`, or `null` if agnostic).
  final DeviceGeneration? generation;

  /// Estimated integer DSP load percentage (`0..100`, or `0` if absent/invalid).
  final int dspLoad;

  /// Raw float32 DSP value from `INFO` offset `16` when present.
  final double? rawDspLoad;

  /// Extracted knob parameter descriptors from `PRME` JSON, aligned to EDTB slots.
  final List<ParameterDescriptor> parameters;

  const ParsedZd2Effect({
    required this.effectId,
    required this.intEffectId,
    required this.name,
    this.fullName,
    this.hasResolvedName = true,
    required this.groupName,
    required this.groupByte,
    required this.checksum,
    required this.targetMask,
    this.computedChecksum = 0,
    this.checksumValid = true,
    this.checksumWarning,
    this.version,
    this.description,
    this.sourceFilename,
    this.generation,
    this.dspLoad = 0,
    this.rawDspLoad,
    this.parameters = const [],
  });

  /// True when a non-empty, non-placeholder, non-stem-identical `NAME` chunk
  /// title is present.
  bool get hasDistinctFullName {
    final trimmedFull = fullName?.trim();
    return trimmedFull != null &&
        trimmedFull.isNotEmpty &&
        !Zd2Parser.isPlaceholderEffectName(trimmedFull) &&
        !Zd2Parser.isStemIdenticalName(trimmedFull, sourceFilename);
  }

  /// True when the `.ZD2` header `0x64` title equals the uppercase filename
  /// stem (e.g. `"COESC5G1"` for `COESC5G1.ZD2`) and no distinct `NAME` chunk
  /// is present, indicating an internal code fallback rather than a human title.
  bool get isStemFallbackName =>
      !hasDistinctFullName &&
      Zd2Parser.isStemIdenticalName(name, sourceFilename);

  /// Best available human-readable effect display name, preferring a distinct
  /// [fullName] (`NAME` chunk) over the ZDLF header `0x64` title [name], while
  /// rejecting `PRME` placeholder labels like `"CMN 0"`.
  String get displayName {
    if (hasDistinctFullName) {
      return fullName!.trim();
    }
    final trimmedName = name.trim();
    if (trimmedName.isNotEmpty &&
        !Zd2Parser.isPlaceholderEffectName(trimmedName)) {
      return trimmedName;
    }
    return 'Custom ($effectId)';
  }

  /// Returns true when this `.ZD2` effect is compatible with [targetGeneration].
  bool isCompatibleWithGeneration(DeviceGeneration targetGeneration) =>
      Zd2Parser.isCompatibleWithGeneration(this, targetGeneration);

  /// Returns true when this `.ZD2` effect is compatible with [targetFamily].
  bool isCompatibleWithFamily(DeviceFamily targetFamily) =>
      Zd2Parser.isCompatibleWithGeneration(this, targetFamily.generation);

  /// Converts this parsed `.ZD2` into an [EffectDefinition] tagged as [EffectOrigin.custom].
  EffectDefinition toEffectDefinition({
    required DeviceFamily deviceFamily,
  }) {
    final trimmedName = name.trim();
    final resolvedName =
        trimmedName.isNotEmpty &&
            !Zd2Parser.isPlaceholderEffectName(trimmedName)
        ? trimmedName
        : 'Custom ($effectId)';
    return EffectDefinition(
      effectId: effectId,
      name: resolvedName,
      category: 'Custom',
      deviceFamily: deviceFamily,
      parameters: parameters,
      dspLoad: dspLoad > 0 ? dspLoad : null,
      origin: EffectOrigin.custom,
      sourceModelLabel: 'Custom',
      sourceFilename: sourceFilename,
      description: description,
      version: version,
    );
  }
}

/// Pure-Dart binary parser for Zoom `.ZD2` (`ZDLF`) DSP effect files.
class Zd2Parser {
  Zd2Parser._();

  /// Minimum valid `.ZD2` header length in bytes (`0x80` = 128).
  static const int minHeaderBytes = 0x80;

  /// Default ZDLF header length field (`120` = `0x78`), placing section blocks at `8 + 120 = 0x80`.
  static const int defaultHeaderLength = 120;

  /// Verified `.ZD2` Zoom Four / G-series target mask bits
  /// (`mungewell/zoom-zt2/master/zoomzt2.py`):
  /// `0x0001` (G5n/G3n/B3n/G1 Four/B1 Four/A1 Four), `0x0002`, `0x0004`,
  /// `0x0008` (B6/G6/G11).
  static const int _zoomFourTargetMask = 0x0000000F;

  /// Verified `.ZD2` MS+ target mask bits
  /// (`mungewell/zoom-zt2/master/zoomzt2.py` and ZEM `Effects ZD2`):
  /// `0x0080` (`0x80000000` BE, plus `0x0090` / `0x90000000` BE for
  /// MS-50G+/MS-70CDR+ and `0x00A0` / `0xA0000000` BE for MS-60B+),
  /// `0x0100` (MS-200D+), `0x0200` (MS-80IR+).
  static const int _zoomMsPlusTargetMask = 0x00000380;

  /// System/non-knob PRME parameter names that must be excluded so knob indices
  /// align directly with EDTB parameter slots (`paramNumber = paramIndex + 2`).
  static const Set<String> _alwaysSkipParamNames = {
    'onoff',
    'on/off',
    'on_off',
    'bypass',
    'page',
    'effect',
    'effectid',
  };

  /// Strict 8.3 uppercase ASCII pedal filename pattern (`^[A-Z0-9_]{1,8}\.ZD2$`).
  static final RegExp _pedalFilenamePattern = RegExp(r'^[A-Z0-9_]{1,8}\.ZD2$');

  /// Placeholder parameter UI labels (e.g., `"CMN 0"` from MS-200D+ `PRME`
  /// chunks) that must never be returned as an effect `fullName` or `displayName`.
  static final RegExp placeholderEffectNamePattern = RegExp(
    r'^CMN\s*\d+$',
    caseSensitive: false,
  );

  /// Returns `true` when [value] matches a Zoom parameter placeholder label
  /// such as `"CMN 0"` (`^CMN\s*\d+$`, case-insensitive).
  static bool isPlaceholderEffectName(String? value) {
    if (value == null) return false;
    return placeholderEffectNamePattern.hasMatch(value.trim());
  }

  /// Extracts the uppercase base stem from [filename] (stripping directory
  /// prefixes and final extension, e.g. `'ZDLF/COESC5G1.ZD2'` -> `'COESC5G1'`).
  static String extractStem(String? filename) {
    if (filename == null) return '';
    final normalized = filename.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) return '';
    final slashIdx = normalized.lastIndexOf('/');
    final base = slashIdx == -1
        ? normalized
        : normalized.substring(slashIdx + 1);
    final dotIdx = base.lastIndexOf('.');
    final stem = dotIdx <= 0 ? base : base.substring(0, dotIdx);
    return stem.trim().toUpperCase();
  }

  /// Returns `true` when [value] equals the uppercase filename stem of
  /// [sourceFilenameOrStem] (e.g., `"COESC5G1"` for `COESC5G1.ZD2`),
  /// indicating an internal 8-character code fallback rather than a human title.
  static bool isStemIdenticalName(
    String? value,
    String? sourceFilenameOrStem,
  ) {
    if (value == null || sourceFilenameOrStem == null) return false;
    final trimmedValue = value.trim().toUpperCase();
    if (trimmedValue.isEmpty) return false;
    final stem = extractStem(sourceFilenameOrStem);
    if (stem.isEmpty) return false;
    return trimmedValue == stem;
  }

  /// Validates that [filename] conforms to Zoom's onboard 8.3 uppercase ASCII
  /// `.ZD2` naming rule (`^[A-Z0-9_]{1,8}\.ZD2$`).
  static bool isValidPedalFilename(String filename) {
    return _pedalFilenamePattern.hasMatch(filename);
  }

  /// Derives the companion `.ZIC` pedal filename from [zd2Filename], preserving
  /// the `.ZD2`'s exact base stem (e.g., `'SHMR_PLT.ZD2'` -> `'SHMR_PLT.ZIC'`).
  static String deriveCompanionZicFilename(String zd2Filename) {
    final normalized = zd2Filename.replaceAll('\\', '/').trim();
    final slashIdx = normalized.lastIndexOf('/');
    final base =
        slashIdx == -1 ? normalized : normalized.substring(slashIdx + 1);
    final dotIdx = base.lastIndexOf('.');
    final stem = dotIdx <= 0 ? base : base.substring(0, dotIdx);
    if (stem.isEmpty) return '';
    return '$stem.ZIC';
  }

  /// Returns true when [effect] can be installed/used on [targetGeneration].
  ///
  /// Only Zoom `0x6E` hardware generations (`zoomMsPlus` and `zoomFour`) support
  /// `.ZD2` effects. Effects with an unknown, unsupported, or conflicting
  /// `targetMask` (`effect.generation == null`) are rejected.
  static bool isCompatibleWithGeneration(
    ParsedZd2Effect effect,
    DeviceGeneration targetGeneration,
  ) {
    if (targetGeneration != DeviceGeneration.zoomMsPlus &&
        targetGeneration != DeviceGeneration.zoomFour) {
      return false;
    }
    return effect.generation == targetGeneration;
  }

  /// Returns `null` if [effect] is compatible with [targetGeneration], or a
  /// descriptive human-readable incompatibility reason otherwise.
  static String? validateGenerationCompatibility(
    ParsedZd2Effect effect,
    DeviceGeneration targetGeneration,
  ) {
    if (isCompatibleWithGeneration(effect, targetGeneration)) {
      return null;
    }
    if (targetGeneration != DeviceGeneration.zoomMsPlus &&
        targetGeneration != DeviceGeneration.zoomFour) {
      return 'Target hardware generation (${targetGeneration.displayName}) does not support Zoom .ZD2 effects.';
    }
    if (effect.generation == null) {
      final hexMask =
          '0x${effect.targetMask.toRadixString(16).toUpperCase().padLeft(8, '0')}';
      return 'Effect "${effect.name}" (${effect.effectId}) has an unknown or '
          'unsupported target mask ($hexMask) and is incompatible with '
          '${targetGeneration.displayName}.';
    }
    return 'Effect "${effect.name}" (${effect.effectId}) targets '
        '${effect.generation!.displayName} and is incompatible with '
        '${targetGeneration.displayName}.';
  }

  /// Computes Zoom's inverted IEEE 802.3 CRC32 (`~CRC32`) over [bytes] from
  /// offset `0x0C` (immediately after `ZDLF` + `headerLength` + `checksum`).
  ///
  /// When [exclude16ByteTrailer] is `true` (default, matching `mungewell/zoom-zt2`
  /// `decode_effect.py`), excludes the trailing 16-byte footer (`0x0C .. length - 17`).
  /// When `false`, covers `0x0C .. length - 1`.
  static int calculatePayloadChecksum(
    Uint8List bytes, {
    bool exclude16ByteTrailer = true,
  }) {
    const int payloadStart = 0x0C;
    final int payloadEnd = exclude16ByteTrailer
        ? bytes.length - 17
        : bytes.length - 1;
    if (payloadEnd < payloadStart || payloadStart >= bytes.length) {
      return 0;
    }
    return (SysexCodec.calculateCrc32(
              bytes,
              start: payloadStart,
              end: payloadEnd,
            ) ^
            0xFFFFFFFF) >>>
        0;
  }

  /// Validates the `.ZD2` header `checksum` at offset `0x08` against Zoom's
  /// inverted IEEE 802.3 CRC32 payload checksum (`0x0C..EOF-16` and `0x0C..EOF`).
  ///
  /// Throws [Zd2ParseException] if [bytes] is shorter than [minHeaderBytes] or
  /// lacks the `'ZDLF'` magic header.
  static Zd2ChecksumValidation validateChecksum(
    Uint8List bytes, {
    int? sectionsEndOffset,
  }) {
    if (bytes.length < minHeaderBytes) {
      throw Zd2ParseException(
        'File is too small to validate .ZD2 checksum (${bytes.length} bytes).',
      );
    }
    if (bytes[0] != 0x5A ||
        bytes[1] != 0x44 ||
        bytes[2] != 0x4C ||
        bytes[3] != 0x46) {
      throw const Zd2ParseException(
        'Invalid .ZD2 file: missing "ZDLF" magic signature.',
      );
    }

    final headerChecksum =
        ByteData.sublistView(bytes).getUint32(0x08, Endian.little);
    final crcToEof = calculatePayloadChecksum(
      bytes,
      exclude16ByteTrailer: false,
    );
    final int? crcNoTrailer = bytes.length > (0x0C + 16)
        ? calculatePayloadChecksum(bytes, exclude16ByteTrailer: true)
        : null;

    if (crcNoTrailer != null && headerChecksum == crcNoTrailer) {
      return Zd2ChecksumValidation(
        headerChecksum: headerChecksum,
        computedChecksum: crcNoTrailer,
        checksumExcluding16ByteTrailer: crcNoTrailer,
        checksumToEof: crcToEof,
        isValid: true,
        matchedRange: '0x0C..EOF-16',
      );
    }

    if (headerChecksum == crcToEof) {
      return Zd2ChecksumValidation(
        headerChecksum: headerChecksum,
        computedChecksum: crcToEof,
        checksumExcluding16ByteTrailer: crcNoTrailer,
        checksumToEof: crcToEof,
        isValid: true,
        matchedRange: '0x0C..EOF',
      );
    }

    final has16ByteTrailer = sectionsEndOffset != null
        ? (bytes.length - sectionsEndOffset) == 16
        : crcNoTrailer != null;
    final preferredComputed =
        (has16ByteTrailer && crcNoTrailer != null) ? crcNoTrailer : crcToEof;

    final candidatesDesc = crcNoTrailer != null
        ? '${Zd2ChecksumValidation.formatHex32(crcNoTrailer)} (0x0C..EOF-16) / '
            '${Zd2ChecksumValidation.formatHex32(crcToEof)} (0x0C..EOF)'
        : '${Zd2ChecksumValidation.formatHex32(crcToEof)} (0x0C..EOF)';

    return Zd2ChecksumValidation(
      headerChecksum: headerChecksum,
      computedChecksum: preferredComputed,
      checksumExcluding16ByteTrailer: crcNoTrailer,
      checksumToEof: crcToEof,
      isValid: false,
      warningMessage:
          'Header checksum ${Zd2ChecksumValidation.formatHex32(headerChecksum)} '
          'did not match inverted CRC32 $candidatesDesc.',
    );
  }

  /// Parses raw `.ZD2` bytes into a [ParsedZd2Effect].
  ///
  /// Throws [Zd2ParseException] if the buffer is truncated, missing the `'ZDLF'`
  /// magic signature, or has a corrupt header length.
  static ParsedZd2Effect parse(
    Uint8List bytes, {
    String? sourceFilename,
  }) {
    if (bytes.length < minHeaderBytes) {
      throw Zd2ParseException(
        'File is too small to be a valid Zoom .ZD2 effect '
        '(${bytes.length} bytes; minimum $minHeaderBytes bytes required).',
      );
    }

    // Validate 'ZDLF' ASCII magic at 0x00..0x04
    if (bytes[0] != 0x5A ||
        bytes[1] != 0x44 ||
        bytes[2] != 0x4C ||
        bytes[3] != 0x46) {
      throw const Zd2ParseException(
        'Invalid .ZD2 file: missing "ZDLF" magic signature.',
      );
    }

    final bd = ByteData.sublistView(bytes);
    final headerLength = bd.getUint32(0x04, Endian.little);
    final checksum = bd.getUint32(0x08, Endian.little);
    final targetMask = bd.getUint32(0x0C, Endian.little);

    final int sectionsStart;
    if (headerLength == 0 || headerLength == defaultHeaderLength) {
      sectionsStart = minHeaderBytes;
    } else if (headerLength > defaultHeaderLength &&
        8 + headerLength <= bytes.length) {
      sectionsStart = 8 + headerLength;
    } else {
      throw Zd2ParseException(
        'Corrupt .ZD2 header length ($headerLength bytes) for ${bytes.length}-byte file.',
      );
    }

    final versionRaw = _readNulTerminatedAscii(bytes, 0x59, 4);
    final version = versionRaw.isEmpty ? null : versionRaw;
    final groupByte = bytes[0x5F];
    final intEffectId = bd.getUint32(0x60, Endian.little);
    final effectId =
        '0x${intEffectId.toRadixString(16).toUpperCase().padLeft(8, '0')}';
    final rawHeaderName = _readNulTerminatedAscii(bytes, 0x64, 11);
    final headerName = isPlaceholderEffectName(rawHeaderName)
        ? ''
        : rawHeaderName;
    final groupName = _readNulTerminatedAscii(bytes, 0x6F, 11);

    int dspLoad = 0;
    double? rawDspLoad;
    String? txe1Description;
    String? chunkName;
    List<ParameterDescriptor> parameters = const [];

    // Walk tagged sections starting at sectionsStart until < 8 bytes remain.
    int cursor = sectionsStart;
    while (cursor + 8 <= bytes.length) {
      final tagBytes = bytes.sublist(cursor, cursor + 4);
      if (!_isValidSectionTag(tagBytes)) {
        // Reached binary trailer (e.g., 16-byte footer/CRC) or non-tag padding.
        break;
      }

      final payloadLen = bd.getUint32(cursor + 4, Endian.little);
      final payloadStart = cursor + 8;
      if (payloadLen > bytes.length - payloadStart) {
        // Stop cleanly on truncated block or trailer bytes.
        break;
      }

      final tag = ascii.decode(tagBytes);
      final payload = Uint8List.sublistView(
        bytes,
        payloadStart,
        payloadStart + payloadLen,
      );
      cursor = payloadStart + payloadLen;

      switch (tag) {
        case 'NAME':
          final decodedName = _readNulTerminatedUtf8(payload);
          if (decodedName.isNotEmpty &&
              !isPlaceholderEffectName(decodedName) &&
              !isStemIdenticalName(decodedName, sourceFilename)) {
            chunkName = decodedName;
          }
          break;

        case 'INFO':
          if (payload.length >= 20) {
            final infoData = ByteData.sublistView(payload);
            final rawFloat = infoData.getFloat32(16, Endian.little);
            if (rawFloat.isFinite && rawFloat > 0) {
              rawDspLoad = rawFloat;
              dspLoad = (rawFloat / 2.7).round().clamp(1, 100);
            }
          }
          break;

        case 'TXE1':
          final decoded = _readNulTerminatedUtf8(payload);
          if (decoded.isNotEmpty) {
            txe1Description = decoded;
          }
          break;

        case 'PRME':
          // PRME is strictly the parameter UI JSON chunk — never extract
          // effect titles or descriptions from PRME/PRMJ.
          final parsedParams = _parsePrmeSection(payload);
          if (parsedParams.isNotEmpty &&
              parsedParams.length > parameters.length) {
            parameters = parsedParams;
          }
          break;
      }
    }

    final headerIsStemFallback =
        headerName.isNotEmpty &&
        isStemIdenticalName(headerName, sourceFilename);
    final resolvedFullName = chunkName;
    final resolvedDescription = txe1Description;
    final hasResolvedName =
        (headerName.isNotEmpty && !headerIsStemFallback) ||
        (resolvedFullName != null && resolvedFullName.isNotEmpty);
    final effectiveShortName = headerName.isNotEmpty
        ? headerName
        : (resolvedFullName ?? 'Custom ($effectId)');

    final generation = inferGenerationFromTargetMask(targetMask);
    final crcValidation = validateChecksum(bytes, sectionsEndOffset: cursor);

    return ParsedZd2Effect(
      effectId: effectId,
      intEffectId: intEffectId,
      name: effectiveShortName,
      fullName: resolvedFullName,
      hasResolvedName: hasResolvedName,
      groupName: groupName,
      groupByte: groupByte,
      checksum: checksum,
      computedChecksum: crcValidation.computedChecksum,
      checksumValid: crcValidation.isValid,
      checksumWarning: crcValidation.warningMessage,
      targetMask: targetMask,
      version: version,
      description: resolvedDescription,
      sourceFilename: sourceFilename,
      generation: generation,
      dspLoad: dspLoad,
      rawDspLoad: rawDspLoad,
      parameters: parameters,
    );
  }

  /// Decodes a NUL-terminated UTF-8 text chunk, stopping strictly at the first
  /// `0x00` byte so trailing build-tool garbage is ignored.
  static String _readNulTerminatedUtf8(Uint8List payload) {
    int end = payload.length;
    for (int i = 0; i < payload.length; i++) {
      if (payload[i] == 0x00) {
        end = i;
        break;
      }
    }
    if (end == 0) return '';
    return utf8
        .decode(Uint8List.sublistView(payload, 0, end), allowMalformed: true)
        .trim();
  }

  static String _readNulTerminatedAscii(
    Uint8List bytes,
    int offset,
    int maxLength,
  ) {
    final chars = <int>[];
    final end = (offset + maxLength).clamp(0, bytes.length);
    for (int i = offset; i < end; i++) {
      final b = bytes[i];
      if (b == 0x00) break; // Ignore any garbage bytes after the first NUL
      if (b >= 0x20 && b <= 0x7E) {
        chars.add(b);
      }
    }
    return String.fromCharCodes(chars).trim();
  }

  static bool _isValidSectionTag(List<int> tagBytes) {
    if (tagBytes.length != 4) return false;
    for (final b in tagBytes) {
      final isUpper = b >= 0x41 && b <= 0x5A; // A-Z
      final isLower = b >= 0x61 && b <= 0x7A; // a-z
      final isDigit = b >= 0x30 && b <= 0x39; // 0-9
      final isSymbol = b == 0x5F || b == 0x20 || b == 0x2D; // _, space, -
      if (!isUpper && !isLower && !isDigit && !isSymbol) {
        return false;
      }
    }
    return true;
  }

  /// Infers the Zoom [DeviceGeneration] from a `.ZD2` header `targetMask`
  /// (`0x00000380` = MS+, `0x0000000F` = Zoom Four), or returns `null` when
  /// unknown, zero, or conflicting.
  static DeviceGeneration? inferGenerationFromTargetMask(int targetMask) {
    final hasMsPlus = (targetMask & _zoomMsPlusTargetMask) != 0;
    final hasFour = (targetMask & _zoomFourTargetMask) != 0;

    if (hasMsPlus && !hasFour) {
      return DeviceGeneration.zoomMsPlus;
    }
    if (hasFour && !hasMsPlus) {
      return DeviceGeneration.zoomFour;
    }
    return null;
  }

  static List<ParameterDescriptor> _parsePrmeSection(Uint8List payload) {
    if (payload.isEmpty) {
      return const [];
    }
    try {
      // Decode UTF-8 and strip NUL bytes / trailing control characters.
      var rawText = utf8.decode(payload, allowMalformed: true);
      final firstNul = rawText.indexOf('\x00');
      if (firstNul != -1) {
        rawText = rawText.substring(0, firstNul);
      }
      rawText = rawText
          .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
          .trim();
      if (rawText.isEmpty) {
        return const [];
      }

      // Trim any trailing non-JSON garbage after the final closing brace/bracket.
      final lastBrace = rawText.lastIndexOf('}');
      final lastBracket = rawText.lastIndexOf(']');
      final lastClose = lastBrace > lastBracket ? lastBrace : lastBracket;
      if (lastClose != -1 && lastClose + 1 < rawText.length) {
        rawText = rawText.substring(0, lastClose + 1);
      }

      final decoded = json.decode(rawText);
      final List<dynamic>? rawParams = _extractParameterList(decoded);
      if (rawParams == null || rawParams.isEmpty) {
        return const [];
      }

      final descriptors = <ParameterDescriptor>[];
      for (final item in rawParams) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);

        final rawName = (_firstPresent(map, const [
                  'name',
                  'Name',
                  'screenName',
                  'ScreenName',
                  'label',
                  'Label',
                ])?.toString() ??
                '')
            .trim();
        final normalizedName = rawName.toLowerCase().replaceAll(' ', '');

        if (rawName.isEmpty || _alwaysSkipParamNames.contains(normalizedName)) {
          continue;
        }

        final rawValues = _extractDisplayValues(map);
        final num? rawMin = _readNum(map, const ['mmin', 'min', 'Min', 'MMin']);
        final num? rawMax = _readNum(map, const ['mmax', 'max', 'Max', 'MMax']);
        final num? rawDefault =
            _readNum(map, const ['default', 'Default', 'def', 'defaultValue']);
        final num? rawStep = _readNum(map, const ['step', 'Step']);
        final int? explicitOffset =
            _readNum(map, const ['displayOffset', 'DisplayOffset'])?.round();
        final String? unit =
            _firstPresent(map, const ['unit', 'Unit'])?.toString().trim();

        final double minVal = rawMin?.toDouble() ?? 0.0;
        double maxVal;
        if (rawMax != null) {
          maxVal = rawMax.toDouble();
        } else if (rawValues != null && rawValues.length > 1) {
          maxVal = (rawValues.length - 1).toDouble();
        } else {
          maxVal = 0.0;
        }

        // Skip dummy/system slots with mmax == 0 and no multi-value display labels
        // (e.g., Zoom PRME placeholder "Pedal" or unused slot entries).
        if (maxVal <= minVal && (rawValues == null || rawValues.length <= 1)) {
          continue;
        }

        int detectedOffset = explicitOffset ?? 0;
        List<String>? discreteLabels;

        if (rawValues != null && rawValues.isNotEmpty) {
          final cleanedVals = rawValues.map(_cleanDisplayValue).toList();
          if (explicitOffset == null) {
            final parsedInts = <int>[];
            bool allInts = true;
            for (final s in cleanedVals) {
              final v = int.tryParse(s);
              if (v == null) {
                allInts = false;
                break;
              }
              parsedInts.add(v);
            }
            if (allInts && parsedInts.isNotEmpty) {
              final firstDiff = parsedInts[0];
              bool linear = true;
              for (int i = 0; i < parsedInts.length; i++) {
                if (parsedInts[i] - i != firstDiff) {
                  linear = false;
                  break;
                }
              }
              if (linear) {
                detectedOffset = firstDiff;
              } else {
                discreteLabels = cleanedVals;
              }
            } else {
              discreteLabels = cleanedVals;
            }
          } else {
            discreteLabels = cleanedVals;
          }

          if (maxVal < cleanedVals.length - 1 && rawMax == null) {
            maxVal = (cleanedVals.length - 1).toDouble();
          }
        }

        final defaultVal =
            (rawDefault?.toDouble() ?? minVal).clamp(minVal, maxVal);
        final stepVal =
            (rawStep != null && rawStep > 0) ? rawStep.toDouble() : 1.0;

        final pIdx = descriptors.length;
        final sanitized = rawName
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
            .replaceAll(RegExp(r'^_+|_+$'), '');
        final paramId = '${sanitized.isEmpty ? 'param' : sanitized}_$pIdx';

        descriptors.add(ParameterDescriptor(
          id: paramId,
          name: rawName,
          min: minVal,
          max: maxVal,
          defaultValue: defaultVal,
          step: stepVal,
          unit: (unit != null && unit.isNotEmpty) ? unit : null,
          displayOffset: detectedOffset,
          labels: discreteLabels,
          valueLabels: discreteLabels,
        ));
      }

      return descriptors;
    } catch (_) {
      // Malformed or non-JSON PRME never aborts .ZD2 import.
      return const [];
    }
  }

  static List<dynamic>? _extractParameterList(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is! Map) return null;

    final map = Map<String, dynamic>.from(decoded);
    for (final key in const [
      'Parameters',
      'parameters',
      'Param',
      'param',
      'Params',
      'params',
    ]) {
      final candidate = map[key];
      if (candidate is List) return candidate;
    }

    // Handle optional outer wrapper object (e.g., {"Effect": {"Parameters": [...]}})
    for (final wrapperKey in const ['Effect', 'effect', 'data', 'Data']) {
      final inner = map[wrapperKey];
      if (inner is Map) {
        final nested = _extractParameterList(inner);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  static dynamic _firstPresent(Map<String, dynamic> map, List<String> keys) {
    for (final k in keys) {
      if (map.containsKey(k) && map[k] != null) return map[k];
    }
    return null;
  }

  static num? _readNum(Map<String, dynamic> map, List<String> keys) {
    final val = _firstPresent(map, keys);
    if (val is num) return val;
    if (val is String) return num.tryParse(val.trim());
    return null;
  }

  static List<String>? _extractDisplayValues(Map<String, dynamic> map) {
    final raw = _firstPresent(map, const [
      'display',
      'Display',
      'labels',
      'Labels',
      'values',
      'Values',
      'valueLabels',
    ]);
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).toList();
    }
    return null;
  }

  static String _cleanDisplayValue(String raw) {
    return raw.replaceAll('\x00', '').trim();
  }
}
