# Signal Chain (`signal_chain_flutter`)

Cross-platform patch editor, preset librarian, custom effect manager, and live Stage Mode controller for **Zoom MS Plus** pedals, **Zoom Four** pedals (**B1X/B1/G1X/G1 FOUR**), and **Line 6 Bass POD Pro** rackmount processors.

Built with a **100% pure Dart/Flutter foundation** and **zero external `pub.dev` dependencies**.

- **User Guide:** [docs/USER_GUIDE.md](docs/USER_GUIDE.md) *(also built into the app via the **`?`** toolbar button)*
- **Repository:** <https://github.com/bassmannate/signal_chain_flutter>

---

## Screenshots

Main editor
<img width="1280" height="754" alt="image" src="https://github.com/user-attachments/assets/db79f5c5-623b-43dd-b439-9da23df3eb59" />

Stage mode
<img width="1277" height="744" alt="image" src="https://github.com/user-attachments/assets/9267da72-b55f-4525-9cae-de1120da5ba8" />

---

## Supported Hardware & Verification Status

| Device | Protocol / Family | Effect Catalog | Verification Status |
| :--- | :--- | :--- | :--- |
| **Zoom MS-60B+** | Zoom MS Plus (`0x6E`) | 98 effects | **Fully hardware-verified** on Linux ALSA MIDI and Android USB-OTG (Fire HD 10 & Pixel 10 Pro XL): live editing, 100-slot bank sync/write, `OUT ← IN` reordering, `R-Out` routing, and onboard `.ZD2` + `.ZIC` management. |
| **Zoom MS-50G+** | Zoom MS Plus (`0x6E`) | 106 effects | Complete typed catalog; shares the MS Plus protocol (`0x6E`), physical hardware test pending. |
| **Zoom MS-70CDR+** | Zoom MS Plus (`0x6E`) | 150 effects | Complete typed catalog; shares the MS Plus protocol (`0x6E`), physical hardware test pending. |
| **Zoom MS-200D+** | Zoom MS Plus (`0x6E`) | 224 effects | Complete typed catalog; shares the MS Plus protocol (`0x6E`), physical hardware test pending. |
| **Zoom B1X FOUR / B1 FOUR** | Zoom Four (`0x6E`) | 99 effects (93 on B1 FOUR) | 5-slot / 50-patch (`10`–`59`) protocol, ZDL7 catalog, `.zb1f`/`.ptcf`/`.syx` I/O, and write locks verified via automated tests. (`G1X FOUR` / `G1 FOUR` model recognition & `.zg1f` included.) |
| **Line 6 Bass Pod Pro** | Line 6 (`0x0E41` / `0x02`) | 16 amps, 16 cabs, 16 effects | Firmware 1.40 protocol and 36-slot (`1A`–`9D`) bank support implemented; physical hardware test pending. |

Total typed catalog coverage: **578** Zoom MS Plus + **99** Zoom B1X FOUR + **50** Line 6 definitions.

### Connectivity Scope
- **Supported:** Wired USB MIDI on Linux ALSA (`amidi`), Android USB Host OTG (`android.media.midi`), and Windows native WinMM (`winmm.dll` via pure `dart:ffi`).
- **Not Supported:** Bluetooth LE (BLE) MIDI is not supported and is not currently planned.

---

## Key Features

- **Live Bidirectional Signal Chain Editor:** Real-time knob, bypass, tempo (`40–250 BPM`), and slot-focus sync; `OUT ← IN` layout on Zoom MS+ (with configurable **`R-Out`** stereo tap splitting) and `IN → OUT` on Zoom Four / Line 6; empty **0-slot (`DRY / EMPTY`)** Zoom patches; drag-to-insert / drag-to-replace (long-press drag on touchscreens); 50-step Undo/Redo (`Ctrl+Z` / `Ctrl+Y`), **`A | B`** tone compare with auto-forking, and Patch Diff previews.
- **Preset Library, Bank Manager & Multi-Format I/O:** Offline preset library with device & multi-tag filters, **`Save`** / **`Save Copy As...`**, side-by-side drag-and-drop **Bank Manager**, **Restore Bank...** (including **From File / Folder**), unsaved-changes prompts, cross-device `Load` handling (auto-switch offline, mismatch banner when connected), and import/export across Native JSON (`.json`), Zoom PTCF (`.zptc`), Symbiosis (`*.zptc` / batch folders), ToneLib Zoom Four (`.zb1f` / `.zg1f`), Zoom MultiStomp Studio, and Raw SysEx (`.syx`).
- **Custom & Onboard Zoom `.ZD2` / `.ZIC` Management:** Read-only startup effect discovery (`FLST_SEQ.ZT2`), install/remove with flash-space floor (`100 KiB`), read-back verification, automatic local backups (**Backups** tab), patch-usage removal warnings, **Handy Guitar Lab Archive Browser** (`MS-60B+`, `MS-50G+`, `MS-70CDR+`, `MS-200D+`, `MS-80IR+`), and bundled offline **ZEM database** compatibility badges (`✔`, `c`, `pc`, `rc`, `prc`, `n`, `?`) with safe in-memory remapping and collision auto-resolution (`O → A`).
- **Stage Mode, Setlists & Hardware Tuner:** Ordered gig setlists with song titles, cue notes, and BPM overrides; responsive portrait & landscape Stage Mode dashboard with touch-friendly stompboxes, Hardware **Tuner** toggle, and incoming MIDI Program Change / CC foot-controller triggers.
- **In-App Help, Responsive UI & Diagnostics:** Built-in 4-tab **User Guide & Legends** (`?` button), shared tappable **`? Legend`** inside effect dialogs, collapsible **Technical Details**, three-tier responsive layouts (desktop, tablet, phone), persistent cross-platform storage, and **About & Diagnostics Log** with one-click **Copy Log**.

