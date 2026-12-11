# Commodore VIC-20 (`UltiMem 8 MB`) Memory Contract

Placement, `UltiMem` Flash/SRAM banking, VIC-I (`6560`/`6561`) internal video
RAM ownership, and KERNAL/IEC/Flash hardware-safety source of truth for the
Commodore VIC-20 port (`platforms/commodore/vic20/`). Enforced at assembly time
by Kick Assembler `.assert` guards in `platforms/commodore/vic20/memory.s` and
`platforms/commodore/vic20/main.s`, and at build time by
`platforms/commodore/vic20/check_memory_contract.py`.

---

## 1. Machine Baseline & `UltiMem` (`cartconv -t um`) Banking Model

The VIC-20 port targets a stock unexpanded **Commodore VIC-20** (`MOS 6502` @
`1.0227 MHz` NTSC / `1.1084 MHz` PAL, `6560`/`6561` VIC-I video/audio chip, Dual
`6522` VIAs at `$9110-$912F`, and standard Commodore KERNAL/IEC serial bus)
equipped with an **`UltiMem 8 MB` (`cartconv -t um`, `xvic -cartcrt`)**
cartridge (`8 MB` / `1,024 × 8 KB` banks Flash + `1 MB` SRAM):

1. **UltiMem Register Map (`$9FF0-$9FFF`, I/O3 Top):**
   * `$9FF0` (`ULTIMEM_CTRL`): LED / switches / soft reset / bit 7 hide registers (bit 7 stays `0`).
   * `$9FF1` (`ULTIMEM_CFG1`): 2-bit modes (`00`=unmapped, `01`=Flash ROM, `10`=R/O SRAM, `11`=R/W SRAM) for `RAM123` (`bits 1:0`), `IO2` (`bits 3:2`), and `IO3` (`bits 5:4`). Always set to `$03` (`RAM123` = R/W SRAM; `IO2`/`IO3` unmapped so `$9FF0-$9FFF` stays visible).
   * `$9FF2` (`ULTIMEM_CFG2`): 2-bit modes for `BLK1` (`1:0`), `BLK2` (`3:2`), `BLK3` (`5:4`), `BLK5` (`7:6`).
     * Normal ROM-in-BLK5 mode: `$7F` (`%01_11_11_11` — `BLK1..3` = R/W SRAM, `BLK5` = Flash ROM).
     * SRAM-in-BLK5 mode: `$FF` (`%11_11_11_11` — `BLK1..3` + `BLK5` = R/W SRAM).
   * `$9FF4/$9FF5` (`RAM_BANK` lo/hi): `0` (SRAM Bank 0 permanently mapped at `RAM123` `$0400-$0FFF`).
   * `$9FF8/$9FF9` (`BLK1_BANK` lo/hi): `1` (SRAM Bank 1 permanently mapped at `BLK1` `$2000-$3FFF`).
   * `$9FFA/$9FFB` (`BLK2_BANK` lo/hi): `2` (SRAM Bank 2 permanently mapped at `BLK2` `$4000-$5FFF`).
   * `$9FFC/$9FFD` (`BLK3_BANK` lo/hi): active `8 KB` bank in `BLK3` (`$6000-$7FFF`: SRAM Bank `3` `VicBlk3Main` default, swapped to SRAM Bank `4` `VicBlk3Monster` or Bank `18` `VicBlk3Aux`).
   * `$9FFE/$9FFF` (`BLK5_BANK` lo/hi): active `8 KB` bank in `BLK5` (`$A000-$BFFF`, `hi = 0` for Flash Banks `0..63` and SRAM Banks `0..127`).

2. **Permanently Mapped `27 KB` Cartridge SRAM + `5 KB` Internal RAM (`32 KB` Fixed Working Space):**
   * **`RAM123` (`$0400-$0FFF`, `3,072` B, SRAM Bank `0`):**
     * `$0400-$04FF` (`256` B): `FLOOR_ITEM_BASE` (42 active floor items).
     * `$0500-$05FF` (`256` B): `CREATURE_BASE` (`$0500-$05FF`, shared transient scratch for `DUNGEON_GEN_DOOR_SCAN_BASE` `$0500-$057F`, `PLATFORM_HD_DECODE_BUF_BASE` `$0580-$05BF`, `PLATFORM_COMBAT_MSG_BUF_BASE` `$05C0-$05E9`, `PLATFORM_NF_DIGIT_BUF_BASE` `$05EA-$05F1`, `PLATFORM_MD_QUEUE_BASE` `$05F2-$05FF`).
     * `$0600-$09BF` (`960` B): **`vic_char_shadow` (`40×24 = 960` B C64 screen codes; `SCREEN_RAM = $0600`, inspected by `xvic` harness & `playtest`)**.
     * `$09C0-$0AFF`: spare `320` B before `VicLowTramp` (no `COLOR_RAM` shadow needed in pure monochrome mode).
     * `$0B00-$0EFF` (`1,024` B): **`VicLowTramp`** (`$0B00-$0E2F` used) — RAM-resident `BLK3`/`BLK5` bank switchers, `vic_call_*` banked trampolines, unbanked `vic_nmi_rti` (`$0318/$0319`), direct `4×8` font-bank blitter core, HAL banking state (`vic_blk3_bank`, `vic_blk5_cfg`, `vic_blk5_bank`, `vic_save_backend`, `vic_is_pal`, `vic_flash_ready`).
     * `$0F00-$0FFF` (`256` B): `vic_bounce_buf` (shared 256-byte page buffer for Flash/IEC/cross-bank copies and renderer dirty-pair staging).
   * **`BLK1 + BLK2` (`$2000-$5FFF`, `16,384` B = `16 KB`, SRAM Banks `1..2` Permanently Mapped):**
     * `$2000-$23FF` (`1,024` B): `PLATFORM_TIER_NAME_POOL_BASE` (`32 × 32` B active catalog species names).
     * `$2400-$5FFF` (`15,360` B = `15 KB`): **`VicResident` (`Default` segment, `moria8.res.prg` `$2400-$5DB3`)** — always-resident core, mutable game tables (`player_data`, `inv_*`, `equip_*`, `monster_table`, `traps`, `doors`, `id_known`, `flavour`), screen/input/sound/storage HAL wrappers, and generated trampolines (`build/trampolines/vic20_trampolines.inc`).
   * **`BLK3` (`$6000-$7FFF`, `8,192` B = `8 KB` Banked Window across SRAM Banks `3`, `4`, `18`):**
     * **SRAM Bank `3` (`VIC_BANK_BLK3_MAIN`, default):** `VicBlk3Main` (`$6000-$7A5B`) — resident gameplay logic (`game_loop.s`, `combat.s`, combat message/bonus helpers, `dungeon_features.s`, `look.s`, `chest_summons.s`, bitmap blit/char/string helpers, `recall_clear_all`).
     * **SRAM Bank `4` (`VIC_BANK_BLK3_MON`):** `VicBlk3Monster` (`$6000-$7798`) — monster-turn (`monster_ai.s`, `monster_magic.s`, `monster_attack.s`) + pure monochrome viewport/local renderer (`dungeon_render.s`) with batched BLK5 Bank 20 map copy and Flash Bank 0 unrolled scanline-major bitmap blits.
     * **SRAM Bank `18` (`VIC_BANK_BLK3_AUX`):** `VicBlk3Aux` (`$6000-$7EF4`) — shared cold engine bank (`item_catalog.s`, `monster_catalog.s` incl. `catalog_recall_match_and_fill` and `catalog_fetch_ext`, `player.s`, `dungeon_los.s`, `recall.s`, `item_desc_banked.s`, Flash JEDEC/`ITEM.CAT`/Recall R/W/IEC helpers).
   * **Internal VIC-20 Video RAM (`$1000-$1FFF`, `4 KB`) & Color RAM (`$9400-$94EF`):**
     Dedicated exclusively to the VIC-I (`6560`/`6561`) **`160×192` bitmap** (`$1000-$10EF` `20×12` Screen Matrix fixed to indices `16..255`, `$10F0-$10FF` 16 B guard gap, and `$1100-$1FFF` `3,840` B `8×16` bitmap cells; during dungeon generation, `$1100-$14FF` transiently serves as `DUNGEON_GEN_SCAN_SCRATCH_BASE` before the full viewport redraw).

