# Backlog

Durable future work that is too concrete for design philosophy and too
unreleased for release notes.

## Commodore Ports

### Optional: physically plausible chest contents

VMS Moria has no size filter on chest contents, and Moria8 deliberately follows
it (`docs/CHEST_DESIGN.md`): any chest type can contain any object, including
another, larger chest. Umoria added `itemBiggerThanChest`, but only for
`CM_SMALL_OBJ` monster droppers, not chest drops — so even Umoria allows a
large chest inside a small one here.

This is a realism/polish item, not gameplay-value work: nested chests are
amusing and harmless. It would be a deliberate deviation from the pinned VMS
oracle, not a bug fix, so it needs a design call before implementation.

Required work:

- Decide the rule: e.g. contents must not outweigh/exceed the container chest,
  or simply forbid nested chests, or adopt Umoria's `itemBiggerThanChest`
  category/weight filter for chest loot only.
- Record the deviation in `docs/CHEST_DESIGN.md` with VMS `summon_object`
  (moria.inc:2259-2290) as the behavior being superseded.
- Filter or re-roll in `chest_loot_place_one` without changing drop counts,
  odds, or RNG order beyond the filtered retries.
- Add focused coverage proving an ineligible item is never produced while
  eligible drops are unaffected.

Acceptance target:

- Chest contents respect a documented physical-plausibility rule, with the
  deviation from VMS recorded and tested, and no change to drop rates for
   legal contents.

### Optional: exact Umoria per-blow melee messages

Moria8 now calculates melee blow counts from the Umoria-style STR/DEX/weapon
weight buckets, including exceptional stats, too-heavy weapons, bare hands, and
launcher/ammo-as-melee handling. Focused combat tests cover the reported C128
gnome rogue/dagger case, top exceptional DEX, too-heavy weapon handling, and
ranged launcher melee forcing one blow.

The remaining difference is player-facing feedback. Umoria prints one message
per blow; Moria8 prints one round summary and appends `(hits/blows)` when the
attack had multiple blows, for example `You hit the skeleton kobold (2/3).`.
This prevents multi-blow attacks from looking like single-hit attacks, but it is
not byte-faithful Umoria message timing.

Upstream behavior:

- Umoria calculates blows from weapon weight, STR, and DEX before the attack.
- Umoria loops once per blow during a single attack command.
- Each blow rolls to hit independently.
- Each miss prints `You miss the <monster>.`
- Each hit prints `You hit the <monster>.`
- If a blow kills the monster, Umoria prints `You have slain the <monster>.`
  and stops the remaining blow loop.
- Bare hands get 2 blows with a to-hit penalty; missile/ammo melee attacks are
  forced to 1 blow.

Required work:

- Decide whether exact per-blow message parity is worth the extra message
  traffic on 40-column targets.
- If yes, change melee feedback so each miss/hit/slay blow is visible as its own
  message and killing blows stop the loop immediately.
- Add focused coverage for per-blow message order and kill-loop stopping.

Acceptance target:

- If this item is implemented, melee feedback matches Umoria per-blow message
  timing. Otherwise the current `(hits/blows)` summary is the documented Moria8
  approximation.

### Implement numeric repeat prefixes — **Completed (`2026-11-30`)**

Implemented across all 7 6502 ports (+ 5 cartridges) and CP/M 2.2 Z80 (`TRN-020`):

- Pressing `'0'` (`CMD_REPEAT = $39`; also `KEY_KP0` on C128) prompts `"Count: N"`
  on Row 0 (without polluting `msg_history`), supporting `1..99` digits, `DEL`/`BS`
  editing, `SPACE`/`RETURN` separator, `ESC`/zero-count cancel, and `. <dir>`
  cancel-to-run.
