#!/usr/bin/env python3
"""Commander X16 headless testbench smoke harness for moria8 (docs/CX16_MEMORY_CONTRACT.md).

Drives x16emu -testbench -warp against build/cx16/MORIA8.PRG and preloaded bank
payloads. Uses the testbench yield hook in platforms/cx16/input.s
(cx16_testbench_enabled -> jmp $FFFD when KERNAL_GETIN returns 0) to inspect
VERA text VRAM ($1B000) and system/banked RAM, and to inject keystrokes via
igk_char + RUN input_get_key_testbench_resume.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import check_memory_contract  # noqa: E402

ROOT = HERE.parents[1]
if str(ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "tools"))
import check_save_schema  # noqa: E402
from item_ids import (  # noqa: E402
    ITEM_HOLY_BOOK_OF_PRAYERS_BEGINNERS_HANDBOOK,
    ITEM_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS,
    ITEM_PAGE_BIT,
    ITEM_PAGE_CLOAK,
    ITEM_PAGE_DAGGER,
    ITEM_PAGE_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS,
    ITEM_PAGE_MACE,
    ITEM_PAGE_POTION_OF_CHARISMA,
    ITEM_PAGE_POTION_OF_CURE_CRITICAL_WOUNDS,
    ITEM_PAGE_POTION_OF_GAIN_DEXTERITY,
    ITEM_PAGE_POTION_OF_NEUTRALIZE_POISON,
    ITEM_PAGE_SCROLL_OF_RECHARGING,
    ITEM_PAGE_SPELLBOOK_BEGINNERS_MAGICK,
    ITEM_PAGE_SPELLBOOK_MAGICK_I,
    ITEM_PAGE_SPELLBOOK_MAGICK_II,
    ITEM_PAGE_SPELLBOOK_THE_MAGES_GUIDE_TO_POWER,
    ITEM_PAGE_WAND_OF_LIGHTNING,
    ITEM_POTION_OF_GAIN_DEXTERITY,
    ITEM_SCROLL_OF_MAGIC_MAPPING,
    ITEM_SCROLL_OF_OBJECT_DETECTION,
    ITEM_SCROLL_OF_RUNE_OF_PROTECTION,
    ITEM_SCROLL_OF_TELEPORT_LEVEL,
    ITEM_SLOT_CLOAK,
    ITEM_SLOT_DAGGER,
    ITEM_SLOT_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS,
    ITEM_SLOT_MACE,
    ITEM_SLOT_POTION_OF_CHARISMA,
    ITEM_SLOT_POTION_OF_CURE_CRITICAL_WOUNDS,
    ITEM_SLOT_POTION_OF_GAIN_DEXTERITY,
    ITEM_SLOT_POTION_OF_NEUTRALIZE_POISON,
    ITEM_SLOT_SCROLL_OF_RECHARGING,
    ITEM_SLOT_SPELLBOOK_BEGINNERS_MAGICK,
    ITEM_SLOT_SPELLBOOK_MAGICK_I,
    ITEM_SLOT_SPELLBOOK_MAGICK_II,
    ITEM_SLOT_SPELLBOOK_THE_MAGES_GUIDE_TO_POWER,
    ITEM_SLOT_WAND_OF_LIGHTNING,
    ITEM_TYPE_COUNT,
)
BUILD_CX16 = ROOT / "build" / "cx16"
BANK_CONSTS = check_memory_contract.parse_bank_constants(
    (HERE / "memory.s").read_text(encoding="utf-8"),
    catalog_enabled=True,
)
CX16_BANK_CATALOG_EXT = BANK_CONSTS["CX16_BANK_CATALOG_EXT"]
CX16_BANK_ITEM_CAT = BANK_CONSTS["CX16_BANK_ITEM_CAT"]
CX16_BANK_EXT_BASE = BANK_CONSTS["CX16_BANK_EXT_BASE"]
CX16_BANK_CATALOG = BANK_CONSTS["CX16_BANK_CATALOG"]
CX16_BANK_LEGAL = BANK_CONSTS["CX16_BANK_LEGAL"]
CX16_BANK_WARM_BASE = BANK_CONSTS["CX16_BANK_WARM_BASE"]

SAVE_VERSION = 0x23
SAVE_HEADER = b"M8SV\x05\x02\x30\x23"
CMD_VERSION = 0x24
TOTAL_INV_SLOTS = 34
EQUIP_CLOAK = 32
EQUIP_SECONDARY = 33

MENU_EXPECTED_STR = "N)ew  L)oad  D)isk Setup  A)bout"
MENU_START_COL = (80 - len(MENU_EXPECTED_STR)) // 2   # centred (main.s title_draw_menu)


def _load_symbols(sym_path: Path) -> dict[str, int]:
    syms: dict[str, int] = {}
    for raw in sym_path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line.startswith(".label ") or "=" not in line:
            continue
        lhs, rhs = line[7:].split("=", 1)
        name = lhs.strip()
        val_str = rhs.split("//", 1)[0].strip().lstrip("$")
        try:
            syms[name] = int(val_str, 16)
        except ValueError:
            pass
    return syms


def vera_code_to_ascii(b: int) -> str:
    """Convert a VERA PET_UPPER_LOWER screen code to printable ASCII."""
    if b == 0x00:
        return "@"
    if 0x01 <= b <= 0x1A:
        return chr(0x60 + b)
    if 0x1B <= b <= 0x1F:
        return chr(0x40 + b)
    if 0x20 <= b <= 0x3F:
        return chr(b)
    if b == 0x40:
        return "-"
    if 0x41 <= b <= 0x5A:
        return chr(b)
    return "."


def resolve_rom_path(x16emu: Path, rom: Path | None) -> Path:
    """Resolve -rom for x16emu or fail fast instead of silently omitting -rom."""
    if rom is not None:
        if not rom.is_file():
            raise FileNotFoundError(f"X16ROM/--rom file not found: {rom}")
        return rom
    adjacent = x16emu.parent / "rom.bin"
    if adjacent.is_file():
        return adjacent
    raise RuntimeError(
        f"X16ROM/--rom is unset and no adjacent rom.bin exists next to {x16emu}; "
        "set X16ROM or pass --rom"
    )


class X16Bench:
    """Client for x16emu -testbench."""

    def __init__(self, x16emu: Path, rom: Path | None, workdir: Path, syms: dict[str, int]):
        self.x16emu = x16emu
        self.rom = rom
        self.workdir = workdir
        self.syms = syms
        self.proc: subprocess.Popen[str] | None = None
        self._row_cache: dict[int, bytes] = {}
        self.output_lines: list[str] = []
        self.asserts = 0
        self.failures = 0

    def log(self, line: str) -> None:
        self.output_lines.append(line)

    def assert_line(self, name: str, ok: bool, detail: str = "") -> None:
        self.asserts += 1
        if ok:
            self.log(f"ASSERT {name} PASS")
        else:
            self.failures += 1
            suffix = f" {detail}" if detail else ""
            self.log(f"ASSERT {name} FAIL{suffix}")

    def start(self, boot_to_title: bool = True) -> None:
        rom_path = resolve_rom_path(self.x16emu, self.rom)
        cmd = [
            str(self.x16emu),
            "-testbench",
            "-warp",
            "-zeroram",
            "-rom",
            str(rom_path),
            "-fsroot",
            str(self.workdir),
            "-prg",
            str(self.workdir / "MORIA8.PRG"),
        ]
        env = os.environ.copy()
        env["SDL_VIDEODRIVER"] = "dummy"
        env["SDL_AUDIODRIVER"] = "dummy"
        self.proc = subprocess.Popen(
            cmd,
            cwd=str(self.workdir),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            env=env,
        )
        self._wait_rdy()
        if boot_to_title:
            self.write_u8(self.syms["cx16_testbench_enabled"], 1)
            self.run_addr(self.syms["entry_bootstrap"])

    def close(self) -> None:
        if self.proc is not None:
            try:
                if self.proc.stdin:
                    self.proc.stdin.close()
                self.proc.wait(timeout=3)
            except Exception:
                self.proc.kill()
            self.proc = None

    def _readline(self) -> str:
        assert self.proc is not None and self.proc.stdout is not None
        line = self.proc.stdout.readline()
        if not line:
            raise RuntimeError("x16emu EOF while waiting for testbench response")
        return line.strip()

    def _wait_rdy(self) -> None:
        while True:
            line = self._readline()
            if line == "RDY":
                return
            if line.startswith("ERR") or line.startswith("INV"):
                raise RuntimeError(f"x16emu testbench error: {line}")

    def _send(self, cmd: str) -> None:
        assert self.proc is not None and self.proc.stdin is not None
        self.proc.stdin.write(cmd + "\n")
        self.proc.stdin.flush()

    def read_u8(self, addr: int) -> int:
        self._send(f"RQM {addr:04X}")
        while True:
            line = self._readline()
            if line in ("RDY", "Testbench mode..."):
                continue
            return int(line, 16)

    def write_u8(self, addr: int, val: int) -> None:
        self._send(f"STM {addr:04X} {val & 0xFF:02X}")
        self._wait_rdy()

    def read_bank_u8(self, bank: int, addr: int) -> int:
        saved = self.read_u8(0x0000)
        self.write_u8(0x0000, bank)
        val = self.read_u8(addr)
        self.write_u8(0x0000, saved)
        return val

    def write_bank_u8(self, bank: int, addr: int, val: int) -> None:
        saved = self.read_u8(0x0000)
        self.write_u8(0x0000, bank)
        self.write_u8(addr, val)
        self.write_u8(0x0000, saved)

    def map_read(self, x: int, y: int) -> int:
        off = y * 198 + x
        bank = 1 if off < 0x2000 else 2
        addr = 0xA000 + (off & 0x1FFF)
        return self.read_bank_u8(bank, addr)

    def map_write(self, x: int, y: int, val: int) -> None:
        off = y * 198 + x
        bank = 1 if off < 0x2000 else 2
        addr = 0xA000 + (off & 0x1FFF)
        self.write_bank_u8(bank, addr, val)

    def run_addr(self, addr: int) -> None:
        self._row_cache.clear()
        self._send(f"RUN {addr:04X}")
        self._wait_rdy()

    def inject_petscii(self, code: int) -> None:
        self.write_u8(self.syms["igk_char"], code & 0xFF)
        self.run_addr(self.syms["input_get_key_testbench_resume"])

    def press(self, ch: str) -> None:
        if ch == "\r":
            code = 0x0D
        elif ch == " ":
            code = 0x20
        elif len(ch) == 1 and ch.isalpha():
            code = ord(ch.upper())
        else:
            code = ord(ch)
        self.inject_petscii(code)

    def press_int(self, n: int) -> None:
        for ch in str(n):
            self.press(ch)
        self.press("\r")

    def shift(self, ch: str) -> None:
        if ch == ".":
            code = 0x3E  # '>'
        elif ch == ",":
            code = 0x3C  # '<'
        elif ch == "/":
            code = 0x3F  # '?'
        elif len(ch) == 1 and ch.isalpha():
            code = ord(ch.upper()) | 0x80
        else:
            code = ord(ch)
        self.inject_petscii(code)

    def ctrl(self, ch: str) -> None:
        code = ord(ch.upper()) - 0x40
        self.inject_petscii(code)

    def row_bytes(self, r: int) -> bytes:
        if r in self._row_cache:
            return self._row_cache[r]
        assert self.proc is not None and self.proc.stdin is not None
        saved_ctrl = self.read_u8(0x9F25)
        self.write_u8(0x9F25, 0x00)
        saved_l = self.read_u8(0x9F20)
        saved_m = self.read_u8(0x9F21)
        saved_h = self.read_u8(0x9F22)

        cmds = [
            "STM 9F22 01",
            f"STM 9F21 {0xB0 + r:02X}",
        ]
        for c in range(80):
            cmds.append(f"STM 9F20 {c * 2:02X}")
            cmds.append("RQM 9F23")
        self.proc.stdin.write("\n".join(cmds) + "\n")
        self.proc.stdin.flush()

        # Expect 2 RDY lines for the initial STM 9F22 / STM 9F21, then 80 pairs of (RDY, hex).
        self._wait_rdy()
        self._wait_rdy()
        out = bytearray(80)
        for c in range(80):
            self._wait_rdy()
            out[c] = int(self._readline(), 16)

        self.write_u8(0x9F20, saved_l)
        self.write_u8(0x9F21, saved_m)
        self.write_u8(0x9F22, saved_h)
        self.write_u8(0x9F25, saved_ctrl)

        res = bytes(out)
        self._row_cache[r] = res
        return res

    def cell(self, r: int, c: int) -> int:
        return self.row_bytes(r)[c]

    def rowtext(self, r: int) -> str:
        return "".join(vera_code_to_ascii(b) for b in self.row_bytes(r))

    def screen_has(self, txt: str) -> bool:
        for r in range(24):
            if txt in self.rowtext(r):
                return True
        return False

    def dump(self, tag: str) -> None:
        self.log(f"SCREEN {tag}")
        for r in range(24):
            self.log(f"ROW {r:02d} {self.rowtext(r)}")

    def press_until(self, txt: str, ch: str, tries: int = 12) -> bool:
        for _ in range(tries):
            self.press(ch)
            if self.screen_has(txt):
                return True
        self.log(f"RETRY EXHAUSTED for: {txt}")
        return False

    def in_town(self) -> bool:
        r2 = self.row_bytes(2)
        r3 = self.row_bytes(3)
        n = sum(1 for c in range(80) if r2[c] == 0x23 and r3[c] == 0x23)
        return n >= 5

    def on_title(self) -> bool:
        return MENU_EXPECTED_STR in self.rowtext(18)

    def drain_more(self, max_presses: int = 8) -> None:
        for _ in range(max_presses):
            if not self.screen_has("-more-"):
                break
            self.press(" ")

    def wizard_menu_open(self, tries: int = 12) -> bool:
        for _ in range(tries):
            if self.screen_has("Q to cancel"):
                return True
            if self.screen_has("-more-"):
                self.press(" ")
                continue
            if self.screen_has("WIZARD?"):
                self.press("Y")
                if self.screen_has("Q to cancel"):
                    return True
            else:
                self.ctrl("W")
                if self.screen_has("WIZARD?"):
                    self.press("Y")
                if self.screen_has("Q to cancel"):
                    return True
        return False

    def chargen(self, class_key: str) -> None:
        self.press_until("Choose your race", "N")
        self.press_until("Roll Statistics", "A")
        self.press_until("Choose your class", "\r")
        self.press_until("Enter your name", class_key)
        for ch in "TEST":
            self.press(ch)
        self.press_until("Choose your sex", "\r")
        self.press("A")
        self.press(" ")
        self.assert_line("town_reached", self.in_town(), "did not reach town after chargen")


# X16 keynums (x16-rom inc/keycode.inc): Y and Left Shift; bit 7 marks key up.
KEYNUM_Y = 0x16
KEYNUM_LSHIFT = 0x2C
KEY_EVENT_STUB = 0x0700     # CX16_ROW_STAGE_BASE: VERA row staging, idle at a key wait


def key_event(tb: X16Bench, code: int) -> None:
    """Deliver one keyboard event the way the KERNAL does: lda #code, then the
    keyhdl hook, whose chain ends in the KERNAL's rts back to the yield."""
    target = tb.syms["cx16_key_event"]
    for i, byte in enumerate((0xA9, code, 0x4C, target & 0xFF, target >> 8)):
        tb.write_u8(KEY_EVENT_STUB + i, byte)
    tb.run_addr(KEY_EVENT_STUB)


