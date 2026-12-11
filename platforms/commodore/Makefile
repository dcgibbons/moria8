# Commodore Makefile
#
# Primary targets:
#   make build              Build platform payloads into ../../build/{c64,c128,plus4,vic20}
#   make disk               Build both shipping disk images
#   make disk64             Build the C64 shipping disk at ../../build/moria8-c64.d64
#   make disk128            Build the C128 shipping disks at ../../build/moria8-c128.d64/.d71/.d81
#   make run                Launch the C64 shipping disk in C64 VICE
#   make run128             Launch the C128 shipping disk in C128 VICE
#   make test               Run the default regression mix (C64 + fast C128 coverage)
#   make test64             Run the C64 suite
#   make test128            Run the full C128 suite
#   make test128-fast       Run the fast C128 compare harness
#   make test128-fast-smoke Run the high-value C128 smoke subset
#   make test128-soak-long  Run the full 200-level C128 generation soak (opt-in, long)
#   make check128-payloads  Check the built C128 payloads' spans against each other and Bank 1
#   make test-disk          Run the disk release gate, excluding deferred scenarios
#   make test-disk-static   Validate the shared disk matrix without VICE
#   make test-disk-debt     List non-strict/deferred disk matrix coverage
#   make clean              Remove unified outputs plus source-side scratch artifacts
#
# Debug targets:
#   make build64 build128

# ── Tool paths ────────────────────────────────────────────
KICKASS_DIR ?= ../../tools/kickass
KICKASS     ?= $(KICKASS_DIR)/KickAss.jar
ifeq ($(filter /%,$(KICKASS)),)
KICKASS_RESOLVED = $(CURDIR)/$(KICKASS)
else
KICKASS_RESOLVED = $(KICKASS)
endif
ifeq ($(filter /%,$(KICKASS_DIR)),)
KICKASS_DIR_RESOLVED = $(CURDIR)/$(KICKASS_DIR)
else
KICKASS_DIR_RESOLVED = $(KICKASS_DIR)
endif
JAVA        ?= ../../tools/kickass_java.sh

# Python tools and harnesses must not leave __pycache__ in source directories.
export PYTHONDONTWRITEBYTECODE := 1

ifneq ($(filter clean,$(MAKECMDGOALS)),)
$(filter-out clean,$(MAKECMDGOALS)): | clean
endif
C1541       ?= c1541
VICE64      ?= x64sc
VICE128     ?= x128
VICEPLUS4   ?= xplus4
VICEVIC20   ?= xvic
VICEVIC20_P3 := $(or $(strip $(VICEVIC20_P3)),$(VICEVIC20))
VICEVIC20_P3_FLAGS ?=
REQUIRE_ALL_ROMS ?= 0

# ── Output layout ─────────────────────────────────────────
BUILD       ?= ../../build
OUT         ?= $(BUILD)
OUT64        = $(OUT)/c64
OUT128       = $(OUT)/c128
OUTPLUS4     = $(OUT)/plus4
OUTVIC20     = $(OUT)/vic20
OUTVIC20_P3  = $(OUT)/vic20-p3
OVL_OUT64    = $(abspath $(OUT64))
OVL_OUT128   = $(abspath $(OUT128))
OVL_OUTPLUS4 = $(abspath $(OUTPLUS4))
OVL_OUTVIC20 = $(abspath $(OUTVIC20))
OVL_OUTVIC20_P3 = $(abspath $(OUTVIC20_P3))

