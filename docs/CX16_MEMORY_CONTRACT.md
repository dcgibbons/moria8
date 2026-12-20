# Commander X16 Memory Contract

Placement and banking source of truth for the Commander X16 port (`platforms/cx16/`).
Enforced at link time by `.assert` guards in `platforms/cx16/memory.s` and
`platforms/cx16/main.s`, and at build time by `platforms/cx16/check_memory_contract.py`.

## 1. Fixed Low RAM (`$0000-$9FFF`)

The Commander X16 provides 38.6 KB of unbanked low RAM (`$0801-$9EFF`) plus
`$0400-$07FF` (1,024 bytes unused by the KERNAL because VERA text lives in
VRAM `$1B000`). Switching the active RAM bank via ZP `$00` affects **only**
`$A000-$BFFF`; `$0000-$9EFF` is always visible.

| Address Range | Size | Owner | Notes |
| --- | ---: | --- | --- |
| `$0000` | 1 B | `CX16_RAM_BANK_REG` | Active 8 KB RAM bank at `$A000-$BFFF` (`0..63`) |
| `$0001` | 1 B | `CX16_ROM_BANK_REG` | Active 16 KB ROM bank at `$C000-$FFFF` (`0` = KERNAL) |
| `$0002-$008F` | 142 B | Shared Core ZP (`core/6502/zeropage.s`) | `$02-$7F` is application ZP; `$80-$8F` is saved/restored around KERNAL file I/O (`save_zp`/`restore_zp`) |
| `$0090-$00FF` | 112 B | CX16 KERNAL ZP | Reserved for KERNAL routines |
| `$0100-$01FF` | 256 B | Hardware Stack | Always unbanked |
| `$0200-$03FF` | 512 B | KERNAL Vectors & System Scratch | Reserved for CX16 KERNAL; boot chains the `keyhdl` vector (`$032E`) to `cx16_key_event` (`platforms/cx16/input.s`), which tracks held keys for `input_wait_release` |
| `$0400-$04FF` | 256 B | `FLOOR_ITEM_BASE` | Active level floor-item table |
| `$0500-$05FF` | 256 B | `CREATURE_BASE` | Runtime creature/RLE/high-score scratch |
| `$0600-$06FF` | 256 B | `PLATFORM_HD_DECODE_BUF_BASE` / `DUNGEON_GEN_DOOR_SCAN_BASE` | Shared Huffman decode & dungeon-gen door-scan scratch |
| `$0700-$07FF` | 256 B | `CX16_ROW_STAGE_BASE` (`rv_row_map_buf`, `rv_row_color_buf`) | Shared VERA row staging, page-burst file I/O staging, and IRQ-masked per-chunk `cx16_bank_copy` bounce buffer |
| `$0801-$9AFF` | 37,631 B | Unified Resident + Play Image (`MORIA8.PRG`) | BASIC stub at `$0801`, entry at `$080D`, all resident + gameplay modules |
| `$9B00-$9EFF` | 1,024 B | `PLATFORM_TIER_NAME_POOL_BASE` | Monster name pool: 32 entries of 32 B, one per catalog species slot (`core/6502/monster_catalog.s`) |
| `$9F00-$9FFF` | 256 B | Hardware I/O (`VIA1`/`VIA2` `$9F00-$9F1F`, `VERA` `$9F20-$9F3F`) | Forbidden to code/data |

## 2. Banked RAM Window (`$A000-$BFFF`, 8 KB × 64 Banks)

Each 8 KB RAM bank (`$A000-$BFFF`) has a dedicated, non-overlapping owner:

