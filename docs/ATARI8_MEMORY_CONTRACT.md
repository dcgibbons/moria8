# Atari 8-Bit Memory Contract

Placement, banking, and hardware-ownership source of truth for the Atari 8-bit
port (`platforms/atari8/`). Enforced at link time by `.assert` guards in
`platforms/atari8/memory.s` and `platforms/atari8/main.s`, and at build time by
`platforms/atari8/check_memory_contract.py`.

## 1. Machine Baseline & Banking Model (`PORTB` / `$D301`)

The Atari 8-bit port targets the stock **64 KB Atari 800XL / 65XE** as its
mandatory baseline and automatically detects **128 KB Atari 130XE** extended
RAM at boot to cache overlays, the monster catalog's records, and title artwork.

Memory visibility is controlled through PIA `PORTB` (`$D301`):

| Bit | Mask | Name | Gameplay State (`$FE`) | OS `SIOV` Call State (`$FF`) | 130XE Cache Copy State (`$E2`/`$E6`/`$EA`/`$EE`) |
| ---: | --- | --- | --- | --- | --- |
| `0` | `$01` | OS ROM Enable (`$C000-$CFFF`, `$D800-$FFFF`) | `0` (RAM visible) | `1` (OS ROM visible) | `0` (RAM visible) |
| `1` | `$02` | BASIC Disable (`$A000-$BFFF`) | `1` (RAM visible) | `1` (RAM visible) | `1` (RAM visible) |
| `2..3` | `$0C` | 130XE Bank Select (`0..3`) | `11` (Bank 3 idle) | `11` (Bank 3 idle) | `00..11` (Active 16 KB bank `0..3`) |
| `4` | `$10` | 130XE CPU Extended Enable (`$4000-$7FFF`) | `1` (Main RAM) | `1` (Main RAM) | `0` (Extended bank at `$4000-$7FFF`) |
| `5` | `$20` | 130XE ANTIC Extended Enable (`$4000-$7FFF`) | `1` (Main RAM) | `1` (Main RAM) | `1` (ANTIC always sees Main RAM) |
| `6` | `$40` | Unused | `1` | `1` | `1` |
| `7` | `$80` | Self-Test ROM Disable (`$5000-$57FF`) | `1` (RAM visible) | `1` (RAM visible) | `1` (RAM visible) |

### Critical Hardware Invariants

1. **Immovable `$D000-$D7FF` Hardware I/O Window (2 KB):**
   Unlike the C64, the 2 KB hardware register window at `$D000-$D7FF` (`GTIA`
   `$D000-$D0FF`, `POKEY` `$D200-$D2FF`, `PIA` `$D300-$D3FF`, `ANTIC`
   `$D400-$D4FF`) is permanently mapped and cannot be banked out. No executable
   code or runtime data may ever link into `$D000-$D7FF`, and no block copy into
   `MAP_BASE` (`$C100-$CFFF`, `15` pages = `3,840` B) may ever write a 16th
   page into `$D000-$D0FF`.
2. **No Write-Through Under Atari XL/XE OS ROM (`CO61618` MMU) & Simultaneous `$C000-$CFFF`/`$D800-$FFFF` Banking:**
   When `PORTB` bit 0 is `1` (OS ROM visible at `$C000-$CFFF` and `$D800-$FFFF`),
   the Atari XL/XE MMU disables RAM `CAS` in both ranges simultaneously: CPU
   writes to `$C000-$CFFF` and `$D800-$FFFF` are **discarded**, and reads return
   OS/FP ROM bytes. Consequently:
   * No code at or above `$C000` may ever set `PORTB` bit 0 = `1` (which would
     unmap its own instruction stream); all routines that touch `PORTB` or read
     OS ROM (`EnterSio`, `ExitSio`, `atari_font_init`) **must execute below
     `$4000`**.
   * `SIOV` (`$E459`) can **never** read or write directly to `$C000-$CFFF` or
     `$D800-$FFFF`; all `SIOV` transfers target `sio_sector_buf` (`128` B in low
     RAM `< $4000`), and the low-RAM loader switches `PORTB = $FE` before
     copying into `$E000-$EFFF`, `$F000-$FFF9`, or `$C000-$CFFF`.
   * `save_zp` and `restore_zp` (`zp_save_buf` at `$DD40-$DDCD`) **must**
     execute while `PORTB = $FE` (RAM visible), never while `PORTB = $FF`.
   * `$0090` is reserved as `zp_kernal_status` (because
     `platforms/commodore/common/title_screen.s` clears `zp_kernal_status` at
     `$90`), and all `SIOV` sector-linking, directory parsing, and bounce-copy
     pointers (`atari_io_src`, `atari_io_dst`, `atari_io_sec`, `atari_file_idx`)
     **must** reside in platform-owned ZP at `$0092-$00AF` using named `.label`
     symbols in `platforms/atari8/memory.s` (never raw `$90-$FF` hex literals, as
     enforced by `tools/check_zp_usage.py`), so copying from `sio_sector_buf`
     after `restore_zp` never clobbers active core pointers (`zp_ptr0`/`zp_ptr1`).
3. **ANTIC Visibility During OS ROM and 130XE Banking:**
   `PORTB` bit 0 controls OS ROM visibility for **both** the CPU and ANTIC DMA.
   Because `SIOV` sets `PORTB = $FF`, all ANTIC-fetched display structures
   (`ATARI_DISPLAY_LIST` at `$0380`, `ATARI_CHARSET_BASE` at `$0400`, and
   `SCREEN_RAM` at `$0800-$0BE7`) **must reside below `$4000`** so neither OS
   ROM activation (`$C000+`) nor 130XE CPU banking (`$4000-$7FFF`, with `PORTB`
   bit 5 = `1`) ever alters ANTIC's view of the screen.
