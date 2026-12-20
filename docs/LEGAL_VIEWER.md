# License and Source Viewer (`LEGALUI`)

## Architecture & Ownership

`LEGALUI` is the uncached cold modal serving `data/LICENSE`, `data/SOURCE-OFFER`,
and the cross-platform Version / System Info view (`v` / `SHIFT+V`) across all
**10 active ports** and **6 shipping cartridges** (Title `A)bout` and Help `L`
open the same viewer; commands consume no turns or RNG and never mutate map,
inventory, or save state).

- **Workspace contract (6502, post-System-Info 2026-11-20):** Code lives at
  `LEGAL_BASE + $000..+$DFF` (`3,584 B` ceiling), the 142-byte core-ZP snapshot
  (`legal_zp_save`, `platforms/shared/legal_entry.s`) occupies
  `LEGAL_BASE + $E00..+$E8D`, and the 256-byte disk/ROM input cache
  (`legal_input_cache`, `core/6502/ui_legal.s`) occupies
  `LEGAL_BASE + $F00..+$FFF`. BSS is never padded into emitted PRGs.
- **Snapshot & refill invariants:** Snapshot is taken *after* any media prompt
  that resets message state, and live sound + dirty bits are preserved across
  entry and exit. Only `EOI ($40)` is a valid non-zero `READST` status; any
  other status bit aborts refill before rendering.

| Port | Owner window | ZP snapshot | Input cache | Media / reader |
| --- | --- | --- | --- | --- |
| `c64` / `c64-cart` | `$E000-$EFFF` | `$EE00` | `$EF00` | IEC SEQ `license,s` / `source-offer,s` or EasyFlash ROM |
| `c128` / `c128-cart` | `$E000-$EFFF` | `$EE00` | `$EF00` | Bank 0, `$FF00=$3E`; IEC SEQ or MD128 ROM |
| `plus4` / `plus4-cart` | `$E000-$EFFF` | `$EE00` | `$EF00` | IEC SEQ or `c264 magic cart` ROM |
| `vic20` / `vic20-p3` | `$A000-$AFFF` | `$AE00` | `$AF00` | UltiMem SRAM Bank 19 (copies Flash Bank 0 via `$0F00` bounce) / `+3dcr` RAM Bank 6 (`P3_BANK_LEGAL = 6`, pages `$08..$0C` via `p3_read_byte`) |
| `apple2` | `$A400-$B9FF` | `$B200` | `$B300` | ProDOS `LICENSE`, `SOURCE.OFFER` |
| `cx16` / `cx16-cart` | `$A000-$BFFF` | `$AE00` | `$AF00` | Temp HiRAM Bank 24; HostFS/SD or cartridge ROM Banks `32..39` |
| `atari8` / `atari8-cart` | `$E000-$EFFF` | `$EE00` | `$EF00` | DOS 2.5 `LICENSE.TXT`, `SRCOFFER.TXT` or MaxFlash ROM |
| `bbcmaster` | `$A800-$BFFF` | `$B600` | `$B700` | DFS `LICENSE`, `SRCOFFR` (Sideways Bank 4) |
| `cpm` (Z80) | `0x5600-0x69FF` | `z80_state` (BSS) | `cpm_dma_buf` (`0xD080`) | `ovl_legal.ovl` (`1,774 B`) via `MORIA8.DAT` (`BDOS 33`) |
| `cpm8080` (8080) | `0x5600-0x69FF` | `i8080_state` (BSS) | `cpm_dma_buf` (`0xD080`) | `ovl_legal.ovl` (`1,505 B`) via `MORIA8.DAT` (`BDOS 33`) |

## Cross-Platform Version & System Info View (2026-11-20)

