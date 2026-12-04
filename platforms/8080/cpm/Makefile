# Moria8 CP/M 2.2 Intel 8080 Platform Makefile

SJASMPLUS_DIR  ?= ../../../tools/sjasmplus
SJASMPLUS      ?= $(SJASMPLUS_DIR)/sjasmplus
Z80PACK_DIR    ?= ../../../tools/z80pack
Z80PACK_CPMSIM ?= $(Z80PACK_DIR)/cpmsim
Z80PACK_BOOT_DISK ?= $(Z80PACK_DIR)/disks/cpm22-boot.dsk
CPM_RUNNER     ?= $(OUTCPM)/runner/cpm_runner
CPM8080_MILESTONE ?= m5
CPM_RUN_ARGS   ?= /V

# Python tools and harnesses must not leave __pycache__ in source directories.
export PYTHONDONTWRITEBYTECODE := 1

OUT       ?= ../../../build
OUTCPM    = $(OUT)/cpm8080
ABSOUTCPM = $(abspath $(OUTCPM))

MAIN_ASM  = main.asm
OVL_ASMS  := $(sort $(wildcard ovl_*.asm))
OVL_BINS  := $(patsubst %.asm,$(OUTCPM)/%.ovl,$(OVL_ASMS))
OVL_SYMS  := $(patsubst %.asm,$(OUTCPM)/%.sym,$(OVL_ASMS))
OVL_LSTS  := $(patsubst %.asm,$(OUTCPM)/%.lst,$(OVL_ASMS))

COM_OUT   = $(OUTCPM)/MORIA8.COM
MAIN_SYM  = $(OUTCPM)/main.sym
MAIN_EXP  = $(OUTCPM)/main_exp.inc
MAIN_LST  = $(OUTCPM)/main.lst
DAT_OUT   = $(OUTCPM)/MORIA8.DAT
ASSETS_STAMP = $(OUTCPM)/.assets.stamp

ASSET_GEN = ../../../tools/build_z80_assets.py
DAT_GEN   = ../../../tools/make_cpm_dat.py
VERSION_FILE = ../../../version.json
VERSION_INFO_TOOL = ../../../tools/version_info.py
VERSION_STAMP = $(OUT)/.version.stamp
HARNESS   = harness_smoke.py

