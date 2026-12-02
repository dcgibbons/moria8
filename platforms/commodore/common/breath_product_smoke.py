#!/usr/bin/env python3
"""Product-binary 5-element breath, pack-scan, resistance & empty-pack smoke.

Boots the real shipping disk or cartridge image in VICE across Commodore
variants (`c128`, `c128-256k`, `c128-vdc64k`, `c128-cart`, `c64`, `c64-noreu`,
`c64-cart`, `plus4`, `plus4-cart`), places an adjacent non-breeding breather on
a safe interior square of DL1 with worn `EQUIP_BODY` Chain Mail and all 22
carried pack slots populated, and verifies:
  - All 5 elements (Frost, Lightning, Gas, Fire, Acid) preserve `SP`, deal
    breath damage (< 200 HP), and corrode `EQUIP_BODY` only on Acid (`ac_drop == 1`)
  - On non-Gas unresisted elements, `mbb_scan_inv_vuln` and `mbb_inven_damage`
    each execute once per breath (never 22x per-slot), writing the exact
    22-byte vulnerability bitmap into `combat_msg_buf[0..21]`
  - On Fire with a deterministic LFSR seed (`zp_rng = 01 00 00 00`), at least
    one vulnerable slot loses a charge (`inv_consume_one`), all immune
    `ITEM_RING_OF_PROTECTION` slots keep `qty == 2`, and `"There is smoke
    coming from your pack!"` is printed
  - Resisted Fire (`PFLAG_RESIST_FIRE`) and empty pack (`FI_EMPTY` across all
    22 slots) skip `mbb_inven_damage` (`0` calls) with `0` extra pack overlay loads
  - Non-compact Warrior pack (`inv_item_id[0] == FI_EMPTY`, torches in slot 1)
    still runs pack scan/damage and destroys a torch cleanly
  - Per-port `overlay_load` swap counts stay within strict non-thrashing caps
"""
from __future__ import annotations

import argparse
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "playtest"))
sys.path.insert(0, str(ROOT / "tools"))

from item_ids import (  # noqa: E402
    FI_EMPTY,
    ITEM_CHAIN_MAIL,
    ITEM_POTION_OF_CURE_LIGHT_WOUNDS,
    ITEM_RING_OF_PROTECTION,
    ITEM_SCROLL_OF_IDENTIFY,
    ITEM_WOODEN_TORCH,
    item_page,
    item_slot,
)
from moria_playtest.game import Mode  # noqa: E402
from moria_playtest.launch import PLAYTEST_OUT, Build  # noqa: E402
from moria_playtest.ports import PORTS  # noqa: E402
from moria_playtest.worker import Worker  # noqa: E402

ROM_ENV_VARS = (
    "PLAYTEST_KERNAL",
    "PLAYTEST_DOS1541",
    "PLAYTEST_PLUS4_KERNAL",
    "PLAYTEST_C128_KERNAL",
    "PLAYTEST_DOS1571",
)

EQUIP_START = 22
EQUIP_BODY = 23
EQUIP_END = 34
MAX_INV_SLOTS = 22
MAX_FLOOR_ITEMS = 42
PFLAG_RESIST_FIRE = 0x01

ELEMENTS = (
    (4, "Frost", False, (0, 1, 0, 0)),
    (1, "Lightning", False, (0, 0, 0, 1)),
    (2, "Gas", False, None),
    (5, "Fire", False, (1, 1, 1, 0)),
    (3, "Acid", True, (1, 0, 1, 0)),
)

PACK_SAMPLE_ITEMS = (
    ITEM_WOODEN_TORCH,
    ITEM_POTION_OF_CURE_LIGHT_WOUNDS,
    ITEM_SCROLL_OF_IDENTIFY,
    ITEM_RING_OF_PROTECTION,
)

MAX_OVL_BY_PORT = {
    "c128": 4,
    "c128-256k": 4,
    "c128-vdc64k": 4,
    "c128-cart": 4,
    "c64": 6,
    "c64-noreu": 6,
    "c64-cart": 6,
    "plus4": 7,
    "plus4-cart": 7,
}

