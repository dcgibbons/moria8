"""One-off targeted Wizard-Mode tester for unverified item-catalog entries.

Scans ``var/moria8`` coverage evidence for catalog items with zero passed
controlled ``effect_verified`` evidence (or all items with ``--all``), boots a
Human Priest (and Human Mage if Mage spellbooks are targeted) in Wizard Mode
through real UI prompts on the requested port(s), verifies observable
state/message effect oracles, and writes controlled ``item-coverage.json`` /
``result.json`` records into ``var/moria8/scenarios/`` so the dashboard Coverage
view displays them separately from natural runs.
"""
from __future__ import annotations

import argparse
import json
import signal
import time
from collections import defaultdict
from pathlib import Path
from typing import Any

from . import dashboard, knowledge
from .coverage_scenarios import record_evidence
from .game import KEY_RETURN, KEY_SPACE, Mode, message_text
from .item_coverage import ItemCoverage, PACK_SLOTS, inventory, summarize
from .knowledge import ItemKind
from .launch import ROOT, Build
from .nav import DIRECTION_KEYS, WALKABLE_TYPES, first_step, read_map
from .ports import PORTS
from .recorder import SessionLog
from .tour import SEED, Tour, TourFailed
from .worker import Worker

KEY_WIZARD = 0x17        # CTRL+W
KEY_EAT = 0xC5           # SHIFT+E (translated to ASCII 'E' on CP/M)
KEY_REFUEL = 0xD2        # SHIFT+R (translated to ASCII 'R' on CP/M)
KEY_JAM = 0x04           # CTRL+D
KEY_TUNNEL = ord("+")    # CMD_TUNNEL
KEY_CANCEL = 0x03        # RUN/STOP on all 6502 ports (incl. C128) -> ESC on CP/M

DEFAULT_HOME = ROOT / "var" / "moria8"
DEFAULT_PORTS = ("c64", "cpm", "cpm8080")
MAX_FLOOR_ITEMS = 42
MAX_DOOR_STATES = 16
EQUIP_WEAPON_SLOT = 22
EQUIP_ARMOR_SLOT = 23
CHEST_P1_OPENED = 0x80
CHEST_OPEN_WORDS = ("already open", "unlocked", "nothing inside", "empty", "destroyed", "exploded")
TUNNEL_OK_WORDS = ("dig in", "finished the tunnel", "found something", "crumbles")
WALL_TYPES = (0x1, 0x2, 0x3, 0x4, 0x5)
WIZARD_TARGET_LEVEL = 35

RATION_FOOD_ID = 41
POTION_GAIN_DEX_ID = 77
POTION_LOSE_MEMORIES_ID = 81
POTION_SALT_WATER_ID = 82
SCROLL_IDENTIFY_ID = 98
SCROLL_REMOVE_CURSE_ID = 99
SCROLL_RECHARGING_ID = 121
WAND_LIGHT_ID = 137
STAFF_REMOVE_CURSE_ID = 180
MAGE_BOOK_IDS = frozenset({186, 187, 188, 189})
BRASS_LANTERN_ID = 194
FLASK_OIL_ID = 196
LEATHER_ARMOR_ID = 213
DAGGER_ID = 265
RING_WOE_ID = 326

ENCHANT_CURSE_SCROLL_IDS = frozenset({95, 96, 97, 127, 128, 129, 130})
RESET_LEVEL_SCROLL_IDS = frozenset({101, 103, 104, 115, 117, 118, 119, 120, 123, 128, 130, 131, 135, 136})
RESET_LEVEL_STAFF_IDS = frozenset({167, 168, 169, 170, 172, 178, 179, 184, 185})
RESET_LEVEL_WAND_IDS = frozenset({142, 143, 144, 151, 152, 160})


class GapCheckError(RuntimeError):
    """Raised when an item's command flow or effect oracle fails."""


def find_untested_items(
    home: Path,
    catalog_path: Path | None = None,
    *,
    include_all: bool = False,
    natural_only: bool = False,
    platform: str | None = None,
    build: str | None = None,
    ids: set[int] | None = None,
    categories: set[str] | None = None,
) -> list[ItemKind]:
    """Return catalog items sorted by ``(category, id)`` lacking coverage."""
    catalog = knowledge.item_catalog(catalog_path)
    signature = knowledge.item_catalog_signature(catalog_path)
    usable = {
        str(item.id): item
        for item in catalog.values()
        if item.category not in dashboard.NOT_USED
    }
    verified = {iid: 0 for iid in usable}
    if not include_all and home.is_dir():
        paths = list(home.glob("runs/*/item-coverage.json"))
        if not natural_only:
            paths.extend(home.glob("scenarios/*/item-coverage.json"))
        for path in paths:
            try:
                data = json.loads(path.read_text())
            except (OSError, ValueError):
                continue
            if data.get("catalog") != signature:
                continue
            if platform and data.get("platform") != platform:
                continue
            if build is not None and data.get("build") != (build or "working-tree"):
                continue
            if data.get("queue") == "scenario" and not data.get("passed"):
                continue
            for iid, counts in (data.get("items") or {}).items():
                if iid in verified:
                    verified[iid] += int(counts.get("effect_verified", 0))
    selected = [
        item for iid, item in usable.items()
        if (include_all or verified[iid] == 0)
        and (ids is None or item.id in ids)
        and (categories is None or item.category in categories or item.category[5:].lower() in categories)
    ]
    selected.sort(key=lambda it: (it.category, it.id))
    return selected


def resolve_default_build(home: Path) -> str:
    """Return the active bot-qualified build ID in ``home``, or ``''`` for working tree."""
    qual_path = home / "qualification.json"
    if not qual_path.is_file():
        return ""
    try:
        active = str(json.loads(qual_path.read_text()).get("active") or "")
    except (OSError, ValueError):
        return ""
    if not active:
        return ""
    bot_id = ""
    bot_path = home / "bot.json"
    if bot_path.is_file():
        try:
            bot_id = str(json.loads(bot_path.read_text()).get("id") or "")
        except (OSError, ValueError):
            bot_id = ""
    if bot_id:
        combined = f"{active}-bot-{bot_id}"
        if (home / "builds" / combined).is_dir() or (ROOT / "var/moria8/builds" / combined).is_dir():
            return combined
    if (home / "builds" / active).is_dir() or (ROOT / "var/moria8/builds" / active).is_dir():
        return active
    return ""


def resolve_source_dir(home: Path, build_id: str) -> Path:
    """Resolve build artifact root under ``home/builds`` (fallback to project ``var/moria8/builds``)."""
    if not build_id:
        return ROOT
    candidate = home / "builds" / build_id
    return candidate if candidate.is_dir() else ROOT / "var/moria8/builds" / build_id