---

## Recent Release Highlights

- **`v1.7.0`:** UI layout clarity & grouped controls, empty 0-slot Zoom patch editing, consistent semantic color tokens & cross-device `Load` handling, in-app **User Guide & Legends** dialog, shared **`? Legend`** & collapsible **Technical Details** in effect dialogs, and [docs/USER_GUIDE.md](docs/USER_GUIDE.md).
- **`v1.6.0`:** Bundled offline ZEM Effects `.ZD2` database (`870` variants), in-memory cross-pedal remapping & `O`/`A` collision auto-resolution, compatibility badges/override guardrails, offline Handy Guitar Lab enrichment, and hardware verification on `MS-60B+`.
- **`v1.5.0`:** In-app **Zoom Handy Guitar Lab Archive Browser** with automatic `.ZD2` + `.ZIC` pairing, batch downloads, and local-first / on-demand human-readable metadata caching.
- **`v1.4.0`:** Hardware-verified onboard Zoom `.ZD2` + `.ZIC` install/remove/backup workflows, pure-Dart `.ZIP` reader, native category placement, pedal-matched palette routing, and patch-usage removal warnings.

---

## Building, Running & Testing (`--no-pub`)

Because the project uses **zero external `pub.dev` packages**, run Flutter commands with `--no-pub`:

- **Linux desktop:** `flutter run -d linux --no-pub`
- **Windows desktop:** `flutter run -d windows --no-pub`
- **Android debug APK:** `flutter build apk --debug --no-pub`
- **Static analysis & tests:**
  ```bash
  flutter analyze --no-pub
  flutter test --no-pub
  ```
- **Packaging scripts:**
  - Linux DEB / AppImage / local desktop: `./tool/package_linux_deb.sh`, `./tool/package_linux_appimage.sh`, `./tool/install_linux_desktop.sh`
  - Linux metadata: [`linux/packaging/signal-chain.desktop`](linux/packaging/signal-chain.desktop) and [`linux/packaging/io.github.bassmannate.signal_chain.appdata.xml`](linux/packaging/io.github.bassmannate.signal_chain.appdata.xml)
  - Windows portable ZIP: `./tool/package_windows_zip.ps1`
- **Automated Releases:** Pushing a `v*.*.*` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), running `flutter analyze --no-pub` and `flutter test --no-pub`, building Linux (`.deb` / `.AppImage`), signed Android (`.apk`, requiring `ANDROID_KEYSTORE_*` secrets), and Windows (`.zip`) artifacts with `SHA256SUMS.txt`. Starting with `v1.2.1`, release APKs use a persistent signing key for in-place upgrades.

---

## Acknowledgments & Third-Party Notices

Signal Chain builds on community reverse-engineering and protocol documentation from projects including [`zoom-zt2`](https://github.com/mungewell/zoom-zt2), **Zoom MultiStomp Studio** (`zoommultistompstudio.tongatron.org`), **Symbiosis** (`sym.bios.is`), **Zoom Effect Manager**, and **StompHacks**, as well as the **Flutter & Dart SDK** (BSD-3-Clause). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full attribution details.

**Trademark & Non-Affiliation Disclaimer:** Zoom, MS-60B+, MS-50G+, MS-70CDR+, MS-200D+, MS-80IR+, B1X FOUR, B1 FOUR, G1X FOUR, G1 FOUR, and Handy Guitar Lab are trademarks or registered trademarks of Zoom Corporation. Line 6 and Bass POD Pro are trademarks or registered trademarks of Yamaha Guitar Group, Inc. / Line 6. Signal Chain is an independent, community-developed open-source project and is not affiliated with, endorsed by, or sponsored by Zoom Corporation or Yamaha Guitar Group, Inc. / Line 6.

---

## Project Documentation

- [docs/USER_GUIDE.md](docs/USER_GUIDE.md) — Plain-English user manual, storage model, ZEM legend & troubleshooting
- [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md) — Architecture, protocol notes & milestone summary
- [SPEC.md](SPEC.md) — Detailed technical specification
- [STATUS.md](STATUS.md) — Milestone completion log and test verification status
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) — Upstream attributions, SDK licenses & trademark notices
