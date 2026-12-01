import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

import '../core/diagnostics/app_diagnostics_log.dart';
import '../core/midi/midi_message.dart';
import '../core/midi/midi_transport.dart';
import '../core/zd2/flst_seq_parser.dart';
import 'sysex_codec.dart';
import 'zoom_ms_plus_protocol.dart';

/// Exception thrown when a Zoom `0x60` file transfer or flash write/delete
/// operation fails, times out, is cancelled, or fails CRC/read-back verification.
class ZoomFileTransferException implements Exception {
  final String message;

  const ZoomFileTransferException(this.message);

  @override
  String toString() => 'ZoomFileTransferException: $message';
}

/// Immutable snapshot of onboard flash storage metrics reported by a Zoom
/// `0x6E` pedal in response to `0x60 0x29` (`60 04 29` reply).
class ZoomFlashStorageInfo {
  /// Total onboard flash storage capacity in bytes (`data[11..15]`).
  final int totalBytes;

  /// Available free flash storage in bytes (`data[16..20]`).
  final int freeBytes;

  /// Raw `60 04 29` SysEx reply bytes retained for hardware diagnostics.
  final Uint8List rawReplyBytes;

  ZoomFlashStorageInfo({
    required this.totalBytes,
    required this.freeBytes,
    required List<int> rawReplyBytes,
  }) : rawReplyBytes =
           Uint8List.fromList(rawReplyBytes).asUnmodifiableView();

  /// Computed bytes currently occupied on flash (`max(0, totalBytes - freeBytes)`).
  int get usedBytes => totalBytes > freeBytes ? totalBytes - freeBytes : 0;