class ItemGapSession(Tour):
    """Wizard-Mode driver that exercises catalog gap items through real UI prompts."""

    def __init__(self, worker: Worker, obs, log: SessionLog, catalog: dict[int, ItemKind]) -> None:
        super().__init__(worker, obs)
        self.log = log
        self.catalog = catalog
        self.items = ItemCoverage()
        self.wizard_on = False
        self.item_results: list[dict[str, Any]] = []
        self._step_messages: list[str] = []

    def emit_items(self, decision: dict[str, Any] | None = None) -> None:
        for kind, facts in self.items.observe(self.game, self.obs, decision or {}).items():
            self.log.event(kind, step=self.obs.step, **facts)

    def press(self, key: int, decision: dict[str, Any] | None = None) -> None:
        self.emit_items(decision)
        super().press(key)
        self._record_row_messages()
        self.emit_items()

    def _record_row_messages(self) -> None:
        text = " ".join(message_text(self.obs).split()).strip()
        if text and (not self._step_messages or self._step_messages[-1] != text):
            self._step_messages.append(text)

    def reset_messages(self) -> None:
        self._step_messages = []

    def settle(self) -> None:
        for _ in range(40):
            if self.obs.mode != Mode.DISMISS:
                return
            self.press(KEY_SPACE)

    def at_command(self, what: str) -> None:
        self.settle()
        self.expect(what, lambda: self.obs.mode == Mode.COMMAND)

    def messages_text(self) -> str:
        return " ".join(self._step_messages).lower()

    # -- ABI / inventory helpers

    def inv_rows(self) -> list[tuple[int, int, int, int, int]]:
        """Return ``(item_id, ego, qty, p1, slot)`` for every occupied slot ``0..33``."""
        rows = inventory(self.game)
        if rows is None:
            raise GapCheckError("inventory ABI symbols unavailable")
        return rows

    def find_pack_slot(self, item_id: int) -> int | None:
        return next((r[4] for r in self.inv_rows() if r[0] == item_id and r[4] < PACK_SLOTS), None)

    def find_equip_slot(self, item_id: int) -> int | None:
        return next((r[4] for r in self.inv_rows() if r[0] == item_id and r[4] >= PACK_SLOTS), None)

    def slot_p1(self, slot: int) -> int:
        return self.peek(self.sym("inv_p1") + slot, 1)[0]

    def _peek_fields(
        self, addrs: dict[str, int], span_len: int, *, max_gap: int = 4096
    ) -> dict[str, bytes]:
        """Fetch multiple memory slices, coalescing addresses within ``max_gap`` bytes."""
        ordered = sorted(addrs.items(), key=lambda item: item[1])
        groups: list[tuple[int, int, list[tuple[str, int]]]] = []
        for name, addr in ordered:
            end = addr + span_len
            if groups and addr <= groups[-1][1] + max_gap:
                g_start, g_end, items = groups[-1]
                groups[-1] = (g_start, max(g_end, end), [*items, (name, addr)])
            else:
                groups.append((addr, end, [(name, addr)]))
        out: dict[str, bytes] = {}
        for g_start, g_end, items in groups:
            blob = self.peek(g_start, g_end - g_start)
            for name, addr in items:
                off = addr - g_start
                out[name] = blob[off:off + span_len]
        return out

    def gear_signature(self, slot: int) -> bytes:
        fields = ("inv_to_hit", "inv_to_dam", "inv_to_ac", "inv_flags")
        raw = self._peek_fields({name: self.sym(name) + slot for name in fields}, 1)
        return bytes(raw[name][0] for name in fields)

    def pack_item_count(self, item_id: int) -> int:
        return sum(r[2] for r in self.inv_rows() if r[0] == item_id and r[4] < PACK_SLOTS)

    def spells_learnt(self) -> bytes:
        off = self.abi.PL_SPELLS_LEARNT_0
        return self.obs.player[off:off + 4]

    def door_state_count(self) -> int:
        return self.peek(self.sym("door_state_count"), 1)[0]

    def floor_items(self) -> list[tuple[int, int, int, int, int]]:
        """Return ``(slot, item_id, x, y, p1)`` for active floor items with minimal IPC reads."""
        fields = ("fi_item_id", "fi_x", "fi_y", "fi_p1", "fi_meta_hi")
        raw = self._peek_fields({name: self.sym(name) for name in fields}, MAX_FLOOR_ITEMS)
        out: list[tuple[int, int, int, int, int]] = []
        for idx in range(MAX_FLOOR_ITEMS):
            if raw["fi_item_id"][idx] == 255:
                continue
            item_id = raw["fi_item_id"][idx] + (255 if raw["fi_meta_hi"][idx] & 0x40 else 0)
            out.append((idx, item_id, raw["fi_x"][idx], raw["fi_y"][idx], raw["fi_p1"][idx]))
        return out

    # -- Wizard Mode helpers

    def chargen_class(self, klass: str = "C") -> None:
        self.game.seed_title(SEED)
        for _ in range(60):
            if self.obs.mode == Mode.COMMAND:
                break
            key = self.game.chargen_key(self.obs, race="A", klass=klass) if self.obs.mode == Mode.CHARGEN else KEY_SPACE
            self.press(key)
        self.expect("chargen reaches the town", lambda: self.obs.mode == Mode.COMMAND and self.obs.dlvl == 0)

    def enable_wizard(self) -> None:
        if self.wizard_on:
            return
        self.press(KEY_WIZARD)
        self.settle()
        if "wizard" not in self.text().lower():
            raise GapCheckError(f"CTRL+W did not open wizard prompt: {self.obs.rows[0]!r}")
        self.press(ord("Y"))
        self.at_command("wizard mode enabled")
        self.wizard_on = True

    def _wizard_cmd(self, cmd_key: int) -> None:
        self.enable_wizard()
        self.press(KEY_WIZARD)
        self.press(cmd_key)

    def wizard_heal(self) -> None:
        self._wizard_cmd(ord("H"))
        self.at_command("wizard heal returned to command")

    def wizard_level_to(self, target_lvl: int) -> None:
        for _ in range(target_lvl + 5):
            if self.obs.clvl >= target_lvl:
                return
            self._wizard_cmd(ord("X"))
            self.at_command("wizard gain level returned to command")
        if self.obs.clvl < target_lvl:
            raise GapCheckError(f"failed to reach clvl {target_lvl}, at {self.obs.clvl}")

    def wizard_jump(self, dlvl: int) -> None:
        self._wizard_cmd(ord("L"))
        self.keys(f"{dlvl}\r")
        self.at_command(f"wizard jump to DL {dlvl}")

    def wizard_summon(self) -> bool:
        before = self.obs.zp8("zp_mon_count")
        self._wizard_cmd(ord("S"))
        self.at_command("wizard summon returned to command")
        after = self.obs.zp8("zp_mon_count")
        return after > before

    def wizard_generate_item(self, item_id: int) -> None:
        self._wizard_cmd(ord("G"))
        self.keys(f"{item_id}\r")
        self.at_command(f"wizard generated item {item_id}")

    # -- UI item selection & pack management

    def select_item_slot(self, cmd_key: int, slot: int, *, pick_reason: str = "setup") -> None:
        """Select carried/equipped ``slot`` from ``cmd_key`` prompt.

        Use ``pick_reason='pick scripted item'`` only for the item actually under
        test so setup/cleanup actions do not pollute ``item-coverage.json``.
        """
        self.press(cmd_key)
        if self.obs.mode not in (Mode.ITEM, Mode.SPELL):
            raise GapCheckError(f"command 0x{cmd_key:02X} did not enter item selector: {self.obs.rows[0]!r}")
        count = self.peek(self.sym("piw_visible_count"), 1)[0]
        visible = self.peek(self.sym("piw_visible_slots"), count) if count else b""
        if slot not in visible:
            self.press(KEY_CANCEL)
            self.at_command("cancelled missing slot selection")
            raise GapCheckError(f"slot {slot} not in visible slots {list(visible)}")
        pick_key = ord("A") + visible.index(slot)
        self.press(pick_key, decision={"key": pick_key, "reason": pick_reason})

    def step_to_empty_floor(self, occupied: set[tuple[int, int]] | None = None) -> bool:
        px, py = self.obs.pos
        if occupied is None:
            occupied = {(fx, fy) for _, _, fx, fy, _ in self.floor_items()}
        if (px, py) not in occupied:
            return True
        cols = self.abi.hal_layout_map_cols
        rows = self.abi.hal_layout_map_rows
        tiles = read_map(self.game)
        for dx, dy in DIRECTION_KEYS:
            nx, ny = px + dx, py + dy
            if not (1 <= nx < cols - 1 and 1 <= ny < rows - 1):
                continue
            tile = tiles[ny * cols + nx]
            if (tile >> 4) in WALKABLE_TYPES and not (tile & 1) and (nx, ny) not in occupied:
                self.press(DIRECTION_KEYS[(dx, dy)])
                self.at_command("stepped onto empty floor tile")
                return self.obs.pos == (nx, ny)
        return False

    def drop_pack_slot(self, slot: int) -> None:
        floors = self.floor_items()
        occupied = {(fx, fy) for _, _, fx, fy, _ in floors}
        if len(floors) >= MAX_FLOOR_ITEMS - 4 or not self.step_to_empty_floor(occupied=occupied):
            self.wizard_jump(1)
        self.select_item_slot(ord("D"), slot, pick_reason="drop cleanup")
        if self.obs.mode not in (Mode.COMMAND, Mode.DISMISS):
            self.press(KEY_RETURN)
        self.at_command("drop returned to command")

    def takeoff_equip_slot(self, equip_slot: int) -> None:
        self.select_item_slot(ord("T"), equip_slot, pick_reason="takeoff cleanup")
        self.at_command("takeoff returned to command")
        if self.peek(self.sym("inv_item_id") + equip_slot, 1)[0] == 255:
            return
        # Cursed item: remove curse with a real Scroll of Remove Curse and retry.
        self.clear_pack()
        self.wizard_generate_item(SCROLL_REMOVE_CURSE_ID)
        scroll_slot = self.find_pack_slot(SCROLL_REMOVE_CURSE_ID)
        if scroll_slot is None:
            raise GapCheckError("failed to generate Scroll of Remove Curse")
        self.select_item_slot(ord("R"), scroll_slot, pick_reason="setup")
        self.at_command("remove curse scroll finished")
        while (rem := self.find_pack_slot(SCROLL_REMOVE_CURSE_ID)) is not None:
            self.drop_pack_slot(rem)
        self.select_item_slot(ord("T"), equip_slot, pick_reason="takeoff cleanup")
        self.at_command("takeoff after remove curse returned to command")
        if self.peek(self.sym("inv_item_id") + equip_slot, 1)[0] != 255:
            raise GapCheckError(f"equipment slot {equip_slot} remained occupied after Remove Curse")

    def clear_pack(self) -> None:
        while True:
            pack = [r[4] for r in self.inv_rows() if r[4] < PACK_SLOTS]
            if not pack:
                return
            self.drop_pack_slot(pack[0])

    def clear_equipment(self) -> None:
        for r in list(self.inv_rows()):
            if r[4] >= PACK_SLOTS:
                self.takeoff_equip_slot(r[4])
        self.clear_pack()

    # -- Dungeon navigation helpers

    def _walk_to_adjacent(self, target_predicate, *, max_jumps: int = 4) -> tuple[int, int] | None:
        cols = self.abi.hal_layout_map_cols
        rows = self.abi.hal_layout_map_rows
        need_jump = False
        for _ in range(max_jumps):
            if need_jump:
                self.wizard_jump(1)
                need_jump = False
            tiles = read_map(self.game)
            px, py = self.obs.pos
            goals: dict[tuple[int, int], tuple[int, int]] = {}
            for idx, tile in enumerate(tiles):
                x, y = idx % cols, idx // cols
                if not (1 <= x < cols - 1 and 1 <= y < rows - 1):
                    continue
                if target_predicate(x, y, tile):
                    for dx, dy in DIRECTION_KEYS:
                        nx, ny = x + dx, y + dy
                        if (1 <= nx < cols - 1 and 1 <= ny < rows - 1
                                and (tiles[ny * cols + nx] >> 4) in WALKABLE_TYPES):
                            goals.setdefault((nx, ny), (x, y))
            if not goals:
                need_jump = True
                continue
            goal_set = set(goals)
            for _ in range(80):
                if self.obs.dlvl != 1:
                    break
                px, py = self.obs.pos
                if (px, py) in goal_set:
                    tx, ty = goals[(px, py)]
                    if target_predicate(tx, ty, tiles[ty * cols + tx]):
                        return tx, ty
                    break
                step = first_step(tiles, cols, rows, (px, py), goal_set, in_town=False, through_closed_doors=False)
                if step is None or step == (0, 0):
                    break
                nx, ny = px + step[0], py + step[1]
                if tiles[ny * cols + nx] & 1:
                    break
                self.press(DIRECTION_KEYS[step])
                self.at_command("walk step")
                tiles = read_map(self.game)
            need_jump = True
        return None

    def _adjacent_open_direction(self) -> tuple[int, int] | None:
        cols = self.abi.hal_layout_map_cols
        rows = self.abi.hal_layout_map_rows
        tiles = read_map(self.game)
        px, py = self.obs.pos
        for dx, dy in DIRECTION_KEYS:
            nx, ny = px + dx, py + dy
            if 1 <= nx < cols - 1 and 1 <= ny < rows - 1:
                tile = tiles[ny * cols + nx]
                if (tile >> 4) in WALKABLE_TYPES and not (tile & 1):
                    return dx, dy
        return None

    def _adjacent_monster_direction(self) -> tuple[int, int] | None:
        cols = self.abi.hal_layout_map_cols
        rows = self.abi.hal_layout_map_rows
        tiles = read_map(self.game)
        px, py = self.obs.pos
        for dx, dy in DIRECTION_KEYS:
            nx, ny = px + dx, py + dy
            if 1 <= nx < cols - 1 and 1 <= ny < rows - 1 and (tiles[ny * cols + nx] & 1):
                return dx, dy
        return None

    def _record_manual_item(
        self,
        item_id: int,
        verb: str,
        step: int,
        outcome: str,
        qty_delta: int,
        oracle: str,
    ) -> None:
        base = {"id": item_id, "ego": 0, "verb": verb, "attempt_step": step}
        self.log.event("item_attempt", step=step, **base)
        self.log.event("item_result", step=self.obs.step, **base, outcome=outcome,
                       quantity_delta=qty_delta, charge_delta=0, effect_verified=False)
        self.log.event("item_effect", step=self.obs.step, id=item_id, effect_verified=True, oracle=oracle)

    def _verify_book(self, kind: ItemKind) -> str:
        self.clear_pack()
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("book missing from pack")
        before = self.spells_learnt()
        step0 = self.obs.step
        self.reset_messages()
        self.select_item_slot(ord("F"), slot, pick_reason="pick scripted item")
        if self.obs.mode == Mode.SPELL:
            self.press(ord("A"))
        self.at_command("study book finished")
        after = self.spells_learnt()
        msgs = self.messages_text()
        self.drop_pack_slot(slot)
        if after == before:
            raise GapCheckError(f"study did not learn a spell/prayer (msgs={msgs!r})")
        self._record_manual_item(kind.id, "Study", step0, "unverified", 0,
                                 f"learnt bitmask changed ({before.hex()} -> {after.hex()})")
        return f"learnt ({before.hex()} -> {after.hex()})"

    def _verify_potion(self, kind: ItemKind) -> str:
        self.clear_pack()
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("potion missing from pack")
        before_qty = self.pack_item_count(kind.id)
        self.select_item_slot(ord("Q"), slot, pick_reason="pick scripted item")
        self.at_command("quaff returned to command")
        after_qty = self.pack_item_count(kind.id)
        if after_qty != before_qty - 1:
            raise GapCheckError(f"quaff did not consume potion ({before_qty} -> {after_qty}, msgs={self.messages_text()!r})")
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"consumed via Quaff ({before_qty} -> {after_qty})")
        if kind.id == POTION_LOSE_MEMORIES_ID and self.obs.clvl < WIZARD_TARGET_LEVEL:
            self.wizard_level_to(WIZARD_TARGET_LEVEL)
        elif kind.id == POTION_SALT_WATER_ID:
            self.wizard_heal()
            self.clear_pack()
            self.wizard_generate_item(RATION_FOOD_ID)
            if self.find_pack_slot(RATION_FOOD_ID) is None:
                raise GapCheckError("Ration of Food missing after Salt Water recovery")
            self.press(KEY_EAT, decision={"key": KEY_EAT, "reason": "setup"})
            self.at_command("post-saltwater ration returned to command")
            self.clear_pack()
        return f"consumed via Quaff ({before_qty} -> {after_qty})"

    def _verify_scroll(self, kind: ItemKind) -> str:
        self.clear_equipment()
        weapon_before = armor_before = b""
        wand_slot: int | None = None
        id_target_slot: int | None = None
        wand_p1_before = 0
        if kind.id in ENCHANT_CURSE_SCROLL_IDS:
            for gear_id, expected_slot in ((DAGGER_ID, EQUIP_WEAPON_SLOT), (LEATHER_ARMOR_ID, EQUIP_ARMOR_SLOT)):
                self.wizard_generate_item(gear_id)
                gslot = self.find_pack_slot(gear_id)
                if gslot is None:
                    raise GapCheckError(f"scroll target gear {gear_id} missing from pack")
                self.select_item_slot(ord("W"), gslot, pick_reason="setup")
                self.at_command("equipped scroll target gear")
                if self.find_equip_slot(gear_id) != expected_slot:
                    raise GapCheckError(f"scroll target gear {gear_id} did not equip in slot {expected_slot}")
            weapon_before = self.gear_signature(EQUIP_WEAPON_SLOT)
            armor_before = self.gear_signature(EQUIP_ARMOR_SLOT)
        elif kind.id == SCROLL_RECHARGING_ID:
            self.wizard_generate_item(WAND_LIGHT_ID)
        elif kind.id == SCROLL_IDENTIFY_ID:
            self.wizard_generate_item(DAGGER_ID)
        self.wizard_generate_item(kind.id)
        if kind.id == SCROLL_RECHARGING_ID:
            wand_slot = self.find_pack_slot(WAND_LIGHT_ID)
            if wand_slot is None:
                raise GapCheckError("Wand of Light missing for Recharging scroll")
            wand_p1_before = self.slot_p1(wand_slot)
        elif kind.id == SCROLL_IDENTIFY_ID:
            id_target_slot = self.find_pack_slot(DAGGER_ID)
            if id_target_slot is None:
                raise GapCheckError("Dagger missing for Identify scroll")
            self.poke(self.sym("inv_flags") + id_target_slot, b"\0")
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("scroll missing from pack")
        before_qty = self.pack_item_count(kind.id)
        self.reset_messages()
        self.select_item_slot(ord("R"), slot, pick_reason="pick scripted item")
        if self.obs.mode == Mode.GENOCIDE:
            self.press(ord("A"))
        elif self.obs.mode == Mode.ITEM:
            pick = wand_slot if wand_slot is not None else (id_target_slot if id_target_slot is not None else 0)
            count = self.peek(self.sym("piw_visible_count"), 1)[0]
            visible = self.peek(self.sym("piw_visible_slots"), count) if count else b""
            if pick in visible:
                self.press(ord("A") + visible.index(pick))
            elif count > 0:
                self.press(ord("A"))
            else:
                self.press(KEY_CANCEL)
        self.at_command("read scroll returned to command")
        after_qty = self.pack_item_count(kind.id)
        msgs = self.messages_text()
        if after_qty != before_qty - 1:
            raise GapCheckError(f"read did not consume {kind.name} ({before_qty} -> {after_qty}, msgs={msgs!r})")
        if kind.id in ENCHANT_CURSE_SCROLL_IDS:
            w_after = self.gear_signature(EQUIP_WEAPON_SLOT)
            a_after = self.gear_signature(EQUIP_ARMOR_SLOT)
            if w_after == weapon_before and a_after == armor_before and "glow" not in msgs and "enchantment fails" not in msgs:
                raise GapCheckError(f"enchant/curse scroll had no weapon/armor effect (msgs={msgs!r})")
        elif kind.id == SCROLL_RECHARGING_ID:
            wand_slot_after = self.find_pack_slot(WAND_LIGHT_ID)
            if wand_slot_after is not None:
                wand_p1_after = self.slot_p1(wand_slot_after)
                if wand_p1_after <= wand_p1_before:
                    raise GapCheckError(f"Recharging scroll did not increase charges ({wand_p1_before} -> {wand_p1_after})")
            elif "bright flash" not in msgs:
                raise GapCheckError(f"Recharging scroll vanished wand without bright flash (msgs={msgs!r})")
        elif kind.id == SCROLL_IDENTIFY_ID:
            id_after = self.find_pack_slot(DAGGER_ID)
            if id_after is None or not (self.peek(self.sym("inv_flags") + id_after, 1)[0] & 0x02):
                raise GapCheckError(f"Identify scroll did not identify Dagger (slot={id_after}, msgs={msgs!r})")
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"consumed via Read ({before_qty} -> {after_qty})")
        self.wizard_heal()
        self.clear_equipment()
        if kind.id in RESET_LEVEL_SCROLL_IDS:
            self.wizard_jump(1)
        return f"consumed via Read ({before_qty} -> {after_qty})"

    def _verify_food(self, kind: ItemKind) -> str:
        self.clear_pack()
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("food item missing from pack")
        before_qty = self.pack_item_count(kind.id)
        self.press(KEY_EAT, decision={"key": KEY_EAT, "layer": "eat"})
        self.at_command("eat returned to command")
        after_qty = self.pack_item_count(kind.id)
        if after_qty != before_qty - 1:
            raise GapCheckError(f"eat did not consume {kind.name} ({before_qty} -> {after_qty}, msgs={self.messages_text()!r})")
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"consumed via Eat ({before_qty} -> {after_qty})")
        return f"consumed via Eat ({before_qty} -> {after_qty})"

    def _equip_light_source(self) -> None:
        self.clear_equipment()
        self.wizard_generate_item(BRASS_LANTERN_ID)
        lslot = self.find_pack_slot(BRASS_LANTERN_ID)
        if lslot is None:
            raise GapCheckError("Brass Lantern missing from pack")
        self.select_item_slot(ord("W"), lslot, pick_reason="setup")
        self.at_command("wore Brass Lantern")

    def _verify_oil(self, kind: ItemKind) -> str:
        self._equip_light_source()
        self.wizard_generate_item(kind.id)
        oslot = self.find_pack_slot(kind.id)
        if oslot is None:
            raise GapCheckError("Flask of Oil missing from pack")
        before_qty = self.pack_item_count(kind.id)
        step0 = self.obs.step
        self.press(KEY_REFUEL)
        self.at_command("refuel returned to command")
        after_qty = self.pack_item_count(kind.id)
        self.clear_equipment()
        if after_qty != before_qty - 1:
            raise GapCheckError(f"refuel did not consume Flask of Oil ({before_qty} -> {after_qty})")
        self._record_manual_item(kind.id, "Recharge", step0, "consumed", 1, "Brass Lantern refueled via SHIFT+R")
        return f"refueled Brass Lantern ({before_qty} -> {after_qty})"

    def _verify_wearable(self, kind: ItemKind) -> str:
        self.clear_equipment()
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("wearable missing from pack")
        self.select_item_slot(ord("W"), slot, pick_reason="pick scripted item")
        self.at_command("wear returned to command")
        eq_slot = self.find_equip_slot(kind.id)
        if eq_slot is None:
            raise GapCheckError(f"{kind.name} not equipped after Wear (msgs={self.messages_text()!r})")
        self.takeoff_equip_slot(eq_slot)
        while (left_slot := self.find_pack_slot(kind.id)) is not None:
            self.drop_pack_slot(left_slot)
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"equipped in slot {eq_slot} and cleanly unequipped")
        return f"equipped in slot {eq_slot} and cleanly unequipped"

    def _verify_digging(self, kind: ItemKind) -> str:
        self.clear_equipment()
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("digging tool missing from pack")
        self.select_item_slot(ord("W"), slot, pick_reason="pick scripted item")
        self.at_command("wear digging tool returned to command")
        eq_slot = self.find_equip_slot(kind.id)
        if eq_slot is None:
            raise GapCheckError("digging tool did not equip")
        target = self._walk_to_adjacent(lambda _x, _y, t: (t >> 4) in WALL_TYPES)
        if target is None:
            raise GapCheckError("could not reach an adjacent dungeon wall to tunnel")
        px, py = self.obs.pos
        dx, dy = target[0] - px, target[1] - py
        self.reset_messages()
        self.press(KEY_TUNNEL)
        self.expect("tunnel asks direction", lambda: self.obs.mode == Mode.DIRECTION)
        self.press(DIRECTION_KEYS[(dx, dy)])
        self.at_command("tunnel returned to command")
        msgs = self.messages_text()
        self.takeoff_equip_slot(eq_slot)
        while (left_slot := self.find_pack_slot(kind.id)) is not None:
            self.drop_pack_slot(left_slot)
        if not any(w in msgs for w in TUNNEL_OK_WORDS):
            raise GapCheckError(f"tunnel produced unexpected message: {msgs!r}")
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"equipped slot {eq_slot} and tunnelled wall")
        return f"equipped slot {eq_slot} and tunnelled wall ({msgs[:60]})"

    def _verify_spike(self, kind: ItemKind) -> str:
        self.clear_pack()
        if self.door_state_count() >= MAX_DOOR_STATES:
            self.wizard_jump(1)
        door = self._walk_to_adjacent(lambda _x, _y, t: (t >> 4) in (0x7, 0x8) and not (t & 1))
        if door is None:
            raise GapCheckError("could not reach an unoccupied door to jam")
        px, py = self.obs.pos
        dx, dy = door[0] - px, door[1] - py
        cols = self.abi.hal_layout_map_cols
        tile_before = read_map(self.game)[door[1] * cols + door[0]] >> 4
        if tile_before == 0x7:
            self.press(ord("C"))
            self.expect("close asks direction", lambda: self.obs.mode == Mode.DIRECTION)
            self.press(DIRECTION_KEYS[(dx, dy)])
            self.at_command("close door returned to command")
        self.wizard_generate_item(kind.id)
        slot = self.find_pack_slot(kind.id)
        if slot is None:
            raise GapCheckError("iron spike missing from pack")
        before_qty = self.pack_item_count(kind.id)
        before_doors = self.door_state_count()
        step0 = self.obs.step
        self.reset_messages()
        self.press(KEY_JAM)
        self.expect("jam asks direction", lambda: self.obs.mode == Mode.DIRECTION)
        self.press(DIRECTION_KEYS[(dx, dy)])
        self.at_command("jam returned to command")
        after_qty = self.pack_item_count(kind.id)
        after_doors = self.door_state_count()
        msgs = self.messages_text()
        if after_qty != before_qty - 1 or (after_doors <= before_doors and "jam" not in msgs and "spike" not in msgs):
            raise GapCheckError(
                f"jam did not consume spike/record door ({before_qty}->{after_qty}, doors {before_doors}->{after_doors}, msgs={msgs!r})"
            )
        self._record_manual_item(kind.id, "Jam", step0, "consumed", 1, "door_state recorded and spike consumed")
        return f"jammed closed door (doors {before_doors} -> {after_doors})"

    def _ensure_chest_dex(self) -> None:
        dex_idx = self.abi.PL_DEX_CUR
        for _ in range(16):
            if self.obs.player[dex_idx] >= 18:
                return
            self.clear_pack()
            self.wizard_generate_item(POTION_GAIN_DEX_ID)
            pslot = self.find_pack_slot(POTION_GAIN_DEX_ID)
            if pslot is None:
                raise GapCheckError("Potion of Gain Dexterity missing from pack")
            self.select_item_slot(ord("Q"), pslot, pick_reason="setup")
            self.at_command("gain dex potion finished")
        if self.obs.player[dex_idx] < 18:
            raise GapCheckError(f"failed to boost DEX to >= 18 (at {self.obs.player[dex_idx]})")

    def _verify_chest(self, kind: ItemKind) -> str:
        self._ensure_chest_dex()
        self._equip_light_source()
        cx = cy = chest_slot = step_dir = None
        for _ in range(3):
            self.clear_pack()
            if not self.step_to_empty_floor():
                self.wizard_jump(1)
            px, py = self.obs.pos
            self.wizard_generate_item(kind.id)
            pack_slot = self.find_pack_slot(kind.id)
            if pack_slot is not None:
                self.drop_pack_slot(pack_slot)
                px, py = self.obs.pos
            matches = [f for f in self.floor_items() if f[1] == kind.id and f[2] == px and f[3] == py]
            if not matches:
                raise GapCheckError("chest neither in pack nor on floor after Wizard G")
            cand_dir = self._adjacent_open_direction()
            if cand_dir is None:
                self.wizard_jump(1)
                continue
            self.press(DIRECTION_KEYS[cand_dir])
            self.at_command("stepped off chest tile")
            if self.obs.pos != (px + cand_dir[0], py + cand_dir[1]):
                self.wizard_heal()
                self.wizard_jump(1)
                continue
            cx, cy, chest_slot, step_dir = px, py, matches[0][0], cand_dir
            break
        if step_dir is None or cx is None or cy is None or chest_slot is None:
            raise GapCheckError("could not stage chest on an open floor tile")
        dx, dy = -step_dir[0], -step_dir[1]
        step0 = self.obs.step
        opened = False
        for _ in range(24):
            self.reset_messages()
            self.press(ord("O"))
            if self.obs.mode == Mode.DIRECTION:
                self.press(DIRECTION_KEYS[(dx, dy)])
            self.at_command("open chest attempt returned to command")
            self.wizard_heal()
            msgs = self.messages_text()
            cur = [f for f in self.floor_items() if f[0] == chest_slot and f[2] == cx and f[3] == cy]
            if not cur or cur[0][1] != kind.id or (cur[0][4] & CHEST_P1_OPENED) or any(w in msgs for w in CHEST_OPEN_WORDS):
                opened = True
                break
        if not opened:
            raise GapCheckError(f"failed to open {kind.name} in 24 tries (msgs={self.messages_text()!r})")
        self._record_manual_item(kind.id, "Open", step0, "unverified", 0, f"opened floor chest {kind.name}")
        self.clear_equipment()
        self.wizard_jump(1)
        return f"opened chest on floor ({kind.name})"

    def _ensure_charged(self, kind: ItemKind) -> int:
        for _ in range(5):
            self.clear_pack()
            self.wizard_generate_item(kind.id)
            slot = self.find_pack_slot(kind.id)
            if slot is None:
                raise GapCheckError(f"{kind.name} missing from pack")
            if self.slot_p1(slot) > 0:
                return slot
            self.drop_pack_slot(slot)
        raise GapCheckError(f"{kind.name} rolled 0 charges 5 times in a row")

    def _spend_charged_device(
        self, kind: ItemKind, cmd_key: int, verb: str, mdir: tuple[int, int] | None = None
    ) -> None:
        self._ensure_charged(kind)
        for _ in range(12):
            slot = self.find_pack_slot(kind.id)
            p1_before = self.slot_p1(slot) if slot is not None else 0
            if slot is None or p1_before == 0:
                slot = self._ensure_charged(kind)
                p1_before = self.slot_p1(slot)
            self.reset_messages()
            self.select_item_slot(cmd_key, slot, pick_reason="pick scripted item")
            if mdir is not None and (
                self.obs.mode == Mode.DIRECTION
                or any(r.strip().startswith(("Direction?", "Which direction?")) for r in self.obs.rows[:2])
            ):
                self.press(DIRECTION_KEYS[mdir])
            self.at_command(f"{verb.lower()} returned to command")
            cur_slot = self.find_pack_slot(kind.id)
            p1_after = self.slot_p1(cur_slot) if cur_slot is not None else 0
            msgs = self.messages_text()
            if cur_slot is not None and p1_after < p1_before and "failed" not in msgs and "no charges" not in msgs:
                return
        raise GapCheckError(f"{kind.name} did not succeed in 12 {verb} attempts (msgs={self.messages_text()!r})")

    def _verify_staff(self, kind: ItemKind) -> str:
        if kind.id == STAFF_REMOVE_CURSE_ID:
            self.clear_equipment()
            self.wizard_generate_item(RING_WOE_ID)
            rslot = self.find_pack_slot(RING_WOE_ID)
            if rslot is None:
                raise GapCheckError("Ring of WOE missing from pack")
            self.select_item_slot(ord("W"), rslot, pick_reason="setup")
            self.at_command("wore Ring of WOE")
            if self.find_equip_slot(RING_WOE_ID) is None:
                raise GapCheckError("Ring of WOE did not equip")
        self.wizard_summon()
        self._spend_charged_device(kind, ord("Z"), "Use")
        if kind.id == STAFF_REMOVE_CURSE_ID:
            eq_slot = self.find_equip_slot(RING_WOE_ID)
            if eq_slot is None:
                raise GapCheckError("Ring of WOE disappeared before uncurse verification")
            self.select_item_slot(ord("T"), eq_slot, pick_reason="takeoff uncursed check")
            self.at_command("takeoff after Staff of Remove Curse returned to command")
            if self.find_equip_slot(RING_WOE_ID) is not None:
                raise GapCheckError("Staff of Remove Curse did not uncurse Ring of WOE")
            while (rleft := self.find_pack_slot(RING_WOE_ID)) is not None:
                self.drop_pack_slot(rleft)
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"staff charge spent ({kind.name})")
        self.wizard_heal()
        if kind.id in RESET_LEVEL_STAFF_IDS or len(self.floor_items()) >= MAX_FLOOR_ITEMS - 6:
            self.wizard_jump(1)
        self.clear_pack()
        return f"staff used cleanly ({kind.name})"

    def _verify_wand(self, kind: ItemKind) -> str:
        if self._adjacent_monster_direction() is None:
            self.wizard_summon()
        mdir = self._adjacent_monster_direction() or self._adjacent_open_direction()
        if mdir is None:
            self.wizard_jump(1)
            self.wizard_summon()
            mdir = self._adjacent_monster_direction() or self._adjacent_open_direction()
        if mdir is None:
            raise GapCheckError("no valid aim direction around player")
        self._spend_charged_device(kind, ord("A"), "Aim", mdir=mdir)
        self.log.event("item_effect", step=self.obs.step, id=kind.id, effect_verified=True,
                       oracle=f"wand charge spent ({kind.name})")
        self.wizard_heal()
        if kind.id in RESET_LEVEL_WAND_IDS or len(self.floor_items()) >= MAX_FLOOR_ITEMS - 6:
            self.wizard_jump(1)
        self.clear_pack()
        return f"wand aimed cleanly ({kind.name})"

    def run_item(self, kind: ItemKind) -> dict[str, Any]:
        cat = kind.category
        handlers = {
            "ICAT_BOOK": self._verify_book,
            "ICAT_POTION": self._verify_potion,
            "ICAT_SCROLL": self._verify_scroll,
            "ICAT_FOOD": self._verify_food,
            "ICAT_RING": self._verify_wearable,
            "ICAT_AMULET": self._verify_wearable,
            "ICAT_DIGGING": self._verify_digging,
            "ICAT_SPIKE": self._verify_spike,
            "ICAT_CHEST": self._verify_chest,
            "ICAT_STAFF": self._verify_staff,
            "ICAT_WAND": self._verify_wand,
        }
        try:
            handler = handlers.get(cat)
            if cat == "ICAT_LIGHT":
                handler = self._verify_oil if kind.id == FLASK_OIL_ID else self._verify_wearable
            elif handler is None:
                if cat in ("ICAT_WEAPON", "ICAT_ARMOR", "ICAT_SHIELD", "ICAT_HELM",
                           "ICAT_GLOVES", "ICAT_BOOTS", "ICAT_CLOAK"):
                    handler = self._verify_wearable
                else:
                    raise GapCheckError(f"unsupported item category {cat} for {kind.name}")
            detail = handler(kind)
            self.wizard_heal()
            entry = {"id": kind.id, "name": kind.name, "category": cat, "passed": True, "detail": detail}
        except Exception as exc:
            entry = {"id": kind.id, "name": kind.name, "category": cat, "passed": False, "error": repr(exc)}
            self.item_results.append(entry)
            if self.obs.mode == Mode.DEATH:
                return entry
            try:
                self.settle()
                if self.obs.mode != Mode.COMMAND:
                    self.press(KEY_CANCEL)
                    self.at_command("recover to command")
                self.wizard_heal()
                self.wizard_jump(1)
                self.clear_equipment()
            except Exception as rec_exc:
                entry["recovery_error"] = repr(rec_exc)
                raise
            return entry
        self.item_results.append(entry)
        return entry


