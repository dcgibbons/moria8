# Moria8 Cross-Platform Strategy

This document outlines the architectural strategy and necessary steps to
transition the Moria8 codebase from a Commodore-specific project to a
multi-platform engine, establishing parallel tracks for 8-bit architectures.

## 1. The Repository Structure

A true multi-platform project requires strict separation between game rules and
hardware execution. The various 8-bit versions exist as parallel tracks to
ensure native performance and idiomatic hardware utilization.

**Current and Proposed Structure:**

```text
/
├── core/6502/             # Platform-agnostic 6502/65C02 game logic
│                          # No hardware registers allowed here.
├── core/z80/              # Platform-agnostic Z80 game logic (parallel core for CP/M & Z80 ports)
├── core/8080/             # Pure Intel 8080 game logic (parallel core for IMSAI/Altair CP/M)
├── platforms/
│   ├── shared/            # Cross-architecture helper logic
│   ├── commodore/         # Legacy MOS-era machines
│   │   ├── c64/           # VIC-II, SID, D64 Serial Bus
│   │   ├── c128/          # VDC, MMU, 2MHz mode
│   │   ├── plus4/         # TED chip, 64KB RAM
│   │   ├── vic20/         # VIC-I hybrid 24x24 color / 40x24 bitmap, UltiMem 8 MB & Penultimate+3dcr 280K
│   │   └── common/        # Shared KERNAL/VIC-II/SID/TED logic
│   ├── z80/               # Zilog Z80 machines
│   │   ├── cpm/           # CP/M 2.2 Z80 (52 KB TPA, ADM-3A/ANSI terminal, BDOS 6/33/34)
│   │   ├── zxspectrum/    # ZX Spectrum (future: 48K/128K bitmapped)
│   │   └── msx/           # MSX/MSX2 (future: VDP)
│   ├── 8080/              # Intel 8080 / 8080A machines
│   │   └── cpm/           # CP/M 2.2 Intel 8080 (52 KB TPA, strict 244-opcode 8080, 8" SSSD)
│   ├── cx16/              # Commander X16 (65C02, VERA, FAT32/SD)
│   ├── apple2/            # Apple IIe/IIc (6502, 128K, Soft-switches, ProDOS)
│   ├── apple2gs/          # Apple IIgs (65C816, Super Hi-Res, GS/OS)
│   ├── atari8/            # Atari 8-bit (6502C, ANTIC, POKEY, 64KB XL/XE)
│   ├── bbcmaster/         # Acorn BBC Master 128 (65C12, Sideways RAM, Mode 0 LYNNE)
│   └── nes/               # PPU, APU, Mappers
├── data/                  # Shared game assets, strings, levels
├── tools/                 # Build tools, asset converters, cpm_runner emulator, packaging scripts
└── docs/                  # Architectural documentation
```

## 2. The Assembler & ISA (Instruction Set Architecture)

* **The 6502 Track:** All active 6502/65C02 ports (C64, C128, Plus/4, VIC-20, Apple IIe,
  Commander X16, Atari 8-bit, BBC Master 128) retain Kick Assembler per in-tree
  precedent; the earlier `ca65` migration note is superseded. Platform-specific
  configurations and segmenting are handled with Kick Assembler segment
  directives. The `core/6502/` game logic targets the standard 6502/65C02.
* **The Z80 & Intel 8080 Tracks:** Parallel Z80 (`core/z80/`, `platforms/z80/cpm/`)
  and strict 244-opcode Intel 8080 (`core/8080/`, `platforms/8080/cpm/`)
  implementations, assembled with `sjasmplus` v1.24.0 (`--nologo`, pure `0xNN` hex
  syntax, `DEVICE NOSLOT64K`). The `z88dk` option from early planning was
  superseded by `sjasmplus` for exact overlay origin control (`0x5600-0x69FF`)
  and deterministic memory-contract symbol checks. Future Z80 ports (`zxspectrum`,
  `msx`) can reuse `core/z80/` behind their own platform HALs.

## 3. The Hardware Abstraction Layer (HAL)

The HAL must provide zero-overhead interfaces for Video, Audio, and I/O.

### Video Paradigms

* **8-bit Character Mapping:** Character-mapped or indirect character-mapped
  paradigms for Commodore and Atari.
* **CP/M Terminal:** ADM-3A (default `/A`) and VT100/ANSI (`/V` 16-color SGR,
  `/M` monochrome, runtime `M` / `=`) terminal control sequences for business
  machines.
