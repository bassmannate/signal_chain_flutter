import 'package:flutter/foundation.dart';

import '../../models/bank_slot_descriptor.dart';

/// Immutable reference to a loaded hardware bank patch that uses a specific
/// onboard effect in one or more of its effect slots.
@immutable
class OnboardEffectPatchReference {
  /// Zero-based index in the pedal's hardware memory bank.
  final int patchIndex;

  /// Hardware-formatted patch number label (e.g., `"00"`–`"99"` on Zoom MS+,
  /// `"10"`–`"59"` on Zoom Four).
  final String patchNumber;

  /// Human-readable patch name.
  final String patchName;

  /// Sorted, deduplicated 1-based slot numbers within the patch referencing
  /// the target effect (e.g., `[1]` or `[2, 5]`).
  final List<int> slotNumbers;

  const OnboardEffectPatchReference({
    required this.patchIndex,
    required this.patchNumber,
    required this.patchName,
    required this.slotNumbers,
  });

  /// Human-readable slot summary (e.g., `"Slot 2"` or `"Slots 1, 4"`).
  String get formattedSlots {
    if (slotNumbers.length == 1) {
      return 'Slot ${slotNumbers.first}';
    }
    return 'Slots ${slotNumbers.join(', ')}';
  }

  /// Single-line display summary (e.g., `"#03 Funk Bass (Slots 1, 4)"`).
  String get displaySummary => '#$patchNumber $patchName ($formattedSlots)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OnboardEffectPatchReference &&
          runtimeType == other.runtimeType &&
          patchIndex == other.patchIndex &&
          patchNumber == other.patchNumber &&
          patchName == other.patchName &&
          listEquals(slotNumbers, other.slotNumbers);

  @override
  int get hashCode => Object.hash(
        patchIndex,
        patchNumber,
        patchName,
        Object.hashAll(slotNumbers),
      );

  @override
  String toString() =>
      'OnboardEffectPatchReference(patchIndex: $patchIndex, '
      'patchNumber: "$patchNumber", patchName: "$patchName", '
      'slotNumbers: $slotNumbers)';
}

/// Pure, strictly read-only in-memory helper for scanning a connected pedal's
/// loaded hardware patch bank for slots referencing an onboard effect ID.
abstract final class OnboardEffectPatchUsage {
  /// Bitmask for the 29-bit DSP effect ID field stored in Zoom PTCF `EDTB` blocks.
  static const int zoom29BitMask = 0x1FFFFFFF;
  static const int _zoomUpper3BitMask = 0xE0000000;
  static const int _uint32Mask = 0xFFFFFFFF;
  static final RegExp _hexPattern = RegExp(r'^[0-9a-fA-F]+$');

  /// Parses a hex effect ID string (with or without `0x` prefix) into an
  /// unsigned 32-bit integer, or returns `null` if non-hex / empty.
  static int? parseEffectIdInt(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    final hexPart = lower.startsWith('0x') ? lower.substring(2) : lower;
    if (hexPart.isEmpty || !_hexPattern.hasMatch(hexPart)) {
      return null;
    }
    final parsed = int.tryParse(hexPart, radix: 16);
    if (parsed == null) return null;
    return parsed & _uint32Mask;
  }

  /// Compares [targetEffectId] against [slotEffectId] consistently with how
  /// Zoom `FLST_SEQ.ZT2` / `.ZD2` headers (32-bit) and PTCF `EDTB` patch slots
  /// (29-bit) represent effect IDs.
  ///
  /// Empty/unassigned (`0x00000000`) IDs never match.
  static bool effectIdsMatch(String targetEffectId, String slotEffectId) {
    final targetInt = parseEffectIdInt(targetEffectId);
    final slotInt = parseEffectIdInt(slotEffectId);

    if (targetInt != null && slotInt != null) {
      if (targetInt == 0 || slotInt == 0) return false;
      if (targetInt == slotInt) return true;

      // Zoom PTCF EDTB blocks store 29-bit DSP IDs (bits 0..28), whereas
      // FLST_SEQ.ZT2 and .ZD2 headers store full 32-bit unsigned IDs.
      // Treat lower 29 bits as equivalent when at least one side has bits
      // 29..31 clear (29-bit representation).
      final target29 = targetInt & zoom29BitMask;
      final slot29 = slotInt & zoom29BitMask;
      if (target29 != 0 &&
          target29 == slot29 &&
          ((targetInt & _zoomUpper3BitMask) == 0 ||
              (slotInt & _zoomUpper3BitMask) == 0)) {
        return true;
      }
      return false;
    }

    final normTarget = targetEffectId.trim().toLowerCase();
    final normSlot = slotEffectId.trim().toLowerCase();
    if (normTarget.isEmpty || normSlot.isEmpty) return false;
    return normTarget == normSlot;
  }

  /// Scans already-loaded in-memory [bankSlots] for patches containing one or
  /// more slots referencing [effectId].
  ///
  /// Returns a deterministic list ordered ascending by [OnboardEffectPatchReference.patchIndex],
  /// with each entry's [OnboardEffectPatchReference.slotNumbers] sorted ascending
  /// (1-based). Unloaded or empty bank slots are skipped.
  static List<OnboardEffectPatchReference> findInBank(
    Iterable<BankSlotDescriptor> bankSlots,
    String effectId,
  ) {
    final trimmedTarget = effectId.trim();
    if (trimmedTarget.isEmpty) return const [];
    final parsedTarget = parseEffectIdInt(trimmedTarget);
    if (parsedTarget == 0) return const [];

    final matches = <OnboardEffectPatchReference>[];

    for (final bankSlot in bankSlots) {
      if (!bankSlot.isLoaded || bankSlot.isEmpty) continue;
      final patch = bankSlot.patch;
      if (patch == null || patch.slots.isEmpty) continue;

      final matchingSlotNumbers = <int>{};
      for (int i = 0; i < patch.slots.length; i++) {
        final slot = patch.slots[i];
        if (effectIdsMatch(trimmedTarget, slot.effectId)) {
          final slotIdx = slot.slotIndex >= 0 ? slot.slotIndex : i;
          matchingSlotNumbers.add(slotIdx + 1);
        }
      }

      if (matchingSlotNumbers.isEmpty) continue;

      final sortedSlotNumbers = matchingSlotNumbers.toList()..sort();
      final rawPatchName = patch.name.trim();
      final rawSlotName = bankSlot.name.trim();
      final resolvedName = rawPatchName.isNotEmpty
          ? rawPatchName
          : (rawSlotName.isNotEmpty ? rawSlotName : 'Untitled');

      matches.add(
        OnboardEffectPatchReference(
          patchIndex: bankSlot.index,
          patchNumber: bankSlot.formattedSlotIndex,
          patchName: resolvedName,
          slotNumbers: List<int>.unmodifiable(sortedSlotNumbers),
        ),
      );
    }

    matches.sort((a, b) {
      final byIndex = a.patchIndex.compareTo(b.patchIndex);
      if (byIndex != 0) return byIndex;
      return a.patchName.compareTo(b.patchName);
    });

    return List<OnboardEffectPatchReference>.unmodifiable(matches);
  }
}