| RAM Bank | Virtual Address | Payload / File | Owner & Lifecycle |
| ---: | --- | --- | --- |
| `0` | N/A | System / KERNAL `KVARSB0` | Reserved for CX16 KERNAL (keyboard count `$A80A`, etc.); never overwritten |
| `1` | `$2000-$3FFF` | Live Map Low Half (8,192 B) | First 8,192 B of the 198×66 dungeon map (`MAP_BASE = $2000`) |
| `2` | `$4000-$530B` | Live Map High Half (4,876 B) | Remaining 4,876 B of the 198×66 dungeon map (`MAP_END = $530B`) |
| `3` | `$6000-$7FFF` | `CX16.AUXDATA` (`Cx16AuxData`) | Preloaded at boot: item name streams, `it_unknown_idx`, `key_map_petscii`/`key_map_cmd`, store inventory/runtime, recall arrays, spell tables/names, ego suffix slots |
| `4` | `$8000-$9FFF` | `CX16.HUFFDATA` (`Cx16HuffData`) | Preloaded at boot: Huffman tree and compressed string corpus, then the monster catalog's Huffman-coded names |
| `5` | `$A000-$BFFF` | `MONSTER.EXT` (`CX16_BANK_CATALOG_EXT = 5`) | Preloaded at boot: Phase 5 extended monster catalog (`279 × 8 B = 2,232 / 8,192 B`, `$A000-$A8B7`, `5,960 B` free), read via `$00`-preserving `catalog_fetch_ext` (`platforms/cx16/monster_catalog_bank.s`) |
| `6` | `$A000-$BFFF` | `ITEM.CAT` (`CX16_BANK_ITEM_CAT = 6`) | Preloaded at boot: `'ITM2'` `361`-item VMS/ego/flavor catalog (`7,478 / 8,192 B`, `$A000-$BD35`, `714 B` free; Save Format V3 `SAVE_VERSION = $23` (upgrades V2 `$22`)), read via Low-RAM `$00`-preserving helpers (`platforms/cx16/item_cat_bank.s`) |
| `7-8` | `$A000-$BFFF` | Reserved (`CX16_BANK_EXT_BASE..END = 7..8`) | Reclaimed from obsolete `MONSTER.DB.3..4`; free extended HiRAM banks (`16 KB`) |
| `9` | `$A000-$BFFF` | `OVL.START` (`OVL_STARTUP = 1`) | Preloaded at boot: character creation, `player_chargen_cold.s`, & item ID init |
| `10` | `$A000-$BFFF` | `OVL.TOWN` (`OVL_TOWN = 2`) | Preloaded at boot: town stores UI (`store.s`, `ui_store.s`; Home moved to `OVL.HOME` under `HOME_OVERLAY_SEPARATE`) |
| `11` | `$A000-$BFFF` | `OVL.DEATH` (`OVL_DEATH = 3`) | Preloaded at boot: death/retirement/score & heavy area spells |
| `12` | `$A000-$BFFF` | `OVL.GEN` (`OVL_DUNGEON_GEN = 4`) | Preloaded at boot: town & dungeon generator, special rooms, `item_spawn_level_gen` |
| `13` | `$A000-$BFFF` | `OVL.HELP` (`OVL_HELP = 5`) | Preloaded at boot: 80-col help, inventory/equipment, `door_open_close_cold.s`, `item_drop_cold.s`, & `mae_cold_body` (zero-HP cold melee attack effects) |
| `14` | `$A000-$BFFF` | `OVL.UI` (`OVL_UI = 6`) | Preloaded at boot: character sheet, `player_bg_draw_cold.s`, & symbol identify UI |
| `15` | `$A000-$BFFF` | `OVL.ITEMS` (`OVL_ITEMS = 7`) | Preloaded at boot: item actions, `item_pickup`, wear/takeoff/eat/quaff, bash/disarm/tunnel (`7,200 / 8,192 B`, `992 B` free) |
| `16` | `$A000-$BFFF` | `OVL.SPELL` (`OVL_SPELL = 8`) | Preloaded at boot: spell/prayer selection, execution, `eff_wall_to_mud`, level-up; Find Traps and Destroy Traps/Doors (`core/6502/spell_effects_overlay.s`) |
| `17` | `$A000-$BFFF` | `OVL.MODAL` (`OVL_MODAL_MISC = 9`) | Preloaded at boot: 15-field `/` monster recall (`ui_recall.s` + 80-col tables), wizard UI, royal screen, look, `re_equip`, `run_initialize_impl` |
| `18` | `$A000-$BFFF` | `OVL.CHEST` (`OVL_CHEST = 10`) | Preloaded at boot: chest open/disarm/bash, `trap_trigger_cold.s`, door jam/pick, store restock |
| `19` | `$A000-$BFFF` | `OVL.HOME` (`OVL_HOME = 11`) | Preloaded at boot: player Home UI (`core/6502/ui_home.s`, `core/6502/ui_home_text.s`) |
| `20` | `$A000-$BFFF` | `OVL.STORAGE` (`OVL_STORAGE = 12`) | Preloaded at boot: shared save/load engine, `title_load_game_ovl`, & slot menu |
| `21` | `$A000-$BFFF` | `OVL.TITLE` (`OVL_TITLE = 13`) | Preloaded at boot: title screen renderer, menu loop, cold boot init, `starting_kit_cold.s`, & system info |
| `22` | `$A000-$BFFF` | `TITLE` | Preloaded at boot: title screen artwork stream |
| `23` | `$A000-$BFFF` | `MONSTER.CAT` (`Cx16Catalog`) | Preloaded at boot: monster catalog, 21 core engine fields x 279 creatures, level counts, `cat_available` (`279/279` playable), & `cat_undead[35]` (`5,976 / 8,192 B`, `2,216 B` free) |
| `24` | `$A000-$BFFF` | `LEGALUI` (`CX16_BANK_LEGAL = 24`) | Loaded on demand for license/source text; restores prior bank on return |
| `25-63` | `$A000-$BFFF` | Reserved (`CX16_BANK_WARM_BASE..END = 25..63`) | Free warm/extended HiRAM pool (39 banks = 312 KB; `CX16_BANK_COUNT = 64`) |

