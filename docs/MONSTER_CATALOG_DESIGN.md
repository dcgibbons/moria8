# Monster Catalog Design: the Whole Catalog, Picked as VMS Picks

Status: **Phase 5 full parity shipped** across all **10 active ports
and 6 cartridges** (C64, C128, Plus/4, VIC-20 UltiMem/+3dcr, Apple IIe,
Commander X16, Atari 8-bit, BBC Master 128, CP/M 2.2 Z80, CP/M 2.2 Intel 8080) (`29` SoA fields, **`279 / 279` playable species** with `0`
degraded and `0` omitted, `cat_undead[35]`, all `4` attack slots, `19` `ADESC_*`
verbs, `24` `ATK_*` effects, `5` `MSF2_*` spells, `CD_*` vulnerabilities/immunities,
`CD_INVISIBLE`, `CM2_PHASE`/`CM2_EATS_OTHER`/`CM2_PICKS_UP`, and `15`-field `/`
recall). It replaces the depth-tier monster model. Historical milestone records
remain below; see **Phase 5 Completion (2026-11-16)** at the end for the final
implemented layout.

## Why

Moria8 loads monsters in four depth tiers (DL1-8, 5-15, 11-25, 20-100), each a
fixed roster of its own band, and picks uniformly among the loaded roster's
creatures at or below the depth. That was an early memory-model choice made
before any playtesting. It makes each tier change a step up in difficulty:
when a tier loads, every low-level creature drops out of the pool, and those
are most of what VMS players meet. Descending into DL16 the average creature
is level 13.4 (VMS: 7.6); into DL30 it is 25.2 (VMS: 12.5), with 32% casters
(VMS: 20%). Experience per kill runs 10-15 times VMS's deep down. The AI
playtest dies about eight times as often per step from DL16 on, at every
character level. Moria8 also has 150 of the 279 creatures, two attacks each,
and no VMS win-creature placement.

The fix is not better tiers. It is to stop loading monsters by depth band.

## Principles

1. **VMS semantics by construction.** The pick, the out-of-depth pick, win
   creatures and summons follow VMS Moria 4.8 exactly, because the data and
   the algorithm are VMS's, not an approximation tuned to match it.
2. **The whole catalog, at full fidelity.** All 279 creatures, all four
   attacks, the full movement, defence and spell words. Generated from the
   VMS source (Umoria 5.7.15 as the cross-check), never hand-maintained.
3. **Load what a level holds, not what a depth band might hold.** A level has
   at most `MAX_MONSTERS` (`32` on `80x48` ports; `48` on `198x66` ports, `MON-046`) monsters, so at most `CAT_SLOTS = 32` dungeon species (+ `8` town slots) need to be resident.
4. **One design for every port**, with the storage path behind the HAL.

## The VMS rules to reproduce

