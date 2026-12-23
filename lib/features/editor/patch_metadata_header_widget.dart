import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/patch_library_controller.dart';
import '../library/save_copy_as_dialog.dart';
import '../theme/studio_theme.dart';
import 'patch_diff_dialog.dart';
import 'patch_edit_history.dart';
import 'patch_editor_controller.dart';
import 'unsaved_changes_dialog.dart';
import 'write_to_slot_dialog.dart';

/// Real-time header widget for editing patch metadata (Name, Tempo in BPM,
/// dirty status indication, patch lifecycle actions, and hardware write actions).
class PatchMetadataHeaderWidget extends StatefulWidget {
  final PatchEditorController controller;
  final PatchLibraryController? libraryController;

  const PatchMetadataHeaderWidget({
    super.key,
    required this.controller,
    this.libraryController,
  });

  @override
  State<PatchMetadataHeaderWidget> createState() => _PatchMetadataHeaderWidgetState();
}

class _PatchMetadataHeaderWidgetState extends State<PatchMetadataHeaderWidget> {
  late final TextEditingController _nameController;
  final FocusNode _nameFocusNode = FocusNode();
  late final TextEditingController _tempoController;
  late final FocusNode _tempoFocusNode;
  final LayerLink _tempoLayerLink = LayerLink();
  final OverlayPortalController _tempoOverlayController =
      OverlayPortalController();
  final Object _tempoTapRegionGroupId = Object();
  bool _isEditingTempo = false;

