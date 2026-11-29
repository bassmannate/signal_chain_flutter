import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable, listEquals;

import '../core/diagnostics/app_diagnostics_log.dart';
import '../core/storage/flst_backup_repository.dart';
import '../core/zd2/flst_seq_parser.dart';
import '../core/zd2/zd2_parser.dart';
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
  final bool wasOverwrite;
  final FlstBackupEntry flstBackup;
  final Zd2BackupEntry? previousZd2Backup;
  final FlstParseResult flstParseResult;
  final ZoomFlashStorageInfo? flashStorageInfo;

  const ZoomEffectInstallResult({
    required this.parsedEffect,
    required this.filename,
    required this.wasOverwrite,
    required this.flstBackup,
    this.previousZd2Backup,
    required this.flstParseResult,
    this.flashStorageInfo,
  });
}

/// Immutable result of a successful transactional `.ZD2` effect removal.
@immutable
class ZoomEffectRemoveResult {
  final FlstEffectEntry removedEntry;
  final FlstBackupEntry flstBackup;
  final Zd2BackupEntry? zd2Backup;
  final FlstParseResult flstParseResult;
  final ZoomFlashStorageInfo? flashStorageInfo;

  const ZoomEffectRemoveResult({
    required this.removedEntry,
    required this.flstBackup,
    this.zd2Backup,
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
  /// a `.ZD2` effect binary onto the connected Zoom pedal.
  Future<ZoomEffectInstallResult> installEffect({
    required String filename,
    required Uint8List zd2Bytes,
    required DeviceFamily activeFamily,
    bool allowOverwrite = false,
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
            'Refused to install over protected system file "$normalizedFilename".',
      );
    }
    if (!Zd2Parser.isValidPedalFilename(normalizedFilename)) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidFilename,
        message:
            'Invalid pedal filename "$normalizedFilename": must match 8.3 uppercase ASCII (^[A-Z0-9_]{1,8}\\.ZD2\$).',
      );
    }

