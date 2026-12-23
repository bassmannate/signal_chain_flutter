import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/import/import_file_system.dart';
import 'core/midi/composite_midi_transport.dart';
import 'core/midi/linux_alsa_midi_transport.dart';
import 'core/midi/android_midi_transport.dart';
import 'core/midi/windows_winmm_midi_transport.dart';
import 'core/midi/midi_message.dart';
import 'core/midi/midi_port_descriptor.dart';
import 'core/midi/midi_transport.dart';
import 'core/midi/mock_midi_transport.dart';
import 'core/storage/android_storage_channel.dart';
import 'core/storage/android_storage_migrator.dart';
import 'core/storage/app_preferences_repository.dart';
import 'core/storage/app_storage_paths.dart';
import 'core/storage/custom_effect_repository.dart';
import 'core/storage/file_system_custom_effect_repository.dart';
import 'core/storage/file_system_flst_backup_repository.dart';
import 'core/storage/file_system_patch_library_repository.dart';
import 'core/storage/file_system_preferences_repository.dart';
import 'core/storage/file_system_setlist_repository.dart';
import 'core/storage/flst_backup_repository.dart';
import 'core/storage/in_memory_patch_library_repository.dart';
import 'core/storage/patch_library_repository.dart';
import 'core/storage/setlist_repository.dart';
import 'core/zd2/zem_effect_database.dart';
import 'features/connection/connection_bar_widget.dart';
import 'features/connection/device_connection_controller.dart';
import 'features/editor/effect_bank_palette_widget.dart';
import 'features/editor/patch_editor_controller.dart';
import 'features/editor/signal_chain_strip_widget.dart';
import 'features/editor/slot_inspector_widget.dart';
import 'features/editor/unsaved_changes_dialog.dart';
import 'features/library/patch_library_controller.dart';
import 'features/library/patch_library_drawer_or_panel.dart';
import 'features/setlist/setlist_controller.dart';
import 'features/setlist/setlist_performance_view.dart';
import 'features/theme/horizontal_mouse_scroll_view.dart';
import 'features/theme/responsive_layout.dart';
import 'features/theme/studio_theme.dart';
import 'models/device_family.dart';
import 'models/effect_slot.dart';
import 'models/parameter_descriptor.dart';
import 'models/patch.dart';
import 'protocols/catalogs/effect_catalog.dart';
import 'protocols/line6_bass_pod_pro_protocol.dart';
import 'protocols/zoom_file_transfer_service.dart';
import 'protocols/zoom_ms_plus_protocol.dart';
import 'protocols/zoom_onboard_effect_manager.dart';

bool get _isRunningInFlutterTest =>
    const bool.fromEnvironment('FLUTTER_TEST') ||
    Platform.environment.containsKey('FLUTTER_TEST');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Directory? androidStorageRoot;
  if (!_isRunningInFlutterTest && Platform.isAndroid) {
    final storageChannel = AndroidStorageChannel();
    final resolution = await storageChannel.resolveStorageRoot();
    await AndroidStorageMigrator().migrate(
      legacyRoot: storageChannel.legacyTempRoot(),
      destinationRoot: resolution.storageRoot,
      usedFallback: resolution.usedFallback,
    );
    androidStorageRoot = resolution.storageRoot;
  }
  runApp(SignalChainApp(androidStorageRoot: androidStorageRoot));
}

/// Root widget for Signal Chain Flutter Studio.
class SignalChainApp extends StatefulWidget {
  final MidiTransport? transport;
  final PatchLibraryRepository? libraryRepository;
  final SetlistRepository? setlistRepository;
  final CustomEffectRepository? customEffectRepository;
  final FlstBackupRepository? flstBackupRepository;
  final ZoomOnboardEffectManager? onboardEffectManager;
  final DeviceConnectionController? connectionController;
  final PatchEditorController? editorController;
  final PatchLibraryController? libraryController;
  final SetlistController? setlistController;
  final Directory? androidStorageRoot;

  const SignalChainApp({
    super.key,
    this.transport,
    this.libraryRepository,
    this.setlistRepository,
    this.customEffectRepository,
    this.flstBackupRepository,
    this.onboardEffectManager,
    this.connectionController,
    this.editorController,
    this.libraryController,
    this.setlistController,
    this.androidStorageRoot,
  });

