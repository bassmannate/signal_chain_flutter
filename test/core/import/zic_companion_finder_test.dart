import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/import/import_file_system.dart';
import 'package:signal_chain_flutter/core/import/simple_zip_reader.dart';
import 'package:signal_chain_flutter/core/import/zic_companion_finder.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';

/// Fault-injecting [ImportFileSystem] simulating Android scoped storage or
/// unreadable parent/sibling directories.
class _RestrictedParentFileSystem extends InMemoryImportFileSystem {
  final bool throwOnParent;
  final Set<String> unreadableDirs;

  _RestrictedParentFileSystem({
    super.initialFiles,
    this.throwOnParent = false,
    this.unreadableDirs = const {},
  });

  @override
  Future<String?> parentDirectory(String path) async {
    if (throwOnParent) {
      throw const FileSystemException('Permission denied');
    }
    return super.parentDirectory(path);
  }

  @override
  Future<List<ImportFsEntry>> listDirectory(
    String path, {
    Set<String>? allowedExtensions,
  }) async {
    if (unreadableDirs.contains(path)) {
      throw FileSystemException('Access denied', path);
    }
    return super.listDirectory(path, allowedExtensions: allowedExtensions);
  }
}

void main() {
  final zd2Dummy = Uint8List.fromList([0x5A, 0x44, 0x4C, 0x46]);
  final zicSame = Uint8List.fromList([0x5A, 0x49, 0x43, 0x01]);
  final zicChild = Uint8List.fromList([0x5A, 0x49, 0x43, 0x02]);
  final zicSibling = Uint8List.fromList([0x5A, 0x49, 0x43, 0x03]);
  final zicHgl = Uint8List.fromList([0x5A, 0x49, 0x43, 0x04]);
  final zicHglGrand = Uint8List.fromList([0x5A, 0x49, 0x43, 0x05]);

  group('ZicCompanionFinder.findCompanionForZd2', () {
    test('finds mixed-case .ZIC in same directory', () async {
      final fs = InMemoryImportFileSystem(
        initialFiles: {
          '/fx/SHMR_PLT.ZD2': zd2Dummy,
          '/fx/shmr_plt.zic': zicSame,
        },
      );

      final match = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fs,
        zd2SourcePath: '/fx/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );

      expect(match, isNotNull);
      expect(match!.sourceFilename, equals('shmr_plt.zic'));
      expect(match.bytes, equals(zicSame));
      expect(match.fromZip, isFalse);
    });

    test('finds .ZIC inside immediate child ./zic and ./ZIC folders', () async {
      final fsLower = InMemoryImportFileSystem(
        initialFiles: {
          '/fx/SHMR_PLT.ZD2': zd2Dummy,
          '/fx/zic/SHMR_PLT.ZIC': zicChild,
        },
      );
      final matchLower = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsLower,
        zd2SourcePath: '/fx/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(matchLower, isNotNull);
      expect(matchLower!.bytes, equals(zicChild));

      final fsUpper = InMemoryImportFileSystem(
        initialFiles: {
          '/fx/SHMR_PLT.ZD2': zd2Dummy,
          '/fx/ZIC/Shmr_Plt.Zic': zicChild,
        },
      );
      final matchUpper = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsUpper,
        zd2SourcePath: '/fx/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(matchUpper, isNotNull);
      expect(matchUpper!.bytes, equals(zicChild));
    });

    test('finds .ZIC and .ZIP in sibling ../zic/ layout (mixed case)', () async {
      final zippedIcon = SimpleZipReader.buildZip({
        'EffectIcon/ZIC/shmr_plt.ZIC': zicSibling,
      });
      final fs = InMemoryImportFileSystem(
        initialFiles: {
          '/zoom_effects/ms70cdr_plus/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/zoom_effects/ms70cdr_plus/zic/Shmr_Plt.zip': zippedIcon,
        },
      );

      final match = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fs,
        zd2SourcePath: '/zoom_effects/ms70cdr_plus/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );

      expect(match, isNotNull);
      expect(match!.sourceFilename, equals('shmr_plt.ZIC'));
      expect(match.bytes, equals(zicSibling));
      expect(match.fromZip, isTrue);
    });

    test('finds .ZIC and .ZIP in Handy Guitar Lab ../EffectIcon/ZIC and ../../EffectIcon/ZIC', () async {
      final hglZip = SimpleZipReader.buildZip({
        'SHMR_PLT.ZIC': zicHgl,
      });
      final fsParent = InMemoryImportFileSystem(
        initialFiles: {
          '/HGL/ZDLF/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/EffectIcon/ZIC/SHMR_PLT.ZIP': hglZip,
        },
      );

      final matchParent = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsParent,
        zd2SourcePath: '/HGL/ZDLF/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(matchParent, isNotNull);
      expect(matchParent!.bytes, equals(zicHgl));
      expect(matchParent.fromZip, isTrue);

      final fsGrand = InMemoryImportFileSystem(
        initialFiles: {
          '/HGL/ZDLF/MS70CDR/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/EffectIcon/ZIC/shmr_plt.zic': zicHglGrand,
        },
      );
      final matchGrand = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsGrand,
        zd2SourcePath: '/HGL/ZDLF/MS70CDR/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(matchGrand, isNotNull);
      expect(matchGrand!.bytes, equals(zicHglGrand));
      expect(matchGrand.fromZip, isFalse);
    });

    test('respects strict priority order: same dir > ./zic > ../zic > ../EffectIcon/ZIC', () async {
      final fs = InMemoryImportFileSystem(
        initialFiles: {
          '/HGL/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/zd2/SHMR_PLT.ZIC': zicSame,
          '/HGL/zd2/zic/SHMR_PLT.ZIC': zicChild,
          '/HGL/zic/SHMR_PLT.ZIC': zicSibling,
          '/HGL/EffectIcon/ZIC/SHMR_PLT.ZIC': zicHgl,
        },
      );

      final m1 = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fs,
        zd2SourcePath: '/HGL/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(m1!.bytes, equals(zicSame));

      final fsNoSame = InMemoryImportFileSystem(
        initialFiles: {
          '/HGL/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/zd2/zic/SHMR_PLT.ZIC': zicChild,
          '/HGL/zic/SHMR_PLT.ZIC': zicSibling,
          '/HGL/EffectIcon/ZIC/SHMR_PLT.ZIC': zicHgl,
        },
      );
      final m2 = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsNoSame,
        zd2SourcePath: '/HGL/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(m2!.bytes, equals(zicChild));

      final fsNoChild = InMemoryImportFileSystem(
        initialFiles: {
          '/HGL/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/zic/SHMR_PLT.ZIC': zicSibling,
          '/HGL/EffectIcon/ZIC/SHMR_PLT.ZIC': zicHgl,
        },
      );
      final m3 = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsNoChild,
        zd2SourcePath: '/HGL/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(m3!.bytes, equals(zicSibling));
    });

    test('degrades gracefully when sibling dirs do not exist, contain no match, or throw on access', () async {
      final fsEmpty = InMemoryImportFileSystem(
        initialFiles: {
          '/fx/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/fx/zic/OTHER_FX.ZIC': zicSibling,
          '/fx/zic/SHMR_PLT.ZIP': Uint8List.fromList([0x00, 0x01, 0x02]), // corrupt zip
        },
      );
      final noMatch = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsEmpty,
        zd2SourcePath: '/fx/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(noMatch, isNull);

      final fsThrowingParent = _RestrictedParentFileSystem(
        initialFiles: {'/cache/SHMR_PLT.ZD2': zd2Dummy},
        throwOnParent: true,
      );
      final restrictedParent = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsThrowingParent,
        zd2SourcePath: '/cache/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(restrictedParent, isNull);

      final fsUnreadableSibling = _RestrictedParentFileSystem(
        initialFiles: {
          '/HGL/zd2/SHMR_PLT.ZD2': zd2Dummy,
          '/HGL/zic/SHMR_PLT.ZIC': zicSibling,
          '/HGL/EffectIcon/ZIC/SHMR_PLT.ZIC': zicHgl,
        },
        unreadableDirs: {'/HGL/zic'},
      );
      final fallbackToHgl = await ZicCompanionFinder.findCompanionForZd2(
        fileSystem: fsUnreadableSibling,
        zd2SourcePath: '/HGL/zd2/SHMR_PLT.ZD2',
        zd2Filename: 'SHMR_PLT.ZD2',
      );
      expect(fallbackToHgl, isNotNull);
      expect(fallbackToHgl!.bytes, equals(zicHgl));
    });
  });

  group('ZicCompanionFinder.matchDirectoryToEntries', () {
    test('batch matches multiple NO ZIC entries from .ZIC and .ZIP while leaving already-paired entries untouched', () async {
      final zippedDly = SimpleZipReader.buildZip({
        'EffectIcon/ZIC/tape_dly.zic': Uint8List.fromList([0x5A, 0x49, 0x43, 0x22]),
      });
      final fs = InMemoryImportFileSystem(
        initialFiles: {
          '/zoom_effects/ms70cdr_plus/zic/shmr_plt.zic':
              Uint8List.fromList([0x5A, 0x49, 0x43, 0x11]),
          '/zoom_effects/ms70cdr_plus/zic/TAPE_DLY.ZIP': zippedDly,
          '/zoom_effects/ms70cdr_plus/zic/ALREADY.ZIC':
              Uint8List.fromList([0x5A, 0x49, 0x43, 0x99]),
          '/zoom_effects/ms70cdr_plus/zic/CORRUPT.ZIP':
              Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]),
        },
      );

      final now = DateTime.utc(2026, 11, 30);
      final entries = [
        CustomEffectEntry(
          effectId: '0x04000101',
          name: 'SHMR PLT',
          sourceFilename: 'SHMR_PLT.ZD2',
          importedAt: now,
        ),
        CustomEffectEntry(
          effectId: '0x04000102',
          name: 'TAPE DLY',
          sourceFilename: 'TAPE_DLY.ZD2',
          importedAt: now,
        ),
        CustomEffectEntry(
          effectId: '0x04000103',
          name: 'ALREADY',
          sourceFilename: 'ALREADY.ZD2',
          zicFilename: 'ALREADY.ZIC',
          zicPath: 'binaries/0x04000103_any.ZIC',
          importedAt: now,
        ),
        CustomEffectEntry(
          effectId: '0x04000104',
          name: 'UNMATCHED',
          sourceFilename: 'NO_ICON.ZD2',
          importedAt: now,
        ),
      ];

      final result = await ZicCompanionFinder.matchDirectoryToEntries(
        fileSystem: fs,
        directoryPath: '/zoom_effects/ms70cdr_plus/zic',
        entries: entries,
      );

      expect(result.pairedCount, equals(2));
      expect(result.unmatchedEntryCount, equals(3));
      expect(result.skippedAlreadyPairedCount, equals(1));
      expect(result.formatSummary(), equals('Paired 2 icons from zic/'));

      final pairedIds = result.matchedPairs.map((p) => p.entry.effectId).toSet();
      expect(pairedIds, equals({'0x04000101', '0x04000102'}));

      final shmrPair = result.matchedPairs
          .firstWhere((p) => p.entry.effectId == '0x04000101');
      expect(shmrPair.pairedZicFilename, equals('SHMR_PLT.ZIC'));
      expect(shmrPair.match.bytes, equals([0x5A, 0x49, 0x43, 0x11]));

      final tapePair = result.matchedPairs
          .firstWhere((p) => p.entry.effectId == '0x04000102');
      expect(tapePair.pairedZicFilename, equals('TAPE_DLY.ZIC'));
      expect(tapePair.match.bytes, equals([0x5A, 0x49, 0x43, 0x22]));
      expect(tapePair.match.fromZip, isTrue);
    });
  });
}

