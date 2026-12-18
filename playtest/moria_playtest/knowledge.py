"""Game knowledge a player brings to the game (§6.5): creature names and levels.

Read from the generated creature tier data the build ships, never from game
memory. The brain uses it the way a player uses experience: to tell whether
"You see a …" names a creature or an item, and who is attacking.
"""

from __future__ import annotations

import json
import hashlib
import re
from collections import Counter
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path
from typing import Any

from .launch import ROOT
from .screen import screen_code_to_char

TIER_DIR = ROOT / "platforms/commodore/c64/creature_data"
# Ports built with the monster catalog (docs/MONSTER_CATALOG_DESIGN.md) meet
# the catalog's creatures, not the tiers': the HAL flag in their policy file.
CATALOG_PORTS = {"cx16": ROOT / "platforms/cx16/hal/lifecycle_policy.s",
                 "c128": ROOT / "platforms/commodore/c128/main.s",
                 "c64": ROOT / "platforms/commodore/c64/main.s",
                 "plus4": ROOT / "platforms/commodore/plus4/main.s",
                 "apple2": ROOT / "platforms/apple2/main.s",
                 "bbcmaster": ROOT / "platforms/bbcmaster/main.s",
                 "atari8": ROOT / "platforms/atari8/main.s",
                 "vic20": ROOT / "platforms/commodore/vic20/main.s"}
CATALOG_DIR = ROOT / "platforms/shared/catalog"
CATALOG_FLAG = "#define HAL_PLATFORM_MONSTER_CATALOG"
_catalog_dir: Path | None = None
def _core_path(name: str) -> Path:
    """Resolve a 6502 core source file, falling back to pre-reorg core/ builds."""
    path = ROOT / "core/6502" / name
    return path if path.exists() else ROOT / "core" / name


MONSTER_ATTACK = _core_path("monster_attack.s")
TIER_LINE = re.compile(r"^//\s+\d+: \[\s*\d+\] DL\s*(\d+) (.+?)\s*$")
TIER_TABLE = re.compile(r"^tier\d+_cr_(\w+):\n((?:[ \t]*\.byte[^\n]*\n)+)", re.M)
CR_MAX_HP = 0x80         # cr_speed bit 7: fixed N*S HP (monster_spawn_one)
ATK_TYPE_MASK = 0x7F      # cr_atk*_type bit 7 holds ADESC verb bit 0 (core/6502/monster_attack.s)
ATK_SIDES_MASK = 0x0F     # cr_atk*_sides bits 4-7 hold ADESC verb bits 1-4
ATK_BLANK = 99            # core/6502/monster.s: blank / repelled attack slot


def use_port(name: str) -> None:
    """Know the creatures of port ``name``'s build: the catalog's playable
    creatures and the town roster when it is built with the catalog, else
    the tiers."""
    global _catalog_dir
    policy = CATALOG_PORTS.get(name)
    catalog = CATALOG_DIR if (name in ("cpm", "cpm8080") or (policy and CATALOG_FLAG in policy.read_text())) else None
    if catalog != _catalog_dir:
        _catalog_dir = catalog
        for value in list(globals().values()):
            if hasattr(value, "cache_clear"):
                value.cache_clear()


def uses_catalog() -> bool:
    """The port named in ``use_port`` is built with the monster catalog."""
    return _catalog_dir is not None


def _catalog() -> tuple[list[str], dict[str, list[int]]]:
    """(names, byte tables by field) of the catalog's playable dungeon
    creatures (platforms/shared/catalog: fields, ext fields, index and names)."""
    assert _catalog_dir is not None
    data = _catalog_dir
    bank = (
        (data / "catalog_fields.s").read_text()
        + (data / "catalog_ext_fields.s").read_text()
        + (data / "catalog_index.s").read_text()
    )
    town = int(re.search(r"^\.const CATALOG_TOWN_COUNT = (\d+)", bank, re.M).group(1))
    names = re.findall(r"^catn_\d+:.*// (.+?)\s*$", (data / "catalog_names.s").read_text(), re.M)
    def values(label: str) -> list[int]:   # the .byte lines after the label
        body = re.search(rf"^{label}:[^\n]*\n((?:[ \t]*\.byte[^\n]*\n)+)", bank, re.M).group(1)
        return [int(v, 16) for v in re.findall(r"\$([0-9a-fA-F]{2})", body)]

    keep = range(town, len(names))
    tables = {label: values(f"cat_cr_{label}")[town:]
              for label in re.findall(r"^cat_cr_(\w+):$", bank, re.M)}
    for label in ("atk2_type", "atk2_dice", "atk2_sides",
                  "atk3_type", "atk3_dice", "atk3_sides",
                  "spell_flags2", "cdefense"):
        tables[label] = values(f"cat_{label}")[town:]
    for slot in range(4):
        tables[f"atk{slot}_type"] = [v & ATK_TYPE_MASK for v in tables[f"atk{slot}_type"]]
        tables[f"atk{slot}_sides"] = [v & ATK_SIDES_MASK for v in tables[f"atk{slot}_sides"]]
    return [names[i] for i in keep], tables


def _tier_files() -> list[Path]:
    """The tier files whose creatures the port meets: the town roster alone
    beside the catalog."""
    return sorted(TIER_DIR.glob("tier0.s" if _catalog_dir is not None else "tier[0-9].s"))


@lru_cache(maxsize=1)
def creature_levels() -> dict[str, int]:
    """Creature name -> native dungeon level, for every shipped creature."""
    levels: dict[str, int] = {}
    if _catalog_dir is not None:
        names, tables = _catalog()
        levels.update(zip(names, tables["level"]))
    for path in _tier_files():
        for line in path.read_text().splitlines():
            match = TIER_LINE.match(line)
            if match:
                levels.setdefault(match.group(2), int(match.group(1)))
    return levels


@lru_cache(maxsize=1)
def kinds_by_name() -> dict[str, tuple[str, int]]:
    """Creature name -> (screen glyph, native level), the key the lore tables use."""
    levels = creature_levels()
    return {name: (glyph, levels[name]) for name, glyph in _creatures() if name in levels}


@lru_cache(maxsize=1)
def _names_longest_first() -> tuple[str, ...]:
    """Every creature name as the game prints it: the catalog's name table
    ("Nasty little Gnome"; the lore tables' own spelling can differ, "Nasty
    Little Gnome"), which holds every shipped creature."""
    names = set(re.findall(r"^catn_\d+:.*// (.+?)\s*$", (CATALOG_DIR / "catalog_names.s").read_text(), re.M))
    return tuple(sorted(names, key=len, reverse=True))


def creature_names() -> tuple[str, ...]:
    """Every shipped creature's name as the game prints it."""
    return _names_longest_first()


@lru_cache(maxsize=1)
def _named() -> re.Pattern[str]:
    return re.compile(r"\b[Tt]he (" + "|".join(map(re.escape, _names_longest_first())) + r")\b")


def creatures_named(text: str) -> list[str]:
    """The shipped creatures a screen's messages name, as "the <name>" ("the
    Evil Iggy casts a spell.", "You miss the Kobold."), a name the message
    row wrapped joined again. A name the 40-column row cut off is missed."""
    return _named().findall(" ".join(text.split()))