3. **`BLK5` (`$A000-$BFFF`, `8 KB`) UltiMem `8 MB` Flash Bank Map & `1 MB` SRAM Shadow Execution:**
   * **Sectors `0..2` (`Banks 0..23` = `192 KB` Game Flash ROM):**
     * **Bank `0` (`VIC_BANK_BOOT`):** `'A0CBM'` autostart header (`$A000-$A008`), cold-boot copier (`$A009-$A0E7`), scanline-major `font_4x8_left` (`1 KB` at `$A800`, `row * 128 + ch`), `font_4x8_right` (`1 KB` at `$AC00`), `TITLE` (`631 B` at `$B000`), `LICENSE` (`$B400`), `SOURCE-OFFER` (`$B600`), and boot copy descriptor table (`$B900`, `5` descriptors).
     * **Banks `1..3`:** Cold-boot payload for `VicLowTramp` (`$0B00-$0E2F`), `VicResident` (`$2400-$5DB3`), and `VicBlk3Main` (`$6000-$7A5B`), copied to SRAM Banks `0..3` once at cold boot (`22,336/24,576 B`).
     * **Bank `4` (`VIC_BANK_BLK3_MON`):** `VicBlk3Monster` (`$6000-$7798`) — preloaded into **SRAM Bank `4`** at cold boot; swapped into `BLK3` during monster AI/attacks and viewport/local rendering (`dungeon_render.s`).
     * **Bank `5` (`VIC_BANK_RUNTIME`):** `VicRuntime` (`$A000-$B43B`) — preloaded into **SRAM Bank `5`** at cold boot; active `BLK5` bank for `OVL_NONE` (`ui_status.s`, `vic_viewport_update_rt`, `player_run.s`, `input.s`, `turn.s`, etc.).
     * **Banks `6..15` (`10 × 8 KB`):** Overlays 1..10 (`6`: `ovl.start`..`15`: `ovl.chest`), each mapped at `$A000-$BFFF`.
     * **Bank `16` (`8 KB`):** Co-resident split overlays `HomeOverlay` (`ovl.home` at `$A000-$AF13`) and `TitleOverlay` (`ovl.title` at `$B000-$BE74`).
     * **Bank `17` (`8 KB`):** `StorageOverlay` (`ovl.storage` at `$A000-$AF27`). On first access, banks `6..17` and `LEGALUI` (`19` `$A000-$A7E2`) copy once from Flash -> SRAM via `vic_bounce_buf` (`$0F00-$0FFF`) and execute from R/W SRAM (`$9FF2 = $FF`).
     * **Bank `18` (`VIC_BANK_BLK3_AUX`):** `VicBlk3Aux` (`$6000-$7EF4`) — preloaded into **SRAM Bank `18`** at cold boot; shared cold engine bank (`item_catalog.s`, `monster_catalog.s`, `player.s`, `dungeon_los.s`, `recall.s`, `item_desc_banked.s`, Flash JEDEC/`ITEM.CAT`/Recall R/W/IEC helpers).
     * **Bank `19` (`VIC_BANK_LEGAL_EXT`):** `LEGALUI` (`$A000-$A7E2`, cached to **SRAM Bank `19`** on demand) + `MONSTER.EXT` (`2,232 B` at `$B000-$B8B7`, read directly from Flash Bank `19`).
     * **Bank `20` (`VIC_BANK_AUXDATA`):** `MAP_BASE` (`$A000-$AEFF`, `80×48 = 3,840 B` live dungeon map) + `VicAuxData` (`$AF00-$BF98`, incl. `msg_history`, preloaded from Flash Bank `20` to **SRAM Bank `20`** at cold boot).
     * **Bank `21` (`VIC_BANK_HUFFDATA`):** `VicHuffData` (Huffman tree + compressed string corpus + monster catalog Huffman names, preloaded to **SRAM Bank `21`** at cold boot).
     * **Bank `22` (`VIC_BANK_CATALOG`):** `MONSTER.CAT` (`5,976 B`, read directly from Flash Bank `22`).
     * **Bank `23` (`VIC_BANK_ITEM_CAT`):** `ITEM.CAT` (`7,478 B` `'ITM2'`, read directly from Flash Bank `23`).
   * **Sectors `3..7` (`Banks 24..63` = `320 KB` — Five Independent `64 KB` Writable Flash Persistence Sectors):**
     * **Sector `3` (`Bank 24`, offset `$30000`):** `Cart Save Slot 0` (`8 B` magic `"M8VCS0\x01\x00"` + `2 B` LE length + `7,858 B` Save V3 stream = `7,868 B`).
     * **Sector `4` (`Bank 32`, offset `$40000`):** `Cart Save Slot 1` (`"M8VCS1\x01\x00"`).
     * **Sector `5` (`Bank 40`, offset `$50000`):** `Cart Save Slot 2` (`"M8VCS2\x01\x00"`).
     * **Sector `6` (`Bank 48`, offset `$60000`):** `Cart Save Slot 3` (`"M8VCS3\x01\x00"`).
     * **Sector `7` (`Bank 56`, offset `$70000`):** `VC.HALL.FAME` (`8 B` magic `"M8VHOF\x01\x00"` + `2 B` LE length + `4..234 B` hiscore table).
     * Each slot/hiscore occupies its own `64 KB` Flash sector on `S29GL064N` (`$01/$7E`, `8 MB`, `$AAAA/$A555` unlock) or `AM29F040` (`$01/$A4`, `512 KB`, `$A555/$A2AA` unlock) in `64 KB` uniform sectors (Banks `24/32/40/48/56`, with Banks `64..1023` unused virgin `$FF`), so erasing a slot never disturbs any other slot, `VC.HALL.FAME`, or game ROM (`Banks 0..23`). If Flash JEDEC probe fails or Flash is write-protected (`vic_flash_ready == 0`), Flash writes report `DOS 26` and `Disk Setup` / `System Info` direct the player to `IEC` floppy fallback.

