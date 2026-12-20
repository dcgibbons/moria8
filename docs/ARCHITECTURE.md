# Architecture Reference

## Source Layout

| Path | Purpose |
| --- | --- |
| `Makefile` | Root build, disk, cartridge, run, and test wrapper across all ten platform ports |
| `core/6502/` | Platform-agnostic 6502/65C02 gameplay, UI, data, and utility modules |
| `core/z80/` | Platform-agnostic Z80 gameplay, UI, and catalog logic (parallel core for CP/M 2.2 Z80) |
| `core/8080/` | Platform-agnostic strict Intel 8080 gameplay, UI, and catalog logic (parallel core for CP/M 2.2 8080) |
| `platforms/commodore/Makefile` | Commodore build, disk, cartridge, run, and test orchestration |
| `platforms/commodore/c64/` | C64 entry, platform code, cartridge builder glue, tests, and harness scripts |
| `platforms/commodore/c128/` | C128 boot, VDC/MMU, dual-bank runtime, cartridge builder glue, tests, and harness scripts |
| `platforms/commodore/plus4/` | Plus/4 entry, TED platform code, cartridge builder glue, tests, and harness scripts |
| `platforms/commodore/vic20/` | VIC-20 UltiMem 8 MB & Penultimate+3dcr 280K entry, hybrid 24×24/40×24 video, Flash/SD2IEC HAL, tests, and memory-contract checker |
| `platforms/commodore/common/` | Shared Commodore KERNAL, disk, overlay, catalog, REU, and compatibility modules |
| `platforms/commodore/hal/` | Commodore HAL contract headers and shared service definitions (`hal_*.s`) |
| `platforms/shared/` | Cross-architecture modules shared by the eight 6502 ports (`save.s`, `save_slot_menu.s`, `legal_disk_stream.s`, `legal_entry.s`, shared catalog/item generators) |
| `platforms/apple2/` | Apple IIe entry, ProDOS/aux/LC platform code, MAME harness, and memory-contract checker |
| `platforms/cx16/` | Commander X16 entry, VERA/banked-RAM platform code, cartridge loader, `x16emu` TestBench harness, and memory-contract checker |
| `platforms/atari8/` | Atari 8-bit (800XL/65XE/130XE) entry, ANTIC/POKEY/SIO/130XE platform code, cartridge loader, MAME harness, and memory-contract checker |
| `platforms/bbcmaster/` | Acorn BBC Master 128 entry, Mode 0 `LYNNE`/Sideways RAM/DFS platform code, MAME harness, and memory-contract checker |
| `platforms/z80/cpm/` | CP/M 2.2 Z80 entry, BDOS HAL, ADM-3A/ANSI shadow diff renderer, 19 overlays, `MORIA8.DAT` loader, `cpm_runner` / `RunCPM` harness, and memory-contract checker |
| `platforms/8080/cpm/` | CP/M 2.2 Intel 8080 entry, BDOS HAL, ADM-3A/ANSI shadow diff renderer, 26 overlays, `MORIA8.DAT` loader, `cpm_runner` / `z80pack` harness, and strict-8080 memory-contract checker |
| `build/` | Generated payloads, disk images, cartridge images, checksums, and test scratch output |
| `data/` | Source data consumed by generators (`LICENSE`, `SOURCE-OFFER`, item/monster/title assets) |
| `tools/` | Build tools, asset converters, `cpm_runner`, packaging scripts, catalog/Huffman/cartridge generation, lint, and budget checkers |
| `artwork/` | Source artwork and public art credits |

Primary entry points are `platforms/commodore/c64/main.s`,
`platforms/commodore/c128/main.s`,
`platforms/commodore/plus4/main.s`,
`platforms/commodore/vic20/main.s`,
`platforms/apple2/main.s`,
`platforms/cx16/main.s`,
`platforms/atari8/main.s`,
`platforms/bbcmaster/main.s`,
`platforms/z80/cpm/main.asm`, and
`platforms/8080/cpm/main.asm`.

## Shared Runtime Modules

Shared modules cover turn sequencing, player state, dungeon generation,
line-of-sight, combat, monster AI, item and chest handling, stores, magic,
monster/item catalog lookup, save/load (Schema V3 `$23` with V2 `$22` upgrade), score handling,
Huffman/string banks, legal notice viewers, and common UI. Platform files
provide display, input, memory, and loader services behind target-specific HAL
APIs.

Entity data follows struct-of-arrays layout. Arithmetic should use the existing
math helpers, and random behavior should use the project RNG.

## Current Footprint

These figures come from the disk/bundle runtime payloads emitted by
`make build` (`tools/report_memory_budgets.py` + `build/<port>/` artifacts).
Payload byte counts exclude two-byte PRG load-address headers, standalone boot
stubs (`MORIA8.SYSTEM` / `boot.prg`), `title` art blobs, mutually exclusive cold
C128 `128.persist`, and the cold `legalui` overlay (`2,060–2,425` bytes).
Because every port externalizes the 279-species monster catalog and 361-item
`'ITM2'` catalog outside resident RAM, those catalog payloads are shown in
their own column alongside the resident/banked code and `12–13` mutually
exclusive overlays.

| Port | Resident + banked/aux | Monster + item catalogs | Overlay total (`classes`) | Largest overlay | Flat contiguous (`res + ovl` / incl. catalogs) |
| --- | ---: | ---: | ---: | ---: | ---: |
| C64 | 53,743 bytes | 24,288 bytes | 49,369 bytes (13) | 4,058 bytes | 103,112 B (100.7 KiB) / 127,400 B (124.4 KiB) |
| C128 | 57,077 bytes | 18,949 bytes | 43,388 bytes (12) | 4,076 bytes | 100,465 B (98.1 KiB) / 119,414 B (116.6 KiB) |
| Plus/4 | 50,724 bytes | 24,288 bytes | 50,986 bytes (13) | 4,088 bytes | 101,710 B (99.3 KiB) / 125,998 B (123.0 KiB) |
| VIC-20 (UltiMem 8 MB) | 52,712 bytes | 15,686 bytes | 52,623 bytes (13) | 6,856 bytes | 105,335 B (102.9 KiB) / 121,021 B (118.2 KiB) |
| VIC-20 (+3dcr 280K) | 51,714 bytes | 15,569 bytes | 51,510 bytes (13) | 6,856 bytes | 103,224 B (100.8 KiB) / 118,793 B (116.0 KiB) |
| Apple IIe | 50,663 bytes | 15,569 bytes | 56,834 bytes (13) | 5,632 bytes | 107,497 B (105.0 KiB) / 123,066 B (120.2 KiB) |
| Commander X16 | 48,791 bytes | 15,686 bytes | 55,648 bytes (13) | 7,142 bytes | 104,439 B (102.0 KiB) / 120,125 B (117.3 KiB) |
| Atari 8-bit | 50,409 bytes | 23,381 bytes | 49,872 bytes (13) | 4,071 bytes | 100,281 B (97.9 KiB) / 123,662 B (120.8 KiB) |
| BBC Master 128 | 46,793 bytes | 18,949 bytes | 54,828 bytes (13) | 5,822 bytes | 101,621 B (99.2 KiB) / 120,570 B (117.7 KiB) |
| CP/M 2.2 (Z80) | 21,621 bytes | 25,398 bytes | 71,303 bytes (19) | 5,032 bytes | 92,924 B (90.7 KiB) / 118,322 B (115.5 KiB) |
| CP/M 2.2 (Intel 8080) | 20,714 bytes | 25,398 bytes | 78,944 bytes (26) | 4,856 bytes | 99,658 B (97.3 KiB) / 125,056 B (122.1 KiB) |

