import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/archive/hgl_archive_client.dart';
import '../../core/archive/hgl_catalog.dart';
import '../../core/storage/custom_effect_repository.dart';
import '../../core/zd2/flst_seq_parser.dart';
import '../../core/zd2/zd2_category_remapper.dart';
import '../../core/zd2/zd2_parser.dart';
import '../../core/zd2/zem_effect_database.dart';
import '../../models/device_family.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../../protocols/zoom_file_transfer_service.dart';
import '../../protocols/zoom_onboard_effect_manager.dart';
import '../connection/device_connection_controller.dart';
import '../help/zem_legend_content.dart';
import '../theme/studio_theme.dart';
import 'patch_editor_controller.dart';
import 'zem_compatibility_ui.dart';

/// Status filter options in [HglArchiveBrowserDialog].
enum HglArchiveStatusFilter {
  all('All'),
  available('Available'),
  cached('Cached');

  final String label;
  const HglArchiveStatusFilter(this.label);
}

class _HglDownloadItemOutcome {
  final String stem;
  final bool success;
  final String message;

  const _HglDownloadItemOutcome({
    required this.stem,
    required this.success,
    required this.message,
  });
}

/// Modal browser for Zoom's public Handy Guitar Lab effect archives.
///
/// Queries `<MODEL_DIR>/HGL_AllZDL.lst` via [HglArchiveClient], supports live
/// search and cache-status filtering (`All` / `Available` / `Cached`), and
/// downloads single or multi-selected `.ZD2` + companion `.ZIC` effect bundles
/// directly into Signal Chain's local [CustomEffectRepository].
class HglArchiveBrowserDialog extends StatefulWidget {
  final HglArchiveClient? archiveClient;
  final CustomEffectRepository? repository;
  final DeviceFamily? connectedDeviceFamily;
  final HglArchiveTarget? initialTarget;
  final PatchEditorController? editorController;
  final ZemEffectDatabase? zemDatabase;
  final VoidCallback? onEffectsDownloaded;

  const HglArchiveBrowserDialog({
    super.key,
    this.archiveClient,
    this.repository,
    this.connectedDeviceFamily,
    this.initialTarget,
    this.editorController,
    this.zemDatabase,
    this.onEffectsDownloaded,
  });

  /// Resolves the initial [HglArchiveTarget], preferring [initialTarget], then
  /// matching [connectedDeviceFamily] against [HglArchiveTarget.presets], and
  /// falling back to [HglArchiveTarget.ms60bPlus].
  static HglArchiveTarget resolveInitialTarget({
    HglArchiveTarget? initialTarget,
    DeviceFamily? connectedDeviceFamily,
  }) {
    if (initialTarget != null) return initialTarget;
    if (connectedDeviceFamily != null) {
      final matched = HglArchiveTarget.fromDeviceFamily(connectedDeviceFamily);
      if (matched != null) return matched;
    }
    return HglArchiveTarget.ms60bPlus;
  }

  /// Opens [HglArchiveBrowserDialog] modally and returns the number of effects
  /// downloaded during the session (`0` when closed without downloads).
  static Future<int> show({
    required BuildContext context,
    HglArchiveClient? archiveClient,
    CustomEffectRepository? repository,
    DeviceFamily? connectedDeviceFamily,
    HglArchiveTarget? initialTarget,
    PatchEditorController? editorController,
    ZemEffectDatabase? zemDatabase,
    VoidCallback? onEffectsDownloaded,
  }) async {
    final downloadedCount = await showDialog<int>(
      context: context,
      builder: (context) => HglArchiveBrowserDialog(
        archiveClient: archiveClient,
        repository: repository,
        connectedDeviceFamily: connectedDeviceFamily,
        initialTarget: initialTarget,
        editorController: editorController,
        zemDatabase: zemDatabase,
        onEffectsDownloaded: onEffectsDownloaded,
      ),
    );
    return downloadedCount ?? 0;
  }

  @override
  State<HglArchiveBrowserDialog> createState() =>
      _HglArchiveBrowserDialogState();
}

class _HglArchiveBrowserDialogState extends State<HglArchiveBrowserDialog> {
  late final HglArchiveClient _client;
  late final bool _ownsClient;
  late HglArchiveTarget _selectedTarget;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  HglArchiveStatusFilter _statusFilter = HglArchiveStatusFilter.all;
  bool _hideIncompatible = false;

  ZemEffectDatabase? _zemDatabase;

  bool _isLoadingCatalog = false;
  HglCatalog? _catalog;
  Object? _catalogError;
  int _catalogRequestToken = 0;

  Set<String> _cachedStems = const {};
  Map<String, HglLocalCacheStatus> _cacheStatusByStem = const {};

  final Set<String> _selectedStems = <String>{};
  bool _isDownloading = false;
  bool _isInstallingToPedal = false;
  String? _activeDownloadingStem;
  String? _activeInstallingStem;
  int _batchCurrentIndex = 0;
  int _batchTotalCount = 0;
  String? _batchCurrentLabel;

  bool _isFetchingMetadata = false;
  bool _isForceRefreshingMetadata = false;
  int _metadataFetchCompleted = 0;
  int _metadataFetchTotal = 0;

  int _totalDownloadedCount = 0;
  String? _downloadSummaryMessage;
  List<_HglDownloadItemOutcome> _downloadOutcomes = const [];

  bool get _isBusyAction =>
      _isDownloading || _isFetchingMetadata || _isInstallingToPedal;

  ZemEffectDatabase? get _activeZemDatabase =>
      widget.zemDatabase ??
      _zemDatabase ??
      _client.zemDatabase ??
      EffectCatalogRegistry.zemDatabase;

  DeviceConnectionController? get _connection =>
      widget.editorController?.connectionController;

  bool get _canInstallDirectlyToPedal =>
      _connection != null &&
      _connection!.isConnected &&
      _connection!.activeFamily.isZoom6E &&
      !_connection!.isMidiTransferActive;

  ZemPedalTarget? get _compatibilityTargetPedal {
    final conn = _connection;
    if (conn != null && conn.isConnected) {
      final byConnected = ZemPedalTarget.fromDeviceFamily(conn.activeFamily);
      if (byConnected != null) return byConnected;
    }
    if (widget.connectedDeviceFamily != null) {
      final byParam = ZemPedalTarget.fromDeviceFamily(
        widget.connectedDeviceFamily!,
      );
      if (byParam != null) return byParam;
    }
    return ZemPedalTarget.fromHglTarget(_selectedTarget);
  }