def _run_batch(
    target: str,
    klass: str,
    batch_items: list[ItemKind],
    out_dir: Path,
    source: Path,
    catalog: dict[int, ItemKind],
    log: SessionLog,
) -> tuple[list[dict[str, Any]], list[str], str | None, list[str] | None]:
    worker = Worker(out_dir, build=Build.from_out(source / "build", PORTS[target]), hang_emulated_seconds=60.0)
    session: ItemGapSession | None = None
    try:
        session = ItemGapSession(worker, worker.start_at_title(), log, catalog)
        session.chargen_class(klass=klass)
        session.enable_wizard()
        session.wizard_level_to(WIZARD_TARGET_LEVEL)
        session.wizard_jump(1)
        session.clear_equipment()
        for kind in batch_items:
            session.run_item(kind)
            if session.obs.mode == Mode.DEATH:
                raise TourFailed(f"player died while testing {kind.id}:{kind.name}")
        return session.item_results, session.steps, None, None
    except Exception as exc:
        rows = session.obs.rows if session is not None else None
        return (session.item_results if session is not None else [],
                session.steps if session is not None else [], repr(exc), rows)
    finally:
        worker.stop()


def _run_single_scenario(
    target: str,
    klass: str,
    batch_items: list[ItemKind],
    out_dir: Path,
    build_id: str,
    source: Path,
    catalog_path: Path,
    catalog: dict[int, ItemKind],
) -> dict[str, Any]:
    out_dir = out_dir.resolve()
    out_dir.mkdir(parents=True, exist_ok=False)
    character = "human-mage" if klass == "B" else "human-priest"
    log = SessionLog(out_dir, {"mode": "controlled item-gap coverage"})
    results, checks, error, last_rows = _run_batch(target, klass, batch_items, out_dir, source, catalog, log)
    passed = sum(1 for r in results if r["passed"])
    record: dict[str, Any] = {
        "id": out_dir.name,
        "platform": target,
        "build": build_id or "working-tree",
        "character": character,
        "case": "item-gaps",
        "catalog": knowledge.item_catalog_signature(catalog_path),
        "passed": error is None and passed == len(batch_items) and len(results) == len(batch_items),
        "items_total": len(batch_items),
        "items_passed": passed,
        "items_failed": len(results) - passed,
        "item_results": results,
        "checks": checks,
    }
    if error:
        record["error"] = error
        if last_rows is not None:
            record["rows"] = last_rows
    record_evidence(out_dir, record, summarize(out_dir / "events.jsonl"), {})
    return record


