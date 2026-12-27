"""What the driver needs to know about each port (§21.3).

The brain, goals and recorder are port-neutral: a port names its emulator,
disk and symbols, the source constants the ABI table checks, the KERNAL
addresses the driver writes keys to, and how a crash is told from banked RAM
code at a KERNAL address. Ports are added in §21.3's order.
"""

from __future__ import annotations

from dataclasses import dataclass, replace


@dataclass(frozen=True)
class Port:
    name: str                 # suite and command-line name; the C64's suites carry none
    emulator: str             # VICE binary
    out: str                  # build/<out>/ holds the program and its symbols
    program: str
    disk: str                 # build/<disk>, the shipping image
    disk_target: str          # the make target that writes it
    disk_files: dict[str, str]   # disk file -> the build output it is written from
    resource_args: tuple[str, ...]
    rom_env: tuple[tuple[str, str], ...]   # (environment variable, VICE option)
    required_roms: tuple[str, ...]         # rom_env variables a session refuses to run without
    consts: dict[str, tuple[str, int] | tuple[str, int, str]]     # port-owned .const values (abi.CONSTS)
    labels: dict[str, str]                 # port-owned labels' defining files (abi.LABELS)
    kernal: dict[str, int]    # KERNAL addresses, fixed by the ROM, not the game
    cycles_per_second: int    # the CPU clock a snapshot's MAINCPU counts
    crash_entries: tuple[int, ...]   # KERNAL code that only runs on a crash or reset
    rom_status: str           # how a crash entry is told from banked RAM code: "port01" | "ted" | "mmu"
    screen_bank: str = "ram"  # VICE monitor bank holding the text screen
    screen_const: str = "SCREEN_RAM"   # the ABI constant giving its address
    screen_cols: int = 40
    map_bank: str = "ram"     # VICE monitor bank holding MAP_BASE
    # "kernal": write the key to the KERNAL keyboard buffer at the input stop.
    # "return": return it through the key routine's own exit (``sta igk_key``
    # in its wait loop, Game.key_stops), for a port that scans the keyboard
    # matrix itself and has no buffer to write.
    key_feed: str = "kernal"
    key_entries: tuple[str, ...] = ("input_get_key",)   # every routine that waits for a key
    # Memory a VICE snapshot leaves out, saved beside it and written back on
    # undump: x128's snapshot has no VDC module, and a restored C128 showed
    # (and would read back) the VDC's power-on pattern.
    snapshot_banks: tuple[str, ...] = ()
    # The colours of the screen, for the dashboard's live view, which draws
    # C64 colour indexes: the bank and ABI constant of the port's colour
    # memory, and the game's own table from C64 index to native colour
    # (inverted at boot), with the bits of a native value that are colour.
    color_bank: str = "io"
    color_const: str = "COLOR_RAM"
    color_table: str = ""     # empty: colour memory holds C64 indexes
    color_mask: int = 0x0F
    snapshots: bool = True    # the emulator can save and restore a machine mid-game
    # rom_env variables set together or not at all: a KERNAL and drive ROM
    # that work only as a pair (JiffyDOS)
    paired_roms: tuple[str, ...] = ()
    # build/<cartridge>: a cartridge image the machine boots from (VICE
    # -cartcrt), the disk attached in drive 8 as the disk build's: it reads
    # and writes saves there the same way. Empty: the disk is autostarted.
    cartridge: str = ""
    # The platform whose sources, policies and save format a variant builds
    # from (knowledge's catalog flag, queue.save_versions); "" for its own name.
    source: str = ""
    # A Balrog start is a saved game, not a mid-game snapshot (graduate.py):
    # VICE's C128 snapshot leaves the VDC out, and a restore stalls minutes.
    graduate_save: bool = False
    # Wall seconds per 10^9 snapshot CPU cycles the first resume after an
    # undump may take: x128's VDC raster alarm stays at the new process's
    # clock and replays every line up to the snapshot's (VICE 3.10 has no
    # VDC snapshot module); measured 4.8-5.2 s, 2026-11-07.
    undump_catch_up: float = 0.0
    # Emulated seconds a cold boot may run before the hang check trips (0.0:
    # Game.hang_emulated_seconds): the C64's 512 KB REU preload streams the
    # monster catalog, 13 overlays and ITEM.CAT over stock 1541 IEC (~380 s
    # emulated after Phase 4; 2026-11-15), while every gameplay step keeps the
    # 300 s turn limit.
    boot_emulated_seconds: float = 0.0
    # MAME ports (mame.py): the machine, the disk option, RAM the bridge reads
    # by name (MORIA8_BRIDGE_ITEMS) and the driver's banks in it, the key
    # wait's read taps (kind, address, buffer label: mame_bridge.lua), the
    # bytes the key wait pushes before it polls, and the screen's decoder.
    backend: str = "vice"
    mame_machine: str = ""
    mame_media: str = ""
    mame_items: str = ""
    mame_boot: str = ""      # typed after start (MORIA8_BRIDGE_BOOT)
    mame_banks: tuple[tuple[str, str, int], ...] = ()   # driver bank -> (bridge space, offset)
    key_taps: tuple[tuple[str, int | str, str], ...] = ()   # address: a number or a label
    key_wait_pushes: int = 0
    key_wait_end: str = ""    # the label just past input_get_key: the taps' PC window ends there
    screen_decoder: str = ""
    symbols: str = "main.vs"  # in build/<out>/
    base_labels: dict[str, str] | None = None
    base_consts: dict[str, tuple[str, int] | tuple[str, int, str]] | None = None
    zp_aliases: tuple[tuple[str, int, str], ...] = ()
    emulator_env: str = ""
    emulator_flags_env: str = ""
    required_flags: tuple[str, ...] = ()

    @property
    def platform(self) -> str:
        """The source platform: a variant's (``source``), else its own name."""
        return self.source or self.name

    @property
    def map_scale(self) -> float:
        """The level's area against the C64's 80x48: 1 on the 40-column ports,
        3.4 on the 80-column ports' 198x66 (Umoria's own size)."""
        return self.consts["hal_layout_map_cols"][1] * self.consts["hal_layout_map_rows"][1] / (80 * 48)
    key_map: str = ""         # mame.KEY_MAPS: the native key for the brain's PETSCII; "" feeds it as is


