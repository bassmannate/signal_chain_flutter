import 'dart:typed_data';

import 'flst_seq_parser.dart';

/// Base sealed segment within a lossless [FlstSeqDocument].
sealed class FlstDocumentSegment {
  const FlstDocumentSegment();

  /// Total byte length contributed by this segment.
  int get byteLength;

  /// Appends this segment's exact raw bytes into [builder].
  void writeTo(BytesBuilder builder);
}

/// Lossless representation of the 3-record `FLST_SEQ.ZT2` header block
/// (`>>>\0\0...`, device-name body record(s) including bytes `12..25`, `<<<\0...`).
class FlstHeaderBlock extends FlstDocumentSegment {
  /// Exact 26-byte `>>>\0` opener record.
  final Uint8List openerBytes;

  /// Exact 26-byte body records inside the header block (typically 1 record).
  final List<Uint8List> bodyRecords;

  /// Exact 26-byte `<<<\0` closer record, or `null` if unclosed before next `>>>\0`.
  final Uint8List? closerBytes;

  /// Decoded NUL-terminated ASCII hardware model name, if present.
  final String? deviceName;

  FlstHeaderBlock({
    required Uint8List openerBytes,
    required List<Uint8List> bodyRecords,
    Uint8List? closerBytes,
    this.deviceName,
  })  : openerBytes = Uint8List.fromList(openerBytes).asUnmodifiableView(),
        bodyRecords = List<Uint8List>.unmodifiable(
          bodyRecords.map((r) => Uint8List.fromList(r).asUnmodifiableView()),
        ),
        closerBytes = closerBytes == null
            ? null
            : Uint8List.fromList(closerBytes).asUnmodifiableView();

  @override
  int get byteLength =>
      openerBytes.length +
      (bodyRecords.length * FlstSeqParser.recordSize) +
      (closerBytes?.length ?? 0);

  @override
  void writeTo(BytesBuilder builder) {
    builder.add(openerBytes);
    for (final rec in bodyRecords) {
      builder.add(rec);
    }
    if (closerBytes != null) {
      builder.add(closerBytes!);
    }
  }
}

/// Lossless representation of a 26-byte record inside a [FlstGroupBlock].
class FlstGroupRecord {
  /// Exact 26 raw bytes of this record (preserving NUL padding, garbage after NUL,
  /// and trailing bytes `23..25`).
  final Uint8List rawBytes;

  /// Parsed effect metadata when this record represents a non-empty effect entry,
  /// or `null` for raw filler/placeholder records inside a group block.
  final FlstEffectEntry? entry;

  FlstGroupRecord({
    required Uint8List rawBytes,
    this.entry,
  }) : rawBytes = Uint8List.fromList(rawBytes).asUnmodifiableView();
}

/// Lossless representation of a single category group block (`>>>\0` .. `<<<\0`)
/// inside `FLST_SEQ.ZT2`, including empty groups.
class FlstGroupBlock extends FlstDocumentSegment {
  /// Hardware category group byte from `openerBytes[4]`.
  final int groupByte;

  /// Resolved hardware category group name.
  final String groupName;

  /// Exact 26-byte `>>>\0` group opener record.
  final Uint8List openerBytes;

  /// Ordered 26-byte records inside this group block (may be empty).
  final List<FlstGroupRecord> records;

  /// Exact 26-byte `<<<\0` group closer record, or `null` if missing at EOF.
  final Uint8List? closerBytes;

  FlstGroupBlock({
    required this.groupByte,
    required this.groupName,
    required Uint8List openerBytes,
    required List<FlstGroupRecord> records,
    Uint8List? closerBytes,
  })  : openerBytes = Uint8List.fromList(openerBytes).asUnmodifiableView(),
        records = List<FlstGroupRecord>.unmodifiable(records),
        closerBytes = closerBytes == null
            ? null
            : Uint8List.fromList(closerBytes).asUnmodifiableView();

  /// Parsed effect entries inside this group block.
  List<FlstEffectEntry> get entries => List<FlstEffectEntry>.unmodifiable(
        records.where((r) => r.entry != null).map((r) => r.entry!),
      );