# Expected active overlay ID when mbb_inven_damage and mbb_scan_inv_vuln execute:
# C64/Plus/4 run mbb_inven_damage in OVL_TOWN (2), scanning in OVL_CHEST (10) / OVL_ITEMS (7);
# C128 runs mbb_inven_damage in C128_ITEMS_OVERLAY_ID (7) and pre-scans in C128_MODAL_OVERLAY_ID (9).
EXPECTED_OVLS_BY_PORT = {
    "c128": (7, 9),
    "c128-256k": (7, 9),
    "c128-vdc64k": (7, 9),
    "c128-cart": (7, 9),
    "c64": (2, 10),
    "c64-noreu": (2, 10),
    "c64-cart": (2, 10),
    "plus4": (2, 7),
    "plus4-cart": (2, 7),
}


def scrub_rom_env() -> None:
    for var in ROM_ENV_VARS:
        os.environ.pop(var, None)


def sym_addr(abi: object, name: str) -> int:
    syms = getattr(abi, "all_symbols", {})
    if name not in syms:
        raise KeyError(f"missing symbol {name}")
    return syms[name][0]


def drain_more(game: object, obs: object, msgs: list[str] | None = None, limit: int = 12) -> object:
    if msgs is not None:
        msgs.append(obs.rows[0].strip())
    for _ in range(limit):
        if obs.mode != Mode.DISMISS:
            return obs
        obs = game.press(0x20)
        if msgs is not None:
            msgs.append(obs.rows[0].strip())
    return obs


def start_warrior_dl1(worker: Worker) -> object:
    obs = worker.start_at_title()
    game = worker.game
    assert game is not None
    for key in (0x4E, 0x41, 0x0D, 0x41, 0x41, 0x0D, 0x42):
        obs = game.press(key)
    obs = drain_more(game, obs)
    assert obs.mode == Mode.COMMAND and obs.dlvl == 0, f"expected town command mode, got {obs.mode} dlvl={obs.dlvl}"

    cols = game.abi.hal_layout_map_cols
    px, py = obs.pos
    tile_addr = game.abi.MAP_BASE + py * cols + px
    stairs = game.abi.TILE_STAIRS_DN | game.abi.FLAG_OCCUPIED | game.abi.FLAG_VISITED | game.abi.FLAG_LIT
    game.mon.mem_set(tile_addr, bytes([stairs]), game.map_bank)
    obs = drain_more(game, game.press(0x3E))
    assert obs.mode == Mode.COMMAND and obs.dlvl == 1, f"expected DL1 command mode, got {obs.mode} dlvl={obs.dlvl}"
    return obs


def seed_pack(mon: object, abi: object, ram: int) -> None:
    inv_id_addr = sym_addr(abi, "inv_item_id")
    inv_qty_addr = sym_addr(abi, "inv_qty")
    inv_p1_addr = sym_addr(abi, "inv_p1")
    inv_hit_addr = sym_addr(abi, "inv_to_hit")
    inv_dam_addr = sym_addr(abi, "inv_to_dam")
    inv_ac_addr = sym_addr(abi, "inv_to_ac")
    inv_flg_addr = sym_addr(abi, "inv_flags")
    inv_ego_addr = sym_addr(abi, "inv_ego")

    ids = bytes([item_slot(PACK_SAMPLE_ITEMS[slot % len(PACK_SAMPLE_ITEMS)]) for slot in range(MAX_INV_SLOTS)])
    egos = bytes([item_page(PACK_SAMPLE_ITEMS[slot % len(PACK_SAMPLE_ITEMS)]) for slot in range(MAX_INV_SLOTS)])
    mon.mem_set(inv_id_addr, ids, ram)
    mon.mem_set(inv_ego_addr, egos, ram)
    mon.mem_set(inv_qty_addr, b"\x02" * MAX_INV_SLOTS, ram)
    mon.mem_set(inv_ac_addr, b"\x00" * MAX_INV_SLOTS, ram)
    mon.mem_set(inv_flg_addr, b"\x00" * MAX_INV_SLOTS, ram)
    mon.mem_set(inv_p1_addr, b"\x00" * MAX_INV_SLOTS, ram)
    mon.mem_set(inv_hit_addr, b"\x00" * MAX_INV_SLOTS, ram)
    mon.mem_set(inv_dam_addr, b"\x00" * MAX_INV_SLOTS, ram)