| Rule | VMS Moria 4.8 | Value |
| --- | --- | --- |
| Catalog order | `c_list` sorted by level. `init_m_level` (`misc.inc` 184-201) counts creatures per level, then makes levels 1-40 cumulative from level 2, so `m_level[0]` is the town count and `m_level[L]` counts levels 1 to L, town excluded | 279 creatures (`max_creatures`) |
| Normal pick | `randint(m_level[dun_level]) + m_level[0]`: uniform over creatures of level 1 to the depth (`misc.inc` 593-605) | |
| Depth cap | Deeper than `max_mons_level`, pick as at that level | 40 |
| Out-of-depth | 1 in `mon_nasty`: target level `dun_level + abs(randnor(0,4)) + 1` (capped at 40), then `randint(count at that level) + m_level[T-1]` (`misc.inc` 597-602). The `+ m_level[0]` is missing, so for targets of 2 and up the pick lands 8 entries (the town count) early, usually on a creature a level or two shallower. **Replicated exactly** (maintainer, 2026-11-02). Umoria fixes it (`monster_manager.cpp` 129-159) | 50 |
| Win creatures | The last `win_mon_tot` creatures never come from the normal pick (`init_m_level` stops before them). From `win_mon_appear`, every new level gets one unless the player has already won (`total_winner`), placed beyond `max_sight` of the player, chosen by `randint(2)` (`place_win_monster`, `misc.inc` 540-570; `generate.inc` 867) | 2 (Evil Iggy, the Balrog); DL50 |
| Level population | `randint(8) + min_malloc_level + alloc_level`, `alloc_level = dun_level / 3` clamped to 2-10 (`generate.inc` 854-861): 17-32 on a 198x66 map | 14 |
| New monsters | 1 in `max_malloc_chance` each turn, awake, placed beyond `max_sight` (`moria.inc` ~3635) | 160 |
| Summons | Picked at `dun_level + mon$summon_adj` (`misc.inc` 620). Vault monsters are summoned this way, asleep (`generate.inc` 181-188) | 2 |
| Summon undead | Scans `c_list` from a random start for an undead creature (`cdefense` `0x0008`), up to 20 entries, at any level (`misc.inc` ~650-690) | |
| Polymorph | A new creature uniform over levels 1-40, whatever the depth (`spells.inc` 1136, 1414) | |
| Breeders | A clone is the parent's species (`moria.inc` 2236-2244) | |
| Town | `randint(m_level[0])` (`misc.inc` 594); 4 creatures by day, 8 by night (`constants.inc` 116-117; `generate.inc` 950, 960) | |

**Population on Moria8's maps** (maintainer, 2026-11-02). Moria8 today places
`2 + rng(4) + dlvl / 3` monsters, capped at 14 (`core/6502/monster.s`
`monster_spawn_level`), on every port: half VMS's count or less on the
198x66 maps (C128, Apple IIe, BBC Master, CX16), and denser than VMS deep
down on the 80x48 maps (C64, Plus/4, Atari 8-bit). The catalog uses VMS's
count scaled by map area (`cols x rows / 13,068`): VMS's own numbers on the
198x66 maps, 5-9 on 80x48. `MAX_MONSTERS` is `32` (cap `26`, `6` reserve) on compact `80x48` ports and
**`48`** (cap `42`, `6` reserve, Save V3 `$23`, `MON-046`) on `198x66` ports
(C128, Apple IIe, CX16, BBC Master 128, CP/M Z80, CP/M Intel 8080).

Moria8 calls the pick from `core/6502/chest_summons.s`, `core/6502/special_rooms.s`
(pits and nests, which VMS does not have), `core/6502/player_magic_execute_overlay.s`
and `core/6502/monster_magic.s`; each moves to the index.

## Architecture

### Layer 1: the level index (resident, about 100 bytes)

The catalog is stored in VMS order, sorted by level, so a creature's catalog
id (0-278) is its position. The index is the per-level counts, levels 0-40
(41 bytes; at most 15 creatures share a level), or their running totals (82
bytes, two bytes each) to save the summing.

A pick is the VMS pick: the running total at `min(depth, 40)` excluding the
win creatures, a 16-bit roll below it, and the id. The out-of-depth, summon,
polymorph and win-creature rules are a few lines each over the same index.
Moria8 has no 16-bit `rng_range` yet (totals reach 277). Summon undead needs
the creatures' undead flag without fetching records: a resident undead bitmap
(35 bytes) beside the availability one.

### Availability: every creature has its place

Every creature keeps its catalog position, so ids, saves, recall, the attack
table and the name block never shift. Which creatures spawn (maintainer,
2026-11-02):

- A creature **plays** unless most of its abilities are not implemented yet.
  Its abilities are what it does itself: each attack type, each spell, its way
  of moving and each other movement behaviour (invisible, passing walls,
  picking up objects, eating weaker creatures). Its reactions to the player's
  elemental and sleep attacks are a player-side feature and do not count.
