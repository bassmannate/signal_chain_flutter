# Third-Party Notices, Community Acknowledgments & Trademarks

`signal_chain_flutter` is an independent, open-source project licensed under the [MIT License](LICENSE). It is built with a **100% pure Dart/Flutter foundation** and **zero external `pub.dev` dependencies**.

---

## 1. Reference Audit Summary (`tool/reference/` & `lib/catalog/`)

An audit of `tool/reference/` and `lib/catalog/` found no embedded third-party license headers. The only upstream attribution comment present is in `tool/reference/zoom-effect-ids-ms60bp.js`:

```js
// Based on mungewell's effect list from here: https://github.com/mungewell/zoom-zt2/blob/master/zoom_fx_ms-plus/ms-60bp/effects_sort.txt
```

---

## 2. Upstream Community Projects & Protocol Documentation

Signal Chain's Zoom MS Plus, Zoom Four, and Line 6 Bass POD Pro support was informed by the following open-source projects, community datasets, and protocol documentation:

- **Signal Chain (Original Web App)** — <https://github.com/bassmannate/signal-chain>  
  Original web-based patch editor and librarian from which `signal_chain_flutter` was rewritten.
- **zoom-zt2 (mungewell)** — <https://github.com/mungewell/zoom-zt2>  
  Community reverse-engineering of Zoom `.ZD2` / `.ZT2` / `.ZPTC` binary formats, USB-MIDI file transfer (`FLST_SEQ.ZT2`), and MS Plus effect lists.
- **Zoom MultiStomp Studio (`zoommultistompstudio.tongatron.org`)**, **Symbiosis (`sym.bios.is`)**, **Zoom Effect Manager (ZEM)**, and **StompHacks**  
  Community effect parameter mappings, `.zptc` / model-suffixed Symbiosis patch formats, Zoom MS+ / ZDL7 protocol documentation, and the **Zoom Effect Manager (ZEM) Effects ZD2 Database** (`Effects ZD2`, `Effects ZD2 - priority`, `Effects ZD2 - index selection`, and `Types ZD2` tables, used to build Signal Chain's offline compatibility, `0x0C` target mask, `O`/`A` index selection, and per-pedal category metadata in `assets/data/zem_effects_zd2.json`).
- **Line 6 Bass POD Pro MIDI / SysEx Documentation**  
  Community-documented Line 6 (`0x0E41` / `0x02`) SysEx framing and 36-slot (`1A`–`9D`) program dump specifications.

---

## 3. Runtime & SDK Attribution

- **Flutter & Dart SDK**  
  Copyright © The Flutter Authors / Google LLC.  
  Licensed under the **BSD-3-Clause License**:
  - Flutter: <https://github.com/flutter/flutter/blob/master/LICENSE>
  - Dart SDK: <https://github.com/dart-lang/sdk/blob/main/LICENSE>

---

## 4. Trademark & Non-Affiliation Disclaimer

- **Zoom Corporation:** Zoom, MS-60B+, MS-50G+, MS-70CDR+, MS-200D+, MS-80IR+, B1X FOUR, B1 FOUR, G1X FOUR, G1 FOUR, and Handy Guitar Lab are trademarks or registered trademarks of Zoom Corporation.
- **Yamaha Guitar Group / Line 6:** Line 6 and Bass POD Pro are trademarks or registered trademarks of Yamaha Guitar Group, Inc. / Line 6.

Signal Chain (`signal_chain_flutter`) is an independent, community-developed open-source project and is **not affiliated with, endorsed by, or sponsored by** Zoom Corporation or Yamaha Guitar Group, Inc. / Line 6.

