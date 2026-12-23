import 'package:flutter/material.dart';

import '../../core/compatibility/patch_effect_compatibility.dart';
import '../../models/effect_slot.dart';
import '../../models/patch.dart';
import '../../protocols/catalogs/effect_catalog.dart';
import '../theme/horizontal_mouse_scroll_view.dart';
import '../theme/responsive_layout.dart';
import '../theme/studio_theme.dart';
import 'effect_bank_palette_widget.dart';
import 'effect_origin_badge.dart';
import 'effect_picker_dialog.dart';
import 'patch_editor_controller.dart';
import 'patch_metadata_header_widget.dart';

/// Horizontal pedalboard strip displaying the ordered [EffectSlot] blocks in the current patch,
/// supporting slot selection, reordering, adding, removing, and effect algorithm swapping.
class SignalChainStripWidget extends StatelessWidget {
  final PatchEditorController controller;

  const SignalChainStripWidget({
    super.key,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final viewportSize = MediaQuery.sizeOf(context);
    final isCompactOrShort = viewportSize.width < 600 || viewportSize.height < 640;
    const double scrollbarGutter = 14.0;
    final double stripHeight = viewportSize.height <= 600
        ? 148.0
        : (isCompactOrShort ? 156.0 : 172.0);
    final double badgeHeight = stripHeight - 20.0;

    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        controller.connectionController,
        EffectCatalogRegistry.catalogRevision,
      ]),
      builder: (context, _) {
        final patch = controller.patch;
        if (patch == null) {
          return Container(
            constraints: const BoxConstraints(minHeight: 160),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(
              color: StudioTheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioTheme.surfaceBorder),
            ),
            child: const Text(
              'No Effect Chain Loaded',
              style: TextStyle(color: Colors.grey, fontSize: 14),
            ),
          );
        }

        final canAdd = controller.canAddEffectSlot;
        final compatibilityReport =
            controller.analyzePatchForConnectedDevice(patch);

