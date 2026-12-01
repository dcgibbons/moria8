# Apple IIe Makefile — moria8 (ProDOS 8 / MAME apple2ee)
#
# Primary targets:
#   make build        Assemble all payloads into ../../build/apple2
#   make disk         Build the shipping image ../../build/moria8-apple2.po
#   make run          Launch the image in MAME apple2ee (needs A2ROMS)
#   make test-memory-contract[-selftest]  Static placement gate
#
# Tooling mirrors the Commodore Makefile: Kick Assembler auto-downloads into
# ../../tools/kickass; AppleCommander (ac 13.2) auto-downloads into
# ../../tools/applecommander. The ProDOS kernel and boot blocks auto-download
# from the ProDOS8-Releases repo (2.4.3, SHA256-pinned) into
# ../../tools/prodos (override with PRODOS/BOOTBLOCKS env vars).

KICKASS_DIR ?= ../../tools/kickass
KICKASS     ?= $(KICKASS_DIR)/KickAss.jar
ifeq ($(filter /%,$(KICKASS)),)
KICKASS_RESOLVED = $(CURDIR)/$(KICKASS)
else
KICKASS_RESOLVED = $(KICKASS)
endif
JAVA        ?= ../../tools/kickass_java.sh
MAME        ?= $(or $(shell command -v mame 2>/dev/null),$(wildcard /usr/games/mame),mame)
SHA256      ?= $(if $(SHASUM),$(SHASUM) -a 256,$(if $(shell command -v sha256sum 2>/dev/null),sha256sum,shasum -a 256))

AC_VERSION  ?= 13.2
AC_DIR      ?= ../../tools/applecommander
AC_BIN      ?= $(AC_DIR)/ac
UNAME_S     := $(shell uname -s)
UNAME_M     := $(shell uname -m)
AC_HOST_BIN  = $(AC_DIR)/ac-$(UNAME_S)-$(UNAME_M)-$(AC_VERSION)
ifeq ($(UNAME_S),Darwin)
ifeq ($(UNAME_M),arm64)
AC_ASSET     = ac-darwin-arm64.zip
AC_SHA256    = 86e0dc142c8acaca25ebc93536465f98f0f51d59f2dec8c64a36bc61c79247b2
else
AC_ASSET     = ac-darwin-x86_64.zip
AC_SHA256    = a4c3d20374c000194c2e1e5f12abb28b7375f7830e4112e0e005d1d9acc5bfa3
endif
else
AC_ASSET     = ac-linux-x86_64.zip
AC_SHA256    = 92e72d6538dc0c04bf3f1d587a97128974a24a428049fe536d79648397fe1a01
endif
AC_URL       = https://github.com/AppleCommander/AppleCommander/releases/download/$(AC_VERSION)/$(AC_ASSET)

PRODOS      ?= ../../tools/prodos/PRODOS
BOOTBLOCKS  ?= ../../tools/prodos/bootblocks.bin
PRODOS_VERSION ?= 2.4.3
PRODOS_URL    = https://raw.githubusercontent.com/ProDOS-8/ProDOS8-Releases/master/ProDOS_2_4_3.po
PRODOS_SHA256 = 398d333cb2ab92df9f8bb2cf64b946f2567116910eb8359cf4bdee5d4194f0fa

LICENSE_FILE  = ../../data/LICENSE
SOURCE_OFFER  = ../../data/SOURCE-OFFER
LICENSE_DISK_FILE = $(OUTA2)/license.txt
SOURCE_OFFER_DISK_FILE = $(OUTA2)/source-offer.txt

# Python tools and harnesses must not leave __pycache__ in source directories.
export PYTHONDONTWRITEBYTECODE := 1

ifneq ($(filter clean,$(MAKECMDGOALS)),)
$(filter-out clean,$(MAKECMDGOALS)): | clean
endif

BUILD       ?= ../../build
OUTA2        = $(BUILD)/apple2
OVL_OUTA2    = $(abspath $(OUTA2))
A2ROMS      ?=
REQUIRE_ALL_ROMS ?= 0

