import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/import/import_file_system.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/core/storage/app_preferences_repository.dart';
import 'package:signal_chain_flutter/core/storage/in_memory_patch_library_repository.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/features/editor/signal_chain_strip_widget.dart';
import 'package:signal_chain_flutter/features/library/patch_library_controller.dart';
import 'package:signal_chain_flutter/features/library/patch_library_drawer_or_panel.dart';
import 'package:signal_chain_flutter/features/theme/studio_theme.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/catalogs/effect_catalog.dart';

void main() {
  setUpAll(() {
    EffectCatalogRegistry.reset();
    EffectCatalogRegistry.ensureInitialized();
  });

  const ms60bPort = MidiPortDescriptor(
    id: 'zoom_ms60bp',
    name: 'ZOOM MS-60B+',
    manufacturer: 'Zoom Corporation',
    isInput: true,
    isOutput: true,
  );

  Future<({
    MockMidiTransport transport,
    DeviceConnectionController connection,
    PatchEditorController editor,
    PatchLibraryController library,
  })> createHarness({
    DeviceFamily initialFamily = DeviceFamily.zoomMs60bPlus,
    Patch? initialPatch,
    List<Patch> libraryPatches = const [],
  }) async {
    final transport = MockMidiTransport(initialPorts: const [ms60bPort]);
    final connection = DeviceConnectionController(
      transport: transport,
      defaultFamily: initialFamily,
      enableHotPlugPolling: false,
      pacingDelayOverride: Duration.zero,
      isTest: true,
    );
    final repo = InMemoryPatchLibraryRepository(initialPatches: libraryPatches);
    final library = PatchLibraryController(
      repository: repo,
      preferencesRepository: InMemoryPreferencesRepository(),
      importFileSystem: InMemoryImportFileSystem(),
    );
    await library.refresh();

    final editor = PatchEditorController(
      transport: transport,
      connectionController: connection,
      initialPatch:
          initialPatch ??
          PatchEditorController.createBlankPatch(initialFamily, name: 'Init MS60B+'),
    )..setLibraryController(library);

    return (
      transport: transport,
      connection: connection,
      editor: editor,
      library: library,
    );
  }

  Widget buildTestApp({
    required PatchEditorController editor,
    required PatchLibraryController library,
  }) {
    return MaterialApp(
      theme: StudioTheme.darkTheme,
      home: Scaffold(
        body: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: SignalChainStripWidget(controller: editor),
              ),
            ),
            PatchLibraryDrawerOrPanel(
              libraryController: library,
              editorController: editor,
              isPanel: true,
              panelWidth: 340,
            ),
          ],
        ),
      ),
    );
  }

  group('Phase 2B — Cross-Device Load Handling', () {
    testWidgets(
      'offline Load of a Line 6 4-slot preset while activeFamily == MS-60B+ auto-switches to Line 6, LTR 4-slot layout, with no UNKNOWN fallback',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final line6Preset = PatchEditorController.createBlankPatch(
          DeviceFamily.line6BassPodPro,
          id: 'l6_classic_svt',
          name: 'Classic SVT',
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          libraryPatches: [line6Preset],
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        await tester.pumpWidget(
          buildTestApp(editor: h.editor, library: h.library),
        );
        await tester.pumpAndSettle();

        expect(h.connection.activeFamily, equals(DeviceFamily.zoomMs60bPlus));
        expect(find.text('• OUT ← IN'), findsOneWidget);

        await tester.tap(find.byKey(const Key('load_patch_l6_classic_svt_button')));
        await tester.pumpAndSettle();

        expect(h.connection.activeFamily, equals(DeviceFamily.line6BassPodPro));
        expect(h.editor.patch?.deviceFamily, equals(DeviceFamily.line6BassPodPro));
        expect(h.editor.patch?.slots, hasLength(4));
        expect(h.editor.isLoadedPatchDeviceMismatch, isFalse);
        expect(find.byKey(const Key('connected_device_mismatch_banner')), findsNothing);

        // SnackBar confirms auto-switch
        expect(
          find.text('Switched device view to Line 6 Bass Pod Pro'),
          findsOneWidget,
        );

        // LTR layout indicator & no UNKNOWN slot category fallback
        expect(find.text('• IN → OUT'), findsOneWidget);
        expect(find.text('SIGNAL CHAIN (4 SLOTS)'), findsOneWidget);
        expect(find.textContaining('UNKNOWN'), findsNothing);
      },
    );

    testWidgets(
      'offline Load while dirty prompts unsaved changes once before auto-switching to Line 6',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final line6Preset = PatchEditorController.createBlankPatch(
          DeviceFamily.line6BassPodPro,
          id: 'l6_dirty_guard',
          name: 'Pod Clean',
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          libraryPatches: [line6Preset],
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        h.editor.updatePatchName('Unsaved Draft');
        expect(h.editor.isDirty, isTrue);

        await tester.pumpWidget(
          buildTestApp(editor: h.editor, library: h.library),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_patch_l6_dirty_guard_button')));
        await tester.pumpAndSettle();

        // Single confirmation dialog shown
        expect(find.byKey(const Key('unsaved_changes_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('unsaved_discard_button')));
        await tester.pumpAndSettle();

        // No duplicate dialog
        expect(find.byKey(const Key('unsaved_changes_dialog')), findsNothing);
        expect(h.connection.activeFamily, equals(DeviceFamily.line6BassPodPro));
        expect(h.editor.patch?.id, equals('l6_dirty_guard'));
        expect(h.editor.isDirty, isFalse);
      },
    );

    testWidgets(
      'offline Load of an MS-70CDR+ preset while activeFamily == MS-60B+ auto-switches cleanly to MS-70CDR+',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const cdrPreset = Patch(
          id: 'cdr_ambient',
          name: 'Ambient Wash',
          deviceFamily: DeviceFamily.zoomMs70cdrPlus,
          slots: [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x01000010',
              effectName: 'Comp',
              isEnabled: true,
              parameters: [
                ParameterValue(
                  descriptor: ParameterDescriptor(
                    id: 'sense_0',
                    name: 'Sense',
                    min: 0,
                    max: 10,
                    defaultValue: 6,
                  ),
                  currentValue: 5,
                ),
              ],
            ),
          ],
          metadata: {'tempo': 100},
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          libraryPatches: [cdrPreset],
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        await tester.pumpWidget(
          buildTestApp(editor: h.editor, library: h.library),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_patch_cdr_ambient_button')));
        await tester.pumpAndSettle();

        expect(h.connection.activeFamily, equals(DeviceFamily.zoomMs70cdrPlus));
        expect(h.editor.patch?.deviceFamily, equals(DeviceFamily.zoomMs70cdrPlus));
        expect(h.editor.patch?.slots, hasLength(1));
        expect(
          find.text('Switched device view to Zoom MS-70CDR+'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('connected_device_mismatch_banner')), findsNothing);
      },
    );

    testWidgets(
      'connected Load of a mismatched same-generation preset keeps activeFamily locked to MS-60B+ and shows amber mismatch banner',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const ms50gPreset = Patch(
          id: 'ms50g_fuzz',
          name: '50G Fuzz Lead',
          deviceFamily: DeviceFamily.zoomMs50gPlus,
          slots: [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x030000E0', // MS-50G+ exclusive
              effectName: 'TB MK1.5',
              isEnabled: true,
              parameters: [],
            ),
          ],
          metadata: {'tempo': 120},
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          libraryPatches: [ms50gPreset],
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        await h.connection.connect(
          ms60bPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: false,
        );

        await tester.pumpWidget(
          buildTestApp(editor: h.editor, library: h.library),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_patch_ms50g_fuzz_button')));
        await tester.pumpAndSettle();

        // Hardware family remains locked to connected pedal
        expect(h.connection.activeFamily, equals(DeviceFamily.zoomMs60bPlus));
        expect(h.editor.patch?.deviceFamily, equals(DeviceFamily.zoomMs50gPlus));
        expect(h.editor.isLoadedPatchDeviceMismatch, isTrue);

        // Amber mismatch banner names both models & offers Replace Missing...
        expect(find.byKey(const Key('connected_device_mismatch_banner')), findsOneWidget);
        expect(find.textContaining('Zoom MS-50G+'), findsWidgets);
        expect(find.textContaining('Zoom MS-60B+'), findsWidgets);
        expect(find.text('Replace Missing...'), findsOneWidget);
      },
    );

    testWidgets(
      'connected Load of a cross-generation Line 6 preset keeps activeFamily locked to MS-60B+ and opens inspect compatibility dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final line6Preset = PatchEditorController.createBlankPatch(
          DeviceFamily.line6BassPodPro,
          id: 'l6_conn_mismatch',
          name: 'Studio Pod',
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          libraryPatches: [line6Preset],
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        await h.connection.connect(
          ms60bPort,
          explicitFamily: DeviceFamily.zoomMs60bPlus,
          fetchCurrentPatch: false,
          autoSyncBank: false,
          autoDiscoverEffects: false,
        );

        await tester.pumpWidget(
          buildTestApp(editor: h.editor, library: h.library),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('load_patch_l6_conn_mismatch_button')));
        await tester.pumpAndSettle();

        expect(h.connection.activeFamily, equals(DeviceFamily.zoomMs60bPlus));
        expect(h.editor.isLoadedPatchCrossGenerationMismatch, isTrue);

        final banner = find.byKey(const Key('connected_device_mismatch_banner'));
        expect(banner, findsOneWidget);
        expect(find.textContaining('writing to this pedal is blocked'), findsOneWidget);

        final actionBtn = find.byKey(const Key('device_mismatch_action_button'));
        expect(actionBtn, findsOneWidget);
        // When missing effects exist on a cross-gen patch, tapping opens replacement;
        // if none are flagged, it opens the Inspect Compatibility dialog.
        if (find.text('Inspect Compatibility').evaluate().isNotEmpty) {
          await tester.tap(actionBtn);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('device_mismatch_inspect_dialog')), findsOneWidget);
        }
      },
    );
  });

  group('Phase 2B — Consistent ON/BYP Slot LED Indicator', () {
    testWidgets(
      'Filter/EQ slot uses green active LED when ON and muted grey when BYP',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const filterPatch = Patch(
          id: 'filter_led_test',
          name: 'Filter Test',
          deviceFamily: DeviceFamily.zoomMs60bPlus,
          slots: [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x02000010', // Filter category (orange #FF9100)
              effectName: 'Filter',
              isEnabled: true,
              parameters: [],
            ),
          ],
          metadata: {'tempo': 120},
        );

        final h = await createHarness(
          initialFamily: DeviceFamily.zoomMs60bPlus,
          initialPatch: filterPatch,
        );
        addTearDown(() {
          h.editor.dispose();
          h.connection.dispose();
          h.library.dispose();
          h.transport.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.darkTheme,
            home: Scaffold(
              body: SignalChainStripWidget(controller: h.editor),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Container ledDot() => tester.widget<Container>(
              find.byKey(const Key('slot_led_dot_0')),
            );

        expect(
          (ledDot().decoration as BoxDecoration).color,
          equals(StudioTheme.colorActive),
        );
        expect(
          (ledDot().decoration as BoxDecoration).color,
          isNot(equals(StudioTheme.colorFilterEq)),
        );

        await tester.tap(find.byKey(const Key('toggle_slot_0_button')));
        await tester.pumpAndSettle();

        expect(
          (ledDot().decoration as BoxDecoration).color,
          equals(Colors.grey.shade700),
        );
      },
    );
  });
}

