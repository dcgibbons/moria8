# Apple IIe Memory Policy

Placement and banking source of truth for the Apple IIe port (`platforms/apple2/`).
Enforced by `.assert` guards in `platforms/apple2/memory.s`, `main.s`,
`memory_aux.s`, and `cache_layout.s`, and by `platforms/apple2/check_memory_contract.py`.

## Implemented Layout Snapshot (`v2.1.0`)

| Range | Current owner and measured use |
| --- | --- |
| main `$0200-$028D` | `zp_save_buf` (`142 B`, relocated out of `Default`; asserted `<= $0290` before `A2_MLI_PATHNAME` at `$0290`) |
| main `$0290-$02D0` | `A2_MLI_PATHNAME` (`65 B`: length byte at `$0290` + 64-byte ProDOS pathname) |
| main `$02E0-$02F4` | `A2_LC_BOUNCE` (`16 B`) + `A2_LC_SAVED_X` / arg registers / `A2_LC_CALLER_X` (`5 B`) for ZP-free `ALTZP=1` Aux LC bounce |
| main `$0301-$033A` | Relocated uninitialized/boot-zeroed resident scratch (`58 B`, strictly `> $0300` and `< $033C` door scan; cleared by `a2_reset_session_state`) |
| main `$033C-$037B` | `DUNGEON_GEN_DOOR_SCAN_BASE` / `PLATFORM_HD_DECODE_BUF_BASE` (`64 B`) |
| main `$0A00-$7BFF` | Always-resident image; current payload `$0A00-$7B9D` (`program_end = $7B9E`, **29,086 / 29,184 B, 98 B free**) |
| main `$7C00-$9FFF` | Load-once `A2.PLAY`; current payload `$7C00-$9FC4` (`a2_play_end = $9FC5`, **9,157 / 9,216 B, 59 B free** including signature) |
| main `$A000-$A3FF` | Name pool (1,024 B): the monster catalog's 32 species names |
| main `$A400-$B9FF` | All 13 code overlays, mutually exclusive (`OVL.START` [owns `player_chargen_cold.s`, `player_create.s`, `store_restock_overlay.s`, `starting_kit_cold.s`], `OVL.TOWN`, `OVL.DEATH` [owns `ui_recall.s`], `OVL.MODAL`, `OVL.GEN`, `OVL.HELP`, `OVL.UI`, `OVL.ITEMS`, `OVL.SPELL`, `OVL.CHEST`, `OVL.HOME`, `OVL.STORAGE`, `OVL.TITLE` [owns `a2_boot_preload_aux_lc`, `ui_character.s`, `player_bg_draw_cold.s`]); window 5,632 B |
| main `$BA00-$BAFF` | Window tail reserved; tier data may use through `$BAFF` |
| main `$BB00-$BEFF` | ProDOS MLI I/O/staging buffer |
| main `$BF00-$BFFF` | ProDOS global page |
| aux `$0200-$03FF` | Relocated persistent tables (`512 B`): `id_known_bits[47]` + `potion_shuffle..staff_shuffle` (`174 B`) + `si_meta_hi[128]` + `fi_meta_hi[42]` (`391 / 512 B` used, `121 B` free) |
| aux `$0800-$3B0B` | Live 198x66 map |
| aux `$3B0C-$4FFF` | Current immutable/mutable aux data payload (`$3B0C-$4EF0`, `a2_auxdata_end = $4EF1`, `5,093 / 5,364 B`, **271 B free**; stored PackBits-compressed in `MORIA8.PAK` as `A2.AUXDATA.PB` and unpacked at cold boot by `TitleOverlay:a2_boot_preload_aux_lc`): store inventory, class-spell tables, spell names, externalized message strings, and the message-history ring buffer (`MSG_HISTORY_IN_AUX`; writes execute only via the ZP thunk `mmu_safe_map_write_ptr1`) |
| aux `$5000-$66FF` | Monster catalog fields (`A2.CATALOG`, 5,859 B, **29 B free**; stored PackBits-compressed in `MORIA8.PAK` as `A2.CATALOG.PB` [`4,683 -> 5,859 B`] and unpacked at cold boot by `TitleOverlay:a2_boot_preload_aux_lc`) |
| aux `$6700-$BFFF` | Cache manifest v8: UI `$6700` (8 pages `$6700-$6EFF`, `2,048 B` cap), SPELL `$6F00` (20 pages `$6F00-$82FF`, `5,120 B` cap), MODAL `$8300` (10 pages `$8300-$8CFF`, `2,560 B` cap — `ui_recall.s` relocated to `OVL.DEATH`), the Huffman corpus with the catalog's names + read-only screen-code char-map table `$8D00` (`$8D00-$A99E`, `7,327 / 7,424 B`, **97 B free**), ITEMS `$AA00` (`5,474 / 5,632 B`, **158 B free**). Cold overlays (`OVL.START`, `OVL.TOWN`, `OVL.DEATH`, `OVL.GEN`, `OVL.HELP`, `OVL.CHEST`, `OVL.HOME`, `OVL.STORAGE`, `OVL.TITLE`) load on demand from `MORIA8.PAK` |
| aux LC `$D000-$FFF9` | Auxiliary Language Card (`16,378 B`, **10,826 B used / 5,552 B free**, accessed via `SEI` + ZP-free `ALTZP=1` bounce at `$02E0-$02F4` with port-owned Aux interrupt vectors at `$FFFA-$FFFF`): Aux LC Bank 1 `$D000-$D45B` holds `recall[279]` (`1,116 B`, `2,980 B` free in Bank 1), Aux LC Bank 2 `$D000-$D8B7` holds Phase 5 extended monster catalog `A2.CATEXT` (`2,232 B`, `1,864 B` free in Bank 2; unpacked from `A2.CATEXT.PB` [`1,228 -> 2,232 B`] by `TitleOverlay:a2_boot_preload_aux_lc` and read via `catalog_fetch_ext`), and Aux LC High RAM `$E000-$FD35` holds preloaded `'ITM2'` `ITEM.CAT` (`7,478 B` across `361` VMS items, `708 B` free in High RAM; Save Format V3 `SAVE_VERSION = $23`) |

