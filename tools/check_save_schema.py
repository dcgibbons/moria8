#!/usr/bin/env python3
"""Validate data/save_schema.json against 6502 HAL/save sources and run --selftest."""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import struct
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCHEMA_PATH = REPO_ROOT / "data" / "save_schema.json"
SHARED_SAVE_PATH = REPO_ROOT / "platforms" / "shared" / "save.s"
CORE_MONSTER_PATH = REPO_ROOT / "core" / "6502" / "monster.s"
CORE_CATALOG_PATH = REPO_ROOT / "core" / "6502" / "monster_catalog.s"
V2_FIXTURES_DIR = REPO_ROOT / "tests" / "fixtures" / "save_v2"
V2_MANIFEST_PATH = V2_FIXTURES_DIR / "manifest.json"

TOTAL_INV_SLOTS = 34
PL_STRUCT_SIZE = 114
INV_STREAM_OFFSET = 8 + PL_STRUCT_SIZE + 160 + 32 + 1 + 4  # 319
V2_MONSTER_BYTES = 32 * 12
V3_LARGE_MONSTER_BYTES = 48 * 12
# Compact (80x48, MAX_ROOMS=8) vs Large (198x66, MAX_ROOMS=21) monster_table stream offset:
# 319 + 272 (inv) + 47 (id_known) + 174 (flavour) + 1024 (store) + 7 (stairs) + 1 + max_rooms*6 + 49 (traps)
MONSTER_STREAM_OFFSET = {1: 1941, 2: 2019}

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
    if len(ports) != 10:
        errors.append(f"expected 10 ports, found {len(ports)}")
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
        if not isinstance(pid, int) or pid < 1 or pid > 10:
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


def _parse_player_and_inv(pl: bytes, inv_raw: bytes) -> dict:
    """Decode player stats/gold/pos and occupied inventory tuples from raw RAM/stream slices."""
    if len(pl) != PL_STRUCT_SIZE or len(inv_raw) != 8 * TOTAL_INV_SLOTS:
        raise ValueError(f"unexpected slice lengths pl={len(pl)} inv={len(inv_raw)}")
    inv_items = [
        [
            slot,
            inv_raw[slot] + (255 if (inv_raw[7 * TOTAL_INV_SLOTS + slot] & 0x40) else 0),
            inv_raw[TOTAL_INV_SLOTS + slot],
        ]
        for slot in range(TOTAL_INV_SLOTS)
        if inv_raw[slot] != 0xFF
    ]
    hp, mhp = struct.unpack_from("<HH", pl, 33)
    return {
        "pos": [pl[18], pl[19]],
        "dlvl": pl[20],
        "gold": pl[43] | (pl[44] << 8) | (pl[45] << 16),
        "hp": hp,
        "mhp": mhp,
        "stats": list(pl[27:33]),  # PL_STR_CUR..PL_CHR_CUR
        "inv_items": inv_items,
    }


def extract_save_invariants(data: bytes) -> dict:
    """Parse player/inventory invariants and checksum status from a V2/V3 save stream."""
    if len(data) < INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS + 2:
        raise ValueError(f"save stream too short ({len(data)} bytes)")
    pl = data[8 : 8 + PL_STRUCT_SIZE]
    inv_raw = data[INV_STREAM_OFFSET : INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS]
    parsed = _parse_player_and_inv(pl, inv_raw)
    ck_calc = sum(data[:-2]) & 0xFFFF
    ck_stored = struct.unpack_from("<H", data, len(data) - 2)[0]
    parsed["checksum_ok"] = ck_calc == ck_stored
    return parsed


def read_v2_fixture(port_name: str, repo_root: Path = REPO_ROOT) -> tuple[dict, bytes]:
    """Return (manifest_entry, fixture_bytes) for a port's archived V2 fixture."""
    manifest = json.loads((repo_root / "tests" / "fixtures" / "save_v2" / "manifest.json").read_text(encoding="utf-8"))
    if port_name not in manifest["ports"]:
        raise KeyError(f"unknown V2 fixture port {port_name!r}")
    entry = manifest["ports"][port_name]
    data = (repo_root / "tests" / "fixtures" / "save_v2" / entry["file"]).read_bytes()
    return entry, data