4. **130XE `$4000-$7FFF` CPU Window, Non-Maskable Interrupt (`NMI`) Hazard, & `NMIRES` (`$D40F`) Reset:**
   Setting `PORTB` bit 4 = `0` replaces Main RAM at `$4000-$7FFF` with one of
   the four 16 KB extended banks. Because 6502 `SEI` masks only `IRQ` and **does
   not mask `NMI`** (ANTIC DLI/VBI/RESET), and because ANTIC Mode 2 DMA
   (`SDMCTL = $22`) leaves `18,485` available CPU cycles per NTSC frame (`61.8%`
   of `29,868`), a 16-page (`4,096` B) copy (`~57,500–65,700` CPU cycles) spans
   `~3.1–3.5` NTSC video frames (`52–59 ms`). Leaving `NMIEN` enabled during a
   130XE bank copy would allow VBI to fire and call `hal_sound_update` (`sound.s`,
   in `$1400-$C0FF`) while `$4000-$7FFF` is banked to extended overlay data,
   crashing the CPU. Furthermore, ANTIC latches DLI/VBI/RESET events in `NMIST`
   (`$D40F`, which does **not** auto-clear on read) even while `NMIEN` is `$00`.
   Therefore:
   * All low-level banking, `atari_font_init`, `SIOV` bounce (`EnterSio`,
     `ExitSio`, `save_zp`, `restore_zp`, `hal_storage_*`,
     `atari_write_sio_sector`), `exit_trampoline`, interrupt (`atari_nmi_handler`,
     `atari_irq_handler`), and 130XE routines (`xe_detect`, `xe_cache_stash`,
     `xe_cache_fetch`) **must link and execute below `$4000`** (at the start of
     `Default` in `$0C00-$23B9`, `low_helpers_end = $23BA`), enforced by link-time `.assert` guards and
     `platforms/atari8/check_memory_contract.py`.
   * `atari_nmi_handler` preserves `A`, `X`, and `Y` (`PHA/TXA/PHA/TYA/PHA`) and
     inspects `NMIST` (`$D40F`): if bit 5 (`$20`, physical `SYSTEM RESET` button
     NMI on XL/XE) is set, it jumps directly to `exit_trampoline`; otherwise it
     checks bit 7 (`$80`, DLI) and bit 6 (`$40`, VBI) independently and writes
     `STA NMIRES ($D40F)` once before restoring registers and `RTI` (because
     `NMIRES` is a strobe that clears all `NMIST` flip-flops simultaneously).
   * `xe_cache_stash` and `xe_cache_fetch` **must** set `SEI` **and** write
     `LDA #$00 : STA NMIEN ($D40E)` before switching `PORTB` to
     `$E2`/`$E6`/`$EA`/`$EE`, and on exit restore `PORTB = $FE`, clear latched
     ANTIC NMI flags via `STA NMIRES ($D40F)`, and then write
     `LDA #$C0 : STA NMIEN ($D40E)` before restoring caller `P`.