ifeq ($(filter clean,$(MAKECMDGOALS)),)
_VERSION_STAMP_ERR := $(shell mkdir -p "$(OUT)" && python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$(VERSION_STAMP)" 2>&1)
ifneq ($(strip $(_VERSION_STAMP_ERR)),)
$(error $(_VERSION_STAMP_ERR))
endif
endif

ASSET_INPUTS = ../../../data/huffman_strings.txt \
               ../../../platforms/shared/catalog/monster_catalog_spec.json \
               ../../../platforms/shared/item_catalog/item_catalog_spec.json \
               ../../../data/LICENSE \
               ../../../data/SOURCE-OFFER \
               $(VERSION_FILE) \
               $(VERSION_STAMP) \
               $(VERSION_INFO_TOOL) \
               $(ASSET_GEN) \
               $(DAT_GEN)

SJ_FLAGS  = --nologo -I. -I../../../core/8080 -I$(OUTCPM) --outprefix=$(ABSOUTCPM)/

ZIP_OUT   = $(OUT)/moria8-cpm8080.zip
SSSD8_OUT = $(OUT)/moria8-cpm8080-8inch.dsk

CPM8080_SOURCES := $(shell find . ../../../core/8080 -type f \( -name '*.asm' -o -name '*.inc' \) 2>/dev/null)

DAT_ALLOW_MISSING = $(if $(filter-out m4 m5 all,$(CPM8080_MILESTONE)),--allow-missing-overlays)

ifneq ($(filter clean,$(MAKECMDGOALS)),)
$(filter-out clean,$(MAKECMDGOALS)) $(OUTCPM) $(DAT_OUT) $(MAIN_SYM) $(MAIN_EXP) $(MAIN_LST) $(OVL_SYMS) $(OVL_LSTS) build disk run test test-memory-contract test-memory-contract-selftest test-runtime cpm-runner ensure-sjasmplus ensure-z80pack: | clean
$(ASSETS_STAMP) $(COM_OUT) $(OVL_BINS): clean
endif

.PHONY: all build disk run test test-memory-contract test-memory-contract-selftest test-runtime clean ensure-sjasmplus ensure-z80pack cpm-runner

all: build

ensure-sjasmplus:
ifeq ($(origin SJASMPLUS),file)
	@../../../tools/ensure_sjasmplus.sh "$(SJASMPLUS_DIR)" "$(SJASMPLUS)"
else
	@../../../tools/ensure_sjasmplus.sh --custom "$(SJASMPLUS_DIR)" "$(SJASMPLUS)"
endif

ensure-z80pack:
ifeq ($(origin Z80PACK_CPMSIM),file)
	@../../../tools/ensure_z80pack.sh "$(Z80PACK_DIR)" "$(Z80PACK_CPMSIM)"
else
	@../../../tools/ensure_z80pack.sh --custom "$(Z80PACK_DIR)" "$(Z80PACK_CPMSIM)"
endif

cpm-runner:
ifeq ($(origin CPM_RUNNER),file)
	$(MAKE) -C ../../../tools/cpm_runner OUT_DIR="$(ABSOUTCPM)/runner" OUT_BIN="$(ABSOUTCPM)/runner/cpm_runner" all
else
	@(test -x "$(CPM_RUNNER)" || command -v "$(CPM_RUNNER)" >/dev/null 2>&1) || { echo "ERROR: custom CPM_RUNNER not found or not executable: $(CPM_RUNNER)" >&2; exit 1; }
endif

$(VERSION_STAMP): $(VERSION_FILE) $(VERSION_INFO_TOOL)
	@mkdir -p "$(OUT)"
	python3 -B "$(VERSION_INFO_TOOL)" --version-file "$(VERSION_FILE)" --write-stamp "$@"

$(OUTCPM):
	@mkdir -p "$(OUTCPM)"

$(ASSETS_STAMP): $(ASSET_INPUTS) | $(OUTCPM)
	@mkdir -p "$(OUTCPM)"
	python3 -B "$(ASSET_GEN)" --out-dir "$(OUTCPM)" --port cpm8080
	python3 -B "$(DAT_GEN)" --arch 8080 --out-dir "$(OUTCPM)" --emit-inc-only
	@touch "$@"

$(COM_OUT): $(MAIN_ASM) $(CPM8080_SOURCES) $(ASSETS_STAMP) | ensure-sjasmplus $(OUTCPM)
	@mkdir -p "$(OUTCPM)"
	"$(SJASMPLUS)" $(SJ_FLAGS) --sym="$(MAIN_SYM)" --exp="$(MAIN_EXP)" --lst="$(MAIN_LST)" "$(MAIN_ASM)"

$(MAIN_SYM): $(COM_OUT)
	@test -f "$@"

$(MAIN_EXP): $(COM_OUT)
	@test -f "$@"

$(MAIN_LST): $(COM_OUT)
	@test -f "$@"

$(OUTCPM)/ovl_%.ovl: ovl_%.asm $(MAIN_SYM) $(MAIN_EXP) $(CPM8080_SOURCES) $(ASSETS_STAMP) | ensure-sjasmplus $(OUTCPM)
	@mkdir -p "$(OUTCPM)"
	"$(SJASMPLUS)" $(SJ_FLAGS) --sym="$(OUTCPM)/ovl_$*.sym" --lst="$(OUTCPM)/ovl_$*.lst" "$<"

$(OUTCPM)/ovl_%.sym: $(OUTCPM)/ovl_%.ovl
	@test -f "$@"

$(OUTCPM)/ovl_%.lst: $(OUTCPM)/ovl_%.ovl
	@test -f "$@"

build: $(ASSETS_STAMP)
	@$(MAKE) "$(COM_OUT)" $(OVL_BINS)
	python3 -B "$(DAT_GEN)" --arch 8080 --out-dir "$(OUTCPM)" $(DAT_ALLOW_MISSING)

disk: build
	python3 -B ../../../tools/make_cpm_disk.py --port cpm8080 --build-dir "$(OUTCPM)" --zip "$(ZIP_OUT)" --sssd8 "$(SSSD8_OUT)"

test-memory-contract-selftest: | ensure-sjasmplus
	python3 -B "$(ASSET_GEN)" --selftest
	python3 -B "$(DAT_GEN)" --selftest
	python3 -B ../../../tools/make_cpm_disk.py --selftest
	python3 -B check_memory_contract.py --selftest

test-memory-contract: build test-memory-contract-selftest
	python3 -B check_memory_contract.py --build-dir "$(OUTCPM)" --lst-dir "$(OUTCPM)" --milestone "$(CPM8080_MILESTONE)"

test-runtime: disk cpm-runner ensure-z80pack ensure-sjasmplus
	$(MAKE) -C ../../../tools/cpm_runner OUT_DIR="$(ABSOUTCPM)/runner" OUT_BIN="$(ABSOUTCPM)/runner/cpm_runner" test
	python3 -B "$(HARNESS)" --runner "$(CPM_RUNNER)" --cpmsim "$(Z80PACK_CPMSIM)" --boot-disk "$(Z80PACK_BOOT_DISK)" --sjasmplus "$(SJASMPLUS)" --build-dir "$(OUTCPM)" --all

test: test-memory-contract test-runtime

run: build cpm-runner
	"$(CPM_RUNNER)" --cpu 8080 --max-steps 0 --workdir "$(OUTCPM)" "$(COM_OUT)" $(CPM_RUN_ARGS)

clean:
	rm -rf "$(OUTCPM)" "$(ZIP_OUT)" "$(SSSD8_OUT)"
