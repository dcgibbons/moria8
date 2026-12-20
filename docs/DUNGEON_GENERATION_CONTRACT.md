# Dungeon Generation Contract

Load this document for generation stages, room/tunnel/door/stair/streamer
topology, generation RNG, connectivity, or generation performance. Rendering a
finished map does not require this contract.

## Authority And Goal

- Shared 6502 production implementation: `core/6502/dungeon_gen.s`
- Dimensions and room-table capacity (6502): `core/6502/dungeon_data.s` through HAL layout
- Parallel Z80 production implementation (CP/M 2.2): `platforms/z80/cpm/ovl_gen.asm`
  (reusing `cpm_char_shadow` `0x8E00–0x957F` as scan scratch and calling `screen_clear_hw`
  before gameplay return; see `docs/CPM_MEMORY_CONTRACT.md` §2.3)
- Parallel Intel 8080 production implementation (CP/M 2.2): `platforms/8080/cpm/ovl_gen.asm`
  (see `docs/CPM8080_MEMORY_CONTRACT.md`)
- Default upstream oracle: pinned VMS Moria dungeon generation sources
- Secondary oracle: pinned Umoria generation sources when VMS is unclear or
  divergent

The 6502 algorithm is shared across C64, C128, Plus/4, VIC-20, Apple IIe, CX16, Atari
8-bit, and BBC Master 128, while CP/M 2.2 (Z80 & Intel 8080) implement the same stages and
constants in `platforms/{z80,8080}/cpm/ovl_gen.asm`. Platform conditionals may select
dimensions and capacity constants (`80×48` `MAX_ROOMS=8` vs `198×66` `MAX_ROOMS=21`).
A platform-specific generation stage requires a documented hardware constraint and
explicit design approval.

## Production Pipeline

`dungeon_generate` currently owns this exact stage order:

1. reset traps and `blank_cave`
2. `place_rooms`
3. `shuffle_rooms`
4. `connect_rooms`
5. `fill_cave_granite`
6. `place_streamers`
7. `place_junction_doors`
8. assign special room and seal vault entrance
9. `place_stairs_dungeon`
10. place traps and secrets
11. `darken_rooms`
12. `position_player_dungeon`

Changing stage order is a behavioral change even when each individual stage is
unchanged. Generation scratch flags are not persistent terrain semantics and
must be consumed before the stage that repurposes them.

## Observed Production Snapshot

This table is a descriptive snapshot of `core/6502/dungeon_gen.s`, checked
2026-07-18. It is implementation evidence, not semantic authority. Determine
intended behavior from accepted ledger decisions and the pinned upstream oracle
before preserving or changing an observed formula. A deliberate change to a
settled Moria8 rule or resolution of an open choice requires a ledger update.

| Property | Observed production behavior |
| --- | --- |
| Room selection | Always perform 32 random slot rolls; each slot is accepted at most once and no more are accepted after platform `MAX_ROOMS`, preserving all 32 RNG draws |
| Room size | Upstream independent extents: width `3..23` from `rng(11)+1 + rng(11)+1 + 1`; height `3..8` from `rng(4)+1 + rng(3)+1 + 1` |
| Room spacing | Derived slot centers; `ROOM_GAP` and `ROOM_EDGE_PAD` are not used by `place_rooms` |
| Room retries | No per-room retry loop or retry-policy constant |
| Room capacity | 198×66 ports `MAX_ROOMS=21`; 80×48 ports (C64, Plus/4, VIC-20, Atari 8-bit) `MAX_ROOMS=8` |
| Panel model | Shared 66x22 upstream-style panels and derived half-panel slots |
| Tunnel tuning | A current valid direction is retained for rolls `<70`; on the remaining rolls, only `4` of `36` outcomes choose a random cardinal direction and the rest choose a direction toward the target. Unlike both pinned upstreams, the first tunnel step selects a correct direction without first consuming the per-step `rng(100)` draw. |
| Doors | Room-wall penetration candidates are resolved during tunnel materialization; their adjacent temporary wall guards persist until `fill_cave_granite`; later junction candidates are resolved by `place_junction_doors`; both require a straight two-sided passage through opposing wall jambs; a room-wall door also needs both cells across the wall open, else the penetration becomes floor (DGN-017). Room-wall doors use the exact VMS `randint(100) < 25` probability (`24` successful values). |
| Stairs | One tracked up and two tracked down coordinates, then untracked stairs, each in the next room after the tracked three's (rooms 3, 4, 5; room 0 on once they run out): one down, a second down on `rng_range(2)=1`, one up on `rng_range(2)=1` (1..2 up, 3..4 down in all, unless an untracked stair's site is not floor and it is skipped); thresholds 3..0 each get 20 attempts (80 total), then an unvalidated random floor fallback, which an untracked stair skips unless it is floor |
| Streamers | Placed after granite and before doors; density constant `5` |

