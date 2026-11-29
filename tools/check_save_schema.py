#!/usr/bin/env python3
"""Validate data/save_schema.json against 6502 HAL/save sources and run --selftest."""

from __future__ import annotations

import argparse
import copy
import json
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCHEMA_PATH = REPO_ROOT / "data" / "save_schema.json"
SHARED_SAVE_PATH = REPO_ROOT / "platforms" / "shared" / "save.s"
CORE_MONSTER_PATH = REPO_ROOT / "core" / "6502" / "monster.s"
CORE_CATALOG_PATH = REPO_ROOT / "core" / "6502" / "monster_catalog.s"

CONST_RE = re.compile(
    r"^\s*\.const\s+([A-Za-z0-9_]+)\s*=\s*(\$[0-9A-Fa-f]+|0x[0-9A-Fa-f]+|\d+)\b",
    re.MULTILINE,
)


def parse_int(token: str) -> int:
    token = token.strip()
    if token.startswith("$"):
        return int(token[1:], 16)
    if token.lower().startswith("0x"):
        return int(token[2:], 16)
    return int(token, 10)


def parse_consts(text: str) -> dict[str, int]:
    return {m.group(1): parse_int(m.group(2)) for m in CONST_RE.finditer(text)}


def compute_stream_bytes(schema: dict, layout: dict) -> int:
    limits = schema["shared_limits"]
    return (
        limits["fixed_stream_bytes"]
        + layout["max_rooms"] * limits["room_record_bytes"]
        + layout["max_monsters"] * limits["monster_entry_bytes"]
        + layout["map_bytes"]
    )


def validate_schema_dict(schema: dict) -> list[str]:
    errors: list[str] = []
    if schema.get("schema_version") != 3:
        errors.append(f"schema_version must be 3, got {schema.get('schema_version')!r}")
    if schema.get("version_byte") != 0x23:
        errors.append(f"version_byte must be 0x23 (35), got {schema.get('version_byte')!r}")
    if schema.get("magic") != "M8SV":
        errors.append(f"magic must be 'M8SV', got {schema.get('magic')!r}")
    if schema.get("magic_bytes") != [ord(c) for c in "M8SV"]:
        errors.append("magic_bytes does not match ASCII 'M8SV'")
    if schema.get("header_size") != 8:
        errors.append(f"header_size must be 8, got {schema.get('header_size')!r}")

    layouts = schema.get("layouts", {})
    for lid_key, layout in layouts.items():
        if str(layout.get("layout_id")) != str(lid_key):
            errors.append(f"layout {lid_key}: mismatched layout_id {layout.get('layout_id')!r}")
        if layout["map_cols"] * layout["map_rows"] != layout["map_bytes"]:
            errors.append(f"layout {lid_key}: map_cols*map_rows != map_bytes")
        expected_stream = compute_stream_bytes(schema, layout)
        if layout["stream_bytes"] != expected_stream:
            errors.append(
                f"layout {lid_key}: stream_bytes={layout['stream_bytes']} != computed {expected_stream}"
            )

    ports = schema.get("ports", {})
    if len(ports) != 8:
        errors.append(f"expected 8 ports, found {len(ports)}")
    v2_compat = schema.get("legacy_v2_read_compat")
    if not isinstance(v2_compat, dict):
        errors.append("missing legacy_v2_read_compat block")
    else:
        if v2_compat.get("version_byte") != 0x22:
            errors.append(f"legacy_v2_read_compat.version_byte={v2_compat.get('version_byte')!r} != 0x22")
        if v2_compat.get("max_monsters") != 32:
            errors.append(f"legacy_v2_read_compat.max_monsters={v2_compat.get('max_monsters')!r} != 32")
        if v2_compat.get("default_magic") != "MORIA01":
            errors.append(f"legacy_v2_read_compat.default_magic={v2_compat.get('default_magic')!r} != 'MORIA01'")
        if v2_compat.get("alt_magic_ports", {}).get("plus4") != "MORIA+4":
            errors.append("legacy_v2_read_compat.alt_magic_ports.plus4 must be 'MORIA+4'")
    seen_pids: set[int] = set()
    for port_name, port in ports.items():
        pid = port.get("platform_id")
        if not isinstance(pid, int) or pid < 1 or pid > 8:
            errors.append(f"port {port_name}: invalid platform_id {pid!r}")
        elif pid in seen_pids:
            errors.append(f"port {port_name}: duplicate platform_id {pid}")
        else:
            seen_pids.add(pid)
        lid = str(port.get("layout_id"))
        if lid not in layouts:
            errors.append(f"port {port_name}: unknown layout_id {lid!r}")
            continue
        layout = layouts[lid]
        if port.get("max_monsters") != layout["max_monsters"]:
            errors.append(
                f"port {port_name}: max_monsters {port.get('max_monsters')} != layout {lid} {layout['max_monsters']}"
            )
        if port.get("stream_bytes") != layout["stream_bytes"]:
            errors.append(
                f"port {port_name}: stream_bytes {port.get('stream_bytes')} != layout {lid} {layout['stream_bytes']}"
            )
    return errors