* **Z80 VDP/Bitmap:** Bitmapped rendering for ZX Spectrum and
  hardware-accelerated tile rendering for MSX.

### Storage & OS

* **8-bit OS:** KERNAL, ProDOS, Acorn MOS, and TOS.
* **CP/M OS:** Standard CP/M 2.2 BDOS calls for disk I/O.

## 4. Memory Management & Overlays

Moria8 uses architectural tiers based on available address space and memory speed.

### The "Disk-Bound" 64KB Targets (C64, Plus/4, Atari XL/XE, & CP/M)

* **6502 Overlays:** Loaded on-demand from disk (SIO/IEC) into a small
  execution window.
* **CP/M Overlays:** Leverages the 50-54KB Transient Program Area (TPA) for a
  similar disk-swapping strategy to accommodate the dungeon and monster data on
  64KB business machines.

### The "Resident Overlay" Advantage

* **128K+ 8-bit (Apple IIe, IIgs, CX16, BBC Master 128):** Overlays and tier
  data use a partial cache in extended/paged memory with disk-on-demand loads
  for cold classes; full preloading of all overlays is not required. The
  Apple IIe port implements this as an aux-resident overlay cache with
  disk-backed cold classes.

## 5. Plus/4 Release Track

The Plus/4 port was implemented pragmatically during the Commodore HAL work and
now lives in the current `core/6502/`/`platforms/` layout.

* Source lives under `platforms/commodore/plus4/` and reuses `core/6502/` plus
  `platforms/commodore/common/` and the C64 40-column gameplay layout.
* The release target is stock 64K Plus/4 using standard Commodore DOS disk I/O
  with a 1541-compatible 35-track D64 artifact. The port must not require a
  1551-specific path.
* TED owns screen, color/attribute, sound, and ROM/RAM switching. C64 VIC-II,
  SID, CIA, REU, and `$01` banking assumptions must not leak into Plus/4 code.
* Plus/4 uses disk-loaded overlays like C64, but its low memory screen/attribute
  ownership moves the main-map window upward for this target.

## 6. Apple IIe Release Track

The Apple IIe port lives in the current `core/6502/`/`platforms/` layout and is
the second 128K-class target after the C128.

* Source lives under `platforms/apple2/` and reuses `core/6502/` with the shared
  Commodore HAL interfaces where they fit; platform code owns soft-switches,
  80-column text, ProDOS MLI storage, and the aux-memory mechanics.
* The release target is a stock 128K Apple IIe (extended 80-column card)
  running ProDOS 8 from a 140 KB `.po` disk image. Fixed machine identity:
  no IIc/IIgs variants, no RAM cards beyond the standard 64K aux bank.
* Memory model (authority: `docs/APPLE2_MEMORY_POLICY.md`): the 198x66
  dungeon map, `A2.AUXDATA`, `A2.CATALOG`, and `A2.HUFFDATA` live in aux RAM,
  while Aux Language Card hosts `recall[279]`, `A2.CATEXT`, and `'ITM2'`
  `ITEM.CAT`; resident code (`$0A00-$7BFF`) and the on-demand `A2.PLAY` slot
  fill main RAM to `$9FFF`; `13` overlay classes (+ cold `LEGALUI`) share one
  `$A400-$B9FF` window; `4` hot overlays (`UI`, `ITEMS`, `SPELL`, `MODAL`)
  cache in aux RAM while `9` cold overlays (`OVL.START`, `OVL.TOWN`, `OVL.DEATH`, `OVL.GEN`,
  `OVL.HELP`, `OVL.CHEST`, `OVL.HOME`, `OVL.STORAGE`, `OVL.TITLE`), `A2.PLAY`, `LEGALUI`, and
  `TITLE` artwork stream from `MORIA8.PAK` on demand.
* Boot (`MORIA8.SYSTEM`) sequentially reads `6` LZ4-compressed boot-prefix
  entries (`MORIA8.RES`, `OVL.UI`, `OVL.ITEMS`, `OVL.SPELL`, `OVL.MODAL`,
  `A2.HUFFDATA`) from the single-open `22`-entry `MORIA8.PAK` container with an
  on-screen `n/6` progress line, then `TitleOverlay:a2_boot_preload_aux_lc`
  unpacks/preloads `A2.AUXDATA`, `A2.CATALOG`, `A2.CATEXT`, and `ITEM.CAT` into
  aux RAM / aux LC. The single sequential container replaces per-file
  open/read/close cycles, which seek-thrashed the directory and could lose
  the head under ProDOS 2.4.3 — the pattern to copy on any future target
  with a fragile DOS driver.