- Repeats movement (`h/j/k/l/y/u/b/n`, arrows, numpad), `'5'`, active search (`'s'`,
  suppressing `"You found nothing."` on intermediate iterations `zp_input_count >= 2`),
  timed `CTRL+R` rest (`auto_rest_turns` even at full HP/MP), and prompt-once
  directional actions (`o`/`c`/`D`/`CTRL+B`/`+`/`CTRL+D`, caching `repeat_dir_idx`
  and `repeat_target_tile` until disturbance, movement, tile change, or keypress);
  non-repeatable commands execute once and discard the count.
- Covered by `platforms/commodore/c64/tests/test_repeat_prefix.s` (`8/8`) and CP/M
  `harness_smoke.py` (`turn_regen_poison_repeat` #7), plus `docs/TURN_RENDER_CONTRACT.md`
  (`TRN-020`) and `docs/FEATURE_MAP.md`.

### Raise `MAX_MONSTERS` on the large-map ports, up to VMS's limit

**Maintainer, 2026-11-05.** Raised from `32` (`384 B`) to **`48`**
(`576 B`, `MON-045`) across all five `198x66` ports (C128, Apple IIe, CX16,
BBC Master 128, and CP/M 2.2 Z80) while keeping `CAT_SLOTS = 32` (`40` species
slots total: `32` dungeon + `8` town) and retaining `32` (`384 B`) on the
`80x48` ports (C64, Plus/4, Atari 8-bit).

Remaining optional expansion:

- VMS Moria supports up to `100` live monsters (`max_malloc = 100 + 1`,
  VMS `constants.inc:107`; Umoria's `MON_TOTAL_ALLOCATIONS` is `125`,
  `monster.h:57`). Raising `MAX_MONSTERS` further toward `100` (and tuning
  level population/species slot budgets above `48` live / `32` species) remains
  optional future work if desired.

### Faithful breath: what the limited version leaves out

Differences from pinned VMS Moria (and Umoria) left by the 2026-11-08 breath
work. The maintainer chose the limited version after the full one measured
about 900 B a port. Each is also a row in `docs/FEATURE_MAP.md`.

- **The ball.** VMS `spells.inc` `breath` is a radius-2 ball centred on the
  player (the 5x5 square without its corners). Moria8 hits the player only.
  - Monsters in the ball take the damage / (distance + 1), x2 if the element
    hurts them (cdefense frost 0x10, fire 0x20, poison 0x40, acid 0x80,
    light 0x100; about 200 of 279 creatures), / 4 if they breathe it. They
    wake, and one killed drops its treasure. The Balrog's death still wins,
    and the drop is placed at once, not after the player's next command.
  - Floor items of the element's set are destroyed (lightning: rings and
    wands; acid and fire: wooden and leather gear, staffs, scrolls, food,
    and potions for fire; frost: potions). Fire and acid also destroy open
    and closed doors.
  - VMS flashes `*` on the ball's squares.
  - The 2026-11-08 attempt cost about 761 B for this alone (review: about
    350 B in one 5x5 pass).
- **Pack damage** (`misc.inc` `inven_damage`). Each matching pack slot
  loses one item 2% of the time (VMS `randint(100) < 3`) for fire and acid,
  4% for frost (potions). Umoria adds lightning (rings, wands, staffs, 3%:
  "There are sparks coming from your pack!"). VMS's messages: "There is
  smoke coming from your pack!", "Something shatters inside your pack!",
  "There is an acrid smell coming from your pack!". Umoria also runs it from
  fire, acid, frost and lightning touches and the fire and acid traps, which
  Moria8 maps to plain damage. One shared routine: about 80 B, plus the
  item classification and the messages.
- **Hold Person texts.** VMS is silent when it paralyses, and says "You are
  unaffected..." to Free Action. Moria8 prints "The <name> paralyzes you."
  (as its other effect spells print their effect, MON-011) and reuses the
  chest trap's "You are unaffected.".
- **Recall.** A Hold Person cast marks recall's spell bit 0 (Cause Light
  Wounds). Recall shows only SPELLS: YES / NONE.

