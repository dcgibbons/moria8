# Backlog

Durable future work that is too concrete for design philosophy and too
unreleased for release notes.

## Commodore Ports

### Physically plausible chest contents — closed / wontfix (2026-12-01)

VMS Moria has no size filter on chest contents (`summon_object`, `moria.inc`),
and Moria8 deliberately follows it (`docs/CHEST_DESIGN.md`): any chest type can
contain any object, including another larger chest. Even Umoria only applies
`itemBiggerThanChest` to `CM_SMALL_OBJ` monster droppers, not chest drops.
Adding a physical-size filter is unnecessary and **not wanted**, so the current
VMS-faithful unfiltered chest loot remains the intended behavior.

### Exact Umoria per-blow melee messages — closed / wontfix (2026-12-01)

Moria8 calculates melee blow counts from the Umoria-style STR/DEX/weapon weight
buckets (including exceptional stats, too-heavy weapons, bare hands, and
launcher/ammo-as-melee handling) and intentionally prints one round summary
appending `(hits/blows)` when an attack has multiple blows (for example,
`You hit the skeleton kobold (2/3).`). Byte-faithful Umoria per-blow message
timing (`You hit...` / `You miss...` per swing) is **not wanted** to avoid
`-more-` message spam on 40-column targets; the current `(hits/blows)` summary
remains the intended Moria8 behavior.

### Raise `MAX_MONSTERS` on the large-map ports, up to VMS's limit

**Maintainer, 2026-11-05 (expanded to `48`); closed / wontfix past `48` (2026-12-01).**
Raised from `32` (`384 B`) to **`48`** (`576 B`, `MON-046`) across all five
`198x66` ports (C128, Apple IIe, CX16, BBC Master 128, and CP/M 2.2 Z80) while
keeping `CAT_SLOTS = 32` (`40` species slots total: `32` dungeon + `8` town) and
retaining `32` (`384 B`) on the `80x48` ports (C64, Plus/4, Atari 8-bit).

Further expansion toward VMS Moria's `100` (`max_malloc = 100 + 1`) is
intentionally **not wanted**: level generation spawns `17–32` base monsters
(capped at `42` with `6` reserved for breeders/summons), so `48` already covers
normal play, whereas going higher (`+728 B` on 6502 / `+624 B` on CP/M) would
force banked/aux `monster_table` relocation with bank-switch thunks on 4 of the 5
large-map ports, a Save Format V4 bump, and slower per-turn scans for rare
breeder/summoner swarms.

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

### VIC-20 Penultimate+3dcr parity & hardening polish (2026-12-18)

Follow-ups from the `v2.1.0` port-parity audit (non-blocking for release; zero
gameplay impact):

- **Add `< 64` bounds clamp on `+3dcr` bounce-buffer prints:**
  `hal_msg_print_indirect_aux` (`platforms/commodore/vic20/main.s:1518-1529`)
  copies via `iny/bne` into the `64`-byte `VIC_BOUNCE_BUF_BASE` (`$0FC0`,
  `platforms/commodore/vic20/memory.s:86`). Current `VicRuntime` strings are all
  `<= 40` bytes, but an explicit `< 64` guard prevents overrunning `$1000` if a
  longer string is routed through it later.
- **Metadata & build/checker hygiene:** Update
  `platforms/commodore/vic20/hal/manifest.json` (`"color_ram": null` and `+3dcr`
  description), remove the unused `$(OUTVIC20_P3)/item.cat` rule in
  `platforms/commodore/Makefile:1059-1073`, and extend
  `tools/check_item_catalog_ports.py` to validate `+3dcr` `item_cat_p3.s`
  directly (currently covered separately by `make_vic20_p3.py --selftest`).
- **Minor `+3dcr` SysInfo/Storage cleanup:** Hide UltiMem Flash labels on
  `+3dcr` in `platforms/commodore/vic20/legal_sysinfo.s:41-59`, and clean up the
  asymmetric raw `$00` edge comparison in
  `platforms/commodore/vic20/storage.s:438-458`.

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

