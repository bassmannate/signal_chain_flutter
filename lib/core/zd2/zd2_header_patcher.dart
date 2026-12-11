import 'dart:typed_data';

import '../../models/device_family.dart';
import 'flst_seq_parser.dart';
import 'zd2_category_remapper.dart';
import 'zd2_parser.dart';
import 'zem_effect_database.dart';

/// Rich immutable plan describing all in-memory `.ZD2` header patches and
/// compatibility metadata for installing a [ParsedZd2Effect] onto a target Zoom
/// hardware pedal.
///
/// Combines:
/// - Parsed `.ZD2` header fields (`targetMask` at `0x0C`, `groupByte` at `0x5F`,
///   `intEffectId` at `0x60`)
/// - Optional [ZemEffectDatabase] variant lookup (`compatibility`, `priority`,
///   `index` vs `altIndex`, `Types ZD2` hardware group byte)
/// - Optional live `FLST_SEQ.ZT2` entries for automatic `O` -> `A` Effect ID
///   collision resolution
/// - Optional explicit caller overrides (`forceOriginalIndex` /
///   `forceAlternativeIndex`) for UI toggles
class Zd2RemapPlan {
  /// Original parsed `.ZD2` effect metadata prior to patching.
  final ParsedZd2Effect parsed;

  /// Target hardware device family.
  final DeviceFamily targetFamily;

  /// Target ZEM pedal identifier (derived from [targetFamily] when omitted).
  final ZemPedalTarget? targetPedal;

  /// Matched ZEM effect variant, or `null` for uncataloged / homebrew `.ZD2` files.
  final ZemEffectVariant? zemVariant;

  /// Normalized uppercase target `.ZD2` filename (e.g., `'COMP.ZD2'`), if known.
  final String? sourceFilename;

  /// Per-pedal compatibility classification from ZEM (`✔`, `c`, `pc`, `rc`,
  /// `prc`, `n`, or `unknown`).
  final ZemCompatibilityFlag compatibility;

  /// Per-pedal variant selection priority (`0..255`; `255` = unavailable), or
  /// `null` when uncataloged.
  final int? priority;

  /// Original `uint32le` target mask at `.ZD2` offset `0x0C`.
  final int originalTargetMaskLe;

  /// Target `uint32le` target mask to write at `.ZD2` offset `0x0C` (e.g.,
  /// `0x00000090` for big-endian `0x90000000`, `0x000000A0` for `0xA0000000`).
  final int targetMaskLe;

  /// Original 1-byte hardware category group at `.ZD2` offset `0x5F`.
  final int originalGroupByte;

  /// Effective 1-byte hardware category group to write at `.ZD2` offset `0x5F`.
  final int targetGroupByte;

  /// Matched native hardware category descriptor on [targetFamily], if any.
  final ZoomDeviceCategory? targetCategory;

  /// True when [targetGroupByte] was resolved via ZEM's `Types ZD2` table
  /// rather than semantic category fallback.
  final bool groupResolvedFromZem;

  /// Original 32-bit unsigned Effect ID at `.ZD2` offset `0x60`.
  final int originalEffectId;

  /// Effective 32-bit unsigned Effect ID to write at `.ZD2` offset `0x60`.
  final int targetEffectId;

  /// ZEM's default `O` vs `A` index choice for [targetPedal], if recorded.
  final ZemIndexChoice? defaultIndexChoice;

  /// Effective `O` vs `A` index choice selected by this plan, or `null` for
  /// uncataloged `.ZD2` files.
  final ZemIndexChoice? selectedIndexChoice;

  /// True when the initially chosen original (`O`) ID collided with a different
  /// installed filename in `FLST_SEQ.ZT2` and the plan automatically switched
  /// to `zemVariant.altIndex` (`A`).
  final bool collisionResolvedWithAltIndex;

  /// True when [targetEffectId] still collides with a different installed
  /// filename in `FLST_SEQ.ZT2` (e.g., both `O` and `A` are occupied, or
  /// [forceOriginalIndex] prevented automatic fallback).
  final bool hasUnresolvedIdCollision;

  /// Existing `FLST_SEQ.ZT2` entry that collided with the initially selected
  /// Effect ID (if any).
  final FlstEffectEntry? collidingEntry;

  /// Caller override forcing the original (`O`) Effect ID.
  final bool forceOriginalIndex;

  /// Caller override forcing the alternative (`A`) Effect ID.
  final bool forceAlternativeIndex;

