# AI Playtest Design

Status: v2.1.0 operational (updated 2026-12-19). M0–M8 are implemented;
`playtest-gate` covers **20 registered targets** (`ports.py`: all 10 active
ports + 5 `-cart` targets + 5 hardware variants = `20 × 5 = 100` jobs) and the continuous
queue (`playtest/queue.json`) covers **18 configured targets** (`558` cells;
omitting `cx16` and `cpm-c128`). Historical M3–M6 round logs have been
condensed below while preserving durable decision provenance (§12–§21); §22
(`make playtest-disk`) and §23 (M7/M8 continuous queue, dashboard, strategy
guide, and Balrog qualification) remain active operational references.

- Revision 2 folds in an adversarial review by three reviewers: a staff
  engineer, an engineering manager, and a 6502 performance specialist.
- Maintainer decisions are in §13.
- This design replaces the approach in the `ai-training`
  (`../moria8-ai-wip`), `../moria8.more_ai_training_wip`, and `ai-playtest`
  (`../moria8-ai-playtest`) worktrees. Those stay in place and are ignored.

The document has two parts:

- **Part I (binding)** specifies M0–M2 only: the infrastructure plus the first
  three goals. Nothing outside Part I is authorized work.
- **Part II (vision, non-binding)** records where this is meant to go
  (deep-game brain, assisted track, full dashboard, class/race matrix, other
  platforms). It exists so that Part I does not paint the project into a
  corner. It is re-planned goal by goal and is not a commitment.

## 1. Goal

The long-term aim is an automated player that plays the real C64 build in VICE
from character creation to character level 40 and a Balrog kill, working as a
playtester along the way:

- It finds crashes, hangs, state and render bugs, and balance problems.
- It turns each finding into a reproducible artifact.
- A dashboard shows progress.

The near-term aim (Part I) is far smaller. The test system defines goals
(§7), and a session runs until its goal is reached. The first batch is:

1. `enter_dungeon`: reach DL1.
2. `reach_dl2`: reach DL2.
3. `reach_clvl2`: reach character level 2.

No further goals are added until all three work.

**These goals are bring-up, not progress over prior work.** The old bot
already reached DL2 and clvl 2 in an 11.5 s run (`phase10-seed100-session.json`:
`max_depth_reached` 2, `player_level` 2). It did so by stair-scumming with
privileged map knowledge, on a modified build, under `x64`. What the first
batch proves is different: a fair-play bot on the unmodified shipping build,
driven through a sync layer that does not desync.

## 2. Why the prior attempts failed

| # | Failure | Evidence |
|---|---|---|
| F1 | **The problem was treated as machine learning.** Effort went into PPO, behavior cloning, promotion registries, frozen holdouts, and SHA-pinned policy bundles. | `ai-training`: 82 commits, 12 phases (prior `ai-training` branch plan), datasets of about 1,000–1,400 transitions. Best open-play result (seeds 100–109) was total depth 23 and max XP 111 across 10 runs; half died within 1,000 turns. Phase 12 was spent rotating holdout seed blocks. |
| F2 | **Long horizons were never run.** The 30 s runtime-verification rule was applied to evaluations, so nothing ran beyond 1,000 turns. | `AI_PLAN.md` Phase 9: "Each batch uses fresh VICE processes and remains under the 30-second ceiling." |
| F3 | **The I/O layer was brittle.** Addresses were hard-coded, the binary-monitor opcodes were wrong, and the newest attempt parses text-monitor dumps. | `memory_map.py:15` `ZP_PLAYER_X = 0x2B`. `vice_bridge.py:33-36` labels `0x82`/`0x83` as snapshot save/load (they are *banks available* / *registers available*; dump/undump are `0x41`/`0x42`) and gives `CMD_MONITOR_COMMAND` the `0xAA` code of `CMD_EXIT`. `ai_playtest_smoke.py` regex-parses `m` output through a `script` pty. |
| F4 | **The UI mode was ambiguous.** A whole phase went to "prompt-safe" transactions. The stack-return-address check covered one site. | `game_interface.py:125-140`. |
| F5 | **Nothing persisted.** Every episode got a fresh VICE and there were no checkpoints, so no failure could be revisited. | `run_playtest.py` launches "a fresh VICE process per episode". (That broken opcodes are *why* snapshots stayed optional is inference.) |
| F6 | **The bot cheated.** Privileged stair coordinates and the full map make balance findings meaningless. | `AI_PLAN.md` Phase 2: "use privileged stair coordinates". |
| F7 | **The dashboard was a pygame window** fed by lossy UDP, with no history. | `scripts/moria_dashboard.py`. |
| F8 | **The success metric was wrong.** Promotion meant beating a scripted baseline on toy scenarios, not progress into the game or bugs found. | Phases 5–12. |

**Throughput was never measured meaningfully.** The often-quoted figure is
1,000 steps in 11.5 s, but it is not a baseline for this design:

- About 900 of the 1,000 steps were stair up/down moves.
- It ran under `x64`, not `x64sc` (`runtime.py`), with true-drive 1541 and no
  REU.
- It used a build carrying AI hooks.
- It made about 20 separate memory reads per step (`game_interface.py`), so it
  was probably bound by socket round trips.

M0 measures throughput from scratch (§9).

## 3. Prior art outside this repo

Hand-written expert systems are the bots that have reached roguelike endgames:

- **AutoAscend**, a hand-coded NetHack bot, won the NeurIPS 2021 NetHack
  Challenge by a wide margin over neural agents.

This design builds a deterministic, explainable rule-based player and makes
reinforcement learning a non-goal. The learning loop lives in development
(§7.3).

## 4. Principles

1. **The game is the system under test; the bot is a measuring instrument.**
   Every decision records goal, reason, and inputs, so a death can be
   attributed to either the bot or the game.
2. **The product binary is unmodified.** There are no bot hooks and no test
   `#if`s. Observation and synchronization happen from the emulator side.
   The only writes the playtester makes are the RNG seed (§6.3) and, in
   future gym scenarios, explicitly labeled setup pokes. Neither is used to
   obtain information.
3. **Fair play.** The decision-maker sees only what a player could know
   (§6.5). Privileged state goes to the auditor only.
4. **Nothing is hard-coded.** Addresses come from the build's `.vs`. Struct
   offsets come from a checked table (§6.2).
5. **Determinism is a hypothesis until M0 proves it.** The target is that
   (build hash, VICE resource set, seed, bot version) determines a run, and
   that a snapshot plus brain state plus key log replays exactly. Nothing is
   built on this until the M0 replay test passes.
6. **Sessions are unbounded; responses are not.** A session runs until its
   goal is reached. Every monitor command and every resume has deadlines
   (§6.7). Code-change gates stay at 30 s or less.
7. **Build only what the current goal needs.** A component enters Part I only
   when one of the three goals requires it.

## Part I — Binding scope: M0–M2

## 5. Shape, location, dependencies

```text
 goal (Python fn) ─► session loop ─► brain v0 ─► one key
                        ▲                         │
          fair-play view│                         ▼
                game model ◄── state reads ── VICE client ──► x64sc (warp, REU)
                        │                         ▲
                 auditor v0 ── findings           │ checkpoints, dump/undump
                        │                         │
                 recorder (JSONL + snapshots + brain state) ─► dashboard v0
```

- **Location.** Top-level `playtest/`, with Python package `moria_playtest`.
  All outputs go under `build/playtest/` (AGENTS rule 6).
- **Packaging.** Run with `PYTHONPATH=playtest`, not `pip install -e`, so that
  no `*.egg-info` lands in the source tree.
- **Dependencies.** Python ≥ 3.11 standard library only through M2: `socket`,
  `select`, `struct`, `json`, `gzip`, `sqlite3` (optional), `http.server`,
  `subprocess`. Any third-party package needs a measured reason and goes
  through a design update.
- **Size signpost.** Runtime playtester code should stay at about 3,500
  lines of Python through M2. Unit tests and the M0 measurement tooling
  (`m0.py`, `fuzz.py`) are not counted.
  - This is a warning, not a hard stop (maintainer decision, §13).
  - Crossing it means pausing to ask whether the code is sprawling the way the
    old 13k-line attempt did, then simplifying or consciously moving on.
- **Make targets** (all active targets):
  - `playtest-check`: static. Unit tests plus the symbol/offset check.
  - `playtest-smoke`: launches VICE, ≤ 30 s.
  - `playtest-check-only`: static unit tests without building platform binaries.
  - `playtest-tour PORT=<port>`: scripted single-port gameplay/UI/legal tour (`~5–10 s/port`).
  - `playtest-gate [TARGETS=a,b] [GATE_WORKERS=n]`: runs 1 scripted tour + 4 fixed-seed
    3,000-step runs (Human Warrior, Elf Mage, Dwarf Priest, Half-Elf Ranger) across
    **20 registered targets** (`apple2`, `atari8`, `atari8-cart`, `bbcmaster`,
    `c128`, `c128-256k`, `c128-cart`, `c128-vdc64k`, `c64`, `c64-cart`,
    `c64-noreu`, `cpm`, `cpm-c128`, `cpm8080`, `cx16`, `cx16-cart`, `plus4`,
    `plus4-cart`, `vic20`, `vic20-p3` = **`100` jobs**). Skipped targets fail
    unless `GATE_ALLOW_SKIP=1`.
  - `playtest-disk [SCENARIOS=…]`: Commodore disk-fault scenario runner (§22).
  - `playtest-session GOAL=<name> [SEEDS=…] [WORKERS=n]`: unbounded playtest session.
  - `playtest-qualify GOAL=…` and `playtest-regress`: session qualification/regression modes.
  - `playtest-repro FINDING=<id>`: replays a recorded finding.
  - `playtest-dashboard` / `playtest-publish`: serves/publishes dashboard artifacts.
  - `playtest-queue`, `playtest-queue-status`, `playtest-queue-rebuild`,
    `playtest-queue-stop-balrog`, `playtest-queue-records-rebuild`,
    `playtest-subqueue`, `playtest-subqueue-cancel`, `playtest-strategy-evidence`,
    `playtest-ab`: continuous queue, subqueue, evidence, and A/B tooling (§23).
  - `playtest-selftest`: launches VICE. It builds the deliberately broken
    variant and requires the auditor to catch and replay it (§8.2).
- **Existing repo tooling.** `platforms/commodore/c128/tests/vice_connector.py`
  speaks the *text* remote monitor. The playtester needs binary-monitor events
  and batched requests, so it gets its own client. Its `parse_vs_symbols` was
  not reused after all: it keeps one address per name, while overlay symbols
  need a multimap (`abi.parse_vs`).

## 6. Components

### 6.1 VICE client and process launch

**Launch.** Every resource is pinned:

```sh
x64sc -default -config /dev/null +saveres -console +sound -sounddev dummy
      -warp -pal -seed 1 -reu -reusize 512 -drive8type 1541 -drive8truedrive
      -binarymonitor -binarymonitoraddress 127.0.0.1:<port>
      -autostart <worker-private copy of moria8-c64.d64>
```

- Flag spellings were checked against the installed VICE 3.10 in M0.
  `+saveres` is required: without it the GTK build tries to save resources on
  exit and aborts with no display connection.
- `playtest-smoke` asserts the VICE version.
- `stdin` is `/dev/null`, and `stdout`/`stderr` go to a per-worker log file.
  A full pipe stalls VICE.
- **REU is mandatory.** Without it, every overlay switch and tier crossing
  reloads from the 1541. Playtesting the REU-less path is a separate future
  configuration.
- **Each worker gets a private copy of the `.d64`.** The game writes saves,
  and a shared image would corrupt.
- **Optional ROMs (maintainer, 2026-10-27).** `PLAYTEST_KERNAL` and
  `PLAYTEST_DOS1541`, from the caller's environment only, name a C64 KERNAL
  and a 1541 drive ROM that are added as `-kernal` and `-dos1541`
  (`launch.rom_args`). Unset, VICE's own ROMs are used. JiffyDOS is the
  maintainer's preference: its KERNAL with its 16 KB 1541 image (the pair
  works only together, over the true drive). A cold boot took 3.7 s against
  14.1 s with the stock ROMs. The title snapshot's cache key includes each
  ROM's hash, so a snapshot is never restored under the other KERNAL. Any
  other ROM option can be played the same way, to verify the game under it.

**Boot once, then reuse.** Cold boot loads all tiers and overlays into the REU
through a true-drive 1541. After the first boot of a build, the client dumps a
**title-screen snapshot**. Every session and smoke test undumps it, which
keeps `playtest-smoke` inside 30 s.

**Protocol.** Binary monitor, VICE 3.x:

| Op | Code | Use |
|---|---|---|
| memory get / set | `0x01` / `0x02` | State reads. Always use the **RAM bank ID**: `$C000` map, `$E000` overlays, and RAM under ROM. Use the **IO bank** for color RAM `$D800` and the CIAs. Bank IDs are discovered with `0x82`. |
| checkpoint set / delete | `0x12` / `0x13` | `input_get_key` entry, crash traps. Re-armed after every undump or restart. Checkpoint set answers with a `0x11` checkpoint-info packet, not `0x12`. |
| registers get | `0x31` | PC, SP, `$01`. M0 checks whether any register exposes a total cycle count (§6.7). |
| dump / undump | `0x41` / `0x42` | Snapshots, only at input-site stops with an empty keyboard buffer. |
| keyboard feed | `0x72` | Exactly one key per `input_get_key` stop (§6.4). |
| ping, banks/registers available | `0x81`, `0x82`, `0x83` | Health, discovery. |
| exit (resume), quit | `0xaa`, `0xbb` | Lifecycle. |