KA_FLAGS     = -showmem -vicesymbols -libdir ../../core/6502 -libdir . -libdir hal -libdir ../commodore/common -define APPLE2 -afo
PRG2BIN      = python3 -B ../../tools/prg_to_bin.py
BUILD_CATALOG_TOOL = ../../tools/build_catalog.py
MONSTER_SPEC = ../shared/catalog/monster_catalog_spec.json
VERSION_FILE = ../../version.json
VERSION_INC_TOOL = ../../tools/make_version_include.py
VERSION_INFO_TOOL = ../../tools/version_info.py
VERSION_STAMP = $(BUILD)/.version.stamp
VERSION_INC = $(BUILD)/version_strings.inc
ifeq ($(filter clean,$(MAKECMDGOALS)),)
_VERSION_STAMP_ERR := $(shell mkdir -p "$(BUILD)" && python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$(VERSION_STAMP)" 2>&1)
ifneq ($(strip $(_VERSION_STAMP_ERR)),)
$(error $(_VERSION_STAMP_ERR))
endif
endif
GEN_TRAMPOLINES_TOOL = ../../tools/gen_trampolines.py
TRAMPOLINE_MANIFEST  = ../../tools/trampoline_manifest.py
TRAMPOLINES_INC      = $(BUILD)/trampolines/apple2_trampolines.inc

A2_MAIN_SRC  = main.s
A2_BOOT_SRC  = boot.s
TITLE_SRC    = ../../core/6502/title_data.s
A2_SOURCES   := $(shell find . ../../core/6502 ../../platforms/shared ../../platforms/commodore/common -type f -name '*.s' -print) \
                ../commodore/c128/ui_help_data_80.s

# Payloads (PRG with 2-byte header, straight from Kick)
A2_MAIN_PRG  = $(OUTA2)/moria8a2.prg
A2_PLAY_PRG  = $(OUTA2)/a2.play
A2_AUX_PRG   = $(OUTA2)/a2.auxdata
A2_HUFF_PRG  = $(OUTA2)/a2.huffdata
A2_CAT_PRG   = $(OUTA2)/a2.catalog
A2_OVL_PRGS  = $(OUTA2)/ovl.start $(OUTA2)/ovl.town $(OUTA2)/ovl.death $(OUTA2)/ovl.modal \
               $(OUTA2)/ovl.gen $(OUTA2)/ovl.help $(OUTA2)/ovl.ui $(OUTA2)/ovl.items \
               $(OUTA2)/ovl.spell $(OUTA2)/ovl.chest $(OUTA2)/ovl.home \
               $(OUTA2)/ovl.storage $(OUTA2)/ovl.title
A2_TITLE_PRG = $(OUTA2)/title.prg
A2_BOOT_PRG  = $(OUTA2)/moria8.system.prg

# Disk contents (headerless BIN with auxtype = load address)
A2_DISK_IMAGE = $(BUILD)/moria8-apple2.po
A2_MAIN_STAMP = $(OUTA2)/.main.stamp
MAME_OUTPUT_ROOT = $(abspath $(OUTA2)/mame)

A2_OVL_PRGS += $(OUTA2)/legalui
.PHONY: all build disk run test-memory-contract test-memory-contract-selftest test-runtime clean ensure-kickass kickass ac ensure-ac prodos ensure-prodos

all: build

build: $(A2_MAIN_PRG) $(A2_PLAY_PRG) $(A2_AUX_PRG) $(A2_CAT_PRG) $(A2_OVL_PRGS) $(A2_TITLE_PRG) $(A2_BOOT_PRG)
	@mkdir -p "$(OUTA2)"

disk: $(A2_DISK_IMAGE)

run: $(A2_DISK_IMAGE)
	@test -n "$(A2ROMS)" || { echo "A2ROMS env var required (Apple IIe ROMs are not redistributable)"; exit 1; }
	@mkdir -p "$(MAME_OUTPUT_ROOT)/cfg" "$(MAME_OUTPUT_ROOT)/nvram" \
		"$(MAME_OUTPUT_ROOT)/inp" "$(MAME_OUTPUT_ROOT)/sta" \
		"$(MAME_OUTPUT_ROOT)/snap" "$(MAME_OUTPUT_ROOT)/diff" \
		"$(MAME_OUTPUT_ROOT)/comments" "$(MAME_OUTPUT_ROOT)/share"
	$(MAME) apple2ee -rompath "$(A2ROMS)" -window -nomaximize \
		-cfg_directory "$(MAME_OUTPUT_ROOT)/cfg" \
		-nvram_directory "$(MAME_OUTPUT_ROOT)/nvram" \
		-input_directory "$(MAME_OUTPUT_ROOT)/inp" \
		-state_directory "$(MAME_OUTPUT_ROOT)/sta" \
		-snapshot_directory "$(MAME_OUTPUT_ROOT)/snap" \
		-diff_directory "$(MAME_OUTPUT_ROOT)/diff" \
		-comment_directory "$(MAME_OUTPUT_ROOT)/comments" \
		-share_directory "$(MAME_OUTPUT_ROOT)/share" \
		-flop1 "$(A2_DISK_IMAGE)"

test-memory-contract: build $(OUTA2)/main.sym $(OUTA2)/boot.sym test-memory-contract-selftest
	python3 -B check_memory_contract.py

test-memory-contract-selftest:
	python3 -B check_memory_contract.py --selftest

# Runtime MAME suite (harness_smoke.py; one scenario per invocation). Runs only
# when A2ROMS points at a MAME ROM directory; otherwise warns and skips so the
# default `make test` mix stays green on ROM-less machines.
test-runtime: $(A2_DISK_IMAGE) test-memory-contract
ifeq ($(strip $(A2ROMS)),)
ifeq ($(strip $(REQUIRE_ALL_ROMS)),1)
	@echo "ERROR: A2ROMS is not set and REQUIRE_ALL_ROMS=1." >&2
	@exit 1
else
	@echo "WARNING: A2ROMS is not set - skipping the Apple IIe runtime harness (MAME scenarios)."
	@echo "         Set A2ROMS to the ROM directory (containing apple2ee.zip) and rerun to include them."
endif
else
	@failed=""; for s in $$(python3 -B -c "import sys; sys.path.insert(0,'.'); import harness_smoke as h; print(' '.join(h.SCENARIOS))"); do \
		echo "=== apple2 scenario: $$s ==="; \
		python3 -B harness_smoke.py "$$s" --mame "$(MAME)" || failed="$$failed $$s"; \
	done; \
	if [ -n "$$failed" ]; then echo "FAILED apple2 scenarios:$$failed"; exit 1; fi
endif

clean:
	rm -rf "$(OUTA2)" "$(A2_DISK_IMAGE)"

# ── Tooling ───────────────────────────────────────────────
kickass: ensure-kickass
ensure-kickass:
ifeq ($(origin KICKASS),file)
	@../../tools/ensure_kickass.sh "$(KICKASS_DIR)" "$(KICKASS_RESOLVED)"
else
	@../../tools/ensure_kickass.sh --custom "$(KICKASS_DIR)" "$(KICKASS_RESOLVED)"
endif

ac:
	@mkdir -p "$(AC_DIR)"
	@echo "Downloading AppleCommander $(AC_VERSION) ($(AC_ASSET))..."
	@stage="$(AC_DIR)/.stage.$$$$"; \
	 trap 'rm -rf "$$stage"' EXIT; \
	 mkdir -p "$$stage/extract"; \
	 curl -fsSL "$(AC_URL)" -o "$$stage/ac.zip"; \
	 echo "$(AC_SHA256)  $$stage/ac.zip" | $(SHA256) -c -; \
	 unzip -oq "$$stage/ac.zip" -d "$$stage/extract"; \
	 bin=$$(find "$$stage/extract" -type f -name 'ac-*' | head -1); \
	 test -n "$$bin" || { echo "no binary found in AppleCommander archive"; exit 1; }; \
	 cp "$$bin" "$$stage/ac.host.new"; chmod +x "$$stage/ac.host.new"; \
	 cp "$$stage/ac.host.new" "$$stage/ac.new"; chmod +x "$$stage/ac.new"; \
	 mv -f "$$stage/ac.host.new" "$(AC_HOST_BIN)"; \
	 mv -f "$$stage/ac.new" "$(AC_BIN)"

ensure-ac:
	@test -x "$(AC_HOST_BIN)" || $(MAKE) --no-print-directory ac
	@cmp -s "$(AC_HOST_BIN)" "$(AC_BIN)" || { cp "$(AC_HOST_BIN)" "$(AC_BIN).tmp.$$$$" && chmod +x "$(AC_BIN).tmp.$$$$" && mv -f "$(AC_BIN).tmp.$$$$" "$(AC_BIN)"; }

prodos: ensure-ac
	@mkdir -p "$(dir $(PRODOS))"
	@echo "Downloading ProDOS $(PRODOS_VERSION)..."
	@stage="$(dir $(PRODOS)).stage.$$$$"; \
	 trap 'rm -rf "$$stage"' EXIT; \
	 mkdir -p "$$stage"; \
	 curl -fsSL "$(PRODOS_URL)" -o "$$stage/prodos.po"; \
	 echo "$(PRODOS_SHA256)  $$stage/prodos.po" | $(SHA256) -c -; \
	 "$(AC_BIN)" -g "$$stage/prodos.po" PRODOS > "$$stage/PRODOS.new"; \
	 dd if="$$stage/prodos.po" of="$$stage/bootblocks.new" bs=512 count=2 2>/dev/null; \
	 mv -f "$$stage/PRODOS.new" "$(PRODOS)"; \
	 mv -f "$$stage/bootblocks.new" "$(BOOTBLOCKS)"

ensure-prodos: ensure-ac
	@test -f "$(PRODOS)" -a -f "$(BOOTBLOCKS)" || $(MAKE) --no-print-directory prodos

# ── Assembly ──────────────────────────────────────────────
$(VERSION_STAMP): $(VERSION_FILE) $(VERSION_INFO_TOOL) | $(BUILD)
	python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$@"

$(VERSION_INC): $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INC_TOOL) $(VERSION_INFO_TOOL) | $(BUILD)
	python3 -B "$(VERSION_INC_TOOL)" "$(VERSION_FILE)" "$(VERSION_INC)"

