# Release Notes for Moria8 v2.1.0

Moria8 v2.1.0 expands to **10 classic 8-bit targets** — adding the **Commodore VIC-20** (UltiMem 8 MB and Penultimate+3dcr 280K) and **CP/M 2.2** (both **Z80** and **Intel 8080** editions) — introduces in-game **Quick-Save (`Shift+S`)**, **Save Format v3** with automatic v2.0.0 save upgrades, a browser-playable **Commander X16** online edition at [play.moria8.org](https://play.moria8.org/), and major combat, audio, and hardware improvements across existing machines.

## What's New in v2.1.0

### New Platforms

- **Commodore VIC-20 (`80x48` map, hybrid 24-column color dungeon view + 40-column menus):**
  - **UltiMem 8 MB (`moria8-vic20-v2.1.0.crt`, `moria8-vic20-v2.1.0.zip`):** Instant-boot cartridge with built-in writable Flash save slots so you can play and save without a floppy drive, plus optional 1541/SD2IEC disk saves.
  - **Penultimate+3dcr 280K (`moria8-vic20-p3-v2.1.0.d64`, `moria8-vic20-p3-v2.1.0.zip`):** 280 KB banked-RAM edition packaged for SD2IEC and 1541 drives.
  - Both VIC-20 editions share the complete item, monster, and spell catalog alongside 4-voice VIC-I sound effects.
- **CP/M 2.2 (Z80 & Intel 8080, `198x66` map, 80-column terminal):**
  - **Z80 (`moria8-cpm-v2.1.0.zip`, `moria8-cpm-kaypro2-v2.1.0.dsk`, `moria8-cpm-kaypro4-v2.1.0.dsk`, `moria8-cpm-c128-v2.1.0.d71`):** Runs on any Z80 CP/M 2.2 or CP/M Plus machine with at least 52 KB TPA, with ready-to-boot images for Kaypro II, Kaypro 4, and Commodore 128 CP/M.
  - **Intel 8080 (`moria8-cpm8080-v2.1.0.zip`, `moria8-cpm8080-8inch-v2.1.0.dsk`):** Built specifically for pure Intel 8080 / 8080A hardware such as the Altair 8800, IMSAI 8080, and S-100 systems, including an IBM 8-inch SSSD disk image.
  - Both CP/M editions default to **ADM-3A** monochrome mode and support **VT100/ANSI** 16-color (`/V`) and monochrome (`/M`) displays (switchable on the title screen with `M` or in-game with `=`), with saves across drives `A:`–`P:`.

### Quick-Save, Save Format v3 & Play Online

- **Quick-Save (`Shift+S`) & Save and Quit (`Ctrl+X`):** Press `Shift+S` in the dungeon or town to save your progress and keep playing. The first time you quick-save, you pick a slot (`1`–`4`); subsequent `Shift+S` presses save straight to that active slot. Saving and quitting to the title menu now uses `Ctrl+X`.
- **Save Format v3 with Automatic v2.0.0 Upgrade:** Save Format v3 updates the save header so incompatible cross-platform or cross-map-size saves are caught right away. Existing **v2.0.0 save files load automatically** and upgrade to v3 the next time you save.
- **Play Online ([play.moria8.org](https://play.moria8.org/)):** Play the Commander X16 80-column cartridge edition directly in your browser with local browser saves, `.zip` save import/export for moving characters to real hardware, mobile touch controls, and aggregate player statistics.

### Gameplay & Combat Improvements

- **48 Active Monsters on 80-Column Systems:** Dungeon monster capacity increases from 32 to 48 on all 80-column (`198x66`) platforms (**Commodore 128**, **Apple II**, **Commander X16**, **Acorn BBC Master 128**, **CP/M Z80**, and **CP/M Intel 8080**).
- **True Elemental Breath Balls:** Dragon and monster breaths now expand as area blasts that can hit nearby creatures, shatter doors (fire and acid), and destroy vulnerable floor or unresisted pack items.
- **Numeric Repeat Prefix (`0`):** Press `0` followed by a count (`1`–`99`) to repeat movement, resting (`5` or `Ctrl+R`), searching (`S`), or directional actions until finished or disturbed.
- **Combat & Quality-of-Life Fixes:**
  - Haste and slow effects now track independently instead of canceling one another awkwardly.
  - Improved high-level melee, ranged, and throwing accuracy, plus accurate `18/xx` equipment stat bonuses and stat-drain recovery.
  - Fixed Rogue spell learning stopping at 12 spells instead of all 13 (restoring access to `Identify`), and fixed a curse-weapon message corruption bug on 6502 ports.
  - Classic monster distance and armor-class scaling, lit-doorway and corridor lighting fixes, and a subtle bottom-right busy spinner during slower operations.

### Platform Enhancements

- **Commodore 128:** Automatic detection and caching for **256 KB RAM** and **64 KB VDC** upgrades, faster VDC scrolling, infravision range fix, and stability improvements.
- **Commodore Plus/4:** Full raster-paced **TED sound effects** across all game audio cues.
- **Commodore 64:** Improved keyboard handling on MEGA65 Open ROMs.

## Downloads & Media

| Platform | Cartridges | Disks / Archives | Notes |
| -------- | ---------- | ---------------- | ----- |
| **Commodore 64** | `moria8-c64-v2.1.0.crt` | `moria8-c64-v2.1.0.d64` | 1541-compatible D64; CRT recommended on C64 Ultimate & cart adapters |
| **Commodore 128** | `moria8-c128-v2.1.0.crt` | `moria8-c128-v2.1.0.d64`, `moria8-c128-v2.1.0.d71`, `moria8-c128-v2.1.0.d81` | 80-column VDC; auto-caches 256 KB RAM & 64 KB VDC when fitted |
| **Commodore Plus/4** | `moria8-plus4-v2.1.0.crt` | `moria8-plus4-v2.1.0.d64` | 1541 D64 or Magic Cart CRT with TED sound |
| **Commodore VIC-20** | `moria8-vic20-v2.1.0.crt` | `moria8-vic20-v2.1.0.zip`, `moria8-vic20-p3-v2.1.0.d64`, `moria8-vic20-p3-v2.1.0.zip` | UltiMem 8 MB CRT/ZIP (built-in Flash saves) or Penultimate+3dcr 280K D64/ZIP |
| **Apple II** | — | `moria8-apple2-v2.1.0.po` | ProDOS 140 KB 5.25" image (Apple IIe 128K, IIc, IIgs) |
| **Commander X16** | `moria8-cx16-v2.1.0.crt` | `moria8-cx16-v2.1.0.zip` | Extract ZIP into an SD subfolder (`MORIA8/`) or upload to CX16 WebEmulator; or attach 128 KB CRT |
| **Atari 8-bit** | `moria8-atari8-v2.1.0.car` | `moria8-atari8-v2.1.0.atr` | 128 KB AtariMax cartridge or DOS 2.5 ATR (64 KB XL/XE + 128 KB 130XE) |
| **Acorn BBC Master 128** | — | `moria8-bbcmaster-v2.1.0.ssd` | Auto-booting DFS `.ssd` (`*EXEC !BOOT` / `Shift+Break`) |
| **CP/M 2.2 (Z80)** | — | `moria8-cpm-v2.1.0.zip`, `moria8-cpm-kaypro2-v2.1.0.dsk`, `moria8-cpm-kaypro4-v2.1.0.dsk`, `moria8-cpm-c128-v2.1.0.d71` | Universal CP/M Z80 bundle + Kaypro II, Kaypro 4, and C128 CP/M disk images (`>= 52 KB` TPA) |
| **CP/M 2.2 (Intel 8080)** | — | `moria8-cpm8080-v2.1.0.zip`, `moria8-cpm8080-8inch-v2.1.0.dsk` | Universal Intel 8080 bundle + IBM 8" SSSD disk (`>= 52 KB` TPA) |

For cartridge mounting, drive setup, and emulator launch details, see the [Player Manual](../MANUAL.md) and [Troubleshooting Guide](../TROUBLESHOOTING.md).

### System Requirements Summary

- **Commodore 64 / 128 / Plus/4:** Stock RAM supported; optional 17xx/REU RAM expansion used on C64 and 256 KB RAM / 64 KB VDC used on C128 when present; real 1541/1571/1581, SD2IEC, C64 Ultimate / 1541 Ultimate II+, or VICE 3.10+.
- **Commodore VIC-20:** Unexpanded VIC-20 with either an **UltiMem 8 MB** cartridge or a **Penultimate+3dcr 280K** expansion (with SD2IEC / 1541 disk).
- **Apple II:** Apple IIe with 128K (extended 80-column text card), Apple IIc, or Apple IIgs and one or two ProDOS disk drives.
- **Commander X16:** Commander X16 with 512 KB banked RAM and SD card or HostFS (or `x16emu` / [play.moria8.org](https://play.moria8.org/)).
- **Atari 8-bit:** Atari 800XL / 65XE (64 KB) or 130XE (128 KB) with disk drive / SIO2SD / FujiNet or 128 KB cartridge support.
- **Acorn BBC Master 128:** BBC Master 128 with Shadow/Sideways RAM enabled and DFS floppy / MMFS / GoTek / MAME.
- **CP/M 2.2 (Z80 & Intel 8080):** CP/M 2.2 or CP/M Plus machine with at least **52 KB TPA** and an 80x24 ADM-3A or VT100/ANSI terminal.

### Real Floppy Users

If you want the game on actual 5.25", 3.5", or 8" floppy media:

- **Commodore (1541 / 1571 / 1581):** Mount the disk image on SD2IEC / C64 Ultimate / 1541 Ultimate II+ and copy with DraCopy, Maverick, or CBM Command, or write directly from Mac/PC with OpenCBM + ZoomFloppy/XUM1541, or via [Greaseweazel](https://github.com/keirf/greaseweazle).
- **Apple II / Atari 8-bit / BBC Master 128 / CP/M:** Transfer `.po` with ADTPro, mount/write `.atr` via RespeQt/AtariSIO/FujiNet, or write `.ssd`/CP/M `.dsk` floppies with [Greaseweazel](https://github.com/keirf/greaseweazle) or `22disk`/CP/M disk utilities.

#### Interested in Buying a Floppy Distribution?

If you'd like to support this effort, or would just like to have a real floppy made for you, visit this [Google Form](https://forms.gle/aVDEXfVxjjsaLFNm6) to indicate interest.

## Save Media & Restrictions

1. **v2.0.0 saves upgrade automatically:** Existing Save Format v2 files from v2.0.0 load seamlessly and upgrade to Save Format v3 on your next save. Saves from v1.x remain unsupported.
2. **Keep 40-column (`80x48`) and 80-column (`198x66`) save disks separate:** Saves are not compatible between `80x48` targets (C64, Plus/4, VIC-20, Atari 8-bit) and `198x66` targets (C128, Apple II, Commander X16, BBC Master 128, CP/M). Saves *are* interchangeable between disk and cartridge editions of the same platform.
3. **Quick-Save vs. Save & Quit:** Press `Shift+S` to save and continue playing in place, or `Ctrl+X` to save to a chosen slot (`1`–`4`) and return to the title menu.
4. **Separate save media:** On floppy-based 6502 ports, program media cannot hold saves — use `D)isk Setup` (title menu) or your first `Shift+S` to select and initialize a separate save disk (`4` save slots per save disk/volume). On VIC-20 UltiMem, you can save directly to built-in Flash or configure an optional disk drive; on CP/M and Commander X16 HostFS/SD, saves can share the launch drive or target another mounted drive.
5. **Diagnostic error text:** Unusual I/O failures display compact status codes; include the exact text if reporting an issue.

## What's New in Earlier Releases

See the [v2.0.0 release notes](release_notes-v2.0.0.md) for the Commander X16, Atari 8-bit, and BBC Master 128 launch and earlier history.