def creature_name(text: str) -> str:
    """The creature a kill message names. The 40-column message row cuts a
    long one off and the next message runs on ("You have slain the Metallic
    Blue Centipethe Giant Static Ant misses you."): the shipped name the
    text starts with, else the one name its longest cut-off start begins,
    else the text as it is."""
    text = " ".join(text.split(" -more-")[0].split())
    names = _names_longest_first()
    for name in names:
        if text.startswith(name):
            return name
    for end in range(len(text), 5, -1):
        found = [name for name in names if name.startswith(text[:end])]
        if len(found) == 1:
            return found[0]
        if found:
            break
    return text


@lru_cache(maxsize=1)
def _tiers() -> list[tuple[list[str], dict[str, list[int]]]]:
    """(creature names, byte tables by label) for each shipped tier file."""
    tiers = [_catalog()] if _catalog_dir is not None else []
    for path in _tier_files():
        text = path.read_text()
        names = [m.group(2) for m in map(TIER_LINE.match, text.splitlines()) if m]
        tables = {label: [int(v, 16) for v in re.findall(r"\$([0-9a-fA-F]{2})", body)]
                  for label, body in TIER_TABLE.findall(text)}
        tiers.append((names, tables))
    return tiers


@lru_cache(maxsize=1)
def _creatures() -> list[tuple[str, str]]:
    """(name, screen glyph) for every shipped creature."""
    return [(name, screen_code_to_char(code)) for names, tables in _tiers()
            for name, code in zip(names, tables["display"])]


@lru_cache(maxsize=1)
def strength() -> dict[tuple[str, int], tuple[float, int]]:
    """(screen glyph, creature level) -> (expected HP, AC), the strongest
    shipped creature drawn that way at that level: what a player knows from
    the monster lore."""
    out: dict[tuple[str, int], tuple[float, int]] = {}
    for _, tables in _tiers():
        for code, level, num, sides, ac, speed in zip(tables["display"], tables["level"], tables["hd_num"],
                                                      tables["hd_sides"], tables["ac"], tables["speed"]):
            key = (screen_code_to_char(code), level)
            hp = num * sides if speed & CR_MAX_HP else num * (sides + 1) / 2
            old = out.get(key, (0.0, 0))
            out[key] = (max(old[0], hp), max(old[1], ac))
    return out


@lru_cache(maxsize=1)
def attacks() -> dict[tuple[str, int], tuple[tuple[int, int, int], ...]]:
    """(screen glyph, creature level) -> melee attacks (type, dice, sides) of
    the most damaging shipped creature drawn that way at that level."""
    def average(blows: tuple[tuple[int, int, int], ...]) -> float:
        return sum(dice * (sides + 1) / 2 for _, dice, sides in blows)

    out: dict[tuple[str, int], tuple[tuple[int, int, int], ...]] = {}
    for _, tables in _tiers():
        zeros = [0] * len(tables["display"])
        for code, level, *atk in zip(
            tables["display"], tables["level"],
            tables["atk0_type"], tables["atk0_dice"], tables["atk0_sides"],
            tables["atk1_type"], tables["atk1_dice"], tables["atk1_sides"],
            tables.get("atk2_type", zeros), tables.get("atk2_dice", zeros), tables.get("atk2_sides", zeros),
            tables.get("atk3_type", zeros), tables.get("atk3_dice", zeros), tables.get("atk3_sides", zeros),
        ):
            blows = tuple((atk[i], atk[i + 1], atk[i + 2]) for i in (0, 3, 6, 9)
                          if atk[i] and atk[i] != ATK_BLANK and atk[i + 1])
            key = (screen_code_to_char(code), level)
            if average(blows) > average(out.get(key, ())):
                out[key] = blows
    return out


@lru_cache(maxsize=1)
def attack_tohit() -> list[int]:
    """Base to-hit by monster attack type (``mon_atk_base_tohit``, Umoria's
    ``playerTestAttackHits``); a creature adds three a level."""
    return _table_bytes(MONSTER_ATTACK.read_text(), "mon_atk_base_tohit")


SPELL_WOUND_LIGHT, SPELL_BREATH, SPELL_WOUND_SERIOUS = 0x01, 0x02, 0x40   # cr_spell_flags (mm_spell_handlers)
# cr_spell_chance (core/6502/monster.s MS_*): the 1-in-N cast frequency in bits 0-3,
# the breath element in bits 4-6 (all five: 6), Hold Person in bit 7.
SPELL_FREQ_MASK = 0x0F
BREATH_ELEMENTS = {1: "lightning", 2: "gas", 3: "acid", 4: "frost", 5: "fire"}
ALL_ELEMENTS = frozenset(BREATH_ELEMENTS.values())


def breath_elements(chance: int) -> frozenset[str]:
    """The elements a breather's cr_spell_chance byte names (all five for a
    Multi-Hued dragon)."""
    kind = chance >> 4 & 7
    return ALL_ELEMENTS if kind == 6 else frozenset({BREATH_ELEMENTS[kind]}) if kind in BREATH_ELEMENTS else ALL_ELEMENTS


def breath_damage(chance: int, num: int, sides: int) -> int:
    """A breath from full HP (monster_cast_breath, VMS spells 20-24): a
    quarter for lightning, a third for the others; the bigger, all five."""
    return num * sides // (4 if breath_elements(chance) == {"lightning"} else 3)


def wound_burst(flags: int) -> int:
    """The most Cause Light (3d8) or Serious (8d8) Wounds does."""
    return max(24 if flags & SPELL_WOUND_LIGHT else 0, 64 if flags & SPELL_WOUND_SERIOUS else 0)


@lru_cache(maxsize=1)
def spell_burst() -> dict[tuple[str, int], int]:
    """(screen glyph, creature level) -> the most damage one spell does from
    the strongest shipped caster drawn that way: Cause Light Wounds 3d8,
    Cause Serious Wounds 8d8, breath (``breath_damage``), resistance aside."""
    out: dict[tuple[str, int], int] = {}
    for _, tables in _tiers():
        for code, level, flags, chance, num, sides in zip(tables["display"], tables["level"],
                                                         tables["spell_flags"], tables["spell_chance"],
                                                         tables["hd_num"], tables["hd_sides"]):
            if chance:
                key = (screen_code_to_char(code), level)
                most = max(wound_burst(flags), breath_damage(chance, num, sides) if flags & SPELL_BREATH else 0)
                out[key] = max(out.get(key, 0), most)
    return out


@lru_cache(maxsize=1)
def breath_info() -> dict[tuple[str, int], tuple[int, frozenset[str], int]]:
    """(screen glyph, creature level) -> (the biggest breath, every element
    breathed, the biggest other spell) of the shipped breathers drawn that
    way: resistance divides a breath by its element (monster_cast_breath)."""
    out: dict[tuple[str, int], tuple[int, frozenset[str], int]] = {}
    for _, tables in _tiers():
        for code, level, flags, chance, num, sides in zip(tables["display"], tables["level"],
                                                         tables["spell_flags"], tables["spell_chance"],
                                                         tables["hd_num"], tables["hd_sides"]):
            if chance and flags & SPELL_BREATH:
                key = (screen_code_to_char(code), level)
                held = out.get(key, (0, frozenset(), 0))
                out[key] = (max(held[0], breath_damage(chance, num, sides)), held[1] | breath_elements(chance),
                            max(held[2], wound_burst(flags)))
    return out


