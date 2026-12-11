import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_catalog.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zem_effect_database.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

ParsedZd2Effect _makeParsedZd2({
  required int intEffectId,
  required int targetMask,
  String? version,
  String? sourceFilename,
  String name = 'Test',
  String groupName = 'DYNAMICS',
  int groupByte = 0x01,
}) {
  final hexId =
      '0x${(intEffectId & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}';
  return ParsedZd2Effect(
    effectId: hexId,
    intEffectId: intEffectId & 0xFFFFFFFF,
    name: name,
    groupName: groupName,
    groupByte: groupByte,
    checksum: 0,
    targetMask: targetMask & 0xFFFFFFFF,
    version: version,
    sourceFilename: sourceFilename,
  );
}

void main() {
  late ZemEffectDatabase db;

  setUpAll(() {
    final jsonFile = File('assets/data/zem_effects_zd2.json');
    expect(
      jsonFile.existsSync(),
      isTrue,
      reason: 'Bundled assets/data/zem_effects_zd2.json must exist',
    );
    db = ZemEffectDatabase.fromJsonString(jsonFile.readAsStringSync());
  });

  group('ZemEffectDatabase bundled JSON ingestion', () {
    test('parses all 870 variants and 22 device type mappings cleanly', () {
      expect(db.schemaVersion, equals(1));
      expect(db.source, equals('zem_effects.xlsx'));
      expect(db.variants.length, equals(870));
      expect(db.typeMappings.length, equals(22));
      expect(db.byAltIndex.length, equals(870));
      expect(db.byTypeInDevice.length, equals(22));
    });

    test('forward-fills zemNo across grouped multi-variant rows', () {
      final compVariants = db.byZemNo[1];
      expect(compVariants, isNotNull);
      expect(compVariants!.length, equals(2));
      expect(compVariants.every((v) => v.name == 'Comp'), isTrue);

      final optCompVariants = db.byZemNo[4];
      expect(optCompVariants, isNotNull);
      expect(optCompVariants!.length, equals(4));
      expect(optCompVariants.every((v) => v.name == 'OptComp'), isTrue);
    });
  });

  group('Multi-variant disambiguation', () {
    test('disambiguates Comp v1.40 (Four) vs v1.10 (MS+) by targetMask and version', () {
      final byFileIdx = db.byFileAndIndex[
          ZemEffectDatabase.fileAndIndexKey('COMP.ZD2', 0x01000010)];
      expect(byFileIdx, isNotNull);
      expect(byFileIdx!.length, equals(2));

      // Comp v1.40: ZEM 0xC index = 0x07000000 -> raw bytes 07 00 00 00 -> u32le 0x00000007
      final parsedFour = _makeParsedZd2(
        intEffectId: 0x01000010,
        targetMask: 0x00000007,
        version: '1.40',
        sourceFilename: 'COMP.ZD2',
      );
      final resolvedFour = db.resolveVariant(parsedFour);
      expect(resolvedFour, isNotNull);
      expect(resolvedFour!.version, equals('1.40'));
      expect(resolvedFour.index0xC, equals(0x07000000));
      expect(resolvedFour.targetMaskLe, equals(0x00000007));
      expect(resolvedFour.altIndex, equals(0x01FE0010));
      expect(
        resolvedFour.compatibilityFor(ZemPedalTarget.ms60bp),
        equals(ZemCompatibilityFlag.remap0xC),
      );
      expect(
        resolvedFour.compatibilityFor(ZemPedalTarget.g1Four),
        equals(ZemCompatibilityFlag.stock),
      );

      // Comp v1.10: ZEM 0xC index = 0x90000000 -> raw bytes 90 00 00 00 -> u32le 0x00000090
      final parsedMsPlus = _makeParsedZd2(
        intEffectId: 0x01000010,
        targetMask: 0x00000090,
        version: '1.10',
        sourceFilename: 'COMP.ZD2',
      );
      final resolvedMsPlus = db.resolveVariant(parsedMsPlus);
      expect(resolvedMsPlus, isNotNull);
      expect(resolvedMsPlus!.version, equals('1.10'));
      expect(resolvedMsPlus.index0xC, equals(0x90000000));
      expect(resolvedMsPlus.targetMaskLe, equals(0x00000090));
      expect(resolvedMsPlus.altIndex, equals(0x01FE0011));
      expect(
        resolvedMsPlus.compatibilityFor(ZemPedalTarget.ms50gp),
        equals(ZemCompatibilityFlag.stock),
      );
      expect(
        resolvedMsPlus.compatibilityFor(ZemPedalTarget.ms60bp),
        equals(ZemCompatibilityFlag.compatible),
      );
    });

    test('resolves all 4 OptComp variants including OPTCMP88.ZD2', () {
      final optCompVariants = db.byZemNo[4]!;
      expect(optCompVariants.length, equals(4));

      // Variant 1: OPTCOMP.ZD2 (Four/Gn, 0x01000080, 0x07000000, v1.50)
      final vFour = db.resolveVariant(
        _makeParsedZd2(
          intEffectId: 0x01000080,
          targetMask: 0x00000007,
          version: '1.50',
          sourceFilename: 'OPTCOMP.ZD2',
        ),
      );
      expect(vFour, isNotNull);
      expect(vFour!.altIndex, equals(0x01FE0040));
      expect(vFour.fileInDevice, equals('OPTCOMP.ZD2'));

      // Variant 2: OPTCMP88.ZD2 (B6/G6/G11, 0x01090080, 0x08000000, v1.00)
      final v88 = db.resolveVariant(
        _makeParsedZd2(
          intEffectId: 0x01090080,
          targetMask: 0x00000008,
          version: '1.00',
          sourceFilename: 'OPTCMP88.ZD2',
        ),
      );
      expect(v88, isNotNull);
      expect(v88!.altIndex, equals(0x01FE0041));
      expect(v88.fileInDevice, equals('OPTCMP88.ZD2'));
      expect(v88.index0xC, equals(0x08000000));
      expect(v88.targetMaskLe, equals(0x00000008));

      // Variant 3: OPTCOMP.ZD2 (MS-60B+ stock, 0x01000030, 0xA0000000, v1.10)
      final vMs60b = db.resolveVariant(
        _makeParsedZd2(
          intEffectId: 0x01000030,
          targetMask: 0x000000A0,
          version: '1.10',
          sourceFilename: 'OPTCOMP.ZD2',
        ),
      );
      expect(vMs60b, isNotNull);
      expect(vMs60b!.altIndex, equals(0x01FE0042));
      expect(
        vMs60b.compatibilityFor(ZemPedalTarget.ms60bp),
        equals(ZemCompatibilityFlag.stock),
      );

      // Variant 4: OPTCOMP.ZD2 (MS-50G+/MS-70CDR+ stock, 0x01000040, 0x90000000, v1.10)
      final vMs50g = db.resolveVariant(
        _makeParsedZd2(
          intEffectId: 0x01000040,
          targetMask: 0x00000090,
          version: '1.10',
          sourceFilename: 'OPTCOMP.ZD2',
        ),
      );
      expect(vMs50g, isNotNull);
      expect(vMs50g!.altIndex, equals(0x01FE0043));
      expect(
        vMs50g.compatibilityFor(ZemPedalTarget.ms50gp),
        equals(ZemCompatibilityFlag.stock),
      );
    });
  });

  group('Per-pedal O vs A index selection and priority unavailability', () {
    test('selects O vs A per pedal for Comp v1.40 and v1.10', () {
      final comp140 = db.byAltIndex[0x01FE0010]!;
      expect(
        comp140.indexSelectionFor(ZemPedalTarget.ms50gp),
        equals(ZemIndexChoice.alternative),
      );
      expect(
        comp140.indexSelectionFor(ZemPedalTarget.ms60bp),
        equals(ZemIndexChoice.alternative),
      );
      expect(
        comp140.indexSelectionFor(ZemPedalTarget.g1Four),
        equals(ZemIndexChoice.original),
      );
      expect(
        comp140.recommendedEffectIdFor(ZemPedalTarget.ms60bp),
        equals(0x01FE0010),
      );
      expect(
        comp140.recommendedEffectIdFor(ZemPedalTarget.g1Four),
        equals(0x01000010),
      );

      final comp110 = db.byAltIndex[0x01FE0011]!;
      expect(
        comp110.indexSelectionFor(ZemPedalTarget.ms50gp),
        equals(ZemIndexChoice.original),
      );
      expect(
        comp110.indexSelectionFor(ZemPedalTarget.ms60bp),
        equals(ZemIndexChoice.alternative),
      );
      expect(
        comp110.indexSelectionFor(ZemPedalTarget.ms70cdrp),
        equals(ZemIndexChoice.original),
      );
      expect(
        comp110.recommendedEffectIdFor(ZemPedalTarget.ms50gp),
        equals(0x01000010),
      );
      expect(
        comp110.recommendedEffectIdFor(ZemPedalTarget.ms60bp),
        equals(0x01FE0011),
      );
    });

    test('treats priority 255 as unavailable (OPTCMP88.ZD2 on MS+ series)', () {
      final optCmp88 = db.byAltIndex[0x01FE0041]!;
      expect(optCmp88.fileInDevice, equals('OPTCMP88.ZD2'));

      for (final pedal in const [
        ZemPedalTarget.ms50gp,
        ZemPedalTarget.ms60bp,
        ZemPedalTarget.ms70cdrp,
      ]) {
        expect(
          optCmp88.priorityFor(pedal),
          equals(ZemEffectVariant.unavailablePriority),
        );
        expect(optCmp88.isUnavailableByPriorityFor(pedal), isTrue);
        expect(
          optCmp88.compatibilityFor(pedal),
          equals(ZemCompatibilityFlag.incompatible),
        );
        expect(optCmp88.compatibilityFor(pedal).isInstallable, isFalse);
      }

      // Upstream 'pprc' typo on G1 Four / B1 Four normalized to likelyRemap0xC
      expect(
        optCmp88.compatibilityFor(ZemPedalTarget.g1Four),
        equals(ZemCompatibilityFlag.likelyRemap0xC),
      );
      expect(
        optCmp88.compatibilityFor(ZemPedalTarget.g1Four).requires0xCPatch,
        isTrue,
      );
      expect(
        optCmp88.compatibilityFor(ZemPedalTarget.g1Four).isLikelyOnly,
        isTrue,
      );
    });
  });

  group('Types ZD2 group byte resolution', () {
    test('resolves PITCH SHIFT to 0x07 on MS-60B+ vs 0x06 on MS-50G+/MS-70CDR+', () {
      expect(
        db.resolveGroupByte('PITCH SHIFT', ZemPedalTarget.ms60bp),
        equals(0x07),
      );
      expect(
        db.resolveGroupByte('PITCH SHIFT', ZemPedalTarget.ms50gp),
        equals(0x06),
      );
      expect(
        db.resolveGroupByte('PITCH SHIFT', ZemPedalTarget.ms70cdrp),
        equals(0x06),
      );
      // Case-insensitive & trimmed
      expect(
        db.resolveGroupByte('  pitch shift  ', ZemPedalTarget.ms60bp),
        equals(0x07),
      );
      // Unmapped on MS-200D+ / MS-80IR+
      expect(
        db.resolveGroupByte('PITCH SHIFT', ZemPedalTarget.ms200dp),
        isNull,
      );
    });

    test('resolves REVERB and OVERDRIVE across MS+ family including MS-200D+ and MS-80IR+', () {
      expect(db.resolveGroupByte('REVERB', ZemPedalTarget.ms60bp), equals(0x0B));
      expect(db.resolveGroupByte('REVERB', ZemPedalTarget.ms50gp), equals(0x09));
      expect(db.resolveGroupByte('REVERB', ZemPedalTarget.ms70cdrp), equals(0x09));
      expect(db.resolveGroupByte('REVERB', ZemPedalTarget.ms200dp), equals(0x06));
      expect(db.resolveGroupByte('REVERB', ZemPedalTarget.ms80irp), equals(0x0F));

      expect(db.resolveGroupByte('OVERDRIVE', ZemPedalTarget.ms200dp), equals(0x02));
      expect(db.resolveGroupByte('NONEXISTENT_TYPE', ZemPedalTarget.ms60bp), isNull);
    });
  });

  group('Reverse altIndex lookup, pre-download lookup, and model helpers', () {
    test('reverse-resolves already-patched .ZD2 carrying an altIndex', () {
      final patched = _makeParsedZd2(
        intEffectId: 0x01FE0011,
        targetMask: 0x00000090,
        version: '1.10',
        sourceFilename: 'COMP.ZD2',
      );
      final resolved = db.resolveVariant(patched);
      expect(resolved, isNotNull);
      expect(resolved!.name, equals('Comp'));
      expect(resolved.index, equals(0x01000010));
      expect(resolved.altIndex, equals(0x01FE0011));
    });

    test('resolves pre-download by stem and optional effectId / preferredPedal', () {
      final byStemAndId = db.resolvePreDownload(
        stemOrFile: 'OPTCOMP',
        effectId: 0x01000030,
      );
      expect(byStemAndId, isNotNull);
      expect(byStemAndId!.altIndex, equals(0x01FE0042));

      // Without effectId, preferredPedal selects highest-priority (lowest numeric) variant
      final compForMs50g = db.resolvePreDownload(
        stemOrFile: 'comp',
        preferredPedal: ZemPedalTarget.ms50gp,
      );
      expect(compForMs50g, isNotNull);
      expect(compForMs50g!.version, equals('1.10'));
      expect(compForMs50g.priorityFor(ZemPedalTarget.ms50gp), equals(50));

      final compForG1Four = db.resolvePreDownload(
        stemOrFile: 'COMP.ZIP',
        preferredPedal: ZemPedalTarget.g1Four,
      );
      expect(compForG1Four, isNotNull);
      expect(compForG1Four!.version, equals('1.40'));
      expect(compForG1Four.priorityFor(ZemPedalTarget.g1Four), equals(50));
    });

    test('maps DeviceFamily and HglArchiveTarget to ZemPedalTarget', () {
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomMs50gPlus),
        equals(ZemPedalTarget.ms50gp),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomMs60bPlus),
        equals(ZemPedalTarget.ms60bp),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomMs70cdrPlus),
        equals(ZemPedalTarget.ms70cdrp),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomMs200dPlus),
        equals(ZemPedalTarget.ms200dp),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomG1Four),
        equals(ZemPedalTarget.g1Four),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.zoomB1xFour),
        equals(ZemPedalTarget.b1xFour),
      );
      expect(
        ZemPedalTarget.fromDeviceFamily(DeviceFamily.line6BassPodPro),
        isNull,
      );

      expect(
        ZemPedalTarget.fromHglTarget(HglArchiveTarget.ms60bPlus),
        equals(ZemPedalTarget.ms60bp),
      );
      expect(
        ZemPedalTarget.fromHglTarget(HglArchiveTarget.ms80irPlus),
        equals(ZemPedalTarget.ms80irp),
      );
    });

    test('ZemCompatibilityFlag getters classify all raw flags accurately', () {
      expect(ZemCompatibilityFlag.fromRaw('✔'), equals(ZemCompatibilityFlag.stock));
      expect(ZemCompatibilityFlag.stock.isInstallable, isTrue);
      expect(ZemCompatibilityFlag.stock.requires0xCPatch, isFalse);
      expect(ZemCompatibilityFlag.stock.isLikelyOnly, isFalse);

      expect(ZemCompatibilityFlag.fromRaw('rc'), equals(ZemCompatibilityFlag.remap0xC));
      expect(ZemCompatibilityFlag.remap0xC.isInstallable, isTrue);
      expect(ZemCompatibilityFlag.remap0xC.requires0xCPatch, isTrue);
      expect(ZemCompatibilityFlag.remap0xC.isLikelyOnly, isFalse);

      expect(ZemCompatibilityFlag.fromRaw('pprc'), equals(ZemCompatibilityFlag.likelyRemap0xC));
      expect(ZemCompatibilityFlag.likelyRemap0xC.isInstallable, isTrue);
      expect(ZemCompatibilityFlag.likelyRemap0xC.requires0xCPatch, isTrue);
      expect(ZemCompatibilityFlag.likelyRemap0xC.isLikelyOnly, isTrue);

      expect(ZemCompatibilityFlag.fromRaw('n'), equals(ZemCompatibilityFlag.incompatible));
      expect(ZemCompatibilityFlag.incompatible.isInstallable, isFalse);

      expect(ZemCompatibilityFlag.fromRaw(''), equals(ZemCompatibilityFlag.unknown));
      expect(ZemCompatibilityFlag.unknown.isInstallable, isFalse);

      for (final flag in ZemCompatibilityFlag.values) {
        expect(flag.label, isNotEmpty);
        expect(flag.explanation, isNotEmpty);
      }
    });
  });
}

