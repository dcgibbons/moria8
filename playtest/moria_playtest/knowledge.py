"""Game knowledge a player brings to the game (§6.5): creature names and levels.

Read from the generated creature tier data the build ships, never from game
memory. The brain uses it the way a player uses experience: to tell whether
"You see a …" names a creature or an item, and who is attacking.
"""

from __future__ import annotations

import json
import hashlib
import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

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
                 "atari8": ROOT / "platforms/atari8/main.s"}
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
CF_ATTACK_ONLY = 0x01   # cr_mflags: moves only to attack (tools/parse_creatures.py)
SPEED_FAST = 2          # cr_speed: 0 slow, 1 normal, 2 fast, 3 very fast (tools/parse_creatures.py)
SPEED_VERY_FAST = 3
SPEED_SLOW = 0
SPEED_NORMAL = 1
SPEED_MASK = 0x03         # cr_speed bits 3-5 hold random-move flags (MON-013)
CR_MAX_HP = 0x80         # cr_speed bit 7: fixed N*S HP (monster_spawn_one)
RANDOM_MASK = 0x38
ATK_TYPE_MASK = 0x7F      # cr_atk*_type bit 7 holds ADESC verb bit 0 (core/6502/monster_attack.s)
ATK_SIDES_MASK = 0x0F     # cr_atk*_sides bits 4-7 hold ADESC verb bits 1-4
ATK_BLANK = 99            # core/6502/monster.s: blank / repelled attack slot


def use_port(name: str) -> None:
    """Know the creatures of port ``name``'s build: the catalog's playable
    creatures and the town roster when it is built with the catalog, else
    the tiers."""
    global _catalog_dir
    policy = CATALOG_PORTS.get(name)
    catalog = CATALOG_DIR if (name == "cpm" or (policy and CATALOG_FLAG in policy.read_text())) else None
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
    return {name: (glyph, levels[name]) for name, glyph, _, _ in _creatures() if name in levels}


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
def _creatures() -> list[tuple[str, str, int, int]]:
    """(name, screen glyph, speed code, movement flags) for every shipped creature."""
    return [(name, screen_code_to_char(code), speed & SPEED_MASK, flags) for names, tables in _tiers()
            for name, code, speed, flags in zip(names, tables["display"], tables["speed"], tables["mflags"])]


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
def stationary_glyphs() -> frozenset[str]:
    """Screen glyphs whose every shipped creature never moves (jellies,
    molds, …): a player learns to walk around them rather than fight."""
    by_glyph: dict[str, list[bool]] = {}
    for _, glyph, _, flags in _creatures():
        by_glyph.setdefault(glyph, []).append(bool(flags & CF_ATTACK_ONLY))
    return frozenset(glyph for glyph, still in by_glyph.items() if all(still))


@lru_cache(maxsize=1)
def stationary_names() -> frozenset[str]:
    """Creature names that never move. Not every creature of a glyph: since
    Phase 5 (VMS parity) the Disenchanter Eye wanders 20% of the time while
    every other 'e' stays put."""
    still: dict[str, bool] = {}
    for name, _, _, flags in _creatures():
        still[name] = still.get(name, True) and bool(flags & CF_ATTACK_ONLY)
    return frozenset(name for name, s in still.items() if s)


@lru_cache(maxsize=1)
def glyphs_of() -> dict[str, frozenset[str]]:
    """Creature name -> the screen glyphs it is drawn with."""
    glyphs: dict[str, set[str]] = {}
    for name, glyph, _, _ in _creatures():
        glyphs.setdefault(name, set()).add(glyph)
    return {name: frozenset(g) for name, g in glyphs.items()}


@lru_cache(maxsize=1)
def creature_glyphs() -> frozenset[str]:
    """Every screen glyph some shipped creature uses: anything else on the
    map is an item or terrain (§14.3 round 20)."""
    return frozenset(glyph for _, glyph, _, _ in _creatures())


@lru_cache(maxsize=1)
def fast_creatures() -> frozenset[str]:
    """Creatures that move faster than the player: running from them on foot
    only gives them free hits (§14.3 round 14)."""
    return frozenset(name for name, _, speed, flags in _creatures()
                     if speed >= SPEED_FAST and not flags & CF_ATTACK_ONLY)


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


