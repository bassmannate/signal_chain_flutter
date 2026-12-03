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
  String? fullNameChunk,
  String? descriptionText,
  bool useInfoChunkForDescription = false,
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
  void addSection(String tag, List<int> payload) {
    final secHeader = Uint8List(8);
    secHeader.setRange(0, 4, ascii.encode(tag));
    ByteData.sublistView(secHeader).setUint32(4, payload.length, Endian.little);
    builder
      ..add(secHeader)
      ..add(payload);
  }

  if (fullNameChunk != null && fullNameChunk.isNotEmpty) {
    addSection('NAME', [...utf8.encode(fullNameChunk), 0x00]);
  }
  if (descriptionText != null && descriptionText.isNotEmpty) {
    addSection(
      useInfoChunkForDescription ? 'INFO' : 'TXE1',
      [...utf8.encode(descriptionText), 0x00],
    );
  }
  addSection('PRME', prmeJson);
  builder.add(Uint8List(16)); // standard 16-byte trailer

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

  group('Full .ZD2 Metadata Cache, Local-First Resolution & Throttled Fetch', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgl_meta_client_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('automatically resolves names/descriptions from local .ZD2, EffectCatalogRegistry, and cache without HTTP calls', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final repo = FileSystemCustomEffectRepository.inDirectory(customEffectsDir);

      // 1. Pre-seed local custom-effects library with a .ZD2 binary having NAME + TXE1 chunks
      final localZd2 = buildValidSyntheticZd2(
        effectId: 0x0B000777,
        name: 'SHMR PLT',
        fullNameChunk: 'Shimmer Plate Reverb',
        descriptionText: 'Octave-up ambient shimmer plate.',
      );
      final parsedLocal = Zd2Parser.parse(localZd2, sourceFilename: 'SHMR_PLT.ZD2');
      await repo.upsert(
        CustomEffectEntry.fromParsedZd2(parsedLocal),
        rawBytes: localZd2,
      );

      // 2. Pre-seed hgl_metadata_cache.json with a cached remote entry
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      final seedCache = HglMetadataCache(file: cacheFile);
      seedCache.put(
        HglArchiveTarget.ms60bPlus.directoryName,
        'CACHED_FX',
        const HglEffectMetadata(
          displayName: 'Cached Tape Delay',
          description: 'Previously fetched tape delay.',
        ),
      );
      await seedCache.save();

      // Transport only serves bare stems in HGL_AllZDL.lst (no display names)
      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                'SHMR_PLT.ZIP\r\n'
                'DYN_COMP.ZIP\r\n'
                'CACHED_FX.ZIP\r\n'
                'UNKNOWN_FX.ZIP\r\n',
              ),
            ),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms60bPlus);

      // Exactly 1 HTTP call (catalog index only) — zero .ZIP downloads!
      expect(transport.requestedUris.length, equals(1));
      expect(
        transport.requestedUris.single.path,
        endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst'),
      );

      // Local custom-effects .ZD2 resolved via Zd2Parser.parse
      expect(catalog.findByStem('SHMR_PLT')?.displayName, equals('Shimmer Plate Reverb'));
      expect(
        catalog.findByStem('SHMR_PLT')?.description,
        equals('Octave-up ambient shimmer plate.'),
      );

      // Built-in EffectCatalogRegistry match resolved without HTTP
      expect(catalog.findByStem('DYN_COMP')?.displayName, equals('DYN Comp'));

      // Pre-cached JSON entry resolved without HTTP
      expect(catalog.findByStem('CACHED_FX')?.displayName, equals('Cached Tape Delay'));
      expect(
        catalog.findByStem('CACHED_FX')?.description,
        equals('Previously fetched tape delay.'),
      );

      // Unknown stem remains unresolved
      expect(catalog.findByStem('UNKNOWN_FX')?.displayName, isNull);

      // Verify newly resolved local metadata was persisted to <appStorageDir>/hgl_metadata_cache.json
      final reloadedCache = HglMetadataCache(file: cacheFile);
      await reloadedCache.load();
      expect(
        reloadedCache.get('HGL_for_MS60B_Plus', 'SHMR_PLT')?.displayName,
        equals('Shimmer Plate Reverb'),
      );
      expect(
        reloadedCache.get('HGL_for_MS60B_Plus', 'DYN_COMP')?.displayName,
        equals('DYN Comp'),
      );
    });

    test('downloadEffect updates and persists hgl_metadata_cache.json with parsed .ZD2 metadata', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      final zd2 = buildValidSyntheticZd2(
        effectId: 0x0A000511,
        name: 'TAPE ECO',
        fullNameChunk: 'Analog Tape Echo',
        descriptionText: 'Warm tape saturation echo.',
      );

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/ZDLF/TAPE_ECO.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'TAPE_ECO.ZD2': zd2}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        }),
      );

      final result = await client.downloadEffectByStem(
        target: HglArchiveTarget.ms60bPlus,
        stem: 'TAPE_ECO',
      );

      expect(result.catalogEntry.displayName, equals('Analog Tape Echo'));
      expect(result.catalogEntry.description, equals('Warm tape saturation echo.'));

      expect(await cacheFile.exists(), isTrue);
      final reloaded = HglMetadataCache(file: cacheFile);
      await reloaded.load();
      final cached = reloaded.get('HGL_for_MS60B_Plus', 'TAPE_ECO');
      expect(cached?.displayName, equals('Analog Tape Echo'));
      expect(cached?.description, equals('Warm tape saturation echo.'));
    });

    test('fetchMissingMetadata throttles concurrency, retries .zip/.ZIP 404, skips cached/local stems, persists cache, and never saves .ZD2 to custom library', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      final repo = FileSystemCustomEffectRepository.inDirectory(customEffectsDir);

      // Pre-cache one entry on disk
      final preCache = HglMetadataCache(file: cacheFile);
      preCache.put(
        HglArchiveTarget.ms70cdrPlus.directoryName,
        'ALREADY_CACHED',
        const HglEffectMetadata(
          displayName: 'Already Cached',
          description: 'Skip me',
        ),
      );
      await preCache.save();

      // Build 5 uncached remote .ZD2 ZIPs (one served only on lowercase .zip via 404 fallback)
      final remoteSpecs = <String, ({Uint8List zip, bool lowercaseOnly})>{
        'REM_1': (
          zip: SimpleZipReader.buildZip({
            'REM_1.ZD2': buildValidSyntheticZd2(
              effectId: 0x0B000201,
              name: 'REM ONE',
              fullNameChunk: 'Remote Hall 1',
              descriptionText: 'First remote hall.',
            ),
          }),
          lowercaseOnly: false,
        ),
        'REM_2': (
          zip: SimpleZipReader.buildZip({
            'REM_2.ZD2': buildValidSyntheticZd2(
              effectId: 0x0B000202,
              name: 'REM TWO',
              fullNameChunk: 'Remote Plate 2',
              descriptionText: 'Second remote plate.',
            ),
          }),
          lowercaseOnly: true, // .ZIP -> 404 -> retries .zip -> 200
        ),
        'REM_3': (
          zip: SimpleZipReader.buildZip({
            'REM_3.ZD2': buildValidSyntheticZd2(
              effectId: 0x0B000203,
              name: 'REM THREE',
              fullNameChunk: 'Remote Spring 3',
              descriptionText: 'Third remote spring.',
            ),
          }),
          lowercaseOnly: false,
        ),
        'REM_4': (
          zip: SimpleZipReader.buildZip({
            'REM_4.ZD2': buildValidSyntheticZd2(
              effectId: 0x0B000204,
              name: 'REM FOUR',
              fullNameChunk: 'Remote Room 4',
              descriptionText: 'Fourth remote room.',
            ),
          }),
          lowercaseOnly: false,
        ),
        'REM_5': (
          zip: SimpleZipReader.buildZip({
            'REM_5.ZD2': buildValidSyntheticZd2(
              effectId: 0x0B000205,
              name: 'REM FIVE',
              fullNameChunk: 'Remote Cave 5',
              descriptionText: 'Fifth remote cave.',
            ),
          }),
          lowercaseOnly: false,
        ),
      };

      int inFlight = 0;
      int maxInFlight = 0;

      final transport = MockHglHttpTransport((uri) async {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        try {
          // Small async yield so concurrent workers actually overlap
          await Future<void>.delayed(const Duration(milliseconds: 12));
          for (final specEntry in remoteSpecs.entries) {
            final stem = specEntry.key;
            final spec = specEntry.value;
            if (uri.path.endsWith('/ZDLF/$stem.ZIP')) {
              if (spec.lowercaseOnly) {
                return HglHttpResponse(
                  statusCode: 404,
                  bodyBytes: Uint8List(0),
                  reasonPhrase: 'Not Found',
                );
              }
              return HglHttpResponse(statusCode: 200, bodyBytes: spec.zip);
            }
            if (uri.path.endsWith('/ZDLF/$stem.zip') && spec.lowercaseOnly) {
              return HglHttpResponse(statusCode: 200, bodyBytes: spec.zip);
            }
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        } finally {
          inFlight--;
        }
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      final entries = const [
        HglCatalogEntry(stem: 'ALREADY_CACHED', zipFileName: 'ALREADY_CACHED.ZIP'),
        HglCatalogEntry(stem: 'DYN_COMP', zipFileName: 'DYN_COMP.ZIP'),
        HglCatalogEntry(stem: 'REM_1', zipFileName: 'REM_1.ZIP'),
        HglCatalogEntry(stem: 'REM_2', zipFileName: 'REM_2.ZIP'),
        HglCatalogEntry(stem: 'REM_3', zipFileName: 'REM_3.ZIP'),
        HglCatalogEntry(stem: 'REM_4', zipFileName: 'REM_4.ZIP'),
        HglCatalogEntry(stem: 'REM_5', zipFileName: 'REM_5.ZIP'),
      ];

      final progressEvents = <(int, int)>[];
      final resolved = await client.fetchMissingMetadata(
        HglArchiveTarget.ms70cdrPlus,
        entries,
        concurrency: 2,
        onProgress: (completed, total) => progressEvents.add((completed, total)),
      );

      // Concurrency strictly respected (max 2 in flight)
      expect(maxInFlight, lessThanOrEqualTo(2));
      expect(maxInFlight, greaterThanOrEqualTo(1));

      // Progress reported from (0, 5) to (5, 5)
      expect(progressEvents.first, equals((0, 5)));
      expect(progressEvents.last, equals((5, 5)));
      expect(progressEvents.length, equals(6));

      // Already cached & built-in catalog stems were NEVER requested over HTTP
      expect(
        transport.requestedUris.any((u) => u.path.contains('ALREADY_CACHED')),
        isFalse,
      );
      expect(
        transport.requestedUris.any((u) => u.path.contains('DYN_COMP')),
        isFalse,
      );
      // .ZIP -> 404 -> .zip fallback occurred for REM_2
      expect(
        transport.requestedUris.any((u) => u.path.endsWith('/ZDLF/REM_2.ZIP')),
        isTrue,
      );
      expect(
        transport.requestedUris.any((u) => u.path.endsWith('/ZDLF/REM_2.zip')),
        isTrue,
      );

      // All 7 entries resolved cleanly
      expect(resolved['ALREADY_CACHED']?.displayName, equals('Already Cached'));
      expect(resolved['DYN_COMP']?.displayName, equals('DYN Comp'));
      expect(resolved['REM_1']?.displayName, equals('Remote Hall 1'));
      expect(resolved['REM_2']?.displayName, equals('Remote Plate 2'));
      expect(resolved['REM_2']?.description, equals('Second remote plate.'));
      expect(resolved['REM_5']?.displayName, equals('Remote Cave 5'));

      // CRITICAL: Uncached .ZD2 binaries must NOT be saved into custom-effects library!
      expect(await repo.loadAll(), isEmpty);
      expect(await client.getCachedStems(), isEmpty);
      expect(await Directory('${customEffectsDir.path}/binaries').exists(), isFalse);

      // Updated hgl_metadata_cache.json persisted to disk
      final freshCache = HglMetadataCache(file: cacheFile);
      await freshCache.load();
      expect(
        freshCache.get('HGL_for_MS70CDR_Plus', 'REM_2')?.displayName,
        equals('Remote Plate 2'),
      );

      // Second call makes ZERO HTTP requests
      final beforeSecondCount = transport.requestedUris.length;
      final secondProgress = <(int, int)>[];
      await client.fetchMissingMetadata(
        HglArchiveTarget.ms70cdrPlus,
        entries,
        onProgress: (c, t) => secondProgress.add((c, t)),
      );
      expect(transport.requestedUris.length, equals(beforeSecondCount));
      expect(secondProgress, equals([(0, 0)]));
    });

    test('resolveLocalMetadata resolves built-in MS-200D+ catalog stems with zero HTTP calls and evicts stale CMN 0 cache entries', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');

      // Seed stale "CMN 0" cache entries for MS-200D+
      await cacheFile.writeAsString(
        jsonEncode({
          'version': 1,
          'entries': {
            'HGL_for_MS200D_Plus/FAT_BOOST': {
              'displayName': 'CMN 0',
              'description': 'Stale placeholder',
            },
            'HGL_for_MS200D_Plus/UNKNOWN_MS200': {
              'displayName': 'CMN 0',
            },
          },
        }),
      );

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                'FAT_BOOST.ZIP\r\n'
                'GOLD_DRV.ZIP\r\n'
                'TS_DRIVE.ZIP\r\n'
                'UNKNOWN_MS200.ZIP\r\n',
              ),
            ),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms200dPlus);

      // Only the single catalog index HTTP request was executed
      expect(transport.requestedUris.length, equals(1));

      // Known MS-200D+ stems resolved locally from built-in catalog data
      expect(catalog.findByStem('FAT_BOOST')?.displayName, equals('FAT BOOST'));
      expect(catalog.findByStem('GOLD_DRV')?.displayName, equals('GOLD DRIVE'));
      expect(catalog.findByStem('TS_DRIVE')?.displayName, equals('TS DRIVE'));

      // Stale CMN 0 entry for unknown stem was evicted back to unresolved state
      expect(catalog.findByStem('UNKNOWN_MS200')?.displayName, isNull);
    });

    test('fetchMissingMetadata(forceRefresh: true) re-fetches and overwrites cached .ZD2 displayName and description for all entries', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
      final repo = FileSystemCustomEffectRepository.inDirectory(customEffectsDir);

      // Seed existing cached metadata for both entries
      final seedCache = HglMetadataCache(file: cacheFile);
      seedCache.put(
        HglArchiveTarget.ms200dPlus.directoryName,
        'CUSTOM_A',
        const HglEffectMetadata(
          displayName: 'Old Name A',
          description: 'Old description A',
        ),
      );
      seedCache.put(
        HglArchiveTarget.ms200dPlus.directoryName,
        'CUSTOM_B',
        const HglEffectMetadata(
          displayName: 'Old Name B',
          description: 'Stale description B',
        ),
      );
      await seedCache.save();

      // Build refreshed .ZD2 binaries with real 0x64 titles + TXE1 (CUSTOM_B has no TXE1)
      final refreshedAZd2 = buildValidSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x02000A01,
        name: 'NEW DRV A',
        descriptionText: 'Fresh TXE1 description A.',
      );
      final refreshedBZd2 = buildValidSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x02000A02,
        name: 'NEW DRV B',
      );

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/ZDLF/CUSTOM_A.ZIP')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'CUSTOM_A.ZD2': refreshedAZd2}),
          );
        }
        if (uri.path.endsWith('/ZDLF/CUSTOM_B.ZIP')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'CUSTOM_B.ZD2': refreshedBZd2}),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      const entries = [
        HglCatalogEntry(
          stem: 'CUSTOM_A',
          zipFileName: 'CUSTOM_A.ZIP',
          displayName: 'Old Name A',
          description: 'Old description A',
        ),
        HglCatalogEntry(
          stem: 'CUSTOM_B',
          zipFileName: 'CUSTOM_B.ZIP',
          displayName: 'Old Name B',
          description: 'Stale description B',
        ),
      ];

      // With forceRefresh: false -> 0 HTTP calls since both are already cached
      await client.fetchMissingMetadata(
        HglArchiveTarget.ms200dPlus,
        entries,
        forceRefresh: false,
      );
      expect(transport.requestedUris, isEmpty);

      // With forceRefresh: true -> re-fetches both and overwrites cache
      final progress = <(int, int)>[];
      final refreshed = await client.fetchMissingMetadata(
        HglArchiveTarget.ms200dPlus,
        entries,
        forceRefresh: true,
        onProgress: (c, t) => progress.add((c, t)),
      );

      expect(transport.requestedUris.length, equals(2));
      expect(progress.first, equals((0, 2)));
      expect(progress.last, equals((2, 2)));
      expect(refreshed['CUSTOM_A']?.displayName, equals('NEW DRV A'));
      expect(
        refreshed['CUSTOM_A']?.description,
        equals('Fresh TXE1 description A.'),
      );
      expect(refreshed['CUSTOM_B']?.displayName, equals('NEW DRV B'));
      expect(refreshed['CUSTOM_B']?.description, isNull);

      // Persisted cache reflects overwritten values and custom library stays untouched
      final reloaded = HglMetadataCache(file: cacheFile);
      await reloaded.load();
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'CUSTOM_A')?.displayName,
        equals('NEW DRV A'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'CUSTOM_A')?.description,
        equals('Fresh TXE1 description A.'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'CUSTOM_B')?.displayName,
        equals('NEW DRV B'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'CUSTOM_B')?.description,
        isNull,
      );
      expect(await repo.loadAll(), isEmpty);
    });

    test('resolves MS-200D+ catalog entries by 32-bit effectId (0x1000100, 0x1000110, 0x1000120) immediately with zero .ZIP HTTP requests and upgrades stale stem-identical cache entries', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');

      // Seed stale stem-identical cache entries (one with TXE1 description, one without)
      await cacheFile.writeAsString(
        jsonEncode({
          'version': 1,
          'entries': {
            'HGL_for_MS200D_Plus/COESC5G1': {
              'displayName': 'COESC5G1',
              'description': 'This booster creates a sound with a mid scoop.',
            },
            'HGL_for_MS200D_Plus/COEMC6G1': {
              'displayName': 'COEMC6G1',
            },
          },
        }),
      );

      final catalogJson = jsonEncode({
        'modelId': '0x25',
        'modelName': 'MS-200D+',
        'list': [
          {
            'effectId': '0x1000100',
            'fileName': 'COESC5G1.ZIP',
            'version': '1.00',
          },
          {
            'id': '0x1000110',
            'fileName': 'COEMC6G1.ZIP',
            'version': '1.00',
          },
          {
            'fxid': 0x1000120,
            'fileName': 'COEHC6G1.ZIP',
            'version': '1.00',
          },
        ],
      });

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst')) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(utf8.encode(catalogJson)),
          );
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      final catalog = await client.fetchCatalog(HglArchiveTarget.ms200dPlus);

      // Only the single HGL_AllZDL.lst catalog request was made (zero .ZIP downloads)
      expect(transport.requestedUris.length, equals(1));
      expect(
        transport.requestedUris.single.path,
        endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst'),
      );

      // All three MS-200D+ entries resolved immediately from zoom_ms200d_plus_catalog_data.dart
      final coesc = catalog.findByStem('COESC5G1');
      final coemc = catalog.findByStem('COEMC6G1');
      final coehc = catalog.findByStem('COEHC6G1');

      expect(coesc?.displayName, equals('V SHAPE BOOST'));
      expect(
        coesc?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );
      expect(coemc?.displayName, equals('Z BOOST'));
      expect(coehc?.displayName, equals('BRIGHT BOOST'));

      // Persisted cache upgraded cleanly with human-readable names & preserved description
      final reloaded = HglMetadataCache(file: cacheFile);
      await reloaded.load();
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'COESC5G1')?.displayName,
        equals('V SHAPE BOOST'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'COESC5G1')?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'COEMC6G1')?.displayName,
        equals('Z BOOST'),
      );
      expect(
        reloaded.get('HGL_for_MS200D_Plus', 'COEHC6G1')?.displayName,
        equals('BRIGHT BOOST'),
      );
    });

    test('downloading and running Fetch Full Names / Refresh Names on MS-200D+ .ZD2 with stem-identical 0x64 preserves human catalog name alongside TXE1 description', () async {
      final customEffectsDir = Directory('${tempDir.path}/custom_effects');
      final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');

      // Realistic MS-200D+ .ZD2: offset 0x60 = 0x01000100, offset 0x64 = "COESC5G1"
      final coescZd2 = buildValidSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x01000100,
        name: 'COESC5G1',
        groupByte: 0x01,
        groupName: 'BOOST',
        descriptionText: 'This booster creates a sound with a mid scoop.',
      );
      final coescZip = SimpleZipReader.buildZip({'COESC5G1.ZD2': coescZd2});

      // Unknown non-catalog .ZD2 whose 0x64 also equals its stem
      final unknownCodeZd2 = buildValidSyntheticZd2(
        targetMask: 0x00000100,
        effectId: 0x01009999,
        name: 'ZZCODE99',
        groupByte: 0x01,
        groupName: 'BOOST',
        descriptionText: 'Unmapped code-only booster.',
      );
      final unknownCodeZip = SimpleZipReader.buildZip({
        'ZZCODE99.ZD2': unknownCodeZd2,
      });

      final transport = MockHglHttpTransport((uri) {
        if (uri.path.endsWith('/ZDLF/COESC5G1.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: coescZip);
        }
        if (uri.path.endsWith('/ZDLF/ZZCODE99.ZIP')) {
          return HglHttpResponse(statusCode: 200, bodyBytes: unknownCodeZip);
        }
        return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      });

      final client = HglArchiveClient.forDirectory(
        customEffectsDirectory: customEffectsDir,
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: transport,
      );

      // 1. Fetch Full Names on bare stem (without effectId in HGL_AllZDL.lst)
      //    resolves "V SHAPE BOOST" from .ZD2 offset 0x60 alongside TXE1 description
      const bareEntries = [
        HglCatalogEntry(stem: 'COESC5G1', zipFileName: 'COESC5G1.ZIP'),
        HglCatalogEntry(stem: 'ZZCODE99', zipFileName: 'ZZCODE99.ZIP'),
      ];

      final fetched = await client.fetchMissingMetadata(
        HglArchiveTarget.ms200dPlus,
        bareEntries,
      );

      expect(fetched['COESC5G1']?.displayName, equals('V SHAPE BOOST'));
      expect(
        fetched['COESC5G1']?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );

      // Non-catalog stem-identical code stores ONLY description, never "ZZCODE99" as displayName
      expect(fetched['ZZCODE99']?.displayName, isNull);
      expect(fetched['ZZCODE99']?.description, equals('Unmapped code-only booster.'));

      // 2. Refresh Names (forceRefresh: true) preserves "V SHAPE BOOST" + TXE1 description
      final refreshed = await client.fetchMissingMetadata(
        HglArchiveTarget.ms200dPlus,
        const [
          HglCatalogEntry(
            stem: 'COESC5G1',
            zipFileName: 'COESC5G1.ZIP',
            effectId: 0x01000100,
            displayName: 'V SHAPE BOOST',
          ),
        ],
        forceRefresh: true,
      );
      expect(refreshed['COESC5G1']?.displayName, equals('V SHAPE BOOST'));
      expect(
        refreshed['COESC5G1']?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );

      // 3. downloadEffect preserves "V SHAPE BOOST" on catalogEntry, savedEntry, and cache
      final downloadResult = await client.downloadEffect(
        target: HglArchiveTarget.ms200dPlus,
        entry: const HglCatalogEntry(
          stem: 'COESC5G1',
          zipFileName: 'COESC5G1.ZIP',
          effectId: 0x01000100,
        ),
      );
      expect(downloadResult.catalogEntry.displayName, equals('V SHAPE BOOST'));
      expect(
        downloadResult.catalogEntry.description,
        equals('This booster creates a sound with a mid scoop.'),
      );
      expect(downloadResult.savedEntry.name, equals('V SHAPE BOOST'));

      final reloadedCache = HglMetadataCache(file: cacheFile);
      await reloadedCache.load();
      expect(
        reloadedCache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.displayName,
        equals('V SHAPE BOOST'),
      );
      expect(
        reloadedCache.get('HGL_for_MS200D_Plus', 'COESC5G1')?.description,
        equals('This booster creates a sound with a mid scoop.'),
      );
      expect(
        reloadedCache.get('HGL_for_MS200D_Plus', 'ZZCODE99')?.displayName,
        isNull,
      );
      expect(
        reloadedCache.get('HGL_for_MS200D_Plus', 'ZZCODE99')?.description,
        equals('Unmapped code-only booster.'),
      );
    });

    test('prioritizes selected target DeviceFamily before cross-family MS+ effectId fallback', () async {
      final client = HglArchiveClient(
        baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
        transport: MockHglHttpTransport(
          (_) => HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0)),
        ),
        customEffectRepository: InMemoryCustomEffectRepository(),
      );

      // 0x01000010 is "FAT BOOST" on MS-200D+ and "DYN Comp" on MS-60B+
      const sharedIdEntry = [
        HglCatalogEntry(
          stem: 'CODE0010',
          zipFileName: 'CODE0010.ZIP',
          effectId: 0x01000010,
        ),
      ];

      final ms200dMeta = await client.resolveLocalMetadata(
        HglArchiveTarget.ms200dPlus,
        sharedIdEntry,
      );
      final ms60bMeta = await client.resolveLocalMetadata(
        HglArchiveTarget.ms60bPlus,
        sharedIdEntry,
      );

      expect(ms200dMeta['CODE0010']?.displayName, equals('FAT BOOST'));
      expect(ms60bMeta['CODE0010']?.displayName, equals('DYN Comp'));

      // MS-80IR+ (deviceFamily == null) falls back across all MS+ catalogs
      final ms80irMeta = await client.resolveLocalMetadata(
        HglArchiveTarget.ms80irPlus,
        const [
          HglCatalogEntry(
            stem: 'COESC5G1',
            zipFileName: 'COESC5G1.ZIP',
            effectId: 0x01000100,
          ),
        ],
      );
      expect(ms80irMeta['COESC5G1']?.displayName, equals('V SHAPE BOOST'));
    });
  });
}
