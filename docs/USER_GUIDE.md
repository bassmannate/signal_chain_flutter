# Signal Chain User Guide

Welcome to **Signal Chain** (`signal_chain_flutter`), a cross-platform patch editor, preset librarian, custom effect manager, and live Stage Mode controller for **Zoom MS Plus**, **Zoom Four**, and **Line 6 Bass Pod Pro** processors.

> Need a quick reference inside the app? Tap the **`?`** (**User Guide & Legends**) button in the top toolbar beside `(i)` (**About & Diagnostics Log**), or tap **`? Legend`** inside **Manage Effects** and **Zoom Handy Guitar Lab Archive**.

---

## Contents

1. [First-Time Setup & Connection](#1-first-time-setup--connection)
2. [Supported Hardware & Capabilities](#2-supported-hardware--capabilities)
3. [The 3-Storage Mental Model](#3-the-3-storage-mental-model)
4. [Signal Chain & Tone Editing](#4-signal-chain--tone-editing)
5. [Undo/Redo, A/B Tone Compare & Patch Diff](#5-undoredo-ab-tone-compare--patch-diff)
6. [Custom Effects, Handy Guitar Lab Archive & ZEM Legend](#6-custom-effects-handy-guitar-lab-archive--zem-legend)
7. [Stage Mode, Setlists, Tuner & Foot-Controllers](#7-stage-mode-setlists-tuner--foot-controllers)
8. [Keyboard & Mouse Shortcuts](#8-keyboard--mouse-shortcuts)
9. [Import/Export Formats & Storage Locations](#9-importexport-formats--storage-locations)
10. [Troubleshooting](#10-troubleshooting)

---

## 1. First-Time Setup & Connection

### Check Your USB Cable First
Most connection issues come down to using a **charge-only** USB cable. Use a verified **USB data cable** and plug directly into your computer, phone, or tablet when troubleshooting (avoid unpowered USB hubs).

> **Bluetooth LE (BLE) MIDI:** Wired USB MIDI only. BLE MIDI is not supported and is not currently planned.

### Linux Desktop (`alsa-utils` / `amidi`)
Signal Chain communicates with hardware MIDI on Linux via ALSA's `amidi` utility:
1. Install `alsa-utils` (for example, `sudo apt install alsa-utils` on Debian/Ubuntu).
2. Add your user to the `audio` group if your distribution requires it:
   ```bash
   sudo usermod -aG audio $USER
   ```
   Log out and back in for the group change to take effect.
3. Plug in the pedal, launch Signal Chain, click **Refresh MIDI Ports**, and select your pedal in the port dropdown.

### Android (USB-OTG Direct Connection)
1. Connect your pedal directly to an Android phone or tablet using a **USB-OTG adapter** or **USB-C to USB-C data cable**.
2. Approve the Android USB permission prompt if shown.
3. Tap **Refresh MIDI Ports** and pick your pedal.

### Windows Desktop
Signal Chain uses native Windows Multimedia MIDI (`winmm.dll`) directly—no extra drivers are needed for class-compliant Zoom pedals. Plug in the pedal, click **Refresh MIDI Ports**, and select it.

### Why Zoom Pedals Briefly Flash "PC Mode" on Connect
When you connect a Zoom MS+ or Zoom Four pedal, Signal Chain performs a brief, read-only startup scan of **`FLST_SEQ.ZT2`** (the pedal's installed-effects index) to identify stock, cross-model, and custom `.ZD2` effects plus available flash storage. The pedal screen flashes **`PC Mode`** during this scan and returns to normal play mode automatically once discovery completes.

### No Pedal Handy?
Choose any model from the **Device:** dropdown in the top bar—or connect to a built-in simulated port (`Zoom MS-60B+ (Simulated)` or `Line 6 Bass Pod Pro (Simulated)`)—to build and organize patches offline.

---

## 2. Supported Hardware & Capabilities

| Model | Generation | Slots / Chain Order | Memory Bank Slots | Max Name | Built-In Catalog | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Zoom MS-60B+** | Zoom MS+ | Up to 6 (`OUT ← IN`), 0-slot dry OK | 100 (`00`–`99`) | 10 chars | 98 effects | **Fully hardware-verified** (Linux ALSA & Android USB-OTG) |
| **Zoom MS-50G+** | Zoom MS+ | Up to 6 (`OUT ← IN`), 0-slot dry OK | 100 (`00`–`99`) | 10 chars | 106 effects | Shared MS+ protocol; hardware test pending |
| **Zoom MS-70CDR+** | Zoom MS+ | Up to 6 (`OUT ← IN`), 0-slot dry OK | 100 (`00`–`99`) | 10 chars | 150 effects | Shared MS+ protocol; hardware test pending |
| **Zoom MS-200D+** | Zoom MS+ | Up to 6 (`OUT ← IN`), 0-slot dry OK | 100 (`00`–`99`) | 10 chars | 224 effects | Shared MS+ protocol; hardware test pending |
| **Zoom B1X FOUR** | Zoom Four | Up to 5 (`IN → OUT`), 0-slot dry OK | 50 (`10`–`59`) | 10 chars | 99 effects | Expression pedal models included; `.zb1f`/`.ptcf`/`.syx` |
| **Zoom B1 FOUR** | Zoom Four | Up to 5 (`IN → OUT`), 0-slot dry OK | 50 (`10`–`59`) | 10 chars | 93 effects | No expression pedal |
| **Zoom G1X FOUR** | Zoom Four | Up to 5 (`IN → OUT`), 0-slot dry OK | 50 (`10`–`59`) | 10 chars | Model recognition & `.zg1f` | Expression pedal |
| **Zoom G1 FOUR** | Zoom Four | Up to 5 (`IN → OUT`), 0-slot dry OK | 50 (`10`–`59`) | 10 chars | Model recognition & `.zg1f` | No expression pedal |
| **Line 6 Bass Pod Pro** | Line 6 POD | Fixed 4 (`IN → OUT`) | 36 (`1A`–`9D`) | 16 chars | 16 amps, 16 cabs, 16 effects, Comp/Gate | Firmware 1.40 protocol; hardware test pending |

*Zoom MS+ pedals also appear alongside **`MS-80IR+`** in the Handy Guitar Lab Archive Browser (delays, reverbs, and EQs work as `.ZD2` effects; `.ZIR` amp/cab IR files are not yet supported).*

---

## 3. The 3-Storage Mental Model

Signal Chain keeps three distinct places where a tone can live:

| Storage | Where It Lives | How You Save / Update It |
| :--- | :--- | :--- |
| **1. Live Edit Buffer** | Active editor screen (and live pedal DSP when connected) | Edit knobs, swap effects, reorder slots. Changes show the amber **`UNSAVED`** badge immediately. |
| **2. Local Preset Library** | Offline on your computer, phone, or tablet (`Presets` tab) | **`Save`** updates the current preset; **`Save Copy As...`** creates a duplicate under a new name. |
| **3. Hardware Bank Slots** | Persistent memory inside the pedal (`HW Bank` tab) | **`Write to Pedal...`** (or **`Write to Slot`** on library cards) writes to a numbered slot (`00`–`99`, `10`–`59`, or `1A`–`9D`). |

### Helpful Library & Bank Tools
- **Bank Manager** (`swap_horiz` icon in the `Presets` tab): Side-by-side drag-and-drop transfer between Local Presets and Hardware Bank slots.
- **Restore Bank...**: Batch-write presets back to a connected pedal from local multi-select, pasted bundles, or a **From File / Folder** backup without duplicating library entries.
- **Unsaved-Changes Protection**: Leaving dirty edits (closing the app, tapping `New`, loading another preset, switching hardware slots, or entering Stage Mode) prompts you with **Save to Library**, **Save to Pedal** (when connected), **Discard**, or **Cancel**.

### Cross-Device `Load` Behavior
- **Offline (disconnected):** Loading a preset for another model automatically switches your `Device:` view to match the preset (prompting once if you have unsaved edits) and shows a confirmation snackbar.
- **Connected to hardware:** `Device:` stays locked to the physical pedal. Loading a mismatched preset displays an amber banner naming both models with **`Replace Missing...`** or **`Inspect Compatibility`**. Cross-generation hardware writes (for example, Line 6 ↔ Zoom MS+) are always blocked to protect your pedal.

---

## 4. Signal Chain & Tone Editing

### Chain Direction
- **Zoom MS Plus (`OUT ← IN`):** Displayed **Right-to-Left** to match the physical pedal (input jack on the right, output jack on the left).
- **Zoom Four & Line 6 Bass Pod Pro (`IN → OUT`):** Displayed **Left-to-Right**.

### Editing Slots & Gestures
- **Drag-to-Insert vs. Drag-to-Replace:** Drop an effect onto a gap between slots to insert it into the chain, or drop it onto an existing slot card (or click **`Replace`**) to swap the model.
- **Touchscreens:** Long-press to start dragging slots or palette effects so normal finger swipes scroll smoothly.
- **Bypass Toggle:** Tap the entire LED + **`ON` / `BYP`** footer bar on any slot card to toggle bypass. Green LED = **`ON`**, muted grey = **`BYP`**.
- **Empty (0-Slot) Dry Zoom Patches:** On Zoom MS+ and Zoom Four pedals you can remove every effect—including the last remaining slot—to create a **`DRY / EMPTY`** 0-slot patch. Line 6 Bass Pod Pro retains its fixed 4-slot layout.
- **Rotary Knobs:** Drag vertically, scroll the mouse wheel (`Shift + Scroll` for coarse adjustment), double-tap/double-click to reset to default, or tap discrete labels for a dropdown menu.
- **Tempo (`BPM`):** Click the BPM pill (`40–250 BPM`) to open inline numeric entry and a popover slider, or use the `−` / `+` buttons. Press **`Esc`** to cancel an inline edit.

### `R-Out` Stereo Tap Splitting (Zoom MS+)
Use the **`R-OUT`** selector in the signal chain subheader to choose where the stereo Right Output taps the chain:
- **End (L+R):** Full wet chain sent to both outputs (default).
- **Input (Dry):** Unprocessed dry signal routed to Right Output for parallel recording or amp/DI splits.
- **After Slot 1..N:** Tap the signal after any specific effect block in the chain.

---

## 5. Undo/Redo, A/B Tone Compare & Patch Diff

- **Undo / Redo:** Bounded 50-step history with rotary-knob drag coalescing (dragging a knob counts as one Undo step).
- **A/B Tone Compare:**
  - When you load a patch, the baseline is stored in **`A`**.
  - Your **first edit automatically forks into `B`** so you never lose your starting tone.
  - Tap **`A | B`** to switch live between both tones (dispatching targeted changes directly to connected hardware).
  - Click **`Diff`** to open a side-by-side summary of changed parameters, bypass states, and slot order.
  - Open the **`⋮`** menu inside the A/B control for **`Store Current as A`**, **`Copy A → B`**, **`Copy B → A`**, and **`Swap A ↔ B`**.

---

## 6. Custom Effects, Handy Guitar Lab Archive & ZEM Legend

Open **`Manage Effects`** in the top bar (shown for Zoom `0x6E` families) to manage onboard and downloadable effects across three tabs: **Pedal Onboard**, **Local Library**, and **Backups**. Click **`Browse Zoom Archive`** inside **Local Library** to browse and download official Zoom Handy Guitar Lab `.ZD2` effects (with optional **`Fetch Full Names`** / **`Refresh Names`** metadata caching).

> **⚠️ Important — Factory Reset Warning:** A factory reset on Zoom MS+ pedals does **NOT** restore deleted stock `.ZD2` effects! Signal Chain automatically saves local backups of `FLST_SEQ.ZT2`, `.ZD2` files, and `.ZIC` icons before every write or deletion. Use **`Manage Effects → Backups`** to restore a previous `FLST_SEQ.ZT2` snapshot or re-install any backed-up effect.

### Key Terms
| Term | Plain-English Meaning |
| :--- | :--- |
| **`.ZD2`** | Effect DSP module — the sound algorithm, parameters, and compatibility header installed on the pedal. |
| **`.ZIC`** | Companion LCD icon graphic shown on the pedal screen. Optional: without a `.ZIC`, the effect still runs with an unlabeled tile. |
| **`FLST_SEQ.ZT2`** | The pedal's installed-effects index listing every active `.ZD2` file, its Effect ID, and which category menu displays it. |

### ZEM Compatibility Badges
Badges come from the bundled offline **Zoom Effect Manager (ZEM) Effects `.ZD2` database** (`870` variants, `22` `Types ZD2` mappings):

| Badge | Label | Meaning |
| :--- | :--- | :--- |
| **`✔`** | Stock (`✔`) | Factory stock effect included on this pedal model. |
| **`c`** | Compatible (`c`) | Compatible directly with no header patch needed. |
| **`pc`** | Likely Compatible (`pc`) | Likely compatible (works on sibling models in the series; untested on this exact model). |
| **`rc`** | 0xC Header Patch (`rc`) | Compatible after Signal Chain updates the compatibility header in memory before upload (local file untouched). |
| **`prc`** | Likely 0xC Patch (`prc`) | Likely compatible after automatic in-memory header patching (local file untouched). |
| **`n`** | Incompatible (`n`) | Known incompatible (for example, wrong sample rate such as 88 kHz). Blocked by default unless you explicitly check the override box. |
| **`?`** | Uncataloged | Not listed in the ZEM database (homebrew or newer custom `.ZD2` files). |

### Effect IDs (`O` vs `A`), Priority & `Technical Details`
- **`O` (Original) vs. `A` (Alternative) IDs:** Every `.ZD2` carries a default `O` Effect ID. If two effects share an ID, Signal Chain automatically switches **`O → A`** (when ZEM lists a safe alternate) so both can live on the pedal without colliding. You can override **`O` / `A`** manually in the install dialog.
- **Priority (`0–255`):** When multiple versions of the same effect exist, **lower numbers are preferred**; **`255` means unavailable/blocked** on that pedal.
- **Collapsible `Technical Details`:** Raw header byte offsets (`0x0C` target mask, `0x5F` category byte, `0x60` Effect ID) and `CRC32` recomputation live inside the expandable **`Technical Details`** section of the install confirmation dialog so everyday installs stay easy to read.
- **Built-In Safety Floors:** Signal Chain enforces a mandatory **`100 KiB`** free flash reserve, protects system files (`FLST_SEQ.ZT2`, `BLANK.ZD2`, `BYPASS.ZD2`, `GUARD.ZT2`), verifies every write byte-for-byte, rolls back `FLST_SEQ.ZT2` automatically on write failure, and warns before removing an effect still referenced by loaded hardware bank patches.

---

## 7. Stage Mode, Setlists, Tuner & Foot-Controllers

Open the **`Setlists`** tab in the right sidebar/drawer to build ordered gig setlists from your **Local Preset Library**:
- Add optional **song titles**, **cue notes**, and **per-song BPM overrides** (`40–250 BPM`).
- Launch **Stage Mode** (top toolbar button or **Perform Live** in the `Setlists` tab) for a full-screen high-contrast live view:
  - **Landscape Dashboard:** Left sidebar with setlist dropdown, compact active-patch header, **`PREV` / `NEXT`** buttons, **`TUNER`** toggle, and auto-scrolling song list; right area with large touch-friendly stompboxes for live bypass toggling.
  - **Hardware Tuner:** Toggle from either the top toolbar (**`Tuner`**) or Stage Mode. Automatically turns off when switching songs or disconnecting.
- **MIDI Foot-Controllers:** Open **Setlists → `⋮` → MIDI Foot-Controller...** to enable:
  - **Program Change (`PC`)**: Jumps straight to matching setlist song indices.
  - **Next / Previous CC**: Steps forward or back whenever the assigned CC receives value **≥ 64** (with 200 ms debounce).

---

## 8. Keyboard & Mouse Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Z` / `Cmd+Z` | Undo (up to 50 steps) |
| `Ctrl+Y` / `Ctrl+Shift+Z` / `Cmd+Shift+Z` | Redo |
| `→` / `Page Down` | Next song (in Stage Mode) |
| `←` / `Page Up` | Previous song (in Stage Mode) |
| `Esc` | Cancel inline Tempo (`BPM`) edit |
| `Shift + Scroll` | Coarse rotary knob adjustment |
| Double-Tap / Double-Click Knob | Reset parameter to default |

---

## 9. Import/Export Formats & Storage Locations

### Supported Patch Formats
- **Signal Chain Native JSON** (`.json` single patches & library bundles)
- **Zoom PTCF** (`.zptc`)
- **Symbiosis** (model-suffixed `.<model>.zptc`, e.g., `.60bp.zptc`, `.50gp.zptc`, `.70cdrp.zptc`, `.200dp.zptc`, `.b1xf.zptc`, `.b1f.zptc`, plus batch folders)
- **ToneLib Zoom Four** (`.zb1f` / `.zg1f`)
- **Zoom MultiStomp Studio** (`.zptc`)
- **Raw SysEx** (`.syx`)

### Local Storage Locations
You can view your exact active paths anytime in **`(i)` About & Diagnostics Log**:
- **Linux:** `$XDG_DATA_HOME/signal_chain_flutter/` (defaults to `~/.local/share/signal_chain_flutter/`) and `$XDG_CONFIG_HOME/signal_chain_flutter/preferences.json`
- **Windows:** `%APPDATA%\signal_chain_flutter\`
- **macOS:** `~/Library/Application Support/signal_chain_flutter/`
- **Android:** Internal persistent app storage (`context.filesDir`)

Backups live under `<storageRoot>/backups/` (`flst_seq/`, `zd2/`, `zic/`).

---

## 10. Troubleshooting

- **No MIDI ports found on Linux:** Confirm `alsa-utils` (`amidi -l`) is installed, verify you are using a USB data cable, check `groups` includes `audio`, and try unplugging/replugging the pedal.
- **No MIDI ports found on Android:** Confirm your cable/adapter supports USB-OTG data (not charge-only) and accept the USB permission dialog.
- **Pedal flashed `PC Mode` and froze or failed discovery:** Unplug/replug the pedal, click **Refresh MIDI Ports**, and check **`(i)` About & Diagnostics Log → Diagnostics Log** (tap **Copy Log** if filing a bug report).
- **Accidentally deleted a stock Zoom effect:** Remember a factory reset will **not** restore it. Open **`Manage Effects → Backups`** to re-install the `.ZD2` backup or restore an earlier `FLST_SEQ.ZT2` snapshot.
- **Effect shows `MISSING` after loading a patch:** The preset references an effect not currently installed on the connected pedal. Use **`Replace Missing...`** to substitute an installed effect, or install the missing `.ZD2` from **`Manage Effects`**.
- **Line 6 vs. Zoom write blocked:** Cross-generation writes are intentionally locked because the formats are incompatible. Load or create a patch matching the connected pedal's generation.

