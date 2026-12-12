#!/usr/bin/env python3
"""Validate VIC-20 UltiMem 8 MB artifacts, .crt/.bin/.zip packaging, and static memory rules."""

from __future__ import annotations

import argparse
import re
import struct
import sys
import tempfile
import unittest
import zipfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
TOOLS_DIR = ROOT / "tools"
VIC20_DIR = Path(__file__).resolve().parent
BUILD_DEFAULT = ROOT / "build" / "vic20"
CRT_DEFAULT = ROOT / "build" / "moria8-vic20.crt"
DATA_DEFAULT = ROOT / "data"

if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))
import make_vic20_ultimem  # noqa: E402

BANK_SIZE = 0x2000
TOTAL_BANKS = 1024
CRT_HEADER_SIZE = 64
CRT_CHIP_HEADER_SIZE = 16
CRT_CHIP_PACKET_SIZE = CRT_CHIP_HEADER_SIZE + BANK_SIZE
EXPECTED_CRT_SIZE = CRT_HEADER_SIZE + TOTAL_BANKS * CRT_CHIP_PACKET_SIZE

SYMBOL_RE = re.compile(r"^\.label\s+([A-Za-z0-9_]+)=\$([0-9a-fA-F]+)(?:\s*\{)?$")
CONST_RE = re.compile(r"^\s*\.const\s+([A-Za-z0-9_]+)\s*=\s*(\$[0-9a-fA-F]+|\d+)\b")
SEGMENT_RE = re.compile(r"^\s*\.segment\s+([A-Za-z0-9_]+)\b")
STORE_BLK5_RE = re.compile(
    r"(?:^|[;:])\s*(?:sta|stx|sty)\s+(?:ULTIMEM_CFG1|ULTIMEM_CFG2|ULTIMEM_BLK5_BANK_LO|ULTIMEM_BLK5_BANK_HI|\$9ff1|\$9ff2|\$9ffe|\$9fff)\b",
    re.IGNORECASE,
)
STORE_BLK3_RE = re.compile(
    r"(?:^|[;:])\s*(?:sta|stx|sty)\s+(?:ULTIMEM_BLK3_BANK_(?:LO|HI)|\$9ff[cd])\b",
    re.IGNORECASE,
)


class ContractViolation(Exception):
    """Raised when a VIC-20 build artifact or source file breaks the memory contract."""


@dataclass(frozen=True)
class BinarySpec:
    filename: str
    start: int
    limit: int
    end_symbol: str | None = None
    min_payload: int = 1
    signature: bytes = b""
    accept_raw_size: tuple[int, int] | None = None


PRG_SPECS: tuple[BinarySpec, ...] = (
    BinarySpec("vic.lowtramp", 0x0B00, 0x0F00, "vic_low_tramp_end"),
    BinarySpec("moria8.res.prg", 0x2400, 0x6000, "program_end"),
    BinarySpec("vic.blk3main", 0x6000, 0x8000, "vic_blk3main_end"),
    BinarySpec("vic.blk3mon", 0x6000, 0x8000, "vic_blk3mon_end"),
    BinarySpec("vic.blk3aux", 0x6000, 0x8000, "vic_blk3aux_end"),
    BinarySpec("vic.bank", 0xA000, 0xC000, "vic_runtime_end"),
    BinarySpec("ovl.start", 0xA000, 0xC000, "ovl_start_end"),
    BinarySpec("ovl.town", 0xA000, 0xC000, "ovl_town_end"),
    BinarySpec("ovl.death", 0xA000, 0xC000, "ovl_death_end"),
    BinarySpec("ovl.gen", 0xA000, 0xC000, "ovl_gen_end"),
    BinarySpec("ovl.help", 0xA000, 0xC000, "ovl_help_end"),
    BinarySpec("ovl.ui", 0xA000, 0xC000, "ovl_ui_end"),
    BinarySpec("ovl.items", 0xA000, 0xC000, "ovl_items_end"),
    BinarySpec("ovl.spell", 0xA000, 0xC000, "ovl_spell_end"),
    BinarySpec("ovl.modal", 0xA000, 0xC000, "ovl_modal_misc_end"),
    BinarySpec("ovl.chest", 0xA000, 0xC000, "ovl_chest_end"),
    BinarySpec("ovl.home", 0xA000, 0xB000, "ovl_home_end"),
    BinarySpec("ovl.title", 0xB000, 0xC000, "ovl_title_end"),
    BinarySpec("ovl.storage", 0xA000, 0xC000, "ovl_storage_end"),
    BinarySpec("legalui", 0xA000, 0xB000, "legal_code_end"),
    BinarySpec("monster.ext", 0xB000, 0xC000, accept_raw_size=(2232, 0x1000), min_payload=2232),
    BinarySpec("vic.auxdata", 0xAF00, 0xC000, "vic_auxdata_end"),
    BinarySpec("vic.huffdata", 0xA000, 0xC000, "vic_huffdata_end"),
    BinarySpec("monster.cat", 0xA000, 0xC000, "catalog_bank_end"),
    BinarySpec("item.cat", 0xA000, 0xC000, accept_raw_size=(4, 0x2000), min_payload=4, signature=b"ITM2"),
)


