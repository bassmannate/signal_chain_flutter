import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/zd2/zem_effect_database.dart';
import '../editor/zem_compatibility_ui.dart';
import '../theme/studio_theme.dart';

/// Shared plain-English legend explaining Zoom `.ZD2` / `.ZIC` / `FLST_SEQ.ZT2`
/// terms, ZEM compatibility badges, `O`/`A` Effect IDs, priority weights, and
/// the factory-reset backup warning.
///
/// Reused by both `UserGuideDialog` and the tappable `? Legend` dialog opened
/// from `CustomEffectsDialog`, `HglArchiveBrowserDialog`, and the install
/// confirmation dialog so wording stays in one place.
class CustomEffectsZemLegendContent extends StatelessWidget {
  const CustomEffectsZemLegendContent({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Prominent amber factory-reset warning callout
        Container(
          key: const Key('zem_legend_factory_reset_warning'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: StudioTheme.colorWarning.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: StudioTheme.colorWarning.withValues(alpha: 0.85),
              width: 1.2,
            ),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: StudioTheme.colorWarning,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Factory Reset Does NOT Restore Deleted Stock Effects',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: StudioTheme.colorWarning,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'A factory reset on Zoom MS+ pedals does NOT restore deleted stock .ZD2 effect files. Signal Chain automatically saves local backups before every pedal write or removal — open Manage Effects → Backups to restore deleted effects or FLST_SEQ.ZT2 snapshots.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Key File & Pedal Terms
        _LegendSectionCard(
          icon: Icons.insert_drive_file_outlined,
          accentColor: StudioTheme.colorCustom,
          title: 'Key File & Pedal Terms',
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LegendTermRow(
                term: '.ZD2',
                description:
                    'Effect DSP module — the compiled sound algorithm, parameter schema, and compatibility header installed on the pedal.',
              ),
              SizedBox(height: 8),
              _LegendTermRow(
                term: '.ZIC',
                description:
                    'Pedal LCD icon graphic paired with a .ZD2 file. Optional: without a .ZIC icon, the effect still works on the pedal using an unlabeled tile.',
              ),
              SizedBox(height: 8),
              _LegendTermRow(
                term: 'FLST_SEQ.ZT2',
                description:
                    'The pedal\'s installed-effects index listing every active .ZD2 file, its Effect ID, and which hardware category menu it appears under.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ZEM Compatibility Badges
        _LegendSectionCard(
          icon: Icons.verified_outlined,
          accentColor: StudioTheme.colorPrimaryAction,
          title: 'ZEM Compatibility Badges',
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Badges come from the bundled offline Zoom Effect Manager (ZEM) database and show how each .ZD2 behaves on the selected pedal:',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.white70,
                  height: 1.35,
                ),
              ),
              SizedBox(height: 10),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.stock,
                description:
                    'Included as a stock factory effect on this pedal model.',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.compatible,
                description:
                    'Tested compatible directly with no header patch required.',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.likelyCompatible,
                description:
                    'Likely compatible (verified on sibling models in the same series; untested on this exact model).',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.remap0xC,
                description:
                    'Compatible after Signal Chain automatically updates the compatibility header in memory before upload (local file untouched).',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.likelyRemap0xC,
                description:
                    'Likely compatible after automatic in-memory header patching (local file untouched).',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.incompatible,
                description:
                    'Known incompatible (for example, wrong DSP sample rate such as 88 kHz). Blocked by default unless you explicitly override.',
              ),
              SizedBox(height: 8),
              _BadgeLegendRow(
                flag: ZemCompatibilityFlag.unknown,
                isCataloged: false,
                description:
                    'Not listed in the ZEM database (such as homebrew or newer custom .ZD2 modules).',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Effect IDs (O vs A) & Priority (0-255)
        _LegendSectionCard(
          icon: Icons.tune,
          accentColor: StudioTheme.colorHardwareAction,
          title: 'Effect IDs (O vs A) & Priority (0–255)',
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LegendTermRow(
                term: 'O (Original)',
                description:
                    'The effect\'s default 32-bit Effect ID shipped inside the .ZD2 file. Preferred when there is no ID conflict on the pedal.',
              ),
              SizedBox(height: 8),
              _LegendTermRow(
                term: 'A (Alternative)',
                description:
                    'A safe alternate Effect ID assigned by ZEM to avoid collisions when two effects share an ID. Signal Chain auto-switches O → A when needed.',
              ),
              SizedBox(height: 8),
              _LegendTermRow(
                term: 'Priority (0–255)',
                description:
                    'Weighting when multiple builds of the same effect exist. Lower numbers are preferred (best build for the pedal); 255 means unavailable or blocked.',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Opens the shared Custom Effects & ZEM Legend in a touchscreen-friendly modal dialog.
Future<void> showZemLegendDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final mediaSize = MediaQuery.sizeOf(dialogContext);
      final isCompact = mediaSize.width < 600;
      final isShort = mediaSize.height < 520;
      final dialogWidth = math.min(
        580.0,
        math.max(280.0, mediaSize.width - 24),
      );
      final dialogHeight = math.min(
        560.0,
        math.max(280.0, mediaSize.height - (isShort ? 40 : 96)),
      );

      return AlertDialog(
        key: const Key('zem_legend_dialog'),
        backgroundColor: StudioTheme.surfaceElevated,
        insetPadding: EdgeInsets.symmetric(
          horizontal: isCompact ? 12 : 28,
          vertical: isShort ? 10 : 24,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: StudioTheme.surfaceBorder),
        ),
        titlePadding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
                'Custom Effects & ZEM Legend',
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
          child: const SingleChildScrollView(
            child: CustomEffectsZemLegendContent(),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('zem_legend_close_button'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}

class _LegendSectionCard extends StatelessWidget {
  final IconData icon;
  final Color accentColor;
  final String title;
  final Widget child;

  const _LegendSectionCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.child,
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
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _LegendTermRow extends StatelessWidget {
  final String term;
  final String description;

  const _LegendTermRow({required this.term, required this.description});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 108,
          child: Text(
            term,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
              color: StudioTheme.colorPrimaryAction,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            description,
            style: const TextStyle(
              fontSize: 11.5,
              color: Colors.white70,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}

class _BadgeLegendRow extends StatelessWidget {
  final ZemCompatibilityFlag flag;
  final bool isCataloged;
  final String description;

  const _BadgeLegendRow({
    required this.flag,
    this.isCataloged = true,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ZemCompatibilityBadge(
          flag: flag,
          isCataloged: isCataloged,
          compact: false,
        ),
        ZemCompatibilityBadge(
          flag: flag,
          isCataloged: isCataloged,
          compact: true,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 180, maxWidth: 460),
          child: Text(
            description,
            style: const TextStyle(
              fontSize: 11.5,
              color: Colors.white70,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}

