# Design Reference

Moria8 adapts VMS Moria and Umoria to 8-bit machines with far less directly
usable memory and varied display models compared to a hosted terminal system.
It spans **10 active targets** across three assembly tracks (`6502/65C02`,
`Z80`, and strict `Intel 8080`) plus **6 ROM cartridge editions**, sharing
one core gameplay and catalog design behind platform HALs.

## Core Constraints

Desktop Umoria's code and data footprint far exceeds a flat 64 KB address space.
Even after externalizing the 279-species monster catalog (`15.6–25.4 KB`) and
361-item `'ITM2'` catalog (`7,478 B`), every Moria8 port requires roughly
`93–108 KiB` of resident code, banked runtime payloads, and mutually exclusive
overlays (`~116–138 KiB` total with catalogs).

Every target therefore partitions cold UI, generation, stores, magic, and
storage paths into overlays or banked RAM/ROM windows, while keeping core turn
loops, line of sight, and monster AI in resident or fast-banked memory. See
[docs/ARCHITECTURE.md](ARCHITECTURE.md) and each platform's memory contract
(`docs/C128_MEMORY_CONTRACT.md`, `docs/VIC20_MEMORY_CONTRACT.md`,
`docs/APPLE2_MEMORY_POLICY.md`, `docs/CX16_MEMORY_CONTRACT.md`,
`docs/ATARI8_MEMORY_CONTRACT.md`, `docs/BBCMASTER_MEMORY_CONTRACT.md`,
`docs/CPM_MEMORY_CONTRACT.md`, `docs/CPM8080_MEMORY_CONTRACT.md`) for exact
linked ranges and invariants.

## Tight-Memory Reference Layouts (C64 & Plus/4)

| Region (C64) | Address | Use |
| --- | ---: | --- |
| Zero page | `$02-$8F` | Hot variables; KERNAL caller-save discipline |
| Program | `$0801-$BFFF` | BASIC stub, resident data, RAM under BASIC ROM |
| Map | `$C000-$CEFF` | `80x48` compact dungeon map |
| Floor items | `$CF00-$CFFF` | Fixed floor-item table |
| Hidden RAM / I/O | `$D000-$DFFF` | Catalog pools, Huffman index, recall, `$DF00` REU/cart reserve |
| Overlays | `$E000-$EFFF` | Runtime overlay window (`13` overlays + cold `legalui`) |
| Banked runtime | `$F000-$FFFA` | Banked code/data below CPU vectors |

| Region (Plus/4) | Address | Use |
| --- | ---: | --- |
| Program | `$1001-$C7FF` | BASIC stub and forever-resident product image |
| Map / Floor items | `$C800-$D7FF` | `80x48` map (`$C800-$D6FF`) + floor items (`$D700-$D7FF`) |
| I/O / ROM switching | platform-owned | TED and Plus/4 ROM/RAM policy (`$FF3E`/`$FF3F`) behind HAL |
| Overlays | `$E000-$EFFF` | Runtime overlay window (`13` overlays + cold `legalui`) |
| Banked runtime | `$F000-$FBFF` | Banked code/data strictly below `$FC00` TED/banking ceiling |

## Dungeon Map

Moria8 uses two hardware-scaled map geometries sharing the same core rules:

- **`80x48` (`3,840 B`, up to `32` active monsters):** Commodore 64, Commodore
  Plus/4, Commodore VIC-20, and Atari 8-bit.
- **`198x66` (`13,068 B`, up to `48` active monsters):** Commodore 128, Apple
  IIe, Commander X16, Acorn BBC Master 128, CP/M 2.2 (Z80), and CP/M 2.2
  (Intel 8080).

Each tile is encoded in **1 byte** with bit fields for terrain type (`0..9`),
seen (`TILE_SEEN`), lit (`TILE_LIT`), temporary light (`TILE_TEMP_LIT`), and
monster occupancy (`TILE_HAS_MONSTER`). Identity for items and monsters is
resolved by scanning the active floor-item or monster table for matching
coordinates.

## Creatures

Moria8 ships the full **279-species** VMS Moria 4.8 monster catalog (`29` fields
per species: `21` core + `8` extended), **40** active species slots (`8` town +
`32` dungeon), and persistent **Monster Recall** (`recall[279]`, inspected via
`/`). Catalog records are stored in struct-of-arrays or packed `57 B/rec`
external catalogs streamed from disk, REU, banked/auxiliary RAM, cartridge ROM,
or `'M8CP'` `MORIA8.DAT`.

## Items, Equipment & Traps

Moria8 ships the full **361-item** (`0..360`) `'ITM2'` catalog under Base-255
paged 9-bit IDs alongside **55 ego item templates** (`1..55`) plus `Gnomish`
and `Dwarven` digging-tool prefixes, **18** floor trap types, and **6** chest
types with lock/trap flags.

Carried inventory uses **22** dense pack slots (`a`–`v`): removing an item
compacts later slots so letters match visible order. Equipment uses **12** fixed
slots (including **Cloak**, **two ring hands**, and **secondary weapon** with
`SHIFT+X` swap).

## Save Format & Persistence

All 10 ports write **Save Format V3** (`SAVE_VERSION = $23`, `"M8SV"` header
encoding platform, geometry, and active monster cap) and automatically upgrade
**Save Format V2** (`$22`) files on load, rejecting incompatible geometry/platform
saves cleanly with `Unsupported save.`. In-game **`SHIFT+S`** performs a 0-turn
Quick-Save, while **`CTRL+X`** saves to a chosen slot (`1`–`4`) and returns to
the title menu. Floppy-swap 6502 ports enforce separate program and save media;
VIC-20 UltiMem defaults to built-in writable Flash save sectors with optional
IEC `.d64` fallback; CP/M targets write atomic `.TMP` -> rename saves across
drives `A:`–`P:`.

## Text, UI & Audio

- **Text:** Shared UI and world text uses Huffman compression and string banks.
  Player-visible text is never treated as scratch space to recover bytes.
- **Display modes:** 40-column (`38x19` viewport) on C64/Plus/4/Atari 8-bit,
  80-column (`78x19` on C128, `78x18` on Apple IIe/CX16/BBC Master/CP/M), hybrid
  `24x24` full-color native gameplay (`22x18` viewport) + `40x24` monochrome
  bitmap modals on VIC-20, and ADM-3A / VT100/ANSI terminals on CP/M.
- **Audio:** All 8 6502 platforms synthesize all 10 game SFX (SID on C64/C128,
  TED on Plus/4, 4-voice VIC-I on VIC-20, 1-bit speaker on Apple II, VERA PSG on
  CX16, dual POKEY on Atari 8-bit, SN76489 via `OSWORD $07` on BBC Master), and
  CP/M emits terminal ASCII `BEL` (`0x07`) alerts.

## Intentional 8-Bit Tradeoffs

Moria8 achieves full VMS Moria 4.8 item, monster, spell, and endgame parity while
keeping intentional 8-bit structural boundaries:

- 1-byte tile encoding instead of multi-byte `cave_type` structs.
- 3-tier critical hits and compact integer haggling steps.
- `42` active floor items and `32` (`80x48`) or `48` (`198x66`) active monsters
  per level.
- Standard Commodore KERNAL/DOS disk I/O rather than a custom IRQ fastloader.