Notes on the disk payload sums:

- **C64 / Plus/4**: `moria8.prg` (`49,685` B) and `moria4.prg` (`47,709` B)
  include init-only startup tails past `MAP_BASE` (`InitTail` ends at `$CA15`
  and `$CA5D`, respectively) that are overwritten once the first map generates.
- **VIC-20 (UltiMem / +3dcr)**: Resident + banked sum covers `moria8.res.prg`,
  `vic.lowtramp`, `vic.bank` (`VicRuntime`), `vic.blk3{main,mon,aux}`,
  `vic.auxdata`, and `vic.huffdata` (plus `+3dcr` `p3.bank{1,2,3,5}` and
  `p3.fixed{a,b}` internal stubs); `13` overlays include co-resident Bank 16
  split `ovl.home` + `ovl.title`.
- **C128**: `57,077` B sums `moria128.prg`, common runtime payloads
  (`128.proj`, `128.input`, `128.fdisk`, `128.runtime`), `128.bank`, `128.play`,
  and Bank 1 Huffman (`128.huff`, `128.hvec`); `128.persist` (`4,488` B) shares
  the `$AF00-$CFFF` slot with `128.play`.
- **Atari 8-bit**: Catalog sum reflects `279 × 57 B` Phase 5 monster records
  (`15,903` B) + `'ITM2'` `ITEM.CAT` (`7,478` B); on DOS 2.5 `.atr` disk,
  `MONSTER.CAT` is padded to 2 records per 125-byte sector (`17,432` B raw).
- **CP/M 2.2 (Z80 & Intel 8080)**: Resident `MORIA8.COM` is `21,621` B
  (`0x0100–0x5574`) on Z80 and `20,714` B (`0x0100–0x51E9`) on 8080; all `.ovl`
  payloads (`19` overlays summing `71,303` B incl. `ovl_legal` `1,774` B on Z80;
  `26` overlays summing `78,944` B incl. `ovl_legal` `1,505` B on 8080), the
  packed `MONSTER.CAT` (`17,920` B, 2×57 B per 128 B record), `'ITM2'`
  `ITEM.CAT` (`7,478` B), Huffman bitstream, title art, `LICENSE`, and
  `SOURCE-OFFER` are packed into the single random-access `'M8CP'` container
  `MORIA8.DAT` (`103,296` B = `807 × 128` B records on Z80; `111,488` B =
  `871 × 128` B records on 8080).

The overlay and banked-catalog architecture is therefore load-bearing: every
port would far exceed a flat 64 KB address space if all resident code,
catalogs, and overlays had to coexist continuously.

## Screen Ownership

Screen redraws must be owned by the view being entered, not by incidental
cleanup in the caller. Full-screen views should establish their whole visible
contract before drawing dynamic text; modal or overlay exits should restore the
gameplay view through the platform-safe full-screen clear path before rendering
viewport, status, and messages.

The title screen has an explicit shared clear contract:

- `title_clear_full_screen` clears all rows before and after title-art loading,
  removing loader/status residue before the title art is rendered.
- `title_clear_below_menu` clears only the title screen's unowned lower band
  between the title art bottom border and the system-information row. On the
  25-row targets this is rows 20–22; row 19 is title-art border, row 23 is
  system information, and row 24 is left untouched.
- C128 mirrors the same behavior in its resident title/menu code, including the
  Bank 1 title-art cache path.

Gameplay-view restoration uses `ui_clear_full_screen_safe` rather than raw
platform clears so all ports can preserve their own clear semantics while still
rebuilding the viewport from a clean screen.

## C64 Runtime Model

- BASIC stub loads and enters machine code (`$0801`).
- BASIC ROM is banked out after startup so RAM under `$A000-$BFFF` holds
  program code/data.
- Forever-resident code (`Default`) runs `$0801-$BFDB` (`47,067` B, asserted
  `<= MAP_BASE`, `36` B free); `InitTail` continues to `$CA15` (`49,685` B total,
  asserted `<= CATALOG_IDX_LOAD`) and is overwritten once the map builds.
- `$C000-$CEFF` owns the compact live 80x48 map (`3,840` B); `$CE00` doubles at
  boot as `CATALOG_IDX_LOAD` for `monster.idx`/`item.idx`.
- `$CF00-$CFFF` owns the fixed 256-byte floor-item table.
- Hidden RAM under `$D000-$DFFF` (`SEI + BANK_ALL_RAM` `$30`):
  - `$D000-$D3FF`: `CATALOG_NAME_POOL` (32 active species × 32 B).
  - `$D400-$D4FF`: `CATALOG_HIDDEN` (monster level index + sector tables).
  - `$D500-$D6FF`: `C64HuffIndex` (`496` B Huffman string index).
  - `$D700-$DEFF`: `C64HiddenAux` (`zp_save_buf` `$D700-$D78D` 142 B on disk,
    `msg_history` `$D78E-$D8CD` 320 B, `recall[279]` `$D8CE-$DD29` 1,116 B,
    and disk `ITEM_PICKUP_CACHE` `$DD2A-$DEFF` 470 B).
  - `$DF00-$DFFF`: strictly untouched (`REU` / cartridge I/O reserve).
- `$E000-$EFFF` is the overlay window (`13` mutually exclusive classes:
  `ovl.start`, `ovl.town`, `ovl.death`, `ovl.modal`, `ovl.gen`, `ovl.help`,
  `ovl.ui`, `ovl.items`, `ovl.spell`, `ovl.chest`, `ovl.home`, `ovl.storage`,
  `ovl.title`, plus cold `legalui`).
- `$F000-$FFF9` holds `64.bank` banked runtime payload (`$F000-$FFD9`, `4,058` B) below CPU vectors (`$FFFA-$FFFF`).
- Disk catalog files on `.d64` (loaded/streamed on demand and optionally cached
  into Commodore REU): `monster.cat1..4`, `monster.ext`, `monster.idx`,
  `item.cat`, `item.idx`.