$(TRAMPOLINES_INC): $(GEN_TRAMPOLINES_TOOL) $(TRAMPOLINE_MANIFEST) | $(BUILD)
	python3 -B "$(GEN_TRAMPOLINES_TOOL)" --port apple2 --output "$@"

$(BUILD):
	mkdir -p "$(BUILD)"

$(OUTA2):
	mkdir -p "$(OUTA2)"

$(A2_MAIN_STAMP): $(A2_SOURCES) $(VERSION_INC) $(TRAMPOLINES_INC) | ensure-kickass $(OUTA2)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUTA2)" "$(A2_MAIN_SRC)" $(KA_FLAGS) -symbolfile -symbolfiledir "$(OVL_OUTA2)" -o "$(A2_MAIN_PRG)"
	touch "$(A2_MAIN_STAMP)"

$(A2_MAIN_PRG) $(A2_PLAY_PRG) $(A2_AUX_PRG) $(A2_HUFF_PRG) $(A2_CAT_PRG) $(A2_OVL_PRGS) $(OUTA2)/main.sym: $(A2_MAIN_STAMP)
	@test -f "$@" || { rm -f "$(A2_MAIN_STAMP)"; $(MAKE) "$(A2_MAIN_STAMP)"; }
	@test -f "$@"

$(A2_TITLE_PRG): $(TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUTA2)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_A2 -symbolfiledir "$(OVL_OUTA2)" -o "$@"