def v2_fixture_lua_check_block(
    port_name: str,
    inv_fn: str = "inv_field",
    label: str = "v2_fixture_invariants",
    include_diag: bool = False,
    repo_root: Path = REPO_ROOT,
) -> tuple[dict, str]:
    """Build shared Lua code verifying loaded RAM invariants against tests/fixtures/save_v2."""
    exp, _ = read_v2_fixture(port_name, repo_root)
    items_lua = "{" + ",".join(f"{{{s},{i},{q}}}" for s, i, q in exp["inv_items"]) + "}"
    stats_lua = "{" + ",".join(str(v) for v in exp["stats"]) + "}"
    diag_arg = (
        ', string.format("dlvl=%d gold=%d hp=%d/%d stats_ok=%s items_ok=%s", dlvl, gold, hp, mhp, tostring(stats_ok), tostring(items_ok))'
        if include_diag
        else ""
    )
    block = f"""
local EXP_DLVL = {exp["dlvl"]}
local EXP_GOLD = {exp["gold"]}
local EXP_HP = {exp["hp"]}
local EXP_MHP = {exp["mhp"]}
local EXP_STATS = {stats_lua}
local EXP_ITEMS = {items_lua}
local dlvl = prog:read_u8(PLAYER_DATA_ADDR + 20)
local hp = prog:read_u8(PLAYER_DATA_ADDR + 33) + prog:read_u8(PLAYER_DATA_ADDR + 34) * 256
local mhp = prog:read_u8(PLAYER_DATA_ADDR + 35) + prog:read_u8(PLAYER_DATA_ADDR + 36) * 256
local gold = prog:read_u8(PLAYER_DATA_ADDR + 43) + prog:read_u8(PLAYER_DATA_ADDR + 44) * 256 + prog:read_u8(PLAYER_DATA_ADDR + 45) * 65536
local stats_ok = true
for k = 1, 6 do
    if prog:read_u8(PLAYER_DATA_ADDR + 26 + k) ~= EXP_STATS[k] then stats_ok = false end
end
local got_items = {{}}
for slot = 0, {TOTAL_INV_SLOTS - 1} do
    local lo = {inv_fn}(slot, 0)
    if lo ~= 0xFF then
        local lid = lo + ((({inv_fn}(slot, 7) & 0x40) ~= 0) and 255 or 0)
        got_items[#got_items + 1] = {{slot, lid, {inv_fn}(slot, 1)}}
    end
end
local items_ok = (#got_items == #EXP_ITEMS)
if items_ok then
    for idx = 1, #EXP_ITEMS do
        if got_items[idx][1] ~= EXP_ITEMS[idx][1] or got_items[idx][2] ~= EXP_ITEMS[idx][2] or got_items[idx][3] ~= EXP_ITEMS[idx][3] then
            items_ok = false
        end
    end
end
assert_line("{label}",
    dlvl == EXP_DLVL and gold == EXP_GOLD and hp == EXP_HP and mhp == EXP_MHP and stats_ok and items_ok{diag_arg})
"""
    return exp, block


def check_loaded_ram_slices(port_name: str, pl: bytes, inv_raw: bytes, repo_root: Path = REPO_ROOT) -> list[str]:
    """Compare raw loaded RAM player_data + inv_item_id bytes against the port's V2 fixture."""
    exp, _ = read_v2_fixture(port_name, repo_root)
    parsed = _parse_player_and_inv(pl, inv_raw)
    errors: list[str] = []
    for key in ("dlvl", "gold", "hp", "mhp", "stats", "inv_items"):
        if parsed[key] != exp[key]:
            errors.append(f"{port_name}: loaded {key}={parsed[key]!r} != expected {exp[key]!r}")
    return errors