def check_key_event_hook(tb: X16Bench) -> None:
    """cx16_key_event, chained on keyhdl at boot, keeps which keys are down
    for input_wait_release: a key-down sets its bit and its key-up clears
    it, modifiers included (as the C64 counts them)."""
    down = tb.syms["cx16_key_down"]
    hook = tb.read_u8(0x032E) | tb.read_u8(0x032F) << 8
    tb.assert_line("keyhdl_hooked", hook == tb.syms["cx16_key_event"], f"keyhdl={hook:04X}")
    y_byte, y_bit = down + KEYNUM_Y // 8, 1 << (KEYNUM_Y % 8)
    key_event(tb, KEYNUM_Y)
    tb.assert_line("key_down_marked", (tb.read_u8(y_byte) & y_bit) != 0, f"byte={tb.read_u8(y_byte):02X}")
    key_event(tb, KEYNUM_LSHIFT)
    shift_byte = tb.read_u8(down + KEYNUM_LSHIFT // 8)
    tb.assert_line("modifier_marked", (shift_byte & (1 << (KEYNUM_LSHIFT % 8))) != 0, f"byte={shift_byte:02X}")
    key_event(tb, KEYNUM_LSHIFT | 0x80)
    key_event(tb, KEYNUM_Y | 0x80)
    left = [tb.read_u8(down + i) for i in range(16)]
    tb.assert_line("key_up_cleared", not any(left), f"down={bytes(left).hex()}")


def check_run_cancel_flush(tb: X16Bench) -> None:
    """Cancelling a run empties the KERNAL key queue: its count is $A80A in
    RAM bank 0, while the game keeps an overlay's bank selected at $00. The
    flush must clear bank 0's count and leave that overlay's byte alone."""
    bank = tb.read_u8(0x0000)
    saved = tb.read_bank_u8(bank, 0xA80A)
    tb.write_bank_u8(bank, 0xA80A, 0x5A)        # a sentinel in the selected bank
    tb.write_bank_u8(0, 0xA80A, 1)              # one key pending in the queue
    tb.run_addr(tb.syms["input_flush_run_cancel_buffer"])
    count = tb.read_bank_u8(0, 0xA80A)
    kept = tb.read_bank_u8(bank, 0xA80A)
    tb.write_bank_u8(bank, 0xA80A, saved)
    tb.assert_line("run_cancel_flush_bank0", count == 0, f"bank 0 count={count}")
    tb.assert_line("run_cancel_flush_spares_bank", kept == 0x5A and tb.read_u8(0x0000) == bank,
                   f"bank {bank} byte={kept:02X} $00={tb.read_u8(0x0000)}")


def scenario_boot_title(tb: X16Bench) -> None:
    row0 = tb.row_bytes(0)
    row18_txt = tb.rowtext(18)
    row23_txt = tb.rowtext(23)
    tb.assert_line("menu_reached", tb.on_title(), f"row18={row18_txt!r}")
    tb.assert_line(
        "menu_centred",
        row18_txt[MENU_START_COL : MENU_START_COL + len(MENU_EXPECTED_STR)] == MENU_EXPECTED_STR,
        f"slice={row18_txt[MENU_START_COL:MENU_START_COL + len(MENU_EXPECTED_STR)]!r}",
    )
    tb.assert_line(
        "row0_clean",
        all(b == 0x20 for b in row0),
        f"row0={row0[:16].hex()}",
    )
    # Verify title art rendered on rows 2..15
    art_nonzero = sum(
        1
        for r in range(2, 16)
        for b in tb.row_bytes(r)
        if b != 0x20
    )
    tb.assert_line("title_art_present", art_nonzero > 64, f"nonzero={art_nonzero}")
    tb.assert_line("sysinfo_label", "COMMANDER X16" in row23_txt, f"row23={row23_txt!r}")
    tb.assert_line("sysinfo_rom", "ROM R" in row23_txt, f"row23={row23_txt!r}")
    tb.assert_line("sysinfo_ram", "512KB RAM" in row23_txt, f"row23={row23_txt!r}")
    tb.assert_line(
        "sysinfo_probed",
        tb.read_u8(tb.syms["tsi_ram_banks_cached"]) == 64 and tb.read_u8(tb.syms["tsi_krev_cached"]) != 0,
        f"banks={tb.read_u8(tb.syms['tsi_ram_banks_cached'])} krev={tb.read_u8(tb.syms['tsi_krev_cached'])}",
    )
    check_key_event_hook(tb)
    tb.assert_line(
        "sound_init_state",
        tb.read_u8(tb.syms["zp_snd_effect"]) == 0xFF and tb.read_u8(tb.syms["zp_snd_timer"]) == 0,
        f"eff={tb.read_u8(tb.syms['zp_snd_effect'])} timer={tb.read_u8(tb.syms['zp_snd_timer'])}",
    )
    tb.log("SCENARIO DONE")


def scenario_priest_pray(tb: X16Bench) -> None:
    tb.chargen("C")
    tb.press("I")
    tb.assert_line(
        "book_present",
        tb.screen_has("Beginners Handbook"),
        "Beginners Handbook missing from starting inventory",
    )
    tb.dump("inventory")
    tb.press(" ")

    tb.press("P")
    tb.assert_line("pray_prompt", tb.screen_has("Prayer book"), "'p' did not show the prayer-book prompt")
    tb.assert_line(
        "no_nothing_there",
        not tb.screen_has("You have nothing there."),
        "'p' printed 'You have nothing there.' despite the book",
    )
    tb.press("A")
    tb.assert_line("pray_list", tb.screen_has("Pray which?"), "book selection did not reach the prayer list")
    tb.shift("/")
    tb.assert_line("list_title", tb.screen_has("Prayer Book"), "'?' list overlay did not render")
    tb.assert_line(
        "list_names",
        tb.screen_has("Detect Evil") and tb.screen_has("Bless"),
        "'?' list shows garbled prayer names/mana/level",
    )
    tb.press("A")
    tb.drain_more()
    tb.assert_line(
        "pray_executed",
        not tb.screen_has("Prayer Book") and not tb.screen_has("Pray which?"),
        "prayer selection did not consume the turn",
    )
    tb.dump("after_p")
    tb.log("SCENARIO DONE")


def scenario_priest_map_area(tb: X16Bench) -> None:
    tb.chargen("C")
    pd = tb.syms["player_data"]
    inv_id = tb.syms["inv_item_id"]
    inv_qty = tb.syms["inv_qty"]
    tb.write_u8(pd + 19, 33)
    tb.write_u8(0x33, 33)
    tb.write_u8(pd + 37, 50)
    tb.write_u8(0x31, 50)
    tb.write_u8(pd + 63, tb.read_u8(pd + 63) | 0x40)
    gave_book = False
    inv_stride = inv_qty - inv_id
    for i in range(31):
        if tb.read_u8(inv_id + i) == 0xFF:
            tb.write_u8(inv_id + i, ITEM_SLOT_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
            tb.write_u8(inv_qty + i, 1)
            tb.write_u8(inv_id + 7 * inv_stride + i, ITEM_PAGE_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
            gave_book = True
            break
    tb.assert_line("book_granted", gave_book, "no empty inventory slot for the book")

    tb.press("P")
    tb.assert_line("pray_prompt", tb.screen_has("Prayer book"), "'p' did not show the prayer-book prompt")
    tb.press("B")
    tb.assert_line("pray_list", tb.screen_has("Pray which?"), "book selection did not reach the prayer list")
    tb.shift("/")
    tb.assert_line("list_names", tb.screen_has("Sense Surroundings"), "'?' list missing Sense Surroundings")
    tb.press("A")
    tb.drain_more()
    tb.assert_line(
        "map_executed",
        not tb.screen_has("Prayer Book") and not tb.screen_has("Pray which?"),
        "prayer selection did not consume the turn",
    )
    mp_after = tb.read_u8(0x31)
    pl_after = tb.read_u8(pd + 37)
    tb.assert_line(
        "map_mana_spent",
        39 <= mp_after <= 41 and 39 <= pl_after <= 41,
        f"mana mirrors not at 50-11 (+-regen): zp={mp_after} save={pl_after}",
    )
    tb.assert_line("map_return", tb.in_town(), "did not return to the town view")
    tb.dump("after_map_area")
    tb.log("SCENARIO DONE")


def scenario_priest_find_traps(tb: X16Bench) -> None:
    """Find Traps runs from OVL.SPELL (core/6502/spell_effects_overlay.s, moved
    out of resident RAM 2026-11-08): a seeded trap is revealed on the map in
    Banks 1-2 and the game returns to the town view."""
    tb.chargen("C")
    pd = tb.syms["player_data"]
    tb.write_u8(pd + 19, 33)                          # PL_LEVEL
    tb.write_u8(0x33, 33)
    tb.write_u8(pd + 37, 50)                          # PL_MANA
    tb.write_u8(0x31, 50)
    tb.write_u8(pd + 61, tb.read_u8(pd + 61) | 0x20)  # Find Traps learnt (prayer 5)
    px, py = tb.read_u8(0x2B), tb.read_u8(0x2C)
    tx, ty = px + 2, py
    tb.write_u8(tb.syms["trap_x"], tx)
    tb.write_u8(tb.syms["trap_y"], ty)
    tb.write_u8(tb.syms["trap_count"], 1)
    virt = 0x2000 + ty * 198 + tx                     # MAP_BASE, 198 columns
    bank, window = virt >> 13, 0xA000 | (virt & 0x1FFF)
    revealed = False
    for _ in range(4):                                # a cast can fail
        tb.press("P")
        tb.press("A")
        tb.shift("/")                                 # the list names learnt prayers only
        tb.assert_line("find_traps_list", tb.screen_has("d) Find Traps"), "Find Traps not prayer d")
        tb.press("D")
        tb.drain_more()
        tile = tb.read_bank_u8(bank, window)
        if tile & 0xF0 == 0xE0 and tile & 0x04:       # TILE_TRAP, FLAG_VISITED
            revealed = True
            break
        tb.write_u8(pd + 37, 50)
        tb.write_u8(0x31, 50)
    tb.assert_line("trap_revealed", revealed, f"tile at ({tx},{ty}) not a visited trap: {tile:#04x}")
    tb.assert_line("find_traps_return", tb.in_town(), "did not return to the town view")
    tb.dump("after_find_traps")
    tb.log("SCENARIO DONE")


def scenario_help_overlay(tb: X16Bench) -> None:
    tb.press("A")
    tb.assert_line("legal_title_entry", tb.screen_has("License & Source"), "title A did not open legal viewer")
    tb.press("Q")
    tb.assert_line("legal_title_return", tb.on_title(), "legal viewer did not return to title")
    tb.chargen("A")
    key_event(tb, KEYNUM_Y)     # a key-down whose key-up never arrives
    tb.shift("/")
    tb.assert_line("help_open", tb.screen_has("Command Reference"), "'?' did not open the help overlay")
    left = [tb.read_u8(tb.syms["cx16_key_down"] + i) for i in range(16)]
    tb.assert_line("lost_key_up_forgotten", not any(left), f"down={bytes(left).hex()}")
    tb.assert_line("help_license_hint", tb.screen_has("L:License"), "Help shortcut is not visible")
    tb.assert_line(
        "help_fire_look_keys",
        tb.screen_has("SHIFT+F Fire") and tb.screen_has("X Look") and tb.screen_has("Z Use Staff"),
        "Help Page 1 keybinds missing SHIFT+F Fire / X Look / Z Use Staff",
    )
    tb.press(" ")
    tb.assert_line("help_license_entry", tb.screen_has("L License / Source"), "Help does not list the reader")
    before = bytes(tb.read_u8(tb.syms["player_data"] + i) for i in range(64))
    tb.press("L")
    tb.assert_line("legal_menu", tb.screen_has("License & Source"), "Help L did not open legal viewer")
    notice_addr = tb.syms["legal_notice_filename"]
    notice_first = tb.read_u8(notice_addr)
    tb.write_u8(notice_addr, 0x58)
    tb.press("1")
    tb.assert_line("legal_missing", tb.screen_has("Document read failed"), "missing file did not return an error")
    tb.press(" ")
    tb.assert_line("legal_channel_closed", tb.read_bank_u8(CX16_BANK_LEGAL, tb.syms["legal_opened"]) == 0, "failed channel remained open")
    tb.write_u8(notice_addr, notice_first)
    # Inject the SD/IEC error shape which HostFS OPEN normally catches first.
    # Keep the production CHRIN, fill loop, bank restore and error UI intact.
    status_addr = tb.syms["legal_fill_status"]
    status_call = bytes(tb.read_u8(status_addr + i) for i in range(3))
    for i, byte in enumerate((0xA9, 0x42, 0xEA)):  # LDA #EOI|timeout; NOP
        tb.write_u8(status_addr + i, byte)
    cache = tb.syms["legal_input_cache"]
    tb.write_bank_u8(CX16_BANK_LEGAL, cache, 0xA5)
    tb.press("1")
    tb.assert_line("legal_read_fault", tb.screen_has("Document read failed"), "READST $42 did not abort the page")
    tb.assert_line("legal_zero_chunk", tb.read_u8(tb.syms["legal_chunk_count"]) == 0,
                   "failed CHRIN was committed")
    tb.assert_line("legal_zero_copy", tb.read_bank_u8(CX16_BANK_LEGAL, cache) == 0xA5,
                   "empty chunk copied a garbage byte")
    tb.press(" ")
    for i, byte in enumerate(status_call):
        tb.write_u8(status_addr + i, byte)
    tb.press("1")
    tb.assert_line("legal_notice", tb.screen_has("MORIA8 LICENSE NOTICE"), "existing LICENSE not shown")
    tb.press("R")
    tb.assert_line("legal_restart", tb.screen_has("MORIA8 LICENSE NOTICE"), "notice did not restart")
    tb.press("Q")
    tb.press("2")
    tb.assert_line("legal_offer", tb.screen_has("MORIA8 SOURCE OFFER"), "existing source offer not shown")
    tb.press("Q")
    tb.press("3")
    tb.assert_line("legal_sysinfo_menu", tb.screen_has("Moria 8 - System Info") and tb.screen_has("Turn 0  Town"), "key 3 did not open System Info")
    tb.press("Q")
    tb.assert_line("legal_sysinfo_menu_back", tb.screen_has("1 License"), "System Info did not return to legal menu")
    tb.press("Q")
    tb.assert_line("legal_help_return", tb.screen_has("Command Reference"), "Help owner was not restored")
    after = bytes(tb.read_u8(tb.syms["player_data"] + i) for i in range(64))
    tb.assert_line("legal_player_preserved", after == before, "legal viewer changed player state")
    tb.press(" ")
    tb.assert_line(
        "help_page3_legend",
        tb.screen_has("Map Terrain") and tb.screen_has("Items & Monsters") and tb.screen_has("a-z/A-Z Monsters"),
        "Help Page 3 legend did not render expected sections/alignment",
    )
    tb.press("Q")
    tb.assert_line("help_close", tb.in_town(), "help did not return to the town view")
    check_run_cancel_flush(tb)
    tb.press("V")
    tb.assert_line("gameplay_sysinfo", tb.screen_has("Moria 8 - System Info") and tb.screen_has("RNG:"),
                   "V did not open gameplay System Info")
    tb.press("Q")
    tb.assert_line("gameplay_sysinfo_close", tb.in_town(), "System Info did not return to the town view")

    # Exercise evicted OVL.HELP item_drop ('d' -> '?' selector -> 'a') and door_try_open/close
    # (including tramp_door_pick_roll -> OVL.CHEST -> OVL.HELP restoration).
    slot0_before = tb.read_u8(tb.syms["inv_item_id"])
    tb.press("D")
    tb.assert_line("drop_prompt", tb.screen_has("Drop which item"), "'d' did not open drop prompt")
    tb.shift("/")
    tb.assert_line("drop_selector", tb.screen_has("Inventory"), "'?' from drop did not open inventory")
    tb.press("A")
    tb.drain_more()
    tb.assert_line(
        "drop_done",
        tb.screen_has("You drop") and tb.read_u8(tb.syms["inv_item_id"]) == 0xFF,
        f"slot0={tb.read_u8(tb.syms['inv_item_id']):#04x}",
    )
    tb.assert_line(
        "drop_ovl_help",
        tb.read_u8(tb.syms["current_overlay"]) == 5,
        f"current_overlay={tb.read_u8(tb.syms['current_overlay'])}",
    )
    tb.press("G")
    tb.drain_more()
    tb.assert_line(
        "drop_reclaimed",
        tb.read_u8(tb.syms["inv_item_id"]) == slot0_before,
        f"slot0={tb.read_u8(tb.syms['inv_item_id']):#04x} expected={slot0_before:#04x}",
    )

    px, py = tb.read_u8(tb.syms["zp_player_x"]), tb.read_u8(tb.syms["zp_player_y"])
    adj = next(
        ((nx, ny, dk) for nx, ny, dk in (
            (px + 1, py, "L"),
            (px - 1, py, "H"),
            (px, py + 1, "J"),
            (px, py - 1, "K"),
        ) if (tb.map_read(nx, ny) & 0xF1) == 0),
        None,
    )
    tb.assert_line("door_adj_tile", adj is not None, "no free adjacent tile for locked-door check")
    if adj is not None:
        dx, dy, dkey = adj
        orig_tile = tb.map_read(dx, dy)
        zp_lvl = tb.syms["zp_player_lvl"]
        zp_dex = tb.syms["zp_player_dex"]
        pl_dex_cur = tb.syms["player_data"] + 30  # PL_DEX_CUR (read by chest_disarm_dex_adj)
        saved_lvl = tb.read_u8(zp_lvl)
        saved_dex = tb.read_u8(zp_dex)
        saved_pl_dex = tb.read_u8(pl_dex_cur)
        tb.write_u8(zp_lvl, 40)
        tb.write_u8(zp_dex, 118)
        tb.write_u8(pl_dex_cur, 118)
        tb.map_write(dx, dy, 0x80)  # TILE_DOOR_CLOSED
        tb.write_u8(tb.syms["door_state_x"], dx)
        tb.write_u8(tb.syms["door_state_y"], dy)
        tb.write_u8(tb.syms["door_state_val"], 1)  # locked (difficulty 1; disarm=127 -> 100% pick)
        tb.write_u8(tb.syms["door_state_count"], 1)
        tb.press("O")
        tb.press(dkey)
        tb.drain_more()
        tb.assert_line(
            "locked_door_picked_open",
            (tb.map_read(dx, dy) & 0xF0) == 0x70 and tb.read_u8(tb.syms["door_state_count"]) == 0,
            f"tile={tb.map_read(dx, dy):#04x} count={tb.read_u8(tb.syms['door_state_count'])}",
        )
        tb.assert_line(
            "door_pick_restored_ovl_help",
            tb.read_u8(tb.syms["current_overlay"]) == 5,
            f"current_overlay={tb.read_u8(tb.syms['current_overlay'])} after tramp_door_pick_roll",
        )
        tb.press("C")
        tb.press(dkey)
        tb.drain_more()
        tb.assert_line(
            "door_closed_again",
            (tb.map_read(dx, dy) & 0xF0) == 0x80 and tb.read_u8(tb.syms["current_overlay"]) == 5,
            f"tile={tb.map_read(dx, dy):#04x} ovl={tb.read_u8(tb.syms['current_overlay'])}",
        )
        tb.map_write(dx, dy, orig_tile)
        tb.write_u8(zp_lvl, saved_lvl)
        tb.write_u8(zp_dex, saved_dex)
        tb.write_u8(pl_dex_cur, saved_pl_dex)

    tb.dump("after_help")
    tb.log("SCENARIO DONE")


def scenario_wizard_flow(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_HOLY_BOOK_OF_PRAYERS_BEGINNERS_HANDBOOK)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    tb.press("I")
    tb.assert_line("inventory_open", tb.screen_has("Inventory"), "inventory screen did not render")
    tb.assert_line(
        "gain_in_inventory",
        tb.screen_has("Beginners Handbook"),
        "generated item not in inventory",
    )
    tb.press(" ")
    tb.assert_line("wizard_menu2", tb.wizard_menu_open(), "wizard menu did not reopen")
    tb.press("X")
    tb.drain_more()
    tb.assert_line(
        "gain_level_msg",
        tb.screen_has("Welcome to level"),
        "gain level printed garbage instead of the level-up message",
    )
    tb.assert_line("gain_level_lv", tb.screen_has("LV:2"), "status line did not advance to LV:2")
    # Exercise OVL.HOME (STORE_HOME = 7) and OVL.TOWN (General Store = 0) via tramp_store_enter.
    for store_idx, expect_text, label, roundtrip_home in (
        (7, "D)ep R)et Q)uit", "home_overlay", True),
        (0, "General Store", "town_store", False),
    ):
        sx = tb.read_u8(tb.syms["store_door_x"] + store_idx)
        sy = tb.read_u8(tb.syms["store_door_y"] + store_idx)
        step = next(
            ((nx, ny, key) for nx, ny, key in (
                (sx - 1, sy, "L"),
                (sx + 1, sy, "H"),
                (sx, sy - 1, "J"),
                (sx, sy + 1, "K"),
            ) if (tb.map_read(nx, ny) & 0xF1) == 0),
            None,
        )
        tb.assert_line(f"{label}_approach", step is not None, f"no free tile beside ({sx},{sy})")
        if step is not None:
            tb.write_u8(tb.syms["zp_player_x"], step[0])
            tb.write_u8(tb.syms["zp_player_y"], step[1])
            tb.press(step[2])
            tb.drain_more()
            tb.assert_line(f"{label}_entered", tb.screen_has(expect_text), f"missing {expect_text!r}")
            if roundtrip_home:
                inv_keys = (
                    "inv_item_id", "inv_qty", "inv_p1", "inv_to_hit",
                    "inv_to_dam", "inv_to_ac", "inv_flags", "inv_ego",
                )
                saved_inv = {
                    k: [tb.read_u8(tb.syms[k] + s) for s in range(22)]
                    for k in inv_keys
                }
                for s in range(22):
                    for k in inv_keys:
                        val = 1 if k == "inv_qty" else saved_inv[k][0]
                        tb.write_u8(tb.syms[k] + s, val)
                tb.press("D")
                tb.assert_line(
                    "home_deposit_22_row1_a",
                    "a) " in tb.rowtext(1),
                    f"22-item Home deposit missing a) on row 1: {tb.rowtext(1)!r}",
                )
                tb.assert_line(
                    "home_deposit_22_row22_v_wt",
                    "v) " in tb.rowtext(22) and "lb" in tb.rowtext(22),
                    f"22-item Home deposit missing v)/weight on row 22: {tb.rowtext(22)!r}",
                )
                tb.assert_line(
                    "home_deposit_22_row23_prompt",
                    "Which item?" in tb.rowtext(23) and "v)" not in tb.rowtext(23),
                    f"22-item Home deposit prompt collided on row 23: {tb.rowtext(23)!r}",
                )
                tb.press("Q")
                for s in range(22):
                    for k in inv_keys:
                        tb.write_u8(tb.syms[k] + s, saved_inv[k][s])
                row3_empty = tb.rowtext(3).strip()
                tb.press("D")
                tb.press("A")
                tb.drain_more()
                tb.assert_line("home_deposit", "a) " in tb.rowtext(3), f"deposited item missing from Home: {tb.rowtext(3)!r}")
                tb.press("R")
                tb.press("A")
                tb.drain_more()
                tb.assert_line("home_retrieve", tb.rowtext(3).strip() == row3_empty, f"retrieved item stayed in Home: {tb.rowtext(3)!r}")
            tb.press("Q")
            tb.drain_more()
            tb.assert_line(f"{label}_exited", tb.in_town(), f"did not return to town from {label}")
    tb.dump("after_wizard")
    tb.log("SCENARIO DONE")


def scenario_wizard_summon_town(tb: X16Bench) -> None:
    tb.chargen("A")
    mt = tb.syms["monster_table"]
    crd = tb.syms["cr_display"]
    crnh = tb.syms["cr_name_hi"]
    px_addr = tb.syms["zp_player_x"]
    py_addr = tb.syms["zp_player_y"]
    before = {i for i in range(32) if tb.read_u8(mt + i * 12 + 2) != 0xFF}
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press("S")
    tb.drain_more()
    px = tb.read_u8(px_addr)
    py = tb.read_u8(py_addr)
    found = False
    new_type = 0xFF
    adjacent = False
    for i in range(48):
        ty = tb.read_u8(mt + i * 12 + 2)
        if ty != 0xFF and i not in before:
            found = True
            new_type = ty
            mx = tb.read_u8(mt + i * 12)
            my = tb.read_u8(mt + i * 12 + 1)
            if abs(mx - px) <= 1 and abs(my - py) <= 1:
                adjacent = True
    tb.assert_line("summon_spawned", found, "no new live monster slot after summon")
    # The catalog build keeps 32 dungeon rows, so the town roster is rows 32-39
    # (core/6502/monster.s TOWN_CREATURE_BASE).
    tb.assert_line("summon_town_roster", 32 <= new_type <= 39, f"summoned type {new_type} outside town roster")
    tb.assert_line(
        "summon_glyph",
        new_type != 0xFF and tb.read_u8(crd + new_type) != 0,
        "summoned creature has zero glyph (renders '@')",
    )
    tb.assert_line(
        "summon_name",
        new_type != 0xFF and tb.read_u8(crnh + new_type) != 0,
        "summoned creature has null name pointer (shows '?')",
    )
    tb.assert_line("summon_adjacent", adjacent, "summoned monster not adjacent")
    tb.dump("after_summon")
    tb.log("SCENARIO DONE")


CATALOG_DIR = ROOT / "platforms" / "shared" / "catalog"


def _catalog_const(name: str) -> int:
    """A .const from the generated monster catalog (platforms/shared/catalog)."""
    for line in (CATALOG_DIR / "catalog_index.s").read_text().splitlines():
        if line.startswith(f".const {name} = "):
            return int(line.split("=")[1])
    raise KeyError(name)


def _catalog_name(cid: int) -> list[int]:
    """Catalog creature ``cid``'s name in screen codes, from the generated names' comments."""
    for line in (CATALOG_DIR / "catalog_names.s").read_text().splitlines():
        if line.startswith(f"catn_{cid}:"):
            return [ord(ch) - 0x60 if "a" <= ch <= "z" else ord(ch) for ch in line.split("// ", 1)[1].rstrip()]
    raise KeyError(cid)


def _catalog_bytes(filename: str, label: str) -> list[int]:
    """The .byte values after a label in a generated catalog file, to the next label."""
    out: list[int] = []
    found = False
    for line in (CATALOG_DIR / filename).read_text().splitlines():
        text = line.split("//")[0].strip()
        if not found:
            if not text.startswith(f"{label}:"):
                continue
            found = True
            text = text[len(label) + 1:].strip()
        elif not text.startswith(".byte"):
            break
        if text:
            out += [int(v.strip().lstrip("$"), 16) for v in text[5:].split(",")]
    if not found:
        raise KeyError(label)
    return out


def _catalog_ext_rows() -> list[list[int]]:
    """Return 279 x 8 B row-major Phase 5 extended catalog rows from catalog_ext_fields.s."""
    cols = [
        _catalog_bytes("catalog_ext_fields.s", lbl)
        for lbl in (
            "cat_atk2_type",
            "cat_atk2_dice",
            "cat_atk2_sides",
            "cat_atk3_type",
            "cat_atk3_dice",
            "cat_atk3_sides",
            "cat_spell_flags2",
            "cat_cdefense",
        )
    ]
    return [[col[i] for col in cols] for i in range(279)]


def _clear_monsters(tb: X16Bench) -> None:
    """Remove every live monster, so the view only changes when it scrolls."""
    mt = tb.syms["monster_table"]
    for i in range(48):
        b = mt + i * 12
        if tb.read_u8(b + 2) != 0xFF:
            x, y = tb.read_u8(b + 0), tb.read_u8(b + 1)
            tb.map_write(x, y, tb.map_read(x, y) & 0xFE)
            tb.write_u8(b + 2, 0xFF)
    tb.write_u8(tb.syms["zp_mon_count"], 0)


def _descend_to_dl1(tb: X16Bench) -> bool:
    dlvl_addr = tb.syms["zp_player_dlvl"]
    for _ in range(10):
        tb.press("L")
        tb.drain_more()
        tb.shift(".")
        tb.drain_more()
        if tb.read_u8(dlvl_addr) == 1:
            return True
    return False


def scenario_balrog_victory(tb: X16Bench) -> None:
    tb.chargen("A")
    descended = _descend_to_dl1(tb)
    tb.assert_line("descended", descended, "zp_player_dlvl never reached 1")
    dlvl_addr = tb.syms["zp_player_dlvl"]
    busy_addr = tb.syms["generation_busy_active_api"]
    settled = tb.read_u8(dlvl_addr) == 1 and tb.read_u8(busy_addr) == 0 and not tb.screen_has("GENERATING")
    tb.assert_line("gen_settled", settled, f"dlvl={tb.read_u8(dlvl_addr)} busy={tb.read_u8(busy_addr)}")

    mt = tb.syms["monster_table"]
    px_addr = tb.syms["zp_player_x"]
    py_addr = tb.syms["zp_player_y"]
    gf_addr = tb.syms["zp_game_flags"]
    pd = tb.syms["player_data"]
    cr_lvl = tb.syms["cr_level"]

    slot = -1
    base = 0
    for i in range(48):
        b = mt + i * 12
        if tb.read_u8(b + 2) != 0xFF:
            slot = i
            base = b
            break
    tb.assert_line("monster_found", slot >= 0, "no live monster on DL:1")

    px0 = tb.read_u8(px_addr)
    py0 = tb.read_u8(py_addr)
    mx, my = px0 + 1, py0
    for cx, cy in ((px0 + 1, py0), (px0 - 1, py0), (px0, py0 + 1), (px0, py0 - 1)):
        if (tb.map_read(cx, cy) & 0xF0) == 0:
            mx, my = cx, cy
            break
    tb.write_u8(base + 0, mx)
    tb.write_u8(base + 1, my)
    tb.map_write(mx, my, tb.map_read(mx, my) | 0x01)
    tb.assert_line("flag_set", (tb.map_read(mx, my) & 0x01) == 1, f"map byte={tb.map_read(mx, my):#x}")

    if "cat_slot_id_lo" in tb.syms:
        # Monster catalog: the monster's species slot becomes the Balrog's.
        btype = tb.read_u8(base + 2)
        balrog_id = _catalog_const("CATALOG_BALROG_ID")
        tb.write_u8(tb.syms["cat_slot_id_lo"] + btype, balrog_id & 0xFF)
        tb.write_u8(tb.syms["cat_slot_id_hi"] + btype, balrog_id >> 8)
    else:
        btype = 56
        tb.write_u8(base + 2, btype)
        tb.write_u8(cr_lvl + btype, 100)
    tb.write_u8(base + 3, 1)
    tb.write_u8(base + 4, 0)
    tb.write_u8(base + 8, 0xFF)
    tb.write_u8(pd + 40, 127)
    tb.assert_line("poke_landed", tb.read_u8(base + 2) == btype, f"readback={tb.read_u8(base + 2)}")

    def dirkey(dx: int, dy: int) -> str:
        if dx > 0 and dy > 0:
            return "n"
        if dx > 0 and dy < 0:
            return "u"
        if dx < 0 and dy > 0:
            return "b"
        if dx < 0 and dy < 0:
            return "y"
        if dx > 0:
            return "l"
        if dx < 0:
            return "h"
        if dy > 0:
            return "j"
        return "k"

    def find_balrog() -> int | None:
        for i in range(48):
            b = mt + i * 12
            if tb.read_u8(b + 2) == btype:
                return b
        return None

    def place_adjacent(b: int) -> tuple[int, int] | None:
        px = tb.read_u8(px_addr)
        py = tb.read_u8(py_addr)
        for cx, cy in (
            (px + 1, py),
            (px - 1, py),
            (px, py + 1),
            (px, py - 1),
            (px + 1, py + 1),
            (px - 1, py - 1),
            (px + 1, py - 1),
            (px - 1, py + 1),
        ):
            if (tb.map_read(cx, cy) & 0xF0) == 0:
                ox = tb.read_u8(b + 0)
                oy = tb.read_u8(b + 1)
                tb.map_write(ox, oy, tb.map_read(ox, oy) & 0xFE)
                tb.write_u8(b + 0, cx)
                tb.write_u8(b + 1, cy)
                tb.map_write(cx, cy, tb.map_read(cx, cy) | 0x01)
                return cx, cy
        return None

    dead = False
    for _ in range(24):
        tb.drain_more()
        b = find_balrog()
        if b is None:
            dead = (tb.read_u8(gf_addr) & 0x04) == 0x04
            break
        base = b
        px = tb.read_u8(px_addr)
        py = tb.read_u8(py_addr)
        bx = tb.read_u8(b + 0)
        by = tb.read_u8(b + 1)
        if abs(px - bx) > 1 or abs(py - by) > 1:
            placed = place_adjacent(b)
            if placed is None:
                break
            bx, by = placed
        tb.press(dirkey(bx - px, by - py))
        tb.drain_more()
        if tb.read_u8(b + 2) == 0xFF or (tb.read_u8(gf_addr) & 0x04) == 0x04:
            dead = True
            break

    tb.assert_line("balrog_killed", dead, f"type={tb.read_u8(base + 2)} hp={tb.read_u8(base + 3)}")
    tb.assert_line(
        "winner_flag",
        (tb.read_u8(gf_addr) & 0x04) == 0x04,
        "GAME_FLAG_WINNER not set after Balrog kill",
    )
    tb.drain_more()
    tb.shift("S")
    blocked = tb.screen_has("Winner: Shift+Q") or (
        not tb.screen_has("Select Slot") and tb.screen_has("DL:1")
    )
    tb.assert_line("save_blocked", blocked, "save flow proceeded or game lost")
    tb.dump("after_balrog")
    tb.log("SCENARIO DONE")


def scenario_quaff_p3(tb: X16Bench) -> None:
    tb.chargen("A")
    pd = tb.syms["player_data"]
    hp_lo = tb.syms["zp_player_hp_lo"]
    poison = tb.syms["zp_eff_poison"]
    tb.write_u8(pd + 24, 14)   # PL_DEX_BASE
    tb.write_u8(pd + 30, 14)   # PL_DEX_CUR
    tb.write_u8(pd + 26, 13)   # PL_CHR_BASE
    tb.write_u8(pd + 32, 13)   # PL_CHR_CUR
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_POTION_OF_GAIN_DEXTERITY)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    tb.press("q")
    tb.assert_line("quaff_prompt", tb.screen_has("Quaff which potion"), "quaff prompt did not open")
    tb.press("a")
    tb.assert_line(
        "quaff_gain_dex",
        tb.screen_has("more limber!") and tb.read_u8(pd + 30) == 15,
        f"Gain Dexterity failed: dex={tb.read_u8(pd + 30)}",
    )
    tb.drain_more()

    _inv_seed(tb, 0, [ITEM_SLOT_POTION_OF_CHARISMA, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CHARISMA])
    tb.press("q")
    tb.assert_line("quaff_chr_prompt", tb.screen_has("Quaff which potion"), "charisma quaff prompt missing")
    tb.press("a")
    tb.assert_line(
        "quaff_gain_chr",
        tb.screen_has("ain't you cute!") and tb.read_u8(pd + 32) == 14,
        f"Charisma potion failed: chr={tb.read_u8(pd + 32)}",
    )
    tb.drain_more()

    tb.write_u8(hp_lo, 1)
    tb.write_u8(pd + 33, 1)
    tb.write_u8(poison, 5)
    _inv_seed(tb, 0, [ITEM_SLOT_POTION_OF_CURE_CRITICAL_WOUNDS, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CURE_CRITICAL_WOUNDS])
    tb.press("q")
    tb.assert_line("quaff_ccw_prompt", tb.screen_has("Quaff which potion"), "ccw quaff prompt missing")
    tb.press("a")
    tb.assert_line(
        "quaff_ccw",
        tb.read_u8(hp_lo) > 1 and tb.read_u8(poison) == 0,
        f"Cure Critical Wounds failed: hp={tb.read_u8(hp_lo)} poison={tb.read_u8(poison)}",
    )
    tb.drain_more()

    tb.write_u8(poison, 5)
    _inv_seed(tb, 0, [ITEM_SLOT_POTION_OF_NEUTRALIZE_POISON, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_NEUTRALIZE_POISON])
    tb.press("q")
    tb.assert_line("quaff_neut_prompt", tb.screen_has("Quaff which potion"), "neutralize quaff prompt missing")
    tb.press("a")
    tb.assert_line(
        "quaff_neutralize",
        tb.screen_has("You feel better.") and tb.read_u8(poison) == 0,
        f"Neutralize Poison failed: poison={tb.read_u8(poison)}",
    )
    tb.log("SCENARIO DONE")


def scenario_scroll_objdet(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_SCROLL_OF_OBJECT_DETECTION)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    tb.press("r")
    tb.assert_line("read_prompt", tb.screen_has("Read which scroll"), "read prompt did not open")
    tb.press("a")
    tb.assert_line("od_msg", tb.screen_has("sense treasure"), "object detection message missing")
    tb.assert_line("od_not_dead", not tb.screen_has("slain"), "object detection slew the player")
    tb.drain_more()
    tb.assert_line(
        "od_no_stray",
        not tb.screen_has("tasted terrible"),
        "stray poison message after object detection",
    )
    tb.log("SCENARIO DONE")


def scenario_scroll_map(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_SCROLL_OF_MAGIC_MAPPING)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    tb.press("r")
    tb.assert_line("read_prompt", tb.screen_has("Read which scroll"), "read prompt did not open")
    tb.press("a")
    tb.assert_line("map_msg", tb.screen_has("map grow clearer"), "magic mapping message missing")
    tb.assert_line("map_not_dead", not tb.screen_has("slain"), "magic mapping slew the player")
    tb.log("SCENARIO DONE")


def scenario_scroll_rune(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_SCROLL_OF_RUNE_OF_PROTECTION)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    tb.press("r")
    tb.assert_line("read_prompt", tb.screen_has("Read which scroll"), "read prompt did not open")
    tb.press("a")
    tb.assert_line("no_balrog", not tb.screen_has("Balrog"), "Balrog appeared after rune scroll")
    tb.assert_line("rune_msg", tb.screen_has("strange rune"), "rune effect message missing")
    tb.assert_line(
        "rune_glyph",
        tb.read_u8(tb.syms["glyph_active"]) == 1,
        "rune of protection did not create its glyph",
    )
    tb.dump("after_rune")
    tb.log("SCENARIO DONE")


def scenario_scroll_teleport_level(tb: X16Bench) -> None:
    """Teleport Level abandons the read flow's frames before generating the
    new level: back to the main loop's own stack level (main_loop_sp), not
    $FF, so the command prompt keeps its stack level (2026-11-06: the build
    queue's stack findings, $FB against $ED after the scroll)."""
    tb.chargen("A")
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_SCROLL_OF_TELEPORT_LEVEL)
    tb.assert_line("wizard_gain", tb.screen_has("OK"), "item generation did not report OK")
    sp_addr = tb.syms["main_loop_sp"]
    tb.press("L")                    # a main-loop pass at the command level
    tb.drain_more()
    before = tb.read_u8(sp_addr)
    tb.press("r")
    tb.assert_line("read_prompt", tb.screen_has("Read which scroll"), "read prompt did not open")
    tb.press("a")
    tb.drain_more()
    tb.assert_line("teleported", tb.read_u8(tb.syms["zp_player_dlvl"]) == 1, "the scroll did not reach DL1 from the town")
    tb.press("L")
    tb.drain_more()
    after = tb.read_u8(sp_addr)
    tb.assert_line("loop_sp_kept", after == before, f"main loop SP ${after:02X} after the scroll, ${before:02X} before")
    tb.log("SCENARIO DONE")


def scenario_dungeon_descend(tb: X16Bench) -> None:
    tb.chargen("A")
    descended = _descend_to_dl1(tb)
    tb.assert_line("descended", descended, "status does not show DL:1")
    tb.assert_line("dungeon_render", not tb.in_town(), "town map still visible after descent")
    tb.press("L")
    tb.drain_more()
    tb.press("L")
    tb.drain_more()
    tb.assert_line("move_ok", tb.screen_has("DL:1"), "dungeon view lost after movement")
    tb.dump("after_descend")
    tb.log("SCENARIO DONE")


# A stub's code and data in the VERA row staging buffers ($0700-$07FF), idle
# while the game waits for a key (KEY_EVENT_STUB).
STUB_BASE = 0x0700
STUB_DATA = 0x0730
STUB_COUNT = 0x07F8
MAX_SIGHT = 20          # VMS max_sight (core/6502/monster_catalog.s CAT_MAX_SIGHT)
GEN_RESERVE_FROM = 42   # MAX_MONSTERS (48) - CAT_GEN_RESERVE (6): no wanderer from here


def _run_stub(tb: X16Bench, code: list[int]) -> None:
    assert STUB_BASE + len(code) <= STUB_DATA
    for i, op in enumerate(code):
        tb.write_u8(STUB_BASE + i, op)
    tb.run_addr(STUB_BASE)


def _abs(op: int, addr: int) -> list[int]:
    return [op, addr & 0xFF, addr >> 8]


def _live_monsters(tb: X16Bench) -> dict[int, tuple[int, int, int, int, int]]:
    """Slot -> (type, x, y, flags, sleep) for every live monster."""
    mt = tb.syms["monster_table"]
    out = {}
    for i in range(48):
        b = mt + i * 12
        t = tb.read_u8(b + 2)
        if t != 0xFF:
            out[i] = (t, tb.read_u8(b), tb.read_u8(b + 1), tb.read_u8(b + 5), tb.read_u8(b + 7))
    return out


def _check_new_wanderer(tb: X16Bench, tag: str, before: dict, type_ok) -> None:
    """One new monster: beyond max_sight (Chebyshev), awake, of the level's mix."""
    after = _live_monsters(tb)
    new = [after[i] for i in after if i not in before]
    tb.assert_line(f"{tag}_one_new", len(new) == 1, f"new monsters {new}")
    if len(new) != 1:
        return
    t, x, y, flags, sleep = new[0]
    px = tb.read_u8(tb.syms["zp_player_x"])
    py = tb.read_u8(tb.syms["zp_player_y"])
    dist = max(abs(x - px), abs(y - py))
    tb.assert_line(f"{tag}_beyond_sight", dist > MAX_SIGHT, f"at ({x},{y}), player ({px},{py}): {dist}")
    tb.assert_line(f"{tag}_awake", flags & 0x01 == 1 and sleep == 0, f"flags {flags:02X} sleep {sleep}")
    tb.assert_line(f"{tag}_type", type_ok(t), f"type {t}")


def _check_wanderers(tb: X16Bench, tag: str, type_ok, clear: bool = False) -> None:
    """VMS moria.inc alloc_monster(floor_set, 1, max_sight, false): one awake
    monster beyond sight, none once the table is down to its reserve rows.
    clear: empty the table first (a deep level is generated full to them)."""
    count = tb.syms["zp_mon_count"]
    if clear:
        _run_stub(tb, _abs(0x20, tb.syms["monster_init_table"]) + [0x60])
    before = _live_monsters(tb)
    n0 = tb.read_u8(count)
    _run_stub(tb, _abs(0x20, tb.syms["catalog_place_wanderer"]) + [0x60])
    tb.assert_line(f"{tag}_count", tb.read_u8(count) == n0 + 1, f"zp_mon_count {n0} -> {tb.read_u8(count)}")
    _check_new_wanderer(tb, tag, before, type_ok)
    before = _live_monsters(tb)
    n1 = tb.read_u8(count)
    tb.write_u8(count, GEN_RESERVE_FROM)
    _run_stub(tb, _abs(0x20, tb.syms["catalog_place_wanderer"]) + [0x60])
    kept = tb.read_u8(count) == GEN_RESERVE_FROM and _live_monsters(tb) == before
    tb.write_u8(count, n1)
    tb.assert_line(f"{tag}_reserve_kept", kept, "a wanderer took a breeder/summon row")


def _check_turn_wanderer(tb: X16Bench) -> None:
    """turn_post_action rolls 1 in 160 for a wanderer (VMS max_malloc_chance):
    from an empty table, turns until the first monster appears."""
    _run_stub(tb, _abs(0x20, tb.syms["monster_init_table"]) + [0x60])
    count = tb.syms["zp_mon_count"]
    lo, hi = STUB_COUNT, STUB_COUNT + 1
    code = [0xA9, 0x00] + _abs(0x8D, lo) + _abs(0x8D, hi)
    loop = len(code)
    code += _abs(0x20, tb.syms["turn_post_action"]) + _abs(0xAD, count)
    code += [0xD0, 0x00]                # bne done (patched below)
    bne_done = len(code) - 1
    code += _abs(0xEE, lo) + [0xD0, (loop - (len(code) + 5)) & 0xFF]
    code += _abs(0xEE, hi) + _abs(0xAD, hi) + [0xC9, 0x08]    # at most 2,048 turns
    code += [0xD0, (loop - (len(code) + 2)) & 0xFF]
    code[bne_done] = len(code) - (bne_done + 1)
    code += [0x60]
    _run_stub(tb, code)
    turns = tb.read_u8(lo) + 256 * tb.read_u8(hi) + 1
    tb.assert_line("turn_wanderer", tb.read_u8(count) == 1, f"{tb.read_u8(count)} monsters after {turns} turns")
    _check_new_wanderer(tb, "turn_wanderer", {}, lambda t: t < 32)


def _pick_fields(tb: X16Bench, picker: str, field: str, n: int = 200) -> list[int]:
    """n production picks through `picker` (A = slot); each slot's `field`."""
    code = [0xA9, 0x00] + _abs(0x8D, STUB_COUNT)
    loop = len(code)
    code += _abs(0x20, tb.syms[picker]) + [0xAA]
    code += _abs(0xBD, tb.syms[field]) + _abs(0xAC, STUB_COUNT) + _abs(0x99, STUB_DATA)
    code += _abs(0xEE, STUB_COUNT) + _abs(0xAD, STUB_COUNT) + [0xC9, n]
    code += [0xD0, (loop - (len(code) + 2)) & 0xFF, 0x60]
    _run_stub(tb, code)
    return [tb.read_u8(STUB_DATA + i) for i in range(n)]


def _check_poly_and_undead_picks(tb: X16Bench, dlvl: int) -> None:
    """VMS spells.inc poly_monster / mass_poly: any level 1-40 whatever the
    depth; misc.inc summon_undead: an undead of any level."""
    got = _pick_fields(tb, "pick_any_creature_type", "cr_level")
    tb.assert_line("poly_any_level", min(got) >= 1 and max(got) <= 40 and max(got) > dlvl + 10,
                   f"levels {min(got)}-{max(got)} at DL{dlvl}")
    flags = _pick_fields(tb, "pick_undead_creature_type", "cr_mflags", 100)
    tb.assert_line("undead_pick_undead", all(f & 0x02 for f in flags), f"mflags {sorted(set(flags))}")
    levels = _pick_fields(tb, "pick_undead_creature_type", "cr_level", 100)
    tb.assert_line("undead_pick_any_level", max(levels) > dlvl + 2, f"undead levels up to {max(levels)} at DL{dlvl}")


def _check_summon_levels(tb: X16Bench, dlvl: int) -> None:
    """VMS misc.inc summon_monster: levels 1 to dlvl + mon$summon_adj (2), no
    out-of-depth roll; 200 picks must reach dlvl + 1..2 and never beyond."""
    n = 200
    got = _pick_fields(tb, "pick_summon_creature_type", "cr_level", n)
    above = sum(1 for lv in got if lv > dlvl)
    tb.assert_line("summon_cap", max(got) <= dlvl + 2, f"levels up to {max(got)} at DL{dlvl}")
    tb.assert_line("summon_adj", above >= 5, f"{above} of {n} above DL{dlvl}")
    tb.assert_line("summon_low", min(got) >= 1, f"levels from {min(got)}")


def scenario_monster_catalog(tb: X16Bench) -> None:
    """DL16 holds VMS's population and level mix, fetched from the catalog."""
    tb.chargen("A")
    # The turn's wanderer in town is a townsperson (rows 32-39).
    _check_wanderers(tb, "town_wanderer", lambda t: 32 <= t <= 39)
    _descend_to_dl1(tb)
    tb.wizard_menu_open()
    tb.press_until("DLVL", "L")
    tb.press("1")
    tb.press("6")
    tb.press("\r")
    tb.drain_more()
    tb.assert_line("cat_dl16", tb.read_u8(tb.syms["zp_player_dlvl"]) == 16, "wizard jump missed DL16")

    levels = _catalog_bytes("catalog_fields.s", "cat_cr_level")
    mt = tb.syms["monster_table"]
    live = [tb.read_u8(mt + i * 12 + 2) for i in range(32)]
    live = [t for t in live if t != 0xFF]
    tb.assert_line("cat_population", len(live) >= 15, f"{len(live)} monsters (VMS 20-27 at DL16)")
    loaded = all(t < 32 and tb.read_u8(tb.syms["cat_slot_id_hi"] + t) != 0xFF for t in live)
    tb.assert_line("cat_slots_loaded", loaded, f"types {sorted(set(live))}")

    fields_ok = names_ok = True
    detail = ""
    ids = set()
    for t in sorted(set(live)):
        cid = tb.read_u8(tb.syms["cat_slot_id_lo"] + t) | (tb.read_u8(tb.syms["cat_slot_id_hi"] + t) << 8)
        ids.add(cid)
        if tb.read_u8(tb.syms["cr_level"] + t) != levels[cid]:
            fields_ok = False
            detail = f"slot {t} id {cid} level {tb.read_u8(tb.syms['cr_level'] + t)} != {levels[cid]}"
        want = _catalog_name(cid) + [0]
        ptr = tb.read_u8(tb.syms["cr_name_lo"] + t) | (tb.read_u8(tb.syms["cr_name_hi"] + t) << 8)
        got = [tb.read_u8(ptr + k) for k in range(len(want))]
        if got != want:
            names_ok = False
            detail = f"slot {t} id {cid} name {got} != {want}"
    tb.assert_line("cat_fields", fields_ok, detail)
    tb.assert_line("cat_names", names_ok, detail)
    low = sum(1 for cid in ids if levels[cid] < 8)
    tb.assert_line("cat_low_levels", low > 0, f"no creature below level 8 among {sorted(ids)}")

    _check_summon_levels(tb, 16)
    _check_poly_and_undead_picks(tb, 16)
    _check_wanderers(tb, "wanderer", lambda t: t < 32, clear=True)
    _check_turn_wanderer(tb)

    # From DL50 an awake Evil Iggy or Balrog joins the level (VMS place_win_monster).
    tb.wizard_menu_open()
    tb.press_until("DLVL", "L")
    tb.press("5")
    tb.press("0")
    tb.press("\r")
    tb.drain_more()
    tb.assert_line("cat_dl50", tb.read_u8(tb.syms["zp_player_dlvl"]) == 50, "wizard jump missed DL50")
    win_ids = {_catalog_const("CATALOG_IGGY_ID"), _catalog_const("CATALOG_BALROG_ID")}
    winners = []
    for i in range(48):
        b = mt + i * 12
        t = tb.read_u8(b + 2)
        if t < 32:
            cid = tb.read_u8(tb.syms["cat_slot_id_lo"] + t) | (tb.read_u8(tb.syms["cat_slot_id_hi"] + t) << 8)
            if cid in win_ids:
                winners.append((tb.read_u8(b + 5) & 0x01, tb.read_u8(b + 7)))
    tb.assert_line("cat_win_creature", len(winners) == 1, f"win creatures {winners}")
    tb.assert_line("cat_win_awake", winners[:1] == [(1, 0)], f"flags/sleep {winners}")
    tb.log("SCENARIO DONE")


def scenario_acid_armour(tb: X16Bench) -> None:
    """A monster's acid damages worn armour and recalculates AC through the
    items overlay; play goes on where it was (MON-015; X16 M7 queue,
    2026-11-02: a direct call ran the wrong overlay and dropped the player
    into the town at (31, 18))."""
    tb.chargen("A")
    _descend_to_dl1(tb)
    mt = tb.syms["monster_table"]
    px, py = tb.read_u8(tb.syms["zp_player_x"]), tb.read_u8(tb.syms["zp_player_y"])
    body = tb.syms["inv_to_ac"] + 23                     # EQUIP_BODY (Soft Leather Armor [4])
    cloak = tb.syms["inv_to_ac"] + EQUIP_CLOAK           # EQUIP_CLOAK (Cloak [1])
    to_ac_b0 = tb.read_u8(body)
    to_ac_c0 = tb.read_u8(cloak)
    ac0 = tb.read_u8(tb.syms["zp_player_ac"])
    base = next(mt + i * 12 for i in range(32) if tb.read_u8(mt + i * 12 + 2) != 0xFF)
    kind = tb.read_u8(base + 2)
    spot = next(((x, y) for x, y in ((px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1))
                 if (tb.map_read(x, y) & 0xF1) == 0), None)
    tb.assert_line("acid_spot", spot is not None, "no free square next to the player")
    ox, oy = tb.read_u8(base), tb.read_u8(base + 1)
    tb.map_write(ox, oy, tb.map_read(ox, oy) & 0xFE)
    tb.write_u8(base, spot[0])
    tb.write_u8(base + 1, spot[1])
    tb.map_write(spot[0], spot[1], tb.map_read(spot[0], spot[1]) | 0x01)
    tb.write_u8(base + 3, 200)                           # HP: it outlasts the test
    tb.write_u8(base + 4, 0)
    tb.write_u8(base + 5, 0x01)                          # MF_AWAKE
    tb.write_u8(base + 7, 0)
    for field, value in (("cr_atk0_type", 6), ("cr_atk0_dice", 1), ("cr_atk0_sides", 2),   # ATK_ACID 1d2
                         ("cr_atk1_type", 0), ("cr_spell_chance", 0), ("cr_speed", 1),
                         ("cr_level", 40)):                                        # its blows land
        tb.write_u8(tb.syms[field] + kind, value)
    tb.write_u8(tb.syms["player_data"] + 40, 127)
    for _ in range(40):
        tb.press("s")
        tb.drain_more()
        if tb.read_u8(body) != to_ac_b0 or tb.read_u8(cloak) != to_ac_c0:
            break
    drop = ((to_ac_b0 - tb.read_u8(body)) & 0xFF) + ((to_ac_c0 - tb.read_u8(cloak)) & 0xFF)
    tb.assert_line("acid_damaged", 1 <= drop <= 3, f"to-AC drop={drop}")
    tb.assert_line("acid_ac_recalc", tb.read_u8(tb.syms["zp_player_ac"]) == (ac0 - drop) & 0xFF,
                   f"AC {ac0} -> {tb.read_u8(tb.syms['zp_player_ac'])} after to-AC -{drop}")
    here = (tb.read_u8(tb.syms["zp_player_x"]), tb.read_u8(tb.syms["zp_player_y"]))
    tb.assert_line("acid_in_place", here == (px, py) and tb.read_u8(tb.syms["zp_player_dlvl"]) == 1,
                   f"player at {here} DL {tb.read_u8(tb.syms['zp_player_dlvl'])}, was {(px, py)} DL 1")
    tb.log("SCENARIO DONE")


def scenario_deep_objdet(tb: X16Bench) -> None:
    tb.chargen("A")
    _descend_to_dl1(tb)
    tb.wizard_menu_open()
    tb.press_until("DLVL", "L")
    tb.press("1")
    tb.press("0")
    tb.press("\r")
    tb.drain_more()
    tb.wizard_menu_open()
    tb.press("S")
    tb.drain_more()
    tb.wizard_menu_open()
    tb.press_until("ITEM", "G")
    tb.press_int(ITEM_SCROLL_OF_OBJECT_DETECTION)
    tb.drain_more()
    tb.press("r")
    tb.press("a")
    od_msg = tb.screen_has("sense treasure")
    for _ in range(8):
        if od_msg:
            break
        if tb.screen_has("-more-"):
            tb.press(" ")
            if tb.screen_has("sense treasure"):
                od_msg = True
                break
    tb.assert_line("od_msg", od_msg, "object detection message missing")
    tb.assert_line("od_not_dead", not tb.screen_has("slain"), "object detection slew the player")
    tb.assert_line("od_no_terrible", not tb.screen_has("tasted terrible"), "stray poison message appeared")
    tb.log("SCENARIO DONE")


def scenario_death_flow(tb: X16Bench) -> None:
    tb.chargen("A")
    _descend_to_dl1(tb)
    tb.assert_line("wizard_menu", tb.wizard_menu_open(), "wizard menu did not open")
    tb.press_until("DLVL", "L")
    tb.press("1")
    tb.press("0")
    tb.press("\r")
    tb.drain_more()
    tb.assert_line("wizard_menu2", tb.wizard_menu_open(), "wizard menu did not reopen")
    tb.press("S")
    tb.drain_more()
    # Whether the summoned creature kills a level-1 character in time follows
    # the boot-timing RNG (a 5-byte resident shift failed this, 2026-11-07):
    # 1 HP and poisoned, the next turn's poison damage ends it either way.
    tb.write_u8(tb.syms["zp_player_hp_lo"], 1)
    tb.write_u8(tb.syms["zp_player_hp_hi"], 0)
    tb.write_u8(tb.syms["zp_eff_poison"], 10)
    died = False
    for _ in range(120):
        if tb.screen_has("You have died"):
            died = True
            break
        if tb.screen_has("-more-"):
            tb.press(" ")
        else:
            tb.press("5")
    tb.assert_line("died", died, "death screen did not appear")
    tb.dump("after_death")
    tb.press(" ")
    tb.assert_line("death_restart_title", tb.on_title(), "did not return to title after death screen")
    tb.log("SCENARIO DONE")


def scenario_mage_list(tb: X16Bench) -> None:
    tb.chargen("B")
    tb.press("M")
    tb.assert_line(
        "cast_prompt",
        tb.screen_has("Spell book") or tb.screen_has("Cast"),
        "no cast book prompt",
    )
    tb.press("A")
    tb.assert_line("cast_list", tb.screen_has("Cast which?"), "book selection did not reach the cast list")
    tb.shift("/")
    tb.assert_line("list_title", tb.screen_has("Mage Book"), "mage list title missing")
    tb.assert_line("name_mm", tb.screen_has("Magic Missile"), "Magic Missile missing")
    tb.assert_line("name_dm", tb.screen_has("Detect Monsters"), "Detect Monsters missing/garbled")
    tb.assert_line("name_pd", tb.screen_has("Phase Door"), "Phase Door missing")
    tb.assert_line("no_priest_names", not tb.screen_has("Protect"), "priest name leaked into mage list")
    tb.dump("mage_list")
    tb.log("SCENARIO DONE")


def _finish_save_to_title(tb: X16Bench) -> bool:
    for _ in range(20):
        if tb.on_title():
            return True
        if tb.screen_has("Overwrite?"):
            tb.press("Y")
        elif tb.screen_has("-more-") or tb.screen_has("Game saved") or tb.screen_has("Saved"):
            tb.press(" ")
        else:
            tb.press(" ")
    return tb.on_title()


# Inventory fields of one slot (id, qty, p1, to_hit, to_dam, to_ac, flags,
# ego); the arrays are contiguous with a stride of TOTAL_INV_SLOTS (34).
def _inv_seed(tb: X16Bench, slot: int, fields: list[int]) -> None:
    base = tb.syms["inv_item_id"]
    stride = tb.syms["inv_qty"] - base
    for k, value in enumerate(fields):
        tb.write_u8(base + k * stride + slot, value)


def _inv_field(tb: X16Bench, slot: int, k: int) -> int:
    base = tb.syms["inv_item_id"]
    return tb.read_u8(base + k * (tb.syms["inv_qty"] - base) + slot)


def scenario_mage_identify_selector(tb: X16Bench) -> None:
    tb.chargen("B")
    pd = tb.syms["player_data"]
    tb.write_u8(pd + 19, 40)                          # PL_LEVEL
    tb.write_u8(pd + 28, 25)                          # PL_INT_CUR
    tb.write_u8(pd + 37, 50)                          # PL_MANA
    tb.write_u8(pd + 38, 50)                          # PL_MAX_MANA
    tb.write_u8(pd + 63, tb.read_u8(pd + 63) | 0x10)  # PL_SPELLS_LEARNT_2 |= spell 20 (Identify)
    tb.write_u8(0x31, 50)                             # zp_player_mp
    tb.write_u8(0x32, 50)                             # zp_player_mmp
    tb.write_u8(0x33, 40)                             # zp_player_lvl
    tb.write_u8(0x37, 25)                             # zp_player_int

    empty_slots = [i for i in range(22) if _inv_field(tb, i, 0) == 0xFF]
    tb.assert_line("identify_slots_ready", len(empty_slots) >= 2, "need 2 empty inventory slots")
    book_slot, wand_slot = empty_slots[0], empty_slots[1]
    mage_books = {
        (ITEM_SLOT_SPELLBOOK_BEGINNERS_MAGICK, ITEM_PAGE_SPELLBOOK_BEGINNERS_MAGICK),
        (ITEM_SLOT_SPELLBOOK_MAGICK_I, ITEM_PAGE_SPELLBOOK_MAGICK_I),
        (ITEM_SLOT_SPELLBOOK_MAGICK_II, ITEM_PAGE_SPELLBOOK_MAGICK_II),
        (ITEM_SLOT_SPELLBOOK_THE_MAGES_GUIDE_TO_POWER, ITEM_PAGE_SPELLBOOK_THE_MAGES_GUIDE_TO_POWER),
    }
    book_idx = sum(
        1
        for i in range(book_slot)
        if (_inv_field(tb, i, 0), _inv_field(tb, i, 7) & ITEM_PAGE_BIT) in mage_books
    )
    _inv_seed(tb, book_slot, [ITEM_SLOT_SPELLBOOK_MAGICK_II, 1, 0, 0, 0, 0, 0x02, ITEM_PAGE_SPELLBOOK_MAGICK_II])
    _inv_seed(tb, wand_slot, [ITEM_SLOT_WAND_OF_LIGHTNING, 1, 0, 0, 0, 0, 0x00, ITEM_PAGE_WAND_OF_LIGHTNING])
    wand_idx = sum(1 for i in range(wand_slot) if _inv_field(tb, i, 0) != 0xFF)

    book_key = chr(ord("A") + book_idx)
    wand_key = chr(ord("A") + wand_idx)
    cast_ok = False
    for _ in range(4):
        tb.press("M")
        tb.press(book_key)
        tb.press("A")
        if tb.screen_has("Identify which item"):
            tb.shift("/")
            tb.assert_line(
                "identify_selector_open",
                tb.screen_has("Inventory") and tb.screen_has("Identify which item"),
                "'?' selector from Identify did not render inventory overlay",
            )
            tb.press(wand_key)
            tb.assert_line("identify_message", tb.screen_has("This is"), "Identify did not print result")
            tb.drain_more()
            cast_ok = True
            break
        tb.drain_more()
    tb.assert_line("identify_cast_ok", cast_ok, "Identify spell never succeeded")
    tb.assert_line("identify_town_restored", tb.in_town(), "did not return to town after Identify '?'")
    tb.assert_line("identify_flag_set", (_inv_field(tb, wand_slot, 6) & 0x02) != 0, "target item flag not identified")
    tb.log("SCENARIO DONE")


# SHIFT+X (VMS `x`, moria.inc switch_weapon): a cursed primary is refused
# with no turn; uncursed, the swap takes one turn, moves all 8 fields and
# reports both slots.
def scenario_weapon_exchange(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.assert_line(
        "inv_stride_34",
        tb.syms["inv_qty"] - tb.syms["inv_item_id"] == TOTAL_INV_SLOTS,
        f"stride={tb.syms['inv_qty'] - tb.syms['inv_item_id']} != {TOTAL_INV_SLOTS}",
    )
    turn = tb.syms["zp_turn_lo"]
    _inv_seed(tb, 22, [ITEM_SLOT_MACE, 1, 0, 1, 0, 0, 3, ITEM_PAGE_MACE])
    _inv_seed(tb, EQUIP_SECONDARY, [ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6])
    turn0 = tb.read_u8(turn)
    tb.shift("X")
    tb.assert_line(
        "exchange_cursed_refused",
        tb.screen_has("You cannot remove it, it is cursed!")
        and _inv_field(tb, 22, 0) == ITEM_SLOT_MACE
        and (_inv_field(tb, 22, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_MACE
        and _inv_field(tb, EQUIP_SECONDARY, 0) == ITEM_SLOT_DAGGER
        and (_inv_field(tb, EQUIP_SECONDARY, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_DAGGER
        and tb.read_u8(turn) == turn0,
        f"primary={_inv_field(tb, 22, 0)} secondary={_inv_field(tb, EQUIP_SECONDARY, 0)} turn={tb.read_u8(turn)}/{turn0}",
    )
    _inv_seed(tb, 22, [ITEM_SLOT_MACE, 1, 0, 1, 0, 0, 2, ITEM_PAGE_MACE])
    tb.shift("X")
    tb.assert_line(
        "exchange_report",
        tb.screen_has("Primary: Dagger (Defender) (+3,+4)") and tb.screen_has("Secondary: Mace (+1,+0)"),
        f"row0={tb.rowtext(0)!r} row1={tb.rowtext(1)!r}",
    )
    tb.assert_line(
        "exchange_swapped",
        _inv_field(tb, 22, 0) == ITEM_SLOT_DAGGER
        and _inv_field(tb, 22, 3) == 3
        and _inv_field(tb, 22, 7) == (ITEM_PAGE_DAGGER | 6)
        and _inv_field(tb, EQUIP_SECONDARY, 0) == ITEM_SLOT_MACE
        and _inv_field(tb, EQUIP_SECONDARY, 3) == 1
        and _inv_field(tb, EQUIP_SECONDARY, 6) == 2
        and _inv_field(tb, EQUIP_SECONDARY, 7) == ITEM_PAGE_MACE
        and _inv_field(tb, EQUIP_CLOAK, 0) == ITEM_SLOT_CLOAK,
        "records not exchanged",
    )
    tb.assert_line("exchange_one_turn", tb.read_u8(turn) == (turn0 + 1) & 0xFF,
                   f"turn={tb.read_u8(turn)} turn0={turn0}")
    # A Scroll of Recharging on an empty wand, through the '?' list: the spell
    # overlay's picker returns the slot in X, which tramp_restore_spell_overlay's
    # OVL.SPELL reload clobbered, so another slot was recharged, named or
    # "eaten", or a stale ego swapped OVL.ITEMS in under the spell overlay
    # (BBC build queue, 2026-11-12; the X16 shares the trampoline).
    _inv_seed(tb, 0, [ITEM_SLOT_WAND_OF_LIGHTNING, 1, 0, 0, 0, 0, 0, ITEM_PAGE_WAND_OF_LIGHTNING])
    _inv_seed(tb, 1, [ITEM_SLOT_SCROLL_OF_RECHARGING, 1, 0, 0, 0, 0, 0, ITEM_PAGE_SCROLL_OF_RECHARGING])
    turn_r = tb.read_u8(turn)
    tb.press("R")
    tb.assert_line("recharge_read_prompt", tb.screen_has("Read which scroll"), f"row0={tb.rowtext(0)!r}")
    tb.press("A")
    tb.assert_line("recharge_prompt", tb.screen_has("Recharge which item"), f"row0={tb.rowtext(0)!r}")
    tb.press("?")
    tb.assert_line("recharge_list", tb.screen_has("Inventory"), f"row0={tb.rowtext(0)!r}")
    tb.press("A")
    tb.assert_line("recharge_glows", tb.screen_has("glows briefly"),
                   f"row0={tb.rowtext(0)!r} row1={tb.rowtext(1)!r}")
    tb.assert_line(
        "recharge_charged",
        _inv_field(tb, 0, 0) == ITEM_SLOT_WAND_OF_LIGHTNING
        and (_inv_field(tb, 0, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_WAND_OF_LIGHTNING
        and _inv_field(tb, 0, 2) > 0,
        f"slot a: {_inv_field(tb, 0, 0)} charges {_inv_field(tb, 0, 2)}",
    )
    tb.press("S")
    tb.assert_line("recharge_play_goes_on", tb.read_u8(turn) != turn_r, f"turn={tb.read_u8(turn)}/{turn_r}")
    tb.dump("after_exchange")
    tb.log("SCENARIO DONE")


def scenario_save_load(tb: X16Bench) -> None:
    tb.chargen("A")
    cloak_rec = [ITEM_SLOT_CLOAK, 1, 0, 0, 0, 2, 0x02, ITEM_PAGE_CLOAK]
    sec_rec = [ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6]
    recall_sample = [0x12, 0x34, 0x56, 0x78]
    recall_aux = 0xA000 + (tb.syms["recall_data_start"] & 0x1FFF) + 278 * 4
    _inv_seed(tb, EQUIP_CLOAK, cloak_rec)
    _inv_seed(tb, EQUIP_SECONDARY, sec_rec)
    for i, val in enumerate(recall_sample):
        tb.write_bank_u8(3, recall_aux + i, val)
    tb.ctrl("X")
    tb.assert_line("save_slot_prompt", tb.screen_has("Select Slot 1-4"), "save slot prompt did not appear")
    tb.press("1")
    title_ok = _finish_save_to_title(tb)
    tb.assert_line("save_completed", title_ok, "save did not complete")
    tb.assert_line("title_after_save", title_ok, "did not return to title after save-and-quit")
    save_path = tb.workdir / "THE.GAME"
    tb.assert_line(
        "host_marker",
        save_path.is_file(),
        "THE.GAME not written to HostFS working directory",
    )
    save_hdr = save_path.read_bytes()[:8] if save_path.is_file() else b""
    tb.assert_line(
        "save_v3_header",
        save_hdr == SAVE_HEADER,
        f"header={save_hdr!r}",
    )
    _inv_seed(tb, EQUIP_CLOAK, [0xFF, 0, 0, 0, 0, 0, 0, 0])
    _inv_seed(tb, EQUIP_SECONDARY, [0xFF, 0, 0, 0, 0, 0, 0, 0])   # only the load can bring them back
    for i in range(4):
        tb.write_bank_u8(3, recall_aux + i, 0)
    tb.press("L")
    tb.assert_line("load_slots", tb.screen_has("Save Slots:"), "load did not show the slot list")
    tb.assert_line(
        "sfx_pickup_triggered",
        tb.read_u8(tb.syms["zp_snd_effect"]) == 3 and tb.read_u8(tb.syms["zp_snd_timer"]) > 0,
        f"eff={tb.read_u8(tb.syms['zp_snd_effect'])} timer={tb.read_u8(tb.syms['zp_snd_timer'])}",
    )
    tb.assert_line("slot_has_name", tb.screen_has("test"), "saved character name missing from slot list")
    tb.write_u8(0x6F, 0xC1)
    tb.press("1")
    tb.assert_line("loaded", tb.screen_has("Welcome back to Moria8!"), "load did not resume the saved game")
    tb.assert_line(
        "stats_restored",
        tb.screen_has("test") and tb.read_u8(0x3C) == 0,
        "the restored character: name on the status line, race Human (zp_player_race; off the status line since 2026-11-12)",
    )
    tb.assert_line(
        "invuln_cleared",
        tb.read_u8(0x6F) == 0,
        f"eff_invuln_timer not cleared on load: {tb.read_u8(0x6F)}",
    )
    tb.assert_line(
        "cloak_restored",
        [_inv_field(tb, EQUIP_CLOAK, k) for k in range(8)] == cloak_rec,
        f"slot32={[_inv_field(tb, EQUIP_CLOAK, k) for k in range(8)]}",
    )
    tb.assert_line(
        "secondary_restored",
        [_inv_field(tb, EQUIP_SECONDARY, k) for k in range(8)] == sec_rec,
        f"slot33={[_inv_field(tb, EQUIP_SECONDARY, k) for k in range(8)]}",
    )
    got_recall = [tb.read_bank_u8(3, recall_aux + i) for i in range(4)]
    tb.assert_line(
        "recall_restored",
        got_recall == recall_sample,
        f"recall[278]={got_recall}",
    )

    # Legacy Save V2 ("MORIA01\x22", 17,164 B, 32 monsters): convert V3 on HostFS
    # back to V2, load via Save Slots, verify slots 32..47 are padded $FF, and
    # re-save to verify automatic upgrade back to V3 (17,356 B).
    tb.ctrl("X")
    tb.press("1")
    tb.assert_line("v2_prep_save_title", _finish_save_to_title(tb), "failed returning to title before V2 check")
    v3_bytes = save_path.read_bytes()
    mon_off = 8 + 114 + 160 + 32 + 1 + 4 + (8 * 34) + 47 + 174 + (8 * 128) + 7 + (1 + 21 * 6) + (1 + 16 * 3)
    assert mon_off == 2019 and len(v3_bytes) == 17356, f"unexpected CX16 V3 size {len(v3_bytes)}"
    v2_body = b"MORIA01\x22" + v3_bytes[8 : mon_off + 384] + v3_bytes[mon_off + 576 : -2]
    assert len(v2_body) + 2 == 17164
    v2_ck = sum(v2_body) & 0xFFFF
    save_path.write_bytes(v2_body + v2_ck.to_bytes(2, "little"))

    tb.write_u8(tb.syms["monster_table"] + 384 + 2, 0x77)
    tb.press("L")
    tb.assert_line(
        "v2_slot_has_name",
        tb.screen_has("Save Slots:") and tb.screen_has("test"),
        "legacy MORIA01 $22 name missing from Save Slots",
    )
    tb.press("1")
    tb.assert_line(
        "v2_loaded",
        tb.screen_has("Welcome back to Moria8!") and tb.in_town(),
        "legacy V2 save failed to load",
    )
    tb.assert_line(
        "v2_cloak_restored",
        [_inv_field(tb, EQUIP_CLOAK, k) for k in range(8)] == cloak_rec,
        "legacy V2 inventory/cloak mismatch",
    )
    padded_tail = [tb.read_u8(tb.syms["monster_table"] + 384 + i) for i in range(192)]
    tb.assert_line(
        "v2_monster_tail_padded",
        padded_tail == [0xFF] * 192,
        f"slots 32..47 not padded $FF on V2 load: slot32={padded_tail[:12]}",
    )
    tb.ctrl("X")
    tb.press("1")
    tb.assert_line("v2_upgraded_title", _finish_save_to_title(tb), "re-save after V2 load failed")
    upgraded_bytes = save_path.read_bytes()
    tb.assert_line(
        "v2_upgraded_to_v3",
        len(upgraded_bytes) == 17356 and upgraded_bytes[:8] == SAVE_HEADER,
        f"len={len(upgraded_bytes)} hdr={upgraded_bytes[:8]!r}",
    )

    # Archived genuine V2 fixture from 1eaafb8c: stage THE.GAME, load,
    # verify manifest invariants + monster slots 32..47 $FF padding, re-save as V3.
    schema = json.loads((ROOT / "data" / "save_schema.json").read_text(encoding="utf-8"))
    v2_exp, v2_fixture = check_save_schema.read_v2_fixture("cx16", ROOT)
    assert len(v2_fixture) == v2_exp["byte_length"] == 17164
    save_path.write_bytes(v2_fixture)

    tb.write_u8(tb.syms["monster_table"] + 384 + 2, 0x77)
    tb.press("L")
    tb.assert_line(
        "v2_fixture_slots",
        tb.screen_has("Save Slots:") and tb.screen_has("test"),
        "archived V2 fixture name missing from Save Slots",
    )
    tb.press("1")
    tb.assert_line(
        "v2_fixture_loaded",
        tb.screen_has("Welcome back to Moria8!") and tb.in_town(),
        "archived V2 fixture failed to load",
    )
    pd_addr = tb.syms["player_data"]
    inv_addr = tb.syms["inv_item_id"]
    pl_fix = bytes(tb.read_u8(pd_addr + i) for i in range(check_save_schema.PL_STRUCT_SIZE))
    inv_fix = bytes(tb.read_u8(inv_addr + i) for i in range(8 * TOTAL_INV_SLOTS))
    ram_errs = check_save_schema.check_loaded_ram_slices("cx16", pl_fix, inv_fix, ROOT)
    tb.assert_line("v2_fixture_invariants", not ram_errs, f"errs={ram_errs}")
    fix_tail = [tb.read_u8(tb.syms["monster_table"] + 384 + i) for i in range(192)]
    tb.assert_line(
        "v2_fixture_monster_tail_padded",
        fix_tail == [0xFF] * 192,
        f"archived V2 fixture slots 32..47 not padded $FF: slot32={fix_tail[:12]}",
    )
    tb.ctrl("X")
    tb.press("1")
    tb.assert_line("v2_fixture_upgraded_title", _finish_save_to_title(tb), "re-save after archived V2 load failed")
    v3_errs = check_save_schema.verify_upgraded_v3_save("cx16", save_path, schema, ROOT)
    tb.assert_line("v2_fixture_upgraded_to_v3", not v3_errs, f"errs={v3_errs}")

    tb.dump("after_load")
    tb.log("SCENARIO DONE")


def verify_negative_save_cases(
    tb: X16Bench,
    save_path: Path,
    prefix: str = "neg",
    *,
    reload_valid: bool = True,
) -> None:
    """Reject wrong-version ($22), wrong-platform/layout/max_monsters, legacy magic, truncated, and bad-checksum saves, then restore valid."""
    valid_bytes = save_path.read_bytes()
    tb.assert_line(
        f"{prefix}_save_v23_size",
        len(valid_bytes) > 1000 and valid_bytes[:8] == SAVE_HEADER,
        f"len={len(valid_bytes)} hdr={valid_bytes[:8]!r}",
    )

    # 1. Wrong version ($22 -> Unsupported save.)
    save_path.write_bytes(valid_bytes[:7] + b"\x22" + valid_bytes[8:])
    tb.press("L")
    tb.assert_line(f"{prefix}_v22_slots", tb.screen_has("Save Slots:"), "Save Slots missing ($22)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_v22_rejected",
        tb.screen_has("Unsupported save.") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_v22_title_recovery", tb.on_title(), "did not return to title ($22)")

    # 1b. Wrong platform_id (1 -> Unsupported save.)
    save_path.write_bytes(valid_bytes[:4] + b"\x01" + valid_bytes[5:])
    tb.press("L")
    tb.assert_line(f"{prefix}_plat_slots", tb.screen_has("Save Slots:"), "Save Slots missing (platform)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_plat_rejected",
        tb.screen_has("Unsupported save.") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_plat_title_recovery", tb.on_title(), "did not return to title (platform)")

    # 1c. Bad magic ("BADMAG!\x23" -> Save file corrupt!)
    save_path.write_bytes(b"BADMAG!" + valid_bytes[7:])
    tb.press("L")
    tb.assert_line(f"{prefix}_magic_slots", tb.screen_has("Save Slots:"), "Save Slots missing (magic)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_magic_rejected",
        tb.screen_has("Save file corrupt!") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_magic_title_recovery", tb.on_title(), "did not return to title (magic)")

    # 1d. Legacy MORIA01 with wrong version $21 -> Unsupported save.
    save_path.write_bytes(b"MORIA01\x21" + valid_bytes[8:])
    tb.press("L")
    tb.assert_line(f"{prefix}_v21_slots", tb.screen_has("Save Slots:"), "Save Slots missing ($21)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_v21_rejected",
        tb.screen_has("Unsupported save.") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_v21_title_recovery", tb.on_title(), "did not return to title ($21)")

    # 2. Truncated Save V2 ($22 header intact, truncated at 64 B -> Save file corrupt!)
    save_path.write_bytes(valid_bytes[:64])
    tb.press("L")
    tb.assert_line(f"{prefix}_trunc_slots", tb.screen_has("Save Slots:"), "Save Slots missing (trunc)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_trunc_rejected",
        tb.screen_has("Save file corrupt!") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_trunc_title_recovery", tb.on_title(), "did not return to title (trunc)")

    # 3. Corrupt checksum at exact full byte length (-> Save file corrupt!)
    save_path.write_bytes(valid_bytes[:-1] + bytes([valid_bytes[-1] ^ 0xFF]))
    tb.press("L")
    tb.assert_line(f"{prefix}_cksum_slots", tb.screen_has("Save Slots:"), "Save Slots missing (cksum)")
    tb.press("1")
    tb.assert_line(
        f"{prefix}_cksum_rejected",
        tb.screen_has("Save file corrupt!") and not tb.in_town(),
        f"row0={tb.rowtext(0)!r}",
    )
    tb.press(" ")
    tb.assert_line(f"{prefix}_cksum_title_recovery", tb.on_title(), "did not return to title (cksum)")

    # Restore genuine Save V2 bytes and optionally verify clean subsequent load
    save_path.write_bytes(valid_bytes)
    if reload_valid:
        tb.press("L")
        tb.assert_line(f"{prefix}_valid_slots", tb.screen_has("Save Slots:"), "Save Slots missing (recovery)")
        tb.press("1")
        tb.assert_line(
            f"{prefix}_valid_reload_ok",
            tb.screen_has("Welcome back to Moria8!") and tb.in_town(),
            "valid reload after negative rejections failed",
        )


def scenario_save_negative(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.ctrl("X")
    tb.assert_line("neg_slot_prompt", tb.screen_has("Select Slot 1-4"), "save slot prompt did not appear")
    tb.press("1")
    title_ok = _finish_save_to_title(tb)
    tb.assert_line("neg_title_after_save", title_ok, "save did not return to title")
    verify_negative_save_cases(tb, tb.workdir / "THE.GAME", prefix="neg")

    # Save-write failures while in town: replace THE.GAME2 with a non-empty
    # directory so HostFS write-open/replace fails cleanly, then remove it and
    # verify writable save + reload still succeeds.
    block_dir = tb.workdir / "THE.GAME2"
    block_dir.mkdir()
    (block_dir / "keep").write_text("x", encoding="utf-8")
    try:
        tb.ctrl("X")
        tb.assert_line("neg_wr_coll_slots", tb.screen_has("Select Slot 1-4"), "slot prompt missing (write failure)")
        tb.press("2")
        tb.assert_line(
            "neg_wr_coll_rejected",
            tb.screen_has("Disk error!") and not tb.screen_has("Game saved!") and not tb.on_title(),
            f"row0={tb.rowtext(0)!r} row1={tb.rowtext(1)!r}",
        )
        tb.press(" ")
        tb.assert_line("neg_wr_coll_recovery", tb.in_town() and not tb.on_title(), "did not recover to town (write failure)")
    finally:
        if block_dir.is_dir():
            shutil.rmtree(block_dir)

    # Verify normal writable Slot 2 save + load still succeeds.
    tb.ctrl("X")
    tb.assert_line("neg_wr_valid_slots", tb.screen_has("Select Slot 1-4"), "slot prompt missing (writable save)")
    tb.press("2")
    tb.assert_line("neg_wr_valid_save_ok", _finish_save_to_title(tb), "writable save after write error failed")
    tb.press("L")
    tb.assert_line("neg_wr_valid_load_slots", tb.screen_has("Save Slots:"), "load slots missing after writable save")
    tb.press("2")
    tb.assert_line(
        "neg_wr_valid_load_ok",
        tb.screen_has("Welcome back to Moria8!") and tb.in_town(),
        "reload of writable save after write error failed",
    )
    tb.log("SCENARIO DONE")


def scenario_save_slot_tracking(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.ctrl("X")
    tb.assert_line("st_slot_prompt", tb.screen_has("Select Slot 1-4"), "save slot prompt did not appear")
    tb.press("2")
    title_ok = _finish_save_to_title(tb)
    tb.assert_line("st_saved", title_ok, "save to slot 2 did not complete")
    tb.assert_line(
        "host_marker",
        (tb.workdir / "THE.GAME2").is_file(),
        "THE.GAME2 not written to HostFS working directory",
    )
    tb.press("L")
    tb.assert_line("st_load_slots", tb.screen_has("Save Slots:"), "load did not show the slot list")
    tb.press("2")
    tb.assert_line("st_loaded", tb.screen_has("Welcome back to Moria8!"), "load from slot 2 did not resume")
    tb.drain_more()
    descended = _descend_to_dl1(tb)
    tb.assert_line("st_descended", descended, "did not descend after load")
    slot_addr = tb.syms["save_slot_index"]
    tb.shift("S")
    tb.assert_line(
        "st_quicksave_inplace",
        not tb.screen_has("Select Slot 1-4")
        and not tb.screen_has("Overwrite?")
        and tb.screen_has("Game saved.")
        and tb.screen_has("DL:1")
        and tb.read_u8(slot_addr) == 1,
        f"row0={tb.rowtext(0)!r} slot={tb.read_u8(slot_addr)}",
    )
    tb.ctrl("X")
    tb.assert_line(
        "st_marker",
        tb.screen_has("Select Slot 1-4") and tb.screen_has("2) *"),
        "loaded slot not marked with '*' in the save menu",
    )
    tb.press("2")
    tb.assert_line("st_declined_overwrite_prompt", tb.screen_has("Overwrite?"), "Overwrite? missing on slot 2")
    tb.press("N")
    tb.assert_line(
        "st_declined_overwrite_keeps_slot",
        tb.screen_has("DL:1") and tb.read_u8(slot_addr) == 1,
        f"slot={tb.read_u8(slot_addr)} row0={tb.rowtext(0)!r}",
    )
    tb.ctrl("X")
    tb.assert_line(
        "st_marker_after_decline",
        tb.screen_has("Select Slot 1-4") and tb.screen_has("2) *"),
        "slot marker missing after declined overwrite",
    )
    tb.press("2")
    saved2 = _finish_save_to_title(tb)
    tb.assert_line("st_resaved", saved2, "re-save to slot 2 did not complete")

    # Fresh character with save_slot_index == $FF: declining Overwrite? on occupied
    # Slot 2 must restore save_slot_index == $FF so next SHIFT+S still prompts.
    tb.chargen("B")
    tb.assert_line("st_new_slot_unset", tb.read_u8(slot_addr) == 0xFF, f"slot={tb.read_u8(slot_addr)}")
    tb.shift("S")
    tb.assert_line("st_new_quicksave_slots", tb.screen_has("Select Slot 1-4"), "slot menu missing for new char SHIFT+S")
    tb.press("2")
    tb.assert_line("st_new_overwrite_prompt", tb.screen_has("Overwrite?"), "Overwrite? missing on occupied slot 2")
    tb.press("N")
    tb.assert_line(
        "st_new_decline_restores_ff",
        tb.in_town() and not tb.on_title() and tb.read_u8(slot_addr) == 0xFF,
        f"slot={tb.read_u8(slot_addr)} row0={tb.rowtext(0)!r}",
    )
    tb.shift("S")
    tb.assert_line(
        "st_new_reprompt_after_decline",
        tb.screen_has("Select Slot 1-4"),
        "SHIFT+S leaked declined slot instead of re-prompting",
    )
    tb.press("1")
    tb.assert_line("st_new_saved_slot1", not tb.on_title() and tb.in_town() and tb.read_u8(slot_addr) == 0,
                   f"slot={tb.read_u8(slot_addr)} row0={tb.rowtext(0)!r}")
    tb.dump("after_slot_tracking")
    tb.log("SCENARIO DONE")


def scenario_scroll_delta(tb: X16Bench) -> None:
    tb.chargen("A")
    tb.write_u8(0x1A, 0xDE)
    tb.write_u8(0x1B, 0xAD)
    tb.write_u8(0x1C, 0xBE)
    tb.write_u8(0x1D, 0xEF)
    descended = _descend_to_dl1(tb)
    tb.assert_line("descended", descended, "status does not show DL:1")
    # A static scene: moving or breeding monsters would change cells between
    # the before and after frames. The teleports below redraw the view.
    _clear_monsters(tb)

    px_addr = tb.syms["zp_player_x"]
    py_addr = tb.syms["zp_player_y"]
    vx_addr = tb.syms["zp_view_x"]
    vy_addr = tb.syms["zp_view_y"]

    def east_mobile() -> bool:
        ok = 0
        for _ in range(4):
            px = tb.read_u8(px_addr)
            tb.press("l")
            if tb.read_u8(px_addr) > px:
                ok += 1
            tb.drain_more()
        return ok >= 3

    for t in range(1, 11):
        tb.write_u8(0x1A, 0xDE)
        tb.write_u8(0x1B, (0xAD + t) & 0xFF)
        tb.write_u8(0x1C, (0xBE + t * 16) & 0xFF)
        tb.write_u8(0x1D, 0xEF)
        tb.wizard_menu_open()
        tb.press("T")
        tb.press("Q")
        tb.drain_more()
        if east_mobile():
            break

    def view_row(r: int) -> str:
        return tb.rowtext(r)[1:79]

    before: dict[int, str] = {}
    vx0 = tb.read_u8(vx_addr)
    scrolled = False
    presses = 0
    while presses < 250 and not scrolled:
        p0 = (tb.read_u8(px_addr) << 8) | tb.read_u8(py_addr)
        advanced = False
        for d in ("l", "u", "n", "k", "j"):
            for r in range(2, 20):
                before[r] = view_row(r)
            tb.press(d)
            presses += 1
            tb.drain_more()
            if tb.read_u8(vx_addr) != vx0:
                scrolled = True
                break
            if ((tb.read_u8(px_addr) << 8) | tb.read_u8(py_addr)) != p0:
                advanced = True
                break
        if not advanced and not scrolled:
            break

    tb.assert_line("scrolled", scrolled, "no horizontal scroll after east-seek walk")
    pvx = tb.read_u8(px_addr) - tb.read_u8(vx_addr)
    limit = max(1, pvx - 7)
    bad = 0
    checked = 0
    for r in range(2, 20):
        a = view_row(r)
        b = before[r]
        for c in range(limit):
            checked += 1
            if a[c] != b[c + 1]:
                bad += 1
    tb.assert_line("delta_shift", bad == 0, f"{bad} shifted cells mismatch of {checked}")

    vy0 = tb.read_u8(vy_addr)
    vscrolled = False
    vdirs = ("k", "j", "k", "k", "j", "k")
    for i in range(60):
        tb.press(vdirs[i % len(vdirs)])
        tb.drain_more()
        if tb.read_u8(vy_addr) != vy0:
            vscrolled = True
            break
    vleak = False
    if vscrolled:
        for r in range(21):
            t = tb.rowtext(r)
            if "MP:" in t or "AU:" in t:
                vleak = True
    tb.assert_line("v_no_status_leak", not vleak, "status text leaked outside status rows after vertical scroll")
    tb.log("SCENARIO DONE")


def scenario_disk_setup(tb: X16Bench) -> None:
    save_dev_addr = tb.syms["save_device"]
    tb.press("D")
    tb.assert_line("ds_menu", tb.screen_has("Disk Setup"), "disk setup menu did not appear")
    tb.assert_line("ds_prog_dev", tb.screen_has("Program:  8"), "program device 8 not shown")
    tb.press("2")
    tb.assert_line("ds_prompt", tb.screen_has("Save drive (8-11):"), "save drive prompt did not appear")
    tb.press("9")
    tb.press("\r")
    tb.assert_line("ds_dev9", tb.screen_has("Save:     9") and tb.read_u8(save_dev_addr) == 9, "save device 9 not active")
    tb.press("2")
    tb.press("1")
    tb.press("0")
    tb.press("\r")
    tb.assert_line("ds_dev10", tb.screen_has("Save:    10") and tb.read_u8(save_dev_addr) == 10, "save device 10 not active")
    tb.press("2")
    tb.press("1")
    tb.press("1")
    tb.press("\r")
    tb.assert_line("ds_dev11", tb.screen_has("Save:    11") and tb.read_u8(save_dev_addr) == 11, "save device 11 not active")
    tb.press("1")
    tb.assert_line("ds_dev8", tb.screen_has("Save:     8") and tb.read_u8(save_dev_addr) == 8, "save device 8 not active")
    tb.press("3")
    tb.assert_line("ds_done", tb.on_title(), "did not return to title after setup")
    tb.dump("after_disk_setup")
    tb.log("SCENARIO DONE")


def scenario_bank_bounce_helpers(tb: X16Bench) -> None:
    """Exercise $00-preserving banked byte/block/copy helpers and Bank 3 key map."""
    stub_base = 0x0400
    scratch = 0x0500
    ovl_bank = 9  # OVL_START active in $A000-$BFFF while helpers run

    def run_stub(code: list[int]) -> None:
        for idx, op in enumerate(code):
            tb.write_u8(stub_base + idx, op)
        tb.run_addr(stub_base)

    def jsr(sym: str) -> list[int]:
        addr = tb.syms[sym]
        return [0x20, addr & 0xFF, addr >> 8]

    zp_t0 = tb.syms["zp_temp0"]
    zp_t1 = tb.syms["zp_temp1"]
    zp_p0 = tb.syms["zp_ptr0"]
    zp_p0_hi = tb.syms["zp_ptr0_hi"]
    zp_p1 = tb.syms["zp_ptr1"]
    zp_p1_hi = tb.syms["zp_ptr1_hi"]

    tb.write_u8(0x0000, ovl_bank)
    ovl_ref = tb.read_u8(0xA000)

    # 1. Single-byte write/read to Bank CX16_BANK_EXT_BASE (Bank 7) and Bank 63
    ext_bank = CX16_BANK_EXT_BASE
    tb.write_u8(zp_p0, 0x13)
    tb.write_u8(zp_p0_hi, 0xA0)
    run_stub(
        [0xA9, 0x5A, 0xA2, ext_bank, 0xA0, 0x04]
        + jsr("cx16_bank_write_byte")
        + [0x8D, scratch & 0xFF, scratch >> 8]
        + [0xA9, 0xC3, 0xA2, 63, 0xA0, 0x07]
        + jsr("cx16_bank_write_byte")
        + [0x60]
    )
    tb.assert_line("wb_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after write_byte")
    tb.assert_line("wb_ovl_intact", tb.read_u8(0xA000) == ovl_ref, "overlay window disturbed")
    tb.assert_line("wb_a_kept", tb.read_u8(scratch) == 0x5A, "write_byte did not preserve A")
    tb.assert_line(
        "wb_values",
        tb.read_bank_u8(ext_bank, 0xA017) == 0x5A and tb.read_bank_u8(63, 0xA01A) == 0xC3,
        f"b{ext_bank}={tb.read_bank_u8(ext_bank, 0xA017):02X} b63={tb.read_bank_u8(63, 0xA01A):02X}",
    )

    run_stub(
        [0xA9, ext_bank, 0xA0, 0x04]
        + jsr("cx16_bank_read_byte")
        + [0x8D, (scratch + 1) & 0xFF, (scratch + 1) >> 8]
        + [0xA9, 63, 0xA0, 0x07]
        + jsr("cx16_bank_read_byte")
        + [0x8D, (scratch + 2) & 0xFF, (scratch + 2) >> 8]
        + [0x60]
    )
    tb.assert_line("rb_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after read_byte")
    tb.assert_line(
        "rb_values",
        tb.read_u8(scratch + 1) == 0x5A and tb.read_u8(scratch + 2) == 0xC3,
        f"r{ext_bank}={tb.read_u8(scratch + 1):02X} r63={tb.read_u8(scratch + 2):02X}",
    )

    # 2. Block write/read to Bank CX16_BANK_EXT_BASE (Bank 7, 16 B at offset $08)
    for i in range(16):
        tb.write_u8(scratch + 0x10 + i, 0xB0 + i)
        tb.write_u8(scratch + 0x30 + i, 0x00)
    tb.write_u8(zp_p0, 0x20)
    tb.write_u8(zp_p0_hi, 0xA1)
    tb.write_u8(zp_p1, 0x08)
    tb.write_u8(zp_p1_hi, 0x05)
    run_stub([0xA9, ext_bank, 0xA0, 0x08, 0xA2, 0x10] + jsr("cx16_bank_write_block") + [0x60])
    tb.assert_line("wblk_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after write_block")
    tb.assert_line(
        "wblk_match",
        all(tb.read_bank_u8(ext_bank, 0xA128 + i) == 0xB0 + i for i in range(16)),
        f"Bank {ext_bank} write_block bytes mismatch",
    )

    tb.write_u8(zp_p1, 0x28)
    tb.write_u8(zp_p1_hi, 0x05)
    run_stub([0xA9, ext_bank, 0xA0, 0x08, 0xA2, 0x10] + jsr("cx16_bank_read_block") + [0x60])
    tb.assert_line("rblk_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after read_block")
    tb.assert_line(
        "rblk_match",
        all(tb.read_u8(scratch + 0x30 + i) == 0xB0 + i for i in range(16)),
        f"Bank {ext_bank} read_block bytes mismatch",
    )

    # 3. Multi-page unaligned cross-bank bounce copy: Bank 7 $A213 -> warm Bank $B107 (300 B)
    warm_dst_bank = CX16_BANK_WARM_BASE
    copy_len = 300
    src_base = 0xA213
    dst_base = 0xB107
    pattern = [(i * 7 + 13) & 0xFF for i in range(copy_len)]
    for i, val in enumerate(pattern):
        tb.write_bank_u8(ext_bank, src_base + i, val)
        tb.write_bank_u8(warm_dst_bank, dst_base + i, 0x00)
    tb.write_bank_u8(warm_dst_bank, dst_base - 1, 0xEE)
    tb.write_bank_u8(warm_dst_bank, dst_base + copy_len, 0xEE)

    tb.write_u8(zp_t0, ext_bank)
    tb.write_u8(zp_t1, warm_dst_bank)
    tb.write_u8(zp_p0, src_base & 0xFF)
    tb.write_u8(zp_p0_hi, src_base >> 8)
    tb.write_u8(zp_p1, dst_base & 0xFF)
    tb.write_u8(zp_p1_hi, dst_base >> 8)
    run_stub(
        [0xA9, copy_len & 0xFF, 0xA2, copy_len >> 8]
        + jsr("cx16_bank_copy")
        + [0x60]
    )
    tb.assert_line("bcopy_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after bank_copy")
    tb.assert_line(
        "bcopy_sentinels",
        tb.read_bank_u8(warm_dst_bank, dst_base - 1) == 0xEE and tb.read_bank_u8(warm_dst_bank, dst_base + copy_len) == 0xEE,
        "bank_copy wrote out of bounds",
    )
    tb.assert_line(
        "bcopy_payload",
        all(tb.read_bank_u8(warm_dst_bank, dst_base + i) == pattern[i] for i in range(copy_len)),
        "bank_copy 300-byte cross-bank payload mismatch",
    )
    tb.assert_line(
        "bcopy_ptr_advance",
        tb.read_u8(zp_p0_hi) == (src_base >> 8) + 2 and tb.read_u8(zp_p1_hi) == (dst_base >> 8) + 2,
        f"p0_hi={tb.read_u8(zp_p0_hi):02X} p1_hi={tb.read_u8(zp_p1_hi):02X}",
    )

    # 4. Bank 3 key map lookup while Bank 9 overlay is active
    key_count = tb.syms["key_map_count"]
    key_map_cmd_addr = tb.syms["key_map_end"] - key_count
    aux_cmd_base = 0xA000 + (key_map_cmd_addr & 0x1FFF)
    exp_s = tb.read_bank_u8(3, aux_cmd_base + key_count - 1)
    exp_v = CMD_VERSION
    run_stub(
        [0xA9, 0x73] + jsr("petscii_to_command") + [0x8D, (scratch + 4) & 0xFF, (scratch + 4) >> 8]
        + [0xA9, 0x56] + jsr("petscii_to_command") + [0x8D, (scratch + 5) & 0xFF, (scratch + 5) >> 8]
        + [0xA9, 0xFF] + jsr("petscii_to_command") + [0x8D, (scratch + 6) & 0xFF, (scratch + 6) >> 8]
        + [0x60]
    )
    tb.assert_line("keymap_bank_kept", tb.read_u8(0x0000) == ovl_bank, "bank reg clobbered after petscii_to_command")
    tb.assert_line(
        "keymap_lookup",
        tb.read_u8(scratch + 4) == exp_s
        and tb.read_u8(scratch + 5) == exp_v
        and tb.read_u8(scratch + 6) == 0,
        f"got s={tb.read_u8(scratch + 4)} V={tb.read_u8(scratch + 5)} none={tb.read_u8(scratch + 6)}",
    )

    # 5. Bank 6 ITEM.CAT magic/count and hal_item_cat_read_byte $00/X preservation
    itm_magic = bytes(tb.read_bank_u8(CX16_BANK_ITEM_CAT, 0xA000 + i) for i in range(4))
    itm_count = tb.read_bank_u8(CX16_BANK_ITEM_CAT, 0xA006) | (tb.read_bank_u8(CX16_BANK_ITEM_CAT, 0xA007) << 8)
    tb.assert_line("item_cat_bank6_magic", itm_magic == b"ITM2" and itm_count == ITEM_TYPE_COUNT, f"magic={itm_magic!r} count={itm_count}")
    off_lo = tb.syms["item_cat_off_lo"]
    off_hi = tb.syms["item_cat_off_hi"]
    tb.write_u8(off_lo, 0x06)
    tb.write_u8(off_hi, 0x00)
    run_stub(
        [0xA2, 0x5A]
        + jsr("hal_item_cat_read_byte")
        + [0x8D, (scratch + 7) & 0xFF, (scratch + 7) >> 8]
        + [0x8E, (scratch + 8) & 0xFF, (scratch + 8) >> 8]
        + [0x60]
    )
    tb.assert_line(
        "item_cat_reader_bank_kept",
        tb.read_u8(0x0000) == ovl_bank and tb.read_u8(scratch + 7) == (ITEM_TYPE_COUNT & 0xFF) and tb.read_u8(scratch + 8) == 0x5A,
        f"bank={tb.read_u8(0x0000)} val={tb.read_u8(scratch + 7):02X} x={tb.read_u8(scratch + 8):02X}",
    )

    # 6. Bank 5 MONSTER.EXT preload & catalog_fetch_ext -> cat_ext_record[0..7]
    exp_rows = _catalog_ext_rows()
    ext_prg = (BUILD_CX16 / "MONSTER.EXT").read_bytes()
    tb.assert_line(
        "monster_ext_prg_oracle",
        ext_prg == b"\x00\xa0" + bytes(b for row in exp_rows for b in row),
        f"len={len(ext_prg)}",
    )
    sample_ids = (0, 1, 77, 128, 255, 256, 278)
    bank5_ok = True
    bank5_detail = ""
    for cid in sample_ids:
        got_b5 = [tb.read_bank_u8(CX16_BANK_CATALOG_EXT, 0xA000 + cid * 8 + k) for k in range(8)]
        if got_b5 != exp_rows[cid]:
            bank5_ok = False
            bank5_detail = f"cid={cid} bank5={got_b5} != {exp_rows[cid]}"
            break
    tb.assert_line("monster_ext_bank5_preloaded", bank5_ok, bank5_detail)

    cat_id_lo = tb.syms["cat_id_lo"]
    cat_id_hi = tb.syms["cat_id_hi"]
    cat_ext_rec = tb.syms["cat_ext_record"]
    tb.write_u8(zp_p0, 0xAA)
    tb.write_u8(zp_p0_hi, 0xBB)
    tb.write_u8(zp_t0, 0xCC)
    fetch_ok = True
    fetch_detail = ""
    for idx_i, cid in enumerate(sample_ids):
        carry_in = idx_i & 1
        tb.write_u8(cat_id_lo, cid & 0xFF)
        tb.write_u8(cat_id_hi, cid >> 8)
        run_stub(
            ([0x38] if carry_in else [0x18])
            + [0xA0, 0x69]
            + jsr("catalog_fetch_ext")
            + [0x08, 0x68, 0x8D, (scratch + 9) & 0xFF, (scratch + 9) >> 8]
            + [0x8C, (scratch + 10) & 0xFF, (scratch + 10) >> 8]
            + [0x60]
        )
        got_rec = [tb.read_u8(cat_ext_rec + k) for k in range(8)]
        got_c = tb.read_u8(scratch + 9) & 0x01
        got_y = tb.read_u8(scratch + 10)
        if (
            got_rec != exp_rows[cid]
            or tb.read_u8(0x0000) != ovl_bank
            or tb.read_u8(0xA000) != ovl_ref
            or got_c != carry_in
            or got_y != 0x69
            or tb.read_u8(zp_p0) != 0xAA
            or tb.read_u8(zp_p0_hi) != 0xBB
            or tb.read_u8(zp_t0) != 0xCC
        ):
            fetch_ok = False
            fetch_detail = (
                f"cid={cid} rec={got_rec} exp={exp_rows[cid]} "
                f"bank={tb.read_u8(0x0000)} c={got_c}/{carry_in} y={got_y:02X}"
            )
            break
    tb.assert_line("catalog_fetch_ext_rows", fetch_ok, fetch_detail)

    # 7. Live 65C02 0..360 item_get_category_a + item_get_base_ac sweep across Pages 0 & 1
    spec_items = json.loads((ROOT / "platforms/shared/item_catalog/item_catalog_spec.json").read_text(encoding="utf-8"))["items"]
    exp_cat_sum = sum(it["cat"] for it in spec_items) & 0xFFFF
    exp_ac_sum = sum(it["base_ac"] for it in spec_items) & 0xFFFF
    icp_addr = tb.syms["item_cur_page"]
    sum_base = scratch + 0x40
    for k in range(4):
        tb.write_u8(sum_base + k, 0x00)
    for page_val, page_cnt in ((0x00, 255), (ITEM_PAGE_BIT, ITEM_TYPE_COUNT - 255)):
        body_loop = (
            [0x98]
            + jsr("item_get_category_a")
            + [0x18, 0x6D, (sum_base + 0) & 0xFF, (sum_base + 0) >> 8]
            + [0x8D, (sum_base + 0) & 0xFF, (sum_base + 0) >> 8]
            + [0xAD, (sum_base + 1) & 0xFF, (sum_base + 1) >> 8, 0x69, 0x00]
            + [0x8D, (sum_base + 1) & 0xFF, (sum_base + 1) >> 8]
            + jsr("item_get_base_ac")
            + [0x18, 0x6D, (sum_base + 2) & 0xFF, (sum_base + 2) >> 8]
            + [0x8D, (sum_base + 2) & 0xFF, (sum_base + 2) >> 8]
            + [0xAD, (sum_base + 3) & 0xFF, (sum_base + 3) >> 8, 0x69, 0x00]
            + [0x8D, (sum_base + 3) & 0xFF, (sum_base + 3) >> 8]
            + [0xC8, 0xC0, page_cnt]
        )
        rel_back = (-(len(body_loop) + 2)) & 0xFF
        run_stub(
            [0xA9, page_val, 0x8D, icp_addr & 0xFF, icp_addr >> 8, 0xA0, 0x00]
            + body_loop
            + [0xD0, rel_back, 0x60]
        )
    got_cat_sum = tb.read_u8(sum_base + 0) | (tb.read_u8(sum_base + 1) << 8)
    got_ac_sum = tb.read_u8(sum_base + 2) | (tb.read_u8(sum_base + 3) << 8)
    tb.assert_line(
        "item_cat_props_0_360",
        got_cat_sum == exp_cat_sum and got_ac_sum == exp_ac_sum and tb.read_u8(0x0000) == ovl_bank,
        f"cat_sum={got_cat_sum} (exp {exp_cat_sum}) ac_sum={got_ac_sum} (exp {exp_ac_sum}) bank={tb.read_u8(0x0000)}",
    )
    tb.log("SCENARIO DONE")


SCENARIO_FUNCS = {
    "boot_title": scenario_boot_title,
    "bank_bounce_helpers": scenario_bank_bounce_helpers,
    "priest_pray": scenario_priest_pray,
    "priest_map_area": scenario_priest_map_area,
    "priest_find_traps": scenario_priest_find_traps,
    "help_overlay": scenario_help_overlay,
    "wizard_flow": scenario_wizard_flow,
    "wizard_summon_town": scenario_wizard_summon_town,
    "scroll_rune": scenario_scroll_rune,
    "scroll_teleport_level": scenario_scroll_teleport_level,
    "balrog_victory": scenario_balrog_victory,
    "quaff_p3": scenario_quaff_p3,
    "scroll_objdet": scenario_scroll_objdet,
    "deep_objdet": scenario_deep_objdet,
    "monster_catalog": scenario_monster_catalog,
    "acid_armour": scenario_acid_armour,
    "scroll_map": scenario_scroll_map,
    "dungeon_descend": scenario_dungeon_descend,
    "death_flow": scenario_death_flow,
    "save_load": scenario_save_load,
    "save_negative": scenario_save_negative,
    "weapon_exchange": scenario_weapon_exchange,
    "mage_list": scenario_mage_list,
    "mage_identify_selector": scenario_mage_identify_selector,
    "scroll_delta": scenario_scroll_delta,
    "save_slot_tracking": scenario_save_slot_tracking,
    "disk_setup": scenario_disk_setup,
}

SCENARIOS = tuple(SCENARIO_FUNCS) + ("save_reboot_load",)


def _populate_workdir(workdir: Path) -> None:
    for item in BUILD_CX16.iterdir():
        if item.is_file():
            dst = workdir / item.name
            if not dst.exists():
                shutil.copy2(item, dst)


def _run_save_reboot_load(x16emu: Path, rom: Path | None, workdir: Path, syms: dict[str, int]) -> tuple[list[str], int, int]:
    lines: list[str] = []
    asserts = 0
    failures = 0

    tb_a = X16Bench(x16emu, rom, workdir, syms)
    try:
        tb_a.start()
        tb_a.chargen("A")
        tb_a.ctrl("X")
        tb_a.assert_line("save_slot_prompt", tb_a.screen_has("Select Slot 1-4"), "save slot prompt did not appear")
        tb_a.press("1")
        title_ok = _finish_save_to_title(tb_a)
        tb_a.assert_line("save_completed", title_ok, "save did not complete")
    finally:
        tb_a.close()
    lines.extend(tb_a.output_lines)
    asserts += tb_a.asserts
    failures += tb_a.failures

    tb_b = X16Bench(x16emu, rom, workdir, syms)
    try:
        tb_b.start()
        tb_b.press("L")
        tb_b.assert_line("load_slots", tb_b.screen_has("Save Slots:"), "load did not show the slot list")
        tb_b.assert_line("slot_has_name", tb_b.screen_has("test"), "saved character name missing from slot list")
        tb_b.press("1")
        tb_b.assert_line("loaded", tb_b.screen_has("Welcome back to Moria8!"), "reboot load did not resume the saved game")
        tb_b.assert_line(
            "stats_restored",
            tb_b.screen_has("test") and tb_b.read_u8(0x3C) == 0,
            "the restored character: name on the status line, race Human (zp_player_race; off the status line since 2026-11-12)",
        )
        tb_b.assert_line("host_marker", (workdir / "THE.GAME").is_file(), "THE.GAME missing on disk")
        tb_b.dump("after_reboot_load")
        tb_b.log("SCENARIO DONE")
    finally:
        tb_b.close()
    lines.extend(tb_b.output_lines)
    asserts += tb_b.asserts
    failures += tb_b.failures
    return lines, asserts, failures


def selftest() -> int:
    with tempfile.TemporaryDirectory(prefix="cx16_rom_selftest_") as tmp:
        tmp_path = Path(tmp)
        fake_emu = tmp_path / "x16emu"
        fake_emu.write_bytes(b"")
        try:
            resolve_rom_path(fake_emu, None)
        except RuntimeError:
            pass
        else:
            raise AssertionError("resolve_rom_path failed to reject unset X16ROM with no adjacent rom.bin")
        try:
            resolve_rom_path(fake_emu, tmp_path / "missing.bin")
        except FileNotFoundError:
            pass
        else:
            raise AssertionError("resolve_rom_path failed to reject missing explicit rom path")
        adj = tmp_path / "rom.bin"
        adj.write_bytes(b"rom")
        assert resolve_rom_path(fake_emu, None) == adj
    print("CX16 harness_smoke.py --selftest: PASS")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", nargs="?", default="boot_title", choices=SCENARIOS)
    parser.add_argument("--selftest", action="store_true")
    parser.add_argument(
        "--x16emu",
        type=str,
        default=os.environ.get("X16EMU", "x16emu"),
    )
    parser.add_argument(
        "--rom",
        type=str,
        default=os.environ.get("X16ROM", ""),
    )
    args = parser.parse_args()

    if args.selftest:
        return selftest()

    x16emu_path = Path(args.x16emu)
    if x16emu_path.is_file():
        x16emu = x16emu_path
    else:
        which = shutil.which(args.x16emu)
        if which:
            x16emu = Path(which)
        else:
            print(f"error: x16emu not found ({args.x16emu})", file=sys.stderr)
            return 1

    try:
        rom = resolve_rom_path(x16emu, Path(args.rom) if args.rom else None)
    except (FileNotFoundError, RuntimeError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    sym_path = BUILD_CX16 / "main.sym"
    if not sym_path.is_file():
        print(f"error: {sym_path} missing (run make buildcx16)", file=sys.stderr)
        return 1
    syms = _load_symbols(sym_path)

    with tempfile.TemporaryDirectory(prefix=f"moria8_cx16_{args.scenario}_") as tmp:
        workdir = Path(tmp)
        _populate_workdir(workdir)

        def _on_alarm(signum: int, frame: object) -> None:
            raise TimeoutError(f"scenario {args.scenario} timed out (>25s)")

        signal.signal(signal.SIGALRM, _on_alarm)
        signal.alarm(25)
        try:
            if args.scenario == "save_reboot_load":
                lines, asserts, failures = _run_save_reboot_load(x16emu, rom, workdir, syms)
            else:
                tb = X16Bench(x16emu, rom, workdir, syms)
                try:
                    tb.start()
                    SCENARIO_FUNCS[args.scenario](tb)
                finally:
                    tb.close()
                lines = tb.output_lines
                asserts = tb.asserts
                failures = tb.failures
        finally:
            signal.alarm(0)

    for line in lines:
        if line.startswith("ASSERT "):
            print(line)
        elif line.startswith("RETRY EXHAUSTED"):
            failures += 1
            print(f"HARNESS {line}")
    print(f"RESULT {asserts} asserts {failures} failures")
    if "SCENARIO DONE" not in lines:
        print("HARNESS scenario did not print SCENARIO DONE")
        for line in lines[-20:]:
            print(f"HARNESS-OUT {line}")
        return 1
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
