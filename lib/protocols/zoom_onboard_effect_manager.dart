import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, listEquals;

import '../core/diagnostics/app_diagnostics_log.dart';
import '../core/storage/flst_backup_repository.dart';
import '../core/zd2/flst_seq_parser.dart';
import '../core/zd2/zd2_category_remapper.dart';
import '../core/zd2/zd2_parser.dart';
import '../core/zd2/zem_effect_database.dart';
import '../models/device_family.dart';
import 'zoom_file_transfer_service.dart';

/// Machine-readable safety and transactional error codes for
/// [ZoomEffectSafetyException].
enum ZoomEffectSafetyErrorCode {
  notConnected,
  unsupportedDevice,
  deviceBusy,
  protectedFilename,
  invalidFilename,
  invalidZd2,
  incompatibleGeneration,
  incompatibleEffect,
  flstRoundTripFailed,
  missingGroup,
  alreadyInstalled,
  collision,
  flashStorageUnavailable,
  insufficientFreeSpace,
  backupFailed,
  flstVerificationFailed,
  flstWriteFailed,
  notFound,
  missingFileOnFlash,
  invalidBackup,
}

/// Exception thrown when an onboard Zoom `.ZD2` / `FLST_SEQ.ZT2` safety guard
/// rejects an operation or a transactional write fails (with [rolledBack]
/// indicating whether automatic `FLST_SEQ.ZT2` rollback succeeded).
@immutable
class ZoomEffectSafetyException implements Exception {
  final ZoomEffectSafetyErrorCode code;
  final String message;
  final bool rolledBack;
  final Object? cause;

  const ZoomEffectSafetyException({
    required this.code,
    required this.message,
    this.rolledBack = false,
    this.cause,
  });

  /// Returns true when the safety check blocked the operation before any write
  /// or delete SysEx modified the pedal.
  bool get isPreWriteRejection =>
      !rolledBack && code != ZoomEffectSafetyErrorCode.flstWriteFailed;

  @override
  String toString() =>
      'ZoomEffectSafetyException(${code.name}, rolledBack: $rolledBack): $message';
}

/// Immutable progress update emitted during transactional onboard effect
/// install, remove, and restore operations.
@immutable
class ZoomEffectOperationProgress {
  final String stage;
  final String message;
  final double? fraction;