Settled topology invariants:

- all passable room interiors belong to the player's legal movement component
  after generation
- each tunnel is carved one tile wide (cardinal steps); separate tunnels may
  run side by side, as upstream's do (DGN-017)
- a door cannot be bypassed by an adjacent open route serving the same boundary
- doors do not terminate in inaccessible rock or replace arbitrary interiors
- rooms remain in bounds and retain wall/interior metadata
- every retry loop has a statically identifiable finite bound or monotonic
  progress measure, plus an adversarial-RNG test when changed

Provenance: connectivity and room/tunnel/door topology derive from pinned VMS
Moria `source/include/generate.inc` (`build_room`, tunnel construction, room-wall
door placement, and junction-door placement) and are retained as explicit
Moria8 correctness requirements by DGN-008. The one-tile rule describes each
tunnel's cardinal carving, not the gap between tunnels: upstream digs through
open rock without checking for a neighboring corridor (DGN-017).

Legal, unique, reachable fallback stairs are desired but not yet a settled or
enforced invariant because the current final fallback is unchecked (DGN-006).
Do not invent its policy during an unrelated repair.

## RNG And Statistical Acceptance

Use the project RNG. Preserve draw order unless a deliberate statistical change
is recorded. Every changed random range must document inclusive/exclusive bounds
and the reduction method.

The desired comprehensive generation gate would include:

- a fixed seed corpus shared by all platforms
- permanent regression seeds for every discovered topology failure
- aggregate predicates for room count/position, connectivity, corridor width,
  door validity, stair policy, and streamer distribution
- first-failing seed and stage in failure output
- a bounded randomized soak beyond the fixed corpus

Most of that gate is not implemented and is not a prerequisite for an ordinary
repair under a settled invariant. Require focused production evidence and state
the residual gap. A change that directly selects statistical tolerances,
generation distributions, or performance policy must first establish the
relevant corpus, aggregate validator, or budget in a dedicated design and
infrastructure change.

## Decision Ledger

Accepted rows dated 2026-07-09 record explicit maintainer decisions from the
work16 dungeon-generation design review; this ledger is their durable record.