  /// Whether category (`0x5F`) remapping was enabled for this plan.
  final bool remapCategory;

  /// Whether target mask (`0x0C`) patching was enabled for this plan.
  final bool patchTargetMask;

  const Zd2RemapPlan({
    required this.parsed,
    required this.targetFamily,
    required this.targetPedal,
    required this.zemVariant,
    required this.sourceFilename,
    required this.compatibility,
    required this.priority,
    required this.originalTargetMaskLe,
    required this.targetMaskLe,
    required this.originalGroupByte,
    required this.targetGroupByte,
    required this.targetCategory,
    required this.groupResolvedFromZem,
    required this.originalEffectId,
    required this.targetEffectId,
    required this.defaultIndexChoice,
    required this.selectedIndexChoice,
    required this.collisionResolvedWithAltIndex,
    required this.hasUnresolvedIdCollision,
    required this.collidingEntry,
    this.forceOriginalIndex = false,
    this.forceAlternativeIndex = false,
    this.remapCategory = true,
    this.patchTargetMask = true,
  });

  /// True when [priority] is `255` (`ZemEffectVariant.unavailablePriority`).
  bool get isUnavailableByPriority =>
      priority == ZemEffectVariant.unavailablePriority;

  /// True when ZEM marks this variant incompatible (`n`) or unavailable (`255`)
  /// on [targetPedal].
  bool get isIncompatible =>
      compatibility == ZemCompatibilityFlag.incompatible ||
      isUnavailableByPriority;

  /// True when ZEM considers this variant installable (or it is uncataloged and
  /// not marked incompatible/unavailable).
  bool get isInstallable =>
      !isIncompatible &&
      (zemVariant == null || targetPedal == null || compatibility.isInstallable);

  /// True when bytes `0x0C..0x10` (`targetMask`) will be patched in memory.
  bool get willPatchTargetMask =>
      patchTargetMask &&
      (targetMaskLe & 0xFFFFFFFF) != (originalTargetMaskLe & 0xFFFFFFFF);

  /// Alias for [willPatchTargetMask] indicating whether `.ZD2` header bytes
  /// `0x0C..0x10` will be patched in memory.
  bool get patchesTargetMask0xC => willPatchTargetMask;

  /// True when byte `0x5F` (`groupByte`) will be patched in memory.
  bool get willPatchGroupByte =>
      remapCategory && (targetGroupByte & 0xFF) != (originalGroupByte & 0xFF);

  /// True when bytes `0x60..0x64` (`intEffectId`) will be patched in memory.
  bool get willPatchEffectId =>
      (targetEffectId & 0xFFFFFFFF) != (originalEffectId & 0xFFFFFFFF);

  /// True when any `.ZD2` header field (`0x0C`, `0x5F`, or `0x60`) requires
  /// in-memory patching and CRC32 recalculation.
  bool get requiresAnyPatch =>
      willPatchTargetMask || willPatchGroupByte || willPatchEffectId;

  /// Big-endian file-order notation for [originalTargetMaskLe] (e.g., `0x07000000`).
  int get originalIndex0xC => ZemEffectDatabase.byteSwap32(originalTargetMaskLe);

  /// Big-endian file-order notation for [targetMaskLe] (e.g., `0x90000000`).
  int get targetIndex0xC => ZemEffectDatabase.byteSwap32(targetMaskLe);

  /// Formatted uppercase `'0xXXXXXXXX'` string for [originalEffectId].
  String get formattedOriginalEffectId =>
      FlstSeqParser.formatEffectId(originalEffectId);

  /// Formatted uppercase `'0xXXXXXXXX'` string for [targetEffectId].
  String get formattedTargetEffectId =>
      FlstSeqParser.formatEffectId(targetEffectId);

