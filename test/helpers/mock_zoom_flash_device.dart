import 'dart:math' as math;
import 'dart:typed_data';

import 'package:signal_chain_flutter/core/midi/midi_message.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';

/// Stateful in-memory simulator for a Zoom `0x6E` (MS+ / Zoom Four) onboard
/// flash filesystem wired to [MockMidiTransport].
///
/// Supports both:
/// - Polled ACK mode ([usePolledAckMode] `== true`): MS-60B+ style immediate
///   ACK (`F0 52 00 <modelId> 00 00 F7`, or `60 00` when [useFileTransfer60Ack]
///   is `true`) followed by `60 05 00` poll -> `60 03` / `60 04`.
/// - Direct reply mode ([usePolledAckMode] `== false`): immediate `60 03` /
///   `60 04` replies without `60 05 00` polling.
class MockZoomFlashDevice {
  static const int defaultTotalBytes = 14797620;

  final int modelId;
  int totalBytes;
  int chunkSize;

  /// When `true`, file operations reply with an immediate ACK (`00 00` or `60 00`)
  /// and deliver the `60 03` / `60 04` payload on the next `60 05 00` poll.
  /// When `false`, file operations return `60 03` / `60 04` directly.
  bool usePolledAckMode;

  /// When [usePolledAckMode] is `true`, selects `F0 52 00 <modelId> 60 00 F7`
  /// (`true`) instead of `F0 52 00 <modelId> 00 00 F7` (`false`).
  bool useFileTransfer60Ack;

  /// When `true` (with [usePolledAckMode] `== true`), reproduces real Zoom
  /// MS-60B+ 22-byte command-ACK frames (`60 04 <cmd> 00 ...`, `data[7] == 0x00`)
  /// for `60 20` (open), `60 22` (read chunk), `60 23` (write chunk), and
  /// direct `60 04 24 00 ...` / `60 03 ...` replies for `60 24` (delete).
  bool useCommandAck6004Mode;

  /// Whether `60 09` (`subCmdCloseFinalize`) emits an immediate ACK frame.
  /// Real MS-60B+ hardware is typically silent (`false`).
  bool ackCloseFinalize;

  // --- Phase 2A / 2B Fault-Injection Hooks ---

  /// When set to a filename (case-insensitive), read-back (`60 20 02` / `60 22`)
  /// serves a 1-byte-corrupted payload (with valid transport CRC32) to exercise
  /// post-upload `verifyReadBack` failure & rollback paths.
  String? corruptReadBackFilename;

  /// Zero-based chunk index per filename (case-insensitive) at which `60 23`
  /// (`subCmdWriteChunk`) rejects the write with a non-zero `60 03` error.
  final Map<String, int> failWriteChunkIndex = {};

  /// When `true`, `60 29` (`subCmdFlashStorage`) replies with `60 03` error (`-1`).
  bool disableFlashStorageQuery = false;

  /// When non-null, overrides computed [freeBytes] in `60 29` replies.
  int? overrideFreeBytes;

  /// When set to a filename (case-insensitive), `60 24` (`subCmdDelete`) rejects
  /// deletion of that file with `60 03` error (`-1`).
  String? failDeleteFilename;

  // --- Lifecycle & Diagnostic State ---

  bool isPcModeEnabled = false;
  bool isParameterEditEnabled = false;
  int pcModeEnterCount = 0;
  int pcModeExitCount = 0;
  int closeHandleCount = 0;
  int closeFinalizeCount = 0;
  int checkCloseCount = 0;

  final List<String> uploadedFiles = [];
  final List<String> deletedFiles = [];
  final List<String> downloadedFiles = [];

  final Map<String, Uint8List> _files = {};

  MidiMessage? _pendingPollReply;
  Uint8List? _openReadBytes;
  int _openReadOffset = 0;

  String? _openWriteFilename;
  BytesBuilder? _openWriteBuffer;
  int _openWriteChunkIndex = 0;
  bool _openWriteFailed = false;
  ({String filename, Uint8List bytes})? _stagedWrite;

  List<String> _checkMatches = const [];
  int _checkCursor = 0;

  MockZoomFlashDevice({
    Map<String, Uint8List> initialFiles = const {},
    this.modelId = ZoomFileTransferService.defaultModelId,
    this.totalBytes = defaultTotalBytes,
    this.chunkSize = ZoomFileTransferService.defaultChunkSize,
    this.usePolledAckMode = true,
    this.useFileTransfer60Ack = false,
    this.useCommandAck6004Mode = false,
    this.ackCloseFinalize = false,
    MockMidiTransport? transport,
  }) {
    for (final entry in initialFiles.entries) {
      putFile(entry.key, entry.value);
    }
    if (transport != null) {
      attachTo(transport);
    }
  }