## CP/M Ports

### CP/M Intel 8080 parity & polish (2026-12-18)

Follow-ups from the `v2.1.0` port-parity audit (non-blocking for release; zero
gameplay impact):

- **Add missing `v` System Info telemetry rows on `cpm8080`:**
  `platforms/8080/cpm/ovl_legal.asm:471` omits the 4 live session telemetry
  rows (`Session`, `Active`, `Mode`/`Flags`, `RNG`) shown by Z80
  `platforms/z80/cpm/ovl_legal.asm:494-601`.
- **Align ANSI `/V` tile colors for `%` and `^`:** `core/8080/viewport.asm:810`
  renders Magma `%` in `COL_LGREY` and Trap `^` in `COL_LRED` instead of
  `COL_RED` (`core/z80/viewport.asm:801`, `core/6502/color.s:25,27`).
- **Remove dead Huffman call on Disk Setup:**
  `platforms/8080/cpm/ovl_title.asm:119-122` calls `huff_decode_string` into
  `line_buf` without reading the result.
- **Static check for resident-return overlay cache rule:** Enforce in
  `platforms/8080/cpm/check_memory_contract.py` that overlays cannot call a
  resident helper that itself switches overlays while `trampolines.asm:209-219`
  leaves `OVL_NONE` (`0`) on stack.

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

## Data Width

### Audit byte-clamped rolls that could use the 16-bit helpers

**Audited & resolved 2026-12-01 (`MON-050`):**

- **Converted to 16-bit (`math_multiply` + `rng_range_word` / `_mc_rng_range_16`):**
  - Gold spawns: `tunnel_spawn_gold` and `spawn_nest_gold`.
  - Throw 75% to-hit fix: `throw_calc_tohit` (`core/6502/throw.s`) and `_im_throw`
    (`platforms/z80/cpm/ovl_item_mgt.asm`), fixing `min(255, tohit * 3) >> 2`
    which silently capped all throws (`tohit >= 86`) at `63`.
  - Player & monster to-hit (`combat_calc_tohit_common`, `combat_roll_tohit` via
    shared `core/6502/tohit_roll.s`, `bash_monster`, `rf_calc_tohit`,
    `mon_atk_calc_tohit`, `mon_atk_roll_tohit`, and Z80 `ovl_{modal,item_mgt,actions,mon_ext}.asm`),
    fixing endgame player BTH `> 255` and Balrog (`cr_level = 100`) `ATK_NORMAL`
    (`360`) / `ATK_FIRE` (`310`) / `ATK_EAT_CHARGES` (`315`) saturation.
- **Audited and intentionally kept 8-bit:**
  - `monster_initial_sleep` (`MON-004`): `cr_sleep` stores `min(255, sleep // 10)`
    and `MX_SLEEP_CUR` is a 1-byte field in `monster_table` and M8SV saves.
    Across all 279 creatures, **zero dungeon monsters** exceed `sleep_byte = 99`
    (max initial roll `124 < 255`); only two town NPCs (`Mean Looking Mercenary`,
    `Battle Scarred Veteran`, `25000 -> 255`) can saturate, while C128 `128.runtime`
    has only `9 B` free.
  - ZP status-effect timers (`$50-$5E`): clean 8-bit saturation (`255`, or `127`
    for haste/slow); widening needs `+15 B` ZP (safe zone `$02-$8F` is full) and
    an M8SV V4 save-schema bump.
  - `cmb_damage` single-blow damage cap (`255`): deferred — triggered only by rare
    `5x+20` criticals stacked with `2x-4x` slay multipliers (`~260-300 -> 255`),
    while `ego_items.s` lives in tight banks (`Plus4 4.bank` `4 B`, `ATARI.BNK`
    `14 B`, `64.bank` `32 B`).
