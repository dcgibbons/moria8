#!/usr/bin/env python3
"""Shared Commodore disk-matrix scenario executor for C64, C128, and Plus/4.

Executes all disk-matrix catalog scenarios against the stock shipping disk
images (`moria8-c64.d64`, `moria8-c128.d64`, `moria8-plus4.d64`) via small
explicit platform adapters, unified VICE monitor screen/input control,
and a single `ContractRecorder` / `verify_contract` contract engine.
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from typing import Callable

THIS_DIR = Path(__file__).resolve().parent
REPO_ROOT = THIS_DIR.parents[1]
TOOLS_DIR = REPO_ROOT / "tools"
for import_dir in (THIS_DIR, TOOLS_DIR):
    if str(import_dir) not in sys.path:
        sys.path.insert(0, str(import_dir))

import check_save_schema  # noqa: E402
import disk_media_probe  # noqa: E402
from disk_test_catalog import PLATFORMS, SCENARIOS, Scenario  # noqa: E402
from item_ids import ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER  # noqa: E402
from vice_config import vice_busdevice_flag, vice_config  # noqa: E402
from vice_connector import VICEConnector, allocate_free_port  # noqa: E402

SCENARIOS_BY_ID: dict[str, Scenario] = {s.scenario_id: s for s in SCENARIOS}

_C128_PLAY_MODAL_SYMBOLS = frozenset({
    "main_loop",
    "load_resume_game",
})
_C128_PERSIST_MODAL_SYMBOLS = frozenset({
    "save_game",
    "load_game",
    "save_write_block_table",
    "save_confirm_overwrite",
    "save_print_storage_status",
    "__save_ret__",
    "__load_ret__",
})


SAVE_VERSION = 0x23
SAVE_MARKER_BYTES = b"M8SAVE"
WRONG_MARKER_BYTES = b"M8BAD!"
PL_STRUCT_SIZE = 114
TOTAL_INV_SLOTS = 34
EGO_DEFENDER = 6
SECONDARY_SEED = bytes([
    ITEM_SLOT_DAGGER,
    1,
    0,
    3,
    4,
    0,
    2,
    ITEM_PAGE_DAGGER | EGO_DEFENDER,
])
CLOAK_EMPTY = bytes([0xFF, 0, 0, 0, 0, 0, 0, 0])

DEFAULT_SCENARIO_TIMEOUT = 29.5
DEFAULT_C1541_TIMEOUT = 15.0

BREAK_CREATED_RE = re.compile(r"BREAK:\s*(\d+)\s+C:\$([0-9A-Fa-f]{4})")
STOP_EXEC_RE = re.compile(r"#(\d+)\s+\(Stop on\s+exec\s+([0-9A-Fa-f]{4})", re.IGNORECASE)
REG_LINE_RE = re.compile(
    r"^\s*\.;([0-9A-Fa-f]{4})\s+([0-9A-Fa-f]{2})\s+([0-9A-Fa-f]{2})\s+([0-9A-Fa-f]{2})\s+([0-9A-Fa-f]{2})",
    re.MULTILINE,
)
MONITOR_ERROR_RE = re.compile(
    r"(?im)^\s*(ERROR|Unknown command|Unknown bank name|Syntax error)\b"
)
COUNT_SPEC_RE = re.compile(r"^([a-z0-9_]+)=(\d+)$")


@dataclass(frozen=True)
class SaveGeometry:
    platform_id: int
    layout_id: int
    max_rooms: int
    max_monsters: int
    map_size: int
    v2_fixture_rel: str
    clear_searching_on_load: bool = False


@dataclass(frozen=True)
class CommodoreAdapter:
    name: str
    vice_default: str
    product_disk_rel: str
    vs_rel: str
    screen_base: int
    screen_cols: int
    screen_rows: int
    screen_bank: str
    drive8_type: str
    extra_vice_args: tuple[str, ...]
    key_wait_symbols: tuple[str, ...]
    save_geometry: SaveGeometry
    prg_rel: str | None = None

    def product_disk(self, repo_root: Path = REPO_ROOT) -> Path:
        return repo_root / self.product_disk_rel

    def product_prg(self, repo_root: Path = REPO_ROOT) -> Path | None:
        return repo_root / self.prg_rel if self.prg_rel else None

    def vs_path(self, repo_root: Path = REPO_ROOT) -> Path:
        return repo_root / self.vs_rel

    def v2_fixture(self, repo_root: Path = REPO_ROOT) -> Path:
        return repo_root / self.save_geometry.v2_fixture_rel

    def breakpoint_guard(
        self,
        symbol: str,
        addr: int,
        syms: dict[str, int],
        *,
        storage_overlay: bool = False,
    ) -> str:
        """Return the VICE monitor conditional clause for `addr` on this platform."""
        if self.name == "c64":
            if storage_overlay or addr >= 0xE000:
                ovl = syms["current_overlay"]
                return f" if ((@cpu:$0001 & $02) == $00) && (@cpu:${ovl:04x} == $0c)"
            if 0xA000 <= addr < 0xC000:
                return " if (@cpu:$0001 & $03) != $03"
            return ""
        if self.name == "plus4":
            if storage_overlay or (0xE000 <= addr < 0xF000):
                ovl = syms["current_overlay"]
                return f" if ((@io:$ff13 & $01) == $00) && (@cpu:${ovl:04x} == $0c)"
            if addr >= 0x8000:
                return " if (@io:$ff13 & $01) == $00"
            return ""
        if self.name == "c128":
            if storage_overlay or addr >= 0xE000:
                ovl = syms["current_overlay"]
                return f" if (@cpu:${ovl:04x} == $0c) && ((@cpu:$ff00 & $ff) == $3e)"
            modal_start = syms.get("c128_resident_play_start", 0xAF00)
            if addr < modal_start:
                return ""
            if modal_start <= addr < 0xD000:
                slot = syms["c128_modal_slot_state"]
                if symbol in _C128_PERSIST_MODAL_SYMBOLS:
                    return f" if (@cpu:${slot:04x} == $02) && ((@cpu:$ff00 & $cc) == $0c)"
                if symbol in _C128_PLAY_MODAL_SYMBOLS:
                    return f" if (@cpu:${slot:04x} == $01) && ((@cpu:$ff00 & $f0) == $30)"
                raise ValueError(f"Unclassified C128 modal-slot symbol in $AF00-$CFFF: {symbol} (${addr:04x})")
            return ""
        raise ValueError(f"Unsupported platform adapter: {self.name}")


ADAPTERS: dict[str, CommodoreAdapter] = {
    "c64": CommodoreAdapter(
        name="c64",
        vice_default="x64sc",
        product_disk_rel="build/moria8-c64.d64",
        vs_rel="build/c64/main.vs",
        screen_base=0x0400,
        screen_cols=40,
        screen_rows=25,
        screen_bank="ram",
        drive8_type="1541",
        extra_vice_args=(),
        key_wait_symbols=("hal_input_get_key", "input_get_modal_dismiss_key"),
        save_geometry=SaveGeometry(
            platform_id=1,
            layout_id=1,
            max_rooms=8,
            max_monsters=32,
            map_size=3840,
            v2_fixture_rel="tests/fixtures/save_v2/c64_v2.bin",
        ),
        prg_rel="build/c64/moria8.prg",
    ),
    "c128": CommodoreAdapter(
        name="c128",
        vice_default="x128",
        product_disk_rel="build/moria8-c128.d64",
        vs_rel="build/c128/main.vs",
        screen_base=0x0000,
        screen_cols=80,
        screen_rows=25,
        screen_bank="vdc",
        drive8_type="1541",
        extra_vice_args=("-80col", "-VDC16KB"),
        key_wait_symbols=("hal_input_get_key", "input_get_key_fast", "input_get_modal_dismiss_key"),
        save_geometry=SaveGeometry(
            platform_id=2,
            layout_id=2,
            max_rooms=21,
            max_monsters=48,
            map_size=13068,
            v2_fixture_rel="tests/fixtures/save_v2/c128_v2.bin",
            clear_searching_on_load=True,
        ),
    ),
    "plus4": CommodoreAdapter(
        name="plus4",
        vice_default="xplus4",
        product_disk_rel="build/moria8-plus4.d64",
        vs_rel="build/plus4/main.vs",
        screen_base=0x0C00,
        screen_cols=40,
        screen_rows=25,
        screen_bank="ram",
        drive8_type="1541",
        extra_vice_args=(),
        key_wait_symbols=("hal_input_get_key", "input_get_modal_dismiss_key"),
        save_geometry=SaveGeometry(
            platform_id=3,
            layout_id=1,
            max_rooms=8,
            max_monsters=32,
            map_size=3840,
            v2_fixture_rel="tests/fixtures/save_v2/plus4_v2.bin",
        ),
    ),
}


def decode_screen_bytes(raw: bytes, cols: int, rows: int) -> list[str]:
    """Decode Moria8 shared-font screen codes into trimmed rows."""
    expected_len = cols * rows
    if len(raw) != expected_len:
        raise ValueError(f"Expected {expected_len} screen bytes, got {len(raw)}")
    chars: list[str] = []
    for byte in raw:
        code = byte & 0x7F
        if 0x01 <= code <= 0x1A:
            chars.append(chr(code + 0x60))
        elif 0x20 <= code <= 0x5F:
            chars.append(chr(code))
        else:
            chars.append(" ")
    text = "".join(chars)
    return [text[r * cols : (r + 1) * cols].rstrip() for r in range(rows)]


def parse_vs_hex_map(vs_path: Path) -> dict[str, int]:
    """Parse KickAssembler `.vs` labels into `{symbol_without_dot: addr_int}`."""
    syms: dict[str, int] = {}
    for line in vs_path.read_text(encoding="utf-8").splitlines():
        match = re.search(r"^\s*al\s+C:([0-9A-Fa-f]+)\s+\.?(\S+)\s*$", line)
        if match:
            syms[match.group(2)] = int(match.group(1), 16)
    return syms


def build_v3_save_fixture(geometry: SaveGeometry) -> bytes:
    """Build a valid V3 (`0x23`) initialized save fixture matching `geometry`."""
    def block(size: int, fill: int = 0) -> bytearray:
        return bytearray([fill] * size)

    player = block(PL_STRUCT_SIZE)
    player[19] = 1   # PL_LEVEL
    player[20] = 0   # PL_DLEVEL
    player[49] = 10  # PL_MAP_X
    player[50] = 10  # PL_MAP_Y
    if geometry.clear_searching_on_load:
        player[54] = 0x10  # PL_FLAGS = PLF_SEARCHING
    player[55] = 1   # PL_LIGHT_RAD
    player[56] = 1   # PL_MAX_DLVL

    payload = bytearray(b"M8SV")
    payload.extend(
        bytes((
            geometry.platform_id,
            geometry.layout_id,
            geometry.max_monsters,
            SAVE_VERSION,
        ))
    )
    payload.extend(player)
    payload.extend(block(160))  # player_background
    payload.extend(block(32))   # zp $40-$5f
    payload.extend(block(1))    # eff_fear_timer
    payload.extend(block(4))    # rng
    payload.extend(block(TOTAL_INV_SLOTS, 0xFF))  # inv_item_id: all empty
    for _ in range(7):
        payload.extend(block(TOTAL_INV_SLOTS))
    payload.extend(block(47))         # id_known
    payload.extend(block(174))        # potion..staff shuffles
    payload.extend(block(128, 0xFF))  # si_item_id
    for _ in range(7):
        payload.extend(block(128))
    payload.extend(block(6))    # stairs
    payload.extend(block(1))    # level_entry_dir
    payload.extend(block(1))    # room_count
    payload.extend(block(geometry.max_rooms * 6))
    payload.extend(block(1 + 16 * 3))                 # trap table
    payload.extend(block(geometry.max_monsters * 12)) # monster_table
    payload.extend(block(1 + 16 * 3))                 # door-state table
    payload.extend(block(32))                         # species lo
    payload.extend(block(32, 0xFF))                   # species hi
    payload.extend(block(42, 0xFF))                   # fi_item_id
    for _ in range(10):
        payload.extend(block(42))
    payload.extend(block(1116))                       # recall data
    payload.extend(block(geometry.map_size))
    checksum = sum(payload) & 0xFFFF
    payload.extend(bytes((checksum & 0xFF, checksum >> 8)))
    return bytes(payload)


def load_save_schema() -> dict:
    return json.loads(check_save_schema.SCHEMA_PATH.read_text(encoding="utf-8"))


def validate_v3_save_blob(data: bytes, port_name: str, version: int = SAVE_VERSION) -> tuple[bool, str]:
    """Verify V3 save header, byte length, and checksum against `data/save_schema.json`."""
    schema = load_save_schema()
    port_schema = schema["ports"][port_name]
    expected_len = port_schema["stream_bytes"]
    expected_hdr = b"M8SV" + bytes((
        port_schema["platform_id"],
        port_schema["layout_id"],
        port_schema["max_monsters"],
        version,
    ))
    if len(data) != expected_len:
        return False, f"V3 length {len(data)} != {expected_len}"
    if data[:8] != expected_hdr:
        return False, f"unexpected save header {data[:8]!r}, expected {expected_hdr!r}"
    invariants = check_save_schema.extract_save_invariants(data)
    if not invariants["checksum_ok"]:
        return False, "V3 checksum mismatch"
    return True, "ok"


def check_secondary_weapon_blob(data: bytes, adapter: CommodoreAdapter, version: int = SAVE_VERSION) -> tuple[bool, str]:
    """Verify V3 header, schema, checksum, and seeded secondary Dagger (+3,+4)."""
    ok, msg = validate_v3_save_blob(data, adapter.name, version=version)
    if not ok:
        return False, msg
    inv_off = check_save_schema.INV_STREAM_OFFSET
    cloak = bytes(data[inv_off + k * TOTAL_INV_SLOTS + 32] for k in range(8))
    secondary = bytes(data[inv_off + k * TOTAL_INV_SLOTS + 33] for k in range(8))
    if cloak != CLOAK_EMPTY:
        return False, f"EQUIP_CLOAK mismatch: {list(cloak)} != {list(CLOAK_EMPTY)}"
    if secondary != SECONDARY_SEED:
        return False, f"EQUIP_SECONDARY mismatch: {list(secondary)} != {list(SECONDARY_SEED)}"
    return True, "ok"


def run_c1541(c1541_bin: str, args: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(
        [c1541_bin, *args],
        capture_output=True,
        text=True,
        timeout=DEFAULT_C1541_TIMEOUT,
    )
    if check and res.returncode != 0:
        raise RuntimeError(f"c1541 {' '.join(args)} failed: {res.stderr.strip() or res.stdout.strip()}")
    return res


def format_d64(c1541_bin: str, image_path: Path, header: str, files: list[tuple[bytes, str]] | None = None) -> None:
    image_path.unlink(missing_ok=True)
    cmd = ["-format", header, "d64", str(image_path)]
    if files:
        tmp_dir = image_path.parent
        cmd.extend(["-attach", str(image_path)])
        for idx, (blob, cbm_name) in enumerate(files):
            tmp_file = tmp_dir / f".tmp_{image_path.stem}_{idx}.bin"
            tmp_file.write_bytes(blob)
            cmd.extend(["-write", str(tmp_file), cbm_name])
    try:
        run_c1541(c1541_bin, cmd, check=True)
    finally:
        if files:
            for idx in range(len(files)):
                (image_path.parent / f".tmp_{image_path.stem}_{idx}.bin").unlink(missing_ok=True)


def list_d64(c1541_bin: str, image_path: Path) -> str:
    return run_c1541(c1541_bin, ["-attach", str(image_path), "-list"], check=True).stdout


def d64_has_file(listing: str, filename: str) -> bool:
    return re.search(rf'"{re.escape(filename)}"', listing, re.IGNORECASE) is not None


def read_d64_file(c1541_bin: str, image_path: Path, cbm_name: str, out_path: Path) -> bytes:
    out_path.unlink(missing_ok=True)
    spec = cbm_name if "," in cbm_name else f"{cbm_name},s"
    run_c1541(c1541_bin, ["-attach", str(image_path), "-read", spec, str(out_path)], check=True)
    return out_path.read_bytes()


def file_sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


SCREEN_ASSERTION_PATTERNS: dict[str, tuple[str, ...]] = {
    "c1541 directory contains probe8": ("probe8",),
    "c1541 directory contains probe9": ("probe9",),
    "c1541 directory contains probe10": ("probe10",),
    "c1541 directory contains probe11": ("probe11",),
    "program disk cannot be used as save media or wrong save disk is reported": (
        "program disk cannot hold saves",
        "wrong save disk",
        "need save disk",
    ),
    "program disk cannot be used as save media": ("program disk cannot hold saves",),
    "press any key": ("press any key",),
    "Insert program disk": ("insert program disk",),
    "title menu text": ("n)ew", "l)oad", "d)isk setup"),
    "initialize prompt": ("initialize this disk? (y/n)",),
    "Initialize this disk? (Y/N)": ("initialize this disk? (y/n)",),
    "Disk Setup or save-media recovery path": ("disk setup",),
    "Saving game": ("saving game...",),
    "Game Saved": ("game saved.",),
    "title load flow": ("n)ew  l)oad", "loading game...", "welcome back to moria8!"),
    "gameplay screen after load": ("lv:", "turn "),
    "overwrite prompt": ("overwrite? y/n",),
    "Save file corrupt": ("save file corrupt!",),
    "missing save/no device setup failure prompt": (
        "save file not found",
        "drive not found",
        "drive did not respond",
        "no save disk marker found",
    ),
    "title or Disk Setup recovery screen": ("n)ew  l)oad", "disk setup"),
    "save failure prompt": (
        "disk is write-protected",
        "disk error!",
        "disk is full",
        "drive is not ready",
        "could not save",
    ),
}


@dataclass
class ContractRecorder:
    """Chronological event and screen proof collector for one scenario."""

    events: list[str] = field(default_factory=list)
    screens: list[str] = field(default_factory=list)

    def record(self, event: str, screen_text: str | None = None) -> None:
        self.events.append(event)
        if screen_text:
            self.record_screen(screen_text)

    def record_screen(self, screen_text: str) -> None:
        normalized = screen_text.strip()
        if normalized and (not self.screens or self.screens[-1] != normalized):
            self.screens.append(normalized)

    def count(self, event: str) -> int:
        return sum(1 for item in self.events if item == event)

    def has_screen_match(self, assertion: str) -> bool:
        candidates = SCREEN_ASSERTION_PATTERNS.get(assertion, (assertion.lower(),))
        lowered_screens = [s.lower() for s in self.screens]
        for candidate in candidates:
            if any(candidate in scr for scr in lowered_screens):
                return True
        return False


def verify_contract(
    scenario: Scenario,
    recorder: ContractRecorder,
    final_checks: list[tuple[str, bool]],
) -> list[str]:
    """Verify all `ScenarioContract` invariants against `recorder` and `final_checks`."""
    errors: list[str] = []
    contract = scenario.contract

    # 1. Ordered event subsequence
    cursor = 0
    for expected_event in contract.ordered_events:
        try:
            found_at = recorder.events.index(expected_event, cursor)
        except ValueError:
            errors.append(
                f"missing ordered event '{expected_event}' after index {cursor}; events={recorder.events}"
            )
            break
        cursor = found_at + 1

    # 2. Exact event counts
    for spec in contract.event_counts:
        match = COUNT_SPEC_RE.match(spec)
        if not match:
            errors.append(f"malformed count assertion '{spec}'")
            continue
        event_name, want_str = match.group(1), match.group(2)
        want = int(want_str)
        got = recorder.count(event_name)
        if got != want:
            errors.append(f"event count mismatch for '{event_name}': got {got}, expected {want}")

    # 3. Forbidden events
    for forbidden in contract.forbidden_events:
        got = recorder.count(forbidden)
        if got > 0:
            errors.append(f"forbidden event '{forbidden}' occurred {got} time(s)")

    # 4. Screen assertions
    for screen_req in contract.screen_assertions:
        if not recorder.has_screen_match(screen_req):
            errors.append(
                f"missing screen assertion '{screen_req}'; captured={len(recorder.screens)} screen(s)"
            )

    # 5. Final proof assertions
    if len(final_checks) < len(contract.final_proof):
        errors.append(
            f"insufficient final proof checks ({len(final_checks)} < {len(contract.final_proof)})"
        )
    for label, passed in final_checks:
        if not passed:
            errors.append(f"final proof failed: {label}")

    return errors


class _FastVICEConnector(VICEConnector):
    """Low-latency VICE connector for tight interactive breakpoint loops."""

    def _drain_after_prompt(self, data: bytes, quiet_window: float = 0.002) -> bytes:
        return super()._drain_after_prompt(data, quiet_window=quiet_window)


class MonitorSession:
    """Managed VICE instance driven over remote monitor with hard deadline."""

    def __init__(
        self,
        adapter: CommodoreAdapter,
        vice_bin: str,
        boot_disk: Path,
        work_dir: Path,
        *,
        drive9_disk: Path | None = None,
        drive9_readonly: bool = False,
        drive10_disk: Path | None = None,
        fast_prg_boot: bool = False,
        timeout: float = DEFAULT_SCENARIO_TIMEOUT,
    ) -> None:
        self.adapter = adapter
        self.vice_bin = vice_bin
        self.boot_disk = boot_disk
        self.work_dir = work_dir
        self.drive9_disk = drive9_disk
        self.drive9_readonly = drive9_readonly
        self.drive10_disk = drive10_disk
        self.fast_prg_boot = fast_prg_boot and adapter.product_prg() is not None
        self.timeout = timeout
        self.syms = parse_vs_hex_map(adapter.vs_path())
        self.port = allocate_free_port()
        self.mon = _FastVICEConnector(port=self.port, timeout=0.5)
        self.deadline = time.monotonic() + timeout
        self.proc: subprocess.Popen[bytes] | None = None
        self.timer: threading.Timer | None = None
        self._bp_ids: dict[str, int] = {}
        self._bp_addrs: dict[int, str] = {}
        self._disabled_bps: set[int] = set()
        self._dump_seq = 0
        self.trace_lines: list[str] = []

    def _build_command(self) -> list[str]:
        cmd = [
            self.vice_bin,
            "-console",
            "-config",
            vice_config(self.vice_bin),
            "-default",
            "+saveres",
            "+autostart-delay-random",
            "-nativemonitor",
            "-warp",
            "+sound",
            "-sounddev",
            "dummy",
            "+confirmonexit",
            "-remotemonitor",
            "-remotemonitoraddress",
            f"ip4://127.0.0.1:{self.port}",
            "+binarymonitor",
            "-drive8truedrive",
            "-drive8type",
            self.adapter.drive8_type,
            "-attach8rw",
            "-8",
            str(self.boot_disk),
        ]
        cmd.extend(self.adapter.extra_vice_args)
        if self.drive9_disk is not None:
            cmd.extend([
                "-drive9truedrive",
                "-drive9type",
                "1541",
                "-attach9ro" if self.drive9_readonly else "-attach9rw",
                "-9",
                str(self.drive9_disk),
            ])
        else:
            cmd.extend([vice_busdevice_flag(self.vice_bin, 9), "-drive9type", "0"])
        if self.drive10_disk is not None:
            cmd.extend([
                "-drive10truedrive",
                "-drive10type",
                "1541",
                "-attach10rw",
                "-10",
                str(self.drive10_disk),
            ])
        else:
            cmd.extend([vice_busdevice_flag(self.vice_bin, 10), "-drive10type", "0"])
        if self.fast_prg_boot:
            prg = self.adapter.product_prg()
            assert prg is not None
            cmd.extend([
                "-autostartprgmode",
                "1",
                "-autostart",
                str(prg),
                "-initbreak",
                f"0x{self.syms['entry']:04x}",
            ])
        else:
            cmd.extend(["-autostart", str(self.boot_disk)])
        return cmd

    def __enter__(self) -> MonitorSession:
        self.deadline = time.monotonic() + self.timeout
        log_path = self.work_dir / f"vice_{self.adapter.name}.log"
        self._log_file = log_path.open("wb", buffering=0)
        try:
            env = dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
            self.proc = subprocess.Popen(
                self._build_command(),
                cwd=REPO_ROOT,
                stdout=self._log_file,
                stderr=subprocess.STDOUT,
                env=env,
            )
            self.timer = threading.Timer(max(0.5, self.timeout), self.proc.kill)
            self.timer.start()
            self.mon.connect(retries=80, retry_delay=0.05)
        except Exception:
            self.__exit__(None, None, None)
            raise
        return self

    def __exit__(self, *_exc: object) -> None:
        if self.timer is not None:
            self.timer.cancel()
        try:
            if self.proc is not None and self.proc.poll() is None and self.mon.sock is not None:
                try:
                    self.mon.send_command("quit", expect_prompt=False, deadline=time.monotonic() + 2.0)
                    self.proc.wait(timeout=3.0)
                except Exception:
                    pass
            self.mon.close()
        finally:
            if self.proc is not None:
                if self.proc.poll() is None:
                    self.proc.kill()
                    try:
                        self.proc.wait(timeout=3.0)
                    except subprocess.TimeoutExpired:
                        pass
            if hasattr(self, "_log_file"):
                self._log_file.close()

    def cmd(self, text: str) -> str:
        if time.monotonic() >= self.deadline:
            raise TimeoutError(f"Scenario timed out after {self.timeout:.1f}s")
        self.trace_lines.append(f"> {text}")
        resp = self.mon.send_command(text, deadline=self.deadline)
        self.trace_lines.append(resp)
        if MONITOR_ERROR_RE.search(resp):
            raise RuntimeError(f"Monitor error for `{text}`: {resp.strip()}")
        return resp

    def boot_to_title(self) -> None:
        self.cmd("del")
        if self.fast_prg_boot:
            self.cmd("> ba 08")
        addr = self.syms["title_menu_loop"]
        guard = self.adapter.breakpoint_guard("title_menu_loop", addr, self.syms)
        if guard:
            self.cmd(f"break ${addr:04x}{guard}")
            self.mon.go()
            resp = self.mon.read_until_prompt(deadline=self.deadline)
            self.trace_lines.append(resp)
            self.cmd("del")
        else:
            self.cmd(f"until ${addr:04x}")

    def set_breakpoints(
        self,
        milestones: tuple[tuple[str, bool], ...] = (),
    ) -> None:
        self.cmd("del")
        self._bp_ids.clear()
        self._bp_addrs.clear()
        self._disabled_bps.clear()
        specs: list[tuple[str, bool]] = [(sym, False) for sym in self.adapter.key_wait_symbols]
        specs.extend(milestones)
        for sym, is_storage in specs:
            if sym not in self.syms:
                continue
            addr = self.syms[sym]
            guard = self.adapter.breakpoint_guard(sym, addr, self.syms, storage_overlay=is_storage)
            resp = self.cmd(f"break ${addr:04x}{guard}")
            match = BREAK_CREATED_RE.search(resp)
            if match:
                bp_id = int(match.group(1))
                self._bp_ids[sym] = bp_id
                self._bp_addrs[bp_id] = sym

    def _read_stack_return(self, sp: int) -> int:
        if sp < 0xFE:
            lo_addr = 0x0100 + sp + 1
            hi_addr = lo_addr + 1
            dump = self.cmd(f"m ${lo_addr:04x} ${hi_addr:04x}")
            match = re.search(rf"{lo_addr:04x}\s+([0-9A-Fa-f]{{2}})\s+([0-9A-Fa-f]{{2}})", dump, re.I)
            if match:
                lo, hi = int(match.group(1), 16), int(match.group(2), 16)
                return ((lo | (hi << 8)) + 1) & 0xFFFF
        stack = self.read_memory(0x0100, 256, bank="ram")
        lo = stack[(sp + 1) & 0xFF]
        hi = stack[(sp + 2) & 0xFF]
        return ((lo | (hi << 8)) + 1) & 0xFFFF

    def arm_return_breakpoint(self, name: str) -> None:
        self.remove_breakpoint(name)
        _pc, _a, _x, _y, sp = self.read_registers()
        ret = self._read_stack_return(sp)
        guard = self.adapter.breakpoint_guard(name, ret, self.syms)
        resp = self.cmd(f"break ${ret:04x}{guard}")
        match = BREAK_CREATED_RE.search(resp)
        if match:
            bp_id = int(match.group(1))
            self._bp_ids[name] = bp_id
            self._bp_addrs[bp_id] = name

    def remove_breakpoint(self, name: str) -> None:
        bp_id = self._bp_ids.pop(name, None)
        if bp_id is not None:
            self._bp_addrs.pop(bp_id, None)
            self._disabled_bps.discard(bp_id)
            self.cmd(f"del {bp_id}")

    def _parse_m_dump(self, dump: str, count: int) -> bytes | None:
        out = bytearray()
        for line in dump.splitlines():
            match = re.match(r"^>[A-Z]?:([0-9A-Fa-f]{4,5})\s+(.*)$", line)
            if not match:
                continue
            hex_region = re.split(r"\s{3,}", match.group(2), maxsplit=1)[0]
            remaining = count - len(out)
            for tok in hex_region.split()[: min(16, remaining)]:
                if not re.fullmatch(r"[0-9A-Fa-f]{2}", tok):
                    return None
                out.append(int(tok, 16))
            if len(out) >= count:
                return bytes(out[:count])
        return bytes(out) if len(out) == count else None

    def read_memory(self, addr: int, count: int, bank: str = "ram") -> bytes:
        need_bank = bank != "cpu" and not (
            bank == "ram" and self.adapter.name in ("c64", "plus4") and 0x0200 <= addr and addr + count <= 0xA000
        )
        if need_bank:
            self.cmd(f"bank {bank}")
        try:
            if count <= 2048:
                dump = self.cmd(f"m ${addr:04x} ${addr + count - 1:04x}")
                parsed = self._parse_m_dump(dump, count)
                if parsed is not None:
                    return parsed
            self._dump_seq += 1
            dump_path = self.work_dir / f"mem_{self._dump_seq}.bin"
            dump_path.unlink(missing_ok=True)
            self.cmd(f'bsave "{dump_path}" 0 ${addr:04x} ${addr + count - 1:04x}')
            data = dump_path.read_bytes()
            dump_path.unlink(missing_ok=True)
            if len(data) != count:
                raise RuntimeError(f"Expected {count} bytes from ${addr:04x} ({bank}), got {len(data)}")
            return data
        finally:
            if need_bank:
                self.cmd("bank cpu")

    def write_memory(self, addr: int, data: bytes) -> None:
        for offset in range(0, len(data), 32):
            chunk = data[offset : offset + 32]
            self.cmd(f"> {addr + offset:04x} " + chunk.hex(" "))

    def read_screen_lines(self) -> list[str]:
        count = self.adapter.screen_cols * self.adapter.screen_rows
        raw = self.read_memory(self.adapter.screen_base, count, bank=self.adapter.screen_bank)
        return decode_screen_bytes(raw, self.adapter.screen_cols, self.adapter.screen_rows)

    def read_screen_text(self) -> str:
        return "\n".join(line for line in self.read_screen_lines() if line)

    def read_registers(self) -> tuple[int, int, int, int, int]:
        resp = self.cmd("r")
        match = REG_LINE_RE.search(resp)
        if not match:
            raise RuntimeError(f"Could not parse VICE registers: {resp!r}")
        return tuple(int(g, 16) for g in match.groups())  # pc, a, x, y, sp

    def inject_key(self, ch: str) -> None:
        pc, _a, _x, _y, sp = self.read_registers()
        key_addrs = {self.syms[s] for s in self.adapter.key_wait_symbols if s in self.syms}
        if pc not in key_addrs:
            raise RuntimeError(f"inject_key called at PC=${pc:04x}, expected key-wait entry")
        ret = self._read_stack_return(sp)
        self.cmd(f"r a={ord(ch):02x}")
        self.cmd(f"r sp={(sp + 2) & 0xFF:02x}")
        self.cmd(f"r pc={ret:04x}")

    def attach_drive(self, unit: int, disk_path: Path, readonly: bool = False) -> None:
        self.cmd(f"detach {unit}")
        ro_val = "1" if readonly else "0"
        self.cmd(f'resourceset "AttachDevice{unit}d0Readonly" "{ro_val}"')
        self.cmd(f'attach "{disk_path.resolve()}" {unit}')

    def detach_drive(self, unit: int) -> None:
        self.cmd(f"detach {unit}")

    def _reenable_milestones(self) -> None:
        for bp_id in sorted(self._disabled_bps):
            self.cmd(f"en {bp_id}")
        self._disabled_bps.clear()

    def continue_until_stop(self) -> tuple[str, int]:
        """Resume execution and return `(symbol_name, pc)` when a breakpoint hits."""
        self.mon.go()
        resp = self.mon.read_until_prompt(deadline=self.deadline)
        self.trace_lines.append(resp)
        upper = resp.upper()
        if "JAM" in upper or "INVALID OPCODE" in upper:
            raise RuntimeError(f"CPU JAM while running scenario:\n{resp}")
        match = STOP_EXEC_RE.search(resp)
        if not match:
            pc, *_ = self.read_registers()
            for sym_name, bp_id in self._bp_ids.items():
                if self.syms.get(sym_name) == pc:
                    if sym_name not in self.adapter.key_wait_symbols:
                        self.cmd(f"dis {bp_id}")
                        self._disabled_bps.add(bp_id)
                    else:
                        self._reenable_milestones()
                    return sym_name, pc
            raise RuntimeError(f"Unexpected monitor stop:\n{resp}")
        bp_id = int(match.group(1))
        pc = int(match.group(2), 16)
        sym_name = self._bp_addrs.get(bp_id, f"${pc:04x}")
        if sym_name in self.adapter.key_wait_symbols:
            self._reenable_milestones()
        else:
            self.cmd(f"dis {bp_id}")
            self._disabled_bps.add(bp_id)
        return sym_name, pc

    def step_loop(
        self,
        handler: Callable[[MonitorSession, str, int, str], str | None],
        *,
        max_steps: int = 120,
    ) -> None:
        """Drive interactive prompts and milestones until `handler` raises StopIteration."""
        for _ in range(max_steps):
            sym_name, pc = self.continue_until_stop()
            screen_text = self.read_screen_text() if sym_name in self.adapter.key_wait_symbols else ""
            try:
                key = handler(self, sym_name, pc, screen_text)
            except StopIteration:
                return
            if key is not None:
                self.inject_key(key)
        raise RuntimeError(f"Exceeded max_steps={max_steps} driving scenario")


def _seed_secondary_dagger(session: MonitorSession) -> None:
    """Poke Dagger (+3,+4) (Defender) into inventory slot 33 at gameplay."""
    syms = session.syms
    session.write_memory(syms["inv_item_id"] + 32, CLOAK_EMPTY[:1])
    for idx, sym_name in enumerate(
        ("inv_item_id", "inv_qty", "inv_p1", "inv_to_hit", "inv_to_dam", "inv_to_ac", "inv_flags", "inv_ego")
    ):
        session.write_memory(syms[sym_name] + 33, SECONDARY_SEED[idx : idx + 1])


def _handle_save_milestone(
    s: MonitorSession,
    sym: str,
    recorder: ContractRecorder | None,
    state: dict,
    *,
    save_flag_key: str = "saved",
) -> bool:
    """Capture Saving/Saved screens and record save completion across all platforms."""
    if sym == "save_write_block_table":
        scr = s.read_screen_text()
        if recorder is not None:
            recorder.record_screen(scr)
        return True
    if sym == "save_game":
        s.arm_return_breakpoint("__save_ret__")
        return True
    if sym == "__save_ret__":
        s.remove_breakpoint("__save_ret__")
        scr = s.read_screen_text()
        if recorder is not None:
            recorder.record_screen(scr)
        if s.read_memory(s.syms["save_io_error"], 1)[0] == 0:
            state[save_flag_key] = True
            if recorder is not None:
                recorder.record("save_success", scr)
        return True
    return False


def _is_slot_prompt(screen_low: str) -> bool:
    return "save slots:" in screen_low or "select slot 1-4" in screen_low


def _is_town_screen(screen_low: str) -> bool:
    return ("lv:" in screen_low and "dl:" in screen_low and "hp:" in screen_low) or (
        "turn " in screen_low and ("gold" in screen_low or "town" in screen_low or "hp" in screen_low)
    )


def _handle_chargen_or_town_key(
    screen_low: str,
    want_town_cmd: str = "\xd3",
    state: dict | None = None,
) -> str | None:
    """Return keypress advancing new-game creation or sending `want_town_cmd` in town."""
    if any(tok in screen_low for tok in ("choose your race", "choose a race", "choose your class", "choose a class", "choose sex", "choose gender", "male", "female")):
        return "A"
    if any(tok in screen_low for tok in ("reroll", "keep", "accept")) or ("str:" in screen_low and "enter your" not in screen_low and "lv:" not in screen_low):
        return "\r"
    if "enter your" in screen_low and "name" in screen_low:
        if state is not None and state.get("name_sent"):
            return "\r"
        if state is not None:
            state["name_sent"] = True
        return "V"
    if "press any key" in screen_low and any(tok in screen_low for tok in ("welcome", "moria", "character", "town", "quest")):
        return " "
    if _is_town_screen(screen_low):
        return want_town_cmd
    return None


def _run_media_probe_scenario(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    c1541_bin: str,
    work_dir: Path,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    checks: list[tuple[str, bool]] = []
    probe_dir = work_dir / "media_probe"
    probe_dir.mkdir(parents=True, exist_ok=True)
    probe_args = argparse.Namespace(
        c1541=c1541_bin,
        platform=adapter.name,
        scenario=scenario.scenario_id,
    )
    def _record_probe(device: int) -> bool:
        ok = disk_media_probe.probe_device(probe_args, probe_dir, device) == 0
        if not ok:
            return False
        recorder.record(f"format_drive{device}_image")
        if device in (8, 9):
            recorder.record(f"attach_drive{device}_image")
        recorder.record(f"write_drive{device}_marker")
        disk_path = probe_dir / f"{adapter.name}-{scenario.scenario_id}-drive{device}.d64"
        listed = subprocess.run(
            [c1541_bin, "-attach", str(disk_path), "-list"],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=10.0,
            check=False,
        )
        list_out = listed.stdout if listed.returncode == 0 else ""
        recorder.record(f"read_drive{device}_marker", list_out)
        return True

    if scenario.scenario_id == "media_drive8_attach_read_write":
        ok = _record_probe(8)
        checks.append(("drive8 marker roundtrip", ok))
    elif scenario.scenario_id == "media_drive9_attach_read_write":
        ok = _record_probe(9)
        checks.append(("drive9 marker roundtrip", ok))
    else:
        ok10 = _record_probe(10)
        ok11 = _record_probe(11)
        checks.append(("drive10/11 distinct marker roundtrip", ok10 and ok11))
    return recorder, checks


def _run_wrong_media_selected_devices(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    prog9_copy = work_dir / f"prog9_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), prog9_copy)

    state = {"device_picked": False, "wrong_seen": False, "recovered": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, drive9_disk=prog9_copy, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("load_resume_game", False), ("save_game", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "load_resume_game":
                recorder.record("load_success_from_wrong_media")
                raise StopIteration
            if sym == "save_game":
                recorder.record("save_success_to_wrong_media")
                raise StopIteration

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["wrong_seen"]:
                    state["recovered"] = True
                    raise StopIteration
                return "L"
            if "disk setup" in low and "1) same as program" in low:
                if state["wrong_seen"]:
                    state["recovered"] = True
                    raise StopIteration
                if not state["device_picked"]:
                    state["device_picked"] = True
                    recorder.record("save_device_selected", screen)
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "insert a save disk in" in low or "insert a separate save disk" in low:
                if state["wrong_seen"]:
                    state["recovered"] = True
                    raise StopIteration
                return " "
            if "program disk cannot hold saves" in low or "wrong save disk" in low or "need save disk" in low:
                state["wrong_seen"] = True
                recorder.record("wrong_media_detected", screen)
                if "press any key" in low:
                    recorder.record("safe_recovery_prompt", screen)
                return " "
            if "press any key" in low:
                if state["wrong_seen"]:
                    recorder.record("safe_recovery_prompt", screen)
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    return recorder, [("wrong media on drive 9 rejected without load/save", state["wrong_seen"] and state["recovered"])]


def _run_single_drive_program_rejected(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
    *,
    via_save: bool,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    prog_sha_before = file_sha256(boot_copy)
    state = {"entered_town": False, "rejected": 0, "returned_prompt": False, "name_sent": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("main_loop", False), ("load_game", False), ("save_game", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "main_loop":
                state["entered_town"] = True
                return None
            if sym == "load_game":
                recorder.record("load_success")
                return None
            if sym == "save_game":
                recorder.record("save_success")
                return None
            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                return "N" if via_save else "L"
            if not via_save or state["entered_town"]:
                if "disk setup" in low and "1) same as program" in low:
                    return "1"
                if "insert a separate save disk" in low or "insert save disk" in low:
                    recorder.record("save_disk_prompt", screen)
                    if state["rejected"] >= 1:
                        state["returned_prompt"] = True
                        raise StopIteration
                    return " "
                if "program disk cannot hold saves" in low:
                    state["rejected"] += 1
                    recorder.record("program_disk_rejected_for_save", screen)
                    return " "
                if "wrong save disk" in low:
                    recorder.record("wrong_save_disk", screen)
                    return " "
            if via_save:
                cg = _handle_chargen_or_town_key(low, "\xd3", state=state)
                if cg is not None:
                    return cg
            if "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    listing = list_d64(c1541_bin, boot_copy)
    no_save_written = (not d64_has_file(listing, "THE.GAME")) and (file_sha256(boot_copy) == prog_sha_before)
    checks = [("returned to save-disk prompt without modifying program disk", state["returned_prompt"] and no_save_written)]
    return recorder, checks


def _run_title_disk_setup_single_drive_return(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    save_d64 = work_dir / "save8.d64"
    format_d64(c1541_bin, save_d64, "moria8 save,s8", [(SAVE_MARKER_BYTES, "moria8.id,s")])
    state = {"setup_valid": False, "program_prompt_seen": False, "title_returned": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("disk_setup_commit_ready", adapter.name == "c64"),))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "disk_setup_commit_ready":
                state["setup_valid"] = True
                recorder.record("disk_setup_save_media_valid", screen)
                return None
            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["program_prompt_seen"]:
                    state["title_returned"] = True
                    recorder.record("title_menu_ready", screen)
                    raise StopIteration
                if state["setup_valid"]:
                    recorder.record("garbled_title_return", screen)
                    raise StopIteration
                return "D"
            if "disk setup" in low and "1) same as program" in low:
                return "3" if state["setup_valid"] else "1"
            if "insert a separate save disk" in low:
                s.attach_drive(8, save_d64)
                return " "
            if "insert program disk" in low:
                state["program_prompt_seen"] = True
                recorder.record("program_disk_prompt", screen)
                s.attach_drive(8, boot_copy)
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    return recorder, [("title returned cleanly after verified program disk", state["title_returned"])]


def _run_new_save_empty_disk(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
    *,
    decline_init: bool,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    empty_save = work_dir / "empty_save8.d64"
    format_d64(c1541_bin, empty_save, "empty disk,e8")
    state = {
        "name_sent": False,
        "declined": False,
        "saved": False,
        "returned_after": False,
        "setup_returned": False,
    }

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("main_loop", False),
            ("title_menu_loop", False),
            ("save_game", False),
            ("save_write_block_table", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if _handle_save_milestone(s, sym, recorder, state):
                return None
            if sym == "title_menu_loop":
                if state["saved"] and state["returned_after"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None
            if sym == "main_loop":
                if state["saved"] and state["returned_after"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["saved"] and state["returned_after"]:
                    recorder.record("gameplay_resume_after_save", screen)
                    raise StopIteration
                if state["declined"]:
                    recorder.record("garbled_title_return", screen)
                    raise StopIteration
                return "N"
            if "disk setup" in low and "1) same as program" in low:
                if state["declined"]:
                    state["setup_returned"] = True
                    recorder.record("disk_setup_return", screen)
                    recorder.record("safe_recovery_prompt", screen)
                    raise StopIteration
                return "1"
            if "insert a separate save disk" in low or "insert save disk" in low:
                recorder.record("save_disk_prompt", screen)
                s.attach_drive(8, empty_save)
                return " "
            if "initialize this disk? (y/n)" in low:
                recorder.record("initialize_prompt", screen)
                if decline_init:
                    state["declined"] = True
                    recorder.record("initialize_declined", screen)
                    recorder.record("cancel_input", screen)
                    return "N"
                return "Y"
            if "overwrite? y/n" in low:
                recorder.record("overwrite_prompt", screen)
                return "Y"
            if "program disk cannot hold saves" in low:
                recorder.record("program_disk_rejected_for_save", screen)
                return " "
            if "insert program disk" in low:
                if state["declined"]:
                    recorder.record("program_disk_prompt_after_decline", screen)
                else:
                    recorder.record("program_disk_prompt", screen)
                s.attach_drive(8, boot_copy)
                state["returned_after"] = True
                return " "
            cg = _handle_chargen_or_town_key(low, "\xd3", state=state)
            if cg is not None:
                return cg
            if "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    listing = list_d64(c1541_bin, empty_save)
    has_marker = d64_has_file(listing, "MORIA8.ID")
    has_save = d64_has_file(listing, "THE.GAME")
    if decline_init:
        checks = [
            ("save disk has no THE.GAME after declining", state["setup_returned"] and not has_save),
        ]
    else:
        save_bytes = read_d64_file(c1541_bin, empty_save, "the.game", work_dir / "saved.bin")
        schema_ok, schema_msg = validate_v3_save_blob(save_bytes, adapter.name)
        schema_label = "empty disk initialized with MORIA8.ID and THE.GAME"
        if not schema_ok:
            schema_label = f"{schema_label} ({schema_msg})"
        checks = [
            (schema_label, has_marker and has_save and schema_ok),
            ("gameplay/title resumed cleanly after save", state["returned_after"]),
        ]
    return recorder, checks


def _run_dual_drive_load_and_optional_save(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
    *,
    do_save_overwrite: bool,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    save_d64 = work_dir / "save9.d64"
    v3_blob = build_v3_save_fixture(adapter.save_geometry)
    format_d64(c1541_bin, save_d64, "moria8 save,s9", [(SAVE_MARKER_BYTES, "moria8.id,s"), (v3_blob, "the.game,s")])

    state = {"setup_done": False, "loaded": False, "seeded": False, "saved": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, drive9_disk=save_d64, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("disk_setup_commit_ready", adapter.name == "c64"),
            ("load_resume_game", False),
            ("main_loop", False),
            ("title_menu_loop", False),
            ("save_game", False),
            ("save_write_block_table", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if _handle_save_milestone(s, sym, recorder, state):
                return None
            if sym == "disk_setup_commit_ready":
                state["setup_done"] = True
                return None
            if sym == "load_resume_game":
                if adapter.save_geometry.clear_searching_on_load:
                    pl_flags = s.read_memory(s.syms["player_data"] + 54, 1)[0]
                    if pl_flags & 0x10:
                        raise AssertionError(
                            f"{adapter.name}: PLF_SEARCHING ($10) remained set after load_resume_reset (PL_FLAGS=${pl_flags:02x})"
                        )
                state["loaded"] = True
                recorder.record("load_success")
                return None
            if sym == "title_menu_loop":
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None
            if sym == "main_loop":
                if not do_save_overwrite:
                    recorder.record("gameplay_resume_after_load", s.read_screen_text())
                    raise StopIteration
                if not state["seeded"]:
                    _seed_secondary_dagger(s)
                    state["seeded"] = True
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", screen)
                    raise StopIteration
                return "L" if state["setup_done"] else "D"
            if "disk setup" in low and "1) same as program" in low:
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "save drive (8-11)" in low:
                return "9" if "9" not in low.split("save drive (8-11)")[-1] else "\r"
            if "insert a save disk" in low or "insert a separate save disk" in low or "insert save disk" in low:
                if state["setup_done"]:
                    recorder.record("save_disk_prompt", screen)
                return " "
            if "insert program disk" in low:
                if state["saved"]:
                    recorder.record("program_disk_prompt_after_save", screen)
                elif state["loaded"]:
                    recorder.record("program_disk_prompt_after_load", screen)
                return " "
            if "wrong save disk" in low:
                recorder.record("wrong_save_disk", screen)
                return " "
            if "save file corrupt" in low:
                recorder.record("corrupt_save_error", screen)
                return " "
            if "initialize this disk?" in low:
                recorder.record("initialize_prompt", screen)
                return "N"
            if "overwrite? y/n" in low:
                recorder.record("overwrite_prompt", screen)
                return "Y"
            if state["loaded"] and _is_town_screen(low):
                if not do_save_overwrite:
                    recorder.record("gameplay_resume_after_load", screen)
                    raise StopIteration
                return "\xd3"
            if "welcome back to moria8" in low or "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    if not do_save_overwrite:
        return recorder, [("load reached main_loop cleanly", state["loaded"])]

    listing = list_d64(c1541_bin, save_d64)
    has_marker = d64_has_file(listing, "MORIA8.ID")
    has_save = d64_has_file(listing, "THE.GAME")
    written_blob = read_d64_file(c1541_bin, save_d64, "the.game", work_dir / "written.bin")
    sec_ok, sec_msg = check_secondary_weapon_blob(written_blob, adapter)
    sec_label = "save disk contains MORIA8.ID and valid overwritten THE.GAME"
    if not sec_ok:
        sec_label = f"{sec_label} ({sec_msg})"
    checks: list[tuple[str, bool]] = [
        (sec_label, has_marker and has_save and sec_ok),
    ]
    if scenario.scenario_id == "save_existing_overwrite":
        reload_ok = _verify_reload_secondary(adapter, vice_bin, save_d64, work_dir, timeout)
        v2_ok = _verify_v2_upgrade(adapter, vice_bin, c1541_bin, work_dir, timeout)
        checks.append(("reloaded written save preserves secondary weapon", reload_ok))
        checks.append(("V2 fixture upgrades cleanly to V3", v2_ok))
    return recorder, checks


def _verify_reload_secondary(
    adapter: CommodoreAdapter,
    vice_bin: str,
    save_d64: Path,
    work_dir: Path,
    timeout: float,
) -> bool:
    sub_dir = work_dir / "reload_check"
    sub_dir.mkdir(parents=True, exist_ok=True)
    boot_copy = sub_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    loaded_match = False
    setup_done = False

    with MonitorSession(adapter, vice_bin, boot_copy, sub_dir, drive9_disk=save_d64, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("disk_setup_commit_ready", adapter.name == "c64"), ("main_loop", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            nonlocal loaded_match, setup_done
            if sym == "disk_setup_commit_ready":
                setup_done = True
                return None
            if sym == "main_loop":
                syms = s.syms
                cloak_id = s.read_memory(syms["inv_item_id"] + 32, 1)[0]
                sec_bytes = bytes(
                    s.read_memory(syms[k] + 33, 1)[0]
                    for k in ("inv_item_id", "inv_qty", "inv_p1", "inv_to_hit", "inv_to_dam", "inv_to_ac", "inv_flags", "inv_ego")
                )
                loaded_match = (cloak_id == 0xFF and sec_bytes == SECONDARY_SEED)
                raise StopIteration
            low = screen.lower()
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                return "L" if setup_done else "D"
            if "disk setup" in low and "1) same as program" in low:
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "save drive (8-11)" in low:
                return "9" if "9" not in low.split("save drive (8-11)")[-1] else "\r"
            return " "

        sess.step_loop(handler)
    return loaded_match


def _verify_v2_upgrade(
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> bool:
    v2_path = adapter.v2_fixture()
    if not v2_path.is_file():
        return False
    sub_dir = work_dir / "v2_upgrade"
    sub_dir.mkdir(parents=True, exist_ok=True)
    boot_copy = sub_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    v2_save_d64 = sub_dir / "v2_save9.d64"
    format_d64(
        c1541_bin,
        v2_save_d64,
        "moria8 v2,s9",
        [(SAVE_MARKER_BYTES, "moria8.id,s"), (v2_path.read_bytes(), "the.game,s")],
    )
    setup_done = False
    v2_state = {"upgraded": False}

    with MonitorSession(adapter, vice_bin, boot_copy, sub_dir, drive9_disk=v2_save_d64, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("disk_setup_commit_ready", adapter.name == "c64"),
            ("main_loop", False),
            ("title_menu_loop", False),
            ("save_game", False),
            ("save_write_block_table", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            nonlocal setup_done
            if _handle_save_milestone(s, sym, None, v2_state, save_flag_key="upgraded"):
                return None
            if sym == "disk_setup_commit_ready":
                setup_done = True
                return None
            if sym == "title_menu_loop":
                if v2_state["upgraded"]:
                    raise StopIteration
                return None
            if sym == "main_loop":
                return None
            low = screen.lower()
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if v2_state["upgraded"]:
                    raise StopIteration
                return "L" if setup_done else "D"
            if "disk setup" in low and "1) same as program" in low:
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "save drive (8-11)" in low:
                return "9" if "9" not in low.split("save drive (8-11)")[-1] else "\r"
            if "overwrite? y/n" in low:
                return "Y"
            if _is_town_screen(low):
                return "\xd3"
            return " "

        sess.step_loop(handler)

    if not v2_state["upgraded"]:
        return False
    upgraded_path = sub_dir / "upgraded_v3.bin"
    read_d64_file(c1541_bin, v2_save_d64, "the.game", upgraded_path)
    errs = check_save_schema.verify_upgraded_v3_save(adapter.name, upgraded_path, load_save_schema(), REPO_ROOT)
    return not errs


def _run_prompt_sequence_no_repeat(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    save_d64 = work_dir / "save8.d64"
    v3_blob = build_v3_save_fixture(adapter.save_geometry)
    format_d64(c1541_bin, save_d64, "moria8 save,s8", [(SAVE_MARKER_BYTES, "moria8.id,s"), (v3_blob, "the.game,s")])
    state = {"loaded": False, "prog_prompt": False, "resumed": False, "save_prompts": 0}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("load_game", False), ("load_resume_game", False), ("main_loop", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "load_game":
                s.arm_return_breakpoint("__load_ret__")
                return None
            if sym == "__load_ret__":
                s.remove_breakpoint("__load_ret__")
                state["loaded"] = True
                if not recorder.count("load_success"):
                    recorder.record("load_success")
                return None
            if sym == "load_resume_game":
                state["loaded"] = True
                if not recorder.count("load_success"):
                    recorder.record("load_success")
                return None
            if sym == "main_loop":
                state["resumed"] = True
                raise StopIteration

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                return "L"
            if "disk setup" in low and "1) same as program" in low:
                return "1"
            if "insert a separate save disk" in low or "insert save disk" in low:
                state["save_prompts"] += 1
                if state["save_prompts"] > 1:
                    recorder.record("duplicate_save_disk_prompt", screen)
                else:
                    recorder.record("save_disk_prompt", screen)
                s.attach_drive(8, save_d64)
                return " "
            if "insert program disk" in low:
                if state["prog_prompt"]:
                    recorder.record("duplicate_program_disk_prompt", screen)
                else:
                    state["prog_prompt"] = True
                    recorder.record("program_disk_prompt", screen)
                s.attach_drive(8, boot_copy)
                return " "
            if "press any key" in low:
                return " "
            if _is_town_screen(low):
                state["resumed"] = True
                raise StopIteration
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    return recorder, [("resumed gameplay cleanly after single program prompt", state["loaded"] and state["resumed"])]


def _run_load_then_save_new_empty_disk(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    load_d64 = work_dir / "load_save8.d64"
    new_empty_d64 = work_dir / "new_empty8.d64"
    v3_blob = build_v3_save_fixture(adapter.save_geometry)
    format_d64(c1541_bin, load_d64, "moria8 load,s8", [(SAVE_MARKER_BYTES, "moria8.id,s"), (v3_blob, "the.game,s")])
    format_d64(c1541_bin, new_empty_d64, "moria8 new,s8")
    load_sha_before = file_sha256(load_d64)
    state = {"loaded": False, "in_town": False, "prog_resume": 0, "saved": False, "prog_after_save": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("load_resume_game", False),
            ("main_loop", False),
            ("title_menu_loop", False),
            ("save_game", False),
            ("save_write_block_table", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if _handle_save_milestone(s, sym, recorder, state):
                return None
            if sym == "load_resume_game":
                if adapter.save_geometry.clear_searching_on_load:
                    pl_flags = s.read_memory(s.syms["player_data"] + 54, 1)[0]
                    if pl_flags & 0x10:
                        raise AssertionError(
                            f"{adapter.name}: PLF_SEARCHING ($10) remained set after load_resume_reset (PL_FLAGS=${pl_flags:02x})"
                        )
                state["loaded"] = True
                recorder.record("load_success")
                return None
            if sym == "title_menu_loop":
                if state["saved"] and state["prog_after_save"]:
                    raise StopIteration
                return None
            if sym == "main_loop":
                state["in_town"] = True
                if state["saved"] and state["prog_after_save"]:
                    raise StopIteration
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["saved"] and state["prog_after_save"]:
                    raise StopIteration
                if state["loaded"]:
                    recorder.record("garbled_title_return", screen)
                    raise StopIteration
                return "L"
            if "disk setup" in low and "1) same as program" in low:
                return "1"
            if "insert a separate save disk" in low or "insert save disk" in low:
                if not state["loaded"]:
                    recorder.record("save_disk_prompt_for_load", screen)
                    s.attach_drive(8, load_d64)
                else:
                    recorder.record("save_disk_prompt_for_save", screen)
                    s.attach_drive(8, new_empty_d64)
                return " "
            if "insert program disk" in low:
                if state["saved"]:
                    state["prog_after_save"] = True
                    recorder.record("program_disk_prompt", screen)
                else:
                    state["prog_resume"] += 1
                    if state["prog_resume"] > 1:
                        recorder.record("extra_program_disk_prompt_between_load_and_save", screen)
                    else:
                        recorder.record("program_disk_prompt_for_resume", screen)
                s.attach_drive(8, boot_copy)
                return " "
            if "initialize this disk? (y/n)" in low:
                recorder.record("initialize_prompt", screen)
                return "Y"
            if "overwrite? y/n" in low:
                recorder.record("overwrite_prompt", screen)
                return "Y"
            if "press any key" in low:
                return " "
            if state["in_town"] and _is_town_screen(low):
                return "\xd3"
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    new_list = list_d64(c1541_bin, new_empty_d64)
    has_new = d64_has_file(new_list, "MORIA8.ID") and d64_has_file(new_list, "THE.GAME")
    load_untouched = file_sha256(load_d64) == load_sha_before
    checks = [
        ("new empty save disk contains MORIA8.ID and THE.GAME", has_new),
        ("original load disk remained untouched", load_untouched),
    ]
    return recorder, checks


def _run_change_save_drive_flow(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    save9_d64 = work_dir / "save9.d64"
    save10_d64 = work_dir / "save10.d64"
    format_d64(c1541_bin, save9_d64, "moria8 d9,s9", [(SAVE_MARKER_BYTES, "moria8.id,s")])
    format_d64(c1541_bin, save10_d64, "moria8 d10,s0", [(SAVE_MARKER_BYTES, "moria8.id,s")])
    save9_sha_before = file_sha256(save9_d64)
    state = {"step": "select_9", "name_sent": False, "saved": False, "digits_sent": 0}

    with MonitorSession(
        adapter,
        vice_bin,
        boot_copy,
        work_dir,
        drive9_disk=save9_d64,
        drive10_disk=save10_d64,
        fast_prg_boot=(adapter.name == "c64"),
        timeout=timeout,
    ) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("disk_setup_commit_ready", adapter.name == "c64"),
            ("main_loop", False),
            ("title_menu_loop", False),
            ("save_game", False),
            ("save_write_block_table", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if _handle_save_milestone(s, sym, recorder, state):
                return None
            if sym == "disk_setup_commit_ready":
                dev = s.read_memory(s.syms["save_device"], 1)[0]
                if dev == 10 and state["step"] == "select_10":
                    recorder.record("save_device_changed_to_10")
                    recorder.record("alternate_save_device_10_selected")
                    state["step"] = "ready_play"
                return None
            if sym == "title_menu_loop":
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None
            if sym == "main_loop":
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", s.read_screen_text())
                    raise StopIteration
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["saved"]:
                    recorder.record("gameplay_resume_after_save", screen)
                    raise StopIteration
                if state["step"] in ("select_9", "select_10"):
                    return "D"
                return "N"
            if "disk setup" in low and "1) same as program" in low:
                if state["step"] == "select_9":
                    dev = s.read_memory(s.syms["save_device"], 1)[0]
                    if dev == 9:
                        recorder.record("initial_save_device_9")
                    s.detach_drive(9)
                    state["step"] = "select_10"
                    return "2"
                if state["step"] == "select_10":
                    return "3" if state["digits_sent"] >= 3 else "2"
                return "3"
            if "use drive 9?" in low:
                return "N"
            if "save drive (8-11)" in low:
                seq = ("1", "0", "\r")
                ch = seq[min(state["digits_sent"], len(seq) - 1)]
                state["digits_sent"] += 1
                return ch
            if "insert a save disk" in low:
                return " "
            if "insert program disk" in low:
                recorder.record("program_disk_prompt_after_save", screen)
                return " "
            cg = _handle_chargen_or_town_key(low, "\xd3", state=state)
            if cg is not None:
                return cg
            if "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    list10 = list_d64(c1541_bin, save10_d64)
    has_save10 = d64_has_file(list10, "THE.GAME")
    old_untouched = file_sha256(save9_d64) == save9_sha_before
    checks = [("drive 10 contains THE.GAME while drive 9 stayed untouched/detached", has_save10 and old_untouched)]
    return recorder, checks


def _run_missing_device_or_save(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    marker_only_save = work_dir / "marker_only9.d64"
    format_d64(c1541_bin, marker_only_save, "moria8 save,s9", [(SAVE_MARKER_BYTES, "moria8.id,s")])
    state = {"missing_seen": False, "recovered": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, drive9_disk=marker_only_save, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("disk_setup_commit_ready", adapter.name == "c64"), ("load_resume_game", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "disk_setup_commit_ready":
                recorder.record("save_device_selected")
                return None
            if sym == "load_resume_game":
                recorder.record("load_success_without_save_file")
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["missing_seen"]:
                    state["recovered"] = True
                    raise StopIteration
                return "L"
            if "disk setup" in low and "1) same as program" in low:
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "save drive (8-11)" in low:
                return "9" if "9" not in low.split("save drive (8-11)")[-1] else "\r"
            if "insert a save disk" in low:
                return " "
            if "save file not found" in low or "drive not found" in low or "drive did not respond" in low:
                state["missing_seen"] = True
                recorder.record("missing_or_unusable_save_detected", screen)
                recorder.record("safe_recovery_prompt", screen)
                return " "
            if "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    return recorder, [("returned safely to title without loading missing save", state["missing_seen"] and state["recovered"])]


def _run_corrupt_save_flow(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    corrupt_d64 = work_dir / "corrupt8.d64"
    bad_blob = bytearray(build_v3_save_fixture(adapter.save_geometry))
    bad_blob[-1] ^= 0xFF  # Corrupt checksum deterministically
    format_d64(
        c1541_bin,
        corrupt_d64,
        "moria8 bad,s8",
        [(SAVE_MARKER_BYTES, "moria8.id,s"), (bytes(bad_blob), "the.game,s")],
    )
    state = {"corrupt_seen": False, "program_prompt": False, "title_returned": False}

    with MonitorSession(adapter, vice_bin, boot_copy, work_dir, timeout=timeout) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((("main_loop", False), ("load_resume_game", False)))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "main_loop":
                recorder.record("main_loop_from_corrupt_save")
                recorder.record("main_loop")
                raise StopIteration
            if sym == "load_resume_game":
                recorder.record("load_success")
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["corrupt_seen"] and state["program_prompt"]:
                    state["title_returned"] = True
                    recorder.record("title_menu_ready", screen)
                    raise StopIteration
                if state["corrupt_seen"]:
                    recorder.record("garbled_title_return", screen)
                    raise StopIteration
                return "L"
            if "disk setup" in low and "1) same as program" in low:
                return "1"
            if "insert a separate save disk" in low or "insert save disk" in low:
                s.attach_drive(8, corrupt_d64)
                return " "
            if "save file corrupt!" in low:
                state["corrupt_seen"] = True
                recorder.record("corrupt_save_error", screen)
                recorder.record("safe_return_after_corrupt_save", screen)
                return " "
            if "insert program disk" in low:
                state["program_prompt"] = True
                recorder.record("program_disk_prompt", screen)
                s.attach_drive(8, boot_copy)
                return " "
            if "press any key" in low:
                return " "
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    checks = [
        ("corrupt save aborted back to title only after verified program disk", state["corrupt_seen"] and state["title_returned"]),
    ]
    return recorder, checks


def _run_write_protected_flow(
    scenario: Scenario,
    adapter: CommodoreAdapter,
    vice_bin: str,
    c1541_bin: str,
    work_dir: Path,
    timeout: float,
) -> tuple[ContractRecorder, list[tuple[str, bool]]]:
    recorder = ContractRecorder()
    boot_copy = work_dir / f"boot_{adapter.name}.d64"
    shutil.copyfile(adapter.product_disk(), boot_copy)
    ro_save = work_dir / "ro_save9.d64"
    v3_blob = build_v3_save_fixture(adapter.save_geometry)
    format_d64(
        c1541_bin,
        ro_save,
        "moria8 ro,s9",
        [(SAVE_MARKER_BYTES, "moria8.id,s"), (v3_blob, "the.game,s")],
    )
    ro_sha_before = file_sha256(ro_save)
    state = {"setup_done": False, "loaded": False, "fail_seen": False, "prompt_seen": False}

    with MonitorSession(
        adapter,
        vice_bin,
        boot_copy,
        work_dir,
        drive9_disk=ro_save,
        drive9_readonly=True,
        timeout=timeout,
    ) as sess:
        sess.boot_to_title()
        sess.set_breakpoints((
            ("disk_setup_commit_ready", adapter.name == "c64"),
            ("load_resume_game", False),
            ("main_loop", False),
            ("save_print_storage_status", adapter.name != "c128"),
        ))

        def handler(s: MonitorSession, sym: str, _pc: int, screen: str) -> str | None:
            if sym == "disk_setup_commit_ready":
                state["setup_done"] = True
                recorder.record("save_device_selected")
                return None
            if sym == "load_resume_game":
                state["loaded"] = True
                return None
            if sym == "save_print_storage_status":
                state["fail_seen"] = True
                recorder.record("forced_save_media_failure")
                return None
            if sym == "main_loop":
                if state["fail_seen"] and state["prompt_seen"]:
                    raise StopIteration
                return None

            low = screen.lower()
            recorder.record_screen(screen)
            if _is_slot_prompt(low):
                return "1"
            if "-more-" in low:
                return " "
            if "n)ew" in low and "l)oad" in low:
                if state["fail_seen"] and state["prompt_seen"]:
                    raise StopIteration
                return "L" if state["setup_done"] else "D"
            if "disk setup" in low and "1) same as program" in low:
                return "3"
            if "use drive 9?" in low:
                return "Y"
            if "save drive (8-11)" in low:
                return "9" if "9" not in low.split("save drive (8-11)")[-1] else "\r"
            if "insert a save disk" in low:
                return " "
            if "overwrite? y/n" in low:
                return "Y"
            if any(msg in low for msg in ("disk is write-protected", "disk error!", "disk is full", "drive is not ready")):
                if not state["fail_seen"]:
                    state["fail_seen"] = True
                    recorder.record("forced_save_media_failure", screen)
                state["prompt_seen"] = True
                recorder.record("save_failure_prompt", screen)
                if "press any key" in low:
                    return " "
                raise StopIteration
            if "game saved." in low:
                recorder.record("save_success", screen)
                recorder.record("game_saved_message", screen)
                recorder.record("write_success_after_failure", screen)
                return " "
            if "press any key" in low:
                if state["fail_seen"]:
                    state["prompt_seen"] = True
                    recorder.record("save_failure_prompt", screen)
                    return " "
                return " "
            if state["loaded"] and _is_town_screen(low):
                return "\xd3"
            raise RuntimeError(f"Unexpected screen in {scenario.scenario_id}:\n{screen}")

        sess.step_loop(handler)

    checks = [
        ("write-protected save disk failed without modifying image", state["fail_seen"] and file_sha256(ro_save) == ro_sha_before),
    ]
    return recorder, checks


SCENARIO_EXECUTORS: dict[str, Callable[..., tuple[ContractRecorder, list[tuple[str, bool]]]]] = {
    "media_drive8_attach_read_write": _run_media_probe_scenario,
    "media_drive9_attach_read_write": _run_media_probe_scenario,
    "media_drive10_11_device_probe": _run_media_probe_scenario,
    "alternate_drive10_11_save_load_smoke": _run_media_probe_scenario,
    "wrong_media_detection_selected_devices": _run_wrong_media_selected_devices,
    "single_drive_save_program_disk_rejected": lambda sc, ad, vb, cb, wd, to: _run_single_drive_program_rejected(
        sc, ad, vb, cb, wd, to, via_save=True
    ),
    "single_drive_load_program_disk_rejected": lambda sc, ad, vb, cb, wd, to: _run_single_drive_program_rejected(
        sc, ad, vb, cb, wd, to, via_save=False
    ),
    "wrong_media_recovery": lambda sc, ad, vb, cb, wd, to: _run_single_drive_program_rejected(
        sc, ad, vb, cb, wd, to, via_save=True
    ),
    "title_disk_setup_single_drive_returns_program_prompt": _run_title_disk_setup_single_drive_return,
    "new_save_empty_no_init_returns_setup": lambda sc, ad, vb, cb, wd, to: _run_new_save_empty_disk(
        sc, ad, vb, cb, wd, to, decline_init=True
    ),
    "cancel_supported_prompts": lambda sc, ad, vb, cb, wd, to: _run_new_save_empty_disk(
        sc, ad, vb, cb, wd, to, decline_init=True
    ),
    "new_save_empty_init_writes": lambda sc, ad, vb, cb, wd, to: _run_new_save_empty_disk(
        sc, ad, vb, cb, wd, to, decline_init=False
    ),
    "load_initialized_save": lambda sc, ad, vb, cb, wd, to: _run_dual_drive_load_and_optional_save(
        sc, ad, vb, cb, wd, to, do_save_overwrite=False
    ),
    "save_existing_overwrite": lambda sc, ad, vb, cb, wd, to: _run_dual_drive_load_and_optional_save(
        sc, ad, vb, cb, wd, to, do_save_overwrite=True
    ),
    "dual_drive_load_then_save_no_program_prompt": lambda sc, ad, vb, cb, wd, to: _run_dual_drive_load_and_optional_save(
        sc, ad, vb, cb, wd, to, do_save_overwrite=True
    ),
    "prompt_sequence_no_repeat": _run_prompt_sequence_no_repeat,
    "load_then_save_new_empty_disk": _run_load_then_save_new_empty_disk,
    "change_save_drive_after_save": _run_change_save_drive_flow,
    "alternate_drive_change_smoke": _run_change_save_drive_flow,
    "alternate_drive_prompt_no_repeat": _run_change_save_drive_flow,
    "missing_device_or_no_disk": _run_missing_device_or_save,
    "corrupt_save_file": _run_corrupt_save_flow,
    "single_drive_corrupt_save_recovery_requires_program_disk": _run_corrupt_save_flow,
    "write_protected_or_forced_write_error": _run_write_protected_flow,
}


LEGACY_ALIAS_TO_SCENARIOS: dict[str, dict[str, tuple[str, ...]]] = {
    "c64": {
        "media_drive8_attach_read_write": ("media_drive8_attach_read_write",),
        "media_drive9_attach_read_write": ("media_drive9_attach_read_write",),
        "media_drive10_11_device_probe": ("media_drive10_11_device_probe",),
        "single_drive_load_wrong_media_product_smoke": ("single_drive_load_program_disk_rejected",),
        "single_drive_save_wrong_media_product_smoke": (
            "single_drive_save_program_disk_rejected",
            "wrong_media_recovery",
        ),
        "disk_setup_single_drive_return_product_smoke": ("title_disk_setup_single_drive_returns_program_prompt",),
        "single_drive_fresh_save_no_init_product_smoke": (
            "new_save_empty_no_init_returns_setup",
            "cancel_supported_prompts",
        ),
        "single_drive_fresh_save_product_smoke": ("new_save_empty_init_writes",),
        "load_resume_product_smoke": ("load_initialized_save",),
        "single_drive_load_return_product_smoke": ("prompt_sequence_no_repeat",),
        "save_write_product_smoke": ("save_existing_overwrite", "dual_drive_load_then_save_no_program_prompt"),
        "dual_drive_load_then_save_no_program_prompt": ("dual_drive_load_then_save_no_program_prompt",),
        "load_then_save_new_empty_product_smoke": ("load_then_save_new_empty_disk",),
        "change_save_drive_product_smoke": (
            "change_save_drive_after_save",
            "alternate_drive_change_smoke",
            "alternate_drive_prompt_no_repeat",
        ),
        "load_missing_savefile_product_smoke": ("missing_device_or_no_disk",),
        "single_drive_load_corrupt_product_smoke": (
            "corrupt_save_file",
            "single_drive_corrupt_save_recovery_requires_program_disk",
        ),
        "save_media_fail_product_smoke": ("write_protected_or_forced_write_error",),
    },
    "c128": {
        "media_drive8_attach_read_write": ("media_drive8_attach_read_write",),
        "media_drive9_attach_read_write": ("media_drive9_attach_read_write",),
        "media_drive10_11_device_probe": ("media_drive10_11_device_probe",),
        "boot_title_single_drive_load_wrong_media_smoke": ("single_drive_load_program_disk_rejected",),
        "boot_title_single_drive_save_wrong_media_smoke": (
            "single_drive_save_program_disk_rejected",
            "wrong_media_recovery",
        ),
        "boot_title_disk_setup_single_drive_return_smoke": ("title_disk_setup_single_drive_returns_program_prompt",),
        "boot_title_single_drive_fresh_save_no_init_smoke": (
            "new_save_empty_no_init_returns_setup",
            "cancel_supported_prompts",
        ),
        "boot_title_single_drive_fresh_save_smoke": ("new_save_empty_init_writes",),
        "boot_title_load_resume_smoke": ("load_initialized_save",),
        "boot_title_single_drive_load_return_smoke": ("prompt_sequence_no_repeat",),
        "boot_title_save_write_product_smoke": ("save_existing_overwrite", "dual_drive_load_then_save_no_program_prompt"),
        "boot_title_load_then_save_new_empty_smoke": ("load_then_save_new_empty_disk",),
        "boot_title_change_save_drive_smoke": (
            "change_save_drive_after_save",
            "alternate_drive_change_smoke",
            "alternate_drive_prompt_no_repeat",
        ),
        "boot_title_load_missing_savefile_smoke": ("missing_device_or_no_disk",),
        "boot_title_single_drive_load_corrupt_smoke": (
            "corrupt_save_file",
            "single_drive_corrupt_save_recovery_requires_program_disk",
        ),
        "boot_title_save_media_fail_product_smoke": ("write_protected_or_forced_write_error",),
    },
    "plus4": {
        "media_drive8_attach_read_write": ("media_drive8_attach_read_write",),
        "media_drive9_attach_read_write": ("media_drive9_attach_read_write",),
        "media_drive10_11_device_probe": ("media_drive10_11_device_probe",),
        "load_wrong_media_product_plus4": ("wrong_media_detection_selected_devices",),
        "single_drive_load_wrong_media_plus4": ("single_drive_load_program_disk_rejected",),
        "single_drive_save_wrong_media_plus4": ("single_drive_save_program_disk_rejected", "wrong_media_recovery"),
        "disk_setup_single_drive_return_plus4": ("title_disk_setup_single_drive_returns_program_prompt",),
        "single_drive_fresh_save_no_init_plus4": (
            "new_save_empty_no_init_returns_setup",
            "cancel_supported_prompts",
        ),
        "single_drive_fresh_save_plus4": ("new_save_empty_init_writes",),
        "load_resume_product_plus4": ("load_initialized_save",),
        "single_drive_load_return_plus4": ("prompt_sequence_no_repeat",),
        "save_write_product_plus4": ("save_existing_overwrite", "dual_drive_load_then_save_no_program_prompt"),
        "load_then_save_new_empty_plus4": ("load_then_save_new_empty_disk",),
        "change_save_drive_plus4": (
            "change_save_drive_after_save",
            "alternate_drive_change_smoke",
            "alternate_drive_prompt_no_repeat",
        ),
        "load_missing_savefile_product_plus4": ("missing_device_or_no_disk",),
        "single_drive_load_corrupt_plus4": (
            "corrupt_save_file",
            "single_drive_corrupt_save_recovery_requires_program_disk",
        ),
        "save_media_fail_plus4": ("write_protected_or_forced_write_error",),
    },
}


def supported_scenarios(platform: str) -> tuple[str, ...]:
    """Return catalog scenario IDs supported natively by this runner for `platform`."""
    if platform not in ADAPTERS:
        raise ValueError(f"Unknown platform {platform!r}")
    return tuple(s.scenario_id for s in SCENARIOS if s.scenario_id in SCENARIO_EXECUTORS)


def resolve_requested_scenarios(platform: str, names: list[str] | None) -> list[str]:
    """Resolve scenario IDs or legacy filter aliases into deduplicated ordered scenario IDs."""
    supported = supported_scenarios(platform)
    if not names:
        return list(supported)
    aliases = LEGACY_ALIAS_TO_SCENARIOS.get(platform, {})
    seen: set[str] = set()
    resolved: list[str] = []
    for raw in names:
        for token in re.split(r"[\s,|]+", raw.strip()):
            if not token:
                continue
            if token in SCENARIOS_BY_ID:
                mapped = (token,)
            elif token in aliases:
                mapped = aliases[token]
            else:
                raise KeyError(f"Unknown scenario or alias {token!r} for {platform}")
            for sc_id in mapped:
                if sc_id not in seen:
                    seen.add(sc_id)
                    resolved.append(sc_id)
    return resolved


@dataclass
class ScenarioRunResult:
    platform: str
    scenario_id: str
    passed: bool
    elapsed_s: float
    errors: list[str] = field(default_factory=list)


def run_one_scenario(
    platform: str,
    scenario_id: str,
    *,
    vice_bin: str | None = None,
    c1541_bin: str = "c1541",
    timeout: float = DEFAULT_SCENARIO_TIMEOUT,
) -> ScenarioRunResult:
    adapter = ADAPTERS[platform]
    scenario = SCENARIOS_BY_ID[scenario_id]
    executor = SCENARIO_EXECUTORS[scenario_id]
    vice = vice_bin or adapter.vice_default
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix=f"m8dm-{platform}-{scenario_id[:16]}-") as tmp:
        work_dir = Path(tmp)
        try:
            if executor is _run_media_probe_scenario:
                recorder, checks = executor(scenario, adapter, c1541_bin, work_dir)
            else:
                recorder, checks = executor(scenario, adapter, vice, c1541_bin, work_dir, timeout)
            errors = verify_contract(scenario, recorder, checks)
        except Exception as exc:
            errors = [f"{type(exc).__name__}: {exc}"]
    elapsed = time.monotonic() - start
    return ScenarioRunResult(
        platform=platform,
        scenario_id=scenario_id,
        passed=(not errors),
        elapsed_s=elapsed,
        errors=errors,
    )


def run_platform_scenarios(
    platform: str,
    scenario_ids: list[str],
    *,
    vice_bin: str | None = None,
    c1541_bin: str = "c1541",
    timeout: float = DEFAULT_SCENARIO_TIMEOUT,
    jobs: int = 1,
    on_result: Callable[[ScenarioRunResult], None] | None = None,
) -> list[ScenarioRunResult]:
    vice = vice_bin or ADAPTERS[platform].vice_default
    if any(SCENARIO_EXECUTORS[sc_id] is not _run_media_probe_scenario for sc_id in scenario_ids):
        vice_config(vice)
    if jobs <= 1 or len(scenario_ids) <= 1:
        results: list[ScenarioRunResult] = []
        for sc_id in scenario_ids:
            res = run_one_scenario(platform, sc_id, vice_bin=vice_bin, c1541_bin=c1541_bin, timeout=timeout)
            if on_result is not None:
                on_result(res)
            results.append(res)
        return results
    results_map: dict[str, ScenarioRunResult] = {}
    with ThreadPoolExecutor(max_workers=min(jobs, len(scenario_ids))) as pool:
        future_map = {
            pool.submit(
                run_one_scenario,
                platform,
                sc_id,
                vice_bin=vice_bin,
                c1541_bin=c1541_bin,
                timeout=timeout,
            ): sc_id
            for sc_id in scenario_ids
        }
        for future in as_completed(future_map):
            sc_id = future_map[future]
            res = future.result()
            results_map[sc_id] = res
            if on_result is not None:
                on_result(res)
    return [results_map[sc_id] for sc_id in scenario_ids]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Shared Commodore disk-matrix scenario executor")
    parser.add_argument("--platform", required=True, choices=PLATFORMS)
    parser.add_argument("--scenarios", nargs="*", help="Scenario IDs or legacy filter aliases")
    parser.add_argument("--vice", default="", help="VICE binary override")
    parser.add_argument("--c1541", default="c1541", help="c1541 binary path")
    parser.add_argument("--timeout", type=float, default=DEFAULT_SCENARIO_TIMEOUT)
    parser.add_argument("--jobs", type=int, default=int(os.environ.get("DISK_MATRIX_JOBS", os.environ.get("JOBS", "1")) or "1"))
    parser.add_argument("--list", action="store_true", help="List supported scenarios for --platform")
    args = parser.parse_args(argv)

    if args.list:
        for sc_id in supported_scenarios(args.platform):
            print(sc_id)
        return 0

    try:
        selected = resolve_requested_scenarios(args.platform, args.scenarios)
    except KeyError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    adapter = ADAPTERS[args.platform]
    vice_bin = args.vice or adapter.vice_default
    needs_vice = any(SCENARIO_EXECUTORS[s] is not _run_media_probe_scenario for s in selected)
    if needs_vice:
        if not adapter.product_disk().is_file():
            print(f"ERROR: missing product disk {adapter.product_disk()}", file=sys.stderr)
            return 2
        if not adapter.vs_path().is_file():
            print(f"ERROR: missing symbol table {adapter.vs_path()}", file=sys.stderr)
            return 2

    def _print_result(res: ScenarioRunResult) -> None:
        status = "PASS" if res.passed else "FAIL"
        print(f"  [{res.platform}] {res.scenario_id}: {status} ({res.elapsed_s:.2f}s)", flush=True)
        if not res.passed:
            for err in res.errors:
                print(f"    - {err}", flush=True)

    results = run_platform_scenarios(
        args.platform,
        selected,
        vice_bin=vice_bin,
        c1541_bin=args.c1541,
        timeout=args.timeout,
        jobs=max(1, args.jobs),
        on_result=_print_result,
    )
    passed = sum(1 for res in results if res.passed)
    failed = len(results) - passed
    print(f"Summary [{args.platform}]: {passed}/{len(results)} passed, {failed} failed", flush=True)
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
