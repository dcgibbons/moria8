# Moria8 CP/M 2.2 Intel 8080 (`platforms/8080/cpm/` & `core/8080/`) Port — Architecture & Execution Plan

> [!NOTE]
> **Status: M0–M5 Complete.** This parallel port (`cpm8080`) targets
> Intel 8080 / 8080A CP/M 2.2 systems (IMSAI 8080, MITS Altair 8800, S-100)
> while keeping the existing CP/M 2.2 Z80 port (`platforms/z80/cpm/` and
> `core/z80/`) completely intact. Authoritative memory bounds and runtime
> invariants live in [`docs/CPM8080_MEMORY_CONTRACT.md`](CPM8080_MEMORY_CONTRACT.md).

---

## 1. Design Decisions Summary

| Axis | Decision | Rationale |
| --- | --- | --- |
| **Target Hardware & OS** | **CP/M 2.2 on Intel 8080 / 8080A** with **52 KB minimum TPA (`0x0100–0xD0FF`, BDOS vector ≥ `0xD100`)** | Fits 60K–64K IMSAI 8080, Altair 8800, and S-100 CP/M 2.2 systems with zero bank-switching hardware assumptions (and remains forward-compatible with Z80 CP/M machines). |
| **ISA & Assembler** | **Pure Intel 8080 subset (244 documented opcodes)** in `core/8080/` and `platforms/8080/cpm/`, assembled with **`sjasmplus` v1.24.0** (`0xNN` hex syntax, `DEVICE NOSLOT64K`) | Enforced both statically by `platforms/8080/cpm/check_memory_contract.py` and dynamically by `tools/cpm_runner --cpu 8080`. Zero `JR`, `DJNZ`, `IX`/`IY`, `EXX`, `EX AF,AF'`, `LDIR`/`LDDR`/`CPIR`, `BIT`/`SET`/`RES`, `CB` shifts, `SBC`/`ADC HL`, `NEG`, `LD A,R`, or extended 16-bit `LD BC/DE/SP,(nn)`. |
| **Absorbing 8080 Code Growth** | Keep `BDOS_MIN_TOP = 0xD100` (`52 KB` TPA); use tiny resident helpers (`core/8080/cpu_helpers.asm`), evict cold resident code into overlays, and split tight overlays into spare `MORIA8.DAT` TOC slots (`25..40`) | Replacing Z80-only instructions with 8080 sequences expands code by ~2.5–3.5 KB; spare `'M8CP'` TOC slots (`25..40`) and cold-code eviction avoid raising the 52 KB TPA floor. |
| **Build & Dual Verification** | `platforms/8080/cpm/Makefile` outputting into `build/cpm8080/`; **`tools/cpm_runner --cpu 8080`** (strict illegal-opcode trap) + **`z80pack` `cpmsim` in 8080 mode** via `tools/ensure_z80pack.sh` | `cpm_runner --cpu 8080` provides fast deterministic CI, 64 KB RAM/ABI inspection, and hard-faults on any Z80 opcode leak; `z80pack` `cpmsim` validates authentic Digital Research CP/M 2.2 BDOS/BIOS + 8″ SSSD `.dsk` boot parity. |
| **Display Geometry & Mode** | **`80 × 24` ADM-3A (default `/A`) or VT100/ANSI (`/V` 16-color SGR, `/M` mono; runtime `M` / `=`)**, **`198 × 66` dungeon map (`13,068` B)** | Dirty-cell shadow diffing minimizes serial baud traffic at 2400–9600 baud on S-100 serial terminals. |
| **Character Encoding** | **Pure 7-bit ASCII (`0x20–0x7E`)** internally across strings, Huffman corpus, catalogs, and shadow buffers | Native ASCII across ADM-3A, VT100/ANSI, and vintage serial CRTs. |
| **Input & Arrow Keys** | **`BDOS 6` (`C_RAWIO`, `E = 0xFF` poll only)** + bounded CSI (`ESC [`) / SS3 (`ESC O`) disambiguation (`ESC_CSI_POLL_ITERS = 255`) + 1-byte `abi_esc_pending` | Avoids CP/M 3-only `E = 0xFE`/`0xFD` so authentic CP/M 2.2 never prints garbage. |
| **RNG & Audio** | **BDOS vector + 32-bit `BDOS 6` idle-poll counter** Xorshift32 PRNG (`core/8080/rng.asm`); **ASCII `BEL` (`0x07`)** | Intel 8080 has no `R` refresh register (`LD A, R`); entropy comes from startup BDOS vector + blocking keypress poll counts. |
| **Overlays & Packed Assets** | **Shared `5,120` B (`40 × 128` B) overlay window (`0x5600–0x69FF`)** + single random-access **`MORIA8.DAT`** (`BDOS 33` `F_READRAND`, `'M8CP'` TOC up to `41` slots) | Eliminates CP/M directory bloat and allows O(1) random-record seeks on 8″ SSSD floppies. |
| **Distribution & Save Parity** | `SAVE_PLATFORM_ID = 0x09` (Save Format V3 + V2 read-compat) and `moria8-cpm8080.zip` + 8″ SSSD `.dsk` (`moria8-cpm8080-8inch.dsk`) | Complete in M2–M5; `109/243` free blocks (`111,616` B) remain on the 8″ SSSD floppy for saves & hiscores |

---

## 2. Memory & Overlay Architecture (52 KB TPA)

