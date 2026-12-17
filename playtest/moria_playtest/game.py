"""Game driver: one-key sync, observation, mode detection, seeding (§6.3, §6.4, §6.7).

The only input checkpoint is the entry of ``input_get_key``. At every stop the
driver reads one batched observation, classifies the UI mode, and feeds exactly
one key by writing the KERNAL keyboard buffer (C64 ``$0277``/``$C6``, Plus/4
``$0527``/``$EF``). Feeding at the entry means the game's poll loop runs once
per key, which keeps ``zp_entropy`` (mixed into ``rng_seed``) deterministic.
"""

from __future__ import annotations

import hashlib
import re
import time
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Callable

from .abi import Abi
from .ports import C64, Port
from .screen import ROWS, decode_rows
from .vice import (CMD_MEM_SET, CMD_REGISTERS_SET, RESP_CHECKPOINT_INFO, StopInfo, ViceMonitor,
                   ViceTimeout, parse_checkpoint, write_png)

# KERNAL entry points that only run on a crash or reset, per port
# (ports.Port.crash_entries); the C64's are named here for the M0 report.
KERNAL_RESET, KERNAL_NMI_WARM = C64.crash_entries

STACK_PAGE = 0x0100
PAL_CYCLES_PER_SECOND = C64.cycles_per_second

KEY_RETURN = 0x0D
ITEM_PROMPT = re.compile(
    r"(?:which (?:item|potion|scroll|food|wand|staff|book)\?? \(a-|Which item\? \(a-[a-v], \?-list)"
)   # "Quaff which potion (a-c)?" or CP/M "Wear which item (a-v)? (a-c, ?-list) "
# Spells and prayers (core/6502/huffman_data.s PM_YOU_PRAY/PM_YOU_CAST/IGS_PROMPT,
# PM_FOOTER_PRAY/PM_FOOTER_CAST): book choice, spell choice, and the "?" list.
SPELL_BOOK_PROMPT = re.compile(r"^(?:Prayer book|Spell book|Study which book|Use which (?:spell|prayer) book\?) \(a-")
SPELL_WHICH_PROMPT = re.compile(r"^(?:Pray|Cast|Recite) which(?: (?:spell|prayer))?\?? \(a-", re.I)
SPELL_LIST_TITLES = ("Prayer Book", "Mage Book")   # core/6502/player_magic_select_overlay.s
SPELL_LEARN_TITLE, SPELL_LEARN_PROMPT = "Study", "Learn which? (a-"   # the Mage-book Study list (M5d)
SPELL_LEARN_PROMPT_RE = re.compile(r"^Learn which spell \(a-")
KEY_SPACE = 0x20
KEY_RUNSTOP = 0x03
GENOCIDE_PROMPT = "Type?"   # eff_genocide (core/6502/player_magic_execute_overlay.s): the letter to wipe out


class Mode(str, Enum):
    COMMAND = "COMMAND"
    DISMISS = "DISMISS"
    CHARGEN = "CHARGEN"
    DEATH = "DEATH"
    DIRECTION = "DIRECTION"   # get_direction_target (added for M2 doors)
    STORE = "STORE"           # store screen (ui_store.s): menu and buy prompts
    ITEM = "ITEM"             # "Wear which item (a-v)?" and its "?" item list (M3 round 13)
    SPELL = "SPELL"           # book prompt, "Pray which?" and its "?" list (core/6502/player_magic.s, M5b)
    GENOCIDE = "GENOCIDE"     # Genocide's "Type?": a creature letter, removed from the level (2026-11-05)
    LOOK = "LOOK"             # CP/M interactive look cursor (ovl_ui_look)
    UNKNOWN = "UNKNOWN"


# Store prompts (core/6502/ui_store.s), checked in order; the menu is the default.
STORE_STAGES = (
    ("buy_confirm", "Buy? (Y/N)"),
    ("buy_which", "Buy which item?"),
    ("message", "You cannot afford that."),
    ("message", "Your pack is full."),
    ("message", "You can't carry that much weight."),   # VMS weight limit (2026-11-13)
    ("message", "Get out of my store!"),
    ("haggle", "Your offer?"),
    ("haggle", "Take it? (Y/N)"),
)

CHARGEN_STAGES = (
    ("title", "N)ew  L)oad"),
    ("title", "N)ew      L)oad"),
    ("race", "Choose your race"),
    ("stats", "Roll Statistics"),
    ("class", "Choose your class"),
    ("name", "Enter your name"),
    ("sex", "Choose your sex"),
)


class GameFault(Exception):
    """A game-side failure the auditor files as a finding."""

    def __init__(self, kind: str, detail: str, pc: int | None = None) -> None:
        super().__init__(f"{kind}: {detail}")
        self.kind = kind
        self.detail = detail
        self.pc = pc


class EmulatorUnresponsive(Exception):
    """The 60 s response/resume budget expired; the emulator must be killed."""