  /// Attaches this flash device simulator to [transport].
  void attachTo(MockMidiTransport transport) {
    transport.clearVirtualZoomFiles();
    transport.registerNullableResponder(_matchesZoomCommand, handleMessage);
  }

  /// Unmodifiable snapshot of committed files currently stored on flash.
  Map<String, Uint8List> get files => Map<String, Uint8List>.unmodifiable({
        for (final e in _files.entries) e.key: Uint8List.fromList(e.value),
      });

  /// Sum of byte lengths across all committed files in [_files].
  int get usedBytes =>
      _files.values.fold<int>(0, (sum, bytes) => sum + bytes.length);

  /// Available free bytes (`overrideFreeBytes` when set, else `max(0, totalBytes - usedBytes)`).
  int get freeBytes =>
      overrideFreeBytes ?? math.max(0, totalBytes - usedBytes);

  bool hasFile(String filename) =>
      _files.containsKey(_normalizeName(filename));

  Uint8List? readFile(String filename) {
    final stored = _files[_normalizeName(filename)];
    return stored == null ? null : Uint8List.fromList(stored);
  }

  void putFile(String filename, Uint8List bytes) {
    final key = _normalizeName(filename);
    if (key.isEmpty) return;
    _files[key] = Uint8List.fromList(bytes);
  }

  bool _matchesZoomCommand(MidiMessage req) {
    final data = req.data;
    return req.isSysEx &&
        data.length >= 6 &&
        data[1] == ZoomFileTransferService.manufacturerId &&
        data[2] == 0x00 &&
        data[3] == (modelId & 0x7F);
  }