`LegalOverlay` (`LEGALUI`) now hosts both License/Source viewing and the
cross-platform Version / System Info modal (Issue #25) without adding any
separate overlay file or consuming cache slots:

- **Workspace expansion:** `legal_zp_save` moved from `LEGAL_BASE + $600` to
  `LEGAL_BASE + $e00` (`platforms/shared/legal_entry.s`, `LEGAL_ZP_SNAPSHOT_BASE = $02`),
  and `legal_input_cache` moved from `LEGAL_BASE + $700` to `LEGAL_BASE + $f00`
  (`core/6502/ui_legal.s`), giving `LEGALUI` code `3,584 B` (`+$000..+$DFF`) inside
  each existing overlay window while preserving `<= LEGAL_LIMIT` assertions across
  all 8 6502 ports and 6 cartridge builders (including VIC-20 UltiMem Bank 19 `$A000-$AFFF`, `legal_zp_save = $AE00`, `legal_input_cache = $AF00`, and Penultimate+3dcr). Linked 6502 `legalui` sizes range from `1,915 B` (Plus/4 cart) to `2,425 B` (C64 disk), leaving `1,159–1,669 B` free below `+$E00`.
- **Dual entry & keymap:** `CMD_VERSION` (`$24`) is mapped to both `v` (`$56`)
  and `SHIFT+V` (`$d6`) in `core/6502/input_tables.s` (plus Atari 8-bit `Shift+HELP`
  `$93` in `platforms/atari8/input.s`). Gameplay `cmd_show_version_view`
  (`core/6502/ui_help_command.s`) invokes `tramp_ui_sysinfo_display` (sets resident
  `legal_entry_mode = 1` and falls through via `BIT abs` `$2c`), whereas Title
  `A)bout` and Help `L` invoke `tramp_ui_legal_display` (`legal_entry_mode = 0`).
  Inside `legal_menu_wait`, `3`, `v`, or `SHIFT+V` also opens System Info
  (`legal_choices`: `"1 License  2 Source  3 Info  Q Back"`).
- **HAL separation & ZP immutability:** `core/6502/ui_legal_sysinfo.s` contains zero
  hardware/chip/platform conditionals (`make check-hal-boundaries` compliant)
  and reads live session telemetry (`zp_turn_lo/hi`, `zp_player_dlvl`,
  `zp_mon_count`, `zp_item_count`, `zp_game_flags`, `zp_rng_0..3`) strictly from
  `legal_zp_save` so live ZP, RNG state, and `LegalRestore()` remain untouched.
  Each 6502 port provides `platforms/*/legal_sysinfo.s` for platform ID, build media,
  ROM/KERNAL/MOS/video detection, memory/REU/HiRAM, mapped drives/disk mode, and
  `hal_storage_diag_*` Last I/O status.
- **CP/M 2.2 (Z80 & Intel 8080) parallel implementations:**
  `platforms/z80/cpm/ovl_legal.asm` (`1,774` B) and
  `platforms/8080/cpm/ovl_legal.asm` (`1,505` B in the `0x5600–0x69FF` overlay
  window) serve both `LICENSE` / `SOURCE-OFFER` (streamed via `BDOS 33` from
  `MORIA8.DAT` slots `DAT_ID_LICENSE` / `DAT_ID_SRCOFFR`) and CP/M System Info
  (`3` / `v` / `V`, reporting TPA top, ADM-3A/ANSI terminal mode, drives,
  `MORIA8.DAT` TOC slots, and session telemetry from `z80_state` / `i8080_state` +
  BSS). Packaging builds also ship CRLF `LICENSE`/`SOURCE-OFFER` in
  `moria8-cpm.zip` / `moria8-cpm8080.zip` and `LICENSE.TXT`/`SRCOFFR.TXT` on the
  `.dsk`/`.d71` images (`make testcpm`, `make testcpm8080`, `make -j8 -O test`).
- **Resident budget note:** Moving `legal_filename_lo/hi/len` (`6 B`) into
  `.segment LegalOverlay` in C128 and Plus/4 `legal.s` keeps C128 disk `Default`
  at `64 B` free (`$AEC0 <= $AF00`).
