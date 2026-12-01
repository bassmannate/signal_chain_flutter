import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/file_system_custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_category_remapper.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

import 'zd2_parser_test.dart';

Uint8List _buildCrcValidZd2({
  required int effectId,
  required int groupByte,
  required String groupName,
  String name = 'ShimmerPlt',
  int targetMask = 0x00000080,
  String version = '1.00',
  bool include16ByteTrailer = true,
}) {
  final raw = buildSyntheticZd2(
    targetMask: targetMask,
    version: version,
    groupByte: groupByte,
    effectId: effectId,
    name: name,
    groupName: groupName,
    sections: [
      (
        tag: 'CODE',
        payload: Uint8List.fromList(
          List<int>.generate(256, (i) => (i * 19 + 5) & 0xFF),
        ),
      ),
      (
        tag: 'INFO',
        payload: buildInfoPayload(40.5),
      ),
    ],
    trailer: include16ByteTrailer ? List<int>.generate(16, (i) => 0xA0 + i) : const [],
  );
  final crc = Zd2Parser.calculatePayloadChecksum(
    raw,
    exclude16ByteTrailer: include16ByteTrailer,
  );
  ByteData.sublistView(raw).setUint32(0x08, crc, Endian.little);
  return raw;
}

void main() {
  group('Zd2CategoryRemapper', () {
    test(
      'patches SHMR_PLT.ZD2 (REVERB 0x09 -> 0x0B) for MS-60B+ with valid CRC32, '
      'round-trip Zd2Parser.parse(), unchanged 32-bit Effect ID, and untouched bytes on disk',
      () async {
        const effectId = 0x090001A0;
        final originalBytes = _buildCrcValidZd2(
          effectId: effectId,
          groupByte: 0x09,
          groupName: 'REVERB',
          name: 'ShimmerPlt',
          version: '1.10',
        );
        final originalSnapshot = Uint8List.fromList(originalBytes);

        // Persist original .ZD2 to disk via FileSystemCustomEffectRepository
        final tempDir = Directory.systemTemp.createTempSync('zd2_remap_test_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final repo = FileSystemCustomEffectRepository.inDirectory(tempDir);
        final parsedOriginal = Zd2Parser.parse(
          originalBytes,
          sourceFilename: 'SHMR_PLT.ZD2',
        );
        expect(parsedOriginal.checksumValid, isTrue);
        expect(parsedOriginal.groupByte, equals(0x09));
        expect(parsedOriginal.groupName, equals('REVERB'));
        expect(parsedOriginal.intEffectId, equals(effectId));

        final entry = CustomEffectEntry.fromParsedZd2(parsedOriginal);
        await repo.upsert(entry, rawBytes: originalBytes);

        // Plan & perform in-memory category-only remap for MS-60B+
        final plan = Zd2CategoryRemapper.planRemap(
          parsedOriginal,
          DeviceFamily.zoomMs60bPlus,
        );
        expect(plan.canRemap, isTrue);
        expect(plan.originalGroupByte, equals(0x09));
        expect(plan.effectiveGroupByte, equals(0x0B));
        expect(plan.targetCategory?.hardwareName, equals('REVERB'));
        expect(plan.targetCategory?.paletteCategory, equals('Reverb'));

        final result = Zd2CategoryRemapper.remapCategoryForDevice(
          originalBytes,
          targetFamily: DeviceFamily.zoomMs60bPlus,
          sourceFilename: 'SHMR_PLT.ZD2',
        );

        expect(result.wasRemapped, isTrue);
        expect(result.originalGroupByte, equals(0x09));
        expect(result.targetGroupByte, equals(0x0B));
        expect(result.targetCategory?.hardwareName, equals('REVERB'));
        expect(result.bytes.length, equals(originalBytes.length));

        // Verify ONLY header CRC32 (0x08..0x0B) and group byte (0x5F) changed.
        // 32-bit Effect ID (0x60..0x63) and all DSP/section/trailer bytes are untouched.
        final changedOffsets = <int>[];
        for (int i = 0; i < originalSnapshot.length; i++) {
          if (result.bytes[i] != originalSnapshot[i]) {
            changedOffsets.add(i);
          }
        }
        expect(
          changedOffsets.every((o) => (o >= 0x08 && o <= 0x0B) || o == 0x5F),
          isTrue,
          reason: 'Unexpected byte offsets modified: $changedOffsets',
        );
        expect(changedOffsets, contains(0x5F));
        expect(result.bytes[0x5F], equals(0x0B));
        expect(
          ByteData.sublistView(result.bytes).getUint32(0x60, Endian.little),
          equals(effectId),
        );

        // Verify valid CRC32 over 0x0C..EOF-16 and clean round-trip parse
        final crcCheck = Zd2Parser.validateChecksum(result.bytes);
        expect(crcCheck.isValid, isTrue);
        expect(crcCheck.matchedRange, equals('0x0C..EOF-16'));

        final roundTrip = Zd2Parser.parse(
          result.bytes,
          sourceFilename: 'SHMR_PLT.ZD2',
        );
        expect(roundTrip.groupByte, equals(0x0B));
        expect(roundTrip.groupName, equals('REVERB'));
        expect(roundTrip.intEffectId, equals(effectId));
        expect(roundTrip.effectId, equals('0x090001A0'));
        expect(roundTrip.checksumValid, isTrue);
        expect(roundTrip.name, equals('ShimmerPlt'));
        expect(roundTrip.version, equals('1.10'));

        // Verify caller's input buffer AND stored .ZD2 file on disk are 100% untouched
        expect(originalBytes, equals(originalSnapshot));
        final onDiskBytes = await repo.loadBinary(
          entry.effectId,
          generationTag: entry.generationTag,
        );
        expect(onDiskBytes, isNotNull);
        expect(onDiskBytes, equals(originalSnapshot));
        expect(onDiskBytes![0x5F], equals(0x09));
      },
    );

    test(
      'maps standard Zoom category names and case-insensitive aliases across MS+ families',
      () {
        // MS-60B+ target category group bytes
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'reverb',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x0B),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'DELAY',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x0A),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'sfx',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x09),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'Modulation',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x06),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'PITCH SHIFT',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x07),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'pitch',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x07),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'SYNTH',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x08),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'BASS AMP',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x05),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'OVERDRIVE',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x03),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'EQ',
            targetFamily: DeviceFamily.zoomMs60bPlus,
          )?.groupByte,
          equals(0x02),
        );

        // MS-50G+ / MS-70CDR+ / MS-200D+ mappings
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'REVERB',
            targetFamily: DeviceFamily.zoomMs50gPlus,
          )?.groupByte,
          equals(0x09),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'DELAY',
            targetFamily: DeviceFamily.zoomMs70cdrPlus,
          )?.groupByte,
          equals(0x08),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'OVERDRIVE',
            targetFamily: DeviceFamily.zoomMs200dPlus,
          )?.groupByte,
          equals(0x02),
        );
        expect(
          Zd2CategoryRemapper.resolveTargetCategory(
            groupName: 'EQ',
            targetFamily: DeviceFamily.zoomMs200dPlus,
          )?.groupByte,
          equals(0x06),
        );
      },
    );

    test(
      'returns original .ZD2 bytes untouched when groupname has no equivalent category on target pedal or already matches',
      () {
        // 1. CABINET has no native category on MS-60B+
        final cabZd2 = _buildCrcValidZd2(
          effectId: 0x05000123,
          groupByte: 0x05,
          groupName: 'CABINET',
          name: 'CAB 4x12',
        );
        final cabResult = Zd2CategoryRemapper.remapCategoryForDevice(
          cabZd2,
          targetFamily: DeviceFamily.zoomMs60bPlus,
          sourceFilename: 'CAB4X12.ZD2',
        );
        expect(cabResult.wasRemapped, isFalse);
        expect(cabResult.targetCategory, isNull);
        expect(identical(cabResult.bytes, cabZd2), isTrue);
        expect(cabResult.bytes[0x5F], equals(0x05));

        // 2. REVERB has no native category on MS-200D+
        final revFor200d = _buildCrcValidZd2(
          effectId: 0x090001A0,
          groupByte: 0x09,
          groupName: 'REVERB',
          name: 'ShimmerPlt',
        );
        final rev200dResult = Zd2CategoryRemapper.remapCategoryForDevice(
          revFor200d,
          targetFamily: DeviceFamily.zoomMs200dPlus,
          sourceFilename: 'SHMR_PLT.ZD2',
        );
        expect(rev200dResult.wasRemapped, isFalse);
        expect(rev200dResult.targetCategory, isNull);
        expect(identical(rev200dResult.bytes, revFor200d), isTrue);

        // 3. Unknown custom groupName falls back untouched
        final unknownGroupZd2 = _buildCrcValidZd2(
          effectId: 0x09000999,
          groupByte: 0x09,
          groupName: 'EXOTIC_FX',
          name: 'EXOTIC',
        );
        final unknownResult = Zd2CategoryRemapper.remapCategoryForDevice(
          unknownGroupZd2,
          targetFamily: DeviceFamily.zoomMs60bPlus,
        );
        expect(unknownResult.wasRemapped, isFalse);
        expect(unknownResult.targetCategory, isNull);
        expect(identical(unknownResult.bytes, unknownGroupZd2), isTrue);

        // 4. Group byte already matches target category -> untouched no-op
        final alreadyMatched = _buildCrcValidZd2(
          effectId: 0x06000050,
          groupByte: 0x06,
          groupName: 'MODULATION',
          name: 'AnalogCho',
        );
        final matchResult = Zd2CategoryRemapper.remapCategoryForDevice(
          alreadyMatched,
          targetFamily: DeviceFamily.zoomMs60bPlus,
        );
        expect(matchResult.wasRemapped, isFalse);
        expect(matchResult.targetCategory?.groupByte, equals(0x06));
        expect(identical(matchResult.bytes, alreadyMatched), isTrue);
      },
    );
  });
}

