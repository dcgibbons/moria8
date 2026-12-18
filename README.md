# Moria8

Moria8 is a port of the classic roguelike game, Moria, for 8-bit platforms
written in platform-specific assembly. It targets the Commodore 64, Plus/4,
128, and VIC-20 (UltiMem 8 MB / Penultimate+3dcr 280K) systems,
the Apple II, the Commander X16, Atari 8-bit systems, the Acorn BBC Master 128,
CP/M 2.2 Z80 systems, and CP/M 2.2 Intel 8080 systems
(Altair 8800 / IMSAI 8080 / `z80pack`).

Visit **[moria8.org](https://moria8.org)** for downloads, guides, the monster
compendium, and platform gameplay previews.

![Animated GIF of Commodore 64 Play Testing](docs/assets/moria8-c64-gameplay-1.gif)

## Port Status

| Platform | Status | Download |
| -------- | ------ | -------- |
| Commodore 64 (C64) | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-c64-v2.1.0.crt](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c64-v2.1.0.crt) (Cartridge) · [moria8-c64-v2.1.0.d64](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c64-v2.1.0.d64) |
| Commodore 128 (C128) | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-c128-v2.1.0.crt](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c128-v2.1.0.crt) (Cartridge) · [moria8-c128-v2.1.0.d64](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c128-v2.1.0.d64) · [moria8-c128-v2.1.0.d71](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c128-v2.1.0.d71) · [moria8-c128-v2.1.0.d81](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-c128-v2.1.0.d81) |
| Commodore Plus/4 | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-plus4-v2.1.0.crt](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-plus4-v2.1.0.crt) (Cartridge) · [moria8-plus4-v2.1.0.d64](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-plus4-v2.1.0.d64) |
| Commodore VIC-20 | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-vic20-v2.1.0.crt](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-vic20-v2.1.0.crt) (UltiMem Cartridge) · [moria8-vic20-v2.1.0.zip](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-vic20-v2.1.0.zip) (UltiMem) · [moria8-vic20-p3-v2.1.0.d64](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-vic20-p3-v2.1.0.d64) (Penultimate+3dcr D64) · [moria8-vic20-p3-v2.1.0.zip](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-vic20-p3-v2.1.0.zip) (Penultimate+3dcr ZIP) |
| Apple II | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-apple2-v2.1.0.po](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-apple2-v2.1.0.po) |
| Commander X16 | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-cx16-v2.1.0.zip](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cx16-v2.1.0.zip) (SD / WebEmu) · [moria8-cx16-v2.1.0.crt](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cx16-v2.1.0.crt) (Cartridge) |
| Atari 8-bit | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-atari8-v2.1.0.atr](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-atari8-v2.1.0.atr) · [moria8-atari8-v2.1.0.car](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-atari8-v2.1.0.car) |
| Acorn BBC Master 128 | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-bbcmaster-v2.1.0.ssd](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-bbcmaster-v2.1.0.ssd) |
| CP/M (Z80) | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-cpm-v2.1.0.zip](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm-v2.1.0.zip) (Universal) · [moria8-cpm-kaypro2-v2.1.0.dsk](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm-kaypro2-v2.1.0.dsk) (Kaypro II) · [moria8-cpm-kaypro4-v2.1.0.dsk](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm-kaypro4-v2.1.0.dsk) (Kaypro 4) · [moria8-cpm-c128-v2.1.0.d71](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm-c128-v2.1.0.d71) (C128 CP/M) |
| CP/M (Intel 8080) | Released ([notes](docs/release_notes/release_notes-v2.1.0.md)) | [moria8-cpm8080-v2.1.0.zip](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm8080-v2.1.0.zip) (Universal) · [moria8-cpm8080-8inch-v2.1.0.dsk](https://github.com/dcgibbons/moria8/releases/download/v2.1.0/moria8-cpm8080-8inch-v2.1.0.dsk) (8″ SSSD) |
| Commodore PET | Unlikely | |
| MSX | Planned | |
| Nintendo Entertainment System | Planned | |
| ZX Spectrum | Planned | |

Release notes describe the current feature set, known limits, and
platform-specific behavior for each target.

See the [Cross Platform Strategy](docs/CROSS_PLATFORM_STRATEGY.md) for more
details on upcoming ports.

### Real Floppy Users

Want a real floppy disk of Moria8? Please fill out the
[Google Form](https://forms.gle/aVDEXfVxjjsaLFNm6) to indicate interest.

## Building from Source

### Requirements

See the [Build & Dependency Guide](docs/BUILDING.md) for per-host package lists
(Arch Linux, Debian/Ubuntu, macOS) and run `make check-deps`
(`python3 -B tools/check_deps.py` or `gmake check-deps` on macOS) to verify your host
environment up front.

- macOS or Linux host, GNU `make` 4.3+ (`gmake` via Homebrew on macOS), `git`, `curl`, `unzip`, `zip`, `sha256sum`/`shasum`,
  Java 11+ (for Kick Assembler, auto-downloaded and SHA256-pinned into
  `tools/kickass/` unless `KICKASS=/path/to/KickAss.jar` is set), Python 3.10+,
  `iproute2` (Linux, for parallel `tools/isolated.sh` test isolation),
  and **Pillow** (`PIL`, **required on Linux** for `tools/png_to_ppm.py` C64/C128
  boot art conversion; optional on macOS via built-in `sips`)
- **Apple IIe disk packaging:** AppleCommander (`ac`) and ProDOS 2.4.3 kernel /
  boot blocks auto-download (SHA256-pinned) into `tools/applecommander/` and
  `tools/prodos/` during `make diskapple2` and `make testapple2-runtime`
  (override with `AC_BIN`, `PRODOS`, and `BOOTBLOCKS`)
- **Commodore disk packaging & testing:** VICE 3.8+ (3.10+ recommended; `c1541` for
  `make disk*`; `cartconv`, `x64sc`, `x128`, `xplus4`, and `xvic` for `run*` and
  `test*` / `test*-cartridge` targets; `runvic20-p3` and `testvic20-p3` runtime
  additionally accept a patched `xvic` supporting `-penultimate280k` via
  `VICEVIC20_P3` and `VICEVIC20_P3_FLAGS`, and skip runtime gracefully when absent
  unless `REQUIRE_ALL_ROMS=1`; see [docs/BUILDING.md](docs/BUILDING.md) for Debian
  `contrib` and Debian/Ubuntu VICE ROM setup)
- **Apple IIe / Atari 8-bit / BBC Master 128 emulation:** MAME (`apple2ee`,
  `a800xl` / `a130xe`, `bbcm`) with non-redistributable system ROM paths
  supplied in `A2ROMS`, `ATARI8ROMS`, and `BBCMROMS` (MAME runtime suites warn
  and skip when the matching env var is unset)
- **Commander X16 emulation:** `x16emu` (`X16EMU`, optional `X16ROM`)
- **CP/M 2.2 (Z80 & Intel 8080) build, packaging & testing:** C/C++ compiler (`gcc` / `g++`,
  or export `CC=clang CXX=clang++` when building with Clang, for `tools/cpm_runner`), `sjasmplus` (auto-downloads/builds into
  `tools/sjasmplus/`, override with `SJASMPLUS`), `RunCPM` (auto-downloads/builds
  into `tools/runcpm/`, override with `RUNCPM`), `z80pack` (`cpmsim` + `cpm22-boot.dsk`
  for `cpm8080` Altair/IMSAI 8080 hardware verification; auto-downloads/builds into
  `tools/z80pack/`, override with `Z80PACK_CPMSIM` / `Z80PACK_BOOT_DISK`), and `ctools` / `cformat`
  (auto-downloads/builds into `tools/ctools/`, override with `CTOOLS` / `CFORMAT`)
- **Optional tools:** `numpy` and `ffmpeg` (plus `Pillow` on macOS) for gameplay GIF
  capture (`tools/gifcapture/`); `gpg` (`GPG`) and `sha256sum` or `shasum` (`SHA256`)
  for release packaging (`make artifacts`, `make artifact-checksums`)

### Common Commands

```sh
make check-deps         # Check required host build/test tools (`python3 -B tools/check_deps.py` / `gmake` on macOS)
make build              # Build binaries and cartridges for all platforms under build/
make disk               # Build all 24 shipping disks, archives, and cartridges under build/
make run                # Launch the Commodore 64 disk in VICE
make test               # Run the regression suite (`make -j8 -O test` runs all 10 stages)
make artifact-checksums # Build all 24 versioned release artifacts and build/release/SHA256SUMS
make artifacts          # Build, checksum, and GPG-sign all 24 release artifacts
make docs-pdf           # Render online Markdown guides to printable PDFs under docs/pdf/
make clean              # Remove build/ artifacts
```

### Platform Targets

| Platform | Disk / Bundle | Cartridge | Run | Test | Output (`build/`) |
| -------- | ------------- | --------- | --- | ---- | ----------------- |
| Commodore 64 | `make disk64` | `make cartridge64` | `make run64` | `make test64` (`test64-cartridge`) | `moria8-c64.crt`, `moria8-c64.d64` |
| Commodore 128 | `make disk128` | `make cartridge128` | `make run128` (`run128-cart`) | `make test128` (`test128-fast`, `test128-fast-smoke`, `test128-cartridge`) | `moria8-c128.crt`, `moria8-c128.d64`, `moria8-c128.d71`, `moria8-c128.d81` |
| Commodore Plus/4 | `make diskplus4` | `make cartridgeplus4` | `make runplus4` (`runplus4-cart`) | `make testplus4` (`testplus4-cartridge`) | `moria8-plus4.crt`, `moria8-plus4.d64` |
| Apple IIe | `make diskapple2` | — | `make runapple2` | `make testapple2` (`testapple2-runtime`) | `moria8-apple2.po` |
| Commander X16 | `make diskcx16` | `make cartridgecx16` | `make runcx16` (`runcx16-cart`) | `make testcx16` (`testcx16-runtime`, `testcx16-cartridge`) | `moria8-cx16.zip`, `moria8-cx16.crt` |
| Atari 8-bit | `make diskatari8` | `make cartridgeatari8` | `make runatari8` (`runatari8-130xe`, `runatari8-cart`, `runatari8-cart-130xe`) | `make testatari8` (`testatari8-fast-smoke`, `testatari8-cartridge`) | `moria8-atari8.atr`, `moria8-atari8.car` |
| BBC Master 128 | `make diskbbcmaster` | — | `make runbbcmaster` | `make testbbcmaster` (`testbbcmaster-fast-smoke`, `testbbcmaster-runtime`) | `moria8-bbcmaster.ssd` |
| Commodore VIC-20 (UltiMem 8 MB) | `make diskvic20` | `make cartridgevic20` | `make runvic20` (`runvic20-pal`) | `make testvic20` (`testvic20-memory-contract`) | `moria8-vic20.crt`, `moria8-vic20.zip` |
| Commodore VIC-20 (Penultimate+3dcr 280K) | `make buildvic20-p3` | — | `make runvic20-p3` (`runvic20-p3-pal`) | `make testvic20-p3` (`testvic20-p3-selftest`) | `moria8-vic20-p3.d64`, `moria8-vic20-p3.zip` |
| CP/M 2.2 (Z80) | `make diskcpm` | — | `make runcpm` | `make testcpm` (`testcpm-memory-contract`) | `moria8-cpm.zip`, `moria8-cpm-kaypro2.dsk`, `moria8-cpm-kaypro4.dsk`, `moria8-cpm-c128.d71` |
| CP/M 2.2 (Intel 8080) | `make diskcpm8080` | — | `make runcpm8080` | `make testcpm8080` (`testcpm8080-memory-contract`) | `moria8-cpm8080.zip`, `moria8-cpm8080-8inch.dsk` |

## Documentation

- [Player Manual](docs/MANUAL.md) ([PDF](docs/pdf/moria8-manual.pdf))
- [Monster Reference](docs/MONSTERS.md) ([PDF](docs/pdf/moria8-monsters.pdf))
- [Spell And Prayer Reference](docs/SPELLS.md) ([PDF](docs/pdf/moria8-spells.pdf))
- [Player Guide](docs/PLAYER_GUIDE.md) ([PDF](docs/pdf/moria8-player-guide.pdf))
- [Troubleshooting Guide](docs/TROUBLESHOOTING.md) ([PDF](docs/pdf/moria8-troubleshooting.pdf))
- [Release Notes (v2.1.0)](docs/release_notes/release_notes-v2.1.0.md) ([PDF](docs/pdf/moria8-release-notes.pdf))
- [Development Process](docs/DEVELOPMENT_PROCESS.md) ([PDF](docs/pdf/moria8-development-process.pdf)) - the story of Moria8,
  including how it was built with modern tooling.
- [Architecture Reference](docs/ARCHITECTURE.md) ([PDF](docs/pdf/moria8-architecture.pdf)) - source layout, memory
  models, footprint tables.
- [Architecture Map](docs/architecture-map.json) - structural map of the
  codebase, with a viewable HTML companion at
  [docs/architecture-map.html](docs/architecture-map.html) (download and open
  in a browser).

## Community

Join our [Discord Server](https://discord.gg/b5rFSDZ8Yk) to get help, chat
with community, and discuss new features!

## Credits

The Dungeons of Moria is a single player dungeon simulation originally written
by Robert Alan Koeneke, with its first public release in 1983. The game was
originally developed using VMS Pascal as
[VMS Moria](https://github.com/dungeons-of-moria/vms-moria) before being
ported to the C language by James E. Wilson in 1988, and released as
[Umoria](https://github.com/dungeons-of-moria/umoria).

Moria8 is developed by [Chad Gibbons](https://github.com/dcgibbons).

## License Information

Moria8 is released under the [GNU General Public License v3.0](LICENSE).
