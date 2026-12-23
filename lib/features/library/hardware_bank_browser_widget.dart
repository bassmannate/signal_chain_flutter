import 'package:flutter/material.dart';

import '../../core/compatibility/patch_effect_compatibility.dart';
import '../../core/storage/in_memory_patch_library_repository.dart';
import '../../models/bank_slot_descriptor.dart';
import '../../models/device_family.dart';
import '../../models/patch.dart';
import '../connection/device_connection_controller.dart';
import '../editor/missing_effects_dialog.dart';
import '../editor/patch_editor_controller.dart';
import '../editor/unsaved_changes_dialog.dart';
import '../editor/write_to_slot_dialog.dart';
import '../theme/studio_theme.dart';
import 'bank_manager_dialog.dart';
import 'bank_restore_dialog.dart';
import 'patch_export_dialog.dart';
import 'patch_library_controller.dart';

/// Responsive browser for the connected hardware's persistent memory bank slots (0–99).
///
/// Features bank synchronization, scrollable 100-slot listing, quick-load into editor buffer,
/// and slot write/overwrite actions.
class HardwareBankBrowserWidget extends StatefulWidget {
  final DeviceConnectionController connectionController;
  final PatchEditorController editorController;
  final PatchLibraryController? libraryController;
  final bool isPanel;

  const HardwareBankBrowserWidget({
    super.key,
    required this.connectionController,
    required this.editorController,
    this.libraryController,
    this.isPanel = true,
  });

  @override
  State<HardwareBankBrowserWidget> createState() => _HardwareBankBrowserWidgetState();
}

