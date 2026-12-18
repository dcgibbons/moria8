# Troubleshooting

## Save Format Compatibility

Current builds use **Save Format V3** (`SAVE_VERSION = $23`, `"M8SV"` header
encoding platform, geometry, and monster table size) across all ten active
platforms, and seamlessly upgrade **Save Format V2** (`$22`) files on load.

- **`Unsupported save.`:** Older saves prior to V2 (`< $22`, including Save
  Format V1), saves from newer/incompatible builds (`> $23`), and Save V3
  files belonging to another platform or map geometry are rejected cleanly
  without modifying your current session or disk. Start a new character on a
  fresh or reinitialized save slot.
- **`Save file corrupt!`:** The save stream failed its checksum or structural
  bounds check (for example, an interrupted write, truncated disk image, or a
  legacy V2 cross-geometry save disk mismatch — see below).
- **Cross-geometry saves (`80x48` vs. `198x66`) are NOT compatible:** Save Format
  V3 (`$23`) writes the full active map and active monster table (`80x48` / `32`
  monsters = `7,858` bytes total on **C64, Plus/4, VIC-20, and Atari 8-bit**;
  `198x66` / `48` monsters = `17,356` bytes total on **C128, Apple IIe,
  Commander X16, BBC Master 128, CP/M 2.2 Z80, and CP/M 2.2 Intel 8080**; legacy
  V2 was `17,164` bytes). **Never share save disks between `80x48` and
  `198x66` machines:**
  - Save V3 (`"M8SV"`) encodes platform, layout, and `MAX_MONSTERS` in its
    header, so cross-platform/cross-geometry V3 saves are rejected up front with
    **`Unsupported save.`**.
  - On legacy Save V2 (`$22`) disks only, C64 (`80x48`) and C128 (`198x66`)
    shared the `"MORIA01"` V2 header and Commodore filenames (`MORIA8.ID`,
    `THE.GAME`–`THE.GAME4`), so loading a legacy V2 C64 save in C128 (or vice
    versa) passes the header check and fails mid-stream with
    **`Save file corrupt!`**. Plus/4 V2 (`"MORIA+4"`) and V3 (`"M8SV"`) reject
    other platforms immediately with **`Unsupported save.`**.
  - Legacy Save V2 (`$22`) files from the same platform/geometry upgrade
    automatically in memory when loaded and are written back in Save Format V3
    (`$23`) on your next save.
  - Saves *are* bidirectionally compatible between each platform's own disk and
    cartridge editions (e.g. C64 `.d64` ↔ `.crt`, C128 `.d71`/`.d81`/`.d64` ↔
    `.crt`, Plus/4 `.d64` ↔ `.crt`, VIC-20 UltiMem IEC `.d64` ↔
    Penultimate+3dcr `.d64`, Commander X16 `.zip`/HostFS ↔ `.crt`, and Atari
    8-bit `.atr` ↔ `.car`).

## Cartridge Media & Saves

The six cartridge releases (`moria8-c64.crt`, `moria8-c128.crt`,
`moria8-plus4.crt`, `moria8-vic20.crt`, `moria8-cx16.crt`, `moria8-atari8.car`)
load resident code, overlays, and monster/item catalogs directly from read-only
cartridge ROM, so no program disk swaps are needed during play. VIC-20 UltiMem
also provides built-in writable Flash save slots; the other cartridges (and
optional VIC-20 disk saves) require writable storage configured in **`D)isk Setup`**
on the title screen:

- **C64 / C128 / Plus/4 cartridges:** Attach a separate writable `.d64`/`.d71`/
  `.d81` disk (devices 8–11) and initialize it with `D)isk Setup`.
- **VIC-20 UltiMem `.crt`:** Save directly to built-in UltiMem Flash slots, or
  switch to an attached writable `.d64` drive (`8`–`11`) in `D)isk Setup`.
- **Atari 8-bit AtariMax `.car`:** `D)isk Setup` shows `Program: Cartridge`
  and `1) Use D1: for saves` (or `2) Pick save drive` for `D1:`–`D4:`). Attach
  a writable DOS 2.5 `.atr` save disk (do not leave a Program Disk containing
  `TITLE.DAT` in the save drive).
- **Commander X16 `.crt`:** Attach an SD card or pass `-fsroot <dir>` in
  `x16emu` for writable save storage on device 8–11.

## Commodore VIC-20 (UltiMem & Penultimate+3dcr)

- **UltiMem 8 MB (`moria8-vic20.crt`, `moria8-vic20.zip`):** Boots directly into
  hybrid `24×24` color gameplay / `40×24` bitmap menus without a disk drive.
  Saves default to UltiMem writable Flash slots (`1`–`4`); if using optional
  IEC `.d64` saves via `D)isk Setup`, attach a separate formatted disk on
  devices `8`–`11`. Under VICE `xvic`, pass `-umwriteback` so Flash saves and
  Hall of Fame updates are written back to your `.crt` file on exit.