$(A2_BOOT_PRG): $(A2_BOOT_SRC) cache_layout.s | ensure-kickass $(OUTA2)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(A2_BOOT_SRC)" -symbolfile -symbolfiledir "$(OVL_OUTA2)" -o "$(A2_BOOT_PRG)"

$(OUTA2)/boot.sym: $(A2_BOOT_PRG)

# ── Disk image ────────────────────────────────────────────
# PRG -> BIN conversion strips the Kick header and asserts each load
# address. PRODOS kernel and boot blocks auto-download (see prodos target).
$(LICENSE_DISK_FILE): $(LICENSE_FILE) | $(OUTA2)
	LC_ALL=C tr '\012' '\015' < "$<" > "$@"

$(SOURCE_OFFER_DISK_FILE): $(SOURCE_OFFER) | $(OUTA2)
	LC_ALL=C tr '\012' '\015' < "$<" > "$@"

$(A2_DISK_IMAGE): ensure-ac ensure-prodos $(A2_MAIN_PRG) $(A2_PLAY_PRG) $(A2_AUX_PRG) $(A2_CAT_PRG) $(A2_OVL_PRGS) $(A2_TITLE_PRG) $(A2_BOOT_PRG) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) ../../tools/catalog_disk.py ../../tools/make_pak.py $(BUILD_CATALOG_TOOL) $(MONSTER_SPEC) ../shared/item_catalog/item_cat_layout.s ../shared/item_catalog/item_cat_data.s
	@mkdir -p "$(OUTA2)/bin"
	python3 -B ../../tools/catalog_disk.py item-raw "$(OUTA2)/bin"
	$(PRG2BIN) "$(A2_BOOT_PRG)" "$(OUTA2)/bin/MORIA8.SYSTEM" --expect-addr 0x2000
	$(PRG2BIN) "$(A2_MAIN_PRG)" "$(OUTA2)/bin/MORIA8.RES" --expect-addr 0x0A00
	$(PRG2BIN) "$(A2_PLAY_PRG)" "$(OUTA2)/bin/A2.PLAY" --expect-addr 0x7C00
	@for f in START TOWN DEATH MODAL GEN HELP UI ITEMS SPELL CHEST HOME STORAGE TITLE; do \
	  lower=$$(echo $$f | tr 'A-Z' 'a-z'); \
	  $(PRG2BIN) "$(OUTA2)/ovl.$$lower" "$(OUTA2)/bin/OVL.$$f" --expect-addr 0xA400 || exit 1; \
	done
	$(PRG2BIN) "$(OUTA2)/a2.auxdata" "$(OUTA2)/bin/A2.AUXDATA" --expect-addr 0x3B0C
	$(PRG2BIN) "$(OUTA2)/a2.catalog" "$(OUTA2)/bin/A2.CATALOG" --expect-addr 0x5000
	$(PRG2BIN) "$(OUTA2)/a2.huffdata" "$(OUTA2)/bin/A2.HUFFDATA" --expect-addr 0x8D00
	$(PRG2BIN) "$(OUTA2)/legalui" "$(OUTA2)/bin/LEGALUI" --expect-addr 0xA400
	$(PRG2BIN) "$(A2_TITLE_PRG)" "$(OUTA2)/bin/TITLE" --expect-addr 0x4000
	python3 -B "$(BUILD_CATALOG_TOOL)" packbits --in "$(OUTA2)/bin/A2.AUXDATA" --out "$(OUTA2)/bin/A2.AUXDATA.PB"
	python3 -B "$(BUILD_CATALOG_TOOL)" packbits --in "$(OUTA2)/bin/A2.CATALOG" --out "$(OUTA2)/bin/A2.CATALOG.PB"
	python3 -B "$(BUILD_CATALOG_TOOL)" ext-rows --out "$(OUTA2)/bin/A2.CATEXT"
	python3 -B "$(BUILD_CATALOG_TOOL)" ext-rows --packbits --out "$(OUTA2)/bin/A2.CATEXT.PB"
	@for f in MORIA8.RES OVL.UI OVL.ITEMS OVL.SPELL OVL.MODAL A2.HUFFDATA; do \
	  python3 -B "$(BUILD_CATALOG_TOOL)" lz4 --in "$(OUTA2)/bin/$$f" --out "$(OUTA2)/bin/$$f.LZ4" || exit 1; \
	done
	rm -f "$@"
	"$(AC_BIN)" -pro140 "$@" MORIA8
	"$(AC_BIN)" -p "$@" PRODOS sys 0x2000 < "$(PRODOS)"
	"$(AC_BIN)" -p "$@" MORIA8.SYSTEM sys 0x2000 < "$(OUTA2)/bin/MORIA8.SYSTEM"
	python3 -B ../../tools/make_pak.py "$(OUTA2)/bin/MORIA8.PAK" \
	  "$(OUTA2)/bin/MORIA8.RES.LZ4" "$(OUTA2)/bin/OVL.UI.LZ4" "$(OUTA2)/bin/OVL.ITEMS.LZ4" \
	  "$(OUTA2)/bin/OVL.SPELL.LZ4" "$(OUTA2)/bin/OVL.MODAL.LZ4" "$(OUTA2)/bin/A2.HUFFDATA.LZ4" \
	  "$(OUTA2)/bin/A2.PLAY" "$(OUTA2)/bin/OVL.START" "$(OUTA2)/bin/OVL.TOWN" \
	  "$(OUTA2)/bin/OVL.DEATH" "$(OUTA2)/bin/OVL.GEN" "$(OUTA2)/bin/OVL.HELP" \
	  "$(OUTA2)/bin/OVL.CHEST" "$(OUTA2)/bin/OVL.HOME" "$(OUTA2)/bin/OVL.STORAGE" \
	  "$(OUTA2)/bin/OVL.TITLE" "$(OUTA2)/bin/LEGALUI" "$(OUTA2)/bin/TITLE" \
	  "$(OUTA2)/bin/A2.AUXDATA.PB" "$(OUTA2)/bin/A2.CATALOG.PB" \
	  "$(OUTA2)/bin/A2.CATEXT.PB" "$(OUTA2)/bin/ITEM.CAT"
	"$(AC_BIN)" -p "$@" MORIA8.PAK bin 0x0000 < "$(OUTA2)/bin/MORIA8.PAK"
	"$(AC_BIN)" -p "$@" LICENSE txt < "$(LICENSE_DISK_FILE)"
	"$(AC_BIN)" -p "$@" SOURCE.OFFER txt < "$(SOURCE_OFFER_DISK_FILE)"
	dd if="$(BOOTBLOCKS)" of="$@" bs=512 count=2 conv=notrunc
	"$(AC_BIN)" -l "$@"
	python3 -B check_memory_contract.py --disk "$@" || { rm -f "$@"; exit 1; }