        return Container(
          decoration: BoxDecoration(
            color: StudioTheme.surface,
            border: Border.all(color: StudioTheme.surfaceBorder),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Builder(
            builder: (context) {
              final isRtl = controller.connectionController.activeFamily.isSignalChainRightToLeft;
              final showRightOut = patch.deviceFamily.isZoomMsPlus;
              final activeTapCode = showRightOut
                  ? patch.effectiveRightOutputTapCode
                  : RightOutputTap.endOfChain;

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Metadata Header (Patch Name TextField, Tempo Slider/Input, Write to Slot)
                  PatchMetadataHeaderWidget(controller: controller),

                  // Connected cross-device mismatch warning banner
                  if (controller.isLoadedPatchDeviceMismatch)
                    _buildConnectedMismatchBanner(
                      context,
                      patch: patch,
                      compatibilityReport: compatibilityReport,
                    ),

                  // Subheader
                  Padding(
                    padding: const EdgeInsets.only(left: 14, right: 14, top: 6, bottom: 2),
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Icon(
                                isRtl ? Icons.arrow_back : Icons.arrow_forward,
                                size: 14,
                                color: Colors.grey,
                              ),
                              Text(
                                'SIGNAL CHAIN (${patch.slots.length} SLOTS)',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.0,
                                  color: Colors.grey,
                                ),
                              ),
                              if (patch.slots.isEmpty)
                                Container(
                                  key: const Key('signal_chain_empty_badge'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: StudioTheme.surfaceElevated,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: StudioTheme.surfaceBorder,
                                    ),
                                  ),
                                  child: const Text(
                                    'DRY / EMPTY',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.6,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ),
                              Text(
                                isRtl ? '• OUT ← IN' : '• IN → OUT',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: StudioTheme.colorNeutralMuted,
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (showRightOut)
                                _buildRightOutSelectorPill(
                                  patch,
                                  activeTapCode,
                                ),
                              if (patch.programNumber != null)
                                Text(
                                  'HARDWARE SLOT #${patch.programNumber!.toString().padLeft(2, '0')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: StudioTheme.colorHardwareAction,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Slot Cards, Insertion Zones, & Add Card (Right-to-Left pedalboard order)
                  SizedBox(
                    height: stripHeight + scrollbarGutter,
                    child: HorizontalMouseScrollView(
                      key: const Key('signal_chain_horizontal_scroll'),
                      scrollbarGutter: scrollbarGutter,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: isRtl
                            ? _buildRtlSignalChainElements(
                                context,
                                patch,
                                canAdd,
                                compatibilityReport: compatibilityReport,
                                showRightOut: showRightOut,
                                activeTapCode: activeTapCode,
                                badgeHeight: badgeHeight,
                                cardHeight: stripHeight - 12.0,
                              )
                            : _buildLtrSignalChainElements(
                                context,
                                patch.slots,
                                canAdd,
                                compatibilityReport: compatibilityReport,
                                badgeHeight: badgeHeight,
                                cardHeight: stripHeight - 12.0,
                              ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  List<Widget> _buildRtlSignalChainElements(
    BuildContext context,
    Patch patch,
    bool canAdd, {
    required PatchEffectCompatibilityReport compatibilityReport,
    required bool showRightOut,
    required int activeTapCode,
    required double badgeHeight,
    required double cardHeight,
  }) {
    final elements = <Widget>[];
    final slots = patch.slots;
    final numSlots = slots.length;
    final rightOutPatch = showRightOut ? patch : null;

    // 1. Output Jack / Badge (Far Left)
    elements.add(
      _buildOutBadge(
        badgeHeight,
        isRtl: true,
        rightOutPatch: rightOutPatch,
        activeTapCode: activeTapCode,
      ),
    );

    // 2. Connector & Add Slot Card (if canAdd)
    if (canAdd) {
      elements.add(_buildCableConnector(isRtl: true));
      elements.add(_buildAddEffectCard(context));
    }

    // 3. Stompbox slots in RTL order (from slot N-1 down to slot 0) with insertion zones
    for (int i = numSlots - 1; i >= 0; i--) {
      // Insertion zone to the left of slot i (i.e. insertIndex = i + 1)
      elements.add(
        _buildInsertionZone(
          i + 1,
          badgeHeight: badgeHeight,
          rightOutPatch: rightOutPatch,
          activeTapCode: activeTapCode,
        ),
      );

      // Stompbox slot i
      final slot = slots[i];
      final isSelected = controller.selectedSlotIndex == i;
      elements.add(
        _buildStompboxSlot(
          context,
          slot,
          i,
          isSelected,
          numSlots,
          missingSlot: compatibilityReport.missingSlotAt(i),
          cardHeight: cardHeight,
        ),
      );
    }

    // 4. Insertion zone 0 (between slot 0 and IN)
    elements.add(
      _buildInsertionZone(
        0,
        badgeHeight: badgeHeight,
        rightOutPatch: rightOutPatch,
        activeTapCode: activeTapCode,
      ),
    );

    // 5. Input Jack / Badge (Far Right)
    elements.add(_buildInBadge(badgeHeight, isRtl: true));

    return elements;
  }

  List<Widget> _buildLtrSignalChainElements(
    BuildContext context,
    List<EffectSlot> slots,
    bool canAdd, {
    required PatchEffectCompatibilityReport compatibilityReport,
    required double badgeHeight,
    required double cardHeight,
  }) {
    final elements = <Widget>[];
    final numSlots = slots.length;

    // 1. Input Jack / Badge (Far Left)
    elements.add(_buildInBadge(badgeHeight, isRtl: false));

    // 2. Insertion zone 0 (between IN and slot 0)
    elements.add(_buildInsertionZone(0, badgeHeight: badgeHeight));

    // 3. Stompbox slots in LTR order (from slot 0 to slot N-1) with insertion zones
    for (int i = 0; i < numSlots; i++) {
      final slot = slots[i];
      final isSelected = controller.selectedSlotIndex == i;
      elements.add(
        _buildStompboxSlot(
          context,
          slot,
          i,
          isSelected,
          numSlots,
          missingSlot: compatibilityReport.missingSlotAt(i),
          cardHeight: cardHeight,
        ),
      );
      elements.add(_buildInsertionZone(i + 1, badgeHeight: badgeHeight));
    }

    // 4. Add Slot Card & Connector (if canAdd)
    if (canAdd) {
      elements.add(_buildAddEffectCard(context));
      elements.add(_buildCableConnector(isRtl: false));
    }

    // 5. Output Jack / Badge (Far Right)
    elements.add(_buildOutBadge(badgeHeight, isRtl: false));

    return elements;
  }

  Widget _buildInBadge(double height, {required bool isRtl}) {
    return Center(
      child: Container(
        width: 56,
        height: height,
        margin: isRtl ? const EdgeInsets.only(left: 4) : const EdgeInsets.only(right: 4),
        decoration: BoxDecoration(
          color: StudioTheme.surfaceElevated.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioTheme.surfaceBorder),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isRtl ? Icons.arrow_back : Icons.arrow_forward,
              size: 18,
              color: StudioTheme.colorPrimaryAction,
            ),
            const SizedBox(height: 8),
            const Text(
              'IN',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
                color: StudioTheme.colorPrimaryAction,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'INPUT',
              style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightOutSelectorPill(Patch patch, int activeTapCode) {
    final isSplit = activeTapCode != RightOutputTap.endOfChain;
    final label = RightOutputTap.shortLabel(activeTapCode, slots: patch.slots);
    final accentColor = isSplit
        ? StudioTheme.colorPrimaryAction
        : StudioTheme.colorNeutralMuted;

    return Tooltip(
      message: 'Right jack can tap dry or mid-chain audio (R-Out)',
      child: PopupMenuButton<int>(
        key: const Key('right_out_tap_selector'),
        color: StudioTheme.surfaceElevated,
        onSelected: controller.setRightOutputTap,
        itemBuilder: (_) => _buildRightOutMenuItems(patch, activeTapCode),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
          decoration: BoxDecoration(
            color: isSplit
                ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.14)
                : StudioTheme.surfaceElevated.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSplit
                  ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.7)
                  : StudioTheme.surfaceBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.call_split, size: 11, color: accentColor),
              const SizedBox(width: 4),
              Text(
                'R-OUT: $label',
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.1,
                  fontWeight: FontWeight.bold,
                  color: accentColor,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.arrow_drop_down, size: 12, color: accentColor),
            ],
          ),
        ),
      ),
    );
  }

  List<PopupMenuEntry<int>> _buildRightOutMenuItems(
    Patch patch,
    int activeTapCode,
  ) {
    final options = <int>[
      RightOutputTap.endOfChain,
      RightOutputTap.input,
      for (int i = 0;
          i < patch.slots.length - 1 &&
              RightOutputTap.afterSlot(i) <= RightOutputTap.maxCode;
          i++)
        RightOutputTap.afterSlot(i),
    ];

    return options.map((code) {
      final isActive = code == activeTapCode;
      return PopupMenuItem<int>(
        key: Key('r_out_menu_item_$code'),
        value: code,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isActive)
              const Icon(
                Icons.check,
                size: 16,
                color: StudioTheme.colorPrimaryAction,
              )
            else
              const SizedBox(width: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                RightOutputTap.describe(code, slots: patch.slots),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                  color: isActive ? StudioTheme.colorPrimaryAction : Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  Widget _buildOutBadge(
    double height, {
    required bool isRtl,
    Patch? rightOutPatch,
    int activeTapCode = RightOutputTap.endOfChain,
  }) {
    final showRightOut = rightOutPatch != null;
    final isSplit = showRightOut && activeTapCode != RightOutputTap.endOfChain;

    final badge = Container(
      width: showRightOut ? 78 : 56,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      margin: isRtl ? const EdgeInsets.only(right: 4) : const EdgeInsets.only(left: 4),
      decoration: BoxDecoration(
        color: StudioTheme.surfaceElevated.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSplit
              ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.65)
              : StudioTheme.surfaceBorder,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isRtl ? Icons.arrow_back : Icons.arrow_forward,
            size: 18,
            color: isSplit
                ? StudioTheme.colorPrimaryAction
                : StudioTheme.colorNeutralText,
          ),
          SizedBox(height: showRightOut ? 6 : 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  showRightOut ? (isSplit ? 'L OUT' : 'L/R OUT') : 'OUT',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: showRightOut ? 10.5 : 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: showRightOut ? 0.3 : 1.2,
                    color: isSplit
                        ? StudioTheme.colorPrimaryAction
                        : StudioTheme.colorNeutralText,
                  ),
                ),
                if (showRightOut)
                  Icon(Icons.arrow_drop_down, size: 13, color: Colors.grey.shade400),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            showRightOut ? (isSplit ? 'LEFT ONLY' : 'OUTPUT') : 'OUTPUT',
            maxLines: 1,
            style: TextStyle(
              fontSize: showRightOut ? 8.0 : 8.5,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade500,
            ),
          ),
        ],
      ),
    );

    if (!showRightOut) {
      return Center(child: badge);
    }

    return Center(
      child: Tooltip(
        message: 'Right jack can tap dry or mid-chain audio (click to configure R-Out)',
        child: PopupMenuButton<int>(
          key: const Key('signal_chain_out_badge'),
          color: StudioTheme.surfaceElevated,
          onSelected: controller.setRightOutputTap,
          itemBuilder: (_) => _buildRightOutMenuItems(rightOutPatch, activeTapCode),
          child: badge,
        ),
      ),
    );
  }

  Widget _buildInsertionZone(
    int insertIndex, {
    required double badgeHeight,
    Patch? rightOutPatch,
    int activeTapCode = RightOutputTap.endOfChain,
  }) {
    final isRightOutTap = rightOutPatch != null &&
        activeTapCode >= RightOutputTap.input &&
        activeTapCode == insertIndex + 1;

    return DragTarget<Object>(
      key: Key('insertion_zone_$insertIndex'),
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        if (data is SlotReorderPayload) {
          if (!controller.canReorderSlots) return false;
          // In RTL layout, a slot dragged from fromIndex to insertion point insertIndex
          // shifts items so target position is fromIndex < insertIndex ? insertIndex - 1 : insertIndex.
          final targetIndex = data.fromIndex < insertIndex ? insertIndex - 1 : insertIndex;
          return targetIndex != data.fromIndex;
        }
        if (data is EffectDragPayload || data is EffectCatalogEntry) {
          return controller.canAddEffectSlot;
        }
        return false;
      },
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data is EffectDragPayload) {
          controller.insertEffectSlotAt(insertIndex, data.entry);
        } else if (data is EffectCatalogEntry) {
          controller.insertEffectSlotAt(insertIndex, data);
        } else if (data is SlotReorderPayload) {
          controller.reorderEffectSlots(data.fromIndex, insertIndex);
        }
      },
      builder: (context, candidateData, rejectedData) {
        final isHovered = candidateData.isNotEmpty;
        final width = isRightOutTap
            ? (isHovered ? 56.0 : 52.0)
            : (isHovered ? 32.0 : 18.0);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeInOut,
          width: width,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          child: Center(
            child: isHovered
                ? Container(
                    width: 5,
                    height: badgeHeight,
                    decoration: BoxDecoration(
                      color: StudioTheme.colorPrimaryAction,
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: [
                        BoxShadow(
                          color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.7),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  )
                : isRightOutTap
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildCableConnector(
                            isRtl: controller.connectionController.activeFamily.isSignalChainRightToLeft,
                          ),
                          const SizedBox(height: 4),
                          Tooltip(
                            message: 'R-Out Signal Tap — click to change',
                            child: PopupMenuButton<int>(
                              key: const Key('signal_chain_r_out_badge'),
                              color: StudioTheme.surfaceElevated,
                              onSelected: controller.setRightOutputTap,
                              itemBuilder: (_) => _buildRightOutMenuItems(
                                rightOutPatch,
                                activeTapCode,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: StudioTheme.colorPrimaryAction,
                                    width: 1,
                                  ),
                                ),
                                child: const Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.call_split,
                                      size: 13,
                                      color: StudioTheme.colorPrimaryAction,
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'R-OUT',
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 0.4,
                                        color: StudioTheme.colorPrimaryAction,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : _buildCableConnector(
                        isRtl: controller.connectionController.activeFamily.isSignalChainRightToLeft,
                      ),
          ),
        );
      },
    );
  }

  Widget _buildCableConnector({required bool isRtl}) {
    return Center(
      child: Icon(
        isRtl ? Icons.arrow_back : Icons.arrow_forward,
        size: 11,
        color: StudioTheme.surfaceBorderFocused,
      ),
    );
  }

  Widget _buildStompboxSlot(
    BuildContext context,
    EffectSlot slot,
    int index,
    bool isSelected,
    int totalSlots, {
    MissingEffectSlot? missingSlot,
    required double cardHeight,
  }) {
    final family = controller.connectionController.activeFamily;
    final def = EffectCatalogRegistry.getDefinition(family, slot.effectId);
    final categoryColor = StudioTheme.getCategoryColor(def.category);
    final isTouch = ResponsiveLayoutMetrics.isTouchPlatform(context);

    return DragTarget<Object>(
      key: Key('slot_drag_target_$index'),
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        if (data is SlotReorderPayload) {
          return data.fromIndex != index && controller.canReorderSlots;
        }
        if (data is EffectDragPayload || data is EffectCatalogEntry) {
          return true;
        }
        return false;
      },
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data is SlotReorderPayload) {
          controller.swapEffectSlots(data.fromIndex, index);
        } else if (data is EffectDragPayload) {
          controller.changeSlotEffect(index, data.entry.effectId);
        } else if (data is EffectCatalogEntry) {
          controller.changeSlotEffect(index, data.effectId);
        }
      },
      builder: (context, candidateData, rejectedData) {
        final isHovered = candidateData.isNotEmpty;

        final slotWidget = _buildSlotCardContent(
          context,
          slot: slot,
          index: index,
          isSelected: isSelected,
          totalSlots: totalSlots,
          categoryColor: categoryColor,
          def: def,
          isHovered: isHovered,
          missingSlot: missingSlot,
        );

        if (!controller.canReorderSlots) {
          return slotWidget;
        }

        final feedbackWidget = Material(
          elevation: 8,
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 164,
            height: cardHeight,
            child: _buildSlotCardContent(
              context,
              slot: slot,
              index: index,
              isSelected: true,
              totalSlots: totalSlots,
              categoryColor: categoryColor,
              def: def,
              isHovered: false,
              missingSlot: missingSlot,
              isDragging: true,
            ),
          ),
        );

        final childWhenDragging = Opacity(
          opacity: 0.35,
          child: slotWidget,
        );

        if (isTouch) {
          return LongPressDraggable<SlotReorderPayload>(
            key: Key('slot_draggable_$index'),
            data: SlotReorderPayload(index),
            feedback: feedbackWidget,
            childWhenDragging: childWhenDragging,
            child: slotWidget,
          );
        }

        return Draggable<SlotReorderPayload>(
          key: Key('slot_draggable_$index'),
          data: SlotReorderPayload(index),
          feedback: feedbackWidget,
          childWhenDragging: childWhenDragging,
          child: slotWidget,
        );
      },
    );
  }

  Widget _buildSlotCardContent(
    BuildContext context, {
    required EffectSlot slot,
    required int index,
    required bool isSelected,
    required int totalSlots,
    required Color categoryColor,
    required EffectDefinition def,
    required bool isHovered,
    MissingEffectSlot? missingSlot,
    bool isDragging = false,
  }) {
    final family = controller.connectionController.activeFamily;
    final deviceLabel = EffectCatalogRegistry.conciseModelLabel(family);
    final isMissingOnPedal = missingSlot != null;
    final borderColor = isHovered
        ? StudioTheme.colorPrimaryAction
        : isMissingOnPedal
            ? StudioTheme.colorWarning
            : (isSelected ? categoryColor : StudioTheme.surfaceBorder);
    final borderWidth =
        (isHovered || isSelected || isMissingOnPedal) ? 2.0 : 1.0;

    return InkWell(
      key: Key('effect_slot_$index'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => controller.selectSlot(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 164,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: isHovered
              ? StudioTheme.surfaceElevated
              : (isSelected
                  ? StudioTheme.surfaceElevated
                  : StudioTheme.surfaceElevated.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: borderColor,
            width: borderWidth,
          ),
          boxShadow: (isHovered || isSelected || isDragging || isMissingOnPedal)
              ? [
                  BoxShadow(
                    color: (isHovered
                            ? StudioTheme.colorPrimaryAction
                            : isMissingOnPedal
                                ? StudioTheme.colorWarning
                                : categoryColor)
                        .withValues(
                          alpha: (isMissingOnPedal && !isSelected && !isHovered)
                              ? 0.22
                              : 0.35,
                        ),
                    blurRadius: isHovered ? 12 : 8,
                    spreadRadius: isHovered ? 2 : 1,
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Slot # & Category Badge & Delete Slot
            Row(
              children: [
                Text(
                  '#${index + 1}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isSelected ? categoryColor : Colors.grey,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Tooltip(
                    message: def.category,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: categoryColor.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _formatSlotCategoryBadge(def.category),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.bold,
                          color: categoryColor,
                        ),
                      ),
                    ),
                  ),
                ),
                if (controller.canRemoveEffectSlot)
                  Tooltip(
                    message: 'Remove Effect Slot',
                    child: InkWell(
                      key: Key('delete_slot_$index'),
                      borderRadius: BorderRadius.circular(4),
                      onTap: () => controller.removeEffectSlot(index),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close, size: 15, color: Colors.grey),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),

            // Effect Name
            Text(
              slot.effectName.isEmpty ? def.name : slot.effectName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: slot.isEnabled ? Colors.white : Colors.grey,
              ),
            ),

            // Parameter Count, Missing Badge & Origin Badge
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${slot.parameters.length} params',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 9.5, color: Colors.grey),
                  ),
                ),
                if (isMissingOnPedal) ...[
                  const SizedBox(width: 4),
                  Tooltip(
                    message: missingSlot.originLabel != null
                        ? 'Not installed on connected $deviceLabel (${missingSlot.originLabel})'
                        : 'Not installed on connected $deviceLabel',
                    child: Container(
                      key: Key('missing_effect_badge_$index'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: StudioTheme.colorWarning.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: StudioTheme.colorWarning,
                          width: 0.9,
                        ),
                      ),
                      child: const Text(
                        'MISSING',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 8.0,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                          height: 1.1,
                          color: StudioTheme.colorWarning,
                        ),
                      ),
                    ),
                  ),
                ] else if (def.origin == EffectOrigin.crossModel ||
                    def.origin == EffectOrigin.custom) ...[
                  const SizedBox(width: 4),
                  Flexible(
                    child: EffectOriginBadge(
                      definition: def,
                      compact: true,
                    ),
                  ),
                ],
              ],
            ),
            const Spacer(),

            // Slot Action Controls: Move Left, Change Effect, Move Right
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Move Left (towards Output in RTL, towards Input in LTR)
                Tooltip(
                  message: 'Move Left',
                  child: InkWell(
                    key: Key('move_slot_left_$index'),
                    borderRadius: BorderRadius.circular(4),
                    onTap: (family.isSignalChainRightToLeft
                            ? index < totalSlots - 1
                            : index > 0) &&
                        controller.canReorderSlots
                        ? () => controller.swapEffectSlots(
                              index,
                              family.isSignalChainRightToLeft
                                  ? index + 1
                                  : index - 1,
                            )
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.arrow_back,
                        size: 16,
                        color: (family.isSignalChainRightToLeft
                                    ? index < totalSlots - 1
                                    : index > 0) &&
                                controller.canReorderSlots
                            ? Colors.white70
                            : Colors.white24,
                      ),
                    ),
                  ),
                ),

                // Change Effect Button
                Flexible(
                  child: InkWell(
                    key: Key('change_effect_slot_$index'),
                    borderRadius: BorderRadius.circular(4),
                    onTap: () async {
                      final selected = await EffectPickerDialog.show(
                        context: context,
                        deviceFamily: family,
                        currentEffectId: slot.effectId,
                        title: 'Change Slot #${index + 1} Effect',
                        editorController: controller,
                      );
                      if (selected != null) {
                        controller.changeSlotEffect(index, selected.effectId);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                      decoration: BoxDecoration(
                        color: StudioTheme.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? categoryColor.withValues(alpha: 0.5) : StudioTheme.surfaceBorder,
                        ),
                      ),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.find_replace, size: 12, color: Colors.grey),
                            SizedBox(width: 2),
                            Text(
                              'Replace',
                              style: TextStyle(fontSize: 9.5, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Move Right (towards Input in RTL, towards Output in LTR)
                Tooltip(
                  message: 'Move Right',
                  child: InkWell(
                    key: Key('move_slot_right_$index'),
                    borderRadius: BorderRadius.circular(4),
                    onTap: (family.isSignalChainRightToLeft
                            ? index > 0
                            : index < totalSlots - 1) &&
                        controller.canReorderSlots
                        ? () => controller.swapEffectSlots(
                              index,
                              family.isSignalChainRightToLeft
                                  ? index - 1
                                  : index + 1,
                            )
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.arrow_forward,
                        size: 16,
                        color: (family.isSignalChainRightToLeft
                                    ? index > 0
                                    : index < totalSlots - 1) &&
                                controller.canReorderSlots
                            ? Colors.white70
                            : Colors.white24,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),

            // LED & Bypass Footer Strip (entire row toggles bypass)
            Tooltip(
              message: slot.isEnabled ? 'Bypass Effect' : 'Enable Effect',
              child: InkWell(
                key: Key('toggle_slot_${index}_button'),
                borderRadius: BorderRadius.circular(4),
                onTap: () => controller.toggleSlotEnabled(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // LED Light (consistent active green / muted bypassed grey)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            key: Key('slot_led_dot_$index'),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: slot.isEnabled
                                  ? StudioTheme.colorActive
                                  : Colors.grey.shade700,
                              boxShadow: slot.isEnabled
                                  ? [
                                      BoxShadow(
                                        color: StudioTheme.colorActive.withValues(alpha: 0.8),
                                        blurRadius: 6,
                                        spreadRadius: 1,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            slot.isEnabled ? 'ON' : 'BYP',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              color: slot.isEnabled
                                  ? StudioTheme.colorActive
                                  : StudioTheme.colorNeutralMuted,
                            ),
                          ),
                        ],
                      ),

                      // Power Icon Indicator
                      Icon(
                        slot.isEnabled
                            ? Icons.power_settings_new
                            : Icons.power_settings_new_outlined,
                        size: 19,
                        color: slot.isEnabled
                            ? StudioTheme.colorActive
                            : StudioTheme.colorNeutralMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddEffectCard(BuildContext context) {
    final family = controller.connectionController.activeFamily;

    return DragTarget<Object>(
      key: const Key('add_slot_drag_target'),
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        return controller.canAddEffectSlot &&
            (data is EffectDragPayload || data is EffectCatalogEntry);
      },
      onAcceptWithDetails: (details) {
        final data = details.data;
        if (data is EffectDragPayload) {
          controller.addEffectSlot(effectId: data.entry.effectId);
        } else if (data is EffectCatalogEntry) {
          controller.addEffectSlot(effectId: data.effectId);
        }
      },
      builder: (context, candidateData, rejectedData) {
        final isHovered = candidateData.isNotEmpty;

        return InkWell(
          key: const Key('add_effect_slot_button'),
          borderRadius: BorderRadius.circular(8),
          onTap: () async {
            final selected = await EffectPickerDialog.show(
              context: context,
              deviceFamily: family,
              title: 'Add Effect to Signal Chain',
              editorController: controller,
            );
            if (selected != null) {
              controller.addEffectSlot(effectId: selected.effectId);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 130,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isHovered
                  ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.15)
                  : StudioTheme.surfaceElevated.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isHovered ? StudioTheme.colorPrimaryAction : StudioTheme.surfaceBorder,
                style: BorderStyle.solid,
                width: isHovered ? 2.5 : 1.5,
              ),
              boxShadow: isHovered
                  ? [
                      BoxShadow(
                        color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.35),
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: StudioTheme.colorPrimaryAction.withValues(alpha: 0.15),
                  ),
                  child: const Icon(
                    Icons.add,
                    size: 22,
                    color: StudioTheme.colorPrimaryAction,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '+ Add Effect',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: StudioTheme.colorPrimaryAction,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Max ${family.maxEffectSlots} slots',
                  style: const TextStyle(fontSize: 9.5, color: Colors.grey),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildConnectedMismatchBanner(
    BuildContext context, {
    required Patch patch,
    required PatchEffectCompatibilityReport compatibilityReport,
  }) {
    final activeFamily = controller.connectionController.activeFamily;
    final isCrossGen = controller.isLoadedPatchCrossGenerationMismatch;
    final hasMissing = compatibilityReport.hasMissingEffects;
    final message = isCrossGen
        ? 'Device mismatch: "${patch.name}" targets ${patch.deviceFamily.displayName}, '
            'while connected pedal is ${activeFamily.displayName}. '
            'Slots/effects may be incompatible and writing to this pedal is blocked.'
        : 'Device mismatch: "${patch.name}" targets ${patch.deviceFamily.displayName}, '
            'while connected pedal is ${activeFamily.displayName}. '
            'Slots or effects may differ or be missing'
            '${hasMissing ? ' (${compatibilityReport.missingSlots.length} missing)' : ''}.';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Container(
        key: const Key('connected_device_mismatch_banner'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: StudioTheme.colorWarning.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: StudioTheme.colorWarning),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: StudioTheme.colorWarning,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    message,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: StudioTheme.colorWarning,
                    ),
                  ),
                ),
              ],
            ),
            OutlinedButton.icon(
              key: const Key('device_mismatch_action_button'),
              icon: Icon(
                hasMissing ? Icons.find_replace : Icons.fact_check_outlined,
                size: 14,
              ),
              label: Text(
                hasMissing ? 'Replace Missing...' : 'Inspect Compatibility',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: StudioTheme.colorWarning,
                side: const BorderSide(color: StudioTheme.colorWarning),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () async {
                if (hasMissing) {
                  final firstMissingIdx = compatibilityReport.missingSlotIndices.first;
                  if (firstMissingIdx >= 0 && firstMissingIdx < patch.slots.length) {
                    controller.selectSlot(firstMissingIdx);
                    final selected = await EffectPickerDialog.show(
                      context: context,
                      deviceFamily: activeFamily,
                      currentEffectId: patch.slots[firstMissingIdx].effectId,
                      title: 'Replace Slot #${firstMissingIdx + 1} Effect',
                      editorController: controller,
                    );
                    if (selected != null) {
                      controller.changeSlotEffect(firstMissingIdx, selected.effectId);
                    }
                  }
                  return;
                }

                await showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    key: const Key('device_mismatch_inspect_dialog'),
                    backgroundColor: StudioTheme.surfaceElevated,
                    title: const Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: StudioTheme.colorWarning,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Cross-Device Compatibility',
                            style: TextStyle(fontSize: 15, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    content: Text(
                      'Preset Model: ${patch.deviceFamily.displayName} '
                      '(${patch.deviceFamily.generation.displayName})\n'
                      'Connected Hardware: ${activeFamily.displayName} '
                      '(${activeFamily.generation.displayName})\n'
                      'Compatibility: ${isCrossGen ? 'Different hardware generation (writes blocked)' : 'Same generation (model effects may differ)'}\n'
                      'Missing Effects: ${compatibilityReport.missingSlots.length}',
                      style: const TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.5),
                    ),
                    actions: [
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: StudioTheme.surfaceBorder,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _formatSlotCategoryBadge(String category) {
    final normalized = category.trim().toLowerCase();
    switch (normalized) {
      case 'overdrive/distortion':
        return 'OD / DIST';
      case 'dynamics/filter':
        return 'DYN / FLT';
      case 'filter/eq':
        return 'FILTER / EQ';
      case 'delay/reverb':
        return 'DLY / REV';
      case 'cabinet/ir':
        return 'CAB / IR';
      case 'amp/cab':
        return 'AMP / CAB';
      case 'pitch shift':
        return 'PITCH';
      default:
        return category.toUpperCase();
    }
  }
}
