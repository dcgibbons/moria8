#!/usr/bin/env python3
"""Plus/4 disk crowded-level item pickup cache prewarm + warm_floor regression.

Reproduces the F0008.json DL19 failure shape (27 non-gold floor items + 19
carried inventory slots starting from an invalidated empty $0600-$07AF pool)
against the shipping `build/moria8-plus4.d64` image under true-drive stock 1541
and verifies two invariants:
  1. Level-entry `item_pickup_cache_prewarm`:
     - `ipc_warm_all` runs exactly once (never double-prewarms an empty pool)
     - `prewarm_u1_bp < 250` direct-sector seeks (early stop at `overflow == $80`)
     - `ipc_end` stays bounded inside `$0600..$07B0`
     - Returns to `Mode.COMMAND` on DL2 within `< 180 s` emulated
  2. Subsequent `item_pickup_cache_warm_floor` (monster drop / chest loot on the
     same already-overflowed crowded floor):
     - Runs at least once, triggers `ipc_warm_all == 0` times and `icr_send_u1_bp == 0`
       times (0 disk I/O; never wipes or re-reads the full 432 B cache)
"""
from __future__ import annotations

import argparse
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "playtest"))
sys.path.insert(0, str(ROOT / "tools"))

from item_ids import FI_EMPTY, ID_BY_SLUG, item_page, item_slot  # noqa: E402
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

MAX_FLOOR_ITEMS = 42
MAX_INV_SLOTS = 22
FLOOR_SEED_COUNT = 27
INV_SEED_COUNT = 19
IPC_BASE = 0x0600
IPC_END_LIMIT = 0x07B0

NON_GOLD_IDS = [lid for slug, lid in sorted(ID_BY_SLUG.items()) if not slug.startswith("GOLD_")]


def scrub_rom_env() -> None:
    for var in ROM_ENV_VARS:
        os.environ.pop(var, None)


def sym_addr(abi: object, name: str) -> int:
    syms = getattr(abi, "all_symbols", {})
    if name not in syms:
        raise KeyError(f"missing symbol {name}")
    return syms[name][0]


def drain_more(game: object, obs: object, limit: int = 8) -> object:
    for _ in range(limit):
        if obs.mode != Mode.DISMISS:
            return obs
        obs = game.press(0x20)
    return obs


