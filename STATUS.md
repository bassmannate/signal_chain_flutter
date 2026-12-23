# Project Status & Milestone Roadmap: `signal_chain_flutter`

**Current Status:** `v1.7.0` (`1.7.0+8`) **Release Ready** *(Phases 2A, 2B & 2C complete; physical `MS-60B+` 0-slot live verification still pending)*  
**Active Milestone:** `v1.7.0` UI Clarity Pass (Phases 2A / 2B / 2C)  
**Last Updated:** 2026-12-22

---

## 1. Milestone Roadmap

### 🟢 Release `v1.7.0` (`1.7.0+8`) — UI Clarity, Layout Rebalance, Control Grouping & In-App User Guide
*Status:* **Release Ready** *(Bumped `pubspec.yaml`, `AppInfo.version`, packaging metadata, `fastlane/metadata/android/en-US/changelogs/8.txt`, `docs/USER_GUIDE.md`, `README.md`, `PROJECT_CONTEXT.md`, and `STATUS.md` to `1.7.0+8`; zero external `pub.dev` dependencies. Note: physical `MS-60B+` 0-slot live verification is still pending.)*
- [x] **Phase 2A — UI Layout, Clarity & Control Grouping:**
  * **Top Hardware & Workspace Bar (`ConnectionBarWidget`):** Kept connection/port/device/discovery/`Stage Mode`/About controls; moved `New`, `Save`, and `UNSAVED` into Row 2; promoted **`Manage Effects`** (Zoom onboard, custom `.ZD2`, & Handy Guitar Lab) next to `Device:` with reactive count badge; labeled **`Tuner`** across desktop and compact widths.
  * **Patch Lifecycle & Editing Bar (`PatchMetadataHeaderWidget`):** Removed decorative `edit_note` icon; unified single `'UNSAVED'` badge; grouped **`New`**, **`Save`**, **`Save Copy As...`** | **`Write to Pedal...`**; compacted BPM into a clickable pill with `−`/`+` steppers and popover slider (`40–250`); grouped `A|B`, `Diff`, and `⋮` inside one bordered container.
  * **Signal Chain Strip (`SignalChainStripWidget`):** Renamed `Swap` to **`Replace`** (`Icons.find_replace`); placed `L/R OUT` dropdown chevron inline with dry/mid-chain tap tooltip; made the entire LED + `ON`/`BYP` footer toggle bypass; shortened `OVERDRIVE/DISTORTION` slot badge to `'OD / DIST'` with full category tooltip.
  * **Empty (0-Slot) Zoom Patch Editing (`PatchEditorController`, `ZoomMsPlusProtocol`, `SignalChainStripWidget`, `SlotInspectorWidget`):** Removed the `slots.length > 1` / `<= 1` guard on Zoom `0x6E` families (MS+ and Zoom Four) so the last remaining effect can be deleted to leave a dry 0-slot patch while keeping Line 6's fixed 4-slot guard enforced in both UI and controller; fixed `selectedSlotIndex` clamping to `0` and `PRM2[13]` `R-Out` clamping to `0` (`End (L+R)`) on empty chains; added a `'DRY / EMPTY'` badge in the Signal Chain subheader and a friendly `'Empty Patch (Dry Signal)'` empty state in `SlotInspectorWidget`.
  * **Editor / Palette Split & Slot Inspector (`main.dart`, `responsive_layout.dart`, `slot_inspector_widget.dart`, `effect_bank_palette_widget.dart`):** Reconciled `showSideBySidePalette` breakpoint and replaced hardcoded `270/320px` palette width with a responsive 3:2 split (`320–440px` bounded); removed `.ZD2` button from palette header and shortened search hint; stripped duplicate category suffix from closed inspector dropdown and showed `open_effect_picker_button` only when the docked palette is hidden.
  * **Preset Library Sidebar (`patch_library_drawer_or_panel.dart`):** Replaced clipping horizontal device chips with a full 9-model **Device filter dropdown**; paired Export (`file_upload_outlined`) / Import (`file_download_outlined`) icons while reserving `swap_horiz` for Bank Manager; trimmed card footer to **`Write to Slot`**, **`Load`**, and a **`⋮` overflow menu** preserving all action keys.
- [x] **Phase 2B — Color Semantic Consistency & Cross-Device `Load` Handling:**
  * **Semantic UI Chrome Tokens (`StudioTheme`):** Added dedicated tokens (`colorActive`, `colorPrimaryAction`, `colorHardwareAction`, `colorWarning`, `colorNeutralText`, `colorNeutralMuted`, `colorNeutralBorder`, `colorDestructive`) while keeping DSP category hues (`colorDynamics`, `colorFilterEq`, `colorPreamp`, `colorModulation`, `colorAmpCab`, etc.) and `getCategoryColor(...)` intact. Updated `StudioTheme.darkTheme` primary/focus/slider/chip accents to `colorPrimaryAction`.
  * **Widget Color Cleanup:** Untangled UI chrome colors across `ConnectionBarWidget`, `PatchMetadataHeaderWidget`, `SignalChainStripWidget`, `SlotInspectorWidget`, `EffectBankPaletteWidget`, `PatchLibraryDrawerOrPanel`, `HardwareBankBrowserWidget`, `BankManagerDialog`, `SetlistBrowserWidget`, `zem_compatibility_ui.dart`, and `main.dart`. Hardware actions (`Write to Pedal...`, `Write to Slot`, `Bank Manager`, `HW Bank`, `Manage Effects`, sync/restore) use indigo `colorHardwareAction`; primary/library actions (`Save`, `Load`, `Import`/`Export`, active tabs, `+ Add Effect`) use studio blue `colorPrimaryAction`; warnings/dirty/missing/ZEM `rc`/`prc`/active Tuner use amber `colorWarning` (`colorDirty`); neutral utilities (`New`, `Save Copy As...`, default `BPM` pill, default `R-OUT`, `• OUT ← IN` / `• IN → OUT`, inactive `A/B` Diff) use slate neutrals; `ON` slot LEDs/text/power icons now consistently use `colorActive` green (`BYP` uses muted grey) rather than inheriting category colors.
  * **Cross-Device `Load` Handling (`PatchEditorController`, `PatchLibraryController`, `PatchLibraryDrawerOrPanel`, `SignalChainStripWidget`):** Offline `Load` preserves the single unsaved-changes confirmation prompt, then auto-switches `connectionController.activeFamily` to match the preset's family (without triggering a blank-patch reset or duplicate prompt) and shows a SnackBar (`Switched device view to <Model>`). Connected `Load` keeps `activeFamily` locked to physical hardware and displays an amber `connected_device_mismatch_banner` naming both models with **`Replace Missing...`** or **`Inspect Compatibility`** actions while preserving existing write-to-pedal guards.
  * **Automated Verification:** Added `test/features/editor/phase2b_color_and_cross_device_load_test.dart` (6 tests covering offline Line 6 4-slot auto-switch, dirty-state prompt ordering, offline MS-70CDR+ auto-switch, connected same-gen & cross-gen mismatch banners, and consistent ON/BYP LED dot colors). `flutter analyze --no-pub`: **0 issues found**. `flutter test --no-pub`: **694 passing tests** (0 failures).
- [x] **Phase 2C — Visual Nits, In-App User Guide, `? Legend`, Collapsible Technical Details & Documentation:**
  * **Two Visual Nits:** Added dedicated muted violet/orchid `StudioTheme.colorDeviceLine6Badge` (`#C490D1`) for Line 6 Preset Library card badges (distinct from indigo `colorHardwareAction` on `Write to Slot`); wired `PatchMetadataHeaderWidget` to `connectionController` so `Write to Pedal...` stays enabled while showing distinct, high-contrast offline vs. connected styling.
  * **In-App `UserGuideDialog` & Shared ZEM Legend (`lib/features/help/`):** Added `Help` button (`Key('help_guide_button')`) beside `(i)` in `ConnectionBarWidget` across desktop and `< 600px` narrow layouts. Created 4-tab `UserGuideDialog` (**Getting Started**, **Storage & Chain**, **Effects & ZEM**, **Stage & Shortcuts**) with verified keyboard shortcuts, plus reusable `CustomEffectsZemLegendContent` / `showZemLegendDialog` featuring the prominent amber factory-reset backup warning and live `ZemCompatibilityBadge` pills.
  * **Plain-English Effect Dialogs & Collapsible `Technical Details`:** Added tappable touchscreen-friendly **`? Legend`** buttons to `CustomEffectsDialog`, `HglArchiveBrowserDialog`, and `showZd2InstallConfirmationDialog`, concise plain-English subtitles clarifying `.ZD2` / `.ZIC` / `FLST_SEQ.ZT2` / Priority (`0–255`), and wrapped raw hex offsets (`0x0C`, `0x5F`, `0x60`) & `CRC32` inside a collapsible `Technical Details` `ExpansionTile` while keeping the `O`/`A` selector, collision auto-resolution note, and incompatibility guardrails immediately visible.
  * **Documentation Refresh:** Created `docs/USER_GUIDE.md`; tightened `README.md` with clear links and concise highlights; refreshed `PROJECT_CONTEXT.md` through `v1.7.0` (replacing stale Milestone 19A stopping point and fixing architecture diagram wording); updated `STATUS.md` and release metadata for `1.7.0+8`.

### 🟢 Release `v1.6.0` (`1.6.0+7`) — ZEM Effects `.ZD2` Offline Database, Cross-Pedal `0x0C`/`0x5F`/`0x60` Remapping & `O`/`A` Collision Auto-Resolution
*Status:* **Release Ready** *(Bumped `pubspec.yaml`, `AppInfo.version`, packaging metadata, `README.md`, `THIRD_PARTY_NOTICES.md`, and `fastlane/metadata/android/en-US/changelogs/7.txt` to `1.6.0+7`; zero external `pub.dev` dependencies; `flutter analyze --no-pub` 0 issues; `flutter test --no-pub` 683 passing tests)*
- [x] **Offline ZEM Effects `.ZD2` Database (`Phase 2`):** Pure Python 3 stdlib importer (`tool/import_zem_zd2.py`) generating bundled `assets/data/zem_effects_zd2.json` (`870` effect variants, `22` `Types ZD2` mappings) and `ZemEffectDatabase` with O(1) Effect ID, `alt. index`, and pre-download stem resolution.
- [x] **In-Memory `.ZD2` Header Remapper & `alt. index` Reverse-Lookup (`Phase 3A`):** `Zd2HeaderPatcher` (`0x0C` target mask patching, `0x5F` `Types ZD2` category placement, `0x60` `O`/`A` Effect ID selection & `FLST_SEQ.ZT2` collision auto-resolution) wired into `ZoomOnboardEffectManager` and `DeviceConnectionController`, plus `EffectCatalogRegistry` and `PatchEffectCompatibility` `alt. index` reverse-lookup.
- [x] **ZEM Compatibility UI & Offline HGL Archive Enrichment (`Phase 3B`):** `ZemCompatibilityBadge`, unified `showZd2InstallConfirmationDialog` binary patch preview with interactive `O`/`A` selector, `n` / priority `255` incompatibility guardrail, offline `HglArchiveBrowserDialog` enrichment, `"Hide incompatible (n)"` filter, and direct pedal installation.
- [x] **Hardware Verification (`Zoom MS-60B+`):** Verified cross-pedal `BitCrush` install, patch load, and clean uninstall on physical `MS-60B+` hardware.
- [x] **Windows CI Runner `unzip` Fix (`.github/workflows/release.yml`):** Added `choco install unzip -y --no-progress` (`if: runner.os == 'Windows'`, `shell: pwsh`) before `subosito/flutter-action@v2` in `build-windows` so Git Bash finds `unzip.exe` on `PATH` during Flutter SDK extraction.

---

### 🟢 `v1.6.0` Phase 3B — Editor Dialog ZEM Integration (`CustomEffectsDialog`, `HglArchiveBrowserDialog`, `HglArchiveClient`)
*Status:* **Completed** *(Zero external `pub.dev` dependencies; local `.ZD2` files never mutated on disk)*
- [x] **Clean `ZemEffectDatabase` Injection & Graceful Asset Fallback (`lib/features/editor/custom_effects_dialog.dart`, `lib/features/editor/hgl_archive_browser_dialog.dart`, `lib/core/archive/hgl_archive_client.dart`):**
  * Added optional `ZemEffectDatabase? zemDatabase` parameters to `CustomEffectsDialog`, `HglArchiveBrowserDialog`, and `HglArchiveClient` (falling back to `EffectCatalogRegistry.zemDatabase` or asynchronous `ZemEffectDatabase.loadFromAsset()`, degrading gracefully when assets are unavailable in minimal test harnesses).
  * Passed the active `ZemEffectDatabase` through from `CustomEffectsDialog` to `HglArchiveBrowserDialog` and `DeviceConnectionController.installEffectOnPedal(...)` alongside the live `Zd2RemapPlan` and `allowIncompatibleOverride` flag.
- [x] **Shared ZEM Compatibility Pill & Transparent Binary Patch Preview Dialog (`lib/features/editor/zem_compatibility_ui.dart`, `lib/features/editor/custom_effects_dialog.dart`, `lib/core/zd2/zd2_header_patcher.dart`):**
  * Added color-coded `ZemCompatibilityBadge` (`Stock (✔)`, `Compatible (c)`, `Likely Compatible (pc)`, `0xC Header Patch (rc)`, `Likely 0xC Patch (prc)`, `Incompatible (n)`, `Uncataloged`) with human-readable explanations and ZEM priority weights (`0..255`).
  * Built unified `showZd2InstallConfirmationDialog` backed by live `Zd2HeaderPatcher.planRemap(...)` previewing `0x0C` target mask patches (e.g., `0x07000000 → 0x90000000`), ZEM `Types ZD2` `0x5F` category remapping, and `0x60` Effect ID mode (`Original (O)` vs `Alternative (A)`) with collision auto-resolution (`O → A`) callouts and a live `O`/`A` override selector control.
  * Implemented the ZEM `n` / priority `255` guardrail displaying a prominent red warning banner and disabling **Install to Pedal** until the explicit *"Install anyway (marked incompatible in ZEM database)"* confirmation checkbox is checked.
- [x] **Offline ZEM Enrichment, Compatibility Filter & Direct Install in `HglArchiveBrowserDialog` & `HglArchiveClient` (`lib/core/archive/hgl_archive_client.dart`, `lib/features/editor/hgl_archive_browser_dialog.dart`):**
  * Wired `ZemEffectDatabase.resolvePreDownload(...)` (`HglArchiveTarget` + `<STEM>.ZD2` + `entry.effectId`) into offline metadata resolution (`resolveLocalMetadata`, `fetchCatalog`, `enrichCatalogWithZem`) to populate canonical ZEM effect names, `Types ZD2` categories, and descriptions with zero extra HTTP calls while preserving cached `TXE1` descriptions and prioritizing exact ZEM filename matches over cross-family ID fallbacks.
  * Added compact per-row ZEM compatibility badges (`✔`, `c`, `pc`, `rc`, `prc`, `n`), a subtle *"Hide incompatible (n)"* `FilterChip` (off by default) to filter out incompatible variants like `*88.ZD2`, and direct pedal **Install** actions from `HglArchiveBrowserDialog` sharing the exact same `Zd2RemapPlan` and incompatibility guardrail.
- [x] **Automated Verification:**
  * Added 5 new widget tests across `test/features/editor/custom_effects_ui_test.dart` and `test/features/editor/hgl_archive_browser_dialog_test.dart` covering `rc` badge + `0x0C`/`0x5F`/`0x60` patch preview & `O`/`A` toggle, live `FLST_SEQ.ZT2` `O → A` collision auto-resolution, `n` / priority `255` override guardrail, offline ZEM badge/metadata enrichment with zero extra HTTP + `TXE1` preservation + *"Hide incompatible (n)"* filtering, and direct pedal installation from `HglArchiveBrowserDialog`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **683 passing tests** (0 failures).

### 🟢 `v1.6.0` Phase 3A — ZEM-Powered `.ZD2` In-Memory Binary Remapper, `ZoomOnboardEffectManager` Wiring & `alt. index` Reverse-Lookup
*Status:* **Completed** *(Zero external `pub.dev` dependencies; zero dialog UI changes — UI integration is Phase 3B; local `.ZD2` files never mutated on disk)*
- [x] **ZEM-Powered `.ZD2` Header Planner & In-Memory Patcher (`lib/core/zd2/zd2_header_patcher.dart`, `lib/core/zd2/zd2_category_remapper.dart`, `lib/core/zd2/zd2_parser.dart`):**
  * Added immutable `Zd2RemapPlan`, `Zd2PatchResult`, and `Zd2HeaderPatcher` combining `ParsedZd2Effect`, optional `ZemEffectDatabase` + `ZemPedalTarget`, live `FlstSeqDocument` entries, and explicit caller overrides (`forceOriginalIndex` / `forceAlternativeIndex` / `remapCategory` / `patchTargetMask`) while keeping all existing `Zd2CategoryRemapper` public APIs 100% backwards-compatible.
  * Exposed ZEM compatibility flags (`✔`, `c`, `pc`, `rc`, `prc`, `n`, `unknown`) and numeric priority (`0..255`, treating `255` as unavailable on the target pedal).
  * Implemented in-memory offset `0x0C` (`targetMask`) patching for `rc`/`prc` and non-MS+ cross-pedal installs (`0x90000000` big-endian `[0x90, 0x00, 0x00, 0x00]` / `0x00000090` LE, or `0xA0000000` / `0x000000A0` LE when ZEM specifies an `0xA0000000` sibling variant for the target pedal), verified with `Zd2Parser.parse()` recognizing both `0x00000090` and `0x000000A0` as `DeviceGeneration.zoomMsPlus`.
  * Implemented offset `0x60` (`intEffectId`) `O` vs `A` selection defaulting to `ZemEffectVariant.indexSelectionFor(targetPedal)` with automatic `FLST_SEQ.ZT2` collision resolution (`O` -> `A` when `altIndex` is free, flagging `collisionResolvedWithAltIndex = true`, and reporting unresolved collision when both `O` and `A` are occupied).
  * Resolved offset `0x5F` (`groupByte`) from `ZemEffectDatabase.resolveGroupByte(variant.typeInDevice, targetPedal)` first (e.g., `PITCH SHIFT` -> `0x07` on `MS-60B+` vs `0x06` on `MS-50G+`/`MS-70CDR+`) with fallback to semantic category mapping for uncataloged/homebrew `.ZD2` files.
  * Recomputed inverted IEEE 802.3 CRC32 over `0x0C..payloadEnd` (preserving both `0x0C..EOF-16` trailer and `0x0C..EOF` trailer-less ranges) and verified every patched buffer via `Zd2Parser.parse()`.
- [x] **Transactional `ZoomOnboardEffectManager` & Controller Wiring (`lib/protocols/zoom_onboard_effect_manager.dart`, `lib/features/connection/device_connection_controller.dart`):**
  * Extended `installEffect(...)` and `DeviceConnectionController.installEffectOnPedal(...)` with optional `ZemEffectDatabase?`, `Zd2RemapPlan?`, and `bool allowIncompatibleOverride = false`, plus extended `ZoomEffectInstallResult` with post-patch `0x0C`/`0x5F`/`0x60` and collision-resolution metadata.
  * Added `ZoomEffectSafetyErrorCode.incompatibleEffect` rejecting ZEM `n` / priority `255` variants before any MIDI traffic unless `allowIncompatibleOverride` is explicitly `true`.
  * Reconciled `Zd2RemapPlan` against live `FLST_SEQ.ZT2` inside the write session, uploaded the in-memory patched `.ZD2` without mutating caller bytes, and registered the effective post-patch `intEffectId` and `groupByte` in `FLST_SEQ.ZT2`.
- [x] **`alt. index` (`A`) Reverse-Lookup in `EffectCatalogRegistry` & `PatchEffectCompatibility` (`lib/protocols/catalogs/effect_catalog.dart`, `lib/core/compatibility/patch_effect_compatibility.dart`, `lib/main.dart`):**
  * Added `EffectCatalogRegistry.setZemEffectDatabase`, `lookupZemVariantByAltIndex`, and `resolveAltIndexDefinition` resolving ZEM `alt. index` (`A`, e.g. `0x01FE0011` for `Comp` on `MS-60B+`) back to its canonical `EffectDefinition` (preserving the queried `alt. index` as `effectId` so patch slots, PTCF decode/encode, parameter editors, and Effect Palette routing work seamlessly without leaking into Line 6).
  * Updated `PatchEffectCompatibility.analyze` (plus `findInstalledAltIndexFor`) to recognize installed `alt. index` effects and resolve missing `alt. index` slots to canonical names, parameter schemas, and model provenance labels.
- [x] **Automated Verification:**
  * Added 15 new unit tests across `test/core/zd2/zd2_header_patcher_test.dart`, `test/protocols/zoom_onboard_effect_manager_test.dart`, `test/protocols/catalogs/four_tier_resolution_test.dart`, and `test/core/compatibility/patch_effect_compatibility_test.dart`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **678 passing tests** (0 failures).

