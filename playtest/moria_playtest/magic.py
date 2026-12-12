"""Prayers (M5b, docs/AI_PLAYTEST_DESIGN.md §16): the cast layer.

Only what the goals need (maintainer decision §16.4 item 3): healing, fear,
finding the way out, and food, added as the traces call for them.

The game's flow (core/6502/player_magic.s): ``P`` asks "Prayer book (a-v)?", then
"Pray which? (a-c, ESC)"; ``?`` there shows the list of known prayers with
their mana and level, and a letter prays one. ``F`` asks "Study which book
(a-v)?" and a priest learns a random prayer it is ready for from that book
("You learn from the book!", or "No new spells to learn.").

Books bind a caster (maintainer, 2026-10-25): a prayer is learned from, and
prayed from, the book that holds it, so the bot studies each book it carries
and prays through the right one. The book prompt letters only the prayer
books carried, in pack order (``piw_pick_filtered_inv_key``), and a new book
lands in the first empty pack slot (``inv_add_item``), so with more than one
book the bot reads their order from the prompt's ``?`` list.

Mage-book casters (Mage, Rogue, Ranger; M5d) cast with ``m`` through "Spell
book (a-v)?" and "Cast which? (a-p, ESC)", whose ``?`` list is titled "Mage
Book". Studying, they choose: after the book prompt the game shows the spells
that book can teach under "Study", with "Learn which? (a-c, esc)"
(``item_gain_spell``, core/6502/player_gain_spell_impl.s), and the bot picks by
``LEARN_ORDER``.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from .game import Mode, Observation

KEY_PRAY, KEY_CAST, KEY_STUDY, KEY_LIST, KEY_ESC = ord("P"), ord("M"), ord("F"), ord("?"), 0x1B
STATUS_MP = re.compile(r"MP:\s*(\d+)/(\d+)")
LIST_ROW = re.compile(r"^ ([a-z])\) (.+?)\s+(\d+)\s+(\d+)\s*$")   # " b) Cure Light Wounds   2    1"
CPM_LIST_ROW = re.compile(r"^\s+([a-z])\) (.+?)\s+(\d+)\s+(\d+)\s+\d+%\s+\S.*$")
BOOK_RANGE = re.compile(r"\(a-([a-v])(?:,\s*\?-list)?\)")
WHICH_RANGE = re.compile(r"(?:Pray|Cast|Recite) which(?: (?:spell|prayer))?\??\s*\(a-([a-z])\b", re.I)
PACK_ROW = re.compile(r"^\s*([a-v])\) (?:\d+ )?(\S.*?)\s*$")

CURE_LIGHT, CURE_MEDIUM = "Cure Light Wounds", "Cure Medium Wounds"
CURE_SERIOUS, CURE_CRITICAL, HEAL = "Cure Serious Wounds", "Cure Critical Wounds", "Heal"   # Priest books 6-7
REMOVE_FEAR, DETECT_DOORS, CREATE_FOOD = "Remove Fear", "Detect Doors/Stairs", "Create Food"
RESIST_HEAT_COLD = "Resist Heat and Cold"   # Priest book 5: Moria8 breath is all fire (monster_cast_breath)
DETECT_EVIL = "Detect Evil"   # Priest book 1: the evil creatures on the level (dragons among them)
LIGHT_SPELLS = ("Call Light", "Light Area")   # a Priest's and a Mage's: light what is around
HEALS = (HEAL, CURE_CRITICAL, CURE_SERIOUS, CURE_MEDIUM, CURE_LIGHT)   # best first
PORTAL, SANCTUARY = "Portal", "Sanctuary"                 # escapes (Words of Wisdom)
BLIND, CHANT, ORB = "Blind Creature", "Chant", "Orb of Draining"   # control, Bless x2, attack
DISPEL_EVIL, HOLY_WORD = "Dispel Evil", "Holy Word"   # Exorcisms and Dispellings: every evil creature in view; Holy Word heals 1000
MAGIC_MISSILE, DETECT_MONSTERS, PHASE_DOOR = "Magic Missile", "Detect Monsters", "Phase Door"   # Mage book
FIND_TRAPS, STINKING_CLOUD = "Find Hidden Traps/Doors", "Stinking Cloud"   # Beginners-Magick, level 3
BLESS, PRIEST_FIND_TRAPS, SLOW_POISON = "Bless", "Find Traps", "Slow Poison"   # Beginners Handbook
NEUTRALIZE_POISON = "Neutralize Poison"                                         # Chants and Blessings
LIGHTNING_BOLT, CURE_POISON, SLEEP_I = "Lightning Bolt", "Cure Poison", "Sleep I"   # Magick I, level 5
TELEPORT_SELF, FROST_BOLT = "Teleport Self", "Frost Bolt"   # Magick I, level 7
# From this deep, the mana for a known long escape (Teleport Self, Portal) is
# kept as the heal's is (Magic.spare): a clvl 36 Ranger cast Magic Missile at
# an Ancient White Dragon down to 4 of 103 mana, survived a breath at 65 HP
# with Teleport Self known but unaffordable, and died to the next (C64 Balrog,
# 2026-11-16).
ESCAPE_MANA_DLVL = 20
FIRE_BOLT, FROST_BALL, FIRE_BALL = "Fire Bolt", "Frost Ball", "Fire Ball"   # Magick II 15; Guide to Power 19, 29
# A Mage's attacks and their average damage (core/6502/spell_effects.s; docs/
# FEATURE_MAP.md §7.2): bolts 2d6, 3d8, 4d8 and 6d8; balls 9, 33 and 49.
MAGE_ATTACKS = {MAGIC_MISSILE: 7.0, STINKING_CLOUD: 9.0, LIGHTNING_BOLT: 13.5, FROST_BOLT: 18.0,
                FIRE_BOLT: 27.0, FROST_BALL: 33.0, FIRE_BALL: 49.0}

# How each spell is cast (core/6502/player_magic_execute_overlay.s, the dispatch
# tables): at a direction, on a pack item, or on the caster and what is
# around it. M7 criterion 2 asks for every spell and prayer a class learns
# below level 25, so can cast before reaching it, cast with its effect seen (§23.2).
AIMED = frozenset({MAGIC_MISSILE, STINKING_CLOUD, "Confusion", LIGHTNING_BOLT, SLEEP_I, FROST_BOLT,
                   "Turn Stone to Mud", "Polymorph Other", FIRE_BOLT, "Slow Monster", FROST_BALL,
                   "Teleport Other", FIRE_BALL, BLIND, ORB})
ON_ITEM = frozenset({"Identify", "Recharge Item I", "Recharge Item II"})
# Self-cast spells whose effect needs creatures in view.
AT_CREATURES = frozenset({"Sleep II", "Sleep III", "Turn Undead", "Dispel Undead", "Dispel Evil", "Holy Word"})
# Never cast to see them work: they wreck the level or ask for a monster letter.
# Earthquake only reshapes the walls nearby (VMS) and is a prayer criterion 2
# needs (Priests and Paladins lacked only it, 2026-11-01).
NOT_EXERCISED = frozenset({"Word of Destruction", "Genocide"})
# A cast that did nothing to see: failure, a bolt that hit nothing, a refusal.
# VMS's overcast messages: spells and prayers (the game since 2026-11-18;
# "You faint from fatigue." before).
FAINTS = ("You faint from the effort", "You faint from fatigue")
NO_EFFECT = ("Your spell fails.", "You lost your concentration!", "fizzles out", *FAINTS,
             "You're not experienced enough.", "You don't know that spell.", "You have nothing there.")
# A creature's own doing in the same messages is not the spell's effect (a
# Magic Missile's "evidence" was "the White Icky-Thing hits you", M7).
CREATURE_ACT = re.compile(r"[Tt]he [^.!|]*? (?:hits|misses|bites|touches|stings|claws|crushes|kicks|casts|"
                          r"breathes|gazes|spits|butts|crawls|frightens|confuses|teleports|tries|shrieks)"
                          r"[^.!|]*[.!]?")
# Screen text that is the cast's own prompts, not its effect.
PROMPT_TEXT = re.compile(
    r"(?:Use which )?(?:Spell|Prayer|spell|prayer) book\?? \(a-[a-v](?:, \?-list)?\)\??|"
    r"(?:Cast|Pray|Recite) which[^?]*\?.*|(?:Which )?[Dd]irection\?.*|--?more--|\(a-., ESC\)|ESC"
)

# The prayer books in order (core/6502/item_tables.s itn_48, itn_58-60), and the
# character level of each book's first prayer for a Priest and a Paladin
# (docs/FEATURE_MAP.md §7.3): a book is worth buying from then on.
PRAYER_BOOKS = ("Beginners Handbook", "Words of Wisdom", "Chants and Blessings", "Exorcism")
# Rogues and Rangers cast from the Mage books too; the first spell of each
# book at their levels (core/6502/spell_class_data.s; 99: none to learn there).
# Without them they never bought past Beginners-Magick: 5 of 11 Rogue and 7 of
# 24 Ranger spells seen in the M7 queue (2026-11-01). Tactic "class_books".
CASTER_BOOK_LEVELS = {"rogue": (5, 15, 25, 99), "ranger": (3, 7, 17, 27)}
BOOK_LEVELS = {"priest": (1, 5, 9, 15), "paladin": (1, 9, 15, 29),
               # A Mage's first spell in each book (core/6502/spell_class_data.s
               # mage_spell_level: spells 7, 16 and 24; M5f)
               "mage": (1, 3, 9, 19)}
FIRST_BOOK = PRAYER_BOOKS[0]   # every Priest and Paladin starts with it (core/6502/player_create.s)
# The store and pack show "Holy Book of Prayers <title>", cut to the line's
# width: "Holy Book of Prayers Words" at the C64 Temple (M5b round 22, seed
# 1003 replay: no book was ever bought under the bare title).
BOOK_PREFIX = "Holy Book of Prayers "


# The Mage books in order (core/6502/item_tables.s itn_47, itn_55-57); the classes
# that cast from them (core/6502/tables.s class_properties, spell type 1).
MAGE_BOOKS = ("Beginners-Magick", "Magick I", "Magick II", "The Mages Guide to Power")
MAGE_CLASSES = ("mage", "rogue", "ranger")
MAGE_BOOK_PREFIX = "Spellbook "   # the store and pack name (core/6502/item_identification.s)
# Spells to learn first when the Study list offers a choice: the attack, the
# escape, then the traps that kill 6-9 HP Mages on DL1 and healing, then the
# second book's bolts, poison cure and long escape (M5f: Mages learned their
# whole book but cast only Magic Missile); anything else in list order.
LEARN_ORDER = (MAGIC_MISSILE, PHASE_DOOR, FIND_TRAPS, CURE_LIGHT, STINKING_CLOUD, DETECT_MONSTERS,
               LIGHTNING_BOLT, CURE_POISON, TELEPORT_SELF, FROST_BOLT, SLEEP_I,
               FIRE_BOLT, FROST_BALL, FIRE_BALL)


def store_name(book: str) -> str:
    """The shortest start of a book's shown name that tells it apart."""
    if book in MAGE_BOOKS:
        return MAGE_BOOK_PREFIX + book
    return BOOK_PREFIX + book.split()[0][:5]


