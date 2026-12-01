import 'package:flutter_test/flutter_test.dart';
import 'package:signal_chain_flutter/core/midi/mock_midi_transport.dart';
import 'package:signal_chain_flutter/features/connection/device_connection_controller.dart';
import 'package:signal_chain_flutter/features/editor/onboard_effect_patch_usage.dart';
import 'package:signal_chain_flutter/models/bank_slot_descriptor.dart';
import 'package:signal_chain_flutter/models/device_family.dart';
import 'package:signal_chain_flutter/models/effect_slot.dart';
import 'package:signal_chain_flutter/models/patch.dart';
import 'package:signal_chain_flutter/protocols/zoom_ms_plus_protocol.dart';

Patch _makePatch({
  required String id,
  required String name,
  required List<EffectSlot> slots,
  DeviceFamily family = DeviceFamily.zoomMs60bPlus,
}) {
  return Patch(
    id: id,
    name: name,
    deviceFamily: family,
    slots: slots,
  );
}

void main() {
  group('OnboardEffectPatchUsage', () {
    test('returns empty when no bank is loaded or slots are unloaded/empty', () {
      expect(
        OnboardEffectPatchUsage.findInBank(const [], '0x01000010'),
        isEmpty,
      );

      final bank = [
        const BankSlotDescriptor(
          index: 0,
          name: 'Slot 00',
          isLoaded: false,
          isEmpty: false,
        ),
        BankSlotDescriptor(
          index: 1,
          name: 'Empty Slot',
          isLoaded: true,
          isEmpty: true,
          patch: _makePatch(
            id: 'p1',
            name: 'Ignored Empty',
            slots: const [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
              ),
            ],
          ),
        ),
        const BankSlotDescriptor(
          index: 2,
          name: 'No Patch',
          isLoaded: true,
          isEmpty: false,
          patch: null,
        ),
      ];

      expect(
        OnboardEffectPatchUsage.findInBank(bank, '0x01000010'),
        isEmpty,
      );
    });

    test('returns empty when effect is unused, empty, or zero', () {
      final bank = [
        BankSlotDescriptor(
          index: 0,
          name: 'Clean Bass',
          isLoaded: true,
          isEmpty: false,
          patch: _makePatch(
            id: 'p0',
            name: 'Clean Bass',
            slots: const [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x01000010',
                effectName: 'DYN Comp',
              ),
              EffectSlot(
                slotIndex: 1,
                effectId: '0x00000000',
                effectName: 'Bypass',
              ),
            ],
          ),
        ),
      ];

      expect(OnboardEffectPatchUsage.findInBank(bank, '0x04000999'), isEmpty);
      expect(OnboardEffectPatchUsage.findInBank(bank, ''), isEmpty);
      expect(OnboardEffectPatchUsage.findInBank(bank, '0x00000000'), isEmpty);
    });

    test(
      'matches single and multiple slots across patches in deterministic patchIndex order',
      () {
        final bankUnordered = [
          BankSlotDescriptor(
            index: 14,
            name: 'Ambient Pad',
            isLoaded: true,
            isEmpty: false,
            patch: _makePatch(
              id: 'p14',
              name: 'Ambient Pad',
              slots: const [
                EffectSlot(
                  slotIndex: 0,
                  effectId: '0x04000999',
                  effectName: 'MY NAM',
                ),
                EffectSlot(
                  slotIndex: 1,
                  effectId: '0x01000010',
                  effectName: 'DYN Comp',
                ),
                EffectSlot(
                  slotIndex: 3,
                  effectId: '0x04000999',
                  effectName: 'MY NAM',
                ),
              ],
            ),
          ),
          BankSlotDescriptor(
            index: 2,
            name: 'Funk Slap',
            isLoaded: true,
            isEmpty: false,
            patch: _makePatch(
              id: 'p2',
              name: 'Funk Slap',
              slots: const [
                EffectSlot(
                  slotIndex: 0,
                  effectId: '0x01000010',
                  effectName: 'DYN Comp',
                ),
                EffectSlot(
                  slotIndex: 1,
                  effectId: '0x04000999',
                  effectName: 'MY NAM',
                ),
              ],
            ),
          ),
          BankSlotDescriptor(
            index: 7,
            name: 'Dry Direct',
            isLoaded: true,
            isEmpty: false,
            patch: _makePatch(
              id: 'p7',
              name: 'Dry Direct',
              slots: const [
                EffectSlot(
                  slotIndex: 0,
                  effectId: '0x01000010',
                  effectName: 'DYN Comp',
                ),
              ],
            ),
          ),
        ];

        final refs = OnboardEffectPatchUsage.findInBank(
          bankUnordered,
          '0x04000999',
        );

        expect(refs, hasLength(2));

        expect(refs[0].patchIndex, 2);
        expect(refs[0].patchNumber, '02');
        expect(refs[0].patchName, 'Funk Slap');
        expect(refs[0].slotNumbers, equals([2]));
        expect(refs[0].formattedSlots, 'Slot 2');
        expect(refs[0].displaySummary, '#02 Funk Slap (Slot 2)');

        expect(refs[1].patchIndex, 14);
        expect(refs[1].patchNumber, '14');
        expect(refs[1].patchName, 'Ambient Pad');
        expect(refs[1].slotNumbers, equals([1, 4]));
        expect(refs[1].formattedSlots, 'Slots 1, 4');
        expect(refs[1].displaySummary, '#14 Ambient Pad (Slots 1, 4)');
      },
    );

    test(
      'matches 29-bit PTCF EDTB effect IDs consistently against 32-bit FLST/ZD2 IDs',
      () {
        // Formatting variations
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x0B000030', '0x0b000030'),
          isTrue,
        );
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('01000010', '0x01000010'),
          isTrue,
        );

        // 32-bit FLST/ZD2 ID with upper bits set vs 29-bit EDTB decoded slot ID
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x81000010', '0x01000010'),
          isTrue,
        );
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x21000010', '0x01000010'),
          isTrue,
        );
        // Symmetric: 29-bit target vs 32-bit slot
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x01000010', '0x21000010'),
          isTrue,
        );

        // Distinct non-zero upper 3 bits do NOT collide
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x21000010', '0x41000010'),
          isFalse,
        );
        // Empty/zero ID never matches
        expect(
          OnboardEffectPatchUsage.effectIdsMatch('0x80000000', '0x00000000'),
          isFalse,
        );

        // End-to-end PTCF round-trip: encode a 32-bit ID (bits 29..31 set),
        // decode via ZoomMsPlusProtocol (which extracts 29-bit EDTB dspId),
        // and verify scanner matches the original 32-bit effect ID.
        const proto = ZoomMsPlusProtocol();
        final originalPatch = _makePatch(
          id: 'ptcf_test',
          name: 'HighBitFX',
          slots: const [
            EffectSlot(
              slotIndex: 0,
              effectId: '0x24000999',
              effectName: 'HighBit',
            ),
          ],
        );
        final decodedPatch = proto.decodePtcf(proto.encodePtcf(originalPatch));
        expect(decodedPatch.slots.first.effectId, '0x04000999');

        final refs = OnboardEffectPatchUsage.findInBank(
          [
            BankSlotDescriptor(
              index: 5,
              name: decodedPatch.name,
              isLoaded: true,
              isEmpty: false,
              patch: decodedPatch,
            ),
          ],
          '0x24000999',
        );
        expect(refs, hasLength(1));
        expect(refs.single.patchIndex, 5);
        expect(refs.single.patchName, 'HighBitFX');
        expect(refs.single.slotNumbers, equals([1]));
      },
    );

    test('uses Zoom Four 10-59 patch numbering and physical slot numbers', () {
      final bank = [
        BankSlotDescriptor(
          index: 0,
          name: 'B1X Groove',
          deviceFamily: DeviceFamily.zoomB1xFour,
          isLoaded: true,
          isEmpty: false,
          patch: _makePatch(
            id: 'z4_0',
            name: 'B1X Groove',
            family: DeviceFamily.zoomB1xFour,
            slots: const [
              // Sparse slot at physical index 2 (1-based Slot 3)
              EffectSlot(
                slotIndex: 2,
                effectId: '0x01000040',
                effectName: 'ZNR',
              ),
            ],
          ),
        ),
      ];

      final refs = OnboardEffectPatchUsage.findInBank(bank, '0x01000040');
      expect(refs, hasLength(1));
      expect(refs.single.patchIndex, 0);
      expect(refs.single.patchNumber, '10');
      expect(refs.single.slotNumbers, equals([3]));
      expect(refs.single.displaySummary, '#10 B1X Groove (Slot 3)');
    });

    test(
      'DeviceConnectionController.findLoadedPatchesUsingEffect is strictly read-only in memory',
      () async {
        final transport = MockMidiTransport();
        final controller = DeviceConnectionController(
          transport: transport,
          defaultFamily: DeviceFamily.zoomMs60bPlus,
          enableHotPlugPolling: false,
          isTest: true,
        );
        addTearDown(() async {
          controller.dispose();
          await transport.dispose();
        });

        // Empty bank initially
        expect(controller.findLoadedPatchesUsingEffect('0x04000999'), isEmpty);

        controller.updateBankSlot(
          3,
          patchName: 'Sub Synth',
          patch: _makePatch(
            id: 'slot_3',
            name: 'Sub Synth',
            slots: const [
              EffectSlot(
                slotIndex: 0,
                effectId: '0x04000999',
                effectName: 'MY NAM',
              ),
              EffectSlot(
                slotIndex: 2,
                effectId: '0x04000999',
                effectName: 'MY NAM',
              ),
            ],
          ),
        );

        final sentBefore = transport.sentMessages.length;
        final refs = controller.findLoadedPatchesUsingEffect('0x04000999');
        expect(transport.sentMessages.length, sentBefore);
        expect(refs, hasLength(1));
        expect(refs.single.patchIndex, 3);
        expect(refs.single.patchNumber, '03');
        expect(refs.single.patchName, 'Sub Synth');
        expect(refs.single.slotNumbers, equals([1, 3]));
      },
    );
  });
}