`A2.PLAY` is not a modal swap slot in the implementation: every overlay,
including `STORAGE` and `TITLE`, fits the `$A400-$B9FF` code window. Play is
loaded on demand and signature-checked, then remains resident for the session.

Cache manifest v8 (`platforms/apple2/cache_layout.s`) holds `UI`, `SPELL`,
`MODAL`, `A2.HUFFDATA` (+ monster catalog names), and `ITEMS` in Aux RAM
(`$6700-$BFFF`); cold overlays (`START`, `TOWN`, `DEATH`, `GEN`, `HELP`,
`CHEST`, `HOME`, `STORAGE`, `TITLE`) load on demand from `MORIA8.PAK`.

## Reclaimed Main & Aux Windows

- **Main `$0200-$028D` (`142 B`):** `zp_save_buf` (`platforms/apple2/memory.s`),
  asserted `zp_save_buf + ZP_SAVE_SIZE <= A2_MLI_PATHNAME` (`$0290`).
- **Main `$02E0-$02F4` (`21 B`):** `A2_LC_BOUNCE` (`16 B`, `$02E0-$02EF`) and
  transfer arg/restore state including `A2_LC_CALLER_X` (`5 B`, `$02F0-$02F4`),
  asserted `A2_LC_BOUNCE >= $02d1 && A2_LC_CALLER_X < $0300`.
- **Main `$0301-$033A` (`58 B`):** Boot-zeroed resident scratch variables,
  asserted strictly `> $0300` and `< DUNGEON_GEN_DOOR_SCAN_BASE` (`$033C`) and
  cleared by `a2_reset_session_state`.
- **Aux `$0200-$03FF` (`512 B`):** Persistent tables (`id_known_bits[47]`,
  `potion_shuffle..staff_shuffle`, `si_meta_hi[128]`, `fi_meta_hi[42]`),
  asserted above Aux ZP/stack and strictly below the Aux 80-column text page
  (`$0400`).

## Packed `MORIA8.PAK` Container (`MLI_SET_MARK = $CE`)

- **`tools/make_pak.py`:** `512 B` header stores entry count at byte `0`
  (`<= 42` so all metadata fits the 256-byte read prefix), 16-bit LE lengths
  at bytes `2..`, and 24-bit LE byte offsets from start of file at bytes `128..`.
- **22 entries (`0..21`):** `boot.s` checks count `>= PAK_COUNT` (`6`) and
  streams the first `6` sequential boot entries (`MORIA8.RES` + cached
  overlays). Entries `6..21` include `A2.PLAY` (`6`), cold overlays (`7..15`),
  `LEGALUI` (`16`), `TITLE` (`17`), and the 4 PackBits-compressed catalog/aux
  entries loaded by `TitleOverlay:a2_boot_preload_aux_lc`: `A2.AUXDATA.PB`
  (`18`), `A2.CATALOG.PB` (`19`), `A2.CATEXT.PB` (`20`), and `ITEM.CAT` (`21`).
- **Runtime resolution (`platforms/apple2/storage_mli.s`):** `a2_pak_resolve`
  maps normalized names to entry IDs and load addresses; `a2_pak_open_seek`
  opens `"MORIA8.PAK"`, reads the 256-byte header prefix into `a2_ss_buf`,
  seeks via `A2_MLI_SET_MARK ($CE)`, and reads `a2_pak_len`. `LICENSE` and
  `SOURCE.OFFER` remain standalone ProDOS `TXT` files on `build/moria8-apple2.po`.

## Aux Language Card (`$D000-$FFF9`) Policy

The legacy `"ALTZP stays off"` rule is lifted strictly for
`a2_aux_lc_bounce_xfer` (`platforms/apple2/memory_aux.s`):

