import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/zd2/flst_seq_parser.dart';
import '../../core/zd2/zd2_category_remapper.dart';
import '../../core/zd2/zd2_parser.dart';
import '../../core/zd2/zem_effect_database.dart';
import '../../models/device_family.dart';
import '../../protocols/zoom_file_transfer_service.dart';
import '../../protocols/zoom_onboard_effect_manager.dart';
import '../help/zem_legend_content.dart';
import '../theme/studio_theme.dart';

/// Presentation styling and copy helpers for [ZemCompatibilityFlag].
class ZemCompatibilityStyle {
  final String fullLabel;
  final String compactCode;
  final Color color;
  final IconData icon;

  const ZemCompatibilityStyle({
    required this.fullLabel,
    required this.compactCode,
    required this.color,
    required this.icon,
  });

  /// Resolves the color-coded badge styling for [flag] (taking optional
  /// [isUnavailableByPriority] and [isCataloged] into account).
  static ZemCompatibilityStyle resolve(
    ZemCompatibilityFlag flag, {
    bool isCataloged = true,
    bool isUnavailableByPriority = false,
  }) {
    if (!isCataloged) {
      return const ZemCompatibilityStyle(
        fullLabel: 'Uncataloged',
        compactCode: '?',
        color: StudioTheme.colorBypass,
        icon: Icons.help_outline,
      );
    }

    if (flag == ZemCompatibilityFlag.incompatible || isUnavailableByPriority) {
      return const ZemCompatibilityStyle(
        fullLabel: 'Incompatible (n)',
        compactCode: 'n',
        color: StudioTheme.colorDisconnected,
        icon: Icons.block,
      );
    }

    switch (flag) {
      case ZemCompatibilityFlag.stock:
        return const ZemCompatibilityStyle(
          fullLabel: 'Stock (✔)',
          compactCode: '✔',
          color: StudioTheme.colorConnected,
          icon: Icons.verified_outlined,
        );
      case ZemCompatibilityFlag.compatible:
        return const ZemCompatibilityStyle(
          fullLabel: 'Compatible (c)',
          compactCode: 'c',
          color: StudioTheme.colorConnected,
          icon: Icons.check_circle_outline,
        );
      case ZemCompatibilityFlag.likelyCompatible:
        return const ZemCompatibilityStyle(
          fullLabel: 'Likely Compatible (pc)',
          compactCode: 'pc',
          color: StudioTheme.colorPrimaryAction,
          icon: Icons.check_circle_outline,
        );
      case ZemCompatibilityFlag.remap0xC:
        return const ZemCompatibilityStyle(
          fullLabel: '0xC Header Patch (rc)',
          compactCode: 'rc',
          color: StudioTheme.colorDirty,
          icon: Icons.build_circle_outlined,
        );
      case ZemCompatibilityFlag.likelyRemap0xC:
        return const ZemCompatibilityStyle(
          fullLabel: 'Likely 0xC Patch (prc)',
          compactCode: 'prc',
          color: StudioTheme.colorDirty,
          icon: Icons.build_circle_outlined,
        );
      case ZemCompatibilityFlag.incompatible:
        return const ZemCompatibilityStyle(
          fullLabel: 'Incompatible (n)',
          compactCode: 'n',
          color: StudioTheme.colorDisconnected,
          icon: Icons.block,
        );
      case ZemCompatibilityFlag.unknown:
        return const ZemCompatibilityStyle(
          fullLabel: 'Uncataloged',
          compactCode: '?',
          color: StudioTheme.colorBypass,
          icon: Icons.help_outline,
        );
    }
  }

  /// Builds a concise, human-readable tooltip explaining [flag] on [targetPedal].
  static String buildTooltip({
    required ZemCompatibilityFlag flag,
    required bool isCataloged,
    ZemPedalTarget? targetPedal,
    int? priority,
  }) {
    final isUnavailable = priority == ZemEffectVariant.unavailablePriority;
    final style = resolve(
      flag,
      isCataloged: isCataloged,
      isUnavailableByPriority: isUnavailable,
    );
    final targetSuffix =
        targetPedal != null ? ' on ${targetPedal.displayName}' : '';
    final explanation = !isCataloged
        ? 'Not cataloged in the offline ZEM compatibility database.'
        : (isUnavailable && flag != ZemCompatibilityFlag.incompatible
            ? 'Marked unavailable by ZEM priority 255$targetSuffix.'
            : flag.explanation);
    final priorityPart = priority != null
        ? ' (Priority: $priority${isUnavailable ? ' — unavailable' : ''})'
        : '';
    return '${style.fullLabel}$targetSuffix — $explanation$priorityPart';
  }
}

