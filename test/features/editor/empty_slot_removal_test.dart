import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/export/adapters/zoom_four_zb1f_export_adapter.dart';
import 'package:signal_chain_flutter/core/import/adapters/zoom_four_zb1f_import_adapter.dart';
import 'package:signal_chain_flutter/core/midi/midi_port_descriptor.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/data/zoom_four_catalog.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/patch_editor_controller.dart';
import 'package:signal_chain_flutter/features/editor/signal_chain_strip_widget.dart';
import 'package:signal_chain_flutter/features/editor/slot_inspector_widget.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/parameter_descriptor.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/zoom_ms_plus_protocol.dart';

Patch _buildSingleSlotMsPlusPatch({int rightOutputTapCode = 0}) {
  return Patch(
    id: 'ms60b_single',
    name: 'Single Slot',
    deviceFamily: DeviceFamily.zoomMs60bPlus,
    rightOutputTapCode: rightOutputTapCode,
    slots: const [
      EffectSlot(
        slotIndex: 0,
        effectId: '0x01000010',
        effectName: 'DYN Comp',
        isEnabled: true,
        parameters: [
          ParameterValue(
            descriptor: ParameterDescriptor(
              id: 'p0',
              name: 'Sense',
              min: 0,
              max: 10,
              defaultValue: 5,
            ),
            currentValue: 5,
          ),
        ],
      ),
    ],
  );
}

Patch _buildSingleSlotB1xFourPatch() {
  final optComp = ZoomFourCatalog.getByName('OptComp')!;
  return Patch(
    id: 'b1x_single',
    name: 'B1X Single',
    deviceFamily: DeviceFamily.zoomB1xFour,
    slots: [
      EffectSlot(
        slotIndex: 0,
        effectId: optComp.effectId,
        effectName: optComp.name,
        isEnabled: true,
        parameters: optComp.parameters
            .map(
              (d) => ParameterValue(
                descriptor: d,
                currentValue: d.defaultValue.toDouble(),
              ),
            )
            .toList(),
      ),
    ],
  );
}