  FlstGroupBlock copyWith({
    List<FlstGroupRecord>? records,
  }) {
    return FlstGroupBlock(
      groupByte: groupByte,
      groupName: groupName,
      openerBytes: openerBytes,
      records: records ?? this.records,
      closerBytes: closerBytes,
    );
  }

  @override
  int get byteLength =>
      openerBytes.length +
      (records.length * FlstSeqParser.recordSize) +
      (closerBytes?.length ?? 0);

  @override
  void writeTo(BytesBuilder builder) {
    builder.add(openerBytes);
    for (final rec in records) {
      builder.add(rec.rawBytes);
    }
    if (closerBytes != null) {
      builder.add(closerBytes!);
    }
  }
}

/// Lossless representation of any non-marker 26-byte records that appear
/// outside header/group blocks prior to a subsequent `>>>\0` block.
class FlstInterBlockRawSegment extends FlstDocumentSegment {
  final Uint8List rawBytes;

  FlstInterBlockRawSegment(Uint8List rawBytes)
      : rawBytes = Uint8List.fromList(rawBytes).asUnmodifiableView();

  @override
  int get byteLength => rawBytes.length;

  @override
  void writeTo(BytesBuilder builder) {
    builder.add(rawBytes);
  }
}

/// Lossless, immutable binary AST and serializer for Zoom `FLST_SEQ.ZT2` files.
///
/// ### Byte-for-Byte Round-Trip Guarantee
/// Parsing any valid `FLST_SEQ.ZT2` buffer via [FlstSeqDocument.parse] retains
/// every byte slice verbatim:
/// - [leadingBytes] prior to the first `>>>\0` marker
/// - Header `>>>\0` opener, body record(s) (including bytes `12..25`), and `<<<\0` closer
/// - Every category group block's exact `>>>\0` opener, empty groups, 26-byte
///   effect records (including bytes `23..25`), and `<<<\0` closer
/// - Exact [trailingBytes] (trailing NUL container padding and/or `< 26`-byte EOF remainder)
///
/// Calling [toBytes] on an unmodified [FlstSeqDocument] produces a `Uint8List`
/// 100% byte-for-byte identical to the original input buffer.
///
/// ### Container Padding & Alignment Strategy on Mutation
/// - [withInstalledFlag] flips byte `18` (`0x00`/`0x01`) in-place without changing
///   record count, keeping total file length and trailing bytes 100% unchanged.
/// - When [withUpsertedEntry] inserts a new 26-byte record (`+26` bytes) or
///   [withoutEntry] removes an existing 26-byte record (`-26` bytes):
///   1. **Padded Container Mode** ([usesPureNulContainerPadding] is `true`, e.g.,
///      Zoom Four's fixed `8,502`-byte NUL-padded container):
///      - While active content (`leadingBytes + segments`) fits within
///        [originalContainerSize], trailing NUL (`0x00`) padding is adjusted to
///        `originalContainerSize - activeByteLength` so the total serialized file
///        length stays **exact [originalContainerSize]**.
///      - If inserted records cause active content to exceed [originalContainerSize],
///        trailing NUL padding becomes `0` bytes and the serialized file extends
///        cleanly in exact `26`-byte record increments.
///   2. **Unpadded Stream Mode** (`trailingBytes.isEmpty`):
///      - Trailing bytes remain empty and total serialized size grows or shrinks
///        in exact `26`-byte record increments.
///   3. **Opaque Trailer Mode** (`trailingBytes` contains non-zero bytes):
///      - `trailingBytes` is preserved verbatim after the mutated segments.
class FlstSeqDocument {
  /// Bytes preceding the first `>>>\0` marker (empty on standard files).
  final Uint8List leadingBytes;

  /// Ordered header, group, and inter-block segments.
  final List<FlstDocumentSegment> segments;

  /// Exact trailing bytes following the final segment (NUL padding and/or EOF remainder).
  final Uint8List trailingBytes;

  /// Byte length of the original buffer from which this document was parsed.
  final int originalContainerSize;

  /// True when the original buffer's [trailingBytes] was non-empty and consisted
  /// exclusively of `0x00` container padding bytes.
  final bool usesPureNulContainerPadding;

