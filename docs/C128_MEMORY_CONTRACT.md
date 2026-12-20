# C128 Memory And Banking Contract

Load this document for C128 address placement, MMU or `$01` banking, overlays,
runtime-loaded/copied code, caches, KERNAL transitions, or physical VDC access.
Do not load it for shared gameplay changes that neither alter payload layout nor
touch C128-specific memory services.

`platforms/commodore/c128/memory128.s` is the executable runtime ownership
authority. `platforms/commodore/c128/boot128.s` is the executable authority for
boot-copy modes, physical copy/scrub bounds, and staging transitions. This
document summarizes both. Address changes must update the owning source and its
assertions, not only this table.

## Runtime Modes

| Mode | Configuration | Contract |
| --- | --- | --- |
| Startup/KERNAL | `MMU_NORMAL=$0e` | Bank 0, BASIC removed, system ROM and I/O visible |
| Operational Bank 0 | `MMU_ALL_RAM=$3e` | Bank 0 RAM, I/O visible; KERNAL reached through RAM stubs |
| Bank 1 data/cache | `MMU_RAM_BANK1=$7e` | Bank 1 RAM, I/O visible |
| Bank 1 no-I/O data / boot source | `MMU_RAM_BANK1_NOIO=$7f` | Bank 1 RAM with RAM, not I/O, visible at `$d000-$dfff` (boot staging and `< $4000` `SEI` common-RAM helpers `mmu_common_b1_noio_*` with `$d506=$0d`) |
| Bank 2 data/cache | `MMU_RAM_BANK2=$be` | Bank 2 RAM, I/O visible at `$d000-$dfff` (256KB MMU expansion Bank 2 cache via `mmu_common_xbank_*_page` and `mmu_common_bank_*_ptr1`) |
| Bank 3 probe | `MMU_RAM_BANK3=$fe` | Bank 3 RAM, I/O visible at `$d000-$dfff` (`c128_detect_256k` 4-bank probe target) |
| Boot copy destination | `MMU_ALL_RAM_NOIO=$3f` | Bank 0 RAM with RAM, not I/O, visible at `$d000-$dfff` |

During normal runtime, bit 2 of `$01` stays set. MMU configuration bit 0 also
controls whether I/O or RAM is exposed at `$d000-$dfff`; boot copy and the
bottom-common `< $4000` `SEI` Bank 1 data helpers (`mmu_common_b1_noio_read/write_ptr0/1`,
`C128M-014`) deliberately use `$7f` while preserving `$d506=$0d` (4 KB bottom/top
common RAM + CPU vectors) and restoring `MMU_ALL_RAM` (`$3e`) before `plp`.
Access under KERNAL ROM or `$d000-$dfff` I/O requires the established
interrupt-safe helpers; raw bank changes must not bypass their save/restore
discipline.

## Bank 1 Ownership Snapshot

This is a descriptive snapshot aligned with v2.1.0 (`2026-12-19`). `memory128.s` constants and
overlap assertions are the executable authority; never edit this table alone.

| Span | Owner/lifetime |
| --- | --- |
| `$0000-$0fff` | common RAM; shared, not cache-safe |
| `$1000-$1fff` | UI overlay cache |
| `$2000-$2fff` | HELP overlay cache |
| `$3000-$3fff` | ITEMS overlay cache |
| `$4000-$730b` | active 198x66 live map span (`13,068 B` — full `MAP_SIZE` on C128; also used at cold boot before title/dungeon generation as the transient `7,478 B` `$4000-$5d35` staging buffer for streaming `ITEM.CAT` into 16 KB VDC RAM under `C128M-015`) |
| `$730c-$73ff` | reserved unowned gap between map and DB regions (`244 B`) |
| `$7400-$7a5f` | DB/data region (`Bank1DB`, `1,632 B`, `C128M-013`/`C128M-015`): `recall[279]` (`1,116 B` at `$7400-$785b`) + `zp_save_buf` (`142 B` at `$785c-$78e9`, `bank1_db_end = $78ea`, `374 B` free to `$7a5f`), accessed through `mmu_safe_db_read/write_ptr0/1`. Replaces the retired `128.names` payload (`ITEM.CAT` serves all `361` VMS item templates and `55` ego names directly from 16 KB VDC RAM on disk builds or MD128 cartridge ROM on `.crt` builds; C128 does not use REU, `reu_present = 0`) |
| `$7a60-$9567` | the monster catalog (C128M-007): `$7a60-$7e5f` the name pool, 32 species slots x 32 B written at species fetch; `$7e60-$9542` `128.cat`, the catalog's 21 fields x 279 creatures, loaded at boot; 37 B spare. Until 2026-11-02 the tier cache, 6920 bytes |
| `$9568-$97ff` | title marker/data cache (663 data bytes; the title art needs 593-624) |
| `$9800-$9aff` | Reserved (`BANK1_OVERLAY_MODAL`, `3` pages = `768 B`; `ModalMiscOverlay` `ovl.modal` ID `9` is cold/uncached with `C128_OVERLAY_MODAL_CACHE_PAGES = 0` since Wave 4 moved `ui_equipment.s` and `ui_wizard.s` into it, growing `ovl.modal` to `2,884 B`) |
| `$9b00-$9fff` | DISARM small-overlay cache (`BANK1_OVERLAY_DISARM`, `5` pages = `1,280 B`; hosts `DisarmOverlay` + overlaid `repeat_prefix_cold.s` zero-swap `'0'` parser) |
| `$a000-$afff` | `128.cnm`, the catalog's Huffman-coded names (tree, pointers, bitstreams; 3380 B), loaded at boot (C128M-007). Until 2026-11-02 the STARTUP overlay cache: STARTUP now loads from disk |
| `$b000-$bfff` | TOWN overlay cache |
| `$c000-$cfff` | DEATH overlay cache (`OVL_DEATH` remains cached in Bank 1) |
| `$d000-$dfff` | Bank 1 High Data Window (`4,096 B`, `C128M-014`): `$d000-$d8b7` `128.cex` (`2,232 B`, `279 x 8 B` Phase 5 extended monster catalog rows, loaded at boot from `128.CEX` / `CART_ASSET_CEX`), `$d8b8-$dcb7` `BANK1_STORE_INV_RESERVED` (`1,024 B` reserved), `$dcb8-$df37` `msg_history` (`640 B`, `8 x 80 B` message ring buffer), and `$df38-$dfff` (`200 B` free); accessed strictly via bottom-common `< $4000` `SEI` + `MMU_RAM_BANK1_NOIO ($7f)` helpers (`mmu_common_b1_noio_read/write_ptr0/1`) |
| `$e000-$efff` | DUNGEON overlay cache |
| `$f000-$feff` | runtime top-common view shared with Bank 0; physical Bank 1 `$f000-$feea` (`3,819 B`, `21 B` free `< $ff00`) owns the read-only Huffman corpus, exposed only by the atomic Huffman helpers |
| `$fffa-$fffb` | physical Bank 1 NMI vector bridge used only during transient Huffman reads with top common disabled |

