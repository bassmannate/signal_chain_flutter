import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_catalog.dart';
import 'package:signal_chain_flutter/models/device_family.dart';

void main() {
  group('HglArchiveTarget', () {
    test('defines all five preset Zoom MS+ archive targets with exact directories', () {
      expect(HglArchiveTarget.defaultBaseUrl,
          equals('https://www.zoom.co.jp/archive/GUITAR_LAB/'));

      final byDisplay = {
        for (final t in HglArchiveTarget.presets) t.displayName: t.directoryName,
      };
      expect(byDisplay, equals({
        'MS-60B+': 'HGL_for_MS60B_Plus',
        'MS-50G+': 'HGL_for_MS50G_Plus',
        'MS-70CDR+': 'HGL_for_MS70CDR_Plus',
        'MS-80IR+': 'HGL_for_MS80IR_Plus',
        'MS-90LP+': 'HGL_for_MS90LP_Plus',
      }));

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
        HglArchiveTarget.fromDeviceFamily(DeviceFamily.line6BassPodPro),
        isNull,
      );

      expect(
        HglArchiveTarget.fromName('ms-80ir+'),
        equals(HglArchiveTarget.ms80irPlus),
      );
      expect(
        HglArchiveTarget.fromName('HGL_for_MS90LP_Plus'),
        equals(HglArchiveTarget.ms90lpPlus),
      );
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

    test('skips unsafe path traversal rows and empty input safely', () {
      expect(HglCatalogParser.parseLines(''), isEmpty);
      expect(HglCatalogParser.parseLines('  \r\n# only comments\n// none\n'), isEmpty);

      const content = '../EVIL.ZIP\nSAFE_FX.ZIP\n..\\BAD.ZIP\n';
      final entries = HglCatalogParser.parseLines(content);
      expect(entries.length, equals(1));
      expect(entries.single.stem, equals('SAFE_FX'));
    });
  });
}