  /// Computed fraction of flash storage used (`0.0 .. 1.0`).
  double get usedFraction =>
      totalBytes > 0 ? (usedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  /// Full uppercase space-separated hex string of [rawReplyBytes].
  String get rawReplyHex => rawReplyBytes
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(' ');

  /// Human-readable `used / free / total (percent%)` summary string.
  String formatSummary() {
    final pct = (usedFraction * 100).toStringAsFixed(1);
    return '${formatByteCount(usedBytes)} used / '
        '${formatByteCount(freeBytes)} free / '
        '${formatByteCount(totalBytes)} total ($pct%)';
  }

  /// Formats a byte count using B, KB, or MB units.
  static String formatByteCount(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ZoomFlashStorageInfo &&
          runtimeType == other.runtimeType &&
          totalBytes == other.totalBytes &&
          freeBytes == other.freeBytes &&
          _bytesEqual(rawReplyBytes, other.rawReplyBytes);

  @override
  int get hashCode => Object.hash(
        totalBytes,
        freeBytes,
        Object.hashAll(rawReplyBytes),
      );

  @override
  String toString() => 'ZoomFlashStorageInfo(${formatSummary()})';
}

/// Immutable diagnostic record for a custom `.ZD2` file that could not be
/// downloaded or parsed during onboard hardware effect discovery.
class FailedCustomEffectDiscovery {
  /// Filename reported by `FLST_SEQ.ZT2` (e.g., `'BPM_MDL.ZD2'`).
  final String filename;

  /// Normalized uppercase `'0xXXXXXXXX'` effect ID reported by `FLST_SEQ.ZT2`.
  final String effectId;

  /// Concise human-readable reason for the failure.
  final String reason;

  const FailedCustomEffectDiscovery({
    required this.filename,
    required this.effectId,
    required this.reason,
  });

  /// Concise one-line display summary.
  String get summary => '$filename ($effectId): $reason';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FailedCustomEffectDiscovery &&
          runtimeType == other.runtimeType &&
          filename == other.filename &&
          effectId == other.effectId &&
          reason == other.reason;

  @override
  int get hashCode => Object.hash(filename, effectId, reason);

  @override
  String toString() => 'FailedCustomEffectDiscovery($summary)';
}

/// Typed outcome of a read-only onboard hardware effect discovery pass
/// (`FLST_SEQ.ZT2` + uncached custom `.ZD2` downloads).
class DeviceEffectDiscoveryResult {
  /// True when `FLST_SEQ.ZT2` was downloaded and parsed successfully.
  final bool success;

  /// Human-readable reason when [success] is false (or `null` on success).
  final String? failureReason;

  /// Authoritative installed `FLST_SEQ.ZT2` entries read from the pedal.
  final List<FlstEffectEntry> installedEntries;

  /// Normalized uppercase `'0xXXXXXXXX'` effect IDs installed on the pedal.
  final Set<String> installedEffectIds;

  /// Installed effect IDs resolved from the active pedal's stock catalog (Tier 1).
  final Set<String> stockIds;

  /// Installed effect IDs resolved from sibling cross-model catalogs (Tier 2).
  final Set<String> crossModelIds;

  /// Installed custom `.ZD2` effect IDs (both previously cached and newly cached).
  final Set<String> cachedCustomIds;

  /// Custom `.ZD2` effect IDs newly downloaded and persisted during this scan.
  final Set<String> newlyCachedCustomIds;

  /// Filenames of uncached custom `.ZD2` files that failed to download or parse.
  final List<String> failedCustomFilenames;

  /// Detailed records (`filename`, `effectId`, `reason`) for failed custom `.ZD2` files.
  final List<FailedCustomEffectDiscovery> failedCustomEffects;

  /// Best-effort flash storage metrics queried via `0x60 0x29` during the session, if supported.
  final ZoomFlashStorageInfo? flashStorageInfo;

  /// True/false outcome of lossless `FlstSeqDocument` round-trip verification during scan.
  final bool? flstRoundTripPassed;

  DeviceEffectDiscoveryResult({
    required this.success,
    this.failureReason,
    List<FlstEffectEntry> installedEntries = const [],
    Set<String> installedEffectIds = const {},
    Set<String> stockIds = const {},
    Set<String> crossModelIds = const {},
    Set<String> cachedCustomIds = const {},
    Set<String> newlyCachedCustomIds = const {},
    List<String> failedCustomFilenames = const [],
    List<FailedCustomEffectDiscovery> failedCustomEffects = const [],
    this.flashStorageInfo,
    this.flstRoundTripPassed,
  })  : installedEntries = List<FlstEffectEntry>.unmodifiable(installedEntries),
        installedEffectIds = Set<String>.unmodifiable(installedEffectIds),
        stockIds = Set<String>.unmodifiable(stockIds),
        crossModelIds = Set<String>.unmodifiable(crossModelIds),
        cachedCustomIds = Set<String>.unmodifiable(cachedCustomIds),
        newlyCachedCustomIds = Set<String>.unmodifiable(newlyCachedCustomIds),
        failedCustomFilenames =
            List<String>.unmodifiable(failedCustomFilenames),
        failedCustomEffects =
            List<FailedCustomEffectDiscovery>.unmodifiable(failedCustomEffects);

  factory DeviceEffectDiscoveryResult.failure(String reason) {
    return DeviceEffectDiscoveryResult(
      success: false,
      failureReason: reason,
    );
  }
}

/// Active strictly read-only PC-Mode session handle passed to the callback of
/// [ZoomFileTransferService.runReadSession].
///
/// Allows downloading `FLST_SEQ.ZT2` and multiple uncached `.ZD2` files within
/// a single PC-Mode (`0x52` ... `0x53`) transaction to avoid repeated mode switches.
class ZoomReadSession {
  final ZoomFileTransferService _service;
  final bool Function()? _isCancelled;
  bool _closed = false;

  ZoomReadSession._(this._service, this._isCancelled);

  void _ensureActive() {
    if (_closed) {
      throw const ZoomFileTransferException(
        'ZoomReadSession is already closed.',
      );
    }
    if (_isCancelled?.call() == true || !_service.transport.isConnected) {
      throw const ZoomFileTransferException(
        'File transfer cancelled because the device disconnected.',
      );
    }
  }

  /// Downloads a single file (e.g., `'FLST_SEQ.ZT2'` or `'MY_NAM.ZD2'`) from the
  /// connected Zoom pedal in read-only mode.
  ///
  /// Always closes the opened file handle (`0x60 0x21 0x40 ...` + `0x60 0x09`)
  /// in `finally` even if a chunk read times out or fails CRC verification.
  Future<Uint8List> downloadFile(String filename) async {
    _ensureActive();
    final tail = ZoomFileTransferService.basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }

    final openRequest = ZoomFileTransferService.buildOpenForReadMessage(
      tail,
      modelId: _service.modelId,
    );

    bool openDispatched = false;
    bool openSucceeded = false;
    MidiMessage? lastReply;

    try {
      // Drain any late/stale SysEx frame before issuing openForRead so
      // consecutive downloads in one session never drift off by one reply.
      await _service._drainStaleReplies();
      _ensureActive();

      // 1. Open file for read:
      //    F0 52 00 <modelId> 60 20 02 <9x 00> <ASCII filename> 00 F7
      //    Consume immediate ACK (e.g. 60 00 ...).
      openDispatched = true;
      _service._logControl('TX open("$tail")', openRequest);
      lastReply = await _service._sendAndAwaitZoomReply(
        openRequest,
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
      );
      _service._logControl('RX open("$tail")', lastReply);
      openSucceeded = true;

      final openErr = ZoomFileTransferService.parseErrorReply(
        lastReply,
        modelId: _service.modelId,
      );
      if (openErr != null) {
        final msg =
            '${openErr.description} while opening "$tail". '
            'Reply: ${ZoomFileTransferService.formatSysExSummary(lastReply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }

      _ensureActive();

      // 2. Matching zoomzt2.py: if the immediate reply to 60 20 02 is NOT
      //    already a 60 03 status reply (e.g., it is 00 00, 60 00, or an
      //    MS-60B+ 22-byte 60 04 20 00 ... command ACK), poll open result ONCE
      //    via F0 52 00 <modelId> 60 05 00 F7 and check the resulting 60 03 status.
      if (ZoomFileTransferService.parseStatusReply(
            lastReply,
            modelId: _service.modelId,
          ) ==
          null) {
        final openPollReq =
            ZoomFileTransferService.buildPollMessage(modelId: _service.modelId);
        _service._logControl('TX open-poll("$tail")', openPollReq);
        lastReply = await _service._sendAndAwaitZoomReply(
          openPollReq,
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
        _service._logControl('RX open-poll("$tail")', lastReply);

        final pollErr = ZoomFileTransferService.parseErrorReply(
          lastReply,
          modelId: _service.modelId,
        );
        if (pollErr != null) {
          final msg =
              '${pollErr.description} for "$tail". '
              'Reply: ${ZoomFileTransferService.formatSysExSummary(lastReply)}';
          _service._logMessage('ERR $msg');
          throw ZoomFileTransferException(msg);
        }
      }

      final buffer = BytesBuilder(copy: false);
      int chunkIndex = 0;

      // 3. Chunk read loop (strict 1-to-1 request/reply lockstep):
      //    a) 60 22 14 2F 60 00 0C 00 04 00 00 00 -> command ACK (60 04 22 00 ...,
      //       00 00, or 60 00) OR direct 60 04 22 01 data chunk/EOF
      //    b) 60 05 00 (whenever reply is NOT a 60 04 22 01 chunk) -> read
      //       60 04 22 01 ... data chunk (or EOF / 60 03 error)
      while (chunkIndex < _service.maxChunksPerFile) {
        _ensureActive();

        // a) Request next 512-byte chunk
        lastReply = await _service._sendAndAwaitZoomReply(
          ZoomFileTransferService.buildReadChunkRequestMessage(
            modelId: _service.modelId,
          ),
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
        final readAckErr = ZoomFileTransferService.parseErrorReply(
          lastReply,
          modelId: _service.modelId,
        );
        if (readAckErr != null) {
          if (readAckErr.code == -8 && chunkIndex > 0 && buffer.length > 0) {
            _service._logMessage(
              'INFO RX EOF("$tail" via status -8 after $chunkIndex chunks, '
              '${buffer.length} bytes)',
            );
            break;
          }
          final msg =
              '${readAckErr.description} requesting chunk $chunkIndex of "$tail". '
              'Reply: ${ZoomFileTransferService.formatSysExSummary(lastReply)}';
          _service._logMessage('ERR $msg');
          throw ZoomFileTransferException(msg);
        }

        _ensureActive();

        // b) Only accept direct chunk decoding when data[5] == 0x04 &&
        //    data[6] == 0x22 && data[7] == 0x01. Otherwise (e.g., MS-60B+
        //    60 04 22 00 ... command ACK, or 00 00 / 60 00), pull the real
        //    60 04 22 01 chunk / EOF via 60 05 00.
        final MidiMessage chunkReply;
        if (ZoomFileTransferService.isReadChunkDataFrame(
          lastReply,
          modelId: _service.modelId,
        )) {
          chunkReply = lastReply;
        } else {
          chunkReply = await _service._sendAndAwaitZoomReply(
            ZoomFileTransferService.buildPollMessage(modelId: _service.modelId),
            timeout: _service.packetTimeout,
            isCancelled: _isCancelled,
          );
          lastReply = chunkReply;

          final chunkErr = ZoomFileTransferService.parseErrorReply(
            chunkReply,
            modelId: _service.modelId,
          );
          if (chunkErr != null) {
            if (chunkErr.code == -8 && chunkIndex > 0 && buffer.length > 0) {
              _service._logMessage(
                'INFO RX EOF("$tail" via status -8 after $chunkIndex chunks, '
                '${buffer.length} bytes)',
              );
              break;
            }
            final msg =
                '${chunkErr.description} reading chunk $chunkIndex of "$tail". '
                'Reply: ${ZoomFileTransferService.formatSysExSummary(chunkReply)}';
            _service._logMessage('ERR $msg');
            throw ZoomFileTransferException(msg);
          }
        }

        final decoded = ZoomFileTransferService.decodeChunkResponseMessage(
          chunkReply,
          modelId: _service.modelId,
          filename: tail,
          chunkIndex: chunkIndex,
        );

        if (decoded.isEof) {
          _service._logControl(
            'RX EOF("$tail" after $chunkIndex chunks, ${buffer.length} bytes)',
            chunkReply,
          );
          break;
        }

        buffer.add(decoded.bytes);
        chunkIndex++;
      }

      if (chunkIndex >= _service.maxChunksPerFile) {
        final msg =
            'Aborted reading "$tail": exceeded maximum chunk limit '
            '(${_service.maxChunksPerFile} chunks). '
            'Last reply: ${ZoomFileTransferService.formatSysExSummary(lastReply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }

      final bytes = buffer.toBytes();
      if (bytes.isEmpty) {
        final msg =
            'File "$tail" returned 0 bytes (not found or unreadable on pedal). '
            'Last reply: ${ZoomFileTransferService.formatSysExSummary(lastReply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }
      return bytes;
    } finally {
      if (openDispatched && _service.transport.isConnected) {
        await _service._closeOpenFileHandle(
          filename: tail,
          awaitReplies: openSucceeded,
        );
      }
    }
  }

  /// Queries onboard flash capacity and free space via `0x60 0x29`:
  /// `F0 52 00 <modelId> 60 29 00 00 00 00 00 F7` -> `60 04 29 ...`.
  ///
  /// Logs the complete raw hex reply via `debugLogger` (`ZoomFileTransfer`) so
  /// hardware captures can be inspected verbatim. Returns `null` cleanly if the
  /// pedal times out, rejects `0x29` with a non-zero `60 03` status, or returns
  /// an unrecognized/truncated reply.
  Future<ZoomFlashStorageInfo?> queryFlashStorage() async {
    _ensureActive();
    await _service._drainStaleReplies();
    _ensureActive();

    final query = ZoomFileTransferService.buildFlashStorageQueryMessage(
      modelId: _service.modelId,
    );
    _service._logControl('TX flash-storage(60 29)', query);

    MidiMessage reply;
    try {
      reply = await _service._sendAndAwaitZoomReply(
        query,
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
      );
    } on TimeoutException {
      _service._logMessage(
        'WARN flash-storage(60 29) timed out without reply.',
      );
      return null;
    }

    _service._logMessage(
      'RX flash-storage(60 29) raw: ${ZoomFileTransferService.formatFullSysExHex(reply)}',
    );

    // If the pedal replies with an immediate 60 00 / 00 00 or 60 04 29 00
    // command ACK first, issue one 60 05 00 poll.
    if (ZoomFileTransferService.isImmediateAck(
          reply,
          modelId: _service.modelId,
        )) {
      _ensureActive();
      final pollReq = ZoomFileTransferService.buildPollMessage(
        modelId: _service.modelId,
      );
      _service._logControl('TX flash-storage-poll(60 05)', pollReq);
      try {
        reply = await _service._sendAndAwaitZoomReply(
          pollReq,
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
      } on TimeoutException {
        _service._logMessage(
          'WARN flash-storage-poll(60 05) timed out without reply.',
        );
        return null;
      }
      _service._logMessage(
        'RX flash-storage-poll(60 05) raw: ${ZoomFileTransferService.formatFullSysExHex(reply)}',
      );
    }

    final err = ZoomFileTransferService.parseErrorReply(
      reply,
      modelId: _service.modelId,
    );
    if (err != null) {
      _service._logMessage(
        'WARN flash-storage(60 29) rejected (code ${err.code}): '
        '${ZoomFileTransferService.formatFullSysExHex(reply)}',
      );
      return null;
    }

    final parsed = ZoomFileTransferService.parseFlashStorageReply(
      reply,
      modelId: _service.modelId,
    );
    if (parsed == null) {
      _service._logMessage(
        'WARN flash-storage(60 29) unrecognized reply: '
        '${ZoomFileTransferService.formatFullSysExHex(reply)}',
      );
      return null;
    }

    _service._logMessage(
      'INFO flash-storage(60 29): ${parsed.formatSummary()}',
    );
    return parsed;
  }

  /// Checks whether [filename] exists on the connected pedal's internal flash
  /// using read-only `0x60 0x25` (`60 05 00` poll if needed) and always closes
  /// the check handle with `0x60 0x27` in `finally`.
  Future<bool> fileExists(String filename) async {
    _ensureActive();
    final tail = ZoomFileTransferService.basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }

    bool checkDispatched = false;
    bool checkAcked = false;
    try {
      await _service._drainStaleReplies();
      _ensureActive();

      final openReq = ZoomFileTransferService.buildFileCheckOpenMessage(
        tail,
        modelId: _service.modelId,
      );
      checkDispatched = true;
      _service._logControl('TX file-check("$tail")', openReq);
      var reply = await _service._sendAndAwaitZoomReply(
        openReq,
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
      );
      _service._logControl('RX file-check("$tail")', reply);
      checkAcked = true;

      if (ZoomFileTransferService.isImmediateAck(
            reply,
            modelId: _service.modelId,
          )) {
        _ensureActive();
        final pollReq = ZoomFileTransferService.buildPollMessage(
          modelId: _service.modelId,
        );
        _service._logControl('TX file-check-poll("$tail")', pollReq);
        reply = await _service._sendAndAwaitZoomReply(
          pollReq,
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
        _service._logControl('RX file-check-poll("$tail")', reply);
      }

      final status = ZoomFileTransferService.parseStatusReply(
        reply,
        modelId: _service.modelId,
      );
      if (status != null) {
        return status == 0;
      }

      final matchedName = ZoomFileTransferService.parseFileCheckEntryReply(
        reply,
        modelId: _service.modelId,
      );
      return matchedName != null && matchedName.isNotEmpty;
    } finally {
      if (checkDispatched && _service.transport.isConnected) {
        await _service._closeFileCheckHandle(
          label: tail,
          awaitReply: checkAcked,
        );
      }
    }
  }

  /// Lists onboard filenames matching [pattern] (default `'*.*'`) using read-only
  /// `0x60 0x25` (first entry), `0x60 0x05 0x00` poll if needed, `0x60 0x26`
  /// (subsequent entries), and `0x60 0x27` close in `finally`.
  ///
  /// Every entry is strictly NUL-terminated at the first `0x00` byte inside the
  /// filename field so trailing bytes are never read as part of a filename.
  Future<List<String>> listFiles({String pattern = '*.*'}) async {
    _ensureActive();
    final trimmed = pattern.trim();
    final effectivePattern =
        trimmed.isEmpty ? '*.*' : ZoomFileTransferService.basename(trimmed);

    bool checkDispatched = false;
    bool checkAcked = false;
    final filenames = <String>[];

    try {
      await _service._drainStaleReplies();
      _ensureActive();

      final openReq = ZoomFileTransferService.buildFileCheckOpenMessage(
        effectivePattern,
        modelId: _service.modelId,
      );
      checkDispatched = true;
      _service._logControl('TX file-list-open("$effectivePattern")', openReq);
      var reply = await _service._sendAndAwaitZoomReply(
        openReq,
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
      );
      _service._logControl('RX file-list-open("$effectivePattern")', reply);
      checkAcked = true;

      if (ZoomFileTransferService.isImmediateAck(
            reply,
            modelId: _service.modelId,
          )) {
        _ensureActive();
        final pollReq = ZoomFileTransferService.buildPollMessage(
          modelId: _service.modelId,
        );
        _service._logControl('TX file-list-poll("$effectivePattern")', pollReq);
        reply = await _service._sendAndAwaitZoomReply(
          pollReq,
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
        _service._logControl('RX file-list-poll("$effectivePattern")', reply);
      }

      if (ZoomFileTransferService.parseErrorReply(
            reply,
            modelId: _service.modelId,
          ) !=
          null) {
        return const [];
      }

      final firstEntry = ZoomFileTransferService.parseFileCheckEntryReply(
        reply,
        modelId: _service.modelId,
      );
      if (firstEntry == null || firstEntry.isEmpty) {
        return const [];
      }
      filenames.add(firstEntry);

      while (filenames.length < _service.maxFileListEntries) {
        _ensureActive();
        final nextReq = ZoomFileTransferService.buildFileCheckNextMessage(
          pattern: effectivePattern,
          modelId: _service.modelId,
        );
        _service._logControl('TX file-list-next("$effectivePattern")', nextReq);
        var nextReply = await _service._sendAndAwaitZoomReply(
          nextReq,
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
        );
        _service._logControl(
          'RX file-list-next("$effectivePattern")',
          nextReply,
        );

        if (ZoomFileTransferService.isImmediateAck(
              nextReply,
              modelId: _service.modelId,
            )) {
          _ensureActive();
          final pollReq = ZoomFileTransferService.buildPollMessage(
            modelId: _service.modelId,
          );
          _service._logControl(
            'TX file-list-next-poll("$effectivePattern")',
            pollReq,
          );
          nextReply = await _service._sendAndAwaitZoomReply(
            pollReq,
            timeout: _service.packetTimeout,
            isCancelled: _isCancelled,
          );
          _service._logControl(
            'RX file-list-next-poll("$effectivePattern")',
            nextReply,
          );
        }

        if (ZoomFileTransferService.parseErrorReply(
              nextReply,
              modelId: _service.modelId,
            ) !=
            null) {
          break;
        }

        final nextName = ZoomFileTransferService.parseFileCheckEntryReply(
          nextReply,
          modelId: _service.modelId,
        );
        if (nextName == null || nextName.isEmpty) {
          break;
        }
        filenames.add(nextName);
      }

      if (filenames.length >= _service.maxFileListEntries) {
        throw ZoomFileTransferException(
          'Aborted listing "$effectivePattern": exceeded maximum entry limit '
          '(${_service.maxFileListEntries}).',
        );
      }

      return List<String>.unmodifiable(filenames);
    } finally {
      if (checkDispatched && _service.transport.isConnected) {
        await _service._closeFileCheckHandle(
          label: effectivePattern,
          awaitReply: checkAcked,
        );
      }
    }
  }
}

/// Active PC-Mode write/delete session handle passed to the callback of
/// [ZoomFileTransferService.runWriteSession].
///
/// Extends [ZoomReadSession] so read-back verification, flash storage queries,
/// file checks, uploads, and deletes can execute within a single PC-Mode
/// (`0x52` ... `0x53`) transaction.
class ZoomWriteSession extends ZoomReadSession {
  ZoomWriteSession._(super.service, super.isCancelled) : super._();

  /// Deletes [filename] from onboard flash via `0x60 0x24`:
  /// `F0 52 00 <modelId> 60 24 <ASCII filename> 00 F7`.
  ///
  /// Matching `zoomzt2.py`, `60 24` does NOT issue a mandatory `60 05 00` poll
  /// unless the pedal returns an immediate `00 00` or `60 00` ACK:
  /// - `60 03 ...`: parses the 5-byte signed status code (`0` = OK; non-zero
  ///   respects [ignoreNotFound]).
  /// - `60 04 24 00 ...`: logs raw hex under `ZoomFileTransfer` and treats as
  ///   acknowledged (unless a non-zero error code byte is present at `data[8]`).
  Future<void> deleteFile(
    String filename, {
    bool ignoreNotFound = false,
  }) async {
    _ensureActive();
    final tail = ZoomFileTransferService.basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }

    await _service._drainStaleReplies();
    _ensureActive();

    final deleteReq = ZoomFileTransferService.buildDeleteFileMessage(
      tail,
      modelId: _service.modelId,
    );
    _service._logControl('TX delete("$tail")', deleteReq);

    var reply = await _service._sendAndAwaitZoomReply(
      deleteReq,
      timeout: _service.packetTimeout,
      isCancelled: _isCancelled,
    );
    _service._logMessage(
      'RX delete("$tail") raw: ${ZoomFileTransferService.formatFullSysExHex(reply)}',
    );

    if (ZoomFileTransferService.isImmediateAck(
      reply,
      modelId: _service.modelId,
    )) {
      _ensureActive();
      final pollReq = ZoomFileTransferService.buildPollMessage(
        modelId: _service.modelId,
      );
      _service._logControl('TX delete("$tail")-poll', pollReq);
      reply = await _service._sendAndAwaitZoomReply(
        pollReq,
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
      );
      _service._logMessage(
        'RX delete("$tail")-poll raw: ${ZoomFileTransferService.formatFullSysExHex(reply)}',
      );
    }

    final status = ZoomFileTransferService.parseStatusReply(
      reply,
      modelId: _service.modelId,
    );
    if (status != null) {
      if (status != 0) {
        if (ignoreNotFound) {
          _service._logMessage(
            'INFO delete("$tail"): ignored non-zero status $status',
          );
          return;
        }
        final msg =
            'Pedal rejected delete for "$tail" (status $status). '
            'Reply: ${ZoomFileTransferService.formatSysExSummary(reply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }
      _service._logMessage('INFO delete("$tail"): status 0 (OK)');
    } else if (ZoomFileTransferService.isCommandAck(
      reply,
      subCmd: ZoomFileTransferService.subCmdDelete,
      modelId: _service.modelId,
    )) {
      final ackErrCode = reply.data.length > 9 ? reply.data[8] : 0;
      if (ackErrCode != 0) {
        if (ignoreNotFound) {
          _service._logMessage(
            'INFO delete("$tail"): ignored non-zero 60 04 24 ACK code $ackErrCode',
          );
          return;
        }
        final msg =
            'Pedal rejected delete for "$tail" (60 04 24 code $ackErrCode). '
            'Reply: ${ZoomFileTransferService.formatSysExSummary(reply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }
      _service._logMessage(
        'INFO delete("$tail"): acknowledged via 60 04 24 00',
      );
    } else {
      final msg =
          'Unexpected SysEx reply (expected 60 03 status or 60 04 24 00 ACK) '
          'for delete("$tail"): ${ZoomFileTransferService.formatSysExSummary(reply)}';
      _service._logMessage('ERR $msg');
      throw ZoomFileTransferException(msg);
    }

    if (_service.pacingDelay > Duration.zero && _service.transport.isConnected) {
      await Future<void>.delayed(_service.pacingDelay);
    }
  }

  /// Uploads [data] to onboard flash as [filename] in strict lockstep:
  /// 1. Optionally deletes any existing [filename] (`ignoreNotFound: true`).
  /// 2. Opens write handle via `60 20 01` and verifies `60 03` status `0`.
  /// 3. Streams [data] in chunks of up to 512 bytes via `60 23`, verifying
  ///    `60 03` status `0` per chunk and reporting [onProgress].
  /// 4. Always closes the handle (`60 21 40 00 00 00 00`) in `finally`.
  /// 5. Commits flash metadata via `60 09` (non-fatal on ACK timeout).
  /// 6. When [verifyReadBack] is `true`, downloads [filename] in the same
  ///    session and verifies byte-for-byte equality via [listEquals].
  Future<void> uploadFile(
    String filename,
    Uint8List data, {
    bool deleteExistingFirst = true,
    bool verifyReadBack = true,
    void Function(int bytesSent, int totalBytes)? onProgress,
  }) async {
    _ensureActive();
    final tail = ZoomFileTransferService.basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }
    if (data.isEmpty) {
      throw ZoomFileTransferException(
        'Cannot upload empty file "$tail" (0 bytes).',
      );
    }

    final totalChunks =
        (data.length + ZoomFileTransferService.defaultChunkSize - 1) ~/
            ZoomFileTransferService.defaultChunkSize;
    if (totalChunks > _service.maxChunksPerFile) {
      throw ZoomFileTransferException(
        'Cannot upload "$tail" (${data.length} bytes): $totalChunks chunks '
        'exceeds maxChunksPerFile (${_service.maxChunksPerFile}).',
      );
    }

    if (deleteExistingFirst) {
      await deleteFile(tail, ignoreNotFound: true);
      _ensureActive();
    }

    bool openDispatched = false;
    bool openAcked = false;

    try {
      await _service._drainStaleReplies();
      _ensureActive();

      final openReq = ZoomFileTransferService.buildOpenFileForWriteMessage(
        tail,
        modelId: _service.modelId,
      );
      openDispatched = true;
      _service._logControl(
        'TX open-write("$tail", ${data.length} bytes)',
        openReq,
      );

      final openStatus = await _service._sendAndResolveStatusReply(
        openReq,
        label: 'open-write("$tail")',
        timeout: _service.packetTimeout,
        isCancelled: _isCancelled,
        logRawHex: true,
      );
      openAcked = true;

      if (openStatus.code != 0) {
        final msg =
            'Pedal rejected open-write for "$tail" (status ${openStatus.code}). '
            'Reply: ${ZoomFileTransferService.formatSysExSummary(openStatus.reply)}';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }

      _service._logMessage(
        'INFO write-open("$tail"): streaming ${data.length} bytes in $totalChunks chunk(s)',
      );

      int offset = 0;
      int chunkIndex = 0;
      while (offset < data.length) {
        _ensureActive();
        final end =
            (offset + ZoomFileTransferService.defaultChunkSize).clamp(0, data.length);
        final rawChunk = Uint8List.sublistView(data, offset, end);
        final chunkReq = ZoomFileTransferService.buildWriteChunkMessage(
          rawChunk,
          modelId: _service.modelId,
        );

        final chunkStatus = await _service._sendAndResolveStatusReply(
          chunkReq,
          label: 'write-chunk("$tail", #$chunkIndex)',
          timeout: _service.packetTimeout,
          isCancelled: _isCancelled,
          logSuccessControl: false,
        );

        if (chunkStatus.code != 0) {
          final msg =
              'Pedal rejected write chunk $chunkIndex/$totalChunks of "$tail" '
              '(status ${chunkStatus.code}). '
              'Reply: ${ZoomFileTransferService.formatSysExSummary(chunkStatus.reply)}';
          _service._logMessage('ERR $msg');
          throw ZoomFileTransferException(msg);
        }

        offset = end;
        chunkIndex++;
        onProgress?.call(offset, data.length);

        if (_service.pacingDelay > Duration.zero &&
            _service.transport.isConnected) {
          await Future<void>.delayed(_service.pacingDelay);
        }
      }

      _service._logMessage(
        'INFO write-streamed("$tail"): $chunkIndex chunk(s), ${data.length} bytes acknowledged',
      );
    } finally {
      if (openDispatched && _service.transport.isConnected) {
        await _service._closeOpenFileHandle(
          filename: tail,
          awaitReplies: openAcked,
          // Flash may still be flushing after a large write (MS-60B+).
          replyTimeout: _service.packetTimeout > const Duration(seconds: 3)
              ? _service.packetTimeout
              : const Duration(seconds: 3),
        );
      }
    }

    // zoomzt2.py file_close(): 60 21 then 60 09 commits the written file.
    // Real MS+ firmware typically does not emit a SysEx ACK for 60 09, so a
    // TimeoutException here is expected and harmless when transfer/read-back
    // succeed. Only escalate a commit timeout to WARN if read-back later fails.
    bool commitTimedOut = false;
    if (_service.transport.isConnected) {
      try {
        final commit = ZoomFileTransferService.buildCloseFinalizeMessage(
          modelId: _service.modelId,
        );
        _service._logControl('TX commit("$tail")', commit);
        final ack = await _service._sendAndAwaitZoomReply(
          commit,
          timeout: _service.closeAckTimeout,
        );
        _service._logControl('RX commit("$tail")', ack);
      } on TimeoutException {
        commitTimedOut = true;
      } catch (e) {
        _service._logMessage('WARN commit("$tail") failed: $e');
      }
    }
    // Brief settle delay so flash is ready before read-back open.
    _ensureActive();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_service.pacingDelay > Duration.zero &&
        _service.transport.isConnected) {
      await Future<void>.delayed(_service.pacingDelay);
    }

    if (verifyReadBack) {
      _ensureActive();
      final Uint8List readBack;
      try {
        readBack = await downloadFile(tail);
      } catch (_) {
        if (commitTimedOut) {
          _service._logMessage(
            'WARN commit("$tail") did not receive a 60 09 ACK before read-back failed.',
          );
        }
        rethrow;
      }
      if (!listEquals(readBack, data)) {
        if (commitTimedOut) {
          _service._logMessage(
            'WARN commit("$tail") did not receive a 60 09 ACK before read-back mismatch.',
          );
        }
        final mismatchIdx = _firstMismatchIndex(data, readBack);
        final msg =
            'Read-back verification failed for "$tail": '
            'expected ${data.length} bytes, got ${readBack.length} bytes '
            '(first mismatch at byte $mismatchIdx).';
        _service._logMessage('ERR $msg');
        throw ZoomFileTransferException(msg);
      }
      _service._logMessage(
        'INFO verify-pass("$tail"): ${readBack.length} bytes verified byte-for-byte',
      );
    }
  }

  static int _firstMismatchIndex(Uint8List a, Uint8List b) {
    final minLen = a.length < b.length ? a.length : b.length;
    for (int i = 0; i < minLen; i++) {
      if (a[i] != b[i]) return i;
    }
    return minLen;
  }
}

/// Zoom USB-MIDI `0x60` file transfer client for Zoom MS+ and Zoom Four
/// (`0x6E` family) pedals.
///
/// Verified against real Zoom MS-60B+ hardware captures and `mungewell/zoom-zt2`:
/// - Read operations via [runReadSession] / [ZoomReadSession] (`60 20 02`, `60 22`,
///   `60 25`/`26`/`27`, `60 29`).
/// - Controlled write & delete operations via [runWriteSession] / [ZoomWriteSession]
///   (`60 24` delete, `60 20 01` open for write, `60 23` write chunk with 5-byte
///   inverted CRC32, `60 21 40` close handle, `60 09` commit, and read-back verification).
class ZoomFileTransferService {
  static const String logCategory = 'ZoomFileTransfer';

  static const int manufacturerId = ZoomMsPlusProtocol.manufacturerId; // 0x52
  static const int defaultModelId = ZoomMsPlusProtocol.familyIdByte; // 0x6E

  static const int cmdParameterEditEnable =
      ZoomMsPlusProtocol.cmdParameterEditEnable; // 0x50
  static const int cmdPcModeEnable = ZoomMsPlusProtocol.cmdPcModeEnable; // 0x52
  static const int cmdPcModeDisable =
      ZoomMsPlusProtocol.cmdPcModeDisable; // 0x53
  static const int cmdFileTransfer = 0x60;

  static const int subCmdAck = 0x00;
  static const int subCmdStatus = 0x03;
  static const int subCmdError = subCmdStatus;
  static const int subCmdDataChunk = 0x04;
  static const int subCmdPoll = 0x05;
  static const int subCmdCloseFinalize = 0x09;
  static const int subCmdOpen = 0x20;
  static const int subCmdCloseHandle = 0x21;
  static const int subCmdReadChunk = 0x22;
  static const int subCmdWriteChunk = 0x23;
  static const int subCmdDelete = 0x24;
  static const int subCmdCheckOpen = 0x25;
  static const int subCmdCheckNext = 0x26;
  static const int subCmdCheckClose = 0x27;
  static const int subCmdFlashStorage = 0x29;

  static const int openModeWrite = 0x01;
  static const int openModeRead = 0x02;

  static const int defaultChunkSize = 512;
  static const int defaultMaxChunksPerFile = 2048;
  static const int defaultMaxFileListEntries = 2048;

  final MidiTransport transport;
  final int modelId;
  final Duration packetTimeout;
  final Duration pcModeAckTimeout;
  final Duration closeAckTimeout;
  final Duration pacingDelay;
  final Duration staleDrainDuration;
  final int maxChunksPerFile;
  final int maxFileListEntries;

  /// Optional debug logger receiving concise control-frame traces (open, poll,
  /// EOF, commit, verify, close, and error frames; never per-chunk hex dumps).
  final void Function(String message)? debugLogger;

  /// Optional structured diagnostics log receiving entries under [logCategory].
  final AppDiagnosticsLog? diagnosticsLog;

  const ZoomFileTransferService({
    required this.transport,
    this.modelId = defaultModelId,
    this.packetTimeout = const Duration(milliseconds: 1200),
    this.pcModeAckTimeout = const Duration(milliseconds: 300),
    this.closeAckTimeout = const Duration(milliseconds: 250),
    this.pacingDelay = Duration.zero,
    this.staleDrainDuration = Duration.zero,
    this.maxChunksPerFile = defaultMaxChunksPerFile,
    this.maxFileListEntries = defaultMaxFileListEntries,
    this.debugLogger,
    this.diagnosticsLog,
  });

  void _logMessage(String message) {
    debugLogger?.call(message);
    final diag = diagnosticsLog;
    if (diag != null) {
      final level = message.startsWith('ERR ')
          ? DiagnosticLogLevel.error
          : message.startsWith('WARN ')
              ? DiagnosticLogLevel.warn
              : DiagnosticLogLevel.info;
      diag.add(logCategory, message, level: level);
    }
  }

  void _logControl(String label, MidiMessage? message) {
    if (debugLogger == null && diagnosticsLog == null) return;
    _logMessage('$label: ${formatSysExSummary(message)}');
  }

  /// Extracts the filename component without any directory path prefix.
  static String basename(String path) {
    final normalized = path.replaceAll('\\', '/').trim();
    final idx = normalized.lastIndexOf('/');
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }

  /// Builds `F0 52 00 <modelId> 52 F7` (Enter PC Mode).
  static MidiMessage buildPcModeEnableMessage({int modelId = defaultModelId}) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdPcModeEnable,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 53 F7` (Exit PC Mode).
  static MidiMessage buildPcModeDisableMessage({int modelId = defaultModelId}) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdPcModeDisable,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 50 F7` (Re-enable Parameter Edit Mode).
  static MidiMessage buildParameterEditEnableMessage({
    int modelId = defaultModelId,
  }) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdParameterEditEnable,
    ]);
  }

  /// Builds the `0x60 0x20 0x02` read-only file-open SysEx command:
  /// `F0 52 00 <modelId> 60 20 02 <9x 00> <ASCII bytes> 00 F7`.
  static MidiMessage buildOpenForReadMessage(
    String filename, {
    int modelId = defaultModelId,
  }) {
    final tail = basename(filename);
    final payload = <int>[
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdOpen,
      openModeRead,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ];
    for (final unit in tail.codeUnits) {
      payload.add(unit & 0x7F);
    }
    payload.add(0x00);
    return MidiMessage.sysEx(payload);
  }

  /// Builds the `0x60 0x20 0x01` file-open-for-write SysEx command:
  /// `F0 52 00 <modelId> 60 20 01 00 00 00 00 00 00 00 00 00 <ASCII filename bytes> 00 F7`
  /// (exactly 9 zero bytes after `0x01`, matching `60 20 02`).
  static MidiMessage buildOpenFileForWriteMessage(
    String filename, {
    int modelId = defaultModelId,
  }) {
    final tail = basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }
    final payload = <int>[
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdOpen,
      openModeWrite,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ];
    for (final unit in tail.codeUnits) {
      payload.add(unit & 0x7F);
    }
    payload.add(0x00);
    return MidiMessage.sysEx(payload);
  }

  /// Builds the `0x60 0x24` file-delete SysEx command:
  /// `F0 52 00 <modelId> 60 24 <ASCII filename bytes> 00 F7`
  /// (no extra zero bytes between `0x24` and the filename).
  static MidiMessage buildDeleteFileMessage(
    String filename, {
    int modelId = defaultModelId,
  }) {
    final tail = basename(filename);
    if (tail.isEmpty) {
      throw const ZoomFileTransferException('Filename cannot be empty.');
    }
    final payload = <int>[
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdDelete,
    ];
    for (final unit in tail.codeUnits) {
      payload.add(unit & 0x7F);
    }
    payload.add(0x00);
    return MidiMessage.sysEx(payload);
  }

  /// Builds the `0x60 0x23` file-write chunk SysEx command (`1 <= rawChunk.length <= 512`):
  /// `F0 52 00 <modelId> 60 23 40 00 00 00 00 <lenLsb> <lenMsb> 00 00 00 <packed7Bit> <crc5> F7`.
  static MidiMessage buildWriteChunkMessage(
    Uint8List rawChunk, {
    int modelId = defaultModelId,
  }) {
    final length = rawChunk.length;
    if (length < 1 || length > defaultChunkSize) {
      throw ZoomFileTransferException(
        'Write chunk length must be between 1 and $defaultChunkSize bytes '
        '(got $length).',
      );
    }
    final lenLsb = length & 0x7F;
    final lenMsb = (length >> 7) & 0x7F;
    final packed7Bit = SysexCodec.pack8BitTo7Bit(rawChunk);
    final crc5 = SysexCodec.calculateZoom7BitCrc(rawChunk);

    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdWriteChunk,
      0x40,
      0x00,
      0x00,
      0x00,
      0x00,
      lenLsb,
      lenMsb,
      0x00,
      0x00,
      0x00,
      ...packed7Bit,
      ...crc5,
    ]);
  }

  /// Decodes and CRC32-verifies an outgoing/incoming `0x60 0x23` write-chunk
  /// SysEx frame (`F0 52 00 <modelId> 60 23 40 00 00 00 00 <lenLsb> <lenMsb> 00 00 00 <packed7Bit> <crc5> F7`).
  static Uint8List decodeWriteChunkMessage(
    Uint8List sysex, {
    int modelId = defaultModelId,
  }) {
    if (sysex.length < 24 || sysex.first != 0xF0 || sysex.last != 0xF7) {
      throw ZoomFileTransferException(
        'Malformed 60 23 write chunk SysEx (length ${sysex.length}).',
      );
    }
    if (sysex[1] != manufacturerId ||
        sysex[2] != 0x00 ||
        sysex[3] != (modelId & 0x7F) ||
        sysex[4] != cmdFileTransfer ||
        sysex[5] != subCmdWriteChunk ||
        sysex[6] != 0x40 ||
        sysex[7] != 0x00 ||
        sysex[8] != 0x00 ||
        sysex[9] != 0x00 ||
        sysex[10] != 0x00 ||
        sysex[13] != 0x00 ||
        sysex[14] != 0x00 ||
        sysex[15] != 0x00) {
      throw ZoomFileTransferException(
        'Invalid 60 23 write chunk header: ${formatSysExSummary(MidiMessage(sysex))}',
      );
    }

    final rawLength = ((sysex[12] & 0x7F) << 7) | (sysex[11] & 0x7F);
    if (rawLength < 1 || rawLength > defaultChunkSize) {
      throw ZoomFileTransferException(
        'Invalid 60 23 write chunk decoded length ($rawLength).',
      );
    }

    final expectedPackedLen = rawLength + ((rawLength + 6) ~/ 7);
    const payloadStart = 16;
    final crcStart = sysex.length - 6;
    final availablePackedLen = crcStart - payloadStart;
    if (availablePackedLen != expectedPackedLen) {
      throw ZoomFileTransferException(
        'Write chunk packed payload length mismatch: '
        'expected $expectedPackedLen bytes, got $availablePackedLen.',
      );
    }

    final unpacked = SysexCodec.unpack7BitTo8Bit(
      sysex,
      start: payloadStart,
      end: payloadStart + expectedPackedLen - 1,
    );
    final block = unpacked.length == rawLength
        ? unpacked
        : Uint8List.fromList(unpacked.sublist(0, rawLength));

    final receivedCrc = (sysex[crcStart] & 0x7F) |
        ((sysex[crcStart + 1] & 0x7F) << 7) |
        ((sysex[crcStart + 2] & 0x7F) << 14) |
        ((sysex[crcStart + 3] & 0x7F) << 21) |
        ((sysex[crcStart + 4] & 0x0F) << 28);
    final expectedCrc = (SysexCodec.calculateCrc32(block) ^ 0xFFFFFFFF) >>> 0;
    if ((receivedCrc >>> 0) != expectedCrc) {
      throw ZoomFileTransferException(
        'CRC32 mismatch in 60 23 write chunk '
        '(received 0x${(receivedCrc >>> 0).toRadixString(16)}, '
        'expected 0x${expectedCrc.toRadixString(16)}).',
      );
    }

    return block;
  }

  /// Builds `F0 52 00 <modelId> 60 05 00 F7` (Poll / pull file transfer status or chunk).
  static MidiMessage buildPollMessage({int modelId = defaultModelId}) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdPoll,
      0x00,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 60 22 14 2F 60 00 0C 00 04 00 00 00 F7`
  /// (Request next 512-byte chunk from opened read handle).
  static MidiMessage buildReadChunkRequestMessage({
    int modelId = defaultModelId,
  }) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdReadChunk,
      0x14,
      0x2F,
      0x60,
      0x00,
      0x0C,
      0x00,
      0x04,
      0x00,
      0x00,
      0x00,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 60 21 40 00 00 00 00 F7` (Close file handle step 1).
  static MidiMessage buildCloseHandleMessage({int modelId = defaultModelId}) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdCloseHandle,
      0x40,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 60 09 F7` (Close file handle finalize step 2).
  static MidiMessage buildCloseFinalizeMessage({int modelId = defaultModelId}) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdCloseFinalize,
    ]);
  }

  /// Builds `F0 52 00 <modelId> 60 29 00 00 00 00 00 F7`
  /// (Query onboard flash capacity and free space).
  static MidiMessage buildFlashStorageQueryMessage({
    int modelId = defaultModelId,
  }) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdFlashStorage,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);
  }

  /// Encodes a Zoom `60 04 29` flash-storage reply frame matching real
  /// hardware (`F0 52 00 <modelId> 60 04 29 01 00 08 00 <5B total> <5B free> 00 00 00 00 00 F7`).
  static MidiMessage encodeFlashStorageReplyMessage({
    required int totalBytes,
    required int freeBytes,
    int modelId = defaultModelId,
  }) {
    final t = totalBytes & 0xFFFFFFFF;
    final f = freeBytes & 0xFFFFFFFF;
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdDataChunk,
      subCmdFlashStorage,
      0x01,
      0x00,
      0x08,
      0x00,
      t & 0x7F,
      (t >> 7) & 0x7F,
      (t >> 14) & 0x7F,
      (t >> 21) & 0x7F,
      (t >> 28) & 0x0F,
      f & 0x7F,
      (f >> 7) & 0x7F,
      (f >> 14) & 0x7F,
      (f >> 21) & 0x7F,
      (f >> 28) & 0x0F,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
    ]);
  }

  /// Parses a Zoom `60 04 29` flash-storage reply frame:
  /// - `totalBytes`: 5-byte 7-bit LSB-first integer at `data[11..15]`
  /// - `freeBytes`: 5-byte 7-bit LSB-first integer at `data[16..20]`
  ///
  /// Returns `null` if [message] is truncated or does not match `60 04 29`.
  static ZoomFlashStorageInfo? parseFlashStorageReply(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    if (!message.isSysEx || data.length < 22) return null;
    if (data[1] != manufacturerId ||
        data[2] != 0x00 ||
        data[3] != (modelId & 0x7F) ||
        data[4] != cmdFileTransfer ||
        data[5] != subCmdDataChunk ||
        data[6] != subCmdFlashStorage ||
        data.last != 0xF7) {
      return null;
    }

    final totalBytes = ((data[11] & 0x7F) |
            ((data[12] & 0x7F) << 7) |
            ((data[13] & 0x7F) << 14) |
            ((data[14] & 0x7F) << 21) |
            ((data[15] & 0x0F) << 28)) &
        0xFFFFFFFF;

    final freeBytes = ((data[16] & 0x7F) |
            ((data[17] & 0x7F) << 7) |
            ((data[18] & 0x7F) << 14) |
            ((data[19] & 0x7F) << 21) |
            ((data[20] & 0x0F) << 28)) &
        0xFFFFFFFF;

    return ZoomFlashStorageInfo(
      totalBytes: totalBytes,
      freeBytes: freeBytes,
      rawReplyBytes: data,
    );
  }

  /// Builds `F0 52 00 <modelId> 60 25 00 00 <ASCII pattern> 00 F7`
  /// (Open read-only file-check / wildcard listing cursor).
  static MidiMessage buildFileCheckOpenMessage(
    String pattern, {
    int modelId = defaultModelId,
  }) {
    final tail = basename(pattern);
    final payload = <int>[
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdCheckOpen,
      0x00,
      0x00,
    ];
    for (final unit in tail.codeUnits) {
      payload.add(unit & 0x7F);
    }
    payload.add(0x00);
    return MidiMessage.sysEx(payload);
  }

  /// Builds `F0 52 00 <modelId> 60 26 00 00 <ASCII pattern> 00 F7`
  /// (Advance read-only wildcard listing cursor to next entry).
  static MidiMessage buildFileCheckNextMessage({
    String pattern = '*.*',
    int modelId = defaultModelId,
  }) {
    final tail = basename(pattern);
    final payload = <int>[
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdCheckNext,
      0x00,
      0x00,
    ];
    for (final unit in tail.codeUnits) {
      payload.add(unit & 0x7F);
    }
    payload.add(0x00);
    return MidiMessage.sysEx(payload);
  }

  /// Builds `F0 52 00 <modelId> 60 27 F7` (Close file-check handle).
  static MidiMessage buildFileCheckCloseMessage({
    int modelId = defaultModelId,
  }) {
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdCheckClose,
    ]);
  }

  /// Encodes a Zoom `60 04 <25|26>` file-check / wildcard entry reply frame
  /// with a 13-byte filename field at `data[15..27]` for deterministic tests
  /// and mock simulation.
  static MidiMessage encodeFileCheckEntryReplyMessage(
    String? filename, {
    int subCmd = subCmdCheckOpen,
    int modelId = defaultModelId,
    List<int> trailingBytesAfterNul = const [],
  }) {
    final field = Uint8List(13);
    final clean = filename ?? '';
    int pos = 0;
    for (int i = 0; i < clean.length && pos < 12; i++) {
      field[pos++] = clean.codeUnitAt(i) & 0x7F;
    }
    field[pos] = 0x00;
    for (int i = 0;
        i < trailingBytesAfterNul.length && (pos + 1 + i) < field.length;
        i++) {
      field[pos + 1 + i] = trailingBytesAfterNul[i] & 0x7F;
    }

    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdDataChunk,
      subCmd & 0x7F,
      0x01,
      0x00,
      0x10,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      ...field,
    ]);
  }

  /// Parses a Zoom `60 04 <25|26>` file-check / wildcard entry reply frame,
  /// strictly NUL-terminating at the very first `0x00` byte inside the 13-byte
  /// filename field (`data[15..27]`) so trailing bytes are never included.
  ///
  /// Returns `null` if [message] is not a `60 04 <25|26>` frame, or `''` if
  /// the filename field starts with `0x00` (end of listing).
  static String? parseFileCheckEntryReply(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    if (!message.isSysEx || data.length < 17) return null;
    if (data[1] != manufacturerId ||
        data[2] != 0x00 ||
        data[3] != (modelId & 0x7F) ||
        data[4] != cmdFileTransfer ||
        data[5] != subCmdDataChunk ||
        (data[6] != subCmdCheckOpen && data[6] != subCmdCheckNext) ||
        data.last != 0xF7) {
      return null;
    }

    const int filenameStart = 15;
    const int maxFilenameFieldBytes = 13;
    final limit = (filenameStart + maxFilenameFieldBytes).clamp(
      filenameStart,
      data.length - 1,
    );
    final chars = <int>[];
    for (int i = filenameStart; i < limit; i++) {
      final b = data[i];
      if (b == 0x00) break; // Strict NUL termination at first 0x00
      if (b >= 0x20 && b <= 0x7E) {
        chars.add(b);
      }
    }
    return String.fromCharCodes(chars).trim();
  }

  /// Returns true when [message] is an immediate `60 00` ACK (`F0 52 00 <modelId> 60 00 ... F7`)
  /// indicating that a follow-up `60 05 00` poll is required to pull the result.
  static bool isImmediateFileTransferAck(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    return message.isSysEx &&
        data.length >= 6 &&
        data[1] == manufacturerId &&
        data[2] == 0x00 &&
        data[3] == (modelId & 0x7F) &&
        data[4] == cmdFileTransfer &&
        data[5] == subCmdAck;
  }

  /// Returns true when [message] is either a `60 00` file-transfer ACK
  /// ([isImmediateFileTransferAck]) or a Zoom `00 00` immediate ACK
  /// (`F0 52 00 <modelId> 00 00 F7`), both of which require a follow-up
  /// `60 05 00` poll to obtain the `60 03` / `60 04` result.
  static bool isImmediateAck(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    if (isImmediateFileTransferAck(message, modelId: modelId)) {
      return true;
    }
    final data = message.data;
    return message.isSysEx &&
        data.length == 7 &&
        data[1] == manufacturerId &&
        data[2] == 0x00 &&
        data[3] == (modelId & 0x7F) &&
        data[4] == 0x00 &&
        data[5] == 0x00 &&
        data[6] == 0xF7;
  }

  /// Returns true when [message] is an MS-60B+ style command-ACK frame
  /// (`F0 52 00 <modelId> 60 04 <cmd> 00 ... F7`, i.e. `data[7] == 0x00`),
  /// as distinct from a data/result frame (`data[7] == 0x01`).
  static bool isCommandAck(
    MidiMessage message, {
    int? subCmd,
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    return message.isSysEx &&
        data.length >= 9 &&
        data[1] == manufacturerId &&
        data[2] == 0x00 &&
        data[3] == (modelId & 0x7F) &&
        data[4] == cmdFileTransfer &&
        data[5] == subCmdDataChunk &&
        (subCmd == null || data[6] == (subCmd & 0x7F)) &&
        data[7] == 0x00 &&
        data.last == 0xF7;
  }

  /// Returns true when [message] is a real `60 04 22 01` read-chunk data or EOF
  /// frame (`F0 52 00 <modelId> 60 04 22 01 ... F7`), as distinct from a
  /// `60 04 22 00` command-ACK or `00 00` / `60 00` immediate ACK.
  static bool isReadChunkDataFrame(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    return message.isSysEx &&
        data.length >= 9 &&
        data[1] == manufacturerId &&
        data[2] == 0x00 &&
        data[3] == (modelId & 0x7F) &&
        data[4] == cmdFileTransfer &&
        data[5] == subCmdDataChunk &&
        data[6] == subCmdReadChunk &&
        data[7] == 0x01 &&
        data.last == 0xF7;
  }

  /// Formats all bytes of [message] as space-separated uppercase hex without truncation.
  static String formatFullSysExHex(MidiMessage? message) {
    if (message == null) return '<none>';
    return message.data
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
  }

  /// Decodes a NUL-terminated ASCII filename (`<ASCII bytes> 00`) from an
  /// outgoing `0x60 0x20 0x02` or `0x60 0x25` packet.
  static String decodeOpenFilename(List<int> bytes) {
    final chars = <int>[];
    for (int i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if (b == 0x00) break;
      if (b >= 0x20 && b <= 0x7E) {
        chars.add(b);
      }
    }
    return String.fromCharCodes(chars).trim();
  }

  /// Parses a Zoom `0x60 0x03` file-operation status SysEx reply
  /// (`F0 52 00 <modelId> 60 03 <5-byte 7-bit signed int32> F7`).
  ///
  /// Returns the decoded signed 32-bit status code (`0` = OK/success,
  /// `-1` / `7F 7F 7F 7F 0F` = not found / not readable, etc.), or `null` when
  /// [message] is not a `0x60 0x03` status reply.
  static int? parseStatusReply(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final data = message.data;
    if (!message.isSysEx || data.length < 12) return null;
    if (data[1] != manufacturerId ||
        data[2] != 0x00 ||
        data[3] != (modelId & 0x7F) ||
        data[4] != cmdFileTransfer ||
        data[5] != subCmdStatus) {
      return null;
    }

    final raw = (data[6] & 0x7F) |
        ((data[7] & 0x7F) << 7) |
        ((data[8] & 0x7F) << 14) |
        ((data[9] & 0x7F) << 21) |
        ((data[10] & 0x0F) << 28);
    return raw.toSigned(32);
  }

  /// Parses a Zoom `0x60 0x03` status reply and returns an error record ONLY
  /// when the status code is non-zero (e.g., `-1` / `7F 7F 7F 7F 0F`).
  ///
  /// Returns `null` when [message] is not a `0x60 0x03` status reply OR when
  /// the status code is `0` (`F0 52 00 <modelId> 60 03 00 00 00 00 00 F7` = OK).
  static ({int code, String description})? parseErrorReply(
    MidiMessage message, {
    int modelId = defaultModelId,
  }) {
    final code = parseStatusReply(message, modelId: modelId);
    if (code == null || code == 0) return null;

    final desc = code == -1
        ? 'Pedal rejected open/read (code -1 / not readable)'
        : 'Pedal rejected open/read (code $code)';
    return (code: code, description: desc);
  }

  /// Builds a Zoom `0x60 0x03` status reply frame (`0` = `00 00 00 00 00` OK,
  /// `-1` = `7F 7F 7F 7F 0F` error) for deterministic testing and mock simulation.
  static MidiMessage buildStatusReplyMessage({
    required int code,
    int modelId = defaultModelId,
  }) {
    final unsigned = code & 0xFFFFFFFF;
    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdStatus,
      unsigned & 0x7F,
      (unsigned >> 7) & 0x7F,
      (unsigned >> 14) & 0x7F,
      (unsigned >> 21) & 0x7F,
      (unsigned >> 28) & 0x0F,
    ]);
  }

  /// Builds a Zoom `0x60 0x03` error reply frame (default `-1` = `7F 7F 7F 7F 0F`).
  static MidiMessage buildErrorReplyMessage({
    int code = -1,
    int modelId = defaultModelId,
  }) =>
      buildStatusReplyMessage(code: code, modelId: modelId);

  /// Formats a concise hex summary of a SysEx [message] for hardware diagnostics.
  static String formatSysExSummary(MidiMessage? message) {
    if (message == null) return '<none>';
    final data = message.data;
    String hexSlice(Iterable<int> bytes) => bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
    if (data.length <= 32) {
      return '${hexSlice(data)} (${data.length} bytes)';
    }
    final head = hexSlice(data.sublist(0, 20));
    final tail = hexSlice(data.sublist(data.length - 6));
    return '$head ... $tail (${data.length} bytes)';
  }

  /// Encodes an 8-bit data [chunk] into a Zoom `0x60 0x04` file-download chunk
  /// SysEx response frame matching real MS-60B+ / Zoom Four hardware:
  /// `F0 52 00 <modelId> 60 04 22 01 00 <lenLsb> <lenMsb> <packed7Bit> <crc5> F7`.
  ///
  /// Passing an empty [chunk] produces an EOF (`unpackedLength == 0`) response frame.
  static MidiMessage encodeChunkResponseMessage(
    Uint8List chunk, {
    int modelId = defaultModelId,
  }) {
    final length = chunk.length;
    final lenLsb = length & 0x7F;
    final lenMsb = (length >> 7) & 0x7F;

    if (length == 0) {
      return MidiMessage.sysEx([
        manufacturerId,
        0x00,
        modelId & 0x7F,
        cmdFileTransfer,
        subCmdDataChunk,
        subCmdReadChunk,
        0x01,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
      ]);
    }

    final packed = SysexCodec.pack8BitTo7Bit(chunk);
    final crc5 = SysexCodec.calculateZoom7BitCrc(chunk);

    return MidiMessage.sysEx([
      manufacturerId,
      0x00,
      modelId & 0x7F,
      cmdFileTransfer,
      subCmdDataChunk,
      subCmdReadChunk,
      0x01,
      0x00,
      lenLsb,
      lenMsb,
      ...packed,
      ...crc5,
    ]);
  }

  /// Decodes and CRC-verifies an incoming Zoom `0x60 0x04` file chunk SysEx reply.
  ///
  /// Returns `isEof: true` when `frame[5] != 0x04` or `unpackedLength == 0`.
  /// Throws [ZoomFileTransferException] when header is invalid, payload length
  /// is truncated, or the trailing 5-byte inverted CRC32 does not match.
  static ({bool isEof, Uint8List bytes}) decodeChunkResponseMessage(
    MidiMessage message, {
    int modelId = defaultModelId,
    String filename = '',
    int chunkIndex = 0,
  }) {
    final data = message.data;
    if (!message.isSysEx || data.length < 7) {
      return (isEof: true, bytes: Uint8List(0));
    }

    // Frame layout (with F0 at index 0, F7 at index data.length - 1):
    // [0..3]:  F0 52 00 <modelId>
    // [4..5]:  60 04
    // [6..8]:  22 01 00 (3 header bytes)
    // [9..10]: lenLsb, lenMsb -> unpackedLength = lenMsb * 128 + lenLsb
    // [11 .. data.length - 7]: 7-bit packed payload
    // [data.length - 6 .. data.length - 2]: 5-byte inverted CRC32
    // [data.length - 1]: F7
    final bodyLen = data.length - 2;
    if (bodyLen < 5 ||
        data[1] != manufacturerId ||
        data[2] != 0x00 ||
        data[3] != (modelId & 0x7F) ||
        data[4] != cmdFileTransfer) {
      throw ZoomFileTransferException(
        'Unexpected SysEx header while reading "$filename" chunk $chunkIndex: '
        '${formatSysExSummary(message)}',
      );
    }

    if (data[5] != subCmdDataChunk) {
      return (isEof: true, bytes: Uint8List(0));
    }

    if (data.length < 9 || data[6] != subCmdReadChunk || data[7] != 0x01) {
      final sub = data.length > 6
          ? data[6].toRadixString(16).padLeft(2, '0').toUpperCase()
          : '??';
      final flag = data.length > 7
          ? data[7].toRadixString(16).padLeft(2, '0').toUpperCase()
          : '??';
      throw ZoomFileTransferException(
        'Unexpected non-chunk 60 04 frame while reading "$filename" chunk $chunkIndex '
        '(expected 60 04 22 01, got 60 04 $sub $flag): '
        '${formatSysExSummary(message)}',
      );
    }

    if (bodyLen < 15) {
      return (isEof: true, bytes: Uint8List(0));
    }

    final length = ((data[10] & 0x7F) * 128) + (data[9] & 0x7F);
    if (length == 0) {
      return (isEof: true, bytes: Uint8List(0));
    }

    final expectedPackedLen = length + ((length + 6) ~/ 7);
    const payloadStart = 11;
    final crcStart = data.length - 6; // last 5 bytes before trailing 0xF7
    final availablePackedLen = crcStart - payloadStart;

    if (availablePackedLen < expectedPackedLen) {
      throw ZoomFileTransferException(
        'Truncated chunk $chunkIndex while reading "$filename": '
        'expected $expectedPackedLen packed bytes, got $availablePackedLen. '
        'Frame: ${formatSysExSummary(message)}',
      );
    }

    final unpacked = SysexCodec.unpack7BitTo8Bit(
      data,
      start: payloadStart,
      end: payloadStart + expectedPackedLen - 1,
    );
    final block = unpacked.length == length
        ? unpacked
        : Uint8List.sublistView(unpacked, 0, length);

    final receivedCrc = (data[crcStart] & 0x7F) |
        ((data[crcStart + 1] & 0x7F) << 7) |
        ((data[crcStart + 2] & 0x7F) << 14) |
        ((data[crcStart + 3] & 0x7F) << 21) |
        ((data[crcStart + 4] & 0x0F) << 28);
    final expectedCrc = (SysexCodec.calculateCrc32(block) ^ 0xFFFFFFFF) >>> 0;

    if ((receivedCrc >>> 0) != expectedCrc) {
      throw ZoomFileTransferException(
        'CRC32 mismatch on "$filename" chunk $chunkIndex '
        '(received 0x${(receivedCrc >>> 0).toRadixString(16)}, '
        'expected 0x${expectedCrc.toRadixString(16)}). '
        'Frame: ${formatSysExSummary(message)}',
      );
    }

    return (isEof: false, bytes: block);
  }

  /// Returns true when [message] is a Zoom SysEx reply matching [modelId],
  /// filtering out echoed host-to-pedal `60 05 00` poll commands so stray
  /// echoed polls can never shift request/response lockstep off by one.
  bool isZoomReply(MidiMessage message) {
    final data = message.data;
    if (!message.isSysEx ||
        data.length < 6 ||
        data[1] != manufacturerId ||
        data[2] != 0x00 ||
        data[3] != (modelId & 0x7F)) {
      return false;
    }
    // Host-to-pedal poll command (F0 52 00 <modelId> 60 05 00 F7) is never a
    // valid pedal reply; ignore it if echoed or delayed on the wire.
    if (data.length == 8 &&
        data[4] == cmdFileTransfer &&
        data[5] == subCmdPoll &&
        data[6] == 0x00) {
      _logControl('DROP stray poll echo', message);
      return false;
    }
    return true;
  }

  /// Runs [action] inside an exclusive, `try/finally`-protected PC-Mode (`0x52`)
  /// read-only transaction.
  ///
  /// Guarantees:
  /// 1. Live incoming SysEx dispatch is suppressed via [onSuppressLiveDispatch]
  ///    for the entire duration of the transaction.
  /// 2. Enters PC Mode (`0x52`) before invoking [action].
  /// 3. In `finally`, ALWAYS exits PC Mode (`0x53`), re-enters Parameter Edit
  ///    Mode (`0x50`), and restores live incoming SysEx dispatch — even when
  ///    a read fails, times out, or is cancelled.
  Future<T> runReadSession<T>(
    Future<T> Function(ZoomReadSession session) action, {
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return _runPcModeSession<ZoomReadSession, T>(
      ZoomReadSession._(this, isCancelled),
      action,
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Runs [action] inside an exclusive, `try/finally`-protected PC-Mode (`0x52`)
  /// write/delete transaction (`0x52` -> [action] -> `60 09` -> `0x53` -> `0x50`).
  Future<T> runWriteSession<T>(
    Future<T> Function(ZoomWriteSession session) action, {
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return _runPcModeSession<ZoomWriteSession, T>(
      ZoomWriteSession._(this, isCancelled),
      action,
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  Future<T> _runPcModeSession<S extends ZoomReadSession, T>(
    S session,
    Future<T> Function(S session) action, {
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) async {
    if (!transport.isConnected) {
      throw const ZoomFileTransferException(
        'Cannot start Zoom file transfer: MIDI transport is not connected.',
      );
    }

    onSuppressLiveDispatch?.call(true);
    bool pcModeEntered = false;

    try {
      // Enter PC Mode (0x52) and await optional ACK reply briefly.
      final pcOn = buildPcModeEnableMessage(modelId: modelId);
      pcModeEntered = true;
      try {
        await _sendAndAwaitZoomReply(
          pcOn,
          timeout: pcModeAckTimeout,
          isCancelled: isCancelled,
        );
      } on TimeoutException {
        // Some firmware revisions accept 0x52 silently without an ACK frame.
      }

      if (pacingDelay > Duration.zero) {
        await Future<void>.delayed(pacingDelay);
      }

      return await action(session);
    } finally {
      session._closed = true;
      if (pcModeEntered && transport.isConnected) {
        // Send 60 09 once at session teardown (fire-and-forget) before exiting PC Mode (0x53).
        try {
          final finalize = buildCloseFinalizeMessage(modelId: modelId);
          _logControl('TX session-finalize', finalize);
          await transport.send(finalize);
        } catch (_) {}
        if (pacingDelay > Duration.zero) {
          await Future<void>.delayed(pacingDelay);
        }
        if (transport.isConnected) {
          try {
            await transport.send(buildPcModeDisableMessage(modelId: modelId));
          } catch (_) {}
        }
        if (pacingDelay > Duration.zero) {
          await Future<void>.delayed(pacingDelay);
        }
        if (transport.isConnected) {
          try {
            await transport.send(
              buildParameterEditEnableMessage(modelId: modelId),
            );
          } catch (_) {}
          if (pacingDelay > Duration.zero) {
            await Future<void>.delayed(pacingDelay);
          }
        }
      }
      onSuppressLiveDispatch?.call(false);
    }
  }

  /// Convenience helper that deletes a single file inside its own
  /// [runWriteSession] transaction.
  Future<void> deleteFile(
    String filename, {
    bool ignoreNotFound = false,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runWriteSession(
      (session) => session.deleteFile(filename, ignoreNotFound: ignoreNotFound),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Convenience helper that uploads a single file inside its own
  /// [runWriteSession] transaction.
  Future<void> uploadFile(
    String filename,
    Uint8List data, {
    bool deleteExistingFirst = true,
    bool verifyReadBack = true,
    void Function(int bytesSent, int totalBytes)? onProgress,
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runWriteSession(
      (session) => session.uploadFile(
        filename,
        data,
        deleteExistingFirst: deleteExistingFirst,
        verifyReadBack: verifyReadBack,
        onProgress: onProgress,
      ),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Convenience helper that downloads a single file inside its own
  /// [runReadSession] transaction.
  Future<Uint8List> downloadFile(
    String filename, {
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runReadSession(
      (session) => session.downloadFile(filename),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Convenience helper that queries onboard flash storage inside its own
  /// [runReadSession] transaction.
  Future<ZoomFlashStorageInfo?> queryFlashStorage({
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runReadSession(
      (session) => session.queryFlashStorage(),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Convenience helper that checks whether [filename] exists on pedal flash
  /// inside its own [runReadSession] transaction.
  Future<bool> fileExists(
    String filename, {
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runReadSession(
      (session) => session.fileExists(filename),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  /// Convenience helper that lists onboard filenames matching [pattern] inside
  /// its own [runReadSession] transaction.
  Future<List<String>> listFiles({
    String pattern = '*.*',
    void Function(bool suppressed)? onSuppressLiveDispatch,
    bool Function()? isCancelled,
  }) {
    return runReadSession(
      (session) => session.listFiles(pattern: pattern),
      onSuppressLiveDispatch: onSuppressLiveDispatch,
      isCancelled: isCancelled,
    );
  }

  Future<void> _closeFileCheckHandle({
    required String label,
    required bool awaitReply,
  }) async {
    final closeMsg = buildFileCheckCloseMessage(modelId: modelId);
    if (awaitReply) {
      try {
        _logControl('TX file-check-close("$label")', closeMsg);
        final ack = await _sendAndAwaitZoomReply(
          closeMsg,
          timeout: closeAckTimeout,
        );
        _logControl('RX file-check-close("$label")', ack);
      } catch (e) {
        _logMessage('WARN file-check-close("$label") failed: $e');
      }
      if (pacingDelay > Duration.zero && transport.isConnected) {
        await Future<void>.delayed(pacingDelay);
      }
    } else {
      try {
        _logControl('TX file-check-close(fire-and-forget, "$label")', closeMsg);
        await transport.send(closeMsg);
      } catch (_) {}
    }
  }

  Future<void> _drainStaleReplies() async {
    final drain = staleDrainDuration > Duration.zero
        ? staleDrainDuration
        : pacingDelay;
    if (drain <= Duration.zero || !transport.isConnected) return;
    final sub = transport.onMessageReceived.listen((msg) {
      _logControl('DROP stale RX before open', msg);
    });
    try {
      await Future<void>.delayed(drain);
    } finally {
      await sub.cancel();
    }
  }

  Future<({int code, MidiMessage reply})> _sendAndResolveStatusReply(
    MidiMessage request, {
    required String label,
    required Duration timeout,
    bool Function()? isCancelled,
    bool logSuccessControl = true,
    bool logRawHex = false,
  }) async {
    var reply = await _sendAndAwaitZoomReply(
      request,
      timeout: timeout,
      isCancelled: isCancelled,
    );
    if (logRawHex) {
      _logMessage('RX $label raw: ${formatFullSysExHex(reply)}');
    } else if (logSuccessControl) {
      _logControl('RX $label', reply);
    }

    // Matching zoomzt2.py: if the immediate reply is NOT already a 60 03 status
    // reply (e.g., 00 00, 60 00, or MS-60B+ 60 04 <cmd> 00 ... command ACK),
    // poll via 60 05 00 and parse the resulting 60 03 status reply.
    if (parseStatusReply(reply, modelId: modelId) == null) {
      final pollReq = buildPollMessage(modelId: modelId);
      if (logSuccessControl) {
        _logControl('TX $label-poll', pollReq);
      }
      reply = await _sendAndAwaitZoomReply(
        pollReq,
        timeout: timeout,
        isCancelled: isCancelled,
      );
      if (logRawHex) {
        _logMessage('RX $label-poll raw: ${formatFullSysExHex(reply)}');
      } else if (logSuccessControl) {
        _logControl('RX $label-poll', reply);
      }
    }

    final status = parseStatusReply(reply, modelId: modelId);
    if (status == null) {
      final msg =
          'Unexpected SysEx reply (expected 60 03 status) for $label: '
          '${formatSysExSummary(reply)}';
      _logMessage('ERR $msg');
      throw ZoomFileTransferException(msg);
    }
    return (code: status, reply: reply);
  }

  Future<void> _closeOpenFileHandle({
    required String filename,
    required bool awaitReplies,
    Duration? replyTimeout,
  }) async {
    final closeHandle = buildCloseHandleMessage(modelId: modelId);
    final ackTimeout = replyTimeout ?? closeAckTimeout;

    if (awaitReplies) {
      try {
        _logControl('TX close-handle("$filename")', closeHandle);
        var closeAck = await _sendAndAwaitZoomReply(
          closeHandle,
          timeout: ackTimeout,
        );
        _logControl('RX close-handle("$filename")', closeAck);
        if (isImmediateAck(closeAck, modelId: modelId) &&
            transport.isConnected) {
          final pollReq = buildPollMessage(modelId: modelId);
          _logControl('TX close-handle-poll("$filename")', pollReq);
          closeAck = await _sendAndAwaitZoomReply(
            pollReq,
            timeout: ackTimeout,
          );
          _logControl('RX close-handle-poll("$filename")', closeAck);
        }
        final err = parseErrorReply(closeAck, modelId: modelId);
        if (err != null) {
          _logMessage(
            'WARN close-handle("$filename") returned non-zero status ${err.code}: '
            '${formatSysExSummary(closeAck)}',
          );
        }
      } catch (e) {
        _logMessage('WARN close-handle("$filename") failed: $e');
      }
      if (pacingDelay > Duration.zero && transport.isConnected) {
        await Future<void>.delayed(pacingDelay);
      }
    } else {
      try {
        _logControl('TX close-handle(fire-and-forget, "$filename")', closeHandle);
        await transport.send(closeHandle);
      } catch (_) {}
    }
  }

  Future<MidiMessage> _sendAndAwaitZoomReply(
    MidiMessage request, {
    required Duration timeout,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true || !transport.isConnected) {
      throw const ZoomFileTransferException(
        'File transfer cancelled because the device disconnected.',
      );
    }

    try {
      return await transport.sendSysExAndWait(
        request,
        responseMatcher: isZoomReply,
        timeout: timeout,
      );
    } on TimeoutException {
      rethrow;
    } catch (e) {
      if (e is ZoomFileTransferException) rethrow;
      throw ZoomFileTransferException('MIDI send/receive error: $e');
    }
  }
}

