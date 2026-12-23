import 'package:flutter/material.dart';

import '../../core/midi/midi_port_descriptor.dart';
import '../../models/device_family.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../about/about_diagnostics_dialog.dart';
import '../editor/custom_effects_dialog.dart';
import '../editor/patch_editor_controller.dart';
import '../editor/unsaved_changes_dialog.dart';
import '../help/user_guide_dialog.dart';
import '../library/patch_library_controller.dart';
import '../setlist/setlist_controller.dart';
import '../theme/studio_theme.dart';
import 'device_connection_controller.dart';

/// Top studio toolbar displaying MIDI connection state, port picker,
/// device family selector, hardware sync controls, and library quick actions.
class ConnectionBarWidget extends StatelessWidget {
  final DeviceConnectionController connectionController;
  final PatchEditorController editorController;
  final PatchLibraryController libraryController;
  final SetlistController? setlistController;
  final String? storageRootPath;
  final VoidCallback? onToggleLibrary;
  final Future<void> Function()? onTogglePerformanceMode;

  const ConnectionBarWidget({
    super.key,
    required this.connectionController,
    required this.editorController,
    required this.libraryController,
    this.setlistController,
    this.storageRootPath,
    this.onToggleLibrary,
    this.onTogglePerformanceMode,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        connectionController,
        editorController,
        EffectCatalogRegistry.catalogRevision,
        ?setlistController,
      ]),
      builder: (context, _) {
        final isConnected = connectionController.isConnected;
        final selectedPort = connectionController.connectedPort;
        final availablePorts = connectionController.availablePorts;

        return LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxWidth < 600;

            final compactIconStyle = isCompact
                ? IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(30, 30),
                    padding: EdgeInsets.zero,
                  )
                : null;