### Bank 2 Ownership Snapshot (256KB MMU Expansion, Disk Builds, `MMU_RAM_BANK2 = $be`)

When `c128_detect_256k` detects 4 independent 64 KB MMU RAM banks (`c128_ram_256k = 1`, `C128M-018`), disk builds preload cold overlays and modal/legal payloads into physical Bank 2 (`memory128.s` `BANK2_*` constants and non-overlap `.assert`s; I/O stays visible at `$d000-$dfff` under `$be`):

| Span | Size | Owner/lifetime |
| --- | --- | --- |
| `$0000-$0fff` | `4,096 B` | Bottom common RAM shared with Bank 0 (`$d506=$0d`) |
| `$1000-$1fff` | `4,096 B` | `OVL_STARTUP` (`128.START`, ID `1`) cache slot |
| `$2000-$2fff` | `4,096 B` | `OVL_CHEST` (`128.CHEST`, ID `10`) cache slot |
| `$3000-$3fff` | `4,096 B` | `OVL_HOME` (`128.HOME`, ID `11`) cache slot |
| `$4000-$4fff` | `4,096 B` | `OVL_STORAGE` (`128.STORAGE`, ID `12`) cache slot |
| `$5000-$59ff` | `2,560 B` | `LEGALUI` (`BANK2_LEGALUI_PAGES = $0a` pages covering `$e000-$e9ff`, strictly below `legal_zp_save = $ee00`; tracked by `C128_BANK2_LEGALUI_BIT`) |
| `$5a00-$5fff` | `1,536 B` | Reserve above `LEGALUI` |
| `$6000-$80ff` | `8,448 B` | `128.PLAY` (`BANK2_PLAY_PAGES = $21` pages = full `$af00-$cfff` modal window; tracked by `C128_BANK2_PLAY_BIT`) |
| `$8100-$93ff` | `4,864 B` | `128.PERSIST` (`BANK2_PERSIST_PAGES = $13` pages covering `$af00-$c1ff`, strictly below `128.PLAY` live state; tracked by `C128_BANK2_PERSIST_BIT`) |
| `$9400-$a3ff` | `4,096 B` | `OVL_MODAL_MISC` (`128.MODAL`, ID `9`) cache slot |
| `$a400-$cfff` | `11,264 B` | Free Bank 2 RAM |
| `$d000-$dfff` | `4,096 B` | I/O window visible under `MMU_RAM_BANK2 = $be` |
| `$e000-$efff` | `4,096 B` | Free Bank 2 RAM (includes `$e000` hardware probe address) |
| `$f000-$ffff` | `4,096 B` | Top common RAM shared with Bank 0 (`$d506=$0d`) |

The staged PRG payload begins at `$1c01`, and the boot page copier physically reads
and scrubs Bank 1 `$1c00-$feff`, including RAM under `$d000-$dfff` while a
no-I/O mode is selected. Post-boot (`c128_load_core_residents` / `msg_init`),
`128.cex` (`$d000-$d8b7`) is loaded into Bank 1 `$d000` and `msg_history`
(`$dcb8-$df37`) is initialized in Bank 1; all runtime reads/writes to
`$d000-$dfff` execute exclusively inside bottom-common `< $4000` (`$0c06+`)
under `sei` + `MMU_RAM_BANK1_NOIO ($7f)` (`C128M-014`). Cache validity cannot be
assumed until the relevant cache has been repopulated and marked valid.

Important Bank 0 ownership includes the consolidated resident image
(`moria128.prg`, `Default` linked `$1c01..<$af00`, absorbing the former
`128.world`, `128.item`, `128.select`, and `128.diskio` sub-PRGs under
`C128M-011` and keeping the modal footer `press_key_str`, `slain_str`, and
cartridge reader `cart_read`/`cart_desc_buf < $8000` resident), `$af00-$cfff`
(`128.persist` / `128.play`), floor items at `$1a00-$1aff`, runtime scratch at
`$1b00-$1bff`, the overlay window at `$e000-$efff` (hosting cold/uncached
`ovl.modal` ID `9` `ModalMiscOverlay` `$e000-$eb44` [`2,884 B` payload,
`C128_OVERLAY_MODAL_CACHE_PAGES = 0`] with
`winner_apply_retirement_bonus_storage`, `ui_wizard.s`, and `ui_equipment.s`,
and uncached `HomeOverlay` ID `11`
`ovl.home` `$e000-$efd2` [`4,050 B`, `46 B` free]), and reloadable banked
code at `$f000` below `$ff00`. `main.s` and `cartridge_copy.s` assertions are
authoritative for resident bounds and the `< $8000` cartridge-bank-safe
boundary (`item_pickup`, `run_initialize`, `hal_item_cat_read_byte`, and
`vdc_item_cat_map_addr` all reside in Bank 0 `Default < $af00` under `C128M-015`).

## 16 KB Physical VDC RAM Ownership Snapshot

`memory128.s` (`VDC_*` constants and overlap `.assert`s) and `dungeon_render_vdc.s`
(`RVSD_SCRATCH_*` `.assert`s) are the executable authority for physical MOS 8563/8568
16 KB VDC RAM (`$0000-$3fff`).