  const ZoomEffectOperationProgress({
    required this.stage,
    required this.message,
    this.fraction,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ZoomEffectOperationProgress &&
          runtimeType == other.runtimeType &&
          stage == other.stage &&
          message == other.message &&
          fraction == other.fraction;

  @override
  int get hashCode => Object.hash(stage, message, fraction);

  @override
  String toString() =>
      'ZoomEffectOperationProgress($stage, $message, fraction: $fraction)';
}

/// Immutable result of a successful transactional `.ZD2` effect installation.
@immutable
class ZoomEffectInstallResult {
  final ParsedZd2Effect parsedEffect;
  final String filename;
  final String? zicFilename;
  final bool wasOverwrite;
  final bool wasCategoryRemapped;
  final int? originalGroupByte;
  final int? targetGroupByte;
  final String? targetCategoryName;
  final Zd2RemapPlan? remapPlan;
  final bool wasTargetMaskPatched;
  final bool wasEffectIdPatched;
  final int? originalTargetMask;
  final int? targetMask;
  final int? originalEffectId;
  final int? targetEffectId;
  final bool collisionResolvedWithAltIndex;
  final FlstBackupEntry flstBackup;
  final Zd2BackupEntry? previousZd2Backup;
  final ZicBackupEntry? previousZicBackup;
  final FlstParseResult flstParseResult;
  final ZoomFlashStorageInfo? flashStorageInfo;

  const ZoomEffectInstallResult({
    required this.parsedEffect,
    required this.filename,
    this.zicFilename,
    required this.wasOverwrite,
    this.wasCategoryRemapped = false,
    this.originalGroupByte,
    this.targetGroupByte,
    this.targetCategoryName,
    this.remapPlan,
    this.wasTargetMaskPatched = false,
    this.wasEffectIdPatched = false,
    this.originalTargetMask,
    this.targetMask,
    this.originalEffectId,
    this.targetEffectId,
    this.collisionResolvedWithAltIndex = false,
    required this.flstBackup,
    this.previousZd2Backup,
    this.previousZicBackup,
    required this.flstParseResult,
    this.flashStorageInfo,
  });
}

/// Immutable result of a successful transactional `.ZD2` effect removal.
@immutable
class ZoomEffectRemoveResult {
  final FlstEffectEntry removedEntry;
  final String? removedZicFilename;
  final FlstBackupEntry flstBackup;
  final Zd2BackupEntry? zd2Backup;
  final ZicBackupEntry? zicBackup;
  final FlstParseResult flstParseResult;
  final ZoomFlashStorageInfo? flashStorageInfo;

  const ZoomEffectRemoveResult({
    required this.removedEntry,
    this.removedZicFilename,
    required this.flstBackup,
    this.zd2Backup,
    this.zicBackup,
    required this.flstParseResult,
    this.flashStorageInfo,
  });
}

/// Immutable result of a successful transactional `FLST_SEQ.ZT2` backup restore.
@immutable
class ZoomFlstRestoreResult {
  final FlstBackupEntry preRestoreBackup;
  final FlstParseResult flstParseResult;
  final ZoomFlashStorageInfo? flashStorageInfo;

  const ZoomFlstRestoreResult({
    required this.preRestoreBackup,
    required this.flstParseResult,
    this.flashStorageInfo,
  });
}

/// Pure-Dart transactional orchestrator for safely installing, removing, and
/// restoring onboard `.ZD2` effects and `FLST_SEQ.ZT2` indexes on Zoom `0x6E`
/// (MS+ and Zoom Four) pedals.
///
/// Safety invariants enforced on every operation:
/// 1. Hard-coded protected system filename denylist (`FLST_SEQ.ZT2`,
///    `BLANK.ZD2`, `BYPASS.ZD2`, `GUARD.ZT2`).
/// 2. Strict 8.3 uppercase ASCII `.ZD2` filename and strict hardware generation
///    compatibility (`zoomMsPlus` vs `zoomFour`; unknown/`null` rejected).
/// 3. Lossless `FlstSeqDocument` byte-for-byte round-trip verification before
///    and after mutation.
/// 4. Fail-closed flash storage (`60 29`) verification enforcing the
///    `100 KiB` (`ZoomFlashSafetyPolicy.minFreeSpaceBytes`) headroom floor.
/// 5. Immutable local `FLST_SEQ.ZT2` (and `.ZD2`) backups persisted BEFORE any
///    write or delete SysEx command is transmitted.
/// 6. Ordered two-phase commits with automatic `FLST_SEQ.ZT2` rollback on write
///    failure:
///    - Install: upload `.ZD2` first (read-back verified) -> update `FLST_SEQ.ZT2` second.
///    - Remove: update `FLST_SEQ.ZT2` first (read-back verified) -> delete `.ZD2` last.
class ZoomOnboardEffectManager {
  static const String flstFilename = 'FLST_SEQ.ZT2';

  /// Case-insensitive protected Zoom system files that must never be
  /// overwritten or deleted as user effects.
  static const Set<String> protectedSystemFilenames = {
    'FLST_SEQ.ZT2',
    'BLANK.ZD2',
    'BYPASS.ZD2',
    'GUARD.ZT2',
  };

  final ZoomFileTransferService fileTransferService;
  final FlstBackupRepository backupRepository;
  final AppDiagnosticsLog? diagnosticsLog;

  const ZoomOnboardEffectManager({
    required this.fileTransferService,
    required this.backupRepository,
    this.diagnosticsLog,
  });

  /// Returns true when [filename] (or its basename) matches a protected Zoom
  /// system file (case-insensitive).
  static bool isProtectedFilename(String filename) {
    final trimmed = filename.trim().toUpperCase();
    if (protectedSystemFilenames.contains(trimmed)) {
      return true;
    }
    final tail = ZoomFileTransferService.basename(trimmed).trim().toUpperCase();
    return protectedSystemFilenames.contains(tail);
  }

  /// Transactionally installs (or overwrites, when [allowOverwrite] is `true`)
  /// a `.ZD2` effect binary (and optional companion `.ZIC` icon) onto the
  /// connected Zoom pedal.
  ///
  /// When [zemDatabase] and/or [remapPlan] are supplied, evaluates ZEM
  /// compatibility (`✔`/`c`/`pc`/`rc`/`prc`/`n` and priority `0..255`),
  /// in-memory `0x0C` target-mask patching, `0x5F` `Types ZD2` group-byte
  /// resolution, and `0x60` `O` vs `A` Effect ID selection (including automatic
  /// `FLST_SEQ.ZT2` collision resolution). Variants marked incompatible (`n`)
  /// or unavailable (priority `255`) are rejected before any MIDI traffic
  /// unless [allowIncompatibleOverride] is explicitly `true`.
  ///
  /// The caller's [zd2Bytes] buffer is never mutated.
  Future<ZoomEffectInstallResult> installEffect({
    required String filename,
    required Uint8List zd2Bytes,
    required DeviceFamily activeFamily,
    Uint8List? zicBytes,
    bool allowOverwrite = false,
    bool remapCategoryToDevice = true,
    ZemEffectDatabase? zemDatabase,
    Zd2RemapPlan? remapPlan,
    bool allowIncompatibleOverride = false,
    void Function(ZoomEffectOperationProgress)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) async {
    _emitProgress(
      onProgress,
      stage: 'validating',
      message: 'Validating effect file...',
      fraction: 0.05,
    );

    final normalizedFilename = filename.trim().toUpperCase();
    if (isProtectedFilename(normalizedFilename)) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.protectedFilename,
        message:
            '"$normalizedFilename" is a protected Zoom system file and cannot be overwritten. '
            'Choose a different effect file to install.',
      );
    }
    if (!Zd2Parser.isValidPedalFilename(normalizedFilename)) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidFilename,
        message:
            '"$normalizedFilename" is not a valid Zoom pedal filename. '
            'Use 1–8 uppercase letters, numbers, or underscores ending in .ZD2 (for example, MY_FX.ZD2).',
      );
    }

    final Uint8List? effectiveZicBytes =
        (zicBytes != null && zicBytes.isNotEmpty) ? zicBytes : null;
    final String? normalizedZicFilename = effectiveZicBytes != null
        ? Zd2Parser.deriveCompanionZicFilename(normalizedFilename)
        : null;