4. **`BLK5` (`$A000-$BFFF`) UltiMem SRAM Banks (`VIC_SRAM_*`, `1 MB` R/W Working RAM):**
   * **SRAM Banks `0..3`:** Permanently mapped at `RAM123` and `BLK1..3`.
   * **SRAM Banks `4..21`:** 1:1 R/W SRAM shadow banks mirroring Flash Banks `4..21` (`VicBlk3Monster` `4`, `VicRuntime` `5`, Overlays `6..17`, `VicBlk3Aux` `18`, `LEGALUI` `19`, `VicAuxData` `20`, `VicHuffData` `21`).
   * **SRAM Bank `24` (`VIC_SRAM_RECALL`):** Writable `recall[279]` (`1,116 B` at `$A000-$A45B`).
   * **SRAM Bank `25` (`VIC_SRAM_SAVEBUF`):** `8 KB` staging buffer (`$A000-$BFFF`) for assembling/verifying a `7,858 B` Save V3 stream prior to Flash sector programming or after loading from Flash.

5. **Dual Persistence Engine (UltiMem Flash + Optional IEC `1541` `.d64`):**
   * **Default Diskless Mode (`vic_save_backend = 0`):** 4 instant on-cartridge Flash save slots (`Cart Slot 0..3`) and `VC.HALL.FAME` in Flash Sectors `3..7` (persisted via `-umwriteback` in `xvic` or on real UltiMem hardware).
   * **Optional IEC Floppy Mode (`Devices 8–11`, `.d64` Save Disk):** Selected via Disk Setup (`D`), supporting 4 `.d64` save slots (`THE.GAME`..`THE.GAME4`) and `VC.HALL.FAME` via Commodore KERNAL IEC with zero program-disk swaps.

---

## 2. Critical Hardware Invariants

1. **VIC-I (`6560`/`6561`) Internal Bus Restriction, `$9002` Bit 7 = 0, & Pure Monochrome Display:**
   * The VIC-I 14-bit address bus cannot access expansion Cartridge RAM (`$0400-$0FFF` or `$2000-$7FFF`).
   * The active bitmap lives strictly in internal RAM at **`$1000-$1FFF`** with `$9005 = $CC`, **`$9002 = $14` (bit 7 MUST be `0` so Screen Matrix stays at `$1000` and Color RAM stays at `$9400`)**, and `$9003 = $19` (`12` double-height `8×16` rows), with NTSC (`$9000 = 7, $9001 = 20`) vs. PAL (`$9000 = 14, $9001 = 32`) auto-detected at boot.
   * **Pure Monochrome White on Black (`$9400-$94EF = $01`):** Hardware Color RAM (`20×12` nibbles) is initialized once to White (`$01`) on Black (`$900F = $08`) in `vic_screen_init_rt`, eliminating `2×2` cell attribute bleed. To preserve dark vs. lit visibility contrast in monochrome, remembered unlit floor (`.`) outside light radius renders as space (`' '`) while lit floor renders as `.` and remembered walls/features remain visible (`'#'`, doors, stairs).
   * **Text/Viewport Rows (`40×24`):**
     * **Rows `0–1`:** 2-Row Top Message Bar (`40×2`).
     * **Rows `2–19`:** **`38×18` Dungeon / Town Viewport**.
     * **Rows `20–23`:** Input / Status Flags (`Row 20`) + 3-Row `40`-Column Bottom HUD (`Rows 21–23`).