def parse_symbols(path: Path) -> dict[str, int]:
    if not path.is_file():
        raise ContractViolation(f"missing symbol file: {path}")
    symbols: dict[str, int] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        m = SYMBOL_RE.match(raw.strip())
        if m:
            symbols[m.group(1)] = int(m.group(2), 16)
    return symbols


def parse_constants(path: Path) -> dict[str, int]:
    if not path.is_file():
        raise ContractViolation(f"missing source file: {path}")
    consts: dict[str, int] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        m = CONST_RE.match(line)
        if m:
            val_str = m.group(2)
            consts[m.group(1)] = int(val_str[1:], 16) if val_str.startswith("$") else int(val_str, 10)
    return consts


def prg_or_raw_extent(blob: bytes, spec: BinarySpec) -> tuple[int, int, bytes]:
    if spec.accept_raw_size is not None:
        if len(blob) >= 2 and (blob[0] | (blob[1] << 8)) == spec.start:
            payload = blob[2:]
        else:
            payload = blob
        lo, hi = spec.accept_raw_size
        if not (lo <= len(payload) <= hi):
            raise ContractViolation(
                f"{spec.filename}: payload {len(payload)} B outside [{lo}, {hi}]"
            )
        if spec.signature and not payload.startswith(spec.signature):
            raise ContractViolation(f"{spec.filename}: signature mismatch")
        return spec.start, spec.start + len(payload), payload

    if len(blob) < 3:
        raise ContractViolation(f"{spec.filename}: truncated PRG ({len(blob)} B)")
    start = blob[0] | (blob[1] << 8)
    if start != spec.start:
        raise ContractViolation(
            f"{spec.filename}: load ${start:04X}, expected ${spec.start:04X}"
        )
    payload = blob[2:]
    if len(payload) < spec.min_payload:
        raise ContractViolation(
            f"{spec.filename}: payload {len(payload)} B < {spec.min_payload} B"
        )
    end = start + len(payload)
    if end > spec.limit:
        raise ContractViolation(
            f"{spec.filename}: end ${end:04X} exceeds ${spec.limit:04X}"
        )
    if spec.signature and not payload.startswith(spec.signature):
        raise ContractViolation(f"{spec.filename}: signature mismatch")
    return start, end, payload


def verify_build_artifacts(build_dir: Path) -> tuple[int, dict[str, int]]:
    main_syms = parse_symbols(build_dir / "main.sym")
    checks = 0
    payload_sizes: dict[str, int] = {}

    boot_path = build_dir / "boot.bin"
    if not boot_path.is_file():
        raise ContractViolation(f"missing build artifact: {boot_path}")
    boot_bytes = boot_path.read_bytes()
    if not (1 <= len(boot_bytes) <= make_vic20_ultimem.BANK0_BOOT_LIMIT):
        raise ContractViolation(
            f"boot.bin size {len(boot_bytes)} B outside 1..{make_vic20_ultimem.BANK0_BOOT_LIMIT}"
        )
    boot_sym_path = build_dir / "boot.sym"
    if boot_sym_path.is_file():
        boot_syms = parse_symbols(boot_sym_path)
        if "boot_stub_end" not in boot_syms:
            raise ContractViolation("boot.sym missing boot_stub_end")
        expected_boot_end = 0xA000 + len(boot_bytes)
        if boot_syms["boot_stub_end"] != expected_boot_end:
            raise ContractViolation(
                f"boot.bin end ${expected_boot_end:04X} != boot_stub_end ${boot_syms['boot_stub_end']:04X}"
            )
    print(f"ASSERT boot.bin PASS $A000-${0xA000 + len(boot_bytes) - 1:04X}")
    checks += 1

    for font_name in ("font_4x8_left.bin", "font_4x8_right.bin"):
        font_path = build_dir / font_name
        if not font_path.is_file():
            raise ContractViolation(f"missing build artifact: {font_path}")
        flen = len(font_path.read_bytes())
        if flen != 1024:
            raise ContractViolation(f"{font_name}: size {flen} B != 1024 B")
        print(f"ASSERT {font_name} PASS {flen}B")
        checks += 1

    title_path = build_dir / "title.prg"
    if not title_path.is_file():
        raise ContractViolation(f"missing build artifact: {title_path}")
    title_raw = title_path.read_bytes()
    if len(title_raw) < 3:
        raise ContractViolation("title.prg truncated")
    title_payload = title_raw[2:]
    if not (1 <= len(title_payload) <= make_vic20_ultimem.BANK0_TITLE_LIMIT):
        raise ContractViolation(
            f"title.prg payload {len(title_payload)} B exceeds {make_vic20_ultimem.BANK0_TITLE_LIMIT} B"
        )
    print(f"ASSERT title.prg PASS {len(title_payload)}B")
    checks += 1

    for spec in PRG_SPECS:
        path = build_dir / spec.filename
        if not path.is_file():
            raise ContractViolation(f"missing build artifact: {path}")
        start, end, payload = prg_or_raw_extent(path.read_bytes(), spec)
        payload_sizes[spec.filename] = len(payload)
        if spec.end_symbol:
            if spec.end_symbol not in main_syms:
                raise ContractViolation(f"main.sym missing {spec.end_symbol}")
            linked_end = main_syms[spec.end_symbol]
            if end != linked_end:
                raise ContractViolation(
                    f"{spec.filename}: emitted end ${end:04X} != {spec.end_symbol} ${linked_end:04X}"
                )
        print(f"ASSERT {spec.filename} PASS ${start:04X}-${end - 1:04X}")
        checks += 1

    res_total = (
        payload_sizes["vic.lowtramp"]
        + payload_sizes["moria8.res.prg"]
        + payload_sizes["vic.blk3main"]
    )
    if res_total > make_vic20_ultimem.RESIDENT_FLASH_CAP:
        raise ContractViolation(
            f"resident stream {res_total} B exceeds Flash Banks 1..3 cap "
            f"{make_vic20_ultimem.RESIDENT_FLASH_CAP} B"
        )
    print(f"ASSERT resident-banks-1..3 PASS {res_total}/{make_vic20_ultimem.RESIDENT_FLASH_CAP}B")
    checks += 1

    return checks, main_syms