### 🟢 `v1.6.0` Phase 2 — Offline ZEM Effects `.ZD2` Database Ingestion & `ZemEffectDatabase` Lookup Service
*Status:* **Completed** *(Zero external `pub.dev` dependencies; Python 3 stdlib-only importer)*
- [x] **Zero-Dependency Python 3 Importer (`tool/import_zem_zd2.py`, `.gitignore`):**
  * Parsed all four `.ZD2` worksheets (`Effects ZD2`, `Effects ZD2 - priority`, `Effects ZD2 - index selection`, `Types ZD2`) directly from `tool/input/zem_effects.xlsx` using only Python 3 standard library modules (`zipfile`, `xml.etree.ElementTree`, `json`, `argparse`, `pathlib`, `re`).
  * Forward-filled blank `№` cells across grouped multi-variant rows, joined all 870 rows across the three effect sheets with 0 unmatched rows and 0 fallback hits, normalized 201 upstream `'pprc'` typos to `'prc'`, ignored `tool/input/` in `.gitignore`, and generated `assets/data/zem_effects_zd2.json` (870 variants + 22 device type mappings, `731.6 KiB`).
- [x] **Bundled Asset Registration & Strongly Typed `ZemEffectDatabase` (`pubspec.yaml`, `lib/core/zd2/zem_effect_database.dart`):**
  * Registered `assets/data/zem_effects_zd2.json` under `flutter: assets:` in `pubspec.yaml`.
  * Implemented `ZemPedalTarget` (with `fromDeviceFamily` and `fromHglTarget`), `ZemCompatibilityFlag` (`isInstallable`, `requires0xCPatch`, `isLikelyOnly`, `label`, `explanation`), `ZemIndexChoice`, `ZemEffectVariant` (including `targetMaskLe` byte-swap helper and `recommendedEffectIdFor`), `ZemTypeMapping`, and `ZemEffectDatabase` (`fromJsonString` + `loadFromAsset`).
  * Built O(1) lookup indexes (`byFileAndIndex`, `byIndex`, `byAltIndex`, `byFile`, `byZemNo`, `byTypeInDevice`) with `resolveVariant`, `resolvePreDownload`, and `resolveGroupByte`.
- [x] **Verified Raw `0x0C..0x10` Header Layout Across Real `.ZD2` Binaries:**
  * Confirmed across 152 real `.ZD2` files in `~/zoom_effects/` and `Zd2Parser` that ZEM's `0xC index` (`0x07000000`, `0x08000000`, `0x90000000`, `0xA0000000`) is written in raw file-order (big-endian) notation matching raw bytes `07 00 00 00` / `08 00 00 00` / `90 00 00 00` / `A0 00 00 00` (`uint32le` `targetMask` `0x00000007` / `0x00000008` / `0x00000090` / `0x000000A0`).
- [x] **Automated Verification:**
  * Added 12 unit tests in `test/core/zd2/zem_effect_database_test.dart` covering bundled JSON parsing, multi-variant disambiguation (`Comp` v1.40 vs v1.10, all 4 `OptComp` variants including `OPTCMP88.ZD2`), per-pedal `O` vs `A` index selection, `Types ZD2` group byte resolution (`PITCH SHIFT` -> `0x07` on `MS-60B+` vs `0x06` on `MS-50G+`/`MS-70CDR+`), reverse `altIndex` lookup, `255` priority unavailability, and pre-download stem resolution.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **663 passing tests** (0 failures).

### 🟢 Documentation & Attribution Update (`THIRD_PARTY_NOTICES.md`, `README.md`, `AboutDiagnosticsDialog`)
*Status:* **Completed** *(Zero external `pub.dev` dependencies)*
- [x] **Reference Audit (`tool/reference/`, `lib/catalog/`):** Audited headers and comments; documented the `mungewell/zoom-zt2` attribution comment in `tool/reference/zoom-effect-ids-ms60bp.js`.
- [x] **Created `THIRD_PARTY_NOTICES.md`:** Documented upstream community projects (`zoom-zt2`, Zoom MultiStomp Studio, Symbiosis, Zoom Effect Manager, StompHacks, original Signal Chain, Line 6 Bass POD Pro docs), Flutter & Dart SDK (BSD-3-Clause) attribution, and Zoom Corporation / Yamaha Guitar Group (Line 6) trademark & non-affiliation disclaimers.
- [x] **Updated `README.md` & `lib/features/about/about_diagnostics_dialog.dart`:** Added **Acknowledgments & Third-Party Notices** and trademark disclaimer to `README.md` linking to `THIRD_PARTY_NOTICES.md`, and added concise acknowledgments, trademark disclaimer, and a **View Open-Source Licenses** button (`showLicensePage`) to `AboutDiagnosticsDialog`.
- [x] **Automated Verification:**
  * Added widget test in `test/features/about/about_diagnostics_dialog_test.dart` verifying acknowledgments, trademark disclaimer, and `LicensePage` navigation.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **651 passing tests** (0 failures).

---

### 🟢 Release `v1.5.0` (`1.5.0+6`) — Direct Zoom Handy Guitar Lab Archive Browser, Auto `.ZD2` + `.ZIC` Pairing & Human-Readable Metadata Resolution
*Status:* **Release Ready** *(Bumped `pubspec.yaml`, `AppInfo.version`, packaging metadata, `README.md`, and `fastlane/metadata/android/en-US/changelogs/6.txt` to `1.5.0+6`; zero external `pub.dev` dependencies)*
- [x] **Pure-Dart Zoom Handy Guitar Lab Archive Client (`lib/core/archive/`):** Resilient `HGL_AllZDL.lst` lenient JSON & CSV/TSV catalog parser and pure `dart:io` archive downloader supporting **`MS-60B+`**, **`MS-50G+`**, **`MS-70CDR+`**, **`MS-200D+`**, and **`MS-80IR+`** with case-insensitive `ZDLF/` and `EffectIcon/ZIC/` `.zip`/`.ZIP` HTTP `404` fallback.
- [x] **In-App `Browse Zoom Archive` Workflow (`lib/features/editor/hgl_archive_browser_dialog.dart`, `custom_effects_dialog.dart`):** Searchable, status-filterable (`All`, `Available`, `Cached`) archive browser with automatic `.ZD2` + `.ZIC` companion icon pairing (`ZIC Paired` / `No ZIC`), single-click and multi-select **Download Selected (N)** batch downloads, `MS-80IR+` `.ZIR` helper guidance, and immediate Local Library + `EffectCatalogRegistry` refresh.
- [x] **Local-First & On-Demand Human-Readable Metadata (`lib/core/archive/hgl_metadata_cache.json`, `lib/core/zd2/zd2_parser.dart`):** Zero-HTTP offline display-name resolution via 32-bit `effectId` lookup across built-in MS+ catalogs and local `.ZD2` binaries (rejecting stem-identical `0x64` codes and `"CMN 0"` placeholders), paired with throttled on-demand **Fetch Full Names** / **Refresh Names** `.ZD2` + `TXE1` description caching in `hgl_metadata_cache.json`.
- [x] **Android CI Maven Central Mirror & Gradle Caching (`.github/gradle/maven-mirror.init.gradle.kts`, `android/settings.gradle.kts`, `android/build.gradle.kts`, `.github/workflows/release.yml`):** Eliminates `HTTP 429 Too Many Requests` from `repo.maven.apache.org` during GitHub Actions Android release builds (including Flutter's `:gradle` included build) via Google's Maven Central mirror and `actions/cache@v4` Gradle caching.

---

### 🟢 `v1.5.0` CI Build Fix — Route Maven Central Through Google's Mirror in Android CI Builds
*Status:* **Completed** *(Zero external `pub.dev` dependencies)*
- [x] **Global Gradle Mirror Init Script (`.github/gradle/maven-mirror.init.gradle.kts`):**
  * Rewrites any `MavenArtifactRepository` pointing to `https://repo.maven.apache.org/maven2` or `https://repo1.maven.org/maven2` to `https://maven-central.storage-download.googleapis.com/maven2/`.
  * Prepends `maven { url = uri("https://maven-central.storage-download.googleapis.com/maven2/") }` ahead of `gradlePluginPortal()` across `beforeSettings` / `settingsEvaluated` (`pluginManagement.repositories` & `dependencyResolutionManagement.repositories`) and `allprojects` (`buildscript.repositories` & `repositories`, respecting `FAIL_ON_PROJECT_REPOS` in Flutter's `:gradle` included build as well as `:app`).
- [x] **Project Gradle Repository Order (`android/settings.gradle.kts`, `android/build.gradle.kts`):**
  * Added `maven { url = uri("https://maven-central.storage-download.googleapis.com/maven2/") }` ahead of `mavenCentral()` and `gradlePluginPortal()`.
- [x] **GitHub Actions Android Build Hardening (`.github/workflows/release.yml`):**
  * Installed `.github/gradle/maven-mirror.init.gradle.kts` into `~/.gradle/init.d/` before running Flutter/Gradle build commands in `build-android`.
  * Added `actions/cache@v4` for `~/.gradle/caches` and `~/.gradle/wrapper` keyed on `android/**/*.gradle*` and `android/gradle/wrapper/gradle-wrapper.properties`.
- [x] **Automated Verification:**
  * Added packaging & CI configuration assertions in `test/packaging_config_test.dart`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **650 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2.5 — Resolve Human-Readable Effect Names via 32-Bit `effectId` Lookup
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:convert` + `dart:io` only)*
- [x] **32-Bit `effectId` Parsing & Built-In MS+ Catalog Indexing (`lib/core/archive/hgl_catalog.dart`, `lib/core/archive/hgl_archive_client.dart`):**
  * Extended `HglCatalogEntry` with optional 32-bit `effectId` (and `formattedEffectId`) parsed from `HGL_AllZDL.lst` JSON (`effectId`, `fxid`, `zdlId`, `dspId`, `id`, or hex object keys) and CSV/TSV catalogs, rejecting stem-identical display names.
  * Indexed all built-in MS+ catalogs (`ZoomMsPlusCatalog` / `EffectCatalogRegistry` covering `zoom_ms200d_plus_catalog_data.dart`, `zoom_ms60b_plus_catalog_data.dart`, `zoom_ms50g_plus_catalog_data.dart`, and `zoom_ms70cdr_plus_catalog_data.dart`) by `(DeviceFamily, effectId)` as well as a cross-family `effectId` fallback map.
  * Wired 32-bit `effectId` lookup into `resolveLocalMetadata`, `downloadEffect`, and `fetchMissingMetadata` (checking `entry.effectId` and `.ZD2` offset `0x60` `parsedZd2.intEffectId` against `HglArchiveTarget.deviceFamily` first, then across all MS+ catalogs), immediately populating full human-readable catalog titles with zero `.ZIP` HTTP requests while preserving `TXE1` descriptions.
- [x] **Stem-Identical `0x64` Internal Code Fallback Guards (`lib/core/zd2/zd2_parser.dart`, `lib/core/archive/hgl_metadata_cache.dart`, `lib/core/archive/hgl_archive_client.dart`, `lib/features/editor/hgl_archive_browser_dialog.dart`):**
  * Updated `Zd2Parser` (`extractStem`, `isStemIdenticalName`, `ParsedZd2Effect.isStemFallbackName` / `hasDistinctFullName`) to treat header `0x64` codes equal to the uppercase filename stem (e.g., `"COESC5G1"` for `COESC5G1.ZD2`) as an internal code fallback (`hasResolvedName == false`) while preferring distinct `NAME` chunks and 32-bit `effectId` built-in catalog names.
  * Guarded `HglArchiveClient.applyMetadataToEntry`, `fetchMissingMetadata`, `downloadEffect`, and `HglMetadataCache` (`load()`, `put()`, `inMemory()`) so stem-identical strings are never persisted as `displayName` in `hgl_metadata_cache.json` (storing `description` alone when available), never overwrite a human-readable `displayName` (including during `forceRefresh`), and are automatically stripped/evicted and re-saved cleanly on cache load.
- [x] **Automated Verification:**
  * Added unit & widget tests across `test/core/zd2/zd2_parser_test.dart`, `test/core/archive/hgl_catalog_test.dart`, `test/core/archive/hgl_metadata_cache_test.dart`, `test/core/archive/hgl_archive_client_test.dart`, and `test/features/editor/hgl_archive_browser_dialog_test.dart` verifying MS-200D+ `0x1000100`/`0x1000110`/`0x1000120` immediate resolution with zero `.ZIP` HTTP calls, preservation of human-readable catalog names alongside `TXE1` descriptions on download and **Fetch Full Names** / **Refresh Names**, device-family priority over cross-family fallback, and automatic eviction/upgrade of stem-identical `hgl_metadata_cache.json` entries.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **650 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2.4 — Fix `"CMN 0"` Effect Names on MS-200D+ & On-Demand Name Refresh
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:convert` + `dart:io` only)*
- [x] **Strict `.ZD2` Header `0x64` Title & `TXE1` Description Parsing (`lib/core/zd2/zd2_parser.dart`):**
  * Removed effect name and description extraction from `PRME` / `PRMJ` parameter UI chunks and `INFO` text fallback (keeping `PRME` strictly for parameter descriptors and `INFO` strictly for binary DSP load).
  * Read the effect title from the 11-byte padded CString at `.ZD2` header offset `0x64` and the English description strictly from `TXE1`, stopping at the first `0x00` NUL byte (ignoring trailing build-tool garbage) and trimming whitespace.
  * Added `Zd2Parser.isPlaceholderEffectName` rejecting `^CMN\s*\d+$` (case-insensitive) placeholder labels from ever being returned as `fullName` or `displayName`.
- [x] **Automatic Stale `"CMN 0"` Cache Eviction, Built-In `MS-200D+` Lookup & `forceRefresh` (`lib/core/archive/hgl_metadata_cache.dart`, `lib/core/archive/hgl_archive_client.dart`):**
  * Updated `HglMetadataCache` to ignore and strip any entry whose `displayName` matches `^CMN\s*\d+$` (case-insensitive) on `load()` and `put()`, immediately re-saving the cleaned `hgl_metadata_cache.json` when stale entries are evicted so affected stems return to unresolved state.
  * Ensured `HglArchiveClient.resolveLocalMetadata` indexes Signal Chain's built-in `MS-200D+` catalog (`lib/catalog/zoom_ms200d_plus_catalog_data.dart` / `EffectCatalogRegistry`) with Zoom 8.3 stem suffix matching (`_BST`/`_DRV`/`_OD`/`_DST`/`_FZ`) so known `MS-200D+` stems resolve locally with zero network requests.
  * Added `forceRefresh` (`{bool forceRefresh = false}`) to `HglArchiveClient.fetchMissingMetadata` (and `overwrite` support on `HglMetadataCache.put` / `applyMetadataToEntry`) to re-fetch and overwrite `.ZD2` `displayName` and `description` entries for all catalog items on demand.
- [x] **Always-Accessible Refresh Names Action in Archive Browser UI (`lib/features/editor/hgl_archive_browser_dialog.dart`):**
  * Kept the toolbar action (`hgl_fetch_metadata_button`) visible as **Fetch Full Names** (`forceRefresh: false`) when unresolved entries exist and transitioned it to an enabled **Refresh Names** (`forceRefresh: true`) button once all active-model entries have cached names.
- [x] **Automated Verification:**
  * Updated and expanded unit & widget tests across `test/core/zd2/zd2_parser_test.dart`, `test/core/archive/hgl_metadata_cache_test.dart`, `test/core/archive/hgl_archive_client_test.dart`, and `test/features/editor/hgl_archive_browser_dialog_test.dart` covering `0x64` + `TXE1` NUL-terminated parsing with `"CMN 0"` in `PRME`/`PRMJ`, automatic `"CMN 0"` eviction and rewrite on load, built-in `MS-200D+` local lookup, and **Fetch Full Names** -> **Refresh Names** (`forceRefresh: true`) UI flow.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **643 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2.3 — Full `.ZD2` Display Names & Descriptions in HGL Archive Browser
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:convert` + `dart:io` only; zero proprietary Zoom files bundled)*
- [x] **Local Metadata Cache & Instant Local-First Resolution (`lib/core/archive/hgl_metadata_cache.dart`, `lib/core/storage/app_storage_paths.dart`, `lib/core/zd2/zd2_parser.dart`, `lib/core/archive/hgl_archive_client.dart`):**
  * Added zero-dependency `HglEffectMetadata` and `HglMetadataCache` storing per-model resolved `displayName` and `description` atomically in `<appStorageDir>/hgl_metadata_cache.json` keyed by `<modelDir>/<STEM>`, ignoring missing, empty, or corrupt cache files gracefully.
  * Extended `Zd2Parser.parse` / `ParsedZd2Effect` to extract full effect names from `NAME` chunks and `PRME` effect metadata (`displayName` / `fullName` / `hasResolvedName`) as well as descriptions from `TXE1`, printable text `INFO`, and `PRME` chunks while preserving binary `INFO` DSP load parsing.
  * Wired automatic local-first metadata population (`resolveLocalMetadata`) on `HglArchiveClient.fetchCatalog` with zero extra HTTP calls — checking `hgl_metadata_cache.json`, local custom-effects `.ZD2` binaries (`Zd2Parser.parse`), and built-in `EffectCatalogRegistry` entries — and updated/persisted cache entries whenever effects are downloaded via `downloadEffect`.
  * Added throttled `HglArchiveClient.fetchMissingMetadata(target, entries, {concurrency = 4, onProgress})` fetching `ZDLF/<STEM>.ZIP` (with `.zip`/`.ZIP` HTTP `404` fallback) strictly for unresolved stems, extracting `.ZD2` in memory via `SimpleZipReader` + `Zd2Parser` without writing `.ZD2` files into the custom-effects library, and persisting `hgl_metadata_cache.json`.
- [x] **Archive Browser UI Enrichment & Fetch Full Names Toolbar (`lib/features/editor/hgl_archive_browser_dialog.dart`, `lib/core/archive/hgl_catalog.dart`):**
  * Displayed resolved full `displayName` prominently alongside a monospace `<STEM>` badge (`hgl_stem_badge_<STEM>`) and subtle description subtitle (`hgl_entry_description_<STEM>`), and extended live search filtering across `displayName`, `stem`, and `description`.
  * Added the **Fetch Full Names** (`hgl_fetch_metadata_button`) toolbar action when any active-model catalog entries lack cached full names, surfacing live progress (`Fetching names X of N...`) via `hgl_metadata_progress_banner` and disabling cleanly once all entries are resolved.
- [x] **Automated Verification:**
  * Added unit & widget tests across `test/core/archive/hgl_metadata_cache_test.dart`, `test/core/archive/hgl_archive_client_test.dart`, `test/core/zd2/zd2_parser_test.dart`, and `test/features/editor/hgl_archive_browser_dialog_test.dart` covering `hgl_metadata_cache.json` persistence & corruption tolerance, zero-HTTP local `.ZD2` / `EffectCatalogRegistry` resolution, throttled `fetchMissingMetadata` (including `.zip`/`.ZIP` `404` fallback and verifying uncached `.ZD2` files are never added to `CustomEffectRepository`), search by resolved full name/description, and live UI progress + clean button disablement.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **640 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2.2 — Lenient JSON `HGL_AllZDL.lst` Parser & `ZDLF/` Case-Insensitive Archive Fallback
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:convert` + `dart:io` only)*
- [x] **Quote-Aware Lenient JSON Preprocessor & Fallback Scanner (`lib/core/archive/hgl_catalog.dart`):**
  * Stripped leading UTF-8 BOM (`\uFEFF`), trailing NUL bytes (`\u0000`), and outer whitespace before inspecting `HGL_AllZDL.lst` payloads (including JSON starting after leading comments).
  * Added `HglCatalogParser.sanitizeLenientJson` quote-aware scanner preserving `"..."` string literals untouched while removing `//` and `/* */` comments outside strings, stripping trailing commas before `}` and `]` outside strings, and escaping raw unescaped `\t`, `\r`, and `\n` control characters inside string values before `jsonDecode`.
  * Added secondary `{ ... }` object-block scanner fallback when `jsonDecode` still throws `FormatException`, extracting complete effect object blocks (`fileName`/`filename`/`zipFileName`/`zip`/`file`/`url` + sibling metadata) and throwing `HglArchiveException(HglArchiveErrorKind.invalidCatalog, ...)` with `FormatException.offset` and a short sanitized snippet only when zero entries can be extracted.
  * Preserved optional `sourceUrl` on `HglCatalogEntry` and added case-preserving `HglArchiveTarget.zd2ZipUriForFileName` / `zd2ZipLowerUri` helpers.
- [x] **Case-Insensitive `.zip` / `.ZIP` `ZDLF/` Fallback & Malformed-UTF-8 Tolerance (`lib/core/archive/hgl_archive_client.dart`):**
  * Updated `HglArchiveClient.downloadEffect` to prefer `entry.sourceUrl` (when matching the configured archive host/base path) or `entry.zipFileName` under `ZDLF/`, and automatically retry opposite `.zip` <-> `.ZIP` casing on HTTP `404` (mirroring `EffectIcon/ZIC/`).
  * Verified catalog response decoding via `utf8.decode(bytes, allowMalformed: true)` tolerates stray non-UTF-8 bytes in metadata fields.
