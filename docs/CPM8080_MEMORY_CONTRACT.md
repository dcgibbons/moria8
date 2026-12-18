# CP/M 2.2 Intel 8080 Memory Contract (`cpm8080`)

Placement, CP/M Page Zero, BDOS, overlay-window, stack, shadow-screen,
asset-container, and Intel 8080 ISA source of truth for the CP/M 2.2 Intel 8080
port (`platforms/8080/cpm/` and `core/8080/`). Enforced at assemble time by
`ASSERT` guards in `platforms/8080/cpm/memory.inc`, `main.asm`, and `ovl_*.asm`,
at build time by `platforms/8080/cpm/check_memory_contract.py`, and at runtime by
`tools/cpm_runner --cpu 8080` and `z80pack` `cpmsim`.

---

## 1. Machine Baseline & CP/M 2.2 TPA Model

The `cpm8080` port targets any **CP/M 2.2 (or compatible) system running on an
Intel 8080 / 8080A CPU** (such as a 60K–64K IMSAI 8080, MITS Altair 8800, or
S-100 system) with an **80×24 ADM-3A (default) or ANSI / VT100 (`/V`, `/M`)
serial or console terminal** and a **minimum 52 KB Transient Program Area
(`0x0100–0xD0FF`, BDOS base ≥ `0xD100`)**:

| Property | Contract Value | Enforcement / Notes |
| --- | --- | --- |
| **CPU & ISA** | **Strict Intel 8080** (244 documented opcodes only; zero `JR`, `DJNZ`, `IX`/`IY`, `EXX`, `EX AF,AF'`, `LDIR`/`LDDR`/`CPIR`, `BIT`/`SET`/`RES`, `CB` shifts, `SBC`/`ADC HL`, `NEG`, `LD A,R`, or extended 16-bit `LD BC/DE/SP,(nn)`) | Assembled with `sjasmplus` v1.24.0 (`DEVICE NOSLOT64K`, `0xNN` hex syntax); verified statically by `check_memory_contract.py` (source + `.lst` opcodes) and dynamically by `cpm_runner --cpu 8080` + `z80pack` `cpmsim` (`-8`) |
| **OS Baseline** | CP/M 2.2 (`BDOS 12` version ≥ `0x22`) | Compatible with real CP/M 2.2 (IMSAI/Altair/z80pack), `cpm_runner --cpu 8080`, and Z80 CP/M 2.2 / 3.0 systems |
| **Minimum TPA** | `0x0100–0xD0FF` (`53,248` B = `52.0 KB`, `BDOS_MIN_TOP = 0xD100`) | Checked at startup via `LD HL, (0x0006)` (`LHLD 0x0006`) before modifying BSS, stack, or map RAM |
| **Terminal Geometry** | `80 × 24` character cells (`80` cols × `24` rows, `198 × 66` dungeon map) | ADM-3A (`0x1A` clear, `ESC = r+32 c+32`) default (`/A`), `/V` VT100/ANSI Color, `/M` VT100/ANSI Mono |
| **Color & Monochrome** | ADM-3A default (no SGR) + `/V` 16-color ANSI SGR + `/M` ANSI mono + runtime `'M'` cycle | `cpm_color_shadow` stores logical Moria8/C64 palette index `0..15` + bold/reverse/dirty |
| **Internal Character Set** | Pure **7-bit ASCII** (`0x20–0x7E`) | All assets, Huffman corpus, catalogs, and shadow buffers are native ASCII |
| **Console Input** | `BDOS 6` (`C_RAWIO`, `E = 0xFF` poll only) + ANSI CSI/SS3 parser | Never uses CP/M 3-only `BDOS 6` `E = 0xFE`/`0xFD` |
| **RNG Entropy** | `BDOS` vector (`0x0006`) + 32-bit `BDOS 6` idle-poll counter | Zero `LD A, R` (Intel 8080 has no `R` register); seeded on boot and mixed on every key poll |
| **Audio Alerts** | ASCII `BEL` (`0x07`) via `BDOS 6` output | Toggleable bell alert |
| **Packed Assets** | Single random-access `MORIA8.DAT` (`BDOS 33` `F_READRAND`, `'M8CP'` TOC) | 2-record (`256` B) header; `32/32` populated slots (`0..31`) out of `41` max TOC entries |
| **Save System** | `SAVE_PLATFORM_ID = 0x09` (Save Format V3 `0x23`, `17,356` B = `136` recs + V2 `0x22` read-compat) | Active in `OVL_STORAGE`; `SAVE0.SAV`–`SAVE3.SAV` & `HISCORE.DAT` across drives `A:`–`P:` via atomic `.TMP` -> `bdos_rename` |

