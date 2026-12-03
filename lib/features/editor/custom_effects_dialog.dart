import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/archive/hgl_archive_client.dart';
import '../../core/import/import_file_system.dart';
import '../../core/import/simple_zip_reader.dart';
import '../../core/import/zic_companion_finder.dart';
import '../../core/storage/custom_effect_repository.dart';
import '../../core/storage/flst_backup_repository.dart';
import '../../core/zd2/flst_seq_parser.dart';
import '../../core/zd2/zd2_category_remapper.dart';
import '../../core/zd2/zd2_parser.dart';
import '../../models/device_family.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../../protocols/zoom_file_transfer_service.dart';
import '../../protocols/zoom_onboard_effect_manager.dart';
import '../connection/device_connection_controller.dart';
import '../theme/horizontal_mouse_scroll_view.dart';
import '../theme/studio_theme.dart';
import 'hgl_archive_browser_dialog.dart';
import 'onboard_effect_patch_usage.dart';
import 'patch_editor_controller.dart';

enum _CustomEffectsTab {
  pedalOnboard('Pedal Onboard'),
  localLibrary('Local Library'),
  backups('Backups');

  final String label;
  const _CustomEffectsTab(this.label);
}

enum _OnboardTier {
  stock('Stock', 'STOCK'),
  crossModel('Cross-Model', 'CROSS-MODEL'),
  custom('Custom', 'CUSTOM');

  final String label;
  final String badgeLabel;
  const _OnboardTier(this.label, this.badgeLabel);
}

enum _OnboardFilter {
  all('All'),
  stock('Stock'),
  crossModel('Cross-Model'),
  custom('Custom');

  final String label;
  const _OnboardFilter(this.label);
}

class _Zd2ImportOutcome {
  final String filename;
  final bool success;
  final String message;

  const _Zd2ImportOutcome({
    required this.filename,
    required this.success,
    required this.message,
  });
}

class _OnboardEffectRowData {
  final FlstEffectEntry entry;
  final String normalizedId;
  final String displayName;
  final _OnboardTier tier;
  final bool isProtected;

  const _OnboardEffectRowData({
    required this.entry,
    required this.normalizedId,
    required this.displayName,
    required this.tier,
    required this.isProtected,
  });
}

/// Dialog for managing Zoom `.ZD2` (`ZDLF`) effects across three views:
/// - **Pedal Onboard**: Live onboard inventory, flash storage gauge, install & remove.
/// - **Local Library**: Local `.ZD2` import, cached binary status, install to pedal, delete & undo.
/// - **Backups**: Immutable `FLST_SEQ.ZT2` restore and `.ZD2` re-install escape hatch.
class CustomEffectsDialog extends StatefulWidget {
  final PatchEditorController editorController;
  final CustomEffectRepository? repository;
  final HglArchiveClient? archiveClient;
  final FlstBackupRepository? backupRepository;
  final ImportFileSystem? fileSystemOverride;
  final String? initialDirectoryOverride;
  final int? initialTabIndex;

  const CustomEffectsDialog({
    super.key,
    required this.editorController,
    this.repository,
    this.archiveClient,
    this.backupRepository,
    this.fileSystemOverride,
    this.initialDirectoryOverride,
    this.initialTabIndex,
  });

  /// Opens [CustomEffectsDialog] modally.
  static Future<void> show({
    required BuildContext context,
    required PatchEditorController editorController,
    CustomEffectRepository? repository,
    HglArchiveClient? archiveClient,
    FlstBackupRepository? backupRepository,
    ImportFileSystem? fileSystemOverride,
    String? initialDirectoryOverride,
    int? initialTabIndex,
  }) {
    return showDialog<void>(
      context: context,
      builder: (context) => CustomEffectsDialog(
        editorController: editorController,
        repository: repository,
        archiveClient: archiveClient,
        backupRepository: backupRepository,
        fileSystemOverride: fileSystemOverride,
        initialDirectoryOverride: initialDirectoryOverride,
        initialTabIndex: initialTabIndex,
      ),
    );
  }

  @override
  State<CustomEffectsDialog> createState() => _CustomEffectsDialogState();
}

class _CustomEffectsDialogState extends State<CustomEffectsDialog> {
  static const Set<String> _localImportExtensions = {'.zd2', '.zic', '.zip'};
  static const Set<String> _onboardInstallExtensions = {'.zd2', '.zip'};
  static const Set<String> _zicOnlyExtensions = {'.zic', '.zip'};
  static const int _flashWarningThresholdBytes = 256 * 1024;
  static const int _flashErrorThresholdBytes =
      ZoomFlashSafetyPolicy.minFreeSpaceBytes;
  static const int _maxVisibleAffectedPatches = 5;

  late final ImportFileSystem _fileSystem;
  late _CustomEffectsTab _activeTab;

  CustomEffectRepository? get _repository =>
      widget.repository ??
      widget.archiveClient?.customEffectRepository ??
      widget.editorController.customEffectRepository;

  FlstBackupRepository? get _backupRepository =>
      widget.backupRepository ??
      widget.editorController.connectionController.flstBackupRepository;

  DeviceConnectionController get _connection =>
      widget.editorController.connectionController;

  // Embedded file picker state (shared by Local Library import, .ZIC attach, Match .ZIC Folder, and Pedal Onboard install)
  bool _showLocalFilePicker = false;
  bool _showOnboardFilePicker = false;
  bool _matchingZicFolderMode = false;
  CustomEffectEntry? _attachingZicTarget;
  bool _isBusy = false;
  bool _filterZd2Only = true;
  String _currentDir = '';
  String? _fsError;
  List<ImportQuickLocation> _quickLocations = const [];
  List<ImportFsEntry> _dirEntries = const [];
  final Set<String> _selectedFilePaths = {};

  // Local Library state
  List<CustomEffectEntry> _entries = const [];
  Map<String, CustomEffectEntry> _persistedByStorageKey = const {};
  Map<String, bool> _hasBinaryByStorageKey = const {};
  Map<String, bool> _hasZicByStorageKey = const {};
  String? _importSummaryMessage;
  List<_Zd2ImportOutcome> _importOutcomes = const [];
  CustomEffectEntry? _lastRemovedEntry;
  Uint8List? _lastRemovedBinaryBytes;
  Uint8List? _lastRemovedZicBytes;

  // Pedal Onboard state
  final TextEditingController _onboardSearchController =
      TextEditingController();
  String _onboardSearchQuery = '';
  _OnboardFilter _onboardFilter = _OnboardFilter.all;
  String? _operationSuccessBanner;

  // Backups state
  bool _isLoadingBackups = false;
  List<FlstBackupEntry> _flstBackups = const [];
  List<Zd2BackupEntry> _zd2Backups = const [];

  @override
  void initState() {
    super.initState();
    _fileSystem = widget.fileSystemOverride ??
        widget.editorController.libraryController?.importFileSystem ??
        ((const bool.fromEnvironment('FLUTTER_TEST') ||
                Platform.environment.containsKey('FLUTTER_TEST'))
            ? InMemoryImportFileSystem()
            : const LocalImportFileSystem());

    final isZoomConnected =
        _connection.isConnected && _connection.activeFamily.isZoom6E;
    if (widget.initialTabIndex != null &&
        widget.initialTabIndex! >= 0 &&
        widget.initialTabIndex! < _CustomEffectsTab.values.length) {
      _activeTab = _CustomEffectsTab.values[widget.initialTabIndex!];
    } else {
      _activeTab = isZoomConnected
          ? _CustomEffectsTab.pedalOnboard
          : _CustomEffectsTab.localLibrary;
    }

    _connection.addListener(_handleConnectionChanged);
    EffectCatalogRegistry.catalogRevision
        .addListener(_handleCatalogRevisionChanged);
    _loadEntries();
    _loadBackups();
  }

  @override
  void dispose() {
    _connection.removeListener(_handleConnectionChanged);
    EffectCatalogRegistry.catalogRevision
        .removeListener(_handleCatalogRevisionChanged);
    _onboardSearchController.dispose();
    super.dispose();
  }

  void _handleConnectionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _handleCatalogRevisionChanged() {
    if (!mounted) return;
    _syncEntriesFromRegistry();
  }

  void _selectTab(_CustomEffectsTab tab) {
    if (_activeTab == tab) return;
    setState(() {
      _activeTab = tab;
      _showLocalFilePicker = false;
      _showOnboardFilePicker = false;
      _matchingZicFolderMode = false;
      _attachingZicTarget = null;
    });
    if (tab == _CustomEffectsTab.backups) {
      _loadBackups();
    }
  }