* The port's #1 correctness hazard is the RAMRD instruction-fetch trap:
  with aux reads switched in, instruction fetches from `$0200-$BFFF` come
  from aux, so all aux-read thunks execute from zero page. Any future
  banked target needs its thunk site chosen with the same care.
* The 80STORE main/aux text interleave drives renderer design: row staging
  in main RAM, then burst writes with two soft-switch toggles per row —
  never per-cell toggling.
* Testing is headless MAME (`apple2ee`) with a Lua harness asserting RAM
  contracts (never pixels) across `27` permanent scenarios
  (`platforms/apple2/harness_smoke.py`). Two harness
  lessons are portable: entropy-from-input-timing makes dungeons
  timing-sensitive, so strict scenarios must pin the RNG; and
  heuristic screen sniffing (e.g. "in town") must tolerate legitimate
  dungeon features.

## 7. Commander X16 Release Track

The Commander X16 port lives under `platforms/cx16/` and is the third
128K+-class target (512 KB banked RAM + 38.6 KB unbanked low RAM) after the
C128 and Apple IIe.

* Source lives under `platforms/cx16/` and links the shared `core/6502/` and
  `platforms/shared/` modules through semantic HAL policy contracts (`hal/layout.s`,
  `hal/lifecycle_policy.s`, `hal/storage_policy.s`, `hal/memory_bank_consts.s`,
  `hal/entropy_consts.s`, `screen_vera.s`, `input.s`) and a `13`-overlay (+ cold
  `LEGALUI`) + banked-data layout (`Cx16AuxData`, `Cx16HuffData`, `MONSTER.CAT`,
  `MONSTER.EXT`, `ITEM.CAT`).
* The release target is a stock 512 KB Commander X16 (65C02, VERA video,
  CX16 KERNAL R47/R48) running from a host/SD filesystem directory, shipping
  `.zip` bundle (`build/moria8-cx16.zip`), or `128 KB` cartridge
  (`build/moria8-cx16.crt`).
* Memory model (authority: `docs/CX16_MEMORY_CONTRACT.md`):
  * Unbanked low RAM (`$0801-$9AFF`) holds the unified Resident + Play image;
    `$9B00-$9EFF` holds the active monster tier name pool (`1,024` B);
    `$0400-$07FF` holds `FLOOR_ITEM_BASE`, `CREATURE_BASE`, Huffman/door-scan
    scratch, and VERA row / file I/O staging; `$9F00-$9FFF` is the VERA/VIA
    hardware I/O hole.
  * Banked RAM (`$A000-$BFFF`, 8 KB × 64 banks via ZP `$00`) holds:
    * Bank 0: reserved for CX16 KERNAL (`KVARSB0`)
    * Banks 1–2: live 198×66 dungeon map (virtual `$2000-$530B`)
    * Bank 3: `Cx16AuxData` (`CX16.AUXDATA`, virtual `$6000-$7FFF`)
    * Bank 4: `Cx16HuffData` (`CX16.HUFFDATA`, virtual `$8000-$9FFF`, incl. Huffman catalog names)
    * Bank 5: `MONSTER.EXT` (`2,232` B extended monster catalog)
    * Bank 6: `ITEM.CAT` (`7,478` B `'ITM2'` item catalog)
    * Banks 7–8: reserved extension banks
    * Banks 9–21: `13` preloaded code overlays (`OVL.START`..`OVL.TITLE`),
      executing directly in-place at `$A000-$BFFF` via `$00` bank selection
    * Bank 22: preloaded title screen artwork (`TITLE`, `626` B)
    * Bank 23: `MONSTER.CAT` (`5,976` B)
    * Bank 24: cold `LEGALUI` (`2,060` B)
    * Banks 25–63: free / warm pool.
* Unlike the Apple IIe, switching ZP `$00` on CX16 banks *only* `$A000-$BFFF`
  and never affects `$0000-$9EFF`, so resident map/aux/huffman accessors in
  fixed low RAM switch `$00`, perform the access in `$A000-$BFFF`, and restore
  `$00` directly without zero-page execution thunks.
* Display is 80×24 text in VERA VRAM (`$1B000`, 256-byte row stride,
  interleaved screen code + attribute bytes) streamed via `VERA_DATA0`
  auto-increment (`VERA_INC_1`).