- **Penultimate+3dcr 280K (`moria8-vic20-p3.d64`, `moria8-vic20-p3.zip`):**
  Requires a Penultimate+3dcr (or compatible `280 KB` banked RAM expansion at
  `$9806`) and streams bank bundles (`M8B0`–`M8B6`) from SD2IEC or 1541:
  1. Copy `MORIA8.PRG` and `M8B0.PRG`–`M8B6.PRG` into an SD folder (or mount
     `moria8-vic20-p3.d64`).
  2. In the Penultimate+3dcr boot menu, press **`R`** until RAM is set to
     **`280K BASIC`** — booting in stock or `35K` RAM mode instead of
     `280K BASIC` will fail to load the `M8B0`–`M8B6` banks.
  3. Enter the folder (`@CD:MORIA8` or `@CD:MORIA8-VIC20-P3.D64`) and run
     `LOAD"MORIA8",8` (or `/MORIA8`), then `RUN`.
  4. Do not attempt to save onto the program disk; attach a separate writable
     save disk or `.d64` on devices `8`–`11` and configure it in `D)isk Setup`.

## Apple IIe Storage Errors

The Apple IIe port reports ProDOS MLI errors through its storage status
mapping (`platforms/apple2/storage_mli.s`): write-protected media, disk
full, and wrong-media verdicts are shown as friendly status text, and the
boot loader halts with the MLI error code in the top-left screen cell if
`MORIA8.PAK` cannot be opened or read. Save-media rejection alternates
with the insert-save prompt and cancels back to the menu with `Q` or ESC.

## Commander X16 Storage

The Commander X16 port uses KERNAL storage (`program_device` and `save_device`
default to device `8`; `D)isk Setup` supports selecting devices `8`–`11`).
Overlays, catalogs, and auxiliary data preload into banked HiRAM at boot, so
runtime disk reads occur only for save/load and high scores.

- **`Drive not found.`:** `D)isk Setup` only accepts IEC/HostFS device numbers
  `8`–`11`.
- **SD card installation:** Extract `build/moria8-cx16.zip` into a dedicated
  subfolder on your SD card (e.g. `MORIA8/`) rather than the SD root so you do
  not overwrite an existing root `AUTOBOOT.X16` launcher. From BASIC, run
  `DOS"CD:MORIA8"` then `BOOT` (or `LOAD"MORIA8.PRG"` and `RUN`).
- **CX16 WebEmulator:** Upload `moria8-cx16.zip` directly; it includes
  `manifest.json` (`512` KB RAM, `MORIA8.PRG`).
- **`Missing program file` / launch setup:** When launching `build/moria8-cx16.zip`
  in `x16emu` or on an SD card, ensure companion overlays and catalogs are on the
  selected program device (`-fsroot <extracted_dir>` in `x16emu`); if a required
  preload file is missing, Moria8 prompts to check the program drive and press
  any key to retry instead of hanging silently.

## Atari 8-bit (`800XL` / `130XE`) Storage Errors

The Atari 8-bit disk port uses direct OS `SIOV` sector I/O (`D1:`–`D4:`) on
Enhanced Density DOS 2.5 `.atr` images. The `130XE` automatically caches
overlays, monster tiers, and title art in extended RAM (`PORTB`), while a
`64 KB` `800XL`/`65XE` streams overlays and tiers from `D1:` on demand.

- **`Program disk cannot hold saves.`:** Moria8 refuses to write saves or
  markers onto any disk containing `TITLE.DAT`. Use a separate `.atr` save disk
  in `D2:`–`D4:` (or swap disks in `D1:` in 1-drive mode). If a required boot
  or overlay asset such as `ATARI.BNK` cannot be read, Moria8 prompts you to
  insert the program disk in `D1:` and retries cleanly.
- **`No Save Disk marker found.` / `Initialize this disk? (Y/N)`:** The
  selected save disk lacks the `MORIA8.ID` (`M8SAVE`) DOS 2.5 marker; press `Y`
  to initialize it with `MORIA8.ID`, `HISCORE.DAT`, and `SAVE0..3.SAV`.
- **`Disk error.`:** `SIOV` reported a drive timeout, write-protect tab, or I/O
  error on the target drive. Check that the `.atr` save disk is writable and
  attached to the selected drive.

## Acorn BBC Master 128 Storage & Boot Errors

The BBC Master 128 port uses Acorn DFS (`:0`–`:3`) via `OSFILE`/`OSGBPB`
protected by `BRKV`.

- **`!` at boot:** `MORIA8` (`!BOOT` / `*RUN MORIA8`) prints `!` and halts if
  `MORIA8.PAK` (`MORIA8P` on DFS) cannot be opened or read during initial RAM
  preloading. Confirm `moria8-bbcmaster.ssd` is mounted in `:0` and booted with
  `*EXEC !BOOT` (or `SHIFT+BREAK`).
- **`Program disk cannot hold saves.`:** Moria8 refuses to write onto any DFS
  disk containing `TITLE`. Use a separate `.ssd` save disk in `:1`–`:3` (or
  swap in `:0` in 1-drive mode).