def validate_repo_sources(schema: dict, repo_root: Path = REPO_ROOT) -> list[str]:
    errors = validate_schema_dict(schema)
    layouts = schema["layouts"]
    limits = schema["shared_limits"]

    save_text = (repo_root / "platforms" / "shared" / "save.s").read_text(encoding="utf-8")
    save_consts = parse_consts(save_text)
    if save_consts.get("SAVE_MAGIC_SIZE") != schema["header_size"]:
        errors.append(
            f"save.s: SAVE_MAGIC_SIZE={save_consts.get('SAVE_MAGIC_SIZE')} != {schema['header_size']}"
        )
    if '$4d, $38, $53, $56' not in save_text.lower():
        errors.append("save.s: missing M8SV header bytes ($4d, $38, $53, $56)")
    if '.assert "Save Format V3 version is $23", SAVE_VERSION, $23' not in save_text:
        errors.append("save.s: missing V3 $23 version assert")
    if save_consts.get("SAVE_VERSION_V2") != 0x22 or save_consts.get("SAVE_V2_MAX_MONSTERS") != 32:
        errors.append("save.s: missing SAVE_VERSION_V2=$22 or SAVE_V2_MAX_MONSTERS=32")
    if "save_magic_v2:" not in save_text or "save_check_header:" not in save_text:
        errors.append("save.s: missing save_magic_v2 or save_check_header")

    monster_text = (repo_root / "core" / "6502" / "monster.s").read_text(encoding="utf-8")
    monster_consts = parse_consts(monster_text)
    if monster_consts.get("CATALOG_DUNGEON_CREATURES") != limits["cat_slots"]:
        errors.append(
            f"monster.s: CATALOG_DUNGEON_CREATURES={monster_consts.get('CATALOG_DUNGEON_CREATURES')} != {limits['cat_slots']}"
        )
    if monster_consts.get("MONSTER_ENTRY_SIZE") != limits["monster_entry_bytes"]:
        errors.append("monster.s: MONSTER_ENTRY_SIZE mismatch")

    catalog_text = (repo_root / "core" / "6502" / "monster_catalog.s").read_text(encoding="utf-8")
    if ".const CAT_SLOTS     = CATALOG_DUNGEON_CREATURES" not in catalog_text:
        errors.append("monster_catalog.s: CAT_SLOTS must alias CATALOG_DUNGEON_CREATURES (32)")

    for port_name, port in schema["ports"].items():
        if port.get("arch") != "6502":
            continue
        layout = layouts[str(port["layout_id"])]
        layout_path = repo_root / port["layout_hal"]
        storage_path = repo_root / port["storage_hal"]
        ltext = layout_path.read_text(encoding="utf-8")
        stext = storage_path.read_text(encoding="utf-8")
        lconsts = parse_consts(ltext)
        sconsts = parse_consts(stext)

        checks = [
            (lconsts.get("hal_layout_map_cols"), layout["map_cols"], "hal_layout_map_cols"),
            (lconsts.get("hal_layout_map_rows"), layout["map_rows"], "hal_layout_map_rows"),
            (lconsts.get("hal_layout_dungeon_max_rooms"), layout["max_rooms"], "hal_layout_dungeon_max_rooms"),
            (lconsts.get("hal_layout_max_monsters"), port["max_monsters"], "hal_layout_max_monsters"),
            (sconsts.get("hal_storage_save_version"), schema["version_byte"], "hal_storage_save_version"),
            (sconsts.get("hal_storage_platform_id"), port["platform_id"], "hal_storage_platform_id"),
            (sconsts.get("hal_storage_layout_id"), port["layout_id"], "hal_storage_layout_id"),
        ]
        for actual, expected, name in checks:
            if actual != expected:
                errors.append(f"{port_name}: {name}={actual!r} != expected {expected!r}")
        if "#define HAL_LAYOUT_MAX_MONSTERS" not in ltext:
            errors.append(f"{port_name}: missing #define HAL_LAYOUT_MAX_MONSTERS in {port['layout_hal']}")
        if "HAL_STORAGE_SAVE_MAGIC_ALT_SIGNATURE" in stext:
            errors.append(f"{port_name}: stale HAL_STORAGE_SAVE_MAGIC_ALT_SIGNATURE in {port['storage_hal']}")

    return errors


def run_selftest(schema: dict) -> int:
    errs = validate_schema_dict(schema)
    if errs:
        print(f"SELFTEST FAIL: valid schema rejected: {errs}", file=sys.stderr)
        return 1

    bad_magic = copy.deepcopy(schema)
    bad_magic["magic"] = "MORIA01"
    if not validate_schema_dict(bad_magic):
        print("SELFTEST FAIL: invalid magic accepted", file=sys.stderr)
        return 1

    bad_stream = copy.deepcopy(schema)
    bad_stream["ports"]["c128"]["stream_bytes"] = 7858
    if not validate_schema_dict(bad_stream):
        print("SELFTEST FAIL: mismatched port stream_bytes accepted", file=sys.stderr)
        return 1

    dup_pid = copy.deepcopy(schema)
    dup_pid["ports"]["cpm"]["platform_id"] = 1
    if not validate_schema_dict(dup_pid):
        print("SELFTEST FAIL: duplicate platform_id accepted", file=sys.stderr)
        return 1

    print("check_save_schema.py --selftest: OK")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Moria8 Save Schema V3 manifest.")
    parser.add_argument("--selftest", action="store_true", help="Run internal self-tests on schema logic.")
    parser.add_argument("--schema-only", action="store_true", help="Validate JSON schema consistency only.")
    args = parser.parse_args()

    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    if args.selftest:
        return run_selftest(schema)

    errors = validate_schema_dict(schema) if args.schema_only else validate_repo_sources(schema)
    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    print(f"Save schema V{schema['schema_version']} ({schema['version_hex']}) OK across {len(schema['ports'])} ports.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
