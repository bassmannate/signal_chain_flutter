import 'dart:convert';

import '../../models/device_family.dart';

/// Structured error categories surfaced by [HglArchiveClient] and
/// [HglCatalogParser].
enum HglArchiveErrorKind {
  /// DNS failure, socket error, TLS error, or connection/request timeout.
  networkUnreachable,

  /// Remote server returned an unexpected non-200 HTTP status code.
  httpError,

  /// Fetched `HGL_AllZDL.lst` catalog could not be parsed (e.g., malformed JSON).
  invalidCatalog,

  /// Downloaded `.ZIP` archive is corrupt, truncated, or missing expected files.
  corruptZip,

  /// Extracted `.ZD2` binary failed `Zd2Parser` validation.
  invalidZd2,

  /// Failed to persist validated effect files into local custom-effects storage.
  storageError,
}

/// Typed exception thrown by [HglArchiveClient], `HglHttpTransport`, and
/// [HglCatalogParser].
class HglArchiveException implements Exception {
  final HglArchiveErrorKind kind;
  final String message;
  final Uri? uri;
  final int? statusCode;
  final Object? cause;

  const HglArchiveException({
    required this.kind,
    required this.message,
    this.uri,
    this.statusCode,
    this.cause,
  });

  @override
  String toString() {
    final statusPart = statusCode != null ? ' (HTTP $statusCode)' : '';
    final uriPart = uri != null ? ' [$uri]' : '';
    return 'HglArchiveException.${kind.name}$statusPart: $message$uriPart';
  }
}

/// Supported Zoom Handy Guitar Lab public archive endpoint target.
class HglArchiveTarget {
  /// Default Zoom public Handy Guitar Lab archive base URL.
  static const String defaultBaseUrl =
      'https://www.zoom.co.jp/archive/GUITAR_LAB/';

  /// Default parsed [Uri] for [defaultBaseUrl].
  static final Uri defaultBaseUri = Uri.parse(defaultBaseUrl);

  /// Catalog index filename inside each model directory.
  static const String catalogIndexFileName = 'HGL_AllZDL.lst';

  /// Subdirectory hosting zipped `.ZD2` DSP effect archives (`<STEM>.ZIP`).
  static const String zd2ArchiveSubdir = 'ZDLF';

  /// Subdirectory hosting zipped `.ZIC` icon archives (`<STEM>.zip` / `<STEM>.ZIP`).
  static const String zicArchiveSubdir = 'EffectIcon/ZIC';

  /// Stable identifier for this target (e.g., `'ms60b_plus'`).
  final String id;

  /// Human-readable pedal model name (e.g., `'MS-60B+'`).
  final String displayName;

  /// Remote model directory name under [defaultBaseUrl]
  /// (e.g., `'HGL_for_MS60B_Plus'`).
  final String directoryName;

  /// Matching [DeviceFamily] when represented in Signal Chain's device enum,
  /// or `null` for sibling MS+ models without a dedicated editor family entry.
  final DeviceFamily? deviceFamily;

  const HglArchiveTarget({
    required this.id,
    required this.displayName,
    required this.directoryName,
    this.deviceFamily,
  });

  static const HglArchiveTarget ms60bPlus = HglArchiveTarget(
    id: 'ms60b_plus',
    displayName: 'MS-60B+',
    directoryName: 'HGL_for_MS60B_Plus',
    deviceFamily: DeviceFamily.zoomMs60bPlus,
  );

  static const HglArchiveTarget ms50gPlus = HglArchiveTarget(
    id: 'ms50g_plus',
    displayName: 'MS-50G+',
    directoryName: 'HGL_for_MS50G_Plus',
    deviceFamily: DeviceFamily.zoomMs50gPlus,
  );

  static const HglArchiveTarget ms70cdrPlus = HglArchiveTarget(
    id: 'ms70cdr_plus',
    displayName: 'MS-70CDR+',
    directoryName: 'HGL_for_MS70CDR_Plus',
    deviceFamily: DeviceFamily.zoomMs70cdrPlus,
  );

  static const HglArchiveTarget ms200dPlus = HglArchiveTarget(
    id: 'ms200d_plus',
    displayName: 'MS-200D+',
    directoryName: 'HGL_for_MS200D_Plus',
    deviceFamily: DeviceFamily.zoomMs200dPlus,
  );

  static const HglArchiveTarget ms80irPlus = HglArchiveTarget(
    id: 'ms80ir_plus',
    displayName: 'MS-80IR+',
    directoryName: 'HGL_for_MS80IR_Plus',
  );

  /// All built-in preset Zoom Handy Guitar Lab archive targets.
  static const List<HglArchiveTarget> presets = [
    ms60bPlus,
    ms50gPlus,
    ms70cdrPlus,
    ms200dPlus,
    ms80irPlus,
  ];

  /// Ensures [baseUri] ends with a trailing `/` so relative path resolution
  /// preserves the final directory segment (e.g., `/archive/GUITAR_LAB/`).
  static Uri normalizeBaseUri(Uri baseUri) {
    if (baseUri.path.endsWith('/')) {
      return baseUri;
    }
    return baseUri.replace(path: '${baseUri.path}/');
  }

  /// Looks up a preset target matching [family], or returns `null` if none matches.
  static HglArchiveTarget? fromDeviceFamily(DeviceFamily family) {
    for (final target in presets) {
      if (target.deviceFamily == family) {
        return target;
      }
    }
    return null;
  }

  /// Looks up a preset target by [displayName], [directoryName], or [id]
  /// (case-insensitive).
  static HglArchiveTarget? fromName(String name) {
    final normalized = name.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    for (final target in presets) {
      if (target.displayName.toLowerCase() == normalized ||
          target.directoryName.toLowerCase() == normalized ||
          target.id.toLowerCase() == normalized) {
        return target;
      }
    }
    return null;
  }

  /// Returns `<base>/<MODEL_DIR>/HGL_AllZDL.lst`.
  Uri catalogIndexUri({Uri? baseUri}) {
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$catalogIndexFileName');
  }

  /// Returns `<base>/<MODEL_DIR>/ZDLF/<STEM>.ZIP`.
  Uri zd2ZipUri(String stem, {Uri? baseUri}) {
    final cleanStem = _validatePathSegmentStem(stem);
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$zd2ArchiveSubdir/$cleanStem.ZIP');
  }