| VDC Span | Size | Owner/lifetime |
| --- | --- | --- |
| `$0000-$07ff` | `2,048 B` | 80x25 character matrix (`$0000-$07cf` = `2,000 B` live; `$07d0-$07ff` = `48 B` spare past live end, never overwritten by `screen_clear`) |
| `$0800-$0fff` | `2,048 B` | 80x25 attribute matrix (`$0800-$0fcf` = `2,000 B` live with `VDC_ATTR_MODE = $80` selecting Set 1; `$0fd0-$0fff` = `48 B` spare, never overwritten by `screen_clear`) |
| `$1000-$10ff` | `256 B` | `dungeon_render_vdc.s` overlap-safe right-scroll scratch (`RVSD_SCRATCH_CHAR = $1000`, `RVSD_SCRATCH_ATTR = $1080`, `78 B` each) |
| `$1100-$1fff` | `3,840 B` | `ITEM.CAT[0..3839]` (`VDC_ITEM_CAT_LO_BASE..END`, `C128M-015`, disk builds; untouched on `.crt` which reads MD128 ROM directly) |
| `$2000-$3fff` (bytes `0..7` / 16 B cell) | `4,096 B` | Live 8x8 glyph rasters across all `512` character cells (`$2000-$2fff` Set 0 uppercase/graphics, `$3000-$3fff` Set 1 mixed-case gameplay font; `8` scanlines/row uses only cell bytes `0..7`) |
| `$2000-$3fff` (bytes `8..15` / 16 B cell) | `4,096 B` | Unused scanline tail in 8-scanline text mode: `ITEM.CAT[3840..7477]` (`3,638 B` across `455` cells at `$2008-$200f, $2018-$201f, ..., $3c68-$3c6d`, `458 B` spare to `$3fff`, `C128M-015`). Populated once at boot (`c128_load_core_residents`) strictly AFTER any `JDLCHR` (`$ff62`) font restore |

### 64 KB Physical VDC RAM Extended Ownership Snapshot (`vdc_64k_present = 1`, `C128M-022`)

When `vdc_detect_64k` confirms non-aliasing `$1000`/`$1100`/`$5000`/`$9000` with Reg 28 bit 4 = `1` (`4164/4464` DRAM mode), `$0000-$0fff` (`screen` + `attr`), `$1000-$10ff` (`RVSD_SCRATCH_*`), and `$2000-$3fff` (character sets) keep their 16 KB roles, `$1100-$1fff` stays idle, and `$4000-$ffff` (`48 KB`) is mapped as:

| VDC Span | Size | Owner/lifetime |
| --- | --- | --- |
| `$4000-$5fff` | `8,192 B` | Contiguous `ITEM.CAT` (`VDC_64K_ITEM_CAT_BASE..END`, `7,478 B` used, `714 B` spare; linear read via `vdc_item_cat_map_addr`) |
| `$6000-$6fff` | `4,096 B` | `OVL_STARTUP` cache (`VDC_64K_OVERLAY_STARTUP_BASE..END`) when Bank 2 cache is absent |
| `$7000-$7fff` | `4,096 B` | `OVL_CHEST` cache (`VDC_64K_OVERLAY_CHEST_BASE..END`) when Bank 2 cache is absent |
| `$8000-$8fff` | `4,096 B` | `OVL_HOME` cache (`VDC_64K_OVERLAY_HOME_BASE..END`) when Bank 2 cache is absent |
| `$9000-$9fff` | `4,096 B` | `OVL_STORAGE` cache (`VDC_64K_OVERLAY_STORAGE_BASE..END`) when Bank 2 cache is absent |
| `$a000-$a9ff` | `2,560 B` (`10` pp) | `LEGALUI` cache (`VDC_64K_LEGALUI_BASE..END`; `$aa00-$afff` = `1,536 B` spare) when Bank 2 cache is absent |
| `$b000-$d0ff` | `8,448 B` (`33` pp) | `128.play` cache (`VDC_64K_PLAY_BASE..END`) when Bank 2 cache is absent |
| `$d100-$e3ff` | `4,864 B` (`19` pp) | `128.persist` cache (`VDC_64K_PERSIST_BASE..END`) when Bank 2 cache is absent |
| `$e400-$f3ff` | `4,096 B` | `OVL_MODAL_MISC` cache (`VDC_64K_OVERLAY_MODAL_BASE..END`) when Bank 2 cache is absent |
| `$f400-$ffff` | `3,072 B` | Free (`< VDC_64K_RAM_SIZE`) |

## Required Change Record

For CPU-memory ownership, address, MMU, load, or copy changes, complete
applicable fields and mark safety-critical irrelevant fields `N/A` with
evidence. A VDC-only change uses the explicit VDC record below instead.

```text
symbol/payload and linked segment:
PRG load header:
source and destination spans:
source/destination bank and lifetime:
MMU/$01 configuration at load, copy, execution and return:
common-RAM and interrupt/vector assumptions:
KERNAL transition path:
overlapping owners and guarding assertions:
production runtime test:
```

Unknown bank visibility, ownership, copy survival or return state blocks the
change. A correct linked address alone is insufficient.

## Physical VDC Contract

VDC screen and attribute memory are not CPU RAM. Changes must identify active
VDC register, internal source/destination address, row stride, copy direction,
ready polling, and whether horizontal/vertical paths share equivalent bounds.
Shared map coordinates must not depend on VDC physical layout.

```text
active VDC register(s):
internal source and destination addresses:
screen/attribute base and row stride:
copy direction, length, and overlap policy:
ready-polling and interrupt assumptions:
horizontal/vertical bound equivalence:
production runtime test:
```

## Failure Interpretation

Presume a memory-contract defect until disproved for CPU JAM, moving crash
addresses after byte-size changes, blank map with valid UI, overlay-specific
corruption, horizontal/vertical VDC divergence, save corruption after layout
work, or a new runtime timeout.

## Verification Matrix

| Change | Required gate |
| --- | --- |
| Any C128 layout change | `make build`, assembler map/prints, all ownership assertions |
| Overlay/cache/load/copy change | linked symbol, PRG header, banks and spans inspected; focused production runtime test |
| Broad banking/MMU/runtime-loaded change | `make test128-fast-smoke`, then authoritative `make test128` |
| Physical VDC change | horizontal, vertical, copied-interior and stale-tile production tests |
| Shared payload composition | affected C64 and Plus/4 build/runtime gates |

A test importing a routine at a convenient address proves its logic, not its
C128 memory contract.

## Executable Enforcement