2. **Unbanked `BLK3`/`BLK5` Register Discipline & Safe Execution Windows:**
   * Writing `$9FF2`, `$9FFC/$9FFD`, or `$9FFE/$9FFF` immediately replaces `$6000-$7FFF` (`BLK3`) or `$A000-$BFFF` (`BLK5`).
   * Therefore, **no routine executing inside `$6000-$7FFF` may write `$9FFC/$9FFD`, and no routine executing inside `$A000-$BFFF` may write `$9FF2` or `$9FFE/$9FFF`**. All direct writes to `$9FF2`/`$9FFC-$9FFF` execute strictly from unbanked RAM (`VicLowTramp` `$0B00-$0EFF` or `VicResident` `$2400-$5FFF`) under `PHP : SEI ... PLP`, saving and restoring `vic_blk3_bank`, `vic_blk5_cfg`, and `vic_blk5_bank` across nested calls. Flash JEDEC erase/program drivers (`vic_flash_*_body` in `VicBlk3Aux` Bank 18) execute safely out of `BLK3` (`$6000-$7FFF`) while switching `BLK5` via unbanked `vic_set_flash_bank`/`vic_restore_blk5_xy` in `VicLowTramp` under `SEI` (with NMI `$0318/$0319` vectored to unbanked `vic_nmi_rti`).

3. **Read-Only Flash Assets vs. R/W SRAM Shadow Execution:**
   * Flash-only read-only assets (`Bank 0` fonts/`TITLE`/`LICENSE`/`SOURCE-OFFER`, `Bank 19` `$B000+` `MONSTER.EXT`, `Bank 22` `MONSTER.CAT`, `Bank 23` `ITEM.CAT`) MUST contain zero mutable variables.
   * Code/data banks `4..19` (`$A000-$AFFF` for Bank 19) and `20..21` execute out of their 1:1 UltiMem SRAM shadow banks (`$9FF2 = $FF`), allowing inline `core/6502/` and `platforms/commodore/common/` mutable state to work cleanly without relocation hacks.

4. **VIC-I `$900E` Upper Nibble Preservation & Zero-Page (`$02-$8F`) Discipline:**
   * `sound.s` updates volume bits `0..3` of `$900E` via read-modify-write so bits `4..7` (VIC-I auxiliary color) remain intact.
   * Moria8 owns zero-page **`$02-$8F`**; KERNAL/IEC zero-page **`$90-$FF`** remains reserved. `$0200-$0255` holds Moria8 transient monster/cat scratch, `$0340-$03CD` is unused cassette buffer, and `$03CE-$03F5` holds `PLATFORM_CREATURE_NAME_BUF_BASE` + `VIC_CAT_EXT_RECORD_BASE`; `$0277-$0291` (`KEYD`/`SHFLAG` lock) and `$0314-$0333` (`$0318/$0319` NMI -> `vic_nmi_rti`) are preserved for KERNAL.

5. **Flash Protocol Verification Record (Verified in `xvic`):**
   * Verified in headless `xvic -cartcrt ... -umwriteback` (`$9FF3 = $11` retail 8 MB UltiMem; also auto-detects `$9FF3 = $12` 512 KB `AM29F040`):
     * **JEDEC Flash IDs (runtime auto-detected into `vic_flash_ready`):**
       * `vic_flash_ready = 2`: **`S29GL064N`** (`$01, $7E` at `$A000 / $A002`, `8 MB`, `128 × 64 KB` uniform sectors, unlock `$AAAA / $A555` in Bank `0`).
       * `vic_flash_ready = 1`: **`AM29F040`** (`$01, $A4` at `$A000 / $A001`, `512 KB`, `8 × 64 KB` uniform sectors, unlock `$A555 / $A2AA` in Bank `0`).
     * **Unlock / Erase / Program Sequence (`vic_flash_unlock_cmd`):** `2`-cycle unlock + command byte at `$AAAA` (`S29GL064N`) or `$A555` (`AM29F040`): Autoselect `$90` (`$F0` reset), Sector Erase `$80` + 2-cycle unlock + `$30 -> $A000` (target sector bank), Byte Program `$A0` + data -> target bank offset, polling `DQ6` (`bit 6`) toggle with `DQ5` (`bit 5`) guard until two consecutive reads match.
     * **Persistence:** `-umwriteback` persists all Flash sector erases and byte writes back into the attached `.crt` file on clean `xvic` exit across cold restarts.

---

## 3. Complete `6502` CPU & `UltiMem` Memory Map (`$0000-$FFFF`)