  Future<void> _rescanPedal() async {
    if (!_connection.isConnected ||
        !_connection.activeFamily.isZoom6E ||
        _connection.isMidiTransferActive) {
      return;
    }
    setState(() {
      _isBusy = true;
      _importSummaryMessage = null;
      _importOutcomes = const [];
      _lastRemovedEntry = null;
      _operationSuccessBanner = null;
    });
    try {
      await _connection.scanInstalledEffects();
      await _loadEntries();
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _loadEntries() async {
    final repo = _repository;
    if (repo != null) {
      final persisted = await repo.loadAll();
      final persistedMap = <String, CustomEffectEntry>{};
      for (final entry in persisted) {
        persistedMap[entry.storageKey] = entry;
        EffectCatalogRegistry.registerCustomEffect(
          entry.toEffectDefinition(),
          generation: entry.generation,
          groupByte: entry.groupByte > 0 ? entry.groupByte : null,
          notify: false,
        );
      }
      _persistedByStorageKey = persistedMap;
    }
    _syncEntriesFromRegistry();
  }

  void _syncEntriesFromRegistry() {
    final registered = EffectCatalogRegistry.getRegisteredCustomEffects();
    final mapped = registered.map((r) {
      final def = r.definition;
      final normalizedId = CustomEffectEntry.normalizeEffectId(def.effectId);
      final key = '$normalizedId|${r.generation?.name ?? 'any'}';
      final persisted = _persistedByStorageKey[key];
      if (persisted != null) {
        return persisted;
      }
      return CustomEffectEntry(
        effectId: def.effectId,
        name: def.name,
        version: def.version,
        description: def.description,
        sourceFilename: def.sourceFilename,
        generationTag: r.generation?.name,
        dspLoad: def.dspLoad ?? 0,
        parameters: def.parameters,
        importedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    }).toList();
    mapped.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (!mounted) return;
    setState(() {
      _entries = mapped;
    });
    _refreshBinaryAvailability(mapped);
  }

  Future<void> _refreshBinaryAvailability(
    List<CustomEffectEntry> entries,
  ) async {
    final repo = _repository;
    if (repo == null) {
      if (!mounted) return;
      setState(() {
        _hasBinaryByStorageKey = const {};
        _hasZicByStorageKey = const {};
      });
      return;
    }
    final binAvailability = <String, bool>{};
    final zicAvailability = <String, bool>{};
    for (final entry in entries) {
      try {
        binAvailability[entry.storageKey] = await repo.hasBinary(
          entry.effectId,
          generationTag: entry.generationTag,
        );
      } catch (_) {
        binAvailability[entry.storageKey] = false;
      }
      try {
        zicAvailability[entry.storageKey] = await repo.hasZic(
          entry.effectId,
          generationTag: entry.generationTag,
        );
      } catch (_) {
        zicAvailability[entry.storageKey] = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _hasBinaryByStorageKey = binAvailability;
      _hasZicByStorageKey = zicAvailability;
    });
  }

  Future<void> _loadBackups() async {
    final repo = _backupRepository;
    if (repo == null) {
      if (!mounted) return;
      setState(() {
        _flstBackups = const [];
        _zd2Backups = const [];
        _isLoadingBackups = false;
      });
      return;
    }
    if (mounted) {
      setState(() => _isLoadingBackups = true);
    }
    try {
      final flst = await repo.listBackups();
      final zd2 = await repo.listZd2Backups();
      if (!mounted) return;
      setState(() {
        _flstBackups = flst;
        _zd2Backups = zd2;
        _isLoadingBackups = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoadingBackups = false);
    }
  }

  Set<String>? _activeAllowedExtensions() {
    if (!_filterZd2Only) return null;
    if (_attachingZicTarget != null || _matchingZicFolderMode) {
      return _zicOnlyExtensions;
    }
    if (_showOnboardFilePicker) return _onboardInstallExtensions;
    return _localImportExtensions;
  }

  bool _entryHasZic(CustomEffectEntry entry) {
    final hasZicBinary = _hasZicByStorageKey[entry.storageKey] ?? false;
    return hasZicBinary || entry.hasZic;
  }

  int get _unpairedZicEntryCount =>
      _entries.where((e) => !_entryHasZic(e)).length;

  Future<void> _toggleFilePicker({required bool forPedalInstall}) async {
    final currentlyShown = forPedalInstall
        ? _showOnboardFilePicker
        : (_showLocalFilePicker &&
            _attachingZicTarget == null &&
            !_matchingZicFolderMode);
    if (currentlyShown) {
      setState(() {
        if (forPedalInstall) {
          _showOnboardFilePicker = false;
        } else {
          _showLocalFilePicker = false;
        }
        _matchingZicFolderMode = false;
        _attachingZicTarget = null;
      });
      return;
    }
    setState(() {
      _showOnboardFilePicker = forPedalInstall;
      _showLocalFilePicker = !forPedalInstall;
      _matchingZicFolderMode = false;
      _attachingZicTarget = null;
      _isBusy = true;
      _fsError = null;
    });
    await _openFileBrowserRoot();
  }

  Future<void> _toggleMatchZicFolderPicker() async {
    if (_showLocalFilePicker && _matchingZicFolderMode) {
      setState(() {
        _showLocalFilePicker = false;
        _matchingZicFolderMode = false;
        _attachingZicTarget = null;
      });
      return;
    }
    setState(() {
      _activeTab = _CustomEffectsTab.localLibrary;
      _showOnboardFilePicker = false;
      _showLocalFilePicker = true;
      _matchingZicFolderMode = true;
      _attachingZicTarget = null;
      _isBusy = true;
      _fsError = null;
    });
    await _openFileBrowserRoot();
  }

  Future<void> _openZoomArchiveBrowser() async {
    final downloadedCount = await HglArchiveBrowserDialog.show(
      context: context,
      archiveClient: widget.archiveClient,
      repository: _repository,
      connectedDeviceFamily:
          _connection.isConnected ? _connection.activeFamily : null,
      editorController: widget.editorController,
      onEffectsDownloaded: () {
        if (mounted) {
          _loadEntries();
        }
      },
    );
    if (!mounted) return;
    if (downloadedCount > 0) {
      await _loadEntries();
    }
  }

  Future<void> _startAttachZicForEntry(CustomEffectEntry entry) async {
    setState(() {
      _activeTab = _CustomEffectsTab.localLibrary;
      _showOnboardFilePicker = false;
      _showLocalFilePicker = true;
      _matchingZicFolderMode = false;
      _attachingZicTarget = entry;
      _isBusy = true;
      _fsError = null;
    });
    await _openFileBrowserRoot();
  }

  Future<void> _openFileBrowserRoot() async {
    try {
      final quick = await _fileSystem.getQuickLocations();
      final startDir = _currentDir.isNotEmpty
          ? _currentDir
          : (widget.initialDirectoryOverride ??
              await _fileSystem.resolveDefaultImportDirectory());
      if (!mounted) return;
      _quickLocations = quick;
      await _navigateTo(startDir);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fsError = 'Unable to open directory: $e';
        _isBusy = false;
      });
    }
  }

  Future<void> _navigateTo(String dirPath) async {
    setState(() {
      _isBusy = true;
      _fsError = null;
      _currentDir = dirPath;
      _selectedFilePaths.clear();
    });
    try {
      final entries = await _fileSystem.listDirectory(
        dirPath,
        allowedExtensions: _activeAllowedExtensions(),
      );
      if (!mounted) return;
      setState(() {
        _dirEntries = entries;
        _isBusy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _dirEntries = const [];
        _fsError = 'Cannot read "$dirPath": $e';
        _isBusy = false;
      });
    }
  }

  Future<void> _navigateUp() async {
    if (_currentDir.isEmpty) return;
    final parent = await _fileSystem.parentDirectory(_currentDir);
    if (parent != null && mounted) {
      await _navigateTo(parent);
    }
  }

  void _toggleFileSelection(String path) {
    setState(() {
      if (_selectedFilePaths.contains(path)) {
        _selectedFilePaths.remove(path);
      } else {
        _selectedFilePaths.add(path);
      }
    });
  }

  void _toggleSelectAll() {
    final files = _dirEntries
        .where((e) => !e.isDirectory)
        .map((e) => e.path)
        .toList();
    if (files.isEmpty) return;
    setState(() {
      final allSelected = files.every(_selectedFilePaths.contains);
      if (allSelected) {
        _selectedFilePaths.clear();
      } else {
        _selectedFilePaths
          ..clear()
          ..addAll(files);
      }
    });
  }

  Future<void> _attachZicFromPath(
    CustomEffectEntry target,
    String path,
  ) async {
    final filename = ImportFileSystem.baseName(path);
    setState(() {
      _isBusy = true;
      _importSummaryMessage = null;
      _importOutcomes = const [];
    });

    final log = widget.editorController.diagnosticsLog;
    try {
      final rawBytes = await _fileSystem.readFileBytes(path);
      Uint8List? zicBytes;
      final lower = filename.toLowerCase();
      if (lower.endsWith('.zip') || SimpleZipReader.isZipBytes(rawBytes)) {
        final extracted = SimpleZipReader.extractFiles(rawBytes);
        for (final f in extracted) {
          if (f.baseName.toLowerCase().endsWith('.zic') && f.bytes.isNotEmpty) {
            zicBytes = f.bytes;
            break;
          }
        }
        if (zicBytes == null) {
          throw const SimpleZipException(
            'Archive does not contain a .ZIC icon file.',
          );
        }
      } else if (lower.endsWith('.zic')) {
        if (rawBytes.isEmpty) {
          throw const FormatException('.ZIC file is empty.');
        }
        zicBytes = rawBytes;
      } else {
        throw const FormatException(
          'Select a .ZIC file or a Handy Guitar Lab .ZIP containing a .ZIC.',
        );
      }

      final zd2Base = _resolveInstallFilenameForEntry(target);
      final pairedZicName = CustomEffectEntry.deriveZicFilename(zd2Base);
      final updatedEntry = target.copyWith(
        zicFilename: pairedZicName,
        zicPath: 'binaries/${target.sanitizedBinaryKey}.ZIC',
      );
      if (_repository != null) {
        await _repository!.upsert(updatedEntry, zicBytes: zicBytes);
      }
      log.info(
        'CustomEffects',
        'Attached icon "$filename" as "$pairedZicName" (${zicBytes.length} bytes) to "${target.name}" (${target.effectId})',
      );
      await _loadEntries();
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _attachingZicTarget = null;
        _showLocalFilePicker = false;
        _importOutcomes = [
          _Zd2ImportOutcome(
            filename: filename,
            success: true,
            message:
                'Attached "$pairedZicName" (${ZoomFlashStorageInfo.formatByteCount(zicBytes!.length)}) to "${target.name}".',
          ),
        ];
      });
    } catch (e) {
      log.error(
        'CustomEffects',
        'Failed to attach .ZIC "$filename" to "${target.name}": $e',
      );
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _importOutcomes = [
          _Zd2ImportOutcome(
            filename: filename,
            success: false,
            message: '$e',
          ),
        ];
      });
    }
  }

  Future<void> _matchCurrentZicFolder() async {
    if (_currentDir.isEmpty) return;
    final dirPath = _currentDir;
    setState(() {
      _isBusy = true;
      _importSummaryMessage = null;
      _importOutcomes = const [];
      _lastRemovedEntry = null;
      _lastRemovedBinaryBytes = null;
      _lastRemovedZicBytes = null;
    });

    final log = widget.editorController.diagnosticsLog;
    try {
      final repo = _repository;
      final currentEntries = repo != null ? await repo.loadAll() : _entries;
      final result = await ZicCompanionFinder.matchDirectoryToEntries(
        fileSystem: _fileSystem,
        directoryPath: dirPath,
        entries: currentEntries,
        isAlreadyPaired: _entryHasZic,
      );

      final outcomes = <_Zd2ImportOutcome>[];
      for (final pair in result.matchedPairs) {
        final updated = pair.entry.copyWith(
          zicFilename: pair.pairedZicFilename,
          zicPath: 'binaries/${pair.entry.sanitizedBinaryKey}.ZIC',
        );
        if (repo != null) {
          await repo.upsert(updated, zicBytes: pair.match.bytes);
        }
        log.info(
          'CustomEffects',
          'Folder-matched icon "${pair.match.sourceFilename}" as "${pair.pairedZicFilename}" '
              'to "${pair.entry.name}" (${pair.entry.effectId})',
        );
        outcomes.add(_Zd2ImportOutcome(
          filename: pair.pairedZicFilename,
          success: true,
          message: 'Paired to "${pair.entry.name}" (${pair.entry.effectId})',
        ));
      }

      await _loadEntries();
      if (!mounted) return;
      final summary = result.formatSummary();
      setState(() {
        _isBusy = false;
        _matchingZicFolderMode = false;
        _showLocalFilePicker = false;
        _importSummaryMessage = summary;
        _importOutcomes = outcomes;
      });
    } catch (e) {
      log.error(
        'CustomEffects',
        'Failed to scan "$dirPath" for .ZIC icons: $e',
      );
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _importSummaryMessage = null;
        _importOutcomes = [
          _Zd2ImportOutcome(
            filename: ImportFileSystem.baseName(dirPath),
            success: false,
            message: 'Failed to scan folder: $e',
          ),
        ];
      });
    }
  }

  Future<void> _importFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    setState(() {
      _isBusy = true;
      _importSummaryMessage = null;
      _importOutcomes = const [];
      _lastRemovedEntry = null;
      _lastRemovedBinaryBytes = null;
      _lastRemovedZicBytes = null;
    });

    final outcomes = <_Zd2ImportOutcome>[];
    bool anyImported = false;
    int importedZd2Count = 0;
    int autoPairedZicCount = 0;
    String? singleImportedStem;
    String? singleAutoPairedZic;
    final log = widget.editorController.diagnosticsLog;

    // 1. Collect all .ZD2 and .ZIC payloads (expanding .ZIP archives cleanly).
    final zd2Candidates =
        <({String filename, String sourcePath, Uint8List bytes})>[];
    final zicByLowerStem = <String, ({String filename, Uint8List bytes})>{};

    for (final path in paths) {
      final filename = ImportFileSystem.baseName(path);
      final lower = filename.toLowerCase();
      try {
        final bytes = await _fileSystem.readFileBytes(path);
        if (lower.endsWith('.zip') || SimpleZipReader.isZipBytes(bytes)) {
          final extracted = SimpleZipReader.extractFiles(bytes);
          int foundInZip = 0;
          for (final item in extracted) {
            final itemLower = item.baseName.toLowerCase();
            if (itemLower.endsWith('.zd2')) {
              zd2Candidates.add((
                filename: item.baseName,
                sourcePath: path,
                bytes: item.bytes,
              ));
              foundInZip++;
            } else if (itemLower.endsWith('.zic') && item.bytes.isNotEmpty) {
              final stem = CustomEffectEntry.extractStem(item.baseName)
                  .toLowerCase();
              if (stem.isNotEmpty) {
                zicByLowerStem[stem] = (
                  filename: item.baseName,
                  bytes: item.bytes,
                );
                foundInZip++;
              }
            }
          }
          if (foundInZip == 0) {
            outcomes.add(_Zd2ImportOutcome(
              filename: filename,
              success: false,
              message: 'Archive contains no .ZD2 or .ZIC files.',
            ));
          }
        } else if (lower.endsWith('.zic')) {
          if (bytes.isEmpty) {
            outcomes.add(_Zd2ImportOutcome(
              filename: filename,
              success: false,
              message: 'Icon file is empty (0 bytes).',
            ));
          } else {
            final stem = CustomEffectEntry.extractStem(filename).toLowerCase();
            if (stem.isNotEmpty) {
              zicByLowerStem[stem] = (filename: filename, bytes: bytes);
            }
          }
        } else {
          zd2Candidates.add((
            filename: filename,
            sourcePath: path,
            bytes: bytes,
          ));
        }
      } on SimpleZipException catch (e) {
        log.error('CustomEffects', 'Failed to read archive "$filename": ${e.message}');
        outcomes.add(_Zd2ImportOutcome(
          filename: filename,
          success: false,
          message: e.message,
        ));
      } catch (e) {
        log.error('CustomEffects', 'Failed to import "$filename": $e');
        outcomes.add(_Zd2ImportOutcome(
          filename: filename,
          success: false,
          message: 'Failed to read file: $e',
        ));
      }
    }

    // 2. Import .ZD2 files, pairing any matching .ZIC by case-insensitive stem
    //    (explicitly selected/bundled first, then automatic sibling/adjacent lookup)
    //    while preserving the .ZD2's exact base stem for the pedal filename.
    final consumedZicStems = <String>{};
    for (final candidate in zd2Candidates) {
      final filename = candidate.filename;
      final bytes = candidate.bytes;
      try {
        final parsed = Zd2Parser.parse(bytes, sourceFilename: filename);
        if (!parsed.checksumValid && parsed.checksumWarning != null) {
          log.warn(
            'CustomEffects',
            'Checksum warning for "$filename" (${parsed.effectId}): ${parsed.checksumWarning}',
          );
        }

        final exactStem = CustomEffectEntry.extractStem(filename);
        final lowerStem = exactStem.toLowerCase();
        final matchedZic = zicByLowerStem[lowerStem];
        ZicCompanionMatch? autoMatchedZic;
        if (matchedZic == null) {
          autoMatchedZic = await ZicCompanionFinder.findCompanionForZd2(
            fileSystem: _fileSystem,
            zd2SourcePath: candidate.sourcePath,
            zd2Filename: filename,
          );
        }

        var entry = CustomEffectEntry.fromParsedZd2(parsed);

        Uint8List? zicBytesToSave;
        bool wasAutoPaired = false;
        if (matchedZic != null) {
          consumedZicStems.add(lowerStem);
          final pairedZicFilename = CustomEffectEntry.deriveZicFilename(filename);
          entry = entry.copyWith(
            zicFilename: pairedZicFilename,
            zicPath: 'binaries/${entry.sanitizedBinaryKey}.ZIC',
          );
          zicBytesToSave = matchedZic.bytes;
        } else if (autoMatchedZic != null) {
          final pairedZicFilename = CustomEffectEntry.deriveZicFilename(filename);
          entry = entry.copyWith(
            zicFilename: pairedZicFilename,
            zicPath: 'binaries/${entry.sanitizedBinaryKey}.ZIC',
          );
          zicBytesToSave = autoMatchedZic.bytes;
          wasAutoPaired = true;
          autoPairedZicCount++;
        } else {
          final existing = _persistedByStorageKey[entry.storageKey];
          if (existing != null && existing.hasZic) {
            entry = entry.copyWith(
              zicFilename: existing.zicFilename,
              zicPath: existing.zicPath,
            );
          }
        }

        if (_repository != null) {
          await _repository!.upsert(
            entry,
            rawBytes: bytes,
            zicBytes: zicBytesToSave,
          );
        }
        EffectCatalogRegistry.registerCustomEffect(
          entry.toEffectDefinition(),
          generation: entry.generation,
          groupByte: entry.groupByte > 0 ? entry.groupByte : null,
        );
        anyImported = true;
        importedZd2Count++;
        singleImportedStem = exactStem;
        singleAutoPairedZic = wasAutoPaired ? entry.zicFilename : null;

        final zicNote = wasAutoPaired
            ? ' (auto-paired ${entry.zicFilename})'
            : (zicBytesToSave != null ? ' + ${entry.zicFilename}' : '');
        log.info(
          'CustomEffects',
          'Imported "$filename"$zicNote -> "${entry.name}" (${entry.effectId}, ${entry.parameters.length} params)',
        );
        outcomes.add(_Zd2ImportOutcome(
          filename: filename,
          success: true,
          message: wasAutoPaired
              ? 'Imported $exactStem (auto-paired ${entry.zicFilename})'
              : 'Imported "${entry.name}" (${entry.effectId}, ${entry.parameters.length} params)$zicNote',
        ));
      } on Zd2ParseException catch (e) {
        log.error(
          'CustomEffects',
          'Failed to parse "$filename": ${e.message}',
        );
        outcomes.add(_Zd2ImportOutcome(
          filename: filename,
          success: false,
          message: e.message,
        ));
      } catch (e) {
        log.error(
          'CustomEffects',
          'Failed to import "$filename": $e',
        );
        outcomes.add(_Zd2ImportOutcome(
          filename: filename,
          success: false,
          message: 'Failed to import file: $e',
        ));
      }
    }

    // 3. Pair any remaining standalone .ZIC files to existing custom .ZD2 entries
    //    by case-insensitive stem.
    final existingEntries = _repository != null
        ? await _repository!.loadAll()
        : _entries;
    for (final zicEntry in zicByLowerStem.entries) {
      if (consumedZicStems.contains(zicEntry.key)) continue;
      final zicName = zicEntry.value.filename;
      final zicBytes = zicEntry.value.bytes;

      CustomEffectEntry? match;
      for (final existing in existingEntries) {
        final src = existing.sourceFilename;
        if (src == null || src.trim().isEmpty) continue;
        if (CustomEffectEntry.extractStem(src).toLowerCase() == zicEntry.key) {
          match = existing;
          break;
        }
      }

      if (match != null) {
        final zd2Base = _resolveInstallFilenameForEntry(match);
        final pairedZicName = CustomEffectEntry.deriveZicFilename(
          match.sourceFilename ?? zd2Base,
        );
        final updated = match.copyWith(
          zicFilename: pairedZicName,
          zicPath: 'binaries/${match.sanitizedBinaryKey}.ZIC',
        );
        if (_repository != null) {
          await _repository!.upsert(updated, zicBytes: zicBytes);
        }
        anyImported = true;
        log.info(
          'CustomEffects',
          'Paired standalone icon "$zicName" as "$pairedZicName" to "${match.name}" (${match.effectId})',
        );
        outcomes.add(_Zd2ImportOutcome(
          filename: zicName,
          success: true,
          message: 'Attached "$pairedZicName" to "${match.name}" (${match.effectId})',
        ));
      } else {
        outcomes.add(_Zd2ImportOutcome(
          filename: zicName,
          success: false,
          message:
              'No matching custom .ZD2 found for stem "${CustomEffectEntry.extractStem(zicName)}". '
              'Import the matching .ZD2 together or use the Attach .ZIC button on an effect.',
        ));
      }
    }

    if (anyImported) {
      widget.editorController.refreshEffectDefinitionsFromCatalog();
    }

    String? summaryMessage;
    if (importedZd2Count == 1 && singleImportedStem != null) {
      if (singleAutoPairedZic != null) {
        summaryMessage =
            'Imported $singleImportedStem (auto-paired $singleAutoPairedZic)';
      }
    } else if (importedZd2Count > 1) {
      if (autoPairedZicCount > 0) {
        final iconWord = autoPairedZicCount == 1 ? 'icon' : 'icons';
        summaryMessage =
            'Imported $importedZd2Count effects ($autoPairedZicCount $iconWord auto-paired)';
      } else {
        summaryMessage = 'Imported $importedZd2Count effects';
      }
    }

    await _loadEntries();
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _selectedFilePaths.clear();
      _importSummaryMessage = summaryMessage;
      _importOutcomes = outcomes;
    });
  }

  Future<void> _deleteEntry(CustomEffectEntry entry) async {
    Uint8List? priorBinary;
    Uint8List? priorZic;
    if (_repository != null) {
      priorBinary = await _repository!.loadBinary(
        entry.effectId,
        generationTag: entry.generationTag,
      );
      priorZic = await _repository!.loadZic(
        entry.effectId,
        generationTag: entry.generationTag,
      );
      await _repository!.deleteById(
        entry.effectId,
        generationTag: entry.generationTag,
      );
    }
    EffectCatalogRegistry.unregisterCustomEffect(
      entry.effectId,
      generation: entry.generation,
    );
    widget.editorController.refreshEffectDefinitionsFromCatalog();

    await _loadEntries();
    if (!mounted) return;
    setState(() {
      _lastRemovedEntry = entry;
      _lastRemovedBinaryBytes = priorBinary;
      _lastRemovedZicBytes = priorZic;
      _importSummaryMessage = null;
      _importOutcomes = const [];
    });
  }

  Future<void> _undoLastDelete() async {
    final removed = _lastRemovedEntry;
    final removedBytes = _lastRemovedBinaryBytes;
    final removedZicBytes = _lastRemovedZicBytes;
    if (removed == null) return;

    if (_repository != null) {
      await _repository!.upsert(
        removed,
        rawBytes: removedBytes,
        zicBytes: removedZicBytes,
      );
    }
    EffectCatalogRegistry.registerCustomEffect(
      removed.toEffectDefinition(),
      generation: removed.generation,
      groupByte: removed.groupByte > 0 ? removed.groupByte : null,
    );
    widget.editorController.refreshEffectDefinitionsFromCatalog();

    await _loadEntries();
    if (!mounted) return;
    setState(() {
      _lastRemovedEntry = null;
      _lastRemovedBinaryBytes = null;
      _lastRemovedZicBytes = null;
    });
  }

  Future<void> _promptInstallFromFilePath(String path) async {
    final filename = ImportFileSystem.baseName(path);
    try {
      final bytes = await _fileSystem.readFileBytes(path);
      String zd2Filename = filename;
      Uint8List zd2Bytes = bytes;
      Uint8List? zicBytes;

      final lower = filename.toLowerCase();
      if (lower.endsWith('.zip') || SimpleZipReader.isZipBytes(bytes)) {
        final extracted = SimpleZipReader.extractFiles(bytes);
        ZipExtractedFile? foundZd2;
        for (final item in extracted) {
          if (item.baseName.toLowerCase().endsWith('.zd2')) {
            foundZd2 = item;
            break;
          }
        }
        if (foundZd2 == null) {
          throw const SimpleZipException(
            'Archive does not contain a .ZD2 effect file.',
          );
        }
        zd2Filename = foundZd2.baseName;
        zd2Bytes = foundZd2.bytes;
        final targetStem =
            CustomEffectEntry.extractStem(zd2Filename).toLowerCase();
        for (final item in extracted) {
          if (item.baseName.toLowerCase().endsWith('.zic') &&
              CustomEffectEntry.extractStem(item.baseName).toLowerCase() ==
                  targetStem &&
              item.bytes.isNotEmpty) {
            zicBytes = item.bytes;
            break;
          }
        }
      }

      if (zicBytes == null) {
        final companion = await ZicCompanionFinder.findCompanionForZd2(
          fileSystem: _fileSystem,
          zd2SourcePath: path,
          zd2Filename: zd2Filename,
        );
        if (companion != null) {
          zicBytes = companion.bytes;
        }
      }

      if (!mounted) return;
      await _promptInstallBytes(
        rawFilename: zd2Filename,
        zd2Bytes: zd2Bytes,
        zicBytes: zicBytes,
      );
    } catch (e) {
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'Cannot Read .ZD2 File',
        message: 'Failed to read "$filename": $e',
      );
    }
  }

  Future<void> _promptInstallFromLocalEntry(CustomEffectEntry entry) async {
    final repo = _repository;
    if (repo == null) return;
    final bytes = await repo.loadBinary(
      entry.effectId,
      generationTag: entry.generationTag,
    );
    final zicBytes = await repo.loadZic(
      entry.effectId,
      generationTag: entry.generationTag,
    );
    if (!mounted) return;
    if (bytes == null) {
      await _showOperationErrorDialog(
        title: 'Binary Not Cached',
        message:
            'Raw .ZD2 binary for "${entry.name}" (${entry.effectId}) is not cached locally. '
            'Re-import the .ZD2 file to install it onto the pedal.',
      );
      return;
    }
    final filename = _resolveInstallFilenameForEntry(entry);
    await _promptInstallBytes(
      rawFilename: filename,
      zd2Bytes: bytes,
      zicBytes: zicBytes,
    );
  }

  Future<void> _promptReinstallFromBackup(Zd2BackupEntry backup) async {
    final repo = _backupRepository;
    if (repo == null) return;
    final bytes = await repo.readZd2Backup(backup.filename);
    Uint8List? zicBytes;
    try {
      final expectedZic =
          CustomEffectEntry.deriveZicFilename(backup.originalFilename);
      if (expectedZic.isNotEmpty) {
        final zicBackups = await repo.listZicBackups(
          originalFilename: expectedZic,
        );
        if (zicBackups.isNotEmpty) {
          zicBytes = await repo.readZicBackup(zicBackups.first.filename);
        }
      }
    } catch (_) {}
    if (!mounted) return;
    if (bytes == null) {
      await _showOperationErrorDialog(
        title: 'Backup Unavailable',
        message: 'Could not read backed-up .ZD2 file "${backup.filename}".',
      );
      return;
    }
    await _promptInstallBytes(
      rawFilename: backup.originalFilename,
      zd2Bytes: bytes,
      zicBytes: zicBytes,
    );
  }

  String _resolveInstallFilenameForEntry(CustomEffectEntry entry) {
    final src = entry.sourceFilename?.trim();
    if (src != null && src.isNotEmpty) {
      return ImportFileSystem.baseName(src).toUpperCase();
    }
    final cleaned = entry.name
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9_]'), '');
    final stem = cleaned.isEmpty
        ? 'FX_${entry.effectId.substring(math.max(0, entry.effectId.length - 5))}'
        : cleaned.substring(0, math.min(8, cleaned.length));
    return '$stem.ZD2';
  }

  Future<void> _promptInstallBytes({
    required String rawFilename,
    required Uint8List zd2Bytes,
    Uint8List? zicBytes,
  }) async {
    final normalizedFilename =
        ImportFileSystem.baseName(rawFilename).trim().toUpperCase();
    final Uint8List? effectiveZicBytes =
        (zicBytes != null && zicBytes.isNotEmpty) ? zicBytes : null;
    final String? normalizedZicFilename = effectiveZicBytes != null
        ? Zd2Parser.deriveCompanionZicFilename(normalizedFilename)
        : null;

    final ParsedZd2Effect parsed;
    try {
      parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: normalizedFilename);
    } on Zd2ParseException catch (e) {
      await _showOperationErrorDialog(
        title: 'Invalid .ZD2 File',
        message: 'Failed to parse "$normalizedFilename": ${e.message}',
      );
      return;
    }

    final family = _connection.activeFamily;
    final targetGen = family.generation;
    final isFilenameValid = Zd2Parser.isValidPedalFilename(normalizedFilename);
    final isProtected =
        ZoomOnboardEffectManager.isProtectedFilename(normalizedFilename);
    final isGenCompatible =
        (targetGen == DeviceGeneration.zoomMsPlus ||
            targetGen == DeviceGeneration.zoomFour) &&
        parsed.generation == targetGen;

    // Check against currently known installed entries for overwrite/collision
    final targetId = parsed.intEffectId & 0xFFFFFFFF;
    FlstEffectEntry? entryById;
    FlstEffectEntry? entryByFilename;
    for (final entry in _connection.installedFlstEntries) {
      if ((entry.intEffectId & 0xFFFFFFFF) == targetId) {
        entryById ??= entry;
      }
      if (entry.filename.trim().toUpperCase() == normalizedFilename) {
        entryByFilename ??= entry;
      }
    }

    bool isExactOverwrite = false;
    String? collisionMessage;
    if (entryById != null && entryByFilename != null) {
      if (entryById.filename.trim().toUpperCase() == normalizedFilename &&
          (entryByFilename.intEffectId & 0xFFFFFFFF) == targetId) {
        isExactOverwrite = true;
      } else {
        collisionMessage =
            'Cannot install "$normalizedFilename": effect ID ${parsed.effectId} is already assigned to '
            '"${entryById.filename}", while filename "$normalizedFilename" belongs to ${entryByFilename.effectId}. '
            'Remove the conflicting effect first or rename the incoming file.';
      }
    } else if (entryById != null) {
      collisionMessage =
          'Cannot install "$normalizedFilename": effect ID ${parsed.effectId} is already installed '
          'as "${entryById.filename}". Remove "${entryById.filename}" first to replace it.';
    } else if (entryByFilename != null) {
      collisionMessage =
          'Cannot install "$normalizedFilename": this filename is already used by effect '
          '${entryByFilename.effectId}. Rename the incoming file or remove the existing effect first.';
    }

    final int totalIncomingBytes =
        zd2Bytes.length + (effectiveZicBytes?.length ?? 0);
    final flashInfo = _connection.flashStorageInfo;
    final int? projectedFree =
        flashInfo != null ? flashInfo.freeBytes - totalIncomingBytes : null;
    final bool breachesFloor = projectedFree != null &&
        !isExactOverwrite &&
        projectedFree < ZoomFlashSafetyPolicy.minFreeSpaceBytes;

    final bool hasBlockingIssue = !isFilenameValid ||
        isProtected ||
        !isGenCompatible ||
        collisionMessage != null ||
        breachesFloor;

    final remapPlan = Zd2CategoryRemapper.planRemap(parsed, family);
    bool remapCategoryToDevice = remapPlan.canRemap;
    bool overwriteConfirmed = !isExactOverwrite;

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final canConfirm = !hasBlockingIssue && overwriteConfirmed;
            final bool willRemapCategory =
                remapPlan.canRemap && remapCategoryToDevice;
            final String categoryPreviewValue;
            final Color? categoryPreviewColor;
            if (willRemapCategory) {
              final targetCat = remapPlan.targetCategory!;
              categoryPreviewValue =
                  '${targetCat.hardwareName} (${targetCat.formattedGroupByte}, '
                  'remapped from ${ZoomDeviceCategory.formatGroupByte(remapPlan.originalGroupByte)})';
              categoryPreviewColor = StudioTheme.colorConnected;
            } else if (remapPlan.canRemap) {
              final origLabel = parsed.groupName.isNotEmpty
                  ? parsed.groupName
                  : FlstSeqParser.groupNameForByte(parsed.groupByte);
              categoryPreviewValue =
                  '$origLabel (${ZoomDeviceCategory.formatGroupByte(parsed.groupByte)}, original)';
              categoryPreviewColor = null;
            } else if (remapPlan.targetCategory != null) {
              categoryPreviewValue =
                  '${remapPlan.targetCategory!.hardwareName} '
                  '(${ZoomDeviceCategory.formatGroupByte(parsed.groupByte)})';
              categoryPreviewColor = null;
            } else if (parsed.groupName.isNotEmpty) {
              categoryPreviewValue =
                  '${parsed.groupName} (${ZoomDeviceCategory.formatGroupByte(parsed.groupByte)})';
              categoryPreviewColor = null;
            } else {
              categoryPreviewValue =
                  ZoomDeviceCategory.formatGroupByte(parsed.groupByte);
              categoryPreviewColor = null;
            }

            return AlertDialog(
              key: const Key('install_confirm_dialog'),
              backgroundColor: StudioTheme.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: StudioTheme.surfaceBorder),
              ),
              title: Row(
                children: [
                  const Icon(
                    Icons.system_update_alt,
                    size: 20,
                    color: StudioTheme.colorCustom,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Install Effect to Pedal',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PreviewRow(label: 'Effect Name', value: parsed.name),
                      _PreviewRow(
                        label: 'Filename',
                        value: normalizedFilename,
                        monospace: true,
                        valueColor: (!isFilenameValid || isProtected)
                            ? StudioTheme.colorDisconnected
                            : null,
                      ),
                      _PreviewRow(
                        label: 'Companion Icon',
                        value: normalizedZicFilename != null
                            ? '$normalizedZicFilename (${ZoomFlashStorageInfo.formatByteCount(effectiveZicBytes!.length)})'
                            : 'None',
                        monospace: normalizedZicFilename != null,
                        valueColor: normalizedZicFilename != null
                            ? StudioTheme.colorConnected
                            : Colors.white54,
                      ),
                      _PreviewRow(
                        label: 'Category',
                        value: categoryPreviewValue,
                        valueColor: categoryPreviewColor,
                      ),
                      _PreviewRow(
                        label: 'Effect ID',
                        value: willRemapCategory
                            ? '${parsed.effectId} (unchanged)'
                            : parsed.effectId,
                        monospace: true,
                      ),
                      _PreviewRow(
                        label: 'Version',
                        value: parsed.version?.isNotEmpty == true
                            ? 'v${parsed.version}'
                            : '—',
                      ),
                      _PreviewRow(
                        label: 'Generation',
                        value:
                            '${_generationBadgeLabel(parsed.generation)} '
                            '(Pedal: ${_generationBadgeLabel(targetGen)})',
                        valueColor: isGenCompatible
                            ? StudioTheme.colorConnected
                            : StudioTheme.colorDirty,
                      ),
                      _PreviewRow(
                        label: 'Total Size',
                        value: normalizedZicFilename != null
                            ? '${ZoomFlashStorageInfo.formatByteCount(totalIncomingBytes)} '
                                '(.ZD2 ${ZoomFlashStorageInfo.formatByteCount(zd2Bytes.length)} + '
                                '.ZIC ${ZoomFlashStorageInfo.formatByteCount(effectiveZicBytes!.length)})'
                            : ZoomFlashStorageInfo.formatByteCount(
                                zd2Bytes.length,
                              ),
                      ),
                      if (flashInfo != null) ...[
                        _PreviewRow(
                          label: 'Free Flash',
                          value:
                              '${ZoomFlashStorageInfo.formatByteCount(flashInfo.freeBytes)} '
                              '→ ~${ZoomFlashStorageInfo.formatByteCount(math.max(0, projectedFree!))} projected',
                          valueColor: breachesFloor
                              ? StudioTheme.colorDisconnected
                              : (projectedFree < _flashWarningThresholdBytes
                                  ? StudioTheme.colorDirty
                                  : StudioTheme.colorConnected),
                        ),
                      ] else
                        const _PreviewRow(
                          label: 'Free Flash',
                          value: 'Will be verified before writing (100 KiB floor)',
                          valueColor: Colors.white70,
                        ),
                      if (!isFilenameValid) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.info_outline,
                          text:
                              '"$normalizedFilename" is not a valid Zoom 8.3 filename. '
                              'Rename the file to 1–8 uppercase letters, numbers, or underscores ending in .ZD2 (for example, MY_FX.ZD2).',
                        ),
                      ],
                      if (isProtected) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.lock_outline,
                          text:
                              '"$normalizedFilename" is a protected Zoom system file and cannot be overwritten. '
                              'Select a different effect file instead.',
                        ),
                      ],
                      if (!isGenCompatible) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.info_outline,
                          text:
                              'This .ZD2 targets ${_generationBadgeLabel(parsed.generation)}, while the connected pedal is '
                              '${family.displayName} (${_generationBadgeLabel(targetGen)}). '
                              'Choose a ${_generationBadgeLabel(targetGen)} .ZD2 file to install on this pedal.',
                        ),
                      ],
                      if (collisionMessage != null) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.info_outline,
                          text: collisionMessage,
                        ),
                      ],
                      if (breachesFloor) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.storage,
                          text:
                              'Not enough free flash space: installing here would leave less than the 100 KiB safety reserve. '
                              'Remove an unused effect on the pedal first to free space.',
                        ),
                      ],
                      if (remapPlan.canRemap && !hasBlockingIssue) ...[
                        const SizedBox(height: 8),
                        Material(
                          color: StudioTheme.colorConnected
                              .withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: StudioTheme.colorConnected
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            child: SwitchListTile(
                              key: const Key('install_remap_category_toggle'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: StudioTheme.colorConnected,
                              value: remapCategoryToDevice,
                              onChanged: (v) => setDialogState(
                                () => remapCategoryToDevice = v,
                              ),
                              title: Text(
                                'Place in native category on pedal (${remapPlan.targetCategory!.hardwareName})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              subtitle: Text(
                                'Remaps only the uploaded .ZD2 group byte '
                                '(${ZoomDeviceCategory.formatGroupByte(remapPlan.originalGroupByte)} → '
                                '${remapPlan.targetCategory!.formattedGroupByte}) & CRC32 in memory. '
                                'Effect ID and local library file stay untouched.',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white70,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (isExactOverwrite && !hasBlockingIssue) ...[
                        const SizedBox(height: 8),
                        _buildDialogAlertBox(
                          color: StudioTheme.colorDirty,
                          icon: Icons.warning_amber_rounded,
                          text:
                              '"$normalizedFilename" (${parsed.effectId}) is already installed '
                              'on this pedal. Confirm below to overwrite it.',
                        ),
                        CheckboxListTile(
                          key: const Key('install_confirm_overwrite_checkbox'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: StudioTheme.colorDirty,
                          value: overwriteConfirmed,
                          onChanged: (v) => setDialogState(
                            () => overwriteConfirmed = v ?? false,
                          ),
                          title: const Text(
                            'Overwrite existing effect on pedal',
                            style: TextStyle(fontSize: 12, color: Colors.white),
                          ),
                        ),
                      ],
                      if (normalizedZicFilename == null &&
                          !hasBlockingIssue) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const Key('install_no_zic_note'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: StudioTheme.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: StudioTheme.surfaceBorder,
                            ),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 14,
                                color: Colors.white60,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'No companion .ZIC icon attached. Install can proceed, '
                                  'and the pedal LCD will display an unlabeled tile until a matching .ZIC is added.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      _buildDialogAlertBox(
                        color: StudioTheme.colorCustom,
                        icon: Icons.shield_outlined,
                        text:
                            'Safety: FLST_SEQ.ZT2 (and any overwritten .ZD2) and companion .ZIC will be '
                            'backed up locally before writing, with read-back verification '
                            'and automatic rollback on write failure.',
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  key: const Key('cancel_install_to_pedal_button'),
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  key: const Key('confirm_install_to_pedal_button'),
                  icon: const Icon(Icons.upload, size: 15),
                  label: Text(isExactOverwrite ? 'Overwrite on Pedal' : 'Install to Pedal'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isExactOverwrite
                        ? StudioTheme.colorDirty
                        : StudioTheme.colorCustom,
                    foregroundColor: Colors.black,
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: canConfirm
                      ? () => Navigator.of(dialogContext).pop(true)
                      : null,
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isBusy = true;
      _operationSuccessBanner = null;
      _showOnboardFilePicker = false;
    });
    try {
      final result = await _connection.installEffectOnPedal(
        filename: normalizedFilename,
        zd2Bytes: zd2Bytes,
        zicBytes: effectiveZicBytes,
        allowOverwrite: isExactOverwrite,
        remapCategoryToDevice: remapPlan.canRemap && remapCategoryToDevice,
      );
      await _loadEntries();
      await _loadBackups();
      if (!mounted) return;
      final iconSuffix = result.zicFilename != null
          ? ' + ${result.zicFilename}'
          : '';
      final remapSuffix = result.wasCategoryRemapped &&
              result.targetCategoryName != null &&
              result.targetGroupByte != null
          ? ' Placed in ${result.targetCategoryName} '
              '(${ZoomDeviceCategory.formatGroupByte(result.targetGroupByte!)}).'
          : '';
      setState(() {
        _operationSuccessBanner =
            '${result.wasOverwrite ? 'Overwrote' : 'Installed'} '
            '"${result.parsedEffect.name}" (${result.filename}$iconSuffix) on pedal.$remapSuffix '
            'FLST_SEQ.ZT2 backed up locally.';
      });
    } on ZoomEffectSafetyException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: e.isPreWriteRejection ? 'Install Blocked' : 'Install Failed',
        message: e.message,
        safetyException: e,
      );
    } on ZoomFileTransferException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'MIDI Transfer Failed',
        message: e.message,
      );
    } catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'Install Failed',
        message: '$e',
      );
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _promptRemoveOnboardEffect(_OnboardEffectRowData row) async {
    if (row.isProtected) return;

    final affectedPatches = _connection.findLoadedPatchesUsingEffect(
      row.normalizedId,
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('remove_confirm_dialog'),
          backgroundColor: StudioTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: StudioTheme.surfaceBorder),
          ),
          title: const Row(
            children: [
              Icon(
                Icons.delete_forever_outlined,
                size: 20,
                color: StudioTheme.colorDisconnected,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Remove Effect from Pedal',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PreviewRow(label: 'Effect Name', value: row.displayName),
                  _PreviewRow(
                    label: 'Filename',
                    value: row.entry.filename,
                    monospace: true,
                  ),
                  _PreviewRow(
                    label: 'Effect ID',
                    value: row.normalizedId,
                    monospace: true,
                  ),
                  _PreviewRow(
                    label: 'Tier',
                    value: row.tier.label,
                    valueColor: _tierColor(row.tier),
                  ),
                  if (row.tier == _OnboardTier.stock) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const Key('remove_stock_warning'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: StudioTheme.colorDisconnected
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: StudioTheme.colorDisconnected
                              .withValues(alpha: 0.8),
                        ),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: StudioTheme.colorDisconnected,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Warning: Factory resets on Zoom MS+ pedals do NOT '
                              'restore deleted stock .ZD2 files! Keep the local '
                              'backup if you ever want to re-install this effect.',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (affectedPatches.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _buildPatchUsageWarningBox(affectedPatches),
                  ],
                  const SizedBox(height: 10),
                  _buildDialogAlertBox(
                    color: StudioTheme.colorCustom,
                    icon: Icons.shield_outlined,
                    text:
                        'FLST_SEQ.ZT2, ${row.entry.filename}, and any matching .ZIC icon '
                        'on the pedal will be backed up locally in Backups before deletion.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('cancel_remove_from_pedal_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              key: const Key('confirm_remove_from_pedal_button'),
              icon: const Icon(Icons.delete_outline, size: 15),
              label: const Text('Remove from Pedal'),
              style: ElevatedButton.styleFrom(
                backgroundColor: StudioTheme.colorDisconnected,
                foregroundColor: Colors.white,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isBusy = true;
      _operationSuccessBanner = null;
    });
    try {
      final result = await _connection.removeEffectFromPedal(
        intEffectId: row.entry.intEffectId,
      );
      await _loadBackups();
      if (!mounted) return;
      setState(() {
        final zicNote = result.removedZicFilename != null
            ? ' and ${result.removedZicFilename}'
            : '';
        _operationSuccessBanner =
            'Removed "${row.displayName}" (${result.removedEntry.filename}$zicNote) '
            'from pedal. Local backups saved.';
      });
    } on ZoomEffectSafetyException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: e.isPreWriteRejection ? 'Remove Blocked' : 'Remove Failed',
        message: e.message,
        safetyException: e,
      );
    } on ZoomFileTransferException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'MIDI Transfer Failed',
        message: e.message,
      );
    } catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'Remove Failed',
        message: '$e',
      );
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _promptRestoreFlstBackup(FlstBackupEntry backup) async {
    final repo = _backupRepository;
    if (repo == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('restore_flst_confirm_dialog'),
          backgroundColor: StudioTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: StudioTheme.surfaceBorder),
          ),
          title: const Row(
            children: [
              Icon(
                Icons.settings_backup_restore,
                size: 20,
                color: StudioTheme.colorModulation,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Restore FLST_SEQ.ZT2 Backup',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PreviewRow(
                  label: 'Snapshot',
                  value: backup.filename,
                  monospace: true,
                ),
                _PreviewRow(label: 'Model', value: backup.sanitizedModel),
                _PreviewRow(
                  label: 'Captured',
                  value: _formatTimestamp(backup.createdAt),
                ),
                _PreviewRow(
                  label: 'Size',
                  value: ZoomFlashStorageInfo.formatByteCount(
                    backup.byteLength,
                  ),
                ),
                const SizedBox(height: 10),
                _buildDialogAlertBox(
                  color: StudioTheme.colorCustom,
                  icon: Icons.shield_outlined,
                  text:
                      'A pre-restore backup of the pedal\'s current FLST_SEQ.ZT2 '
                      'will be saved locally before writing this snapshot.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('cancel_restore_flst_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              key: const Key('confirm_restore_flst_button'),
              icon: const Icon(Icons.restore, size: 15),
              label: const Text('Restore to Pedal'),
              style: ElevatedButton.styleFrom(
                backgroundColor: StudioTheme.colorModulation,
                foregroundColor: Colors.black,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isBusy = true;
      _operationSuccessBanner = null;
    });
    try {
      final bytes = await repo.readBackup(backup.filename);
      if (bytes == null) {
        throw const ZoomEffectSafetyException(
          code: ZoomEffectSafetyErrorCode.invalidBackup,
          message: 'Selected FLST_SEQ.ZT2 backup could not be read from disk.',
        );
      }
      await _connection.restoreFlstBackup(backupFlstBytes: bytes);
      await _loadBackups();
      if (!mounted) return;
      setState(() {
        _operationSuccessBanner =
            'Restored FLST_SEQ.ZT2 snapshot (${backup.sanitizedModel}, '
            '${_formatTimestamp(backup.createdAt)}). Pre-restore backup saved.';
      });
    } on ZoomEffectSafetyException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'Restore Failed',
        message: e.message,
        safetyException: e,
      );
    } on ZoomFileTransferException catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'MIDI Transfer Failed',
        message: e.message,
      );
    } catch (e) {
      await _loadBackups();
      if (!mounted) return;
      await _showOperationErrorDialog(
        title: 'Restore Failed',
        message: '$e',
      );
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _showOperationErrorDialog({
    required String title,
    required String message,
    ZoomEffectSafetyException? safetyException,
  }) {
    final bool isPreWriteRejection =
        safetyException != null && safetyException.isPreWriteRejection;
    final Color accentColor = isPreWriteRejection
        ? StudioTheme.colorDirty
        : StudioTheme.colorDisconnected;
    final IconData headerIcon = isPreWriteRejection
        ? Icons.info_outline
        : Icons.error_outline;

    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('onboard_operation_error_dialog'),
          backgroundColor: StudioTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: accentColor),
          ),
          title: Row(
            children: [
              Icon(
                headerIcon,
                size: 20,
                color: accentColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  message,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                ),
                if (safetyException != null) ...[
                  const SizedBox(height: 10),
                  if (safetyException.rolledBack)
                    _buildDialogAlertBox(
                      color: StudioTheme.colorConnected,
                      icon: Icons.check_circle_outline,
                      text:
                          'Automatic FLST_SEQ.ZT2 rollback succeeded. The pedal index was restored to its prior state.',
                    )
                  else if (isPreWriteRejection)
                    _buildDialogAlertBox(
                      color: StudioTheme.colorModulation,
                      icon: Icons.shield_outlined,
                      text:
                          'No changes were written to the pedal. Address the requirement above and try again.',
                    )
                  else
                    _buildDialogAlertBox(
                      color: StudioTheme.colorDirty,
                      icon: Icons.warning_amber_rounded,
                      text:
                          'The write did not complete and automatic FLST_SEQ.ZT2 rollback could not finish. '
                          'Use the Backups tab to restore the saved pre-write snapshot.',
                    ),
                ],
                if (!isPreWriteRejection) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Check the Backups tab to restore a saved FLST_SEQ.ZT2 snapshot, '
                    'or open About & Diagnostics for full MIDI transfer logs.',
                    style: TextStyle(fontSize: 11.5, color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (!isPreWriteRejection && _activeTab != _CustomEffectsTab.backups)
              TextButton(
                key: const Key('error_dialog_open_backups_button'),
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  _selectTab(_CustomEffectsTab.backups);
                },
                child: const Text('Open Backups'),
              ),
            ElevatedButton(
              key: const Key('error_dialog_dismiss_button'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPatchUsageWarningBox(
    List<OnboardEffectPatchReference> affectedPatches,
  ) {
    final visibleMatches =
        affectedPatches.take(_maxVisibleAffectedPatches).toList();
    final remainingCount = affectedPatches.length - visibleMatches.length;
    final patchLabel = affectedPatches.length == 1
        ? '1 loaded patch'
        : '${affectedPatches.length} loaded patches';

    return Container(
      key: const Key('remove_patch_usage_warning'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: StudioTheme.colorDirty.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: StudioTheme.colorDirty.withValues(alpha: 0.8),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: StudioTheme.colorDirty,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Currently used in $patchLabel:',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                for (final ref in visibleMatches)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '• ${ref.displaySummary}',
                      key: Key('remove_patch_usage_item_${ref.patchIndex}'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: Colors.white,
                      ),
                    ),
                  ),
                if (remainingCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 1, bottom: 2),
                    child: Text(
                      '+$remainingCount more',
                      key: const Key('remove_patch_usage_more'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: StudioTheme.colorDirty,
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                const Text(
                  'Those slots will appear disabled on the pedal until replaced or this effect is reinstalled.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDialogAlertBox({
    required Color color,
    required IconData icon,
    required String text,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 11.5, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  List<_OnboardEffectRowData> _buildOnboardRows() {
    final family = _connection.activeFamily;
    final stockIds = _connection.discoveredStockIds;
    final crossIds = _connection.discoveredCrossModelIds;
    final rows = <_OnboardEffectRowData>[];

    for (final entry in _connection.installedFlstEntries) {
      final normId = CustomEffectEntry.normalizeEffectId(entry.effectId);
      final _OnboardTier tier;
      if (stockIds.contains(normId) ||
          EffectCatalogRegistry.isStockEffect(family, normId)) {
        tier = _OnboardTier.stock;
      } else if (crossIds.contains(normId) ||
          EffectCatalogRegistry.lookupCrossModelSibling(family, normId) !=
              null) {
        tier = _OnboardTier.crossModel;
      } else {
        tier = _OnboardTier.custom;
      }

      final def = EffectCatalogRegistry.getDefinition(family, normId);
      final displayName =
          def.origin != EffectOrigin.unknown ? def.name : entry.filename;

      rows.add(_OnboardEffectRowData(
        entry: entry,
        normalizedId: normId,
        displayName: displayName,
        tier: tier,
        isProtected:
            ZoomOnboardEffectManager.isProtectedFilename(entry.filename),
      ));
    }

    final query = _onboardSearchQuery.trim().toLowerCase();
    return rows.where((row) {
      switch (_onboardFilter) {
        case _OnboardFilter.all:
          break;
        case _OnboardFilter.stock:
          if (row.tier != _OnboardTier.stock) return false;
          break;
        case _OnboardFilter.crossModel:
          if (row.tier != _OnboardTier.crossModel) return false;
          break;
        case _OnboardFilter.custom:
          if (row.tier != _OnboardTier.custom) return false;
          break;
      }
      if (query.isEmpty) return true;
      return row.displayName.toLowerCase().contains(query) ||
          row.entry.filename.toLowerCase().contains(query) ||
          row.normalizedId.toLowerCase().contains(query);
    }).toList();
  }

  bool _isEntryGenerationCompatible(
    CustomEffectEntry entry,
    DeviceFamily family,
  ) {
    final targetGen = family.generation;
    if (targetGen != DeviceGeneration.zoomMsPlus &&
        targetGen != DeviceGeneration.zoomFour) {
      return false;
    }
    return entry.generation == targetGen;
  }

  String _generationBadgeLabel(DeviceGeneration? gen) {
    switch (gen) {
      case DeviceGeneration.zoomMsPlus:
        return 'MS+';
      case DeviceGeneration.zoomFour:
        return 'Zoom Four';
      case DeviceGeneration.zoomOn:
      case DeviceGeneration.line6Pod:
      case DeviceGeneration.unknown:
      case null:
        return 'Universal';
    }
  }

  Color _tierColor(_OnboardTier tier) {
    switch (tier) {
      case _OnboardTier.stock:
        return StudioTheme.colorConnected;
      case _OnboardTier.crossModel:
        return StudioTheme.colorModulation;
      case _OnboardTier.custom:
        return StudioTheme.colorCustom;
    }
  }

  static String _formatTimestamp(DateTime dt) {
    final utc = dt.toUtc();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${utc.year}-${p2(utc.month)}-${p2(utc.day)} '
        '${p2(utc.hour)}:${p2(utc.minute)}:${p2(utc.second)} UTC';
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isCompact = mediaSize.width < 600;
    final isShort = mediaSize.height < 520;
    final dialogWidth = math.min(680.0, math.max(260.0, mediaSize.width - 28));
    final isZoomConnected =
        _connection.isConnected && _connection.activeFamily.isZoom6E;
    final isTransferActive =
        _connection.isMidiTransferActive ||
        _connection.isManagingOnboardEffects ||
        _connection.isScanningEffects;
    final isMutatingDisabled = _isBusy || isTransferActive;

    return AlertDialog(
      backgroundColor: StudioTheme.surfaceElevated,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 32,
        vertical: isShort ? 10 : 24,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: StudioTheme.surfaceBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      title: Row(
        children: [
          const Icon(
            Icons.extension,
            size: 20,
            color: StudioTheme.colorCustom,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Custom & Onboard Effects (.ZD2)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: StudioTheme.colorCustom.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: StudioTheme.colorCustom.withValues(alpha: 0.7),
              ),
            ),
            child: Text(
              '${_entries.length}',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: StudioTheme.colorCustom,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Pedal Status Header (shown whenever connected to Zoom 0x6E)
              if (isZoomConnected) ...[
                _buildPedalStatusHeader(
                  isMutatingDisabled: isMutatingDisabled,
                ),
                const SizedBox(height: 10),
              ],

              // Segmented View Switcher
              _buildTabStrip(isCompact: isCompact),
              const SizedBox(height: 10),

              if (_operationSuccessBanner != null) ...[
                Container(
                  key: const Key('onboard_operation_success_banner'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: StudioTheme.colorConnected.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: StudioTheme.colorConnected.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        size: 15,
                        color: StudioTheme.colorConnected,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _operationSuccessBanner!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 14),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 24, minHeight: 24),
                        onPressed: () =>
                            setState(() => _operationSuccessBanner = null),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Active Tab Content
              switch (_activeTab) {
                _CustomEffectsTab.pedalOnboard => _buildPedalOnboardView(
                    isZoomConnected: isZoomConnected,
                    isMutatingDisabled: isMutatingDisabled,
                    isShort: isShort,
                  ),
                _CustomEffectsTab.localLibrary => _buildLocalLibraryView(
                    isZoomConnected: isZoomConnected,
                    isMutatingDisabled: isMutatingDisabled,
                    isShort: isShort,
                  ),
                _CustomEffectsTab.backups => _buildBackupsView(
                    isZoomConnected: isZoomConnected,
                    isMutatingDisabled: isMutatingDisabled,
                    isShort: isShort,
                  ),
              },
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('custom_effects_close_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildTabStrip({required bool isCompact}) {
    final onboardCount = _connection.installedFlstEntries.length;
    final backupCount = _flstBackups.length + _zd2Backups.length;

    Widget buildTabButton({
      required Key key,
      required _CustomEffectsTab tab,
      required IconData icon,
      required int? badge,
    }) {
      final selected = _activeTab == tab;
      return Expanded(
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(7),
          onTap: () => _selectTab(tab),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 6 : 10,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? StudioTheme.colorCustom.withValues(alpha: 0.2)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: selected ? StudioTheme.colorCustom : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: selected ? StudioTheme.colorCustom : Colors.grey,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    tab.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompact ? 11 : 12,
                      fontWeight:
                          selected ? FontWeight.bold : FontWeight.w500,
                      color: selected ? Colors.white : Colors.white70,
                    ),
                  ),
                ),
                if (badge != null && badge > 0 && !isCompact) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: StudioTheme.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$badge',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Row(
        children: [
          buildTabButton(
            key: const Key('custom_effects_tab_pedal'),
            tab: _CustomEffectsTab.pedalOnboard,
            icon: Icons.usb,
            badge: onboardCount,
          ),
          buildTabButton(
            key: const Key('custom_effects_tab_local'),
            tab: _CustomEffectsTab.localLibrary,
            icon: Icons.folder_outlined,
            badge: _entries.length,
          ),
          buildTabButton(
            key: const Key('custom_effects_tab_backups'),
            tab: _CustomEffectsTab.backups,
            icon: Icons.history,
            badge: backupCount,
          ),
        ],
      ),
    );
  }

  Widget _buildPedalStatusHeader({required bool isMutatingDisabled}) {
    final bool scanning = _connection.isScanningEffects;
    final bool managing = _connection.isManagingOnboardEffects;
    final Set<String>? installedIds = _connection.installedEffectIds;
    final String? scanStatus = _connection.effectScanStatusMessage;
    final String? scanError = _connection.effectScanError;
    final int stockCount = _connection.discoveredStockIds.length;
    final int crossCount = _connection.discoveredCrossModelIds.length;
    final int customCount = _connection.discoveredCustomIds.length;
    final DeviceEffectDiscoveryResult? discoveryResult =
        _connection.lastEffectDiscoveryResult;
    final List<FailedCustomEffectDiscovery> failedEffects =
        discoveryResult?.failedCustomEffects ?? const [];
    final ZoomFlashStorageInfo? flashInfo = _connection.flashStorageInfo;

    return Container(
      key: const Key('custom_effects_pedal_summary'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: scanError != null && installedIds == null
              ? StudioTheme.colorPreamp.withValues(alpha: 0.7)
              : StudioTheme.surfaceBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top summary + Rescan Pedal action
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.usb,
                    size: 14,
                    color: StudioTheme.colorConnected,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      installedIds != null
                          ? 'Onboard Pedal Effects: $stockCount stock • $crossCount cross-model • $customCount custom'
                          : 'Connected: ${_connection.activeFamily.displayName}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.white70,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                key: const Key('custom_effects_rescan_pedal_button'),
                icon: scanning
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: StudioTheme.colorModulation,
                        ),
                      )
                    : const Icon(Icons.sync, size: 14),
                label: Text(scanning ? 'Scanning...' : 'Rescan Pedal'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: StudioTheme.colorModulation,
                  side: const BorderSide(color: StudioTheme.colorModulation),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: isMutatingDisabled ? null : _rescanPedal,
              ),
            ],
          ),

          // Flash Storage Bar
          const SizedBox(height: 8),
          _buildFlashStorageBar(flashInfo),

          // Live Transfer Banner
          if (managing || scanning) ...[
            const SizedBox(height: 8),
            Container(
              key: const Key('custom_effects_transfer_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: StudioTheme.colorCustom.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: StudioTheme.colorCustom.withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    (managing
                            ? _connection.onboardEffectOperationStatus
                            : scanStatus) ??
                        'Transferring over MIDI...',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: StudioTheme.colorCustom,
                    ),
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      key: const Key('custom_effects_transfer_progress'),
                      value: managing
                          ? _connection.onboardEffectOperationProgress
                          : null,
                      minHeight: 5,
                      backgroundColor: StudioTheme.surfaceElevated,
                      color: StudioTheme.colorCustom,
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Scan Warnings
          if (!scanning &&
              (failedEffects.isNotEmpty ||
                  (scanError != null && scanError.isNotEmpty))) ...[
            const SizedBox(height: 6),
            Row(
              key: const Key('custom_effects_scan_warning'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: StudioTheme.colorPreamp,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: failedEffects.isNotEmpty
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Could not read ${failedEffects.length} onboard effect file(s):',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: StudioTheme.colorPreamp,
                              ),
                            ),
                            const SizedBox(height: 2),
                            for (final f in failedEffects)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  '• ${f.filename} (${f.effectId}): ${f.reason}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: StudioTheme.colorPreamp,
                                  ),
                                ),
                              ),
                          ],
                        )
                      : Text(
                          scanError!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: StudioTheme.colorPreamp,
                          ),
                        ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFlashStorageBar(ZoomFlashStorageInfo? info) {
    if (info == null) {
      return const Row(
        key: Key('custom_effects_flash_storage_bar'),
        children: [
          Icon(Icons.storage_outlined, size: 13, color: Colors.grey),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Flash Storage: Not queried',
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
        ],
      );
    }

    final bool isError = info.freeBytes < _flashErrorThresholdBytes;
    final bool isWarning =
        !isError && info.freeBytes < _flashWarningThresholdBytes;
    final Color barColor = isError
        ? StudioTheme.colorDisconnected
        : (isWarning ? StudioTheme.colorDirty : StudioTheme.colorConnected);

    return Column(
      key: const Key('custom_effects_flash_storage_bar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              isError
                  ? Icons.error_outline
                  : (isWarning ? Icons.warning_amber_rounded : Icons.storage),
              size: 13,
              color: barColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Flash Storage: ${info.formatSummary()}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight:
                      (isError || isWarning) ? FontWeight.bold : FontWeight.w500,
                  color: (isError || isWarning) ? barColor : Colors.white70,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            key: const Key('custom_effects_flash_progress'),
            value: info.usedFraction,
            minHeight: 6,
            backgroundColor: StudioTheme.surfaceElevated,
            color: barColor,
          ),
        ),
        if (isError)
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: Text(
              'Critical: Free flash is below the 100 KiB safety floor.',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: StudioTheme.colorDisconnected,
              ),
            ),
          )
        else if (isWarning)
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: Text(
              'Low flash headroom (< 256 KiB free).',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: StudioTheme.colorDirty,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPedalOnboardView({
    required bool isZoomConnected,
    required bool isMutatingDisabled,
    required bool isShort,
  }) {
    if (!isZoomConnected) {
      return Container(
        key: const Key('onboard_disconnected_state'),
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 14),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.usb_off, size: 32, color: Colors.grey),
            SizedBox(height: 8),
            Text(
              'No Zoom Pedal Connected',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.white70,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Connect a Zoom MS+ or Zoom Four pedal over USB-MIDI to inspect, install, or remove onboard .ZD2 effects.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    final rows = _buildOnboardRows();
    final hasScanned = _connection.installedEffectIds != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top actions
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            ElevatedButton.icon(
              key: const Key('onboard_install_file_button'),
              icon: Icon(
                _showOnboardFilePicker
                    ? Icons.folder_off_outlined
                    : Icons.system_update_alt,
                size: 16,
              ),
              label: Text(
                _showOnboardFilePicker
                    ? 'Hide File Browser'
                    : 'Install .ZD2 File...',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: StudioTheme.colorCustom,
                foregroundColor: Colors.black,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: isMutatingDisabled
                  ? null
                  : () => _toggleFilePicker(forPedalInstall: true),
            ),
            Text(
              '${rows.length} shown',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),

        if (_showOnboardFilePicker) ...[
          const SizedBox(height: 10),
          _buildFileBrowserPane(
            isShort: isShort,
            installToPedalMode: true,
            isMutatingDisabled: isMutatingDisabled,
          ),
        ],

        const SizedBox(height: 10),

        // Search & Tier Filter Chips
        TextField(
          key: const Key('onboard_search_field'),
          controller: _onboardSearchController,
          style: const TextStyle(fontSize: 12, color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Filter by effect name, filename, or ID...',
            hintStyle: const TextStyle(fontSize: 12, color: Colors.grey),
            prefixIcon: const Icon(Icons.search, size: 16, color: Colors.grey),
            suffixIcon: _onboardSearchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 15),
                    onPressed: () {
                      _onboardSearchController.clear();
                      setState(() => _onboardSearchQuery = '');
                    },
                  )
                : null,
            isDense: true,
            filled: true,
            fillColor: StudioTheme.surface,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
            ),
          ),
          onChanged: (val) => setState(() => _onboardSearchQuery = val),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final filter in _OnboardFilter.values)
              ChoiceChip(
                key: Key('onboard_filter_${filter.name}'),
                label: Text(
                  filter.label,
                  style: const TextStyle(fontSize: 11),
                ),
                selected: _onboardFilter == filter,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _onboardFilter = filter),
              ),
          ],
        ),

        const SizedBox(height: 10),
        const Divider(color: StudioTheme.surfaceBorder, height: 1),
        const SizedBox(height: 10),

        if (!hasScanned)
          Container(
            key: const Key('onboard_not_scanned_state'),
            padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
            decoration: BoxDecoration(
              color: StudioTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioTheme.surfaceBorder),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sync, size: 28, color: Colors.grey),
                SizedBox(height: 6),
                Text(
                  'Pedal Inventory Not Scanned Yet',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.white70,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Tap "Rescan Pedal" above to read FLST_SEQ.ZT2 and flash storage.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
              ],
            ),
          )
        else if (rows.isEmpty)
          Container(
            key: const Key('onboard_empty_filter_state'),
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
            decoration: BoxDecoration(
              color: StudioTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioTheme.surfaceBorder),
            ),
            child: const Text(
              'No onboard effects match the current filter.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          )
        else
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: isShort ? 180 : 280),
            child: ListView.separated(
              key: const Key('onboard_effects_list'),
              shrinkWrap: true,
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) => _buildOnboardEffectCard(
                rows[index],
                isMutatingDisabled: isMutatingDisabled,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOnboardEffectCard(
    _OnboardEffectRowData row, {
    required bool isMutatingDisabled,
  }) {
    final tierColor = _tierColor(row.tier);
    final metaParts = <String>[
      row.entry.filename,
      row.normalizedId,
      if (row.entry.version.isNotEmpty) 'v${row.entry.version}',
    ];

    return Container(
      key: Key('onboard_effect_item_${row.entry.filename}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 4,
            height: 36,
            decoration: BoxDecoration(
              color: tierColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      row.displayName,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: tierColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: tierColor.withValues(alpha: 0.7),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        row.tier.badgeLabel,
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: tierColor,
                        ),
                      ),
                    ),
                    if (row.isProtected)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: StudioTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: StudioTheme.surfaceBorder),
                        ),
                        child: const Text(
                          'PROTECTED',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  metaParts.join(' • '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: Colors.grey.shade400,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('remove_onboard_effect_${row.entry.filename}'),
            icon: Icon(
              row.isProtected ? Icons.lock_outline : Icons.delete_outline,
              size: 18,
              color: row.isProtected || isMutatingDisabled
                  ? Colors.grey
                  : StudioTheme.colorDisconnected,
            ),
            tooltip: row.isProtected
                ? 'Protected system file — cannot be removed'
                : 'Remove from pedal',
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: (row.isProtected || isMutatingDisabled)
                ? null
                : () => _promptRemoveOnboardEffect(row),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalLibraryView({
    required bool isZoomConnected,
    required bool isMutatingDisabled,
    required bool isShort,
  }) {
    final unpairedCount = _unpairedZicEntryCount;
    final bool canMatchFolder = !isMutatingDisabled && unpairedCount > 0;
    final String matchFolderTooltip = _entries.isEmpty
        ? 'Import .ZD2 effects first to match companion .ZIC icons'
        : (unpairedCount == 0
            ? 'All local effects already have a .ZIC icon attached'
            : 'Scan a folder of .ZIC / .ZIP icons to pair with $unpairedCount unmatched effect(s)');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Action Row
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ElevatedButton.icon(
              key: const Key('custom_effects_import_button'),
              icon: Icon(
                _showLocalFilePicker &&
                        _attachingZicTarget == null &&
                        !_matchingZicFolderMode
                    ? Icons.folder_off_outlined
                    : Icons.file_upload_outlined,
                size: 15,
              ),
              label: Text(
                _showLocalFilePicker &&
                        _attachingZicTarget == null &&
                        !_matchingZicFolderMode
                    ? 'Hide File Browser'
                    : 'Import .ZD2 / .ZIC / .ZIP...',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: StudioTheme.colorCustom,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: isMutatingDisabled
                  ? null
                  : () => _toggleFilePicker(forPedalInstall: false),
            ),
            OutlinedButton.icon(
              key: const Key('custom_effects_browse_archive_button'),
              icon: const Icon(Icons.cloud_download_outlined, size: 15),
              label: const Text('Browse Zoom Archive'),
              style: OutlinedButton.styleFrom(
                foregroundColor: StudioTheme.colorModulation,
                side: BorderSide(
                  color: isMutatingDisabled
                      ? StudioTheme.surfaceBorder
                      : StudioTheme.colorModulation,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: isMutatingDisabled ? null : _openZoomArchiveBrowser,
            ),
            Tooltip(
              message: matchFolderTooltip,
              child: OutlinedButton.icon(
                key: const Key('custom_effects_match_zic_folder_button'),
                icon: Icon(
                  _showLocalFilePicker && _matchingZicFolderMode
                      ? Icons.folder_off_outlined
                      : Icons.folder_special_outlined,
                  size: 15,
                ),
                label: Text(
                  _showLocalFilePicker && _matchingZicFolderMode
                      ? 'Cancel Folder Match'
                      : 'Match .ZIC Folder...',
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: StudioTheme.colorModulation,
                  side: BorderSide(
                    color: canMatchFolder ||
                            (_showLocalFilePicker && _matchingZicFolderMode)
                        ? StudioTheme.colorModulation
                        : StudioTheme.surfaceBorder,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: (_showLocalFilePicker && _matchingZicFolderMode)
                    ? _toggleMatchZicFolderPicker
                    : (canMatchFolder ? _toggleMatchZicFolderPicker : null),
              ),
            ),
          ],
        ),

        if (_showLocalFilePicker) ...[
          const SizedBox(height: 10),
          _buildFileBrowserPane(
            isShort: isShort,
            installToPedalMode: false,
            isMutatingDisabled: isMutatingDisabled,
          ),
        ],

        if (_importSummaryMessage != null || _importOutcomes.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildImportOutcomesBanner(),
        ],

        if (_lastRemovedEntry != null) ...[
          const SizedBox(height: 10),
          Container(
            key: const Key('custom_effects_undo_banner'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: StudioTheme.colorPreamp.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: StudioTheme.colorPreamp.withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.delete_outline,
                  size: 16,
                  color: StudioTheme.colorPreamp,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Removed "${_lastRemovedEntry!.name}" (${_lastRemovedEntry!.effectId})',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.white,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('undo_delete_custom_effect_button'),
                  onPressed: _undoLastDelete,
                  child: const Text(
                    'UNDO',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: StudioTheme.colorPreamp,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 12),
        const Divider(color: StudioTheme.surfaceBorder, height: 1),
        const SizedBox(height: 10),

        if (_entries.isEmpty)
          Container(
            key: const Key('custom_effects_empty_state'),
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
            decoration: BoxDecoration(
              color: StudioTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioTheme.surfaceBorder),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.extension_off, size: 32, color: Colors.grey),
                SizedBox(height: 8),
                Text(
                  'No Custom Effects Imported',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.white70,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Import Zoom .ZD2 files to resolve third-party or custom DSP effects with full parameter labels.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: Colors.grey),
                ),
              ],
            ),
          )
        else
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: isShort ? 180 : 280),
            child: ListView.separated(
              key: const Key('custom_effects_list'),
              shrinkWrap: true,
              itemCount: _entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) => _buildEntryCard(
                _entries[index],
                isZoomConnected: isZoomConnected,
                isMutatingDisabled: isMutatingDisabled,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBackupsView({
    required bool isZoomConnected,
    required bool isMutatingDisabled,
    required bool isShort,
  }) {
    if (_backupRepository == null) {
      return Container(
        key: const Key('backups_unavailable_state'),
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: const Text(
          'Backup repository is not configured in this session.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Automatic local backups taken before every pedal write or deletion.',
                style: TextStyle(fontSize: 11.5, color: Colors.white70),
              ),
            ),
            IconButton(
              key: const Key('backups_refresh_button'),
              icon: const Icon(Icons.refresh, size: 17),
              tooltip: 'Refresh Backups',
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              onPressed: _isLoadingBackups ? null : _loadBackups,
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (_isLoadingBackups && _flstBackups.isEmpty && _zd2Backups.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          // Section 1: FLST_SEQ.ZT2 Backups
          Text(
            'FLST_SEQ.ZT2 Snapshots (${_flstBackups.length})',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: StudioTheme.colorModulation,
            ),
          ),
          const SizedBox(height: 6),
          if (_flstBackups.isEmpty)
            Container(
              key: const Key('flst_backups_empty_state'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StudioTheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioTheme.surfaceBorder),
              ),
              child: const Text(
                'No FLST_SEQ.ZT2 backups saved yet.',
                style: TextStyle(fontSize: 11.5, color: Colors.grey),
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: isShort ? 110 : 150),
              child: ListView.separated(
                key: const Key('flst_backups_list'),
                shrinkWrap: true,
                itemCount: _flstBackups.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) => _buildFlstBackupCard(
                  _flstBackups[index],
                  isZoomConnected: isZoomConnected,
                  isMutatingDisabled: isMutatingDisabled,
                ),
              ),
            ),

          const SizedBox(height: 12),

          // Section 2: .ZD2 Backups
          Text(
            '.ZD2 Effect Backups (${_zd2Backups.length})',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: StudioTheme.colorCustom,
            ),
          ),
          const SizedBox(height: 6),
          if (_zd2Backups.isEmpty)
            Container(
              key: const Key('zd2_backups_empty_state'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: StudioTheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioTheme.surfaceBorder),
              ),
              child: const Text(
                'No .ZD2 effect backups saved yet.',
                style: TextStyle(fontSize: 11.5, color: Colors.grey),
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: isShort ? 110 : 150),
              child: ListView.separated(
                key: const Key('zd2_backups_list'),
                shrinkWrap: true,
                itemCount: _zd2Backups.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) => _buildZd2BackupCard(
                  _zd2Backups[index],
                  isZoomConnected: isZoomConnected,
                  isMutatingDisabled: isMutatingDisabled,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildFlstBackupCard(
    FlstBackupEntry backup, {
    required bool isZoomConnected,
    required bool isMutatingDisabled,
  }) {
    final canRestore = isZoomConnected && !isMutatingDisabled;
    return Container(
      key: Key('flst_backup_item_${backup.filename}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _formatTimestamp(backup.createdAt),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${backup.sanitizedModel} • ${ZoomFlashStorageInfo.formatByteCount(backup.byteLength)}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  color: Colors.grey.shade400,
                ),
              ),
            ],
          ),
          OutlinedButton.icon(
            key: Key('restore_flst_backup_${backup.filename}'),
            icon: const Icon(Icons.restore, size: 14),
            label: const Text('Restore to Pedal'),
            style: OutlinedButton.styleFrom(
              foregroundColor: StudioTheme.colorModulation,
              side: BorderSide(
                color: canRestore
                    ? StudioTheme.colorModulation
                    : StudioTheme.surfaceBorder,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            onPressed:
                canRestore ? () => _promptRestoreFlstBackup(backup) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildZd2BackupCard(
    Zd2BackupEntry backup, {
    required bool isZoomConnected,
    required bool isMutatingDisabled,
  }) {
    final canReinstall = isZoomConnected && !isMutatingDisabled;
    return Container(
      key: Key('zd2_backup_item_${backup.filename}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                backup.originalFilename,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_formatTimestamp(backup.createdAt)} • ${backup.sanitizedModel} • '
                '${ZoomFlashStorageInfo.formatByteCount(backup.byteLength)}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  color: Colors.grey.shade400,
                ),
              ),
            ],
          ),
          OutlinedButton.icon(
            key: Key('reinstall_zd2_backup_${backup.filename}'),
            icon: const Icon(Icons.system_update_alt, size: 14),
            label: const Text('Re-install to Pedal'),
            style: OutlinedButton.styleFrom(
              foregroundColor: StudioTheme.colorCustom,
              side: BorderSide(
                color: canReinstall
                    ? StudioTheme.colorCustom
                    : StudioTheme.surfaceBorder,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            onPressed:
                canReinstall ? () => _promptReinstallFromBackup(backup) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildFileBrowserPane({
    required bool isShort,
    required bool installToPedalMode,
    required bool isMutatingDisabled,
  }) {
    final attachTarget = installToPedalMode ? null : _attachingZicTarget;
    final matchFolderMode =
        !installToPedalMode && attachTarget == null && _matchingZicFolderMode;
    final fileEntries = _dirEntries.where((e) => !e.isDirectory).toList();
    final allSelected = fileEntries.isNotEmpty &&
        fileEntries.every((e) => _selectedFilePaths.contains(e.path));

    final String filterChipLabel;
    if (!_filterZd2Only) {
      filterChipLabel = 'All files';
    } else if (attachTarget != null || matchFolderMode) {
      filterChipLabel = '.ZIC / .ZIP';
    } else if (installToPedalMode) {
      filterChipLabel = '.ZD2 / .ZIP';
    } else {
      filterChipLabel = '.ZD2 / .ZIC / .ZIP';
    }

    return Container(
      key: const Key('zd2_file_browser_pane'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: ((attachTarget != null || matchFolderMode)
                  ? StudioTheme.colorModulation
                  : StudioTheme.colorCustom)
              .withValues(alpha: 0.55),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (matchFolderMode) ...[
            Container(
              key: const Key('match_zic_folder_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: StudioTheme.colorModulation.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: StudioTheme.colorModulation.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.folder_special_outlined,
                    size: 15,
                    color: StudioTheme.colorModulation,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Browse to a .ZIC folder and tap "Match This Folder" to pair icons to $_unpairedZicEntryCount unmatched effect(s).',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('cancel_match_zic_folder_button'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      setState(() {
                        _matchingZicFolderMode = false;
                        _showLocalFilePicker = false;
                      });
                    },
                    child: const Text(
                      'Cancel',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
          if (attachTarget != null) ...[
            Container(
              key: const Key('attach_zic_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: StudioTheme.colorModulation.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: StudioTheme.colorModulation.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.image_outlined,
                    size: 15,
                    color: StudioTheme.colorModulation,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Select a .ZIC (or Handy Guitar Lab .ZIP) icon for "${attachTarget.name}"',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('cancel_attach_zic_button'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      setState(() {
                        _attachingZicTarget = null;
                        _showLocalFilePicker = false;
                      });
                    },
                    child: const Text(
                      'Cancel',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
          if (_quickLocations.isNotEmpty) ...[
            HorizontalMouseScrollView(
              child: Row(
                children: _quickLocations.map((loc) {
                  final isSelected = _currentDir == loc.path;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      key: Key('zd2_quick_loc_${loc.label}'),
                      label: Text(
                        loc.label,
                        style: TextStyle(
                          fontSize: 11,
                          color: isSelected ? Colors.white : Colors.white70,
                        ),
                      ),
                      backgroundColor: isSelected
                          ? StudioTheme.colorCustom.withValues(alpha: 0.2)
                          : StudioTheme.surfaceElevated,
                      side: BorderSide(
                        color: isSelected
                            ? StudioTheme.colorCustom
                            : StudioTheme.surfaceBorder,
                      ),
                      onPressed:
                          isMutatingDisabled ? null : () => _navigateTo(loc.path),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 6),
          ],

          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                key: const Key('zd2_up_dir_button'),
                icon: const Icon(Icons.arrow_upward, size: 16),
                tooltip: 'Parent Folder',
                visualDensity: VisualDensity.compact,
                onPressed: isMutatingDisabled || _currentDir.isEmpty
                    ? null
                    : _navigateUp,
              ),
              Container(
                constraints: const BoxConstraints(maxWidth: 240),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: StudioTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: StudioTheme.surfaceBorder),
                ),
                child: Text(
                  _currentDir.isEmpty ? '...' : _currentDir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: Colors.white70,
                  ),
                ),
              ),
              FilterChip(
                key: const Key('zd2_filter_toggle'),
                label: Text(
                  filterChipLabel,
                  style: const TextStyle(fontSize: 11),
                ),
                selected: _filterZd2Only,
                onSelected: (val) {
                  setState(() => _filterZd2Only = val);
                  if (_currentDir.isNotEmpty) {
                    _navigateTo(_currentDir);
                  }
                },
              ),
              if (matchFolderMode) ...[
                ElevatedButton.icon(
                  key: const Key('confirm_match_zic_folder_button'),
                  icon: const Icon(Icons.auto_fix_high, size: 14),
                  label: const Text(
                    'Match This Folder',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: StudioTheme.colorModulation,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                  ),
                  onPressed: isMutatingDisabled || _currentDir.isEmpty
                      ? null
                      : _matchCurrentZicFolder,
                ),
              ],
              if (!installToPedalMode &&
                  attachTarget == null &&
                  !matchFolderMode &&
                  fileEntries.isNotEmpty) ...[
                TextButton(
                  key: const Key('zd2_select_all_button'),
                  onPressed: isMutatingDisabled ? null : _toggleSelectAll,
                  child: Text(
                    allSelected ? 'Deselect All' : 'Select All',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                if (_selectedFilePaths.isNotEmpty)
                  ElevatedButton.icon(
                    key: const Key('zd2_import_selected_button'),
                    icon: const Icon(Icons.playlist_add, size: 14),
                    label: Text(
                      'Import Selected (${_selectedFilePaths.length})',
                      style: const TextStyle(fontSize: 11),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: StudioTheme.colorCustom,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                    ),
                    onPressed: isMutatingDisabled
                        ? null
                        : () {
                            final ordered = _dirEntries
                                .where((e) =>
                                    !e.isDirectory &&
                                    _selectedFilePaths.contains(e.path))
                                .map((e) => e.path)
                                .toList();
                            _importFiles(ordered);
                          },
                  ),
              ],
            ],
          ),
          const SizedBox(height: 6),

          SizedBox(
            height: isShort ? 110 : 155,
            child: Material(
              color: StudioTheme.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: const BorderSide(color: StudioTheme.surfaceBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: _isBusy && _dirEntries.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _fsError != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              _fsError!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Colors.redAccent,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : _dirEntries.isEmpty
                          ? Center(
                              child: Text(
                                (attachTarget != null || matchFolderMode)
                                    ? 'No .ZIC or .ZIP files found in this folder'
                                    : 'No matching files found in this folder',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _dirEntries.length,
                              separatorBuilder: (_, _) => const Divider(
                                height: 1,
                                color: StudioTheme.surfaceBorder,
                              ),
                              itemBuilder: (context, idx) {
                                final entry = _dirEntries[idx];
                                if (entry.isDirectory) {
                                  return ListTile(
                                    key: Key('zd2_dir_${entry.name}'),
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: const Icon(
                                      Icons.folder,
                                      size: 16,
                                      color: StudioTheme.colorFilterEq,
                                    ),
                                    title: Text(
                                      entry.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                      ),
                                    ),
                                    onTap: isMutatingDisabled
                                        ? null
                                        : () => _navigateTo(entry.path),
                                  );
                                }

                                if (matchFolderMode) {
                                  return ListTile(
                                    key: Key('zic_folder_preview_${entry.name}'),
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: const Icon(
                                      Icons.image_outlined,
                                      size: 16,
                                      color: StudioTheme.colorModulation,
                                    ),
                                    title: Text(
                                      entry.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  );
                                }

                                if (attachTarget != null) {
                                  return ListTile(
                                    key: Key('zic_file_${entry.name}'),
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: const Icon(
                                      Icons.image_outlined,
                                      size: 16,
                                      color: StudioTheme.colorModulation,
                                    ),
                                    title: Text(
                                      entry.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                      ),
                                    ),
                                    trailing: TextButton(
                                      key: Key('zic_attach_single_${entry.name}'),
                                      onPressed: isMutatingDisabled
                                          ? null
                                          : () => _attachZicFromPath(
                                                attachTarget,
                                                entry.path,
                                              ),
                                      child: const Text(
                                        'Attach',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: StudioTheme.colorModulation,
                                        ),
                                      ),
                                    ),
                                    onTap: isMutatingDisabled
                                        ? null
                                        : () => _attachZicFromPath(
                                              attachTarget,
                                              entry.path,
                                            ),
                                  );
                                }

                                if (installToPedalMode) {
                                  return ListTile(
                                    key: Key('zd2_file_${entry.name}'),
                                    dense: true,
                                    visualDensity: VisualDensity.compact,
                                    leading: const Icon(
                                      Icons.extension,
                                      size: 16,
                                      color: StudioTheme.colorCustom,
                                    ),
                                    title: Text(
                                      entry.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                      ),
                                    ),
                                    trailing: TextButton(
                                      key: Key(
                                        'zd2_install_single_${entry.name}',
                                      ),
                                      onPressed: isMutatingDisabled
                                          ? null
                                          : () => _promptInstallFromFilePath(
                                                entry.path,
                                              ),
                                      child: const Text(
                                        'Install...',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: StudioTheme.colorCustom,
                                        ),
                                      ),
                                    ),
                                    onTap: isMutatingDisabled
                                        ? null
                                        : () => _promptInstallFromFilePath(
                                              entry.path,
                                            ),
                                  );
                                }

                                final checked =
                                    _selectedFilePaths.contains(entry.path);
                                return ListTile(
                                  key: Key('zd2_file_${entry.name}'),
                                  dense: true,
                                  visualDensity: VisualDensity.compact,
                                  leading: Checkbox(
                                    key: Key('zd2_checkbox_${entry.name}'),
                                    value: checked,
                                    activeColor: StudioTheme.colorCustom,
                                    onChanged: isMutatingDisabled
                                        ? null
                                        : (_) =>
                                            _toggleFileSelection(entry.path),
                                  ),
                                  title: Text(
                                    entry.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white,
                                    ),
                                  ),
                                  trailing: TextButton(
                                    key: Key('zd2_import_single_${entry.name}'),
                                    onPressed: isMutatingDisabled
                                        ? null
                                        : () => _importFiles([entry.path]),
                                    child: const Text(
                                      'Import',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: StudioTheme.colorCustom,
                                      ),
                                    ),
                                  ),
                                  onTap: isMutatingDisabled
                                      ? null
                                      : () => _toggleFileSelection(entry.path),
                                );
                              },
                            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImportOutcomesBanner() {
    final summary = _importSummaryMessage;
    return Container(
      key: const Key('zd2_import_outcomes'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary != null) ...[
            Padding(
              padding: EdgeInsets.only(
                bottom: _importOutcomes.isNotEmpty ? 4 : 0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.check_circle_outline,
                    size: 15,
                    color: StudioTheme.colorDynamics,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      summary,
                      key: const Key('zd2_import_summary_text'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: StudioTheme.colorDynamics,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          ..._importOutcomes.map((o) {
            final color =
                o.success ? StudioTheme.colorDynamics : Colors.redAccent;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    o.success
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 15,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${o.filename}: ${o.message}',
                      style: TextStyle(fontSize: 11.5, color: color),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildEntryCard(
    CustomEffectEntry entry, {
    required bool isZoomConnected,
    required bool isMutatingDisabled,
  }) {
    final genLabel = _generationBadgeLabel(entry.generation);
    final hasBinary = _hasBinaryByStorageKey[entry.storageKey] ?? false;
    final hasZicBinary = _hasZicByStorageKey[entry.storageKey] ?? false;
    final hasZic = hasZicBinary || entry.hasZic;
    final isGenCompatible =
        _isEntryGenerationCompatible(entry, _connection.activeFamily);
    final canInstall = hasBinary && isGenCompatible && !isMutatingDisabled;

    final String installTooltip;
    if (!hasBinary) {
      installTooltip =
          'Raw .ZD2 binary not cached locally (metadata-only entry). Re-import the .ZD2 file to install.';
    } else if (!isGenCompatible) {
      installTooltip =
          'Incompatible generation ($genLabel) for ${_connection.activeFamily.displayName}.';
    } else if (isMutatingDisabled) {
      installTooltip = 'Transfer in progress.';
    } else {
      installTooltip = hasZic
          ? 'Install .ZD2 + .ZIC icon to connected pedal'
          : 'Install to connected pedal (no .ZIC icon attached)';
    }

    final metaParts = <String>[
      entry.effectId,
      '${entry.parameters.length} params',
      if (entry.version != null && entry.version!.isNotEmpty) 'v${entry.version}',
      if (entry.sourceFilename != null && entry.sourceFilename!.isNotEmpty)
        entry.sourceFilename!,
      if (hasZic && entry.zicFilename != null && entry.zicFilename!.isNotEmpty)
        entry.zicFilename!,
    ];

    return Container(
      key: Key('custom_effect_item_${entry.effectId}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 4,
            height: 40,
            decoration: BoxDecoration(
              color: StudioTheme.colorCustom,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      entry.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: StudioTheme.colorCustom.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: StudioTheme.colorCustom.withValues(alpha: 0.7),
                          width: 0.8,
                        ),
                      ),
                      child: const Text(
                        'CUSTOM',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: StudioTheme.colorCustom,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: StudioTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: StudioTheme.surfaceBorder),
                      ),
                      child: Text(
                        genLabel,
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: hasZic
                          ? 'Companion .ZIC icon paired (${entry.zicFilename ?? 'attached'})'
                          : 'No companion .ZIC icon attached',
                      child: Container(
                        key: Key('custom_effect_zic_badge_${entry.effectId}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: hasZic
                              ? StudioTheme.colorConnected.withValues(alpha: 0.16)
                              : StudioTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: hasZic
                                ? StudioTheme.colorConnected.withValues(alpha: 0.7)
                                : StudioTheme.surfaceBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          hasZic ? 'ZIC' : 'NO ZIC',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            color: hasZic
                                ? StudioTheme.colorConnected
                                : Colors.white54,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  metaParts.join(' • '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: Colors.grey.shade400,
                  ),
                ),
                if (entry.description != null &&
                    entry.description!.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    entry.description!.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey.shade300,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Tooltip(
            message: hasZic
                ? 'Replace .ZIC icon (${entry.zicFilename ?? 'paired'})'
                : 'Attach .ZIC icon',
            child: IconButton(
              key: Key('attach_zic_${entry.effectId}'),
              icon: Icon(
                hasZic ? Icons.image_outlined : Icons.add_photo_alternate_outlined,
                size: 18,
                color: isMutatingDisabled
                    ? Colors.grey
                    : (hasZic
                        ? StudioTheme.colorConnected
                        : StudioTheme.colorModulation),
              ),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              onPressed: isMutatingDisabled
                  ? null
                  : () => _startAttachZicForEntry(entry),
            ),
          ),
          if (isZoomConnected)
            Tooltip(
              message: installTooltip,
              child: IconButton(
                key: Key('install_local_effect_${entry.effectId}'),
                icon: Icon(
                  Icons.system_update_alt,
                  size: 18,
                  color: canInstall ? StudioTheme.colorCustom : Colors.grey,
                ),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: canInstall
                    ? () => _promptInstallFromLocalEntry(entry)
                    : null,
              ),
            ),
          IconButton(
            key: Key('delete_custom_effect_${entry.effectId}'),
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: Colors.redAccent,
            ),
            tooltip: 'Remove custom effect',
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: () => _deleteEntry(entry),
          ),
        ],
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool monospace;

  const _PreviewRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.monospace = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: valueColor ?? Colors.white,
                fontFamily: monospace ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