  @override
  void initState() {
    super.initState();
    _selectedTarget = HglArchiveBrowserDialog.resolveInitialTarget(
      initialTarget: widget.initialTarget,
      connectedDeviceFamily: widget.connectedDeviceFamily,
    );
    _zemDatabase =
        widget.zemDatabase ??
        widget.archiveClient?.zemDatabase ??
        EffectCatalogRegistry.zemDatabase;

    if (widget.archiveClient != null) {
      _client = widget.archiveClient!;
      _ownsClient = false;
    } else {
      final effectiveRepo =
          widget.repository ??
          widget.editorController?.customEffectRepository ??
          ((const bool.fromEnvironment('FLUTTER_TEST') ||
                  Platform.environment.containsKey('FLUTTER_TEST'))
              ? InMemoryCustomEffectRepository()
              : null);
      if (effectiveRepo != null) {
        _client = HglArchiveClient(
          customEffectRepository: effectiveRepo,
          zemDatabase: _zemDatabase,
          diagnosticsLog: widget.editorController?.diagnosticsLog,
        );
      } else {
        _client = HglArchiveClient.forPlatformStorage(
          zemDatabase: _zemDatabase,
          diagnosticsLog: widget.editorController?.diagnosticsLog,
        );
      }
      _ownsClient = true;
    }

    if (_activeZemDatabase == null) {
      _loadZemDatabase();
    }

    _loadCatalog();
  }