  /// Re-evaluates Effect ID (`O` vs `A`) collision resolution against live
  /// [entries] from `FLST_SEQ.ZT2` while preserving all resolved ZEM metadata,
  /// target mask, category mapping, and caller overrides.
  Zd2RemapPlan reconcileWithFlstEntries(
    Iterable<FlstEffectEntry> entries, {
    String? sourceFilename,
  }) {
    final effectiveFilename = _normalizeOptionalFilename(
      sourceFilename ?? this.sourceFilename ?? parsed.sourceFilename,
    );
    final resolvedId = Zd2HeaderPatcher._resolveEffectIdSelection(
      parsed: parsed,
      zemVariant: zemVariant,
      targetPedal: targetPedal,
      installedEntries: entries,
      normalizedFilename: effectiveFilename,
      forceOriginalIndex: forceOriginalIndex,
      forceAlternativeIndex: forceAlternativeIndex,
    );

    return Zd2RemapPlan(
      parsed: parsed,
      targetFamily: targetFamily,
      targetPedal: targetPedal,
      zemVariant: zemVariant,
      sourceFilename: effectiveFilename,
      compatibility: compatibility,
      priority: priority,
      originalTargetMaskLe: originalTargetMaskLe,
      targetMaskLe: targetMaskLe,
      originalGroupByte: originalGroupByte,
      targetGroupByte: targetGroupByte,
      targetCategory: targetCategory,
      groupResolvedFromZem: groupResolvedFromZem,
      originalEffectId: originalEffectId,
      targetEffectId: resolvedId.targetEffectId,
      defaultIndexChoice: resolvedId.defaultIndexChoice,
      selectedIndexChoice: resolvedId.selectedIndexChoice,
      collisionResolvedWithAltIndex: resolvedId.collisionResolvedWithAltIndex,
      hasUnresolvedIdCollision: resolvedId.hasUnresolvedIdCollision,
      collidingEntry: resolvedId.collidingEntry,
      forceOriginalIndex: forceOriginalIndex,
      forceAlternativeIndex: forceAlternativeIndex,
      remapCategory: remapCategory,
      patchTargetMask: patchTargetMask,
    );
  }
}

/// Immutable result of applying a [Zd2RemapPlan] to a `.ZD2` binary buffer in
/// memory via [Zd2HeaderPatcher.applyPlan] or [Zd2HeaderPatcher.patchForDevice].
class Zd2PatchResult {
  /// Resulting `.ZD2` bytes: a freshly allocated patched copy when [wasPatched]
  /// is `true`, or the exact original [Uint8List] untouched when `false`.
  final Uint8List bytes;

  /// Re-parsed & verified `.ZD2` metadata corresponding to [bytes].
  final ParsedZd2Effect parsedEffect;

  /// Plan applied to produce this result.
  final Zd2RemapPlan plan;

  /// True when at least one header field (`0x0C`, `0x5F`, or `0x60`) was
  /// patched and the header CRC32 (`0x08`) was recalculated.
  final bool wasPatched;

  /// True when offset `0x0C..0x10` (`targetMask`) was rewritten.
  final bool patchedTargetMask;

  /// True when offset `0x5F` (`groupByte`) was rewritten.
  final bool patchedGroupByte;

  /// True when offset `0x60..0x64` (`intEffectId`) was rewritten.
  final bool patchedEffectId;

  const Zd2PatchResult({
    required this.bytes,
    required this.parsedEffect,
    required this.plan,
    required this.wasPatched,
    required this.patchedTargetMask,
    required this.patchedGroupByte,
    required this.patchedEffectId,
  });
}

/// Pure-Dart in-memory `.ZD2` binary header planner and patcher powered by
/// [ZemEffectDatabase].
///
/// Supports patching:
/// - `0x0C..0x10` (`targetMask` / ZEM `0xC index`, e.g. `0x07000000` -> `0x90000000` or `0xA0000000`)
/// - `0x5F` (`groupByte` resolved from ZEM `Types ZD2` with semantic fallback)
/// - `0x60..0x64` (`intEffectId` supporting ZEM `O` vs `A` selection & automatic
///   `FLST_SEQ.ZT2` collision resolution)
/// - `0x08..0x0C` (recalculated inverted IEEE 802.3 CRC32 over `0x0C..payloadEnd`)
///
/// The caller's input `Uint8List` and any `.ZD2` files on disk are **never**
/// mutated.
class Zd2HeaderPatcher {
  const Zd2HeaderPatcher._();

  /// `.ZD2` header offset for the 32-bit LE inverted IEEE 802.3 CRC32 checksum.
  static const int checksumOffset = 0x08;

  /// `.ZD2` header offset for the 4-byte hardware target mask (`0x0C..0x10`).
  static const int targetMaskOffset = 0x0C;

  /// `.ZD2` header offset for the 1-byte hardware category group byte.
  static const int groupByteOffset = 0x5F;

  /// `.ZD2` header offset for the 32-bit LE DSP Effect ID (`0x60..0x64`).
  static const int effectIdOffset = 0x60;