  /// Returns `<base>/<MODEL_DIR>/ZDLF/<STEM>.zip`.
  Uri zd2ZipLowerUri(String stem, {Uri? baseUri}) {
    final cleanStem = _validatePathSegmentStem(stem);
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$zd2ArchiveSubdir/$cleanStem.zip');
  }

  /// Returns `<base>/<MODEL_DIR>/ZDLF/<fileName>` preserving the archive
  /// filename casing (e.g., `COMP.zip` or `COMP.ZIP`).
  Uri zd2ZipUriForFileName(String fileName, {Uri? baseUri}) {
    final cleanName = _validatePathSegmentStem(fileName);
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$zd2ArchiveSubdir/$cleanName');
  }

  /// Returns `<base>/<MODEL_DIR>/EffectIcon/ZIC/<STEM>.zip` (primary probe).
  Uri zicZipLowerUri(String stem, {Uri? baseUri}) {
    final cleanStem = _validatePathSegmentStem(stem);
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$zicArchiveSubdir/$cleanStem.zip');
  }

  /// Returns `<base>/<MODEL_DIR>/EffectIcon/ZIC/<STEM>.ZIP` (404 fallback probe).
  Uri zicZipUpperUri(String stem, {Uri? baseUri}) {
    final cleanStem = _validatePathSegmentStem(stem);
    final root = normalizeBaseUri(baseUri ?? defaultBaseUri);
    return root.resolve('$directoryName/$zicArchiveSubdir/$cleanStem.ZIP');
  }

  static String _validatePathSegmentStem(String stem) {
    final trimmed = stem.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('..')) {
      throw ArgumentError.value(stem, 'stem', 'Invalid effect archive stem.');
    }
    return trimmed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HglArchiveTarget &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          displayName == other.displayName &&
          directoryName == other.directoryName &&
          deviceFamily == other.deviceFamily;

  @override
  int get hashCode => Object.hash(id, displayName, directoryName, deviceFamily);

  @override
  String toString() => 'HglArchiveTarget($displayName -> $directoryName)';
}

/// Structured entry parsed from a Zoom Handy Guitar Lab `HGL_AllZDL.lst` index.
class HglCatalogEntry {
  /// Base effect stem without extension (e.g., `'SHMR_PLT'`).
  final String stem;

  /// Archive filename (e.g., `'SHMR_PLT.ZIP'`).
  final String zipFileName;

  /// Optional 32-bit DSP effect ID parsed from `HGL_AllZDL.lst`
  /// (e.g., `0x01000100`).
  final int? effectId;

  /// Optional category metadata parsed from delimited columns.
  final String? category;

  /// Optional version string parsed from delimited columns.
  final String? version;

  /// Optional human-readable display name parsed from catalog or `.ZD2` metadata.
  final String? displayName;

  /// Optional human-readable effect description parsed from `.ZD2` metadata.
  final String? description;

  /// Optional full archive download URL parsed from JSON catalog entries.
  final Uri? sourceUrl;

  /// Any additional unknown trailing columns preserved without failing parsing.
  final List<String> extraColumns;

  const HglCatalogEntry({
    required this.stem,
    required this.zipFileName,
    this.effectId,
    this.category,
    this.version,
    this.displayName,
    this.description,
    this.sourceUrl,
    this.extraColumns = const [],
  });

  /// Uppercase stem used for case-insensitive cache matching.
  String get normalizedStem => stem.toUpperCase();

  /// Formatted uppercase 32-bit hex effect ID (`'0xXXXXXXXX'`), or `null` when
  /// [effectId] is absent.
  String? get formattedEffectId => effectId != null && effectId! > 0
      ? '0x${(effectId! & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}'
      : null;

  /// Expected `.ZD2` filename derived from [stem] (e.g., `'SHMR_PLT.ZD2'`).
  String get zd2FileName => '$stem.ZD2';

  /// Expected companion `.ZIC` filename derived from [stem] (e.g., `'SHMR_PLT.ZIC'`).
  String get zicFileName => '$stem.ZIC';

  /// True when a non-empty resolved [displayName] distinct from [stem] is present.
  bool get hasDisplayName {
    final trimmed = displayName?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    return trimmed.toUpperCase() != normalizedStem;
  }

  /// True when a non-empty [description] is present.
  bool get hasDescription =>
      description != null && description!.trim().isNotEmpty;

  /// Display label falling back to [stem] when [displayName] is absent.
  String get label => hasDisplayName ? displayName!.trim() : stem;

