import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_archive_client.dart';
import 'package:signal_chain_flutter/core/archive/hgl_catalog.dart';
import 'package:signal_chain_flutter/core/import/simple_zip_reader.dart';
import 'package:signal_chain_flutter/core/storage/app_storage_paths.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/file_system_custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';

/// Builds a valid synthetic Zoom `.ZD2` (`ZDLF`) binary with a matching header CRC32.
Uint8List buildValidSyntheticZd2({
  int targetMask = 0x00000080, // MS+
  String version = '1.10',
  int groupByte = 0x0B,
  int effectId = 0x0B000777,
  String name = 'SHMR PLT',
  String groupName = 'REVERB',
}) {
  final header = Uint8List(0x80);
  final bd = ByteData.sublistView(header);

  header.setRange(0, 4, ascii.encode('ZDLF'));
  bd.setUint32(0x04, 120, Endian.little);
  bd.setUint32(0x0C, targetMask, Endian.little);

  final verBytes = ascii.encode(version);
  for (int i = 0; i < verBytes.length && i < 4; i++) {
    header[0x59 + i] = verBytes[i];
  }
  header[0x5F] = groupByte & 0xFF;
  bd.setUint32(0x60, effectId, Endian.little);

  final nameBytes = ascii.encode(name);
  for (int i = 0; i < nameBytes.length && i < 10; i++) {
    header[0x64 + i] = nameBytes[i];
  }
  final grpBytes = ascii.encode(groupName);
  for (int i = 0; i < grpBytes.length && i < 10; i++) {
    header[0x6F + i] = grpBytes[i];
  }

  final prmeJson = utf8.encode(
    json.encode({
      'Parameters': [
        {'name': 'OnOff', 'mmax': 1, 'default': 1},
        {'name': 'Decay', 'mmax': 100, 'default': 50},
        {'name': 'Mix', 'mmax': 100, 'default': 40},
      ],
    }),
  );

  final builder = BytesBuilder(copy: false)..add(header);
  final secHeader = Uint8List(8);
  secHeader.setRange(0, 4, ascii.encode('PRME'));
  ByteData.sublistView(secHeader).setUint32(4, prmeJson.length, Endian.little);
  builder
    ..add(secHeader)
    ..add(prmeJson)
    ..add(Uint8List(16)); // standard 16-byte trailer

  final bytes = builder.toBytes();
  final crc = Zd2Parser.calculatePayloadChecksum(
    bytes,
    exclude16ByteTrailer: true,
  );
  ByteData.sublistView(bytes).setUint32(0x08, crc, Endian.little);
  return bytes;
}

class MockHglHttpTransport extends HglHttpTransport {
  final FutureOr<HglHttpResponse> Function(Uri uri) handler;
  final List<Uri> requestedUris = [];

  MockHglHttpTransport(this.handler);

  @override
  Future<HglHttpResponse> get(
    Uri uri, {
    Duration? connectionTimeout,
    Duration? requestTimeout,
  }) async {
    requestedUris.add(uri);
    return await handler(uri);
  }
}