### Startup TPA Verification & Clean Warm-Boot Exit (`0x0006–0x0007`)

On entry at `0x0100`, `MORIA8.COM` **must** execute the following sequence before touching any address at or above `0x5600` or moving `SP`:

1. Read the `0x0080` CLI tail (`/A`, `/V`, `/M`, optional `[A-P]:` drive override) while the default DMA (`0x0080`) holds the tail intact.
2. Load `LD HL, (0x0006)` (`CPM_BDOS_VEC`) and verify `HL >= 0xD100` (`BDOS_MIN_TOP`).
3. If `HL < 0xD100`, keep the CP/M CCP stack intact, print `"Insufficient TPA: requires 52K (0xD100+).\r\n$"` via `BDOS 9`, and exit cleanly via `BDOS 0` (`LD C, 0 : CALL 0x0005`).
4. Once `HL >= 0xD100` is confirmed, switch `LD SP, STACK_TOP` (`0x8E00`), write the 4-byte stack canary (`'M','8','S','K'`) at `STACK_BOTTOM` (`0x8C00–0x8C03`), zero-fill BSS (`0x6A00..bss_end-1`), initialize `i8080_state` (`'M','8','8','0'`), record `abi_program_drive`, set BDOS DMA (`BDOS 26`) to `cpm_dma_buf` (`0xD080`), open `MORIA8.DAT` with `fcb_dat[0]` pinned to `abi_program_drive + 1`, and clear shadow buffers.
5. **Mandatory Exit Rule (CCP Overwrite):** `MAP_BASE` (`0x9D00–0xD00B`), FCBs, and `cpm_dma_buf` overwrite the CCP image. `MORIA8.COM` **must never exit via `RET`**; every program exit **must** invoke `BDOS 0` (`LD C, 0 : CALL 0x0005`) or `JP 0x0000` (warm boot).

---

## 2. Complete 52 KB TPA Memory Map (`0x0000–0xD0FF`)

