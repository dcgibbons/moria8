"""Observe item identities and resource changes without claiming an unverified effect.

Inventory symbols resolve from the running build. Save V2 uses Base-255 IDs:
inv_ego bit6 selects the second page and its low six bits hold the ego ID.
"""

from __future__ import annotations

import json
import re
from collections import Counter
from pathlib import Path
from typing import Any

from .game import Mode

SLOTS = 34
PACK_SLOTS = 22
PROMPT = re.compile(r"^(\w+) which ")
VERBS = frozenset({"Wear", "Read", "Aim", "Quaff", "Throw", "Use", "Study", "Recharge", "Eat"})
FIELDS = ("inv_item_id", "inv_qty", "inv_p1", "inv_ego")
COUNTERS = ("attempted", "consumed", "charge_spent", "equipped", "recharged", "failed", "cancelled",
            "unverified", "effect_verified")
FAILED = ("no charges", "has no effect", "nothing happens", "you failed to", "it appears to be cursed")


def inventory(game) -> list[tuple[int, int, int, int, int]] | None:
    symbols = getattr(getattr(game, "abi", None), "all_symbols", {})
    if any(len(set(symbols.get(name, []))) != 1 for name in FIELDS):
        return None
    addresses = {name: symbols[name][0] for name in FIELDS}
    first, end = min(addresses.values()), max(addresses.values()) + SLOTS
    if end - first > 4096:
        return None   # an incompatible layout, not a contiguous inventory block
    data = game.mon.mem_get(first, end - first, game.ram)
    rows = []
    for slot in range(SLOTS):
        low, qty, charges, ego = (data[addresses[name] - first + slot] for name in FIELDS)
        if low != 255 and qty:
            rows.append((low + (255 if ego & 0x40 else 0), ego & 0x3F, qty, charges, slot))
    return rows


def quantities(rows) -> Counter[tuple[int, int]]:
    result: Counter[tuple[int, int]] = Counter()
    for item_id, ego, qty, _, _ in rows:
        result[item_id, ego] += qty
    return result


def selected_slot(game, key: int) -> int | None:
    symbols = getattr(getattr(game, "abi", None), "all_symbols", {})
    if any(len(set(symbols.get(name, []))) != 1 for name in ("piw_visible_count", "piw_visible_slots")):
        return None
    count = game.mon.mem_get(symbols["piw_visible_count"][0], 1, game.ram)[0]
    ordinal = key - ord("A")
    if not 0 <= ordinal < min(count, SLOTS):
        return None
    slot = game.mon.mem_get(symbols["piw_visible_slots"][0] + ordinal, 1, game.ram)[0]
    return slot if slot < SLOTS else None