- A creature that plays has its missing abilities **degraded** (as today's
  roster does), and every missing ability is high-priority backlog work
  (`docs/BACKLOG.md`, "High priority: the monster abilities Moria8 lacks").
- A creature with most abilities missing is **asked about** if it is in
  today's roster, and **left out** if it is not, until its abilities land.

`tools/build_catalog.py` applies the rule and reports each group
(`catalog.json`). On the VMS catalog (2026-11-02):

| Creature levels | Plays |
| --- | --- |
| 0 (town) | 8 of 8 |
| 1-5 | 63 of 65 |
| 6-10 | 40 of 40 |
| 11-20 | 61 of 65 |
| 21-30 | 48 of 49 |
| 31-40 | 47 of 50 |
| 41-100 | 2 of 2 (Evil Iggy, the Balrog) |
| **All (2026-11-08 milestone)** | **269 of 279** (113 with degraded abilities; superseded in Phase 5 below) |
| **All (2026-11-16 Phase 5)** | **279 of 279 (`100%` playable, `0` degraded, `0` omitted across all 10 active ports + 6 cartridges)** |

> **Phase 5 Update (2026-11-16):** Every previously omitted or degraded creature
> listed in the historical 2026-11-02 note below now plays at full VMS Moria 4.8
> fidelity across all 10 active ports and 6 cartridges (`cat_available` has all 279 bits
> set; see **Phase 5 Completion** at the end of this document).

Kept, degraded (in today's game with most abilities missing; maintainer,
2026-11-02: "keep all"): Blubbering Icky-Thing, Poltergeist, Radiation Eye,
Bloodshot Eye, Lost Soul, Disenchanter Mold, Giant White Dragon Fly,
Quylthulg, Banshee, Ghost, Lich, King Lich, Emperor Lich, Evil Iggy and the
Balrog (`KEPT` in the generator; a creature added to the roster later is
asked about). Left out (not in today's game): Green Glutton Ghost,
Disenchanter Eye, Grape Jelly, Moaning Spirit, White and Blue Dragon Bats,
Grey Ooze, Disenchanter Ooze, Giant Black Dragon Fly, Giant White and Red Ant
Lions, Crystal Ooze and the Rotting Quylthulg.

The index carries a resident availability bitmap (279 bits, 35 bytes) and
counts only playable creatures per level. A pick rolls among them at or below
the depth and walks the bitmap to the chosen id. Win creatures are placed
only when playable.

### Layer 2: the catalog (far memory or disk, about 11.8 KB)

One fixed-length record per creature, in catalog order:

The field widths come from the VMS data (`tools/build_catalog.py` asserts
them): VMS writes the largest creatures with many small dice (the Balrog is
375d8, Evil Iggy 300d8), and its sleep values reach 25,000.

| Field | Bytes | Today |
| --- | --- | --- |
| Glyph, colour, level | 3 | same |
| Hit dice: number (2), sides (1); armour class (1) | 4 | 3 |
| Sleep (2), awareness radius (1), speed (1) | 4 | 3 |
| Experience | 2 | same |
| Movement and behaviour flags (VMS `cmove`, all 32 bits) | 4 | 1 (`cr_mflags`) |
| Spell frequency and spell flags (VMS `spells`, all 32 bits) | 4 | 2 |
| Defence flags (VMS `cdefense`, all 16 bits) | 2 | partly in `cr_mflags` and `cr_speed` |
| Attacks: four indices into the shared attack table | 4 | two attacks inline (6) |
| Name: offset into the name block | 2 | name pointers |
| **Record** | **29** | 22 |

Shared with the records: the attack table (215 distinct VMS attacks, each
type, verb, dice and sides: 864 bytes with the empty entry 0) and the name
block, Huffman-coded with the game's coder under its own tree (2,707 bytes
plus a 110-byte tree).

Total: **11,772 bytes** (8,091 of records, 864 of attacks, 2,817 of names),
against about 6.9 KB of tier data today (185 rows, many duplicated across
tiers). The resident index is 76 bytes (41 level counts, a 35-byte bitmap).