  PatchLibraryController? get _effectiveLibraryController =>
      widget.libraryController ?? widget.controller.libraryController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.controller.patch?.name ?? '',
    );
    _tempoController = TextEditingController(
      text: '${widget.controller.patch?.tempo ?? 120}',
    );
    _tempoFocusNode = FocusNode(onKeyEvent: _handleTempoKeyEvent)
      ..addListener(_onTempoFocusChanged);
  }

  @override
  void didUpdateWidget(covariant PatchMetadataHeaderWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentName = widget.controller.patch?.name ?? '';
    if (!_nameFocusNode.hasFocus && _nameController.text != currentName) {
      _nameController.text = currentName;
    }
    final currentTempo = '${widget.controller.patch?.tempo ?? 120}';
    if (!_isEditingTempo &&
        !_tempoFocusNode.hasFocus &&
        _tempoController.text != currentTempo) {
      _tempoController.text = currentTempo;
    }
  }

  KeyEventResult _handleTempoKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _cancelTempoEdit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onTempoFocusChanged() {
    if (!_tempoFocusNode.hasFocus && _isEditingTempo) {
      _commitTempoEdit();
    }
  }

  void _startTempoEdit(int currentTempo) {
    final text = '$currentTempo';
    setState(() {
      _isEditingTempo = true;
      _tempoController.value = TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: 0, extentOffset: text.length),
      );
    });
    if (!_tempoOverlayController.isShowing) {
      _tempoOverlayController.show();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditingTempo) return;
      _tempoFocusNode.requestFocus();
      _tempoController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _tempoController.text.length,
      );
    });
  }

  void _commitTempoEdit() {
    if (!_isEditingTempo) return;
    _isEditingTempo = false;
    if (_tempoOverlayController.isShowing) {
      _tempoOverlayController.hide();
    }

    final parsed = int.tryParse(_tempoController.text.trim());
    if (parsed != null) {
      final clamped = parsed.clamp(40, 250);
      widget.controller.updatePatchTempo(clamped);
    }

    _tempoController.text = '${widget.controller.patch?.tempo ?? 120}';
    if (_tempoFocusNode.hasFocus) {
      _tempoFocusNode.unfocus();
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _cancelTempoEdit() {
    if (!_isEditingTempo) return;
    _isEditingTempo = false;
    if (_tempoOverlayController.isShowing) {
      _tempoOverlayController.hide();
    }
    _tempoController.text = '${widget.controller.patch?.tempo ?? 120}';
    if (_tempoFocusNode.hasFocus) {
      _tempoFocusNode.unfocus();
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    _tempoFocusNode.removeListener(_onTempoFocusChanged);
    _tempoFocusNode.dispose();
    _tempoController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.connectionController,
      ]),
      builder: (context, _) {
        final patch = widget.controller.patch;
        if (patch == null) return const SizedBox.shrink();

        final isConnected = widget.controller.connectionController.isConnected;
        final maxLen = widget.controller.connectionController.activeFamily.maxNameLength;
        final currentTempo = patch.tempo;

        // Keep text controller in sync if user is not actively typing
        if (!_nameFocusNode.hasFocus && _nameController.text != patch.name) {
          _nameController.text = patch.name;
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxWidth < 560;

            return Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(
                horizontal: isCompact ? 10 : 12,
                vertical: 6,
              ),
              decoration: const BoxDecoration(
                color: StudioTheme.surfaceElevated,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(8),
                  topRight: Radius.circular(8),
                ),
                border: Border(
                  bottom: BorderSide(color: StudioTheme.surfaceBorder, width: 1),
                ),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  // Patch Name + Single Dirty Indicator
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: isCompact ? 128 : 150,
                        child: TextField(
                          key: const Key('patch_name_textfield'),
                          controller: _nameController,
                          focusNode: _nameFocusNode,
                          maxLength: maxLen,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: 'Patch Name',
                            hintStyle: const TextStyle(color: Colors.grey, fontSize: 13),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            filled: true,
                            fillColor: StudioTheme.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide: const BorderSide(color: StudioTheme.colorPrimaryAction),
                            ),
                          ),
                          onChanged: (val) {
                            widget.controller.updatePatchName(val);
                          },
                        ),
                      ),
                      if (widget.controller.isDirty) ...[
                        const SizedBox(width: 8),
                        Container(
                          key: const Key('patch_dirty_indicator'),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: StudioTheme.colorDirty.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: StudioTheme.colorDirty,
                              width: 1,
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.edit, size: 11, color: StudioTheme.colorDirty),
                              SizedBox(width: 4),
                              Text(
                                'UNSAVED',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: StudioTheme.colorDirty,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),

                  // Compact BPM Pill with −/+ Steppers & Popover Slider
                  _buildCompactTempoControl(context, currentTempo),

                  // Undo / Redo & Grouped A/B Compare Controls
                  _buildHistoryAndCompareControls(context),

                  // Lifecycle Actions: [New] [Save] [Save Copy As...] | [Write to Pedal...]
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('new_patch_button'),
                        icon: const Icon(Icons.note_add_outlined, size: 14),
                        label: const Text(
                          'New',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: StudioTheme.colorNeutralText,
                          side: const BorderSide(color: StudioTheme.colorNeutralBorder),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          minimumSize: Size.zero,
                          visualDensity: isCompact ? VisualDensity.compact : VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        onPressed: () => _createNewPatch(context),
                      ),
                      Tooltip(
                        message: 'Save changes to current library preset',
                        child: OutlinedButton.icon(
                          key: const Key('save_to_library_button'),
                          icon: const Icon(Icons.bookmark_add, size: 14),
                          label: const Text(
                            'Save',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: StudioTheme.colorPrimaryAction,
                            side: const BorderSide(color: StudioTheme.colorPrimaryAction),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            visualDensity: isCompact ? VisualDensity.compact : VisualDensity.standard,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          onPressed: _effectiveLibraryController != null
                              ? () => _saveCurrentToLibrary(context)
                              : null,
                        ),
                      ),
                      if (isCompact)
                        IconButton(
                          key: const Key('save_copy_as_button'),
                          icon: const Icon(
                            Icons.copy,
                            size: 16,
                            color: StudioTheme.colorNeutralText,
                          ),
                          tooltip: 'Save Copy As...',
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _showSaveCopyAsDialog(context),
                        )
                      else
                        OutlinedButton.icon(
                          key: const Key('save_copy_as_button'),
                          icon: const Icon(
                            Icons.copy,
                            size: 14,
                            color: StudioTheme.colorNeutralText,
                          ),
                          label: const Text(
                            'Save Copy As...',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: StudioTheme.colorNeutralText,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: StudioTheme.colorNeutralBorder),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          onPressed: () => _showSaveCopyAsDialog(context),
                        ),
                      Container(
                        width: 1,
                        height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        color: StudioTheme.surfaceBorder,
                      ),
                      Builder(
                        builder: (_) {
                          final writeFgColor = isConnected
                              ? const Color(0xFFC7D2FE)
                              : const Color(0xFF9EA8F5);
                          final writeBgColor = StudioTheme.colorHardwareAction
                              .withValues(alpha: isConnected ? 0.20 : 0.06);
                          final writeBorderColor = isConnected
                              ? StudioTheme.colorHardwareAction
                              : StudioTheme.colorHardwareAction.withValues(
                                  alpha: 0.65,
                                );
                          return Tooltip(
                            message: isConnected
                                ? 'Write active patch to a pedal memory slot'
                                : 'Write to Pedal (connect a pedal to save to hardware)',
                            child: OutlinedButton.icon(
                              key: const Key('write_to_hardware_slot_button'),
                              icon: Icon(
                                Icons.save_alt,
                                size: 14,
                                color: writeFgColor,
                              ),
                              label: Text(
                                'Write to Pedal...',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: isConnected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: writeFgColor,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: writeFgColor,
                                backgroundColor: writeBgColor,
                                side: BorderSide(
                                  color: writeBorderColor,
                                  width: isConnected ? 1.25 : 1.0,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                visualDensity: isCompact
                                    ? VisualDensity.compact
                                    : VisualDensity.standard,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              onPressed: () => _showWriteToSlotDialog(context),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildCompactTempoControl(BuildContext context, int currentTempo) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.speed, size: 15, color: StudioTheme.colorNeutralMuted),
        const SizedBox(width: 2),
        IconButton(
          key: const Key('tempo_decrement_button'),
          icon: const Icon(Icons.remove, size: 15, color: Colors.grey),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          splashRadius: 13,
          tooltip: 'Decrease Tempo (-1 BPM)',
          onPressed: () {
            widget.controller.updatePatchTempo(currentTempo - 1);
            if (_isEditingTempo) {
              _tempoController.text = '${widget.controller.patch?.tempo ?? 120}';
            }
          },
        ),
        OverlayPortal(
          controller: _tempoOverlayController,
          overlayChildBuilder: (overlayContext) {
            return ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) {
                final liveTempo = widget.controller.patch?.tempo ?? 120;
                return Positioned(
                  width: 176,
                  child: CompositedTransformFollower(
                    link: _tempoLayerLink,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.bottomCenter,
                    followerAnchor: Alignment.topCenter,
                    offset: const Offset(0, 6),
                    child: TapRegion(
                      groupId: _tempoTapRegionGroupId,
                      child: Material(
                        color: StudioTheme.surfaceElevated,
                        elevation: 8,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.7)),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'TEMPO',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.8,
                                      color: Colors.grey,
                                    ),
                                  ),
                                  Text(
                                    '$liveTempo BPM',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: StudioTheme.colorPrimaryAction,
                                    ),
                                  ),
                                ],
                              ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                                  activeTrackColor: StudioTheme.colorPrimaryAction,
                                  inactiveTrackColor: StudioTheme.surfaceBorder,
                                  thumbColor: StudioTheme.colorPrimaryAction,
                                ),
                                child: Slider(
                                  key: const Key('patch_tempo_slider'),
                                  min: 40,
                                  max: 250,
                                  value: liveTempo.toDouble().clamp(40, 250),
                                  onChanged: (val) {
                                    final rounded = val.round();
                                    widget.controller.updatePatchTempo(rounded);
                                    if (_isEditingTempo) {
                                      final text = '$rounded';
                                      _tempoController.value = TextEditingValue(
                                        text: text,
                                        selection: TextSelection.collapsed(
                                          offset: text.length,
                                        ),
                                      );
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
          child: CompositedTransformTarget(
            link: _tempoLayerLink,
            child: _isEditingTempo
                ? Container(
                    key: const Key('patch_tempo_display'),
                    width: 68,
                    constraints: const BoxConstraints(minWidth: 64),
                    decoration: BoxDecoration(
                      color: StudioTheme.surface,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: StudioTheme.colorPrimaryAction),
                    ),
                    child: TextField(
                      key: const Key('patch_tempo_textfield'),
                      controller: _tempoController,
                      focusNode: _tempoFocusNode,
                      groupId: _tempoTapRegionGroupId,
                      autofocus: true,
                      maxLength: 3,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: StudioTheme.colorPrimaryAction,
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        counterText: '',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => _commitTempoEdit(),
                      onTapOutside: (_) => _commitTempoEdit(),
                    ),
                  )
                : Tooltip(
                    message: 'Click to edit tempo & open slider (40–250 BPM)',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        key: const Key('patch_tempo_display'),
                        onTap: () => _startTempoEdit(currentTempo),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: StudioTheme.surface,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: StudioTheme.surfaceBorder,
                            ),
                          ),
                          child: Text(
                            '$currentTempo BPM',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: StudioTheme.colorNeutralText,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        IconButton(
          key: const Key('tempo_increment_button'),
          icon: const Icon(Icons.add, size: 15, color: Colors.grey),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          splashRadius: 13,
          tooltip: 'Increase Tempo (+1 BPM)',
          onPressed: () {
            widget.controller.updatePatchTempo(currentTempo + 1);
            if (_isEditingTempo) {
              _tempoController.text = '${widget.controller.patch?.tempo ?? 120}';
            }
          },
        ),
      ],
    );
  }

  Widget _buildHistoryAndCompareControls(BuildContext context) {
    final canUndo = widget.controller.canUndo;
    final canRedo = widget.controller.canRedo;
    final activeSlot = widget.controller.activeCompareSlot;
    final hasDiff = widget.controller.hasABDifference;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('undo_button'),
          icon: const Icon(Icons.undo, size: 17),
          color: canUndo ? Colors.white : Colors.grey.shade700,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          splashRadius: 14,
          tooltip: canUndo
              ? 'Undo ${widget.controller.undoLabel ?? ''} (Ctrl+Z)'.trim()
              : 'Nothing to Undo',
          onPressed: canUndo ? () => widget.controller.undo() : null,
        ),
        IconButton(
          key: const Key('redo_button'),
          icon: const Icon(Icons.redo, size: 17),
          color: canRedo ? Colors.white : Colors.grey.shade700,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          splashRadius: 14,
          tooltip: canRedo
              ? 'Redo ${widget.controller.redoLabel ?? ''} (Ctrl+Y)'.trim()
              : 'Nothing to Redo',
          onPressed: canRedo ? () => widget.controller.redo() : null,
        ),
        const SizedBox(width: 4),
        // Shared bordered container grouping A|B, Diff, and Compare menu (⋮)
        Container(
          decoration: BoxDecoration(
            color: StudioTheme.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: hasDiff
                  ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.7)
                  : StudioTheme.surfaceBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                key: const Key('compare_ab_toggle'),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(5),
                  bottomLeft: Radius.circular(5),
                ),
                onTap: () => widget.controller.toggleCompareSlot(),
                child: Tooltip(
                  message: 'Toggle A/B Tone Compare',
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ComparePill(
                          label: 'A',
                          isActive: activeSlot == CompareSlot.a,
                          accentColor: StudioTheme.colorActive,
                        ),
                        _ComparePill(
                          label: 'B',
                          isActive: activeSlot == CompareSlot.b,
                          accentColor: StudioTheme.colorPrimaryAction,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 20,
                color: StudioTheme.surfaceBorder,
              ),
              InkWell(
                key: const Key('compare_diff_button'),
                onTap: () {
                  final diff = widget.controller.diffAB();
                  if (diff != null) {
                    PatchDiffDialog.show(
                      context,
                      baseLabel: 'Snapshot A',
                      targetLabel: 'Snapshot B',
                      diff: diff,
                    );
                  }
                },
                child: Tooltip(
                  message: 'View A/B Diff',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.compare_arrows,
                          size: 14,
                          color: hasDiff
                              ? StudioTheme.colorPrimaryAction
                              : StudioTheme.colorNeutralMuted,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          'Diff',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: hasDiff
                                ? StudioTheme.colorPrimaryAction
                                : StudioTheme.colorNeutralMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                width: 1,
                height: 20,
                color: StudioTheme.surfaceBorder,
              ),
              PopupMenuButton<String>(
                key: const Key('compare_menu_button'),
                tooltip: 'A/B Compare Actions',
                color: StudioTheme.surfaceElevated,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 24, minHeight: 26),
                icon: const Icon(Icons.more_vert, size: 15, color: Colors.grey),
                onSelected: (action) {
                  switch (action) {
                    case 'store_a':
                      widget.controller.captureCompareA();
                      break;
                    case 'copy_a_to_b':
                      widget.controller.copyCompareSlot(
                        from: CompareSlot.a,
                        to: CompareSlot.b,
                      );
                      break;
                    case 'copy_b_to_a':
                      widget.controller.copyCompareSlot(
                        from: CompareSlot.b,
                        to: CompareSlot.a,
                      );
                      break;
                    case 'swap_ab':
                      widget.controller.swapCompareSlots();
                      break;
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'store_a', child: Text('Store Current as A')),
                  PopupMenuItem(value: 'copy_a_to_b', child: Text('Copy A → B')),
                  PopupMenuItem(value: 'copy_b_to_a', child: Text('Copy B → A')),
                  PopupMenuItem(value: 'swap_ab', child: Text('Swap A ↔ B')),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _createNewPatch(BuildContext context) async {
    final library = _effectiveLibraryController;
    if (widget.controller.isDirty && library != null) {
      final confirmed = await confirmDiscardOrSaveUnsavedChanges(
        context: context,
        editorController: widget.controller,
        libraryController: library,
        connectionController: widget.controller.connectionController,
        actionDescription: 'create a new patch',
      );
      if (!confirmed || !context.mounted) return;
    }
    widget.controller.createNewPatch();
  }

  Future<void> _saveCurrentToLibrary(BuildContext context) async {
    final current = widget.controller.patch;
    final library = _effectiveLibraryController;
    if (current == null || library == null) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await library.savePatch(current);
      widget.controller.markSaved();
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Saved "${current.name}" to library'),
            backgroundColor: StudioTheme.colorConnected,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Failed to save to library: $e'),
            backgroundColor: StudioTheme.colorDestructive,
          ),
        );
      }
    }
  }

  void _showWriteToSlotDialog(BuildContext context) {
    showDialog<bool>(
      context: context,
      builder: (_) => WriteToSlotDialog(
        editorController: widget.controller,
        connectionController: widget.controller.connectionController,
      ),
    );
  }

  Future<void> _showSaveCopyAsDialog(BuildContext context) async {
    final currentName = widget.controller.patch?.name ?? 'Untitled Patch';
    final newName = await SaveCopyAsDialog.show(
      context,
      initialName: '$currentName Copy',
      title: 'Save Copy As...',
    );
    if (newName == null) return;

    final copy = await widget.controller.saveCopyAs(newName);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          copy != null
              ? 'Saved copy "${copy.name}" to library'
              : (widget.controller.errorMessage ?? 'No active patch or library attached'),
        ),
        backgroundColor: copy != null ? StudioTheme.surfaceElevated : StudioTheme.colorDestructive,
      ),
    );
  }
}

class _ComparePill extends StatelessWidget {
  final String label;
  final bool isActive;
  final Color accentColor;

  const _ComparePill({
    required this.label,
    required this.isActive,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: isActive ? accentColor.withValues(alpha: 0.25) : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: isActive ? accentColor : Colors.grey,
        ),
      ),
    );
  }
}