| Address Range | Size | Hardware Region | Moria8 Ownership & Notes |
| --- | ---: | --- | --- |
| `$0000-$008F` | 144 B | **Internal Zero Page (Moria8)** | Hot core & HAL zero-page pointers/temps (`$02-$8F`) |
| `$0090-$00FF` | 112 B | **Internal Zero Page (KERNAL)** | Reserved for VIC-20 KERNAL, VIA IRQ, keyboard (`$C6`), IEC bus (`$90`, `$BA`) |
| `$0100-$01FF` | 256 B | **Internal 6502 Stack** | CPU call stack |
| `$0200-$033F` | 320 B | **Internal KERNAL Work Area** | `$0200-$0255` Moria8 scratch; `$0277-$0291` `KEYD`/charset lock; `$0314-$0333` vectors (`$0318/$0319` -> `vic_nmi_rti`) |
| `$0340-$03FF` | 192 B | **Internal Cassette Buffer** | `$0340-$03CD` unused cassette buffer + `$03CE-$03F5` creature name / ext catalog scratch |
| `$0400-$04FF` | 256 B | **UltiMem SRAM (`RAM123`, Bank 0)** | `FLOOR_ITEM_BASE` (`256` B, 42 floor items) |
| `$0500-$05FF` | 256 B | **UltiMem SRAM (`RAM123`, Bank 0)** | `CREATURE_BASE` + `DUNGEON_GEN_DOOR_SCAN_BASE` (`$0500-$057F`) + decode/UI scratch (`$0580-$05FF`) |
| `$0600-$09BF` | 960 B | **UltiMem SRAM (`RAM123`, Bank 0)** | **`vic_char_shadow` (`40×24 = 960` B C64 screen codes; `SCREEN_RAM = $0600`)** |
| `$09C0-$0AFF` | 320 B | **UltiMem SRAM (`RAM123`, Bank 0)** | Spare gap before `VicLowTramp` |
| `$0B00-$0EFF` | 1,024 B | **UltiMem SRAM (`RAM123`, Bank 0)** | `VicLowTramp` (`$0B00-$0E2F`): `BLK3`/`BLK5` bank switchers, `vic_call_*` trampolines, `vic_nmi_rti`, direct `4×8` blitter core, HAL state |
| `$0F00-$0FFF` | 256 B | **UltiMem SRAM (`RAM123`, Bank 0)** | `vic_bounce_buf` (256-byte page buffer + renderer row tile/priority/dirty staging) |
| `$1000-$10EF` | 240 B | **Internal Video RAM (`Matrix`)** | `20×12` VIC-I Screen Matrix (`$9005=$CC`, `$9002=$14`), fixed to `$10..$FF` |
| `$10F0-$10FF` | 16 B | **Internal Video RAM (`Gap`)** | Index 15 guard gap |
| `$1100-$1FFF` | 3,840 B | **Internal Video RAM (`Bitmap`)** | `240 × 16` B `8×16` cells = `160×192` bitmap (`40×24` `4×8` text; `$1100-$14FF` transient `GEN_SCAN_SCRATCH`) |
| `$2000-$23FF` | 1,024 B | **UltiMem SRAM (`BLK1`, Bank 1)** | `PLATFORM_TIER_NAME_POOL_BASE` (`32 × 32` B active catalog species names) |
| `$2400-$5FFF` | 15,360 B | **UltiMem SRAM (`BLK1..2`, Banks 1–2)** | **`VicResident` (`Default` segment, `$2400-$5DB3` — permanently mapped)** |
| `$6000-$7FFF` | 8,192 B | **UltiMem SRAM (`BLK3` Banked)** | **Bank `3`**: `VicBlk3Main` (`$6000-$7A5B`); **Bank `4`**: `VicBlk3Monster` (`$6000-$7798`); **Bank `18`**: `VicBlk3Aux` (`$6000-$7EF4`) |
| `$8000-$8FFF` | 4 KB | **Internal Character ROM** | Unused after boot |
| `$9000-$93FF` | 1 KB | **VIC-I (`$9000-$900F`) & VIAs (`$9110-$912F`)** | Video, 4-voice sound, keyboard, IEC serial bus |
| `$9400-$97FF` | 1 KB | **Internal Color RAM** | `$9400-$94EF` (`240` nibbles): fixed to monochrome White (`$01`) on Black |
| `$9800-$9FFF` | 2 KB | **UltiMem I/O (`$9FF0-$9FFF`)** | UltiMem control, config, and bank registers |
| `$A000-$BFFF` | 8 KB | **`BLK5` Banked Flash / SRAM** | Flash Banks `0..23` (Game ROM), Flash Sectors `3..7` (Save Slots `0..3` + `VC.HALL.FAME`, Banks `64..1023` virgin `$FF`), SRAM Banks `5..21` (`VicRuntime` `5`, Overlays `6..17`, `LEGALUI` `19`, `MAP_BASE` `$A000-$AEFF` + `VicAuxData` `$AF00-$BF98` in `20`, `VicHuffData` `21`), SRAM Bank `24` (`VIC_SRAM_RECALL`), SRAM Bank `25` (`VIC_SRAM_SAVEBUF`) |
| `$C000-$DFFF` | 8 KB | **Internal BASIC ROM** | Unused after boot |
| `$E000-$FFFF` | 8 KB | **Internal KERNAL ROM** | Standard Commodore KERNAL (`GETIN`, `SCNKEY`, IEC serial bus, vectors) |

---

## 4. Verification Checklist (`docs/VIC20_MEMORY_CONTRACT.md`)

| # | Contract Row | Verification Method |
| --- | --- | --- |
| 1 | `RAM123` (`$0400-$0FFF`), `VicResident` (`$2400-$5DB3`), `VicBlk3*` (Banks 3/4/18), `VicRuntime` (Bank 5 `$A000-$B43B`), 13 Overlays (Banks 6..17 incl. split Bank 16 `Home`+`Title`), `LEGALUI`/`MONSTER.EXT` (Bank 19), and data banks (`20..23`, incl. `MAP_BASE` `$A000-$AEFF` in Bank 20) fit within bounds with zero overlap, and Flash-only banks (`0`, `19` `$B000+`, `22`, `23`) contain zero mutable variables | Kick Assembler `.assert` guards + `platforms/commodore/vic20/check_memory_contract.py` |
| 2 | `$1000-$10EF` (`240` B Matrix) and `$1100-$1FFF` (`3,840` B `160×192` bitmap) have zero overlap under `$9005=$CC`, `$9002=$14` (bit 7=0), `$9003=$19`, and `$9400-$94EF` stays fixed at monochrome White (`$01`) on Black | Static checks + `boot_title_ntsc` / `boot_title_pal` / `monochrome_display` in `xvic` |
| 3 | `vic_char_shadow` (`$0600-$09BF`, `960` B) stays fixed in `RAM123`, `screen.s` clamps `row < 24`, `sound.s` preserves `$900E` upper nibble, and zero-page usage stays within `$02-$8F` | `tools/check_zp_usage.py` + `tools/check_6502_lint.py` + `tools/check_hal_boundaries.py` + `make testvic20` |
| 4 | All direct `BLK3`/`BLK5` register writes execute strictly from unbanked RAM under `SEI`, cross-bank isolation holds (`cross-bank-isolation`), Save V3 (`7,858` B, `platform_id = 10`) passes both Flash (`Sectors 3..7` via `-umwriteback`) and IEC `.d64` round-trips + fault recovery (`DOS 21/26/72`, `vic_cdrs_lost`, IEC HOF), and Rule 7 `LICENSE`/`SOURCE-OFFER` are embedded in `.crt` and `.zip` | `check_memory_contract.py` + `flash_save_load_roundtrip`, `flash_death_hiscore`, `iec_d64_save_load_and_absent_drive`, `iec_fault_recovery_and_hiscore`, `legal_about_and_help` in `harness_smoke.py` + `playtest-tour PORT=vic20` |