Bank 23 (`CX16_BANK_CATALOG`, formerly Bank 22 before Phase 2 `OVL.HOME` insertion)
is mapped only by `cx16_catalog_map` and `cx16_catalog_unmap`
(`platforms/cx16/monster_catalog_bank.s`), resident code that saves the
caller's bank (an overlay in Banks 9-21) and interrupt state and restores both,
while Bank 5 (`CX16_BANK_CATALOG_EXT`) holds the 8 extended Phase 5 fields per
creature (`MONSTER.EXT`, `2,232 B` at `$A000-$A8B7`, `5,960 B` free), read into
`cat_ext_record[0..7]` by `$00`-preserving `catalog_fetch_ext`.
The catalog's Huffman-coded names ride in Bank 4 after the corpus
(`Cx16HuffData`, virtual `$8DF6-$9C10`), read like the corpus.
`core/6502/monster_catalog.s` copies a species' 29 fields into resident `cr_*` rows
and decodes its name into the `$9B00` pool. Bank 6 (`CX16_BANK_ITEM_CAT`) holds
the preloaded `'ITM2'` `ITEM.CAT` (`7,478 B` at `$A000-$BD35`, `714 B` free).
Banks 7-8 (`CX16_BANK_EXT_BASE..END`) and Banks 25-63 (`CX16_BANK_WARM_BASE..END`)
are formally partitioned in `platforms/cx16/memory.s` (`0..63`, **23 used / 41 free = 328 KB free**)
and verified without collision at assemble time and by `check_memory_contract.py`.

## 3. Virtual-to-Banked Address Translation (`$2000-$9FFF`)

Every virtual address `V = zp_ptr + Y` in `$2000-$9FFF` maps deterministically
to a 8 KB RAM bank and `$A000-$BFFF` window address:

* Effective 16-bit address: `eff_addr = zp_ptr + Y`, with `eff_hi = eff_addr >> 8` and `eff_lo = eff_addr & $FF`.
* Target RAM bank: `bank = eff_hi >> 5` (`1` for `$20-$3F`, `2` for `$40-$5F`, `3` for `$60-$7F`, `4` for `$80-$9F`).
* Window address inside `$A000-$BFFF`: `win_addr = (((eff_hi & $1F) | $A0) << 8) | eff_lo`.

Because `zp_ptr + Y` is resolved to a 16-bit effective address before computing
`bank` and `win_addr`, indexed accesses `(zp_ptr0),y` and `(zp_ptr1),y` never
cross `$BFFF` into `$C000` ROM even when a map row straddles the `$3FFF/$4000`
boundary between Bank 1 and Bank 2.

All `mmu_safe_map_read_ptr0/1` and `mmu_safe_map_write_ptr0/1` calls execute in
fixed low RAM, save and restore `CX16_RAM_BANK_REG` (`$00`), and preserve `X`,
`Y`, and carry (`C`), so code executing inside any overlay bank (`9..21`) can
freely read and write the Map, `Cx16AuxData`, and `Cx16HuffData`.

### Multi-Bank Extended Helpers (`platforms/cx16/memory_bank.s`)

Fixed low RAM (`< $9B00`) also exposes `$00`-preserving accessors for explicit
bank numbers (`0..63`, covering reclaimed Banks `5..8` and warm pool `25..63`):

* `cx16_bank_read_byte`: reads bank `A` at `(zp_ptr0),y` into `A` (sets `N`/`Z`; preserves `X`, `Y`, `C`, `V`, `$00`).
* `cx16_bank_write_byte`: writes `A` to bank `X` at `(zp_ptr0),y` (preserves `A`, `X`, `Y`, flags, `$00`).
* `cx16_bank_read_block` / `cx16_bank_write_block`: copies `X` bytes (`0` = 256) between bank `A` `(zp_ptr0),y` and fixed Low RAM `(zp_ptr1),y` while restoring caller `$00`.
* `cx16_bank_copy`: copies `A`/`X` (16-bit byte length `lo`/`hi`) from `(zp_temp0, zp_ptr0)` to `(zp_temp1, zp_ptr1)` across any `$A000-$BFFF` banks using the shared 256-byte Low-RAM bounce buffer `CX16_ROW_STAGE_BASE` (`$0700-$07FF`). Each chunk runs under `php; sei ... plp` and restores `$00` between chunks, allocating zero new zero-page variables (reusing `zp_temp0..3`, `zp_ptr0..1`, `cx16_zp_scratch`).