| Invariant | Current gate | Command/status |
| --- | --- | --- |
| Bank isolation, IRQ-state preservation, CPU-memory row-copy helpers, and Bank 1 `$d000-$dfff` `$7f` bounce spike | `platforms/commodore/c128/tests/test_memory128.s` | `TEST_FILTER='memory128' make test128` |
| Bank 1 ownership, `< $af00` consolidated resident bound, `< $8000` cartridge/legal-stream bounds, and overlay bounds | `.assert` blocks in `memory128.s`, `main.s`, `cartridge_copy.s`, and `legal.s` | `make build128`, `make cartridge128` |
| Built payloads: each standalone PRG at its segment's start and within its max, `moria128.prg` inside `$1c01..$aeff`, resident Bank 0 windows and emitted bytes pairwise disjoint, `Bank1DB` (`recall[279]` + `zp_save_buf`) inside `$7400..$7a5f` before the catalog name pool | `tools/check_c128_payloads.py` (actual emitted bytes, not end labels) | `make check128-payloads`; runs before `make test128` and `make test128-fast-smoke` |
| Overlay/cache runtime behavior and partial preload fallback | `cache_survival_smoke`, `hot_path_zero_disk_smoke`, `overlay_partial_failure_smoke`, `overlay_data_transition_smoke` (`preload_partial_failure_smoke` retired under `C128M-007`) | `TEST_FILTER='cache' make test128`, then authoritative `make test128` for broad changes |
| VDC copy/scroll and VDC `ITEM.CAT` non-overlap physical behavior | `platforms/commodore/c128/tests/test_vdc_scroll_delta128.s`, `platforms/commodore/c128/tests/test_item_desc128.s`, `hot_path_zero_disk_smoke` | `TEST_FILTER='vdc_scroll_delta128\|item_desc128\|hot_path_zero_disk_smoke' make test128` |
| Complete normal/no-I/O MMU and KERNAL transition matrix | none | `NOT IMPLEMENTED` |

## Decision Ledger

Accepted rows dated 2026-07-09 record explicit maintainer decisions from the
work16 C128 memory review; this ledger is their durable approval provenance.