5. **Mandatory `EnterSio` / `ExitSio` Protocol (`$E459`):**
   Calling Atari OS ROM `SIOV` (`$E459`) requires strict zero-page, shadow
   register, DCB timeout, POKEY audio, `NMIRES`, `NMIEN`, and Carry-flag
   discipline to prevent Error `$80` (Break abort), Error `$8A`/`$8C`
   (19,200-baud DLI `WSYNC` serial overrun or uninitialized timeout), OS Stage 2
   VBI crashes, mid-SIO `SYSTEM RESET` wild jumps, phantom DLI glitches,
   post-SIO POKEY audio droning, and lost error flags:
   * **`EnterSio` (in low RAM `< $4000`):**
     1. Save caller `I` interrupt mask, then execute `SEI`,
        `LDA #$00 : STA NMIEN ($D40E)`, and `STA $D20E` (`IRQEN = $00`) while
        `PORTB = $FE`.
     2. Call `save_zp` (copies `$02-$8F` to `zp_save_buf` at `$DD40-$DDCD` while
        `PORTB = $FE`).
     3. Initialize OS ZP and DCB fields required by `SIOV`:
        * `WARMST` (`$0008`) = `$00` (so pressing physical `SYSTEM RESET` while
          `PORTB = $FF` falls through OS `WARMSV` `$E474` cleanly to `COLDSV`
          `$E477` instead of jumping through `DOSINI` `$000C` / `zp_temp4`)
        * `POKMSK` (`$0010`) = `$00` (prevents `SIOV` from enabling stray timer
          IRQs from game `zp_screen_hi`)
        * `BRKKEY` (`$0011`) = `$FF` (`0` in `$11` [`zp_color_lo`] causes `SIOV`
          to abort immediately with Error `$80` Break!)
        * `SOUNDR` (`$0041`) = `$00` (silences noisy OS `SIOV` sector-read
          beeps during boot and runtime disk I/O)
        * `CRITIC` (`$0042`) = `$01` (inhibits OS Stage 2 VBI so `SIOV` only
          runs lightweight OS Stage 1 VBI for `CDTMV1` timeout decrementing and
          never vectors through `VVBLKD` `$0224`)
        * `ATRACT` (`$004D`) = `$00` (prevents OS Stage 1 VBI attract-mode color
          cycling if `zp_equip_idx >= $80`)
        * `DDEVIC` (`$0300`) = `$31`, `DUNIT` (`$0301`) = `device - 7` (`1..4`
          for HAL devices `8..11`), and `DTIMLO` (`$0306`, `DCB + 6`) = `$07`
          (`7`-second timeout copied by `SIOV` into `CDTMV1` `$0218-$0219`).
     4. Synchronize OS Page 2 display shadow registers (`SDMCTL` `$022F = $22`,
        `SDLSTL/H` `$0230/$0231 = $0380`, `GPRIOR` `$026F = $00`, `COLOR1`
        `$02C5 = $0E`, `COLOR2` `$02C6 = $00`, `COLOR4` `$02C8 = $00`, `CHACT`
        `$02F3 = $02`, `CHBAS` `$02F4 = $04`) so the screen renders cleanly in
        monochrome while DLIs are disabled during disk I/O.
     5. Set `PORTB = $FF` (OS ROM visible), clear `STA NMIRES ($D40F)`, and set
        `LDA #$40 : STA NMIEN ($D40E)` (**VBI enabled** so OS Stage 1 VBI
        decrements `CDTMV1` `$0218-$0219` for `SIOV` timeout tracking; **DLI
        disabled** so `STA WSYNC` never stalls POKEY serial IRQs or vectors
        through OS `VDSLST` `$0200`).
     6. `JSR $E459` (`SIOV`).
   * **`ExitSio` (in low RAM `< $4000`):**
     1. `SEI` and `LDA #$00 : STA NMIEN ($D40E)`.
     2. Set `PORTB = $FE` (RAM visible at `$C000-$CFFF` and `$D800-$FFFF`).
     3. Call `restore_zp` (copies `zp_save_buf` at `$DD40-$DDCD` back to
        `$02-$8F` while `PORTB = $FE`).
     4. Silence POKEY audio channels (`LDA #$00 : STA $D201 : STA $D203 : STA $D205 : STA $D207`,
        clearing the serial clock/tone state left in Channels 3 & 4 by `SIOV`),
        re-initialize POKEY keyboard scan + BREAK/Keyboard IRQs (`AUDCTL = $00`,
        `SKCTL = $03`, `IRQEN = $00` then `$C0`), clear `STA NMIRES ($D40F)`, and
        restore `NMIEN = $C0` (DLI + VBI).
     5. Restore caller `I` interrupt mask (via `CLI` if interrupts were enabled,
        **never** via blind `PLP`), and set Carry from `DSTAT` (`$0303`: `CLC` if
        `DSTAT == $01`, `SEC` if `DSTAT != $01`) so callers (`bcs sio_error`)
        receive the exact `SIOV` completion status.

---

## 2. 64 KB Main Memory Map (`$0000-$FFFF`)