def validate_v2_fixtures(schema: dict, repo_root: Path = REPO_ROOT) -> list[str]:
    errors: list[str] = []
    manifest_path = repo_root / "tests" / "fixtures" / "save_v2" / "manifest.json"
    if not manifest_path.is_file():
        return [f"missing V2 fixture manifest: {manifest_path}"]
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return [f"invalid JSON in {manifest_path}: {exc}"]

    if manifest.get("source_commit") != "1eaafb8c":
        errors.append(f"V2 manifest source_commit={manifest.get('source_commit')!r} != '1eaafb8c'")
    v2_compat = schema["legacy_v2_read_compat"]
    if manifest.get("save_version") != v2_compat["version_byte"]:
        errors.append(
            f"V2 manifest save_version={manifest.get('save_version')!r} != {v2_compat['version_byte']}"
        )

    manifest_ports = manifest.get("ports")
    if not isinstance(manifest_ports, dict):
        return errors + ["V2 manifest missing 'ports' mapping"]

    schema_ports = schema["ports"]
    if set(manifest_ports.keys()) != set(schema_ports.keys()):
        errors.append(
            f"V2 manifest ports {sorted(manifest_ports.keys())} != schema ports {sorted(schema_ports.keys())}"
        )

    for port_name, port_schema in schema_ports.items():
        entry = manifest_ports.get(port_name)
        if not isinstance(entry, dict):
            errors.append(f"V2 manifest missing port entry {port_name}")
            continue
        rel_file = entry.get("file")
        if not isinstance(rel_file, str) or not rel_file or "/" in rel_file or "\\" in rel_file:
            errors.append(f"V2 manifest {port_name}: invalid relative filename {rel_file!r}")
            continue
        bin_path = manifest_path.parent / rel_file
        if not bin_path.is_file():
            errors.append(f"V2 manifest {port_name}: missing fixture file {bin_path}")
            continue

        data = bin_path.read_bytes()
        expected_large = port_schema["layout_id"] == 2
        expected_len = v2_compat["large_stream_bytes" if expected_large else "compact_stream_bytes"]
        expected_magic_prefix = v2_compat["alt_magic_ports"].get(port_name, v2_compat["default_magic"])
        expected_hdr = expected_magic_prefix.encode("ascii") + bytes([v2_compat["version_byte"]])
        actual_sha = hashlib.sha256(data).hexdigest()

        if entry.get("large_map") is not expected_large:
            errors.append(f"V2 manifest {port_name}: large_map={entry.get('large_map')!r} != {expected_large!r}")
        if entry.get("save_version") != v2_compat["version_byte"]:
            errors.append(f"V2 manifest {port_name}: save_version={entry.get('save_version')!r} != 34")
        if entry.get("magic") != expected_magic_prefix:
            errors.append(f"V2 manifest {port_name}: magic={entry.get('magic')!r} != {expected_magic_prefix!r}")
        if entry.get("byte_length") != expected_len or len(data) != expected_len:
            errors.append(
                f"V2 manifest {port_name}: byte_length={entry.get('byte_length')} file_len={len(data)} != {expected_len}"
            )
        if entry.get("sha256") != actual_sha:
            errors.append(f"V2 manifest {port_name}: sha256 {entry.get('sha256')} != {actual_sha}")
        if data[:8] != expected_hdr:
            errors.append(f"V2 fixture {port_name}: header {data[:8]!r} != {expected_hdr!r}")

        try:
            parsed = extract_save_invariants(data)
        except ValueError as exc:
            errors.append(f"V2 fixture {port_name}: {exc}")
            continue
        if not parsed["checksum_ok"]:
            errors.append(f"V2 fixture {port_name}: invalid trailing checksum")
        if not parsed["inv_items"]:
            errors.append(f"V2 fixture {port_name}: empty inventory")
        for key in ("dlvl", "gold", "hp", "mhp", "stats", "inv_items"):
            if entry.get(key) != parsed[key]:
                errors.append(f"V2 manifest {port_name}: {key}={entry.get(key)!r} != parsed {parsed[key]!r}")

    return errors


def _compare_v2_monsters(port_name: str, v2_mon: bytes, actual_mon: bytes, label: str) -> list[str]:
    """Compare active/empty V2 monster slots 0..31 (x, y, type, hp_lo, hp_hi; full empty slots)."""
    errors: list[str] = []
    for slot in range(32):
        s_off = slot * 12
        exp_slot = v2_mon[s_off : s_off + 12]
        got_slot = actual_mon[s_off : s_off + 12]
        if exp_slot[2] == 0xFF:
            if got_slot[2] != 0xFF:
                errors.append(f"{port_name}: {label} slot {slot} type={got_slot[2]:#02x} != empty $ff")
                break
        elif got_slot[:5] != exp_slot[:5]:
            errors.append(
                f"{port_name}: {label} slot {slot} (x,y,type,hp)={list(got_slot[:5])} != V2 {list(exp_slot[:5])}"
            )
            break
    return errors


