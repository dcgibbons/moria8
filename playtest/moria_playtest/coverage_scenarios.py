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
from .game import KEY_SPACE, Mode, derive_rng
from .item_coverage import ItemCoverage, inventory, summarize
from .launch import ROOT, Build
from .nav import find_tiles, read_map
from .ports import PORTS
from .recorder import SessionLog, write_json
from .tour import INV_FIELDS, Tour, TourFailed
from .worker import Worker

KEY_WIZARD = 0x17
KEY_GAIN = ord("F")
ROGUE_PRE_IDENTIFY_MASK = bytes([0xBE, 0x2E, 0x03, 0x00])

CASE_CLASSES: dict[str, tuple[str, str]] = {
    "invulnerability": ("B", "human-mage"),
    "spells": ("B", "human-mage"),
    "interactions": ("B", "human-mage"),
    "devices": ("B", "human-mage"),
    "ranger-spells": ("E", "human-ranger"),
    "rogue-identify": ("D", "human-rogue"),
    "priest-prayers": ("C", "human-priest"),
    "paladin-holy-word": ("F", "human-paladin"),
}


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
    def __init__(self, worker, obs, log, catalog, *, deadline_s: float = 23.0):
        super().__init__(worker, obs)
        self._budget_s = deadline_s
        self.deadline = time.monotonic() + deadline_s
        self.log = log
        self.catalog = catalog
        self.items = ItemCoverage()
        self.spells: dict[str, dict] = {}
        self.timers: list[int] = []
        self._patched_mflag: tuple[int, int] | None = None

    def chargen_class(self, klass: str = "B") -> None:
        self.game.seed_title(1001)
        for _ in range(60):
            if self.obs.mode == Mode.COMMAND:
                break
            key = self.game.chargen_key(self.obs, race="A", klass=klass) if self.obs.mode == Mode.CHARGEN \
                else KEY_SPACE
            self.press(key)
        self.expect("chargen reaches the town", lambda: self.obs.mode == Mode.COMMAND and self.obs.dlvl == 0)

    def _select_pack_slot(self, cmd_key: int, slot: int, what: str) -> None:
        self.press(cmd_key)
        self.expect(f"{what} selector", lambda: self.obs.mode in (Mode.ITEM, Mode.SPELL) or "book" in self.text().lower())
        count = self.peek(self.sym("piw_visible_count"), 1)[0]
        visible = self.peek(self.sym("piw_visible_slots"), count) if count else b""
        if slot not in visible:
            raise TourFailed(f"{what} slot {slot} missing from visible slots {list(visible)}")
        self.press(ord("A") + visible.index(slot))

    def enable_wizard(self) -> None:
        if self.peek(self.sym("zp_game_flags"), 1)[0] & self.abi.GAME_FLAG_WIZARD:
            return
        self.press(KEY_WIZARD)
        self.settle()
        self.expect("wizard confirmation prompt", lambda: "wizard" in self.text().lower())
        self.press(ord("Y"))
        self.at_command("wizard mode enabled")

    def _find_pack_slot(self, item_id: int) -> int:
        rows = inventory(self.game) or []
        slot = next((r[4] for r in rows if r[0] == item_id and r[4] < 22), None)
        if slot is None:
            raise TourFailed(f"item {item_id} missing from pack")
        return slot

    def emit_items(self, decision=None):
        for kind, facts in self.items.observe(self.game, self.obs, decision or {}).items():
            self.log.event(kind, step=self.obs.step, **facts)

    def press(self, key):
        if time.monotonic() >= self.deadline:
            raise TourFailed(f"controlled scenario exceeded its {self._budget_s:g} second input budget")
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

    def caster(
        self,
        books: tuple[str, ...] = ("Spellbook Magick I", "Spellbook Magick II", "Spellbook The Mages Guide to Power"),
        *,
        learnt_mask: int = 0x7FFFFFFF,
    ):
        pl = self.sym("player_data")
        self.poke(pl + self.abi.PL_LEVEL, b"\x28")
        self.poke(self.sym("zp_player_lvl"), b"\x28")
        for offset in (self.abi.PL_STR_BASE, self.abi.PL_STR_CUR):
            self.poke(pl + offset, bytes([118]) * 6)
        self.poke(pl + self.abi.PL_HP_LO, (400).to_bytes(2, "little") * 2 + bytes([161, 161]))
        self.poke(self.sym("zp_player_hp_lo"), (400).to_bytes(2, "little"))
        self.poke(self.sym("zp_player_mhp_lo"), (400).to_bytes(2, "little"))
        self.poke(self.sym("zp_player_mp"), bytes([161, 161]))
        self.poke(pl + self.abi.PL_SPELLS_LEARNT_0, learnt_mask.to_bytes(4, "little"))
        self.poke(pl + self.abi.PL_SPELLS_FORGOTTEN_0, bytes(4))
        for name in books:
            self.seed_item(name)

    def dungeon(self):
        stairs = find_tiles(read_map(self.game), self.abi.hal_layout_map_cols, 9)
        self.expect("town has downstairs", lambda: bool(stairs))
        self._set_player_pos(*stairs[0])
        self.press(ord(">"))
        self.at_command("entered dungeon")
        self.expect("dungeon depth one", lambda: self.obs.dlvl == 1)

    def map_write(self, x, y, value):
        offset = y * self.abi.hal_layout_map_cols + x
        if hasattr(self.game, "write_map_byte"):
            self.game.write_map_byte(offset, value)
        else:
            self.game.mon.mem_set(self.abi.MAP_BASE + offset, bytes([value]), self.game.map_bank)

    def _clear_monsters(self) -> None:
        if getattr(self, "_patched_mflag", None) is not None:
            pkind, orig_mflag = self._patched_mflag
            self.poke(self.sym("cr_mflags") + pkind, bytes([orig_mflag]))
            self._patched_mflag = None
        table, size = self.sym("monster_table"), self.abi.MONSTER_ENTRY_SIZE
        tiles = read_map(self.game)
        cols = self.abi.hal_layout_map_cols
        for index, tile in enumerate(tiles):
            if tile & 1:
                self.map_write(index % cols, index // cols, tile & ~1)
        empty_row = bytes([0, 0, self.abi.EMPTY_SLOT]) + bytes(size - 3)
        self.poke(table, empty_row * self.abi.MAX_MONSTERS)
        self.poke(self.sym("zp_mon_count"), b"\0")

    def monsters(self, *, required_mflags: int = 0):
        table, size = self.sym("monster_table"), self.abi.MONSTER_ENTRY_SIZE
        self._clear_monsters()
        max_c = (
            self.abi.CATALOG_DUNGEON_CREATURES if knowledge.uses_catalog()
            else getattr(self.abi, "TIER_DUNGEON_CREATURES", self.abi.CATALOG_DUNGEON_CREATURES)
        )
        display = self.peek(self.sym("cr_display"), min(32, max_c))
        levels = self.peek(self.sym("cr_level"), max_c)
        mflags = self.peek(self.sym("cr_mflags"), max_c) if required_mflags else b""
        cdefense = self.peek(self.sym("cr_cdefense"), max_c) if required_mflags else b""
        kinds = []
        if required_mflags:
            for kind in range(max_c):
                if (mflags[kind] & required_mflags) == required_mflags and levels[kind] <= 30 and not (cdefense[kind] & 0x80):
                    kinds = [kind, kind]
                    break
            if not kinds:
                kind = next((k for k in range(max_c) if levels[k] <= 30 and not (cdefense[k] & 0x80)), 0)
                self._patched_mflag = (kind, mflags[kind])
                self.poke(self.sym("cr_mflags") + kind, bytes([mflags[kind] | required_mflags]))
                kinds = [kind, kind]
        else:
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
        if required_mflags:
            for x in range(px - 2, px + 5):
                for y in range(py - 2, py + 3):
                    border = x in (px - 2, px + 4) or y in (py - 2, py + 2)
                    self.map_write(x, y, 0x10 if border else 0x0c)
            self.fixture = [(0, kinds[0], px + 2, py)]
        else:
            for x in range(px - 1, px + 5):
                for y in range(py - 1, py + 3):
                    self.map_write(x, y, 0x0c)
            self.fixture = [(0, kinds[0], px + 2, py), (31, kinds[0], px + 3, py), (1, kinds[1], px + 2, py + 1)]
        for slot, kind, x, y in self.fixture:
            row = bytearray(size)
            hp = 250 if required_mflags else 65
            row[self.abi.MX_X] = x
            row[self.abi.MX_Y] = y
            row[self.abi.MX_TYPE] = kind
            row[self.abi.MX_HP_LO:self.abi.MX_HP_LO + 2] = hp.to_bytes(2, "little")
            row[self.abi.MX_FLAGS] = self.abi.MF_VISIBLE if required_mflags else 0
            row[self.abi.MX_SLEEP_CUR] = 255
            self.poke(table + slot * size, row)
            self.map_write(x, y, 0x0d)
        self.poke(self.sym("zp_mon_count"), bytes([len(self.fixture)]))
        return display[kinds[0]] if kinds[0] < len(display) else 0

    def cast(
        self,
        name,
        letter,
        glyph=None,
        *,
        cmd_key: int = ord("M"),
        book_id: int = 189,
        pick_slot: int | None = None,
        max_attempts: int = 24,
    ):
        counters = self.spells.setdefault(name, {"cast": 0, "effect": 0})
        book_slot = self._find_pack_slot(book_id)
        for _ in range(max_attempts):
            self.poke(self.sym("zp_player_mp"), b"\xa1")
            self.poke(self.sym("player_data") + self.abi.PL_MANA, b"\xa1")
            self._select_pack_slot(cmd_key, book_slot, "book")
            self.expect("spell/prayer selector", lambda: self.obs.mode == Mode.SPELL)
            self.press(ord(letter))
            counters["cast"] += 1
            self.settle()
            if self.obs.mode == Mode.GENOCIDE:
                self.press(monster_key(glyph, self.game.port.platform))
                self.at_command("genocide returned to command")
                return
            if self.obs.mode == Mode.ITEM and pick_slot is not None:
                count = self.peek(self.sym("piw_visible_count"), 1)[0]
                visible = self.peek(self.sym("piw_visible_slots"), count) if count else b""
                if pick_slot not in visible:
                    raise TourFailed(f"target item slot {pick_slot} not in visible slots {list(visible)}")
                self.press(ord("A") + visible.index(pick_slot))
                self.at_command(f"{name} item selection returned to command")
                return
            if any("fail" in row.lower() or "concentrat" in row.lower() for row in self.obs.rows[:2]):
                continue
            self.at_command("spell returned to command")
            return
        raise TourFailed(f"{name} failed {max_attempts} consecutive casts")

    def _run_word_of_destruction(self, *, klass: str = "B") -> None:
        self.caster(learnt_mask=0x3FFFFFFF if klass == "E" else 0x7FFFFFFF)
        self.dungeon()
        names = (("Genocide", "G"), ("Word of Destruction", "F")) if klass == "B" else (("Word of Destruction", "F"),)
        for name, letter in names:
            glyph = self.monsters()
            pl = self.sym("player_data")
            xp = self.peek(pl + self.abi.PL_XP_0, 3)
            flags = self.peek(self.sym("zp_game_flags"), 1)[0]
            before = read_map(self.game)
            self.cast(name, letter, glyph, cmd_key=ord("M"), book_id=189)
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

    def destructive_spells(self):
        self._run_word_of_destruction(klass="B")

    def ranger_spells(self):
        self._run_word_of_destruction(klass="E")

    def rogue_identify(self):
        self.dungeon()
        self._clear_monsters()
        self.enable_wizard()
        pl = self.sym("player_data")
        self.poke(pl + self.abi.PL_LEVEL, bytes([28]))
        self.poke(self.sym("zp_player_lvl"), bytes([28]))
        self.poke(pl + self.abi.PL_INT_CUR, bytes([118]))
        self.poke(pl + self.abi.PL_SPELLS_LEARNT_0, ROGUE_PRE_IDENTIFY_MASK)
        self.poke(pl + self.abi.PL_SPELLS_FORGOTTEN_0, bytes(4))
        self.poke(pl + self.abi.PL_NEW_SPELLS, bytes([0]))
        self.press(KEY_WIZARD)
        self.press(ord("X"))
        self.at_command("wizard level-up to 29")
        if self.peek(pl + self.abi.PL_NEW_SPELLS, 1)[0] == 0:
            self.press(ord("5"))
            self.at_command("flush deferred level-up magic")
        self.expect("Rogue at clvl 29 with 12 spells gets 13th spell slot",
                    lambda: self.obs.clvl == 29 and self.peek(pl + self.abi.PL_NEW_SPELLS, 1)[0] == 1)
        self._set_hp(400)
        self.poke(pl + self.abi.PL_MHP_LO, (400).to_bytes(2, "little"))
        self.poke(self.sym("zp_player_mhp_lo"), (400).to_bytes(2, "little"))
        book_id, book_slot = self.seed_item("Spellbook Magick II")
        _, potion_slot = self.seed_item("Potion of Cure Serious Wounds")
        self.poke(self.sym("inv_flags") + potion_slot, b"\x00")
        self._select_pack_slot(KEY_GAIN, book_slot, "study book")
        self.expect("Rogue Study modal opens", lambda: self.obs.mode == Mode.SPELL)
        self.press(ord("A"))
        self.at_command("Rogue studied Identify")
        self.expect("Identify learnt bit 20 set and PL_NEW_SPELLS decremented",
                    lambda: bool(self.peek(pl + self.abi.PL_SPELLS_LEARNT_0 + 2, 1)[0] & 0x10)
                    and self.peek(pl + self.abi.PL_NEW_SPELLS, 1)[0] == 0)
        # Raise level after clvl-29 study verification so Identify cast failure drops from 81% to 33%.
        self.poke(pl + self.abi.PL_LEVEL, bytes([45]))
        self.poke(self.sym("zp_player_lvl"), bytes([45]))
        self.cast("Identify", "C", cmd_key=ord("M"), book_id=book_id, pick_slot=potion_slot)
        self.expect("Rogue Identify marked potion IF_IDENTIFIED",
                    lambda: bool(self.peek(self.sym("inv_flags") + potion_slot, 1)[0] & self.abi.IF_IDENTIFIED))
        self.spells["Identify"]["effect"] += 1

    def _set_hp(self, hp: int) -> None:
        pl = self.sym("player_data")
        raw = hp.to_bytes(2, "little")
        self.poke(pl + self.abi.PL_HP_LO, raw)
        self.poke(self.sym("zp_player_hp_lo"), raw)

    def _pray_heal(self, name: str, book_id: int, letter: str) -> None:
        self._set_hp(50)
        self.cast(name, letter, cmd_key=ord("P"), book_id=book_id)
        self.expect(f"{name} restores HP above 50",
                    lambda: int.from_bytes(self.peek(self.sym("zp_player_hp_lo"), 2), "little") > 50)
        self.spells[name]["effect"] += 1

    def _pray_holy_word(self) -> None:
        self.monsters(required_mflags=self.abi.CF_EVIL)
        table = self.sym("monster_table")
        self._set_hp(50)
        self.cast("Holy Word", "F", cmd_key=ord("P"), book_id=193)
        self.expect("Holy Word heals and hits evil creature", lambda:
                    int.from_bytes(self.peek(self.sym("zp_player_hp_lo"), 2), "little") > 50
                    and (self.peek(table + self.abi.MX_TYPE, 1)[0] == self.abi.EMPTY_SLOT
                         or int.from_bytes(self.peek(table + self.abi.MX_HP_LO, 2), "little") < 250))
        self.spells["Holy Word"]["effect"] += 1

    def priest_prayers(self):
        self.caster(
            ("Holy Book of Prayers Chants and Blessings", "Holy Book of Prayers Exorcism"),
            learnt_mask=0x7FFFFFFF,
        )
        self.dungeon()

        # Neutralize Poison (book 192, 'A')
        self.poke(self.sym("zp_eff_poison"), b"\x0a")
        self.cast("Neutralize Poison", "A", cmd_key=ord("P"), book_id=192)
        self.expect("Neutralize Poison clears poison timer", lambda: self.peek(self.sym("zp_eff_poison"), 1)[0] == 0)
        self.spells["Neutralize Poison"]["effect"] += 1

        # Cure Serious Wounds & Cure Critical Wounds (book 192, 'C', 'H') & Heal (book 193, 'C')
        self._pray_heal("Cure Serious Wounds", 192, "C")
        self._pray_heal("Cure Critical Wounds", 192, "H")
        self._pray_heal("Heal", 193, "C")

        # Turn Undead (book 192, 'I')
        self.monsters(required_mflags=self.abi.CF_UNDEAD)
        table = self.sym("monster_table")
        self.cast("Turn Undead", "I", cmd_key=ord("P"), book_id=192)
        self.expect("Turn Undead fears visible undead creature",
                    lambda: self.peek(table + self.abi.MX_CONFUSE, 1)[0] > 0)
        self.spells["Turn Undead"]["effect"] += 1

        # Dispel Evil (book 193, 'D')
        self.monsters(required_mflags=self.abi.CF_EVIL)
        self.cast("Dispel Evil", "D", cmd_key=ord("P"), book_id=193)
        self.expect("Dispel Evil damages or destroys evil creature", lambda:
                    self.peek(table + self.abi.MX_TYPE, 1)[0] == self.abi.EMPTY_SLOT
                    or int.from_bytes(self.peek(table + self.abi.MX_HP_LO, 2), "little") < 250)
        self.spells["Dispel Evil"]["effect"] += 1

        # Glyph of Warding (book 193, 'E')
        self.monsters()
        self.poke(self.sym("glyph_active"), bytes(4))
        self.cast("Glyph of Warding", "E", cmd_key=ord("P"), book_id=193)
        self.expect("Glyph of Warding activates a floor glyph", lambda: any(self.peek(self.sym("glyph_active"), 4)))
        self.spells["Glyph of Warding"]["effect"] += 1

        # Holy Word (book 193, 'F')
        self._pray_holy_word()

        # Earthquake (book 192, 'F')
        self.monsters()
        before = read_map(self.game)
        self.cast("Earthquake", "F", cmd_key=ord("P"), book_id=192)
        self.expect("Earthquake alters dungeon terrain", lambda: read_map(self.game) != before)
        self.spells["Earthquake"]["effect"] += 1

    def paladin_holy_word(self):
        self.caster(("Holy Book of Prayers Exorcism",), learnt_mask=0x7FFFFFFF)
        self.dungeon()
        self._pray_holy_word()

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
    parser.add_argument("--case", choices=tuple(CASE_CLASSES), default="invulnerability")
    args = parser.parse_args(argv)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    klass, character = CASE_CLASSES[args.case]
    source = ROOT / "var/moria8/builds" / args.build if args.build else ROOT
    catalog_path = source / "platforms/shared/item_catalog/item_catalog_spec.json"
    result = {"id": out.name, "platform": args.target, "build": args.build or "working-tree",
              "character": character, "case": args.case, "catalog": knowledge.item_catalog_signature(catalog_path),
              "passed": False}
    log = SessionLog(out, {"mode": "controlled coverage"})
    worker = Worker(out, build=Build.from_out(source / "build", PORTS[args.target]), hang_emulated_seconds=60)
    scenario = None
    signal.signal(signal.SIGTERM, lambda signum, frame: sys_exit(signum))
    try:
        deadline_s = 60.0 if args.case == "priest-prayers" else 35.0
        scenario = Scenario(worker, worker.start_at_title(), log, knowledge.item_catalog(catalog_path),
                            deadline_s=deadline_s)
        scenario.chargen_class(klass=klass)
        dispatch = {
            "invulnerability": scenario.invulnerability,
            "spells": scenario.destructive_spells,
            "interactions": scenario.interactions,
            "devices": scenario.devices,
            "ranger-spells": scenario.ranger_spells,
            "rogue-identify": scenario.rogue_identify,
            "priest-prayers": scenario.priest_prayers,
            "paladin-holy-word": scenario.paladin_holy_word,
        }
        dispatch[args.case]()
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