void main() {
  group('Zoom MS+ removing final effect slot (1 -> 0 slots)', () {
    test('removes final slot, clamps R-Out to 0, transmits clear/bypass/tap MIDI, and supports undo/redo & A/B compare', () async {
      final transport = MockMidiTransport(
        initialPorts: const [
          MidiPortDescriptor(
            id: 'mock_ms60b',
            name: 'Zoom MS-60B+',
            isInput: true,
            isOutput: true,
          ),
        ],
      );
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.zoomMs60bPlus,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: _buildSingleSlotMsPlusPatch(
          rightOutputTapCode: RightOutputTap.input,
        ),
      );
      addTearDown(() async {
        editor.dispose();
        connection.dispose();
        await transport.dispose();
      });

      final ports = await transport.getAvailablePorts();
      await transport.connect(ports.first.id);
      transport.clearSentMessages();

      expect(editor.canRemoveEffectSlot, isTrue);
      expect(editor.patch!.slots.length, equals(1));
      expect(editor.patch!.rightOutputTapCode, equals(RightOutputTap.input));

      // Remove the only remaining slot
      final removed = editor.removeEffectSlot(0);
      expect(removed, isTrue);
      expect(editor.patch!.slots, isEmpty);
      expect(editor.selectedSlotIndex, equals(0));
      expect(editor.selectedSlot, isNull);
      expect(editor.canRemoveEffectSlot, isFalse);
      expect(editor.canAddEffectSlot, isTrue);
      expect(editor.isDirty, isTrue);

      // R-Out clamps cleanly to 0 (End (L+R) / dry)
      expect(editor.patch!.rightOutputTapCode, equals(RightOutputTap.endOfChain));
      expect(
        editor.patch!.effectiveRightOutputTapCode,
        equals(RightOutputTap.endOfChain),
      );

      // Verify live MIDI messages sent to MS+: clear slot 0, bypass slot 0, focus slot 0, R-Out tap = 0
      const proto = ZoomMsPlusProtocol(defaultFamily: DeviceFamily.zoomMs60bPlus);
      expect(
        transport.sentMessages.map((m) => m.data).toList(),
        containsAllInOrder([
          proto.buildEffectTypeMessage(0, 0).data,
          proto.buildSlotBypassMessage(slotIndex: 0, isEnabled: false).data,
          proto.buildSlotFocusMessage(0)!.data,
          proto.buildRightOutputTapMessage(RightOutputTap.endOfChain)!.data,
        ]),
      );

      // Undo restores the 1-slot patch and its previous R-Out tap
      expect(editor.canUndo, isTrue);
      expect(editor.undo(), isTrue);
      expect(editor.patch!.slots.length, equals(1));
      expect(editor.selectedSlotIndex, equals(0));
      expect(editor.selectedSlot?.effectName, equals('DYN Comp'));
      expect(editor.patch!.rightOutputTapCode, equals(RightOutputTap.input));

      // Redo empties the chain again cleanly
      expect(editor.canRedo, isTrue);
      expect(editor.redo(), isTrue);
      expect(editor.patch!.slots, isEmpty);
      expect(editor.selectedSlotIndex, equals(0));
      expect(editor.selectedSlot, isNull);
      expect(editor.patch!.rightOutputTapCode, equals(RightOutputTap.endOfChain));

      // A/B compare toggles cleanly between 1-slot A baseline and 0-slot B edit
      editor.toggleCompareSlot();
      expect(editor.patch!.slots.length, equals(1));
      expect(editor.selectedSlotIndex, equals(0));
      editor.toggleCompareSlot();
      expect(editor.patch!.slots, isEmpty);
      expect(editor.selectedSlotIndex, equals(0));
    });

    test('ZoomMsPlusProtocol.encodePtcf clamps PRM2[13] R-Out to 0 when patch.slots is empty', () {
      const proto = ZoomMsPlusProtocol(defaultFamily: DeviceFamily.zoomMs60bPlus);
      const emptyPatchWithStaleTap = Patch(
        id: 'empty_ms',
        name: 'Dry Empty',
        deviceFamily: DeviceFamily.zoomMs60bPlus,
        slots: [],
        rightOutputTapCode: RightOutputTap.input,
      );

      final ptcf = proto.encodePtcf(emptyPatchWithStaleTap);
      final prm2Idx = _findChunkOffset(ptcf, 'PRM2');
      expect(prm2Idx, greaterThan(0));
      final prm2DataStart = prm2Idx + 8;
      final encodedTap = (ptcf[prm2DataStart + 13] >> 1) & 0x07;
      expect(encodedTap, equals(RightOutputTap.endOfChain));

      // Full current-patch and slot-save SysEx encoding succeeds cleanly
      final currentDump = proto.encodePatch(emptyPatchWithStaleTap);
      expect(proto.isCurrentPatchDump(currentDump), isTrue);
      final slotSave = proto.encodePatch(emptyPatchWithStaleTap, programNumber: 5);
      expect(proto.isSlotPatchDump(slotSave), isTrue);
    });

    testWidgets('SignalChainStripWidget and SlotInspectorWidget show clear empty state after deleting final slot', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final transport = MockMidiTransport();
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.zoomMs60bPlus,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: _buildSingleSlotMsPlusPatch(),
      );
      addTearDown(() async {
        editor.dispose();
        connection.dispose();
        await transport.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SignalChainStripWidget(controller: editor),
                const SizedBox(height: 8),
                Expanded(child: SlotInspectorWidget(controller: editor)),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Delete button is visible even with only 1 slot remaining
      final deleteButton = find.byKey(const Key('delete_slot_0'));
      expect(deleteButton, findsOneWidget);

      await tester.tap(deleteButton);
      await tester.pumpAndSettle();

      // SignalChainStripWidget shows 0 slots, DRY / EMPTY badge, and prominent + Add Effect card
      expect(editor.patch!.slots, isEmpty);
      expect(find.text('SIGNAL CHAIN (0 SLOTS)'), findsOneWidget);
      expect(find.byKey(const Key('signal_chain_empty_badge')), findsOneWidget);
      expect(find.byKey(const Key('add_effect_slot_button')), findsOneWidget);
      expect(find.text('+ Add Effect'), findsOneWidget);

      // SlotInspectorWidget displays friendly empty/dry state instead of crashing or asking to select a slot
      expect(
        find.byKey(const Key('slot_inspector_empty_patch_state')),
        findsOneWidget,
      );
      expect(find.text('Empty Patch (Dry Signal)'), findsOneWidget);
      expect(
        find.textContaining('Effects Palette'),
        findsOneWidget,
      );
    });
  });

  group('Zoom Four (B1X FOUR) 0-slot removal and serialization', () {
    test('allows removing final slot and serializes/imports 0-slot PTCF & .zb1f safely', () async {
      final transport = MockMidiTransport(
        initialPorts: const [
          MidiPortDescriptor(
            id: 'mock_b1x',
            name: 'Zoom B1X FOUR',
            isInput: true,
            isOutput: true,
          ),
        ],
      );
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.zoomB1xFour,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: _buildSingleSlotB1xFourPatch(),
      );
      addTearDown(() async {
        editor.dispose();
        connection.dispose();
        await transport.dispose();
      });

      final ports = await transport.getAvailablePorts();
      await transport.connect(ports.first.id);
      transport.clearSentMessages();

      expect(editor.canRemoveEffectSlot, isTrue);
      expect(editor.removeEffectSlot(0), isTrue);
      expect(editor.patch!.slots, isEmpty);
      expect(editor.selectedSlotIndex, equals(0));
      expect(editor.selectedSlot, isNull);

      // Live MIDI uses Zoom Four 64 03 00 clear + bypass
      const fourProto = ZoomFourProtocol(defaultFamily: DeviceFamily.zoomB1xFour);
      expect(
        transport.sentMessages.map((m) => m.data).toList(),
        containsAllInOrder([
          fourProto.buildEffectTypeMessage(0, 0).data,
          fourProto.buildSlotBypassMessage(slotIndex: 0, isEnabled: false).data,
        ]),
      );

      // PTCF & .zb1f export/import round-trip safely without throwing
      final emptyPatch = editor.patch!;
      final ptcf = fourProto.encodePtcf(emptyPatch);
      final decoded = fourProto.decodePtcf(ptcf);
      expect(decoded.name, equals('B1X Single'));
      expect(decoded.deviceFamily, equals(DeviceFamily.zoomB1xFour));

      const exportAdapter = ZoomFourZb1fExportAdapter();
      final exported = exportAdapter.exportPatch(emptyPatch);
      expect(exported.exportedPatchCount, equals(1));
      expect(exported.warnings, isEmpty);

      const importAdapter = ZoomFourZb1fImportAdapter();
      final imported = importAdapter.importBytes(
        exported.bytes,
        sourceName: exported.suggestedName,
      );
      expect(imported.entries.length, equals(1));
      expect(imported.entries.first.patch.name, equals('B1X Single'));
    });
  });

  group('Line 6 Bass POD Pro fixed 4-slot guard', () {
    testWidgets('keeps slot removal disabled in controller and UI', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final transport = MockMidiTransport();
      final connection = DeviceConnectionController(
        transport: transport,
        defaultFamily: DeviceFamily.line6BassPodPro,
      );
      final blankLine6 = PatchEditorController.createBlankPatch(
        DeviceFamily.line6BassPodPro,
      );
      final editor = PatchEditorController(
        transport: transport,
        connectionController: connection,
        initialPatch: blankLine6,
      );
      addTearDown(() async {
        editor.dispose();
        connection.dispose();
        await transport.dispose();
      });

      expect(editor.patch!.slots.length, equals(4));
      expect(editor.canRemoveEffectSlot, isFalse);
      expect(editor.removeEffectSlot(0), isFalse);
      expect(editor.patch!.slots.length, equals(4));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SignalChainStripWidget(controller: editor),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (int i = 0; i < 4; i++) {
        expect(find.byKey(Key('delete_slot_$i')), findsNothing);
      }
    });
  });
}

int _findChunkOffset(Uint8List bytes, String chunkId) {
  final target = chunkId.codeUnits;
  for (int i = 0; i <= bytes.length - 4; i++) {
    if (bytes[i] == target[0] &&
        bytes[i + 1] == target[1] &&
        bytes[i + 2] == target[2] &&
        bytes[i + 3] == target[3]) {
      return i;
    }
  }
  return -1;
}