| ID | Status | Owner/date | Scope and selected rule | Evidence/enforcement | Supersedes |
| --- | --- | --- | --- | --- | --- |
| C128M-001 | Accepted | Project maintainer, 2026-07-09 | `memory128.s` constants/assertions are executable ownership authority | `make build`, `test_memory128.s` | prose-only ownership |
| C128M-002 | Superseded in part by C128M-014 | Project maintainer, 2026-07-09 | After boot staging is scrubbed, `$d000-$dfff` remained an I/O-visible reserved runtime/cache gap in Bank 1 until Phase 5 (`C128M-014`) adopted guarded `< $4000` `SEI` + `$7f` runtime data ownership; Bank 1 overlay page-copier cache slots still avoid `$d000-$dfff` | maintainer decision; overlap assertions; boot-copy mode review | none |
| C128M-003 | Accepted | Project maintainer, 2026-07-09 | New cache/map/common-RAM use requires a separate layout design and overlap assertions | build assertions and authoritative `make test128` | none |
| C128M-004 | Superseded in part by C128M-019 | Project maintainer, 2026-08-12 | Modal-misc overlay gets a Bank 1 cache slot at `$9800-$9CFF`, carved from title-cache slack (title art needs 593-624 B of the former 1928 B cache); overlay cache covers IDs 1-9 with a second ready-bit byte | maintainer direction this session; `memory128.s` overlap asserts; `cache_survival_smoke` and partial-failure smokes | none |
| C128M-005 | Accepted | Project maintainer, 2026-10-25 | Store init/restock (`store_restock_overlay.s`) moves from the items overlay (ID 7, full after store stacking) to the cold chest overlay (ID 10); `tramp_store_init_all`/`tramp_store_restock_all` load ID 10, a disk load at new game and town re-entry. Bank 1 has no free slot to cache ID 10 (largest free span: 244 B at `$730C`). Maintainer: "I don't want the load, but let's do it for now." | `main.s` ID assert and overlay-fit asserts; `make test128` | cache ID 10 if Bank 1 space is found |
| C128M-007 | Accepted | Project maintainer, 2026-11-02 | The monster catalog replaces the tiers (`docs/MONSTER_CATALOG_DESIGN.md`): it takes the tier cache window (name pool, then `128.cat` fields) and the STARTUP overlay slot (`128.cnm` names, Huffman-coded with their own tree). STARTUP is no longer cached: New Game loads it from disk. The level index is resident in `128.world`; the fetch reads Bank 1 through the safe DB and Huffman helpers. Names on disk were declined unless needed. Maintainer: "let's not cache the start overlay. and then huffman-code the names, but avoid #2 unless we need to." | `memory128.s` catalog spans and overlap asserts; `main.s` segment asserts; `make check128-payloads`; `catalog_spawn_smoke`, `cache_survival_smoke`; `make test128` | C128M-004's STARTUP cache slot; the tier cache |
| C128M-006 | Accepted | Project maintainer, 2026-10-31 | `slain_str` ("You have been slain.", 21 B, read-only, read only by Bank 0 `core/6502/game_loop.s`) moves from `128.item` to the always-resident `128.diskio`, beside `press_key_str`, because the 33-slot inventory arrays (+16 B) would overflow `128.item` by 3 B. `128.item` keeps 18 B free; `128.diskio` 30 B (21 B in the tightest test variant) | `main.s` asserts `slain_str` lies inside the disk-I/O payload; `make check128-payloads`; `make test128` | none |
| C128M-008 | Accepted | 2026-11-09 | The program-media probe (`disk_program_media_present`, `c128_program_play_exists`, `c128_ppe_tries`, `c128_program_read_command_status`, `c128_program_play_read_filename`; 201 B of Bank 0 code and data, called only from Bank 0 resident code) moves from `128.item` to `128.world`, because 16-item stores (+224 B of store arrays) overflowed `128.item` by 166 B. Both payloads are always resident in Bank 0 and `128.world` loads first (`c128_load_core_residents`), so the probe is present at least as early as before. `128.world` now ends at `$8B58` (247 B free), `128.item` at `$A7DC` (35 B free) | `main.s` asserts the probe lies inside the world payload; `make check128-payloads`; `make test128` | none |
| C128M-009 | Accepted | 2026-11-11 | `eff_find_doors` and its row counter (Detect Doors/Stairs, 66 B) move from `128.item` to the tail of `128.play`, because the four VMS wands (MON-031) overflowed `128.item` by 25 B. It runs only in play (the spell and the wizard), never while `128.persist` holds the `$AF00` window. The wands' own effects (`core/6502/wand_bolt_entries.s`) ride the death overlay beside the other Phase 3 handlers its table calls | `main.s` asserts `eff_find_doors` lies between `c128_resident_play_body` and `c128_resident_play_end`; `make check128-payloads`; `make test128` | none |
| C128M-010 | Accepted | 2026-11-12 | `look_flash_target.s` (30 B) and `player_adjust_equipment_stat.s` (31 B) move from `Default` to the tail of `128.world` (`C128ResidentWorld`), because the legal-viewer merge pushed `Default` in `title_art_smoke` (+26 B) and `cache_survival_smoke` (+32 B) past `$6000`. `128.world` is always-resident Bank 0 RAM below `$D000` (`$6000-$8C4F`), loaded before `128.item`/`128.play`, leaving 25 B free in `128.world` and ≥29 B free below `$6000` in the tightest test variant (403 B in product) | `main.s` asserts both symbols lie inside `C128ResidentWorld`; `io_contracts.s` `C128AuditBelowIo`; `make check128-payloads`; `make test128` | none |
| C128M-011 | Accepted | 2026-11-14 | Consolidate the four historical always-resident Bank 0 sub-PRGs — `128.world` (`$6000`), `128.item` (`$8c50`), `128.select` (`$a800`), and `128.diskio` (`$ab00`) — into the single contiguous Bank 0 `Default` resident image `moria128.prg` (`$1c01..<$af00`). Those internal boundaries originated when separate pre-allocated Bank 0 segments were loaded off disk at fixed base addresses; keeping four fixed buckets trapped small slacks behind artificial walls (`$6000`/`$8c50`/`$a800`/`$ab00`), forcing ad-hoc symbol relocations (`C128M-006`/`008`/`010`). Merging them into `Default` frees dead boundary slack (`605 B` free `< $af00` on disk, `1,020 B` free `< $af00` on cartridge), drops 4 runtime preload files (`23 -> 19` / `26 -> 22`), and frees 4 Magic Desk 128 directory slots (`CART_ASSET_COUNT` `31 -> 27` of `32`), while leaving `$af00-$cfff` (`128.persist`/`128.play`), `$0a80-$3fff` low common/runtime payloads (`128.fdisk`/`RuntimeLowData`/`boot_copier`), Bank 1 payloads, and `$e000-$efff` overlays untouched. Cartridge-bank-safe code/data running with External Function ROM mapped at `$8000-$bfff` (`MMU_CR=$3a`) remains strictly `< $8000` (`cart_reader_end=$21d1`, `legal_os_fill_cache=$2f76`). | `main.s` asserts `program_end <= $af00`, `* == program_end`, and `< $af00` resident symbol bounds; `cartridge_copy.s` asserts `cart_read`, `cart_desc_buf + CART_DESCRIPTOR_SIZE`, and `cart_reader_end <= $8000`; `legal.s` asserts `legal_os_fill_cache < $8000`; `tools/check_c128_payloads.py`; `tools/check_c128_md128.py`; `make test128` | `C128M-006`, `C128M-008`, `C128M-010` cross-wall placements |
| C128M-012 | Accepted | 2026-11-14 | Phase 2 cold code eviction on C128 : (1) enable `HOME_OVERLAY_SEPARATE` and `RECALL_VIEW_OVERLAYED`, moving `core/6502/ui_home.s` (from `128.bank`) and `core/6502/ui_home_text.s` (from `ovl.town`) into a new uncached on-demand `$e000` overlay `ovl.home` (`128.home`, `OVL_HOME = 11`, skipped by `c128_preload_all_overlays`), wired via `platforms/commodore/c128/overlays.mk`, `hal_platform_overlay_count = 11`, 12-byte `ovl_ready_mask`/`ovl_ready_mask_hi`, `tramp_store_enter` `#STORE_HOME` dispatch, and `CART_ASSET_HOME = 23` (`CART_ASSET_COUNT` `27 -> 28` of `32`); (2) keep `SAVE_IN_STORAGE_OVERLAY` OFF (`128.persist` already holds `save.s`/`save_slot_menu.s`/`title_screen.s`); (3) evict `wizard_generate_item_execute` (`:WizardGenExecSegment()`) from `128.play` into `128.bank` (`RuntimeBankedCode` `$f000`) rather than `ovl.modal` so Bank 1 `cache.ovl.modal` (`225 B` free) does not overflow, move `recall_view_body` (`:RecallViewBodySegment()`) from `128.play` into `ovl.ui`, move `eff_find_doors`/`eff_fd_row` from `128.play` into `Default`, and move `core/6502/ui_disk_setup.s` from `ovl.help` into `128.persist` (`disk_setup_runtime128.s` enters via `c128_modal_require_persist`). | `main.s` segment/ID/mask `.assert`s; `io_contracts.s` `C128AuditHomeOverlay`; `cartridge_contract.s` `28`-asset `.assert`; `check_c128_payloads.py --both` (`24` payloads); `check_c128_md128.py`; `test128-fast-smoke`, `test128`, `test128-cartridge` | `C128M-009` placement of `eff_find_doors` in `128.play` |
| C128M-013 | Accepted | 2026-11-15 | Phase 4 full VMS item/ego/trap/recall/Save V2 integration on C128 : (1) retire `128.names` from Bank 1 `$7400-$7a5f` (`Bank1DB`) and place `recall[279]` (`1,116 B`, `$7400-$785b`) + `zp_save_buf` (`142 B`, `$785c-$78e9`, `bank1_db_end = $78ea`, `374 B` free) in `Bank1DB` accessed via `mmu_safe_db_read/write_ptr0/1`; (2) adopt `'ITM2'` `item.cat` (`7,573 B` at Phase 4; now `7,478 B`) + `item.idx` (since retired on C128 by `C128M-015`), reading records into Bank 0 `$1b00-$1bff` (`icat_sector_buf`) from REU Bank 2 (`$020000`) when REU is present, from MD128 cartridge ROM (`CART_ASSET_ITEM_CAT = 25`), or via 1541/1571/1581 direct `U1` sector reads (`common/item_cat_fetch.s`); (3) enable `SAVE_IN_STORAGE_OVERLAY` (`ovl.storage` / `128.storage`, `OVL_STORAGE = 12`, `$e000-$effa`, `4,091 B`, `5 B` free, uncached on-demand `$e000` overlay) and move `platforms/shared/save.s` into `StorageOverlay` while `128.persist` (`$af00-$c028`, `4,393 B`, `4,055 B` free) retains `title_screen.s`, `save_slot_menu.s`, `ui_disk_setup.s`, and `item_cat_boot_load`; (4) update MD128 cartridge directory to `29/32` slots (`CART_ASSET_COUNT = 29`, `126,172 B` free) and Save Format V2 (now superseded by Save Format V3 `$23` / `17,356 B` stream). | `memory128.s` & `main.s` `.assert`s; `check_c128_payloads.py --both`; `check_c128_md128.py` (`29/32` assets); `report_memory_budgets.py --port c128`; `make test128` & `make test128-cartridge` | `128.names` in Bank 1 `$7400-$7a5f`; `C128M-012` keeping `SAVE_IN_STORAGE_OVERLAY` OFF |
| C128M-014 | Accepted | 2026-11-16 | Phase 5 full `279/279` VMS monster catalog (`29` SoA fields, `4` attacks, `19` `ADESC_*` verbs, `24` `ATK_*` effects, `5` `MSF2_*` spells, `CD_*`/`CM2_*`) & Bank 1 `$d000-$dfff` data adoption : (1) amend `C128M-002` to allocate Bank 1 `$d000-$dfff` (`4,096 B`) to `128.cex` (`$d000-$d8b7`, `2,232 B`, `279 x 8 B` extended species rows loaded at boot via `c128_load_catalog_ext_prg` / `CART_ASSET_CEX`), `BANK1_STORE_INV_RESERVED` (`$d8b8-$dcb7`, `1,024 B` reserved), and `msg_history` (`$dcb8-$df37`, `640 B`, freeing `640 B` of Bank 0 `Default` RAM; `$df38-$dfff` = `200 B` free), accessed strictly via bottom-common `< $4000` (`$0c06+`) `SEI` + `MMU_RAM_BANK1_NOIO ($7f)` pointer thunks (`mmu_common_b1_noio_read/write_ptr0/1` with `$d506 = $0d`), while keeping `OVL_DEATH` cached at `$c000-$cfff`; (2) evict Wave 5.2 cold code (`player_chargen_cold.s`, `trap_trigger_cold.s`/`trap_damage_cold.s`, `door_open_close_cold.s`, `item_drop_cold.s`, `starting_kit_cold.s`, `player_bg_draw_cold.s`, `ui_help_cmd_cold.s`) and cold zero-HP melee effects (`mae_steal` -> `ovl.items`, `mae_lose_exp`/`ATK_AGGRAVATE` -> `128.bank`, `mae_disenchant`..`mae_eat_charges` -> `ovl.home`), plus 80-col `ui_recall.s` tables in `ovl.ui`; (3) update MD128 cartridge directory to `30/32` slots (`CART_ASSET_COUNT = 30`, `140,399 / 262,144 B` used, `121,745 B` free). | `memory128.s` `$d000-$dfff` `.assert`s; `catalog_ext_fetch128.s`; `check_c128_payloads.py --both`; `check_c128_md128.py` (`30/32` assets); `report_memory_budgets.py --port c128`; `make test128` & `make test128-cartridge` | `C128M-002` blanket post-boot runtime ban on Bank 1 `$d000-$dfff`; Bank 0 `msg_history` |
| C128M-015 | Accepted | 2026-11-16 | Eliminate all runtime floppy disk seeks on C128 disk builds across `ITEM.CAT` reads, `g` item pickup, `Shift+dir` running, `o`/`c` plain + locked doors, and floor traps using native C128 Bank 0 + 16 KB VDC RAM only (C128 never uses REU): (1) replace `ITEM.IDX` + `item_catalog_records.s` sector streaming on disk builds with `platforms/commodore/c128/item_cat_vdc128.s`, which loads `ITEM.CAT` (`7,478 B` in current 361-item catalog) at boot (`c128_load_core_residents`, strictly after any `$ff62` `JDLCHR` font restore, keeping `20/20` startup load count unchanged) via `crl_sa = 0` into Bank 1 `MAP_BASE` (`$4000-$5d35`), verifies `'ITM2'`, and streams `ITEM.CAT[0..3839]` into VDC `$1100-$1fff` (`3,840 B`) and `ITEM.CAT[3840..7477]` into the unused scanlines `8..15` of `455` character cells in VDC `$2008-$3c6d` (`4,096 B` capacity, `458 B` spare, leaving all Set 0 `$2000` and Set 1 `$3000` scanlines `0..7` untouched); `C128_CARTRIDGE` retains `hal_item_cat_cart_read_byte` (`< $8000`); (2) promote `item_pickup` (`220 B`, out of uncached `StorageOverlay`, retiring `HAL_PLATFORM_ITEM_PICKUP_OVERLAY` and `tramp_item_pickup`) and `run_initialize` (`166 B`, out of `ModalMiscOverlay`) into Bank 0 `Default` (`moria128.prg` `$1c01-$adb2`, raising disk `Default` headroom `155 -> 334 B`, `128.play` `233 -> 268 B`, `cache.ovl.modal` `39 -> 205 B`, and `ovl.storage` `3 -> 223 B`); keep `door_try_open`/`close` in cached `OVL_HELP` and `door_pick_roll` in cached `OVL_DISARM`. | `memory128.s`, `dungeon_render_vdc.s`, & `main.s` VDC/resident `.assert`s; `io_contracts.s`; `check_c128_payloads.py --both`; `check_c128_md128.py`; `check_overlay_calls.py --port c128 --check-sym`; `item_desc128`, `cache_survival_smoke`, `hot_path_zero_disk_smoke`; `make test128` & `make test128-legal` | `C128M-013` runtime `ITEM.IDX`/`U1` sector streaming on C128 disk builds; `item_pickup` in `ovl.storage`; `run_initialize` in `ovl.modal` |
| C128M-016 | Accepted | 2026-11-20 | `catalog_place_far` (`core/6502/monster_catalog.s`: the win creature at generation and the turn's VMS wanderer, MON-039; `catalog_place_win_creature` / `catalog_place_wanderer` entries, 105 B) moves from Bank 0 `Default` to the head of `128.play` (`C128ResidentPlay`, `$af03-$af6b`) through `:CatalogWinBegin()`/`:CatalogWinEnd()` in `monster_catalog128.s`, because 920c0c0 left the product image 64 B below `$af00` and put the `C128_TEST_TITLE_ART_CONTENT` variant 66 B over it. The play signature (`c128_resident_play_sig0..2`) is now emitted before `monster_catalog128.s` so it stays the payload's first three bytes. Callers: `monster_spawn_level` (Bank 0, called only from `game_loop.s` in `128.play`) and `turn_post_action` (`128.play`); the modal `128.persist` that shares `$af00` calls neither | `main.s` asserts (program image `<= $af00`, play signature at `$af00`, play `<= $d000`, persist below `main_loop`/`player_died`), `monster.s` assert `catalog_place_win_creature < $e000`, `check_c128_payloads.py`; `make test128` | none |
| C128M-017 | Accepted | 2026-11-26 | Extract MON-044 Gain-Stat helpers (`core/6502/player_gain_stat_helpers.s`: `player_step_healthy_sum_y`, `player_apply_stat_delta_y`, behind `PLAYER_GAIN_STAT_HELPERS_EXTERNAL`) from Bank 0 `Default` (`player.s`) into `C128ResidentPlay` (`128.play`), freeing `Default` headroom (`program_end = $ae83`, `125 B` free `< $af00` disk; `$ac54`, `684 B` free cart) while leaving `128.play` at `$cf74` (`140 B` free `< $d000`). Sole caller `eff_gain_stat.s` runs from `ovl.storage` during gameplay when `128.play` is mapped (`$af00-$cfff`), and the helpers jump only to Bank 0 `Default` (`pses_zero_res_write_y`, `pses_write_cur_y`, `player_step_equip_stat_y`) | `main.s` `player_step_healthy_sum_y >= c128_resident_play_body && player_step_healthy_sum_y < c128_resident_play_end && player_apply_stat_delta_y >= c128_resident_play_body && player_apply_stat_delta_y < c128_resident_play_end`, `check_c128_payloads.py --both`, `make test128` | `player_step_healthy_sum_y`/`player_apply_stat_delta_y` in `Default` |
| C128M-018 | Accepted | 2026-11-27 | Detect, report, and utilize internal 256KB C128 MMU RAM upgrades (4×64KB banks via `$FF00` bits 7–6, `MMU_RAM_BANK2=$BE` / `MMU_RAM_BANK3=$FE`): (1) `c128_detect_256k` (`memory128.s`) runs a non-destructive 2-pass 4-bank isolation probe at `$E000` (unowned in Bank 2 `$E000-$EFFF`, keeping I/O mapped with `MMU_RAM_BANK1=$7E` and saving/restoring Bank 0/1 `$E000` and IRQ state) and sets `c128_ram_256k` (`hal_platform_256k_present`); (2) `legal_sysinfo.s` reports `"256KB (4x64KB Banks)"` vs `"128KB (2x64KB Banks)"` and `title_sysinfo_banked.s` (`#if HAL_PLATFORM_TITLE_SYSINFO_256K_PROBE`) centers `"C128  KERNAL R1  256KB"` on the Title bottom sysinfo line (both disk and `moria8-c128.crt`); (3) on 256KB disk builds (`HAL_PLATFORM_OVERLAY_CACHE_EXTENDED_256K`), boot preload rises to `26` files to cache `OVL_STARTUP` (`$1000`), `OVL_CHEST` (`$2000`), `OVL_HOME` (`$3000`), `OVL_STORAGE` (`$4000`), `LEGALUI` (`$5000`, `10` pages), `128.PLAY` (`$6000`, `33` pages), `128.PERSIST` (`$8100`, `19` pages), and `OVL_MODAL_MISC` (`$9400`, under `C128M-019`) in Bank 2 via fast 29 cyc/B common-RAM page helpers (`mmu_common_xbank_{read,write}_page`) and `mmu_common_bank_{read,write}_ptr1`, eliminating Program Disk swaps across gameplay, `Shift+V`, Disk Setup, Save, Load, and Game Over/Retirement (Title `A` / `? -> L` still prompts for Program Disk when reading uncached `LICENSE`/`SOURCE-OFFER`) | `memory128.s` Bank 2, `BANK2_PERSIST_PAGES`, `BANK2_LEGALUI_PAGES`, & `bank_overlay_cache_mmu` `.assert`s; `test_memory128.s` `test6_256k_probe_and_banks`; `c128_256k_cache_smoke` (`-c128fullbanks` blank Drive 8 zero-swap incl. Load & Game Over); `test_cartridge.py` `run_256k_cartridge_check`; `make test128-fast-smoke`, `make test128` | C128 128KB-only cold status for `OVL_STARTUP`, `OVL_MODAL_MISC`, `OVL_CHEST`, `OVL_HOME`, `OVL_STORAGE`, `LEGALUI`, `128.PLAY`/`128.PERSIST` on 256KB systems |
| C128M-019 | Accepted | 2026-11-27 | Relocate `starting_kit_cold.s` into `StartupOverlay` (`128.start`), `ui_inventory.s` into `HelpOverlay` (`ovl.help`), and `ui_wizard.s` + `ui_equipment.s` into `ModalMiscOverlay` (`ovl.modal`), retiring the Bank 1 modal cache (`C128_OVERLAY_MODAL_CACHE_PAGES = 0`, `$9800-$9cff` reserved) so `ovl.modal` loads on demand from disk or cartridge into Bank 0 `$e000-$efff` on 128KB systems while Bank 2 caches `ovl.modal` (`$9400-$a3ff`, `16` pages) on 256KB disk systems | `memory128.s`, `overlay.s`, `main.s`, `io_contracts.s`; `check_overlay_calls.py`, `check_c128_payloads.py`, `report_memory_budgets.py`; `make test128-fast-smoke`, `make test128` | `C128M-004` modal Bank 1 cache slot |
| C128M-020 | Accepted | 2026-11-27 | Relocate `title_screen.s` (`title_load_and_draw`) and `load_resume_reset_cold.s` (`load_resume_reset`) from `HelpOverlay` (`ovl.help`) into `C128ResidentPersist` (`128.persist`, `$af00-$c088+`), freeing `ovl.help` capacity while preserving `128.play`/`128.persist` mutual exclusion at `$af00` via `c128_modal_require_persist` / `c128_modal_require_play` | `main.s` persist/overlay `.assert`s; `io_contracts.s` (`C128AuditBelowIo`); `check_c128_payloads.py --both`; `make test128-fast-smoke`, `make test128` | `ovl.help` placement of `title_screen.s` / `load_resume_reset_cold.s` |
| C128M-021 | Accepted | 2026-11-28 | Expand `MAX_MONSTERS = 48` on C128 (`monster_table` `384 -> 576 B`, `monster_offset_lo/hi` `64 -> 96 B` in `Default`, Save V3 `$23` `17,356 B` stream); relocate `recall_view_body` (`game_loop_helpers.s`) and `catalog_recall_match_and_fill` (`monster_catalog.s`, `368 B`) into `ModalMiscOverlay` (`ovl.modal`) | `main.s` `program_end <= $AF00` & `ovl_modal_misc_end <= $F000` `.assert`s; `check_overlay_calls.py --check-sym`; `check128-payloads`; `test_monster128.s` | `C128M-012` placement of `recall_view_body` in `ovl.ui` |
| C128M-022 | Accepted | 2026-11-29 | Auto-detect 64 KB VDC (`vdc_detect_64k`, `Reg 28 bit 4` preserved after `JDLCHR`) + full disk-asset caching in VDC `$4000-$f3ff` (`ITEM.CAT` contiguous at `$4000+` via linear `vdc_item_cat_map_addr`; `OVL_STARTUP`/`CHEST`/`HOME`/`STORAGE`/`MODAL_MISC`, `LEGALUI`, `128.play`, and `128.persist` mapped `1:1` at `Bank 2 + $5000` when 256 KB Bank 2 cache is absent, prioritizing Bank 2 on 256 KB systems and bypassing `disk_prompt_game` swaps cleanly); plus `P10` resident Bank 0 `112 B` Huffman decode tree mirror (`c128_huff_tree_mirror` = `huff_tree_left` + `huff_tree_right`) bypassing Bank 1 MMU switches strictly for corpus decodes while preserving Bank 1 `128.cnm` `catn_tree_*` reads, reclaiming Bank 0 `Default` headroom via `PLAYER_CHARGEN_EXTERNAL` (`StartupOverlay`), `UI_CHAR_BG_EXTERNAL` (`UiOverlay`), `HELP_TITLE_EXTERNAL`, `title_clear_full_screen` -> `128.fdisk`, and `eff_find_doors_ovl` -> `HelpOverlay` | `memory128.s` `VDC_64K_*` `.assert`s; `main.s` P10/resident `.assert`s; `check128-payloads`, `check-hal-boundaries`, `check_overlay_calls.py`; `item_desc128`, `memory128`, `c128_vdc16k_smoke`, `c128_vdc64k_smoke`, `c128_256k_cache_smoke`, `test128-fast-smoke`, `test128-legal`, `test128-cartridge` | `C128M-012`/`015` `Default` placement of `eff_find_doors` and 16 KB-only VDC disk caching |
| C128M-023 | Accepted | 2026-11-29 | Enable `#define PLATFORM_GET_INFRA_RANGE_INLINE` in `platforms/commodore/c128/config128.s` so C128 compiles the shared `player_get_infra_range` (`31 B`, adding the `+2` `PFLAG2_INFRA` equipment bonus from `core/6502/dungeon_los.s`) inside `C128ResidentPlay` (`128.play`, `61 B` free `< $D000`; callers `monster_update_visibility_one` / `turn` / `run` / `detect` all execute while `128.play` is mapped), removing C128's obsolete `Default` copy and relocating/inlining test-only `C128_CACHE_TEST_SKIP_*` validation (`55 B`) from `C128ResidentPlay` into `Default` so `overlay_partial_failure_smoke` keeps `< $AF00` / `< $D000` headroom | `main.s` `player_get_infra_range` & `c128_resident_play_end <= $D000` `.assert`s; `check128-payloads`; `c128_symbol_placement`, `title_art_smoke`, `overlay_partial_failure_smoke`, `dungeon128`, `monster128`, `hot_path_zero_disk_smoke` | C128-only `Default` `player_get_infra_range` without `PFLAG2_INFRA` |

## Magic Desk 128 Cartridge (`moria8-c128.crt`)

`platforms/commodore/c128/cartridge_contract.s` (`CART_OVERLAY_COUNT = 12`,
`CART_ASSET_COUNT = 30`, directory at Bank 0 `$8100-$81FF`) defines the
External Function ROM build (`-define C128_CARTRIDGE`):

| Address / Span | Name | Behavior |
| --- | --- | --- |
| `$8000-$BFFF` | `CART_ROM_WINDOW_BASE`..`END` | 16 KB active External Function ROM bank (`0..15`) when `MMU_CR` (`$FF00`) sets bits `3:2 = %10` |
| `$DE00` | `CART_REG_BANK` | Selects 16 KB External Function ROM bank `0..15` (`bit 7 = 0`) while I/O is visible |
| `$FF00 = $3A` | `MMU_EXT_ROM_IO` | Bank 0 RAM (`$0000-$7FFF`, `$C000-$CFFF`, `$E000-$FFFF`), External Function ROM (`$8000-$BFFF`), I/O (`$D000-$DFFF`) |
| `$D506 = $05` | Bottom-common config | 4 KB bottom common (`$0000-$0FFF`), top common OFF (`$F000-$FFFF` tracks `MMU_CR` RAM bank) |
| `$D506 = $0D` | Runtime common config | 4 KB bottom common (`$0000-$0FFF`) + 4 KB top common (`$F000-$FFFF`, Bank 0 runtime + vectors) |
| `$8000-$8009` | Bank 0 Autostart Header | `jmp cold_start` (`$8000`), `jmp cold_start` (`$8003`), `.byte $01` (`$8006`), `"CBM"` (`$8007-$8009`) |

- **Cold boot (`cartridge_boot.s`):** Copies `boot_copier` to `$1800`, runs C128
  `IOINIT`/`RAMTAS`/`RESTOR`/`CINT` in Bank 15 (`$FF00 = $00`) so KERNAL
  vectors are valid before IEC I/O, streams `moria128.prg` under `$D506 = $05` /
  `$FF00 = $3A`, restores `$FF00 = $0E` / `$01 = $36`, and enters `$1C0E`.
- **Bottom-common bounce (`memory128.s`):** `mmu_common_cart_copy_chunk` runs at
  `$0FB0-$0FF8` (`73 B`, `MMU_COMMON_CART_BASE = $0FB0`,
  `mmu_common_cart_copy_end = $0FF9 <= $1000`) with a 32-byte bounce buffer appended
  to `mmu_common_helpers_blob`. Under `sei`, `CART_DEST_BANK1_TOP_OFF` (`$02`)
  briefly drops top common (`$D506 = $05`, `$FF00 = $7E`) after `128.hvec.prg`
  installs `mmu_common_nmi` at `$FFFA-$FFFB` before copying `128.huff.prg`, then
  restores `$D506 = $0D`, caller `$FF00`, and `P`.
- **Legal modal (`LEGALUI`):** Uncached modal loaded on Title `A` / Help `L`
  into Bank 0 `$E000-$EFFF`; see [LEGAL_VIEWER.md](LEGAL_VIEWER.md).