# ── Shared tooling ────────────────────────────────────────
DISKART      = ../../tools/diskart.py
# The monster catalog's disk records (C64, Plus/4): tools/catalog_disk.py
# writes MONSTER.CAT1-4 from the committed catalog sources, and MONSTER.IDX
# from where they landed on a built image (loading at each port's
# CATALOG_IDX_LOAD, memory.s).
CATALOG_DISK    = ../../tools/catalog_disk.py
CATALOG_SOURCES = $(wildcard ../shared/catalog/*.s) common/catalog_records.s
C64_CATALOG_IDX_LOAD   = 0xce00
PLUS4_CATALOG_IDX_LOAD = 0xd600
PATCH_D64    = ../../tools/patch_d64_sector.py
RESERVE_SECTOR = ../../tools/reserve_cbm_sector.py
VERSION_FILE = ../../version.json
LICENSE_FILE = ../../data/LICENSE
SOURCE_OFFER = ../../data/SOURCE-OFFER
LICENSE_DISK_FILE = $(OUT)/license.seq
SOURCE_OFFER_DISK_FILE = $(OUT)/source-offer.seq
VICE_SOUND_ARGS ?=
RUN_FLAGS64  = -autostartprgmode 1 -sound $(VICE_SOUND_ARGS)
RUN_FLAGS128 = -80col -VDC16KB -sound $(VICE_SOUND_ARGS)
RUN_FLAGSPLUS4 = -autostartprgmode 1 -sound $(VICE_SOUND_ARGS)
RUN_FLAGS_VIC20_P3 = -penultimate280k +drive8truedrive +autostart-handle-tde -drive8type 1541 -trapdevice8 -autostartprgmode 1 -sound $(VICE_SOUND_ARGS)
KA_FLAGS     = -showmem -vicesymbols -libdir ../../core/6502 -libdir common -afo
KA_FLAGS64   = $(KA_FLAGS) -libdir c64
KA_FLAGSPLUS4 = $(KA_FLAGS) -libdir c64 -define PLUS4
ifeq ($(filter -afo,$(KA_FLAGSPLUS4)),)
override KA_FLAGSPLUS4 += -libdir ../../core/6502 -libdir common -afo
endif
DEBUG_FEAT_DISK_TRACE ?= 0
ifeq ($(DEBUG_FEAT_DISK_TRACE),1)
KA_FLAGS64   += -define DEBUG_FEAT_DISK_TRACE
else
KA_FLAGS64   += -define DEBUG_FEAT_DISK_TRACE=0
endif
KA_FLAGS128  = $(KA_FLAGS) -libdir c64 -define C128
KA_FLAGSVIC20 = -showmem -vicesymbols -libdir vic20 -libdir ../../core/6502 -libdir common -libdir c64 -afo -define VIC20
KA_FLAGSVIC20_P3 = $(KA_FLAGSVIC20) -define VIC20_P3DCR

# ── Source roots ──────────────────────────────────────────
C64_MAIN_SRC       = c64/main.s
VIC20_MAIN_SRC     = vic20/main.s
VIC20_BOOT_SRC     = vic20/boot.s
VIC20_P3_LOADER_SRC = vic20/loader_p3.s
VIC20_TITLE_SRC    = vic20/title_data.s
VIC20_SOURCES      := $(shell find vic20 common c64/creature_data hal ../shared ../../core/6502 -type f \( -name '*.s' -o -name '*.json' \) -print)
C64_BOOT_SRC       = c64/boot.s
C64_BOOTART_PNG    = ../../artwork/moria8_loading_art_c64.png
C64_BOOTART_PPM    = $(OUT64)/bootart64.ppm
C64_BOOTART_SRC_TOOL = ../../tools/png_to_ppm.py
C64_BOOTART_TOOL   = ../../tools/ppm_to_c64_bootart.py
LOGO_TOOL = ../../tools/make_logo.py
VERSION_INC_TOOL = ../../tools/make_version_include.py
VERSION_INFO_TOOL = ../../tools/version_info.py
VERSION_STAMP = $(OUT)/.version.stamp
VERSION_INC = $(OUT)/version_strings.inc
ifeq ($(filter clean,$(MAKECMDGOALS)),)
_VERSION_STAMP_ERR := $(shell mkdir -p "$(OUT)" && python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$(VERSION_STAMP)" 2>&1)
ifneq ($(strip $(_VERSION_STAMP_ERR)),)
$(error $(_VERSION_STAMP_ERR))
endif
endif
GEN_TRAMPOLINES_TOOL = ../../tools/gen_trampolines.py
TRAMPOLINE_MANIFEST = ../../tools/trampoline_manifest.py
C64_TRAMPOLINES_INC = $(OUT)/trampolines/c64_trampolines.inc
PLUS4_TRAMPOLINES_INC = $(OUT)/trampolines/plus4_trampolines.inc
C128_TRAMPOLINES_INC = $(OUT)/trampolines/c128_trampolines.inc
VIC20_TRAMPOLINES_INC = $(OUT)/trampolines/vic20_trampolines.inc
C128_BOOTART_PNG   = ../../artwork/moria8_C128loadingart_tile_native.png
C128_BOOTART_PPM   = $(OUT128)/bootart128.ppm
C128_BOOTART_TOOL  = ../../tools/ppm_to_c128_bootart.py
C128_BOOTART_SRC_TOOL = ../../tools/png_to_ppm.py
C128_MAIN_SRC      = c128/main.s
C128_BOOT_SRC      = c128/boot128.s
C128_BOOTSECT_SRC  = c128/bootsect128.s
C128_CHARSET_DEMO_SRC = c128/vdc_charset_poster_demo.s
C128_BOOTART_SRC   = c128/bootart128.s
TITLE_SRC          = ../../core/6502/title_data.s
C64_TIER_DIR       = c64/creature_data
PLUS4_MAIN_SRC     = plus4/main.s
PLUS4_BOOT_SRC     = plus4/boot.s

C64_SOURCES        := $(shell find c64 common hal ../shared ../../core/6502 -type f -name '*.s' -print)
C128_SOURCES       := $(shell find c128 common c64 hal ../shared ../../core/6502 -type f -name '*.s' -print)
PLUS4_SOURCES      := $(shell find plus4 common hal ../shared ../../core/6502 -type f -name '*.s' -print)

# ── C64 artifacts ─────────────────────────────────────────
C64_MAIN_PRG       = $(OUT64)/moria8.prg
C64_BOOT_PRG       = $(OUT64)/boot.prg
C64_BOOTART_PRG    = $(OUT64)/bootart64.prg
C64_TITLE_PRG      = $(OUT64)/title
C64_TIER_PRGS      = $(OUT64)/monster.db.1 $(OUT64)/monster.db.2 $(OUT64)/monster.db.3 $(OUT64)/monster.db.4
C64_CATALOG_STAMP  = $(OUT64)/monster.cat.stamp
C64_OVL_START      = $(OUT64)/ovl.start
C64_OVL_TOWN       = $(OUT64)/ovl.town
C64_OVL_DEATH      = $(OUT64)/ovl.death
C64_OVL_MODAL_MISC = $(OUT64)/ovl.modal
C64_OVL_GEN        = $(OUT64)/ovl.gen
C64_OVL_HELP       = $(OUT64)/ovl.help
C64_OVL_UI         = $(OUT64)/ovl.ui
C64_OVL_ITEMS      = $(OUT64)/ovl.items
C64_OVL_SPELL      = $(OUT64)/ovl.spell
C64_OVL_CHEST      = $(OUT64)/ovl.chest
C64_RUNTIME_BANKED = $(OUT64)/64.bank
C64_ITEM_CATALOG_SOURCES = ../shared/item_catalog/item_cat_data.s ../shared/item_catalog/item_cat_layout.s

# ── Plus/4 artifacts ──────────────────────────────────────
PLUS4_MAIN_PRG       = $(OUTPLUS4)/moria4.prg
PLUS4_BOOT_PRG       = $(OUTPLUS4)/boot4.prg
PLUS4_TITLE_PRG      = $(OUTPLUS4)/title
PLUS4_TIER_PRGS      = $(OUTPLUS4)/monster.db.1 $(OUTPLUS4)/monster.db.2 $(OUTPLUS4)/monster.db.3 $(OUTPLUS4)/monster.db.4
PLUS4_CATALOG_STAMP  = $(OUTPLUS4)/monster.cat.stamp
PLUS4_ITEM_CATALOG_SOURCES = $(wildcard ../shared/item_catalog/*.s) common/item_catalog_records.s
PLUS4_OVL_START      = $(OUTPLUS4)/ovl.start
PLUS4_OVL_TOWN       = $(OUTPLUS4)/ovl.town
PLUS4_OVL_DEATH      = $(OUTPLUS4)/ovl.death
PLUS4_OVL_MODAL_MISC = $(OUTPLUS4)/ovl.modal
PLUS4_OVL_GEN        = $(OUTPLUS4)/ovl.gen
PLUS4_OVL_HELP       = $(OUTPLUS4)/ovl.help
PLUS4_OVL_UI         = $(OUTPLUS4)/ovl.ui
PLUS4_OVL_ITEMS      = $(OUTPLUS4)/ovl.items
PLUS4_OVL_SPELL      = $(OUTPLUS4)/ovl.spell
PLUS4_OVL_CHEST      = $(OUTPLUS4)/ovl.chest
PLUS4_RUNTIME_BANKED = $(OUTPLUS4)/4.bank

# ── C128 artifacts ────────────────────────────────────────
C128_MAIN_PRG      = $(OUT128)/moria128.prg
C128_BOOT_PRG      = $(OUT128)/boot128.prg
C128_BOOT_CHAIN_PRG = $(OUT128)/boot128.chain.prg
C128_TITLE_PRG     = $(OUT128)/title
C128_TIER_PRGS     = $(OUT128)/monster.db.1 $(OUT128)/monster.db.2 $(OUT128)/monster.db.3 $(OUT128)/monster.db.4
C128_OVL_START     = $(OUT128)/ovl.start
C128_OVL_TOWN      = $(OUT128)/ovl.town
C128_OVL_DEATH     = $(OUT128)/ovl.death
C128_OVL_MODAL_MISC     = $(OUT128)/ovl.modal
C128_OVL_GEN       = $(OUT128)/ovl.gen
C128_OVL_HELP      = $(OUT128)/ovl.help
C128_OVL_UI        = $(OUT128)/ovl.ui
C128_OVL_ITEMS     = $(OUT128)/ovl.items
C128_OVL_DISARM    = $(OUT128)/ovl.disarm
C128_OVL_CHEST     = $(OUT128)/ovl.chest
C128_RUNTIME_INPUT = $(OUT128)/128.input.prg
C128_RUNTIME_PROJECTILE = $(OUT128)/128.proj.prg
C128_RUNTIME_LOW   = $(OUT128)/128.runtime.prg
C128_RUNTIME_COMMON = $(OUT128)/128.fdisk.prg
C128_ITEM_CAT_SOURCES = ../shared/item_catalog/item_catalog_spec.json ../shared/item_catalog/item_cat_data.s ../shared/item_catalog/item_cat_layout.s ../../tools/build_item_catalog.py
C128_ITEM_CAT_STAMP   = $(OUT128)/.item_catalog.stamp
C128_ITEM_CAT_FILE    = $(OUT128)/item.cat
C128_RESIDENT_HUFFMAN = $(OUT128)/128.huff.prg
C128_RESIDENT_HUFFMAN_VECTOR = $(OUT128)/128.hvec.prg
# The monster catalog's Bank 1 fields, names, and extended rows (memory128.s,
# C128M-002 / C128M-007); the C128 product build has no tier files.
C128_CATALOG_EXT_PRG = $(OUT128)/128.cex.prg
C128_CATALOG_PRGS = $(OUT128)/128.cat.prg $(OUT128)/128.cnm.prg
C128_RESIDENT_PERSIST = $(OUT128)/128.persist.prg
C128_RESIDENT_PLAY = $(OUT128)/128.play.prg
C128_RUNTIME_BANKED = $(OUT128)/128.bank.prg

# Optional Wave 2+ per-platform overlay extensions (`<port>/overlays.mk`)
C64_EXTRA_OVERLAYS        ?=
C64_EXTRA_OVERLAY_PAIRS   ?=
C64_EXTRA_DISK_WRITES     ?=
PLUS4_EXTRA_OVERLAYS      ?=
PLUS4_EXTRA_OVERLAY_PAIRS ?=
PLUS4_EXTRA_DISK_WRITES   ?=
C128_EXTRA_OVERLAYS       ?=
C128_EXTRA_OVERLAY_PAIRS  ?=
C128_EXTRA_DISK_WRITES    ?=

-include c64/overlays.mk
-include plus4/overlays.mk
-include c128/overlays.mk
C128_MAIN_STAMP   = $(OUT128)/.main.stamp
C128_BOOTSECT_PRG  = $(OUT128)/bootsect128.prg
C128_CHARSET_DEMO_PRG = $(OUT128)/vdc_charset_poster_demo.prg
C128_BOOTART_DIAG_PRG = $(OUT128)/bootart128.prg
C128_BOOTART_INC   = $(OUT128)/bootart128.inc
C128_BOOTART_CHARSET_BIN = $(OUT128)/bootart128_charset.bin
C128_BOOTART_SCREEN_BIN  = $(OUT128)/bootart128_screen.bin
C128_BOOTART_ATTR_BIN    = $(OUT128)/bootart128_attr.bin
C128_BOOTART_PREVIEW_PPM = $(OUT128)/bootart128_preview.ppm

# ── Disk artifacts ────────────────────────────────────────
DISK64_IMAGE       = $(OUT)/moria8-c64.d64
DISK128_D64_IMAGE  = $(OUT)/moria8-c128.d64
DISK128_D71_IMAGE  = $(OUT)/moria8-c128.d71
DISK128_D81_IMAGE  = $(OUT)/moria8-c128.d81
DISK128_IMAGE      = $(DISK128_D71_IMAGE)
DISK128_IMAGES     = $(DISK128_D64_IMAGE) $(DISK128_D71_IMAGE) $(DISK128_D81_IMAGE)
DISKPLUS4_IMAGE    = $(OUT)/moria8-plus4.d64
EMPTY_PRG          = $(OUT)/empty.prg
DISK64_LABEL       = "moria8 c64,m8"
DISK128_LABEL      = "moria8 c128,m8"
DISKPLUS4_LABEL    = "moria8 plus4,m8"

# ── Aggregate groups ──────────────────────────────────────
C64_BUILD_ARTIFACTS  = $(C64_MAIN_PRG) $(C64_BOOT_PRG) $(C64_BOOTART_PRG) $(C64_TITLE_PRG) $(C64_TIER_PRGS) $(C64_CATALOG_STAMP) \
	$(C64_OVL_START) $(C64_OVL_TOWN) $(C64_OVL_DEATH) $(C64_OVL_MODAL_MISC) $(C64_OVL_GEN) $(C64_OVL_HELP) $(C64_OVL_UI) $(C64_OVL_ITEMS) $(C64_OVL_SPELL) $(C64_OVL_CHEST) \
	$(C64_RUNTIME_BANKED)
PLUS4_BUILD_ARTIFACTS  = $(PLUS4_MAIN_PRG) $(PLUS4_BOOT_PRG) $(PLUS4_TITLE_PRG) $(PLUS4_TIER_PRGS) $(PLUS4_CATALOG_STAMP) \
	$(PLUS4_OVL_START) $(PLUS4_OVL_TOWN) $(PLUS4_OVL_DEATH) $(PLUS4_OVL_MODAL_MISC) $(PLUS4_OVL_GEN) $(PLUS4_OVL_HELP) $(PLUS4_OVL_UI) $(PLUS4_OVL_ITEMS) $(PLUS4_OVL_SPELL) $(PLUS4_OVL_CHEST) \
	$(PLUS4_RUNTIME_BANKED)
C128_BUILD_ARTIFACTS = $(C128_MAIN_PRG) $(C128_BOOT_PRG) $(C128_BOOT_CHAIN_PRG) $(C128_BOOTSECT_PRG) \
	$(C128_BOOTART_DIAG_PRG) \
	$(C128_TITLE_PRG) $(C128_CATALOG_PRGS) $(C128_CATALOG_EXT_PRG) $(C128_OVL_START) $(C128_OVL_TOWN) $(C128_OVL_DEATH) $(C128_OVL_MODAL_MISC) \
		$(C128_OVL_GEN) $(C128_OVL_HELP) $(C128_OVL_UI) $(C128_OVL_ITEMS) $(C128_OVL_DISARM) $(C128_OVL_CHEST) $(C128_RUNTIME_INPUT) $(C128_RUNTIME_PROJECTILE) $(C128_RUNTIME_LOW) $(C128_RUNTIME_COMMON) \
		$(C128_ITEM_CAT_FILE) $(C128_RESIDENT_HUFFMAN) $(C128_RESIDENT_HUFFMAN_VECTOR) $(C128_RESIDENT_PERSIST) $(C128_RESIDENT_PLAY) $(C128_RUNTIME_BANKED)
C128_MAIN_OUTPUTS = $(C128_MAIN_PRG) $(C128_OVL_START) $(C128_OVL_TOWN) $(C128_OVL_DEATH) $(C128_OVL_MODAL_MISC) \
	$(C128_OVL_GEN) $(C128_OVL_HELP) $(C128_OVL_UI) $(C128_OVL_ITEMS) $(C128_OVL_DISARM) $(C128_OVL_CHEST) \
		$(C128_RUNTIME_INPUT) $(C128_RUNTIME_PROJECTILE) $(C128_RUNTIME_LOW) $(C128_RUNTIME_COMMON) \
		$(C128_RESIDENT_HUFFMAN) $(C128_RESIDENT_HUFFMAN_VECTOR) \
	$(C128_RESIDENT_PERSIST) $(C128_RESIDENT_PLAY) $(C128_RUNTIME_BANKED) $(C128_CATALOG_PRGS)

C64_BUILD_ARTIFACTS += $(OUT64)/legalui $(C64_EXTRA_OVERLAYS)
PLUS4_BUILD_ARTIFACTS += $(OUTPLUS4)/legalui $(PLUS4_EXTRA_OVERLAYS)
C128_BUILD_ARTIFACTS += $(OUT128)/legalui $(C128_EXTRA_OVERLAYS)
C128_MAIN_OUTPUTS += $(OUT128)/legalui $(C128_EXTRA_OVERLAYS)

.PHONY: all build build64 build128 buildplus4 buildvic20 buildvic20-p3 cartridge64 cartridge128 cartridgeplus4 cartridgevic20 disk disk64 disk128 diskplus4 diskvic20 run run64 run64-cart run128 run128-cart runplus4 runplus4-cart runvic20 runvic20-pal runvic20-p3 runvic20-p3-pal \
	bootart128-charset-demo \
	test test-disk test-disk-static test-disk-debt test64 test64-legal test128-legal testplus4-legal test64-gain-stat test128-gain-stat testplus4-gain-stat test-legal-harness test-scripted-smoke-harness \
	test64-cartridge test64-cartridge-assets test64-cartridge-persistence \
	test128 check128-payloads test128-guards test128-units test128-boot test128-town test128-cache test128-diag test128-fast test128-fast-smoke test128-soak-long test128-cartridge \
	testplus4 testplus4-build testplus4-runtime testplus4-cartridge testplus4-cartridge-assets testplus4-cartridge-persistence \
	testvic20 testvic20-memory-contract testvic20-memory-contract-selftest testvic20-p3 testvic20-p3-selftest clean \
	check-zp check-6502-lint check-hal-boundaries cleanup-source-symbols cleanup-source-symbols-c64 cleanup-source-symbols-c128 cleanup-source-symbols-plus4 cleanup-source-symbols-vic20 ensure-kickass kickass create-symlinks

all: build

build: build64 build128 buildplus4 buildvic20 buildvic20-p3

build64: $(C64_BUILD_ARTIFACTS) cartridge64
	@mkdir -p "$(OUT64)"
	@python3 ../../tools/parse_creatures.py --check-web
	@$(MAKE) --no-print-directory cleanup-source-symbols-c64

build128: $(C128_BUILD_ARTIFACTS) cartridge128
	@mkdir -p "$(OUT128)"
	@$(MAKE) --no-print-directory cleanup-source-symbols-c128

buildplus4: $(PLUS4_BUILD_ARTIFACTS) cartridgeplus4
	@mkdir -p "$(OUTPLUS4)"
	@$(MAKE) --no-print-directory cleanup-source-symbols-plus4

buildvic20: $(OUTVIC20)/.main.stamp $(OUTVIC20)/.boot.stamp $(OUTVIC20)/title.prg $(OUTVIC20)/.assets.stamp $(OUTVIC20)/item.cat cartridgevic20
	@mkdir -p "$(OUTVIC20)"
	@$(MAKE) --no-print-directory cleanup-source-symbols-vic20

cartridgevic20: $(OUT)/moria8-vic20.crt $(OUT)/moria8-vic20.zip

diskvic20: cartridgevic20

disk: $(DISK64_IMAGE) $(OUT)/moria8-c64.crt $(DISK128_IMAGES) $(OUT)/moria8-c128.crt $(DISKPLUS4_IMAGE) $(OUT)/moria8-plus4.crt $(OUT)/moria8-vic20.crt $(OUT)/moria8-vic20.zip buildvic20-p3

disk64: $(DISK64_IMAGE)

disk128: $(DISK128_IMAGES)

diskplus4: $(DISKPLUS4_IMAGE)

run: $(DISK64_IMAGE)
	$(VICE64) -drive8truedrive -drive8type 1541 $$(python3 -B ../../tools/vice_config.py --busdevice "$(VICE64)" 8 off) $(RUN_FLAGS64) -autostart $(DISK64_IMAGE)

run64: run

run64-cart: cartridge64
	mkdir -p "$(OUT)/test/c64"
	cp -f "$(OUT)/moria8-c64.crt" "$(OUT)/test/c64/moria8-c64.crt"
	$(VICE64) +easyflashcrtwrite -sound $(VICE_SOUND_ARGS) -cartcrt "$(OUT)/test/c64/moria8-c64.crt"

run128: $(DISK128_IMAGE)
	$(VICE128) -drive8truedrive -drive8type 1571 $$(python3 -B ../../tools/vice_config.py --busdevice "$(VICE128)" 8 off) $(RUN_FLAGS128) $(DISK128_IMAGE)

run128-cart: cartridge128
	$(VICE128) -80col -VDC16KB -sound $(VICE_SOUND_ARGS) -cartcrt $(OUT)/moria8-c128.crt

runplus4: $(DISKPLUS4_IMAGE)
	$(VICEPLUS4) -drive8truedrive -drive8type 1541 $(RUN_FLAGSPLUS4) -autostart $(DISKPLUS4_IMAGE)

runplus4-cart: cartridgeplus4
	$(VICEPLUS4) -cartcrt $(OUT)/moria8-plus4.crt -sound $(VICE_SOUND_ARGS)

runvic20: cartridgevic20
	mkdir -p "$(OUT)/test/vic20"
	cp -f "$(OUT)/moria8-vic20.crt" "$(OUT)/test/vic20/moria8-vic20.crt"
	$(VICEVIC20) -ntsc -cartcrt "$(OUT)/test/vic20/moria8-vic20.crt" -umwriteback -sound $(VICE_SOUND_ARGS)

runvic20-pal: cartridgevic20
	mkdir -p "$(OUT)/test/vic20"
	cp -f "$(OUT)/moria8-vic20.crt" "$(OUT)/test/vic20/moria8-vic20.crt"
	$(VICEVIC20) -pal -cartcrt "$(OUT)/test/vic20/moria8-vic20.crt" -umwriteback -sound $(VICE_SOUND_ARGS)

runvic20-p3: buildvic20-p3
	@python3 -B ../../tools/vice_config.py --has-flag "$(VICEVIC20_P3)" -penultimate280k $(VICEVIC20_P3_FLAGS) || { \
		echo "ERROR: '$(VICEVIC20_P3)' does not support -penultimate280k (280K banked RAM)." >&2; \
		echo "Pass VICEVIC20_P3=/path/to/patched/xvic [VICEVIC20_P3_FLAGS=\"-directory ...\"]" >&2; \
		exit 1; \
	}
	mkdir -p "$(OUT)/test/vic20-p3"
	cp -f "$(OUT)/moria8-vic20-p3.d64" "$(OUT)/test/vic20-p3/moria8-vic20-p3.d64"
	"$(VICEVIC20_P3)" $(VICEVIC20_P3_FLAGS) -model ntsc $$(python3 -B ../../tools/vice_config.py --busdevice "$(VICEVIC20_P3)" 8 off) $(RUN_FLAGS_VIC20_P3) -autostart "$(OUT)/test/vic20-p3/moria8-vic20-p3.d64"

runvic20-p3-pal: buildvic20-p3
	@python3 -B ../../tools/vice_config.py --has-flag "$(VICEVIC20_P3)" -penultimate280k $(VICEVIC20_P3_FLAGS) || { \
		echo "ERROR: '$(VICEVIC20_P3)' does not support -penultimate280k (280K banked RAM)." >&2; \
		echo "Pass VICEVIC20_P3=/path/to/patched/xvic [VICEVIC20_P3_FLAGS=\"-directory ...\"]" >&2; \
		exit 1; \
	}
	mkdir -p "$(OUT)/test/vic20-p3"
	cp -f "$(OUT)/moria8-vic20-p3.d64" "$(OUT)/test/vic20-p3/moria8-vic20-p3.d64"
	"$(VICEVIC20_P3)" $(VICEVIC20_P3_FLAGS) -model pal $$(python3 -B ../../tools/vice_config.py --busdevice "$(VICEVIC20_P3)" 8 off) $(RUN_FLAGS_VIC20_P3) -autostart "$(OUT)/test/vic20-p3/moria8-vic20-p3.d64"

bootart128-charset-demo: $(C128_CHARSET_DEMO_PRG)

test: test64 test64-cartridge test128-fast test128-fast-smoke test128-legal test128-gain-stat test128-cartridge testplus4 testplus4-cartridge testvic20

test-disk: ensure-kickass
	python3 -B -u disk_test_matrix.py \
		--exclude-adapter-mode deferred \
		--kickass "$(KICKASS_RESOLVED)" \
		--c1541 "$(C1541)" \
		--vice64 "$(VICE64)" \
		--vice128 "$(VICE128)" \
		--viceplus4 "$(VICEPLUS4)"

test-disk-static:
	python3 -B -u disk_test_matrix.py --check-only
	python3 -B -u disk_test_matrix.py --exclude-adapter-mode deferred --fail-on-adapter-mode deferred --check-only
	python3 -B test_disk_matrix_runner.py

test-disk-debt:
	python3 -B -u disk_test_matrix.py --list-debt --list-platform-modes

test-scripted-smoke-harness:
	python3 -B plus4/tests/test_product_scripted_smoke.py

test64: ensure-kickass test64-legal test64-gain-stat test-scripted-smoke-harness
	cd c64 && KICKASS="$(KICKASS_RESOLVED)" ./run_tests.sh

test128: ensure-kickass check128-payloads test128-legal test128-gain-stat test-scripted-smoke-harness test128-cartridge
	cd c128 && KICKASS="$(KICKASS_RESOLVED)" ./run_tests128.sh

# The bytes each payload emits, not labels beside them (docs/C128_MEMORY_CONTRACT.md).
check128-payloads: $(C128_BUILD_ARTIFACTS)
	python3 ../../tools/check_c128_payloads.py "$(OUT128)"

test128-guards test128-units test128-boot test128-town test128-cache test128-diag: ensure-kickass
	cd c128 && KICKASS="$(KICKASS_RESOLVED)" TEST_PHASE="$(@:test128-%=%)" ./run_tests128.sh

test128-fast: ensure-kickass
	mkdir -p "$(BUILD)/test/c128"
	cd c128 && KICKASS="$(KICKASS_RESOLVED)" python3 -u ./harness128_batch.py --mode compare --snapshot-path ../../../build/test/c128/ready.vsf --vice $(VICE128) --connect-timeout 12

# Opt-in long soak, not a gate: all 4 seeds x 50 levels of C128 generation
# (test_soak128.s with SOAK128_LONG). It runs for many minutes; the
# test128 gate runs a 4-level subset under the 30-second rule.
SOAK128_LONG_DIR = $(BUILD)/test/c128/soak-long
test128-soak-long: ensure-kickass
	mkdir -p "$(SOAK128_LONG_DIR)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" c128/tests/test_soak128.s $(KA_FLAGS) -libdir c128 -libdir c64 -define C128 -define SOAK128_LONG -symbolfiledir "$(abspath $(SOAK128_LONG_DIR))" ":OVL_OUT=$(abspath $(SOAK128_LONG_DIR))" -o "$(abspath $(SOAK128_LONG_DIR))/test_soak128.prg"
	cd c128 && python3 -u ./harness128.py --name soak128_long --prg "$(abspath $(SOAK128_LONG_DIR))/test_soak128.prg" --vs "$(abspath $(SOAK128_LONG_DIR))/test_soak128.vs" --vice $(VICE128) --timeout 7200 --connect-timeout 12

test128-fast-smoke: ensure-kickass disk128 check128-payloads
	cd c128 && C128_DISK128_PREBUILT=1 KICKASS="$(KICKASS_RESOLVED)" TEST_FILTER='boot_title_idle_smoke|marker_init_d64_smoke|boot_title_save_write_product_smoke|scripted_summary_to_town_smoke|scripted_spell_cast_smoke|scripted_book_overlay_smoke|scripted_spell_list_overlay_smoke|scripted_spell_list_cancel_smoke|scripted_prayer_cast_smoke|town_overlay_smoke|memory128_256k|c128_256k_cache_smoke|breath_product_smoke128' ./run_tests128.sh

testplus4-build: ensure-kickass $(PLUS4_BUILD_ARTIFACTS)
	@echo "Plus/4 build artifacts assembled; runtime smoke is make testplus4-runtime."

testplus4: ensure-kickass diskplus4 testplus4-legal testplus4-gain-stat test-scripted-smoke-harness
	cd plus4 && PLUS4_DISKPLUS4_PREBUILT=1 KICKASS="$(KICKASS_RESOLVED)" VICEPLUS4="$(VICEPLUS4)" ./run_testsplus4.sh

testplus4-runtime: ensure-kickass diskplus4
	cd plus4 && PLUS4_DISKPLUS4_PREBUILT=1 KICKASS="$(KICKASS_RESOLVED)" VICEPLUS4="$(VICEPLUS4)" ./run_testsplus4.sh

check-zp:
	python3 ../../tools/check_zp_usage.py --self-test
	python3 ../../tools/check_zp_usage.py

check-6502-lint:
	python3 ../../tools/check_6502_lint.py --self-test
	python3 ../../tools/check_6502_lint.py
	python3 ../../tools/parse_creatures.py --check-web

check-hal-boundaries:
	cd ../.. && python3 tools/check_hal_boundaries_selftest.py
	cd ../.. && python3 tools/check_hal_boundaries.py
	cd ../.. && python3 tools/check_hal_storage_exports.py
	cd ../.. && python3 tools/check_hal_asset_exports.py
	cd ../.. && python3 tools/check_hal_layout_exports.py
	cd ../.. && python3 tools/check_hal_entropy_exports.py
	cd ../.. && python3 tools/check_hal_memory_bank_exports.py
	cd ../.. && python3 tools/check_hal_cpu_port_exports.py
	cd ../.. && python3 tools/check_hal_vic_bank_exports.py
	cd ../.. && python3 tools/check_hal_reu_exports.py
	cd ../.. && python3 tools/check_hal_c128_mmu_diag_exports.py
	cd ../.. && python3 tools/check_hal_sound_exports.py
	cd ../.. && python3 tools/check_hal_lifecycle_exports.py
	cd ../.. && python3 tools/check_hal_screen_exports.py
	cd ../.. && python3 tools/check_hal_input_exports.py
	cd ../.. && python3 tools/check_hal_missing_stubs.py
	cd ../.. && python3 tools/check_hal_manifests.py
	cd ../.. && python3 tools/check_hal_contract_docs.py
	cd ../.. && python3 tools/check_plus4_hal_independence.py
	cd ../.. && python3 -B tools/gen_trampolines.py --selftest
	cd ../.. && python3 -B tools/gen_trampolines.py --check
	cd ../.. && python3 -B tools/check_overlay_calls.py --selftest
	cd ../.. && python3 -B tools/check_overlay_calls.py
	cd ../.. && python3 -B tools/check_overlay_fallthrough.py --selftest
	cd ../.. && python3 -B tools/check_overlay_fallthrough.py
	cd ../.. && python3 -B tools/check_raw_item_ids.py --selftest
	cd ../.. && python3 -B tools/check_raw_item_ids.py
	cd ../.. && python3 -B tools/build_item_catalog.py --selftest
	cd ../.. && python3 -B tools/huff_encoder.py --check
	cd ../.. && python3 -B tools/bpe_text.py --selftest && python3 -B tools/bpe_text.py --check
	cd ../.. && python3 -B -m unittest discover -s tools -p 'test_*catalog*.py'
	cd ../.. && python3 -B tools/check_item_catalog_ports.py --selftest
	cd ../.. && python3 -B tools/report_memory_budgets.py --selftest
	$(MAKE) -C ../apple2 test-memory-contract-selftest
	$(MAKE) -C ../cx16 test-memory-contract-selftest
	$(MAKE) -C ../atari8 test-memory-contract-selftest
	$(MAKE) -C ../bbcmaster test-memory-contract-selftest
	$(MAKE) testvic20-memory-contract-selftest

# ── C64 build rules ───────────────────────────────────────
$(VERSION_STAMP): $(VERSION_FILE) $(VERSION_INFO_TOOL) | $(OUT)
	python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$@"

$(VERSION_INC): $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INC_TOOL) $(VERSION_INFO_TOOL) | $(OUT)
	python3 -B "$(VERSION_INC_TOOL)" "$(VERSION_FILE)" "$(VERSION_INC)"

$(C64_TRAMPOLINES_INC): $(GEN_TRAMPOLINES_TOOL) $(TRAMPOLINE_MANIFEST) | $(OUT)
	python3 -B "$(GEN_TRAMPOLINES_TOOL)" --port c64 --output "$@"

$(PLUS4_TRAMPOLINES_INC): $(GEN_TRAMPOLINES_TOOL) $(TRAMPOLINE_MANIFEST) | $(OUT)
	python3 -B "$(GEN_TRAMPOLINES_TOOL)" --port plus4 --output "$@"

$(C128_TRAMPOLINES_INC): $(GEN_TRAMPOLINES_TOOL) $(TRAMPOLINE_MANIFEST) | $(OUT)
	python3 -B "$(GEN_TRAMPOLINES_TOOL)" --port c128 --output "$@"

$(VIC20_TRAMPOLINES_INC): $(GEN_TRAMPOLINES_TOOL) $(TRAMPOLINE_MANIFEST) | $(OUT)
	python3 -B "$(GEN_TRAMPOLINES_TOOL)" --port vic20 --output "$@"

$(C64_MAIN_PRG): $(C64_SOURCES) $(VERSION_INC) $(C64_TRAMPOLINES_INC) | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUT64)" "$(C64_MAIN_SRC)" $(KA_FLAGS64) -symbolfiledir "$(OVL_OUT64)" -o "$(C64_MAIN_PRG)"

$(C64_OVL_START): $(C64_MAIN_PRG)
$(C64_OVL_TOWN): $(C64_MAIN_PRG)
$(C64_OVL_DEATH): $(C64_MAIN_PRG)
$(C64_OVL_MODAL_MISC): $(C64_MAIN_PRG)
$(C64_OVL_GEN): $(C64_MAIN_PRG)
$(C64_OVL_HELP): $(C64_MAIN_PRG)
$(C64_OVL_UI): $(C64_MAIN_PRG)
$(C64_OVL_ITEMS): $(C64_MAIN_PRG)
$(C64_OVL_SPELL): $(C64_MAIN_PRG)
$(C64_OVL_CHEST): $(C64_MAIN_PRG)
$(C64_RUNTIME_BANKED): $(C64_MAIN_PRG)
ifneq ($(strip $(C64_EXTRA_OVERLAYS)),)
$(C64_EXTRA_OVERLAYS): $(C64_MAIN_PRG)
endif

$(C64_BOOT_PRG): $(C64_SOURCES) | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_BOOT_SRC)" -symbolfiledir "$(OVL_OUT64)" -o "$(C64_BOOT_PRG)"

$(C64_BOOTART_PPM): $(C64_BOOTART_PNG) $(C64_BOOTART_SRC_TOOL) | $(OUT64)
	@test -f "$(C64_BOOTART_PNG)" || { echo "Missing source art: $(C64_BOOTART_PNG)"; false; }
	python3 "$(C64_BOOTART_SRC_TOOL)" "$(C64_BOOTART_PNG)" 160 200 "$@"

$(C64_BOOTART_PRG): $(C64_BOOTART_PPM) $(C64_BOOTART_TOOL) | $(OUT64)
	python3 "$(C64_BOOTART_TOOL)" "$(C64_BOOTART_PPM)" "$(C64_BOOTART_PRG)"

$(C64_TITLE_PRG): $(TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_64 -symbolfiledir "$(OVL_OUT64)" -o "$(C64_TITLE_PRG)"

$(C64_CATALOG_STAMP): $(CATALOG_SOURCES) $(C64_ITEM_CATALOG_SOURCES) $(CATALOG_DISK) Makefile | $(OUT64)
	python3 -B "$(CATALOG_DISK)" records "$(OUT64)" $(C64_CATALOG_IDX_LOAD) --ext
	python3 -B "$(CATALOG_DISK)" item-records "$(OUT64)" 0xe000 $(C64_CATALOG_IDX_LOAD)
	touch "$@"

$(PLUS4_CATALOG_STAMP): $(CATALOG_SOURCES) $(PLUS4_ITEM_CATALOG_SOURCES) $(CATALOG_DISK) Makefile | $(OUTPLUS4)
	python3 -B "$(CATALOG_DISK)" records "$(OUTPLUS4)" $(PLUS4_CATALOG_IDX_LOAD) --ext
	python3 -B "$(CATALOG_DISK)" item-records "$(OUTPLUS4)" 0xe000 $(PLUS4_CATALOG_IDX_LOAD)
	touch "$@"

$(OUT64)/monster.db.1: $(C64_TIER_DIR)/tier1_prg.s $(C64_TIER_DIR)/tier1.s | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier1_prg.s" -symbolfiledir "$(OVL_OUT64)" -o "$@"

$(OUT64)/monster.db.2: $(C64_TIER_DIR)/tier2_prg.s $(C64_TIER_DIR)/tier2.s | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier2_prg.s" -symbolfiledir "$(OVL_OUT64)" -o "$@"

$(OUT64)/monster.db.3: $(C64_TIER_DIR)/tier3_prg.s $(C64_TIER_DIR)/tier3.s | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier3_prg.s" -symbolfiledir "$(OVL_OUT64)" -o "$@"

$(OUT64)/monster.db.4: $(C64_TIER_DIR)/tier4_prg.s $(C64_TIER_DIR)/tier4.s | ensure-kickass $(OUT64)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier4_prg.s" -symbolfiledir "$(OVL_OUT64)" -o "$@"

# ── Plus/4 build rules ────────────────────────────────────
$(PLUS4_MAIN_PRG): $(PLUS4_SOURCES) $(VERSION_INC) $(PLUS4_TRAMPOLINES_INC) | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUTPLUS4)" "$(PLUS4_MAIN_SRC)" $(KA_FLAGSPLUS4) -symbolfiledir "$(OVL_OUTPLUS4)" -o "$(PLUS4_MAIN_PRG)"

$(PLUS4_OVL_START): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_TOWN): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_DEATH): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_MODAL_MISC): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_GEN): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_HELP): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_UI): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_ITEMS): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_SPELL): $(PLUS4_MAIN_PRG)
$(PLUS4_OVL_CHEST): $(PLUS4_MAIN_PRG)
$(PLUS4_RUNTIME_BANKED): $(PLUS4_MAIN_PRG)
ifneq ($(strip $(PLUS4_EXTRA_OVERLAYS)),)
$(PLUS4_EXTRA_OVERLAYS): $(PLUS4_MAIN_PRG)
endif

$(PLUS4_BOOT_PRG): $(PLUS4_SOURCES) | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(PLUS4_BOOT_SRC)" $(KA_FLAGSPLUS4) -symbolfiledir "$(OVL_OUTPLUS4)" -o "$(PLUS4_BOOT_PRG)"

$(PLUS4_TITLE_PRG): $(TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_4 -symbolfiledir "$(OVL_OUTPLUS4)" -o "$(PLUS4_TITLE_PRG)"

$(OUTPLUS4)/monster.db.1: $(C64_TIER_DIR)/tier1_prg.s $(C64_TIER_DIR)/tier1.s | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier1_prg.s" -symbolfiledir "$(OVL_OUTPLUS4)" -o "$@"

$(OUTPLUS4)/monster.db.2: $(C64_TIER_DIR)/tier2_prg.s $(C64_TIER_DIR)/tier2.s | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier2_prg.s" -symbolfiledir "$(OVL_OUTPLUS4)" -o "$@"

$(OUTPLUS4)/monster.db.3: $(C64_TIER_DIR)/tier3_prg.s $(C64_TIER_DIR)/tier3.s | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier3_prg.s" -symbolfiledir "$(OVL_OUTPLUS4)" -o "$@"

$(OUTPLUS4)/monster.db.4: $(C64_TIER_DIR)/tier4_prg.s $(C64_TIER_DIR)/tier4.s | ensure-kickass $(OUTPLUS4)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier4_prg.s" -symbolfiledir "$(OVL_OUTPLUS4)" -o "$@"

# ── C128 build rules ──────────────────────────────────────
$(C128_MAIN_STAMP): $(C128_SOURCES) $(VERSION_INC) $(C128_TRAMPOLINES_INC) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUT128)" "$(C128_MAIN_SRC)" $(KA_FLAGS128) -symbolfiledir "$(OVL_OUT128)" -o "$(C128_MAIN_PRG)"
	touch "$(C128_MAIN_STAMP)"

$(C128_MAIN_OUTPUTS): $(C128_MAIN_STAMP)
	@test -f "$@" || { rm -f "$(C128_MAIN_STAMP)"; $(MAKE) "$(C128_MAIN_STAMP)"; }
	@test -f "$@"

$(C128_ITEM_CAT_STAMP): $(C128_ITEM_CAT_SOURCES) $(CATALOG_DISK) Makefile | $(OUT128)
	rm -f "$(OUT128)/item.idx"
	python3 -B -c "import sys; from pathlib import Path; sys.path.insert(0, '../../tools'); import catalog_disk; Path('$(C128_ITEM_CAT_FILE)').write_bytes(b'\x00\x74' + catalog_disk.item_catalog_bytes())"
	touch "$@"

$(C128_ITEM_CAT_FILE): $(C128_ITEM_CAT_STAMP)
	@test -f "$@" || { rm -f "$(C128_ITEM_CAT_STAMP)"; $(MAKE) "$(C128_ITEM_CAT_STAMP)"; }
	@test -f "$@"

$(C128_CATALOG_EXT_PRG): ../shared/catalog/monster_catalog_spec.json ../../tools/build_catalog.py | $(OUT128)
	python3 -B ../../tools/build_catalog.py ext-rows --prg-addr 0xd000 --out "$@"

$(C128_BOOT_PRG): $(C128_SOURCES) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C128_BOOT_SRC)" -symbolfiledir "$(OVL_OUT128)" -o "$(C128_BOOT_PRG)"

$(C128_BOOT_CHAIN_PRG): $(C128_SOURCES) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C128_BOOT_SRC)" -define BOOT128_CHAIN -symbolfiledir "$(OVL_OUT128)" -o "$(C128_BOOT_CHAIN_PRG)"

$(C128_CHARSET_DEMO_PRG): $(C128_CHARSET_DEMO_SRC) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C128_CHARSET_DEMO_SRC)" $(KA_FLAGS128) -symbolfiledir "$(OVL_OUT128)" -o "$(C128_CHARSET_DEMO_PRG)"

$(C128_BOOTART_PPM): $(C128_BOOTART_PNG) $(C128_BOOTART_SRC_TOOL) | $(OUT128)
	python3 "$(C128_BOOTART_SRC_TOOL)" "$(C128_BOOTART_PNG)" 640 200 "$@"

$(C128_BOOTART_INC): $(C128_BOOTART_PPM) $(C128_BOOTART_TOOL) | $(OUT128)
	python3 "$(C128_BOOTART_TOOL)" "$(C128_BOOTART_PPM)" "$(OUT128)/bootart128"

$(C128_BOOTART_CHARSET_BIN) $(C128_BOOTART_SCREEN_BIN) $(C128_BOOTART_ATTR_BIN) $(C128_BOOTART_PREVIEW_PPM): $(C128_BOOTART_INC)

$(C128_BOOTART_DIAG_PRG): $(C128_BOOTART_SRC) $(C128_BOOTART_INC) $(C128_BOOTART_CHARSET_BIN) $(C128_BOOTART_SCREEN_BIN) $(C128_BOOTART_ATTR_BIN) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C128_BOOTART_SRC)" $(KA_FLAGS128) -symbolfiledir "$(OVL_OUT128)" -o "$(C128_BOOTART_DIAG_PRG)"

$(C128_TITLE_PRG): $(TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_128 -symbolfiledir "$(OVL_OUT128)" -o "$(C128_TITLE_PRG)"

$(OUT128)/monster.db.1: $(C64_TIER_DIR)/tier1_prg.s $(C64_TIER_DIR)/tier1.s | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier1_prg.s" -symbolfiledir "$(OVL_OUT128)" -o "$@"

$(OUT128)/monster.db.2: $(C64_TIER_DIR)/tier2_prg.s $(C64_TIER_DIR)/tier2.s | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier2_prg.s" -symbolfiledir "$(OVL_OUT128)" -o "$@"

$(OUT128)/monster.db.3: $(C64_TIER_DIR)/tier3_prg.s $(C64_TIER_DIR)/tier3.s | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier3_prg.s" -symbolfiledir "$(OVL_OUT128)" -o "$@"

$(OUT128)/monster.db.4: $(C64_TIER_DIR)/tier4_prg.s $(C64_TIER_DIR)/tier4.s | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C64_TIER_DIR)/tier4_prg.s" -symbolfiledir "$(OVL_OUT128)" -o "$@"

$(C128_BOOTSECT_PRG): $(C128_BOOTSECT_SRC) | ensure-kickass $(OUT128)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(C128_BOOTSECT_SRC)" -symbolfiledir "$(OVL_OUT128)" -o "$(C128_BOOTSECT_PRG)"

# ── Disk recipes ──────────────────────────────────────────
$(EMPTY_PRG): | $(OUT)
	printf '\x01\x08' > "$@.tmp.$$$$" && mv -f "$@.tmp.$$$$" "$(EMPTY_PRG)"

$(LICENSE_DISK_FILE): $(LICENSE_FILE) | $(OUT)
	LC_ALL=C tr '\012' '\015' < "$<" > "$@.tmp.$$$$" && mv -f "$@.tmp.$$$$" "$@"

$(SOURCE_OFFER_DISK_FILE): $(SOURCE_OFFER) | $(OUT)
	LC_ALL=C tr '\012' '\015' < "$<" > "$@.tmp.$$$$" && mv -f "$@.tmp.$$$$" "$@"

$(DISK64_IMAGE): $(C64_BUILD_ARTIFACTS) $(DISKART) $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INFO_TOOL) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) $(EMPTY_PRG) | $(OUT)
	rm -f "$(DISK64_IMAGE)"
	$(C1541) -format $(DISK64_LABEL) d64 "$(DISK64_IMAGE)" \
		-attach "$(DISK64_IMAGE)" \
		-write "$(EMPTY_PRG)" "art1" \
		-write "$(EMPTY_PRG)" "art2" \
		-write "$(EMPTY_PRG)" "art3" \
		-write "$(EMPTY_PRG)" "art4" \
		-write "$(EMPTY_PRG)" "art5" \
		-write "$(C64_BOOT_PRG)" "moria8" \
		-write "$(C64_BOOT_PRG)" "boot64" \
		-write "$(C64_BOOTART_PRG)" "bootart64" \
		-write "$(C64_MAIN_PRG)" "moria64" \
		-write "$(C64_TITLE_PRG)" "t64" \
		-write "$(OUT64)/monster.cat1" "monster.cat1" \
		-write "$(OUT64)/monster.cat2" "monster.cat2" \
		-write "$(OUT64)/monster.cat3" "monster.cat3" \
		-write "$(OUT64)/monster.cat4" "monster.cat4" \
		-write "$(OUT64)/monster.ext" "monster.ext" \
		-write "$(OUT64)/item.cat" "item.cat" \
		-write "$(C64_OVL_START)" "64.start" \
		-write "$(C64_OVL_TOWN)" "64.town" \
		-write "$(C64_OVL_DEATH)" "64.death" \
		-write "$(C64_OVL_MODAL_MISC)" "64.modal" \
			-write "$(C64_OVL_GEN)" "64.gen" \
			-write "$(C64_OVL_HELP)" "64.help" \
			-write "$(C64_OVL_UI)" "64.ui" \
			-write "$(C64_OVL_ITEMS)" "64.items" \
			-write "$(C64_OVL_SPELL)" "64.spell" \
			-write "$(C64_OVL_CHEST)" "64.chest" \
			$(foreach pair,$(C64_EXTRA_OVERLAY_PAIRS),-write "$(firstword $(subst :, ,$(pair)))" "$(word 2,$(subst :, ,$(pair)))") $(C64_EXTRA_DISK_WRITES) \
			-write "$(C64_RUNTIME_BANKED)" "64.bank" \
			-write "$(OUT64)/legalui" "legalui" \
			-write "$(LICENSE_DISK_FILE)" "license,s" \
			-write "$(SOURCE_OFFER_DISK_FILE)" "source-offer,s"
	python3 "$(DISKART)" "$(DISK64_IMAGE)" c64
	python3 -B "$(CATALOG_DISK)" index "$(DISK64_IMAGE)" "$(OUT64)/monster.idx" $(C64_CATALOG_IDX_LOAD) --ext
	$(C1541) -attach "$(DISK64_IMAGE)" -write "$(OUT64)/monster.idx" "monster.idx" >/dev/null
	python3 -B "$(CATALOG_DISK)" item-index "$(DISK64_IMAGE)" "$(OUT64)/item.idx" $(C64_CATALOG_IDX_LOAD)
	$(C1541) -attach "$(DISK64_IMAGE)" -write "$(OUT64)/item.idx" "item.idx" >/dev/null
	@mkdir -p "$(OUT64)"
	cp -f "$(DISK64_IMAGE)" "$(OUT64)/moria8-c64.d64"

$(DISKPLUS4_IMAGE): $(PLUS4_BUILD_ARTIFACTS) $(DISKART) $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INFO_TOOL) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) $(EMPTY_PRG) | $(OUT)
	rm -f "$(DISKPLUS4_IMAGE)"
	$(C1541) -format $(DISKPLUS4_LABEL) d64 "$(DISKPLUS4_IMAGE)" \
		-attach "$(DISKPLUS4_IMAGE)" \
		-write "$(EMPTY_PRG)" "art1" \
		-write "$(EMPTY_PRG)" "art2" \
		-write "$(EMPTY_PRG)" "art3" \
		-write "$(EMPTY_PRG)" "art4" \
		-write "$(EMPTY_PRG)" "art5" \
		-write "$(PLUS4_BOOT_PRG)" "moria8" \
		-write "$(PLUS4_BOOT_PRG)" "boot4" \
		-write "$(PLUS4_MAIN_PRG)" "moria4" \
		-write "$(PLUS4_TITLE_PRG)" "t64" \
		-write "$(OUTPLUS4)/monster.cat1" "monster.cat1" \
		-write "$(OUTPLUS4)/monster.cat2" "monster.cat2" \
		-write "$(OUTPLUS4)/monster.cat3" "monster.cat3" \
		-write "$(OUTPLUS4)/monster.cat4" "monster.cat4" \
		-write "$(OUTPLUS4)/monster.ext" "monster.ext" \
		-write "$(OUTPLUS4)/item.cat" "item.cat" \
		-write "$(PLUS4_OVL_START)" "4.start" \
		-write "$(PLUS4_OVL_TOWN)" "4.town" \
		-write "$(PLUS4_OVL_DEATH)" "4.death" \
		-write "$(PLUS4_OVL_MODAL_MISC)" "4.modal" \
		-write "$(PLUS4_OVL_GEN)" "4.gen" \
		-write "$(PLUS4_OVL_HELP)" "4.help" \
		-write "$(PLUS4_OVL_UI)" "4.ui" \
		-write "$(PLUS4_OVL_ITEMS)" "4.items" \
		-write "$(PLUS4_OVL_SPELL)" "4.spell" \
		-write "$(PLUS4_OVL_CHEST)" "4.chest" \
		$(foreach pair,$(PLUS4_EXTRA_OVERLAY_PAIRS),-write "$(firstword $(subst :, ,$(pair)))" "$(word 2,$(subst :, ,$(pair)))") $(PLUS4_EXTRA_DISK_WRITES) \
		-write "$(PLUS4_RUNTIME_BANKED)" "4.bank" \
		-write "$(OUTPLUS4)/legalui" "legalui" \
		-write "$(LICENSE_DISK_FILE)" "license,s" \
		-write "$(SOURCE_OFFER_DISK_FILE)" "source-offer,s"
	python3 -B "$(DISKART)" "$(DISKPLUS4_IMAGE)" plus4
	python3 -B "$(CATALOG_DISK)" index "$(DISKPLUS4_IMAGE)" "$(OUTPLUS4)/monster.idx" $(PLUS4_CATALOG_IDX_LOAD) --ext
	$(C1541) -attach "$(DISKPLUS4_IMAGE)" -write "$(OUTPLUS4)/monster.idx" "monster.idx" >/dev/null
	python3 -B "$(CATALOG_DISK)" item-index "$(DISKPLUS4_IMAGE)" "$(OUTPLUS4)/item.idx" $(PLUS4_CATALOG_IDX_LOAD)
	$(C1541) -attach "$(DISKPLUS4_IMAGE)" -write "$(OUTPLUS4)/item.idx" "item.idx" >/dev/null
	@mkdir -p "$(OUTPLUS4)"
	cp -f "$(DISKPLUS4_IMAGE)" "$(OUTPLUS4)/moria8-plus4.d64"

define C128_DISK_WRITE_FILES
		-write "$(C128_BOOTSECT_PRG)" "art1" \
		-write "$(C128_BOOTSECT_PRG)" "art2" \
		-write "$(C128_BOOTSECT_PRG)" "art3" \
		-write "$(C128_BOOTSECT_PRG)" "art4" \
		-write "$(C128_BOOTSECT_PRG)" "art5" \
		-write "$(C128_BOOT_PRG)" "moria8" \
		-write "$(C128_BOOT_CHAIN_PRG)" "boot128" \
		-write "$(C128_BOOTART_DIAG_PRG)" "bootart128" \
		-write "$(C128_MAIN_PRG)" "moria128" \
		-write "$(C128_TITLE_PRG)" "t128" \
		-write "$(OUT128)/128.cat.prg" "128.cat" \
		-write "$(OUT128)/128.cnm.prg" "128.cnm" \
		-write "$(C128_CATALOG_EXT_PRG)" "128.cex" \
		-write "$(C128_ITEM_CAT_FILE)" "item.cat" \
		-write "$(C128_OVL_START)" "128.start" \
		-write "$(C128_OVL_TOWN)" "128.town" \
		-write "$(C128_OVL_DEATH)" "128.death" \
		-write "$(C128_OVL_MODAL_MISC)" "128.modal" \
		-write "$(C128_OVL_GEN)" "128.gen" \
		-write "$(C128_OVL_HELP)" "128.help" \
		-write "$(C128_OVL_UI)" "128.ui" \
		-write "$(C128_OVL_ITEMS)" "128.items" \
		-write "$(C128_OVL_DISARM)" "128.disarm" \
		-write "$(C128_OVL_CHEST)" "128.chest" \
		$(foreach pair,$(C128_EXTRA_OVERLAY_PAIRS),-write "$(firstword $(subst :, ,$(pair)))" "$(word 2,$(subst :, ,$(pair)))") $(C128_EXTRA_DISK_WRITES) \
		-write "$(C128_RUNTIME_INPUT)" "128.input" \
		-write "$(C128_RUNTIME_PROJECTILE)" "128.proj" \
		-write "$(C128_RUNTIME_LOW)" "128.runtime" \
		-write "$(C128_RUNTIME_COMMON)" "128.fdisk" \
		-write "$(C128_RESIDENT_HUFFMAN)" "128.huff" \
		-write "$(C128_RESIDENT_HUFFMAN_VECTOR)" "128.hvec" \
		-write "$(C128_RESIDENT_PERSIST)" "128.persist" \
		-write "$(C128_RESIDENT_PLAY)" "128.play" \
		-write "$(C128_RUNTIME_BANKED)" "128.bank" \
		-write "$(OUT128)/legalui" "legalui" \
		-write "$(LICENSE_DISK_FILE)" "license,s" \
		-write "$(SOURCE_OFFER_DISK_FILE)" "source-offer,s"
endef

define BUILD_C128_DISK_IMAGE
	rm -f "$@"
	$(C1541) -format $(DISK128_LABEL) $(1) "$@"
	python3 "$(RESERVE_SECTOR)" "$@" 1 0
	$(C1541) -attach "$@" \
$(C128_DISK_WRITE_FILES)
	python3 "$(PATCH_D64)" "$@" 1 0 "$(C128_BOOTSECT_PRG)" 0x0b00
	python3 "$(DISKART)" "$@" c128
	@mkdir -p "$(OUT128)"
	cp -f "$@" "$(OUT128)/$(notdir $@)"
	cp -f "$@" "$(OUT128)/moria128.$(1)"
endef

$(DISK128_D64_IMAGE): $(C128_BUILD_ARTIFACTS) $(C128_BOOT_CHAIN_PRG) $(C128_BOOTSECT_PRG) $(DISKART) $(RESERVE_SECTOR) $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INFO_TOOL) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) | $(OUT)
	$(call BUILD_C128_DISK_IMAGE,d64)

$(DISK128_D71_IMAGE): $(C128_BUILD_ARTIFACTS) $(C128_BOOT_CHAIN_PRG) $(C128_BOOTSECT_PRG) $(DISKART) $(RESERVE_SECTOR) $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INFO_TOOL) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) | $(OUT)
	$(call BUILD_C128_DISK_IMAGE,d71)

$(DISK128_D81_IMAGE): $(C128_BUILD_ARTIFACTS) $(C128_BOOT_CHAIN_PRG) $(C128_BOOTSECT_PRG) $(DISKART) $(RESERVE_SECTOR) $(VERSION_FILE) $(VERSION_STAMP) $(VERSION_INFO_TOOL) $(LICENSE_DISK_FILE) $(SOURCE_OFFER_DISK_FILE) | $(OUT)
	$(call BUILD_C128_DISK_IMAGE,d81)

kickass: ensure-kickass

ensure-kickass: | $(OUT) $(OUT64) $(OUT128) $(OUTPLUS4)
ifeq ($(origin KICKASS),file)
	@../../tools/ensure_kickass.sh "$(KICKASS_DIR_RESOLVED)" "$(KICKASS_RESOLVED)"
else
	@../../tools/ensure_kickass.sh --custom "$(KICKASS_DIR_RESOLVED)" "$(KICKASS_RESOLVED)"
endif

$(OUT):
	mkdir -p "$(OUT)"

$(OUT64):
	mkdir -p "$(OUT64)"

$(OUT128):
	mkdir -p "$(OUT128)"

$(OUTPLUS4):
	mkdir -p "$(OUTPLUS4)"

$(OUTVIC20):
	mkdir -p "$(OUTVIC20)"

$(OUTVIC20_P3):
	mkdir -p "$(OUTVIC20_P3)"

cleanup-source-symbols-c64:
	rm -f c64/*.sym c64/*.vs c64/creature_data/*.sym c64/creature_data/*.vs

cleanup-source-symbols-c128:
	rm -f c128/*.sym c128/*.vs

cleanup-source-symbols-plus4:
	rm -f plus4/*.sym plus4/*.vs

cleanup-source-symbols-vic20:
	rm -f vic20/*.sym vic20/*.vs vic20/*.prg vic20/*.bin

cleanup-source-symbols: cleanup-source-symbols-c64 cleanup-source-symbols-c128 cleanup-source-symbols-plus4 cleanup-source-symbols-vic20
	rm -f ../../core/6502/*.sym ../../core/6502/*.vs

clean:
	rm -rf "$(BUILD)" ../build
	rm -f c64/*.prg c64/*.sym c64/*.vs c64/creature_data/*.sym c64/creature_data/*.vs c64/tests/*.prg c64/tests/*.vs c64/tests/*.sym
	rm -f c128/*.prg c128/*.sym c128/*.vs c128/tests/*.prg c128/tests/*.vs c128/tests/*.sym
	rm -f plus4/*.prg plus4/*.sym plus4/*.vs plus4/tests/*.prg plus4/tests/*.vs plus4/tests/*.sym
	rm -f vic20/*.prg vic20/*.sym vic20/*.vs vic20/*.bin vic20/tests/*.prg vic20/tests/*.vs vic20/tests/*.sym
	rm -f ../../core/6502/*.sym ../../core/6502/*.vs

# The C64 EasyFlash cartridge (a shipping package, built by `make disk`): its own
# output directory and compile define.
CART64_OUT = $(abspath $(OUT)/c64-cart)
cartridge64: $(OUT)/moria8-c64.crt
	@python3 -B ../../tools/check_easyflash.py "$<" "$(CART64_OUT)" >/dev/null 2>&1 || { \
		echo "Rebuilding $< (does not match $(CART64_OUT))..."; \
		python3 -B ../../tools/make_easyflash.py "$(CART64_OUT)" "$<"; \
	}

$(CART64_OUT)/.main.stamp: $(C64_SOURCES) $(VERSION_INC) $(C64_TRAMPOLINES_INC) | ensure-kickass
	mkdir -p "$(CART64_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(CART64_OUT)" "$(C64_MAIN_SRC)" $(KA_FLAGS64) -define C64_CARTRIDGE -symbolfiledir "$(CART64_OUT)" -o "$(CART64_OUT)/moria8.prg"
	touch "$@"

$(CART64_OUT)/.boot.stamp: c64/cartridge_boot.s c64/cartridge_contract.s | ensure-kickass
	mkdir -p "$(CART64_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":CART_OUT=$(CART64_OUT)" c64/cartridge_boot.s -afo -showmem -symbolfiledir "$(CART64_OUT)" -o "$(CART64_OUT)/boot-unused.prg"
	touch "$@"

$(CART64_OUT)/title: $(TITLE_SRC) $(VERSION_INC) | ensure-kickass
	mkdir -p "$(CART64_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_64 -symbolfiledir "$(CART64_OUT)" -o "$@"

$(OUT)/moria8-c64.crt: $(CART64_OUT)/.main.stamp $(CART64_OUT)/legalui $(CART64_OUT)/.boot.stamp $(CART64_OUT)/title ../../tools/make_easyflash.py $(CATALOG_DISK) $(CATALOG_SOURCES) $(C64_ITEM_CATALOG_SOURCES) $(LICENSE_FILE) $(SOURCE_OFFER)
	python3 -B ../../tools/make_easyflash.py "$(CART64_OUT)" "$@"

$(CART64_OUT)/catalog-test.prg: c64/cartridge_test_catalog.s $(CART64_OUT)/.main.stamp
	cp "$(CART64_OUT)/main.sym" "$(CART64_OUT)/cartridge_product_symbols.inc"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" c64/cartridge_test_catalog.s -libdir "$(CART64_OUT)" -afo -symbolfiledir "$(CART64_OUT)" -o "$@"

test64-cartridge: test64-cartridge-assets test64-cartridge-persistence

test64-cartridge-assets: cartridge64 $(CART64_OUT)/catalog-test.prg
	python3 c64/test_cartridge_harness.py
	python3 ../../tools/check_easyflash.py "$(OUT)/moria8-c64.crt" "$(CART64_OUT)"
	cartconv -c "$(OUT)/moria8-c64.crt"
	python3 c64/test_cartridge.py --crt "$(OUT)/moria8-c64.crt" --symbols "$(CART64_OUT)/main.sym" --vice "$(VICE64)" --output "$(OUT)/test/c64-cartridge"
	python3 c64/test_cartridge.py --crt "$(OUT)/moria8-c64.crt" --symbols "$(CART64_OUT)/main.sym" --vice "$(VICE64)" --output "$(OUT)/test/c64-cartridge-ntsc" --ntsc
test64-cartridge-persistence: cartridge64 disk64
	python3 c64/test_cartridge_persistence.py --crt "$(OUT)/moria8-c64.crt" --symbols "$(CART64_OUT)/main.sym" --disk-image "$(DISK64_IMAGE)" --disk-symbols "$(OUT64)/main.sym" --vice "$(VICE64)" --c1541 "$(C1541)" --output "$(OUT)/test/c64-cartridge-persistence"
	python3 c64/test_cartridge_persistence.py --crt "$(OUT)/moria8-c64.crt" --symbols "$(CART64_OUT)/main.sym" --disk-image "$(DISK64_IMAGE)" --disk-symbols "$(OUT64)/main.sym" --vice "$(VICE64)" --c1541 "$(C1541)" --output "$(OUT)/test/c64-cartridge-persistence-ntsc" --ntsc

$(OUT64)/legalui: $(C64_MAIN_PRG)
	@test -f "$@" || $(MAKE) --no-print-directory -B "$(C64_MAIN_PRG)"
	@test -f "$@"
$(OUTPLUS4)/legalui: $(PLUS4_MAIN_PRG)
	@test -f "$@" || $(MAKE) --no-print-directory -B "$(PLUS4_MAIN_PRG)"
	@test -f "$@"

test-legal-harness:
	python3 -B test_legal_harness.py
test64-legal: disk64 test-legal-harness
	python3 -B test_legal.py c64 --symbols "$(OUT64)/main.sym" --disk-image "$(DISK64_IMAGE)" --program "$(C64_MAIN_PRG)" --vice "$(VICE64)" --c1541 "$(C1541)" --output "$(OUT)/test/c64-legal"
test128-legal: disk128 test-legal-harness
	python3 -B test_legal.py c128 --symbols "$(OUT128)/main.sym" --disk-image "$(DISK128_IMAGE)" --vice "$(VICE128)" --c1541 "$(C1541)" --output "$(OUT)/test/c128-legal"
testplus4-legal: diskplus4 test-legal-harness
	python3 -B test_legal.py plus4 --symbols "$(OUTPLUS4)/main.sym" --disk-image "$(DISKPLUS4_IMAGE)" --vice "$(VICEPLUS4)" --c1541 "$(C1541)" --output "$(OUT)/test/plus4-legal"
test64-gain-stat: disk64
	python3 -B test_gain_stat_product.py c64 --symbols "$(OUT64)/main.sym" --disk-image "$(DISK64_IMAGE)" --program "$(C64_MAIN_PRG)" --vice "$(VICE64)" --output "$(OUT)/test/c64-gain-stat"
test128-gain-stat: disk128
	python3 -B test_gain_stat_product.py c128 --symbols "$(OUT128)/main.sym" --disk-image "$(DISK128_IMAGE)" --vice "$(VICE128)" --output "$(OUT)/test/c128-gain-stat"
testplus4-gain-stat: diskplus4
	python3 -B test_gain_stat_product.py plus4 --symbols "$(OUTPLUS4)/main.sym" --disk-image "$(DISKPLUS4_IMAGE)" --vice "$(VICEPLUS4)" --output "$(OUT)/test/plus4-gain-stat"

$(CART64_OUT)/legalui: $(CART64_OUT)/.main.stamp
	@test -f "$@" || { rm -f "$(CART64_OUT)/.main.stamp"; $(MAKE) "$(CART64_OUT)/.main.stamp"; }
	@test -f "$@"

# The Plus/4 c264 magic cart cartridge (shipping package, built by `make disk`
# and `make buildplus4`): isolated output directory and compile define so
# `build/plus4/` and `build/moria8-plus4.d64` stay byte-identical.
CARTPLUS4_OUT = $(abspath $(OUT)/plus4-cart)
cartridgeplus4: $(OUT)/moria8-plus4.crt $(CARTPLUS4_OUT)/moria8-plus4.bin

$(CARTPLUS4_OUT)/.main.stamp: $(PLUS4_SOURCES) $(VERSION_INC) $(PLUS4_TRAMPOLINES_INC) | ensure-kickass
	mkdir -p "$(CARTPLUS4_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(CARTPLUS4_OUT)" "$(PLUS4_MAIN_SRC)" $(KA_FLAGSPLUS4) -define PLUS4_CARTRIDGE -symbolfiledir "$(CARTPLUS4_OUT)" -o "$(CARTPLUS4_OUT)/moria4.prg"
	touch "$@"

$(CARTPLUS4_OUT)/.boot.stamp: plus4/cartridge_boot.s plus4/cartridge_contract.s | ensure-kickass
	mkdir -p "$(CARTPLUS4_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":CART_OUT=$(CARTPLUS4_OUT)" plus4/cartridge_boot.s -afo -showmem -symbolfiledir "$(CARTPLUS4_OUT)" -o "$(CARTPLUS4_OUT)/boot-unused.prg"
	touch "$@"

$(CARTPLUS4_OUT)/title: $(TITLE_SRC) $(VERSION_INC) | ensure-kickass
	mkdir -p "$(CARTPLUS4_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_4 -symbolfiledir "$(CARTPLUS4_OUT)" -o "$@"

$(CARTPLUS4_OUT)/legalui: $(CARTPLUS4_OUT)/.main.stamp
	@test -f "$@" || { rm -f "$(CARTPLUS4_OUT)/.main.stamp"; $(MAKE) "$(CARTPLUS4_OUT)/.main.stamp"; }
	@test -f "$@"

$(OUT)/moria8-plus4.crt $(CARTPLUS4_OUT)/moria8-plus4.bin &: $(CARTPLUS4_OUT)/.main.stamp $(CARTPLUS4_OUT)/legalui $(CARTPLUS4_OUT)/.boot.stamp $(CARTPLUS4_OUT)/title ../../tools/make_plus4_magic.py ../../tools/build_catalog.py ../shared/catalog/monster_catalog_spec.json $(CATALOG_DISK) $(CATALOG_SOURCES) $(PLUS4_ITEM_CATALOG_SOURCES) $(LICENSE_FILE) $(SOURCE_OFFER)
	python3 -B ../../tools/make_plus4_magic.py "$(CARTPLUS4_OUT)" "$(OUT)/moria8-plus4.crt"

$(CARTPLUS4_OUT)/catalog-test.prg: plus4/cartridge_test_catalog.s $(CARTPLUS4_OUT)/.main.stamp
	cp "$(CARTPLUS4_OUT)/main.sym" "$(CARTPLUS4_OUT)/cartridge_product_symbols.inc"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" plus4/cartridge_test_catalog.s -libdir "$(CARTPLUS4_OUT)" -afo -symbolfiledir "$(CARTPLUS4_OUT)" -o "$@"

testplus4-cartridge: testplus4-cartridge-assets testplus4-cartridge-persistence

testplus4-cartridge-assets: cartridgeplus4 $(CARTPLUS4_OUT)/catalog-test.prg
	python3 -B plus4/test_cartridge.py --selftest
	python3 -B ../../tools/check_plus4_magic.py "$(OUT)/moria8-plus4.crt" "$(CARTPLUS4_OUT)"
	cartconv -c "$(OUT)/moria8-plus4.crt"
	python3 -B plus4/test_cartridge.py --crt "$(OUT)/moria8-plus4.crt" --bin "$(CARTPLUS4_OUT)/moria8-plus4.bin" --symbols "$(CARTPLUS4_OUT)/main.sym" --vice "$(VICEPLUS4)" --output "$(OUT)/test/plus4-cartridge"
	python3 -B plus4/test_cartridge.py --crt "$(OUT)/moria8-plus4.crt" --bin "$(CARTPLUS4_OUT)/moria8-plus4.bin" --symbols "$(CARTPLUS4_OUT)/main.sym" --vice "$(VICEPLUS4)" --output "$(OUT)/test/plus4-cartridge-ntsc" --ntsc

testplus4-cartridge-persistence: cartridgeplus4 diskplus4
	python3 -B plus4/test_cartridge_persistence.py --crt "$(OUT)/moria8-plus4.crt" --symbols "$(CARTPLUS4_OUT)/main.sym" --disk-image "$(DISKPLUS4_IMAGE)" --disk-symbols "$(OUTPLUS4)/main.sym" --vice "$(VICEPLUS4)" --c1541 "$(C1541)" --output "$(OUT)/test/plus4-cartridge-persistence"
	python3 -B plus4/test_cartridge_persistence.py --crt "$(OUT)/moria8-plus4.crt" --symbols "$(CARTPLUS4_OUT)/main.sym" --disk-image "$(DISKPLUS4_IMAGE)" --disk-symbols "$(OUTPLUS4)/main.sym" --vice "$(VICEPLUS4)" --c1541 "$(C1541)" --output "$(OUT)/test/plus4-cartridge-persistence-ntsc" --ntsc

# The C128 Magic Desk 128 cartridge (shipping package, built by `make disk`
# and `make build128`): isolated output directory and compile define so
# `build/c128/` and `build/moria8-c128.{d64,d71,d81}` stay byte-identical.
CART128_OUT = $(abspath $(OUT)/c128-cart)
cartridge128: $(OUT)/moria8-c128.crt $(CART128_OUT)/moria8-c128.bin

$(CART128_OUT)/.main.stamp: $(C128_SOURCES) $(VERSION_INC) $(C128_TRAMPOLINES_INC) | ensure-kickass
	mkdir -p "$(CART128_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(CART128_OUT)" "$(C128_MAIN_SRC)" $(KA_FLAGS128) -define C128_CARTRIDGE -symbolfiledir "$(CART128_OUT)" -o "$(CART128_OUT)/moria128.prg"
	touch "$@"

$(CART128_OUT)/.boot.stamp: c128/cartridge_boot.s c128/cartridge_contract.s | ensure-kickass
	mkdir -p "$(CART128_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":CART_OUT=$(CART128_OUT)" c128/cartridge_boot.s -afo -showmem -symbolfiledir "$(CART128_OUT)" -o "$(CART128_OUT)/boot-unused.prg"
	touch "$@"

$(CART128_OUT)/title: $(TITLE_SRC) $(VERSION_INC) | ensure-kickass
	mkdir -p "$(CART128_OUT)"
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(TITLE_SRC)" -define TITLE_PLATFORM_128 -symbolfiledir "$(CART128_OUT)" -o "$@"

$(CART128_OUT)/legalui: $(CART128_OUT)/.main.stamp
	@test -f "$@" || { rm -f "$(CART128_OUT)/.main.stamp"; $(MAKE) "$(CART128_OUT)/.main.stamp"; }
	@test -f "$@"

$(CART128_OUT)/128.cex.prg: ../shared/catalog/monster_catalog_spec.json ../../tools/build_catalog.py | $(OUT)
	mkdir -p "$(CART128_OUT)"
	python3 -B ../../tools/build_catalog.py ext-rows --prg-addr 0xd000 --out "$@"

$(OUT)/moria8-c128.crt $(CART128_OUT)/moria8-c128.bin &: $(CART128_OUT)/.main.stamp $(CART128_OUT)/legalui $(CART128_OUT)/128.cex.prg $(CART128_OUT)/.boot.stamp $(CART128_OUT)/title ../../tools/make_c128_md128.py $(CATALOG_SOURCES) $(C128_ITEM_CAT_SOURCES) $(CATALOG_DISK) $(LICENSE_FILE) $(SOURCE_OFFER)
	python3 -B ../../tools/make_c128_md128.py "$(CART128_OUT)" "$(OUT)/moria8-c128.crt"

test128-cartridge: cartridge128 $(DISK128_IMAGE)
	python3 -B ../../tools/check_c128_md128.py --selftest
	python3 -B ../../tools/check_c128_md128.py "$(OUT)/moria8-c128.crt" "$(CART128_OUT)"
	python3 -B ../../tools/check_c128_payloads.py "$(CART128_OUT)"
	cartconv -c "$(OUT)/moria8-c128.crt"
	python3 -B c128/test_cartridge.py --selftest
	python3 -B c128/test_cartridge.py --crt "$(OUT)/moria8-c128.crt" --bin "$(CART128_OUT)/moria8-c128.bin" --symbols "$(CART128_OUT)/main.sym" --disk-image "$(DISK128_IMAGE)" --disk-symbols "$(OUT128)/main.sym" --vice "$(VICE128)" --c1541 "$(C1541)" --output "$(OUT)/test/c128-cartridge"
	python3 -B c128/test_cartridge.py --crt "$(OUT)/moria8-c128.crt" --bin "$(CART128_OUT)/moria8-c128.bin" --symbols "$(CART128_OUT)/main.sym" --disk-image "$(DISK128_IMAGE)" --disk-symbols "$(OUT128)/main.sym" --vice "$(VICE128)" --c1541 "$(C1541)" --output "$(OUT)/test/c128-cartridge-ntsc" --ntsc
	python3 -B common/breath_product_smoke.py --port c128-cart --boot-disk "$(DISK128_IMAGE)" --vs "$(CART128_OUT)/main.vs" --vice "$(VICE128)"

# ── VIC-20 UltiMem 8 MB Cartridge ─────────────────────────
$(OUTVIC20)/.assets.stamp: ../../tools/make_vic20_assets.py | $(OUTVIC20)
	python3 -B ../../tools/make_vic20_assets.py --out-dir "$(OUTVIC20)"
	touch "$@"

$(OUTVIC20)/item.cat: ../shared/item_catalog/item_catalog_spec.json ../../tools/build_item_catalog.py | $(OUTVIC20)
	python3 -B ../../tools/build_item_catalog.py --out "$(OUTVIC20)"
	mv -f "$(OUTVIC20)/ITEM.CAT" "$@"

$(OUTVIC20)/.boot.stamp: $(VIC20_BOOT_SRC) vic20/memory.s $(wildcard vic20/hal/*.s) | ensure-kickass $(OUTVIC20)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUTVIC20)" "$(VIC20_BOOT_SRC)" -libdir vic20 -afo -showmem -symbolfiledir "$(OVL_OUTVIC20)" -o "$(OUTVIC20)/boot-unused.prg"
	touch "$@"

$(OUTVIC20)/title.prg: $(VIC20_TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUTVIC20)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(VIC20_TITLE_SRC)" -define VIC20 -afo -symbolfiledir "$(OVL_OUTVIC20)" -o "$@"

$(OUTVIC20)/.main.stamp: $(VIC20_SOURCES) $(VERSION_INC) $(VIC20_TRAMPOLINES_INC) | ensure-kickass $(OUTVIC20)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUTVIC20)" "$(VIC20_MAIN_SRC)" $(KA_FLAGSVIC20) -symbolfiledir "$(OVL_OUTVIC20)" -o "$(OUTVIC20)/moria8.res.prg"
	touch "$@"

$(OUT)/moria8-vic20.crt $(OUT)/moria8-vic20.zip $(OUTVIC20)/moria8-vic20.bin &: $(OUTVIC20)/.main.stamp $(OUTVIC20)/.boot.stamp $(OUTVIC20)/title.prg $(OUTVIC20)/.assets.stamp $(OUTVIC20)/item.cat ../../tools/make_vic20_ultimem.py ../../tools/version_info.py ../../version.json $(LICENSE_FILE) $(SOURCE_OFFER)
	python3 -B ../../tools/make_vic20_ultimem.py --build-dir "$(OUTVIC20)" --data-dir ../../data --out-bin "$(OUTVIC20)/moria8-vic20.bin" --out-crt "$(OUT)/moria8-vic20.crt" --out-zip "$(OUT)/moria8-vic20.zip"
	@$(MAKE) --no-print-directory cleanup-source-symbols-vic20

testvic20-memory-contract-selftest:
	python3 -B vic20/check_memory_contract.py --selftest
	python3 -B ../../tools/make_vic20_assets.py --selftest
	python3 -B ../../tools/make_vic20_ultimem.py --selftest

testvic20-memory-contract: cartridgevic20 testvic20-memory-contract-selftest
	python3 -B vic20/check_memory_contract.py --build-dir "$(OUTVIC20)" --crt "$(OUT)/moria8-vic20.crt"

testvic20: testvic20-memory-contract
	python3 -B vic20/harness_smoke.py --crt "$(OUT)/moria8-vic20.crt" --symbols "$(OUTVIC20)/main.sym" --vice "$(VICEVIC20)" --c1541 "$(C1541)" --output "$(OUT)/test/vic20"

# ── VIC-20 Penultimate+3dcr (280 KB + SD2IEC) ─────────────
$(OUTVIC20_P3)/.assets.stamp: ../../tools/make_vic20_assets.py | $(OUTVIC20_P3)
	python3 -B ../../tools/make_vic20_assets.py --out-dir "$(OUTVIC20_P3)"
	touch "$@"

$(OUTVIC20_P3)/item.cat: ../shared/item_catalog/item_catalog_spec.json ../../tools/build_item_catalog.py | $(OUTVIC20_P3)
	python3 -B ../../tools/build_item_catalog.py --out "$(OUTVIC20_P3)"
	mv -f "$(OUTVIC20_P3)/ITEM.CAT" "$@"

$(OUTVIC20_P3)/title.prg: $(VIC20_TITLE_SRC) $(VERSION_INC) | ensure-kickass $(OUTVIC20_P3)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(VIC20_TITLE_SRC)" -define VIC20 -define VIC20_P3DCR -afo -symbolfiledir "$(OVL_OUTVIC20_P3)" -o "$@"

$(OUTVIC20_P3)/loader.prg: $(VIC20_P3_LOADER_SRC) vic20/memory.s | ensure-kickass $(OUTVIC20_P3)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" "$(VIC20_P3_LOADER_SRC)" -libdir vic20 -afo -showmem -symbolfiledir "$(OVL_OUTVIC20_P3)" -o "$@"

$(OUTVIC20_P3)/.main.stamp: $(VIC20_SOURCES) $(VERSION_INC) $(VIC20_TRAMPOLINES_INC) | ensure-kickass $(OUTVIC20_P3)
	$(JAVA) -jar "$(KICKASS_RESOLVED)" ":OVL_OUT=$(OVL_OUTVIC20_P3)" "$(VIC20_MAIN_SRC)" $(KA_FLAGSVIC20_P3) -symbolfiledir "$(OVL_OUTVIC20_P3)" -o "$(OUTVIC20_P3)/moria8.res.prg"
	touch "$@"

$(OUTVIC20_P3)/.p3bundle.stamp: $(OUTVIC20_P3)/.main.stamp $(OUTVIC20_P3)/loader.prg $(OUTVIC20_P3)/title.prg $(OUTVIC20_P3)/.assets.stamp $(OUTVIC20_P3)/item.cat ../../tools/make_vic20_p3.py ../../tools/version_info.py ../../version.json $(LICENSE_FILE) $(SOURCE_OFFER)
	python3 -B ../../tools/make_vic20_p3.py --build-dir "$(OUTVIC20_P3)" --data-dir ../../data --sd-dir "$(OUTVIC20_P3)/sd" --out-d64 "$(OUT)/moria8-vic20-p3.d64" --out-zip "$(OUT)/moria8-vic20-p3.zip" --c1541 "$(C1541)"
	@$(MAKE) --no-print-directory cleanup-source-symbols-vic20
	touch "$@"

buildvic20-p3: $(OUTVIC20_P3)/.p3bundle.stamp

testvic20-p3: buildvic20-p3 testvic20-p3-selftest
	@if python3 -B ../../tools/vice_config.py --has-flag "$(VICEVIC20_P3)" -penultimate280k $(VICEVIC20_P3_FLAGS); then \
		rm -rf "$(OUT)/test/vic20-p3/tour"; \
		VICEVIC20_P3="$(VICEVIC20_P3)" VICEVIC20_P3_FLAGS="$(VICEVIC20_P3_FLAGS)" \
		PYTHONPATH="../../playtest" python3 -B -m moria_playtest.tour vic20-p3 "$(OUT)/test/vic20-p3/tour"; \
	elif [ "$(strip $(REQUIRE_ALL_ROMS))" = "1" ]; then \
		echo "ERROR: '$(VICEVIC20_P3)' does not support -penultimate280k and REQUIRE_ALL_ROMS=1. Set VICEVIC20_P3=/path/to/patched/xvic." >&2; \
		exit 1; \
	else \
		echo "SKIP: testvic20-p3 runtime ('$(VICEVIC20_P3)' lacks -penultimate280k; set VICEVIC20_P3=/path/to/patched/xvic)"; \
	fi

testvic20-p3-selftest:
	python3 -B ../../tools/make_vic20_p3.py --selftest