def books_for(klass: str) -> tuple[str, ...]:
    return MAGE_BOOKS if klass in MAGE_CLASSES else PRAYER_BOOKS


def mage_book_of(name: str) -> str | None:
    """The Mage book a store or pack line names: the longest title first,
    since "Magick I" is the start of "Magick II". A title cut short by a
    40-column line ("You see a Spellbook The Mages Guide to P") is the one
    book it is the start of: Mages walked to the Magic Shop 585 times a
    run for the Guide to Power, saw it on the floor and passed it by (C64
    Balrog, 2026-11-23), and Fire Ball, Word of Destruction and Genocide
    were never cast."""
    full = next((book for book in sorted(MAGE_BOOKS, key=len, reverse=True) if book in name), None)
    if full is not None or MAGE_BOOK_PREFIX not in name:
        return full
    rest = name.split(MAGE_BOOK_PREFIX, 1)[1].rstrip(". ")
    cut = [book for book in MAGE_BOOKS if rest and book.startswith(rest)]
    return cut[0] if len(cut) == 1 else None


def book_of(name: str) -> str | None:
    """The prayer or Mage book a store or pack line names, full or cut short."""
    if name.startswith(MAGE_BOOK_PREFIX):
        return mage_book_of(name)
    for book in PRAYER_BOOKS:
        full = BOOK_PREFIX + book
        if book in name or (name.startswith(store_name(book)) and full.startswith(name.rstrip())):
            return book
    return None