Acceptance target: each item decided as faithful (then implemented with tests
and a measured byte cost) or recorded as an intentional 8-bit difference.

### Optional: drop the SHIFT+Q quit confirmation to recover memory

`SHIFT+Q` asks "Do you really want to quit? Y/N" (added 2026-10-30 so the
game matches `docs/FEATURE_MAP.md`; any key but Y clears the question, no
turn passes). It costs about 43 bytes on every port: 22 in the Huffman table
(20 data, 2 index) and 21 of code in `core/game_loop.s`. If a port needs the room, it
can go.

Removing it:

- `core/game_loop.s`: the quit path back to a single `jmp !quit+`.
- `data/huffman_strings.txt`: drop `@QUIT_CONFIRM`; regenerate
  `core/huffman_data.s` and the C64 `test_subsystems.s` recall-bank
  fixture (its comment says how).
- Test harnesses: the quit answer (`test_quit_answer` in C64
  `test_main_loop.s`) and the type-ahead flush in both `test_input_wait_release`
  stubs, C64 `test_main_loop.s` and C128 `test_main_loop128.s` (and its
  `HSTR_QUIT_CONFIRM` stub), C64 test 50.
- `playtest/moria_playtest/disk.py`: the `quit_confirm` scenario;
  `docs/AI_PLAYTEST_DESIGN.md` §22.
- `docs/FEATURE_MAP.md`: say SHIFT+Q quits without confirmation.

### Boot / non-Commodore failure-injection tests for required-load prompts (Completed 2026-11-30)

Completed (`playtest-disk` `boot_load_fail` and `load_retry_town`/`load_fail_town`):

- `playtest/moria_playtest/disk.py` (`boot_load_fail`) injects missing/corrupted
  boot-critical payloads across C128 (`128.runtime`, `item.cat`, `128.huff`,
  `128.cat` — exercising `c128_load_runtime_required` and `asset_load_dismiss_key`),
  Atari 8-bit (`ATARI.BNK` and `OVL.GEN` via `mame_bridge.lua` write-tap injection),
  Apple IIe (`OVL.TITLE` and `OVL.GEN` via `mame_bridge.lua` `spaces.main` write-tap),
  BBC Master (`OVLSTA` via `mame_bridge.lua` and `OVL.HELP`), and Commander X16
  (`LEGALUI` via HostFS).
- Headroom on tight 8-bit targets remains narrow (tracked during gameplay/UI work).

### Plus/4: why did the 1541 miss a LOAD handshake?

M6's Plus/4 round restarted two games: a KERNAL LOAD of `4.GEN` returned
FILE NOT FOUND with ST `$43` while the drive's status was `00, OK`, and the
same LOAD repeated succeeded (VICE true drive, JiffyDOS ROMs, deterministic
for Priest seed 1011 at step 2417). `asset_load_retry` now absorbs it.

