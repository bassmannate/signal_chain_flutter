import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/zd2/flst_seq_parser.dart';

/// Builds a rich `FLST_SEQ.ZT2` buffer containing leading bytes, non-zero
/// header bytes `12..25`, empty groups, non-zero entry bytes `23..25`,
/// garbage bytes after NUL inside filenames, and configurable padding/remainder.
Uint8List _buildLosslessFixture({
  List<int> leadingBytes = const [],
  String deviceName = 'MS-60B+',
  List<int> headerExtraBytes12To25 = const [
    0x00, 0xAA, 0xBB, 0x00, 0x00, 0x00, 0x01, 0xCC, 0x00, 0xDD, 0x00, 0x00, 0x00, 0xEE,
  ],
  bool includeEmptyGroup = true,
  int padToContainerSize = 8502,
  List<int> nonNulTrailingBytes = const [],
}) {
  final b = BytesBuilder(copy: false);
  if (leadingBytes.isNotEmpty) {
    b.add(leadingBytes);
  }

  Uint8List markerRec(String marker, int groupByte, {int tailByte = 0x00}) {
    final rec = Uint8List(26);
    rec.setRange(0, 3, ascii.encode(marker));
    rec[3] = 0x00;
    rec[4] = groupByte & 0xFF;
    rec[25] = tailByte & 0xFF;
    return rec;
  }

  // Header opener + body (with custom bytes 12..25) + closer
  b.add(markerRec('>>>', 0x00, tailByte: 0x77));
  final hdrBody = Uint8List(26);
  final devBytes = ascii.encode(deviceName);
  hdrBody.setRange(0, devBytes.length, devBytes);
  for (int i = 0; i < headerExtraBytes12To25.length && (12 + i) < 26; i++) {
    hdrBody[12 + i] = headerExtraBytes12To25[i];
  }
  b.add(hdrBody);
  b.add(markerRec('<<<', 0x00, tailByte: 0x88));

  // Group 0x01 (DYNAMICS): 2 entries with non-zero bytes 23..25 and garbage after NUL
  b.add(markerRec('>>>', 0x01, tailByte: 0x11));
  Uint8List entryRec({
    required String filename,
    required String version,
    required int effectId,
    required bool installed,
    List<int> bytes23To25 = const [0x00, 0x00, 0x00],
    int garbageAfterFilenameNul = 0x00,
  }) {
    final rec = Uint8List(26);
    final fn = ascii.encode(filename);
    rec.setRange(0, fn.length, fn);
    if (fn.length + 1 < 12 && garbageAfterFilenameNul != 0) {
      rec[fn.length] = 0x00;
      rec[fn.length + 1] = garbageAfterFilenameNul;
    }
    rec[12] = 0x00;
    final ver = ascii.encode(version);
    rec.setRange(13, 13 + ver.length, ver);
    rec[17] = 0x00;
    rec[18] = installed ? 0x01 : 0x00;
    ByteData.sublistView(rec).setUint32(19, effectId, Endian.little);
    rec[23] = bytes23To25[0];
    rec[24] = bytes23To25[1];
    rec[25] = bytes23To25[2];
    return rec;
  }

  b.add(entryRec(
    filename: 'COMP.ZD2',
    version: '1.10',
    effectId: 0x01000010,
    installed: true,
    bytes23To25: const [0x91, 0x92, 0x93],
    garbageAfterFilenameNul: 0x5A,
  ));
  b.add(entryRec(
    filename: 'OPTCOMP.ZD2',
    version: '1.00',
    effectId: 0x0100002A,
    installed: false,
    bytes23To25: const [0x41, 0x42, 0x43],
  ));
  b.add(markerRec('<<<', 0x01, tailByte: 0x12));

  // Optional empty group 0x02 (FILTER)
  if (includeEmptyGroup) {
    b.add(markerRec('>>>', 0x02, tailByte: 0x21));
    b.add(markerRec('<<<', 0x02, tailByte: 0x22));
  }

  // Group 0x04 (PREAMP): 1 entry
  b.add(markerRec('>>>', 0x04, tailByte: 0x41));
  b.add(entryRec(
    filename: 'BASS_DRV.ZD2',
    version: '1.00',
    effectId: 0x04000010,
    installed: true,
    bytes23To25: const [0x05, 0x06, 0x07],
  ));
  b.add(markerRec('<<<', 0x04, tailByte: 0x42));

  if (nonNulTrailingBytes.isNotEmpty) {
    b.add(nonNulTrailingBytes);
  } else if (padToContainerSize > b.length) {
    b.add(Uint8List(padToContainerSize - b.length));
  }
  return b.toBytes();
}