@dataclass(frozen=True)
class Prayer:
    letter: str
    mana: int
    level: int
    book: str = FIRST_BOOK


class Magic:
    """What the character knows, the books it carries, and the prayer in progress."""

    def __init__(self, klass: str = "priest") -> None:
        self.mage = klass in MAGE_CLASSES
        self.book_names = MAGE_BOOKS if self.mage else PRAYER_BOOKS
        self.first_book = self.book_names[0]   # every caster starts with its first book (core/6502/game_loop.s)
        self.ever_books: set[str] = set()      # every book ever listed or read: only grows (prompt's shortcut)
        self.carried_books: list[str] | None = None   # the last book list as read, for the brain's books owned
        self.key = KEY_CAST if self.mage else KEY_PRAY
        self.known: dict[str, Prayer] = {}
        self.books: list[str] | None = None   # prayer books in book-prompt order; None: unknown
        self.listing_books = False            # the book prompt's "?" list is open
        self.listed_books: set[str] = set()   # books whose prayer list has been read
        self.listed = False                   # every carried book's list read since the last change
        self.current: str | None = None       # the book chosen at the last book prompt
        self.reading: str | None = None       # the book whose list the open P flow reads
        self.wanted: str | None = None        # the prayer the open P flow is for ("" = read a list only)
        self.studying = False
        self.study_due = True                 # a level-up (or a new character) may have a prayer to learn
        self.study_book: str | None = None    # the book the open F flow chose
        self.study_done: set[str] = set()     # books with nothing to learn until the next level
        self.last: str | None = None          # the prayer last prayed, for the game's answer
        self.which_pending = False            # a spell letter was just sent at Cast/Pray which?
        # Every cast and what came of it (M7 criterion 2): name -> cast,
        # failed, effect (something seen), and the first evidence seen.
        self.ledger: dict[str, dict[str, object]] = {}
        self.casting: dict[str, object] | None = None   # the cast whose effect is awaited
        self.signature: tuple[int, ...] = ()   # traps, doors and stairs in view at the last command screen
        self.refused: set[str] = set()        # refused without a turn: not again until the next level up or dungeon level
        self.lost_book: str | None = None     # a book found missing at a cast (the brain buys it again)

    @staticmethod
    def mana(obs: Observation) -> tuple[int, int]:
        """Mana and its maximum, from zero page where the build lists them:
        on 40 columns three-digit mana pushes the maximum's last digit off
        the status line ("MP:100/16AC:57"), read as full, and a clvl 40
        Priest left town for the Balrog at 100 of 161 again and again (C64
        Balrog, 2026-11-12). The status line otherwise."""
        if obs.abi is not None and hasattr(obs.abi, "zp_player_mmp"):
            return obs.zp8("zp_player_mp"), obs.zp8("zp_player_mmp")
        match = STATUS_MP.search(obs.rows[23])
        return (int(match.group(1)), int(match.group(2))) if match else (0, 0)

    def caster(self, obs: Observation) -> bool:
        return self.mana(obs)[1] > 0

    def feeds(self, obs: Observation) -> bool:
        """Create Food known and within the character's maximum mana: food
        need not send it back to town (M5b round 34: a level-9 Dwarf Priest
        made 191 town trips for 1-3 rations each)."""
        prayer = self.known.get(CREATE_FOOD)
        return (prayer is not None and CREATE_FOOD not in self.refused and prayer.level <= obs.clvl
                and prayer.mana <= self.mana(obs)[1])

    def can(self, obs: Observation, name: str) -> bool:
        prayer = self.known.get(name)
        return (prayer is not None and name not in self.refused and prayer.level <= obs.clvl
                and prayer.mana <= self.mana(obs)[0])

    def new_book(self) -> None:
        """A book bought: learn the pack order again, then study and read it."""
        self.books, self.listed, self.study_due = None, False, True
        self.study_done.clear()

    def note(self, messages: str) -> None:
        if "Welcome to level" in messages:
            self.study_due = True
            self.study_done.clear()
            self.refused.clear()
        if self.last and ("You're not experienced enough." in messages or any(f in messages for f in FAINTS)
                          or "You don't know that spell." in messages):
            # Refused, or a faint (a turn, paralysis, and a third of the time
            # Constitution): trying again would repeat forever, or drain it.
            self.refused.add(self.last)
            self.last = None
            if any(f in messages for f in FAINTS):
                # The book or the cost was not what the bot thought: list the
                # books again. A clvl 19 Elf Ranger's save held
                # ["Beginners-Magick"] with only Magick I carried, and every
                # restore fainted again (C64 Balrog, 2026-11-18).
                self.books = None
        which_pending, self.which_pending = self.which_pending, False
        spell = self.last or self.wanted
        if spell and "Never mind." in messages and (which_pending or "which?" in messages):
            # The spell's book is not carried (burnt or lost), or its letter is
            # rejected by the book's list (2026-11-05: Stinking Cloud cast 48,050
            # times without Magick I; 2026-12-12: VIC-20 HAL_PLATFORM_MSG_NATIVE_WRAP
            # clears "which?" before printing "Never mind.", looping Frost Bolt
            # 33,333 times). Not again until the next level, and the book is lost.
            self.refused.add(spell)
            self.lost_book = self.known[spell].book if spell in self.known else None
            self.last = self.wanted = None
        if "You have nothing there." in messages and (self.wanted is not None or self.studying):
            # No book of this kind carried: the book prompt never opened and
            # no turn passed (M5d round 1: a Ranger that dropped its book cast
            # 56,018 times). Not again until the next level.
            if self.wanted:
                self.refused.add(self.wanted)
            self.wanted, self.studying, self.study_due, self.listed, self.books = None, False, False, True, None
        if self.reading is not None and "You don't know that spell." in messages:
            # Nothing learned from this book yet: its list cannot be shown.
            # Read again once a prayer is learned from it (M5b round 23: a
            # new Words of Wisdom was asked for 1,500 times in town).
            self.listed_books.add(self.reading)
            self.listed = self.books is not None and all(b in self.listed_books for b in self.books)
        self.reading = None
        if "You learn from the book!" in messages or "You have learned the " in messages:
            if self.study_book is not None:
                self.listed_books.discard(self.study_book)   # a new prayer there: read its list again
            self.listed = False
            self.study_due = True    # perhaps another
            self.study_book = None
        if "No new spells to learn." in messages or "No learnable spells in that book." in messages:
            if self.study_book is not None:
                # Nothing more in this book: the next one, if any.
                self.study_done.add(self.study_book)
                self.study_due = self.books is None or any(b not in self.study_done for b in self.books)
            else:
                self.study_due = False   # nothing to learn at all: no book was asked for
            self.study_book = None

    def spare(self, obs: Observation, name: str) -> bool:
        """``name`` can be prayed and still leave the mana for the best heal
        known: a level-1 Priest's Bless spent the 2 mana its only heal
        needed (M5b round 16). From ESCAPE_MANA_DLVL down, the long escape's
        too (Teleport Self or Portal, the cheaper known)."""
        if not self.can(obs, name):
            return False
        heal = next((self.known[h].mana for h in HEALS if h in self.known and self.known[h].level <= obs.clvl), 0)
        escape = 0
        if obs.dlvl >= ESCAPE_MANA_DLVL and name not in (TELEPORT_SELF, PORTAL):
            escape = min((self.known[e].mana for e in (TELEPORT_SELF, PORTAL)
                          if e in self.known and self.known[e].level <= obs.clvl), default=0)
        return self.mana(obs)[0] - self.known[name].mana >= heal + escape

    def book_of(self, name: str) -> str | None:
        """The book of this caster's kind that a pack line names."""
        if self.mage:
            return mage_book_of(name)
        return book_of(name)

    def pray(self, name: str, why: str) -> tuple[int, str, str]:
        """Pray, or for a Mage-book caster cast, ``name``. A new flow: the
        game's answers from here on are to it, not to the prayer before
        (``last``). A clvl 40 Priest's Orb of Draining killed a Sorcerer, it
        read its books' lists after the level-up, its own ESC drew "Never
        mind." and Orb was refused for good: no level-up would come to lift
        it: every Balrog character since inherited it, Orb never prayed again
        (C64 Balrog, 2026-11-10)."""
        self.wanted, self.last, self.which_pending = name, None, False
        return self.key, "pray", why

    def study(self) -> tuple[int, str, str]:
        self.studying, self.study_book, self.last, self.which_pending = True, None, None, False
        return KEY_STUDY, "pray", "study the prayer books"

    def read_list(self) -> tuple[int, str, str]:
        return self.pray("", "read the prayer list")

    def target_book(self) -> str | None:
        """The book the flow in progress needs."""
        books = self.books or []
        if self.studying:
            # The latest book first: each level-up's new prayers went to the
            # Beginners Handbook's leftovers, and Priests with Words of
            # Wisdom died at level 7-10 praying Cure Light Wounds, never
            # having learned Cure Medium Wounds or Portal (M5b round 35).
            left = [b for b in books if b not in self.study_done]
            return max(left, key=lambda b: self.book_names.index(b) if b in self.book_names else -1, default=None)
        if self.wanted == "":
            return next((b for b in books if b not in self.listed_books), None)
        prayer = self.known.get(self.wanted or "")
        return prayer.book if prayer is not None and prayer.book in books else None

    def choose_book(self, letter_of: dict[str, str]) -> tuple[int, str, str]:
        book = self.target_book()
        studying, self.studying = self.studying, False
        if book is None:
            if self.wanted:
                # Known, but in no book the prompt offers: not again this
                # level, and the books are listed again (M5b round 23b: a
                # Priest that picked up books asked for Portal 2,500 times).
                self.refused.add(self.wanted)
                self.books = None
                # Its spell may be filed under a book it lacks: read the
                # offered books' lists again, which files their spells under
                # them. A clvl 19 Elf Ranger read Magick I's list believing it
                # Beginners-Magick (stolen) and refused every spell in turn,
                # 307 times in 15,000 steps (C64 Balrog, 2026-11-18).
                self.listed_books.difference_update(letter_of)
            self.wanted = None
            return KEY_ESC, "prompt", "no book wanted: cancel"
        self.current = book
        self.reading = book if self.wanted == "" else None
        if studying:
            self.study_book = book
        return ord(letter_of[book].upper()), "prompt", f"the book {book}"

    def book_list(self, obs: Observation) -> tuple[int, str, str]:
        """The book prompt's "?" list: the books carried, in prompt order."""
        letters: dict[str, str] = {}
        order: list[str] = []
        for row in obs.rows[1:23]:
            match = PACK_ROW.match(row)
            if match:
                name = self.book_of(match.group(2)) or match.group(2)
                letters[name] = match.group(1)
                order.append(name)
        self.listing_books = False
        self.ever_books.update(order)
        self.carried_books = order
        if not order:
            self.studying, self.wanted = False, None
            return KEY_ESC, "prompt", "no prayer book listed: cancel"
        if self.books is not None and any(b not in self.books for b in order):
            self.study_due = True   # a book picked up: something to learn there, perhaps
            self.study_done.clear()
        self.books = order
        self.listed = all(b in self.listed_books for b in order)
        return self.choose_book(letters)

    def prompt(self, obs: Observation) -> tuple[int, str, str]:
        """Answer the book, prayer and list prompts of the flow in progress."""
        if obs.stage == "book":
            if self.wanted is None and not self.studying:
                return KEY_ESC, "prompt", "no prayer wanted: cancel"
            match = BOOK_RANGE.search(obs.rows[0])
            count = ord(match.group(1)) - ord("a") + 1 if match else 1
            if self.books is None or len(self.books) != count:
                if count == 1 and self.books is None and (self.listed_books | self.ever_books) <= {self.first_book}:
                    # A new character's one book is its starting book: no list.
                    self.books = [self.first_book]
                    self.listed = self.first_book in self.listed_books
                else:
                    # Listed otherwise (no game turn): one book offered of a
                    # character that had others need not be the starting one.
                    # A Brigand stole a clvl 16 Elf Ranger's Beginners-Magick,
                    # Magick I was book a, and "Magic Missile" cast its Confuse
                    # Monster at 6 mana, 23 faints and its Constitution (C64
                    # Balrog, 2026-11-17); a restored save, its book list
                    # forgotten, fainted 23 times again (2026-11-18).
                    self.listing_books = True
                    return KEY_LIST, "prompt", "list the prayer books"
            return self.choose_book({b: chr(ord("a") + i) for i, b in enumerate(self.books)})
        book = self.current or self.first_book
        if obs.stage == "learn_prompt":
            return KEY_LIST, "prompt", "show the study spell list"
        if obs.stage == "learn":
            return self.learn(obs)
        if obs.stage == "list":
            seen: set[str] = set()
            for row in obs.rows[2:23]:
                match = LIST_ROW.match(row)
                if match:
                    seen.add(match.group(2))
                    self.known[match.group(2)] = Prayer(match.group(1), int(match.group(3)), int(match.group(4)), book)
                    self.refused.discard(match.group(2))   # in a book carried: castable again
                elif (cpm := CPM_LIST_ROW.match(row)):
                    name = cpm.group(2).strip()
                    seen.add(name)
                    self.known[name] = Prayer(cpm.group(1), int(cpm.group(4)), int(cpm.group(3)), book)
                    self.refused.discard(name)
            if seen:
                for stale in [n for n, p in self.known.items() if p.book == book and n not in seen]:
                    del self.known[stale]
            self.listed_books.add(book)
            self.ever_books.add(book)
            self.listed = self.books is not None and all(b in self.listed_books for b in self.books)
        wanted, prayer = self.wanted, self.known.get(self.wanted or "")
        if obs.stage == "which" and book not in self.listed_books:
            return KEY_LIST, "prompt", "show the prayer list"
        self.wanted = None
        if prayer is None or not wanted or prayer.book != book:
            return KEY_ESC, "prompt", "the prayer list is read" if book in self.listed_books else "prayer not known: cancel"
        if obs.stage == "which":
            match = WHICH_RANGE.search(" ".join(obs.rows[:2]))
            if match and prayer.letter > match.group(1).lower():
                # Prompt range is shorter than prayer.letter: self.books drifted
                # without changing count, or this book's list changed. Re-list
                # books (and this book) instead of sending an invalid letter.
                self.books = None
                self.listed = False
                self.listed_books.discard(book)
                return KEY_ESC, "prompt", f"book {book} lacks letter {prayer.letter}: cancel"
        self.last = wanted
        self.which_pending = True
        entry = self.ledger.setdefault(wanted, {"cast": 0, "failed": 0, "effect": 0, "evidence": ""})
        entry["cast"] = int(entry["cast"]) + 1   # type: ignore[call-overload]
        self.casting = {"name": wanted, "hp": obs.hp, "pos": list(obs.pos), "messages": "",
                        "signature": self.signature}
        return ord(prayer.letter.upper()), "prompt", f"pray {wanted}"

    def watch_cast(self, obs: Observation, signature: tuple[int, ...] | None = None) -> None:
        """Every screen after a cast: gather its messages; at the next command
        screen, given the traps, doors and stairs now in view, decide whether
        it failed or showed its effect: a message of its own, the caster moved
        (Phase Door, Teleport Self, Portal) or healed, or more of the level
        shown (Find Traps, Detect Doors/Stairs)."""
        if signature is not None:
            self.signature = signature
        if self.casting is None:
            return
        # Row by row: "Direction? -more-" above "Your spell hits the Kobold."
        text = CREATURE_ACT.sub("", " ".join(PROMPT_TEXT.sub("", row).strip() for row in obs.rows[:2])).strip()
        if text and text not in str(self.casting["messages"]):
            self.casting["messages"] = f"{self.casting['messages']} | {text}".strip(" |")
        if obs.mode != Mode.COMMAND or signature is None:
            return
        cast, self.casting = self.casting, None
        entry = self.ledger[str(cast["name"])]
        messages = str(cast["messages"])
        if any(text in messages for text in NO_EFFECT):
            entry["failed"] = int(entry["failed"]) + 1   # type: ignore[call-overload]
            return
        moved = list(obs.pos) != cast["pos"]
        healed = obs.hp > int(cast["hp"])   # type: ignore[call-overload]
        shown = self.casting_shown(cast, signature)
        evidence = messages or ("moved" if moved else "healed" if healed else shown)
        if evidence:
            entry["effect"] = int(entry["effect"]) + 1   # type: ignore[call-overload]
            entry["evidence"] = entry["evidence"] or evidence[:80]

    @staticmethod
    def casting_shown(cast: dict[str, object], signature: tuple[int, ...]) -> str:
        before = cast["signature"]
        if not before or len(before) != len(signature):   # type: ignore[arg-type]
            return ""
        grew = [kind for kind, a, b in zip(("traps", "doors", "stairs"), before, signature) if b > a]   # type: ignore[call-overload]
        return f"{' and '.join(grew)} shown" if grew else ""

    def confirmed(self, name: str) -> bool:
        return int(self.ledger.get(name, {}).get("effect", 0)) > 0   # type: ignore[call-overload]

    def unconfirmed(self, obs: Observation, names) -> list[str]:   # type: ignore[no-untyped-def]
        """Known spells among ``names`` castable now with the mana to spare
        whose effect this character has not seen, cheapest first."""
        return sorted((n for n in names if n in self.known and not self.confirmed(n) and n not in NOT_EXERCISED
                       and self.spare(obs, n)), key=lambda n: self.known[n].mana)


    def learn(self, obs: Observation) -> tuple[int, str, str]:
        """The Study list: learn the spell ``LEARN_ORDER`` ranks first, else
        the first one offered."""
        offered = {}
        for row in obs.rows[2:23]:
            match = LIST_ROW.match(row)
            if match:
                offered.setdefault(match.group(2), match.group(1))
            elif (cpm := CPM_LIST_ROW.match(row)):
                offered.setdefault(cpm.group(2).strip(), cpm.group(1))
        if not offered:
            self.study_book = None
            return KEY_ESC, "prompt", "nothing offered to learn: cancel"
        name = next((n for n in LEARN_ORDER if n in offered), next(iter(offered)))
        return ord(offered[name].upper()), "prompt", f"learn {name}"


def handles(obs: Observation) -> bool:
    return obs.mode == Mode.SPELL