@lru_cache(maxsize=1)
def slow_glyphs() -> frozenset[str]:
    """Screen glyphs whose every shipped creature moves slower than the player
    (creeping coins, worm masses): one can simply walk away (M4 round 35)."""
    by_glyph: dict[str, list[bool]] = {}
    for _, glyph, speed, flags in _creatures():
        by_glyph.setdefault(glyph, []).append(speed == SPEED_SLOW and not flags & CF_ATTACK_ONLY)
    return frozenset(glyph for glyph, slow in by_glyph.items() if all(slow))


@lru_cache(maxsize=1)
def slow_names() -> frozenset[str]:
    """Creatures, by name, that move slower than the player: the messages
    name one in contact even where its glyph and level are shared with a
    faster one (a Large Brown Snake is slow, a Large White Snake is not)."""
    return frozenset(name for name, _, speed, flags in _creatures()
                     if speed == SPEED_SLOW and not flags & CF_ATTACK_ONLY)


@lru_cache(maxsize=1)
def slow_kinds() -> frozenset[tuple[str, int]]:
    """(screen glyph, creature level) whose every shipped creature moves
    slower than the player: by kind, as ``ranged_kinds`` (a White Worm mass
    is slow, a Giant Purple Worm is not)."""
    by_kind: dict[tuple[str, int], list[bool]] = {}
    for _, tables in _tiers():
        for code, level, speed, flags in zip(tables["display"], tables["level"], tables["speed"], tables["mflags"]):
            by_kind.setdefault((screen_code_to_char(code), level), []).append(
                speed & SPEED_MASK == SPEED_SLOW and not flags & CF_ATTACK_ONLY)
    return frozenset(kind for kind, slow in by_kind.items() if all(slow))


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


MOVES = {SPEED_SLOW: 0.5, SPEED_NORMAL: 1.0, SPEED_FAST: 2.0, SPEED_VERY_FAST: 3.0}   # a turn's moves by speed code (core/6502/monster_ai.s)


@lru_cache(maxsize=1)
def moves() -> dict[tuple[str, int], float]:
    """(screen glyph, creature level) -> moves (so rounds of attacks) a
    player turn, of the fastest shipped creature drawn that way at that
    level: a fast one acts twice (core/6502/monster_ai.s)."""
    out: dict[tuple[str, int], float] = {}
    for _, tables in _tiers():
        for code, level, speed in zip(tables["display"], tables["level"], tables["speed"]):
            key = (screen_code_to_char(code), level)
            out[key] = max(out.get(key, 0.0), MOVES.get(speed & SPEED_MASK, 1.0))
    return out


@lru_cache(maxsize=1)
def outpaced_glyphs() -> frozenset[str]:
    """Screen glyphs whose every shipped creature a walking player outpaces:
    slower than the player, or as fast but moving at random some of the time
    (MON-013: nagas 20%)."""
    by_glyph: dict[str, list[bool]] = {}
    for _, tables in _tiers():
        for code, speed, flags in zip(tables["display"], tables["speed"], tables["mflags"]):
            base = speed & SPEED_MASK
            by_glyph.setdefault(screen_code_to_char(code), []).append(
                not flags & CF_ATTACK_ONLY and (
                    base == SPEED_SLOW or (base == SPEED_NORMAL and bool(speed & RANDOM_MASK))))
    return frozenset(glyph for glyph, outpaced in by_glyph.items() if all(outpaced))


@lru_cache(maxsize=1)
def outpaced_names() -> frozenset[str]:
    """Creatures, by name, a walking player outpaces (``outpaced_glyphs`` for
    one the view names)."""
    out: dict[str, bool] = {}
    for names, tables in _tiers():
        for name, speed, flags in zip(names, tables["speed"], tables["mflags"]):
            base = speed & SPEED_MASK
            out[name] = out.get(name, True) and not flags & CF_ATTACK_ONLY and (
                base == SPEED_SLOW or (base == SPEED_NORMAL and bool(speed & RANDOM_MASK)))
    return frozenset(name for name, o in out.items() if o)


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


@lru_cache(maxsize=16)
def item_catalog(path: Path | None = None) -> dict[int, ItemKind]:
    """Every catalog ID, including distinct entries that share a display name."""
    spec = json.loads((path or ITEM_CATALOG_SPEC).read_text())
    return {item["id"]: ItemKind(item["id"], item["name"], ICAT_NAMES.get(item["cat"], ""),
                               item["dice"], item["sides"], item["weight"], item["missile_type"])
            for item in spec["items"]}


@lru_cache(maxsize=16)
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
    return re.compile(rf"[Tt]he ({alternatives}) (?:\w+ you\b|casts a spell|breathes)")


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
