import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/import/import_file_system.dart';
import 'package:signal_chain_flutter/core/import/simple_zip_reader.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/flst_backup_repository.dart';
import 'package:signal_chain_flutter/core/storage/in_memory_patch_library_repository.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_header_patcher.dart';
import 'package:signal_chain_flutter/core/zd2/zd2_parser.dart';
import 'package:signal_chain_flutter/core/zd2/zem_effect_database.dart';
import 'package:signal_chain_flutter/features/connection/connection_bar_widget.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/custom_effects_dialog.dart';
import 'package:signal_chain_flutter/features/editor/effect_bank_palette_widget.dart';
import 'package:signal_chain_flutter/features/editor/effect_picker_dialog.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/features/editor/signal_chain_strip_widget.dart';
import 'package:signal_chain_flutter/features/editor/slot_inspector_widget.dart';
import 'package:signal_chain_flutter/features/library/patch_library_controller.dart';
import 'package:signal_chain_flutter/features/theme/studio_theme.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';
import 'package:signal_chain_flutter/protocols/zoom_onboard_effect_manager.dart';

import '../../core/zd2/flst_seq_parser_test.dart';
import '../../helpers/mock_zoom_flash_device.dart';

Uint8List _makeZd2Bytes({
  required int effectId,
  required String name,
  int targetMask = 0x00000080,
  String version = '1.00',
  String description = 'Custom effect description',
  int groupByte = 0x04,
  String groupName = '',
  bool include16ByteTrailer = false,
}) {
  final header = Uint8List(0x80);
  final bd = ByteData.sublistView(header);
  header.setRange(0, 4, ascii.encode('ZDLF'));
  bd.setUint32(0x04, 120, Endian.little);
  bd.setUint32(0x0C, targetMask, Endian.little);
  final ver = ascii.encode(version);
  header.setRange(0x59, 0x59 + ver.length.clamp(0, 4), ver);
  header[0x5F] = groupByte & 0xFF;
  bd.setUint32(0x60, effectId, Endian.little);
  final nameBytes = ascii.encode(name);
  header.setRange(0x64, 0x64 + nameBytes.length.clamp(0, 10), nameBytes);
  if (groupName.isNotEmpty) {
    final grpBytes = ascii.encode(groupName);
    header.setRange(0x6F, 0x6F + grpBytes.length.clamp(0, 10), grpBytes);
  }

  final txePayload = Uint8List.fromList(utf8.encode(description));
  final prmePayload = Uint8List.fromList(utf8.encode(json.encode({
    'Parameters': [
      {'name': 'Drive', 'mmax': 100, 'default': 50},
      {'name': 'Level', 'mmax': 100, 'default': 80},
    ],
  })));

  final b = BytesBuilder();
  b.add(header);
  for (final sec in [
    (tag: 'TXE1', payload: txePayload),
    (tag: 'PRME', payload: prmePayload),
  ]) {
    final h = Uint8List(8);
    h.setRange(0, 4, ascii.encode(sec.tag));
    ByteData.sublistView(h).setUint32(4, sec.payload.length, Endian.little);
    b.add(h);
    b.add(sec.payload);
  }
  if (include16ByteTrailer) {
    b.add(Uint8List.fromList(List<int>.generate(16, (i) => 0xA0 + i)));
  }
  final out = b.toBytes();
  final crc = Zd2Parser.calculatePayloadChecksum(
    out,
    exclude16ByteTrailer: include16ByteTrailer,
  );
  ByteData.sublistView(out).setUint32(0x08, crc, Endian.little);
  return out;
}