- **`No Save Disk marker found.` / `Initialize this disk? (Y/N)`:** The
  selected save disk lacks the `MORIAID` (`M8SAVE`) marker; press `Y` to
  initialize it.
- **`Disk error.`:** Acorn DFS raised a `BRK` disk fault (drive not ready,
  write-protected, or disk full) during save, load, or disk initialization.

## CP/M 2.2 (Z80 & Intel 8080) Boot, Terminal & Storage Errors

The CP/M 2.2 (Z80 and Intel 8080) ports both run inside a flat 52 KB minimum TPA
(`0x0100–0xD0FF`) using `MORIA8.COM` and `'M8CP'` container `MORIA8.DAT`, and
save via `BDOS 20/21/23` (`SAVE0.SAV`–`SAVE3.SAV` and `HISCORE.DAT` on
`A:`–`P:`).

- **`Insufficient TPA: requires 52K (0xD100+).`:** `LD HL, (0x0006)` (`cpm`) /
  `LHLD 0x0006` (`cpm8080`) reported a BDOS base below `0xD100`. Run on a CP/M
  2.2 / CP/M Plus system with at least 52 KB free TPA (`MORIA8.COM` exits cleanly
  without clobbering CCP).
- **`Error: MORIA8.DAT missing or invalid.`:** `MORIA8.DAT` could not be
  opened on the launch drive/user area or failed the `'M8CP'` container check.
  Keep `MORIA8.COM` and `MORIA8.DAT` together in the same drive and user area.
- **Garbled display or raw `ESC` sequences:** By default, CP/M launches in
  **ADM-3A** monochrome mode (`/A`). Launch `MORIA8 /V` for VT100/ANSI 16-color
  or `MORIA8 /M` for VT100/ANSI monochrome, or cycle modes at runtime with Title
  `M` or in-game `=`.
- **`Drive is not ready.`:** BIOS `SELDSK` probe or `BDOS 13` reset detected an
  unmounted or non-ready CP/M drive `A:`–`P:`. Mount valid media or choose a
  different drive in `D)isk Setup`.
- **`Disk is full.`:** Directory or data extent exhaustion aborted the atomic
  `.TMP` save write before rename; your previous `SAVE<n>.SAV` remains intact.
- **`Save file not found.` / `Unsupported save.` / `Save file corrupt!` /
  `Disk error!`:** Save slot is empty (`not found`), pre-`$22`, `>$23`, or wrong
  platform/geometry header (`Unsupported`), checksum/bounds mismatch (`corrupt`,
  e.g. loading a legacy V2 `80x48` 40-column save), or a BDOS read/write/rename
  failure (`Disk error!`).

## Commodore I/O Errors

Moria8 storage failures can come from two places:

- The Commodore DOS status returned by the drive command channel.
- The KERNAL status byte (`$ST`) plus a Moria8 phase byte that identifies which
  storage step failed.

The current compact messages preserve diagnostic data. They are not the final
friendly text design.

### Current Display Forms

| Message form | Meaning |
| --- | --- |
| `Disk error! 74` | The drive returned Commodore DOS status code `74`. |
| `Disk code $00 phase $83` | The drive did not report a DOS error, but Moria8 failed during phase `$83`. |
| `Disk ST $xx phase $yy` | KERNAL `$ST` was nonzero during phase `$yy`. |
| `Wrong Save Disk.` | The disk responded, but the Moria8 save marker was missing or did not match. |
| `Need Save Disk.` | Disk Setup has not selected or validated save media for this session. |

### Commodore DOS Codes

These are the high-value drive status codes currently worth mapping to friendlier
text first.

| Code | Meaning | Useful player text |
| --- | --- | --- |
| `00` | OK | Not a drive failure by itself. Check the Moria8 phase. |
| `26` | Write protect on | Disk is write-protected. Use a writable disk. |
| `62` | File not found | Save file or marker was not found. Check the save disk. |
| `72` | Disk full | Disk is full. Use another save disk. |
| `74` | Drive not ready | Drive is not ready. Insert/attach a disk and check the drive. |

### Moria8 Storage Phases

Phase bytes are Moria8 diagnostics, not Commodore DOS status codes.

| Phase | Context |
| --- | --- |
| `$81` | Save marker open/check start failed. |
| `$82` | Save marker input channel setup failed. |
| `$83` | Save marker read/compare failed. |
| `$92` | Save marker create/open failed. |
| `$93` | Save marker output channel setup failed. |
| `$94` | Save marker write failed. |
| `$95` | Save marker close failed. |
| `$96` | Save marker DOS status check failed. |
| `$97` | Save marker scratch/delete failed. |
| `$a1` | Save file open failed. |
| `$a2` | Save file output channel setup failed. |
| `$a3` | Save file write failed. |
| `$b1` | Save file load/open failed. |
| `$b2` | Save file input channel setup failed. |
| `$b3` | Save file read failed. |
| `$c1` | High-score load failed. |
| `$c2` | High-score save failed. |