Current disk product payloads (`build/c64/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `moria8.prg` (`Default <= $C000` / full w/ `InitTail`) | `$0801-$BFDC` / `$CA16` | 47,067 / 49,685 bytes |
| `C64HuffIndex` | `$D500-$D6F0` | 496 bytes |
| `C64HiddenAux` | `$D700-$DF00` | 2,048 bytes |
| `64.bank` | `$F000-$FFDA` | 4,058 bytes |
| `ovl.start..ovl.title` (13 overlays) | `$E000-$EFDA` | 3,574–4,058 bytes each |
| `legalui` (cold legal screen) | `$E000-$E979` | 2,425 bytes |

### C64 Cartridge Model (`moria8-c64.crt`)

- Builds under `-define C64_CARTRIDGE` into `build/c64-cart/` (`moria8-c64.crt`):
  CRT Type 32 `512 KB` banked ROML format (`147,808` B CRT file: `17` sparse
  8 KB ROML CHIP packets = `139,264` B [`134,611` B used / `385,024` B free
  in the `512 KB` ROML space at `$8000-$9FFF` selected via `$DE00`] plus `1`
  8 KB Ultimax boot `ROMH` CHIP packet at `$E000-$FFFF` = `18` packets total).
- Stores `23` assets (`126,419` B) indexed by 8-byte descriptors at `$8100`:
  boot loader copies `moria8.prg` (`$0801-$B64A`, `44,618` B; `InitTail` to
  `$BA82`, `45,698` B) and `64.bank` (`4,058` B) into RAM via `$033C-$03FB`
  scratch before entering `$080E`.
- `C64HiddenAux` drops `zp_save_buf` and disk pickup caching (`1,578` B used /
  `2,048` B cap); `13` overlays, `MONSTER.CAT`, `MONSTER.EXT`, `ITEM.CAT`,
  `legalui` (`2,148` B), `LICENSE`, and `SOURCE-OFFER` stream directly from ROML
  banks without disk swaps or REU overhead. Character saves (Save Format V3
  `"M8SV"`, `$23`; upgrades V2) still target IEC drives `8–11`.
- **Hardware & VICE notes:** Launch in VICE with
  `x64sc +easyflashcrtwrite -cartcrt` so VICE does not rewrite the `.crt` file.
  The cartridge intentionally uses EasyFlash subtype `0` (without UCI) because
  subtype `1` exhibits different banking/UCI behavior on C64 Ultimate firmware;
  avoid mapping ACIA over `$DE00`. Automatic turbo probes `$D031` directly
  (independent of UCI), saving/restoring the full register around nested bursts
  when C64U/U64 register-controlled turbo is enabled (reads `$FF` and skips
  otherwise).

## Plus/4 Runtime Model

The Plus/4 port follows the C64 40-column gameplay model and overlay strategy,
but TED screen/color ownership (`$0800-$0FFF`) and KERNAL workspaces move
product start and payload boundaries.

- BASIC stub loads at `$1001`.
- Forever-resident `Default` spans `$1001-$C758` (`46,936` B, asserted
  `<= MAP_BASE $C800`); `InitTail` runs to `$CA5D` (`47,709` B, asserted
  `<= CATALOG_IDX_LOAD $D600`) and is overwritten once the map builds.
- `$0400-$07FF` doubles: `ovl.gen` uses all `1,024` B as
  `DUNGEON_GEN_SCAN_SCRATCH` (`SEI` + all-RAM `$FF3F`); outside `ovl.gen`,
  caches dodge Plus/4 KERNAL workspaces (`$0400-$04FF` 256 B monster catalog
  LRU cache; `$0500-$05FF` KERNAL reserved; `$0600-$07AF` 432 B disk item
  pickup cache; `$07B0-$07FF` KERNAL reserved).
- `$C800-$D6FF` owns `MAP_BASE` (`$C800-$D6FF`); `$D700-$D7FF` owns
  `FLOOR_ITEM_BASE`.
- `$D800-$DFFF` hidden RAM under `$FF3F` (`PLATFORM_TIER_NAME_POOL_BASE`):
  - `$D800-$DBFF`: `CATALOG_NAME_POOL` (32 active species × 32 B).
  - `$DC00-$DCFF`: `CATALOG_HIDDEN` (`247` B disk / `117` B cart).
  - `$DD00-$DEFF`: `Plus4HuffIndex` (`496` B).
  - `$DF00-$DFFF`: `Plus4HighBss` (`127` B used at `$DF00-$DF7E`: `64` B disk
    `item_cat_sec_buf` + `63` B `item_cat_idx_data`, `129` B free to `$DFFF`;
    unused on cart).
- `$E000-$EFFF` is the overlay window (`13` overlays + cold `legalui`).
- `$F000-$FBC6` holds `4.bank` banked runtime payload (`3,015` B), strictly asserted below
  the hardware-visible `$FC00` TED/banking page ceiling.

Current disk product payloads (`build/plus4/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `moria4.prg` (`Default <= $C800` / full w/ `InitTail`) | `$1001-$C759` / `$CA5E` | 46,936 / 47,709 bytes |
| `Plus4HuffIndex` | `$DD00-$DEF0` | 496 bytes |
| `Plus4HighBss` | `$DF00-$DF7F` | 127 bytes |
| `4.bank` | `$F000-$FBC7` | 3,015 bytes |
| `ovl.start..ovl.title` (13 overlays) | `$E000-$EFF8` | 3,689–4,088 bytes each |
| `legalui` (cold legal screen) | `$E000-$E832` | 2,098 bytes |

### Plus/4 Cartridge Model (`moria8-plus4.crt`)

- Builds under `-define PLUS4_CARTRIDGE` into `build/plus4-cart/`
  (`moria8-plus4.crt`): `c264 magic cart` (VICE CRT Type 1, `$FDD2` `C1LO` +
  `$FDFE` bank select, `16 × 16 KB` = `256 KB`, `143,242` B used / `118,902` B
  free, `23` assets = `126,858` B indexed at `$8100`).
- Enters at `$100E`; streams `13` overlays (`ovl.home` `4,088` B, `ovl.storage`
  `4,062` B), `MONSTER.CAT`, `MONSTER.EXT`, `ITEM.CAT`, `legalui` (`1,915` B),
  and legal docs directly from `$8000-$BFFF` ROM. Eliminates disk
  catalog/pickup caches (`Default` `$1001-$C0EC` `45,292` B, `InitTail`
  `45,991` B, `4.bank` `$F000-$FAF9` `2,810` B, `Plus4HighBss` `0` B used),
  while saves (Save Format V3 `"M8SV"`, `$23`; upgrades V2) use IEC drives `8–11`.
- **Hardware banking notes:** `$FDD2` selects external `C1LO` + KERNAL (when
  `$FF3E` ROM is enabled); `$FDD1` selects the built-in 3-plus-1 Function ROM,
  **not** external `C1LO`. Plus/4 KERNAL reset (`$FFF6 -> $FC1E`) enters `$8000`
  at `$FC4E` whenever `$8006 == $01` **before** `IOINIT` (`$FF84`), `RAMTAS`
  (`$FF87`), `RESTOR` (`$FF8A`), or `CINT` (`$FF81`) have run, so
  `cartridge_boot.s` calls all four before copying `moria4.prg` and parking the
  TED cursor off-screen.

## Commodore VIC-20 Runtime Model

The Commodore VIC-20 port runs on an unexpanded VIC-20 (`MOS 6502` NTSC/PAL,
4-voice VIC-I audio `$900A-$900E`, hybrid `24×24` color native character
gameplay `$9005=$C2` ↔ `40×24` monochrome `160×192` bitmap modals `$9005=$CC`)
in two expansion targets documented in `docs/VIC20_MEMORY_CONTRACT.md`:

- **UltiMem 8 MB (`moria8-vic20.crt`, `moria8-vic20.zip`):** Permanently maps
  `19 KB` of UltiMem SRAM across `RAM123` (`$0400-$0FFF`: `FLOOR_ITEM_BASE`,
  `CREATURE_BASE`, `vic_char_shadow`, `VicLowTramp`, `vic_bounce_buf`) and
  `BLK1..2` (`$2000-$5FFF`: `PLATFORM_TIER_NAME_POOL_BASE` + `VicResident`),
  plus bank-switched `BLK3` (`$6000-$7FFF`, 8 KB) and `BLK5` (`$A000-$BFFF`),
  switches `BLK3` (`$6000-$7FFF`) across `VicBlk3Main` (Bank 3),
  `VicBlk3Monster` (Bank 4), and `VicBlk3Aux` (Bank 18), and maps `BLK5`
  (`$A000-$BFFF`) across Flash Sectors `0..2` (`Banks 0..23` game ROM:
  boot/fonts/`TITLE`/`LICENSE`/`SOURCE-OFFER`, `VicRuntime` Bank 5, 13 overlays
  in Banks `6..17` with split Bank 16 `Home`+`Title`, `LEGALUI`+`MONSTER.EXT`
  Bank 19, `MAP_BASE`+`VicAuxData` Bank 20, `VicHuffData` Bank 21, `MONSTER.CAT`
  Bank 22, `ITEM.CAT` Bank 23), Flash Sectors `3..7` (`Banks 24, 32, 40, 48, 56`
  for 4 writable Save V3 slots + `VC.HALL.FAME`), and `1 MB` SRAM shadow banks
  (`4..21`, `24` recall, `25` save staging). Optional IEC `.d64` saves are
  also selectable in `D)isk Setup`.
- **Penultimate+3dcr 280K (`moria8-vic20-p3.d64`, `moria8-vic20-p3.zip`):**
  Targets `$9806` all-or-nothing `8 × 35 KB` bank switching with `14–18`-cycle
  hardware settle stubs (`P3FixedA` `$0334-$03CD`, `P3FixedB` `$0293-$02FE`) in
  unbanked internal RAM, four zero-copy native bank engines (`P3Bank1Code` font
  blitter, `P3Bank2Code` recall/map, `P3Bank3Code` Huffman, `P3Bank5Code`
  uncompressed `ITEM.CAT`), SD2IEC auto-ready persistence (`disk_setup_done=2`),
  and `MORIA8.PRG` + `M8B0..6.PRG` bank bundles.

## Apple IIe Runtime Model

The Apple IIe port is ProDOS-based, 80-column (plain NMOS 6502 opcodes only),
and partitions a 128 KB Apple IIe across Main RAM, Aux RAM, and the Aux
Language Card (`$D000-$FFF9`). Memory rules live in
`docs/APPLE2_MEMORY_POLICY.md`.

- `MORIA8.SYSTEM` (`$2000-$231D`, `798` B ProDOS `SYS`) opens and streams the
  single-open `MORIA8.PAK` container (`22/42` entries, `111,851` B total; ProDOS
  `.po` image uses `267/280` blocks) into Main, Aux, and Aux Language Card RAM
  before jumping to resident entry.
- Main RAM:
  - `$0200-$028D`: `zp_save_buf` (`142` B `< $0290` MLI pathname).
  - `$02E0-$02F4`: ZP-free `ALTZP=1` Aux Language Card 16-byte bounce + args.
  - `$0301-$033A`: `MainLowScratch` (`58` B `< $033C` dungeon door scan).
  - `$0A00-$7B9D`: Always-resident `moria8a2.prg` (`29,086` B, `<= $7C00`, `98` B free).
  - `$7C00-$9FC4`: `A2.PLAY` play/modal slot (`9,157` B, `< $A000`, `59` B free).
  - `$A000-$A3FF`: `PLATFORM_TIER_NAME_POOL_BASE` (1 KB).
  - `$A400-$B9FF`: Overlay window (`13` overlay classes + cold `legalui`).
  - `$BB00-$BFFF`: ProDOS MLI staging buffer + MLI global page (`JSR $BF00`).
- Aux RAM (`$0000-$BFFF`, accessed via ZP `AuxRead`/`AuxWrite` & `MapRead`/`MapWrite` thunks):
  - `$0200-$03FF`: `A2_AUX_SCRATCH` (`512` B reserved below Aux text page).
  - `$0400-$07FF`: 80-col even-column text page.
  - `$0800-$3B0B`: Live `198x66` dungeon map (`13,068` B).
  - `$3B0C-$4EF0`: `A2.AUXDATA` (`5,093` B, cap `$5000`).
  - `$5000-$66E2`: `A2.CATALOG` monster catalog fields (`5,859` B, cap `$6700`).
  - `$6700-$8CFF`: Preloaded overlay cache slots: `OVL.UI` (`$6700-$6EFF`, `8` pages),
    `OVL.SPELL` (`$6F00-$82FF`, `20` pages), `OVL.MODAL` (`$8300-$8CFF`, `10` pages).
  - `$8D00-$A99E`: `A2.HUFFDATA` (`7,327` B, cap `$AA00`).
  - `$AA00-$BFFF`: Preloaded `OVL.ITEMS` cache slot (`5,474` B, cap `$BFFF`).
- Aux Language Card (`$D000-$FFF9`, `~16` KB; `10,826` / `16,378` B used via
  `a2_aux_lc_bounce_xfer`):
  - Bank 1 `$D000-$D45B`: persistent `recall[279]` (`1,116` B).
  - Bank 2 `$D000-$D8B7`: `A2.CATEXT` (`2,232` B, unpacked from PackBits `A2.CATEXT.PB` `1,228` B).
  - High RAM `$E000-$FD35`: `'ITM2'` `ITEM.CAT` (`7,478` B).

Current product payloads (`build/apple2/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `MORIA8.SYSTEM` (`moria8.system.prg`) | `$2000-$231E` | 798 bytes |
| `moria8a2.prg` | `$0A00-$7B9E` | 29,086 bytes |
| `A2.PLAY` | `$7C00-$9FC5` | 9,157 bytes |
| `A2.AUXDATA` | aux `$3B0C-$4EF1` | 5,093 bytes |
| `A2.CATALOG` | aux `$5000-$66E3` | 5,859 bytes |
| `A2.HUFFDATA` | aux `$8D00-$A99F` | 7,327 bytes |
| `A2.CATEXT` / `ITEM.CAT` | Aux LC B2 `$D000` / Hi `$E000` | 2,232 / 7,478 bytes |
| `ovl.start..ovl.title` (13 overlays) | `$A400-$BA00` window | 1,000–5,632 bytes each |
| `legalui` (cold legal screen) | `$A400-$AD07` | 2,311 bytes |

## C128 Runtime Model

The C128 build runs game code in Bank 0 except for scoped Bank 1 data/cache
accesses via common-RAM MMU helpers, and stores `'ITM2'` item records in 16 KB
VDC RAM (disk) or cartridge ROM (cartridge) while keeping 80-column VDC text
output behind HAL. Authoritative constants and overlap asserts live in
`platforms/commodore/c128/memory128.s` and `docs/C128_MEMORY_CONTRACT.md`.

### Bank 0

| Range | Owner |
| ---: | --- |
| `$0000-$03FF` | Zero page, stack, vectors |
| `$0400-$07FF` | Scratch/BFS path area; VDC renderer row staging at `$0500-$05E9` |
| `$0A80-$0AF7` | `128.proj` common projectile runtime (`120` B) |
| `$0B00-$0BFD` | `128.input` common raw-input runtime (`254` B) |
| `$0C00-$0D51` | MMU/KERNAL save bytes + common MMU helper blob (`$0C06+`; cart adds 32 B chunk bounce up to `$0D51`) |
| `$0D60-$0FD1` | `128.fdisk` common feature-disk payload (`626` B disk / `579` B cart `< $0FB0`) |
| `$1000-$19F2` | `128.runtime` low runtime payload (`2,547` B `<= FLOOR_ITEM_BASE`) |
| `$1A00-$1AFF` | Floor-item table |
| `$1B00-$1BFF` | Creature scratch |
| `$1C01-$AEB8` | Consolidated `moria128.prg` resident image (`37,560` B, asserted `<= $AF00`; includes `112 B` `c128_huff_tree_mirror` `C128M-022` and boot/loaders/world/item/store/catalog glue) |
| `$AF00-$C087` | `128.persist` save/modal payload when loaded (`4,488` B) |
| `$AF00-$CF96` | `128.play` gameplay payload when loaded (`8,343` B, mutually exclusive with `128.persist`, `< $D000`) |
| `$D000-$DFFF` | I/O hole; forbidden to Bank 0 runtime payloads |
| `$E000-$EFFF` | Overlay execution window (`12` classes + cold `legalui`) |
| `$F000-$FEDD` | `128.bank` reloadable banked runtime payload (`3,806` B, asserted `<= $FF00`) |

### Bank 1 & 16 KB VDC RAM

| Bank 1 Range | Owner |
| ---: | --- |
| `$0000-$0FFF` | 4 KB common RAM (shared with Bank 0; not cache-safe) |
| `$1000-$3FFF` | Cached hot overlays: `OVL_UI` (`$1000`), `OVL_HELP` (`$2000`), `OVL_ITEMS` (`$3000`) |
| `$4000-$730B` | Live `198x66` dungeon/town map (`MAP_BASE`, `13,068` B) |
| `$7400-$7A5F` | `Bank1DB`: `recall[279]` (`$7400-$785B`, `1,116` B) + `zp_save_buf` (`$785C-$78E9`, `142` B) |
| `$7A60-$9567` | Monster catalog region: `PLATFORM_TIER_NAME_POOL_BASE` (`$7A60-$7E5F`, `1,024` B) + `128.cat` (`$7E60-$9542`, `5,859` B) |
| `$9568-$97FF` | Title-art session cache |
| `$9800-$9FFF` | `$9800-$9AFF` reserved (`OVL_MODAL` uncached, `C128_OVERLAY_MODAL_CACHE_PAGES = 0`, `C128M-019`) + `OVL_DISARM` (`$9B00-$9FFF`, `5` pages, incl. `repeat_prefix_cold.s`) |
| `$A000-$AFFF` | `OVL_STARTUP` boot slot, later overwritten post-startup by `128.cnm` catalog names (`$A000-$AD33`, `3,380` B) |
| `$B000-$CFFF` | Cached overlays: `OVL_TOWN` (`$B000`), `OVL_DEATH` (`$C000`) |
| `$D000-$DFFF` | `Bank1High` under `SEI + $7F NOIO` via `< $4000` trampoline: `128.cex` (`$D000-$D8B7`, `2,232` B) + store reserve (`$D8B8-$DCB7`, `1,024` B) + `msg_history` (`$DCB8-$DF37`, `640` B) |
| `$E000-$EFFF` | Cached overlay: `OVL_DUNGEON_GEN` |
| `$F000-$FEFF` | Top common (`128.huff` in physical Bank 1 `$F000-$FEEA`, `3,819` B; `$FFFA-$FFFB` `128.hvec` NMI bridge) |

On disk (`moria8-c128.{d64,d71,d81}`), the `12` overlays are `ovl.start`,
`ovl.town`, `ovl.death`, `ovl.modal`, `ovl.gen`, `ovl.help`, `ovl.ui`,
`ovl.items`, `ovl.disarm`, `ovl.chest`, `ovl.home`, and `ovl.storage` (`ovl.start`,
`ovl.modal`, `ovl.chest`, `ovl.home`, and `ovl.storage` are cold/uncached; `title`
renders via `128.persist` and Bank 1 session cache rather than an `$E000`
title overlay). On 16 KB VDC systems, because Bank 1 has no spare slot for
`'ITM2'` `item.cat` (`7,478` B), the disk build partitions the **16 KB physical VDC RAM**:
`$1100-$1FFF` holds bytes `0..3839` and `$2008-$3C6D` packs bytes `3840..7477`
into the unused upper 8 bytes (`+$08..+$0F`) of each 16-byte `$2000-$3FFF` VDC
font slot, leaving display/attribute RAM intact on both 16 KB and 64 KB VDCs.
When a **256 KB MMU RAM expansion** is auto-detected at boot
(`c128_detect_256k`, `C128M-018`, `MMU_RAM_BANK2 = $BE`), disk builds preload all
remaining cold overlays (`128.start`, `128.chest`, `128.home`, `128.storage`,
`128.modal`), `LEGALUI`, `128.play`, and `128.persist` into Bank 2
(`$1000-$A3FF`), eliminating Program Disk swaps across gameplay, `Shift+V`,
Disk Setup, Save, Load, and Game Over. When a **64 KB VDC upgrade** is
auto-detected (`vdc_detect_64k`, `C128M-022`), `item.cat` maps linearly into
`$4000+` and VDC `$4000-$F3FF` caches those cold payloads whenever Bank 2 RAM is
absent.

Current disk product payloads (`build/c128/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `moria128.prg` | `$1C01-$AEB9` | 37,560 bytes |
| `128.proj` / `128.input` / `128.fdisk` / `128.runtime` | `$0A80–$19F3` | 120 / 254 / 626 / 2,547 bytes |
| `128.persist` / `128.play` (mutually exclusive) | `$AF00-$C088` / `$CF97` | 4,488 / 8,343 bytes |
| `128.bank` | `$F000-$FEDE` | 3,806 bytes |
| `128.cat` / `128.cnm` / `128.cex` / `128.huff` | Bank 1 | 5,859 / 3,380 / 2,232 / 3,819 bytes |
| `item.cat` (to 16 KB VDC RAM on disk) | VDC `$1100` + `$2008+` | 7,478 bytes |
| `ovl.*` (12 overlays) | `$E000-$EFEC` | 740–4,076 bytes each |
| `legalui` (cold legal screen) | `$E000-$E87D` | 2,173 bytes |

### C128 Cartridge Model (`moria8-c128.crt`)

- Builds under `-define C128_CARTRIDGE` into `build/c128-cart/` (`moria8-c128.crt`):
  Magic Desk 128 External Function ROM (`$8000-$BFFF`, VICE CRT Type 4,
  `16 × 16 KB` = `256 KB`, `143,339` B used / `118,805` B free), with `30/32`
  asset descriptors (`126,955` B) indexed at `$8100`.
- Boot code (`RomBoot <= $80FF`) selects cartridge banks via `$DE00`, runs Bank 0
  `cart_reader` (`$1FBF-$220E`, `592` B under `MMU_CR=$3A`) plus bottom-common
  `mmu_common_cart_copy_chunk` (`$0FB0-$0FF8`, `73` B, `7` B free `< $1000`; 32 B bounce at `$0D2E-$0D51`)
  to populate Bank 0 (`moria128` `$1C01-$AC79` `36,985` B, `128.fdisk` `579` B),
  common slots, Bank 1 data (`128.cat`, `128.cnm`, `128.cex`, `128.huff`,
  `title`), overlays, and `legalui` (`2,025` B).
- `hal_item_cat_cart_read_byte` reads `'ITM2'` `ITEM.CAT` directly byte-by-byte
  from MD128 ROM (`$3A`), eliminating VDC `item.cat` staging and freeing Bank 0
  resident bytes while keeping disk saves (Save Format V3 `"M8SV"`, `$23`;
  upgrades V2) on IEC drives `8–11`.

## C128 MMU Rules

- Runtime normally executes in Bank 0 all-RAM mode with I/O visible.
- Map access goes through MMU-safe helpers; VDC render paths must not raw-read
  Bank 1 map pointers.
- KERNAL calls use explicit KERNAL entry/exit paths.
- `$1000-$3FFF` is not common RAM in the shipping runtime.
- `$D000-$DFFF` is not safe executable RAM with I/O visible; Bank 1 `$D000-$DFFF`
  reads/writes execute from bottom common (`< $4000`) under `SEI + $7F NOIO`.
- `$D506` common RAM configuration is a system invariant.

## Runtime-Loaded Code Contract

For any C128 routine that is loaded from disk, copied at startup, recopied
later, banked, or entered through a trampoline, verify all five facts together:

1. Linked symbol address
2. PRG load address/header
3. Destination bank at load time
4. Visible execution bank at the call site
5. Source-span survival for later recopies

Asserting only the trampoline address is insufficient. The callee placement and
the staged source span must also be covered by assertions or direct inspection.

## Commander X16 Runtime Model

The Commander X16 port is 80-column (65C02 @ 8 MHz, VERA text in VRAM `$1B000`),
uses unbanked low RAM (`$0801-$9EFF`) for a unified resident + gameplay image
plus the tier-name pool, and switches the `$A000-$BFFF` 8 KB banked RAM window
via ZP `$00`. Full rules live in `docs/CX16_MEMORY_CONTRACT.md`.

- `$0400-$07FF` holds `FLOOR_ITEM_BASE` (`$0400`), `CREATURE_BASE` (`$0500`),
  `PLATFORM_HD_DECODE_BUF_BASE` / `DUNGEON_GEN_DOOR_SCAN_BASE` (`$0600`), and
  `CX16_ROW_STAGE_BASE` (`$0700`).
- `MORIA8.PRG`: `$0801-$93B3` (`35,763` B unified resident + play image,
  asserted `<= $9B00`).
- `PLATFORM_TIER_NAME_POOL_BASE`: `$9B00-$9EFF` (`1,024` B).
- `$9F00-$9FFF`: VERA / VIA1 / VIA2 hardware I/O hole (forbidden to code/data).
- `$A000-$BFFF` 8 KB banked RAM window (`23/64` banks allocated, `41` banks =
  `328` KB free):
  - Bank 0: reserved for CX16 KERNAL `KVARSB0`
  - Banks 1–2: live `198x66` dungeon map (`13,068` B)
  - Bank 3: `CX16.AUXDATA` (`$6000-$76C4`, `5,829` B)
  - Bank 4: `CX16.HUFFDATA` (`$8000-$9C1E`, `7,199` B; incl. Huffman catalog names)
  - Bank 5: `MONSTER.EXT` (`$A000-$A8B7`, `2,232` B extended monster catalog)
  - Bank 6: `ITEM.CAT` (`$A000-$BD35`, `7,478` B `'ITM2'` item catalog)
  - Banks 7–8: reserved extension banks
  - Banks 9–21: `13` preloaded overlays (`OVL.START`..`OVL.TITLE`, including
    `OVL.CHEST` Bank 18, `OVL.HOME` Bank 19, `OVL.STORAGE` Bank 20, `OVL.TITLE` Bank 21)
  - Bank 22: `TITLE` artwork (`626` B)
  - Bank 23: `MONSTER.CAT` (`$A000-$B757`, `5,976` B monster catalog fields)
  - Bank 24: cold `LEGALUI` (`$A000-$A80B`, `2,060` B, cap `$AE00`)
  - Banks 25–63: free / warm pool

Current disk/bundle product payloads (`build/cx16/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `MORIA8.PRG` | `$0801-$93B4` | 35,763 bytes |
| `CX16.AUXDATA` / `CX16.HUFFDATA` | Bank 3 `$6000` / Bank 4 `$8000` | 5,829 / 7,199 bytes |
| `MONSTER.CAT` / `MONSTER.EXT` / `ITEM.CAT` | Banks 23 / 5 / 6 (`$A000`) | 5,976 / 2,232 / 7,478 bytes |
| `OVL.*` (13 overlays) | `$A000-$BBE6` (Banks 9–21) | 630–7,142 bytes each |
| `LEGALUI` (cold legal screen) | Bank 24 `$A000-$A80C` | 2,060 bytes |

### Commander X16 Cartridge Model (`moria8-cx16.crt`)

- Builds into `build/moria8-cx16.crt` (`128 KB` = `8 × 16 KB` ROM Banks `32–39`
  mapped at `$C000-$FFFF` via ZP `$01`, `124,125` B used / `6,947` B free, `23`
  assets = `123,613` B indexed at `$C100`).
- Zero-bounce direct boot copy (`CART_COPY_STUB_ADDR = $0400`): because `$A000-$BFFF`
  banked RAM and `$C000-$FFFF` banked ROM never overlap, boot copies
  `MORIA8.PRG` (`35,735` B), `CX16.AUXDATA`, `CX16.HUFFDATA`, all `13` overlays,
  `TITLE`, `MONSTER.CAT`, `MONSTER.EXT`, and `ITEM.CAT` straight from ROM into
  RAM/HiRAM Banks `3–23`. `LEGALUI` (`2,047` B), `LICENSE`, and `SOURCE-OFFER`
  stream from ROM on demand; saves use HostFS/SD via KERNAL.

## Atari 8-Bit Runtime Model

The Atari 8-bit port targets the stock 64 KB Atari 800XL / 65XE (40-column
ANTIC Mode 2 display with DLI color zones and a 1 KB RAM font at `$0400-$07FF`)
and automatically detects 128 KB Atari 130XE extended RAM (`$4000-$7FFF` via
`PORTB` `$D301`) to cache overlays, `MONSTER.CAT`, and title artwork across
`247/256` 256-byte pages (`Slots 0..16`, `9` pages free). Full rules live in
`docs/ATARI8_MEMORY_CONTRACT.md`.

- `$0200-$031A` reserves Atari OS vectors, Page 2 display/timer shadows, and the
  `SIOV` DCB (`$0300-$030B`); `$0380-$03BF` holds `ATARI_DISPLAY_LIST`;
  `$0400-$07FF` holds `ATARI_CHARSET_BASE`; `$0800-$0BE7` holds `SCREEN_RAM`
  (all below `$4000` so OS ROM/130XE banking never disturbs ANTIC DMA).
- `LowHelpers` (`$0C00-$23BC`, `6,077` B, asserted `<= $4000`) holds `PORTB`
  banking, `EnterSio`/`ExitSio` bounce I/O, NMI/IRQ handlers, and 130XE cache
  routines (`xe_detect`, `xe_cache_stash`, `xe_cache_fetch`).
- Resident `Default` (`MORIA8.RES`, stored PackBits-compressed on `.atr` disk as
  `MORIA8.PKB` `41,147` B): `$0C00-$C0F2` (`46,323` B, asserted `<= $C100`).
- `MAP_BASE`: `$C100-$CFFF` (`80x48` live map, `3,840` B; `$C100-$C370` also
  stages `TITLE.DAT` at title screen before gameplay).
- `$D000-$D7FF`: immovable GTIA / POKEY / PIA / ANTIC hardware I/O hole.
- `$D800-$DFFF`: high resident tables under OS ROM (`PLATFORM_TIER_NAME_POOL_BASE`,
  `FLOOR_ITEM_BASE`, Huffman decode buf, `zp_save_buf`, `HighResident`
  `$DDCE-$DF3D` = `msg_history` + `item_name_decode_buf` (`368` B), and
  `HighRAM Tail` `$DF3E-$DFC3` (`134` B)).
- `$E000-$EFFF`: overlay execution window (`13` overlays `OVL.STA`..`OVL.TTL` +
  cold `legalui`); on disk, `MONSTER.CAT` (`17,432` B sector-padded `57 B/rec`,
  or `15,903` B unpadded) and `'ITM2'` `ITEM.CAT` (`7,478` B) stream from DOS
  2.5 `.atr` (or 130XE cache for `MONSTER.CAT`).
- `$F000-$FFF9`: `RuntimeBanked` (`ATARI.BNK`, `4,086` B), below RAM CPU vectors
  at `$FFFA-$FFFF`.

Current disk product payloads (`build/atari8/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `boot.prg` | `$0800-$0980` | 384 bytes |
| `MORIA8.RES` (`MORIA8.PKB` PackBits on `.atr`) | `$0C00-$C0F3` | 46,323 (41,147) bytes |
| `ATARI.BNK` | `$F000-$FFF6` | 4,086 bytes |
| `MONSTER.CAT` (57 B/rec) / `ITEM.CAT` | DOS 2.5 (or 130XE cache) | 17,432 (15,903) / 7,478 bytes |
| `OVL.STA..OVL.TTL` (13 overlays) | `$E000-$EFE7` window | 3,430–4,071 bytes each |
| `legalui` (cold legal screen) | `$E000-$E858` | 2,136 bytes |

(Round-2 + 2026-11-27 130XE Bank 2/3 rebalance places `door_open_close_cold.s`
in `OVL.ITM` [`3,575` B, `521` B free `< $F000`], leaves `OVL.HOM` at `3,936` B
[`160` B free] and `OVL.STO` at `3,575` B disk / `3,571` B cart, and packs
`OVL.UI` at `4,055` B [`41` B free] and cold `OVL.TTL` at `4,071` B [`25` B free].)

### Atari 8-Bit Cartridge Model (`moria8-atari8.car`)

- Builds into `build/atari8-cart/` (`moria8-atari8.car`): AtariMax `128 KB`
  Type `41` (`16 × 8 KB` ROM banks at `$A000-$BFFF` switched via `$D500-$D50F`,
  `129,334` B used / `1,738` B free, `21` assets = `121,014` B indexed at
  `$A100`).
- Because `$A000-$BFFF` shares addresses with the upper 8 KB of Main RAM
  `MORIA8.RES` (`$0C00-$BDF9`, `45,562` B; `LowHelpers` `5,537` B; `ATARI.BNK`
  `3,890` B), `cartridge_boot.s`/`cartridge_copy.s` enable `$D500,x` only long
  enough to read ROM bytes and immediately write `CART_DISABLE` (`$D510`) to
  unmap the cartridge (`RD5=0`) before touching Main RAM.
- Compiles out 130XE extended-RAM caching; streams all `13` overlays, `TITLE.DAT`,
  uncompressed `57 B/rec` `MONSTER.CAT`, `ITEM.CAT`, `legalui` (`1,981` B),
  `LICENSE`, and `SOURCE-OFFER` on demand from ROM banks while saves
  (`SAVE0..3.SAV`) use `SIOV`.

## Acorn BBC Master 128 Runtime Model

The Acorn BBC Master 128 port targets the stock 128 KB BBC Master 128 (65C12 @
2 MHz, MOS 3.20, DFS 2.24), using an 80x24 Mode 0 bitmap in 20 KB Shadow RAM
`LYNNE` (`$3000-$7FFF` via `ACCCON` `$FE34`), `BeebHuffData` + `zp_save_buf` in
4 KB Private RAM `ANDY` (`$8000-$8FFF` via `ROMSEL` `$FE30`), and 64 KB Sideways
RAM (Banks 4–7 at `$8000-$BFFF`, `256/256` 256-byte pages allocated). Full rules
live in `docs/BBCMASTER_MEMORY_CONTRACT.md`.

- `$0400-$07FF`: `FLOOR_ITEM_BASE` (`$0400`), `CREATURE_BASE` (`$0500`),
  `PLATFORM_HD_DECODE_BUF_BASE` (`$0600`), `DUNGEON_GEN_DOOR_SCAN_BASE` (`$0640`),
  MOS blocks (`$0681-$06FF`), and `beeb_ss_buf` (`$0700`).
- `$0800-$0DFF`: preserved Acorn MOS sound/envelope/DFS workspace (`PAGE = $0E00`).
- `LowHelpers` (`$0E00-$2401`, `5,634` B, asserted `<= $3000`): owns `ACCCON`/`ROMSEL`
  switching, the Mode 0 software blitter, `EnterMos`/`ExitMos`, and `BRKV`.
- Resident `Default` (`moria8.res.prg`): `$0E00-$7FC9` (`29,130` B, asserted `<= $8000`).
- 20 KB Shadow RAM `LYNNE` (`$3000-$7FFF`): C64-ordered font (`$3000-$33FF`),
  `DUNGEON_GEN_SCAN_SCRATCH_BASE` (`$3400-$37FF`), `beeb_char_shadow`
  (`$3800-$3F7F`), `BeebLynneAux` (`$3F80-$43DB`, `recall[279]` `1,116` B), and
  the 80x24 Mode 0 display bitmap (`$4400-$7FFF`).
- 4 KB Private RAM `ANDY` (`$8000-$8FFF`): `BeebHuffData` (`$8000-$8EEA`, `3,819`
  B) + `zp_save_buf` (`$8F00-$8FAD`, `174` B).
- Sideways RAM Banks 4–7 (`$8000-$BFFF`, `0` free pages):
  - Bank 4: `BeebPlaySlot` (`$8000-$A35C`, `9,053` B), `PLATFORM_TIER_NAME_POOL_BASE`
    (`$A400-$A7FF`), and the `$A800-$BFFF` active overlay window (`13` overlays).
  - Bank 5: live `198x66` dungeon map (`$8000-$B30B`) + cached `OVL.MODAL`
    (`$B400-$BDFF`, `2,439` B) + cached `OVL.TITLE` (`$BE00-$BFFF`, `378` B).
  - Bank 6: `BeebAuxData` (`$8000-$92B6`, virtual `$6000-$72B6`, `4,791` B) +
    `ITEMCAT` cache pages (`$9300-$94FF`, `2` pages) + `beeb.catalog`
    (`$9500-$B916`, `9,239` B) + cached `OVL.UI` (`$BA00-$BFFF`, `1,502` B).
  - Bank 7: cached `OVL.SPELL` (`$8000-$94FF`, `5,272` B), `OVL.ITEMS`
    (`$9500-$ABFF`, `5,545` B), `OVL.GEN` (`$AC00-$BBFF`, `4,084` B), and
    `ITEMCAT` cache (`$BC00-$BFFF`, `4` pages). Cold overlays (`OVL.HOME`,
    `OVL.STORAGE`, etc.), `MONEXT` (`2,232` B streamed 8 B/species via
    `OSGBPB A=3`), `ITEMCAT` (`7,478` B), and cold `legalui` (`2,151` B) stream
    from DFS `.ssd`.

Current product payloads (`build/bbcmaster/`):

| Payload | Linked range (exclusive) | Size |
| --- | ---: | ---: |
| `boot.prg` | `$1900-$1AB1` (relocates to `$0400`) | 433 bytes |
| `moria8.res.prg` | `$0E00-$7FCA` | 29,130 bytes |
| `beeb.play` | Bank 4 `$8000-$A35D` | 9,053 bytes |
| `beeb.auxdata` | Bank 6 `$8000-$92B7` (`$6000-$72B7`) | 4,791 bytes |
| `beeb.huffdata` | `ANDY` `$8000-$8EEB` | 3,819 bytes |
| `beeb.catalog` / `MONEXT` / `ITEMCAT` | Bank 6 `$9500` / DFS | 9,239 / 2,232 / 7,478 bytes |
| `ovl.start..ovl.title` (13 overlays) | Bank 4 `$A800-$BEBE` window | 378–5,822 bytes each |
| `legalui` (cold legal screen) | Bank 4 `$A800-$B067` | 2,151 bytes |

## CP/M 2.2 (Z80 & Intel 8080) Runtime Models

Both CP/M 2.2 ports run in a flat 52 KB minimum TPA (`0x0100–0xD0FF`, checked at
boot against `LHLD 0x0006` / `LD HL, (0x0006) >= 0xD100`), with full address and
BDOS invariants documented in `docs/CPM_MEMORY_CONTRACT.md` (Z80) and
`docs/CPM8080_MEMORY_CONTRACT.md` (Intel 8080):

- `MORIA8.COM` (`0x0100–0x5574`, `21,621` B on Z80; `0x0100–0x51E9`, `20,714` B on
  8080; both asserted `<= 0x5600`): hosts boot/TPA guard, BDOS HAL, ADM-3A/ANSI
  diff renderer, CSI/SS3 input, RNG, `MORIA8.DAT` loader, Huffman/`ITEM.CAT` LRU
  decoders, hot turn/walk/LOS/AI engine, aligned RO tables (`2,400` B), and
  `tramp_*` dispatchers (`6` B/trampoline on Z80, `7` B on 8080).
- `0x5600–0x69FF` (`5,120` B = `40 × 128` B records): shared unpadded overlay slot
  hosting `19` overlays (`cpm`) or `26` strict-8080 overlays (`cpm8080`) streamed
  on demand from `MORIA8.DAT` via `BDOS 33`.
- `0x6A00–0x8BFF` (`< 0x8C00`): fixed `64` B ABI block (`z80_state` / `i8080_state`
  at `0x6A00–0x6A3F`), player/inventory/store/monster/recall state, 2-rec Huffman
  LRU, 3-rec `ITEM.CAT` LRU, and `DAT` TOC cache (`8,595` B BSS `0x6A00–0x8B92` on
  Z80; `8,572` B BSS `0x6A00–0x8B7B` on 8080).
- `0x8C00–0x8DFF` (`512` B stack with `'M8SK'` canary at `0x8C00`, `SP = 0x8E00`).
- `0x8E00–0x9CFF`: `cpm_char_shadow` (`1,920` B, dual-used as `ovl_gen` scratch)
  and `cpm_color_shadow` (`1,920` B logical palette + dirty bit).
- `0x9D00–0xD0FF`: `MAP_BASE` (`198×66` = `13,068` B, overwrites CCP so exits must
  warm-boot via `BDOS 0` / `JP 0x0000`), FCBs (`0xD00C–0xD07F`), and `128` B
  `cpm_dma_buf` (`0xD080–0xD0FF`).

Current product payloads:

| Payload | Linked / TPA range (exclusive) | Size |
| --- | ---: | ---: |
| `cpm` `MORIA8.COM` (Z80) | `0x0100–0x5575` | 21,621 bytes |
| `cpm` `ovl_*.ovl` (`19` overlays) | `0x5600–0x69A8` (`0x5600–0x6A00` window) | 626–5,032 B each (71,303 B sum) |
| `cpm` `MORIA8.DAT` (`'M8CP'` container) | Streamed via `BDOS 33` (`807 × 128` B records) | 103,296 bytes |
| `cpm8080` `MORIA8.COM` (8080) | `0x0100–0x51EA` | 20,714 bytes |
| `cpm8080` `ovl_*.ovl` (`26` overlays) | `0x5600–0x68F8` (`0x5600–0x6A00` window) | 664–4,856 B each (78,944 B sum) |
| `cpm8080` `MORIA8.DAT` (`'M8CP'` container) | Streamed via `BDOS 33` (`871 × 128` B records) | 111,488 bytes |

## Test Harnesses

Runtime tests assemble target-specific binaries and execute under VICE headless
(`x64sc`, `x128`, `xplus4`, `xvic`), MAME headless (`apple2ee`, `a800xl`, `a130xe`,
`bbcm`), `x16emu -testbench`, and CP/M `tools/cpm_runner` / `RunCPM` / `z80pack`. The
non-Commodore and VIC-20 ports each pair a static memory-contract checker with a headless
runtime scenario harness:

- Commodore VIC-20: `platforms/commodore/vic20/harness_smoke.py` (UltiMem Flash &
  IEC roundtrips under `xvic`) + `make testvic20-memory-contract` + `make testvic20-p3`
  (optional patched `VICEVIC20_P3` tour + `make testvic20-p3-selftest`)
- Apple IIe: `platforms/apple2/harness_smoke.py` (27 scenarios under `apple2ee`,
  requires `A2ROMS`) + `make testapple2-memory-contract` (verifies `moria8-apple2.po`)
- Commander X16: `platforms/cx16/harness_smoke.py` (28 scenarios under
  `x16emu -testbench`, requires `X16EMU`/`X16ROM`) +
  `make testcx16-memory-contract` + `make testcx16-cartridge`
- Atari 8-bit: `platforms/atari8/harness_smoke.py` (17 `a800xl` + 5 `a130xe` =
  22 scenarios, requires `ATARI8ROMS`) + `make testatari8-memory-contract` +
  `make testatari8-cartridge`
- Acorn BBC Master 128: `platforms/bbcmaster/harness_smoke.py` (21 `bbcm`
  scenarios, requires `BBCMROMS`) + `make testbbcmaster-memory-contract`
- CP/M 2.2 (Z80): `platforms/z80/cpm/harness_smoke.py` (`27` scenarios under
  `tools/cpm_runner` and `RunCPM` over stdio with zero sockets) +
  `make testcpm-memory-contract` + `make diskcpm`
- CP/M 2.2 (Intel 8080): `platforms/8080/cpm/harness_smoke.py` (`28` scenarios
  under `tools/cpm_runner --cpu 8080` and `z80pack` CP/M 2.2 hardware emulation) +
  `make testcpm8080-memory-contract` + `make diskcpm8080`
- Playtester & unit suite: `make playtest-check` (`1,000+` Python unit tests in
  `playtest/tests/`), `make playtest-gate` (automated bot across all 10 ports +
  6 cartridges), `make webplay-selftest`, plus Commodore VICE suites
  (`make test64`, `make testplus4`, `make testvic20`, `make test128` + `-cartridge` / `-cartridge-persistence` targets).

Useful gates:

```sh
make check-item-docs
make check-hal-boundaries
make check-zp && make check-6502-lint
make report-budgets
make webplay-selftest
make -j8 -O test               # default regression + cart + VIC-20 + CP/M suites (set REQUIRE_ALL_ROMS=1 in release gates)
make test64 test64-cartridge
make testplus4 testplus4-cartridge
make testvic20 testvic20-p3
make test128-fast test128-fast-smoke test128 test128-cartridge
make testapple2 testapple2-runtime
make testcx16 testcx16-cartridge
make testatari8 testatari8-cartridge
make testbbcmaster
make testcpm
make testcpm8080
```

Tests that cross `$A000` on C64 need a bootstrap trampoline below the BASIC ROM
window before jumping to `test_start`.