    final ParsedZd2Effect parsed;
    try {
      parsed = Zd2Parser.parse(zd2Bytes, sourceFilename: normalizedFilename);
    } on Zd2ParseException catch (e) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidZd2,
        message: e.message,
        cause: e,
      );
    }

    if ((parsed.intEffectId & 0xFFFFFFFF) == 0) {
      throw const ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.invalidZd2,
        message: 'Invalid .ZD2 file: effect ID 0x00000000 is reserved.',
      );
    }

    _validateStrictGenerationCompatibility(
      parsed: parsed,
      activeFamily: activeFamily,
    );

    if (!parsed.checksumValid && parsed.checksumWarning != null) {
      _logWarn(
        'Install "$normalizedFilename" (${parsed.effectId}): ${parsed.checksumWarning}',
      );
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

        final hasGroup = doc.groupBlocks.any(
          (g) => g.groupByte == parsed.groupByte,
        );
        if (!hasGroup) {
          final hexGroup =
              parsed.groupByte.toRadixString(16).toUpperCase().padLeft(2, '0');
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.missingGroup,
            message:
                'Target category group 0x$hexGroup (${parsed.groupName}) does not exist in this pedal\'s $flstFilename.',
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
                  'Collision detected: effect ID ${parsed.effectId} ("${entryById.filename}") '
                  'and filename "$normalizedFilename" (${entryByFilename.effectId}) refer to different entries.',
            );
          }
          if (!allowOverwrite) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.alreadyInstalled,
              message:
                  'Effect "$normalizedFilename" (${parsed.effectId}) is already present on the pedal. '
                  'Enable overwrite to replace it.',
            );
          }
          wasOverwrite = true;
        } else if (entryById != null) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.collision,
            message:
                'Collision detected: effect ID ${parsed.effectId} is already assigned to '
                '"${entryById.filename}" on the pedal (incoming filename: "$normalizedFilename").',
          );
        } else if (entryByFilename != null) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.collision,
            message:
                'Collision detected: filename "$normalizedFilename" is already assigned to '
                'effect ID ${entryByFilename.effectId} on the pedal (incoming ID: ${parsed.effectId}).',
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
                'Unable to verify onboard flash free space (60 29 query unavailable). Aborting write for safety.',
          );
        }

        Uint8List? existingZd2Bytes;
        if (wasOverwrite) {
          _emitProgress(
            onProgress,
            stage: 'backing_up',
            message: 'Downloading existing $normalizedFilename for backup...',
            fraction: 0.28,
          );
          existingZd2Bytes = await session.downloadFile(normalizedFilename);
        }

        final replacedBytes = existingZd2Bytes?.length ?? 0;
        if (!ZoomFlashSafetyPolicy.hasSufficientFreeSpace(
          freeBytes: flashBefore.freeBytes,
          incomingFileBytes: zd2Bytes.length,
          replacedFileBytes: replacedBytes,
        )) {
          final projectedFree =
              flashBefore.freeBytes + replacedBytes - zd2Bytes.length;
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.insufficientFreeSpace,
            message:
                'Insufficient pedal flash headroom: installing "$normalizedFilename" '
                '(${ZoomFlashStorageInfo.formatByteCount(zd2Bytes.length)}) would leave '
                '${ZoomFlashStorageInfo.formatByteCount(projectedFree < 0 ? 0 : projectedFree)}, '
                'below the ${ZoomFlashStorageInfo.formatByteCount(ZoomFlashSafetyPolicy.minFreeSpaceBytes)} safety floor.',
          );
        }

        _emitProgress(
          onProgress,
          stage: 'backing_up',
          message: 'Saving immutable local safety backup...',
          fraction: 0.35,
        );

        final modelName = _resolveModelName(doc, activeFamily);
        final FlstBackupEntry flstBackup;
        Zd2BackupEntry? previousZd2Backup;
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
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.backupFailed,
            message: 'Failed to persist pre-write local backup: $err',
            cause: err,
          );
        }

        // Build and pre-verify updated FLST_SEQ.ZT2 BEFORE sending any write SysEx.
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
                e.filename.trim().toUpperCase() == normalizedFilename,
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

        // Step A: Upload .ZD2 first (with read-back verification).
        _emitProgress(
          onProgress,
          stage: 'uploading_zd2',
          message: 'Uploading $normalizedFilename...',
          fraction: 0.45,
        );
        try {
          await session.uploadFile(
            normalizedFilename,
            zd2Bytes,
            deleteExistingFirst: true,
            verifyReadBack: true,
            onProgress: (sent, total) {
              final frac = total > 0 ? 0.45 + 0.35 * (sent / total) : 0.65;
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
          rethrow;
        }

        // Step B: Upload updated FLST_SEQ.ZT2 second (with automatic rollback on failure).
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
          message: 'Installed $normalizedFilename successfully.',
          fraction: 1.0,
        );

        return ZoomEffectInstallResult(
          parsedEffect: parsed,
          filename: normalizedFilename,
          wasOverwrite: wasOverwrite,
          flstBackup: flstBackup,
          previousZd2Backup: previousZd2Backup,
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
                'Refused to remove protected system file "${targetEntry.filename}".',
          );
        }

        _emitProgress(
          onProgress,
          stage: 'backing_up',
          message: 'Backing up $flstFilename and ${targetEntry.filename}...',
          fraction: 0.30,
        );

        final modelName = _resolveModelName(doc, activeFamily);
        final FlstBackupEntry flstBackup;
        try {
          flstBackup = await backupRepository.saveBackup(
            modelName: modelName,
            bytes: rawFlstBytes,
          );
        } catch (err) {
          throw ZoomEffectSafetyException(
            code: ZoomEffectSafetyErrorCode.backupFailed,
            message: 'Failed to persist pre-remove $flstFilename backup: $err',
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
                  'Failed to persist pre-remove backup of "${targetEntry.filename}": $err',
              cause: err,
            );
          }
        } else {
          if (!allowMissingFileCleanup) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.missingFileOnFlash,
              message:
                  'Could not download "${targetEntry.filename}" from flash for backup ($downloadError). '
                  'Aborting removal before modifying $flstFilename.',
              cause: downloadError,
            );
          }
          final existsOnFlash = await session.fileExists(targetEntry.filename);
          if (existsOnFlash) {
            throw ZoomEffectSafetyException(
              code: ZoomEffectSafetyErrorCode.missingFileOnFlash,
              message:
                  'File "${targetEntry.filename}" still exists on flash but could not be downloaded for backup ($downloadError). '
                  'Aborting removal.',
              cause: downloadError,
            );
          }
          _logWarn(
            'Proceeding with missing-file cleanup for "${targetEntry.filename}" '
            '(${targetEntry.effectId}): confirmed absent on flash.',
          );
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

        // Step B: Delete .ZD2 last.
        _emitProgress(
          onProgress,
          stage: 'deleting_zd2',
          message: 'Deleting ${targetEntry.filename} from pedal flash...',
          fraction: 0.85,
        );
        await session.deleteFile(targetEntry.filename, ignoreNotFound: true);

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
          message: 'Removed ${targetEntry.filename} successfully.',
          fraction: 1.0,
        );

        return ZoomEffectRemoveResult(
          removedEntry: targetEntry,
          flstBackup: flstBackup,
          zd2Backup: zd2Backup,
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

        String modelName = activeFamily.displayName;
        try {
          final liveDoc = FlstSeqDocument.parse(liveFlstBytes);
          modelName = _resolveModelName(liveDoc, activeFamily);
        } catch (_) {
          modelName = _resolveModelName(backupDoc, activeFamily);
        }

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
            'Target device ${activeFamily.displayName} (${targetGen.displayName}) does not support Zoom .ZD2 installation.',
      );
    }

    final effectGen = parsed.generation;
    if (effectGen == null || effectGen == DeviceGeneration.unknown) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.incompatibleGeneration,
        message:
            'Refused to install "${parsed.name}" (${parsed.effectId}): hardware generation is unknown or unspecified in .ZD2 targetMask '
            '(0x${parsed.targetMask.toRadixString(16).toUpperCase().padLeft(8, '0')}).',
      );
    }

    if (effectGen != targetGen) {
      throw ZoomEffectSafetyException(
        code: ZoomEffectSafetyErrorCode.incompatibleGeneration,
        message:
            'Refused to install "${parsed.name}" (${parsed.effectId}): effect targets '
            '${effectGen.displayName} and is incompatible with ${targetGen.displayName}.',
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

  static String _resolveModelName(
    FlstSeqDocument doc,
    DeviceFamily activeFamily,
  ) {
    final fromHeader = doc.deviceName?.trim();
    if (fromHeader != null && fromHeader.isNotEmpty) {
      return fromHeader;
    }
    return activeFamily.displayName;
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
