import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/import/simple_zip_reader.dart';

void main() {
  group('SimpleZipReader', () {
    test('extracts STORE and DEFLATE entries including Zoom Handy Guitar Lab paths', () {
      final zd2Payload = Uint8List.fromList(
        List<int>.generate(512, (i) => (i * 17 + 3) & 0xFF),
      );
      final zicPayload = Uint8List.fromList(
        List<int>.generate(256, (i) => (0xFF - i) & 0xFF),
      );

      for (final deflate in [false, true]) {
        final zipBytes = SimpleZipReader.buildZip(
          {
            'ZDLF/SHMR_PLT.ZD2': zd2Payload,
            'EffectIcon/ZIC/SHMR_PLT.ZIC': zicPayload,
          },
          deflate: deflate,
        );

        expect(SimpleZipReader.isZipBytes(zipBytes), isTrue);
        final extracted = SimpleZipReader.extractFiles(zipBytes);
        expect(extracted.length, equals(2));

        final zd2 = extracted.firstWhere((e) => e.baseName == 'SHMR_PLT.ZD2');
        final zic = extracted.firstWhere((e) => e.baseName == 'SHMR_PLT.ZIC');
        expect(zd2.bytes, equals(zd2Payload));
        expect(zic.bytes, equals(zicPayload));
      }
    });

    test('rejects invalid ZIP data, path traversal, and CRC32 corruption', () {
      expect(
        () => SimpleZipReader.extractFiles(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<SimpleZipException>()),
      );

      final traversalZip = SimpleZipReader.buildZip({
        '../EVIL.ZIC': Uint8List.fromList([1, 2, 3]),
      });
      expect(
        () => SimpleZipReader.extractFiles(traversalZip),
        throwsA(isA<SimpleZipException>()),
      );

      final validZip = SimpleZipReader.buildZip(
        {'ICON.ZIC': Uint8List.fromList([10, 20, 30, 40, 50])},
        deflate: false,
      );
      // Corrupt one payload byte after local header (30 + 8 = 38)
      final corrupted = Uint8List.fromList(validZip);
      corrupted[38] ^= 0xFF;
      expect(
        () => SimpleZipReader.extractFiles(corrupted),
        throwsA(isA<SimpleZipException>()),
      );
    });
  });
}

