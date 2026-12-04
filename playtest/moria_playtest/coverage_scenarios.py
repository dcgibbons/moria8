"""Bounded, controlled feature checks through production input prompts.

Fixtures are explicitly separate from naturally played queue runs. Invocation:
python -m moria_playtest.coverage_scenarios TARGET OUT --build BUILD_ID
"""
from __future__ import annotations

import argparse
import json
import signal
import time
from pathlib import Path

from . import knowledge
from .game import Mode, derive_rng
from .item_coverage import ItemCoverage, summarize
from .launch import ROOT, Build
from .nav import find_tiles, read_map
from .ports import PORTS
from .recorder import SessionLog, write_json
from .tour import INV_FIELDS, Tour, TourFailed
from .worker import Worker


def monster_key(display: int, platform: str) -> int:
    if platform in ("cpm", "cpm8080"):
        if 97 <= display <= 122:
            return display - 32
        if 65 <= display <= 90:
            return display + 128
    else:
        if 1 <= display <= 26:
            return display + 64
        if 65 <= display <= 90:
            return display + 128
    raise ValueError(f"not an alphabetic creature glyph: {display}")


def record_evidence(out: Path, result: dict, items: dict, spells: dict) -> None:
    # A partially completed fixture must never mark its intended effect verified.
    items = json.loads(json.dumps(items))
    spells = json.loads(json.dumps(spells))
    if not result.get("passed"):
        for counts in items.values():
            counts["effect_verified"] = 0
        for counts in spells.values():
            counts["effect"] = 0
    metadata = {**result, "queue": "scenario", "goal": "coverage", "controlled": True}
    write_json(out / "result.json", {**metadata, "features": {"casts": spells, "casts_scope": "run"}})
    write_json(out / "item-coverage.json", {**metadata, "version": 1,
               "catalog": result.get("catalog", knowledge.item_catalog_signature()), "items": items})