/// Color-coded pill displaying ZEM per-pedal compatibility status.
class ZemCompatibilityBadge extends StatelessWidget {
  final ZemCompatibilityFlag flag;
  final bool isCataloged;
  final int? priority;
  final ZemPedalTarget? targetPedal;
  final bool compact;

  const ZemCompatibilityBadge({
    super.key,
    required this.flag,
    this.isCataloged = true,
    this.priority,
    this.targetPedal,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isUnavailable = priority == ZemEffectVariant.unavailablePriority;
    final style = ZemCompatibilityStyle.resolve(
      flag,
      isCataloged: isCataloged,
      isUnavailableByPriority: isUnavailable,
    );
    final tooltip = ZemCompatibilityStyle.buildTooltip(
      flag: flag,
      isCataloged: isCataloged,
      targetPedal: targetPedal,
      priority: priority,
    );

    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 7,
        vertical: compact ? 1 : 2.5,
      ),
      decoration: BoxDecoration(
        color: style.color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: style.color.withValues(alpha: 0.72),
          width: 0.85,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            Icon(style.icon, size: 12, color: style.color),
            const SizedBox(width: 4),
          ],
          Text(
            compact ? style.compactCode : style.fullLabel,
            style: TextStyle(
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w800,
              color: style.color,
            ),
          ),
        ],
      ),
    );

    return Tooltip(message: tooltip, child: badge);
  }
}

/// Confirmed installation choices returned by [showZd2InstallConfirmationDialog].
class Zd2InstallConfirmationResult {
  final Zd2RemapPlan plan;
  final bool remapCategoryToDevice;
  final bool allowIncompatibleOverride;
  final bool isExactOverwrite;

  const Zd2InstallConfirmationResult({
    required this.plan,
    required this.remapCategoryToDevice,
    required this.allowIncompatibleOverride,
    required this.isExactOverwrite,
  });
}