class ItemCoverage:
    def __init__(self) -> None:
        self.verb: str | None = None
        self.pending: dict[str, Any] | None = None

    def observe(self, game, obs, decision: dict[str, Any]) -> dict[str, Any]:
        key = decision.get("key")
        if isinstance(key, str):
            key = int(key.removeprefix("$"), 16)
        events: dict[str, Any] = {}
        if self.pending is not None:
            self.pending["messages"].extend(row.strip().lower() for row in obs.rows[:2])
            if obs.mode in (Mode.COMMAND, Mode.DEATH):
                events = self.finish(game)
            elif key == 27:
                self.pending["cancelled"] = True
        prompt = PROMPT.match(obs.rows[0]) if obs.mode == Mode.ITEM else None
        if prompt:
            self.verb = prompt.group(1) if prompt.group(1) in VERBS else None
        if self.pending is not None:
            return events
        automatic = {"eat": "Eat", "shoot": "Fire"}.get(decision.get("layer"))
        chosen = (obs.mode == Mode.ITEM and self.verb is not None and isinstance(key, int)
                  and ord("A") <= key <= ord("V") and decision.get("reason", "").startswith("pick "))
        if chosen or automatic:
            before = inventory(game)
            if before is None:
                return events
            slot = selected_slot(game, key) if chosen else None
            selected = next((r for r in before if r[4] == slot), None) if chosen else None
            if chosen and selected is None:
                return events
            identity = selected[:2] if selected is not None else None
            self.pending = {"verb": self.verb if chosen else automatic, "step": obs.step,
                            "identity": identity, "before": before, "messages": [], "cancelled": False}
            if identity is not None:
                events["item_attempt"] = self.attempt(identity)
            self.verb = None
        elif obs.mode == Mode.COMMAND:
            self.verb = None
        return events

    def attempt(self, identity) -> dict[str, Any]:
        assert self.pending is not None
        return {"id": identity[0], "ego": identity[1], "verb": self.pending["verb"],
                "attempt_step": self.pending["step"]}

    def finish(self, game) -> dict[str, Any]:
        assert self.pending is not None
        pending = self.pending
        after = inventory(game)
        if after is None:
            self.pending = None
            return {}
        before_qty, after_qty = quantities(pending["before"]), quantities(after)
        identity = pending["identity"]
        events = {}
        if identity is None:
            spent = [item for item, qty in before_qty.items() if qty > after_qty[item]]
            if len(spent) != 1:
                self.pending = None
                return {}   # no identity proved, or several items changed
            identity = spent[0]
            events["item_attempt"] = self.attempt(identity)
        qty_delta = max(0, before_qty[identity] - after_qty[identity])
        charges_before = sum(r[3] for r in pending["before"] if r[:2] == identity)
        charges_after = sum(r[3] for r in after if r[:2] == identity)
        charge_delta = charges_before - charges_after
        worn_before = sum(r[2] for r in pending["before"] if r[:2] == identity and r[4] >= PACK_SLOTS)
        worn_after = sum(r[2] for r in after if r[:2] == identity and r[4] >= PACK_SLOTS)
        messages = " ".join(pending["messages"])
        if pending["cancelled"] or "never mind" in messages:
            outcome = "cancelled"
        elif any(text in messages for text in FAILED):
            outcome = "failed"
        elif qty_delta and pending["verb"] in {"Quaff", "Read", "Eat", "Throw", "Fire"}:
            outcome = "consumed"
        elif charge_delta > 0 and pending["verb"] in {"Aim", "Use"}:
            outcome = "charge_spent"
        elif charge_delta < 0 and pending["verb"] == "Recharge":
            outcome = "recharged"
        elif worn_after > worn_before and pending["verb"] == "Wear":
            outcome = "equipped"
        else:
            outcome = "unverified"
        events["item_result"] = {**self.attempt(identity), "outcome": outcome,
                                 "quantity_delta": qty_delta, "charge_delta": charge_delta,
                                 "effect_verified": False}
        self.pending = None
        return events


def summarize(path: Path) -> dict[str, dict[str, Any]]:
    """Per-run counts, keyed by the actual catalog ID; legacy names never fill these cells."""
    items: dict[str, dict[str, Any]] = {}
    if not path.exists():
        return items
    with path.open() as lines:
        for line in lines:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("kind") not in ("item_attempt", "item_result", "item_effect") or not isinstance(event.get("id"), int):
                continue
            item = items.setdefault(str(event["id"]), {**dict.fromkeys(COUNTERS, 0), "egos": {}, "verbs": {}})
            if event["kind"] == "item_attempt":
                item["attempted"] += 1
                ego, verb = str(event.get("ego", 0)), event.get("verb", "?")
                item["egos"][ego] = item["egos"].get(ego, 0) + 1
                item["verbs"][verb] = item["verbs"].get(verb, 0) + 1
            elif event["kind"] == "item_effect":
                item["effect_verified"] += event.get("effect_verified") is True
            else:
                if event.get("quantity_delta", 0) > 0:
                    item["consumed"] += 1
                if event.get("charge_delta", 0) > 0:
                    item["charge_spent"] += 1
                outcome = event.get("outcome")
                if outcome in ("equipped", "recharged", "failed", "cancelled", "unverified"):
                    item[outcome] += 1
                item["effect_verified"] += event.get("effect_verified") is True
    return items