@dataclass
class Observation:
    step: int
    pc: int
    sp: int
    port01: int
    ret: int
    overlay: int
    zp: bytes
    player: bytes
    monsters: bytes
    screen: bytes
    rows: list[str]
    mode: Mode = Mode.UNKNOWN
    stage: str = ""
    abi: Abi | None = field(default=None, repr=False)

    def zp8(self, label: str) -> int:
        assert self.abi is not None
        return self.zp[getattr(self.abi, label)]

    def zp16(self, label: str) -> int:
        assert self.abi is not None
        addr = getattr(self.abi, label)
        return self.zp[addr] | (self.zp[addr + 1] << 8)

    @property
    def dlvl(self) -> int:
        return self.zp8("zp_player_dlvl")

    @property
    def clvl(self) -> int:
        return self.zp8("zp_player_lvl")

    @property
    def hp(self) -> int:
        value = self.zp16("zp_player_hp_lo")
        return value - 0x10000 if value & 0x8000 else value  # negative at death

    @property
    def mhp(self) -> int:
        return self.zp16("zp_player_mhp_lo")

    @property
    def pos(self) -> tuple[int, int]:
        return self.zp8("zp_player_x"), self.zp8("zp_player_y")

    @property
    def turn(self) -> int:
        if self.abi is not None and hasattr(self.abi, "zp_turn_lo"):
            return self.zp16("zp_turn_lo")
        return self.step

    @property
    def game_flags(self) -> int:
        return self.zp8("zp_game_flags")

    @property
    def rng(self) -> bytes:
        assert self.abi is not None
        return self.zp[self.abi.zp_rng_0:self.abi.zp_rng_0 + 4]

    @property
    def jiffies(self) -> int:
        """The KERNAL jiffy clock: 24-bit, big endian; pauses while IRQs are masked."""
        assert self.abi is not None
        at = self.abi.consts.get("KERNAL_JIFFY")
        return int.from_bytes(self.zp[at:at + 3], "big") if at is not None else 0

    @property
    def xp(self) -> int:
        assert self.abi is not None
        base = self.abi.PL_XP_0
        return int.from_bytes(self.player[base:base + 3], "little")

    @property
    def max_xp(self) -> int:
        """The peak experience (PL_MAX_XP), which Restore Life Levels restores."""
        assert self.abi is not None
        base = self.abi.PL_MAX_XP_0
        return int.from_bytes(self.player[base:base + 3], "little")

    def summary(self) -> dict[str, object]:
        return {"step": self.step, "mode": self.mode.value, "stage": self.stage,
                "dlvl": self.dlvl, "clvl": self.clvl, "hp": self.hp, "mhp": self.mhp,
                "pos": list(self.pos), "xp": self.xp, "overlay": self.overlay,
                "sp": self.sp, "jiffies": self.jiffies}


def genocide_prompt(obs: Observation, abi: Abi) -> bool:
    """Genocide's "Type?" (eff_genocide): on row 0, or on the C128 on row 1
    under the read prompt it came from. Its key wait is eff_genocide's own
    (the return is its ``jsr hal_input_get_key``, +10), so a "Type?" left on
    the screen under a later prompt is not taken for it."""
    if obs.rows[0].strip().startswith("Which type of monster?"):
        return True
    if GENOCIDE_PROMPT not in (obs.rows[0].strip(), obs.rows[1].strip()):
        return False
    starts = abi.all_symbols.get("eff_genocide") or []
    if not starts:
        return obs.rows[0].strip() == GENOCIDE_PROMPT
    return any(0 <= obs.ret - start < 16 for start in starts)


def message_text(obs: Observation) -> str:
    """Join message rows 0-1: preserve 40-col mid-word hard-wrap when row 0 is full,
    otherwise collapse trailing pad spaces so 24-col VIC-20 word-wraps read cleanly."""
    r0, r1 = obs.rows[0], obs.rows[1]
    if len(r0) >= 40 and len(r0.rstrip()) == len(r0):
        return r0 + r1.rstrip()
    return " ".join(part for part in (r0.strip(), r1.strip()) if part)