def verify_upgraded_v3_save(port_name: str, save_path: Path, schema: dict, repo_root: Path = REPO_ROOT) -> list[str]:
    """Validate an upgraded V3 save file against save_schema.json and the source V2 fixture."""
    errors: list[str] = []
    if port_name not in schema["ports"]:
        return [f"unknown port {port_name!r}"]
    port_schema = schema["ports"][port_name]
    expected, v2_data = read_v2_fixture(port_name, repo_root)

    data = save_path.read_bytes()
    expected_len = port_schema["stream_bytes"]
    # CP/M pads SAVE0.SAV to 128-byte BDOS records (136 * 128 = 17,408 B).
    if port_name in ("cpm", "cpm8080") and len(data) > expected_len and len(data) % 128 == 0:
        if any(b != 0 for b in data[expected_len:]):
            errors.append(f"{port_name}: non-zero CP/M padding bytes after offset {expected_len}")
        data = data[:expected_len]

    expected_hdr = b"M8SV" + bytes([
        port_schema["platform_id"],
        port_schema["layout_id"],
        port_schema["max_monsters"],
        schema["version_byte"],
    ])
    if len(data) != expected_len:
        errors.append(f"{port_name}: V3 length {len(data)} != {expected_len}")
    if data[:8] != expected_hdr:
        errors.append(f"{port_name}: V3 header {data[:8]!r} != {expected_hdr!r}")
    if len(data) >= INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS + 2:
        parsed = extract_save_invariants(data)
        v2_parsed = extract_save_invariants(v2_data)
        if not parsed["checksum_ok"]:
            errors.append(f"{port_name}: V3 checksum mismatch")
        for key in ("pos", "dlvl", "gold", "hp", "mhp", "stats", "inv_items"):
            if parsed[key] != v2_parsed[key]:
                errors.append(f"{port_name}: V3 {key}={parsed[key]!r} != V2 {v2_parsed[key]!r}")
        if data[INV_STREAM_OFFSET : INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS] != v2_data[INV_STREAM_OFFSET : INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS]:
            errors.append(f"{port_name}: V3 8-array inventory block drifted from V2 source")
        mon_off = MONSTER_STREAM_OFFSET[port_schema["layout_id"]]
        if len(v2_data) >= mon_off + V2_MONSTER_BYTES and len(data) >= mon_off + V2_MONSTER_BYTES:
            errors.extend(
                _compare_v2_monsters(
                    port_name,
                    v2_data[mon_off : mon_off + V2_MONSTER_BYTES],
                    data[mon_off : mon_off + V2_MONSTER_BYTES],
                    "V3 monster_table",
                )
            )
            if port_schema["max_monsters"] == 48 and len(data) >= mon_off + V3_LARGE_MONSTER_BYTES:
                if data[mon_off + V2_MONSTER_BYTES : mon_off + V3_LARGE_MONSTER_BYTES] != b"\xff" * 192:
                    errors.append(f"{port_name}: V3 save monster slots 32..47 not padded $FF")
    return errors


def parse_vice_mem_dump(log_path: Path) -> dict[int, int]:
    """Parse VICE monitor `m` dump lines (`>C:xxxx ...`) into an address->byte map."""
    mem: dict[int, int] = {}
    for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = re.match(r"^>C:([0-9A-Fa-f]{4})\s+(.+)$", line.strip())
        if not m:
            continue
        addr = int(m.group(1), 16)
        for tok in m.group(2).split()[:16]:
            if len(tok) == 2 and all(c in "0123456789abcdefABCDEF" for c in tok):
                mem[addr] = int(tok, 16)
                addr += 1
            else:
                break
    return mem