            final refreshButton = IconButton(
              icon: connectionController.isScanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh, size: 20),
              tooltip: 'Refresh MIDI Ports',
              style: compactIconStyle,
              constraints: BoxConstraints(
                minWidth: isCompact ? 30 : 36,
                minHeight: isCompact ? 30 : 36,
              ),
              padding: EdgeInsets.zero,
              onPressed: connectionController.isScanning
                  ? null
                  : () => connectionController.refreshPorts(),
            );

            final libraryButton = onToggleLibrary != null
                ? IconButton(
                    key: const Key('toggle_library_button'),
                    icon: const Icon(Icons.folder_special_outlined),
                    tooltip: 'Toggle Preset Library',
                    style: compactIconStyle,
                    constraints: BoxConstraints(
                      minWidth: isCompact ? 32 : 38,
                      minHeight: isCompact ? 32 : 38,
                    ),
                    onPressed: onToggleLibrary,
                  )
                : null;

            final helpButton = IconButton(
              key: const Key('help_guide_button'),
              icon: const Icon(Icons.help_outline, size: 20),
              tooltip: 'User Guide & Legends',
              style: compactIconStyle,
              constraints: BoxConstraints(
                minWidth: isCompact ? 30 : 36,
                minHeight: isCompact ? 30 : 36,
              ),
              padding: EdgeInsets.zero,
              onPressed: () => UserGuideDialog.show(context),
            );

            final aboutButton = IconButton(
              key: const Key('about_diagnostics_button'),
              icon: const Icon(Icons.info_outline, size: 20),
              tooltip: 'About & Diagnostics Log',
              style: compactIconStyle,
              constraints: BoxConstraints(
                minWidth: isCompact ? 30 : 36,
                minHeight: isCompact ? 30 : 36,
              ),
              padding: EdgeInsets.zero,
              onPressed: () => AboutDiagnosticsDialog.show(
                context: context,
                connectionController: connectionController,
                libraryController: libraryController,
                customEffectRepository:
                    editorController.customEffectRepository ??
                    connectionController.customEffectRepository,
                flstBackupRepository: connectionController.flstBackupRepository,
                storageRootPath: storageRootPath,
              ),
            );

            final deviceSelector = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Device:',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(width: 6),
                DropdownButton<DeviceFamily>(
                  key: const Key('device_family_dropdown'),
                  value: connectionController.activeFamily,
                  dropdownColor: StudioTheme.surfaceElevated,
                  underline: const SizedBox.shrink(),
                  isDense: isCompact,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: DeviceFamily.zoomMs60bPlus,
                      child: Text('Zoom MS-60B+'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomMs50gPlus,
                      child: Text('Zoom MS-50G+'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomMs70cdrPlus,
                      child: Text('Zoom MS-70CDR+'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomMs200dPlus,
                      child: Text('Zoom MS-200D+'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomB1xFour,
                      child: Text('Zoom B1X FOUR'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomB1Four,
                      child: Text('Zoom B1 FOUR'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomG1xFour,
                      child: Text('Zoom G1X FOUR'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.zoomG1Four,
                      child: Text('Zoom G1 FOUR'),
                    ),
                    DropdownMenuItem(
                      value: DeviceFamily.line6BassPodPro,
                      child: Text('Line 6 Bass Pod Pro'),
                    ),
                  ],
                  onChanged: (family) async {
                    if (family == null ||
                        family == connectionController.activeFamily) {
                      return;
                    }
                    if (!connectionController.isConnected) {
                      final current = editorController.patch;
                      final crossesGeneration = current != null &&
                          current.deviceFamily != DeviceFamily.unknown &&
                          family != DeviceFamily.unknown &&
                          !current.deviceFamily.isSameGeneration(family);
                      if (editorController.isDirty && crossesGeneration) {
                        final confirmed =
                            await confirmDiscardOrSaveUnsavedChanges(
                          context: context,
                          editorController: editorController,
                          libraryController: libraryController,
                          connectionController: connectionController,
                          actionDescription:
                              'switch device to ${family.displayName}',
                        );
                        if (!confirmed || !context.mounted) return;
                      }
                    }
                    connectionController.selectDeviceFamily(family);
                  },
                ),
              ],
            );

            final customCount =
                EffectCatalogRegistry.customEffectCountForFamily(
                  connectionController.activeFamily,
                );

            final manageEffectsButton =
                connectionController.activeFamily.isZoom6E
                ? Tooltip(
                    message:
                        'Manage Onboard, Custom (.ZD2), and Handy Guitar Lab Effects',
                    child: OutlinedButton(
                      key: const Key('palette_custom_effects_button'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: StudioTheme.colorHardwareAction,
                        backgroundColor: customCount > 0
                            ? StudioTheme.colorHardwareAction.withValues(alpha: 0.14)
                            : null,
                        side: BorderSide(
                          color: customCount > 0
                              ? StudioTheme.colorHardwareAction
                              : StudioTheme.colorHardwareAction.withValues(alpha: 0.65),
                        ),
                        padding: isCompact
                            ? const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              )
                            : const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: isCompact
                            ? VisualDensity.compact
                            : VisualDensity.standard,
                      ),
                      onPressed: () => CustomEffectsDialog.show(
                        context: context,
                        editorController: editorController,
                        backupRepository:
                            connectionController.flstBackupRepository,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.extension,
                            size: 15,
                            color: StudioTheme.colorHardwareAction,
                          ),
                          const SizedBox(width: 5),
                          const Text(
                            'Manage Effects',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: StudioTheme.colorHardwareAction,
                            ),
                          ),
                          if (customCount > 0) ...[
                            const SizedBox(width: 5),
                            Container(
                              key: const Key('palette_custom_effects_count'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: StudioTheme.colorHardwareAction,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$customCount',
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : null;

            final tunerButton = Tooltip(
              message: connectionController.isTunerActive
                  ? 'Tuner ON (Tap to Exit)'
                  : 'Toggle Hardware Tuner',
              child: OutlinedButton.icon(
                key: const Key('toolbar_tuner_toggle_button'),
                icon: Icon(
                  Icons.graphic_eq,
                  size: isCompact ? 15 : 16,
                  color: connectionController.isTunerActive
                      ? StudioTheme.colorWarning
                      : StudioTheme.colorNeutralText,
                ),
                label: Text(
                  'Tuner',
                  style: TextStyle(
                    fontSize: isCompact ? 11 : 12,
                    fontWeight: FontWeight.w600,
                    color: connectionController.isTunerActive
                        ? StudioTheme.colorWarning
                        : StudioTheme.colorNeutralText,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: connectionController.isTunerActive
                      ? StudioTheme.colorWarning
                      : StudioTheme.colorNeutralText,
                  backgroundColor: connectionController.isTunerActive
                      ? StudioTheme.colorWarning.withValues(alpha: 0.22)
                      : Colors.transparent,
                  side: BorderSide(
                    color: connectionController.isTunerActive
                        ? StudioTheme.colorWarning
                        : StudioTheme.surfaceBorder,
                  ),
                  padding: isCompact
                      ? const EdgeInsets.symmetric(horizontal: 7, vertical: 5)
                      : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: isCompact
                      ? VisualDensity.compact
                      : VisualDensity.standard,
                ),
                onPressed: () => connectionController.toggleTuner(),
              ),
            );

            final effectScanPill = _buildEffectDiscoveryPill(
              isConnected: isConnected,
              connectionController: connectionController,
            );

            final buttonPadding = isCompact
                ? const EdgeInsets.symmetric(horizontal: 8, vertical: 6)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 6);
            final actionItems = <Widget>[
              ?manageEffectsButton,
              ?effectScanPill,
              tunerButton,
              if (setlistController != null)
                OutlinedButton.icon(
                  key: const Key('toggle_performance_mode_button'),
                  icon: Icon(
                    setlistController!.isPerformanceModeActive
                        ? Icons.tune
                        : Icons.queue_music,
                    size: 16,
                  ),
                  label: Text(
                    setlistController!.isPerformanceModeActive
                        ? 'Studio Editor'
                        : 'Stage Mode',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: StudioTheme.colorActive,
                    backgroundColor: setlistController!.isPerformanceModeActive
                        ? StudioTheme.colorActive.withValues(alpha: 0.16)
                        : null,
                    side: const BorderSide(color: StudioTheme.colorActive),
                    padding: buttonPadding,
                    visualDensity: isCompact
                        ? VisualDensity.compact
                        : VisualDensity.standard,
                  ),
                  onPressed: () {
                    if (onTogglePerformanceMode != null) {
                      onTogglePerformanceMode!();
                    } else {
                      _togglePerformanceMode(context);
                    }
                  },
                ),
            ];

            return Container(
              padding: EdgeInsets.symmetric(
                horizontal: isCompact ? 10 : 16,
                vertical: 8,
              ),
              decoration: const BoxDecoration(
                color: StudioTheme.surface,
                border: Border(
                  bottom: BorderSide(color: StudioTheme.surfaceBorder, width: 1),
                ),
              ),
              child: isCompact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _buildStatusBadge(isConnected, compact: true),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildPortDropdown(
                                context,
                                selectedPort,
                                availablePorts,
                                expandDropdown: true,
                              ),
                            ),
                            refreshButton,
                            helpButton,
                            aboutButton,
                            ?libraryButton,
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            deviceSelector,
                            ...actionItems,
                          ],
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildStatusBadge(isConnected),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 200,
                                      ),
                                      child: _buildPortDropdown(
                                        context,
                                        selectedPort,
                                        availablePorts,
                                        expandDropdown:
                                            availablePorts.isNotEmpty,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  refreshButton,
                                ],
                              ),
                              deviceSelector,
                              ...actionItems,
                            ],
                          ),
                        ),
                        const SizedBox(width: 2),
                        helpButton,
                        aboutButton,
                        if (libraryButton != null) ...[
                          const SizedBox(width: 2),
                          libraryButton,
                        ],
                      ],
                    ),
            );
          },
        );
      },
    );
  }

  Widget? _buildEffectDiscoveryPill({
    required bool isConnected,
    required DeviceConnectionController connectionController,
  }) {
    if (connectionController.isScanningEffects) {
      final status =
          connectionController.effectScanStatusMessage ?? 'Scanning effects...';
      return Tooltip(
        message: status,
        child: Container(
          key: const Key('effect_scan_status_pill'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: StudioTheme.colorHardwareAction.withValues(alpha: 0.14),
            border: Border.all(
              color: StudioTheme.colorHardwareAction.withValues(alpha: 0.7),
              width: 1,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: StudioTheme.colorHardwareAction,
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: StudioTheme.colorHardwareAction,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!isConnected || connectionController.installedEffectIds == null) {
      return null;
    }

    final crossCount = connectionController.discoveredCrossModelIds.length;
    final customCount = connectionController.discoveredCustomIds.length;
    if (crossCount == 0 && customCount == 0) {
      return null;
    }

    final stockCount = connectionController.discoveredStockIds.length;
    final parts = <String>[
      if (crossCount > 0) '+$crossCount cross-model',
      if (customCount > 0) '+$customCount custom',
    ];
    final tooltip =
        'Onboard effects verified: $stockCount stock, $crossCount cross-model, $customCount custom';

    return Tooltip(
      message: tooltip,
      child: Container(
        key: const Key('onboard_effects_summary_pill'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: StudioTheme.colorHardwareAction.withValues(alpha: 0.12),
          border: Border.all(
            color: StudioTheme.colorHardwareAction.withValues(alpha: 0.6),
            width: 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.extension,
              size: 11,
              color: StudioTheme.colorHardwareAction,
            ),
            const SizedBox(width: 4),
            Text(
              parts.join(' • '),
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: StudioTheme.colorHardwareAction,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(bool isConnected, {bool compact = false}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: compact ? 4 : 5),
      decoration: BoxDecoration(
        color: isConnected
            ? StudioTheme.colorConnected.withValues(alpha: 0.15)
            : StudioTheme.colorDisconnected.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isConnected
              ? StudioTheme.colorConnected
              : StudioTheme.colorDisconnected,
          width: 1.2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isConnected
                  ? StudioTheme.colorConnected
                  : StudioTheme.colorDisconnected,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            isConnected ? 'CONNECTED' : 'DISCONNECTED',
            style: TextStyle(
              fontSize: compact ? 10 : 11,
              fontWeight: FontWeight.bold,
              letterSpacing: compact ? 0.5 : 0.8,
              color: isConnected
                  ? StudioTheme.colorConnected
                  : StudioTheme.colorDisconnected,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortDropdown(
    BuildContext context,
    MidiPortDescriptor? selectedPort,
    List<MidiPortDescriptor> availablePorts, {
    bool expandDropdown = false,
  }) {
    if (availablePorts.isEmpty) {
      return const Text(
        'No MIDI Ports Found',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: Colors.grey),
      );
    }

    return DropdownButton<String>(
      key: const Key('midi_port_dropdown'),
      value: selectedPort?.id,
      isExpanded: expandDropdown,
      isDense: expandDropdown,
      hint: const Text(
        'Select MIDI Port',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13),
      ),
      dropdownColor: StudioTheme.surfaceElevated,
      underline: const SizedBox.shrink(),
      items: availablePorts.map((p) {
        return DropdownMenuItem<String>(
          value: p.id,
          child: Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Colors.white),
          ),
        );
      }).toList(),
      onChanged: (portId) async {
        if (portId == null) return;
        final port = availablePorts.firstWhere((p) => p.id == portId);
        if (connectionController.isConnected &&
            connectionController.connectedPort?.id == portId) {
          await connectionController.disconnect();
        } else {
          await connectionController.connect(
            port,
            autoSyncBank: true,
            fetchCurrentPatch: true,
          );
        }
      },
    );
  }

  Future<void> _togglePerformanceMode(BuildContext context) async {
    final setlist = setlistController;
    if (setlist == null) return;
    if (!setlist.isPerformanceModeActive) {
      final confirmed = await confirmDiscardOrSaveUnsavedChanges(
        context: context,
        editorController: editorController,
        libraryController: libraryController,
        connectionController: connectionController,
        actionDescription: 'enter Stage Mode',
      );
      if (!confirmed || !context.mounted) return;
    }
    setlist.togglePerformanceMode();
  }
}