* Testing is headless `x16emu -testbench` driven by `platforms/cx16/harness_smoke.py`
  across `28` permanent runtime scenarios + `make testcx16-cartridge`.

## 8. Atari 8-Bit Release Track

The Atari 8-bit port lives under `platforms/atari8/` (design & execution plan:
`docs/ATARI8_PORT_PLAN.md`; memory authority: `docs/ATARI8_MEMORY_CONTRACT.md`).

* Source lives under `platforms/atari8/` and links the unmodified `core/6502/` and
  `platforms/shared/` modules through the semantic HAL policy contracts with
  40×25 gameplay geometry (`80×48` map = `3,840` B, identical to C64 and Plus/4).
* The release target is a stock **64 KB Atari 800XL / 65XE** baseline (PIA
  `PORTB` `$D301` banking RAM under OS ROM at `$C000-$CFFF` and `$D800-$FFFF`)
  with automatic runtime detection of **128 KB Atari 130XE** extended RAM (`4 ×
  16 KB` banks at `$4000-$7FFF`, `256/256` pages allocated across `18`
  page-packed slots `0..17`, preloading `12` gameplay overlays and
  `MONSTER.CAT` [`57 B/rec`] at boot, caching `TITLE.DAT` on first title
  draw, and leaving cold `OVL.TTL` uncached `$FF`).
* Memory model (authority: `docs/ATARI8_MEMORY_CONTRACT.md`):
  * `$D000-$D7FF` (`GTIA`, `POKEY`, `PIA`, `ANTIC`) is an immovable 2 KB hardware
    I/O hole, and `$0200-$031A` is preserved untouched for Atari OS vectors,
    Page 2 display/timer shadows, and the `SIOV` DCB.
  * Because `PORTB` bit 0 controls OS ROM visibility for both the CPU and ANTIC,
    and because the Atari XL/XE MMU disables RAM `CAS` (dropping CPU writes to
    `$C000-$CFFF` and `$D800-$FFFF`) while OS ROM is enabled, all ANTIC display
    structures (`ATARI_DISPLAY_LIST` at `$0380`, 1 KB C64-screen-code-ordered RAM
    font `ATARI_CHARSET_BASE` at `$0400`, and `SCREEN_RAM` at `$0800-$0BE7`) plus
    `EnterSio`/`ExitSio`, `hal_asset_load_prg_header`, the `SIOV` 128-byte sector
    bounce buffer (using named platform ZP labels in `$0092-$00AF`, with `$0090`
    reserved for `zp_kernal_status`), interrupt/exit handlers, and 130XE
    bank-copy helpers (executed with `SEI`, `NMIEN = $00`, and `STA NMIRES`
    before restoring `NMIEN = $C0`) reside in fixed low RAM below `$4000`.
  * Resident code/data fills `$0C00-$C0FF` (entered at `entry_main` in `< $4000`
    from `boot.s` at `$0800`); `MAP_BASE` (`$C100-$CFFF`, `15` pages = `3,840` B,
    zero linked code) sits immediately below the `$D000` I/O hole; high
    RAM under OS ROM (`$D800-$FFFF`) holds `PLATFORM_TIER_NAME_POOL_BASE`
    (`$D800-$DBFF`), `FLOOR_ITEM_BASE` (`$DC00-$DCFF`),
    `PLATFORM_HD_DECODE_BUF_BASE` (`$DD00-$DD3F`), `zp_save_buf`
    (`$DD40-$DDCD`), `HighResident` (`$DDCE-$DF3D`, `msg_history` +
    `item_name_decode_buf`), `HighRAM Tail` (`$DF3E-$DFC3`), the shared
    `$E000-$EFFF` overlay window (`13` overlays + cold `legalui`),
    `RuntimeBanked` (`ATARI.BNK`, `$F000-$FFF9`), and RAM CPU vectors
    (`$FFFA-$FFFF`).
* Display uses a custom 40×25 ANTIC Mode 2 Display List (`200` scanlines),
  zero-translation screen-code rendering via the C64-ordered 1 KB RAM font at
  `$0400`, classic monochrome LOS differentiation (`.` for lit floor vs ` ` for
  remembered out-of-LOS floor), hardware bit-7 inverse video for player/cursor/
  status highlights, and a self-healing VBI->DLI horizontal color chain
  (disabled via `NMIEN = $40` during `SIOV` calls to prevent 19,200-baud serial
  overruns).