**Every command stops the CPU** and emits register and stopped events, so a
resume discards every event up to VICE's resumed event; only stops after it
count.

**Requests are pipelined.** A step writes all of its requests in one socket
write and matches responses by request ID:

1. the batched state reads, made as one contiguous read where the layout
   allows;
2. the key feed;
3. the resume.

The target is one effective round trip per step. The map is re-read only when
dlvl, the turn counter, or the visibility state changes.

### 6.2 Symbols and offsets

`playtest/moria_playtest/abi.py` hand-lists the roughly 30–40 names the M0–M2
bot needs. Examples:

- `zp_player_*`, `zp_game_flags`, `zp_rng_0`–`3`;
- `player_data` + `PL_*` offsets;
- `MAP_BASE` and `TILE_*`/`FLAG_*`;
- the monster table and record offsets;
- `current_overlay`;
- `input_get_key`, the `game_new_start` seed site, the crash vectors.

Each entry names its source:

- **Addresses** resolve from the build's `.vs`.
- **`.const` values** (struct offsets, tile codes) are checked by a
  single-line regex against their defining file, for example
  `.const PL_MAX_DLVL = 56` in `core/6502/player.s`.

`make playtest-check` fails when a name disappears or a value no longer
matches. The rule is that a PR changing a listed struct updates this table.
This is the one playtest check proposed for `make test` (§10).

A generator that reads every `.const` from the sources is deferred to Part II
(§12.2). The hand list is smaller and the check catches the same drift.

### 6.3 Seeding

`rng_seed` has three C64 call sites:

- `platforms/commodore/c64/main.s:701` (startup init);
- `platforms/commodore/c64/main.s:979` (`title_load_game`);
- `core/6502/game_loop.s:467` (`game_new_start`, "Re-seed RNG after user input").

It XORs CIA timers, `zp_entropy` (incremented on every input poll,
`platforms/commodore/c64/input.s:314`), and the prior RNG state
(`core/6502/rng.s:23-40`).

Seeding has two writes, both derived from the session seed:

1. **At the title stop**, the RNG is overwritten directly. Chargen (stat
   rolls) runs on this state, before `game_new_start` reseeds, so without
   this write every seed would roll the same character.
2. **After the `jsr rng_seed` in `game_new_start`**, an exec checkpoint
   overwrites `zp_rng_0`–`3` again, then deletes itself. Town and dungeon
   generation run on this state.

Together they erase all timer and input jitter for new games. The load-game
path is not used in Part I.

### 6.4 Synchronization and prompt detection

**One key per `input_get_key` stop.** These routines discard buffered keys:

- `input_get_command` clears `KBDBUF_COUNT` on entry
  (`platforms/commodore/c64/input.s:905-908`);
- `input_modal_prepare` does the same (`input.s:164-166`);
- `input_wait_release` drains it.

So:

- The only checkpoint is `input_get_key` entry. Keys fed at an
  `input_get_command` stop are lost.
- Multi-key commands are sent one key per stop, with the mode re-checked
  between keys.
- VICE delivers fed keys from an alarm after resume, not instantly; M0 tests
  exactly when.

**Blind spots.** Run and auto-rest do not pass through `input_get_key`. They
poll the CIA held-key state (`input_run_key_held`, `input.s:70+`, via
`hal_input_run_cancel_check`, `core/6502/game_loop.s:988`). Fed keys never look
"held", so the harness cannot cancel a run or rest; only the game's own stop
conditions end them. `input_wait_release` is a spin loop with no input site.
Both appear as long resumes, which is why per-resume budgets exist (§6.7).

**Prompt detection.** The return-address approach fails as the only signal:

- **Overlays collide.** The ten overlays share `$E000-$EFFF`. In the current
  `build/c64/main.vs`, 124 of the 1,119 symbols in that window share an
  address with another symbol.
- **Helpers tail-call.** For example `core/6502/input_ui_helpers.s:22,31`,
  `core/6502/ui_store.s:705,719,783`, `core/6502/ui_home.s:151,313`,
  `core/6502/game_loop_helpers.s:188`. The stacked return address then belongs to
  the helper's caller.
- **Text entry looks like a key read.** `hal_input_get_text_char` is the same
  routine as `input_get_key`.

So for M0–M2, the UI mode is decided by:

1. **Screen text and game state first.** The status line and command prompt
   identify `COMMAND`. Known prompt strings (`-more-`, `[y/n]`, chargen
   screens, death screen) identify the rest. Strings are read from screen RAM.
2. **The call stack second.** It is a hint, validated by checking that the
   byte at `ret-2` is `$20` (JSR) and that `current_overlay` matches the
   symbol's overlay segment.

M0–M2 recognize only four modes:

| Mode | Handling |
|---|---|
| `COMMAND` | The brain chooses. |
| `DISMISS` | Covers `-more-` and similar. Send space. |
| `CHARGEN` | Scripted Half-Troll Warrior path. |
| `DEATH` | End the character. |

Anything else is **`UNKNOWN`**: send the game's cancel key (`$03` RUN/STOP;
`$1b` is the secondary, per `hal_input_modal_escape_*` in `input.s`), log an
`unknown_prompt` event with the screen text, and continue. Richer modes
(`ITEM_SELECT`, `DIRECTION`, `STORE`, …) are added when a goal needs them.

Implementation notes from M0:

- **Stages.** Each mode carries a stage: chargen steps; `more`, `anykey`, and
  `info` (the end-of-chargen sheet, also SHIFT+C) for `DISMISS`; and
  `tombstone`, `disk_setup`, and `other` for `DEATH`.
- **The death flow is recognized by screen text.** `GAME_FLAG_OVER` stays set
  through the whole flow, so it is only a fallback.
- **Two prompts are labeled but stay `UNKNOWN`.** Their callers are resident
  code, so the return address identifies them unambiguously:
  - `run_direction`: the second key `input_get_command` reads after `.`;
  - `direction`: `get_direction_target`.

### 6.5 Game model and fair-play view

- **Map.** Read from memory, gated by `FLAG_VISITED`. `TILE_SECRET` renders as
  wall. Remembered-but-not-in-view is distinguished with `FLAG_LIT` and the
  light radius.
- **Monsters and items.** What the player can see comes from the **screen**,
  which is the actual fair-play source. Memory (`MF_VISIBLE`/`MF_DETECTED`,
  the monster table) is used only to identify a glyph's creature type once it
  is visible.
- **Player knowledge.** `knowledge.py` reads the shipped creature tier data
  (names, native levels, glyphs, speed, "moves only to attack") as what a
  player knows from experience or a monster memory. It is never read from
  game memory. See §14.6 item 7.
- **Screen and view must agree.** A disagreement between screen and
  memory-derived view is an auditor event. It catches both bot bugs and render
  bugs, cheaply.
- **Status.** HP, level, dlvl, XP, food, and light come from `player_data` and
  zero page, and are cross-checked against the status line.

### 6.6 Brain v0

The brain is deterministic. Each decision records (goal, layer, reason, key).
Only what the three goals need is built:

| Layer | Needed by | Content |
|---|---|---|
| Prompt | all | §6.4 mode handling, chargen script |
| Emergency | 2, 3 | If HP < threshold with a visible monster: retreat along the explored path, go back up stairs if standing on them, quaff a known CLW if carried |
| Fight | 3 | Bump-attack a visible monster when a simple danger estimate is acceptable. The estimate is creature level against clvl and HP fraction, from the monster record. |
| Rest | 3 | Rest when HP is not full and no monster is visible |
| Navigate | 1, 2, 3 | A* over known tiles. Town: walk to the down staircase. Dungeon: frontier exploration; open and bash doors; search when the frontier is exhausted; take down stairs when the goal wants depth; seek monsters when the goal wants XP. |
| Anti-stall | 2, 3 | A per-goal budget of steps without progress, then escalate: new frontier, search, take any stairs. Exhausting the budget logs a `stall`. |

The full danger model, readiness checklists, town shopping, and Balrog plan
are Part II (§12.3).

**As built in M2 (brain v1).** The layers run in this order:

1. **Prompt.** Answers `CHARGEN`, `DISMISS`, `DEATH`, `DIRECTION`, and
   `STORE` prompts. In a store it buys rations (`B`, letter, `Y`; never
   haggles) and leaves with `Q`.
2. **Retreat.** Escape by the nearest staircase, avoiding squares next to
   creatures. It fires when HP is below 60% with a creature within two
   squares, or below 80% with any creature in view, or when attacked by
   something not on screen. Stairs that lead deeper than the goal needs are
   not used.
3. **Fight.** Attack an adjacent creature. Never in town, never a Floating
   Eye.
4. **Eat.** When Hungry, Weak, or Faint. After "You have no food." it stops
   trying (that costs no game time, so it would loop) and heads up toward
   town until food is bought or picked up.
5. **Rest.** One turn at a time (`5`), to full HP, only with nothing in view.
6. **Shop.** Once per town visit, walk into the General Store (entrance 1)
   and buy up to five rations, as a player would before going down.
7. **Descend.**
8. **Hunt.** XP goals only, at 80% HP or more. When the target is two squares
   away, wait up to two turns for it to step into contact (first strike).
9. **Explore.** Frontier tiles from the fair-play map. Doors are opened
   (3 tries) or bashed (8 tries), and then blocked. Paths treat a known trap
   as 25 extra steps: they detour around it, and cross it only when it is
   the only way. A known trap is a destination only when nothing else is
   left.
10. **Search.** Walls with unknown space behind them, 6 searches per spot and
   120 per level. Only for depth goals.
11. **Stair-scum.** After 300 steps with no new map or XP, leave by any
    staircase, never deeper than the goal.

Several rules exist only because of game findings F-M2-1 to F-M2-3 (§8.3):
single-turn rests, the 60% retreat threshold, first-strike waiting, and the
unseen-attacker check.

Shopping, the no-food rule, and trap costs were added on 2026-10-21. After
the F-M2 game fixes, `playtest-regress` fell to 19/20 on `reach_dl2`: seed
1011 ran out of food on DL1 and pressed `E` forever. With these rules all
three suites pass 20/20 again (session `20261021-141656`).

### 6.7 Supervisor, timeouts, and restart

- **Per-command timeout: 60 s.** This is the maintainer decision. Any single
  monitor request with no response in 60 s means the emulator is killed.
- **Per-resume budget.** This is the wait from resume to the next
  `input_get_key` stop. The wall-clock ceiling is also 60 s. M0 measures the
  longest legitimate spans (level generation, tier load, run, rest) and
  confirms they are well under it. If any is not, the timeout policy is
  revisited before M1.
- **Deterministic hang detection.** M0 settled the emulated-time source. The
  binary monitor has no total cycle register (only `LIN`/`CYC`). CIA TOD is
  never started by the KERNAL and reads a frozen 1:00:00.0. The jiffy clock at
  `$A0`–`$A2` pauses whenever IRQs are masked. The source is therefore the
  64-bit `MAINCPU` CLK inside a `0x41` dump.
  - The client takes such a dump only when a resume has run longer than the
    1 s poll interval.
  - The first poll records the clock. A later poll raises a `hang` once more
    than 300 emulated seconds pass with no input stop (`Port.boot_emulated_seconds`
    raises this ceiling during `Game.boot()` only—`600 s` on `C64`, whose 512 KB
    REU cold preload streams the monster catalog, 13 overlays, and `ITEM.CAT`
    over stock 1541 IEC in ~380 emulated s after Phase 4, and `0.0` on
    `C64_NOREU`, `C64_CART`, and other ports—then restores the `300 s` turn
    limit at the title menu).
  - The longest measured legitimate span is a stair descent: about 3 emulated
    seconds and 0.16 s wall. 300 emulated s is about 10 s wall at the
    measured ~29× warp, so the limit trips well inside the 60 s wall budget.
  - It stays deliberately loose until M2 measures rest-until-recovered from
    low HP, the one span expected to be long.
- **Kill and restart.**
  - Terminate the worker's **own PID** (never `killall`), then kill it.
  - Log `emulator_unresponsive` with the last PC/SP.
  - Restart from the last snapshot, **together with the brain state saved
    beside it**. Brain memory (explored levels, store knowledge) is not in the
    VICE snapshot, so each snapshot ID has a matching `brain.json`.
  - A timeout recurring at the same step becomes a `hang` finding.
- **Ports.** Each worker has a fixed port, retried on bind failure.

### 6.8 Auditor v0 and recorder

**Auditor v0** runs on every stop, against privileged state:

| Class | Check |
|---|---|
| `hang` | §6.7 |
| `crash` | Exec checkpoint on the BRK vector; KERNAL warm-start entry; a CPU JAM reported by VICE |
| `stack` | SP at a `COMMAND` stop differs from the value learned at the first one |
| `state_invariant` | HP ≤ MHP; player on a walkable tile; `FLAG_OCCUPIED` agrees with the monster table at the player's neighbors; dlvl matches the loaded tier |
| `view_mismatch` | §6.5 |
| `unknown_prompt`, `stall` | §6.4, §6.6. These are bot-quality data, shown apart from game bugs. |

Gold/XP accounting, damage-dice bounds, and store-price checks are deferred:
they need specifications first, or they will produce false positives.

**Recorder.** Each session writes to `build/playtest/<session-id>/`:

- `session.json`: goal, seeds, build SHA, VICE resource set, bot version, and
  the outcome per character.
- `events.jsonl`: level changes, deaths, stalls, findings, restarts.
- `<char>/trace.jsonl.gz`: every decision.
- `<char>/snapshots/<id>.vsf.gz` plus `<id>.brain.json`: at every level entry
  and every finding. Rolling retention of 20 per character, plus all finding
  snapshots.
- A disk-usage check warns at a configurable quota.

**Repro.** `make playtest-repro FINDING=<id>`:

1. undumps the finding's snapshot and loads its brain state;
2. replays the key log one key per stop;
3. stops at the failing step with the monitor open.

### 6.9 Dashboard