  /// Processes an incoming host-to-pedal SysEx [message] and returns the
  /// immediate SysEx reply (or `null` when silent).
  MidiMessage? handleMessage(MidiMessage message) {
    if (!_matchesZoomCommand(message)) return null;
    final data = message.data;
    final opcode = data[4];

    if (opcode == ZoomFileTransferService.cmdPcModeEnable) {
      isPcModeEnabled = true;
      isParameterEditEnabled = false;
      pcModeEnterCount++;
      _resetTransientState();
      return _buildZeroAck();
    }

    if (opcode == ZoomFileTransferService.cmdPcModeDisable) {
      isPcModeEnabled = false;
      pcModeExitCount++;
      _resetTransientState();
      return null;
    }

    if (opcode == ZoomFileTransferService.cmdParameterEditEnable) {
      isParameterEditEnabled = true;
      return null;
    }

    if (opcode != ZoomFileTransferService.cmdFileTransfer || data.length < 7) {
      return null;
    }

    final subCmd = data[5];
    switch (subCmd) {
      case ZoomFileTransferService.subCmdPoll:
        final queued = _pendingPollReply;
        _pendingPollReply = null;
        return queued ??
            ZoomFileTransferService.buildStatusReplyMessage(
              code: 0,
              modelId: modelId,
            );

      case ZoomFileTransferService.subCmdFlashStorage:
        if (disableFlashStorageQuery) {
          return _deliverQueryReply(
            ZoomFileTransferService.buildErrorReplyMessage(
              code: -1,
              modelId: modelId,
            ),
          );
        }
        return _deliverQueryReply(
          ZoomFileTransferService.encodeFlashStorageReplyMessage(
            totalBytes: totalBytes,
            freeBytes: freeBytes,
            modelId: modelId,
          ),
        );

      case ZoomFileTransferService.subCmdCheckOpen:
        final pattern = data.length > 8
            ? ZoomFileTransferService.decodeOpenFilename(
                data.sublist(8, data.length - 1),
              ).toUpperCase()
            : '*.*';
        _checkMatches = _matchFilenames(pattern);
        _checkCursor = 0;
        if (_checkMatches.isEmpty) {
          return _deliverQueryReply(
            ZoomFileTransferService.buildErrorReplyMessage(
              code: -1,
              modelId: modelId,
            ),
          );
        }
        return _deliverQueryReply(
          ZoomFileTransferService.encodeFileCheckEntryReplyMessage(
            _checkMatches[_checkCursor++],
            subCmd: ZoomFileTransferService.subCmdCheckOpen,
            modelId: modelId,
          ),
        );

      case ZoomFileTransferService.subCmdCheckNext:
        if (_checkCursor >= _checkMatches.length) {
          return _deliverQueryReply(
            ZoomFileTransferService.encodeFileCheckEntryReplyMessage(
              '',
              subCmd: ZoomFileTransferService.subCmdCheckNext,
              modelId: modelId,
            ),
          );
        }
        return _deliverQueryReply(
          ZoomFileTransferService.encodeFileCheckEntryReplyMessage(
            _checkMatches[_checkCursor++],
            subCmd: ZoomFileTransferService.subCmdCheckNext,
            modelId: modelId,
          ),
        );

      case ZoomFileTransferService.subCmdCheckClose:
        _checkMatches = const [];
        _checkCursor = 0;
        checkCloseCount++;
        return usePolledAckMode
            ? _buildImmediateAck()
            : ZoomFileTransferService.buildStatusReplyMessage(
                code: 0,
                modelId: modelId,
              );

      case ZoomFileTransferService.subCmdOpen:
        return _handleOpen(data);

      case ZoomFileTransferService.subCmdReadChunk:
        final fileBytes = _openReadBytes;
        if (fileBytes == null) {
          return _deliverOrQueue(
            ZoomFileTransferService.buildErrorReplyMessage(
              code: -1,
              modelId: modelId,
            ),
            forSubCmd: ZoomFileTransferService.subCmdReadChunk,
          );
        }
        if (_openReadOffset >= fileBytes.length) {
          return _deliverOrQueue(
            ZoomFileTransferService.encodeChunkResponseMessage(
              Uint8List(0),
              modelId: modelId,
            ),
            forSubCmd: ZoomFileTransferService.subCmdReadChunk,
          );
        }
        final end = (_openReadOffset + chunkSize).clamp(0, fileBytes.length);
        final chunk = Uint8List.sublistView(fileBytes, _openReadOffset, end);
        _openReadOffset = end;
        return _deliverOrQueue(
          ZoomFileTransferService.encodeChunkResponseMessage(
            chunk,
            modelId: modelId,
          ),
          forSubCmd: ZoomFileTransferService.subCmdReadChunk,
        );

      case ZoomFileTransferService.subCmdWriteChunk:
        return _handleWriteChunk(data);

      case ZoomFileTransferService.subCmdDelete:
        return _handleDelete(data);

      case ZoomFileTransferService.subCmdCloseHandle:
        closeHandleCount++;
        if (_openWriteFilename != null &&
            _openWriteBuffer != null &&
            !_openWriteFailed &&
            _openWriteChunkIndex > 0) {
          _stagedWrite = (
            filename: _openWriteFilename!,
            bytes: _openWriteBuffer!.toBytes(),
          );
        }
        _clearOpenHandles();
        if (useCommandAck6004Mode) {
          return _buildCommandAck6004(ZoomFileTransferService.subCmdCloseHandle);
        }
        return _deliverOrQueue(
          ZoomFileTransferService.buildStatusReplyMessage(
            code: 0,
            modelId: modelId,
          ),
        );

      case ZoomFileTransferService.subCmdCloseFinalize:
        closeFinalizeCount++;
        if (_stagedWrite != null) {
          _files[_stagedWrite!.filename] = _stagedWrite!.bytes;
          uploadedFiles.add(_stagedWrite!.filename);
          _stagedWrite = null;
        }
        _pendingPollReply = null;
        _clearOpenHandles();
        return ackCloseFinalize ? _buildImmediateAck() : null;

      default:
        return null;
    }
  }