class Scenario(Tour):
    def __init__(self, worker, obs, log, catalog):
        super().__init__(worker, obs)
        self.deadline = time.monotonic() + 23
        self.log = log
        self.catalog = catalog
        self.items = ItemCoverage()
        self.spells: dict[str, dict] = {}
        self.timers: list[int] = []

    def emit_items(self, decision=None):
        for kind, facts in self.items.observe(self.game, self.obs, decision or {}).items():
            self.log.event(kind, step=self.obs.step, **facts)

    def press(self, key):
        if time.monotonic() >= self.deadline:
            raise TourFailed("controlled scenario exceeded its 23 second input budget")
        self.emit_items({"key": key, "reason": "pick scripted item"})
        super().press(key)
        self.emit_items()

    def seed_item(self, name, qty=1):
        item = next(k for k in self.catalog.values() if k.name == name)
        slot = self.pack().index(255)
        page, low = divmod(item.id, 255)
        self.seed_slot(slot, (low, qty, 0, 0, 0, 0, 2, page * 0x40))
        return item.id, slot

    def invulnerability(self):
        item_id, slot = self.seed_item("Potion of Invulnerability", 32)
        for seed in range(16):
            self.poke(self.sym("eff_invuln_timer"), b"\0")
            self.poke(self.game.rng_addr(), derive_rng(1000 + seed, 1))
            self.press(ord("Q"))
            self.expect("quaff selector", lambda: self.obs.mode == Mode.ITEM)
            self.press(ord("?"))
            self.expect("filtered potion list", lambda: "Select item" in self.text())
            visible = self.peek(self.sym("piw_visible_slots"), self.peek(self.sym("piw_visible_count"), 1)[0])
            self.press(ord("A") + visible.index(slot))
            self.at_command("quaff returned to command")
            timer = self.peek(self.sym("eff_invuln_timer"), 1)[0]
            self.expect("invulnerability timer is 10..19 after the drinking turn", lambda: 10 <= timer <= 19)
            self.timers.append(timer)
            self.log.event("item_effect", id=item_id, effect_verified=True,
                           oracle="eff_invuln_timer after real quaff", timer=timer)

    def caster(self):
        pl = self.sym("player_data")
        self.poke(pl + self.abi.PL_LEVEL, b"\x28")
        self.poke(self.sym("zp_player_lvl"), b"\x28")
        for offset in (self.abi.PL_STR_BASE, self.abi.PL_STR_CUR):
            self.poke(pl + offset, bytes([118]) * 6)
        self.poke(pl + self.abi.PL_HP_LO, (400).to_bytes(2, "little") * 2 + bytes([161, 161]))
        self.poke(self.sym("zp_player_hp_lo"), (400).to_bytes(2, "little"))
        self.poke(self.sym("zp_player_mhp_lo"), (400).to_bytes(2, "little"))
        self.poke(self.sym("zp_player_mp"), bytes([161, 161]))
        self.poke(pl + self.abi.PL_SPELLS_LEARNT_0, (0x7fffffff).to_bytes(4, "little"))
        self.poke(pl + self.abi.PL_SPELLS_FORGOTTEN_0, bytes(4))
        for name in ("Spellbook Magick I", "Spellbook Magick II", "Spellbook The Mages Guide to Power"):
            self.seed_item(name)

    def dungeon(self):
        stairs = find_tiles(read_map(self.game), self.abi.hal_layout_map_cols, 9)
        self.expect("town has downstairs", lambda: bool(stairs))
        self._set_player_pos(*stairs[0])
        self.press(ord(">"))
        self.at_command("entered dungeon")
        self.expect("dungeon depth one", lambda: self.obs.dlvl == 1)

    def map_write(self, x, y, value):
        address = self.abi.MAP_BASE + y * self.abi.hal_layout_map_cols + x
        self.game.mon.mem_set(address, bytes([value]), self.game.map_bank)

    def monsters(self):
        table, size = self.sym("monster_table"), self.abi.MONSTER_ENTRY_SIZE
        tiles = read_map(self.game)
        cols = self.abi.hal_layout_map_cols
        for index, tile in enumerate(tiles):
            if tile & 1:
                self.map_write(index % cols, index // cols, tile & ~1)
        for slot in range(self.abi.MAX_MONSTERS):
            self.poke(table + slot * size, bytes([0, 0, 255]) + bytes(size - 3))
        display = self.peek(self.sym("cr_display"), 32)
        levels = self.peek(self.sym("cr_level"), 32)
        kinds = []
        for kind, glyph in enumerate(display):
            try:
                monster_key(glyph, self.game.port.platform)
            except ValueError:
                continue
            if levels[kind] <= 5 and (not kinds or glyph != display[kinds[0]]):
                kinds.append(kind)
            if len(kinds) == 2:
                break
        self.expect("two harmless alphabetic creature types", lambda: len(kinds) == 2)
        px, py = 40, 20
        self._set_player_pos(px, py)
        for x in range(px - 1, px + 5):
            for y in range(py - 1, py + 3):
                self.map_write(x, y, 0x0c)
        self.fixture = [(0, kinds[0], px + 2, py), (31, kinds[0], px + 3, py), (1, kinds[1], px + 2, py + 1)]
        for slot, kind, x, y in self.fixture:
            row = bytearray(size)
            row[:5] = bytes([x, y, kind, 65, 1])
            row[7] = 255
            self.poke(table + slot * size, row)
            self.map_write(x, y, 0x0d)
        self.poke(self.sym("zp_mon_count"), b"\3")
        return display[kinds[0]]

    def cast(self, name, letter, glyph=None):
        counters = self.spells.setdefault(name, {"cast": 0, "effect": 0})
        for _ in range(8):
            self.poke(self.sym("zp_player_mp"), b"\xa1")
            self.poke(self.sym("player_data") + self.abi.PL_MANA, b"\xa1")
            self.press(ord("M"))
            self.expect("book selector", lambda: "book" in self.text().lower())
            self.press(ord("D"))
            self.expect("fourth book spell selector", lambda: self.obs.mode == Mode.SPELL)
            self.press(ord(letter))
            counters["cast"] += 1
            self.settle()
            if self.obs.mode == Mode.GENOCIDE:
                self.press(monster_key(glyph, self.game.port.platform))
                self.at_command("genocide returned to command")
                return
            if any("fail" in row.lower() or "concentrat" in row.lower() for row in self.obs.rows[:2]):
                continue
            self.at_command("spell returned to command")
            return
        raise TourFailed(f"{name} failed eight consecutive casts")

    def destructive_spells(self):
        self.caster()
        self.dungeon()
        for name, letter in (("Genocide", "G"), ("Word of Destruction", "F")):
            glyph = self.monsters()
            pl = self.sym("player_data")
            xp = self.peek(pl + self.abi.PL_XP_0, 3)
            flags = self.peek(self.sym("zp_game_flags"), 1)[0]
            before = read_map(self.game)
            self.cast(name, letter, glyph)
            table, size = self.sym("monster_table"), self.abi.MONSTER_ENTRY_SIZE
            tiles = read_map(self.game)
            for slot, kind, x, y in self.fixture:
                expected = kind if name == "Genocide" and slot == 1 else 255
                self.expect(f"{name} monster slot {slot}", lambda slot=slot, expected=expected:
                            self.peek(table + slot * size + 2, 1)[0] == expected)
                self.expect(f"{name} occupancy slot {slot}", lambda x=x, y=y, expected=expected:
                            bool(tiles[y * self.abi.hal_layout_map_cols + x] & 1) == (expected != 255))
            self.expect("destructive spell gives no XP or victory", lambda:
                        self.peek(pl + self.abi.PL_XP_0, 3) == xp
                        and self.peek(self.sym("zp_game_flags"), 1)[0] & self.abi.GAME_FLAG_WINNER == flags & self.abi.GAME_FLAG_WINNER)
            if name == "Word of Destruction":
                self.expect("destruction blinds", lambda: self.peek(self.sym("zp_eff_blind"), 1)[0] > 0)
                self.expect("destruction changes terrain and preserves the player floor", lambda:
                            tiles != before and tiles[20 * self.abi.hal_layout_map_cols + 40] >> 4 == 0)
            self.spells[name]["effect"] += 1

    def interactions(self):
        self.caster()
        self.dungeon()
        self.monsters()
        # Page-one equipment must survive all eight parallel-array swaps.
        for name, slot, bonus in (("Mace", 22, 3), ("Dagger", 33, 7)):
            item = next(k for k in self.catalog.values() if k.name == name)
            page, low = divmod(item.id, 255)
            self.seed_slot(slot, (low, 1, 0, bonus, bonus + 1, 0, 2, page * 64))
        def equipment(slot):
            return bytes(self.peek(self.sym(field) + slot, 1)[0] for field in INV_FIELDS)
        primary, secondary = equipment(22), equipment(33)
        self.press(0xD8)
        self.at_command("exchange returned to command")
        self.expect("exchange preserves every item field", lambda: equipment(22) == secondary and equipment(33) == primary)
        self.poke(self.sym("inv_flags") + 22, b"\3")
        cursed = equipment(22)
        turn = self.peek(self.sym("zp_turn_lo"), 2)
        self.press(0xD8)
        self.at_command("cursed exchange returned to command")
        self.expect("cursed weapon refuses exchange without a turn", lambda:
                    equipment(22) == cursed and self.peek(self.sym("zp_turn_lo"), 2) == turn)
        # Plain open door, then real close and jam commands.
        self._set_player_pos(40, 20)
        self.map_write(39, 20, 0x7c)
        self.poke(self.sym("door_state_count"), b"\0")
        _, spike = self.seed_item("Iron Spike", 2)
        self.press(ord("C"))
        self.expect("close asks direction", lambda: self.obs.mode == Mode.DIRECTION)
        self.press(ord("H"))
        self.at_command("closed door returned to command")
        self.expect("door is closed", lambda: read_map(self.game)[20 * self.abi.hal_layout_map_cols + 39] >> 4 == 8)
        self.press(4)
        self.expect("jam asks direction", lambda: self.obs.mode == Mode.DIRECTION)
        self.press(ord("H"))
        self.at_command("jammed door returned to command")
        self.expect("jam consumes exactly one spike and records the stuck door", lambda:
                    self.peek(self.sym("inv_qty") + spike, 1)[0] == 1
                    and self.peek(self.sym("door_state_count"), 1)[0] == 1
                    and self.peek(self.sym("door_state_val"), 1)[0] == 148
                    and self.peek(self.sym("door_state_x"), 1)[0] == 39
                    and self.peek(self.sym("door_state_y"), 1)[0] == 20)

    def devices(self):
        self.caster()
        self.dungeon()
        self.monsters()
        item_id, slot = self.seed_item("Wand of Magic Missile")
        target = self.sym("monster_table")
        before = self.peek(target + 3, 2)
        for charges in (0, 8):
            self.poke(self.sym("inv_p1") + slot, bytes([charges]))
            spent = False
            for _ in range(8):
                self.press(ord("A"))
                self.expect("aim item selector", lambda: self.obs.mode == Mode.ITEM)
                self.press(ord("?"))
                count = self.peek(self.sym("piw_visible_count"), 1)[0]
                visible = self.peek(self.sym("piw_visible_slots"), count)
                self.press(ord("A") + visible.index(slot))
                if self.obs.mode == Mode.DIRECTION:
                    self.press(ord("L"))
                self.at_command("aim returned to command")
                remaining = self.peek(self.sym("inv_p1") + slot, 1)[0]
                if not charges:
                    message = self.text().lower()
                    if "fail" in message[:160]:
                        continue
                    self.expect("empty wand preserves target HP and zero charges", lambda:
                                remaining == 0 and self.peek(target + 3, 2) == before
                                and ("no charges" in message or "empty" in message))
                    spent = True
                    break
                if remaining < charges:
                    self.expect("successful wand use spends exactly one charge", lambda: remaining == charges - 1)
                    spent = True
                    break
            if charges:
                self.expect("charged wand actually damages the target", lambda:
                            spent and int.from_bytes(self.peek(target + 3, 2), "little") < int.from_bytes(before, "little"))
                self.log.event("item_effect", id=item_id, effect_verified=True,
                               oracle="target HP decreases after aimed Magic Missile")
            else:
                self.expect("empty-device path actually reached", lambda: spent)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=PORTS)
    parser.add_argument("out", type=Path)
    parser.add_argument("--build", default="")
    parser.add_argument("--case", choices=("invulnerability", "spells", "interactions", "devices"), default="invulnerability")
    args = parser.parse_args(argv)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    source = ROOT / "var/moria8/builds" / args.build if args.build else ROOT
    catalog_path = source / "platforms/shared/item_catalog/item_catalog_spec.json"
    result = {"id": out.name, "platform": args.target, "build": args.build or "working-tree",
              "character": "human-mage", "case": args.case, "catalog": knowledge.item_catalog_signature(catalog_path),
              "passed": False}
    log = SessionLog(out, {"mode": "controlled coverage"})
    worker = Worker(out, build=Build.from_out(source / "build", PORTS[args.target]), hang_emulated_seconds=24)
    scenario = None
    signal.signal(signal.SIGTERM, lambda signum, frame: sys_exit(signum))
    try:
        scenario = Scenario(worker, worker.start_at_title(), log, knowledge.item_catalog(catalog_path))
        scenario.chargen()
        if args.case == "invulnerability":
            scenario.invulnerability()
        elif args.case == "spells":
            scenario.destructive_spells()
        elif args.case == "interactions":
            scenario.interactions()
        else:
            scenario.devices()
        result["passed"] = True
    except Exception as exc:
        result["error"] = repr(exc)
        if scenario is not None:
            result["rows"] = scenario.obs.rows
    finally:
        worker.stop()
        result["checks"] = scenario.steps if scenario else []
        result["timers"] = scenario.timers if scenario else []
        record_evidence(out, result, summarize(out / "events.jsonl"), scenario.spells if scenario else {})
    print(json.dumps(result))
    return 0 if result["passed"] else 1


def sys_exit(signum):
    raise SystemExit(128 + signum)


if __name__ == "__main__":
    raise SystemExit(main())
