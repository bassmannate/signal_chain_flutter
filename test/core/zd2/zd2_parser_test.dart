import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';

/// Builds a synthetic binary Zoom `.ZD2` (`ZDLF`) buffer for deterministic unit tests.
Uint8List buildSyntheticZd2({
  String magic = 'ZDLF',
  int headerLength = 120,
  int checksum = 0x12345678,
  int targetMask = 0x00000080, // MS-60B+
  String version = '1.20',
  int groupByte = 0x04,
  int effectId = 0x04000999,
  String name = 'MY NAM',
  String nameGarbageAfterNul = 'XYZ',
  String groupName = 'PREAMP',
  String groupGarbageAfterNul = '99',
  List<({String tag, Uint8List payload})> sections = const [],
  List<int> trailer = const [],
}) {
  final headerSize = headerLength >= 120 ? 8 + headerLength : 0x80;
  final builder = BytesBuilder(copy: false);
  final header = Uint8List(headerSize);
  final bd = ByteData.sublistView(header);

  final magicBytes = ascii.encode(magic);
  header.setRange(0, magicBytes.length.clamp(0, 4), magicBytes);
  bd.setUint32(0x04, headerLength, Endian.little);
  bd.setUint32(0x08, checksum, Endian.little);
  bd.setUint32(0x0C, targetMask, Endian.little);

  // Version at 0x59..0x5D (4 bytes)
  final verBytes = ascii.encode(version);
  for (int i = 0; i < verBytes.length && i < 4; i++) {
    header[0x59 + i] = verBytes[i];
  }

  // Group byte at 0x5F
  header[0x5F] = groupByte & 0xFF;

  // Effect ID at 0x60..0x64
  bd.setUint32(0x60, effectId, Endian.little);

  // Name C-string at 0x64..0x6F (11 bytes) with deliberate trailing garbage after NUL
  final nameBytes = ascii.encode(name);
  for (int i = 0; i < nameBytes.length && i < 10; i++) {
    header[0x64 + i] = nameBytes[i];
  }
  final nameNulPos = 0x64 + nameBytes.length.clamp(0, 10);
  if (nameNulPos < 0x6F) {
    header[nameNulPos] = 0x00;
    final garbage = ascii.encode(nameGarbageAfterNul);
    for (int i = 0; i < garbage.length && nameNulPos + 1 + i < 0x6F; i++) {
      header[nameNulPos + 1 + i] = garbage[i];
    }
  }

  // Group name C-string at 0x6F..0x7A (11 bytes) with deliberate trailing garbage after NUL
  final grpBytes = ascii.encode(groupName);
  for (int i = 0; i < grpBytes.length && i < 10; i++) {
    header[0x6F + i] = grpBytes[i];
  }
  final grpNulPos = 0x6F + grpBytes.length.clamp(0, 10);
  if (grpNulPos < 0x7A) {
    header[grpNulPos] = 0x00;
    final garbage = ascii.encode(groupGarbageAfterNul);
    for (int i = 0; i < garbage.length && grpNulPos + 1 + i < 0x7A; i++) {
      header[grpNulPos + 1 + i] = garbage[i];
    }
  }

  builder.add(header);

  for (final section in sections) {
    final secHeader = Uint8List(8);
    secHeader.setRange(0, 4, ascii.encode(section.tag.padRight(4).substring(0, 4)));
    ByteData.sublistView(secHeader).setUint32(4, section.payload.length, Endian.little);
    builder.add(secHeader);
    builder.add(section.payload);
  }

  if (trailer.isNotEmpty) {
    builder.add(Uint8List.fromList(trailer));
  }

  return builder.toBytes();
}

Uint8List buildInfoPayload(double rawDspFloat) {
  final bytes = Uint8List(24);
  ByteData.sublistView(bytes).setFloat32(16, rawDspFloat, Endian.little);
  return bytes;
}