CD_HURT = {0x01: "frost", 0x02: "fire", 0x04: "poison", 0x08: "acid", 0x10: "lightning"}   # cr_cdefense bits 0-4 (core/6502/monster.s)


@lru_cache(maxsize=1)
def hurt_kinds() -> dict[tuple[str, int], frozenset[str]]:
    """(screen glyph, creature level) -> the elements that do it double
    (eff_scale_elem_damage: cr_cdefense's CD_FROST/FIRE/POISON/ACID/LIGHT),
    for creatures drawn alike only those every one of them shares."""
    out: dict[tuple[str, int], frozenset[str]] = {}
    for _, tables in _tiers():
        if "cdefense" not in tables:
            continue
        for code, level, bits in zip(tables["display"], tables["level"], tables["cdefense"]):
            key = (screen_code_to_char(code), level)
            hurt = frozenset(e for bit, e in CD_HURT.items() if bits & bit)
            out[key] = out[key] & hurt if key in out else hurt
    return out


@lru_cache(maxsize=1)
def experience() -> dict[str, int]:
    """Name -> base XP times native level; divide by the player's level for kill XP."""
    return {name: (lo | hi << 8) * level for names, tables in _tiers()
            for name, lo, hi, level in zip(names, tables["xp_lo"], tables["xp_hi"], tables["level"])}


@lru_cache(maxsize=1)
def strength_by_name() -> dict[str, tuple[float, int]]:
    """Creature name -> (expected HP, AC) of that one creature: ``strength``
    keeps the strongest drawn alike (2026-11-10: an Ancient Red Dragon took
    the Ancient Multi-Hued's HP)."""
    out: dict[str, tuple[float, int]] = {}
    for names, tables in _tiers():
        for name, num, sides, ac, speed in zip(names, tables["hd_num"], tables["hd_sides"], tables["ac"], tables["speed"]):
            out[name] = (num * sides if speed & CR_MAX_HP else num * (sides + 1) / 2, ac)
    return out


@lru_cache(maxsize=1)
def breath_by_name() -> dict[str, tuple[int, frozenset[str], int]]:
    """Creature name -> ``breath_info`` of that one creature: an Ancient Red
    Dragon breathes fire alone, though it shares its glyph and level (D, 40)
    with the Ancient Multi-Hued Dragon's five elements (2026-11-10)."""
    out: dict[str, tuple[int, frozenset[str], int]] = {}
    for names, tables in _tiers():
        for name, flags, chance, num, sides in zip(names, tables["spell_flags"], tables["spell_chance"],
                                                   tables["hd_num"], tables["hd_sides"]):
            if chance and flags & SPELL_BREATH:
                out[name] = (breath_damage(chance, num, sides), breath_elements(chance), wound_burst(flags))
    return out


@lru_cache(maxsize=1)
def catalog_names() -> list[str]:
    """Every catalog creature's name by catalog id (``cat_slot_id``: the
    town's first), empty without the catalog."""
    if _catalog_dir is None:
        return []
    return re.findall(r"^catn_\d+:.*// (.+?)\s*$", (_catalog_dir / "catalog_names.s").read_text(), re.M)


@lru_cache(maxsize=1)
def spell_rate() -> dict[tuple[str, int], float]:
    """(screen glyph, creature level) -> the largest share of its turns the
    shipped casters drawn that way spend casting (``spell_chance``: 1 in N)."""
    out: dict[tuple[str, int], float] = {}
    for _, tables in _tiers():
        for code, level, chance in zip(tables["display"], tables["level"], tables["spell_chance"]):
            if chance & SPELL_FREQ_MASK:
                key = (screen_code_to_char(code), level)
                out[key] = max(out.get(key, 0.0), 1 / (chance & SPELL_FREQ_MASK))
    return out


@lru_cache(maxsize=None)
def spell_max(depth: int) -> int:
    """Most damage one spell can do from a shipped caster native to ``depth``
    or shallower: Cause Light Wounds 3d8, Cause Serious Wounds 8d8, breath
    (``breath_damage``; ``core/6502/monster_magic.s``)."""
    most = 0
    for _, tables in _tiers():
        for level, flags, chance, num, sides in zip(tables["level"], tables["spell_flags"], tables["spell_chance"],
                                                    tables["hd_num"], tables["hd_sides"]):
            if chance and level <= depth:
                most = max(most, wound_burst(flags), breath_damage(chance, num, sides) if flags & SPELL_BREATH else 0)
    return most


def hit_chance(skill: int, ac: int) -> float:
    """Chance a to-hit ``skill`` hits armour ``ac``: 1 in 20 always misses,
    1 in 20 always hits, else randint(skill) > ac (Umoria
    ``playerTestBeingHit``; ``mon_atk_roll_tohit``)."""
    return 0.05 + 0.9 * (max(0, skill - ac) / skill if skill > 0 else 0.0)


@lru_cache(maxsize=1)
def ranged_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) of every shipped creature that casts
    spells or breathes: running from one gives it free shots (§14.3 round
    28), from anything else it does not (M4 round 34). By kind, not glyph:
    one Orc Shaman made every Orc a caster, and the bot stood and fought
    whole Orc packs (M4 round 71)."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, chance in zip(tables["display"], tables["level"], tables["spell_chance"])
                     if chance)


ATK_PARALYZE = 11   # core/6502/monster.s: the paralysing touch or gaze (mon_atk_effect_paralyze)
ATK_POISON = 14     # ... and the poisoning one
ATK_LOSE_EXP = 19   # ... and the experience-draining one (mae_lose_exp, 2% a touch)


def _attack_types(tables: dict[str, list[int]]) -> zip[tuple[int, int, int, int]]:
    zeros = [0] * len(tables["atk0_type"])
    return zip(tables["atk0_type"], tables["atk1_type"],
               tables.get("atk2_type", zeros), tables.get("atk3_type", zeros))


@lru_cache(maxsize=1)
def poisoner_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) of the shipped creatures whose blows
    poison: curing beside one is undone by its next hit."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, blows in zip(tables["display"], tables["level"], _attack_types(tables))
                     if ATK_POISON in blows)


@lru_cache(maxsize=1)
def drainer_names() -> frozenset[str]:
    """Names of the shipped creatures whose blows drain experience (the
    Wights, Wraiths, Liches, Vampires, Ghosts, Banshee, Grape Jelly): known
    before the first touch, which takes 2% of the experience."""
    return frozenset(name for names, tables in _tiers()
                     for name, blows in zip(names, _attack_types(tables))
                     if any(b & ATK_TYPE_MASK == ATK_LOSE_EXP for b in blows))


