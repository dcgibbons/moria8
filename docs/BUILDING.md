# Building & Testing Moria8 from Source

Moria8 builds binaries, disks, cartridges, and test suites across all 10 platforms on Linux (Arch / CachyOS, Debian / Ubuntu) and macOS.

Run `make check-deps` (`gmake check-deps` or `python3 -B tools/check_deps.py` on macOS) first to inspect your host toolchain before running a long build or test gate:

```sh
make check-deps              # Build dependencies + Commodore VICE + status of MAME/x16emu/ROMs
make check-deps MODE=build   # Required tools for `make build` and `make disk` only
make check-deps MODE=test    # Require all emulators (VICE, MAME, x16emu) too
```

## Required Host Packages

### Minimum Versions

| Component | Minimum | Purpose |
| --- | --- | --- |
| GNU `make` | `4.3+` (`gmake` on macOS) | Root & platform Makefiles (`&:` grouped targets, `-j8 -O`) |
| Python 3 | `3.10+` | Asset builders, contracts, smoke harnesses, playtester |
| **Pillow** (`PIL`) | `9.0+` | **Required on Linux** by `tools/png_to_ppm.py` for C64/C128 boot art (macOS can fall back to built-in `/usr/bin/sips`) |
| Java (JDK/JRE) | `11+` (`21+` recommended) | Kick Assembler (`KickAss.jar`) |
| VICE | `3.8+` (`3.10+` recommended) | `c1541` (required for `make disk`); `cartconv` & `x64sc`/`x128`/`xplus4`/`xvic` for runtime/cartridge tests (`VICEVIC20_P3` for patched Penultimate+3dcr `xvic`) |
| C11 / C++17 compilers | `gcc` & `g++` (or `CC=clang CXX=clang++`) | Builds native `tools/cpm_runner`, `RunCPM`, `sjasmplus`, `ctools` |
| `curl`, `unzip`, `zip`, `sha256sum` (`shasum` on macOS) | Any current | Auto-downloads pinned toolchains and builds `moria8-cx16.zip`, `moria8-cpm.zip`, and `moria8-cpm8080.zip` |
| `git` | Any current | `playtest-check` queue unit tests inside `make test` |
| `iproute2` + `util-linux` (`ip`, `unshare`, Linux only) | Any current | Per-target loopback isolation (`tools/isolated.sh`) during parallel `make -j8 -O test` |
| MAME | `0.260+` | Apple IIe (`apple2ee`), Atari 8-bit (`a800xl`/`a130xe`), BBC Master 128 (`bbcm`) tests |
| `x16emu` | Current | Commander X16 tests (`X16EMU=/path/to/x16emu`) |

### Arch Linux / CachyOS

```sh
sudo pacman -S --needed base-devel git python python-pillow jdk21-openjdk vice curl unzip zip mame iproute2
```

Install `x16emu` from AUR (for example `paru -S x16emu-git`) or point `X16EMU=/path/to/x16emu` to a local build.

### Debian / Ubuntu

```sh
sudo apt update && sudo apt install -y build-essential make git python3 python3-pil default-jre-headless vice curl unzip zip mame iproute2
```

Build or install Commander X16 `x16emu` separately and place it on `PATH` or pass `X16EMU=/path/to/x16emu`.

#### Debian / Ubuntu Notes

- **Supported releases:** Debian 13 (`trixie`) and Ubuntu 26.04 LTS provide VICE 3.9 and MAME 0.276/0.285 out of the box. Ubuntu 24.04 LTS ships VICE 3.7.1 (`< 3.8` minimum); upgrade or build VICE 3.8+ if running runtime tests on Ubuntu 24.04.
- **Debian `contrib` component:** Debian packages `vice` in `contrib` (not enabled by default on minimal installs). Enable `contrib` in `/etc/apt/sources.list.d/debian.sources` (`Components: main contrib`) before `apt update`.
- **VICE system ROMs (`+dfsg`):** Debian and Ubuntu's `vice` package omits Commodore ROM `.bin` files. Copy the `C64`, `C128`, `PLUS4`, `VIC20`, `DRIVES`, and `PRINTER` ROM directories from an upstream VICE release tarball into `~/.local/share/vice/` (user-local) or `/usr/share/vice/` (system-wide), then verify with `make check-deps`.
- **`/usr/games/mame`:** Debian and Ubuntu install `mame` at `/usr/games/mame`. `make check-deps` and the MAME Makefiles auto-detect `/usr/games/mame` even if `/usr/games` is not in `PATH`.

### macOS (Homebrew + Xcode CLT)

```sh
xcode-select --install
brew install make openjdk@21 vice python@3.12 mame
```

Ensure Homebrew's `openjdk@21` `bin` directory is in `PATH` (`java -version` reports Java 21+), and use Homebrew's `gmake` (`gmake -j8 build`, `gmake -j8 -O test`, etc.) because Xcode's `/usr/bin/make` is GNU Make 3.81 and lacks `&:` grouped-target support. Build or download Commander X16 `x16emu` (`X16Community/x16-emulator`) separately and place it on `PATH` or pass `X16EMU=/path/to/x16emu`. Pillow (`pip install pillow`) is optional on macOS because `/usr/bin/sips` converts PNG boot art natively.

## Auto-Downloaded Toolchains (No Manual Install Needed)

The Makefiles automatically download, SHA256-verify, and cache the following under `tools/`:

- `tools/kickass/KickAss.jar` (override with `KICKASS=/path/to/KickAss.jar`)
- `tools/applecommander/ac` & `tools/prodos/PRODOS` (override with `AC_BIN`, `PRODOS`, `BOOTBLOCKS`)
- `tools/sjasmplus/sjasmplus` (override with `SJASMPLUS`)
- `tools/runcpm/RunCPM` (override with `RUNCPM`)
- `tools/ctools/ctools` & `tools/ctools/cformat` (override with `CTOOLS`, `CFORMAT`)
- `tools/z80pack/cpmsim` & `tools/z80pack/disks/cpm22-boot.dsk` (override with `Z80PACK_CPMSIM`, `Z80PACK_BOOT_DISK`)

Pre-fetch them outside isolated test namespaces via:

```sh
make tools-ready-apple2 tools-ready-cpm tools-ready-cpm8080
```

## Non-Redistributable System ROMs (Testing)

All Make targets default these environment variables to empty (`?=`). Set them when running MAME or custom X16 ROM suites; otherwise those specific runtime targets print a warning and skip (or fail if `REQUIRE_ALL_ROMS=1`):

- `A2ROMS`: directory containing MAME `apple2ee.zip`
- `ATARI8ROMS`: directory containing Atari 800XL / 130XE MAME ROM sets
- `BBCMROMS`: directory containing Acorn BBC Master 128 MAME ROM sets
- `VICEVIC20_P3`: path to patched `xvic` supporting `-penultimate280k` (required by `testvic20-p3` when `REQUIRE_ALL_ROMS=1`)
- `X16ROM`: optional path to custom Commander X16 `rom.bin`

Optional documentation tool: Google Chrome / Chromium is used only by `make docs-pdf` to render `docs/pdf/*.pdf`.

## Building & Running Tests

```sh
make -j8 build         # Build binaries & cartridges for all 10 platforms
make -j8 disk          # Build all 24 shipping disks, archives, and cartridges
make -j8 -O test       # Run static checks + all 10 platform test stages in parallel
```

All Commodore (`x64sc`, `x128`, `xplus4`, `xvic`), MAME, `x16emu`, and CP/M test suites run headless (no X11, Wayland, or `xvfb` display server is required).
