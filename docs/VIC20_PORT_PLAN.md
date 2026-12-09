# Moria8 Commodore VIC-20 (`UltiMem 512 KB`, `platforms/commodore/vic20/`) Port — Architecture & Execution Plan

This document specifies the architecture and execution plan for the Commodore
VIC-20 (`UltiMem 512 KB`, `platforms/commodore/vic20/`) port of Moria8. Where
`RAM123`/`BLK1..3`/`BLK5` bounds, `UltiMem` `$9FF0-$9FFF` registers, VIC-I
(`6560`/`6561`) `$1000-$1FFF` bitmap ownership, or zero-page/KERNAL/Flash rules
are concerned, `docs/VIC20_MEMORY_CONTRACT.md` is authoritative.

---

## 1. Design Decisions Summary (Locked In)

| Axis | Decision | Rationale |
| --- | --- | --- |
| **Target Hardware & Cartridge** | Stock unexpanded **Commodore VIC-20 (`MOS 6502`, `6560` NTSC / `6561` PAL)** with **`UltiMem 512 KB` (`cartconv -t um`, `xvic -cartcrt`)**: independent per-block `8 KB` banking across `RAM123`, `BLK1..3`, and `BLK5` (`512 KB` Flash + `1 MB` SRAM) | Upgrades any unexpanded `5 KB` VIC-20 with zero external RAM packs, runs on real UltiMem, MiSTer FPGA, and `xvic`, and accommodates full `core/6502/` parity plus multi-slot on-cartridge Flash saves cleanly. |
| **40-Column `160×192` VIC-I Bitmap (`40×24` Everywhere)** | VIC-I double-height mode (`$9005=$CC`, `$9002=$14` [bit 7=0], `$9003=$19`, auto-centered NTSC/PAL): `$1000-$10EF` (`240` B Matrix `$10..$FF`) + **`$1100-$1FFF` (`3,840` B = `160×192` bitmap)** + `$9400-$94EF` Color RAM | Full `40×24` grid with a **128-glyph C64-screen-code-ordered `3×7`-in-`4×8` roguelike font** (`font_4x8_left`/`right`, zero text truncation per Rule 2, reuses shared 40-col `TITLE` art). |
| **Viewport, Layout & Color** | **Layout 1 (`80×48` map, `32` monsters, `8` rooms, Save V3 `7,858` B, `platform_id = 10`)**; **`38×18` dungeon viewport** (`Rows 2–19`) aligned to `8×16` cells between 2-row Message Bar (`Rows 0–1`) and Input+3-Row HUD (`Rows 20–23`); priority-arbitrated `2×2` cell colors + runtime **Monochrome toggle** (`=` / Title `M`) | Aligning Message Bar (`Cell Row 0`), `38×18` Viewport (`Cell Rows 1..9`), and Input/HUD (`Cell Rows 10..11`) eliminates Color RAM bleed between regions while offering crisp monochrome mode for composite CRTs. |
| **Dual Persistence (`UltiMem` Flash + IEC `.d64`)** | **Diskless default:** 4 Save V3 slots (`Sectors 3..6`) + `HALL.OF.FAME` (`Sector 7`) in `UltiMem` Flash (`-ultimemwriteback`). **Optional IEC:** `Devices 8–11` `.d64` Save Disk via Disk Setup (`D`) reusing `platforms/commodore/common/` with zero program-disk swaps | Works 100% diskless out of the box on bare cartridge hardware while preserving full 1541 / SD2IEC floppy save compatibility. |
| **Input, 4-Voice Audio & Verification** | Standard Moria8 keyboard (`GETIN` `$FFE4`, `KEYD` `$0277`, `NDX` `$C6`); all **10 SFX** on 4-voice VIC-I (`$900A–$900E` + `$9004` raster pacing); verified via `make testvic20` (`xvic -remotemonitor`) and `make playtest-tour PORT=vic20` | Reuses existing VICE binary/remote monitor and `playtest` infrastructure with zero external ROM dependencies; ships `build/moria8-vic20.crt` + `build/moria8-vic20.zip` (Rule 7 `LICENSE` & `SOURCE-OFFER`). |

---

## 2. Implementation Phases

0. **Phase 0 — Toolchain & Authoritative Docs:** `make tools-ready`, updated contract/plan docs, `version.json`, `make_version_include.py`, `data/save_schema.json` (`platform_id = 10`), `check_save_schema.py`.
1. **Phase 1 — Asset & Cartridge Tools + Static Linter Wiring:** `tools/make_vic20_assets.py` (128-glyph `4×8` font), `tools/make_vic20_ultimem.py` (`512 KB` `.bin` + `cartconv -t um` `.crt` + `.zip`), and `tools/check_*.py` / `trampoline_manifest.py` wiring.
2. **Phase 2 — UltiMem Flash Probe, Cold Boot, & `40×24` HAL:** Verify JEDEC Flash protocol & `-ultimemwriteback` in `xvic` first; implement `hal/`, `memory.s`, `memory_bank.s`, `boot.s`, `screen.s` (NTSC/PAL auto-centering, `vic_char_shadow` at `$0600`, `4×8` blitter, monochrome toggle), `input.s`, `sound.s`.
3. **Phase 3 — Full Core Assembly, Overlays, Catalogs, & `38×18` Renderer:** `dungeon_render.s`, `monster_catalog_vic20.s`, `item_cat_vic20.s`, `legal.s`, `title_data.s`, `main.s`, `Makefile` (`buildvic20` / `cartridgevic20`), SRAM shadow-bank execution (`4..21`) + `VIC_SRAM_RECALL` (`24`).
4. **Phase 4 — Dual Persistence Backend:** `storage_flash.s` (dedicated 64 KB Sectors `3..7` + `VIC_SRAM_SAVEBUF` Bank `25` staging) + `storage_iec.s` / `storage.s` (optional IEC `.d64` via `D`).
5. **Phase 5 — Contract Checker & `xvic` Smoke Suite:** `check_memory_contract.py --selftest`, `harness_smoke.py` (10 `xvic` scenarios covering NTSC/PAL, mono toggle, legal, town/stores, modals, dungeon/combat/magic, Flash save/hiscore round-trip, IEC `.d64` + absent-drive check), `make testvic20`.
6. **Phase 6 — `playtest` Integration & Final Verification:** Wire `vic20` in `playtest/moria_playtest/ports.py`, update `docs/FEATURE_MAP.md`, and pass static checks, `make testvic20`, and `make playtest-tour PORT=vic20`.