- [x] **Automated Verification:**
  * Added unit tests in `test/core/archive/hgl_catalog_test.dart` and `test/core/archive/hgl_archive_client_test.dart` covering trailing commas before `}`/`]`, `//` and `/* */` comments, raw string control characters, trailing `\u0000` bytes, secondary `{ ... }` fallback, diagnostic offset/snippet error messages on corrupt JSON, non-UTF-8 metadata bytes, and `ZDLF/` `.zip` <-> `.ZIP` HTTP `404` fallback + same-host `sourceUrl` handling.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **631 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2.1 — Live `HGL_AllZDL.lst` JSON Parsing & Pedal Preset Targets Fix
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:convert` + `dart:io` only)*
- [x] **JSON `HGL_AllZDL.lst` Catalog Parser (`lib/core/archive/hgl_catalog.dart`, `lib/core/archive/hgl_archive_client.dart`):**
  * Updated `HglCatalogParser.parseLines` to detect JSON payloads (`{` or `[` after BOM/whitespace trimming), decode via `dart:convert` (`jsonDecode`), and recursively traverse nested maps/lists to extract effect objects.
  * Matched effect file keys (`fileName`, `filename`, `zipFileName`, `zip`, `file`, `url`) whose basename ends with `.zip` or `.zd2` (case-insensitive) across bare filenames and full `zoom.co.jp` URLs, extracting clean stems, preserving archive zip filenames, deduplicating case-insensitively, ignoring `.zir` / non-archive files, and populating sibling metadata (`name`/`title`/`displayName`, `version`, `category`/`group`/`type`).
  * Added `HglArchiveErrorKind.invalidCatalog` and threw descriptive `HglArchiveException` on malformed JSON instead of falling through to the plain-text / CSV / TSV line parser (retained strictly for non-JSON inputs).
- [x] **Refined Pedal Archive Presets & `MS-80IR+` Note (`lib/core/archive/hgl_catalog.dart`, `lib/features/editor/hgl_archive_browser_dialog.dart`):**
  * Removed `MS-90LP+` (`HGL_for_MS90LP_Plus`) since the dedicated looper does not host swappable `.ZD2` stompbox effects.
  * Added `MS-200D+` (`HGL_for_MS200D_Plus`, linked to `DeviceFamily.zoomMs200dPlus`) alongside `MS-60B+`, `MS-50G+`, `MS-70CDR+`, and `MS-80IR+`.
  * Added a subtle info banner (`hgl_ms80ir_helper_note`) in `HglArchiveBrowserDialog` when `MS-80IR+` is selected clarifying that amp/cab models require `.ZIR` files (not yet supported) while its delays, reverbs, and EQs work as standard `.ZD2` effects.
- [x] **Automated Verification:**
  * Updated `test/core/archive/hgl_catalog_test.dart`, `test/core/archive/hgl_archive_client_test.dart`, and `test/features/editor/hgl_archive_browser_dialog_test.dart` with realistic Zoom JSON fixtures (`modelId`, `modelName`, nested effect arrays, full URLs), malformed-JSON `invalidCatalog` error handling & Retry recovery, `MS-200D+` support, `MS-80IR+` helper note, and `MS-90LP+` removal.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **627 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 2 — Zoom Handy Guitar Lab Archive Browser UI
*Status:* **Completed** *(Zero external `pub.dev` packages — Flutter SDK + `dart:io` only)*
- [x] **Entry Point & Offline-Testable Dialog Integration (`lib/features/editor/hgl_archive_browser_dialog.dart`, `lib/features/editor/custom_effects_dialog.dart`):**
  * Added **Browse Zoom Archive** (`custom_effects_browse_archive_button`) alongside the existing Local Library import controls in `CustomEffectsDialog`.
  * Wired injectable `HglArchiveClient` and `CustomEffectRepository` overrides across both `CustomEffectsDialog` and `HglArchiveBrowserDialog` for 100% offline deterministic widget testing without live network calls.
- [x] **Pedal Model Selector, Search, Filters & Error Recovery:**
  * Added selectable pedal archive presets covering all 5 `HglArchiveTarget` endpoints (`MS-60B+`, `MS-50G+`, `MS-70CDR+`, `MS-80IR+`, `MS-90LP+`), automatically defaulting to the connected pedal family when matched or `MS-60B+` otherwise.
  * Added instant case-insensitive search across `stem` and `displayName`, cache status filter chips (`All`, `Available`, `Cached`), manual catalog refresh (`hgl_refresh_catalog_button`), and loading + retryable error states for `HglArchiveException` (`networkUnreachable`, `httpError`, etc.).
- [x] **Cache/Icon Badges, Single Download & Multi-Select Batch Download:**
  * Surfaced per-entry local cache badges (`Cached` vs `Available` via `HglArchiveClient.getCachedEffectStatus` / `getCachedStems`) and companion icon pairing indicators (`ZIC Paired` vs `No ZIC`).
  * Implemented one-click **Download** / **Re-download** with per-row progress spinners plus multi-select checkboxes and **Download Selected (N)** sequential batch downloading (`Downloading X of N...`), isolating per-item errors without aborting remaining downloads.
  * Registered downloaded `.ZD2` definitions into `EffectCatalogRegistry` and triggered immediate `CustomEffectsDialog` refresh (`onEffectsDownloaded` + post-dialog reload) so newly cached `.ZD2` + `.ZIC` pairs appear right away in the local custom-effects library.
- [x] **Automated Verification:**
  * Added 6 widget tests in `test/features/editor/hgl_archive_browser_dialog_test.dart` covering model defaults & switching, search & status filtering, `Cached`/`ZIC Paired`/`No ZIC`/`Available` badges, single download with spinner & temp-dir persistence, multi-select batch download with partial error recovery, `networkUnreachable`/`httpError` retry, and parent `CustomEffectsDialog` refresh.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **623 passing tests** (0 failures).

---

### 🟢 `v1.5.0` Milestone 1 — Pure-Dart Zoom Handy Guitar Lab Archive Client
*Status:* **Completed** *(Zero external `pub.dev` packages — `dart:io` only; zero proprietary Zoom binaries bundled)*
- [x] **Supported Archive Endpoints & Resilient `HGL_AllZDL.lst` Parser (`lib/core/archive/hgl_catalog.dart`):**
  * Defined `HglArchiveTarget` presets for `MS-60B+` (`HGL_for_MS60B_Plus`), `MS-50G+` (`HGL_for_MS50G_Plus`), `MS-70CDR+` (`HGL_for_MS70CDR_Plus`), `MS-80IR+` (`HGL_for_MS80IR_Plus`), and `MS-90LP+` (`HGL_for_MS90LP_Plus`) under `https://www.zoom.co.jp/archive/GUITAR_LAB/` with injectable base URL normalization and path-traversal guards.
  * Implemented `HglCatalogParser` parsing plain `<STEM>.ZIP` lines, CSV/TSV delimited rows (optional `category`/`version`/`displayName`, RFC-4180 quoted values, optional header rows, and unknown trailing columns preserved safely in `extraColumns`), BOMs, CRLF/CR/LF endings, blank lines, and `#`/`//` comments with case-insensitive stem deduplication.
- [x] **Pure-Dart Archive Downloader, `.ZIC` Case-Insensitive Probe & Local Auto-Pairing (`lib/core/archive/hgl_archive_client.dart`, `lib/core/storage/app_storage_paths.dart`):**
  * Implemented injectable `HglHttpTransport` + `DartIoHglHttpTransport` (`dart:io` `HttpClient` with configurable connection/request timeouts, response size cap, and structured `HglArchiveException` kinds: `networkUnreachable`, `httpError`, `corruptZip`, `invalidZd2`, `storageError`).
  * Implemented `HglArchiveClient.fetchCatalog`, `downloadEffect`/`downloadEffectByStem`: downloads `<MODEL_DIR>/ZDLF/<STEM>.ZIP`, extracts `<STEM>.ZD2` via `SimpleZipReader`, validates via `Zd2Parser` before writing anything to disk, probes `<MODEL_DIR>/EffectIcon/ZIC/<STEM>.zip` first with automatic HTTP `404` fallback to `<STEM>.ZIP` (treating `404` on both as a non-fatal missing icon), and persists auto-paired `<STEM>.ZD2` + `<STEM>.ZIC` into `CustomEffectRepository` (`FileSystemCustomEffectRepository` matching manual import paths on Linux XDG, Windows `APPDATA`, macOS, and Android `context.filesDir` via `AppStoragePaths.forPlatform`).
  * Exposed `getCachedStems`, `isStemCached`, and `getCachedEffectStatus` helpers to query locally cached stems and `.ZD2`/`.ZIC` availability.
- [x] **Automated Verification:**
  * Added 19 unit tests across `test/core/archive/hgl_catalog_test.dart` and `test/core/archive/hgl_archive_client_test.dart` covering catalog parsing variants, `.zip` -> `.ZIP` 404 fallback, missing-icon tolerance, corrupt ZIP/ZD2 rejection, temp-dir filesystem auto-pairing, platform storage paths, and live loopback `DartIoHglHttpTransport`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **617 passing tests** (0 failures).

---

### 🟢 Release `v1.4.0` (`1.4.0+5`) — Hardware-Verified Onboard Zoom `.ZD2` & `.ZIC` Effect Management
*Status:* **Completed & Released** *(Bumped `pubspec.yaml`, `AppInfo.version`, packaging metadata, `README.md`, and `fastlane/metadata/android/en-US/changelogs/5.txt` to `1.4.0+5`)*
- [x] **Hardware-Verified MS-60B+ Round-Trip:** Verified onboard `.ZD2` + companion `.ZIC` icon installation, byte-for-byte read-back verification, automatic device-prefixed local backups (`backups/flst_seq/`, `backups/zd2/`, `backups/zic/`), `FLST_SEQ.ZT2` rollback/restore, and clean removal on a physical Zoom MS-60B+.
- [x] **Companion `.ZIC` Icon & `.ZIP` Archive Support:** Pure-Dart `.ZIP` reader (including Handy Guitar Lab archives), automatic sibling/adjacent-folder `.ZIC` icon pairing during `.ZD2`/`.ZIP` import, per-entry `.ZIC` attachment, and one-click bulk **Match `.ZIC` Folder...** pairing.
- [x] **Category-Only `.ZD2` Group Remapping (`0x5F`):** In-memory remapping of cross-model `.ZD2` group bytes to the active pedal's native hardware category while keeping the 32-bit Effect ID unchanged for patch compatibility and leaving local `.ZD2` files untouched.
- [x] **Pedal-Matched Effect Palette Routing & Live Refresh:** Dynamic Effect Palette & Picker categorization driven by installed `FLST_SEQ.ZT2` group bytes alongside the `Custom` view, refreshing immediately after install, remove, or restore without reconnecting.
- [x] **Pre-Write Safety & Patch-Usage Removal Warnings:** Pre-write Effect ID and filename collision protection, mandatory `100 KiB` flash free-space floor, and in-memory scanning of loaded hardware bank patches to warn before removing effects still referenced by saved patches.

---

### 🟢 Milestone 2 — Remove Effect In-Memory Patch-Usage Warning
*Status:* **Completed** *(Version held at `1.3.0+4`; strictly read-only against loaded bank data with zero extra USB-MIDI traffic)*
- [x] **In-Memory Patch Usage Scanner (`lib/features/editor/onboard_effect_patch_usage.dart`, `lib/features/connection/device_connection_controller.dart`):**
  * Added zero-dependency `OnboardEffectPatchUsage` / `OnboardEffectPatchReference` and `DeviceConnectionController.findLoadedPatchesUsingEffect(effectId)` scanning already-loaded `bankSlots` in memory with consistent 29-bit PTCF `EDTB` / 32-bit `FLST_SEQ` effect ID comparison and deterministic ordering by hardware patch index and 1-based slot numbers.
- [x] **Remove Confirmation Dialog Warning (`lib/features/editor/custom_effects_dialog.dart`):**
  * Displayed a clear amber warning banner (`remove_patch_usage_warning`) in the Remove Effect confirmation dialog whenever one or more loaded patches reference the target effect, listing up to the first 5 matching patches plus `"+N more"` and noting that affected slots will appear disabled on the pedal until replaced or the effect is reinstalled.
  * Kept the **Remove from Pedal** confirmation button enabled so intentional removal still proceeds, and omitted the banner cleanly when zero loaded patches reference the effect.
- [x] **Automated Verification:**
  * Added unit tests in `test/features/editor/onboard_effect_patch_usage_test.dart` (6 tests) and widget tests in `test/features/editor/custom_effects_ui_test.dart` (3 tests).
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **598 passing tests** (0 failures).

---

### 🟢 Milestone 2 — Category-Only Native `.ZD2` Group Remapping & Pedal-Matched Effect Palette Sync
*Status:* **Completed** *(Version held at `1.3.0+4`; 32-bit Effect IDs & stored `.ZD2` files on disk untouched)*
- [x] **Pure-Dart Category-Only `.ZD2` Remapper (`lib/core/zd2/zd2_category_remapper.dart`):**
  * Added zero-dependency `Zd2CategoryRemapper` mapping parsed `.ZD2` `groupName` (case-insensitive across Zoom MS+ & Zoom Four aliases such as `REVERB`, `DELAY`, `SFX`, `MODULATION`, `DYNAMICS`, `FILTER`, `DRIVE`/`OVERDRIVE`, `PITCH`/`PITCH SHIFT`, `SYNTH`, `AMP`/`BASS AMP`, `CABINET`, `EQ`) to the active device family's native hardware category group byte (e.g., on `MS-60B+`: `REVERB` → `0x0B`, `DELAY` → `0x0A`, `SFX` → `0x09`, `MODULATION` → `0x06`, `PITCH SHIFT` → `0x07`, `SYNTH` → `0x08`).
  * Produces an in-memory copy updating **ONLY** byte `0x5F` (`group`) and recalculating the header inverted IEEE 802.3 CRC32 at `0x08`, leaving the 32-bit Effect ID at `0x60` and all DSP/parameter chunks completely unchanged, validated via `Zd2Parser.parse()` before returning (or returning original bytes untouched when already matched or unmapped).
- [x] **Install Dialog & Transactional Transfer Integration (`lib/protocols/zoom_onboard_effect_manager.dart`, `lib/features/connection/device_connection_controller.dart`, `lib/features/editor/custom_effects_dialog.dart`):**
  * Added a default-ON **"Place in native category on pedal (...)"** toggle in the Install Effect to Pedal confirmation dialog whenever a cross-model `.ZD2` maps to a different native group byte, showing the remapped target category alongside `Effect ID: 0xXXXXXXXX (unchanged)`.
  * Preserved all Effect ID collision checks intact, uploaded the in-memory category-remapped `.ZD2` (with byte-for-byte read-back verification) alongside the unchanged `<STEM>.ZIC`, registered the entry under the target `group` byte with unchanged 32-bit ID in `FLST_SEQ.ZT2`, and kept local library `.ZD2` binaries completely unmodified on disk.
- [x] **Pedal-Matched Effect Palette Routing & Live Refresh (`lib/protocols/catalogs/effect_catalog.dart`, `lib/core/storage/custom_effect_repository.dart`, `lib/features/editor/effect_bank_palette_widget.dart`, `lib/features/editor/effect_picker_dialog.dart`, `lib/main.dart`):**
  * Routed installed non-stock effects in the Effect Palette & Effect Picker by live installed `FLST_SEQ.ZT2` `group` byte first (falling back to `.ZD2` header `0x5F` `group`, then `(effectId >> 24) & 0xFF`, then `'Custom'`) mapped through the active device family's category table, retaining subtle cross-model/custom provenance badges inside matched native category tabs and keeping `'Custom'` as a secondary convenience view listing all installed non-stock effects with identical slot insertion.
  * Refreshed both matched category tabs and `'Custom'` live immediately after install, remove, or restore without requiring a reconnect.
- [x] **Automated Verification:**
  * Added unit & widget tests in `test/core/zd2/zd2_category_remapper_test.dart`, `test/protocols/zoom_onboard_effect_manager_test.dart`, and `test/features/editor/custom_effects_ui_test.dart`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **589 passing tests** (0 failures).

---

### 🟢 Milestone 2 — Companion `.ZIC` Icon Support & Pre-`v1.4.0` Polish Bundle
*Status:* **Completed** *(Version held at `1.3.0+4`; Effect Palette / patch editor untouched)*
- [x] **Companion `.ZIC` Storage, ZIP Import & Library UI (`lib/core/storage/custom_effect_repository.dart`, `file_system_custom_effect_repository.dart`, `lib/core/import/simple_zip_reader.dart`, `lib/features/editor/custom_effects_dialog.dart`):**
  * Extended `CustomEffectEntry` with backward-compatible optional `zicFilename` and `zicPath` fields plus `hasZic`, `extractStem`, and `deriveZicFilename` helpers, storing `.ZIC` binaries atomically alongside `.ZD2` files under `<customEffectsDir>/binaries/<sanitizedKey>.ZIC` (`saveZic`/`loadZic`/`hasZic`/`deleteZic`, cleaned up on `deleteById`/`clear`, and restored on Undo delete).
  * Added zero-dependency pure-Dart `SimpleZipReader` (STORE + raw DEFLATE via `dart:io` `ZLibDecoder(raw: true)`) so Zoom Handy Guitar Lab `.ZIP` archives (`EffectIcon/ZIC/<STEM>.ZIP`, `ZDLF/<STEM>.ZIP`, or combined bundles) and raw `.ZIC` files import cleanly.
  * Paired `.ZIC` to `.ZD2` by case-insensitive stem during multi-file import or standalone `.ZIC` import while preserving the `.ZD2`'s exact base stem (`SHMR_PLT.ZD2` -> `SHMR_PLT.ZIC`), added `ZIC` / `NO ZIC` indicators and per-entry **Attach / Replace `.ZIC`** actions in `CustomEffectsDialog`, and added a subtle non-blocking LCD note when installing without a `.ZIC`.
- [x] **Transactional `.ZIC` Install, Remove & `backups/zic/` Support (`lib/core/storage/app_storage_paths.dart`, `flst_backup_repository.dart`, `file_system_flst_backup_repository.dart`, `lib/protocols/zoom_onboard_effect_manager.dart`, `lib/features/connection/device_connection_controller.dart`, `lib/features/about/about_diagnostics_dialog.dart`, `lib/main.dart`):**
  * Uploaded and byte-for-byte read-back verified `<STEM>.ZIC` BEFORE `<STEM>.ZD2` on install (including `.ZIC` size in pre-install flash headroom checks and aborting cleanly without touching `FLST_SEQ.ZT2` on failure), keeping `.ZIC` out of `FLST_SEQ.ZT2`.
  * Added `<storageRoot>/backups/zic/` (`ZicBackupEntry`, `saveZicBackup`/`listZicBackups`/`readZicBackup`): on remove, checks for `<STEM>.ZIC` on flash, backs it up before modifying `FLST_SEQ.ZT2`, and deletes it after `.ZD2` deletion (skipping silently when absent).
- [x] **Pre-`v1.4.0` Polish Bundle (`lib/core/zd2/zd2_parser.dart`, `custom_effect_repository.dart`, `file_system_custom_effect_repository.dart`, `zoom_file_transfer_service.dart`, `zoom_onboard_effect_manager.dart`, `custom_effects_dialog.dart`, `bank_manager_dialog.dart`, `write_to_slot_dialog.dart`):**
  * Auto-healed stale/mismatched `generationTag` values from `targetMask` on load of `custom_effects.json`, persisting healed entries and migrating stored `.ZD2`/`.ZIC` binary keys automatically.
  * Updated pre-write compatibility/safety rejection dialogs and error messages to calm, clear, factual copy (`ZoomEffectSafetyException.isPreWriteRejection` omits rollback-failure warnings when nothing was written).
  * Silenced harmless `60 09` commit timeout `WARN` logs in `ZoomFileTransferService.uploadFile` when transfer and read-back verification succeed.
  * Switched backup filename prefixes across `backups/flst_seq`, `backups/zd2`, and `backups/zic` to derive from the active connected `DeviceFamily` (e.g., `MS_60B_PLUS`) instead of `FLST_SEQ.ZT2` header text (`BLANK_ZD2`).
  * Added automatic sibling & adjacent-folder `.ZIC` companion lookup (`lib/core/import/zic_companion_finder.dart`) during `.ZD2` / `.ZIP` import (priority: `./` -> `./zic` / `./ZIC` -> `../zic` / `../ZIC` -> `../EffectIcon/ZIC` / `../../EffectIcon/ZIC`) with graceful degradation on restricted paths and concise import summaries (e.g., `"Imported SHMR_PLT (auto-paired SHMR_PLT.ZIC)"`).
  * Added a one-click **Match `.ZIC` Folder...** bulk action in `CustomEffectsDialog` to scan any directory of `.ZIC` / `.ZIP` icons and pair them to all matching `NO ZIC` library entries without overwriting already-paired entries, preserving multi-file `.ZIC` import as fallback.
- [x] **Automated Verification:**
  * Added unit & widget tests across `test/core/import/zic_companion_finder_test.dart`, `test/core/storage/custom_effect_repository_test.dart`, `test/core/storage/flst_backup_repository_test.dart`, `test/core/import/simple_zip_reader_test.dart`, `test/protocols/zoom_file_transfer_service_test.dart`, `test/protocols/zoom_onboard_effect_manager_test.dart`, and `test/features/editor/custom_effects_ui_test.dart`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **580 passing tests** (0 failures).

---

### 🟢 Milestone 2 (Onboard Zoom `.ZD2` Effect Management) — Phase 3: Onboard `.ZD2` Management UI, Backups Escape Hatch, Diagnostics & Documentation
*Status:* **Completed** *(Version bump to `1.4.0+5` held pending physical MS-60B+ hardware verification)*
- [x] **Onboard `.ZD2` Management UI (`lib/features/editor/custom_effects_dialog.dart`, `effect_bank_palette_widget.dart`, `effect_picker_dialog.dart`):**
  * Reorganized `CustomEffectsDialog` into a responsive three-tab layout (**Pedal Onboard** / **Local Library** / **Backups**) with a persistent **Pedal Status Header** when connected to Zoom `0x6E` hardware showing onboard counts (`stock • cross-model • custom`), visual **Flash Storage** gauge (`used / free / total`, amber `< 256 KiB`, red `< 100 KiB`), live transfer progress banner (`LinearProgressIndicator`), and global mutating-action locks while `isMidiTransferActive` is held.
  * Added **Pedal Onboard** searchable/tier-filterable (`All`, `Stock`, `Cross-Model`, `Custom`) effect inventory, **Install .ZD2 File...** picker flow, **Install Confirmation Dialog** (8.3 uppercase validation, strict generation compatibility, projected free flash vs. `100 KiB` floor, overwrite checkbox & collision guards, local backup notice), **Remove Confirmation Dialog** (explicit Zoom MS+ factory-reset warning for Stock effects + backup reassurance), and disabled lock state for protected system files (`FLST_SEQ.ZT2`, `BLANK.ZD2`, `BYPASS.ZD2`, `GUARD.ZT2`).
  * Preserved **Local Library** import/delete/undo workflows and added per-row **Install to Pedal** buttons gated on cached `.ZD2` binary availability, generation match, and transfer lock with descriptive tooltips.
  * Added **Backups** escape hatch listing immutable `FLST_SEQ.ZT2` snapshots (**Restore to Pedal** with pre-restore backup confirmation) and `.ZD2` backups (**Re-install to Pedal** via Install Confirmation Dialog), plus structured error/rollback feedback dialogs for `ZoomEffectSafetyException` (`rolledBack == true/false`) and `ZoomFileTransferException`.
- [x] **Diagnostics Backup Storage Context (`lib/features/about/about_diagnostics_dialog.dart`, `lib/features/connection/connection_bar_widget.dart`):**
  * Surfaced `Backups Storage` path and live backup counts (`X FLST, Y .ZD2`) in the Environment & Hardware Summary card and clipboard diagnostics export.
- [x] **Widget Tests & Documentation (`test/features/editor/custom_effects_ui_test.dart`, `test/features/about/about_diagnostics_dialog_test.dart`, `README.md`, `STATUS.md`):**
  * Added focused widget tests covering flash storage thresholds and transfer-lock disabling, cached `.ZD2` install flow, stock removal with factory-reset warning and `.ZD2` backup creation, protected `BLANK.ZD2` guard, `FLST_SEQ.ZT2` backup restore, `ZoomEffectSafetyException` rollback reporting, and `Backups Storage` diagnostics display/export.
  * Documented Onboard Zoom `.ZD2` Effect Management, safety guards, local backup paths, and the MS+ factory-reset stock-effect caveat in `README.md`.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **547 passing tests** (0 failures).

---

### 🟢 Milestone 2 (Onboard Zoom `.ZD2` Effect Management) — Phase 2B: Transactional `ZoomOnboardEffectManager`, Controller Wiring & Rollback Verification
*Status:* **Completed** *(Zero UI changes — Phase 3 will wire the UI)*
- [x] **Transactional `ZoomOnboardEffectManager` (`lib/protocols/zoom_onboard_effect_manager.dart`):**
  * Implemented pure-Dart, injectable orchestrator taking `ZoomFileTransferService`, `FlstBackupRepository`, and optional `AppDiagnosticsLog` with hard-coded case-insensitive protected system filename denylist (`FLST_SEQ.ZT2`, `BLANK.ZD2`, `BYPASS.ZD2`, `GUARD.ZT2`) and immutable types (`ZoomEffectOperationProgress`, `ZoomEffectInstallResult`, `ZoomEffectRemoveResult`, `ZoomFlstRestoreResult`, `ZoomEffectSafetyException`).
  * Implemented `installEffect` (strict 8.3 filename + strict `zoomMsPlus`/`zoomFour` generation validation rejecting `null`/unknown, live `FLST_SEQ.ZT2` round-trip & group existence check, collision & overwrite guards, fail-closed `60 29` `100 KiB` free-space floor, mandatory local `FLST_SEQ.ZT2` + pre-overwrite `.ZD2` backups before any write/delete SysEx, `.ZD2`-first upload with partial-file cleanup on failure, `FLST_SEQ.ZT2`-second upload with automatic rollback to original bytes on failure).
  * Implemented `removeEffect` (live `FLST_SEQ.ZT2` round-trip, protected file guard, mandatory `FLST_SEQ.ZT2` + target `.ZD2` backups with optional `allowMissingFileCleanup` guard, `FLST_SEQ.ZT2`-first upload with automatic rollback leaving `.ZD2` intact on failure, `.ZD2` delete last).
  * Implemented `restoreFlstBackup` (pre-validation & round-trip check, mandatory live pre-restore safety backup, verified `FLST_SEQ.ZT2` upload, post-restore `60 29` query).
- [x] **`DeviceConnectionController` & `lib/main.dart` Wiring (`lib/features/connection/device_connection_controller.dart`, `lib/main.dart`):**
  * Wired `ZoomOnboardEffectManager` into `DeviceConnectionController` and `SignalChainApp` (`lib/main.dart`) with exclusive MIDI transfer lock (`_tryAcquireMidiTransferLock`) guarding `installEffectOnPedal`, `removeEffectFromPedal`, and `restoreFlstBackup`.
  * Exposed read-only Phase 3 UI state (`isManagingOnboardEffects`, `onboardEffectOperationStatus`, `onboardEffectOperationProgress`, `onboardEffectOperationError`), refreshed onboard inventory + `flashStorageInfo`, and cached installed custom `.ZD2` metadata + raw bytes in `CustomEffectRepository`.
- [x] **Exhaustive Fault-Injection, Rollback & Lock Tests (`test/protocols/zoom_onboard_effect_manager_test.dart`, `test/features/midi_transfer_lock_test.dart`):**
  * Verified both direct reply mode and MS-60B+ polled ACK mode across happy paths, all safety guards (protected files, invalid 8.3 names, generation mismatch/unknown, missing group, collisions, `< 100 KB` floor, fail-closed `60 29`, backup-failure zero-write abort), all fault-injection rollbacks, and controller lock exclusivity + state updates.
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **542 passing tests** (0 failures).

---

### 🟢 Milestone 2 (Onboard Zoom `.ZD2` Effect Management) — Phase 1: Read-Only Protocol, Lossless `FLST_SEQ` Serializer & Integrity Guards
*Status:* **Completed** *(100% Read-Only Hardware Boundary — zero `60 20 01`, `60 23`, or `60 24` write/delete commands)*
- [x] **Unified Exclusive MIDI Transfer Lock (`lib/features/connection/device_connection_controller.dart`, `lib/features/editor/patch_editor_controller.dart`):**
  * Added token-scoped `isMidiTransferActive` / `isDeviceBusy` (`midiTransferReason`) guarding PC-Mode `0x60` sessions (`scanInstalledEffects`) and `syncAllBankSlots` / `syncDeviceBank` against overlapping execution.
  * Updated `PatchEditorController` (and `DeviceConnectionController.setTunerActive`) to suppress outgoing live parameter, bypass, slot focus, `R-Out` tap, structural sync, transition sync, and slot/patch write MIDI while `isMidiTransferActive` is held, logging concise `'Writes'` diagnostics.
- [x] **Read-Only Flash Space (`60 29`) & File Check/Listing (`60 25` / `60 26` / `60 27`) (`lib/protocols/zoom_file_transfer_service.dart`, `lib/features/about/about_diagnostics_dialog.dart`):**
  * Added immutable `ZoomFlashStorageInfo` (`totalBytes`, `freeBytes`, `usedBytes`, `usedFraction`, `rawReplyBytes`) and `ZoomReadSession.queryFlashStorage()` (`F0 52 00 <modelId> 60 29 00 00 00 00 00 F7` -> `60 04 29`, supporting optional `60 00` ACK + `60 05 00` poll, full raw hex diagnostics under `ZoomFileTransfer`, and non-fatal `null` handling on timeout/rejection), wired best-effort into `scanInstalledEffects()`.
  * Added `ZoomReadSession.fileExists` and `listFiles` (`60 25 00 00 <ASCII pattern> 00`, `60 05 00` poll when needed, `60 26` cursor loop with strict NUL termination at the first `0x00` byte, and `60 27` close in `finally`).
  * Surfaced `Flash Storage` and `FLST Round-Trip` status in `AboutDiagnosticsDialog` and clipboard diagnostic headers.
- [x] **Lossless `FlstSeqDocument` Serializer & Atomic `FlstBackupRepository` (`lib/core/zd2/flst_seq_document.dart`, `lib/core/zd2/flst_seq_parser.dart`, `lib/core/storage/app_storage_paths.dart`, `lib/core/storage/flst_backup_repository.dart`, `lib/core/storage/file_system_flst_backup_repository.dart`, `lib/main.dart`):**
  * Implemented `FlstSeqDocument` preserving leading bytes, header opener/body/closer (`12..25`), all group blocks (including empty groups), 26-byte entry slices (`23..25`), and exact trailing NUL padding / EOF remainder for 100% byte-identical `toBytes()` round-tripping, verified in-memory on every `scanInstalledEffects()` pass.
  * Added immutable `withInstalledFlag`, `withUpsertedEntry` (in-place update or pre-`<<<\0` insertion with container-size-preserving NUL padding adjustment and missing-group guards), and `withoutEntry`.
  * Added `AppStoragePaths.flstBackupsDir` (`<storageRoot>/backups/flst_seq`) and `FlstBackupRepository` (`InMemoryFlstBackupRepository` for `FLUTTER_TEST` + atomic `FileSystemFlstBackupRepository` with immutable `<sanitizedModel>_<utcTimestamp>_FLST_SEQ.ZT2` snapshots).
- [x] **`.ZD2` Integrity Guards & Raw Binary Storage (`lib/core/zd2/zd2_parser.dart`, `lib/core/storage/custom_effect_repository.dart`, `lib/core/storage/file_system_custom_effect_repository.dart`, `lib/features/editor/custom_effects_dialog.dart`):**
  * Added inverted IEEE 802.3 CRC32 verification (`Zd2ChecksumValidation` / `Zd2Parser.validateChecksum` covering both `0x0C..EOF-16` and `0x0C..EOF` with non-fatal warnings), strict 8.3 uppercase ASCII `Zd2Parser.isValidPedalFilename`, target generation compatibility validation, and `ZoomFlashSafetyPolicy.minFreeSpaceBytes = 100 * 1024`.
  * Extended `CustomEffectRepository` (`FileSystemCustomEffectRepository` under `<customEffectsDir>/binaries/<sanitizedKey>.ZD2` + `InMemoryCustomEffectRepository`) to persist/load/check/delete raw `.ZD2` binaries backwards-compatibly alongside `custom_effects.json`, wired into `CustomEffectsDialog` (including Undo delete restoration) and `DeviceConnectionController.scanInstalledEffects()`.
- [x] **Automated Verification:**
  * `flutter analyze --no-pub`: **0 issues found**.
  * `flutter test --no-pub`: **506 passing tests** (`+16` new tests across `midi_transfer_lock_test.dart`, `zoom_file_transfer_service_test.dart`, `flst_seq_document_test.dart`, `flst_backup_repository_test.dart`, `zd2_parser_test.dart`, `custom_effect_repository_test.dart`, `custom_effects_ui_test.dart`, `zoom_effect_discovery_test.dart`, and `about_diagnostics_dialog_test.dart`).

---

### 🟢 Milestone 20.1: Android Persistent Internal Storage (`context.filesDir`) & Safe One-Time Migration
*Status:* **Completed**
- [x] **Android Native Storage Channel (`android/app/src/main/kotlin/com/bassmannate/signal_chain_flutter/MainActivity.kt`):**
  * Added lightweight `com.bassmannate.signal_chain_flutter/storage` `MethodChannel` inside `configureFlutterEngine` returning `applicationContext.filesDir.absolutePath` for `"getFilesDir"`, preserving all existing USB-MIDI channels (`signal_chain/midi_command`, `signal_chain/midi_rx`).
- [x] **Storage Root Resolver, Path Derivation & Non-Destructive Migrator (`lib/core/storage/app_storage_paths.dart`, `android_storage_channel.dart`, `android_storage_migrator.dart`):**
  * Added `AndroidStorageChannel` with injectable seams, `AppDiagnosticsLog` integration, and graceful `Directory.systemTemp` fallback on `MissingPluginException` / `PlatformException` / empty responses.
  * Added `AndroidStorageMigrator` for one-time, non-destructive, atomic migration of `presets/`, `setlists/`, `custom_effects/`, and `preferences.json` gated by `.android_temp_migration_v1` (preserving newer/equal destination files, skipping `source == destination` or fallback mode, isolating per-file errors, and preventing resurrection of user-deleted files).
- [x] **Startup & Diagnostics Wiring (`lib/main.dart`, `lib/features/connection/connection_bar_widget.dart`, `lib/features/about/about_diagnostics_dialog.dart`):**
  * Resolved and migrated Android storage root once during non-test startup while keeping `FLUTTER_TEST` strictly isolated on `InMemory*` repositories and Linux/Windows/macOS path resolution unchanged.
  * Surfaced `Storage Root` and a `Storage` log filter chip in `AboutDiagnosticsDialog`.
- [x] **Unit & Diagnostics Tests (`test/core/storage/android_storage_channel_test.dart`, `android_storage_migrator_test.dart`, `test/features/about/about_diagnostics_dialog_test.dart`):**
  * Verified MethodChannel resolution & fallbacks, happy-path nested migration, timestamp conflict rules, anti-resurrection idempotency, canonical same-path/symlink guards, per-file error recovery, and `AboutDiagnosticsDialog` `Storage Root` & `Storage` log filtering (`490` total passing tests, 0 `flutter analyze --no-pub` issues).

---

### 🟢 Milestone 20: Hardware-Accurate Categorization, Zoom Onboard Effect Discovery, Custom `.ZD2` Support, Missing-Effect Guards & In-App Diagnostics (v1.3.0 / `1.3.0+4`)
*Status:* **Completed**
- [x] **Hardware-Accurate Effect Categorization & Dynamic Palettes (`lib/catalog/`, `lib/data/zoom_zdl7_master_catalog.dart`, `lib/features/editor/effect_bank_palette_widget.dart`, `lib/protocols/catalogs/effect_catalog.dart`):**
  * Aligned MS-60B+ effects with the exact 11 hardware categories (placing `BPM` `0x09000FF0` in `SFX`), dynamically derived per-device palette categories with no empty tabs or misrouted amps, and fixed Zoom ZDL7 fallback categories.
- [x] **Pure-Dart `.ZD2` Parser, Local Custom Effects Manager & 4-Tier Provenance Badges (`lib/core/zd2/zd2_parser.dart`, `lib/core/storage/custom_effect_repository.dart`, `lib/core/storage/file_system_custom_effect_repository.dart`, `lib/features/editor/custom_effects_dialog.dart`, `lib/features/editor/effect_origin_badge.dart`):**
  * Added `Zd2Parser` for decoding `.ZD2` effect binaries in pure Dart, `CustomEffectRepository` (`FileSystemCustomEffectRepository` + in-memory repository) for offline `.ZD2` import and management, and 4-tier origin badges (`MS-50G+`, `MS-70CDR+`, `CUSTOM`, `UNKNOWN`) across the palette, signal chain, and inspector.
- [x] **Read-Only Zoom USB-MIDI Onboard Effect Discovery (`lib/core/zd2/flst_seq_parser.dart`, `lib/protocols/zoom_file_transfer_service.dart`, `lib/features/connection/device_connection_controller.dart`, `lib/features/connection/connection_bar_widget.dart`):**
  * Added `FlstSeqParser` and `ZoomFileTransferService` to scan `FLST_SEQ.ZT2` over read-only Zoom USB-MIDI file transfer on connect (plus manual **Rescan Pedal**), automatically identifying stock, cross-model sibling, and custom `.ZD2` effects installed on the pedal.
- [x] **Missing-Effect Detection & Safety Guards (`lib/core/compatibility/`, `lib/features/editor/missing_effects_dialog.dart`, `write_to_slot_dialog.dart`, `bank_restore_dialog.dart`, `setlist_performance_view.dart`):**
  * Added `PatchEffectCompatibility` analysis and `MissingEffectsDialog` with non-blocking editor/inspector/import warnings and Replace/Remove quick actions, pre-write single-patch and batch bank-restore resolution dialogs (preserving MS+ `R-Out` routing when stripping slots), live sync protection, and non-blocking Stage Mode warnings.
- [x] **Offline Device Switching & In-App About / Diagnostics Log (`lib/core/app_info.dart`, `lib/core/diagnostics/`, `lib/features/about/about_diagnostics_dialog.dart`):**
  * Ensured offline device-family switching and **New** patch creation cleanly tag patches with the active device family.
  * Added `AppDiagnosticsLog` and `AboutDiagnosticsDialog` surfacing app version (`AppInfo.version`), hardware/storage environment summary, and a filterable live connection/transfer/discovery log with one-click **Copy Log**.
- [x] **Release Metadata & Full Verification (`1.3.0+4`):**
  * Bumped version metadata across `pubspec.yaml`, `lib/core/app_info.dart`, `linux/packaging/io.github.bassmannate.signal_chain.appdata.xml`, `tool/package_linux_appimage.sh`, `tool/package_linux_deb.sh`, `tool/package_windows_zip.ps1`, `windows/runner/Runner.rc`, and added Fastlane changelog `fastlane/metadata/android/en-US/changelogs/4.txt`.
  * Added `AppInfo.version` ↔ `pubspec.yaml` drift guard in `test/packaging_config_test.dart`.
  * Verified with `flutter analyze --no-pub` (0 issues), `appstreamcli validate --strict --no-net` (valid), and `flutter test --no-pub` (**476 passing tests**, 0 failures).

---

### 🟢 Milestone 19B: Unsaved-Changes Protection & Zoom MS+ Right-Output (`R-Out`) Tap Routing (v1.2.2)
*Status:* **Completed**
- [x] **Unsaved-Changes Protection (`lib/features/editor/unsaved_changes_dialog.dart`, `patch_editor_controller.dart`, `lib/main.dart`):**
  * Added `UnsavedChangesDialog` and `confirmDiscardOrSaveUnsavedChanges` modal interceptor warning before closing the app (desktop window close via `AppLifecycleListener` / `PopScope`, Android system back) or switching/loading patches (hardware bank slot switch, library preset activation, patch import, and setlist stepping) when unsaved edits are active.
  * Offers **Save to Library**, **Save to Pedal** (enabled when hardware is connected), **Discard**, and **Cancel** actions with automatic save execution before proceeding.
- [x] **Zoom MS+ Configurable Right-Output (`R-Out`) Routing (`lib/models/patch.dart`, `lib/protocols/zoom_ms_plus_protocol.dart`, `lib/features/editor/signal_chain_strip_widget.dart`):**
  * Added `rightOutputTapCode` (`RightOutputTap`) modeling to `Patch`: allows routing the Right-Output signal to End of Chain (`L/R OUT`, code `0`), Input (`IN`, code `slots.length + 1`), or after any active effect slot (`1..slots.length`).
  * Live bidirectional 15-byte SysEx synchronization (`F0 52 00 6E 64 20 00 64 04 <tapCode> ... F7`) with incoming `isRightOutputTapChange` / `parseRightOutputTapChange` and outgoing `buildRightOutputTapMessage`.
  * Preserved in `PRM2[13]` PTCF binary bitfields (`((code & 0x07) << 1)`), Raw SysEx dumps, and Signal Chain native JSON.
  * Interactive UI pill in `SignalChainStripWidget` with popup placement menu, undo/redo support, and structured delta tracking in `PatchDiffDialog`.

---

### 🟢 Milestone 19A: Zoom B1X FOUR / B1 FOUR Hardware Protocol & Catalog Support (`DeviceGeneration.zoomFour`)
*Status:* **Completed**
- [x] **Hardware Profiles & Sub-Model Detection (`lib/models/zoom_four_profile.dart`, `device_family.dart`, `bank_slot_descriptor.dart`, `patch.dart`):**
  * Added `ZoomFourProfile` (`b1xFour`, `b1Four`, `g1xFour`, `g1Four`) with 5-slot maximum, 50 persistent patches numbered `10`–`59` (`10–19` through `50–59`), `hasExpressionPedal` capability flag, PTCF target bitmasks (`0x10`–`0x80`), and sub-model IDs (`0x0C`–`0x0F`, with `0x1C`–`0x1F` aliases).
  * Registered `DeviceFamily.zoomB1xFour`, `zoomB1Four`, `zoomG1xFour`, `zoomG1Four` under `DeviceGeneration.zoomFour` with `isZoomFour`, `isZoom6E`, `hasExpressionPedal`, `formatHardwarePatchLabel`, `totalMemorySlots = 50`, and `Patch.generation`.
- [x] **Zoom B1X FOUR Effect Catalog (`lib/data/zoom_four_catalog.dart`, `effect_catalog.dart`, `zoom_ms_plus_catalog.dart`):**
  * Authored all 99 authoritative ZDL7 B1X FOUR effects (`tool/reference/zoom-b1x-four-list.txt`, 93 on B1 FOUR omitting the 6 `0x0b*` Pedal effects) spanning Dynamics & Filter (`SlowATTCK`, `ZNR`, `OptComp`, `160 Comp`, `DualComp`, `BassA-Wah`, `Z Tron`, etc.), Overdrive / Distortion (`Bass DRV`, `D.I Plus`, `Dark Pre`, `Bass BB`, `NYC Muff`, `BassMetal`, etc.), Amps & Cabinets (`AMPG SVT`, `FlipTop`, `BMAN100`, `AG 750`, `SMR400`, `TE400SMX`, `SVT8x10`, `AM1x15`, `FD-B4x12`, `AG4x10TW`, `SMR4x10TW`, `TE4x10`, etc.), Modulation / SFX (`BassStCho`, `CloneCho`, `BaVinFLNG`, `BassPhase`, `Ba Octave`, `StdSyn`, `Defret`, `Bomber`, etc.), Delay / Reverb (`Delay`, `AnalogDly`, `TapeEcho`, `Hall`, `Room`, `Plate`, etc.), and Expression Pedal (`PDL Vol`, `BassWah`, `PDL Reso`, `Ba PDLPit`, `Ba PDLMnP`, `Output VP`), with strict ZDL7-vs-MS+ catalog isolation.
  * Registered all Four-series catalogs in `EffectCatalogRegistry` (plus `getByName`) and `ZoomMsPlusCatalog`, omitting `'Pedal'` effects for non-expression models (`B1 FOUR`, `G1 FOUR`).
- [x] **`0x6E` Protocol Adaptation, `PtcfCodec` & `ZoomFourProtocol` (`lib/protocols/`):**
  * Added `ZoomFourProtocol` (`maxSlots = 5`, `totalPatches = 50`, `displayOffset = 10`, hardware label formatting/parsing) and `PtcfCodec` (`encode`, `encodePadded`, `decode`, `detectGeneration`) while updating `ZoomMsPlusProtocol` identity parsing (`0x0C`–`0x0F` + `0x1C`–`0x1F`), PTCF target routing (`ptcfTargetZoomFourMask`), 5-slot clamping, strict `zoomFour` `_lookupEffectName` isolation (`Unknown (0xXXXXXXXX)`), and slot bounds checks on bypass/parameter SysEx.
- [x] **ToneLib `.zb1f` / `.zg1f` Export & Import (`lib/core/export/`, `lib/core/import/`):**
  * Added `ExportFormat.zoomFourZb1f`, `ZoomFourZb1fExportAdapter`, `ImportFormat.zoomFourZb1f`, and `ZoomFourZb1fImportAdapter` with UTF-8 XML + Base64/Hex `PTCF` support; updated `ZoomPtcf*`, `Symbiosis*` (`.b1xf.zptc` / `.b1f.zptc` / `.g1xf.zptc` / `.g1f.zptc`), `ZoomMultistompStudio*`, `RawSysEx*`, and `PatchImporter` (`supportedExtensions` + XML text detection).
- [x] **Controllers, UI & Automated Test Verification:**
  * Updated `DeviceConnectionController` (USB detection avoiding MS+ collision, handshake fallback, `ZoomFourProtocol` resolution, `10–59` slot naming), `PatchEditorController` (`isZoom6E`), `SetlistController` (`isSameGeneration`), `ConnectionBarWidget`, library/bank filter chips (`B1X FOUR`), and `StudioTheme` (`Pedal` category color).
  * Verified with clean `flutter analyze --no-pub` (0 issues) and full `flutter test --no-pub --reporter failures-only` (343 passing tests, including `test/milestone_19a_zoom_b1x_four_test.dart` and updated `test/core/export/export_adapters_test.dart`).

---

### 🟢 Milestone 18.1: Landscape Stage Mode Re-Layout & Verified Zoom MS Plus 7-Byte Tuner SysEx Fix
*Status:* **Completed**
- [x] **Verified Zoom MS Plus 7-Byte Tuner SysEx (`lib/protocols/zoom_ms_plus_protocol.dart`):**
  * Updated `buildTunerToggleMessages` to emit strictly the 7-byte SysEx command `F0 52 00 6E 64 0B F7` (Tuner ON) or `F0 52 00 6E 64 0C F7` (Tuner OFF).
  * Updated `isTunerStateChange` and `parseTunerStateChange` to match incoming 7-byte `F0 52 00 6E 64 0B F7` (`true`) and `F0 52 00 6E 64 0C F7` (`false`) messages from the physical pedal.
- [x] **Landscape Stage Mode Re-Layout (`lib/features/setlist/setlist_performance_view.dart`):**
  * Preserved the portrait phone layout (`maxWidth < maxHeight` or `< 700px`) unchanged.
  * Updated the landscape layout (`maxWidth >= maxHeight` and `>= 700px`) to a `~22%` left column (`stage_landscape_left_panel`, `(maxWidth * 0.22).clamp(220.0, 320.0)`) containing `stage_setlist_selector`, compact `stage_landscape_patch_box`, `PREV`/`NEXT` buttons, `stage_tuner_toggle_button`, and the auto-scrolling `stage_setlist_patch_list` (`stage_setlist_entry_tile_$index`).
  * Updated the `~78%` right area (`stage_landscape_effects_panel`) to display ONLY the active patch's effects as giant, category-colored stompbox cards (`stage_stomp_slot_${slot.slotIndex}`) with slot badge, bold effect name, `ON`/`BYPASSED` LED indicator, and live tap-to-bypass toggling.

---

### 🟢 Milestone 18: Landscape Stage Mode Dashboard & Hardware Tuner Toggle
*Status:* **Completed**
- [x] **Hardware Tuner Toggle (`DeviceProtocol`, `Line6BassPodProProtocol`, `ZoomMsPlusProtocol`, Controllers & UI):**
  * Added `buildTunerToggleMessages`, `isTunerStateChange`, and `parseTunerStateChange` to `DeviceProtocol`: Line 6 Bass POD Pro sends `PC 37` to engage tuner and restores `restoreProgramNumber + 1` (or `PC 0` Manual mode); Zoom MS Plus sends `CC #74` (`0xB0, 0x4A, 0x7F/0x00`) alongside `F0 52 00 6E 64 20 00 64 0B <01/00> 00 00 00 00 F7` and parses incoming pedal tuner feedback.
  * Tracked `isTunerActive` with `toggleTuner()` / `setTunerActive(bool)` on `DeviceConnectionController` and `SetlistController`, automatically resetting on disconnect or when switching patches/setlist entries.
  * Added `stage_tuner_toggle_button` in `SetlistPerformanceView` and `toolbar_tuner_toggle_button` in `ConnectionBarWidget`.
- [x] **Landscape Stage Mode Dashboard (`lib/features/setlist/setlist_performance_view.dart`):**
  * Preserved the vertical portrait layout (`maxWidth < maxHeight` or `< 700px`) with the `TUNER` button integrated into the top bar.
  * Implemented the landscape dashboard (`maxWidth >= maxHeight` and `>= 700px`): 20–25% left column (`(maxWidth * 0.23).clamp(210.0, 300.0)`) with `stage_setlist_selector`, `stage_landscape_patch_box`, `stage_tuner_toggle_button`, and `PREV`/`NEXT` buttons, paired with a 75–80% right area containing the adaptive multi-column non-scrolling `stage_setlist_patch_grid` (`stage_setlist_entry_tile_$index`) and bottom `stage_effect_stompbox_strip`.

---

### 🟢 Milestone 17.2: Full-Screen Stage Mode Layout (Hide Docked Library Sidebar in Stage Mode)
*Status:* **Completed**
- [x] **Full-Screen Stage Mode Workspace (`lib/main.dart`):**
  * Hid the docked right-hand `PatchLibraryDrawerOrPanel` side panel on `expanded` / wide tablet and desktop viewports when `_setlistController.isPerformanceModeActive` is true, expanding `SetlistPerformanceView` to 100% of the available workspace width and height and restoring the docked panel upon exiting Stage Mode.
- [x] **Self-Contained Setlist Selector (`lib/features/setlist/setlist_performance_view.dart`):**
  * Added a touch-friendly `stage_setlist_selector` dropdown in the `SetlistPerformanceView` header bar (and empty-setlist fallback) so performers can switch active setlists directly in full-screen Stage Mode without the library sidebar.
- [x] **Widget Tests & Verification (`test/features/setlist/setlist_ui_test.dart`):**
  * Added a `1280x800` tablet/desktop widget test verifying docked `PatchLibraryDrawerOrPanel` removal on entering Stage Mode, full-width `SetlistPerformanceView` (`1280.0` px), live setlist switching via `stage_setlist_selector`, and restoration of the docked panel on exit (326 total passing tests).

---

### 🟢 Milestone 17.1: Hardware Patch-Switch Fix, Generation Compatibility Locks, Export Folder Browser, File-Based Bank Restore & Multi-File Library Import
*Status:* **Completed**
- [x] **Physical Pedal Patch-Switch Regression Fix (`lib/features/connection/device_connection_controller.dart`, `lib/features/editor/patch_editor_controller.dart`):**
  * Fixed the patch-switch flow so incoming Zoom `64 26 00 00`, Bank Select CC `0`/`32` + Program Change, and `64 12 01` events preserve `syncEditorPatchProgramNumber: false` until the target patch loads, remove stale `programNumber` / `_isDirty` early returns, immediately update `activeHardwareSlotIndex`, and load the target slot (cached fast path or uncached `currentPatchTimeout` / `buildCurrentPatchRequest` fallback) with `notifyHardware: false` (zero MIDI echo) and `_isDisposed` async safety.
- [x] **Hardware Generation Compatibility Locks (`lib/models/device_family.dart`, dialogs & controllers):**
  * Added `DeviceGeneration` (`zoomMsPlus`, `zoomFour`, `zoomOn`, `line6Pod`, `unknown`), `generation` getter, and `isSameGeneration` helper on `DeviceFamily`.
  * Hard-blocked incompatible cross-generation writes (`showGenerationIncompatibleDialog`, banner in `WriteToSlotDialog`, and `PatchEditorController.savePatchToDeviceSlot` / `restoreBankSlots` guards) with no "Write Anyway" bypass, while preserving `confirmDeviceMismatchDrop` warnings for same-generation cross-model writes (e.g., MS-50G+ → MS-60B+).
- [x] **Interactive Export Folder Browser & Preference Persistence (`lib/features/library/patch_export_dialog.dart`, `lib/core/export/export_file_writer.dart`, `lib/core/storage/app_preferences_repository.dart`, `lib/core/import/import_file_system.dart`):**
  * Added browsable destination folder selection (`..`, subfolder navigation, quick locations, editable full path, and `"New Folder"` creation via `ImportFileSystem.createDirectory`) plus persisted `lastExportDirectory` in `AppPreferencesRepository` / `FileSystemPreferencesRepository` and `ExportFileWriter.resolveExportDirectory`.
- [x] **File- & Folder-Based Batch Bank Restore (`lib/features/library/bank_restore_dialog.dart`):**
  * Added **"From File / Folder"** source tab backed by `ImportFileSystem` & `PatchImporter`, filtering incompatible hardware generations and restoring backups (`.json`, `.syx`, `.zptc`, Symbiosis folders) directly to hardware slots without duplicating Local Library entries.
- [x] **Multi-File Import & Editor-Bypass `"Import to Library"` (`lib/features/library/patch_import_dialog.dart`):**
  * Added per-file checkboxes, `"Select All Files"`, and `"Decode Selected"` batch preview in the File & Folder Browser, and updated `"Import to Library"` to bypass `PatchEditorController` by default (with an opt-in `"Also load into Editor"` checkbox for single patches, unchecked by default).
- [x] **Regression & `FakeAsync`-Safe Widget Tests:**
  * Added 11 net new tests (325 total passing across `test/features/patch_editor_controller_test.dart`, `test/features/library/bank_manager_and_restore_test.dart`, `test/core/storage/preferences_repository_test.dart`, `test/features/library/patch_export_dialog_test.dart`, and `test/features/library/patch_import_dialog_test.dart`).

---

### 🟢 Milestone 17: Drag-and-Drop Library-to-Pedal Bank Manager & Batch Slot Restore
*Status:* **Completed**
- [x] **Side-by-Side Drag-and-Drop Bank Manager (`lib/features/library/bank_manager_dialog.dart`):**
  * Implemented responsive side-by-side `BankManagerDialog` pairing searchable, `DeviceFamily`- and tag-filterable **Local Presets** with connected **Hardware Bank Slots** (`0..totalMemorySlots - 1`).
  * Implemented adaptive `Draggable` (desktop) / `LongPressDraggable` (Android/iOS touchscreens) via shared `buildAdaptiveDraggable`, supporting both local-preset-to-hardware-slot writes (`PatchEditorController.savePatchToDeviceSlot`) and reverse hardware-slot-to-local-library saves (`PatchLibraryController.saveHardwareSlotToLibrary`).
  * Added clear hover highlights and a device-family mismatch confirmation dialog (`confirmDeviceMismatchDrop`) when dropping a patch built for a different pedal family.
  * Wired bidirectional drag/drop, tag chips, and Bank Manager launch buttons into `PatchLibraryDrawerOrPanel` and `HardwareBankBrowserWidget`.
- [x] **Batch Hardware Bank Restore (`lib/features/library/bank_restore_dialog.dart`, `PatchEditorController.restoreBankSlots`):**
  * Added **"Restore Bank..."** action in `HardwareBankBrowserWidget` and `BankManagerDialog` supporting multi-selected local presets or JSON/SysEx bundles starting at a chosen slot index, sequential hardware writes with live progress bar, and mid-restore cancellation (`cancelBankRestore`).
- [x] **Quick "Save Copy As..." Duplication (`lib/features/library/save_copy_as_dialog.dart`):**
  * Added **"Save Copy As..."** (`PatchEditorController.saveCopyAs` and `PatchLibraryController.duplicatePatch`) in `PatchMetadataHeaderWidget` and `PatchLibraryDrawerOrPanel` (plus `BankManagerDialog`) to duplicate presets under a new name without overwriting originals.
- [x] **Unit & `FakeAsync`-Safe Widget Tests (`test/features/library/bank_manager_and_restore_test.dart`):**
  * Added 9 tests (314 total) covering controller duplication/save-from-slot/batch-restore cancellation, matching & mismatched drag-and-drop to hardware slots, reverse slot-to-library drag-and-drop, `BankRestoreDialog` progress & cancellation, and `"Save Copy As..."` workflows.

---

### 🟢 Milestone 16: Windows Native WinMM MIDI Transport (`dart:ffi`)
*Status:* **Completed**
- [x] **Zero-Dependency Native WinMM Bindings (`lib/core/midi/windows_winmm_midi_transport.dart`):**
  * Implemented pure `dart:ffi` structs (`MIDIINCAPSW`, `MIDIOUTCAPSW`, `MIDIHDR`), UTF-16 `szPname` (`MAXPNAMELEN = 32`) decoding (`decodeWinMmPname`), injectable `WinMmNativeBindings`, and `FfiWinMmNativeBindings` loading `winmm.dll` and `kernel32.dll` (`GetProcessHeap`, `HeapAlloc` with `HEAP_ZERO_MEMORY`, `HeapFree`) exclusively on Windows.
- [x] **Port Discovery, Endpoint Pairing & Connection Rollback (`WinMmMidiTransport`):**
  * Queries `midiInGetNumDevs`/`midiInGetDevCapsW` and `midiOutGetNumDevs`/`midiOutGetDevCapsW`, normalizes `MIDIIN<n>` / `MIDIOUT<n>` driver prefixes, pairs matching endpoints 1-to-1 by ordinal (including duplicate pedals), and supports unpaired input-only / output-only endpoints.
  * Opens input (`CALLBACK_FUNCTION` + `NativeCallable<MidiInProcNative>.listener`) and output (`CALLBACK_NULL`) handles with full native resource rollback if `midiOutOpen` or buffer preparation fails.
- [x] **Bidirectional Short & SysEx Streaming + Deadlock-Free Teardown:**
  * Sends 1-, 2-, and 3-byte short messages via `midiOutShortMsg` and serializes outgoing SysEx via heap-allocated `MIDIHDR` (`midiOutPrepareHeader` -> `midiOutLongMsg` -> `MHDR_DONE` poll -> `midiOutUnprepareHeader`) with guaranteed `finally` heap cleanup.
  * Receives 1-, 2-, and 3-byte `MIM_DATA` messages and reassembles single- and multi-buffer `MIM_LONGDATA` SysEx dumps until `0xF7` with automatic buffer re-queueing while active.
  * Sets `_isClosing = true` before `midiInStop`/`midiInReset` on `disconnect()` / `dispose()` so flushed buffers are never re-queued, drains queued listener callbacks, closes the `NativeCallable`, unprepares headers, closes handles, and frees every native heap block.
- [x] **App Wiring & Leak-Checked Unit Tests (`lib/main.dart`, `test/core/midi/windows_winmm_midi_transport_test.dart`):**
  * Registered `WinMmMidiTransport` inside `CompositeMidiTransport` in `lib/main.dart` when `Platform.isWindows` is true (guarded with `try/catch`).
  * Added 9 unit tests (305 total) backed by `FakeWinMmNativeBindings` verifying zero leaked heap blocks (`allocatedBlocks.isEmpty`) across pairing, rollback, short/SysEx sends, `MIM_DATA`, multi-buffer `MIM_LONGDATA` reassembly, and reset-flush teardown.

---

### 🟢 Milestone 15: Android Release Polish, F-Droid Readiness & Live Performance Setlist Mode
*Status:* **Completed**
- [x] **Android Branding, Adaptive Icons & Dark Launch Background (`android/app/src/main/` & `tool/generate_android_icons.py`):**
  * Updated `AndroidManifest.xml` to `android:label="Signal Chain"` and `android:roundIcon="@mipmap/ic_launcher_round"`.
  * Generated `mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png` & `ic_launcher_round.png` (`48/72/96/144/192` px) and `fastlane/metadata/android/en-US/images/icon.png` (`512×512` px) via `tool/generate_android_icons.py`, plus `mipmap-anydpi-v26/ic_launcher*.xml` adaptive/monochrome layers, `drawable/ic_launcher_foreground.xml`, `values/colors.xml` (`#121318`), and dark `launch_background.xml`.
- [x] **Android Release Signing, F-Droid Reproducible Builds & CI Artifact Naming (`android/app/build.gradle.kts`, `.github/workflows/release.yml`, `fastlane/metadata/android/en-US/`):**
  * Added `android/key.properties` release signing with debug fallback only when `key.properties` is absent, and `dependenciesInfo { includeInApk = false; includeInBundle = false }`.
  * Added required `ANDROID_KEYSTORE_BASE64` decoding to `android/app/release-keystore.jks` + `android/key.properties` generation and cleanup in `.github/workflows/release.yml` (failing loudly if secrets are missing) outputting `dist/signal-chain-${VERSION}-android.apk`, and created `fastlane/metadata/android/en-US/` listings & changelogs.
- [x] **Live Performance Setlist Mode (`lib/models/setlist.dart`, `lib/core/storage/`, `lib/features/setlist/`):**
  * Implemented `Setlist` & `SetlistEntry` models, `SetlistRepository` (`InMemorySetlistRepository` & atomic `FileSystemSetlistRepository`), `PatchEditorController.activatePatchLive`, and `SetlistController` (live `64 20 00` / `encodePatch` dispatch, missing-preset & device-mismatch guards, and debounced incoming MIDI PC/CC foot-controller stepping).
  * Built `SetlistBrowserWidget` (`Setlists` tab + `"Add to Setlist"` in `PatchLibraryDrawerOrPanel`) and high-contrast `SetlistPerformanceView` Stage Mode (`Stage Mode` toggle in `ConnectionBarWidget`, `◄ PREVIOUS` / `NEXT ►` stepping, live stompbox bypasses, and desktop arrow shortcuts).
- [x] **Unit & `FakeAsync`-Safe Widget Tests (13 new tests, 296 total):**
  * Expanded `test/packaging_config_test.dart` (+2 tests) and added `test/models/setlist_test.dart` (2 tests), `test/core/storage/setlist_repository_test.dart` (2 tests), `test/features/setlist/setlist_controller_test.dart` (4 tests), and `test/features/setlist/setlist_ui_test.dart` (3 tests).

---

### 🟢 Milestone 14: Editor Power-User Ergonomics (Undo/Redo, A/B Compare & Patch Diff Preview)
*Status:* **Completed**
- [x] **Pure Dart Patch Diff Engine (`lib/models/patch_diff.dart`):**
  * Implemented `PatchDiff`, `SlotDiff`, `SlotDiffKind`, and `ParameterDiff` comparing metadata (name, tempo), slot structure (`added`, `removed`, `replaced`, `modified`, `unchanged`), bypass states, and formatted parameter values while filtering `Hidden-*` descriptors by default.
- [x] **Bounded Undo/Redo History & A/B Tone Compare (`lib/features/editor/patch_edit_history.dart`, `patch_editor_controller.dart`):**
  * Implemented `PatchEditHistory` (50-step cap) with explicit rotary-knob drag gesture transactions (`beginEditGesture` / `endEditGesture` wired to `RotaryKnobWidget.onDragStart` / `onDragEnd`) and 600ms time-window coalescing for scroll wheel, tempo slider, and patch name typing.
  * Added `CompareSlot` (`A`/`B`) snapshots (`captureCompareA`, `toggleCompareSlot`, `copyCompareSlot`, `swapCompareSlots`, `diffAB`) and live hardware delta sync (`_syncPatchTransitionToDevice`) dispatching Zoom `64 20 00` deltas (never `64 12 01`) and Line 6 `encodePatch`, while excluding `applyExternalHardwareUpdate` from the Undo stack.
- [x] **Responsive UI & Keyboard Shortcuts (`patch_metadata_header_widget.dart`, `patch_diff_dialog.dart`, `write_to_slot_dialog.dart`, `patch_import_dialog.dart`, `patch_library_drawer_or_panel.dart`, `lib/main.dart`):**
  * Added Undo/Redo buttons, `A | B` toggle, View Diff button, and A/B actions menu to `PatchMetadataHeaderWidget` within its responsive `Wrap`.
  * Created viewport-clamped `PatchDiffDialog` and integrated it into A/B compare, `WriteToSlotDialog` pre-write slot diffing, `PatchImportDialog` entry previews, and `PatchLibraryDrawerOrPanel` preset cards.
  * Wired `Ctrl+Z` / `Cmd+Z` (Undo) and `Ctrl+Y` / `Ctrl+Shift+Z` / `Cmd+Shift+Z` (Redo) in `lib/main.dart`, guarded against focused `EditableText` widgets.
- [x] **Unit & `FakeAsync`-Safe Widget Tests (14 new tests, 283 total):**
  * Added `test/models/patch_diff_test.dart`, `test/features/patch_edit_history_test.dart`, `test/features/editor/undo_compare_diff_ui_test.dart`, and expanded `test/features/patch_editor_controller_test.dart`.

---

### 🟢 Milestone 13: External File Import & Round-Trip Restore
*Status:* **Completed**
- [x] **Symmetric Import Layer (`lib/core/import/`):**
  * Implemented `ImportFormat`, `ImportedPatchEntry`, `ImportBatchResult` (`ImportDiagnostic`), `ImportAdapter`, and `PatchImporter` with magic-header and filename-suffix auto-detection.
  * Added 5 format decoders: `NativeJsonImportAdapter` (single `.json` + `signal_chain_library` bundles), `ZoomPtcfImportAdapter` (`.zptc`), `SymbiosisImportAdapter` (`.60bp.zptc` / `.50gp.zptc` / `.70cdrp.zptc` / `.200dp.zptc` + batch folder restore), `ZoomMultistompStudioImportAdapter` (`.zptc`), and `RawSysExImportAdapter` (Zoom `0x45` 989-byte / `64 12 01`, Line 6 `0x02` 170/169-byte, and multi-message `.syx` streams).
  * Added `ImportFileSystem` (`LocalImportFileSystem` backed by `dart:io` + `InMemoryImportFileSystem` for deterministic widget tests).
- [x] **Responsive Import Dialog & Controller Integration (`lib/features/library/`):**
  * Built `PatchImportDialog` with File & Folder Browser tab (quick locations `SignalChainExports`, `Documents`, `Home`, directory navigation, extension filter, "Import Folder"), Paste JSON / SysEx tab ("Paste from Clipboard"), Preview & Selection pane with format/device badges, per-patch checkboxes, and mismatch/error banners.
  * Wired `PatchLibraryController.importEntries` with collision-safe ID generation and `PatchImportDialog` into `PatchLibraryDrawerOrPanel`.
  * Handled mismatched "Load into Editor" cleanly: auto-switches offline `activeFamily` when disconnected, locks `activeFamily` with warning when connected.
- [x] **Unit & Widget Tests:**
  * Added `test/core/import/patch_importer_test.dart` (round-trip & malformed-input unit tests) and `test/features/library/patch_import_dialog_test.dart` (FakeAsync-safe widget tests), and updated `test/widget_test.dart`.

---

### 🟢 Milestone 12: External Format Export & Interoperability
*Status:* **Completed**
- [x] **Export Adapter Architecture (`lib/core/export/`):**
  * Implemented `ExportFormat`, `ExportPayload`, `ExportAdapter`, and `ExportAdapterRegistry` with zero external pub dependencies.
  * Added 5 format serializers: `NativeJsonExportAdapter` (`.json`), `ZoomPtcfExportAdapter` (848-byte `.zptc`), `SymbiosisExportAdapter` (model-suffixed `.60bp.zptc` / `.50gp.zptc` / `.70cdrp.zptc` / `.200dp.zptc` and batch folder exports), `ZoomMultistompStudioExportAdapter` (`.zptc`), and `RawSysExExportAdapter` (`.syx` for Zoom 989-byte `0x45` and Line 6 170-byte `0x02`).
  * Implemented pure `dart:io` `ExportFileWriter` targeting OS-appropriate `SignalChainExports` directories.
- [x] **XDG / AppData Preferences Persistence (`lib/core/storage/`):**
  * Added `AppPreferencesRepository`, `InMemoryPreferencesRepository`, and `FileSystemPreferencesRepository` (atomic write-temp-then-rename `preferences.json`) wired into `PatchLibraryController` and `lib/main.dart`.
- [x] **Responsive Export Dialog & UI Integration (`lib/features/library/`):**
  * Built `PatchExportDialog` with format dropdown, "Set as default format" checkbox, editable filename/folder name, Line 6 compatibility filtering/skipped-item warnings, clipboard copy, and file/folder save.
  * Wired into `PatchLibraryDrawerOrPanel` (single-patch and full-library export) and `HardwareBankBrowserWidget` (bank backup export).
- [x] **Unit & Widget Tests:**
  * Added `test/core/export/export_adapters_test.dart`, `test/core/storage/preferences_repository_test.dart`, and `test/features/library/patch_export_dialog_test.dart`.

---

### 🟢 Milestone 11: Responsive & Adaptive UI Polish
*Status:* **Completed**
- [x] **Responsive Breakpoints & Adaptive Workspace (`lib/features/theme/responsive_layout.dart`, `lib/main.dart`):**
  * Introduced `ResponsiveLayoutMetrics` with `compact` (`< 600px`), `medium` (`600–1024px`), and `expanded` (`> 1024px`) breakpoints plus `isShortEditorBody(availableBodyHeight < 440)`.
  * Collapsed `PatchLibraryDrawerOrPanel` into a slide-over `endDrawer` (`min(360px, 88% width)`) on compact/medium viewports (`<= 1024px`), while keeping `SlotInspectorWidget` and `EffectBankPaletteWidget` side-by-side on medium/tablet screens (`width >= 700px` and non-short, e.g., Fire HD 10 `1024x600`).
  * Replaced `TabBarView` on narrow/short screens with an explicit `INSPECTOR | EFFECT PALETTE` segmented tab bar and unified vertical `SingleChildScrollView` on short landscape / keyboard-resized viewports (`844x390`, `390x420`).
- [x] **Wrapping Toolbars, Unbounded-Height Inspector/Palette & Touch Ergonomics:**
  * Updated `ConnectionBarWidget` and `PatchMetadataHeaderWidget` from horizontal scroll clipping to responsive `Wrap` layouts with ellipsized port dropdowns and larger touch constraints.
  * Removed outer fixed `height: 255` on `SignalChainStripWidget` and adapted strip height (`156px` compact/short vs. `172px` desktop), enlarged slot/bank/tempo/discrete-knob touch targets, and scaled palette grid `mainAxisExtent` (`76 * textScale`).
  * Added `LayoutBuilder` `hasBoundedHeight` support in `SlotInspectorWidget` and `EffectBankPaletteWidget`, and switched `Draggable` to `LongPressDraggable` on Android/iOS touch platforms while preserving immediate `Draggable` on desktop.
- [x] **Keyboard-Safe & Viewport-Clamped Dialogs:**
  * Made `EffectPickerDialog` (`CustomScrollView` fallback on short heights, `Flexible` title text, compact `insetPadding`), `WriteToSlotDialog` (`SingleChildScrollView`, `Expanded` title), and `PatchLibraryDrawerOrPanel` Import/Export dialogs viewport-clamped and overflow-free.
- [x] **Static Analysis & Targeted Responsive/UI Verification:**
  * `flutter analyze --no-pub`: **0 issues found**.
  * Targeted UI & responsive test suites (`test/features/responsive_layout_test.dart`, `test/widget_test.dart`, `test/drag_drop_editor_test.dart`, `test/hardware_bank_widget_test.dart`, `test/controllers_and_ui_test.dart`, `test/features/ui_accuracy_and_knob_test.dart`): **43 tests passing (100%)** covering `390x844`, `844x390`, `390x420`, `844x240`, `1024x600`, `1440x900`, `720x540`, `500x450`, and Android vs. Linux drag behavior.

---

### 🟢 Milestone 10: Platform Expansion & Multi-Device Support
*Status:* **Completed**
- [x] **Step 1: Native Android USB MIDI Transport (Hardware-Verified):**
  * Implemented Kotlin `android.media.midi.MidiManager` bridge in `MainActivity.kt` with 256-byte outgoing SysEx chunking paired with `AndroidMidiTransport` (`lib/src/transport/android_midi_transport.dart` & `lib/core/midi/android_midi_transport.dart`) providing `_rxBuffer` incoming SysEx stitching and MIDI framing, wired into `lib/main.dart`.
  * Covered by unit tests in `test/core/midi/android_midi_transport_test.dart` (5 tests covering port discovery, connect, send, 989-byte chunked SysEx reassembly, and 2/3-byte PC/CC extraction).
  * Physically tested and verified over USB OTG on a **Fire HD 10** tablet and a **Pixel 10 Pro XL** phone connected to a physical **Zoom MS-60B+**.
- [x] **Step 2: Expanded Zoom MS Plus Catalogs (All 4 Pedals):**
  * Vendored Zoom MS Plus reference JSON/JS definitions into `tool/reference/` (`MS-50G+`, `MS-60B+`, `MS-70CDR+`, `MS-200D+` including `zoom-effect-ids-full-names-ms200dp.js`).
  * Refactored pure-Dart `tool/generate_zoom_catalog.dart` (no `package:flutter` dependency) to ingest both CSV and JSON/JS definitions and generate typed catalogs for **MS-60B+ (98 effects)**, **MS-50G+ (106 effects)**, **MS-70CDR+ (150 effects)**, and **MS-200D+ (224 effects)**.
  * Wired per-pedal resolution into `ZoomMsPlusCatalog`, `EffectCatalogRegistry`, `ZoomMsPlusProtocol`, and `StudioTheme` while keeping MS-60B+ lookups backward-compatible.
  * Expanded `test/zoom_full_catalog_test.dart` to verify exact effect counts (98, 106, 150, 224) and parameter lookup integrity across all four pedals.
- [x] **Step 3: Line 6 Bass POD Pro Hardware Spec Baseline:**
  * Aligned `Line6BassPodProProtocol`, `Line6BassPodProCatalog`, `DeviceFamily.line6BassPodPro` (`totalMemorySlots = 36`, 1A–9D), and mock responders in `lib/main.dart` with verified firmware 1.40 hardware captures: Universal Identity Reply (`00 01 0C` manufacturer / USB Vendor `0x0E41`, `02 00` family code), `0x02` SysEx family byte, 80-byte MSB-first nibble-packed program/edit dumps (169/170 bytes), 16 amp models, 16 cabinet models, Compressor/Noise Gate, 16 effects, and verified hardware CCs.
  * Updated and expanded `test/protocols/line6_bass_pod_pro_protocol_test.dart`, `test/protocol_bank_test.dart`, `test/protocols/catalogs/effect_catalog_test.dart`, and `test/features/patch_editor_controller_test.dart` including decoding the verbatim firmware 1.40 `"Eighties"` edit-buffer capture.
- [x] **Static Analysis & Targeted Verification:**
  * `flutter analyze --no-pub`: **0 issues found**.
  * Targeted test suites (`zoom_full_catalog_test.dart`, `effect_catalog_test.dart`, `line6_bass_pod_pro_protocol_test.dart`, `protocol_bank_test.dart`, `patch_editor_controller_test.dart`, `android_midi_transport_test.dart`, `patch_library_repository_test.dart`, `widget_test.dart`): **84 tests passing (100%)**.

---

### 🟢 Milestone 9: Platform Packaging & Release Distribution
*Status:* **Completed**
- [x] **Linux Packaging & Desktop Integration:**
  * Created standard XDG desktop entry `linux/packaging/signal-chain.desktop` (`Categories=AudioVideo;Audio;Midi;`).
  * Added AppImageHub (`appimage.github.io`) compliant AppStream MetaInfo XML `linux/packaging/io.github.bassmannate.signal_chain.appdata.xml` (`<id>`, `<metadata_license>FSFAP</metadata_license>`, `<project_license>MIT</project_license>`, `<name>`, `<summary>`, `<description>`, `<developer>`, `<url type="homepage">`, `<launchable type="desktop-id">signal-chain.desktop</launchable>`, `<provides>`, `<content_rating>`, and release tags).
  * Designed scalable SVG app icon `linux/packaging/signal-chain.svg` and generated high-resolution 256x256 PNG asset `linux/packaging/signal-chain.png`.
  * Created Debian package generator script `tool/package_linux_deb.sh` bundling the release binary, icons, desktop entry, and declaring `alsa-utils` (`amidi`) and `libgtk-3-0` in `Depends`.
  * Created AppImage packaging script `tool/package_linux_appimage.sh` assembling AppDir layout, copying AppStream XML to `usr/share/metainfo/`, and setting up `AppRun` launcher.
  * Created local user installation script `tool/install_linux_desktop.sh` installing directly into `~/.local/lib/signal-chain`, `~/.local/bin`, and `~/.local/share/applications` without requiring root permissions.
  * Updated `.gitignore` to exclude all Linux/Windows release outputs and staging artifacts (`dist/`, `AppDir/`, `*.AppImage`, `*.deb`, `*.zip`, `*.tar.gz`, `*.tar.xz`, and `tool/appimagetool`).
- [x] **Android USB Host & MIDI Configuration:**
  * Added `android.hardware.usb.host` and `android.software.midi` feature flags in `android/app/src/main/AndroidManifest.xml`.
  * Added `android.hardware.usb.action.USB_DEVICE_ATTACHED` intent filter and metadata.
  * Created `android/app/src/main/res/xml/device_filter.xml` specifying Zoom Corporation (`vendor-id="5766"` / `0x1686`) and Line 6 (`vendor-id="3649"` / `0x0E41`).
- [x] **Windows Packaging Configuration:**
  * Updated `windows/runner/Runner.rc` with official application branding, company name ("Signal Chain Contributors"), and description.
  * Created PowerShell distribution script `tool/package_windows_zip.ps1` for assembling clean portable release ZIP archives.
- [x] **Automated GitHub Release Workflow (`.github/workflows/release.yml`):**
  * Configured `v*.*.*` tag-triggered CI/CD workflow with `verify` (`flutter analyze --no-pub` & `flutter test --no-pub`), `build-linux` (`./tool/package_linux_deb.sh` + `./tool/package_linux_appimage.sh` outputting `dist/*.deb` & `dist/*.AppImage`), `build-android` (`app-release.apk`), `build-windows` (`tool/package_windows_zip.ps1` outputting `dist/*.zip`), `SHA256SUMS.txt` generation, and `softprops/action-gh-release@v3`.
- [x] **Targeted Unit Test Suites (100% passing):**
  * `test/packaging_config_test.dart` (5 tests verifying desktop launcher, AppStream MetaInfo XML fields, executable script permissions, Android features, USB filter VIDs, and Windows PowerShell packaging script).
  * Full project test suite: 219 tests passing across all suites (`flutter test --no-pub`).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.11: Linux ALSA Warm-Restart Reliability & Handshake Pacing
*Status:* **Completed**
- [x] **Linux ALSA RawMIDI Orphaned Process Cleanup & Port Drain (`LinuxAlsaMidiTransport`):**
  * Discovered that restarting the application while the Zoom MS-60B+ remains plugged in could leave orphaned `amidi -p <port> -d` processes holding the ALSA RawMIDI node, splitting or stealing incoming SysEx dumps across app runs.
  * Added proactive process cleanup before binding: terminates any stale `amidi` listeners on the target port via `pkill -9 -f "amidi.*$portId"` when running in production Linux environments.
  * Added port drain window: upon starting the listener process, discards and clears any stale or partial bytes queued in the ALSA kernel buffer for 50ms (0ms in automated tests) before returning to caller, ensuring the message reassembly buffers are 100% clean.
  * Enhanced process termination in `disconnect()`: sends `SIGTERM`, waits up to 150ms, and escalates to `SIGKILL` if the process remains stubborn.
- [x] **Warm Handshake Pacing & Sequenced Patch Pull (`DeviceConnectionController`):**
  * Prevented packet flooding on pedal reconnect: added a 25ms inter-command pacing delay (0ms under `FLUTTER_TEST`) between initialization messages (`0x53` -> `0x50` -> `0x33`) and before `64 13`.
  * Sequenced initial current patch request (`buildRequestCurrentPatchMessage`): awaits the incoming `64 12 01` patch dump via `sendSysExAndWait` with an 800ms timeout (50ms under `FLUTTER_TEST`).
  * Added single retry: if the initial attempt times out, retries once before proceeding, preventing missed edit buffer loads during warm pedal reconnects.
  * Eliminated collision with background bank sync: `syncDeviceBank()` is strictly deferred until the current patch request completes or finishes its retry.
- [x] **Bank Slot Request Retry Guard (`syncDeviceBank`):**
  * Wrapped individual memory slot requests (`0x46`) in a retry loop: if a slot read times out, retries once before marking the slot descriptor loaded but empty.
  * Added inter-slot pacing delay in the sync loop to avoid overflowing the pedal's internal flash memory controller during bulk 100-slot scans.
- [x] **Unit & Widget Test Suites (100% passing):**
  * `test/core/midi/linux_alsa_midi_transport_test.dart` (13 tests, +3 tests for `pkill` cleanup, port drain discard, and `SIGKILL` escalation).
  * `test/features/device_connection_controller_test.dart` (3 tests, newly created suite verifying pacing, `64 13` timeout retry, `0x46` timeout retry, and sequential ordering).
  * `test/hardware_bank_widget_test.dart` (12 tests).
  * Full project test suite: 214 tests passing across all suites (`flutter test --no-pub`).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.10: Zoom MS Plus Initial Active Slot Identification (Opcode 0x33 & Deterministic Bank Signature Fallback)
*Status:* **Completed**
- [x] **Protocol Forensics & Root Cause Discovery:**
  * Analyzed initial connection SysEx sequence vs `ZoomDevice.js`.
  * Identified that `64 12 01` (PTCF edit buffer dump) contains no memory slot number in its header, causing `Patch.programNumber` to initialize as `null`.
  * As a consequence, the Hardware Bank sidebar displayed no active slot highlight on connect, and "Write to Slot..." defaulted to slot `001` (index 0).
- [x] **Opcode `0x33` Hardware Query (`ZoomMsPlusProtocol` & `DeviceProtocol`):**
  * Added `buildCurrentSlotRequest()` returning `F0 52 00 6E 33 F7` (`cmdRequestBankAndProgram = 0x33`).
  * Appended `0x33` to `ZoomMsPlusProtocol.buildInitSequence()` (`0x53` -> `0x50` -> `0x33`) to request the selected bank and slot immediately upon connection.
  * Successfully routes both `64 26 00 00` SysEx and Bank Select CC (`B0 00` / `B0 20`) + Program Change (`C0`) to `setActiveHardwareSlotIndex`.
- [x] **Deterministic Bank Signature Fallback Heuristic (`Patch.isSignatureMatch`):**
  * Added `Patch.isSignatureMatch(target, candidate, {bool matchParameters = true})` to robustly match presets by name, slot count, effect IDs, bypass states, and parameter values.
  * As `0x45` memory slots stream in during `syncDeviceBank`, if `activeHardwareSlotIndex` is not yet set, the engine evaluates incoming bank slots against the initial edit buffer and locks `activeHardwareSlotIndex` onto the matching slot.
  * Symmetrically checks already-synced slots if the `64 12 01` dump arrives after bank sync has commenced.
- [x] **Controller & UI Layer Pre-Selection:**
  * Added `activeHardwareSlotIndex` getter and `setActiveHardwareSlotIndex(slotIndex)` in `DeviceConnectionController`.
  * Added `setHardwareSlotIndex(slotIndex)` in `PatchEditorController` to associate the active preset with its hardware slot without marking it dirty.
  * In `applyExternalHardwareUpdate`, preserved known slot index during unsolicited edit buffer dumps (`64 12 01`) so `programNumber` is never reset to `null`.
  * `HardwareBankBrowserWidget` inspects `patch.programNumber ?? activeHardwareSlotIndex` and immediately highlights the slot as `ACTIVE IN EDITOR`.
  * `WriteToSlotDialog` pre-selects `activeHardwareSlotIndex` by default in the slot dropdown.
- [x] **Unit & Widget Test Suites (100% passing):**
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (31 tests, +7 tests for `buildCurrentSlotRequest` and `Patch.isSignatureMatch`).
  * `test/features/patch_editor_controller_test.dart` (15 tests, +3 tests for `setHardwareSlotIndex`, unassigned slot assignment, and slot preservation).
  * `test/hardware_bank_widget_test.dart` (12 tests, +2 tests for hardware slot notification and deterministic bank signature fallback pre-selection).
  * Full project test suite: 208 tests passing across all suites (`flutter test --no-pub`).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.9: Zoom MS Plus Live Structural Chain Sync (Reorder, Swap, Add, Remove & Dynamic PRM2 Bitmasks)
*Status:* **Completed**
- [x] **Protocol Forensics & Root Cause Discovery (`zoom-explorer`):**
  * Discovered that opcode `64 12 01` (PTCF edit buffer dump) is strictly device-to-host; transmitting it to the pedal in live edit mode is ignored by DSP/display and triggers an echo loopback dump that reverts local app state.
  * Identified that live structural edits on Zoom MS Plus (`0x6E`) operate exclusively via parameter opcodes (`64 20 00`):
    - `paramNumber = 1`: Sets 32-bit DSP algorithm ID packed as 5 7-bit bytes (`buildEffectTypeMessage`), supporting `effectId = 0` to empty/clear slots.
    - `paramNumber = 0`: Bypass state (`00` bypassed, `01` active).
    - `paramNumber = paramIndex + 2`: Knob parameter values.
    - `64 20 00 64 01 <slotIndex>`: Focuses physical LCD cursor on active slot.
- [x] **Protocol Layer Implementation (`ZoomMsPlusProtocol` & `DeviceProtocol`):**
  * Added `buildEffectTypeMessage(int slotIndex, int effectId)` implementing `64 20 00 <slotIndex> 01 <5 bytes 7-bit dspId>`.
  * Added `buildSlotSyncSequence(int slotIndex, EffectSlot slot)` sequencing: Effect ID, Bypass, mapped parameters, and trailing hidden parameters (`rawTrailingValues`).
  * In `encodePtcf`, added dynamic calculation for PRM2 bitmasks: Preamp (`byte 20`, `(preampBits & 0x3F) << 1`), BPM tempo-sync (`bytes 21-22`), Line Selector (`bytes 22-23`), and cursor slot (`byte 10`).
- [x] **Controller Layer & State Protection (`PatchEditorController`):**
  * Added `swapEffectSlots(int indexA, int indexB)` for card-on-card drops and nudge buttons.
  * Corrected `reorderEffectSlots(int fromIndex, int toIndex)` index adjustment (`fromIndex < toIndex ? toIndex - 1 : toIndex`).
  * Replaced `64 12 01` dump in `_syncStructureToDevice` with live `buildSlotSyncSequence` bursts and `buildSlotFocusMessage`.
  * Added `_isSyncingStructure` lock and dirty-state guards in `applyExternalHardwareUpdate` to prevent incoming ACK echoes or unsolicited patch dumps from overwriting user edits during structural modifications.
- [x] **UI Layer Alignment (`SignalChainStripWidget`):**
  * Routed card-on-card drops and nudge buttons (`<` / `>`) to `swapEffectSlots`.
  * Routed inter-slot insertion zones to `reorderEffectSlots`.
  * Fixed `onWillAcceptWithDetails` boundary condition in `_buildInsertionZone` to permit adjacent moves across RTL boundaries.
- [x] **Unit & Widget Test Suites (100% passing):**
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (24 tests, +3 tests for `buildEffectTypeMessage`, `buildSlotSyncSequence`, and dynamic `PRM2` bitmasks).
  * `test/drag_drop_editor_test.dart` (10 tests, updated for `swapEffectSlots` and `reorderEffectSlots` live `64 20 00` dispatch).
  * Full test suite: 196 tests passing across all suites (`flutter test --no-pub`).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.8: Zoom MS Plus Hardware Slot Write Protocol Alignment & ACK Verification
*Status:* **Completed**
- [x] **Deep Protocol Forensics vs `zoom-explorer`:**
  * Analyzed `ZoomDevice.js`, `ZoomPatch.js`, `tools.js`, and `miditools.js` against ALSA RawMIDI binary disassembly of `/usr/bin/amidi`.
  * Identified the requirement of fixed 848-byte (`0x0350`) unpacked PTCF slot payload buffer length on Zoom MS Plus hardware.
  * Verified opcode `0x45 0x00 0x00` writes directly without requiring PC Mode `0x52` or parameter edit enable/disable cycles.
  * Confirmed Zoom hardware Success ACK packet: `F0 52 00 <familyIdByte> 00 00 F7`.
- [x] **Binary Framing & Checksum Fixes (`ZoomMsPlusProtocol`):**
  * Updated `buildSavePatchToSlotMessage` to zero-pad unpacked PTCF data to `msPlusPtcfSlotLength` (848 bytes).
  * Set length fields strictly to LSB `0x50`, MSB `0x06` ($848$).
  * Packed all 848 bytes into 970 bytes of 7-bit MIDI data.
  * Computed inverted CRC32 ($\sim\text{CRC32}$) across the complete 848-byte padded buffer.
  * Eliminated the trailing `0x00` padding byte before `0xF7` (message strictly ends after 5 CRC bytes, yielding exactly 989 SysEx bytes).
  * Applied the same length padding, PRM2 volume ($100$), edit slot bit pattern, and CRC framing to edit buffer updates (`0x64 0x12 0x01`).
  * Implemented `isSuccessAck(MidiMessage message)` in `DeviceProtocol` and `ZoomMsPlusProtocol`.
- [x] **Bidirectional ACK Verification & Dialog Guardrails:**
  * Added `MidiTransport.sendRequest` convenience method.
  * Updated `PatchEditorController.savePatchToDeviceSlot` to await hardware ACK response (`F0 52 00 6E 00 00 F7`) with a 2500ms timeout when communicating with physical devices, maintaining seamless mock compatibility for `MockMidiTransport`.
  * Guarded `WriteToSlotDialog` to keep the dialog open on timeout/rejection and display the error message rather than falsely showing a success snackbar.
- [x] **Unit & Widget Test Suites (100% passing):**
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (21 tests).
  * `test/protocol_bank_test.dart` (13 tests).
  * `test/features/patch_editor_controller_test.dart` (12 tests).
  * `test/hardware_bank_widget_test.dart` (9 tests).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 1: Project Scaffolding, Domain Models & Core MIDI Transport Abstraction
*Status:* **Completed**
- [x] **Stage 0:** Workspace audit & clean baseline analysis.
- [x] **Stage 0:** Foundational documentation scaffolding (`PROJECT_CONTEXT.md`, `SPEC.md`, `STATUS.md`).
- [x] **Stage 0:** Clean directory structure scaffolding (`lib/core/midi/`, `lib/protocols/`, `lib/models/`, `lib/features/`).
- [x] Implement core MIDI abstract contracts:
  * `MidiPortDescriptor` (id, name, manufacturer, isInput, isOutput, equality, toString).
  * `MidiMessage` (`Uint8List` data, timestamp, `isSysEx`, `isControlChange`, `isProgramChange`, factories `sysEx`, `controlChange`, `programChange`, byte equality).
  * `MidiTransport` abstract interface (port listing, connection lifecycle, send, `sendSysExAndWait`, dispose).
- [x] Implement `MockMidiTransport` for deterministic unit testing and hardware simulation:
  * Port listing and connection management.
  * `sentMessages` recording and assertion helpers.
  * `simulateIncomingMessage` stream injection.
  * Bidirectional auto-responder registration (`registerResponder`).
  * `sendSysExAndWait` response matching and timeout handling.
- [x] Implement core domain models:
  * `DeviceFamily` enum (`zoomMs50gPlus`, `zoomMs60bPlus`, `zoomMs70cdrPlus`, `zoomMs200dPlus`, `line6BassPodPro`, `unknown`).
  * `ParameterDescriptor` and `ParameterValue` (ranges, normalized values, discrete labels, formatted display strings).
  * `EffectSlot` (slotIndex, effectId, effectName, isEnabled, parameters, copyWith).
  * `Patch` (id, name, deviceFamily, programNumber, slots, metadata, copyWith).
- [x] Comprehensive unit test suites (100% passing):
  * `test/core/midi/midi_transport_test.dart` (12 tests).
  * `test/models/models_test.dart` (6 tests).
  * `test/widget_test.dart` (app smoke test).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 2: Pure Dart Protocol & SysEx Engine
*Status:* **Completed**
- [x] **Core SysEx Utilities (`lib/protocols/sysex_codec.dart`):**
  * Byte packing/unpacking: 7-bit to 8-bit (`pack8BitTo7Bit`, `unpack7BitTo8Bit`) with MSB-header grouping.
  * 4-bit nibble packing/unpacking (`packNibbles`, `unpackNibbles`).
  * Big-endian bitfield extraction and insertion (`getBits`, `setBits`).
  * IEEE 802.3 CRC32 calculation and Zoom 5-byte 7-bit CRC generator (`calculateZoom7BitCrc`).
  * Framing helpers (`isSysEx`, `isIdentityReply`).
- [x] **Device Protocol Abstract Contract (`lib/protocols/device_protocol.dart`):**
  * Abstract interface defining identity matching, initialization sequences, current patch and memory slot requests, bidirectional patch encoding/decoding, and real-time parameter change handling.
- [x] **Zoom MS Plus Series Protocol (`lib/protocols/zoom_ms_plus_protocol.dart`):**
  * Support for Zoom MS-50G+, MS-60B+, MS-70CDR+, MS-200D+ (`0x52` manufacturer, `0x6E 0x00` family).
  * Parameter edit mode enable (`0x50`) / disable (`0x51`) and PC mode enable (`0x52`) framing.
  * Current patch (`64 13` request / `64 12 01` dump) and memory slot (`46 00 00` request / `45 00 00` dump) handling.
  * PTCF 8-bit chunk parser and serializer (`PTCF`, `NAME`, `EDTB`, `PRM2`, `TXE1`).
  * 24-byte EDTB reversed bitfield mapping (1-bit enabled, 29-bit DSP algorithm ID, 12-bit and 8-bit parameter values).
  * Real-time parameter edit SysEx generator (`64 20 00`) and hardware feedback parser (`64 20 01`).
- [x] **Line 6 Bass Pod Pro Protocol (`lib/protocols/line6_bass_pod_pro_protocol.dart`):**
  * Line 6 3-byte SysEx header framing (`F0 00 01 0C 01 ... F7`).
  * Edit buffer dump request (`F0 00 01 0C 01 00 F7`) and program dump request (`F0 00 01 0C 01 01 <prog> F7`).
  * 72-byte edit buffer parser & serializer (Amp, Cabinet, Compressor, Modulation/FX slots, 16-char ASCII patch name).
  * Real-time Continuous Controller (CC) modulation mapping (Drive CC#4, Bass CC#14, Mid CC#15, Treble CC#16, Chan Vol CC#17, Amp CC#12, Cab CC#13, Comp CC#64, FX CC#11/19).
  * Program Change (PC 0–127) memory recall mapping.
- [x] **Comprehensive Protocol Unit Test Suites (100% passing):**
  * `test/protocols/sysex_codec_test.dart` (16 tests).
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (13 tests).
  * `test/protocols/line6_bass_pod_pro_protocol_test.dart` (10 tests).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 3: Effect Catalogs, Patch Serialization & Local Persistence Layer
*Status:* **Completed**
- [x] **Deterministic JSON Serialization for Domain Models (`lib/models/`):**
  * `DeviceFamily`: Stable string serialization (`toJson()`) and fallback to `DeviceFamily.unknown` (`fromJson()`).
  * `ParameterDescriptor` & `ParameterValue`: Symmetrical `toJson()` / `fromJson()` with range, step, unit, and discrete label list preservation.
  * `EffectSlot`: Symmetrical `toJson()` / `fromJson()`.
  * `Patch`: Rich metadata support with `tags` (`List<String>`), `author` (`String?`), `notes` (`String?`), and `updatedAt` (`DateTime?`), full `copyWith` support, and value equality.
- [x] **Effect & Parameter Metadata Catalogs (`lib/protocols/catalogs/`):**
  * `EffectDefinition` immutable model and `EffectCatalogRegistry` lookup service with hex normalization and clean fallback definitions.
  * `ZoomMsPlusCatalog`: Core MS-60B+ and MS Plus effects extracted across 11 categories (Dynamics, Filter/EQ, Drive, Preamp, Amp Models, Modulation, Pitch, Synth, SFX, Delay, Reverb) with complete parameter definitions and discrete labels.
  * `Line6BassPodProCatalog`: 16 Amp models, 8 Cabinet models, Compressor block, and 8 Modulation/Delay effects.
  * Bidirectional catalog lookup integration in `ZoomMsPlusProtocol` and `Line6BassPodProProtocol`.
- [x] **Local Storage Persistence Layer (`lib/core/storage/`):**
  * `PatchLibraryRepository` abstract contract with search filtering, tag matching, CRUD operations, JSON import/export, and raw SysEx import/export.
  * `InMemoryPatchLibraryRepository`: Deterministic in-memory repository for unit testing and preview states.
  * `FileSystemPatchLibraryRepository`: Pure `dart:io` repository with atomic write-via-temp-file safety (`.tmp_<timestamp>` rename) and disk-level `.json` and `.syx` import/export.
- [x] **Comprehensive Unit Test Suites (100% passing):**
  * `test/models/models_test.dart` (11 tests, +5 tests for JSON round-trip and metadata).
  * `test/protocols/catalogs/effect_catalog_test.dart` (12 tests).
  * `test/core/storage/patch_library_repository_test.dart` (14 tests).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 4: Application State Controllers & Cross-Platform Signal Chain UI
*Status:* **Completed**
- [x] **Zero-Dependency State Layer (`lib/features/` via Flutter `ChangeNotifier`):**
  * `DeviceConnectionController`: Port discovery, connection lifecycle, Universal Identity Request handshake with fallback heuristics, hardware init sequence dispatch, and protocol resolution (`ZoomMsPlusProtocol` & `Line6BassPodProProtocol`).
  * `PatchEditorController`: Live patch editing, slot selection, dirty state tracking, hardware patch pull (`pullCurrentPatch`), push (`pushPatchToDevice`), slot bypass toggling (`toggleSlotEnabled`), algorithm swapping (`changeSlotEffect`), real-time parameter tweaking (`updateParameter`), and bidirectional incoming hardware sync.
  * `PatchLibraryController`: Local preset management wrapping `PatchLibraryRepository`, text search, `DeviceFamily` filter chips, tag filtering, CRUD operations, and JSON/SysEx import/export.
- [x] **Studio Dark-Mode UI Components (`lib/features/` & `lib/main.dart`):**
  * `StudioTheme`: High-contrast dark studio palette with category accent colors (Dynamics, Filter/EQ, Drive, Amp/Cab, Modulation, Delay/Reverb, Pitch/Synth).
  * `ConnectionBarWidget`: Status badge, MIDI port dropdown, device family picker, "Pull Patch" / "Push Patch" sync actions, and "Save to Library" button.
  * `SignalChainStripWidget`: Horizontal pedalboard stompbox chain with slot index, category badge, effect name, interactive Bypass/Enable LED switch, and selection highlight.
  * `SlotInspectorWidget`: Parameter inspector with effect algorithm dropdown populated from `EffectCatalogRegistry`, discrete label dropdowns, continuous sliders, and real-time updates.
  * `PatchLibraryDrawerOrPanel`: Responsive preset library browser (side panel on desktop >= 900px, endDrawer on compact screens).
  * `SignalChainApp` entry point pre-wired with simulated virtual ports (`Zoom MS-60B+ (Simulated)` & `Line 6 Bass Pod Pro (Simulated)`) and pre-seeded preset repository.
- [x] **Targeted Unit & Widget Test Suites (100% passing):**
  * `test/features/patch_editor_controller_test.dart` (7 tests).
  * `test/features/patch_library_controller_test.dart` (8 tests).
  * `test/widget_test.dart` (2 comprehensive desktop wide and mobile compact widget tests).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 5: Native Platform MIDI Transport, Composite Hardware/Simulation Bridge & Persistent Storage Wiring
*Status:* **Completed**
- [x] **Zero-Dependency Linux ALSA RawMIDI Transport (`lib/core/midi/linux_alsa_midi_transport.dart`):**
  * Hardware port discovery parsing `amidi -l` with device name, port ID (`hw:X,Y,Z`), and direction (`I`/`O`/`IO`) extraction.
  * Robust fallback discovery scanning `/proc/asound/cards` and `/dev/snd/midiC*D*`.
  * Background process listener (`amidi -p <port> -d`) with hex stream state machine for assembling fragmented SysEx (`F0 ... F7`), Continuous Controller (`B0 cc vv`), and Program Change (`C0 pp`) messages without data loss.
  * Outbound transmission formatting uppercase hex arrays for `amidi -p <port> -S "<hex>"`.
  * Injectable `ProcessRunner` and `ProcessStarter` for deterministic, sandboxed unit testing without native OS dependencies.
- [x] **Composite MIDI Transport Architecture (`lib/core/midi/composite_midi_transport.dart`):**
  * Unified aggregation over arbitrary child transports (e.g. `LinuxAlsaMidiTransport` + `MockMidiTransport`).
  * Aggregated port discovery with automatic routing of `connect()`, `send()`, `onMessageReceived`, and `disconnect()` to the active transport.
- [x] **Persistent Storage Wiring & Starter Seed (`lib/main.dart`):**
  * Platform-appropriate preset storage directory resolution (`$XDG_DATA_HOME/signal_chain_flutter/presets`, `%APPDATA%/signal_chain_flutter/presets`, etc.) with graceful fallback to `InMemoryPatchLibraryRepository`.
  * Safe starter preset seeding on first launch when repository is empty.
  * Seamless test/runtime bifurcation preserving offline deterministic widget test execution.
- [x] **Preset Import/Export Dialogs (`lib/features/library/patch_library_drawer_or_panel.dart`):**
  * Multi-format "Import JSON / SysEx" dialog supporting raw JSON presets or hex SysEx dumps with auto-detection of device protocol.
  * Tabbed "Export JSON / SysEx" dialog displaying pretty-printed JSON and raw hex dumps with copy-to-clipboard buttons (`Clipboard.setData`).
- [x] **Comprehensive Test Suites (100% passing, 124 total tests):**
  * `test/core/midi/linux_alsa_midi_transport_test.dart` (10 tests).
  * `test/core/midi/composite_midi_transport_test.dart` (8 tests).
  * `test/widget_test.dart` (+1 test for import/export modal workflows, 3 total widget tests).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 6: Full Zoom MS-60B+ / MS Plus Effect Catalog Extraction & Signal Chain Slot Workflows
*Status:* **Completed**
- [x] **Full Zoom MS-60B+ / MS Plus Catalog Extraction (`lib/catalog/`, `tool/`):**
  * Located reference `zoom-effect-mappings-ms60bp.json` and created project reference at `tool/reference/zoom-effect-mappings-ms60bp.json`.
  * Created deterministic, pure-Dart tool script `tool/generate_zoom_catalog.dart` parsing the complete 98-effect MS-60B+ mapping and generating `lib/catalog/zoom_ms_plus_catalog_data.dart`.
  * Extracted all 98 effects across 11 categories: Dynamics, Filter / EQ, Drive / Distortion, Preamp, Amp Model, Modulation, Pitch / Octave, Bass Synth, Special / SFX, Delay, Reverb.
  * Mapped all parameter descriptors with exact min, max, default values, step, and discrete non-numeric value labels (e.g., Attack SLOW/FAST, Ultra, MID-FREQ 32-band steps).
  * Updated `ZoomMsPlusCatalog` in `lib/protocols/catalogs/zoom_ms_plus_catalog.dart` with backward-compatible lookup APIs (`getById`, `getByIntId`, `getByCategory`, `categories`, `search`).
  * Updated `EffectDefinition` with `intEffectId` helper and `dspLoad` metadata support.
- [x] **Signal Chain Slot Operations in `PatchEditorController` (`lib/features/editor/`):**
  * `addEffectSlot({int? index, required dynamic effectId})`: Adds slot with default parameters from `EffectCatalogRegistry`, respecting device max slot limits (e.g. 6 slots on Zoom MS Plus).
  * `removeEffectSlot(int slotIndex)`: Safely removes an effect slot, re-indexes remaining slots, and clamps `selectedSlotIndex`.
  * `moveEffectSlot(int oldIndex, int newIndex)`: Reorders slots in the signal chain and maintains selected slot tracking.
  * `changeSlotEffect(int slotIndex, dynamic newEffectId)`: Hot-swaps slot algorithm by integer DSP ID or hex string and re-populates default parameter descriptors.
  * Live hardware synchronization: Automatic edit buffer dump dispatch (`protocol.encodePatch`) to connected devices on chain structure modifications.
- [x] **Studio UI Enhancements & Modal Effect Picker (`lib/features/editor/`):**
  * `SignalChainStripWidget`: Added Move Left and Move Right buttons, Swap Effect button, Remove Slot action, and "+ Add Effect" card with max slot indicators.
  * `EffectPickerDialog` (`lib/features/editor/effect_picker_dialog.dart`): Modal dialog with live text search, category filter chips (All + 11 categories), parameter count and hex ID badges, and single-click selection.
  * `SlotInspectorWidget`: Added "Browse Effect Catalog" button opening `EffectPickerDialog` alongside existing model dropdown.
- [x] **Comprehensive Test Suites (100% passing, 124 total tests):**
  * `test/zoom_full_catalog_test.dart` (7 tests covering full 98 effects, 11 categories, parameter integrity, search, and family registration).
  * `test/controllers_and_ui_test.dart` (6 tests covering slot addition, removal, reordering, swapping, and widget interactions with `EffectPickerDialog`).
- [x] Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

---

### 🟢 Milestone 7: Hardware Patch Memory Bank Protocol, Patch Metadata Controls & Hardware Bank Browser UI
*Status:* **Completed**
- [x] **Part 1: Hardware Patch Memory Bank Protocol (0–99 Slots):**
  * `ZoomMsPlusProtocol`: Memory slot read request (`46 00 00 <bank_lsb> <bank_msb> <prog_lsb> <prog_msb>`) and save dump message (`45 00 00` with bank/prog offset, length, 7-bit packed PTCF, CRC, 00, F7).
  * `Line6BassPodProProtocol`: Program dump request (`0x01`) and program memory dump write.
  * `BankSlotDescriptor` model representing remote hardware patch indices, empty/loaded flags, bank/program numbers (`1-1` to `10-10`), and formatted slot labels (`#00 (1-1)`).
  * `DeviceConnectionController.syncDeviceBank`: Non-blocking, incremental asynchronous fetch of all 100 persistent slots with live percentage progress, cancellation support, and individual timeout resilience.
  * Direct memory slot loading (`loadPatchFromDeviceSlot`) and hardware slot write SysEx dispatch (`savePatchToDeviceSlot` via `sendSysEx` / `send`) in `PatchEditorController`.
  * Added `MidiTransport.sendSysEx(MidiMessage message)` convenience contract across all transport implementations.
- [x] **Part 2: Patch Metadata Controls (Name & Tempo):**
  * `PatchEditorController.updatePatchName(String newName)`: Enforces hardware-specific character limits (10 chars for Zoom MS Plus pedals, 16 for Line 6 Bass Pod Pro), converts invalid/unprintable ASCII characters to spaces, marks patch dirty, and dispatches real-time update to connected device.
  * `PatchEditorController.updatePatchTempo(int bpm)`: Clamps tempo to 40–250 BPM, encodes into Zoom PRM2 subchunk, marks patch dirty, and dispatches real-time sync.
  * `PatchMetadataHeaderWidget`: Real-time name input `TextField`, dirty status badge (`* UNSAVED`), tempo BPM display, increment/decrement buttons (`-1`/`+1 BPM`), tempo slider, and "Write to Slot..." button.
  * `WriteToSlotDialog`: Dedicated modal dialog for selecting destination memory slot (0–99) with overwrite confirmation.
- [x] **Part 3: Hardware Bank Browser UI:**
  * `HardwareBankBrowserWidget`: Dedicated scrollable 100-slot browser displaying slot numbers, names, active editor badges, search/filter bar, one-click load into editor buffer, and slot overwrite action.
  * `PatchLibraryDrawerOrPanel`: Segmented tab toggle switching between `Local Presets` and `Hardware Bank` with zero overflow across desktop and mobile screens.
  * Simulated memory slot responders in `MockMidiTransport` for Zoom MS-60B+ and Line 6 Bass Pod Pro.
- [x] **Part 4: Targeted Unit & Widget Tests + Documentation:**
  * `test/protocol_bank_test.dart` (7 tests verifying SysEx payloads for reading/writing slots 0–99 on Zoom and Line 6, round-trip encoding/decoding, and `BankSlotDescriptor`).
  * `test/patch_metadata_test.dart` (5 tests verifying name length enforcement, character sanitization, tempo boundary clamping 40–250 BPM, and PRM2 persistence).
  * `test/hardware_bank_widget_test.dart` (7 tests verifying `PatchMetadataHeaderWidget`, `HardwareBankBrowserWidget`, slot syncing, loading, and tab switching).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).
  * Comprehensive documentation updates in `PROJECT_CONTEXT.md`, `SPEC.md`, and `STATUS.md`.

---

### 🟢 Milestone 7.5: Live Bidirectional Hardware Sync, Patch Name Extraction, MIDI Auto-Select & Drag-and-Drop Effect Palette
*Status:* **Completed**
- [x] **MIDI Port Auto-Selection (`DeviceConnectionController`):**
  * Auto-scans discovered MIDI ports for known hardware patterns (`ZOOM`, `MS Plus`, `MS-60B`, `MS-50G`, `MS-70CDR`, `MS-200D`, `Bass POD`, `Line 6`).
  * If physical hardware is detected and not currently connected, auto-selects `DeviceFamily`, establishes connection, issues `buildRequestCurrentPatchMessage()`, and triggers background bank name sync.
  * Preserves manual dropdown port selection and simulation fallback in studio UI.
- [x] **Bidirectional Live Hardware-to-App Sync Without Feedback Loops:**
  * Non-blocking raw MIDI streaming with `AlsaRawMidiTransport` (`LinuxAlsaMidiTransport`) reassembling SysEx and standard channel messages (Program Change `0xC0..0xCF`, Control Change `0xB0..0xBF`).
  * `ZoomMsPlusProtocol` handles incoming current patch dumps (`0x28` / `0x64 0x12 0x01` / `0x45 0x00 0x00`), real-time parameter edits (`0x64 0x20` and legacy `0x31`), and Program Change events.
  * Direct unsolicited event routing from `DeviceConnectionController` into `PatchEditorController.applyExternalHardwareUpdate(...)`.
  * Guarantees local UI updates immediately without echoing messages back over MIDI, preventing feedback loops.
- [x] **Accurate Hardware Patch Name Extraction (`ZoomMsPlusProtocol`):**
  * `_cleanName` strips trailing null bytes (`0x00`) and whitespace while preserving printable ASCII characters and internal spaces.
  * Reliable `NAME` subchunk extraction in PTCF parser with fallback marker scanning for malformed or non-contiguous chunks.
  * Decoded names immediately populate `BankSlotDescriptor` in `HardwareBankBrowserWidget` and `PatchMetadataHeaderWidget`.
- [x] **Drag-and-Drop Signal Chain & Effect Bank Palette:**
  * `EffectBankPaletteWidget`: Studio shelf/panel with category filter chips (`All`, `Dynamics`, `Filter`, `Drive`, `Amp`, `Cabinet`, `Modulation`, `SFX`, `Delay`, `Reverb`), live search box, and `Draggable<EffectDragPayload>` cards with click-to-add accessibility.
  * `SignalChainStripWidget`: Slot cards wrapped in `Draggable<SlotReorderPayload>` and `DragTarget<Object>`.
  * Dragging slot A onto slot B calls `patchEditorController.reorderEffectSlots(fromIndex, toIndex)` and synchronizes to hardware.
  * Dragging from Effect Palette onto a slot swaps algorithm (`changeSlotEffect`) and syncs to hardware; dragging onto "+ Add Slot" card inserts algorithm (`addEffectSlot`) and syncs to hardware.
  * Visual hover feedback (`onWillAcceptWithDetails`) with glowing accent borders.
- [x] **Targeted Unit & Widget Test Suites (100% passing):**
  * `test/protocol_bank_test.dart` (10 tests, +3 tests verifying PTCF trailing null byte stripping, Current Patch dumps `0x28`/`0x64 0x12`, and parameter edits `0x31`/`0x64 0x20`).
  * `test/drag_drop_editor_test.dart` (8 tests verifying port auto-selection heuristics, unsolicited updates without echo loop, effect palette rendering, reordering, and slot drops).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8: Zoom MS-60B+ Live Hardware Testing Protocol & UX Bug Fixes
*Status:* **Completed**
- [x] **Bug 1: USB Lock Screen Icon Handshake & Bidirectional Control Fix:**
  * Updated `ZoomMsPlusProtocol.buildInitSequence()` to transmit `0x53` (`cmdPcModeDisable`) first to clear any USB lock screen PC Mode, followed by `0x50` (`cmdParameterEditEnable`) to enable live bidirectional parameter editing and physical pedal control.
  * Completely removed `0x52` (`cmdPcModeEnable`) and `0x51` from the initialization sequence.
  * Verified ALSA transport correctly receives knob turns, effect bypasses, and patch changes without echoing back.
- [x] **Bug 2: USB Hot-Plug Auto-Connect & Bank Sync Isolation:**
  * Added lightweight periodic hot-plug polling (every 2 seconds, disabled in `FLUTTER_TEST`) in `DeviceConnectionController` that auto-connects upon pedal plug-in and cleanly disconnects when unplugged.
  * Isolated memory slot dumps (`0x45 0x00 0x00` / `isSlotPatchDump`) from current edit buffer dumps (`0x64 0x12 0x01` / `0x28` / `isCurrentPatchDump`).
  * Incoming `0x45` responses strictly update `bankSlots[slotIndex]` using `extractSlotIndex(m)` and never overwrite or cycle the active editor patch buffer.
- [x] **Bug 3: Single-Click Responsive Hardware Bank Slot Selection:**
  * Tapping a slot in `HardwareBankBrowserWidget` immediately loads the pre-cached patch from `bankSlots` on single click with zero lag and without sending slot-write commands (`0x45`).
  * If uncached, queries hardware using targeted `sendSysExAndWait` matcher validating slot index.
  * Transmits standard Zoom slot switch messages (Bank Select CC 0, CC 32, and Program Change) to update the pedal's active slot.
- [x] **Bug 4: Inter-Slot Signal Chain Drag-and-Drop Insertion:**
  * Added `insertEffectSlotAt(int index, EffectCatalogEntry entry)` to `PatchEditorController`.
  * Implemented dedicated `DragTarget<Object>` **insertion zones** between every slot in `SignalChainStripWidget` (before slot 0, between `i` and `i+1`, and after the last slot).
  * Hovering an effect or slot reorder over an insertion zone displays an illuminated vertical insertion bar/spacer with glow styling.
  * Dropping an effect from the palette inserts it at that exact chain index; dropping a slot moves it to that exact index.
- [x] **Targeted Unit & Widget Test Suites (100% passing):**
  * `test/protocol_bank_test.dart` (13 tests).
  * `test/drag_drop_editor_test.dart` (10 tests).
  * `test/hardware_bank_widget_test.dart` (9 tests).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.5: Zoom MS-60B+ Hardware Patch Switch Feedback Loop Elimination & Bidirectional Knob/Bypass Sync
*Status:* **Completed**
- [x] **Bug A: Hardware Patch Switch Flopping & Echo Loop Elimination:**
  * Added Bank Select CC tracking (`CC 0` MSB, `CC 32` LSB) in `DeviceConnectionController._handleIncomingHardwareEvent` to calculate the true slot index `(bank * 10) + prog` on incoming Program Change.
  * Added parsing for Zoom MS Plus SysEx `bankAndProgramNumberV2` (`F0 52 00 6E 64 26 00 00 <bank> <prog> F7`).
  * Updated `PatchEditorController.loadPatchFromDeviceSlot` with `bool notifyHardware = true` parameter.
  * When patch change originates from the physical pedal, `applyExternalHardwareUpdate(programNumber: slot)` passes `notifyHardware: false`, strictly loading the cached patch without transmitting slot-select or write commands back to the pedal, breaking the feedback loop.
- [x] **Bug B: Bidirectional Live Knob & Effect Bypass Sync (App <-> Pedal):**
  * Discovered and aligned with reference wire protocol semantics: Parameter 0 = Bypass (1 = ON, 0 = OFF), Parameter 1 = Effect ID, Parameter 2+ = Knobs (knob index = `paramNumber - 2`).
  * App to Pedal (Bypass): Implemented `buildSlotBypassMessage` in `DeviceProtocol` / `ZoomMsPlusProtocol` (15-byte SysEx: `F0 52 00 6E 64 20 00 <slot> 00 <val> ... F7`) and wired into `PatchEditorController.toggleSlotEnabled`.
  * App to Pedal (Knobs): Updated `buildParameterEditMessage` to encode `paramIndex + 2` in byte 8 so knob parameters map to pedal controls accurately.
  * Pedal to App (Bypass): Implemented `isSlotBypass` and `parseSlotBypass` in `ZoomMsPlusProtocol` to detect footswitch presses on physical pedal and toggle `slot.isEnabled` in UI under `_isHandlingIncoming = true` with zero echo.
  * Pedal to App (Knobs): Updated `parseParameterEdit` to map incoming `paramNumber >= 2` back to `paramIndex = paramNumber - 2`, and updated `isParameterEdit` to ignore ACK frames (`data[6] == 0x01`).
- [x] **Post-Sync Guardrail:**
  * Re-asserts `0x50` (`cmdParameterEditEnable`) at the completion of `syncDeviceBank()` to guarantee live SysEx streaming continues uninterrupted after slot fetching.

---

### 🟢 Milestone 8.6: Physical Footswitch Bypass Real-Time Fix & Bidirectional Effect Slot Focus Sync
*Status:* **Completed**
- [x] **Bug 1: Physical Footswitch Bypass Real-Time Unbuffering (`LinuxAlsaMidiTransport`):**
  * Discovered root cause of footswitch bypass inversion / 1-message lag: `feedHexStream` split on trailing whitespace, stranding raw `F7` terminating bytes emitted by `amidi -d` until the *subsequent* hardware action arrived.
  * Rewrote `feedHexStream` tokenizer to immediately consume all complete 2-hex-digit tokens without waiting for trailing whitespace or newlines, only buffering incomplete 1-character tails at stream boundaries.
  * Eliminated redundant secondary MIDI transport subscription in `PatchEditorController` to prevent duplicate message handling.
- [x] **Bug 2: Bidirectional Effect Slot Focus Synchronization (Pedal <-> App):**
  * Discovered Zoom MS Plus slot focus opcode in reference implementation: `F0 52 00 6E 64 20 00 64 01 <slotIndex> 00 00 00 00 F7`.
  * Implemented `buildSlotFocusMessage`, `isSlotFocusChange`, and `parseSlotFocusChange` in `DeviceProtocol` and `ZoomMsPlusProtocol`.
  * Guarded `isSlotBypass` and `isParameterEdit` to strictly match effect slots (`slotIndex < 6`), rejecting device-level `0x64` opcodes (such as slot focus `64 01`, tempo `64 02`, and autosave `64 0F`).
  * Pedal to App: Physical Left/Right cursor button presses on pedal update `PatchEditorController.selectedSlotIndex` and trigger UI updates in real time.
  * Pedal to App: Footswitch bypass toggles and knob tweaks automatically focus the targeted slot index in the UI inspector.
  * App to Pedal: Clicking a slot card in `SignalChainStripWidget` transmits `buildSlotFocusMessage`, causing the physical pedal screen to follow the app's selected slot.
- [x] **Targeted Unit & Widget Test Suites (100% passing):**
  * `test/core/midi/linux_alsa_midi_transport_test.dart` (10 tests, +2 tests verifying unbuffered `F7` dispatch without trailing whitespace).
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (19 tests, +3 tests for `buildSlotFocusMessage`, `isSlotFocusChange`, and `0x64` opcode filtering).
  * `test/features/patch_editor_controller_test.dart` (10 tests, +3 tests for focus transmission, incoming focus navigation, and incoming bypass focus).
  * `test/protocol_bank_test.dart` (13 tests).
  * `test/drag_drop_editor_test.dart` (10 tests).
  * `test/hardware_bank_widget_test.dart` (9 tests).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 8.7: Right-to-Left Pedalboard Signal Chain, Rotary Knob Inspector & Parameter Accuracy
*Status:* **Completed**
- [x] **Objective 1: Right-to-Left Pedalboard Signal Chain Order (`SignalChainStripWidget`):**
  * Reordered horizontal signal chain layout to match physical pedalboard flow: `[OUT] <-- [Add Slot] <-- [Slot N] ... <-- [Slot 1] <-- [IN]`.
  * Added dedicated `[IN]` badge (right) and `[OUT]` badge (left) with `Icons.arrow_back` / `←` leftward flow arrows.
  * Realigned all inter-slot `DragTarget` insertion zones (`Key('insertion_zone_$insertIndex')`) in exact RTL order.
  * Updated reorder nudge buttons: Move Left (`Icons.arrow_back`) shifts towards output (`index + 1`); Move Right (`Icons.arrow_forward`) shifts towards input (`index - 1`).
  * Subheader displays `SIGNAL CHAIN (X SLOTS) • OUT ← IN`.
- [x] **Objective 2: Unmapped Parameter Elimination & Lossless PTCF Preservation:**
  * Updated `EffectSlot` with `final List<double>? rawTrailingValues;` for trailing bytes.
  * `ZoomMsPlusProtocol.decodePtcf`: When effect catalog definition is present, only exposes valid mapped parameters in `EffectSlot.parameters`, cleanly stashing trailing EDTB parameter bytes in `rawTrailingValues`.
  * `ZoomMsPlusProtocol.encodePtcf`: Symmetrically pulls from `parameters[p]` if `p < parameters.length`, else from `rawTrailingValues[p - parameters.length]`, guaranteeing 100% binary round-trip fidelity.
- [x] **Objective 3: Accurate Parameter Ranges, Display Offsets & Value Labels:**
  * Added `displayOffset` and `valueLabels` to `ParameterDescriptor` along with `formatValue(num rawValue)` handling discrete label lookups, display offsets, and decimal formatting.
  * Updated `ParameterValue.displayValue` to delegate directly to `descriptor.formatValue(currentValue)`.
  * Enhanced `tool/generate_zoom_catalog.dart` to auto-detect integer offsets, convert discrete label tables, and clean up HTML musical note entities (`&#119138;` -> `𝅚`, `&#119137;` -> `𝅙`, `&#119136;` -> `𝅘`, `&#119135;` -> `♩`, `&#119134;` -> `𝅗`).
  * Regenerated all 98 effects in `lib/catalog/zoom_ms_plus_catalog_data.dart`.
- [x] **Objective 4: Studio Rotary Knob Component & Adaptive Inspector:**
  * Created `RotaryKnobWidget`: Custom-painted dark studio dial (`_KnobPainter`) sweeping 270° (135° to 405°).
  * Implemented bidirectional mouse scroll wheel adjustment via `PointerScrollEvent` (`< 0` increments, `> 0` decrements, Shift for coarse adjust).
  * Implemented vertical touch/mouse drag gesture adjustment.
  * Implemented double-tap to reset to default parameter value.
  * Implemented discrete parameter selection via `PopupMenuButton`.
  * Converted `SlotInspectorWidget` to render an adaptive `Wrap` grid of rotary knobs with a collapsible hidden parameters toggle (`_showHidden`).
- [x] **Targeted Unit & Widget Test Suites (100% passing):**
  * `test/features/ui_accuracy_and_knob_test.dart` (5 tests verifying RTL layout, unmapped parameter omission, PTCF round-trip preservation, and rotary knob gestures).
  * `test/widget_test.dart` (3 tests).
  * `test/controllers_and_ui_test.dart` (6 tests).
  * `test/drag_drop_editor_test.dart` (10 tests).
  * `test/hardware_bank_widget_test.dart` (9 tests).
  * `test/protocols/zoom_ms_plus_protocol_test.dart` (19 tests).
  * `test/protocol_bank_test.dart` (13 tests).
  * `test/zoom_full_catalog_test.dart` (7 tests).
  * Static analysis: Zero errors, zero warnings (`flutter analyze --no-pub`).

---

### 🟢 Milestone 9: Platform Packaging & Release Distribution
*Status:* **Completed (Documented above in Milestone Roadmap)**

---

## 2. Workspace Audit Summary

| Item | Status | Notes |
| :--- | :--- | :--- |
| **Workspace Repository** | Clean Flutter Project | Flutter 3.47.9 / Dart 3.13.7 baseline |
| **Legacy Source Code** | Audited | Reference mappings in `tool/reference/zoom-effect-mappings-ms60bp.json` |
| **Directory Scaffolding** | Complete | Clean architecture layers maintained |
| **Core MIDI Transport** | Complete | `MidiTransport`, `MidiMessage`, `MockMidiTransport`, `LinuxAlsaMidiTransport`, `AndroidMidiTransport`, `WinMmMidiTransport`, `CompositeMidiTransport` |
| **Domain Models** | Complete | `DeviceFamily`, `ZoomFourProfile`, `ParameterDescriptor`, `EffectSlot`, `Patch`, `PatchDiff`, `BankSlotDescriptor` |
| **SysEx & Protocol Engine** | Complete | `SysexCodec`, `ZoomMsPlusProtocol`, `ZoomFourProtocol` (`5` slots, `10`–`59` numbering), `PtcfCodec`, `Line6BassPodProProtocol` |
| **Effect Catalogs** | Complete (578 MS+ + 99 Four + 50 Line 6) | `EffectDefinition`, `EffectCatalogRegistry`, `ZoomMsPlusCatalog` (MS-60B+ 98, MS-50G+ 106, MS-70CDR+ 150, MS-200D+ 224), `ZoomFourCatalog` (B1X FOUR 99 / B1 FOUR 93), `Line6BassPodProCatalog` |
| **Catalog Generator** | Complete | Deterministic pure-Dart script `tool/generate_zoom_catalog.dart` |
| **Persistence Repositories** | Complete | `PatchLibraryRepository`, `InMemoryPatchLibraryRepository`, `FileSystemPatchLibraryRepository`, `AppPreferencesRepository` |
| **State Controllers** | Complete | `DeviceConnectionController` (Bank sync), `PatchEditorController` (Undo/Redo, A/B Compare, Name/Tempo/Slots), `PatchLibraryController` |
| **Studio UI & Widgets** | Complete | `StudioTheme`, `ConnectionBarWidget`, `SignalChainStripWidget` (RTL order), `RotaryKnobWidget`, `SlotInspectorWidget`, `PatchDiffDialog`, `HardwareBankBrowserWidget`, `WriteToSlotDialog`, `PatchLibraryDrawerOrPanel` |
| **Static Analysis** | Passing (0 issues) | Verified via `flutter analyze --no-pub` |
| **Unit & Widget Tests** | 345 Passing (100%) | 330 prior + 14 Milestone 19A B1X FOUR / ZoomFour / ZDL7 isolation tests + 1 `.zb1f` registry test |

