"""Brain v1 (§6.6): deterministic, explainable, only what the current goals need.

Layers, first match wins: prompt (and store) -> retreat -> look -> throw -> fight -> eat
-> light -> resupply -> rest -> shop -> descend -> hunt -> explore -> search -> stair-scum. Every
decision records (layer, reason, key). The brain reads only the fair-play
``View``, the observation's mode, stage, status line, HP and depth, and the
player knowledge in ``knowledge`` (creature names).
"""

from __future__ import annotations

import collections
import math
import heapq
import re
from dataclasses import dataclass, field

from . import knowledge
from .magic import BLIND, BOOK_LEVELS, book_of, store_name, CHANT, CREATE_FOOD, ORB, PORTAL, SANCTUARY, FIRST_BOOK, PRAYER_BOOKS, CURE_LIGHT, CURE_MEDIUM, CURE_SERIOUS, CURE_CRITICAL, HEAL, DETECT_DOORS, HEALS, REMOVE_FEAR, Magic
from .magic import DETECT_EVIL, DETECT_MONSTERS, RESIST_HEAT_COLD, MAGIC_MISSILE, PHASE_DOOR, FIND_TRAPS, CURE_POISON, TELEPORT_SELF, MAGE_ATTACKS, MAGE_BOOKS, books_for
from .magic import FIRE_BOLT, FIRE_BALL, FROST_BOLT, FROST_BALL, LIGHTNING_BOLT
from .magic import BLESS, PRIEST_FIND_TRAPS, SLOW_POISON, NEUTRALIZE_POISON, EARTHQUAKE, LIGHT_SPELLS, DISPEL_EVIL, HOLY_WORD
from .magic import AIMED, AT_CREATURES, ON_ITEM, CASTER_BOOK_LEVELS, MAGE_BOOK_PREFIX
from .game import ITEM_PROMPT, KEY_RUNSTOP, KEY_SPACE, Game, Mode, Observation, message_text
from .goals import CLASSES, RACE_KEYS, Goal
from .view import (DIRS, WALL, TYPE_DOOR_CLOSED, TYPE_DOOR_OPEN, TYPE_RUBBLE, TYPE_STAIRS_DN, TYPE_STAIRS_UP, TYPE_TRAP, UNKNOWN, WALKABLE_TYPES,
                   Creature, Pos, View, sealed_search_spots)

KEY_BASH = 0x02          # CTRL+B
KEY_REST = ord("5")      # rest one turn (waiting for a first strike)
KEY_AUTOREST = 0x12      # CTRL+R: rest until recovered or disturbed (TRN-007); heals at
                         # the doubled VMS resting rate (TRN-009)
KEY_EAT = 0xC5           # SHIFT+E
KEY_SEARCH = ord("S")
KEY_AIM = ord("A")       # CMD_AIM: "Aim which wand (a-v)?", then a direction
KEY_USE = ord("Z")       # CMD_USE: "Use which staff (a-v)?"
KEY_SEARCH_MODE = ord("#")   # CMD_SEARCH_MODE: toggles, no game turn
SEARCH_MODE_EVERY = 20       # steps between tries to turn search mode on
KEY_LOOK = ord("X")      # look along a direction; takes no game turn
KEY_WEAR = ord("W")
KEY_EXCHANGE = 0xD8      # SHIFT+X: swap EQUIP_WEAPON and EQUIP_SECONDARY (CMD_EXCHANGE)
KEY_TAKEOFF = ord("T")   # CMD_TAKEOFF ('t'): "Take off which item (a-h)?", '?' lists the equipment
KEY_REFUEL = 0xD2        # SHIFT+R
KEY_THROW = 0xD4         # SHIFT+T
KEY_FIRE = 0xC6          # SHIFT+F: the wielded launcher at the first matching ammunition
KEY_DISARM = 0xC4        # SHIFT+D
KEY_PICKUP = ord("G")
KEY_DROP = ord("D")
KEY_TUNNEL = ord("+")     # CMD_TUNNEL: then a direction (core/6502/tunnel.s)
# What the bot uses (the pack list names a stack without a plural): the rest
# is junk once the pack fills (worn-out gear, burnt-out torches).
# Something Recharge can work on, the cheapest first (Magic Shop, VMS prices):
# Mages and Rangers cast Recharge Item I 156,000 times with nothing to
# recharge, so M7 criterion 2 never saw it work (C128, 2026-11-04).
RECHARGEABLE = ("Wand of Light", "Staff of Light")   # the Staff of Detect Monsters left the catalog (b268b63)
# Wands and staffs (maintainer, 2026-11-04: "this is a big gap"): Mages out of
# mana, out of Phase Door and in melee were the late deaths of the day. Damage
# by the game's numbers, VMS's (wands.inc: bolts 3d8, 4d8, 6d8; balls 24, 32,
# 40, 48; Drain Life 50; core/6502/scroll_effects_p3.s, core/6502/item_actions_overlay.s).
# The Umoria figures FEATURE_MAP quotes (72, 48, 6d8) overrated them until
# 2026-11-11.
ATTACK_WANDS = {"Wand of Drain Life": 50.0, "Wand of Fire Balls": 49.0, "Wand of Acid Balls": 40.0,
                "Wand of Cold Balls": 33.0, "Wand of Fire Bolts": 27.0, "Wand of Lightning Balls": 24.0,
                "Wand of Frost": 18.0, "Wand of Lightning": 13.5, "Wand of Stinking Cloud": 12.0,
                "Wand of Magic Missile": 7.5}
BALL_WANDS = frozenset({"Wand of Fire Balls", "Wand of Cold Balls", "Wand of Acid Balls",
                        "Wand of Lightning Balls", "Wand of Stinking Cloud"})   # radius 2
DRAIN_WAND = "Wand of Drain Life"   # nothing to the undead (VMS drain_life)
KEEP_ATTACK_WANDS = 4    # attack wands kept, the strongest kinds (and bought, wands_wanted)
BREEDER_MANA = 0.5       # share of a caster's mana an attack spell at a breeder leaves, for the escape
BALL_BREEDERS = 3        # breeders within a ball's radius of the target that are worth a ball's charge
TELEPORT_STAFF = "Staff of Teleportation"   # a long jump: outruns what Phase Door does not
TELEPORT_CHARGES_RICH = 8   # its charges kept once rich: a level-35 Priest with none read Phase Door
                            # four times at an Ancient Blue Dragon that kept finding it (2026-11-07)
TELEPORT_AWAY = "Wand of Teleport Away"     # sends the creature beside away
SPEED_STAFF = "Staff of Speed"              # randint(30) + 15 turns hasted: twice the blows and steps
DISPEL_STAFF = "Staff of Dispel Evil"       # up to 60 to every evil creature in view
SLOW_WAND = "Wand of Slow Monster"          # one speed step off the creature it hits
FIGHT_DEVICES = (SPEED_STAFF, DISPEL_STAFF, SLOW_WAND)
# Found, not bought (the item audit, maintainer, 2026-11-18), as a player uses
# them: Confuse Monster once at each strong creature in line, Sleep Monster at
# one while hurt (to get away), the area staffs at two strong at once, the
# Staff of Destruction only surrounded and bleeding with no other escape.
CONFUSE_WAND = "Wand of Confuse Monster"
SLEEP_WAND = "Wand of Sleep Monster"
SLEEP_STAFF, SLOW_STAFF = "Staff of Sleep Monsters", "Staff of Slow Monsters"
DESTRUCTION_STAFF = "Staff of Destruction"
AREA_STAFF_STEPS = 10    # steps between uses of an area staff
# Healing and curing staffs when the potions are gone; the scouting staffs
# once a level, Door/Stair Location while no staircase is known; Detect
# Invisible after an unseen attack; Stone-to-Mud to dig out; the trap wands
# on a trap in the way.
CURE_STAFF, CURING_STAFF = "Staff of Cure Light Wounds", "Staff of Curing"
DETECT_INVIS_STAFF = "Staff of Detect Invisible"
SCOUT_STAFFS = ("Staff of Trap Location", "Staff of Detect Evil", "Staff of Treasure Location",
                "Staff of Object Location")
STAIRS_STAFF = "Staff of Door/Stair Location"
STONE_TO_MUD = "Wand of Stone-to-Mud"
DISARM_WANDS = ("Wand of Disarming", "Wand of Trap/Door Destruction")
FOUND_DEVICES = (CONFUSE_WAND, SLEEP_WAND, SLEEP_STAFF, SLOW_STAFF, DESTRUCTION_STAFF, CURE_STAFF, CURING_STAFF,
                 DETECT_INVIS_STAFF, *SCOUT_STAFFS, STAIRS_STAFF, STONE_TO_MUD, *DISARM_WANDS)
RECHARGE_SCROLL = "Scroll of Recharging"    # recharge(60): charges back on an empty wand or staff
RECHARGE_RESERVE = 2                        # carried while any fighting wand or staff is
WAND_BUYS = tuple(sorted(ATTACK_WANDS, key=ATTACK_WANDS.get, reverse=True))   # the best first, as the gold allows
WAND_GOLD = 600          # gold beyond the gear reserve for a Magic Shop trip for a wand or staff
# Unidentified items by their flavours (core/6502/item_identification.s): "Blue
# Potion", "White Scroll" or "Scroll of Lumen", "Iron Wand", "Birch Staff".
# Tried when safe or identified (maintainer, 2026-11-04: identify spells and
# scrolls, and found potions and scrolls, were never used).
UNKNOWN_SCROLL_WORDS = frozenset({"Lumen", "Veritas", "Dura", "Libera", "Acuta", "Ferox", "Tutela"})
# The game refusing an item for the pack: no slot, or VMS's weight limit
# (2026-11-13). Either way something not needed is dropped; over the weight
# limit a surplus stack too (Brain.drop_prompt).
TOO_HEAVY = "You can't carry that much weight."
PACK_REFUSALS = ("Your pack is full.", TOO_HEAVY)
PICKED_ITEM = re.compile(r"You picked up (?:an? )?(.+?)\.(?: |$)")
THIS_IS = re.compile(r"This is (?:an? )?(.+?)\.(?: |$)")
CASTER_REST_MANA = 0.25  # below this share of mana a caster rests even with a creature lately close
DARK_HOPS = 10           # down-and-back hops a lightless character tries for a lit way up
# What else is worth picking up: what the bot drinks, reads or aims. Not every
# kept kind: spare torches (a slot each by fuel), lanterns and other classes'
# books filled packs until the stores refused even food (2026-11-05: refusals
# 1 per 100,000 steps before, hundreds after).
PICKUPS = ("Potion of Cure", "Potion of Healing", "Potion of Neutralize", "Potion of Resist Heat", "Potion of Resist Cold",
           "Potion of Heroism", "Scroll of Phase Door", "Scroll of Teleportation",
           "Scroll of Word of Rec", "Scroll of Identify",
           "Wand of Fire Balls", "Wand of Cold Balls", "Wand of Frost", "Wand of Lightning",
           "Wand of Stinking Cloud", "Wand of Teleport Away", "Staff of Teleportation")
CARRY_TIMES = 2          # a found supply is picked up until twice its reserve is carried ...
CARRY_LEAST = 5          # ... and at least this many (Brain.carried_enough)
# The weight limit (core/6502/inv_add.s, VMS inven_check_weight): STR x 130 plus
# the body weight, at most 3000, in tenths of a pound, pack and equipment.
# Since the review build (57c0e67) counted the weight on loading, refusals
# rose from 3-7 to 54 per 100,000 Balrog steps, and 15 of 23 Balrog deaths
# were starvation (C64 Balrog, 2026-11-19).
WEIGHT_PER_STR = 130
WEIGHT_CAP = 3000
WEIGHT_HEADROOM = 100    # kept free in town for food, potions and Word of Recall (10 lb)
# A trip's food before the rest of the weight: a natural STR 3 Gnome Mage's
# 390 tenths held a Steel Helm, four spare torches and ten Cure Serious
# Wounds, the headroom left room for two rations, and it climbed to town
# about 290 times a run, never below DL2, dying to DL1 mice three times at
# clvl 18 (C64 Balrog, 2026-11-23). Food's share of the headroom is at most
# a tenth of the limit; under FOOD_TRIP rations' room, the heaviest worn
# piece but the body armour goes (take_off_for_food) and nothing but food
# is picked up into that room.
FOOD_TRIP = 4
FOOD_HEADROOM_SHARE = 10
# A Potion of Restore Strength carried against strength darts, drunk where
# the drain happens: a drained STR lowered the limit under what was worn,
# the stores refused even the potion that would lift it, and a clvl 29
# Halfling Rogue starved with 1.1M gold (C64 Balrog, 2026-11-19). Two once
# drained; from RESTORE_STR_LEVEL, where the gold no longer buys the first
# weapon and armour.
RESTORE_STR = "Potion of Restore Strength"
RESTORE_STR_RESERVE = 1
RESTORE_STR_DRAINED = 2
RESTORE_STR_LEVEL = 10   # a clvl 14 Elf Mage was drained from DL1 on (2026-11-19)
# The worn pieces taken off, heaviest first, when food is refused, the
# character is Weak, Faint or out of food, and nothing in the pack can go;
# never the body armour or the weapon. The stores sell them again.
SHED_SLOTS = ("ICAT_SHIELD", "ICAT_HELM", "ICAT_BOOTS", "ICAT_GLOVES", "ICAT_CLOAK")
# Bought into that room; everything else only while it stays free.
ESSENTIAL_BUYS = ("Ration of Food", "Slime Mold", "Piece of Elvish Waybread", "Scroll of Word of Rec",
                  "Potion of Cure", "Potion of Healing", "Potion of Restore", "Wooden Torch", "Flask of Oil")
TRY_HP = 0.9             # unknown potions and scrolls are tried at this share of max HP or more
IDENTIFY = "Identify"    # the Mage and Ranger spell (Magick I; magic.ON_ITEM)
IDENTIFY_SCROLL = "Scroll of Identify"
REMOVE_CURSE_SCROLL = "Scroll of Remove Curse"


CPM_WEIGHT_TAIL = re.compile(r"\s+\d+\.\d+\s+lb\s*$")


def strip_article(name: str) -> str:
    """Remove a leading indefinite article ("a "/"an ") and trailing CP/M weight."""
    return re.sub(r"^an? ", "", CPM_WEIGHT_TAIL.sub("", name.strip())).strip()


def item_weight(name: str) -> int:
    """One item's weight in tenths of a pound, from the shipped item tables
    (the manual's weights, as a player knows them): the name before its
    ego, plusses and AC ("Mace (Defender) (+3,+3)", "Chain Mail [32,+4]"),
    which the tables may also hold without its class ("Cure Light Wounds"
    where the pack shows "Potion of Cure Light Wounds"); 0 for a name they
    do not hold (an unknown flavour)."""
    kinds = knowledge.item_kinds()
    base = re.split(r" \(| \[", strip_article(name))[0].strip()
    kind = kinds.get(base) or kinds.get(base.split(" of ", 1)[-1])
    return kind.weight if kind is not None else 0


def base_name(name: str) -> str:
    """An item's name before its ego, plusses or AC, however the list shows them."""
    return re.split(r" \(| \[| ·", strip_article(name))[0].strip()


def stack_weight(name: str, count: int) -> int:
    """A carried stack's weight in tenths of a pound (``item_weight``)."""
    return count * item_weight(name)


def unknown_kind(name: str) -> str | None:
    """"potion", "scroll", "wand", "staff" or "ring" for an unidentified flavour name, else None."""
    name = CPM_WEIGHT_TAIL.sub("", name.strip())
    name = re.sub(r"^(?:an? |\d+ )", "", name).strip()
    if name.endswith(" Potion"):
        return "potion"
    if name.endswith(" Scroll") or (name.startswith("Scroll of ") and name[len("Scroll of "):] in UNKNOWN_SCROLL_WORDS):
        return "scroll"
    for kind, suffix in (("wand", " Wand"), ("staff", " Staff"), ("ring", " Ring")):
        if name.endswith(suffix):
            return kind
    return None
CHARGES = re.compile(r"\((\d+) charges?\)")
RECHARGED = re.compile(r"The ((?:Wand|Staff) of [A-Za-z' -]+?) glows briefly\.")   # core/6502/player_magic_execute_overlay.s
# Any label after the name: "(5 charges)", or "(magik)" on one sensed but not
# identified, which the stricter form missed, so found duplicates were picked
# up again and again (2026-11-05: four Wands of Cold Balls).
PICKED_WAND = re.compile(r"You picked up (?:an? )?((?:Wand|Staff) of [A-Za-z' -]+?)(?: \((?:(\d+) charges?|[^)]*)\))?\.")
RECHARGE_SPELLS = ("Recharge Item I", "Recharge Item II")
RECHARGEABLE_GOLD = 300  # the dearest of them with the shop's markup
# The potions bought for the deep levels are kept too: a clvl 39 Warrior
# dropped Potions of Resist Cold as junk four times on DL37 and died to an
# Ancient White Dragon's frost (C64 Balrog, 2026-11-13).
KEEP_PREFIXES = ("Ration", "Slime Mold", "Flask of Oil", "Wooden Torch", "Brass Lantern", "Potion of Cure", "Potion of Neutralize",
                 "Potion of Healing", "Potion of Resist Heat", "Potion of Resist Cold", "Potion of Heroism",
                 "Scroll of Word of Rec", "Scroll of Phase Door", "Scroll of Teleportation", "Scroll of Magic Mapping", "Holy Book", "Spellbook",
                 # The full item list (708f3df): kept when found, as a player keeps them
                 "Potion of Super Heroism", "Potion of Invulnerability", "Scroll of Protect from Evil",
                 "Potion of Restore", "Mushroom of Restor")
DROP_RETRY = 500         # steps before looking for junk again after finding none
KEY_RETURN = 0x0D
LOOK_RESULT = re.compile(r"You see (?:an? |\d+ )(.+?)(?:\.|\s*\||\s*-more-|\s*$)")   # or cut at the line's end
SLAIN = re.compile(r"You have slain the (.+?)\.")
HIT_NEWS = re.compile(r"hits|misses|slain|fails|dies|destroyed|resists|unaffected|unharmed|immune|shrugs")
CASTS_A_SPELL = re.compile(r"[Tt]he (.+?) (?:casts a spell|frightens you)")
# The creature whose blow came with a drain ("the Grave Wight touches you.").
DRAIN_BLOW = re.compile(r"[Tt]he (.+?) (?:touches|claws|bites|hits|gazes at|wails at|stings|crushes) you")
NAMED_ACT = re.compile(r"[Tt]he (.+?) (?:casts a|frightens|confuses|blinds|summons|breathes)")   # cut at 40 columns too
AVOID_GLYPHS = {"e"}     # Floating Eye: paralysing gaze when meleed
RETREAT_HP = 0.60
RETREAT_RANGE = 12       # farthest staircase worth running for; beyond, fight (round 28)
TRAP_HP = 0.50           # below this share of HP a known trap is impassable (round 20)
BUMP_STEPS = 10          # steps a tile stays blocked after a move into it went nowhere
UNSEEN_FOE_STEPS = 4     # steps an invisible creature found by a blow is struck at where it was
# A blow at nothing seen: "You hit the Clear Icky-Thing (1/2)."
UNSEEN_BLOW = re.compile(r"You (?:hit|miss) the ([A-Z][\w' -]*?)(?: \(|[.!])")
LOOP_BLOCK_DOUBLINGS = 10   # an oscillation's tile, blocked again, twice as long each time: up to 10,240 steps
UNSEEN_STEPS = 20        # steps an attack from something unseen keeps the bot from resting (M4)
OSCILLATION_STEPS = 6    # command stops alternating between two squares before one is blocked (M4)
LOOP_WINDOW = 100        # moves kept to catch a longer circuit (M6, enlarged for room/corridor laps) ...
LOOP_VISITS = 4          # ... a square entered this often within them ...
LOOP_SQUARES = 24        # ... while they cover no more than this many squares is a loop
CASTER_MEMORY = 100      # steps a caster seen or heard on the level still counts (M5f)
CASTER_BURSTS = 2        # its biggest spells in a row that must not be able to kill (M5f round 8)
NEAR_STEPS = 5           # steps a creature seen within 2 squares keeps the bot from resting (M4)
STILL_LAYERS = ("fallback", "rest", "search", "hunt", "stair-scum")   # layers that may stand still
STRONG_HP_BASE, STRONG_HP_PER_LEVEL = 20, 4   # more average HP than base + this x character level: too strong
STRONG_AC_BASE, STRONG_AC_PER_LEVEL = 20, 3   # ... or more AC than base + this x character level
DETECT_EVERY = 2000      # steps between Detect Doors/Stairs prayers on one level (M5b)
BREEDERS_LEAVE = 3       # breeding creatures in view at which the level is left (M5b)
SWARM_RECALL = 4         # fast breeders in view at which Word of Recall is read at once
EAT_CLEAR = 5            # a creature this close puts off a meal while only Hungry (M5a)
COINS_ODDS = 0.5         # fight odds under which Creeping Coins are fought, not walked away from (M5a)
FIGHT_ODDS = 0.6         # ... or more than this share of the turns it needs to kill the character: at
                         # 1.0 a fight is a coin flip (M5a round 7; 1.0 until round 6)
# Melee skill: class base and per level (core/6502/tables.s class_properties BTH,
# class_level_adj BTH) plus the race's (race_properties BTH).
CLASS_BTH = {"warrior": (70, 4), "mage": (34, 2), "priest": (48, 2), "rogue": (60, 3), "ranger": (56, 3),
             "paladin": (68, 3)}
RACE_BTH = {"human": 0, "half-elf": -1, "elf": -5, "halfling": -10, "gnome": -8, "dwarf": 15, "half-orc": 12,
            "half-troll": 20}
CLASS_BTHB = {"warrior": (55, 4), "mage": (20, 2), "priest": (35, 2), "rogue": (66, 4), "ranger": (72, 4),
              "paladin": (40, 3)}   # missile skill and its gain a level (core/6502/tables.s class_properties)
RACE_BTHB = {"human": 0, "half-elf": 5, "elf": 15, "halfling": 20, "gnome": 12, "dwarf": 0, "half-orc": -5,
             "half-troll": -10}
REFERENCE_AC = 20        # creature armour weapons are compared at (DL1-5 creatures: AC 10-30)
TOUGH_LOSS = 0.5         # HP share lost to one kind of creature, still alive, that marks it tough
TOUGH_LEVELS = 3         # character levels until a tough kind is worth fighting again
CROWD_RANGE, CROWD_COUNT = 3, 2   # this many creatures this close to a staircase: take it (M4 round 88)
CLEAR_WAY_CALM = 6       # no other creature this close before going to kill a blocker (M4 round 78)
CLEAR_HOLD = 100         # steps a chosen blocker is waited for while something moves near it
CLEAR_SKIP = 1000        # ... then it is not chosen again for this long
CLEAR_APPROACHES = 100   # approaches to one paralysing blocker before it too is skipped: a clvl 19 Gnome
                         # Mage walked up to a DL1 Floating Eye and back out of its reach 622 times in
                         # 3,000 steps and starved there, twice (C64 Balrog, 2026-11-23)
STILL_STEPS = 20         # steps a creature stays on one square before it counts as not coming (asleep)
SLOW_MEMORY = 30         # steps a slow creature out of sight still counts as a hazard (M4 round 47)
PARALYZER_MEMORY = 60    # steps a paralyser out of sight still counts as a hazard (keeps Phase Door from walking straight back beside it)
SLOW_AVOID = 300         # ... and is avoided as if seen, unless the player stands beside its empty tile
FIRST_STRIKE_WAITS = 2   # turns to wait for an approaching creature to step into contact
ATTACK_WORDS = ("hits you", "misses you", "bites you", "touches you", "casts")
TRAP_HIT_MESSAGES = ("An arrow hits you!", "A dart hits you!", "A blade hits you!", "Acid hits you!")
HUNT_HP = 0.80
COIN_GLYPH = "$"         # Creeping Coins: slow, poison touch, drop their gold when killed (MON-014)
COLLECT_STEPS = 12       # farthest gold or food in view worth walking to (MON-014 drops)
COLLECT_WALKS = 3 * COLLECT_STEPS   # walk decisions toward one item before giving it up
OPEN_TRIES, BASH_TRIES = 3, 8
DISARM_TRIES = 3         # disarm attempts on a known trap in the way, then walk over it
# Chests (core/6502/chest.s, docs/CHEST_DESIGN.md): searched, a found trap
# disarmed, the lock picked; an explosion is 5d8 (40 at most), so only with
# CHEST_HP to spare and CHEST_HP_SHARE of full health.
CHEST_SEARCHES = 2       # searches beside a chest for a hidden trap before opening it
CHEST_DISARM_TRIES = 6   # tries at a found trap; then the chest is left, as a careful player does
CHEST_OPEN_TRIES = 8     # tries at its lock
CHEST_HP, CHEST_HP_SHARE = 45, 0.6
CHEST_STEPS = 2 * 12     # farthest chest in view worth walking to (COLLECT_STEPS twice)
SEARCHES_PER_SPOT = 6
SEALED_DIG_AFTER = 1500  # steps sealed in, searching, before tunnelling out
DIG_COST = {0xD: 60, 0xC: 150}   # path cost of a quartz vein and a magma one (core/6502/tunnel.s: quartz gives way more easily)
DIG_TRIES = 600          # tunnel turns at one square before it counts as too hard
EARTHQUAKE_TRIES = 8     # Earthquake prayers per level to break out after digging fails
EARTHQUAKE_RETRY = 40    # steps between Earthquake tries so grope/search can probe the breakout
SEALED_SEARCHES = 25     # per spot when no exit is reachable: each search only
                         # sometimes finds an adjacent secret door (§14.3 round 7)
SEARCH_BUDGET = 120      # search actions per level before giving up on secret doors
STALL_STEPS = 300        # steps without new map knowledge or XP before stair-scumming
# Deep and strong, the bot hunts instead of mapping (C64 Balrog, 2026-11-19:
# at clvl 29+ exploring took 54% of the steps and secret-door searching 13%,
# fighting ~5%, and the best checkpoint went from clvl 33 to 34 in 16 hours):
# from HUNT_CLVL on HUNT_DLVL and below, no secret doors unless sealed in, and
# a level with no kill and nothing worth hunting for HUNT_QUIET_STEPS is left.
HUNT_CLVL = 25
HUNT_DLVL = 20
HUNT_QUIET_STEPS = 500    # (1500 until 2026-11-24: a clvl 39 Mage on DL39 spent 37% exploring, 10% walking to stairs, 1.3% hunting)
HUNT_MARK_STEPS = 200     # steps a creature worth hunting, seen or detected, is walked after once out of view
GENERAL_STORE = 0        # store index (entrance "1")
ARMOURY = 1              # store index (entrance "2")
WEAPONSMITH = 2          # store index (entrance "3")
GEAR_RESERVE = 200       # gold kept back from armour and weapons: the next trip's food and potions
GEAR_RESERVE_EARLY = 40  # ... below EARLY_LEVELS: a weapon beats a reserve at level 1 (M5b)
WEAPON_GOLD_EARLY = 110  # kept from armour while the starting Dagger is wielded: a War Hammer or Broad
                         # Sword after markup (60, a Mace, until M5b round 42: the Weaponsmith's random
                         # stock rarely had one that cheap, and 63 of 80 runs kept the Dagger)
EARLY_LEVELS = 5
EARLY_CURES = 2          # Cure Light Wounds an early character carries before food past its reserve (early_cures)
BOOK_GOLD = {"Words of Wisdom": 110, "Chants and Blessings": 330, "Exorcism": 880,   # base price + 10% (M5b)
             "Magick I": 110, "Magick II": 440, "The Mages Guide to Power": 880}       # (M5f)
GEAR_TRIP_GOLD = 1000    # gold at which a town trip to spend it on armour and weapons is worth it (M5a)
GEAR_TRIP_WAIT = 5000    # steps after a town visit before gold alone is reason for another (M5a)
STARTING_FOOD = 5        # rations in the starting kit (VMS player_init, Umoria class_base_provisions;
STARTING_TORCHES = 4     # ... 1 each until the 2026-10-25 kit fix), and torches beyond the lit one
STARTING_WEAPON = ("Dagger", 0)               # core/6502/game_loop.s starting equipment: (name, to-dam)
# Launchers (core/6502/ranged_fire.s, MON-018): ammunition, damage multiplier and
# range; the ammunition's dice average (core/6502/item_tables.s: 1d5, 1d4, 1d2).
LAUNCHERS = {"Heavy Crossbow": ("Bolt", 4, 35), "Composite Bow": ("Arrow", 4, 35), "Long Bow": ("Arrow", 3, 30),
             "Light Crossbow": ("Bolt", 3, 25), "Short Bow": ("Arrow", 2, 25), "Sling": ("Rock", 2, 20)}
AMMO_AVERAGE = {"Bolt": 3.0, "Arrow": 2.5, "Rock": 1.5, "Iron Shot": 2.0}
# A launcher's ammunition by name: the Sling throws Iron Shot (1d3, the
# better) and Rocks (1d2); the item audit found Iron Shot never taken
# (maintainer, 2026-11-18). LAUNCHERS names the one its damage is reckoned by.
AMMO_KINDS = {"Rock": ("Iron Shot", "Rock")}
AMMO_RESERVE = 20        # shots carried
AMMO_STACKS = 2          # stacks of the launcher's ammunition kept on a full pack, the fullest
AMMO_MAX_GOLD = 10       # most paid a shot: a Human Warrior paid 407 of 473 starting gold for a
                         # Sling and two Rock (+1,+1), then had none for potions (C128, 2026-11-04)
FIRE_RANGE = 8           # farthest in-line creature fired at
LAUNCHER_KEEP = 20       # gold kept back from the first launcher (later ones: the gear reserve)
# Per-class starting AC worn per armour slot (VMS player_init: starting_kit_cold.s).
STARTING_ARMOUR: dict[str, dict[str, int]] = {
    "warrior": {"ICAT_ARMOR": 4, "ICAT_CLOAK": 1},
    "rogue": {"ICAT_ARMOR": 4},
    "mage": {"ICAT_CLOAK": 1},
    "priest": {"ICAT_CLOAK": 1},
    "ranger": {"ICAT_CLOAK": 1},
    "paladin": {"ICAT_CLOAK": 1},
}
ARMOUR_SLOTS = ("ICAT_ARMOR", "ICAT_SHIELD", "ICAT_HELM", "ICAT_GLOVES", "ICAT_BOOTS", "ICAT_CLOAK")
STAT = re.compile(r"\b(ST|DX):\s*(\d+)(?:/(\d+|\*\*))?")
STATS = re.compile(r"\b(ST|IN|WI|DX|CO|CH):\s*(\d+)(?:/(\d+|\*\*))?")   # all six, for drain


def str_code(base: str, extra: str) -> int:
    """A status-line stat as the game keeps it, 3-118: 18/xx is 18 + xx, and
    "18/00" is 18/100 (core/6502/stat_display.s), the weight limit's STR."""
    if not extra:
        return int(base)
    return 118 if extra in ("**", "00") else 18 + int(extra)


STAT_ORDER = ("ST", "IN", "WI", "DX", "CO", "CH")


def raw_stat_value(raw: int) -> int:
    """A memory stat byte (3..118, where 18/xx is 18 + xx) on stat_value's 3..28 scale."""
    return raw if raw <= 18 else 18 + (raw - 18) // 10


def stat_value(base: str, extra: str) -> int:
    """A status-line stat as 18 + xx/10 for 18/xx. The game prints 18/100 as
    "18/00" (core/6502/stat_display.s), which read as a bare 18 until 2026-11-07."""
    if extra in ("**", "00"):
        return 28
    return int(base) + (int(extra) // 10 if extra else 0)


def umoria_stat(val: int) -> int:
    """Convert stat_value's 3..28 scale back to Umoria's 3..118 scale for combat_calc_blows."""
    return val if val <= 18 else 18 + (val - 18) * 10
# The equipment list ('E'): a worn armour slot, its name and [AC,+to-AC]
# (wrapped onto the next line on 40 columns; padded to col 15 + trailing lb on 80-col CP/M).
EQUIP_LINE = re.compile(
    r"^\s*[a-z]\) (Body Armor|Body|Shield|Head|Helm|Hands|Gloves|Feet|Boots|Cloak)\s*:\s+(?:an? )?(.+?)(?:\s+\d+\.\d+\s+lb)?\s*$"
)
# Every slot of the equipment list, for the weight carried: worn items count
# toward the limit as the pack does (core/6502/inv_add.s inven_weight).
WORN_LINE = re.compile(
    r"^\s*(?:[a-z]\) )?(?:Weapon|Wielding|Body Armor|Body|Shield|Head|Helm|Hands|Gloves|Feet|Boots|Light|Ring L|Ring R|Ring|Amulet|Cloak|Secondary|Second)\s*:"
    r"\s+(?:an? )?(.+?)(?:\s+\d+\.\d+\s+lb)?\s*$"
)
EQUIP_SLOTS = {
    "Body": "ICAT_ARMOR", "Body Armor": "ICAT_ARMOR",
    "Shield": "ICAT_SHIELD",
    "Head": "ICAT_HELM", "Helm": "ICAT_HELM",
    "Hands": "ICAT_GLOVES", "Gloves": "ICAT_GLOVES",
    "Feet": "ICAT_BOOTS", "Boots": "ICAT_BOOTS",
    "Cloak": "ICAT_CLOAK",
}
# A ring or amulet (Magic Shop, Black Market), worn or for sale: its name and
# the bonus shown, "[+5]" for Protection, "(+2)" for Strength and Wisdom,
# "(+3,+4)" / "(+0,+6)" / "(+6,+0)" for Slaying / Increase Damage / To-Hit,
# "[-8] (-3)" for WOE; Speed, the Magi and the resists may show none.
# " (magik)" after a sensed jewel not yet identified (itemdesc_put_sensed_suffix):
# read as part of the kind it valued the Amulet of the Magi at 0, a clvl 40
# Priest bought an Amulet of Resist Acid over it, dropped it as junk and met the
# Balrog without Free Action (C64 Balrog, 2026-11-12).
JEWEL_NAME = re.compile(
    r"^((Ring|Amulet) of (.+?))(?: [\[(]([+-]\d+)(?:,\s*([+-]\d+))?[\])])?(?: \(([+-]\d+)\))?(?: \(magik\))?\s*$"
)
# The equipment list's ring and amulet rows, worn ("h) Ring: ...") or not
# ("    Ring:   (none)"): both ring hands, the right first (VMS moria.inc:528).
JEWEL_LINE = re.compile(
    r"^\s*(?:[a-z]\) )?(Ring L|Ring R|Ring|Amulet)\s*:\s+(?:an? )?(.+?)(?:\s+\d+\.\d+\s+lb)?\s*$"
)
FLAG_RINGS = ("Resist Fire", "Resist Cold", "See Invisible")   # one flag each (player.s pf_bit_table): a second does nothing; Speed adds (MON-026)
# The rings and the amulet that resist an element (player.s pf_bit_table and
# pf_lordly_table, MON-029); the Lordly rings add LORDLY_AC besides, which a
# twin still adds.
JEWEL_ELEMENTS = {"Resist Fire": "fire", "Resist Cold": "frost", "Resist Acid": "acid",
                  "Lordly Protection (Fire)": "fire", "Lordly Protection (Cold)": "frost",
                  "Lordly Protection (Acid)": "acid"}
LORDLY_AC = 5
JEWEL_GOLD = 20000       # gold beyond the reserve before rings and amulets are shopped for
MELEE_KLASSES = ("warrior", "paladin", "rogue", "ranger")
# Ego weapons (core/6502/ego_items.s): the name's suffix, and what it is worth on
# the dice: a slay by how much of the deep dungeon it applies to (evil is
# most of it, dragons among them), Flame's 2d4 a blow, Defender's +5 AC as
# a couple of points a blow. Named "Dagger (Defender)", they were looked up
# whole, scored 0 and never bought (2026-11-07).
EGO_WEAPON = re.compile(r"^(.+?) \((Holy Avenger|Defender|Slay Animal|Slay Evil|Slay Undead|Slay Dragon|Flame|Frost)\)$")
EGO_FACTOR = {"Holy Avenger": 1.6, "Slay Evil": 1.5, "Slay Dragon": 1.4, "Slay Undead": 1.15, "Slay Animal": 1.15}
EGO_FLAT = {"Flame": 5.0, "Frost": 5.0, "Defender": 2.0}
ARMOUR_HITS_TRIP = 5     # "is damaged!" messages (to-AC -1 each) that are a reason to go and replace armour
RESTORE_GOLD = 400
RESTORE_UNSEEN = 15      # a character first seen at this level or higher may be drained already: drink one
RECALL_WAIT_MAX = 3000   # longest wait before another town trip for Word of Recall
ENCHANT_ARMOR = "Scroll of Enchant Armor"   # Alchemist; +1 to-AC on a worn piece (VMS enchant() odds)
ENCHANT_GOLD = 20000     # gold beyond the reserve before scrolls of it are bought
ENCHANT_PER_VISIT = 8    # scrolls bought (and read in town) a visit
ENCHANT_PER_VISIT_RICH = 24   # ... once rich (MARKET_GEAR_GOLD): the stores' stock is the limit
ENCHANT_AC_PER_LEVEL = 2 # AC below this times the character level is worth enchanting
ENCHANT_WEAPON = "Scroll of Enchant Weapon"   # Alchemist; +1 to-hit and/or to-dam on the weapon wielded
ENCHANT_WEAPON_MAX = 10  # to-dam the scrolls are bought for up to (VMS enchant(): ever less likely past it)
# Phase 5 (VMS stock): the Alchemist's two scrolls. Bought for to-dam, so not
# the To-Hit one, which the name prefix also matched (2026-11-16).
ENCHANT_TO_HIT = ENCHANT_WEAPON + " To-Hit"
WEAPON_LINE = re.compile(
    r"^\s*[a-z]\) (?:Weapon|Wielding)\s*:\s+(?:an? )?(.+?)(?:\s+\d+\.\d+\s+lb)?\s*$"
)   # the equipment list's wielded weapon
MARKET_GEAR_GOLD = 50000 # gold at which the Black Market is shopped for armour and weapons too
GOLD_CAP_SHOWN = 16_777_000  # 24-bit gold cap as the status line's thousands show it
HURT_OUT_HP = 0.35       # below this share of HP with no healing potion left: Word of Recall
HURT_OUT_HP_NO_ESCAPE = 0.5   # ... with no escape at hand either: Recall takes 15-35 turns to come
LIT_EVERY = 4            # squares walked, lightless, between light spells
GEAR_ARMOUR = re.compile(r"^(.+?) \[(\d+)(?:,\s*([+-]\s*\d+))?")
# Resistance armour and Defender weapons (core/6502/ego_items.s, MON-027) and the
# crowns of the Magi (MON-030): the elements of breath they resist
# (monster_cast_breath). Not the Amulet of the Magi: a crown's suffix only.
EGO_RESIST = re.compile(r" \((Resist(?: Acid| Fire| Cold| Lightning)?|Defender)\)|(?<=Crown) of (the Magi)")
EGO_ARMOUR = re.compile(
    r" \((Resist(?: Acid| Fire| Cold| Lightning)?|Defender)\)"
    r"| of (?:the Magi|Free Action|Slaying|Slow Descent|Speed|Stealth|Intelligence|Wisdom"
    r"|Infra-Vision|Might|Lordliness|Beauty|Seeing|Regeneration|Protection)$"
)
FOUR_ELEMENTS = frozenset({"fire", "frost", "acid", "lightning"})
EGO_ELEMENTS = {"Resist": FOUR_ELEMENTS, "Defender": FOUR_ELEMENTS, "Resist Acid": frozenset({"acid"}),
                "Resist Fire": frozenset({"fire"}), "Resist Cold": frozenset({"frost"}),
                "Resist Lightning": frozenset({"lightning"}), "the Magi": frozenset({"fire", "frost", "acid"})}


VIC20_STATUS_TAGS = (
    (re.compile(r"\bHng\b"), "Hungry"),
    (re.compile(r"\bWk\b"), "Weak"),
    (re.compile(r"\bFnt\b"), "Faint"),
    (re.compile(r"\bPsn\b"), "Poisoned"),
    (re.compile(r"\bSrh\b"), "Search*"),
    (re.compile(r"\bRst\b"), "Rest*"),
)


def status_states(obs: Observation) -> str:
    """The status lines' words for hunger, poison and search mode: row 21 since
    2026-11-12 (hunger left row 23, where it cut 40-column MP short), row 23
    before."""
    text = obs.rows[21] + " " + obs.rows[23]
    for pattern, word in VIC20_STATUS_TAGS:
        text = pattern.sub(word, text)
    return text


def resist_egos(text: str) -> list[str]:
    """The resistance egos (``EGO_ELEMENTS`` keys) named in ``text``."""
    return [m.group(1) or m.group(2) for m in EGO_RESIST.finditer(text)]
RESIST_AC = 10   # each element a found armour newly resists counts as this much AC
GEAR_WEAPON = re.compile(r"^(.+?)(?: \(([+-]\d+),\s*([+-]\d+)\))?(?: \((?:[+-](?:\d+\)?)?)?)?(?: \(magik\))?\s*$")
TEMPLE = 3               # store index (entrance "4"): potions and scrolls, named since stores identify stock
ALCHEMIST = 4            # store index (entrance "5"): VMS stocks Word of Recall 3 times in 21 there
MAGIC_SHOP = 5           # store index (entrance "6"): Mage books (M5f)
BLACK_MARKET = 6         # store index (entrance "7"): everything, at a premium
FIND_TRAPS_EVERY = 40    # steps between a Mage's Find Hidden Traps/Doors while exploring (M5f)
FIND_TRAPS_EVERY_DEEP = 160  # deep (clvl >= 30, dlvl >= 25) trap-detection cooldown to avoid XP/hr drain
RUN_MHP = 240            # explore runs from this max HP: the deep characters the replays measured
RUN_STRAIGHT = 4         # floor squares straight ahead on the path before explore runs there
RUN_KEYS = {key | 0x80: step for step, key in DIRS.items()}   # SHIFT+direction: the game's Run
RUN_REPEAT_STEPS = 300   # steps before a run from one square in one direction is made again (run_or_move)
MARKET_GOLD = 600        # gold worth a Black Market trip for Word of Recall (M4 round 48: the
                         # Temple stocked it for 6 of 17 characters; drops pay for it, MON-014)
RECALL = "Scroll of Word of Rec"   # Word of Recall (the store line may cut the name short)
RECALL_RESERVE = 2       # scrolls to carry: town and back without the stairs (M4 round 44;
                         # 2 since round 62: scrolls stack, and sealed or stair-less levels starved)
STUCK_STEPS = 2000       # steps without new map or experience before reading Word of Recall
RECALL_FROM = 3          # shallowest level worth recalling home from
CLW_GOLD = 20            # gold worth a Temple trip for Cure Light Wounds (base 15 gp, VMS; 50 until M5b round 46)
RECALL_GOLD = 190        # ... for Word of Recall (base 150 gp, VMS; 200 until M5b round 46; M4 round 45: round 44's
                         # trips without the gold cost ~6,700 steps for 2 scrolls)
STATUS_GOLD = re.compile(r"AU:\s*(\d+)([KM]?)")   # 40 columns show 100K+ as "AU:739K", VIC-20 10M+ as "AU:10M"
STATUS_AC = re.compile(r"(?:AC|A):\s*(-?\d+)")
CLW = "Potion of Cure Light"   # Cure Light Wounds (the store line may cut the name short)
CLW_SAVING = 2           # ... while saving for a prayer book (M5b)
CLW_RESERVE = 5          # potions to carry for a fight gone wrong (M4; 3 until round 56, when
                         # most deaths came after drinking all three and gold was plentiful)
# Stronger potions from the Temple for the deep goal (M7): a level-14 Warrior
# with 136 HP drank five Cure Light Wounds beside three creatures and died
# holding 17,000 gold. Best first; VMS prices.
CCW, CSW = "Potion of Cure Critical", "Potion of Cure Serious"
HEALING = "Potion of Healing"   # 1000 HP (VMS potions.inc), the non-caster's Heal: dungeon and Black Market
NEUTRALIZE = "Potion of Neutralize"   # Neutralize Poison (Temple, 75 gp VMS): a cure without mana
RESIST_HEAT = "Potion of Resist Heat"   # fire resistance for 10-19 turns (fire breath, monster_cast_breath)
RESIST_COLD = "Potion of Resist Cold"   # ... and cold, against frost breath
RESIST_RESERVE = 4       # carried from SCOUT_FROM deep, bought at the Black Market
RESIST_SUSTAINED_POTIONS = 12   # Resist Heat stack kept for DL50 combat without the prayer (~5,400 damage)
RESIST_SUSTAINED_STAY = 4       # stay on DL50 down to this stack before recalling to restock
RESIST_SUSTAINED_RESERVE = 20   # bought before diving when the prayer is not known
RESIST_UPKEEP_MANA = 0.9   # share of mana from which the Balrog's fire is kept resisted unseen
HEROISM = "Potion of Heroism"   # +10 max and current HP for 25-49 turns (iq_effect_heroism)
HEROISM_HP = 10          # ... the HP it adds
HEROISM_TURNS = 25       # ... the fewest turns it lasts
HEROISM_RESERVE = 4      # carried from SCOUT_FROM deep, as the resistance potions
# The full VMS item list (708f3df, 2026-11-15): what it added that a player
# carries for the deep game and the Balrog. Only the Black Market stocks them
# (store_pick_item: the other stores' choices are the first 255 items).
SUPER_HEROISM = "Potion of Super Heroism"       # #280: to-hit, +10 max HP, 30 healed, fear gone (eetm_shero)
INVULNERABILITY = "Potion of Invulnerability"   # #285: no damage at all, breath too, 11-20 turns (eff_invuln_timer)
PROTECT_SCROLL = "Scroll of Protect from Evil"  # #38: an evil creature's blows repelled at or below the level
PROTECT_EVIL = "Protection from Evil"           # ... the Priest's prayer (Chants and Blessings)
EXTRA_ITEMS = (SUPER_HEROISM, INVULNERABILITY, PROTECT_SCROLL)   # counted in Brain.extra
INVULN_TURNS = 14        # expected attack turns, rounded down: 11-20 timer turns less the drinking turn
INVULN_RESERVE = 3       # carried Balrog-bound, bought rich
INVULN_MAX = 30          # ... and no more for a fighter's blows (invuln_reserve): 12 lb of potions
SUPER_HEROISM_RESERVE = 2   # carried from SCOUT_FROM deep, bought rich: drunk as the Balrog comes
PROTECT_RESERVE = 2      # scrolls carried from SCOUT_FROM deep without the prayer, bought rich
PROTECT_TURNS = 3        # turns a level it lasts at the least (randint(25) + 3 x level, VMS protect_evil)
PROTECT_DLVL = 10        # from here an evil creature close is worth it (protect_evil)
INVULNERABLE = "You feel invulnerable."
PROTECTED = "You feel protected."
RESTORE_MANA = "Potion of Restore Mana"   # all the mana back (iq_effect_restore_mana); found, or the Black Market's
RESTORE_MANA_RESERVE = 3   # carried for the Balrog, bought rich (restore_mana_reserve)
RESTORE_MANA_MAX = 30      # planned stock cap: 12 lb; lower mana can need more than eight bars
RESTORE_MANA_SEARCH_RESERVE = 8  # search spends only above this and the calculated fight reserve
RESTORE_MANA_SPARE = 2     # bars carried that keep Resist Heat up at any mana (resist_sustained)
# The potions of gain stat (VMS potions.inc; Moria8 since 2026-11-07) and the
# status label of the stat each raises: drunk when carried, and, rich, bought
# at the Black Market for a stat short of 18/100 (maintainer, 2026-11-07: "MAX
# OUT ALL OF ITS STATS").
GAIN_POTIONS = {"Potion of Gain Strength": "ST", "Potion of Gain Intelligence": "IN",
                "Potion of Gain Wisdom": "WI", "Potion of Gain Dexterity": "DX",
                "Potion of Gain Constitution": "CO", "Potion of Charisma": "CH"}
# Phase 5 (VMS stock): a Restore potion a stat, five at the Alchemist and
# Wisdom at the Temple. Moria8's Potion of Restoration (every stat) was the
# Black Market's alone, so a drained character fixed nothing until rich
# (2026-11-16), and left the catalog with the renumbering (b268b63).
RESTORE_POTIONS = {"Potion of Restore Strength": "ST", "Potion of Restore Intelligence": "IN",
                   "Potion of Restore Wisdom": "WI", "Potion of Restore Dexterity": "DX",
                   "Potion of Restore Constitution": "CO", "Potion of Restore Charisma": "CH"}
# Every restorer, by the stats it restores: the Restore potions and, found in
# the dungeon, VMS's two mushrooms (values.inc 778, 786: Restoring's flags
# restore all six). A clvl 18 Elf Ranger with Constitution drained to 3
# walked past a Mushroom of Restore Constitution and died after each restore
# at 46 max HP (C64 Balrog, 2026-11-17).
# Drained experience, restored as a stat is: a Wight's or Vampire's touch
# takes 2% of it (VMS creature.inc 584-587, mon$drain_life), and the potion
# sets it back to the highest reached (spells.inc restore_level), which grows
# only past that (misc.inc 3009): what is earned while drained is lost, so it
# is drunk the moment the fight is over. The Temple's (store_choice). Level
# 30-34 characters that never drank one kept a quarter to a half of what
# their kills earned (C64 Balrog, 2026-11-20).
RESTORE_LIFE = "Potion of Restore Life Levels"
LIFE = "XP"              # its pseudo-stat in Brain.drained
LIFE_DRAINED = ("You feel your life draining away!", "You feel your memories fading")
RESTORE_LIFE_LEVEL = 20  # carried from this clvl
DRAINS_TO_LEAVE = 2       # experience drains on one level that make it one to leave, potions or not
SPELL_KILL_CASTS = 10      # casts a spell-judged fight may take (spell_kills)
RESTORE_LIFE_DRAIN_STOCKED = 0.01   # ... with RESTORE_LIFE_RESERVE or more carried: at once, nearly
RESTORE_LIFE_DRAIN = 0.05  # share of the peak experience drained before Restore Life Levels is drunk
RESTORE_LIFE_RESERVE = 6   # (3 until 2026-11-24: the Temple stocks one or two a visit, and Balrog characters
                           # restocked to 1-2 used them on DL37-39 drains within the hour and fell back to DL23)
RESTORE_LIFE_DEEP_SCUM = 3 # floor below which rich clvl < 40 trainers scum for Restore Life Levels
DRAIN_BARE_DLVL = 23     # deepest a fighter without Restore Life Levels goes past the margin (threat_ready):
                         # above every walking drainer (Banshee and Forest Wight 24, White Wraith 26,
                         # Vampire 27, Grave Wight 30, Ghost 31). At 32, clvl 33-34 Half-Elf and Dwarf
                         # Warriors were drained back under checkpoints 5-7 hours old (C64 Balrog, 2026-11-24)
RESTORERS = {**{name: (stat,) for name, stat in RESTORE_POTIONS.items()},
             "Mushroom of Restore Constitution": ("CO",),
             "Mushroom of Restoring": ("ST", "IN", "WI", "DX", "CO", "CH"),
             RESTORE_LIFE: (LIFE,)}
# 40-column ports clip long pickup/eat messages ("You picked up a Mushroom of
# Restore Cons", "You eat the Mushroom of Restore Constitu"); unique prefixes
# still match both 40-col and 80-col screens.
MUSHROOM_RESTORER_PREFIXES = {
    "Mushroom of Restore Constitution": "Mushroom of Restore Cons",
    "Mushroom of Restoring": "Mushroom of Restoring",
}
MUSHROOM_PICKED = [(name, re.compile(rf"You picked up (?:an? |(\d+) ){re.escape(prefix)}"))
                   for name, prefix in MUSHROOM_RESTORER_PREFIXES.items()]
STAT_MAXED = 28          # 18/100 as track_stats reads it (18 + 100 // 10)
RESIST_WORTH = 0.25      # a breather whose breath, as resisted now, is this share of HP: resist first
TOWN_REST_STRIKES = 5    # town rests before Word of Recall to the Balrog that may gain nothing (recall_trip)
RECALL_REST_HP = 0.8     # below this share of max HP, any recall down waits for a rest in town
RESIST_TIMER_LOW = 3     # Resist Heat (Cold) turns left that count as none: renewed before a breath
                         # outlasts it (the prayer adds randint(10) + 10, pmx_resist_add)
NEUTRALIZE_RESERVE = 2   # carried from STRONG_LEVEL on the strong_potions goals
STRONG_GOLD = {CCW: 100, CSW: 40}
POTION_HEAL = {CLW: 8.0, CSW: 16.0, CCW: 24.0, HEALING: 1000.0}   # 2d7, 4d7, 6d7, 1000 (VMS potions.inc 13-16)


def drink_name(potion: str) -> str:
    """A healing potion as the bot's reasons name it: "Cure Serious Wounds", "Healing"."""
    return potion[len("Potion of "):] + ("" if potion == HEALING else " Wounds")


HEALING_MISSING = 100   # HP short of max before a Potion of Healing, not Cure Critical, is worth drinking
HEALING_RESERVE = 10    # Potions of Healing bought at the Black Market, rich
HEALING_DEEP_SCUM = 2   # floor below which rich clvl < 40 non-healers scum for Healing (10 at clvl 40)
# Rich and still short of strong potions once the Temple and Black Market are
# shopped: down the stairs to DL1 and Word of Recall straight back, as a player
# does, since the stores restock on each return to town (VMS store_maint). A
# clvl 36 Ranger with 3,610,346 gold found none, recalled to DL37 with two Cure
# Light Wounds and died to a Young Multi-Hued Dragon's breaths waiting for
# Word of Recall (C64 Balrog, 2026-11-16). At most this many a visit.
RESTOCK_SCUMS = 3
RESTOCK_SCUMS_DEEP_SOFT = 12  # cap with some restorative potions or a short escape, or for Mapping
RESTOCK_SCUMS_DEEP = 50     # rich deep (clvl < 40) fast scum cap for Restore Life Levels / Healing / Resist Heat
RESTOCK_SCUMS_BALROG = 150  # clvl 40 unready for Balrog: full-town scums (ammo / Balrog weapons)
RESTOCK_SCUMS_MARKET = 2000 # clvl 40 unready for Balrog: fast Black Market-only scums (Resist Heat / Healing)
# Identify cast at an unknown wand fails this many times running: no more
# casts for IDENTIFY_FAIL_WAIT steps (a Scroll of Identify still serves). A
# clvl 29 Elf Rogue (Identify 95% to fail) cast it 750 times on DL1 between
# rests for the mana, 264,000 steps (C64 Balrog, 2026-11-16).
IDENTIFY_FAIL_STREAK = 5
IDENTIFY_FAIL_WAIT = 20_000
GHOST_GLYPH = "G"        # ghosts pass through walls (VMS Moria)
PHASE_AGAIN = 30         # steps after a short phase in which contact again calls for a far teleport
PHASE_DRAINER_KEEP = 2   # Phase Door scrolls kept in reserve by avoid_drainer for breathers and short_escape
DRAINER_PHASE_CAP = 2    # finite Phase Door scroll reads per level in avoid_drainer before leaving via stairs
SUMMON_MEMORY = 50       # steps a summoning heard still sends the deep goal home with no stairs known
BLIND_READ_WAIT = 20     # steps after "You can't see to read!" before a scroll is tried again
DRAIN_RESTS = 3          # steps in a row losing HP, nothing attacking, that mean unseen poison (deep goal)
DRAIN_RECALL_HP = 0.6    # ... and the HP share below which it recalls to town for a cure
DEEP_DLVL = 10           # from here the deep goal leaves a level holding a creature it would lose to
# Caution by danger (maintainer, 2026-11-03). Danger is the most melee and
# spell damage every creature in view could do to a square in the next turn.
DANGER_RANGE = 20        # creatures farther than this add no danger
DANGER_CAP = 2000
CAUTION_BACK = 0.4       # danger here over this share of HP: back away
CAUTION_SAFER = 0.8      # ... to a square with at most this share of the danger here
CAUTION_ESCAPE = 0.5     # below ESCAPE_LEVEL, danger over this share of HP: up the stairs underfoot or phase
ESCAPE_LEVEL = 10
CAUTION_HOLD = 0.7       # at this share of max HP or more, never back onto the square of two steps ago
LEAVE_DANGER = 2.0       # danger here over this many times HP: the level is left
PERILOUS = 0.3           # paths avoid squares whose melee danger exceeds this share of HP
REST_DANGER = 0.25       # rest only with danger here at most this share of HP
BREEDER_REST = 10        # nor within this many squares of a breeder seen lately
BREEDER_LEVEL = 15       # below this level, a level where BREEDERS_LEAVE breeders were seen is left
BREEDER_MHP = 100        # ... or below this max HP: a clvl 19 Gnome Mage at 61 HP fought DL1-4 mice
                         # and rats with its dagger and died to them five times in a day (C64 Balrog, 2026-11-23)
FORGET_STEPS = 500       # steps without progress after which remembered creatures and blocks are forgotten
MAGE_MELEE_LEVEL = 35    # a Mage walks to melee nothing before this level
# Depth readiness beyond character level: from (depth) on,
# (max HP, character level) by class row, and cure potions from DL3, Word of
# Recall from DL5. Rogues and Rangers take the Priest row (assumed: the
# report gave only the Mage, Priest and Warrior rows). Max HP gates DL2 only:
# 60 and 80 HP floors for DL3 and DL5 held Halfling and Gnome Mages (55-57 HP
# at clvl 17-18) on DL2 for whole games (run K), so the level column gates those.
# Mages from DL10 five levels over each depth, not three (2026-11-05): with
# the open M7 combinations all Mages bar one, their deaths sat at clvl 15-22
# about three over the depth, to Black Mambas, Guardian Nagas and giants.
PREPARED = {"mage": ((2, 30, 0), (3, 0, 11), (5, 0, 15), (10, 0, 15), (12, 0, 17), (14, 0, 19), (16, 0, 21),
                     (18, 0, 23), (20, 0, 25)),
            "priest": ((2, 30, 0), (3, 0, 9), (5, 0, 15)),
            "warrior": ((2, 30, 0), (3, 0, 4), (5, 0, 6))}
PREPARED_ROW = {"mage": "mage", "priest": "priest", "rogue": "priest", "ranger": "priest",
                "warrior": "warrior", "paladin": "warrior"}
PREPARED_CURES, PREPARED_CURES_DLVL = 2, 3
PREPARED_RECALL_DLVL = 5
PREPARED_HP_WAIVE = 6    # character levels past a depth from which its HP floor no longer holds it back
MISSILE_FIRST = ("rogue", "ranger")   # classes whose launcher comes before a better melee weapon (M5d)
STRONG_RESERVE = 10      # strong potions to carry from STRONG_LEVEL (5 until an Elf Priest died on DL23 with 33,687 gold)
STRONG_LEVEL = 10
STRONG_DEFICIT = 25      # HP short of max that a Cure Light Wounds (2d7, VMS) would not answer
PHASE = "Scroll of Phase Door"   # a short teleport (VMS teleport(10)), at the Alchemist
PHASE_RESERVE = 3        # scrolls to carry for a fight with no step out (M5b)
PHASE_PER_DLVL = 3       # ... and one more per this many levels of the deepest (10 by DL30)
PHASE_RESERVE_RICH = 20  # ... and once rich (MARKET_GEAR_GOLD): 15 gp each, and a level-34 Priest
                         # with millions read its last two to a dragon and died (2026-11-07)
TELEPORT_SCROLL = "Scroll of Teleportation"   # VMS teleport(100), found or at the Black Market: the staff's long jump
MAGIC_MAPPING = "Scroll of Magic Mapping"     # reveals floorplan, secret doors, and stairs (Alchemy 2/26 weight)
MAPPING_RESERVE = 35                          # scrolls carried when rich for DL1-34 walkdowns / blind stair-scum
MAPPING_DEEP_KEEP = 2                         # scrolls held back from transit reads for DL35+ way_on stair-scumming
TELEPORT_RESERVE = 5     # scrolls to carry from TELEPORT_FROM deep: a level-37 Priest out of Phase Door, its
TELEPORT_FROM = 20       # staff spent, met an Earth Elemental with 10,000K gold and none (C64 Balrog, 2026-11-08)
STRONG_PER_DLVL = 2      # strong potions: 5 + one per this many levels of the deepest, past STRONG_RESERVE
RECALL_RESERVE_RICH = 10  # Word of Recall to carry once rich (6 until 2026-11-24: a clvl 39 Mage ran out
                         # leaving deadly DL39s): two a round trip, and a level-34 Priest
                         # with 4,000K gold recalled up every ~2,500 steps for more (2026-11-07)
SCOUT_FROM = 20          # dungeon level from which a level is scouted with detection on arrival
SCOUT_EVERY = 100        # ... and again every this many steps on it, or once the view has moved
HELD_TURNS = 4           # the fewest helpless turns of a paralysing blow (randint(level) + 3) or Hold Person (randint(5) + 4)
DOOR_BURST = "You hear a door burst open!"   # something awake forcing its way: scout again
HEROIC = "You feel heroic!"   # a Potion of Heroism's first drink: +10 HP (iq_effect_heroism)
                         # half a screen: Detect Evil sees only the screen (VMS detect_evil, the panel)
CASTER_JUST_CAST = 2      # command stops after a cast in which leave_caster teleports rather than walks
CASTER_TELEPORT_PAST = 3  # ... unless the stairs are this close
BREATH_LETHAL = 0.9      # a caster in view whose biggest spell or breath is this share of HP or more: out of its sight
UNSEEN_BREATH_STEPS = 40 # steps a breath from out of sight is remembered as the next one's size
UNSEEN_BREATHS = 2       # ... and the breaths it is weighed as: no sight line to step out of
THREAT_DEPTH_FROM = 30   # character level from which a threat_depth goal goes as deep as it survives
OUT_OF_DEPTH = 2         # ... counting natives this much deeper: 1 in 50 picks is out of depth by
                         # 1 + |randnor(0,4)| (VMS alloc_monster mon_nasty, core/6502/monster_catalog.s)
OUT_OF_DEPTH_FREE = 2    # ... with Free Action worn too (0 for 30 minutes on 2026-11-22: DL39's drainers
                         # cost more than its kills, -21k experience a run-hour against DL37's +180k)
SUMMON_PEER_NUM, SUMMON_PEER_DEN = 2, 3   # after a summoning, contact with a creature of 2/3 the clvl is escaped
BREATHER_MEMORY = 300    # steps a breather seen on the level keeps the bot resting to its breath
RECALL_CLIMB = 2         # Word of Recall down to a deepest level this many past ready: climb from there
                         # (3 for an hour on 2026-11-12: warriors recalled to DL38 and died climbing through
                         # DL36-38's Ancient Dragons; the starving ones it was for had full packs, AMMO_STACKS.
                         # 1 until 2026-11-22: seven characters two past ready walked down from DL1 every town trip)
RECALL_FAR = 5           # deeper than ready by more than this: Word of Recall up, not the stairs (resupply)
RECALL_WALK_LEVELS = 5   # levels above the deepest beyond which Word of Recall (via town) beats walking down
PRESS_ON_HP = 0.5        # share of HP from which a walk far above the deepest level takes the stairs before fighting
BREATHS_TO_LEAVE = 2     # breaths taken on one level that make it one to leave (leave_deadly)
CAUGHT_TO_LEAVE = 2      # "caught again" teleports on one level that make it one to leave (leave_deadly)
RETREAT_STUCK = 3        # retreat steps that leave the bot on its square before the escapes take over
PROMPT_MESSAGES_KEPT = 400   # characters of -more- screens' messages carried to the next command screen
LEAVE_WALK_STEPS = 10    # stairs farther than this on a deadly level: Word of Recall first
LEAVE_HIDDEN_WALK = 40   # ... or this, with the killer out of sight and out of reach (no line to it)
DRAINER_CLOSE = 2        # squares from a drainer that make leave_deadly read Word of Recall when no stairs are near
LEAVE_HIDDEN_NEAR = 6    # ... nearer than this it is no longer out of reach
TELEPORT_JUMP = 10       # a move farther than this within a level: teleported, the unseen breath behind
DEEP_HEAL_HP = 0.75      # from SCOUT_FROM deep, below this share of HP: heal (potions, prayers) before walking on
BREATHES = re.compile(r"\bbreathes\b")
BREATHER_NAMED = re.compile(r"[Tt]he (.+?) breathes\b")   # the breather a breath message names
BREATH_ELEMENT = re.compile(r"\bbreathes (lightning|gas|acid|frost|fire)\b")   # monster_cast_breath
PARALYZES = re.compile(r"[Tt]he (.+?) paralyzes y")   # "you" cut by -more- too
GRAVE_DANGER = 0.5       # the next turn's expected damage, as a share of HP, that no prayer but an escape answers
PHASE_GOLD = 20          # gold worth an Alchemist trip for one (base 15 gp)
TELEPORT_GOLD = 60       # ... and for a Scroll of Teleportation (base 40 gp)
HEAL_AVERAGE = {HEAL: 200.0, CURE_CRITICAL: 40.0, CURE_SERIOUS: 20.0,   # 200, 16d4, 8d4 (VMS; core ped_s27/23/18)
                CURE_MEDIUM: 10.0, CURE_LIGHT: 6.0}   # 4d4 and 3d3 (Umoria player_pray.cpp)
MAGE_HEAL_AVERAGE = {CURE_LIGHT: 10.0}                 # the Mage book's is 4d4 (Umoria player_magic.cpp)
PRAY_HEAL_HP = 0.5       # below this share of max HP a known heal is prayed (M5b; potions below QUAFF_HP)
SPELL_MARGIN = 0.75      # HP under this share of a caster's biggest spell in view: heal, do not hunt it (M5b)
QUAFF_HP = 0.3           # below this fraction of max HP, drink one
# Elvish Waybread counts a ration: found, never sold (the item audit,
# maintainer, 2026-11-18).
WAYBREAD = "Piece of Elvish Waybread"
FOODS = ("Ration of Food", "Slime Mold", WAYBREAD)
SLIME = 1 / 3            # a Slime Mold feeds 500 turns, a Ration 1,500 (core/6502/player_items.s)
FOOD_PER_DEPTH = 3       # one more ration of reserve per this many levels down (M4 round 42)
FOOD_RESERVE = 2         # below this many known foods, head for town (§14.3 round 3)
SHALLOW_DLVL = 2         # trips no deeper than this keep a smaller food reserve (M5b round 35)
SHALLOW_FOOD_RESERVE = 1
C64_MAP_AREA = 80 * 48   # the map the food reserve was tuned on; the 80-column ports' is 198x66 (M6)
FOOD_MAX = 20            # rations' worth to carry at most (10 until M4 round 80: items stack
                         # now, so food no longer fills the pack; maintainer: "carry more food")
RESTOCK_WAIT = 1500      # steps to keep playing after a town visit found no food
RESTOCK_BACKOFF_MAX = 16  # gear and restock waits double after each fruitless visit, up to this many times GEAR_TRIP_WAIT
RESTOCK_HOPS = 5         # stores restock on every return to town: hops to DL1 and
                         # back before waiting instead (§14.3 round 15)
AFRAID_TURNS = 8         # VMS fresh fear lasts randint(5) + 3 turns (§14.3 round 10)
FOOD_PER_VISIT = 16      # food purchases per town visit (5 until M4 round 42, 8 until round 80)
FOOD_EARLY_MAX = 8       # rations' worth to carry at most below EARLY_LEVELS (M5b round 50)
LANTERN, OIL, TORCH = "Brass Lantern", "Flask of Oil", "Wooden Torch"
PACK_KINDS = 22          # pack slots a-v: one more kind of item needs one of them free
LIGHT_TURNS = re.compile(r"\((\d+) turns\)")   # a light's fuel, shown identified or not
WORN_LIGHT = re.compile(r"You are wearing a (?:Wooden Torch|Brass Lantern) \((\d+) turns")
LIGHT_CHARGE_TURNS = 30   # each charge the game shows as a "turn" (core/6502/turn.s LIGHT_TICKS_PER_CHARGE)
SPARE_TORCH_CHARGES = 34   # a spare torch worth counting: about a quarter of a new one's 134
OIL_RESERVE = 3          # flasks to carry: each refills the lantern (§14.3 round 13)
EARLY_LANTERN_OIL = 1    # ... of which only one is kept from throwing while early (EARLY_LEVELS)
FLASK_DAMAGE = 7         # 2d6 average, thrown
                         # or is thrown when fear blocks melee (round 22)
EXERCISE_EVERY = 100     # steps between spells tried for their effect on one level (M7 criterion 2)
HEAL_WINDOW = 8          # steps (a prayer's prompts included) within which a heal is judged by the next
HEALS_LOSING_STEPS = 10  # steps a losing heal leaves the escape due (``phase_due``)
ON_ITEM_RETRY = 20_000   # steps before an item spell that found nothing to work on is tried again
EXERCISE_HP = 0.7        # ... and the HP share an aimed trial needs
EXERCISE_MANA = 0.75     # ... and the mana share a quiet trial needs
ORB_RANGE = 6            # farthest in-line creature Orb of Draining is aimed at (M5b)
BLIND_TURNS = 10         # Blind Creature confuses for 10 turns (MX_CONFUSE): not again before
CHANT_ODDS = 0.4         # fight odds from which a coming fight is worth a Chant
CHANT_TURNS = 24         # Chant blesses 24-47 turns: counted from its shortest
BLESS_TURNS = 12         # Bless, 12-24 turns (VMS bless(randint(12)+12)): counted from its shortest (M5f)
THROW_RANGE = 5          # farthest in-line creature worth a thrown flask
OIL_THROW = 7            # flasks carried to throw, beyond the lantern's reserve (M5a)
OIL_EARLY = 10           # flasks to throw bought first while early, whatever else waits (M5b; 5 at 10 gp until round 48)
OIL_WORTH_HP = 8         # lore HP at which an approaching creature is worth a flask (M5a)
OIL_GOLD = 3             # a flask's base price (core/6502/item_tables.s; VMS, 10 until M5b round 46)
SUPPLY_GOLD = 5          # gold below which a town trip for food or light buys nothing (a torch, a ration)
ASSET_PROMPT = "Insert program disk"   # the game's prompt after a required load fails (asset_load_ask_for_disk)
ASSET_PROMPTS = (ASSET_PROMPT, "Missing program file")   # CX16 SD bundle prints "Missing program file"
TORCH_RESERVE = 3        # spare torches to carry: the light, or the lantern's backup (M4; 2 until M5b round 46)
TORCH_RESERVE_DEEP = 8   # ... from SCOUT_FROM deep with no lantern: a trip home costs a Word of Recall each way
EXPLORE_PINGPONG = 8     # explore steps spent between two squares that mark their frontier dead (M5b)
TORCH_TURNS = 4000       # a torch burns ~4,000 turns, a lantern or flask ~7,500: the
LAMP_TURNS = 7500        # screens show no torch charges, so a player keeps rough time
LIGHT_RESERVE = 2000     # turns of light left, with no refill, that send the player to town
CLIMB_LIGHT = 500        # more per level below town with no Word of Recall: the stairs are the way home
REFUEL_AT = 300          # turns of light left at which a flask goes into the lantern
# Stat rolls (maintainer, 2026-10-25: "I like the general policy - but make
# sure that would work"): reroll, as a player does, until the class's main
# stat and CON are good for the race and class. Base stats are d3+d4+d5+5
# (8-17) with a 73-84 total (core/6502/player_create.s), so a fixed bar fails some
# characters (a Half-Troll Mage's INT never reaches 17, an Elf Mage's CON never
# 14). The bars: the main stat at least 17, or 2 below the best this race and
# class can have if that is lower; CON at least the middle of its range (base
# 13). About 5 rolls for a Human Priest, 3 for a Dwarf Priest, at most about
# 25 on average (Half-Troll Priest, Dwarf Rogue, Halfling Paladin).
MAIN_STAT = {"warrior": "STR", "mage": "INT", "priest": "WIS", "rogue": "DEX", "ranger": "INT", "paladin": "STR"}
ROLL_LIMIT = 50          # rolls before taking whatever is shown
# STR too, against the weight limit (STR x 130, core/inv_add.s): a natural
# STR 3 Gnome Mage carried 39 lb, a helm, torches and potions left room for
# two rations, and it died at clvl 19 on DL1-4 to mice, rats, lice and a
# Floating Eye while starving, eight times in a day (C64 Balrog, 2026-11-23).
# At least 6 (78 lb), or 2 below the best this race and class can have.
STR_FLOOR = 6
STAT_ROW = re.compile(r"\b(STR|INT|WIS|DEX|CON|CHR): *\d+(?:/\d+)? +\( *(\d+)(?:/(\d+))?\)")   # "STR:15 (15)", "DEX: 9 ( 9)"


def roll_good(rows: list[str], race: str, klass: str) -> bool:
    """Whether the roll screen's race-adjusted stats, with the class's
    adjustments added, reach the bars above."""
    shown = {}
    for row in rows:
        for name, whole, extra in STAT_ROW.findall(row):
            shown[name] = int(whole) + (1 if extra else 0)   # 18/xx counts as above 18
    if len(shown) < len(knowledge.STAT_NAMES):
        return True   # not the roll screen as expected: take it
    race_adj, class_adj = knowledge.stat_adjustments()
    r, c = list(RACE_KEYS).index(race), CLASSES.index(klass)
    main, con = knowledge.STAT_NAMES.index(MAIN_STAT[klass]), knowledge.STAT_NAMES.index("CON")
    best_main = 17 + race_adj[r][main] + class_adj[c][main]
    strength = knowledge.STAT_NAMES.index("STR")
    best_str = 17 + race_adj[r][strength] + class_adj[c][strength]
    return (shown[MAIN_STAT[klass]] + class_adj[c][main] >= min(17, best_main - 2)
            and shown["CON"] + class_adj[c][con] >= 13 + race_adj[r][con] + class_adj[c][con]
            and shown["STR"] + class_adj[c][strength] >= min(STR_FLOOR, best_str - 2))


MAX_CLVL = 40   # MAX_PLAYER_LEVEL (docs/FEATURE_MAP.md)
BALROG_PREP_CLVL = MAX_CLVL - 1   # from clvl 39 on Balrog goal: collect the fire ring and Resist Heat stack
DIVE_FROM_CLVL = MAX_CLVL   # the Balrog goal dives past one-breath killers from here (balrog_dive): from clvl 35
                            # to DL49 (2026-11-10) died six times to Ancient Multi-Hued Dragons in two hours for
                            # less experience an hour than DL39, and the maintainer: "let's not deep-dive then"
BALROG = "Balrog"     # dived for only once its breath is survivable (balrog_ready)
BALROG_DLVL = 50      # ... and no deeper: from here every level has it (core/6502/monster_catalog.s CAT_WIN_LEVEL)
BALROG_NEAR_STEPS = 100  # steps since the Balrog was in view that its fire is kept resisted at any price (resist_fire)
BALROG_FIGHT_TURNS = 2   # resisted turns of the Balrog's worst the HP covers to stand and fight it (balrog_fight)
# A Mage's fight (maintainer, 2026-11-24: "we should expect some custom
# planning for mages. they have very powerful spells"): Haste Self, then the
# attack spell doing most a turn through the Balrog's resistance, the fire
# spells a quarter against a fire breather (MON-034: eff_ball, eff_bolt);
# readiness counts its bars as the Orb's. Until then a Mage counted nothing
# of its spells and could be ready only by ~60 Drain Life charges.
HASTE_SELF = "Haste Self"
SPELL_ELEMENTS = {FIRE_BOLT: "fire", FIRE_BALL: "fire", FROST_BOLT: "frost", FROST_BALL: "frost",
                  LIGHTNING_BOLT: "lightning", "Stinking Cloud": "poison",
                  # and the wands: a Fire Balls wand (49) counted over Acid
                  # Balls (40) at the Balrog, which takes a quarter of fire
                  "Wand of Fire Balls": "fire", "Wand of Fire Bolts": "fire", "Wand of Cold Balls": "frost",
                  "Wand of Frost": "frost", "Wand of Lightning Balls": "lightning", "Wand of Lightning": "lightning"}
BALROG_HP = 3000      # 75d40 at its maximum (CR_MAX_HP; docs/FEATURE_MAP.md): what balrog_damage must cover
BALROG_HEAT_POTIONS = 2   # Resist Heat carried to dive: with the ring its 1,000 breath is 111 (resist_fire)
BALROG_SHOT_HITS = 0.5    # share of the launcher's shots counted as landing on its AC 125 (balrog_damage)
BALROG_SPELL_HITS = 0.95  # Mage's best-case success: calc_spell_failure has a 5% floor
MAGE_DRAIN_BARS = 2      # the encounter stole 184 MP from a Mage starting with a 121-MP maximum
BALROG_AMMO = 255     # shots carried once Balrog-bound, one stack (51 lb of bolts): AMMO_RESERVE before
BALROG_FIRE_RING = 1100   # a Ring of Resist Fire at the top level on the Balrog goal: over a Ring of Speed's 1000
# A Ring of Gain Constitution whose CON reaches the Balrog's HP line
# (balrog_hp_short): over a Ring of Resist Cold's 800 and Speed's 1000, under
# Resist Fire. Clvl 40 Elf and Half-Elf Priests at 361 and 362 HP waited all
# night for Black Market Gain Constitution potions, six for one +40 HP step,
# wearing Resist Cold (C64 Balrog, 2026-11-24).
BALROG_CON_RING = 1050


def con_hp_adj(con: int) -> int:
    """HP a level for CON as played (core/player.s player_con_hp_adj)."""
    if con < 7:
        return con - 7
    return 0 if con < 17 else 1 if con < 18 else 2 if con < 94 else 3 if con < 117 else 4


def balrog_stand_hp(burst: int, mhp: int) -> int:
    """The HP that stands and fights the Balrog (balrog_fight): BALROG_FIGHT_
    TURNS of its turn, but never past halfway from one turn to full. Ready
    through both fire resistances, a clvl 40 Half-Elf Priest at 362 HP stood
    under a 444 two-turn line, drank Healing next to it every turn for 9,000
    steps, cast nothing, and died when they ran out (C64 Balrog, 2026-11-24)."""
    return min(BALROG_FIGHT_TURNS * burst, (burst + mhp) // 2)


def ring_stat_after(stat: int, bonus: int) -> int:
    """A stat with a ring's +bonus on, as VMS and Moria8 since MON-044 (460f8b8,
    player_step_equip_stat_y) step it: +1 a point below 18, +10 from 18, at
    most 118 (moria.inc change_stat -> misc.inc in_statt). Raw +1 a point
    until then, which left a +5 ring at CON 18 at 18/05."""
    for _ in range(max(0, bonus)):
        stat = stat + 1 if stat < 18 else min(118, stat + 10)
    return stat
DIVE_REST_HP = 0.8    # on a dive level no rest above this share of HP; below it a potion first (rest)
BREATH_REACH = 20     # squares a creature's breath or spell reaches (VMS max_sight, core/6502/monster_catalog.s)
STORE_ITEM = re.compile(r"^\s*([a-p])\) (?:(?:\d+|an?) )?(\S.*?)\s+(\d+) GP")   # a stack shows its count (or article) first
# A store row's name ends by this column, cut there (" d) Potion of Restore
# Life Lev 400 GP"): Restore Life Levels, Gain Constitution and Intelligence
# and the Restore potions past 26 letters were never bought; Warriors with
# 7.9M gold were drained on DL20-32 with none, their checkpoints restarted
# four times an hour (C64 Balrog, 2026-11-23). Column 29 if the cut fell on
# a space (" k) Spellbook The Mages Guide  800 GP").
STORE_NAME_END = 29


def store_offers(match: re.Match[str], want: str) -> bool:
    """A store row (STORE_ITEM) is ``want``: its name starts with it, or was
    cut at STORE_NAME_END and ``want`` starts with what is shown."""
    name = match.group(2)
    return name.startswith(want) or (match.end(2) >= STORE_NAME_END and want.startswith(name))
STORE_ROWS = slice(3, 19)   # 16 items a store (core/6502/store_data_defs.s)
STORE_GOLD_ROW = 19         # the menu and the gold share the row below them
PACK_ITEM = re.compile(r"^\s*([a-v])\) (?:\d+ )?(\S.*?)(?:\s+\d+\.\d+\s+lb)?\s*$")   # a stack shows its count first; CP/M adds trailing weight
STACK_COUNT = re.compile(r"^\s*[a-v]\) (\d+) ")
STACKING = ("Potion of", "Scroll of", "Ration", "Slime Mold", "Flask of Oil", "Wooden Torch")   # kinds inv_add_item stacks
PACK_COUNT = re.compile(r"^\s*[a-v]\) (\d+) ")
CLIMB_HOPS = 6           # down-and-back hops without getting higher before Recall or exploring


def strength_of(creature: Creature) -> tuple[float, int]:
    """(expected HP, AC) from the monster lore: a named creature's own
    (``Creature.name``, the catalog's), else the strongest drawn alike."""
    if creature.name:
        own = knowledge.strength_by_name().get(creature.name)
        if own is not None:
            return own
    return knowledge.strength().get((creature.glyph, creature.level), (0.0, 0))


def ready_level(dlvl: int, margin: int = 2, taper: tuple[int, int, int] | None = None) -> int:
    """Character level a player wants before entering ``dlvl``. Deaths kept
    clustering at the minimum: level n on DL n through round 17, so DL2 needs
    level 3 (round 18); then level 4 on DL3, so DL n >= 3 needs n + 2
    (round 24). DL1 is where a new character starts. A goal's ``margin``
    lowers that: depth goals do not need the XP (M4 round 60).

    ``taper`` (knee, deepest, level there): past the knee the wanted level
    rises in a straight line to ``level`` at ``deepest`` (M7, §23.3: clvl 25
    on DL30, where a margin would ask for level 30 and more). Past
    ``deepest`` the line carries on, up to the game's top level, 40
    (MAX_CLVL): the Balrog goal on DL57-100."""
    if dlvl <= 1:
        return 1
    level = min(dlvl + margin - (1 if dlvl == 2 and margin else 0), MAX_CLVL)
    if taper is None or dlvl <= taper[0]:
        return level
    knee, deepest, top = taper
    base = ready_level(knee, margin)
    return min(level, base + -(-(dlvl - knee) * (top - base) // (deepest - knee)))


@dataclass(frozen=True)
class Decision:
    key: int
    layer: str
    reason: str

    def as_dict(self) -> dict[str, object]:
        return {"key": f"${self.key:02X}", "layer": self.layer, "reason": self.reason}


def chebyshev(a: Pos, b: Pos) -> int:
    return max(abs(a[0] - b[0]), abs(a[1] - b[1]))


@dataclass
class LevelMemory:
    unseen_foe: tuple[Pos, str, int] | None = None   # an invisible creature's square, name and step found
    drained_bare: bool = False   # experience drained here with no Restore Life Levels carried: leave
    drains: int = 0              # experience drains taken on this level (DRAINS_TO_LEAVE)
    stairs_sought: bool = False  # the stairs looked for with a one-breath killer out of sight (leave_deadly)
    deadly_drain: bool = False   # the level marked deadly by a drain alone, no breath (leave_deadly)
    runs_from: dict[tuple[Pos, tuple[int, int]], int] = field(default_factory=dict)   # (square, direction) of each explore run: step
    detect_after: int = 0   # step before which Detect Doors/Stairs is not prayed again (M5b)
    blind_until: int = 0    # step before which Blind Creature is not prayed again (M5b)
    door_attempts: dict[Pos, int] = field(default_factory=dict)
    rubble_attempts: dict[Pos, int] = field(default_factory=dict)
    disarm_attempts: dict[Pos, int] = field(default_factory=dict)
    blocked: set[Pos] = field(default_factory=set)
    searches: dict[Pos, int] = field(default_factory=dict)
    sealed_since: int | None = None   # step the level was first found sealed
    sealed_teleports: int = 0         # deep sealed-wing teleports used on this level
    drainer_phases: int = 0           # finite Phase Door scrolls spent on drainers on this level (DRAINER_PHASE_CAP)
    mapped: bool = False              # Scroll of Magic Mapping already read on this level
    dig_tries: dict[Pos, int] = field(default_factory=dict)   # tunnel turns at each vein square
    earthquake_tries: int = 0         # Earthquake breakouts tried on this level
    earthquake_after: int = 0         # step before the next Earthquake breakout try
    known: int = 0
    since_progress: int = 0
    scum: bool = False
    stall_reported: bool = False
    # (position, glyph) -> ("creature" | "item", name), from looking or being attacked
    identified: dict[tuple[Pos, str], tuple[str, str]] = field(default_factory=dict)
    looked: set[tuple[Pos, Pos]] = field(default_factory=set)   # (from, at): look once
    dead_frontier: set[Pos] = field(default_factory=set)   # stood on; revealed nothing
    explore_trail: list[Pos] = field(default_factory=list)  # where the last explore steps were decided
    stationary: dict[Pos, Creature] = field(default_factory=dict)   # never move: still there unseen
    retreat_to: Pos | None = None   # the staircase the current retreat runs for
    unseen_until: int = 0           # step before which an unseen attacker may still be there
    near_until: int = 0             # step before which a creature seen close may still follow
    groped: set[Pos] = field(default_factory=set)   # unknown squares already stepped into
    slowed: set[tuple[str, int, str]] = field(default_factory=set)   # creatures a Wand of Slow Monster was aimed at
    confused: set[tuple[str, int, str]] = field(default_factory=set)   # ... Confuse Monster
    slept: set[tuple[str, int, str]] = field(default_factory=set)      # ... Sleep Monster
    area_staff_after: int = 0                                          # step of the next area staff
    staffs_used: set[str] = field(default_factory=set)                 # the scouting staffs used here
    cure_after: int = 0                                                # step of the next Staff of Curing
    detect_invis_after: int = 0                                        # ... Staff of Detect Invisible
    felt: set[Pos] = field(default_factory=set)   # unknown squares a move into went nowhere: walls in the dark
    glyphs: dict[Pos, str] = field(default_factory=dict)   # unidentified glyphs seen, on screen or not
    retreat_path: set[Pos] = field(default_factory=set)   # tiles the current retreat crossed
    retreat_failed: bool = False    # it doubled back: stand and fight until it ends
    retreat_from: Pos | None = None  # where the last retreat step was taken from
    retreat_stuck: int = 0          # retreat steps taken from there that left the bot there (RETREAT_STUCK)
    bumped: dict[Pos, int] = field(default_factory=dict)   # tile -> step it is blocked until
    collected: set[Pos] = field(default_factory=set)   # tiles a pickup was tried on, or given up
    chests: dict[Pos, dict[str, int]] = field(default_factory=dict)   # chest work: searches, disarms, opens, trapped, done
    chest_action: tuple[Pos, str] | None = None   # the last chest command, read by its messages
    collect_walks: dict[Pos, int] = field(default_factory=dict)   # walk decisions toward each
    slow_seen: dict[Pos, int] = field(default_factory=dict)   # slow creature tile -> step last seen
    drainers_seen: dict[Pos, int] = field(default_factory=dict)   # drainer tile -> step last seen
    paralyzers_seen: dict[Pos, int] = field(default_factory=dict)   # paralyser tile -> step last seen
    loop_blocks: dict[Pos, int] = field(default_factory=dict)   # tile -> times it ended an oscillation here
    breeders_seen: dict[Pos, int] = field(default_factory=dict)   # breeding creature tile -> step last seen
    blockers_seen: dict[Pos, int] = field(default_factory=dict)   # unengaged creature tile -> step last seen
    still: dict[Pos, tuple[str, int]] = field(default_factory=dict)   # creature tile -> (glyph, step first seen there)
    kinds: dict[str, float] = field(default_factory=dict)   # glyph -> worst creature_danger seen beside (Genocide)
    up_target: Pos | None = None   # the up staircase a walk up is committed to
    paid: int | None = None        # step of the last kill or creature worth hunting here (HUNT_QUIET_STEPS)
    marks: dict[Pos, int] = field(default_factory=dict)   # where a creature worth hunting was last seen -> step (hunt)
    down_to_climb: bool = False    # no way up found here: the walk to the down stairs is kept
    route: list[Pos] = field(default_factory=list)   # the path a walk to a staircase keeps (committed_step)
    clear_target: Pos | None = None   # the blocker clear_way is walking to
    clear_waits: dict[Pos, int] = field(default_factory=dict)   # blocker tile -> steps waited for it
    lit_at: Pos | None = None         # where a light spell was last cast, lightless
    clear_skip: dict[Pos, int] = field(default_factory=dict)   # blocker tile -> step it may be chosen again
    clear_approaches: dict[Pos, int] = field(default_factory=dict)   # paralysing blocker tile -> approaches
    casters: dict[tuple[str, int], int] = field(default_factory=dict)   # caster kind -> step last seen or heard
    scouted_at: int | None = None     # the step Detect Evil (or Detect Monsters) was last cast here
    scouted_view: Pos | None = None   # ... and the view's origin then (zp_view_x/y)
    heard_burst: bool = False         # "You hear a door burst open!" since the last scouting
    deadly: Pos | None = None         # where a creature that could kill from full HP in one breath was seen
    deadly_oneshot: bool = False      # True when a single breath/turn burst could kill from full HP
    deadly_jump: Pos | None = None    # the deadly creature already teleported away from (leave_deadly)
    balrog_seen: int | None = None    # step the Balrog was last in view on this level (resist_fire, balrog_fight)
    balrog_pos: Pos | None = None     # where it was then, walked back to while the fight can go on (balrog_fight)
    iggy_floor: bool = False          # Evil Iggy observed instead of the catalog's alternative Balrog placement
    breath: tuple[int, int] | None = None   # (step, HP lost) of the last breath taken
    breaths_taken: int = 0            # breaths taken on this level (BREATHS_TO_LEAVE)
    caught: int = 0                   # Teleport Selfs cast after a phase landed back in contact (CAUGHT_TO_LEAVE)
    breather: tuple[int, int] | None = None # (step last seen, biggest turn's burst) of the breathers seen
    # Each burst by the elements that divide it (none: a spell or an unknown
    # breath, unresisted) -> (step last seen, biggest turn's worth): one
    # unresisted breather no longer hides what resisting does to the others
    # (review, 2026-11-08).
    breathers: dict[frozenset[str], tuple[int, int]] = field(default_factory=dict)
    find_traps_after: int = 0       # step before which Find Hidden Traps/Doors is not cast again (M5f)
    exercise_after: int = 0         # step before which no spell is tried for its effect again (M7)
    summoned: int | None = None     # step a creature on this level was last heard summoning help (M7)
    phased: int | None = None       # step of the last short phase (Phase Door, scroll or spell)
    rested: int | None = None       # HP + mana at the last town rest before Word of Recall (recall_trip)
    rest_strikes: int = 0           # ... town rests since that gained nothing (TOWN_REST_STRIKES)
    last_threat: Pos | None = None   # where the nearest creature that could reach the player was last seen
    seen: list[int] | None = None    # tile types as last seen: the game forgets unlit floor
    prev_raw_types: list[int] | None = None
    prev_blind: bool = False
    restock_done: bool = False       # restock scum cap spent on this town visit: leave town


class Brain:
    def __init__(self, goal: Goal, name: str = "BOT") -> None:
        self.goal = goal
        self.name = name
        self.rolls = 0                         # stat rolls seen at chargen
        self.level = LevelMemory()
        self.last_dlvl: int | None = None
        self.last_xp = 0
        self.pending: int | None = None        # answer for the next direction prompt
        self.messages = ""                     # the latest screen's message lines
        self.prompt_messages = ""              # message lines seen on prompt screens since the last command screen
        self.seen_messages = ""                # this command screen's messages and the -more- screens' before it
        self.command_steps: list[int] = []     # recent command stops; item/book prompts do not age caster warnings
        self.pending_item: int | None = None   # answer for the next item prompt
        self.eat_listing = False               # a meal's food list is wanted (eat_prompt)
        self.pack_check_due = False            # a meal eaten: list the pack (check_pack)
        self.listing_pack = False              # the inventory list is on screen next
        self.waited = 0                        # first-strike waits for the current target
        self.unseen_attack = False             # attacked this turn with nothing in view
        self.attacked = False                  # attacked this turn (any message naming an attack)
        self.trail: list[Pos] = []             # recent command-stop positions (oscillation check)
        self.loop_trail: list[Pos] = []        # recent move positions (longer-circuit check)
        self.no_food = False                   # "You have no food." until food is bought or picked up
        self.shopped = False                   # done shopping on this town visit
        self.potions_done = False              # done at the Temple on this town visit
        self.magic_done = False                # done at the Magic Shop on this town visit
        self.poisoned = False                  # "You feel poisoned." until "You feel better." (M5f)
        self.poison_shown = False              # the status line has shown "Poisoned" (core/6502/ui_status.s, 2026-11-10)
        self.market_done = False               # done at the Black Market on this town visit
        self.restock_scums = 0                 # trips to DL1 and back for a restock (RESTOCK_SCUMS)
        self.identify_fails = 0                # Identify casts failed running (IDENTIFY_FAIL_STREAK)
        self.identify_after = 0                # no Identify cast before this step
        self.restock_scumming = False          # on one: Word of Recall straight back to town
        self.alchemist_done = False            # done at the Alchemy shop on this town visit
        self.armoury_done = False              # done at the Armoury on this town visit
        self.weapons_done = False              # done at the Weaponsmith on this town visit
        self.weapon = STARTING_WEAPON          # (kind, to-dam) wielded or bought to wield
        self.launcher: str | None = None       # the launcher carried (M5d)
        self.more_junk = False                 # the last pack listing showed more than the item dropped
        self._moves_steps: int | None = None   # the speed steps self._moves_cache was made for
        self._moves_version: int = -1
        self._moves_cache: dict[tuple[str, int], float] = {}
        self._sealed_tick: dict[tuple[int, int, int], bool] | None = None
        self.motion = knowledge.MotionLore()
        self.regroup = False                   # a twin stack just dropped: pick it up again
        self.regrouped: set[str] = set()       # items dropped to join their twin, once each
        self.missiles = {"shots": 0, "kills": 0}   # launcher shots and the kills they made (M7, §23.7)
        self.fired = False                     # the last command was a shot: its news is on this screen
        self.wielding_launcher = False         # ... and wielded, the melee weapon in the pack or secondary slot
        self.secondary_armed = False           # alternate weapon lives in EQUIP_SECONDARY (SHIFT+X swaps in 1 turn)
        self.secondary_stage: str | None = None
        self.secondary_blocked = False
        self.melee_stowed = False              # melee stays in EQUIP_SECONDARY after launcher upgrade while wielding
        self.last_exchange: str | None = None
        self.ammo = 0                          # shots for it carried
        self.magic = Magic(goal.klass)         # spells known and the cast in progress (M5b; Mage books M5d)
        self.clvl = 1                          # character level at the last command screen
        self.max_clvl = 0                      # highest character level reached
        self.adjacent: list[Creature] = []     # creatures beside the player this step (fight_odds)
        self.armour = dict(STARTING_ARMOUR.get(goal.klass, {"ICAT_CLOAK": 1}))    # armour slot -> AC worn or bought to wear
        self.to_wear: list[str] = []           # bought, not yet worn or wielded
        self.gear: dict[str, tuple[str, object]] = {}   # store name -> what buying it changes
        self.wearing_name: str | None = None   # picked from the pack, awaiting the game's wear result
        self.cursed_equipment = False
        self.recall = 0                        # Word of Recall scrolls carried
        self.recalling = False                 # read one; the yank comes in 15-29 turns
        self.max_dlvl = 0                      # deepest level reached (where recall returns)
        self.trip_dlvl = 0                     # deepest level since the last time in town
        self.map_scale = 1.0                   # the level's area against the C64's (food_reserve)
        self.at_store: int | None = None       # store the last walk into town led to
        self.clw = 0                           # Cure Light Wounds potions carried
        self.equip_checked = True              # the armour worn known (a new character's kit) or read since the last town
        self.listing_equipment = False         # the 'E' list is up: read it (prompt)
        self.armour_hits = 0                   # "is damaged!" messages since the armour was last read
        self.stat_max: dict[str, int] | None = None   # each stat's highest value seen; None: never read
        self.stat_cur_max: dict[str, int] | None = None   # each raw stat byte's highest value seen
        self.gains: dict[str, int] = {}        # potions of gain stat carried, by name
        self.restores: dict[str, int] = {}     # Restore <stat> potions carried, by name
        self.drained: set[str] = set()         # stats read below their highest (track_stats)
        self.drainers: set[str] = set()        # creatures whose blows drained experience (DRAIN_BLOW)
        self.stat_now: dict[str, int] = {}     # each stat as the status lines last read it
        self.restore_due = False               # a stat is drained: buy and drink Restoration
        self.enchant_scrolls = 0               # Scrolls of Enchant Armor carried (read in town)
        self.ac_seen = 0                       # the status line's AC, last seen in the dungeon or town
        self.gold_seen = 0                     # ... and its gold
        self.jewels: dict[str, int] = {}       # "Ring"/"Ring2"/"Amulet" -> the worn one's jewel_value (0 for none)
        self.jewel_names: dict[str, str] = {}  # ... and its name
        self.armour_names: dict[str, str] = {}  # armour slot -> the name worn (resistance armour)
        self.worn_resists: frozenset[str] = frozenset()   # breath elements the gear worn resists
        self.resist_heat = 0                   # Potions of Resist Heat carried
        self.heroism = 0                       # Potions of Heroism carried
        self.extra = {kind: 0 for kind in EXTRA_ITEMS}   # Super Heroism, Invulnerability, Protect from Evil carried
        self.invulnerable_until = 0            # step before which the last Invulnerability still holds
        self.protect_until = 0                 # ... and Protection from Evil
        self.restore_mana = 0                  # Potions of Restore Mana carried
        self.heroic_until = 0                  # step before which the last Heroism still holds
        self.resist_cold = 0                   # ... and of Resist Cold
        self.strong = {CCW: 0, CSW: 0, HEALING: 0}   # stronger healing potions carried (tactic strong_potions)
        self.phase = 0                         # Phase Door scrolls carried
        self.teleports = 0                     # Scrolls of Teleportation carried
        self.mapping_scrolls = 0               # Scrolls of Magic Mapping carried
        self.remove_curse_scrolls = 0
        self.neutralize = 0                    # Neutralize Poison potions carried
        self.shop_buys = 0                     # purchases started on this town visit
        self.store_letter: str | None = None   # item letter for the next "Buy which item?"
        self.pending_look: tuple[Pos, str] | None = None   # glyph the last look aimed at
        self.look_cursor: Pos | None = None
        self.look_steps = 0
        self.look_message = ""
        self.aimed: tuple[Pos, str] | None = None   # glyph the last bolt, shot or flask was aimed at
        self.food = STARTING_FOOD              # foods carried, as a player counts them:
                                               # starting kit, +bought/picked up, -eaten
        self.buying: str | None = None         # store item named by the last B)uy
        self.refused_item: str | None = None   # what the last full-pack refusal was for
        self.bought: str | None = None         # purchase counted, undone if the store objects
        self.typing: list[int] = []            # haggle offer keys still to type
        self.lamp = False                      # wearing a Brass Lantern
        self.lamp_packed = False               # bought a lantern, not yet worn
        self.oil = 0                           # flasks of oil carried
        self.torches = STARTING_TORCHES        # spare torches carried
        self.light_left = TORCH_TURNS          # estimated turns of light (steps overcount)
        self.picked_light: int | None = None   # turns in the light just picked to wear
        self.last_stats = (10, 10)             # STR and DEX last read from the status lines
        self.dark = False                      # the light has gone out
        self.drain_hp: int | None = None       # HP at the last command step (note_drain)
        self.on_item_after: dict[str, int] = {}   # item spell -> step it is next exercised (ON_ITEM_RETRY)
        self.rechargeable = False              # a staff or wand bought for Recharge (RECHARGEABLE)
        self.wands: dict[str, int] = {}        # wand or staff -> charges known to be left
        self.hasted = False                    # "You feel yourself moving faster." until "... slow down."
        self.recharge_scrolls = 0              # Scrolls of Recharging carried
        self.weapon_scrolls = 0                # Scrolls of Enchant Weapon carried
        self.recharge_target: str | None = None   # the wand or staff a Scroll of Recharging was read for
        self.unknown: collections.Counter[str] = collections.Counter()   # unidentified items carried, by flavour
        self.identifying: str | None = None    # the unknown item an Identify was cast on
        self.identify_scrolls = 0              # Scrolls of Identify carried
        self.picking_next: str | None = None   # the item a second prompt asks for (a Scroll of Identify's)
        self.dark_hops = 0                     # down-and-back hops tried in the dark (DARK_HOPS)
        self.last_aimed: str | None = None     # the wand or staff last aimed or used
        self.last_heal: tuple[int, int | None] = (0, None)   # HP and step of the last heal prayed
        self.heals_losing_until = 0            # step until which heals in contact count as losing
        self.picking: str | None = None        # item to pick at the next item prompt (wear, throw)
        self.listed = False                    # the wear prompt's item list is showing
        self.resupply_after = 0                # step before which town is not worth a trip
        self.recall_trip_after = 0             # ... for Word of Recall alone (the Alchemist may have none)
        self.recall_wait = RESTOCK_WAIT        # doubled each time a visit leaves without one
        self.climb_hops = 0                    # down-to-climb-back hops since it last got higher
        self.recall_look_after = 0             # stuck with no Recall counted: when to look in the pack again
        self.climb_from: int | None = None     # the level those hops began on
        self.gear_trip_after = 0               # ... for armour and weapons alone
        self.gear_trip_gold = GEAR_TRIP_GOLD   # gold that makes a trip for armour and weapons worth it
        self.restock_trip_after = 0            # ... for strong potions and Phase Door alone
        self.restock_scum_after = 0            # cooldown after scum_cap ends so DL1 bounces don't restart 50 scums
        self.healing_scum_after = 0            # cross-trip cooldown after fruitless clvl < 40 Healing scums
        self.healing_scum_misses = 0           # consecutive fruitless Healing scum bursts below clvl 40
        self.restock_wait = GEAR_TRIP_WAIT     # ... doubled by each visit that left without them
        self.trip_had_escape = False           # left town carrying Scroll or Staff of Teleportation
        self.trip_had_phase = False            # left town carrying > PHASE_DRAINER_KEEP Phase Door scrolls
        self.trip_had_life_restore = False     # left town carrying Restore Life Levels
        self.gear_wait = GEAR_TRIP_WAIT        # gear_trip_after's wait, doubled by each visit that bought no gear
        self.gear_bought = False               # armour or a weapon bought on this town visit
        self.book_trip_after = 0               # ... for a prayer book alone
        self.book_wait = GEAR_TRIP_WAIT        # ... doubled by each visit that left without the book
        self.books_owned = {books_for(goal.klass)[0]} if self.book_levels() is not None else set()
        self.book_next: str | None = None      # the book wanted at the Temple this visit
        self.chant_until = 0                   # step until which Chant is counted on
        self.search_mode_after = 0             # step before which search mode is not turned on again
        self.pack_full = False                 # the game said "Your pack is full."
        self.too_heavy = False                 # ... or "You can't carry that much weight." (TOO_HEAVY)
        self.headroom_shed = False             # ... or too little room kept (drop_junk)
        # The weight carried, as a player reckons it from the lists and the
        # manual's weights (carried_weight); the game shows no total.
        self.pack_listed: list[tuple[str, int]] | None = None   # the last full pack list
        self.worn_listed: list[str] | None = None                # the last equipment list
        self.weight_added = 0                  # tenths gained since that pack list (credit)
        self.str_code: int | None = None       # STR as the game keeps it, 3-118 (18/xx = 18+xx)
        self.body_weight = 0                   # lb, the character sheet's
        self.food_pickup: Pos | None = None    # a food pickup just tried here
        self.food_refused: Pos | None = None   # food the weight limit refused, lying here
        self.room_for_food = False             # a drop under way to make room for it
        self.room_made = False                 # ... done: back to the food
        self.str_drained_ever = False          # STR drained once: RESTORE_STR_DRAINED carried
        self.nothing_to_shed = False           # the tiers left nothing to drop for the weight
        self.food_weight_refused = False       # food refused for the weight (store or floor)
        self.taking_off: str | None = None     # a worn piece being taken off (take_off_for_food)
        self.takeoff_keep = False              # ... into the pack, not dropped: a ring swapped hands (wear)
        self.con_cur: int | None = None        # CON as played, from memory (PL_CON_CUR)
        self.balrog_hp_short = 0               # max HP short of the Balrog's line (balrog_ready), Balrog-bound
        self.drop_name: str | None = None      # ... then dropped by name (drop_prompt)
        self.refused_at: str | None = None     # the store whose sale the full pack refused
        self.dropping = False                  # a drop prompt is open for junk
        self.drop_after = 0                    # step before which no junk is looked for again
        self.hops = 0                          # restock hops since supplies were last found
        self.afraid = 0                        # turns the player is too afraid to melee
        self.chased = False                    # attacked this turn by a creature faster than the player
        self.standing = False                  # hurt, stairs too far to run for: fight this turn
        self.last_move: tuple[Pos, Pos] | None = None   # (from, to) of the last movement decision
        self.last_run: tuple[int, int] | None = None   # direction of the last explore run (run_or_move)
        self.last_attack: tuple[Pos, str] | None = None   # (tile, glyph) the last fight aimed at
        self.items_seen: dict[Pos, tuple[str, str]] = {}   # identified items on screen: (glyph, name)
        self.recent_attacker: str | None = None   # attacker named since the last command screen
        self.recent_blow = False                  # and a blow among its attacks (knowledge.blow)
        self.last_hp: int | None = None        # HP on the previous command screen
        self.rest_hp: int | None = None        # HP when the last decision was to rest (tactic drain)
        self.draining = 0                      # rests in a row that lost HP with nothing attacking
        self.blind_until = 0                   # step before which no scroll is read: the game refused one, blind
        self.fight_loss: dict[str, int] = {}   # creature name -> HP lost to it, not yet slain
        self.tough: dict[str, int] = {}        # creature name -> character level it beat the bot at
        self.paralyzers: set[str] = set()      # creatures, by name, whose touch has paralysed the bot
        self.last_pos: Pos | None = None       # the position on the last command screen (TELEPORT_JUMP)
        self.collect_to: Pos | None = None     # the item tile being walked to
        self.created_food: Pos | None = None   # where Create Food just left a ration
        self.positions: list[Pos] = []         # the last command-stop positions, newest last (caution)
        self.general_bought = False            # something bought at the General Store this visit
        self.general_gold = -1                 # gold at the last General Store visit that bought nothing
        self.noted_messages = ""               # message rows last counted (food, light)
        self.noted_on_prompt = False           # ... and whether on a prompt screen
        self.events: list[str] = []            # bot-quality events for the session (stalls)
        self.kills: list[str] = []             # creatures slain since the session last took them
        self.kill_messages = ""                # the command screen's messages the kills were read from
        self.met: list[str] = []               # creatures named or looked at since the session last took them

    def state(self) -> dict[str, object]:
        """JSON-serializable state saved beside snapshots."""
        return {"last_dlvl": self.last_dlvl, "last_xp": self.last_xp,
                "scum": self.level.scum, "since_progress": self.level.since_progress}

    def decide(self, obs: Observation, view: View | None) -> Decision:
        messages = message_text(obs)
        self.finish_wear(messages, obs.mode == Mode.COMMAND)
        self.messages = messages
        fear_news = self.track_fear(messages)   # on every screen: -more- too (round 14)
        if "Your spell fails." in messages:
            if self.magic.last == CHANT:
                self.chant_until = 0           # not chanted: pray it again
            elif self.magic.last == BLIND:
                self.level.blind_until = 0
            elif self.magic.last == IDENTIFY:
                self.identify_failed(obs)
        self.magic.note(messages)
        if self.magic.lost_book is not None:
            self.books_owned.discard(self.magic.lost_book)
            if self.magic.books and self.magic.lost_book in self.magic.books:
                self.magic.books = None   # the book prompt's order changed: read it again
            self.magic.lost_book = None
        self.magic.watch_cast(obs)
        if ("No charges left." in messages or "The staff is empty." in messages) and self.last_aimed is not None:
            # A staff says so in its own words (core/huffman_data.s
            # PIW_STAFF_EMPTY): a clvl 40 Half-Orc Priest at 26 HP used its
            # empty Staff of Teleportation beside the Balrog, believed
            # charged, and died before Word of Recall (C64 Balrog, 2026-11-23).
            self.wands[self.last_aimed] = 0
        if "drains mana!" in messages:
            self.pack_check_due = True
        if "You have nothing there." in messages and self.magic.last in ON_ITEM:
            # Recharge with no wand or staff: Mages cast Recharge Item I
            # 114,410 times for an effect it cannot show (C128, 2026-11-04).
            self.on_item_after[self.magic.last] = obs.step + ON_ITEM_RETRY
        if "You have nothing there." in messages and self.picking is not None and not ITEM_PROMPT.search(message_text(obs)):
            self.nothing_carried()
        if "You have nothing there." in messages and self.dropping and not ITEM_PROMPT.search(message_text(obs)):
            self.nothing_to_shed = self.nothing_to_shed or self.too_heavy
            self.dropping = self.pack_full = self.more_junk = self.too_heavy = self.headroom_shed = False
            self.food_refused = None if self.room_for_food else self.food_refused
            self.room_for_food = False
            self.drop_name = None
            self.pack_listed = []
            self.drop_after = obs.step + DROP_RETRY
        if obs.mode == Mode.COMMAND and len(obs.rows) > 23:
            # The status line's "Poisoned" (VMS prt_poisoned): once a build has
            # shown it, its absence on a command screen is the poison's end.
            shown = "Poisoned" in status_states(obs)
            self.poison_shown = self.poison_shown or shown
            if self.poison_shown:
                self.poisoned = shown
        if not self.poison_shown and ("You feel poisoned." in messages or "poisons you." in messages):
            self.poisoned = True
        elif not self.poison_shown and "You feel better." in messages and (self.last_hp is None or obs.hp <= self.last_hp):
            # The poison's end, not a heal: a 5-14 HP heal says "You feel
            # better." too (core/6502/player_heal_feedback.s, VMS hp_player), and
            # Cure Light Wounds cures no poison. Poisoned characters drank or
            # prayed one, took themselves for cured, rested or walked on and
            # died holding potions (build queue, 2026-11-10: 6 of 9 poison
            # deaths).
            self.poisoned = False
        # An attack shown only behind -more- (while paralysed) still counts on
        # the next command screen, which may say no more than "You can move
        # again." (M4 round 51: seeds 1006, 1007 rested beside a White
        # Mushroom patch until it killed them).
        self.recent_attacker = knowledge.attacker(messages) or self.recent_attacker
        self.recent_blow = self.recent_blow or knowledge.blow(messages)
        # On every screen: a paralysis shows only behind -more-, and a level-36
        # Priest learned nothing from three of them and meleed the Iridescent
        # Beetle until it died (C64 Balrog, 2026-11-08). By touch only: Hold
        # Person reads the same from across the room, and a Sorcerer's would
        # have sent the bot from every 'p' beside it (review, 2026-11-08).
        touch = knowledge.touch_paralyzers()
        self.paralyzers.update(m.group(1) for m in PARALYZES.finditer(messages) if m.group(1) in touch)
        if (obs.mode == Mode.COMMAND and obs.dlvl and not self.dark and obs.abi is not None
                and hasattr(obs.abi, "zp_light_radius") and obs.zp8("zp_light_radius") == 0):
            # Dark around the player, as a player sees it, whatever the
            # messages showed: "Your light has gone out." went unseen, and a
            # level-3 Apple IIe Priest with four spare torches in its pack
            # explored DL1 by a burnt-out one, took every dark corridor mouth
            # for a dead end and searched walls 330,000 steps, starving
            # (build queue, 2026-11-11).
            self.light_left, self.dark = 0, True
        if not (messages == self.noted_messages and self.noted_on_prompt):
            # Food and light news on every screen too: a third message pushes
            # earlier ones behind -more- (review). A screen repeating what a
            # prompt screen just showed is not news; repeats between command
            # screens are (two pickups in a row read the same).
            self.count_food(messages)
            self.track_light(messages)
            if any(m in messages for m in LIFE_DRAINED):
                self.drained.add(LIFE)
                # Another attacker can share the drain's message screen.
                self.drainers.update(name for name in DRAIN_BLOW.findall(messages)
                                     if not knowledge.uses_catalog() or name not in knowledge.creature_levels()
                                     or name in knowledge.drainer_names())
                self.level.drained_bare = self.level.drained_bare or not self.restores.get(RESTORE_LIFE)
                self.level.drains += 1
            if "You feel yourself moving faster." in messages:
                self.hasted = True
            if "You feel yourself slow down." in messages:
                self.hasted = False
            for name in RECHARGED.findall(messages):
                self.wands[name] = max(1, self.wands.get(name, 0))   # how many: the next list shows
            if "There is a bright flash of light." in messages and self.recharge_target is not None:
                self.wands.pop(self.recharge_target, None)           # the recharge destroyed it
            if RECHARGED.search(messages) or "There is a bright flash of light." in messages:
                self.recharge_target = None
            if any(refusal in messages for refusal in PACK_REFUSALS):
                self.pack_full = True
                self.too_heavy = self.too_heavy or TOO_HEAVY in messages
                if TOO_HEAVY in messages and self.food_pickup is not None and obs.dlvl:
                    self.food_refused, self.room_made = self.food_pickup, False   # make_room_for_food
                    self.food_weight_refused = True
            if " is damaged!" in messages:
                # Acid takes one from a worn piece's to-AC (VMS minus_ac): the
                # armour counted at purchase stayed, and level-26+ characters
                # went about at AC 4 in [14,-14] plate with 284,000 gold
                # (2026-11-06).
                self.armour_hits += 1
                self.equip_checked = False
            self.track_missiles(messages)
        self.noted_messages, self.noted_on_prompt = messages, obs.mode != Mode.COMMAND
        if obs.mode != Mode.COMMAND:
            # A breath shown only behind -more- counts at the next command
            # screen: mid-fight it seldom reaches that screen, and two
            # level-37 Priests took a Mature Red Dragon's 160 that way,
            # unresisted and unremembered, and died to the next (C64 Balrog,
            # 2026-11-09).
            if obs.mode != Mode.LOOK:
                self.prompt_messages = (self.prompt_messages + " " + messages)[-PROMPT_MESSAGES_KEPT:]
            return self.prompt(obs)
        assert view is not None
        self.command_steps = (self.command_steps + [obs.step])[-(CASTER_JUST_CAST + 1):]
        self.track_stats(obs)
        if obs.abi is not None and hasattr(obs.abi, "zp_eff_speed"):
            self.hasted = 1 < obs.zp8("zp_eff_speed") < 128
        if obs.dlvl and "You create food." in messages:
            self.created_food = view.pos
        self.pending = self.pending_item = self.picking = None   # their prompts are past
        self.look_cursor = None
        self.look_steps = 0
        self.food_pickup = None                                   # its message is past too
        self.eat_listing = False
        self.magic.watch_cast(obs, (len(view.tiles_of(TYPE_TRAP)),
                                    len(view.tiles_of(TYPE_DOOR_CLOSED) | view.tiles_of(TYPE_DOOR_OPEN)),
                                    len(view.stairs_up() | view.stairs_down())))
        if self.fired and re.search(r"dies|destroyed|slain", messages):
            self.missiles["kills"] += 1
        self.fired = False
        if self.aimed is not None:
            # A bolt that reached nothing says nothing, a flask "flies away":
            # no creature stood there, whatever the glyph was taken for. A
            # '$' identified as Creeping Coins stayed one after they moved or
            # died, and Mages cast 14,805 Magic Missiles at floor gold (M5f
            # round 9), out of mana and oil for the next Kobold.
            target, self.aimed = self.aimed, None
            if "flies away" in messages or not HIT_NEWS.search(messages):
                self.level.identified[target] = ("item", "nothing there")
                self.level.blockers_seen.pop(target[0], None)
            elif re.search(r"dies|destroyed|slain", messages):
                self.level.blockers_seen.pop(target[0], None)
        self.clvl = obs.clvl
        self.max_clvl = max(getattr(self, "max_clvl", 0), obs.clvl)
        self.book_next = self.book_wanted(obs)
        self.standing = False
        self.track(obs, view)
        dark_prev = {p for p in self.motion.prev_creatures
                     if view.inside(*p) and view.type_at(*p) == UNKNOWN}
        if self.level.prev_blind:
            unseen_prev = {p for p in view.creatures if p != self.motion.prev_pos}
        elif self.level.prev_raw_types is not None and len(self.level.prev_raw_types) == len(view.types):
            unseen_prev = {p for p in view.creatures
                           if p != self.motion.prev_pos
                           and self.level.prev_raw_types[p[1] * view.cols + p[0]] == UNKNOWN}
        else:
            unseen_prev = set()
        self.level.prev_raw_types = list(view.types)
        self.level.prev_blind = "Blind" in status_states(obs)
        self.remember_tiles(view)
        # Rough time: search mode spends two turns a step. Never below none:
        # the count ran to -133,633 with the torch still lit (no "gone out"
        # came), and deep, where the light carried is weighed, the four spare
        # torches never made up for it: a level-7 Half-Troll Warrior went up
        # from DL1 on arrival 861 times in 100,000 steps (C64 build queue,
        # 2026-11-09).
        self.light_left = max(0, self.light_left - (2 if "Search" in status_states(obs) else 1))
        if self.afraid and not fear_news:
            self.afraid -= 1
        attacker, self.recent_attacker = self.recent_attacker, None
        blow, self.recent_blow = self.recent_blow, False
        seen_messages, self.prompt_messages = self.prompt_messages + " " + messages, ""
        self.seen_messages = seen_messages
        self.note_kills(seen_messages)
        if DOOR_BURST in seen_messages:
            self.level.heard_burst = True
        if HEROIC in seen_messages:
            self.heroic_until = obs.step + HEROISM_TURNS
        if INVULNERABLE in seen_messages:
            self.invulnerable_until = obs.step + INVULN_TURNS
        if PROTECTED in seen_messages:
            self.protect_until = obs.step + PROTECT_TURNS * max(obs.clvl, 1)
        named = knowledge.creatures_named(seen_messages)
        self.met.extend(named)
        if obs.dlvl >= BALROG_DLVL and BALROG in named:
            self.level.balrog_seen = obs.step
        if self.goal.name == "balrog" and obs.dlvl >= BALROG_DLVL and knowledge.uses_catalog():
            balrog = knowledge.kinds_by_name().get(BALROG)
            if self.level.balrog_seen is not None or any((c.glyph, c.level) == balrog for c in view.creatures.values()):
                self.level.iggy_floor = False
            elif "Evil Iggy" in named or any(c.name == "Evil Iggy" for c in view.creatures.values()):
                self.level.iggy_floor = True
        if BREATHES.search(seen_messages) and self.last_hp is not None and self.last_hp > obs.hp and obs.dlvl:
            element = BREATH_ELEMENT.search(seen_messages)
            self.note_breath(obs, view, self.last_hp - obs.hp, element.group(1) if element else None)
        self.note_toughness(obs, attacker, messages)
        if self.last_attack is not None and self.last_attack[0] == view.pos:
            # The attack walked onto the tile: nothing was there (round 20).
            self.level.identified[self.last_attack] = ("item", self.last_attack[1])
        self.last_attack = None
        self.remember_glyphs(view)
        self.identify(view, messages, attacker)
        jumped = self.last_pos is not None and chebyshev(self.last_pos, view.pos) > TELEPORT_JUMP
        magic_teleport = (self.last_pos is not None and chebyshev(self.last_pos, view.pos) > 1
                          and self.last_run is None
                          and (self.magic.last in (TELEPORT_SELF, PORTAL) or self.last_aimed == TELEPORT_STAFF)
                          and "Your spell fails." not in seen_messages)
        self.motion.observe(
            obs, view,
            seen_messages=seen_messages,
            attacker=attacker,
            blow=blow,
            speed_steps=self.speed_steps(),
            hasted=self.hasted,
            teleported=jumped or magic_teleport,
            confused=self.level.confused,
            slept=self.level.slept,
            dark_prev=dark_prev,
            unseen_prev=unseen_prev,
        )
        self.chased = attacker is not None and self.motion.is_fast_name(attacker, self.speed_steps())
        self.remember_stationary(view)
        self.note_breathers(obs, view)
        short_teleport = magic_teleport and self.level.breath is not None and self.level.breath[0] < obs.step
        if jumped or short_teleport:
            # Teleported (Portal, Teleport Self, a staff): the breath taken unseen is behind.
            # A level-36 Priest cast Portal five times running on its memory and
            # had no mana left for the dragon that found it (C64, 2026-11-08).
            self.level.breath = None
        self.last_pos = view.pos
        # Slow creatures not worth a fight are kept at a distance like the
        # stationary ones: explore stepped back beside retreated-from coins
        # every other turn (M4 round 46, seed 1002). By kind, not glyph: a
        # White Worm mass shares 'w' with the faster Giant Purple Worm, and a
        # Half-Elf Ranger walked away from worms and straight back on the path
        # to the stairs until the colony bred around it (M5 regression, seed 1006).
        slow = {p for p, c in view.creatures.items()
                if self.slow(c) and not self.coins_worth_it(c, obs)}
        self.level.slow_seen.update(dict.fromkeys(slow, obs.step))
        for pos in [p for p in self.level.slow_seen if p not in view.creatures and chebyshev(p, view.pos) <= 1]:
            del self.level.slow_seen[pos]   # beside it and nothing there: gone
        view.remembered = {p for p, seen in self.level.slow_seen.items()
                           if obs.step - seen < SLOW_AVOID and p not in view.creatures}
        if (self.goal.threat_depth and obs.clvl >= RESTORE_LIFE_LEVEL
                and not (self.balrog_bound() and obs.dlvl >= BALROG_DLVL)):
            drainers = {p for p, c in view.creatures.items() if self.drainer(c)}
            self.level.drainers_seen.update(dict.fromkeys(drainers, obs.step))
            for pos in [p for p in self.level.drainers_seen
                        if p not in view.creatures and chebyshev(p, view.pos) <= 1]:
                del self.level.drainers_seen[pos]
        if self.free_action():
            paralyzers: list[Pos] = []
            self.level.paralyzers_seen.clear()
        else:
            paralyzers = self.paralyzers_in_view(view)
            new_paralyzer = any(p not in self.level.paralyzers_seen for p in paralyzers)
            self.level.paralyzers_seen.update(dict.fromkeys(paralyzers, obs.step))
            for pos in [p for p in self.level.paralyzers_seen
                        if p not in view.creatures and chebyshev(p, view.pos) <= 1]:
                del self.level.paralyzers_seen[pos]
            if new_paralyzer:
                self.level.route = []
        if jumped or magic_teleport:
            self.level.route = []
        # How long each creature has stood where it is: one seen on a square
        # not recorded for its kind moved, and so may every one of its kind.
        moved = {c.glyph for p, c in view.creatures.items() if self.level.still.get(p, ("",))[0] != c.glyph}
        for pos in [p for p, (glyph, _) in self.level.still.items() if glyph in moved]:
            del self.level.still[pos]
        for p, c in view.creatures.items():
            self.level.still.setdefault(p, (c.glyph, obs.step))
        breeders = knowledge.breeder_kinds()
        self.level.breeders_seen.update(dict.fromkeys(
            [p for p, c in view.creatures.items() if (c.glyph, c.level) in breeders], obs.step))
        # A nest out of sight is still there, avoided as a slow creature is:
        # steering the path only while in view, rats sent a level-19 Warrior
        # east and back west along one DL1 corridor, 79 times in 1,000 steps
        # (C128, 2026-11-06).
        view.remembered |= {p for p, seen in self.level.breeders_seen.items()
                            if obs.step - seen < SLOW_AVOID and p not in view.creatures and chebyshev(p, view.pos) > 1}
        if obs.dlvl > 0:
            will_hunt = (not self.afraid
                         and (self.goal.want_xp or self.underleveled(obs) or self.standing)
                         and not (self.walking_down(obs) and not self.standing)
                         and not (self.goal.klass == "mage" and obs.clvl < MAGE_MELEE_LEVEL)
                         and (obs.hp >= HUNT_HP * obs.mhp or self.standing)
                         and not self.under_spell(obs, view))
            blockers = {p for p, c in view.creatures.items()
                        if not (will_hunt and self.engageable(c, obs))}
            self.level.blockers_seen.update(dict.fromkeys(blockers, obs.step))
            for pos in [p for p in self.level.blockers_seen
                        if (p not in view.creatures and chebyshev(p, view.pos) <= 1)
                        or (p in view.creatures and p not in blockers)]:
                del self.level.blockers_seen[pos]
            view.remembered |= {p for p, seen in self.level.blockers_seen.items()
                                if obs.step - seen < SLOW_AVOID and p not in view.creatures}
        for c in view.creatures.values():   # what Genocide would wipe out (genocide_key)
            self.level.kinds[c.glyph] = max(self.level.kinds.get(c.glyph, 0.0), self.creature_danger(c, 1, obs))
        if (obs.clvl < BREEDER_LEVEL or obs.mhp < BREEDER_MHP) and len(self.level.breeders_seen) >= BREEDERS_LEAVE:
            # A weak character (below clvl 15, or 100 HP) leaves a breeding level.
            self.level.scum = True
        view.perilous = self.perilous(view, obs)
        if obs.dlvl and self.danger(view.pos, view, obs) > LEAVE_DANGER * max(obs.hp, 1):
            self.level.scum = True   # danger over twice HP: leave the level
        if self.level.since_progress and self.level.since_progress % FORGET_STEPS == 0:
            # Each 500 steps with no progress: forget what was remembered,
            # memories that kept the bot circling are the likeliest culprits.
            # Once, not every step after: cleared each step, a square
            # ``break_oscillation`` blocked was open again at once, and
            # characters walked away from a slow creature and back to the
            # stairs past it 100 times in 1,000 steps (C128, 2026-11-04). The
            # loop counts stay, so a loop that comes back is blocked longer.
            self.level.slow_seen.clear()
            self.level.drainers_seen.clear()
            self.level.paralyzers_seen.clear()
            self.level.blockers_seen.clear()
            self.level.bumped.clear()
            view.remembered = set()
        if obs.mode == Mode.COMMAND and (not self.positions or self.positions[-1] != view.pos):
            self.positions = (self.positions + [view.pos])[-3:]
        burst = knowledge.spell_burst()
        self.level.casters.update(dict.fromkeys(
            [(c.glyph, c.level) for c in view.creatures.values() if burst.get((c.glyph, c.level))]
            + [kind for name in CASTS_A_SPELL.findall(messages)
               if (kind := knowledge.kinds_by_name().get(name)) is not None and burst.get(kind)], obs.step))
        view.hazards = set(self.level.stationary) | {
            p for p, seen in self.level.slow_seen.items() if obs.step - seen < SLOW_MEMORY} | {
            p for p, seen in self.level.drainers_seen.items() if obs.step - seen < SLOW_MEMORY} | {
            p for p, seen in self.level.paralyzers_seen.items() if obs.step - seen < PARALYZER_MEMORY} | set(
            paralyzers)
        if any(self.dangerous(c, obs) for c in view.creatures.values()):
            self.level.scum = True
        if sum((c.glyph, c.level) in knowledge.breeder_kinds() for c in view.creatures.values()) >= BREEDERS_LEAVE:
            # A swarm only grows: leave the level (M5b round 1: a Paladin
            # fought multiplying White Worm masses on DL1 for 3,400 steps).
            self.level.scum = True
        msg_foes = messages
        for trap_msg in TRAP_HIT_MESSAGES:
            msg_foes = msg_foes.replace(trap_msg, "")
        trap_hit = msg_foes != messages
        self.attacked = attacker is not None or any(w in msg_foes for w in ATTACK_WORDS)
        # Unseen: nothing in view, or a named attacker drawn unlike anything in
        # view (M4 round 89: seed 1028 auto-rested under a hidden Novice
        # Priest's wound spells because a Floating Eye was in view).
        # A blow from a kind never drawn (knowledge.invisible_names) comes
        # from beside the player: only a creature there can be it. A White
        # Icky-Thing across the room hid the invisible Clear Icky-Things
        # touching a clvl 2 Ranger, which searched in place from 23 HP to
        # death (build queue, Phase 5, 2026-11-17).
        drawn = knowledge.glyphs_of().get(attacker, frozenset()) if attacker is not None else None
        beside = blow and attacker in knowledge.invisible_names()
        able = {c.glyph for p, c in view.creatures.items() if not beside or chebyshev(p, view.pos) <= 1}
        self.unseen_attack = self.attacked and (not able or (drawn is not None and not drawn & able))
        if self.unseen_attack:
            self.level.unseen_until = obs.step + UNSEEN_STEPS
        near = [p for p in view.creatures if chebyshev(p, view.pos) <= 2] + [
            p for p, g in view.unknown.items() if g in knowledge.creature_glyphs() and chebyshev(p, view.pos) <= 2]
        if near:
            self.level.near_until = obs.step + NEAR_STEPS
        self.note_bump(obs, view)
        view.blocked = (self.level.blocked | (set(self.level.stationary) - set(view.creatures))
                        | {p for p, until in self.level.bumped.items() if until > obs.step})
        if obs.hp < TRAP_HP * obs.mhp:
            view.blocked |= view.tiles_of(TYPE_TRAP)   # a trap could kill (round 20)
        threats = self.threats(view)
        if threats:
            self.level.last_threat = min(threats, key=lambda p: chebyshev(p, view.pos))
        self.adjacent = [c for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1]
        self.note_drain(obs, trap_hit=trap_hit)
        if "You can't see to read!" in messages:
            # Blind: the refusal takes no turn, so reading again repeats it
            # forever while the blindness (a turn timer) never runs down.
            # Five deep runs spent 1.9M of 2M steps re-reading Word of
            # Recall (M7 queue, 2026-11-01). Do something that takes turns.
            self.blind_until = obs.step + BLIND_READ_WAIT
        if "You can see again." in messages:
            self.blind_until = 0
        ghost = (attacker is not None and GHOST_GLYPH in knowledge.glyphs_of().get(attacker, frozenset())
                 and not (self.goal.threat_depth and obs.clvl >= THREAT_DEPTH_FROM
                          and self.restores.get(RESTORE_LIFE, 0) > 0))
        tactics = self.goal.tactics
        if ("summoner" in tactics and "summons help!" in messages) or ("ghost" in tactics and ghost):
            # A ghost strikes from inside the walls, out of reach, and runs
            # down a runner: five characters on DL22-26 died to Banshees
            # holding their potions (same queue). Leave as from a summoner.
            # A summoner out of reach only adds to the fight: three deep
            # deaths on DL19-26 came beside a Magic User summoning again and
            # again (M7 queue, 2026-10-31). Leave the level.
            self.level.summoned, self.level.scum = obs.step, True
        decision = self.choose(obs, view)
        self.rest_hp = obs.hp if decision.layer == "rest" else None
        decision = self.shun_stationary(obs, view, decision)
        decision = self.break_oscillation(obs, view, decision)
        if (decision.key in DIRS.values() or decision.key in RUN_KEYS) and decision.layer not in ("look", "prompt"):
            # A run's first square is its move: blocked there, it is a bump.
            step = RUN_KEYS.get(decision.key) or next(d for d, k in DIRS.items() if k == decision.key)
            target = (view.pos[0] + step[0], view.pos[1] + step[1])
            # A fight move toward a creature is a move too; only an attack on
            # one in view stays in place by design. Sealed in, a C128 Dwarf
            # pressed the same step into a wall 650,000 times, walking to a
            # remembered Floating Eye (M7 queue, 2026-11-02).
            if decision.layer != "fight" or target not in view.creatures:
                self.last_move = (view.pos, target)
        return decision

    def note_drain(self, obs: Observation, trap_hit: bool = False) -> None:
        """Deep goal: HP lost with nothing attacking, resting or not, is
        poison the messages did not show (a hit while away, behind -more-):
        two level-15 characters rested from 14 HP to death one point a turn
        (M7 queue, 2026-10-31), and four at clvl 9-10 walked to a shop or
        waited for Word of Recall from 5 HP to death, one with four Cure
        Light Wounds (C128, 2026-11-04). Three such steps in a row mark it."""
        if "drain" not in self.goal.tactics:
            return
        # Starving costs HP too: Weak or Faint is hunger, not poison.
        starving = any(word in status_states(obs) for word in ("Weak", "Faint"))
        lost = (self.drain_hp is not None and obs.hp < self.drain_hp
                and not self.attacked and not trap_hit and not starving)
        self.drain_hp = obs.hp
        if lost or self.rest_hp is not None and obs.hp < self.rest_hp and not self.attacked and not trap_hit:
            self.draining += 1
            if self.draining >= DRAIN_RESTS:
                self.poisoned = True
        else:
            self.draining = 0

    def remember_tiles(self, view: View) -> None:
        """A player remembers the floor of a dark room after the torch has
        moved on; the game forgets it (VMS Moria remembers only lit, wall,
        door and object squares). Fill what the game forgot from what this
        level has shown before (M4 round 70: seed 1023 walked between two
        squares for 6,000 steps beside a remembered item whose floor kept
        turning unknown again)."""
        seen = self.level.seen
        if seen is not None and len(seen) == len(view.types):
            view.types = [m if t == UNKNOWN else t for t, m in zip(view.types, seen)]
        self.level.seen = view.types

    def note_bump(self, obs: Observation, view: View) -> None:
        """A move that left the player in place found something unseen on the
        tile (an invisible creature): keep off it for a while (round 17)."""
        if self.last_move is not None and self.last_move[0] == view.pos:
            if self.last_move[1] in view.stores or SLAIN.search(self.messages):
                # Slaying a townsperson on a store door left the player in
                # place; blocking the door sent a clvl 40 Human Mage down the
                # stairs to DL28 mid-restock (C64 Balrog, 2026-11-25).
                self.last_move = None
                return
            blow = UNSEEN_BLOW.search(self.messages)
            kind = knowledge.kinds_by_name().get(blow.group(1)) if blow else None
            if kind is not None and self.last_move[1] not in view.creatures \
                    and self.fight_odds(Creature(*kind), obs) < 1:
                # An invisible creature the character beats, found by a blow:
                # struck where it is, not walked away from. Phase 5's invisible
                # Clear Icky-Things killed low-level characters that stepped
                # off after each blow (build queue, 2026-11-16).
                self.level.unseen_foe = (self.last_move[1], blow.group(1), obs.step)
                self.last_move = None
                return
            self.level.bumped[self.last_move[1]] = obs.step + BUMP_STEPS
            if view.type_at(*self.last_move[1]) == UNKNOWN:
                self.level.felt.add(self.last_move[1])   # a wall in the dark: the game shows none
        self.last_move = None

    def unseen_foe_attack(self, obs: Observation, view: View) -> Decision | None:
        """Strike again where a blow found an invisible creature (note_bump),
        for UNSEEN_FOE_STEPS after the last blow there."""
        foe = self.level.unseen_foe
        if foe is None or obs.step - foe[2] > UNSEEN_FOE_STEPS or chebyshev(foe[0], view.pos) != 1 \
                or foe[0] in view.creatures:
            return None
        step = (foe[0][0] - view.pos[0], foe[0][1] - view.pos[1])
        self.last_move = (view.pos, foe[0])
        return Decision(DIRS[step], "fight", f"strike the unseen {foe[1]} where the blow found it")

    def choose(self, obs: Observation, view: View) -> Decision:
        self._sealed_tick = {}
        try:
            return self._choose(obs, view)
        finally:
            self._sealed_tick = None

    def _choose(self, obs: Observation, view: View) -> Decision:
        # Short of food, a staircase hop to a fresh level comes before searching
        # walls; stair_scum still searches when no staircase is in reach (M4
        # rounds 37-38: seeds 1004, 1016 searched sealed DL1-2 pockets and
        # starved).
        if self.level.blocked and self.sealed(view):
            # A door given up on is the way out after all: bash it again
            # rather than search walls (M4 round 83: seed 1006 searched a room
            # 22,000 turns, its only door stuck after 11 tries).
            view.blocked = view.blocked - self.level.blocked
            self.level.blocked.clear()
            self.level.door_attempts.clear()
        last = (self.stair_scum, self.search) if self.food_low() else (self.search, self.stair_scum)
        for layer in (self.cure_blindness, self.check_equipment, self.check_pack, self.read_enchantments, self.recharge, self.search_mode, self.take_off_for_food, self.make_room_for_food, self.drop_junk, self.swat, self.shake_paralyzer, self.resist_fire, self.balrog_fight, self.breath_guard, self.leave_deadly, self.leave_iggy_floor, self.protect_evil, self.quaff, self.balrog_teleport_hunt, self.support_staffs, self.take_created_food, self.press_on, self.pray, self.avoid_drainer, self.invoke, self.devices, self.aim, self.shoot, self.throw, self.crowded, self.shun, self.retreat, self.phase_door, self.swarm_recall, self.hurt_out, self.caution, self.look,
                      self.cornered_cast, self.unseen_foe_attack, self.fight, self.leave_caster, self.eat,
                      self.light,
                      self.wear,
                      self.recall_trip, self.chosen_blocker, self.resupply, self.dive_down,
                      self.rest, self.collect, self.chest,
                      self.shop, self.scout_staffs, self.scout, self.find_traps, self.identify_items, self.try_unknown, self.exercise, self.descend, self.hunt, self.explore, self.clear_way, self.dig_out, *last):
            decision = layer(obs, view)
            if decision is not None:
                return decision
        if not (obs.dlvl > 0 and self.lightless()):
            decision = self.grope(view, obs)   # feeling into the dark costs less than searching walls
            if decision is not None:
                return decision
        if self.level.searches:
            sealed = self.sealed(view)
            if obs.dlvl >= self.goal.target_dlvl or sealed:
                # Searching again finds secret doors a pass missed (§14.3 round 4):
                # at goal depth, or when sealed in (round 7). Otherwise stair-scum
                # already leaves the level. Wait: in a 1-4-spot pocket total searches
                # cap at <= 100 < SEARCH_BUDGET, so try sealed escape before wiping searches.
                if sealed:
                    decision = self._sealed_escape(obs, view, sealed=True, reason="sealed in after searching", exhausted=True)
                    if decision is not None:
                        return decision
                self.level.searches.clear()
                per_spot = SEALED_SEARCHES if sealed else SEARCHES_PER_SPOT
                decision = self.search(obs, view, forced=True, per_spot=per_spot)
                if decision is not None:
                    return decision
        if obs.dlvl > 0 and not self.adjacent and self.sealed(view):
            decision = self._sealed_escape(obs, view, sealed=True, reason="sealed in with nothing to search", exhausted=True)
            if decision is not None:
                return decision
        if obs.dlvl > 0 and obs.step < self.level.unseen_until:
            # Something unseen attacked lately: keep moving, not still.
            for (dx, dy), key in sorted(DIRS.items()):
                if view.passable(view.pos[0] + dx, view.pos[1] + dy, avoid_monsters=True):
                    return Decision(key, "fallback", "attacked unseen: keep moving")
            # Hemmed in by what was felt (note_bump): strike it, the latest
            # felt first; moving into an unseen creature attacks it. A clvl 2
            # Ranger stood between two invisible Clear Icky-Things in a
            # corridor and searched in place from 23 HP to death (build
            # queue, Phase 5, 2026-11-17).
            felt = [p for p, until in self.level.bumped.items()
                    if until > obs.step and chebyshev(p, view.pos) == 1 and p not in self.level.felt]
            if felt:
                spot = max(felt, key=lambda p: self.level.bumped[p])
                self.last_move = (view.pos, spot)
                return Decision(DIRS[(spot[0] - view.pos[0], spot[1] - view.pos[1])], "fallback",
                                "attacked unseen, hemmed in: strike where it was felt")
        if obs.dlvl > 0:
            # A search takes the same one turn as resting and may find a
            # secret door; in the dark no wall is known, so no search spot is
            # (M4 round 70: seed 1029 rested 5,800 turns beside one).
            return Decision(KEY_SEARCH, "fallback", "nothing to do: search here")
        return Decision(ord("5"), "fallback", "nothing to do: rest a turn")

    @staticmethod
    def read_equipment(rows: list[str]) -> dict[str, int] | None:
        """Each armour slot's AC plus to-AC from the equipment list (0 for
        "(none)"), or None when the screen is not the list."""
        worn: dict[str, int] = {}
        for i, row in enumerate(rows):
            match = EQUIP_LINE.match(row)
            if match is None:
                continue
            text = match.group(2).strip()
            if "[" not in text and i + 1 < len(rows) and rows[i + 1].strip().startswith("["):
                text += " " + rows[i + 1].strip()
            ac = re.search(r"\[(-?\d+)(?:,\s*([+-]?\d+))?\]", text)
            worn[EQUIP_SLOTS[match.group(1)]] = 0 if ac is None else int(ac.group(1)) + int(ac.group(2) or 0)
        return worn or None

    @staticmethod
    def read_worn(rows: list[str]) -> list[str]:
        """Every item the equipment list shows worn, by name (``carried_weight``)."""
        return [m.group(1).strip() for row in rows if (m := WORN_LINE.match(row)) and m.group(1).strip() != "(none)"]

    def carried_weight(self) -> int | None:
        """The weight carried, pack and equipment, in tenths of a pound, as a
        player reckons it: the last lists by the manual's weights, plus what
        was gained since (``credit``); None before the pack was ever listed.
        The game shows no total, and refuses past the limit."""
        if self.pack_listed is None:
            return None
        return (sum(stack_weight(name, n) for name, n in self.pack_listed)
                + sum(item_weight(name) for name in self.worn_listed or ()) + self.weight_added)

    def weight_limit(self) -> int | None:
        """STR x 130 plus the body weight, at most 3000 (core/6502/inv_add.s); None
        before the status line showed STR."""
        if self.str_code is None:
            return None
        return min(WEIGHT_CAP, self.str_code * WEIGHT_PER_STR + self.body_weight)

    def too_heavy_for(self, name: str, count: int = 1, room: int = 0) -> bool:
        """Taking ``count`` of ``name`` would pass the weight limit, keeping
        ``room`` tenths free; False while either is unknown."""
        carried, limit = self.carried_weight(), self.weight_limit()
        return carried is not None and limit is not None and carried + stack_weight(name, count) > limit - room

    def read_weapon(self, rows: list[str]) -> None:
        """The weapon wielded as the equipment list shows it, its to-dam as
        enchanted: counted only at purchase, a weapon's Enchant Weapon
        scrolls never showed in what was bought next."""
        for i, row in enumerate(rows):
            match = WEAPON_LINE.match(row)
            if match is None:
                continue
            text = match.group(1).strip()
            if text == "(none)":
                return
            if not re.search(r"\([+-]\d+,", text) and i + 1 < len(rows) and rows[i + 1].strip().startswith("("):
                text += " " + rows[i + 1].strip()   # the plusses wrapped on 40 columns
            weapon = GEAR_WEAPON.match(text)
            if weapon and not weapon.group(1).startswith(tuple(LAUNCHERS)):
                updated = (weapon.group(1), int(weapon.group(3)) if weapon.group(3) else 0)
                if updated != self.weapon:
                    self.secondary_blocked = False
                self.weapon = updated
            return

    def read_resists(self, rows: list[str]) -> None:
        """The armour worn by slot, and every breath element the equipment
        list's resistance armour and Defender resist (MON-027)."""
        in_secondary = False
        resists: set[str] = set()
        for i, row in enumerate(rows):
            if WORN_LINE.match(row):
                in_secondary = bool(re.match(r"^\s*(?:[a-z]\)\s*)?(?:Secondary|Second)\s*:", row))
            next_row = rows[i + 1] if i + 1 < len(rows) and not WORN_LINE.match(rows[i + 1]) else ""
            text = row + next_row   # a suffix wrapped on 40 columns
            match = EQUIP_LINE.match(row)
            if match is not None:
                slot = EQUIP_SLOTS[match.group(1)]
                val = match.group(2).strip()
                if val == "(none)":
                    self.armour_names.pop(slot, None)
                else:
                    self.armour_names[slot] = val
            if not in_secondary:
                for ego in resist_egos(row) or resist_egos(text)[:1]:
                    resists |= EGO_ELEMENTS[ego]
        self.worn_resists = frozenset(resists)

    @staticmethod
    def resists_of(name: str) -> frozenset[str]:
        egos = resist_egos(name)
        return EGO_ELEMENTS[egos[0]] if egos else frozenset()

    def armour_resist_better(self, name: str) -> tuple[str, int] | None:
        """A body armour, shield or crown found with a resistance (MON-027,
        MON-030) worth
        more than what is worn in its slot: its AC and RESIST_AC for each
        element nothing else worn resists. (slot, AC) to wear it, else None.
        A level-40 Priest's 488 HP took 693 from an Ancient Multi-Hued
        Dragon's frost (C64 Balrog, 2026-11-11), nothing to resist it with."""
        armour = GEAR_ARMOUR.match(name.strip())
        resists = self.resists_of(name)
        if armour is None or not resists:
            return None
        kind = knowledge.item_kinds().get(EGO_RESIST.sub("", armour.group(1)))
        if kind is None or kind.category not in ("ICAT_ARMOR", "ICAT_SHIELD", "ICAT_HELM"):
            return None
        slot = kind.category
        ac = int(armour.group(2)) + int((armour.group(3) or "0").replace(" ", ""))
        others = self.worn_resists - self.resists_of(self.armour_names.get(slot, ""))
        new = ac + RESIST_AC * len(resists - others)
        old = self.armour.get(slot, 0) + RESIST_AC * len(self.resists_of(self.armour_names.get(slot, "")) - others)
        return (slot, ac) if new > old else None

    def read_jewels(self, rows: list[str]) -> dict[str, int]:
        """The ring and amulet worn, by ``jewel_value`` (0 for "(none)")."""
        worn: dict[str, str] = {}
        for i, row in enumerate(rows):
            match = JEWEL_LINE.match(row)
            if match is None:
                continue
            text = match.group(2).strip()
            if i + 1 < len(rows) and re.match(r"^\s*[\[(][+-]\d+(?:,\s*[+-]\d+)?[\])](?: \([+-]\d+\))?\s*$", rows[i + 1]):
                text += " " + rows[i + 1].strip()   # wrapped onto the next line on 40 columns
            slot = "Ring" if match.group(1).startswith("Ring") else match.group(1)
            if slot == "Ring" and "Ring" in worn:
                slot = "Ring2"                      # the second ring row: the left hand
            self.jewel_names[slot] = text
            worn[slot] = text
        # The left hand's ring is the second: a twin of the right's does nothing.
        return {slot: max(0, self.jewel_worth(text, slot) if slot == "Ring2" else self.jewel_value(text))
                for slot, text in worn.items()}

    def jewel_slot(self, kind: str) -> str:
        """Where a ring of ``kind`` goes on (VMS moria.inc:528): the right hand
        ("Ring") while it is free and no ring bought to wear will fill it,
        else the left ("Ring2"), replacing its ring. Amulets: "Amulet"."""
        if kind != "Ring":
            return kind
        pending = any(self.gear.get(n, ("", None))[0] == "jewel" and self.gear[n][1][0] == "Ring" for n in self.to_wear)
        if self.jewel_names.get("Ring", "(none)") == "(none)" and not pending:
            return "Ring"
        if self.jewel_names.get("Ring2", "(none)") != "(none)" and self.jewels.get("Ring", 0) < self.jewels.get("Ring2", 0):
            return "Ring"   # both worn: the weaker, the right hand taken off first (wear)
        return "Ring2"

    def jewel_value(self, name: str) -> int:
        """What a ring or amulet is worth to this character, as a player ranks
        them: Speed above all, the Magi's Free Action and See Invisible, then
        Protection by its bonus; Strength and Slaying for fighters, Wisdom for
        Priests and Paladins (their mana); a resistance as a Ring of Resist
        Cold, the Lordly rings' AC on top (MON-029). Negative (cursed): -1."""
        match = JEWEL_NAME.match(name.strip())
        if match is None:
            return -1
        kind = match.group(3)
        b1, b2, b3 = int(match.group(4) or 0), int(match.group(5) or 0), int(match.group(6) or 0)
        if b1 < 0 or b2 < 0 or b3 < 0:
            return -1
        bonus = b2 if kind == "Increase Damage" and match.group(5) is not None else b1
        melee = self.goal.klass in MELEE_KLASSES
        if kind == "Gain Constitution" and self.balrog_hp_short > 0 and self.con_cur is not None:
            gain = (con_hp_adj(ring_stat_after(self.con_cur, bonus)) - con_hp_adj(self.con_cur)) * self.clvl
            if gain >= self.balrog_hp_short:
                return BALROG_CON_RING
        element = JEWEL_ELEMENTS.get(kind)
        if element is not None:
            lordly = 10 * LORDLY_AC if kind.startswith("Lordly") else 0
            return lordly + (BALROG_FIRE_RING if element == "fire" and self.balrog_preparing() else 800)
        # The Magi over an amulet of resistance (800): Free Action is the
        # Balrog's Hold Person stopped (balrog_ready).
        # Increase Damage adds to every blow, Increase To-Hit 3 skill a point
        # (the full item list, 708f3df; core/6502/player_recalc_equipment.s).
        return {"Speed": 1000, "the Magi": 900, "Protection": 10 * bonus,
                "Strength": 15 * bonus if melee else 0, "Slaying": 60 if melee else 0,
                "Increase Damage": 25 * bonus if melee else 0, "Increase To-Hit": 8 * bonus if melee else 0,
                "Wisdom": (20 if self.goal.klass in ("priest", "paladin") else 2) * bonus,
                # The Gain rings (the item audit, 2026-11-18): Constitution is
                # HP for everyone, Dexterity blows and AC, Intelligence a
                # Mage's (and Ranger's) mana.
                "Gain Constitution": 20 * bonus, "Gain Dexterity": (15 if melee else 5) * bonus,
                "Gain Intelligence": (20 if self.goal.klass in ("mage", "ranger") else 2) * bonus,
                "See Invisible": 20}.get(kind, 0)

    def ammo_kinds(self) -> tuple[str, ...]:
        """The carried launcher's ammunition names (AMMO_KINDS); none without one."""
        if self.launcher is None:
            return ()
        ammo = LAUNCHERS[self.launcher][0]
        return AMMO_KINDS.get(ammo, (ammo,))

    def jewel_resists(self, but: str = "") -> frozenset[str]:
        """The elements the rings and amulet worn resist (``JEWEL_ELEMENTS``),
        but the one on ``but`` (the slot a jewel would replace)."""
        kinds = (JEWEL_NAME.match(name.strip()) for slot, name in self.jewel_names.items() if slot != but)
        return frozenset(JEWEL_ELEMENTS[k.group(3)] for k in kinds if k and k.group(3) in JEWEL_ELEMENTS)

    def gain_wanted(self, name: str) -> bool:
        """A potion of gain stat for a stat short of 18/100: picked up (and
        drunk, quaff). A level-36 Priest walked past a Potion of Gain
        Constitution six times on DL32 at 260 HP, its killers breathing 150 to
        234 (C64 Balrog, 2026-11-08)."""
        kind = next((k for k in GAIN_POTIONS if name.startswith(k)), None)
        return kind is not None and self.stat_now.get(GAIN_POTIONS[kind], 0) < STAT_MAXED

    def jewel_worth(self, name: str, slot: str) -> int:
        """``jewel_value`` on ``slot``, nothing for a ring of one flag
        (Speed, a resistance, See Invisible) the other hand wears already:
        the second does nothing. Clvl 38 Priests wore two Rings of Speed,
        so a Ring of Resist Cold (Ancient White Dragons' frost, DL38) never
        looked better and they stayed on DL37 (C64 Balrog, 2026-11-10)."""
        other = {"Ring": "Ring2", "Ring2": "Ring"}.get(slot)
        mine = JEWEL_NAME.match(name.strip())
        theirs = JEWEL_NAME.match(self.jewel_names.get(other, "").strip()) if other else None
        if mine and theirs and mine.group(3) in FLAG_RINGS and theirs.group(3) == mine.group(3):
            return 0
        element = JEWEL_ELEMENTS.get(mine.group(3)) if mine else None
        if element is not None and (element in self.worn_resists or element in self.jewel_resists(but=slot)):
            # the armour (MON-027) or another jewel resists it already: a
            # Lordly ring's AC alone
            return 10 * LORDLY_AC if mine.group(3).startswith("Lordly") else 0
        return self.jewel_value(name)

    def jewel_better(self, name: str) -> bool:
        """A ring or amulet better than the one worn in its slot: picked up
        and put on. A level-36 Priest walked past a Ring of Resist Fire eight
        times on DL32, every breath there fire, and died to them (C64 Balrog,
        2026-11-08)."""
        jewel = JEWEL_NAME.match(name.strip())
        if jewel is None:
            return False
        slot = self.jewel_slot(jewel.group(2))
        return self.jewel_worth(name, slot) > max(0, self.jewels.get(slot, 0))

    def balrog_protection_short(self) -> bool:
        return self.balrog_preparing() and (not self.fire_ring_worn() or not self.free_action())

    def jewels_wanted(self, obs: Observation) -> bool:
        """Rich, and the ring or the amulet worn could be better: at the top
        level for the Balrog, a Ring of Resist Fire over two Rings of Speed."""
        return (self.gold(obs) >= JEWEL_GOLD + self.gear_reserve(obs)
                and (min(self.jewels.get("Ring", 0), self.jewels.get("Ring2", 0)) < 1000
                     or self.jewels.get("Amulet", 0) < 300
                     or self.balrog_protection_short()))

    def jewel_pick(self, obs: Observation) -> tuple[str, str] | None:
        """At the Magic Shop or the Black Market, rich: the ring or amulet
        that most improves what is worn, within the gold over the reserve.
        A level-34 Priest with 4,000K gold wore none (2026-11-07)."""
        gold = re.search(r"Gold: (\d+)", obs.rows[STORE_GOLD_ROW])
        budget = (int(gold.group(1)) if gold else 0) - self.gear_reserve(obs)
        worn = dict(self.jewels)
        for name in self.to_wear:
            kind, change = self.gear.get(name, ("", None))
            if kind == "jewel":
                worn[change[0]] = max(worn.get(change[0], 0), change[1])
        best: tuple[int, int, str, str, str] | None = None
        for row in obs.rows[STORE_ROWS]:
            match = STORE_ITEM.match(row)
            if match is None or int(match.group(3)) > budget:
                continue
            jewel = JEWEL_NAME.match(match.group(2).strip())
            if jewel is None:
                continue
            slot = self.jewel_slot(jewel.group(2))
            value = self.jewel_worth(match.group(2), slot)
            gain = value - worn.get(slot, 0)
            if gain > 0 and (best is None or (gain, -int(match.group(3))) > (best[0], best[1])):
                best = (gain, -int(match.group(3)), match.group(1), match.group(2), slot)
        if best is None:
            return None
        self.gear[best[3]] = ("jewel", (best[4], best[0] + worn.get(best[4], 0)))
        return best[2], best[3]

    def check_equipment(self, obs: Observation, view: View) -> Decision | None:
        """Read the armour worn from the equipment list (no game turn): once a
        town visit, and after acid damaged a piece."""
        if self.equip_checked or self.close_threats(obs, view):
            return None
        self.equip_checked, self.listing_equipment = True, True
        return Decision(ord("E"), "gear", "look at the armour worn")

    def check_pack(self, obs: Observation, view: View) -> Decision | None:
        """List the pack after each meal (no game turn), as a player glances
        at it: one kind of food is eaten with no prompt and no list, and a
        thief's touch takes a ration with no message. A C128 Human Warrior's
        count ran 7 over and it starved on DL1 with gold, never sent home
        (build queue, Phase 5, 2026-11-17). sync_counts sets every count.
        Not at the reserve already: that count goes home anyway."""
        if not self.pack_check_due or (obs.dlvl > 0 and self.food_low()) or self.close_threats(obs, view):
            return None
        self.pack_check_due, self.listing_pack = False, True
        return Decision(ord("I"), "gear", "look at the pack: count the food")

    def close_threats(self, obs: Observation, view: View) -> set[Pos]:
        """``threats``, but in town only those within two squares:
        townspeople are nearly always in view (as ``drop_junk``), and the
        armour was read after the Temple and the Armoury (2026-11-06)."""
        threats = self.threats(view)
        return {p for p in threats if chebyshev(p, view.pos) <= 2} if obs.dlvl == 0 else threats

    def enchant_wanted(self, gold: int) -> bool:
        """Rich and lightly armoured: Scrolls of Enchant Armor (VMS enchant():
        a piece at +0 or below always takes one, higher ones less and less).
        Bought armour tops out near AC 19; level-24+ deaths had AC 4-26 with
        100,000-700,000 gold (2026-11-06)."""
        cap = ENCHANT_PER_VISIT_RICH if gold >= MARKET_GEAR_GOLD else ENCHANT_PER_VISIT
        return (self.ac_seen < ENCHANT_AC_PER_LEVEL * self.clvl and self.enchant_scrolls < cap
                and gold >= ENCHANT_GOLD + GEAR_RESERVE)

    def recharge(self, obs: Observation, view: View) -> Decision | None:
        """A fighting wand or staff run empty and a Scroll of Recharging in
        the pack: read it on that one, nothing close, as a player keeps the
        wands going (maintainer, 2026-11-11: warriors and their wands). Not
        while the game refuses to read (``blind_until``): a Plus/4 Elf Warrior
        read on into "You can't see to read!" for 78,000 steps (build queue,
        2026-11-12)."""
        if not self.recharge_scrolls or obs.step < self.blind_until or self.close_threats(obs, view):
            return None
        order = ((TELEPORT_STAFF, *ATTACK_WANDS, *FIGHT_DEVICES, *FOUND_DEVICES) if self.no_escape()
                 else (*ATTACK_WANDS, *FIGHT_DEVICES, *FOUND_DEVICES, TELEPORT_STAFF))
        carried = {name.split(" (", 1)[0] for name, count in self.pack_listed or [] if count > 0}
        empty = next((w for w in order
                      if w in self.wands and self.wands[w] == 0
                      and (self.pack_listed is None or w in carried)), None)
        if empty is None:
            return None
        self.picking, self.picking_next, self.listed = RECHARGE_SCROLL, empty, False
        self.recharge_target = empty
        return Decision(ord("R"), "gear", f"the {empty} is empty: read {RECHARGE_SCROLL}")

    def read_enchantments(self, obs: Observation, view: View) -> Decision | None:
        """In town, read the Scrolls of Enchant Armor and Enchant Weapon
        bought, then the equipment list again (``check_equipment``)."""
        if obs.dlvl != 0 or not (self.enchant_scrolls or self.weapon_scrolls) or obs.step < self.blind_until \
                or self.close_threats(obs, view):
            return None
        scroll = ENCHANT_ARMOR if self.enchant_scrolls else ENCHANT_WEAPON
        self.picking, self.listed = scroll, False
        return Decision(ord("R"), "gear", f"read {scroll.removeprefix('Scroll of ')}")

    def restore_reserve(self, kind: str) -> int:
        """Potions against drains of capacity, HP or blows; CON/DEX include
        the current cure before the spare."""
        if kind == RESTORE_STR:
            return RESTORE_STR_DRAINED if self.str_drained_ever else \
                RESTORE_STR_RESERVE if self.clvl >= RESTORE_STR_LEVEL else 0
        stat = RESTORE_POTIONS.get(kind)
        if self.balrog_preparing() and (stat == "CO" or (stat == "DX" and self.goal.klass in MELEE_KLASSES)):
            return 1 + int(stat in self.drained)
        return 0

    def restores_wanted(self) -> list[str]:
        """Missing Restore potions for drained stats and the reserves. The Potion of
        Restoration (every stat at once) left the catalog with the
        renumbering (b268b63); VMS sells a potion a stat."""
        wanted = [name for name, stat in RESTORE_POTIONS.items() if stat in self.drained and not self.restores.get(name)]
        wanted += [kind for kind in RESTORE_POTIONS if kind not in wanted
                   and self.restores.get(kind, 0) < self.restore_reserve(kind)]
        return wanted

    def life_restore_wanted(self) -> bool:
        """Fewer Restore Life Levels than the reserve: RESTORE_LIFE_RESERVE
        from RESTORE_LIFE_LEVEL, before it one once drained."""
        reserve = RESTORE_LIFE_RESERVE if self.clvl >= RESTORE_LIFE_LEVEL else int(LIFE in self.drained)
        return self.restores.get(RESTORE_LIFE, 0) < reserve

    def restored(self, kind: str) -> None:
        """A restorer used: one fewer carried, its stats no longer drained."""
        self.restores[kind] = max(0, self.restores.get(kind, 0) - 1)
        cur_max = getattr(self, "stat_cur_max", None)
        for stat in RESTORERS[kind]:
            self.drained.discard(stat)
            if self.stat_max is not None:
                self.stat_max.pop(stat, None)   # read again as it now is
            if cur_max is not None:
                cur_max.pop(stat, None)
        self.restore_due = bool(self.drained)

    def restorer_wanted(self, name: str) -> bool:
        """A restorer for a drained stat or a missing reserve."""
        stats = next((v for k, v in RESTORERS.items() if name.startswith(k)), ())
        kind = next((k for k in RESTORERS if name.startswith(k)), None)
        return kind is not None and self.restores.get(kind, 0) < max(
            int(bool(self.drained.intersection(stats))), self.restore_reserve(kind))

    def weapon_enchant_wanted(self, gold: int) -> bool:
        """Rich and the weapon's to-dam short of ENCHANT_WEAPON_MAX: Scrolls of
        Enchant Weapon, as a player spends a fortune. A clvl 31 Gnome Warrior
        with 1,184,000 gold fought Ancient Blue Dragons with a Two-Handed
        Sword (+2) and died to them (C64 Balrog, 2026-11-11). Not a Mage's:
        its weapon is not its strength."""
        cap = ENCHANT_PER_VISIT_RICH if gold >= MARKET_GEAR_GOLD else ENCHANT_PER_VISIT
        return (self.goal.klass != "mage" and self.weapon[1] < ENCHANT_WEAPON_MAX and self.weapon_scrolls < cap
                and gold >= ENCHANT_GOLD + GEAR_RESERVE)

    @staticmethod
    def memory_stats(obs: Observation) -> tuple[dict[str, int], dict[str, int]] | None:
        """Read the six current and base stats from obs.player when populated."""
        if (obs.abi is None or "PL_STR_CUR" not in obs.abi.consts or "PL_STR_BASE" not in obs.abi.consts
                or len(obs.player) < obs.abi.PL_STR_CUR + 6):
            return None
        cur_off, base_off = obs.abi.PL_STR_CUR, obs.abi.PL_STR_BASE
        if not all(obs.player[cur_off + i] >= 3 for i in range(6)):
            return None
        cur = {k: obs.player[cur_off + i] for i, k in enumerate(STAT_ORDER)}
        base = {k: obs.player[base_off + i] for i, k in enumerate(STAT_ORDER)}
        return cur, base

    def track_stats(self, obs: Observation) -> None:
        """Each stat's highest value seen; one below it is drained, and that
        stat's Restore potion puts it back (the status line shows no drain:
        a level-29 Priest played at CON 3, 68 HP, 2026-11-06)."""
        ac = STATUS_AC.search(obs.rows[23]) or STATUS_AC.search(obs.rows[21])
        if ac:
            self.ac_seen = int(ac.group(1))
        if STATUS_GOLD.search(obs.rows[23]) or STATUS_GOLD.search(obs.rows[21]):
            self.gold_seen = self.gold(obs)
        strength = next((m for row in obs.rows[19:24] for m in STAT.findall(row) if m[0] == "ST"), None)
        if strength is not None:
            self.str_code = str_code(strength[1], strength[2])
        if obs.abi is not None and "PL_WEIGHT" in obs.abi.consts and len(obs.player) > obs.abi.PL_WEIGHT:
            self.body_weight = obs.player[obs.abi.PL_WEIGHT]
        if obs.abi is not None and "PL_CON_CUR" in obs.abi.consts and len(obs.player) > obs.abi.PL_CON_CUR:
            self.con_cur = obs.player[obs.abi.PL_CON_CUR]
        if self.balrog_bound() and obs.mhp > 0:
            if knowledge.kinds_by_name().get(BALROG) is not None:
                burst = self.balrog_ready_burst(obs)
                self.balrog_hp_short = max(0, math.floor(burst / BREATH_LETHAL) + 1 - obs.mhp)
        mem = self.memory_stats(obs)
        if mem is not None:
            cur, base = mem
            self.str_code = cur["ST"]
            self.stat_now = {k: raw_stat_value(v) for k, v in cur.items()}
            cur_max = getattr(self, "stat_cur_max", None)
            if cur_max is None:
                cur_max = {k: max(cur[k], base[k]) if base[k] >= 3 else cur[k] for k in STAT_ORDER}
            else:
                for k in STAT_ORDER:
                    cur_max.setdefault(k, cur[k])
            self.stat_cur_max = cur_max
            self.drained = {k for k in STAT_ORDER if cur[k] < cur_max[k]} | (self.drained & {LIFE})
            self.str_drained_ever = self.str_drained_ever or "ST" in self.drained
            if self.drained:
                self.restore_due = True
            for k, v in cur.items():
                cur_max[k] = max(cur_max[k], v)
            self.stat_max = {k: raw_stat_value(v) for k, v in cur_max.items()}
            return
        found = {name: stat_value(base, extra)
                 for row in obs.rows[19:24] for name, base, extra in STATS.findall(row)}
        if len(found) < 6:
            return
        self.stat_now = found
        if self.stat_max is None:
            # Never read: a character met high may have lost some already.
            self.stat_max = dict(found)
            self.restore_due = obs.clvl >= RESTORE_UNSEEN
            return
        self.drained = {k for k in found if found[k] < self.stat_max.get(k, 0)} | (self.drained & {LIFE})
        self.str_drained_ever = self.str_drained_ever or "ST" in self.drained
        if self.drained:
            self.restore_due = True
        for k, v in found.items():
            self.stat_max[k] = max(self.stat_max.get(k, 0), v)

    @staticmethod
    def sees(view: View, a: Pos, b: Pos) -> bool:
        """A straight line from ``a`` to ``b`` over the known map: walls and
        closed doors block it; an unknown square does not (it may be floor)."""
        (x, y), (x1, y1) = a, b
        dx, dy, sx, sy = abs(x1 - x), abs(y1 - y), 1 if x1 > x else -1, 1 if y1 > y else -1
        err = dx - dy
        while (x, y) != (x1, y1):
            e2 = 2 * err
            if e2 > -dy:
                err, x = err - dy, x + sx
            if e2 < dx:
                err, y = err + dx, y + sy
            if (x, y) != (x1, y1):
                t = view.type_at(x, y)
                if t != UNKNOWN and t not in WALKABLE_TYPES and t != TYPE_RUBBLE:
                    return False
        return True

    def resist_div(self, obs: Observation, element: str, lasting: bool = False,
                   assume: frozenset[str] = frozenset()) -> int:
        """What a breath of ``element`` is divided by now (monster_cast_breath,
        VMS fire_dam / cold_dam): a third with the Ring of Resist Fire (Cold),
        a third again with the Resist Heat (Cold) timer; lightning, gas and
        acid by nothing here. ``lasting``: the ring only, for what holds past
        the next turns (leave the level, rest first): the timer runs 10-19
        turns. A level-34 Priest resisted on sight of an Ancient White
        Dragon (234 as 78), so the level never read deadly; it teleported,
        explored on, and died to the next breath at 230/245 (C64 Balrog,
        2026-11-07). ``assume``: the elements whose timer is taken as running
        (a prayer or potion being weighed)."""
        timers = {"fire": "zp_eff_resist", "frost": "eff_resist_cold_timer"}
        # Resistance armour and Defender (MON-027), the Lordly rings and the
        # Amulet of Resist Acid (MON-029): lightning (light_dam) and acid
        # (acid_dam) a third too, lasting, as the rings.
        held = element in self.worn_resists or element in self.jewel_resists()
        if element not in timers:
            return 3 if held else 1
        timer = timers[element]
        # A timer about to run out is none: a clvl 40 Priest Orbed the Balrog
        # at 261/412 under the prayer's last turns, took its breath through
        # the ring alone (284) and died (C64 Balrog, 2026-11-12).
        on = element in assume or (not lasting and obs.abi is not None and hasattr(obs.abi, timer)
                                   and obs.zp8(timer) > RESIST_TIMER_LOW)
        return 3 ** (int(held) + int(on))

    def elements_div(self, obs: Observation, elements: frozenset[str], lasting: bool = False,
                     assume: frozenset[str] = frozenset()) -> int:
        """The divisor of the worst breath of ``elements`` (none known: 1)."""
        return min((self.resist_div(obs, e, lasting, assume) for e in elements), default=1)

    def burst_now(self, key: tuple[str, int], obs: Observation, lasting: bool = False,
                  assume: frozenset[str] = frozenset(), name: str = "") -> int:
        """The most one spell or breath of kind ``key`` does now, its breath
        divided by the resistance to its element (all five: the worst). A
        named creature by its own breath (knowledge.breath_by_name): an
        Ancient Red Dragon fled as an Ancient Multi-Hued, its fire breath
        resistible (2026-11-10)."""
        info = (knowledge.breath_by_name().get(name) if name else None) or knowledge.breath_info().get(key)
        if info is None:
            return knowledge.spell_burst().get(key, 0)
        breath, elements, other = info
        return max(other, breath // self.elements_div(obs, elements, lasting, assume))

    def resist_upkeep(self, obs: Observation) -> bool:
        """Mana enough to keep the Balrog's fire resisted unseen: nearly
        full (RESIST_UPKEEP_MANA), and the prayer's cost spare beside the heal."""
        mp, mmp = self.magic.mana(obs)
        if self.restore_mana >= RESTORE_MANA_SPARE and self.magic.can(obs, RESIST_HEAT_COLD):
            # Bars to spare in the pack: kept up at any mana. From nearly full
            # only, the timer was down when the Balrog first breathed, and
            # readiness through both resistances cost four clvl 40 Priests on
            # DL50 in 90 minutes (2026-11-23); they now carry six Restore Mana.
            return True
        if mmp > 0 and mp >= RESIST_UPKEEP_MANA * mmp and self.magic.spare(obs, RESIST_HEAT_COLD):
            return True
        if obs.step >= self.blind_until and self.resist_heat >= BALROG_HEAT_POTIONS:
            # Finite potions are only pre-drunk unseen on DL50 when a single
            # ring-resisted Balrog turn (<= burst) could kill at current HP: a
            # 361-HP Mage or 443-HP Rogue saves its potions for the fight
            # itself instead of burning 12 potions in empty corridors, while
            # sub-334 HP Mages and chipped characters stay protected.
            kind = knowledge.kinds_by_name().get(BALROG)
            if kind is not None and obs.hp <= self.turn_burst(Creature(*kind, BALROG), obs, lasting=True):
                return True
        return False

    def resist_sustained(self, obs: Observation) -> bool:
        """The Resist Heat timer kept up on the Balrog's levels (resist_upkeep
        at any mana): the prayer known at this level and spare Restore Mana, or
        a Resist Heat potion stack of RESIST_SUSTAINED_POTIONS (RESIST_SUSTAINED_RESERVE
        when sub-334 HP forces unseen pre-drinking on DL50), staying down to
        RESIST_SUSTAINED_STAY on DL49-50."""
        known = self.magic.known.get(RESIST_HEAT_COLD)
        if known is not None and known.level <= obs.clvl and self.restore_mana >= RESTORE_MANA_SPARE:
            return True
        on_balrog_trip = (obs.dlvl >= BALROG_DLVL
                          or (obs.dlvl == BALROG_DLVL - 1 and self.max_dlvl >= BALROG_DLVL and self.fire_ring_worn()))
        if on_balrog_trip:
            need = RESIST_SUSTAINED_STAY
        else:
            kind = knowledge.kinds_by_name().get(BALROG)
            ring_lethal = (kind is not None
                           and obs.mhp <= self.turn_burst(Creature(*kind, BALROG), obs, lasting=True))
            need = RESIST_SUSTAINED_RESERVE if ring_lethal else RESIST_SUSTAINED_POTIONS
        return self.resist_heat >= need

    def resist_heat_reserve(self) -> int:
        """Potions of Resist Heat to carry: RESIST_SUSTAINED_RESERVE when
        preparing for the Balrog without Resist Heat and Cold, else RESIST_RESERVE."""
        if self.balrog_preparing() and RESIST_HEAT_COLD not in self.magic.known:
            return RESIST_SUSTAINED_RESERVE
        return RESIST_RESERVE

    def balrog_ready_burst(self, obs: Observation) -> int:
        """The Balrog's worst turn readiness weighs: through the ring alone, or
        through both resistances when the timer is sustained (resist_sustained).
        Clvl 40 Elf and Half-Elf Priests at 322 and 362 HP, six Restore Mana and
        fifty Potions of Healing each, waited all day under the ring-alone line
        (C64 Balrog, 2026-11-24)."""
        kind = knowledge.kinds_by_name()[BALROG]
        balrog = Creature(kind[0], kind[1], BALROG)
        if self.resist_sustained(obs):
            return self.turn_burst(balrog, obs, assume=frozenset({"fire"}))
        return self.turn_burst(balrog, obs, lasting=True)

    def cure_blindness(self, obs: Observation, view: View) -> Decision | None:
        """Restore sight in a Balrog fight; every cure-wounds potion cures blindness."""
        if (not self.balrog_fight_on(obs) or obs.abi is None
                or not hasattr(obs.abi, "zp_eff_blind") or not obs.zp8("zp_eff_blind")):
            return None
        cures = [p for p in (CLW, CSW, CCW, HEALING)
                 if (self.clw if p == CLW else self.strong.get(p, 0)) > 0]
        if not cures:
            return None
        potion = cures[0]
        if not self.invulnerable(obs):
            if self.extra[INVULNERABILITY]:
                potion = INVULNERABILITY
            else:
                bursts = self.remembered_bursts(obs) + [self.turn_burst(c, obs) for c in view.creatures.values()]
                kind = knowledge.kinds_by_name().get(BALROG)
                if kind is not None:
                    bursts.append(self.turn_burst(Creature(*kind, BALROG), obs))
                worst = max(bursts, default=0)
                # Survive even the minimum roll: 2d7, 4d7, 6d7 or 1000 HP.
                minimum = {CLW: 2, CSW: 4, CCW: 6, HEALING: 1000}
                potion = next((p for p in cures if min(obs.mhp, obs.hp + minimum[p]) > worst), None)
                if potion is None:
                    return None   # an escape before a cure that cannot survive the next turn
        self.picking, self.listed = potion, False
        return Decision(ord("Q"), "quaff", f"blind: drink {potion.removeprefix('Potion of ')}")

    def resist_fire(self, obs: Observation, view: View) -> Decision | None:
        """A breather in view whose breath, resisted as now, is RESIST_WORTH
        of the HP: Resist Heat and Cold (Priest), else a Potion of Resist
        Heat or Cold, before anything else answers it. Six of a level-34
        Priest's first seven copies died to dragon breath, the prayer known
        (2026-11-07). Each breather by its own element: a resisted fire
        breath is worth the turn though a lightning breather is about too
        (review, 2026-11-08)."""
        if obs.dlvl == 0:
            return None
        if self.invulnerable(obs):
            kind = knowledge.kinds_by_name().get(BALROG)
            if any((c.glyph, c.level) == kind for c in view.creatures.values()):
                return None   # attack while protected; save Resist Heat for its expiry
        both = frozenset({"fire", "frost"})

        def threats(assume: frozenset[str]) -> list[int]:
            # A turn's worth, each breath resisted: a fast breather acts twice
            # before the next turn, and two resisted breaths of an Ancient
            # White Dragon (78 each) kill at 100 HP, where one does not (the
            # 2026-11-08 review).
            out = [self.turn_burst(c, obs, assume=assume) for c in view.creatures.values()]
            if self.level.deadly is not None or max(self.remembered_bursts(obs), default=0) >= BREATH_LETHAL * obs.hp:
                # Out of sight too, on a level with a breath that could kill:
                # the timer runs 10-19 turns, and a level-36 Priest walking to
                # the stairs from an Ancient White Dragon met it again
                # unresisted (C64 Balrog, 2026-11-08). Or one that could kill
                # at the HP left: a level-37 Priest took 160 from an unseen
                # Mature Red Dragon, cast Portal, prayed Cure Medium Wounds at
                # 137/296 and died to the next breath (C64 Balrog, 2026-11-09).
                out += self.remembered_bursts(obs, assume=assume)
            balrog = knowledge.kinds_by_name().get(BALROG)
            # Once it has come, at any price, and by potion too: half the
            # breaths of 36 fatal fights hit through the armour alone (333,
            # not 111), the prayer held back for mana 4-17 of 161 short of
            # "spare" (C64 Balrog, 2026-11-11).
            # Lately, not once on the level: kept up at any price from its
            # first sighting (or whenever a potion was carried), a clvl 40
            # Priest prayed it 44 times exploring DL50 from full mana and met
            # the Balrog with nothing for Orb (C64 Balrog, 2026-11-12).
            met = self.level.balrog_seen is not None and obs.step - self.level.balrog_seen < BALROG_NEAR_STEPS
            # Unseen, only from nearly full mana: re-prayed every 10-19 turns
            # from "spare" mana it held a clvl 40 Priest at 19-23 of 161 on
            # DL50, and the Balrog found it with 22 (C64 Balrog, 2026-11-12);
            # a player rests to full first and resists when it comes.
            if self.balrog_bound() and obs.dlvl >= BALROG_DLVL and balrog is not None \
                    and not self.level.iggy_floor and (met or self.resist_upkeep(obs)):
                # An unscouted deep floor can hold an awake Balrog (catalog_place_
                # win_creature): keep resisted until its alternative is known. A ready
                # clvl 40 Priest fought a Mature Black Dragon on DL50 down to
                # 323/443, teleported, and an unseen breath did 332 through
                # the ring alone (C64 Balrog, 2026-11-11). With mana to spare
                # only: kept up at any price it held a Priest at 2-8 mana, no
                # Detect Evil for the Ancient Multi-Hued Dragon whose gas did
                # 693 (same day). Seen or breathing, it is resisted anyway.
                out.append(self.turn_burst(Creature(*balrog, BALROG), obs, assume=assume))
            return out

        now = threats(frozenset())
        worth = RESIST_WORTH * obs.hp

        def gains(assume: frozenset[str]) -> list[int]:
            # Only fire and frost are resisted (monster_cast_breath): nothing
            # to gain against lightning, gas, acid or all five.
            return [n for n, r in zip(now, threats(assume)) if r < n and n >= worth]

        helped = gains(both)
        if not helped:
            return None
        if max(threats(both)) >= BREATH_LETHAL * obs.hp:
            # Lethal even resisted: a turn to get away (breath_guard), not to
            # resist. A level-34 Priest at 38/245 prayed Resist Heat and Cold
            # in an Ancient White Dragon's sight; its breath, a third of 234,
            # still killed it (C64 Balrog, 2026-11-07).
            return None
        if self.magic.can(obs, RESIST_HEAT_COLD):
            return Decision(*self.magic.pray(RESIST_HEAT_COLD, f"a breath of {max(helped)} in view: pray {RESIST_HEAT_COLD}"))
        if obs.step < self.blind_until:
            return None
        potions = [(gains(frozenset({e})), name) for e, name, held in
                   (("fire", RESIST_HEAT, self.resist_heat), ("frost", RESIST_COLD, self.resist_cold)) if held]
        best = max(((max(g), name) for g, name in potions if g), default=None)
        if best is None:
            return None
        self.picking, self.listed = best[1], False
        return Decision(ord("Q"), "quaff", f"a breath of {best[0]} in view: drink {best[1][len('Potion of '):]}")

    def invulnerable(self, obs: Observation) -> bool:
        """Protection lasting through another turn; prompt keys do not age it."""
        if obs.abi is not None and hasattr(obs.abi, "eff_invuln_timer"):
            return obs.zp8("eff_invuln_timer") > 1
        return obs.step < self.invulnerable_until

    def balrog_fight(self, obs: Observation, view: View) -> Decision | None:
        """The Balrog in view on its levels, both fire resistances up (the
        armour or ring and the Resist Heat timer: its 1000 breath as 111):
        fight it as a Priest does. Orb of Draining in line first (3d6 + level,
        doubled on the evil since 2026-11-12: about 101 for 7 mana, a full
        161 about 2,300 against its fixed 3,000 HP), then Dispel Evil (up to
        3 x level for 20), then Holy Word (up to 4 x level for 32). Short of
        BALROG_FIGHT_TURNS of its resisted worst, a heal (Holy Word: 1000 HP
        and 3 turns invulnerable, else Heal), else the escapes decide
        (maintainer, 2026-11-12: Orb first, Holy Word kept for the heal). In 36 final fights the bot cast none
        of the three, landed 4 blows, and died a median two decisions after
        it came (C64 Balrog, 2026-11-11; maintainer: "yes" to a fight plan)."""
        kind = knowledge.kinds_by_name().get(BALROG)
        # Life drain during a fight can lose clvl 40 even while protected.
        # Continue that fight; the separate dive gate still requires clvl 40.
        continuing = (self.goal.threat_depth and self.max_clvl >= MAX_CLVL
                      and self.balrog_fight_on(obs))
        if kind is None or obs.dlvl < BALROG_DLVL or not (self.balrog_bound() or continuing):
            return None
        balrog = Creature(kind[0], kind[1], BALROG)
        spots = [p for p, c in view.creatures.items() if (c.glyph, c.level) == kind]
        if not spots:
            seen = self.level.balrog_seen
            burst = self.turn_burst(balrog, obs)
            if seen is not None and obs.step - seen <= BALROG_NEAR_STEPS and obs.hp <= burst:
                resisted = self.turn_burst(balrog, obs, assume=frozenset({"fire"}))
                if obs.hp > resisted and self.magic.can(obs, RESIST_HEAT_COLD):
                    # Out of its reach only for want of the timer: a clvl 40
                    # Half-Elf Priest at 322-329 of 362, its turn 333 through
                    # the ring alone, cast Portal eight times with the Balrog
                    # out of view (resist_fire silent for an Ancient Multi-
                    # Hued Dragon's unresistable gas) and died to that gas
                    # (C64 Balrog, 2026-11-24). The prayer, then the escapes.
                    return Decision(*self.magic.pray(RESIST_HEAT_COLD, f"HP {obs.hp}/{obs.mhp}, the Balrog near, its turn {burst}: pray {RESIST_HEAT_COLD}"))
                if obs.hp > resisted and self.resist_heat and obs.step >= self.blind_until:
                    self.picking, self.listed = RESIST_HEAT, False
                    return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp}, the Balrog near, its turn {burst}: drink Resist Heat")
                pos = self.level.balrog_pos
                far = pos is not None and chebyshev(view.pos, pos) > DANGER_RANGE
                if far and not self.resist_sustained(obs) and not self.recalling and self.recall and obs.step >= self.blind_until:
                    self.picking, self.listed = RECALL, False
                    return Decision(ord("R"), "recall",
                                    f"HP {obs.hp}/{obs.mhp}, out of Resist Heat far from the Balrog: read Word of Recall")
                if far and obs.mhp > burst and self.strong.get(HEALING, 0) and obs.step >= self.blind_until:
                    self.picking, self.listed = HEALING, False
                    return Decision(ord("Q"), "quaff",
                                    f"HP {obs.hp}/{obs.mhp}, far from the Balrog, its turn {burst}: drink Healing")
                # Out of sight, one more turn of it kills: away before any
                # heal. A clvl 40 Half-Orc Rogue at 112/445, the Balrog just
                # gone from view, cast Cure Light Wounds twice (+11 each)
                # with a Staff of Teleportation in its pack, and its next
                # breath killed it (C64 Balrog, 2026-11-14).
                return self.balrog_escape(obs, f"HP {obs.hp}/{obs.mhp}, the Balrog near, its turn {burst}")
            pos = self.level.balrog_pos
            chase_burst = self.turn_burst(balrog, obs, assume=frozenset({"fire"})) if self.resist_sustained(obs) else burst
            if pos is not None and obs.hp >= balrog_stand_hp(chase_burst, obs.mhp) and (
                    self.magic.can(obs, ORB) or self.restore_mana or self.balrog_spell(obs, castable=True) is not None):
                # Gone from view mid-fight: after it, to where it was last
                # seen, while the HP and the mana hold. A clvl 40 Half-Orc
                # Priest's Orbs left it at 684 of 3,000; it walked away, the
                # Priest explored and picked up gold for 2,000 steps, and it
                # came back healed to 874 (C64 Balrog replay, 2026-11-23).
                step = view.step_toward({pos}, avoid_monsters=True)
                decision = self.move(view, step, "fight", f"the Balrog gone from view: after it, to {pos}")
                if decision is not None:
                    return decision
                self.level.balrog_pos = None   # there, and not in view: the scouting and exploring find it
            return None
        self.level.balrog_seen = obs.step
        self.level.balrog_pos = min(spots, key=lambda p: chebyshev(p, view.pos))
        magic = self.magic
        invulnerable = self.invulnerable(obs)
        if self.resist_div(obs, "fire") < 9 and not invulnerable:
            # The renewal margin is too short for another attack, but two
            # actual timer turns still cover one guaranteed healing action.
            # At 207 HP and three turns left a Priest cast Portal repeatedly
            # instead, exhausted its mana, and lost the fight.
            if (obs.abi is not None and hasattr(obs.abi, "zp_eff_resist")
                    and 1 < obs.zp8("zp_eff_resist") <= RESIST_TIMER_LOW
                    and self.resist_div(obs, "fire", lasting=True) >= 3
                    and self.strong.get(HEALING, 0) and obs.step >= self.blind_until):
                assume = frozenset({"fire"})
                bursts = [self.turn_burst(c, obs, assume=assume) for c in view.creatures.values()]
                bursts += self.remembered_bursts(obs, assume=assume)
                worst = max(bursts, default=0)
                if obs.hp < balrog_stand_hp(worst, obs.mhp) and worst < BREATH_LETHAL * obs.mhp:
                    self.picking, self.listed = HEALING, False
                    return Decision(ord("Q"), "quaff", "the Balrog's fire timer low: drink Healing before renewing it")
            return None   # resist_fire (just before) brings the timer up; without it, the escapes
        burst = self.turn_burst(balrog, obs)
        # Two of its turns, capped below full while a heal is left (balrog_
        # stand_hp); with none, nothing to loop on: the two turns.
        heal_left = self.strong.get(HEALING, 0) or self.extra[INVULNERABILITY] or any(
            magic.can(obs, spell) for spell in (HOLY_WORD, HEAL))
        stand = balrog_stand_hp(burst, obs.mhp) if heal_left else BALROG_FIGHT_TURNS * burst
        if obs.hp < stand and not invulnerable:
            if self.strong.get(HEALING, 0) and obs.step >= self.blind_until:
                # A Potion of Healing first: Holy Word's 32 mana is five Orbs.
                # A clvl 40 Half-Orc Priest healed by prayer, ran out of mana
                # with the Balrog at 668 of 3,000, and the next level's was
                # whole again (C64 Balrog, 2026-11-23).
                self.picking, self.listed = HEALING, False
                return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp}, the Balrog's {burst} a turn: drink Healing")
            if obs.hp <= burst:
                # One more turn kills: a teleport that cannot fail before a
                # prayer that can. The same Priest's Holy Word failed at 133
                # and again at 83 HP (C64 Balrog, 2026-11-23).
                far = self.far_escape(obs, f"HP {obs.hp}/{obs.mhp}, the Balrog's {burst} a turn")
                if far is not None:
                    return far
            for spell in (HOLY_WORD, HEAL):
                if magic.can(obs, spell):
                    return Decision(*magic.pray(spell, f"HP {obs.hp}/{obs.mhp}, the Balrog's {burst} a turn: pray {spell}"))
            if self.extra[INVULNERABILITY]:
                self.picking, self.listed = INVULNERABILITY, False
                return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp}, the Balrog's {burst} a turn: drink Invulnerability")
            # No heal left: away, not the blows. A clvl 40 Half-Orc Priest
            # out of mana read Word of Recall and, waiting for it, struck the
            # Balrog beside it from 331 HP to death (C64 Balrog, 2026-11-23).
            return self.balrog_escape(obs, f"HP {obs.hp}/{obs.mhp}, the Balrog's {burst} a turn, no heal left")
        pos = min(spots, key=lambda p: chebyshev(p, view.pos))
        step = self.line_to(view, pos, missile=True)
        adjacent = chebyshev(pos, view.pos) == 1
        melee_damage = self.balrog_melee(obs)
        blows = melee_damage > 0
        # Ranged attacks must beat the adjacent melee counted in the budget.
        melee = melee_damage if adjacent and blows else 0.0
        # At hand (beside it, or in line for the Orb or a wand): its turns
        # that cannot hurt first, then Super Heroism, as a player drinks them
        # when the fight starts. Counted in balrog_damage, kept for it.
        if adjacent or (step is not None and chebyshev(pos, view.pos) <= ORB_RANGE):
            if self.extra[INVULNERABILITY] and not invulnerable:
                self.picking, self.listed = INVULNERABILITY, False
                return Decision(ord("Q"), "quaff", "the Balrog at hand: drink Invulnerability")
            if self.extra[SUPER_HEROISM] and obs.step >= self.heroic_until:
                self.picking, self.listed = SUPER_HEROISM, False
                self.heroic_until = obs.step + HEROISM_TURNS
                return Decision(ord("Q"), "quaff", "the Balrog at hand: drink Super Heroism")
        if step is not None and chebyshev(pos, view.pos) <= ORB_RANGE and magic.can(obs, ORB):
            self.pending = DIRS[step]
            self.aimed = (pos, view.creatures[pos].glyph)
            return Decision(*magic.pray(ORB, "the Balrog in line, its fire resisted: pray Orb of Draining"))
        mage = self.balrog_spell(obs, castable=True)
        in_line = step is not None and chebyshev(pos, view.pos) <= FIRE_RANGE
        best = self.balrog_spell(obs)
        if (best is not None and best[1] > melee and self.restore_mana
                and (mage is None or mage[1] < best[1] / 2) and in_line):
            # The bar spent to Magic Missile's 7: another bar for Frost Ball's 33.
            self.picking, self.listed = RESTORE_MANA, False
            return Decision(ord("Q"), "quaff", f"mana short of {best[0]} at the Balrog: drink Restore Mana")
        if mage is not None and in_line:
            if not self.hasted and magic.can(obs, HASTE_SELF):
                return Decision(*magic.pray(HASTE_SELF, "the Balrog in line: cast Haste Self, two turns to its one"))
            charged = [w for w in ATTACK_WANDS if self.wands.get(w, 0) > 0]
            if mage[1] > melee and (not charged or mage[1] >= max(self.balrog_hurt(w, ATTACK_WANDS[w]) for w in charged)):
                self.pending = DIRS[step]
                self.aimed = (pos, view.creatures[pos].glyph)
                return Decision(*magic.pray(mage[0], f"the Balrog in line, its fire resisted: cast {mage[0]} ({mage[1]:.0f})"))
        for spell in (DISPEL_EVIL, HOLY_WORD) if not magic.can(obs, ORB) else ():
            # Not while the Orb can be cast: Dispel Evil's 20 mana for ~60 is
            # three Orbs' for fewer than one; into line instead (same fight).
            if magic.can(obs, spell):
                return Decision(*magic.pray(spell, f"the Balrog in view, its fire resisted: pray {spell}"))
        if any(magic.can(obs, spell) for spell in (ORB, DISPEL_EVIL, HOLY_WORD)) or (mage is not None and not in_line):
            return self.approach_balrog(obs, view, pos)
        prays = any(spell in magic.known for spell in (ORB, DISPEL_EVIL, HOLY_WORD)) or self.balrog_spell(obs) is not None
        if self.restore_mana and prays and (best is None or best[1] > melee):
            self.picking, self.listed = RESTORE_MANA, False
            return Decision(ord("Q"), "quaff", "out of mana with the Balrog: drink Restore Mana")
        # No prayer for it, or none castable: the attack wands, the strongest
        # charged, as the Orb is aimed; a Rogue learns no attack spell, and
        # its wands and bolts are what balrog_damage counted. Out of line,
        # the launcher (shoot) and the closing in come after.
        wands = [w for w in ATTACK_WANDS if self.wands.get(w, 0) > 0]
        if wands and step is not None and chebyshev(pos, view.pos) <= FIRE_RANGE:
            wand = max(wands, key=lambda w: self.balrog_hurt(w, ATTACK_WANDS[w]))
            if self.balrog_hurt(wand, ATTACK_WANDS[wand]) > melee:
                self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
                self.aimed = (pos, view.creatures[pos].glyph)
                return Decision(KEY_AIM, "aim", f"the Balrog in line, its fire resisted: aim the {wand} at it")
        if blows and adjacent:
            # A fighter's blows, which balrog_damage counted: a night of
            # Warriors and Rogues read Word of Recall once their wands were
            # spent, and none ever struck it (C64 Balrog, 2026-11-15).
            self.last_attack = (pos, view.creatures[pos].glyph)
            return Decision(DIRS[(pos[0] - view.pos[0], pos[1] - view.pos[1])], "fight",
                            "the Balrog beside, its fire resisted: attack it")
        if wands or (not prays and self.launcher is not None and self.ammo > 0):
            return None if in_line else self.approach_balrog(obs, view, pos)
        if blows and not prays:
            return self.approach_balrog(obs, view, pos)
        # Out of mana: another bar if carried, else Word of Recall while the
        # HP holds, and the wands and escapes until it comes (maintainer,
        # 2026-11-12: "out of mana is ok if they don't have any gain mana
        # potions"). A clvl 40 Priest with 5 Words of Recall spent its mana,
        # fought on at 500-650 of 780 and died (C64 Balrog, 2026-11-12).
        if not self.recalling and self.recall and obs.step >= self.blind_until:
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", "out of mana with the Balrog: read Word of Recall")
        return None

    def approach_balrog(self, obs: Observation, view: View, pos: Pos) -> Decision | None:
        """Close with the known boss; reveal a missing route before abandoning its floor."""
        if self.level.deadly is not None or self.recalling:
            return None
        if chebyshev(pos, view.pos) == 1 and view.type_at(*pos) not in WALKABLE_TYPES | {UNKNOWN}:
            # A phasing boss in a wall cannot be hit by bolts: draw it onto floor.
            away = ((view.pos[0] > pos[0]) - (view.pos[0] < pos[0]),
                    (view.pos[1] > pos[1]) - (view.pos[1] < pos[1]))
            current = self.danger(view.pos, view, obs)
            choices = []
            for order, step in enumerate(sorted(DIRS, key=lambda d: d != away)):
                target = (view.pos[0] + step[0], view.pos[1] + step[1])
                if (view.passable(*target, avoid_monsters=True) and view.type_at(*target) != TYPE_TRAP
                        and chebyshev(target, pos) > 1
                        and (danger := self.danger(target, view, obs)) <= current):
                    choices.append((danger, order, step))
            for _, _, step in sorted(choices):
                decision = self.move(view, step, "fight", "draw the Balrog out of blocking terrain")
                if decision is not None:
                    return decision
            return None
        step = view.step_toward({pos}, avoid_monsters=True)
        decision = self.move(view, step, "fight", "approach the Balrog to get into attack range")
        if decision is not None:
            return decision
        if (self.mapping_scrolls > 0 and not self.level.mapped and obs.step >= self.blind_until
                and chebyshev(pos, view.pos) > DANGER_RANGE
                and self.danger(view.pos, view, obs) <= REST_DANGER * max(obs.hp, 1)):
            self.level.mapped = True
            self.picking, self.listed = MAGIC_MAPPING, False
            return Decision(ord("R"), "scout", "Balrog seen but no known route: read Scroll of Magic Mapping")
        return None

    def protect_evil(self, obs: Observation, view: View) -> Decision | None:
        """An evil creature close that strikes, at or below the character's
        level: Protection from Evil, its blows repelled with no roll (VMS
        creature.inc make_attack; core/6502/monster_attack.s), the prayer when
        known and the mana spares it, else a scroll carried. Most of what
        kills on the way to level 40 is evil. Not the Balrog: its level is
        100. Not hurt or fleeing: the escape comes first."""
        if obs.dlvl < PROTECT_DLVL or obs.step < self.protect_until or obs.hp < RETREAT_HP * obs.mhp \
                or self.level.retreat_to is not None:
            return None
        evil, strikes = knowledge.evil_kinds(), knowledge.attacks()
        if not any(chebyshev(p, view.pos) <= 3 and (c.glyph, c.level) in evil and (c.glyph, c.level) in strikes
                   and c.level <= obs.clvl for p, c in view.creatures.items()):
            return None
        why = "an evil creature close, its blows repelled at this level"
        if PROTECT_EVIL in self.magic.known and self.magic.spare(obs, PROTECT_EVIL):
            return Decision(*self.magic.pray(PROTECT_EVIL, f"{why}: pray {PROTECT_EVIL}"))
        if self.extra[PROTECT_SCROLL] and obs.step >= self.blind_until:
            self.picking, self.listed = PROTECT_SCROLL, False
            return Decision(ord("R"), "protect", f"{why}: read Protect from Evil")
        return None

    def balrog_escape(self, obs: Observation, why: str) -> Decision | None:
        """Away from the Balrog: the long jumps, a teleport spell, else Word
        of Recall (15-35 turns, the wait spent healing and escaping)."""
        far = self.far_escape(obs, why)
        if far is not None:
            return far
        for spell in (TELEPORT_SELF, PORTAL):
            if self.magic.can(obs, spell):
                return Decision(*self.magic.pray(spell, f"{why}: cast {spell}"))
        if not self.recalling and self.recall and obs.step >= self.blind_until:
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", f"{why}: read Word of Recall")
        return None

    def remembered_bursts(self, obs: Observation, lasting: bool = False,
                          assume: frozenset[str] = frozenset()) -> list[int]:
        """The bursts of the breathers seen on the level in BREATHER_MEMORY
        steps, each divided by the resistance to its own elements."""
        return [burst // self.elements_div(obs, elements, lasting, assume)
                for elements, (step, burst) in self.level.breathers.items() if obs.step - step < BREATHER_MEMORY]

    def paralyzers_in_view(self, view: View) -> list[Pos]:
        """Where the creatures in view whose touch has paralysed the bot are
        (by name when identified, else by glyph); none with Free Action."""
        if self.free_action():
            return []
        glyphs = knowledge.glyphs_of()
        bad = {g for name in self.paralyzers for g in glyphs.get(name, ())}
        # And by the lore, before the first one: a clvl 34 Dwarf Priest with
        # no Free Action was paralysed by an Iridescent Beetle's gaze on DL31
        # again and again, its "paralyzes y" cut by -more- and never learned,
        # and spent its one free turn on Resist Heat (C64 Balrog, 2026-11-24).
        lore = knowledge.paralyzer_kinds()
        return [p for p, c in view.creatures.items()
                if (c.name in self.paralyzers if c.name else c.glyph in bad) or (c.glyph, c.level) in lore]

    def shake_paralyzer(self, obs: Observation, view: View) -> None | Decision:
        """Beside a creature whose touch has paralysed the bot (learned from
        "the X paralyzes you."): out of its reach before anything else, as a
        player without Free Action does; every turn beside it may be several more
        paralysed. A level-35 Priest woke at 67/253 beside an Iridescent
        Beetle and an Umber Hulk, drank a potion and prayed there, and was
        paralysed again and beaten to death (C64 Balrog, 2026-11-07). The
        long escapes first, then a Wand of Teleport Away at it, then Phase
        Door, then a step out of its reach: one that follows spends its move
        closing in, not on a blow. A level-37 Gnome Warrior with no scroll of
        either kept stepping from an Iridescent Beetle, two Wands of Teleport
        Away in its pack, until a walk to the stairs stepped back beside it:
        paralysed from 448/459 to death (C64 Balrog, 2026-11-13)."""
        if obs.dlvl == 0:
            return None
        near = [p for p in self.paralyzers_in_view(view)
                if chebyshev(p, view.pos) == 1
                and not (p == self.level.clear_target
                         and (self.stationary(view.creatures[p])
                              or self.avoided(view.creatures[p])
                              or not self.motion.is_confirmed_mobile(view.creatures[p])))]
        if not near:
            return None
        why = f"beside the '{view.creatures[near[0]].glyph}' that paralyses"
        magic = self.magic

        def _escape() -> Decision | None:
            far = self.far_escape(obs, why)
            if far is not None:
                return far
            for spell in (TELEPORT_SELF, PORTAL):
                if magic.can(obs, spell):
                    return Decision(*magic.pray(spell, f"{why}: cast {spell}"))
            mobile = [p for p in near if not self.stationary(view.creatures[p])]
            if mobile and self.wands.get(TELEPORT_AWAY, 0) > 0 and obs.step >= self.blind_until:
                step = (mobile[0][0] - view.pos[0], mobile[0][1] - view.pos[1])
                self.picking, self.listed, self.pending, self.last_aimed = TELEPORT_AWAY, False, DIRS[step], TELEPORT_AWAY
                return Decision(KEY_AIM, "phase", f"{why}: aim the {TELEPORT_AWAY} at it")
            if self.phase and obs.step >= self.blind_until:
                self.picking, self.listed = PHASE, False
                self.level.phased = obs.step
                return Decision(ord("R"), "phase", f"{why}: read Phase Door")
            if magic.can(obs, PHASE_DOOR):
                self.level.phased = obs.step
                return Decision(*magic.pray(PHASE_DOOR, f"{why}: cast Phase Door"))
            for (dx, dy), key in DIRS.items():
                x, y = view.pos[0] + dx, view.pos[1] + dy
                if view.passable(x, y, avoid_monsters=True) and all(chebyshev(p, (x, y)) > 1 for p in near):
                    return Decision(key, "retreat", f"{why}: out of its reach")
            return None

        decision = _escape()
        if decision is not None:
            self.level.route = []
        return decision

    def note_breathers(self, obs: Observation, view: View) -> None:
        """The biggest turn's worth of breath or spells of a creature in view
        (``turn_burst`` unresisted: a fast breather breathes twice), by the
        elements that divide it, and when: ``rest`` keeps the bot resting
        until it could take one."""
        if not obs.dlvl:
            return
        burst, infos, moves = knowledge.spell_burst(), knowledge.breath_info(), self.moves()
        for pos, c in view.creatures.items():
            if self.departure_burst(c, obs) >= BREATH_LETHAL * obs.mhp:
                # The level is one to leave the moment such a creature is seen,
                # whichever layer decides this turn: a level-37 Priest saw an
                # Ancient White Dragon (468 a turn), resisted and made for the
                # stairs, was breathed on, teleported, then rested and explored
                # with "a breath of 468 about" until the next unresisted breath
                # (C64 Balrog, 2026-11-09). leave_deadly set it only when it ran.
                if self.level.deadly is None:
                    self.level.deadly = pos
                self.level.deadly_oneshot = True
                self.level.deadly_drain = False
            key = (c.glyph, c.level)
            if key not in burst:
                continue
            times = max(1.0, moves.get(key, 1.0))
            breath, elements, other = infos.get(key, (0, frozenset(), burst[key]))
            for kind, most in ((elements, breath), (frozenset(), other)):
                if most:
                    self.remember_burst(obs, kind, int(most * times))

    def remember_burst(self, obs: Observation, elements: frozenset[str], burst: int) -> None:
        held = self.level.breathers.get(elements)
        self.level.breathers[elements] = (obs.step, max(burst, held[1] if held else 0))
        held_all = self.level.breather
        self.level.breather = (obs.step, max(burst, held_all[1] if held_all else 0))

    def note_breath(self, obs: Observation, view: View, loss: int, element: str | None = None) -> None:
        """A breath just taken, ``loss`` HP: the next is as big
        (``breath_guard``), and one that could kill from full HP makes the
        level one to leave (``leave_deadly``), seen or not. A level-34
        Half-Troll Priest took 232 of 245 from an Ancient Blue Dragon in the
        dark, prayed Cure Medium Wounds four times where it stood, and the
        second breath killed it (C64 Balrog, 2026-11-07)."""
        # A breath taken under the Resist Heat timer was a third of the next:
        # a level-36 Priest took 50 resisted from an unseen Mature Black
        # Dragon, explored on at 121/264, and its next breath did 153 (C64
        # Balrog, 2026-11-08). Kept as the lasting resistance leaves it, and as
        # a breather about (rest heals first).
        # Resistance is by element (monster_cast_breath): an element not known
        # was not resisted.
        raw = loss * (self.resist_div(obs, element) if element else 1)
        named = BREATHER_NAMED.findall(self.seen_messages)
        balrog = knowledge.kinds_by_name().get(BALROG)
        if element == "fire" and named and set(named) == {BALROG} and balrog is not None \
                and len(named) == len(BREATHES.findall(self.seen_messages)) \
                and self.protected_balrog(Creature(*balrog, BALROG), obs):
            # Known fire from the prepared-for boss is handled by balrog_fight;
            # it is not an unknown breath that might double after resistance expires.
            self.level.breath = None
            self.remember_burst(obs, frozenset({"fire"}), raw)
            return
        loss = raw // (self.resist_div(obs, element, lasting=True) if element else 1)
        # A named breather by its own lore too: the element taken need not be
        # its worst. A clvl 40 Priest at 806 took an unseen Ancient
        # Multi-Hued Dragon's fire through its resistance (231), ran for the
        # stairs at 575, and its gas (693, nothing resists it) killed it (C64
        # Balrog, 2026-11-12).
        kinds = knowledge.kinds_by_name()
        for name in named:
            kind = kinds.get(name)
            if kind is not None:
                loss = max(loss, self.burst_now(kind, obs, lasting=True, name=name))
        self.level.breath = (obs.step, loss)
        burst = knowledge.spell_burst()
        unseen = not any((c.glyph, c.level) in burst for c in view.creatures.values())
        # Out of sight it is weighed as breath_guard weighs it, as big again
        # before the bot finds it or gets away: a level-37 Priest took 106
        # from an unseen Mature Multi-Hued Dragon, cast Portal, explored on at
        # 189/295 (one breath of 106 did not keep it resting) and died to the
        # next, 212 (C64 Balrog, 2026-11-09).
        self.remember_burst(obs, frozenset({element}) if element else frozenset(),
                            raw * UNSEEN_BREATHS if unseen else raw)
        if loss >= RESIST_WORTH * obs.mhp:
            self.level.breaths_taken += 1
            self.level.deadly_drain = False
        # With no Potion of Healing, two breaths from full: nothing bridges
        # them (breath_guard). Three clvl 32-37 Rogues took one breath of
        # about 234 from an Ancient White Dragon, stayed, and died to the next
        # healing a few HP a turn (C64 Balrog, 2026-11-21 and 22).
        breaths = 1 if self.strong.get(HEALING, 0) else 2
        oneshot = breaths * loss >= BREATH_LETHAL * obs.mhp
        if self.level.deadly is None and (oneshot or self.level.breaths_taken >= BREATHS_TO_LEAVE):
            # A breather that keeps finding the bot is one to leave too, not
            # only one that could kill from full HP: a level-37 Priest took
            # four breaths of 100 from a Young Multi-Hued Dragon on one level,
            # healing and exploring between them, and died to the last (C64
            # Balrog, 2026-11-09).
            self.level.deadly = view.pos
            self.level.deadly_oneshot = oneshot
        elif oneshot:
            self.level.deadly_oneshot = True
        if oneshot:
            self.level.deadly_drain = False

    def breath_guard(self, obs: Observation, view: View) -> Decision | None:
        """A caster in view whose biggest breath or spell alone could kill
        (BREATH_LETHAL of the HP): not one more turn in its sight. ``danger``
        weighs a spell by how often it is cast, a Young Red Dragon's 96-HP
        breath as about 38: a level-32 Dwarf Priest healed to 89/166 and
        walked on in its sight, and a level-33 Paladin prayed Cure Light
        Wounds at 89/304 beside an Ancient White Dragon; one breath each
        (2026-11-07). A potion that lifts the HP over it, else the farthest
        escape at hand, else a step out of its line of sight."""
        if obs.dlvl == 0:
            return None
        # With no Potion of Healing left, two breaths: nothing bridges them.
        # A clvl 37 Half-Orc Rogue at 412 took three of 234 from an Ancient
        # White Dragon, drank its two Healings after the first two, fought an
        # 'R' in the dragon's sight while Word of Recall read, and the fourth
        # killed it from 178 (C64 Balrog, 2026-11-22). A breather's alone: a
        # spell is answered in a fight, and Human Mages at clvl 2-7 read a
        # Novice caster's 24 as 48, cast Phase Door 30-200 times a game and
        # died on DL1-2 in eight of eight games (build queue, 2026-11-23).
        doubled = not self.strong.get(HEALING, 0)
        breathers = knowledge.breath_info()
        def burst(c: Creature) -> int:
            return self.turn_burst(c, obs) * (2 if doubled and (c.glyph, c.level) in breathers else 1)
        lethal = {p: burst(c) for p, c in view.creatures.items()
                  if not self.stationary(c) and burst(c) >= BREATH_LETHAL * obs.hp
                  and self.sees(view, view.pos, p)}
        breath = self.level.breath
        if lethal:
            top = max(lethal, key=lethal.get)
            worst = lethal[top]
            who = f"the '{view.creatures[top].glyph}'"
            if (doubled and self.level.deadly is None and worst >= BREATH_LETHAL * obs.mhp
                    and not any(self.magic.can(obs, s) for s in (HOLY_WORD, HEAL))):
                # Fleeing a breather two breaths of which kill from full HP
                # with no Potion of Healing: leave the level once out of sight,
                # not collect gold and explore back into it (C64 Balrog,
                # 2026-11-25: clvl 39 Half-Elf Rogue on DL39).
                self.level.deadly = top
        elif breath is not None and obs.step - breath[0] < UNSEEN_BREATH_STEPS \
                and UNSEEN_BREATHS * breath[1] >= BREATH_LETHAL * obs.hp:
            # Breathed on from out of sight: as big again, from who knows
            # where, and with no sight line to step out of, twice before the
            # bot finds it or gets away. A level-37 Priest took 106 from an
            # unseen Young Multi-Hued Dragon, explored on at 179/285, and was
            # at 74 after the next (C64 Balrog, 2026-11-08).
            worst, who = UNSEEN_BREATHS * breath[1], "breaths unseen"
        else:
            return None
        save_healing = (
            obs.dlvl < BALROG_DLVL and self.balrog_preparing()
            and self.goal.klass not in ("priest", "paladin")
            and not any(s in self.magic.known for s in (HOLY_WORD, HEAL))
        )
        for potion in sorted(POTION_HEAL, key=POTION_HEAL.get, reverse=True):
            if (potion == HEALING and save_healing) or not self.potion_ready(potion, obs):
                continue
            if obs.hp + min(POTION_HEAL[potion], obs.mhp - obs.hp) > worst / BREATH_LETHAL \
                    and (potion == HEALING or obs.hp + POTION_HEAL[potion] <= obs.mhp):
                self.picking, self.listed = potion, False
                return Decision(ord("Q"), "quaff", f"{who} could breathe {worst}: drink {drink_name(potion)}")
        magic = self.magic
        far = self.far_escape(obs, f"{who} could breathe {worst}")
        if far is not None:
            return far
        if (save_healing and self.potion_ready(HEALING, obs) and obs.step >= self.blind_until
                and obs.hp + min(POTION_HEAL[HEALING], obs.mhp - obs.hp) > worst / BREATH_LETHAL):
            self.picking, self.listed = HEALING, False
            return Decision(ord("Q"), "quaff", f"{who} could breathe {worst}: drink {drink_name(HEALING)}")
        for spell in (TELEPORT_SELF, PORTAL):
            if magic.can(obs, spell):
                return Decision(*magic.pray(spell, f"{who} could breathe {worst}: cast {spell}"))
        hidden = []
        for (dx, dy), key in DIRS.items() if lethal else ():   # unseen: no sight line to step out of
            x, y = view.pos[0] + dx, view.pos[1] + dy
            if view.passable(x, y, avoid_monsters=True) and not any(self.sees(view, (x, y), p) for p in lethal):
                hidden.append((min(chebyshev(p, (x, y)) for p in lethal), key))
        if hidden:
            return Decision(max(hidden)[1], "retreat", f"{who} could breathe {worst}: out of its sight")
        if len(lethal) == 1 and self.wands.get(TELEPORT_AWAY, 0) > 0 and obs.step >= self.blind_until:
            target = next(iter(lethal))
            balrog_kind = knowledge.kinds_by_name().get(BALROG)
            creature = view.creatures[target]
            is_balrog = self.balrog_bound() and obs.dlvl >= BALROG_DLVL and (creature.glyph, creature.level) == balrog_kind
            step = self.line_to(view, target, missile=True) if not is_balrog else None
            if step is not None and chebyshev(target, view.pos) <= FIRE_RANGE:
                self.picking, self.listed, self.pending, self.last_aimed = TELEPORT_AWAY, False, DIRS[step], TELEPORT_AWAY
                return Decision(KEY_AIM, "phase", f"{who} could breathe {worst}: aim the {TELEPORT_AWAY} at it")
        if (not lethal and breath is not None and self.level.phased is not None
                and self.level.phased >= breath[0] and obs.step - self.level.phased < UNSEEN_BREATH_STEPS):
            # Unseen, a Phase Door breaks no sight line: once a window, then
            # a heal, then leave_deadly's stairs or Word of Recall. A clvl 40
            # Priest at 190/410 read Phase Door twenty times running from an
            # unseen Balrog, was found, held and burned to death (C64 Balrog,
            # 2026-11-12). Only a heal that lifts the HP over it: a clvl 35
            # Gnome Rogue drank seven Cure Serious Wounds and prayed Cure Light
            # Wounds against 468, and a breath killed it from 108 (2026-11-21);
            # without one, leave_deadly's stairs or Word of Recall.
            if obs.hp + POTION_HEAL[HEALING] > worst / BREATH_LETHAL and self.potion_ready(HEALING, obs):
                return self.heal_now(obs, f"{who} could breathe {worst}")
            return None
        def note_phase() -> None:
            if self.level.phased is not None and obs.step - self.level.phased <= PHASE_AGAIN:
                self.level.caught += 1
                if self.level.caught >= CAUGHT_TO_LEAVE and self.level.deadly is None:
                    self.level.deadly = view.pos
            self.level.phased = obs.step

        if self.phase and obs.step >= self.blind_until:
            self.picking, self.listed = PHASE, False
            note_phase()
            return Decision(ord("R"), "phase", f"{who} could breathe {worst}: read Phase Door")
        if magic.can(obs, PHASE_DOOR):
            note_phase()
            return Decision(*magic.pray(PHASE_DOOR, f"{who} could breathe {worst}: cast Phase Door"))
        cur_dist = min((chebyshev(p, view.pos) for p in lethal), default=0)
        if lethal and (self.recalling
                       or (not self.clw and not any(self.strong.values()) and cur_dist == 1)):
            # Out of escapes and potions beside a lethal breather (or while
            # Word of Recall counts down in a lethal breather's sight): step to
            # stairs or away rather than aim wands or let fight() trade blows
            # (C64 Balrog, clvl 39 Halfling Warrior on DL39).
            here = view.type_at(*view.pos)
            if here == TYPE_STAIRS_UP:
                return Decision(ord("<"), "retreat", f"{who} could breathe {worst}: take the up stairs")
            if here == TYPE_STAIRS_DN and self.deeper_ok(obs):
                return Decision(ord(">"), "retreat", f"{who} could breathe {worst}: take the down stairs")
            stairs = view.stairs_up() | (view.stairs_down() if self.deeper_ok(obs) else set())
            step = view.step_toward(stairs, avoid_monsters=True, doors=False) if stairs else None
            for avoid_set in (view.creatures, lethal):
                if step is not None and step != (0, 0):
                    dest = (view.pos[0] + step[0], view.pos[1] + step[1])
                    if all(chebyshev(dest, p) > 1 for p in avoid_set) \
                            and min(chebyshev(dest, p) for p in lethal) >= cur_dist:
                        return Decision(DIRS[step], "retreat",
                                        f"{who} could breathe {worst}: step toward stairs out of reach")
                away = []
                for (dx, dy), key in sorted(DIRS.items()):
                    dest = (view.pos[0] + dx, view.pos[1] + dy)
                    if view.passable(*dest, avoid_monsters=True) and view.type_at(*dest) != TYPE_TRAP \
                            and all(chebyshev(dest, p) > 1 for p in avoid_set):
                        dist = min(chebyshev(dest, p) for p in lethal)
                        if dist > cur_dist:
                            away.append((dist, key))
                if away:
                    return Decision(max(away)[1], "retreat", f"{who} could breathe {worst}: step out of melee reach")
        return None

    def scout(self, obs: Observation, view: View) -> Decision | None:
        """Deep, with nothing in view: Detect Evil (or Detect Monsters) on
        arrival, again once the view has moved half a screen, and every
        SCOUT_EVERY steps, as a player looks before walking into the dark,
        and when a door is heard bursting open: something awake is forcing
        its way. A clvl 40 Priest scouted DL41 on arrival, heard two doors
        burst open 75 steps on, and an Ancient Multi-Hued Dragon's first
        breath, 693 at 690/690, came 14 steps later (C64 Balrog, 2026-11-12).
        Detection sees only the screen (VMS detect_evil, Umoria's panel), a
        fifth of a C64 level: "You sense no evil nearby." on arrival, then a
        Mature Red Dragon breathed 320 from the dark 68 steps on, and a Young
        Multi-Hued Dragon 106 and 105 at 340 (C64 Balrog, clvl 37,
        2026-11-08). Again only with the mana for the best heal kept."""
        if obs.dlvl < SCOUT_FROM or self.level.deadly is not None or self.threats(view) \
                or (self.walking_down(obs) and self.native_single(obs, obs.dlvl) < 0.4 * obs.mhp):
            return None
        magic = self.magic
        origin = self.view_origin(obs)
        able = magic.can
        if self.level.scouted_at is not None:
            landing = (self.balrog_bound() and obs.dlvl >= BALROG_DLVL
                       and self.level.balrog_pos is None and TELEPORT_SELF in magic.known
                       and origin is not None and origin != self.level.scouted_view)
            if not (landing or self.view_moved(obs, origin)) and obs.step - self.level.scouted_at < SCOUT_EVERY \
                    and not self.level.heard_burst:
                return None
            able = magic.spare
        spell = next((name for name in (DETECT_EVIL, DETECT_MONSTERS) if able(obs, name)), None)
        if spell is None:
            return None
        self.level.scouted_at, self.level.scouted_view = obs.step, origin
        self.level.heard_burst = False
        return Decision(*magic.pray(spell, f"scout the level: {spell}"))

    def balrog_teleport_hunt(self, obs: Observation, view: View) -> Decision | None:
        """Protected on DL50, jump to fresh views with Teleport Self after
        scouting, or spare fighter scrolls once the current view is clear."""
        if (not self.balrog_bound() or obs.dlvl < BALROG_DLVL
                or self.level.balrog_pos is not None or self.level.deadly is not None
                or self.recalling or self.adjacent or self.attacked or self.level.iggy_floor):
            return None
        kind = knowledge.kinds_by_name().get(BALROG)
        if kind is not None and any((c.glyph, c.level) == kind for c in view.creatures.values()):
            return None
        if self.resist_div(obs, "fire") < 9 or obs.hp < HUNT_HP * obs.mhp:
            return None
        if (self.goal.klass in MELEE_KLASSES and self.teleports > 3
                and not self.magic.can(obs, TELEPORT_SELF) and obs.step >= self.blind_until
                and not view.creatures and not view.unknown):
            # Three remain for escape, also preserving balrog_fighter_no_devices.
            self.picking, self.listed = TELEPORT_SCROLL, False
            return Decision(ord("R"), "phase", "Balrog not seen in this view: read spare Teleportation to search")
        if self.level.scouted_at is None or obs.step - self.level.scouted_at > 30:
            return None
        origin = self.view_origin(obs)
        if origin is not None and self.level.scouted_view is not None and origin != self.level.scouted_view:
            return None
        if DETECT_MONSTERS not in self.magic.known or not self.magic.can(obs, TELEPORT_SELF):
            return None
        mp, mmp = self.magic.mana(obs)
        if mmp <= 0:
            return None
        if mp < 0.75 * mmp:
            # Spare bars keep scouting moving instead of spending fire
            # protection walking with low mana. Keep the full fight reserve.
            if mp < 0.5 * mmp and self.restore_mana > max(RESTORE_MANA_SEARCH_RESERVE, self.restore_mana_reserve(obs)):
                self.picking, self.listed = RESTORE_MANA, False
                return Decision(ord("Q"), "quaff", "mana low while hunting Balrog: drink surplus Restore Mana")
            return None
        return Decision(*self.magic.pray(TELEPORT_SELF, "DL50 scouted without Balrog: cast Teleport Self to hunt it"))

    def leave_iggy_floor(self, obs: Observation, view: View) -> Decision | None:
        """The catalog places Evil Iggy or Balrog (catalog_place_win_creature).
        Once Iggy is observed, save the fight supplies for a fresh floor."""
        if self.goal.name != "balrog" or obs.dlvl < BALROG_DLVL or not self.level.iggy_floor or self.recalling:
            return None
        self.level.scum = True
        decision = self.eat(obs, view)
        if decision is None and not view.stairs_up() and self.mapping_scrolls > 0 \
                and not self.level.mapped and obs.step >= self.blind_until:
            self.level.mapped = True
            self.picking, self.listed = MAGIC_MAPPING, False
            return Decision(ord("R"), "scout", "Evil Iggy here instead of Balrog: read Magic Mapping for the up stairs")
        if decision is None:
            exits = view.stairs_up() | view.stairs_down()
            reachable = bool(exits) and view.step_toward(exits, avoid_monsters=True) is not None
            if not reachable:
                mp, mmp = self.magic.mana(obs)
                if self.magic.can(obs, TELEPORT_SELF) and mmp > 0 and mp >= 0.75 * mmp:
                    decision = Decision(*self.magic.pray(TELEPORT_SELF, "stairs unreachable: cast Teleport Self to find an exit"))
                elif self.recall >= 2 and obs.step >= self.blind_until:
                    self.picking, self.listed = RECALL, False
                    decision = Decision(ord("R"), "recall", "stairs unreachable: read Word of Recall")
        if decision is None:
            decision = self.stair_scum(obs, view)
        if decision is None:
            return None
        return Decision(decision.key, decision.layer, f"Evil Iggy here instead of Balrog: {decision.reason}")

    @staticmethod
    def view_origin(obs: Observation) -> Pos | None:
        """The map square at the screen's top left (zp_view_x/y), if known."""
        abi = obs.abi
        if abi is None or not hasattr(abi, "zp_view_x") or not hasattr(abi, "zp_view_y"):
            return None
        return (obs.zp8("zp_view_x"), obs.zp8("zp_view_y"))

    def view_moved(self, obs: Observation, origin: Pos | None) -> bool:
        """The view has moved half a screen or more since the last scouting:
        new ground on it that Detect Evil has not seen."""
        held = self.level.scouted_view
        if origin is None or held is None or obs.abi is None:
            return False
        width = getattr(obs.abi, "hal_layout_viewport_w", 38)
        height = getattr(obs.abi, "hal_layout_viewport_h", 19)
        return abs(origin[0] - held[0]) * 2 >= width or abs(origin[1] - held[1]) * 2 >= height

    def speed_steps(self) -> int:
        """The player's lasting speed steps: one each Ring of Speed worn
        (MON-026; a haste timer is not counted on)."""
        return sum(name.startswith("Ring of Speed") for name in self.jewel_names.values())

    def moves(self) -> dict[tuple[str, int], float]:
        """Learned creature moves per turn against this player's speed
        (MON-026, Umoria monsterMovementRate): a creature's cadence less the
        player's steps, two moves a turn at 2 or more, one at 1, one in
        ``2 - s`` turns at ``s <= 0``."""
        steps = self.speed_steps()
        version = self.motion.version
        if steps != self._moves_steps or version != self._moves_version:
            self._moves_cache = self.motion.moves(steps)
            self._moves_steps = steps
            self._moves_version = version
        return self._moves_cache

    def turn_burst(self, c: Creature, obs: Observation, lasting: bool = False,
                   assume: frozenset[str] = frozenset()) -> int:
        """The most a creature's spells or breath can do before the bot's
        next turn: one burst (``knowledge.spell_burst``, resistance divided
        out) for each move it makes a turn. Ancient dragons are fast: a
        level-37 Priest at 186/296 HP fought an Ancient White Dragon whose
        234-HP breath looked survivable and was breathed on twice, 468, in
        one turn (C64 Balrog, 2026-11-08)."""
        one = self.burst_now((c.glyph, c.level), obs, lasting, assume, c.name)
        return int(one * max(1.0, self.motion.moves_for(c, self.speed_steps())))

    def protected_balrog(self, c: Creature, obs: Observation) -> bool:
        continuing = (self.goal.threat_depth and self.max_clvl >= MAX_CLVL and self.balrog_fight_on(obs))
        return (obs.dlvl >= BALROG_DLVL and (self.balrog_bound() or continuing)
                and (c.glyph, c.level) == knowledge.kinds_by_name().get(BALROG)
                and (self.resist_sustained(obs) or self.resist_div(obs, "fire") >= 9))

    def departure_burst(self, c: Creature, obs: Observation) -> int:
        """A reason to leave the floor, including protection sustained for the Balrog."""
        if self.protected_balrog(c, obs):
            return self.turn_burst(c, obs, assume=frozenset({"fire"}))
        return self.turn_burst(c, obs, lasting=True)

    def leave_deadly(self, obs: Observation, view: View) -> Decision | None:
        """A creature seen or detected that could kill from full HP with one
        breath or spell (BREATH_LETHAL of max HP): leave the level, by the
        stairs underfoot, the nearest known ones, or Word of Recall. Ancient
        dragons breathed 200-230 at a 245-HP Priest (2026-11-07). Before the
        potions and prayers (choose): a level-39 Priest detected an Ancient
        Multi-Hued Dragon on DL49, prayed Chant for the fight and was breathed
        on for 690 (C64 Balrog, 2026-11-10)."""
        if obs.dlvl == 0:
            return None
        for p, c in view.creatures.items():
            if self.departure_burst(c, obs) >= BREATH_LETHAL * obs.mhp:
                self.level.deadly, self.level.deadly_drain, self.level.deadly_oneshot = p, False, True
        kinds = knowledge.kinds_by_name()
        for name in NAMED_ACT.findall(self.seen_messages):
            # Unseen but named, and in reach: it just cast at the bot. A ready
            # clvl 40 Priest on DL50 resisted an Ancient Multi-Hued Dragon's
            # spell, explored on for gold, and its gas breath did 693 from
            # full HP (C64 Balrog, 2026-11-11). Behind -more- too, and its
            # other spells: another was confused by one, then its "casts a
            # spell" came behind -more-, and it explored on (same day).
            kind = kinds.get(name)
            if self.level.deadly is None and kind is not None \
                    and self.departure_burst(Creature(*kind, name), obs) >= BREATH_LETHAL * obs.mhp:
                self.level.deadly, self.level.deadly_drain, self.level.deadly_oneshot = view.pos, False, True
        if self.level.deadly is None and self.level.drains >= DRAINS_TO_LEAVE:
            # Drained again and again here, potions or not: something keeps
            # finding it, unseen as often as not. A clvl 34 Dwarf Priest met a
            # Banshee on DL31 and lost 35% of its experience, a level with it,
            # in ten minutes, its Restore Life Levels gone (C64 Balrog,
            # 2026-11-24).
            self.level.deadly, self.level.deadly_drain = view.pos, True
        if not self.restores.get(RESTORE_LIFE) and self.level.deadly is None and (
                self.level.drained_bare or any(self.drainer(c) for c in view.creatures.values())):
            # Drained with nothing to restore it, or a drainer in view: the
            # level is left, as a player without Restore Life Levels leaves
            # Wights and Vampires. Warriors melee'd them on DL38-39 and lost a
            # level or two a run, 20,000-40,000 experience an hour (C64
            # Balrog, 2026-11-21).
            self.level.deadly, self.level.deadly_drain = view.pos, True
        if self.level.deadly is None:
            return None
        if self.level.deadly_drain and (self.food_low()
                                        or any(w in status_states(obs) for w in ("Hungry", "Weak", "Faint"))):
            # A drain is no breath: short of food, eating and the walk to town
            # for it come first. A clvl 38 Human Rogue, drained with no
            # Restore Life Levels and its Word of Recall spent, walked a lap
            # "to the stairs" on DL4 for 953 steps and starved at 1/423 HP
            # (C64 Balrog, 2026-11-22). By the status line too: a clvl 36 Elf
            # Mage's count still showed food, and it starved Faint the same way
            # (same day).
            return None
        here = view.type_at(*view.pos)
        if here == TYPE_STAIRS_UP or (here == TYPE_STAIRS_DN and self.deeper_ok(obs)):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "leave",
                            "a creature here could kill in one breath: take the stairs")
        hero = self.heroism_now(obs, view)
        if hero is not None:
            return hero
        deadly = self.level.deadly
        if chebyshev(deadly, view.pos) <= BREATH_REACH and self.level.deadly_jump != deadly:
            # Within its breath's reach: away at once, then Recall. Word of
            # Recall takes 15-35 turns: a level-39 Priest detected an Ancient
            # Multi-Hued Dragon on DL49, read it, walked two steps and was
            # breathed on for 690 (C64 Balrog, 2026-11-10).
            jump = self.far_escape(obs, "a creature that could kill in one breath is near")
            if jump is not None:
                self.level.deadly_jump = deadly
                return jump
        beside = [p for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1 and not self.stationary(c)]
        drainer_beside = self.drainer_contact(view)
        if self.level.deadly_drain and drainer_beside and self.magic.can(obs, PORTAL):
            self.level.phased = obs.step
            return Decision(*self.magic.pray(PORTAL, "a drainer is still beside: pray Portal"))
        if beside and self.phase and obs.step >= self.blind_until \
                and (self.level.phased is None or obs.step - self.level.phased > PHASE_AGAIN):
            # In its reach with no long escape: out of contact first, then
            # Recall or the stairs. A clvl 38 Warrior with 3 Phase Doors read
            # Word of Recall beside an Ancient Blue Dragon, fought on while it
            # counted down, and died to its blows and 140 lightning breaths
            # (C64 Balrog, 2026-11-13).
            self.picking, self.listed = PHASE, False
            self.level.phased = obs.step
            return Decision(ord("R"), "phase", "a creature that could kill in one breath is beside: read Phase Door")
        if self.level.deadly_drain and drainer_beside:
            # A wall-passing Ghost that catches back up inside PHASE_AGAIN must
            # not drain the bot step after step on the walk to the stairs:
            # teleport away while spares remain, else read Phase Door again.
            if self.teleports + self.wands.get(TELEPORT_STAFF, 0) > 1:
                jump = self.far_escape(obs, "a drainer is still beside")
                if jump is not None:
                    return jump
            if self.phase > 1 and obs.step >= self.blind_until:
                self.picking, self.listed = PHASE, False
                self.level.phased = obs.step
                return Decision(ord("R"), "phase", "a drainer is still beside: read Phase Door")
        stairs = view.stairs_up() | (view.stairs_down() if self.deeper_ok(obs) else set())
        far = view.path_steps(stairs, avoid_monsters=True) if stairs else None
        # Out of sight (no line to it) and not close: it cannot breathe this
        # turn, and a player finds the stairs rather than go home. Seen by
        # detection 82-99 steps into DL37-38, clvl 38-39 Rogues read Word of
        # Recall about 30 times in 25 minutes each, recalled back to DL39 and
        # met the next one (C64 Balrog, 2026-11-22).
        # (Its square, not the player's: an unseen caster that just cast is
        # marked on the player's square, and is in reach.)
        # Seen or remembered, the line decides: a remembered dragon with an
        # open line to the player breathes as one in view (2026-11-08).
        recent_breath = self.level.breath is not None and obs.step - self.level.breath[0] < UNSEEN_BREATH_STEPS
        hidden = deadly != view.pos and not recent_breath and chebyshev(deadly, view.pos) > LEAVE_HIDDEN_NEAR \
            and self.line_to(view, deadly, missile=True) is None
        if hidden and far is None and not self.level.stairs_sought and obs.step >= self.blind_until:
            finder = DETECT_DOORS if self.magic.can(obs, DETECT_DOORS) else None
            if finder is not None:
                self.level.stairs_sought = True
                return Decision(*self.magic.pray(finder, f"a creature that could kill in one breath, out of sight: pray {finder} for the stairs"))
        walk = LEAVE_HIDDEN_WALK if hidden else LEAVE_WALK_STEPS
        if self.level.deadly_drain and not self.level.drained_bare and self.level.drains < DRAINS_TO_LEAVE:
            # A drainer in view, not a breath and no touch yet: away by the
            # stairs when near, never home by Word of Recall. Marked so, clvl
            # 36-39 characters without Restore Life Levels recalled from DL37
            # on sight of each Wight or Wraith and back to DL38-39, 359 times
            # in 25 minutes across 16 runs (C64 Balrog, 2026-11-22).
            close = any(self.drainer(c) and chebyshev(p, view.pos) <= DRAINER_CLOSE for p, c in view.creatures.items())
            if (far is None or far > LEAVE_HIDDEN_WALK) and not close:
                return None
            # Closed to two squares, it is coming: home by Word of Recall when
            # no stairs are near. A step out of its reach was undone by the
            # next explore step, 27-35 times a run, and clvl 37-39 runs took
            # 3-10 touches of 2% each in 15 minutes (C64 Balrog, 2026-11-22).
            if far is not None and far <= LEAVE_HIDDEN_WALK:
                walk = LEAVE_HIDDEN_WALK
        burst = max(self.remembered_bursts(obs, lasting=True), default=0)
        if (obs.hp < obs.mhp
                and ((burst >= BREATH_LETHAL * obs.hp
                      and (burst < BREATH_LETHAL * obs.mhp or obs.hp < DEEP_HEAL_HP * obs.mhp))
                     or obs.hp < QUAFF_HP * obs.mhp)
                and not (self.level.deadly_oneshot and not self.recalling and self.recall)):
            heal = self.heal_now(obs, f"HP {obs.hp}/{obs.mhp} leaving level: a breath of {burst} about",
                                 save_healing=False)
            if heal is not None:
                return heal
        if (self.level.deadly_drain and not self.level.drained_bare and not self.level.deadly_oneshot
                and self.restores.get(RESTORE_LIFE, 0) > 0 and not self.recall_returns(obs)):
            self.level.scum = True
            step = view.step_toward(stairs, avoid_monsters=True) if stairs else None
            if step is not None and step != (0, 0):
                return self.run_or_move(obs, view, step, "leave", "a drainer here: to the stairs")
            return None
        if (not self.level.deadly_oneshot and not self.level.deadly_drain
                and not self.recall_returns(obs)
                and (self.strong.get(HEALING, 0) > 0
                     or (any(self.strong.values()) and obs.hp >= DEEP_HEAL_HP * obs.mhp))
                and self.short_escape(obs)):
            self.level.scum = True
            if not stairs and not self.level.stairs_sought and obs.step >= self.blind_until:
                finder = DETECT_DOORS if self.magic.can(obs, DETECT_DOORS) else None
                if finder is not None:
                    self.level.stairs_sought = True
                    return Decision(*self.magic.pray(finder, f"a breather here: pray {finder} for the stairs"))
            step = view.step_toward(stairs, avoid_monsters=True) if stairs else None
            if step is not None and step != (0, 0):
                return self.run_or_move(obs, view, step, "leave", "a breather here: to the stairs")
            return None
        if not self.recalling and self.recall and obs.step >= self.blind_until \
                and (far is None or far > walk):
            # A long walk in the open is the danger: Word of Recall first, then
            # the stairs if they come sooner. A level-36 Priest walked 40 steps
            # toward stairs from an Ancient White Dragon (234 of 259) and was
            # breathed on once its resistance ran out (C64 Balrog, 2026-11-08).
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", "a creature here could kill in one breath: read Word of Recall")
        if self.recalling and (far is None or far > walk):
            return None
        step = view.step_toward(stairs, avoid_monsters=True) if stairs else None
        return self.move(view, step, "leave", "a creature here could kill in one breath: to the stairs")

    def heroism_now(self, obs: Observation, view: View) -> Decision | None:
        """The one-breath killer on the level breathes at most HEROISM_HP more
        than the HP: a Potion of Heroism first, then away, as a player drinks
        one before a dragon. An Ancient Multi-Hued Dragon's 693 killed clvl 40
        Priests at 690/690 and 691/691 HP (C64 Balrog, 2026-11-10 to 12),
        once as it walked for the stairs it had been detected from."""
        if not self.heroism or obs.step < self.heroic_until:
            return None
        kinds = knowledge.kinds_by_name()
        named = [Creature(*kinds[n], n) for n in NAMED_ACT.findall(self.seen_messages) if n in kinds]
        worst = max((self.burst_now((c.glyph, c.level), obs, True, frozenset(), c.name)
                     for c in [*view.creatures.values(), *named]), default=0)
        if not obs.hp <= worst < obs.hp + HEROISM_HP:
            return None
        self.picking, self.listed = HEROISM, False
        return Decision(ord("Q"), "quaff", f"a breath of {worst} at HP {obs.hp}: drink Heroism first")

    def grave(self, obs: Observation, view: View) -> bool:
        """The next turn's expected damage is GRAVE_DANGER of the HP or more."""
        return self.danger(view.pos, view, obs) >= GRAVE_DANGER * obs.hp

    def hurt_out(self, obs: Observation, view: View) -> Decision | None:
        """Badly hurt with no healing potion left: Word of Recall, or the
        stairs underfoot. 31 of 75 deaths at level 24+ explored, searched or
        groped under half their HP, most with nothing left to drink
        (2026-11-06)."""
        # With no escape at hand (Phase Door, Portal, a Staff of Teleportation)
        # sooner: Word of Recall comes 15-35 turns after it is read. Level-32
        # Balrog Paladins and a Priest, their mana spent and no Phase Door
        # bought, fought on to 7-11% of their HP and died (2026-11-07).
        breather_risk = (
            not self.can_phase(obs) and not self.clw and not any(self.strong.values())
            and max(self.remembered_bursts(obs), default=0) * 2 >= BREATH_LETHAL * obs.hp
        )
        share = HURT_OUT_HP if self.can_phase(obs) else HURT_OUT_HP_NO_ESCAPE
        if obs.dlvl == 0 or (obs.hp >= share * obs.mhp and not breather_risk):
            return None
        if (self.clw or any(self.strong.values())) and self.danger(view.pos, view, obs) == 0:
            return None   # nothing can hurt it: ``quaff`` rested instead
        # Potions held that ``quaff`` (first) found too weak for the danger
        # are no healing: a level-34 Priest carried 80 Cure Light Wounds,
        # each a sixteenth of its HP, and fought on to its death (2026-11-07).
        if self.recall and not self.recalling and obs.step >= self.blind_until:
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", f"HP {obs.hp}/{obs.mhp}, no potions: read Word of Recall")
        here = view.type_at(*view.pos)
        if here in (TYPE_STAIRS_UP, TYPE_STAIRS_DN) and (here == TYPE_STAIRS_UP or self.deeper_ok(obs)):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "retreat",
                            f"HP {obs.hp}/{obs.mhp}, no potions: take the stairs")
        return None

    def dark_step(self, view: View, goals: set[Pos]) -> tuple[int, int] | None:
        """First step of a path that takes unknown squares for floor, but
        those a move into went nowhere (``LevelMemory.felt``)."""
        known = view.types
        view.types = [0 if t == UNKNOWN else t for t in known]
        for x, y in self.level.felt:
            view.types[y * view.cols + x] = WALL
        try:
            return view.step_toward(goals, avoid_monsters=True)
        finally:
            view.types = known

    def avoid_positions(self, view: View, obs: Observation | None = None) -> set[Pos]:
        """Squares holding slow creatures or XP drainers (seen or recently
        remembered) whose adjacent squares exploration and groping shun."""
        avoid = {p for p, c in view.creatures.items()
                 if self.slow(c) and not self.coins_worth_it(c, obs)}
        step_now = obs.step if obs is not None else 0
        if obs is not None:
            avoid |= {p for p, seen in self.level.slow_seen.items() if step_now - seen < SLOW_MEMORY}
        clvl = obs.clvl if obs is not None else self.clvl
        dlvl = obs.dlvl if obs is not None else view.dlvl
        if (self.goal.threat_depth and clvl >= RESTORE_LIFE_LEVEL
                and not (self.balrog_bound() and dlvl >= BALROG_DLVL)):
            avoid |= {p for p, c in view.creatures.items() if self.drainer(c)}
            if obs is not None:
                avoid |= {p for p, seen in self.level.drainers_seen.items() if step_now - seen < SLOW_MEMORY}
        return avoid

    def grope(self, view: View, obs: Observation | None = None) -> Decision | None:
        """Nothing left but frontier squares that revealed nothing (light
        reaches only the next square): feel into their unknown neighbours,
        once each. A wall is a bump (``note_bump``); floor shows the way on
        (M4 round 43: seed 1003 rested 1,500 steps beside an open door and
        starved)."""
        avoid = self.avoid_positions(view, obs)

        def unknown_next(pos: Pos) -> list[tuple[Pos, int]]:
            return [((pos[0] + dx, pos[1] + dy), key) for (dx, dy), key in DIRS.items()
                    if view.inside(pos[0] + dx, pos[1] + dy)
                    and view.type_at(pos[0] + dx, pos[1] + dy) == UNKNOWN
                    and (pos[0] + dx, pos[1] + dy) not in self.level.groped
                    and all(chebyshev((pos[0] + dx, pos[1] + dy), a) > 1 for a in avoid)]
        here = unknown_next(view.pos)
        if here:
            target, key = here[0]
            self.level.groped.add(target)
            return Decision(key, "grope", "feel into the dark")
        edges = {p for p in view.frontier(traps=True) if unknown_next(p)}
        step = view.step_toward(edges, avoid_monsters=True) if edges else None
        if step is not None and step != (0, 0):
            nxt = (view.pos[0] + step[0], view.pos[1] + step[1])
            if any(chebyshev(nxt, a) <= 1 for a in avoid):
                return None
        return self.move(view, step, "grope", "walk to an unexplored edge to feel into")

    # -- prompt layer -------------------------------------------------------------

    def prompt(self, obs: Observation) -> Decision:
        if obs.mode == Mode.CHARGEN:
            if obs.stage == "stats":
                self.rolls += 1
                if self.rolls < ROLL_LIMIT and not roll_good(obs.rows, self.goal.race, self.goal.klass):
                    return Decision(ord("R"), "prompt", f"reroll stats (roll {self.rolls})")
            race, klass = self.goal.character
            return Decision(Game.chargen_key(obs, self.name, race, klass), "prompt", f"chargen {obs.stage}")
        if obs.mode == Mode.ITEM and self.dropping:
            decision = self.drop_prompt(obs)
            if self.room_for_food and decision.reason.startswith("drop "):
                self.room_for_food, self.room_made = False, True   # make_room_for_food: back to it
            return decision
        if obs.mode == Mode.ITEM and obs.stage == "list" and self.magic.listing_books:
            decision = Decision(*self.magic.book_list(obs))
            if self.magic.carried_books is not None:
                # The books owned are the books carried (see sync_counts).
                self.books_owned, self.magic.carried_books = set(self.magic.carried_books), None
            return decision
        if self.picking is not None and obs.mode == Mode.ITEM:
            return self.pick_item(obs)   # a -more- first keeps the pick pending
        if obs.mode == Mode.DISMISS and self.listing_pack:
            self.listing_pack = False
            self.sync_counts(obs.rows[1:], "all")
            return Decision(KEY_SPACE, "prompt", f"pack listed: {self.food:.3g} food")
        if obs.mode == Mode.DISMISS and self.listing_equipment:
            self.listing_equipment = False
            worn = self.read_equipment(obs.rows)
            self.read_weapon(obs.rows)
            self.jewels.update(self.read_jewels(obs.rows))
            self.read_resists(obs.rows)
            self.worn_listed = self.read_worn(obs.rows)
            if worn is not None:
                self.armour.update(worn)
                self.armour_hits = 0
                return Decision(KEY_SPACE, "prompt", f"armour worn: AC {sum(worn.values())} by the list")
        if obs.mode == Mode.DISMISS and any(p in row for row in obs.rows for p in ASSET_PROMPTS):
            # "Insert program disk": any key retries the load, and '5' too.
            # After a retry that loads, the Plus/4 keeps the prompt on screen
            # at the command prompt, where SPACE is no command and changes
            # nothing; '5' holds a turn and brings the view back. Eight Plus/4
            # build-queue games pressed SPACE there to their budgets (2026-11-09).
            return Decision(ord("5"), "prompt", "program disk prompt: any key, or a turn held")
        if obs.mode == Mode.DISMISS:
            return Decision(KEY_SPACE, "prompt", f"dismiss {obs.stage}")
        if obs.mode == Mode.DEATH:
            return Decision(KEY_SPACE, "prompt", "death flow")
        if obs.mode == Mode.STORE:
            return self.store(obs)
        if obs.mode == Mode.SPELL:
            return Decision(*self.magic.prompt(obs))
        if obs.mode == Mode.GENOCIDE:
            key, letter = self.genocide_key()
            return Decision(key, "prompt", f"genocide {letter}")
        if obs.mode == Mode.DIRECTION and self.pending is not None:
            key, self.pending = self.pending, None
            return Decision(key, "prompt", "direction for the pending action")
        if obs.mode == Mode.LOOK:
            if self.pending_look is None:
                self.look_cursor, self.look_steps = None, 0
                return Decision(KEY_RUNSTOP, "prompt", "exit look cursor")
            target_pos, _ = self.pending_look
            if self.look_cursor is None:
                self.look_cursor, self.look_steps = obs.pos, 0
            if obs.abi is not None and hasattr(obs.abi, "zp_view_x") and hasattr(obs.abi, "zp_view_y"):
                vx, vy = obs.zp8("zp_view_x"), obs.zp8("zp_view_y")
                vw = getattr(obs.abi, "hal_layout_viewport_w", 0)
                vh = getattr(obs.abi, "hal_layout_viewport_h", 0)
                if vw and vh and not (vx <= target_pos[0] < vx + vw and vy <= target_pos[1] < vy + vh):
                    self.look_message = ""
                    self.look_cursor, self.look_steps, self.pending = None, 0, None
                    return Decision(KEY_RUNSTOP, "prompt", f"abort offscreen look {target_pos}")
            if self.look_cursor == target_pos:
                self.look_message = obs.rows[0].strip()
                self.look_cursor, self.look_steps, self.pending = None, 0, None
                return Decision(KEY_RUNSTOP, "prompt", f"finish look at {target_pos}")
            if self.look_steps >= 80:
                self.look_cursor, self.look_steps, self.pending = None, 0, None
                return Decision(KEY_RUNSTOP, "prompt", "abort look cursor")
            cx, cy = self.look_cursor
            dx = (target_pos[0] > cx) - (target_pos[0] < cx)
            dy = (target_pos[1] > cy) - (target_pos[1] < cy)
            self.look_cursor = (cx + dx, cy + dy)
            self.look_steps += 1
            return Decision(DIRS[(dx, dy)], "prompt", f"move look cursor toward {target_pos}")
        if self.eat_listing and obs.mode == Mode.ITEM:
            return self.eat_prompt(obs)
        if self.pending_item is not None and "which" in obs.rows[0]:
            key, self.pending_item = self.pending_item, None
            return Decision(key, "prompt", "first matching item")
        if obs.mode == Mode.ITEM:
            return Decision(KEY_RUNSTOP, "prompt", f"cancel item prompt ({obs.stage})")
        return Decision(KEY_RUNSTOP, "prompt", f"cancel unknown prompt {obs.stage}".strip())

    def genocide_key(self) -> tuple[int, str]:
        """Genocide's letter (2026-11-05: answered, not cancelled): the kind
        seen on this level that could do the most damage in a turn, as a
        player names what threatens them; 'p' when none was seen. The key is
        the one core/6502/game_loop_helpers.s recall_key_to_screen_code reads:
        a-z unshifted ($41-$5A), A-Z shifted ($C1-$DA)."""
        letters = {g: t for g, t in self.level.kinds.items() if g.isascii() and g.isalpha() and t > 0}
        letter = max(letters, key=lambda g: (letters[g], g)) if letters else "p"
        return (ord(letter.upper()) if letter.islower() else 0xC1 + ord(letter) - ord("A")), letter

    def store(self, obs: Observation) -> Decision:
        """Buy food, then a lantern and oil, at the General Store. Never haggle:
        cheap items are a Y/N buy, and an offer of the asking price is taken."""
        if obs.stage == "buy_which" and self.store_letter is not None:
            letter, self.store_letter = self.store_letter, None
            return Decision(ord(letter.upper()), "shop", f"buy item {letter}")
        if obs.stage == "buy_confirm":
            self.count_purchase()
            return Decision(ord("Y"), "shop", "confirm the price")
        if obs.stage == "haggle":
            return self.offer(obs)
        if obs.stage == "message":
            if any(refusal in row for row in obs.rows for refusal in PACK_REFUSALS):
                self.pack_full = True          # drop something, then shop again (drop_prompt)
                self.too_heavy = self.too_heavy or any(TOO_HEAVY in row for row in obs.rows)
                if self.too_heavy and self.buying is not None and self.buying.startswith(FOODS):
                    self.food_weight_refused = True   # take_off_for_food, if nothing else goes
                self.refused_at = self.at_store
                self.refused_item = self.buying
                # A fresh refusal is a reason to drop now: an older retry wait
                # outlasted the visit, and 20 of 25 Balrog characters left town
                # without the Restore Life Levels the Temple refused for a full
                # pack (C64 Balrog, 2026-11-24). A cancelled drop waits again.
                self.drop_after = min(self.drop_after, obs.step)
            if self.bought is not None:
                self.credit(self.bought, -1)   # the counted purchase did not happen
            self.bought = None
            self.leave_store(obs)   # cannot afford it or pack full: stop buying
            return Decision(KEY_SPACE, "shop", "acknowledge the store message")
        self.bought, self.typing = None, []
        done = {TEMPLE: self.potions_done, BLACK_MARKET: self.market_done, ARMOURY: self.armoury_done,
                WEAPONSMITH: self.weapons_done, ALCHEMIST: self.alchemist_done,
                MAGIC_SHOP: self.magic_done}.get(self.at_store, self.shopped)
        held = re.search(r"Gold: (\d+)", obs.rows[STORE_GOLD_ROW])   # a store screen shows no status line
        market_gear = self.at_store == BLACK_MARKET and held is not None and int(held.group(1)) >= MARKET_GEAR_GOLD
        gear_first = None
        if obs.stage == "menu" and not done and market_gear:
            # Rich: the Black Market's enchanted armour and weapons first
            # (bought armour tops out near AC 19; 2026-11-06), then its
            # Word of Recall as before.
            gear_first = self.gear_pick(obs) or self.jewel_pick(obs)
            if gear_first is not None:
                self.store_letter, self.buying = gear_first
                self.gear_bought = True
                return Decision(ord("B"), "shop", f"buy {gear_first[1]}")
        if obs.stage == "menu" and not done and self.at_store == MAGIC_SHOP and held is not None \
                and int(held.group(1)) >= JEWEL_GOLD + self.gear_reserve(obs):
            jewel = self.jewel_pick(obs)
            if jewel is not None:
                self.store_letter, self.buying = jewel
                self.gear_bought = True
                return Decision(ord("B"), "shop", f"buy {jewel[1]}")
        if obs.stage == "menu" and not done and self.at_store in (ARMOURY, WEAPONSMITH):
            missiles = self.missile_pick(obs) if self.at_store == WEAPONSMITH else None
            gear = self.gear_pick(obs)
            if missiles is not None and self.too_heavy_for(missiles[1], 1, WEIGHT_HEADROOM):
                # Ammunition into the room kept for food and Word of Recall
                # was shed again at the next headroom check (drop_junk).
                missiles = None
            if self.goal.klass in MISSILE_FIRST:
                pick = missiles or gear
            else:
                # A Warrior's melee weapon first, a launcher from what is left:
                # buying the crossbow first left a level-15 Half-Troll Warrior
                # wielding its starting Dagger (M7 queue, 2026-10-31).
                pick = gear or missiles
            if pick is not None:
                self.store_letter, self.buying = pick
                # Ammunition is no gear (a launcher is): arrows bought on every
                # visit reset the gear trip's gold and wait, and a level-25
                # Half-Orc with 27,000 gold went up every 5,000 steps (M8,
                # 2026-11-02).
                self.gear_bought = self.gear_bought or pick is gear or any(
                    pick[1].startswith(name) for name in LAUNCHERS)
                return Decision(ord("B"), "shop", f"buy {pick[1]}")
        elif obs.stage == "menu" and not done:
            gold = re.search(r"Gold: (\d+)", obs.rows[STORE_GOLD_ROW])
            hungry = self.food <= 0 or any(w in status_states(obs) for w in ("Hungry", "Weak", "Faint"))
            if hungry and not self.food_weight_refused and any(
                    (m := STORE_ITEM.match(row)) and m.group(2).startswith(FOODS) and self.too_heavy_for(m.group(2), 1)
                    for row in obs.rows[STORE_ROWS]):
                # Food the estimate says will not fit counts as refused: the
                # estimate kept a clvl 29 Halfling Rogue from even trying the
                # ration, nothing was refused, nothing came off, and it
                # starved Faint with 1.18M gold, two books in its pack (C64
                # Balrog, 2026-11-19, build 5975ea3).
                self.food_weight_refused = self.too_heavy = self.pack_full = True
                self.refused_at = self.at_store
            for want in self.shopping_list(int(gold.group(1)) if gold else None, obs):
                for row in obs.rows[STORE_ROWS]:
                    match = STORE_ITEM.match(row)
                    if match and (store_offers(match, want) if not want.startswith(MAGE_BOOK_PREFIX)
                                  else book_of(match.group(2)) == book_of(want)) and \
                            not (want == ENCHANT_WEAPON and match.group(2).startswith(ENCHANT_TO_HIT)) and \
                            not self.pack_blocks_optional_buy(want, match.group(2)) and \
                            (gold is None or int(match.group(3)) <= int(gold.group(1))) and \
                            not self.too_heavy_for(match.group(2), 1, 0 if match.group(2).startswith(ESSENTIAL_BUYS)
                                                   else WEIGHT_HEADROOM) and \
                            not (want in AMMO_AVERAGE and int(match.group(3)) > AMMO_MAX_GOLD) and \
                            not (want.startswith(("Wand of", "Staff of")) and want not in RECHARGEABLE
                                 and gold is not None
                                 and int(match.group(3)) > int(gold.group(1)) - self.gear_reserve(obs)):
                        self.store_letter, self.buying = match.group(1), match.group(2)
                        if want in FOODS:
                            self.shop_buys += 1
                        return Decision(ord("B"), "shop", f"buy {match.group(2)}")
        self.leave_store(obs)
        return Decision(ord("Q"), "shop", f"leave the store ({obs.stage})")

    def pack_blocks_optional_buy(self, want: str, offer: str) -> bool:
        """Full 22-slot pack: skip optional items that neither stack into an
        existing slot nor trigger room_for shedding, so a store refusal does
        not abort buying stackable essentials (Word of Recall, Flask of Oil)
        or waste town scum cycles."""
        if self.pack_listed is None or len(self.pack_listed) < PACK_KINDS:
            return False
        optional = (ENCHANT_ARMOR, ENCHANT_WEAPON, PROTECT_SCROLL, HEROISM,
                    SUPER_HEROISM, RESIST_COLD, RECHARGE_SCROLL,
                    *(k for k, s in RESTORE_POTIONS.items()
                      if s not in self.drained and (k == RESTORE_STR or not self.restore_reserve(k))),
                    *((TORCH,) if self.lamp else ()))
        if want not in optional:
            return False
        if offer.startswith(STACKING) and any(
                name.startswith(offer[:20]) or offer.startswith(name[:20])
                for name, _ in self.pack_listed):
            return False
        return True

    def general_worth_it(self, obs: Observation) -> bool:
        """The General Store sells something wanted (food, light, oil), and
        there is more gold than at the last visit that bought nothing."""
        here, self.at_store = self.at_store, GENERAL_STORE
        try:
            wanted = any(w.startswith((*FOODS, LANTERN, OIL, TORCH)) for w in self.shopping_list(self.gold(obs), obs))
        finally:
            self.at_store = here
        return wanted and (self.supplies_low() or self.town_light_short(obs) or self.gold(obs) > self.general_gold)

    def town_light_short(self, obs: Observation) -> bool:
        """True in town when an 80-col no-Recall torch character is still below torch_reserve()
        (light_low() resets climb=0 in town) and can afford torches."""
        return (not (self.lamp or self.lamp_packed) and not self.recall
                and self.map_scale > 1.0 and self.torches < self.torch_reserve()
                and self.store_or_status_gold(obs) >= SUPPLY_GOLD)

    def leave_store(self, obs: Observation) -> None:
        """The Alchemist is done once left; the General Store keeps its food
        and light bookkeeping (``end_visit``)."""
        if self.at_store == TEMPLE:
            self.potions_done = True
        elif self.at_store == BLACK_MARKET:
            self.market_done = True
        elif self.at_store == ALCHEMIST:
            self.alchemist_done = True
        elif self.at_store == MAGIC_SHOP:
            self.magic_done = True
        elif self.at_store == ARMOURY:
            self.armoury_done = True
        elif self.at_store == WEAPONSMITH:
            self.weapons_done = True
        else:
            self.general_gold = (-1 if (self.general_bought or self.supplies_low()
                                        or self.town_light_short(obs)
                                        or self.refused_at == GENERAL_STORE)
                                 else self.store_or_status_gold(obs))
            self.general_bought = False
            self.end_visit(obs)

    def reopen_refused(self) -> None:
        """The store whose sale a full pack refused is open again this visit."""
        store, self.refused_at, self.refused_item = self.refused_at, None, None
        if store == GENERAL_STORE:
            self.shopped = False
            self.general_gold = -1
        elif store == TEMPLE:
            self.potions_done = False
        elif store == BLACK_MARKET:
            self.market_done = False
        elif store == ALCHEMIST:
            self.alchemist_done = False
        elif store == MAGIC_SHOP:
            self.magic_done = False
        elif store == ARMOURY:
            self.armoury_done = False
        elif store == WEAPONSMITH:
            self.weapons_done = False

    def end_visit(self, obs: Observation) -> None:
        """Shopping is over for this visit, however it ended (round 20: a
        refused purchase skipped this and hopped forever)."""
        if self.shopped:
            return
        self.shopped = True
        if self.out_of_cures(obs):
            # Should the Temple have none either, not straight back up for them.
            self.resupply_after = obs.step + RESTOCK_WAIT
        if not (self.supplies_low() or self.town_light_short(obs)):
            self.hops = 0
        elif self.hops < RESTOCK_HOPS:
            self.hops += 1   # the store had no food or light: hop to DL1 and back
        else:
            # Still nothing: keep playing a while instead (round 5).
            self.hops, self.resupply_after = 0, obs.step + RESTOCK_WAIT

    def early_thrift(self) -> bool:
        """``early_cures``: an early character short of Cure Light Wounds keeps
        its gold for them, buying food and flasks only to their reserves."""
        return "early_cures" in self.goal.tactics and self.clvl < EARLY_LEVELS and self.clw < EARLY_CURES

    def shopping_list(self, gold: int | None = None, obs: Observation | None = None) -> list[str]:
        """Store items worth buying now, most important first. ``gold``, when
        the store shows it, limits flasks to throw to what the Temple's and
        the Alchemist's shortfalls leave spare."""
        wants: list[str] = []
        thrift = self.early_thrift()
        # Early trips are shallow: eight rations, the gold for flasks and
        # potions (M5b round 49: with stores stocking five at a time, a
        # level-1 Dwarf left town with 15 rations and five flasks).
        if self.shop_buys < FOOD_PER_VISIT and self.food < (self.food_reserve() if thrift else self.food_cap()):
            # A Slime Mold is a third of a ration in a whole slot: only near
            # the reserve (M4 round 57: rations only once the reserve was
            # made bought nothing when the store had none, and 8 starved).
            wants = list(FOODS) if self.food < self.food_reserve() + 2 else [FOODS[0]]
        if self.curse_scroll_wanted():
            wants.append(REMOVE_CURSE_SCROLL)
        if not (self.lamp or self.lamp_packed) and not (self.clvl < EARLY_LEVELS and self.torches >= TORCH_RESERVE):
            # Early, the kit's torches light the first trips and a lantern's
            # 40 gp is thirteen flasks to throw: a level-1 Priest bought
            # armour, a Morningstar and a lantern, then one flask, and died to
            # a Kobold (M5b round 47, VMS prices).
            wants.append(LANTERN)
        if self.torches < self.torch_reserve():
            wants.append(TORCH)   # backup light (M4: seed 1007 played 3,400 steps in the dark)
        committed = (max(0, self.clw_reserve() - self.clw) * CLW_GOLD
                     + max(0, self.recall_reserve() - self.recall) * RECALL_GOLD)
        early = self.clvl < EARLY_LEVELS and self.oil < OIL_RESERVE + OIL_EARLY and not thrift
        if self.oil < OIL_RESERVE or early or (self.oil < OIL_RESERVE + OIL_THROW
                                               and gold is not None and gold >= committed + OIL_GOLD):
            # Lantern fuel, a missile fear cannot stop (M4: Poltergeist), and
            # 2d6 at whatever approaches: 10 gp a flask against 50 for a Cure
            # Light Wounds that heals as much (M5a: Halflings and Elves lost
            # melee with DL1 Kobolds). Flasks to throw only from gold the
            # potions and scrolls do not need: the General Store comes first,
            # and a Half-Troll that spent it there starved without Word of
            # Recall (M5a round 1). Early (``EARLY_LEVELS``), a few to throw
            # come first anyway, as a player buys them: 2d6 a flask kills a
            # Kobold in two before it is in reach, and the reserve kept for
            # potions and Word of Recall left level-1 characters only the
            # lantern's flasks (M5b round 13: 8 of 13 deaths in melee on DL1-2,
            # about four flasks thrown a character).
            wants.append(OIL)
        if self.clw < self.clw_reserve() and not self.clw_replaced():
            wants.append(CLW)
        if self.strong_wanted():
            wants += [CCW, CSW]   # the best the Temple has and the gold allows
        if "strong_potions" in self.goal.tactics and self.clvl >= STRONG_LEVEL and self.neutralize < NEUTRALIZE_RESERVE:
            wants.append(NEUTRALIZE)
        wants += self.restores_wanted()
        if self.life_restore_wanted():
            wants.append(RESTORE_LIFE)   # the Temple's
        if self.max_dlvl >= SCOUT_FROM and self.resist_heat < self.resist_heat_reserve():
            wants.append(RESIST_HEAT)
        if self.recall < self.recall_reserve():
            wants.append(RECALL)
        if self.max_dlvl >= SCOUT_FROM and self.resist_cold < RESIST_RESERVE:
            wants.append(RESIST_COLD)   # frost breath since 2026-11-08 (white dragons)
        if self.max_dlvl >= SCOUT_FROM and self.heroism < HEROISM_RESERVE:
            wants.append(HEROISM)       # the 10 HP a one-breath killer's breath can lack (the Temple's)
        if self.balrog_bound() and self.goal.klass in ("priest", "mage") and obs is not None \
                and self.restore_mana < self.restore_mana_reserve(obs):
            wants.append(RESTORE_MANA)  # a second mana bar for the Balrog (the Black Market's, rich)
        if self.balrog_bound() and self.extra[INVULNERABILITY] < self.invuln_reserve(obs):
            wants.append(INVULNERABILITY)   # turns the Balrog cannot hurt (the Black Market's, rich)
        if self.max_dlvl >= SCOUT_FROM and self.extra[SUPER_HEROISM] < SUPER_HEROISM_RESERVE:
            wants.append(SUPER_HEROISM)
        if self.max_dlvl >= SCOUT_FROM and PROTECT_EVIL not in self.magic.known \
                and self.extra[PROTECT_SCROLL] < PROTECT_RESERVE:
            wants.append(PROTECT_SCROLL)
        if gold is not None and self.enchant_wanted(gold):
            wants.append(ENCHANT_ARMOR)
        if gold is not None and self.weapon_enchant_wanted(gold):
            wants.append(ENCHANT_WEAPON)
        if self.phase < self.phase_reserve():
            wants.append(PHASE)
        if self.teleports < self.teleport_reserve():
            wants.append(TELEPORT_SCROLL)
        if self.mapping_scrolls < self.mapping_reserve():
            wants.append(MAGIC_MAPPING)
        if self.recharge_scrolls < RECHARGE_RESERVE and not self.balrog_no_devices() \
                and any(w in self.wands for w in (*ATTACK_WANDS, *FIGHT_DEVICES)):
            wants.append(RECHARGE_SCROLL)
        if self.launcher is not None and self.ammo < self.ammo_reserve():
            wants.extend(self.ammo_kinds())   # 1-2 gp a shot
        if self.at_store == TEMPLE and self.book_next is not None and self.book_next not in MAGE_BOOKS:
            wants.insert(0, store_name(self.book_next))   # a caster's prayers first (maintainer, 2026-10-25)
        if self.at_store == MAGIC_SHOP:
            # Only a Mage's next book there (M5f: Mages learned one book and
            # cast only Magic Missile; maintainer, 2026-10-27: "mages are
            # only successful by using their full spell repertoire"), and
            # something for an unconfirmed Recharge to work on.
            return ([store_name(self.book_next)] if self.book_next in MAGE_BOOKS else []) + (
                list(RECHARGEABLE) if self.recharge_wanted() else []) + self.wands_wanted()
        if self.at_store == BLACK_MARKET:
            # Word of Recall; rich (maintainer, 2026-11-07: "max out"), what
            # the other stores seldom stock too: strong potions, Phase Door,
            # Enchant Armor, Resist Heat and Cold.
            rich = gold is not None and gold >= MARKET_GEAR_GOLD
            # A Brass Lantern too, rich, where the General Store seldom has
            # one (1 of its 25 stock choices): level-37 Priests lit torches
            # and went home for more every 4,000 steps (C64 Balrog, 2026-11-09).
            # Restore Life Levels too: the Temple seldom stocks it, and a clvl
            # 31 Human Warrior drained 139 times on DL38-39 drank only the 7 it
            # found, its experience 115,738 to 67,788 in one run (C64 Balrog,
            # 2026-11-21).
            keep = (RECALL, PHASE, TELEPORT_SCROLL, MAGIC_MAPPING, HEALING, CCW, CSW, ENCHANT_ARMOR, ENCHANT_WEAPON, RESIST_HEAT, RESIST_COLD,
                    HEROISM, RESTORE_MANA, RESTORE_LIFE, LANTERN, REMOVE_CURSE_SCROLL, *EXTRA_ITEMS) if rich else (RECALL,)
            wants = [w for w in wants if w in keep]
            if rich and "strong_potions" in self.goal.tactics and self.strong[HEALING] < HEALING_RESERVE:
                wants.insert(0, HEALING)   # the big heal first: the Temple never has it
            if rich:
                # Every stat short of 18/100, Constitution and the fighting
                # stats first (GAIN_POTIONS order otherwise).
                order = sorted(GAIN_POTIONS, key=lambda k: GAIN_POTIONS[k] not in ("CO", "ST", "DX"))
                wants += [k for k in order if self.stat_now.get(GAIN_POTIONS[k], 0) < STAT_MAXED]
        elif self.at_store == ALCHEMIST:
            wants = [w for w in wants if w in (RECALL, PHASE, MAGIC_MAPPING, ENCHANT_ARMOR,
                                               ENCHANT_WEAPON, RECHARGE_SCROLL, *RESTORE_POTIONS)]
        else:
            wants = [w for w in wants if w not in EXTRA_ITEMS]   # the Black Market's alone
        return wants

    def stats(self, obs: Observation) -> tuple[int, int]:
        """Strength and dexterity from memory when live, else status lines (18/xx as 18 + xx/10)."""
        if (mem := self.memory_stats(obs)) is not None:
            self.last_stats = (raw_stat_value(mem[0]["ST"]), raw_stat_value(mem[0]["DX"]))
            return self.last_stats
        found = {}
        for row in obs.rows[19:24]:
            for name, base, extra in STAT.findall(row):
                found[name] = stat_value(base, extra)
        if "ST" in found:
            self.last_stats = (found["ST"], found.get("DX", 10))
        # A store screen shows no stats: the last ones seen, not a default.
        # With STR 10 assumed there, a weaker Human Priest bought a 15 lb
        # Morningstar and hit 66 times in 377 swings (M5b round 50).
        return self.last_stats

    def melee_score(self, name: str, to_dam: int, obs: Observation) -> float:
        """Expected melee damage a turn before to-hit: blows (Umoria's table,
        ``combat_calc_blows``) times the dice average plus the to-dam bonus."""
        ego = EGO_WEAPON.match(name)
        kind = knowledge.item_kinds().get(ego.group(1) if ego else name)
        if kind is None or not kind.melee:
            return 0.0
        strength, dexterity = self.stats(obs)
        hit = (kind.dice * (kind.sides + 1) / 2 + to_dam) * EGO_FACTOR.get(ego.group(2) if ego else "", 1.0)
        return knowledge.blows(umoria_stat(strength), umoria_stat(dexterity), kind.weight) * (
            hit + EGO_FLAT.get(ego.group(2) if ego else "", 0.0))

    def melee_skill(self, name: str, obs: Observation) -> int:
        """To-hit skill with weapon ``name``: the class's and race's melee
        skill and its gain a level, less Umoria's too-heavy penalty, three
        a point by which the weight passes STR x 15 (``combat_calc_melee_
        total_tohit_bonus``). A Human Priest bought heavy weapons by damage
        alone and hit DL1 Kobolds 42% of the time against 66% expected
        (M5b round 16: Kobolds 16 of 20 deaths)."""
        base, per_level = CLASS_BTH[self.goal.klass]
        skill = base + RACE_BTH[self.goal.race] + per_level * obs.clvl
        ego = EGO_WEAPON.match(name)
        kind = knowledge.item_kinds().get(ego.group(1) if ego else name)
        strength = self.stats(obs)[0]
        if kind is not None and strength < 18 and kind.weight > strength * 15:
            skill -= 3 * (kind.weight - strength * 15)
        return skill

    def melee_value(self, name: str, to_dam: int, obs: Observation) -> float:
        """Expected melee damage a turn against ``REFERENCE_AC``: blows and
        dice (``melee_score``) times the chance to hit."""
        return self.melee_score(name, to_dam, obs) * knowledge.hit_chance(self.melee_skill(name, obs), REFERENCE_AC)

    def gear_reserve(self, obs: Observation) -> int:
        """Gold kept back from gear. A level-1 Priest left town with 175 gold
        unspent, a Dagger and Leather Armour, under the 200 reserve, and died
        to DL1 Kobolds (M5b round 5); early on the General Store has already
        bought the trip's food and light. A wanted prayer book's price on top:
        a level-5 Priest reached the Temple with 172 gold against Words of
        Wisdom's 309 (M5b round 22)."""
        reserve = GEAR_RESERVE_EARLY if obs.clvl < EARLY_LEVELS else GEAR_RESERVE
        if self.goal.klass in ("mage", "priest"):
            # Potions before armour for a 6-12 HP Mage or Priest: Elf and
            # Halfling Mages spent the gold on a shield, boots and gloves,
            # left with two potions, and died to DL1 Kobolds and poison gas
            # holding none (M5f round 4; the Human, with less to spend,
            # carried five); 9-HP Gnome Priests died with none (round 12).
            reserve = max(reserve, max(0, CLW_RESERVE - self.clw) * CLW_GOLD)
        book = self.book_wanted(obs)
        return reserve + (BOOK_GOLD.get(book, 0) if book else 0)

    def recharge_wanted(self) -> bool:
        """A Recharge spell known whose effect is unseen, and nothing to cast it on."""
        return not self.rechargeable and not any(self.wands.values()) and any(
            name in self.magic.known and not self.magic.confirmed(name) for name in RECHARGE_SPELLS)

    def early_potion_gold(self, obs: Observation) -> int:
        """Gold a weak early caster keeps for Cure Light Wounds before Word of
        Recall: Elf Priests paid 160 of 238 gold for a scroll at level 1,
        took four potions down and died at level 1-4 holding none (C128,
        2026-11-04). The stairs are the way out on DL1-2."""
        if obs.clvl >= EARLY_LEVELS or self.goal.klass not in ("mage", "priest"):
            return 0
        return max(0, CLW_RESERVE - self.clw) * CLW_GOLD

    def clw_reserve(self) -> int:
        """Potions to carry: fewer while saving for a wanted prayer book."""
        return CLW_SAVING if self.book_next is not None else CLW_RESERVE

    def clw_replaced(self) -> bool:
        """Strong healing replaces light cures, except cheap blindness cures
        for the Balrog: save Healing for missing HP."""
        return (self.strong.get(HEALING, 0) >= 5 or self.strong.get(CCW, 0) >= 5) and not (
            self.balrog_bound() and self.strong.get(CSW, 0) + self.strong.get(CCW, 0) < CLW_RESERVE)

    def gear_pick(self, obs: Observation) -> tuple[str, str] | None:
        """At the Armoury or Weaponsmith: the item that most improves what is
        worn in its slot, or the weapon wielded, that the gold allows while
        keeping ``GEAR_RESERVE`` (M4 round 74: characters met Green Nagas on
        DL5-9 with the starting Dagger and AC 4, carrying thousands of gold)."""
        if self.goal.klass == "mage" and self.at_store not in (ARMOURY, BLACK_MARKET):
            # A Mage fights with Magic Missile and flasks, not its weapon: a
            # level-1 Halfling Mage bought a Tulwar and a Spear and left town
            # with two potions (M5f baseline, seed 1018).
            return None
        gold = re.search(r"Gold: (\d+)", obs.rows[STORE_GOLD_ROW])
        budget = (int(gold.group(1)) if gold else 0) - self.gear_reserve(obs)
        if self.at_store == ARMOURY and self.weapon == STARTING_WEAPON and not self.weapons_done \
                and self.goal.klass != "mage":
            # Armour first (a Priest's first stop) leaves the price of a
            # weapon: 13 of 15 deaths at level 1-3 still held the starting
            # Dagger, the gold spent on armour (M5b round 36b).
            budget -= WEAPON_GOLD_EARLY
        # Bought this visit counts as worn: a second body armour for the slot
        # just filled is no gain (M5a: several pieces a visit now, §16).
        worn, wielded = dict(self.armour), self.weapon
        for name in self.to_wear:
            kind, change = self.gear.get(name, ("", None))
            if kind == "armour":
                slot, ac = change
                worn[slot] = max(worn.get(slot, 0), ac)
            elif kind == "weapon":
                wielded = change
        best: tuple[float, int, str, str, tuple[str, object]] | None = None
        for row in obs.rows[STORE_ROWS]:
            match = STORE_ITEM.match(row)
            if match is None or int(match.group(3)) > budget:
                continue
            letter, name, price = match.group(1), match.group(2), int(match.group(3))
            armour = GEAR_ARMOUR.match(name) if self.at_store in (ARMOURY, BLACK_MARKET) else None
            kind = knowledge.item_kinds().get(EGO_ARMOUR.sub("", armour.group(1))) if armour else None
            if kind is not None and kind.category in ARMOUR_SLOTS:
                ac = int(armour.group(2)) + int((armour.group(3) or "0").replace(" ", ""))
                gain, change = ac - worn.get(kind.category, 0), ("armour", (kind.category, ac))
                if self.armour_too_heavy(kind.category, kind.weight):
                    continue
            elif self.at_store == ARMOURY or (self.at_store == BLACK_MARKET and self.goal.klass == "mage"):
                continue
            else:
                weapon = GEAR_WEAPON.match(name)
                to_dam = int(weapon.group(3)) if weapon and weapon.group(3) else 0
                base = weapon.group(1) if weapon else name
                gain = self.melee_value(base, to_dam, obs) - self.melee_value(*wielded, obs)
                change = ("weapon", (base, to_dam))
            if gain > 0 and (best is None or (gain, -price) > (best[0], best[1])):
                best = (gain, -price, letter, name, change)
        if best is None:
            return None
        self.gear[best[3]] = best[4]
        return best[2], best[3]

    def armour_too_heavy(self, slot: str, weight: int) -> bool:
        """A piece that, worn in place of the slot's, would leave less than
        WEIGHT_HEADROOM under the limit, or that the store would refuse now:
        an upgrade a single strength dart pushes over is none. A clvl 29
        Halfling Rogue's AC 46 alone met its drained limit and it starved
        (C64 Balrog, 2026-11-19). False while the weight is unknown."""
        carried, limit = self.carried_weight(), self.weight_limit()
        if carried is None or limit is None:
            return False
        old = item_weight(self.armour_names.get(slot, ""))
        return carried + weight > limit or carried - old + weight > limit - WEIGHT_HEADROOM

    def offer(self, obs: Observation) -> Decision:
        """Type the asking price as the offer: the store takes it at once."""
        prompt = " ".join(obs.rows[19:23])
        if "Take it?" in prompt:
            return Decision(ord("Y"), "shop", "take the final offer")
        if not self.typing:
            ask = re.search(r"Asks (\d+) gp", prompt)
            if ask is None:
                return Decision(ord("Q"), "shop", "no asking price shown: cancel")
            self.typing = [ord(c) for c in ask.group(1)] + [KEY_RETURN]
        key = self.typing.pop(0)
        if key == KEY_RETURN:
            self.count_purchase()
        return Decision(key, "shop", "offer the asking price")

    def count_purchase(self) -> None:
        if self.bought is None and self.buying is not None:
            self.general_bought = self.general_bought or self.at_store == GENERAL_STORE
            self.bought = self.buying
            self.credit(self.buying, 1)

    def credit(self, item: str, n: int) -> None:
        """Count an item gained (n=1) or a counted one not gained after all (n=-1)."""
        self.weight_added += n * item_weight(item)
        if item.startswith(("Wand of", "Staff of")):
            name, charges = item.split(" (")[0].strip(), CHARGES.search(item)
            self.wands[name] = max(0, self.wands.get(name, 0) + n * (int(charges.group(1)) if charges else 1))
        if item.startswith(RECHARGEABLE):
            self.rechargeable = n > 0
            for name in RECHARGE_SPELLS:
                self.on_item_after.pop(name, None)   # something to recharge now: try again
        if item.startswith(FOODS):
            self.food += n * (SLIME if item.startswith("Slime") else 1)
            self.food_weight_refused = self.food_weight_refused and n <= 0
            self.no_food = self.no_food and n < 0
        elif item.startswith(LANTERN):
            self.lamp_packed = n > 0
        elif item.startswith(OIL):
            self.oil += n
        elif item.startswith(REMOVE_CURSE_SCROLL):
            self.remove_curse_scrolls = max(0, self.remove_curse_scrolls + n)
        elif item.startswith(tuple(RESTORERS)):
            kind = next(k for k in RESTORERS if item.startswith(k))
            self.restores[kind] = max(0, self.restores.get(kind, 0) + n)
            if kind.startswith("Mushroom") and n > 0:
                self.no_food = False
        elif item.startswith(tuple(GAIN_POTIONS)):
            kind = next(k for k in GAIN_POTIONS if item.startswith(k))
            self.gains[kind] = max(0, self.gains.get(kind, 0) + n)
        elif item.startswith(ENCHANT_ARMOR):
            self.enchant_scrolls += n
        elif item.startswith(ENCHANT_WEAPON):
            self.weapon_scrolls += n
        elif item.startswith(RECHARGE_SCROLL):
            # Uncounted, each purchase left it wanted: Warriors bought 25-31
            # Scrolls of Recharging a run, one after another (C64 Balrog,
            # 2026-11-12).
            self.recharge_scrolls = max(0, self.recharge_scrolls + n)
        elif item.startswith(TORCH):
            self.torches += n
        elif item.startswith(CLW):
            self.clw += n
        elif "strong_potions" in self.goal.tactics and item.startswith(tuple(self.strong)):
            kind = next(k for k in self.strong if item.startswith(k))
            self.strong[kind] = max(0, self.strong[kind] + n)
        elif item.startswith(RECALL):
            self.recall += n
        elif item.startswith(NEUTRALIZE):
            self.neutralize = max(0, self.neutralize + n)
        elif item.startswith(RESIST_HEAT):
            self.resist_heat = max(0, self.resist_heat + n)
        elif item.startswith(RESIST_COLD):
            self.resist_cold = max(0, self.resist_cold + n)
        elif item.startswith(EXTRA_ITEMS):
            kind = next(k for k in EXTRA_ITEMS if item.startswith(k))
            self.extra[kind] = max(0, self.extra[kind] + n)
        elif item.startswith(HEROISM):
            self.heroism = max(0, self.heroism + n)
        elif item.startswith(RESTORE_MANA):
            self.restore_mana = max(0, self.restore_mana + n)
        elif item.startswith(IDENTIFY_SCROLL):
            self.identify_scrolls = max(0, self.identify_scrolls + n)
        elif item.startswith(PHASE):
            self.phase += n
        elif item.startswith(TELEPORT_SCROLL):
            self.teleports = max(0, self.teleports + n)
        elif item.startswith(MAGIC_MAPPING):
            self.mapping_scrolls = max(0, self.mapping_scrolls + n)
        elif item.startswith(tuple(LAUNCHERS)):
            if n > 0:
                self.launcher = next(name for name in LAUNCHERS if item.startswith(name))
                self.ammo = 0   # another launcher's ammunition does not fit it
                self.melee_stowed = self.melee_stowed or (self.wielding_launcher and self.secondary_armed)
                self.secondary_armed = False
                self.secondary_stage = None
                self.secondary_blocked = False
            elif self.launcher is not None and item.startswith(self.launcher):
                if self.secondary_stage == "wear_launcher" or (self.secondary_stage == "swap_to_melee" and self.secondary_armed):
                    self.melee_stowed = True
                self.launcher = None   # a spare one dropped leaves the one carried
                self.wielding_launcher = False
                self.secondary_armed = False
                self.secondary_stage = None
        elif item.startswith(tuple(AMMO_AVERAGE)):
            if self.launcher is not None and item.startswith(self.ammo_kinds()):
                self.ammo += n
        elif book_of(item) is not None:
            if n > 0:
                self.books_owned.add(book_of(item))
                self.magic.new_book()
            else:
                self.books_owned.discard(book_of(item))   # the counted purchase did not happen
        elif item in self.gear and n > 0:
            self.to_wear.append(item)
        elif item in self.gear and item in self.to_wear:
            self.to_wear.remove(item)   # the counted purchase did not happen

    def expects_item_prompt(self) -> bool:
        """An item prompt (or its list) is one the brain asked for: a pick, a
        drop of junk, or the book prompt's list (M5e: every junk drop was
        filed as an unknown prompt)."""
        return self.picking is not None or self.pending_item is not None or self.dropping \
            or self.eat_listing or self.magic.listing_books

    def _mushroom_restores(self) -> dict[str, int]:
        return {k: v for k, v in self.restores.items() if k.startswith("Mushroom") and v}

    def sync_counts(self, rows: list[str], scope: str) -> None:
        """Counts kept from messages drift (a scroll burnt, a potion
        shattered, a ration stolen); a listing is the truth. ``scope`` is
        what the listing holds, by the command that showed it: "scrolls"
        (read), "potions" (quaff), "food" (eat) or "all" (drop). A level-27 Priest walked for supplies and
        stood in the dark 2.4 million steps with two Words of Recall its
        count said it lacked (C64 Balrog, 2026-11-06)."""
        listed: list[tuple[str, int]] = []
        for row in rows:
            match = PACK_ITEM.match(row)
            if match:
                count = PACK_COUNT.match(row)
                listed.append((re.sub(r"^an? ", "", match.group(2).strip()), int(count.group(1)) if count else 1))
        if not listed:
            return

        def held(prefix: str) -> int:
            return sum(n for name, n in listed if name.startswith(prefix))
        if scope in ("scrolls", "all"):
            self.recall, self.phase, self.identify_scrolls = held(RECALL), held(PHASE), held(IDENTIFY_SCROLL)
            self.teleports = held(TELEPORT_SCROLL)
            self.mapping_scrolls = held(MAGIC_MAPPING)
            self.remove_curse_scrolls = held(REMOVE_CURSE_SCROLL)
            self.enchant_scrolls = held(ENCHANT_ARMOR)
            self.weapon_scrolls = held(ENCHANT_WEAPON)
            self.recharge_scrolls = held(RECHARGE_SCROLL)
            self.extra[PROTECT_SCROLL] = held(PROTECT_SCROLL)
        if scope == "all":
            self.pack_listed, self.weight_added = listed, 0   # carried_weight
        if scope == "all" and self.launcher is not None:
            # A clvl 37 Gnome Rogue's count said none with 197 Bolts carried
            # (C64 Balrog, 2026-11-14): balrog_damage counts them.
            self.ammo = held(self.ammo_kinds())   # type: ignore[arg-type]  # startswith takes a tuple
        if scope in ("food", "all"):
            self.food = held(FOODS[0]) + SLIME * held(FOODS[1]) + held(WAYBREAD)
        if scope == "all" and self.book_levels() is not None:
            # The books owned are the books carried: a Brigand stole a clvl
            # 16 Elf Ranger's Beginners-Magick, the bot counted it owned and
            # never bought another (C64 Balrog, 2026-11-18). Wanted again.
            self.books_owned = {book for name, _ in listed if (book := book_of(name)) is not None}
        if scope == "all":
            # Flasks too: the lantern is refueled only while the count says
            # some are carried. A clvl 40 Human Paladin with a lantern and
            # flasks in its last save put on a spare torch when the lantern
            # went out on DL50, then went home for light (C64 Balrog,
            # 2026-11-15).
            self.oil = held(OIL)
            wands: dict[str, list[int | None]] = {}
            for name, _ in listed:
                if name.startswith(("Wand of", "Staff of")):
                    base = name.split(" (")[0].strip()
                    charges = CHARGES.search(name)
                    wands.setdefault(base, []).append(int(charges.group(1)) if charges else None)
            for base, counts in wands.items():
                if all(c is not None for c in counts):
                    self.wands[base] = sum(c for c in counts if c is not None)
        if scope in ("potions", "all"):
            self.clw, self.neutralize = held(CLW), held(NEUTRALIZE)
            self.resist_heat, self.resist_cold = held(RESIST_HEAT), held(RESIST_COLD)
            self.heroism = held(HEROISM)
            self.extra.update({kind: held(kind) for kind in (SUPER_HEROISM, INVULNERABILITY)})
            self.restore_mana = held(RESTORE_MANA)
            self.gains = {k: held(k) for k in GAIN_POTIONS if held(k)}
            mushrooms = self._mushroom_restores() if scope == "potions" else {}
            self.restores = {k: held(k) for k in RESTORERS if held(k)}
            self.restores.update(mushrooms)
            for kind in self.strong:
                self.strong[kind] = held(kind)
        if scope in ("food", "all") and (
                self.food > 0 or (scope == "all" and any(k.startswith("Mushroom") and v for k, v in self.restores.items()))):
            self.no_food = False

    def pick_item(self, obs: Observation) -> Decision:
        """Answer an item prompt (wear, throw): list the items, then pick by name."""
        rows = obs.rows[1:]
        if self.taking_off is not None:
            return self.pick_takeoff(obs)
        kind = self.picking_kind()
        if kind is not None and obs.stage == "list":
            self.sync_counts(rows, kind)   # the read or quaff list: every scroll or potion carried
        if self.picking in (TORCH, LANTERN) and any(PACK_ITEM.match(row) for row in rows):
            # The light with the most turns left: a burnt-out one stays in
            # the pack, and wearing it left the bot blind with no "gone out"
            # message to come (M5b round 43, seeds 1020 and 1006). An empty
            # lantern can still be refueled; an empty torch is useless.
            fuelled = [(int(m.group(1)), row) for row in rows
                       if (m := LIGHT_TURNS.search(row)) and (pm := PACK_ITEM.match(row))
                       and strip_article(pm.group(2)).startswith(strip_article(self.picking))
                       and (int(m.group(1)) > 0 or self.picking == LANTERN)]
            rows = [max(fuelled)[1]] if fuelled else []
            if fuelled:
                # The wear message drops the fuel when it runs past 40
                # columns ("You are wearing a Wooden Torch."): keep the
                # picked one's, and count the spares the pack really holds
                # (M5b round 44: a 27-charge torch was taken for 4,000 turns,
                # with no spare left, and the bot went dark far from town).
                self.picked_light = max(fuelled)[0] * LIGHT_CHARGE_TURNS
                if self.picking == TORCH:
                    # The spares by count, the one taken less: a stack is one
                    # line, and a clvl 37 Rogue counted 255 torches as 1 and
                    # bought five more a visit (C64 Balrog, 2026-11-13).
                    self.torches = max(0, sum(int(c.group(1)) if (c := PACK_COUNT.match(row)) else 1
                                              for t, row in fuelled if t >= SPARE_TORCH_CHARGES) - 1)
        for row in rows:   # a full pack lists a-v down to row 22 (M4: item u was missed)
            match = PACK_ITEM.match(row)
            # Unknown flavours carry their article in the name ("a Blue Potion"):
            # the pick-up message's name has it stripped (2026-11-04).
            if match and re.sub(r"^an? ", "", match.group(2)).startswith(re.sub(r"^an? ", "", self.picking)):
                if self.picking.startswith(("Wand of", "Staff of")) and self.picking != self.recharge_target:
                    charges = CHARGES.search(row)
                    if charges and int(charges.group(1)) == 0:
                        continue
                if self.picking == OIL:
                    self.oil = max(0, self.oil - 1)   # thrown: counted once actually picked
                elif self.picking == CLW:
                    self.clw = max(0, self.clw - 1)
                elif self.picking in self.strong:
                    self.strong[self.picking] = max(0, self.strong[self.picking] - 1)
                elif self.picking == PHASE:
                    self.phase = max(0, self.phase - 1)
                elif self.picking == TELEPORT_SCROLL:
                    self.teleports = max(0, self.teleports - 1)
                elif self.picking == MAGIC_MAPPING:
                    self.mapping_scrolls = max(0, self.mapping_scrolls - 1)
                elif self.picking == REMOVE_CURSE_SCROLL:
                    self.remove_curse_scrolls = max(0, self.remove_curse_scrolls - 1)
                elif self.picking == NEUTRALIZE:
                    self.neutralize = max(0, self.neutralize - 1)
                elif self.picking == RESIST_HEAT:
                    self.resist_heat = max(0, self.resist_heat - 1)
                elif self.picking == RESIST_COLD:
                    self.resist_cold = max(0, self.resist_cold - 1)
                elif self.picking in self.extra:
                    self.extra[self.picking] = max(0, self.extra[self.picking] - 1)
                elif self.picking == HEROISM:
                    self.heroism = max(0, self.heroism - 1)
                elif self.picking == RESTORE_MANA:
                    self.restore_mana = max(0, self.restore_mana - 1)
                elif self.picking == RECHARGE_SCROLL:
                    self.recharge_scrolls = max(0, self.recharge_scrolls - 1)
                elif self.picking == ENCHANT_ARMOR:
                    self.enchant_scrolls = max(0, self.enchant_scrolls - 1)
                    self.equip_checked = self.equip_checked and self.enchant_scrolls > 0   # all read: the list again
                elif self.picking == ENCHANT_WEAPON:
                    self.weapon_scrolls = max(0, self.weapon_scrolls - 1)
                    self.equip_checked = self.equip_checked and self.weapon_scrolls > 0    # the weapon's plusses then
                elif self.picking in GAIN_POTIONS:
                    self.gains[self.picking] = max(0, self.gains.get(self.picking, 0) - 1)
                elif self.picking in RESTORERS and not self.picking.startswith("Mushroom"):
                    self.restored(self.picking)   # a mushroom by its message (count_food)
                elif self.picking == RECALL:
                    self.recall = max(0, self.recall - 1)
                    self.recalling = True
                elif self.picking.startswith(IDENTIFY_SCROLL):
                    self.identify_scrolls = max(0, self.identify_scrolls - 1)
                elif self.picking.startswith(("Wand of", "Staff of")):
                    charges = CHARGES.search(row)
                    left = int(charges.group(1)) if charges else self.wands.get(self.picking, 1)
                    self.wands[self.picking] = max(0, left - 1)   # this use spends one
                elif self.picking in self.gear:
                    self.wearing_name = self.picking
                self.picking, self.picking_next = self.picking_next, None   # a second prompt to come, or none
                if self.picking is not None:
                    self.listed = False
                return Decision(ord(match.group(1).upper()), "prompt", f"pick {match.group(2).strip()}")
        if not self.listed and ITEM_PROMPT.search(message_text(obs)):
            self.listed = True
            return Decision(ord("?"), "prompt", "list the items")
        self.forget_picking()
        return Decision(KEY_RUNSTOP, "prompt", "item to pick not listed: cancel")

    def pick_takeoff(self, obs: Observation) -> Decision:
        """Take off ``taking_off``: the '?' list is the equipment's, a letter a
        piece worn; it goes to the pack, to be dropped by name (drop_prompt)."""
        name = self.taking_off
        assert name is not None
        for row in obs.rows[1:]:
            match = re.match(
                r"^\s*([a-z])\) (?:(Weapon|Wielding|Body Armor|Body|Shield|Head|Helm|Hands|Gloves|Feet|Boots|Light|Ring L|Ring R|Ring|Amulet|Cloak|Secondary|Second)\s*:\s+)?(?:an? )?(.+?)(?:\s+\d+\.\d+\s+lb)?\s*$",
                row,
            )
            if match and base_name(match.group(3)) == base_name(name):
                slot = EQUIP_SLOTS.get(match.group(2)) if match.group(2) else next(
                    (s for s, worn_name in self.armour_names.items() if base_name(worn_name) == base_name(name)),
                    None,
                )
                if slot is not None:
                    self.armour[slot] = 0
                    self.armour_names.pop(slot, None)
                if self.worn_listed is not None and name in self.worn_listed:
                    self.worn_listed.remove(name)
                    self.pack_listed = [*(self.pack_listed or []), (name, 1)]   # still carried, in the pack
                self.taking_off = self.picking = None
                if self.takeoff_keep:
                    self.takeoff_keep = False
                    for hand, worn in list(self.jewel_names.items()):
                        if base_name(worn) == base_name(name):
                            self.jewel_names[hand], self.jewels[hand] = "(none)", 0
                    return Decision(ord(match.group(1).upper()), "prompt", f"take off {name}, kept")
                self.drop_name, self.pack_full, self.drop_after = name, True, 0
                return Decision(ord(match.group(1).upper()), "prompt", f"take off {name}")
        if not self.listed and ITEM_PROMPT.search(message_text(obs)):
            self.listed = True
            return Decision(ord("?"), "prompt", "list the equipment")
        self.taking_off = None
        self.forget_picking()
        return Decision(KEY_RUNSTOP, "prompt", "piece to take off not listed: cancel")

    def picking_kind(self) -> str | None:
        """The read or quaff list ``picking`` is chosen from, if either."""
        if self.picking is None:
            return None
        if self.picking.startswith("Scroll") or unknown_kind(self.picking) == "scroll":
            return "scrolls"
        if self.picking.startswith("Potion") or unknown_kind(self.picking) == "potion":
            return "potions"
        return None

    def nothing_carried(self) -> None:
        """The command found none of its kind ("You have nothing there.",
        no prompt): no scroll or potion of any name is carried. A level-28
        Rogue's count kept a Word of Recall it lacked; it read it every 2,000
        steps for a million steps on DL1, lightless (C64 Balrog, 2026-11-07)."""
        kind = self.picking_kind()
        if kind == "scrolls":
            self.recall = self.phase = self.teleports = self.mapping_scrolls = self.identify_scrolls = self.enchant_scrolls = 0
            self.extra[PROTECT_SCROLL] = 0
        elif kind == "potions":
            self.clw = self.neutralize = self.resist_heat = self.resist_cold = self.heroism = self.restore_mana = 0
            self.extra.update({SUPER_HEROISM: 0, INVULNERABILITY: 0})
            self.gains = {}
            self.restores = self._mushroom_restores()
            for name in self.strong:
                self.strong[name] = 0
        self.forget_picking()

    def forget_picking(self) -> None:
        """``picking`` is not carried: its count is 0, whatever it said."""
        if self.picking == OIL:
            self.oil = 0          # the pack has none, whatever the count said (M4 seed 1006)
        elif self.picking == TORCH:
            self.torches = 0
        elif self.picking == CLW:
            self.clw = 0
        elif self.picking in self.strong:
            self.strong[self.picking] = 0
        elif self.picking == PHASE:
            self.phase = 0
        elif self.picking == TELEPORT_SCROLL:
            self.teleports = 0
        elif self.picking == MAGIC_MAPPING:
            self.mapping_scrolls = 0
        elif self.picking == NEUTRALIZE:
            self.neutralize = 0
        elif self.picking == RESIST_HEAT:
            self.resist_heat = 0
        elif self.picking == RESIST_COLD:
            self.resist_cold = 0
        elif self.picking == HEROISM:
            self.heroism = 0
        elif self.picking in self.extra:
            self.extra[self.picking] = 0
        elif self.picking == RESTORE_MANA:
            self.restore_mana = 0
        elif self.picking in GAIN_POTIONS:
            self.gains.pop(self.picking, None)
        elif self.picking in RESTORERS:
            self.restores.pop(self.picking, None)
        elif self.picking == ENCHANT_ARMOR:
            self.enchant_scrolls = 0
        elif self.picking == ENCHANT_WEAPON:
            self.weapon_scrolls = 0
        elif self.picking == RECALL:
            self.recall = 0
        elif self.picking is not None and self.picking.startswith(("Wand of", "Staff of")):
            self.wands[self.picking] = 0
        elif self.picking is not None and self.picking.startswith(IDENTIFY_SCROLL):
            # 2026-11-06: a count left above the pack's read Identify for an
            # unknown wand, found none, cancelled and asked again, 30,000
            # steps (a C128 main-queue game, no level for 150,000 steps).
            self.identify_scrolls = 0
        if self.launcher is not None and self.picking is not None and base_name(self.picking) == base_name(self.launcher):
            # The launcher not in the pack nor wielded ("No ranged weapon."):
            # gone. A clvl 39 Human Ranger tried to wield a Heavy Crossbow it
            # no longer had and fired it, 3,012 times on DL3-4, about 160,000
            # steps of its run (C64 Balrog, 2026-11-24).
            if self.secondary_stage == "wear_launcher" or (self.secondary_stage == "swap_to_melee" and self.secondary_armed):
                self.melee_stowed = True
            self.launcher, self.wielding_launcher = None, False
            self.secondary_armed, self.secondary_stage = False, None
        if self.picking in self.unknown:
            # An unknown flavour ("Cypress Staff") not listed: none carried.
            # A clvl 38 Human Mage cast Identify at one, cancelled the list
            # without it and cast again, 846 times on one DL1 square (C64
            # Balrog, 2026-11-22).
            self.unknown[self.picking] = 0
            if self.identifying == self.picking:
                self.identifying = None
        self.picking, self.picking_next = None, None

    # -- bookkeeping ----------------------------------------------------------------

    def identify(self, view: View, messages: str, attacker: str | None) -> None:
        """Learn what unknown glyphs are, then show that in the view.

        A look answer names the glyph it was aimed at; an attack names its
        attacker, which must be an unidentified glyph next to the player (the
        player was caught off guard). Creature names come from ``knowledge``.
        """
        names = knowledge.creature_levels()
        self.follow_moved(view)
        look_msg, self.look_message = self.look_message, ""
        if self.pending_look is not None:
            target, self.pending_look = self.pending_look, None
            match = LOOK_RESULT.search(look_msg or messages)
            if match:
                name = match.group(1)
                self.level.identified[target] = ("creature" if name in names else "item", name)
                if name in names:
                    self.met.append(name)
        if attacker is not None:
            # Only a glyph the attacker is drawn with, and only when no visible
            # creature drawn that way is already next to the player (review:
            # a dropped Ration ',' was pinned as a "Kobold").
            glyphs = knowledge.glyphs_of().get(attacker, frozenset())
            seen = {c.glyph for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1}
            for pos, glyph in view.unknown.items():
                known = self.level.identified.get((pos, glyph))
                # Not a glyph in rock: a treasure vein's '$' beside Creeping
                # Coins was taken for them, and the bot attacked the wall,
                # which takes no game time, for 85,000 steps (M5a focused
                # round 12, seed 1018).
                if chebyshev(pos, view.pos) == 1 and (known is None or known[0] == "item") \
                        and glyph in glyphs and glyph not in seen \
                        and (view.type_at(*pos) in WALKABLE_TYPES or view.type_at(*pos) == UNKNOWN):
                    # An attack also overrides an item the glyph was taken
                    # for (M4 round 86: a patch looked at as "a Rock").
                    self.level.identified[(pos, glyph)] = ("creature", attacker)
        self.items_seen = {}
        for pos, glyph in list(view.unknown.items()):
            known = self.level.identified.get((pos, glyph))
            if known is not None:
                del view.unknown[pos]
                if known[0] == "creature":
                    view.creatures[pos] = Creature(glyph, names.get(known[1], 0), known[1])
                elif view.on_screen(pos):
                    self.items_seen[pos] = (glyph, known[1])

    def follow_moved(self, view: View) -> None:
        """A creature identified by its glyph keeps its name when it moves:
        its glyph gone from the square, the same glyph unidentified on exactly
        one square next to it. Otherwise a Creeping Copper Coins ('$', like
        gold) read as unknown after every step, so explore walked back beside
        it between hits (M4 round 46b: ~8 of 15 deaths)."""
        moved = {}
        for (old, glyph), known in list(self.level.identified.items()):
            if known[0] != "creature" or view.unknown.get(old) == glyph or not view.on_screen(old):
                continue
            near = [p for p, g in view.unknown.items()
                    if g == glyph and chebyshev(p, old) == 1 and (p, g) not in self.level.identified]
            if len(near) == 1:
                del self.level.identified[(old, glyph)]
                moved[(near[0], glyph)] = known
        self.level.identified.update(moved)

    def note_kills(self, seen_messages: str) -> None:
        """Every "You have slain the <name>." on this command screen (and the
        -more- screens before it), for the session's kill events: which
        creatures fall, and which never do (Ancient Multi-Hued Dragons and
        Evil Iggy, 2026-11-11, had no record at all). A screen whose messages
        are the last one's again (a command that cleared none) is not
        counted twice."""
        text = " ".join(seen_messages.split())
        kills = SLAIN.findall(text)
        if kills and text != self.kill_messages:
            self.kills.extend(knowledge.creature_name(kill) for kill in kills)
        self.kill_messages = text if kills else ""

    def note_toughness(self, obs: Observation, attacker: str | None, messages: str) -> None:
        """A kind of creature that has cost half the bot's HP without being
        slain is tough for the next few character levels: not hunted, and
        run from early (M4 rounds 52-54: Green Nagas killed 3 a round in
        fights they won on acid and crushing)."""
        loss = 0 if self.last_hp is None else self.last_hp - obs.hp
        self.last_hp = obs.hp
        slain = SLAIN.search(messages)
        if slain:
            self.fight_loss.pop(slain.group(1), None)
        if attacker is not None and loss > 0:
            self.fight_loss[attacker] = self.fight_loss.get(attacker, 0) + loss
            if self.fight_loss[attacker] >= TOUGH_LOSS * obs.mhp:
                self.tough[attacker] = obs.clvl
                self.fight_loss[attacker] = 0

    def tough_glyphs(self, obs: Observation) -> frozenset[str]:
        glyphs = knowledge.glyphs_of()
        return frozenset(g for name, clvl in self.tough.items() if obs.clvl < clvl + TOUGH_LEVELS
                         for g in glyphs.get(name, ()))

    def remember_stationary(self, view: View) -> None:
        """A creature that never moves is still there out of sight (§14.3
        round 15); it is gone once the player stands next to its empty spot."""
        for pos, creature in view.creatures.items():
            if self.stationary(creature):
                self.level.stationary[pos] = creature
        for pos in list(self.level.stationary):
            if not self.stationary(self.level.stationary[pos]) or (
                    pos not in view.creatures and chebyshev(pos, view.pos) <= 1):
                del self.level.stationary[pos]

    def shun_stationary(self, obs: Observation, view: View, decision: Decision) -> Decision:
        """Never spend a turn standing still next to a creature that never
        moves: step off instead (M4 round 49: seed 1013, confused by a Brown
        Mold, rested and searched beside it until it killed him)."""
        if obs.dlvl == 0 or decision.key in DIRS.values() or decision.layer not in STILL_LAYERS:
            return decision
        beside = {p for p in self.hazards(view) if chebyshev(p, view.pos) == 1}
        if not beside:
            return decision
        hazards = self.hazards(view)
        for (dx, dy), key in sorted(DIRS.items()):
            x, y = view.pos[0] + dx, view.pos[1] + dy
            if view.passable(x, y, avoid_monsters=True) and all(chebyshev(h, (x, y)) > 1 for h in hazards):
                return Decision(key, "retreat", "step away from a creature that never moves")
        return decision

    def break_oscillation(self, obs: Observation, view: View, decision: Decision) -> Decision:
        """Two squares, back and forth: whatever flips the choice each step
        (a layer, a view change), going back again is no progress. Block the
        square for a while and choose again (M4 round 34: seeds 1001, 1003,
        1012 stepped A-B-A-B for hundreds of steps and died there). A longer
        circuit is no progress either: a C128 Warrior walked an 8-square lap
        toward the up stairs 2,300 times and starved (M6, seed 1002)."""
        if decision.key not in DIRS.values() or decision.layer in ("look", "prompt"):
            return decision
        step = next(d for d, k in DIRS.items() if k == decision.key)
        if decision.layer == "fight" and (view.pos[0] + step[0], view.pos[1] + step[1]) in view.creatures:
            # A blow, not a step. clear_way's approach to a blocker is a step:
            # exempt as a "fight", it alternated with leave_caster 70,000
            # steps on an Atari 8-bit DL2 (build queue, 2026-11-17).
            return decision
        # Moves only: a potion drunk between the steps put the same square in
        # the trail twice, which reads as standing still, and a Halfling
        # stepped back and forth beside a Yellow Jelly, drinking every few
        # steps, until it died (M5a round 7: 5 Yellow Jelly deaths).
        self.trail = (self.trail + [view.pos])[-OSCILLATION_STEPS:]
        self.loop_trail = (self.loop_trail + [view.pos])[-LOOP_WINDOW:]
        step = next(d for d, k in DIRS.items() if k == decision.key)
        target = (view.pos[0] + step[0], view.pos[1] + step[1])
        two_squares = (len(self.trail) == OSCILLATION_STEPS and len(set(self.trail)) == 2
                       and not any(a == b for a, b in zip(self.trail, self.trail[1:]))
                       and target in self.trail)
        circuit = (obs.dlvl > 0
                   and self.loop_trail.count(target) >= LOOP_VISITS
                   and len(set(self.loop_trail)) <= LOOP_SQUARES)
        if not (two_squares or circuit):
            return decision
        # Each time the same square ends a loop again, it stays blocked twice
        # as long: blocked BUMP_STEPS a time, a loop between resting and
        # exploring resumed 250,000 times and spent ten characters' whole
        # 1,000,000-step budgets (2026-11-03 A/B).
        repeats = self.level.loop_blocks[target] = self.level.loop_blocks.get(target, 0) + 1
        self.level.bumped[target] = obs.step + BUMP_STEPS * 2 ** min(repeats - 1, LOOP_BLOCK_DOUBLINGS)
        view.blocked.add(target)
        self.trail, self.loop_trail = [], []
        return self.choose(obs, view)

    def remember_glyphs(self, view: View) -> None:
        """Unidentified glyphs scroll off the screen with the viewport: keep
        them for the level, or a path past one flips each time the screen
        scrolls (M4, seed 1003: 200 steps between two squares, then
        starved). One is forgotten when its square is on screen without it."""
        for pos, glyph in view.unknown.items():
            self.level.glyphs[pos] = glyph
        for pos, glyph in list(self.level.glyphs.items()):
            if pos in view.unknown:
                continue
            if view.on_screen(pos) or (pos, glyph) in self.level.identified:
                del self.level.glyphs[pos]
            else:
                view.unknown[pos] = glyph

    def threats(self, view: View) -> set[Pos]:
        """Creatures in view that can reach the player: stationary ones only
        when adjacent."""
        return {p for p, c in view.creatures.items()
                if not self.stationary(c) or chebyshev(p, view.pos) <= 1}

    def track(self, obs: Observation, view: View) -> None:
        self.map_scale = view.cols * view.rows / C64_MAP_AREA
        if obs.dlvl != self.last_dlvl:
            # Refusals last until the next level-up, and a clvl 40 character
            # has none to come: a new dungeon level tries them again (no turn
            # passes on a refusal). A book lost and bought back in town is
            # prayed from again on the way down.
            self.magic.refused.clear()
            if obs.dlvl == 0 or (self.climb_from is not None and obs.dlvl < self.climb_from):
                self.climb_hops, self.climb_from = 0, None   # higher than the hops began: real progress
            if obs.dlvl == 0 and self.last_dlvl is not None:
                self.equip_checked = False   # once a town visit, before the Armoury
            if self.last_dlvl == 0 and self.armoury_done and self.weapons_done:
                # Leaving town: both gear stores visited and nothing bought
                # means nothing better at this gold; gold alone is no reason
                # to come back until there is more of it (C128 catalog cycle,
                # 2026-11-02: clvl 24 with 22,000 gold recalled up every
                # 5,000 steps and bought nothing).
                self.gear_trip_gold = GEAR_TRIP_GOLD if self.gear_bought else self.gold(obs) + GEAR_TRIP_GOLD
                # 1,000 more gold came within the 5,000 steps on DL13: a
                # level-26 Gnome with 27,000 gold went up every 5,000 steps
                # and bought nothing (M8, 2026-11-02). Wait twice as long.
                self.gear_wait = GEAR_TRIP_WAIT if self.gear_bought else min(
                    2 * self.gear_wait, RESTOCK_BACKOFF_MAX * GEAR_TRIP_WAIT)
                self.gear_trip_after = obs.step + self.gear_wait
            if self.last_dlvl == 0:
                # Leaving town without Word of Recall: the next trip for it
                # waits twice as long each time (as restocking does). A
                # level-19 Paladin whose pack was full went up for one every
                # 1,500 steps, 170 refusals, down from town and back up into
                # a DL2 pocket it could not leave (C128, 2026-11-06).
                # At most two waits: with none, DL5 and below are shut
                # (``prepared``), and level-26-28 Balrog characters with
                # 300,000-500,000 gold wandered DL3-5 up to 24,000 steps a
                # wait (2026-11-06); the full pack behind the 170 refusals
                # is now emptied in town (``drop_junk``).
                if self.recall:
                    self.recall_wait = RESTOCK_WAIT
                elif self.recall_bounce(obs):
                    # Town again restocks the shops (core/turn.s: on re-entry):
                    # back up at once, not after a wait on DL1-5. A clvl 39
                    # Human Mage wandered DL1-4 for 9,000 steps a wait (C64
                    # Balrog, 2026-11-24).
                    self.recall_trip_after = obs.step
                else:
                    self.recall_trip_after = obs.step + self.recall_wait
                    self.recall_wait = min(2 * self.recall_wait, RECALL_WAIT_MAX)
                # Leaving town still without the book wanted: the stores
                # seldom stock the later ones, so the next trip for it waits
                # twice as long each time, as the gear and restock trips do.
                # Its wait was set on arrival alone: a clvl 36 Elf Ranger after
                # The Mages Guide to Power left town with it already run out,
                # walked down to DL4-5 and climbed back for it, hours of DL1-5
                # (C64 Balrog, 2026-11-14).
                if self.book_wanted(obs) is not None:
                    self.book_trip_after = obs.step + self.book_wait
                    self.book_wait = min(2 * self.book_wait, RESTOCK_BACKOFF_MAX * GEAR_TRIP_WAIT)
                else:
                    self.book_wait = GEAR_TRIP_WAIT
                # Leaving town still short of strong potions or Phase Door:
                # the stores seldom stock them, so wait twice as long before
                # the next try. A level-25 Half-Troll on the Balrog goal
                # recalled up every 5,000 steps from DL10-17 for 22 trips,
                # walking down from DL1 each time (M8, 2026-11-02).
                if not self.restock_scumming:
                    if self.restock_short():
                        self.restock_wait = min(2 * self.restock_wait, RESTOCK_BACKOFF_MAX * GEAR_TRIP_WAIT)
                    else:
                        self.restock_wait = GEAR_TRIP_WAIT
                    wait = GEAR_TRIP_WAIT if self.life_restore_short() else self.restock_wait
                    self.restock_trip_after = obs.step + wait
                    self.trip_had_escape = not self.no_escape()
                    self.trip_had_phase = self.phase > PHASE_DRAINER_KEEP
                    self.trip_had_life_restore = not self.life_restore_short()
            self.gear_bought = False
            self.last_dlvl = obs.dlvl
            self.level = LevelMemory()
            if obs.dlvl >= 2:
                self.restock_scum_after = 0   # descended past DL1: a genuine town return may scum again
                self.general_gold = -1        # genuine dungeon trip: re-check General Store on return
            if obs.dlvl > 0:
                self.refused_at = self.refused_item = None
            if obs.dlvl == 0:
                self.recall_trip_after = obs.step + RESTOCK_WAIT   # one try per visit: the Alchemist may have none
                self.gear_trip_after = obs.step + GEAR_TRIP_WAIT   # the stores restock slowly
                self.restock_trip_after = obs.step + GEAR_TRIP_WAIT   # the Temple and Alchemist too
                self.book_trip_after = obs.step + RESTOCK_WAIT     # the Temple may have none
            was_scumming = self.restock_scumming
            self.shopped, self.shop_buys, self.potions_done, self.market_done = False, 0, False, False
            if obs.dlvl == 0:
                self.restock_scumming = False   # back in town: the stores have restocked
            if obs.dlvl == 0 and was_scumming and (
                    self.market_only_scum(obs) or self.temple_market_scum(obs) or self.alchemist_market_scum(obs)):
                need_alch = (self.alchemist_market_scum(obs)
                             or (self.goal.threat_depth and not self.short_escape(obs))
                             or bool(self.drained - {LIFE})
                             or any((r != RESTORE_STR or self.restores.get(RESTORE_STR, 0) < 1)
                                    and not self.pack_blocks_optional_buy(r, r)
                                    for r in self.restores_wanted()))
                self.shopped = True
                # Long escape restocks also need the Magic Shop's teleport staffs;
                # Alchemy stocks Phase Door and Mapping, not Teleportation scrolls.
                # Protection jewels are still needed even with long escape available.
                self.magic_done = not self.no_escape() and not self.balrog_protection_short()
                self.armoury_done = self.weapons_done = True
                self.alchemist_done = not need_alch
                if self.market_only_scum(obs) or self.alchemist_market_scum(obs):
                    self.potions_done = True
                if (not self.market_only_scum(obs) and obs.clvl < MAX_CLVL
                        and self.strong.get(HEALING, 0) >= HEALING_DEEP_SCUM
                        and self.resist_heat >= self.resist_heat_reserve()
                        and self.recall >= self.recall_reserve() // 2
                        and min(self.jewels.get("Ring", 0), self.jewels.get("Ring2", 0)) >= 800
                        and max(self.jewels.get("Ring", 0), self.jewels.get("Ring2", 0)) >= 1000
                        and self.jewels.get("Amulet", 0) >= 300):
                    self.market_done = True
            else:
                self.magic_done = False
                self.armoury_done = self.weapons_done = self.alchemist_done = False
            self.recalling = False
            self.max_dlvl = max(self.max_dlvl, obs.dlvl)
            self.trip_dlvl = max(self.trip_dlvl, obs.dlvl) if obs.dlvl else 0
            self.last_move = None
        if obs.dlvl > 0 and self.life_restore_short() and self.restock_trip_after > obs.step + GEAR_TRIP_WAIT:
            self.restock_trip_after = obs.step + GEAR_TRIP_WAIT
        known = len(view.types) - view.types.count(UNKNOWN)
        if known > self.level.known or obs.xp > self.last_xp:
            self.level.known = known
            self.level.since_progress = 0
        else:
            self.level.since_progress += 1
        if self.level.paid is None or obs.xp > self.last_xp \
                or any(self.engageable(c, obs) for c in view.creatures.values()):
            self.level.paid = obs.step
        if self.hunting_deep(obs) and not self.walking_down(obs):
            # Where each creature worth hunting was last seen, detection's
            # flash included: walked to once out of view (hunt), as a player
            # goes after what Detect Monsters showed rather than map the level.
            for p, c in view.creatures.items():
                if self.engageable(c, obs):
                    self.level.marks[p] = obs.step
            self.level.marks = {p: s for p, s in self.level.marks.items()
                                if obs.step - s <= HUNT_MARK_STEPS and chebyshev(p, view.pos) > 1}
        if (self.hunting_deep(obs) and not self.walking_down(obs)
                and not self.level.scum and obs.step - self.level.paid >= HUNT_QUIET_STEPS):
            # Stopped paying: a fresh level holds fresh creatures, as a
            # player takes the stairs rather than map the rest (HUNT_CLVL).
            self.level.scum = True
            self.events.append(f"no kill or creature worth hunting for {HUNT_QUIET_STEPS} steps on "
                               f"DL{obs.dlvl}; leaving for a fresh level")
        self.last_xp = obs.xp
        if self.level.since_progress > STALL_STEPS and not self.level.stall_reported and obs.dlvl > 0:
            self.level.scum = self.level.stall_reported = True
            self.events.append(f"no new map or XP for {STALL_STEPS} steps on DL{obs.dlvl}; "
                               "stair-scumming")

    def move(self, view: View, step: tuple[int, int] | None, layer: str, reason: str,
             past: Pos | None = None) -> Decision | None:
        """Turn a path step into a key; doors on the path are opened or bashed
        first, and known traps disarmed first (round 23). ``past``: the
        blocker clear_way goes to kill, whose reach is not refused."""
        if step is None or step == (0, 0):
            return None
        if self.into_paralyzer(view, step, past):
            # Not into the reach of a creature that paralyses: there it blows
            # before the bot moves again (shake_paralyzer). A walk to the
            # stairs stepped a level-37 Warrior back beside an Iridescent
            # Beetle it had kept a step from (C64 Balrog, 2026-11-13).
            return None
        target = (view.pos[0] + step[0], view.pos[1] + step[1])
        if view.type_at(*target) == TYPE_TRAP:
            tries = self.level.disarm_attempts.get(target, 0)
            wand = next((w for w in DISARM_WANDS if self.wands.get(w, 0) > 0), None)
            if wand is not None and tries == 0:
                # A trap wand first, as a player spends a charge to keep his
                # skin (the item audit, 2026-11-18); the hands after.
                self.level.disarm_attempts[target] = 1
                self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
                return Decision(KEY_AIM, layer, f"{reason}: aim the {wand} at the trap")
            if tries < DISARM_TRIES:
                self.level.disarm_attempts[target] = tries + 1
                self.pending = DIRS[step]
                return Decision(KEY_DISARM, layer, f"{reason}: disarm the trap")
        if view.type_at(*target) == TYPE_DOOR_CLOSED:
            tries = self.level.door_attempts.get(target, 0)
            if tries >= OPEN_TRIES + BASH_TRIES:
                self.level.blocked.add(target)
                return None
            self.level.door_attempts[target] = tries + 1
            self.pending = DIRS[step]
            if tries < OPEN_TRIES:
                return Decision(ord("O"), layer, f"{reason}: open door")
            return Decision(KEY_BASH, layer, f"{reason}: bash stuck door")
        if view.type_at(*target) == TYPE_RUBBLE:
            tries = self.level.rubble_attempts.get(target, 0)
            if tries >= DIG_TRIES:
                self.level.blocked.add(target)
                return None
            self.level.rubble_attempts[target] = tries + 1
            self.pending = DIRS[step]
            return Decision(KEY_TUNNEL, layer, f"{reason}: tunnel rubble")
        return Decision(DIRS[step], layer, reason)

    def into_paralyzer(self, view: View, step: tuple[int, int], past: Pos | None = None) -> bool:
        """``step`` lands beside a creature whose touch has paralysed the bot
        (other than ``past``), which ``move`` refuses."""
        target = (view.pos[0] + step[0], view.pos[1] + step[1])
        return target not in view.creatures and any(
            chebyshev(p, target) == 1 for p in self.paralyzers_in_view(view) if p != past)

    def deeper_ok(self, obs: Observation) -> bool:
        """The goal wants more depth and the character is ready for it. With
        food low it does not go deeper (but may leave town after shopping)."""
        if self.final_step(obs):
            return True   # arriving completes a depth goal: readiness and food no longer matter
        return (obs.dlvl < self.goal.target_dlvl and not self.underleveled(obs)
                and not (obs.dlvl > 0 and self.needs_resupply(obs)))

    def out_of_cures(self, obs: Observation) -> bool:
        """Early, with no Cure Light Wounds left and the gold for two: back to
        town before the next fight, the stairs a level or two away. Eleven of
        twelve Kobold deaths at level 1-4 had drunk theirs and explored on
        (C128, 2026-11-04)."""
        return obs.clvl < EARLY_LEVELS and not self.clw and self.gold(obs) >= 2 * CLW_GOLD

    def needs_resupply(self, obs: Observation) -> bool:
        """Food or light is low and a town trip could help (not right after a
        visit that found the store without it), or the character carries no
        Word of Recall and can now afford one."""
        # A caster who can pray Create Food does not climb for food.
        low = self.light_low() or (self.food_low() and not self.magic.feeds(obs)) or self.out_of_cures(obs)
        if low and self.gold(obs) < SUPPLY_GOLD:
            # Nothing to buy it with: town cannot help. A level-9 Gnome Rogue
            # with no gold and its light low went up to town and straight back
            # down to DL1, over and over, for 100,000 steps (BBC build queue,
            # 2026-11-09); in the dungeon it finds gold.
            low = False
        # Deep goal: out of the strong potions with the gold for more: every
        # level-16-21 death on the first potion builds had drunk all five
        # and never went back for more (M7 queue, 2026-10-31).
        # Phase Door too: a level-19 Dwarf Warrior with neither met a Stone
        # Giant in the dark and fought it to the end (same queue).
        # Not straight back after a visit: the stores seldom stock them, and
        # characters recalled up every 2,600 steps to find none (C128 catalog
        # cycle, 2026-11-02: 38 trips, 17 strong potions and 4 Phase Doors).
        low_phase_escape = (
            self.no_escape() and self.phase <= PHASE_DRAINER_KEEP
            and not any(s in self.magic.known for s in (PHASE_DOOR, TELEPORT_SELF, PORTAL))
        )
        restock_ready = (obs.step >= self.restock_trip_after
                         or (self.no_escape() and getattr(self, "trip_had_escape", False))
                         or (low_phase_escape and getattr(self, "trip_had_phase", False))
                         or (self.life_restore_short() and getattr(self, "trip_had_life_restore", False)))
        restock = ("restock" in self.goal.tactics and self.restock_short()
                   and restock_ready
                   and self.gold(obs) >= STRONG_RESERVE * STRONG_GOLD[CSW])
        # Gear, a book and the restock are worth a trip only when Word of
        # Recall brings the character back down (recall_returns), or when
        # town is a short walk: a clvl 40 Human Paladin whose deepest level
        # was DL93 recalled home from DL21-28 for armour every 5,000 steps,
        # nothing to buy at the gold cap, and walked down from town again, for
        # hours (C64 Balrog, 2026-11-14).
        optional = self.wants_gear(obs) or self.wants_book_trip(obs) or restock
        # Before the first dive, fight stock can make Recall's return safe;
        # waiting for that return first leaves a new clvl 40 farming without it.
        balrog_stock_short = (self.balrog_bound() and self.max_dlvl < BALROG_DLVL
                              and RECALL_FROM <= obs.dlvl < BALROG_DLVL
                              and restock_ready and self.recall >= 3
                              and self.gold(obs) >= MARKET_GEAR_GOLD
                              and self.restock_needed(obs) in ("Balrog weapons", "Balrog protection", "Resist Heat")
                              and not self.balrog_ready(obs))
        balrog_resist_short = (self.balrog_bound() and self.max_dlvl == BALROG_DLVL
                               and self.resist_heat < BALROG_HEAT_POTIONS
                               and self.fire_ring_worn() and self.free_action()
                               and self.balrog_damage(obs) >= self.balrog_hp_budget(obs)
                               and obs.dlvl >= RECALL_FROM
                               and self.gold(obs) >= MARKET_GEAR_GOLD and self.recall >= 3)
        return ((low and obs.step >= self.resupply_after) or self.wants_recall(obs)
                or (optional and (obs.dlvl <= RECALL_WALK_LEVELS or self.recall_returns(obs)))
                or (restock and self.life_restore_short())   # the trip that lets Recall return
                or (restock and self.no_escape() and obs.dlvl > DRAIN_BARE_DLVL
                    and (not self.short_escape(obs) or low_phase_escape))
                or balrog_stock_short or balrog_resist_short)   # fight stock can make Recall return safely

    def recall_returns(self, obs: Observation) -> bool:
        """Word of Recall read in town comes back down: the deepest level it
        returns to is one the character may go to (or RECALL_CLIMB past it, a
        climb, or one past that with Magic Mapping to map straight to '<'), as
        the town's recall decides; else it walks down, and a town trip costs
        every level back."""
        return self.recall_keeps(obs, self.max_dlvl) or self.mapped_recall_climb(obs, self.max_dlvl)

    def mapped_recall_climb(self, obs: Observation, dlvl: int) -> bool:
        """Return to an already-set deepest level one floor past RECALL_CLIMB
        (e.g. DL42 when ready for DL39) when carrying Magic Mapping for every
        climb floor plus long and short escapes so resupply maps straight to '<'."""
        return (dlvl == self.max_dlvl
                and dlvl < BALROG_DLVL
                and self.depth_ready(obs, dlvl - (RECALL_CLIMB + 1))
                and self.mapping_scrolls >= RECALL_CLIMB + 1
                and self.short_escape(obs)
                and (self.teleports > 0 or self.wands.get(TELEPORT_STAFF, 0) > 0
                     or any(s in self.magic.known for s in (TELEPORT_SELF, PORTAL))))

    def recall_keeps(self, obs: Observation, dlvl: int) -> bool:
        """With ``dlvl`` reached, Word of Recall still comes back down
        (``recall_returns``): one rule for the town's recall and the bot's own
        hops below its depth (``way_on``), which set the deepest level."""
        deepest = max(self.max_dlvl, dlvl)
        return self.depth_ready(obs, deepest, slack=1) or self.depth_ready(obs, deepest - RECALL_CLIMB)

    def book_levels(self) -> tuple[int, ...] | None:
        """The level of each book's first spell for this class, if it buys books."""
        levels = BOOK_LEVELS.get(self.goal.klass)
        if levels is None and "class_books" in self.goal.tactics:
            levels = CASTER_BOOK_LEVELS.get(self.goal.klass)
        return levels

    def book_wanted(self, obs: Observation) -> str | None:
        """The next prayer book not carried whose first prayer the character's
        level reaches. Books bind a caster: a prayer is learned from and prayed
        from its book, so without Words of Wisdom a Priest past level 5 learned
        nothing (M5b round 18: 239 studies found "No new spells to learn", no
        book bought; maintainer, 2026-10-25)."""
        levels = self.book_levels()
        if levels is None:
            return None
        owned = self.books_owned | set(self.magic.books or ())   # bought, or picked up and listed
        return next((book for book, level in zip(books_for(self.goal.klass), levels)
                     if book not in owned and obs.clvl >= level), None)

    def wants_book_trip(self, obs: Observation) -> bool:
        """A wanted book and the gold for it: a town trip to the Temple."""
        book = self.book_wanted(obs)
        return (book is not None and obs.dlvl > 0 and obs.step >= self.book_trip_after
                and self.gold(obs) >= BOOK_GOLD.get(book, 0))

    def wants_recall(self, obs: Observation) -> bool:
        """No Word of Recall, gold for one, and no town visit lately: a trip
        to buy it. Recall is the way home from a sealed pocket (M4 §15.7
        item 1); a character that could not afford one on its last visit
        played 35,000 steps on DL1-2 and starved there in one (M5a round 2:
        about 7 such deaths)."""
        self.recall_trip_after = min(self.recall_trip_after, obs.step + RECALL_WAIT_MAX)   # a longer one saved before the cap
        # Near town with a deep level to go back to, one is not enough: the
        # way down is a read, and the way home another (recall_bounce).
        need = 2 if obs.dlvl <= RECALL_WALK_LEVELS and self.recall_bounce(obs) else 1
        return (self.recall < need and obs.dlvl > 0 and obs.step >= self.recall_trip_after
                and self.gold(obs) >= RECALL_GOLD + GEAR_RESERVE)   # and the next trip's food and potions

    def recall_bounce(self, obs: Observation) -> bool:
        """Rich, with a deepest level far below and nothing refused for a full
        pack: short of Word of Recall, straight back to town for it, the
        shops restocking on each return."""
        return (self.max_dlvl > RECALL_WALK_LEVELS + RECALL_FROM and self.gold(obs) >= MARKET_GEAR_GOLD
                and self.refused_at is None)

    def wants_gear(self, obs: Observation) -> bool:
        """Gold enough for real armour and a while since the last town visit:
        a trip to spend it. Town trips came only for food, light or Word of
        Recall, so gold piled up below (M5a: a Half-Elf on DL5 with 1,547 gold
        and AC 7; several characters visited the Armoury once in a run), and
        Creeping Coins and nagas hit low AC hardest."""
        damaged = self.armour_hits >= ARMOUR_HITS_TRIP and self.gold(obs) >= self.gear_reserve(obs) + GEAR_TRIP_GOLD
        return obs.dlvl > 0 and (damaged or (obs.step >= self.gear_trip_after and self.gold(obs) >= self.gear_trip_gold))

    def supplies_low(self) -> bool:
        return self.food_low() or self.light_low()

    def light_low(self) -> bool:
        refill = (self.oil if self.lamp else 0) + self.torches
        # The last torch is the light home: steps undercount its burn (search
        # mode spends two turns a step, an auto-rest many), and characters went
        # dark far from town with no Word of Recall (M5b round 45: five runs).
        # The way home grows with the level's area, as food_reserve's (M6).
        # Without Word of Recall the way home is every staircase up: a
        # level-23 Warrior went dark on DL20 with none and died groping DL1
        # 49,000 steps later (C128, 2026-11-06).
        climb = 0 if self.recall else CLIMB_LIGHT * max(self.trip_dlvl, self.last_dlvl or 0)
        if refill and climb and not self.lamp_packed:
            # With spares but no Recall, all the light carried must last the
            # climb: one spare torch felt plenty on DL14, and a level-18
            # Halfling went dark on the way up and hopped DL1-DL2 150,000
            # steps (C128, 2026-11-07).
            carried = self.light_left + self.torches * TORCH_TURNS + (self.oil * LAMP_TURNS if self.lamp else 0)
            return carried < (LIGHT_RESERVE + climb) * self.map_scale
        return ((self.light_left < (LIGHT_RESERVE + climb) * self.map_scale or not self.lamp)
                and not refill and not self.lamp_packed)

    def final_step(self, obs: Observation) -> bool:
        """One more staircase down completes a depth goal (round 12)."""
        return obs.dlvl + 1 == self.goal.target_dlvl and not self.goal.want_xp

    def food_reserve(self) -> float:
        """Rations to keep: deeper levels are a longer climb home (M4 round
        42: ~10 starved on DL3-8 with the flat reserve)."""
        # The deepest level of the trip, not the current one: climbing home
        # lowered the reserve under the food left and sent the bot back down,
        # one staircase each way per step (M4 round 55: ~4,000 level entries
        # per character).
        # DL1-2 are a staircase or two from town: one ration will do there
        # (M5b round 35: Dwarf Priests held below two rations by a store that
        # had one or two climbed back about 250 times a run and never went
        # deeper; the starvation deaths behind the scale were on DL3-8).
        # The way home grows with the level's area: on the 80-column ports'
        # 198x66 maps the C64's reserve starved 53 of 66 deaths, on DL1-2 (M6
        # C128 round m6a: "Faint" at death), and scaled by the width alone 4
        # of 6 (m6b): an up staircase not yet seen is a level's exploring away.
        if self.trip_dlvl <= SHALLOW_DLVL:
            return math.ceil(SHALLOW_FOOD_RESERVE * self.map_scale)
        climb = 0 if self.recall else self.trip_dlvl // FOOD_PER_DEPTH
        return math.ceil((FOOD_RESERVE + climb) * self.map_scale)

    def food_max(self) -> int:
        """Rations' worth to carry at most: eight on early, shallow trips, and
        more on a bigger map, where the way home is longer (M6: the Apple
        IIe's 198x66 levels starved Half-Trolls carrying the C64's eight)."""
        food_max = FOOD_EARLY_MAX if self.clvl < EARLY_LEVELS else FOOD_MAX
        return math.ceil(food_max * self.map_scale)

    def food_cap(self) -> int:
        """Rations to carry at most (``food_max``), as many as fit with the
        headroom kept and room for light (a torch and a flask) still free,
        never under the reserve. A clvl 11 Gnome Mage carried 17 rations
        (170 of its 390 tenths) on DL1 trips, could not buy a 2 GP torch,
        and went to town in the dark 367 times in one run, its checkpoint
        unmoved for a day (C64 Balrog, 2026-11-23)."""
        most = self.food_max()
        limit, carried = self.weight_limit(), self.carried_weight()
        if limit is None or carried is None:
            return most
        ration = item_weight(FOODS[0])
        rest = carried - int(self.food) * ration
        headroom = min(WEIGHT_HEADROOM, limit // FOOD_HEADROOM_SHARE)
        room = limit - headroom - rest - item_weight(TORCH) - item_weight(OIL)
        return max(math.ceil(self.food_reserve()) + 1, min(most, room // ration))

    def trip_food_short(self) -> bool:
        """Room for fewer than FOOD_TRIP rations (``food_cap``), the weight
        known: the rest of the load gives way to food."""
        return self.weight_limit() is not None and self.carried_weight() is not None \
            and self.food_cap() < min(FOOD_TRIP, self.food_max())

    def trip_food_room(self) -> int:
        """Tenths kept free for food at a pickup: the rations short of
        FOOD_TRIP while ``trip_food_short``, else none."""
        if not self.trip_food_short():
            return 0
        return max(0, FOOD_TRIP - math.ceil(self.food)) * item_weight(FOODS[0])

    def no_light_carried(self) -> bool:
        """No light carried at all, lit square or not: none left in the light
        worn, no spare torch, no lantern with oil (``food_cap``'s rations go
        first then; ``lightless`` is dark with nothing to light)."""
        return self.light_left <= 0 and self.torches == 0 and not (self.lamp and self.oil) and not self.lamp_packed

    def food_low(self) -> bool:
        """Below the reserve, in rations."""
        return self.no_food or self.food < self.food_reserve()

    def count_food(self, messages: str) -> None:
        if "Your backpack feels lighter." in messages:
            # A thief's touch took something (VMS: one of a stack, a whole
            # stack of missiles): the pack list sets every count again.
            self.pack_check_due = True
        if "You have no food." in messages:
            self.food = 0
            self.no_food = True
            for k in [k for k in self.restores if k.startswith("Mushroom")]:
                self.restores.pop(k, None)
            return
        mushroom = next((k for k, prefix in MUSHROOM_RESTORER_PREFIXES.items()
                         if f"You eat the {prefix}" in messages), None)
        if mushroom is not None:
            # By the message: the only food carried is eaten with no prompt.
            self.restored(mushroom)
        elif any(f"You eat the {f}" in messages for f in FOODS):   # a mushroom is no ration
            self.food = max(0, self.food - (SLIME if "Slime" in messages else 1))
            self.pack_check_due = True
        elif "You picked up" in messages:
            if any(f in messages for f in FOODS):
                self.food += SLIME if "Slime" in messages else 1
                self.no_food = False   # here, not only in eat: a prayer layer can come first
            elif any(prefix in messages for prefix in MUSHROOM_RESTORER_PREFIXES.values()):
                self.no_food = False

    def track_fear(self, messages: str) -> bool:
        """Fear as the messages report it; the last fear message on a screen
        wins. True when the screen reported fear either way."""
        afraid = max(messages.rfind("You are too afraid!"), messages.rfind("frightens you"))
        bolder = messages.rfind("You feel bolder")
        if afraid < 0 and bolder < 0:
            return False
        self.afraid = AFRAID_TURNS if afraid > bolder else 0
        return True

    def track_light(self, messages: str) -> None:
        """Light as a player follows it: rough time since it was lit, and a
        burnt-out light is gone (round 13)."""
        worn = WORN_LIGHT.search(messages)
        if "You are wearing a Brass Lantern" in messages:
            self.torches += not (self.lamp or self.dark)   # the lit torch went into the pack
            self.lamp, self.light_left, self.dark = True, LAMP_TURNS, False
        elif "You are wearing a Wooden Torch" in messages:
            self.lamp, self.light_left, self.dark = False, TORCH_TURNS, False
            self.torches = max(0, self.torches - 1)
        if worn or ("You are wearing a" in messages and self.picked_light is not None):
            # The game shows a light's fuel in charges of 30 turns. An empty
            # one never says "gone out": a lantern bought beside an empty one
            # was worn empty and the bot explored blind (M5b round 43).
            self.light_left = int(worn.group(1)) * LIGHT_CHARGE_TURNS if worn else self.picked_light
            self.dark = self.light_left == 0
            self.picked_light = None
        if "Your light is growing dim." in messages:
            # The count of steps runs long (a rest is many turns): the game's
            # warning is the truth. Searching in the dark finds little, and
            # rogues searched dark dead ends until they starved (2026-11-04).
            self.light_left = min(self.light_left, LIGHT_CHARGE_TURNS)
        if "Your light has gone out." in messages:
            # Still worn, as upstream: a lantern is refueled (the game removed
            # it until 2026-10-25), a torch is replaced.
            self.light_left, self.dark = 0, True
        if "Not using a lamp." in messages:
            self.lamp = False   # what is worn is not a lantern: stop refueling it
        if "Your lamp is refueled." in messages or "Your lamp overflows." in messages:
            self.light_left, self.dark = LAMP_TURNS, False
            self.oil = max(0, self.oil - 1)   # counted once the game confirms the flask was used
        elif "Your lamp is full." in messages:
            self.light_left = LAMP_TURNS
        if "You have no oil." in messages:
            self.oil = 0
        if "You picked up" in messages:
            self.oil += OIL in messages
            self.torches += TORCH in messages
            for name, charges in PICKED_WAND.findall(messages):
                self.wands[name] = self.wands.get(name, 0) + (int(charges) if charges else 1)
            for name in PICKED_ITEM.findall(messages):
                name = re.sub(r"^an? ", "", name)   # as the pack lists it
                if unknown_kind(name):
                    self.unknown[name] += 1
                elif name.startswith(("Potion of", "Scroll of")):
                    self.credit(name, 1)   # found: counted as bought (Cure potions, Phase Door, ...)
                elif self.jewel_better(name):
                    # A better ring or amulet: worn as one bought is (wear).
                    jewel = JEWEL_NAME.match(name.strip())
                    assert jewel is not None
                    self.gear[name] = ("jewel", (self.jewel_slot(jewel.group(2)), self.jewel_value(name)))
                    self.to_wear.append(name)
                elif (found := self.armour_resist_better(name)) is not None:
                    # Resistance armour: worn as a ring found is.
                    self.gear[name] = ("armour", found)
                    self.to_wear.append(name)
            for name, pat in MUSHROOM_PICKED:
                if (m := pat.search(messages)):
                    self.credit(name, int(m.group(1)) if m.group(1) else 1)
        for name in THIS_IS.findall(messages):
            # Identified: what it really is ("This is a Wand of Frost (5 charges).").
            if self.identifying is not None:
                self.unknown[self.identifying] = max(0, self.unknown[self.identifying] - 1)
                self.identifying = None
            self.credit(name, 1)

    def underleveled(self, obs: Observation) -> bool:
        """Readiness (§14.3 rounds 2, 18): not deeper before ``ready_level``.
        A level-1 character cannot survive one Cause Light Wounds (3d8) from a
        DL2 caster, so a player gains levels before going deeper. (A maximum
        HP bar, two of a depth's strongest spells, held level-4 Priests on DL1
        until level 6-7 and was removed in M5b round 36: maintainer, "that's
        your made up rule, doesn't make sense".)"""
        deeper = obs.dlvl + 1
        return not self.depth_ready(obs, deeper) or not self.prepared(obs, deeper)

    @staticmethod
    def life_drained_enough(obs: Observation, held: int = 0) -> bool:
        """Batch scarce doses before final training; at clvl 39, preserve new XP."""
        try:
            peak = obs.max_xp
        except (AssertionError, AttributeError):
            return True
        # Stocked (the reserve or more), at once: a clvl 39 Human Mage with
        # nine went between 5.1M and 5.3M for two hours on DL41, up to 5%
        # of its peak lying drained (C64 Balrog, 2026-11-24).
        # Graded between: four held, a clvl 39 Human Mage sat 3.2% under its
        # peak waiting for 5% (same day).
        share = max(RESTORE_LIFE_DRAIN_STOCKED,
                    RESTORE_LIFE_DRAIN * (RESTORE_LIFE_RESERVE - held) / RESTORE_LIFE_RESERVE)
        if obs.clvl == MAX_CLVL - 1 and held > 0:
            # Kills below the peak are lost when restoration returns to it.
            # All training classes refill at the Temple before running bare.
            share = RESTORE_LIFE_DRAIN_STOCKED
        return not peak or peak - obs.xp >= share * peak

    def drain_bare_too_deep(self, dlvl: int) -> bool:
        """Any character with no Restore Life Levels below DRAIN_BARE_DLVL,
        where the drainers walk (threat_ready, depth_ready). Casters too: a
        clvl 33 Dwarf Priest was drained back under its checkpoint three
        times in four hours (C64 Balrog, 2026-11-24)."""
        return (dlvl > DRAIN_BARE_DLVL and self.goal.threat_depth and self.clvl < MAX_CLVL
                and not self.restores.get(RESTORE_LIFE, 0))   # at clvl 40, the Balrog's depth is its own

    def depth_ready(self, obs: Observation, dlvl: int, slack: int = 0) -> bool:
        """The character's level is enough for ``dlvl``: the goal's margin
        (``ready_level``, less ``slack``), or as deep as it survives
        (``threat_ready``). Every depth check asks this one, so the rules
        cannot pull apart: under the old margin alone, resupply climbed from
        DL36 and town refused Word of Recall down to DL37, so level-37
        Priests walked down from DL1 and recalled up from DL16 for light, over
        and over (C64 Balrog, 2026-11-09)."""
        if self.drain_bare_too_deep(dlvl):
            # Before the margin too: a clvl 33 Half-Elf Warrior with none
            # played DL29-30 under the margin alone, met six kinds of drainer
            # there and was drained again (C64 Balrog, 2026-11-24).
            return False
        level = ready_level(dlvl, self.goal.ready_margin, self.goal.ready_taper)
        if self.goal.threat_depth and level >= MAX_CLVL:
            # Past the margin's reach (DL37 and on for three levels over),
            # the top level is no reason to go deeper: at clvl 40 every depth
            # passed, and DL40's Ancient Multi-Hued Dragon breathes 693 at a
            # ~400-HP Priest (maintainer, 2026-11-10: the level rules were
            # "arbitrary"). What it survives decides, then the Balrog dive.
            return self.threat_ready(obs, dlvl) or self.balrog_dive(obs, dlvl)
        return obs.clvl >= level - slack or self.threat_ready(obs, dlvl)

    def balrog_dive(self, obs: Observation, dlvl: int) -> bool:
        """Down past what could kill in one breath, as a player does: level
        by level, with a way out in the pack, Detect Evil on arrival
        (``scout``) and leaving a level whose creature could kill in one
        breath (``leave_deadly``) rather than waiting to outgrow DL40's
        breathers, which a Priest never does. At the top level, for the
        Balrog only, once ready for it (``balrog_ready``): not ready, a clvl
        40 Priest farming DL49 detected an Ancient Multi-Hued Dragon, read
        Word of Recall and was breathed on for 693 from full HP (C64 Balrog,
        2026-11-11); it has nothing to gain there, the ring is bought.
        Never past DL50: below, the Balrog is there all the same with worse
        beside it, and ready clvl 40 Priests dived on to DL70 and DL100,
        their mana spent, and died to it (2026-11-11)."""
        escape = self.recall or self.teleports or self.wands.get(TELEPORT_STAFF, 0) > 0
        if not (self.goal.threat_depth and escape) or obs.clvl < DIVE_FROM_CLVL:
            return False
        return dlvl <= BALROG_DLVL and self.balrog_ready(obs)

    def balrog_ready(self, obs: Observation) -> bool:
        """The Balrog's worst turn, through the resistance worn
        (``lasting``), is short of BREATH_LETHAL of full HP: a player meets
        it with fire resistance on. Two clvl 40 Priests with two Rings of
        Speed and none dived to DL64 and DL53, and its fire breath did
        ~1,000 at 405 HP, once seen and once unseen (C64 Balrog,
        2026-11-11). Until then the top level stays as deep as it survives
        (``threat_ready``) and buys a Ring of Resist Fire (``jewel_value``).

        And Free Action worn, against its Hold Person: a clvl 40 Priest
        without it was held and breathed on to death in three of seven
        fights in an hour (C64 Balrog, 2026-11-12; maintainer: fix it)."""
        kind = knowledge.kinds_by_name().get(BALROG)
        if kind is None:
            return True
        if kind in knowledge.paralyzer_kinds() and not self.free_action():
            return False
        # Both fire resistances, the ring's and Resist Heat's, as a Priest
        # goes down, and enough to kill it with (balrog_damage). Three clvl
        # 40 Rogues with the ring alone, no Resist Heat and two attack wands
        # took its breath at 333 twice a turn and died within minutes of
        # each dive, one healing with a 15-HP spell (C64 Balrog, 2026-11-14).
        if self.resist_heat < BALROG_HEAT_POTIONS or self.balrog_damage(obs) < self.balrog_hp_budget(obs):
            return False
        if (self.goal.klass not in ("priest", "paladin")
                and not any(s in self.magic.known for s in (HOLY_WORD, HEAL))
                and self.strong.get(HEALING, 0) < HEALING_RESERVE):
            return False
        # By the ring alone unless the timer is sustained (balrog_ready_burst):
        # through Resist Heat too with the timer kept up only from nearly full
        # mana, two clvl 40 Priests at 322 and 362 HP died four times on DL50
        # in 90 minutes, the Balrog first breathing 333 through the ring with
        # the timer down (maintainer, 2026-11-23).
        return self.balrog_ready_burst(obs) < BREATH_LETHAL * obs.mhp

    def balrog_hp_budget(self, obs: Observation) -> int:
        """Health to overcome: Drain Mana heals six HP per stolen MP. A
        Rogue's unused bar, or a Mage's replenished bars, can feed it."""
        bars = MAGE_DRAIN_BARS if self.goal.klass == "mage" else int(self.goal.klass == "rogue")
        return BALROG_HP + (6 * self.magic.mana(obs)[1] * bars if bars else 0)

    def balrog_damage(self, obs: Observation) -> float:
        """What one fight can do to the Balrog, counted as a player counts it
        before going down: Orb of Draining's full bars ((3d6 + level) doubled
        on the evil, once more for each Restore Mana), each attack wand's
        charges at its average, and BALROG_SHOT_HITS of the launcher's
        shots. A Rogue learns no attack spell (core/6502/spell_class_data.s:
        rogue_spell_level 99 for each): its wands and bolts are its Orb.

        A fighter's blows too, in the turns the fight leaves after those
        (``balrog_turns``): counted at nothing, no Warrior or Rogue was ever
        ready, and in a night no character past level 40 went down to it
        (C64 Balrog, 2026-11-15)."""
        total, actions = 0.0, 0
        orb = self.magic.known.get(ORB)
        if orb is not None and orb.level <= obs.clvl and orb.mana > 0:
            casts = (self.magic.mana(obs)[1] // orb.mana) * (1 + self.restore_mana)
            total += casts * 2 * (10.5 + obs.clvl)
            actions += casts
        spell = self.balrog_spell(obs)
        if orb is None and spell is not None:
            # A Mage's bars as the Orb's: the spell doing most a turn
            # through the Balrog's resistance, each Restore Mana another bar.
            name, each = spell
            per_bar = self.magic.mana(obs)[1] // self.magic.known[name].mana
            casts = per_bar * (1 + self.restore_mana)
            if self.goal.klass == "mage":
                # Drain Mana removes casting mana as well as healing the boss.
                casts = min(max(0, casts - MAGE_DRAIN_BARS * per_bar), max(0, math.floor(self.balrog_turns(obs) - self.restore_mana)))
            total += casts * each * (BALROG_SPELL_HITS if self.goal.klass == "mage" else 1.0)
            actions += casts
        charges = {wand: self.wands.get(wand, 0) for wand in ATTACK_WANDS}
        total += sum(n * self.balrog_hurt(wand, ATTACK_WANDS[wand]) for wand, n in charges.items())
        actions += sum(charges.values())
        if self.launcher is not None:
            ammo, mult, _ = LAUNCHERS[self.launcher]
            total += self.ammo * mult * AMMO_AVERAGE[ammo] * BALROG_SHOT_HITS
            actions += self.ammo
        blows = self.balrog_melee(obs)
        if blows > 0:
            turns = self.balrog_turns(obs)
            return max(total + blows * max(0.0, turns - actions), self.balrog_melee_path(obs, turns))
        return total

    def balrog_melee_path(self, obs: Observation, turns: float) -> float:
        """Expected damage if a melee fighter skips weak bolts/wands and fights
        primarily with melee blows (plus only wands beating one turn of melee)."""
        blows = self.balrog_melee(obs)
        if blows <= 0:
            return 0.0
        total = blows * turns
        used = 0.0
        wand_dmg = sorted(((self.balrog_hurt(w, ATTACK_WANDS[w]), self.wands.get(w, 0)) for w in ATTACK_WANDS),
                          reverse=True)
        for each, n in wand_dmg:
            if n > 0 and each > blows:
                take = min(float(n), max(0.0, turns - used))
                total += take * (each - blows)
                used += take
        return total

    def balrog_spell(self, obs: Observation, castable: bool = False) -> tuple[str, float] | None:
        """The Mage attack known at this level (``castable``: with the mana
        for it now) doing most a cast to the Balrog, and that damage: an
        element it breathes a quarter (MON-034), as Fire Ball on its fire."""
        best: tuple[str, float] | None = None
        for name, damage in MAGE_ATTACKS.items():
            known = self.magic.known.get(name)
            if known is None or known.level > obs.clvl or known.mana <= 0:
                continue
            if castable and not self.magic.can(obs, name):
                continue
            each = self.balrog_hurt(name, damage)
            if best is None or each > best[1]:
                best = (name, each)
        return best

    def restore_mana_reserve(self, obs: Observation | None = None) -> int:
        """Potions of Restore Mana to carry: RESTORE_MANA_RESERVE, and for a
        Mage enough bars of its best spell for the fight health budget,
        including Drain Mana healing and stolen bars, at most RESTORE_MANA_MAX. Without an
        observation (a pickup), keep the last calculated reserve."""
        if obs is None:
            return getattr(self, "mana_reserve_seen", RESTORE_MANA_RESERVE)
        if ORB in self.magic.known:
            return RESTORE_MANA_RESERVE
        spell = self.balrog_spell(obs)
        top = self.magic.mana(obs)[1]
        if spell is None or top <= 0:
            return RESTORE_MANA_RESERVE
        per_bar = (top // self.magic.known[spell[0]].mana) * spell[1]
        if self.goal.klass == "mage":
            per_bar *= BALROG_SPELL_HITS
        if per_bar <= 0:
            return RESTORE_MANA_RESERVE
        bars = math.ceil(self.balrog_hp_budget(obs) / per_bar)
        # A Mage also replaces the bars stolen by Drain Mana.
        potions = bars + (MAGE_DRAIN_BARS if self.goal.klass == "mage" else 0) - 1
        self.mana_reserve_seen = min(RESTORE_MANA_MAX, max(RESTORE_MANA_RESERVE, potions))
        return self.mana_reserve_seen

    @staticmethod
    def spell_hurt(name: str, damage: float, creature: Creature) -> float:
        """A spell's or wand's damage to ``creature`` by its element
        (eff_scale_elem_damage): double to one hurt by it, a quarter to one
        that breathes it. A clvl 39 Mage judged DL39 by its blows alone and
        hunted none of its dragons (C64 Balrog, 2026-11-24)."""
        element = SPELL_ELEMENTS.get(name)
        if element is None:
            return damage
        key = (creature.glyph, creature.level)
        if element in knowledge.hurt_kinds().get(key, frozenset()):
            return damage * 2
        breath = knowledge.breath_by_name().get(creature.name) if creature.name else None
        if breath is None:
            breath = knowledge.breath_info().get(key, (0, frozenset(), 0))
        if element in breath[1]:
            return damage / 4
        return damage

    def spell_kills(self, obs: Observation, creature: Creature) -> bool:
        """The mana now holds enough of the best castable Mage-book attack
        (spell_hurt, spare) to kill ``creature`` by its lore HP, within
        SPELL_KILL_CASTS casts: a clvl 37 Half-Elf Ranger counted 25 Lightning
        Bolts (13.5 each) against a Mature White Dragon and died to its breath
        and an Ancient Green Dragon's together (C64 Balrog, 2026-11-25)."""
        hp = strength_of(creature)[0]
        mp = self.magic.mana(obs)[0]
        for name, damage in MAGE_ATTACKS.items():
            if self.magic.spare(obs, name):
                hurt = self.spell_hurt(name, damage, creature)
                casts = min(mp // max(self.magic.known[name].mana, 1), SPELL_KILL_CASTS)
                if hurt > 0 and hp <= hurt * casts:
                    return True
        return False

    def spell_damage(self, obs: Observation, creature: Creature) -> float:
        """The most a castable Mage-book attack does to ``creature`` a turn
        (spell_hurt), with the mana for the heal and escape kept (spare)."""
        return max((self.spell_hurt(n, d, creature) for n, d in MAGE_ATTACKS.items() if self.magic.spare(obs, n)),
                   default=0.0)

    def melee_kills(self, obs: Observation, creature: Creature) -> bool:
        """Deep melee/hybrid hunter (HUNT_CLVL+ on threat_depth): its weapon
        blows and hit chance beat ``creature``'s lore HP and AC (``fight_odds``
        under ``FIGHT_ODDS``) and its worst breath is survivable (doubled when
        carrying no Potion of Healing and no Heal/Holy Word)."""
        if not (self.goal.threat_depth and obs.clvl >= HUNT_CLVL and self.goal.klass in MELEE_KLASSES):
            return False
        breathers = knowledge.breath_info()
        doubled = (not self.strong.get(HEALING, 0)
                   and not any(s in self.magic.known for s in (HOLY_WORD, HEAL))
                   and (creature.glyph, creature.level) in breathers)
        burst = self.turn_burst(creature, obs, lasting=True) * (2 if doubled else 1)
        if burst >= BREATH_LETHAL * obs.mhp:
            return False
        return self.fight_odds(creature, obs) <= FIGHT_ODDS

    @staticmethod
    def balrog_hurt(name: str, damage: float) -> float:
        """A spell's or wand's damage to the Balrog: a quarter of an element
        it breathes (MON-034: eff_scale_elem_damage, ball_target_damage)."""
        kind = knowledge.kinds_by_name().get(BALROG)
        breathes = knowledge.breath_info().get(kind, (0, frozenset(), 0))[1] if kind else frozenset()
        return damage / 4 if SPELL_ELEMENTS.get(name) in breathes else damage

    def invuln_reserve(self, obs: Observation | None = None) -> int:
        """Potions of Invulnerability to carry: INVULN_RESERVE, and for a
        caster or fighter as many as its attacks need to finish the Balrog
        (``balrog_damage``): at 230 a turn against its 11 a turn, a clvl 40
        Warrior's 650 HP and healing last three turns, each potion 14."""
        if obs is None:
            return INVULN_RESERVE
        if self.goal.klass == "mage":
            spell = self.balrog_spell(obs)
            if spell is not None:
                name, damage = spell
                per_bar = self.magic.mana(obs)[1] // self.magic.known[name].mana
                if per_bar > 0:
                    casts = math.ceil(self.balrog_hp_budget(obs) / (damage * BALROG_SPELL_HITS))
                    actions = casts + math.ceil(casts / per_bar) + MAGE_DRAIN_BARS - 1
                    short = max(0.0, actions - self.balrog_turns(obs))
                    return min(INVULN_MAX, max(INVULN_RESERVE,
                        self.extra[INVULNERABILITY] + math.ceil(short / INVULN_TURNS)))
            return INVULN_RESERVE
        if self.goal.klass not in MELEE_KLASSES:
            return INVULN_RESERVE
        blows = self.balrog_melee(obs)
        short = self.balrog_hp_budget(obs) - self.balrog_damage(obs)
        if blows <= 0 or short <= 0:
            return min(self.extra[INVULNERABILITY], INVULN_MAX) if short <= 0 else INVULN_RESERVE
        melee_short = max(0.0, self.balrog_hp_budget(obs) - self.balrog_melee_path(obs, self.balrog_turns(obs)))
        return min(INVULN_MAX, max(INVULN_RESERVE, self.extra[INVULNERABILITY] + math.ceil(melee_short / (blows * INVULN_TURNS))))

    def jewel_bonus(self, kind: str) -> int:
        """The bonus of the rings worn of ``kind`` ("Increase Damage",
        "Increase To-Hit", including "Slaying"), both hands."""
        bonus = 0
        for name in self.jewel_names.values():
            match = JEWEL_NAME.match(name.strip())
            if match is None:
                continue
            ring_kind = match.group(3)
            if ring_kind == kind or (ring_kind == "Slaying" and kind in ("Increase Damage", "Increase To-Hit")):
                group = match.group(5) if kind == "Increase Damage" and match.group(5) is not None else match.group(4)
                bonus += int(group or 0)
        return bonus

    def balrog_melee(self, obs: Observation) -> float:
        """A fighter's expected melee damage a turn on the Balrog: blows and
        dice with the rings' damage on each blow, times the chance to hit its
        AC (``knowledge.hit_chance``; a to-hit point is 3 skill). Nothing for
        a Priest or a Mage, whose fight is prayers and spells (balrog_fight)."""
        if self.goal.klass not in MELEE_KLASSES:
            return 0.0
        name, to_dam = self.weapon
        own = knowledge.strength_by_name().get(BALROG)
        if own is None:
            return 0.0
        score = self.melee_score(name, to_dam + self.jewel_bonus("Increase Damage"), obs)
        skill = self.melee_skill(name, obs) + 3 * self.jewel_bonus("Increase To-Hit")
        return score * knowledge.hit_chance(skill, own[1])

    def balrog_turn_damage(self, obs: Observation) -> float:
        """The Balrog's expected damage a turn of the bot's, fire resisted as
        worn and carried (``burst_now``, lasting): its moves a turn, each a
        breath or spell at its casting rate (``knowledge.spell_rate``), else
        its blows' dice (``knowledge.attacks``). The worst turn
        (``turn_burst``) decides when to stand; this one how long."""
        kind = knowledge.kinds_by_name().get(BALROG)
        if kind is None:
            return 0.0
        rate = knowledge.spell_rate().get(kind, 0.0)
        spell = self.burst_now(kind, obs, True, frozenset(), BALROG)
        blows = sum(dice * (sides + 1) / 2 for _, dice, sides in knowledge.attacks().get(kind, ()))
        return max(1.0, self.moves().get(kind, 1.0)) * (rate * spell + (1 - rate) * blows)

    def balrog_turns(self, obs: Observation) -> float:
        """Turns a fight with the Balrog lasts at its expected damage
        (``balrog_turn_damage``): the HP and healing worth its drinking turn,
        and INVULN_TURNS for each Potion of
        Invulnerability, which it cannot hurt."""
        each = self.balrog_turn_damage(obs)
        if each <= 0:
            return 0.0
        potions = {CLW: self.clw, **self.strong}
        healing = sum(n * max(0.0, min(POTION_HEAL[k], obs.mhp) / each - 1) for k, n in potions.items())
        return max(0.0, obs.mhp / each + healing) + self.extra[INVULNERABILITY] * INVULN_TURNS

    def ammo_reserve(self) -> int:
        """Shots to carry: AMMO_RESERVE, and a stack once Balrog-bound, where
        they are part of what it is killed with (balrog_damage)."""
        return BALROG_AMMO if self.balrog_bound() else AMMO_RESERVE

    def balrog_preparing(self) -> bool:
        """At clvl 39-40 on the Balrog goal: collect the ring and Resist Heat stack before clvl 40."""
        return self.goal.threat_depth and self.clvl >= BALROG_PREP_CLVL

    def balrog_bound(self) -> bool:
        """At the top level on a goal that goes on to the Balrog."""
        return self.goal.threat_depth and self.clvl >= MAX_CLVL

    def fire_ring_worn(self) -> bool:
        """Lasting fire resistance worn: a ring (MON-029: Lordly too), or
        armour of Resist (MON-027)."""
        return "fire" in self.worn_resists or "fire" in self.jewel_resists()

    def threat_ready(self, obs: Observation, dlvl: int) -> bool:
        """A human's depth past the margin (maintainer, 2026-11-08: "be like a
        real human player", replacing 2026-11-02's three levels over each
        depth for the Balrog goal): from THREAT_DEPTH_FROM, only where no
        native creature's worst turn (a fast breather's two breaths, divided
        by the resistance it wears and the speed it has) is BREATH_LETHAL of
        its full HP. Not tied to its own level since 2026-11-10 (maintainer:
        "it seems arbitrary"). A level-37 Half-Troll Priest farmed DL34
        for 235 experience a kill (DL40's natives: 1,808); there DL37 is its
        depth (a Mature Red Dragon's 160), not DL38 (an Ancient White
        Dragon's 468) until a Ring of Resist Cold cuts that to 156."""
        if not self.goal.threat_depth or obs.clvl < THREAT_DEPTH_FROM:
            return False
        if not self.short_escape(obs):
            # A breather's reach is left at once or not at all: Word of
            # Recall takes 15-35 turns. Two clvl 36-37 Half-Orc Warriors with
            # Free Action went to DL37 with no Phase Door or teleport, an
            # Ancient Blue Dragon came to them, and each fought it to the
            # last breath (C64 Balrog, 2026-11-12). The margin decides then.
            return False
        if dlvl >= BALROG_DLVL:
            # The Balrog is on every level from here (catalog_place_win_
            # creature) and no native's breath says so: its levels are
            # balrog_dive's alone. A clvl 40 Half-Troll Priest at 806 HP with
            # Free Action passed every depth, walked to DL94, recalled to
            # DL100 and met it with 1 mana (C64 Balrog, 2026-11-12).
            return False
        # Natives OUT_OF_DEPTH deeper too: clvl 31 Warriors at 256-289 HP
        # took DL37 (a Mature Red Dragon's 160), met Ancient Blue Dragons of
        # DL39 there and died 16 times in 30 minutes (C64 Balrog, 2026-11-11;
        # maintainer: count them). With Free Action worn, natives only
        # (OUT_OF_DEPTH_FREE), tried: the margin's DL40 Ancient Multi-Hued
        # Dragon holds every clvl 36-39 character at DL37, a big kill ~400
        # experience against DL38-39's 1,500-2,500 (maintainer, 2026-11-22:
        # "the bots should go lower. don't play it safe! HUNT!"), but on
        # DL39 sixteen runs were drained 5 times a run-hour (2% each, VMS
        # mon$drain_life) and netted -21k experience a run-hour: back to the
        # margin until drainers are fought at range and left.
        if self.drain_bare_too_deep(dlvl):
            # A fighter with no Restore Life Levels: not where the strong
            # drainers walk (Banshees and Forest Wights from DL24, Ghosts
            # from DL31). Warriors and Rangers drained 10% within 7 minutes of
            # each checkpoint restart on DL37 (C64 Balrog, 2026-11-23); at
            # DL32 clvl 33-34 Warriors still were, five to seven hours without
            # a checkpoint (2026-11-24). The margin decides.
            return False
        if self.free_action():
            # As a player judges it (maintainer, 2026-11-24: "we are being
            # overly cautious about the HP max to go hunting ... they might
            # run away"): one breath of the depth's natives survived from full,
            # then away (leave_deadly on sight), not a fast breather's two plus
            # its blows under 90% of the HP. Not past a breath that kills from
            # full, seen coming or not: allowed DL40-43 for detecting it, five
            # clvl 38-40 characters at 392-443 HP died there to the Ancient
            # Multi-Hued Dragon's one breath in ten minutes, three waiting for
            # Word of Recall (C64 Balrog, 2026-11-24).
            return self.native_single(obs, dlvl) < obs.mhp
        return self.native_exchange(obs, dlvl + self.out_of_depth()) < BREATH_LETHAL * obs.mhp

    def native_single(self, obs: Observation, dlvl: int) -> int:
        """One breath or spell, the worst of the creatures native to ``dlvl``
        or shallower, as the worn resistance leaves it (no second breath, no
        blows: survived from full, the next turn is the escape)."""
        return max((self.burst_now(key, obs, True, frozenset(), "")
                    for key in knowledge.spell_burst() if key[1] <= dlvl), default=0)

    def sees_ahead(self, obs: Observation) -> bool:
        """Detect Monsters or Detect Evil known at its level: what breathes is
        seen before it is met (scout), and left (leave_deadly)."""
        known = self.magic.known
        return any(s in known and known[s].level <= obs.clvl for s in (DETECT_MONSTERS, DETECT_EVIL))

    def out_of_depth(self) -> int:
        """Natives this much deeper counted (threat_ready): none with Free
        Action and Restore Life Levels carried, the drains that made DL39
        cost more than its kills undone by the potion. A clvl 39 Human Mage
        at 352 HP with six of them farmed DL37 at 41k experience an hour,
        44 hours short of clvl 40; DL39's natives do 240 to it, DL40's
        Ancient Multi-Hued Dragon 693 (C64 Balrog, 2026-11-24)."""
        if not self.free_action():
            return OUT_OF_DEPTH
        return 0 if self.restores.get(RESTORE_LIFE, 0) else OUT_OF_DEPTH_FREE

    def balrog_fight_on(self, obs: Observation) -> bool:
        """On the Balrog's levels with it in view or within BALROG_NEAR_STEPS
        of it (balrog_fight's sighting): the battle the session records."""
        seen = self.level.balrog_seen
        return obs.dlvl >= BALROG_DLVL and seen is not None and obs.step - seen <= BALROG_NEAR_STEPS

    def short_escape(self, obs: Observation) -> bool:
        """Out of a breather's reach at once: a Phase Door or Teleportation
        scroll, a Staff of Teleportation with charges, or Phase Door,
        Teleport Self or Portal known at the character's level."""
        if self.phase or self.teleports or self.wands.get(TELEPORT_STAFF, 0) > 0:
            return True
        known = self.magic.known
        return any(s in known and known[s].level <= obs.clvl for s in (PHASE_DOOR, TELEPORT_SELF, PORTAL))

    def mana_klass(self) -> bool:
        """A class with mana: all but the Warrior (Rogues and Rangers cast
        from the Mage's books, Paladins from the Priest's)."""
        return self.goal.klass not in (None, "warrior")

    def free_action(self) -> bool:
        """Free Action worn (PFLAG_FREE_ACT): the Amulet of the Magi, or a
        Defender weapon wielded (pf_ego_table, since 2026-11-11)."""
        return "Magi" in self.jewel_names.get("Amulet", "") or self.weapon[0].endswith("(Defender)")

    def native_exchange(self, obs: Observation, dlvl: int) -> int:
        """The worst exchange with a creature native to ``dlvl`` or
        shallower. Without Free Action, a melee round on top of its breath
        or spells, and HELD_TURNS more rounds when it can paralyse (Hold
        Person or a paralysing blow): clvl 32 Warriors at 330 HP took DL37
        (an Ancient White Dragon's 234 short of 297), were breathed on, held
        and bitten to death, a dozen an hour (C64 Balrog, 2026-11-12;
        maintainer: "1a", count the melee and the paralysis). With Free
        Action, the breath alone, as before."""
        if self.free_action():
            return self.native_burst(obs, dlvl)
        held = knowledge.paralyzer_kinds()
        attacks = knowledge.attacks()
        worst = 0
        for key in set(knowledge.spell_burst()) | set(attacks):
            if key[1] > dlvl:
                continue
            melee = sum(n * sides for _, n, sides in attacks.get(key, ())) * max(1.0, self.moves().get(key, 1.0))
            rounds = 1 + (HELD_TURNS if key in held else 0)
            worst = max(worst, int(self.turn_burst(Creature(*key), obs, lasting=True) + melee * rounds))
        return worst

    def native_burst(self, obs: Observation, dlvl: int) -> int:
        """The worst turn of spells or breath of any shipped creature native
        to ``dlvl`` or shallower, as the character's worn resistance leaves it."""
        return max((self.turn_burst(Creature(glyph, level), obs, lasting=True)
                    for glyph, level in knowledge.spell_burst() if level <= dlvl), default=0)

    def too_strong(self, creature: Creature, obs: Observation) -> bool:
        """Monster lore, before any fight: far more HP or armour than the
        character can wear down at its level (M4 rounds 52-62: nagas, orcs,
        skeleton orcs and coins killed most characters that fought them).
        Only for goals that hunt for experience: a diving character is
        outmatched nearly everywhere, and running from all of it halved
        reach_dl10 (M4 round 64 A/B: 13 of 40 against 22 of 40)."""
        return self.goal.want_xp and self.lore_strong(creature, obs)

    def lore_strong(self, creature: Creature, obs: Observation) -> bool:
        hp, ac = strength_of(creature)
        if self.spell_kills(obs, creature) or self.melee_kills(obs, creature):
            # Its spells or deep melee wear it down whatever its armour/HP: the
            # flat HP/AC caps judged a clvl 39 fighter's DL39 dragons out of
            # reach (C64 Balrog, 2026-11-24 / 2026-11-27).
            return self.fight_odds(creature, obs) > FIGHT_ODDS
        return (hp > STRONG_HP_BASE + STRONG_HP_PER_LEVEL * obs.clvl
                or ac > STRONG_AC_BASE + STRONG_AC_PER_LEVEL * obs.clvl
                or self.fight_odds(creature, obs) > FIGHT_ODDS)

    def danger(self, pos: Pos, view: View, obs: Observation, *, spells: bool = True) -> float:
        """Danger (maintainer, 2026-11-03): the most
        damage every creature in view could do to ``pos`` in the next turn.
        Melee at its maximum (dice x sides, no hit chance) from a creature
        beside ``pos``, times its moves a turn (core/6502/monster_ai.s: a fast one
        acts twice); one two squares off only when it is fast enough to step
        in and still strike. Below clvl 20 a breeder's counts 2.5 times. Each
        caster's biggest spell, scaled by how often it casts: x0.4 under
        11%, x0.6 under 26%, x0.8 under 51%."""
        total = sum(self.creature_danger(c, chebyshev(at, pos), obs, spells=spells)
                    for at, c in view.creatures.items() if chebyshev(at, pos) <= DANGER_RANGE)
        return min(total, DANGER_CAP)

    def creature_danger(self, c: Creature, d: int, obs: Observation, *, spells: bool = True) -> float:
        """One creature's part of ``danger``, ``d`` squares from the square."""
        key = (c.glyph, c.level)
        m = self.motion.moves_for(c, self.speed_steps())
        melee = sum(n * sides for _, n, sides in knowledge.attacks().get(key, ()))
        hit = melee * max(1.0, m) if d <= 1 else melee * (m - 1) if d == 2 and m >= 2 else 0.0
        if obs.clvl < 20 and key in knowledge.breeder_kinds():
            hit *= 2.5
        burst = knowledge.spell_burst()
        if spells and d >= 1 and key in burst:
            r = knowledge.spell_rate().get(key, 1.0)
            hit += burst[key] * (0.4 if r < 0.11 else 0.6 if r < 0.26 else 0.8 if r < 0.51 else 1.0)
        return hit

    def perilous(self, view: View, obs: Observation) -> set[Pos]:
        """Squares beside or one step from a creature in view whose melee
        danger exceeds PERILOUS of HP: paths avoid them while another way
        exists."""
        near = {(x + dx, y + dy) for x, y in view.creatures for dx in range(-2, 3) for dy in range(-2, 3)}
        bound = PERILOUS * max(obs.hp, 1)
        return {p for p in near if view.inside(*p) and p not in view.creatures
                and self.danger(p, view, obs, spells=False) > bound}

    def caution(self, obs: Observation, view: View) -> Decision | None:
        """Caution after healing, retreat and phasing (maintainer,
        2026-11-03): below ESCAPE_LEVEL, danger over half the HP takes the
        up stairs underfoot. Danger over CAUTION_BACK of HP from creatures
        that are all slower than the player backs away one step, to the
        safest square that is not beside a creature, not within two of a
        faster one, has at most CAUTION_SAFER of the danger here and, while
        healthy, is not the square of two steps ago (no stepping back and
        forth). Off once STALL_STEPS pass with no progress."""
        if obs.dlvl == 0 or not view.creatures or self.level.since_progress >= STALL_STEPS:
            return None
        hp = max(obs.hp, 1)
        here = self.danger(view.pos, view, obs)
        if here <= CAUTION_BACK * hp:
            return None
        if obs.clvl < ESCAPE_LEVEL and here > CAUTION_ESCAPE * hp and view.type_at(*view.pos) == TYPE_STAIRS_UP:
            return Decision(ord("<"), "caution", f"danger {here:.0f} at HP {obs.hp}: up the stairs")
        steps = self.speed_steps()
        near = [c for p, c in view.creatures.items() if chebyshev(p, view.pos) <= 2 and not self.stationary(c)]
        if not near or any(not self.motion.has_cadence(c) or self.motion.moves_for(c, steps) >= 1 for c in near):
            # Only from creatures slower than the player: one as fast follows
            # each step back and keeps biting while the player never strikes,
            # and no player backs off a Kobold a square at a time (2026-11-03:
            # without a leash, half the early deaths had backed away so).
            return None
        faster = {p for p, c in view.creatures.items() if self.motion.moves_for(c, steps) > 1}
        earlier = self.positions[-3] if len(self.positions) >= 3 and obs.hp >= CAUTION_HOLD * obs.mhp else None
        ups = view.stairs_up()
        best: tuple[float, int, int] | None = None
        for (dx, dy), key in sorted(DIRS.items()):
            sq = (view.pos[0] + dx, view.pos[1] + dy)
            if sq == earlier or not view.passable(*sq, avoid_monsters=True) or sq in view.hazards:
                continue
            if any(chebyshev(sq, m) <= 1 for m in view.creatures) or any(chebyshev(sq, m) <= 2 for m in faster):
                continue
            there = self.danger(sq, view, obs)
            if there > CAUTION_SAFER * here:
                continue
            free = min((chebyshev(sq, u) for u in ups), default=0)   # ties: nearer the way up
            if best is None or (there, free) < best[:2]:
                best = (there, free, key)
        if best is None:
            return None
        return Decision(best[2], "caution", f"danger {here:.0f} at HP {obs.hp}: back away to {best[0]:.0f}")

    def drainer_contact(self, view: View) -> bool:
        """Adjacent drainers, including invisible ones named by a melee attack."""
        messages = self.seen_messages.rsplit("You feel disoriented.", 1)[-1]
        return (any(chebyshev(p, view.pos) == 1 and self.drainer(c) for p, c in view.creatures.items())
                or any(name in knowledge.drainer_names() for name in DRAIN_BLOW.findall(messages)))

    def avoid_drainer(self, obs: Observation, view: View) -> Decision | None:
        """Step or teleport away from an adjacent XP drainer before casting."""
        if (obs.dlvl == 0 or not self.goal.threat_depth or obs.clvl < RESTORE_LIFE_LEVEL
                or (self.balrog_bound() and obs.dlvl >= BALROG_DLVL) or self.level.since_progress >= STALL_STEPS):
            return None
        adj = [p for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1 and self.drainer(c)]
        if not adj and not self.drainer_contact(view):
            return None
        steps = self.speed_steps()
        if adj and all(self.motion.has_cadence(view.creatures[p]) and self.motion.moves_for(view.creatures[p], steps) < 1 for p in adj):
            earlier = self.positions[-3] if len(self.positions) >= 3 else None
            here = self.danger(view.pos, view, obs)
            best: tuple[float, int, int] | None = None
            for (dx, dy), key in sorted(DIRS.items()):
                sq = (view.pos[0] + dx, view.pos[1] + dy)
                if sq == earlier or not view.passable(*sq, avoid_monsters=True) or sq in view.hazards:
                    continue
                if any(chebyshev(sq, m) <= 1 for m in view.creatures):
                    continue
                there = self.danger(sq, view, obs)
                if there > here:
                    continue
                dist = min(chebyshev(sq, p) for p in adj)
                cand = (there, -dist, key)
                if best is None or cand < best:
                    best = cand
            if best is not None:
                return Decision(best[2], "caution", "drainer beside: step back")
        phase_spell = next((s for s in (PHASE_DOOR, PORTAL) if self.magic.can(obs, s)), None)
        can_phase = phase_spell is not None
        if self.afraid and (not can_phase or "Your spell fails." in self.seen_messages):
            if self.phase > 1 and obs.step >= self.blind_until:
                self.picking, self.listed = PHASE, False
                self.level.phased = obs.step
                return Decision(ord("R"), "phase", "afraid beside drainer: read Phase Door")
            far = self.far_escape(obs, "afraid beside drainer")
            if far is not None:
                return far
        if (adj and not can_phase and self.goal.klass in MELEE_KLASSES and not self.afraid
                and self.restores.get(RESTORE_LIFE, 0) > 0):
            name, to_dam = self.weapon
            score = self.melee_score(name, to_dam + self.jewel_bonus("Increase Damage"), obs)
            skill = self.melee_skill(name, obs) + 3 * self.jewel_bonus("Increase To-Hit")
            if score > 0 and all(
                    0 < hp <= 40 and 5 * hp <= 2 * score * knowledge.hit_chance(skill, ac)
                    for hp, ac in (strength_of(view.creatures[p]) for p in adj)):
                return None
        if (self.phase > PHASE_DRAINER_KEEP and self.level.drainer_phases < DRAINER_PHASE_CAP
                and obs.step >= self.blind_until
                and (not can_phase or "Your spell fails." in self.seen_messages)):
            self.picking, self.listed = PHASE, False
            self.level.phased = obs.step
            self.level.drainer_phases += 1
            return Decision(ord("R"), "phase", "drainer beside: read Phase Door")
        if can_phase:
            self.level.phased = obs.step
            return Decision(*self.magic.pray(phase_spell, f"drainer beside: cast {phase_spell}"))
        if self.phase and (self.phase <= PHASE_DRAINER_KEEP or self.level.drainer_phases >= DRAINER_PHASE_CAP) \
                and obs.dlvl >= HUNT_DLVL and not self.walking_down(obs):
            self.level.scum = True
        if (self.teleports + self.wands.get(TELEPORT_STAFF, 0) > 2
                and obs.dlvl >= HUNT_DLVL and not self.walking_down(obs)):
            far = self.far_escape(obs, "drainer beside")
            if far is not None:
                self.level.scum = True
                return far
        return None

    def prepared(self, obs: Observation, dlvl: int) -> bool:
        """Ready for ``dlvl`` beyond character level (maintainer,
        2026-11-03): the class row's maximum HP and level, two cure
        potions from DL3, Word of Recall from DL5."""
        row = PREPARED.get(PREPARED_ROW.get(self.goal.klass or "", "warrior"), PREPARED["warrior"])
        for depth, mhp, clvl in row:
            # The HP floor is for a character still early for the depth: a
            # level-8 Gnome Mage with 28 of the Mage's 30 for DL2 could not
            # level on DL1 to reach it and hopped town-DL1 for 100,000 steps
            # (Plus/4 build queue, 2026-11-09). Well past it, the level speaks.
            hp_short = obs.mhp < mhp and obs.clvl < dlvl + PREPARED_HP_WAIVE
            if dlvl >= depth and (hp_short or obs.clvl < clvl):
                return False
        if dlvl >= PREPARED_CURES_DLVL and self.clw + sum(self.strong.values()) < PREPARED_CURES:
            return False
        return not (dlvl >= PREPARED_RECALL_DLVL and not self.recall)

    def fight_odds(self, creature: Creature, obs: Observation) -> float:
        """Turns this character needs to kill ``creature`` over the turns it
        needs to kill the character, by the lore: the weapon's blows and
        dice at the character's strength (``melee_score``) and its chance to
        hit the creature's armour, against the creature's attacks and their
        chance to hit the character's armour. Above 1, the character dies
        first. The M4 thresholds judge the creature by character level alone,
        so a Human or Halfling Warrior met DL5 nagas the Half-Troll's
        strength could fight (M5a: 50 of 141 deaths)."""
        hp, ac = strength_of(creature)
        if not hp:
            return 0.0
        mine = self.melee_score(*self.weapon, obs) * knowledge.hit_chance(self.melee_skill(self.weapon[0], obs), ac)
        # A caster fights with its spells: a clvl 39 Mage's Fire Ball (49)
        # against its blows left every DL39 dragon "too strong" (C64 Balrog,
        # 2026-11-24; maintainer: "hunt like a human would").
        mine = max(mine, self.spell_damage(obs, creature))
        damage = lambda c: self.incoming(c, obs)
        own = damage(creature)
        if not own:
            return 0.0
        # Everything else beside the player hits too while this one is
        # fought: one pile of a Creeping Coins nest at a time looked an easy
        # fight each, and three together killed a Human from 82 HP (M5a
        # round 8: 12 coin deaths).
        others = list(self.adjacent)
        if creature in others:
            others.remove(creature)
        theirs = own + sum(damage(c) for c in others)
        if not theirs:
            return 0.0
        if mine <= 0:
            return float("inf")
        return (hp / mine) / (max(obs.hp, 1) / theirs)

    def incoming(self, c: Creature, obs: Observation) -> float:
        """Damage a turn ``c`` is expected to do by the lore, each attack's
        dice against its chance to hit the character's armour, times its
        moves a turn at the player's lasting speed: a Black Mamba (fast,
        4d4 poison) bites twice without a speed ring, and 45
        characters at clvl 12-18 fought one at half its damage and drank
        their potions beside it until they died (M7 queue, 2026-11-02)."""
        match = STATUS_AC.search(obs.rows[23])
        armour = int(match.group(1)) if match else 0
        tohit = knowledge.attack_tohit()
        return self.motion.moves_for(c, self.speed_steps()) * sum(
            dice * (sides + 1) / 2
            * knowledge.hit_chance((tohit[kind] if kind < len(tohit) else 0) + 3 * c.level, armour)
            for kind, dice, sides in knowledge.attacks().get((c.glyph, c.level), ()))

    @staticmethod
    def spell_threat(view: View) -> int:
        """The most the casters in view can do with one spell each (the
        lore): Novice Mages and Priests come in twos, and two casts in one
        step did 31 to a Human Priest at 22 HP (M5b round 54)."""
        burst = knowledge.spell_burst()
        return sum(burst.get((c.glyph, c.level), 0) for c in view.creatures.values())

    def under_blow(self, obs: Observation, view: View) -> bool:
        """Within one turn's worst melee from the creatures beside the
        character (the lore's dice, each at its maximum): a 12-HP Priest at
        6 HP beside a Kobold (1d6) kept fighting with four potions and the
        next bite killed it (M5b round 52; QUAFF_HP waits for 3)."""
        attacks, steps = knowledge.attacks(), self.speed_steps()
        worst = sum(max(1.0, self.motion.moves_for(c, steps)) * dice * sides
                    for c in self.adjacent for _, dice, sides in attacks.get((c.glyph, c.level), ()))
        return 0 < obs.hp <= worst and obs.hp < obs.mhp

    def under_spell(self, obs: Observation, view: View) -> bool:
        """Hurt into reach of a caster's biggest spell in view: a level-4
        Dwarf Priest went back for a Novice Mage at 16 HP and one Cause Light
        Wounds (3d8) did 19; a Novice Priest's did 13 and then 19 (M5b round 44)."""
        return obs.hp < obs.mhp and obs.hp <= SPELL_MARGIN * self.spell_threat(view)

    def outmatched(self, creature: Creature, obs: Observation) -> bool:
        """Too strong by the lore, for any goal, yet unable to keep up with
        a walking player and with no spell or breath to shoot one: leave the
        level rather than meet it (M4 rounds 71-74: nagas, normal speed with
        20% random moves, killed 8-10 of ~20 reach_dl10 characters that died,
        fought to the end; walking away alone sent explore back to them)."""
        return (self.outpaced(creature) and not self.slow(creature, by_glyph=True)
                and not knowledge.casts(creature.glyph, creature.level) and self.lore_strong(creature, obs))

    def dangerous(self, creature: Creature, obs: Observation) -> bool:
        """``outmatched``; and on the deep goal below ``DEEP_DLVL``, any creature
        the lore says kills the character first (``fight_odds`` over 1), even
        one as fast as a walk: a level is left on sight of it, and it is fled
        and phased from at any HP. Giants at walking speed killed nine
        characters on DL15-20, fought to the end with Cure Light Wounds
        (M7 queue, 2026-10-31)."""
        return self.outmatched(creature, obs) or (
            "dangerous" in self.goal.tactics and obs.dlvl >= DEEP_DLVL and not self.stationary(creature)
            and self.fight_odds(creature, obs) > 1.0)

    def drainer(self, creature: Creature) -> bool:
        """Its blows drain experience (knowledge.drainer_names, from the
        catalog before any touch; or one that has touched, DRAIN_BLOW)."""
        if creature.name:
            # Saved brains may have blamed every attacker on a drain screen.
            if knowledge.uses_catalog() and creature.name in knowledge.creature_levels():
                return creature.name in knowledge.drainer_names()
            return creature.name in knowledge.drainer_names() or creature.name in self.drainers
        return (creature.glyph, creature.level) in knowledge.drainer_kinds()

    def engageable(self, creature: Creature, obs: Observation) -> bool:
        reward = knowledge.experience().get(creature.name)
        if self.hunting_deep(obs) and reward is not None and reward < obs.clvl:
            return False   # integer XP is zero: no pursuit or hunting-floor timer reset
        # Never closed with: a drainer's touch takes 2% of the experience. On
        # a deeper level sixteen clvl 36-39 runs were drained 13 times a
        # run-hour as hunt walked them into its reach (C64 Balrog,
        # 2026-11-22); ranged attacks (Orb, wands) still take it.
        return (not self.avoided(creature) and not self.stationary(creature) and not self.drainer(creature)
                and (creature.glyph not in self.tough_glyphs(obs)
                     or self.spell_kills(obs, creature) or self.melee_kills(obs, creature))
                and not self.too_strong(creature, obs)
                and (not self.slow(creature, by_glyph=True) or self.coins_worth_it(creature, obs))
                and creature.level <= obs.clvl + 2
                and (creature.glyph, creature.level) not in knowledge.breeder_kinds())   # never hunted: they multiply

    def coins_worth_it(self, creature: Creature, obs: Observation) -> bool:
        """Never: Creeping Coins drop their gold when killed (MON-014), but
        their poison touch lingers and a nest corners a character that
        fights one pile. M5a rounds 6-10 fought them below fight odds 0.5
        with no gain (coin deaths 9, 9, 12, 11), and walking away again lifted
        Elf ``clvl10`` from 16 to 18 (focused round 12). Kept as the one place
        to change that policy."""
        return False

    def stationary(self, creature: Creature) -> bool:
        """Never moves (jellies, molds, …; §14.3 round 9): walk around it,
        never fight it. It only hurts a player who stands next to it."""
        return self.motion.is_stationary(creature)

    def slow(self, creature: Creature, by_glyph: bool = False) -> bool:
        """Slower than the player: walked away from. Nameless, by kind, or by
        glyph (every creature drawn so) when ``by_glyph``."""
        return self.motion.is_slow(creature, by_glyph=by_glyph)

    def outpaced(self, creature: Creature) -> bool:
        """A walking player outpaces it."""
        return self.motion.is_outpaced(creature)

    @staticmethod
    def fragile(creature: Creature) -> bool:
        """At most 4 hit points: one blow."""
        if creature.name:
            return creature.name in knowledge.fragile_names()
        return creature.glyph in knowledge.fragile_glyphs()

    @staticmethod
    def avoided(creature: Creature) -> bool:
        """Never meleed in passing: an eye whose gaze paralyses (the Floating
        Eye). Nameless, any 'e', as before; of the Phase 5 eyes only the
        Floating Eye paralyses (molds that paralyse stay walked around)."""
        if creature.name:
            return creature.glyph in AVOID_GLYPHS and creature.name in knowledge.touch_paralyzers()
        return creature.glyph in AVOID_GLYPHS

    # -- layers ---------------------------------------------------------------------

    def hazards(self, view: View) -> set[Pos]:
        """Creatures that never move, in view or remembered on this level."""
        return set(self.level.stationary) | {p for p, c in view.creatures.items() if self.stationary(c)}

    def town_escape(self, obs: Observation, view: View) -> Decision | None:
        """Hurt by a town creature that is still beside the character: the
        down staircase loses it. Fought to the end, a Battle-Scarred Veteran
        killed a level-2 Dwarf Priest and a Mean-Looking Mercenary a level-9
        Human one (M5b round 48)."""
        beside = [p for p in view.creatures if chebyshev(p, view.pos) == 1]
        if not beside or obs.hp >= RETREAT_HP * obs.mhp or self.recalling:
            return None   # waiting for Word of Recall, stairs would undo the trip: fight
        if view.type_at(*view.pos) == TYPE_STAIRS_DN:
            return Decision(ord(">"), "retreat", "hurt by a town creature: take the stairs down")
        step = view.step_toward(view.stairs_down(), avoid_monsters=True)
        if step is None or step == (0, 0):
            return None
        return Decision(DIRS[step], "retreat", "hurt by a town creature: walk to the stairs down")

    def retreat(self, obs: Observation, view: View) -> Decision | None:
        """Escape by stairs (a fresh level loses the creature) when either
        badly hurt with a creature close, or not at full strength with one in view.

        A monster that steps into contact cannot attack that turn, so moving
        toward the stairs costs nothing while it follows. With no stairs known,
        running is pointless: fight on.
        """
        if obs.dlvl == 0:
            return self.town_escape(obs, view)
        threats = self.threats(view)
        # A retreat keeps going while what it ran from may still be there,
        # unseen (dark at two squares with a torch): stopping the turn nothing
        # hit sent explore straight back to it (M4 rounds 46b-47: a Green Naga
        # in the dark, coins).
        unseen = self.unseen_attack or (
            self.level.retreat_to is not None
            and obs.step < max(self.level.unseen_until, self.level.near_until))
        close = unseen or any(chebyshev(p, view.pos) <= 2 for p in threats)
        tough = self.tough_glyphs(obs)
        near = [view.creatures[p] for p in threats if chebyshev(p, view.pos) <= 2]
        flee_hp = 2.0 if any(self.dangerous(c, obs) for c in near) else \
            HUNT_HP if any((c.glyph in tough and not self.spell_kills(obs, c) and not self.melee_kills(obs, c))
                           or self.too_strong(c, obs) for c in near) else RETREAT_HP
        badly_hurt = close and obs.hp < flee_hp * obs.mhp
        # Once fled, fled: a retreat under way goes on to its stairs while
        # the HP is short of hunting strength, the creature in view or not.
        # Stopped when it dropped out of sight, explore walked back toward
        # it hurt: three runs for the stairs in four were broken off, and a
        # character near the stairs (where they succeed) died far less
        # (2026-11-03 traces).
        committed = self.level.retreat_to is not None and obs.hp < HUNT_HP * obs.mhp
        if obs.dlvl == 0 or not (threats or unseen or committed) or (
                not committed and not badly_hurt and obs.hp >= HUNT_HP * obs.mhp and not (self.afraid and close)):
            self.level.retreat_to, self.level.retreat_path = None, set()
            self.level.retreat_failed = False
            return None
        # Afraid of something faster that keeps hitting: no melee, and it
        # follows a runner anyway, so any staircase is the way out, and
        # running costs nothing it would not take anyway (M4 round 35:
        # Poltergeist fear stacks +3 a hit and never wore off).
        trapped = self.afraid and close and (self.chased or unseen)
        down_ok = self.deeper_ok(obs) or trapped
        here = view.type_at(*view.pos)
        if here == TYPE_STAIRS_UP:
            return Decision(ord("<"), "retreat", "hurt with a creature close: take the up stairs")
        if here == TYPE_STAIRS_DN and down_ok:
            return Decision(ord(">"), "retreat", "hurt with a creature close: take the down stairs")
        steps = self.speed_steps()
        fast_near = "fight_fast" in self.goal.tactics and any(
            self.motion.moves_for(c, steps) >= 2.0 for c in near)
        if ((self.chased or fast_near) and not self.unseen_attack or self.level.retreat_failed) and not self.afraid:
            # A fast creature close follows a runner whether or not it struck
            # this turn: a level-16 Gnome Rogue ran from a Black Mamba on the
            # turns it missed, and drank five potions dying on the way (M7).
            # A visible faster attacker, or running did not work: fight
            # (rounds 14, 16). An unseen one cannot be fought: run (round 21).
            return None
        stairs = view.stairs_up() | (view.stairs_down() if down_ok else set())
        if self.level.retreat_to not in stairs:
            # Commit to one staircase (round 16): switching between two as
            # creatures come into view let followers catch up at each turn.
            self.level.retreat_to = next(
                (s for s in sorted(stairs, key=lambda s: chebyshev(s, view.pos))
                 if view.step_toward({s}, avoid_monsters=True, doors=False) is not None), None)
        stairs = {self.level.retreat_to} if self.level.retreat_to else set()
        step = None
        if stairs:
            step = (view.step_toward(stairs, avoid_monsters=True, doors=False, keep_clear=True)
                    or view.step_toward(stairs, avoid_monsters=True, doors=False))
            if step is not None and step != (0, 0):
                target = (view.pos[0] + step[0], view.pos[1] + step[1])
                if any(chebyshev(target, p) <= 1 for p in view.creatures) and \
                        any(chebyshev(view.pos, p) > 1 for p in view.creatures):
                    step = None   # the only way out runs into contact: fight instead
        if step is None:
            # Out of food, walking away from a slow creature only meets it
            # again on the way to the stairs: fight through (M5a round 2: 7
            # characters starved stepping between the two).
            # Never away from the blocker clear_way went to kill: it undid
            # each step toward it (2026-11-06: two C128 games, a ','). Nor
            # from the rest of its mass while it is in view: a worm mass is
            # many, and stepping off from the others undid the approach 100
            # times (2026-11-07: C64 and Apple II build queue, a level-30
            # Balrog Warrior on DL2).
            if self.out_of_food() or self.level.clear_target in view.creatures:
                return None
            return self.walk_away(view, threats - {self.level.clear_target})
        ranged = any(knowledge.casts(c.glyph, c.level) for c in view.creatures.values())
        if not (self.afraid or self.unseen_attack) and ranged:
            far = view.path_steps({self.level.retreat_to}, avoid_monsters=True, doors=False)
            if far is not None and far > RETREAT_RANGE:
                # Running that far gives a caster free shots: stand and fight
                # what can be fought instead (round 28, seed 1001). A melee
                # creature that follows spends its turns catching up (M4
                # round 34: seed 1014 fought a Black Naga to the death).
                self.standing = True
                return None
        if self.level.retreat_from == view.pos:
            self.level.retreat_stuck += 1
            if self.level.retreat_stuck >= RETREAT_STUCK:
                # Steps that leave the bot where it stood are no retreat:
                # blind, a level-37 Priest's view of a Sorcerer and an Ant Lion
                # went stale, and 40 steps toward the stairs bumped into them
                # from 155 HP to death without Portal or a potion, afraid so
                # retreat_failed was passed over (C64 Balrog, 2026-11-09).
                # Let the escapes (phase) act instead.
                return None
        else:
            self.level.retreat_from, self.level.retreat_stuck = view.pos, 0
        self.level.retreat_path.add(view.pos)
        if (view.pos[0] + step[0], view.pos[1] + step[1]) in self.level.retreat_path and not trapped:
            # Doubling back: creatures block every way to the stairs in turn (round 16).
            self.level.retreat_failed = True
            return None
        # A retreat begun runs to the stairs: a follower out of the light
        # for NEAR_STEPS ended it, and auto-rest waited for a Large Brown
        # Snake or a centipede to catch up (M5f baseline: ~17 deaths, one
        # Elf Ranger bitten at each of three rests on the way).
        self.level.near_until = max(self.level.near_until, obs.step + NEAR_STEPS)
        return Decision(DIRS[step], "retreat", "hurt: run for the nearest stairs")

    def crowded(self, obs: Observation, view: View) -> Decision | None:
        """On a staircase with several creatures close (a Creeping Coins nest
        beside the arrival stairs), take the stairs either way: a fresh level
        beats fighting a crowd, and a down staircase leads straight to an up
        one (M4 round 88: seed 1017 walked off its stairs into a coin nest)."""
        here = view.type_at(*view.pos)
        if obs.dlvl == 0 or here not in (TYPE_STAIRS_UP, TYPE_STAIRS_DN):
            return None
        if self.recalling and obs.dlvl == 1 and here == TYPE_STAIRS_UP:
            return None   # ascending to town leaves Word of Recall live and yanks to max_dlvl
        close = [c for p, c in view.creatures.items()
                 if chebyshev(p, view.pos) <= CROWD_RANGE and not self.stationary(c)]
        if len(close) >= CROWD_COUNT:
            key = ord("<") if here == TYPE_STAIRS_UP else ord(">")
            return Decision(key, "retreat", f"{len(close)} creatures close: take the stairs")
        # One creature the character would lose to, closing on the stairs it
        # stands on: a fresh level beats the fight (M5b round 4: level-1
        # Priests and Paladins, 14-16 HP, died to DL1 Kobolds 16 times). Up,
        # or down only when deeper is fine.
        strong = [c for c in close if self.lore_strong(c, obs)]
        if strong and (here == TYPE_STAIRS_UP or self.deeper_ok(obs)):
            key = ord("<") if here == TYPE_STAIRS_UP else ord(">")
            return Decision(key, "retreat", f"'{strong[0].glyph}' too strong: take the stairs")
        return None

    def shun(self, obs: Observation, view: View) -> Decision | None:
        """Early (``EARLY_LEVELS``), a creature the character would lose to
        (``lore_strong``) is not met at all: from a staircase take it, or walk
        to a staircase it can reach before the creature. About four runs a
        suite died at level 1-2 on DL1, mostly to Kobolds the lore already
        called too strong, which the crowd rule only escapes within three
        squares of the stairs (M5b rounds 36b-41: 15-17 such deaths a round)."""
        if obs.dlvl == 0 or obs.clvl >= EARLY_LEVELS:
            return None
        strong = {p: c for p, c in view.creatures.items()
                  if not self.stationary(c) and self.lore_strong(c, obs)}
        if not strong:
            return None
        nearest, pos = min((chebyshev(p, view.pos), p) for p in strong)
        glyph = strong[pos].glyph
        here = view.type_at(*view.pos)
        if here == TYPE_STAIRS_UP or (here == TYPE_STAIRS_DN and self.deeper_ok(obs)):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "retreat",
                            f"'{glyph}' too strong while early: take the stairs")
        if nearest < 2:
            return None   # already in contact: fight or the hurt retreat decides
        stairs = view.stairs_up() | (view.stairs_down() if self.deeper_ok(obs) else set())
        steps = view.path_steps(stairs, avoid_monsters=True) if stairs else None
        if steps is None or steps >= nearest:
            return None
        return self.move(view, view.step_toward(stairs, avoid_monsters=True), "retreat",
                         f"'{glyph}' too strong while early: walk to the stairs")

    def out_of_food(self) -> bool:
        return self.no_food or self.food <= 0

    def walk_away(self, view: View, threats: set[Pos], *, known_slow: bool = False) -> Decision | None:
        """No stairs to run for, but every close threat is slower than the
        player: step away from them (M4 round 35: seed 1008 fought a nest of
        Creeping Copper Coins down to 3 HP). ``known_slow``: the caller has
        judged them slow by name (M5f)."""
        close = {p for p in threats if chebyshev(p, view.pos) <= 2}
        # One that never moves (a mold) is the slowest of all: a level-26
        # Gnome Warrior, too afraid to strike, stood beside a Green Mold and a
        # Yellow Worm mass searching until the mold killed it (C128 Balrog
        # queue, 2026-11-05). Out of its reach is away from it for good.
        still = {p for p in close if self.stationary(view.creatures[p])}
        moving = close - still
        # By kind, not glyph: an Iron Golem is slow and a Ghoul drawn the
        # same is not, so a level-25 Halfling fought a golem it could not
        # hurt to the death, no stairs known (M8, 2026-11-02).
        if not close or (not known_slow and any(not self.slow(view.creatures[p]) for p in moving)):
            return None
        here = min(chebyshev(p, view.pos) for p in close)
        here_moving = min((chebyshev(p, view.pos) for p in moving), default=99)
        in_reach = any(chebyshev(p, view.pos) <= 1 for p in still)
        best = None
        for (dx, dy), key in DIRS.items():
            x, y = view.pos[0] + dx, view.pos[1] + dy
            if view.passable(x, y, avoid_monsters=True):
                far = min(chebyshev(p, (x, y)) for p in close)
                clear = not any(chebyshev(p, (x, y)) <= 1 for p in still)
                far_moving = min((chebyshev(p, (x, y)) for p in moving), default=99)
                if (far > here or (in_reach and clear and far_moving >= here_moving)) \
                        and (best is None or (clear, far) > best[0]):
                    best = ((clear, far), key)
        return None if best is None else Decision(best[1], "retreat", "walk away from a slower creature")

    def look(self, obs: Observation, view: View) -> Decision | None:
        """Look at the nearest unidentified glyph that is first on one of the
        eight lines from the player (free: no game turn). Once per spot."""
        skip_transit = self.walking_down(obs) and self.gold(obs) >= MARKET_GEAR_GOLD
        for pos, glyph in sorted(view.unknown.items(), key=lambda kv: chebyshev(kv[0], view.pos)):
            if (skip_transit and glyph != "!" and not (self.book_next is not None and glyph == "?")) \
                    or not view.on_screen(pos):
                continue
            step = self.line_to(view, pos)
            if step is None or (view.pos, pos) in self.level.looked:
                continue
            between = {(view.pos[0] + step[0] * i, view.pos[1] + step[1] * i)
                       for i in range(1, chebyshev(pos, view.pos))}
            if between & set(self.items_seen):
                # A look reports the first thing on the line: an identified
                # item in front would be named instead (M4 round 86: seed 1005
                # filed a White Mushroom patch as "a Rock" and stood beside it).
                continue
            self.level.looked.add((view.pos, pos))
            self.pending = DIRS[step]
            self.pending_look = (pos, glyph)
            self.look_cursor, self.look_steps, self.look_message = None, 0, ""
            return Decision(KEY_LOOK, "look", f"identify '{glyph}' at {pos}")
        return None

    @staticmethod
    def line_to(view: View, target: Pos, *, missile: bool = False) -> tuple[int, int] | None:
        """Unit step toward ``target`` when it is the first thing a look along
        that line would reach (only known floor in between). A ``missile`` (a
        bolt, shot or flask) also needs ``target`` itself open: a creature on
        a secret door, drawn in the wall, stops one short, as VMS
        ``fire_bolt`` strikes only on ``fopen`` squares. A level-1 Elf Mage
        cast 14 Magic Missiles at a Kobold standing in a secret door beside it
        and died there (M5f round 10, seed 1012)."""
        if missile and view.type_at(*target) not in WALKABLE_TYPES and view.type_at(*target) != UNKNOWN:
            return None
        dx, dy = target[0] - view.pos[0], target[1] - view.pos[1]
        if (dx, dy) == (0, 0) or not (dx == 0 or dy == 0 or abs(dx) == abs(dy)):
            return None
        step = ((dx > 0) - (dx < 0), (dy > 0) - (dy < 0))
        x, y = view.pos[0] + step[0], view.pos[1] + step[1]
        while (x, y) != target:
            if (x, y) in view.creatures or (x, y) in view.unknown or view.type_at(x, y) != 0:
                return None
            x, y = x + step[0], y + step[1]
        return step

    def swat(self, obs: Observation, view: View) -> Decision | None:
        """A fragile creature that never moves (a mushroom patch, 1 HP) beside
        the player dies to one blow; walking past it means a paralysing spore
        at every step (M4 round 36: seed 1020 near stairs ringed with them).
        So does a weak Floating Eye (VMS: 3d6 HP): beside it the player is
        paralysed again every turn whether or not it is attacked, and other
        creatures feed meanwhile (M4 round 78: seeds 1026, 1040 fought
        Creeping Coins beside an eye until dead)."""
        if obs.dlvl == 0 or self.afraid:
            return None
        if "swat_yield" in self.goal.tactics and obs.hp < QUAFF_HP * obs.mhp and (
                self.clw or any(self.strong.values())):
            # ``quaff`` first: a level-15 Half-Elf Mage swatted a Bloodshot Eye
            # from 56 HP to death holding fifteen potions (M7 queue, 2026-10-31).
            return None
        bound = STRONG_HP_BASE + STRONG_HP_PER_LEVEL * obs.clvl
        for pos, creature in sorted(view.creatures.items()):
            if chebyshev(pos, view.pos) != 1:
                continue
            if (self.stationary(creature) and self.fragile(creature)) or (
                    self.avoided(creature)
                    and strength_of(creature)[0] <= bound):
                self.last_attack = (pos, creature.glyph)
                return Decision(DIRS[(pos[0] - view.pos[0], pos[1] - view.pos[1])], "fight",
                                f"swat the '{creature.glyph}' beside the player")
        return None

    def throw(self, obs: Observation, view: View) -> Decision | None:
        """Fear blocks melee, not throwing: throw a Flask of Oil (2d6) at the
        nearest creature in line (round 22). The lantern keeps one flask unless
        spare torches back it up (M4 round 35). Before running (M4 round 32):
        a fast attacker follows a runner.

        Not afraid, a flask beyond the lantern's reserve goes at a creature
        worth one (``OIL_WORTH_HP`` by the lore) while it approaches, 2 to
        ``THROW_RANGE`` squares off: damage before it reaches the player, for
        characters whose melee is weak (M5a)."""
        if obs.dlvl == 0:
            return None
        early = obs.clvl < EARLY_LEVELS
        # Early, flasks are the weak character's best attack: the lantern
        # keeps one, and an adjacent foe is burnt rather than meleed when a
        # flask beats the weapon. Round 37 did this at every level: 12 deaths
        # at level 1-3 against 15-17 in the rounds around it, but about 20
        # flasks thrown a run drained the gold and food later (M5b round 41).
        reserve = EARLY_LANTERN_OIL if early else OIL_RESERVE
        keep = (1 if self.lamp and not self.torches else 0) if self.afraid else \
            (reserve if self.lamp or self.lamp_packed else 0)
        if self.oil <= keep:
            return None
        for pos in sorted(self.threats(view), key=lambda p: chebyshev(p, view.pos)):
            creature = view.creatures[pos]
            step = self.line_to(view, pos, missile=True)
            if step is None or chebyshev(pos, view.pos) > THROW_RANGE or self.stationary(creature):
                continue
            if not self.afraid and not self.worth_oil(creature, obs):
                continue
            if not self.afraid and chebyshev(pos, view.pos) < 2 and not (early and self.melee_weak(obs)):
                continue
            self.picking, self.listed, self.pending = OIL, False, DIRS[step]
            self.aimed = (pos, creature.glyph)
            why = "afraid" if self.afraid else "approaching"
            return Decision(KEY_THROW, "throw", f"{why}: throw oil at '{creature.glyph}'")
        return None

    @staticmethod
    def undead(creature: Creature) -> bool:
        """Undead by the lore: the Wand of Drain Life does nothing to it."""
        return (creature.name in knowledge.undead_names() if creature.name
                else (creature.glyph, creature.level) in knowledge.undead_kinds())

    def devices(self, obs: Observation, view: View) -> Decision | None:
        """A fight's staffs and wands, as a player uses them on what is too
        strong for blows alone: the Staff of Speed first (twice the blows,
        the escapes too), the Staff of Dispel Evil while a strong evil
        creature is in view, a Wand of Slow Monster once at each such
        creature in line. Clvl 31 Warriors meleed Ancient Blue and White
        Dragons on DL36-38 to the death, aiming a wand 22 times in a game
        and fighting 5,787 (C64 Balrog, 2026-11-11; maintainer: "warriors
        should be using magic items like wands and staves")."""
        if obs.dlvl == 0:
            return None
        strong = [(pos, c) for pos, c in view.creatures.items()
                  if not self.stationary(c) and (self.lore_strong(c, obs) or self.dangerous(c, obs))
                  and chebyshev(pos, view.pos) <= FIRE_RANGE]
        if not strong:
            return None
        if not self.hasted and self.wands.get(SPEED_STAFF, 0) > 0:
            self.picking, self.listed, self.last_aimed = SPEED_STAFF, False, SPEED_STAFF
            return Decision(KEY_USE, "device", f"'{strong[0][1].glyph}' too strong for blows: use the {SPEED_STAFF}")
        evil = [c for _, c in strong if (c.name in knowledge.evil_names() if c.name
                                         else (c.glyph, c.level) in knowledge.evil_kinds())]
        if evil and self.wands.get(DISPEL_STAFF, 0) > 0:
            self.picking, self.listed, self.last_aimed = DISPEL_STAFF, False, DISPEL_STAFF
            return Decision(KEY_USE, "device", f"evil '{evil[0].glyph}' in view: use the {DISPEL_STAFF}")
        if self.wands.get(SLOW_WAND, 0) > 0:
            for pos, c in sorted(strong, key=lambda pc: chebyshev(pc[0], view.pos)):
                step = self.line_to(view, pos, missile=True)
                if step is None or (c.glyph, c.level, c.name) in self.level.slowed:
                    continue
                self.level.slowed.add((c.glyph, c.level, c.name))
                self.picking, self.listed, self.pending, self.last_aimed = SLOW_WAND, False, DIRS[step], SLOW_WAND
                self.aimed = (pos, c.glyph)
                return Decision(KEY_AIM, "device", f"aim the {SLOW_WAND} at '{c.glyph}'")
        hurt = obs.hp < RETREAT_HP * obs.mhp
        for wand, marked, when in ((CONFUSE_WAND, self.level.confused, True), (SLEEP_WAND, self.level.slept, hurt)):
            if not when or self.wands.get(wand, 0) <= 0:
                continue
            for pos, c in sorted(strong, key=lambda pc: chebyshev(pc[0], view.pos)):
                step = self.line_to(view, pos, missile=True)
                if step is None or (c.glyph, c.level, c.name) in marked:
                    continue
                marked.add((c.glyph, c.level, c.name))
                self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
                self.aimed = (pos, c.glyph)
                return Decision(KEY_AIM, "device", f"aim the {wand} at '{c.glyph}'")
        if len(strong) >= 2 and obs.step >= self.level.area_staff_after:
            staff = next((s for s in (SLOW_STAFF, SLEEP_STAFF) if self.wands.get(s, 0) > 0), None)
            if staff is not None:
                self.level.area_staff_after = obs.step + AREA_STAFF_STEPS
                self.picking, self.listed, self.last_aimed = staff, False, staff
                return Decision(KEY_USE, "device", f"{len(strong)} strong in view: use the {staff}")
        beside = sum(1 for p in self.threats(view) if chebyshev(p, view.pos) == 1)
        if (beside >= 2 and obs.hp < QUAFF_HP * obs.mhp and self.wands.get(DESTRUCTION_STAFF, 0) > 0
                and not (self.phase or self.teleports or self.wands.get(TELEPORT_STAFF, 0))):
            self.picking, self.listed, self.last_aimed = DESTRUCTION_STAFF, False, DESTRUCTION_STAFF
            return Decision(KEY_USE, "device", f"{beside} beside at HP {obs.hp}/{obs.mhp}, no escape: "
                                               f"use the {DESTRUCTION_STAFF}")
        return None

    def support_staffs(self, obs: Observation, view: View) -> Decision | None:
        """The healing and curing staffs when the potions are gone, and Detect
        Invisible after an unseen attack (the item audit, 2026-11-18)."""
        if obs.dlvl == 0:
            return None
        if obs.hp < QUAFF_HP * obs.mhp and not self.clw and self.wands.get(CURE_STAFF, 0) > 0:
            self.picking, self.listed, self.last_aimed = CURE_STAFF, False, CURE_STAFF
            return Decision(KEY_USE, "device", f"HP {obs.hp}/{obs.mhp}, no potion: use the {CURE_STAFF}")
        if self.poisoned and not self.neutralize and self.wands.get(CURING_STAFF, 0) > 0 \
                and obs.step >= self.level.cure_after:
            self.level.cure_after = obs.step + AREA_STAFF_STEPS
            self.picking, self.listed, self.last_aimed = CURING_STAFF, False, CURING_STAFF
            return Decision(KEY_USE, "device", f"poisoned: use the {CURING_STAFF}")
        if self.unseen_attack and self.wands.get(DETECT_INVIS_STAFF, 0) > 0 \
                and obs.step >= self.level.detect_invis_after:
            self.level.detect_invis_after = obs.step + UNSEEN_STEPS
            self.picking, self.listed, self.last_aimed = DETECT_INVIS_STAFF, False, DETECT_INVIS_STAFF
            return Decision(KEY_USE, "device", f"attacked unseen: use the {DETECT_INVIS_STAFF}")
        return None

    def scout_staffs(self, obs: Observation, view: View) -> Decision | None:
        """The scouting staffs once a level with nothing close, Door/Stair
        Location while no staircase is known, as a player reads a new level
        (the item audit, 2026-11-18)."""
        if obs.dlvl == 0 or self.unseen_attack or self.close_threats(obs, view):
            return None
        wanted = list(SCOUT_STAFFS)
        if not (view.stairs_up() | view.stairs_down()):
            wanted.append(STAIRS_STAFF)
        staff = next((s for s in wanted if self.wands.get(s, 0) > 0 and s not in self.level.staffs_used), None)
        if staff is None:
            return None
        self.level.staffs_used.add(staff)
        self.picking, self.listed, self.last_aimed = staff, False, staff
        return Decision(KEY_USE, "scout", f"scout the level: use the {staff}")

    def aim(self, obs: Observation, view: View) -> Decision | None:
        """An attack wand at a creature in line (maintainer, 2026-11-04):
        one too strong for melee, a dangerous one, or any while hurt, and for
        a caster whatever its spells cannot spare the mana for. The wand that
        kills in the fewest shots, the weakest of those (the big ones wait).
        After ``invoke``: a Mage's spells come first while the mana lasts."""
        wands = [w for w in ATTACK_WANDS if self.wands.get(w, 0) > 0]
        if obs.dlvl == 0 or not wands:
            return None
        mana_out = (self.goal.klass != "rogue" and self.magic.caster(obs)
                    and not any(self.magic.spare(obs, n) for n in MAGE_ATTACKS))
        saving_wands = (self.balrog_bound() and obs.clvl >= MAX_CLVL
                        and obs.dlvl < BALROG_DLVL and self.goal.klass != "mage")
        for pos in sorted(self.threats(view), key=lambda p: chebyshev(p, view.pos)):
            creature = view.creatures[pos]
            step = self.line_to(view, pos, missile=True)
            if step is None or chebyshev(pos, view.pos) > FIRE_RANGE or self.stationary(creature):
                continue
            breeders = knowledge.breeder_kinds()
            if (creature.glyph, creature.level) in breeders:
                if saving_wands and obs.hp >= RETREAT_HP * obs.mhp:
                    continue
                # A bolt on one breeder is a charge spent on what breeds back
                # (Blue Worm masses, lice: 2026-11-04); a ball on a clump of
                # them is what the ball is for (maintainer, 2026-11-04).
                clump = sum(1 for p, c in view.creatures.items()
                            if (c.glyph, c.level) in breeders and chebyshev(p, pos) <= 2)
                balls = [w for w in wands if w in BALL_WANDS]
                if clump < BALL_BREEDERS or not balls:
                    continue
                wand = min(balls, key=ATTACK_WANDS.get)   # the weakest ball does for breeders
                self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
                self.aimed = (pos, creature.glyph)
                return Decision(KEY_AIM, "aim", f"aim the {wand} at {clump} '{creature.glyph}'")
            if saving_wands and not (self.drainer(creature) or obs.hp < RETREAT_HP * obs.mhp):
                continue
            if not (self.lore_strong(creature, obs) or self.dangerous(creature, obs) or mana_out
                    or obs.hp < RETREAT_HP * obs.mhp):
                continue
            hp = strength_of(creature)[0] or 1.0
            usable = [w for w in wands if w != DRAIN_WAND or not self.undead(creature)]
            if not usable:
                continue
            wand = min(usable, key=lambda w: (math.ceil(hp / ATTACK_WANDS[w]), ATTACK_WANDS[w]))
            self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
            self.aimed = (pos, creature.glyph)
            return Decision(KEY_AIM, "aim", f"aim the {wand} at '{creature.glyph}'")
        return None

    def can_identify(self) -> bool:
        """The Identify spell known, or a Scroll of Identify carried."""
        return IDENTIFY in self.magic.known or self.identify_scrolls > 0

    def unknown_kept(self, name: str) -> bool:
        """An unknown potion or scroll (tried when safe), or an unknown wand
        or staff while it can be identified; never an unknown ring yet."""
        kind = unknown_kind(name)
        return kind in ("potion", "scroll") or (kind in ("wand", "staff") and self.can_identify())

    def identify_failed(self, obs: Observation) -> None:
        """An Identify cast failed: IDENTIFY_FAIL_STREAK running, a rest from it."""
        self.identify_fails += 1
        if self.identify_fails >= IDENTIFY_FAIL_STREAK:
            self.identify_fails, self.identify_after = 0, obs.step + IDENTIFY_FAIL_WAIT

    def identify_items(self, obs: Observation, view: View) -> Decision | None:
        """An unknown wand or staff, identified with the Identify spell or a
        Scroll of Identify when nothing threatens (maintainer, 2026-11-04):
        an attack wand or a Staff of Teleportation is then kept and used."""
        target = next((n for n, c in self.unknown.items() if c > 0 and unknown_kind(n) in ("wand", "staff")), None)
        if target is None or self.threats(view) or obs.step < self.blind_until:
            return None
        if self.magic.can(obs, IDENTIFY) and obs.step >= self.identify_after:
            self.picking, self.listed, self.identifying = target, False, target
            return Decision(*self.magic.pray(IDENTIFY, f"identify the {target}"))
        if self.identify_scrolls > 0:
            self.picking, self.picking_next, self.listed, self.identifying = IDENTIFY_SCROLL, target, False, target
            return Decision(ord("R"), "identify", f"read a Scroll of Identify on the {target}")
        return None

    def try_unknown(self, obs: Observation, view: View) -> Decision | None:
        """Identify by use (maintainer, 2026-11-04): an unknown potion or
        scroll is drunk or read with nothing in view, HP near full, not blind
        or poisoned, as a player learns them early: a bad one (poison,
        aggravation, a curse) costs little then, and a good one (healing,
        Phase Door, Teleport, Word of Recall) is known from then on."""
        if obs.dlvl == 0 or view.creatures or self.unseen_attack or obs.hp < TRY_HP * obs.mhp \
                or obs.step < self.blind_until or self.poisoned:
            return None
        name = next((n for n, c in self.unknown.items() if c > 0 and unknown_kind(n) in ("potion", "scroll")), None)
        if name is None:
            return None
        self.unknown[name] -= 1
        self.picking, self.listed = name, False
        if unknown_kind(name) == "potion":
            return Decision(ord("Q"), "try", f"try the {name}: drink it to learn what it is")
        self.pending_item = ord("A")   # a scroll that asks for an item (Identify, an enchantment): the first
        return Decision(ord("R"), "try", f"try the {name}: read it to learn what it is")

    def mage_has_balls(self) -> bool:
        """A Mage with a ball spell already learned needs no attack wands."""
        return self.goal.klass == "mage" and any(
            s in self.magic.known for s in ("Frost Ball", "Fire Ball", "Cloud Kill", "Lightning Ball", "Acid Ball")
        )

    def balrog_mage_no_devices(self) -> bool:
        """A clvl-40 Balrog-bound Mage with ball spells, Haste Self, and
        Teleport Self carries no wands or staffs: the Balrog's AT_EAT_CHARGES
        touch drains every charged device and heals cr_level * charges
        (100 * charges, uncapped; core/monster_attack_effects.s:814-845)."""
        return (self.balrog_bound() and self.clvl >= MAX_CLVL and self.mage_has_balls()
                and HASTE_SELF in self.magic.known and TELEPORT_SELF in self.magic.known)

    def balrog_fighter_no_devices(self) -> bool:
        """A clvl-40 Balrog-bound melee fighter with Invulnerability potions and
        non-device escapes drops charged wands and staffs before entering Balrog
        melee: AT_EAT_CHARGES runs before eff_invuln_timer (core/monster_attack.s:248)
        and heals the Balrog 100 HP/charge uncapped."""
        return (self.balrog_bound() and self.clvl >= MAX_CLVL
                and self.goal.klass in MELEE_KLASSES
                and self.extra.get(INVULNERABILITY, 0) >= 5
                and (self.teleports >= 3 or TELEPORT_SELF in self.magic.known))

    def balrog_no_devices(self) -> bool:
        return self.balrog_mage_no_devices() or self.balrog_fighter_no_devices()

    def wands_wanted(self) -> list[str]:
        """At the Magic Shop: each attack wand and fight staff not carried
        with charges, the best first, and a Staff of Teleportation while
        none has, or, rich, while its charges are under TELEPORT_CHARGES_RICH."""
        if self.balrog_no_devices():
            return []
        if self.balrog_bound():
            # Restocking after a fight must not refill the slots needed for
            # potions and scrolls with devices the Balrog can feed on.
            return [TELEPORT_STAFF] if self.no_escape() else []
        # Each kind not carried charged, the best first (maintainer,
        # 2026-11-11: "warriors should be using magic items like wands and
        # staves"): one Wand of Frost was half an Ancient Blue Dragon.
        # KEEP_ATTACK_WANDS kinds charged at most: drop_junk keeps no more.
        if self.mage_has_balls():
            want = []
        else:
            charged = sum(1 for w in ATTACK_WANDS if self.wands.get(w, 0))
            want = [w for w in WAND_BUYS if not self.wands.get(w, 0)][:max(0, KEEP_ATTACK_WANDS - charged)]
        want += [w for w in FIGHT_DEVICES if not self.wands.get(w, 0)]
        keep = TELEPORT_CHARGES_RICH if self.gold_seen >= MARKET_GEAR_GOLD else 1
        escape = [TELEPORT_STAFF] if self.wands.get(TELEPORT_STAFF, 0) < keep else []
        return escape + want if self.no_escape() else want + escape

    def missile_pick(self, obs: Observation) -> tuple[str, str] | None:
        """At the Weaponsmith, for a class whose strength is missiles (M5d):
        a launcher better than the one carried (multiplier times its
        ammunition's average), then its ammunition. The first launcher from
        all but ``LAUNCHER_KEEP`` gold; a better one from the gold the gear
        reserve leaves."""
        if self.goal.klass not in self.goal.missile_classes:
            return None
        gold = re.search(r"Gold: (\d+)", obs.rows[STORE_GOLD_ROW])
        gold = int(gold.group(1)) if gold else 0
        budget = gold - (LAUNCHER_KEEP if self.launcher is None else self.gear_reserve(obs))

        def value(name: str) -> float:
            ammo, mult, _ = LAUNCHERS[name]
            return mult * AMMO_AVERAGE[ammo]
        best: tuple[float, str, str] | None = None
        ammo_row: tuple[str, str] | None = None
        for row in obs.rows[STORE_ROWS]:
            match = STORE_ITEM.match(row)
            if match is None:
                continue
            letter, name, price = match.group(1), match.group(2), int(match.group(3))
            launcher = next((n for n in LAUNCHERS if name.startswith(n)), None)
            if launcher is not None and price <= budget and value(launcher) > (
                    value(self.launcher) if self.launcher else 0) and (best is None or value(launcher) > best[0]):
                best = (value(launcher), letter, name)
            elif (self.launcher is not None and self.ammo < self.ammo_reserve() and price <= gold
                  and name.startswith(self.ammo_kinds())):
                ammo_row = (letter, name)
        if best is not None:
            return best[1], best[2]
        return ammo_row

    def track_missiles(self, messages: str) -> None:
        """The game's answers to a shot that could not be fired or exchanged."""
        if self.last_exchange is not None:
            kind = self.last_exchange
            self.last_exchange = None
            low = messages.lower()
            if "no weapons to exchange" in low or "cursed" in low:
                if kind == "to_launcher" or "no weapons to exchange" in low:
                    self.wielding_launcher = False
                elif kind == "to_melee":
                    self.wielding_launcher = True
                if kind == "stow" or "cursed" in low:
                    self.secondary_blocked = True
                self.secondary_armed = False
                self.secondary_stage = None
                self.melee_stowed = False
        if "No ammo." in messages:
            self.ammo = 0
        if "No ranged weapon." in messages:
            self.wielding_launcher = False
            self.secondary_armed = False
            self.secondary_stage = None
            self.melee_stowed = False
        if self.launcher is not None and "You picked up" in messages and any(k in messages for k in self.ammo_kinds()):
            self.ammo += 1   # a shot that missed, collected

    def shoot(self, obs: Observation, view: View) -> Decision | None:
        """A Rogue or Ranger with a launcher (M5d): arm it into the secondary
        slot once safe/in town so SHIFT+X swaps in one turn without spending pack
        slots (falling back to KEY_WEAR until armed); fire from 2 to
        ``FIRE_RANGE``, and swap back to melee once adjacent or out of ammo."""
        if obs.dlvl == 0:
            return None
        if self.secondary_stage == "wear_launcher" or (self.melee_stowed and not self.wielding_launcher):
            # Teleport/recall left melee in EQUIP_SECONDARY with primary empty: restore melee before combat.
            self.secondary_stage = None
            self.melee_stowed = False
            self.wielding_launcher = False
            self.last_exchange = "to_melee"
            return Decision(KEY_EXCHANGE, "shoot", f"restore {self.weapon[0]} after town stow interruption")
        if self.launcher is None:
            return None
        beside = [c for c in self.adjacent if not self.stationary(c)]
        if self.wielding_launcher and (beside or self.ammo <= 0):
            why = "a creature beside" if beside else "out of ammunition"
            self.secondary_stage = None
            if self.secondary_armed or self.melee_stowed:
                self.wielding_launcher = False
                self.melee_stowed = False
                self.last_exchange = "to_melee"
                return Decision(KEY_EXCHANGE, "shoot", f"{why}: swap to the {self.weapon[0]}")
            self.picking, self.listed, self.wielding_launcher = self.weapon[0], False, False
            return Decision(KEY_WEAR, "shoot", f"{why}: wield the {self.weapon[0]}")
        if beside or self.ammo <= 0 or self.walking_down(obs):
            return None   # walking down (press_on): what lives up here is not worth a shot
        saving_ammo = self.balrog_bound() and obs.dlvl < BALROG_DLVL and self.ammo <= self.ammo_reserve()
        breeders = knowledge.breeder_kinds()
        balrog_kind = knowledge.kinds_by_name().get(BALROG)
        shot_dmg = LAUNCHERS[self.launcher][1] * AMMO_AVERAGE[LAUNCHERS[self.launcher][0]] * BALROG_SHOT_HITS
        prefer_melee = (obs.dlvl >= BALROG_DLVL and balrog_kind is not None
                        and (self.invulnerable(obs) or self.extra[INVULNERABILITY] > 0)
                        and self.balrog_melee(obs) > shot_dmg)
        for pos in sorted(self.threats(view), key=lambda p: chebyshev(p, view.pos)):
            creature = view.creatures[pos]
            far = chebyshev(pos, view.pos)
            step = self.line_to(view, pos, missile=True)
            if step is None or far < 2 or far > min(FIRE_RANGE, LAUNCHERS[self.launcher][2]) \
                    or self.stationary(creature) or (creature.glyph, creature.level) in breeders \
                    or (saving_ammo and not self.drainer(creature)) \
                    or (prefer_melee and (creature.glyph, creature.level) == balrog_kind):
                continue
            if not self.wielding_launcher:
                if far < 3:
                    continue   # no turn to spare for the change
                if self.secondary_armed:
                    self.wielding_launcher = True
                    self.secondary_stage = None
                    self.last_exchange = "to_launcher"
                    return Decision(KEY_EXCHANGE, "shoot", f"'{creature.glyph}' approaching: swap to the {self.launcher}")
                self.secondary_stage = None
                self.picking, self.listed, self.wielding_launcher = self.launcher, False, True
                return Decision(KEY_WEAR, "shoot", f"'{creature.glyph}' approaching: wield the {self.launcher}")
            self.pending = DIRS[step]
            self.aimed = (pos, creature.glyph)
            self.ammo -= 1
            self.missiles["shots"] += 1
            self.fired = True
            return Decision(KEY_FIRE, "shoot", f"fire the {self.launcher} at '{creature.glyph}'")
        return None

    def melee_weak(self, obs: Observation) -> bool:
        """A thrown flask (2d6) does more than a turn of melee with the weapon
        wielded (a level-1 Priest's Dagger: 1d4, one blow), each at its chance
        to hit: a weapon too heavy for the character's STR misses more (M5b
        round 44: a level-1 Human Priest with a Bastard Sword missed a Kobold
        four times running and died with three flasks unthrown)."""
        # A throw's skill: three quarters of the missile skill (Umoria
        # weaponMissileFacts, throw_calc_tohit), not the melee one: a Dwarf's
        # +15 is melee only, and Dwarf Priests threw point-blank at Kobolds
        # they would have hit harder with a Mace (M5b round 49).
        base, per_level = CLASS_BTHB[self.goal.klass]
        skill = (base + RACE_BTHB[self.goal.race] + per_level * obs.clvl) * 3 // 4
        return self.melee_value(*self.weapon, obs) < FLASK_DAMAGE * knowledge.hit_chance(skill, REFERENCE_AC)

    def worth_oil(self, creature: Creature, obs: Observation) -> bool:
        """Strong enough to be worth a flask. A slow creature only when
        meleeing it is costly (fight odds at least ``COINS_ODDS``): Creeping
        Coins, which cornered and killed characters in melee (M5a rounds
        5-9: 9-12 deaths a round), are shot as they creep up; a worm mass
        the character beats easily is walked away from or fought (M5a
        round 1: 74 flasks at 'w')."""
        if strength_of(creature)[0] < OIL_WORTH_HP:
            return False
        return (not self.slow(creature)
                or self.fight_odds(creature, obs) >= COINS_ODDS)

    def fight(self, obs: Observation, view: View) -> Decision | None:
        if (obs.dlvl == 0 and not self.attacked) or self.afraid:
            # Town creatures only fight back when provoked, but one that
            # attacks is fought (M4 round 82: seed 1023 stood waiting for Word
            # of Recall while a Battle-Scarred Veteran killed it); afraid:
            # cannot melee.
            return None
        adjacent = sorted((c.level, p) for p, c in view.creatures.items()
                          if chebyshev(p, view.pos) == 1 and not self.avoided(c)
                          and not self.stationary(c))
        if not adjacent:
            return None
        kinds = knowledge.kinds_by_name()
        named_slow = {kinds[name] for name in self.motion.slow_names if name in kinds and name in self.messages}
        if not self.out_of_food() and all(
                (self.slow(view.creatures[p])
                 and not self.coins_worth_it(view.creatures[p], obs))
                or (view.creatures[p].glyph, view.creatures[p].level) in named_slow for _, p in adjacent):
            # Creeping coins: each poison touch stacks more poison, and they
            # cannot keep up; when hurt, fight only when cornered (M4 round
            # 45: ~5 deaths a round traded blows with them). A slow creature
            # the messages name, too: a Gnome Mage traded 40 blows with a
            # Large Brown Snake (AC 35, speed 0; its glyph and level shared
            # with the faster White Snake) and died with full mana (M5f
            # round 13).
            # Walked away and straight back beside it: it is in the way.
            # Fought when the odds favour the character, Creeping Coins
            # aside (coins_worth_it): a level-1 Ranger stepped between a
            # White Worm mass and the path to the stairs 100 times while the
            # colony poisoned it to death (2026-11-03).
            back = (len(self.trail) >= 4 and len(set(self.trail[-4:])) == 2
                    and all(view.creatures[p].glyph != "$" and self.fight_odds(view.creatures[p], obs) < FIGHT_ODDS
                            for _, p in adjacent))
            away = None if back or self.level.clear_target in view.creatures else self.walk_away(
                view, {p for _, p in adjacent} - {self.level.clear_target}, known_slow=True)
            if away is not None:
                return away
        _, (x, y) = adjacent[0]
        self.last_attack = ((x, y), view.creatures[(x, y)].glyph)
        return Decision(DIRS[(x - view.pos[0], y - view.pos[1])], "fight",
                        f"attack adjacent '{view.creatures[(x, y)].glyph}'")

    def rest(self, obs: Observation, view: View) -> Decision | None:
        """Rest to full HP (CTRL+R) whenever nothing that can reach the player
        is in view, nothing unseen has attacked lately, and there is food. Auto-rest stops by itself on damage, worse hunger, a
        message or anything coming into view, so the brain decides again.

        Short of mana too: auto-rest waits for both. A level-1 Mage has two
        Magic Missiles, and Halfling Mages (6 HP) walked on with none into
        the next Kobold and died throwing oil (M5f round 2)."""
        mp, mmp = self.magic.mana(obs)
        if obs.dlvl == 0 or self.threats(view) or self.unseen_attack or (obs.hp >= obs.mhp and mp >= mmp):
            return None
        if self.walking_down(obs) and obs.hp >= obs.mhp and (not mmp or mp >= 0.5 * mmp) and not self.sealed(view):
            return None
        if obs.hp >= obs.mhp and mmp and mp >= RESIST_UPKEEP_MANA * mmp \
                and self.resist_div(obs, "fire") > self.resist_div(obs, "fire", lasting=True):
            # Fire resisted for the next few turns, HP full and mana at the
            # upkeep share: a rest for the prayer's cost outlasts its 10-19
            # turns. A clvl 40 Human Paladin on DL50 prayed Resist Heat and
            # Cold, rested back to full, prayed again, 35 decisions over,
            # until its light went out (C64 Balrog, 2026-11-15).
            return None
        here = view.type_at(*view.pos)
        on_stairs = here == TYPE_STAIRS_UP or (here == TYPE_STAIRS_DN and self.deeper_ok(obs))
        if not self.threat_ready(obs, obs.dlvl) and self.balrog_dive(obs, obs.dlvl) and not on_stairs:
            # Dived past what could kill in one breath: no standing still, but
            # on a staircase, as a player rests there: what comes into view
            # stops the rest and leave_deadly takes the stairs underfoot. A
            # clvl 40 Priest explored DL50 at 70/161 mana, met the Balrog, and
            # two Holy Words and a Resist Heat and Cold left it nothing to
            # fight with (C64 Balrog, 2026-11-12); arrival is on the stairs.
            # A level-39 Priest rested at 391/394 for its mana on DL49 and an
            # Ancient Multi-Hued Dragon from beyond Detect Evil's panel
            # breathed 690 (C64 Balrog, 2026-11-10). Heal with a potion when
            # hurt; mana waits for a level it survives.
            if obs.hp >= DIVE_REST_HP * obs.mhp:
                return None
            heal = self.heal_now(obs, f"HP {obs.hp}/{obs.mhp} below where it survives a breath")
            if heal is not None:
                return heal
        if self.danger(view.pos, view, obs) > REST_DANGER * max(obs.hp, 1) or any(
                chebyshev(p, view.pos) <= BREEDER_REST and obs.step - seen < SLOW_AVOID
                for p, seen in self.level.breeders_seen.items()):
            if mmp and mp < CASTER_REST_MANA * mmp:
                # Out of mana with no rest to be had: leave the level, not
                # explore into what is close. A level-20 Gnome Mage at 0-5 mana
                # phased from a Guardian Naga three times, explored back to it
                # each time and died (C128, 2026-11-05).
                self.level.scum = True
            return None   # not with danger, nor near a breeder
        breather = self.level.breather
        about = max(self.remembered_bursts(obs, lasting=True), default=0)
        if about and not self.no_food and not view.creatures and about >= BREATH_LETHAL * obs.hp:
            # A breath about that could kill now: rest out of its sight first,
            # which stops when it comes back into view (breath_guard then).
            # A level-35 Priest phased from a Mature Black Dragon (160),
            # explored on at 137-152/252 and died to its next breath (C64
            # Balrog, 2026-11-07).
            # Heal at once while out of its sight: a rest is many turns, and
            # level-36 Priests rested at 32-43 HP with a hundred potions until
            # the dragon came back (C64 Balrog, 2026-11-08).
            if obs.hp >= obs.mhp:
                # Full, and the breath could still all but kill: no rest
                # helps, it only waits for the breather. Leave the level
                # (leave_deadly). A clvl 33 Half-Elf Mage at 265/265 rested
                # with an Ancient Blue Dragon's 240 about, and its two breaths
                # killed it (C64 Balrog, 2026-11-21).
                self.level.deadly = self.level.deadly or view.pos
                return None
            heal = self.heal_now(obs, f"HP {obs.hp}/{obs.mhp}: a breath of {breather[1]} about",
                                 save_healing=self.breath_save_healing(obs, about))
            if heal is not None:
                return heal
            return Decision(KEY_AUTOREST, "rest", f"HP {obs.hp}/{obs.mhp}: a breath of {breather[1]} about, rest first")
        slow_near = any(obs.step - seen < SLOW_MEMORY for seen in self.level.slow_seen.values())
        if mmp and mp < CASTER_REST_MANA * mmp and not view.creatures and not self.no_food \
                and not self.unseen_attack and obs.step >= self.level.unseen_until \
                and (obs.step < self.level.near_until or slow_near):
            # A caster out of mana rests even with a creature lately close: a
            # level-24 Gnome Mage with none phased, explored back into a Giant
            # Ebony Ant and died (2026-11-05). Auto-rest stops when one shows.
            return Decision(KEY_AUTOREST, "rest", f"HP {obs.hp}/{obs.mhp} MP {mp}/{mmp}: out of mana, rest")
        if obs.step < max(self.level.unseen_until, self.level.near_until) or self.no_food or slow_near:
            if obs.dlvl >= SCOUT_FROM and obs.hp < DEEP_HEAL_HP * obs.mhp and not view.creatures:
                # No rest to be had, deep: heal before walking on, as a player
                # does. A level-37 Priest phased from Black Oozes, explored on
                # at 145/266 on DL34, and an Ancient White Dragon's breath
                # (233) killed it (C64 Balrog, 2026-11-08).
                heal = self.heal_now(obs, f"HP {obs.hp}/{obs.mhp} deep, no rest", save_healing=True)
                if heal is not None:
                    return heal
            # A slow creature follows into the dark while auto-rest waits for
            # it (M4 round 61: Creeping Copper Coins caught a resting bot every
            # few turns, 7 deaths).
            # M4: an unseen attacker (a blinding gaze) strikes between rests;
            # starving heals nothing and costs 1 HP a turn; a creature seen
            # close may follow out of the light (Creeping Copper Coins: seeds
            # 1005, 1016 rested a turn after each retreat step and were
            # caught, rounds 35-37): move on, away from it when badly hurt
            # (M4 round 49: seed 1017 explored straight back into a Green Naga
            # at a third of its HP).
            # Only from a creature seen lately: out of food, backing away from
            # one long gone undid every step of the search for the stairs, and a
            # Paladin starved on DL3 so for 150,000 steps (C128, 2026-11-04).
            recent = obs.step < max(self.level.unseen_until, self.level.near_until) or slow_near
            if obs.hp < RETREAT_HP * obs.mhp and self.level.last_threat is not None and recent:
                away = self.step_away(view, self.level.last_threat)
                if away is not None:
                    return Decision(away, "rest", "hurt: back away from where it was")
                if slow_near and not (self.no_food or obs.step < max(self.level.unseen_until, self.level.near_until)) \
                        and chebyshev(self.level.last_threat, view.pos) >= 2:
                    # Backed away as far as it goes from a slow creature:
                    # rest, which stops when anything comes into view. Handing
                    # on to explore walked straight back toward it, then back
                    # away: ten characters spent their whole 1,000,000-step
                    # budget so at half HP (2026-11-03 A/B).
                    return Decision(KEY_AUTOREST, "rest", f"HP {obs.hp}/{obs.mhp}: backed off a slow creature, rest")
            return None
        return Decision(KEY_AUTOREST, "rest", f"HP {obs.hp}/{obs.mhp} MP {mp}/{mmp} and nothing in view")

    def breath_save_healing(self, obs: Observation, burst: int) -> bool:
        """Whether pre-DL50 out-of-sight healing against ``burst`` can defer
        Potion of Healing for weaker cures (False when ``mhp`` survives
        ``burst`` and no weaker ready potion lifts HP past ``burst / BREATH_LETHAL``)."""
        need = burst / BREATH_LETHAL
        weaker_lifts = any(
            k != HEALING and self.potion_ready(k, obs) and obs.hp + POTION_HEAL[k] > need
            for k in POTION_HEAL
        )
        return not (obs.mhp > need and not weaker_lifts)

    def heal_now(self, obs: Observation, why: str, save_healing: bool = False) -> Decision | None:
        """Hurt: the strongest healing potion carried, else a cure prayer;
        None at full HP or with neither. Out of sight before DL50, save
        Potions of Healing under HEALING_RESERVE when preparing for the Balrog."""
        if obs.hp >= obs.mhp:
            # A level-36 Priest drank Cure Serious at 259/259 against a 240
            # breath (2026-11-08).
            return None
        defer_healing = (
            save_healing and obs.dlvl < BALROG_DLVL and self.balrog_preparing()
            and self.goal.klass not in ("priest", "paladin")
        )
        potions = sorted(
            POTION_HEAL,
            key=(lambda k: (k != HEALING, POTION_HEAL[k])) if defer_healing else POTION_HEAL.get,
            reverse=True,
        )
        potion = next((k for k in potions if self.potion_ready(k, obs)), None)
        if potion is not None and obs.step >= self.blind_until:
            self.picking, self.listed = potion, False
            return Decision(ord("Q"), "quaff", f"{why}: drink {drink_name(potion)}")
        heal = next((spell for spell in HEALS if self.magic.can(obs, spell)), None)
        if heal is not None:
            return Decision(*self.magic.pray(heal, f"{why}: pray {heal}"))
        return None

    def potion_ready(self, potion: str, obs: Observation) -> bool:
        """A healing potion carried and worth drinking now: Healing only when
        HEALING_MISSING HP or more are gone, as a player keeps it for the big
        hurt. Warriors at clvl 36-39 walked past Potions of Healing on DL37
        and died to Ancient Dragons' breaths holding Cure Light Wounds that
        heal 8 (C64 Balrog, 2026-11-13)."""
        if potion == HEALING and obs.mhp - obs.hp < HEALING_MISSING:
            return False
        return bool(self.clw if potion == CLW else self.strong.get(potion, 0))

    @staticmethod
    def step_away(view: View, pos: Pos) -> int | None:
        """Key of a step that ends farther from ``pos`` than now, the farthest."""
        here = chebyshev(pos, view.pos)
        best = None
        for (dx, dy), key in sorted(DIRS.items()):
            x, y = view.pos[0] + dx, view.pos[1] + dy
            if view.passable(x, y, avoid_monsters=True):
                far = chebyshev(pos, (x, y))
                if far > here and (best is None or far > best[0]):
                    best = (far, key)
        return None if best is None else best[1]

    def take_created_food(self, obs: Observation, view: View) -> Decision | None:
        """Create Food leaves its ration on the floor underfoot, and a second
        cast replaces it: pick it up first. Left there, the food count stayed
        at 0, and a level-20 Ranger cast it every time its mana came back,
        climbed for food and hopped between DL1 and DL2 for 90,000 steps (M7
        queue, 2026-11-02)."""
        here, self.created_food = self.created_food, None
        if here != view.pos:
            return None
        self.food_pickup = view.pos
        return Decision(KEY_PICKUP, "collect", "pick up the food just created")

    def make_room_for_food(self, obs: Observation, view: View) -> Decision | None:
        """Food the weight limit refused: step off it (a drop needs a free
        square, "No room on the floor."), drop by drop_prompt's tiers, and
        go back for it. Refused, Create Food's ration stayed on the floor,
        the Priest cast it again on the same square, and Balrog characters
        starved: 1,315 of 2,051 weight refusals were that ration (C64
        Balrog, 2026-11-19)."""
        spot = self.food_refused
        if spot is None:
            return None
        if obs.dlvl == 0 or self.threats(view):
            self.food_refused, self.room_made = (None, False) if obs.dlvl == 0 else (spot, self.room_made)
            return None
        if self.room_made:
            if view.pos == spot:
                self.food_refused, self.room_made = None, False
                self.food_pickup = view.pos
                return Decision(KEY_PICKUP, "collect", "pick up the food: room made")
            step = view.step_toward({spot}, avoid_monsters=True)
            if step is None or step == (0, 0):
                self.food_refused, self.room_made = None, False
                return None
            return self.move(view, step, "collect", "back to the food: room made")
        if view.pos == spot:
            for (dx, dy), key in sorted(DIRS.items()):
                sq = (view.pos[0] + dx, view.pos[1] + dy)
                if (dx, dy) != (0, 0) and view.passable(*sq, avoid_monsters=True) and sq not in self.items_seen \
                        and sq not in view.hazards:
                    return Decision(key, "collect", "step off the food: room to drop")
            self.food_refused = None   # nowhere to drop
            return None
        self.room_for_food = self.pack_full = self.too_heavy = True
        self.refused_at = None
        self.dropping, self.listed = True, False
        return Decision(KEY_DROP, "drop", "too heavy for the food: drop what weighs least to lose")

    def collect(self, obs: Observation, view: View) -> Decision | None:
        """Pick up gold and food lying in view (MON-014: kills drop them):
        gold buys potions, food and Word of Recall. Only with nothing that can
        reach the player in view, and not far off the way."""
        if obs.dlvl and self.collect_to == view.pos:
            # On it: one turn, even with something in view (a Floating Eye
            # beside the gold otherwise sent the bot back and forth for 2,900
            # steps, M4 round 46 seed 1001).
            self.collect_to = None
            self.level.collected.add(view.pos)
            if self.items_seen.get(view.pos, ("", ""))[1].startswith(FOODS):
                self.food_pickup = view.pos   # make_room_for_food, if the weight limit refuses it
            return Decision(KEY_PICKUP, "collect", "pick up what lies here")
        # One asleep a way off does not stop it: a giant seen only from inside
        # a room sent a level-23 Gnome in for its gold and out again (C64
        # Balrog replay, 2026-11-06).
        awake = {p for p in self.threats(view) if not (self.still_there(p, obs) and chebyshev(p, view.pos) > 2)}
        if obs.dlvl == 0 or awake or self.unseen_attack:
            self.collect_to = None
            return None
        keep_off = view.hazards | self.hazards(view)
        def worth(glyph: str, name: str) -> bool:
            if glyph == COIN_GLYPH:
                return not self.gold_capped(obs) and not (
                    self.balrog_bound() and obs.dlvl >= BALROG_DLVL) and not (
                    self.walking_down(obs) and self.gold(obs) >= MARKET_GEAR_GOLD)
            if self.carried_enough(name):
                return False
            if name.startswith(FOODS):
                return True
            if self.too_heavy_for(name, 1, self.trip_food_room()):
                # The limit would refuse it (or take a trip's food's room,
                # trip_food_room): 736 such pickups were walked to
                # and refused in the review epoch (C64 Balrog, 2026-11-19).
                return False
            if self.launcher is not None and name.startswith(self.ammo_kinds()):
                return True
            if (self.restorer_wanted(name) or name.startswith(RESTORE_LIFE)) and not self.pack_full:
                return True   # Restore Life Levels up to its carry limit (carried_enough)
            if self.book_next is not None and book_of(name) == self.book_next:
                return True   # the next book, found: the Guide to Power is seldom in the Magic Shop
            if name.startswith(RESTORE_MANA) and self.mana_klass() and not self.pack_full:
                # A second mana bar, found: no store sells one. Ready clvl 40
                # Priests walked past 8-17 in an hour and fought the Balrog's
                # 3,000 HP on one bar a visit (C64 Balrog, 2026-11-12).
                return True
            # A wand or staff already carried with charges is not taken twice,
            # and a Mage with ball spells skips attack wands.
            return not self.pack_full and (self.unknown_kept(name) or self.jewel_better(name) or self.gain_wanted(name)
                                           or self.armour_resist_better(name) is not None or (
                name.startswith(PICKUPS) and not self.wands.get(name.split(" (")[0], 0)
                and not (self.mage_has_balls() and name.split(" (")[0] in ATTACK_WANDS)
                and not (self.balrog_no_devices() and name.startswith(("Wand of", "Staff of")))))
        wanted = {p for p, (glyph, name) in self.items_seen.items()
                  if p not in self.level.collected and worth(glyph, name)
                  and all(chebyshev(p, h) > 1 for h in keep_off)}   # Yellow Jelly beside the gold
        reach = {p: view.path_steps({p}, avoid_monsters=True) for p in wanted}
        reach = {p: n for p, n in reach.items() if n is not None and n <= COLLECT_STEPS}
        if not reach:
            self.collect_to = None
            return None
        self.collect_to = min(reach, key=lambda p: (reach[p], p))
        walks = self.level.collect_walks[self.collect_to] = self.level.collect_walks.get(self.collect_to, 0) + 1
        if walks > COLLECT_WALKS:
            self.level.collected.add(self.collect_to)   # something keeps turning the bot back
            self.collect_to = None
            return None
        step = view.step_toward({self.collect_to}, avoid_monsters=True)
        decision = self.move(view, step, "collect",
                             f"walk to the '{self.items_seen[self.collect_to][0]}' at {self.collect_to}")
        if decision is None:
            self.collect_to = None
        return decision

    def chest(self, obs: Observation, view: View) -> Decision | None:
        """Open a chest in view, as a player does: walk beside it, search it
        for a hidden trap, disarm a trap found, pick its lock; the loot falls
        around it for ``collect``. Maintainer, 2026-11-18: the bot never
        opened one, and chest loot and chest traps went unplayed. The look
        names its state (CHEST_DESIGN.md step 14: "(empty)", "(trapped)",
        "(locked)", "(disarmed)"); each command's messages say how it went."""
        self.read_chest_messages()
        if (self.unseen_attack or obs.hp < CHEST_HP or obs.hp < CHEST_HP_SHARE * obs.mhp
                or (self.balrog_bound() and obs.dlvl >= BALROG_DLVL)
                or (self.walking_down(obs) and self.gold(obs) >= MARKET_GEAR_GOLD)):
            return None
        if any(self.awake_near(p, obs, view) for p in self.threats(view)):
            return None
        chests = {p: name for p, (glyph, name) in self.items_seen.items()
                  if "Chest" in name and not name.startswith("Ruined") and "(empty)" not in name
                  and not self.level.chests.get(p, {}).get("done")}
        if not chests:
            return None
        beside = [p for p in chests if chebyshev(p, view.pos) == 1]
        if beside:
            spot = beside[0]
            state = self.level.chests.setdefault(spot, {})
            if "(trapped)" in chests[spot]:
                state.setdefault("trapped", 1)
            elif "(disarmed)" in chests[spot]:
                state.setdefault("trapped", 0)
            step = (spot[0] - view.pos[0], spot[1] - view.pos[1])
            if state.get("trapped") is None and state.get("searches", 0) < CHEST_SEARCHES:
                state["searches"] = state.get("searches", 0) + 1
                self.level.chest_action = (spot, "search")
                return Decision(KEY_SEARCH, "chest", "search the chest for a trap")
            if state.get("trapped"):
                if state.get("disarms", 0) >= CHEST_DISARM_TRIES:
                    state["done"] = 1   # left: its trap held
                    return None
                state["disarms"] = state.get("disarms", 0) + 1
                self.level.chest_action = (spot, "disarm")
                self.pending = DIRS[step]
                return Decision(KEY_DISARM, "chest", "disarm the chest's trap")
            if state.get("opens", 0) >= CHEST_OPEN_TRIES:
                state["done"] = 1   # its lock held
                return None
            state["opens"] = state.get("opens", 0) + 1
            self.level.chest_action = (spot, "open")
            self.pending = DIRS[step]
            return Decision(ord("O"), "chest", "open the chest")
        targets = {(p[0] + dx, p[1] + dy) for p in chests for dx, dy in DIRS if (dx, dy) != (0, 0)}
        targets = {t for t in targets if view.passable(*t, avoid_monsters=True)}
        reach = view.path_steps(targets, avoid_monsters=True) if targets else None
        if reach is None or reach > CHEST_STEPS:
            return None
        step = view.step_toward(targets, avoid_monsters=True)
        return self.move(view, step, "chest", "walk to a chest")

    def read_chest_messages(self) -> None:
        """The last chest command's outcome, from its messages."""
        action, self.level.chest_action = self.level.chest_action, None
        if action is None:
            return
        spot, kind = action
        state = self.level.chests.setdefault(spot, {})
        messages = self.seen_messages
        if "You have discovered a trap on the chest!" in messages:
            state["trapped"] = 1
        elif kind == "search" and state.get("searches", 0) >= CHEST_SEARCHES:
            state.setdefault("trapped", 0)   # none found: open it
        if any(m in messages for m in ("You have disarmed the chest.", "The chest was not trapped.",
                                       "I don't see a trap...")):
            state["trapped"] = 0
        if kind == "open" and not any(m in messages for m in ("You failed to pick the lock.",
                                                              "You are too confused to pick the lock.")):
            state["done"] = 1   # opened, or blown apart ("There is a sudden explosion!")

    def awake_near(self, p: Pos, obs: Observation, view: View) -> bool:
        """A threat that can reach the chest work: not one asleep a way off."""
        return not (self.still_there(p, obs) and chebyshev(p, view.pos) > 2)

    def carry_limit(self, name: str) -> tuple[int, int] | None:
        """(carried, limit) for a supply the bot keeps a reserve of: it stops
        picking one up at CARRY_TIMES its reserve, at least CARRY_LEAST; None
        for anything else, food included (``food_max``)."""
        held = [(CLW, self.clw, self.clw_reserve()), (NEUTRALIZE, self.neutralize, NEUTRALIZE_RESERVE),
                (PHASE, self.phase, self.phase_reserve()), (TELEPORT_SCROLL, self.teleports, self.teleport_reserve()),
                (MAGIC_MAPPING, self.mapping_scrolls, self.mapping_reserve()),
                (RECALL, self.recall, self.recall_reserve()), (IDENTIFY_SCROLL, self.identify_scrolls, 1),
                (RESTORE_MANA, self.restore_mana, self.restore_mana_reserve()),
                (RESIST_HEAT, self.resist_heat, self.resist_heat_reserve()), (RESIST_COLD, self.resist_cold, RESIST_RESERVE),
                (HEROISM, self.heroism, HEROISM_RESERVE), (TORCH, self.torches, self.torch_reserve()),
                (SUPER_HEROISM, self.extra[SUPER_HEROISM], SUPER_HEROISM_RESERVE),
                (INVULNERABILITY, self.extra[INVULNERABILITY],
                 INVULN_MAX if self.balrog_bound() and (self.goal.klass in MELEE_KLASSES
                                                       or self.goal.klass == "mage") else INVULN_RESERVE),
                (PROTECT_SCROLL, self.extra[PROTECT_SCROLL], PROTECT_RESERVE),
                (RESTORE_LIFE, self.restores.get(RESTORE_LIFE, 0), RESTORE_LIFE_RESERVE),
                *((kind, count, self.strong_reserve()) for kind, count in self.strong.items())]
        for prefix, count, reserve in held:
            if name.startswith(prefix):
                return count, max(CARRY_TIMES * reserve, CARRY_LEAST)
        return None

    def carried_enough(self, name: str) -> bool:
        """Enough of a supply already: CARRY_TIMES its reserve, at least
        CARRY_LEAST, as a player stops picking them up. A clvl 37 Rogue walked
        to every one it saw: 185 Cure Light Wounds, 255 Restore Mana and 159
        Neutralize Poison against reserves of 5, 3 and 2 (C64 Balrog,
        2026-11-13; VMS slows a pack over its weight limit)."""
        held = self.carry_limit(name)
        if held is not None:
            return held[0] >= held[1]
        if name.startswith(FOODS):
            return self.food >= self.food_max()
        return False

    def eat(self, obs: Observation, view: View) -> Decision | None:
        """Eat when hungry. Eating with no food takes no game time, so retrying
        it would loop forever: then ``resupply`` heads for town instead."""
        messages = message_text(obs)
        if "You have no food." in messages:
            self.no_food = True
        elif "You picked up" in messages and (
                any(f in messages for f in FOODS)
                or any(prefix in messages for prefix in MUSHROOM_RESTORER_PREFIXES.values())):
            self.no_food = False
        status = status_states(obs)
        if self.no_food or not any(word in status for word in ("Hungry", "Weak", "Faint")):
            return None
        if "Hungry" in status and any(chebyshev(p, view.pos) <= EAT_CLEAR for p in self.threats(view)):
            # Hungry is a warning, hundreds of turns before Weak: a meal can
            # wait out a creature closing in (M5a round 11: a Half-Elf
            # stopped to eat with a Rattlesnake two squares behind it and
            # died three turns later).
            return None
        self.eat_listing, self.listed = True, False
        return Decision(KEY_EAT, "eat", "hungry: eat the first food item")

    def eat_prompt(self, obs: Observation) -> Decision:
        """The eat prompt: list the food, count it (sync_counts), eat the
        first. A ration a thief's touch takes goes with no message, and the
        count kept from messages ran 7 over: a C128 Human Warrior starved on
        DL1 with gold, never sent home by a count still above its reserve
        (build queue, Phase 5, 2026-11-17)."""
        if obs.stage == "list":
            self.eat_listing = False
            self.sync_counts(obs.rows[1:], "food")
            return Decision(ord("A"), "prompt", "eat the first food")
        if not self.listed and ITEM_PROMPT.search(message_text(obs)):
            self.listed = True
            return Decision(ord("?"), "prompt", "list the food")
        self.eat_listing = False
        return Decision(ord("A"), "prompt", "first matching item")

    def light(self, obs: Observation, view: View) -> Decision | None:
        """Wear a bought lantern; refuel it before it burns out; replace a
        burnt-out torch with a spare."""
        if self.lamp_packed:
            self.lamp_packed, self.picking, self.listed = False, LANTERN, False
            return Decision(KEY_WEAR, "light", "wear the Brass Lantern")
        if self.lamp and self.oil and self.light_left < REFUEL_AT:
            return Decision(KEY_REFUEL, "light", "lantern running low: refuel it")
        if self.dark and self.torches:
            self.picking, self.listed = TORCH, False
            return Decision(KEY_WEAR, "light", "light gone out: wear a spare torch")
        return None

    def resupply(self, obs: Observation, view: View) -> Decision | None:
        """Head up: toward town below the food reserve, or out of a level that
        is deeper than the character is ready for (``underleveled``)."""
        too_deep = not self.depth_ready(obs, obs.dlvl, slack=1) or (
            obs.dlvl > 1 and obs.clvl < ESCAPE_LEVEL and not self.prepared(obs, obs.dlvl))   # keep to a suitable level
        if self.climb_from is not None and obs.dlvl > self.climb_from and not self.depth_ready(obs, obs.dlvl):
            # Down only to climb back (down_to_climb_back), and not ready here:
            # no slack. A clvl 34 Half-Elf Warrior hopped from DL39 to DL40 to
            # find a way up, arrived in the dark off the stairs, explored DL40
            # within its one level of slack and died there to an Ancient
            # Multi-Hued Dragon's lightning, 520 at 414/414 (C64 Balrog,
            # 2026-11-24).
            too_deep = True
        if view.type_at(*view.pos) == TYPE_STAIRS_UP and not self.depth_ready(obs, obs.dlvl):
            # Standing on the way back, not ready for this depth: a crowd
            # escape down arrives on an up staircase, and a level-3 Paladin
            # stayed on DL2 and died to a Novice Priest (M5b round 20, seed
            # 1019). Up costs nothing here; walking back has the slack above.
            too_deep = True
        if obs.dlvl == 0 or not (self.needs_resupply(obs) or too_deep):
            return None
        if self.final_step(obs) and (view.stairs_down() or not (
                self.no_food or self.food < FOOD_RESERVE or self.light_low())):
            # Finishing the goal beats a trip to town. The depth-scaled
            # reserve is for the climb home: one level from the goal, it sent
            # seed 1026 back up from DL9 with 4 rations, into a sealed DL8
            # pocket where it starved (M4 round 70).
            return None
        why = (("no Cure Light Wounds" if self.out_of_cures(obs) else "no Word of Recall"
                if self.wants_recall(obs) else "gold for armour")
               if not self.supplies_low() else "light low" if not self.food_low()
               else f"{self.food:.3g} food left") \
            if self.needs_resupply(obs) else f"DL{obs.dlvl} too deep for level {obs.clvl}"
        if too_deep and self.recall and not self.recalling and obs.step >= self.blind_until \
                and (not self.depth_ready(obs, obs.dlvl - RECALL_FAR)
                     or (not self.short_escape(obs) and obs.dlvl > DRAIN_BARE_DLVL and not view.stairs_up())):
            # Far too deep: home by Word of Recall, as a player would. A clvl
            # 40 Priest restored on DL100 climbed the stairs level by level
            # with five scrolls in the pack, 105,000 steps, and died on DL40
            # to an Ancient Multi-Hued Dragon (C64 Balrog, 2026-11-11).
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", f"{why}: read Word of Recall")
        if view.type_at(*view.pos) == TYPE_STAIRS_UP:
            return Decision(ord("<"), "resupply", f"{why}: go up")
        if (too_deep and not view.stairs_up() and self.mapping_scrolls > 0
                and not self.level.mapped and obs.step >= self.blind_until
                and not self.unseen_attack and not self.close_threats(obs, view)):
            self.level.mapped = True
            self.picking, self.listed = MAGIC_MAPPING, False
            return Decision(ord("R"), "scout", f"{why}: read Scroll of Magic Mapping for the up stairs")
        # One staircase, kept while a way to it stands:
        # choosing the nearest again each step flipped between two.
        target = self.level.up_target
        # Kept while a way stands even past creatures: dropped whenever one
        # stood in the cautious path, two staircases far apart took turns, and
        # a level-20 Warrior walked 66 squares west and 70 back east on one
        # DL4 300 times (C128, 2026-11-07).
        if target not in view.stairs_up() or (view.step_toward({target}, avoid_monsters=True) is None
                                               and view.step_toward({target}, avoid_monsters=False) is None):
            target = None
            for up in sorted(view.stairs_up(), key=lambda u: chebyshev(u, view.pos)):
                if view.step_toward({up}, avoid_monsters=True) is not None:
                    target = up
                    break
            self.level.up_target = target
        step = self.committed_step(view, {target} if target else view.stairs_up())
        if step is None and target is not None:
            step = view.step_toward({target}, avoid_monsters=False)   # through what stands in the way
        if step is None and self.lightless() and view.stairs_up():
            # Known (Detect Doors/Stairs) but no known way there: feel the way
            # through the dark, as a player does.
            step = self.dark_step(view, view.stairs_up())
            if step is not None:
                return self.move(view, step, "resupply", f"{why}: feel the way to the up stairs")
        if not self.lightless():
            self.dark_hops = 0
        dark = self.lightless() and self.dark_hops < DARK_HOPS
        # Kept once chosen: explore's walk to an edge and this walk to the
        # down stairs took turns 300 times on one DL1 square while a level-5
        # Priest fainted from hunger (Atari, 2026-11-09).
        if step is None and not dark and not self.level.down_to_climb:
            self.level.down_to_climb = not self.explorable(view)
        if step is None and (dark or self.level.down_to_climb):
            if (too_deep and 0 < self.max_dlvl < BALROG_DLVL
                    and obs.dlvl >= self.max_dlvl and not self.depth_ready(obs, obs.dlvl + 1)
                    and not self.recalling):
                jump = self.far_escape(obs, f"{why}: no way up, teleport to reach the up stairs")
                if jump is not None:
                    return jump
                if self.recall >= 2 and obs.step >= self.blind_until:
                    self.picking, self.listed = RECALL, False
                    return Decision(ord("R"), "recall", f"{why}: no way up: read Word of Recall")
                return None
            # No way up and nothing left to explore: a down staircase arrives on
            # an up staircase to a fresh level (round 25; searching walls
            # instead starved seed 1014). In the dark too: nothing new is seen,
            # and a level-11 Mage groped and searched DL1 140,000 steps to
            # starvation beside a down staircase it knew (C128, 2026-11-04).
            # Only DARK_HOPS times: a fresh level is as dark, and a level-16
            # Mage hopped DL1-DL2 15,000 steps arriving by down stairs each
            # time; then it gropes for the way up (same day).
            if view.type_at(*view.pos) == TYPE_STAIRS_DN and not self.hopping_out():
                if dark:
                    self.dark_hops += 1
                return self.climb_hop(view, f"{why}: no way up, down to climb back")
            return self.move(view, view.step_toward(view.stairs_down(), avoid_monsters=True), "resupply",
                             f"{why}: no way up, path to the down stairs")
        return self.move(view, step, "resupply", f"{why}: path to the up stairs")

    def committed_step(self, view: View, goals: set[Pos]) -> tuple[int, int] | None:
        """The next step of the path kept to ``goals``, while its next square
        is beside the player, open and safe; else a new path, kept from here.
        Replanned at each step, the cheapest way flipped as remembered and
        perilous squares came and went: a level-15 Halfling walked toward the
        up stairs and back between x=109 and x=120 300 times on DL4, and a
        CX16 Mage did the same toward the nearest staircase (2026-11-06)."""
        route = self.level.route
        if route and route[-1] in goals:
            if view.pos in route:
                route = route[route.index(view.pos) + 1:]
            if route:
                nxt = route[0]
                if chebyshev(nxt, view.pos) == 1 and nxt not in view.perilous \
                        and view.passable(*nxt, avoid_monsters=True, doors=True):
                    self.level.route = route
                    view.last_path = list(route)
                    return (nxt[0] - view.pos[0], nxt[1] - view.pos[1])
        step = view.step_toward(goals, avoid_monsters=True)
        self.level.route = list(view.last_path) if step not in (None, (0, 0)) else []
        return step

    def torch_reserve(self) -> int:
        """Spare torches to carry: TORCH_RESERVE, or TORCH_RESERVE_DEEP from
        SCOUT_FROM deep with no lantern. On larger maps without Recall, carry
        enough spares to cover the climb from max_dlvl so characters do not
        leave town already below light_low() at DL4."""
        if self.lamp or self.lamp_packed:
            return TORCH_RESERVE
        base = TORCH_RESERVE_DEEP if self.max_dlvl >= SCOUT_FROM else TORCH_RESERVE
        if self.map_scale > 1.0 and not self.recall:
            depth = min(max(self.max_dlvl, self.trip_dlvl, 4), SCOUT_FROM)
            climb_turns = (LIGHT_RESERVE + CLIMB_LIGHT * depth) * self.map_scale
            need = math.ceil(climb_turns / TORCH_TURNS) + 1
            return max(base, min(12, need))
        return base

    def recall_reserve(self) -> int:
        """Word of Recall scrolls to carry. Early, one: a level-1 Paladin spent
        480 of its 570 gold on two and met DL1 Kobolds with a Dagger (M5b
        round 6); one still gets a character out of a sealed DL1-2 pocket."""
        if self.clvl < EARLY_LEVELS:
            return 1
        return RECALL_RESERVE_RICH if self.gold_seen >= MARKET_GEAR_GOLD else RECALL_RESERVE

    def alchemist_worth_it(self, obs: Observation) -> bool:
        """True when shop() has a reason to visit the Alchemy shop on this town visit."""
        gold = self.gold(obs)
        return bool(
            (self.recall < self.recall_reserve() and gold >= RECALL_GOLD + self.early_potion_gold(obs))
            or (self.restores_wanted() and gold >= RESTORE_GOLD)
            or self.enchant_wanted(gold)
            or (self.phase < self.phase_reserve() and gold >= PHASE_GOLD)
            or (self.mapping_scrolls < self.mapping_reserve() and gold >= TELEPORT_GOLD)
        )

    def shop(self, obs: Observation, view: View) -> Decision | None:
        """In town, walk into the General Store once per visit to buy food,
        then the Alchemist for Cure Light Wounds while short of them (M4).
        Early (``EARLY_LEVELS``), a weapon and armour come before the
        Alchemist and the Temple (M5b round 6)."""
        if obs.dlvl != 0:
            return None
        early = obs.clvl < EARLY_LEVELS
        if self.poisoned and not self.clw and not self.potions_done and len(view.stores) > TEMPLE \
                and self.gold(obs) >= CLW_GOLD:
            # Poison drains a point a turn in town too: a Half-Elf Rogue gassed
            # on DL1 climbed up at 8 HP with 132 gold and no potion, and died
            # on the walk to the Weaponsmith (M5 regression, seed 1002).
            store, why = TEMPLE, "poisoned with no Cure Light Wounds: walk to the Temple"
        elif early and self.early_thrift() and not self.potions_done and len(view.stores) > TEMPLE \
                and self.gold(obs) >= CLW_GOLD:
            # Cure Light Wounds before food and light past their reserves
            # (early_cures): on the 80-column ports' larger maps low-level
            # characters spent every visit's gold at the General Store and 14
            # of 17 Apple IIe deaths held no potion (2026-11-10).
            store, why = TEMPLE, "walk to the Temple first for Cure Light Wounds (early, none to spare)"
        elif early and self.goal.klass == "priest" and not self.armoury_done and len(view.stores) > ARMOURY \
                and self.gold(obs) > self.gear_reserve(obs):
            # A Priest's 12 HP and weak melee: armour before anything, the
            # kit's food and light last the first trip (maintainer, 2026-10-25:
            # "our priests should go buy some better armor right away").
            store, why = ARMOURY, "walk to the Armoury for better armour (a Priest's first stop)"
        elif early and (self.shopped or self.weapon == STARTING_WEAPON) and not self.weapons_done \
                and self.goal.klass != "mage" and len(view.stores) > WEAPONSMITH \
                and self.gold(obs) > self.gear_reserve(obs):
            # With the starting Dagger, straight after the Armoury: the General
            # Store spent the weapon's price on a lantern, oil and potions, and
            # 14 of 17 deaths at level 1-3 still held the Dagger (M5b round 39).
            store, why = WEAPONSMITH, "walk to the Weaponsmith for a better weapon (first while early)"
        elif early and self.shopped and not self.armoury_done and len(view.stores) > ARMOURY \
                and self.gold(obs) > self.gear_reserve(obs):
            store, why = ARMOURY, "walk to the Armoury for better armour (first while early)"
        elif not self.shopped and len(view.stores) > GENERAL_STORE and not self.general_worth_it(obs):
            # Nothing it sells is wanted, or the last visit could buy none
            # with this much gold: stair-scumming sends weak characters up
            # every few dozen steps, and each trip walked to the store and out
            # again empty-handed (2026-11-03).
            self.end_visit(obs)
            return self.shop(obs, view)
        elif not self.shopped and len(view.stores) > GENERAL_STORE:
            store, why = GENERAL_STORE, "walk to the General Store for food"
        elif not self.alchemist_done and len(view.stores) > ALCHEMIST and self.recall < self.recall_reserve() \
                and self.gold(obs) >= RECALL_GOLD + self.early_potion_gold(obs):
            # Word of Recall before potions: Cure Light Wounds bought first
            # left too little gold for it, and characters with none starved
            # stuck (M4 round 91: seeds 1003, 1006, 1016).
            store, why = ALCHEMIST, "walk to the Alchemy shop for Word of Recall"
        elif not self.magic_done and self.book_next in MAGE_BOOKS and len(view.stores) > MAGIC_SHOP \
                and self.gold(obs) >= BOOK_GOLD.get(self.book_next, 0):
            store, why = MAGIC_SHOP, f"walk to the Magic Shop for {self.book_next}"
        elif not self.magic_done and self.recharge_wanted() and len(view.stores) > MAGIC_SHOP \
                and self.gold(obs) >= RECHARGEABLE_GOLD + self.gear_reserve(obs):
            store, why = MAGIC_SHOP, "walk to the Magic Shop for something to recharge"
        elif not self.potions_done and len(view.stores) > TEMPLE and self.temple_worth_it(obs):
            store, why = TEMPLE, "walk to the Temple for Cure Light Wounds and Word of Recall"
        elif not self.alchemist_done and len(view.stores) > ALCHEMIST and self.restores_wanted() \
                and self.gold(obs) >= RESTORE_GOLD:
            store, why = ALCHEMIST, "walk to the Alchemy shop for a Restore potion (a stat drained)"
        elif not self.alchemist_done and len(view.stores) > ALCHEMIST and self.enchant_wanted(self.gold(obs)):
            store, why = ALCHEMIST, "walk to the Alchemy shop for Enchant Armor"
        elif not self.alchemist_done and len(view.stores) > ALCHEMIST and self.phase < self.phase_reserve() \
                and self.gold(obs) >= PHASE_GOLD:
            store, why = ALCHEMIST, "walk to the Alchemy shop for Phase Door"
        elif not self.alchemist_done and len(view.stores) > ALCHEMIST and self.mapping_scrolls < self.mapping_reserve() \
                and self.gold(obs) >= TELEPORT_GOLD:
            store, why = ALCHEMIST, "walk to the Alchemy shop for Magic Mapping"
        elif not self.market_done and len(view.stores) > BLACK_MARKET and self.market_worth_it(obs):
            store, why = BLACK_MARKET, "walk to the Black Market for Word of Recall"
        elif not self.magic_done and self.jewels_wanted(obs) and len(view.stores) > MAGIC_SHOP:
            store, why = MAGIC_SHOP, "walk to the Magic Shop for a ring or amulet"
        elif not self.magic_done and self.wands_wanted() and len(view.stores) > MAGIC_SHOP \
                and self.gold(obs) >= WAND_GOLD + self.gear_reserve(obs):
            # After the way home (Word of Recall), before more gear.
            store, why = MAGIC_SHOP, "walk to the Magic Shop for a wand or staff"
        elif not self.weapons_done and self.goal.klass != "mage" and len(view.stores) > WEAPONSMITH \
                and self.gold(obs) > self.gear_reserve(obs):
            store, why = WEAPONSMITH, "walk to the Weaponsmith for a better weapon"
        elif not self.armoury_done and len(view.stores) > ARMOURY and self.gold(obs) > self.gear_reserve(obs):
            store, why = ARMOURY, "walk to the Armoury for better armour"
        else:
            return None
        self.at_store = store
        door = view.stores[store]
        step = view.step_toward({door}, avoid_monsters=True) or view.step_toward({door}, avoid_monsters=False)
        return self.move(view, step, "shop", why)

    def healing_scum_cooled(self, obs: Observation) -> bool:
        """True while below clvl 40 and cooling down after fruitless Healing scums."""
        return (obs.clvl < MAX_CLVL
                and obs.step < self.healing_scum_after
                and (self.strong.get(HEALING, 0) > 0 or self.healing_scum_misses >= 2))

    def restock_needed(self, obs: Observation) -> str | None:
        """Supply or Balrog-prep shortfall worth a town-DL1 restock trip when rich."""
        if self.curse_scroll_wanted():
            return "Remove Curse"
        if self.strong_wanted():
            return "strong potions"
        if self.drain_bare_too_deep(self.max_dlvl) and self.life_restore_wanted():
            return "Restore Life Levels"
        if self.goal.threat_depth and self.no_escape() and not self.short_escape(obs):
            return "Teleportation"
        if (self.goal.threat_depth and "strong_potions" in self.goal.tactics
                and self.clvl >= STRONG_LEVEL and self.goal.klass not in ("priest", "paladin")
                and not any(s in self.magic.known for s in (HOLY_WORD, HEAL))
                and not self.healing_scum_cooled(obs)
                and self.strong.get(HEALING, 0) < (HEALING_RESERVE if self.clvl >= MAX_CLVL else HEALING_DEEP_SCUM)):
            return "Healing"
        if (self.goal.threat_depth
                and self.clvl >= RESTORE_LIFE_LEVEL and self.clvl < MAX_CLVL
                and self.max_dlvl > DRAIN_BARE_DLVL and self.restores.get(RESTORE_LIFE, 0) < RESTORE_LIFE_DEEP_SCUM):
            return "Restore Life Levels"
        if self.goal.threat_depth and self.no_escape():
            return "Teleportation"
        for kind, stat in RESTORE_POTIONS.items():
            if (stat in self.drained and kind != RESTORE_STR
                    and self.restores.get(kind, 0) < self.restore_reserve(kind)):
                return kind.removeprefix("Potion of ")
        if (self.goal.threat_depth
                and self.clvl < MAX_CLVL and self.free_action()
                and self.max_dlvl < BALROG_DLVL
                and not self.depth_ready(obs, self.max_dlvl, slack=1)
                and not self.depth_ready(obs, self.max_dlvl - RECALL_CLIMB)
                and self.depth_ready(obs, self.max_dlvl - (RECALL_CLIMB + 1))
                and self.mapping_scrolls < RECALL_CLIMB + 1):
            return "Magic Mapping"
        if (self.balrog_preparing() and self.goal.klass not in ("priest", "paladin")
                and not self.resist_sustained(obs) and self.resist_heat < self.resist_heat_reserve()):
            return "Resist Heat"
        if self.balrog_bound() and self.resist_heat < BALROG_HEAT_POTIONS:
            return "Resist Heat"
        if (self.balrog_bound() and obs.clvl >= MAX_CLVL and self.launcher is not None
                and self.ammo < self.ammo_reserve() and self.balrog_damage(obs) < self.balrog_hp_budget(obs)):
            return "ammunition"
        if self.balrog_bound() and obs.clvl >= MAX_CLVL and self.balrog_damage(obs) < self.balrog_hp_budget(obs):
            return "Balrog weapons"
        if self.balrog_protection_short():
            return "Balrog protection"
        return None

    def balrog_market_scum(self, obs: Observation) -> bool:
        """Fight budget short of Black Market Invulnerability or a Mage's Restore Mana."""
        return (self.balrog_bound() and obs.clvl >= MAX_CLVL
                and (self.goal.klass in MELEE_KLASSES or self.goal.klass == "mage")
                and self.balrog_damage(obs) < self.balrog_hp_budget(obs)
                and (self.launcher is None or self.ammo >= self.ammo_reserve())
                and (self.extra[INVULNERABILITY] < self.invuln_reserve(obs)
                     or (self.goal.klass == "mage" and self.restore_mana < self.restore_mana_reserve(obs))))

    def market_only_scum(self, obs: Observation) -> bool:
        """Mid-scum return with essentials full: check the Black Market and
        the Magic Shop when escape or protection jewels are still needed."""
        need = self.restock_needed(obs)
        return (self.restock_scums > 0
                and (need in ("Resist Heat", "Healing", "Balrog protection")
                     or (need == "Balrog weapons" and self.balrog_market_scum(obs)))
                and (not self.balrog_bound() or self.clw >= self.clw_reserve() or self.clw_replaced())
                and not self.supplies_low() and self.recall >= 3
                and not self.poisoned and self.food >= FOOD_RESERVE and not self.to_wear)

    def temple_market_scum(self, obs: Observation) -> bool:
        """Mid-scum return to town for Restore Life Levels with essentials full:
        visit only the Temple and Black Market."""
        return (self.restock_scums > 0
                and self.restock_needed(obs) in ("Restore Life Levels", "Remove Curse")
                and not self.supplies_low() and self.recall >= 3
                and not self.poisoned and self.food >= FOOD_RESERVE and not self.to_wear)

    def alchemist_market_scum(self, obs: Observation) -> bool:
        """Mid-scum return to town for Teleportation / Phase Door / Magic
        Mapping with essentials full: visit only the Alchemist and Black Market."""
        return (self.restock_scums > 0
                and self.restock_needed(obs) in ("Teleportation", "Magic Mapping")
                and not self.supplies_low() and self.recall >= 3
                and not self.poisoned and self.food >= FOOD_RESERVE and not self.to_wear)

    def recall_trip(self, obs: Observation, view: View) -> Decision | None:
        """Word of Recall instead of the stairs (M4 round 44: reach_dl10 lost
        6 of 10 characters to starvation looking for up staircases): read one
        deep with supplies low, and in town once shopping is done to go back
        to the deepest level. Waiting for the yank, stay put: stairs would
        undo the trip."""
        if self.recalling:
            deadly = self.level.deadly
            if self.level.deadly_oneshot and deadly is not None and deadly != view.pos:
                # Recall is delayed: keep cover and distance from the remembered
                # breather instead of standing still while it catches up.
                best = (not self.sees(view, view.pos, deadly), chebyshev(view.pos, deadly))
                escape = None
                danger = self.danger(view.pos, view, obs)
                for (dx, dy), key in sorted(DIRS.items()):
                    target = (view.pos[0] + dx, view.pos[1] + dy)
                    if (not view.passable(*target, avoid_monsters=True)
                            or view.type_at(*target) in (TYPE_TRAP, TYPE_STAIRS_UP, TYPE_STAIRS_DN)
                            or any(chebyshev(target, p) <= 1 for p in view.creatures)):
                        continue
                    score = (not self.sees(view, target, deadly), chebyshev(target, deadly))
                    if score > best and self.danger(target, view, obs) <= danger:
                        best, escape = score, key
                if escape is not None:
                    return Decision(escape, "recall", "Word of Recall read: keep away from the lethal breather")
            beside = [p for p in view.creatures if chebyshev(p, view.pos) == 1] if view is not None else []
            if beside:
                # Wait out of reach of what the fight layers left alone: a
                # clvl 39 Half-Elf Priest waited beside a Grape Jelly, which
                # never moves, and its touch drained ~88,000 XP twice before
                # the yank (C64 Balrog, 2026-11-22).
                for (dx, dy), key in sorted(DIRS.items()):
                    target = (view.pos[0] + dx, view.pos[1] + dy)
                    if view.passable(*target, avoid_monsters=True) and view.type_at(*target) != TYPE_TRAP \
                            and all(chebyshev(target, p) > 1 for p in view.creatures):
                        glyph = view.creatures[beside[0]].glyph
                        return Decision(key, "recall", f"Word of Recall read: wait out of the '{glyph}''s reach")
            return Decision(ord("5"), "recall", "Word of Recall read: wait for it")
        if not self.recall:
            # The count says none, but counts drift: stuck, look anyway, once
            # a while (the read list corrects the counts, sync_counts). Five
            # C64 Balrog characters at level 18-26 searched sealed DL1-3
            # pockets to their budgets, four with Word of Recall in the pack
            # by its listings (2026-11-06).
            if obs.dlvl == 0 or not (self.stuck(view) or self.hopping_out()) or obs.step < self.recall_look_after:
                return None
            self.recall_look_after = obs.step + STUCK_STEPS
        if self.restock_scumming and obs.dlvl == 1 and view.type_at(*view.pos) == TYPE_STAIRS_UP:
            return Decision(ord("<"), "restock", "back to town for the stores' restock: ascend the staircase")
        if self.restock_scumming and obs.dlvl > 0 and obs.step >= self.blind_until:
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", "back to town for the stores' restock: read Word of Recall")
        if obs.dlvl == 0:
            spare = self.gold(obs) > self.gear_reserve(obs)
            # The Temple only when it was worth a visit, as the Black Market:
            # waiting on a Temple visit never made left characters with two
            # scrolls walking down from DL1 (C128 catalog cycle, 2026-11-02:
            # 82 recalls up, 11 down).
            ready = self.shopped and (self.potions_done or len(view.stores) <= TEMPLE
                                      or not self.temple_worth_it(obs)) and (
                self.magic_done or self.book_next not in MAGE_BOOKS or self.gold(obs) < BOOK_GOLD.get(self.book_next, 0)) and (
                self.alchemist_done or (
                    (self.recall >= self.recall_reserve() or self.gold(obs) < RECALL_GOLD)
                    and (len(view.stores) <= ALCHEMIST or not self.alchemist_worth_it(obs))
                )) and (
                self.market_done or not self.market_worth_it(obs)) and not self.to_wear and (
                self.weapons_done or self.goal.klass == "mage" or not spare) and (self.armoury_done or not spare)
            # Finish escape and protection shopping before recall/restock
            # preempts the shop layer.
            if (not self.magic_done and len(view.stores) > MAGIC_SHOP
                    and ((self.no_escape() and self.wands_wanted()
                          and self.gold(obs) >= WAND_GOLD + self.gear_reserve(obs))
                         or (self.balrog_protection_short() and self.jewels_wanted(obs)))):
                ready = False
            if not ready or self.max_dlvl < RECALL_FROM or self.supplies_low() or self.recall < 2:
                # The last scroll is the way home, not the way down (M5a).
                return None
            if self.healing_scum_after and (obs.step >= self.healing_scum_after or self.strong.get(HEALING, 0) >= HEALING_DEEP_SCUM):
                self.healing_scum_after = 0
                self.healing_scum_misses = 0
            need = self.restock_needed(obs)
            scum_cap = (RESTOCK_SCUMS_MARKET if (self.balrog_bound() and not self.balrog_ready(obs)
                                                 and (need in ("Resist Heat", "Healing")
                                                      or (need == "Balrog weapons" and self.balrog_market_scum(obs))))
                        else RESTOCK_SCUMS_BALROG if (self.balrog_bound() and not self.balrog_ready(obs))
                        else RESTOCK_SCUMS_DEEP_SOFT if (self.goal.threat_depth
                                                         and ((need == "Restore Life Levels" and self.restores.get(RESTORE_LIFE, 0) > 0)
                                                              or (need == "Healing" and self.strong.get(HEALING, 0) > 0)
                                                              or need == "Magic Mapping"
                                                              or (need == "Teleportation" and self.short_escape(obs)
                                                                  and not any(s in self.magic.known
                                                                              for s in (PHASE_DOOR, TELEPORT_SELF, PORTAL)))))
                        else RESTOCK_SCUMS_DEEP if (self.goal.threat_depth
                                                    and (need in ("Restore Life Levels", "Healing")
                                                         or (need == "Teleportation" and not self.short_escape(obs))))
                        else RESTOCK_SCUMS)
            if (need is not None and self.gold(obs) >= MARKET_GEAR_GOLD and self.recall >= 3
                    and not self.level.restock_done
                    and obs.step >= getattr(self, "restock_scum_after", 0)
                    and (self.restock_scumming or self.restock_scums < scum_cap)):
                down = self.descend(obs, view)
                if down is not None:
                    if not self.restock_scumming:   # a trip begun, not each step to the stairs
                        self.restock_scums += 1
                    self.restock_scumming = True
                    return Decision(down.key, "restock", f"short of {need} with "
                                                         f"{self.gold(obs)} gold: {down.reason} for a restock")
            if need is not None and self.restock_scums >= scum_cap:
                self.restock_scum_after = obs.step + GEAR_TRIP_WAIT
                if need == "Healing" and obs.clvl < MAX_CLVL:
                    self.healing_scum_misses += 1
                    self.healing_scum_after = obs.step + 4 * GEAR_TRIP_WAIT
            self.restock_scums = 0
            self.level.restock_done = True
            if not self.recall_returns(obs):
                # Recall goes back to the deepest level: not when that is too
                # deep to stay (resupply's too_deep), or the bot climbs, recalls
                # up and recalls down again. A level-25 Balrog graduate went
                # DL28-27-26-town-DL28 over and over (M8, 2026-11-02). The
                # stairs go down a level at a time instead. RECALL_CLIMB levels
                # too deep is a climb, as a player takes the first stairs up: level-37
                # Priests whose deepest was DL38 walked down from DL1 every
                # town trip (C64 Balrog, 2026-11-09).
                return None
            mp, mmp = self.magic.mana(obs)
            to_balrog = self.balrog_bound() and self.max_dlvl >= BALROG_DLVL and (obs.hp < obs.mhp or mp < mmp)
            # Any recall down rests first when badly hurt: a clvl 19 Elf
            # Ranger restored in town at 48 of 120 HP recalled to DL15-16 and
            # died there, restore after restore (C64 Balrog, 2026-11-18).
            hurt = obs.hp < RECALL_REST_HP * obs.mhp
            if (to_balrog or hurt) \
                    and not self.no_food and not any(chebyshev(p, view.pos) <= 1 for p in view.creatures):
                # Down to the Balrog at full mana, as a player goes: recall
                # lands off the stairs, where a dive level has no rest. A clvl
                # 40 Priest read it at 76-105 of 161, met the Balrog with half,
                # recalled out, and each return was a Balrog at full HP (C64
                # Balrog, 2026-11-12). Townspeople in view stop each rest
                # after a turn or so, and it rests on: kept for none in view,
                # it rested once in 35 reads (same day). Not beside one, and
                # after TOWN_REST_STRIKES rests that gained nothing, Word of
                # Recall all the same: no stall on a rest the game refuses.
                total = obs.hp + mp
                if self.level.rested is not None and total <= self.level.rested:
                    self.level.rest_strikes += 1
                self.level.rested = max(total, self.level.rested or 0)
                if self.level.rest_strikes < TOWN_REST_STRIKES:
                    return Decision(KEY_AUTOREST, "rest", f"HP {obs.hp}/{obs.mhp} MP {mp}/{mmp}: rest before "
                                                          + ("Word of Recall to the Balrog" if to_balrog
                                                             else "Word of Recall"))
        elif not (self.food_low() and self.sealed(view)) and not self.stuck(view) and not self.lightless() \
                and not self.far_above_deepest(obs) and not self.hopping_out() and (
                obs.dlvl < RECALL_FROM or not self.needs_resupply(obs)) and not (
                self.draining >= DRAIN_RESTS and obs.hp < DRAIN_RECALL_HP * obs.mhp) and not (
                self.level.summoned is not None and obs.step - self.level.summoned <= SUMMON_MEMORY
                and not (view.stairs_up() | view.stairs_down())
                and not (self.goal.threat_depth and obs.clvl >= THREAT_DEPTH_FROM
                         and not self.recall_returns(obs)
                         and obs.hp >= DEEP_HEAL_HP * obs.mhp and self.short_escape(obs))):
            # A summoner on a level with no staircase known: Word of Recall is
            # the way out (deep goal).
            # Draining away with nothing to cure it: the Temple is a recall
            # away, 15-35 turns at a point a turn (deep goal).
            # Sealed in and short of food, any depth: the only other way out
            # is a secret door the searches have not found (M4 round 53: 4
            # of 11 reach_dl10 deaths starved searching).
            return None
        if obs.step < self.blind_until:
            return None
        self.picking, self.listed = RECALL, False
        return Decision(ord("R"), "recall", "read Word of Recall")

    def press_on(self, obs: Observation, view: View) -> Decision | None:
        """Walking down to where it hunts, more than RECALL_WALK_LEVELS above
        its deepest level: on a down staircase it may take, down at once,
        before the attack layers, as a player walking down does; a fight
        there is worth nothing at its level. Not hurt (PRESS_ON_HP): the
        heals come first. A clvl 36 Human Ranger whose deepest was DL40
        arrived on a down staircase on each of DL1-34 and shot at what was
        there, 35,000 shots and 45,000 prompt keys, 96% of a run above DL30
        (C64 Balrog, 2026-11-22)."""
        if not self.walking_down(obs):
            return None
        decision = self.descend(obs, view)   # the stairs underfoot, else the path to known ones
        if decision is not None:
            return Decision(decision.key, decision.layer,
                            f"DL{obs.dlvl}, far above DL{self.max_dlvl}: {decision.reason}, nothing here to fight for")
        target = self.max_dlvl - RECALL_WALK_LEVELS
        if (self.mapping_scrolls > MAPPING_DEEP_KEEP
                and self.mapping_scrolls - MAPPING_DEEP_KEEP >= max(1, target - obs.dlvl)
                and not self.far_above_deepest(obs)
                and not self.supplies_low()
                and not self.level.mapped
                and obs.step >= self.blind_until and not self.unseen_attack and not self.close_threats(obs, view)):
            self.level.mapped = True
            self.picking, self.listed = MAGIC_MAPPING, False
            return Decision(ord("R"), "scout",
                            f"DL{obs.dlvl}, far above DL{self.max_dlvl}: read Scroll of Magic Mapping for the down stairs")
        return None

    def walking_down(self, obs: Observation) -> bool:
        """More than RECALL_WALK_LEVELS above its deepest level, not hurt
        (PRESS_ON_HP), and ready for deeper: on the way down to where it
        hunts (press_on), where shots and Orbs at what lives there are
        wasted keys."""
        # Not on its way home for Word of Recall: out of it, a clvl 39 Human
        # Mage climbed for town from DL4, took each down staircase it arrived
        # on from DL3, and went between the two for 9,000 steps a trip (C64
        # Balrog, 2026-11-24). Town again restocks the shops.
        return (0 < obs.dlvl < self.max_dlvl - RECALL_WALK_LEVELS and obs.hp >= PRESS_ON_HP * obs.mhp
                and self.deeper_ok(obs) and not self.wants_recall(obs)
                and not self.restock_scumming and not self.recalling)

    def far_above_deepest(self, obs: Observation) -> bool:
        """Many levels above a deepest level it may go back to, with the two
        Word of Recall reads that take it there (to town, and back down): a
        player reads one rather than walk. Balrog runs restart from a
        checkpoint saved on DL1, and level-38 Priests walked down from there,
        bouncing DL3-DL4, toward DL37 (C64 Balrog, 2026-11-09)."""
        return (obs.dlvl > 0 and self.recall >= 2 and self.max_dlvl - obs.dlvl > RECALL_WALK_LEVELS
                and self.recall_returns(obs) and not self.supplies_low())

    def still_there(self, pos: Pos, obs: Observation) -> bool:
        """The creature at ``pos`` has stood there STILL_STEPS or more."""
        since = self.level.still.get(pos)
        return since is not None and obs.step - since[1] >= STILL_STEPS

    def lightless(self) -> bool:
        """Dark with nothing to light: no torch, and no lantern with oil. The
        way up cannot be seen, at any depth (M5b round 44, seed 1003: 60
        trips between DL1 and DL2 hunting for an up staircase in the dark)."""
        return self.dark and not self.torches and not (self.lamp and self.oil)

    def stuck(self, view: View) -> bool:
        """No new map or experience for a long while (searching a sealed
        pocket, wandering a level): Word of Recall is the way out whatever
        the food (M4 rounds 78-80: ~10 of ~33 deaths a round searched or
        wandered a level until they starved)."""
        return self.level.since_progress >= STUCK_STEPS

    @staticmethod
    def _gold_match(obs: Observation) -> re.Match[str] | None:
        return STATUS_GOLD.search(obs.rows[23]) or STATUS_GOLD.search(obs.rows[21])

    @staticmethod
    def gold(obs: Observation) -> int:
        """The status line's gold. "AU:739K" is 739,000: read as 739 from
        the K format's arrival (2026-11-05), rich C64 characters took no gear
        trips and bought nothing dear (2026-11-06)."""
        match = Brain._gold_match(obs)
        if not match:
            return 0
        mult = 1_000_000 if match.group(2) == "M" else 1000 if match.group(2) == "K" else 1
        return int(match.group(1)) * mult

    @staticmethod
    def gold_capped(obs: Observation) -> bool:
        """True when the status line shows the 24-bit gold cap ("16777K" / "16M")."""
        match = Brain._gold_match(obs)
        if not match:
            return False
        if match.group(2) == "M":
            return int(match.group(1)) >= 16
        return int(match.group(1)) * (1000 if match.group(2) == "K" else 1) >= GOLD_CAP_SHOWN

    @staticmethod
    def store_or_status_gold(obs: Observation) -> int:
        """Gold from the status line (row 23) or the store screen's ``Gold: N`` line."""
        gold = Brain.gold(obs)
        if gold:
            return gold
        if len(obs.rows) > STORE_GOLD_ROW:
            store_match = re.search(r"Gold:\s*(\d+)", obs.rows[STORE_GOLD_ROW])
            if store_match:
                return int(store_match.group(1))
        return 0

    def curse_scroll_wanted(self) -> bool:
        prayer = self.magic.known.get("Remove Curse")
        return (self.cursed_equipment and not self.remove_curse_scrolls
                and (prayer is None or prayer.level > self.clvl or "Remove Curse" in self.magic.refused))

    def finish_wear(self, messages: str, command: bool = False) -> None:
        """Change equipment knowledge only after the game confirms wearing it."""
        if "You feel cleansed." in messages:
            self.cursed_equipment = False
        cursed = "cannot remove" in messages and "cursed" in messages
        if cursed:
            self.cursed_equipment = True
            self.potions_done = False
        name = self.wearing_name
        if name is None:
            return
        if cursed:
            if name not in self.to_wear:
                self.to_wear.insert(0, name)
            self.wearing_name = None
            return
        if "You are wearing" not in messages and "You are wielding" not in messages:
            if command:
                self.wearing_name = None
                self.equip_checked = False
            return
        self.wearing_name = None
        kind, change = self.gear.pop(name)
        if kind == "weapon":
            self.weapon = change
        elif kind == "jewel":
            self.jewels[change[0]] = change[1]
            self.jewel_names[change[0]] = name
        else:
            old = self.resists_of(self.armour_names.get(change[0], ""))
            self.armour[change[0]] = change[1]
            self.armour_names[change[0]] = name
            self.worn_resists = (self.worn_resists - old) | self.resists_of(name)

    def wear(self, obs: Observation, view: View) -> Decision | None:
        """Wield or wear what was bought, in town before going down; a ring or
        amulet found below as soon as nothing is close (jewel_better); and
        arm any newly carried launcher into EQUIP_SECONDARY so SHIFT+X swaps."""
        if self.secondary_stage == "wear_launcher" and self.launcher is not None:
            self.picking, self.listed = self.launcher, False
            self.wielding_launcher = True
            self.secondary_armed = True
            self.secondary_stage = "swap_to_melee"
            return Decision(KEY_WEAR, "wear", f"wield the {self.launcher}")
        if self.secondary_stage == "swap_to_melee":
            self.wielding_launcher = False
            self.secondary_stage = None
            self.last_exchange = "to_melee"
            return Decision(KEY_EXCHANGE, "wear", f"swap back to the {self.weapon[0]}")
        if obs.dlvl == 0 and self.melee_stowed:
            self.melee_stowed = False
            self.wielding_launcher = False
            self.last_exchange = "to_melee"
            return Decision(KEY_EXCHANGE, "wear", f"restore {self.weapon[0]} from secondary slot")
        if obs.dlvl == 0 and self.launcher is not None and not self.secondary_armed and not self.secondary_blocked:
            if self.wielding_launcher:
                self.picking, self.listed, self.wielding_launcher = self.weapon[0], False, False
                return Decision(KEY_WEAR, "wear", f"wield the {self.weapon[0]} before arming {self.launcher}")
            self.secondary_stage = "wear_launcher"
            self.last_exchange = "stow"
            return Decision(KEY_EXCHANGE, "wear", f"stow the {self.weapon[0]} for the {self.launcher}")
        if not self.to_wear:
            return None
        if self.cursed_equipment:
            if obs.dlvl != 0 or self.close_threats(obs, view):
                return None
            if self.magic.can(obs, "Remove Curse"):
                return Decision(*self.magic.pray("Remove Curse", "equipment is cursed: cast Remove Curse before replacing it"))
            if self.remove_curse_scrolls and obs.step >= self.blind_until:
                self.picking, self.listed = REMOVE_CURSE_SCROLL, False
                return Decision(ord("R"), "wear", "equipment is cursed: read Remove Curse before replacing it")
            return None
        found_below = JEWEL_NAME.match(self.to_wear[0].strip()) or EGO_RESIST.search(self.to_wear[0])
        if obs.dlvl != 0 and not (found_below and not self.close_threats(obs, view)):
            return None
        is_weapon = self.gear.get(self.to_wear[0], (None,))[0] == "weapon"
        if is_weapon and (self.melee_stowed or (self.wielding_launcher and self.secondary_armed)):
            self.wielding_launcher = False
            self.melee_stowed = False
            self.secondary_blocked = False
            self.last_exchange = "to_melee"
            return Decision(KEY_EXCHANGE, "wear", f"swap back to the {self.weapon[0]} before wielding {self.to_wear[0]}")
        ring = JEWEL_NAME.match(self.to_wear[0].strip())
        right = self.jewel_names.get("Ring", "(none)")
        if ring and ring.group(2) == "Ring" and right != "(none)" and self.jewel_names.get("Ring2", "(none)") != "(none)" \
                and self.jewels.get("Ring", 0) < self.jewels.get("Ring2", 0):
            # Both hands worn: the game puts a ring on the left (core/
            # player_item_commands.s), so the weaker right ring comes off first.
            self.taking_off = self.picking = right
            self.takeoff_keep, self.listed = True, False
            return Decision(KEY_TAKEOFF, "wear", f"take off the {right}: the {self.to_wear[0]} goes on in its place")
        if is_weapon:
            self.wielding_launcher = False
            self.melee_stowed = False
            self.secondary_blocked = False
        self.picking, self.listed = self.to_wear.pop(0), False
        return Decision(KEY_WEAR, "wear", f"wear the {self.picking}")

    def market_worth_it(self, obs: Observation) -> bool:
        """A Black Market trip for Word of Recall with plenty of gold, or, rich,
        for its enchanted armour and weapons (``gear_pick``)."""
        gold = self.gold(obs)
        return (self.recall < self.recall_reserve() and gold >= MARKET_GOLD) or gold >= MARKET_GEAR_GOLD

    def temple_worth_it(self, obs: Observation) -> bool:
        """A Temple trip only with the gold for what is wanted there."""
        gold = self.gold(obs)
        book = self.book_wanted(obs)
        return (self.clw < self.clw_reserve() and gold >= CLW_GOLD) or \
            self.curse_scroll_wanted() or \
            (self.strong_wanted() and gold >= STRONG_GOLD[CSW]) or \
            (self.recall < self.recall_reserve() and gold >= RECALL_GOLD) or \
            (self.life_restore_wanted() and gold >= RESTORE_GOLD) or \
            (book is not None and book not in MAGE_BOOKS and gold >= BOOK_GOLD.get(book, 0))

    def quaff(self, obs: Observation, view: View) -> Decision | None:
        """Badly hurt with a Cure Light Wounds potion: drink it (M4), in town
        too (M5b round 3: poison drained characters there, where the bot never
        rests).

        Not beside creatures that are all slower than the player while a
        step away exists: a potion heals ~8 while a Creeping Coins nest hits
        for ~12 a turn, and stepping away costs nothing they can catch up
        to (M5a round 10: a Half-Elf drank five in a row beside them and
        died). Out of reach, the next decision drinks.

        A known Cure Light Wounds is prayed before the potion even one blow
        from death: drinking first at low levels (the prayer can fail) cost
        Gnome and Elf Priests 5 of 40 on reach_dl8 (M5f round 7 A/B)."""
        strong = next((k for k in self.strong if self.potion_ready(k, obs)), None)
        try:
            xp_drained = obs.dlvl == 0 and obs.max_xp > 0 and obs.xp < obs.max_xp
        except (AssertionError, AttributeError):
            xp_drained = False
        drained = self.drained | ({LIFE} if xp_drained else set())
        restore = next((k for k, stats in RESTORERS.items()
                        if drained.intersection(stats) and self.restores.get(k)
                        and not (k.startswith("Mushroom") and (self.no_food or (obs.dlvl > 0 and self.food > 0)))
                        and (k != RESTORE_LIFE
                             or obs.dlvl == 0
                             or (obs.clvl < MAX_CLVL and getattr(self, "max_clvl", 0) >= MAX_CLVL)
                             or self.life_drained_enough(obs, self.restores.get(k, 0)))), None)
        if restore is not None and not self.close_threats(obs, view):
            self.picking, self.listed = restore, False
            stats = "/".join(s for s in RESTORERS[restore] if s in self.drained)
            if restore.startswith("Mushroom"):
                return Decision(KEY_EAT, "quaff", f"{stats} drained: eat {restore}")
            return Decision(ord("Q"), "quaff", f"{stats} drained: drink {restore}")
        gain = next((k for k, n in self.gains.items() if n), None)
        about = max(self.remembered_bursts(obs), default=0) >= RESIST_WORTH * obs.hp
        if gain is not None and not self.close_threats(obs, view) and not about \
                and self.level.deadly is None and self.level.balrog_seen is None:
            # Not with a breather about, unseen after a phase: a clvl 40
            # Priest drank Gain Intelligence with the Balrog breathing from
            # out of sight, then took its 332 (C64 Balrog, 2026-11-11).
            # A stat for good, as a player drinks one the moment it is known.
            self.picking, self.listed = gain, False
            return Decision(ord("Q"), "quaff", f"drink {gain[len('Potion of '):]}")
        if obs.step < self.blind_until and self.clw:
            # Cure Light Wounds cures blindness (VMS potions.inc case 13; Moria8
            # since 2026-10-31): the scroll can then be read.
            self.picking, self.listed = CLW, False
            return Decision(ord("Q"), "quaff", "blind: drink Cure Light Wounds")
        poisoned = self.poisoned or self.draining >= DRAIN_RESTS
        if self.neutralize and poisoned and obs.hp < DRAIN_RECALL_HP * obs.mhp and not self.adjacent \
                and not any(self.magic.can(obs, cure) for cure in (CURE_POISON, NEUTRALIZE_POISON, SLOW_POISON)):
            # Out of the fight with no cure to cast: a Black Mamba's bites
            # stack poison, and Gnome Mages at 1 mana drained to death after
            # it (C128, 2026-11-05). Not beside it: the next bite poisons again.
            self.picking, self.listed = NEUTRALIZE, False
            return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp} poisoned: drink Neutralize Poison")
        if self.strong[CCW] and self.draining >= DRAIN_RESTS and obs.hp < DRAIN_RECALL_HP * obs.mhp:
            # Cure Critical Wounds also cures poison; Serious does not (VMS
            # potions.inc cases 14-15).
            strong = CCW
            self.picking, self.listed = strong, False
            return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp} draining: drink {strong[len('Potion of '):]} Wounds")
        burst = max(self.remembered_bursts(obs, lasting=True), default=0)
        if obs.dlvl and burst >= obs.hp and obs.hp < obs.mhp:
            # A breath remembered on the level kills at this HP: the big heal
            # prayer before any potion, as a player does. A clvl 40 Priest
            # teleported from an unseen Ancient Multi-Hued Dragon at 186/879,
            # waited for Word of Recall drinking Cure Serious and Cure Light
            # (+10 each) with Holy Word known, and was breathed on (C64
            # Balrog, 2026-11-13).
            for spell in (HOLY_WORD, HEAL):
                if self.magic.can(obs, spell):
                    return Decision(*self.magic.pray(spell, f"HP {obs.hp}/{obs.mhp} under a breath of {burst}: pray {spell}"))
        danger = self.danger(view.pos, view, obs)
        breath = self.level.breath
        active_breath = breath is not None and obs.step - breath[0] < UNSEEN_BREATH_STEPS
        if obs.dlvl and danger == 0 and obs.hp < obs.mhp and (not active_breath or self.recalling or obs.hp < 0.2 * obs.mhp) and (
                (burst >= BREATH_LETHAL * obs.hp
                 and (burst < BREATH_LETHAL * obs.mhp or obs.hp < DEEP_HEAL_HP * obs.mhp))
                or (obs.dlvl >= SCOUT_FROM and obs.hp < DEEP_HEAL_HP * obs.mhp
                    and (self.unseen_attack or self.level.retreat_to is not None))):
            # A lethal breath remembered on the level or a committed retreat
            # deep: heal with a potion before ``retreat`` walks at single-digit
            # HP (a clvl 39 Gnome Rogue at 8/355 HP holding 25 Cure Critical /
            # Serious walked 13 steps for the stairs until an Ancient Blue
            # Dragon killed it, C64 Balrog, 2026-11-25).
            save_healing = not active_breath and (
                burst < BREATH_LETHAL * obs.hp or self.breath_save_healing(obs, burst))
            heal = self.heal_now(obs, f"HP {obs.hp}/{obs.mhp}: a breath of {burst} about"
                                 if burst >= BREATH_LETHAL * obs.hp
                                 else f"HP {obs.hp}/{obs.mhp} deep, retreating", save_healing=save_healing)
            if heal is not None:
                return heal
        if not (self.clw or strong) or (obs.hp >= QUAFF_HP * obs.mhp and not (
                (self.under_spell(obs, view) or self.under_blow(obs, view)) and not self.magic.can(obs, CURE_LIGHT))):
            return None
        beside = {p for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1 and not self.stationary(c)}
        if beside and all(self.slow(view.creatures[p]) for p in beside):
            away = self.walk_away(view, beside)
            if away is not None:
                return Decision(away.key, "retreat", "hurt beside slow creatures: step away before drinking")
        # Only a potion that outruns what the creatures beside do a turn, as
        # for a prayer: a level-25 Half-Troll drank seven, Cure Serious then
        # Cure Light, beside a Swordsman and a Stone Giant that took more
        # back each turn, and died with none left (M8, 2026-11-02). Fighting
        # on, phasing or leaving does better.
        # The potion rule (maintainer, 2026-11-03): with nothing that can
        # hurt the character, rest instead; else only a potion that leaves it
        # alive after the next turn (danger under HP plus the heal) and heals
        # at least a third of the danger ("no rope-a-doping").
        if danger == 0 and not (self.poisoned or self.draining):
            return None
        # Weakest that answers first, then the rest by strength: Healing when
        # none of the cures outruns the danger.
        order = ([strong, CLW] if strong is not None and (not self.clw or obs.mhp - obs.hp > STRONG_DEFICIT)
                 else [CLW]) + sorted((k for k in self.strong if self.potion_ready(k, obs)), key=POTION_HEAL.get)
        potion = next((k for k in order if k is not None and self.potion_ready(k, obs)
                       and danger < obs.hp + POTION_HEAL[k] and POTION_HEAL[k] >= danger / 3), None)
        if potion is None and obs.hp < RETREAT_HP * obs.mhp and not self.can_phase(obs) \
                and any(not self.stationary(c) for c in self.adjacent):
            # The third of the danger asks for a better way out ("phasing or
            # leaving does better"): with none, a potion that still outlasts
            # the next turn beats melee. Mages at clvl 17-22 spent their mana,
            # then fought to the death holding five Cure Light Wounds (C128,
            # 2026-11-04: 23 of 25 such deaths). Not when no potion outlasts it.
            potion = next((k for k in sorted(POTION_HEAL, key=POTION_HEAL.get, reverse=True)
                           if self.potion_ready(k, obs) and danger < obs.hp + POTION_HEAL[k]), None)
        if potion is None:
            return None
        self.picking, self.listed = potion, False
        return Decision(ord("Q"), "quaff", f"HP {obs.hp}/{obs.mhp}: drink {drink_name(potion)}")

    def no_escape(self) -> bool:
        """Deep with no long escape item or learned, usable long escape spell."""
        return (self.teleport_reserve() > 0 and not self.teleports
                and self.wands.get(TELEPORT_STAFF, 0) <= 0
                and not any(name in self.magic.known
                            and self.magic.known[name].level <= self.clvl
                            and name not in self.magic.refused
                            for name in (TELEPORT_SELF, PORTAL)))

    def restock_short(self) -> bool:
        """Short enough of strong potions or Phase Door for a town trip (M7),
        or deep with no long escape left: no Scroll of Teleportation, no
        charged Staff of Teleportation, no Teleport Self. A clvl 39 Warrior
        read its last scroll on DL37 and met the Ancient White Dragon again
        with none (C64 Balrog, 2026-11-13)."""
        return (self.strong_wanted() and (not any(self.strong.values()) or not self.phase)) or self.no_escape() \
            or self.life_restore_short()

    def life_restore_short(self) -> bool:
        """Rich, its hunting depth below the drain limit, and no Restore Life
        Levels: a town trip for them (restock). Out of them, a clvl 39 Human
        Mage with 16M gold hunted DL23 under the limit until something else
        sent it home (C64 Balrog, 2026-11-25)."""
        return (self.goal.threat_depth and self.clvl < MAX_CLVL and not self.restores.get(RESTORE_LIFE, 0)
                and self.max_dlvl > DRAIN_BARE_DLVL + RECALL_WALK_LEVELS and self.gold_seen >= MARKET_GEAR_GOLD)

    def strong_wanted(self) -> bool:
        """Fewer than ``strong_reserve`` stronger potions from STRONG_LEVEL (M7)."""
        return ("strong_potions" in self.goal.tactics and self.clvl >= STRONG_LEVEL
                and self.strong.get(HEALING, 0) < HEALING_RESERVE
                and sum(self.strong.values()) < self.strong_reserve())

    def strong_reserve(self) -> int:
        """STRONG_RESERVE, more the deeper it has been: a level-34 Priest with
        245 HP met DL31 with one Cure Serious Wounds at a time (2026-11-07)."""
        return max(STRONG_RESERVE, 5 + self.max_dlvl // STRONG_PER_DLVL)

    def teleport_reserve(self) -> int:
        """TELEPORT_RESERVE once it has been TELEPORT_FROM deep, else none."""
        return TELEPORT_RESERVE if self.max_dlvl >= TELEPORT_FROM else 0

    def mapping_reserve(self) -> int:
        """Scrolls of Magic Mapping carried once rich and deep for classes
        that walk down or lack door/stair detection."""
        if (self.goal.threat_depth and self.max_dlvl >= SCOUT_FROM
                and self.gold_seen >= MARKET_GEAR_GOLD
                and (self.goal.klass in ("warrior", "ranger")
                     or DETECT_DOORS not in self.magic.known)):
            return MAPPING_RESERVE
        return 0

    def phase_reserve(self) -> int:
        """PHASE_RESERVE, more the deeper it has been (an escape a fight)."""
        rich = PHASE_RESERVE_RICH if self.gold_seen >= MARKET_GEAR_GOLD else 0
        return max(PHASE_RESERVE, self.max_dlvl // PHASE_PER_DLVL, rich)

    def phase_door(self, obs: Observation, view: View) -> Decision | None:
        """Badly hurt in contact with no retreat (``retreat`` came first and
        found no step out): read Phase Door. Only beside a breeder, beside
        two or more, or near death: a Paladin stood 250 steps on one square
        killing Blue Worm masses as fast as they bred, every step out into
        contact, and died there (M5b round 11). Away from them, ``retreat``
        and ``stair_scum`` take over."""
        magic = self.magic
        if not self.phase_due(obs):
            return None
        # Escaping means making for the stairs after the phase too (``retreat``
        # commits while hurt and picks the staircase): a level-4 Elf Priest
        # phased from an Orc at 5 HP, saw nothing, explored straight back to
        # it and died (C128, 2026-11-04).
        self.level.retreat_to = self.level.retreat_to or view.pos
        beside = [c for c in self.adjacent if not self.stationary(c)]
        if len(beside) >= 2 and magic.can(obs, SANCTUARY):
            # Sleeps every adjacent creature: the retreat then walks off.
            return Decision(*magic.pray(SANCTUARY, f"HP {obs.hp}/{obs.mhp}, {len(beside)} beside: pray Sanctuary"))
        other_way = self.phase or magic.can(obs, PORTAL) or magic.can(obs, PHASE_DOOR) or magic.can(obs, TELEPORT_SELF)
        grave = (obs.hp < QUAFF_HP * obs.mhp or obs.step < self.heals_losing_until
                 or any(self.dangerous(c, obs) for c in beside))
        far = self.far_escape(obs, f"HP {obs.hp}/{obs.mhp}, no way out") if grave or not other_way else None
        if far is not None:
            # Far, not a few squares: a fast creature caught every Phase Door.
            return far
        close = [p for p, c in view.creatures.items() if chebyshev(p, view.pos) == 1 and not self.stationary(c)]
        if self.wands.get(TELEPORT_AWAY, 0) > 0 and len(close) == 1 and (grave or not other_way):
            step = (close[0][0] - view.pos[0], close[0][1] - view.pos[1])
            self.picking, self.listed, self.pending, self.last_aimed = TELEPORT_AWAY, False, DIRS[step], TELEPORT_AWAY
            return Decision(KEY_AIM, "phase", f"HP {obs.hp}/{obs.mhp}, no way out: aim the {TELEPORT_AWAY} at "
                                              f"'{view.creatures[close[0]].glyph}'")
        if (self.level.phased is not None and obs.step - self.level.phased <= PHASE_AGAIN
                and magic.can(obs, TELEPORT_SELF)):
            # A Phase Door that lands back in contact is no escape: a level-21
            # Mage cast it 30 times in a Vorpal Bunny swarm on DL17, each jump
            # among more of them, and died with Teleport Self known (C128,
            # 2026-11-05). Far, then the stairs.
            # Found again and again: leave the level (leave_deadly reads Word
            # of Recall, the teleports covering its wait). A clvl 37 Elf Mage
            # teleported 12 times in 250 steps from an Ancient White Dragon on
            # DL37 that found it each time, spent 146 mana, read Recall at
            # 55 HP and was breathed on waiting (C64 Balrog, 2026-11-13).
            self.level.caught += 1
            if self.level.caught >= CAUGHT_TO_LEAVE and self.level.deadly is None:
                self.level.deadly = view.pos
            return Decision(*magic.pray(TELEPORT_SELF, f"HP {obs.hp}/{obs.mhp}, caught again: cast Teleport Self"))
        if self.phase:
            if obs.step < self.blind_until:
                return None
            self.picking, self.listed = PHASE, False
            self.level.phased = obs.step
            return Decision(ord("R"), "phase", f"HP {obs.hp}/{obs.mhp}, no way out: read Phase Door")
        if magic.can(obs, PORTAL):
            return Decision(*magic.pray(PORTAL, f"HP {obs.hp}/{obs.mhp}, no way out: pray Portal"))
        if magic.can(obs, PHASE_DOOR):
            # The scroll first: the spell can fail (a Ranger's 35%, a Rogue's 55%).
            self.level.phased = obs.step
            return Decision(*magic.pray(PHASE_DOOR, f"HP {obs.hp}/{obs.mhp}, no way out: cast Phase Door"))
        if magic.can(obs, TELEPORT_SELF):
            return Decision(*magic.pray(TELEPORT_SELF, f"HP {obs.hp}/{obs.mhp}, no way out: cast Teleport Self"))
        return None   # Sanctuary known, one beside: nothing that helps (M5b round 24: Portal asked 1,666 times)

    def swarm_recall(self, obs: Observation, view: View) -> Decision | None:
        """A swarm of fast breeders: read Word of Recall at once and fight on
        while it comes. Too fast to walk away from and breeding faster than
        they die, Huge White Bats, Giant Fleas, Lice and Gnats killed 51
        characters on 2026-11-06, nearly all with Word of Recall and potions
        unused (levels 19-30 on the Balrog queue)."""
        if obs.dlvl == 0:
            return None
        breeders, steps = knowledge.breeder_kinds(), self.speed_steps()
        swarm = sum((c.glyph, c.level) in breeders and self.motion.moves_for(c, steps) > 1
                    and not self.stationary(c) for c in view.creatures.values())
        if swarm < SWARM_RECALL:
            return None
        if self.recall and not self.recalling and obs.step >= self.blind_until:
            self.picking, self.listed = RECALL, False
            return Decision(ord("R"), "recall", f"{swarm} breeders in view: read Word of Recall")
        # No Recall (or waiting for it): fight through to a staircase, any
        # way. A level-25 Dwarf with none stood on one DL4 square 700 steps
        # among 18 Giant White Lice, drank 23 strong potions and 9 Cure Light
        # Wounds, and died there (C64 Balrog, 2026-11-06).
        here = view.type_at(*view.pos)
        if here in (TYPE_STAIRS_UP, TYPE_STAIRS_DN):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "retreat",
                            f"{swarm} breeders in view: take the stairs")
        step = view.step_toward(view.stairs_up() | view.stairs_down(), avoid_monsters=False)
        return self.move(view, step, "retreat", f"{swarm} breeders in view: fight through to the stairs")

    def phase_due(self, obs: Observation) -> bool:
        """``phase_door`` will act now: an escape at hand, and badly hurt in
        contact beside a breeder, two or more, or near death, or beside an
        outmatched creature at any HP. An outmatched creature in contact (a
        naga: too strong by the lore, no faster than a walk) is left before
        the fight: four Human Priests met DL5 Green Nagas at full HP, every
        step to the stairs past them, and fought them to the end (M5b round
        53)."""
        beside = [c for c in self.adjacent if not self.stationary(c)]
        # Deep goal: just after a summoning or a ghost's strike, anything in
        # contact is escaped at once: characters at clvl 23 on DL26 went from
        # 146 HP to dead in three turns beside a Quylthulg's Banshee (M7
        # queue, 2026-10-31), the stairs and Word of Recall too slow.
        # Not from what is far beneath the character, unhurt: a level-37
        # Priest prayed Portal at 285/285 beside a level-11 Nasty little Gnome
        # that had summoned help, four times (C64 Balrog, 2026-11-08).
        summoned = ("summon_phase" in self.goal.tactics and self.level.summoned is not None
                    and obs.step - self.level.summoned <= SUMMON_MEMORY
                    and (obs.hp < RETREAT_HP * obs.mhp
                         or any(c.level * SUMMON_PEER_DEN >= obs.clvl * SUMMON_PEER_NUM
                                and not self.melee_kills(obs, c) for c in beside)))
        outmatched = summoned or any(self.dangerous(c, obs) for c in beside) or obs.step < self.heals_losing_until
        # Hit by what cannot be seen (blind, or invisible) while the heals
        # lose: the escape too, with nothing beside in view.
        unseen = not beside and self.attacked and obs.step < self.heals_losing_until
        if unseen and obs.dlvl and self.can_phase(obs):
            return True
        if obs.dlvl == 0 or not beside or (obs.hp >= RETREAT_HP * obs.mhp and not outmatched) or not (
                self.can_phase(obs) or self.magic.can(obs, SANCTUARY)):
            return False
        breeders = knowledge.breeder_kinds()
        return (len(beside) >= 2 or any((c.glyph, c.level) in breeders for c in beside)
                or obs.hp < QUAFF_HP * obs.mhp or outmatched)

    def far_escape(self, obs: Observation, why: str) -> Decision | None:
        """A long jump across the level, not a few squares: the Staff of
        Teleportation while it has charges, else a Scroll of Teleportation.
        None while blind (neither can be used) or with neither held."""
        if obs.step < self.blind_until:
            return None
        if self.wands.get(TELEPORT_STAFF, 0) > 0:
            self.picking, self.listed, self.last_aimed = TELEPORT_STAFF, False, TELEPORT_STAFF
            return Decision(KEY_USE, "phase", f"{why}: use the {TELEPORT_STAFF}")
        if self.teleports:
            self.picking, self.listed = TELEPORT_SCROLL, False
            return Decision(ord("R"), "phase", f"{why}: read {TELEPORT_SCROLL}")
        return None

    def can_phase(self, obs: Observation) -> bool:
        """A Phase Door or Teleportation scroll held, or Portal, Phase Door or Teleport Self castable now."""
        magic = self.magic
        return bool(self.phase) or bool(self.teleports) or magic.can(obs, PORTAL) or magic.can(obs, PHASE_DOOR) or magic.can(obs, TELEPORT_SELF) \
            or self.wands.get(TELEPORT_STAFF, 0) > 0 or self.wands.get(TELEPORT_AWAY, 0) > 0

    def drop_junk(self, obs: Observation, view: View) -> Decision | None:
        """A full pack refused every purchase: worn-out armour and weapons
        replaced by better ones, and burnt-out torches, stayed in it, and two
        Dwarf Priests hopped between town and DL 1 for 4,000 steps unable to
        buy food (M5b round 29). Drop one thing the bot has no use for,
        with nothing in view."""
        if self.regroup:
            self.regroup = False
            return Decision(KEY_PICKUP, "drop", "pick the stack up again: it joins its twin")
        if "No room on the floor." in message_text(obs):
            # The level's floor-item table is full. Avoid repeated failed drops.
            self.more_junk = self.pack_full = False
            self.drop_after = obs.step + DROP_RETRY
            return None
        threats = self.threats(view)
        if obs.dlvl == 0:
            # Townspeople are nearly always in view: only one close stops it,
            # or nothing was ever dropped in town and every visit's purchases
            # were refused (2026-11-06: 70 and 170 Word of Recall refusals).
            threats = {p for p in threats if chebyshev(p, view.pos) <= 2}
        if (self.pack_full and self.dark and self.torches and self.clw and self.clw_replaced()
                and not threats):
            # A stacked spare torch cannot replace a burnt one in a full
            # pack; drinking redundant cures frees a slot even if the floor
            # item table is full and dropping anything is impossible.
            self.picking, self.listed, self.dropping = CLW, False, False
            return Decision(ord("Q"), "light", "full pack: drink spare light cures to replace the torch")
        if obs.dlvl == 0 and not (self.pack_full or threats) and obs.step >= self.drop_after \
                and (limit := self.weight_limit()) is not None and (carried := self.carried_weight()) is not None \
                and carried > limit - WEIGHT_HEADROOM:
            # Room kept before the stores refuse: refusals came 54 per 100,000
            # Balrog steps once the weight carried was counted on loading, and
            # the refused were the food, Word of Recall and potions bought
            # last (C64 Balrog, 2026-11-19). drop_prompt sheds by its tiers,
            # once the fresh list confirms the estimate.
            self.pack_full = self.too_heavy = self.headroom_shed = True
        if (obs.dlvl == 0 and not (self.pack_full or threats) and obs.step >= self.drop_after
                and self.balrog_no_devices() and self.pack_listed is not None
                and any(name.startswith(("Wand of", "Staff of")) for name, _ in self.pack_listed)):
            # Dump wands and staffs in town before diving to DL50 so the Balrog
            # cannot heal 100 HP/charge from AT_EAT_CHARGES.
            self.pack_full = True
        if not (self.pack_full or self.more_junk) or obs.step < self.drop_after or threats:
            return None
        self.dropping, self.listed = True, False
        return Decision(KEY_DROP, "drop", "pack full: drop what is not needed")

    def spare_launcher(self, name: str, matches: list[re.Match[str] | None]) -> bool:
        """A launcher in the pack with none of its ammunition there: a clvl 29
        Halfling Rogue's 20 lb Heavy Crossbow without a Bolt was what its pack
        held when the stores refused its food (C64 Balrog, 2026-11-19)."""
        launcher = next((k for k in LAUNCHERS if name.startswith(k)), None)
        if launcher is None:
            return False
        ammo = AMMO_KINDS.get(LAUNCHERS[launcher][0], (LAUNCHERS[launcher][0],))
        return not any(m and strip_article(m.group(2)).startswith(ammo) for m in matches)

    def spare_weapon(self, name: str) -> bool:
        """A melee weapon in the pack, not the one the launcher wielded put there."""
        if self.wielding_launcher and not self.secondary_armed and name.startswith(self.weapon[0]):
            return False
        kind = knowledge.item_kinds().get(re.split(r" \(| \[", name.strip())[0])
        return kind is not None and kind.melee

    def take_off_for_food(self, obs: Observation, view: View) -> Decision | None:
        """Last resort for food the weight limit refused, the character Weak,
        Faint or out of food, and nothing in the pack left to shed: take off
        the heaviest worn piece but the body armour and the weapon, and drop
        it; the stores sell it again. A clvl 29 Halfling Rogue's pack held a
        book, an empty crossbow and Word of Recall, strength darts had drained
        its STR until the AC 46 worn met the limit, and it starved with 1.1M
        gold (C64 Balrog, 2026-11-19)."""
        if self.taking_off is not None:
            return None
        # In town with room for less than a trip's food (FOOD_TRIP) and
        # nothing in the pack to shed: a worn piece but the body armour goes
        # too, before the General Store.
        trip_short = obs.dlvl == 0 and obs.mode == Mode.COMMAND and self.nothing_to_shed and self.trip_food_short()
        if not (self.food_weight_refused and self.nothing_to_shed) and not trip_short:
            return None
        starving = any(word in status_states(obs) for word in ("Weak", "Faint")) or self.food <= 0
        if not (starving or trip_short) or self.close_threats(obs, view):
            return None
        worn = [(item_weight(self.armour_names[slot]), slot) for slot in SHED_SLOTS
                if self.armour_names.get(slot) and item_weight(self.armour_names[slot]) > 0]
        if not worn and any(word in status_states(obs) for word in ("Weak", "Faint")):
            # Nothing else left, Weak or Faint: the body armour too. The same
            # Rogue, two books in its pack, starved wearing it (2026-11-19).
            slot = "ICAT_ARMOR"
            if self.armour_names.get(slot) and item_weight(self.armour_names[slot]) > 0:
                worn = [(item_weight(self.armour_names[slot]), slot)]
        if not worn:
            return None
        _, slot = max(worn)
        self.taking_off = self.picking = self.armour_names[slot]
        self.listed = False
        return Decision(KEY_TAKEOFF, "drop", f"too heavy to buy food: take off the {self.picking}")

    def drop_prompt(self, obs: Observation) -> Decision:
        """The drop prompt: list the pack, then drop the first item not kept."""
        if obs.stage != "list":
            if not self.listed:
                self.listed = True
                return Decision(ord("?"), "prompt", "list the pack")
        else:
            self.sync_counts(obs.rows[1:], "all")   # the whole pack: every count it can check
            if self.drop_name is not None:
                # The worn piece just taken off for the weight (take_off_for_food).
                name, self.drop_name = self.drop_name, None
                taken = next((m for m in (PACK_ITEM.match(r) for r in obs.rows[1:])
                              if m and base_name(m.group(2)) == base_name(name)), None)
                if taken is not None:
                    self.dropping = self.pack_full = self.too_heavy = self.nothing_to_shed = False
                    self.shopped = False
                    self.reopen_refused()
                    return Decision(ord(taken.group(1).upper()), "prompt", f"drop {name}: too heavy to buy food")
            # The launcher carried and its ammunition only: a level-25 Dwarf
            # kept three launchers, seven stacks of arrows and bolts, three
            # empty lanterns and three burnt-out torches, dropped one item a
            # town trip, and every purchase of light and Word of Recall
            # failed on the full pack (M8, 2026-11-02).
            if self.launcher is not None and self.secondary_armed:
                missiles = self.ammo_kinds()
            elif self.launcher is not None:
                missiles = (self.launcher, *self.ammo_kinds())
            else:
                missiles = (*LAUNCHERS, *AMMO_AVERAGE)
            # The melee weapon is only in the pack when launcher-wielding without EQUIP_SECONDARY.
            # Only the wands and staffs it uses: every "Wand of" kept filled a
            # level-16 Mage's pack until the General Store refused its food
            # and light, and it starved in the dark (C128, 2026-11-05).
            recharging = any(n in self.magic.known and not self.magic.confirmed(n) for n in RECHARGE_SPELLS)
            # Restore Mana for a caster: a half-troll Priest bought one for the
            # Balrog and dropped it as junk (C64 Balrog, 2026-11-12).
            devices = () if self.balrog_no_devices() else (
                *ATTACK_WANDS, TELEPORT_STAFF, TELEPORT_AWAY, *FIGHT_DEVICES, *FOUND_DEVICES)
            useful = (*devices,
                      *((REMOVE_CURSE_SCROLL,) if self.cursed_equipment else ()),
                      *(RECHARGEABLE if recharging else ()),
                      *((RESTORE_MANA,) if self.mana_klass() else ()))
            stowed_melee = (self.weapon[0],) if (self.wielding_launcher and not self.secondary_armed) else ()
            keep = KEEP_PREFIXES + missiles + stowed_melee + tuple(useful)

            matches = [PACK_ITEM.match(row) for row in obs.rows[1:]]
            names = [strip_article(m.group(2)) if m else "" for m in matches]
            # One of each wand or staff, the most charged: they do not stack,
            # and an Elf Rogue's four Wands of Lightning and four of Teleport
            # Away filled its pack (2026-11-05). The rest are spare.
            best: dict[str, tuple[int, int]] = {}
            for i, m in enumerate(matches):
                if m and names[i].startswith(("Wand of", "Staff of")):
                    charges = CHARGES.search(names[i])
                    key = (int(charges.group(1)) if charges else 0, -i)
                    base = names[i].split(" (")[0].strip()
                    best[base] = max(best.get(base, key), key)
            extra = {i for i, m in enumerate(matches) if m and names[i].startswith(("Wand of", "Staff of"))
                     and best[names[i].split(" (")[0].strip()][1] != -i}
            # The three strongest attack wands (2026-11-05: six kinds and five
            # part-burnt torches, one slot each, filled 22-slot packs).
            kinds = sorted({names[i].split(" (")[0].strip() for i, m in enumerate(matches)
                            if m and i not in extra and names[i].split(" (")[0].strip() in ATTACK_WANDS},
                           key=ATTACK_WANDS.get, reverse=True)
            extra |= {i for i, m in enumerate(matches) if m and names[i].split(" (")[0].strip() in kinds[KEEP_ATTACK_WANDS:]}
            # The fullest spare torches only: one beside a lantern worn, else the reserve.
            torches = sorted(((int(t.group(1)), i) for i, m in enumerate(matches)
                              if m and names[i].startswith(TORCH) and (t := LIGHT_TURNS.search(names[i]))),
                             reverse=True)
            extra |= {i for _, i in torches[(1 if self.lamp else self.torch_reserve()):]}
            # The launcher's ammunition in its AMMO_STACKS fullest stacks only:
            # each enchantment and each "magik" one stacks apart, and nine
            # stacks of Bolts filled a clvl 33 Elf Warrior's pack until no store
            # could sell it Word of Recall, and it starved on DL1 with 1.37M
            # gold (C64 Balrog, 2026-11-12).
            if self.launcher is not None:
                shot = LAUNCHERS[self.launcher][0]
                stacks = sorted(((int(c.group(1)) if (c := STACK_COUNT.match(obs.rows[1 + i])) else 1, i)
                                 for i, m in enumerate(matches) if m and names[i].startswith(shot)), reverse=True)
                extra |= {i for _, i in stacks[AMMO_STACKS:]}
            # One copy of each book: books do not stack, and a second
            # Beginners Handbook held the slot a full pack needed for Word of
            # Recall (Balrog queue, 2026-11-09: four clvl 38 Priests walked
            # between town and DL4 for 90 minutes).
            books: set[str] = set()
            for i, m in enumerate(matches):
                if m and names[i].startswith(("Holy Book", "Spellbook")):
                    extra |= {i} if names[i] in books else set()
                    books.add(names[i])

            to_wear = {w.strip() for w in self.to_wear if w.strip()}

            def junk(match: re.Match[str] | None) -> bool:
                if match is not None and matches.index(match) in extra:
                    return True
                raw = match.group(2).strip() if match else ""
                name = strip_article(raw)
                # A burnt-out torch or lantern, and an empty wand or staff: kept,
                # empty wands filled a Warrior's pack one slot each until the
                # stores refused even its food (2026-11-05: 1,254 refusals).
                spent = "(0 turns)" in name or "(0 charges)" in name
                # One the bot has run dry ("No charges left."), though its name
                # shows no count ("(magik)"), with no Scroll of Recharging to
                # fill it: 14 empty devices kept a clvl 32 Gnome Warrior's pack
                # full, the Alchemist refused its Word of Recall, and it walked
                # down from town and starved on DL1 (C64 Balrog, 2026-11-12;
                # 20 of 36 deaths in four hours).
                base = name.split(" (")[0].strip()
                spent |= (base.startswith(("Wand of", "Staff of")) and self.wands.get(base) == 0
                          and not self.recharge_scrolls)
                return match is not None and (spent or not (name.startswith(keep) or self.unknown_kept(name))) \
                    and raw not in self.to_wear \
                    and not any(name == w or name.startswith(w) or w.startswith(name) for w in to_wear)
            # Two stacks of one item: identified and unidentified ones did not
            # stack until 2026-11-09 (inv_add_item), and clvl 38 Priests kept
            # two each of Phase Door, Cure Light Wounds and Neutralize Poison
            # in full packs. Dropped and picked up again, one joins the other.
            counts = [int(c.group(1)) if (c := STACK_COUNT.match(row)) else 1 for row in obs.rows[1:]]
            first: dict[str, int] = {}
            for i, m in enumerate(matches):
                if not m or not names[i].startswith(STACKING):
                    continue
                name = names[i]
                if name in first and counts[first[name]] + counts[i] > 255:
                    # Too many to join: the smaller stack is surplus (a clvl 38
                    # Priest held 248 and 95 Cure Light Wounds, 255 and 78
                    # Neutralize Poison, and a full pack refused its armour,
                    # so it walked down from DL1 with 6 Words of Recall; C64
                    # Balrog, 2026-11-10).
                    spare = i if counts[i] <= counts[first[name]] else first[name]
                    self.dropping = self.pack_full = False
                    if obs.dlvl == 0:
                        if self.refused_at in (None, GENERAL_STORE):
                            self.shopped = False
                        self.reopen_refused()
                    spare_match = matches[spare]
                    assert spare_match is not None
                    return Decision(ord(spare_match.group(1).upper()), "prompt",
                                    f"drop {name}: more than a stack holds")
                if name in first and name not in self.regrouped:
                    self.regrouped.add(name)
                    self.regroup, self.dropping, self.pack_full = True, False, False
                    if obs.dlvl == 0:
                        if self.refused_at in (None, GENERAL_STORE):
                            self.shopped = False
                        self.reopen_refused()
                    return Decision(ord(m.group(1).upper()), "prompt", f"drop {name}: to join its twin stack")
                first.setdefault(name, i)
            for idx, match in enumerate(matches):
                if junk(match):
                    assert match is not None
                    name = match.group(2).strip()
                    rest = [row for j, row in enumerate(obs.rows[1:]) if j != idx]
                    self.sync_counts(rest, "all")
                    base = name.split(" (")[0].strip()
                    if base.startswith(("Wand of", "Staff of")) and not any(
                            n.split(" (")[0].strip() == base for n, _ in (self.pack_listed or [])):
                        self.wands[base] = 0
                    self.more_junk = sum(map(junk, matches)) > 1   # drop the rest next, one a step
                    self.dropping = self.pack_full = False
                    if obs.dlvl == 0:
                        # Room made in town: back to the store whose refusal
                        # triggered the drop (and the General Store when
                        # dropping for it or proactively).
                        if self.refused_at in (None, GENERAL_STORE):
                            self.shopped = False
                        self.reopen_refused()
                    return Decision(ord(match.group(1).upper()), "prompt", f"drop {name}")
            if self.headroom_shed and (limit := self.weight_limit()) is not None \
                    and (carried := self.carried_weight()) is not None and carried <= limit - WEIGHT_HEADROOM:
                # The fresh list says there is room: the estimate ran over.
                self.dropping = self.pack_full = self.too_heavy = self.headroom_shed = False
                return Decision(KEY_RUNSTOP, "prompt", f"room enough: {carried} of {limit} tenths carried")
            total_torches = sum(counts[j] for j, mj in enumerate(matches) if mj and names[j].startswith(TORCH))
            if self.too_heavy and (obs.dlvl == 0 or self.room_for_food):
                # A store refused for the weight limit with nothing spare: the
                # heaviest stack of a supply past its pickup limit
                # (carry_limit), by the listing's count, whole, as the game
                # drops one; the stores refill the reserve. Stacks hoarded
                # before the limit outweighed it, every store refused even
                # food, and a clvl 40 Half-Orc Rogue (228 Scrolls of
                # Teleportation, 200 Cure Serious, ~250 Cure Light Wounds at
                # STR 18's 234 lb) and a clvl 37 Gnome Rogue (254 Wooden
                # Torches, 254 lb, its count saying none) starved between town
                # and DL1 with 6.3M gold, seven times in five hours (C64
                # Balrog, 2026-11-14). In town only: a pickup refused below is
                # no supply lost, and the stack there may be its only light.
                surplus = [((stack_weight(names[i], counts[i]), counts[i]), i) for i, m in enumerate(matches)
                           if m and names[i].startswith(STACKING)
                           and not (not (self.lamp or self.lamp_packed) and names[i].startswith(TORCH)
                                    and counts[i] <= 12 and total_torches - counts[i] < self.torch_reserve())
                           and (held := self.carry_limit(names[i])) is not None and counts[i] >= held[1]]
                if not surplus and self.refused_at != WEAPONSMITH:
                    # Nothing past its limit: a drained STR lowered the limit
                    # (STR x 130) under what was carried, and every store
                    # refused even food and the Restore Strength that would
                    # lift it; a clvl 27 Elf Warrior starved in town with
                    # 374,341 gold, three times from one checkpoint (C64
                    # Balrog, 2026-11-19). The heaviest stack of ammunition
                    # goes, else the heaviest other supply but food, Word of
                    # Recall and light, else the oil and spare torches in the
                    # pack (the light worn stays): a clvl 14 Elf Mage drained
                    # by strength darts on DL1-4 held only books, staffs, oil
                    # and a torch, and starved after 63 refused Restore
                    # Strengths (C64 Balrog, 2026-11-19). The stores refill
                    # them. Not for a refusal of ammunition, or the
                    # Weaponsmith and this would trade one stack of Bolts for
                    # another.
                    weights = [((stack_weight(names[i], counts[i]), counts[i]), i) for i, m in enumerate(matches)
                               if m and stack_weight(names[i], counts[i]) > 0]
                    ammo = (*AMMO_AVERAGE, *self.ammo_kinds())
                    # The cures, the escapes, the oil and the light only for
                    # food or a Restore potion, never to keep room or for
                    # what can wait: with 10 lb kept free (d177b75), Mages
                    # and Priests reached clvl 10 in 12-15% of games, 30%
                    # before, having dropped Cure Light Wounds, Phase Door and
                    # their Flasks of Oil at clvl 1 (build queue, 2026-11-19).
                    keep = (*FOODS, RECALL, *ESSENTIAL_BUYS, PHASE, TELEPORT_SCROLL,
                            *((INVULNERABILITY, RESIST_HEAT) if self.balrog_preparing() else ()))
                    emergency = not self.headroom_shed and (self.food_weight_refused or bool(self.restores_wanted()))
                    surplus = [w for w in weights if matches[w[1]] and names[w[1]].startswith(ammo)] or \
                        [w for w in weights if matches[w[1]] and self.spare_launcher(names[w[1]], matches)] or \
                        [w for w in weights if matches[w[1]] and self.spare_weapon(names[w[1]])] or \
                        [w for w in weights if matches[w[1]] and names[w[1]].startswith(STACKING)
                         and not names[w[1]].startswith(keep)] or \
                        ([w for w in weights if matches[w[1]] and names[w[1]].startswith(STACKING)
                          and not names[w[1]].startswith((*FOODS, RECALL, TORCH, OIL))] if emergency else []) or \
                        ([w for w in weights if matches[w[1]] and names[w[1]].startswith((TORCH, OIL))]
                         if emergency else []) or \
                        ([w for w in weights if matches[w[1]] and names[w[1]].startswith(FOODS[0])
                          and w[0][1] > self.food_cap()] if self.no_light_carried() else [])
                if surplus:
                    shed = max(surplus)[1]
                    heavy = matches[shed]
                    assert heavy is not None
                    name, count = names[shed], counts[shed]
                    rest = [row for i, row in enumerate(obs.rows[1:]) if i != shed]
                    self.sync_counts(rest, "all")
                    self.torches = sum(int(c.group(1)) if (c := PACK_COUNT.match(row)) else 1
                                       for row in rest if (m := PACK_ITEM.match(row)) and strip_article(m.group(2)).startswith(TORCH))
                    self.too_heavy = self.dropping = self.pack_full = self.headroom_shed = False
                    self.nothing_to_shed = False
                    if self.refused_at in (None, GENERAL_STORE):
                        self.shopped = False
                    self.reopen_refused()
                    return Decision(ord(heavy.group(1).upper()), "prompt", f"drop {count} {name}: too heavy to buy")
            # Restore Life Levels too: "Your pack is full." refused it at the
            # Temple for 20 of 25 Balrog characters, none carried, and the
            # drain limit held them at DL23, every Warrior at clvl 34-36 (C64
            # Balrog, 2026-11-24).
            def drop_slot(idx: int, reason: str) -> Decision:
                slot = matches[idx]
                assert slot is not None
                rest = [row for i, row in enumerate(obs.rows[1:]) if i != idx]
                self.sync_counts(rest, "all")
                self.torches = sum(int(c.group(1)) if (c := PACK_COUNT.match(row)) else 1
                                   for row in rest if (m := PACK_ITEM.match(row)) and strip_article(m.group(2)).startswith(TORCH))
                self.dropping = self.pack_full = False
                if obs.dlvl == 0:
                    if self.refused_at in (None, GENERAL_STORE):
                        self.shopped = False
                    self.reopen_refused()
                return Decision(ord(slot.group(1).upper()), "prompt", reason)

            def duplicate_slot(exclude_prefixes: tuple[str, ...] = ()) -> int | None:
                protected = (RECALL, HEALING, INVULNERABILITY, RESIST_HEAT, RESTORE_MANA, RESTORE_LIFE)
                by_name: dict[str, list[int]] = {}
                for i, m in enumerate(matches):
                    if m and names[i].startswith(STACKING):
                        by_name.setdefault(names[i], []).append(i)
                dups = [idxs for name, idxs in by_name.items()
                        if len(idxs) > 1 and not name.startswith(protected)
                        and not (exclude_prefixes and name.startswith(exclude_prefixes))]
                if not dups:
                    return None
                return min((min(idxs, key=lambda i: counts[i]) for idxs in dups), key=lambda i: counts[i])

            room_for = ("Word of Recall" if self.recall < self.recall_reserve()
                        else REMOVE_CURSE_SCROLL if (self.cursed_equipment
                            and (self.refused_item or "").startswith(REMOVE_CURSE_SCROLL))
                        else LANTERN if ((self.refused_item or "").startswith(LANTERN)
                                         and not (self.lamp or self.lamp_packed))
                        else OIL if ((self.refused_item or "").startswith(OIL)
                                     and (self.lamp or self.lamp_packed) and self.oil < OIL_RESERVE)
                        else TORCH if ((self.refused_item or "").startswith(TORCH)
                                       and not (self.lamp or self.lamp_packed) and self.torches < self.torch_reserve())
                        else self.refused_item if (
                            self.refused_item and self.refused_item.startswith(FOODS)
                            and self.food < max(
                                self.food_reserve(),
                                math.ceil((FOOD_RESERVE + (0 if self.recall else self.max_dlvl // FOOD_PER_DEPTH))
                                          * self.map_scale),
                            ))
                        else "Restore Life Levels" if (
                            (self.refused_item or "").startswith(RESTORE_LIFE[:20]) and self.life_restore_wanted())
                        else "Resist Heat" if (
                            (self.refused_item or "").startswith(RESIST_HEAT[:20]) and self.balrog_preparing()
                            and self.resist_heat < self.resist_heat_reserve())
                        else "Healing" if (
                            (self.refused_item or "").startswith(HEALING) and self.strong.get(HEALING, 0) < HEALING_RESERVE)
                        else CLW if ((self.refused_item or "").startswith(CLW) and self.balrog_bound()
                                     and self.clw < self.clw_reserve() and not self.clw_replaced())
                        else self.ammo_kinds()[0] if (
                            self.balrog_bound() and self.launcher is not None and self.ammo < self.ammo_reserve()
                            and self.ammo_kinds() and (self.refused_item or "").startswith(self.ammo_kinds()))
                        else self.refused_item if (self.refused_item and self.refused_item in self.gear)
                        else "Restore Mana" if (
                            (self.refused_item or "").startswith(RESTORE_MANA[:20]) and self.goal.klass in ("priest", "mage"))
                        else "Invulnerability" if (
                            (self.refused_item or "").startswith(INVULNERABILITY[:20]))
                        else "Teleportation" if (
                            (self.refused_item or "").startswith(TELEPORT_SCROLL[:20]) and self.teleports < self.teleport_reserve())
                        else MAGIC_MAPPING if (
                            (self.refused_item or "").startswith(MAGIC_MAPPING[:20]) and self.mapping_scrolls < self.mapping_reserve())
                        else "Phase Door" if (
                            (self.refused_item or "").startswith(PHASE[:20]) and self.phase < self.phase_reserve())
                        else self.refused_item if (
                            (self.refused_item or "").startswith((CCW[:20], CSW[:20])) and self.strong_wanted())
                        else self.refused_item if (
                            self.refused_item and any(self.refused_item.startswith(k[:20]) for k in GAIN_POTIONS))
                        else self.refused_item if (
                            self.refused_item and any(
                                self.refused_item.startswith(w[:20])
                                for w in (*ATTACK_WANDS, SPEED_STAFF, DISPEL_STAFF, TELEPORT_STAFF)))
                        else self.refused_item if (
                            self.refused_item and any(
                                self.refused_item.startswith(k[:20]) for k, s in RESTORE_POTIONS.items()
                                if s in self.drained or (k != RESTORE_STR and self.restore_reserve(k))))
                        else None)
            if obs.dlvl == 0 and self.refused_at is not None and room_for is not None:
                # A full pack of keepers refused Word of Recall: the stack
                # furthest past its pickup limit (carry_limit) makes the room.
                # A clvl 39 Half-Elf Paladin's 22 slots held 255 Cure Light
                # Wounds, 40 Phase Door and its books and devices, the Alchemist
                # refused every scroll, and it walked down from town a level at
                # a time, exploring each, for hours (C64 Balrog, 2026-11-14;
                # maintainer: "word of recall seems important").
                past = [(counts[i] / held[1], i) for i, m in enumerate(matches)
                        if m and names[i].startswith(STACKING)
                        and not names[i].startswith((RECALL, HEALING, INVULNERABILITY, RESIST_HEAT))
                        and not (not (self.lamp or self.lamp_packed) and names[i].startswith(TORCH)
                                 and total_torches - counts[i] < self.torch_reserve())
                        and (held := self.carry_limit(names[i])) is not None and counts[i] > held[1]]
                if past:
                    shed = max(past)[1]
                    full = matches[shed]
                    assert full is not None
                    return drop_slot(shed, f"drop {counts[shed]} {names[shed]}: room for {room_for}")
                slots_full = sum(1 for m in matches if m) >= PACK_KINDS
                # No stack past its limit: the least use of the 22 kinds goes,
                # as a player drops one for the way home. A clvl 33 Human
                # Paladin and a clvl 30 Half-Troll Priest held 22 kinds, none
                # over its limit and no Word of Recall, and went between town
                # and DL1-5 for 37 and 26 hours (C64 Balrog, 2026-11-21).
                has_lamp = self.lamp or self.lamp_packed
                order = (
                    *(() if has_lamp else (OIL,)),
                    SLOW_WAND, RESIST_COLD, HEROISM,
                    *(("Slime Mold",) if self.food >= FOOD_RESERVE + 1 else ()),
                    *((TORCH,) if has_lamp else ()),
                    *((CLW,) if self.clw_replaced() else ()),
                    *((CSW,) if self.strong.get(HEALING, 0) >= 10 else ()),
                    *((CCW,) if self.strong.get(HEALING, 0) >= 10 else ()),
                    *((RESTORE_MANA,) if self.goal.klass not in ("priest", "mage") else ()),
                    PROTECT_SCROLL,
                    *((PHASE,) if PHASE_DOOR in self.magic.known else ()),
                    "Staff of Door/Stair",
                    SUPER_HEROISM,
                    *(tuple(ATTACK_WANDS) if self.goal.klass == "mage" else ()),
                    *(k for k, s in RESTORE_POTIONS.items()
                      if k != RESTORE_STR and s not in self.drained and not self.restore_reserve(k)),
                    *(tuple(reversed(ATTACK_WANDS)) + FIGHT_DEVICES if self.balrog_bound() else ()),
                    TELEPORT_AWAY,
                    *((DISPEL_STAFF,) if self.balrog_bound() else ()),
                    *((TELEPORT_STAFF,) if self.balrog_bound() and (self.teleports > 0 or TELEPORT_SELF in self.magic.known) else ()),
                    *(("Wand of Fire Balls",) if self.balrog_bound() else ()),
                )
                room_prefixes = {
                    "Word of Recall": RECALL,
                    "Restore Life Levels": RESTORE_LIFE,
                    "Restore Mana": RESTORE_MANA,
                    "Invulnerability": INVULNERABILITY,
                    "Resist Heat": RESIST_HEAT,
                    "Healing": HEALING,
                    "Teleportation": TELEPORT_SCROLL,
                    "Phase Door": PHASE,
                }
                refused_base = self.refused_item.split(" (", 1)[0] if self.refused_item else None
                exclude = tuple(dict.fromkeys(p for p in (room_prefixes.get(room_for, room_for), refused_base) if p))
                spare_at = next((i for kind in order for i, m in enumerate(matches)
                                 if m and names[i].startswith(kind)
                                 and not (exclude and names[i].startswith(exclude))), None) if slots_full else None
                if spare_at is not None:
                    spare = matches[spare_at]
                    assert spare is not None
                    return drop_slot(spare_at, f"drop {names[spare_at]}: room for {room_for}")
                if slots_full and (dup := duplicate_slot(exclude_prefixes=exclude)) is not None:
                    return drop_slot(dup, f"drop {counts[dup]} {names[dup]}: duplicate stack for {room_for}")
            if obs.dlvl == 0 and self.refused_at is not None and self.refused_item is not None and sum(1 for m in matches if m) >= PACK_KINDS:
                refused_base = self.refused_item.split(" (", 1)[0]
                town_obsolete = (
                    *((TORCH,) if (self.lamp or self.lamp_packed) else ()),
                    *((SLOW_WAND,) if self.clvl >= STRONG_LEVEL else ()),
                    *((PHASE,) if PHASE_DOOR in self.magic.known else ()),
                    *((CLW,) if self.clw_replaced() else ()),
                )
                spare_at = next((i for kind in town_obsolete for i, m in enumerate(matches)
                                 if m and names[i].startswith(kind)
                                 and not (refused_base and names[i].startswith(refused_base))), None)
                if spare_at is not None:
                    return drop_slot(spare_at, f"drop {names[spare_at]}: free full pack slot in town")
                if (dup := duplicate_slot(exclude_prefixes=(refused_base,) if refused_base else ())) is not None:
                    return drop_slot(dup, f"drop {counts[dup]} {names[dup]}: free duplicate slot in town")
            if obs.dlvl > 0 and sum(1 for m in matches if m) >= PACK_KINDS:
                dungeon_order = (
                    *((TORCH,) if self.lamp else ()),
                    "Staff of Door/Stair",
                    SUPER_HEROISM,
                    *(tuple(ATTACK_WANDS) if self.mage_has_balls() else ()),
                    *((PHASE,) if PHASE_DOOR in self.magic.known else ()),
                    *(k for k, s in RESTORE_POTIONS.items()
                      if k != RESTORE_STR and s not in self.drained and not self.restore_reserve(k)),
                )
                spare_at = next((i for kind in dungeon_order for i, m in enumerate(matches)
                                 if m and names[i].startswith(kind)), None)
                if spare_at is not None:
                    spare = matches[spare_at]
                    assert spare is not None
                    return drop_slot(spare_at, f"drop {names[spare_at]}: room in full pack")
            # Nothing else spare: an unknown flavour goes before the food and
            # light a refused purchase was for (2026-11-05: a level-15 Mage with
            # 5,136 gold and a full pack had every purchase refused, 150,000
            # steps between town and DL2).
            spare = next((m for m in matches if m is not None and unknown_kind(m.group(2))), None)
            if spare is not None:
                self.unknown[re.sub(r"^an? ", "", spare.group(2).strip())] = 0
                self.dropping = self.pack_full = False
                self.shopped = self.shopped and obs.dlvl != 0
                if obs.dlvl == 0:
                    self.reopen_refused()
                return Decision(ord(spare.group(1).upper()), "prompt", f"drop {spare.group(2).strip()}: nothing else to spare")
        self.nothing_to_shed = self.nothing_to_shed or self.too_heavy   # take_off_for_food, if it comes to that
        self.dropping = self.pack_full = self.more_junk = self.too_heavy = self.headroom_shed = False
        self.food_refused = None if self.room_for_food else self.food_refused   # no room to make: leave it
        self.room_for_food = False
        self.drop_after = obs.step + DROP_RETRY   # nothing to spare: not again for a while
        # What the full pack held, for the trace: a full pack refused food and
        # light in many games (2026-11-05), and only the listing tells why.
        held = "; ".join(m.group(2).strip()[:24] for m in (PACK_ITEM.match(r) for r in obs.rows[1:]) if m)
        return Decision(KEY_RUNSTOP, "prompt", f"nothing to drop: cancel ({held})" if held else "nothing to drop: cancel")

    @staticmethod
    def searching(obs: Observation) -> bool:
        """Search mode on: the status line shows "Search*" or VIC-20 compact "Srh"."""
        return "Search*" in status_states(obs)

    def search_hazard(self, obs: Observation) -> str | None:
        """Why search mode's half speed could kill now, or None."""
        if self.unseen_attack or self.level.retreat_to is not None:
            return "under attack"
        if obs.hp < HUNT_HP * obs.mhp:
            return "hurt"
        return None

    def search_mode(self, obs: Observation, view: View) -> Decision | None:
        """Search mode while moving about with nothing in view: every step
        searches the squares around, finding traps before they spring
        (maintainer, 2026-10-25: rockfall traps killed level-1 Priests). It
        halves speed (an extra turn after each action); the game turns it off
        when a creature comes into view, on any attack or trap, and on a new
        level, as Umoria's playerDisturb does.

        Not always, though: a spell does not disturb (VMS), and a creature out
        of the light never came into view. So the bot turns it off itself
        when hurt or under attack, and does not turn it back on then. M6:
        a C128 Warrior fled a Novice Priest's spells at half speed for 30
        steps; Apple IIe Mages died resting from poison, searching."""
        hazard = self.search_hazard(obs)
        if self.searching(obs):
            if hazard and obs.dlvl:
                return Decision(KEY_SEARCH_MODE, "search-mode", f"{hazard}: search mode off")
            return None
        if self.food_low():
            # Not on the way home for food: each step would cost two turns of
            # it, and on the 80-column ports' 198x66 maps warriors starved
            # walking home searching (M6).
            return None
        if hazard or obs.dlvl == 0 or self.threats(view) or obs.step < self.search_mode_after or self.walking_down(obs):
            return None
        if obs.dlvl >= SCOUT_FROM:
            # Not where breathers live (the game ends it on each new level):
            # every step is two of their turns, and one in the dark never
            # comes into view to end it. A Mature Red Dragon breathed twice in
            # one step, 320 at 288/288 (C64 Balrog, clvl 37, 2026-11-08).
            # Deep, a player finds traps by magic, not at half speed.
            return None
        self.search_mode_after = obs.step + SEARCH_MODE_EVERY
        return Decision(KEY_SEARCH_MODE, "search-mode", "nothing in view: search mode on")

    def invoke(self, obs: Observation, view: View, *, cornered: bool = False) -> Decision | None:
        """A caster's fighting prayers, each only with mana left for the best
        heal (``Magic.spare``): Orb of Draining (3d6 + level, doubled on evil),
        or a Mage-book caster's Magic Missile (2d6, M5d), at a creature worth it
        in line within ``ORB_RANGE``, adjacent too;
        Blind Creature on a creature the character would lose to, close; Chant
        before such a fight. A Priest's spells are its strength past level 5,
        not its Flail (maintainer, 2026-10-25)."""
        magic = self.magic
        if obs.dlvl == 0 or not magic.caster(obs):
            return None
        # No spell at a breeder while something else threatens: a level-19
        # Mage cast its Lightning Bolts at a Red Worm mass while a Priest out
        # of line killed it with spells (2026-11-05).
        breeders = knowledge.breeder_kinds()
        close = sorted((p for p in self.threats(view) if not self.stationary(view.creatures[p])),
                       key=lambda p: chebyshev(p, view.pos))
        if any((view.creatures[p].glyph, view.creatures[p].level) not in breeders for p in close):
            close = [p for p in close if (view.creatures[p].glyph, view.creatures[p].level) not in breeders]
        for pos in close:
            creature = view.creatures[pos]
            step = self.line_to(view, pos, missile=True)
            if step is None or chebyshev(pos, view.pos) > ORB_RANGE:
                continue
            worth = strength_of(creature)[0] >= OIL_WORTH_HP
            trial = self.trial_at(obs, creature, pos)
            if trial is not None:
                self.pending = DIRS[step]
                self.aimed = (pos, creature.glyph)
                return Decision(*magic.pray(trial, f"try {trial} at '{creature.glyph}': its effect not seen yet"))
            if magic.spare(obs, ORB) and worth and not self.walking_down(obs):
                self.pending = DIRS[step]
                self.aimed = (pos, creature.glyph)
                return Decision(*magic.pray(ORB, f"pray Orb of Draining at '{creature.glyph}'"))
            attack = self.mage_attack(obs, creature)
            if attack is not None and not cornered and (creature.glyph, creature.level) in breeders:
                # Half the mana stays for Phase Door or Teleport Self: Mages
                # spent theirs bolt by bolt on Huge White Bats and Vorpal
                # Bunnies as they bred, then met the swarm with 1 mana (C128,
                # 2026-11-05: about half the deaths from clvl 17).
                mana, top = magic.mana(obs)
                if mana - magic.known[attack].mana < BREEDER_MANA * top:
                    attack = None
            if attack is not None and worth and (cornered or (not self.phase_due(obs) and not self.walking_down(obs))):
                # 2d6, a flask's damage, for 1 mana (M5d). Hurt with a
                # creature beside, the escapes come first: four Rangers cast
                # it at 1-9 HP beside DL1 Kobolds, a third of the casts
                # failing, and died holding Phase Door (M5d round 4). Only
                # when ``phase_door`` will act: otherwise the cast beats the
                # oil or dagger that came next. Level-1 Halfling Mages at 1-4
                # HP threw oil at the Kobold beside them (M5f baseline: 9 of
                # 15 deaths), and once Mages learned Phase Door at level 1 they
                # threw it at full mana (round 12). ``cornered_cast`` casts
                # it once no escape was taken.
                self.pending = DIRS[step]
                self.aimed = (pos, creature.glyph)
                return Decision(*magic.pray(attack, f"cast {attack} at '{creature.glyph}'"))
            if chebyshev(pos, view.pos) <= 2 and obs.step >= self.level.blind_until \
                    and self.fight_odds(creature, obs) > FIGHT_ODDS and magic.spare(obs, BLIND):
                self.level.blind_until = obs.step + BLIND_TURNS
                self.pending = DIRS[step]
                return Decision(*magic.pray(BLIND, f"pray Blind Creature at '{creature.glyph}'"))
        blessing = CHANT if magic.spare(obs, CHANT) else BLESS if magic.spare(obs, BLESS) else None
        if obs.hp < RETREAT_HP * obs.mhp or self.level.retreat_to is not None:
            # A blessing is for a fight about to start, not a turn spent at
            # death's door: a Dwarf Priest prayed Bless at 3 of 35 HP beside
            # a Novice Mage, and died there (M5 regression, seed 1016). Nor
            # for a flight: the most common thing that stopped a run for the
            # stairs was a Priest turning to pray Bless (2026-11-03 traces).
            blessing = None
        if obs.step >= self.chant_until and blessing is not None and any(
                chebyshev(p, view.pos) <= 3 and self.fight_odds(view.creatures[p], obs) > CHANT_ODDS
                for p in close):
            # Bless before Chant is known: +2 AC and +5 to hit from level 1,
            # never prayed until M5f (Priests prayed Chant from level 7 only).
            self.chant_until = obs.step + (CHANT_TURNS if blessing == CHANT else BLESS_TURNS)
            return Decision(*magic.pray(blessing, f"a hard fight coming: pray {blessing}"))
        return None

    def pray(self, obs: Observation, view: View) -> Decision | None:
        """Priests and Paladins (M5b): learn new prayers after each level,
        read the prayer list once, then pray Remove Fear when afraid, a heal
        when hurt (potions stay for the worst moments: ``quaff`` comes
        first), Detect Doors/Stairs when the way out is lost, and Create Food
        when out of food."""
        magic = self.magic
        if not magic.caster(obs):
            return None
        near = any(chebyshev(p, view.pos) <= 2 for p in self.threats(view))
        if not near and magic.study_due:
            return Decision(*magic.study())
        if not near and not magic.listed:
            return Decision(*magic.read_list())
        if self.afraid and magic.can(obs, REMOVE_FEAR) and not self.grave(obs, view):
            # Not when the next turn may take half the HP: the escape comes
            # first. A level-34 Half-Troll Priest prayed it twice at 9/245
            # HP among a Vampire, a Frost Giant, a Black Orc and a dragon,
            # and died; 3 of its 14 deaths came mid-prayer (2026-11-07).
            return Decision(*magic.pray(REMOVE_FEAR, "afraid: pray Remove Fear"))
        cure = next((name for name in (CURE_POISON, NEUTRALIZE_POISON, SLOW_POISON) if magic.can(obs, name)), None)
        if "heal_first" in self.goal.tactics and self.adjacent and obs.hp < PRAY_HEAL_HP * obs.mhp:
            # Poison drains a point a turn; the creature beside does more: a
            # Gnome Priest prayed Neutralize Poison twice beside a Black Mamba
            # from 29 HP and died (M7 queue, 2026-10-31). Heal first.
            cure = None
        poisoners = knowledge.poisoner_kinds()
        if "heal_first" in self.goal.tactics and any((c.glyph, c.level) in poisoners for c in self.adjacent):
            # Cured after the fight: the poisoner's next hit poisons again. A
            # level-37 Priest prayed Neutralize Poison seven times beside a
            # Ninja, its mana gone before the dragon came (C64 Balrog,
            # 2026-11-08).
            cure = None
        if self.poisoned and cure is not None:
            # Poison drains a 6-12 HP Mage or Priest a point a turn for 11-20
            # turns: a gas trap killed them resting (M5f).
            # Cast, it counts as cured: poison that ends or is cured without a
            # "You feel better." left a level-13 Mage casting Cure Poison
            # 14,728 times at full HP (C128, 2026-11-04). Still poisoned, the
            # HP lost each step marks it again (``note_drain``).
            self.poisoned, self.draining = False, 0
            return Decision(*magic.pray(cure, f"poisoned: pray {cure}"))
        # Sealed in or stuck, not merely "no up stairs seen yet": prayed on
        # arrival, the one try was spent before the level was explored, and
        # a Priest later sealed in there starved for 54,000 steps (M5b round
        # 7). Again every DETECT_EVERY steps. Before healing when nothing is
        # close: starving in a sealed pocket kept HP under half, so the heal
        # always came first and the way out was never looked for (M5b round
        # 8: a Paladin, 34,000 steps on one DL2 level).
        # Lightless, at once: nothing explored shows the way up (2026-11-06:
        # a level-19 Paladin with no light hopped DL3-DL4 150,000 steps, the
        # prayer known).
        lost = self.lightless() and not view.stairs_up()
        if obs.dlvl and not near and (self.stuck(view) or self.sealed(view) or lost) \
                and obs.step >= self.level.detect_after and magic.can(obs, DETECT_DOORS):
            self.level.detect_after = obs.step + DETECT_EVERY
            return Decision(*magic.pray(DETECT_DOORS, "no way out known: pray Detect Doors/Stairs"))
        # Lightless with a light spell: light what is around every few squares
        # walked, as a player does to find the way up. A level-28 Rogue with
        # Light Area known groped and searched one dark DL1 168,000 steps
        # (C64 Balrog, 2026-11-07).
        spell = next((name for name in LIGHT_SPELLS if magic.can(obs, name)), None)
        if obs.dlvl and not near and self.lightless() and spell is not None and (
                self.level.lit_at is None or chebyshev(self.level.lit_at, view.pos) >= LIT_EVERY):
            self.level.lit_at = view.pos
            return Decision(*magic.pray(spell, f"no light: {spell}"))
        hungry = any(word in status_states(obs) for word in ("Hungry", "Weak", "Faint"))
        if obs.dlvl and not near and self.food_low() and (hungry or not self.pack_full) \
                and magic.can(obs, CREATE_FOOD):
            # Before a heal: starving drains HP back as fast as Cure Light
            # Wounds restores it, and a Dwarf Priest sealed on DL2 healed
            # 1,166 times while it starved (M5b round 29, seed 1001).
            # A full pack leaves the ration on the floor: not again until
            # hungry, or a level-18 Ranger prayed every time its mana came
            # back, 2.8 million steps on DL1 (C64 Balrog queue, 2026-11-06).
            return Decision(*magic.pray(CREATE_FOOD, "food low: pray Create Food"))
        if (obs.hp < PRAY_HEAL_HP * obs.mhp or self.under_spell(obs, view) or self.under_blow(obs, view)) \
                and not ((self.adjacent or self.attacked) and self.phase_due(obs)):
            # An escape due comes first (``phase_door``): a level-21 Mage beside
            # a Fire Spirit, a Human Zombie and a Magic User prayed Cure Light
            # Wounds five times from 35 HP to death with 25 mana and Phase
            # Door known (C128, 2026-11-04).
            # Town too: the bot never rests there, and poison kept draining
            # four Priests to death on the walk to the stores (M5b round 3).
            # Only a heal that outruns what the adjacent creatures do back:
            # Cure Light Wounds (3d3) prayed again and again beside a Kobold
            # that took more each turn, until the character died praying
            # (M5b round 8: Priest 1012, Paladin 1006 against a Novice
            # Priest). Fighting on at least hurts the creature.
            hitting = sum(self.incoming(c, obs) for c in self.adjacent)
            # What happened beats the estimate: no better off than at the last
            # heal a few steps back, the heals are losing. Mages prayed Cure
            # Light Wounds eight times in a row beside one Fire Spirit and
            # died holding five potions (C128, 2026-11-04). Escape instead.
            # Hit counts as contact with nothing seen beside: a blinded
            # level-24 Mage prayed it 13 times among a Magic User's summons,
            # HP 36-48 throughout, until its 37 mana were gone (C128,
            # 2026-11-05).
            last_hp, last_step = self.last_heal
            if (self.adjacent or self.attacked) and last_step is not None and obs.step - last_step <= HEAL_WINDOW \
                    and obs.hp <= last_hp:
                self.heals_losing_until = obs.step + HEALS_LOSING_STEPS
                return None
            # The smallest heal that makes up what is missing, else the
            # biggest: a level-40 Priest at 111/443 after a resisted Balrog
            # breath (333) prayed Cure Medium Wounds three times, Heal
            # known and 114 mana, and the next breath killed it (C64 Balrog,
            # 2026-11-11).
            breather = max([*(self.turn_burst(c, obs) for c in view.creatures.values()),
                            *self.remembered_bursts(obs, lasting=True)], default=0)
            average = MAGE_HEAL_AVERAGE if magic.mage else HEAL_AVERAGE
            usable = [h for h in HEALS if magic.can(obs, h) and average.get(h, 0.0) > hitting
                      and (breather < BREATH_LETHAL * obs.hp
                           or h in (HOLY_WORD, HEAL)
                           or obs.hp + average.get(h, 0.0) > breather / BREATH_LETHAL)]
            heal = min((h for h in usable if average[h] >= obs.mhp - obs.hp), key=average.get,
                       default=usable[0] if usable else None)
            if heal is not None:
                self.last_heal = (obs.hp, obs.step)
                return Decision(*magic.pray(heal, f"HP {obs.hp}/{obs.mhp}: pray {heal}"))
        return None

    def trial_at(self, obs: Observation, creature: Creature, pos: Pos) -> str | None:
        """M7 criterion 2 (§23.2): an aimed spell, or one that works on the
        creatures around, whose effect this character has not seen, tried on
        a creature it would fight anyway, while healthy. Sleep II works only
        on creatures beside the caster."""
        if not self.goal.exercise or obs.hp < EXERCISE_HP * obs.mhp or self.fight_odds(creature, obs) > FIGHT_ODDS:
            return None
        near = chebyshev(pos, obs.pos) == 1
        names = [n for n in self.magic.unconfirmed(obs, self.magic.known)
                 if (n in AIMED and n != "Turn Stone to Mud") or (n in AT_CREATURES and (near or n != "Sleep II"))]
        return names[0] if names else None

    def exercise(self, obs: Observation, view: View) -> Decision | None:
        """M7 criterion 2 (§23.2): a spell or prayer whose effect this
        character has not seen yet, cast when things are quiet: in the
        dungeon, nothing in view, HP full and most of the mana there. Turn
        Stone to Mud at a wall beside it; Identify and Recharge on the
        first pack item. Aimed spells are tried at a creature in ``invoke``."""
        magic = self.magic
        if not self.goal.exercise or obs.dlvl == 0 or not magic.caster(obs) or not magic.listed:
            return None
        mana, top = magic.mana(obs)
        if view.creatures or obs.hp < obs.mhp or mana < EXERCISE_MANA * top or obs.step < self.level.exercise_after:
            return None
        # The least cast first, the cheapest among equals: Cure Light Wounds
        # at full HP shows nothing, and a level-25 Paladin tried it 308 times
        # and never Earthquake or Sense Surroundings (C128, 2026-11-05).
        for name in sorted(magic.unconfirmed(obs, magic.known),
                           key=lambda n: int(magic.ledger.get(n, {}).get("cast", 0))):
            if name in AT_CREATURES or (name in AIMED and name != "Turn Stone to Mud"):
                continue
            if name in (CURE_POISON, NEUTRALIZE_POISON, SLOW_POISON) and not self.poisoned:
                continue   # shows nothing unpoisoned: a Gnome Mage tried Cure Poison 96 times (2026-11-05)
            if name == "Turn Stone to Mud":
                wall = next((d for d in DIRS if view.type_at(view.pos[0] + d[0], view.pos[1] + d[1]) == WALL), None)
                if wall is None:
                    continue
                self.pending = DIRS[wall]
            if name in ON_ITEM:
                if obs.step < self.on_item_after.get(name, 0):
                    continue
                self.pending_item = ord("A")
            self.level.exercise_after = obs.step + EXERCISE_EVERY
            return Decision(*magic.pray(name, f"try {name}: its effect not seen yet"))
        return None

    def find_traps(self, obs: Observation, view: View) -> Decision | None:
        """A Mage's Find Hidden Traps/Doors or a Priest's Find Traps on each new level and every
        ``FIND_TRAPS_EVERY`` steps after, with nothing in view: it shows the
        traps of the screen around the character, and a found trap is
        disarmed or walked around, not stepped on. Falling rock, pits and
        poison gas killed one 6-9 HP Mage in five (M5f baseline)."""
        spell = next((name for name in (FIND_TRAPS, PRIEST_FIND_TRAPS) if self.magic.spare(obs, name)), None)
        if obs.dlvl == 0 or self.threats(view) or obs.step < self.level.find_traps_after or spell is None \
                or (self.walking_down(obs) and obs.dlvl < 25):
            return None
        # At any HP: a dart's lost CON costs max HP at every level. Without
        # Find Traps a clvl 39 Elf Priest stepped on three Lose-CON darts on
        # DL37 in 70,000 steps, 352 -> 238 max HP, too weak for DL37 until a
        # town trip restored it (C64 Balrog, 2026-11-22).
        if self.balrog_bound() and obs.dlvl >= BALROG_DLVL:
            # Its mana is the Balrog's: a clvl 40 Priest prayed Find Traps 660
            # times in an hour on DL50 and met it with 29-148 of 161 (C64
            # Balrog, 2026-11-12).
            return None
        every = FIND_TRAPS_EVERY_DEEP if (obs.clvl >= 30 and obs.dlvl >= 25) else FIND_TRAPS_EVERY
        self.level.find_traps_after = obs.step + every
        return Decision(*self.magic.pray(spell, f"pray {spell}"))

    def mage_attack(self, obs: Observation, creature: Creature) -> str | None:
        """The Mage-book attack that kills ``creature`` (its lore HP) in the
        fewest casts, the cheapest of those: Magic Missile while one or two
        do, Lightning or Frost Bolt for a bigger creature (M5f: Mages learned
        Stinking Cloud and the bolts but cast only Magic Missile)."""
        hp = strength_of(creature)[0] or 1.0
        usable = [name for name in MAGE_ATTACKS if self.magic.spare(obs, name)]
        if not usable:
            return None
        return min(usable, key=lambda name: (math.ceil(hp / max(self.spell_hurt(name, MAGE_ATTACKS[name], creature), 1.0)),
                                             self.magic.known[name].mana))

    def leave_caster(self, obs: Observation, view: View) -> Decision | None:
        """A caster seen or heard on this level lately whose biggest spell
        (the lore's ``spell_burst``), cast ``CASTER_BURSTS`` times, could
        kill at the character's HP: take the stairs to a fresh level rather
        than explore within its reach. A Novice Mage's Cause Light Wounds
        does 3d8, and one blinked out of the light then hit a Gnome Priest
        from 24 HP to 8 and killed it with the next (M5f round 6: caster
        spells the largest cluster of Priest deaths); an unseen Novice Priest
        frightened another at full HP (29), then cast 14 and 17 four turns
        apart (round 8, seed 1008). ``fight`` comes first: one in contact is
        fought."""
        if obs.dlvl == 0:
            return None
        balrog = (knowledge.kinds_by_name().get(BALROG)
                  if (self.balrog_bound() and obs.dlvl >= BALROG_DLVL
                      and (self.resist_div(obs, "fire") >= 9 or self.resist_sustained(obs)))
                  else None)
        burst = max((self.burst_now(kind, obs, lasting=True) for kind, seen in self.level.casters.items()
                     if kind != balrog and obs.step - seen <= CASTER_MEMORY), default=0)
        if "group_casters" in self.goal.tactics:
            # Every caster in view casts: a pack of Orc Shamans took a 56-HP
            # level-13 Elf Mage from 24 to dead in two turns while each
            # alone looked harmless (M7 queue, 2026-10-31).
            burst = max(burst, sum(self.burst_now((c.glyph, c.level), obs, lasting=True, name=c.name)
                                   for c in view.creatures.values() if (c.glyph, c.level) != balrog))
        if not burst or obs.hp > CASTER_BURSTS * burst:
            return None
        why = f"a caster's spell ({burst}) could kill at HP {obs.hp}"
        here = view.type_at(*view.pos)
        deeper_ok = self.deeper_ok(obs)
        if here == TYPE_STAIRS_UP or (here == TYPE_STAIRS_DN and deeper_ok):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "leave-caster",
                            f"{why}: take the stairs")
        exits = view.stairs_up() | (view.stairs_down() if deeper_ok else set())
        far = view.path_steps(exits, avoid_monsters=True) if exits else None
        latest = max((seen for kind, seen in self.level.casters.items()
                      if kind != balrog and self.burst_now(kind, obs, lasting=True) == burst), default=None)
        recent_since = (self.command_steps[0] if len(self.command_steps) > CASTER_JUST_CAST
                        else obs.step - CASTER_JUST_CAST)
        if 2 * burst >= obs.hp and latest is not None and latest >= recent_since \
                and (far is None or far > CASTER_TELEPORT_PAST):
            # Two of its casts kill and it has just cast: away at once, not a
            # walk in its sight. A clvl 33 Half-Elf Mage at 265/265 walked
            # toward the stairs from an unseen Ancient Blue Dragon (240) and
            # its next two breaths killed it (C64 Balrog, 2026-11-21).
            jump = self.far_escape(obs, f"{why}: away before its next")
            if jump is None and self.magic.can(obs, TELEPORT_SELF):
                jump = Decision(*self.magic.pray(TELEPORT_SELF, f"{why}: cast Teleport Self before its next"))
            if jump is not None:
                return jump
        if not exits:
            return None
        if not view.creatures and (far is None or far > LEAVE_WALK_STEPS):
            # Not a long walk hurt in its reach: heal at once when hurt past
            # DEEP_HEAL_HP or in lethal single-cast range, then Word of Recall first.
            # A level-37 Priest walked 25 steps toward stairs at 115-151/292 with
            # an Ancient Blue Dragon (240) about, its hundred Cure Serious unused,
            # and was breathed on (C64 Balrog, 2026-11-08).
            if obs.hp < DEEP_HEAL_HP * obs.mhp or burst >= BREATH_LETHAL * obs.hp:
                heal = self.heal_now(obs, f"{why}, far from the stairs", save_healing=True)
                if heal is not None:
                    return heal
            # Hurt, not at full HP: at 285/285 a level-37 Priest read Word of
            # Recall on DL35 at casters Detect Evil had shown across the
            # screen, bought more in town and came back, again and again (C64
            # Balrog, 2026-11-09); a player well takes the stairs.
            if not self.recalling and self.recall and obs.step >= self.blind_until \
                    and obs.hp < DEEP_HEAL_HP * obs.mhp:
                self.picking, self.listed = RECALL, False
                return Decision(ord("R"), "recall", f"{why}: read Word of Recall")
        if any(knowledge.casts(c.glyph, c.level) for c in view.creatures.values()):
            # One in view gets free shots at a long walk: stand and fight it
            # instead, as ``retreat`` does (M4 round 28).
            far = view.path_steps(exits, avoid_monsters=True, doors=False)
            if far is None or far > RETREAT_RANGE:
                return None
        return self.move(view, view.step_toward(exits, avoid_monsters=True), "leave-caster",
                         f"{why}: path to the nearest staircase")

    def cornered_cast(self, obs: Observation, view: View) -> Decision | None:
        """Hurt beside a creature, with no escape taken (no Phase Door yet,
        no potion, nowhere to run): Magic Missile rather than the melee
        ``fight`` would choose. A level-1 Elf Mage at 2 of 8 HP beside a hurt
        Kobold swung its dagger with the mana for a missile, and died (M5f
        baseline, seed 1009)."""
        return self.invoke(obs, view, cornered=True)

    def dive_down(self, obs: Observation, view: View) -> Decision | None:
        """On a level dived through for the Balrog (``balrog_dive``) and not
        survived (``threat_ready``): straight on down, as a player does, the
        known down stairs before gold or exploring, else Detect Doors/Stairs
        to find them. A ready clvl 40 Priest walking down from town explored
        DL40 and picked up gold, and an Ancient Multi-Hued Dragon's breath
        did 520 at 477/477 (C64 Balrog, 2026-11-11)."""
        if obs.dlvl == 0 or self.threat_ready(obs, obs.dlvl) or not self.balrog_dive(obs, obs.dlvl) \
                or not self.deeper_ok(obs):
            return None
        decision = self.descend(obs, view)
        if decision is not None:
            return decision
        if obs.step >= self.level.detect_after and self.magic.can(obs, DETECT_DOORS):
            self.level.detect_after = obs.step + DETECT_EVERY
            return Decision(*self.magic.pray(DETECT_DOORS, "diving: pray Detect Doors/Stairs for the way down"))
        return None

    def descend(self, obs: Observation, view: View) -> Decision | None:
        if not self.deeper_ok(obs):
            return None
        if view.type_at(*view.pos) == TYPE_STAIRS_DN:
            return Decision(ord(">"), "descend", "on a down staircase")
        stairs = view.stairs_down()
        if not stairs:
            return None
        step = view.step_toward(stairs, avoid_monsters=True)
        if step is None and not any((c.glyph, c.level) in knowledge.breeder_kinds() for c in view.creatures.values()):
            # Through creatures, but never into a breeding nest: each worm
            # killed on the way was replaced, and the swarm killed the
            # character short of the stairs (M5b round 9: 8 deaths).
            step = view.step_toward(stairs, avoid_monsters=False)
        if obs.dlvl > 0:
            return self.run_or_move(obs, view, step, "descend", "path to known down staircase")
        return self.move(view, step, "descend", "path to known down staircase")

    def avoiding_step(self, obs: Observation, view: View, targets: set[Pos]) -> tuple[int, int] | None:
        """Route without passing beside drainers or creatures already avoided."""
        avoid = self.avoid_positions(view, obs)
        blocked = view.blocked
        view.blocked = blocked | {(x + dx, y + dy) for x, y in avoid
                                  for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                                  if (x + dx, y + dy) != view.pos and view.inside(x + dx, y + dy)}
        try:
            return view.step_toward(targets, avoid_monsters=True)
        finally:
            view.blocked = blocked

    def hunt(self, obs: Observation, view: View) -> Decision | None:
        if obs.dlvl == 0 or self.afraid or not (self.goal.want_xp or self.underleveled(obs) or self.standing):
            return None
        if self.walking_down(obs) and not self.standing:
            return None
        if self.goal.klass == "mage" and obs.clvl < MAGE_MELEE_LEVEL:
            return None   # a Mage walks to melee nothing before clvl 35
        targets = {p for p, c in view.creatures.items() if self.engageable(c, obs)}
        if not targets and self.hunting_deep(obs) and self.level.marks and obs.hp >= HUNT_HP * obs.mhp \
                and not self.under_spell(obs, view):
            # Out of view: after it, to where it was last seen (Level.marks).
            step = self.avoiding_step(obs, view, set(self.level.marks))
            if step is None:
                self.level.marks.clear()   # none reachable
                return None
            return self.move(view, step, "hunt", "after a creature worth hunting, last seen nearby")
        if not targets or (obs.hp < HUNT_HP * obs.mhp and not self.standing) or self.under_spell(obs, view):
            self.waited = 0
            return None
        nearest = min(chebyshev(p, view.pos) for p in targets)
        if nearest == 2 and self.waited < FIRST_STRIKE_WAITS:
            self.waited += 1
            return Decision(KEY_REST, "hunt", "wait for it to step into contact: first strike")
        self.waited = 0
        return self.move(view, self.avoiding_step(obs, view, targets), "hunt",
                         "approach a creature worth fighting")

    @staticmethod
    def hunting_deep(obs: Observation) -> bool:
        """Deep and strong enough that XP is hunted, not mapped (HUNT_CLVL)."""
        return obs.clvl >= HUNT_CLVL and obs.dlvl >= HUNT_DLVL

    def explorable(self, view: View) -> bool:
        """An unexplored edge ``explore`` would walk to: the same test, or
        resupply's walk to the down stairs and explore's walk back took turns
        (2026-11-06: 300 entries of one DL3 square, an edge reachable only
        across a known trap)."""
        frontier = view.frontier() - self.level.dead_frontier
        return (bool(frontier) and view.step_toward(frontier, avoid_monsters=True) is not None) or \
            view.step_toward(view.frontier(traps=True) - self.level.dead_frontier, avoid_monsters=True) is not None

    def explore(self, obs: Observation, view: View) -> Decision | None:
        """Walk to the nearest unexplored edge. A level marked for leaving
        (``scum``) is explored only while no usable staircase is reachable:
        there is nothing else to do there (§14.3 round 8)."""
        if obs.dlvl == 0:
            return None
        if self.level.scum:
            exits = view.stairs_up() | (view.stairs_down() if self.deeper_ok(obs) else set())
            if view.step_toward(exits, avoid_monsters=False) is not None:
                return None
        if view.pos in view.frontier(traps=True):
            # Standing here did not reveal the unknown neighbour (a dark wall or
            # corner): walking back to it would ping-pong forever (round 11).
            self.level.dead_frontier.add(view.pos)
        trail = self.level.explore_trail
        trail.append(view.pos)
        del trail[:-EXPLORE_PINGPONG]
        if len(trail) == EXPLORE_PINGPONG and len(set(trail)) <= 2:
            # Back and forth between two squares, each step toward the other's
            # frontier: nothing is revealed by either (M5b round 46, seed 1015:
            # 5,000 steps at a dark corridor bend while the way up lay behind
            # a secret door). Drop that frontier; search takes over.
            near = {p for p in view.frontier(traps=True) if any(chebyshev(p, t) <= 1 for t in trail)}
            self.level.dead_frontier |= set(trail) | near
            trail.clear()
        frontier = view.frontier() - self.level.dead_frontier
        step = view.step_toward(frontier, avoid_monsters=True) if frontier else None
        if step is None:   # the only way on is across a known trap
            step = view.step_toward(view.frontier(traps=True) - self.level.dead_frontier,
                                    avoid_monsters=True)
        if step is not None and step != (0, 0):
            target = (view.pos[0] + step[0], view.pos[1] + step[1])
            avoid = self.avoid_positions(view, obs)
            if any(chebyshev(target, p) <= 1 for p in avoid):
                if not self.walking_down(obs):
                    # Back beside the slow creature just walked away from: the
                    # way on is past it, so leave it to the stairs instead (M4
                    # round 78: seed 1026 alternated walking away from Creeping
                    # Coins and exploring back into them until it died). Out of
                    # the torch's light it is remembered, not seen (round 85:
                    # seed 1002).
                    return None
                avoid_adj = {(px + dx, py + dy) for px, py in avoid for dx in (-1, 0, 1) for dy in (-1, 0, 1)
                             if (px + dx, py + dy) != view.pos and view.inside(px + dx, py + dy)}
                saved = view.blocked
                view.blocked = saved | avoid_adj
                try:
                    alt = view.step_toward(frontier, avoid_monsters=True) if frontier else None
                    if alt is None:
                        alt = view.step_toward(view.frontier(traps=True) - self.level.dead_frontier,
                                               avoid_monsters=True)
                finally:
                    view.blocked = saved
                if alt is None or alt == (0, 0):
                    return None
                step = alt
        return self.run_or_move(obs, view, step, "explore", "path to the nearest unexplored edge")

    def run_or_move(self, obs: Observation, view: View, step: tuple[int, int] | None, layer: str,
                    reason: str) -> Decision | None:
        """``move``, or the game's Run (SHIFT+direction) where a player runs:
        the path goes straight on over floor for RUN_STRAIGHT squares, or to
        its end with unexplored space or floor beyond (the next square of a
        dark corridor is the nearest unexplored edge: 4,274 of 4,500 explore
        paths in a replay were one square), nothing is in view, the light is
        lit, and max HP at RUN_MHP (the build queue's early games keep
        single steps; a run meets traps as a walk does, Find Traps shows them
        and the game stops at one seen). One key for a corridor
        rather than one a square: 53% of a clvl 39 Elf Priest's keys were
        single explore steps (C64 Balrog, 2026-11-22). The game stops a run
        at junctions, doors, room openings and whatever comes into view
        (Umoria find_run, core/6502/player_run.s). Never straight back the way
        the last run went: two runs could carry it to and fro past the
        oscillation guard, which watches single steps."""
        decision = self.move(view, step, layer, reason)
        last, self.last_run = self.last_run, None
        if decision is None or step is None or decision.key != DIRS[step] or view.creatures \
                or obs.mhp < RUN_MHP or self.lightless() or obs.step < self.blind_until \
                or last == (-step[0], -step[1]):
            return decision
        x, y = view.pos
        path = view.last_path[:RUN_STRAIGHT]
        if not path:
            return decision
        # Run may pass its four-square prefix before returning control.
        # Keep single steps toward a recently detected drainer so scouting
        # and escape can act before entering its reach.
        if any(obs.step - seen < SLOW_AVOID and any(chebyshev(pos, sq) <= 1 for sq in view.last_path)
               for pos, seen in self.level.drainers_seen.items()):
            return decision
        for sx, sy in path:
            if (sx - x, sy - y) != step or view.type_at(sx, sy) != 0x0:   # floor only (WALKABLE_TYPES 0x0)
                return decision
            x, y = sx, sy
        if len(path) < RUN_STRAIGHT and view.type_at(x + step[0], y + step[1]) not in (UNKNOWN, 0x0):
            return decision   # the path ends against a wall or a door: a step does
        made = self.level.runs_from.get((view.pos, step))
        if made is not None and obs.step - made < RUN_REPEAT_STEPS:
            # The same run again: it overshot, a step came back, and it ran
            # again. A clvl 36 Elf Mage ran and stepped back 93 times over on
            # one DL38 square (loop finding, C64 Balrog, 2026-11-22).
            return decision
        self.level.runs_from[(view.pos, step)] = obs.step
        self.last_run = step
        return Decision(DIRS[step] | 0x80, layer, f"{reason}: run")

    def ranged_at(self, obs: Observation, view: View, pos: Pos) -> Decision | None:
        """Attack the creature at ``pos`` from where the player stands, with
        what it carries: an attack spell, an attack wand, the launcher, a
        flask of oil (the lantern's keep stays). A blocker is killed so: a
        Floating Eye's gaze holds only what stands beside it, and characters
        waited by eyes while lice wandered near (maintainer, 2026-11-07:
        "kill all the monsters with all the tools we have available")."""
        creature = view.creatures.get(pos)
        step = self.line_to(view, pos, missile=True) if creature is not None else None
        if step is None or step == (0, 0):
            return None
        far = chebyshev(pos, view.pos)
        glyph = creature.glyph
        attack = self.mage_attack(obs, creature) if self.magic.caster(obs) else None
        if attack is not None:
            self.pending, self.aimed = DIRS[step], (pos, glyph)
            return Decision(*self.magic.pray(attack, f"the '{glyph}' blocks the way: cast {attack} at it"))
        wands = [w for w in ATTACK_WANDS if self.wands.get(w, 0) > 0]
        if wands:
            wand = min(wands, key=ATTACK_WANDS.get)   # the weakest does for a blocker
            self.picking, self.listed, self.pending, self.last_aimed = wand, False, DIRS[step], wand
            return Decision(KEY_AIM, "fight", f"the '{glyph}' blocks the way: aim the {wand} at it")
        if self.launcher is not None and self.ammo > 0 and far <= min(FIRE_RANGE, LAUNCHERS[self.launcher][2]):
            if not self.wielding_launcher:
                if self.secondary_armed:
                    self.wielding_launcher = True
                    self.secondary_stage = None
                    self.last_exchange = "to_launcher"
                    return Decision(KEY_EXCHANGE, "fight", f"the '{glyph}' blocks the way: swap to the {self.launcher}")
                self.secondary_stage = None
                self.picking, self.listed, self.wielding_launcher = self.launcher, False, True
                return Decision(KEY_WEAR, "fight", f"the '{glyph}' blocks the way: wield the {self.launcher}")
            self.pending, self.aimed = DIRS[step], (pos, glyph)
            self.ammo -= 1
            self.missiles["shots"] += 1
            self.fired = True
            return Decision(KEY_FIRE, "fight", f"the '{glyph}' blocks the way: fire the {self.launcher} at it")
        keep = OIL_RESERVE if self.lamp or self.lamp_packed else 0
        if self.oil > keep and far <= THROW_RANGE:
            self.picking, self.listed, self.pending = OIL, False, DIRS[step]
            self.aimed = (pos, glyph)
            return Decision(KEY_THROW, "fight", f"the '{glyph}' blocks the way: throw oil at it")
        return None

    @staticmethod
    def beside(view: View, pos: Pos) -> set[Pos]:
        """The squares next to ``pos`` the player can stand on: a path takes a
        goal square as reached whatever it is, and a level-1 Warrior walked
        into the wall beside a ',' 200 times in 825 steps (2026-11-06)."""
        return {(pos[0] + dx, pos[1] + dy) for dx, dy in DIRS
                if view.passable(pos[0] + dx, pos[1] + dy, avoid_monsters=False, doors=True)}

    def chosen_blocker(self, obs: Observation, view: View) -> Decision | None:
        """A blocker clear_way chose, still there, before any other walk: from
        beside it a path past it counts, so a walk stepped away and the next
        step came back (2026-11-06: a ',' on DL19 with explore, 91 approaches
        in 1,800 steps; a ',' on DL1 with the walk for light, 92 in 278)."""
        if self.level.clear_target not in {**self.level.stationary, **view.creatures}:
            return None
        return self.clear_way(obs, view)

    def clear_way(self, obs: Observation, view: View) -> Decision | None:
        """A creature that never moves (or is never meleed) stands in the only
        way to any exit or unexplored edge: kill it when the monster lore says
        it is weak, rather than search walls behind it (M4 round 70: seed
        1021 rested 9,600 turns behind a Floating Eye in a DL1 corridor and
        starved; VMS Moria's eye has 3d6 HP and a harmless gaze)."""
        if obs.dlvl == 0 or self.afraid:
            return None

        def exits() -> set[Pos]:
            return (view.frontier() - self.level.dead_frontier) | view.stairs_up() | view.stairs_down()
        # Kept once chosen, until it is gone: a step toward it stands next to
        # the square beside it, from where a path past it counts (the start
        # may be beside a monster, no later square may), so the next step
        # walked back to search and the next came again (2026-11-06: four
        # games, 'e' and ',', 100 entries of one square in 550-830 steps).
        # A creature that never moves is remembered out of the light, so the
        # commitment holds there too (2026-11-06: a ',' in a dark corridor,
        # seen every other step, 100 approaches between 100 stair walks).
        known = {**self.level.stationary, **view.creatures}
        committed = self.level.clear_target if self.level.clear_target in known else None
        self.level.clear_target = committed

        def way_out() -> bool:
            # A way ``move`` takes: one whose first step is beside a creature
            # that paralysed the bot is refused there, and a level-4 Paladin
            # behind a Floating Eye with every layer's step refused searched
            # one square 13,000 steps and starved (build queue, 2026-11-16).
            step = view.step_toward(exits(), avoid_monsters=True)
            return step is not None and (step == (0, 0) or not self.into_paralyzer(view, step))
        if committed is None and way_out():
            return None
        # Measured from where the fight will be: from the player, each step
        # toward a committed blocker brought a mover into range and the next
        # walked back out (2026-11-06: a ',' on DL19, 94 approaches).
        if committed is not None:
            ranged = self.ranged_at(obs, view, committed)   # from here, whatever moves near it
            if ranged is not None:
                return ranged
        calm_from = committed if committed is not None else view.pos
        # A slow one only matters beside a paralysing gaze (below); else it
        # is fought or outwalked: worm masses wandering near a ',' turned
        # characters back from it 100 times in 400-1,200 steps (2026-11-06).
        gaze = (self.avoided(known[committed]) if committed is not None
                else any(self.avoided(c) for c in view.creatures.values()))
        paralyzers = set(self.paralyzers_in_view(view))
        if any(chebyshev(p, calm_from) <= CLEAR_WAY_CALM and not self.stationary(c)
               and not self.avoided(c) and not self.still_there(p, obs)
               and not (p in paralyzers and not self.motion.is_confirmed_mobile(c))
               and (gaze or not self.slow(c)) for p, c in view.creatures.items()):
            # Not while something else is coming: paralysed beside an eye,
            # the bot was eaten by the Creeping Coins it had walked away from
            # (M4 round 78, seed 1040). One asleep is not coming: a giant on
            # one square, seen only from inside the room, turned a level-23
            # Gnome back from an eye 100 times in 850 steps (C64 Balrog,
            # 2026-11-06).
            if committed is not None:
                # Chosen: wait here for it to come or go, not walk off and
                # back as it shows and hides (2026-11-06: worm masses by an
                # eye, 81 approaches and 75 stair walks in 571 steps). Not
                # for ever: then that blocker waits a while.
                # Counted for the blocker, not in a row: a calm step between
                # waits reset a run count, and lice by an eye kept it from
                # ever giving up (2026-11-07: 100 entries in 467 steps).
                waits = self.level.clear_waits[committed] = self.level.clear_waits.get(committed, 0) + 1
                if waits <= CLEAR_HOLD:
                    return Decision(KEY_REST, "fight",
                                    f"the '{known[committed].glyph}' blocks the only way on: wait, something moves near it")
                self.level.clear_skip[committed] = obs.step + CLEAR_SKIP
                self.level.clear_waits[committed] = 0
                self.level.clear_target = None
            return None
        bound = STRONG_HP_BASE + STRONG_HP_PER_LEVEL * obs.clvl
        creatures, hazards = view.creatures, view.hazards
        if committed is not None:
            creature = known[committed]
            if chebyshev(committed, view.pos) == 1:
                self.last_attack = (committed, creature.glyph)
                return Decision(DIRS[(committed[0] - view.pos[0], committed[1] - view.pos[1])], "fight",
                                f"the '{creature.glyph}' blocks the only way on: attack it")
            if self.avoided(creature):
                tries = self.level.clear_approaches[committed] = self.level.clear_approaches.get(committed, 0) + 1
                if tries > CLEAR_APPROACHES:
                    self.level.clear_skip[committed] = obs.step + CLEAR_SKIP
                    self.level.clear_approaches[committed] = 0
                    self.level.clear_target = None
                    return None
            beside = self.beside(view, committed)
            # The squares beside it are next to a monster, which an avoiding
            # path may refuse one step short of them (2026-11-06: a C128 game
            # stepped up toward a ',' and back down 95 times). Nothing else
            # moves close (CLEAR_WAY_CALM above): go on past the rule.
            step = (view.step_toward(beside, avoid_monsters=True)
                    or view.step_toward(beside, avoid_monsters=False))
            decision = self.move(view, step, "fight", f"the '{creature.glyph}' blocks the only way on: approach it",
                                 past=committed)
            if decision is not None:
                return decision
            self.level.clear_target = None
        for pos in sorted(creatures, key=lambda p: chebyshev(p, view.pos)):
            creature = creatures[pos]
            if obs.step < self.level.clear_skip.get(pos, 0):
                continue   # waited for too long lately
            # A slow one in the way too: walked away from and back to, a
            # level-22 Warrior went 26 squares west and 28 east along one DL2
            # corridor 300 times (C128, 2026-11-07).
            if not (self.stationary(creature) or self.avoided(creature)
                    or self.slow(creature) or pos in paralyzers) or \
                    strength_of(creature)[0] > bound:
                continue
            # Without it: the edge beside it counts again (no frontier square
            # is next to a hazard), as do paths past it (M4 round 73: seed
            # 1006 searched a room 12,000 turns, a Floating Eye beside its
            # only door).
            view.creatures = {p: c for p, c in creatures.items() if p != pos}
            view.hazards = hazards - {pos}
            try:
                cut = way_out()
                step = None if not cut or chebyshev(pos, view.pos) == 1 else view.step_toward(
                    self.beside(view, pos), avoid_monsters=True)
            finally:
                view.creatures, view.hazards = creatures, hazards
            if not cut:
                continue
            ranged = self.ranged_at(obs, view, pos)
            if ranged is not None:
                self.level.clear_target = pos
                return ranged
            if chebyshev(pos, view.pos) == 1:
                self.last_attack = (pos, creature.glyph)
                return Decision(DIRS[(pos[0] - view.pos[0], pos[1] - view.pos[1])], "fight",
                                f"the '{creature.glyph}' blocks the only way on: attack it")
            decision = self.move(view, step, "fight", f"the '{creature.glyph}' blocks the only way on: approach it",
                                 past=pos)
            if decision is not None:
                self.level.clear_target = pos
                return decision
        # Sealed in: no search spot is next to a creature that never moves,
        # so a weak one, seen or remembered, may hide the secret door: kill it
        # (M4 round 91: seed 1006 searched 21,700 turns, a remembered
        # stationary creature beside the square under the only door).
        if not self.sealed(view):
            return None
        stationary = dict(self.level.stationary)
        stationary.update({p: c for p, c in creatures.items() if self.stationary(c) or self.avoided(c)})
        for pos in sorted(stationary, key=lambda p: chebyshev(p, view.pos)):
            creature = stationary[pos]
            if strength_of(creature)[0] > bound:
                continue
            if chebyshev(pos, view.pos) == 1:
                self.last_attack = (pos, creature.glyph)
                return Decision(DIRS[(pos[0] - view.pos[0], pos[1] - view.pos[1])], "fight",
                                f"sealed in: kill the '{creature.glyph}' beside the walls to search")
            step = view.step_toward(self.beside(view, pos), avoid_monsters=True)
            decision = self.move(view, step, "fight", f"sealed in: approach the '{creature.glyph}' to kill it")
            if decision is not None:
                self.level.clear_target = pos   # kept while it is in view (above)
                return decision
        return None

    def dig_out(self, obs: Observation, view: View) -> Decision | None:
        """Sealed in long after searching: tunnel through the cheapest quartz
        or magma vein toward unexplored space or ground the player cannot
        reach, as a player tunnels out. A level-4 Priest read an unknown
        Scroll of Destruction on DL1, which walled it into veins, and
        searched dead ends for 96,000 steps until it starved (C64 build
        queue, 2026-11-10)."""
        if obs.dlvl == 0 or not self.sealed(view):
            self.level.sealed_since = None
            return None
        if self.level.sealed_since is None:
            self.level.sealed_since = obs.step
        if obs.step - self.level.sealed_since < SEALED_DIG_AFTER:
            return None
        target = self.dig_target(view)
        if target is None:
            if (not self.adjacent and not self.unseen_attack and obs.step >= self.level.unseen_until
                    and not self.recall and not self._has_sealed_jump(obs)
                    and obs.step >= self.level.earthquake_after
                    and self.level.earthquake_tries < EARTHQUAKE_TRIES
                    and self.magic.can(obs, EARTHQUAKE)):
                self.level.earthquake_tries += 1
                self.level.earthquake_after = obs.step + EARTHQUAKE_RETRY
                self.level.groped.clear()
                self.level.felt.clear()
                return Decision(*self.magic.pray(EARTHQUAKE, "sealed in: pray Earthquake to break out"))
            return None
        if chebyshev(target, view.pos) == 1:
            self.level.dig_tries[target] = self.level.dig_tries.get(target, 0) + 1
            self.pending = DIRS[(target[0] - view.pos[0], target[1] - view.pos[1])]
            if self.wands.get(STONE_TO_MUD, 0) > 0:
                # A charge turns the vein to mud at once (the item audit,
                # 2026-11-18), where tunnelling takes many turns.
                self.picking, self.listed, self.last_aimed = STONE_TO_MUD, False, STONE_TO_MUD
                return Decision(KEY_AIM, "dig", f"sealed in: aim the {STONE_TO_MUD} at {target}")
            kind = "quartz vein" if view.veins.get(target) == 0xD else "magma"
            return Decision(KEY_TUNNEL, "dig", f"sealed in: tunnel into the {kind} at {target}")
        beside = {p for p in view.neighbors(*target) if view.passable(*p, avoid_monsters=False)}
        return self.move(view, view.step_toward(beside, avoid_monsters=True), "dig",
                         f"sealed in: walk to the vein at {target}")

    def dig_target(self, view: View) -> Pos | None:
        """The first vein on the cheapest way, through veins (``DIG_COST``)
        and open ground, from the player to an unexplored square or ground
        not reachable now; None when no vein leads anywhere."""
        reach = {view.pos}
        frontier = [view.pos]
        while frontier:
            x, y = frontier.pop()
            for n in view.neighbors(x, y):
                if n not in reach and view.passable(*n, avoid_monsters=False, doors=True):
                    reach.add(n)
                    frontier.append(n)
        best: dict[Pos, int] = {view.pos: 0}
        came: dict[Pos, Pos] = {}
        heap = [(0, view.pos)]
        while heap:
            cost, here = heapq.heappop(heap)
            if cost > best.get(here, cost):
                continue
            if here not in reach and (view.type_at(*here) == UNKNOWN or view.passable(*here, avoid_monsters=False)):
                step = here
                vein = None
                while step in came:
                    if step in view.veins:
                        vein = step
                    step = came[step]
                if vein is not None:
                    return vein
                continue   # an edge the walls already hide nothing behind (dead_frontier)
            for n in view.neighbors(*here):
                kind = view.veins.get(n)
                if kind is not None:
                    if self.level.dig_tries.get(n, 0) >= DIG_TRIES:
                        continue
                    add = DIG_COST[kind]
                elif view.type_at(*n) == UNKNOWN or view.passable(*n, avoid_monsters=False, doors=True):
                    add = 1
                else:
                    continue
                if cost + add < best.get(n, 1 << 30):
                    best[n] = cost + add
                    came[n] = here
                    heapq.heappush(heap, (cost + add, n))
        return None

    def sealed(self, view: View) -> bool:
        """No stairs and no unexplored edge are reachable: only a secret door
        can let the player out. Edges already stood on that revealed nothing
        are no way out (M4 round 52: seed 1005 counted a felt-out dead-end
        corridor as an exit, rested 2,700 turns and starved)."""
        cache = self._sealed_tick
        key = (id(view), len(self.level.dead_frontier), len(view.blocked))
        if cache is not None and key in cache:
            return cache[key]
        exits = (view.frontier() - self.level.dead_frontier) | view.stairs_up() | view.stairs_down()
        result = view.step_toward(exits, avoid_monsters=False) is None
        if cache is not None:
            cache[key] = result
        return result

    def search(self, obs: Observation, view: View, *, forced: bool = False,
               per_spot: int = SEARCHES_PER_SPOT) -> Decision | None:
        """Secret doors only matter when the goal needs somewhere unreached (depth),
        or when the level has no known exit at all (``forced``). Never while
        something unseen attacks: searching stands still (round 21)."""
        if self.unseen_attack or obs.step < self.level.unseen_until:
            # Also for a while after: a caster out of sight keeps casting at a
            # player standing still (M4 round 90: seed 1013 searched a dead
            # end under a Novice Priest's wound spells until dead).
            return None
        if not forced:
            if self.level.scum or obs.dlvl == 0 or obs.dlvl >= self.goal.target_dlvl or self.lightless():
                return None
            if self.hunting_deep(obs) or self.walking_down(obs):
                return None   # hunt or transit down, don't map: sealed in, the forced search still runs
            if sum(self.level.searches.values()) >= SEARCH_BUDGET:
                self.level.scum = True
                return None
        searched = {p for p, n in self.level.searches.items() if n >= per_spot}
        step = None
        unreachable = False
        if per_spot == SEALED_SEARCHES:
            spots = sealed_search_spots(view, searched)
        else:
            spots = view.search_spots(searched)
            step = view.step_toward(spots, avoid_monsters=True)
            if step is None:
                trap_spots = view.search_spots(searched, traps=True)
                unreachable = len(trap_spots) == len(spots)
                spots = trap_spots
        hazards = self.hazards(view)
        if hazards:
            filtered = {s for s in spots if all(chebyshev(p, s) > 1 for p in hazards)}   # M4 round 1
            if len(filtered) != len(spots):
                spots = filtered
                step = None
        if view.pos in spots:
            self.level.searches[view.pos] = self.level.searches.get(view.pos, 0) + 1
            return Decision(KEY_SEARCH, "search", "dead end: search for a secret door")
        if step is None and not unreachable:
            step = view.step_toward(spots, avoid_monsters=True)
        return self.move(view, step, "search",
                         "go to a wall with unexplored space behind it")

    def _has_sealed_jump(self, obs: Observation) -> bool:
        """Whether `_sealed_escape` currently has a finite escape jump or castable long teleport."""
        sealed_cap = 6 if not self.recall_returns(obs) else 2
        can_finite = self.level.sealed_teleports < sealed_cap and (
            self.magic.can(obs, PHASE_DOOR)
            or (obs.step >= self.blind_until
                and (self.teleports > 1 or self.wands.get(TELEPORT_STAFF, 0) > 1 or self.phase > 1)))
        return can_finite or any(self.magic.can(obs, s) for s in (TELEPORT_SELF, PORTAL))

    def _sealed_escape(self, obs: Observation, view: View, *, sealed: bool, reason: str,
                       exhausted: bool = False) -> Decision | None:
        """Escape a sealed pocket/exhausted wing: finite jumps while under sealed_cap,
        then Word of Recall when returning makes sense, and mana-only long-range
        spells (plus Phase Door once all reachable wall spots are exhausted)."""
        sealed_cap = 6 if not self.recall_returns(obs) else 2
        jump = None
        if self.level.sealed_teleports < sealed_cap:
            for spell in (TELEPORT_SELF, PORTAL):
                if self.magic.can(obs, spell):
                    jump = Decision(*self.magic.pray(spell, f"{reason}: cast {spell}"))
                    break
            if jump is None and (self.teleports > 1 or self.wands.get(TELEPORT_STAFF, 0) > 1):
                jump = self.far_escape(obs, f"{reason}: teleport out of sealed wing")
            if jump is None and self.magic.can(obs, PHASE_DOOR):
                jump = Decision(*self.magic.pray(PHASE_DOOR, f"{reason}: cast Phase Door out of sealed wing"))
            if jump is None and self.phase > 1 and obs.step >= self.blind_until:
                self.picking, self.listed = PHASE, False
                jump = Decision(ord("R"), "phase", f"{reason}: read Phase Door out of sealed wing")
        if jump is None:
            if (obs.step >= self.blind_until
                    and (self.hunting_deep(obs) or (sealed and self.recall_returns(obs) and obs.dlvl >= RECALL_FROM))
                    and self.recall >= 2 and not self.recalling):
                self.picking, self.listed = RECALL, False
                return Decision(ord("R"), "recall", f"{reason}: read Word of Recall")
            if sealed and (not self.lightless() or self.stuck(view)):
                spells = (TELEPORT_SELF, PORTAL, PHASE_DOOR) if exhausted else (TELEPORT_SELF, PORTAL)
                for spell in spells:
                    if self.magic.can(obs, spell):
                        jump = Decision(*self.magic.pray(spell, f"{reason}: cast {spell}"))
                        break
        if jump is not None:
            self.level.sealed_teleports += 1
            self.level.searches.clear()
            if exhausted:
                self.level.groped.clear()
                self.level.dead_frontier.clear()
            return jump
        return None

    def stair_scum(self, obs: Observation, view: View) -> Decision | None:
        """Leave an exhausted level for a fresh one: up, or down only while the
        goal still wants depth (never deeper than the goal needs)."""
        if obs.dlvl == 0:
            return None
        deeper_ok = self.deeper_ok(obs)
        here = view.type_at(*view.pos)
        # Ready for more depth, a known down staircase beats the nearest one:
        # up undid the goal's progress (M5b round 34: a level-9 Dwarf Priest
        # climbed from DL2 93 times by the nearest stairs).
        down = view.stairs_down() if deeper_ok else set()
        if down and view.step_toward(down, avoid_monsters=False) is None:
            # Known, but no known way there (Detect Doors/Stairs shows them
            # anywhere): no reason to stay. A level-5 C128 Priest stood on
            # the up stairs of an exhausted DL1 with three such down stairs
            # known and searched walls 308,000 steps until it starved (build
            # queue, 2026-11-11).
            down = set()
        groped = False
        if (self.lightless() and not down and not self.food_low()
                and not self.stuck(view) and not self.level.scum):
            groped = True
            decision = self.grope(view, obs)
            if decision is not None:
                return decision
        if (here == TYPE_STAIRS_UP and not down) or (here == TYPE_STAIRS_DN and deeper_ok):
            return Decision(ord("<") if here == TYPE_STAIRS_UP else ord(">"), "stair-scum",
                            "level exhausted: take the stairs to a fresh level")
        avoid = self.avoid_positions(view, obs)
        blocked_by_avoided = False
        for exits in (down, view.stairs_up()):   # down when ready, else (or unreachable) up
            if exits:
                step = self.avoiding_step(obs, view, exits) if avoid else self.committed_step(view, exits)
                if step is None and avoid and view.step_toward(exits, avoid_monsters=True) is not None:
                    blocked_by_avoided = True
                decision = self.run_or_move(obs, view, step, "stair-scum",
                                            "level exhausted: path to the nearest staircase")
                if decision is not None:
                    return decision
        if blocked_by_avoided:
            spell = next((s for s in (TELEPORT_SELF, PORTAL) if self.magic.can(obs, s)), None)
            if spell is not None:
                return Decision(*self.magic.pray(spell, f"avoided creatures block the stairs: cast {spell}"))
            jump = self.far_escape(obs, "avoided creatures block the stairs")
            if jump is not None:
                return jump
        if self.lightless():
            # No known way in the dark: feel it, as resupply does. Too poor
            # for town to help, resupply never walks it there: a level-3 Apple
            # IIe Priest with 1 gold in the dark (its spare torches unlit, see
            # decide) knew both staircases of a DL1 level, took every dark
            # corridor mouth for a dead end and searched walls 330,000 steps,
            # starving (build queue, 2026-11-11).
            exits = view.stairs_down() if deeper_ok else set()
            for stairs in (exits, view.stairs_up()):
                step = self.dark_step(view, stairs) if stairs else None
                if step is not None:
                    return self.move(view, step, "stair-scum", "level exhausted, no light: feel the way to the stairs")
        if self.food_low() or self.stuck(view):
            # No way up and short of food (M4 round 39: seeds 1002, 1004, 1019,
            # 1020 searched sealed pockets until they starved): down first.
            # Stuck too: the walls of a big level are never all searched, and
            # a level-21 Paladin searched one DL1 74,000 steps with a down
            # staircase in view (C128, 2026-11-06).
            decision = self.down_to_climb_back(view)
            if decision is not None:
                return decision
        decision = self.way_on(obs, view)
        if decision is not None:
            return decision
        if self.lightless() and not groped:
            decision = self.grope(view, obs)
            if decision is not None:
                return decision
        sealed = self.sealed(view)
        search_cap = SEARCH_BUDGET // 3 if self.level.sealed_teleports else SEARCH_BUDGET
        if (self.hunting_deep(obs) or self.walking_down(obs) or sealed) \
                and sum(self.level.searches.values()) >= search_cap:
            decision = self._sealed_escape(obs, view, sealed=sealed, reason="no staircase after searching")
            if decision is not None:
                return decision
        per_spot = SEALED_SEARCHES if sealed else SEARCHES_PER_SPOT
        decision = self.search(obs, view, forced=True, per_spot=per_spot)
        if decision is not None or obs.dlvl >= self.goal.target_dlvl:
            return decision
        # No way up and nothing left to search (§14.3 round 4): go down even if
        # not ready, then climb straight back to a fresh level (``resupply``).
        return self.down_to_climb_back(view)

    def way_on(self, obs: Observation, view: View) -> Decision | None:
        """Hunting deep (``hunting_deep``), an exhausted level with no way up
        in reach and no readiness for deeper: down the known stairs and
        straight back up to a fresh level, as a player stair-scums; none
        known, Detect Doors/Stairs (a Mage's Find Hidden Traps/Doors) first.
        Searching walls came first: a clvl 39 Elf Priest searched DL37 dead
        ends 22,000 times in 2.4 hours, 5% of its keys, its level mapped and
        only down stairs known (C64 Balrog, 2026-11-22). A teleport is no
        help there: in a 12,000-step replay Portal landed on mapped floor all
        529 times."""
        if not self.hunting_deep(obs):
            return None
        if view.stairs_down() and (self.recall_keeps(obs, obs.dlvl + 1)
                                   or (obs.dlvl + 1 <= self.max_dlvl and self.depth_ready(obs, obs.dlvl + 1))):
            # Never so deep that Word of Recall no longer comes back down:
            # the deepest level, two past ready, had seven characters walking
            # down from DL1 after every town trip (C64 Balrog, 2026-11-22).
            decision = self.down_to_climb_back(view)
            if decision is not None:
                return decision
        magic = self.magic
        finder = DETECT_DOORS if magic.spare(obs, DETECT_DOORS) else None
        if finder is not None and obs.step >= self.level.detect_after and obs.step >= self.blind_until:
            self.level.detect_after = obs.step + DETECT_EVERY
            return Decision(*magic.pray(finder, f"no staircase in reach: pray {finder}"))
        if self.mapping_scrolls > 0 and not self.level.mapped and obs.step >= self.blind_until:
            self.level.mapped = True
            self.picking, self.listed = MAGIC_MAPPING, False
            return Decision(ord("R"), "scout", "no staircase in reach: read Scroll of Magic Mapping")
        return None

    def hopping_out(self) -> bool:
        """Down-and-back hops that never got higher: arriving by up stairs is
        on a down staircase, so the next level up is no nearer. A level-27
        Priest hopped DL3-DL4 and then stood in the dark 2.4 million steps,
        two Words of Recall in its pack (C64 Balrog, 2026-11-06). Stuck
        then with no Recall to read: hop again, or a level-12 Warrior
        walked to a down staircase it would not take and searched dead ends,
        27,000 steps on one DL3 (C128, same day)."""
        if self.climb_hops >= CLIMB_HOPS and self.level.since_progress >= STUCK_STEPS and not self.recall:
            self.climb_hops = 0
        return self.climb_hops >= CLIMB_HOPS

    def climb_hop(self, view: View, why: str) -> Decision:
        if self.climb_from is None:
            self.climb_from = view.dlvl
        self.climb_hops += 1
        return Decision(ord(">"), "stair-scum" if why.startswith("no way up") else "resupply", why)

    def down_to_climb_back(self, view: View) -> Decision | None:
        if self.hopping_out():
            return None   # Word of Recall (recall_trip), or explore for the way up
        if view.type_at(*view.pos) == TYPE_STAIRS_DN:
            return self.climb_hop(view, "no way up: take the down stairs to climb back")
        return self.move(view, view.step_toward(view.stairs_down(), avoid_monsters=True), "stair-scum",
                         "no way up: path to the down stairs")