  @override
  State<SignalChainApp> createState() => _SignalChainAppState();
}

class _SignalChainAppState extends State<SignalChainApp> {
  late final MidiTransport _transport;
  late final PatchLibraryRepository _libraryRepo;
  late final SetlistRepository _setlistRepo;
  late final CustomEffectRepository _customEffectRepo;
  late final FlstBackupRepository _flstBackupRepo;
  late final DeviceConnectionController _connectionController;
  late final PatchEditorController _editorController;
  late final PatchLibraryController _libraryController;
  late final SetlistController _setlistController;

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  AppLifecycleListener? _lifecycleListener;
  bool _isHandlingExitRequest = false;
  int _activeEditorTabIndex = 0;

  @override
  void initState() {
    super.initState();
    EffectCatalogRegistry.ensureInitialized();
    if (!_isRunningInWidgetTest && EffectCatalogRegistry.zemDatabase == null) {
      ZemEffectDatabase.loadFromAsset().then((db) {
        if (EffectCatalogRegistry.zemDatabase == null) {
          EffectCatalogRegistry.setZemEffectDatabase(db);
        }
      }).catchError((_) {});
    }

    final zoomSample = _createSampleZoomPatch();
    final line6Sample = _createSampleLine6Patch();

    // 1. Initialize Transport (Composite Linux ALSA + Simulation, or provided)
    if (widget.transport != null) {
      _transport = widget.transport!;
    } else {
      final mock = _createMockTransportWithResponders(zoomSample, line6Sample);
      if (_isRunningInWidgetTest) {
        _transport = mock;
      } else {
        final childTransports = <MidiTransport>[];
        if (Platform.isAndroid) {
          childTransports.add(AndroidMidiTransport());
        } else if (Platform.isLinux) {
          childTransports.add(LinuxAlsaMidiTransport());
        } else if (Platform.isWindows) {
          try {
            childTransports.add(WinMmMidiTransport());
          } catch (_) {
            // Gracefully fall back to simulation transport in headless environments
          }
        }
        childTransports.add(mock);
        _transport = CompositeMidiTransport(transports: childTransports);
      }
    }

    // 2. Initialize Library Repository
    if (widget.libraryRepository != null) {
      _libraryRepo = widget.libraryRepository!;
    } else if (_isRunningInWidgetTest) {
      _libraryRepo = InMemoryPatchLibraryRepository(
        initialPatches: [zoomSample, line6Sample],
      );
    } else {
      _libraryRepo = _createDefaultLibraryRepository(
        zoomSample,
        line6Sample,
        androidStorageRoot: widget.androidStorageRoot,
      );
    }

    // 3. Initialize Controllers
    _connectionController = widget.connectionController ??
        DeviceConnectionController(transport: _transport);

    _editorController = widget.editorController ??
        PatchEditorController(
          transport: _transport,
          connectionController: _connectionController,
          initialPatch: zoomSample,
        );

    _connectionController.setEditorController(_editorController);

    _libraryController = widget.libraryController ??
        PatchLibraryController(
          repository: _libraryRepo,
          preferencesRepository: _isRunningInWidgetTest
              ? InMemoryPreferencesRepository()
              : _createDefaultPreferencesRepository(
                  androidStorageRoot: widget.androidStorageRoot,
                ),
          importFileSystem: _isRunningInWidgetTest
              ? InMemoryImportFileSystem()
              : const LocalImportFileSystem(),
        );

    _editorController.setLibraryController(_libraryController);

    _customEffectRepo = widget.customEffectRepository ??
        (_isRunningInWidgetTest
            ? InMemoryCustomEffectRepository()
            : _createDefaultCustomEffectRepository(
                androidStorageRoot: widget.androidStorageRoot,
              ));
    _editorController.setCustomEffectRepository(_customEffectRepo);
    _connectionController.setCustomEffectRepository(_customEffectRepo);

    _flstBackupRepo = widget.flstBackupRepository ??
        (_isRunningInWidgetTest
            ? InMemoryFlstBackupRepository()
            : _createDefaultFlstBackupRepository(
                androidStorageRoot: widget.androidStorageRoot,
              ));
    _connectionController.setFlstBackupRepository(_flstBackupRepo);

    final onboardEffectManager = widget.onboardEffectManager ??
        ZoomOnboardEffectManager(
          fileTransferService: ZoomFileTransferService(
            transport: _transport,
            modelId: ZoomMsPlusProtocol.familyIdByte,
            packetTimeout: _connectionController.effectDiscoveryPacketTimeout,
            pcModeAckTimeout: _isRunningInWidgetTest
                ? const Duration(milliseconds: 15)
                : const Duration(milliseconds: 250),
            closeAckTimeout: _isRunningInWidgetTest
                ? const Duration(milliseconds: 15)
                : const Duration(milliseconds: 200),
            pacingDelay: _connectionController.pacingDelay,
            diagnosticsLog: _connectionController.diagnosticsLog,
          ),
          backupRepository: _flstBackupRepo,
          diagnosticsLog: _connectionController.diagnosticsLog,
        );
    _connectionController.setOnboardEffectManager(onboardEffectManager);

    _setlistRepo = widget.setlistRepository ??
        (_isRunningInWidgetTest
            ? InMemorySetlistRepository()
            : _createDefaultSetlistRepository(
                androidStorageRoot: widget.androidStorageRoot,
              ));

    _setlistController = widget.setlistController ??
        SetlistController(
          repository: _setlistRepo,
          libraryController: _libraryController,
          editorController: _editorController,
          connectionController: _connectionController,
          transport: _transport,
        );

    // Initial async setup
    _connectionController.refreshPorts();
    _libraryController.refresh();
    _libraryController.loadPreferences();
    _setlistController.refresh();
    _loadPersistedCustomEffects();

    // Seed filesystem repository if empty (at runtime outside widget tests)
    if (!_isRunningInWidgetTest && widget.libraryRepository == null) {
      _seedStorageIfEmpty(zoomSample, line6Sample);
    }

    _lifecycleListener = AppLifecycleListener(
      onExitRequested: _handleExitRequested,
    );
  }