`tools/build_catalog.py` reads VMS's `c_list` (`values.inc`) through
`VMS_SRC` and, given `UMORIA_SRC`, cross-checks Umoria: the same 279
creatures in the same order, with 553 field differences (mostly flag bits,
awareness radii and a few names). Moria8's current monster data came from
Umoria, so taking VMS as the source of truth changes data, not only labels.

### Layer 3: the level's species table (resident)

The resident `cr_*` arrays become a table of the species on the current
level: one slot per species, 32 dungeon slots plus the town creatures, each
holding the decoded record (the fields the game reads during play, about 24
bytes) and its catalog id. Names go to today's 1 KB name pool. Live monsters
point at species slots (`MX_TYPE` stays one byte).

Resident memory does not go down. Today's 23 SoA arrays of 65 slots are 1,495
bytes. Combat reads each attack's type, dice and sides on every blow, so a
species slot holds its four attacks (12 bytes) or the 864-byte attack table
stays resident: about 34 bytes a slot, 40 slots about 1.36 KB, roughly even
with today. Recall grows from 260 bytes (65 slots x 4) to 1,116 (279 x 4),
more with VMS's 19 spell bits (today's `recall_spells` has 8). On the banked
ports recall moves to far memory with the catalog; on the disk ports, which
have 101-158 bytes of resident headroom, it has to move to disk or shrink.

### Level generation

1. Roll every initial monster's species from the index (the area-scaled
   count, at most 26), plus the win creature from DL50.
2. Deduplicate the ids, sort them by catalog order, and fetch each record
   (and its name) into a species slot: one pass over the catalog in id order.
   Deep on a 198x66 map that is about 25 fetches, nearly all distinct species.
3. Place the monsters as today.

### During play

A new monster (1 in 160 turns), a summon or a polymorph rolls an id from the
index; a breeder's clone takes its parent's slot. A species already loaded
is used directly; a new one is fetched into a free slot. A slot frees when no
live monster uses it (a scan of the 32 monster records, or a use count).
Live species never exceed live monsters, so a free slot always exists. Deep,
nearly every new monster or summon is a new species: on the disk ports a
fetch in the middle of play.

## Storage and fetch, per port

Survey (2026-11-02; resident headroom from each port's `program_end`
against its limit):

| Port | Tier storage today | Catalog home | Record fetch | Resident headroom | Verdict |
| --- | --- | --- | --- | --- | --- |
| CX16 | Banks 5-8, one tier each | Two banks (22-23, later 5-6) | Bank select, instant | 417 B | Banked: feasible |
| Atari 130XE | Extended banks, 4 x 4 KB slots, preloaded | Banks 2-3 (8 KB contiguous each); records must not straddle a `PORTB` bank edge | Existing `xe_cache_fetch`, instant | 143 B (`Default`), 194 B (high resident) | Banked: feasible |
| C128 | All four tiers in Bank 1 (`$7A60-$9567`, 6,920 B, 47 spare) | Needs about 4.9 KB more; Bank 1's slack is about 0.9 KB, scattered | Bank 1 copy through the MMU thunks, instant | 464 B (`Default`), 43 B (resident world) | Re-plan: give up an overlay cache slot, or keep names on disk |
| Apple IIe | ProDOS on demand into `$A400-$BAFF` | Aux overlay cache (`$5A00-$BFFF`) has 354 B free: evict about two overlays to disk | Aux copy; or ProDOS, which needs `SET_MARK` (not implemented) | 369 B | Re-plan, or disk records |
| BBC Master | DFS on demand into the `$A800` window | About 2.9 KB of scattered sideways slack: not enough | DFS, which needs pointer reads (`OSGBPB` 3 or `OSARGS`; only sequential `OSGBPB` 4 is used) | 265 B (unverified) | Disk records |
| C64 | Disk or the REU into the `$E000` window | The REU when present; otherwise disk | `KERNAL_LOAD` only: relative-file reads are new code | 158 B | Disk records (and an REU path) |
| Plus/4 | Disk into the `$E000` window | Disk | `KERNAL_LOAD` only: relative-file reads are new code | 101 B | Disk records |
| Atari 800XL | Disk into the `$E000` window | Disk | A custom SIOV sector loader with no CIO, so no `NOTE`/`POINT`: walk the sector chain or use a build-time sector table | 143 B | Disk records |

