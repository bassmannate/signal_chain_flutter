import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/zd2/flst_seq_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_category_remapper.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zem_effect_database.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

import 'flst_seq_parser_test.dart';
import 'zd2_parser_test.dart';

Uint8List _buildCrcValidZd2({
  required int effectId,
  required int groupByte,
  required String groupName,
  String name = 'Comp',
  int targetMask = 0x00000090,
  String version = '1.10',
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
          List<int>.generate(256, (i) => (i * 23 + 11) & 0xFF),
        ),
      ),
      (
        tag: 'INFO',
        payload: buildInfoPayload(32.4),
      ),
    ],
    trailer: include16ByteTrailer
        ? List<int>.generate(16, (i) => 0xB0 + i)
        : const [],
  );
  final crc = Zd2Parser.calculatePayloadChecksum(
    raw,
    exclude16ByteTrailer: include16ByteTrailer,
  );
  ByteData.sublistView(raw).setUint32(0x08, crc, Endian.little);
  return raw;
}

void main() {
  late ZemEffectDatabase db;

  setUpAll(() {
    final jsonFile = File('assets/data/zem_effects_zd2.json');
    expect(jsonFile.existsSync(), isTrue);
    db = ZemEffectDatabase.fromJsonString(jsonFile.readAsStringSync());
  });

  group('Zd2Parser MS Plus 0x0C targetMask recognition', () {
    test('recognizes both 0x90000000 (0x00000090 LE) and 0xA0000000 (0x000000A0 LE) as zoomMsPlus', () {
      final bytes90 = _buildCrcValidZd2(
        effectId: 0x01000010,
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        targetMask: 0x00000090,
      );
      final parsed90 = Zd2Parser.parse(bytes90, sourceFilename: 'COMP.ZD2');
      expect(parsed90.targetMask, equals(0x00000090));
      expect(parsed90.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(parsed90.checksumValid, isTrue);

      final bytesA0 = _buildCrcValidZd2(
        effectId: 0x01000030,
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        targetMask: 0x000000A0,
      );
      final parsedA0 = Zd2Parser.parse(bytesA0, sourceFilename: 'OPTCOMP.ZD2');
      expect(parsedA0.targetMask, equals(0x000000A0));
      expect(parsedA0.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(parsedA0.checksumValid, isTrue);

      expect(Zd2HeaderPatcher.isMsPlusTargetMask(0x00000090), isTrue);
      expect(Zd2HeaderPatcher.isMsPlusTargetMask(0x000000A0), isTrue);
      expect(Zd2HeaderPatcher.isMsPlusTargetMask(0x00000007), isFalse);
    });
  });

  group('Zd2HeaderPatcher rc cross-pedal 0x0C + 0x5F + 0x60 patching', () {
    test('patches rc cross-pedal .ZD2 (0x07000000 -> 0x90000000, Types ZD2 0x5F, valid CRC32, original unmodified)', () {
      // BitCrush v1.00 (Zoom Four: 0x07000000, 0x07000060, group 0x07 SFX)
      // On MS-60B+: rc, A (0x07FE00F0), Types ZD2 SFX -> 0x09.
      final originalBytes = _buildCrcValidZd2(
        effectId: 0x07000060,
        groupByte: 0x07,
        groupName: 'SFX',
        name: 'BitCrush',
        targetMask: 0x00000007, // 0x07000000 BE
        version: '1.00',
        include16ByteTrailer: true,
      );
      final snapshot = Uint8List.fromList(originalBytes);

      final result = Zd2HeaderPatcher.patchForDevice(
        originalBytes,
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'BITCRUSH.ZD2',
      );

      expect(result.plan.compatibility, equals(ZemCompatibilityFlag.remap0xC));
      expect(result.plan.compatibility.requires0xCPatch, isTrue);
      expect(result.plan.isIncompatible, isFalse);
      expect(result.plan.willPatchTargetMask, isTrue);
      expect(result.plan.willPatchGroupByte, isTrue);
      expect(result.plan.willPatchEffectId, isTrue);
      expect(result.plan.groupResolvedFromZem, isTrue);

      expect(result.wasPatched, isTrue);
      expect(result.patchedTargetMask, isTrue);
      expect(result.patchedGroupByte, isTrue);
      expect(result.patchedEffectId, isTrue);

      // Verify raw header bytes at 0x0C..0x10 are [0x90, 0x00, 0x00, 0x00] (0x90000000 BE)
      expect(result.bytes.sublist(0x0C, 0x10), equals([0x90, 0x00, 0x00, 0x00]));
      expect(result.bytes[0x5F], equals(0x09));
      expect(
        ByteData.sublistView(result.bytes).getUint32(0x60, Endian.little),
        equals(0x07FE00F0),
      );

      // Re-parsed effect validates CRC32, generation, 0x0C, 0x5F, and 0x60
      final reparsed = Zd2Parser.parse(
        result.bytes,
        sourceFilename: 'BITCRUSH.ZD2',
      );
      expect(reparsed.checksumValid, isTrue);
      expect(reparsed.targetMask, equals(0x00000090));
      expect(reparsed.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(reparsed.groupByte, equals(0x09));
      expect(reparsed.intEffectId, equals(0x07FE00F0));

      final crcCheck = Zd2Parser.validateChecksum(result.bytes);
      expect(crcCheck.isValid, isTrue);
      expect(crcCheck.matchedRange, equals('0x0C..EOF-16'));

      // Original Uint8List buffer must never be mutated
      expect(originalBytes, equals(snapshot));
    });

    test('patches rc OptComp v1.50 to 0xA0000000 on MS-60B+ (0xA0 sibling stock) vs 0x90000000 on MS-50G+', () {
      final originalBytes = _buildCrcValidZd2(
        effectId: 0x01000080,
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        name: 'OptComp',
        targetMask: 0x00000007,
        version: '1.50',
        include16ByteTrailer: false, // trailer-less CRC range 0x0C..EOF
      );

      final ms60bResult = Zd2HeaderPatcher.patchForDevice(
        originalBytes,
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'OPTCOMP.ZD2',
      );
      expect(ms60bResult.bytes.sublist(0x0C, 0x10), equals([0xA0, 0x00, 0x00, 0x00]));
      expect(ms60bResult.parsedEffect.targetMask, equals(0x000000A0));
      expect(ms60bResult.parsedEffect.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(ms60bResult.parsedEffect.checksumValid, isTrue);
      expect(
        Zd2Parser.validateChecksum(ms60bResult.bytes).matchedRange,
        equals('0x0C..EOF'),
      );

      final ms50gResult = Zd2HeaderPatcher.patchForDevice(
        originalBytes,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        sourceFilename: 'OPTCOMP.ZD2',
      );
      expect(ms50gResult.bytes.sublist(0x0C, 0x10), equals([0x90, 0x00, 0x00, 0x00]));
      expect(ms50gResult.parsedEffect.targetMask, equals(0x00000090));
      expect(ms50gResult.parsedEffect.generation, equals(DeviceGeneration.zoomMsPlus));
      expect(ms50gResult.parsedEffect.checksumValid, isTrue);
    });

    test('resolves PITCH SHIFT via ZEM Types ZD2 to 0x07 on MS-60B+ vs 0x06 on MS-50G+/MS-70CDR+', () {
      final octaveBytes = _buildCrcValidZd2(
        effectId: 0x07000010,
        groupByte: 0x07,
        groupName: 'PITCH SHIF', // truncated 10-char ZDLF header label
        name: 'BaOctaver',
        targetMask: 0x000000A0,
        version: '1.10',
      );

      final ms60bPlan = Zd2HeaderPatcher.planRemap(
        parsed: Zd2Parser.parse(octaveBytes, sourceFilename: 'B_OCTAVE.ZD2'),
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'B_OCTAVE.ZD2',
      );
      expect(ms60bPlan.groupResolvedFromZem, isTrue);
      expect(ms60bPlan.targetGroupByte, equals(0x07));
      expect(ms60bPlan.willPatchGroupByte, isFalse);

      final ms50gResult = Zd2HeaderPatcher.patchForDevice(
        octaveBytes,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        sourceFilename: 'B_OCTAVE.ZD2',
      );
      expect(ms50gResult.plan.groupResolvedFromZem, isTrue);
      expect(ms50gResult.plan.targetGroupByte, equals(0x06));
      expect(ms50gResult.patchedGroupByte, isTrue);
      expect(ms50gResult.parsedEffect.groupByte, equals(0x06));
      expect(ms50gResult.parsedEffect.checksumValid, isTrue);

      final ms70cdrResult = Zd2HeaderPatcher.patchForDevice(
        octaveBytes,
        targetFamily: DeviceFamily.zoomMs70cdrPlus,
        zemDatabase: db,
        sourceFilename: 'B_OCTAVE.ZD2',
      );
      expect(ms70cdrResult.plan.targetGroupByte, equals(0x06));
      expect(ms70cdrResult.parsedEffect.groupByte, equals(0x06));
      expect(ms70cdrResult.parsedEffect.checksumValid, isTrue);
    });
  });

  group('Zd2HeaderPatcher O vs A index selection & collision resolution', () {
    test('Comp v1.10 selects A (0x01FE0011) on MS-60B+ vs O (0x01000010) on MS-50G+, with caller overrides', () {
      final comp110Bytes = _buildCrcValidZd2(
        effectId: 0x01000010,
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        name: 'Comp',
        targetMask: 0x00000090,
        version: '1.10',
      );
      final parsed = Zd2Parser.parse(comp110Bytes, sourceFilename: 'COMP.ZD2');

      // On MS-60B+: default choice is A -> 0x01FE0011
      final ms60bResult = Zd2HeaderPatcher.patchForDevice(
        comp110Bytes,
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'COMP.ZD2',
      );
      expect(ms60bResult.plan.defaultIndexChoice, equals(ZemIndexChoice.alternative));
      expect(ms60bResult.plan.selectedIndexChoice, equals(ZemIndexChoice.alternative));
      expect(ms60bResult.plan.targetEffectId, equals(0x01FE0011));
      expect(ms60bResult.patchedEffectId, isTrue);
      expect(ms60bResult.parsedEffect.intEffectId, equals(0x01FE0011));
      expect(ms60bResult.parsedEffect.checksumValid, isTrue);

      // On MS-50G+: default choice is O -> 0x01000010 (no patch needed!)
      final ms50gResult = Zd2HeaderPatcher.patchForDevice(
        comp110Bytes,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        sourceFilename: 'COMP.ZD2',
      );
      expect(ms50gResult.plan.defaultIndexChoice, equals(ZemIndexChoice.original));
      expect(ms50gResult.plan.selectedIndexChoice, equals(ZemIndexChoice.original));
      expect(ms50gResult.plan.targetEffectId, equals(0x01000010));
      expect(ms50gResult.wasPatched, isFalse);
      expect(identical(ms50gResult.bytes, comp110Bytes), isTrue);

      // Explicit caller override: forceOriginalIndex on MS-60B+ keeps 0x01000010
      final forceOrig = Zd2HeaderPatcher.planRemap(
        parsed: parsed,
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'COMP.ZD2',
        forceOriginalIndex: true,
      );
      expect(forceOrig.selectedIndexChoice, equals(ZemIndexChoice.original));
      expect(forceOrig.targetEffectId, equals(0x01000010));
      expect(forceOrig.willPatchEffectId, isFalse);

      // Explicit caller override: forceAlternativeIndex on MS-50G+ selects 0x01FE0011
      final forceAlt = Zd2HeaderPatcher.planRemap(
        parsed: parsed,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        sourceFilename: 'COMP.ZD2',
        forceAlternativeIndex: true,
      );
      expect(forceAlt.selectedIndexChoice, equals(ZemIndexChoice.alternative));
      expect(forceAlt.targetEffectId, equals(0x01FE0011));
      expect(forceAlt.willPatchEffectId, isTrue);

      // Passing both overrides throws ArgumentError
      expect(
        () => Zd2HeaderPatcher.planRemap(
          parsed: parsed,
          targetFamily: DeviceFamily.zoomMs60bPlus,
          zemDatabase: db,
          forceOriginalIndex: true,
          forceAlternativeIndex: true,
        ),
        throwsArgumentError,
      );
    });

    test('automatically resolves FLST_SEQ.ZT2 ID collision by switching O -> A, and flags collision when both O and A are occupied', () {
      // BitCrush v1.00 (0x90000000, 0x07000050, alt 0x07FE00F1):
      // On MS-50G+, default indexSelection is O (0x07000050).
      final bitcrushBytes = _buildCrcValidZd2(
        effectId: 0x07000050,
        groupByte: 0x07,
        groupName: 'SFX',
        name: 'BitCrush',
        targetMask: 0x00000090,
        version: '1.00',
      );
      final parsed = Zd2Parser.parse(
        bitcrushBytes,
        sourceFilename: 'BITCRUSH.ZD2',
      );

      // Case 1: O (0x07000050) occupied by OTHER.ZD2, A (0x07FE00F1) is free -> switches to A
      final flstOrigOccupied = FlstSeqDocument.parse(
        buildSyntheticFlstSeq(
          deviceName: 'MS-50G+',
          groups: const [
            (
              groupByte: 0x07,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'OTHER.ZD2',
                  version: '1.00',
                  effectId: 0x07000050,
                  installed: true,
                ),
              ],
            ),
          ],
        ),
      );

      final resolvedPlan = Zd2HeaderPatcher.planRemap(
        parsed: parsed,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        flstDocument: flstOrigOccupied,
        sourceFilename: 'BITCRUSH.ZD2',
      );
      expect(resolvedPlan.defaultIndexChoice, equals(ZemIndexChoice.original));
      expect(resolvedPlan.selectedIndexChoice, equals(ZemIndexChoice.alternative));
      expect(resolvedPlan.targetEffectId, equals(0x07FE00F1));
      expect(resolvedPlan.collisionResolvedWithAltIndex, isTrue);
      expect(resolvedPlan.hasUnresolvedIdCollision, isFalse);
      expect(resolvedPlan.collidingEntry?.filename, equals('OTHER.ZD2'));

      final patched = Zd2HeaderPatcher.applyPlan(bitcrushBytes, resolvedPlan);
      expect(patched.patchedEffectId, isTrue);
      expect(patched.parsedEffect.intEffectId, equals(0x07FE00F1));
      expect(patched.parsedEffect.checksumValid, isTrue);

      // Case 2: Both O (0x07000050) and A (0x07FE00F1) are occupied -> collision remains unresolved
      final flstBothOccupied = FlstSeqDocument.parse(
        buildSyntheticFlstSeq(
          deviceName: 'MS-50G+',
          groups: const [
            (
              groupByte: 0x07,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'OTHER.ZD2',
                  version: '1.00',
                  effectId: 0x07000050,
                  installed: true,
                ),
                (
                  filename: 'TAKEN_A.ZD2',
                  version: '1.00',
                  effectId: 0x07FE00F1,
                  installed: true,
                ),
              ],
            ),
          ],
        ),
      );

      final unresolvedPlan = Zd2HeaderPatcher.planRemap(
        parsed: parsed,
        targetFamily: DeviceFamily.zoomMs50gPlus,
        zemDatabase: db,
        flstDocument: flstBothOccupied,
        sourceFilename: 'BITCRUSH.ZD2',
      );
      expect(unresolvedPlan.collisionResolvedWithAltIndex, isFalse);
      expect(unresolvedPlan.hasUnresolvedIdCollision, isTrue);
      expect(unresolvedPlan.targetEffectId, equals(0x07000050));
    });

    test('exposes incompatible (n) and priority 255 for OPTCMP88.ZD2 on MS-60B+', () {
      final optCmp88Bytes = _buildCrcValidZd2(
        effectId: 0x01090080,
        groupByte: 0x01,
        groupName: 'DYNAMICS',
        name: 'OptComp',
        targetMask: 0x00000008,
        version: '1.00',
      );
      final parsed = Zd2Parser.parse(
        optCmp88Bytes,
        sourceFilename: 'OPTCMP88.ZD2',
      );

      final plan = Zd2HeaderPatcher.planRemap(
        parsed: parsed,
        targetFamily: DeviceFamily.zoomMs60bPlus,
        zemDatabase: db,
        sourceFilename: 'OPTCMP88.ZD2',
      );
      expect(plan.compatibility, equals(ZemCompatibilityFlag.incompatible));
      expect(plan.priority, equals(ZemEffectVariant.unavailablePriority));
      expect(plan.isUnavailableByPriority, isTrue);
      expect(plan.isIncompatible, isTrue);
      expect(plan.isInstallable, isFalse);
    });
  });
}