  /// Default MS Plus `0x0C` header value in ZEM's big-endian notation
  /// (raw bytes `[0x90, 0x00, 0x00, 0x00]`).
  static const int msPlusDefaultIndex0xC = 0x90000000;

  /// Default MS Plus `0x0C` `targetMask` in `uint32le` (`ParsedZd2Effect.targetMask`).
  static const int msPlusDefaultTargetMaskLe = 0x00000090;

  /// Alternate MS Plus `0x0C` header value in ZEM's big-endian notation
  /// (raw bytes `[0xA0, 0x00, 0x00, 0x00]`, used by MS-60B+ stock variants).
  static const int msPlusAltIndex0xC = 0xA0000000;

  /// Alternate MS Plus `0x0C` `targetMask` in `uint32le` (`ParsedZd2Effect.targetMask`).
  static const int msPlusAltTargetMaskLe = 0x000000A0;

  /// Default Zoom Four `0x0C` header value in ZEM's big-endian notation
  /// (raw bytes `[0x07, 0x00, 0x00, 0x00]`).
  static const int zoomFourDefaultIndex0xC = 0x07000000;

  /// Default Zoom Four `0x0C` `targetMask` in `uint32le`.
  static const int zoomFourDefaultTargetMaskLe = 0x00000007;

  /// Returns `true` when [targetMaskLe] (read as `uint32le` at offset `0x0C`)
  /// identifies the Zoom MS Plus generation (including `0x00000080`,
  /// `0x00000090`, `0x000000A0`, `0x000000B0`, `0x00000100`, `0x00000200`).
  static bool isMsPlusTargetMask(int targetMaskLe) =>
      Zd2Parser.inferGenerationFromTargetMask(targetMaskLe & 0xFFFFFFFF) ==
      DeviceGeneration.zoomMsPlus;

  /// Returns `true` when [targetMaskLe] identifies the Zoom Four generation.
  static bool isZoomFourTargetMask(int targetMaskLe) =>
      Zd2Parser.inferGenerationFromTargetMask(targetMaskLe & 0xFFFFFFFF) ==
      DeviceGeneration.zoomFour;