void main() {
  group('Zd2Parser', () {
    test('parses valid MS+ .ZD2 with INFO, TXE1, PRME JSON, NUL-terminated strings, and 16-byte trailer', () {
      final prmeJson = json.encode({
        'Parameters': [
          {'name': 'OnOff', 'mmax': 1, 'default': 1},
          {'name': 'Page', 'mmax': 0, 'default': 0},
          {'name': 'Pedal', 'mmax': 0, 'default': 0},
          {
            'name': 'Gain',
            'mmax': 100,
            'default': 65,
            'explanation': 'Input drive amount',
          },
          {
            'name': 'Tone',
            'mmax': 24,
            'default': 12,
            'display': [for (int i = -12; i <= 12; i++) '$i'],
          },
          {
            'name': 'Mode',
            'mmax': 2,
            'default': 1,
            'display': ['VINTAGE', 'MODERN', 'SCOOP'],
          },
        ],
      });

      final bytes = buildSyntheticZd2(
        targetMask: 0x00000080, // MS-60B+
        version: '1.30',
        groupByte: 0x04,
        effectId: 0x04000999,
        name: 'MY NAM',
        groupName: 'PREAMP',
        sections: [
          (tag: 'INFO', payload: buildInfoPayload(54.0)), // 54.0 / 2.7 = 20%
          (
            tag: 'TXE1',
            payload: Uint8List.fromList([...utf8.encode('Neural Amp Capture'), 0x00, 0x00]),
          ),
          (
            tag: 'PRME',
            payload: Uint8List.fromList([...utf8.encode(prmeJson), 0x00, 0x00]),
          ),
        ],
        // Standard 16-byte binary trailer
        trailer: List<int>.generate(16, (i) => i),
      );

      final parsed = Zd2Parser.parse(bytes, sourceFilename: 'MY_NAM.ZD2');

      expect(parsed.effectId, equals('0x04000999'));
      expect(parsed.intEffectId, equals(0x04000999));
      expect(parsed.name, equals('MY NAM'));
      expect(parsed.groupName, equals('PREAMP'));
      expect(parsed.groupByte, equals(0x04));
      expect(parsed.version, equals('1.30'));
      expect(parsed.dspLoad, equals(20));
      expect(parsed.description, equals('Neural Amp Capture'));
      expect(parsed.sourceFilename, equals('MY_NAM.ZD2'));
      expect(parsed.generation, equals(DeviceGeneration.zoomMsPlus));

      // System entries (OnOff, Page, mmax==0 Pedal) are skipped so knob indices align with EDTB slots 0..2
      expect(parsed.parameters.length, equals(3));
      expect(parsed.parameters[0].name, equals('Gain'));
      expect(parsed.parameters[0].min, equals(0));
      expect(parsed.parameters[0].max, equals(100));
      expect(parsed.parameters[0].defaultValue, equals(65));

      expect(parsed.parameters[1].name, equals('Tone'));
      expect(parsed.parameters[1].displayOffset, equals(-12));
      expect(parsed.parameters[1].formatValue(12), equals('0'));
      expect(parsed.parameters[1].formatValue(0), equals('-12'));

      expect(parsed.parameters[2].name, equals('Mode'));
      expect(parsed.parameters[2].isDiscrete, isTrue);
      expect(parsed.parameters[2].labels, equals(['VINTAGE', 'MODERN', 'SCOOP']));
      expect(parsed.parameters[2].defaultValue, equals(1));

      final def = parsed.toEffectDefinition(deviceFamily: DeviceFamily.zoomMs60bPlus);
      expect(def.origin, equals(EffectOrigin.custom));
      expect(def.category, equals('Custom'));
      expect(def.sourceModelLabel, equals('Custom'));
      expect(def.sourceFilename, equals('MY_NAM.ZD2'));
      expect(def.version, equals('1.30'));
      expect(def.description, equals('Neural Amp Capture'));
      expect(def.dspLoad, equals(20));
    });

    test('parses valid Zoom Four .ZD2 with lowercase PRME variants and zero trailer', () {
      final prmeJson = json.encode({
        'parameters': [
          {'name': 'Drive', 'max': 100, 'default': 40},
          {'name': 'Blend', 'max': 100, 'default': 50, 'values': ['DRY', '50/50', 'WET']},
        ],
      });

      final bytes = buildSyntheticZd2(
        targetMask: 0x00000007, // B1X FOUR
        version: '2.00',
        groupByte: 0x03,
        effectId: 0x03800999,
        name: 'FOUR FUZZ',
        groupName: 'DRIVE',
        sections: [
          (tag: 'INFO', payload: buildInfoPayload(27.0)), // 10%
          (tag: 'PRME', payload: Uint8List.fromList(utf8.encode(prmeJson))),
        ],
      );

      final parsed = Zd2Parser.parse(bytes, sourceFilename: 'FOURFUZZ.ZD2');
      expect(parsed.generation, equals(DeviceGeneration.zoomFour));
      expect(parsed.dspLoad, equals(10));
      expect(parsed.parameters.length, equals(2));
      expect(parsed.parameters[0].name, equals('Drive'));
      expect(parsed.parameters[1].labels, equals(['DRY', '50/50', 'WET']));
    });

    test('handles duplicate PRME sections without failing or losing parameters', () {
      final validPrme = json.encode({
        'Parameters': [
          {'name': 'Rate', 'mmax': 50, 'default': 25},
          {'name': 'Depth', 'mmax': 100, 'default': 60},
        ],
      });

      final bytes = buildSyntheticZd2(
        effectId: 0x06000999,
        name: 'DUAL PRME',
        sections: [
          (tag: 'PRME', payload: Uint8List.fromList(utf8.encode(validPrme))),
          (tag: 'PRME', payload: Uint8List.fromList(utf8.encode('{invalid json!!!'))),
        ],
      );

      final parsed = Zd2Parser.parse(bytes);
      expect(parsed.name, equals('DUAL PRME'));
      expect(parsed.parameters.length, equals(2));
      expect(parsed.parameters.map((p) => p.name), equals(['Rate', 'Depth']));
    });

    test('imports cleanly with empty parameter list when PRME is missing or malformed', () {
      final noPrmeBytes = buildSyntheticZd2(
        targetMask: 0,
        effectId: 0x09000999,
        name: 'NO PRME FX',
        sections: [
          (tag: 'TXE1', payload: Uint8List.fromList(utf8.encode('Simple custom block'))),
        ],
      );
      final parsedNoPrme = Zd2Parser.parse(noPrmeBytes);
      expect(parsedNoPrme.name, equals('NO PRME FX'));
      expect(parsedNoPrme.generation, isNull); // targetMask 0 -> generation-agnostic
      expect(parsedNoPrme.parameters, isEmpty);
      expect(parsedNoPrme.description, equals('Simple custom block'));

      final badPrmeBytes = buildSyntheticZd2(
        effectId: 0x0900099A,
        name: 'BAD PRME',
        sections: [
          (tag: 'PRME', payload: Uint8List.fromList(utf8.encode('not-json-at-all'))),
        ],
      );
      final parsedBadPrme = Zd2Parser.parse(badPrmeBytes);
      expect(parsedBadPrme.name, equals('BAD PRME'));
      expect(parsedBadPrme.parameters, isEmpty);
    });

    test('stops cleanly when a trailing section declares a length exceeding remaining bytes', () {
      final truncatedTrailer = Uint8List(12);
      truncatedTrailer.setRange(0, 4, ascii.encode('DATA'));
      ByteData.sublistView(truncatedTrailer).setUint32(4, 999999, Endian.little);

      final bytes = buildSyntheticZd2(
        effectId: 0x02000999,
        name: 'SAFE STOP',
        sections: [
          (tag: 'INFO', payload: buildInfoPayload(40.5)), // 15%
        ],
        trailer: truncatedTrailer,
      );

      final parsed = Zd2Parser.parse(bytes);
      expect(parsed.name, equals('SAFE STOP'));
      expect(parsed.dspLoad, equals(15));
    });

    test('throws Zd2ParseException on invalid magic, truncated header, or corrupt headerLength', () {
      // Too small (< 0x80)
      expect(
        () => Zd2Parser.parse(Uint8List(64)),
        throwsA(isA<Zd2ParseException>()),
      );

      // Invalid magic (e.g. PTCF patch instead of ZDLF)
      final wrongMagic = buildSyntheticZd2(magic: 'PTCF');
      expect(
        () => Zd2Parser.parse(wrongMagic),
        throwsA(isA<Zd2ParseException>()),
      );

      // Corrupt headerLength exceeding buffer
      final badHeaderLen = buildSyntheticZd2(headerLength: 120);
      ByteData.sublistView(badHeaderLen).setUint32(0x04, 50000, Endian.little);
      expect(
        () => Zd2Parser.parse(badHeaderLen),
        throwsA(isA<Zd2ParseException>()),
      );
    });

    test(
      'verifies inverted IEEE 802.3 CRC32 over 0x0C..EOF-16 and 0x0C..EOF, and reports non-fatal warning on mismatch',
      () {
        // 1. Valid 16-byte-trailer .ZD2 (0x0C..EOF-16 matching mungewell/zoom-zt2)
        final with16Trailer = buildSyntheticZd2(
          effectId: 0x04000901,
          name: 'CRC OK 16',
          sections: [
            (tag: 'INFO', payload: buildInfoPayload(27.0)),
          ],
          trailer: List<int>.generate(16, (i) => i + 1),
        );
        final expectedNoTrailer = Zd2Parser.calculatePayloadChecksum(
          with16Trailer,
          exclude16ByteTrailer: true,
        );
        ByteData.sublistView(with16Trailer)
            .setUint32(0x08, expectedNoTrailer, Endian.little);

        final validation16 = Zd2Parser.validateChecksum(with16Trailer);
        expect(validation16.isValid, isTrue);
        expect(validation16.matchedRange, equals('0x0C..EOF-16'));
        expect(validation16.warningMessage, isNull);

        final parsed16 = Zd2Parser.parse(with16Trailer);
        expect(parsed16.checksumValid, isTrue);
        expect(parsed16.computedChecksum, equals(expectedNoTrailer));
        expect(parsed16.checksumWarning, isNull);

        // 2. Valid trailer-less .ZD2 (0x0C..EOF)
        final noTrailer = buildSyntheticZd2(
          effectId: 0x04000902,
          name: 'CRC EOF',
          sections: [
            (tag: 'INFO', payload: buildInfoPayload(27.0)),
          ],
        );
        final expectedEof = Zd2Parser.calculatePayloadChecksum(
          noTrailer,
          exclude16ByteTrailer: false,
        );
        ByteData.sublistView(noTrailer)
            .setUint32(0x08, expectedEof, Endian.little);

        final validationEof = Zd2Parser.validateChecksum(noTrailer);
        expect(validationEof.isValid, isTrue);
        expect(validationEof.matchedRange, equals('0x0C..EOF'));

        final parsedEof = Zd2Parser.parse(noTrailer);
        expect(parsedEof.checksumValid, isTrue);
        expect(parsedEof.checksumWarning, isNull);

        // 3. Mismatched checksum does NOT fail parse(); sets checksumValid == false with clear warning
        final mismatched = buildSyntheticZd2(
          checksum: 0xDEADBEEF,
          effectId: 0x04000903,
          name: 'CRC WARN',
          trailer: List<int>.filled(16, 0),
        );
        final parsedMismatch = Zd2Parser.parse(mismatched);
        expect(parsedMismatch.name, equals('CRC WARN'));
        expect(parsedMismatch.checksumValid, isFalse);
        expect(parsedMismatch.checksumWarning, contains('0xDEADBEEF'));
      },
    );

    test(
      'enforces 8.3 uppercase ASCII pedal filenames, generation compatibility, and ZoomFlashSafetyPolicy',
      () {
        // Valid 8.3 uppercase ASCII .ZD2 filenames
        expect(Zd2Parser.isValidPedalFilename('COMP.ZD2'), isTrue);
        expect(Zd2Parser.isValidPedalFilename('MY_NAM_1.ZD2'), isTrue);
        expect(Zd2Parser.isValidPedalFilename('A.ZD2'), isTrue);
        expect(Zd2Parser.isValidPedalFilename('12345678.ZD2'), isTrue);

        // Invalid filenames
        expect(Zd2Parser.isValidPedalFilename('comp.zd2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('MY_NAM.zd2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('TOO_LONG9.ZD2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('.ZD2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('HAS-DASH.ZD2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('HAS SPACE.ZD2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('DIR/COMP.ZD2'), isFalse);
        expect(Zd2Parser.isValidPedalFilename('FLST_SEQ.ZT2'), isFalse);

        // Generation compatibility validation
        final msPlusFx = Zd2Parser.parse(
          buildSyntheticZd2(targetMask: 0x00000080, name: 'MS ONLY'),
        );
        final fourFx = Zd2Parser.parse(
          buildSyntheticZd2(targetMask: 0x00000007, name: 'FOUR ONLY'),
        );
        final unknownFx = Zd2Parser.parse(
          buildSyntheticZd2(targetMask: 0x00000000, name: 'UNKNOWN'),
        );

        expect(msPlusFx.isCompatibleWithGeneration(DeviceGeneration.zoomMsPlus), isTrue);
        expect(msPlusFx.isCompatibleWithGeneration(DeviceGeneration.zoomFour), isFalse);
        expect(
          Zd2Parser.validateGenerationCompatibility(msPlusFx, DeviceGeneration.zoomFour),
          contains('incompatible'),
        );

        expect(fourFx.isCompatibleWithGeneration(DeviceGeneration.zoomFour), isTrue);
        expect(fourFx.isCompatibleWithGeneration(DeviceGeneration.zoomMsPlus), isFalse);

        expect(unknownFx.isCompatibleWithGeneration(DeviceGeneration.zoomMsPlus), isFalse);
        expect(unknownFx.isCompatibleWithGeneration(DeviceGeneration.zoomFour), isFalse);
        expect(unknownFx.isCompatibleWithGeneration(DeviceGeneration.line6Pod), isFalse);
        expect(
          Zd2Parser.validateGenerationCompatibility(unknownFx, DeviceGeneration.zoomMsPlus),
          contains('incompatible'),
        );

        // ZoomFlashSafetyPolicy (100 KiB safety floor)
        expect(ZoomFlashSafetyPolicy.minFreeSpaceBytes, equals(100 * 1024));
        expect(
          ZoomFlashSafetyPolicy.hasSufficientFreeSpace(
            freeBytes: 150 * 1024,
            incomingFileBytes: 50 * 1024,
          ),
          isTrue,
        );
        expect(
          ZoomFlashSafetyPolicy.hasSufficientFreeSpace(
            freeBytes: 150 * 1024,
            incomingFileBytes: 50 * 1024 + 1,
          ),
          isFalse,
        );
        expect(
          ZoomFlashSafetyPolicy.hasSufficientFreeSpace(
            freeBytes: 120 * 1024,
            incomingFileBytes: 40 * 1024,
            replacedFileBytes: 25 * 1024,
          ),
          isTrue,
        );
      },
    );

    test(
      'classifies verified ZD2 target bitfields for MS+, Zoom Four, and unknown/conflicting masks',
      () {
        // MS+ single and combined targets -> zoomMsPlus, compatible with MS-60B+
        const msPlusMasks = [
          0x00000080, // MS-50G+ / MS-60B+ / MS-70CDR+
          0x00000090, // MS+ with 0x0010
          0x000000A0, // MS+ with B2 Four (0x0020)
          0x000000B0, // MS+ with 0x0010 | 0x0020
          0x00000100, // MS-200D+
          0x00000200, // MS-80IR+
          0x00000280, // MS-50G+/60B+/70CDR+ | MS-80IR+
        ];
        for (final mask in msPlusMasks) {
          final parsed = Zd2Parser.parse(
            buildSyntheticZd2(targetMask: mask, name: 'MS FX'),
          );
          expect(
            parsed.generation,
            equals(DeviceGeneration.zoomMsPlus),
            reason: 'targetMask 0x${mask.toRadixString(16)} should be zoomMsPlus',
          );
          expect(
            parsed.isCompatibleWithFamily(DeviceFamily.zoomMs60bPlus),
            isTrue,
            reason: 'targetMask 0x${mask.toRadixString(16)} should be compatible with MS-60B+',
          );
          expect(
            Zd2Parser.validateGenerationCompatibility(
              parsed,
              DeviceGeneration.zoomMsPlus,
            ),
            isNull,
          );
          expect(
            parsed.isCompatibleWithGeneration(DeviceGeneration.zoomFour),
            isFalse,
          );
        }

        // Zoom Four targets -> zoomFour, rejected on MS-60B+
        const zoomFourMasks = [
          0x00000001, // G-series (G5n/G3n/B3n/G1 Four/B1 Four/A1 Four)
          0x00000004,
          0x00000007,
          0x0000000F, // All Four / G-series bits including B6/G6/G11 (0x0008)
        ];
        for (final mask in zoomFourMasks) {
          final parsed = Zd2Parser.parse(
            buildSyntheticZd2(targetMask: mask, name: 'FOUR FX'),
          );
          expect(
            parsed.generation,
            equals(DeviceGeneration.zoomFour),
            reason: 'targetMask 0x${mask.toRadixString(16)} should be zoomFour',
          );
          expect(
            parsed.isCompatibleWithGeneration(DeviceGeneration.zoomFour),
            isTrue,
          );
          expect(
            parsed.isCompatibleWithFamily(DeviceFamily.zoomMs60bPlus),
            isFalse,
            reason: 'targetMask 0x${mask.toRadixString(16)} should be rejected on MS-60B+',
          );
          expect(
            Zd2Parser.validateGenerationCompatibility(
              parsed,
              DeviceGeneration.zoomMsPlus,
            ),
            isNotNull,
          );
        }

        // Zero, B2 Four-only, and mixed Four+MS+ -> null generation, rejected on MS-60B+
        const unsupportedMasks = [
          0x00000000, // Zero / unspecified
          0x00000020, // B2 Four-only
          0x00000081, // Conflicting Zoom Four (0x0001) + MS+ (0x0080)
        ];
        for (final mask in unsupportedMasks) {
          final parsed = Zd2Parser.parse(
            buildSyntheticZd2(targetMask: mask, name: 'OTHER FX'),
          );
          expect(
            parsed.generation,
            isNull,
            reason: 'targetMask 0x${mask.toRadixString(16)} should infer null generation',
          );
          expect(
            parsed.isCompatibleWithFamily(DeviceFamily.zoomMs60bPlus),
            isFalse,
            reason: 'targetMask 0x${mask.toRadixString(16)} should be rejected on MS-60B+',
          );
          expect(
            Zd2Parser.validateGenerationCompatibility(
              parsed,
              DeviceGeneration.zoomMsPlus,
            ),
            isNotNull,
          );
        }
      },
    );

    test('reads title strictly from 0x64 and description strictly from TXE1 (stopping at first NUL), ignoring PRME/PRMJ/INFO text and rejecting CMN placeholders', () {
      // MS-200D+ realistic .ZD2: header 0x64 has trailing spaces + NUL + garbage,
      // PRME has "CMN 0" and explanation, PRMJ has Japanese placeholder, TXE1 has
      // NUL + trailing garbage, and INFO has binary DSP load.
      final prmeJson = json.encode({
        'name': 'CMN 0',
        'screenName': 'CMN 0',
        'explanation': 'PRME description must be ignored',
        'Effect': {
          'name': 'CMN 0',
          'explanation': 'Nested PRME description must be ignored',
        },
        'Parameters': [
          {'name': 'OnOff', 'mmax': 1, 'default': 1},
          {'name': 'Gain', 'mmax': 100, 'default': 50},
        ],
      });
      final prmjJson = json.encode({
        'name': 'CMN 0',
        'explanation': 'PRMJ text must be ignored',
      });

      final ms200dBytes = buildSyntheticZd2(
        targetMask: 0x00000100, // MS-200D+
        effectId: 0x01000010,
        name: 'FAT BOOST ',
        nameGarbageAfterNul: 'Z9',
        groupByte: 0x01,
        groupName: 'BOOST',
        sections: [
          (tag: 'INFO', payload: buildInfoPayload(54.0)),
          (
            tag: 'TXE1',
            payload: Uint8List.fromList([
              ...utf8.encode('Thick harmonic boost.'),
              0x00,
              ...utf8.encode('TRAILING GARBAGE'),
            ]),
          ),
          (
            tag: 'PRME',
            payload: Uint8List.fromList([...utf8.encode(prmeJson), 0x00]),
          ),
          (
            tag: 'PRMJ',
            payload: Uint8List.fromList([...utf8.encode(prmjJson), 0x00]),
          ),
        ],
      );

      final parsedMs200d = Zd2Parser.parse(ms200dBytes);
      expect(parsedMs200d.name, equals('FAT BOOST'));
      expect(parsedMs200d.fullName, isNull);
      expect(parsedMs200d.displayName, equals('FAT BOOST'));
      expect(parsedMs200d.hasResolvedName, isTrue);
      expect(parsedMs200d.description, equals('Thick harmonic boost.'));
      expect(parsedMs200d.dspLoad, equals(20));
      expect(parsedMs200d.parameters.map((p) => p.name), equals(['Gain']));

      // Text INFO and PRME descriptions must NOT populate description when TXE1 is absent
      final noTxe1Bytes = buildSyntheticZd2(
        effectId: 0x01000778,
        name: 'OPT COMP',
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        sections: [
          (
            tag: 'INFO',
            payload: Uint8List.fromList([
              ...utf8.encode('INFO text must not become description'),
              0x00,
            ]),
          ),
          (tag: 'PRME', payload: Uint8List.fromList(utf8.encode(prmeJson))),
        ],
      );
      final parsedNoTxe1 = Zd2Parser.parse(noTxe1Bytes);
      expect(parsedNoTxe1.displayName, equals('OPT COMP'));
      expect(parsedNoTxe1.description, isNull);

      // Placeholder CMN <n> labels (case-insensitive) are rejected from fullName and displayName
      expect(Zd2Parser.isPlaceholderEffectName('CMN 0'), isTrue);
      expect(Zd2Parser.isPlaceholderEffectName('cmn12'), isTrue);
      expect(Zd2Parser.isPlaceholderEffectName('  CMN   3 '), isTrue);
      expect(Zd2Parser.isPlaceholderEffectName('CMN Boost'), isFalse);

      final cmnHeaderAndNameBytes = buildSyntheticZd2(
        effectId: 0x01000779,
        name: 'CMN 0',
        sections: [
          (
            tag: 'NAME',
            payload: Uint8List.fromList([...utf8.encode('cmn 42'), 0x00]),
          ),
        ],
      );
      final parsedCmn = Zd2Parser.parse(cmnHeaderAndNameBytes);
      expect(parsedCmn.fullName, isNull);
      expect(parsedCmn.hasResolvedName, isFalse);
      expect(parsedCmn.name, equals('Custom (0x01000779)'));
      expect(parsedCmn.displayName, equals('Custom (0x01000779)'));

      // Direct ParsedZd2Effect guard also blocks CMN placeholder displayName
      const directCmn = ParsedZd2Effect(
        effectId: '0x0100077A',
        intEffectId: 0x0100077A,
        name: 'CMN 0',
        fullName: 'cmn 1',
        hasResolvedName: false,
        groupName: 'DRIVE',
        groupByte: 0x02,
        checksum: 0,
        targetMask: 0x00000100,
      );
      expect(directCmn.displayName, equals('Custom (0x0100077A)'));
    });

    test('treats stem-identical 0x64 header codes (e.g. COESC5G1 for COESC5G1.ZD2) as internal fallback while preferring distinct NAME chunks', () {
      // MS-200D+ realistic .ZD2 where 0x64 equals the uppercase 8-char filename stem
      final stemCodeBytes = buildSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x01000100,
        name: 'COESC5G1',
        groupByte: 0x01,
        groupName: 'BOOST',
        sections: [
          (
            tag: 'TXE1',
            payload: Uint8List.fromList([
              ...utf8.encode('This booster creates a sound with a mid scoop.'),
              0x00,
            ]),
          ),
        ],
      );

      final parsedStemCode = Zd2Parser.parse(
        stemCodeBytes,
        sourceFilename: 'COESC5G1.ZD2',
      );
      expect(parsedStemCode.intEffectId, equals(0x01000100));
      expect(parsedStemCode.name, equals('COESC5G1'));
      expect(parsedStemCode.hasResolvedName, isFalse);
      expect(parsedStemCode.isStemFallbackName, isTrue);
      expect(
        parsedStemCode.description,
        equals('This booster creates a sound with a mid scoop.'),
      );

      // Distinct NAME chunk overrides stem-identical 0x64 fallback
      final withDistinctNameBytes = buildSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x01000100,
        name: 'COESC5G1',
        groupByte: 0x01,
        groupName: 'BOOST',
        sections: [
          (
            tag: 'NAME',
            payload: Uint8List.fromList([...utf8.encode('V Shape Boost'), 0x00]),
          ),
        ],
      );
      final parsedDistinct = Zd2Parser.parse(
        withDistinctNameBytes,
        sourceFilename: 'COESC5G1.ZD2',
      );
      expect(parsedDistinct.hasResolvedName, isTrue);
      expect(parsedDistinct.isStemFallbackName, isFalse);
      expect(parsedDistinct.fullName, equals('V Shape Boost'));
      expect(parsedDistinct.displayName, equals('V Shape Boost'));

      // Stem-identical NAME chunk is also rejected as non-human fallback
      final withStemNameChunkBytes = buildSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x01000100,
        name: 'COESC5G1',
        sections: [
          (
            tag: 'NAME',
            payload: Uint8List.fromList([...utf8.encode('coesc5g1'), 0x00]),
          ),
        ],
      );
      final parsedStemChunk = Zd2Parser.parse(
        withStemNameChunkBytes,
        sourceFilename: 'COESC5G1.ZD2',
      );
      expect(parsedStemChunk.fullName, isNull);
      expect(parsedStemChunk.hasResolvedName, isFalse);
      expect(parsedStemChunk.isStemFallbackName, isTrue);
    });
  });
}

