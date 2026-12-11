# Signal Chain (`signal_chain_flutter`)

Cross-platform patch editor and preset librarian for **Zoom MS Plus** series pedals, **Zoom Four** series pedals (**B1X FOUR / B1 FOUR**), and **Line 6 Bass POD Pro** rackmount processors, rewritten in pure Dart/Flutter from the original web-based [Signal Chain](https://github.com/bassmannate/signal-chain) project.

Repository: <https://github.com/bassmannate/signal_chain_flutter>

Built with a **100% pure Dart/Flutter foundation** and **zero external pub dependencies** (no third-party `pub.dev` packages required).

---

## Screenshots
Main editor
<img width="1280" height="754" alt="image" src="https://github.com/user-attachments/assets/db79f5c5-623b-43dd-b439-9da23df3eb59" />

Stage mode
<img width="1277" height="744" alt="image" src="https://github.com/user-attachments/assets/9267da72-b55f-4525-9cae-de1120da5ba8" />



## Supported Hardware & Verification Status

| Device | Protocol / Family | Effect Catalog | Verification Status |
| :--- | :--- | :--- | :--- |
| **Zoom MS-60B+** | Zoom MS Plus (`0x6E`) | 98 effects | **Fully hardware-verified** on Linux ALSA MIDI and Android USB OTG (Fire HD 10 & Pixel 10 Pro XL): bidirectional live knob/bypass editing, 100-slot hardware bank sync, slot writing, right-to-left (`OUT ← IN`) signal chain reordering, and onboard `.ZD2` + `.ZIC` icon installation, read-back verification, backup, and removal. |
| **Zoom MS-50G+** | Zoom MS Plus (`0x6E`) | 106 effects | Complete typed catalog included; shares the MS Plus protocol (`0x6E`) and should work, though physical hardware testing has only been performed on the MS-60B+ so far. |
| **Zoom MS-70CDR+** | Zoom MS Plus (`0x6E`) | 150 effects | Complete typed catalog included; shares the MS Plus protocol (`0x6E`) and should work, though physical hardware testing has only been performed on the MS-60B+ so far. |
| **Zoom MS-200D+** | Zoom MS Plus (`0x6E`) | 224 effects | Complete typed catalog included; shares the MS Plus protocol (`0x6E`) and should work, though physical hardware testing has only been performed on the MS-60B+ so far. |
| **Zoom B1X FOUR / B1 FOUR** | Zoom Four (`0x6E` / `DeviceGeneration.zoomFour`) | 99 effects (93 without Expression Pedal on B1 FOUR) | Pure Dart protocol (`ZoomFourProtocol`, `PtcfCodec`), authoritative ZDL7 32-bit effect IDs (`tool/reference/zoom-b1x-four-list.txt`), 5-slot / 50-patch (`10`–`59`) bank model, USB/`0x6E` identity detection (`0x0C`–`0x0F`), `.zb1f`/`.ptcf`/`.syx` import/export, and cross-generation write locks verified via automated tests. (Includes `G1X FOUR` / `G1 FOUR` model recognition & `.zg1f` support.) |
| **Line 6 Bass POD Pro** | Line 6 (`0x0E41` / `0x02`) | 16 amps, 16 cabs, 16 effects | Firmware 1.40 protocol framing and 36-slot (`1A`–`9D`) bank support implemented; physical hardware verification pending. |

Total typed effect catalog coverage: **578** Zoom MS Plus definitions + **99** Zoom B1X FOUR definitions + **50** Line 6 definitions.

### Connectivity Scope
- **Supported:** Wired USB MIDI across Linux ALSA (`amidi`), Android USB Host OTG (`android.media.midi`), and Windows native WinMM (`winmm.dll` via pure `dart:ffi`).
- **Not Supported:** Bluetooth LE (BLE) MIDI is not supported and is not currently planned.

---

## Key Features (Through v1.6.0)

- **In-App Zoom Handy Guitar Lab Archive Browser (`Browse Zoom Archive`):** Browse, search, and download official Zoom MS Plus `.ZD2` effects and companion `.ZIC` LCD icons directly from Zoom's Handy Guitar Lab archive inside **Custom & Onboard Effects (`.ZD2`) → Local Library → Browse Zoom Archive**—built in 100% pure Dart (`dart:io` + `dart:convert`) with zero external `pub.dev` dependencies and zero bundled proprietary binaries:
  - **Supported Pedal Archive Targets:** Switch across **`MS-60B+`**, **`MS-50G+`**, **`MS-70CDR+`**, **`MS-200D+`**, and **`MS-80IR+`** (defaulting automatically to the connected pedal family when matched, and surfacing a helper note on `MS-80IR+` clarifying that standard `.ZD2` delays/reverbs/EQs work while `.ZIR` amp/cab IR models are not yet supported).
  - **Automatic `.ZD2` + `.ZIC` Pairing, Batch Downloads & Direct Install:** Filter by `All`, `Available`, or `Cached` (plus an optional **Hide incompatible (n)** filter), download individual effects or multi-select checkboxes via **Download Selected (N)**, validate `.ZD2` payloads in memory before saving, automatically probe and pair companion `EffectIcon/ZIC/<STEM>.zip`/`.ZIP` icons (`ZIC Paired` / `No ZIC`) directly into the Local Library and `EffectCatalogRegistry`, or trigger direct **Install** to a connected pedal using the ZEM-backed patch preview.
  - **Offline ZEM Enrichment, Local-First Names & `Fetch Full Names` / `Refresh Names` Caching:** Enriches archive entries offline via the bundled **Zoom Effect Manager (ZEM) Effects `.ZD2` database** (`870` variants, `22` `Types ZD2` mappings) with per-row compatibility badges (`✔`, `c`, `pc`, `rc`, `prc`, `n`), `Types ZD2` categories, and canonical names/descriptions with zero extra HTTP calls—paired with 32-bit `effectId` lookup across built-in MS+ catalogs and local `.ZD2` binaries (guarding against stem-identical `0x64` internal codes and `"CMN 0"` placeholders). Use **Fetch Full Names** to batch-resolve any remaining uncached `.ZD2` display names and `TXE1` English descriptions on demand, or **Refresh Names** once cached to re-sync metadata at any time.

- **Pedal-Matched Effect Palette & Hardware-Accurate Categorization:** Exact 11-category MS-60B+ hardware grouping (with `BPM` `0x09000FF0` in `SFX`), dynamic per-device effect palette categories with no empty tabs or misrouted amps, and live-synced routing of installed onboard `.ZD2` effects by their installed `FLST_SEQ.ZT2` group byte into matching native categories alongside a secondary `Custom` view—refreshing immediately after install, remove, or restore without reconnecting.

- **Read-Only Zoom USB-MIDI Onboard Effect Discovery:** Automatically scans `FLST_SEQ.ZT2` on connect (with a manual **Rescan Pedal** trigger) over read-only Zoom USB-MIDI file transfer to identify stock, cross-model sibling, and custom `.ZD2` effects installed on the physical pedal.

- **Onboard Zoom `.ZD2` & Companion `.ZIC` Effect Management (Install, Remove & Backups Escape Hatch):** Manage installed `.ZD2` effects and companion `.ZIC` pedal LCD icons directly on supported Zoom `0x6E` pedals (**Zoom MS-60B+** is hardware-verified end-to-end) from the three-tab **Custom & Onboard Effects (`.ZD2`)** dialog (**Pedal Onboard**, **Local Library**, and **Backups**):
  - **Install & Remove Workflows:** Browse and install `.ZD2` or `.ZIP` files from disk, push cached local `.ZD2` + `.ZIC` binaries directly from the Local Library, or remove onboard effects with a live flash storage gauge (`used / free / total`) and transfer progress lock. Companion `<STEM>.ZIC` icons are uploaded and byte-for-byte read-back verified before `<STEM>.ZD2` on install, and backed up + deleted cleanly on remove.
  - **ZEM-Backed Cross-Pedal `.ZD2` Remapping (`0x0C`, `0x5F`, `0x60`) & Compatibility Guardrails:** Powered by the bundled offline **ZEM Effects `.ZD2` database** (`assets/data/zem_effects_zd2.json`), cross-pedal installations compute an immutable `Zd2RemapPlan` in memory (never mutating local `.ZD2` files on disk) and present a transparent binary patch preview dialog with color-coded compatibility badges (`✔`, `c`, `pc`, `rc`, `prc`, `n`, `Uncataloged`):
    - **`0x0C` Target Mask Patching:** Automatically patches header offset `0x0C` (e.g., `0x07000000 → 0x90000000` or `0xA0000000`) for `rc`/`prc` and cross-pedal installs, recomputing the inverted IEEE 802.3 CRC32 and validating via `Zd2Parser.parse()`.
    - **`0x5F` `Types ZD2` Category Placement:** Resolves per-pedal `0x5F` group bytes from ZEM's `Types ZD2` table (e.g., `PITCH SHIFT` → `0x07` on `MS-60B+` vs `0x06` on `MS-50G+`/`MS-70CDR+`) with semantic fallback for uncataloged/homebrew `.ZD2` files.
    - **`0x60` `O`/`A` Index Selection & Collision Auto-Resolution:** Defaults `0x60` (`intEffectId`) to ZEM's per-pedal `O` (Original) or `A` (Alternative) recommendation, automatically switches `O → A` when a live `FLST_SEQ.ZT2` Effect ID collision is detected (with an interactive `O`/`A` selector in the preview), and supports `alt. index` reverse-lookup in `EffectCatalogRegistry` and `PatchEffectCompatibility` for full patch, parameter, and palette integration.
    - **Incompatibility & Priority Guardrails:** Blocks ZEM `n` / priority `255` variants from accidental hardware writes with a prominent warning banner until the user explicitly confirms *"Install anyway (marked incompatible in ZEM database)"*.
  - **Built-In Safety Protections & Patch-Usage Removal Warnings:** Enforces a mandatory **`100 KiB` flash free-space floor**, strict hardware generation (`zoomMsPlus` vs `zoomFour`), 8.3 uppercase ASCII filename, protected system file (`FLST_SEQ.ZT2`, `BLANK.ZD2`, `BYPASS.ZD2`, `GUARD.ZT2`), and pre-write Effect ID/filename collision validation; performs byte-for-byte read-back verification after every write; automatically rolls back `FLST_SEQ.ZT2` if a write or verification fails; and scans loaded hardware bank patches in memory to warn before removing an effect still referenced by saved patches.
  - **Automatic Local Backups & Restore:** Before any write or deletion is sent to hardware, Signal Chain automatically saves immutable device-prefixed timestamped backups of `FLST_SEQ.ZT2` (`<storageRoot>/backups/flst_seq/`), `.ZD2` binaries (`<storageRoot>/backups/zd2/`), and `.ZIC` icons (`<storageRoot>/backups/zic/`). Use the in-app **Backups** tab to restore a prior `FLST_SEQ.ZT2` snapshot (taking a pre-restore backup first) or re-install any backed-up `.ZD2` effect. The exact `Backups Storage` path and backup counts are surfaced in **About & Diagnostics Log**.
  - **Important Stock Effect Notice:** Factory resets on Zoom MS+ pedals do **not** restore deleted stock `.ZD2` files. Always keep your local backups if you remove a stock effect and may want to re-install it later.

- **Custom Effects (`.ZD2` / `.ZIP`) Importer, `.ZIC` Icon Pairing & 4-Tier Provenance Badges:** Pure-Dart `.ZD2` parser and `.ZIP` archive reader (supporting Zoom Handy Guitar Lab `.ZIP` bundles) with automatic sibling and adjacent-folder `.ZIC` companion icon lookup on `.ZD2`/`.ZIP` import, per-entry **Attach / Replace `.ZIC`**, one-click bulk **Match `.ZIC` Folder...** pairing for `NO ZIC` entries, and 4-tier origin badges (`MS-50G+`, `MS-70CDR+`, `CUSTOM`, `UNKNOWN`) in the palette, signal chain, and inspector.

- **Missing-Effect Detection & Safety Guards:** Non-blocking editor, inspector, and import warnings with **Replace** / **Remove** quick actions; pre-write single-patch and batch bank-restore resolution dialogs (preserving Zoom MS+ `R-Out` routing when stripping missing slots); live hardware sync protection; and non-blocking Stage Mode warnings.

- **Offline Device Switching & Clean Patch Tagging:** Switching the active device family offline and creating a **New** patch cleanly tags newly created patches with the active device family.

- **In-App About & Diagnostics Log:** Built-in **About & Diagnostics Log** dialog displaying the app version, hardware/storage environment summary, and a filterable live connection, transfer, and effect-discovery log with one-click **Copy Log**.

- **Unsaved-Changes Protection:** Proactively protects in-progress tone edits with modal warnings before closing the application (desktop Linux/Windows window close, Android system back gesture / back button) or navigating away (switching hardware slots, loading local presets, importing patches, or changing setlists). Prompts with **Save to Library**, **Save to Pedal** (enabled whenever connected to physical hardware), **Discard**, and **Cancel**, ensuring no adjustments are accidentally lost.

- **Zoom MS+ Configurable Right-Output (`R-Out`) Routing:** Full control over the Zoom MS Plus stereo Right-Output signal tap directly in the interactive signal chain strip. Users can place the tap point at the end of the chain (`L/R OUT`), immediately at the input stage (`IN`), or after any arbitrary effect slot (`Slot 1`..`Slot N`). Includes real-time bidirectional 15-byte SysEx synchronization (`64 20 00 64 04`), persistent `PRM2[13]` PTCF/SysEx and JSON serialization, full Undo/Redo integration, and structured `PatchDiffDialog` diff tracking.

- **Zoom Four (`B1X FOUR` / `B1 FOUR`) & Multi-Generation Protocol Support:** Full `ZoomFourProfile`, `ZoomFourProtocol`, `PtcfCodec`, and `ZoomFourCatalog` support enforcing 5 effect slots max, 50 persistent patches numbered `10`–`59` across 5 banks (`10–19` to `50–59`), `hasExpressionPedal` capabilities (`PDL Vol`, `BassWah`, `PDL Reso`, `Ba PDLPit`, `Ba PDLMnP`, `Output VP` on `B1X FOUR` / `G1X FOUR`), strict ZDL7-vs-MS+ catalog isolation, USB/`0x6E` identity disambiguation, and **ToneLib `.zb1f` / `.zg1f`** XML/PTCF export and import alongside `.zptc` / `.ptcf` / `.syx`.

- **Physical Pedal Patch-Switch Sync & Hardware Generation Locks:** Incoming pedal patch switches (`64 26 00 00`, Bank Select CC `0`/`32` + PC, and `64 12 01` dumps) immediately update the active hardware slot and editor buffer with zero MIDI echo (`notifyHardware: false`); hardware generation locks (`DeviceGeneration`) hard-block incompatible cross-generation writes (e.g., Line 6 ↔ Zoom MS Plus) while allowing same-generation cross-model writes (e.g., MS-50G+ → MS-60B+) after confirmation.

- **Drag-and-Drop Bank Manager, Custom Export Browser & File-Based Batch Restore:** Side-by-side `BankManagerDialog` pairing searchable, family/tag-filterable local presets with hardware bank slots (`Draggable` on desktop, `LongPressDraggable` on mobile touchscreens) with bidirectional drag-and-drop transfer, generation compatibility enforcement, sequential **"Restore Bank..."** (`BankRestoreDialog`) from local multi-select, **From File / Folder** disk backups (`.json`, `.syx`, `.zptc`, Symbiosis batch folders) without duplicating library presets, or pasted bundles, interactive destination folder browsing + `lastExportDirectory` persistence in `PatchExportDialog`, and **"Save Copy As..."** preset duplication (`SaveCopyAsDialog`) in `PatchMetadataHeaderWidget` and `PatchLibraryDrawerOrPanel`.

- **Multi-File Patch Import & Library-Only Mode:** `PatchImportDialog` supports checking multiple individual patch files in a folder for batch decode and defaults **"Import to Library"** to bypass the active editor buffer (with an explicit opt-in `"Also load into Editor"` toggle for single patches).

- **Native Cross-Platform Hardware USB MIDI:** Zero-dependency hardware MIDI transports for Linux ALSA (`LinuxAlsaMidiTransport`), Android USB Host OTG (`AndroidMidiTransport`), and Windows WinMM (`WinMmMidiTransport` via pure `dart:ffi` to `winmm.dll` and `kernel32.dll`, with endpoint pairing, `NativeCallable.listener` SysEx ring reassembly, and `MIDIHDR` SysEx transmission).

- **Live Performance Setlist Mode & Hardware Tuner Toggle:** Ordered gig/rehearsal setlists referencing saved library patches with BPM overrides, cue notes, a full-screen Stage Mode view with responsive portrait layout and a dedicated **Landscape Stage Dashboard** (`~22%` left column with setlist selector, compact active-patch header, `PREV`/`NEXT` step buttons, `TUNER` toggle, and auto-scrolling setlist patch list + `~78%` right adaptive grid of giant touch-friendly effect stompboxes with live bypass toggling), **Hardware Tuner Toggle** in both `ConnectionBarWidget` and `SetlistPerformanceView` (Line 6 `PC 37` / restore PC; Zoom MS Plus 7-byte SysEx `F0 52 00 6E 64 0B F7` ON / `F0 52 00 6E 64 0C F7` OFF with bidirectional feedback), immediate hardware dispatch (`64 20 00` deltas on Zoom MS Plus, `encodePatch` on Line 6), and optional incoming MIDI Program Change / CC foot-controller triggers.
- **Right-to-Left Pedalboard Signal Chain & Desktop Mouse Ergonomics:** Physical audio-flow strip (`OUT ← ... ← IN`) with drag-and-drop reordering (`LongPressDraggable` on mobile touchscreens, immediate drag on desktop), inter-slot insertion zones, custom scroll/drag rotary knobs (`RotaryKnobWidget`), inline click-to-edit Tempo (BPM) input, compact Effect Palette category dropdown and Preset Library multi-select checkbox tag filter, and desktop mouse-wheel / interactive scrollbar horizontal scrolling (with dedicated bottom scrollbar gutter) across overflowing frames.
- **Undo/Redo History, A/B Tone Compare & Patch Diff Preview:** Bounded 50-step Undo/Redo history with rotary-knob drag coalescing and desktop keyboard shortcuts (`Ctrl+Z` / `Ctrl+Y` / `Ctrl+Shift+Z`), instant `A | B` tone comparison with live hardware delta sync (`64 20 00` on Zoom MS Plus, `encodePatch` on Line 6), and structured `PatchDiffDialog` previews for A/B compare, pre-write slot diffing, library preset comparison, and import preview.
- **Live Bidirectional Hardware Sync:** Real-time knob, bypass, and active-slot focus synchronization with Zoom MS Plus hardware, plus 100-slot hardware bank browsing and slot writing.
- **Responsive & Adaptive UI:** Three-tier breakpoints (`compact`, `medium`, `expanded`) across phone portrait/landscape, tablets, and resized desktop windows, with unified vertical scrolling on short viewports and keyboard-safe dialogs.
- **Local Patch Library & Multi-Format Export / Import:** Manage offline preset libraries and export or import/restore single patches, full libraries, or hardware banks in:
  - **Signal Chain Native JSON** (`.json` single patches and library bundles)
  - **Zoom PTCF** (`.zptc`)
  - **Symbiosis** (model-suffixed `.<model>.zptc`, e.g., `.60bp.zptc` / `.50gp.zptc` / `.70cdrp.zptc` / `.200dp.zptc` / `.b1xf.zptc` / `.b1f.zptc`, and batch backup folders)
  - **ToneLib Zoom Four** (`.zb1f` / `.zg1f` XML-wrapped `PTCF` containers for `B1X FOUR`, `B1 FOUR`, `G1X FOUR`, `G1 FOUR`)
  - **Zoom MultiStomp Studio** (`.zptc`)
  - **Raw SysEx** (`.syx`, including Zoom `0x45` / `64 12 01`, Line 6 `0x02`, and multi-message `.syx` files)
- **Persistent Cross-Platform Storage & Preferences:** Presets, setlists, custom `.ZD2` effects, and app preferences (`preferences.json`) persist via pure `dart:io` storage—using XDG directories on Linux (`$XDG_DATA_HOME` / `$XDG_CONFIG_HOME`), `%APPDATA%` on Windows, `Application Support` on macOS, and persistent internal app storage (`context.filesDir` via a zero-dependency `MethodChannel`) on Android with automatic, non-destructive one-time migration from prior Android temp storage.

---

## Building, Running & Testing (`--no-pub`)

Because the project uses **zero external `pub.dev` packages**, all Flutter commands should be run with `--no-pub` (no dependency fetching step is needed):

- **Run on Linux desktop:**
  ```bash
  flutter run -d linux --no-pub
  ```
- **Run on Windows desktop:**
  ```bash
  flutter run -d windows --no-pub
  ```
- **Build Android debug APK:**
  ```bash
  flutter build apk --debug --no-pub
  ```
- **Linux AppImage & DEB packaging:**
  - DEB package: `./tool/package_linux_deb.sh`
  - AppImage: `./tool/package_linux_appimage.sh`
  - Local desktop install (`~/.local`): `./tool/install_linux_desktop.sh`
  - Desktop & AppStream metadata: [`linux/packaging/signal-chain.desktop`](linux/packaging/signal-chain.desktop) and [`linux/packaging/io.github.bassmannate.signal_chain.appdata.xml`](linux/packaging/io.github.bassmannate.signal_chain.appdata.xml)
- **Windows portable ZIP packaging:**
  - `./tool/package_windows_zip.ps1`
- **Automated GitHub Releases:**
  - Pushing a `v*.*.*` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), which runs `flutter analyze --no-pub` and `flutter test --no-pub`, builds Linux (`.deb` and `.AppImage`), Android (`signal-chain-<version>-android.apk`, signed persistently via `ANDROID_KEYSTORE_BASE64` → `android/app/release-keystore.jks` + `android/key.properties`, with F-Droid reproducible build configuration), and Windows (`.zip`) artifacts, generates `SHA256SUMS.txt`, and publishes the GitHub Release via `softprops/action-gh-release@v3`.
  - **Android APK Signing & In-Place Upgrades:** CI release builds require `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` secrets and fail if missing so debug-signed APKs are never published; local developer builds fall back to `signingConfigs.debug` only when `android/key.properties` is absent. Starting with `v1.2.1`, release APKs use a persistent signing key so future upgrades install cleanly in place without losing local presets or setlists (if upgrading from an earlier debug-signed pre-`1.2.1` APK, export your library and uninstall the older build once before installing `v1.2.1`).