---

## 5. Penultimate+3dcr Sibling Variant (`make buildvic20-p3`, `-define VIC20_P3DCR`)

`vic20-p3` targets the **Penultimate+3dcr (`280 KB` banked RAM via `$9806` + built-in SD2IEC)** alongside the default UltiMem `8 MB` `.crt` target (`make buildvic20`), sharing `core/6502/` and swapping only the VIC-20 banking/storage HAL (`platforms/commodore/vic20/memory_bank_p3.s`, `platforms/commodore/vic20/loader_p3.s`, `tools/make_vic20_p3.py`).

### Hardware Invariants (Verified on Physical VIC-20 + Penultimate+3dcr)

1. **All-or-Nothing 35 KB Expansion Switching (`$9806`):** Writing `0..7` to `$9806` swaps all five expansion windows together (`$0400-$0FFF` + `$2000-$7FFF` + `$A000-$BFFF` = `8 × 35 KB = 280 KB`). Bank `0` stays active during normal execution.
2. **`14–18`-Cycle Hardware Settle Delay:** Real `+3dcr` hardware takes `~6–11` CPU cycles after `STA $9806` for the new bank to stabilize. Every bank write goes through `p3_set_bank_a` (`14` cycles after `STA $9806` via `ldy #0 : nop : nop : nop : rts`) or `jsr p3_settle_17` (`18` cycles after `STA $9806`) under `SEI` inside unbanked internal RAM.
3. **Unbanked Internal RAM Fixed Stubs (`$0293-$0313`, `$0334-$03CD`, `$03F6-$03FD`), `$0100-$017F` SEI Staging, & Boot Handoff (`$03FE`):** Internal VIC-20 RAM (`$0000-$03FF`, `$1000-$1FFF`) stays fixed across `$9806` writes. `loader_p3.s` unpacks `P3FixedA` (`154` B, `$0334-$03CD`, `< $03CE`: `p3_nmi_rti`, `p3_read_byte`, `p3_write_byte`, `p3_read_n_to_stack`, `128 B/chunk` `p3_copy_pages_fast`) and `P3FixedB` (`108` B, `$0293-$02FE`, `< $0314`: `p3_set_bank_a`, `p3_settle_17`, `p3_call_bank_a` direct-bank trampoline, `p3_blit_span_direct`, `p3_fast_map_rd_p0`, `p3_fast_map_wr_p0`) directly into internal RAM at boot, using `$0100-$017F` (`128` B lower stack) strictly under `SEI` (`min_sp = $C7 >= $88` verified end-to-end) and `$03F6-$03FD` (`p3_src_bank`, `p3_dst_bank`, `p3_cp_src_hi`, `p3_cp_dst_hi`, `p3_arg0..3`) while keeping `$0277-$0292` (`KEYD`/`SHFLAG`/`AUTODN`), `$0314-$0333` (vectors), and `$03CE-$03F5` (creature-name/ext scratch) intact. `loader_p3.s` saves the boot IEC device (`8..11`) at `$03FE` before jumping to `$2400`.
4. **SD2IEC Persistence, Hybrid Video Mode, & Low-Latency Banking:**
   * **SD2IEC Auto-Ready (`disk_setup_done = 2`):** `vic_storage_init_body` initializes `save_device`/`disk_prompt_device`/`disk_error_device` directly from `p3_boot_dev` (`$03FE`) with `program_device = 0` and `disk_setup_done = 2`, and both `disk_require_save_media_body` and `disk_setup_vic20.s` probe `save_device` directly without `MORIA8.ID` marker prompts. Disk Setup remains accessible from Title `'D'` for manual device changes (`8..11`).
   * **Hybrid Video Mode (`$9005=$CC` Bitmap Modals <-> `$9005=$C2` Native Color Gameplay & Native Boot/Gen/Save UI):** Title, `GENERATING...` busy screen, Save Slot Menu, Disk Setup, and Town/Dungeon gameplay render in native `24×24` full-color `8×8` character mode (`$9005=$C2` Matrix `$1000` + Char ROM `$8800`, `$9002=$18`, `$9003=$30`, `$9000=3/10`, Color RAM `$9400-$963F`), entered at cold boot via `vic_screen_init_rt -> vic_enter_native_clear_rt`, `hal_screen_clear_native` / `vic_screen_clear_native`, `HAL_PLATFORM_GENERATION_BUSY_NATIVE`, `HAL_PLATFORM_SAVE_SLOT_NATIVE_COLS`, `HAL_PLATFORM_MSG_NATIVE_WRAP`, and `#if VIC20_P3DCR` native streams/menus in `title_data.s`, `main.s`, and `disk_setup_vic20.s`. Chargen, Stores, Home, Inventory/Equipment/Character Sheet, Help, Recall, and Legal (`A`) remain in `40×24` monochrome bitmap mode (`$9005=$CC, $9002=$14, $9003=$19, $9000=7/14`), triggered via `HAL_SCREEN_FULL_CLEAR_USES_BULK` -> `vic_screen_clear_rt` -> `vic_restore_bitmap_vic_regs` (restoring `$1000-$10EF` and `$9400-$94EF`). Exiting bitmap modals back to Town/Dungeon calls `hal_screen_clear_native` (or `render_viewport -> vic_enter_native_mode` after a full screen clear). `vic_platform_runtime_resync` checks `vic_native_mode` bit 7 so main-loop ticks preserve active VIC-I registers.
   * `VicLowTramp` (`$09C0-$0FBB`, `< $0FC0` before `VIC_BOUNCE_BUF_BASE` `$0FC0-$0FFF`): `screen.s` (`vic_put_string_finish_body` row-batched via `p3_blit_span_direct`, `vic_c64_to_vic20_col`, `vic_nat_row_ptr`, `vic_native_write_cell` using `zp_color_lo/hi`), `generation_busy_api.s`, `stat_display.s`, `chest_summons.s`, `vic_sound_play_rt`, Bank 2 `MAP_BASE` row helpers (`mmu_common_row_mask`/`detect_new`/`copy_map_row`/`store_map_row`), and the `22` B of mutable monster combat/spell scratch (`HAL_PLATFORM_MONSTER_STATE_RESIDENT`: `mat_*`/`mad_dmg_hi`/`mep_was_poisoned`/`mae_*`/`mm_*`) so `VicBlk3Monster` and `VicBlk3Aux` stay strictly stateless across `p3_swap_blk3`.
   * `Default` (`$2400-$5FE6`): `hal_sound_update`, `stat_bonus_index`, unified `vic_call_bank_common`, `p3_swap_blk3`, `vic_screen_clear_native`, `vic_input_get_key_raw_rt` / `vic_kbd_frame_scan`, `generation_busy.s`, `game_loop_render_relocation` (`GAME_LOOP_RELOC_SEGMENT_CUSTOM`), `hal_msg_print_cached_tramp` (`HAL_PLATFORM_MSG_PRINT_BANKED`, batching message rows under one `VicBlk3Main` mapping), `hal_recall_read_byte`/`write_byte` + `recall_clear_all` (Bank 2), `huff_decode_string`/`huff_decode_from_ptr` (Bank 3), `item_cat_*` wrappers (Bank 5), `player_search_mode_on`/`off` (`HAL_PLATFORM_PLAYER_HOT_COMBAT_IN_MAIN`), `mat_force_new_dirty`, `tramp_monster_ai_tick`, and `tramp_mon_atk_apply_damage_16` / `tramp_player_death_check`.
   * `VicBlk3Main` (`$6000-$7FF1`): `game_loop.s`, `combat.s`, `vic_screen_flash_at_rt` (0 `BLK5` swaps during bolt/arrow animations), `vic_screen_clear_row_rt`, `vic_native_*` screen helpers, `item_desc_banked.s`, `recall.s` (`RecallCodeSegment()`, `HAL_PLATFORM_RECALL_IN_MAIN`), `StatusTextSegment()`, `player.s` XP/search helpers (`player_award_xp_a`, `player_sync_max_xp`, `player_search_clear_transient_state`, `PlayerHotSearchSegment()`), `wizard.s`, direct resident `vic_kernal_*` wrappers, `storage_status.s`, `disk_command_status_body`, and resident IEC command-channel status readers (`vic_storage_read_command_status` < `$8000` so `DeathOverlay`/`hiscore_load` works safely).
   * `VicBlk3Monster` (`$6000-$65FD`, `6` pages) & `VicBlk3Aux` (`$6000-$71B0`): `monster_attack.s` stays standalone and stateless in `VicBlk3Monster`, while `entry_main_body`, `vic_screen_init_rt`, `vic_enter_native_clear_rt`, `monster_magic.s` (`HAL_PLATFORM_MONSTER_MAGIC_IN_AUX`), `recall_load_view_counters` (`RecallViewCodeSegment()`), `monster_catalog.s`, `monster_spawn_level` (`HAL_PLATFORM_MONSTER_SPAWN_IN_AUX`), and `storage.s`/`storage_iec.s` drive probes (`vic_kernal_open_body`, `vic_iec_probe_media_body`, `vic_iec_init_selected_drive_body`) live statelessly in `VicBlk3Aux`. `p3_swap_blk3` tracks dirty `$6000+` pages across stateless `VicBlk3Aux`/`VicBlk3Monster`.
   * `VicRuntime` (`$A000-$BEF9`): `dungeon_los.s`, `monster_ai.s` (including `HAL_PLATFORM_RENDER_MOVE_BEFORE_AI` per-step visibility update, local-radius immediate tile render, and `HAL_PLATFORM_INPUT_POLL_TICK` frame-paced key polling), `ui_status.s` (with bitmap HUD compiled out under `HAL_PLATFORM_STATUS_DRAW_NATIVE`), native `dungeon_render.s` + `hal_status_draw_native` (`vic_native_status_draw`), `item_pickup` (`ItemPickupSegment`), `do_look` / `dl_describe_floor_item` (`PLAYER_LOOK_SEGMENT_CUSTOM`), `player_run.s`, and `p3_read_map_row` (`hal_layout_viewport_w` = `24` B). `p3_blk5_*` splits `OVL_HOME` (`16` -> `$A000-$AF13`) from `OVL_TITLE` (`20` -> `$B000-$BEBE`), restores only dirty `$A000+`/`$B000+` `VicRuntime` slices (`p3_rt_dirty_lo`/`hi`), `store_restock_overlay.s` hosts in `ChestOverlay` (`OVL_CHEST`, `$A000-$BAC7`, matching UltiMem), and `item_drop_cold.s` remains in `HelpOverlay` (`$A000-$AF8F`, `16` pages).
   * **Four Zero-Copy Native Bank Code Engines (invoked via `p3_call_bank_a` with `0` copy pages):**
     * **Bank 1 (`P3Bank1Code` `$A000-$A10C`):** `p3_b1_blit_span` (8-scanline unrolled `font_4x8_left/right` bitmap blitter using contiguous `zp_vol_2..9` `$22-$29`).
     * **Bank 2 (`P3Bank2Code` `$0900-$09A9`):** `p3_b2_*` native `recall[279]` R/W + clear (`$0400-$085B`) and row-batched `MAP_BASE` (`$A000-$AEFF`) operations (`HAL_LAYOUT_DUNGEON_GEN_ROW_BATCHED_MAP`).
     * **Bank 3 (`P3Bank3Code` `$0400-$04A6`):** `p3_b3_huff_decode` (`HAL_PLATFORM_HUFFMAN_NATIVE`), walking `VicHuffData` (`$A000-$BC1E`) in Bank 3 and staging decoded text into internal stack `$0100-$013F`.
     * **Bank 5 (`P3Bank5Code` `$6000-$615E`):** Native uncompressed `ITEM.CAT` engine (`item_cat_p3.s`, `HAL_PLATFORM_ITEM_CAT_NATIVE`) over unpacked string pools `item_p3_hi` (`$A000-$BFFF`) and `item_p3_lo` (`$6400+`).
   * `MONSTER.CAT` reads via single-byte `p3_catalog_read_ptr0` in `VicBlk3Aux` (`0` `BLK5` swaps); Disk Setup offers IEC/SD2IEC drives `8..11` only.