```text
0x0000–0x00FF   CP/M Page Zero (0x0000 warm boot, 0x0005 BDOS >= 0xD100, 0x0080 CLI tail)
0x0100–0x55FF   MORIA8.COM Resident Code & RO Data (21,760 B max)
0x5600–0x69FF   OVL_WINDOW_BASE (5,120 B = 40 x 128 B records, ORG 0x5600)
0x6A00–0x8BFF   Resident BSS (8,704 B max; starts with 64 B i8080_state 'M880' at 0x6A00)
0x8C00–0x8DFF   Stack (512 B, SP=0x8E00, 4 B canary 'M8SK' at 0x8C00..0x8C03)
0x8E00–0x957F   cpm_char_shadow (1,920 B; dual-use OVL_GEN scratch in M3+)
0x9580–0x9CFF   cpm_color_shadow (1,920 B)
0x9D00–0xD00B   MAP_BASE (198x66 = 13,068 B; overwrites CCP -> mandatory BDOS 0 exit)
0xD00C–0xD07F   CP/M FCBs (fcb_dat pinned DR=prog+1, fcb_save, fcb_tmp)
0xD080–0xD0FF   cpm_dma_buf (128 B aligned BDOS DMA buffer)
0xD100–0xFFFF   CP/M 2.2 BDOS / BIOS
```

---

## 3. Phased Execution Plan (Milestones M0–M5)

1. **M0 — Contracts, Strict 8080 Runner, Tooling, & Scaffolding (Complete):**
   * Document `docs/CPM8080_PORT_PLAN.md` and `docs/CPM8080_MEMORY_CONTRACT.md`.
   * Add strict Intel 8080 CPU core (`i8080.c`/`i8080.h`, `--cpu 8080`) to `tools/cpm_runner/` trapping all 12 undocumented/Z80-only opcodes (`0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38, 0xCB, 0xD9, 0xDD, 0xED, 0xFD`) and enforcing 8080 flag semantics.
   * Add `cpm8080` to `version.json`, `tools/version_info.py`, and `--port` support to `tools/build_z80_assets.py`.
   * Provision `tools/ensure_z80pack.sh` (pinned `z80pack` `cpmsim` + CP/M 2.2 boot disk).
   * Create `platforms/8080/cpm/memory.inc`, `platforms/8080/cpm/Makefile`, and `platforms/8080/cpm/check_memory_contract.py` with static Intel 8080 source + `.lst` opcode enforcement.
2. **M1 — Boot, BDOS HAL, ADM-3A/ANSI Renderer, CSI Input, RNG, Huffman, & Title/Legal Smoke (Complete):**
   * Implement pure-8080 `core/8080/{defs.inc,state.inc,cpu_helpers.asm,rng.asm,huffman.asm}`.
   * Implement pure-8080 `platforms/8080/cpm/hal/{bdos_io,dat_loader,screen_ansi,input_csi,sound_bel}.asm`.
   * Implement pure-8080 `platforms/8080/cpm/{main,trampolines,ovl_title,ovl_legal}.asm`.
   * Verify via `platforms/8080/cpm/harness_smoke.py` on `cpm_runner --cpu 8080` and real CP/M 2.2 8080 parity test on `z80pack` `cpmsim`.
3. **M2 — Chargen, Town, Stores, Home, & Save Format V3 (Complete):**
   * Port core math, item description/catalog, player core, status bar, viewport, character creation (`ovl_start`), town/stores/Black Market (`ovl_town`), home (`ovl_home`), and Save Format V3 (`SAVE_PLATFORM_ID = 0x09`) + V2 compat (`ovl_storage`).
4. **M3 — Dungeon Generation, LOS/FOV, Exploration, Features, & Modals (Complete):**
   * Port `OVL_GEN`, LOS/lighting, turn/game loop, movement/running, traps/doors/chests (`ovl_actions`, `ovl_chest`), UI/help/death (`ovl_ui`, `ovl_ui_b`, `ovl_help`, `ovl_death`), and modals (`ovl_modal`, `ovl_modal_b`).
5. **M4 — 279 Monsters, Combat, 361 Items, 55 Egos, 62 Spells, & Endgame (Complete):**
   * Port full monster/item catalogs, evicted `OVL_MON_AI`, combat/attacks/casting (`ovl_mon_ext`, `ovl_mon_cast`), item management/effects (`ovl_items`, `ovl_items_eff`, `ovl_items_eff_b`, `ovl_item_mgt`, `ovl_item_mgt_b`), and mage/priest spells (`ovl_spell`, `ovl_spell_eff`, `ovl_spell_eff_b`) across `26` overlays / `32` `MORIA8.DAT` slots (`111,488` B).
6. **M5 — 8″ SSSD `.dsk` Packaging & Full Cross-Platform Regression (Complete):**
   * Add `--port cpm8080` / `--sssd8` output to `tools/make_cpm_disk.py` (`build/moria8-cpm8080.zip` + `256,256` B `build/moria8-cpm8080-8inch.dsk`), wire `cpm8080` into root `Makefile` (`all`, `build`, `disk`, `clean`, `TEST_STAGES`, `BUILD_ARTIFACTS`), pass all `28/28` runtime scenarios (`cpm_runner --cpu 8080` + `z80pack cpmsim -8`), and update `docs/FEATURE_MAP.md` & `docs/CROSS_PLATFORM_STRATEGY.md`.