**CX16 survey (2026-11-02).** Banks 0-21 are assigned (map, aux data,
Huffman corpus, tiers in banks 5-8, overlays in 9-20, title art in 21); the
machine has at least 64, so 42 or more are free. The catalog takes two banks:
22-23 while the tiers still exist, then 5-6 when they go (freeing 7-8). The
unified resident image ends at `$995E` against the `$9B00` name pool: 418
bytes free for the 76-byte index and the fetch code, and the species table
nets a saving. A record fetch is a bank select (`$00`) and a 29-byte copy;
names decode from the catalog bank into the existing name pool
(`$9B00-$9EFF`), with the game's Huffman decoder given the names' tree, data
and bank (it already reads its corpus from bank 4). Verdict: fits, no memory
re-plan, instant fetches.

**Disk fetches are by record, not by file**, and no port has record-level
reads today: every disk path above needs new seek code. A deep level is
about 25 record reads; how long that takes on a stock 1541 is unmeasured and
is the first task before any disk port. The resident species table, index and
recall growth must also fit 101-158 bytes of headroom on the disk ports, which
likely means compressing resident data or moving recall out.

The Huffman-coded name block follows the records' path: far memory where the
records live there, otherwise each species' name is read with its record and
decoded into the name pool.

## Saves and recall

- **Monsters in a save** store their catalog id (0-278: two bytes, or one
  byte plus a high bit), not a tier slot. The monster table is saved as a
  raw block today, so every stream writer and reader (and the banked
  variants) transforms slot to id. Loading rebuilds the species table by
  fetching the saved ids, whether or not a species is currently playable. The
  save version rises on every port.
- **No upgrade path for old saves** (maintainer, 2026-11-02). The catalog
  release raises the save version on every port and makes it
  `OLDEST_SAVE_VERSION`, so an older save gets the existing "Unsupported
  save." refusal (`save_version_supported`, `platforms/shared/save.s`). The
  legacy loaders (32-slot floor items, the older known-item bitsets, 30- and
  31-slot inventories) and their tests then compile out, as the Atari port
  already does. A tier-format save could not be mapped reliably anyway: the
  active tier is not saved and the tiers overlap.
- **Recall** (per-creature kills and deaths, and what the player has seen)
  becomes per catalog id: 279 entries a statistic. It lives with the catalog
  where far memory holds it, and is saved; on disk-only ports it is the main
  new resident or save-file cost.

## What goes away

`core/6502/tier_manager.s`, the four tier files and their loaders, tier
transitions on stairs, Word of Recall and level jumps, the tier name-pool
handoff, `CREATURE_BALROG` as the last tier-4 row, the tier hysteresis (the
same depth harder going down than coming up), and the hand-kept tier
membership in `tools/parse_creatures.py`.

## What changes for players

- Every depth has the VMS creature mix: the tier steps at DL9, DL16 and DL26
  disappear.
- All 279 creatures appear, with all their attacks.
- Experience per kill falls to VMS levels deep down, against a much less
  dangerous pool.
- The Balrog and Evil Iggy appear from DL50, one per level, as in VMS (today
  the Balrog is a 1-in-57 normal pick from DL100).
- About twice today's monsters on the 198x66 maps (VMS's count); on 80x48,
  more shallow and fewer deep.

## Costs and risks

- **Degraded and left-out creatures.** 130 creatures play with degraded
  abilities and 13 are left out until their abilities land (Availability).
