#!/usr/bin/env python3
"""Zero-dependency Python 3 importer for the Zoom Effect Manager (ZEM) .ZD2 database.

Parses `tool/input/zem_effects.xlsx` using only the Python 3 standard library
(`zipfile`, `xml.etree.ElementTree`, `json`, `argparse`, `pathlib`, `re`, `sys`)
and emits `assets/data/zem_effects_zd2.json` for Signal Chain's offline
`ZemEffectDatabase` service.

Usage:
    python3 tool/import_zem_zd2.py
    python3 tool/import_zem_zd2.py --input tool/input/zem_effects.xlsx \
        --output assets/data/zem_effects_zd2.json
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

MAIN_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL_NS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
NS = {"m": MAIN_NS, "r": REL_NS}

SHEET_EFFECTS = "Effects ZD2"
SHEET_PRIORITY = "Effects ZD2 - priority"
SHEET_INDEX_SELECTION = "Effects ZD2 - index selection"
SHEET_TYPES = "Types ZD2"

# Mapping from ZEM spreadsheet column headers to canonical ZemPedalTarget keys.
PEDAL_HEADER_TO_KEY: Dict[str, str] = {
    "MS-50G+": "ms50gp",
    "MS-60B+": "ms60bp",
    "MS-70CDR+": "ms70cdrp",
    "MS-200D+": "ms200dp",
    "MS-80IR+": "ms80irp",
    "G1 Four": "g1Four",
    "G1X Four": "g1xFour",
    "B1 Four": "b1Four",
    "B1X Four": "b1xFour",
    "A1 Four": "a1Four",
    "A1X Four": "a1xFour",
    "G3n": "g3n",
    "G3Xn": "g3xn",
    "B3n": "b3n",
    "G5n": "g5n",
    "G6": "g6",
    "B6": "b6",
    "G11": "g11",
    "H8": "h8",
    "R12": "r12",
    "R20": "r20",
}

EFFECTS_PEDAL_COLUMNS: List[str] = [
    "MS-50G+",
    "MS-60B+",
    "MS-70CDR+",
    "G1 Four",
    "G1X Four",
    "B1 Four",
    "B1X Four",
    "A1 Four",
    "A1X Four",
    "G3n",
    "G3Xn",
    "B3n",
    "G5n",
    "G6",
    "B6",
    "G11",
    "H8",
    "R12",
    "R20",
]

# Known upstream typo normalization in Effects ZD2 compatibility cells.
COMPATIBILITY_NORMALIZATION: Dict[str, str] = {
    "pprc": "prc",
}

VALID_COMPATIBILITY_FLAGS = {"✔", "c", "pc", "rc", "prc", "n"}


def _col_ref_to_index(cell_ref: str) -> int:
    match = re.match(r"^([A-Z]+)", cell_ref)
    if not match:
        raise ValueError(f"Invalid Excel cell reference: {cell_ref!r}")
    idx = 0
    for ch in match.group(1):
        idx = idx * 26 + (ord(ch) - ord("A") + 1)
    return idx - 1


def _load_shared_strings(zf: zipfile.ZipFile) -> List[str]:
    if "xl/sharedStrings.xml" not in zf.namelist():
        return []
    root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
    strings: List[str] = []
    for si in root.findall("m:si", NS):
        parts = [t.text or "" for t in si.findall(".//m:t", NS)]
        strings.append("".join(parts))
    return strings


def _resolve_sheet_paths(zf: zipfile.ZipFile) -> Dict[str, str]:
    workbook = ET.fromstring(zf.read("xl/workbook.xml"))
    rels = ET.fromstring(zf.read("xl/_rels/workbook.xml.rels"))
    rel_map = {rel.attrib["Id"]: rel.attrib["Target"] for rel in rels}

    sheet_paths: Dict[str, str] = {}
    for sheet in workbook.findall(".//m:sheet", NS):
        name = sheet.attrib["name"]
        rel_id = sheet.attrib[f"{{{REL_NS}}}id"]
        target = rel_map[rel_id].lstrip("/")
        if not target.startswith("xl/"):
            target = f"xl/{target}"
        sheet_paths[name] = target
    return sheet_paths


def _read_sheet_rows(
    zf: zipfile.ZipFile, sheet_path: str, shared_strings: List[str]
) -> List[List[str]]:
    root = ET.fromstring(zf.read(sheet_path))
    rows: List[List[str]] = []
    for row_el in root.findall(".//m:sheetData/m:row", NS):
        cells: Dict[int, str] = {}
        for cell_el in row_el.findall("m:c", NS):
            ref = cell_el.attrib.get("r", "")
            col_idx = _col_ref_to_index(ref) if ref else len(cells)
            cell_type = cell_el.attrib.get("t")
            value_el = cell_el.find("m:v", NS)
            inline_el = cell_el.find("m:is", NS)

            value = ""
            if cell_type == "s" and value_el is not None and value_el.text is not None:
                value = shared_strings[int(value_el.text)]
            elif cell_type == "inlineStr" and inline_el is not None:
                value = "".join(t.text or "" for t in inline_el.findall(".//m:t", NS))
            elif value_el is not None and value_el.text is not None:
                value = value_el.text
            cells[col_idx] = value

        if cells:
            max_col = max(cells.keys())
            rows.append([cells.get(i, "") for i in range(max_col + 1)])
    return rows


def _parse_int_cell(raw: str) -> Optional[int]:
    text = raw.strip()
    if not text:
        return None
    try:
        return int(float(text))
    except ValueError:
        return None


def _normalize_hex32(raw: str) -> str:
    text = raw.strip()
    if not text:
        raise ValueError("Empty 32-bit hex value")
    value = int(text, 16)
    return f"0x{value & 0xFFFFFFFF:08X}"


def _normalize_hex8(raw: str) -> Optional[str]:
    text = raw.strip()
    if not text:
        return None
    value = int(text, 16)
    return f"0x{value & 0xFF:02X}"


def _normalize_version(raw: str) -> str:
    text = raw.strip()
    if not text:
        return ""
    # Preserve two-decimal formatting if Excel stored numeric version as float string.
    if re.match(r"^\d+\.\d+$", text):
        major, minor = text.split(".", 1)
        if len(minor) == 1:
            return f"{major}.{minor}0"
    return text


def _extract_table(
    rows: List[List[str]], first_header: str
) -> Tuple[List[str], List[Dict[str, str]]]:
    header_idx: Optional[int] = None
    for idx, row in enumerate(rows):
        if row and row[0].strip() == first_header:
            header_idx = idx
            break
    if header_idx is None:
        raise ValueError(f"Could not locate header row starting with {first_header!r}")

    headers = [h.strip() for h in rows[header_idx]]
    records: List[Dict[str, str]] = []
    for row in rows[header_idx + 1 :]:
        if not any(cell.strip() for cell in row):
            continue
        padded = row + [""] * max(0, len(headers) - len(row))
        record = {headers[i]: padded[i] for i in range(len(headers)) if headers[i]}
        records.append(record)
    return headers, records


def _forward_fill_zem_no(records: List[Dict[str, str]]) -> List[Tuple[int, Dict[str, str]]]:
    filled: List[Tuple[int, Dict[str, str]]] = []
    current_no: Optional[int] = None
    for idx, rec in enumerate(records):
        parsed_no = _parse_int_cell(rec.get("№", ""))
        if parsed_no is not None:
            current_no = parsed_no
        if current_no is None:
            raise ValueError(f"Row {idx} has blank № before any numbered row: {rec}")
        filled.append((current_no, rec))
    return filled


CompositeKey = Tuple[int, str, str, str, str, str]
FallbackKey = Tuple[str, str, str, str]


def _composite_key(zem_no: int, rec: Dict[str, str]) -> CompositeKey:
    return (
        zem_no,
        rec.get("name", "").strip(),
        _normalize_hex32(rec.get("index", "")),
        _normalize_hex32(rec.get("alt. index", "")),
        _normalize_version(rec.get("version", "")),
        rec.get("file in device", "").strip().upper(),
    )


def _fallback_key(rec: Dict[str, str]) -> FallbackKey:
    return (
        _normalize_hex32(rec.get("alt. index", "")),
        _normalize_hex32(rec.get("index", "")),
        _normalize_version(rec.get("version", "")),
        rec.get("file in device", "").strip().upper(),
    )


def _build_lookup(
    sheet_name: str,
    filled_rows: List[Tuple[int, Dict[str, str]]],
) -> Tuple[Dict[CompositeKey, Dict[str, str]], Dict[FallbackKey, Dict[str, str]]]:
    primary: Dict[CompositeKey, Dict[str, str]] = {}
    fallback: Dict[FallbackKey, Dict[str, str]] = {}
    for zem_no, rec in filled_rows:
        ckey = _composite_key(zem_no, rec)
        if ckey in primary:
            print(
                f"WARNING: Duplicate composite key in '{sheet_name}': {ckey}",
                file=sys.stdout,
            )
        primary[ckey] = rec
        fkey = _fallback_key(rec)
        fallback.setdefault(fkey, rec)
    return primary, fallback


def import_zem_zd2(xlsx_path: Path) -> Dict[str, object]:
    with zipfile.ZipFile(xlsx_path, "r") as zf:
        shared_strings = _load_shared_strings(zf)
        sheet_paths = _resolve_sheet_paths(zf)

        for required in (
            SHEET_EFFECTS,
            SHEET_PRIORITY,
            SHEET_INDEX_SELECTION,
            SHEET_TYPES,
        ):
            if required not in sheet_paths:
                raise ValueError(f"Required worksheet {required!r} not found in {xlsx_path}")

        effects_rows = _read_sheet_rows(zf, sheet_paths[SHEET_EFFECTS], shared_strings)
        priority_rows = _read_sheet_rows(zf, sheet_paths[SHEET_PRIORITY], shared_strings)
        index_sel_rows = _read_sheet_rows(
            zf, sheet_paths[SHEET_INDEX_SELECTION], shared_strings
        )
        types_rows = _read_sheet_rows(zf, sheet_paths[SHEET_TYPES], shared_strings)

    effects_headers, effects_records = _extract_table(effects_rows, "№")
    priority_headers, priority_records = _extract_table(priority_rows, "№")
    index_sel_headers, index_sel_records = _extract_table(index_sel_rows, "№")
    types_headers, types_records = _extract_table(types_rows, "Type In Device")

    filled_effects = _forward_fill_zem_no(effects_records)
    filled_priority = _forward_fill_zem_no(priority_records)
    filled_index_sel = _forward_fill_zem_no(index_sel_records)

    priority_primary, priority_fallback = _build_lookup(SHEET_PRIORITY, filled_priority)
    index_sel_primary, index_sel_fallback = _build_lookup(
        SHEET_INDEX_SELECTION, filled_index_sel
    )

    priority_pedal_cols = [h for h in priority_headers if h in PEDAL_HEADER_TO_KEY]
    index_sel_pedal_cols = [h for h in index_sel_headers if h in PEDAL_HEADER_TO_KEY]
    effects_pedal_cols = [h for h in EFFECTS_PEDAL_COLUMNS if h in effects_headers]

    unmatched_priority = 0
    unmatched_index_sel = 0
    fallback_priority_hits = 0
    fallback_index_sel_hits = 0
    normalized_typo_count = 0

    effects_out: List[Dict[str, object]] = []
    for zem_no, rec in filled_effects:
        ckey = _composite_key(zem_no, rec)
        fkey = _fallback_key(rec)

        p_rec = priority_primary.get(ckey)
        if p_rec is None:
            p_rec = priority_fallback.get(fkey)
            if p_rec is not None:
                fallback_priority_hits += 1
                print(
                    f"WARNING: Fallback match used for '{SHEET_PRIORITY}' on {ckey}",
                    file=sys.stdout,
                )
            else:
                unmatched_priority += 1
                print(
                    f"WARNING: No '{SHEET_PRIORITY}' row matched {ckey}",
                    file=sys.stdout,
                )

        s_rec = index_sel_primary.get(ckey)
        if s_rec is None:
            s_rec = index_sel_fallback.get(fkey)
            if s_rec is not None:
                fallback_index_sel_hits += 1
                print(
                    f"WARNING: Fallback match used for '{SHEET_INDEX_SELECTION}' on {ckey}",
                    file=sys.stdout,
                )
            else:
                unmatched_index_sel += 1
                print(
                    f"WARNING: No '{SHEET_INDEX_SELECTION}' row matched {ckey}",
                    file=sys.stdout,
                )

        compatibility: Dict[str, str] = {}
        for col in effects_pedal_cols:
            raw_flag = rec.get(col, "").strip()
            if not raw_flag:
                continue
            if raw_flag in COMPATIBILITY_NORMALIZATION:
                raw_flag = COMPATIBILITY_NORMALIZATION[raw_flag]
                normalized_typo_count += 1
            if raw_flag not in VALID_COMPATIBILITY_FLAGS:
                print(
                    f"WARNING: Unexpected compatibility flag {raw_flag!r} for "
                    f"{rec.get('file in device')} ({col})",
                    file=sys.stdout,
                )
            compatibility[PEDAL_HEADER_TO_KEY[col]] = raw_flag

        priority_map: Dict[str, int] = {}
        if p_rec is not None:
            for col in priority_pedal_cols:
                p_val = _parse_int_cell(p_rec.get(col, ""))
                if p_val is not None:
                    priority_map[PEDAL_HEADER_TO_KEY[col]] = p_val

        index_sel_map: Dict[str, str] = {}
        if s_rec is not None:
            for col in index_sel_pedal_cols:
                choice = s_rec.get(col, "").strip().upper()
                if choice in ("O", "A"):
                    index_sel_map[PEDAL_HEADER_TO_KEY[col]] = choice
                elif choice:
                    print(
                        f"WARNING: Unexpected index selection {choice!r} for "
                        f"{rec.get('file in device')} ({col})",
                        file=sys.stdout,
                    )

        zir_raw = rec.get("zir", "").strip()
        zir = None if (not zir_raw or zir_raw == "-") else zir_raw

        effects_out.append(
            {
                "zemNo": zem_no,
                "name": rec.get("name", "").strip(),
                "type": rec.get("type", "").strip(),
                "typeInDevice": rec.get("type in device", "").strip().upper(),
                "index": _normalize_hex32(rec.get("index", "")),
                "altIndex": _normalize_hex32(rec.get("alt. index", "")),
                "index0xC": _normalize_hex32(rec.get("0xC index", "")),
                "version": _normalize_version(rec.get("version", "")),
                "fileInDevice": rec.get("file in device", "").strip().upper(),
                "zir": zir,
                "compatibility": compatibility,
                "indexSelection": index_sel_map,
                "priority": priority_map,
                "description": rec.get("description", "").strip(),
            }
        )

    types_pedal_cols = [h for h in types_headers if h in PEDAL_HEADER_TO_KEY]
    types_out: List[Dict[str, object]] = []
    for rec in types_records:
        type_in_device = rec.get("Type In Device", "").strip().upper()
        if not type_in_device:
            continue
        group_bytes: Dict[str, str] = {}
        for col in types_pedal_cols:
            hex_byte = _normalize_hex8(rec.get(col, ""))
            if hex_byte is not None:
                group_bytes[PEDAL_HEADER_TO_KEY[col]] = hex_byte
        types_out.append(
            {
                "typeInDevice": type_in_device,
                "typeInProgram": rec.get("Type in program", "").strip(),
                "groupBytes": group_bytes,
            }
        )

    print(
        f"Imported {len(effects_out)} ZD2 effect variants and {len(types_out)} "
        f"device type mappings from {xlsx_path.name} "
        f"(unmatched priority={unmatched_priority}, "
        f"unmatched indexSelection={unmatched_index_sel}, "
        f"fallback matches={fallback_priority_hits + fallback_index_sel_hits}, "
        f"normalized 'pprc'->'prc'={normalized_typo_count})."
    )

    return {
        "schemaVersion": 1,
        "source": xlsx_path.name,
        "variantCount": len(effects_out),
        "typeCount": len(types_out),
        "effects": effects_out,
        "types": types_out,
    }


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Import ZEM .ZD2 spreadsheet sheets into bundled JSON."
    )
    parser.add_argument(
        "--input",
        type=Path,
        default=Path("tool/input/zem_effects.xlsx"),
        help="Path to the ZEM Effects Excel workbook (.xlsx).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("assets/data/zem_effects_zd2.json"),
        help="Destination JSON file path.",
    )
    parser.add_argument(
        "--pretty",
        action="store_true",
        help="Pretty-print JSON with 2-space indentation instead of compact output.",
    )
    args = parser.parse_args(argv)

    if not args.input.is_file():
        print(f"ERROR: Input workbook not found: {args.input}", file=sys.stderr)
        return 1

    payload = import_zem_zd2(args.input)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8") as fh:
        if args.pretty:
            json.dump(payload, fh, ensure_ascii=False, indent=2)
            fh.write("\n")
        else:
            json.dump(payload, fh, ensure_ascii=False, separators=(",", ":"))
            fh.write("\n")

    size_kb = args.output.stat().st_size / 1024.0
    print(f"Wrote {args.output} ({size_kb:.1f} KiB).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