def verify_vice_dump(
    port_name: str,
    log_path: Path,
    player_data_addr: int,
    inv_item_addr: int,
    monster_table_addr: int | None,
    repo_root: Path = REPO_ROOT,
) -> list[str]:
    """Validate VICE monitor memory dump invariants against tests/fixtures/save_v2/manifest.json."""
    expected, v2_data = read_v2_fixture(port_name, repo_root)
    mem = parse_vice_mem_dump(log_path)

    for i in range(PL_STRUCT_SIZE):
        if (player_data_addr + i) not in mem:
            return [f"{port_name}: missing player_data byte at ${player_data_addr + i:04X} in {log_path}"]
    for i in range(8 * TOTAL_INV_SLOTS):
        if (inv_item_addr + i) not in mem:
            return [f"{port_name}: missing inv_item_id byte at ${inv_item_addr + i:04X} in {log_path}"]

    pl = bytes(mem[player_data_addr + i] for i in range(PL_STRUCT_SIZE))
    inv_raw = bytes(mem[inv_item_addr + i] for i in range(8 * TOTAL_INV_SLOTS))
    errors = check_loaded_ram_slices(port_name, pl, inv_raw, repo_root)
    if inv_raw != v2_data[INV_STREAM_OFFSET : INV_STREAM_OFFSET + 8 * TOTAL_INV_SLOTS]:
        errors.append(f"{port_name}: loaded RAM 8-array inventory block drifted from V2 source")

    if monster_table_addr is not None:
        v2_mon = bytes(mem.get(monster_table_addr + i, 0x100) & 0xFF for i in range(V2_MONSTER_BYTES))
        missing_mon = [i for i in range(V2_MONSTER_BYTES) if (monster_table_addr + i) not in mem]
        if missing_mon:
            errors.append(f"{port_name}: missing monster_table byte at ${monster_table_addr + missing_mon[0]:04X}")
        else:
            mon_off = MONSTER_STREAM_OFFSET[2 if expected["large_map"] else 1]
            errors.extend(
                _compare_v2_monsters(
                    port_name,
                    v2_data[mon_off : mon_off + V2_MONSTER_BYTES],
                    v2_mon,
                    "loaded monster_table",
                )
            )
    if expected["large_map"]:
        if monster_table_addr is None:
            errors.append(f"{port_name}: monster_table address required for large_map port")
        else:
            tail_start = monster_table_addr + V2_MONSTER_BYTES
            tail = [mem.get(tail_start + i) for i in range(192)]
            if tail != [0xFF] * 192:
                errors.append(f"{port_name}: monster slots 32..47 not padded $FF (head={tail[:12]})")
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

    errors.extend(validate_v2_fixtures(schema, repo_root))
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

    fixture_errs = validate_v2_fixtures(schema, REPO_ROOT)
    if fixture_errs:
        print(f"SELFTEST FAIL: valid V2 fixtures rejected: {fixture_errs}", file=sys.stderr)
        return 1

    print("check_save_schema.py --selftest: OK")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Moria8 Save Schema V3 manifest.")
    parser.add_argument("--selftest", action="store_true", help="Run internal self-tests on schema logic.")
    parser.add_argument("--schema-only", action="store_true", help="Validate JSON schema consistency only.")
    parser.add_argument(
        "--verify-v3",
        nargs=2,
        metavar=("PORT", "SAVE_PATH"),
        help="Validate an upgraded V3 save file against save_schema.json and tests/fixtures/save_v2/manifest.json.",
    )
    parser.add_argument(
        "--verify-vice-dump",
        nargs=5,
        metavar=("PORT", "LOG_PATH", "PLAYER_DATA_HEX", "INV_ITEM_HEX", "MONSTER_TABLE_HEX"),
        help="Validate VICE monitor memory dump invariants against tests/fixtures/save_v2/manifest.json.",
    )
    args = parser.parse_args()

    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    if args.selftest:
        return run_selftest(schema)
    if args.verify_v3:
        port_name, save_path_str = args.verify_v3
        errs = verify_upgraded_v3_save(port_name, Path(save_path_str), schema)
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print(f"Upgraded V3 save OK for {port_name}: {save_path_str}")
        return 0
    if args.verify_vice_dump:
        port_name, log_str, pd_hex, inv_hex, mt_hex = args.verify_vice_dump
        mt_addr = None if mt_hex == "-" else int(mt_hex, 16)
        errs = verify_vice_dump(
            port_name, Path(log_str), int(pd_hex, 16), int(inv_hex, 16), mt_addr
        )
        if errs:
            for err in errs:
                print(f"ERROR: {err}", file=sys.stderr)
            return 1
        print(f"VICE loaded V2 invariants OK for {port_name}")
        return 0

    errors = validate_schema_dict(schema) if args.schema_only else validate_repo_sources(schema)
    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    print(f"Save schema V{schema['schema_version']} ({schema['version_hex']}) OK across {len(schema['ports'])} ports.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