| Address Range | Size | Owner | Notes |
| --- | ---: | --- | --- |
| `$0000-$0001` | 2 B | System / Boot Flags | Preserved for OS compatibility |
| `$0002-$008F` | 142 B | Shared Core ZP (`core/6502/zeropage.s`) | Game-owned during normal execution (`PORTB = $FE`). Saved to `zp_save_buf` (`$DD40-$DDCD`) and restored across ROM `SIOV` calls via `EnterSio`/`ExitSio`. |
| `$0090-$00FF` | 112 B | Platform Storage / Bounce / OS ZP | `$0090` is reserved as `zp_kernal_status` (cleared by `title_screen.s`). `$0092-$00AF` holds named Atari platform storage/bounce pointers (`atari_io_src`, `atari_io_dst`, `atari_io_sec`, `atari_file_idx`, `save_stream` state) so `SIOV` bounce copies never touch core ZP `$02-$8F`. |
| `$0100-$01FF` | 256 B | Hardware Stack | Standard 6502 stack |
| `$0200-$031A` | 283 B | Atari OS Vectors, Page 2 Shadows, & DCB | **Untouched by game code/data.** Preserves OS interrupt vectors (`$0200-$0229`), display/timer shadows (`$022F-$02F4`), `DVSTAT` (`$02EA`), and `SIOV` DCB (`$0300-$030B`). |
| `$031B-$033B` | 33 B | SIO Sector Link / Directory Scratch | Platform storage state |
| `$033C-$037F` | 68 B | `DUNGEON_GEN_DOOR_SCAN_BASE` | Door-scan scratch (`65` B required; matches C64/Plus/4/Apple IIe `$033C` base) |
| `$0380-$03BF` | 64 B | `ATARI_DISPLAY_LIST` | Custom 40×25 ANTIC Mode 2 Display List (`32` B active). Contained within `$0000-$03FF` 1 KB boundary and untouched by `SIOV`. |
| `$03C0-$03E7` | 40 B | OS printer buffer `PRNBUF` (game-owned) | Only the `P:` handler uses it and the game never opens `P:`; SIOV never touches it (2026-11-11, out of a full `Default`): `atari_fn_83` (11 B, every writer fills all 11), `atari_kbdbuf_len` + `atari_kbdbuf` (9 B, `input_init` clears the length before the IRQ runs), `atari_dir_count_lo/hi`, `xe_present`, `xe_saved_main`, `xe_preload_idx`, `xe_loading_count` (`6` B, each written before it is read); `14` B spare. `xe_slot_populated` (`17` B) stays in low resident (`check_memory_contract.py` requires `$0C00-$3FFF`). |
| `$03E8-$03FF` | 24 B | XL OS variables | **Never touch:** `GINTLK` (`$03FA`), `BASICF` (`$03F8`) and others the OS reads (the cartridge check); the file name there broke the `a800xl` save (2026-11-11). |
| `$0400-$07FF` | 1,024 B | `ATARI_CHARSET_BASE` (`CHBASE = $04`) | 1 KB RAM character set ordered by Moria8/C64 screen codes (`$00-$7F`), built at boot by `atari_font_init` (executing in `< $4000`) from the Atari OS ROM font (`$E000-$E3FF`). 1 KB-aligned as required by ANTIC. |
| `$0800-$0BFF` | 1,024 B | `SCREEN_RAM` & `DUNGEON_GEN_SCAN_SCRATCH_BASE` | During OS disk boot, 3-sector `boot.s` (`<= $0980`, `384` B) loads at `$0800-$097F` (`boot_entry` at `$0806` runs `SEI : CLD : LDX #$FF : TXS : STX $D301` to disable BASIC ROM at `$A000-$BFFF` while keeping OS ROM visible), activates a centered black-screen ANTIC Mode 6 banner (`"  LOADING MORIA8... "`), stages 128-byte sectors at `$0980-$09FF`, and streams & **PackBits-unpacks** `MORIA8.RES` (`MORIA8.PKB`, `46,323 -> 41,147 B` payload, `-5,176 B`) into `$0C00-$C0FF` (keeping `PORTB = $FF` until `atari_io_dst_hi >= $BF` and switching `PORTB = $FE` for `$BF00-$C0FF` and handoff) before jumping to `entry_main` (`$0C00`). On `.car`, `cartridge_boot.s` (`Bank 0` `$A000`, copied to `$0800` with 256-byte ROM page prefetch at `$0900-$09FF` and `$D510` cart disable between pages) PackBits-unpacks `MORIA8.PKB` directly into `$0C00-$C0FF`. Once `entry_main` activates the custom Display List, `$0800-$0BE7` (`1,000` B) is the 40×25 ANTIC Mode 2 screen buffer, and `$0800-$0BFF` (`1,024` B) doubles as page-aligned `DUNGEON_GEN_SCAN_SCRATCH_BASE` during level generation. |
| `$0C00-$23B9` | 6,074 B | Low Resident Banking, Boot Init, Interrupt, & I/O Helpers (`< $4000`) | Guaranteed below `$4000` (`low_helpers_end = $23BA` disk [`7,238 B` free] / `$21A3` cart [`7,773 B` free]): `entry_main` boot init, `atari_font_init`, `EnterSio`/`ExitSio`, `save_zp`/`restore_zp`, `sio_sector_buf` (`128` B), `hal_asset_load_prg_header` (caches overlays via `atari_ovl_xe_slot` across Slots `0..16`, `OVL.STA` & `OVL.TTL` `$FF` uncached), `hal_asset_load_title`, `hal_storage_probe_media`, `atari_write_sio_sector`, `hal_storage_open`/`chrin`/`chrout`/`close`, legal DOS 8.3 filenames, Help controller `cmd_show_help_view`, **57-byte/record `MONSTER.CAT` reader + `catalog_fetch_ext`** (`monster_catalog_a8.s`, `cat_record[57]` with `cat_ext_record` at `+49`), `'ITM2'` item-catalog (`item_catalog_a8.s`), `find_special_room`, `xe_detect`, `xe_cache_stash`/`xe_cache_fetch`, `xe_slot_populated` (`17` B), `exit_trampoline`, `atari_nmi_handler`, `atari_irq_handler`, and banked/exit trampolines. |
| `$23BA-$C0C6` | 40,205 B | Resident `Default` Segment (`program_end = $C0C7 <= $C100` disk) | Core gameplay (`29` SoA `cr_*` fields, `4` attacks, `19` `ADESC_*` verbs, hot `ATK_*` effects, `5` `MSF2_*` spells, `CD_*`/`CM2_*`), resident `player_cast_spell`/`player_pray` selection shell + `player_magic_cast_cold.s` (`PLAYER_CAST_RESIDENT`), UI (`ui_status.s` `:StatusTextSegment()` moved back to `Default`, `ui_help_clear.s`), `40`-col recall tables (`recall_defs.s`), `item_hot_tables.s`, `recall[279]` (`1,116` B), `id_known_bits[47]`, `potion_shuffle..staff_shuffle` (`174` B), `si_meta_hi[128]`, `fi_meta_hi[42]`, town roster, shared save-state arrays/magic, `runtime_ui_strings.s` + `asset_load_prompt.s` (`#if !ATARI8_CARTRIDGE`, kept resident so `init_load_banked` retries `ATARI.BNK` via `asset_load_required`), `hal_overlay_post_reload`, generated overlay trampolines (`build/trampolines/atari8_trampolines.inc`), and custom resident trampolines. **`57` B free** below `$C100` on disk (`1` free sector on `1,011`-sector `.atr`); `$21A3-$BDFD`, **`770` B free** below `$C100` on cartridge (`202` B free in `131,072` B `.car`). |
| `$C100-$CFFF` | 3,840 B | `MAP_BASE` (`$C100-$CFFF`) | Live 80×48 dungeon map (`15` pages = `3,840` B = `$0F00` B), ending immediately below the `$D000` hardware I/O window. `CREATURE_BASE` (`$C120-$C1FF`) aliases map scratch during save/game-over, matching C64/Plus/4. `TITLE.DAT` links at `.pc = $C100` (`platforms/atari8/title_data.s`) and copies `3` pages (`768` B) into `$C100-$C3FF`. No executable code is ever linked into `$C100-$CFFF`. |
| `$D000-$D7FF` | 2,048 B | **Hardware I/O Hole (Forbidden to Code/Data)** | `GTIA` (`$D000-$D0FF`), `POKEY` (`$D200-$D2FF`), `PIA` (`$D300-$D3FF`), `ANTIC` (`$D400-$D4FF`). |
| `$D800-$DBFF` | 1,024 B | `PLATFORM_TIER_NAME_POOL_BASE` | The level's monster catalog names, 32 B per species slot (asserted in `core/6502/monster_catalog.s`), in RAM under OS ROM. |
| `$DC00-$DCFF` | 256 B | `FLOOR_ITEM_BASE` | Active level floor-item table (`252` B + `4` B spare). |
| `$DD00-$DD3F` | 64 B | `PLATFORM_HD_DECODE_BUF_BASE` | Huffman decode buffer (`HD_DECODE_BUF_SIZE = 64` B in `core/6502/huffman.s`). |
| `$DD40-$DDCD` | 142 B | `zp_save_buf` | Saved game ZP (`$02-$8F`) accessed only while `PORTB = $FE`. |
| `$DDCE-$DF0D` | 320 B | `msg_history` (`HighResident` `virtual` BSS) | 8-message × 40-byte ring buffer (`core/6502/ui_messages.s`, cleared at startup by `msg_log_clear`), funding resident headroom below `$C100`. |
| `$DF0E-$DF3D` | 48 B | `item_name_decode_buf` (`HighResident` `virtual` BSS) | Item-name decode buffer (`PLATFORM_ITEM_NAME_BUF_LOW`). |
| `$DF3E-$DFC3` | 134 B | Scratch buffers, `nf_digit_buf`, `consol_released` (`HighRAM Tail`) | `combat_msg_buf`, the creature-name buffer, `pm_spell_list`, the tier-loader counters, the inventory picker's visible slots, the monster-death queue, the chest-loot scratch, `nf_digit_buf` (`8` B), and `consol_released` (`1` B at `$DFC3`). `potion_shuffle..staff_shuffle` (`174` B) and `id_known_bits` (`47` B) moved back to `Default` in Phase 4 (`2026-11-15`), leaving **`60` B free** in `$DFC4-$DFFF`. |
| `$DFC4-$DFFF` | 60 B | `HighRAM Tail` Uninitialized BSS Spare | Uninitialized RAM under OS ROM (`PORTB = $FE`; `virtual` segment, never emitted to `MORIA8.RES`). |
| `$E000-$EFFF` | 4,096 B | `BANKED_DATA_BASE` (Overlay & Tier Window) | Shared 4 KB execution/staging window for the 13 code overlays (`OVL.STA`..`OVL.GEN`, `OVL.HOM`, `OVL.STO`, cold `OVL.TTL`), uncached `LEGALUI`, and, at 130XE boot only, the staging of `MONSTER.CAT` sectors, identical to C64 and Plus/4. |
| `$F000-$FFEB` | 4,076 B | `RuntimeBanked` Segment | Load-once banked runtime (`$F000-$FFEB` used = `4,076` B, **`14` B free** below `$FFFA` on disk; `$F000-$FF13` = `3,860` B, **`230` B free** on cartridge): `generation_busy.s`, `catalog_index.s` (including `cat_undead[35]`), `pick_undead_creature_type` (`core/6502/monster_magic.s` `:UndeadPickSegment()`, beside `cat_undead`; 2026-11-20, MON-041), `mae_cold_body` (zero-HP cold melee attack effects), `run_initialize_impl`, `store_data.s`, `title_draw_menu`, `title_load_game`, `tramp_game_over_disk_setup`, `tramp_game_over_disk_setup_failed`, `game_over_prompt`, `xe_show_progress` (`#if !ATARI8_CARTRIDGE`), `ego_items.s`, `item_desc_banked.s`, `legal.s` (`tramp_ui_legal_display`), equipment flags (`player.s` `:PflagsSegment()`), `disk_prompt_save`/`disk_prompt_game`/`dsm_show_swap_prompt` (moving `runtime_ui_strings.s`, `asset_load_prompt.s`, and `ui_help_clear.s` to `Default` so `init_load_banked` uses `asset_load_required`), and `eff_gain_stat.s`. |
| `$FFFA-$FFFF` | 6 B | Hardware CPU Vectors (`NMI`, `RESET`, `IRQ`) | Installed in RAM under OS ROM (`$FFFA` -> `atari_nmi_handler`, `$FFFC` -> `exit_trampoline` in `< $4000`, `$FFFE` -> `atari_irq_handler`) for execution while `PORTB = $FE`. |