  /// Builds a rich [Zd2RemapPlan] for installing [parsed] onto [targetFamily]
  /// without mutating any bytes.
  static Zd2RemapPlan planRemap({
    required ParsedZd2Effect parsed,
    required DeviceFamily targetFamily,
    ZemEffectDatabase? zemDatabase,
    ZemPedalTarget? targetPedal,
    FlstSeqDocument? flstDocument,
    Iterable<FlstEffectEntry>? installedEntries,
    String? sourceFilename,
    bool forceOriginalIndex = false,
    bool forceAlternativeIndex = false,
    bool remapCategory = true,
    bool patchTargetMask = true,
  }) {
    if (forceOriginalIndex && forceAlternativeIndex) {
      throw ArgumentError(
        'Cannot specify both forceOriginalIndex and forceAlternativeIndex.',
      );
    }

    final effectiveTargetPedal =
        targetPedal ?? ZemPedalTarget.fromDeviceFamily(targetFamily);
    final effectiveFilename = _normalizeOptionalFilename(
      sourceFilename ?? parsed.sourceFilename,
    );

    final zemVariant = zemDatabase?.resolveVariant(
      parsed,
      sourceFilename: effectiveFilename,
      preferredPedal: effectiveTargetPedal,
    );

    final compatibility = (zemVariant != null && effectiveTargetPedal != null)
        ? zemVariant.compatibilityFor(effectiveTargetPedal)
        : ZemCompatibilityFlag.unknown;
    final priority = (zemVariant != null && effectiveTargetPedal != null)
        ? zemVariant.priorityFor(effectiveTargetPedal)
        : null;

    // 1. Resolve 0x0C targetMask patching
    final originalMaskLe = parsed.targetMask & 0xFFFFFFFF;
    final int resolvedTargetMaskLe;
    if (patchTargetMask) {
      resolvedTargetMaskLe = _resolveTargetMaskLe(
        originalTargetMaskLe: originalMaskLe,
        targetFamily: targetFamily,
        targetPedal: effectiveTargetPedal,
        compatibility: compatibility,
        zemDatabase: zemDatabase,
        zemVariant: zemVariant,
      );
    } else {
      resolvedTargetMaskLe = originalMaskLe;
    }

    // 2. Resolve 0x5F groupByte (ZEM Types ZD2 first, semantic fallback second)
    final originalGroupByte = parsed.groupByte & 0xFF;
    int resolvedGroupByte = originalGroupByte;
    ZoomDeviceCategory? targetCategory;
    bool groupResolvedFromZem = false;

    if (remapCategory) {
      int? zemGroupByte;
      if (zemDatabase != null && effectiveTargetPedal != null) {
        if (zemVariant != null && zemVariant.typeInDevice.isNotEmpty) {
          zemGroupByte = zemDatabase.resolveGroupByte(
            zemVariant.typeInDevice,
            effectiveTargetPedal,
          );
        }
        if (zemGroupByte == null && parsed.groupName.isNotEmpty) {
          zemGroupByte = zemDatabase.resolveGroupByte(
            parsed.groupName,
            effectiveTargetPedal,
          );
        }
      }

      if (zemGroupByte != null) {
        resolvedGroupByte = zemGroupByte & 0xFF;
        targetCategory = Zd2CategoryRemapper.categoryForGroupByte(
          targetFamily,
          resolvedGroupByte,
        );
        groupResolvedFromZem = true;
      } else {
        targetCategory = Zd2CategoryRemapper.resolveTargetCategory(
          groupName: parsed.groupName,
          targetFamily: targetFamily,
        );
        if (targetCategory != null) {
          resolvedGroupByte = targetCategory.groupByte & 0xFF;
        }
      }
    } else {
      targetCategory = Zd2CategoryRemapper.categoryForGroupByte(
        targetFamily,
        originalGroupByte,
      );
    }

    // 3. Resolve 0x60 Effect ID (O vs A selection & FLST_SEQ.ZT2 collision check)
    final effectiveFlstEntries = installedEntries ?? flstDocument?.allEntries;
    final resolvedId = _resolveEffectIdSelection(
      parsed: parsed,
      zemVariant: zemVariant,
      targetPedal: effectiveTargetPedal,
      installedEntries: effectiveFlstEntries,
      normalizedFilename: effectiveFilename,
      forceOriginalIndex: forceOriginalIndex,
      forceAlternativeIndex: forceAlternativeIndex,
    );

    return Zd2RemapPlan(
      parsed: parsed,
      targetFamily: targetFamily,
      targetPedal: effectiveTargetPedal,
      zemVariant: zemVariant,
      sourceFilename: effectiveFilename,
      compatibility: compatibility,
      priority: priority,
      originalTargetMaskLe: originalMaskLe,
      targetMaskLe: resolvedTargetMaskLe,
      originalGroupByte: originalGroupByte,
      targetGroupByte: resolvedGroupByte,
      targetCategory: targetCategory,
      groupResolvedFromZem: groupResolvedFromZem,
      originalEffectId: parsed.intEffectId & 0xFFFFFFFF,
      targetEffectId: resolvedId.targetEffectId,
      defaultIndexChoice: resolvedId.defaultIndexChoice,
      selectedIndexChoice: resolvedId.selectedIndexChoice,
      collisionResolvedWithAltIndex: resolvedId.collisionResolvedWithAltIndex,
      hasUnresolvedIdCollision: resolvedId.hasUnresolvedIdCollision,
      collidingEntry: resolvedId.collidingEntry,
      forceOriginalIndex: forceOriginalIndex,
      forceAlternativeIndex: forceAlternativeIndex,
      remapCategory: remapCategory,
      patchTargetMask: patchTargetMask,
    );
  }

  /// Applies [plan] to [zd2Bytes] in memory, recalculating the inverted IEEE
  /// 802.3 CRC32 checksum at offset `0x08` and verifying the resulting bytes
  /// via [Zd2Parser.parse].
  ///
  /// - Never mutates [zd2Bytes].
  /// - Returns [zd2Bytes] untouched (`wasPatched == false`) when
  ///   [Zd2RemapPlan.requiresAnyPatch] is `false`.
  static Zd2PatchResult applyPlan(
    Uint8List zd2Bytes,
    Zd2RemapPlan plan, {
    String? sourceFilename,
  }) {
    final effectiveFilename = sourceFilename ?? plan.sourceFilename;
    final parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: effectiveFilename);

    if (!plan.requiresAnyPatch) {
      return Zd2PatchResult(
        bytes: zd2Bytes,
        parsedEffect: parsed,
        plan: plan,
        wasPatched: false,
        patchedTargetMask: false,
        patchedGroupByte: false,
        patchedEffectId: false,
      );
    }

