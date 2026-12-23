import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_archive_client.dart';
import 'package:signal_chain_flutter/core/archive/hgl_catalog.dart';
import 'package:signal_chain_flutter/core/import/simple_zip_reader.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/file_system_custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/flst_backup_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zem_effect_database.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/custom_effects_dialog.dart';
import 'package:signal_chain_flutter/features/editor/hgl_archive_browser_dialog.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/features/theme/studio_theme.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';
import 'package:signal_chain_flutter/protocols/zoom_onboard_effect_manager.dart';

import '../../core/zd2/flst_seq_parser_test.dart';
import '../../helpers/mock_zoom_flash_device.dart';

Uint8List _buildSyntheticZd2({
  int targetMask = 0x00000080,
  String version = '1.10',
  int groupByte = 0x0B,
  required int effectId,
  required String name,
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
  builder.add(Uint8List(16));

  final bytes = builder.toBytes();
  final crc = Zd2Parser.calculatePayloadChecksum(
    bytes,
    exclude16ByteTrailer: true,
  );
  ByteData.sublistView(bytes).setUint32(0x08, crc, Endian.little);
  return bytes;
}

class _MockHglHttpTransport extends HglHttpTransport {
  FutureOr<HglHttpResponse> Function(Uri uri) handler;
  final List<Uri> requestedUris = [];

  _MockHglHttpTransport(this.handler);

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

Future<void> _settleRealIo(WidgetTester tester) async {
  // Drive both real OS disk I/O (FileSystemCustomEffectRepository) and FakeAsync
  // microtasks until any in-flight loading/download spinners complete.
  for (int i = 0; i < 120; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (i >= 8 && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  // Flush any trailing post-setState repository availability checks (e.g. hasZic).
  for (int i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

void main() {
  final testBaseUri = Uri.parse('https://example.test/archive/GUITAR_LAB/');

  setUp(() {
    EffectCatalogRegistry.reset();
    EffectCatalogRegistry.ensureInitialized();
  });

  tearDown(() {
    EffectCatalogRegistry.clearCustomEffects();
  });

  group('HglArchiveBrowserDialog — Model Selector, Search, Filters & Badges', () {
    testWidgets(
      'defaults to matched connected device family or MS-60B+, renders MS-200D+ without MS-90LP+, shows MS-80IR+ helper note, and parses Zoom JSON catalogs',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_models_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final repo = FileSystemCustomEffectRepository.inDirectory(tempDir);

        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS70CDR_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
                    'modelId': '0x26',
                    'modelName': 'MS-70CDR+',
                    'effects': [
                      {
                        'fileName': 'SHMR_PLT.ZIP',
                        'name': 'Shimmer Plate',
                        'version': '1.10',
                        'type': 'REVERB',
                        'url':
                            'http://www.zoom.co.jp/archive/GUITAR_LAB/HGL_for_MS70CDR_Plus/ZDLF/SHMR_PLT.ZIP',
                      },
                    ],
                  }),
                ),
              ),
            );
          }
          if (uri.path.endsWith('/HGL_for_MS80IR_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
                    'modelId': '0x28',
                    'modelName': 'MS-80IR+',
                    'effects': [
                      {
                        'fileName': 'ROOM_RVB.zip',
                        'name': 'Studio Room',
                        'version': '1.00',
                        'type': 'REVERB',
                      },
                      {
                        'fileName': 'US_CLEAN.zir',
                        'name': 'US Clean IR',
                        'version': '1.00',
                        'type': 'AMP',
                      },
                    ],
                  }),
                ),
              ),
            );
          }
          if (uri.path.endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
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
                    ],
                  }),
                ),
              ),
            );
          }
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                json.encode({
                  'modelId': '0x27',
                  'modelName': 'MS-60B+',
                  'list': [
                    {
                      'fileName': 'BASS_DRV.ZIP',
                      'name': 'Bass Drive',
                      'version': '1.00',
                      'type': 'DRIVE',
                    },
                  ],
                }),
              ),
            ),
          );
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        // 1. Unmatched family (Line 6) resolves to MS-60B+; MS-200D+ resolves to ms200dPlus
        expect(
          HglArchiveBrowserDialog.resolveInitialTarget(
            connectedDeviceFamily: DeviceFamily.line6BassPodPro,
          ),
          equals(HglArchiveTarget.ms60bPlus),
        );
        expect(
          HglArchiveBrowserDialog.resolveInitialTarget(
            connectedDeviceFamily: DeviceFamily.zoomMs200dPlus,
          ),
          equals(HglArchiveTarget.ms200dPlus),
        );
        // Null (disconnected) resolves to MS-60B+
        expect(
          HglArchiveBrowserDialog.resolveInitialTarget(),
          equals(HglArchiveTarget.ms60bPlus),
        );

        // 2. Matched connected family (MS-70CDR+) selects MS-70CDR+ initially
        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
                connectedDeviceFamily: DeviceFamily.zoomMs70cdrPlus,
              ),
            ),
          ),
        );
        await _settleRealIo(tester);
        expect(tester.takeException(), isNull);

        // All 5 presets rendered (including MS-200D+ and excluding MS-90LP+)
        for (final preset in HglArchiveTarget.presets) {
          expect(
            find.byKey(Key('hgl_target_chip_${preset.id}')),
            findsOneWidget,
          );
        }
        expect(
          find.byKey(const Key('hgl_target_chip_ms200d_plus')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hgl_target_chip_ms90lp_plus')),
          findsNothing,
        );
        expect(find.text('MS-90LP+'), findsNothing);
        expect(find.byKey(const Key('hgl_ms80ir_helper_note')), findsNothing);

        final cdrChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('hgl_target_chip_ms70cdr_plus')),
        );
        expect(cdrChip.selected, isTrue);
        expect(find.text('Shimmer Plate'), findsOneWidget);

        // Switch to MS-80IR+ -> shows .ZIR/.ZD2 helper note and lists only .ZD2/.zip effects
        await tester.tap(find.byKey(const Key('hgl_target_chip_ms80ir_plus')));
        await _settleRealIo(tester);

        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const Key('hgl_target_chip_ms80ir_plus')),
              )
              .selected,
          isTrue,
        );
        expect(find.byKey(const Key('hgl_ms80ir_helper_note')), findsOneWidget);
        expect(find.textContaining('.ZIR'), findsOneWidget);
        expect(find.textContaining('.ZD2'), findsWidgets);
        expect(find.text('Studio Room'), findsOneWidget);
        expect(find.text('US Clean IR'), findsNothing);
        expect(find.text('Shimmer Plate'), findsNothing);

        // Switch to MS-200D+ -> hides MS-80IR+ helper note and loads drive effects
        await tester.tap(find.byKey(const Key('hgl_target_chip_ms200d_plus')));
        await _settleRealIo(tester);
        expect(find.byKey(const Key('hgl_ms80ir_helper_note')), findsNothing);
        expect(find.text('Gold Drive'), findsOneWidget);

        // Manual catalog refresh button re-queries current model catalog
        final countBeforeRefresh = transport.requestedUris.length;
        await tester.tap(find.byKey(const Key('hgl_refresh_catalog_button')));
        await _settleRealIo(tester);
        expect(transport.requestedUris.length, equals(countBeforeRefresh + 1));
        expect(
          transport.requestedUris.last.path,
          endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst'),
        );
      },
    );

    testWidgets(
      'displays Cached, ZIC Paired, No ZIC, and Available badges and filters by stem/displayName and status chips',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_badges_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final repo = FileSystemCustomEffectRepository.inDirectory(tempDir);

        // Pre-populate temp-dir repo with:
        // 1) SHMR_PLT (.ZD2 + .ZIC paired)
        // 2) TAPE_DLY (.ZD2 cached without .ZIC)
        final shmrZd2 = _buildSyntheticZd2(
          effectId: 0x0B000777,
          name: 'SHMR PLT',
        );
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x01]);
        final tapeZd2 = _buildSyntheticZd2(
          effectId: 0x0A000555,
          name: 'TAPE DLY',
          groupByte: 0x0A,
          groupName: 'DELAY',
        );

        await tester.runAsync(() async {
          final parsedShmr = Zd2Parser.parse(
            shmrZd2,
            sourceFilename: 'SHMR_PLT.ZD2',
          );
          await repo.upsert(
            CustomEffectEntry.fromParsedZd2(parsedShmr).copyWith(
              zicFilename: 'SHMR_PLT.ZIC',
            ),
            rawBytes: shmrZd2,
            zicBytes: shmrZic,
          );

          final parsedTape = Zd2Parser.parse(
            tapeZd2,
            sourceFilename: 'TAPE_DLY.ZD2',
          );
          await repo.upsert(
            CustomEffectEntry.fromParsedZd2(parsedTape),
            rawBytes: tapeZd2,
          );
        });

        final transport = _MockHglHttpTransport((uri) {
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                'SHMR_PLT.ZIP,REVERB,1.10,Shimmer Plate\r\n'
                'TAPE_DLY.ZIP,DELAY,1.00,Vintage Tape\r\n'
                'CHORUS_X.ZIP,MODULATION,1.20,Stereo Chorus X\r\n',
              ),
            ),
          );
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await _settleRealIo(tester);

        // Verify per-row cache & ZIC badges + action labels
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_cache_badge_SHMR_PLT')),
            matching: find.text('Cached'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zic_badge_SHMR_PLT')),
            matching: find.text('ZIC Paired'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_download_button_SHMR_PLT')),
            matching: find.text('Re-download'),
          ),
          findsOneWidget,
        );

        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_cache_badge_TAPE_DLY')),
            matching: find.text('Cached'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zic_badge_TAPE_DLY')),
            matching: find.text('No ZIC'),
          ),
          findsOneWidget,
        );

        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_cache_badge_CHORUS_X')),
            matching: find.text('Available'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hgl_zic_badge_CHORUS_X')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_download_button_CHORUS_X')),
            matching: find.text('Download'),
          ),
          findsOneWidget,
        );

        // Filter by status: Available -> only CHORUS_X
        await tester.tap(find.byKey(const Key('hgl_filter_available')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_CHORUS_X')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_SHMR_PLT')), findsNothing);
        expect(find.byKey(const Key('hgl_entry_row_TAPE_DLY')), findsNothing);

        // Filter by status: Cached -> SHMR_PLT and TAPE_DLY
        await tester.tap(find.byKey(const Key('hgl_filter_cached')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_SHMR_PLT')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_TAPE_DLY')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_CHORUS_X')), findsNothing);

        // Reset to All, test instant search by stem ('tape_dly')
        await tester.tap(find.byKey(const Key('hgl_filter_all')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('hgl_search_input')),
          'tape_dly',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_TAPE_DLY')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_SHMR_PLT')), findsNothing);
        expect(find.byKey(const Key('hgl_entry_row_CHORUS_X')), findsNothing);

        // Search by displayName ('Stereo Chorus')
        await tester.enterText(
          find.byKey(const Key('hgl_search_input')),
          'Stereo Chorus',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_CHORUS_X')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_TAPE_DLY')), findsNothing);

        // Clear search button restores all 3 rows
        await tester.tap(find.byKey(const Key('hgl_search_clear_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_SHMR_PLT')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_TAPE_DLY')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_CHORUS_X')), findsOneWidget);
      },
    );
  });

  group('HglArchiveBrowserDialog — Single, Batch Download & Network Retry', () {
    testWidgets(
      'single download shows per-row spinner, saves auto-paired .ZD2 + .ZIC to temp dir, and updates badge to Cached + ZIC Paired',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_single_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final repo = FileSystemCustomEffectRepository.inDirectory(tempDir);

        final chorusZd2 = _buildSyntheticZd2(
          effectId: 0x06000444,
          name: 'CHORUS X',
          groupByte: 0x06,
          groupName: 'MODULATION',
        );
        final chorusZic = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]);
        final zd2Gate = Completer<HglHttpResponse>();

        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode('CHORUS_X.ZIP,MODULATION,1.00,Chorus X\r\n'),
              ),
            );
          }
          if (uri.path.endsWith('/ZDLF/CHORUS_X.ZIP')) {
            return zd2Gate.future;
          }
          if (uri.path.endsWith('/EffectIcon/ZIC/CHORUS_X.zip')) {
            return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
          }
          if (uri.path.endsWith('/EffectIcon/ZIC/CHORUS_X.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'CHORUS_X.ZIC': chorusZic}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await _settleRealIo(tester);

        // Tap single Download button -> shows per-row spinner while in flight
        await tester.tap(find.byKey(const Key('hgl_download_button_CHORUS_X')));
        await tester.pump();
        expect(find.byKey(const Key('hgl_row_spinner_CHORUS_X')), findsOneWidget);

        // Release download response
        zd2Gate.complete(
          HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'CHORUS_X.ZD2': chorusZd2}),
          ),
        );
        await _settleRealIo(tester);

        // Spinner gone; row now shows Cached + ZIC Paired + Re-download
        expect(find.byKey(const Key('hgl_row_spinner_CHORUS_X')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_cache_badge_CHORUS_X')),
            matching: find.text('Cached'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zic_badge_CHORUS_X')),
            matching: find.text('ZIC Paired'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_download_button_CHORUS_X')),
            matching: find.text('Re-download'),
          ),
          findsOneWidget,
        );

        // Verify files persisted on disk in tempDir
        await tester.runAsync(() async {
          final entries = await repo.loadAll();
          expect(entries.length, equals(1));
          expect(entries.single.zicFilename, equals('CHORUS_X.ZIC'));
          expect(
            await repo.loadBinary('0x06000444', generationTag: 'zoomMsPlus'),
            equals(chorusZd2),
          );
          expect(
            await repo.loadZic('0x06000444', generationTag: 'zoomMsPlus'),
            equals(chorusZic),
          );
        });
      },
    );

    testWidgets(
      'multi-select batch download shows sequential progress (Downloading X of N...) and collects per-item errors without aborting remaining items',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        final fxOneZd2 = _buildSyntheticZd2(effectId: 0x0B000101, name: 'FX ONE');
        final fxThreeZd2 = _buildSyntheticZd2(
          effectId: 0x0B000103,
          name: 'FX THREE',
        );
        final fxOneZic = Uint8List.fromList([0x01, 0x02, 0x03]);

        final gateOne = Completer<HglHttpResponse>();
        final gateThree = Completer<HglHttpResponse>();

        final transport = _MockHglHttpTransport((uri) {
          final p = uri.path;
          if (p.endsWith('/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  'FX_ONE.ZIP,REVERB,1.00,Effect One\r\n'
                  'FX_BROKEN.ZIP,DRIVE,1.00,Broken Effect\r\n'
                  'FX_THREE.ZIP,DELAY,1.00,Effect Three\r\n',
                ),
              ),
            );
          }
          if (p.endsWith('/ZDLF/FX_ONE.ZIP')) return gateOne.future;
          if (p.endsWith('/EffectIcon/ZIC/FX_ONE.zip')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'FX_ONE.ZIC': fxOneZic}),
            );
          }
          if (p.endsWith('/ZDLF/FX_BROKEN.ZIP')) {
            return HglHttpResponse(
              statusCode: 500,
              bodyBytes: Uint8List(0),
              reasonPhrase: 'Internal Server Error',
            );
          }
          if (p.endsWith('/ZDLF/FX_THREE.ZIP')) return gateThree.future;
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select all 3 items via checkboxes
        await tester.tap(find.byKey(const Key('hgl_select_checkbox_FX_ONE')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('hgl_select_checkbox_FX_BROKEN')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('hgl_select_checkbox_FX_THREE')));
        await tester.pump();

        expect(find.text('Download Selected (3)'), findsOneWidget);

        // Start batch download -> pauses on item 1
        await tester.tap(find.byKey(const Key('hgl_download_selected_button')));
        await tester.pump();

        expect(
          find.byKey(const Key('hgl_batch_progress_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Downloading 1 of 3...'), findsOneWidget);
        expect(find.byKey(const Key('hgl_row_spinner_FX_ONE')), findsOneWidget);

        // Complete item 1 -> item 2 fails with HTTP 500 -> advances to item 3 without aborting!
        gateOne.complete(
          HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'FX_ONE.ZD2': fxOneZd2}),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.textContaining('Downloading 3 of 3...'), findsOneWidget);
        expect(
          find.byKey(const Key('hgl_row_spinner_FX_THREE')),
          findsOneWidget,
        );

        // Complete item 3
        gateThree.complete(
          HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'FX_THREE.ZD2': fxThreeZd2}),
          ),
        );
        await tester.pumpAndSettle();

        // Verify partial-error summary & outcomes
        expect(
          find.byKey(const Key('hgl_download_outcomes_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Downloaded 2 of 3 selected effects (1 failed).'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('hgl_outcome_FX_ONE')), findsOneWidget);
        expect(find.byKey(const Key('hgl_outcome_FX_BROKEN')), findsOneWidget);
        expect(find.textContaining('HTTP 500'), findsOneWidget);
        expect(find.byKey(const Key('hgl_outcome_FX_THREE')), findsOneWidget);

        // Both valid effects persisted; failed effect stays checked for easy retry
        expect((await repo.loadAll()).length, equals(2));
        expect(await client.getCachedStems(), equals({'FX_ONE', 'FX_THREE'}));
        expect(
          tester
              .widget<Checkbox>(
                find.byKey(const Key('hgl_select_checkbox_FX_BROKEN')),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<Checkbox>(
                find.byKey(const Key('hgl_select_checkbox_FX_ONE')),
              )
              .value,
          isFalse,
        );
      },
    );

    testWidgets(
      'renders networkUnreachable, httpError, and malformed-JSON invalidCatalog states and recovers on Retry',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        int attempt = 0;

        final transport = _MockHglHttpTransport((uri) {
          attempt++;
          if (attempt == 1) {
            throw const SocketException('No route to host');
          }
          if (attempt == 2) {
            return HglHttpResponse(
              statusCode: 503,
              bodyBytes: Uint8List(0),
              reasonPhrase: 'Service Unavailable',
            );
          }
          if (attempt == 3) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode('{"modelId": "0x27", "list": [{"fileName": "COMP.zip"'),
              ),
            );
          }
          return HglHttpResponse(
            statusCode: 200,
            bodyBytes: Uint8List.fromList(
              utf8.encode(
                json.encode({
                  'modelId': '0x27',
                  'modelName': 'MS-60B+',
                  'list': [
                    {
                      'fileName': 'SHMR_PLT.ZIP',
                      'name': 'Shimmer Plate',
                      'version': '1.10',
                      'type': 'REVERB',
                    },
                  ],
                }),
              ),
            ),
          );
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Attempt 1: networkUnreachable
        expect(find.byKey(const Key('hgl_catalog_error_state')), findsOneWidget);
        expect(find.text('Unable to Reach Zoom Archive'), findsOneWidget);
        expect(find.textContaining('No route to host'), findsOneWidget);

        // Tap Retry -> Attempt 2: HTTP 503
        await tester.tap(find.byKey(const Key('hgl_catalog_retry_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_catalog_error_state')), findsOneWidget);
        expect(find.text('Archive Server Error (HTTP 503)'), findsOneWidget);

        // Tap Retry -> Attempt 3: malformed JSON -> Invalid Archive Catalog error
        await tester.tap(find.byKey(const Key('hgl_catalog_retry_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_catalog_error_state')), findsOneWidget);
        expect(find.text('Invalid Archive Catalog'), findsOneWidget);
        expect(find.textContaining('JSON'), findsOneWidget);

        // Tap Retry -> Attempt 4: valid JSON HTTP 200 success
        await tester.tap(find.byKey(const Key('hgl_catalog_retry_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_catalog_error_state')), findsNothing);
        expect(find.byKey(const Key('hgl_entry_row_SHMR_PLT')), findsOneWidget);
        expect(find.text('Shimmer Plate'), findsOneWidget);
      },
    );
  });

  group('CustomEffectsDialog Integration & Parent Library Refresh', () {
    testWidgets(
      'Browse Zoom Archive defaults to connected pedal family, downloads auto-paired .ZD2 + .ZIC into temp dir, and refreshes CustomEffectsDialog immediately',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_parent_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final customRepo = FileSystemCustomEffectRepository.inDirectory(tempDir);

        final midiTransport = MockMidiTransport();
        const ms50gPort = MidiPortDescriptor(
          id: 'zoom_ms50gp',
          name: 'ZOOM MS-50G+',
          manufacturer: 'Zoom Corporation',
          isInput: true,
          isOutput: true,
        );
        midiTransport.addPort(ms50gPort);

        final connection = DeviceConnectionController(
          transport: midiTransport,
          defaultFamily: DeviceFamily.zoomMs50gPlus,
          enableHotPlugPolling: false,
          isTest: true,
        );
        connection.setCustomEffectRepository(customRepo);

        final editor = PatchEditorController(
          transport: midiTransport,
          connectionController: connection,
          initialPatch: const Patch(
            id: 'test_patch',
            name: 'Init',
            deviceFamily: DeviceFamily.zoomMs50gPlus,
            slots: [],
          ),
        );
        editor.setCustomEffectRepository(customRepo);

        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await midiTransport.dispose();
        });

        await connection.connect(
          ms50gPort,
          explicitFamily: DeviceFamily.zoomMs50gPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: false,
        );

        final shmrZd2 = _buildSyntheticZd2(
          effectId: 0x0B000777,
          name: 'SHMR PLT',
          groupByte: 0x0B,
          groupName: 'REVERB',
        );
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x99]);

        final httpTransport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS50G_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode('SHMR_PLT.ZIP,REVERB,1.10,Shimmer Plate\r\n'),
              ),
            );
          }
          if (uri.path.endsWith('/HGL_for_MS50G_Plus/ZDLF/SHMR_PLT.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'SHMR_PLT.ZD2': shmrZd2}),
            );
          }
          if (uri.path.endsWith('/HGL_for_MS50G_Plus/EffectIcon/ZIC/SHMR_PLT.zip')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'SHMR_PLT.ZIC': shmrZic}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final archiveClient = HglArchiveClient(
          baseUri: testBaseUri,
          transport: httpTransport,
          customEffectRepository: customRepo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: editor,
                repository: customRepo,
                archiveClient: archiveClient,
                initialTabIndex: 1, // Local Library tab
              ),
            ),
          ),
        );
        await _settleRealIo(tester);

        // Parent local library starts empty
        expect(find.byKey(const Key('custom_effects_empty_state')), findsOneWidget);
        expect(
          find.byKey(const Key('custom_effects_browse_archive_button')),
          findsOneWidget,
        );

        // Open Zoom Archive Browser
        await tester.tap(
          find.byKey(const Key('custom_effects_browse_archive_button')),
        );
        await _settleRealIo(tester);

        expect(
          find.byKey(const Key('hgl_archive_browser_dialog')),
          findsOneWidget,
        );
        // Defaults to connected MS-50G+
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const Key('hgl_target_chip_ms50g_plus')),
              )
              .selected,
          isTrue,
        );

        // Download SHMR_PLT
        await tester.tap(find.byKey(const Key('hgl_download_button_SHMR_PLT')));
        await _settleRealIo(tester);

        // Close archive browser dialog
        await tester.tap(find.byKey(const Key('hgl_browser_close_button')));
        await _settleRealIo(tester);

        // Newly downloaded .ZD2 + .ZIC pair immediately appears in CustomEffectsDialog!
        expect(
          find.byKey(const Key('hgl_archive_browser_dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('custom_effect_item_0x0B000777')),
          findsOneWidget,
        );
        expect(find.text('SHMR PLT'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('custom_effect_zic_badge_0x0B000777')),
            matching: find.text('ZIC'),
          ),
          findsOneWidget,
        );
        expect(
          EffectCatalogRegistry.getDefinition(
            DeviceFamily.zoomMs50gPlus,
            '0x0B000777',
          ).origin,
          equals(EffectOrigin.custom),
        );
      },
    );
  });

  group('HglArchiveBrowserDialog — Full Names, Descriptions & Fetch Full Names', () {
    testWidgets(
      'auto-resolves local .ZD2 and built-in EffectCatalogRegistry names without extra HTTP calls, shows stem badge + description, and searches by resolved full name and description',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_local_meta_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final customEffectsDir = Directory('${tempDir.path}/custom_effects');
        final repo = FileSystemCustomEffectRepository.inDirectory(
          customEffectsDir,
        );

        // Pre-seed local library with LOCAL_SHM.ZD2 containing full NAME + TXE1 description
        final localZd2 = _buildSyntheticZd2(
          effectId: 0x0B000811,
          name: 'LOCAL SHM',
          fullNameChunk: 'Local Shimmer Hall',
          descriptionText: 'Ethereal cathedral shimmer tail.',
        );
        await tester.runAsync(() async {
          final parsed = Zd2Parser.parse(
            localZd2,
            sourceFilename: 'LOCAL_SHM.ZD2',
          );
          await repo.upsert(
            CustomEffectEntry.fromParsedZd2(parsed),
            rawBytes: localZd2,
          );
        });

        // Bare stem catalog (no display names in HGL_AllZDL.lst)
        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  'LOCAL_SHM.ZIP\r\n'
                  'DYN_COMP.ZIP\r\n'
                  'UNRES_FX.ZIP\r\n',
                ),
              ),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient.forDirectory(
          customEffectsDirectory: customEffectsDir,
          baseUri: testBaseUri,
          transport: transport,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await _settleRealIo(tester);

        // Only 1 HTTP call (catalog index) — local .ZD2 and built-in catalog resolved with 0 extra HTTP
        expect(transport.requestedUris.length, equals(1));

        // Prominent full displayName + <STEM> badge + subtle description subtitle
        expect(find.text('Local Shimmer Hall'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_stem_badge_LOCAL_SHM')),
            matching: find.text('LOCAL_SHM'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hgl_entry_description_LOCAL_SHM')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('hgl_entry_description_LOCAL_SHM')),
              )
              .data,
          equals('Ethereal cathedral shimmer tail.'),
        );

        // Built-in catalog match (DYN_COMP -> "DYN Comp") + stem badge
        expect(find.text('DYN Comp'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_stem_badge_DYN_COMP')),
            matching: find.text('DYN_COMP'),
          ),
          findsOneWidget,
        );

        // Fetch Full Names button is visible & enabled because UNRES_FX lacks a full name
        final fetchBtnFinder = find.byKey(
          const Key('hgl_fetch_metadata_button'),
        );
        expect(fetchBtnFinder, findsOneWidget);
        expect(find.text('Fetch Full Names'), findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(fetchBtnFinder).onPressed,
          isNotNull,
        );

        // Search by resolved full name ('Shimmer Hall')
        await tester.enterText(
          find.byKey(const Key('hgl_search_input')),
          'Shimmer Hall',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_LOCAL_SHM')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_DYN_COMP')), findsNothing);
        expect(find.byKey(const Key('hgl_entry_row_UNRES_FX')), findsNothing);

        // Search by resolved description ('cathedral')
        await tester.enterText(
          find.byKey(const Key('hgl_search_input')),
          'cathedral',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_LOCAL_SHM')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_DYN_COMP')), findsNothing);
      },
    );

    testWidgets(
      'Fetch Full Names displays live progress, transitions to enabled Refresh Names (forceRefresh: true), and overwrites cached names on demand',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        Uint8List fxOneZd2 = _buildSyntheticZd2(
          effectId: 0x0A000901,
          name: 'GALAXY DL',
          descriptionText: 'Multi-head space tape echo.',
        );
        Uint8List fxTwoZd2 = _buildSyntheticZd2(
          effectId: 0x0B000902,
          name: 'CLOUD RVB',
          descriptionText: 'Lush modulated ambient cloud.',
        );

        final gateOne = Completer<HglHttpResponse>();
        final gateTwo = Completer<HglHttpResponse>();
        bool refreshPhase = false;

        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  'GLXY_DLY.ZIP\r\n'
                  'CLD_RVB.ZIP\r\n',
                ),
              ),
            );
          }
          if (uri.path.endsWith('/ZDLF/GLXY_DLY.ZIP')) {
            if (!refreshPhase) return gateOne.future;
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'GLXY_DLY.ZD2': fxOneZd2}),
            );
          }
          if (uri.path.endsWith('/ZDLF/CLD_RVB.ZIP')) {
            if (!refreshPhase) return gateTwo.future;
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'CLD_RVB.ZD2': fxTwoZd2}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final fetchBtnFinder = find.byKey(
          const Key('hgl_fetch_metadata_button'),
        );
        expect(fetchBtnFinder, findsOneWidget);
        expect(find.text('Fetch Full Names'), findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(fetchBtnFinder).onPressed,
          isNotNull,
        );

        // Tap Fetch Full Names -> shows live progress (0 of 2)
        await tester.tap(fetchBtnFinder);
        await tester.pump();

        expect(
          find.byKey(const Key('hgl_metadata_progress_banner')),
          findsOneWidget,
        );
        expect(find.text('Fetching names 0 of 2...'), findsOneWidget);
        expect(
          tester.widget<ButtonStyleButton>(fetchBtnFinder).onPressed,
          isNull,
        );

        // Complete first item -> live progress updates to 1 of 2
        gateOne.complete(
          HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'GLXY_DLY.ZD2': fxOneZd2}),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('Fetching names 1 of 2...'), findsOneWidget);

        // Complete second item -> progress banner dismisses, rows update, button transitions to enabled Refresh Names
        gateTwo.complete(
          HglHttpResponse(
            statusCode: 200,
            bodyBytes: SimpleZipReader.buildZip({'CLD_RVB.ZD2': fxTwoZd2}),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('hgl_metadata_progress_banner')),
          findsNothing,
        );
        expect(find.text('GALAXY DL'), findsOneWidget);
        expect(find.text('Multi-head space tape echo.'), findsOneWidget);
        expect(find.byKey(const Key('hgl_stem_badge_GLXY_DLY')), findsOneWidget);
        expect(find.text('CLOUD RVB'), findsOneWidget);
        expect(find.text('Lush modulated ambient cloud.'), findsOneWidget);
        expect(find.byKey(const Key('hgl_stem_badge_CLD_RVB')), findsOneWidget);

        // Button stays visible & enabled as "Refresh Names" once all entries are resolved
        expect(fetchBtnFinder, findsOneWidget);
        expect(find.text('Refresh Names'), findsOneWidget);
        expect(find.text('Fetch Full Names'), findsNothing);
        expect(
          tester.widget<ButtonStyleButton>(fetchBtnFinder).onPressed,
          isNotNull,
        );

        // Uncached .ZD2 files were NOT added to the custom-effects library
        expect(await repo.loadAll(), isEmpty);

        // Serve updated .ZD2 headers and click Refresh Names -> forceRefresh: true overwrites cached names
        refreshPhase = true;
        fxOneZd2 = _buildSyntheticZd2(
          effectId: 0x0A000901,
          name: 'GALAXY V2',
          descriptionText: 'Refreshed galaxy echo.',
        );
        fxTwoZd2 = _buildSyntheticZd2(
          effectId: 0x0B000902,
          name: 'CLOUD V2',
          descriptionText: 'Refreshed ambient cloud.',
        );
        final requestsBeforeRefresh = transport.requestedUris.length;

        await tester.tap(fetchBtnFinder);
        await tester.pumpAndSettle();

        expect(transport.requestedUris.length, equals(requestsBeforeRefresh + 2));
        expect(find.text('GALAXY V2'), findsOneWidget);
        expect(find.text('Refreshed galaxy echo.'), findsOneWidget);
        expect(find.text('CLOUD V2'), findsOneWidget);
        expect(find.text('Refreshed ambient cloud.'), findsOneWidget);
        expect(find.text('Refresh Names'), findsOneWidget);
        expect(await repo.loadAll(), isEmpty);

        // Search by newly refreshed name filters cleanly
        await tester.enterText(
          find.byKey(const Key('hgl_search_input')),
          'GALAXY V2',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hgl_entry_row_GLXY_DLY')), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_CLD_RVB')), findsNothing);
      },
    );

    testWidgets(
      'MS-200D+ entries with 32-bit effectId resolve full catalog names immediately with zero .ZIP HTTP requests and preserve them alongside TXE1 after Refresh Names and Download',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('hgl_ui_ms200d_id_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final customEffectsDir = Directory('${tempDir.path}/custom_effects');
        final cacheFile = File('${tempDir.path}/hgl_metadata_cache.json');
        final repo = FileSystemCustomEffectRepository.inDirectory(
          customEffectsDir,
        );

        // Pre-seed stale stem-identical cache entry for COESC5G1
        await tester.runAsync(() async {
          await cacheFile.writeAsString(
            json.encode({
              'version': 1,
              'entries': {
                'HGL_for_MS200D_Plus/COESC5G1': {
                  'displayName': 'COESC5G1',
                },
              },
            }),
          );
        });

        // MS-200D+ .ZD2 binaries whose header 0x64 is the internal stem code
        final coescZd2 = _buildSyntheticZd2(
          targetMask: 0x00000100,
          effectId: 0x01000100,
          name: 'COESC5G1',
          groupByte: 0x01,
          groupName: 'BOOST',
          descriptionText: 'This booster creates a sound with a mid scoop.',
        );
        final coemcZd2 = _buildSyntheticZd2(
          targetMask: 0x00000100,
          effectId: 0x01000110,
          name: 'COEMC6G1',
          groupByte: 0x01,
          groupName: 'BOOST',
          descriptionText: 'Original Zoom clean booster.',
        );
        final coehcZd2 = _buildSyntheticZd2(
          targetMask: 0x00000100,
          effectId: 0x01000120,
          name: 'COEHC6G1',
          groupByte: 0x01,
          groupName: 'BOOST',
          descriptionText: 'Bright high-end treble booster.',
        );

        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
                    'modelId': '0x25',
                    'modelName': 'MS-200D+',
                    'list': [
                      {
                        'effectId': '0x1000100',
                        'fileName': 'COESC5G1.ZIP',
                        'version': '1.00',
                      },
                      {
                        'effectId': '0x1000110',
                        'fileName': 'COEMC6G1.ZIP',
                        'version': '1.00',
                      },
                      {
                        'effectId': '0x1000120',
                        'fileName': 'COEHC6G1.ZIP',
                        'version': '1.00',
                      },
                    ],
                  }),
                ),
              ),
            );
          }
          if (uri.path.endsWith('/ZDLF/COESC5G1.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'COESC5G1.ZD2': coescZd2}),
            );
          }
          if (uri.path.endsWith('/ZDLF/COEMC6G1.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'COEMC6G1.ZD2': coemcZd2}),
            );
          }
          if (uri.path.endsWith('/ZDLF/COEHC6G1.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'COEHC6G1.ZD2': coehcZd2}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient.forDirectory(
          customEffectsDirectory: customEffectsDir,
          baseUri: testBaseUri,
          transport: transport,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: HglArchiveBrowserDialog(
                archiveClient: client,
                repository: repo,
                initialTarget: HglArchiveTarget.ms200dPlus,
              ),
            ),
          ),
        );
        await _settleRealIo(tester);

        // Zero .ZIP HTTP calls on catalog load — only HGL_AllZDL.lst was requested
        expect(transport.requestedUris.length, equals(1));
        expect(
          transport.requestedUris.single.path,
          endsWith('/HGL_for_MS200D_Plus/HGL_AllZDL.lst'),
        );

        // Human-readable catalog titles resolved immediately alongside stem badges
        expect(find.text('V SHAPE BOOST'), findsOneWidget);
        expect(find.text('Z BOOST'), findsOneWidget);
        expect(find.text('BRIGHT BOOST'), findsOneWidget);
        expect(find.byKey(const Key('hgl_stem_badge_COESC5G1')), findsOneWidget);
        expect(find.byKey(const Key('hgl_stem_badge_COEMC6G1')), findsOneWidget);
        expect(find.byKey(const Key('hgl_stem_badge_COEHC6G1')), findsOneWidget);

        // Tap Refresh Names -> fetches .ZD2s whose 0x64 is stem-identical,
        // preserving V SHAPE BOOST / Z BOOST / BRIGHT BOOST alongside TXE1 descriptions
        await tester.tap(find.byKey(const Key('hgl_fetch_metadata_button')));
        await _settleRealIo(tester);

        expect(find.text('V SHAPE BOOST'), findsOneWidget);
        expect(find.text('Z BOOST'), findsOneWidget);
        expect(find.text('BRIGHT BOOST'), findsOneWidget);
        expect(
          find.text('This booster creates a sound with a mid scoop.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('hgl_stem_badge_COESC5G1')), findsOneWidget);

        // Downloading COESC5G1 also preserves V SHAPE BOOST alongside TXE1 description
        await tester.tap(find.byKey(const Key('hgl_download_button_COESC5G1')));
        await _settleRealIo(tester);

        expect(find.text('V SHAPE BOOST'), findsOneWidget);
        expect(
          find.text('This booster creates a sound with a mid scoop.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('→ "V SHAPE BOOST"'),
          findsOneWidget,
        );
      },
    );
  });

  group('HglArchiveBrowserDialog — Offline ZEM Enrichment, Badges & Direct Install (Phase 3B)', () {
    late ZemEffectDatabase zemDb;

    setUpAll(() {
      final jsonFile = File('assets/data/zem_effects_zd2.json');
      expect(jsonFile.existsSync(), isTrue);
      zemDb = ZemEffectDatabase.fromJsonString(jsonFile.readAsStringSync());
    });

    testWidgets(
      'renders offline ZEM compatibility badges (✔, rc, n) and enriched metadata with zero extra HTTP calls, preserves cached TXE1 descriptions, and filters n rows when toggle is active',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        final metadataCache = HglMetadataCache.inMemory(
          initialEntries: {
            'HGL_for_MS60B_Plus/BITCRUSH': const HglEffectMetadata(
              description: 'Cached TXE1 BitCrush description preserved.',
            ),
          },
        );

        final transport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
                    'modelId': '0x27',
                    'modelName': 'MS-60B+',
                    'list': [
                      {
                        'effectId': '0x01000030',
                        'fileName': 'OPTCOMP.ZIP',
                        'version': '1.10',
                      },
                      {
                        'effectId': '0x01A01000',
                        'fileName': 'ADVNR.ZIP',
                        'version': '1.00',
                      },
                      {
                        'effectId': '0x07000060',
                        'fileName': 'BITCRUSH.ZIP',
                        'version': '1.00',
                      },
                      {
                        'effectId': '0x01090080',
                        'fileName': 'OPTCMP88.ZIP',
                        'version': '1.00',
                      },
                    ],
                  }),
                ),
              ),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: transport,
          customEffectRepository: repo,
          metadataCache: metadataCache,
          zemDatabase: zemDb,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 760,
                child: HglArchiveBrowserDialog(
                  archiveClient: client,
                  repository: repo,
                  initialTarget: HglArchiveTarget.ms60bPlus,
                  zemDatabase: zemDb,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Strictly 1 HTTP call (catalog index only — zero .ZIP downloads)
        expect(transport.requestedUris.length, equals(1));
        expect(
          transport.requestedUris.single.path,
          endsWith('/HGL_for_MS60B_Plus/HGL_AllZDL.lst'),
        );

        // Offline ZEM canonical names, Types ZD2 categories, and descriptions
        // (OPTCOMP resolves built-in MS-60B+ title + ZEM Dynamics category & description;
        //  ADVNR resolves canonical ZEM name 'Adv.NR' + Dynamics category & description offline)
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_OPTCOMP')),
            matching: find.textContaining('Dynamics'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hgl_entry_description_OPTCOMP')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_ADVNR')),
            matching: find.text('Adv.NR'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_ADVNR')),
            matching: find.textContaining('Dynamics'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hgl_entry_description_ADVNR')),
          findsOneWidget,
        );

        final listScrollable = find.descendant(
          of: find.byKey(const Key('hgl_catalog_list')),
          matching: find.byType(Scrollable),
        );

        // BITCRUSH enriched with ZEM name & SFX category while preserving cached TXE1 description
        await tester.scrollUntilVisible(
          find.byKey(const Key('hgl_entry_row_BITCRUSH')),
          80,
          scrollable: listScrollable,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_BITCRUSH')),
            matching: find.text('BitCrush'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_BITCRUSH')),
            matching: find.textContaining('SFX'),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('hgl_entry_description_BITCRUSH')),
              )
              .data,
          equals('Cached TXE1 BitCrush description preserved.'),
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zem_compat_badge_BITCRUSH')),
            matching: find.text('rc'),
          ),
          findsOneWidget,
        );

        // OPTCMP88 resolves canonical ZEM name 'OptComp' offline alongside 'n' badge
        await tester.scrollUntilVisible(
          find.byKey(const Key('hgl_entry_row_OPTCMP88')),
          80,
          scrollable: listScrollable,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_entry_row_OPTCMP88')),
            matching: find.text('OptComp'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zem_compat_badge_OPTCMP88')),
            matching: find.text('n'),
          ),
          findsOneWidget,
        );

        // Scroll back to top to verify OPTCOMP ✔ badge
        await tester.scrollUntilVisible(
          find.byKey(const Key('hgl_entry_row_OPTCOMP')),
          -80,
          scrollable: listScrollable,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hgl_zem_compat_badge_OPTCOMP')),
            matching: find.text('✔'),
          ),
          findsOneWidget,
        );

        // "Hide incompatible (n)" toggle is OFF by default so OPTCMP88 is present
        final hideIncompatChip = find.byKey(
          const Key('hgl_filter_hide_incompatible'),
        );
        expect(hideIncompatChip, findsOneWidget);
        expect(tester.widget<FilterChip>(hideIncompatChip).selected, isFalse);

        // Toggle ON -> filters out n row (OPTCMP88) while keeping ✔ and rc rows
        await tester.tap(hideIncompatChip);
        await tester.pumpAndSettle();
        expect(tester.widget<FilterChip>(hideIncompatChip).selected, isTrue);
        expect(find.text('3/4 • 0 cached'), findsOneWidget);
        expect(find.byKey(const Key('hgl_entry_row_OPTCMP88')), findsNothing);
        expect(find.byKey(const Key('hgl_entry_row_OPTCOMP')), findsOneWidget);

        // Toggle OFF -> OPTCMP88 returns
        await tester.tap(hideIncompatChip);
        await tester.pumpAndSettle();
        expect(find.text('4/4 • 0 cached'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('hgl_entry_row_OPTCMP88')),
          80,
          scrollable: listScrollable,
        );
        expect(find.byKey(const Key('hgl_entry_row_OPTCMP88')), findsOneWidget);
      },
    );

    testWidgets(
      'direct pedal installation from HglArchiveBrowserDialog enforces ZEM n guardrail and applies Zd2RemapPlan (0x0C, 0x5F, 0x60)',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        final backupRepo = InMemoryFlstBackupRepository();
        final midiTransport = MockMidiTransport();
        const ms60bPort = MidiPortDescriptor(
          id: 'zoom_ms60bp_hgl',
          name: 'ZOOM MS-60B+',
          manufacturer: 'Zoom Corporation',
          isInput: true,
          isOutput: true,
        );
        midiTransport.addPort(ms60bPort);

        final baseFlst = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'BLANK.ZD2',
                  version: '1.00',
                  effectId: 0x00000000,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x09,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'BPM.ZD2',
                  version: '1.00',
                  effectId: 0x09000FF0,
                  installed: true,
                ),
              ],
            ),
          ],
        );

        final flashDevice = MockZoomFlashDevice(
          transport: midiTransport,
          initialFiles: {'FLST_SEQ.ZT2': baseFlst},
        );
        final transferService = ZoomFileTransferService(
          transport: midiTransport,
          packetTimeout: const Duration(milliseconds: 500),
          pcModeAckTimeout: const Duration(milliseconds: 50),
          closeAckTimeout: const Duration(milliseconds: 50),
        );
        final manager = ZoomOnboardEffectManager(
          fileTransferService: transferService,
          backupRepository: backupRepo,
        );

        final connection = DeviceConnectionController(
          transport: midiTransport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          customEffectRepository: repo,
          flstBackupRepository: backupRepo,
          onboardEffectManager: manager,
          isTest: true,
        );

        final editor = PatchEditorController(
          transport: midiTransport,
          connectionController: connection,
          initialPatch: const Patch(
            id: 'hgl_direct_install_patch',
            name: 'Init',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            slots: [],
          ),
        );
        editor.setCustomEffectRepository(repo);

        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await midiTransport.dispose();
        });

        await connection.connect(
          ms60bPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: true,
        );

        final bitcrushZd2 = _buildSyntheticZd2(
          targetMask: 0x00000007, // 0x07000000 BE
          version: '1.00',
          groupByte: 0x07,
          effectId: 0x07000060,
          name: 'BitCrush',
          groupName: 'SFX',
        );
        final opt88Zd2 = _buildSyntheticZd2(
          targetMask: 0x00000008, // 0x08000000 BE
          version: '1.00',
          groupByte: 0x01,
          effectId: 0x01090080,
          name: 'OptComp',
          groupName: 'DYNAMICS',
        );

        final httpTransport = _MockHglHttpTransport((uri) {
          if (uri.path.endsWith('/HGL_AllZDL.lst')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: Uint8List.fromList(
                utf8.encode(
                  json.encode({
                    'modelId': '0x27',
                    'modelName': 'MS-60B+',
                    'list': [
                      {
                        'effectId': '0x07000060',
                        'fileName': 'BITCRUSH.ZIP',
                        'version': '1.00',
                      },
                      {
                        'effectId': '0x01090080',
                        'fileName': 'OPTCMP88.ZIP',
                        'version': '1.00',
                      },
                    ],
                  }),
                ),
              ),
            );
          }
          if (uri.path.endsWith('/ZDLF/BITCRUSH.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'BITCRUSH.ZD2': bitcrushZd2}),
            );
          }
          if (uri.path.endsWith('/ZDLF/OPTCMP88.ZIP')) {
            return HglHttpResponse(
              statusCode: 200,
              bodyBytes: SimpleZipReader.buildZip({'OPTCMP88.ZD2': opt88Zd2}),
            );
          }
          return HglHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
        });

        final client = HglArchiveClient(
          baseUri: testBaseUri,
          transport: httpTransport,
          customEffectRepository: repo,
          zemDatabase: zemDb,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 820,
                child: HglArchiveBrowserDialog(
                  archiveClient: client,
                  repository: repo,
                  connectedDeviceFamily: DeviceFamily.zoomMs60bPlus,
                  editorController: editor,
                  zemDatabase: zemDb,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Direct install of OPTCMP88 (n / priority 255) blocks until checkbox checked
        await tester.tap(find.byKey(const Key('hgl_install_button_OPTCMP88')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('install_confirm_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('install_zem_incompatible_banner')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const Key('confirm_install_to_pedal_button')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(
          find.byKey(const Key('cancel_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        // 2. Direct install of BITCRUSH (rc) previews 0x0C + 0x5F + 0x60 A and uploads patched bytes
        await tester.tap(find.byKey(const Key('hgl_install_button_BITCRUSH')));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('install_zem_compatibility_badge')),
            matching: find.text('0xC Header Patch (rc)'),
          ),
          findsOneWidget,
        );
        // Expand collapsible Technical Details to verify raw 0x0C hex preview
        final techDetailsTile = find.byKey(
          const Key('install_technical_details_tile'),
        );
        expect(techDetailsTile, findsOneWidget);
        expect(
          find.byKey(const Key('install_patch_0xc_preview')),
          findsNothing,
        );
        await tester.ensureVisible(techDetailsTile);
        await tester.tap(techDetailsTile);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('install_patch_0xc_preview')),
            matching: find.textContaining('0x07000000 → 0x90000000'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        final uploaded = flashDevice.readFile('BITCRUSH.ZD2');
        expect(uploaded, isNotNull);
        expect(uploaded!.sublist(0x0C, 0x10), equals([0x90, 0x00, 0x00, 0x00]));
        expect(uploaded[0x5F], equals(0x09));
        expect(
          ByteData.sublistView(uploaded).getUint32(0x60, Endian.little),
          equals(0x07FE00F0),
        );
      },
    );
  });
}