---

## 3. 130XE Extended RAM Cache Contract (`64 KB` = 4 × 16 KB Banks at `$4000-$7FFF`)

When `xe_detect` (linked and executed strictly below `$4000` in `$0C00-$23B9`)
confirms 130XE extended RAM at boot (non-aliasing probe across banks `0..3` at
`$4000` with Main RAM preserved), the `64 KB` extended-RAM pool (`4` banks ×
`64` pages/bank = `256` pages total, defined by `XE_WIN_BASE_HI = $40`,
`XE_WIN_LIMIT_HI = $80`, `XE_BANK_PAGES = 64`, `XE_TOTAL_PAGES = 256` in
`platforms/atari8/memory.s`) uses **page-packed allocation** across Banks `0..3`
(`platforms/atari8/storage.s`: `xe_slot_portb`, `xe_slot_win_hi`,
`xe_slot_ram_hi`, `xe_slot_pages`, indexed for overlays via `atari_ovl_xe_slot`)
instead of fixed 16-page (`4 KB`) slots.
Each slot (`0..16`) is sized to its payload's exact page-ceiled page count,
packed contiguously inside one 16 KB bank without crossing `$7FFF`, and
tracked in low RAM by `xe_slot_populated` (`$00` = cold [bit 7 = `0`];
`$E2`/`$E6`/`$EA`/`$EE` = populated `PORTB` byte [bit 7 = `1`]); cold one-shot `OVL.STA` (`atari_ovl_xe_slot[0] = $FF`) and cold `OVL.TTL`
(`atari_ovl_xe_slot[12] = $FF`) load on demand so 100% of active
gameplay overlays, `57 B/record` `MONSTER.CAT`, and `TITLE.DAT` stay RAM-cached:

### Bank-Order Packed Layout (`247/256` Pages Used, `9` Pages Free, Slots `0..16`)

| 130XE Bank | `PORTB` | Slot ID | Window Range | Pages (Bytes) | Cached Payload | Copy Span / Dest | Boot Policy |
| --- | --- | ---: | --- | ---: | --- | --- | --- |
| Bank 0 (`64/64` p, `0` free) | `$E2` | `0` | `$4000-$4FFF` | `16` (`4,096` B max; `3,533` B disk / `3,529` B cart) | `OVL.STO` (`OVL_STORAGE = 12`) | `16` pages -> `$E000` | Preloaded |
| Bank 0 | `$E2` | `5` | `$5000-$5FFF` | `16` (`4,096` B max; `4,055` B; `41` B free) | `OVL.UI` (`OVL_UI = 6`, owns `ui_inventory.s` + spell names/list/study) | `16` pages -> `$E000` | Preloaded |
| Bank 0 | `$E2` | `9` | `$6000-$6FFF` | `16` (`4,096` B max; `3,990` B) | `OVL.CHS` (`OVL_CHEST = 10`) | `16` pages -> `$E000` | Preloaded |
| Bank 0 | `$E2` | `10` | `$7000-$7FFF` | `16` (`4,096` B) | `MONSTER.CAT` secs 0–31 (cat slot 0) | `32 × 128` B secs, **57 B** -> `cat_record` | Preloaded |
| Bank 1 (`64/64` p, `0` free) | `$E6` | `11` | `$4000-$4FFF` | `16` (`4,096` B) | `MONSTER.CAT` secs 32–63 (cat slot 1) | `32 × 128` B secs, **57 B** -> `cat_record` | Preloaded |
| Bank 1 | `$E6` | `12` | `$5000-$5FFF` | `16` (`4,096` B) | `MONSTER.CAT` secs 64–95 (cat slot 2) | `32 × 128` B secs, **57 B** -> `cat_record` | Preloaded |
| Bank 1 | `$E6` | `13` | `$6000-$6FFF` | `16` (`4,096` B) | `MONSTER.CAT` secs 96–127 (cat slot 3) | `32 × 128` B secs, **57 B** -> `cat_record` | Preloaded |
| Bank 1 | `$E6` | `16` | `$7000-$7FFF` | `16` (`4,096` B max; `3,928` B) | `OVL.HOM` (`OVL_HOME = 11`) | `16` pages -> `$E000` | Preloaded |
| Bank 2 (`55/64` p, `9` free) | `$EA` | `15` | `$4000-$45FF` | `6` (`1,536` B) | `MONSTER.CAT` secs 128–139 (cat slot 4) | `12 × 128` B secs, **57 B** -> `cat_record` | Preloaded |
| Bank 2 | `$EA` | `3` | `$4600-$54FF` | `15` (`3,840` B max; `3,815` B) | `OVL.GEN` (`OVL_DUNGEON_GEN = 4`) | `15` pages -> `$E000` | Preloaded |
| Bank 2 | `$EA` | `7` | `$5500-$64FF` | `16` (`4,096` B max; `3,957` B) | `OVL.SPL` (`OVL_SPELL = 8`, owns `calc_spell_failure` + `spell_execute_selected`) | `16` pages -> `$E000` | Preloaded |
| Bank 2 | `$EA` | `4` | `$6500-$73FF` | `15` (`3,840` B max; `3,804` B) | `OVL.HLP` (`OVL_HELP = 5`, owns `player_magic_map.s`) | `15` pages -> `$E000` | Preloaded |
| Bank 2 | `$EA` | `14` | `$7400-$76FF` | `3` (`768` B max; `625` B) | `TITLE.DAT` (Title Artwork) | **3 pages (`768` B) -> `MAP_BASE` (`$C100`)** | Cached on title draw |
| Bank 3 (`64/64` p, `0` free) | `$EE` | `2` | `$4000-$4FFF` | `16` (`4,096` B max; `4,029` B) | `OVL.DTH` (`OVL_DEATH = 3`, owns `ui_recall.s` + `item_exchange.s` + breath ball) | `16` pages -> `$E000` | Preloaded |
| Bank 3 | `$EE` | `6` | `$5000-$5FFF` | `16` (`4,096` B max; `4,062` B) | `OVL.ITM` (`OVL_ITEMS = 7`, owns `door_open_close_cold.s` + breath inven) | `16` pages -> `$E000` | Preloaded |
| Bank 3 | `$EE` | `8` | `$6000-$6FFF` | `16` (`4,096` B max; `3,991` B) | `OVL.MDL` (`OVL_MODAL_MISC = 9`, owns `eff_item_extended.s`) | `16` pages -> `$E000` | Preloaded |
| Bank 3 | `$EE` | `1` | `$7000-$7FFF` | `16` (`4,096` B max; `4,040` B) | `OVL.TWN` (`OVL_TOWN = 2`, owns `catalog_recall_match_and_fill`) | `16` pages -> `$E000` | Preloaded |