* Shipping media is a self-contained **130 KB Enhanced Density (`1,040 × 128 B`
  sectors) Atari DOS 2.5 compatible `.atr`** (`build/moria8-atari8.atr`) built
  by `tools/make_atr.py` — paired with `build/moria8-atari8.car` (`128 KB`
  AtariMax cartridge) — booted without resident `DOS.SYS` using ROM `SIOV`
  (`$E459`) 10-bit sector-link reads (`$7D` byte count, `$7E` `(file_index << 2) | link_hi`,
  `$7F` `link_lo`) for PackBits-compressed `MORIA8.PKB`, `MONSTER.CAT`, and
  `ITEM.CAT`, with contiguous pre-allocated `68`-sector (`8,500` B) save slots
  (`SAVE0.SAV`..`SAVE3.SAV` for `SAVE_VERSION = $23` `7,858` B stream; V2 `$22` upgrades on load),
  `MORIA8.ID`, `HISCORE.DAT`, `LICENSE.TXT`, and `SRCOFFER.TXT` on `D1:`.
* Testing uses headless MAME (`a800xl` `17` scenarios + `a130xe` `5` scenarios
  = `22` scenarios) driven by `platforms/atari8/harness_smoke.py`, plus a
  `4`-scenario (`7`-MAME-run) `.car` suite (`make testatari8-cartridge`).

## 9. Acorn BBC Master 128 Release Track

The Acorn BBC Master 128 port lives under `platforms/bbcmaster/` (design &
execution plan: `docs/BBCMASTER_PORT_PLAN.md`; memory authority:
`docs/BBCMASTER_MEMORY_CONTRACT.md`).

* Source lives under `platforms/bbcmaster/` and links the unmodified `core/6502/`
  and `platforms/shared/` modules with `80×24` gameplay geometry (`198×66` map =
  `13,068` B, identical to C128, Apple IIe, and Commander X16).
* The release target is a stock **128 KB Acorn BBC Master 128** (2 MHz 65C12,
  MOS 3.20, DFS 2.24, 32 KB Main RAM, 20 KB Shadow Screen RAM `LYNNE`, 4 KB
  Private RAM `ANDY`, 8 KB Filing/System RAM `HAZEL`, and 64 KB Sideways RAM in
  slots 4–7).
* Memory model (authority: `docs/BBCMASTER_MEMORY_CONTRACT.md`):
  * Unbanked Main RAM (`$0E00-$7FFF`, `29,184` B) holds the Always-Resident
    image (`MORIA8.RES`), with all `ACCCON`/`ROMSEL` switching helpers,
    Mode 0 glyph blitter, and MOS storage wrappers linked strictly below `$3000`
    (`$0E00-$2FFF`), `WRCHV` (`$020E`) redirected to `rts`, and `VDU 23,1,0;0;0;0;`
    disabling the MOS 100 Hz software cursor timer; `$0400-$07FF` (Language
    Workspace) holds `FLOOR_ITEM_BASE`, `CREATURE_BASE`, Huffman/door scratch,
    MOS `OSFILE`/`OSGBPB`/`OSWORD` parameter blocks, and the 256-byte save/bounce
    buffer (`beeb_ss_buf`).
  * 20 KB Shadow Screen RAM `LYNNE` (`$3000-$7FFF`, `ACCCON` bit `D = 1` for
    CRTC display and bit `X = 1` for row-bracketed CPU access from `< $3000`)
    hosts `beeb_font_table` (`$3000-$33FF`, 1 KB C64-ordered font),
    `DUNGEON_GEN_SCAN_SCRATCH_BASE` (`$3400-$37FF`), `beeb_char_shadow`
    (`$3800-$3F7F`, `80×24` C64 screen-code shadow buffer for dirty-cell skipping
    and MAME Lua harness inspection), `BeebLynneAux` (`$3F80-$43DB`,
    `recall[279]` `1,116` B), and the active `80×24` Mode 0 bitmap
    (`$4400-$7FFF`, `15,360` B, CRTC `R12=$08, R13=$80`).
  * 4 KB Private RAM `ANDY` (`$8000-$8FFF`, `ROMSEL` bit 7 = `1`) hosts
    `BeebHuffData` (`$8000-$8EEA`, `3,819` B) + `zp_save_buf` (`$8F00-$8FAD`,
    `174` B), decoded under `HAL_HUFFMAN_LOCK_IRQ_DURING_DECODE = 1`
    (`ROMSEL = $84`) with zero per-byte bank-switch thunks.
  * 64 KB Sideways RAM (`$8000-$BFFF`, `ROMSEL = 4..7`, `256/256` pages allocated,
    `0` free):
    * Bank 4 (`$04`): Active execution bank (`BeebPlaySlot` `$8000-$A3FF`,
      `PLATFORM_TIER_NAME_POOL_BASE` `$A400-$A7FF`, and the `$A800-$BFFF` active
      overlay window for all `13` gameplay overlays + cold `legalui`).
    * Bank 5 (`$05`): Live `198×66` Dungeon Map (`$8000-$B30B`) plus cached
      `OVL.MODAL` (`$B400-$BDFF`) and cached `OVL.TITLE` (`$BE00-$BFFF`).
    * Bank 6 (`$06`): `BeebAuxData` (`$8000-$92FF`, virtual `$6000-$72FF`),
      `ITEMCAT` cache (`$9300-$94FF`, `2` pages), `beeb.catalog` (`$9500-$B9FF`),
      and cached `OVL.UI` (`$BA00-$BFFF`).
    * Bank 7 (`$07`): Cached `OVL.SPELL` (`$8000-$94FF`), `OVL.ITEMS`
      (`$9500-$ABFF`), `OVL.GEN` (`$AC00-$BBFF`), and `ITEMCAT` cache
      (`$BC00-$BFFF`, `4` pages); cold overlays (`OVL.START`, `OVL.TOWN`,
      `OVL.DEATH`, `OVL.HELP`, `OVL.CHEST`, `OVL.HOME`, `OVL.STORAGE`,
      `legalui`), `MONEXT`, `ITEMCAT`, and `TITLE` stream from DFS via MOS
      `OSFILE`/`OSGBPB`.