def run_port_gaps(
    target: str,
    items: list[ItemKind],
    out_dir: Path,
    *,
    build_id: str = "",
    home: Path = DEFAULT_HOME,
) -> dict[str, Any]:
    """Boot ``target``, run Wizard-Mode gap checks for ``items``, and write scenario files."""
    out_dir = out_dir.resolve()
    source = resolve_source_dir(home, build_id)
    catalog_path = source / "platforms/shared/item_catalog/item_catalog_spec.json"
    catalog = knowledge.item_catalog(catalog_path)
    priest_items = [it for it in items if it.id not in MAGE_BOOK_IDS]
    mage_books = [it for it in items if it.id in MAGE_BOOK_IDS]

    def _sigterm_raise(signum: int, _frame: Any) -> None:
        raise SystemExit(128 + signum)

    prev_sigterm = signal.getsignal(signal.SIGTERM)
    signal.signal(signal.SIGTERM, _sigterm_raise)
    try:
        batches: list[tuple[str, list[ItemKind], Path]] = []
        if priest_items and mage_books:
            batches = [
                ("C", priest_items, out_dir),
                ("B", mage_books, out_dir.with_name(f"{out_dir.name}-mage")),
            ]
        elif mage_books:
            batches = [("B", mage_books, out_dir)]
        else:
            batches = [("C", priest_items, out_dir)]

        for _, _, bdir in batches:
            if bdir.exists():
                raise FileExistsError(f"scenario output directory already exists: {bdir}")

        records = [
            _run_single_scenario(target, klass, batch_items, bdir, build_id, source, catalog_path, catalog)
            for klass, batch_items, bdir in batches
        ]
    finally:
        signal.signal(signal.SIGTERM, prev_sigterm)

    if len(records) == 1:
        return records[0]
    all_results = [r for rec in records for r in rec["item_results"]]
    passed = sum(1 for r in all_results if r["passed"])
    errors = [rec["error"] for rec in records if rec.get("error")]
    return {
        "id": out_dir.name,
        "platform": target,
        "build": build_id or "working-tree",
        "case": "item-gaps",
        "passed": all(rec["passed"] for rec in records),
        "items_total": len(items),
        "items_passed": passed,
        "items_failed": len(all_results) - passed,
        "item_results": all_results,
        "scenarios": [rec["id"] for rec in records],
        **({"error": "; ".join(errors)} if errors else {}),
    }


