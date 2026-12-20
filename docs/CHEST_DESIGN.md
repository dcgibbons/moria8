# Chest Design

Classic Moria chest gameplay for Moria8. This document is the settled design
record for classic Moria chests (implemented and shipped across all 10 active
ports) and records the maintainer-approved product decisions that
upstream sources do not settle.

Authority: pinned VMS Moria is the default gameplay oracle; pinned Umoria is
secondary where VMS is unclear. Both oracles were traced for this design
(2026-08-13). Reviewed by three independent design reviews (correctness,
affordability, 6502 performance) on 2026-08-13; their accepted corrections
are incorporated and marked.

## Settled Maintainer Decisions

| Question | Decision | Date |
| --- | --- | --- |
| Catalog rows | Seven rows: IDs 204–209 (six real chests) plus 210 (Ruined Chest) in current 361-item catalog (originally 128–134) | 2026-08-13; renumbered Phase 4 |
| Portability | Chests are portable: pickup, inventory, drop, throw, Home, save/load | 2026-08-13 |
| Trap initialization oracle | VMS Moria `randint(depth)+4` | 2026-08-13 |
| Compressed generation depths | 2, 4, 7, 9, 11, 12 (for source levels 7, 15, 25, 35, 45, 50) | 2026-08-13 |
| Full floor table on open | Place rewards that fit; discard the rest; no reopening or rerolling | 2026-08-13 |
| Weight overflow | Small wooden/ruined 250; all others saturate at 255 (small iron is 300 upstream) | 2026-08-13 |
| Overlay strategy | Chest-only cold overlay + resident chest-at-tile pre-dispatch; Bash/Disarm do not move | 2026-08-13 (review) |
| A2 overlay divergences | A2 uses `OVL_CHEST` ID `10` (`HOME`/`STORAGE`/`TITLE` at `11/12/13`); `store_restock_overlay.s` now lives in `OVL.START` | 2026-08-14; updated v2.1.0 |
| Loot flags oracle | VMS Moria catalog flags (no small-object filtering) | 2026-08-13 (review) |
| Loot handoff | GEN-overlay fulfillment ships in v1, with explosion suppression | 2026-08-13 (review) |
| Known-item capacity | Now `ITEM_TYPE_COUNT = 361`, `ID_KNOWN_BYTES = 47` (originally `ITEM_ID_CAPACITY = 160`, 20-byte bitset) | 2026-08-13; expanded Phase 4 |

## Catalog Rows

| ID | Name | Compressed level | Source level | Weight | Cost | Dice |
|---:|---|---:|---:|---:|---:|---|
| 204 | Small Wooden Chest | 2 | 7 | 250 | 20 | 2d3 |
| 205 | Large Wooden Chest | 4 | 15 | 255 | 60 | 2d5 |
| 206 | Small Iron Chest | 7 | 25 | 255 | 100 | 2d4 |
| 207 | Large Iron Chest | 9 | 35 | 255 | 150 | 2d6 |
| 208 | Small Steel Chest | 11 | 45 | 255 | 200 | 2d4 |
| 209 | Large Steel Chest | 12 | 50 | 255 | 250 | 2d6 |
| 210 | Ruined Chest | 0 (excluded from picker) | 0 | 250 | 0 | 0d0 |

Notes:

- Costs are the VMS catalog values; `it_cost_lo` only (no high-byte costs).
- Weights: VMS uses 250/300/500/1000 in tenths; Moria8's `it_weight` is one
  byte, so chests above 250 saturate at 255 per the maintainer decision.
- Dice: VMS `damage` column; used for thrown damage. `it_dmg_packed` nibbles
  encode count 0-15 and sides 0-15, so $23/$25/$24/$26 fit directly; no
  encoding extension needed (review 2026-08-13).
- Ruined Chest exists so a bashed chest keeps a stable, portable identity.
  It never generates randomly.
- All chest rows use `ICAT_CHEST` (17) and the `&` glyph; the category lookup
  in `it_display_by_cat` gains one entry.
- Chest names are fixed-known items (no randomized identification); the
  fixed-known default for IDs 204–210 is "known".

## State Layout

All persistent chest state rides existing serialized per-instance fields.
`fi_meta` cannot carry chest state bits (`floor_item_get_flags_x` originally
masked with `$78`; under Phase 4+, `fi_meta` holds unshifted `IF_*` bits `0..3`,
`$0F`, while `fi_meta_hi` carries `ITEM_PAGE_BIT` + 6-bit ego). The selected layout needs zero new RAM and no new
save blocks:

| Field | Meaning |
| --- | --- |
| `p1` bit 0 | locked |
| `p1` bit 1 | lose-STR trap |
| `p1` bit 2 | poison trap |
| `p1` bit 3 | paralysis trap |
| `p1` bit 4 | explosion trap |
| `p1` bit 5 | summoning trap |
| `p1` bit 6 | trap found (known to the player) |
| `p1` bit 7 | opened/empty |
| `to_hit` | classic source level (7/15/25/35/45/50): lock difficulty, disarm difficulty, XP award, trap-init roll bound |
| `to_dam`, `to_ac` | zero; reserved |

- Armed = any of bits 1-5 set. Found = bit 6. `D <Dir>` on an unfound
  trapped chest reports "I don't see a trap..." per upstream.
- Trap fire sets bit 6 (upstream identifies the trap when it triggers:
  VMS `known2`, Umoria `spellItemIdentifyAndRemoveRandomInscription`).
- The four flag bits do not fit floor `fi_meta` (bits 3-6 pack the four
  `IF_*` flags); "found" therefore lives in `p1` bit 6, not in the
  instance-flags byte.
- Pickup, drop, throw, Home, floor save, inventory save all copy `p1` and
  `to_hit` today, so chest state survives every transfer with no schema
  change beyond the known-item bitset growth below.
- Upstream zeroes the per-instance cost on open. Moria8 has no per-instance
  cost field (cost is catalog-static), so this is N/A; stores reject chests
  regardless (see Blockers).

## Trap Initialization

VMS Moria (`misc.inc:1380-1417`): at generation, roll `randint(depth)+4`
where depth is the current dungeon level. VMS `randint` is 1-based and
`rng_range` is 0-based, so the Moria8 form is **`rng_range(dlvl)+5`**
(producing 5..dlvl+4):

| Roll | Outcome | p1 bits |
|---:|---|---|
| 1 | Empty, unlocked | none |
| 2 | Locked only | 0 |
| 3-4 | Lose STR + locked | 0, 1 |
| 5-6 | Poison + locked | 0, 2 |
| 7-9 | Paralysis + locked | 0, 3 |
| 10-11 | Explosion + locked | 0, 4 |
| 12-14 | Summoning + locked | 0, 5 |
| 15-17 | Lose STR + poison + paralysis + locked | 0, 1, 2, 3 |
| 18+ | Summoning + explosion + locked | 0, 4, 5 |

Rolls 1-4 never occur because the minimum roll is 5; Umoria's
`randomNumber(level+4)` (which can produce them) is explicitly not adopted
per the maintainer decision.

The trap-init write must run **after** `roll_enchantment` in the spawn flow,
because `roll_enchantment` zeroes p1/to_hit for non-equipment categories
(`core/6502/item.s:1499-1541`).

## Gameplay Rules

### Search and Find Traps

- `search_scan_adjacent_silent` gains a chest branch, gated on the tile's
  `FLAG_HAS_ITEM` bit before any floor-table scan (review: keeps the
  per-move passive-search cost at ~80 cycles instead of ~6 ms).
- An adjacent armed chest rolls the normal per-tile search chance; success
  sets p1 bit 6 and prints "You have discovered a trap on the chest!"
- Searching an already-found trapped chest reports the chest as found but emits
  no repeat message, matching the pinned VMS `moria.inc` discovery-only branch.
  Umoria's separate "The chest is trapped!" repeat is intentionally not used.
- `eff_find_traps` marks p1 bit 6 on every armed floor chest in its scan
  (upstream Find Traps reveals chest traps as well as floor traps).

### Open (`o <Dir>`)

- Resident dispatch: if the target tile's floor item is a chest, route to
  the chest overlay; otherwise the existing door path runs unchanged.
- If locked: confused players get "You are too confused to pick the lock."
  Otherwise success iff `skill - 2*source_level > rng roll`, using the
  existing effective disarm skill (`player_disarm_get_effective_chance`)
  converted with the 0-based threshold convention (see Blockers: the
  existing threshold helper is table-indexed and needs a value-based
  variant).
- Success clears bit 0 and grants `source_level` XP; failure consumes the
  turn with "You failed to pick the lock."