  FlstSeqDocument._({
    required Uint8List leadingBytes,
    required List<FlstDocumentSegment> segments,
    required Uint8List trailingBytes,
    required this.originalContainerSize,
    required this.usesPureNulContainerPadding,
  })  : leadingBytes = Uint8List.fromList(leadingBytes).asUnmodifiableView(),
        segments = List<FlstDocumentSegment>.unmodifiable(segments),
        trailingBytes = Uint8List.fromList(trailingBytes).asUnmodifiableView();

  /// Parses raw `FLST_SEQ.ZT2` [bytes] into a lossless [FlstSeqDocument].
  ///
  /// Throws [FlstParseException] if [bytes] is shorter than 26 bytes or lacks
  /// any `>>>\0` block marker.
  factory FlstSeqDocument.parse(Uint8List bytes) {
    if (bytes.length < FlstSeqParser.recordSize) {
      throw FlstParseException(
        'Buffer too short to be a valid FLST_SEQ.ZT2 file '
        '(${bytes.length} bytes; minimum ${FlstSeqParser.recordSize} bytes required).',
      );
    }

    final firstMarker = _findFirstOpenMarker(bytes);
    if (firstMarker == -1) {
      throw const FlstParseException(
        'Invalid FLST_SEQ.ZT2 buffer: missing ">>>\\0" header or group marker.',
      );
    }

    final leading = Uint8List.sublistView(bytes, 0, firstMarker);
    final bd = ByteData.sublistView(bytes);
    final segments = <FlstDocumentSegment>[];
    final pendingOutsideBytes = BytesBuilder(copy: false);

    String? headerDeviceName;
    int offset = firstMarker;

    while (offset + FlstSeqParser.recordSize <= bytes.length) {
      if (_isOpenMarker(bytes, offset)) {
        if (pendingOutsideBytes.length > 0) {
          segments.add(FlstInterBlockRawSegment(pendingOutsideBytes.takeBytes()));
        }

        final opener = Uint8List.sublistView(
          bytes,
          offset,
          offset + FlstSeqParser.recordSize,
        );
        final markerGroup = bytes[offset + 4];
        offset += FlstSeqParser.recordSize;

        if (markerGroup == 0x00) {
          // Header block
          final bodyRecords = <Uint8List>[];
          Uint8List? closer;
          while (offset + FlstSeqParser.recordSize <= bytes.length) {
            if (_isOpenMarker(bytes, offset)) {
              break;
            }
            if (_isCloseMarker(bytes, offset)) {
              closer = Uint8List.sublistView(
                bytes,
                offset,
                offset + FlstSeqParser.recordSize,
              );
              offset += FlstSeqParser.recordSize;
              break;
            }
            final bodyRec = Uint8List.sublistView(
              bytes,
              offset,
              offset + FlstSeqParser.recordSize,
            );
            if (headerDeviceName == null || headerDeviceName.isEmpty) {
              final candidate = _readNulTerminatedAscii(bytes, offset, 12);
              if (candidate.isNotEmpty) {
                headerDeviceName = candidate;
              }
            }
            bodyRecords.add(bodyRec);
            offset += FlstSeqParser.recordSize;
          }
          segments.add(FlstHeaderBlock(
            openerBytes: opener,
            bodyRecords: bodyRecords,
            closerBytes: closer,
            deviceName: headerDeviceName,
          ));
        } else {
          // Category group block
          final inlineLabel = _readNulTerminatedAscii(opener, 5, 21);
          final resolvedGroupName = inlineLabel.isNotEmpty
              ? inlineLabel
              : FlstSeqParser.groupNameForByte(
                  markerGroup,
                  deviceName: headerDeviceName,
                );
          final groupRecords = <FlstGroupRecord>[];
          Uint8List? closer;

          while (offset + FlstSeqParser.recordSize <= bytes.length) {
            if (_isOpenMarker(bytes, offset)) {
              break;
            }
            if (_isCloseMarker(bytes, offset)) {
              closer = Uint8List.sublistView(
                bytes,
                offset,
                offset + FlstSeqParser.recordSize,
              );
              offset += FlstSeqParser.recordSize;
              break;
            }

            final rawRec = Uint8List.sublistView(
              bytes,
              offset,
              offset + FlstSeqParser.recordSize,
            );
            final filename = _readNulTerminatedAscii(bytes, offset, 12);
            final version = _readNulTerminatedAscii(bytes, offset + 13, 4);
            final installedFlag = bytes[offset + 18];
            final intEffectId = bd.getUint32(offset + 19, Endian.little);

            FlstEffectEntry? parsedEntry;
            if (filename.isNotEmpty && intEffectId != 0) {
              parsedEntry = FlstEffectEntry(
                filename: filename,
                version: version,
                effectId: FlstSeqParser.formatEffectId(intEffectId),
                intEffectId: intEffectId,
                groupByte: markerGroup,
                groupName: resolvedGroupName,
                installed: installedFlag == 1,
              );
            }
            groupRecords.add(FlstGroupRecord(
              rawBytes: rawRec,
              entry: parsedEntry,
            ));
            offset += FlstSeqParser.recordSize;
          }

          segments.add(FlstGroupBlock(
            groupByte: markerGroup,
            groupName: resolvedGroupName,
            openerBytes: opener,
            records: groupRecords,
            closerBytes: closer,
          ));
        }
        continue;
      }

      // Outside any >>>\0 .. <<<\0 block (typically trailing NUL padding records).
      pendingOutsideBytes.add(
        Uint8List.sublistView(bytes, offset, offset + FlstSeqParser.recordSize),
      );
      offset += FlstSeqParser.recordSize;
    }

    // Append any final < 26-byte EOF remainder to trailingBytes.
    if (offset < bytes.length) {
      pendingOutsideBytes.add(Uint8List.sublistView(bytes, offset, bytes.length));
    }
    final trailing = pendingOutsideBytes.takeBytes();
    final pureNulPadding = trailing.isNotEmpty && trailing.every((b) => b == 0);

    return FlstSeqDocument._(
      leadingBytes: leading,
      segments: segments,
      trailingBytes: trailing,
      originalContainerSize: bytes.length,
      usesPureNulContainerPadding: pureNulPadding,
    );
  }