def main() -> int:
    scrub_rom_env()
    parser = argparse.ArgumentParser(description="Plus/4 disk crowded prewarm & warm_floor regression smoke")
    parser.add_argument("--boot-d64", type=Path, default=None)
    parser.add_argument("--vs", type=Path, default=None)
    parser.add_argument("--vice", default=None)
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()

    port = PORTS["plus4"]
    base_build = Build.shipping(port)
    vs_path = args.vs.resolve() if args.vs else base_build.vs
    prg_path = (vs_path.parent / port.program) if args.vs else base_build.prg
    build = Build(
        disk=args.boot_d64.resolve() if args.boot_d64 else base_build.disk,
        prg=prg_path,
        vs=vs_path,
        port=port.name,
    )
    smoke_root = Path(os.environ["TMPDIR"]) if os.environ.get("TMPDIR") else (PLAYTEST_OUT / "smoke")
    smoke_root.mkdir(parents=True, exist_ok=True)
    run_dir = Path(tempfile.mkdtemp(prefix="plus4_prewarm_", dir=smoke_root))
    worker_id = ((os.getpid() * 7) % 900) + 50
    worker = Worker(
        run_dir,
        worker_id=worker_id,
        emulator=args.vice,
        hang_emulated_seconds=300.0,
        build=build,
    )
    try:
        obs = worker.start_at_title()
        game = worker.game
        assert game is not None
        mon, abi = game.mon, game.abi

        for key in (0x4E, 0x41, 0x0D, 0x41, 0x41, 0x0D, 0x42):
            obs = game.press(key)
        obs = drain_more(game, obs)
        assert obs.mode == Mode.COMMAND and obs.dlvl == 0

        cols = abi.hal_layout_map_cols
        px, py = obs.pos
        stairs = abi.TILE_STAIRS_DN | abi.FLAG_OCCUPIED | abi.FLAG_VISITED | abi.FLAG_LIT
        mon.mem_set(abi.MAP_BASE + py * cols + px, bytes([stairs]), game.map_bank)
        obs = drain_more(game, game.press(0x3E))
        assert obs.mode == Mode.COMMAND and obs.dlvl == 1

        px, py = obs.pos
        mon.mem_set(abi.MAP_BASE + py * cols + px, bytes([stairs]), game.map_bank)

        prewarm_addr = sym_addr(abi, "item_pickup_cache_prewarm")
        warm_floor_addr = sym_addr(abi, "item_pickup_cache_warm_floor")
        warm_all_addr = sym_addr(abi, "ipc_warm_all")
        u1_addr = sym_addr(abi, "icr_send_u1_bp")
        ipc_end_lo_addr = sym_addr(abi, "ipc_end_lo")
        ipc_end_hi_addr = sym_addr(abi, "ipc_end_hi")
        overflow_addr = sym_addr(abi, "ipc_pool_overflow")

        counts = {"prewarm_entries": 0, "warm_all": 0, "warm_floor": 0, "prewarm_u1_bp": 0, "total_u1_bp": 0}
        seeded = False

        def on_u1_bp(stop: object) -> None:
            if game._rom_status(stop) is not None:
                return
            counts["total_u1_bp"] += 1
            if seeded:
                counts["prewarm_u1_bp"] += 1

        def on_warm_floor(stop: object) -> None:
            if game._rom_status(stop) is not None:
                return
            counts["warm_floor"] += 1

        def on_warm_all(stop: object) -> None:
            if game._rom_status(stop) is not None:
                return
            counts["warm_all"] += 1

        def on_prewarm(stop: object) -> None:
            nonlocal seeded
            if game._rom_status(stop) is not None:
                return
            counts["prewarm_entries"] += 1
            if seeded:
                return
            seeded = True
            end_lo = mon.mem_get(ipc_end_lo_addr, 1, game.ram)[0]
            end_hi = mon.mem_get(ipc_end_hi_addr, 1, game.ram)[0]
            ipc_end = end_lo | (end_hi << 8)
            assert ipc_end == IPC_BASE, f"expected invalidated empty pool ${IPC_BASE:04X}, got ${ipc_end:04X}"

            fi_ids = [FI_EMPTY] * MAX_FLOOR_ITEMS
            fi_meta = [0] * MAX_FLOOR_ITEMS
            for idx in range(FLOOR_SEED_COUNT):
                lid = NON_GOLD_IDS[idx]
                fi_ids[idx] = item_slot(lid)
                fi_meta[idx] = item_page(lid)
            mon.mem_set(sym_addr(abi, "fi_item_id"), bytes(fi_ids), game.ram)
            mon.mem_set(sym_addr(abi, "fi_meta_hi"), bytes(fi_meta), game.ram)

            inv_ids = [FI_EMPTY] * MAX_INV_SLOTS
            inv_ego = [0] * MAX_INV_SLOTS
            for idx in range(INV_SEED_COUNT):
                lid = NON_GOLD_IDS[FLOOR_SEED_COUNT + idx]
                inv_ids[idx] = item_slot(lid)
                inv_ego[idx] = item_page(lid)
            mon.mem_set(sym_addr(abi, "inv_item_id"), bytes(inv_ids), game.ram)
            mon.mem_set(sym_addr(abi, "inv_ego"), bytes(inv_ego), game.ram)

        pre_cp = mon.checkpoint_set(prewarm_addr)
        wf_cp = mon.checkpoint_set(warm_floor_addr)
        warm_cp = mon.checkpoint_set(warm_all_addr)
        u1_cp = mon.checkpoint_set(u1_addr)
        game.stop_hooks[pre_cp] = on_prewarm
        game.stop_hooks[wf_cp] = on_warm_floor
        game.stop_hooks[warm_cp] = on_warm_all
        game.stop_hooks[u1_cp] = on_u1_bp

        game.hang_emulated_seconds = 180.0
        game.resume_budget = args.timeout
        clock0 = game.cpu_clock()
        t0 = time.monotonic()
        obs = drain_more(game, game.press(0x3E))
        wall_elapsed = time.monotonic() - t0
        emu_elapsed = (game.cpu_clock() - clock0) / port.cycles_per_second

        assert obs.mode == Mode.COMMAND and obs.dlvl == 2, f"expected DL2 command mode, got {obs.mode} dlvl={obs.dlvl}"
        end_lo = mon.mem_get(ipc_end_lo_addr, 1, game.ram)[0]
        end_hi = mon.mem_get(ipc_end_hi_addr, 1, game.ram)[0]
        ipc_end = end_lo | (end_hi << 8)
        overflow = mon.mem_get(overflow_addr, 1, game.ram)[0]

        assert seeded, "item_pickup_cache_prewarm hook never fired"
        assert counts["prewarm_entries"] == 1, f"expected 1 prewarm entry on DL2 transition, got {counts['prewarm_entries']}"
        assert counts["warm_all"] == 1, f"expected single ipc_warm_all pass, ran {counts['warm_all']} times"
        assert counts["prewarm_u1_bp"] < 250, f"too many U1 sector reads after overflow: {counts['prewarm_u1_bp']}"
        assert overflow == 0x80, f"expected ipc_pool_overflow == $80, got ${overflow:02X}"
        assert IPC_BASE < ipc_end <= IPC_END_LIMIT, f"unexpected ipc_end ${ipc_end:04X}"
        assert emu_elapsed < 180.0, f"prewarm took too long: {emu_elapsed:.1f}s emulated"

        # Phase 2: monster drop on the same already-overflowed floor must trigger
        # item_pickup_cache_warm_floor without calling ipc_warm_all or any U1 reads.
        px, py = obs.pos
        open_tile = abi.TILE_FLOOR | abi.FLAG_OCCUPIED | abi.FLAG_VISITED | abi.FLAG_LIT
        mon.mem_set(abi.MAP_BASE + py * cols + px, bytes([open_tile]), game.map_bank)
        mon.mem_set(sym_addr(abi, "zp_item_count"), bytes([FLOOR_SEED_COUNT]), game.ram)
        mon.mem_set(sym_addr(abi, "md_count"), b"\x01", game.ram)
        mon.mem_set(sym_addr(abi, "md_x"), bytes([px]), game.ram)
        mon.mem_set(sym_addr(abi, "md_y"), bytes([py]), game.ram)
        mon.mem_set(sym_addr(abi, "md_flags"), b"\x01", game.ram)  # bit 0 = drop object

        pre_wf_u1 = counts["total_u1_bp"]
        prewarm_warm_all = counts["warm_all"]
        counts["warm_all"] = 0
        counts["warm_floor"] = 0
        obs = drain_more(game, game.press(0x53))  # 's' consumes turn -> chest_fulfill_loot -> item_pickup_cache_warm_floor
        wf_u1 = counts["total_u1_bp"] - pre_wf_u1
        overflow_after_wf = mon.mem_get(overflow_addr, 1, game.ram)[0]

        assert obs.mode == Mode.COMMAND, f"warm_floor turn did not return to COMMAND: {obs.mode}"
        assert counts["warm_floor"] >= 1, "item_pickup_cache_warm_floor never ran on staged monster drop"
        assert counts["warm_all"] == 0, f"warm_floor rewarmed overflowed pool ({counts['warm_all']} times)"
        assert wf_u1 == 0, f"warm_floor performed {wf_u1} disk U1 reads on already-overflowed pool"
        assert overflow_after_wf == 0x80, f"overflow flag lost: ${overflow_after_wf:02X}"

        print(
            f"PASS: prewarm_overflow_smoke (warm_all={prewarm_warm_all}, "
            f"prewarm_u1_bp={counts['prewarm_u1_bp']}, warm_floor_u1={wf_u1}, "
            f"ipc_end=${ipc_end:04X}, overflow=${overflow_after_wf:02X}, "
            f"emu={emu_elapsed:.1f}s, wall={wall_elapsed:.2f}s)"
        )
        return 0
    finally:
        worker.stop()
        shutil.rmtree(run_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