- Once unlocked: trigger all armed trap effects (VMS order below), clear the
  trap bits, set bit 7, then generate contents unless the chest was
  destroyed by its own explosion (upstream suppresses contents when the
  chest is deleted: VMS `if tptr > 0`, Umoria `if treasure_id != 0`).
- A chest whose trap was disarmed but whose lock is intact still requires
  lock picking.
- Re-opening an already-opened chest consumes a turn (upstream behavior).

### Disarm (`D <Dir>`)

- Resident dispatch: chest at the target tile routes to the chest overlay;
  visible floor traps keep the existing path.
- Unfound trap (bit 6 clear) but armed: "I don't see a trap..." — no turn.
- Disarmed/never-trapped chest: "The chest was not trapped." — no turn.
- Armed and found: success iff `skill - source_level` passes (value-based
  threshold helper). Success clears bits 1-5 (lock preserved), grants
  `source_level` XP.
- Ordinary failure: state unchanged.
- Bad failure (existing `disarm_roll_bad_fail` policy): fires the trap;
  surviving trap state stays armed (upstream does not clear flags after a
  bad-fail trigger), and bit 6 is set by the trigger.

### Bash (`B <Dir>`)

- Resident dispatch: chest at the target tile routes to the chest overlay;
  monsters/doors/tunnel keep the existing paths.
- 1-in-10 destroys the chest — identity becomes Ruined Chest (ID 210),
  p1/to_hit zeroed, contents never generated. This applies even to opened
  chests (upstream behavior; recorded as the selected rule).