  Future<void> _loadZemDatabase() async {
    try {
      final loaded = await ZemEffectDatabase.loadFromAsset();
      if (!mounted) return;
      setState(() {
        _zemDatabase ??= loaded;
        if (_catalog != null) {
          _catalog = HglArchiveClient.enrichCatalogWithZem(
            _catalog!,
            _activeZemDatabase,
          );
        }
      });
    } catch (_) {
      // Gracefully degrade when asset bundle is unavailable in minimal test harnesses.
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }

  CustomEffectRepository get _effectiveRepository =>
      widget.repository ?? _client.customEffectRepository;

  Future<void> _refreshCacheStatus() async {
    Map<String, HglLocalCacheStatus> statusMap;
    Set<String> stems;

    if (identical(_effectiveRepository, _client.customEffectRepository)) {
      statusMap = await _client.getCachedEffectStatus();
      stems = {
        for (final entry in statusMap.entries)
          if (entry.value.hasZd2Binary) entry.key,
      };
    } else {
      // Support distinct injected repository override alongside archiveClient.
      final tempClient = HglArchiveClient(
        baseUri: _client.baseUri,
        customEffectRepository: _effectiveRepository,
      );
      try {
        statusMap = await tempClient.getCachedEffectStatus();
        stems = {
          for (final entry in statusMap.entries)
            if (entry.value.hasZd2Binary) entry.key,
        };
      } finally {
        tempClient.close();
      }
    }

    if (!mounted) return;
    setState(() {
      _cacheStatusByStem = statusMap;
      _cachedStems = Set<String>.unmodifiable(stems);
    });
  }

  int _missingFullNameCount(HglCatalog? catalog) {
    if (catalog == null) return 0;
    return catalog.entries.where((e) => !e.hasDisplayName).length;
  }

  Future<HglCatalog> _enrichWithEffectiveRepository(HglCatalog catalog) async {
    if (identical(_effectiveRepository, _client.customEffectRepository)) {
      return catalog;
    }
    final tempClient = HglArchiveClient(
      baseUri: _client.baseUri,
      customEffectRepository: _effectiveRepository,
      metadataCache: _client.metadataCache,
      zemDatabase: _activeZemDatabase,
    );
    try {
      final localMeta = await tempClient.resolveLocalMetadata(
        catalog.target,
        catalog.entries,
        zemDatabase: _activeZemDatabase,
      );
      if (localMeta.isEmpty) {
        return HglArchiveClient.enrichCatalogWithZem(
          catalog,
          _activeZemDatabase,
        );
      }
      final updated = [
        for (final entry in catalog.entries)
          HglArchiveClient.applyMetadataToEntry(
            entry,
            localMeta[entry.normalizedStem],
          ),
      ];
      return HglArchiveClient.enrichCatalogWithZem(
        HglCatalog(
          target: catalog.target,
          entries: updated,
          sourceUri: catalog.sourceUri,
          fetchedAt: catalog.fetchedAt,
        ),
        _activeZemDatabase,
      );
    } finally {
      tempClient.close();
    }
  }

  void _updateCatalogEntryInMemory(HglCatalogEntry updatedEntry) {
    final current = _catalog;
    if (current == null) return;
    final normStem = updatedEntry.normalizedStem;
    bool changed = false;
    final nextEntries = [
      for (final item in current.entries)
        if (item.normalizedStem == normStem && item != updatedEntry)
          (() {
            changed = true;
            return updatedEntry;
          })()
        else
          item,
    ];
    if (!changed) return;
    _catalog = HglCatalog(
      target: current.target,
      entries: nextEntries,
      sourceUri: current.sourceUri,
      fetchedAt: current.fetchedAt,
    );
  }

  Future<void> _loadCatalog() async {
    final target = _selectedTarget;
    final token = ++_catalogRequestToken;

    setState(() {
      _isLoadingCatalog = true;
      _catalogError = null;
      _isFetchingMetadata = false;
      _isForceRefreshingMetadata = false;
      _metadataFetchCompleted = 0;
      _metadataFetchTotal = 0;
    });

    try {
      final fetched = await _client.fetchCatalog(
        target,
        zemDatabase: _activeZemDatabase,
      );
      final enriched = HglArchiveClient.enrichCatalogWithZem(
        await _enrichWithEffectiveRepository(fetched),
        _activeZemDatabase,
      );
      await _refreshCacheStatus();
      if (!mounted || token != _catalogRequestToken) return;
      setState(() {
        _catalog = enriched;
        _catalogError = null;
        _isLoadingCatalog = false;
      });
    } catch (e) {
      await _refreshCacheStatus();
      if (!mounted || token != _catalogRequestToken) return;
      setState(() {
        _catalog = null;
        _catalogError = e;
        _isLoadingCatalog = false;
      });
    }
  }

  void _selectTarget(HglArchiveTarget target) {
    if (_isBusyAction || target == _selectedTarget) return;
    setState(() {
      _selectedTarget = target;
      _selectedStems.clear();
      _downloadSummaryMessage = null;
      _downloadOutcomes = const [];
      _isForceRefreshingMetadata = false;
    });
    _loadCatalog();
  }

  Future<void> _fetchNames({required bool forceRefresh}) async {
    final catalog = _catalog;
    if (_isBusyAction || _isLoadingCatalog || catalog == null) return;
    if (catalog.entries.isEmpty) return;

    final missingCount = _missingFullNameCount(catalog);
    if (!forceRefresh && missingCount == 0) return;

    final expectedTotal = forceRefresh ? catalog.entries.length : missingCount;
    final target = _selectedTarget;
    final token = _catalogRequestToken;

    setState(() {
      _isFetchingMetadata = true;
      _isForceRefreshingMetadata = forceRefresh;
      _metadataFetchCompleted = 0;
      _metadataFetchTotal = expectedTotal;
    });

    try {
      final resolvedMap = await _client.fetchMissingMetadata(
        target,
        catalog.entries,
        forceRefresh: forceRefresh,
        onProgress: (completed, total) {
          if (!mounted || token != _catalogRequestToken) return;
          setState(() {
            _metadataFetchCompleted = completed;
            _metadataFetchTotal = total;
          });
        },
      );

      if (!mounted || token != _catalogRequestToken) return;
      final latestCatalog = _catalog ?? catalog;
      final updatedEntries = [
        for (final entry in latestCatalog.entries)
          HglArchiveClient.applyMetadataToEntry(
            entry,
            resolvedMap[entry.normalizedStem],
            overwrite: forceRefresh,
          ),
      ];
      setState(() {
        _catalog = HglCatalog(
          target: latestCatalog.target,
          entries: updatedEntries,
          sourceUri: latestCatalog.sourceUri,
          fetchedAt: latestCatalog.fetchedAt,
        );
        _isFetchingMetadata = false;
        _isForceRefreshingMetadata = false;
      });
    } catch (_) {
      if (!mounted || token != _catalogRequestToken) return;
      setState(() {
        _isFetchingMetadata = false;
        _isForceRefreshingMetadata = false;
      });
    }
  }

  bool _isEntryCached(HglCatalogEntry entry) =>
      _cachedStems.contains(entry.normalizedStem);

  ZemEffectVariant? _resolveZemVariant(HglCatalogEntry entry) =>
      HglArchiveClient.resolveZemVariantForEntry(
        _activeZemDatabase,
        _selectedTarget,
        entry,
      );

  bool _isEntryZemIncompatible(HglCatalogEntry entry) {
    final variant = _resolveZemVariant(entry);
    final pedal = _compatibilityTargetPedal;
    if (variant == null || pedal == null) return false;
    return variant.compatibilityFor(pedal) ==
            ZemCompatibilityFlag.incompatible ||
        variant.isUnavailableByPriorityFor(pedal);
  }

  List<HglCatalogEntry> _filteredEntries() {
    final catalog = _catalog;
    if (catalog == null) return const [];

    final query = _searchQuery.trim().toLowerCase();
    final result = <HglCatalogEntry>[];

    for (final entry in catalog.entries) {
      if (_hideIncompatible && _isEntryZemIncompatible(entry)) {
        continue;
      }

      if (query.isNotEmpty) {
        final matchesStem = entry.stem.toLowerCase().contains(query);
        final matchesDisplayName =
            entry.displayName?.toLowerCase().contains(query) ?? false;
        final matchesDescription =
            entry.description?.toLowerCase().contains(query) ?? false;
        final matchesCategory =
            entry.category?.toLowerCase().contains(query) ?? false;
        if (!matchesStem &&
            !matchesDisplayName &&
            !matchesDescription &&
            !matchesCategory) {
          continue;
        }
      }

      final cached = _isEntryCached(entry);
      switch (_statusFilter) {
        case HglArchiveStatusFilter.all:
          break;
        case HglArchiveStatusFilter.available:
          if (cached) continue;
        case HglArchiveStatusFilter.cached:
          if (!cached) continue;
      }

      result.add(entry);
    }

    return result;
  }

  void _toggleEntrySelection(HglCatalogEntry entry) {
    if (_isBusyAction) return;
    final key = entry.normalizedStem;
    setState(() {
      if (_selectedStems.contains(key)) {
        _selectedStems.remove(key);
      } else {
        _selectedStems.add(key);
      }
    });
  }

  void _toggleSelectAllVisible(List<HglCatalogEntry> visibleEntries) {
    if (_isBusyAction || visibleEntries.isEmpty) return;
    final visibleKeys = visibleEntries.map((e) => e.normalizedStem).toList();
    final allVisibleSelected = visibleKeys.every(_selectedStems.contains);
    setState(() {
      if (allVisibleSelected) {
        _selectedStems.removeAll(visibleKeys);
      } else {
        _selectedStems.addAll(visibleKeys);
      }
    });
  }

  Future<void> _registerDownloadedEffect(
    HglEffectDownloadResult result,
  ) async {
    // Mirror persistence into _effectiveRepository if caller injected a distinct
    // repository instance separate from archiveClient.customEffectRepository.
    if (!identical(_effectiveRepository, _client.customEffectRepository)) {
      await _effectiveRepository.upsert(
        result.savedEntry,
        rawBytes: result.zd2Bytes,
        zicBytes: result.zicBytes,
      );
    }

    EffectCatalogRegistry.registerCustomEffect(
      result.savedEntry.toEffectDefinition(),
      generation: result.savedEntry.generation,
      groupByte: result.savedEntry.groupByte > 0
          ? result.savedEntry.groupByte
          : null,
    );
    widget.editorController?.refreshEffectDefinitionsFromCatalog();
  }

  Future<void> _downloadSingle(HglCatalogEntry entry) async {
    if (_isBusyAction) return;
    final target = _selectedTarget;

    setState(() {
      _isDownloading = true;
      _activeDownloadingStem = entry.normalizedStem;
      _batchCurrentIndex = 0;
      _batchTotalCount = 0;
      _batchCurrentLabel = null;
      _downloadSummaryMessage = null;
      _downloadOutcomes = const [];
    });

    try {
      final result = await _client.downloadEffect(target: target, entry: entry);
      await _registerDownloadedEffect(result);
      _totalDownloadedCount++;
      widget.onEffectsDownloaded?.call();
      await _refreshCacheStatus();

      if (!mounted) return;
      final iconSuffix = result.hasZic && result.zicFileName != null
          ? ' + ${result.zicFileName}'
          : (result.savedEntry.hasZic
                ? ' (preserved ${result.savedEntry.zicFilename ?? '.ZIC'})'
                : ' (no .ZIC icon)');
      final resolvedTitle = result.catalogEntry.hasDisplayName
          ? result.catalogEntry.displayName!.trim()
          : result.parsedEffect.name;
      setState(() {
        _updateCatalogEntryInMemory(result.catalogEntry);
        _isDownloading = false;
        _activeDownloadingStem = null;
        _selectedStems.remove(entry.normalizedStem);
        _downloadSummaryMessage =
            'Downloaded ${result.zd2FileName}$iconSuffix → "$resolvedTitle"';
        _downloadOutcomes = const [];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _activeDownloadingStem = null;
        _downloadSummaryMessage = null;
        _downloadOutcomes = [
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: false,
            message: _formatErrorMessage(e),
          ),
        ];
      });
    }
  }