The same family hit a command-channel read on 2026-10-30
(`playtest-disk` `save_overwrite`): the first byte came back `$58` with ST
`$42` while drive 8 held "00, OK", and drive 8's CPU was in its
disk-controller IRQ (`$F9D9`) as the transfer began. The stock ROMs passed;
where it lands moves with code layout. Rereading the command channel
cannot recover the byte: the drive goes on mid-message ("6," for "26,WRITE
PROTECT ON", and "1," for "21" would read as OK). So the status readers only
flag a read that timed out before any digit came (C64, C128, Plus/4;
2026-10-31), and only the probes that can OPEN their file again ask again,
up to three times: the save-slot list, `save_file_exists`, and the Plus/4
and C128 program-disk checks (`status_retry_resume`, `status_retry_slot`,
`status_lost_save`). A lost status after a save reads as a disk error
(`status_lost_save`, `status_lost_protected`). The C128 CLOSE wrapper and
the Plus/4 KERNAL call wrapper now clear carry: with it set, CLOSE leaves a
command channel open in the drive. Still open: whether JiffyDOS on real
hardware loses these bytes too. `C128ResidentDiskIo` has 60 bytes free after
`combat_append_blow_summary` moved to Default (2026-10-30).

### Byte recovery held back for speed or disk loads (2026-11-07)

The 2026-11-07 memory pass (for the potions of gain stat) applied every
candidate that kept the game as fast and loaded no more from disk. The
maintainer held these remaining two until they are needed ("hold off on any
that are not and backlog them"). Estimates are the memory analysis's, not
measured.

- **Phase-3 potion handlers into an overlay (~190 B resident on C64, Plus/4,
  Atari).** The eight special potions' handlers
  (`core/player_item_commands.s`, `!piq_*`, ~210 B) would run from
  `ItemActionsOverlay` or `ChestOverlay`, as on BBC, Apple and CX16. On ports
  without a cache, drinking one of them would then load an overlay from disk.
  A load-once home (Atari's `RuntimeBanked`, where the gain-stat effect went)
  costs no disk load, but C64's `RuntimeBanked` has 65 B free and Plus/4's needs a
  ROM-banking trampoline.
- **C128 save/load per-byte step (~68 B in `platforms/shared/save.s`).** The
  checksum, pointer and counter tail shared by `save_stage_from_ptr0_c128`,
  `load_unstage_to_ptr0_c128`, `save_stage_map_c128` and
  `load_unstage_map_c128` (`platforms/shared/save.s`) becomes one
  subroutine: 12 cycles more for every byte saved or loaded (~0.1-0.2 s a
  save, beside the disk time).

Acceptance target:

- Each is applied only when a feature needs the room, with its cost measured
  (cycles on the hot path, or the disk loads added) and accepted.

## Apple IIe

### Investigate AppleSqueezer accelerator incompatibility

Low priority. The Apple IIe build boots and completes character creation on an
Apple IIgs (IIe mode) but crashes on town entry when the machine has an
AppleSqueezer accelerator installed. The same build works on the same machine
with the original CPU, and passes the full MAME `apple2ee` harness.

The crash screen shows the town map left mostly solid wall with a few carved
building rectangles plus garbage status rows, consistent with generation dying
partway rather than a video-mode fault. The game's hardware surface is standard
IIe only (80STORE, RAMRD/RAMWRT, 80COL, PAGE2, INTC3ROM, kbd strobe, speaker,
`$C01F` read, and firmware AUXMOVE at `$C311`), so the likely cause is an
accelerator timing or softswitch/aux-bank sequencing difference affecting the
ZP aux thunks or AUXMOVE switch-preservation assumptions
(`platforms/apple2/memory_aux.s`).

Possible investigation path:

- Reproduce under MAME `apple2gs` or with accelerator-emulating config to get
  harness visibility instead of hardware round-trips.
- On hardware, Ctrl+OA+Reset at the freeze and record PC to distinguish wild
  jump from hang.

Acceptance target:

- Apple IIe build reaches town and plays on an AppleSqueezer-equipped machine,
  or the incompatibility is root-caused and documented as wontfix.

## Commander X16

### Check the key-release waits on real Atari and X16 hardware

The 2026-10-30 key-release waits (a prompt listens only once every key is up,
and keys typed ahead or rolled over are dropped) were checked only in
emulators. Two hardware details need a real machine:

- Atari 8-bit: `input_wait_release` (`platforms/atari8/input.s`) settles
  about 20 ms after the keys look up, because POKEY reported a key held under
  a released one about 8 ms later in MAME. Check a real POKEY's delay fits.
- Commander X16: `cx16_key_event` (`platforms/cx16/input.s`) tracks keys from
  the KERNAL's `keyhdl` key-down and key-up events. A PS/2 Pause key (the
  X16's RUN/STOP) sends no separate key-up; if the SMC firmware reports none
  either, each STOP leaves its key marked down and the next prompt waits the
  full 0.25 s. x16emu sends both events.

Acceptance target:

- On real hardware: SHIFT+Q, then Y pressed while Q is still down and Q let
  go first, leaves "Do you really want to quit? Y/N" waiting (Atari and X16);
  pressing STOP and then opening help shows no 0.25 s pause (X16).

## Testing Infrastructure

### Test documented build dependencies on fresh-machine installs

`docs/BUILDING.md`, updated `README.md` (including the mandatory Linux `Pillow`
requirement and macOS Homebrew `gmake` 4.3+ / `x16emu` notes), and
`make check-deps` (`tools/check_deps.py`, gated by `check_deps.py --selftest`
inside `test-prebuild`) are in place.

Remaining work:

- Build and run `make -j8 -O test` (or `gmake -j8 -O test` on macOS) on a fresh
  empty install of each supported host (Arch Linux, Debian/Ubuntu, and macOS),
  verifying that the documented package lists and `make check-deps` pass cleanly
  with no undocumented step (including Debian/Ubuntu VICE ROM setup and macOS
  `sips` fallback).

Acceptance target:

- A fresh machine with only the documented packages installed and the ROM
  variables set builds every port and passes `make -j8 -O test` with no
  undocumented step.

### Playtester: learn creature speed and stationarity by observation

The AI playtester's `playtest/moria_playtest/knowledge.py` reads the shipped
creature tier data as player knowledge: names and native levels (look
identification, attacker names), glyphs, speed (`fast_creatures`, round 14)
and the "moves only to attack" flag (`stationary_glyphs`, round 9). The
original M3 plan (`docs/AI_PLAYTEST_DESIGN.md` §14.3 item 4) was to learn
stationary monsters by watching their position over turns. The maintainer
kept the data-driven version for M3 and asked for it to be reworked later
(§14.6 item 7, 2026-10-22).

Required work:

- Learn "never moves" per creature name (or glyph) from observation: a
  creature seen at the same tile across N turns while the player is in view.
- Learn "faster than the player" from observation: more than one move or
  attack per player turn.
- Keep names and levels from the shipped data (or decide separately), and
  keep the brain's uses unchanged (`stationary`, `chased`, hazards).
- Re-qualify `reach_dl5` and `clvl5`; both must stay at or above the 16/20
  bar (their frozen suites).

Acceptance target:

- `knowledge.py` no longer reads speed or movement flags, and M3's frozen
  suites still pass.

### Playtester: block reads in the `x16emu` testbench

The Commander X16 playtest backend (`playtest/moria_playtest/x16.py`) drives
`x16emu -testbench`, whose only read is `RQM`: one byte per command and
reply line. Reading the 198x66 map every step cost each X16 driver a full
core (M6, 2026-10-28). `X16Game.read_map` now keeps a copy and rereads the
view and the character's room, which cut map reads about sixfold, but the
screen (VERA text, through the data port, several commands a cell) and every
other read still go a byte at a time. The emulator is open source; a block
read in the testbench would make all of them one request. Maintainer,
2026-10-28: prepare a patch.

Done 2026-10-28: a local `x16emu` commit (base `77f2bab`) adds `RQB <addr>
<len>` (CPU space, `RQM`'s read path, one hex line), `RQV <vaddr> <len>`
(VRAM, VERA registers untouched) and `STB <addr> <hex>`, with selftests.
With `PLAYTEST_X16_BLOCK=1`, `x16.py` checks for them (`RQB 0000 1`; a stock
build answers `ERR`, an error then) and uses them: about 1.9 times the steps
a second, half the driver CPU. By default it reads a byte at a time, as a
stock x16emu needs.

Required work:

- Offer the patch upstream (`X16Community/x16-emulator`); the maintainer
  decides on submission.
- Until it ships in a release, block reads need the patched build in
  `X16EMU` and `PLAYTEST_X16_BLOCK=1`; the default stays byte at a time.

Acceptance target:

- The block reads are in a released `x16emu`.

### Faithful breath (`MON-049` — Completed 2026-11-30)

Implemented radius-2 5x5 (minus corners) LOS-checked breath ball + downward elemental `inven_damage` across all 8 ports (`core/6502/monster_breath_ball.s`, `platforms/z80/cpm/ovl_mon_ext.asm`): distance falloff (`dam / (dist + 1)`), `cr_cdefense` 2x weakness, matching/multi-hued breather `/4` resistance, waking bystanders, immediate treasure drops (`chest_fulfill_loot`), Balrog win check without player XP, viewport `*` flash, Fire/Acid open+closed door destruction (`door_state_clear_at`), and floor/pack item destruction (Lightning 3%, Gas 0%, Acid 2%, Frost 4%, Fire 2%). Documented Hold Person texts (per `MON-011`), Recall spell bit 0 (`Spl: Yes / None`), and intentional melee elemental touch `inven_damage` omission as accepted 8-bit contracts (`docs/MONSTER_STATE_CONTRACT.md` `MON-049`).

### Playtester: disk scenarios on the MAME ports and the X16 (Completed 2026-11-30)

Completed across all 7 disk/HostFS ports (`c64`, `plus4`, `c128`, `apple2`,
`atari8`, `bbcmaster`, `cx16`):

- `playtest/moria_playtest/disk_media.py`, `playtest/moria_playtest/disk.py`,
  `playtest/moria_playtest/mame.py`, `playtest/moria_playtest/mame_bridge.lua`,
  and `playtest/moria_playtest/x16.py` add ProDOS (`.po`), Atari DOS 2.5
  (`.atr` with `$0303` SIO writeback tap), Acorn DFS (`.ssd`), and X16 HostFS
  media swapping plus header fault injection.
- Added `hof_death` and `hof_retire` (`MH\x01` Hall of Fame verification on
  death and winner retirement) across all 7 ports, which uncovered and fixed two
  shipping Hall of Fame bugs: Atari 8-bit `platforms/atari8/save_stream.s`
  `cmp #'@'` under `.encoding "screencode_mixed"` (assembled as `$00` instead of
  `$40`, breaking `@0:` write-prefix stripping) and BBC Master 128
  `platforms/bbcmaster/save_stream.s` dispatching `disk_require_save_media`
  through `StorageOverlay` (clobbering `OVL.DEATH`'s `hiscore_count` before
  `hiscore_save` and writing empty `MH\x01\x00` files).

## Rendering Performance (Px)

Tracked candidates from the 2026-07-25 cross-platform render performance
audit (hand-counted cycle estimates; full analysis in
`docs/APPLE2_PORT.md` and `docs/C128_PERFORMANCE.md`):

Completed: P1 (glyph/item scan early-outs), P2 (A2 AUX row block read),
P3 (C128 leftward block-copy + V-strip burst), P4 (A2 scroll-delta
renderer + V half-row overflow fix), P5 (immediate tile render at mark
time + cheap-path scene dispatch), P6 (A2 128-byte staged `a2_map_char`
table), P7 (C128 VDC block-fill for `screen_clear` / `screen_clear_row`),
P8 (A2 parity branch before `a2_map_char`), P9 (C128 local-area Bank 0
row staging + `rv_stream_row_span` burst), P10 (C128 Bank 0 112 B Huffman
corpus tree mirror).

## Data Width

### Audit byte-clamped rolls that could use the 16-bit helpers

The monster door bash roll showed `math_multiply` + `rng_range_word` make
16-bit probability math cheap (~25 bytes). `tunnel_spawn_gold` and
`spawn_nest_gold` have been converted to 16-bit (`math_multiply` +
`rng_range_word` on 6502, `_mc_rng_range_16` on Z80/CP/M). Larger remaining
candidates (`monster_initial_sleep`, 1-byte ZP effect timers, and
`combat_roll_tohit`) remain deferred pending Plus/4 `$C800` resident headroom.

