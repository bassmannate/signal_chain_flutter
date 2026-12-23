import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/studio_theme.dart';
import 'zem_legend_content.dart';

/// Zero-dependency, 4-tab in-app User Guide & Legends dialog matching [StudioTheme].
class UserGuideDialog extends StatelessWidget {
  final int initialTabIndex;

  const UserGuideDialog({super.key, this.initialTabIndex = 0});

  /// Opens [UserGuideDialog] modally.
  static Future<void> show(BuildContext context, {int initialTabIndex = 0}) {
    return showDialog<void>(
      context: context,
      builder: (_) => UserGuideDialog(initialTabIndex: initialTabIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final isCompact = mediaSize.width < 600;
    final isShort = mediaSize.height < 520;
    final dialogWidth = math.min(720.0, math.max(280.0, mediaSize.width - 24));
    final dialogHeight = math.min(
      600.0,
      math.max(320.0, mediaSize.height - (isShort ? 40 : 96)),
    );

    return AlertDialog(
      key: const Key('user_guide_dialog'),
      backgroundColor: StudioTheme.surfaceElevated,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isCompact ? 12 : 28,
        vertical: isShort ? 10 : 24,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: StudioTheme.surfaceBorder),
      ),
      titlePadding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      title: const Row(
        children: [
          Icon(
            Icons.help_outline,
            size: 20,
            color: StudioTheme.colorPrimaryAction,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'User Guide & Legends',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: DefaultTabController(
          length: 4,
          initialIndex: initialTabIndex,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TabBar(
                isScrollable: isCompact,
                tabAlignment: isCompact ? TabAlignment.start : TabAlignment.fill,
                indicatorColor: StudioTheme.colorPrimaryAction,
                labelColor: StudioTheme.colorPrimaryAction,
                unselectedLabelColor: StudioTheme.colorNeutralMuted,
                labelStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
                tabs: const [
                  Tab(key: Key('guide_tab_setup'), text: 'Getting Started'),
                  Tab(key: Key('guide_tab_storage'), text: 'Storage & Chain'),
                  Tab(key: Key('guide_tab_effects'), text: 'Effects & ZEM'),
                  Tab(
                    key: Key('guide_tab_stage'),
                    text: 'Stage & Shortcuts',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Expanded(
                child: TabBarView(
                  children: [
                    SingleChildScrollView(child: _GettingStartedTab()),
                    SingleChildScrollView(child: _StorageAndChainTab()),
                    SingleChildScrollView(
                      child: CustomEffectsZemLegendContent(),
                    ),
                    SingleChildScrollView(child: _StageAndShortcutsTab()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('user_guide_close_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _GettingStartedTab extends StatelessWidget {
  const _GettingStartedTab();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GuideCard(
          icon: Icons.cable,
          accentColor: StudioTheme.colorActive,
          title: 'USB Cable Check (Data vs. Charge-Only)',
          body:
              'If your pedal does not appear in the MIDI port dropdown, check the cable first. Many USB cables included with phones or power banks only carry power. Use a known USB data cable (and plug directly into the computer or tablet when troubleshooting). Bluetooth LE (BLE) MIDI is not supported.',
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.usb,
          accentColor: StudioTheme.colorPrimaryAction,
          title: 'Android USB-OTG Direct Connection',
          body:
              'Connect your pedal directly to an Android phone or tablet using a USB-OTG adapter or USB-C to USB-C data cable. Approve the USB permission prompt if Android displays one, then tap Refresh MIDI Ports and choose your pedal.',
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.computer,
          accentColor: StudioTheme.colorHardwareAction,
          title: 'Linux & Windows Setup',
          bullets: [
            'Linux: Install alsa-utils so the amidi command is available (e.g., sudo apt install alsa-utils). Make sure your user is in the audio group (sudo usermod -aG audio \$USER, then log out and back in).',
            'Windows: Uses native WinMM MIDI (winmm.dll) automatically with zero extra drivers for class-compliant Zoom pedals.',
          ],
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.sync,
          accentColor: StudioTheme.colorWarning,
          title: 'Why Zoom Pedals Briefly Flash "PC Mode"',
          body:
              'When connecting to a Zoom MS+ or Zoom Four pedal, Signal Chain performs a brief read-only scan of FLST_SEQ.ZT2 (the pedal\'s installed-effects index) to detect stock, cross-model, and custom .ZD2 effects plus free flash storage. The pedal screen briefly shows "PC Mode" during this startup discovery and returns to normal play automatically.',
        ),
      ],
    );
  }
}

class _StorageAndChainTab extends StatelessWidget {
  const _StorageAndChainTab();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GuideCard(
          icon: Icons.layers_outlined,
          accentColor: StudioTheme.colorPrimaryAction,
          title: 'The 3-Storage Mental Model',
          bullets: [
            'Live Edit Buffer (active editor): What you are hearing and tweaking right now. Changes appear immediately on the connected pedal and show an amber UNSAVED badge until saved.',
            'Local Preset Library (Save / Save Copy As...): Saved offline on your computer or phone/tablet. Use Save to update the current preset or Save Copy As... to keep a separate copy.',
            'Hardware Bank Slots (Write to Pedal... / Write to Slot): Persistent memory slots stored inside the pedal itself (MS+: 00–99, Zoom Four: 10–59, Line 6 Bass Pod Pro: 1A–9D). Use Bank Manager for drag-and-drop transfers.',
          ],
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.swap_horiz,
          accentColor: StudioTheme.colorActive,
          title: 'Signal Chain Order & Slot Limits',
          bullets: [
            'Zoom MS Plus (OUT ← IN): Displayed Right-to-Left to match the physical pedal (input on the right, output on the left). Up to 6 effects, or remove all effects for an empty 0-slot DRY / EMPTY patch.',
            'Zoom Four (IN → OUT): Displayed Left-to-Right. Up to 5 effects, or remove all effects for a 0-slot DRY / EMPTY patch.',
            'Line 6 Bass Pod Pro (IN → OUT): Fixed 4-slot Left-to-Right chain (16 amps, 16 cabs, 16 effects, Comp/Gate).',
          ],
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.touch_app_outlined,
          accentColor: StudioTheme.colorHardwareAction,
          title: 'Drag, Drop & Knob Gestures',
          bullets: [
            'Drag-to-Insert: Drop an effect onto a gap between slots to insert it into the chain.',
            'Drag-to-Replace: Drop an effect directly onto an existing slot card (or tap Replace) to swap its DSP model.',
            'Touchscreens: Use long-press drag to reorder slots or drag from the Effect Palette so normal swipes still scroll smoothly.',
            'Bypass Toggle: Tap the LED + ON/BYP footer bar on any slot card to toggle bypass (green = ON, grey = BYP).',
            'Rotary Knobs: Drag vertically, scroll the mouse wheel (hold Shift for coarse steps), or double-tap/double-click to reset to default. Tap the BPM pill (40–250 BPM) for inline entry and a slider (Esc cancels).',
          ],
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.call_split,
          accentColor: StudioTheme.colorModulation,
          title: 'R-Out Stereo Tap Splitting (Zoom MS+)',
          body:
              'Zoom MS Plus pedals let you split the stereo Right Output (R-Out) tap point from the signal chain subheader: End (L+R) sends the full wet chain to both outputs, Input (Dry) sends a clean dry signal to R-Out, or tap After Slot 1..N to split mid-chain.',
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.compare_arrows,
          accentColor: StudioTheme.colorPrimaryAction,
          title: 'A/B Tone Compare & Diff',
          body:
              'Loading a patch stores the baseline in A. Your first edit automatically forks into B so you can instantly toggle A | B on live hardware without losing the original tone. Click Diff to inspect parameter differences, or open the ⋮ menu for Store Current as A, Copy A → B, Copy B → A, and Swap A ↔ B.',
        ),
      ],
    );
  }
}

class _StageAndShortcutsTab extends StatelessWidget {
  const _StageAndShortcutsTab();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GuideCard(
          icon: Icons.queue_music,
          accentColor: StudioTheme.colorActive,
          title: 'Setlists, Stage Mode & Tuner',
          bullets: [
            'Build ordered gig setlists in the Setlists tab using presets from your Local Preset Library, with optional song titles, cue notes, and per-song BPM overrides (40–250 BPM).',
            'Launch Stage Mode (or tap Perform Live) for a full-screen high-contrast dashboard with PREV/NEXT stepping, big touch-friendly effect stompboxes, and a live Hardware Tuner toggle.',
          ],
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.settings_input_component,
          accentColor: StudioTheme.colorHardwareAction,
          title: 'MIDI Foot-Controllers (PC & CC)',
          body:
              'Open Setlists → ⋮ → MIDI Foot-Controller... to let incoming MIDI hardware step through your active setlist in Stage Mode. Enable Program Change (PC) to jump directly to matching song numbers, or assign CC numbers for Next and Previous song triggers (triggered when CC value ≥ 64).',
        ),
        SizedBox(height: 10),
        _GuideCard(
          icon: Icons.keyboard_outlined,
          accentColor: StudioTheme.colorPrimaryAction,
          title: 'Verified Keyboard & Mouse Shortcuts',
          child: Column(
            children: [
              _ShortcutRow(keys: 'Ctrl+Z / Cmd+Z', action: 'Undo (up to 50 steps)'),
              _ShortcutRow(
                keys: 'Ctrl+Y / Ctrl+Shift+Z',
                action: 'Redo (also Cmd+Shift+Z on macOS)',
              ),
              _ShortcutRow(
                keys: '→ / Page Down',
                action: 'Next song (while in Stage Mode)',
              ),
              _ShortcutRow(
                keys: '← / Page Up',
                action: 'Previous song (while in Stage Mode)',
              ),
              _ShortcutRow(keys: 'Esc', action: 'Cancel inline Tempo (BPM) edit'),
              _ShortcutRow(
                keys: 'Shift + Scroll',
                action: 'Coarse adjustment on rotary knobs',
              ),
              _ShortcutRow(
                keys: 'Double-Tap Knob',
                action: 'Reset parameter to default value',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GuideCard extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final String? body;
  final List<String>? bullets;
  final Widget? child;

  const _GuideCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    this.body,
    this.bullets,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudioTheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: accentColor),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (body != null)
            Text(
              body!,
              style: const TextStyle(
                fontSize: 11.5,
                color: Colors.white70,
                height: 1.38,
              ),
            ),
          if (bullets != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < bullets!.length; i++) ...[
                  if (i > 0) const SizedBox(height: 5),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '• ',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: StudioTheme.colorPrimaryAction,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          bullets![i],
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white70,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ?child,
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  final String keys;
  final String action;

  const _ShortcutRow({required this.keys, required this.action});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 145, maxWidth: 175),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: StudioTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: StudioTheme.surfaceBorder),
              ),
              child: Text(
                keys,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: StudioTheme.colorPrimaryAction,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                action,
                style: const TextStyle(fontSize: 11.5, color: Colors.white70),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