| Address Range | Size | Owner / Symbol | Lifecycle & `ASSERT` Guard |
| --- | ---: | --- | --- |
| `0x0000–0x00FF` | `256` B | **CP/M Page Zero** | `0x0000` warm boot, `0x0005–0x0007` BDOS vector (`>= 0xD100`), `0x005C` default FCB, `0x0080–0x00FF` CLI tail / initial DMA. |
| `0x0100–0x55FF` | `21,760` B | **`MORIA8.COM` Resident Code & RO Data** | Loaded at `0x0100`. M5 measured size: **`20,714` B** (`0x0100–0x51E9`, `resident_end = 0x51EA`, `1,046` B free). **Guard:** `ASSERT resident_end <= OVL_WINDOW_BASE` (`<= 0x5600`). |
| `0x5600–0x69FF` | `5,120` B | **`OVL_WINDOW_BASE` (Shared Overlay Slot)** | `40 × 128` B CP/M records (`OVL_WINDOW_SIZE = 0x1400`). All `26` overlays link with `ORG 0x5600` and stream on demand from `MORIA8.DAT` via `BDOS 33`. **Guard:** `ASSERT ovl_start == 0x5600 && ovl_end <= 0x6A00`. |
| `0x6A00–0x8BFF` | `8,704` B | **Resident BSS & Game State** | Zeroed at boot (`BSS_BASE = 0x6A00`, `BSS_LIMIT = 0x8C00`). Starts with 64-byte `i8080_state` at `0x6A00–0x6A3F`. M5 measured BSS: **`8,572` B** (`0x6A00–0x8B7B`, `bss_end = 0x8B7C`, `132` B free). **Guard:** `ASSERT bss_end <= STACK_BOTTOM` (`<= 0x8C00`). |
| `0x8C00–0x8DFF` | `512` B | **Application & BDOS Stack** | `STACK_BOTTOM = 0x8C00`, `STACK_TOP = 0x8E00`. Bottom 4 bytes (`0x8C00–0x8C03`) hold `stack_canary` (`0x4D, 0x38, 0x53, 0x4B`). |
| `0x8E00–0x957F` | `1,920` B | **`cpm_char_shadow` (`80 × 24` ASCII)** | `CPM_CHAR_SHADOW_BASE = 0x8E00 .. 0x957F`. |
| `0x9580–0x9CFF` | `1,920` B | **`cpm_color_shadow` (`80 × 24` Attr/Dirty)** | `CPM_COLOR_SHADOW_BASE = 0x9580 .. 0x9CFF`. |
| `0x9D00–0xD00B` | `13,068` B | **`MAP_BASE` (`198 × 66` Dungeon Map)** | `MAP_BASE = 0x9D00 .. 0xD00B` (overwrites CCP cleanly). |
| `0xD00C–0xD07F` | `116` B | **CP/M File Control Blocks (FCBs)** | `fcb_dat` (`0xD00C–0xD02F`), `fcb_save` (`0xD030–0xD053`), `fcb_tmp` (`0xD054–0xD077`), plus `8` B alignment pad. |
| `0xD080–0xD0FF` | `128` B | **`cpm_dma_buf` (BDOS DMA Buffer)** | `CPM_DMA_BUF_BASE = 0xD080 .. 0xD0FF` (128-byte aligned). |
| `0xD100–0xFFFF` | — | **CP/M BDOS / BIOS / High TPA Slack** | Owned by CP/M 2.2 (`>= 0xD100`). Never accessed directly by Moria8. |

---

## 3. Fixed ABI Block (`i8080_state` at `0x6A00`)

`i8080_state` is locked at `0x6A00` (`64` B). Offsets `+0x04..+0x28` mirror `z80_state`, while `+0x00..+0x03` (`abi_magic`) identifies the Intel 8080 port (`'M','8','8','0'`):

| Offset | Address | Size | Field | Description |
| ---: | --- | ---: | --- | --- |
| `+0x00` | `0x6A00` | `4` B | `abi_magic` | ASCII `'M','8','8','0'` written after BSS zero-fill |
| `+0x04` | `0x6A04` | `1` B | `abi_version` | ABI struct version (`0x01`) |
| `+0x05` | `0x6A05` | `1` B | `abi_monochrome` | `0` = 16-color ANSI SGR (`/V`), `1` = monochrome (`/M` ANSI mono or `/A` ADM-3A default) |
| `+0x06` | `0x6A06` | `1` B | `abi_current_overlay` | Currently loaded overlay ID (`0` = `OVL_NONE`, `1..26`) |
| `+0x07` | `0x6A07` | `1` B | `abi_overlay_depth` | Current nested overlay trampoline stack depth (`0..12`) |
| `+0x08` | `0x6A08` | `4` B | `abi_rng_seed` | 32-bit PRNG state (LE) |
| `+0x0C` | `0x6A0C` | `4` B | `abi_entropy_poll` | 32-bit `BDOS 6` idle-poll counter |
| `+0x10` | `0x6A10` | `2` B | `abi_turn` | 16-bit game turn counter (LE) |
| `+0x12` | `0x6A12` | `1` B | `abi_game_flags` | `bit 0` = `GAME_FLAG_OVER`, `bit 1` = `WIZARD`, `bit 2` = `WINNER` |
| `+0x13..0x23` | `0x6A13..0x6A23` | `17` B | `abi_player_*`..`abi_death_source` | Player coords, depth, level, HP/MHP, MP/MMP, hunger, counts, view, light, death source |
| `+0x24` | `0x6A24` | `1` B | `abi_save_drive` | Active save drive (`0..15` = `A:`..`P:`) |
| `+0x25` | `0x6A25` | `1` B | `abi_program_drive` | Program/data drive (`0..15` = `A:`..`P:`) |
| `+0x26` | `0x6A26` | `1` B | `abi_last_bdos_err` | Last non-zero BDOS/storage error code (`0` = OK) |
| `+0x27` | `0x6A27` | `1` B | `abi_esc_pending` | CSI pushback buffer (`0` = empty, `0x01–0xFF` = pending byte) |
| `+0x28` | `0x6A28` | `1` B | `abi_term_mode` | Terminal output mode (`0` = ADM-3A default, `1` = VT100/ANSI) |
| `+0x29` | `0x6A29` | `23` B | `abi_reserved` | Zero-reserved expansion fields (`0x6A29–0x6A3F`) |