def classify(obs: Observation, abi: Abi, command_ret: int,
             resident_prompts: dict[int, str] | None = None) -> tuple[Mode, str]:
    """Screen text and game state first; the call stack only as a resident-code hint.

    ``resident_prompts`` maps return addresses inside resident code (never an
    overlay, so unambiguous) to stage names for prompts that M0-M2 do not
    handle yet; they stay UNKNOWN (cancelled) but are labelled.
    """
    screen = "\n".join(obs.rows)
    if "* You have died *" in screen or "* Total Winner *" in screen or "Rest In Peace" in screen:
        return Mode.DEATH, "tombstone"
    if obs.game_flags & abi.GAME_FLAG_OVER and "Disk Setup" in obs.rows[0]:
        return Mode.DEATH, "disk_setup"  # score save asks for a save drive
    # The status line must sit on hal_layout_status_row (row 21). If a screen
    # bug scrolls it onto another row at the command loop (e.g. Plus/4 drive
    # output on 2026-11-17), flag status_row_shifted so the auditor fails the
    # run with cls="game" instead of masking corrupted geometry.
    if obs.ret == command_ret:
        status_row = abi.hal_layout_status_row
        if "LV:" in obs.rows[status_row] and "DL:" in obs.rows[status_row]:
            return Mode.COMMAND, "command"
        if any("LV:" in row and "DL:" in row for i, row in enumerate(obs.rows) if i != status_row):
            return Mode.UNKNOWN, "status_row_shifted"
    if any(marker in row for row in obs.rows[:2] for marker in ("-more-", "--more--")):
        return Mode.DISMISS, "more"
    if "B)uy  S)ell  Q)uit" in screen:
        for stage, marker in STORE_STAGES:
            if marker in screen:
                return Mode.STORE, stage
        return Mode.STORE, "menu"
    if "Character Info" in screen and "Press any key" in screen:
        return Mode.DISMISS, "info"  # end of chargen, or SHIFT+C in play
    for stage, marker in CHARGEN_STAGES:
        if marker in screen:
            return Mode.CHARGEN, stage
    if "Press any key" in screen:
        return Mode.DISMISS, "anykey"
    prompt = message_text(obs)
    if SPELL_BOOK_PROMPT.search(obs.rows[0]) or SPELL_BOOK_PROMPT.search(prompt):
        return Mode.SPELL, "book"
    if SPELL_WHICH_PROMPT.search(obs.rows[0]) or SPELL_WHICH_PROMPT.search(prompt):
        return Mode.SPELL, "which"
    if SPELL_LEARN_PROMPT_RE.search(obs.rows[0]) or SPELL_LEARN_PROMPT_RE.search(prompt):
        return Mode.SPELL, "learn_prompt"
    bottom = obs.rows[abi.hal_layout_screen_rows - 1]   # the list's prompt (player_magic_select_overlay.s)
    if obs.rows[0].strip() in SPELL_LIST_TITLES and SPELL_WHICH_PROMPT.search(bottom.strip()):
        return Mode.SPELL, "list"
    if obs.rows[0].strip() == SPELL_LEARN_TITLE and bottom.strip().startswith(SPELL_LEARN_PROMPT):
        return Mode.SPELL, "learn"
    if "Lv    MP    Fail  Status" in obs.rows[1] and obs.rows[22].strip().startswith("Choose letter (a-"):
        if any(row.rstrip().endswith("Available") for row in obs.rows[3:22]):
            return Mode.SPELL, "learn"
        return Mode.SPELL, "list"
    if genocide_prompt(obs, abi):
        return Mode.GENOCIDE, "type"
    if obs.rows[0].strip().startswith(("Direction?", "Which direction?")):
        return Mode.DIRECTION, "direction"
    if ITEM_PROMPT.search(prompt):
        return Mode.ITEM, "which"
    row0 = obs.rows[0].strip()
    if row0.startswith(("Inventory", "Equipment", "Select an item (a-")):
        # The "?" list at an item prompt (no "Press any key"): Take off's is
        # the equipment's. As Mode.UNKNOWN, a drained clvl 27 Human Priest's
        # take-off for food was cancelled each time and it starved (C64
        # Balrog, 2026-11-21).
        return Mode.ITEM, "list"
    row0 = obs.rows[0].strip()
    if row0.startswith(("You (@) are here", "You see ", "Entrance to ")):
        return Mode.LOOK, "look"
    if obs.game_flags & abi.GAME_FLAG_OVER:
        return Mode.DEATH, "other"
    stage = (resident_prompts or {}).get(obs.ret, "")
    return (Mode.DIRECTION if stage == "direction" else Mode.UNKNOWN), stage


def derive_rng(seed: int, phase: int) -> bytes:
    raw = hashlib.sha256(f"moria8-playtest:{seed}:{phase}".encode()).digest()[:4]
    return raw if any(raw) else b"\xa5\x00\x00\x00"


_VSF_MAGIC = b"VICE Snapshot File\x1a"
_VSF_VERSION_MAGIC = b"VICE Version\x1a"
_CPU_SNAPSHOT_MODULES = frozenset((
    b"MAINCPU".ljust(16, b"\x00"),
    b"MAINVIC20CPU".ljust(16, b"\x00"),
))


def snapshot_cpu_clock(path: Path) -> int:
    """Main CPU cycle counter from a VICE snapshot's CPU module.

    The binary monitor exposes only LIN/CYC (position within a frame), so the
    snapshot is the one exact, deterministic source of emulated time.
    """
    file_size = path.stat().st_size
    with path.open("rb") as fh:
        hdr = fh.read(37)
        if len(hdr) < 37 or not hdr.startswith(_VSF_MAGIC):
            raise RuntimeError(f"invalid VSF header in {path}")
        if fh.read(len(_VSF_VERSION_MAGIC)) == _VSF_VERSION_MAGIC:
            fh.seek(8, 1)   # 4-byte version + 4-byte svn revision (21-byte block)
        else:
            fh.seek(37)
        while True:
            mod = fh.read(22)
            if len(mod) < 22:
                break
            mod_start = fh.tell() - 22
            size = int.from_bytes(mod[18:22], "little")
            if size < 22 or mod_start + size > file_size:
                break
            if mod[:16] in _CPU_SNAPSHOT_MODULES and size >= 30:
                # 16-byte name, major, minor, 32-bit size, then the 64-bit CLK.
                clk = fh.read(8)
                if len(clk) == 8:
                    return int.from_bytes(clk, "little")
                break
            fh.seek(size - 22, 1)
    raise RuntimeError(f"no MAINCPU module in {path}")