    final sectionsEndOffset = Zd2CategoryRemapper.findSectionsEndOffset(zd2Bytes);
    final origValidation = Zd2Parser.validateChecksum(
      zd2Bytes,
      sectionsEndOffset: sectionsEndOffset,
    );

    final bool exclude16ByteTrailer;
    if (origValidation.matchedRange == '0x0C..EOF-16') {
      exclude16ByteTrailer = true;
    } else if (origValidation.matchedRange == '0x0C..EOF') {
      exclude16ByteTrailer = false;
    } else {
      final has16ByteTrailer = sectionsEndOffset != null
          ? (zd2Bytes.length - sectionsEndOffset) == 16
          : zd2Bytes.length > (targetMaskOffset + 16);
      exclude16ByteTrailer =
          has16ByteTrailer && zd2Bytes.length > (targetMaskOffset + 16);
    }

    final patched = Uint8List.fromList(zd2Bytes);
    final bd = ByteData.sublistView(patched);

    if (plan.willPatchTargetMask) {
      bd.setUint32(
        targetMaskOffset,
        plan.targetMaskLe & 0xFFFFFFFF,
        Endian.little,
      );
    }
    if (plan.willPatchGroupByte) {
      patched[groupByteOffset] = plan.targetGroupByte & 0xFF;
    }
    if (plan.willPatchEffectId) {
      bd.setUint32(
        effectIdOffset,
        plan.targetEffectId & 0xFFFFFFFF,
        Endian.little,
      );
    }

    final updatedChecksum = Zd2Parser.calculatePayloadChecksum(
      patched,
      exclude16ByteTrailer: exclude16ByteTrailer,
    );
    bd.setUint32(checksumOffset, updatedChecksum, Endian.little);

    final validated = Zd2Parser.parse(
      patched,
      sourceFilename: effectiveFilename,
    );
    if (!validated.checksumValid) {
      throw Zd2ParseException(
        'ZD2 patch validation failed: recalculated header CRC32 is invalid '
        '(${validated.checksumWarning ?? 'checksum mismatch'}).',
      );
    }
    if ((validated.targetMask & 0xFFFFFFFF) !=
        (plan.targetMaskLe & 0xFFFFFFFF)) {
      throw const Zd2ParseException(
        'ZD2 patch validation failed: patched 0x0C target mask did not match expected value.',
      );
    }
    if ((validated.groupByte & 0xFF) != (plan.targetGroupByte & 0xFF)) {
      throw const Zd2ParseException(
        'ZD2 patch validation failed: patched 0x5F group byte did not match expected value.',
      );
    }
    if ((validated.intEffectId & 0xFFFFFFFF) !=
        (plan.targetEffectId & 0xFFFFFFFF)) {
      throw const Zd2ParseException(
        'ZD2 patch validation failed: patched 0x60 Effect ID did not match expected value.',
      );
    }