---

## 4. Critical Intel 8080 & CP/M 2.2 Runtime Invariants

### 4.1 Strict Intel 8080 ISA Contract (244 Opcodes)

1. **Forbidden Opcodes:** No `.asm`/`.inc` file or built binary (`.COM`/`.ovl`) may emit any of the 12 opcodes absent from the Intel 8080: `0x08` (`EX AF,AF'`), `0x10` (`DJNZ`), `0x18` (`JR`), `0x20` (`JR NZ`), `0x28` (`JR Z`), `0x30` (`JR NC`), `0x38` (`JR C`), `0xCB` (`BIT`/`SET`/`RES`/shifts), `0xD9` (`EXX`), `0xDD` (`IX`), `0xED` (`LDIR`/`SBC HL`/etc.), `0xFD` (`IY`).
2. **8080 Flag Semantics:** `P` (bit 2) is always even parity (never signed overflow); `DAA` is addition-only; `DAD` modifies only `C`; `INR`/`DCR` preserve `C`; `SUB`/`SBB`/`CMP` follow Intel 8080 borrow/half-carry (`AC`) semantics.
3. **Static & Dynamic Enforcement:** `platforms/8080/cpm/check_memory_contract.py` scans all `core/8080/` and `platforms/8080/cpm/` sources plus every built `.lst` instruction line, and `tools/cpm_runner --cpu 8080` hard-faults on any non-8080 opcode at runtime.

### 4.2 BDOS Discipline, `DMA` Reset, & `MORIA8.DAT` Pinning

* `bdos_call` invokes `CALL 0x0005` cleanly (Intel 8080 has no `IX`/`IY` registers to save; `SP` is preserved by BDOS/BIOS).
* `fcb_dat[0]` (`0xD00C`) is pinned to `abi_program_drive + 1` (`1..16`, never `0`).
* Canonical BDOS DMA is `cpm_dma_buf` (`0xD080`); `overlay_load` always restores `BDOS 26` (`SETDMA 0xD080`) on both success and error paths.
* Console input strictly uses `BDOS 6 E=0xFF` (never `0xFE`/`0xFD`).

### 4.3 Nested Overlay Trampoline Stack Discipline (`0x5600–0x69FF`)

* Resident `tramp_*` stubs use the 6-byte inline descriptor (`CALL overlay_trampoline : DB ovl_id : DW target_addr`) and `overlay_trampoline` preserves `AF`, `BC`, `DE`, and `HL` across dispatch, `overlay_load`, nested `ovl_stack[12]` (`OVL_STACK_MAX = 12`) push/pop, and caller overlay reload.
* **Resident Caching & Tail-Call Elimination:** Returning from an overlay to resident code (`OVL_NONE`) preserves `(abi_current_overlay)` so consecutive resident calls to the same overlay (such as `OVL_MON_AI` `monster_ai_tick`) hit the same-overlay fast path with zero BDOS reads. Cross-overlay tail-calls (`caller_ret == .after_target`) overwrite the window directly without pushing an extra `ovl_stack` frame or reloading the exiting overlay.
* **M5 Complete Layout (`26` overlays, `32/32` populated `MORIA8.DAT` slots `0..31`):**
  `MORIA8.COM` = `20,714` B (`0x0100–0x51E9`), Resident BSS = `8,572` B (`0x6A00–0x8B7B`), `MORIA8.DAT` = `111,488` B (`871` × `128` B records):