**Since 2026-10-26 (M5b) the dashboard shows a round, not a session.** A round
is the sessions named `<round>-<goal>-<character>` (for example
`m5b-r36b-clvl10-human-priest`); `/api/overview[?round=R]` returns the
newest round (or `R`) with its suites, and the page, styled with the
moria8.org tokens from `docs/styles.css`, shows: an overall status strip
(elapsed, runs finished, live workers, steps/s, hangs, and per suite its score
against the bar and whether it can still pass); a card per suite with each of
its 20 seeds coloured by outcome and the bar marked; every live worker's C64
screen at once (click for a large screen and its recent decisions,
`/api/worker`); the deepest level reached over steps per character; the
project's round-by-round scores per suite with the bar; and deaths by creature
(parsed from the end of each dead character's trace) and by depth and level.
Charts are inline SVG and the server is the standard library only. The
original v0 description follows.

**Since 2026-10-27 (M5f) it is one page**, laid out to fit one screen:

- **M5 grid:** every race (rows) and class (columns), each cell's clvl10 and
  reach_dl8 side by side: frozen (with the bar it was frozen at), the latest
  full run at the bar but not frozen, below the bar, or not run.
  `/api/milestone` reads `playtest/suites/` and the newest finished session
  of each.
- **This round:** tiles (elapsed, runs, suites passed, deaths, hangs), then a
  row per session: its seed strip with the bar marked, score, verdict, ETA,
  and a sparkline of its score in earlier rounds.
- **Deaths by cause,** stacked by character level: falling rock, pit, arrow,
  poison, a caster's spell, or the creature that hit, read from each dead
  character's trace (`dashboard.death`).
- **What they died holding:** Cure Light Wounds potions, flasks of oil and
  mana left, from the trace's `clw`, `oil` and `status` fields (M5f).
- **Live screens,** with an HP bar under each. A click opens the **focus
  view**: the full-size screen, HP, mana, potions and oil, HP and maximum
  mana over the last 400 steps with potions, Phase Doors and retreats marked,
  and the decisions newest first, refreshed every second. `#watch=<session>/<worker>`
  in the URL opens it directly.
- **Now:** a line under the header saying what the current runs are for,
  from `build/playtest/now.json` (`{"text": ...}`), written by whoever
  starts a phase; absent, the line is hidden.
- **Regression sessions** (`--regress`, no goal of their own) show one row
  per frozen suite, tagged `regress`, with the bar it was frozen at; each
  finished character is matched to the suite it played through the
  session's events (`dashboard.regress_suites`).
- The header shows when the data was made, in the viewer's zone, with its
  age; red and "stale" after two minutes. MORIA8 links to moria8.org.
- **How to read this** (at the bottom): the bar and what frozen means, the
  default and class bars, each combination's own bar, the goals with their
  step budgets, and the colours and tags. Its numbers come from
  `goals.py` through `/api/milestone` (`dashboard.legend`), so it cannot
  drift from the bars it explains.

#### Publishing (`make playtest-publish`, <https://playtest.moria8.org>)

The dashboard is public (maintainer, 2026-10-27). `playtest/moria_playtest/publish.py`
writes it as static files every 30 s under `build/playtest/publish/`: the page
(with a `playtest-static` meta tag, which makes it read `data/*.json` instead
of `/api/...`, hide the round picker and poll every 30 s), `data/overview.json`
(the newest round only), `data/milestone.json` and `data/workers/<session>--w<N>.json`
for each live worker's focus view. Every absolute host path is cut to its
last part before anything is written (`publish.scrub`). The snapshot is then
copied with `rsync -az --delete-after` over SSH.

The caller's environment names the destination (AGENTS.md rule 9):

| Variable | Meaning |
|---|---|
| `PLAYTEST_PUBLISH_TARGET` | `user@host:/path/`, the web root on the server |
| `PLAYTEST_PUBLISH_KEY` | the SSH private key for that user (optional) |

`PLAYTEST_PUBLISH_ARGS`: `--once` (one snapshot and push), `--no-push` (write
`build/playtest/publish/` only, e.g. to check it with `python3 -m http.server`
from that directory), `--every N`.

**The server** (2026-10-27): a DigitalOcean droplet, Ubuntu 24.04 LTS, on the
maintainer's tailnet. Public DNS (Squarespace) has an A record `playtest` for
its public IP; GitHub Pages keeps serving `moria8.org`. On the server:

- nginx serves `/var/www/playtest` for `playtest.moria8.org`, with `gzip` on
  for JSON, CSS and JS and `Cache-Control: no-cache` on `/data/`; certbot
  gives it HTTPS.
- A `deploy` user owns `/var/www/playtest` and nothing else; its
  `authorized_keys` holds only the publish key (`ssh-keygen -t ed25519` with
  no passphrase, so the loop runs unattended: the key can only rewrite the
  dashboard).
- `ufw` allows 80 and 443 from anywhere and 22 only on `tailscale0`: the
  publisher reaches the server by its tailnet name.

Traffic is small: an update is about 100 KB of JSON (most of it live screens),
about 20 KB gzipped, so a tab left open costs about 60 MB a day; only the
server's outbound transfer is metered.

**The publisher runs as a systemd user service** on the machine that plays,
from this working tree (`moria8-playtesting`, kept for the purpose). The unit
lives in `~/.config/systemd/user/moria8-playtest-publish.service`, outside the
repository:

```ini
[Unit]
Description=Moria8 playtest dashboard publisher (playtest.moria8.org)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=<this working tree>
Environment=PLAYTEST_PUBLISH_TARGET=deploy@<tailnet host>:/var/www/playtest/
Environment=PLAYTEST_PUBLISH_KEY=<home>/.ssh/moria8_publish
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/make -s playtest-publish
Restart=always
RestartSec=30

[Install]
WantedBy=default.target
```

Install it with `systemctl --user daemon-reload`, `systemctl --user enable --now moria8-playtest-publish`
and `loginctl enable-linger <user>` (so it starts at boot and outlives the
login). Day to day:

- `systemctl --user status moria8-playtest-publish`: is it running.
- `journalctl --user -u moria8-playtest-publish -f`: one line per publish
  (suites and live workers), or the error.
- `systemctl --user restart moria8-playtest-publish`: after changing
  `publish.py` or `dashboard.py`. A change to `playtest/dashboard/index.html`
  goes out with the next snapshot without one.

#### Dashboard v0

`make playtest-dashboard` serves one static HTML page plus JS from
`http.server` on `127.0.0.1:8064`. The page polls a `status.json` that each
worker rewrites every N steps. It reads files only, so it can never affect a
session.

The page shows:

- the session goal and per-worker status (seed, character number, dlvl, clvl,
  HP, steps, steps/s, restarts);
- the **live C64 screen**, rendered from screen RAM plus color RAM with the
  C64 palette;
- the last 30 decisions with their reasons;
- the event log (deaths, stalls, findings, plateau alerts);
- per-goal qualification progress (§7.2).

The six-view dashboard is Part II (§12.5).

## 7. Goals

### 7.1 Definition

A goal is a `Goal` entry in `playtest/moria_playtest/goals.py`. Each entry
carries:

- a predicate over the observation at a command stop;
- the character spec;
- the step budget;
- the brain targets the goal implies.

```python
"enter_dungeon": Goal("enter_dungeon", "Leave town by the down staircase ...",
                      lambda o: o.dlvl >= 1, step_budget=2_000, target_dlvl=1),
# M2: reach_dl2 (o.dlvl >= 2, 20_000 steps), reach_clvl2 (o.clvl >= 2, 20_000 steps)
```

- The budgets are starting values. `enter_dungeon` takes 12 steps on every
  qualification seed; the M2 budgets are recalibrated during M2.
- A session runs until a character reaches the goal. Characters that die or
  exhaust the step budget are recorded, and the session continues with a new
  character on the next seed. Sessions have no time limit.

### 7.2 When a goal works

- **Qualification.** A goal **works** when **at least 16 of the 20 fixed
  qualification seeds** each reach it with their **first character, within
  the goal's step budget**, on the fair-play view and the unmodified build.
  (20/20 until 2026-10-22; §14.6 item 5: the bot need not play every
  creature perfectly.)
- **Determinism.** The step budget is counted in agent steps, not wall time,
  so the gate is deterministic and can fail.
- **Regression.** Once a goal works, its 20 seeds become its **frozen
  regression suite**. Every later brain change must still pass every frozen
  suite at the same bar.
- **Plateau alert.** If N consecutive characters (default 10) fail to beat the
  session's best progress, the dashboard raises an alert. It never ends the
  session.

### 7.3 Development loop

1. Run the goal's seeds.
2. Cluster the failures (deaths, stalls, `unknown_prompt`).
3. Make one rule or data change for the largest cluster.
4. Re-run the seeds, then all frozen suites.

There are no holdout rotations, promotion registries, or statistical
tie-breaks.

## 8. Milestones

Each milestone has a measurable exit criterion and an explicit stop rule.

| M | Scope | Exit criterion |
|---|---|---|
| **M0 Foundations** | VICE client and launch (§6.1); symbol/offset table and check (§6.2); seeding (§6.3); one-key sync and four-mode detection (§6.4); supervisor with timeouts and restart (§6.7); snapshot + brain-state + key-log replay; `playtest-smoke` | All items of the measurement checklist (§9) are done and recorded in `build/playtest/m0-report.json`. `playtest-smoke` ≤ 30 s (title undump, chargen, town, all decoders checked). The replay test passes. A 20k-step keystroke fuzz from town either yields zero `UNKNOWN` modes or files each one as an event, and has no unexplained hang. |
| **M1 `enter_dungeon`** | Brain prompt and town-navigation layers; fair-play view; auditor v0; recorder; dashboard v0 | `enter_dungeon` works (§7.2). A deliberately broken test build (one invariant violated) is caught and its finding replays. |
| **M2 `reach_dl2`, `reach_clvl2`** | Dungeon navigation, doors, search, stairs; fight, emergency, rest; anti-stall; plateau alert; frozen suites | Both goals work, and `enter_dungeon` still passes its frozen suite. No `unknown_prompt` in the final qualification runs. **No further goals are added until M2 is met.** |
| **M3 `reach_dl5`, `clvl5`** | The brain rounds in §14.3: any-glyph creatures, food and light logistics, threat memory, avoiding stationary monsters, sealed-area fallback | Both goals work (§7.2, ≥16/20); all frozen suites still pass; no `unknown_prompt`. **Met 2026-10-22 (§14.9).** |
| **M4 `clvl10`, `reach_dl8`** (`reach_dl10` until 2026-10-24) | The brain rounds in §15.3: stationary hazards, fear and fast attackers, then what the re-measured clusters show | Both goals work (§7.2, ≥16/20); all frozen suites still pass; no `unknown_prompt`. Started 2026-10-22 (`/goal`, §15). **Met 2026-10-24 (§15.6).** |
| **M5 Every race and class at M4** | §16: the M4 goals for every Warrior race, then Paladin and Priest, then Rogue and Ranger, then Mage, then every other race of each class | `clvl10` and `reach_dl8` work (§7.2, ≥16/20; ≥10/20 for Mages and Priests, §16.1 amended 2026-10-27) for each of the 31 race/class combinations, each frozen as its own suite; all frozen suites still pass; no `unknown_prompt`. Planned 2026-10-24 (§16). **M5a (every Warrior race) met 2026-10-25 (§16.8); M5b-M5e met 2026-10-26; M5f met 2026-10-27 (§20.5): 62 of 62 goals frozen.** |
| **M6 Every port plays** | §21: a backend per platform (Plus/4, C128, the MAME ports Apple IIe, Atari 8-bit and BBC Master 128, then the Commander X16); the C64's frozen goals on each; a platform coverage map on the dashboard | On each of the seven ports, `clvl5` and `reach_dl5` frozen for the Half-Troll Warrior and a Human Warrior, Priest, Mage and Rogue (Paladin and Ranger are not in the primary set); no `unknown_prompt`; the C64 suites still pass. The C128 backend (below) is part of it. Planned 2026-10-27 (§21). **M6 met 2026-10-28 (§21.10): 70 of 70 goals frozen.** |
| **M7 The continuous queue and the deep game** | §23: a continuous playtest queue (every race/class combination × platform, run for good, not only in M7) with one-shot subqueues for side sessions; one game per seed to clvl 25 on the C64 (DL 30 too until 2026-11-02), milestones recorded on the way; spells, prayers and ranged weapons in use, with the VMS `x` weapon swap; the feature grid, difficulty ratings, the compendium generator; a strategy guide per combination | On the C64 (§23.2): each of the 31 combinations has a character that reached clvl 25 (at any depth since 2026-11-02); every spell and prayer each casting class can learn before clvl 25 has been cast and its effect checked; a strategy for each combination is published on moria8.org; the queue runs unattended following `origin/main`, with difficulty ratings and the feature grid on the dashboard; all frozen suites still pass. Planned 2026-10-27; defined 2026-10-31 (§23); met 2026-11-05 on the C128 (§23.2). |
| **M8 Kill the Balrog and win** | §23.9: the queue's default goal becomes winning the game; the Balrog work of §12.1, §12.3 and §12.4 | Each of the 31 combinations wins the game (kills the Balrog) at least once on the C64. The rest is set when M8 starts; intermediate milestones may be added if needed (maintainer, 2026-10-31). |
| **C128 backend** (M5c until 2026-10-26; not scheduled) | Half-Troll Warrior on `x128`, no brain work: the backend (§12.7) for VDC screen text, banked reads, the C128 keyboard buffer and the 198×66 map | Every frozen C64 suite passes on the C128 at its bar. Moved out of M5 by the maintainer on 2026-10-26 (§16.2) |

**Stop rules** (defaults, tunable by the maintainer):

- **M0 is time-boxed to two working weeks.** If the replay test cannot pass,
  stop and decide: either drop exact replay (keep snapshots + approximate
  logs), or stop the project.
- **M2 gets 15 brain-change cycles (§7.3).** If both goals are not working by
  then, stop and write up what blocked them before continuing.
- **M3 gets 10 brain-change cycles.** Same rule. The size signpost rises to
  about 5,000 lines of runtime code (maintainer decision, §14.6). Extended by
  the maintainer on 2026-10-22 (`/goal M3`): M3 met its exit in round 28;
  rounds 29-30 re-measured after the M3 review fixes.

### 8.1 M0 result (2026-10-20)

M0 is implemented in `playtest/moria_playtest/` and its exit criterion passes.

- **Report.** `make playtest-m0-report` writes `build/playtest/m0-report.json`.
  It holds all 11 items plus an `m0_exit` evaluation, measured on VICE 3.10
  `x64sc` with REU and true-drive 1541.
- **Gates.** `make playtest-check` takes 0.3 s (ABI table check plus 20 unit
  tests). `make playtest-smoke` takes 12.1 s on a cold build cache and 0.4 s
  from the cached title snapshot.

| Item | Measured |
|---|---|
| 1 Round trips (stopped) | ping 0.009 ms; 3.8 KB read 0.014 ms; 7 reads pipelined 0.034 ms vs 0.072 ms serial; full observation 0.096 ms. While running: ping 0.56 ms. |
| 2 Emulation speed | `x64sc` 28.8 Mcycles/s with the input checkpoint armed (29.3× real time), 31.3 without. `x64` is the same within 1%. A virtual drive gains nothing while idle. |
| 3 Action costs | Move, rest, or run in town: about 134k cycles (136 ms emulated, 6 ms wall). Town→DL1 including the tier-1 load: 3.02M cycles (3.06 s emulated, 112 ms wall). Inventory overlay: 36k cycles. DL1→DL2 was not measured: the privileged BFS found no path on that seed. |
| 4 Boot | Cold boot to title 11.8 s. Spawn plus title undump 0.34 s. |
| 5 Snapshots | Dump 1.1 ms, undump 2.8 ms, 1.31 MB per snapshot (RAM, 512 KB REU, drive, and disk image). The worker's `.d64` and the template are unchanged by undump and play. |
| 6 Cycle counter | None in the register set. `MAINCPU` CLK from a dump is used; it is monotonic. |
| 7 Replay | 238 fuzz keys on fresh processes: **RAM hash 10/10, vsf hash 10/10**. A reseeded copy diverges. The crash the keys ran into **replays 3/3** at the same PC. |
| 8 Spans and contention | 20k fuzz steps: 1 worker 404 steps/s; 4 workers 1,249 steps/s aggregate; 8 workers 1,700 steps/s aggregate (about 285 per worker). The longest stop-to-stop span is 0.16 s wall (a stair descent). Zero spans over 1 s. |
| 9 Prompt coverage | 20k steps cover all four modes and every chargen stage. 40 distinct `UNKNOWN` screens were filed with full samples; most are item selectors, `direction`, and `run_direction`. No unexplained hang. |
| 10 Key feed | One poked key per stop moves once. Two poked keys net one move (the `input_get_command` flush). VICE's `0x72` feed takes effect within one stop. KERNAL buffer limit 10. |
| 11 Isolation | Private disks; PID-only kill leaves the sibling responsive; VICE output goes to `vice.log`. SIGKILL is detected as `ViceError` and the worker restarts from its snapshot. A SIGSTOPped emulator hit the **60.0 s** timeout and was restarted. |

**Finding F-M0-1 (crash, game bug, fixed 2026-10-20).** The fuzz found a
crash on C64 when the player dies with no separate save disk:

- Death leads into Disk Setup, which loops on "Insert a separate Save Disk".
- `Q) Back` then crashed: the CPU executed data at `$BBDB` (inside
  `title_str`) and BRKed into the KERNAL warm start at `$FE66`.
- The fuzz hit it 6 times in 20k steps, and it replays deterministically.

**Root cause.** It is broader than the Back path:

- Commit `0bdd3db` (2026-08-15) moved `core/6502/score_io.s` into the C64 death
  overlay at `$E000`.
- `tramp_game_over_run` still called `hiscore_load` and `hiscore_save` with
  `$01=$36`, so KERNAL ROM executed in place of the overlay code. Every C64
  game over (death or retirement) ran ROM bytes there.
- Whether that crashed or silently skipped the high-score I/O depended on
  machine state.
- Plus/4 calls the same code with RAM banked in; C128 keeps it resident.

**Fix.** It is C64-only:

- Steps 3–6 (score, high-score load, insert, save) now run as one routine,
  `c64_death_score_io`, in the death overlay with `$01=$35`.
- The C64 storage HAL binds `CHKOUT`/`CHROUT` to raw KERNAL ROM, so the
  overlay supplies bank-safe `score_io_chkout`/`score_io_chrout` wrappers over
  `c64_disk_call`. `core/6502/score_io.s` selects them under
  `SCORE_IO_PLATFORM_CHANNEL_OUT`; all other platforms build byte-identical.
- Moving the steps into the overlay also recovers resident space:
  `program_end` goes from `$BFF7` to `$BFD4`.

**Regression test.** `game_over_product_smoke` (`make test64`) drives the
production game-over sequence on a real disk image. It covers no save media
first, then a save disk in drive 9 that must receive `HALL.OF.FAME`. It was
red before the fix and is green after. The seed-1000 fuzz that originally hit
the crash now runs 20k steps with zero findings.

**Size.** At the end of M0 the package was 2,519 lines. Of those, 236 are
tests and 739 are measurement tooling (`m0.py`, `fuzz.py`).

### 8.2 M1 result (2026-10-20)

M1 is implemented and its exit criterion passes.

**New modules:**

| Module | Role |
|---|---|
| `goals.py` | Goal definitions |
| `view.py` | Fair-play view |
| `brain.py` | Brain v0: prompt layer, town navigation, anti-stall |
| `auditor.py` | Auditor v0 |
| `recorder.py` | Recorder |
| `session.py` | Sessions, qualification, freeze, regress, emulator restart |
| `repro.py` | Finding replay |
| `dashboard.py` + `playtest/dashboard/index.html` | Dashboard v0 |
| `selftest.py` | Broken-build self-test |

**Exit criteria:**

- **`enter_dungeon` works.**
  - `make playtest-qualify GOAL=enter_dungeon PLAYTEST_ARGS=--freeze` passes
    **20/20** on seeds 1001–1020: first character, fair-play view, shipping
    build, 12 steps each, zero findings.
  - The frozen suite is `playtest/suites/enter_dungeon.json`, and
    `make playtest-regress` passes it 20/20.
  - The default session (`make playtest-session`) reaches the goal on seed 1.
- **A deliberately broken build is caught and replays.**
  `make playtest-selftest` builds the C64 disk with
  `-define PLAYTEST_FAULT_STACK_LEAK`. That test-only hook at the top of
  `main_loop` leaks one stack byte per pass once the first turn has passed,
  and nothing defines it otherwise. On that build:
  - the auditor files `stack: SP at command prompt $F1, expected $F2`;
  - `make playtest-repro FINDING=…` reproduces it from the level-entry snapshot
    plus the recorded key.
- **The hook changes nothing in shipping builds.** All 126 build outputs
  across C64, C128, Plus/4, Apple IIe, and CX16 are byte-identical with and
  without the hook.
- **Dashboard v0 serves the live state.** `make playtest-dashboard` serves:
  - the goal and qualification status;
  - per-worker state;
  - the live C64 screen in C64 colors (screen RAM plus color RAM);
  - the last 30 decisions with their layer and reason;
  - character results and events.
  It was checked with a headless-browser screenshot.

**Observed behavior and decisions:**

- **`enter_dungeon` barely exercises navigation.** Town generation puts the
  player one step from the down staircase. The goal mostly exercises sync,
  chargen, the auditor, and the recorder. Real navigation arrives with
  `reach_dl2`.
- **Undump resolves sites before classifying.** `Game.undump` now resolves
  the resident return sites before its first observation. Without that, a
  restored stop classified as `UNKNOWN` and the auditor learned its SP
  baseline one step late, which broke the first replay attempt.
- **Snapshots carry the auditor baseline.** The SP baseline is saved beside
  each snapshot.
- **Findings carry a replay recipe.** Each finding records its snapshot, the
  keys since that snapshot, the screen, and the observation.
  - A `game`-class finding ends the character, with outcome `finding`.
  - `bot`-class findings (`unknown_prompt`, `stall`) are logged and play
    continues.
- **Tier-matches-dlvl check deferred.** The tier ranges overlap (tier 3 is
  DL11–25, tier 4 is DL20–100), so this check needs a specification first.

**Size.** The package is now 3,618 lines:

- about 2,520 lines of runtime code, which is what counts against the
  3,500-line signpost (§5);
- 359 lines of tests;
- 739 lines of M0 measurement tooling.

### 8.3 M2 result (2026-10-21)

M2 is implemented and its exit criterion passes.

- **Goals.** `reach_dl2` (20k steps, `target_dlvl=2`) and `reach_clvl2`
  (20k steps, `target_dlvl=1`, `want_xp`) are in `goals.py`.
- **Code.** The fair-play `View` gained creature identity (glyph and level,
  for creatures already on screen), frontier and search-spot computation,
  stairs sets, and path keep-clear. The brain is v1 (§6.6). `DIRECTION` is a
  mode, added because door handling needed it.
- **Qualification.**
  - `reach_dl2`: **20/20** on seeds 1001–1020. Steps range from 30 to 3,349.
  - `reach_clvl2`: **20/20**. Steps range from 203 to 1,264.
  - Both runs were first character, fair-play view, shipping build.
  - Re-running `reach_clvl2` gives identical per-seed results, 20/20.
  - Suites frozen as `playtest/suites/reach_dl2.json` and `reach_clvl2.json`.
- **Re-qualification after the game fixes (2026-10-21).** The F-M2 fixes below
  changed the game, and three more brain rounds followed (no-food loop, known
  traps, town shopping; §6.6). All three goals were re-qualified 20/20 on the
  fixed build and re-frozen (`program_sha256` `069d41a960ea…`):
  - `enter_dungeon`: steps 53 to 65 (shopping first adds about 45).
  - `reach_dl2`: steps 79 to 685.
  - `reach_clvl2`: steps 134 to 1,475.
  - Sessions `20261021-145848`, `-145852`, `-145902`. No `unknown_prompt`.
- **Regression.** `make playtest-regress` passes all three suites (20/20
  each, session `20261021-141656`). The only findings are bot-class
  stair-scum stall notices.
- **Timeouts.** The longest single resume across all M2 play was 0.2 s wall.
  The 60 s budget and the 300-emulated-second hang limit stand.
  - The bot never uses CTRL+R auto-rest. One auto-rest from 8/21 HP ran 785
    game turns, about 104 emulated seconds.
  - A high-level character auto-resting from near zero HP could exceed 300
    emulated seconds. The hang limit must be revisited before any goal uses
    auto-rest.
- **Effort.** 12 brain-change rounds of the 15 the stop rule allows (9 to
  first qualification, 3 after the game fixes). Unit tests: 47. Runtime code:
  2,884 lines, under the 3,500-line signpost.

**Game findings (all three fixed 2026-10-21; see Status below):**

- **F-M2-1: auto-rest ignores hunger and starvation.**
  - `auto_rest_should_stop` (`core/6502/game_loop.s:2223`) stops only on full
    HP/mana, a printed message, or a scene change.
  - Worsening hunger only plays a sound (`turn_maybe_play_hunger_alert`,
    `core/6502/turn.s:50`). Starvation damage prints nothing
    (`turn_tick_hunger`, `core/6502/turn.s:310`).
  - With the compressed food scale (2,000 starting turns; Hungry→Faint in 140
    turns), one CTRL+R from low HP went Full→Faint→dead (seed 1011, old
    brain).
  - Expected (VMS Moria): resting is disturbed when hunger worsens and when
    the player takes damage.
- **F-M2-2: monsters attack twice per turn.**
  - `monster_try_step` (`core/6502/monster_ai.s:799`) attacks when its target is
    the player's square, then exits through `!mts_blocked`, which returns
    carry clear (`:1037`).
  - `monster_move_toward` (`:555`) reads carry clear as "blocked" and tries
    the next direction.
  - An orthogonally adjacent monster therefore attacks twice every turn (the
    diagonal try and the matching horizontal or vertical try both target the
    player). A diagonally adjacent monster attacks and then also moves.
  - Measured: a speed-1, single-attack Kobold applied damage twice inside one
    `monster_ai_tick` from the same monster slot. The calls came from two
    different `monster_move_toward` call sites.
  - This roughly doubles all monster melee damage. The code dates from
    `e65b714` (2026-02-11).
- **F-M2-3: a diagonally adjacent attacker across a wall corner is invisible.**
  - `monster_update_visibility_one` (`core/6502/monster.s`, LOS gate at `:1224`)
    runs `mm_los_clear_to_target` even at distance 1.
  - A monster attacking diagonally through a doorway, with walls on both
    sides, is never marked `MF_VISIBLE` or drawn. Measured: Kobold at (44,22),
    player at (45,23), flags `$01`, repeated "the Kobold hits you" with bare
    floor on screen.
  - Umoria's `los()` returns true for any adjacent square. The rule touches
    `MONSTER_STATE_CONTRACT.md` visibility, so a fix needs that contract's
    rows.

**Status (2026-10-21):**

- F-M2-1 fixed: `turn_rest_disturbed` latch, ledger TRN-007; C64
  `test_main_loop.s` t45-t46 and `test_turn.s` t30-t33.
- F-M2-2 fixed: `monster_try_step` returns carry set after attacking; C64
  `test_monster_ai.s` t57-t58.
- F-M2-3 fixed: any monster within one step is in line of sight, as in VMS
  Moria and Umoria (ledger MON-010). This supersedes the PR #46 expectation in
  `test_effects.s` Test 35; C64 `test_monster.s` t20-t22 and Test 35 cover it.
  The brain keeps its unseen-attacker check as a guard.

**Follow-ups the findings suggest:**

- Automate F-M2-2-style checks as auditor `rules` checks. For example: at
  most (1 or 2 by speed) × attack-slot attacks per monster per tick, measured
  by checkpoints on `monster_attack_player` and `monster_ai_tick`.
- Add an "attacked by something not visible" check for F-M2-3.
- Neither is built yet: both stop the emulator on every monster action, so
  their cost needs measuring first.

## 9. M0 measurement checklist

Every item is measured, not assumed, and recorded in the M0 report.

1. **Round-trip latency.** Ping, 1 B, 100 B, 3.8 KB `memory_get`, and
   pipelined batches; while stopped and while running.
2. **Emulation speed.** Mcycles/s at warp for `x64sc` and `x64`. Compare with
   and without an armed checkpoint, true drive vs virtual device, and REU on.
   Use the same town snapshot each time.
3. **Cost of game actions.** Cycles and wall time for: a plain move, a rest,
   a run, a stair transition at DL1, a tier-crossing load, and each overlay
   switch.
4. **Boot cost.** Cold boot with REU fill; title-snapshot undump time.
5. **Snapshot cost.** Dump/undump time and size with REU. Confirm the
   worker's `.d64` file on disk is not modified by undump or replay.
6. **Cycle counter.** Whether `0x31`/`0x83` expose a total cycle count. If
   not, pick a fallback (§6.7) and verify it.
7. **Replay.** Snapshot + brain state + key log reproduces the identical vsf
   (normalized) and RAM hash 10/10 under `x64sc`. A reseeded copy diverges.
8. **Longest legitimate span.** The longest stop-to-stop span over the 20k
   fuzz, at 1, 4, and 8 concurrent workers. This sets the cycle limit and
   validates the 60 s budget.
9. **Prompt coverage.** Fuzz coverage of the four modes plus `UNKNOWN`,
   including run, rest, and `input_wait_release` spans.
10. **Key feed.** The 10-key KERNAL buffer limit, the `input_modal_prepare` and
    `input_get_command` flushes, and exactly when a fed key becomes visible
    after resume.
11. **Worker isolation.** Private `.d64` copies; PID-only kill; drained output
    logs; a forced kill and restart exercised end to end.

Throughput for planning (steps/s, cycles per game turn) is taken from items
2–3 and 8. No figure from earlier attempts is reused.

## 10. Verification and repo rules

- **`make test` integration.** Only `playtest-check`'s static symbol/offset
  check is proposed for `make test`. That keeps the cost on game PRs to "update
  the table when you change a listed struct". Everything else stays in
  separate `playtest-*` targets and is advisory.
- **30 s gates.** `playtest-check` and `playtest-smoke` are ≤ 30 s gates for
  playtest code changes. Sessions and qualification runs are operational jobs,
  not verification. They run under the 60 s per-response rule (§6.7).
- **AGENTS.md amendment (applied 2026-10-20, maintainer-approved).** Without
  this, future agents would apply rule 8 to sessions and repeat F2. Text:
  - **Add to Non-Negotiable Rule 8:** "Exception: AI playtest *sessions*
    (`make playtest-session`) are long-running operational jobs, not runtime
    verification. They have no overall time limit and run until their goal is
    reached. Every emulator command and resume inside a session has a 60-second
    response timeout, after which the emulator process is killed and
    restarted. `make playtest-check` and `make playtest-smoke` remain ≤ 30 s
    verification gates."
  - **Add to the VICE escalation list:** `make playtest-smoke`,
    `make playtest-session`, and `make playtest-repro`.
- **Findings stay out of the backlog.** Findings stay under `build/playtest/`
  and are reported to the maintainer. They are never written to
  `docs/BACKLOG.md` (AGENTS operational rules), and they are never fixed
  automatically inside playtest work.
- **Nothing generated is committed.** Snapshots, traces, logs, and disk copies
  are never committed.

## 12. Directions

### 12.1 Tracks

| Track | Death | Purpose |
|---|---|---|
| **ironman** (Part I) | Permanent; the session continues with a new character | Honest results and balance data |
| **assisted** | Rewind to the last level-entry snapshot, with a per-depth-band budget R | Coverage of deep content before the bot can survive it. Results are labeled *assisted (k rewinds)*. |
| **gym** | The scenario ends | Short wizard-mode or poke-based setups, ≤ 30 s, as unit tests for brain subsystems and endgame balance |

**Rewinds must perturb.** The game and the brain are deterministic, so a plain
rewind replays the same death. Each rewind:

- writes a fresh RNG state, derived from (seed, rewind count) and logged;
- on a repeat in the same band, adds a recorded diversion directive (take the
  nearest stairs, spend escapes earlier).

Repeats in the same autopsy cluster count against R.

### 12.2 State ABI generator

This would replace the hand list (§6.2) with a generator that reads `.const`
and `.label` definitions and creature tables into `state_abi.json` keyed by
build SHA. It is adopted only when the hand list grows past about 100 entries.
KickAss `.eval`, `.for`, and macros make full source parsing fragile, so the
generator would cover only simple single-line forms and fail loudly otherwise.

### 12.3 Full brain (danger model and readiness)

- **Danger model.** Per tile and horizon: expected damage from known monsters'
  speed, attack dice, and spell/breath chance. Read from the resident tier
  records and unit-tested on hand-computed cases.
- **Readiness checklists.** These are data files that a designer can edit.
  A checklist that the game can never satisfy is a balance finding.
- **Other layers.** Town shopping driven by readiness gaps; Word of Recall
  cycles; gear scoring and identification; caster classes.
- **Balrog hunt.** `pick_creature_type` (`core/6502/monster.s:645`) is uniform over
  creatures with `cr_level ≤ dlvl`. Tier 4 has 57 rows, and the Balrog is the
  last at level 100, so each eligible spawn at DL≥100 is the Balrog about 1
  time in 57. Other spawn paths (summons in `core/6502/monster_magic.s`,
  `core/6502/chest_summons.s`, special rooms) need checking. The plan is to
  stair-scum DL100+ with detection until a `B` is known, then run a
  pre-computed fight plan validated in gyms.
- **Goal note.** The `kill_balrog` goal requires clvl 40 *and* the kill. The
  clvl 40 condition is the maintainer's goal. The game itself sets
  `GAME_FLAG_WINNER` on the kill alone (`core/6502/combat.s:1304`).

### 12.4 Later goal ladder

After M2, goals are added one or two at a time, each with qualification seeds,
a step budget, and a frozen suite. A likely order:

1. `reach_dl5`
2. `clvl10`
3. `reach_dl10`
4. `first_recall_cycle`
5. `reach_dl20`
6. `clvl25`
7. `reach_dl40`
8. `reach_dl50`
9. `clvl35`
10. `reach_dl100`
11. `balrog_seen`
12. `kill_balrog`

### 12.5 Full dashboard

Possible later views:

- a milestone ladder;
- a known-map view with a danger heatmap;
- progress curves across bot versions;
- death and stall clusters with autopsies;
- findings with repro commands;
- per-depth balance tables;
- the class/race matrix.

The server technology is chosen when these views are actually built.

### 12.6 Class/race matrix

`race_class_flags` (`core/6502/tables.s:99`) allows 31 race/class combinations:

| Race | Classes |
|---|---|
| Human | Warrior, Mage, Priest, Rogue, Ranger, Paladin |
| Half-Elf | Warrior, Mage, Priest, Rogue, Ranger, Paladin |
| Elf | Warrior, Mage, Priest, Rogue, Ranger |
| Halfling | Warrior, Mage, Rogue |
| Gnome | Warrior, Mage, Priest, Rogue |
| Dwarf | Warrior, Priest |
| Half-Orc | Warrior, Priest, Rogue |
| Half-Troll | Warrior, Priest |

Half-Troll Warrior is first. Each class capability (prayers, spells, missiles,
stealth) is a separate work item, followed by ladder runs for every
combination.

### 12.7 Other platforms

The brain, model, goals, and recorder are platform-neutral, reading 6502 shared
structures (`core/6502/`) or the parallel Z80 ABI (`core/z80/`, `z80_state`).
The map size is a platform layout
constant (`hal_layout_map_cols/rows`): 80×48 on C64, Plus/4, and Atari 8-bit;
198×66 on C128, Apple IIe, CX16, BBC Master 128, and CP/M 2.2 (Z80). The
backend interface (`playtest/moria_playtest/ports.py`) handles all eight ports:

| Platform | Backend | Key / state / screen notes |
|---|---|---|
| C128 | VICE binary monitor (`x128`) | VDC 80-col screen; banked reads (load `C128_MEMORY_CONTRACT.md`) |
| Plus/4 | VICE binary monitor (`xplus4`) | TED screen base; its own layout assertions |
| Apple IIe | MAME Lua plugin with a socket | Map in aux RAM (`$0800-$3B0B`); interleaved text pages; ROMs via `A2ROMS` |
| Commander X16 | `x16emu -testbench` | No breakpoints or snapshots; the existing `input_get_key_testbench_resume` sync pattern; map in banks 1–2 |
| Atari 8-bit | MAME Lua plugin (`a800xl` / `a130xe`) | `PORTB` banked high RAM, `SIOV`, ROMs via `ATARI8ROMS` |
| BBC Master 128 | MAME Lua plugin (`bbcm`) | `LYNNE`/`ANDY`/Sideways RAM, Mode 0, ROMs via `BBCMROMS` |
| CP/M 2.2 (Z80) | `tools/cpm_runner --control` (`cpm.py`, stdio JSON) | Zero sockets, zero external ROMs; `z80_state` pinned at `0x6A00`, `'M8SK'` stack canary at `0x8C00`, 80×24 shadow + `MAP_BASE` `0x9D00–0xD00B` |

### 12.8 Capacity (inference)

A win might take hundreds of thousands to a million agent steps. Planning
numbers come only from M0 measurements. Workers start at 4. Scaling to 8, 16,
or more is decided from the M0 item 8 contention measurements.

### 12.9 Non-goals

- Reinforcement learning and behavior cloning. If tuning is ever needed, the
  first step is black-box tuning of numeric thresholds.
- An LLM in the turn loop. Offline summarization of findings is fine.
- Bot hooks in the product binary.

## 13. Maintainer decisions (2026-10-20)

1. **Time limits.** Sessions are unlimited and run until the goal is reached,
   with a 60 s timeout on every emulator response. One exception since
   2026-11-07 (maintainer: "address 1-5", item 4): the first key after a C128
   snapshot restore gets 8 s more per 10^9 of the snapshot's CPU cycles
   (`Port.undump_catch_up`, `Game.catch_up`). VICE 3.10 has no VDC snapshot
   module, so x128's VDC raster alarm replays every line from the new
   process's clock to the snapshot's before the monitor answers: measured
   4.8-5.8 s per 10^9 cycles, 822 s for a 107,155-step main-queue game
   (141.5 x 10^9 cycles), which the 60 s rule had killed every time.
   - **1a.** Goals are defined by the test system. The initial batch is
     `enter_dungeon`, `reach_dl2`, and `reach_clvl2`. No more goals until
     these work. The DL-before-clvl order is the author's choice.
   - **1b.** Goals 1–3 are kept even though the old bot reached them by
     cheating; they are bring-up for the honest stack (§1).
2. **Fair play.** The fair-play view is the default. Privileged state goes to
   the auditor only.
3. **Wand of Lightning hack.** Repaired and merged separately (3d8 per VMS
   Moria `wands.inc`; `test_wands_staves.s` Test 8).
4. **First character.** Half-Troll Warrior first. Other classes and races are
   separate items building toward the matrix (§12.6).
5. **Code location.** Top-level `playtest/`; outputs in `build/playtest/`.
6. **Prior worktrees.** Left in place and ignored.
7. **AGENTS.md.** The rule-8 carve-out and escalation-list additions in §10
   are approved and applied to `AGENTS.md`.
8. **Dashboard.** A minimal dashboard ships in M1 (§6.9). The full dashboard
   is Part II.
9. **Qualification.** Qualification has a per-goal step budget so it can fail,
   plus project stop rules (§8).
10. **Size signpost.** About 3,500 lines of runtime code through M2, with
    tests and M0 measurement tooling excluded. It is a warning to pause and
    check for sprawl, not a hard stop (§5).

## 14. M3 — Human Warrior Bring-Up (2026-10-21 to 2026-10-22)

Round-by-round telemetry logs were trimmed after v2.1.0; durable decisions and
contract provenance referenced by code and ledgers remain below.

### 14.3 Brain rounds (summary)

Any-glyph monster inspection via look (round 1), depth readiness `dlvl <= clvl`
(round 2), food resupply (round 3), exhausted-level descent (round 4; item 4:
learning dungeon features by observation remains in `docs/BACKLOG.md`), threat
memory & stationary-monster avoidance (rounds 8–9), fear handling (round 10),
lantern/oil reserve (round 13), and combat/retreat tuning (rounds 15, 18, 20).

### 14.5 HP regeneration overflow finding

Identified the CON `18/xx` `regen_rate` table overrun and fixed HP regen to VMS
16.16 fixed-point (`TURN_RENDER_CONTRACT.md` `TRN-009`).

### 14.6 Maintainer decisions (2026-10-21)

- **Item 5:** Qualification bar set to **`16/20`** per goal (20/20 was brittle).
- **Item 7:** Strict fair-play boundary — the bot reads only what the screen and
  normal UI expose (no privileged game-memory cheating).
- Runtime size signpost extended to ~5,000 lines of Python for M3+.
- Directed monster spell/saving-throw parity fixes (`MON-011`).

### 14.7 Monster spell & saving-throw parity

Confirmed VMS monster wound/blind/confuse/fear spells and player saving throws
(`MONSTER_STATE_CONTRACT.md` `MON-011`).

### 14.9 M3 exit criterion met (2026-10-22)

Met at `16/20` on `reach_dl5` and `clvl5`; suites frozen.

### 14.10 Game defects found in M3

Item 3 surfaced the stranded overlay bug on level-up mana recalculation,
resolved by deferring magic recalc to `main_loop` (`TURN_RENDER_CONTRACT.md`
`TRN-008`). Other crash repros were captured in `playtest/moria_playtest/smoke.py`.

## 15. M4 — Deep Survival & Combat Parity (2026-10-22 to 2026-10-24)

### 15.2 Baseline & paralysis / fear findings

Poltergeist fear deaths drove VMS fear-attack saving-throw parity (`MON-012`);
paralyzing-mushroom infinite re-paralysis drove the last-paralyzed-turn fix
(`TRN-011`).

### 15.3 Brain rounds (summary)

Stationary hazards, fast-attacker retreat, unseen-attacker tracking, and
Word of Recall return-to-town logic.

### 15.4 Game changes during M4

Aligned poison damage by `con_adj` (`TRN-010`), monster random movement rolls
(`MON-013`), and acid armour halving (`MON-015`).

### 15.5 Round log (summary)

Resolved missing-lantern oil loops, two-tile oscillation, store identification,
and sealed-pocket recall escapes across 44+ diagnostic rounds.

### 15.6 M4 result (2026-10-24)

Exit criterion met on `clvl10` and `reach_dl8` (`>= 16/20`).

### 15.7 M4 lessons

Documented Word of Recall as the reliable escape from sealed pockets.

## 16. M5 — Every Race and Class at M4 (2026-10-24 to 2026-10-27)

### 16.1 Decision & bars

31 race/class combinations evaluated on `clvl10` and `reach_dl8`: `>= 16/20`
(amended 2026-10-27 to `>= 10/20` for Mages and Priests).

### 16.2 Stages & C128 backend scheduling

Staged across M5a (Warriors), M5b (Paladin/Priest), M5d (Rogue/Ranger), M5e
(Mage), and M5f (other races). C128 backend moved out of M5 to M6 (2026-10-26).

### 16.4 Maintainer decisions (2026-10-24)

- **Item 1:** Non-default character suites include the character slug in suite names.
- **Item 3:** Cast layer (`playtest/moria_playtest/magic.py`) implements only the spells/prayers needed by goals.

### 16.8 M5a freeze (2026-10-25)

All Warrior races met and frozen.

## 18. M5d — Rogue and Ranger (2026-10-26)

### 18.2 Game questions surfaced

Drove VMS/Umoria ranged missile range, distance penalty, launcher multiplier,
and missed-shot landing parity (`MONSTER_STATE_CONTRACT.md` `MON-018`).

## 20. M5f — Remaining Races (2026-10-26 to 2026-10-27)

### 20.5 Freeze (2026-10-27)

All 62 of 62 race/class goals frozen.

## 21. M6 — Cross-Port Backends (2026-10-27 to 2026-10-28)

### 21.2 Workable bar & suite naming

Primary set (`clvl5`, `reach_dl5`) across each port; suite names carry the port
prefix while C64 suite names remain unchanged.

### 21.3 Backends

Platform descriptors in `playtest/moria_playtest/ports.py`, MAME bridge
(`mame.py` / `mame_bridge.lua`), and `x16emu` bridge (`x16.py`), later expanded
to all 20 targets (incl. `vic20`, `vic20-p3`, `cpm`, `cpm8080`).

### 21.4 Coverage map

Dashboard `/api/ports` tracks primary character coverage across each port.

### 21.5 M7 and after

Transitioned from 40-seed batches to the continuous queue (`§23`) and shared
compendium generator.

### 21.10 M6 met (2026-10-28)

All original 7-port goals frozen (`70/70`); aligned upstream stair counts
(`DGN-016`) and BBC Master held-key probe.

## 22. Disk scenarios: `make playtest-disk` (from 2026-10-30)

M6's Plus/4 round filed two `stack` findings (`SP at command prompt $F0,
expected $F2`). Both were a silent restart: going up from DL1, the KERNAL
LOAD of `4.GEN` missed the drive's handshake (ST `$43`, drive status `00`),
`overlay_load` failed, and `level_change_generate_current` jumped to
`entry_main`, losing the character. The same LOAD repeated succeeded. The
game now repeats a failed disk load (`asset_load_retry`, every port's
overlays, tiers and recall strings), and this queue keeps the disk paths
honest.

**What it is.** `make playtest-disk PORT=c64|plus4|c128 [SCENARIOS=a,b]`
(`playtest/moria_playtest/disk.py`) runs a fixed list of scenarios, each
on its own VICE with its own drives and media, in 3–15 s each. The bot
plays a character where one is needed (`enter_dungeon`), then scripted keys
drive Disk Setup, saving, loading and the failure paths through the real
UI. Results are checked against the game (the player record with the
zero-page fields `player_sync_from_zp` copies, the pack) and the disk
images themselves (`c1541 -list`/`-read`). It exits non-zero on a failure,
an error, or an expected failure that passed.

**How the media and faults work, and the VICE behaviour behind it:**

- Images are attached through VICE's text remote monitor (the binary
  monitor has no attach). The connection stays open and is never sent `x`:
  either `x` or closing it made VICE resume the CPU at later checkpoints by
  itself, so the harness saw stops whose CPU had already run on.
- Write protection is VICE's `AttachDevice<n>d0Readonly`: file permissions
  cannot do it, since `tools/isolated.sh` runs us as root in a user
  namespace. `ViceMonitor.resource_set` sent integers as decimal text
  (0 arrived as 48); it sends them little-endian now, which also makes
  `m0.py`'s `Drive8TrueEmulation=0` take effect.
- True drive emulation writes a disk's tracks back to the file only on
  detach, so images are detached and reattached before they are read.
- A load fault renames the requested file at `hal_asset_load_prg_header`
  (its first character becomes `!`), so the drive itself answers FILE NOT
  FOUND; the next call restores it. Code is not patched: the emulator has
  already fetched the opcode at a stop.
- The C64 runs these with its REU off (`+reu`), or overlays never come from
  disk. The C128 serves overlays from its Bank 1 cache regardless; its disk
  load on the way to town is the cold chest overlay (store restock).

**Scenarios** (each port; `x` is an expected failure, a known defect;
2026-10-31, every port as expected: C64 18/18, Plus/4 19/19, C128 18/18):

| Scenario | What it checks | C64 | Plus/4 | C128 |
|---|---|---|---|---|
| `save_resume` | first save to a blank drive-9 disk (initialize it), resume: the same character | pass | pass | pass |
| `save_overwrite` | save over slot 1 after playing on; the newer game loads | pass | pass | pass |
| `decline_init` | initialize declined: nothing written; then accepted | pass | pass | pass |
| `foreign_disk` | another program's disk as the save disk: its files survive | pass | pass | pass |
| `unformatted_disk` | a never-formatted disk fails cleanly; a good one then works | pass | pass | pass |
| `program_drive_as_save` | drive 8 picked as the save drive: the Program Disk is refused, unwritten | pass | pass | pass |
| `write_protected` | "Disk is write-protected."; the image is unchanged | pass | pass | pass |
| `full_disk` | the drive's answer named ("Disk is full." for 72); slot 1 survives a failed overwrite | pass | pass | pass |
| `load_empty_slot` | an empty slot starts no game | pass | pass | pass |
| `swap_save_resume` | one drive: swap to the save disk and back, save and resume | pass | pass | pass |
| `program_disk_as_save` | one drive: the Program Disk left in is refused | pass | pass | pass |
| `quit_confirm` | SHIFT+Q asks first: N plays on with no turn taken, Y quits | pass | pass | pass |
| `load_retry_town` | one failed load on the way up to town is repeated; play goes on | pass | pass | pass |
| `load_retry_resume` | one failed load while resuming is repeated (not the C128: its own runtime loader) | pass | pass | — |
| `status_retry_resume` | the program-disk check's status read cut short while resuming: asked again with a fresh OPEN | — | pass | pass |
| `status_lost_save` | saving over a slot, the file check's status read and the one after the write cut short: the check asks again ("Overwrite?" still shows), the save reports an error, and the game it wrote loads | pass | pass | pass |
| `status_lost_protected` | saving to a write-protected disk with the status after the write cut short: still a failure, never "saved" | pass | pass | pass |
| `status_retry_slot` | each slot's status read cut short in the save-slot list: asked again, the saved game is listed and loads | pass | pass | pass |
| `load_fail_town` | a load that keeps failing asks for the program disk by name; a key tries again and the game goes on | pass | pass | pass |

The dashboard's "Disk scenarios" panel (`/api/disk`) shows each port's
latest full run from the `summary.json` every run writes as it goes.

**What the queue found, 2026-10-30:**

- Fixed: a failed save named no cause on the C64 (`Disk error!`), and on
  every Commodore port for a write the drive refused mid-stream. The save
  path now asks the drive, and the status readers clear the KERNAL's
  channels first: without that the JiffyDOS Plus/4 KERNAL hung in CHKIN
  after a full disk. Found by `full_disk`.
- Fixed: `SHIFT+Q` quit with no confirmation; it asks "Do you really want
  to quit? Y/N" (Umoria's wording), as FEATURE_MAP says. Type-ahead is
  dropped first on every port (a buffered `y` is a move); any key but Y
  plays on as Umoria's `get_check`, and the question is cleared.
- Fixed: disk loads that bypassed the retry (winner retirement, the C128
  boot preloads and runtime payloads, the Apple IIe play slot, the Atari
  title and banked payloads).
- Fixed (2026-10-30): a load that never succeeded restarted the game, and on
  the C64 crashed into the KERNAL warm start. Required loads (overlays,
  tiers, the recall strings, winner retirement, the Apple IIe play slot) go
  through `asset_load_required`: when every attempt fails it shows "Insert
  program disk", the file's name and "Press any key", then tries again.
  The C128 cache preloads (a miss loads from disk later) and the Atari's
  `ATARI.BNK` (it brings the prompt) keep `asset_load_retry`; the C64 REU
  and Atari 130XE preloads ask too (a skipped REU stash was read back
  later as if it were there).
  `load_fail_town` now passes on all three ports.
- Fixed: under the JiffyDOS ROMs the Plus/4 `save_overwrite` resume showed
  a spurious "Insert program disk" every time once this round's code moved:
  the program-disk probe's command-channel read came back `X` with ST `$42`
  (read timeout) while drive 8 held "00, OK". The byte was lost on the bus:
  drive 8 was in its disk-controller IRQ (`$F9D9`) as the transfer began,
  which the stock ROMs tolerate. Any code shift moves where that lands, so
  the program-disk check now asks again with a fresh OPEN (up to three
  times) when a read times out before any digit came; rereading the channel
  only goes on mid-message (2026-10-31). `status_retry_resume` loses the
  probe's read on purpose; it fails without the retry. Same family as the missed LOAD handshake in
  docs/BACKLOG.md.
- Room: the C64 had no bytes for the retry, the save causes and the quit
  prompt. Its boot-only REU detection moved into the init-only tail past
  `program_end` (`REU_DETECT_EXTERNAL`, as the other REU loaders), and the
  new messages are compressed; the C64 ends at `$BEEB`, below the `$BF6E`
  it had before.
- A 1541 filled to 0 blocks free answers `67 ILLEGAL TRACK OR SECTOR, 36`
  (its search runs past track 35), not `72`; `full_disk` leaves 12 blocks
  (fewer than any port's save), and judges the message by what the drive
  said. Emulators now die with the process that started them
  (`launch.die_with_parent`).

**Sessions.** A playtest character reads `asset_load_retries` at each level
entry and files a `load_retry` finding (class `game`) when it moved, so a
drive that needed a second try shows without ending the seed.

**Extended across MAME, X16, Hall of Fame, and required boot loads:**
`make playtest-disk` also covers Apple IIe (`moria8-apple2.po` / `flop2` via ProDOS `ac`),
Atari 8-bit (`moria8-atari8.atr` / `flop2` via SIO `$0303` writeback capture), BBC Master
(`moria8-bbcmaster.ssd` / `flop2` via Acorn DFS catalog helpers), and Commander X16
(HostFS `-fsroot`), plus `hof_death` / `hof_retire` (`MH\x01` binary verification across all
7 disk/HostFS ports) and `boot_load_fail` (missing required-asset prompt + recovery on C128,
Apple IIe, Atari 8-bit, BBC Master, and CX16).

## 23. M7: the continuous queue and the deep game (defined 2026-10-31)

### 23.1 Decision

The maintainer defined M7 on 2026-10-31, after M6 and the disk work of §22.
It has two halves:

- **A continuous playtest queue** that keeps the game playtested as part of
  continuous integration. It is built for good: it outlives M7, and its goal
  changes with the milestone (M7's now, M8's next).
- **The deep game:** one game per seed to character level 25 and dungeon
  level 30, with spells, prayers and ranged weapons in use, and what is
  learned written up as a strategy for each race and class.

M8 is killing the Balrog and winning the game (§23.9). More milestones may
go between them if needed; the maintainer does not expect any.

M7 runs on the C64 only. The queue is built for every platform, but the
other six join when the maintainer says they are ready for the smoke test
and the continuous queue, with the M7 goal or a lighter one, decided then.

### 23.2 Exit criterion

M7 is met when all of these hold, on the C64:

1. **The deep goal, every combination.** Each of the 31 race/class
   combinations (§12.6) has at least one character, played by the queue, that
   reached clvl 25, at any depth (the maintainer, 2026-11-02: "Drop the
   dungeon level goal, that one is irrelevant. The character level goal is
   the main one"; until then also DL 30 in the same game; the epoch's
   earlier runs were recounted by it). A success counts within the
   current epoch (§23.10): when game fixes change what a run means, the
   maintainer starts a new epoch and the count restarts (2026-11-01: the
   five successes before the monster-data fixes do not count); the grid
   shows the commit each success was reached on.
   (Not a 16/20 bar: once is enough, as one character this deep is rare at
   first.)
2. **Spell and prayer coverage, pooled per class.** For each casting class
   (Mage, Rogue and Ranger spells; Priest and Paladin prayers), every spell
   or prayer the class can learn before clvl 25 has been cast successfully,
   and its effect checked, in some run of that class. A spell learned at
   clvl 25 itself comes as the game ends and is not counted (the
   maintainer, 2026-11-05).
3. **A strategy guide.** A strategy for each of the 31 combinations is
   published on moria8.org (§23.7).
4. **The queue in service.** The queue runs unattended following
   `origin/main` (§23.4), and the dashboard shows the difficulty ratings and
   the feature grid (§23.6).
5. **No regressions.** All frozen suites still pass (§7.2).

**Met 2026-11-05 (maintainer).** All 31 combinations reached clvl 25 on
the C128 main queue (epoch `2026-11-04-c128-catalog`; the last, the Gnome
Mage, in run `20261105-104425-main-c128-gnome-mage-30402158`), which the
maintainer took as M7 reached. Of the rest, spell coverage was complete but
for two Paladin prayers (Earthquake, Sense Surroundings); the strategy
guide, the queue following `origin/main` and the frozen-suite run stay where
they are, and further coverage comes with the next milestone.

Delivered in M7 but not exit gates themselves: the ranged policy and its
usage report, the `x` weapon swap, and the compendium generator and
tactics (§23.7).

### 23.3 The goal: one game per seed

M7's goal plays one continuous game per seed, as a player does (the
maintainer, 2026-10-29: "it should be the same game, no?"). The M3-M6 goals
and their frozen suites stay as they are, one game per goal.

- **Success:** the character reaches clvl 25, at any depth (2026-11-02;
  until then it also had to have stood on DL ≥ 30). Depth stays the way to
  the experience: the policy below still takes it down.
- **Milestones** are recorded as they are reached: clvl 5, 10, 15, 20 and
  25; DL 5, 8, 10, 15, 20, 25 and 30; the first Word of Recall trip.
  Milestones within one game are correlated: they are progress, not separate
  results.
- **One policy:** gain levels while weak, go down when ready, replacing the
  goal-specific policies for this goal. Ready is three character levels over
  the depth; for Mages five from DL10 (2026-11-05: the last open
  combinations were Mages dying at clvl 15-22 three over the depth).
- **Failure:** the character dies; the step budget runs out; a harness error
  or hang (emulator crash, timeout, exception); or a game finding (a stack,
  invariant or `unknown_prompt` finding, also filed as a finding).
- **Step budget:** 2,000,000 steps to start. Once successes exist it
  becomes 3× the steps of the slowest success, never below 750,000
  (`budget_floor` in `playtest/queue.json`; the maintainer, 2026-10-31: 3×
  the first success, 502,428 steps, cut off slow characters still surviving
  on DL17-19).
- **No level, no game:** a game that goes 150,000 steps without a character
  level ends there as a budget-out, with a `no_level` finding
  (`Goal.level_steps`, `session.LevelWatch`; 2026-11-04). In run K no game
  that reached clvl 25 went more than 97,318 steps between two levels, while
  its six budget-outs played 170,000-760,000 steps after their last.

### 23.4 The continuous queue

- **Items.** One item per race/class combination per platform: 31 per
  platform, each with the queue's goal. In M7 only the C64's are active.
- **Order.** A worker takes the head of its platform's queue. A run that
  succeeds goes to the back. A run that fails goes to the head to be
  retried, up to 3 times in a row (tunable); after that it goes behind the
  other combinations still without a success, ahead of those with one
  (2026-11-04: M7 needs each once), marked "struggling" on the dashboard
  until it succeeds, so one weak combination cannot hold a worker forever.
- **Parallel runs (2026-11-04).** When the head of the queue has succeeded,
  every combination without a success is in flight already; a free worker
  then plays another run of the one of them with the fewest runs playing, up
  to `parallel_cap` at once (3 by default; 12 in `playtest/queue.json` once two combinations were left), rather than replay a success. A parallel
  run counts like any other (runs, best, success) but leaves the item's
  place in the order to the item's own run. With ten combinations left,
  14 of 24 workers had been replaying successes.
- **The build queue (maintainer, 2026-11-05).** Beside the main queue, one
  run at a time on every port, of the branch's newest commit, so each port
  is played as it changes. Each port plays all 31 combinations in table
  order, whatever each run's outcome, at a short goal (`clvl10`, its
  budget scaled by the port's map area): once per build, then it waits for
  the next build (maintainer, 2026-11-08: "it should just be after coverage
  is complete, until the next build"). A new build starts again from the
  first combination.
  Its runs count only in its own state; they move nothing in the main or
  Balrog queues and are not rated.
- **Seeds.** Every run draws a new seed, recorded with the run (with the
  commit and build) so that any run can be replayed exactly. A retry tests
  the combination again, not the same dungeon.
- **Workers.** One total worker budget, 24 to start (the machine has 32
  cores), tunable. The minimum is one worker per active platform; in M7
  all of them play the C64.
- **The build it plays.** The queue runs from this working tree
  (`moria8-playtesting`), game and bot alike. When `origin/main` moves it
  fast-forwards and rebuilds, but only when the tree is clean and its
  commit is contained in `origin/main`; otherwise it keeps playing the
  current build, and the dashboard shows that it is behind. Runs in flight
  finish on the build they started with. Every run records its commit and
  whether the tree was dirty. (The maintainer configured this fast-forward
  for the service, 2026-10-31; it does not authorize agents to pull or
  commit.)
- **Control.** A long-running service (a systemd user unit, as the
  publisher is, §6.9) reads a config file: total workers, the minimum per
  platform, active platforms, the goal and the retry cap. A make target
  submits and cancels subqueues. The public dashboard stays read-only.
- **Retention.** A compact record of every run is kept for good: the
  combination, platform, seed, commit, outcome, steps, milestones reached,
  cause of death and feature counts. Full traces and snapshots are kept 14
  days (tunable), then deleted.

### 23.5 Subqueues: side sessions

Other playtests run beside the main queue, independent of it: smoke-testing
a change, an A/B round, the frozen suites before a brain change is merged.

- A **subqueue** is named and one-shot: its own goal and its own list of
  items (combinations × platforms × seeds). It drains once, reports its
  result on the dashboard, and ends.
- Subqueues borrow workers from the main queue's budget. The main queue
  shrinks toward its minimum (one worker per active platform) and grows back
  when they finish.
- A subqueue's runs never move items in the main queue or count toward its
  goal.
- The frozen suites stay the gate for brain changes (§7.2, §7.3): they run
  as a subqueue before a change is merged. The main queue measures progress
  toward M7; it does not gate merges.

### 23.6 Dashboard

The dashboard (§6.9) shows both activities:

- **The queue cycle** comes first: a grid of the 31 combinations by platform,
  each cell with its last result, streak, the "struggling" mark, the deepest
  milestone reached and the commit of its success; how far the cycle has
  gone; the build being played and whether it is behind `origin/main`.
- **Subqueues:** a strip of the active ones, each with its goal, progress
  and, when drained, its result.
- **The feature grid:** spells and prayers cast per class with the gaps
  against criterion 2; ranged shots and kills per class; items used and
  identified, creatures met and killed, traps, stores and recall trips.
- **Difficulty ratings** per combination (§23.7).
- The live screens and the focus view stay. The M5 and M6 grids and the
  earlier rounds move to a history view.

### 23.7 Game and bot work

- **Ranged weapons.** A policy by class missile skill (the class tables):
  Rangers and Rogues certainly, Warriors and Priests where the numbers say
  so; Mages keep to spells. The bot buys and carries a launcher and
  ammunition and fires them tactically. The dashboard reports shots and kills
  per class. Not a pass/fail bar of its own.
- **The `x` weapon swap.** In Moria8, as in VMS, a launcher is wielded in the
  weapon slot, so a Rogue or Ranger spends a turn each way switching between
  bow and melee weapon. The VMS secondary weapon slot and `SHIFT+X` swap
  shipped on every port (2026-10-31); the bot keeps its melee weapon or launcher
  there.
- **Spells and prayers.** The bot learns and casts each spell or prayer
  where it is useful, and each cast's effect is checked (criterion 2).
  Spells whose effect is not seen yet are tried least cast first, the
  cheapest among equals (2026-11-05: cheapest first, a Paladin tried Cure
  Light Wounds at full HP 308 times and never reached Earthquake).
- **Wands and staffs (2026-11-04).** Identified wands and staffs are kept;
  the Magic Shop sells the best attack wand the gold allows (Frost,
  Lightning, Stinking Cloud) and a Staff of Teleportation, from gold beyond
  the gear reserve. An attack wand is aimed (`a`) at a creature in line that
  is too strong for melee, dangerous, or met while hurt, and by a caster
  without the mana for a spell; the Staff of Teleportation (`z`) and the
  Wand of Teleport Away are the escapes when one is grave or nothing else is
  left. Charges are counted from purchases, pick-ups and the pack list.
- **Found items and identification (2026-11-04).** Potions, scrolls, wands
  and staffs in view are picked up (useful known ones and unknown flavours
  alike); found Cure potions, Phase Door and Word of Recall are counted as if
  bought. An unknown potion or scroll is tried (drunk or read) with nothing
  in view, HP at 90% or more, not blind or poisoned, as a player learns them
  early. An unknown wand or staff is identified with the Identify spell or a
  Scroll of Identify ("This is a ..." names it), then kept and used. Rings,
  amulets and found armour and weapons are not handled yet.
- **Casters out of mana (2026-11-05).** Most mid-game Mage deaths came at
  1-2 mana. A caster under a quarter of its mana rests with nothing in view,
  even just after a close call, instead of exploring on. A Phase Door that
  lands back in contact within 30 steps is no escape: the next one is
  Teleport Self (a level-21 Mage cast Phase Door 30 times in a Vorpal Bunny
  swarm on DL17 and died with Teleport Self known). Out of mana where
  danger forbids resting, it leaves the level rather than explore (a Gnome
  Mage explored back into a Guardian Naga three times). An attack spell at a
  breeder leaves half the mana for that escape: Mages had spent theirs bolt
  by bolt on Huge White Bats and Vorpal Bunnies as they bred. Being hit
  counts as contact for a losing heal, and makes the escape due, with
  nothing seen beside: a blinded Mage healed 13 times among a Magic User's
  summons until its mana was gone.
- **Poison (2026-11-05).** From level 10 on the deep goals two Potions of
  Neutralize Poison are carried, the cure that needs no mana: drunk when
  poisoned below 60% HP with no cure castable and nothing beside (the next
  bite poisons again). Black Mamba poison stacks bite by bite, and Gnome
  Mages at 1 mana drained to death after the fight. Cure, Neutralize and
  Slow Poison are not tried for their effect unpoisoned.
- **Stationary creatures (2026-11-05).** Walking away counts a creature
  that never moves as the slowest of all: a step out of a mold's reach
  that comes no nearer anything else is taken. A level-26 Gnome Warrior,
  too afraid to strike, searched beside a Green Mold until it died.
- **Difficulty ratings.** Survival, median level at death and the share of
  early deaths, each rated Easy to Very Hard per combination, computed from
  the queue's continuous runs instead of the 40-seed batches §21.5 planned.
- **The compendium generator and tactics,** as §21.5: one shared generator
  for the website's monster compendium and the bot's `knowledge.py`, then
  the missing tactics one at a time.
- **Strategy heuristics.** Learn from the runs what makes a character of
  each class succeed at each level: stats, equipment, spells, how fast to go
  down, what kills it. The result is a strategy for each of the 31
  combinations, published for players on moria8.org beside the monster
  compendium, with the evidence (runs, rates, causes of death) summarized
  in this document.

### 23.8 Order of work

1. The queue service, subqueues and dashboard, on the C64 with the M7 goal
   and its milestones, so that every later change is measured.
2. A baseline of every combination.
3. Bot rounds toward clvl 25 and DL 30: spells and prayers, ranged weapons
   and the `x` swap.
4. The difficulty ratings, the feature grid and the compendium generator.
5. The strategy guide.

### 23.9 M8: kill the Balrog and win

The M8 bot achieved full Balrog kills across sustained queue runs after
adding gear-scoring, spell/prayer management, sealed-pocket breakout
(Earthquake/Phase Door), and endgame preparation logic. Verbose
round-by-round session logs were trimmed after v2.1.0.

### 23.10 The queue as built (from 2026-10-31)

The continuous queue runs on `clvl10` (`playtest/moria_playtest/queue.py`)
under systemd:

```ini
Description=Moria8 continuous playtest queue (docs/AI_PLAYTEST_DESIGN.md §23.4)
```

It continuously executes seeded runs across the **18 configured targets** in
`playtest/queue.json` (incl. `vic20`, `vic20-p3`, `cpm8080`, `c128-256k`,
`c128-vdc64k`; `cx16` and `cpm-c128` run in `playtest-gate`'s 20 registered
targets), stores carried-build receipts in `BuildQueue`, and publishes dashboard
updates to `playtest.moria8.org`. See `playtest/moria_playtest/{queue,gate,ports}.py`
for authoritative implementation details.

### 23.11 A/B results

Historical A/B experiment logs are run via `make playtest-ab` and stored
outside the repo under queue artifacts; verbose Oct–Nov 2026 tables were
trimmed after v2.1.0.

### 23.12 Post-Balrog evidence and controlled scenarios

The historical campaign proved that the enrolled characters could win after
checkpoint handovers. It did not establish fresh-start win rates, qualification
of the current game/bot pair, or complete feature coverage. Report those claims
separately. Enrollment includes every legal combination; historical winner
latches remain intact while exact-build and fresh-start evidence is counted.

Item evidence preserves catalog and ego IDs and the catalog fingerprint. A
selection is an attempt; consumption, charge expenditure, and equipment changes
are observations, not proof of the item's effect. Spell counts subtract inherited
checkpoint ledgers. Controlled scenarios have their own provenance and never
qualify as natural Balrog wins. Interrupted runs retain flushed traces and item
evidence, and throughput measures only work performed in this process.

Change record for controlled coverage scenarios: scope is the Python harness
and documentation, with no production gameplay, RNG algorithm, layout, banking,
or ownership changes. Fixtures resolve running-build symbols, keep monster-table
and map occupancy consistent, and dispatch through real command/modal prompts.
Monster deletion cases check matching/nonmatching records, the last slot,
occupancy, XP, and winner state; turn cases check modal return and timer state.
Memory-layout, assembly byte/cycle budgets, and production rendering changes are
N/A because no game sources change. Unit tests protect evidence provenance;
bounded emulator scenarios provide port-specific production-path evidence.
Failed scenarios retain observations but cannot publish verified effects.

Run a controlled case with the same frozen game artifacts the queue uses:

```sh
timeout 30s tools/isolated.sh env PYTHONPATH=playtest python3 -m moria_playtest.coverage_scenarios c64 build/coverage-example --build BUILD_ID --case spells
```

Use a new output directory each time. CP/M uses stdio and needs no isolation
wrapper. Cases are `invulnerability`, `spells`, `interactions`, `devices`,
`ranger-spells`, `rogue-identify`, `priest-prayers`, and `paladin-holy-word`.
To retain evidence in the dashboard, put the output beneath
`var/moria8/scenarios/`. The results record the source build and catalog hash;
spell and item tables distinguish controlled evidence from natural runs.
The initial bounded checks cover C64, C128, and CP/M; this is not an all-port
or cartridge qualification claim.

Preparation telemetry counts shop/restock decisions, actual store entries, and
completed DL1-to-town restocking trips by the missing supply. A step toward a
store is not another store visit. Counters reset at process handover and appear
in live status and completed-run features; traces include current/max mana.
Use those measurements before reducing safety reserves. The final historical
Priest run spent roughly 79% of decisions shopping/restocking, with 233 shallow
returns; that cost alone does not prove a broken loop.

The Priest Orb budget remains an optimistic attack-resource estimate: it does
not share mana with healing, resistance upkeep, escape, or hostile mana drain.
An independent simulation/replay comparison must account for Holy Word's
healing and protection before replacing readiness with a turn cap. This change
does not claim that the observed kit was impossible, or alter readiness on
that unproven premise. Remaining coverage work includes device immunities,
monster recall/lore transitions, rejected haggle offers, durable high-score
reload, and broader port/variant coverage. Existing storage, chest, Home, and
second-book tests still provide focused evidence; neither wins nor aggregate
name counts prove every branch of those features.

### 23.13 Smoke and current-build Balrog qualification

Maintainer decision, 2026-11-30: retain quick smoke checks beside full
target × legal race/class Balrog qualification. New game builds have new
qualification matrices; older wins remain evidence only for their own games.
Standing maintainer decision, 2026-12-01: archive the previous campaign and
qualify the newest game build only. Once a new game build is available, stop
older campaign jobs and preserve their state, findings, and run evidence. Wait
for the new game's smoke gate before enrolling its fresh Balrog matrix; an
unfinished or blocked old campaign cannot delay it. Bot-only and documentation-
only updates retain same-game progress. This supersedes the earlier policy of
finishing the old campaign first, without accumulating intermediate builds.
The first campaign is armed for the next game change after
`qualification_after_commit`, so the announced large merge is the first target.

Smoke has first claim on all 30 live worker slots (`build_workers = workers =
30`); qualification uses remaining capacity, up to 30 workers (`playtest/queue.json` `qualification_workers: 30`, overriding `queue.py` default `26`). Current-game
runs finish normally while smoke takes free slots. Smoke favors targets without a
current-game pass before further coverage of targets that already passed, then
distributes work across targets and remaining combinations. The configured 18 targets (`playtest/queue.json`) each have 31 legal
characters: 558 cells.
Qualification distributes slots across targets, with at most one run per cell.
A death or budget-out leaves the cell pending; only the Balrog goal's reached
outcome completes it. Same-game checkpoints and bot handovers are allowed and
remain distinguishable from fresh-start wins. Neither old winner latches nor
compatible saves from another game build enter a fresh campaign.

The C128 disk presets explicitly separate VDC capacity. `c128` is displayed as
"C128 (16KB VDC)" and forces `-VDC16KB`; `c128-vdc64k` is displayed as
"C128 (64KB VDC)" and forces `-VDC64KB`. Both use the same game image, 128KB
system RAM, and otherwise identical launch settings. The VDC switch follows
`-default` and `-config`, so a default/config load cannot override it. The
`c128-256k` system-RAM expansion remains a separate 16KB-VDC target.
Verification boots both queue presets and checks the actual VICE `VDC64KB`
resource (0 versus 1), the game's `vdc_64k_present` (0 versus 1), VDC cache
flags (0 versus 7), preload counts (19 versus 26), and stock system-RAM
detection. Unit tests guard the switches and their order. No production memory
layout or ownership changes are made by these presets. Adding a target to the
same game preserves existing smoke receipts, even during a bot rollout, and
refreshes cached bot-build platform metadata so the expanded matrix can start.

The service fetches committed `origin/main` and builds that commit in its
existing source snapshot mechanism. It does not fast-forward, check out, or
require a clean bot working branch. Bot and documentation changes retain game
coverage under `game_changed`; bot versions remain attached to every run.
The internal run labels `build` and `balrog` are retained for existing records,
while the dashboard labels the queues Smoke and Balrog qualification. New
qualification records additionally carry their `campaign` game ID.

Smoke continues trying every legal character on each target. To admit a new
game to qualification, every target must have a current-game level-10 success,
and no attempted cell may have a game finding or runner error. This admission
gate is separate from completing all short attempts. Older-build outcomes
cannot fill it. A smoke failure on the new game leaves qualification waiting;
it cannot resume the archived campaign or reuse its credit.

`qualification.json` names the active and newest candidate games and stores
campaign metadata. `campaigns/<game>/state-balrog.json` owns that campaign's
enrollment, wins, and checkpoints. Supersession snapshots the campaign state
and metadata into `archive/qualification/<game>/`, while retaining the original
state and all referenced evidence. Qualification run artifacts, winner evidence, referenced checkpoints,
and pinned/completed game builds are protected from ordinary 14-day retention;
they require deliberate archive/pruning rather than disappearing mid-campaign.
The completed historical C64 campaign is independently preserved in
`var/moria8/archive/2026-11-30-balrog-31-combinations/`.

Game findings and runner errors block the affected qualification target, stop
its sibling runs, and produce `Needs you:` diagnostics in the service log and
dashboard. Bot deaths and ordinary progress findings do not count as wins and
do not block the other targets. Recovery controls use requests applied by the
owning service, without racing its live state:

```sh
PYTHONPATH=playtest python3 -m moria_playtest.queue qualification
PYTHONPATH=playtest python3 -m moria_playtest.queue qualification --retry-target cpm
PYTHONPATH=playtest python3 -m moria_playtest.queue qualification --supersede
```

Retry a target after inspecting/fixing a bot or infrastructure cause on the
same game. Supersede a known-bad or intentionally abandoned game campaign to
wait for a different, smoke-passing game; its incomplete progress stays visible
in the campaign index. This is an explicit exception to finishing the pin.

Verification covers smoke provenance, death versus win completion, admission,
pin persistence across restart, candidate replacement, fresh enrollment,
same-game bot handover, rejection of compatible cross-game saves, target
blocking/recovery, slot allocation/fairness, upstream commit selection without
branch mutation, and retention. Production gameplay, memory layouts, banking,
and RNG rules do not change. The inherited pending-spell coverage defect is
also fixed: a restored cast's completion is excluded before recording new
run evidence, while subsequent casts remain counted.