1. `hal_platform_init_early` calls `a2_aux_lc_init_vectors` to install
   port-owned Aux interrupt vectors at Aux `$FFFA-$FFFF` (`NMI` ->
   `a2_aux_nmi_rti`, `RESET` -> `a2_aux_reset_stub`, `IRQ/BRK` ->
   `a2_aux_nmi_rti`). Data is restricted to `$D000-$FFF9`
   (`A2_LC_MAX_DATA_END`).
2. `a2_aux_lc_bounce_xfer` stays in resident `< $7C00`, wraps each transfer in
   `PHP; SEI`, captures Main `$C011` (`RDBNK2`) and `$C012` (`RDLCRAM`) before
   asserting `$C009` (`ALTZP=1`), performs **zero** ZP (`$00-$FF`) or stack
   (`$0100-$01FF`) accesses while `ALTZP=1`, selects Read-RAM WP
   (`$C080`/`$C088`) for reads or two consecutive `$C083`/`$C08B` reads for
   writes, copies `1..16` bytes via Main `$02E0-$02EF` using `abs,x`, clears LC
   write-enable (`bit $C080`), asserts `$C008` (`ALTZP=0`), and restores the
   exact saved Main LC switch before `PLP`.
3. **Hardware pitfall (`MAME apple2ee`):** Reading `A2_LC_SWITCH_BASE,x`
   (`$C080,x`) overwrites `A` with open-bus garbage, so `tax` must run *before*
   the first `$C080,x` read.

## Zero-Page Policy and Thunk Addresses

Platform owns `$90-$EF`:

| Range | Owner |
| --- | --- |
| `$90-$93` | Entropy counters (4 B, ticked in input wait loop) |
| `$94` | Aux/cache state flags |
| `$95-$97` | MLI scratch, storage phase byte |
| `$98-$BF` | Reserve |
| `$C0-$CF` | `a2_aux_read_byte` thunk (16 B): `sta $C003 / lda (zp_map_ptr),y / sta $C002 / rts` + aux |
| `$D0-$DF` | `a2_aux_read_block` thunk (16 B): small RAMRD-on copy loop |
| `$E0-$EF` | Reserve (IIc deltas) |

- Only RAMRD-on *reads* require ZP execution (instruction-fetch trap);
  main→aux writes run from ordinary resident code under RAMWRT.
- AUXMOVE is firmware ROM: callable from resident code; wrapper saves/
  restores `$3C-$43` (8 B). INTC3ROM selection (`$C00B`) pinned at boot.
- MLI sequences: blanket `$02-$8F` save/restore (142 B buffer at
  `$0200-$028D`) + thunk reinstall afterward. Verified against
  the ProDOS 8 TRM (prodos8.com/docs/techref/memory-use/, §3.3.1): the
  MLI uses `$40-$4E` (restored before each call completes) and its
  disk driver uses `$3A-$3F` (not restored) — the entire MLI ZP
  footprint sits inside the core window; high ZP is never touched.
- Thunks installed at boot, reinstalled by the storage adapter. The M1
  contract checker asserts thunk residency and the `$C0-$DF` span.

## MAME ROM Set Pitfalls (verified with MAME 0.288)

Older Apple II romsets are missing two ROMs that MAME 0.288 requires, and the
failure modes are silent:

- `341-0028-a.rom` — the Disk II controller P6 LSS state-machine PROM
  (MAME `d2fdc`/`wozfdc` device). Missing or zeroed: the data latch never
  fills, so the boot ROM spins forever at `$C65E` waiting for the
  `D5 AA 96` prologue.
- `341-0132-d.e12` — the AY3600 keyboard decode ROM. Missing or zeroed:
  every keypress decodes to `$00`. The game boots but ignores all input.
  MAME's X1 matrix wires the row as `Q,W,E,R,Y,T,U,I,O` (`T`/`Y` order differs
  from the keycap row), which a synthesized table must match.
- `sc01a.bin` — Votrax speech ROM for the default sl4 Mockingboard (inert for
  this game; any content works).
- Input scenarios post keys through the `:X0`-`:X8` ioport matrix fields
  (`field:set_value`), not `natkeyboard:post()`, and must hold keys for
  ~30 ms emulated to avoid the IIe 15 Hz typematic repeat.

## Legal Modal (`LEGALUI`) & Verification Gates

- `LEGALUI` is an uncached modal loaded on Title `A` (About) or Help `L` into
  main RAM `$A400-$B9FF` with no auxiliary cache slot; see
  [LEGAL_VIEWER.md](LEGAL_VIEWER.md).
- Static contract gate: `make testapple2-memory-contract` and
  `make testapple2-memory-contract-selftest`
  (`platforms/apple2/check_memory_contract.py`).
- Runtime MAME gate: `make testapple2-runtime`
  (`platforms/apple2/harness_smoke.py`, requires `A2ROMS`).

## Disk Mode Numbering (`platforms/apple2/hal/storage_policy.s`)

`A2_DISK_MODE_TWO_DRIVE = 2` (separate save volume on another unit) and
`A2_DISK_MODE_SWAP = 3` (separate save volume sharing the program unit)
deliberately differ from Commodore mode `1` (one-drive swap); saves never live
on the game disk.