- **Random sequences change.** Availability and the new pick shift every
  fixed-seed game, so playtest baselines restart with the catalog.
- **An empty level.** An out-of-depth target level can have no playable
  creature; the pick then falls back to the nearest shallower level that has
  one.
- **Disk-only ports:** new seek code everywhere, unmeasured load times, and
  101-158 bytes of resident headroom.
- **C128 and Apple IIe** need a memory re-plan for the catalog.
- **Scope.** Level generation, spawning, summons, saves, recall, the
  generator, every port's storage HAL and memory contract. A project in
  milestones, not one change.

## Plan

1. **Survey:** catalog homes and resident headroom per port are done
   (2026-11-02, Storage and fetch); the time of a 25-record fetch on each
   disk path, on true drive emulation, is still to measure.
2. **Generator:** `tools/build_catalog.py` (2026-11-02) builds the records,
   attack table, Huffman name block, level index and availability bitmap
   from VMS and reports the Umoria differences; still to add are the undead
   bitmap and the per-port packaging.
3. **Prototype on CX16 first** (maintainer, 2026-11-02: the fastest port to
   test; banked, fast, roomy): the index, the species table,
   level generation and spawning; AI playtest comparison against the current
   build (character level reached, deaths by depth).
4. **Saves and recall** on the new ids.
5. **Ports**, banked ones first (C128, Atari 130XE, Apple IIe), then the disk
   paths (C64, Plus/4, Atari 800XL, BBC Master).
6. **Abilities:** the unsupported attacks and spells, or their documented
   degradations.

## Phase 5 Completion: 29 SoA Fields, 279/279 Playable Species, & Extended Catalog (2026-11-16)

Phase 5 completes Principle 2 across all **10 shipping ports and 6 native
cartridges** (`279 / 279` playable creatures,
`0` degraded, `0` omitted):

1. **29 Resident SoA Fields (`40` Species Slots: `32` Dungeon + `8` Town; `32`/`48` Live Monsters):**
   In addition to the 21 core catalog SoA fields (`cr_display`..`cr_treasure`)
   plus `cr_name_lo/hi`, `core/6502/monster.s` adds **8 Phase 5 extended SoA arrays**
   (`CATALOG_EXT_FIELDS = 8`, `+320 B` resident):
   - `cr_atk2_type`, `cr_atk2_dice`, `cr_atk2_sides` (attack slot 2, with 5-bit `ADESC_*` verb packed across `sides[7:4]:type[7]`)
   - `cr_atk3_type`, `cr_atk3_dice`, `cr_atk3_sides` (attack slot 3)
   - `cr_spell_flags2`: `MSF2_BLINK ($01)`, `MSF2_TELE_SELF ($02)`, `MSF2_SUMMON_UNDEAD ($04)`, `MSF2_SLOW ($08)`, `MSF2_DRAIN_MANA ($10)`, `CM2_PHASE ($20)`, `CM2_EATS_OTHER ($40)`, `CM2_PICKS_UP ($80)`
   - `cr_cdefense`: `CD_FROST ($01)`, `CD_FIRE ($02)`, `CD_POISON ($04)`, `CD_ACID ($08)`, `CD_LIGHT ($10)`, `CD_STONE ($20)`, `CD_NO_SLEEP ($40)`, `CD_INVISIBLE ($80)`
2. **Extended Catalog Index (`catalog_index.s`, `152 B`):**
   Adds `cat_undead[35]` (`279`-bit undead bitmap immediately following
   `cat_level_playable[41]`, asserted in `core/6502/monster_catalog.s`) so
   `monster_cast_summon_undead` (`MSF2_SUMMON_UNDEAD`) selects any undead species
   across `0..278` without fetching non-matching catalog records. `cat_available`
   marks **all `279 / 279` species playable**.