    return Zd2PatchResult(
      bytes: patched,
      parsedEffect: validated,
      plan: plan,
      wasPatched: true,
      patchedTargetMask: plan.willPatchTargetMask,
      patchedGroupByte: plan.willPatchGroupByte,
      patchedEffectId: plan.willPatchEffectId,
    );
  }

  /// Convenience wrapper that parses [zd2Bytes], builds a [Zd2RemapPlan], and
  /// applies it in memory in one call without mutating [zd2Bytes].
  static Zd2PatchResult patchForDevice(
    Uint8List zd2Bytes, {
    required DeviceFamily targetFamily,
    ZemEffectDatabase? zemDatabase,
    ZemPedalTarget? targetPedal,
    FlstSeqDocument? flstDocument,
    Iterable<FlstEffectEntry>? installedEntries,
    String? sourceFilename,
    bool forceOriginalIndex = false,
    bool forceAlternativeIndex = false,
    bool remapCategory = true,
    bool patchTargetMask = true,
  }) {
    final parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: sourceFilename);
    final plan = planRemap(
      parsed: parsed,
      targetFamily: targetFamily,
      zemDatabase: zemDatabase,
      targetPedal: targetPedal,
      flstDocument: flstDocument,
      installedEntries: installedEntries,
      sourceFilename: sourceFilename,
      forceOriginalIndex: forceOriginalIndex,
      forceAlternativeIndex: forceAlternativeIndex,
      remapCategory: remapCategory,
      patchTargetMask: patchTargetMask,
    );
    return applyPlan(zd2Bytes, plan, sourceFilename: sourceFilename);
  }

  static int _resolveTargetMaskLe({
    required int originalTargetMaskLe,
    required DeviceFamily targetFamily,
    required ZemPedalTarget? targetPedal,
    required ZemCompatibilityFlag compatibility,
    required ZemEffectDatabase? zemDatabase,
    required ZemEffectVariant? zemVariant,
  }) {
    final isMsPlusTarget = targetFamily.isZoomMsPlus ||
        targetPedal == ZemPedalTarget.ms50gp ||
        targetPedal == ZemPedalTarget.ms60bp ||
        targetPedal == ZemPedalTarget.ms70cdrp ||
        targetPedal == ZemPedalTarget.ms200dp ||
        targetPedal == ZemPedalTarget.ms80irp;

    if (isMsPlusTarget) {
      final needsPatch =
          compatibility.requires0xCPatch || !isMsPlusTargetMask(originalTargetMaskLe);
      if (!needsPatch) {
        return originalTargetMaskLe;
      }
      return _selectMsPlusTargetMaskLe(
        zemDatabase: zemDatabase,
        zemVariant: zemVariant,
        targetPedal: targetPedal,
      );
    }

    final isZoomFourTarget = targetFamily.isZoomFour ||
        targetPedal == ZemPedalTarget.g1Four ||
        targetPedal == ZemPedalTarget.g1xFour ||
        targetPedal == ZemPedalTarget.b1Four ||
        targetPedal == ZemPedalTarget.b1xFour;

    if (isZoomFourTarget) {
      final needsPatch =
          compatibility.requires0xCPatch || !isZoomFourTargetMask(originalTargetMaskLe);
      if (!needsPatch) {
        return originalTargetMaskLe;
      }
      return zoomFourDefaultTargetMaskLe;
    }

    return originalTargetMaskLe;
  }

  /// Selects `0x000000A0` (`0xA0000000` BE) when ZEM specifies an `0xA0000000`
  /// sibling variant as the preferred native variant for [targetPedal] (e.g.,
  /// `OptComp` on `MS-60B+`), otherwise defaults to `0x00000090` (`0x90000000` BE).
  static int _selectMsPlusTargetMaskLe({
    required ZemEffectDatabase? zemDatabase,
    required ZemEffectVariant? zemVariant,
    required ZemPedalTarget? targetPedal,
  }) {
    if (zemDatabase != null && zemVariant != null && targetPedal != null) {
      final siblings = zemDatabase.byZemNo[zemVariant.zemNo];
      if (siblings != null && siblings.isNotEmpty) {
        final hasStockA0 = siblings.any(
          (s) =>
              s.index0xC == msPlusAltIndex0xC &&
              s.compatibilityFor(targetPedal) == ZemCompatibilityFlag.stock,
        );
        if (hasStockA0) {
          return msPlusAltTargetMaskLe;
        }

        final hasNative90 = siblings.any(
          (s) =>
              s.index0xC == msPlusDefaultIndex0xC &&
              (s.compatibilityFor(targetPedal) == ZemCompatibilityFlag.stock ||
                  s.compatibilityFor(targetPedal) ==
                      ZemCompatibilityFlag.compatible),
        );
        final hasNativeA0 = siblings.any(
          (s) =>
              s.index0xC == msPlusAltIndex0xC &&
              s.compatibilityFor(targetPedal) == ZemCompatibilityFlag.compatible,
        );
        if (hasNativeA0 && !hasNative90) {
          return msPlusAltTargetMaskLe;
        }
      }
    }
    return msPlusDefaultTargetMaskLe;
  }

  static ({
    int targetEffectId,
    ZemIndexChoice? defaultIndexChoice,
    ZemIndexChoice? selectedIndexChoice,
    bool collisionResolvedWithAltIndex,
    bool hasUnresolvedIdCollision,
    FlstEffectEntry? collidingEntry,
  }) _resolveEffectIdSelection({
    required ParsedZd2Effect parsed,
    required ZemEffectVariant? zemVariant,
    required ZemPedalTarget? targetPedal,
    required Iterable<FlstEffectEntry>? installedEntries,
    required String? normalizedFilename,
    required bool forceOriginalIndex,
    required bool forceAlternativeIndex,
  }) {
    final originalId = parsed.intEffectId & 0xFFFFFFFF;

    if (zemVariant == null) {
      final collision = _findDifferentFilenameCollision(
        installedEntries,
        originalId,
        normalizedFilename,
      );
      return (
        targetEffectId: originalId,
        defaultIndexChoice: null,
        selectedIndexChoice: null,
        collisionResolvedWithAltIndex: false,
        hasUnresolvedIdCollision: collision != null,
        collidingEntry: collision,
      );
    }

    final int? variantAltIndex =
        (zemVariant.altIndex & 0xFFFFFFFF) != 0
            ? (zemVariant.altIndex & 0xFFFFFFFF)
            : null;
    final int variantOriginalIndex = zemVariant.index & 0xFFFFFFFF;

    final ZemIndexChoice? defaultChoice = targetPedal != null
        ? zemVariant.indexSelectionFor(targetPedal)
        : null;

    ZemIndexChoice chosen;
    int chosenId;

    if (forceOriginalIndex) {
      chosen = ZemIndexChoice.original;
      chosenId = variantOriginalIndex;
    } else if (forceAlternativeIndex) {
      if (variantAltIndex != null) {
        chosen = ZemIndexChoice.alternative;
        chosenId = variantAltIndex;
      } else {
        chosen = ZemIndexChoice.original;
        chosenId = variantOriginalIndex;
      }
    } else {
      if (defaultChoice == ZemIndexChoice.alternative &&
          variantAltIndex != null) {
        chosen = ZemIndexChoice.alternative;
        chosenId = variantAltIndex;
      } else {
        chosen = ZemIndexChoice.original;
        chosenId = variantOriginalIndex;
      }
    }

    if (installedEntries == null) {
      return (
        targetEffectId: chosenId,
        defaultIndexChoice: defaultChoice,
        selectedIndexChoice: chosen,
        collisionResolvedWithAltIndex: false,
        hasUnresolvedIdCollision: false,
        collidingEntry: null,
      );
    }

    final initialCollision = _findDifferentFilenameCollision(
      installedEntries,
      chosenId,
      normalizedFilename,
    );

    if (initialCollision == null) {
      return (
        targetEffectId: chosenId,
        defaultIndexChoice: defaultChoice,
        selectedIndexChoice: chosen,
        collisionResolvedWithAltIndex: false,
        hasUnresolvedIdCollision: false,
        collidingEntry: null,
      );
    }

    // Automatic O -> A fallback when the caller did not force O or A and the
    // variant's altIndex is free in FLST_SEQ.ZT2.
    if (!forceOriginalIndex &&
        !forceAlternativeIndex &&
        chosen == ZemIndexChoice.original &&
        variantAltIndex != null &&
        variantAltIndex != chosenId) {
      final altCollision = _findDifferentFilenameCollision(
        installedEntries,
        variantAltIndex,
        normalizedFilename,
      );
      if (altCollision == null) {
        return (
          targetEffectId: variantAltIndex,
          defaultIndexChoice: defaultChoice,
          selectedIndexChoice: ZemIndexChoice.alternative,
          collisionResolvedWithAltIndex: true,
          hasUnresolvedIdCollision: false,
          collidingEntry: initialCollision,
        );
      }
    }

    return (
      targetEffectId: chosenId,
      defaultIndexChoice: defaultChoice,
      selectedIndexChoice: chosen,
      collisionResolvedWithAltIndex: false,
      hasUnresolvedIdCollision: true,
      collidingEntry: initialCollision,
    );
  }

  static FlstEffectEntry? _findDifferentFilenameCollision(
    Iterable<FlstEffectEntry>? entries,
    int effectId,
    String? normalizedFilename,
  ) {
    if (entries == null) return null;
    final targetId = effectId & 0xFFFFFFFF;
    for (final entry in entries) {
      if ((entry.intEffectId & 0xFFFFFFFF) != targetId) continue;
      final entryFile = entry.filename.trim().toUpperCase();
      if (normalizedFilename != null &&
          normalizedFilename.isNotEmpty &&
          entryFile == normalizedFilename) {
        // Same filename: overwrite/already-installed, not a cross-effect collision.
        continue;
      }
      return entry;
    }
    return null;
  }
}

String? _normalizeOptionalFilename(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final slashIdx = trimmed.lastIndexOf('/');
  final backslashIdx = trimmed.lastIndexOf('\\');
  final sepIdx = slashIdx > backslashIdx ? slashIdx : backslashIdx;
  final base = (sepIdx >= 0 ? trimmed.substring(sepIdx + 1) : trimmed)
      .trim()
      .toUpperCase();
  return base.isEmpty ? null : base;
}