  /// Hardware model name decoded from the file header block, if present.
  String? get deviceName {
    for (final seg in segments) {
      if (seg is FlstHeaderBlock && seg.deviceName != null) {
        return seg.deviceName;
      }
    }
    return null;
  }

  /// Ordered list of category [FlstGroupBlock]s (including empty groups).
  List<FlstGroupBlock> get groupBlocks => List<FlstGroupBlock>.unmodifiable(
        segments.whereType<FlstGroupBlock>(),
      );

  /// Number of category group blocks in this document.
  int get groupCount => segments.whereType<FlstGroupBlock>().length;

  /// All parsed effect entries (both installed and uninstalled) in file order.
  List<FlstEffectEntry> get allEntries => List<FlstEffectEntry>.unmodifiable([
        for (final seg in segments)
          if (seg is FlstGroupBlock)
            for (final rec in seg.records)
              if (rec.entry != null) rec.entry!,
      ]);

  /// Total number of effect entries in this document.
  int get entryCount => allEntries.length;

  /// Subset of [allEntries] with `installed == true`.
  List<FlstEffectEntry> get installedEntries =>
      List<FlstEffectEntry>.unmodifiable(
        allEntries.where((e) => e.installed),
      );

  /// Normalized uppercase `'0xXXXXXXXX'` effect IDs marked installed.
  Set<String> get installedEffectIds => Set<String>.unmodifiable(
        installedEntries.map((e) => e.effectId),
      );

  /// Converts this document into a [FlstParseResult].
  FlstParseResult toParseResult() {
    return FlstParseResult(
      deviceName: deviceName,
      allEntries: allEntries,
    );
  }

  /// Serializes this document back to binary `FLST_SEQ.ZT2` bytes.
  ///
  /// For an unmodified document, returns bytes 100% identical to the input buffer.
  Uint8List toBytes() {
    final builder = BytesBuilder(copy: false);
    if (leadingBytes.isNotEmpty) {
      builder.add(leadingBytes);
    }
    for (final seg in segments) {
      seg.writeTo(builder);
    }
    if (trailingBytes.isNotEmpty) {
      builder.add(trailingBytes);
    }
    return builder.toBytes();
  }