### 280 KB Bank Map (`Banks 0..7`) & Segment Budgets

| Bank | `$0400-$0FFF` (`RAM123`) | `$2000-$3FFF` (`BLK1`) | `$4000-$5FFF` (`BLK2`) | `$6000-$7FFF` (`BLK3`) | `$A000-$BFFF` (`BLK5`) |
| --- | --- | --- | --- | --- | --- |
| **0** (Exec) | `FLOOR_ITEM`/`CREATURE`/`vic_char_shadow`, `VicLowTramp` (`$09C0-$0FBB`), `vic_bounce_buf` (`$0FC0-$0FFF`) | Tier pool `$2000-$23FF`, `Default` (`$2400-$5FE6` continues into `BLK2`) | `Default` (`$2400-$5FE6`) | Active `BLK3` slot (`VicBlk3Main` `$6000-$7FF1` on boot) | Active `BLK5` slot (`VicRuntime` `$A000-$BEF9` on boot) |
| **1** | — | `VicBlk3Main` (`$6000-$7FF1`) | `VicBlk3Monster` (`$6000-$65FD`) | `VicBlk3Aux` (`$6000-$71B0`) | `P3Bank1Code` (`$A000-$A10C`), `font_4x8_left` (`$A800`), `font_4x8_right` (`$AC00`) |
| **2** | `recall[279]` (`$0400-$085B`), `P3Bank2Code` (`$0900-$09A9`) | `VicRuntime` (`$A000-$BEF9`) | `StartupOverlay` (`$A000-$B0E9`) | `TownOverlay` (`$A000-$B04F`) | `MAP_BASE` (`$A000-$AEFF`) + `VicAuxData` (`$AF00-$BF98`) |
| **3** | `P3Bank3Code` (`$0400-$04A6`) | `DeathOverlay` (`$A000-$AF43`) | `DungeonGenOverlay` (`$A000-$AF23`) | `HelpOverlay` (`$A000-$AF8F`) | `VicHuffData` (`$A000-$BC1E`) |
| **4** | — | `UiOverlay` (`$A000-$A1AB`) | `ItemActionsOverlay` (`$A000-$AF8F`) | `SpellOverlay` (`$A000-$B638`) | `MONSTER.CAT` (`$A000-$B6E2`, read-only) |
| **5** | — | `ModalMiscOverlay` (`$A000-$ACDA`) | `ChestOverlay` (`$A000-$BAC7`) | `P3Bank5Code` (`$6000-$615E`) + `item_p3_lo` (`$6400+`) | `item_p3_hi` (`$A000-$BFFF` unpacked `ITEM.CAT`) |
| **6** | `TITLE` (`$0400`, `376` B `$2000-$2177`), `LICENSE` (`$0800`), `SOURCE-OFFER` (`$0A00`) | `StorageOverlay` (`$A000-$ACFA`) | `LegalOverlay` (`$A000-$A7E3`) | `HomeOverlay` (`$6000-$6F13`, `16`) + `TitleOverlay` (`$7000-$7EAF`, `20`) | `MONSTER.EXT` (`$B000-$B8B7`) |
| **7** | — | `M8B0` cold-boot unpack staging (`24 KB` max) | ← | ← | — |