## 4. Verification Gates

* Static memory contract self-test: `make testcx16-memory-contract-selftest` (`check_memory_contract.py --selftest`, `check_cx16_cart.py --selftest`, `test_cartridge.py --selftest`)
* Static linked-symbol & PRG extent gate: `make testcx16-memory-contract` (21 asserts × 2 build dirs + 23-asset cart verification)
* Runtime TestBench suite: `make testcx16-runtime` (27 scenarios in `platforms/cx16/harness_smoke.py`, including `bank_bounce_helpers`, `mage_identify_selector`, and `OVL.HOME` deposit/retrieve in `wizard_flow`)
* Cartridge verification suite: `make testcx16-cartridge` (`tools/check_cx16_cart.py`, `platforms/cx16/test_cartridge.py`)

## 5. Cartridge ROM Banks (`$C000-$FFFF`, Banks `32+`, `CX16_CARTRIDGE`)

When built with `-define CX16_CARTRIDGE` into isolated `build/cx16-cart/`:

* `$01` (`CX16_ROM_BANK_REG`) switches the 16 KB `$C000-$FFFF` window between KERNAL ROM (`0`) and Cartridge ROM (`32..39`, 8 × 16 KB = 128 KB NOR-flash image `build/cx16-cart/moria8-cx16.bin`, wrapped in 480-byte `.crt` header as `build/moria8-cx16.crt`).
* Because `$C000-$FFFF` does not overlap fixed low RAM (`$0000-$9EFF`) or the `$A000-$BFFF` banked RAM window (`$00`), cartridge asset copies require **no bounce buffer**.
* Bank `32` `$C000-$C003` carries `"CX16"`; `$C004` (`boot_cold_start` in `platforms/cx16/cartridge_boot.s`) copies a self-contained copier stub to `CART_COPY_STUB_ADDR` (`$0400-$04FF`, `FLOOR_ITEM_BASE`, unused before `entry_bootstrap`), copies `MORIA8.PRG` into `$0801..` from ROM Banks `32+`, restores `$00=0` and `$01=0` (KERNAL Bank 0), flushes `$A80A`, enables interrupts (`cli`), and jumps to `entry_bootstrap` (`$080D`).
* Bank `32` `$C100-$C1FF` holds 23 × 8-byte descriptors (`bank`, `rom_lo`, `rom_hi`, `dest_lo`, `dest_hi`, `ram_bank`, `size_lo`, `size_hi`) for `MORIA8.PRG`, `CX16.AUXDATA` (Bank 3), `CX16.HUFFDATA` (Bank 4), `MONSTER.EXT` (Bank 5), `ITEM.CAT` (Bank 6), `OVL.START..OVL.TITLE` (Banks 9–21, including `OVL.HOME` at Bank 19), `TITLE` (Bank 22), `MONSTER.CAT` (Bank 23), `LEGALUI` (Bank 24), `LICENSE`, and `SOURCE-OFFER`.
* Resident `platforms/cx16/cartridge_copy.s` (`cart_load_asset`, `cart_read`, `cart_load_prg`) saves and restores `$00`, `$01`, and processor status (`P`), never uses zero-page variables, and handles `$FFFF -> $C000` bank boundaries seamlessly.
* Character saves (`"THE.GAME"`..`"THE.GAME4"`) and `HALL.OF.FAME` remain on HostFS / SD Drive 8–11 (`save_device`) and are interchangeable with `build/cx16/MORIA8.PRG`.

* **`x16emu -testbench` cold-boot note:** VERA VBLANK interrupts do not advance `RDTIM` under `-testbench`, stalling `x16-rom`'s 60-jiffy `boot_cartridge` wait when `$C000..$C003` contains `"CX16"`. `platforms/cx16/test_cartridge.py` therefore runs unmodified autonomous `-cart`/`-cartbin` boot checks without `-testbench` and uses a testbench-only copy (`$C000 = $00` + `$0801: rts` stub) to reach `RDY` and invoke `RUN C004` directly.

## Legal Modal (`LEGALUI`)

`LEGALUI` is an uncached modal loaded on Title `A` (About) or Help `L` into temporary Bank 24 (`CX16_BANK_LEGAL = 24`, `$A000-$BFFF`), restoring the caller's RAM bank on exit; see [LEGAL_VIEWER.md](LEGAL_VIEWER.md).
