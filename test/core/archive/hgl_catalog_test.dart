import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_catalog.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

void main() {
  group('HglArchiveTarget', () {
    test('defines refined Zoom MS+ archive presets with MS-200D+ and without MS-90LP+', () {
      expect(HglArchiveTarget.defaultBaseUrl,
          equals('https://www.zoom.co.jp/archive/GUITAR_LAB/'));

      final byDisplay = {
        for (final t in HglArchiveTarget.presets) t.displayName: t.directoryName,
      };
      expect(byDisplay, equals({
        'MS-60B+': 'HGL_for_MS60B_Plus',
        'MS-50G+': 'HGL_for_MS50G_Plus',
        'MS-70CDR+': 'HGL_for_MS70CDR_Plus',
        'MS-200D+': 'HGL_for_MS200D_Plus',
        'MS-80IR+': 'HGL_for_MS80IR_Plus',
      }));
      expect(byDisplay.containsKey('MS-90LP+'), isFalse);

      expect(
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.zoomMs60bPlus),
        equals(HglArchiveTarget.ms60bPlus),
      );
      expect(
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.zoomMs50gPlus),
        equals(HglArchiveTarget.ms50gPlus),
      );
      expect(
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.zoomMs70cdrPlus),
        equals(HglArchiveTarget.ms70cdrPlus),
      );
      expect(
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.zoomMs200dPlus),
        equals(HglArchiveTarget.ms200dPlus),
      );
      expect(
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.line6BassPodPro),
        isNull,
      );

      expect(
        HglArchiveTarget.fromName('ms-80ir+'),
        equals(HglArchiveTarget.ms80irPlus),
      );
      expect(
        HglArchiveTarget.fromName('HGL_for_MS200D_Plus'),
        equals(HglArchiveTarget.ms200dPlus),
      );
      expect(HglArchiveTarget.fromName('MS-90LP+'), isNull);
      expect(HglArchiveTarget.fromName('HGL_for_MS90LP_Plus'), isNull);
    });

    test('builds archive URIs cleanly with default and injectable base URLs (with or without trailing slash)', () {
      expect(
        HglArchiveTarget.ms60bPlus.catalogIndexUri().toString(),
        equals(
          'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/HGL_AllZDL.lst',
        ),
      );
      expect(
        HglArchiveTarget.ms60bPlus.zd2ZipUri('SHMR_PLT').toString(),
        equals(
          'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/SHMR_PLT.ZIP',
        ),
      );
      expect(
        HglArchiveTarget.ms60bPlus.zicZipLowerUri('SHMR_PLT').toString(),
        equals(
          'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/SHMR_PLT.zip',
        ),
      );
      expect(
        HglArchiveTarget.ms60bPlus.zicZipUpperUri('SHMR_PLT').toString(),
        equals(
          'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/SHMR_PLT.ZIP',
        ),
      );

      final customBaseNoSlash = Uri.parse('http://localhost:8080/mirror/GUITAR_LAB');
      final customBaseWithSlash = Uri.parse('http://localhost:8080/mirror/GUITAR_LAB/');

      expect(
        HglArchiveTarget.ms50gPlus.catalogIndexUri(baseUri: customBaseNoSlash).toString(),
        equals('http://localhost:8080/mirror/GUITAR_LAB/HGL_for_MS50G_Plus/HGL_AllZDL.lst'),
      );
      expect(
        HglArchiveTarget.ms50gPlus.catalogIndexUri(baseUri: customBaseWithSlash).toString(),
        equals('http://localhost:8080/mirror/GUITAR_LAB/HGL_for_MS50G_Plus/HGL_AllZDL.lst'),
      );
    });

    test('rejects unsafe path traversal stems when building URIs', () {
      expect(
        () => HglArchiveTarget.ms60bPlus.zd2ZipUri('../EVIL'),
        throwsArgumentError,
      );
      expect(
        () => HglArchiveTarget.ms60bPlus.zicZipLowerUri('sub/dir'),
        throwsArgumentError,
      );
      expect(
        () => HglArchiveTarget.ms60bPlus.zicZipUpperUri('   '),
        throwsArgumentError,
      );
    });
  });

  group('HglCatalogParser', () {
    test('parses plain <STEM>.ZIP lines with BOM, CRLF, comments, and trailing whitespace', () {
      const content =
          '\uFEFF# Zoom Handy Guitar Lab Effect Index\r\n'
          '  // Secondary comment line\r\n'
          '\r\n'
          'SHMR_PLT.ZIP   \r\n'
          '  TAPE_DLY.zip\t \n'
          'ZDLF/BASS_DRV.ZIP\n'
          'OCT_FUZZ.ZD2\r'
          'RAW_STEM\n'
          '   \n'
          'shmr_plt.zip\n'; // duplicate stem (case-insensitive)

      final entries = HglCatalogParser.parseLines(content);

      expect(entries.length, equals(5));
      expect(entries[0].stem, equals('SHMR_PLT'));
      expect(entries[0].zipFileName, equals('SHMR_PLT.ZIP'));
      expect(entries[0].zd2FileName, equals('SHMR_PLT.ZD2'));
      expect(entries[0].zicFileName, equals('SHMR_PLT.ZIC'));
      expect(entries[0].category, isNull);
      expect(entries[0].version, isNull);
      expect(entries[0].displayName, isNull);

      expect(entries[1].stem, equals('TAPE_DLY'));
      expect(entries[1].zipFileName, equals('TAPE_DLY.zip'));

      expect(entries[2].stem, equals('BASS_DRV'));
      expect(entries[2].zipFileName, equals('BASS_DRV.ZIP'));

      expect(entries[3].stem, equals('OCT_FUZZ'));
      expect(entries[3].zipFileName, equals('OCT_FUZZ.ZIP'));

      expect(entries[4].stem, equals('RAW_STEM'));
      expect(entries[4].zipFileName, equals('RAW_STEM.ZIP'));
    });

    test('parses comma-delimited rows with metadata, quoted values, and unknown trailing columns', () {
      const content = '''
# CSV catalog entries
SHMR_PLT.ZIP,REVERB,1.00,Shimmer Plate,extra_hash,2026-01-01
BASS_EQ.ZIP,"Filter / EQ",1.20,"Bass, 7-Band EQ",ignored_flag
COMP_160.ZIP,DYNAMICS,1.05
TAPE_ECO.ZIP,DELAY,Tape Echo
SYNTH_BS.ZIP,1.10,Bass Synth
ONLY_VER.ZIP,2.00
ONLY_CAT.ZIP,MODULATION
EMPTY_CAT.ZIP,,1.30,Clean Boost,trailing_1,trailing_2
''';

      final entries = HglCatalogParser.parseLines(content);
      expect(entries.length, equals(8));

      expect(entries[0].stem, equals('SHMR_PLT'));
      expect(entries[0].category, equals('REVERB'));
      expect(entries[0].version, equals('1.00'));
      expect(entries[0].displayName, equals('Shimmer Plate'));
      expect(entries[0].extraColumns, equals(['extra_hash', '2026-01-01']));

      expect(entries[1].stem, equals('BASS_EQ'));
      expect(entries[1].category, equals('Filter / EQ'));
      expect(entries[1].version, equals('1.20'));
      expect(entries[1].displayName, equals('Bass, 7-Band EQ'));
      expect(entries[1].extraColumns, equals(['ignored_flag']));

      expect(entries[2].stem, equals('COMP_160'));
      expect(entries[2].category, equals('DYNAMICS'));
      expect(entries[2].version, equals('1.05'));
      expect(entries[2].displayName, isNull);

      expect(entries[3].stem, equals('TAPE_ECO'));
      expect(entries[3].category, equals('DELAY'));
      expect(entries[3].version, isNull);
      expect(entries[3].displayName, equals('Tape Echo'));

      expect(entries[4].stem, equals('SYNTH_BS'));
      expect(entries[4].category, isNull);
      expect(entries[4].version, equals('1.10'));
      expect(entries[4].displayName, equals('Bass Synth'));

      expect(entries[5].stem, equals('ONLY_VER'));
      expect(entries[5].category, isNull);
      expect(entries[5].version, equals('2.00'));

      expect(entries[6].stem, equals('ONLY_CAT'));
      expect(entries[6].category, equals('MODULATION'));
      expect(entries[6].version, isNull);

      expect(entries[7].stem, equals('EMPTY_CAT'));
      expect(entries[7].category, isNull);
      expect(entries[7].version, equals('1.30'));
      expect(entries[7].displayName, equals('Clean Boost'));
      expect(entries[7].extraColumns, equals(['trailing_1', 'trailing_2']));
    });

    test('parses tab-delimited rows and header-mapped columns cleanly', () {
      const content =
          'File\tDisplayName\tCategory\tVersion\tChecksum\n'
          'DARK_PRE.ZIP\tDark Preamp\tPREAMP\t1.10\tABCD1234\n'
          'HALL_RVB.ZIP\tStudio Hall\tREVERB\t1.00\tEF567890\tEXTRA_COL\n';

      final entries = HglCatalogParser.parseLines(content);
      expect(entries.length, equals(2));

      expect(entries[0].stem, equals('DARK_PRE'));
      expect(entries[0].displayName, equals('Dark Preamp'));
      expect(entries[0].category, equals('PREAMP'));
      expect(entries[0].version, equals('1.10'));
      expect(entries[0].extraColumns, equals(['ABCD1234']));

      expect(entries[1].stem, equals('HALL_RVB'));
      expect(entries[1].displayName, equals('Studio Hall'));
      expect(entries[1].category, equals('REVERB'));
      expect(entries[1].version, equals('1.00'));
      expect(entries[1].extraColumns, equals(['EF567890', 'EXTRA_COL']));
    });

    test('parses realistic Zoom HGL_AllZDL.lst JSON with nested arrays, fileName, version, type, and full URLs', () {
      const jsonCatalog = '''
\uFEFF{
  "modelId": "0x27",
  "modelName": "MS-60B+",
  "url": "http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/",
  "catalog": {
    "effects": [
      {
        "fileName": "COMP.zip",
        "name": "160 Comp",
        "version": "1.00",
        "type": "DYNAMICS",
        "url": "http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip"
      },
      {
        "url": "http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/SHMR_PLT.ZIP?v=2",
        "displayName": "Shimmer Plate",
        "version": "1.10",
        "group": "REVERB"
      },
      {
        "fileName": "comp.ZIP",
        "name": "Duplicate Comp",
        "version": "1.00",
        "type": "DYNAMICS"
      },
      {
        "fileName": "AMP_CAB.zir",
        "name": "Unsupported IR",
        "version": "1.00",
        "type": "AMP"
      },
      {
        "fileName": "../EVIL.zip",
        "name": "Traversal Attempt"
      }
    ],
    "bonus": [
      {
        "zipFileName": "OCT_FUZZ.zd2",
        "title": "Octave Fuzz",
        "version": 1.2,
        "category": "DRIVE"
      }
    ]
  }
}
''';

      final entries = HglCatalogParser.parseLines(jsonCatalog);
      expect(entries.length, equals(3));

      expect(entries[0].stem, equals('COMP'));
      expect(entries[0].zipFileName, equals('COMP.zip'));
      expect(entries[0].zd2FileName, equals('COMP.ZD2'));
      expect(entries[0].displayName, equals('160 Comp'));
      expect(entries[0].version, equals('1.00'));
      expect(entries[0].category, equals('DYNAMICS'));
      expect(
        entries[0].sourceUrl,
        equals(
          Uri.parse(
            'http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip',
          ),
        ),
      );

      expect(entries[1].stem, equals('SHMR_PLT'));
      expect(entries[1].zipFileName, equals('SHMR_PLT.ZIP'));
      expect(entries[1].displayName, equals('Shimmer Plate'));
      expect(entries[1].version, equals('1.10'));
      expect(entries[1].category, equals('REVERB'));
      expect(
        entries[1].sourceUrl,
        equals(
          Uri.parse(
            'http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/SHMR_PLT.ZIP?v=2',
          ),
        ),
      );

      expect(entries[2].stem, equals('OCT_FUZZ'));
      expect(entries[2].zipFileName, equals('OCT_FUZZ.ZIP'));
      expect(entries[2].displayName, equals('Octave Fuzz'));
      expect(entries[2].version, equals('1.2'));
      expect(entries[2].category, equals('DRIVE'));
    });

    test('parses top-level JSON array supporting filename, zip, file, and url keys', () {
      const jsonArray = '''
[
  {"filename": "BASS_DRV.ZIP", "version": "1.05", "type": "DRIVE"},
  {"zip": "TAPE_DLY.zip", "name": "Tape Delay", "group": "DELAY"},
  {"file": "ZDLF/HALL_RVB.ZD2", "title": "Studio Hall", "category": "REVERB"},
  {"url": "https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS200D_Plus/ZDLF/GOLD_DRV.zip", "displayName": "Gold Drive"}
]
''';

      final entries = HglCatalogParser.parseLines(jsonArray);
      expect(entries.length, equals(4));

      expect(entries[0].stem, equals('BASS_DRV'));
      expect(entries[0].zipFileName, equals('BASS_DRV.ZIP'));
      expect(entries[0].displayName, isNull);
      expect(entries[0].label, equals('BASS_DRV'));
      expect(entries[0].version, equals('1.05'));
      expect(entries[0].category, equals('DRIVE'));

      expect(entries[1].stem, equals('TAPE_DLY'));
      expect(entries[1].zipFileName, equals('TAPE_DLY.zip'));
      expect(entries[1].displayName, equals('Tape Delay'));
      expect(entries[1].category, equals('DELAY'));

      expect(entries[2].stem, equals('HALL_RVB'));
      expect(entries[2].zipFileName, equals('HALL_RVB.ZIP'));
      expect(entries[2].displayName, equals('Studio Hall'));
      expect(entries[2].category, equals('REVERB'));

      expect(entries[3].stem, equals('GOLD_DRV'));
      expect(entries[3].zipFileName, equals('GOLD_DRV.zip'));
      expect(entries[3].displayName, equals('Gold Drive'));
    });

    test('parses relaxed JSON catalogs with trailing commas, // and /* */ comments, raw string control chars, and trailing NUL bytes', () {
      const relaxedJson =
          '\uFEFF// Leading comment before JSON payload\r\n'
          '/* Multi-line\n'
          '   block comment */\n'
          '{\n'
          '  "modelId": "0x27", // inline comment\n'
          '  "effects": [\n'
          '    {\n'
          '      "fileName": "COMP.zip",\n'
          '      "name": "160\tComp /* literal */, }", // trailing comma before }\n'
          '      "version": "1.00",\n'
          '      "type": "DYNAMICS",\n'
          '      "url": "https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip",\n'
          '    }, /* block comment between items */\n'
          '    {\n'
          '      "fileName": "SHMR_PLT.ZIP",\n'
          '      "displayName": "Shimmer\nPlate\rReverb",\n'
          '      "version": "1.10",\n'
          '      "group": "REVERB", // comment after trailing comma\n'
          '    },\n'
          '  ],\n'
          '}\r\n\u0000\u0000\u0000';

      final entries = HglCatalogParser.parseLines(relaxedJson);
      expect(entries.length, equals(2));

      expect(entries[0].stem, equals('COMP'));
      expect(entries[0].zipFileName, equals('COMP.zip'));
      expect(entries[0].displayName, equals('160\tComp /* literal */, }'));
      expect(entries[0].version, equals('1.00'));
      expect(entries[0].category, equals('DYNAMICS'));
      expect(
        entries[0].sourceUrl,
        equals(
          Uri.parse(
            'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip',
          ),
        ),
      );

      expect(entries[1].stem, equals('SHMR_PLT'));
      expect(entries[1].zipFileName, equals('SHMR_PLT.ZIP'));
      expect(entries[1].displayName, equals('Shimmer\nPlate\rReverb'));
      expect(entries[1].version, equals('1.10'));
      expect(entries[1].category, equals('REVERB'));
    });

    test('falls back to { ... } object-block scanner when jsonDecode still fails on partially malformed JSON', () {
      const partiallyBrokenJson = '''
{
  brokenHeader: ???,
  "effects": [
    {
      "fileName": "COMP.zip",
      "name": "160 Comp",
      "version": "1.00",
      "type": "DYNAMICS"
    },
    {
      "url": "https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/TAPE_DLY.ZIP",
      "displayName": "Tape Delay",
      "version": 1.2,
      "category": "DELAY",
      "meta": {"name": "Should Not Override"},
      brokenProp: @@@
    }
  ]
}
''';

      final entries = HglCatalogParser.parseLines(partiallyBrokenJson);
      expect(entries.length, equals(2));

      expect(entries[0].stem, equals('COMP'));
      expect(entries[0].zipFileName, equals('COMP.zip'));
      expect(entries[0].displayName, equals('160 Comp'));
      expect(entries[0].version, equals('1.00'));
      expect(entries[0].category, equals('DYNAMICS'));

      expect(entries[1].stem, equals('TAPE_DLY'));
      expect(entries[1].zipFileName, equals('TAPE_DLY.ZIP'));
      expect(entries[1].displayName, equals('Tape Delay'));
      expect(entries[1].version, equals('1.2'));
      expect(entries[1].category, equals('DELAY'));
      expect(
        entries[1].sourceUrl,
        equals(
          Uri.parse(
            'https://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/TAPE_DLY.ZIP',
          ),
        ),
      );
    });

    test('throws descriptive HglArchiveException with offset and sanitized snippet on truly corrupt JSON', () {
      final sourceUri = HglArchiveTarget.ms60bPlus.catalogIndexUri();

      expect(
        () => HglCatalogParser.parseLines(
          '{"modelId": "0x27", "list": [{"fileName": "COMP.zip"',
          sourceUri: sourceUri,
        ),
        throwsA(
          isA<HglArchiveException>()
              .having((e) => e.kind, 'kind', HglArchiveErrorKind.invalidCatalog)
              .having((e) => e.uri, 'uri', sourceUri)
              .having((e) => e.message, 'message', contains('JSON'))
              .having((e) => e.message, 'message', contains('offset'))
              .having((e) => e.message, 'message', contains('near "')),
        ),
      );

      expect(
        () => HglCatalogParser.parseLines(
          '\uFEFF  [{"fileName": broken\t\n}]',
          sourceUri: sourceUri,
        ),
        throwsA(
          isA<HglArchiveException>()
              .having((e) => e.kind, 'kind', HglArchiveErrorKind.invalidCatalog)
              .having((e) => e.message, 'message', contains('offset'))
              .having((e) => e.message, 'message', contains('broken'))
              .having((e) => e.message, 'message', isNot(contains('\n'))),
        ),
      );
    });

    test('skips unsafe path traversal rows and empty input safely', () {
      expect(HglCatalogParser.parseLines(''), isEmpty);
      expect(HglCatalogParser.parseLines('  \r\n# only comments\n// none\n'), isEmpty);
      expect(HglCatalogParser.parseLines('{}'), isEmpty);
      expect(HglCatalogParser.parseLines('[]'), isEmpty);

      const content = '../EVIL.ZIP\nSAFE_FX.ZIP\n..\\BAD.ZIP\n';
      final entries = HglCatalogParser.parseLines(content);
      expect(entries.length, equals(1));
      expect(entries.single.stem, equals('SAFE_FX'));
    });

    test('parses 32-bit effectId fields from JSON and CSV/TSV catalogs and ignores stem-identical names', () {
      const jsonCatalog = '''
{
  "modelId": "0x25",
  "modelName": "MS-200D+",
  "list": [
    {
      "effectId": "0x1000100",
      "fileName": "COESC5G1.ZIP",
      "name": "COESC5G1",
      "version": "1.00"
    },
    {
      "id": 16777488,
      "fileName": "COEMC6G1.ZIP",
      "version": "1.00"
    },
    {
      "fxid": "01000120",
      "fileName": "COEHC6G1.ZIP",
      "version": "1.00"
    }
  ]
}
''';

      final entries = HglCatalogParser.parseLines(jsonCatalog);
      expect(entries.length, equals(3));

      expect(entries[0].stem, equals('COESC5G1'));
      expect(entries[0].effectId, equals(0x01000100));
      expect(entries[0].formattedEffectId, equals('0x01000100'));
      // Stem-identical name "COESC5G1" is stripped so built-in lookup can resolve it
      expect(entries[0].displayName, isNull);
      expect(entries[0].hasDisplayName, isFalse);

      expect(entries[1].stem, equals('COEMC6G1'));
      expect(entries[1].effectId, equals(0x01000110));
      expect(entries[1].formattedEffectId, equals('0x01000110'));

      expect(entries[2].stem, equals('COEHC6G1'));
      expect(entries[2].effectId, equals(0x01000120));
      expect(entries[2].formattedEffectId, equals('0x01000120'));

      // CSV with explicit hex effectId column
      const csvCatalog =
          'COESC5G1.ZIP,0x1000100\n'
          'COEMC6G1.ZIP,0x1000110,BOOST,1.00\n';
      final csvEntries = HglCatalogParser.parseLines(csvCatalog);
      expect(csvEntries.length, equals(2));
      expect(csvEntries[0].effectId, equals(0x01000100));
      expect(csvEntries[0].category, isNull);
      expect(csvEntries[1].effectId, equals(0x01000110));
      expect(csvEntries[1].category, equals('BOOST'));
      expect(csvEntries[1].version, equals('1.00'));
    });
  });
}