### SD2IEC / `.d64` Packaging & Verification (`build/vic20-p3/`)

* **`MORIA8.PRG` (`826` B, `$1201-$1538`, BASIC `10 SYS 4624`):** Probes `Banks 0..6` at `$A800` (printing `280K MODE NOT ACTIVE` and exiting cleanly to `READY.` if not in `280K` mode), then loads `M8B1*`..`M8B6*` + `M8B0*` via KERNAL `LOAD` (`$FFD5`, `+3dcr` Turbo-Loader compatible) using a `256` B internal buffer at `$1B00-$1BFF`.
* **Bank Bundles (`24 KB` max each, `132,267` B across all 8 PRGs):** `M8B0.PRG` (`17,160` B), `M8B1.PRG` (`16,603` B), `M8B2.PRG` (`20,893` B), `M8B3.PRG` (`19,172` B), `M8B4.PRG` (`19,289` B), `M8B5.PRG` (`21,829` B), `M8B6.PRG` (`16,495` B), plus single 1541 disk image `build/moria8-vic20-p3.d64` and Rule-7 archive `build/moria8-vic20-p3.zip` (`LICENSE`, `SOURCE-OFFER`, `README.TXT`, `.d64`, all 8 PRGs).
* **Verification:** `make buildvic20-p3` (`517` asserts in `main.s` + `10` asserts in `loader_p3.s`), `make testvic20-p3-selftest` (`2` unit tests incl. 590-string `ITM2` decode roundtrip), `python3 tools/check_overlay_calls.py --port vic20-p3 --check-sym` (`0` violations), `xvic -memory all` boot smoke (`MORIA8.PRG` non-280K guard + clean `READY.` exit), and full cycle-accurate NMOS 6502 + `$9806` hardware simulation (`full`: native `24×24` Boot → native Title → native Disk Setup `'D'` → bitmap About `'A'` → native Title → Chargen → Town → Modals/CharSheet (`0` `$C2→$CC` close bounces) → Store → Dungeon L1 (`0` `$9005=$CC` bitmap switches during staircase `GENERATING...`) → Look monster/wall → Drop/Pickup → Melee Fight/Kill → Recall, `disk_setup_done=2`, `min_sp=$D3`, `0` settle violations, `0` shadow/bank mismatches; `mage`: Magic Missile flash `20.6 ms/tile` with `0` animation copy pages and `0` leftover `'*'` trails).
