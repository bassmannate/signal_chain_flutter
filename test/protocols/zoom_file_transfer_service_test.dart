import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/diagnostics/app_diagnostics_log.dart';
import 'package:signal_chain_flutter/core/midi/linux_alsa_midi_transport.dart';
import 'package:signal_chain_flutter/core/midi/midi_message.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/protocols/sysex_codec.dart';
import 'package:signal_chain_flutter/protocols/zoom_file_transfer_service.dart';

import '../helpers/mock_zoom_flash_device.dart';

void main() {
  group('ZoomFileTransferService', () {
    const port = MidiPortDescriptor(
      id: 'zoom_port',
      name: 'ZOOM MS-60B+',
      manufacturer: 'Zoom Corporation',
      isInput: true,
      isOutput: true,
    );

    test(
      'executes exact 0x52 -> 0x60 open/read chunks/close -> 0x53 -> 0x50 sequence and round-trips multi-chunk 8-bit data',
      () async {
        // 1,600 bytes spanning 4 chunks (512 + 512 + 512 + 64) with all 0x00..0xFF byte values
        final originalPayload = Uint8List.fromList(
          List<int>.generate(1600, (i) => (i * 37 + 13) & 0xFF),
        );

        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({
          'FLST_SEQ.ZT2': originalPayload,
        });
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final suppressionTransitions = <bool>[];
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 200),
          pcModeAckTimeout: const Duration(milliseconds: 100),
          closeAckTimeout: const Duration(milliseconds: 100),
        );

        final downloaded = await service.downloadFile(
          'FLST_SEQ.ZT2',
          onSuppressLiveDispatch: suppressionTransitions.add,
        );

        // Exact byte-for-byte multi-chunk 7-bit unpacking round-trip
        expect(downloaded, equals(originalPayload));
        // Live incoming dispatch was suppressed during the session and restored after
        expect(suppressionTransitions, equals([true, false]));

        // Verify exact outgoing SysEx opcode sequence:
        // 0x52 -> 0x60 0x20 0x02 <9x 00> <ASCII FLST_SEQ.ZT2> 00
        // -> 0x60 0x05 0x00 (single post-open poll)
        // -> [0x60 0x22 ..., 0x60 0x05 0x00] x5 (4 data chunks + 1 EOF probe, NO double-poll!)
        // -> 0x60 0x21 (close handle) -> 0x60 0x09 (finalize close) -> 0x53 -> 0x50
        final sent = transport.sentMessages;
        expect(sent.first.data, equals(ZoomFileTransferService.buildPcModeEnableMessage().data));

        // Verify exact real-hardware 60 20 02 open packet bytes for "FLST_SEQ.ZT2":
        // F0 52 00 6E 60 20 02 <9x 00> 46 4C 53 54 5F 53 45 51 2E 5A 54 32 00 F7
        final openPacket = sent[1].data;
        expect(
          openPacket,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x20, 0x02,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x46, 0x4C, 0x53, 0x54, 0x5F, 0x53, 0x45, 0x51, 0x2E, 0x5A, 0x54, 0x32, 0x00,
            0xF7,
          ])),
        );
        expect(
          ZoomFileTransferService.decodeOpenFilename(
            openPacket.sublist(16, openPacket.length - 1),
          ),
          equals('FLST_SEQ.ZT2'),
        );

        // Immediately after open: exactly one 60 05 00 poll, then alternating 60 22 / 60 05,
        // per-file close-handle (0x21), and single session-end finalize (0x09)
        final subCmds = sent
            .where((m) => m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(
          subCmds,
          equals([
            0x20, // open
            0x05, // open-status poll
            0x22, 0x05, // chunk 0 (512B)
            0x22, 0x05, // chunk 1 (512B)
            0x22, 0x05, // chunk 2 (512B)
            0x22, 0x05, // chunk 3 (64B)
            0x22, 0x05, // EOF probe (0B)
            0x21, // per-file close handle
            0x09, // session-end finalize
          ]),
        );

        // Verify tail sequence: 0x60 0x21 -> 0x60 0x09 (session teardown) -> 0x53 -> 0x50
        final tail = sent.sublist(sent.length - 4);
        expect(tail[0].data, equals(ZoomFileTransferService.buildCloseHandleMessage().data));
        expect(tail[1].data, equals(ZoomFileTransferService.buildCloseFinalizeMessage().data));
        expect(tail[2].data, equals(ZoomFileTransferService.buildPcModeDisableMessage().data));
        expect(tail[3].data, equals(ZoomFileTransferService.buildParameterEditEnableMessage().data));
      },
    );

    test('chunk codec matches exact 603-byte real-hardware 60 04 22 01 00 framing and rejects corrupted CRC32', () {
      for (final len in [1, 6, 7, 8, 14, 15, 512]) {
        final raw = Uint8List.fromList(
          List<int>.generate(len, (i) => (0x80 + i * 19) & 0xFF),
        );
        final msg = ZoomFileTransferService.encodeChunkResponseMessage(raw);
        expect(msg.data[4], equals(0x60));
        expect(msg.data[5], equals(0x04));
        expect(msg.data[6], equals(0x22));
        expect(msg.data[7], equals(0x01));
        expect(msg.data[8], equals(0x00));
        if (len == 512) {
          expect(msg.data.length, equals(603));
          expect(msg.data[9], equals(0x00)); // lenLsb
          expect(msg.data[10], equals(0x04)); // lenMsb (4 * 128 = 512)
        }
        final decoded = ZoomFileTransferService.decodeChunkResponseMessage(msg);
        expect(decoded.isEof, isFalse);
        expect(decoded.bytes, equals(raw));
      }

      // Corrupt one payload byte -> must fail CRC32 check with hex summary
      final raw = Uint8List.fromList(List<int>.generate(32, (i) => i + 10));
      final validMsg = ZoomFileTransferService.encodeChunkResponseMessage(raw);
      final corruptedBytes = Uint8List.fromList(validMsg.data);
      corruptedBytes[14] ^= 0x01; // flip 1 bit inside packed payload
      expect(
        () => ZoomFileTransferService.decodeChunkResponseMessage(
          MidiMessage(corruptedBytes),
          filename: 'BAD.ZD2',
        ),
        throwsA(
          isA<ZoomFileTransferException>().having(
            (e) => e.message,
            'message',
            allOf(contains('CRC32 mismatch'), contains('F0 52 00 6E 60 04 22 01 00')),
          ),
        ),
      );
    });

    test('parseStatusReply / parseErrorReply treats 60 03 00 00 00 00 00 as OK and 60 03 7F 7F 7F 7F 0F as error', () {
      final okMsg = MidiMessage(Uint8List.fromList([
        0xF0, 0x52, 0x00, 0x6E, 0x60, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF7,
      ]));
      final errMsg = MidiMessage(Uint8List.fromList([
        0xF0, 0x52, 0x00, 0x6E, 0x60, 0x03, 0x7F, 0x7F, 0x7F, 0x7F, 0x0F, 0xF7,
      ]));

      expect(ZoomFileTransferService.buildStatusReplyMessage(code: 0).data, equals(okMsg.data));
      expect(ZoomFileTransferService.buildStatusReplyMessage(code: -1).data, equals(errMsg.data));

      // code == 0 is success -> parseErrorReply MUST return null
      expect(ZoomFileTransferService.parseStatusReply(okMsg), equals(0));
      expect(ZoomFileTransferService.parseErrorReply(okMsg), isNull);

      // code == -1 is error -> parseErrorReply returns error details
      expect(ZoomFileTransferService.parseStatusReply(errMsg), equals(-1));
      final err = ZoomFileTransferService.parseErrorReply(errMsg);
      expect(err, isNotNull);
      expect(err!.code, equals(-1));
      expect(err.description, contains('code -1 / not readable'));
    });

    test(
      'recognizes 60 03 7F 7F 7F 7F 0F (-1) open rejection without issuing chunk reads and closes cleanly',
      () async {
        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({
          'OTHER.ZD2': Uint8List.fromList([1, 2, 3, 4]),
        });
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final debugLines = <String>[];
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 200),
          pcModeAckTimeout: const Duration(milliseconds: 100),
          closeAckTimeout: const Duration(milliseconds: 100),
          debugLogger: debugLines.add,
        );

        await expectLater(
          () => service.downloadFile('BPM_MDL.ZD2'),
          throwsA(
            isA<ZoomFileTransferException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Pedal rejected open/read (code -1 / not readable)'),
                contains('BPM_MDL.ZD2'),
                contains('F0 52 00 6E 60 03 7F 7F 7F 7F 0F F7'),
              ),
            ),
          ),
        );

        // Must NOT have issued any 0x60 0x22 chunk read requests after 60 03 rejection
        final subCmds = transport.sentMessages
            .where((m) => m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(subCmds, equals([0x20, 0x05, 0x21, 0x09]));
        expect(debugLines.any((l) => l.contains('TX open("BPM_MDL.ZD2")')), isTrue);
        expect(debugLines.any((l) => l.contains('RX open-poll("BPM_MDL.ZD2")')), isTrue);
        expect(debugLines.any((l) => l.contains('TX close-handle("BPM_MDL.ZD2")')), isTrue);
      },
    );

    test(
      'downloads consecutive files cleanly in a single PC-Mode session with close-before-next-open lockstep',
      () async {
        final flstPayload = Uint8List.fromList(
          List<int>.generate(700, (i) => (i * 7 + 1) & 0xFF),
        );
        final zd2Payload = Uint8List.fromList(
          List<int>.generate(600, (i) => (i * 13 + 3) & 0xFF),
        );

        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({
          'FLST_SEQ.ZT2': flstPayload,
          'MY_NAM.ZD2': zd2Payload,
        });
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 200),
          pcModeAckTimeout: const Duration(milliseconds: 100),
          closeAckTimeout: const Duration(milliseconds: 100),
        );

        final results = await service.runReadSession((session) async {
          final first = await session.downloadFile('FLST_SEQ.ZT2');
          final second = await session.downloadFile('MY_NAM.ZD2');
          return (first: first, second: second);
        });

        expect(results.first, equals(flstPayload));
        expect(results.second, equals(zd2Payload));
        expect(
          transport.virtualZoomDownloadedFiles,
          equals(['FLST_SEQ.ZT2', 'MY_NAM.ZD2']),
        );

        // Exactly one PC-Mode entry (0x52) and one exit (0x53) + edit enable (0x50)
        final pcOnCount = transport.sentMessages
            .where((m) => m.data.length == 6 && m.data[4] == 0x52)
            .length;
        final pcOffCount = transport.sentMessages
            .where((m) => m.data.length == 6 && m.data[4] == 0x53)
            .length;
        expect(pcOnCount, equals(1));
        expect(pcOffCount, equals(1));

        // Verify exact close-handle (0x21) completes BEFORE the second open (0x20),
        // with NO per-file 0x09 between files — only one session-end 0x09 at teardown!
        final subCmds = transport.sentMessages
            .where((m) => m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(
          subCmds,
          equals([
            // File 1 (700 bytes = 512 + 188 + EOF), closed with 0x21 only
            0x20, 0x05, 0x22, 0x05, 0x22, 0x05, 0x22, 0x05, 0x21,
            // File 2 (600 bytes = 512 + 88 + EOF), closed with 0x21 only
            0x20, 0x05, 0x22, 0x05, 0x22, 0x05, 0x22, 0x05, 0x21,
            // Single session-end finalize (0x09)
            0x09,
          ]),
        );
      },
    );

    test(
      'consecutive multi-file downloads stay in lockstep even when a stray 60 05 00 arrives before openForRead',
      () async {
        final flstPayload = Uint8List.fromList(
          List<int>.generate(200, (i) => (i * 5 + 7) & 0xFF),
        );
        final zd2Payload = Uint8List.fromList(
          List<int>.generate(180, (i) => (i * 9 + 11) & 0xFF),
        );

        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({
          'FLST_SEQ.ZT2': flstPayload,
          'MY_NAM.ZD2': zd2Payload,
        });
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        // Inject a stray echoed `60 05 00` right after File 1's close-handle (60 21)
        // AND another stray `60 05 00` right when File 2's open (60 20) is sent!
        int closeCount = 0;
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[4] == 0x60 &&
              req.data[5] == 0x21 &&
              closeCount == 0,
          (_) {
            closeCount++;
            // Schedule a stray 60 05 00 to arrive during the inter-file gap
            Future<void>.delayed(const Duration(milliseconds: 2), () {
              transport.simulateIncomingMessage(
                ZoomFileTransferService.buildPollMessage(),
              );
            });
            return ZoomFileTransferService.buildPollMessage();
          },
        );

        final debugLines = <String>[];
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 200),
          pcModeAckTimeout: const Duration(milliseconds: 100),
          closeAckTimeout: const Duration(milliseconds: 100),
          staleDrainDuration: const Duration(milliseconds: 10),
          debugLogger: debugLines.add,
        );

        final results = await service.runReadSession((session) async {
          final first = await session.downloadFile('FLST_SEQ.ZT2');
          final second = await session.downloadFile('MY_NAM.ZD2');
          return (first: first, second: second);
        });

        expect(results.first, equals(flstPayload));
        expect(results.second, equals(zd2Payload));
        expect(
          debugLines.any((l) => l.contains('DROP')),
          isTrue,
        );
      },
    );

    test(
      'guarantees file close (0x60 0x21 + 0x60 0x09), 0x53 exit, 0x50 edit re-enable, and live-dispatch restore in finally on chunk timeout',
      () async {
        final transport = MockMidiTransport(initialPorts: [port]);
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        // Respond to 0x52 and 0x60 0x20 (open), but NEVER respond to 0x60 0x05 (timeout!)
        transport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 5 &&
              req.data[1] == 0x52 &&
              (req.data[4] == 0x52 ||
                  (req.data[4] == 0x60 && req.data.length >= 6 && req.data[5] == 0x20)),
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x00]),
        );

        final suppressionTransitions = <bool>[];
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 25),
          pcModeAckTimeout: const Duration(milliseconds: 25),
          closeAckTimeout: const Duration(milliseconds: 15),
        );

        await expectLater(
          () => service.downloadFile(
            'FLST_SEQ.ZT2',
            onSuppressLiveDispatch: suppressionTransitions.add,
          ),
          throwsA(isA<TimeoutException>()),
        );

        // Live dispatch MUST be restored
        expect(suppressionTransitions, equals([true, false]));

        // Must ALWAYS finish with file close (0x60 0x21, 0x60 0x09) + 0x53 + 0x50
        final tail = transport.sentMessages.sublist(transport.sentMessages.length - 4);
        expect(tail[0].data, equals(ZoomFileTransferService.buildCloseHandleMessage().data));
        expect(tail[1].data, equals(ZoomFileTransferService.buildCloseFinalizeMessage().data));
        expect(tail[2].data, equals(ZoomFileTransferService.buildPcModeDisableMessage().data));
        expect(tail[3].data, equals(ZoomFileTransferService.buildParameterEditEnableMessage().data));
      },
    );

    test(
      'LinuxAlsaMidiTransport cleanly reassembles 603-byte 0x60 0x04 chunk response even with interleaved 0xF8 real-time byte',
      () async {
        final rawChunk = Uint8List.fromList(
          List<int>.generate(512, (i) => (i * 11 + 5) & 0xFF),
        );
        final chunkMsg = ZoomFileTransferService.encodeChunkResponseMessage(rawChunk);
        expect(chunkMsg.data.length, equals(603));

        final alsa = LinuxAlsaMidiTransport(isLinux: true);
        final received = <MidiMessage>[];
        final sub = alsa.onMessageReceived.listen(received.add);

        // Inject a MIDI Clock (0xF8) right in the middle of the 603-byte SysEx stream
        final withClock = <int>[
          ...chunkMsg.data.sublist(0, 300),
          0xF8,
          ...chunkMsg.data.sublist(300),
        ];
        final hex = withClock
            .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
            .join(' ');

        // Stream in 100-character slices to exercise fragmentation
        for (int i = 0; i < hex.length; i += 100) {
          final end = (i + 100 < hex.length) ? i + 100 : hex.length;
          alsa.feedHexStream(hex.substring(i, end));
        }
        await Future<void>.delayed(Duration.zero);

        final sysexMsgs = received.where((m) => m.isSysEx).toList();
        expect(sysexMsgs.length, equals(1));
        expect(sysexMsgs.first.data, equals(chunkMsg.data));

        final decoded = ZoomFileTransferService.decodeChunkResponseMessage(sysexMsgs.first);
        expect(decoded.isEof, isFalse);
        expect(decoded.bytes, equals(rawChunk));

        await sub.cancel();
        await alsa.dispose();
      },
    );

    test(
      'queryFlashStorage accepts MS-60B+ direct 60 04 29 00 reply without 60 05 00 poll',
      () async {
        final reply = MidiMessage(Uint8List.fromList([
          0xF0, 0x52, 0x00, 0x6E, 0x60, 0x04, 0x29, 0x00, 0x00, 0x08, 0x00,
          0x72, 0x58, 0x7A, 0x02, 0x00,
          0x0C, 0x22, 0x1F, 0x01, 0x00,
          0x00, 0x00, 0x00, 0x00, 0x00,
          0xF7,
        ]));
        final t = MockMidiTransport(initialPorts: [port]);
        await t.connect(port.id);
        addTearDown(() => t.dispose());
        var pollCount = 0;
        t.registerResponder(
          (req) => req.isSysEx && req.data.length >= 6 && req.data[4] == 0x60 && req.data[5] == 0x29,
          (_) => reply,
        );
        t.registerResponder(
          (req) {
            final isPoll = req.isSysEx &&
                req.data.length >= 6 &&
                req.data[4] == 0x60 &&
                req.data[5] == 0x05;
            if (isPoll) pollCount++;
            return isPoll;
          },
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00]),
        );
        final info = await ZoomFileTransferService(
          transport: t,
          packetTimeout: const Duration(milliseconds: 80),
          pcModeAckTimeout: const Duration(milliseconds: 40),
          closeAckTimeout: const Duration(milliseconds: 40),
        ).queryFlashStorage();
        expect(pollCount, equals(0));
        expect(info, isNotNull);
        expect(info!.totalBytes, equals(6204530));
        expect(info.freeBytes, equals(2609420));
      },
    );

    test(
      'queryFlashStorage (60 29) decodes real hardware 60 04 29 reply, supports 60 00 + 60 05 poll, logs raw hex, and handles timeout/error cleanly',
      () async {
        // Real hardware capture from mungewell/zoom-zt2:
        // F0 52 00 6E 60 04 29 01 00 08 00 34 16 07 07 00 26 7C 12 04 00 00 00 00 00 00 F7
        final hardwareReply = MidiMessage(Uint8List.fromList([
          0xF0, 0x52, 0x00, 0x6E, 0x60, 0x04, 0x29, 0x01, 0x00, 0x08, 0x00,
          0x34, 0x16, 0x07, 0x07, 0x00,
          0x26, 0x7C, 0x12, 0x04, 0x00,
          0x00, 0x00, 0x00, 0x00, 0x00,
          0xF7,
        ]));

        final expectedTotal = 0x34 | (0x16 << 7) | (0x07 << 14) | (0x07 << 21);
        final expectedFree = 0x26 | (0x7C << 7) | (0x12 << 14) | (0x04 << 21);
        expect(expectedTotal, equals(14797620));
        expect(expectedFree, equals(8699430));

        // Verify builder produces exact 12-byte request: F0 52 00 6E 60 29 00 00 00 00 00 F7
        expect(
          ZoomFileTransferService.buildFlashStorageQueryMessage().data,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x29, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF7,
          ])),
        );
        expect(
          ZoomFileTransferService.encodeFlashStorageReplyMessage(
            totalBytes: expectedTotal,
            freeBytes: expectedFree,
          ).data,
          equals(hardwareReply.data),
        );

        // 1. Direct 60 04 29 reply + full raw hex logging
        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({'FLST_SEQ.ZT2': Uint8List.fromList([1, 2, 3])});
        transport.setVirtualZoomFlashStorage(
          totalBytes: expectedTotal,
          freeBytes: expectedFree,
        );
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final debugLines = <String>[];
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 80),
          pcModeAckTimeout: const Duration(milliseconds: 40),
          closeAckTimeout: const Duration(milliseconds: 40),
          debugLogger: debugLines.add,
        );

        final info = await service.queryFlashStorage();
        expect(info, isNotNull);
        expect(info!.totalBytes, equals(14797620));
        expect(info.freeBytes, equals(8699430));
        expect(info.usedBytes, equals(14797620 - 8699430));
        expect(info.usedFraction, closeTo(6098190 / 14797620, 1e-6));
        expect(info.rawReplyBytes, equals(hardwareReply.data));
        // rawReplyBytes is immutable
        expect(() => info.rawReplyBytes[0] = 0x00, throwsUnsupportedError);
        // Raw hex was logged under debugLogger
        expect(
          debugLines.any(
            (l) => l.contains('34 16 07 07 00 26 7C 12 04 00'),
          ),
          isTrue,
        );

        // 2. Two-step 60 00 ACK -> 60 05 00 poll -> 60 04 29 reply
        final polledTransport = MockMidiTransport(initialPorts: [port]);
        await polledTransport.connect(port.id);
        addTearDown(() => polledTransport.dispose());
        polledTransport.registerResponder(
          (req) => req.isSysEx && req.data.length >= 6 && req.data[4] == 0x60 && req.data[5] == 0x29,
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x00]),
        );
        polledTransport.registerResponder(
          (req) => req.isSysEx && req.data.length >= 6 && req.data[4] == 0x60 && req.data[5] == 0x05,
          (_) => hardwareReply,
        );
        final polledInfo = await ZoomFileTransferService(
          transport: polledTransport,
          packetTimeout: const Duration(milliseconds: 80),
          pcModeAckTimeout: const Duration(milliseconds: 20),
        ).queryFlashStorage();
        expect(polledInfo, equals(info));

        // 3. Non-zero 60 03 rejection and timeout both return null cleanly without throwing
        transport.clearVirtualZoomFlashStorage();
        expect(await service.queryFlashStorage(), isNull);

        final silentTransport = MockMidiTransport(initialPorts: [port]);
        await silentTransport.connect(port.id);
        addTearDown(() => silentTransport.dispose());
        final timedOut = await ZoomFileTransferService(
          transport: silentTransport,
          packetTimeout: const Duration(milliseconds: 25),
          pcModeAckTimeout: const Duration(milliseconds: 15),
        ).queryFlashStorage();
        expect(timedOut, isNull);

        // Truncated frame returns null from parseFlashStorageReply
        expect(
          ZoomFileTransferService.parseFlashStorageReply(
            MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x04, 0x29, 0x01]),
          ),
          isNull,
        );
      },
    );

    test(
      'fileExists and listFiles (60 25 / 60 26 / 60 27) strictly NUL-terminate filenames, support 60 05 poll, and always send 60 27 in finally',
      () async {
        // 1. Strict NUL termination at first 0x00 inside filename field (ignoring trailing garbage)
        final dirtyEntry = ZoomFileTransferService.encodeFileCheckEntryReplyMessage(
          'COMP.ZD2',
          trailingBytesAfterNul: const [0x47, 0x41, 0x52, 0x42], // "GARB"
        );
        expect(
          ZoomFileTransferService.parseFileCheckEntryReply(dirtyEntry),
          equals('COMP.ZD2'),
        );

        // Verify exact outgoing 60 25 00 00 <ASCII pattern> 00 F7 bytes
        expect(
          ZoomFileTransferService.buildFileCheckOpenMessage('*.*').data,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x25, 0x00, 0x00,
            0x2A, 0x2E, 0x2A, 0x00,
            0xF7,
          ])),
        );
        expect(
          ZoomFileTransferService.buildFileCheckNextMessage(pattern: '*.ZD2').data,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x26, 0x00, 0x00,
            0x2A, 0x2E, 0x5A, 0x44, 0x32, 0x00,
            0xF7,
          ])),
        );

        // 2. End-to-end virtual listing & fileExists inside one read session
        final transport = MockMidiTransport(initialPorts: [port]);
        transport.setVirtualZoomFiles({
          'FLST_SEQ.ZT2': Uint8List.fromList([1]),
          'COMP.ZD2': Uint8List.fromList([2]),
          'MY_NAM.ZD2': Uint8List.fromList([3]),
        });
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 80),
          pcModeAckTimeout: const Duration(milliseconds: 30),
          closeAckTimeout: const Duration(milliseconds: 30),
        );

        await service.runReadSession((session) async {
          expect(await session.fileExists('MY_NAM.ZD2'), isTrue);
          expect(await session.fileExists('MISSING.ZD2'), isFalse);
          expect(
            await session.listFiles(pattern: '*.*'),
            equals(['COMP.ZD2', 'FLST_SEQ.ZT2', 'MY_NAM.ZD2']),
          );
          expect(
            await session.listFiles(pattern: '*.ZD2'),
            equals(['COMP.ZD2', 'MY_NAM.ZD2']),
          );
        });

        // Verify 60 27 was sent for every 60 25 check/list operation (4 total)
        final close27Count = transport.sentMessages
            .where((m) => m.isSysEx && m.data.length >= 6 && m.data[4] == 0x60 && m.data[5] == 0x27)
            .length;
        expect(close27Count, equals(4));

        // 3. Verify 60 00 ACK + 60 05 00 poll lockstep AND 60 27 close on mid-loop timeout
        final ackPollTransport = MockMidiTransport(initialPorts: [port]);
        await ackPollTransport.connect(port.id);
        addTearDown(() => ackPollTransport.dispose());

        int pollStep = 0;
        ackPollTransport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[4] == 0x60 &&
              (req.data[5] == 0x25 || req.data[5] == 0x26),
          (_) => MidiMessage.sysEx([0x52, 0x00, 0x6E, 0x60, 0x00]),
        );
        ackPollTransport.registerResponder(
          (req) =>
              req.isSysEx &&
              req.data.length >= 6 &&
              req.data[4] == 0x60 &&
              req.data[5] == 0x05,
          (_) {
            pollStep++;
            if (pollStep == 1) {
              return ZoomFileTransferService.encodeFileCheckEntryReplyMessage(
                'FIRST.ZD2',
                subCmd: 0x25,
                trailingBytesAfterNul: const [0x7A, 0x7A],
              );
            }
            // Second poll times out (return echoed poll ignored by isZoomReply)
            return ZoomFileTransferService.buildPollMessage();
          },
        );

        await expectLater(
          () => ZoomFileTransferService(
            transport: ackPollTransport,
            packetTimeout: const Duration(milliseconds: 25),
            pcModeAckTimeout: const Duration(milliseconds: 15),
            closeAckTimeout: const Duration(milliseconds: 15),
          ).listFiles(),
          throwsA(isA<TimeoutException>()),
        );

        // Even on mid-list timeout, 60 27 close + 0x53 + 0x50 MUST be emitted in finally!
        final sentSubCmds = ackPollTransport.sentMessages
            .where((m) => m.isSysEx && m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(sentSubCmds, contains(0x27));
      },
    );

    test(
      'verifies exact byte framing and CRC32 for 60 24 (delete), 60 20 01 (open-write), and 60 23 (write-chunk)',
      () {
        // 1. Delete (60 24): F0 52 00 6E 60 24 <ASCII filename> 00 F7 (NO extra zero bytes)
        final delMsg = ZoomFileTransferService.buildDeleteFileMessage(
          'path/to/BPM_MDL.ZD2',
        );
        expect(
          delMsg.data,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x24,
            0x42, 0x50, 0x4D, 0x5F, 0x4D, 0x44, 0x4C, 0x2E, 0x5A, 0x44, 0x32,
            0x00, 0xF7,
          ])),
        );

        // 2. Open for Write (60 20 01): exactly 9 zero bytes after 0x01
        final openWriteMsg =
            ZoomFileTransferService.buildOpenFileForWriteMessage('BPM_MDL.ZD2');
        expect(
          openWriteMsg.data,
          equals(Uint8List.fromList([
            0xF0, 0x52, 0x00, 0x6E, 0x60, 0x20, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x42, 0x50, 0x4D, 0x5F, 0x4D, 0x44, 0x4C, 0x2E, 0x5A, 0x44, 0x32,
            0x00, 0xF7,
          ])),
        );

        // 3. Write Chunk (60 23): single-chunk and 512B max-chunk round-trip + CRC32
        for (final size in [1, 7, 8, 127, 128, 333, 512]) {
          final raw = Uint8List.fromList(
            List<int>.generate(size, (i) => (i * 29 + 0x81) & 0xFF),
          );
          final chunkMsg = ZoomFileTransferService.buildWriteChunkMessage(raw);
          final packed = SysexCodec.pack8BitTo7Bit(raw);
          final crc5 = SysexCodec.calculateZoom7BitCrc(raw);

          expect(
            chunkMsg.data,
            equals(Uint8List.fromList([
              0xF0, 0x52, 0x00, 0x6E, 0x60, 0x23, 0x40,
              0x00, 0x00, 0x00, 0x00,
              size & 0x7F,
              (size >> 7) & 0x7F,
              0x00, 0x00, 0x00,
              ...packed,
              ...crc5,
              0xF7,
            ])),
          );

          final decoded = ZoomFileTransferService.decodeWriteChunkMessage(
            chunkMsg.data,
          );
          expect(decoded, equals(raw));
        }

        // Enforce 1 <= rawChunk.length <= 512
        expect(
          () => ZoomFileTransferService.buildWriteChunkMessage(Uint8List(0)),
          throwsA(isA<ZoomFileTransferException>()),
        );
        expect(
          () => ZoomFileTransferService.buildWriteChunkMessage(Uint8List(513)),
          throwsA(isA<ZoomFileTransferException>()),
        );

        // Corrupted write-chunk CRC32 or payload must throw
        final valid512 = ZoomFileTransferService.buildWriteChunkMessage(
          Uint8List.fromList(List<int>.generate(512, (i) => i & 0xFF)),
        );
        expect(valid512.data.length, equals(608));
        final corrupted = Uint8List.fromList(valid512.data);
        corrupted[25] ^= 0x01;
        expect(
          () => ZoomFileTransferService.decodeWriteChunkMessage(corrupted),
          throwsA(
            isA<ZoomFileTransferException>().having(
              (e) => e.message,
              'message',
              contains('CRC32 mismatch'),
            ),
          ),
        );
      },
    );

    test(
      'uploads single-chunk and multi-chunk (>512B) files with read-back pass and corrupted read-back failure across direct, 00 00-polled, and 60 00-polled ACK modes',
      () async {
        final singlePayload = Uint8List.fromList(
          List<int>.generate(240, (i) => (i * 17 + 9) & 0xFF),
        );
        // 1,350 bytes = 3 chunks (512 + 512 + 326) exercising full 8-bit range
        final multiPayload = Uint8List.fromList(
          List<int>.generate(1350, (i) => (i * 41 + 0xA5) & 0xFF),
        );

        final modes = <({String label, bool polled, bool ack60})>[
          (label: 'direct 60 03', polled: false, ack60: false),
          (label: 'MS-60B+ 00 00-polled', polled: true, ack60: false),
          (label: '60 00-polled', polled: true, ack60: true),
        ];

        for (final mode in modes) {
          final transport = MockMidiTransport(initialPorts: [port]);
          final device = MockZoomFlashDevice(
            initialFiles: {
              'OLD_VER.ZD2': Uint8List.fromList([1, 2, 3, 4]),
            },
            totalBytes: 100000,
            usePolledAckMode: mode.polled,
            useFileTransfer60Ack: mode.ack60,
            transport: transport,
          );
          await transport.connect(port.id);

          final diagLog = AppDiagnosticsLog(mirrorToDebugPrint: false);
          final suppression = <bool>[];
          final progressSteps = <(int, int)>[];

          final service = ZoomFileTransferService(
            transport: transport,
            packetTimeout: const Duration(milliseconds: 100),
            pcModeAckTimeout: const Duration(milliseconds: 20),
            closeAckTimeout: const Duration(milliseconds: 15),
            diagnosticsLog: diagLog,
          );

          // 1. Upload single-chunk & multi-chunk files in one write session
          await service.runWriteSession(
            (session) async {
              await session.uploadFile('SINGLE.ZD2', singlePayload);
              await session.uploadFile(
                'OLD_VER.ZD2',
                multiPayload,
                deleteExistingFirst: true,
                verifyReadBack: true,
                onProgress: (sent, total) => progressSteps.add((sent, total)),
              );
            },
            onSuppressLiveDispatch: suppression.add,
          );

          expect(
            suppression,
            equals([true, false]),
            reason: 'Suppression mismatch in ${mode.label}',
          );
          expect(
            progressSteps,
            equals([
              (512, 1350),
              (1024, 1350),
              (1350, 1350),
            ]),
            reason: 'Chunk progress mismatch in ${mode.label}',
          );
          expect(device.readFile('SINGLE.ZD2'), equals(singlePayload));
          expect(device.readFile('OLD_VER.ZD2'), equals(multiPayload));
          expect(
            device.freeBytes,
            equals(100000 - singlePayload.length - multiPayload.length),
          );
          expect(device.isPcModeEnabled, isFalse);
          expect(device.isParameterEditEnabled, isTrue);

          // Concise ZoomFileTransfer milestones logged without per-chunk hex spam
          final zftEntries = diagLog.entries
              .where((e) => e.category == 'ZoomFileTransfer')
              .toList();
          expect(
            zftEntries.any((e) => e.message.contains('write-open("OLD_VER.ZD2")')),
            isTrue,
          );
          expect(
            zftEntries.any((e) => e.message.contains('verify-pass("OLD_VER.ZD2")')),
            isTrue,
          );
          expect(
            zftEntries.where((e) => e.message.contains('60 23 40')),
            isEmpty,
          );

          // 2. Corrupted read-back failure in this ACK mode
          device.corruptReadBackFilename = 'BAD_RB.ZD2';
          await expectLater(
            () => service.uploadFile(
              'BAD_RB.ZD2',
              multiPayload,
              verifyReadBack: true,
            ),
            throwsA(
              isA<ZoomFileTransferException>().having(
                (e) => e.message,
                'message',
                allOf(
                  contains('Read-back verification failed'),
                  contains('BAD_RB.ZD2'),
                ),
              ),
            ),
          );

          await transport.dispose();
        }
      },
    );

    test(
      'deleteFile succeeds, throws on non-zero status when ignoreNotFound is false, and ignores missing files when ignoreNotFound is true',
      () async {
        for (final polled in [false, true]) {
          final transport = MockMidiTransport(initialPorts: [port]);
          final device = MockZoomFlashDevice(
            initialFiles: {
              'REMOVE.ZD2': Uint8List.fromList([10, 20, 30, 40]),
              'LOCKED.ZD2': Uint8List.fromList([50, 60]),
            },
            totalBytes: 50000,
            usePolledAckMode: polled,
            transport: transport,
          );
          device.failDeleteFilename = 'LOCKED.ZD2';
          await transport.connect(port.id);

          final service = ZoomFileTransferService(
            transport: transport,
            packetTimeout: const Duration(milliseconds: 100),
            pcModeAckTimeout: const Duration(milliseconds: 20),
            closeAckTimeout: const Duration(milliseconds: 15),
          );

          // 1. Delete existing file -> succeeds and reclaims free space
          await service.deleteFile('REMOVE.ZD2');
          expect(device.hasFile('REMOVE.ZD2'), isFalse);
          expect(device.freeBytes, equals(50000 - 2));

          // 2. Delete missing file with ignoreNotFound: false -> throws
          await expectLater(
            () => service.deleteFile('MISSING.ZD2', ignoreNotFound: false),
            throwsA(
              isA<ZoomFileTransferException>().having(
                (e) => e.message,
                'message',
                allOf(contains('Pedal rejected delete'), contains('MISSING.ZD2')),
              ),
            ),
          );

          // 3. Delete missing file with ignoreNotFound: true -> succeeds cleanly
          await service.deleteFile('MISSING.ZD2', ignoreNotFound: true);

          // 4. Fault-injected failDeleteFilename throws when ignoreNotFound: false
          await expectLater(
            () => service.deleteFile('LOCKED.ZD2', ignoreNotFound: false),
            throwsA(isA<ZoomFileTransferException>()),
          );
          expect(device.hasFile('LOCKED.ZD2'), isTrue);

          await transport.dispose();
        }
      },
    );

    test(
      'MockZoomFlashDevice fault-injection hooks (failWriteChunkIndex, disableFlashStorageQuery, overrideFreeBytes) guarantee handle close and PC-mode cleanup',
      () async {
        final transport = MockMidiTransport(initialPorts: [port]);
        final device = MockZoomFlashDevice(
          initialFiles: {
            'FLST_SEQ.ZT2': Uint8List.fromList([1, 2, 3, 4]),
          },
          totalBytes: 200000,
          usePolledAckMode: true,
          transport: transport,
        );
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        expect(transport.hasZoomFileTransferHandler, isTrue);

        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 100),
          pcModeAckTimeout: const Duration(milliseconds: 20),
          closeAckTimeout: const Duration(milliseconds: 15),
        );

        // 1. overrideFreeBytes & disableFlashStorageQuery hooks
        device.overrideFreeBytes = 1234;
        final overridden = await service.queryFlashStorage();
        expect(overridden, isNotNull);
        expect(overridden!.freeBytes, equals(1234));

        device.disableFlashStorageQuery = true;
        expect(await service.queryFlashStorage(), isNull);

        // 2. Mid-upload failWriteChunkIndex closes handle (60 21 40), exits PC Mode,
        //    and discards uncommitted partial chunks
        device.failWriteChunkIndex['BROKEN.ZD2'] = 1; // fail on 2nd chunk
        final payload900 = Uint8List.fromList(
          List<int>.generate(900, (i) => i & 0xFF),
        );
        final suppression = <bool>[];
        transport.clearSentMessages();

        await expectLater(
          () => service.uploadFile(
            'BROKEN.ZD2',
            payload900,
            onSuppressLiveDispatch: suppression.add,
          ),
          throwsA(
            isA<ZoomFileTransferException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('write chunk 1/2'),
                contains('BROKEN.ZD2'),
              ),
            ),
          ),
        );

        expect(suppression, equals([true, false]));
        expect(device.hasFile('BROKEN.ZD2'), isFalse);
        expect(device.closeHandleCount, greaterThanOrEqualTo(1));
        expect(device.isPcModeEnabled, isFalse);
        expect(device.isParameterEditEnabled, isTrue);

        // Verify 60 21 40 00 00 00 00 close handle was transmitted in finally before 0x53 -> 0x50
        final expectedCloseData =
            ZoomFileTransferService.buildCloseHandleMessage().data;
        final sent = transport.sentMessages;
        expect(
          sent.any(
            (m) =>
                m.data.length == expectedCloseData.length &&
                m.data[4] == 0x60 &&
                m.data[5] == 0x21 &&
                m.data[6] == 0x40,
          ),
          isTrue,
        );
        expect(
          sent[sent.length - 2].data,
          equals(ZoomFileTransferService.buildPcModeDisableMessage().data),
        );
        expect(
          sent.last.data,
          equals(ZoomFileTransferService.buildParameterEditEnableMessage().data),
        );
      },
    );

    test(
      'reproduces exact real MS-60B+ 22-byte 60 04 <cmd> 00 command-ACK frames for download, upload, and delete',
      () async {
        // Exact real MS-60B+ hardware capture frames:
        final ms60bOpenAck = Uint8List.fromList([
          0xF0, 0x52, 0x00, 0x6E, 0x60, 0x04, 0x20, 0x00,
          0x00, 0x04, 0x00, 0x08, 0x04, 0x0B, 0x4A, 0x03,
          0x00, 0x00, 0x00, 0x00, 0x00, 0xF7,
        ]);
        final ms60bReadAck = Uint8List.fromList([
          0xF0, 0x52, 0x00, 0x6E, 0x60, 0x04, 0x22, 0x00,
          0x00, 0x04, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00,
          0x00, 0x00, 0x00, 0x00, 0x00, 0xF7,
        ]);
        expect(ms60bOpenAck.length, equals(22));
        expect(ms60bReadAck.length, equals(22));

        // 1. decodeChunkResponseMessage MUST explicitly reject data[7] != 0x01
        //    (e.g., the real 22-byte 60 04 22 00 command ACK) instead of failing CRC32.
        expect(
          () => ZoomFileTransferService.decodeChunkResponseMessage(
            MidiMessage(ms60bReadAck),
            filename: 'FLST_SEQ.ZT2',
            chunkIndex: 0,
          ),
          throwsA(
            isA<ZoomFileTransferException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Unexpected non-chunk 60 04 frame'),
                contains('expected 60 04 22 01, got 60 04 22 00'),
                contains('FLST_SEQ.ZT2'),
              ),
            ),
          ),
        );

        // 2. End-to-end download, upload (+ verifyReadBack), and delete against
        //    MockZoomFlashDevice in real MS-60B+ 60 04 <cmd> 00 command-ACK mode.
        final flstPayload = Uint8List.fromList(
          List<int>.generate(1100, (i) => (i * 31 + 7) & 0xFF),
        );
        final uploadPayload = Uint8List.fromList(
          List<int>.generate(900, (i) => (i * 53 + 0x91) & 0xFF),
        );

        final transport = MockMidiTransport(initialPorts: [port]);
        final device = MockZoomFlashDevice(
          initialFiles: {'FLST_SEQ.ZT2': flstPayload},
          totalBytes: 100000,
          usePolledAckMode: true,
          useCommandAck6004Mode: true,
          transport: transport,
        );
        await transport.connect(port.id);
        addTearDown(() => transport.dispose());

        final diagLog = AppDiagnosticsLog(mirrorToDebugPrint: false);
        final service = ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 100),
          pcModeAckTimeout: const Duration(milliseconds: 20),
          closeAckTimeout: const Duration(milliseconds: 20),
          diagnosticsLog: diagLog,
        );

        // Download FLST_SEQ.ZT2: 60 20 02 -> 60 04 20 00 -> 60 05 00 -> 60 03 00,
        // then 60 22 -> 60 04 22 00 -> 60 05 00 -> 60 04 22 01 ...
        final downloaded = await service.downloadFile('FLST_SEQ.ZT2');
        expect(downloaded, equals(flstPayload));

        final downloadSubCmds = transport.sentMessages
            .where((m) => m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(
          downloadSubCmds,
          equals([
            0x20, 0x05, // open + poll
            0x22, 0x05, // chunk 0 (512B)
            0x22, 0x05, // chunk 1 (512B)
            0x22, 0x05, // chunk 2 (76B)
            0x22, 0x05, // EOF
            0x21, // close handle
            0x09, // session finalize
          ]),
        );

        // Upload NEW_FX.ZD2 (2 chunks + verifyReadBack):
        // 60 24 (delete missing -> 60 03 -1 ignored),
        // 60 20 01 -> 60 04 20 00 -> 60 05 00 -> 60 03 00,
        // 60 23 (x2) -> 60 04 23 00 -> 60 05 00 -> 60 03 00,
        // 60 21 -> 60 04 21 00, 60 09, then read-back download.
        transport.clearSentMessages();
        await service.uploadFile(
          'NEW_FX.ZD2',
          uploadPayload,
          deleteExistingFirst: true,
          verifyReadBack: true,
        );
        expect(device.readFile('NEW_FX.ZD2'), equals(uploadPayload));

        // Delete existing NEW_FX.ZD2: 60 24 -> 60 04 24 00 ... (NO mandatory 60 05 00 poll!)
        transport.clearSentMessages();
        await service.deleteFile('NEW_FX.ZD2');
        expect(device.hasFile('NEW_FX.ZD2'), isFalse);

        final deleteSubCmds = transport.sentMessages
            .where((m) => m.data.length >= 6 && m.data[4] == 0x60)
            .map((m) => m.data[5])
            .toList();
        expect(deleteSubCmds, equals([0x24, 0x09]));

        // Delete missing file with ignoreNotFound: false -> throws on 60 03 -1
        await expectLater(
          () => service.deleteFile('NEW_FX.ZD2', ignoreNotFound: false),
          throwsA(isA<ZoomFileTransferException>()),
        );
        // Delete missing file with ignoreNotFound: true -> succeeds cleanly
        await service.deleteFile('NEW_FX.ZD2', ignoreNotFound: true);

        // Verify raw hex was logged for RX open-write(...) and RX delete(...) under ZoomFileTransfer
        final zftMessages = diagLog.entries
            .where((e) => e.category == 'ZoomFileTransfer')
            .map((e) => e.message)
            .toList();
        expect(
          zftMessages.any(
            (m) =>
                m.contains('RX open-write("NEW_FX.ZD2") raw:') &&
                m.contains('60 04 20 00 00 04 00 08 04 0B 4A 03'),
          ),
          isTrue,
        );
        expect(
          zftMessages.any(
            (m) =>
                m.contains('RX delete("NEW_FX.ZD2") raw:') &&
                m.contains('60 04 24 00'),
          ),
          isTrue,
        );
      },
    );

    MidiMessage? minus8Responder(
      MockZoomFlashDevice device,
      MidiMessage req, {
      required bool always,
    }) {
      final reply = device.handleMessage(req);
      final d = req.data;
      if (reply != null && d.length >= 6 && d[4] == 0x60 && d[5] == 0x22) {
        var isEof = false;
        try {
          isEof = ZoomFileTransferService.decodeChunkResponseMessage(
            reply,
            modelId: device.modelId,
            filename: 'X.ZD2',
            chunkIndex: 1,
          ).isEof;
        } catch (_) {}
        if (always || isEof) {
          return MidiMessage.sysEx([
            0x52, 0x00, device.modelId, 0x60, 0x03,
            0x78, 0x7F, 0x7F, 0x7F, 0x0F,
          ]);
        }
      }
      return reply;
    }

    Future<(ZoomFileTransferService, MockMidiTransport)> minus8Setup({
      required bool always,
    }) async {
      final payload = Uint8List.fromList(
        List<int>.generate(700, (i) => (i * 31 + 7) & 0xFF),
      );
      final transport = MockMidiTransport(initialPorts: [port]);
      final device = MockZoomFlashDevice(
        initialFiles: {'X.ZD2': payload},
      ); // Not attached: standalone responder below is the only one.
      transport.registerNullableResponder(
        (m) => true,
        (m) => minus8Responder(device, m, always: always),
      );
      await transport.connect(port.id);
      addTearDown(() => transport.dispose());
      return (
        ZoomFileTransferService(
          transport: transport,
          packetTimeout: const Duration(milliseconds: 100),
          pcModeAckTimeout: const Duration(milliseconds: 20),
          closeAckTimeout: const Duration(milliseconds: 20),
          diagnosticsLog: AppDiagnosticsLog(mirrorToDebugPrint: false),
        ),
        transport,
      );
    }

    test('downloadFile treats 60 03 code -8 after data chunks as clean EOF',
        () async {
      final (service, _) = await minus8Setup(always: false);
      final bytes = await service.downloadFile('X.ZD2');
      expect(bytes.length, equals(700));
    });

    test('downloadFile still fails on code -8 at chunk 0 with 0 bytes',
        () async {
      final (service, _) = await minus8Setup(always: true);
      await expectLater(
        () => service.downloadFile('X.ZD2'),
        throwsA(isA<ZoomFileTransferException>()),
      );
    });

    test('uploadFile commits 60 21 -> 60 09 -> read-back open 60 20 02',
        () async {
      final transport = MockMidiTransport(initialPorts: [port]);
      final device = MockZoomFlashDevice(
        totalBytes: 100000,
        transport: transport,
      );
      await transport.connect(port.id);
      addTearDown(() => transport.dispose());
      final service = ZoomFileTransferService(
        transport: transport,
        packetTimeout: const Duration(milliseconds: 100),
        pcModeAckTimeout: const Duration(milliseconds: 20),
        closeAckTimeout: const Duration(milliseconds: 20),
        diagnosticsLog: AppDiagnosticsLog(mirrorToDebugPrint: false),
      );
      final payload = Uint8List.fromList(
        List<int>.generate(900, (i) => (i * 53 + 0x91) & 0xFF),
      );
      await service.uploadFile('NEW_FX.ZD2', payload, verifyReadBack: true);
      expect(device.readFile('NEW_FX.ZD2'), equals(payload));

      final cmds = transport.sentMessages
          .where((m) => m.data.length >= 7 && m.data[4] == 0x60)
          .toList();
      final subs = cmds.map((m) => m.data[5]).toList();
      final closeIdx = subs.indexOf(0x21);
      final readOpenIdx =
          cmds.indexWhere((m) => m.data[5] == 0x20 && m.data[6] == 0x02);
      final commitIdx = subs.indexOf(0x09);
      expect(closeIdx, greaterThanOrEqualTo(0));
      expect(commitIdx, greaterThan(closeIdx));
      expect(readOpenIdx, greaterThan(commitIdx));
    });

    test('uploadFile silences harmless 60 09 commit timeout WARN when transfer and read-back succeed',
        () async {
      final transport = MockMidiTransport(initialPorts: [port]);
      final device = MockZoomFlashDevice(
        totalBytes: 100000,
        ackCloseFinalize: false, // real MS-60B+ hardware does not reply to 60 09
        transport: transport,
      );
      await transport.connect(port.id);
      addTearDown(() => transport.dispose());
      final log = AppDiagnosticsLog(mirrorToDebugPrint: false);
      final service = ZoomFileTransferService(
        transport: transport,
        packetTimeout: const Duration(milliseconds: 100),
        pcModeAckTimeout: const Duration(milliseconds: 20),
        closeAckTimeout: const Duration(milliseconds: 20),
        diagnosticsLog: log,
      );
      final payload = Uint8List.fromList(
        List<int>.generate(600, (i) => (i * 19 + 3) & 0xFF),
      );
      await service.uploadFile('SILENT09.ZD2', payload, verifyReadBack: true);
      expect(device.readFile('SILENT09.ZD2'), equals(payload));

      // Zero WARN entries should be logged for the harmless 60 09 timeout.
      expect(
        log.entries.where(
          (e) =>
              e.level == DiagnosticLogLevel.warn &&
              e.message.contains('commit'),
        ),
        isEmpty,
      );
    });
  });
}