  /// Returns a new [FlstSeqDocument] with byte `18` (`installed` flag) updated
  /// in-place for [intEffectId], preserving every other byte in the file.
  ///
  /// Throws [FlstParseException] if [intEffectId] does not exist in any group.
  FlstSeqDocument withInstalledFlag(int intEffectId, bool installed) {
    final targetId = intEffectId & 0xFFFFFFFF;
    bool found = false;

    final nextSegments = <FlstDocumentSegment>[];
    for (final seg in segments) {
      if (seg is! FlstGroupBlock) {
        nextSegments.add(seg);
        continue;
      }

      bool groupChanged = false;
      final nextRecords = <FlstGroupRecord>[];
      for (final rec in seg.records) {
        final existing = rec.entry;
        if (existing != null && (existing.intEffectId & 0xFFFFFFFF) == targetId) {
          found = true;
          groupChanged = true;
          final updatedRaw = Uint8List.fromList(rec.rawBytes);
          updatedRaw[18] = installed ? 0x01 : 0x00;
          final updatedEntry = FlstEffectEntry(
            filename: existing.filename,
            version: existing.version,
            effectId: existing.effectId,
            intEffectId: existing.intEffectId,
            groupByte: existing.groupByte,
            groupName: existing.groupName,
            installed: installed,
          );
          nextRecords.add(FlstGroupRecord(
            rawBytes: updatedRaw,
            entry: updatedEntry,
          ));
        } else {
          nextRecords.add(rec);
        }
      }

      nextSegments.add(groupChanged ? seg.copyWith(records: nextRecords) : seg);
    }

    if (!found) {
      throw FlstParseException(
        'Cannot update installed flag: effect ${FlstSeqParser.formatEffectId(targetId)} '
        'was not found in FLST_SEQ.ZT2.',
      );
    }

    return FlstSeqDocument._(
      leadingBytes: leadingBytes,
      segments: nextSegments,
      trailingBytes: trailingBytes,
      originalContainerSize: originalContainerSize,
      usesPureNulContainerPadding: usesPureNulContainerPadding,
    );
  }