  MidiMessage _handleOpen(Uint8List data) {
    _clearOpenHandles();
    _stagedWrite = null;

    if (data.length <= 16) {
      return _deliverOrQueue(
        ZoomFileTransferService.buildErrorReplyMessage(
          code: -1,
          modelId: modelId,
        ),
      );
    }

    // Verify 9 zero bytes at data[7..15] for both 60 20 01 and 60 20 02.
    for (int i = 7; i <= 15; i++) {
      if (data[i] != 0x00) {
        return _deliverOrQueue(
          ZoomFileTransferService.buildErrorReplyMessage(
            code: -2,
            modelId: modelId,
          ),
        );
      }
    }

    final mode = data[6];
    final name = ZoomFileTransferService.decodeOpenFilename(
      data.sublist(16, data.length - 1),
    ).toUpperCase();
    if (name.isEmpty) {
      return _deliverOrQueue(
        ZoomFileTransferService.buildErrorReplyMessage(
          code: -1,
          modelId: modelId,
        ),
      );
    }

    if (mode == ZoomFileTransferService.openModeRead) {
      final stored = _files[name];
      if (stored == null) {
        return _deliverOrQueue(
          ZoomFileTransferService.buildErrorReplyMessage(
            code: -1,
            modelId: modelId,
          ),
          forSubCmd: ZoomFileTransferService.subCmdOpen,
        );
      }
      downloadedFiles.add(name);
      final copy = Uint8List.fromList(stored);
      if (corruptReadBackFilename != null &&
          _normalizeName(corruptReadBackFilename!) == name &&
          copy.isNotEmpty) {
        copy[copy.length ~/ 2] ^= 0xFF;
      }
      _openReadBytes = copy;
      _openReadOffset = 0;
      return _deliverOrQueue(
        ZoomFileTransferService.buildStatusReplyMessage(
          code: 0,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdOpen,
      );
    }

    if (mode == ZoomFileTransferService.openModeWrite) {
      _openWriteFilename = name;
      _openWriteBuffer = BytesBuilder(copy: false);
      _openWriteChunkIndex = 0;
      _openWriteFailed = false;
      return _deliverOrQueue(
        ZoomFileTransferService.buildStatusReplyMessage(
          code: 0,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdOpen,
      );
    }

    return _deliverOrQueue(
      ZoomFileTransferService.buildErrorReplyMessage(
        code: -1,
        modelId: modelId,
      ),
      forSubCmd: ZoomFileTransferService.subCmdOpen,
    );
  }

  MidiMessage _handleWriteChunk(Uint8List data) {
    final activeFile = _openWriteFilename;
    final buffer = _openWriteBuffer;
    if (activeFile == null || buffer == null || _openWriteFailed) {
      return _deliverOrQueue(
        ZoomFileTransferService.buildErrorReplyMessage(
          code: -1,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdWriteChunk,
      );
    }

    final injectedFailChunk = _lookupFailChunkIndex(activeFile);
    if (injectedFailChunk != null &&
        injectedFailChunk == _openWriteChunkIndex) {
      _openWriteFailed = true;
      return _deliverOrQueue(
        ZoomFileTransferService.buildErrorReplyMessage(
          code: -1,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdWriteChunk,
      );
    }

    try {
      final decoded = ZoomFileTransferService.decodeWriteChunkMessage(
        data,
        modelId: modelId,
      );
      buffer.add(decoded);
      _openWriteChunkIndex++;
      return _deliverOrQueue(
        ZoomFileTransferService.buildStatusReplyMessage(
          code: 0,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdWriteChunk,
      );
    } on ZoomFileTransferException {
      _openWriteFailed = true;
      return _deliverOrQueue(
        ZoomFileTransferService.buildErrorReplyMessage(
          code: -3,
          modelId: modelId,
        ),
        forSubCmd: ZoomFileTransferService.subCmdWriteChunk,
      );
    }
  }

  MidiMessage _handleDelete(Uint8List data) {
    // Expected: F0 52 00 <modelId> 60 24 <ASCII filename> 00 F7
    if (data.length <= 7 || data[data.length - 2] != 0x00) {
      final err = ZoomFileTransferService.buildErrorReplyMessage(
        code: -1,
        modelId: modelId,
      );
      return useCommandAck6004Mode ? err : _deliverOrQueue(err);
    }
    final name = ZoomFileTransferService.decodeOpenFilename(
      data.sublist(6, data.length - 1),
    ).toUpperCase();
    if (name.isEmpty) {
      final err = ZoomFileTransferService.buildErrorReplyMessage(
        code: -1,
        modelId: modelId,
      );
      return useCommandAck6004Mode ? err : _deliverOrQueue(err);
    }

    if (failDeleteFilename != null &&
        _normalizeName(failDeleteFilename!) == name) {
      final err = ZoomFileTransferService.buildErrorReplyMessage(
        code: -1,
        modelId: modelId,
      );
      return useCommandAck6004Mode ? err : _deliverOrQueue(err);
    }

    if (!_files.containsKey(name)) {
      final err = ZoomFileTransferService.buildErrorReplyMessage(
        code: -1,
        modelId: modelId,
      );
      return useCommandAck6004Mode ? err : _deliverOrQueue(err);
    }

    _files.remove(name);
    deletedFiles.add(name);
    if (useCommandAck6004Mode) {
      // On MS-60B+, 60 24 replies directly with a 60 04 24 00 ... ACK (no 60 05 00 poll).
      return _buildCommandAck6004(ZoomFileTransferService.subCmdDelete);
    }
    return _deliverOrQueue(
      ZoomFileTransferService.buildStatusReplyMessage(
        code: 0,
        modelId: modelId,
      ),
    );
  }

  int? _lookupFailChunkIndex(String normalizedName) {
    for (final entry in failWriteChunkIndex.entries) {
      if (_normalizeName(entry.key) == normalizedName) {
        return entry.value;
      }
    }
    return null;
  }

  List<String> _matchFilenames(String pattern) {
    final sorted = _files.keys.toList()..sort();
    if (pattern == '*' || pattern == '*.*' || pattern.isEmpty) {
      return sorted;
    }
    final regexSrc =
        '^${RegExp.escape(pattern).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$';
    final regex = RegExp(regexSrc, caseSensitive: false);
    return sorted.where(regex.hasMatch).toList();
  }

  /// MS-60B+ replies to 60 29/25/26 directly (no 60 05 00 poll).
  MidiMessage _deliverQueryReply(MidiMessage reply) =>
      useCommandAck6004Mode ? reply : _deliverOrQueue(reply);

  MidiMessage _deliverOrQueue(MidiMessage finalReply, {int? forSubCmd}) {
    if (!usePolledAckMode) {
      return finalReply;
    }
    _pendingPollReply = finalReply;
    if (useCommandAck6004Mode && forSubCmd != null) {
      return _buildCommandAck6004(forSubCmd);
    }
    return _buildImmediateAck();
  }

  /// Builds a 22-byte MS-60B+ style `60 04 <subCmd> 00 ...` command-ACK frame
  /// matching real hardware captures:
  /// - `0x20` (open): `F0 52 00 <id> 60 04 20 00 00 04 00 08 04 0B 4A 03 00 00 00 00 00 F7`
  /// - `0x22` (read): `F0 52 00 <id> 60 04 22 00 00 04 00 00 04 00 00 00 00 00 00 00 00 F7`
  /// - `0x23` (write) / `0x24` (delete) / `0x21` (close): `60 04 <cmd> 00 00 ... F7`
  MidiMessage _buildCommandAck6004(int subCmd) {
    final List<int> body;
    if (subCmd == ZoomFileTransferService.subCmdOpen) {
      body = const [
        0x00, 0x00, 0x04, 0x00, 0x08, 0x04, 0x0B, 0x4A, 0x03,
        0x00, 0x00, 0x00, 0x00, 0x00,
      ];
    } else if (subCmd == ZoomFileTransferService.subCmdReadChunk) {
      body = const [
        0x00, 0x00, 0x04, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00,
      ];
    } else {
      body = const [
        0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00,
      ];
    }
    return MidiMessage.sysEx([
      ZoomFileTransferService.manufacturerId,
      0x00,
      modelId & 0x7F,
      ZoomFileTransferService.cmdFileTransfer,
      ZoomFileTransferService.subCmdDataChunk,
      subCmd & 0x7F,
      ...body,
    ]);
  }

  MidiMessage _buildImmediateAck() {
    if (useFileTransfer60Ack) {
      return MidiMessage.sysEx([
        ZoomFileTransferService.manufacturerId,
        0x00,
        modelId & 0x7F,
        ZoomFileTransferService.cmdFileTransfer,
        ZoomFileTransferService.subCmdAck,
      ]);
    }
    return _buildZeroAck();
  }

  MidiMessage _buildZeroAck() {
    return MidiMessage.sysEx([
      ZoomFileTransferService.manufacturerId,
      0x00,
      modelId & 0x7F,
      0x00,
      0x00,
    ]);
  }

  void _clearOpenHandles() {
    _openReadBytes = null;
    _openReadOffset = 0;
    _openWriteFilename = null;
    _openWriteBuffer = null;
    _openWriteChunkIndex = 0;
    _openWriteFailed = false;
  }

  void _resetTransientState() {
    _clearOpenHandles();
    _stagedWrite = null;
    _pendingPollReply = null;
    _checkMatches = const [];
    _checkCursor = 0;
  }

  static String _normalizeName(String raw) =>
      ZoomFileTransferService.basename(raw).trim().toUpperCase();
}