def _unique_scenario_dir(base_out: Path, prefix: str, *, require_mage_sibling: bool = False) -> Path:
    cand = base_out / prefix
    suffix = 1
    while cand.exists() or (require_mage_sibling and cand.with_name(f"{cand.name}-mage").exists()):
        suffix += 1
        cand = base_out / f"{prefix}-{suffix}"
    return cand


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ports", default=",".join(DEFAULT_PORTS),
                        help="Comma-separated platforms to test (default: c64,cpm,cpm8080)")
    parser.add_argument("--home", type=Path, default=DEFAULT_HOME, help="Playtest state directory (default: var/moria8)")
    parser.add_argument("--build", default=None, help="Build snapshot ID (default: active campaign+bot build)")
    parser.add_argument("--out", type=Path, default=None, help="Base scenarios directory (default: <home>/scenarios)")
    parser.add_argument("--platform", default="", help="Optional platform scope when scanning existing gaps")
    parser.add_argument("--ids", default="", help="Optional comma-separated catalog item IDs to filter")
    parser.add_argument("--categories", default="", help="Optional comma-separated categories (e.g. food,wand)")
    parser.add_argument("--all", action="store_true", help="Include items with already-verified effects")
    parser.add_argument("--natural-only", action="store_true", help="Ignore prior controlled scenarios when finding gaps")
    parser.add_argument("--dry-run", action="store_true", help="List matched gap items and exit")
    args = parser.parse_args(argv)

    home = args.home.resolve()
    build_id = resolve_default_build(home) if args.build is None else args.build
    source = resolve_source_dir(home, build_id)
    catalog_path = source / "platforms/shared/item_catalog/item_catalog_spec.json"
    ids = {int(tok) for tok in args.ids.split(",") if tok.strip()} if args.ids else None
    cats = {tok.strip() for tok in args.categories.split(",") if tok.strip()} if args.categories else None
    build_filter = (build_id or "working-tree") if (build_id or args.build is not None) else None
    items = find_untested_items(
        home,
        catalog_path,
        include_all=args.all,
        natural_only=args.natural_only,
        platform=args.platform or None,
        build=build_filter,
        ids=ids,
        categories=cats,
    )

    if args.dry_run:
        by_cat: dict[str, list[str]] = defaultdict(list)
        for it in items:
            by_cat[it.category].append(f"{it.id}:{it.name}")
        print(f"build={build_id or 'working-tree'} items={len(items)}")
        for cat, vals in sorted(by_cat.items()):
            print(f"  {cat} ({len(vals)}): {vals}")
        return 0

    if not items:
        print("No untested catalog items remain.")
        return 0

    ports = [p.strip() for p in args.ports.split(",") if p.strip()]
    for port in ports:
        if port not in PORTS:
            parser.error(f"unknown platform {port!r}")

    stamp = time.strftime("%Y%m%d-%H%M%S")
    base_out = (args.out or (home / "scenarios")).resolve()
    has_split = any(it.id not in MAGE_BOOK_IDS for it in items) and any(it.id in MAGE_BOOK_IDS for it in items)
    all_passed = True
    for port in ports:
        out_dir = _unique_scenario_dir(base_out, f"{stamp}-item-gaps-{port}", require_mage_sibling=has_split)
        res = run_port_gaps(port, items, out_dir, build_id=build_id, home=home)
        all_passed = all_passed and bool(res.get("passed"))
        failed = [r for r in res.get("item_results", []) if not r.get("passed")]
        print(
            f"[{port}] passed={res.get('items_passed', 0)}/{res.get('items_total', 0)} "
            f"failed={res.get('items_failed', 0)} out={out_dir}"
        )
        if res.get("error"):
            print(f"  fatal error: {res['error']}")
        for item in failed:
            print(f"  FAIL {item['id']}:{item['name']} ({item['category']}): {item.get('error')}")
    return 0 if all_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