  HglCatalogEntry copyWith({
    String? stem,
    String? zipFileName,
    int? effectId,
    String? category,
    String? version,
    String? displayName,
    String? description,
    Uri? sourceUrl,
    List<String>? extraColumns,
  }) {
    return HglCatalogEntry(
      stem: stem ?? this.stem,
      zipFileName: zipFileName ?? this.zipFileName,
      effectId: effectId ?? this.effectId,
      category: category ?? this.category,
      version: version ?? this.version,
      displayName: displayName ?? this.displayName,
      description: description ?? this.description,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      extraColumns: extraColumns ?? this.extraColumns,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! HglCatalogEntry || runtimeType != other.runtimeType) {
      return false;
    }
    if (stem != other.stem ||
        zipFileName != other.zipFileName ||
        effectId != other.effectId ||
        category != other.category ||
        version != other.version ||
        displayName != other.displayName ||
        description != other.description ||
        sourceUrl != other.sourceUrl ||
        extraColumns.length != other.extraColumns.length) {
      return false;
    }
    for (int i = 0; i < extraColumns.length; i++) {
      if (extraColumns[i] != other.extraColumns[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    stem,
    zipFileName,
    effectId,
    category,
    version,
    displayName,
    description,
    sourceUrl,
    Object.hashAll(extraColumns),
  );

  @override
  String toString() =>
      'HglCatalogEntry(stem: $stem, zipFileName: $zipFileName, '
      'effectId: ${formattedEffectId ?? effectId}, '
      'category: $category, version: $version, displayName: $displayName, '
      'description: $description, sourceUrl: $sourceUrl)';
}

/// Fetched and parsed catalog index for a specific [HglArchiveTarget].
class HglCatalog {
  final HglArchiveTarget target;
  final List<HglCatalogEntry> entries;
  final Uri? sourceUri;
  final DateTime? fetchedAt;

  HglCatalog({
    required this.target,
    required List<HglCatalogEntry> entries,
    this.sourceUri,
    this.fetchedAt,
  }) : entries = List<HglCatalogEntry>.unmodifiable(entries);

  /// Finds the first entry matching [stem] (case-insensitive), or `null`.
  HglCatalogEntry? findByStem(String stem) {
    final upper = stem.trim().toUpperCase();
    if (upper.isEmpty) return null;
    for (final entry in entries) {
      if (entry.normalizedStem == upper) {
        return entry;
      }
    }
    return null;
  }
}

/// Resilient pure-Dart parser for Zoom Handy Guitar Lab `HGL_AllZDL.lst` files.
class HglCatalogParser {
  HglCatalogParser._();

  static final RegExp _versionPattern = RegExp(
    r'^v?\d+(?:\.\d+)+[a-z]?$|^v\d+[a-z]?$',
    caseSensitive: false,
  );

  static final RegExp _safeStemPattern = RegExp(r'^[A-Za-z0-9_.\-]+$');

  static const Set<String> _fileHeaderNames = {
    'file',
    'filename',
    'file_name',
    'zip',
    'zipfile',
    'zipfilename',
    'zip_file',
    'zip_filename',
    'stem',
    'zdl',
    'zd2',
  };

  static const Set<String> _categoryHeaderNames = {
    'category',
    'group',
    'groupname',
    'group_name',
    'type',
  };

  static const Set<String> _versionHeaderNames = {
    'version',
    'ver',
    'rev',
  };

  static const Set<String> _displayNameHeaderNames = {
    'name',
    'displayname',
    'display_name',
    'title',
    'effectname',
    'effect_name',
    'effect',
  };

  static const Set<String> _effectIdHeaderNames = {
    'effectid',
    'effect_id',
    'fxid',
    'fx_id',
    'zdlid',
    'zdl_id',
    'dspid',
    'dsp_id',
    'id',
  };

  static const List<String> _jsonEffectIdKeyPriority = [
    'effectid',
    'effect_id',
    'fxid',
    'fx_id',
    'zdlid',
    'zdl_id',
    'dspid',
    'dsp_id',
    'id',
  ];

  static const List<String> _jsonFileKeyPriority = [
    'filename',
    'file_name',
    'zipfilename',
    'zip_filename',
    'zip',
    'file',
    'url',
  ];

  static const List<String> _jsonDisplayNameKeyPriority = [
    'displayname',
    'display_name',
    'name',
    'title',
    'effectname',
    'effect_name',
  ];

  static const List<String> _jsonVersionKeyPriority = [
    'version',
    'ver',
    'rev',
  ];

  static const List<String> _jsonCategoryKeyPriority = [
    'category',
    'group',
    'groupname',
    'group_name',
    'type',
  ];

  static const List<String> _jsonDescriptionKeyPriority = [
    'description',
    'explanation',
    'desc',
    'info',
  ];

  /// Parses the content of an `HGL_AllZDL.lst` index into deduplicated
  /// [HglCatalogEntry] records.
  ///
  /// Strips leading UTF-8 BOM (`\uFEFF`), trailing NUL bytes (`\u0000`), and
  /// outer whitespace before inspecting the payload.
  ///
  /// When the payload starts with `{` or `[` (including after optional leading
  /// `//` or `/* */` comments), normalizes relaxed JSON via a quote-aware
  /// preprocessor (stripping comments and trailing commas outside strings, and
  /// escaping raw `\t`/`\r`/`\n` inside strings) before calling `jsonDecode`.
  /// If `jsonDecode` still throws a [FormatException], attempts a secondary
  /// `{ ... }` object-block scanner fallback and throws an [HglArchiveException]
  /// with [HglArchiveErrorKind.invalidCatalog] (including offset and snippet
  /// diagnostics) only if zero entries can be extracted.
  ///
  /// For non-JSON inputs, falls back to the resilient plain-text / CSV / TSV
  /// line parser tolerating UTF-8 BOMs, CRLF/CR/LF line endings, blank lines,
  /// `#` and `//` comments, optional header rows, and unknown trailing columns.
  static List<HglCatalogEntry> parseLines(String content, {Uri? sourceUri}) {
    if (content.isEmpty) return const [];

    final cleanedContent = _stripBomAndTrailingNulls(content);
    final trimmed = cleanedContent.trim();
    if (trimmed.isEmpty) return const [];

    if (_startsWithJsonPayload(trimmed)) {
      return _parseJsonDocument(trimmed, sourceUri: sourceUri);
    }

    final rawLines = cleanedContent.split(RegExp(r'\r\n|\n|\r'));
    final entries = <HglCatalogEntry>[];
    final seenUpperStems = <String>{};

    _HeaderMapping? headerMapping;
    bool sawDataLine = false;

    for (final rawLine in rawLines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }

      final columns = _splitColumns(line);
      if (columns.isEmpty) continue;

      if (!sawDataLine && headerMapping == null) {
        final maybeHeader = _tryParseHeaderRow(columns);
        if (maybeHeader != null) {
          headerMapping = maybeHeader;
          continue;
        }
      }

      final parsed = _parseRow(columns, headerMapping: headerMapping);
      if (parsed == null) continue;

      sawDataLine = true;
      final upperStem = parsed.normalizedStem;
      if (seenUpperStems.add(upperStem)) {
        entries.add(parsed);
      }
    }

    return List<HglCatalogEntry>.unmodifiable(entries);
  }

  /// Strips leading UTF-8 BOM (`\uFEFF`) and trailing NUL bytes (`\u0000`)
  /// interleaved with trailing outer whitespace.
  static String _stripBomAndTrailingNulls(String content) {
    int start = 0;
    while (start < content.length) {
      final code = content.codeUnitAt(start);
      if (code == 0xFEFF || code == 0x00) {
        start++;
      } else {
        break;
      }
    }

    int end = content.length;
    while (end > start) {
      final code = content.codeUnitAt(end - 1);
      if (code == 0x00 || _isWhitespaceCodeUnit(code)) {
        end--;
      } else {
        break;
      }
    }

    if (start == 0 && end == content.length) {
      return content;
    }
    return content.substring(start, end);
  }

  /// Returns true when [trimmed] begins with `{` or `[` directly, or after
  /// leading `//` / `/* ... */` comments and whitespace.
  static bool _startsWithJsonPayload(String trimmed) {
    int i = 0;
    final len = trimmed.length;
    while (i < len) {
      final ch = trimmed.codeUnitAt(i);
      if (_isWhitespaceCodeUnit(ch)) {
        i++;
        continue;
      }
      if (ch == 0x7B || ch == 0x5B) {
        // '{' or '['
        return true;
      }
      if (ch == 0x2F && i + 1 < len) {
        final next = trimmed.codeUnitAt(i + 1);
        if (next == 0x2F) {
          // '//' line comment
          i += 2;
          while (i < len &&
              trimmed.codeUnitAt(i) != 0x0A &&
              trimmed.codeUnitAt(i) != 0x0D) {
            i++;
          }
          continue;
        }
        if (next == 0x2A) {
          // '/*' block comment
          i += 2;
          while (i + 1 < len &&
              !(trimmed.codeUnitAt(i) == 0x2A &&
                  trimmed.codeUnitAt(i + 1) == 0x2F)) {
            i++;
          }
          i = i + 1 < len ? i + 2 : len;
          continue;
        }
      }
      return false;
    }
    return false;
  }

  /// Quote-aware preprocessor normalizing relaxed JSON syntax into strict JSON
  /// suitable for `dart:convert`'s `jsonDecode`:
  /// - Preserves `"..."` string literals untouched (respecting `\"` / `\\`).
  /// - Escapes raw unescaped `\t`, `\r`, and `\n` control characters inside
  ///   double-quoted string values.
  /// - Strips `//...` single-line comments and `/*...*/` block comments
  ///   outside string literals.
  /// - Removes trailing commas immediately preceding `}` or `]` outside string
  ///   literals.
  static String sanitizeLenientJson(String input) {
    // Pass 1: strip comments outside strings & escape raw \t/\r/\n inside strings.
    final pass1 = StringBuffer();
    final len = input.length;
    bool inString = false;
    bool escaped = false;

    for (int i = 0; i < len; i++) {
      final code = input.codeUnitAt(i);

      if (inString) {
        if (escaped) {
          pass1.writeCharCode(code);
          escaped = false;
        } else if (code == 0x5C) {
          // '\'
          pass1.writeCharCode(code);
          escaped = true;
        } else if (code == 0x22) {
          // '"'
          pass1.writeCharCode(code);
          inString = false;
        } else if (code == 0x0A) {
          pass1.write(r'\n');
        } else if (code == 0x0D) {
          pass1.write(r'\r');
        } else if (code == 0x09) {
          pass1.write(r'\t');
        } else {
          pass1.writeCharCode(code);
        }
        continue;
      }

      if (code == 0x22) {
        // '"'
        pass1.writeCharCode(code);
        inString = true;
        escaped = false;
      } else if (code == 0x2F && i + 1 < len) {
        final next = input.codeUnitAt(i + 1);
        if (next == 0x2F) {
          // Single-line // comment: skip up to newline (preserve newline).
          i += 2;
          while (i < len) {
            final c = input.codeUnitAt(i);
            if (c == 0x0A || c == 0x0D) {
              i--; // Let outer loop emit the newline.
              break;
            }
            i++;
          }
        } else if (next == 0x2A) {
          // Block /* ... */ comment: replace with a single space.
          i += 2;
          bool closed = false;
          while (i + 1 < len) {
            if (input.codeUnitAt(i) == 0x2A &&
                input.codeUnitAt(i + 1) == 0x2F) {
              i++; // Outer loop will advance past '/'.
              closed = true;
              break;
            }
            i++;
          }
          if (!closed) {
            i = len;
          }
          pass1.writeCharCode(0x20);
        } else {
          pass1.writeCharCode(code);
        }
      } else {
        pass1.writeCharCode(code);
      }
    }

    // Pass 2: remove trailing commas preceding '}' or ']' outside strings.
    final stripped = pass1.toString();
    final pass2 = StringBuffer();
    final strippedLen = stripped.length;
    inString = false;
    escaped = false;

    for (int i = 0; i < strippedLen; i++) {
      final code = stripped.codeUnitAt(i);

      if (inString) {
        pass2.writeCharCode(code);
        if (escaped) {
          escaped = false;
        } else if (code == 0x5C) {
          escaped = true;
        } else if (code == 0x22) {
          inString = false;
        }
        continue;
      }

      if (code == 0x22) {
        pass2.writeCharCode(code);
        inString = true;
        escaped = false;
      } else if (code == 0x2C) {
        // ',' — omit if next non-whitespace token is '}' or ']'.
        int j = i + 1;
        while (j < strippedLen &&
            _isWhitespaceCodeUnit(stripped.codeUnitAt(j))) {
          j++;
        }
        if (j < strippedLen &&
            (stripped.codeUnitAt(j) == 0x7D ||
                stripped.codeUnitAt(j) == 0x5D)) {
          continue;
        }
        pass2.writeCharCode(code);
      } else {
        pass2.writeCharCode(code);
      }
    }

    return pass2.toString().trim();
  }

  static List<HglCatalogEntry> _parseJsonDocument(
    String trimmedJson, {
    Uri? sourceUri,
  }) {
    final sanitizedJson = sanitizeLenientJson(trimmedJson);
    if (sanitizedJson.isEmpty) return const [];

    try {
      final decoded = jsonDecode(sanitizedJson);
      final entries = <HglCatalogEntry>[];
      final seenUpperStems = <String>{};
      _collectJsonEntries(decoded, entries, seenUpperStems);
      return List<HglCatalogEntry>.unmodifiable(entries);
    } on FormatException catch (e) {
      final fallbackEntries = _extractFallbackJsonObjectEntries(sanitizedJson);
      if (fallbackEntries.isNotEmpty) {
        return List<HglCatalogEntry>.unmodifiable(fallbackEntries);
      }
      throw HglArchiveException(
        kind: HglArchiveErrorKind.invalidCatalog,
        message: _formatJsonParseErrorMessage(e, sanitizedJson),
        uri: sourceUri,
        cause: e,
      );
    } catch (e) {
      throw HglArchiveException(
        kind: HglArchiveErrorKind.invalidCatalog,
        message: 'Failed to parse JSON HGL_AllZDL.lst catalog: $e',
        uri: sourceUri,
        cause: e,
      );
    }
  }

  static String _formatJsonParseErrorMessage(
    FormatException error,
    String sanitizedJson,
  ) {
    final offset = error.offset;
    final snippet = _buildSanitizedErrorSnippet(sanitizedJson, offset: offset);
    final locationPart = offset != null
        ? ' (offset $offset${snippet != null ? ' near "$snippet"' : ''})'
        : (snippet != null ? ' (near "$snippet")' : '');
    return 'Failed to parse JSON HGL_AllZDL.lst catalog: '
        '${error.message}$locationPart';
  }

  static String? _buildSanitizedErrorSnippet(
    String source, {
    int? offset,
  }) {
    if (source.isEmpty) return null;
    final center = (offset ?? 0).clamp(0, source.length);
    const radius = 24;
    final start = center > radius ? center - radius : 0;
    final end = (center + radius) < source.length
        ? center + radius
        : source.length;
    final rawSlice = source.substring(start, end);

    final buf = StringBuffer();
    if (start > 0) buf.write('...');
    for (int i = 0; i < rawSlice.length; i++) {
      final code = rawSlice.codeUnitAt(i);
      if (code == 0x0A) {
        buf.write(r'\n');
      } else if (code == 0x0D) {
        buf.write(r'\r');
      } else if (code == 0x09) {
        buf.write(r'\t');
      } else if (code < 0x20 || code == 0x7F) {
        buf.write('\\x${code.toRadixString(16).padLeft(2, '0')}');
      } else {
        buf.writeCharCode(code);
      }
    }
    if (end < source.length) buf.write('...');
    return buf.toString();
  }

  /// Secondary `{ ... }` object-block scanner used when `jsonDecode` still
  /// throws a [FormatException] after lenient preprocessing.
  ///
  /// Only inspects complete closed `{ ... }` blocks so truncated or wholly
  /// corrupt payloads yield zero entries and fail with [HglArchiveErrorKind.invalidCatalog].
  static List<HglCatalogEntry> _extractFallbackJsonObjectEntries(
    String sanitizedJson,
  ) {
    final spans = <({int start, int end})>[];
    final openStack = <int>[];
    bool inString = false;
    bool escaped = false;

    for (int i = 0; i < sanitizedJson.length; i++) {
      final code = sanitizedJson.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (code == 0x5C) {
          escaped = true;
        } else if (code == 0x22) {
          inString = false;
        }
        continue;
      }

      if (code == 0x22) {
        inString = true;
        escaped = false;
      } else if (code == 0x7B) {
        // '{'
        openStack.add(i);
      } else if (code == 0x7D && openStack.isNotEmpty) {
        // '}'
        final start = openStack.removeLast();
        spans.add((start: start, end: i + 1));
      }
    }

    if (spans.isEmpty) return const [];
    spans.sort((a, b) => a.start.compareTo(b.start));

    final entries = <HglCatalogEntry>[];
    final seenUpperStems = <String>{};

    for (final span in spans) {
      final block = sanitizedJson.substring(span.start, span.end);
      Map<dynamic, dynamic>? candidateMap;
      try {
        final decoded = jsonDecode(block);
        if (decoded is Map) {
          candidateMap = decoded;
        }
      } catch (_) {
        candidateMap = _extractDirectObjectProperties(block);
      }

      if (candidateMap == null || candidateMap.isEmpty) continue;
      final entry = _tryExtractJsonObjectEntry(candidateMap);
      if (entry != null && seenUpperStems.add(entry.normalizedStem)) {
        entries.add(entry);
      }
    }

    return entries;
  }

  /// Extracts direct string and numeric `key: value` pairs at top level of a
  /// single `{ ... }` block, skipping any nested `{ ... }` or `[ ... ]` values.
  static Map<String, dynamic> _extractDirectObjectProperties(String block) {
    final props = <String, dynamic>{};
    if (block.length < 2) return props;

    int i = 1;
    final end = block.length - 1;
    int depth = 0;

    while (i < end) {
      final code = block.codeUnitAt(i);

      if (depth > 0) {
        if (code == 0x22) {
          final parsed = _readQuotedStringLiteral(block, i, end);
          if (parsed == null) break;
          i = parsed.nextIndex;
        } else if (code == 0x7B || code == 0x5B) {
          depth++;
          i++;
        } else if (code == 0x7D || code == 0x5D) {
          depth--;
          i++;
        } else {
          i++;
        }
        continue;
      }

      if (_isWhitespaceCodeUnit(code) || code == 0x2C) {
        i++;
        continue;
      }
      if (code == 0x7B || code == 0x5B) {
        depth++;
        i++;
        continue;
      }
      if (code == 0x7D || code == 0x5D) {
        i++;
        continue;
      }

      String? key;
      int nextIdx;
      if (code == 0x22) {
        final parsedKey = _readQuotedStringLiteral(block, i, end);
        if (parsedKey == null) break;
        key = parsedKey.value;
        nextIdx = parsedKey.nextIndex;
      } else if (_isIdentifierStartCodeUnit(code)) {
        int j = i + 1;
        while (j < end && _isIdentifierPartCodeUnit(block.codeUnitAt(j))) {
          j++;
        }
        key = block.substring(i, j);
        nextIdx = j;
      } else {
        i++;
        continue;
      }

      while (nextIdx < end &&
          _isWhitespaceCodeUnit(block.codeUnitAt(nextIdx))) {
        nextIdx++;
      }
      if (nextIdx >= end || block.codeUnitAt(nextIdx) != 0x3A) {
        // Not followed by ':'
        i = nextIdx;
        continue;
      }

      // Advance past ':' and whitespace to value.
      nextIdx++;
      while (nextIdx < end &&
          _isWhitespaceCodeUnit(block.codeUnitAt(nextIdx))) {
        nextIdx++;
      }
      if (nextIdx >= end) break;

      final valCode = block.codeUnitAt(nextIdx);
      if (valCode == 0x22) {
        final parsedVal = _readQuotedStringLiteral(block, nextIdx, end);
        if (parsedVal == null) break;
        props.putIfAbsent(key, () => parsedVal.value);
        i = parsedVal.nextIndex;
      } else if (valCode == 0x7B || valCode == 0x5B) {
        depth = 1;
        i = nextIdx + 1;
      } else {
        int j = nextIdx;
        while (j < end) {
          final c = block.codeUnitAt(j);
          if (c == 0x2C ||
              c == 0x7D ||
              c == 0x5D ||
              c == 0x7B ||
              c == 0x5B ||
              c == 0x22 ||
              _isWhitespaceCodeUnit(c)) {
            break;
          }
          j++;
        }
        final token = block.substring(nextIdx, j).trim();
        final number = num.tryParse(token);
        if (number != null) {
          props.putIfAbsent(key, () => number);
        }
        i = j > nextIdx ? j : nextIdx + 1;
      }
    }

    return props;
  }

  static ({String value, int nextIndex})? _readQuotedStringLiteral(
    String source,
    int startQuote,
    int limit,
  ) {
    bool escaped = false;
    for (int i = startQuote + 1; i < limit; i++) {
      final code = source.codeUnitAt(i);
      if (escaped) {
        escaped = false;
      } else if (code == 0x5C) {
        escaped = true;
      } else if (code == 0x22) {
        final literal = source.substring(startQuote, i + 1);
        try {
          final decoded = jsonDecode(literal);
          if (decoded is String) {
            return (value: decoded, nextIndex: i + 1);
          }
        } catch (_) {
          // Fall back to basic unescaping if literal contains an invalid escape.
        }
        final inner = source.substring(startQuote + 1, i);
        return (value: _unescapeBasicString(inner), nextIndex: i + 1);
      }
    }
    return null;
  }

  static String _unescapeBasicString(String raw) {
    final buf = StringBuffer();
    for (int i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch == r'\' && i + 1 < raw.length) {
        final next = raw[++i];
        switch (next) {
          case '"':
            buf.write('"');
          case r'\':
            buf.write(r'\');
          case '/':
            buf.write('/');
          case 'n':
            buf.write('\n');
          case 'r':
            buf.write('\r');
          case 't':
            buf.write('\t');
          default:
            buf.write(next);
        }
      } else {
        buf.write(ch);
      }
    }
    return buf.toString();
  }

  static bool _isWhitespaceCodeUnit(int code) =>
      code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;

  static bool _isIdentifierStartCodeUnit(int code) =>
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x5F ||
      code == 0x24;

  static bool _isIdentifierPartCodeUnit(int code) =>
      _isIdentifierStartCodeUnit(code) || (code >= 0x30 && code <= 0x39);

  /// Parses a 32-bit unsigned Zoom DSP effect ID from an `int`, `double`, or
  /// hex/decimal `String` (e.g., `0x1000100`, `"0x01000100"`, `"1000100"`,
  /// `"01000100"`, `16777472`).
  ///
  /// When [requireHexOrHighRange] is `true` (used for generic `"id"` keys),
  /// ignores small sequential row integers (`< 0x01000000`) unless explicitly
  /// prefixed with `0x`.
  static int? parseEffectId(
    dynamic raw, {
    bool requireHexOrHighRange = false,
  }) {
    if (raw == null) return null;
    if (raw is int) {
      if (raw <= 0 || raw > 0xFFFFFFFF) return null;
      if (requireHexOrHighRange && raw < 0x01000000) return null;
      return raw;
    }
    if (raw is double) {
      if (!raw.isFinite || raw != raw.truncateToDouble()) return null;
      final asInt = raw.toInt();
      if (asInt <= 0 || asInt > 0xFFFFFFFF) return null;
      if (requireHexOrHighRange && asInt < 0x01000000) return null;
      return asInt;
    }
    if (raw is! String) return null;

    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('0x') || trimmed.startsWith('0X')) {
      final hexPart = trimmed.substring(2).trim();
      if (hexPart.isEmpty ||
          hexPart.length > 8 ||
          !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hexPart)) {
        return null;
      }
      final parsed = int.tryParse(hexPart, radix: 16);
      if (parsed == null || parsed <= 0 || parsed > 0xFFFFFFFF) return null;
      return parsed;
    }