    final ParsedZd2Effect originalParsed;
    try {
      originalParsed =
          Zd2Parser.parse(zd2Bytes, sourceFilename: normalizedFilename);
    } on Zd2ParseException catch (e) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidZd2,
        message: e.message,
        cause: e,
      );
    }

    if ((originalParsed.intEffectId & 0xFFFFFFFF) == 0) {
      throw const ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidZd2,
        message: 'Invalid .ZD2 file: effect ID 0x00000000 is reserved.',
      );
    }

    final targetGen = activeFamily.generation;
    if (targetGen != DeviceGeneration.zoomMsPlus &&
        targetGen != DeviceGeneration.zoomFour) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.unsupportedDevice,
        message:
            '${activeFamily.displayName} (${targetGen.displayName}) does not support Zoom .ZD2 effect installation.',
      );
    }

    final bool useHeaderPatcher =
        zemDatabase != null || remapPlan != null || allowIncompatibleOverride;

    Uint8List uploadZd2Bytes = zd2Bytes;
    ParsedZd2Effect parsed = originalParsed;
    bool wasCategoryRemapped = false;
    int? originalGroupByte;
    int? targetGroupByte;
    String? targetCategoryName;
    Zd2RemapPlan? appliedPlan;
    bool wasTargetMaskPatched = false;
    bool wasEffectIdPatched = false;
    int? originalTargetMask;
    int? patchedTargetMask;
    int? originalEffectId;
    int? patchedEffectId;
    bool collisionResolvedWithAltIndex = false;

    if (useHeaderPatcher) {
      final preflightPlan = remapPlan ??
          Zd2HeaderPatcher.planRemap(
            parsed: originalParsed,
            targetFamily: activeFamily,
            zemDatabase: zemDatabase,
            sourceFilename: normalizedFilename,
            remapCategory: remapCategoryToDevice,
          );

      if (preflightPlan.isIncompatible && !allowIncompatibleOverride) {
        final reason = preflightPlan.compatibility ==
                ZemCompatibilityFlag.incompatible
            ? 'marked incompatible ("n")'
            : 'marked unavailable (priority ${preflightPlan.priority})';
        throw ZoomEffectSafetyException(
          code: ZoomEffectSafetyErrorCode.incompatibleEffect,
          message:
              'Cannot install "$normalizedFilename" (${originalParsed.effectId}) on '
              '${activeFamily.displayName}: this effect variant is $reason in the ZEM compatibility database. '
              'Enable override only if you understand the risks.',
        );
      }

      final bool targetMaskPatchAuthorized = allowIncompatibleOverride ||
          (remapPlan != null && remapPlan.willPatchTargetMask) ||
          (preflightPlan.zemVariant != null &&
              preflightPlan.compatibility.requires0xCPatch);

      if (originalParsed.generation != targetGen && !targetMaskPatchAuthorized) {
        _validateStrictGenerationCompatibility(
          parsed: originalParsed,
          activeFamily: activeFamily,
        );
      }
    } else {
      _validateStrictGenerationCompatibility(
        parsed: originalParsed,
        activeFamily: activeFamily,
      );

      if (remapCategoryToDevice) {
        try {
          final remap = Zd2CategoryRemapper.remapCategoryForDevice(
            zd2Bytes,
            targetFamily: activeFamily,
            sourceFilename: normalizedFilename,
          );
          if (remap.wasRemapped) {
            uploadZd2Bytes = remap.bytes;
            parsed = remap.parsedEffect;
            wasCategoryRemapped = true;
            originalGroupByte = remap.originalGroupByte;
            targetGroupByte = remap.targetGroupByte;
            targetCategoryName = remap.targetCategory?.hardwareName;
            _logInfo(
              'Category-remapped "$normalizedFilename" (${parsed.effectId}, ID unchanged) '
              'group ${ZoomDeviceCategory.formatGroupByte(remap.originalGroupByte)} -> '
              '${ZoomDeviceCategory.formatGroupByte(remap.targetGroupByte)} '
              '(${targetCategoryName ?? parsed.groupName}) for ${activeFamily.displayName}.',
            );
          }
        } on Zd2ParseException catch (e) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.invalidZd2,
            message: e.message,
            cause: e,
          );
        }
      }

      if (!parsed.checksumValid && parsed.checksumWarning != null) {
        _logWarn(
          'Install "$normalizedFilename" (${parsed.effectId}): ${parsed.checksumWarning}',
        );
      }
    }

    return fileTransferService.runWriteSession<ZoomEffectInstallResult>(
      (session) async {
        _emitProgress(
          onProgress,
          stage: 'reading_flst',
          message: 'Reading live FLST_SEQ.ZT2 from pedal...',
          fraction: 0.15,
        );

        final rawFlstBytes = await session.downloadFile(flstFilename);
        final doc = _parseAndVerifyRoundTrip(
          rawFlstBytes,
          errorCode: ZoomEffectSafetyErrorCode.flstRoundTripFailed,
          context: 'live $flstFilename',
        );

        if (useHeaderPatcher) {
          final Zd2RemapPlan effectivePlan;
          if (remapPlan != null) {
            effectivePlan = remapPlan.reconcileWithFlstEntries(
              doc.allEntries,
              sourceFilename: normalizedFilename,
            );
          } else {
            effectivePlan = Zd2HeaderPatcher.planRemap(
              parsed: originalParsed,
              targetFamily: activeFamily,
              zemDatabase: zemDatabase,
              flstDocument: doc,
              sourceFilename: normalizedFilename,
              remapCategory: remapCategoryToDevice,
            );
          }

          if (effectivePlan.isIncompatible && !allowIncompatibleOverride) {
            final reason = effectivePlan.compatibility ==
                    ZemCompatibilityFlag.incompatible
                ? 'marked incompatible ("n")'
                : 'marked unavailable (priority ${effectivePlan.priority})';
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.incompatibleEffect,
              message:
                  'Cannot install "$normalizedFilename" (${originalParsed.effectId}) on '
                  '${activeFamily.displayName}: this effect variant is $reason in the ZEM compatibility database.',
            );
          }

          final Zd2PatchResult patchResult;
          try {
            patchResult = Zd2HeaderPatcher.applyPlan(
              zd2Bytes,
              effectivePlan,
              sourceFilename: normalizedFilename,
            );
          } on Zd2ParseException catch (e) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.invalidZd2,
              message: e.message,
              cause: e,
            );
          }

          uploadZd2Bytes = patchResult.bytes;
          parsed = patchResult.parsedEffect;
          appliedPlan = effectivePlan;
          collisionResolvedWithAltIndex =
              effectivePlan.collisionResolvedWithAltIndex;

          if (patchResult.patchedGroupByte) {
            wasCategoryRemapped = true;
            originalGroupByte = effectivePlan.originalGroupByte;
            targetGroupByte = effectivePlan.targetGroupByte;
            targetCategoryName = effectivePlan.targetCategory?.hardwareName;
          }
          if (patchResult.patchedTargetMask) {
            wasTargetMaskPatched = true;
            originalTargetMask = effectivePlan.originalTargetMaskLe;
            patchedTargetMask = effectivePlan.targetMaskLe;
          }
          if (patchResult.patchedEffectId) {
            wasEffectIdPatched = true;
            originalEffectId = effectivePlan.originalEffectId;
            patchedEffectId = effectivePlan.targetEffectId;
          }

          _validateStrictGenerationCompatibility(
            parsed: parsed,
            activeFamily: activeFamily,
          );

          if (patchResult.wasPatched) {
            final changes = <String>[
              if (patchResult.patchedTargetMask)
                '0x0C ${Zd2ChecksumValidation.formatHex32(effectivePlan.originalIndex0xC)}->${Zd2ChecksumValidation.formatHex32(effectivePlan.targetIndex0xC)}',
              if (patchResult.patchedGroupByte)
                '0x5F ${ZoomDeviceCategory.formatGroupByte(effectivePlan.originalGroupByte)}->${ZoomDeviceCategory.formatGroupByte(effectivePlan.targetGroupByte)}',
              if (patchResult.patchedEffectId)
                '0x60 ${effectivePlan.formattedOriginalEffectId}->${effectivePlan.formattedTargetEffectId}'
                    '${effectivePlan.collisionResolvedWithAltIndex ? ' (auto-resolved collision)' : ''}',
            ];
            _logInfo(
              'Patched "$normalizedFilename" in memory for ${activeFamily.displayName}: '
              '${changes.join(', ')}.',
            );
          }

          if (!parsed.checksumValid && parsed.checksumWarning != null) {
            _logWarn(
              'Install "$normalizedFilename" (${parsed.effectId}): ${parsed.checksumWarning}',
            );
          }
        }

        final hasGroup = doc.groupBlocks.any(
          (g) => g.groupByte == parsed.groupByte,
        );
        if (!hasGroup) {
          final hexGroup =
              parsed.groupByte.toRadixString(16).toUpperCase().padLeft(2, '0');
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.missingGroup,
            message:
                'Category group 0x$hexGroup (${parsed.groupName}) is not present in this pedal\'s $flstFilename, '
                'so this effect cannot be registered on this device.',
          );
        }

        // Collision checks against live FLST_SEQ.ZT2 entries.
        final targetId = parsed.intEffectId & 0xFFFFFFFF;
        FlstEffectEntry? entryById;
        FlstEffectEntry? entryByFilename;
        for (final entry in doc.allEntries) {
          if ((entry.intEffectId & 0xFFFFFFFF) == targetId) {
            entryById ??= entry;
          }
          if (entry.filename.trim().toUpperCase() == normalizedFilename) {
            entryByFilename ??= entry;
          }
        }

        final bool wasOverwrite;
        if (entryById != null && entryByFilename != null) {
          final sameEntry =
              entryById.filename.trim().toUpperCase() == normalizedFilename &&
                  (entryByFilename.intEffectId & 0xFFFFFFFF) == targetId;
          if (!sameEntry) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.collision,
              message:
                  'Cannot install "$normalizedFilename": effect ID ${parsed.effectId} is already assigned to '
                  '"${entryById.filename}", while filename "$normalizedFilename" belongs to ${entryByFilename.effectId}. '
                  'Remove the conflicting effect first or rename the incoming file.',
            );
          }
          if (!allowOverwrite) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.alreadyInstalled,
              message:
                  '"$normalizedFilename" (${parsed.effectId}) is already installed on this pedal. '
                  'Confirm overwrite to replace it.',
            );
          }
          wasOverwrite = true;
        } else if (entryById != null) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.collision,
            message:
                'Cannot install "$normalizedFilename": effect ID ${parsed.effectId} is already installed '
                'as "${entryById.filename}". Remove "${entryById.filename}" first to replace it.',
          );
        } else if (entryByFilename != null) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.collision,
            message:
                'Cannot install "$normalizedFilename": this filename is already used by effect '
                '${entryByFilename.effectId}. Rename the incoming file or remove the existing effect first.',
          );
        } else {
          wasOverwrite = false;
        }

        _emitProgress(
          onProgress,
          stage: 'checking_storage',
          message: 'Checking pedal flash storage capacity...',
          fraction: 0.22,
        );

        final flashBefore = await session.queryFlashStorage();
        if (flashBefore == null) {
          throw const ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.flashStorageUnavailable,
            message:
                'Could not read available flash space from the pedal (60 29 query unavailable). '
                'Write was skipped before making changes; reconnect or rescan the pedal and try again.',
          );
        }

        Uint8List? existingZd2Bytes;
        if (wasOverwrite) {
          _emitProgress(
            onProgress,
            stage: 'backing_up',
            message: 'Downloading existing $normalizedFilename for backup...',
            fraction: 0.27,
          );
          existingZd2Bytes = await session.downloadFile(normalizedFilename);
        }

        Uint8List? existingZicBytes;
        if (normalizedZicFilename != null) {
          bool zicExistsOnPedal = false;
          try {
            zicExistsOnPedal = await session.fileExists(normalizedZicFilename);
          } catch (_) {
            zicExistsOnPedal = false;
          }
          if (zicExistsOnPedal) {
            try {
              existingZicBytes = await session.downloadFile(
                normalizedZicFilename,
              );
            } catch (_) {
              existingZicBytes = null;
            }
          }
        }

        final incomingBytes =
            uploadZd2Bytes.length + (effectiveZicBytes?.length ?? 0);
        final replacedBytes =
            (existingZd2Bytes?.length ?? 0) + (existingZicBytes?.length ?? 0);
        if (!ZoomFlashSafetyPolicy.hasSufficientFreeSpace(
          freeBytes: flashBefore.freeBytes,
          incomingFileBytes: incomingBytes,
          replacedFileBytes: replacedBytes,
        )) {
          final projectedFree =
              flashBefore.freeBytes + replacedBytes - incomingBytes;
          final sizeDetail = normalizedZicFilename != null
              ? '"$normalizedFilename" + "$normalizedZicFilename" '
                  '(${ZoomFlashStorageInfo.formatByteCount(incomingBytes)})'
              : '"$normalizedFilename" '
                  '(${ZoomFlashStorageInfo.formatByteCount(incomingBytes)})';
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.insufficientFreeSpace,
            message:
                'Not enough free flash space on the pedal: installing $sizeDetail would leave '
                '${ZoomFlashStorageInfo.formatByteCount(projectedFree < 0 ? 0 : projectedFree)}, '
                'below the ${ZoomFlashStorageInfo.formatByteCount(ZoomFlashSafetyPolicy.minFreeSpaceBytes)} safety reserve. '
                'Remove an unused effect first to free space.',
          );
        }

        _emitProgress(
          onProgress,
          stage: 'backing_up',
          message: 'Saving immutable local safety backup...',
          fraction: 0.34,
        );

        final modelName = _resolveModelName(activeFamily);
        final FlstBackupEntry flstBackup;
        Zd2BackupEntry? previousZd2Backup;
        ZicBackupEntry? previousZicBackup;
        try {
          flstBackup = await backupRepository.saveBackup(
            modelName: modelName,
            bytes: rawFlstBytes,
          );
          if (wasOverwrite && existingZd2Bytes != null) {
            previousZd2Backup = await backupRepository.saveZd2Backup(
              modelName: modelName,
              zd2Filename: normalizedFilename,
              bytes: existingZd2Bytes,
            );
          }
          if (normalizedZicFilename != null && existingZicBytes != null) {
            previousZicBackup = await backupRepository.saveZicBackup(
              modelName: modelName,
              zicFilename: normalizedZicFilename,
              bytes: existingZicBytes,
            );
          }
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.backupFailed,
            message: 'Could not save the pre-write local backup: $err',
            cause: err,
          );
        }

        // Build and pre-verify updated FLST_SEQ.ZT2 BEFORE sending any write SysEx.
        // Note: .ZIC companion icons are NEVER added to FLST_SEQ.ZT2; the pedal
        // associates them automatically by matching base filename.
        final versionStr = (parsed.version != null &&
                parsed.version!.trim().isNotEmpty &&
                parsed.version!.trim().length <= 4)
            ? parsed.version!.trim()
            : '1.00';

        final Uint8List updatedFlstBytes;
        final FlstSeqDocument verifiedDoc;
        try {
          final updatedDoc = doc.withUpsertedEntry(
            filename: normalizedFilename,
            version: versionStr,
            intEffectId: targetId,
            groupByte: parsed.groupByte,
            installed: true,
          );
          updatedFlstBytes = updatedDoc.toBytes();
          verifiedDoc = _parseAndVerifyRoundTrip(
            updatedFlstBytes,
            errorCode: ZoomEffectSafetyErrorCode.flstVerificationFailed,
            context: 'updated $flstFilename',
          );
          final entryPresent = verifiedDoc.installedEntries.any(
            (e) =>
                (e.intEffectId & 0xFFFFFFFF) == targetId &&
                e.filename.trim().toUpperCase() == normalizedFilename &&
                e.groupByte == parsed.groupByte,
          );
          if (!entryPresent) {
            throw const ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.flstVerificationFailed,
              message:
                  'Pre-flight verification failed: updated FLST_SEQ.ZT2 did not contain the newly inserted entry.',
            );
          }
        } on ZoomEffectSafetyException {
          rethrow;
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.flstVerificationFailed,
            message: 'Failed to build or verify updated $flstFilename: $err',
            cause: err,
          );
        }

        // Step A1: Upload companion .ZIC icon BEFORE .ZD2 (with read-back verification).
        if (normalizedZicFilename != null && effectiveZicBytes != null) {
          _emitProgress(
            onProgress,
            stage: 'uploading_zic',
            message: 'Uploading $normalizedZicFilename...',
            fraction: 0.40,
          );
          try {
            await session.uploadFile(
              normalizedZicFilename,
              effectiveZicBytes,
              deleteExistingFirst: true,
              verifyReadBack: true,
              onProgress: (sent, total) {
                final frac = total > 0 ? 0.40 + 0.12 * (sent / total) : 0.46;
                _emitProgress(
                  onProgress,
                  stage: 'uploading_zic',
                  message:
                      'Uploading $normalizedZicFilename ($sent / $total bytes)...',
                  fraction: frac.clamp(0.0, 1.0),
                );
              },
            );
          } catch (err) {
            _logError('Upload of companion icon "$normalizedZicFilename" failed: $err');
            if (existingZicBytes == null) {
              try {
                await session.deleteFile(
                  normalizedZicFilename,
                  ignoreNotFound: true,
                );
                _logInfo(
                  'Cleaned up partial icon "$normalizedZicFilename" after upload failure.',
                );
              } catch (cleanupErr) {
                _logWarn(
                  'Best-effort cleanup of "$normalizedZicFilename" failed: $cleanupErr',
                );
              }
            }
            rethrow;
          }
        }

        // Step A2: Upload .ZD2 next (with read-back verification).
        final zd2StartFrac = normalizedZicFilename != null ? 0.54 : 0.45;
        final zd2SpanFrac = normalizedZicFilename != null ? 0.28 : 0.35;
        _emitProgress(
          onProgress,
          stage: 'uploading_zd2',
          message: 'Uploading $normalizedFilename...',
          fraction: zd2StartFrac,
        );
        try {
          await session.uploadFile(
            normalizedFilename,
            uploadZd2Bytes,
            deleteExistingFirst: true,
            verifyReadBack: true,
            onProgress: (sent, total) {
              final frac = total > 0
                  ? zd2StartFrac + zd2SpanFrac * (sent / total)
                  : zd2StartFrac + zd2SpanFrac * 0.5;
              _emitProgress(
                onProgress,
                stage: 'uploading_zd2',
                message: 'Uploading $normalizedFilename ($sent / $total bytes)...',
                fraction: frac.clamp(0.0, 1.0),
              );
            },
          );
        } catch (err) {
          _logError('Upload of "$normalizedFilename" failed: $err');
          if (!wasOverwrite) {
            try {
              await session.deleteFile(normalizedFilename, ignoreNotFound: true);
              _logInfo(
                'Cleaned up partial new file "$normalizedFilename" after upload failure.',
              );
            } catch (cleanupErr) {
              _logWarn(
                'Best-effort cleanup of "$normalizedFilename" failed: $cleanupErr',
              );
            }
          }
          if (normalizedZicFilename != null && existingZicBytes == null) {
            try {
              await session.deleteFile(
                normalizedZicFilename,
                ignoreNotFound: true,
              );
              _logInfo(
                'Cleaned up newly uploaded icon "$normalizedZicFilename" after .ZD2 upload failure.',
              );
            } catch (cleanupErr) {
              _logWarn(
                'Best-effort cleanup of "$normalizedZicFilename" failed: $cleanupErr',
              );
            }
          }
          rethrow;
        }

        // Step B: Upload updated FLST_SEQ.ZT2 last (with automatic rollback on failure).
        _emitProgress(
          onProgress,
          stage: 'updating_flst',
          message: 'Updating $flstFilename on pedal...',
          fraction: 0.85,
        );
        try {
          await session.uploadFile(
            flstFilename,
            updatedFlstBytes,
            deleteExistingFirst: true,
            verifyReadBack: true,
          );
        } catch (err) {
          _logError(
            '$flstFilename write failed during install of "$normalizedFilename": $err. '
            'Attempting automatic rollback...',
          );
          final rollbackSucceeded = await _attemptFlstRollback(
            session,
            rawFlstBytes,
          );
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.flstWriteFailed,
            message: rollbackSucceeded
                ? 'Failed to update $flstFilename ($err). Original $flstFilename was automatically restored.'
                : 'Failed to update $flstFilename ($err) and automatic rollback failed. '
                    'Restore from backup "${flstBackup.filename}".',
            rolledBack: rollbackSucceeded,
            cause: err,
          );
        }

        _emitProgress(
          onProgress,
          stage: 'verifying',
          message: 'Querying updated flash storage...',
          fraction: 0.95,
        );
        final flashAfter = await _queryFlashStorageBestEffort(session);

        _emitProgress(
          onProgress,
          stage: 'complete',
          message: normalizedZicFilename != null
              ? 'Installed $normalizedFilename + $normalizedZicFilename successfully.'
              : 'Installed $normalizedFilename successfully.',
          fraction: 1.0,
        );

        return ZoomEffectInstallResult(
          parsedEffect: parsed,
          filename: normalizedFilename,
          zicFilename: normalizedZicFilename,
          wasOverwrite: wasOverwrite,
          wasCategoryRemapped: wasCategoryRemapped,
          originalGroupByte: originalGroupByte,
          targetGroupByte: targetGroupByte,
          targetCategoryName: targetCategoryName,
          remapPlan: appliedPlan,
          wasTargetMaskPatched: wasTargetMaskPatched,
          wasEffectIdPatched: wasEffectIdPatched,
          originalTargetMask: originalTargetMask,
          targetMask: patchedTargetMask,
          originalEffectId: originalEffectId,
          targetEffectId: patchedEffectId,
          collisionResolvedWithAltIndex: collisionResolvedWithAltIndex,
          flstBackup: flstBackup,
          previousZd2Backup: previousZd2Backup,
          previousZicBackup: previousZicBackup,
          flstParseResult: verifiedDoc.toParseResult(),
          flashStorageInfo: flashAfter,
        );
      },
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Transactionally removes an onboard effect from `FLST_SEQ.ZT2` and deletes
  /// its `.ZD2` binary from the connected Zoom pedal.
  Future<ZoomEffectRemoveResult> removeEffect({
    required int intEffectId,
    required DeviceFamily activeFamily,
    bool allowMissingFileCleanup = false,
    void Function(ZoomEffectOperationProgress)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) async {
    if (!activeFamily.isZoom6E) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.unsupportedDevice,
        message:
            'Onboard effect management is not supported for ${activeFamily.displayName}.',
      );
    }

    final targetId = intEffectId & 0xFFFFFFFF;
    if (targetId == 0) {
      throw const ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.notFound,
        message: 'Effect ID 0x00000000 is reserved and cannot be removed.',
      );
    }

    return fileTransferService.runWriteSession<ZoomEffectRemoveResult>(
      (session) async {
        _emitProgress(
          onProgress,
          stage: 'reading_flst',
          message: 'Reading live $flstFilename from pedal...',
          fraction: 0.15,
        );

        final rawFlstBytes = await session.downloadFile(flstFilename);
        final doc = _parseAndVerifyRoundTrip(
          rawFlstBytes,
          errorCode: ZoomEffectSafetyErrorCode.flstRoundTripFailed,
          context: 'live $flstFilename',
        );

        FlstEffectEntry? targetEntry;
        for (final entry in doc.allEntries) {
          if ((entry.intEffectId & 0xFFFFFFFF) == targetId) {
            targetEntry = entry;
            break;
          }
        }
        if (targetEntry == null) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.notFound,
            message:
                'Effect ${FlstSeqParser.formatEffectId(targetId)} was not found in $flstFilename.',
          );
        }

        if (isProtectedFilename(targetEntry.filename)) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.protectedFilename,
            message:
                '"${targetEntry.filename}" is a protected Zoom system file and cannot be removed.',
          );
        }

        _emitProgress(
          onProgress,
          stage: 'backing_up',
          message: 'Backing up $flstFilename and ${targetEntry.filename}...',
          fraction: 0.30,
        );

        final modelName = _resolveModelName(activeFamily);
        final FlstBackupEntry flstBackup;
        try {
          flstBackup = await backupRepository.saveBackup(
            modelName: modelName,
            bytes: rawFlstBytes,
          );
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.backupFailed,
            message: 'Could not save pre-remove $flstFilename backup: $err',
            cause: err,
          );
        }

        Zd2BackupEntry? zd2Backup;
        Uint8List? downloadedZd2;
        Object? downloadError;
        try {
          downloadedZd2 = await session.downloadFile(targetEntry.filename);
        } catch (err) {
          downloadError = err;
        }

        if (downloadedZd2 != null) {
          try {
            zd2Backup = await backupRepository.saveZd2Backup(
              modelName: modelName,
              zd2Filename: targetEntry.filename,
              bytes: downloadedZd2,
            );
          } catch (err) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.backupFailed,
              message:
                  'Could not save pre-remove backup of "${targetEntry.filename}": $err',
              cause: err,
            );
          }
        } else {
          if (!allowMissingFileCleanup) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.missingFileOnFlash,
              message:
                  'Could not download "${targetEntry.filename}" from flash for backup ($downloadError). '
                  'Removal stopped before modifying $flstFilename.',
              cause: downloadError,
            );
          }
          final existsOnFlash = await session.fileExists(targetEntry.filename);
          if (existsOnFlash) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.missingFileOnFlash,
              message:
                  'File "${targetEntry.filename}" still exists on flash but could not be downloaded for backup ($downloadError). '
                  'Removal stopped before making changes.',
              cause: downloadError,
            );
          }
          _logWarn(
            'Proceeding with missing-file cleanup for "${targetEntry.filename}" '
            '(${targetEntry.effectId}): confirmed absent on flash.',
          );
        }

        // Check for companion <STEM>.ZIC icon on flash; if present, back up
        // to backups/zic/ before modifying FLST_SEQ.ZT2. If absent, skip silently.
        final zicFilename =
            Zd2Parser.deriveCompanionZicFilename(targetEntry.filename);
        bool hasCompanionZic = false;
        ZicBackupEntry? zicBackup;
        if (zicFilename.isNotEmpty) {
          try {
            hasCompanionZic = await session.fileExists(zicFilename);
          } catch (_) {
            hasCompanionZic = false;
          }
          if (hasCompanionZic) {
            Uint8List? downloadedZic;
            try {
              downloadedZic = await session.downloadFile(zicFilename);
            } catch (err) {
              _logWarn(
                'Could not download companion icon "$zicFilename" for backup: $err',
              );
            }
            if (downloadedZic != null) {
              try {
                zicBackup = await backupRepository.saveZicBackup(
                  modelName: modelName,
                  zicFilename: zicFilename,
                  bytes: downloadedZic,
                );
              } catch (err) {
                throw ZoomEffectSafetyException(
                  code: ZoomEffectSafetyErrorCode.backupFailed,
                  message:
                      'Could not save pre-remove backup of "$zicFilename": $err',
                  cause: err,
                );
              }
            }
          }
        }

        // Build and pre-verify updated FLST_SEQ.ZT2 without targetId.
        final Uint8List updatedFlstBytes;
        final FlstSeqDocument verifiedDoc;
        try {
          final updatedDoc = doc.withoutEntry(targetId);
          updatedFlstBytes = updatedDoc.toBytes();
          verifiedDoc = _parseAndVerifyRoundTrip(
            updatedFlstBytes,
            errorCode: ZoomEffectSafetyErrorCode.flstVerificationFailed,
            context: 'updated $flstFilename',
          );
          final stillPresent = verifiedDoc.allEntries.any(
            (e) => (e.intEffectId & 0xFFFFFFFF) == targetId,
          );
          if (stillPresent) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.flstVerificationFailed,
              message:
                  'Pre-flight verification failed: updated $flstFilename still contains ${targetEntry.effectId}.',
            );
          }
        } on ZoomEffectSafetyException {
          rethrow;
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.flstVerificationFailed,
            message: 'Failed to build or verify updated $flstFilename: $err',
            cause: err,
          );
        }

        // Step A: Update FLST_SEQ.ZT2 first (with automatic rollback on failure).
        _emitProgress(
          onProgress,
          stage: 'updating_flst',
          message: 'Removing ${targetEntry.filename} from $flstFilename...',
          fraction: 0.60,
        );
        try {
          await session.uploadFile(
            flstFilename,
            updatedFlstBytes,
            deleteExistingFirst: true,
            verifyReadBack: true,
          );
        } catch (err) {
          _logError(
            '$flstFilename write failed during removal of "${targetEntry.filename}": $err. '
            'Attempting automatic rollback...',
          );
          final rollbackSucceeded = await _attemptFlstRollback(
            session,
            rawFlstBytes,
          );
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.flstWriteFailed,
            message: rollbackSucceeded
                ? 'Failed to update $flstFilename ($err). Original $flstFilename was automatically restored and "${targetEntry.filename}" was left intact.'
                : 'Failed to update $flstFilename ($err) and automatic rollback failed. '
                    'Restore from backup "${flstBackup.filename}".',
            rolledBack: rollbackSucceeded,
            cause: err,
          );
        }

        // Step B: Delete .ZD2.
        _emitProgress(
          onProgress,
          stage: 'deleting_zd2',
          message: 'Deleting ${targetEntry.filename} from pedal flash...',
          fraction: 0.80,
        );
        await session.deleteFile(targetEntry.filename, ignoreNotFound: true);

        // Step C: Delete companion .ZIC if it existed on the pedal.
        if (hasCompanionZic && zicFilename.isNotEmpty) {
          _emitProgress(
            onProgress,
            stage: 'deleting_zic',
            message: 'Deleting $zicFilename from pedal flash...',
            fraction: 0.88,
          );
          await session.deleteFile(zicFilename, ignoreNotFound: true);
        }

        _emitProgress(
          onProgress,
          stage: 'verifying',
          message: 'Querying updated flash storage...',
          fraction: 0.95,
        );
        final flashAfter = await _queryFlashStorageBestEffort(session);

        _emitProgress(
          onProgress,
          stage: 'complete',
          message: hasCompanionZic
              ? 'Removed ${targetEntry.filename} and $zicFilename successfully.'
              : 'Removed ${targetEntry.filename} successfully.',
          fraction: 1.0,
        );

        return ZoomEffectRemoveResult(
          removedEntry: targetEntry,
          removedZicFilename: hasCompanionZic ? zicFilename : null,
          flstBackup: flstBackup,
          zd2Backup: zd2Backup,
          zicBackup: zicBackup,
          flstParseResult: verifiedDoc.toParseResult(),
          flashStorageInfo: flashAfter,
        );
      },
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Transactionally restores a validated `FLST_SEQ.ZT2` backup onto the pedal
  /// after saving a local pre-restore safety snapshot of the live index.
  Future<ZoomFlstRestoreResult> restoreFlstBackup({
    required Uint8List backupFlstBytes,
    required DeviceFamily activeFamily,
    void Function(ZoomEffectOperationProgress)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) async {
    if (!activeFamily.isZoom6E) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.unsupportedDevice,
        message:
            'FLST_SEQ.ZT2 restore is not supported for ${activeFamily.displayName}.',
      );
    }

    _emitProgress(
      onProgress,
      stage: 'validating',
      message: 'Validating $flstFilename backup...',
      fraction: 0.10,
    );

    final backupDoc = _parseAndVerifyRoundTrip(
      backupFlstBytes,
      errorCode: ZoomEffectSafetyErrorCode.invalidBackup,
      context: 'backup $flstFilename',
    );

    return fileTransferService.runWriteSession<ZoomFlstRestoreResult>(
      (session) async {
        _emitProgress(
          onProgress,
          stage: 'reading_flst',
          message: 'Downloading live $flstFilename for pre-restore backup...',
          fraction: 0.25,
        );
        final liveFlstBytes = await session.downloadFile(flstFilename);
        final modelName = _resolveModelName(activeFamily);

        _emitProgress(
          onProgress,
          stage: 'backing_up',
          message: 'Saving pre-restore safety backup...',
          fraction: 0.45,
        );
        final FlstBackupEntry preRestoreBackup;
        try {
          preRestoreBackup = await backupRepository.saveBackup(
            modelName: modelName,
            bytes: liveFlstBytes,
          );
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.backupFailed,
            message: 'Failed to save pre-restore safety backup: $err',
            cause: err,
          );
        }

        _emitProgress(
          onProgress,
          stage: 'restoring_flst',
          message: 'Uploading restored $flstFilename to pedal...',
          fraction: 0.70,
        );
        await session.uploadFile(
          flstFilename,
          backupFlstBytes,
          deleteExistingFirst: true,
          verifyReadBack: true,
        );

        _emitProgress(
          onProgress,
          stage: 'verifying',
          message: 'Querying updated flash storage...',
          fraction: 0.92,
        );
        final flashAfter = await _queryFlashStorageBestEffort(session);

        _emitProgress(
          onProgress,
          stage: 'complete',
          message: 'Restored $flstFilename successfully.',
          fraction: 1.0,
        );

        return ZoomFlstRestoreResult(
          preRestoreBackup: preRestoreBackup,
          flstParseResult: backupDoc.toParseResult(),
          flashStorageInfo: flashAfter,
        );
      },
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  void _validateStrictGenerationCompatibility({
    required ParsedZd2Effect parsed,
    required DeviceFamily activeFamily,
  }) {
    final targetGen = activeFamily.generation;
    if (targetGen != DeviceGeneration.zoomMsPlus &&
        targetGen != DeviceGeneration.zoomFour) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.unsupportedDevice,
        message:
            '${activeFamily.displayName} (${targetGen.displayName}) does not support Zoom .ZD2 effect installation.',
      );
    }

    final effectGen = parsed.generation;
    if (effectGen == null || effectGen == DeviceGeneration.unknown) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.incompatibleGeneration,
        message:
            'Cannot install "${parsed.name}" (${parsed.effectId}): the .ZD2 target mask '
            '(0x${parsed.targetMask.toRadixString(16).toUpperCase().padLeft(8, '0')}) '
            'does not identify a supported Zoom pedal generation. Use a .ZD2 file built for ${targetGen.displayName}.',
      );
    }

    if (effectGen != targetGen) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.incompatibleGeneration,
        message:
            'Cannot install "${parsed.name}" (${parsed.effectId}): this effect targets '
            '${effectGen.displayName}, while the connected pedal is ${activeFamily.displayName} (${targetGen.displayName}). '
            'Use a ${targetGen.displayName} .ZD2 file instead.',
      );
    }
  }

  FlstSeqDocument _parseAndVerifyRoundTrip(
    Uint8List bytes, {
    required ZoomEffectSafetyErrorCode errorCode,
    required String context,
  }) {
    final FlstSeqDocument doc;
    try {
      doc = FlstSeqDocument.parse(bytes);
    } on FlstParseException catch (e) {
      throw ZoomEffectSafetyException(
        code: errorCode,
        message: 'Failed to parse $context: ${e.message}',
        cause: e,
      );
    }
    final reserialized = doc.toBytes();
    if (!listEquals(reserialized, bytes)) {
      throw ZoomEffectSafetyException(
        code: errorCode,
        message:
            'Lossless round-trip verification failed for $context (${bytes.length} bytes).',
      );
    }
    return doc;
  }

  Future<bool> _attemptFlstRollback(
    ZoomWriteSession session,
    Uint8List originalFlstBytes,
  ) async {
    try {
      await session.uploadFile(
        flstFilename,
        originalFlstBytes,
        deleteExistingFirst: true,
        verifyReadBack: true,
      );
      _logInfo(
        'Automatic $flstFilename rollback succeeded (${originalFlstBytes.length} bytes restored).',
      );
      return true;
    } catch (rbErr) {
      _logError('Automatic $flstFilename rollback FAILED: $rbErr');
      return false;
    }
  }

  Future<ZoomFlashStorageInfo?> _queryFlashStorageBestEffort(
    ZoomWriteSession session,
  ) async {
    try {
      return await session.queryFlashStorage();
    } catch (err) {
      _logWarn('Post-operation flash storage query (60 29) skipped: $err');
      return null;
    }
  }

  /// Always derives backup filename prefixes from the active connected
  /// [DeviceFamily] (e.g., `'MS-60B+'` -> `'MS_60B_PLUS'`) rather than the
  /// `FLST_SEQ.ZT2` header record, which contains `'BLANK.ZD2'` on MS+ pedals.
  static String _resolveModelName(DeviceFamily activeFamily) {
    return FlstBackupRepository.modelNameForDeviceFamily(activeFamily);
  }

  static void _emitProgress(
    void Function(ZoomEffectOperationProgress)? onProgress, {
    required String stage,
    required String message,
    double? fraction,
  }) {
    onProgress?.call(
      ZoomEffectOperationProgress(
        stage: stage,
        message: message,
        fraction: fraction,
      ),
    );
  }

  void _logInfo(String message) {
    diagnosticsLog?.info(ZoomFileTransferService.logCategory, message);
  }

  void _logWarn(String message) {
    diagnosticsLog?.warn(ZoomFileTransferService.logCategory, message);
  }

  void _logError(String message) {
    diagnosticsLog?.error(ZoomFileTransferService.logCategory, message);
  }
}