void main() {
  group('HglArchiveClient (mock transport)', () {
    final testBaseUri = Uri.parse('https://example.test/archive/GUITAR_LAB/');

    test('fetches and parses HGL_AllZDL.lst for a target', () async {
      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                '# MS-60B+ effects\r\n'
                'SHMR_PLT.ZIP,REVERB,1.10,Shimmer Plate\r\n'
                'TAPE_DLY.ZIP\r\n',
              ),
            ),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: transport,
        customEffectRepository: InMemoryCustomEffectRepository(),
        clock: () => DateTime.utc(2026, 12, 1, 14, 0, 0),
      );

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms60bPlus);

      expect(catalog.target, equals(HglArchiveTarget.ms60bPlus));
      expect(catalog.entries.length, equals(2));
      expect(catalog.findByStem('shmr_plt')?.displayName, equals('Shimmer Plate'));
      expect(catalog.findByStem('TAPE_DLY')?.zipFileName, equals('TAPE_DLY.ZIP'));
      expect(catalog.fetchedAt, equals(DateTime.utc(2026, 12, 1, 14, 0, 0)));
      expect(
        transport.requestedUris,
        equals([
          Uri.parse(
            'https://example.test/archive/GUITAR_LAB/HGL_for_MS60B_Plus/HGL_AllZDL.lst',
          ),
        ]),
      );
    });

    test('downloads ZD2 and probes lowercase .zip icon first (stops without .ZIP retry on 200)', () async {
      final zd2Bytes = buildValidSyntheticZd2();
      final zicBytes = Uint8List.fromList([0x5A, 0x49, 0x43, 0x01, 0x02, 0x03]);
      final zd2Zip = SimpleZipReader.buildZip({'SHMR_PLT.ZD2': zd2Bytes});
      final zicZip = SimpleZipReader.buildZip({'SHMR_PLT.ZIC': zicBytes});

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS70CDR_Plus/ZDLF/SHMR_PLT.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: zd2Zip);
        }
        if (uri.path.endsWith('/HGL_for_MS70CDR_Plus/EffectIcon/ZIC/SHMR_PLT.zip')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: zicZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final repo = InMemoryCustomEffectRepository();
      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: transport,
        customEffectRepository: repo,
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms70cdrPlus,
        stem: 'SHMR_PLT',
      );

      expect(result.zd2FileName, equals('SHMR_PLT.ZD2'));
      expect(result.zicFileName, equals('SHMR_PLT.ZIC'));
      expect(result.hasZic, isTrue);
      expect(result.iconStatus, equals(HglIconDownloadStatus.downloadedLowercaseZip));
      expect(result.zd2Bytes, equals(zd2Bytes));
      expect(result.zicBytes, equals(zicBytes));
      expect(result.parsedEffect.checksumValid, isTrue);
      expect(result.parsedEffect.name, equals('SHMR PLT'));

      // Lowercase .zip succeeded so uppercase .ZIP was never requested
      expect(
        transport.requestedUris.map((u) => u.path).toList(),
        equals([
          '/archive/GUITAR_LAB/HGL_for_MS70CDR_Plus/ZDLF/SHMR_PLT.ZIP',
          '/archive/GUITAR_LAB/HGL_for_MS70CDR_Plus/EffectIcon/ZIC/SHMR_PLT.zip',
        ]),
      );

      expect(await client.getCachedStems(), equals({'SHMR_PLT'}));
      expect(await client.isStemCached('shmr_plt'), isTrue);
      expect(await client.isStemCached('OTHER_FX'), isFalse);
    });

    test('falls back from HTTP 404 .zip to uppercase .ZIP icon path', () async {
      final zd2Bytes = buildValidSyntheticZd2(
        effectId: 0x0A000555,
        name: 'TAPE DLY',
        groupByte: 0x0A,
        groupName: 'DELAY',
      );
      final zicBytes = Uint8List.fromList([0x10, 0x20, 0x30, 0x40, 0x50]);
      final zd2Zip = SimpleZipReader.buildZip({'ZDLF/TAPE_DLY.ZD2': zd2Bytes});
      final zicZip = SimpleZipReader.buildZip({'EffectIcon/ZIC/TAPE_DLY.ZIC': zicBytes});

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS50G_Plus/ZDLF/TAPE_DLY.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: zd2Zip);
        }
        if (uri.path.endsWith('/HGL_for_MS50G_Plus/EffectIcon/ZIC/TAPE_DLY.zip')) {
          return HglHttpResponse(
            statusCode: 404,
            bodyBytes: Uint8List(0),
            reasonPhrase: 'Not Found',
          );
        }
        if (uri.path.endsWith('/HGL_for_MS50G_Plus/EffectIcon/ZIC/TAPE_DLY.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: zicZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final repo = InMemoryCustomEffectRepository();
      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: transport,
        customEffectRepository: repo,
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms50gPlus,
        stem: 'TAPE_DLY',
      );

      expect(result.hasZic, isTrue);
      expect(
        result.iconStatus,
        equals(HglIconDownloadStatus.downloadedUppercaseZipFallback),
      );
      expect(result.zicFileName, equals('TAPE_DLY.ZIC'));
      expect(result.zicBytes, equals(zicBytes));
      expect(
        transport.requestedUris.map((u) => u.path).toList(),
        equals([
          '/archive/GUITAR_LAB/HGL_for_MS50G_Plus/ZDLF/TAPE_DLY.ZIP',
          '/archive/GUITAR_LAB/HGL_for_MS50G_Plus/EffectIcon/ZIC/TAPE_DLY.zip',
          '/archive/GUITAR_LAB/HGL_for_MS50G_Plus/EffectIcon/ZIC/TAPE_DLY.ZIP',
        ]),
      );

      expect(
        await repo.loadZic('0x0A000555', generationTag: 'zoomMsPlus'),
        equals(zicBytes),
      );
    });

    test('treats HTTP 404 on both .zip and .ZIP icon paths as non-fatal missing icon', () async {
      final zd2Bytes = buildValidSyntheticZd2(
        effectId: 0x04000888,
        name: 'BASS DRV',
        groupByte: 0x04,
        groupName: 'PREAMP',
      );
      final zd2Zip = SimpleZipReader.buildZip({'BASS_DRV.ZD2': zd2Bytes});

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/ZDLF/BASS_DRV.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: zd2Zip);
        }
        return HglHttpResponse(
          statusCode: 404,
          bodyBytes: Uint8List(0),
          reasonPhrase: 'Not Found',
        );
      });

      final repo = InMemoryCustomEffectRepository();
      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: transport,
        customEffectRepository: repo,
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms60bPlus,
        stem: 'BASS_DRV',
      );

      expect(result.zd2FileName, equals('BASS_DRV.ZD2'));
      expect(result.hasZic, isFalse);
      expect(result.zicFileName, isNull);
      expect(result.zicBytes, isNull);
      expect(result.iconStatus, equals(HglIconDownloadStatus.notFound));
      expect(result.zicArchiveUri, isNull);

      expect(
        transport.requestedUris.map((u) => u.path).toList(),
        equals([
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/BASS_DRV.ZIP',
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/BASS_DRV.zip',
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/BASS_DRV.ZIP',
        ]),
      );

      final statusMap = await client.getCachedEffectStatus();
      expect(statusMap['BASS_DRV']?.hasZd2Binary, isTrue);
      expect(statusMap['BASS_DRV']?.hasZicIcon, isFalse);
    });

    test('preserves existing local .ZIC when re-downloading effect whose remote icon returns 404', () async {
      final zd2Bytes = buildValidSyntheticZd2(
        effectId: 0x04000889,
        name: 'PRESERVE',
        groupByte: 0x04,
        groupName: 'PREAMP',
      );
      final existingZic = Uint8List.fromList([0x01, 0x02, 0x03, 0x04]);
      final repo = InMemoryCustomEffectRepository();

      final initialParsed = Zd2Parser.parse(zd2Bytes, sourceFilename: 'PRESERVE.ZD2');
      final initialEntry = CustomEffectEntry.fromParsedZd2(initialParsed).copyWith(
        zicFilename: 'PRESERVE.ZIC',
      );
      await repo.upsert(initialEntry, rawBytes: zd2Bytes, zicBytes: existingZic);

      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/ZDLF/PRESERVE.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'PRESERVE.ZD2': zd2Bytes}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }),
        customEffectRepository: repo,
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms60bPlus,
        stem: 'PRESERVE',
      );

      expect(result.iconStatus, equals(HglIconDownloadStatus.notFound));
      expect(result.savedEntry.hasZic, isTrue);
      expect(result.savedEntry.zicFilename, equals('PRESERVE.ZIC'));
      expect(
        await repo.loadZic('0x04000889', generationTag: 'zoomMsPlus'),
        equals(existingZic),
      );
    });

    test('rejects corrupt icon ZIP and non-404 icon HTTP errors cleanly', () async {
      final zd2Bytes = buildValidSyntheticZd2(effectId: 0x05000111, name: 'ICON ERR');
      final zd2Zip = SimpleZipReader.buildZip({'ICON_ERR.ZD2': zd2Bytes});
      final repo = InMemoryCustomEffectRepository();

      final corruptIconClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/ZDLF/ICON_ERR.ZIP')) {
            return HglHttpResponse(statusCode: 200, bodyBytes: zd2Zip);
          }
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList([0x00, 0x11, 0x22, 0x33]),
          );
        }),
        customEffectRepository: repo,
      );

      await expectLater(
        () => corruptIconClient.downloadEffectByStem(
          target: HglArchiveTarget.ms60bPlus,
          stem: 'ICON_ERR',
        ),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.corruptZip,
          ),
        ),
      );
      expect(await repo.loadAll(), isEmpty);

      final serverErrIconClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/ZDLF/ICON_ERR.ZIP')) {
            return HglHttpResponse(statusCode: 200, bodyBytes: zd2Zip);
          }
          return HglHttpResponse(statusCode: 500, bodyBytes: Uint8List(0));
        }),
        customEffectRepository: repo,
      );

      await expectLater(
        () => serverErrIconClient.downloadEffectByStem(
          target: HglArchiveTarget.ms60bPlus,
          stem: 'ICON_ERR',
        ),
        throwsA(
          isA<HglArchiveException>()
              .having((e) => e.kind, 'kind', HglArchiveErrorKind.httpError)
              .having((e) => e.statusCode, 'statusCode', 500),
        ),
      );
      expect(await repo.loadAll(), isEmpty);
    });

    test('rejects corrupt ZIP and non-ZIP payloads without writing to storage', () async {
      final repo = InMemoryCustomEffectRepository();

      // Case 1: HTML/garbage body instead of ZIP
      final nonZipClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(utf8.encode('<html>not a zip</html>')),
          ),
        ),
        customEffectRepository: repo,
      );

      await expectLater(
        () => nonZipClient.downloadEffectByStem(
          target: HglArchiveTarget.ms60bPlus,
          stem: 'BAD_ZIP',
        ),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.corruptZip,
          ),
        ),
      );
      expect(await repo.loadAll(), isEmpty);

      // Case 2: Valid ZIP structure with no .ZD2 entry inside
      final emptyRoleZip = SimpleZipReader.buildZip({
        'README.TXT': Uint8List.fromList(utf8.encode('no effect here')),
      });
      final missingZd2Client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(statusCode: 200, bodyBytes: emptyRoleZip),
        ),
        customEffectRepository: repo,
      );

      await expectLater(
        () => missingZd2Client.downloadEffectByStem(
          target: HglArchiveTarget.ms60bPlus,
          stem: 'NO_ZD2',
        ),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.corruptZip,
          ),
        ),
      );
      expect(await repo.loadAll(), isEmpty);
    });

    test('rejects invalid .ZD2 bytes before probing icon or writing to storage', () async {
      final invalidZd2Zip = SimpleZipReader.buildZip({
        'BROKEN.ZD2': Uint8List.fromList(List<int>.filled(256, 0x42)), // missing ZDLF magic
      });
      final transport = MockHglHttpTransport(
        (_) => HglHttpResponse(statusCode: 200, bodyBytes: invalidZd2Zip),
      );
      final repo = InMemoryCustomEffectRepository();
      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: transport,
        customEffectRepository: repo,
      );

      await expectLater(
        () => client.downloadEffectByStem(
          target: HglArchiveTarget.ms80irPlus,
          stem: 'BROKEN',
        ),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.invalidZd2,
          ),
        ),
      );

      // Nothing written and icon endpoints never requested
      expect(await repo.loadAll(), isEmpty);
      expect(transport.requestedUris.length, equals(1));
    });

    test('fetches and parses JSON HGL_AllZDL.lst and surfaces invalidCatalog on malformed JSON', () async {
      final jsonPayload = json.encode({
        'modelId': '0x25',
        'modelName': 'MS-200D+',
        'list': [
          {
            'fileName': 'GOLD_DRV.zip',
            'name': 'Gold Drive',
            'version': '1.00',
            'type': 'DRIVE',
            'url':
                'http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS200D_Plus/ZDLF/GOLD_DRV.zip',
          },
          {
            'fileName': 'KLN_BST.ZIP',
            'version': '1.10',
            'type': 'BOOST',
          },
        ],
      });

      final jsonClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(utf8.encode(jsonPayload)),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }),
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      final catalog = await jsonClient.fetchCatalog(HglArchiveTarget.ms200dPlus);
      expect(catalog.entries.length, equals(2));
      expect(catalog.findByStem('GOLD_DRV')?.displayName, equals('Gold Drive'));
      expect(catalog.findByStem('GOLD_DRV')?.zipFileName, equals('GOLD_DRV.zip'));
      expect(catalog.findByStem('KLN_BST')?.category, equals('BOOST'));

      final malformedClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(utf8.encode('{"modelName": "MS-60B+", "list": [')),
          ),
        ),
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      await expectLater(
        () => malformedClient.fetchCatalog(HglArchiveTarget.ms60bPlus),
        throwsA(
          isA<HglArchiveException>()
              .having((e) => e.kind, 'kind', HglArchiveErrorKind.invalidCatalog)
              .having((e) => e.message, 'message', contains('offset'))
              .having(
                (e) => e.uri?.path,
                'uri.path',
                endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst'),
              ),
        ),
      );
    });

    test('decodes relaxed JSON catalogs containing stray non-UTF-8 bytes and trailing NUL bytes', () async {
      // Combine relaxed JSON (comments + trailing commas + trailing NULs) with
      // invalid UTF-8 bytes (0xFF, 0xFE) inside a metadata field.
      final rawBytes = BytesBuilder()
        ..add(utf8.encode('{\n  // Zoom live catalog\n  "modelName": "MS-60B+ '))
        ..add([0xFF, 0xFE])
        ..add(
          utf8.encode(
            '",\n'
            '  "effects": [\n'
            '    {\n'
            '      "fileName": "COMP.zip",\n'
            '      "name": "160 Comp",\n'
            '      "type": "DYNAMICS",\n'
            '    },\n'
            '  ],\n'
            '}\r\n',
          ),
        )
        ..add([0x00, 0x00]);

      final client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(statusCode: 200, bodyBytes: rawBytes.toBytes()),
        ),
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms60bPlus);
      expect(catalog.entries.length, equals(1));
      expect(catalog.entries.single.stem, equals('COMP'));
      expect(catalog.entries.single.zipFileName, equals('COMP.zip'));
      expect(catalog.entries.single.displayName, equals('160 Comp'));
    });

    test('retries ZDLF/ .zip <-> .ZIP opposite casing on HTTP 404 and respects same-host sourceUrl', () async {
      final compZd2 = buildValidSyntheticZd2(
        effectId: 0x01000222,
        name: '160 COMP',
        groupByte: 0x01,
        groupName: 'DYNAMICS',
      );
      final compZip = SimpleZipReader.buildZip({'COMP.ZD2': compZd2});

      // Case 1: Entry has lowercase zipFileName ('COMP.zip') -> 404 -> retries 'COMP.ZIP'
      final lowerToUpperTransport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/ZDLF/COMP.zip')) {
          return HglHttpResponse(
            statusCode: 404,
            bodyBytes: Uint8List(0),
            reasonPhrase: 'Not Found',
          );
        }
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/ZDLF/COMP.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: compZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final lowerToUpperClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: lowerToUpperTransport,
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      final res1 = await lowerToUpperClient.downloadEffect(
        target: HglArchiveTarget.ms60bPlus,
        entry: const HglCatalogEntry(
          stem: 'COMP',
          zipFileName: 'COMP.zip',
          displayName: '160 Comp',
        ),
      );

      expect(res1.parsedEffect.name, equals('160 COMP'));
      expect(
        res1.zd2ArchiveUri.path,
        equals('/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.ZIP'),
      );
      expect(
        lowerToUpperTransport.requestedUris.take(2).map((u) => u.path).toList(),
        equals([
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip',
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.ZIP',
        ]),
      );

      // Case 2: Entry has uppercase zipFileName ('COMP.ZIP') -> 404 -> retries 'COMP.zip'
      final upperToLowerTransport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/ZDLF/COMP.ZIP')) {
          return HglHttpResponse(
            statusCode: 404,
            bodyBytes: Uint8List(0),
            reasonPhrase: 'Not Found',
          );
        }
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/ZDLF/COMP.zip')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: compZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final upperToLowerClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: upperToLowerTransport,
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      final res2 = await upperToLowerClient.downloadEffect(
        target: HglArchiveTarget.ms60bPlus,
        entry: const HglCatalogEntry(
          stem: 'COMP',
          zipFileName: 'COMP.ZIP',
        ),
      );

      expect(
        res2.zd2ArchiveUri.path,
        equals('/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip'),
      );
      expect(
        upperToLowerTransport.requestedUris.take(2).map((u) => u.path).toList(),
        equals([
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.ZIP',
          '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip',
        ]),
      );

      // Case 3: Same-host sourceUrl (even with http -> https upgrade) is preferred,
      // while external-host sourceUrl is ignored in favor of baseUri + zipFileName.
      final sameHostTransport = MockHglHttpTransport((uri) {
        if (uri.path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/ALT/COMP.zip') {
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }
        if (uri.path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/ALT/COMP.ZIP') {
          return HglHttpResponse(statusCode: 200, bodyBytes: compZip);
        }
        if (uri.path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip') {
          return HglHttpResponse(statusCode: 200, bodyBytes: compZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final sameHostClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: sameHostTransport,
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      final res3 = await sameHostClient.downloadEffect(
        target: HglArchiveTarget.ms60bPlus,
        entry: HglCatalogEntry(
          stem: 'COMP',
          zipFileName: 'COMP.ZIP',
          sourceUrl: Uri.parse(
            'http://example.test/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/ALT/COMP.zip',
          ),
        ),
      );
      expect(res3.zd2ArchiveUri.scheme, equals('https'));
      expect(
        res3.zd2ArchiveUri.path,
        equals('/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/ALT/COMP.ZIP'),
      );

      // External host sourceUrl must NOT be requested; falls back to baseUri + zipFileName.
      final res4 = await sameHostClient.downloadEffect(
        target: HglArchiveTarget.ms60bPlus,
        entry: HglCatalogEntry(
          stem: 'COMP',
          zipFileName: 'COMP.zip',
          sourceUrl: Uri.parse('https://untrusted.other/ZDLF/COMP.zip'),
        ),
      );
      expect(res4.zd2ArchiveUri.host, equals('example.test'));
      expect(
        res4.zd2ArchiveUri.path,
        equals('/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/COMP.zip'),
      );
      expect(
        sameHostTransport.requestedUris.any((u) => u.host == 'untrusted.other'),
        isFalse,
      );
    });

    test('surfaces structured HTTP error and networkUnreachable error kinds', () async {
      final repo = InMemoryCustomEffectRepository();

      final http503Client = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(
            statusCode: 503,
            bodyBytes: Uint8List(0),
            reasonPhrase: 'Service Unavailable',
          ),
        ),
        customEffectRepository: repo,
      );

      await expectLater(
        () => http503Client.fetchCatalog(HglArchiveTarget.ms200dPlus),
        throwsA(
          isA<HglArchiveException>()
              .having((e) => e.kind, 'kind', HglArchiveErrorKind.httpError)
              .having((e) => e.statusCode, 'statusCode', 503),
        ),
      );

      final offlineClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => throw const SocketException('Failed host lookup'),
        ),
        customEffectRepository: repo,
      );

      await expectLater(
        () => offlineClient.fetchCatalog(HglArchiveTarget.ms60bPlus),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.networkUnreachable,
          ),
        ),
      );

      final timeoutClient = HglArchiveClient(
        baseUri: testBaseUri,
        transport: MockHglHttpTransport(
          (_) => throw TimeoutException('Connection timed out'),
        ),
        customEffectRepository: repo,
      );

      await expectLater(
        () => timeoutClient.downloadEffectByStem(
          target: HglArchiveTarget.ms60bPlus,
          stem: 'SHMR_PLT',
        ),
        throwsA(
          isA<HglArchiveException>().having(
            (e) => e.kind,
            'kind',
            HglArchiveErrorKind.networkUnreachable,
          ),
        ),
      );
    });
  });

  group('Local storage auto-pairing & platform paths', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgl_archive_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('saves auto-paired .ZD2 and .ZIC matching FileSystemCustomEffectRepository layout', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final zd2Bytes = buildValidSyntheticZd2(
        effectId: 0x0B000123,
        name: 'SHMR PLT',
        groupByte: 0x0B,
        groupName: 'REVERB',
      );
      final zicBytes = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]);

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/ZDLF/SHMR_PLT.ZIP')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'SHMR_PLT.ZD2': zd2Bytes}),
          );
        }
        if (uri.path.endsWith('/EffectIcon/ZIC/SHMR_PLT.zip')) {
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }
        if (uri.path.endsWith('/EffectIcon/ZIC/SHMR_PLT.ZIP')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'SHMR_PLT.ZIC': zicBytes}),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms60bPlus,
        stem: 'SHMR_PLT',
      );

      // Verify exact files created on disk match manual import conventions
      final jsonFile = File('${customEffectsDir.path}/custom_effects.json');
      final binKey = result.savedEntry.sanitizedBinaryKey;
      final zd2File = File('${customEffectsDir.path}/binaries/$binKey.ZD2');
      final zicFile = File('${customEffectsDir.path}/binaries/$binKey.ZIC');

      expect(await jsonFile.exists(), isTrue);
      expect(await zd2File.exists(), isTrue);
      expect(await zicFile.exists(), isTrue);
      expect(await zd2File.readAsBytes(), equals(zd2Bytes));
      expect(await zicFile.readAsBytes(), equals(zicBytes));

      // Verify a fresh FileSystemCustomEffectRepository reads the auto-paired entry cleanly
      final freshRepo = FileSystemCustomEffectRepository.inDirectory(
        customEffectsDir,
      );
      final loaded = await freshRepo.loadAll();
      expect(loaded.length, equals(1));
      expect(loaded.single.effectId, equals('0x0B000123'));
      expect(loaded.single.sourceFilename, equals('SHMR_PLT.ZD2'));
      expect(loaded.single.zicFilename, equals('SHMR_PLT.ZIC'));
      expect(loaded.single.zicPath, equals('binaries/$binKey.ZIC'));
      expect(loaded.single.hasZic, isTrue);
      expect(
        await freshRepo.loadBinary('0x0B000123', generationTag: 'zoomMsPlus'),
        equals(zd2Bytes),
      );
      expect(
        await freshRepo.loadZic('0x0B000123', generationTag: 'zoomMsPlus'),
        equals(zicBytes),
      );

      // Verify cache helpers distinguish binary-backed vs metadata-only entries
      await freshRepo.upsert(
        CustomEffectEntry(
          effectId: '0x04000999',
          name: 'META ONLY',
          sourceFilename: 'META_ONLY.ZD2',
          generationTag: 'zoomMsPlus',
          importedAt: DateTime.utc(2026, 12, 1),
        ),
      );

      expect(await client.getCachedStems(requireBinary: true), equals({'SHMR_PLT'}));
      expect(
        await client.getCachedStems(requireBinary: false),
        equals({'SHMR_PLT', 'META_ONLY'}),
      );
      final statuses = await client.getCachedEffectStatus();
      expect(statuses['SHMR_PLT']?.hasZd2Binary, isTrue);
      expect(statuses['SHMR_PLT']?.hasZicIcon, isTrue);
      expect(statuses['META_ONLY']?.hasZd2Binary, isFalse);
      expect(statuses['META_ONLY']?.hasZicIcon, isFalse);
    });

    test('resolves platform custom_effects paths for Linux, Windows, macOS, and Android context.filesDir', () async {
      final linuxXdg = AppStoragePaths.forPlatform(
        operatingSystem: 'linux',
        environment: {'XDG_DATA_HOME': '/home/alice/.local/custom-data'},
      );
      expect(
        linuxXdg.customEffectsDir.path,
        equals('/home/alice/.local/custom-data/signal_chain_flutter/custom_effects'),
      );

      final linuxHome = AppStoragePaths.forPlatform(
        operatingSystem: 'linux',
        environment: {'HOME': '/home/alice'},
      );
      expect(
        linuxHome.customEffectsDir.path,
        equals('/home/alice/.local/share/signal_chain_flutter/custom_effects'),
      );

      final windowsAppData = AppStoragePaths.forPlatform(
        operatingSystem: 'windows',
        environment: {'APPDATA': 'C:/Users/Alice/AppData/Roaming'},
      );
      expect(
        windowsAppData.customEffectsDir.path.replaceAll('\\', '/'),
        equals('C:/Users/Alice/AppData/Roaming/signal_chain_flutter/custom_effects'),
      );

      final androidFilesDir = Directory('/data/user/0/com.bassmannate.signal_chain_flutter/files');
      final androidPaths = AppStoragePaths.forPlatform(
        operatingSystem: 'android',
        androidStorageRoot: androidFilesDir,
      );
      expect(
        androidPaths.customEffectsDir.path,
        equals('/data/user/0/com.bassmannate.signal_chain_flutter/files/custom_effects'),
      );

      // Verify HglArchiveClient.forPlatformStorage writes into <androidFilesDir>/custom_effects
      final simulatedAndroidFilesDir = Directory('${tempDir.path}/android_files_dir');
      final zd2Bytes = buildValidSyntheticZd2(effectId: 0x0B000321, name: 'ANDR FX');
      final androidClient = HglArchiveClient.forPlatformStorage(
        operatingSystem: 'android',
        androidStorageRoot: simulatedAndroidFilesDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/ZDLF/ANDR_FX.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'ANDR_FX.ZD2': zd2Bytes}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }),
      );

      await androidClient.downloadEffectByStem(
        target: HglArchiveTarget.ms60bPlus,
        stem: 'ANDR_FX',
      );

      expect(
        await File('${simulatedAndroidFilesDir.path}/custom_effects/custom_effects.json').exists(),
        isTrue,
      );
      expect(await androidClient.isStemCached('ANDR_FX'), isTrue);
    });

    test('DartIoHglHttpTransport performs live loopback HTTP catalog + ZIP + 404 fallback', () async {
      final zd2Bytes = buildValidSyntheticZd2(effectId: 0x06000444, name: 'CHORUS X');
      final zicBytes = Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]);
      final zd2Zip = SimpleZipReader.buildZip({'CHORUS_X.ZD2': zd2Bytes});
      final zicZip = SimpleZipReader.buildZip({'CHORUS_X.ZIC': zicBytes});

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((HttpRequest req) {
        final path = req.uri.path;
        if (path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/HGL_AllZDL.lst') {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('CHORUS_X.ZIP,MODULATION,1.00,Chorus X\r\n');
        } else if (path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/ZDLF/CHORUS_X.ZIP') {
          req.response
            ..statusCode = HttpStatus.ok
            ..add(zd2Zip);
        } else if (path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/CHORUS_X.zip') {
          req.response.statusCode = HttpStatus.notFound;
        } else if (path == '/archive/GUITAR_LAB/HGL_for_MS60B_Plus/EffectIcon/ZIC/CHORUS_X.ZIP') {
          req.response
            ..statusCode = HttpStatus.ok
            ..add(zicZip);
        } else {
          req.response.statusCode = HttpStatus.notFound;
        }
        req.response.close();
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: Directory('${tempDir.path}/live_custom_effects'),
        baseUri: Uri.parse('http://127.0.0.1:${server.port}/archive/GUITAR_LAB/'),
        connectionTimeout: const Duration(seconds: 5),
        requestTimeout: const Duration(seconds: 5),
      );
      addTearDown(client.close);

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms60bPlus);
      expect(catalog.entries.length, equals(1));
      expect(catalog.entries.single.stem, equals('CHORUS_X'));

      final downloaded = await client.downloadEffect(
        target: HglArchiveTarget.ms60bPlus,
        entry: catalog.entries.single,
      );

      expect(downloaded.parsedEffect.name, equals('CHORUS X'));
      expect(
        downloaded.iconStatus,
        equals(HglIconDownloadStatus.downloadedUppercaseZipFallback),
      );
      expect(downloaded.zicBytes, equals(zicBytes));
      expect(await client.isStemCached('CHORUS_X'), isTrue);
    });
  });
}