* **Slot-ID Reference Order:** `1..9` remain `OVL.TWN`..`OVL.CHS`, `0` holds `OVL.STO`, `10..13` and `15` hold `MONSTER.CAT` (`a8_cat_xe_slots = [10, 11, 12, 13, 15]`, `140` sectors @ `57 B/record`), `14` holds `TITLE.DAT`, and `16` holds `OVL.HOM` (`atari_ovl_xe_slot = [$FF, 1..9, 16, 0, $FF]` in `platforms/atari8/storage.s`; cold `OVL.STA` & `OVL.TTL` are `$FF` uncached).
* **Boundary Constants:** `platforms/atari8/storage.s` exports `XE_BANK0`/`1`/`3_USED_PAGES` (`64`), `XE_BANK2_USED_PAGES` (`55`), `XE_BANK2_FREE_HI` (`$77`), `XE_BANK2_FREE_PAGES` (`9`), `XE_TOTAL_USED_PAGES` (`247`), and `XE_TOTAL_FREE_PAGES` (`9`).

### 130XE Cache Execution Rules

* `xe_detect`, `xe_cache_stash`, and `xe_cache_fetch` must link and execute
  below `$4000` (enforced by `.assert "Low helpers stay below $4000", low_helpers_end <= $4000, true`)
  and use named platform ZP pointers in `$0092-$00AF`.
* **9-Cycle Direct `PORTB` Hit Test:** Because `xe_slot_populated[slot]` stores
  `$00` when unpopulated and the target `PORTB` value (`$E2`, `$E6`, `$EA`, or
  `$EE`, all having bit 7 = `1`) when populated, cache lookup (`ldx slot_idx :
  lda xe_slot_populated,x : bpl miss`) resolves in 9 cycles and yields the exact
  `PORTB` value in `A`.
* **Atomic NMI & IRQ Masking + `NMIRES` Clear During 130XE Bank Swaps:**
  Because copying up to 16 pages (`4,096` B) takes up to `~57,500–65,700` CPU
  cycles (`~3.1–3.5` NTSC video frames = `52–59 ms` under ANTIC Mode 2 DMA), and
  because 6502 `NMI` is non-maskable by `SEI`, `xe_cache_stash` and
  `xe_cache_fetch` **must** disable ANTIC NMIs via `LDA #$00 : STA NMIEN ($D40E)`
  in addition to `SEI` before switching `PORTB` to extended RAM (`$E2`/`$E6`/`$EA`/`$EE`).
  During the copy, ANTIC DMA continues displaying Main RAM seamlessly (`Bit 5 = 1`);
  on completion, `PORTB` is restored to `$FE`, `STA NMIRES ($D40F)` clears any
  DLI/VBI flags latched during the copy, and `NMIEN` is restored to `$C0` (DLI +
  VBI) before `PLP` and `RTS`.
* **Copy-Span Safety:** Every slot `0..16` transfers strictly `xe_slot_pages[slot]`
  pages (never fixed 16 pages). In particular, Slot 14 (`TITLE.DAT` -> `MAP_BASE`
  at `$C100`) copies **only 3 pages (`768` B)** (`$C100 + $0300 <= $D000`),
  preventing both `$7FFF` bank overflow in Bank 2 (`$7400 + $0300 = $7700 = XE_BANK2_FREE_HI`) and
  `$CFFF` -> `$D000` GTIA clobbering; all `OVL.*` (`0..9, 16`; cold `OVL.STA` & `OVL.TTL` uncached `$FF`) and `MONSTER.CAT`
  (`10..13, 15`) spans are link-time `.assert`-checked and checker-validated so
  `actual_pages <= xe_slot_pages[slot]`.

---

## 4. Verification Gates

1. **Link-Time Assertions (`platforms/atari8/memory.s`, `storage.s`, `monster_catalog_a8.s`, & `main.s`):**
   * `low_helpers_end <= $4000` (`entry_main` boot init, `atari_font_init`, `EnterSio`, `ExitSio`, `sio_sector_buf`, `hal_asset_load_prg_header`, `xe_detect`, `xe_cache_*`, `exit_trampoline`, `atari_nmi_handler`, `atari_irq_handler`)
   * `program_end <= MAP_BASE` (`$C100`)
   * `MAP_END == $CFFF` (`3,840` B exact fit below `$D000`)
   * Every overlay (`StartupOverlay`..`DungeonGenOverlay`, `HomeOverlay`, `StorageOverlay`, `TitleOverlay`) fits within `$E000-$EFFF` and fits its exact `XE_SLOT*_PAGES * 256` budget (`#if !ATARI8_CARTRIDGE`)
   * 130XE window/bank/slot assertions: `XE_WIN_LIMIT_HI - XE_WIN_BASE_HI == XE_BANK_PAGES`, `XE_TOTAL_PAGES == XE_BANK_PAGES * 4`, each Bank `0..3` `XE_BANK*_FREE_HI <= XE_WIN_LIMIT_HI`, `XE_TOTAL_USED_PAGES + XE_TOTAL_FREE_PAGES == XE_TOTAL_PAGES`, `XE_SLOT14_RAM_HI + XE_SLOT14_PAGES <= >$D000`, `XE_SLOT10..13_PAGES == 16`, and `(A8_CATALOG_SECTORS - 128 + 1) / 2 <= XE_SLOT15_PAGES`
   * `banked_code_end <= $FFFA` (below hardware vectors `$FFFA-$FFFF`)
   * `ATARI_DISPLAY_LIST` does not cross a 1 KB boundary (`((>ATARI_DISPLAY_LIST) & $fc) == ((>ATARI_DISPLAY_LIST_END) & $fc)`)
   * `ATARI_CHARSET_BASE` is 1 KB aligned (`(<ATARI_CHARSET_BASE) == 0 && ((>ATARI_CHARSET_BASE) & 3) == 0`)
   * Serialized Save Format V3 size (`7,858` B stream, `ATARI_SAVE_SERIALIZED_MAX` conservative bound) fits within `ATARI_SAVE_SLOT_SECTORS * 125` (`68 * 125 = 8,500` B); `SAVE_VERSION = $23` (`hal_storage_save_version = $23`, upgrades V2 `$22`)