- Otherwise, if locked, a separate 1-in-10 breaks the lock ("The lock breaks
  open!"); else "The chest holds firm." Bash never disarms a trap and never
  opens the chest.
- Upstream chest bash has no off-balance roll (that is monster-bash-only);
  no off-balance on chest bash.

### Trap effects (VMS order)

1. Lose STR: decrement STR (existing `decrement_stat` path), 1d4 damage,
   "You feel weakened!" (no sustain-STR item exists in Moria8; no immunity
   branch).
2. Poison: 1d6 damage, poison timer `+= 10 + rng(20)` (saturating add,
   Umoria stacking semantics).
3. Paralysis: `zp_eff_paralyze = 10 + rng(20)`; `PLF_FREE_ACT` suppresses.
4. Explosion: chest removed from the floor, then 5d8 damage, death cause
   "an exploding chest." (new `DEATH_*` source + Huffman string via the
   `df_death_source`/`trap_resolve_death_name` pattern). A destroyed chest
   suppresses contents (see Open).
5. Summoning: deferred to the resident handoff — three depth-appropriate
   monster spawn attempts at random adjacent free tiles (existing
   `pick_creature_type`/`monster_spawn_one` pattern), never the player's own
   tile (same invariant as `find_adjacent_empty`). Summons must not run
   from inside the chest overlay: `monster_spawn_one` reads the tier buffer
   that aliases the `$E000` window, and `tier_check_transition`/`tier_load`
   can overwrite the executing overlay. The chest overlay records a pending
   summon count; the resident trampoline performs the spawns. The spawn
   origin is staged in `chest_summon_x`/`chest_summon_y` at trigger time,
   before any trap effect: `trap_apply_damage` reuses `df_target_x` for the
   damage roll and an explosion removes the floor slot. Deferred
   summons still run when the chest exploded (VMS order), and still run when
   the explosion is lethal (death is deferred through `zp_death_source`;
   upstream runs the summons but not the loot in that case). The runner
   preserves the caller's flags so the open/disarm turn-consumed carry
   survives the deferred handoff.

### Contents

Contents are generated lazily at open time from the static VMS per-type
flags (maintainer decision: VMS oracle), never pre-generated or stored. VMS
flag decode (bits 24 = carry object, 25 = carry gold, 26 = 60% drop,
27 = 90% drop, 28 = 1d2 drops, 29 = 2d2 drops; each mixed drop is 50/50
object/gold via `summon_object` typ 3):

| Chest | VMS flags | Reward profile |
| --- | --- | --- |
| Small Wooden | $0F000000 | 60% one drop + 90% one drop; each 50/50 object/gold |
| Large Wooden | $15000000 | objects only: 60% one drop + randint(2) drops |
| Small Iron | $0F000000 | as Small Wooden |
| Large Iron | $1F000000 | 60% + 90% + randint(2) drops; each 50/50 object/gold |
| Small Steel | $0F000000 | as Small Wooden |
| Large Steel | $23000000 | 2d2 drops; each 50/50 object/gold |

Notes:

- VMS has no small-object filtering for chest contents (that is Umoria-only
  `itemBiggerThanChest` behavior); contents may be any object, including
  another chest.
- Content depth = current dungeon level (matching `pick_item_type`'s
  existing dlvl convention; upstream `dun_level`).
- Placement: bounded 10 attempts per drop, candidate tiles within a 5x5 box
  around the chest, in map bounds, walkable and unoccupied; failure discards
  that drop. The bounds check runs before any row-table or map access so
  chests on the map's edge columns/rows cannot wrap the candidate to `$ff`
  or past the map dimensions.
  Upstream additionally requires LOS from the chest and allows 21 tries;
  the LOS check is omitted because loot fulfillment runs from the GEN
  overlay where the LOS routine is not linked (accepted approximation,
  recorded here).
- Floor-table-full policy: place what fits, discard the rest, no reopening
  or rerolling (maintainer decision).
- Rewards are generated at open time from live RNG. A save before opening
  and after opening legitimately diverge in loot; only chest state is
  persisted.

## Architecture

### Overlay placement (reviewed 2026-08-13)

Chest interactions are rare (a handful per level), so chest code is cold;
Bash and Disarm are warm verbs and **do not move** (the original wholesale
move was rejected on review: it would have converted 4-200 ms cached loads
into 1-11 s disk loads per invocation and caused ITEMS<->CHEST thrash).

A small resident pre-dispatch (`floor_item_find_at` + category check, both
already resident) routes only chest-targeted Open/Bash/Disarm to the chest
overlay — the same pattern Open already uses for doors. All non-chest paths
are byte-for-byte unchanged.

| Platform | Overlay | Loading |
| --- | --- | --- |
| C64 | New `OVL_CHEST` (ID 10), window `$E000` | REU-stashed (verified headroom: 9 overlays + tiers = 42,232 B; +4,096 = 46,328 B of the 64 KB bank); cold disk fallback for non-REU machines |
| Plus/4 | New `OVL_CHEST` (ID 10), window `$E000` | Cold disk load (status quo; no REU/cache machinery) |
| C128 | New `OVL_CHEST` (ID 10), window `$E000` | Cold disk load: excluded from boot preload and the Bank 1 cache slot tables (no free slot exists); the existing cached Disarm overlay (ID 8) is untouched |
| Apple IIe | New `OVL_CHEST` (ID 10; `HOME`/`STORAGE`/`TITLE` at 11/12/13), window `$A400` | Cold MLI load, like DEATH/HELP/STORAGE |

Size budget: chest command handlers + trap effects + state helpers, est.
1.3-1.7 KB — fits the 4 KB Commodore window and the Apple window with wide
margin. `.assert` guards at every platform's overlay end.

Accepted worst-case latencies for a chest open (chest overlay + GEN overlay
fulfillment): stock 1541 C64 ~ up to 20 s; C64+REU ~ 8 ms; C128 ~ 2-3 s +
200 ms cache fetch; Apple IIe ~ 1-1.5 s + 70 ms aux fetch. Bash/Disarm on
non-chest targets are unaffected.

### Loot fulfillment handoff

Chest contents need the generation picker (`pick_item_type` overlay +
`pit_sorted` data), which lives in the GEN overlay and cannot be called from
the chest overlay (mutually exclusive windows; returning into an overwritten
overlay is fatal; C128 `overlay_load` has no skip-if-current).

Flow: the chest overlay completes all state changes and non-summon trap
effects, stores the pending profile (chest position, VMS flags byte, source
level, pending summon count, chest-destroyed flag) in resident scratch, and
returns through the resident trampoline. The trampoline then:

1. Performs deferred summon spawns (if any) — resident tier machinery.
2. If the chest was not destroyed, loads the GEN overlay and fulfills loot:
   roll drops, pick items, `roll_enchantment`, bounded placement,
   `floor_item_add`, dirty marking.
3. Clears the pending latch. Overlay-load failure clears the latch and
   discards that chest's contents (consistent with the floor-full policy).
   Death, new game, and load transitions also clear the latch.

Monster treasure drops (`docs/MONSTER_STATE_CONTRACT.md` MON-014) reuse this
handoff: kills stage the creature's flags in a resident queue
(`core/6502/monster_death.s`), and `chest_fulfill_loot` generates the chest
contents, then each staged drop, in one overlay load before the command's
`turn_post_action`. Bit 6 of the flags byte (VMS bit 30, `damroll(4d3)`
drops) is used only by monsters.

### Save format

Initially shipped as `ITEM_TYPE_COUNT = 135` / `ITEM_ID_CAPACITY = 160`
(`ID_KNOWN_BYTES = 20`) with chests at original IDs `128–134`. Under current
Phase 4+ builds (`platforms/shared/save.s`, `data/save_schema.json`, Save
Format V3 `$23`), saves unconditionally serialize `ID_KNOWN_BYTES = 47`
covering all `361` items (including renumbered chests `204–210`) and refresh
fixed-known categories via `item_refresh_fixed_known`; the legacy V1 16→20 byte
migration arm for original IDs `128–134` was retired in Save V2/V3. Invalid
IDs (`>= ITEM_TYPE_COUNT`, not `$FF`) loaded from corrupt saves are cleared to
`FI_EMPTY` (and paired page/ego bytes zeroed) during inventory/floor/store load.

## Blockers Found During Design (must fix with the catalog growth)

1. Wand/staff effect dispatch routes every ID `>= 114` (wand) / `>= 119`
   (staff) into the Phase 3 router, whose default entry is Destruction
   (`core/6502/item_actions_overlay.s:346-360, 410-425`;
   `core/6502/scroll_effects_p3.s:126-162` C128 table `$ff`->`eff_destroy_area`,
   and 188-193 non-C128 fallthrough). Fix: explicit per-ID dispatch with a
   harmless fallback. This is a live latent bug independent of chests; land
   it first as its own change.
2. Apple IIe amulet stat application selects WIS/INT by item-ID parity
   (`platforms/apple2/main.s:929-946`). **Re-scoped 2026-08-13:** not a chest
   pre-fix. Chests are `ICAT_CHEST` and can never occupy the amulet slot, and
   the only amulets are IDs 124/125, so the parity shortcut is unreachable by
   this feature. The A2 play slot is hard-full (2 B free; any explicit-compare
   guard overflows it), so the parity-to-explicit fix is deferred until a new
   amulet row is added, at which point it must land with play-slot byte
   recovery.
3. `check_store_category` (`core/6502/store_data.s:78-102`) maps categories > 8
   with `sbc #8` into an 8-byte mask table; `ICAT_CHEST` (17) reads out of
   bounds (review 2026-08-13). Add an explicit reject guard for ICAT_CHEST
   before the table indexing.
4. The fixed-known default loops in `core/6502/item_identification.s:182-195` and
   `platforms/shared/save.s:1526-1540` mark known only categories `<
   ICAT_POTION`, `ICAT_BOOK`, `ICAT_AMULET`; `ICAT_CHEST` must be added or
   chests default to unknown on new games and legacy migrations.
5. `disarm_calc_success_threshold` takes X = trap-type *index* into the
   6-entry `trap_difficulty` table, not a difficulty value (review
   2026-08-13). Chest lock/disarm formulas need difficulty = source level;
   split the helper into a value-based variant (difficulty in a register or
   scratch) and keep the indexed wrapper for floor traps. Note the value-based
   chest variant is NOT a mere value-taking copy of the floor helper: floor
   traps use Umoria's easier `total + 100 - level > randint(100)`, while VMS
   chests use the harder `(skill - N) > randint(100)` (moria.inc lock pick
   N = 2*level, disarm N = level), so the chest threshold is `skill - N - 1`,
   not `skill + 99 - N`.
6. `test_store.s` picker predicates pass with duplicates; add a
   completeness/uniqueness check over IDs 2-133 plus the ruined exclusion.
7. Wizard "ITEM 0-127" prompt strings and `run_tests.sh` static contract
   need `0-134` updates. Wizard decimal parser wraps modulo 256 for inputs
   above 255 (pre-existing; exposed by three-digit IDs).
8. Chest state in `p1`/`to_hit` must not flow into store sale pricing as
   "enchantment"; stores reject ICAT_CHEST purchases, but Home metadata
   paths must preserve `p1`.
9. Known-item bitset growth (16->20 bytes) requires the save-version arm
   above; the plan's "0 new save bytes, no migration" claim was false.
10. Explosion death cause needs a new `DEATH_*` constant and Huffman string
    plumbed through `df_death_source`/`trap_resolve_death_name`
    (`core/6502/dungeon_features.s:614-668`).

## Implementation Sequence

1. Durable records: this file; update `BACKLOG.md` chest section,
   generation contract
   ledger if picker RNG order changes, `data/save_schema.json`. (No C128 memory
   ledger row needed: the C128 disarm cache is untouched; the chest overlay
   is a new cold class.)
2. Pre-fixes (standalone, independently shippable): wand/staff explicit
   dispatch with harmless router default (done: router-level fix; per-site
   upper bounds rejected — Apple ITEMS has 3 B free); store-category
   ICAT_CHEST guard (lands with step 3's constant).
3. Catalog (2026-08 historical): `ICAT_CHEST`, original rows `128–134`
   (renumbered to `204–210` in Phase 4's 361-item catalog), glyph, names,
   costs, weights, compressed levels, dice, identification defaults; assert
   updates.
4. Save (2026-08 historical): `ITEM_ID_CAPACITY = 160`, 20-byte known bitset
   (now `ID_KNOWN_BYTES = 47` in Save V3 `$23`), version bumps, migration arm,
   invalid-ID hardening; round-trip and migration tests.
5. Picker (2026-08 historical): insert original `128–133` (now `204–209`) into
   `pit_sorted` buckets 2/4/7/9/11/12, update bounds, completeness test, ruined
   exclusion. Generation RNG draw order changes; refresh generation fixtures
   in the same change.
6. Chest overlay shell + resident pre-dispatch: `OVL_CHEST` on all four
   platforms, chest-at-tile routing for Open/Bash/Disarm, stub handlers.
   Machinery verified by existing bash/disarm/open suites before any chest
   gameplay lands.
7. Chest spawn initialization (trap roll) after `roll_enchantment`;
   fixed-known description.
8. Search/Find Traps reveal (FLAG_HAS_ITEM-gated).
9. Open: lock pick, XP, trap-on-open, opened state, explosion suppression.
10. Disarm chest branch (value-based threshold helper).
11. Bash chest branch, ruin to ID 210.
12. Trap effects in VMS order, including explosion removal, death cause,
    found-on-fire; summon count staged in the pending latch.
13. Loot fulfillment handoff through the GEN overlay + deferred summons;
    latch lifecycle (overlay failure, death, new game, load).
14. (Optional, deferrable) Look/inspection chest state suffixes
    (locked/trapped/disarmed/empty).

## Implementation Status

All steps 1–14 are implemented and shipped across all 10 active ports (`6` cartridges). Under Phase 4's `361`-item VMS `'ITM2'` catalog (`ITEM_TYPE_COUNT = 361`, `ID_KNOWN_BYTES = 47`), the seven chest rows occupy IDs **`204–210`** (`204` Small Wooden Chest .. `209` Large Steel Chest, `210` Ruined Chest). The `p1` bit layout (`$01–$80`) documented in **State Layout** above remains live in `core/6502/item_defs.s`.

## Verification Plan

Budget note (review 2026-08-13): gameplay logic is proven in the fast C64
unit harness; slow serial platform suites run once per architectural step
and once at the end, not per gameplay step.

- Catalog/table size asserts and picker completeness (C64 unit).
- Save: current-format round trip with chests in floor/inventory/Home;
  16-byte legacy bitset migration defaults; invalid-ID rejection.
- Spawn: deterministic RNG fixtures for each trap-roll band; excluded at
  town; ruined never generated.
- Search reveal found/unfound/already-found; Find Traps marks found.
- Open: locked success/fail/confused, XP award, trap-on-open, opened state,
  re-open turn cost, explosion suppresses loot, floor-full truncation.
- Disarm: unfound rejection, success (lock preserved), ordinary fail, bad
  fail triggers trap and sets found, no-turn cases.
- Bash: destroy-to-ruined (identity swap, state zeroed, including opened
  chests), lock break, holds firm, trap still armed after bash, no
  off-balance.
- Traps: each effect, multi-effect VMS order, explosion removal before
  damage, lethal explosion still summons but does not loot, death-cause
  string.
- Loot: VMS profile decode per type, drop counts, placement bounds,
  floor-full policy, pending-latch clearing on overlay failure/death/load.
- Portability: pickup/drop/throw/Home/save round trip preserves p1/to_hit.
- High-ID safety: IDs 204/210 through wizard grant, render, look, pickup,
  save on every platform.

Gates: `make build`, `make test64`, `make testplus4`, `make test128`
(overlay tables change), `make testapple2`, full `make test`, `make disk`.
Interactive verification: generate, search, disarm, bash, open, loot, carry,
save, reload a chest.