    if (RegExp(r'^[0-9a-fA-F]{7,8}$').hasMatch(trimmed)) {
      final hasHexLetters = RegExp(r'[a-fA-F]').hasMatch(trimmed);
      final startsWithZero = trimmed.startsWith('0');
      int? parsed;
      if (hasHexLetters || startsWithZero) {
        parsed = int.tryParse(trimmed, radix: 16);
      } else {
        final asDec = int.tryParse(trimmed, radix: 10);
        if (asDec != null && asDec < 0x01000000) {
          // 7- or 8-digit string below 0x01000000 (e.g. "1000100") is hex.
          parsed = int.tryParse(trimmed, radix: 16);
        } else {
          parsed = asDec;
        }
      }
      if (parsed == null || parsed <= 0 || parsed > 0xFFFFFFFF) return null;
      if (requireHexOrHighRange && parsed < 0x01000000) return null;
      return parsed;
    }

    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      final parsed = int.tryParse(trimmed, radix: 10);
      if (parsed == null || parsed <= 0 || parsed > 0xFFFFFFFF) return null;
      if (requireHexOrHighRange && parsed < 0x01000000) return null;
      return parsed;
    }

    return null;
  }

  static void _collectJsonEntries(
    dynamic node,
    List<HglCatalogEntry> entries,
    Set<String> seenUpperStems, {
    int? parentEffectId,
  }) {
    if (node is Map) {
      final entry = _tryExtractJsonObjectEntry(
        node,
        fallbackEffectId: parentEffectId,
      );
      if (entry != null && seenUpperStems.add(entry.normalizedStem)) {
        entries.add(entry);
      }
      for (final mapEntry in node.entries) {
        final value = mapEntry.value;
        if (value is Map || value is List) {
          final keyEffectId = mapEntry.key is String
              ? parseEffectId(mapEntry.key, requireHexOrHighRange: true)
              : null;
          _collectJsonEntries(
            value,
            entries,
            seenUpperStems,
            parentEffectId: keyEffectId,
          );
        }
      }
      return;
    }

    if (node is List) {
      for (final item in node) {
        if (item is Map || item is List) {
          _collectJsonEntries(item, entries, seenUpperStems);
        } else if (item is String) {
          final fileInfo = _extractStemAndZipName(
            item,
            requireArchiveExtension: true,
          );
          if (fileInfo != null &&
              seenUpperStems.add(fileInfo.stem.toUpperCase())) {
            entries.add(
              HglCatalogEntry(
                stem: fileInfo.stem,
                zipFileName: fileInfo.zipFileName,
                sourceUrl: _tryParseArchiveSourceUrl(item),
              ),
            );
          }
        }
      }
    }
  }

  static HglCatalogEntry? _tryExtractJsonObjectEntry(
    Map<dynamic, dynamic> map, {
    int? fallbackEffectId,
  }) {
    final lowerKeyValues = <String, dynamic>{};
    for (final entry in map.entries) {
      final key = entry.key;
      if (key is String) {
        lowerKeyValues.putIfAbsent(key.trim().toLowerCase(), () => entry.value);
      }
    }
    if (lowerKeyValues.isEmpty) return null;

    ({String stem, String zipFileName})? fileInfo;
    String? matchedRawFileToken;
    for (final key in _jsonFileKeyPriority) {
      final raw = lowerKeyValues[key];
      if (raw is! String) continue;
      final candidate = _extractStemAndZipName(
        raw,
        requireArchiveExtension: true,
      );
      if (candidate != null) {
        fileInfo = candidate;
        matchedRawFileToken = raw;
        break;
      }
    }
    if (fileInfo == null) return null;

    int? effectId;
    for (final key in _jsonEffectIdKeyPriority) {
      if (!lowerKeyValues.containsKey(key)) continue;
      final candidate = parseEffectId(
        lowerKeyValues[key],
        requireHexOrHighRange: key == 'id',
      );
      if (candidate != null) {
        effectId = candidate;
        break;
      }
    }
    effectId ??= fallbackEffectId;

    Uri? sourceUrl;
    final rawUrl = lowerKeyValues['url'];
    if (rawUrl is String) {
      sourceUrl = _tryParseArchiveSourceUrl(rawUrl);
    }
    if (sourceUrl == null && matchedRawFileToken != null) {
      sourceUrl = _tryParseArchiveSourceUrl(matchedRawFileToken);
    }

    final rawDisplayName = _readJsonScalarString(
      lowerKeyValues,
      _jsonDisplayNameKeyPriority,
    );
    final displayName =
        (rawDisplayName != null &&
            rawDisplayName.trim().toUpperCase() != fileInfo.stem.toUpperCase())
        ? rawDisplayName
        : null;
    final version = _readJsonScalarString(
      lowerKeyValues,
      _jsonVersionKeyPriority,
    );
    final category = _readJsonScalarString(
      lowerKeyValues,
      _jsonCategoryKeyPriority,
    );
    final description = _readJsonScalarString(
      lowerKeyValues,
      _jsonDescriptionKeyPriority,
    );

    return HglCatalogEntry(
      stem: fileInfo.stem,
      zipFileName: fileInfo.zipFileName,
      effectId: effectId,
      category: category,
      version: version,
      displayName: displayName,
      description: description,
      sourceUrl: sourceUrl,
    );
  }

  static Uri? _tryParseArchiveSourceUrl(String raw) {
    var cleaned = raw.trim();
    if (cleaned.length >= 2 &&
        ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
            (cleaned.startsWith("'") && cleaned.endsWith("'")))) {
      cleaned = cleaned.substring(1, cleaned.length - 1).trim();
    }
    if (!cleaned.contains('://')) return null;

    final withoutQueryOrFragment = cleaned.split('?').first.split('#').first;
    final rawSegments = withoutQueryOrFragment.replaceAll('\\', '/').split('/');
    if (rawSegments.any(
      (s) => s == '..' || s.toLowerCase().contains('%2e%2e'),
    )) {
      return null;
    }

    final uri = Uri.tryParse(cleaned);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    if (uri.pathSegments.any((s) => s == '..')) return null;
    if (!uri.path.toLowerCase().endsWith('.zip')) return null;
    return uri;
  }

  static String? _readJsonScalarString(
    Map<String, dynamic> lowerKeyValues,
    List<String> keys,
  ) {
    for (final key in keys) {
      final raw = lowerKeyValues[key];
      if (raw is String) {
        final trimmed = raw.trim();
        if (trimmed.isNotEmpty) return trimmed;
      } else if (raw is num) {
        return raw.toString();
      }
    }
    return null;
  }

  static List<String> _splitColumns(String line) {
    // Prefer tab delimiting when tabs are present and no unquoted comma exists
    // before the first tab.
    if (line.contains('\t')) {
      return line.split('\t').map((c) => c.trim()).toList();
    }
    if (!line.contains(',')) {
      return [line.trim()];
    }

    // Minimal RFC-4180 CSV column splitter supporting quoted fields.
    final cols = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;

    for (int i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        cols.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cols.add(buf.toString().trim());
    return cols;
  }

  static _HeaderMapping? _tryParseHeaderRow(List<String> columns) {
    if (columns.length < 2) return null;
    // Never treat a row containing a .zip or .zd2 filename as a header row.
    if (columns.any(_hasArchiveExtension)) return null;

    int? fileIdx;
    int? effectIdIdx;
    int? categoryIdx;
    int? versionIdx;
    int? displayNameIdx;
    int matchedKeywords = 0;

    for (int i = 0; i < columns.length; i++) {
      final key = columns[i].toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '');
      if (fileIdx == null && _fileHeaderNames.contains(key)) {
        fileIdx = i;
        matchedKeywords++;
      } else if (effectIdIdx == null && _effectIdHeaderNames.contains(key)) {
        effectIdIdx = i;
        matchedKeywords++;
      } else if (categoryIdx == null && _categoryHeaderNames.contains(key)) {
        categoryIdx = i;
        matchedKeywords++;
      } else if (versionIdx == null && _versionHeaderNames.contains(key)) {
        versionIdx = i;
        matchedKeywords++;
      } else if (displayNameIdx == null &&
          _displayNameHeaderNames.contains(key)) {
        displayNameIdx = i;
        matchedKeywords++;
      }
    }

    if (fileIdx != null && matchedKeywords >= 2) {
      return _HeaderMapping(
        fileIdx: fileIdx,
        effectIdIdx: effectIdIdx,
        categoryIdx: categoryIdx,
        versionIdx: versionIdx,
        displayNameIdx: displayNameIdx,
      );
    }
    return null;
  }

  static HglCatalogEntry? _parseRow(
    List<String> columns, {
    _HeaderMapping? headerMapping,
  }) {
    if (headerMapping != null) {
      return _parseMappedRow(columns, headerMapping);
    }

    // Locate the filename/stem column: prefer column 0 if it already carries a
    // .zip/.zd2 extension, otherwise scan for a column with .zip/.zd2, falling
    // back to column 0.
    int fileIdx = 0;
    if (!_hasArchiveExtension(columns[0])) {
      for (int i = 1; i < columns.length; i++) {
        if (_hasArchiveExtension(columns[i])) {
          fileIdx = i;
          break;
        }
      }
    }

    final fileInfo = _extractStemAndZipName(columns[fileIdx]);
    if (fileInfo == null) return null;

    int? effectId;
    final remaining = <String>[];
    for (int i = 0; i < columns.length; i++) {
      if (i == fileIdx) continue;
      final col = columns[i].trim();
      if (effectId == null &&
          (col.startsWith('0x') || col.startsWith('0X'))) {
        final parsedId = parseEffectId(col);
        if (parsedId != null) {
          effectId = parsedId;
          continue;
        }
      }
      remaining.add(columns[i]);
    }

    // Trim trailing empty columns caused by stray trailing commas/tabs.
    while (remaining.isNotEmpty && remaining.last.isEmpty) {
      remaining.removeLast();
    }

    String? category;
    String? version;
    String? displayName;
    List<String> extraColumns = const [];

    if (remaining.length == 1) {
      final v0 = _nonEmptyOrNull(remaining[0]);
      if (v0 != null) {
        if (_looksLikeVersion(v0)) {
          version = v0;
        } else {
          category = v0;
        }
      }
    } else if (remaining.length == 2) {
      final v0 = _nonEmptyOrNull(remaining[0]);
      final v1 = _nonEmptyOrNull(remaining[1]);
      if (v0 != null && _looksLikeVersion(v0) && (v1 == null || !_looksLikeVersion(v1))) {
        version = v0;
        displayName = v1;
      } else if (v1 != null && _looksLikeVersion(v1)) {
        category = v0;
        version = v1;
      } else {
        category = v0;
        displayName = v1;
      }
    } else if (remaining.length >= 3) {
      category = _nonEmptyOrNull(remaining[0]);
      version = _nonEmptyOrNull(remaining[1]);
      displayName = _nonEmptyOrNull(remaining[2]);
      if (remaining.length > 3) {
        extraColumns = List<String>.unmodifiable(
          remaining.sublist(3).where((c) => c.isNotEmpty),
        );
      }
    }

    if (displayName != null &&
        displayName.trim().toUpperCase() == fileInfo.stem.toUpperCase()) {
      displayName = null;
    }

    return HglCatalogEntry(
      stem: fileInfo.stem,
      zipFileName: fileInfo.zipFileName,
      effectId: effectId,
      category: category,
      version: version,
      displayName: displayName,
      extraColumns: extraColumns,
    );
  }

  static HglCatalogEntry? _parseMappedRow(
    List<String> columns,
    _HeaderMapping mapping,
  ) {
    if (mapping.fileIdx >= columns.length) return null;
    final fileInfo = _extractStemAndZipName(columns[mapping.fileIdx]);
    if (fileInfo == null) return null;

    String? readCol(int? idx) {
      if (idx == null || idx >= columns.length) return null;
      return _nonEmptyOrNull(columns[idx]);
    }

    final knownIndices = <int>{
      mapping.fileIdx,
      ?mapping.effectIdIdx,
      ?mapping.categoryIdx,
      ?mapping.versionIdx,
      ?mapping.displayNameIdx,
    };

    final extras = <String>[];
    for (int i = 0; i < columns.length; i++) {
      if (!knownIndices.contains(i) && columns[i].isNotEmpty) {
        extras.add(columns[i]);
      }
    }

    final rawDisplayName = readCol(mapping.displayNameIdx);
    final displayName =
        (rawDisplayName != null &&
            rawDisplayName.trim().toUpperCase() != fileInfo.stem.toUpperCase())
        ? rawDisplayName
        : null;

    return HglCatalogEntry(
      stem: fileInfo.stem,
      zipFileName: fileInfo.zipFileName,
      effectId: parseEffectId(readCol(mapping.effectIdIdx)),
      category: readCol(mapping.categoryIdx),
      version: readCol(mapping.versionIdx),
      displayName: displayName,
      extraColumns: List<String>.unmodifiable(extras),
    );
  }

  static bool _hasArchiveExtension(String value) {
    final lower = value.trim().toLowerCase();
    return lower.endsWith('.zip') || lower.endsWith('.zd2');
  }

  static bool _looksLikeVersion(String value) =>
      _versionPattern.hasMatch(value.trim());

  static String? _nonEmptyOrNull(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static ({String stem, String zipFileName})? _extractStemAndZipName(
    String rawToken, {
    bool requireArchiveExtension = false,
  }) {
    var cleaned = rawToken.trim();
    if (cleaned.isEmpty) return null;

    // Strip wrapping quotes if present.
    if (cleaned.length >= 2 &&
        ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
            (cleaned.startsWith("'") && cleaned.endsWith("'")))) {
      cleaned = cleaned.substring(1, cleaned.length - 1).trim();
    }
    if (cleaned.isEmpty) return null;

    final String baseName;
    if (cleaned.contains('://')) {
      // Full URL (e.g., http://www.zoom.co.jp/archive/GUITAR_LAB/.../COMP.zip).
      final withoutQueryOrFragment = cleaned.split('?').first.split('#').first;
      final rawSegments = withoutQueryOrFragment
          .replaceAll('\\', '/')
          .split('/');
      if (rawSegments.any(
        (s) => s == '..' || s.toLowerCase().contains('%2e%2e'),
      )) {
        return null;
      }
      final uri = Uri.tryParse(cleaned);
      if (uri == null) return null;
      final nonEmptySegments = uri.pathSegments
          .where((s) => s.isNotEmpty)
          .toList();
      if (nonEmptySegments.isEmpty ||
          nonEmptySegments.any((s) => s == '..')) {
        return null;
      }
      baseName = nonEmptySegments.last.trim();
    } else {
      // Relative path or bare filename.
      final normalizedPath = cleaned.replaceAll('\\', '/');
      final segments = normalizedPath.split('/');
      if (segments.any((s) => s == '..')) {
        return null;
      }
      baseName = segments.last.trim();
    }

    if (baseName.isEmpty) return null;

    final lowerBase = baseName.toLowerCase();
    final String stem;
    final String zipFileName;

    if (lowerBase.endsWith('.zip')) {
      stem = baseName.substring(0, baseName.length - 4);
      zipFileName = baseName;
    } else if (lowerBase.endsWith('.zd2')) {
      stem = baseName.substring(0, baseName.length - 4);
      zipFileName = '$stem.ZIP';
    } else {
      if (requireArchiveExtension) {
        return null;
      }
      // Bare stem token (no extension)
      stem = baseName;
      zipFileName = '$stem.ZIP';
    }

    if (stem.isEmpty ||
        stem.contains('..') ||
        !_safeStemPattern.hasMatch(stem)) {
      return null;
    }

    return (stem: stem, zipFileName: zipFileName);
  }
}

class _HeaderMapping {
  final int fileIdx;
  final int? effectIdIdx;
  final int? categoryIdx;
  final int? versionIdx;
  final int? displayNameIdx;

  const _HeaderMapping({
    required this.fileIdx,
    this.effectIdIdx,
    this.categoryIdx,
    this.versionIdx,
    this.displayNameIdx,
  });
}