  Future<AppExitResponse> _handleExitRequested() async {
    if (!_editorController.isDirty) {
      return AppExitResponse.exit;
    }
    if (_isHandlingExitRequest) {
      return AppExitResponse.cancel;
    }
    final dialogContext =
        _navigatorKey.currentState?.overlay?.context ??
        _scaffoldKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) {
      return AppExitResponse.exit;
    }
    _isHandlingExitRequest = true;
    try {
      final confirmed = await confirmDiscardOrSaveUnsavedChanges(
        context: dialogContext,
        editorController: _editorController,
        libraryController: _libraryController,
        connectionController: _connectionController,
        actionDescription: 'quit Signal Chain',
      );
      return confirmed ? AppExitResponse.exit : AppExitResponse.cancel;
    } finally {
      _isHandlingExitRequest = false;
    }
  }

  Future<void> _toggleStageMode(BuildContext context) async {
    if (!_setlistController.isPerformanceModeActive) {
      final confirmed = await confirmDiscardOrSaveUnsavedChanges(
        context: context,
        editorController: _editorController,
        libraryController: _libraryController,
        connectionController: _connectionController,
        actionDescription: 'enter Stage Mode',
      );
      if (!confirmed || !mounted) return;
    }
    _setlistController.togglePerformanceMode();
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    if (widget.transport == null) {
      _transport.dispose();
    }
    if (widget.connectionController == null) {
      _connectionController.dispose();
    }
    if (widget.editorController == null) {
      _editorController.dispose();
    }
    if (widget.libraryController == null) {
      _libraryController.dispose();
    }
    if (widget.setlistController == null) {
      _setlistController.dispose();
    }
    super.dispose();
  }

  static bool get _isRunningInWidgetTest => _isRunningInFlutterTest;

  static MockMidiTransport _createMockTransportWithResponders(
    Patch zoomSample,
    Patch line6Sample,
  ) {
    final mock = MockMidiTransport(
      initialPorts: const [
        MidiPortDescriptor(
          id: 'sim_zoom',
          name: 'Zoom MS-60B+ (Simulated)',
          manufacturer: 'Zoom Corporation',
          isInput: true,
          isOutput: true,
        ),
        MidiPortDescriptor(
          id: 'sim_line6',
          name: 'Line 6 Bass Pod Pro (Simulated)',
          manufacturer: 'Line 6',
          isInput: true,
          isOutput: true,
        ),
      ],
    );

    // Auto-responder for Universal Identity Requests
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 5 &&
          req.data[1] == 0x7E &&
          req.data[3] == 0x06 &&
          req.data[4] == 0x01,
      (req) {
        if (mock.connectedPort?.id == 'sim_line6') {
          return MidiMessage.sysEx([
            0x7E, 0x00, 0x06, 0x02, 0x00, 0x01, 0x0C, 0x02, 0x00, 0x01, 0x00, 0x30, 0x31, 0x34, 0x30,
          ]);
        }
        // Default: Zoom MS-60B+
        return MidiMessage.sysEx([
          0x7E, 0x00, 0x06, 0x02, 0x52, 0x6E, 0x00, 0x27, 0x00, 0x31, 0x2E, 0x30, 0x30,
        ]);
      },
    );

    // Auto-responder for Zoom Current Patch Request (64 13)
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 7 &&
          req.data[1] == 0x52 &&
          req.data[4] == 0x64 &&
          req.data[5] == 0x13,
      (req) => const ZoomMsPlusProtocol().encodePatch(zoomSample),
    );

    // Auto-responder for Zoom Request Current Bank & Program (33)
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 5 &&
          req.data[1] == 0x52 &&
          req.data[3] == 0x6E &&
          req.data[4] == 0x33,
      (req) => MidiMessage.sysEx([
        0x52, 0x00, 0x6E, 0x64, 0x26, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      ]),
    );

    // Auto-responder for Zoom Memory Slot Request (46 00 00)
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 11 &&
          req.data[1] == 0x52 &&
          req.data[4] == 0x46 &&
          req.data[5] == 0x00 &&
          req.data[6] == 0x00,
      (req) {
        final bank = req.data[7] | (req.data[8] << 7);
        final prog = req.data[9] | (req.data[10] << 7);
        final slotNum = (bank * 10) + prog;
        return const ZoomMsPlusProtocol().buildSavePatchToSlotMessage(
          zoomSample.copyWith(
            name: 'Slot ${slotNum.toString().padLeft(2, '0')}',
            programNumber: slotNum,
          ),
          slotNum,
        );
      },
    );

    // Auto-responder for Line 6 Edit Buffer Dump Request (F0 00 01 0C 02 00 01 F7)
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 7 &&
          req.data[1] == 0x00 &&
          req.data[2] == 0x01 &&
          req.data[3] == 0x0C &&
          req.data[4] == 0x02 &&
          req.data[5] == 0x00 &&
          req.data[6] == 0x01,
      (req) => const Line6BassPodProProtocol().encodePatch(line6Sample),
    );

    // Auto-responder for Line 6 Program Dump Request (F0 00 01 0C 02 00 00 <prog> F7)
    mock.registerResponder(
      (req) =>
          req.isSysEx &&
          req.data.length >= 8 &&
          req.data[1] == 0x00 &&
          req.data[2] == 0x01 &&
          req.data[3] == 0x0C &&
          req.data[4] == 0x02 &&
          req.data[5] == 0x00 &&
          req.data[6] == 0x00,
      (req) {
        final prog = req.data[7] & 0x7F;
        return const Line6BassPodProProtocol().buildSavePatchToSlotMessage(
          line6Sample.copyWith(
            name: 'POD ${prog.toString().padLeft(2, '0')}',
            programNumber: prog,
          ),
          prog,
        );
      },
    );

    return mock;
  }

  static Directory _resolvePresetsDirectory({Directory? androidStorageRoot}) {
    if (Platform.isLinux) {
      final xdgData = Platform.environment['XDG_DATA_HOME'];
      if (xdgData != null && xdgData.isNotEmpty) {
        return Directory('$xdgData/signal_chain_flutter/presets');
      }
      final home = Platform.environment['HOME'] ?? '';
      return Directory('$home/.local/share/signal_chain_flutter/presets');
    } else if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ??
          Platform.environment['USERPROFILE'] ??
          '';
      return Directory('$appData/signal_chain_flutter/presets');
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      return Directory('$home/Library/Application Support/signal_chain_flutter/presets');
    } else if (Platform.isAndroid && androidStorageRoot != null) {
      return AppStoragePaths.fromRoot(androidStorageRoot).presetsDir;
    } else {
      return Directory('${Directory.systemTemp.path}/signal_chain_flutter/presets');
    }
  }

  static File _resolvePreferencesFile({Directory? androidStorageRoot}) {
    if (Platform.isLinux) {
      final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];
      if (xdgConfig != null && xdgConfig.isNotEmpty) {
        return File('$xdgConfig/signal_chain_flutter/preferences.json');
      }
      final home = Platform.environment['HOME'] ?? '';
      return File('$home/.config/signal_chain_flutter/preferences.json');
    } else if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ??
          Platform.environment['USERPROFILE'] ??
          '';
      return File('$appData\\signal_chain_flutter\\preferences.json');
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      return File('$home/Library/Application Support/signal_chain_flutter/preferences.json');
    } else if (Platform.isAndroid && androidStorageRoot != null) {
      return AppStoragePaths.fromRoot(androidStorageRoot).preferencesFile;
    } else {
      return File('${Directory.systemTemp.path}/signal_chain_flutter/preferences.json');
    }
  }

  static AppPreferencesRepository _createDefaultPreferencesRepository({
    Directory? androidStorageRoot,
  }) {
    try {
      return FileSystemPreferencesRepository(
        preferencesFile: _resolvePreferencesFile(
          androidStorageRoot: androidStorageRoot,
        ),
      );
    } catch (_) {
      return InMemoryPreferencesRepository();
    }
  }

  static CustomEffectRepository _createDefaultCustomEffectRepository({
    Directory? androidStorageRoot,
  }) {
    try {
      final customDir = Platform.isAndroid && androidStorageRoot != null
          ? AppStoragePaths.fromRoot(androidStorageRoot).customEffectsDir
          : Directory(
              '${_resolvePresetsDirectory(androidStorageRoot: androidStorageRoot).parent.path}/custom_effects',
            );
      if (!customDir.existsSync()) {
        customDir.createSync(recursive: true);
      }
      return FileSystemCustomEffectRepository.inDirectory(customDir);
    } catch (_) {
      return InMemoryCustomEffectRepository();
    }
  }

  static FlstBackupRepository _createDefaultFlstBackupRepository({
    Directory? androidStorageRoot,
  }) {
    try {
      final paths = Platform.isAndroid && androidStorageRoot != null
          ? AppStoragePaths.fromRoot(androidStorageRoot)
          : AppStoragePaths.fromRoot(
              _resolvePresetsDirectory(
                androidStorageRoot: androidStorageRoot,
              ).parent,
            );
      return FileSystemFlstBackupRepository(
        backupsDir: paths.flstBackupsDir,
        zd2BackupsDir: paths.zd2BackupsDir,
        zicBackupsDir: paths.zicBackupsDir,
      );
    } catch (_) {
      return InMemoryFlstBackupRepository();
    }
  }

  Future<void> _loadPersistedCustomEffects() async {
    try {
      final entries = await _customEffectRepo.loadAll();
      if (entries.isEmpty) return;
      for (final entry in entries) {
        EffectCatalogRegistry.registerCustomEffect(
          entry.toEffectDefinition(),
          generation: entry.generation,
          groupByte: entry.groupByte > 0 ? entry.groupByte : null,
          notify: false,
        );
      }
      // Emit a single catalog revision notification and re-hydrate active patch.
      EffectCatalogRegistry.catalogRevision.value =
          EffectCatalogRegistry.catalogRevision.value + 1;
      if (mounted) {
        _editorController.refreshEffectDefinitionsFromCatalog();
      }
    } catch (_) {
      // Ignore startup custom-effects read errors in restricted environments.
    }
  }

  static SetlistRepository _createDefaultSetlistRepository({
    Directory? androidStorageRoot,
  }) {
    try {
      final setlistsDir = Platform.isAndroid && androidStorageRoot != null
          ? AppStoragePaths.fromRoot(androidStorageRoot).setlistsDir
          : Directory(
              '${_resolvePresetsDirectory(androidStorageRoot: androidStorageRoot).parent.path}/setlists',
            );
      if (!setlistsDir.existsSync()) {
        setlistsDir.createSync(recursive: true);
      }
      return FileSystemSetlistRepository(storageDir: setlistsDir);
    } catch (_) {
      return InMemorySetlistRepository();
    }
  }

  static PatchLibraryRepository _createDefaultLibraryRepository(
    Patch zoomSample,
    Patch line6Sample, {
    Directory? androidStorageRoot,
  }) {
    try {
      final dir = _resolvePresetsDirectory(
        androidStorageRoot: androidStorageRoot,
      );
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return FileSystemPatchLibraryRepository(storageDir: dir);
    } catch (_) {
      // Graceful fallback to InMemory repository if filesystem is restricted
      return InMemoryPatchLibraryRepository(
        initialPatches: [zoomSample, line6Sample],
      );
    }
  }

  Future<void> _seedStorageIfEmpty(Patch zoomSample, Patch line6Sample) async {
    try {
      final existing = await _libraryRepo.getAllPatches();
      if (existing.isEmpty) {
        await _libraryRepo.savePatch(zoomSample);
        await _libraryRepo.savePatch(line6Sample);
        await _libraryController.refresh();
      }
    } catch (_) {
      // Ignore seeding errors in sandboxed contexts
    }
  }

  bool get _isEditableTextFocused {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    return focusContext.widget is EditableText ||
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Signal Chain Studio',
      debugShowCheckedModeBanner: false,
      theme: StudioTheme.darkTheme,
      scrollBehavior: const AppScrollBehavior(),
      home: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () {
            if (!_isEditableTextFocused) _editorController.undo();
          },
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () {
            if (!_isEditableTextFocused) _editorController.undo();
          },
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): () {
            if (!_isEditableTextFocused) _editorController.redo();
          },
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): () {
            if (!_isEditableTextFocused) _editorController.redo();
          },
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): () {
            if (!_isEditableTextFocused) _editorController.redo();
          },
          const SingleActivator(LogicalKeyboardKey.arrowRight): () {
            if (!_isEditableTextFocused &&
                _setlistController.isPerformanceModeActive) {
              _setlistController.nextEntry();
            }
          },
          const SingleActivator(LogicalKeyboardKey.pageDown): () {
            if (!_isEditableTextFocused &&
                _setlistController.isPerformanceModeActive) {
              _setlistController.nextEntry();
            }
          },
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
            if (!_isEditableTextFocused &&
                _setlistController.isPerformanceModeActive) {
              _setlistController.previousEntry();
            }
          },
          const SingleActivator(LogicalKeyboardKey.pageUp): () {
            if (!_isEditableTextFocused &&
                _setlistController.isPerformanceModeActive) {
              _setlistController.previousEntry();
            }
          },
        },
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: _editorController,
            builder: (context, child) => PopScope(
              canPop: !_editorController.isDirty,
              onPopInvokedWithResult: (didPop, _) async {
                if (didPop || _isHandlingExitRequest) return;
                final navContext =
                    _navigatorKey.currentState?.overlay?.context ??
                    _scaffoldKey.currentContext ??
                    context;
                _isHandlingExitRequest = true;
                try {
                  final confirmed = await confirmDiscardOrSaveUnsavedChanges(
                    context: navContext,
                    editorController: _editorController,
                    libraryController: _libraryController,
                    connectionController: _connectionController,
                    actionDescription: 'quit Signal Chain',
                  );
                  if (confirmed) {
                    await SystemNavigator.pop();
                  }
                } finally {
                  _isHandlingExitRequest = false;
                }
              },
              child: child!,
            ),
            child: Scaffold(
        key: _scaffoldKey,
        endDrawer: Builder(
          builder: (context) {
            final size = MediaQuery.sizeOf(context);
            final drawerWidth = ResponsiveLayoutMetrics(
              width: size.width,
              height: size.height,
            ).drawerWidth;
            return Drawer(
              width: drawerWidth,
              backgroundColor: StudioTheme.surface,
              child: SafeArea(
                child: PatchLibraryDrawerOrPanel(
                  libraryController: _libraryController,
                  editorController: _editorController,
                  setlistController: _setlistController,
                  isPanel: false,
                ),
              ),
            );
          },
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final metrics = ResponsiveLayoutMetrics.fromConstraints(constraints);
              final showLibraryPanel = metrics.showLibraryPanel;
              final pad = metrics.workspacePadding;

              final editorWorkspace = LayoutBuilder(
                builder: (context, bodyConstraints) {
                  final isShortBody = ResponsiveLayoutMetrics.isShortEditorBody(
                    bodyConstraints.maxHeight,
                  );
                  final showSideBySidePalette =
                      ResponsiveLayoutMetrics.shouldShowSideBySidePalette(
                    bodyWidth: bodyConstraints.maxWidth,
                    bodyHeight: bodyConstraints.maxHeight,
                  );

                  final stripWidget = Padding(
                    padding: EdgeInsets.all(pad),
                    child: SignalChainStripWidget(controller: _editorController),
                  );

                  if (showSideBySidePalette) {
                    final availableContentWidth =
                        (bodyConstraints.maxWidth - (pad * 3)).clamp(0.0, double.infinity);
                    final paletteWidth =
                        ResponsiveLayoutMetrics.computePalettePanelWidth(
                      availableContentWidth,
                    );
                    return Column(
                      children: [
                        stripWidget,
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: SlotInspectorWidget(
                                    controller: _editorController,
                                    showEffectPickerButton: false,
                                  ),
                                ),
                                SizedBox(width: pad),
                                SizedBox(
                                  width: paletteWidth,
                                  child: EffectBankPaletteWidget(
                                    controller: _editorController,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }

                  final tabBar = Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: _buildEditorTabBar(),
                  );

                  final activeTabContent = _activeEditorTabIndex == 0
                      ? SlotInspectorWidget(controller: _editorController)
                      : EffectBankPaletteWidget(controller: _editorController);

                  if (isShortBody) {
                    // Short landscape phones & keyboard-resized viewports scroll as one page
                    return SingleChildScrollView(
                      key: const Key('short_viewport_editor_scroll'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          stripWidget,
                          tabBar,
                          SizedBox(height: pad),
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                            child: activeTabContent,
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: [
                      stripWidget,
                      tabBar,
                      const SizedBox(height: 8),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                          child: activeTabContent,
                        ),
                      ),
                    ],
                  );
                },
              );

              return ListenableBuilder(
                listenable: _setlistController,
                builder: (context, _) {
                  final isStageMode = _setlistController.isPerformanceModeActive;
                  final showDockedLibrary = showLibraryPanel && !isStageMode;
                  final mainContent = isStageMode
                      ? SetlistPerformanceView(
                          setlistController: _setlistController,
                          editorController: _editorController,
                        )
                      : editorWorkspace;

                  return Column(
                    children: [
                      ConnectionBarWidget(
                        connectionController: _connectionController,
                        editorController: _editorController,
                        libraryController: _libraryController,
                        setlistController: _setlistController,
                        storageRootPath: widget.androidStorageRoot?.path,
                        onToggleLibrary: showLibraryPanel
                            ? null
                            : () => _scaffoldKey.currentState?.openEndDrawer(),
                        onTogglePerformanceMode: () => _toggleStageMode(context),
                      ),
                      Expanded(
                        child: showDockedLibrary
                            ? Row(
                                children: [
                                  Expanded(child: mainContent),
                                  PatchLibraryDrawerOrPanel(
                                    libraryController: _libraryController,
                                    editorController: _editorController,
                                    setlistController: _setlistController,
                                    isPanel: true,
                                    panelWidth: metrics.libraryPanelWidth,
                                  ),
                                ],
                              )
                            : mainContent,
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
        ),
      ),
      ),
    ),
    );
  }

  Widget _buildEditorTabBar() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildEditorTabButton(
              key: const Key('editor_tab_inspector'),
              icon: Icons.tune,
              label: 'INSPECTOR',
              isActive: _activeEditorTabIndex == 0,
              onTap: () => setState(() => _activeEditorTabIndex = 0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _buildEditorTabButton(
              key: const Key('editor_tab_palette'),
              icon: Icons.widgets,
              label: 'EFFECT PALETTE',
              isActive: _activeEditorTabIndex == 1,
              onTap: () => setState(() => _activeEditorTabIndex = 1),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorTabButton({
    required Key key,
    required IconData icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isActive ? StudioTheme.surfaceElevated : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: isActive
              ? Border.all(color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.6))
              : null,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isActive ? StudioTheme.colorPrimaryAction : Colors.grey,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: isActive ? Colors.white : Colors.grey,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Patch _createSampleZoomPatch() {
    return const Patch(
      id: 'zoom_sample_slap_punch',
      name: 'Slap & Punch',
      deviceFamily: DeviceFamily.zoomMs60bPlus,
      tags: ['slap', 'funk', 'modern'],
      author: 'Studio Bassist',
      slots: [
        EffectSlot(
          slotIndex: 0,
          effectId: '0x01000010',
          effectName: 'DYN Comp',
          isEnabled: true,
          parameters: [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p0',
                name: 'Sense',
                min: 0,
                max: 10,
                defaultValue: 6,
              ),
              currentValue: 7.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p1',
                name: 'Attack',
                min: 0,
                max: 10,
                defaultValue: 5,
              ),
              currentValue: 4.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p2',
                name: 'Tone',
                min: 0,
                max: 100,
                defaultValue: 50,
              ),
              currentValue: 65.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p3',
                name: 'Level',
                min: 0,
                max: 150,
                defaultValue: 100,
              ),
              currentValue: 100.0,
            ),
          ],
        ),
        EffectSlot(
          slotIndex: 1,
          effectId: '0x02000010',
          effectName: 'Bass Preamp',
          isEnabled: true,
          parameters: [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p0',
                name: 'Bass',
                min: 0,
                max: 100,
                defaultValue: 50,
              ),
              currentValue: 60.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p1',
                name: 'Mid',
                min: 0,
                max: 100,
                defaultValue: 50,
              ),
              currentValue: 55.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p2',
                name: 'Treble',
                min: 0,
                max: 100,
                defaultValue: 50,
              ),
              currentValue: 45.0,
            ),
          ],
        ),
        EffectSlot(
          slotIndex: 2,
          effectId: '0x03000010',
          effectName: 'Bass Drive',
          isEnabled: false,
          parameters: [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p0',
                name: 'Gain',
                min: 0,
                max: 100,
                defaultValue: 40,
              ),
              currentValue: 35.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'p1',
                name: 'Blend',
                min: 0,
                max: 100,
                defaultValue: 50,
              ),
              currentValue: 50.0,
            ),
          ],
        ),
      ],
      metadata: {'tempo': 120},
    );
  }

  static Patch _createSampleLine6Patch() {
    return const Patch(
      id: 'line6_sample_svt_classic',
      name: 'Classic SVT',
      deviceFamily: DeviceFamily.line6BassPodPro,
      tags: ['rock', 'vintage', 'svt'],
      author: 'Line 6 Factory',
      slots: [
        EffectSlot(
          slotIndex: 0,
          effectId: 'line6_amp_8',
          effectName: 'Rock Classic',
          isEnabled: true,
          parameters: [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'amp_model',
                name: 'Amp Model',
                min: 0,
                max: 15,
                defaultValue: 8,
              ),
              currentValue: 8.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'drive',
                name: 'Drive',
                min: 0,
                max: 126,
                defaultValue: 64,
                step: 2,
              ),
              currentValue: 72.0,
            ),
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'bass',
                name: 'Bass',
                min: 0,
                max: 126,
                defaultValue: 64,
                step: 2,
              ),
              currentValue: 68.0,
            ),
          ],
        ),
        EffectSlot(
          slotIndex: 1,
          effectId: 'line6_cab_11',
          effectName: '8x10 Ampeg SVT',
          isEnabled: true,
          parameters: [
            ParameterValue(
              descriptor: ParameterDescriptor(
                id: 'cab_model',
                name: 'Cabinet Model',
                min: 0,
                max: 15,
                defaultValue: 11,
              ),
              currentValue: 11.0,
            ),
          ],
        ),
      ],
    );
  }
}