@lru_cache(maxsize=1)
def drainer_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) of the same creatures, for one seen unnamed."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, blows in zip(tables["display"], tables["level"], _attack_types(tables))
                     if any(b & ATK_TYPE_MASK == ATK_LOSE_EXP for b in blows))


@lru_cache(maxsize=1)
def touch_paralyzers() -> frozenset[str]:
    """Names of the shipped creatures whose blows paralyse (the Floating
    Eye's gaze, the Iridescent Beetle's bite): its melee reach is the danger.
    A Hold Person caster's "paralyzes you." reads the same, from any range
    (monster_cast_hold), so walking out of its reach does nothing."""
    return frozenset(name for names, tables in _tiers()
                     for name, blows in zip(names, _attack_types(tables))
                     if ATK_PARALYZE in blows)


SPELL_HOLD = 0x80   # cr_spell_chance bit 7: Hold Person (MS_HOLD, monster_cast_hold, MON-025)


@lru_cache(maxsize=1)
def paralyzer_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, level) of the shipped creatures that can paralyse: a
    paralysing blow (randint(level) + 3 turns) or Hold Person (randint(5) +
    4; MON-025), both stopped by Free Action."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, blows, chance in zip(tables["display"], tables["level"],
                                                           _attack_types(tables), tables["spell_chance"])
                     if ATK_PARALYZE in blows or chance & SPELL_HOLD)


def casts(glyph: str, level: int) -> bool:
    return (glyph, level) in ranged_kinds()


@lru_cache(maxsize=1)
def glyphs_of() -> dict[str, frozenset[str]]:
    """Creature name -> the screen glyphs it is drawn with."""
    glyphs: dict[str, set[str]] = {}
    for name, glyph in _creatures():
        glyphs.setdefault(name, set()).add(glyph)
    return {name: frozenset(g) for name, g in glyphs.items()}


@lru_cache(maxsize=1)
def creature_glyphs() -> frozenset[str]:
    """Every screen glyph some shipped creature uses: anything else on the
    map is an item or terrain (§14.3 round 20)."""
    return frozenset(glyph for _, glyph in _creatures())


@lru_cache(maxsize=1)
def fragile_glyphs() -> frozenset[str]:
    """Screen glyphs whose every shipped creature has at most 4 hit points
    (mushroom patches, 1d1): one blow, where walking past one means being
    paralysed again at every step (M4 round 36)."""
    by_glyph: dict[str, list[bool]] = {}
    for _, tables in _tiers():
        for code, dice, sides in zip(tables["display"], tables["hd_num"], tables["hd_sides"]):
            by_glyph.setdefault(screen_code_to_char(code), []).append(dice * sides <= 4)
    return frozenset(glyph for glyph, weak in by_glyph.items() if all(weak))


@lru_cache(maxsize=1)
def fragile_names() -> frozenset[str]:
    """Creatures, by name, with at most 4 hit points (``fragile_glyphs`` for
    one the view names): in the Phase 5 catalog not every ',' is that weak,
    and by glyph no patch was."""
    weak: dict[str, bool] = {}
    for names, tables in _tiers():
        for name, dice, sides in zip(names, tables["hd_num"], tables["hd_sides"]):
            weak[name] = weak.get(name, True) and dice * sides <= 4
    return frozenset(name for name, w in weak.items() if w)


CF_BREEDER = 0x40   # cr_mflags: multiplies (core/6502/monster.s; Umoria CM_MULTIPLY)


@lru_cache(maxsize=1)
def breeder_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) of creatures that multiply: worm
    masses breed faster than they can be killed (Umoria CM_MULTIPLY)."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, flags in zip(tables["display"], tables["level"], tables["mflags"])
                     if flags & CF_BREEDER)


CF_EVIL = 0x04   # cr_mflags: evil (core/6502/monster.s; VMS cdefense $0004): Dispel Evil hurts it


@lru_cache(maxsize=1)
def evil_names() -> frozenset[str]:
    """The names of the shipped creatures that are evil."""
    return frozenset(name for names, tables in _tiers()
                     for name, flags in zip(names, tables["mflags"]) if flags & CF_EVIL)


@lru_cache(maxsize=1)
def evil_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) drawn by an evil creature (a nameless
    view's guess)."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, flags in zip(tables["display"], tables["level"], tables["mflags"])
                     if flags & CF_EVIL)


CF_UNDEAD = 0x02   # cr_mflags: undead (core/6502/monster.s; VMS cdefense $0008): Drain Life passes it by


@lru_cache(maxsize=1)
def undead_names() -> frozenset[str]:
    """The names of the shipped creatures that are undead."""
    return frozenset(name for names, tables in _tiers()
                     for name, flags in zip(names, tables["mflags"]) if flags & CF_UNDEAD)