void main() {
  setUp(() {
    EffectCatalogRegistry.reset();
    EffectCatalogRegistry.ensureInitialized();
  });

  tearDown(() {
    EffectCatalogRegistry.clearCustomEffects();
  });

  ({
    MockMidiTransport transport,
    DeviceConnectionController connection,
    PatchEditorController editor,
    InMemoryCustomEffectRepository customRepo,
  }) createHarness({
    DeviceFamily family = DeviceFamily.zoomMs60bPlus,
    Patch? initialPatch,
  }) {
    final transport = MockMidiTransport();
    final connection = DeviceConnectionController(
      transport: transport,
      defaultFamily: family,
      enableHotPlugPolling: false,
      isTest: true,
    );
    final customRepo = InMemoryCustomEffectRepository();
    final editor = PatchEditorController(
      transport: transport,
      connectionController: connection,
      initialPatch: initialPatch ??
          Patch(
            id: 'ui_test_patch',
            name: 'Badge Test',
            deviceFamily: family,
            slots: const [
              // Slot 0: Stock MS-60B+ DYN Comp
              EffectSlot(
                slotIndex: 0,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
                isEnabled: true,
              ),
              // Slot 1: Cross-model MS-50G+ TB MK1.5
              EffectSlot(
                slotIndex: 1,
                effectId: '0x030000E0',
                effectName: 'TB MK1.5',
                isEnabled: true,
              ),
              // Slot 2: Custom .ZD2 effect
              EffectSlot(
                slotIndex: 2,
                effectId: '0x04000999',
                effectName: 'MY NAM',
                isEnabled: true,
              ),
            ],
          ),
    );
    editor.setCustomEffectRepository(customRepo);
    return (
      transport: transport,
      connection: connection,
      editor: editor,
      customRepo: customRepo,
    );
  }

  group('Origin Badges across Editor UI', () {
    testWidgets(
      'SignalChainStripWidget and SlotInspectorWidget show MS-50G+ and CUSTOM badges while keeping stock clean',
      (tester) async {
        EffectCatalogRegistry.registerCustomEffect(
          const EffectDefinition(
            effectId: '0x04000999',
            name: 'MY NAM',
            category: 'Custom',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            origin: EffectOrigin.custom,
            sourceModelLabel: 'Custom',
            sourceFilename: 'MY_NAM.ZD2',
            parameters: [
              ParameterDescriptor(id: 'gain_0', name: 'Gain', min: 0, max: 100, defaultValue: 50),
            ],
          ),
          generation: DeviceGeneration.zoomMsPlus,
        );

        final h = createHarness();
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 700,
                child: Column(
                  children: [
                    SignalChainStripWidget(controller: h.editor),
                    Expanded(child: SlotInspectorWidget(controller: h.editor)),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Strip shows MS-50G+ for slot 1 and CUSTOM for slot 2, NO origin badge for stock slot 0
        expect(find.byKey(const Key('origin_badge_stock_0x01000010')), findsNothing);
        expect(find.byKey(const Key('origin_badge_crossModel_0x030000E0')), findsOneWidget);
        expect(find.text('MS-50G+'), findsOneWidget);
        expect(find.byKey(const Key('origin_badge_custom_0x04000999')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('origin_badge_custom_0x04000999')),
            matching: find.text('CUSTOM'),
          ),
          findsOneWidget,
        );

        // Selecting slot 1 shows MS-50G+ badge in SlotInspectorWidget as well
        h.editor.selectSlot(1);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('origin_badge_crossModel_0x030000E0')), findsNWidgets(2));

        // Selecting slot 2 shows CUSTOM badge in SlotInspectorWidget as well
        h.editor.selectSlot(2);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('origin_badge_custom_0x04000999')), findsNWidgets(2));
      },
    );

    testWidgets(
      'ConnectionBarWidget shows Manage Effects button for Zoom families with count badge and hides it for Line 6',
      (tester) async {
        final h = createHarness(family: DeviceFamily.zoomMs60bPlus);
        final library = PatchLibraryController(
          repository: InMemoryPatchLibraryRepository(),
        );
        addTearDown(() async {
          library.dispose();
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 1280,
                child: ConnectionBarWidget(
                  connectionController: h.connection,
                  editorController: h.editor,
                  libraryController: library,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Visible for Zoom MS-60B+, labeled Manage Effects, no count pill yet
        expect(find.byKey(const Key('palette_custom_effects_button')), findsOneWidget);
        expect(find.text('Manage Effects'), findsOneWidget);
        expect(find.byKey(const Key('palette_custom_effects_count')), findsNothing);

        // Register a custom effect -> toolbar updates reactively via catalogRevision!
        EffectCatalogRegistry.registerCustomEffect(
          const EffectDefinition(
            effectId: '0x04000999',
            name: 'MY NAM',
            category: 'Custom',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            origin: EffectOrigin.custom,
          ),
          generation: DeviceGeneration.zoomMsPlus,
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('palette_custom_effects_count')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('palette_custom_effects_count')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );

        // Switch to Line 6 Bass POD Pro -> button is hidden!
        h.connection.selectDeviceFamily(DeviceFamily.line6BassPodPro);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('palette_custom_effects_button')), findsNothing);
      },
    );

    testWidgets('EffectPickerDialog renders CUSTOM badge on registered custom effect', (tester) async {
      EffectCatalogRegistry.registerCustomEffect(
        const EffectDefinition(
          effectId: '0x04000999',
          name: 'MY NAM',
          category: 'Custom',
          deviceFamily: DeviceFamily.zoomMs60bPlus,
          origin: EffectOrigin.custom,
        ),
        generation: DeviceGeneration.zoomMsPlus,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.darkTheme,
          home: const Scaffold(
            body: EffectPickerDialog(deviceFamily: DeviceFamily.zoomMs60bPlus),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('effect_picker_search_input')), 'MY NAM');
      await tester.pumpAndSettle();

      final itemFinder = find.byKey(const Key('effect_picker_item_0x04000999'));
      expect(itemFinder, findsOneWidget);
      expect(
        find.descendant(of: itemFinder, matching: find.text('MY NAM')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: itemFinder,
          matching: find.byKey(const Key('origin_badge_custom_0x04000999')),
        ),
        findsOneWidget,
      );
    });
  });

  group('CustomEffectsDialog Import, List, Delete & Undo', () {
    testWidgets(
      'imports .ZD2 files via InMemoryImportFileSystem, re-hydrates open patch, deletes and undoes cleanly',
      (tester) async {
        final fs = InMemoryImportFileSystem(
          initialFiles: {
            '/memory/Documents/SignalChainExports/MY_NAM.ZD2': _makeZd2Bytes(
              effectId: 0x04000999,
              name: 'MY NAM',
              version: '1.50',
              description: 'Custom neural amp model',
            ),
            '/memory/Documents/SignalChainExports/BROKEN.ZD2':
                Uint8List.fromList([1, 2, 3, 4]),
          },
        );

        final openPatch = const Patch(
          id: 'open_1',
          name: 'Test Rig',
          deviceFamily: DeviceFamily.zoomMs60bPlus,
          slots: [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x04000999',
              effectName: 'Unknown Effect (0x04000999)',
              isEnabled: true,
              parameters: [
                ParameterValue(
                  descriptor: ParameterDescriptor(
                    id: 'param_0',
                    name: 'Param 1',
                    min: 0,
                    max: 100,
                    defaultValue: 0,
                  ),
                  currentValue: 64,
                ),
              ],
            ),
          ],
        );

        final h = createHarness(initialPatch: openPatch);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                fileSystemOverride: fs,
                initialDirectoryOverride: '/memory/Documents/SignalChainExports',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Initially empty
        expect(find.byKey(const Key('custom_effects_empty_state')), findsOneWidget);

        // Open embedded .ZD2 file browser
        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zd2_file_browser_pane')), findsOneWidget);

        // Import valid MY_NAM.ZD2
        await tester.tap(find.byKey(const Key('zd2_import_single_MY_NAM.ZD2')));
        await tester.pumpAndSettle();

        // Registered in dialog list, repository, registry, AND open patch upgraded!
        expect(find.byKey(const Key('custom_effect_item_0x04000999')), findsOneWidget);
        expect(find.text('MY NAM'), findsOneWidget);
        expect(find.textContaining('0x04000999'), findsWidgets);
        expect(find.textContaining('v1.50'), findsOneWidget);
        expect(find.text('Custom neural amp model'), findsOneWidget);
        expect((await h.customRepo.loadAll()).length, equals(1));
        expect(h.editor.patch!.slots.first.effectName, equals('MY NAM'));
        expect(h.editor.patch!.slots.first.parameters.first.descriptor.name, equals('Drive'));
        expect(h.editor.patch!.slots.first.parameters.first.currentValue, equals(64));

        // Attempting to import corrupt BROKEN.ZD2 shows clear error without crashing
        await tester.tap(find.byKey(const Key('zd2_import_single_BROKEN.ZD2')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zd2_import_outcomes')), findsOneWidget);
        expect(find.textContaining('BROKEN.ZD2'), findsWidgets);

        // Hide file browser so the list and delete button are comfortably visible
        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();

        // Delete MY NAM -> removed from list, repo, and registry, showing Undo banner
        await tester.tap(find.byKey(const Key('delete_custom_effect_0x04000999')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('custom_effect_item_0x04000999')), findsNothing);
        expect(find.byKey(const Key('custom_effects_undo_banner')), findsOneWidget);
        expect(await h.customRepo.loadAll(), isEmpty);
        expect(
          EffectCatalogRegistry.getDefinition(DeviceFamily.zoomMs60bPlus, '0x04000999').origin,
          equals(EffectOrigin.unknown),
        );

        // Click UNDO -> restored cleanly!
        await tester.tap(find.byKey(const Key('undo_delete_custom_effect_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('custom_effect_item_0x04000999')), findsOneWidget);
        expect((await h.customRepo.loadAll()).length, equals(1));
        expect(
          EffectCatalogRegistry.getDefinition(DeviceFamily.zoomMs60bPlus, '0x04000999').origin,
          equals(EffectOrigin.custom),
        );
      },
    );

    testWidgets(
      'CustomEffectsDialog hides Rescan Pedal when disconnected and shows + runs it when Zoom pedal is connected',
      (tester) async {
        const port = MidiPortDescriptor(
          id: 'zoom_ms60bp',
          name: 'ZOOM MS-60B+',
          manufacturer: 'Zoom Corporation',
          isInput: true,
          isOutput: true,
        );

        final h = createHarness();
        h.transport.addPort(port);
        h.connection.setCustomEffectRepository(h.customRepo);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Disconnected -> Rescan Pedal button is hidden!
        expect(
          find.byKey(const Key('custom_effects_rescan_pedal_button')),
          findsNothing,
        );

        // Connect Zoom MS-60B+ with virtual FLST_SEQ.ZT2 + custom .ZD2
        final flstBytes = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x03,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'TB_MK15.ZD2',
                  version: '1.00',
                  effectId: 0x030000E0,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x04,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'MY_NAM.ZD2',
                  version: '1.00',
                  effectId: 0x04000999,
                  installed: true,
                ),
              ],
            ),
          ],
        );
        h.transport.setVirtualZoomFiles({
          'FLST_SEQ.ZT2': flstBytes,
          'MY_NAM.ZD2': _makeZd2Bytes(
            effectId: 0x04000999,
            name: 'PEDAL NAM',
            version: '1.00',
          ),
        });

        await h.connection.connect(
          port,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: false,
        );
        await tester.pumpAndSettle();

        // Connected -> Rescan Pedal button is visible!
        final rescanFinder = find.byKey(const Key('custom_effects_rescan_pedal_button'));
        expect(rescanFinder, findsOneWidget);
        expect(find.text('Rescan Pedal'), findsOneWidget);

        // Tap Rescan Pedal -> discovers onboard stock + cross-model + custom .ZD2!
        await tester.tap(rescanFinder);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('custom_effects_pedal_summary')), findsOneWidget);
        expect(
          find.textContaining('1 stock • 1 cross-model • 1 custom'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('custom_effect_item_0x04000999')), findsOneWidget);
        expect(find.text('PEDAL NAM'), findsOneWidget);

        // Disconnect -> Rescan Pedal hides again!
        await h.connection.disconnect();
        await tester.pumpAndSettle();
        expect(rescanFinder, findsNothing);
      },
    );

    testWidgets(
      'EffectPickerDialog shows Custom (.ZD2) shortcut for Zoom families and hides it for Line 6',
      (tester) async {
        final h = createHarness();
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: EffectPickerDialog(
                deviceFamily: DeviceFamily.zoomMs60bPlus,
                editorController: h.editor,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('effect_picker_custom_effects_button')),
          findsOneWidget,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: EffectPickerDialog(
                deviceFamily: DeviceFamily.line6BassPodPro,
                editorController: h.editor,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('effect_picker_custom_effects_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'CustomEffectsDialog local .ZD2 import persists raw binary bytes and restores binary on Undo delete',
      (tester) async {
        final h = createHarness();
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        final rawBytes = _makeZd2Bytes(
          effectId: 0x04000977,
          name: 'LOCAL NAM',
          version: '1.10',
        );
        final fs = InMemoryImportFileSystem(
          initialFiles: {
            '/memory/Documents/SignalChainExports/LOCAL_NM.ZD2': rawBytes,
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                fileSystemOverride: fs,
                initialDirectoryOverride: '/memory/Documents/SignalChainExports',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('zd2_import_single_LOCAL_NM.ZD2')));
        await tester.pumpAndSettle();

        expect(await h.customRepo.hasBinary('0x04000977'), isTrue);
        expect(await h.customRepo.loadBinary('0x04000977'), equals(rawBytes));

        // Hide file browser so delete button is visible
        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();

        // Delete entry -> binary removed, Undo -> binary restored!
        await tester.tap(find.byKey(const Key('delete_custom_effect_0x04000977')));
        await tester.pumpAndSettle();
        expect(await h.customRepo.hasBinary('0x04000977'), isFalse);

        await tester.tap(find.byKey(const Key('undo_delete_custom_effect_button')));
        await tester.pumpAndSettle();
        expect(await h.customRepo.hasBinary('0x04000977'), isTrue);
        expect(await h.customRepo.loadBinary('0x04000977'), equals(rawBytes));
      },
    );
  });

  group('CustomEffectsDialog Onboard .ZD2 Management & Backups', () {
    const zoomPort = MidiPortDescriptor(
      id: 'zoom_ms60bp_onboard',
      name: 'ZOOM MS-60B+',
      manufacturer: 'Zoom Corporation',
      isInput: true,
      isOutput: true,
    );

    Uint8List buildDefaultFlst({bool includeBlank = false}) {
      return buildSyntheticFlstSeq(
        deviceName: 'MS-60B+',
        groups: [
          (
            groupByte: 0x01,
            includeCloseMarker: true,
            entries: [
              if (includeBlank)
                (
                  filename: 'BLANK.ZD2',
                  version: '1.00',
                  effectId: 0x01000001,
                  installed: true,
                ),
              (
                filename: 'COMP.ZD2',
                version: '1.00',
                effectId: 0x01000010,
                installed: true,
              ),
            ],
          ),
          (
            groupByte: 0x03,
            includeCloseMarker: true,
            entries: const [
              (
                filename: 'TB_MK15.ZD2',
                version: '1.00',
                effectId: 0x030000E0,
                installed: true,
              ),
            ],
          ),
          (
            groupByte: 0x04,
            includeCloseMarker: true,
            entries: const [],
          ),
        ],
      );
    }

    testWidgets(
      'renders flash storage bar with warning/critical thresholds and locks mutating actions during active transfer',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        h.transport.setVirtualZoomFiles({'FLST_SEQ.ZT2': buildDefaultFlst()});
        // Below 100 KiB critical threshold
        h.transport.setVirtualZoomFlashStorage(
          totalBytes: 1024 * 1024,
          freeBytes: 80 * 1024,
        );

        final holdInstall = Completer<ZoomEffectInstallResult>();
        final fakeManager = _StubOnboardEffectManager(
          fileTransferService: ZoomFileTransferService(transport: h.transport),
          backupRepository: backupRepo,
          onInstall: ({onProgress}) {
            onProgress?.call(
              const ZoomEffectOperationProgress(
                stage: 'uploading_zd2',
                message: 'Uploading MY_NAM.ZD2 (50%)...',
                fraction: 0.5,
              ),
            );
            return holdInstall.future;
          },
        );
        h.connection.setOnboardEffectManager(fakeManager);

        addTearDown(() async {
          if (!holdInstall.isCompleted) {
            holdInstall.completeError(
              const ZoomEffectSafetyException(
                code: ZoomEffectSafetyErrorCode.flstWriteFailed,
                message: 'Aborted in tearDown',
                rolledBack: true,
              ),
            );
          }
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Critical flash bar rendered
        expect(
          find.byKey(const Key('custom_effects_flash_storage_bar')),
          findsOneWidget,
        );
        expect(find.textContaining('80.0 KB free'), findsOneWidget);
        expect(
          find.textContaining('below the 100 KiB safety floor'),
          findsOneWidget,
        );
        final progressBar = tester.widget<LinearProgressIndicator>(
          find.byKey(const Key('custom_effects_flash_progress')),
        );
        expect(progressBar.color, equals(StudioTheme.colorDisconnected));

        // Start an in-flight install -> live transfer banner appears and mutating controls disable
        final zd2Bytes = _makeZd2Bytes(
          effectId: 0x04000999,
          name: 'MY NAM',
        );
        unawaited(
          h.connection
              .installEffectOnPedal(
                filename: 'MY_NAM.ZD2',
                zd2Bytes: zd2Bytes,
              )
              .catchError((_) => throw StateError('ignored')),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('custom_effects_transfer_banner')),
          findsOneWidget,
        );
        expect(find.text('Uploading MY_NAM.ZD2 (50%)...'), findsOneWidget);
        final transferProgress = tester.widget<LinearProgressIndicator>(
          find.byKey(const Key('custom_effects_transfer_progress')),
        );
        expect(transferProgress.value, equals(0.5));

        final rescanBtn = tester.widget<OutlinedButton>(
          find.byKey(const Key('custom_effects_rescan_pedal_button')),
        );
        expect(rescanBtn.onPressed, isNull);
        final installFileBtn = tester.widget<ElevatedButton>(
          find.byKey(const Key('onboard_install_file_button')),
        );
        expect(installFileBtn.onPressed, isNull);
        final removeCompBtn = tester.widget<IconButton>(
          find.byKey(const Key('remove_onboard_effect_COMP.ZD2')),
        );
        expect(removeCompBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'installs a cached custom .ZD2 from Local Library via confirmation dialog and updates onboard list',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {'FLST_SEQ.ZT2': buildDefaultFlst()},
          totalBytes: 4 * 1024 * 1024,
        );

        final zd2Bytes = _makeZd2Bytes(
          effectId: 0x04000999,
          name: 'MY NAM',
          version: '1.20',
        );
        final parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: 'MY_NAM.ZD2');
        final entry = CustomEffectEntry.fromParsedZd2(parsed);
        await h.customRepo.upsert(entry, rawBytes: zd2Bytes);
        EffectCatalogRegistry.registerCustomEffect(
          entry.toEffectDefinition(),
          generation: entry.generation,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Local Library tab and tap Install to Pedal on MY NAM
        await tester.tap(find.byKey(const Key('custom_effects_tab_local')));
        await tester.pumpAndSettle();

        final installBtn = find.byKey(
          const Key('install_local_effect_0x04000999'),
        );
        expect(installBtn, findsOneWidget);
        await tester.ensureVisible(installBtn);
        await tester.tap(installBtn);
        await tester.pumpAndSettle();

        // Confirmation dialog shows preview details & safety notice
        expect(
          find.byKey(const Key('install_confirm_dialog')),
          findsOneWidget,
        );
        expect(find.text('MY_NAM.ZD2'), findsOneWidget);
        expect(
          find.textContaining('FLST_SEQ.ZT2 (and any overwritten .ZD2)'),
          findsOneWidget,
        );

        // Confirm install
        await tester.tap(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('onboard_operation_success_banner')),
          findsOneWidget,
        );

        // Switch back to Pedal Onboard tab -> MY_NAM.ZD2 is now listed!
        await tester.tap(find.byKey(const Key('custom_effects_tab_pedal')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('onboard_effect_item_MY_NAM.ZD2')),
          findsOneWidget,
        );
        expect(find.textContaining('1 stock • 1 cross-model • 1 custom'), findsOneWidget);
      },
    );

    testWidgets(
      'removes stock onboard effect after stock warning, saves .ZD2 backup, and protects BLANK.ZD2',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        final compBytes = _makeZd2Bytes(
          effectId: 0x01000010,
          name: 'DYN Comp',
        );
        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {
            'FLST_SEQ.ZT2': buildDefaultFlst(includeBlank: true),
            'COMP.ZD2': compBytes,
          },
          totalBytes: 4 * 1024 * 1024,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Protected BLANK.ZD2 remove button is disabled
        final blankRemoveBtn = tester.widget<IconButton>(
          find.byKey(const Key('remove_onboard_effect_BLANK.ZD2')),
        );
        expect(blankRemoveBtn.onPressed, isNull);

        // Tap Remove on stock COMP.ZD2
        final removeCompBtn = find.byKey(
          const Key('remove_onboard_effect_COMP.ZD2'),
        );
        await tester.ensureVisible(removeCompBtn);
        await tester.tap(removeCompBtn);
        await tester.pumpAndSettle();

        // Confirmation dialog displays explicit stock-effect factory reset warning
        expect(find.byKey(const Key('remove_confirm_dialog')), findsOneWidget);
        expect(find.byKey(const Key('remove_stock_warning')), findsOneWidget);
        expect(
          find.textContaining('do NOT restore deleted stock .ZD2 files'),
          findsOneWidget,
        );

        // Confirm removal
        await tester.tap(
          find.byKey(const Key('confirm_remove_from_pedal_button')),
        );
        await tester.pumpAndSettle();

        // COMP.ZD2 removed from onboard list
        expect(
          find.byKey(const Key('onboard_effect_item_COMP.ZD2')),
          findsNothing,
        );

        // Switch to Backups tab -> both FLST_SEQ.ZT2 and COMP.ZD2 backup are visible
        await tester.tap(find.byKey(const Key('custom_effects_tab_backups')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('flst_backups_list')), findsOneWidget);
        expect(find.byKey(const Key('zd2_backups_list')), findsOneWidget);
        expect(find.text('COMP.ZD2'), findsOneWidget);
      },
    );

    testWidgets(
      'restores an FLST_SEQ.ZT2 snapshot from the Backups view',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);

        final currentFlst = buildDefaultFlst();
        final snapshotFlst = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x03,
              includeCloseMarker: true,
              entries: [],
            ),
            (
              groupByte: 0x04,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'REST_FX.ZD2',
                  version: '1.00',
                  effectId: 0x04000888,
                  installed: true,
                ),
              ],
            ),
          ],
        );

        final savedBackup = await backupRepo.saveBackup(
          modelName: 'MS-60B+',
          bytes: snapshotFlst,
          timestamp: DateTime.utc(2026, 5, 1, 12, 0, 0),
        );

        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {'FLST_SEQ.ZT2': currentFlst},
          totalBytes: 4 * 1024 * 1024,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
                initialTabIndex: 2,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final restoreBtn = find.byKey(
          Key('restore_flst_backup_${savedBackup.filename}'),
        );
        expect(restoreBtn, findsOneWidget);
        await tester.ensureVisible(restoreBtn);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('restore_flst_confirm_dialog')),
          findsOneWidget,
        );
        expect(
          find.textContaining('pre-restore backup'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('confirm_restore_flst_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('onboard_operation_success_banner')),
          findsOneWidget,
        );
        // Pre-restore backup was also saved (total 2 backups now)
        expect((await backupRepo.listBackups()).length, equals(2));

        // Onboard list reflects restored snapshot (REST_FX.ZD2 present)
        await tester.tap(find.byKey(const Key('custom_effects_tab_pedal')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('onboard_effect_item_REST_FX.ZD2')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'displays rollback status clearly when an onboard operation throws ZoomEffectSafetyException',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        h.transport.setVirtualZoomFiles({'FLST_SEQ.ZT2': buildDefaultFlst()});
        h.transport.setVirtualZoomFlashStorage(
          totalBytes: 4 * 1024 * 1024,
          freeBytes: 2 * 1024 * 1024,
        );

        final fakeManager = _StubOnboardEffectManager(
          fileTransferService: ZoomFileTransferService(transport: h.transport),
          backupRepository: backupRepo,
          onRemove: () async {
            throw const ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.flstVerificationFailed,
              message: 'Read-back verification failed after writing FLST_SEQ.ZT2.',
              rolledBack: true,
            );
          },
        );
        h.connection.setOnboardEffectManager(fakeManager);

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('remove_onboard_effect_COMP.ZD2')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('confirm_remove_from_pedal_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('onboard_operation_error_dialog')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Read-back verification failed'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Automatic FLST_SEQ.ZT2 rollback succeeded'),
          findsOneWidget,
        );
        expect(
          find.textContaining('About & Diagnostics'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'imports paired .ZD2 + .ZIC (case-insensitive stem) and Handy Guitar Lab .ZIP, attaches .ZIC per-entry, and shows subtle non-blocking note when installing without .ZIC',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        final flashDevice = MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {'FLST_SEQ.ZT2': buildDefaultFlst()},
          totalBytes: 4 * 1024 * 1024,
        );

        final shmrZd2 = _makeZd2Bytes(
          effectId: 0x040009B1,
          name: 'SHMR PLT',
          version: '1.00',
        );
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 1, 2, 3, 4, 5]);
        final soloZd2 = _makeZd2Bytes(
          effectId: 0x040009B2,
          name: 'SOLO FX',
          version: '1.00',
        );
        final soloZicZip = SimpleZipReader.buildZip({
          'EffectIcon/ZIC/solo_fx.zic': Uint8List.fromList([0x5A, 0x49, 0x43, 9, 8, 7]),
        });

        final fs = InMemoryImportFileSystem(
          initialFiles: {
            '/memory/Documents/SignalChainExports/SHMR_PLT.ZD2': shmrZd2,
            '/memory/Documents/SignalChainExports/shmr_plt.zic': shmrZic,
            '/memory/Documents/SignalChainExports/SOLO_FX.ZD2': soloZd2,
            '/memory/Documents/SignalChainExports/SOLO_ICON.ZIP': soloZicZip,
          },
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
                fileSystemOverride: fs,
                initialDirectoryOverride: '/memory/Documents/SignalChainExports',
                initialTabIndex: 1,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open file browser and multi-select SHMR_PLT.ZD2 + shmr_plt.zic
        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();

        final shmrZd2Checkbox = find.byKey(const Key('zd2_checkbox_SHMR_PLT.ZD2'));
        await tester.ensureVisible(shmrZd2Checkbox);
        await tester.tap(shmrZd2Checkbox);
        await tester.pumpAndSettle();

        final shmrZicCheckbox = find.byKey(const Key('zd2_checkbox_shmr_plt.zic'));
        await tester.ensureVisible(shmrZicCheckbox);
        await tester.tap(shmrZicCheckbox);
        await tester.pumpAndSettle();

        final importSelectedBtn = find.byKey(const Key('zd2_import_selected_button'));
        await tester.ensureVisible(importSelectedBtn);
        await tester.tap(importSelectedBtn);
        await tester.pumpAndSettle();

        // Also import SOLO_FX.ZD2 without a .ZIC first
        final soloImportBtn = find.byKey(const Key('zd2_import_single_SOLO_FX.ZD2'));
        await tester.ensureVisible(soloImportBtn);
        await tester.tap(soloImportBtn);
        await tester.pumpAndSettle();

        // Close file browser
        final hideBrowserBtn = find.byKey(const Key('custom_effects_import_button'));
        await tester.ensureVisible(hideBrowserBtn);
        await tester.tap(hideBrowserBtn);
        await tester.pumpAndSettle();

        // SHMR_PLT has ZIC badge paired with preserved .ZD2 stem SHMR_PLT.ZIC
        expect(
          find.descendant(
            of: find.byKey(const Key('custom_effect_zic_badge_0x040009B1')),
            matching: find.text('ZIC'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('custom_effect_zic_badge_0x040009B2')),
            matching: find.text('NO ZIC'),
          ),
          findsOneWidget,
        );

        // Install SOLO_FX without .ZIC -> shows non-blocking LCD note and still allows install
        final soloInstallBtn = find.byKey(
          const Key('install_local_effect_0x040009B2'),
        );
        await tester.ensureVisible(soloInstallBtn);
        await tester.tap(soloInstallBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('install_no_zic_note')), findsOneWidget);
        expect(
          find.textContaining('unlabeled tile'),
          findsOneWidget,
        );
        final confirmBtn = tester.widget<ElevatedButton>(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        expect(confirmBtn.onPressed, isNotNull);
        await tester.tap(find.byKey(const Key('cancel_install_to_pedal_button')));
        await tester.pumpAndSettle();

        // Attach .ZIC from Handy Guitar Lab .ZIP onto SOLO_FX via per-entry button
        final attachBtn = find.byKey(const Key('attach_zic_0x040009B2'));
        await tester.ensureVisible(attachBtn);
        await tester.tap(attachBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('attach_zic_banner')), findsOneWidget);
        final attachSoloZip = find.byKey(const Key('zic_attach_single_SOLO_ICON.ZIP'));
        await tester.ensureVisible(attachSoloZip);
        await tester.tap(attachSoloZip);
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('custom_effect_zic_badge_0x040009B2')),
            matching: find.text('ZIC'),
          ),
          findsOneWidget,
        );

        // Install SHMR_PLT -> uploads SHMR_PLT.ZIC before SHMR_PLT.ZD2!
        final shmrInstallBtn = find.byKey(
          const Key('install_local_effect_0x040009B1'),
        );
        await tester.ensureVisible(shmrInstallBtn);
        await tester.tap(shmrInstallBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('install_no_zic_note')), findsNothing);
        expect(find.textContaining('SHMR_PLT.ZIC'), findsWidgets);
        await tester.tap(find.byKey(const Key('confirm_install_to_pedal_button')));
        await tester.pumpAndSettle();

        expect(
          flashDevice.uploadedFiles,
          equals(['SHMR_PLT.ZIC', 'SHMR_PLT.ZD2', 'FLST_SEQ.ZT2']),
        );
      },
    );

    testWidgets(
      'displays calm factual copy without rollback-failure panic on pre-write rejection',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);
        h.transport.setVirtualZoomFiles({'FLST_SEQ.ZT2': buildDefaultFlst()});

        final fakeManager = _StubOnboardEffectManager(
          fileTransferService: ZoomFileTransferService(transport: h.transport),
          backupRepository: backupRepo,
          onRemove: () async {
            throw const ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.protectedFilename,
              message: '"BLANK.ZD2" is a protected Zoom system file and cannot be removed.',
              rolledBack: false,
            );
          },
        );
        h.connection.setOnboardEffectManager(fakeManager);

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('remove_onboard_effect_COMP.ZD2')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('confirm_remove_from_pedal_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Remove Blocked'), findsOneWidget);
        expect(
          find.textContaining('No changes were written to the pedal'),
          findsOneWidget,
        );
        expect(
          find.textContaining('rollback was not performed'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'auto-pairs companion .ZIC from sibling ../zic/ on .ZD2 import and batch-matches NO ZIC entries via Match .ZIC Folder',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);

        final shmrZd2 = _makeZd2Bytes(
          effectId: 0x040009C1,
          name: 'SHMR PLT',
          version: '1.00',
        );
        final tapeZd2 = _makeZd2Bytes(
          effectId: 0x040009C2,
          name: 'TAPE DLY',
          version: '1.00',
        );
        final fuzzZd2 = _makeZd2Bytes(
          effectId: 0x040009C3,
          name: 'FUZZ BOX',
          version: '1.00',
        );
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x11, 0x22]);
        final tapeZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x33, 0x44]);
        final fuzzZicZip = SimpleZipReader.buildZip({
          'EffectIcon/ZIC/fuzz_box.zic': Uint8List.fromList([0x5A, 0x49, 0x43, 0x55, 0x66]),
        });
        final existingShmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0xAA, 0xBB]);

        final fs = InMemoryImportFileSystem(
          initialFiles: {
            '/zoom_effects/ms70cdr_plus/zd2/SHMR_PLT.ZD2': shmrZd2,
            '/zoom_effects/ms70cdr_plus/zic/shmr_plt.zic': shmrZic,
            '/zoom_effects/ms70cdr_plus/zic/TAPE_DLY.ZIC': tapeZic,
            '/zoom_effects/ms70cdr_plus/zic/FUZZ_BOX.ZIP': fuzzZicZip,
          },
        );

        // Pre-seed TAPE DLY and FUZZ BOX as NO ZIC entries, plus an already-paired entry
        final tapeParsed = Zd2Parser.parse(tapeZd2, sourceFilename: 'TAPE_DLY.ZD2');
        final fuzzParsed = Zd2Parser.parse(fuzzZd2, sourceFilename: 'FUZZ_BOX.ZD2');
        final tapeEntry = CustomEffectEntry.fromParsedZd2(tapeParsed);
        final fuzzEntry = CustomEffectEntry.fromParsedZd2(fuzzParsed);
        await h.customRepo.upsert(tapeEntry, rawBytes: tapeZd2);
        await h.customRepo.upsert(fuzzEntry, rawBytes: fuzzZd2);
        EffectCatalogRegistry.registerCustomEffect(
          tapeEntry.toEffectDefinition(),
          generation: tapeEntry.generation,
        );
        EffectCatalogRegistry.registerCustomEffect(
          fuzzEntry.toEffectDefinition(),
          generation: fuzzEntry.generation,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
                fileSystemOverride: fs,
                initialDirectoryOverride: '/zoom_effects/ms70cdr_plus/zd2',
                initialTabIndex: 1,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Import SHMR_PLT.ZD2 from zd2/ -> auto-pairs shmr_plt.zic from sibling ../zic/
        await tester.tap(find.byKey(const Key('custom_effects_import_button')));
        await tester.pumpAndSettle();

        final importShmrBtn = find.byKey(const Key('zd2_import_single_SHMR_PLT.ZD2'));
        await tester.ensureVisible(importShmrBtn);
        await tester.tap(importShmrBtn);
        await tester.pumpAndSettle();

        expect(
          find.text('Imported SHMR_PLT (auto-paired SHMR_PLT.ZIC)'),
          findsOneWidget,
        );
        expect(
          await h.customRepo.loadZic(
            '0x040009C1',
            generationTag: DeviceGeneration.zoomMsPlus.name,
          ),
          equals(shmrZic),
        );

        // Overwrite SHMR_PLT's stored ZIC with sentinel bytes to verify Match Folder
        // does NOT overwrite already-paired entries.
        await h.customRepo.saveZic(
          '0x040009C1',
          existingShmrZic,
          generationTag: DeviceGeneration.zoomMsPlus.name,
        );

        // 2. Click "Match .ZIC Folder...", navigate up to ms70cdr_plus -> zic/, and match!
        final matchFolderBtn = find.byKey(
          const Key('custom_effects_match_zic_folder_button'),
        );
        await tester.ensureVisible(matchFolderBtn);
        await tester.tap(matchFolderBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('match_zic_folder_banner')), findsOneWidget);

        await tester.tap(find.byKey(const Key('zd2_up_dir_button')));
        await tester.pumpAndSettle();
        final zicDirTile = find.byKey(const Key('zd2_dir_zic'));
        await tester.ensureVisible(zicDirTile);
        await tester.tap(zicDirTile);
        await tester.pumpAndSettle();

        final confirmMatchBtn = find.byKey(
          const Key('confirm_match_zic_folder_button'),
        );
        await tester.ensureVisible(confirmMatchBtn);
        await tester.tap(confirmMatchBtn);
        await tester.pumpAndSettle();

        expect(find.text('Paired 2 icons from zic/'), findsOneWidget);
        expect(
          await h.customRepo.loadZic(
            '0x040009C2',
            generationTag: DeviceGeneration.zoomMsPlus.name,
          ),
          equals(tapeZic),
        );
        expect(
          await h.customRepo.loadZic(
            '0x040009C3',
            generationTag: DeviceGeneration.zoomMsPlus.name,
          ),
          equals(Uint8List.fromList([0x5A, 0x49, 0x43, 0x55, 0x66])),
        );
        // Already-paired SHMR_PLT was NOT overwritten!
        expect(
          await h.customRepo.loadZic(
            '0x040009C1',
            generationTag: DeviceGeneration.zoomMsPlus.name,
          ),
          equals(existingShmrZic),
        );
      },
    );
  });

  group('Category Remapping Install Dialog & Pedal-Matched Palette Sync', () {
    Future<({
      MockMidiTransport transport,
      DeviceConnectionController connection,
      PatchEditorController editor,
      InMemoryCustomEffectRepository customRepo,
      InMemoryFlstBackupRepository backupRepo,
      MockZoomFlashDevice flashDevice,
    })> createConnectedMs60bPlusHarness({
      required Uint8List initialFlst,
      Map<String, Uint8List>? extraFiles,
    }) async {
      const port = MidiPortDescriptor(
        id: 'ms60bp_remap_test',
        name: 'ZOOM MS-60B+',
        manufacturer: 'Zoom Corporation',
        isInput: true,
        isOutput: true,
      );
      final transport = MockMidiTransport(initialPorts: [port]);
      final backupRepo = InMemoryFlstBackupRepository();
      final customRepo = InMemoryCustomEffectRepository();
      final files = <String, Uint8List>{
        'FLST_SEQ.ZT2': initialFlst,
        'COMP.ZD2': _makeZd2Bytes(
          effectId: 0x01000010,
          name: 'DYN Comp',
          groupByte: 0x01,
          groupName: 'DYNAMICS',
          include16ByteTrailer: true,
        ),
        'HALL.ZD2': _makeZd2Bytes(
          effectId: 0x0B000010,
          name: 'Hall',
          groupByte: 0x0B,
          groupName: 'REVERB',
          include16ByteTrailer: true,
        ),
        ...?extraFiles,
      };
      final flashDevice = MockZoomFlashDevice(
        initialFiles: files,
        transport: transport,
      );
      final transferService = ZoomFileTransferService(
        transport: transport,
        packetTimeout: const Duration(milliseconds: 500),
        pcModeAckTimeout: const Duration(milliseconds: 50),
        closeAckTimeout: const Duration(milliseconds: 50),
      );
      final manager = ZoomOnboardEffectManager(
        fileTransferService: transferService,
        backupRepository: backupRepo,
      );
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.zoomMs60bPlus,
        enableHotPlugPolling: false,
        customEffectRepository: customRepo,
        flstBackupRepository: backupRepo,
        onboardEffectManager: manager,
        isTest: true,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: const Patch(
          id: 'palette_sync_patch',
          name: 'Sync Test',
          deviceFamily: DeviceFamily.zoomMs60bPlus,
          slots: [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x01000010',
              effectName: 'DYN Comp',
              isEnabled: true,
            ),
          ],
        ),
      );
      editor.setCustomEffectRepository(customRepo);

      await connection.connect(
        port,
        explicitFamily: DeviceFamily.zoomMs60bPlus,
        autoSyncBank: false,
        fetchCurrentPatch: false,
        autoDiscoverEffects: true,
      );

      return (
        transport: transport,
        connection: connection,
        editor: editor,
        customRepo: customRepo,
        backupRepo: backupRepo,
        flashDevice: flashDevice,
      );
    }

    testWidgets(
      'Install dialog shows default-ON native category toggle for cross-model SHMR_PLT.ZD2, '
      'uploads remapped group 0x0B with unchanged Effect ID, and keeps local library binary untouched',
      (tester) async {
        final baseFlst = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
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
            (
              groupByte: 0x0B,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'HALL.ZD2',
                  version: '1.00',
                  effectId: 0x0B000010,
                  installed: true,
                ),
              ],
            ),
          ],
        );

        final h = await createConnectedMs60bPlusHarness(initialFlst: baseFlst);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        const shmrId = 0x090001A0;
        final shmrZd2 = _makeZd2Bytes(
          effectId: shmrId,
          name: 'ShimmerPlt',
          groupByte: 0x09,
          groupName: 'REVERB',
          version: '1.10',
          include16ByteTrailer: true,
        );
        final originalSnapshot = Uint8List.fromList(shmrZd2);
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x10, 0x20, 0x30]);

        // Pre-populate Local Library with SHMR_PLT.ZD2 + companion SHMR_PLT.ZIC
        final parsed = Zd2Parser.parse(shmrZd2, sourceFilename: 'SHMR_PLT.ZD2');
        final entry = CustomEffectEntry.fromParsedZd2(
          parsed,
          zicFilename: 'SHMR_PLT.ZIC',
        );
        await h.customRepo.upsert(entry, rawBytes: shmrZd2, zicBytes: shmrZic);
        EffectCatalogRegistry.registerCustomEffect(
          entry.toEffectDefinition(),
          generation: entry.generation,
          groupByte: entry.groupByte,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 760,
                child: CustomEffectsDialog(
                  editorController: h.editor,
                  repository: h.customRepo,
                  backupRepository: h.backupRepo,
                  initialTabIndex: 1, // Local Library tab
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger Install to Pedal on SHMR_PLT.ZD2
        final installBtn = find.byKey(
          const Key('install_local_effect_0x090001A0'),
        );
        expect(installBtn, findsOneWidget);
        await tester.ensureVisible(installBtn);
        await tester.tap(installBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('install_confirm_dialog')), findsOneWidget);
        final toggleFinder = find.byKey(
          const Key('install_remap_category_toggle'),
        );
        expect(toggleFinder, findsOneWidget);
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isTrue);
        expect(
          find.text('Place in native category on pedal (REVERB)'),
          findsOneWidget,
        );
        expect(
          find.text('REVERB (0x0B, remapped from 0x09)'),
          findsOneWidget,
        );
        expect(find.text('0x090001A0 (unchanged)'), findsOneWidget);

        // Toggling OFF reverts preview to original 0x09; toggling back ON restores 0x0B
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isFalse);
        expect(find.text('REVERB (0x09, original)'), findsOneWidget);

        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isTrue);
        expect(
          find.text('REVERB (0x0B, remapped from 0x09)'),
          findsOneWidget,
        );

        // Confirm install
        await tester.tap(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        // Uploaded bytes on pedal have group 0x0B, valid CRC32, unchanged Effect ID
        final uploadedZd2 = h.flashDevice.readFile('SHMR_PLT.ZD2')!;
        expect(uploadedZd2[0x5F], equals(0x0B));
        expect(
          ByteData.sublistView(uploadedZd2).getUint32(0x60, Endian.little),
          equals(shmrId),
        );
        expect(Zd2Parser.parse(uploadedZd2).checksumValid, isTrue);
        expect(h.flashDevice.readFile('SHMR_PLT.ZIC'), equals(shmrZic));

        // Registered in FLST_SEQ.ZT2 under group 0x0B
        final flstEntry = h.connection.installedFlstEntries
            .singleWhere((e) => e.effectId == '0x090001A0');
        expect(flstEntry.groupByte, equals(0x0B));

        // Local library cached .ZD2 remains 100% unmodified
        final localBytes = await h.customRepo.loadBinary(
          '0x090001A0',
          generationTag: DeviceGeneration.zoomMsPlus.name,
        );
        expect(localBytes, equals(originalSnapshot));
        expect(localBytes![0x5F], equals(0x09));
      },
    );

    testWidgets(
      'Effect Palette routes non-stock effects by installed FLST_SEQ group byte (0x0B -> Reverb despite 0x09 ID top byte), '
      'lists all installed non-stock effects in Custom tab, inserts identical slots from both, and refreshes live on install/remove',
      (tester) async {
        final baseFlst = buildSyntheticFlstSeq(
          deviceName: 'MS-60B+',
          groups: const [
            (
              groupByte: 0x01,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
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
            (
              groupByte: 0x0B,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'HALL.ZD2',
                  version: '1.00',
                  effectId: 0x0B000010,
                  installed: true,
                ),
              ],
            ),
            (
              groupByte: 0x1F,
              includeCloseMarker: true,
              entries: [],
            ),
          ],
        );

        final h = await createConnectedMs60bPlusHarness(initialFlst: baseFlst);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 420,
                height: 680,
                child: EffectBankPaletteWidget(controller: h.editor),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        List<String?> currentPaletteCategories() {
          final dropdown = tester.widget<DropdownButton<String>>(
            find.byKey(const Key('palette_category_dropdown')),
          );
          return dropdown.items!.map((i) => i.value).toList();
        }

        Future<void> selectPaletteCategory(String category) async {
          await tester.tap(find.byKey(const Key('palette_category_dropdown')));
          await tester.pumpAndSettle();
          final keyFinder = find.byKey(Key('palette_category_item_$category'));
          if (keyFinder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              keyFinder,
              100.0,
              scrollable: find.byType(Scrollable).last,
            );
          }
          await tester.ensureVisible(keyFinder.last);
          await tester.tap(keyFinder.last, warnIfMissed: false);
          await tester.pumpAndSettle();
        }

        // Before install: Custom category is not present and 0x090001A0 is not in palette
        expect(currentPaletteCategories(), isNot(contains('Custom')));

        Future<T> runWithFakeClock<T>(Future<T> future) async {
          bool done = false;
          late T result;
          Object? error;
          StackTrace? stack;
          future.then(
            (v) {
              result = v;
              done = true;
            },
            onError: (Object e, StackTrace s) {
              error = e;
              stack = s;
              done = true;
            },
          );
          for (int i = 0; i < 60 && !done; i++) {
            await tester.pump(const Duration(milliseconds: 25));
          }
          if (!done) {
            throw StateError('Timed out waiting for async operation in FakeAsync');
          }
          if (error != null) {
            Error.throwWithStackTrace(error!, stack!);
          }
          await tester.pumpAndSettle();
          return result;
        }

        // 1. Install cross-model SHMR_PLT.ZD2 (0x090001A0, REVERB 0x09 -> 0x0B)
        const shmrId = 0x090001A0;
        final shmrZd2 = _makeZd2Bytes(
          effectId: shmrId,
          name: 'Shimmer Rev',
          groupByte: 0x09,
          groupName: 'REVERB',
          include16ByteTrailer: true,
        );
        final shmrZic = Uint8List.fromList([0x5A, 0x49, 0x43, 0x01, 0x02]);
        await runWithFakeClock(
          h.connection.installEffectOnPedal(
            filename: 'SHMR_PLT.ZD2',
            zd2Bytes: shmrZd2,
            zicBytes: shmrZic,
            remapCategoryToDevice: true,
          ),
        );

        // Also install a custom .ZD2 in an unmapped group 0x1F -> falls back to Custom
        const exoticId = 0x1F000999;
        final exoticZd2 = _makeZd2Bytes(
          effectId: exoticId,
          name: 'EXOTIC LAB',
          groupByte: 0x1F,
          groupName: 'EXOTIC',
          include16ByteTrailer: true,
        );
        await runWithFakeClock(
          h.connection.installEffectOnPedal(
            filename: 'EXOTIC.ZD2',
            zd2Bytes: exoticZd2,
            remapCategoryToDevice: true,
          ),
        );

        // Live refresh WITHOUT reconnect:
        // Reverb tab contains Shimmer Rev (FLST group 0x0B) with its cross-model badge!
        await selectPaletteCategory('Reverb');
        expect(
          find.byKey(const Key('palette_click_0x090001A0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('origin_badge_crossModel_0x090001A0')),
          findsOneWidget,
        );
        // Unmapped group 0x1F effect does NOT appear in Reverb
        expect(
          find.byKey(const Key('palette_click_0x1F000999')),
          findsNothing,
        );

        // Tap Shimmer Rev from Reverb tab -> adds slot 1
        await tester.tap(find.byKey(const Key('palette_click_0x090001A0')));
        await tester.pumpAndSettle();
        final slotFromReverb = h.editor.patch!.slots[1];
        expect(slotFromReverb.effectId, equals('0x090001A0'));

        // SFX tab (group 0x09, matching Effect ID top byte) does NOT contain Shimmer Rev!
        await selectPaletteCategory('SFX');
        expect(
          find.byKey(const Key('palette_click_0x090001A0')),
          findsNothing,
        );

        // Custom tab lists ALL installed non-stock effects (both Shimmer Rev AND EXOTIC LAB)
        await selectPaletteCategory('Custom');
        expect(
          find.byKey(const Key('palette_click_0x090001A0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('palette_click_0x1F000999')),
          findsOneWidget,
        );

        // Tap Shimmer Rev from Custom tab -> adds slot 2 with IDENTICAL Effect ID & parameters!
        await tester.tap(find.byKey(const Key('palette_click_0x090001A0')));
        await tester.pumpAndSettle();
        final slotFromCustom = h.editor.patch!.slots[2];
        expect(slotFromCustom.effectId, equals(slotFromReverb.effectId));
        expect(
          slotFromCustom.parameters.map((p) => p.descriptor.name).toList(),
          equals(slotFromReverb.parameters.map((p) => p.descriptor.name).toList()),
        );
        expect(
          slotFromCustom.parameters.map((p) => p.currentValue).toList(),
          equals(slotFromReverb.parameters.map((p) => p.currentValue).toList()),
        );

        // Remove Shimmer Rev from pedal -> IMMEDIATELY disappears from Custom and Reverb tabs!
        await runWithFakeClock(
          h.connection.removeEffectFromPedal(intEffectId: shmrId),
        );

        expect(
          find.byKey(const Key('palette_click_0x090001A0')),
          findsNothing,
        );
        // EXOTIC LAB still present in Custom tab
        expect(
          find.byKey(const Key('palette_click_0x1F000999')),
          findsOneWidget,
        );

        await selectPaletteCategory('Reverb');
        expect(
          find.byKey(const Key('palette_click_0x090001A0')),
          findsNothing,
        );

        // Remove EXOTIC LAB -> Custom tab disappears cleanly without reconnect!
        await runWithFakeClock(
          h.connection.removeEffectFromPedal(intEffectId: exoticId),
        );
        expect(currentPaletteCategories(), isNot(contains('Custom')));
      },
    );
  });

  group('Remove confirmation dialog patch-usage warnings', () {
    const zoomPort = MidiPortDescriptor(
      id: 'zoom_ms60b_patch_usage',
      name: 'ZOOM MS-60B+ MIDI 1',
      manufacturer: 'Zoom Corporation',
      isInput: true,
      isOutput: true,
    );

    Uint8List buildFlstWithCustom() {
      return buildSyntheticFlstSeq(
        deviceName: 'MS-60B+',
        groups: const [
          (
            groupByte: 0x01,
            includeCloseMarker: true,
            entries: [
              (
                filename: 'COMP.ZD2',
                version: '1.00',
                effectId: 0x01000010,
                installed: true,
              ),
            ],
          ),
          (
            groupByte: 0x04,
            includeCloseMarker: true,
            entries: [
              (
                filename: 'MY_NAM.ZD2',
                version: '1.00',
                effectId: 0x04000999,
                installed: true,
              ),
            ],
          ),
        ],
      );
    }

    testWidgets(
      'shows affected loaded patches warning without extra MIDI reads and still allows removal',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);

        final customBytes = _makeZd2Bytes(
          effectId: 0x04000999,
          name: 'MY NAM',
        );
        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {
            'FLST_SEQ.ZT2': buildFlstWithCustom(),
            'MY_NAM.ZD2': customBytes,
          },
          totalBytes: 4 * 1024 * 1024,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        // Populate loaded in-memory bank slots (2 matching, 1 unrelated)
        h.connection.updateBankSlot(
          2,
          patchName: 'Funk Slap',
          patch: const Patch(
            id: 'slot_2',
            name: 'Funk Slap',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            slots: [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x04000999',
                effectName: 'MY NAM',
              ),
              EffectSlot(
                slotIndex: 1,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
              ),
              EffectSlot(
                slotIndex: 3,
                effectId: '0x04000999',
                effectName: 'MY NAM',
              ),
            ],
          ),
        );
        h.connection.updateBankSlot(
          7,
          patchName: 'Clean Bass',
          patch: const Patch(
            id: 'slot_7',
            name: 'Clean Bass',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            slots: [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
              ),
            ],
          ),
        );
        h.connection.updateBankSlot(
          15,
          patchName: 'Solo Lead',
          patch: const Patch(
            id: 'slot_15',
            name: 'Solo Lead',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            slots: [
              EffectSlot(
                slotIndex: 1,
                effectId: '0x04000999',
                effectName: 'MY NAM',
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sentCountBeforeOpen = h.transport.sentMessages.length;

        final removeBtn = find.byKey(
          const Key('remove_onboard_effect_MY_NAM.ZD2'),
        );
        await tester.ensureVisible(removeBtn);
        await tester.tap(removeBtn);
        await tester.pumpAndSettle();

        // Strictly read-only: opening Remove dialog emits zero extra MIDI traffic
        expect(h.transport.sentMessages.length, sentCountBeforeOpen);

        // Warning banner is shown with affected patches and disabled-slot note
        expect(find.byKey(const Key('remove_confirm_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('remove_patch_usage_warning')),
          findsOneWidget,
        );
        expect(find.text('Currently used in 2 loaded patches:'), findsOneWidget);
        expect(
          find.byKey(const Key('remove_patch_usage_item_2')),
          findsOneWidget,
        );
        expect(find.text('• #02 Funk Slap (Slots 1, 4)'), findsOneWidget);
        expect(
          find.byKey(const Key('remove_patch_usage_item_15')),
          findsOneWidget,
        );
        expect(find.text('• #15 Solo Lead (Slot 2)'), findsOneWidget);
        expect(
          find.byKey(const Key('remove_patch_usage_item_7')),
          findsNothing,
        );
        expect(find.byKey(const Key('remove_patch_usage_more')), findsNothing);
        expect(
          find.textContaining(
            'appear disabled on the pedal until replaced or this effect is reinstalled',
          ),
          findsOneWidget,
        );

        // Remove confirmation button remains enabled and removal proceeds
        final confirmBtnFinder = find.byKey(
          const Key('confirm_remove_from_pedal_button'),
        );
        final confirmBtn = tester.widget<ElevatedButton>(confirmBtnFinder);
        expect(confirmBtn.onPressed, isNotNull);

        await tester.tap(confirmBtnFinder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('onboard_effect_item_MY_NAM.ZD2')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'truncates affected patch list to first 5 matches plus "+N more"',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);

        final customBytes = _makeZd2Bytes(
          effectId: 0x04000999,
          name: 'MY NAM',
        );
        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {
            'FLST_SEQ.ZT2': buildFlstWithCustom(),
            'MY_NAM.ZD2': customBytes,
          },
          totalBytes: 4 * 1024 * 1024,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        const matchingIndices = [1, 3, 5, 7, 9, 11, 13];
        for (final idx in matchingIndices) {
          h.connection.updateBankSlot(
            idx,
            patchName: 'Patch $idx',
            patch: Patch(
              id: 'slot_$idx',
              name: 'Patch $idx',
              deviceFamily: DeviceFamily.zoomMs60bPlus,
              slots: const [
                EffectSlot(
                  slotIndex: 0,
                  effectId: '0x04000999',
                  effectName: 'MY NAM',
                ),
              ],
            ),
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final removeBtn = find.byKey(
          const Key('remove_onboard_effect_MY_NAM.ZD2'),
        );
        await tester.ensureVisible(removeBtn);
        await tester.tap(removeBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('remove_patch_usage_warning')),
          findsOneWidget,
        );
        expect(find.text('Currently used in 7 loaded patches:'), findsOneWidget);

        // First 5 matches rendered
        for (final idx in const [1, 3, 5, 7, 9]) {
          expect(
            find.byKey(Key('remove_patch_usage_item_$idx')),
            findsOneWidget,
          );
        }
        // Remaining 2 collapsed into "+2 more"
        expect(
          find.byKey(const Key('remove_patch_usage_item_11')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('remove_patch_usage_item_13')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('remove_patch_usage_more')),
          findsOneWidget,
        );
        expect(find.text('+2 more'), findsOneWidget);
      },
    );

    testWidgets(
      'omits patch-usage warning when zero loaded patches reference the effect and proceeds cleanly',
      (tester) async {
        final h = createHarness();
        final backupRepo = InMemoryFlstBackupRepository();
        h.connection.setFlstBackupRepository(backupRepo);
        h.connection.setCustomEffectRepository(h.customRepo);
        h.transport.addPort(zoomPort);

        final customBytes = _makeZd2Bytes(
          effectId: 0x04000999,
          name: 'MY NAM',
        );
        MockZoomFlashDevice(
          transport: h.transport,
          initialFiles: {
            'FLST_SEQ.ZT2': buildFlstWithCustom(),
            'MY_NAM.ZD2': customBytes,
          },
          totalBytes: 4 * 1024 * 1024,
        );

        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        await h.connection.connect(
          zoomPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
        );

        // Loaded bank only uses COMP.ZD2, not MY_NAM.ZD2
        h.connection.updateBankSlot(
          0,
          patchName: 'Comp Only',
          patch: const Patch(
            id: 'slot_0',
            name: 'Comp Only',
            deviceFamily: DeviceFamily.zoomMs60bPlus,
            slots: [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: CustomEffectsDialog(
                editorController: h.editor,
                repository: h.customRepo,
                backupRepository: backupRepo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final removeBtn = find.byKey(
          const Key('remove_onboard_effect_MY_NAM.ZD2'),
        );
        await tester.ensureVisible(removeBtn);
        await tester.tap(removeBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('remove_confirm_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('remove_patch_usage_warning')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('confirm_remove_from_pedal_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('onboard_effect_item_MY_NAM.ZD2')),
          findsNothing,
        );
      },
    );
  });

  group('ZEM Database & Zd2RemapPlan Install Dialog UI (Phase 3B)', () {
    late ZemEffectDatabase zemDb;

    setUpAll(() {
      final jsonFile = File('assets/data/zem_effects_zd2.json');
      expect(jsonFile.existsSync(), isTrue);
      zemDb = ZemEffectDatabase.fromJsonString(jsonFile.readAsStringSync());
    });

    const zoomPort = MidiPortDescriptor(
      id: 'zoom_ms60bp_zem',
      name: 'ZOOM MS-60B+',
      manufacturer: 'Zoom Corporation',
      isInput: true,
      isOutput: true,
    );

    Future<
      ({
        MockMidiTransport transport,
        DeviceConnectionController connection,
        PatchEditorController editor,
        InMemoryCustomEffectRepository customRepo,
        InMemoryFlstBackupRepository backupRepo,
        MockZoomFlashDevice flashDevice,
      })
    >
    createConnectedZemHarness({required Uint8List initialFlst}) async {
      final transport = MockMidiTransport();
      transport.addPort(zoomPort);
      final customRepo = InMemoryCustomEffectRepository();
      final backupRepo = InMemoryFlstBackupRepository();
      final flashDevice = MockZoomFlashDevice(
        transport: transport,
        initialFiles: {'FLST_SEQ.ZT2': initialFlst},
      );
      final transferService = ZoomFileTransferService(
        transport: transport,
        packetTimeout: const Duration(milliseconds: 500),
        pcModeAckTimeout: const Duration(milliseconds: 50),
        closeAckTimeout: const Duration(milliseconds: 50),
      );
      final manager = ZoomOnboardEffectManager(
        fileTransferService: transferService,
        backupRepository: backupRepo,
      );
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.zoomMs60bPlus,
        enableHotPlugPolling: false,
        customEffectRepository: customRepo,
        flstBackupRepository: backupRepo,
        onboardEffectManager: manager,
        isTest: true,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: const Patch(
          id: 'zem_ui_test_patch',
          name: 'ZEM Test',
          deviceFamily: DeviceFamily.zoomMs60bPlus,
          slots: [],
        ),
      );
      editor.setCustomEffectRepository(customRepo);

      await connection.connect(
        zoomPort,
        explicitFamily: DeviceFamily.zoomMs60bPlus,
        autoSyncBank: false,
        fetchCurrentPatch: false,
        autoDiscoverEffects: true,
      );

      return (
        transport: transport,
        connection: connection,
        editor: editor,
        customRepo: customRepo,
        backupRepo: backupRepo,
        flashDevice: flashDevice,
      );
    }

    testWidgets(
      'CustomEffectsDialog install dialog displays ZEM rc badge, 0x0C patch preview, Types ZD2 0x5F, O/A manual toggle, and uploads patched binary without mutating local file',
      (tester) async {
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
                (
                  filename: 'DYN_COMP.ZD2',
                  version: '1.00',
                  effectId: 0x01000010,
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
        final h = await createConnectedZemHarness(initialFlst: baseFlst);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        // BitCrush v1.00 (Zoom Four 0x07000000, ID 0x07000060, group 0x07 SFX).
        // On MS-60B+: rc, priority 100, A (0x07FE00F0), Types ZD2 SFX -> 0x09.
        final bitcrushBytes = _makeZd2Bytes(
          effectId: 0x07000060,
          name: 'BitCrush',
          targetMask: 0x00000007, // 0x07000000 BE
          version: '1.00',
          groupByte: 0x07,
          groupName: 'SFX',
          include16ByteTrailer: true,
        );
        final localSnapshot = Uint8List.fromList(bitcrushBytes);
        final parsedBitcrush = Zd2Parser.parse(
          bitcrushBytes,
          sourceFilename: 'BITCRUSH.ZD2',
        );
        await h.customRepo.upsert(
          CustomEffectEntry.fromParsedZd2(parsedBitcrush),
          rawBytes: bitcrushBytes,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 820,
                child: CustomEffectsDialog(
                  editorController: h.editor,
                  repository: h.customRepo,
                  backupRepository: h.backupRepo,
                  zemDatabase: zemDb,
                  initialTabIndex: 1, // Local Library tab
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Compact ZEM rc badge rendered on local library card
        expect(
          find.descendant(
            of: find.byKey(const Key('custom_effect_zem_badge_0x07000060')),
            matching: find.text('rc'),
          ),
          findsOneWidget,
        );

        // Tap Install on BITCRUSH.ZD2 (cross-gen Zoom Four rc -> MS-60B+)
        final installBtn = find.byKey(
          const Key('install_local_effect_0x07000060'),
        );
        expect(installBtn, findsOneWidget);
        await tester.ensureVisible(installBtn);
        await tester.tap(installBtn);
        await tester.pumpAndSettle();

        // ZEM compatibility badge, priority, and 0x0C + 0x5F + 0x60 patch preview
        expect(find.byKey(const Key('install_confirm_dialog')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('install_zem_compatibility_badge')),
            matching: find.text('0xC Header Patch (rc)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('install_zem_priority_label')),
            matching: find.text('Priority: 100'),
          ),
          findsOneWidget,
        );
        // Raw hex patch details are tucked inside the collapsible Technical Details tile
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
        expect(
          find.descendant(
            of: find.byKey(const Key('install_patch_0x5f_preview')),
            matching: find.textContaining('0x07 → 0x09 (SFX) • ZEM Types ZD2'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('install_zem_recommends_alt_note')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ChoiceChip>(find.byKey(const Key('install_index_choice_a')))
              .selected,
          isTrue,
        );

        // Toggle O/A override to Original (O) -> updates 0x60 preview live
        final oChip = find.byKey(const Key('install_index_choice_o'));
        await tester.ensureVisible(oChip);
        await tester.tap(oChip);
        await tester.pumpAndSettle();
        expect(
          tester.widget<ChoiceChip>(oChip).selected,
          isTrue,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('install_patch_0x60_preview')),
            matching: find.text('Original (O) • 0x07000060'),
          ),
          findsOneWidget,
        );

        // Toggle back to Alternative (A) -> restores 0x07FE00F0 live
        final aChip = find.byKey(const Key('install_index_choice_a'));
        await tester.ensureVisible(aChip);
        await tester.tap(aChip);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('install_patch_0x60_preview')),
            matching: find.textContaining('0x07FE00F0'),
          ),
          findsOneWidget,
        );

        // Confirm install -> uploaded binary is patched (0x0C, 0x5F, 0x60) & CRC32 valid
        await tester.tap(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        final uploaded = h.flashDevice.readFile('BITCRUSH.ZD2');
        expect(uploaded, isNotNull);
        expect(uploaded!.sublist(0x0C, 0x10), equals([0x90, 0x00, 0x00, 0x00]));
        expect(uploaded[0x5F], equals(0x09));
        expect(
          ByteData.sublistView(uploaded).getUint32(0x60, Endian.little),
          equals(0x07FE00F0),
        );
        expect(Zd2Parser.parse(uploaded).checksumValid, isTrue);

        // Registered in FLST_SEQ.ZT2 with post-patch alt ID 0x07FE00F0 and group 0x09
        final installedEntry = h.connection.installedFlstEntries.singleWhere(
          (e) => e.filename.toUpperCase() == 'BITCRUSH.ZD2',
        );
        expect(installedEntry.intEffectId, equals(0x07FE00F0));
        expect(installedEntry.groupByte, equals(0x09));

        // Local cached .ZD2 binary remains 100% untouched on disk/repository
        final localAfter = await h.customRepo.loadBinary(
          '0x07000060',
          generationTag: DeviceGeneration.zoomFour.name,
        );
        expect(localAfter, equals(localSnapshot));
      },
    );

    testWidgets(
      'CustomEffectsDialog install dialog auto-resolves O -> A on live FLST_SEQ.ZT2 ID collision and blocks if user manually forces colliding O',
      (tester) async {
        // SHMR_PLT.ZD2 (Shimmer2): index = 0x090001A8 (O), altIndex = 0x09FE01B0 (A),
        // ms60bp default is 'O' (c, priority 60).
        // Occupy 0x090001A8 with a DIFFERENT installed filename to trigger O -> A collision fallback!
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
              groupByte: 0x0B,
              includeCloseMarker: true,
              entries: [
                (
                  filename: 'EXIST_FX.ZD2',
                  version: '1.00',
                  effectId: 0x090001A8,
                  installed: true,
                ),
              ],
            ),
          ],
        );
        final h = await createConnectedZemHarness(initialFlst: baseFlst);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        final shmrBytes = _makeZd2Bytes(
          effectId: 0x090001A8,
          name: 'Shimmer2',
          targetMask: 0x00000080,
          version: '1.00',
          groupByte: 0x09,
          groupName: 'REVERB',
          include16ByteTrailer: true,
        );
        final parsedShmr = Zd2Parser.parse(
          shmrBytes,
          sourceFilename: 'SHMR_PLT.ZD2',
        );
        await h.customRepo.upsert(
          CustomEffectEntry.fromParsedZd2(parsedShmr),
          rawBytes: shmrBytes,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 820,
                child: CustomEffectsDialog(
                  editorController: h.editor,
                  repository: h.customRepo,
                  backupRepository: h.backupRepo,
                  zemDatabase: zemDb,
                  initialTabIndex: 1,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final installBtn = find.byKey(
          const Key('install_local_effect_0x090001A8'),
        );
        await tester.ensureVisible(installBtn);
        await tester.tap(installBtn);
        await tester.pumpAndSettle();

        // Auto-switched O -> A to avoid collision with EXIST_FX.ZD2
        expect(
          find.byKey(const Key('install_collision_auto_resolved_note')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Auto-switched O → A'),
          findsOneWidget,
        );
        expect(
          find.textContaining('EXIST_FX.ZD2'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ChoiceChip>(find.byKey(const Key('install_index_choice_a')))
              .selected,
          isTrue,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const Key('confirm_install_to_pedal_button')),
              )
              .onPressed,
          isNotNull,
        );

        // Manually forcing Original (O) surfaces live collision warning and disables Install
        final oChip = find.byKey(const Key('install_index_choice_o'));
        await tester.ensureVisible(oChip);
        await tester.tap(oChip);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('install_collision_warning_banner')),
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

        // Switching back to Alternative (A) clears collision and re-enables Install
        final aChip = find.byKey(const Key('install_index_choice_a'));
        await tester.ensureVisible(aChip);
        await tester.tap(aChip);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('install_collision_warning_banner')),
          findsNothing,
        );
        expect(
          tester
              .widget<ElevatedButton>(
                find.byKey(const Key('confirm_install_to_pedal_button')),
              )
              .onPressed,
          isNotNull,
        );

        await tester.tap(
          find.byKey(const Key('confirm_install_to_pedal_button')),
        );
        await tester.pumpAndSettle();

        final uploaded = h.flashDevice.readFile('SHMR_PLT.ZD2');
        expect(uploaded, isNotNull);
        expect(
          ByteData.sublistView(uploaded!).getUint32(0x60, Endian.little),
          equals(0x09FE01B0),
        );
      },
    );

    testWidgets(
      'CustomEffectsDialog blocks installation of a ZEM n / priority 255 effect until explicit override checkbox is checked',
      (tester) async {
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
          ],
        );
        final h = await createConnectedZemHarness(initialFlst: baseFlst);
        addTearDown(() async {
          h.editor.dispose();
          h.connection.dispose();
          await h.transport.dispose();
        });

        // OPTCMP88.ZD2: 88 kHz variant marked 'n' & priority 255 on MS-60B+.
        final opt88Bytes = _makeZd2Bytes(
          effectId: 0x01090080,
          name: 'OptComp',
          targetMask: 0x00000008, // 0x08000000 BE
          version: '1.00',
          groupByte: 0x01,
          groupName: 'DYNAMICS',
          include16ByteTrailer: true,
        );
        final parsedOpt88 = Zd2Parser.parse(
          opt88Bytes,
          sourceFilename: 'OPTCMP88.ZD2',
        );
        await h.customRepo.upsert(
          CustomEffectEntry.fromParsedZd2(parsedOpt88),
          rawBytes: opt88Bytes,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 820,
                child: CustomEffectsDialog(
                  editorController: h.editor,
                  repository: h.customRepo,
                  backupRepository: h.backupRepo,
                  zemDatabase: zemDb,
                  initialTabIndex: 1,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final installBtn = find.byKey(
          const Key('install_local_effect_0x01090080'),
        );
        await tester.ensureVisible(installBtn);
        await tester.tap(installBtn);
        await tester.pumpAndSettle();

        // Incompatible (n) badge, Priority 255, prominent warning banner, Install disabled by default
        expect(
          find.descendant(
            of: find.byKey(const Key('install_zem_compatibility_badge')),
            matching: find.text('Incompatible (n)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('install_zem_priority_label')),
            matching: find.text('Priority: 255 (unavailable)'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('install_zem_incompatible_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Install anyway (marked incompatible in ZEM database)'),
          findsOneWidget,
        );

        final confirmBtnFinder = find.byKey(
          const Key('confirm_install_to_pedal_button'),
        );
        expect(
          tester.widget<ElevatedButton>(confirmBtnFinder).onPressed,
          isNull,
        );

        // Checking the explicit override checkbox enables Install
        final overrideCheckbox = find.byKey(
          const Key('install_incompatible_override_checkbox'),
        );
        await tester.ensureVisible(overrideCheckbox);
        await tester.tap(overrideCheckbox);
        await tester.pumpAndSettle();

        expect(
          tester.widget<ElevatedButton>(confirmBtnFinder).onPressed,
          isNotNull,
        );

        // Confirming installs cleanly with allowIncompatibleOverride: true
        await tester.tap(confirmBtnFinder);
        await tester.pumpAndSettle();

        expect(h.flashDevice.readFile('OPTCMP88.ZD2'), isNotNull);
        expect(
          find.byKey(const Key('onboard_operation_success_banner')),
          findsOneWidget,
        );
      },
    );
  });
}

class _StubOnboardEffectManager extends ZoomOnboardEffectManager {
  final Future<ZoomEffectInstallResult> Function({
    void Function(ZoomEffectOperationProgress)? onProgress,
  })? onInstall;
  final Future<ZoomEffectRemoveResult> Function()? onRemove;

  const _StubOnboardEffectManager({
    required super.fileTransferService,
    required super.backupRepository,
    this.onInstall,
    this.onRemove,
  });

  @override
  Future<ZoomEffectInstallResult> installEffect({
    required String filename,
    required Uint8List zd2Bytes,
    required DeviceFamily activeFamily,
    Uint8List? zicBytes,
    bool allowOverwrite = false,
    bool remapCategoryToDevice = true,
    ZemEffectDatabase? zemDatabase,
    Zd2RemapPlan? remapPlan,
    bool allowIncompatibleOverride = false,
    void Function(ZoomEffectOperationProgress)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    if (onInstall != null) {
      return onInstall!(onProgress: onProgress);
    }
    return super.installEffect(
      filename: filename,
      zd2Bytes: zd2Bytes,
      activeFamily: activeFamily,
      zicBytes: zicBytes,
      allowOverwrite: allowOverwrite,
      remapCategoryToDevice: remapCategoryToDevice,
      zemDatabase: zemDatabase,
      remapPlan: remapPlan,
      allowIncompatibleOverride: allowIncompatibleOverride,
      onProgress: onProgress,
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  @override
  Future<ZoomEffectRemoveResult> removeEffect({
    required int intEffectId,
    required DeviceFamily activeFamily,
    bool allowMissingFileCleanup = false,
    void Function(ZoomEffectOperationProgress)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    if (onRemove != null) {
      return onRemove!();
    }
    return super.removeEffect(
      intEffectId: intEffectId,
      activeFamily: activeFamily,
      allowMissingFileCleanup: allowMissingFileCleanup,
      onProgress: onProgress,
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }
}