C64 = Port(
    name="c64", emulator="x64sc", out="c64", program="moria8.prg", disk="moria8-c64.d64",
    disk_target="disk64",
    disk_files={
        "moria8": "boot.prg", "boot64": "boot.prg", "bootart64": "bootart64.prg",
        "moria64": "moria8.prg", "t64": "title",
        **{f"monster.cat{n}": f"monster.cat{n}" for n in range(1, 5)}, "monster.idx": "monster.idx",
        "monster.ext": "monster.ext",
        "item.cat": "item.cat", "item.idx": "item.idx",
        **{f"64.{name}": f"ovl.{name}" for name in
           ("start", "town", "death", "modal", "gen", "help", "ui", "items", "spell", "chest", "home", "storage", "title")},
        "64.bank": "64.bank", "legalui": "legalui",
    },
    # Pinned machine configuration (§6.1), with a 512 KB REU caching overlays
    # and tiers; C64_NOREU and C64_CART below play the machine without one.
    resource_args=(
        # +saveres is required: without it VICE tries to save resources through
        # GTK on exit and aborts when no display connection is available.
        # VICE_CONFIG stands for a per-worker config naming the installed VICE
        # version: an empty one (/dev/null) made VICE pop up "No version tag
        # found in config file" on the desktop for every instance.
        "-console", "-default", "-config", "VICE_CONFIG", "+saveres",
        "+sound", "-sounddev", "dummy",
        "-warp", "-pal", "-seed", "1",
        "-reu", "-reusize", "512",
        "-drive8type", "1541", "-drive8truedrive",
    ),
    # Optional ROM images, from the caller's environment only (AGENTS.md rule
    # 9): a KERNAL and a 1541 drive ROM, e.g. JiffyDOS's pair, which only works
    # as a pair. Unset: VICE's own ROMs. Any other ROM option can be played the
    # same way (maintainer, 2026-10-27).
    rom_env=(("PLAYTEST_KERNAL", "-kernal"), ("PLAYTEST_DOS1541", "-dos1541")),
    required_roms=(),
    consts={
        "SCREEN_RAM": ("platforms/commodore/c64/memory.s", 0x0400),
        "COLOR_RAM": ("platforms/commodore/c64/memory.s", 0xD800),
        "MAP_BASE": ("platforms/commodore/c64/memory.s", 0xC000),
        **{name: ("platforms/commodore/c64/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 80), ("hal_layout_map_rows", 48),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 38), ("hal_layout_viewport_h", 19),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 25), ("hal_layout_input_row", 24))},
        "KBDBUF_COUNT": ("platforms/commodore/c64/input.s", 0xC6),
    },
    labels={"input_get_key": "platforms/commodore/c64/input.s",
            "input_get_command": "platforms/commodore/c64/input.s"},
    kernal={"KERNAL_KEYD": 0x0277, "KERNAL_JIFFY": 0x00A0},   # jiffy clock: 24-bit, big endian
    cycles_per_second=985248,   # PAL
    # The KERNAL's reset and RESTORE warm start. Banked RAM code can occupy the
    # same addresses ($F000-$FFFA), so a hit is a crash only when the KERNAL ROM
    # is visible ($01 bit 1, HIRAM, set).
    crash_entries=(0xFCE2, 0xFE66),
    rom_status="port01",
    # A Balrog start or checkpoint is a saved game (graduate.py), not a
    # snapshot: it goes on in any newer build whose loader takes its save
    # version, where a snapshot only restores into the same game (maintainer,
    # 2026-11-06: the Balrog queue on the C64, always the newest build).
    graduate_save=True,
    boot_emulated_seconds=600.0,
)

PLUS4 = Port(
    name="plus4", emulator="xplus4", out="plus4", program="moria4.prg", disk="moria8-plus4.d64",
    disk_target="diskplus4",
    disk_files={
        "moria8": "boot4.prg", "boot4": "boot4.prg", "moria4": "moria4.prg", "t64": "title",
        **{f"monster.cat{n}": f"monster.cat{n}" for n in range(1, 5)}, "monster.idx": "monster.idx",
        "monster.ext": "monster.ext",
        "item.cat": "item.cat", "item.idx": "item.idx",
        **{f"4.{name}": f"ovl.{name}" for name in
           ("start", "town", "death", "modal", "gen", "help", "ui", "items", "spell", "chest", "home", "storage", "title")},
        "4.bank": "4.bank", "legalui": "legalui",
    },
    # No REU on disk: PLAYTEST_PLUS4_KERNAL + PLAYTEST_DOS1541 is an optional
    # JiffyDOS pair (like C128); unset, xplus4 defaults to VICE's stock Plus/4
    # KERNAL and 1541 ROMs.
    resource_args=(
        "-console", "-default", "-config", "VICE_CONFIG", "+saveres",
        "+sound", "-sounddev", "dummy",
        "-warp", "-model", "plus4pal", "-seed", "1",
        "-drive8type", "1541", "-drive8truedrive",
    ),
    rom_env=(("PLAYTEST_PLUS4_KERNAL", "-kernal"), ("PLAYTEST_DOS1541", "-dos1541")),
    paired_roms=("PLAYTEST_PLUS4_KERNAL", "PLAYTEST_DOS1541"),
    required_roms=(),
    consts={
        "SCREEN_RAM": ("platforms/commodore/plus4/memory.s", 0x0C00),
        "COLOR_RAM": ("platforms/commodore/plus4/memory.s", 0x0800),
        "MAP_BASE": ("platforms/commodore/plus4/memory.s", 0xC800),
        **{name: ("platforms/commodore/plus4/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 80), ("hal_layout_map_rows", 48),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 38), ("hal_layout_viewport_h", 19),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 25), ("hal_layout_input_row", 24))},
    },
    labels={"input_get_key": "platforms/commodore/plus4/input.s",
            "input_get_command": "platforms/commodore/plus4/input.s"},
    # The Plus/4 KERNAL's keyboard buffer and its count (NDX), and TIME.
    kernal={"KERNAL_KEYD": 0x0527, "KBDBUF_COUNT": 0x00EF, "KERNAL_JIFFY": 0x00A3},
    cycles_per_second=1773447,   # PAL, the TED's single-clock rate
    # The KERNAL's reset entry ($FFFC points at it). The game banks RAM over
    # the ROM at $8000-$FFFF, so a hit is a crash only when TED $FF13 bit 0
    # reads 1 (ROM selected).
    crash_entries=(0xFFF6,),
    rom_status="ted",
    color_bank="ram", color_table="plus4_color_attr", color_mask=0x7F,   # TED luminance and chroma
)

C128 = Port(
    name="c128", emulator="x128", out="c128", program="moria128.prg", disk="moria8-c128.d71",
    disk_target="disk128",
    disk_files={
        "moria8": "boot128.prg", "boot128": "boot128.chain.prg", "bootart128": "bootart128.prg",
        "moria128": "moria128.prg", "t128": "title",
        "128.cat": "128.cat.prg", "128.cnm": "128.cnm.prg", "128.cex": "128.cex.prg",   # the monster catalog (no tiers)
        "item.cat": "item.cat",
        **{f"128.{name}": f"ovl.{name}" for name in
           ("start", "town", "death", "modal", "gen", "help", "ui", "items", "disarm", "chest", "home", "storage")},
        **{f"128.{name}": f"128.{name}.prg" for name in
           ("input", "proj", "runtime", "fdisk", "huff", "hvec", "persist", "play", "bank")},
        "legalui": "legalui",
    },
    # The shipping .d71 on a true 1571, the REU (preload128.s caches overlays
    # and tiers in it), and the VDC's 80-column screen, on a stock C128's 16 KB
    # VDC: VICE's default is a C128DCR's 64 KB (maintainer, 2026-11-16).
    resource_args=(
        "-console", "-default", "-config", "VICE_CONFIG", "+saveres", "-VDC16KB",
        "+sound", "-sounddev", "dummy",
        "-warp", "-pal", "-seed", "1", "-80col",
        "-reu", "-reusize", "512",
        "-drive8type", "1571", "-drive8truedrive",
    ),
    # JiffyDOS/128 as the C64 and Plus/4 play it (maintainer, 2026-11-18): its
    # C128 KERNAL and its 1571 drive ROM (the 310654 replacement, VICE's
    # 1571), a pair; unset, VICE's own ROMs.
    rom_env=(("PLAYTEST_C128_KERNAL", "-kernal"), ("PLAYTEST_DOS1571", "-dos1571")),
    paired_roms=("PLAYTEST_C128_KERNAL", "PLAYTEST_DOS1571"),
    required_roms=(),
    consts={
        "VDC_SCREEN_BASE": ("platforms/commodore/c128/screen_vdc.s", 0x0000),
        "VDC_ATTRIB_BASE": ("platforms/commodore/c128/screen_vdc.s", 0x0800),
        "MAP_BASE": ("platforms/commodore/c128/memory128.s", 0x4000),
        **{name: ("platforms/commodore/c128/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 198), ("hal_layout_map_rows", 66),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 78), ("hal_layout_viewport_h", 19),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 25), ("hal_layout_input_row", 24))},
        "MAX_MONSTERS": ("platforms/commodore/c128/hal/layout.s", 48, "hal_layout_max_monsters"),
        "KBDBUF_COUNT": ("platforms/commodore/c128/input128.s", 0xD0),
    },
    labels={"input_get_key": "platforms/commodore/c128/input128.s",
            "input_get_command": "platforms/commodore/c128/input128.s",
            "input_get_key_fast": "platforms/commodore/c128/input128.s",
            "igk_key": "platforms/commodore/c128/input128.s"},
    kernal={"KERNAL_KEYD": 0x034A, "KERNAL_JIFFY": 0x00A0},
    cycles_per_second=985248,   # PAL; VICE counts 1 MHz cycles in 2 MHz mode too
    # The KERNAL's reset and NMI entries ($FFFC, $FFFA). A hit is a crash only
    # with the KERNAL ROM mapped: MMU configuration ($D500) bits 5-4 clear.
    crash_entries=(0xFF3D, 0xFF05),
    rom_status="mmu",
    screen_bank="vdc", screen_const="VDC_SCREEN_BASE", screen_cols=80,
    map_bank="ram01",   # docs/C128_MEMORY_CONTRACT.md: the map lives in Bank 1
    key_feed="return",
    # input_get_key_fast is its own wait loop (commands, modal dismissal),
    # with its own ``sta igk_key`` exit.
    key_entries=("input_get_key", "input_get_key_fast"),
    key_wait_pushes=2,   # X and Y, pushed before the wait loop where the driver stops
    snapshot_banks=("vdc",),
    graduate_save=True,
    undump_catch_up=8.0,
    color_bank="vdc", color_const="VDC_ATTRIB_BASE", color_table="vic_to_vdc_color",   # RGBI
)

VIC20 = Port(
    name="vic20", emulator="xvic", out="vic20", program="moria8.res.prg", disk="moria8-vic20.crt",
    cartridge="moria8-vic20.crt", disk_target="cartridgevic20",
    disk_files={},
    resource_args=(
        "-console", "-default", "-config", "VICE_CONFIG", "+saveres",
        "+sound", "-sounddev", "dummy",
        "-warp", "-ntsc", "-seed", "1",
        "-drive8type", "0", "-drive9type", "0",
    ),
    rom_env=(),
    required_roms=(),
    consts={
        "SCREEN_RAM": ("platforms/commodore/vic20/memory.s", 0x0600),
        "MAP_BASE": ("platforms/commodore/vic20/memory.s", 0xA000),
        **{name: ("platforms/commodore/vic20/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 80), ("hal_layout_map_rows", 48),
            ("hal_layout_viewport_x", 0), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 24), ("hal_layout_viewport_h", 18),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 24), ("hal_layout_input_row", 20))},
        "KBDBUF_COUNT": ("platforms/commodore/vic20/input.s", 0xC6, "hal_input_kbdbuf_count"),
    },
    labels={
        "input_get_key": "platforms/commodore/vic20/input.s",
        "input_get_key_raw": "platforms/commodore/vic20/input.s",
        "input_get_command": "platforms/commodore/vic20/input.s",
        "vic_input_get_command_rt": "platforms/commodore/vic20/input.s",
        "vic_blk3_bank": "platforms/commodore/vic20/memory_bank.s",
        "vic_blk5_cfg": "platforms/commodore/vic20/memory_bank.s",
        "vic_blk5_bank": "platforms/commodore/vic20/memory_bank.s",
    },
    kernal={"KERNAL_KEYD": 0x0277, "KERNAL_JIFFY": 0x00A0},
    cycles_per_second=1_022_727,
    crash_entries=(0xFD22,),
    rom_status="always",
    screen_bank="ram",
    screen_const="SCREEN_RAM",
    screen_cols=40,
    screen_decoder="vic20",
    map_bank="ram",
    color_bank="",
    color_const="",
    color_table="",
    key_entries=("input_get_key", "input_get_key_raw"),
    snapshots=False,
    graduate_save=True,
    backend="vic20",
)

VIC20_P3 = replace(
    VIC20,
    name="vic20-p3",
    out="vic20-p3",
    program="moria8.res.prg",
    disk="moria8-vic20-p3.d64",
    cartridge="",
    disk_target="buildvic20-p3",
    disk_files={},
    resource_args=(
        "-config", "VICE_CONFIG", "-console", "+saveres",
        "+sound", "-sounddev", "dummy",
        "-warp", "-model", "ntsc", "-seed", "1",
        "-penultimate280k", "+busdevice8", "+drive8truedrive", "+autostart-handle-tde",
        "-drive8type", "1541", "-trapdevice8", "-autostartprgmode", "1", "-drive9type", "0",
    ),
    labels={
        **VIC20.labels,
        "vic_blk3_bank": "platforms/commodore/vic20/memory_bank_p3.s",
        "vic_blk5_cfg": "platforms/commodore/vic20/memory_bank_p3.s",
        "vic_blk5_bank": "platforms/commodore/vic20/memory_bank_p3.s",
    },
    source="vic20",
    backend="vic20_p3",
    emulator_env="VICEVIC20_P3",
    emulator_flags_env="VICEVIC20_P3_FLAGS",
    required_flags=("-penultimate280k",),
)

APPLE2 = Port(
    name="apple2", emulator="mame", out="apple2", program="moria8a2.prg", disk="moria8-apple2.po",
    disk_target="diskapple2",
    disk_files={},   # ProDOS: launch.check_disk compares dates
    resource_args=(),
    rom_env=(("A2ROMS", "-rompath"),),
    required_roms=("A2ROMS",),
    consts={
        "SCREEN_RAM": ("platforms/apple2/memory.s", 0x0400),
        "MAP_BASE": ("platforms/apple2/memory.s", 0x0800),
        **{name: ("platforms/apple2/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 198), ("hal_layout_map_rows", 66),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 78), ("hal_layout_viewport_h", 18),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 24), ("hal_layout_input_row", 20))},
        "MAX_MONSTERS": ("platforms/apple2/hal/layout.s", 48, "hal_layout_max_monsters"),
    },
    labels={"input_get_key": "platforms/apple2/input.s",
            "input_get_command": "platforms/apple2/input.s",
            "input_wait_release": "platforms/apple2/input.s"},
    kernal={},
    cycles_per_second=1020484,
    crash_entries=(),   # a 65C02 has no JAM and the game owns the machine: hangs only
    rom_status="",
    screen_cols=80,
    map_bank="aux",     # docs/APPLE2_MEMORY_POLICY.md: the map is in aux RAM
    color_table="", color_bank="", color_const="",   # colourless: logical colours only
    snapshots=False,
    graduate_save=True,
    backend="mame", mame_machine="apple2ee", mame_media="-flop1",
    mame_items="main=:ram/0/m_pointer;aux=:aux:ext80/0/m_ram",
    mame_banks=(("ram", "main", 0), ("aux", "aux", 0), ("io", "cpu", 0)),
    # input_get_key polls the keyboard latch, after pushing X and Y.
    key_taps=(("latch", 0xC000, ""),),
    key_wait_pushes=2,
    # input_wait_release follows and drains the latch too. (igk_key, the
    # byte after the routine until 708f3df moved it to $0339, ended the
    # window before it began: no key wait seen, every run's boot an error.)
    key_wait_end="input_wait_release",
    screen_decoder="apple2_80",
    key_map="apple2",
)

ATARI8 = Port(
    name="atari8", emulator="mame", out="atari8", program="MORIA8.RES", disk="moria8-atari8.atr",
    disk_target="diskatari8",
    disk_files={},
    resource_args=(),
    rom_env=(("ATARI8ROMS", "-rompath"),),
    required_roms=("ATARI8ROMS",),
    consts={
        "SCREEN_RAM": ("platforms/atari8/memory.s", 0x0800),
        "MAP_BASE": ("platforms/atari8/memory.s", 0xC100),
        **{name: ("platforms/atari8/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 80), ("hal_layout_map_rows", 48),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 38), ("hal_layout_viewport_h", 19),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 25), ("hal_layout_input_row", 24))},
    },
    labels={"input_get_key": "platforms/atari8/input.s",
            "input_get_command": "platforms/atari8/input.s",
            "atari_kbdbuf_len": "platforms/atari8/input.s",
            "atari_kbdbuf": "platforms/atari8/input.s",
            "igk_save_x": "platforms/atari8/input.s"},
    kernal={},
    cycles_per_second=1773447,
    crash_entries=(),
    rom_status="",
    color_table="", color_bank="", color_const="",   # the RAM font's screen codes carry no colour
    snapshots=False,
    graduate_save=True,
    backend="mame", mame_machine="a800xl", mame_media="-flop1",
    mame_items="main=:ram/0/m_pointer",   # all 64 KB, the map under the OS ROM included
    mame_banks=(("ram", "main", 0), ("io", "cpu", 0)),
    # input_get_key polls its key buffer, filled by the keyboard IRQ with
    # normalised PETSCII (platforms/atari8/input.s): the brain's keys as they are.
    key_taps=(("buffer", "atari_kbdbuf_len", "atari_kbdbuf"),),
    key_wait_end="igk_save_x",
)

BBCMASTER = Port(
    name="bbcmaster", emulator="mame", out="bbcmaster", program="moria8.res.prg", disk="moria8-bbcmaster.ssd",
    disk_target="diskbbcmaster",
    disk_files={},
    resource_args=(),
    rom_env=(("BBCMROMS", "-rompath"),),
    required_roms=("BBCMROMS",),
    consts={
        "BEEB_CHAR_SHADOW_BASE": ("platforms/bbcmaster/memory.s", 0x3800),
        "MAP_BASE": ("platforms/bbcmaster/memory.s", 0x8000),
        **{name: ("platforms/bbcmaster/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 198), ("hal_layout_map_rows", 66),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 78), ("hal_layout_viewport_h", 18),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 24), ("hal_layout_input_row", 20))},
        "MAX_MONSTERS": ("platforms/bbcmaster/hal/layout.s", 48, "hal_layout_max_monsters"),
    },
    labels={"input_get_key": "platforms/bbcmaster/input.s",
            "input_get_command": "platforms/bbcmaster/input.s",
            "beeb_kbdbuf_len": "platforms/bbcmaster/input.s",
            "beeb_kbdbuf": "platforms/bbcmaster/input.s",
            "igk_key": "platforms/bbcmaster/input.s"},
    kernal={},
    cycles_per_second=2000000,
    crash_entries=(),
    rom_status="",
    color_table="", color_bank="", color_const="",
    snapshots=False,
    graduate_save=True,
    backend="mame", mame_machine="bbcm", mame_media="-flop1",
    mame_items="main=:ram/0/m_pointer;sw45=:romslot4:ram/0/m_ram",
    mame_boot="*EXEC !BOOT\r",
    # MAME's 128 KB: main RAM, then the shadow RAM LYNNE at $8000 (the
    # character shadow, SCREEN_RAM); the romslot4 card holds sideways banks 4
    # and 5, the map in bank 5 (docs/BBCMASTER_MEMORY_CONTRACT.md).
    mame_banks=(("ram", "main", 0), ("lynne", "main", 0x8000), ("bank5", "sw45", 0x4000 - 0x8000),
                ("io", "cpu", 0)),
    screen_bank="lynne", screen_const="BEEB_CHAR_SHADOW_BASE", screen_cols=80, screen_decoder="rows24", map_bank="bank5",
    # input_get_key pushes X and Y, then polls its key buffer, which holds the
    # game's own key codes (the brain's PETSCII as it is).
    key_taps=(("buffer", "beeb_kbdbuf_len", "beeb_kbdbuf"),),
    key_wait_pushes=2,
    key_wait_end="igk_key",
)

CX16 = Port(
    name="cx16", emulator="x16emu", out="cx16", program="MORIA8.PRG", disk="cx16",
    disk_target="buildcx16",
    disk_files={},   # no disk: x16emu boots the build directory (-fsroot)
    resource_args=(),
    rom_env=(("X16ROM", "-rom"),),
    required_roms=("X16ROM",),
    consts={
        "MAP_BASE": ("platforms/cx16/memory.s", 0x2000),   # virtual: Banks 1-2 (x16.X16Monitor)
        **{name: ("platforms/cx16/hal/layout.s", value) for name, value in (
            ("hal_layout_map_cols", 198), ("hal_layout_map_rows", 66),
            ("hal_layout_viewport_x", 1), ("hal_layout_viewport_y", 2),
            ("hal_layout_viewport_w", 78), ("hal_layout_viewport_h", 18),
            ("hal_layout_status_row", 21), ("hal_layout_screen_rows", 24), ("hal_layout_input_row", 20))},
        "MAX_MONSTERS": ("platforms/cx16/hal/layout.s", 48, "hal_layout_max_monsters"),
    },
    labels={"input_get_key": "platforms/cx16/input.s",
            "input_get_command": "platforms/cx16/input.s",
            "igk_char": "platforms/cx16/input.s",
            "cx16_testbench_enabled": "platforms/cx16/input.s",
            "input_get_key_testbench_resume": "platforms/cx16/input.s",
            "entry_bootstrap": "platforms/cx16/main.s"},
    kernal={},
    cycles_per_second=8000000,
    crash_entries=(),
    rom_status="",
    color_table="", color_bank="", color_const="",
    snapshots=False,
    backend="x16",
    screen_cols=80, screen_decoder="vera", map_bank="map",
    symbols="main.sym",
)

def without_reu(args: tuple[str, ...]) -> tuple[str, ...]:
    """VICE options less the REU (``-reu`` and ``-reusize`` with its size)."""
    out: list[str] = []
    skip = 0
    for arg in args:
        if skip:
            skip -= 1
        elif arg == "-reusize":
            skip = 1
        elif arg != "-reu":
            out.append(arg)
    return tuple(out)


# The C64 builds as separate build-queue platforms with their own stats
# (maintainer, 2026-11-12: bugs can differ between them, and more cartridges
# are coming). The disk build without an REU: every overlay switch and tier
# crossing loads from the 1541.
C64_NOREU = replace(C64, name="c64-noreu", source="c64", resource_args=without_reu(C64.resource_args),
                    boot_emulated_seconds=0.0)
# The EasyFlash cartridge (make cartridge64, build/c64-cart): booted from the
# .crt with the disk build's disk in drive 8 for saves, no REU.
C64_CART = replace(C64, name="c64-cart", source="c64", out="c64-cart", disk_target="disk64 cartridge64",
                   disk_files={}, cartridge="moria8-c64.crt",
                   resource_args=without_reu(C64.resource_args) + ("+easyflashcrtwrite",),
                   boot_emulated_seconds=0.0)

# The AtariMax MaxFlash cartridge (make cartridgeatari8, build/atari8-cart):
# booted from the .car with the disk build's disk in drive 1 for saves.
ATARI8_CART = replace(ATARI8, name="atari8-cart", source="atari8", out="atari8-cart",
                      disk_target="diskatari8 cartridgeatari8", cartridge="moria8-atari8.car")

# The Plus/4 c264 magic cart (make cartridgeplus4, build/plus4-cart) and the
# C128 Magic Desk 128 (make cartridge128, build/c128-cart): booted from the
# .crt with the disk build's disk in drive 8 for saves (maintainer,
# 2026-11-13: the Plus/4 and the C128 play disk and cartridge).
PLUS4_CART = replace(PLUS4, name="plus4-cart", source="plus4", out="plus4-cart",
                     disk_target="diskplus4 cartridgeplus4", disk_files={}, cartridge="moria8-plus4.crt",
                     snapshots=False, graduate_save=True)   # xplus4 3.10 exits restoring a snapshot taken with it attached
C128_CART = replace(C128, name="c128-cart", source="c128", out="c128-cart", disk_target="disk128 cartridge128",
                    disk_files={}, cartridge="moria8-c128.crt", resource_args=without_reu(C128.resource_args))
C128_256K = replace(C128, name="c128-256k", source="c128",
                    resource_args=without_reu(C128.resource_args) + ("-c128fullbanks",))
# Same 128KB machine and game image; VDC RAM is independent of CPU RAM.
# The explicit switch follows -default and -config, which could reset it.
C128_VDC64K = replace(C128, name="c128-vdc64k", source="c128",
                      resource_args=tuple("-VDC64KB" if arg == "-VDC16KB" else arg
                                          for arg in C128.resource_args))

# The Commander X16 cartridge (make -C platforms/cx16 cartridge,
# build/cx16-cart): the X16's only build from 2026-11-13 (maintainer). x16emu
# -cart with an empty -fsroot for saves; x16.py hands over to its boot.
CX16_CART = replace(CX16, name="cx16-cart", source="cx16", out="cx16-cart", disk="cx16-cart",
                    disk_target="cartridgecx16", cartridge="moria8-cx16.crt",
                    graduate_save=True,
                    labels={**CX16.labels, "cx16_preload_banks": "platforms/cx16/overlay_storage.s"})

CPM = Port(
    name="cpm", emulator="cpm_runner", out="cpm", program="MORIA8.COM", disk="cpm",
    disk_target="diskcpm cpm-runner", disk_files={}, resource_args=(), rom_env=(), required_roms=(),
    consts={
        "MAP_BASE": ("platforms/z80/cpm/memory.inc", 0x9D00),
        "SCREEN_RAM": ("platforms/z80/cpm/memory.inc", 0x8E00, "CPM_CHAR_SHADOW_BASE"),
        "COLOR_RAM": ("platforms/z80/cpm/memory.inc", 0x9580, "CPM_COLOR_SHADOW_BASE"),
        **{name: (file, value, sym) for name, file, value, sym in (
            ("hal_layout_map_cols", "platforms/z80/cpm/memory.inc", 198, "MAP_COLS"),
            ("hal_layout_map_rows", "platforms/z80/cpm/memory.inc", 66, "MAP_ROWS"),
            ("hal_layout_viewport_x", "core/z80/defs.inc", 1, "VIEWPORT_X"),
            ("hal_layout_viewport_y", "core/z80/defs.inc", 2, "VIEWPORT_Y"),
            ("hal_layout_viewport_w", "core/z80/defs.inc", 78, "VIEW_COLS"),
            ("hal_layout_viewport_h", "core/z80/defs.inc", 18, "VIEW_ROWS"),
            ("hal_layout_status_row", "core/z80/defs.inc", 21, "STATUS_ROW0"),
            ("hal_layout_screen_rows", "platforms/z80/cpm/memory.inc", 24, "SCREEN_ROWS"),
            ("hal_layout_input_row", "core/z80/defs.inc", 20, "INPUT_ROW"),
        )},
    },
    labels={
        "input_get_key": "platforms/z80/cpm/hal/input_csi.asm",
        "game_loop_cmd_ret": "core/z80/game_loop.asm",
        "game_loop_run_dir_ret": "core/z80/game_loop.asm",
    },
    kernal={},
    cycles_per_second=4_000_000,
    crash_entries=(),
    rom_status="",
    screen_bank="ram",
    screen_const="SCREEN_RAM",
    screen_cols=80,
    map_bank="ram",
    color_bank="ram",
    color_const="COLOR_RAM",
    color_table="",
    color_mask=0x0F,
    snapshots=False,
    graduate_save=True,
    backend="cpm",
    symbols="main.sym",
    base_labels={
        "player_data": "core/z80/state.inc",
        "monster_table": "core/z80/state.inc",
        "cr_level": "core/z80/state.inc",
        "store_door_x": "core/z80/viewport.asm",
        "store_door_y": "core/z80/viewport.asm",
        "z80_state": "core/z80/state.inc",
        "abi_current_overlay": "core/z80/state.inc",
        "abi_rng_seed": "core/z80/state.inc",
        "abi_entropy_poll": "core/z80/state.inc",
        "abi_turn": "core/z80/state.inc",
        "abi_game_flags": "core/z80/state.inc",
        "abi_player_x": "core/z80/state.inc",
        "abi_player_y": "core/z80/state.inc",
        "abi_player_dlvl": "core/z80/state.inc",
        "abi_player_lvl": "core/z80/state.inc",
        "abi_player_hp": "core/z80/state.inc",
        "abi_player_mhp": "core/z80/state.inc",
        "abi_player_mp": "core/z80/state.inc",
        "abi_player_mmp": "core/z80/state.inc",
        "abi_hunger_state": "core/z80/state.inc",
        "abi_mon_count": "core/z80/state.inc",
        "abi_item_count": "core/z80/state.inc",
        "abi_view_x": "core/z80/state.inc",
        "abi_view_y": "core/z80/state.inc",
        "abi_light_rad": "core/z80/state.inc",
        "zp_eff_resist": "core/z80/state.inc",
        "eff_resist_cold_timer": "core/z80/state.inc",
        "zp_eff_blind": "core/z80/state.inc",
        "zp_eff_speed": "core/z80/state.inc",
        "stack_canary": "core/z80/state.inc",
        "cpm_char_shadow": "core/z80/state.inc",
        "cpm_color_shadow": "core/z80/state.inc",
    },
    base_consts={
        "GAME_FLAG_OVER": ("core/z80/defs.inc", 0x01),
        "GAME_FLAG_WIZARD": ("core/z80/defs.inc", 0x02),
        "GAME_FLAG_WINNER": ("core/z80/defs.inc", 0x04),
        "STORE_COUNT": ("core/z80/defs.inc", 8),
        "PL_RACE": ("core/z80/defs.inc", 17),
        "PL_CLASS": ("core/z80/defs.inc", 18),
        "PL_LEVEL": ("core/z80/defs.inc", 19),
        "PL_SPELLS_LEARNT_0": ("core/z80/defs.inc", 61),
        "PL_SPELLS_FORGOTTEN_0": ("core/z80/defs.inc", 69),
        "PL_NEW_SPELLS": ("core/z80/defs.inc", 73),
        "PL_DLEVEL": ("core/z80/defs.inc", 20),
        "PL_HP_LO": ("core/z80/defs.inc", 33),
        "PL_MHP_LO": ("core/z80/defs.inc", 35),
        "PL_MANA": ("core/z80/defs.inc", 37),
        "PL_MAX_MANA": ("core/z80/defs.inc", 38),
        "PL_AC": ("core/z80/defs.inc", 39),
        "PL_GOLD_0": ("core/z80/defs.inc", 43),
        "PL_XP_0": ("core/z80/defs.inc", 46),
        "PL_MAX_XP_0": ("core/z80/defs.inc", 111),
        "PL_MAP_X": ("core/z80/defs.inc", 49),
        "PL_MAP_Y": ("core/z80/defs.inc", 50),
        "PL_FOOD_LO": ("core/z80/defs.inc", 51),
        "PL_LIGHT_RAD": ("core/z80/defs.inc", 55),
        "PL_MAX_DLVL": ("core/z80/defs.inc", 56),
        "PL_WEIGHT": ("core/z80/defs.inc", 59),
        "PL_STR_BASE": ("core/z80/defs.inc", 21),
        "PL_STR_CUR": ("core/z80/defs.inc", 27),
        "PL_INT_CUR": ("core/z80/defs.inc", 28),
        "PL_DEX_CUR": ("core/z80/defs.inc", 30),
        "PL_CON_CUR": ("core/z80/defs.inc", 31),
        "PL_STRUCT_SIZE": ("core/z80/defs.inc", 114),
        "IF_IDENTIFIED": ("core/z80/defs.inc", 0x02),
        "MAX_MONSTERS": ("core/z80/defs.inc", 48),
        "CATALOG_DUNGEON_CREATURES": ("core/z80/defs.inc", 32, "MAX_DUNGEON_CREATURES"),
        "MAX_TOWN_CREATURES": ("core/z80/defs.inc", 8),
        "MONSTER_ENTRY_SIZE": ("core/z80/defs.inc", 12),
        "EMPTY_SLOT": ("core/z80/defs.inc", 0xFF),
        "MX_X": ("core/z80/defs.inc", 0),
        "MX_Y": ("core/z80/defs.inc", 1),
        "MX_TYPE": ("core/z80/defs.inc", 2),
        "MX_HP_LO": ("core/z80/defs.inc", 3),
        "MX_FLAGS": ("core/z80/defs.inc", 5),
        "MX_SLEEP_CUR": ("core/z80/defs.inc", 7),
        "MX_CONFUSE": ("core/z80/defs.inc", 9),
        "CF_UNDEAD": ("core/z80/defs.inc", 0x02),
        "CF_EVIL": ("core/z80/defs.inc", 0x04),
        "MF_VISIBLE": ("core/z80/defs.inc", 0x08),
        "MF_DETECTED": ("core/z80/defs.inc", 0x10),
        "TILE_TYPE_MASK": ("core/z80/defs.inc", 0xF0),
        "TILE_FLOOR": ("core/z80/defs.inc", 0x00),
        "TILE_DOOR_OPEN": ("core/z80/defs.inc", 0x70),
        "TILE_DOOR_CLOSED": ("core/z80/defs.inc", 0x80),
        "TILE_STAIRS_DN": ("core/z80/defs.inc", 0x90),
        "TILE_STAIRS_UP": ("core/z80/defs.inc", 0xA0),
        "TILE_SECRET": ("core/z80/defs.inc", 0xF0),
        "FLAG_OCCUPIED": ("core/z80/defs.inc", 0x01),
        "FLAG_VISITED": ("core/z80/defs.inc", 0x04),
        "FLAG_LIT": ("core/z80/defs.inc", 0x08),
    },
    zp_aliases=(
        ("zp_rng_0", 0x08, "abi_rng_seed"),
        ("zp_entropy", 0x0C, "abi_entropy_poll"),
        ("zp_turn_lo", 0x10, "abi_turn"),
        ("zp_game_flags", 0x12, "abi_game_flags"),
        ("zp_player_x", 0x13, "abi_player_x"),
        ("zp_player_y", 0x14, "abi_player_y"),
        ("zp_player_dlvl", 0x15, "abi_player_dlvl"),
        ("zp_player_lvl", 0x16, "abi_player_lvl"),
        ("zp_player_hp_lo", 0x17, "abi_player_hp"),
        ("zp_player_mhp_lo", 0x19, "abi_player_mhp"),
        ("zp_player_mp", 0x1B, "abi_player_mp"),
        ("zp_player_mmp", 0x1C, "abi_player_mmp"),
        ("zp_hunger_state", 0x1D, "abi_hunger_state"),
        ("zp_mon_count", 0x1E, "abi_mon_count"),
        ("zp_item_count", 0x1F, "abi_item_count"),
        ("zp_view_x", 0x20, "abi_view_x"),
        ("zp_view_y", 0x21, "abi_view_y"),
        ("zp_light_radius", 0x22, "abi_light_rad"),
        ("zp_eff_resist", 0x40, "zp_eff_resist"),
        ("eff_resist_cold_timer", 0x41, "eff_resist_cold_timer"),
        ("zp_eff_blind", 0x42, "zp_eff_blind"),
        ("zp_eff_speed", 0x43, "zp_eff_speed"),
    ),
)

CPM8080 = Port(
    name="cpm8080", emulator="runner/cpm_runner", out="cpm8080", program="MORIA8.COM", disk="cpm8080",
    disk_target="diskcpm8080 cpm8080-runner", disk_files={}, resource_args=("--cpu", "8080"),
    rom_env=(), required_roms=(),
    consts={
        "MAP_BASE": ("platforms/8080/cpm/memory.inc", 0x9D00),
        "SCREEN_RAM": ("platforms/8080/cpm/memory.inc", 0x8E00, "CPM_CHAR_SHADOW_BASE"),
        "COLOR_RAM": ("platforms/8080/cpm/memory.inc", 0x9580, "CPM_COLOR_SHADOW_BASE"),
        **{name: (file, value, sym) for name, file, value, sym in (
            ("hal_layout_map_cols", "platforms/8080/cpm/memory.inc", 198, "MAP_COLS"),
            ("hal_layout_map_rows", "platforms/8080/cpm/memory.inc", 66, "MAP_ROWS"),
            ("hal_layout_viewport_x", "core/8080/defs.inc", 1, "VIEWPORT_X"),
            ("hal_layout_viewport_y", "core/8080/defs.inc", 2, "VIEWPORT_Y"),
            ("hal_layout_viewport_w", "core/8080/defs.inc", 78, "VIEW_COLS"),
            ("hal_layout_viewport_h", "core/8080/defs.inc", 18, "VIEW_ROWS"),
            ("hal_layout_status_row", "core/8080/defs.inc", 21, "STATUS_ROW0"),
            ("hal_layout_screen_rows", "platforms/8080/cpm/memory.inc", 24, "SCREEN_ROWS"),
            ("hal_layout_input_row", "core/8080/defs.inc", 20, "INPUT_ROW"),
        )},
    },
    labels={
        "input_get_key": "platforms/8080/cpm/hal/input_csi.asm",
        "game_loop_cmd_ret": "core/8080/game_loop.asm",
        "game_loop_run_dir_ret": "core/8080/game_loop.asm",
    },
    kernal={},
    cycles_per_second=2_000_000,
    crash_entries=(),
    rom_status="",
    screen_bank="ram",
    screen_const="SCREEN_RAM",
    screen_cols=80,
    map_bank="ram",
    color_bank="ram",
    color_const="COLOR_RAM",
    color_table="",
    color_mask=0x0F,
    snapshots=False,
    graduate_save=True,
    backend="cpm",
    symbols="main.sym",
    base_labels={
        "player_data": "core/8080/state.inc",
        "monster_table": "core/8080/state.inc",
        "cr_level": "core/8080/state.inc",
        "store_door_x": "core/8080/viewport.asm",
        "store_door_y": "core/8080/viewport.asm",
        "i8080_state": "core/8080/state.inc",
        "abi_current_overlay": "core/8080/state.inc",
        "abi_rng_seed": "core/8080/state.inc",
        "abi_entropy_poll": "core/8080/state.inc",
        "abi_turn": "core/8080/state.inc",
        "abi_game_flags": "core/8080/state.inc",
        "abi_player_x": "core/8080/state.inc",
        "abi_player_y": "core/8080/state.inc",
        "abi_player_dlvl": "core/8080/state.inc",
        "abi_player_lvl": "core/8080/state.inc",
        "abi_player_hp": "core/8080/state.inc",
        "abi_player_mhp": "core/8080/state.inc",
        "abi_player_mp": "core/8080/state.inc",
        "abi_player_mmp": "core/8080/state.inc",
        "abi_hunger_state": "core/8080/state.inc",
        "abi_mon_count": "core/8080/state.inc",
        "abi_item_count": "core/8080/state.inc",
        "abi_view_x": "core/8080/state.inc",
        "abi_view_y": "core/8080/state.inc",
        "abi_light_rad": "core/8080/state.inc",
        "zp_eff_resist": "core/8080/state.inc",
        "eff_resist_cold_timer": "core/8080/state.inc",
        "zp_eff_blind": "core/8080/state.inc",
        "zp_eff_speed": "core/8080/state.inc",
        "stack_canary": "core/8080/state.inc",
        "cpm_char_shadow": "core/8080/state.inc",
        "cpm_color_shadow": "core/8080/state.inc",
    },
    base_consts={
        "GAME_FLAG_OVER": ("core/8080/defs.inc", 0x01),
        "GAME_FLAG_WIZARD": ("core/8080/defs.inc", 0x02),
        "GAME_FLAG_WINNER": ("core/8080/defs.inc", 0x04),
        "STORE_COUNT": ("core/8080/defs.inc", 8),
        "PL_RACE": ("core/8080/defs.inc", 17),
        "PL_CLASS": ("core/8080/defs.inc", 18),
        "PL_LEVEL": ("core/8080/defs.inc", 19),
        "PL_SPELLS_LEARNT_0": ("core/8080/defs.inc", 61),
        "PL_SPELLS_FORGOTTEN_0": ("core/8080/defs.inc", 69),
        "PL_NEW_SPELLS": ("core/8080/defs.inc", 73),
        "PL_DLEVEL": ("core/8080/defs.inc", 20),
        "PL_HP_LO": ("core/8080/defs.inc", 33),
        "PL_MHP_LO": ("core/8080/defs.inc", 35),
        "PL_MANA": ("core/8080/defs.inc", 37),
        "PL_MAX_MANA": ("core/8080/defs.inc", 38),
        "PL_AC": ("core/8080/defs.inc", 39),
        "PL_GOLD_0": ("core/8080/defs.inc", 43),
        "PL_XP_0": ("core/8080/defs.inc", 46),
        "PL_MAX_XP_0": ("core/8080/defs.inc", 111),
        "PL_MAP_X": ("core/8080/defs.inc", 49),
        "PL_MAP_Y": ("core/8080/defs.inc", 50),
        "PL_FOOD_LO": ("core/8080/defs.inc", 51),
        "PL_LIGHT_RAD": ("core/8080/defs.inc", 55),
        "PL_MAX_DLVL": ("core/8080/defs.inc", 56),
        "PL_WEIGHT": ("core/8080/defs.inc", 59),
        "PL_STR_BASE": ("core/8080/defs.inc", 21),
        "PL_STR_CUR": ("core/8080/defs.inc", 27),
        "PL_INT_CUR": ("core/8080/defs.inc", 28),
        "PL_DEX_CUR": ("core/8080/defs.inc", 30),
        "PL_CON_CUR": ("core/8080/defs.inc", 31),
        "PL_STRUCT_SIZE": ("core/8080/defs.inc", 114),
        "IF_IDENTIFIED": ("core/8080/defs.inc", 0x02),
        "MAX_MONSTERS": ("core/8080/defs.inc", 48),
        "CATALOG_DUNGEON_CREATURES": ("core/8080/defs.inc", 32, "MAX_DUNGEON_CREATURES"),
        "MAX_TOWN_CREATURES": ("core/8080/defs.inc", 8),
        "MONSTER_ENTRY_SIZE": ("core/8080/defs.inc", 12),
        "EMPTY_SLOT": ("core/8080/defs.inc", 0xFF),
        "MX_X": ("core/8080/defs.inc", 0),
        "MX_Y": ("core/8080/defs.inc", 1),
        "MX_TYPE": ("core/8080/defs.inc", 2),
        "MX_HP_LO": ("core/8080/defs.inc", 3),
        "MX_FLAGS": ("core/8080/defs.inc", 5),
        "MX_SLEEP_CUR": ("core/8080/defs.inc", 7),
        "MX_CONFUSE": ("core/8080/defs.inc", 9),
        "CF_UNDEAD": ("core/8080/defs.inc", 0x02),
        "CF_EVIL": ("core/8080/defs.inc", 0x04),
        "MF_VISIBLE": ("core/8080/defs.inc", 0x08),
        "MF_DETECTED": ("core/8080/defs.inc", 0x10),
        "TILE_TYPE_MASK": ("core/8080/defs.inc", 0xF0),
        "TILE_FLOOR": ("core/8080/defs.inc", 0x00),
        "TILE_DOOR_OPEN": ("core/8080/defs.inc", 0x70),
        "TILE_DOOR_CLOSED": ("core/8080/defs.inc", 0x80),
        "TILE_STAIRS_DN": ("core/8080/defs.inc", 0x90),
        "TILE_STAIRS_UP": ("core/8080/defs.inc", 0xA0),
        "TILE_SECRET": ("core/8080/defs.inc", 0xF0),
        "FLAG_OCCUPIED": ("core/8080/defs.inc", 0x01),
        "FLAG_VISITED": ("core/8080/defs.inc", 0x04),
        "FLAG_LIT": ("core/8080/defs.inc", 0x08),
    },
    zp_aliases=CPM.zp_aliases,
)

CPM_C128 = replace(
    CPM,
    name="cpm-c128",
    emulator="x128",
    disk="moria8-cpm-c128.d71",
    disk_target="diskcpm",
    resource_args=(
        "-console", "-default", "-config", "VICE_CONFIG", "+saveres", "-VDC16KB",
        "+sound", "-sounddev", "dummy",
        "-warp", "-pal", "-seed", "1", "-80col",
        "-drive8type", "1571", "-drive8truedrive",
        "-drive9type", "1571", "-drive9truedrive",
    ),
    rom_env=(("PLAYTEST_CPM_C128_DISK", "-8"),),
    required_roms=("PLAYTEST_CPM_C128_DISK",),
    screen_bank="ram01",
    map_bank="ram01",
    color_bank="ram01",
    source="cpm",
    backend="cpm_c128",
    graduate_save=False,
)

PORTS: dict[str, Port] = {port.name: port for port in
                          (C64, C64_NOREU, C64_CART, PLUS4, PLUS4_CART, C128, C128_VDC64K, C128_256K, C128_CART, VIC20, VIC20_P3, APPLE2, ATARI8,
                           ATARI8_CART, BBCMASTER, CX16, CX16_CART, CPM, CPM8080, CPM_C128)}