@lru_cache(maxsize=1)
def undead_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) drawn by an undead creature (a nameless
    view's guess)."""
    return frozenset((screen_code_to_char(code), level) for _, tables in _tiers()
                     for code, level, flags in zip(tables["display"], tables["level"], tables["mflags"])
                     if flags & CF_UNDEAD)


ITEM_CATALOG_SPEC = ROOT / "platforms/shared/item_catalog/item_catalog_spec.json"
ICAT_NAMES = {
    0: "ICAT_DIGGING",
    1: "ICAT_GOLD",
    2: "ICAT_WEAPON",
    3: "ICAT_ARMOR",
    4: "ICAT_SHIELD",
    5: "ICAT_HELM",
    6: "ICAT_GLOVES",
    7: "ICAT_BOOTS",
    8: "ICAT_LIGHT",
    9: "ICAT_FOOD",
    10: "ICAT_POTION",
    11: "ICAT_SCROLL",
    12: "ICAT_RING",
    13: "ICAT_BOOK",
    14: "ICAT_WAND",
    15: "ICAT_STAFF",
    16: "ICAT_AMULET",
    17: "ICAT_CHEST",
    18: "ICAT_SPIKE",
    19: "ICAT_CLOAK",
    20: "ICAT_JUNK",
}


def _table_bytes(text: str, label: str) -> list[int]:
    """The values of a ``.byte``/``.fill`` table from its label to the next label."""
    body = text.split(f"\n{label}:\n", 1)[1]
    values: list[int] = []
    for line in body.splitlines():
        code = line.split("//", 1)[0].strip()
        if re.match(r"^\w+:", code):
            break
        if code.startswith(".byte"):
            values += [int(v[1:], 16) if v.startswith("$") else int(v)
                       for v in re.findall(r"\$[0-9a-fA-F]+|-?\b\d+\b", code[5:])]
        elif code.startswith(".fill"):
            count, value = (int(v) for v in re.findall(r"\d+", code))
            values += [value] * count
    return values


@dataclass(frozen=True)
class ItemKind:
    id: int
    name: str
    category: str     # ICAT_* name
    dice: int
    sides: int
    weight: int       # tenths of a pound
    missile_type: int = 0

    @property
    def melee(self) -> bool:
        return self.category == "ICAT_WEAPON" and self.missile_type == 0 and self.dice > 0


@lru_cache(maxsize=128)
def item_catalog(path: Path | None = None) -> dict[int, ItemKind]:
    """Every catalog ID, including distinct entries that share a display name."""
    spec = json.loads((path or ITEM_CATALOG_SPEC).read_text())
    return {item["id"]: ItemKind(item["id"], item["name"], ICAT_NAMES.get(item["cat"], ""),
                               item["dice"], item["sides"], item["weight"], item["missile_type"])
            for item in spec["items"]}


@lru_cache(maxsize=128)
def item_catalog_signature(path: Path | None = None) -> str | None:
    source = path or ITEM_CATALOG_SPEC
    return hashlib.sha256(source.read_bytes()).hexdigest() if source.exists() else None


@lru_cache(maxsize=1)
def item_kinds() -> dict[str, ItemKind]:
    """Player knowledge by name; coverage uses item_catalog to retain identity."""
    kinds: dict[str, ItemKind] = {}
    for item in item_catalog().values():
        kinds.setdefault(item.name, item)
    return kinds


def blows(strength: int, dexterity: int, weight: int) -> int:
    """Melee blows a turn, as ``combat_calc_blows`` (Umoria's table)."""
    dex = sum(dexterity >= t for t in (10, 19, 68, 108, 118))
    if strength * 15 < weight:
        return 1
    adj = strength * 10 // weight
    row = sum(adj >= t for t in (2, 3, 4, 5, 7, 9))
    return (1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 1, 1, 1, 2, 2, 3, 1, 1, 2, 2, 3, 3,
            1, 2, 2, 3, 3, 4, 1, 2, 2, 3, 4, 4, 2, 2, 3, 3, 4, 4)[row * 6 + dex]


@lru_cache(maxsize=1)
def _attack_pattern() -> re.Pattern[str]:
    names = sorted(creature_levels(), key=len, reverse=True)
    alternatives = "|".join(re.escape(name) for name in names)
    return re.compile(rf"[Tt]he ({alternatives}) (?:\w+(?: (?:at|on))? you\b|casts a spell|breathes)")


def attacker(messages: str) -> str | None:
    """The creature named in an attack or spell message, if any."""
    match = _attack_pattern().search(messages)
    return match.group(1) if match else None


CD_INVISIBLE = 0x80   # cdefense bit 7: VMS CM_INVISIBLE (core/6502/monster.s)


@lru_cache(maxsize=1)
def invisible_names() -> frozenset[str]:
    """Creatures the game never draws (a player learns them from their touch
    and the monster recall): the catalog's CD_INVISIBLE kinds."""
    if _catalog_dir is None:
        return frozenset()
    names, tables = _catalog()
    return frozenset(n for n, d in zip(names, tables["cdefense"]) if d & CD_INVISIBLE)


def blow(messages: str) -> bool:
    """An attack message is a blow (hits, bites, touches you), dealt from
    beside the player, not a spell or a breath from across the room."""
    return any(not m.group(0).endswith(("casts a spell", "breathes"))
               for m in _attack_pattern().finditer(messages))


GAME_TABLES = _core_path("tables.s")
STAT_NAMES = ("STR", "INT", "WIS", "DEX", "CON", "CHR")   # stat table order


def _signed_rows(text: str, label: str) -> list[tuple[int, ...]]:
    """The rows of a table of signed ``.byte`` lines, from its label to the
    first line that is not one."""
    rows: list[tuple[int, ...]] = []
    for line in text.split(f"\n{label}:\n", 1)[1].splitlines():
        code = line.split("//", 1)[0].strip()
        if not code:
            continue
        if not code.startswith(".byte"):
            break
        rows.append(tuple(int(v) for v in re.findall(r"-?\d+", code[5:])))
    return rows


@lru_cache(maxsize=1)
def stat_adjustments() -> tuple[list[tuple[int, ...]], list[tuple[int, ...]]]:
    """Race and class stat adjustments (STR, INT, WIS, DEX, CON, CHR), in
    race and class table order: the manual's tables, from core/6502/tables.s."""
    text = GAME_TABLES.read_text()
    return _signed_rows(text, "race_stat_adj"), _signed_rows(text, "class_stat_adj")


SPELL_NAMES = _core_path("spell_names.s")
SPELL_CLASS_DATA = _core_path("spell_class_data.s")
NAME_LINE = re.compile(r'^(msn|psn)_(\d+):\s*\.text "([^"]+)"', re.M)
NAME_ALIAS = re.compile(r"^\.label (msn|psn)_(\d+) = (\w+)", re.M)
LABEL_TEXT = re.compile(r'^(\w+):\s*\n?\s*\.text "([^"]+)"', re.M)
SPELL_LIST = {"mage": "msn", "rogue": "msn", "ranger": "msn", "priest": "psn", "paladin": "psn"}


@lru_cache(maxsize=None)
def spells(klass: str) -> dict[str, int]:
    """Spell or prayer name -> the character level ``klass`` learns it at,
    for every one the class can learn (core/6502/spell_names.s,
    core/6502/spell_class_data.s; 99 marks one it cannot)."""
    if klass not in SPELL_LIST:
        return {}
    text = SPELL_NAMES.read_text()
    labels = dict(LABEL_TEXT.findall(text))
    names: dict[int, str] = {}
    for kind, index, name in NAME_LINE.findall(text):
        if kind == SPELL_LIST[klass]:
            names.setdefault(int(index), name)
    for kind, index, label in NAME_ALIAS.findall(text):
        if kind == SPELL_LIST[klass] and label in labels:
            names.setdefault(int(index), labels[label])
    levels = [v for row in _signed_rows(SPELL_CLASS_DATA.read_text(), f"{klass}_spell_level") for v in row]
    return {names[i]: level for i, level in enumerate(levels) if level < 99 and i in names}


_KILL_RE = re.compile(r"\b(?:dies|destroyed|slain)\b")
_FLEE_RE = re.compile(r"\b(?:flees|runs away)\b")


def _chebyshev(a: tuple[int, int], b: tuple[int, int]) -> int:
    return max(abs(a[0] - b[0]), abs(a[1] - b[1]))


def _cadence_rate(s: int) -> float:
    return 3.0 if s >= 3 else 2.0 if s == 2 else 1.0 if s == 1 else 1.0 / (2 - s)


def _same_creature(a: Any, b: Any) -> bool:
    return (a.glyph, a.level) == (b.glyph, b.level) and (not a.name or not b.name or a.name == b.name)


def _matches_name(creature: Any, name: str, kind: tuple[str, int] | None) -> bool:
    if creature.name:
        return creature.name == name
    if kind is not None and (creature.glyph, creature.level) == kind:
        return True
    return creature.glyph in glyphs_of().get(name, ())


def _toward_candidates(p: tuple[int, int], target: tuple[int, int]) -> list[tuple[int, int]]:
    sx = (target[0] > p[0]) - (target[0] < p[0])
    sy = (target[1] > p[1]) - (target[1] < p[1])
    cands: list[tuple[int, int]] = []
    if sx and sy:
        cands.append((p[0] + sx, p[1] + sy))
    if sx:
        cands.append((p[0] + sx, p[1]))
    if sy:
        cands.append((p[0], p[1] + sy))
    return cands


def _has_unobstructed_step(p: tuple[int, int], view: Any, prev_creatures: dict[tuple[int, int], Any],
                           cur_creatures: dict[tuple[int, int], Any]) -> bool:
    for cx, cy in _toward_candidates(p, view.pos):
        if (cx, cy) != view.pos and view.inside(cx, cy) and view.passable(cx, cy, avoid_monsters=False):
            if (cx, cy) not in prev_creatures and (cx, cy) not in cur_creatures:
                return True
    return False


def _clear_los(view: Any, a: tuple[int, int], b: tuple[int, int]) -> bool:
    dx, dy = b[0] - a[0], b[1] - a[1]
    steps = max(abs(dx), abs(dy))
    if steps <= 1:
        return True
    for i in range(1, steps):
        x = a[0] + round(dx * i / steps)
        y = a[1] + round(dy * i / steps)
        if not (view.inside(x, y) and view.passable(x, y, avoid_monsters=False, doors=False)):
            return False
    return True


@dataclass
class MotionLore:
    """Learned creature stationarity and speed from watching monster turns."""

    stationary_names: set[str] = field(default_factory=set)
    stationary_kinds: set[tuple[str, int]] = field(default_factory=set)
    mobile_names: set[str] = field(default_factory=set)
    mobile_kinds: set[tuple[str, int]] = field(default_factory=set)

    cadence_by_name: dict[str, int] = field(default_factory=dict)
    cadence_by_kind: dict[tuple[str, int], int] = field(default_factory=dict)

    slow_names: set[str] = field(default_factory=set)
    slow_kinds: set[tuple[str, int]] = field(default_factory=set)
    slow_glyphs: set[str] = field(default_factory=set)

    normal_or_fast_names: set[str] = field(default_factory=set)
    normal_or_fast_kinds: set[tuple[str, int]] = field(default_factory=set)
    normal_or_fast_glyphs: set[str] = field(default_factory=set)

    outpaced_names: set[str] = field(default_factory=set)
    outpaced_kinds: set[tuple[str, int]] = field(default_factory=set)
    outpaced_glyphs: set[str] = field(default_factory=set)

    prev_dlvl: int | None = None
    prev_turn: int | None = None
    prev_pos: tuple[int, int] | None = None
    prev_creatures: dict[tuple[int, int], Any] = field(default_factory=dict)
    still_turns: dict[tuple[int, int], int] = field(default_factory=dict)
    attacked_at: set[tuple[int, int]] = field(default_factory=set)
    after_attack_turns: dict[tuple[int, int], int] = field(default_factory=dict)
    awake_stats: dict[tuple[int, int], tuple[int, int, int, int]] = field(default_factory=dict)
    version: int = 0

    def _reset_level(self, obs: Any, view: Any) -> None:
        self.prev_dlvl = obs.dlvl
        self.prev_turn = obs.turn
        self.prev_pos = view.pos
        self.prev_creatures = dict(view.creatures)
        self.still_turns.clear()
        self.attacked_at.clear()
        self.after_attack_turns.clear()
        self.awake_stats.clear()

    def is_confirmed_mobile(self, creature: Any) -> bool:
        return self._is_confirmed_mobile(creature)

    def _is_confirmed_mobile(self, c: Any) -> bool:
        if c.name and c.name in self.mobile_names:
            return True
        if c.name and c.name in self.stationary_names:
            return False
        return (c.glyph, c.level) in self.mobile_kinds

    def _mark_mobile(self, c: Any) -> None:
        kind = (c.glyph, c.level)
        self.mobile_kinds.add(kind)
        self.stationary_kinds.discard(kind)
        if c.name:
            self.mobile_names.add(c.name)
            self.stationary_names.discard(c.name)

    def _mark_stationary(self, c: Any) -> None:
        if self._is_confirmed_mobile(c):
            return
        kind = (c.glyph, c.level)
        if kind not in self.mobile_kinds:
            self.stationary_kinds.add(kind)
        if c.name and c.name not in self.mobile_names:
            self.stationary_names.add(c.name)

    def _record_cadence(self, c: Any, cadence: int) -> None:
        self._mark_mobile(c)
        kind = (c.glyph, c.level)
        changed = False
        if cadence >= 1:
            self.normal_or_fast_kinds.add(kind)
            self.normal_or_fast_glyphs.add(c.glyph)
            self.slow_kinds.discard(kind)
            self.slow_glyphs.discard(c.glyph)
            if c.name:
                self.normal_or_fast_names.add(c.name)
                self.slow_names.discard(c.name)
        if cadence >= 2:
            self.outpaced_kinds.discard(kind)
            self.outpaced_glyphs.discard(c.glyph)
            if c.name:
                self.outpaced_names.discard(c.name)
        if cadence > self.cadence_by_kind.get(kind, 0) or (kind not in self.cadence_by_kind and cadence >= 1):
            self.cadence_by_kind[kind] = cadence
            changed = True
        if c.name and (cadence > self.cadence_by_name.get(c.name, 0) or (c.name not in self.cadence_by_name and cadence >= 1)):
            self.cadence_by_name[c.name] = cadence
            changed = True
        if changed:
            self.version += 1

    def _mark_slow(self, c: Any) -> None:
        self._mark_mobile(c)
        kind = (c.glyph, c.level)
        changed = False
        if c.name:
            if c.name not in self.normal_or_fast_names:
                self.slow_names.add(c.name)
                if self.cadence_by_name.get(c.name) != 0:
                    self.cadence_by_name[c.name] = 0
                    changed = True
        if kind not in self.normal_or_fast_kinds:
            self.slow_kinds.add(kind)
            if kind not in self.cadence_by_kind:
                self.cadence_by_kind[kind] = 0
                changed = True
        if c.glyph not in self.normal_or_fast_glyphs:
            self.slow_glyphs.add(c.glyph)
        self._mark_outpaced(c)
        if changed:
            self.version += 1

    def _mark_outpaced(self, c: Any) -> None:
        self._mark_mobile(c)
        kind = (c.glyph, c.level)
        if self.cadence_by_kind.get(kind, 1) <= 1:
            self.outpaced_kinds.add(kind)
            self.outpaced_glyphs.add(c.glyph)
        if c.name and self.cadence_by_name.get(c.name, 1) <= 1:
            self.outpaced_names.add(c.name)

    def _record_fast_by_name(self, name: str, cadence: int) -> None:
        kind = kinds_by_name().get(name)
        if kind is None:
            return
        self._mark_mobile_name(name, kind)
        changed = False
        self.normal_or_fast_names.add(name)
        self.normal_or_fast_kinds.add(kind)
        self.normal_or_fast_glyphs.add(kind[0])
        self.slow_names.discard(name)
        self.slow_kinds.discard(kind)
        self.slow_glyphs.discard(kind[0])
        self.outpaced_names.discard(name)
        self.outpaced_kinds.discard(kind)
        self.outpaced_glyphs.discard(kind[0])
        if cadence > self.cadence_by_name.get(name, 0):
            self.cadence_by_name[name] = cadence
            changed = True
        if cadence > self.cadence_by_kind.get(kind, 0):
            self.cadence_by_kind[kind] = cadence
            changed = True
        if changed:
            self.version += 1

    def _mark_mobile_name(self, name: str, kind: tuple[str, int]) -> None:
        self.mobile_names.add(name)
        self.mobile_kinds.add(kind)
        self.stationary_names.discard(name)
        self.stationary_kinds.discard(kind)

    def is_stationary(self, creature: Any) -> bool:
        if creature.name:
            if creature.name in self.mobile_names:
                return False
            if creature.name in self.stationary_names:
                return True
        kind = (creature.glyph, creature.level)
        if kind in self.mobile_kinds:
            return False
        return kind in self.stationary_kinds

    def is_slow(self, creature: Any, *, by_glyph: bool = False) -> bool:
        if self.is_stationary(creature):
            return False
        if creature.name:
            if creature.name in self.normal_or_fast_names:
                return False
            if creature.name in self.slow_names:
                return True
            if by_glyph:
                return False
        kind = (creature.glyph, creature.level)
        if kind in self.normal_or_fast_kinds:
            return False
        if by_glyph:
            return creature.glyph in self.slow_glyphs and creature.glyph not in self.normal_or_fast_glyphs
        return kind in self.slow_kinds

    def is_outpaced(self, creature: Any) -> bool:
        if self.is_stationary(creature):
            return False
        if creature.name:
            if self.cadence_by_name.get(creature.name, 1) >= 2:
                return False
            if creature.name in self.outpaced_names:
                return True
            if creature.name in self.normal_or_fast_names:
                return False
        kind = (creature.glyph, creature.level)
        if self.cadence_by_kind.get(kind, 1) >= 2:
            return False
        if creature.name:
            return kind in self.outpaced_kinds
        return creature.glyph in self.outpaced_glyphs or kind in self.outpaced_kinds

    def is_fast_name(self, name: str, speed_steps: int = 0) -> bool:
        if name in self.cadence_by_name:
            return _cadence_rate(self.cadence_by_name[name] - speed_steps) >= 2.0
        kind = kinds_by_name().get(name)
        if kind is not None and kind in self.cadence_by_kind:
            return _cadence_rate(self.cadence_by_kind[kind] - speed_steps) >= 2.0
        return False

    def moves(self, speed_steps: int = 0) -> dict[tuple[str, int], float]:
        return {kind: _cadence_rate(cadence - speed_steps)
                for kind, cadence in self.cadence_by_kind.items()}

    def has_cadence(self, creature: Any) -> bool:
        if creature.name and creature.name in self.cadence_by_name:
            return True
        return (creature.glyph, creature.level) in self.cadence_by_kind

    def moves_for(self, creature: Any, speed_steps: int = 0) -> float:
        if creature.name and creature.name in self.cadence_by_name:
            cadence = self.cadence_by_name[creature.name]
        else:
            cadence = self.cadence_by_kind.get((creature.glyph, creature.level), 1)
        return _cadence_rate(cadence - speed_steps)

    def observe(
        self,
        obs: Any,
        view: Any,
        *,
        seen_messages: str = "",
        attacker: str | None = None,
        blow: bool = False,
        speed_steps: int = 0,
        hasted: bool = False,
        teleported: bool = False,
        confused: set[tuple[str, int, str]] | frozenset[tuple[str, int, str]] = frozenset(),
        slept: set[tuple[str, int, str]] | frozenset[tuple[str, int, str]] = frozenset(),
        dark_prev: set[tuple[int, int]] | frozenset[tuple[int, int]] = frozenset(),
        unseen_prev: set[tuple[int, int]] | frozenset[tuple[int, int]] = frozenset(),
    ) -> None:
        if self.prev_dlvl != obs.dlvl:
            self._reset_level(obs, view)
            return
        if self.prev_turn is None or self.prev_pos is None:
            self._reset_level(obs, view)
            return
        dt = obs.turn - self.prev_turn
        if dt < 0 and obs.abi is not None and hasattr(obs.abi, "zp_turn_lo") and dt + 0x10000 <= 100:
            dt += 0x10000
        if dt <= 0:
            return
        if teleported or dt > 4:
            self._reset_level(obs, view)
            return

        player_fast = speed_steps + (1 if hasted else 0)
        msg = " ".join(seen_messages.split())
        killed = bool(_KILL_RE.search(msg))
        summoned = "summons help!" in msg
        fled = bool(_FLEE_RE.search(msg))
        kinds = kinds_by_name()

        blow_counts: Counter[str] = Counter()
        spell_counts: Counter[str] = Counter()
        for m in _attack_pattern().finditer(msg):
            name, text = m.group(1), m.group(0)
            if text.endswith("casts a spell") or ("breathes" in text and not text.endswith("breathes on you")):
                spell_counts[name] += 1
            else:
                blow_counts[name] += 1

        if dt == 1:
            all_atks = attacks()
            for name, count in blow_counts.items():
                kind = kinds.get(name)
                round_blows = max(1, len(all_atks.get(kind, ()))) if kind is not None else 1
                adj = sum(1 for p, c in view.creatures.items()
                          if _chebyshev(p, view.pos) <= 1 and _matches_name(c, name, kind))
                if adj >= 1 and count > round_blows * adj:
                    obs_moves = 3 if count >= 3 * round_blows * adj else 2
                    self._record_fast_by_name(name, min(3, obs_moves + player_fast))
            for name, count in spell_counts.items():
                kind = kinds.get(name)
                seen_n = sum(1 for c in view.creatures.values() if _matches_name(c, name, kind))
                if seen_n >= 1 and count >= 2 * seen_n:
                    obs_moves = 3 if count >= 3 * seen_n else 2
                    self._record_fast_by_name(name, min(3, obs_moves + player_fast))

        stayed: dict[tuple[int, int], tuple[Any, Any]] = {}
        for p, c_prev in self.prev_creatures.items():
            c_cur = view.creatures.get(p)
            if c_cur is not None and _same_creature(c_prev, c_cur):
                stayed[p] = (c_prev, c_cur)

        moved_pairs: list[tuple[tuple[int, int], Any, tuple[int, int], Any]] = []
        if not killed and not summoned:
            unmatched_prev = {p: c for p, c in self.prev_creatures.items() if p not in stayed}
            unmatched_cur = {p: c for p, c in view.creatures.items() if p not in stayed}
            max_reach = min(3, 3 * dt) if dt == 1 else min(6, 3 * dt)
            by_prev: dict[tuple[int, int], list[tuple[int, int]]] = {}
            by_cur: dict[tuple[int, int], list[tuple[int, int]]] = {}
            for p1, c1 in unmatched_prev.items():
                for p2, c2 in unmatched_cur.items():
                    if not _same_creature(c1, c2):
                        continue
                    dist = _chebyshev(p1, p2)
                    if not (1 <= dist <= max_reach):
                        continue
                    if p1 in dark_prev and (dist >= 2 or _chebyshev(p1, self.prev_pos) > 2 or _chebyshev(p2, view.pos) > 2):
                        continue
                    if p2 != self.prev_pos and (p2 in unseen_prev or not _clear_los(view, self.prev_pos, p2)):
                        continue
                    if p1 in dark_prev and p2 != self.prev_pos and _chebyshev(p2, self.prev_pos) > 1:
                        continue
                    if (p1 not in dark_prev and self.prev_pos != view.pos
                            and not _clear_los(view, view.pos, p1)
                            and p2 != self.prev_pos and _chebyshev(p2, self.prev_pos) > 1):
                        continue
                    by_prev.setdefault(p1, []).append(p2)
                    by_cur.setdefault(p2, []).append(p1)
            for p1, targets in by_prev.items():
                if len(targets) == 1:
                    p2 = targets[0]
                    if len(by_cur.get(p2, ())) == 1:
                        moved_pairs.append((p1, unmatched_prev[p1], p2, unmatched_cur[p2]))

        new_still: dict[tuple[int, int], int] = {}
        new_attacked_at: set[tuple[int, int]] = set()
        new_after_attack: dict[tuple[int, int], int] = {}
        new_awake: dict[tuple[int, int], tuple[int, int, int, int]] = {}

        for p1, c1, p2, c2 in moved_pairs:
            c = c2 if c2.name or not c1.name else c1
            self._mark_mobile(c)
            if p1 in self.attacked_at:
                new_attacked_at.add(p2)
            if dt == 1:
                dist = _chebyshev(p1, p2)
                if dist >= 2 and p1 not in dark_prev:
                    obs_moves = 3 if dist >= 3 else 2
                    self._record_cadence(c, min(3, obs_moves + player_fast))
                did_cast = any(
                    spell_counts.get(n, 0) > 0 and _matches_name(c, n, kinds.get(n))
                    and not any(_matches_name(sc, n, kinds.get(n)) for _, sc in stayed.values())
                    for n in spell_counts
                )
                did_melee = (
                    _chebyshev(p2, view.pos) <= 1 and blow and attacker is not None
                    and _matches_name(c, attacker, kinds.get(attacker))
                    and not any(
                        (_chebyshev(sp, self.prev_pos) <= 1 or _chebyshev(sp, view.pos) <= 1)
                        and _matches_name(sc, attacker, kinds.get(attacker))
                        for sp, (_, sc) in stayed.items()
                    )
                )
                if did_cast or did_melee:
                    self._record_cadence(c, min(3, 2 + player_fast))
                    if did_melee:
                        new_attacked_at.add(p2)
                key = (c.glyph, c.level, c.name)
                if obs.dlvl > 0 and not fled and key not in confused and key not in slept:
                    dx1, dy1 = abs(p1[0] - view.pos[0]), abs(p1[1] - view.pos[1])
                    dx2, dy2 = abs(p2[0] - view.pos[0]), abs(p2[1] - view.pos[1])
                    if (dx2 > dx1 or dy2 > dy1) and _has_unobstructed_step(p1, view, self.prev_creatures, view.creatures):
                        self._mark_outpaced(c)
                acted, awake, consec, _ = self.awake_stats.get(p1, (0, 0, 0, 0))
                acted += 1
                awake += 1
                consec += 1
                new_awake[p2] = (acted, awake, consec, 0)
                if consec >= 3:
                    self._record_cadence(c, min(3, 1 + player_fast))
            elif p1 in self.awake_stats:
                new_awake[p2] = self.awake_stats[p1]

        inc = 1 if dt > 2 else dt
        for p, (c_prev, c_cur) in stayed.items():
            c = c_cur if c_cur.name or not c_prev.name else c_prev
            d = _chebyshev(p, view.pos)
            did_cast = any(spell_counts.get(n, 0) > 0 and _matches_name(c, n, kinds.get(n)) for n in spell_counts)
            did_melee = d <= 1 and blow and attacker is not None and _matches_name(c, attacker, kinds.get(attacker))
            did_act = did_cast or did_melee
            was_attacked = p in self.attacked_at or did_melee
            if was_attacked:
                new_attacked_at.add(p)

            key = (c.glyph, c.level, c.name)
            blocked_by_mob = d > 1 and not any(
                (cx, cy) not in view.creatures
                and view.inside(cx, cy) and view.passable(cx, cy, avoid_monsters=False)
                for cx, cy in _toward_candidates(p, view.pos)
            ) and any(
                (cx, cy) in view.creatures
                for cx, cy in _toward_candidates(p, view.pos)
            )
            if obs.dlvl > 0 and not self._is_confirmed_mobile(c) and not did_cast and key not in slept and not blocked_by_mob:
                if d <= 6:
                    turns = self.still_turns.get(p, 0) + inc
                    new_still[p] = turns
                else:
                    turns = self.still_turns.get(p, 0)
                    if turns:
                        new_still[p] = turns
                if was_attacked and d >= 2:
                    aa_turns = self.after_attack_turns.get(p, 0) + inc
                    new_after_attack[p] = aa_turns
                else:
                    aa_turns = self.after_attack_turns.get(p, 0)
                    if aa_turns:
                        new_after_attack[p] = aa_turns
                if new_still.get(p, 0) >= 3 or new_after_attack.get(p, 0) >= 2:
                    self._mark_stationary(c)

            if dt == 1 and self._is_confirmed_mobile(c):
                if p in self.awake_stats or did_act:
                    acted, awake, consec, idle = self.awake_stats.get(p, (0, 0, 0, 0))
                    if did_act:
                        acted += 1
                        awake += 1
                        consec += 1
                        idle = 0
                        new_awake[p] = (acted, awake, consec, idle)
                        if consec >= 3:
                            self._record_cadence(c, min(3, 1 + player_fast))
                    elif (obs.dlvl > 0 and not fled and key not in confused and key not in slept
                          and view.on_screen(p) and 1 <= d <= 12
                          and (d == 1 or _has_unobstructed_step(p, view, self.prev_creatures, view.creatures))):
                        awake += 1
                        consec = 0
                        idle += 1
                        new_awake[p] = (acted, awake, consec, idle)
                        if player_fast == 0:
                            if awake >= 2 and acted / awake <= 0.6:
                                self._mark_slow(c)
                        elif idle >= 1 + player_fast:
                            self._mark_slow(c)
                    else:
                        new_awake[p] = (acted, awake, consec, idle)
            elif p in self.awake_stats:
                new_awake[p] = self.awake_stats[p]

        if dt == 1:
            moved_dests = {p2 for _, _, p2, _ in moved_pairs}
            for p, c in view.creatures.items():
                if p not in stayed and p not in moved_dests:
                    d = _chebyshev(p, view.pos)
                    did_cast = any(spell_counts.get(n, 0) > 0 and _matches_name(c, n, kinds.get(n)) for n in spell_counts)
                    did_melee = d <= 1 and blow and attacker is not None and _matches_name(c, attacker, kinds.get(attacker))
                    if did_cast or did_melee:
                        new_awake[p] = (1, 1, 1, 0)
                        if did_melee:
                            new_attacked_at.add(p)

        self.still_turns = new_still
        self.attacked_at = new_attacked_at
        self.after_attack_turns = new_after_attack
        self.awake_stats = new_awake
        self.prev_dlvl = obs.dlvl
        self.prev_turn = obs.turn
        self.prev_pos = view.pos
        self.prev_creatures = dict(view.creatures)