def find_jsr(code: bytes, base: int, target: int | tuple[int, ...]) -> int:
    """Address just after the first ``JSR`` to ``target`` (or any of several) in ``code``."""
    targets = target if isinstance(target, tuple) else (target,)
    found = [index for t in targets for index in (code.find(bytes([0x20, t & 0xFF, t >> 8])),) if index >= 0]
    if not found:
        raise RuntimeError(f"JSR {'/'.join(f'${t:04X}' for t in targets)} not found after ${base:04X}")
    return base + min(found) + 3


class Game:
    """Drives one VICE process at the ``input_get_key`` sync point."""

    def __init__(self, monitor: ViceMonitor, abi: Abi, workdir: Path, *,
                 resume_budget: float = 60.0, hang_emulated_seconds: float = 300.0,
                 poll_interval: float = 1.0, port: Port = C64) -> None:
        self.mon = monitor
        self.abi = abi
        self.port = port
        self.clock_path = workdir / "clock.vsf"
        self.resume_budget = resume_budget
        self.hang_emulated_seconds = hang_emulated_seconds
        self.poll_interval = poll_interval
        self.ram = 0
        self.io = 0
        self.reg_ids: dict[str, int] = {}
        self.input_cp = -1
        self.input_cps: dict[int, int] = {}   # checkpoint -> key entry address
        self.crash_cps: dict[int, int] = {}
        self.seed_cp: int | None = None
        # checkpoint -> called at that stop before resuming (disk.py fault injection)
        self.stop_hooks: dict[int, Callable[[StopInfo], None]] = {}
        self.seed: int = 0
        self.step = 0
        self.keylog: list[int] = []
        self.command_ret = 0
        self.resident_prompts: dict[int, str] = {}
        self.seed_site = 0
        self.key_exits: dict[int, int] = {}   # key-wait stop -> its ``sta igk_key`` exit (key_feed "return")
        self.color_index: dict[int, int] = {}
        self.screen_bank = 0
        self.map_bank = 0
        self.last: Observation | None = None
        self.catch_up = 0.0   # wall seconds the next press may add (undump, Port.undump_catch_up)
        self.stats = {"resumes": 0, "interrupts": 0, "false_crash_hits": 0,
                      "max_resume_wall": 0.0, "max_resume_jiffies": 0}

    # -- setup ------------------------------------------------------------

    def arm(self, crash: bool = True) -> None:
        """(Re-)arm checkpoints; required after connect, undump, or restart.
        ``crash=False`` leaves the KERNAL crash entries unarmed (``arm_crash``)."""
        mon = self.mon
        self.ram = mon.bank("ram")
        self.io = mon.bank("io")
        self.screen_bank = mon.bank(self.port.screen_bank)
        self.map_bank = mon.bank(self.port.map_bank)
        self.reg_ids = mon.load_register_ids()
        for cp in mon.checkpoint_list():
            mon.checkpoint_delete(cp.number)
        self.input_cps = {mon.checkpoint_set(addr): addr for addr in self.key_stops()}
        self.input_cp = next(iter(self.input_cps))
        self.crash_cps = {}
        if crash:
            self.arm_crash()
        self.seed_cp = None
        self.stop_hooks = {}   # their checkpoints were deleted above

    def arm_crash(self) -> None:
        self.crash_cps = {self.mon.checkpoint_set(addr): addr for addr in self.port.crash_entries}

    def key_entries(self) -> tuple[int, ...]:
        return tuple(getattr(self.abi, name) for name in self.port.key_entries)

    def key_stops(self) -> tuple[int, ...]:
        """Where the driver stops for a key. A KERNAL-buffer port stops at the
        key routines' entries. A port fed by return (the C128) stops inside
        each routine's wait loop, at the ``beq`` back to the poll followed by
        ``sta igk_key; pla``: the routine's own work at entry (the C128's
        c128_restore_runtime_vectors, which puts back the MMU mode and the
        common-RAM map helpers) has run as it does for a pressed key. Jumping
        from the entry to the exit skipped it, and the game ran into data
        (M6 C128 round m6d: 19 hangs with the PC in tables and zero page).
        Before the game is loaded (a cold boot) the loops cannot be found:
        the entries until boot() has found them."""
        if self.port.key_feed != "return":
            return self.key_entries()
        stops: dict[int, int] = {}
        loop_exit = bytes([0x8D, self.abi.igk_key & 0xFF, self.abi.igk_key >> 8, 0x68])
        for entry in self.key_entries():
            code = self.mon.mem_get(entry, 128, self.ram)
            at = code.find(loop_exit)
            if at < 2 or code[at - 2] != 0xF0:   # BEQ back to the poll
                return self.key_entries()
            stops[entry + at - 2] = entry + at
        self.key_exits = stops
        return tuple(stops)

    def resolve_sites(self) -> None:
        """Find return/seed addresses by scanning resident code (needs a booted game)."""
        abi = self.abi
        entries = self.key_entries()
        code = self.mon.mem_get(abi.input_get_command, 64, self.ram)
        self.command_ret = find_jsr(code, abi.input_get_command, entries) - 1
        self.resident_prompts = {}
        offset = self.command_ret + 1 - abi.input_get_command
        try:   # the C64's run direction; the C128 reads it elsewhere
            run_ret = find_jsr(code[offset:], self.command_ret + 1, entries) - 1
            self.resident_prompts[run_ret] = "run_direction"
        except RuntimeError:
            pass
        code = self.mon.mem_get(abi.get_direction_target, 64, self.ram)
        direction_ret = find_jsr(code, abi.get_direction_target, entries) - 1
        self.resident_prompts[direction_ret] = "direction"
        self.resolve_seed_site()
        if self.port.color_table:
            native = self.mon.mem_get(abi.all_symbols[self.port.color_table][0], 16, self.ram)
            self.color_index = {}
            for index, value in enumerate(native):
                self.color_index.setdefault(value & self.port.color_mask, index)

    def resolve_seed_site(self) -> None:
        """The new game's ``JSR rng_seed``, where seed_title's reseed lands."""
        code = self.mon.mem_get(self.abi.game_new_start, 160, self.ram)
        self.seed_site = find_jsr(code, self.abi.game_new_start, self.abi.rng_seed)

    # -- observation ------------------------------------------------------

    def observe(self, stop: StopInfo) -> Observation:
        mon, abi = self.mon, self.abi
        regs = stop.registers or mon.registers()
        sp = regs.get(self.reg_ids.get("SP", 4), 0)
        if stop.pc in self.key_exits:   # inside a wait loop: the entry's stack, before its pushes
            sp = (sp + self.port.key_wait_pushes) & 0xFF
        port01 = regs.get(self.reg_ids.get("01", 56), 0)
        ids = [
            mon.send_mem_get(0x0000, 256, self.ram),
            mon.send_mem_get(STACK_PAGE, 256, self.ram),
            mon.send_mem_get(abi.player_data, abi.PL_STRUCT_SIZE, self.ram),
            mon.send_mem_get(abi.monster_table, abi.MAX_MONSTERS * abi.MONSTER_ENTRY_SIZE, self.ram),
            None if self.port.screen_decoder else
            mon.send_mem_get(getattr(abi, self.port.screen_const), self.port.screen_cols * ROWS,
                             self.screen_bank),
            mon.send_mem_get(abi.current_overlay, 1, self.ram),
        ]
        zp = mon.recv_mem_get(ids[0], 256)
        stack = mon.recv_mem_get(ids[1], 256)
        player = mon.recv_mem_get(ids[2], abi.PL_STRUCT_SIZE)
        monsters = mon.recv_mem_get(ids[3], abi.MAX_MONSTERS * abi.MONSTER_ENTRY_SIZE)
        screen = (self.read_screen() if ids[4] is None
                  else mon.recv_mem_get(ids[4], self.port.screen_cols * ROWS))
        overlay = mon.recv_mem_get(ids[5], 1)[0]
        ret = stack[(sp + 1) & 0xFF] | (stack[(sp + 2) & 0xFF] << 8)
        obs = Observation(self.step, stop.pc, sp, port01, ret, overlay, zp, player, monsters,
                          screen, decode_rows(screen, self.port.screen_cols), abi=abi)
        obs.mode, obs.stage = classify(obs, abi, self.command_ret, self.resident_prompts)
        self.last = obs
        return obs

    def read_screen(self) -> bytes:
        """The screen as C64 screen codes, for a port that keeps it otherwise
        (``Port.screen_decoder``)."""
        raise NotImplementedError(self.port.screen_decoder)

    def colors(self) -> bytes:
        """The screen's colours as C64 colour indexes (white where a port's
        colour has no C64 index)."""
        port = self.port
        raw = self.mon.mem_get(getattr(self.abi, port.color_const), port.screen_cols * ROWS,
                               self.mon.bank(port.color_bank))
        if not port.color_table:
            return bytes(c & 0x0F for c in raw)
        return bytes(self.color_index.get(c & port.color_mask, 1) for c in raw)

    def cpu_clock(self) -> int:
        """Exact emulated cycle count (costs one snapshot dump; CPU must be stopped)."""
        self.clock_path.parent.mkdir(parents=True, exist_ok=True)
        self.mon.dump(str(self.clock_path.resolve()), save_roms=False, save_disks=False)
        return snapshot_cpu_clock(self.clock_path)

    def ram_hash(self) -> str:
        # A full 0x0000-0xffff request reports length 0, so read two halves.
        ram = self.mon.mem_get(0x0000, 0x8000, self.ram) + self.mon.mem_get(0x8000, 0x8000, self.ram)
        return hashlib.sha256(ram).hexdigest()

    # -- running ----------------------------------------------------------

    def boot(self) -> Observation:
        """From a fresh VICE process: arm, run to the title menu, resolve sites."""
        # VICE runs from launch, and a cartridge reaches the title's key wait
        # ~5 ms of warp after the monitor is armed: on a loaded host the game
        # passed input_get_key before its checkpoint was set and waited for a
        # key forever (2026-11-13, plus4-cart, PC $1942 and $DC02). Booted
        # again from reset (which runs it), the checkpoints are in place; the
        # crash entries wait for the title, as a cold boot runs the KERNAL's
        # reset code (the C64's $FCE2, the C128's $FF3D).
        self.arm(crash=not self.port.cartridge)
        if self.port.cartridge:
            self.mon.reset()
        else:
            self.mon.resume()
        wall0 = time.monotonic()
        saved_hang = self.hang_emulated_seconds
        self.hang_emulated_seconds = max(saved_hang, self.port.boot_emulated_seconds)
        try:
            obs = self._run_to_input(wall0)
            while not self.game_loaded():
                # A boot loader ran over the game's addresses: not a key wait.
                self.step -= 1
                self.mon.resume()
                obs = self._run_to_input(wall0)
            if not self.crash_cps:
                self.arm_crash()
            if self.port.key_feed == "return" and obs.pc not in self.key_exits:
                # The game is loaded now: stop in the wait loop instead (key_stops),
                # the same key wait, not a new step.
                self.arm()
                self.mon.resume()
                obs = self._run_to_input(time.monotonic())
                self.step -= 1
        finally:
            self.hang_emulated_seconds = saved_hang
        self.resolve_sites()
        return self.observe(StopInfo(pc=obs.pc, registers=self.mon.registers()))

    def game_loaded(self) -> bool:
        """The game's own code is in memory: its command reader calls a key
        routine, as ``resolve_sites`` needs. A boot loader runs over the
        game's addresses first (the C128's bootart128, $2800-$5930), and when
        one of its instructions starts where a key routine will be, the stop
        there is not the title's key wait: every C128 boot of 2026-11-13's
        d528b8f stopped in bootart128 at input_get_key_fast's $2975 and
        failed in resolve_sites (31 runs)."""
        code = self.mon.mem_get(self.abi.input_get_command, 64, self.ram)
        return any(bytes([0x20, e & 0xFF, e >> 8]) in code for e in self.key_entries())

    def _run_to_input(self, wall0: float) -> Observation:
        mon = self.mon
        self.stats["resumes"] += 1
        clock0: int | None = None
        while True:
            remaining = self.resume_budget - (time.monotonic() - wall0)
            if remaining <= 0:
                raise EmulatorUnresponsive(f"no input stop within {self.resume_budget:.0f}s wall")
            try:
                stop = mon.wait_stop(timeout=min(self.poll_interval, remaining))
            except ViceTimeout:
                clock0, caught = self._interrupt_and_check(clock0)
                if caught is None:
                    continue
                stop = caught
            if stop.jam:
                raise GameFault("crash", f"CPU JAM at ${stop.pc:04X}", stop.pc)
            if stop.checkpoint in self.input_cps:
                self.step += 1
                jiffies0 = self.last.jiffies if self.last else None
                obs = self.observe(stop)
                wall = time.monotonic() - wall0
                self.stats["max_resume_wall"] = max(self.stats["max_resume_wall"], wall)
                if jiffies0 is not None:
                    self.stats["max_resume_jiffies"] = max(self.stats["max_resume_jiffies"],
                                                           (obs.jiffies - jiffies0) % (1 << 24))
                return obs
            if stop.checkpoint is not None and stop.checkpoint == self.seed_cp:
                self._apply_seed()
            elif stop.checkpoint in self.stop_hooks:
                self.stop_hooks[stop.checkpoint](stop)
            elif stop.checkpoint in self.crash_cps:
                rom = self._rom_status(stop)
                if rom is not None:
                    raise GameFault("crash", f"KERNAL ${stop.pc:04X} entered with ROM visible ({rom})", stop.pc)
                self.stats["false_crash_hits"] += 1
            mon.resume()

    def _rom_status(self, stop: StopInfo) -> str | None:
        """How the KERNAL ROM shows as visible at a crash entry, or None when
        banked RAM code is running at that address instead."""
        if self.port.rom_status == "ted":   # TED $FF13 bit 0 reads 1 with the ROM selected
            ff13 = self.mon.mem_get(0xFF13, 1, self.io)[0]
            return f"$FF13=${ff13:02X}" if ff13 & 0x01 else None
        if self.port.rom_status == "mmu":   # C128 MMU configuration: bits 5-4 clear map the KERNAL
            cr = self.mon.mem_get(0xD500, 1, self.io)[0]
            return None if cr & 0x30 else f"$D500=${cr:02X}"
        regs = stop.registers or self.mon.registers()
        port01 = regs.get(self.reg_ids.get("01", 56), 0)   # $01 bit 1, HIRAM
        return f"$01=${port01:02X}" if port01 & 0x02 else None

    def _interrupt_and_check(self, clock0: int | None) -> tuple[int, StopInfo | None]:
        """Stop the CPU briefly during a long resume and check emulated time.

        The first interrupt records the clock; a later one raises a ``hang``
        when more than ``hang_emulated_seconds`` of emulated time has passed
        since then without reaching an input stop.

        A checkpoint that fired as the wait timed out is returned as the stop
        it is: discarding its event with the interrupt's own and resuming ran
        the CPU on past the input stop into the key-wait loop (M4 rounds
        65-74: three false ``hang`` findings under 32 parallel emulators,
        each with the PC in that loop).
        """
        mon = self.mon
        self.stats["interrupts"] += 1
        mon.ping()
        hits = [cp.number for event in mon.drain_events() if event.kind == RESP_CHECKPOINT_INFO
                for cp in (parse_checkpoint(event.body),) if cp.hit]
        regs = mon.registers()
        pc = regs.get(self.reg_ids.get("PC", 3), 0)
        if hits or pc in self.input_cps.values():
            self.stats["caught_stops"] = self.stats.get("caught_stops", 0) + 1
            at_entry = next((cp for cp, addr in self.input_cps.items() if addr == pc), self.input_cp)
            return (clock0 or 0), StopInfo(pc=pc, checkpoint=hits[-1] if hits else at_entry, registers=regs)
        clock = self.cpu_clock()
        if clock0 is None:
            clock0 = clock
        elapsed = (clock - clock0) / self.port.cycles_per_second
        if elapsed > self.hang_emulated_seconds:
            raise GameFault("hang", f"no input stop for {elapsed:.0f}+ emulated seconds", pc)
        mon.resume()
        return clock0, None

    def press(self, key: int) -> Observation:
        """Feed exactly one key at the current input stop and run to the next one."""
        if not self.catch_up:
            return self._press(key)
        extra, self.catch_up = self.catch_up, 0.0
        saved = self.mon.response_timeout, self.resume_budget
        self.mon.response_timeout, self.resume_budget = saved[0] + extra, saved[1] + extra
        try:
            return self._press(key)
        finally:
            self.mon.response_timeout, self.resume_budget = saved

    def _press(self, key: int) -> Observation:
        mon = self.mon
        if self.port.key_feed == "return":
            assert self.last is not None   # stopped at a key entry
            exit_pc = self.key_exits[self.last.pc]
            ids = [(mon.send_mem_set(self.abi.igk_key, bytes([key]), self.ram), CMD_MEM_SET),
                   (mon.send_registers_set({self.reg_ids["A"]: key, self.reg_ids["PC"]: exit_pc}),
                    CMD_REGISTERS_SET)]
        else:
            ids = [(mon.send_mem_set(self.abi.KERNAL_KEYD, bytes([key]), self.ram), CMD_MEM_SET),
                   (mon.send_mem_set(self.abi.KBDBUF_COUNT, b"\x01", self.ram), CMD_MEM_SET)]
        resume_id = mon.send_resume()
        wall0 = time.monotonic()
        for request_id, command in ids:
            mon.wait(request_id, command)
        mon.finish_resume(resume_id)
        self.keylog.append(key)
        return self._run_to_input(wall0)

    # -- seeding ----------------------------------------------------------

    def rng_addr(self) -> int:
        syms = getattr(self.abi, "all_symbols", None)
        if syms and "zp_rng_0" in syms:
            return syms["zp_rng_0"][0]
        return self.abi.zp_rng_0

    def seed_title(self, seed: int) -> None:
        """At the title stop: seed the RNG used by chargen, and arm the new-game reseed."""
        self.seed = seed
        self.mon.mem_set(self.rng_addr(), derive_rng(seed, 0), self.ram)
        self.seed_cp = self.mon.checkpoint_set(self.seed_site)

    def _apply_seed(self) -> None:
        self.mon.mem_set(self.rng_addr(), derive_rng(self.seed, 1), self.ram)
        if self.seed_cp is not None:
            self.mon.checkpoint_delete(self.seed_cp)
        self.seed_cp = None

    # -- snapshots --------------------------------------------------------

    def screenshot(self, path: Path) -> bool:
        """The screen as a PNG where the emulator gives its display (VICE; the
        C128's 80-column VDC); False on the MAME and X16 ports."""
        if self.port.backend != "vice":
            return False
        if self.port.screen_bank == "vdc":
            self.vdc_screenshot(path)
        elif self.port.color_bank == "io":
            self.vic_screenshot(path)
        else:
            self.mon.screenshot(path)   # the Plus/4's TED: VICE's picture, which may lag in warp
        return True

    def vic_screenshot(self, path: Path, border: int = 32) -> None:
        """The C64's screen drawn from its RAM: VICE's picture lags in warp,
        which skips frames (a whole menu behind, 2026-11-12). The character
        set where the VIC-II finds it (CIA 2's bank, $D018; the character ROM
        in banks 0 and 2), screen and colour RAM, $D020/$D021, VICE's palette."""
        mon, cols = self.mon, self.port.screen_cols
        io = mon.bank("io")
        dd00, d018 = mon.mem_get(0xDD00, 1, io)[0], mon.mem_get(0xD018, 1, io)[0]
        frame, back = (c & 0x0F for c in mon.mem_get(0xD020, 2, io))
        base, chars = (3 - (dd00 & 3)) * 0x4000, ((d018 >> 1) & 7) * 0x800
        if base in (0x0000, 0x8000) and chars in (0x1000, 0x1800):
            font = mon.mem_get(0xD000 + chars - 0x1000, 0x800, mon.bank("rom"))
        else:
            font = mon.mem_get(base + chars, 0x800, self.ram)
        screen = mon.mem_get(getattr(self.abi, self.port.screen_const), cols * ROWS, mon.bank(self.port.screen_bank))
        colours = mon.mem_get(getattr(self.abi, self.port.color_const), cols * ROWS, io)
        palette = mon.palette()
        edge = palette[frame] * (cols * 8 + 2 * border)
        lines = [b"\0" + edge] * border
        for row in range(ROWS):
            for y in range(8):
                line = bytearray(b"\0" + palette[frame] * border)
                for col in range(cols):
                    at = row * cols + col
                    bits, fg = font[screen[at] * 8 + y], palette[colours[at] & 0x0F]
                    line += b"".join(fg if bits & (0x80 >> x) else palette[back] for x in range(8))
                lines.append(bytes(line + palette[frame] * border))
        lines += [b"\0" + edge] * border
        write_png(path, cols * 8 + 2 * border, ROWS * 8 + 2 * border, b"".join(lines))

    def vdc_screenshot(self, path: Path, charset: int = 0x2000) -> None:
        """The C128's 80 columns drawn from VDC RAM: VICE's VDC picture does not
        refresh in warp (black, or the power-on pattern, 2026-11-12). Screen
        and attribute RAM (bit 7 the second character set, bit 6 reverse, bits
        0-3 the RGBI colour) over the KERNAL's font at ``charset``, each
        scanline doubled for the VDC's tall pixels."""
        bank = self.mon.bank(self.port.screen_bank)
        cells = self.port.screen_cols * ROWS
        screen = self.mon.mem_get(getattr(self.abi, self.port.screen_const), cells, bank)
        attrs = self.mon.mem_get(getattr(self.abi, self.port.color_const), cells, bank)
        font = self.mon.mem_get(charset, 0x2000, bank)
        palette = self.mon.palette(vdc=True)
        black = palette[0]
        lines = []
        for row in range(ROWS):
            for y in range(8):
                line = bytearray(b"\0")
                for col in range(self.port.screen_cols):
                    at = row * self.port.screen_cols + col
                    attr = attrs[at]
                    bits = font[((screen[at] + (256 if attr & 0x80 else 0)) * 16 + y) % len(font)]
                    if attr & 0x40:
                        bits ^= 0xFF
                    fg = palette[attr & 0x0F]
                    line += b"".join(fg if bits & (0x80 >> x) else black for x in range(8))
                lines += [bytes(line), bytes(line)]
        write_png(path, self.port.screen_cols * 8, ROWS * 16, b"".join(lines))

    def dump(self, path: Path) -> None:
        if self.mon.mem_get(self.abi.KBDBUF_COUNT, 1, self.ram)[0] != 0:
            raise RuntimeError("refusing to snapshot with a non-empty keyboard buffer")
        path.parent.mkdir(parents=True, exist_ok=True)
        self.mon.dump(str(path.resolve()), save_roms=False, save_disks=True)
        for bank in self.port.snapshot_banks:
            number = self.mon.bank(bank)
            # A full 0x0000-0xffff request reports length 0, so two halves.
            path.with_suffix(f".{bank}").write_bytes(self.mon.mem_get(0x0000, 0x8000, number)
                                                     + self.mon.mem_get(0x8000, 0x8000, number))

    def undump(self, path: Path) -> Observation:
        """Load a snapshot taken at an input stop and re-observe without resuming."""
        pc = self.mon.undump(str(path.resolve()))
        self.mon.drain_events()
        self.catch_up = snapshot_cpu_clock(path) / 1e9 * self.port.undump_catch_up
        for bank in self.port.snapshot_banks:
            data = path.with_suffix(f".{bank}").read_bytes()
            self.mon.mem_set(0x0000, data[:0x8000], self.mon.bank(bank))
            self.mon.mem_set(0x8000, data[0x8000:], self.mon.bank(bank))
        self.arm()
        self.resolve_sites()  # classification needs the resident return sites
        if pc not in self.key_stops():
            raise RuntimeError(f"snapshot PC ${pc:04X} is not the input stop")
        self.keylog = []
        return self.observe(StopInfo(pc=pc, registers=self.mon.registers()))

    # -- scripted chargen ----------------------------------------------------

    @staticmethod
    def chargen_key(obs: Observation, name: str = "BOT", race: str = "H", klass: str = "A") -> int:
        """Scripted chargen through the real prompts (§6.4); default Half-Troll Warrior."""
        stage = obs.stage
        if stage == "title":
            return ord("N")
        if stage == "race":
            return ord(race)
        if stage in ("stats",):
            return KEY_RETURN
        if stage == "class":
            return ord(klass)
        if stage == "name":
            typed = obs.rows[4].strip()
            if len(typed) < len(name):
                return ord(name[len(typed)])
            return KEY_RETURN
        if stage == "sex":
            return ord("A")
        return KEY_SPACE