* Shipping media is a self-contained **200 KB 80-track single-sided Acorn DFS
  `.ssd` Program Disk** (`build/moria8-bbcmaster.ssd`, `*OPT 4, 3`) built by
  `tools/make_ssd.py`, booted via `!BOOT` -> `MORIA8` (`boot.s`) streaming
  `MORIA8P`, plus `LICENSE` and `SRCOFFR` (Rule 7). Saves are never written to
  the Program Disk; Disk Setup (`disk_setup_beeb.s`) supports 1-drive swap (`:0`)
  and 2-drive (`:0`..`:3`) modes, rejects the Program Disk (`TITLE` check), and
  initializes a separate Save Disk with `MORIAID` (`"M8SAVE"`), `HISCORE`, and 4
  pre-allocated contiguous `68`-sector (`17,408` B) save slots (`SAVE0`..`SAVE3`
  for `SAVE_VERSION = $23` `17,356` B stream, `48` active monsters; V2 `$22` upgrades on load) updated in place via `OSFIND A=$C0`.
* Testing uses `20` headless MAME (`bbcm`) scenarios driven by
  `platforms/bbcmaster/harness_smoke.py` + `make testbbcmaster-memory-contract`
  (gated by `BBCMROMS`).

## 10. CP/M 2.2 Z80 & Intel 8080 Tracks

### 10.1 CP/M 2.2 Z80 (`cpm`)

The CP/M 2.2 Z80 port is the **8th active port** (`core/z80/` +
`platforms/z80/cpm/`, memory contract in `docs/CPM_MEMORY_CONTRACT.md`):

* **Architecture & Assembly:** Pure Z80 assembly built with `sjasmplus` v1.24.0
  into a flat `MORIA8.COM` transient program (`0x0100-0x5574`, `21,621 B`) paired
  with a single random-access asset container **`MORIA8.DAT`** (`'M8CP'` v1,
  `103,296 B`, `25` active slots covering all `19` overlays, the `279`-creature
  ASCII `MONSTER.CAT`, the `'ITM2'` `361`-item `ITEM.CAT`, Huffman string tables,
  title art, and embedded `LICENSE` / `SOURCE-OFFER`).
* **TPA & Overlay Model:** Targets any Z80 CP/M 2.2 or CP/M Plus system with at
  least a **52 KB TPA (`BDOS >= 0xD100`)**. All `19` overlays share one fixed
  `5,120 B` (`40 × 128 B` record) window at `0x5600-0x69FF` streamed on demand
  via `BDOS 33`, backed by resident BSS (`0x6A00-0x8B92`, `8,595 B`), a `512 B` stack with
  `'M8SK'` canary (`0x8C00-0x8DFF`), `80×24` char/color shadows (`0x8E00-0x9CFF`),
  and a full VMS `198×66` map (`0x9D00-0xD00B`).
