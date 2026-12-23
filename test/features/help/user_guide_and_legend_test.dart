import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/archive/hgl_archive_client.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/custom_effect_repository.dart';
import 'package:signal_chain_flutter/core/storage/in_memory_patch_library_repository.dart';
import 'package:signal_chain_flutter/features/connection/connection_bar_widget.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/custom_effects_dialog.dart';
import 'package:signal_chain_flutter/features/editor/hgl_archive_browser_dialog.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/features/editor/patch_metadata_header_widget.dart';
import 'package:signal_chain_flutter/features/library/patch_library_controller.dart';
import 'package:signal_chain_flutter/features/library/patch_library_drawer_or_panel.dart';
import 'package:signal_chain_flutter/features/theme/studio_theme.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';

class _SimpleCatalogTransport extends HglHttpTransport {
  @override
  Future<HglHttpResponse> get(
    Uri uri, {
    Duration? connectionTimeout,
    Duration? requestTimeout,
  }) async {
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
            ],
          }),
        ),
      ),
    );
  }
}

void main() {
  setUpAll(() {
    EffectCatalogRegistry.ensureInitialized();
  });

  Widget wrap(Widget child) {
    return MaterialApp(
      theme: StudioTheme.darkTheme,
      home: Scaffold(body: child),
    );
  }

  group('Phase 2C — UserGuideDialog & Shared ZEM Legend', () {
    testWidgets(
      'help_guide_button opens UserGuideDialog across desktop and narrow widths and switches all 4 tabs',
      (tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final size in const [Size(1280, 800), Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final transport = MockMidiTransport();
          final connection = DeviceConnectionController(
            transport: transport,
            defaultFamily: DeviceFamily.zoomMs60bPlus,
            enableHotPlugPolling: false,
            isTest: true,
          );
          final editor = PatchEditorController(
            transport: transport,
            connectionController: connection,
          );
          final library = PatchLibraryController(
            repository: InMemoryPatchLibraryRepository(),
          );
          addTearDown(() async {
            library.dispose();
            editor.dispose();
            connection.dispose();
            await transport.dispose();
          });

          await tester.pumpWidget(
            wrap(
              ConnectionBarWidget(
                connectionController: connection,
                editorController: editor,
                libraryController: library,
                onToggleLibrary: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final helpBtn = find.byKey(const Key('help_guide_button'));
          expect(helpBtn, findsOneWidget);
          await tester.tap(helpBtn);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('user_guide_dialog')), findsOneWidget);
          expect(find.textContaining('alsa-utils'), findsOneWidget);
          expect(find.textContaining('PC Mode'), findsWidgets);

          // Tab 2: Storage & Chain
          final storageTab = find.byKey(const Key('guide_tab_storage'));
          await tester.ensureVisible(storageTab);
          await tester.tap(storageTab);
          await tester.pumpAndSettle();
          expect(find.textContaining('Live Edit Buffer'), findsOneWidget);
          expect(find.textContaining('OUT ← IN'), findsWidgets);
          expect(find.textContaining('R-Out'), findsWidgets);

          // Tab 3: Effects & ZEM (shared legend + factory reset warning)
          final effectsTab = find.byKey(const Key('guide_tab_effects'));
          await tester.ensureVisible(effectsTab);
          await tester.tap(effectsTab);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('zem_legend_factory_reset_warning')),
            findsOneWidget,
          );
          expect(find.text('Stock (✔)'), findsOneWidget);
          expect(find.text('Incompatible (n)'), findsOneWidget);

          // Tab 4: Stage & Shortcuts
          final stageTab = find.byKey(const Key('guide_tab_stage'));
          await tester.ensureVisible(stageTab);
          await tester.tap(stageTab);
          await tester.pumpAndSettle();
          expect(find.textContaining('Ctrl+Z / Cmd+Z'), findsOneWidget);
          expect(find.textContaining('Ctrl+Y / Ctrl+Shift+Z'), findsOneWidget);

          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const Key('user_guide_close_button')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('user_guide_dialog')), findsNothing);
        }
      },
    );

    testWidgets(
      'CustomEffectsDialog opens shared ZEM Legend dialog from tappable Legend button',
      (tester) async {
        final transport = MockMidiTransport();
        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          isTest: true,
        );
        final editor = PatchEditorController(
          transport: transport,
          connectionController: connection,
        );
        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await transport.dispose();
        });

        await tester.pumpWidget(
          wrap(
            CustomEffectsDialog(
              editorController: editor,
              repository: InMemoryCustomEffectRepository(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final legendBtn = find.byKey(const Key('custom_effects_legend_button'));
        expect(legendBtn, findsOneWidget);
        await tester.tap(legendBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('zem_legend_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('zem_legend_factory_reset_warning')),
          findsOneWidget,
        );
        expect(find.text('0xC Header Patch (rc)'), findsOneWidget);

        await tester.tap(find.byKey(const Key('zem_legend_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zem_legend_dialog')), findsNothing);
      },
    );

    testWidgets(
      'HglArchiveBrowserDialog opens shared ZEM Legend dialog from tappable Legend button',
      (tester) async {
        final repo = InMemoryCustomEffectRepository();
        final client = HglArchiveClient(
          baseUri: Uri.parse('https://example.test/archive/GUITAR_LAB/'),
          transport: _SimpleCatalogTransport(),
          customEffectRepository: repo,
        );

        await tester.pumpWidget(
          wrap(
            HglArchiveBrowserDialog(
              archiveClient: client,
              repository: repo,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final legendBtn = find.byKey(const Key('hgl_legend_button'));
        expect(legendBtn, findsOneWidget);
        await tester.tap(legendBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('zem_legend_dialog')), findsOneWidget);
        expect(
          find.byKey(const Key('zem_legend_factory_reset_warning')),
          findsOneWidget,
        );
        expect(find.text('Stock (✔)'), findsOneWidget);

        await tester.tap(find.byKey(const Key('zem_legend_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zem_legend_dialog')), findsNothing);
      },
    );
  });

  group('Phase 2C — Visual Nits', () {
    testWidgets(
      'Line 6 Preset Library card badge uses muted violet distinct from indigo Write to Slot button',
      (tester) async {
        final line6Patch = PatchEditorController.createBlankPatch(
          DeviceFamily.line6BassPodPro,
          id: 'l6_badge_nit',
          name: 'Funk Pod',
        );
        final transport = MockMidiTransport();
        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.line6BassPodPro,
          enableHotPlugPolling: false,
          isTest: true,
        );
        final editor = PatchEditorController(
          transport: transport,
          connectionController: connection,
          initialPatch: line6Patch,
        );
        final library = PatchLibraryController(
          repository: InMemoryPatchLibraryRepository(
            initialPatches: [line6Patch],
          ),
        );
        await library.refresh();
        addTearDown(() async {
          library.dispose();
          editor.dispose();
          connection.dispose();
          await transport.dispose();
        });

        await tester.pumpWidget(
          wrap(
            SizedBox(
              width: 360,
              height: 600,
              child: PatchLibraryDrawerOrPanel(
                libraryController: library,
                editorController: editor,
                isPanel: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final badge = tester.widget<Container>(
          find.byKey(const Key('preset_device_badge_l6_badge_nit')),
        );
        final border = (badge.decoration as BoxDecoration).border as Border;
        expect(border.top.color, equals(StudioTheme.colorDeviceLine6Badge));
        expect(
          border.top.color,
          isNot(equals(StudioTheme.colorHardwareAction)),
        );
      },
    );

    testWidgets(
      'Write to Pedal button stays enabled offline and brightens further when connected',
      (tester) async {
        const port = MidiPortDescriptor(
          id: 'zoom_sim_nit',
          name: 'ZOOM MS-60B+',
          manufacturer: 'Zoom Corporation',
          isInput: true,
          isOutput: true,
        );
        final transport = MockMidiTransport(initialPorts: const [port]);
        final connection = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          isTest: true,
        );
        final editor = PatchEditorController(
          transport: transport,
          connectionController: connection,
          initialPatch: PatchEditorController.createBlankPatch(
            DeviceFamily.zoomMs60bPlus,
            name: 'Nit Test',
          ),
        );
        addTearDown(() async {
          editor.dispose();
          connection.dispose();
          await transport.dispose();
        });

        await tester.pumpWidget(
          wrap(
            SizedBox(
              width: 1100,
              child: PatchMetadataHeaderWidget(controller: editor),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btnFinder = find.byKey(
          const Key('write_to_hardware_slot_button'),
        );
        final offlineBtn = tester.widget<OutlinedButton>(btnFinder);
        expect(offlineBtn.onPressed, isNotNull);
        final offlineBorder = offlineBtn.style!.side!.resolve({})!.color;

        await connection.connect(
          port,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: false,
        );
        await tester.pumpAndSettle();

        final connectedBtn = tester.widget<OutlinedButton>(btnFinder);
        expect(connectedBtn.onPressed, isNotNull);
        final connectedBorder = connectedBtn.style!.side!.resolve({})!.color;
        expect(connectedBorder, isNot(equals(offlineBorder)));
        expect(connectedBorder, equals(StudioTheme.colorHardwareAction));
      },
    );
  });
}