def parse_crt_banks(crt_bytes: bytes) -> bytes:
    if len(crt_bytes) != EXPECTED_CRT_SIZE:
        raise ContractViolation(
            f".crt size {len(crt_bytes)} B != expected {EXPECTED_CRT_SIZE} B"
        )
    if not crt_bytes.startswith(b"VIC20 CARTRIDGE "):
        raise ContractViolation(".crt missing 'VIC20 CARTRIDGE ' signature")

    reassembled = bytearray()
    pos = CRT_HEADER_SIZE
    for bank in range(TOTAL_BANKS):
        hdr = crt_bytes[pos : pos + CRT_CHIP_HEADER_SIZE]
        if not hdr.startswith(b"CHIP"):
            raise ContractViolation(f".crt bank {bank}: missing CHIP header at 0x{pos:x}")
        pkt_len = struct.unpack_from(">I", hdr, 4)[0]
        if pkt_len != CRT_CHIP_PACKET_SIZE:
            raise ContractViolation(
                f".crt bank {bank}: CHIP packet length {pkt_len} != {CRT_CHIP_PACKET_SIZE}"
            )
        payload = crt_bytes[pos + CRT_CHIP_HEADER_SIZE : pos + CRT_CHIP_PACKET_SIZE]
        reassembled.extend(payload)
        pos += CRT_CHIP_PACKET_SIZE
    return bytes(reassembled)