* **Terminal, Input & Storage:** Renders `80×24` (`78×18` dungeon viewport)
  defaulting to ADM-3A (`/A` monochrome), with VT100/ANSI `/V` 16-color SGR and
  `/M` mono modes (runtime toggle via Title `M` or in-game `=`) and ASCII `BEL`
  (`0x07`) alerts, polls raw console I/O (`BDOS 6 E=0xFF`) with CSI/SS3 arrow
  decoding, and writes `Save Schema V3` (`0x23`, `17,356 B` = `136` recs; upgrades V2 `0x22` on load) `SAVE0.SAV`–`SAVE3.SAV` and
  `HISCORE.DAT` across CP/M drives `A:`–`P:` via `BDOS 33/34` using atomic
  `.TMP` -> `bdos_rename`.
* **Packaging (`tools/make_cpm_disk.py`, `tools/ensure_ctools.sh`):** `make diskcpm`
  produces four verified release deliverables:
  1. `build/moria8-cpm.zip`: RunCPM / generic CP/M 2.2 bundle (`MORIA8.COM`,
     `MORIA8.DAT`, CRLF `LICENSE`, `SOURCE-OFFER`, `README.TXT`).
  2. `build/moria8-cpm-kaypro2.dsk`: `204,800 B` Kaypro II SS/DD (`kpii`) CP/M 2.2
     image (`MORIA8.COM`, `MORIA8.DAT`, CRLF+`0x1A` `LICENSE.TXT`, `SRCOFFR.TXT`).
  3. `build/moria8-cpm-kaypro4.dsk`: `409,600 B` Kaypro 4 DS/DD (`kpiv`) CP/M 2.2
     image (`MORIA8.COM`, `MORIA8.DAT`, CRLF+`0x1A` `LICENSE.TXT`, `SRCOFFR.TXT`).
  4. `build/moria8-cpm-c128.d71`: `349,696 B` Commodore 128 CP/M Plus 1571
     image built and round-trip verified via pinned `cformat` + `ctools`.
* **Testing & Playtest:** Verified completely offline without sockets via
  `platforms/z80/cpm/check_memory_contract.py` (`--milestone m5`), the custom C
  Z80/BDOS/ANSI emulator **`tools/cpm_runner`** (`harness_smoke.py` `27` scenarios +
  `RunCPM` boot parity), and the `cpm` AI playtest backend
  (`playtest/moria_playtest/ports.py` / `cpm.py`).

### 10.2 CP/M 2.2 Intel 8080 (`cpm8080`)

The CP/M 2.2 Intel 8080 port is the **9th active port** (`core/8080/` +
`platforms/8080/cpm/`, plan in `docs/CPM8080_PORT_PLAN.md`, memory contract in
`docs/CPM8080_MEMORY_CONTRACT.md`), targeting real Intel 8080 / 8080A CP/M 2.2
systems (IMSAI 8080, MITS Altair 8800, S-100) while leaving `cpm` Z80 untouched:

* **Strict 244-Opcode 8080 Subset & 52 KB TPA:** Assembled with `sjasmplus` v1.24.0
  into `MORIA8.COM` (`20,714 B`, `0x0100-0x51E9`) + `26` overlays sharing the
  `5,120 B` window (`0x5600-0x69FF`, nested depth `12`), `8,572 B` BSS
  (`0x6A00-0x8B7B`), `512 B` `'M8SK'` stack, `80×24` ADM-3A/VT100 shadow
  buffers (`0x8E00-0x9CFF`), and the `198×66` map (`0x9D00-0xD00B`). Cold modules
  (`OVL_MON_AI`) and tight overlays are split across `32/41` slots of `'M8CP'`
  `MORIA8.DAT` (`111,488 B`).
* **HAL & Save Parity:** Uses BDOS vector + `BDOS 6 E=0xFF` poll-counter entropy
  (zero `LD A, R`), `SAVE_PLATFORM_ID = 0x09` Save Schema V3 (`0x23` + V2 load),
  and strict CP/M 2.2 BIOS `SELDSK` drive probing.
* **Packaging & Dual Verification:** `make diskcpm8080` builds
  `build/moria8-cpm8080.zip` (`88,672 B`) and the IBM 8″ SSSD `.dsk` image
  `build/moria8-cpm8080-8inch.dsk` (`256,256 B`, `109/243` free blocks =
  `111,616 B`). Verified via `platforms/8080/cpm/check_memory_contract.py`
  (static `.asm`/`.lst` opcode & layout checks), **`tools/cpm_runner --cpu 8080`**
  (`28/28` `harness_smoke.py` scenarios), and authentic CP/M 2.2 boot parity in
  **`z80pack` `cpmsim -8`** (`tools/ensure_z80pack.sh`).