2. **Static Contract Checker (`platforms/atari8/check_memory_contract.py`):**
   * `make testatari8-memory-contract` and `make testatari8-memory-contract-selftest` (13 tests including 8 negative 130XE slot-packing/bounds/overflow tests)
   * Verifies symbol extents from `build/atari8/main.sym` (and `build/atari8-cart/main.sym` when built), rejects any symbol or segment overlap with `$0200-$031A` (OS Page 2 / DCB), `$C100-$CFFF` (`MAP_BASE`), or `$D000-$D7FF` (Hardware I/O), verifies `< $4000` residency of all banking/SIO/130XE/interrupt/exit/font helpers, checks all PRG payload spans, and reads `xe_slot_portb`/`xe_slot_win_hi`/`xe_slot_ram_hi`/`xe_slot_pages` directly from `MORIA8.RES` to assert valid `PORTB` banks, `$4000-$7FFF` bounds, per-bank non-overlap, `TITLE.DAT` `$D000` safety, and `actual_pages <= xe_slot_pages[slot]` against built `OVL.*`, `TITLE.DAT`, and `MONSTER.CAT` payloads.
3. **Runtime MAME Verification (`platforms/atari8/harness_smoke.py`):**
   * `make testatari8-runtime` runs headless MAME across the 17-scenario behavioral suite on `a800xl` (64 KB disk-overlay baseline) plus 5 130XE cache/SIO/legal scenarios on `a130xe` (checking `xe_all_17_slots_preloaded` for slots `0..16`) when `ATARI8ROMS` is set (and warns/skips gracefully when `ATARI8ROMS` is unset); `make testatari8-cartridge` runs the 4-scenario (`7`-MAME-run) AtariMax `.car` (`ATARI8_CARTRIDGE`) suite across `a800xl` and `a130xe`.

## AtariMax 128 KB Cartridge Mode (`ATARI8_CARTRIDGE`, 2026-11-12)

`make cartridgeatari8` builds the optional `-define ATARI8_CARTRIDGE` edition (`build/moria8-atari8.car`, `.car` Type `41`, `16 × 8 KB` ROM banks at `$A000-$BFFF` via `$D500-$D50F` bank select / `$D510` disable) without altering the standard `ATARI8` disk build (`build/moria8-atari8.atr`).

* Bank 0 copies a relocatable `boot_copier` into `SCREEN_RAM` (`$0800`) and bounces `MORIA8.RES` (`$0C00–$B53F`) through `$0900-$09FF` with `$D510` disabled so writes beneath `$A000-$BFFF` hit Main RAM, then syncs `OS_GINTLK` (`$03FA`) to `TRIG3` (`$D013`).
* Runtime `cart_read` (`platforms/atari8/cartridge_copy.s`) executes strictly below `$4000`, disables NMIs and IRQs, rejects post-boot RAM destinations inside `$A000-$BFFF`, copies overlays (`$E000-$EFFF`), `RuntimeBanked` (`$F000`), `TITLE.DAT` (`$C100`), `279 × 57` B catalog records (`cartridge_catalog.s`), `'ITM2'` `ITEM.CAT` pages (`item_catalog_a8.s`), and `LICENSE`/`SOURCE-OFFER` (`legal_stream.s`), then disables the cartridge (`$D510`), re-syncs `$03FA = $D013`, and restores `NMIEN`/`IRQ`.
* Saves, loads, and high scores remain on DOS 2.5 floppy images (`D1:` default on cartridge, `D1:`–`D4:` configurable).
* **Discrete 3-chip MaxFlash PCB:** `SST39SF010A` (128 KB Flash) + `74HCT174` (latches `A13–A16` and `RD5` from `$D500-$D51F`) + `74HCT00` (`$D500` bank `0` / `RD5 = 1`, `$D510` disable). Real SIO drives persist natively.
* **MAME `:sio:fdc` writeback note:** MAME `0.289`'s HLE `:sio:fdc` caches modified `.atr` sectors in RAM and does not flush them on exit, so `platforms/atari8/test_cartridge.py` captures completed `SIO` writes in Lua and writes them back to the temporary per-run `save.atr`.

## Legal Modal (`LEGALUI`)

`LEGALUI` is an uncached modal loaded on Title `A` (About) or Help `L` into `$E000-$EFFF`; see [LEGAL_VIEWER.md](LEGAL_VIEWER.md).