  /// Returns a new [FlstSeqDocument] that updates an existing entry matching
  /// [intEffectId] in-place, or inserts a canonical 26-byte record immediately
  /// before the matching [groupByte] block's `<<<\0` closer.
  ///
  /// Throws [FlstParseException] if [filename] / [version] exceed fixed field
  /// widths or if no matching [groupByte] block (with a `<<<\0` closer when
  /// inserting) exists in the document.
  FlstSeqDocument withUpsertedEntry({
    required String filename,
    required String version,
    required int intEffectId,
    required int groupByte,
    bool installed = true,
  }) {
    final cleanFilename = filename.trim();
    if (cleanFilename.isEmpty || cleanFilename.length > 12) {
      throw FlstParseException(
        'Invalid FLST_SEQ filename "$filename": must be 1..12 ASCII characters.',
      );
    }
    for (final unit in cleanFilename.codeUnits) {
      if (unit < 0x20 || unit > 0x7E) {
        throw FlstParseException(
          'Invalid FLST_SEQ filename "$filename": contains non-printable ASCII characters.',
        );
      }
    }

    final cleanVersion = version.trim();
    if (cleanVersion.length > 4) {
      throw FlstParseException(
        'Invalid FLST_SEQ version "$version": must be at most 4 ASCII characters.',
      );
    }
    for (final unit in cleanVersion.codeUnits) {
      if (unit < 0x20 || unit > 0x7E) {
        throw FlstParseException(
          'Invalid FLST_SEQ version "$version": contains non-printable ASCII characters.',
        );
      }
    }

    final targetId = intEffectId & 0xFFFFFFFF;
    if (targetId == 0) {
      throw const FlstParseException(
        'Invalid FLST_SEQ effectId: 0x00000000 is reserved and cannot be inserted.',
      );
    }
    final normalizedGroup = groupByte & 0xFF;

    // Check whether targetId already exists and in which group.
    int? existingGroupByte;
    Uint8List? existingTrailing3;
    for (final seg in segments) {
      if (seg is FlstGroupBlock) {
        for (final rec in seg.records) {
          final e = rec.entry;
          if (e != null && (e.intEffectId & 0xFFFFFFFF) == targetId) {
            existingGroupByte = seg.groupByte;
            existingTrailing3 = Uint8List.fromList(rec.rawBytes.sublist(23, 26));
            break;
          }
        }
      }
      if (existingGroupByte != null) break;
    }

    // Update in-place when already located in the requested groupByte block.
    if (existingGroupByte == normalizedGroup) {
      final nextSegments = <FlstDocumentSegment>[];
      bool updated = false;
      for (final seg in segments) {
        if (seg is! FlstGroupBlock || seg.groupByte != normalizedGroup || updated) {
          nextSegments.add(seg);
          continue;
        }
        final nextRecords = <FlstGroupRecord>[];
        for (final rec in seg.records) {
          final e = rec.entry;
          if (!updated && e != null && (e.intEffectId & 0xFFFFFFFF) == targetId) {
            updated = true;
            final raw = _encodeEntryRecordBytes(
              filename: cleanFilename,
              version: cleanVersion,
              intEffectId: targetId,
              installed: installed,
              trailingBytes23To25: rec.rawBytes.sublist(23, 26),
            );
            nextRecords.add(FlstGroupRecord(
              rawBytes: raw,
              entry: FlstEffectEntry(
                filename: cleanFilename,
                version: cleanVersion,
                effectId: FlstSeqParser.formatEffectId(targetId),
                intEffectId: targetId,
                groupByte: normalizedGroup,
                groupName: seg.groupName,
                installed: installed,
              ),
            ));
          } else {
            nextRecords.add(rec);
          }
        }
        nextSegments.add(seg.copyWith(records: nextRecords));
      }

      return FlstSeqDocument._(
        leadingBytes: leadingBytes,
        segments: nextSegments,
        trailingBytes: trailingBytes,
        originalContainerSize: originalContainerSize,
        usesPureNulContainerPadding: usesPureNulContainerPadding,
      );
    }

    // Inserting into target group (after removing from old group if group changed).
    final hasTargetGroup = segments.any(
      (seg) => seg is FlstGroupBlock && seg.groupByte == normalizedGroup,
    );
    if (!hasTargetGroup) {
      final hexGroup = normalizedGroup.toRadixString(16).toUpperCase().padLeft(2, '0');
      throw FlstParseException(
        'Cannot insert "$cleanFilename" (${FlstSeqParser.formatEffectId(targetId)}): '
        'target group block 0x$hexGroup is missing from FLST_SEQ.ZT2.',
      );
    }

    final targetGroupBlock = segments
        .whereType<FlstGroupBlock>()
        .firstWhere((g) => g.groupByte == normalizedGroup);
    if (targetGroupBlock.closerBytes == null) {
      final hexGroup = normalizedGroup.toRadixString(16).toUpperCase().padLeft(2, '0');
      throw FlstParseException(
        'Cannot insert "$cleanFilename" (${FlstSeqParser.formatEffectId(targetId)}): '
        'group block 0x$hexGroup is missing its "<<<\\0" closer marker.',
      );
    }

    bool inserted = false;
    final nextSegments = <FlstDocumentSegment>[];
    for (final seg in segments) {
      if (seg is! FlstGroupBlock) {
        nextSegments.add(seg);
        continue;
      }

      // Filter out old location if moving groups.
      final filtered = existingGroupByte != null
          ? seg.records
              .where(
                (r) =>
                    r.entry == null ||
                    (r.entry!.intEffectId & 0xFFFFFFFF) != targetId,
              )
              .toList()
          : List<FlstGroupRecord>.from(seg.records);

      if (!inserted && seg.groupByte == normalizedGroup) {
        inserted = true;
        final raw = _encodeEntryRecordBytes(
          filename: cleanFilename,
          version: cleanVersion,
          intEffectId: targetId,
          installed: installed,
          trailingBytes23To25: existingTrailing3,
        );
        filtered.add(FlstGroupRecord(
          rawBytes: raw,
          entry: FlstEffectEntry(
            filename: cleanFilename,
            version: cleanVersion,
            effectId: FlstSeqParser.formatEffectId(targetId),
            intEffectId: targetId,
            groupByte: normalizedGroup,
            groupName: seg.groupName,
            installed: installed,
          ),
        ));
      }

      nextSegments.add(seg.copyWith(records: filtered));
    }

    return _withAdjustedPadding(nextSegments);
  }