| `OVL_*` ID | DAT Slot | Binary | Measured Size | Role |
| ---: | ---: | --- | ---: | --- |
| `OVL_START` (`1`) | `0` | `ovl_start.ovl` | `4,268` B | Character creation & init |
| `OVL_TOWN` (`2`) | `1` | `ovl_town.ovl` | `4,807` B | Town map & 6 stores / Black Market haggling |
| `OVL_DEATH` (`3`) | `2` | `ovl_death.ovl` | `3,384` B | Death screen & Top-10 high scores |
| `OVL_GEN` (`4`) | `3` | `ovl_gen.ovl` | `4,685` B | Dungeon generation (dual-use `cpm_char_shadow` scratch) |
| `OVL_HELP` (`5`) | `4` | `ovl_help.ovl` | `4,652` B | Help & wizard screens |
| `OVL_UI` (`6`) | `5` | `ovl_ui.ovl` | `3,384` B | Character sheet, pack/equip inspect |
| `OVL_ITEMS` (`7`) | `6` | `ovl_items.ovl` | `3,599` B | Quaff/read/aim/use/browse dispatch |
| `OVL_SPELL` (`8`) | `7` | `ovl_spell.ovl` | `3,492` B | Mage/Priest cast/pray/study dispatch |
| `OVL_MODAL` (`9`) | `8` | `ovl_modal.ovl` | `3,946` B | Recalc/run_init/dig/exchange/direction/player_attack/kill_monster |
| `OVL_CHEST` (`10`) | `9` | `ovl_chest.ovl` | `2,817` B | Chest search/open/disarm/bash |
| `OVL_HOME` (`11`) | `10` | `ovl_home.ovl` | `1,074` B | Player Home 16-slot stash |
| `OVL_STORAGE` (`12`) | `11` | `ovl_storage.ovl` | `3,478` B | Save V3 / V2 load, Hiscores, Disk Setup |
| `OVL_TITLE` (`13`) | `12` | `ovl_title.ovl` | `664` B | Title screen & menu |
| `OVL_LEGAL` (`14`) | `13` | `ovl_legal.ovl` | `1,505` B | GPL license, source offer, & build info viewer |
| `OVL_ITEMS_EFF` (`15`) | `20` | `ovl_items_eff.ovl` | `2,796` B | Scroll effects (`95..136`) |
| `OVL_SPELL_EFF` (`16`) | `21` | `ovl_spell_eff.ovl` | `1,323` B | Heal/buff/detect spell effects |
| `OVL_ACTIONS` (`17`) | `22` | `ovl_actions.ovl` | `4,856` B | Open/close, search, disarm, bash, tunnel, traps, jam |
| `OVL_MON_EXT` (`18`) | `23` | `ovl_mon_ext.ovl` | `3,092` B | Monster melee attacks & acid armor |
| `OVL_ITEM_MGT` (`19`) | `24` | `ovl_item_mgt.ovl` | `2,086` B | Pack picker, pickup, wear/takeoff, drop, eat, refuel |
| `OVL_MON_AI` (`20`) | `25` | `ovl_mon_ai.ovl` | `1,987` B | Evicted monster AI tick & distance helper |
| `OVL_MODAL_B` (`21`) | `26` | `ovl_modal_b.ovl` | `1,902` B | Split from `OVL_MODAL` (populate_town/dungeon, wanderer, award_xp, run_area_affect) |
| `OVL_MON_CAST` (`22`) | `27` | `ovl_mon_cast.ovl` | `2,620` B | Split from `OVL_MON_EXT` (18 monster spells & 5x5 breath balls) |
| `OVL_UI_B` (`23`) | `28` | `ovl_ui_b.ovl` | `2,386` B | Split from `OVL_UI` (look, `'/'` recall/ident, message history) |
| `OVL_SPELL_EFF_B` (`24`) | `29` | `ovl_spell_eff_b.ovl` | `3,935` B | Split from `OVL_SPELL_EFF` (bolts, balls, poly, area effects) |
| `OVL_ITEMS_EFF_B` (`25`) | `30` | `ovl_items_eff_b.ovl` | `3,203` B | Split from `OVL_ITEMS_EFF` (wands, staves, level spawn, id, tele, summon) |
| `OVL_ITEM_MGT_B` (`26`) | `31` | `ovl_item_mgt_b.ovl` | `3,003` B | Split from `OVL_ITEM_MGT` (fire, throw, roll_enchant) |

  Fixed non-overlay `MORIA8.DAT` slots: `DAT_ID_MONSTER_CAT` (`14`, `17,920` B), `DAT_ID_ITEM_CAT` (`15`, `7,478` B), `DAT_ID_HUFF_STREAM` (`16`, `3,211` B), `DAT_ID_TITLE_ART` (`17`, `622` B), `DAT_ID_LICENSE` (`18`, `359` B), `DAT_ID_SRCOFFR` (`19`, `521` B).