void main() {
  group('FlstSeqDocument lossless round-trip & immutable mutations', () {
    test(
      'toBytes() on unmodified FlstSeqDocument is 100% byte-for-byte identical across padded, leading-byte, empty-group, and EOF-remainder buffers',
      () {
        // 1. Standard 8,502-byte padded container with non-zero header/entry/marker bytes and empty group
        final padded = _buildLosslessFixture(padToContainerSize: 8502);
        expect(padded.length, equals(8502));
        final docPadded = FlstSeqDocument.parse(padded);
        expect(docPadded.deviceName, equals('MS-60B+'));
        expect(docPadded.groupCount, equals(3));
        expect(docPadded.entryCount, equals(3));
        expect(docPadded.toBytes(), equals(padded));

        // 2. Leading bytes before first >>>\0 + non-NUL 7-byte EOF remainder
        final exotic = _buildLosslessFixture(
          leadingBytes: const [0xDE, 0xAD, 0xBE, 0xEF],
          padToContainerSize: 0,
          nonNulTrailingBytes: const [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77],
        );
        final docExotic = FlstSeqDocument.parse(exotic);
        expect(docExotic.toBytes(), equals(exotic));

        // 3. Unpadded exact 26*N stream
        final unpadded = _buildLosslessFixture(padToContainerSize: 0);
        expect(unpadded.length % 26, equals(0));
        expect(FlstSeqDocument.parse(unpadded).toBytes(), equals(unpadded));
      },
    );

    test(
      'withInstalledFlag flips only byte 18 in-place while preserving every other byte and throws on unknown effectId',
      () {
        final raw = _buildLosslessFixture(padToContainerSize: 8502);
        final doc = FlstSeqDocument.parse(raw);

        final toggledOn = doc.withInstalledFlag(0x0100002A, true);
        final toggledBytes = toggledOn.toBytes();
        expect(toggledBytes.length, equals(raw.length));

        // Exactly ONE byte in the entire 8,502-byte buffer should differ!
        final diffIndices = <int>[];
        for (int i = 0; i < raw.length; i++) {
          if (raw[i] != toggledBytes[i]) {
            diffIndices.add(i);
          }
        }
        expect(diffIndices.length, equals(1));
        expect(raw[diffIndices.single], equals(0x00));
        expect(toggledBytes[diffIndices.single], equals(0x01));

        // Flipping back to false yields 100% original bytes
        final restored = toggledOn.withInstalledFlag(0x0100002A, false);
        expect(restored.toBytes(), equals(raw));

        // Unknown effectId throws descriptive FlstParseException
        expect(
          () => doc.withInstalledFlag(0x09999999, true),
          throwsA(
            isA<FlstParseException>().having(
              (e) => e.message,
              'message',
              contains('0x09999999'),
            ),
          ),
        );
      },
    );

    test(
      'withUpsertedEntry inserts before matching group <<<\\0 closer, updates in-place, preserves 8502-byte container or extends by 26B, and rejects missing groupByte',
      () {
        final raw = _buildLosslessFixture(padToContainerSize: 8502);
        final doc = FlstSeqDocument.parse(raw);

        // 1. Insert into empty group 0x02 (FILTER) -> stays 8,502 bytes!
        final withFilter = doc.withUpsertedEntry(
          filename: 'MY_WAH.ZD2',
          version: '1.20',
          intEffectId: 0x02000999,
          groupByte: 0x02,
          installed: true,
        );
        final withFilterBytes = withFilter.toBytes();
        expect(withFilterBytes.length, equals(8502));

        final reparsed = FlstSeqDocument.parse(withFilterBytes);
        expect(reparsed.entryCount, equals(4));
        expect(reparsed.installedEffectIds.contains('0x02000999'), isTrue);
        final filterGroup =
            reparsed.groupBlocks.firstWhere((g) => g.groupByte == 0x02);
        expect(filterGroup.entries.single.filename, equals('MY_WAH.ZD2'));
        expect(filterGroup.entries.single.version, equals('1.20'));
        expect(filterGroup.closerBytes, isNotNull);
        expect(filterGroup.closerBytes![25], equals(0x22)); // Preserved group closer!

        // 2. Upsert existing entry 0x01000010 in-place -> preserves trailing bytes 23..25 ([0x91, 0x92, 0x93])
        final updatedComp = withFilter.withUpsertedEntry(
          filename: 'COMP_V2.ZD2',
          version: '2.00',
          intEffectId: 0x01000010,
          groupByte: 0x01,
          installed: true,
        );
        expect(updatedComp.toBytes().length, equals(8502));
        final dynGroup =
            updatedComp.groupBlocks.firstWhere((g) => g.groupByte == 0x01);
        expect(dynGroup.entries.first.filename, equals('COMP_V2.ZD2'));
        expect(dynGroup.entries.first.version, equals('2.00'));
        expect(
          dynGroup.records.first.rawBytes.sublist(23, 26),
          equals([0x91, 0x92, 0x93]),
        );

        // 3. When container has only 26 bytes of NUL slack and 2 entries are inserted,
        //    first fits inside container, second extends cleanly by +26 bytes!
        final unpaddedLen = _buildLosslessFixture(padToContainerSize: 0).length;
        final tightRaw = _buildLosslessFixture(
          padToContainerSize: unpaddedLen + 26,
        );
        final tightDoc = FlstSeqDocument.parse(tightRaw);
        final afterFirst = tightDoc.withUpsertedEntry(
          filename: 'ONE.ZD2',
          version: '1.00',
          intEffectId: 0x04000901,
          groupByte: 0x04,
        );
        expect(afterFirst.toBytes().length, equals(unpaddedLen + 26));
        final afterSecond = afterFirst.withUpsertedEntry(
          filename: 'TWO.ZD2',
          version: '1.00',
          intEffectId: 0x04000902,
          groupByte: 0x04,
        );
        expect(afterSecond.toBytes().length, equals(unpaddedLen + 52));
        expect(afterSecond.toBytes().length % 26, equals(0));

        // 4. Missing groupByte throws descriptive error instead of guessing
        expect(
          () => doc.withUpsertedEntry(
            filename: 'BAD_GRP.ZD2',
            version: '1.00',
            intEffectId: 0x0B000999,
            groupByte: 0x0B, // Not present in fixture
          ),
          throwsA(
            isA<FlstParseException>().having(
              (e) => e.message,
              'message',
              contains('0x0B'),
            ),
          ),
        );
      },
    );

    test(
      'withoutEntry cleanly removes matching 26-byte record and preserves padded container length',
      () {
        final raw = _buildLosslessFixture(padToContainerSize: 8502);
        final doc = FlstSeqDocument.parse(raw);

        final afterRemove = doc.withoutEntry(0x0100002A);
        final removedBytes = afterRemove.toBytes();
        expect(removedBytes.length, equals(8502));

        final reparsed = FlstSeqDocument.parse(removedBytes);
        expect(reparsed.entryCount, equals(2));
        expect(
          reparsed.allEntries.any((e) => e.intEffectId == 0x0100002A),
          isFalse,
        );
        expect(
          reparsed.allEntries.map((e) => e.filename),
          equals(['COMP.ZD2', 'BASS_DRV.ZD2']),
        );

        // Removing non-existent entry returns identical document
        expect(afterRemove.withoutEntry(0x09999999).toBytes(), equals(removedBytes));

        // On unpadded stream, removing 1 entry shrinks file by exactly 26 bytes
        final unpadded = _buildLosslessFixture(padToContainerSize: 0);
        final unpaddedRemoved =
            FlstSeqDocument.parse(unpadded).withoutEntry(0x0100002A).toBytes();
        expect(unpaddedRemoved.length, equals(unpadded.length - 26));
      },
    );
  });
}