  /// Returns a new [FlstSeqDocument] with all 26-byte records matching
  /// [intEffectId] cleanly removed from their enclosing group block(s).
  ///
  /// Returns `this` unchanged if [intEffectId] is not present.
  FlstSeqDocument withoutEntry(int intEffectId) {
    final targetId = intEffectId & 0xFFFFFFFF;
    bool removedAny = false;
    final nextSegments = <FlstDocumentSegment>[];

    for (final seg in segments) {
      if (seg is! FlstGroupBlock) {
        nextSegments.add(seg);
        continue;
      }

      final nextRecords = <FlstGroupRecord>[];
      bool groupChanged = false;
      for (final rec in seg.records) {
        final e = rec.entry;
        if (e != null && (e.intEffectId & 0xFFFFFFFF) == targetId) {
          removedAny = true;
          groupChanged = true;
          continue;
        }
        nextRecords.add(rec);
      }
      nextSegments.add(groupChanged ? seg.copyWith(records: nextRecords) : seg);
    }

    if (!removedAny) {
      return this;
    }

    return _withAdjustedPadding(nextSegments);
  }

  FlstSeqDocument _withAdjustedPadding(List<FlstDocumentSegment> nextSegments) {
    if (!usesPureNulContainerPadding) {
      return FlstSeqDocument._(
        leadingBytes: leadingBytes,
        segments: nextSegments,
        trailingBytes: trailingBytes,
        originalContainerSize: originalContainerSize,
        usesPureNulContainerPadding: false,
      );
    }

    int activeBytes = leadingBytes.length;
    for (final seg in nextSegments) {
      activeBytes += seg.byteLength;
    }

    final padLength = originalContainerSize > activeBytes
        ? originalContainerSize - activeBytes
        : 0;
    return FlstSeqDocument._(
      leadingBytes: leadingBytes,
      segments: nextSegments,
      trailingBytes: Uint8List(padLength),
      originalContainerSize: originalContainerSize,
      usesPureNulContainerPadding: true,
    );
  }

  static Uint8List _encodeEntryRecordBytes({
    required String filename,
    required String version,
    required int intEffectId,
    required bool installed,
    List<int>? trailingBytes23To25,
  }) {
    final rec = Uint8List(FlstSeqParser.recordSize);
    for (int i = 0; i < filename.length && i < 12; i++) {
      rec[i] = filename.codeUnitAt(i) & 0x7F;
    }
    rec[12] = 0x00;
    for (int i = 0; i < version.length && i < 4; i++) {
      rec[13 + i] = version.codeUnitAt(i) & 0x7F;
    }
    rec[17] = 0x00;
    rec[18] = installed ? 0x01 : 0x00;
    ByteData.sublistView(rec).setUint32(19, intEffectId & 0xFFFFFFFF, Endian.little);
    if (trailingBytes23To25 != null && trailingBytes23To25.length >= 3) {
      rec[23] = trailingBytes23To25[0] & 0xFF;
      rec[24] = trailingBytes23To25[1] & 0xFF;
      rec[25] = trailingBytes23To25[2] & 0xFF;
    }
    return rec;
  }

  static const int _markerOpenByte = 0x3E; // '>'
  static const int _markerCloseByte = 0x3C; // '<'

  static int _findFirstOpenMarker(Uint8List bytes) {
    final limit = bytes.length - 4;
    for (int i = 0; i <= limit; i++) {
      if (_isOpenMarker(bytes, i)) {
        return i;
      }
    }
    return -1;
  }

  static bool _isOpenMarker(Uint8List bytes, int offset) {
    return offset + 4 <= bytes.length &&
        bytes[offset] == _markerOpenByte &&
        bytes[offset + 1] == _markerOpenByte &&
        bytes[offset + 2] == _markerOpenByte &&
        bytes[offset + 3] == 0x00;
  }

  static bool _isCloseMarker(Uint8List bytes, int offset) {
    return offset + 4 <= bytes.length &&
        bytes[offset] == _markerCloseByte &&
        bytes[offset + 1] == _markerCloseByte &&
        bytes[offset + 2] == _markerCloseByte &&
        bytes[offset + 3] == 0x00;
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
      if (b == 0x00) break;
      if (b >= 0x20 && b <= 0x7E) {
        chars.add(b);
      }
    }
    return String.fromCharCodes(chars).trim();
  }
}