* **Distribution Media (`make diskcpm8080`):**
  * `build/moria8-cpm8080.zip` (`88,672` B: `MORIA8.COM`, `MORIA8.DAT`, CRLF `LICENSE`, `SOURCE-OFFER`, `README.TXT`).
  * `build/moria8-cpm8080-8inch.dsk` (`256,256` B, IBM 8″ SSSD 77×26×128, `109/243` free blocks = `111,616` B free for saves & hiscores).

### 4.4 `OVL_GEN` Dual-Use & `cpm_color_shadow` Policies

* `cpm_char_shadow` (`0x8E00–0x957F`) and `cpm_color_shadow` (`0x9580–0x9CFF`) follow the same logical palette, dirty-bit (`0x80` checked via `LD A, (HL) : OR A : JP P, ...`), VT100 `col == 79` cursor invalidation, and `ESC[0m` + `ESC[2J` clear rules as the CP/M Z80 port.

---

## 5. Verification Gates (M0–M5)

| Gate | Command | Scope |
| --- | --- | --- |
| **Strict 8080 Runner Unit Tests** | `make -C tools/cpm_runner test` | Runs Z80 parity tests plus `--cpu 8080` illegal-opcode traps (`12` opcodes) and 8080 flag semantics tests |
| **Contract & Static 8080 ISA Self-Test** | `make testcpm8080-memory-contract-selftest` | Verifies `build_z80_assets.py --selftest`, `make_cpm_dat.py --selftest`, `make_cpm_disk.py --selftest`, and `platforms/8080/cpm/check_memory_contract.py --selftest` |
| **Built Memory Contract & ISA Gate** | `make testcpm8080-memory-contract` | Verifies `MORIA8.COM`, all `26` `.ovl` overlays (`<= 0x6A00`), `MORIA8.DAT` (`32/32` slots), `bss_end <= 0x8C00`, `INCLUDE` ownership, and zero Z80 instructions/opcodes (`CPM8080_MILESTONE=m5`) |
| **M5 Runtime & Real CP/M 2.2 8080 Parity** | `make testcpm8080` (`testcpm8080-runtime`) | Runs all `28/28` scenarios in `platforms/8080/cpm/harness_smoke.py` on `cpm_runner --cpu 8080` (through Balrog victory, spells, ranged/throw, & Save V3/V2) AND boots authentic CP/M 2.2 in `tools/z80pack/cpmsim` (`-8`) from `moria8-cpm8080-8inch.dsk` (Title, Legal, Disk Setup `E:`, Chargen, Town, DL:1, Save, Load, Overwrite) |
| **8″ SSSD & Bundle Packaging** | `make diskcpm8080` | Builds & verifies `build/moria8-cpm8080.zip` and `build/moria8-cpm8080-8inch.dsk` (`256,256` B, CRLF+`0x1A` legal files, free-block capacity check) |