| ID | Status | Owner/date | Scope and selected rule | Evidence/enforcement | Supersedes |
| --- | --- | --- | --- | --- | --- |
| DGN-001 | Accepted | Project maintainer, 2026-07-09 | One shared generation algorithm; platforms vary only through named capacity/layout constants unless hardware forces otherwise | maintainer design decision; structural enforcement `NOT IMPLEMENTED` | earlier divergent C128 paths |
| DGN-002 | Superseded by DGN-016 | Project maintainer, 2026-07-09 | Production tracks one up and two down stairs rather than upstream variable object counts | `place_stairs_dungeon`; C64 dungeon test count | none |
| DGN-003 | Open | Project maintainer, 2026-07-09 | Room-center distribution tolerance and canonical seed corpus | `NOT IMPLEMENTED` | none |
| DGN-004 | Open | Project maintainer, 2026-07-09 | Area-normalized streamer density/shape tolerance | `NOT IMPLEMENTED` | none |
| DGN-005 | Open | Project maintainer, 2026-07-09 | Platform generation-time budgets | `NOT IMPLEMENTED` | none |
| DGN-006 | Open | Project maintainer, 2026-07-09 | Stair fallback validity/uniqueness policy | current fallback is unchecked; no policy gate | none |
| DGN-007 | Open | Project maintainer, 2026-07-09 | Whether `verify_connectivity` belongs in production | helper is C64-unit-test-only; design/RNG/performance analysis required | none |
| DGN-008 | Accepted | Project maintainer, 2026-07-09 | Generated room interiors remain connected through cardinal one-tile tunnels; temporary neighboring room-wall guards persist across tunnel construction; doors occupy straight, two-sided room-wall penetrations or junctions and cannot be bypassed by a parallel opening | maintainer decision; pinned VMS Moria `generate.inc`; focused C64 topology and guard-lifecycle fixtures | earlier ad hoc post-generation door repair rules |
| DGN-009 | Accepted | Project maintainer, 2026-07-10 | Normal rooms use upstream independent left/right/top/bottom extents; tunnel endpoints remain on the original panel-slot center rather than a derived rectangle midpoint | maintainer decision; pinned VMS Moria `build_room`; C64 extent-range and shuffled-slot-center fixtures | symmetric odd-only room approximation |
| DGN-010 | Accepted | Project maintainer, 2026-07-17 | Tunnel construction retains VMS Moria's 2,000-step termination guard; hitting the guard ends the current tunnel without changing the shared generation stage order | current branch review approval; `dungeon_tunnel_guard.s`; adversarial tunnel fixture | unbounded tunnel retries |
| DGN-011 | Accepted | Project maintainer, 2026-07-17 | C128 generation may batch map rows through the owned Bank 0 `$0400-$07ff` scratch window when tile order, RNG order, and resulting map bytes remain unchanged | current branch performance-review approval; C128 memory assertions; `test_soak128.s` row-operation gates | per-tile C128 MMU switching for full-row scans |
| DGN-012 | Accepted | Project maintainer, 2026-07-18 | Production room placement relies on non-overlapping panel slots on every platform; the bounding-box overlap checker and connectivity helpers are test-only and compile only under `DUNGEON_TEST_OVERLAP_HELPERS` | current branch review approval; production call-graph audit; C64/C128/Plus4 generation tests | production `HAL_LAYOUT_DUNGEON_OVERLAP_LOCAL` capability |
| DGN-013 | Open | Project maintainer, 2026-07-18 | Exact tunnel-state parity remains unresolved: production omits the first per-step `rng(100)` draw, clears the corridor-entry door latch after a staged room wall as well as after blank rock, and guards only represented lit room-wall tile types rather than an upstream `wall_set` abstraction | pinned VMS `generate.inc`; pinned Umoria `dungeon_generate.cpp`; no equivalence proof or canonical seed corpus | none |
| DGN-014 | Accepted | Project maintainer, 2026-08-14 | The generation picker pool may grow with the item catalog: chest IDs 128-133 were inserted into `pit_sorted` buckets 2/4/7/9/11/12 (compressed levels from `docs/CHEST_DESIGN.md`; ruined chest 134 never generates), deliberately changing `pick_item_type` pool contents and downstream draw mapping | maintainer-approved `docs/CHEST_DESIGN.md` (catalog + picker steps); `pit_sorted`/bounds size asserts; picker completeness test in `test_store.s` | none |
| DGN-015 | Accepted | Project maintainer, 2026-09-10 | Leftover closed doors after `place_secrets`' secret conversion receive per-door locked/stuck state from one `rng_range(120)` draw per door: `[0,20)` locked (magnitude 11+roll/2 in 11-20, each twice), `[60,70)` stuck (magnitude roll-49, sign bit set), else plain — the upstream VMS `place_door`/Umoria `dungeonPlaceDoor` 2/12-locked/1/12-stuck distribution. Draws append after all existing generation draws, preserving topology seeds. A separate full row-major map pass finds every leftover door; rolls stop only if the position-keyed `door_state_*` side table reaches `MAX_DOOR_STATES`=16. Bounded 16- and 32-door scans were rejected because the ~1/4 success rate could starve the table and bias state toward the top of the map | maintainer-approved doors design 2026-09-04; review-driven full-map fix 2026-09-10; `place_secrets` merged tail in `core/6502/dungeon_features.s` and `core/6502/dungeon_gen.s`; C64 `test_dungeon.s` t52 class/magnitude and t65 beyond-32-door fixtures; save round-trip coverage in `test_save.s` | none |
| DGN-016 | Accepted | Project maintainer, 2026-10-28 | Levels carry upstream's stair counts: 1..2 up and 3..4 down (VMS `place_stairs(2, randint(2)+2, 3)` then `place_stairs(1, randint(2), 3)`; Umoria `dungeonPlaceStairs`). The first up and two down stay tracked in `stairs_up`/`dn1`/`dn2` (save block, level entry, connectivity start); the 1..2 extra down then 0..1 extra up are map tiles only, each in a room no other stair holds (the next after the tracked three's rooms 0-2; room 0 on once they run out; maintainer 2026-11-05: two down staircases in one C64 room, "better user experience") and skipped when its site is not floor (only after the picker's 80 tries; upstream keeps trying), drawn after the tracked three and before traps. Detect-stairs marks every stair tile on the map instead of the tracked coordinates. Save format unchanged | maintainer direction 2026-10-28 ("I'd match", M6 playtest: two down stairs made 198x66 levels slow to leave); `place_stairs_dungeon`, `eff_find_stairs`; C64 `test_dungeon.s` t13 and C128 `test_soak128.s` stair counts; detect-stairs prayer tests mark an untracked stair | DGN-002 |
| DGN-017 | Accepted | Project maintainer, 2026-10-28 | Separate tunnels may run side by side, forming two-wide stretches outside rooms: upstream carves through open rock with no adjacency check (VMS `tunnel`, the `fval = 0` branch; Umoria `dungeonBuildTunnel`, `TILE_NULL_WALL`), and the one-tile settled invariant describes each tunnel's carving only. Room-wall penetrations become doors only when both cells across the wall are open (tunnel, corridor, room floor, door, or another staged penetration), restoring the settled "doors do not terminate in inaccessible rock" invariant; upstream can leave a door onto rock when a tunnel steps into a wall and turns back. Such a penetration becomes floor and skips the door-type draw (as a failed jamb check does), shifting later draws on that level; levels without one generate identically | maintainer decision in the 2026-10-28 C128 test repair; `materialize_staged_tunnel` open-mode `jdg_cell_is_corridor`; `test_soak128.s` `audit_final_door_chokepoints128` | DGN-008's "cannot be bypassed by a parallel opening" for tunnel pairs (in part); the C128 soak's never-executed parallel-corridor audit; the soak's 180-tile streamer ceiling, now the streamer walk's worst-case bound (a runaway guard; DGN-004 sets no density) |
| DGN-018 | Accepted | Project maintainer, 2026-11-13 | `pick_item_type` puts the dungeon level on the item levels' compressed scale: eff_level = min((dlvl + 3) / 4, 12) (was dlvl + 2, the two scales compared as one, every item droppable from DL10); the 1-in-12 great item is Umoria `itemGetRandomObjectId`'s `level * MAX / randint(MAX) + 1` on that scale (was the whole pool), with one more `rng_range(12)` draw on a great roll and none in town; eleven `it_min_level` entries raised to VMS level / 4, `pit_sorted` and `pit_level_bounds` regenerated from `it_min_level` | maintainer, 2026-11-13 ("a Mithril Plate Mail on DL8": the best fix for balance before item parity); pinned Umoria `game_objects.cpp` `itemGetRandomObjectId`; C64 `test_item.s` 72 (fails on the dlvl + 2 picker), 44 (moved to DL20), `test_store.s` 43 picker completeness | `dlvl + 2` effective level; great item = whole pool |
| DGN-019 | Accepted | Phase 4 trap parity, 2026-11-15 | `place_traps` (`core/6502/dungeon_gen.s`) draws trap types uniformly over `[0, 17]` (`TRAP_TYPE_COUNT = 18`) via `rng_range(TRAP_TYPE_COUNT)` (`rng_range` `$1f` mask + rejection `< 18`, preserving the single draw per placed trap, stage 10 order, and `MAX_TRAPS = 16` table layout). IDs `0..5` remain invariant; runtime transitions mutate `TRAP_COVERED_PIT` (`6`) -> `TRAP_OPEN_PIT` (`0`) in `trap_type` and clear `TRAP_ROCKFALL` (`5` -> `TILE_RUBBLE`), `TRAP_HIDDEN_OBJECT` (`15` -> `TILE_FLOOR`), and `TRAP_SUMMON` (`16` -> `TILE_FLOOR`) | Phase 4 VMS §4.5 expansion (`core/6502/dungeon_data.s`, `core/6502/dungeon_features.s`, `core/6502/disarm.s`); static asserts (`TRAP_TYPE_COUNT == 18`, dispatch/difficulty/XP table lengths); Wave 4.2/4.3 unit (`test_dungeon.s`, `test_disarm.s`) & 7-port runtime verification | 6-trap subset (`TRAP_TYPE_COUNT = 6`) |

## Current Conditional Verification Matrix

These are required only where the criterion is already settled. Rows explicitly
delegated to the future-gate table do not block ordinary repairs.

| Change | Required evidence |
| --- | --- |
| Rooms | bounds, overlap/gap, count, maximum capacity; preserve all 32 selection draws unless deliberately changing RNG order |
| Tunnels | reachability, width, intersections, duplicate/parallel passage checks |
| Doors | dead-end, corner, walk-around, room-boundary and junction cases |
| Stairs | settled count policy and normal-placement legal terrain/reachability; record unchecked fallback as residual risk |
| Streamers | count, continuity, and width for the changed fixture; aggregate density/distribution is a future gate |
| Retry/termination | adversarial RNG termination when changing a retry loop; numeric runtime budgets are a future gate |
| Shared algorithm | implementation review of stage entry/order on all 8 6502 platforms plus parallel Z80/8080 CP/M parity (`platforms/{z80,8080}/cpm/ovl_gen.asm`) and `make testcpm` / `make testcpm8080`; platform constants tested separately |

## Future Acceptance Gates

| Policy area | Status |
| --- | --- |
| Room-center distribution tolerance and canonical corpus | DGN-003, `NOT IMPLEMENTED` |
| Streamer aggregate density/shape tolerance | DGN-004, `NOT IMPLEMENTED` |
| Platform generation-time budgets | DGN-005, `NOT IMPLEMENTED` |
| Stair fallback legality, uniqueness, and reachability | DGN-006, `NOT IMPLEMENTED` |

Screenshots and VICE snapshots are reproductions, not the topology oracle. Tests
must inspect generated map data.

## Executable Enforcement

| Invariant | Current gate | Command/status |
| --- | --- | --- |
| C64 room/corridor/shuffle/connectivity/stairs/streamer/door fixtures | `platforms/commodore/c64/tests/test_dungeon.s` | `TEST_FILTER='dungeon' make test64` |
| C64 full generated-map connectivity | same suite calls test-only `verify_connectivity` | implemented for tested seed/path only |
| C128 focused generation-routine integration | `platforms/commodore/c128/tests/test_soak128.s` imports production generation with test-local startup/MMU wrappers | gate: `TEST_FILTER='^soak128$' make test128` (4 levels, under 30 s); full 4 seeds x 50 levels: `make test128-soak-long` (opt-in, not a gate); shipping overlay/loader/dispatch coverage `NOT IMPLEMENTED` |
| C128 dungeon renderer color path | `platforms/commodore/c128/tests/test_dungeon128.s` | does not execute production generation |
| Plus/4 generation entry | Plus/4 dungeon-entry smoke | `TEST_FILTER='^dungeon_entry_plus4$' make testplus4`; topology coverage incomplete |
| Deferred chest-loot GEN overlay entry and return | C64 and Plus/4 scripted product smokes execute real Open dispatch, CHEST-to-GEN replacement, picker/ego path, placement, and runtime resync | `TEST_FILTER='chest_open_product_smoke' make test64`; `TEST_FILTER='chest_open_product_plus4' make testplus4` |
| CP/M 2.2 (Z80) `198×66` generation topology, connectivity soak, and `cpm_char_shadow` dual-use cleanup (`ovl_gen.asm`) | `platforms/z80/cpm/harness_smoke.py` scenario `dungeon_gen_topology_soak` under `cpm_runner` / `RunCPM` | `make testcpm` |
| Shared fixed seed corpus and permanent failure-seed registry | none | `NOT IMPLEMENTED` |
| Aggregate topology/statistical validator with first failing seed/stage | none | `NOT IMPLEMENTED` |
| Platform generation performance budget | none | `NOT IMPLEMENTED` |
| Automatic enforcement that all platforms use only the shared generation stages plus constants | none | `NOT IMPLEMENTED`; DGN-001 requires review |