## 11. Commodore VIC-20 (`UltiMem 8 MB` & `Penultimate+3dcr 280K`) Track

The Commodore VIC-20 port lives under `platforms/commodore/vic20/` (`docs/VIC20_PORT_PLAN.md`, `docs/VIC20_MEMORY_CONTRACT.md`), targeting a stock unexpanded **Commodore VIC-20** (`MOS 6502`, NTSC `6560` / PAL `6561` VIC-I) in two memory-expansion editions:

* **Hybrid Video Mode (`$9005=$C2` Native Color Gameplay <-> `$9005=$CC` 40×24 Bitmap Modals):** Shared identically across both UltiMem and Penultimate+3dcr. Boot, Title, Disk Setup, `GENERATING...`, Save Slots, and Town/Dungeon gameplay run in full-color `24×24` native character mode (`$1000-$123F` matrix + `$9400-$963F` Color RAM, `22×18` dungeon viewport + 3-row color HUD), while Chargen, Stores, Home, Inventory/Equipment/Character Sheet, Help, Recall, and Legal (`A`) switch to `40×24` monochrome `160×192` bitmap mode (`$1000-$10EF` matrix + `$1100-$1FFF` bitmap using `font_4x8_left`/`right`).
* **UltiMem 8 MB (`moria8-vic20.crt`, `moria8-vic20.zip`):** `RAM123` (`$0400–$0FFF`) and `BLK1..2` (`$2000–$5FFF`) permanently map `19 KB` of UltiMem SRAM (`VicLowTramp`, `VicResident`); `BLK3` (`$6000–$7FFF`) switches `VicBlk3Main` (`3`), `VicBlk3Monster` (`4`), and `VicBlk3Aux` (`18`); and `BLK5` (`$A000–$BFFF`) banks across Flash Sectors `0..2` (`Banks 0..23` game ROM: `VicRuntime` `5`, 13 overlays `6..17` incl. split Bank 16 `Home`+`Title`, `LEGALUI`+`MONSTER.EXT` `19`, `MAP_BASE` `80×48` + `VicAuxData` `20`, `VicHuffData` `21`, `MONSTER.CAT` `22`, `ITEM.CAT` `23`), writable Flash Sectors `3..7` (`Banks 24, 32, 40, 48, 56` for 4 Save V3 slots + `VC.HALL.FAME`), and `1 MB` SRAM shadow banks (`4..21`, `24` recall, `25` save staging). Optional IEC `1541`/SD2IEC `.d64` saves are also available via Disk Setup (`D`).
* **Penultimate+3dcr 280K (`moria8-vic20-p3.d64`, `moria8-vic20-p3.zip`):** Targets `$9806` all-or-nothing `8 × 35 KB` bank switching with `14–18`-cycle hardware settle stubs in internal RAM, four zero-copy native bank engines (`P3Bank1Code`, `P3Bank2Code`, `P3Bank3Code`, `P3Bank5Code`), SD2IEC auto-ready persistence, and `MORIA8.PRG` + `M8B0..6.PRG` packaging.
* **Audio:** Both variants synthesize all 10 `SFX_*` IDs across the 4-voice VIC-I (`$900A–$900E` + `$9004` raster pacing).

## 12. Current Codebase Assessment & Next Steps

Moria8 now spans **10 active ports** (8 on 6502/65C02 via `core/6502/`, 1 on Z80
CP/M 2.2 via `core/z80/`, and 1 on Intel 8080 CP/M 2.2 via `core/8080/`) with
verified 100% gameplay parity.

**Strategic Phasing:**

1. **6502 Shared Core:** Maintain shared 6502/65C02 gameplay rules in `core/6502/`
   across all 8 MOS-era ports behind thin platform HALs.
2. **Z80 & 8080 Parallel Cores:** Maintain parity between `core/6502/`,
   `core/z80/` (`platforms/z80/cpm/`), and `core/8080/` (`platforms/8080/cpm/`).
3. **Future Z80 Targets:** New Z80 platforms (`platforms/z80/zxspectrum/`,
   `platforms/z80/msx/`) reuse `core/z80/` and add bitmapped/VDP terminal and
   storage HALs without rewriting dungeon, combat, magic, or catalog mechanics.