3. **Per-Port Extended Catalog Storage (`catalog_fetch_ext -> cat_ext_record[8]`):**
   - **C64 and Plus/4:** `MONSTER.CAT1-4` stays `49 B/record` (`56` sectors), paired
     with **`MONSTER.EXT`** (`9` CBM DOS sectors, `31 × 8 B` records/sector +
     `2 B` header; `cat_ext_sector_track/number[9]` appended to `MONSTER.IDX`),
     preloaded to REU Bank 1 `$2000` when REU is present on C64, streamed via
     `U1` sector read on 1541, and read from `CART_ASSET_CATALOG_EXT` (`2,232 B`)
     on C64 EasyFlash and Plus/4 256 KB `.crt`.
   - **C128:** `128.cex` (`2,232 B` = `279 × 8 B`) preloaded at boot into Bank 1
     `$D000-$D8B7` (`128.CEX` on disk / `CART_ASSET_CEX` on MD128 `.crt`) and
     read via `< $4000` `SEI` + `$7F` (`mmu_common_b1_noio_read_ptr0`, `C128M-014`).
   - **Apple IIe:** PackBits `A2.CATEXT.PB` (`1,228 -> 2,232 B` in `MORIA8.PAK`)
     unpacked at cold boot by `TitleOverlay:a2_boot_preload_aux_lc` into **Aux LC
     Bank 2 `$D000-$D8B7`** and read via `SEI`, ZP-free `a2_aux_lc_bounce_xfer`.
   - **Commander X16:** `MONSTER.CAT` (`21` core fields + `catalog_index.s`) in
     **HiRAM Bank 23** (`5,976 B`) + **`MONSTER.EXT`** (`2,232 B`) in **HiRAM
     Bank 5** (`CX16_BANK_CATALOG_EXT`, `$A000-$A8B7`), preloaded on `.zip` & `.crt`.
   - **Atari 8-bit:** Widens `MONSTER.CAT` in place from `49 B` to **`57 B/record`**
     (`49 B` base + `8 B` Phase 5 ext, still `2` records per `125 B` DOS 2.5
     sector = **`140` `.atr` sectors**), preloaded into 130XE Slots `10..13, 15`
     and stored as `279 × 57 = 15,903 B` in `CART_ASSET_CATALOG` on `.car`.
   - **BBC Master 128:** **`MONEXT`** (`2,232 B` = `9` DFS sectors) streamed
     `8 B/species` on demand via `< $3000` `OSGBPB A=$03` (`catalog_fetch_ext` in
     `platforms/bbcmaster/memory_bank.s`).
   - **VIC-20 (UltiMem 8 MB & Penultimate+3dcr 280K):** `MONSTER.CAT` (UltiMem
     Bank `22`) and `MONSTER.EXT` (UltiMem Bank `19` `$B000+`); Penultimate+3dcr
     packs the equivalent catalog banks into its `$9806` `8×35 KB` (`280 KB`)
     banked RAM set.
   - **CP/M 2.2 (Z80 & Intel 8080):** `MONSTER.CAT` (`17,920 B`, `2×57 B` per
     128 B record, containing all 29 fields) streamed via `BDOS 33` from the
     `'M8CP'` container `MORIA8.DAT`.
4. **Full `/` Monster Recall (`core/6502/ui_recall.s`, `15` Displayed Fields):**
   `catalog_recall_match_and_fill` snapshots both the 15 base fields and the 8
   extended fields (`recall_view_atk2_*`, `recall_view_atk3_*`,
   `recall_view_spell_flags2`, `recall_view_cdefense`) plus `recall[279]` counters
   into resident `recall_view_*`, and `ui_recall_display` renders glyph, color,
   name, `LV`, `AC`, `HP`, up to `4` typed/dice attacks (`HIT`, `STR`..`CHG`),
   `Spl`, `Hurt` (`FIR CLD ACD PSN LIT STN`), `Traits` (`INVIS PHASE NO-SLP UNDEAD EVIL`),
   and `K`/`D` counts across all 10 ports + 6 cartridges.