def verify_ultimem_images(
    build_dir: Path, crt_path: Path, data_dir: Path, zip_path: Path | None
) -> int:
    checks = 0
    if not crt_path.is_file():
        raise ContractViolation(f"missing .crt image: {crt_path}")
    bin_path = build_dir / "moria8-vic20.bin"
    if not bin_path.is_file():
        raise ContractViolation(f"missing .bin image: {bin_path}")

    crt_bytes = crt_path.read_bytes()
    crt_banks = parse_crt_banks(crt_bytes)
    bin_bytes = bin_path.read_bytes()
    if len(bin_bytes) != TOTAL_BANKS * BANK_SIZE:
        raise ContractViolation(
            f".bin size {len(bin_bytes)} B != {TOTAL_BANKS * BANK_SIZE} B"
        )
    if crt_banks != bin_bytes:
        raise ContractViolation(".crt CHIP payloads do not match moria8-vic20.bin")
    print(f"ASSERT ultimem-crt-bin-match PASS {TOTAL_BANKS} banks ({len(bin_bytes)}B)")
    checks += 1

    # Verify normalized LICENSE & SOURCE-OFFER + boot copy descriptor sentinel in Bank 0.
    lic_raw = (data_dir / "LICENSE").read_bytes()
    src_raw = (data_dir / "SOURCE-OFFER").read_bytes()
    exp_lic = make_vic20_ultimem.format_legal_asset(
        lic_raw, "LICENSE", make_vic20_ultimem.BANK0_LICENSE_LIMIT
    )
    exp_src = make_vic20_ultimem.format_legal_asset(
        src_raw, "SOURCE-OFFER", make_vic20_ultimem.BANK0_SRCOFFER_LIMIT
    )
    lic_off = make_vic20_ultimem.BANK0_LICENSE_OFF
    src_off = make_vic20_ultimem.BANK0_SRCOFFER_OFF
    if bin_bytes[lic_off : lic_off + len(exp_lic)] != exp_lic:
        raise ContractViolation("Bank 0 LICENSE payload does not match data/LICENSE")
    if bin_bytes[src_off : src_off + len(exp_src)] != exp_src:
        raise ContractViolation("Bank 0 SOURCE-OFFER payload does not match data/SOURCE-OFFER")

    desc_off = make_vic20_ultimem.BANK0_DESC_OFF
    desc_win = bin_bytes[desc_off : desc_off + make_vic20_ultimem.BANK0_DESC_LIMIT]
    pos = 0
    desc_count = 0
    while pos < len(desc_win):
        bank_id = desc_win[pos]
        if bank_id == 0xFF:
            break
        if pos + 7 > len(desc_win):
            raise ContractViolation("Boot descriptor truncated before $FF sentinel")
        if not (make_vic20_ultimem.RESIDENT_BANK_FIRST <= bank_id <= make_vic20_ultimem.RESIDENT_BANK_LAST):
            raise ContractViolation(f"Boot descriptor points outside resident banks 1..3: bank {bank_id}")
        desc_count += 1
        pos += 7
    else:
        raise ContractViolation("Boot descriptor table missing $FF terminator")
    if desc_count == 0:
        raise ContractViolation("Boot descriptor table is empty")
    print(f"ASSERT bank0-legal-and-descriptors PASS {desc_count} descriptors")
    checks += 1

    # Verify Flash Save Sectors 3..7 + upper Flash (Banks 24..1023) are virgin 0xFF.
    save_area_start = 24 * BANK_SIZE
    dirty_slice = bin_bytes[save_area_start:]
    if dirty_slice.strip(b"\xFF"):
        first_dirty = next(i for i, b in enumerate(dirty_slice) if b != 0xFF)
        bank_idx = 24 + (first_dirty // BANK_SIZE)
        bank_off = first_dirty % BANK_SIZE
        raise ContractViolation(
            f"Flash save sectors 3..7 not virgin $FF: byte 0x{dirty_slice[first_dirty]:02X} "
            f"at Bank {bank_idx} +${bank_off:04X}"
        )
    print(f"ASSERT flash-save-sectors-3..7-virgin PASS {TOTAL_BANKS - 24} banks $FF")
    checks += 1

    if zip_path is not None and zip_path.is_file():
        with zipfile.ZipFile(zip_path, "r") as zf:
            names = set(zf.namelist())
            required = {"moria8-vic20.crt", "moria8-vic20.bin", "LICENSE", "SOURCE-OFFER", "README.TXT"}
            missing = required - names
            if missing:
                raise ContractViolation(f"{zip_path.name} missing entries: {sorted(missing)}")
            if zf.read("LICENSE") != lic_raw:
                raise ContractViolation(f"{zip_path.name}: LICENSE mismatch")
            if zf.read("SOURCE-OFFER") != src_raw:
                raise ContractViolation(f"{zip_path.name}: SOURCE-OFFER mismatch")
            if zf.read("moria8-vic20.crt") != crt_bytes:
                raise ContractViolation(f"{zip_path.name}: moria8-vic20.crt mismatch")
            if zf.read("moria8-vic20.bin") != bin_bytes:
                raise ContractViolation(f"{zip_path.name}: moria8-vic20.bin mismatch")
        print(f"ASSERT {zip_path.name} PASS {len(names)} entries")
        checks += 1

    return checks


def verify_static_sources(vic20_dir: Path, main_syms: dict[str, int] | None = None) -> int:
    checks = 0
    mem_consts = parse_constants(vic20_dir / "memory.s")

    save_keys = (
        "VIC_FLASH_SAVE_BANK_0",
        "VIC_FLASH_SAVE_BANK_1",
        "VIC_FLASH_SAVE_BANK_2",
        "VIC_FLASH_SAVE_BANK_3",
        "VIC_FLASH_HOF_BANK",
    )
    save_banks = [mem_consts[k] for k in save_keys]
    if len(set(save_banks)) != len(save_banks):
        raise ContractViolation(f"Duplicate Flash save banks: {save_banks}")
    for k, b in zip(save_keys, save_banks):
        if not (24 <= b < 64) or (b % 8) != 0:
            raise ContractViolation(
                f"{k}={b} must be 64 KB sector-aligned (24..63, multiple of 8)"
            )

    code_bank_keys = (
        "VIC_BANK_BLK3_MON",
        "VIC_BANK_RUNTIME",
        "VIC_BANK_BLK3_AUX",
        "VIC_BANK_LEGAL_EXT",
        "VIC_BANK_AUXDATA",
        "VIC_BANK_HUFFDATA",
        "VIC_BANK_CATALOG",
        "VIC_BANK_ITEM_CAT",
    )
    code_banks = [mem_consts[k] for k in code_bank_keys]
    if len(set(code_banks)) != len(code_banks):
        raise ContractViolation(f"Overlapping code/data bank constants: {code_banks}")
    if set(code_banks) & set(save_banks):
        raise ContractViolation("Code/data bank overlaps Flash save sectors 3..7")
    expected_fixed = {
        "SCREEN_RAM": 0x0600,
        "VIC_SCREEN_MATRIX": 0x1000,
        "VIC_BITMAP_BASE": 0x1100,
    }
    for key, exp_val in expected_fixed.items():
        if mem_consts.get(key) != exp_val:
            raise ContractViolation(
                f"memory.s {key}=${mem_consts.get(key, -1):04X}, expected ${exp_val:04X}"
            )
    print("ASSERT memory-s-layout PASS save sectors 3..7 & fixed RAM/VRAM")
    checks += 1

    if main_syms is not None:
        kernal_zp_aliases = {
            "zp_kernal_status": 0x90,
            "zp_kbdbuf_count": 0xC6,
            "zp_screen_editor_state": 0xCC,
            "zp_screen_editor_mode": 0xD8,
            "zp_temp_ptr": 0xFE,
            "zp_temp_ptr_hi": 0xFF,
        }
        bad_zp: list[str] = []
        for sym, addr in main_syms.items():
            if not sym.startswith("zp_"):
                continue
            if sym in kernal_zp_aliases:
                if addr != kernal_zp_aliases[sym]:
                    bad_zp.append(f"{sym}=${addr:02X}!=${kernal_zp_aliases[sym]:02X}")
                continue
            if not (0x02 <= addr <= 0x8F):
                bad_zp.append(f"{sym}=${addr:02X}")
        if bad_zp:
            raise ContractViolation(f"ZP symbols outside $02-$8F: {', '.join(bad_zp[:8])}")
        print("ASSERT zp-bounds PASS $02-$8F")
        checks += 1

    # Verify all non-boot writes to ULTIMEM_CFG2 / ULTIMEM_BLK5_BANK_* / ULTIMEM_BLK3_BANK_* live in unbanked RAM.
    # Follow #import directives under active .segment state so banked included modules (e.g. storage_flash.s,
    # storage_iec.s, disk_setup_vic20.s, legal_sysinfo.s, legal_stream.s) are checked in their caller's segment.
    allowed_segs = {"Default", "VicLowTramp"}
    bad_bank_writes: list[str] = []
    source_files = sorted(vic20_dir.glob("*.s")) + sorted((vic20_dir / "hal").glob("*.s"))
    import_re = re.compile(r'^\s*#import\s+"([^"]+)"')
    visited_files: set[Path] = set()

    def _resolve_import(parent: Path, name: str) -> Path | None:
        for base in (parent.parent, vic20_dir, vic20_dir.parent / "common", ROOT / "core" / "6502"):
            cand = (base / name).resolve()
            if cand.exists() and cand.is_file():
                return cand
        return None

    def _scan_file(s_path: Path, state: dict[str, str]) -> None:
        r_path = s_path.resolve()
        if r_path in visited_files or s_path.name == "boot.s":
            return
        visited_files.add(r_path)
        macro_pending = False
        macro_depth = 0
        for lineno, line in enumerate(s_path.read_text(encoding="utf-8").splitlines(), 1):
            code = line.split("//", 1)[0]
            in_macro = macro_pending or macro_depth > 0
            if re.match(r"^\s*\.macro\b", code):
                in_macro = True
                opens = code.count("{")
                closes = code.count("}")
                if opens > 0:
                    macro_depth += opens - closes
                    macro_pending = False
                else:
                    macro_pending = True
            elif in_macro:
                opens = code.count("{")
                closes = code.count("}")
                if macro_pending and opens > 0:
                    macro_pending = False
                macro_depth = max(0, macro_depth + opens - closes)
            if in_macro:
                continue
            imp_m = import_re.match(code)
            if imp_m:
                imp_path = _resolve_import(s_path, imp_m.group(1))
                if imp_path is not None:
                    _scan_file(imp_path, state)
                continue
            if re.match(r"^\s*\.pc\s*=\s*VIC_RESIDENT_BASE\b", code):
                state["seg"] = "Default"
                continue
            seg_m = SEGMENT_RE.match(code)
            if seg_m:
                state["seg"] = seg_m.group(1)
                continue
            if (STORE_BLK5_RE.search(code) or STORE_BLK3_RE.search(code)) and state["seg"] not in allowed_segs:
                try:
                    rel = s_path.relative_to(vic20_dir)
                except ValueError:
                    rel = r_path
                bad_bank_writes.append(f"{rel}:{lineno} ({state['seg']})")

    if (vic20_dir / "main.s").exists():
        _scan_file(vic20_dir / "main.s", {"seg": "Default"})
    for s_path in source_files:
        if s_path.resolve() not in visited_files:
            _scan_file(s_path, {"seg": "Default"})
    if bad_bank_writes:
        raise ContractViolation(
            "BLK5/BLK3/CFG2 write inside banked segment: " + ", ".join(bad_bank_writes)
        )
    print("ASSERT unbanked-blk5-switchers PASS Default/VicLowTramp only")
    checks += 1

    screen_text = (vic20_dir / "screen.s").read_text(encoding="utf-8")
    scr_consts = parse_constants(vic20_dir / "screen.s")
    if scr_consts.get("VIC_COLS_VALUE") != 0x14 or scr_consts.get("VIC_ROWS_VALUE") != 0x19:
        raise ContractViolation("screen.s must define VIC_COLS_VALUE=$14 and VIC_ROWS_VALUE=$19")
    if (
        scr_consts.get("VIC_NAT_COLS_VALUE") != 0x18
        or scr_consts.get("VIC_NAT_ROWS_VALUE") != 0x30
        or scr_consts.get("VIC_NAT_CR5_VALUE") != 0xC2
    ):
        raise ContractViolation(
            "screen.s must define VIC_NAT_COLS_VALUE=$18, VIC_NAT_ROWS_VALUE=$30, VIC_NAT_CR5_VALUE=$C2"
        )
    if not re.search(r"lda\s+#\$cc\b[^\n]*\n\s*sta\s+VIC_CR5\b", screen_text, re.IGNORECASE):
        raise ContractViolation("screen.s must write #$CC to VIC_CR5")
    if not re.search(r"lda\s+#\$01\b[\s\S]{0,80}?sta\s+VIC_HW_COLOR_RAM\b", screen_text, re.IGNORECASE):
        raise ContractViolation("screen.s must initialize VIC_HW_COLOR_RAM ($9400) to White ($01)")
    print("ASSERT vici-hybrid-regs PASS bmp=$14/$19/$CC/$01 nat=$18/$30/$C2")
    checks += 1

    sound_lines = (vic20_dir / "sound.s").read_text(encoding="utf-8").splitlines()
    for idx, line in enumerate(sound_lines):
        code = line.split("//", 1)[0]
        if re.match(r"^\s*sta\s+(?:VIC_SND_VOL|\$900e)\b", code, re.IGNORECASE):
            window = "\n".join(l.split("//", 1)[0] for l in sound_lines[max(0, idx - 4) : idx])
            if not re.search(r"and\s+#\$f0\b", window, re.IGNORECASE):
                raise ContractViolation(
                    f"sound.s:{idx + 1} writes $900E without masking upper aux nibble (and #$f0)"
                )
    print("ASSERT sound-900e-rmw PASS upper aux nibble preserved")
    checks += 1

    if (vic20_dir / "main.s").exists() and (TOOLS_DIR / "check_overlay_calls.py").exists():
        import check_overlay_calls as coc  # noqa: E402

        analysis = coc.analyze_port(coc.PORT_CONFIGS["vic20"], coc._repo_reader(ROOT))
        bank_violations = coc.find_vic20_bank_violations(analysis, repo_root=ROOT)
        if bank_violations:
            raise ContractViolation(
                "Cross-bank VIC-20 isolation violation(s): "
                + "; ".join(v.format() for v in bank_violations[:8])
            )
        print("ASSERT cross-bank-isolation PASS BLK3xBLK3/BLK5/overlay callers")
        checks += 1

    return checks


def check_all(build_dir: Path, crt_path: Path, data_dir: Path, zip_path: Path | None) -> int:
    total_checks = 0
    c1, syms = verify_build_artifacts(build_dir)
    total_checks += c1
    total_checks += verify_ultimem_images(build_dir, crt_path, data_dir, zip_path)
    total_checks += verify_static_sources(VIC20_DIR, syms)
    print(f"RESULT {total_checks} asserts 0 failures")
    return 0


class _ContractSelfTests(unittest.TestCase):
    def _make_fake_fixture(self, tmp: Path) -> tuple[Path, Path, Path, Path]:
        build_dir = tmp / "build" / "vic20"
        build_dir.mkdir(parents=True)
        data_dir = tmp / "data"
        data_dir.mkdir(parents=True)
        vic_dir = tmp / "vic20"
        vic_dir.mkdir(parents=True)

        (data_dir / "LICENSE").write_text("Moria8 License\n", encoding="ascii")
        (data_dir / "SOURCE-OFFER").write_text("Moria8 Source Offer\n", encoding="ascii")

        boot_bytes = b"\x00" * 64
        (build_dir / "boot.bin").write_bytes(boot_bytes)
        (build_dir / "boot.sym").write_text(f".label boot_stub_end=${0xA000 + len(boot_bytes):04x}\n")
        (build_dir / "font_4x8_left.bin").write_bytes(b"\xaa" * 1024)
        (build_dir / "font_4x8_right.bin").write_bytes(b"\x55" * 1024)
        (build_dir / "title.prg").write_bytes(b"\x00\x20" + b"\x20" * 32)

        syms: list[str] = [".label zp_entropy=$02"]
        for spec in PRG_SPECS:
            if spec.filename == "monster.ext":
                payload = b"\x01" * 2232
                (build_dir / spec.filename).write_bytes(payload)
            elif spec.filename == "item.cat":
                payload = b"ITM2" + b"\x00" * 16
                (build_dir / spec.filename).write_bytes(payload)
            else:
                payload = b"\xea" * max(spec.min_payload, 16)
                (build_dir / spec.filename).write_bytes(spec.start.to_bytes(2, "little") + payload)
                if spec.end_symbol:
                    syms.append(f".label {spec.end_symbol}=${spec.start + len(payload):04x}")
        (build_dir / "main.sym").write_text("\n".join(syms) + "\n")

        bin_bytes = bytearray([0xFF] * (TOTAL_BANKS * BANK_SIZE))
        exp_lic = make_vic20_ultimem.format_legal_asset(
            (data_dir / "LICENSE").read_bytes(), "LICENSE", make_vic20_ultimem.BANK0_LICENSE_LIMIT
        )
        exp_src = make_vic20_ultimem.format_legal_asset(
            (data_dir / "SOURCE-OFFER").read_bytes(), "SOURCE-OFFER", make_vic20_ultimem.BANK0_SRCOFFER_LIMIT
        )
        bin_bytes[make_vic20_ultimem.BANK0_LICENSE_OFF : make_vic20_ultimem.BANK0_LICENSE_OFF + len(exp_lic)] = exp_lic
        bin_bytes[make_vic20_ultimem.BANK0_SRCOFFER_OFF : make_vic20_ultimem.BANK0_SRCOFFER_OFF + len(exp_src)] = exp_src
        bin_bytes[make_vic20_ultimem.BANK0_DESC_OFF : make_vic20_ultimem.BANK0_DESC_OFF + 8] = (
            struct.pack("<BHHH", 1, 0xA000, 0x0B00, 16) + b"\xFF"
        )
        bin_path = build_dir / "moria8-vic20.bin"
        bin_path.write_bytes(bin_bytes)

        crt_path = tmp / "moria8-vic20.crt"
        crt_buf = bytearray(b"VIC20 CARTRIDGE ".ljust(CRT_HEADER_SIZE, b"\x00"))
        for b in range(TOTAL_BANKS):
            crt_buf.extend(b"CHIP" + struct.pack(">IHHHH", CRT_CHIP_PACKET_SIZE, 0, b, 0xA000, BANK_SIZE))
            crt_buf.extend(bin_bytes[b * BANK_SIZE : (b + 1) * BANK_SIZE])
        crt_path.write_bytes(crt_buf)

        zip_path = tmp / "moria8-vic20.zip"
        with zipfile.ZipFile(zip_path, "w") as zf:
            zf.write(crt_path, "moria8-vic20.crt")
            zf.write(bin_path, "moria8-vic20.bin")
            zf.write(data_dir / "LICENSE", "LICENSE")
            zf.write(data_dir / "SOURCE-OFFER", "SOURCE-OFFER")
            zf.writestr("README.TXT", "Moria8 VIC-20\n")

        (vic_dir / "memory.s").write_text(
            "\n".join(
                [
                    ".const VIC_BANK_BLK3_MON = 4",
                    ".const VIC_BANK_RUNTIME = 5",
                    ".const VIC_BANK_BLK3_AUX = 18",
                    ".const VIC_BANK_LEGAL_EXT = 19",
                    ".const VIC_BANK_AUXDATA = 20",
                    ".const VIC_BANK_HUFFDATA = 21",
                    ".const VIC_BANK_CATALOG = 22",
                    ".const VIC_BANK_ITEM_CAT = 23",
                    ".const VIC_FLASH_SAVE_BANK_0 = 24",
                    ".const VIC_FLASH_SAVE_BANK_1 = 32",
                    ".const VIC_FLASH_SAVE_BANK_2 = 40",
                    ".const VIC_FLASH_SAVE_BANK_3 = 48",
                    ".const VIC_FLASH_HOF_BANK = 56",
                    ".const SCREEN_RAM = $0600",
                    ".const VIC_SCREEN_MATRIX = $1000",
                    ".const VIC_BITMAP_BASE = $1100",
                ]
            )
            + "\n"
        )
        (vic_dir / "screen.s").write_text(
            ".const VIC_COLS_VALUE = $14\n.const VIC_ROWS_VALUE = $19\n"
            ".const VIC_NAT_COLS_VALUE = $18\n.const VIC_NAT_ROWS_VALUE = $30\n.const VIC_NAT_CR5_VALUE = $c2\n"
            " lda #$cc\n sta VIC_CR5\n lda #$01\n sta VIC_HW_COLOR_RAM,x\n"
        )
        (vic_dir / "sound.s").write_text(" lda VIC_SND_VOL\n and #$f0\n ora #$0f\n sta VIC_SND_VOL\n")
        return build_dir, crt_path, data_dir, vic_dir

    def test_rejects_prg_overflow(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            build_dir, _, _, _ = self._make_fake_fixture(Path(d))
            (build_dir / "vic.lowtramp").write_bytes(b"\x00\x0b" + b"\x00" * 0x0401)
            with self.assertRaisesRegex(ContractViolation, "exceeds \\$0F00"):
                verify_build_artifacts(build_dir)

    def test_rejects_linked_symbol_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            build_dir, _, _, _ = self._make_fake_fixture(Path(d))
            sym_txt = (build_dir / "main.sym").read_text().replace("vic_low_tramp_end=$0b10", "vic_low_tramp_end=$0b11")
            (build_dir / "main.sym").write_text(sym_txt)
            with self.assertRaisesRegex(ContractViolation, "emitted end"):
                verify_build_artifacts(build_dir)

    def test_rejects_dirty_save_sector(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            build_dir, crt_path, data_dir, _ = self._make_fake_fixture(Path(d))
            raw = bytearray((build_dir / "moria8-vic20.bin").read_bytes())
            raw[24 * BANK_SIZE + 5] = 0x00
            (build_dir / "moria8-vic20.bin").write_bytes(raw)
            crt = bytearray(crt_path.read_bytes())
            crt[CRT_HEADER_SIZE + 24 * CRT_CHIP_PACKET_SIZE + CRT_CHIP_HEADER_SIZE + 5] = 0x00
            crt_path.write_bytes(crt)
            with self.assertRaisesRegex(ContractViolation, "virgin"):
                verify_ultimem_images(build_dir, crt_path, data_dir, None)

    def test_rejects_misaligned_save_bank(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            mem_txt = (vic_dir / "memory.s").read_text().replace("= 24", "= 25")
            (vic_dir / "memory.s").write_text(mem_txt)
            with self.assertRaisesRegex(ContractViolation, "aligned"):
                verify_static_sources(vic_dir)

    def test_rejects_missing_zip_license(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            build_dir, crt_path, data_dir, _ = self._make_fake_fixture(Path(d))
            zip_path = crt_path.with_suffix(".zip")
            with zipfile.ZipFile(zip_path, "w") as zf:
                zf.write(crt_path, "moria8-vic20.crt")
                zf.write(build_dir / "moria8-vic20.bin", "moria8-vic20.bin")
                zf.write(data_dir / "SOURCE-OFFER", "SOURCE-OFFER")
                zf.writestr("README.TXT", "Moria8 VIC-20\n")
            with self.assertRaisesRegex(ContractViolation, "missing entries"):
                verify_ultimem_images(build_dir, crt_path, data_dir, zip_path)

    def test_rejects_banked_blk5_write(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            (vic_dir / "bad.s").write_text(".segment VicRuntime\n sta ULTIMEM_BLK5_BANK_LO\n")
            with self.assertRaisesRegex(ContractViolation, "banked segment"):
                verify_static_sources(vic_dir)

    def test_rejects_banked_blk3_write(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            (vic_dir / "bad_blk3.s").write_text(".segment VicBlk3Main\n sta ULTIMEM_BLK3_BANK_LO\n")
            with self.assertRaisesRegex(ContractViolation, "banked segment"):
                verify_static_sources(vic_dir)

    def test_rejects_banked_imported_blk5_write(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            (vic_dir / "imp_bad.s").write_text(" sta ULTIMEM_BLK5_BANK_LO\n")
            (vic_dir / "main.s").write_text('.segment VicBlk3Aux\n#import "imp_bad.s"\n')
            with self.assertRaisesRegex(ContractViolation, r"imp_bad\.s:1 \(VicBlk3Aux\)"):
                verify_static_sources(vic_dir)

    def test_rejects_semicolon_and_cfg1_banked_write(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            (vic_dir / "bad_semi.s").write_text(".segment VicRuntime\n lda #0 ; sta ULTIMEM_BLK5_BANK_LO\n")
            with self.assertRaisesRegex(ContractViolation, r"bad_semi\.s:2 \(VicRuntime\)"):
                verify_static_sources(vic_dir)
            (vic_dir / "bad_semi.s").write_text(".segment VicBlk3Main\n sta ULTIMEM_CFG1\n")
            with self.assertRaisesRegex(ContractViolation, r"bad_semi\.s:2 \(VicBlk3Main\)"):
                verify_static_sources(vic_dir)

    def test_ignores_segment_inside_macro_definition(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            _, _, _, vic_dir = self._make_fake_fixture(Path(d))
            (vic_dir / "main.s").write_text(
                ".segment Default\n"
                ".macro SwapToAux() { .segment VicBlk3Aux }\n"
                ".macro MultilineMacro() {\n"
                "    .segment VicBlk3Aux\n"
                "}\n"
                " sta ULTIMEM_BLK5_BANK_LO\n"
            )
            verify_static_sources(vic_dir)


def run_selftest() -> int:
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(_ContractSelfTests)
    result = unittest.TextTestRunner(verbosity=1).run(suite)
    if not result.wasSuccessful():
        return 1
    print("PASS check_memory_contract.py --selftest")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run contract self-tests")
    parser.add_argument("--build-dir", type=Path, default=BUILD_DEFAULT, help="VIC-20 build output dir")
    parser.add_argument("--crt", type=Path, default=CRT_DEFAULT, help="Path to moria8-vic20.crt")
    parser.add_argument("--zip", type=Path, default=None, help="Optional release zip path")
    parser.add_argument("--data-dir", type=Path, default=DATA_DEFAULT, help="Data dir containing LICENSE/SOURCE-OFFER")
    args = parser.parse_args()

    if args.selftest:
        return run_selftest()

    zip_path = args.zip if args.zip is not None else args.crt.with_suffix(".zip")
    return check_all(args.build_dir, args.crt, args.data_dir, zip_path)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ContractViolation as exc:
        print(f"FAIL {exc}", file=sys.stderr)
        raise SystemExit(2)