  Future<void> _downloadSelected() async {
    final catalog = _catalog;
    if (_isBusyAction || catalog == null || _selectedStems.isEmpty) return;

    final target = _selectedTarget;
    final selectedEntries = catalog.entries
        .where((e) => _selectedStems.contains(e.normalizedStem))
        .toList();
    if (selectedEntries.isEmpty) return;

    setState(() {
      _isDownloading = true;
      _batchCurrentIndex = 1;
      _batchTotalCount = selectedEntries.length;
      _batchCurrentLabel = selectedEntries.first.label;
      _activeDownloadingStem = selectedEntries.first.normalizedStem;
      _downloadSummaryMessage = null;
      _downloadOutcomes = const [];
    });

    final outcomes = <_HglDownloadItemOutcome>[];
    int succeededCount = 0;
    int pairedIconCount = 0;

    for (int i = 0; i < selectedEntries.length; i++) {
      final entry = selectedEntries[i];
      if (mounted) {
        setState(() {
          _batchCurrentIndex = i + 1;
          _batchTotalCount = selectedEntries.length;
          _batchCurrentLabel = entry.label;
          _activeDownloadingStem = entry.normalizedStem;
        });
      }

      try {
        final result = await _client.downloadEffect(
          target: target,
          entry: entry,
        );
        await _registerDownloadedEffect(result);
        succeededCount++;
        if (result.hasZic || result.savedEntry.hasZic) {
          pairedIconCount++;
        }
        outcomes.add(
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: true,
            message: result.hasZic && result.zicFileName != null
                ? 'Saved ${result.zd2FileName} + ${result.zicFileName}'
                : 'Saved ${result.zd2FileName}',
          ),
        );
        if (mounted) {
          _updateCatalogEntryInMemory(result.catalogEntry);
          _selectedStems.remove(entry.normalizedStem);
        }
        await _refreshCacheStatus();
      } catch (e) {
        outcomes.add(
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: false,
            message: _formatErrorMessage(e),
          ),
        );
      }
    }

    if (succeededCount > 0) {
      _totalDownloadedCount += succeededCount;
      widget.onEffectsDownloaded?.call();
    }

    if (!mounted) return;
    final failedCount = outcomes.length - succeededCount;
    final String summary;
    if (failedCount == 0) {
      final effectWord = succeededCount == 1 ? 'effect' : 'effects';
      final iconPart = pairedIconCount > 0
          ? ' ($pairedIconCount .ZIC ${pairedIconCount == 1 ? 'icon' : 'icons'} paired)'
          : '';
      summary = 'Downloaded $succeededCount $effectWord$iconPart.';
    } else {
      summary =
          'Downloaded $succeededCount of ${outcomes.length} selected effects ($failedCount failed).';
    }

    setState(() {
      _isDownloading = false;
      _activeDownloadingStem = null;
      _batchCurrentIndex = 0;
      _batchTotalCount = 0;
      _batchCurrentLabel = null;
      _downloadSummaryMessage = summary;
      _downloadOutcomes = outcomes;
    });
  }

  Future<void> _installEntryToPedal(HglCatalogEntry entry) async {
    final connection = _connection;
    if (_isBusyAction ||
        connection == null ||
        !connection.isConnected ||
        !connection.activeFamily.isZoom6E) {
      return;
    }

    final normStem = entry.normalizedStem;
    final target = _selectedTarget;
    final cacheStatus = _cacheStatusByStem[normStem];

    Uint8List? zd2Bytes;
    Uint8List? zicBytes;
    String zd2FileName = entry.zd2FileName.toUpperCase();

    setState(() {
      _isInstallingToPedal = true;
      _activeInstallingStem = normStem;
      _downloadSummaryMessage = null;
      _downloadOutcomes = const [];
    });

    try {
      if (cacheStatus != null && cacheStatus.hasZd2Binary) {
        zd2Bytes = await _effectiveRepository.loadBinary(
          cacheStatus.entry.effectId,
          generationTag: cacheStatus.entry.generationTag,
        );
        zicBytes = await _effectiveRepository.loadZic(
          cacheStatus.entry.effectId,
          generationTag: cacheStatus.entry.generationTag,
        );
        final cachedSrc = cacheStatus.entry.sourceFilename?.trim();
        if (cachedSrc != null && cachedSrc.isNotEmpty) {
          zd2FileName = cachedSrc.toUpperCase();
        }
      }

      if (zd2Bytes == null || zd2Bytes.isEmpty) {
        final downloadResult = await _client.downloadEffect(
          target: target,
          entry: entry,
        );
        await _registerDownloadedEffect(downloadResult);
        _totalDownloadedCount++;
        widget.onEffectsDownloaded?.call();
        await _refreshCacheStatus();
        if (mounted) {
          _updateCatalogEntryInMemory(downloadResult.catalogEntry);
        }
        zd2Bytes = downloadResult.zd2Bytes;
        zicBytes = downloadResult.zicBytes;
        zd2FileName = downloadResult.zd2FileName.toUpperCase();
      }

      final normalizedFilename = zd2FileName.trim().toUpperCase();
      final parsed = Zd2Parser.parse(
        zd2Bytes,
        sourceFilename: normalizedFilename,
      );

      if (!mounted) return;
      // Stop the background row spinner while awaiting user confirmation so the
      // UI settles cleanly while the modal dialog is open.
      setState(() {
        _isInstallingToPedal = false;
        _activeInstallingStem = null;
      });

      final confirmation = await showZd2InstallConfirmationDialog(
        context: context,
        normalizedFilename: normalizedFilename,
        parsed: parsed,
        zd2Bytes: zd2Bytes,
        zicBytes: zicBytes,
        activeFamily: connection.activeFamily,
        installedFlstEntries: connection.installedFlstEntries,
        flashStorageInfo: connection.flashStorageInfo,
        zemDatabase: _activeZemDatabase,
      );

      if (confirmation == null || !mounted) {
        return;
      }

      setState(() {
        _isInstallingToPedal = true;
        _activeInstallingStem = normStem;
      });

      final installResult = await connection.installEffectOnPedal(
        filename: normalizedFilename,
        zd2Bytes: zd2Bytes,
        zicBytes: zicBytes,
        allowOverwrite: confirmation.isExactOverwrite,
        remapCategoryToDevice: confirmation.remapCategoryToDevice,
        zemDatabase: _activeZemDatabase,
        remapPlan: confirmation.plan,
        allowIncompatibleOverride: confirmation.allowIncompatibleOverride,
      );
      widget.onEffectsDownloaded?.call();
      await _refreshCacheStatus();

      if (!mounted) return;
      final iconSuffix = installResult.zicFilename != null
          ? ' + ${installResult.zicFilename}'
          : '';
      final patchDetails = <String>[];
      if (installResult.wasTargetMaskPatched &&
          installResult.targetMask != null) {
        final target0xC = FlstSeqParser.formatEffectId(
          ZemEffectDatabase.byteSwap32(installResult.targetMask!),
        );
        patchDetails.add('0x0C → $target0xC');
      }
      if (installResult.wasCategoryRemapped &&
          installResult.targetCategoryName != null &&
          installResult.targetGroupByte != null) {
        patchDetails.add(
          '${installResult.targetCategoryName} '
          '(${ZoomDeviceCategory.formatGroupByte(installResult.targetGroupByte!)})',
        );
      }
      if (installResult.wasEffectIdPatched &&
          installResult.targetEffectId != null) {
        final targetHex = FlstSeqParser.formatEffectId(
          installResult.targetEffectId!,
        );
        patchDetails.add(
          installResult.collisionResolvedWithAltIndex
              ? 'Alt ID $targetHex (collision avoided)'
              : 'ID $targetHex',
        );
      }
      final patchSuffix = patchDetails.isNotEmpty
          ? ' [${patchDetails.join(', ')}]'
          : '';
      setState(() {
        _isInstallingToPedal = false;
        _activeInstallingStem = null;
        _downloadSummaryMessage =
            '${installResult.wasOverwrite ? 'Overwrote' : 'Installed'} '
            '"${installResult.parsedEffect.name}" '
            '(${installResult.filename}$iconSuffix) on pedal$patchSuffix.';
        _downloadOutcomes = const [];
      });
    } on ZoomEffectSafetyException catch (e) {
      if (!mounted) return;
      setState(() {
        _isInstallingToPedal = false;
        _activeInstallingStem = null;
        _downloadSummaryMessage = null;
        _downloadOutcomes = [
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: false,
            message: e.message,
          ),
        ];
      });
    } on ZoomFileTransferException catch (e) {
      if (!mounted) return;
      setState(() {
        _isInstallingToPedal = false;
        _activeInstallingStem = null;
        _downloadSummaryMessage = null;
        _downloadOutcomes = [
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: false,
            message: e.message,
          ),
        ];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isInstallingToPedal = false;
        _activeInstallingStem = null;
        _downloadSummaryMessage = null;
        _downloadOutcomes = [
          _HglDownloadItemOutcome(
            stem: entry.stem,
            success: false,
            message: _formatErrorMessage(e),
          ),
        ];
      });
    }
  }

  static String _formatErrorTitle(Object error) {
    if (error is HglArchiveException) {
      return switch (error.kind) {
        HglArchiveErrorKind.networkUnreachable =>
          'Unable to Reach Zoom Archive',
        HglArchiveErrorKind.httpError =>
          error.statusCode != null
              ? 'Archive Server Error (HTTP ${error.statusCode})'
              : 'Archive Server Error',
        HglArchiveErrorKind.invalidCatalog => 'Invalid Archive Catalog',
        HglArchiveErrorKind.corruptZip => 'Corrupt Archive File',
        HglArchiveErrorKind.invalidZd2 => 'Invalid .ZD2 Effect Binary',
        HglArchiveErrorKind.storageError => 'Local Storage Write Failed',
      };
    }
    return 'Failed to Load Archive Catalog';
  }

  static String _formatErrorMessage(Object error) {
    if (error is HglArchiveException) {
      return switch (error.kind) {
        HglArchiveErrorKind.networkUnreachable =>
          'Network unreachable — ${error.message}',
        HglArchiveErrorKind.httpError => error.message,
        HglArchiveErrorKind.invalidCatalog => error.message,
        HglArchiveErrorKind.corruptZip => error.message,
        HglArchiveErrorKind.invalidZd2 => error.message,
        HglArchiveErrorKind.storageError => error.message,
      };
    }
    return '$error';
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isCompact = mediaSize.width < 600;
    final isShort = mediaSize.height < 540;
    final dialogWidth = math.min(680.0, math.max(260.0, mediaSize.width - 28));

    final visibleEntries = _filteredEntries();
    final totalCatalogCount = _catalog?.entries.length ?? 0;
    final cachedInCatalogCount =
        _catalog?.entries.where(_isEntryCached).length ?? 0;
    final allVisibleSelected =
        visibleEntries.isNotEmpty &&
        visibleEntries.every((e) => _selectedStems.contains(e.normalizedStem));

    return AlertDialog(
      key: const Key('hgl_archive_browser_dialog'),
      backgroundColor: StudioTheme.surfaceElevated,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 28,
        vertical: isShort ? 8 : 14,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: StudioTheme.surfaceBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      actionsPadding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      title: Row(
        children: [
          const Icon(
            Icons.cloud_download_outlined,
            size: 20,
            color: StudioTheme.colorModulation,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Zoom Handy Guitar Lab Archive',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          if (_catalog != null && !isCompact)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(
                '${visibleEntries.length}/$totalCatalogCount • $cachedInCatalogCount cached',
                key: const Key('hgl_catalog_counts_summary'),
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          if (isCompact)
            IconButton(
              key: const Key('hgl_legend_button'),
              icon: const Icon(
                Icons.help_outline,
                size: 18,
                color: StudioTheme.colorPrimaryAction,
              ),
              tooltip: 'Custom Effects & ZEM Legend',
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              onPressed: () => showZemLegendDialog(context),
            )
          else
            Tooltip(
              message: 'Open Custom Effects & ZEM Legend',
              child: OutlinedButton.icon(
                key: const Key('hgl_legend_button'),
                icon: const Icon(Icons.help_outline, size: 14),
                label: const Text('Legend'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: StudioTheme.colorPrimaryAction,
                  side: BorderSide(
                    color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.65),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: () => showZemLegendDialog(context),
              ),
            ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('hgl_refresh_catalog_button'),
            icon: _isLoadingCatalog
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: StudioTheme.colorModulation,
                    ),
                  )
                : const Icon(Icons.refresh, size: 18),
            tooltip: 'Refresh Catalog',
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: (_isLoadingCatalog || _isBusyAction)
                ? null
                : _loadCatalog,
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
              // 1. Pedal Model Selector
              _buildTargetSelector(),
              const Padding(
                padding: EdgeInsets.only(top: 3),
                child: Text(
                  '.ZD2 = effect module • .ZIC = LCD icon • See ? Legend for ZEM badges',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: Colors.white60),
                ),
              ),
              if (_selectedTarget == HglArchiveTarget.ms80irPlus) ...[
                const SizedBox(height: 6),
                _buildMs80IrHelperNote(),
              ],
              const SizedBox(height: 8),

              // 2. Search Input
              _buildSearchField(),
              const SizedBox(height: 6),

              // 3. Status Filter Chips + Metadata Fetch & Batch Selection Controls
              _buildFilterAndBatchBar(
                visibleEntries: visibleEntries,
                allVisibleSelected: allVisibleSelected,
              ),

              // 4A. Metadata Fetch Progress Banner
              if (_isFetchingMetadata) ...[
                const SizedBox(height: 6),
                _buildMetadataProgressBanner(),
              ],

              // 4B. Sequential Batch Download Progress Banner
              if (_isDownloading && _batchTotalCount > 0) ...[
                const SizedBox(height: 6),
                _buildBatchProgressBanner(),
              ],

              // 5. Download Summary & Per-Item Error/Success Outcomes
              if (_downloadSummaryMessage != null ||
                  _downloadOutcomes.isNotEmpty) ...[
                const SizedBox(height: 6),
                _buildDownloadOutcomesBanner(),
              ],

              const SizedBox(height: 8),
              const Divider(color: StudioTheme.surfaceBorder, height: 1),
              const SizedBox(height: 8),

              // 6. Catalog Body (Loading / Error / Empty / Scrollable List)
              _buildCatalogBody(
                visibleEntries: visibleEntries,
                isShort: isShort,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('hgl_browser_close_button'),
          onPressed: () => Navigator.of(context).pop(_totalDownloadedCount),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildTargetSelector() {
    return Container(
      key: const Key('hgl_target_selector'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Padding(
            padding: EdgeInsets.only(right: 2),
            child: Text(
              'Model:',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
            ),
          ),
          for (final target in HglArchiveTarget.presets)
            ChoiceChip(
              key: Key('hgl_target_chip_${target.id}'),
              label: Text(
                target.displayName,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: _selectedTarget == target
                      ? FontWeight.bold
                      : FontWeight.w500,
                ),
              ),
              selected: _selectedTarget == target,
              visualDensity: VisualDensity.compact,
              onSelected: _isBusyAction ? null : (_) => _selectTarget(target),
            ),
        ],
      ),
    );
  }

  Widget _buildMs80IrHelperNote() {
    return Container(
      key: const Key('hgl_ms80ir_helper_note'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: StudioTheme.colorModulation.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 14,
            color: StudioTheme.colorModulation.withValues(alpha: 0.85),
          ),
          const SizedBox(width: 6),
          const Expanded(
            child: Text(
              'Note: MS-80IR+ amp/cab models require .ZIR files (not yet supported), '
              'while its delays, reverbs, and EQs work as standard .ZD2 effects.',
              style: TextStyle(fontSize: 11, color: Colors.white70, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      key: const Key('hgl_search_input'),
      controller: _searchController,
      style: const TextStyle(fontSize: 12, color: Colors.white),
      decoration: InputDecoration(
        hintText: 'Search by name, stem, or description...',
        hintStyle: const TextStyle(fontSize: 12, color: Colors.grey),
        prefixIcon: const Icon(Icons.search, size: 16, color: Colors.grey),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                key: const Key('hgl_search_clear_button'),
                icon: const Icon(Icons.clear, size: 15),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
        isDense: true,
        filled: true,
        fillColor: StudioTheme.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
        ),
      ),
      onChanged: (value) => setState(() => _searchQuery = value),
    );
  }

  Widget _buildFilterAndBatchBar({
    required List<HglCatalogEntry> visibleEntries,
    required bool allVisibleSelected,
  }) {
    final selectedCount = _selectedStems.length;
    final canBatchDownload =
        selectedCount > 0 && !_isBusyAction && !_isLoadingCatalog;
    final totalCatalogEntries = _catalog?.entries.length ?? 0;
    final hasCatalogEntries = totalCatalogEntries > 0;
    final missingNameCount = _missingFullNameCount(_catalog);
    final isRefreshMode = missingNameCount == 0;
    final showFetchNamesButton = hasCatalogEntries && !_isLoadingCatalog;
    final canFetchMetadata =
        hasCatalogEntries && !_isBusyAction && !_isLoadingCatalog;
    final fetchButtonLabel = _isFetchingMetadata
        ? (_isForceRefreshingMetadata ? 'Refresh Names' : 'Fetch Full Names')
        : (isRefreshMode ? 'Refresh Names' : 'Fetch Full Names');

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final filter in HglArchiveStatusFilter.values)
              ChoiceChip(
                key: Key('hgl_filter_${filter.name}'),
                label: Text(filter.label, style: const TextStyle(fontSize: 11)),
                selected: _statusFilter == filter,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _statusFilter = filter),
              ),
            if (_activeZemDatabase != null)
              FilterChip(
                key: const Key('hgl_filter_hide_incompatible'),
                label: const Text(
                  'Hide incompatible (n)',
                  style: TextStyle(fontSize: 11),
                ),
                selected: _hideIncompatible,
                visualDensity: VisualDensity.compact,
                onSelected: (value) =>
                    setState(() => _hideIncompatible = value),
              ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (showFetchNamesButton)
              Tooltip(
                message: _isFetchingMetadata
                    ? 'Fetching full names and descriptions from .ZD2 headers...'
                    : (isRefreshMode
                          ? 'Re-fetch full names & descriptions from .ZD2 headers for all $totalCatalogEntries effects'
                          : 'Fetch full names & descriptions for $missingNameCount unresolved effects'),
                child: OutlinedButton.icon(
                  key: const Key('hgl_fetch_metadata_button'),
                  icon: _isFetchingMetadata
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: StudioTheme.colorModulation,
                          ),
                        )
                      : Icon(
                          isRefreshMode ? Icons.refresh : Icons.auto_fix_high,
                          size: 14,
                        ),
                  label: Text(fetchButtonLabel),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: StudioTheme.colorModulation,
                    side: BorderSide(
                      color: canFetchMetadata
                          ? StudioTheme.colorModulation
                          : StudioTheme.surfaceBorder,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: canFetchMetadata
                      ? () => _fetchNames(forceRefresh: isRefreshMode)
                      : null,
                ),
              ),
            if (visibleEntries.isNotEmpty)
              TextButton(
                key: const Key('hgl_select_all_visible_button'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _isBusyAction
                    ? null
                    : () => _toggleSelectAllVisible(visibleEntries),
                child: Text(
                  allVisibleSelected ? 'Clear Visible' : 'Select All',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: StudioTheme.colorModulation,
                  ),
                ),
              ),
            ElevatedButton.icon(
              key: const Key('hgl_download_selected_button'),
              icon: const Icon(Icons.download, size: 15),
              label: Text('Download Selected ($selectedCount)'),
              style: ElevatedButton.styleFrom(
                backgroundColor: StudioTheme.colorCustom,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: canBatchDownload ? _downloadSelected : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetadataProgressBanner() {
    final fraction = _metadataFetchTotal > 0
        ? (_metadataFetchCompleted / _metadataFetchTotal).clamp(0.0, 1.0)
        : null;

    return Container(
      key: const Key('hgl_metadata_progress_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.colorModulation.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: StudioTheme.colorModulation.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: StudioTheme.colorModulation,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Fetching names $_metadataFetchCompleted of $_metadataFetchTotal...',
                  key: const Key('hgl_metadata_progress_text'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: StudioTheme.colorModulation,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              key: const Key('hgl_metadata_progress_bar'),
              value: fraction,
              minHeight: 5,
              backgroundColor: StudioTheme.surface,
              color: StudioTheme.colorModulation,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchProgressBanner() {
    final labelSuffix = _batchCurrentLabel != null
        ? ' (${_batchCurrentLabel!})'
        : '';
    final fraction = _batchTotalCount > 0
        ? (_batchCurrentIndex - 1) / _batchTotalCount
        : null;

    return Container(
      key: const Key('hgl_batch_progress_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: StudioTheme.colorCustom.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: StudioTheme.colorCustom.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: StudioTheme.colorCustom,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Downloading $_batchCurrentIndex of $_batchTotalCount...$labelSuffix',
                  key: const Key('hgl_batch_progress_text'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: StudioTheme.colorCustom,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              key: const Key('hgl_batch_progress_bar'),
              value: fraction,
              minHeight: 5,
              backgroundColor: StudioTheme.surface,
              color: StudioTheme.colorCustom,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadOutcomesBanner() {
    final summary = _downloadSummaryMessage;
    final hasFailures = _downloadOutcomes.any((o) => !o.success);
    final headerColor = hasFailures
        ? StudioTheme.colorDirty
        : StudioTheme.colorConnected;

    return Container(
      key: const Key('hgl_download_outcomes_banner'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary != null)
            Padding(
              padding: EdgeInsets.only(
                bottom: _downloadOutcomes.isNotEmpty ? 4 : 0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    hasFailures
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_outline,
                    size: 15,
                    color: headerColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      summary,
                      key: const Key('hgl_download_summary_text'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: headerColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_downloadOutcomes.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 96),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final outcome in _downloadOutcomes)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          key: Key('hgl_outcome_${outcome.stem.toUpperCase()}'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              outcome.success
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                              size: 14,
                              color: outcome.success
                                  ? StudioTheme.colorConnected
                                  : StudioTheme.colorDisconnected,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${outcome.stem}: ${outcome.message}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: outcome.success
                                      ? Colors.white70
                                      : StudioTheme.colorDisconnected,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCatalogBody({
    required List<HglCatalogEntry> visibleEntries,
    required bool isShort,
  }) {
    if (_isLoadingCatalog) {
      return Container(
        key: const Key('hgl_catalog_loading_state'),
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 14),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: StudioTheme.colorModulation,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Loading ${_selectedTarget.displayName} archive catalog...',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
      );
    }

    if (_catalogError != null) {
      final err = _catalogError!;
      return Container(
        key: const Key('hgl_catalog_error_state'),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: StudioTheme.colorDisconnected.withValues(alpha: 0.65),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off,
              size: 26,
              color: StudioTheme.colorDisconnected,
            ),
            const SizedBox(height: 6),
            Text(
              _formatErrorTitle(err),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _formatErrorMessage(err),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11.5, color: Colors.white70),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('hgl_catalog_retry_button'),
              icon: const Icon(Icons.refresh, size: 15),
              label: const Text('Retry'),
              style: OutlinedButton.styleFrom(
                foregroundColor: StudioTheme.colorModulation,
                side: const BorderSide(color: StudioTheme.colorModulation),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: _isDownloading ? null : _loadCatalog,
            ),
          ],
        ),
      );
    }

    if ((_catalog?.entries ?? const []).isEmpty) {
      return Container(
        key: const Key('hgl_catalog_empty_state'),
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 14),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: Text(
          'No effects listed in ${_selectedTarget.displayName} catalog.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
    }

    if (visibleEntries.isEmpty) {
      return Container(
        key: const Key('hgl_catalog_empty_filter_state'),
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 14),
        decoration: BoxDecoration(
          color: StudioTheme.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: const Text(
          'No archive effects match the current search or status filter.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: isShort ? 160 : 225),
      child: ListView.separated(
        key: const Key('hgl_catalog_list'),
        shrinkWrap: true,
        itemCount: visibleEntries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) => _buildCatalogRow(visibleEntries[index]),
      ),
    );
  }

  Widget _buildCatalogRow(HglCatalogEntry entry) {
    final normStem = entry.normalizedStem;
    final cacheStatus = _cacheStatusByStem[normStem];
    final isCached = _isEntryCached(entry);
    final hasPairedZic = cacheStatus?.hasZicIcon ?? false;
    final isSelected = _selectedStems.contains(normStem);
    final isRowDownloading = _activeDownloadingStem == normStem;
    final isRowInstalling = _activeInstallingStem == normStem;

    final zemVariant = _resolveZemVariant(entry);
    final compatTargetPedal = _compatibilityTargetPedal;
    final zemCompat = (zemVariant != null && compatTargetPedal != null)
        ? zemVariant.compatibilityFor(compatTargetPedal)
        : ZemCompatibilityFlag.unknown;
    final zemPriority = (zemVariant != null && compatTargetPedal != null)
        ? zemVariant.priorityFor(compatTargetPedal)
        : null;
    final showZemCompatBadge =
        zemVariant != null &&
        compatTargetPedal != null &&
        (zemCompat != ZemCompatibilityFlag.unknown ||
            zemPriority == ZemEffectVariant.unavailablePriority);

    final accentColor = entry.category != null && entry.category!.isNotEmpty
        ? StudioTheme.getCategoryColor(entry.category!)
        : (isCached ? StudioTheme.colorCustom : StudioTheme.colorBypass);

    final metaParts = <String>[
      entry.zd2FileName,
      if (entry.category != null && entry.category!.isNotEmpty) entry.category!,
      if (entry.version != null && entry.version!.isNotEmpty)
        entry.version!.toLowerCase().startsWith('v')
            ? entry.version!
            : 'v${entry.version!}',
      if (cacheStatus != null) cacheStatus.entry.effectId,
    ];

    return Container(
      key: Key('hgl_entry_row_$normStem'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSelected
              ? StudioTheme.colorCustom.withValues(alpha: 0.7)
              : StudioTheme.surfaceBorder,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Checkbox(
            key: Key('hgl_select_checkbox_$normStem'),
            value: isSelected,
            visualDensity: VisualDensity.compact,
            activeColor: StudioTheme.colorCustom,
            onChanged: _isBusyAction
                ? null
                : (_) => _toggleEntrySelection(entry),
          ),
          Container(
            width: 4,
            height: entry.hasDescription ? 46 : 36,
            decoration: BoxDecoration(
              color: accentColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: _isBusyAction
                  ? null
                  : () => _toggleEntrySelection(entry),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        entry.hasDisplayName
                            ? entry.label
                            : (zemVariant != null &&
                                      zemVariant.name.trim().isNotEmpty
                                  ? zemVariant.name.trim()
                                  : entry.label),
                        key: Key('hgl_entry_name_$normStem'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      if (entry.hasDisplayName &&
                          entry.displayName!.trim().toUpperCase() != normStem)
                        Container(
                          key: Key('hgl_stem_badge_$normStem'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: StudioTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: StudioTheme.surfaceBorder,
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            entry.stem,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.grey.shade300,
                            ),
                          ),
                        ),
                      // Local cache badge: Cached vs Available
                      Container(
                        key: Key('hgl_cache_badge_$normStem'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: isCached
                              ? StudioTheme.colorCustom.withValues(alpha: 0.18)
                              : StudioTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: isCached
                                ? StudioTheme.colorCustom.withValues(alpha: 0.7)
                                : StudioTheme.surfaceBorder,
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          isCached ? 'Cached' : 'Available',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: isCached
                                ? StudioTheme.colorCustom
                                : Colors.white70,
                          ),
                        ),
                      ),
                      // Compact ZEM per-pedal compatibility badge (✔, c, pc, rc, prc, n)
                      if (showZemCompatBadge)
                        ZemCompatibilityBadge(
                          key: Key('hgl_zem_compat_badge_$normStem'),
                          flag: zemCompat,
                          priority: zemPriority,
                          targetPedal: compatTargetPedal,
                          compact: true,
                        ),
                      // Companion .ZIC icon pairing indicator when cached
                      if (isCached)
                        Tooltip(
                          message: hasPairedZic
                              ? 'Companion .ZIC icon paired (${cacheStatus?.entry.zicFilename ?? entry.zicFileName})'
                              : 'Cached without companion .ZIC icon',
                          child: Container(
                            key: Key('hgl_zic_badge_$normStem'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: hasPairedZic
                                  ? StudioTheme.colorConnected.withValues(
                                      alpha: 0.16,
                                    )
                                  : StudioTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: hasPairedZic
                                    ? StudioTheme.colorConnected.withValues(
                                        alpha: 0.7,
                                      )
                                    : StudioTheme.surfaceBorder,
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              hasPairedZic ? 'ZIC Paired' : 'No ZIC',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: hasPairedZic
                                    ? StudioTheme.colorConnected
                                    : Colors.white54,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (entry.hasDescription) ...[
                    const SizedBox(height: 2),
                    Text(
                      entry.description!.trim(),
                      key: Key('hgl_entry_description_$normStem'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade300,
                        height: 1.25,
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    metaParts.join(' • '),
                    maxLines: 1,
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
          ),
          const SizedBox(width: 6),
          if (_canInstallDirectlyToPedal) ...[
            Tooltip(
              message: isCached
                  ? 'Install cached .ZD2 directly to connected pedal'
                  : 'Download & install directly to connected pedal',
              child: OutlinedButton.icon(
                key: Key('hgl_install_button_$normStem'),
                icon: isRowInstalling
                    ? SizedBox(
                        key: Key('hgl_install_spinner_$normStem'),
                        width: 12,
                        height: 12,
                        child: const CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: StudioTheme.colorCustom,
                        ),
                      )
                    : const Icon(Icons.system_update_alt, size: 14),
                label: Text(isRowInstalling ? 'Installing' : 'Install'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: StudioTheme.colorCustom,
                  side: BorderSide(
                    color: _isBusyAction
                        ? StudioTheme.surfaceBorder
                        : StudioTheme.colorCustom,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: _isBusyAction
                    ? null
                    : () => _installEntryToPedal(entry),
              ),
            ),
            const SizedBox(width: 5),
          ],
          OutlinedButton.icon(
            key: Key('hgl_download_button_$normStem'),
            icon: isRowDownloading
                ? SizedBox(
                    key: Key('hgl_row_spinner_$normStem'),
                    width: 12,
                    height: 12,
                    child: const CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: StudioTheme.colorModulation,
                    ),
                  )
                : Icon(
                    isCached ? Icons.refresh : Icons.download_outlined,
                    size: 14,
                  ),
            label: Text(
              isRowDownloading
                  ? 'Downloading'
                  : (isCached ? 'Re-download' : 'Download'),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: isCached
                  ? StudioTheme.colorCustom
                  : StudioTheme.colorModulation,
              side: BorderSide(
                color: _isBusyAction
                    ? StudioTheme.surfaceBorder
                    : (isCached
                          ? StudioTheme.colorCustom
                          : StudioTheme.colorModulation),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            onPressed: _isBusyAction ? null : () => _downloadSingle(entry),
          ),
        ],
      ),
    );
  }
}