/// Displays the unified ZEM-powered **Install Effect to Pedal** confirmation
/// dialog shared by `CustomEffectsDialog` and `HglArchiveBrowserDialog`.
///
/// Computes a live [Zd2RemapPlan] via [Zd2HeaderPatcher.planRemap], displays
/// the color-coded ZEM compatibility pill, explanation, priority weight,
/// transparent `0x0C` / `0x5F` / `0x60` binary patch preview with an `O` / `A`
/// override selector, and enforces the `n` / priority `255` guardrail checkbox
/// before returning a [Zd2InstallConfirmationResult] (or `null` if cancelled).
Future<Zd2InstallConfirmationResult?> showZd2InstallConfirmationDialog({
  required BuildContext context,
  required String normalizedFilename,
  required ParsedZd2Effect parsed,
  required Uint8List zd2Bytes,
  Uint8List? zicBytes,
  required DeviceFamily activeFamily,
  required List<FlstEffectEntry> installedFlstEntries,
  ZoomFlashStorageInfo? flashStorageInfo,
  ZemEffectDatabase? zemDatabase,
}) async {
  const int flashWarningThresholdBytes = 256 * 1024;

  final Uint8List? effectiveZicBytes =
      (zicBytes != null && zicBytes.isNotEmpty) ? zicBytes : null;
  final String? normalizedZicFilename = effectiveZicBytes != null
      ? Zd2Parser.deriveCompanionZicFilename(normalizedFilename)
      : null;

  final targetGen = activeFamily.generation;
  final targetPedal = ZemPedalTarget.fromDeviceFamily(activeFamily);
  final isFilenameValid = Zd2Parser.isValidPedalFilename(normalizedFilename);
  final isProtected =
      ZoomOnboardEffectManager.isProtectedFilename(normalizedFilename);
  final isSupportedTargetGen =
      targetGen == DeviceGeneration.zoomMsPlus ||
      targetGen == DeviceGeneration.zoomFour;

  // Baseline plan with category remapping enabled to inspect whether 0x5F
  // remapping actually changes the group byte for this pedal.
  final baselinePlanWithRemap = Zd2HeaderPatcher.planRemap(
    parsed: parsed,
    targetFamily: activeFamily,
    targetPedal: targetPedal,
    zemDatabase: zemDatabase,
    installedEntries: installedFlstEntries,
    sourceFilename: normalizedFilename,
    remapCategory: true,
    patchTargetMask: true,
  );
  final bool canRemapCategory = baselinePlanWithRemap.willPatchGroupByte;

  bool remapCategoryToDevice = canRemapCategory;
  ZemIndexChoice? userIndexOverride;
  bool allowIncompatibleOverride = false;
  bool overwriteConfirmed = false;

  final int totalIncomingBytes =
      zd2Bytes.length + (effectiveZicBytes?.length ?? 0);
  final int? projectedFree = flashStorageInfo != null
      ? flashStorageInfo.freeBytes - totalIncomingBytes
      : null;

  return showDialog<Zd2InstallConfirmationResult>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          final plan = Zd2HeaderPatcher.planRemap(
            parsed: parsed,
            targetFamily: activeFamily,
            targetPedal: targetPedal,
            zemDatabase: zemDatabase,
            installedEntries: installedFlstEntries,
            sourceFilename: normalizedFilename,
            forceOriginalIndex: userIndexOverride == ZemIndexChoice.original,
            forceAlternativeIndex:
                userIndexOverride == ZemIndexChoice.alternative,
            remapCategory: remapCategoryToDevice,
            patchTargetMask: true,
          );

          final ZemEffectVariant? variant = plan.zemVariant;
          final int? variantAltIndex =
              (variant != null && (variant.altIndex & 0xFFFFFFFF) != 0)
                  ? (variant.altIndex & 0xFFFFFFFF)
                  : null;
          final bool showIndexSelector =
              variant != null &&
              variantAltIndex != null &&
              variantAltIndex != (variant.index & 0xFFFFFFFF);

          // Live overwrite & collision evaluation against the effective post-patch
          // targetEffectId (so toggling O <-> A updates collision state live).
          final int effectiveTargetId = plan.targetEffectId & 0xFFFFFFFF;
          FlstEffectEntry? entryById;
          FlstEffectEntry? entryByFilename;
          for (final entry in installedFlstEntries) {
            if ((entry.intEffectId & 0xFFFFFFFF) == effectiveTargetId) {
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
                (entryByFilename.intEffectId & 0xFFFFFFFF) ==
                    effectiveTargetId) {
              isExactOverwrite = true;
            } else {
              collisionMessage =
                  'Cannot install "$normalizedFilename": effect ID '
                  '${plan.formattedTargetEffectId} is already assigned to '
                  '"${entryById.filename}", while filename "$normalizedFilename" '
                  'belongs to ${entryByFilename.effectId}. Remove the conflicting '
                  'effect first or rename the incoming file.';
            }
          } else if (entryById != null) {
            final altHint =
                showIndexSelector &&
                        plan.selectedIndexChoice == ZemIndexChoice.original
                    ? ' Switch to Alternative (A) below or remove "${entryById.filename}" first.'
                    : ' Remove "${entryById.filename}" first to replace it.';
            collisionMessage =
                'Cannot install "$normalizedFilename": effect ID '
                '${plan.formattedTargetEffectId} is already installed as '
                '"${entryById.filename}".$altHint';
          } else if (entryByFilename != null) {
            collisionMessage =
                'Cannot install "$normalizedFilename": this filename is already '
                'used by effect ${entryByFilename.effectId}. Rename the incoming '
                'file or remove the existing effect first.';
          }

          final bool breachesFloor =
              projectedFree != null &&
              !isExactOverwrite &&
              projectedFree < ZoomFlashSafetyPolicy.minFreeSpaceBytes;

          final bool requiresIncompatibleOverride =
              plan.isIncompatible || plan.isUnavailableByPriority;

          // Generation mismatch is authorized when 0x0C patching or explicit
          // ZEM incompatibility override handles the target mask conversion.
          final bool isGenCompatible =
              isSupportedTargetGen &&
              (parsed.generation == targetGen ||
                  plan.patchesTargetMask0xC ||
                  plan.compatibility.requires0xCPatch ||
                  requiresIncompatibleOverride);

          final bool hasBlockingIssue =
              !isFilenameValid ||
              isProtected ||
              !isGenCompatible ||
              collisionMessage != null ||
              breachesFloor;

          final bool canConfirm =
              !hasBlockingIssue &&
              (!isExactOverwrite || overwriteConfirmed) &&
              (!requiresIncompatibleOverride || allowIncompatibleOverride);

          // Category preview value (preserving exact strings expected by existing tests).
          final bool willRemapCategory = plan.willPatchGroupByte;
          final String targetCategoryName =
              plan.targetCategory?.hardwareName ??
              baselinePlanWithRemap.targetCategory?.hardwareName ??
              FlstSeqParser.groupNameForByte(plan.targetGroupByte);
          final String categoryPreviewValue;
          final Color? categoryPreviewColor;
          if (willRemapCategory) {
            categoryPreviewValue =
                '$targetCategoryName '
                '(${ZoomDeviceCategory.formatGroupByte(plan.targetGroupByte)}, '
                'remapped from ${ZoomDeviceCategory.formatGroupByte(plan.originalGroupByte)})';
            categoryPreviewColor = StudioTheme.colorConnected;
          } else if (canRemapCategory) {
            final origLabel = parsed.groupName.isNotEmpty
                ? parsed.groupName
                : FlstSeqParser.groupNameForByte(parsed.groupByte);
            categoryPreviewValue =
                '$origLabel (${ZoomDeviceCategory.formatGroupByte(parsed.groupByte)}, original)';
            categoryPreviewColor = null;
          } else if (plan.targetCategory != null) {
            categoryPreviewValue =
                '${plan.targetCategory!.hardwareName} '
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

          // Effect ID preview value (preserving '0xXXXXXXXX (unchanged)' when category
          // remaps without changing ID, while surfacing O -> A changes transparently).
          final String effectIdPreviewValue;
          final Color? effectIdPreviewColor;
          if (plan.willPatchEffectId) {
            final choiceLabel = plan.selectedIndexChoice ==
                    ZemIndexChoice.alternative
                ? 'Alternative A'
                : 'Original O';
            effectIdPreviewValue =
                '${plan.formattedOriginalEffectId} → ${plan.formattedTargetEffectId} ($choiceLabel)';
            effectIdPreviewColor = StudioTheme.colorPrimaryAction;
          } else if (willRemapCategory) {
            effectIdPreviewValue = '${plan.formattedTargetEffectId} (unchanged)';
            effectIdPreviewColor = null;
          } else if (plan.selectedIndexChoice != null) {
            final choiceLabel = plan.selectedIndexChoice ==
                    ZemIndexChoice.alternative
                ? 'Alternative A'
                : 'Original O';
            effectIdPreviewValue =
                '${plan.formattedTargetEffectId} ($choiceLabel)';
            effectIdPreviewColor = null;
          } else {
            effectIdPreviewValue = plan.formattedTargetEffectId;
            effectIdPreviewColor = null;
          }

          final String compatExplanation;
          if (variant == null) {
            compatExplanation =
                'Not listed in the ZEM compatibility database (homebrew or uncataloged .ZD2).';
          } else if (plan.isUnavailableByPriority &&
              plan.compatibility != ZemCompatibilityFlag.incompatible) {
            compatExplanation =
                '${plan.compatibility.explanation} Marked unavailable on '
                '${targetPedal?.displayName ?? activeFamily.displayName} '
                'by ZEM priority ${plan.priority}.';
          } else {
            compatExplanation = plan.compatibility.explanation;
          }

          final compatStyle = ZemCompatibilityStyle.resolve(
            plan.compatibility,
            isCataloged: variant != null,
            isUnavailableByPriority: plan.isUnavailableByPriority,
          );

          final String toggleCategoryLabel =
              baselinePlanWithRemap.targetCategory?.hardwareName ??
              FlstSeqParser.groupNameForByte(
                baselinePlanWithRemap.targetGroupByte,
              );

          return AlertDialog(
            key: const Key('install_confirm_dialog'),
            backgroundColor: StudioTheme.surfaceElevated,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 10,
            ),
            titlePadding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            actionsPadding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: StudioTheme.surfaceBorder),
            ),
            title: Row(
              children: [
                const Icon(
                  Icons.system_update_alt,
                  size: 18,
                  color: StudioTheme.colorHardwareAction,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Install Effect to Pedal',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  key: const Key('install_confirm_legend_button'),
                  icon: const Icon(
                    Icons.help_outline,
                    size: 18,
                    color: StudioTheme.colorPrimaryAction,
                  ),
                  tooltip: 'Custom Effects & ZEM Legend',
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  padding: EdgeInsets.zero,
                  onPressed: () => showZemLegendDialog(dialogContext),
                ),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. ZEM Compatibility Badge & Details
                    Container(
                      key: const Key('install_zem_compatibility_card'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: compatStyle.color.withValues(alpha: 0.09),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: compatStyle.color.withValues(alpha: 0.48),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ZemCompatibilityBadge(
                                key: const Key('install_zem_compatibility_badge'),
                                flag: plan.compatibility,
                                isCataloged: variant != null,
                                priority: plan.priority,
                                targetPedal: targetPedal,
                              ),
                              if (plan.priority != null)
                                Container(
                                  key: const Key('install_zem_priority_label'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: StudioTheme.surface,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: StudioTheme.surfaceBorder,
                                    ),
                                  ),
                                  child: Text(
                                    plan.isUnavailableByPriority
                                        ? 'Priority: ${plan.priority} (unavailable)'
                                        : 'Priority: ${plan.priority}',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: plan.isUnavailableByPriority
                                          ? StudioTheme.colorDisconnected
                                          : Colors.white70,
                                    ),
                                  ),
                                ),
                              if (targetPedal != null)
                                Text(
                                  'Target: ${targetPedal.displayName}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.white60,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            compatExplanation,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Colors.white70,
                              height: 1.25,
                            ),
                          ),
                          if (plan.priority != null) ...[
                            const SizedBox(height: 2),
                            const Text(
                              'Priority (0–255): lower numbers are preferred; 255 means unavailable.',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.white54,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),

                    // 2. Effect Metadata Summary
                    _InstallPreviewRow(
                      label: 'Effect Name',
                      value: variant != null &&
                              variant.name.isNotEmpty &&
                              !parsed.hasResolvedName
                          ? variant.name
                          : parsed.name,
                    ),
                    _InstallPreviewRow(
                      label: 'Filename',
                      value: normalizedFilename,
                      monospace: true,
                      valueColor: (!isFilenameValid || isProtected)
                          ? StudioTheme.colorDisconnected
                          : null,
                    ),
                    _InstallPreviewRow(
                      label: 'Companion Icon',
                      value: normalizedZicFilename != null
                          ? '$normalizedZicFilename (${ZoomFlashStorageInfo.formatByteCount(effectiveZicBytes!.length)})'
                          : 'None',
                      monospace: normalizedZicFilename != null,
                      valueColor: normalizedZicFilename != null
                          ? StudioTheme.colorConnected
                          : Colors.white54,
                    ),
                    _InstallPreviewRow(
                      label: 'Category',
                      value: categoryPreviewValue,
                      valueColor: categoryPreviewColor,
                    ),
                    _InstallPreviewRow(
                      label: 'Effect ID',
                      value: effectIdPreviewValue,
                      monospace: true,
                      valueColor: effectIdPreviewColor,
                    ),
                    _InstallPreviewRow(
                      label: 'Version',
                      value: parsed.version?.isNotEmpty == true
                          ? 'v${parsed.version}'
                          : '—',
                    ),
                    _InstallPreviewRow(
                      label: 'Generation',
                      value:
                          '${_generationBadgeLabel(parsed.generation)} '
                          '(Pedal: ${_generationBadgeLabel(targetGen)})',
                      valueColor: isGenCompatible
                          ? (plan.patchesTargetMask0xC
                              ? StudioTheme.colorDirty
                              : StudioTheme.colorConnected)
                          : StudioTheme.colorDirty,
                    ),
                    _InstallPreviewRow(
                      label: 'Total Size',
                      value: normalizedZicFilename != null
                          ? '${ZoomFlashStorageInfo.formatByteCount(totalIncomingBytes)} '
                              '(.ZD2 ${ZoomFlashStorageInfo.formatByteCount(zd2Bytes.length)} + '
                              '.ZIC ${ZoomFlashStorageInfo.formatByteCount(effectiveZicBytes!.length)})'
                          : ZoomFlashStorageInfo.formatByteCount(
                              zd2Bytes.length,
                            ),
                    ),
                    if (flashStorageInfo != null)
                      _InstallPreviewRow(
                        label: 'Free Flash',
                        value:
                            '${ZoomFlashStorageInfo.formatByteCount(flashStorageInfo.freeBytes)} '
                            '→ ~${ZoomFlashStorageInfo.formatByteCount(math.max(0, projectedFree!))} projected',
                        valueColor: breachesFloor
                            ? StudioTheme.colorDisconnected
                            : (projectedFree < flashWarningThresholdBytes
                                ? StudioTheme.colorDirty
                                : StudioTheme.colorConnected),
                      )
                    else
                      const _InstallPreviewRow(
                        label: 'Free Flash',
                        value: 'Will be verified before writing (100 KiB floor)',
                        valueColor: Colors.white70,
                      ),

                    // 3. Category 0x5F remap toggle (kept near top so it's immediately reachable)
                    if (canRemapCategory && !hasBlockingIssue) ...[
                      const SizedBox(height: 6),
                      Material(
                        color: StudioTheme.colorConnected.withValues(
                          alpha: 0.08,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: StudioTheme.colorConnected.withValues(
                              alpha: 0.45,
                            ),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 2,
                          ),
                          child: SwitchListTile(
                            key: const Key('install_remap_category_toggle'),
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            contentPadding: EdgeInsets.zero,
                            activeThumbColor: StudioTheme.colorConnected,
                            value: remapCategoryToDevice,
                            onChanged: (v) => setDialogState(
                              () => remapCategoryToDevice = v,
                            ),
                            title: Text(
                              'Place in native category on pedal ($toggleCategoryLabel)',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            subtitle: const Text(
                              'Places this effect in your pedal\'s native category menu in memory. Your local .ZD2 file stays untouched.',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],

                    // 4. Transparent Binary Patch Preview & O/A Selector
                    if (plan.requiresAnyPatch ||
                        showIndexSelector ||
                        plan.groupResolvedFromZem ||
                        plan.collisionResolvedWithAltIndex) ...[
                      const SizedBox(height: 6),
                      _buildBinaryPatchPreviewCard(
                        plan: plan,
                        targetPedal: targetPedal,
                        activeFamily: activeFamily,
                        targetCategoryName: targetCategoryName,
                        showIndexSelector: showIndexSelector,
                        userIndexOverride: userIndexOverride,
                        onSelectIndexChoice: (choice) {
                          setDialogState(() {
                            userIndexOverride = choice;
                            overwriteConfirmed = false;
                          });
                        },
                      ),
                    ],

                    // 5. Blocking validation errors
                    if (!isFilenameValid) ...[
                      const SizedBox(height: 6),
                      _buildInstallAlertBox(
                        color: StudioTheme.colorDirty,
                        icon: Icons.info_outline,
                        text:
                            '"$normalizedFilename" is not a valid Zoom 8.3 filename. '
                            'Rename the file to 1–8 uppercase letters, numbers, or underscores ending in .ZD2 (for example, MY_FX.ZD2).',
                      ),
                    ],
                    if (isProtected) ...[
                      const SizedBox(height: 6),
                      _buildInstallAlertBox(
                        color: StudioTheme.colorDirty,
                        icon: Icons.lock_outline,
                        text:
                            '"$normalizedFilename" is a protected Zoom system file and cannot be overwritten. '
                            'Select a different effect file instead.',
                      ),
                    ],
                    if (!isGenCompatible) ...[
                      const SizedBox(height: 6),
                      _buildInstallAlertBox(
                        color: StudioTheme.colorDirty,
                        icon: Icons.info_outline,
                        text:
                            'This .ZD2 targets ${_generationBadgeLabel(parsed.generation)}, while the connected pedal is '
                            '${activeFamily.displayName} (${_generationBadgeLabel(targetGen)}). '
                            'Choose a ${_generationBadgeLabel(targetGen)} .ZD2 file to install on this pedal.',
                      ),
                    ],
                    if (collisionMessage != null) ...[
                      const SizedBox(height: 6),
                      _buildInstallAlertBox(
                        key: const Key('install_collision_warning_banner'),
                        color: StudioTheme.colorDirty,
                        icon: Icons.info_outline,
                        text: collisionMessage,
                      ),
                    ],
                    if (breachesFloor) ...[
                      const SizedBox(height: 6),
                      _buildInstallAlertBox(
                        color: StudioTheme.colorDirty,
                        icon: Icons.storage,
                        text:
                            'Not enough free flash space: installing here would leave less than the 100 KiB safety reserve. '
                            'Remove an unused effect on the pedal first to free space.',
                      ),
                    ],

                    // 6. ZEM Incompatible (n / Priority 255) Guardrail
                    if (requiresIncompatibleOverride && !hasBlockingIssue) ...[
                      const SizedBox(height: 6),
                      Material(
                        key: const Key('install_zem_incompatible_banner'),
                        color: StudioTheme.colorDisconnected.withValues(
                          alpha: 0.14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: StudioTheme.colorDisconnected.withValues(
                              alpha: 0.8,
                            ),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(
                                    Icons.warning_amber_rounded,
                                    size: 18,
                                    color: StudioTheme.colorDisconnected,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Incompatible in ZEM database: "$normalizedFilename" is '
                                      '${plan.compatibility == ZemCompatibilityFlag.incompatible ? 'marked incompatible (n)' : 'marked unavailable'}'
                                      '${plan.isUnavailableByPriority ? ' (priority ${plan.priority})' : ''} '
                                      'for ${targetPedal?.displayName ?? activeFamily.displayName}. '
                                      'Installing an incompatible DSP binary (such as an 88 kHz variant) '
                                      'may fail to load, produce silence, or crash the pedal.',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              CheckboxListTile(
                                key: const Key(
                                  'install_incompatible_override_checkbox',
                                ),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                activeColor: StudioTheme.colorDisconnected,
                                value: allowIncompatibleOverride,
                                onChanged: (v) => setDialogState(
                                  () => allowIncompatibleOverride = v ?? false,
                                ),
                                title: const Text(
                                  'Install anyway (marked incompatible in ZEM database)',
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
                      ),
                    ],

                    // 7. Exact Overwrite confirmation
                    if (isExactOverwrite && !hasBlockingIssue) ...[
                      const SizedBox(height: 8),
                      _buildInstallAlertBox(
                        color: StudioTheme.colorDirty,
                        icon: Icons.warning_amber_rounded,
                        text:
                            '"$normalizedFilename" (${plan.formattedTargetEffectId}) is already installed '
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

                    // 8. Missing .ZIC note
                    if (normalizedZicFilename == null && !hasBlockingIssue) ...[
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
                          border: Border.all(color: StudioTheme.surfaceBorder),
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

                    // 9. Safety notice
                    const SizedBox(height: 10),
                    _buildInstallAlertBox(
                      color: StudioTheme.colorHardwareAction,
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
                onPressed: () => Navigator.of(dialogContext).pop(null),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                key: const Key('confirm_install_to_pedal_button'),
                icon: const Icon(Icons.upload, size: 15),
                label: Text(
                  isExactOverwrite ? 'Overwrite on Pedal' : 'Install to Pedal',
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: requiresIncompatibleOverride
                      ? StudioTheme.colorDisconnected
                      : (isExactOverwrite
                          ? StudioTheme.colorDirty
                          : StudioTheme.colorHardwareAction),
                  foregroundColor: requiresIncompatibleOverride
                      ? Colors.white
                      : Colors.black,
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: canConfirm
                    ? () => Navigator.of(dialogContext).pop(
                          Zd2InstallConfirmationResult(
                            plan: plan,
                            remapCategoryToDevice:
                                canRemapCategory && remapCategoryToDevice,
                            allowIncompatibleOverride:
                                requiresIncompatibleOverride &&
                                allowIncompatibleOverride,
                            isExactOverwrite: isExactOverwrite,
                          ),
                        )
                    : null,
              ),
            ],
          );
        },
      );
    },
  );
}

Widget _buildBinaryPatchPreviewCard({
  required Zd2RemapPlan plan,
  required ZemPedalTarget? targetPedal,
  required DeviceFamily activeFamily,
  required String targetCategoryName,
  required bool showIndexSelector,
  required ZemIndexChoice? userIndexOverride,
  required ValueChanged<ZemIndexChoice> onSelectIndexChoice,
}) {
  final variant = plan.zemVariant;
  final pedalLabel = targetPedal?.displayName ?? activeFamily.displayName;
  final orig0xC = FlstSeqParser.formatEffectId(plan.originalIndex0xC);
  final target0xC = FlstSeqParser.formatEffectId(plan.targetIndex0xC);
  final origGroupHex = ZoomDeviceCategory.formatGroupByte(
    plan.originalGroupByte,
  );
  final targetGroupHex = ZoomDeviceCategory.formatGroupByte(
    plan.targetGroupByte,
  );

  final String indexModeText;
  if (plan.selectedIndexChoice == ZemIndexChoice.alternative) {
    indexModeText = 'Alternative (A) • ${plan.formattedTargetEffectId}';
  } else if (plan.selectedIndexChoice == ZemIndexChoice.original) {
    indexModeText = 'Original (O) • ${plan.formattedTargetEffectId}';
  } else {
    indexModeText = plan.formattedTargetEffectId;
  }

  final String summaryLine;
  if (plan.patchesTargetMask0xC) {
    summaryLine =
        'Adapts effect header for $pedalLabel and places it in $targetCategoryName in memory. Your local .ZD2 file stays untouched.';
  } else if (plan.willPatchGroupByte) {
    summaryLine =
        'Places this effect in your pedal\'s native $targetCategoryName menu in memory. Your local .ZD2 file stays untouched.';
  } else if (plan.willPatchEffectId) {
    summaryLine =
        'Updates Effect ID in memory to match $pedalLabel without modifying your local .ZD2 file.';
  } else {
    summaryLine =
        'Ready for $pedalLabel with no header modifications required.';
  }

  return Container(
    key: const Key('install_binary_patch_preview'),
    padding: const EdgeInsets.all(9),
    decoration: BoxDecoration(
      color: StudioTheme.surface,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: plan.requiresAnyPatch
            ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.45)
            : StudioTheme.surfaceBorder,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.memory_outlined,
              size: 14,
              color: plan.requiresAnyPatch
                  ? StudioTheme.colorPrimaryAction
                  : Colors.white60,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                plan.requiresAnyPatch
                    ? 'Automatic Pedal Adaptations'
                    : 'Effect ID & Compatibility',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
            Text(
              plan.requiresAnyPatch ? 'In memory only' : 'No patch needed',
              style: TextStyle(
                fontSize: 9.5,
                color: plan.requiresAnyPatch
                    ? StudioTheme.colorPrimaryAction
                    : Colors.white54,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          summaryLine,
          style: const TextStyle(
            fontSize: 10.5,
            color: Colors.white70,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 4),

        // Collision auto-resolution or ZEM A recommendation callout
        if (plan.collisionResolvedWithAltIndex)
          Padding(
            key: const Key('install_collision_auto_resolved_note'),
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              'Auto-switched O → A to avoid FLST_SEQ.ZT2 ID collision with '
              '${plan.collidingEntry?.filename ?? 'an installed effect'}.',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: StudioTheme.colorConnected,
              ),
            ),
          )
        else if (plan.defaultIndexChoice == ZemIndexChoice.alternative &&
            plan.selectedIndexChoice == ZemIndexChoice.alternative)
          Padding(
            key: const Key('install_zem_recommends_alt_note'),
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              'ZEM recommends Alternative (A) ID on $pedalLabel to prevent cross-model ID collisions.',
              style: const TextStyle(
                fontSize: 10.5,
                color: StudioTheme.colorPrimaryAction,
              ),
            ),
          )
        else if (userIndexOverride != null &&
            plan.defaultIndexChoice != null &&
            userIndexOverride != plan.defaultIndexChoice)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              'Manual override (${userIndexOverride.rawCode}); ZEM recommends ${plan.defaultIndexChoice!.rawCode} on $pedalLabel.',
              style: const TextStyle(
                fontSize: 10.5,
                color: StudioTheme.colorDirty,
              ),
            ),
          ),

        // Compact O / A selector control (kept visible for collision control)
        if (showIndexSelector && variant != null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'ID Mode:',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
              ChoiceChip(
                key: const Key('install_index_choice_o'),
                label: Text(
                  'Original (O) ${variant.formattedIndex}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: plan.selectedIndexChoice == ZemIndexChoice.original,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onSelectIndexChoice(ZemIndexChoice.original),
              ),
              ChoiceChip(
                key: const Key('install_index_choice_a'),
                label: Text(
                  'Alternative (A) ${variant.formattedAltIndex}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected:
                    plan.selectedIndexChoice == ZemIndexChoice.alternative,
                visualDensity: VisualDensity.compact,
                onSelected: (_) =>
                    onSelectIndexChoice(ZemIndexChoice.alternative),
              ),
            ],
          ),
        ],

        // Collapsible Technical Details (raw hex offsets & CRC32)
        const SizedBox(height: 4),
        const Divider(color: StudioTheme.surfaceBorder, height: 1),
        ExpansionTile(
          key: const Key('install_technical_details_tile'),
          initiallyExpanded: false,
          dense: true,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 4, bottom: 2),
          shape: const Border(),
          collapsedShape: const Border(),
          iconColor: StudioTheme.colorPrimaryAction,
          collapsedIconColor: StudioTheme.colorNeutralMuted,
          title: const Text(
            'Technical Details',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: StudioTheme.colorNeutralText,
            ),
          ),
          subtitle: Text(
            plan.requiresAnyPatch
                ? 'Header patch bytes (0x0C / 0x5F / 0x60) & CRC32'
                : 'Header bytes & Effect ID',
            style: const TextStyle(
              fontSize: 10,
              color: StudioTheme.colorNeutralMuted,
            ),
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  plan.requiresAnyPatch
                      ? 'CRC32 recomputed in memory'
                      : 'No binary patch needed',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontFamily: 'monospace',
                    color: plan.requiresAnyPatch
                        ? StudioTheme.colorPrimaryAction
                        : Colors.white54,
                  ),
                ),
              ),
            ),
            if (plan.patchesTargetMask0xC)
              Padding(
                key: const Key('install_patch_0xc_preview'),
                padding: const EdgeInsets.only(bottom: 4),
                child: _PatchPreviewLine(
                  offsetLabel: '0x0C Mask',
                  value: '$orig0xC → $target0xC',
                  valueColor: StudioTheme.colorDirty,
                ),
              ),
            Padding(
              key: const Key('install_patch_0x5f_preview'),
              padding: const EdgeInsets.only(bottom: 4),
              child: _PatchPreviewLine(
                offsetLabel: '0x5F Category',
                value: plan.willPatchGroupByte
                    ? '$origGroupHex → $targetGroupHex ($targetCategoryName)'
                        '${plan.groupResolvedFromZem ? ' • ZEM Types ZD2' : ''}'
                    : '$targetGroupHex ($targetCategoryName)'
                        '${plan.groupResolvedFromZem ? ' • ZEM Types ZD2' : ''}',
                valueColor: plan.willPatchGroupByte
                    ? StudioTheme.colorConnected
                    : Colors.white70,
              ),
            ),
            Padding(
              key: const Key('install_patch_0x60_preview'),
              padding: const EdgeInsets.only(bottom: 2),
              child: _PatchPreviewLine(
                offsetLabel: '0x60 Effect ID',
                value: plan.willPatchEffectId
                    ? '${plan.formattedOriginalEffectId} → $indexModeText'
                    : indexModeText,
                valueColor: plan.willPatchEffectId
                    ? StudioTheme.colorPrimaryAction
                    : Colors.white70,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _PatchPreviewLine extends StatelessWidget {
  final String offsetLabel;
  final String value;
  final Color valueColor;

  const _PatchPreviewLine({
    required this.offsetLabel,
    required this.value,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 88,
          child: Text(
            offsetLabel,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              color: Colors.grey,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _InstallPreviewRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool monospace;

  const _InstallPreviewRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.monospace = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11,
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

Widget _buildInstallAlertBox({
  Key? key,
  required Color color,
  required IconData icon,
  required String text,
}) {
  return Container(
    key: key,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
      ],
    ),
  );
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