class _HardwareBankBrowserWidgetState extends State<HardwareBankBrowserWidget> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int? _loadingSlotIndex;
  PatchLibraryController? _fallbackLibraryController;

  PatchLibraryController get _resolvedLibraryController =>
      widget.libraryController ??
      widget.editorController.libraryController ??
      (_fallbackLibraryController ??= PatchLibraryController(
        repository: InMemoryPatchLibraryRepository(),
      ));

  @override
  void dispose() {
    _searchController.dispose();
    _fallbackLibraryController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.connectionController,
        widget.editorController,
      ]),
      builder: (context, _) {
        final isConnected = widget.connectionController.isConnected;
        final isSyncing = widget.connectionController.isSyncingBank;
        final syncProgress = widget.connectionController.bankSyncProgress;
        final syncStatus = widget.connectionController.bankSyncStatus;
        final totalSlots = widget.connectionController.activeFamily.totalMemorySlots;

        final bankSlots = widget.connectionController.bankSlots.isNotEmpty
            ? widget.connectionController.bankSlots
            : List.generate(
                totalSlots,
                (i) => BankSlotDescriptor(
                  index: i,
                  name: 'Slot ${i.toString().padLeft(2, '0')}',
                  deviceFamily: widget.connectionController.activeFamily,
                  isLoaded: false,
                ),
              );

        final filteredSlots = bankSlots.where((slot) {
          if (_searchQuery.isEmpty) return true;
          final q = _searchQuery.toLowerCase();
          return slot.name.toLowerCase().contains(q) ||
              slot.formattedSlotIndex.contains(q) ||
              slot.bankAndProgramNumber.contains(q);
        }).toList();

        final activeProg = widget.editorController.patch?.programNumber ??
            widget.connectionController.activeHardwareSlotIndex;

        return Container(
          width: widget.isPanel ? 340 : double.infinity,
          decoration: BoxDecoration(
            color: StudioTheme.surface,
            border: widget.isPanel
                ? const Border(
                    left: BorderSide(color: StudioTheme.surfaceBorder, width: 1),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.only(left: 14, right: 14, top: 12, bottom: 8),
                child: Row(
                  children: [
                    const Icon(Icons.memory, size: 18, color: StudioTheme.colorHardwareAction),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'HARDWARE BANK',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: Colors.white,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.libraryController != null) ...[
                      IconButton(
                        key: const Key('open_bank_manager_from_hw_button'),
                        icon: const Icon(Icons.swap_horiz, size: 18, color: StudioTheme.colorHardwareAction),
                        tooltip: 'Open Side-by-Side Bank Manager',
                        padding: const EdgeInsets.all(2),
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: () => BankManagerDialog.show(
                          context,
                          libraryController: widget.libraryController!,
                          editorController: widget.editorController,
                          connectionController: widget.connectionController,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('restore_hardware_bank_button'),
                        icon: const Icon(Icons.playlist_play, size: 19, color: StudioTheme.colorHardwareAction),
                        tooltip: isConnected
                            ? 'Restore Bank...'
                            : 'Connect device to restore bank',
                        padding: const EdgeInsets.all(2),
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: (isConnected && !widget.editorController.isRestoringBank)
                            ? () => BankRestoreDialog.show(
                                  context,
                                  libraryController: widget.libraryController!,
                                  editorController: widget.editorController,
                                  connectionController: widget.connectionController,
                                )
                            : null,
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('export_hardware_bank_button'),
                        icon: const Icon(Icons.ios_share, size: 17, color: StudioTheme.colorHardwareAction),
                        tooltip: 'Backup Loaded Bank',
                        padding: const EdgeInsets.all(2),
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: bankSlots.any((s) => s.patch != null)
                            ? () {
                                final loadedPatches = bankSlots
                                    .where((s) => s.patch != null)
                                    .map((s) => s.patch!)
                                    .toList();
                                showDialog<bool>(
                                  context: context,
                                  builder: (_) => PatchExportDialog.library(
                                    libraryController: widget.libraryController!,
                                    patches: loadedPatches,
                                    title: 'Backup Hardware Bank (${loadedPatches.length})',
                                    defaultLibraryName: 'hardware_bank_backup',
                                  ),
                                );
                              }
                            : null,
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (isSyncing)
                      IconButton(
                        key: const Key('cancel_bank_sync_button'),
                        icon: const Icon(Icons.close, size: 17, color: StudioTheme.colorDestructive),
                        tooltip: 'Cancel Sync',
                        padding: const EdgeInsets.all(2),
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: () => widget.connectionController.cancelBankSync(),
                      )
                    else
                      IconButton(
                        key: const Key('sync_device_bank_button'),
                        icon: const Icon(Icons.sync, size: 18, color: StudioTheme.colorHardwareAction),
                        tooltip: isConnected
                            ? 'Sync Device Bank (0–99)'
                            : 'Connect device to sync bank',
                        padding: const EdgeInsets.all(2),
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: isConnected
                            ? () => widget.connectionController.syncDeviceBank()
                            : null,
                      ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: StudioTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: StudioTheme.surfaceBorder),
                      ),
                      child: Text(
                        '$totalSlots SLOTS',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: StudioTheme.colorHardwareAction,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Sync Progress Indicator
              if (isSyncing) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        key: const Key('bank_sync_progress_bar'),
                        value: syncProgress > 0 ? syncProgress : null,
                        backgroundColor: StudioTheme.surfaceBorder,
                        valueColor: const AlwaysStoppedAnimation<Color>(StudioTheme.colorHardwareAction),
                        minHeight: 4,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        syncStatus ?? 'Syncing hardware bank...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ],

              // Batch Bank Restore Progress Indicator
              if (widget.editorController.isRestoringBank) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(
                              key: const Key('hw_bank_restore_progress_bar'),
                              value: widget.editorController.bankRestoreProgress > 0
                                  ? widget.editorController.bankRestoreProgress
                                  : null,
                              backgroundColor: StudioTheme.surfaceBorder,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                StudioTheme.colorHardwareAction,
                              ),
                              minHeight: 4,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              widget.editorController.bankRestoreStatus ??
                                  'Restoring hardware slots...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const Key('hw_cancel_bank_restore_button'),
                        icon: const Icon(Icons.stop, size: 16, color: StudioTheme.colorWarning),
                        tooltip: 'Cancel Bank Restore',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: widget.editorController.cancelBankRestore,
                      ),
                    ],
                  ),
                ),
              ],

              // Search Filter Bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: TextField(
                  key: const Key('hardware_bank_search_input'),
                  controller: _searchController,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Filter by name or slot #...',
                    hintStyle: const TextStyle(color: Colors.grey, fontSize: 12),
                    prefixIcon: const Icon(Icons.search, size: 16, color: Colors.grey),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 14, color: Colors.grey),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: StudioTheme.surfaceElevated,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),

              const Divider(color: StudioTheme.surfaceBorder, height: 1),

              // Slots List
              Expanded(
                child: ListView.builder(
                  key: const Key('hardware_bank_slots_list'),
                  padding: const EdgeInsets.all(8),
                  itemCount: filteredSlots.length,
                  itemBuilder: (context, index) {
                    final slot = filteredSlots[index];
                    final isActive = activeProg != null && activeProg == slot.index;
                    final isLoadingThis = _loadingSlotIndex == slot.index;

                    return _buildSlotCard(
                      context,
                      slot: slot,
                      isActive: isActive,
                      isLoading: isLoadingThis,
                      isConnected: isConnected,
                    );
                  },
                ),
              ),

              // Bottom Write to Hardware Slot Action
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('write_active_to_hardware_button'),
                    icon: const Icon(Icons.save_alt, size: 16),
                    label: const Text('Write Active Patch to Slot...'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: StudioTheme.colorHardwareAction,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () {
                      showDialog<bool>(
                        context: context,
                        builder: (_) => WriteToSlotDialog(
                          editorController: widget.editorController,
                          connectionController: widget.connectionController,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSlotCard(
    BuildContext context, {
    required BankSlotDescriptor slot,
    required bool isActive,
    required bool isLoading,
    required bool isConnected,
  }) {
    final activeFamily = widget.connectionController.activeFamily;
    final slotPatch = slot.patch;

    return DragTarget<LibraryPatchDragPayload>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => handleLibraryPatchDropToSlot(
        context,
        payload: details.data,
        slotIndex: slot.index,
        connectionController: widget.connectionController,
        editorController: widget.editorController,
      ),
      builder: (context, candidateData, _) {
        final hoverPayload =
            candidateData.isNotEmpty ? candidateData.first : null;
        final isHovering = hoverPayload != null;
        final isCrossGenHover = isHovering &&
            activeFamily != DeviceFamily.unknown &&
            hoverPayload.patch.deviceFamily != DeviceFamily.unknown &&
            !hoverPayload.patch.deviceFamily.isSameGeneration(activeFamily);
        final isMismatchHover = isHovering &&
            !isCrossGenHover &&
            activeFamily != DeviceFamily.unknown &&
            hoverPayload.patch.deviceFamily != activeFamily;

        final borderColor = isCrossGenHover
            ? StudioTheme.colorDestructive
            : isMismatchHover
                ? StudioTheme.colorWarning
                : isHovering
                    ? StudioTheme.colorHardwareAction
                    : isActive
                        ? StudioTheme.colorHardwareAction
                        : StudioTheme.surfaceBorder;

        final card = Card(
          key: Key('bank_slot_${slot.index}'),
          color: isHovering
              ? (isCrossGenHover
                  ? StudioTheme.colorDestructive.withValues(alpha: 0.14)
                  : isMismatchHover
                      ? StudioTheme.colorWarning.withValues(alpha: 0.14)
                      : StudioTheme.colorHardwareAction.withValues(alpha: 0.14))
              : isActive
                  ? StudioTheme.surfaceBorder
                  : StudioTheme.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(
              color: borderColor,
              width: (isHovering || isActive) ? 1.5 : 1.0,
            ),
          ),
          margin: const EdgeInsets.symmetric(vertical: 3),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: isConnected && !isLoading ? () => _loadSlot(slot.index) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // Slot Index Pill
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isActive
                              ? StudioTheme.colorHardwareAction.withValues(alpha: 0.2)
                              : StudioTheme.surface,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: isActive ? StudioTheme.colorHardwareAction : StudioTheme.surfaceBorder,
                          ),
                        ),
                        child: Text(
                          slot.formattedSlotIndex,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                            color: isActive ? StudioTheme.colorHardwareAction : Colors.white70,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Bank-Program info (e.g. 1-1)
                      Text(
                        '(${slot.bankAndProgramNumber})',
                        style: const TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Slot Name & Status
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              slot.name,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                                color: slot.isEmpty ? Colors.grey : Colors.white,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (isActive)
                              const Text(
                                'ACTIVE IN EDITOR',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: StudioTheme.colorHardwareAction,
                                ),
                              ),
                          ],
                        ),
                      ),

                      // Loading or Actions
                      if (isLoading)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: StudioTheme.colorHardwareAction),
                        )
                      else ...[
                        // Load button
                        IconButton(
                          key: Key('load_slot_${slot.index}_button'),
                          icon: const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),
                          tooltip: 'Load into Editor',
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          onPressed: isConnected ? () => _loadSlot(slot.index) : null,
                        ),
                        // Quick Write button
                        IconButton(
                          key: Key('write_slot_${slot.index}_button'),
                          icon: const Icon(Icons.save, size: 16, color: StudioTheme.colorHardwareAction),
                          tooltip: 'Write current patch to Slot ${slot.formattedSlotIndex}',
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          onPressed: isConnected ? () => _quickWriteToSlot(slot.index) : null,
                        ),
                      ],
                    ],
                  ),
                  if (isCrossGenHover || isMismatchHover)
                    Padding(
                      key: Key('hw_slot_mismatch_warning_${slot.index}'),
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        isCrossGenHover
                            ? 'Blocked (incompatible gen): ${hoverPayload.patch.deviceFamily.displayName} → ${activeFamily.displayName}'
                            : 'Device mismatch: ${hoverPayload.patch.deviceFamily.displayName} → ${activeFamily.displayName}',
                        style: TextStyle(
                          fontSize: 10,
                          color: isCrossGenHover ? StudioTheme.colorDestructive : StudioTheme.colorWarning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );

        if (slotPatch == null || slot.isEmpty) {
          return card;
        }
        return buildAdaptiveDraggable<HardwareSlotDragPayload>(
          context,
          data: HardwareSlotDragPayload(slot: slot, patch: slotPatch),
          feedback: buildPresetDragFeedback(
            slotPatch.name,
            'Hardware Slot #${slot.formattedSlotIndex}',
          ),
          childWhenDragging: Opacity(opacity: 0.45, child: card),
          child: card,
        );
      },
    );
  }

  Future<void> _loadSlot(int slotIndex) async {
    final confirmed = await confirmDiscardOrSaveUnsavedChanges(
      context: context,
      editorController: widget.editorController,
      libraryController: _resolvedLibraryController,
      connectionController: widget.connectionController,
      actionDescription: 'load Hardware Slot $slotIndex',
    );
    if (!confirmed || !mounted) return;

    setState(() => _loadingSlotIndex = slotIndex);
    try {
      await widget.editorController.loadPatchFromDeviceSlot(slotIndex);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Loaded Hardware Slot $slotIndex into editor'),
            duration: const Duration(seconds: 1),
            backgroundColor: StudioTheme.surfaceElevated,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loadingSlotIndex = null);
      }
    }
  }

  Future<void> _quickWriteToSlot(int slotIndex) async {
    final activePatch = widget.editorController.patch;
    final activeFamily = widget.connectionController.activeFamily;
    if (activePatch != null &&
        activeFamily != DeviceFamily.unknown &&
        activePatch.deviceFamily != activeFamily) {
      if (activePatch.deviceFamily != DeviceFamily.unknown &&
          !activePatch.deviceFamily.isSameGeneration(activeFamily)) {
        widget.editorController.reportCrossGenerationWriteError(
          patchDevice: activePatch.deviceFamily,
          targetDevice: activeFamily,
        );
        await showGenerationIncompatibleDialog(
          context,
          patch: activePatch,
          targetFamily: activeFamily,
        );
        return;
      }
      final mismatchProceed = await confirmDeviceMismatchDrop(
        context,
        patch: activePatch,
        targetFamily: activeFamily,
      );
      if (!mismatchProceed || !mounted) return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: StudioTheme.surfaceElevated,
        title: const Text('Confirm Overwrite Slot', style: TextStyle(color: Colors.white, fontSize: 15)),
        content: Text(
          'Overwrite hardware slot ${slotIndex.toString().padLeft(2, '0')} with "${widget.editorController.patch?.name}"?',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: StudioTheme.colorHardwareAction,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final targetPatch = widget.editorController.patch;
      if (targetPatch == null) return;

      Patch? strippedActiveCopy;
      if (widget.connectionController.isConnected) {
        final report =
            widget.editorController.analyzePatchForConnectedDevice(targetPatch);
        if (report.hasMissingEffects) {
          final action = await resolveMissingEffectsForSingleWrite(
            context: context,
            patch: targetPatch,
            targetFamily: widget.connectionController.activeFamily,
            report: report,
          );
          if (!mounted || action == MissingEffectAction.cancel) return;
          if (action == MissingEffectAction.stripAndProceed) {
            strippedActiveCopy = PatchEffectCompatibility.stripMissingSlots(
              targetPatch,
              report.missingSlotIndices,
            );
          }
        }
      }

      if (strippedActiveCopy != null) {
        await widget.editorController.saveActivePatchCopyToDeviceSlot(
          slotIndex,
          strippedActiveCopy,
        );
      } else {
        await widget.editorController.savePatchToDeviceSlot(slotIndex);
      }
      if (!mounted) return;
      final err = widget.editorController.errorMessage;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            err ?? 'Successfully wrote patch to Slot $slotIndex!',
          ),
          backgroundColor: err != null ? StudioTheme.colorDestructive : StudioTheme.colorConnected,
        ),
      );
    }
  }
}