def main() -> int:
    scrub_rom_env()
    parser = argparse.ArgumentParser(description="Product-binary 5-element breath + 22-slot pack smoke test")
    parser.add_argument("--port", default="c128", choices=tuple(MAX_OVL_BY_PORT))
    parser.add_argument("--boot-disk", type=Path, default=None, help="optional override disk/d71 path")
    parser.add_argument("--vs", type=Path, default=None, help="optional override .vs symbol path")
    parser.add_argument("--vice", default=None, help="optional emulator binary override")
    parser.add_argument("--timeout", type=float, default=20.0, help="wall-clock timeout per element (s)")
    args = parser.parse_args()

    port = PORTS[args.port]
    base_build = Build.shipping(port)
    vs_path = args.vs.resolve() if args.vs else base_build.vs
    prg_path = (vs_path.parent / port.program) if args.vs else base_build.prg
    build = Build(
        disk=args.boot_disk.resolve() if args.boot_disk else base_build.disk,
        prg=prg_path,
        vs=vs_path,
        port=port.name,
    )
    smoke_root = Path(os.environ["TMPDIR"]) if os.environ.get("TMPDIR") else (PLAYTEST_OUT / "smoke")
    smoke_root.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix=f"breath_{port.name}_", dir=smoke_root))
    worker_id = ((os.getpid() * 7) % 900) + 50
    # VICE x128 snapshot restore does not restore 64 KB VDC addressing, so force cold boot.
    extra_args = ("-VDC64KB",) if port.name == "c128-vdc64k" else ()
    worker = Worker(
        run_dir,
        worker_id=worker_id,
        emulator=args.vice,
        hang_emulated_seconds=300.0,
        extra_args=extra_args,
        build=build,
    )
    try:
        obs = start_warrior_dl1(worker)
        game = worker.game
        assert game is not None
        mon, abi = game.mon, game.abi
        baseline_sp = obs.sp

        kind = next(
            (obs.monsters[i * abi.MONSTER_ENTRY_SIZE + abi.MX_TYPE]
             for i in range(abi.MAX_MONSTERS)
             if obs.monsters[i * abi.MONSTER_ENTRY_SIZE + abi.MX_TYPE] < abi.CATALOG_DUNGEON_CREATURES),
            0,
        )

        # Clamp/relocate player safely inside interior bounds so 5x5 tile setup never touches outside MAP_BASE
        cols = abi.hal_layout_map_cols
        rows = abi.hal_layout_map_rows
        px, py = obs.pos
        px = max(3, min(cols - 4, px))
        py = max(3, min(rows - 4, py))
        mon.mem_set(sym_addr(abi, "zp_player_x"), bytes([px, py]), game.ram)
        mon.mem_set(abi.player_data + abi.PL_MAP_X, bytes([px, py]), game.ram)

        open_lit = abi.TILE_FLOOR | abi.FLAG_VISITED | abi.FLAG_LIT
        for dy in range(-2, 3):
            row = bytes([open_lit] * 5)
            mon.mem_set(abi.MAP_BASE + (py + dy) * cols + (px - 2), row, game.map_bank)
        mon.mem_set(abi.MAP_BASE + py * cols + (px - 1), bytes([open_lit | abi.FLAG_OCCUPIED]), game.map_bank)

        mt_size = abi.MAX_MONSTERS * abi.MONSTER_ENTRY_SIZE
        mon.mem_set(abi.monster_table, bytes([0] * mt_size), game.ram)
        for i in range(abi.MAX_MONSTERS):
            mon.mem_set(abi.monster_table + i * abi.MONSTER_ENTRY_SIZE + abi.MX_TYPE, bytes([FI_EMPTY]), game.ram)

        mon.mem_set(sym_addr(abi, "zp_item_count"), b"\x00", game.ram)
        mon.mem_set(sym_addr(abi, "fi_item_id"), bytes([FI_EMPTY] * MAX_FLOOR_ITEMS), game.ram)

        mon.mem_set(sym_addr(abi, "cr_spell_flags") + kind, b"\x02", game.ram)
        mon.mem_set(sym_addr(abi, "cr_spell_flags2") + kind, b"\x00", game.ram)
        mon.mem_set(sym_addr(abi, "cr_speed") + kind, b"\x01", game.ram)
        mon.mem_set(sym_addr(abi, "cr_mflags") + kind, b"\x00", game.ram)
        mon.mem_set(sym_addr(abi, "player_pflags"), b"\x00", game.ram)
        mon.mem_set(sym_addr(abi, "player_pflags2"), b"\x00", game.ram)

        inv_id_addr = sym_addr(abi, "inv_item_id")
        inv_qty_addr = sym_addr(abi, "inv_qty")
        inv_p1_addr = sym_addr(abi, "inv_p1")
        inv_hit_addr = sym_addr(abi, "inv_to_hit")
        inv_dam_addr = sym_addr(abi, "inv_to_dam")
        inv_ac_addr = sym_addr(abi, "inv_to_ac")
        inv_flg_addr = sym_addr(abi, "inv_flags")
        inv_ego_addr = sym_addr(abi, "inv_ego")

        mon.mem_set(inv_id_addr + EQUIP_START, bytes([FI_EMPTY] * (EQUIP_END - EQUIP_START)), game.ram)
        mon.mem_set(inv_id_addr + EQUIP_BODY, bytes([item_slot(ITEM_CHAIN_MAIL)]), game.ram)
        mon.mem_set(inv_ego_addr + EQUIP_BODY, bytes([item_page(ITEM_CHAIN_MAIL)]), game.ram)
        mon.mem_set(inv_qty_addr + EQUIP_BODY, b"\x01", game.ram)
        mon.mem_set(inv_ac_addr + EQUIP_BODY, b"\x0a", game.ram)
        mon.mem_set(inv_flg_addr + EQUIP_BODY, b"\x00", game.ram)
        mon.mem_set(inv_p1_addr + EQUIP_BODY, b"\x00", game.ram)
        mon.mem_set(inv_hit_addr + EQUIP_BODY, b"\x00", game.ram)
        mon.mem_set(inv_dam_addr + EQUIP_BODY, b"\x00", game.ram)

        seed_pack(mon, abi, game.ram)

        combat_buf_addr = sym_addr(abi, "combat_msg_buf")
        rng_addr = game.rng_addr()

        expected_inven_ovl, expected_scan_ovl = EXPECTED_OVLS_BY_PORT[port.name]
        has_vuln_tramp = "tramp_mbb_vuln_inv" in getattr(abi, "all_symbols", {})

        state = {
            "ovl": 0,
            "vuln_tramp": 0,
            "scan_inv": 0,
            "inven_dmg": 0,
            "inven_active": False,
            "seed_fire_hit": False,
            "captured_bitmap": None,
        }

        def reset_turn_state(*, seed_fire_hit: bool = False) -> None:
            state["ovl"] = 0
            state["vuln_tramp"] = 0
            state["scan_inv"] = 0
            state["inven_dmg"] = 0
            state["inven_active"] = False
            state["seed_fire_hit"] = seed_fire_hit
            state["captured_bitmap"] = None

        ovl_cp = mon.checkpoint_set(sym_addr(abi, "overlay_load"))
        scan_cp = mon.checkpoint_set(sym_addr(abi, "mbb_scan_inv_vuln"))
        inven_cp = mon.checkpoint_set(sym_addr(abi, "mbb_inven_damage"))
        rng_cp = mon.checkpoint_set(sym_addr(abi, "rng_range"))

        def on_inven_enter(stop: object) -> None:
            if game._rom_status(stop) is not None:
                return
            if mon.mem_get(abi.current_overlay, 1, game.ram)[0] != expected_inven_ovl:
                return
            state["inven_dmg"] += 1
            state["inven_active"] = True
            if state["seed_fire_hit"]:
                # Deterministic LFSR state: first rng_range(100) returns 0 < 2 -> destroys top vulnerable slot
                mon.mem_set(rng_addr, b"\x01\x00\x00\x00", game.ram)

        def on_scan(stop: object) -> None:
            if game._rom_status(stop) is not None:
                return
            if mon.mem_get(abi.current_overlay, 1, game.ram)[0] != expected_scan_ovl:
                return
            state["scan_inv"] += 1

        def on_rng(_stop: object) -> None:
            if state["inven_active"] and state["captured_bitmap"] is None:
                state["captured_bitmap"] = list(mon.mem_get(combat_buf_addr, MAX_INV_SLOTS, game.ram))

        game.stop_hooks[ovl_cp] = lambda _s: state.__setitem__("ovl", state["ovl"] + 1)
        game.stop_hooks[scan_cp] = on_scan
        game.stop_hooks[inven_cp] = on_inven_enter
        game.stop_hooks[rng_cp] = on_rng

        if has_vuln_tramp:
            vuln_cp = mon.checkpoint_set(sym_addr(abi, "tramp_mbb_vuln_inv"))

            def on_vuln_tramp(stop: object) -> None:
                if game._rom_status(stop) is not None:
                    return
                state["vuln_tramp"] += 1

            game.stop_hooks[vuln_cp] = on_vuln_tramp

        game.hang_emulated_seconds = 180.0
        game.resume_budget = args.timeout
        max_ovl = MAX_OVL_BY_PORT[port.name]

        def arm_turn(elem: int, *, pflags: int = 0) -> None:
            breather = bytes([px - 1, py, kind, 30, 0, 1, 0, 0, 0, 0, 0, 0])
            mon.mem_set(abi.monster_table, breather, game.ram)
            for slot_idx in range(1, abi.MAX_MONSTERS):
                mon.mem_set(abi.monster_table + slot_idx * abi.MONSTER_ENTRY_SIZE + abi.MX_TYPE, bytes([FI_EMPTY]), game.ram)
            mon.mem_set(sym_addr(abi, "zp_mon_count"), b"\x01", game.ram)
            mon.mem_set(sym_addr(abi, "cr_spell_chance") + kind, bytes([elem * 16 + 1]), game.ram)
            mon.mem_set(sym_addr(abi, "player_pflags"), bytes([pflags]), game.ram)
            mon.mem_set(sym_addr(abi, "zp_player_hp_lo"), b"\xc8", game.ram)
            mon.mem_set(sym_addr(abi, "zp_player_hp_hi"), b"\x00", game.ram)
            mon.mem_set(sym_addr(abi, "zp_player_mhp_lo"), b"\xc8", game.ram)
            mon.mem_set(sym_addr(abi, "zp_player_mhp_hi"), b"\x00", game.ram)
            mon.mem_set(abi.player_data + abi.PL_HP_LO, b"\xc8\x00\xc8\x00", game.ram)
            mon.mem_set(sym_addr(abi, "zp_eff_poison"), b"\x00", game.ram)

        for elem, label, expect_acid, vuln_mod4 in ELEMENTS:
            # Start each element with fresh pack quantities so earlier random hits do not carry over
            seed_pack(mon, abi, game.ram)
            arm_turn(elem)
            ac_before = mon.mem_get(inv_ac_addr + EQUIP_BODY, 1, game.ram)[0]
            reset_turn_state(seed_fire_hit=(elem == 5))

            msgs: list[str] = []
            t0 = time.monotonic()
            obs = drain_more(game, game.press(0x53), msgs=msgs)
            elapsed = time.monotonic() - t0
            state["inven_active"] = False

            ac_after = mon.mem_get(inv_ac_addr + EQUIP_BODY, 1, game.ram)[0]
            ac_drop = (ac_before - ac_after) & 0xFF
            hp = obs.hp

            assert obs.mode == Mode.COMMAND, f"{label}: expected COMMAND mode, got {obs.mode} ({obs.rows[0]!r})"
            assert obs.sp == baseline_sp, f"{label}: SP corrupted ${obs.sp:02X} != ${baseline_sp:02X}"
            assert obs.dlvl == 1 and obs.pos == (px, py), (
                f"{label}: position/dlvl changed to {obs.pos} dlvl={obs.dlvl}"
            )
            assert hp < 200, f"{label}: expected breath damage below 200 HP, got {hp}"
            expected_drop = 1 if expect_acid else 0
            assert ac_drop == expected_drop, f"{label}: EQUIP_BODY AC drop {ac_drop} != expected {expected_drop}"
            assert state["ovl"] <= max_ovl, f"{label}: overlay_load thrash ({state['ovl']} > {max_ovl})"

            if vuln_mod4 is None:
                assert state["scan_inv"] == 0 and state["inven_dmg"] == 0 and state["vuln_tramp"] == 0, (
                    f"{label}: expected 0 pack calls on Gas, got {state}"
                )
            else:
                assert state["scan_inv"] == 1 and state["inven_dmg"] == 1, (
                    f"{label}: expected scan_inv==1 and inven_dmg==1, got {state}"
                )
                if has_vuln_tramp:
                    assert state["vuln_tramp"] == 1, f"{label}: expected tramp_mbb_vuln_inv==1, got {state['vuln_tramp']}"
                expected_bitmap = [vuln_mod4[i % 4] for i in range(MAX_INV_SLOTS)]
                assert state["captured_bitmap"] == expected_bitmap, (
                    f"{label}: combat_msg_buf bitmap mismatch {state['captured_bitmap']} != {expected_bitmap}"
                )

            if elem == 5:
                qtys = list(mon.mem_get(inv_qty_addr, MAX_INV_SLOTS, game.ram))
                assert qtys[21] < 2 and sum(qtys) < 2 * MAX_INV_SLOTS, (
                    f"Fire: deterministic pack hit did not consume slot 21 ({qtys})"
                )
                for immune_slot in range(3, MAX_INV_SLOTS, 4):
                    assert qtys[immune_slot] == 2, f"Fire: immune Ring slot {immune_slot} damaged ({qtys[immune_slot]})"
                assert any("smoke coming from your pack" in m.lower() for m in msgs), (
                    f"Fire: missing pack-damage message in {msgs}"
                )

            print(
                f"  {port.name} {label:9s}: SP=${obs.sp:02X} HP={hp:3d}/200 "
                f"ac_drop={ac_drop} scan={state['scan_inv']} inven={state['inven_dmg']} "
                f"ovl={state['ovl']} tramp={state['vuln_tramp']} ({elapsed:.2f}s)"
            )

        # Verify PFLAG_RESIST_FIRE skips both scan and pack-damage overlay completely
        arm_turn(5, pflags=PFLAG_RESIST_FIRE)
        reset_turn_state()
        obs = drain_more(game, game.press(0x53))
        assert obs.mode == Mode.COMMAND, f"Resisted Fire left COMMAND mode: {obs.mode}"
        assert obs.hp < 200 and state["ovl"] <= max_ovl, (
            f"Resisted Fire unexpected hp={obs.hp} ovl={state['ovl']}"
        )
        assert obs.sp == baseline_sp and state["scan_inv"] == 0 and state["inven_dmg"] == 0 and state["vuln_tramp"] == 0, (
            f"Resisted Fire did not skip pack scan/damage: {state}"
        )

        # Verify empty pack skips pack-damage overlay completely
        mon.mem_set(inv_id_addr, bytes([FI_EMPTY] * MAX_INV_SLOTS), game.ram)
        arm_turn(5, pflags=0)
        reset_turn_state()
        obs = drain_more(game, game.press(0x53))
        assert obs.mode == Mode.COMMAND, f"Empty-pack Fire left COMMAND mode: {obs.mode}"
        assert obs.hp < 200 and state["ovl"] <= max_ovl, (
            f"Empty-pack Fire unexpected hp={obs.hp} ovl={state['ovl']}"
        )
        expected_empty_scans = 0 if has_vuln_tramp else 1
        assert (
            obs.sp == baseline_sp
            and state["scan_inv"] == expected_empty_scans
            and state["inven_dmg"] == 0
            and state["vuln_tramp"] == 0
        ), f"Empty-pack Fire unexpected pack/scan counts (expected scan={expected_empty_scans}): {state}"

        # Verify non-compact Warrior pack (slot 0 FI_EMPTY, vulnerable torches in slot 1)
        # still invokes pack damage and burns one torch instead of misreading slot 0 as empty.
        inv_qty_addr = sym_addr(abi, "inv_qty")
        inv_p1_addr = sym_addr(abi, "inv_p1")
        inv_hit_addr = sym_addr(abi, "inv_to_hit")
        inv_dam_addr = sym_addr(abi, "inv_to_dam")
        inv_flg_addr = sym_addr(abi, "inv_flags")
        inv_ego_addr = sym_addr(abi, "inv_ego")
        mon.mem_set(inv_id_addr, bytes([FI_EMPTY, item_slot(ITEM_WOODEN_TORCH)] + [FI_EMPTY] * (MAX_INV_SLOTS - 2)), game.ram)
        mon.mem_set(inv_ego_addr + 1, bytes([item_page(ITEM_WOODEN_TORCH)]), game.ram)
        mon.mem_set(inv_qty_addr + 1, b"\x04", game.ram)
        mon.mem_set(inv_ac_addr + 1, b"\x00", game.ram)
        mon.mem_set(inv_flg_addr + 1, b"\x00", game.ram)
        mon.mem_set(inv_p1_addr + 1, b"\x00", game.ram)
        mon.mem_set(inv_hit_addr + 1, b"\x00", game.ram)
        mon.mem_set(inv_dam_addr + 1, b"\x00", game.ram)
        arm_turn(5, pflags=0)
        reset_turn_state(seed_fire_hit=True)
        msgs = []
        obs = drain_more(game, game.press(0x53), msgs=msgs)
        state["inven_active"] = False
        assert obs.mode == Mode.COMMAND, f"Non-compact Fire left COMMAND mode: {obs.mode}"
        assert obs.sp == baseline_sp, f"Non-compact Fire SP corrupted ${obs.sp:02X} != ${baseline_sp:02X}"
        assert obs.hp < 200 and state["ovl"] <= max_ovl, (
            f"Non-compact Fire unexpected hp={obs.hp} ovl={state['ovl']}"
        )
        assert state["scan_inv"] == 1 and state["inven_dmg"] == 1, (
            f"Non-compact Fire skipped scan/inven: {state}"
        )
        if has_vuln_tramp:
            assert state["vuln_tramp"] == 1, f"Non-compact Fire tramp count != 1: {state}"
        expected_noncompact = [0, 1] + [0] * (MAX_INV_SLOTS - 2)
        assert state["captured_bitmap"] == expected_noncompact, (
            f"Non-compact Fire bitmap mismatch {state['captured_bitmap']} != {expected_noncompact}"
        )
        assert mon.mem_get(inv_qty_addr + 1, 1, game.ram)[0] == 3, (
            f"Non-compact Fire did not burn slot 1 torch ({mon.mem_get(inv_qty_addr + 1, 1, game.ram)[0]})"
        )
        assert any("smoke coming from your pack" in m.lower() for m in msgs), (
            f"Non-compact Fire missing pack-damage message in {msgs}"
        )

        print(f"PASS: breath_product_smoke ({port.name}, 5 elements + pack-hit + resist/empty/non-compact, SP=${baseline_sp:02X})")
        return 0
    finally:
        worker.stop()
        shutil.rmtree(run_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