- **Static analysis & tests:**
  ```bash
  flutter analyze --no-pub
  flutter test --no-pub
  ```

---

## Acknowledgments & Third-Party Notices

Signal Chain builds on community reverse-engineering and protocol documentation from projects including [`zoom-zt2`](https://github.com/mungewell/zoom-zt2), **Zoom MultiStomp Studio** (`zoommultistompstudio.tongatron.org`), **Symbiosis** (`sym.bios.is`), **Zoom Effect Manager**, and **StompHacks**, as well as the **Flutter & Dart SDK** (BSD-3-Clause). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full attribution details.

**Trademark & Non-Affiliation Disclaimer:** Zoom, MS-60B+, MS-50G+, MS-70CDR+, MS-200D+, MS-80IR+, B1X FOUR, B1 FOUR, G1X FOUR, G1 FOUR, and Handy Guitar Lab are trademarks or registered trademarks of Zoom Corporation. Line 6 and Bass POD Pro are trademarks or registered trademarks of Yamaha Guitar Group, Inc. / Line 6. Signal Chain is an independent, community-developed open-source project and is not affiliated with, endorsed by, or sponsored by Zoom Corporation or Yamaha Guitar Group, Inc. / Line 6.

---

## Project Documentation & Roadmap

- [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md) — Architecture, protocol notes, and milestone highlights
- [SPEC.md](SPEC.md) — Detailed technical specification
- [STATUS.md](STATUS.md) — Milestone completion log and test verification status
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) — Upstream attributions, SDK licenses, and trademark notices
