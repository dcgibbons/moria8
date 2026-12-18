.PHONY: all build build64 build128 buildplus4 buildvic20 buildvic20-p3 cartridge64 cartridge128 cartridgeplus4 cartridgevic20 disk disk64 disk128 diskplus4 diskvic20 run run64 run128 run128-cart runplus4 runplus4-cart runvic20 runvic20-pal runvic20-p3 runvic20-p3-pal \
	test test64-legal test128-legal testplus4-legal test-disk test-disk-static test-disk-debt test64 test64-cartridge test64-cartridge-persistence test128 test128-guards test128-units test128-boot test128-town test128-cache test128-diag test128-fast test128-fast-smoke test128-soak-long test128-cartridge testplus4 testplus4-build testplus4-runtime testplus4-cartridge testplus4-cartridge-assets testplus4-cartridge-persistence testvic20 testvic20-memory-contract testvic20-memory-contract-selftest testvic20-p3 testvic20-p3-selftest clean \
	check-zp check-6502-lint check-hal-boundaries check-item-docs check-deps docs-pdf report-budgets version-info check-release-clean ensure-kickass kickass tools-ready tools-ready-apple2 tools-ready-cpm-shared tools-ready-cpm tools-ready-cpm8080 \
	test-prebuild test-stage-c64 test-stage-c128 test-stage-plus4 test-stage-vic20 test-stage-apple2 test-stage-cx16 test-stage-atari8 test-stage-bbcmaster test-stage-cpm test-stage-cpm8080 FORCE \
	buildapple2 diskapple2 runapple2 testapple2 testapple2-smoke testapple2-runtime testapple2-memory-contract testapple2-memory-contract-selftest \
	buildcx16 diskcx16 cartridgecx16 runcx16 runcx16-cart testcx16 testcx16-smoke testcx16-runtime testcx16-cartridge testcx16-memory-contract testcx16-memory-contract-selftest \
	buildatari8 diskatari8 cartridgeatari8 runatari8 runatari8-130xe runatari8-cart runatari8-cart-130xe testatari8 testatari8-smoke testatari8-fast-smoke testatari8-runtime testatari8-cartridge testatari8-memory-contract testatari8-memory-contract-selftest \
	buildbbcmaster diskbbcmaster runbbcmaster testbbcmaster testbbcmaster-smoke testbbcmaster-fast-smoke testbbcmaster-runtime testbbcmaster-memory-contract testbbcmaster-memory-contract-selftest \
	buildcpm diskcpm cpm-runner runcpm testcpm testcpm-smoke testcpm-runtime testcpm-memory-contract testcpm-memory-contract-selftest \
	buildcpm8080 diskcpm8080 cpm8080-runner runcpm8080 testcpm8080 testcpm8080-smoke testcpm8080-runtime testcpm8080-memory-contract testcpm8080-memory-contract-selftest \
	artifact artifact-checksums artifacts \
	playtest-check playtest-check-only playtest-queue playtest-queue-status playtest-queue-rebuild playtest-queue-stop-balrog playtest-queue-records-rebuild playtest-subqueue playtest-subqueue-cancel playtest-strategy-evidence playtest-ab playtest-smoke playtest-tour playtest-gate playtest-m0-report playtest-session playtest-qualify playtest-disk \
	playtest-regress playtest-repro playtest-dashboard playtest-publish playtest-selftest \
	webplay-selftest webplay-stats-selftest webplay-stage webplay-publish webplay-serve

# Python tools and harnesses must not leave __pycache__ in source directories.
export PYTHONDONTWRITEBYTECODE := 1

ifneq ($(filter clean,$(MAKECMDGOALS)),)
$(filter-out clean,$(MAKECMDGOALS)): | clean
endif

# Emulator test runs get a private network namespace (tools/isolated.sh), so
# fixed monitor ports never collide with other runs on the same machine.
# ISOLATE=auto (default) isolates when the kernel allows it, ISOLATE=1 requires
# it, ISOLATE=0 disables it. Downloads happen first, outside the namespace.
ISOLATE ?= auto
export ISOLATE
REQUIRE_ALL_ROMS ?= 0
export REQUIRE_ALL_ROMS
BUILD_CHANNEL ?= auto
BUILD_NUM ?=
VERSION_SUFFIX ?=
ALLOW_DIRTY_RELEASE ?= 0
export BUILD_CHANNEL BUILD_NUM VERSION_SUFFIX ALLOW_DIRTY_RELEASE
ISOLATED = tools/isolated.sh

all:
	$(MAKE) -C platforms/commodore all
	$(MAKE) -C platforms/apple2 build
	$(MAKE) -C platforms/cx16 build
	$(MAKE) -C platforms/atari8 build
	$(MAKE) -C platforms/bbcmaster build
	$(MAKE) -C platforms/z80/cpm build
	$(MAKE) -C platforms/8080/cpm build

build:
	$(MAKE) -C platforms/commodore build
	$(MAKE) -C platforms/apple2 build
	$(MAKE) -C platforms/cx16 build
	$(MAKE) -C platforms/atari8 build
	$(MAKE) -C platforms/bbcmaster build
	$(MAKE) -C platforms/z80/cpm build
	$(MAKE) -C platforms/8080/cpm build

disk:
	$(MAKE) -C platforms/commodore disk
	$(MAKE) -C platforms/apple2 disk
	$(MAKE) -C platforms/cx16 disk
	$(MAKE) -C platforms/atari8 disk
	$(MAKE) -C platforms/bbcmaster disk
	$(MAKE) -C platforms/z80/cpm disk
	$(MAKE) -C platforms/8080/cpm disk

build64 build128 buildplus4 buildvic20 buildvic20-p3 cartridge64 cartridge128 cartridgeplus4 cartridgevic20 disk64 disk128 diskplus4 diskvic20 run run64 run128 run128-cart runplus4 runplus4-cart runvic20 runvic20-pal runvic20-p3 runvic20-p3-pal \
check-zp check-6502-lint check-hal-boundaries ensure-kickass kickass testvic20-memory-contract testvic20-memory-contract-selftest testvic20-p3-selftest:
	$(MAKE) -C platforms/commodore $@

test64-legal test128-legal testplus4-legal test-disk test-disk-static test-disk-debt test64 test128 test128-guards test128-units test128-boot test128-town test128-cache test128-diag test128-fast test128-fast-smoke test128-soak-long testplus4 testplus4-build testplus4-runtime testplus4-cartridge testplus4-cartridge-assets testplus4-cartridge-persistence testvic20 testvic20-p3: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/commodore $@

# Tool downloads (KickAssembler; AppleCommander and ProDOS for Apple images)
# must happen outside the isolated namespace, which has no network.
tools-ready:
	$(MAKE) -C platforms/commodore ensure-kickass

tools-ready-apple2: tools-ready
	$(MAKE) -C platforms/apple2 ensure-ac ensure-prodos

tools-ready-cpm-shared:
	$(MAKE) -C platforms/8080/cpm ensure-sjasmplus
	$(MAKE) -C platforms/z80/cpm ensure-runcpm

tools-ready-cpm: tools-ready-cpm-shared
	$(MAKE) -C platforms/z80/cpm ensure-ctools

tools-ready-cpm8080: tools-ready-cpm-shared
	$(MAKE) -C platforms/8080/cpm ensure-z80pack

clean:
	$(MAKE) -C platforms/commodore clean
	$(MAKE) -C platforms/apple2 clean
	$(MAKE) -C platforms/cx16 clean
	$(MAKE) -C platforms/atari8 clean
	$(MAKE) -C platforms/bbcmaster clean
	$(MAKE) -C platforms/z80/cpm clean
	$(MAKE) -C platforms/8080/cpm clean

# `make test` runs one up-front build, then ten isolated stages. They are
# independent (each writes only its own build/test/<platform> scratch), so
# `make -j8 -O test` runs them in parallel; plain `make test` runs them in
# order. The C64 and Plus/4 stages run test64 and testplus4; the C128 stage
# runs the full test128 suite, not the test128-fast subsets.
TEST_STAGES = test-stage-c64 test-stage-c128 test-stage-plus4 test-stage-vic20 test-stage-apple2 test-stage-cx16 \
	test-stage-atari8 test-stage-bbcmaster test-stage-cpm test-stage-cpm8080

test: $(TEST_STAGES)

# docs/WIZARD.md and docs/FEATURE_MAP.md section 8.3.1 against the item
# catalog: an item added without its doc rows fails here (static, no emulator).
check-item-docs:
	python3 tools/check_wizard_doc.py --selftest
	python3 tools/check_wizard_doc.py
	python3 -B tools/huff_encoder.py --check

check-deps:
	MAKE="$(MAKE)" python3 -B tools/check_deps.py $(if $(MODE),--mode $(MODE))

docs-pdf:
	python3 -B tools/build_doc_pdfs.py

report-budgets:
	python3 tools/report_memory_budgets.py

version-info:
	python3 -B tools/version_info.py --summary

test-prebuild: tools-ready-apple2 tools-ready-cpm tools-ready-cpm8080
	python3 -B tools/version_info.py --selftest
	python3 -B tools/vice_config.py --selftest
	python3 -B tools/check_deps.py --selftest
	$(MAKE) check-item-docs
	$(MAKE) check-hal-boundaries
	$(MAKE) check-zp
	$(MAKE) check-6502-lint
	$(MAKE) build
	python3 -B tools/check_overlay_calls.py --check-sym
	$(MAKE) -C platforms/commodore disk
	$(MAKE) -C platforms/commodore test-disk-static
	$(MAKE) -C platforms/commodore testvic20-memory-contract
	$(MAKE) -C platforms/apple2 disk
	$(MAKE) -C platforms/apple2 test-memory-contract
	$(MAKE) -C platforms/cx16 disk
	$(MAKE) -C platforms/cx16 test-memory-contract
	$(MAKE) -C platforms/atari8 test-memory-contract
	$(MAKE) -C platforms/atari8 disk
	$(MAKE) -C platforms/bbcmaster disk
	$(MAKE) -C platforms/bbcmaster test-memory-contract
	$(MAKE) -C platforms/z80/cpm test-memory-contract
	$(MAKE) -C platforms/z80/cpm disk
	$(MAKE) -C platforms/8080/cpm test-memory-contract
	$(MAKE) -C platforms/8080/cpm disk
	$(MAKE) cpm-runner
	python3 -B tools/check_save_schema.py --selftest
	python3 -B tools/check_save_schema.py
	python3 -B tools/check_item_catalog_ports.py --selftest
	python3 -B tools/check_item_catalog_ports.py
	$(MAKE) playtest-check-only

test-stage-c64: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/commodore test64
	$(ISOLATED) $(MAKE) -C platforms/commodore test64-cartridge

test-stage-c128: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/commodore test128

test-stage-plus4: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/commodore testplus4
	$(ISOLATED) $(MAKE) -C platforms/commodore testplus4-cartridge

test-stage-vic20: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/commodore testvic20
	$(ISOLATED) $(MAKE) -C platforms/commodore testvic20-p3

test-stage-apple2: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/apple2 test-runtime

test-stage-cx16: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-runtime
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-cartridge

test-stage-atari8: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-runtime
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-cartridge

test-stage-bbcmaster: test-prebuild
	$(ISOLATED) $(MAKE) -C platforms/bbcmaster test-runtime

test-stage-cpm: test-prebuild
	$(MAKE) -C platforms/z80/cpm test-runtime

test-stage-cpm8080: test-prebuild
	$(MAKE) -C platforms/8080/cpm test-runtime

# AI playtester (docs/AI_PLAYTEST_DESIGN.md). playtest-check and
# playtest-dashboard do not launch an emulator; every other playtest-* target
# launches VICE (see AGENTS.md).
PLAYTEST_PY = PYTHONPATH=playtest PYTHONDONTWRITEBYTECODE=1 python3
# Emulator-launching playtest runs are isolated; the dashboard serves HTTP on
# localhost and must stay outside the namespace.
PLAYTEST_RUN = $(ISOLATED) env PYTHONPATH=playtest PYTHONDONTWRITEBYTECODE=1 python3
GOAL ?= enter_dungeon
WORKERS ?= 4
PLAYTEST_SEEDS = $(if $(SEEDS),--seeds $(SEEDS))
# CHARACTER=human-warrior etc. (playtest/moria_playtest/goals.py CHARACTERS)
PLAYTEST_CHARACTER = $(if $(CHARACTER),--character $(CHARACTER))
# PORT=plus4, c128, apple2, atari8, bbcmaster, cx16, vic20, or vic20-p3 plays
# another port (playtest/moria_playtest/ports.py, §21); the Plus/4 takes
# PLAYTEST_PLUS4_KERNAL with PLAYTEST_DOS1541 (an optional JiffyDOS pair), the C128 takes
# PLAYTEST_C128_KERNAL with PLAYTEST_DOS1571 (an optional pair), vic20-p3 takes
# VICEVIC20_P3=/path/to/patched/xvic and optional VICEVIC20_P3_FLAGS, the MAME ports
# A2ROMS, ATARI8ROMS or BBCMROMS, the X16 X16EMU and X16ROM; PLAYTEST_X16_BLOCK=1
# reads the X16 a block at a time, with an x16emu patched for it (docs/BACKLOG.md).
PORT ?= c64
PLAYTEST_DISK = $(or $(PLAYTEST_DISK_$(PORT)),disk64)
PLAYTEST_DISK_c64 = disk64
PLAYTEST_DISK_c64-noreu = disk64
PLAYTEST_DISK_c64-cart = disk64 cartridge64
PLAYTEST_DISK_plus4 = diskplus4
PLAYTEST_DISK_plus4-cart = diskplus4 cartridgeplus4
PLAYTEST_DISK_c128 = disk128
PLAYTEST_DISK_c128-256k = disk128
PLAYTEST_DISK_c128-cart = disk128 cartridge128
PLAYTEST_DISK_vic20 = cartridgevic20
PLAYTEST_DISK_vic20-p3 = buildvic20-p3
PLAYTEST_DISK_apple2 = diskapple2
PLAYTEST_DISK_atari8 = diskatari8
PLAYTEST_DISK_atari8-cart = diskatari8 cartridgeatari8
PLAYTEST_DISK_bbcmaster = diskbbcmaster
PLAYTEST_DISK_cx16 = buildcx16
PLAYTEST_DISK_cx16-cart = cartridgecx16
PLAYTEST_DISK_cpm = diskcpm cpm-runner
PLAYTEST_DISK_cpm8080 = diskcpm8080 cpm8080-runner
PLAYTEST_DISK_cpm-c128 = diskcpm
PLAYTEST_PORT = --port $(PORT)

playtest-check: build64 cartridge64 buildplus4 cartridgeplus4 build128 cartridge128 buildvic20 buildvic20-p3 cartridgevic20 buildapple2 buildatari8 cartridgeatari8 buildbbcmaster buildcx16 cartridgecx16 buildcpm buildcpm8080
	$(PLAYTEST_PY) -m moria_playtest.check

playtest-check-only:
	$(PLAYTEST_PY) -m moria_playtest.check

playtest-smoke: disk64
	$(PLAYTEST_RUN) -m moria_playtest.smoke

playtest-tour: $(PLAYTEST_DISK)
	rm -rf build/playtest/tour-$(PORT)
	$(PLAYTEST_RUN) -m moria_playtest.tour $(PORT) build/playtest/tour-$(PORT)

# The bot on every port and cartridge from fixed seeds, before a pre-PR/release
# merge: a game finding or a run error fails it (moria_playtest/gate.py).
# When TARGETS=... is given, only build those ports' media instead of all targets.
PLAYTEST_GATE_COMMA := ,
PLAYTEST_GATE_ALL_DEPS = disk64 cartridge64 diskplus4 cartridgeplus4 disk128 cartridge128 cartridgevic20 buildvic20-p3 diskapple2 diskatari8 \
		cartridgeatari8 diskbbcmaster buildcx16 cartridgecx16 diskcpm cpm-runner diskcpm8080 cpm8080-runner
PLAYTEST_GATE_DEPS = $(if $(TARGETS),$(sort $(foreach t,$(subst $(PLAYTEST_GATE_COMMA), ,$(TARGETS)),$(or $(PLAYTEST_DISK_$(t)),disk64))),$(PLAYTEST_GATE_ALL_DEPS))
playtest-gate: $(PLAYTEST_GATE_DEPS)
	$(PLAYTEST_PY) -m moria_playtest.gate $(if $(GATE_WORKERS),--workers $(GATE_WORKERS)) \
		$(if $(TARGETS),--targets $(TARGETS)) $(if $(GATE_ALLOW_SKIP),--allow-skip)

playtest-m0-report: disk64
	$(PLAYTEST_RUN) -m moria_playtest.m0

# Disk, save/load, quick-save, Hall of Fame, and required-load edge cases through the real
# UI (VICE C64/Plus4/C128/VIC-20/cartridges, MAME Apple IIe/Atari8/BBC, CX16, CP/M); SCENARIOS=a,b filters.
playtest-disk: $(PLAYTEST_DISK)
	$(PLAYTEST_RUN) -m moria_playtest.disk $(PLAYTEST_PORT) $(if $(SCENARIOS),--scenarios $(SCENARIOS)) $(PLAYTEST_ARGS)

playtest-session: $(PLAYTEST_DISK)
	$(PLAYTEST_RUN) -m moria_playtest.session $(PLAYTEST_PORT) --goal $(GOAL) --workers $(WORKERS) $(PLAYTEST_SEEDS) $(PLAYTEST_CHARACTER) $(PLAYTEST_ARGS)

playtest-qualify: $(PLAYTEST_DISK)
	$(PLAYTEST_RUN) -m moria_playtest.session $(PLAYTEST_PORT) --qualify --goal $(GOAL) --workers $(WORKERS) $(PLAYTEST_SEEDS) $(PLAYTEST_CHARACTER) $(PLAYTEST_ARGS)

playtest-regress: $(PLAYTEST_DISK)
	$(PLAYTEST_RUN) -m moria_playtest.session $(PLAYTEST_PORT) --regress --workers $(WORKERS) $(PLAYTEST_CHARACTER) $(PLAYTEST_ARGS)

playtest-repro: disk64
	$(PLAYTEST_RUN) -m moria_playtest.repro $(FINDING)

playtest-dashboard:
	$(PLAYTEST_PY) -m moria_playtest.dashboard

# Publishes the dashboard as static files with rsync over SSH, every 30 s:
# PLAYTEST_PUBLISH_TARGET (user@host:/path/) and PLAYTEST_PUBLISH_KEY come from
# the caller's environment. PLAYTEST_PUBLISH_ARGS: --once, --no-push, --every N.
playtest-publish:
	$(PLAYTEST_PY) -m moria_playtest.publish $(PLAYTEST_PUBLISH_ARGS)

# Static Commander X16 web player (play.moria8.org):
# X16EMU_WASM_ZIP, WEBPLAY_PUBLISH_TARGET, and WEBPLAY_PUBLISH_KEY come from
# the caller's environment.
X16EMU_WASM_ZIP ?=
WEBPLAY_PUBLISH_TARGET ?=
WEBPLAY_PUBLISH_KEY ?=

webplay-stats-selftest:
	python3 -B tools/webplay_stats.py --selftest

webplay-selftest: webplay-stats-selftest
	python3 -B tools/webplay_stage.py --selftest

webplay-stage: cartridgecx16
	python3 -B tools/webplay_stage.py stage

webplay-publish: webplay-stage
	python3 -B tools/webplay_stage.py publish --no-stage

webplay-serve: webplay-stage
	python3 -m http.server 8766 --bind 127.0.0.1 --directory build/webplay

# The continuous queue (§23.4): the service (a systemd user unit runs
# `make -s playtest-queue`; it fetches, so it runs outside the network
# namespace and starts each run inside one), its status, and subqueues
# (§23.5): NAME=..., GOAL=... or REGRESS=1, CHARACTERS=all|a,b, SEEDS=...,
# RANDOM_SEEDS=N, QUEUE_BUILD=tree|commit|main; PLAYTEST_QUEUE_ARGS passes more.
playtest-queue:
	$(PLAYTEST_PY) -m moria_playtest.queue serve

playtest-queue-status:
	$(PLAYTEST_PY) -m moria_playtest.queue status

playtest-queue-rebuild:
	$(PLAYTEST_PY) -m moria_playtest.queue rebuild$(if $(RESTART_BALROG), --restart-balrog)

# End the named characters' live Balrog runs (CHARACTERS=half-troll-priest,...).
playtest-queue-stop-balrog:
	$(PLAYTEST_PY) -m moria_playtest.queue stop-balrog --characters "$(CHARACTERS)"

# Re-creates var/moria8/queue.db from runs.jsonl (§23.10).
playtest-queue-records-rebuild:
	$(PLAYTEST_PY) -m moria_playtest.records rebuild

playtest-subqueue:
	$(PLAYTEST_PY) -m moria_playtest.queue submit --name $(NAME) $(if $(filter-out file,$(origin GOAL)),--goal $(GOAL)) \
		$(if $(REGRESS),--regress) $(if $(CHARACTERS),--characters $(CHARACTERS)) \
		$(if $(SEEDS),--seeds $(SEEDS)) $(if $(RANDOM_SEEDS),--random-seeds $(RANDOM_SEEDS)) \
		$(if $(QUEUE_BUILD),--build $(QUEUE_BUILD)) --platforms $(PORT) $(PLAYTEST_QUEUE_ARGS)

# The evidence behind the strategy guide (§23.7): var/moria8/strategy-evidence.md
# from the queue's run records. Reads files only.
playtest-strategy-evidence:
	$(PLAYTEST_PY) -m moria_playtest.strategy

playtest-subqueue-cancel:
	$(PLAYTEST_PY) -m moria_playtest.queue cancel --name $(NAME) $(if $(CHARACTERS),--characters $(CHARACTERS))

# An A/B subqueue (§23.10): NAME=..., GOAL=... (default deep), CHARACTERS=a,b,
# SEEDS=... or RANDOM_SEEDS=N (drawn once, both arms play them), VARIANT_A=...
# and VARIANT_B=... (e.g. tactics=-dangerous; empty: the goal as defined).
# `python3 -m moria_playtest.queue report --name NAME` prints the comparison.
playtest-ab:
	$(PLAYTEST_PY) -m moria_playtest.queue ab --name $(NAME) --goal $(if $(filter-out file,$(origin GOAL)),$(GOAL),deep) \
		$(if $(CHARACTERS),--characters $(CHARACTERS)) \
		$(if $(SEEDS),--seeds $(SEEDS)) $(if $(RANDOM_SEEDS),--random-seeds $(RANDOM_SEEDS)) \
		--variant-a '$(VARIANT_A)' --variant-b '$(VARIANT_B)' \
		$(if $(QUEUE_BUILD),--build $(QUEUE_BUILD)) --platforms $(PORT) $(PLAYTEST_QUEUE_ARGS)

playtest-selftest:
	$(PLAYTEST_RUN) -m moria_playtest.selftest

buildapple2:
	$(MAKE) -C platforms/apple2 build

diskapple2:
	$(MAKE) -C platforms/apple2 disk

runapple2:
	$(MAKE) -C platforms/apple2 run

testapple2: testapple2-memory-contract

testapple2-smoke: testapple2-runtime

testapple2-runtime: testapple2-memory-contract tools-ready-apple2
	$(ISOLATED) $(MAKE) -C platforms/apple2 test-runtime

testapple2-memory-contract:
	$(MAKE) -C platforms/apple2 test-memory-contract

testapple2-memory-contract-selftest:
	$(MAKE) -C platforms/apple2 test-memory-contract-selftest

buildcx16:
	$(MAKE) -C platforms/cx16 build

diskcx16:
	$(MAKE) -C platforms/cx16 disk

cartridgecx16:
	$(MAKE) -C platforms/cx16 cartridge

runcx16:
	$(MAKE) -C platforms/cx16 run

runcx16-cart:
	$(MAKE) -C platforms/cx16 run-cart

testcx16: testcx16-memory-contract tools-ready
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-runtime
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-cartridge

testcx16-smoke: testcx16-runtime

testcx16-runtime: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-runtime

testcx16-cartridge: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/cx16 test-cartridge

testcx16-memory-contract:
	$(MAKE) -C platforms/cx16 test-memory-contract

testcx16-memory-contract-selftest:
	$(MAKE) -C platforms/cx16 test-memory-contract-selftest

buildatari8:
	$(MAKE) -C platforms/atari8 build

diskatari8:
	$(MAKE) -C platforms/atari8 disk

cartridgeatari8:
	$(MAKE) -C platforms/atari8 cartridge

runatari8:
	$(MAKE) -C platforms/atari8 run

runatari8-130xe:
	$(MAKE) -C platforms/atari8 run-130xe

runatari8-cart:
	$(MAKE) -C platforms/atari8 run-cart

runatari8-cart-130xe:
	$(MAKE) -C platforms/atari8 run-cart-130xe

testatari8: testatari8-memory-contract tools-ready
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-runtime
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-cartridge

testatari8-smoke: testatari8-runtime

testatari8-fast-smoke: testatari8-memory-contract tools-ready
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-fast-smoke

testatari8-runtime: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-runtime

testatari8-cartridge: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/atari8 test-cartridge

testatari8-memory-contract: tools-ready
	$(MAKE) -C platforms/atari8 test-memory-contract

testatari8-memory-contract-selftest:
	$(MAKE) -C platforms/atari8 test-memory-contract-selftest

buildbbcmaster:
	$(MAKE) -C platforms/bbcmaster build

diskbbcmaster:
	$(MAKE) -C platforms/bbcmaster disk

runbbcmaster:
	$(MAKE) -C platforms/bbcmaster run

testbbcmaster: testbbcmaster-memory-contract tools-ready
	$(ISOLATED) $(MAKE) -C platforms/bbcmaster test-runtime

testbbcmaster-smoke: testbbcmaster-runtime

testbbcmaster-fast-smoke: testbbcmaster-memory-contract tools-ready
	$(ISOLATED) $(MAKE) -C platforms/bbcmaster test-fast-smoke

testbbcmaster-runtime: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/bbcmaster test-runtime

testbbcmaster-memory-contract: tools-ready
	$(MAKE) -C platforms/bbcmaster test-memory-contract

testbbcmaster-memory-contract-selftest:
	$(MAKE) -C platforms/bbcmaster test-memory-contract-selftest

buildcpm:
	$(MAKE) -C platforms/z80/cpm build

diskcpm:
	$(MAKE) -C platforms/z80/cpm disk

cpm-runner:
	$(MAKE) -C platforms/z80/cpm cpm-runner

runcpm:
	$(MAKE) -C platforms/z80/cpm run

testcpm: testcpm-memory-contract
	$(MAKE) -C platforms/z80/cpm test-runtime

testcpm-smoke: testcpm-runtime

testcpm-runtime: testcpm-memory-contract
	$(MAKE) -C platforms/z80/cpm test-runtime

testcpm-memory-contract:
	$(MAKE) -C platforms/z80/cpm test-memory-contract

testcpm-memory-contract-selftest:
	$(MAKE) -C platforms/z80/cpm test-memory-contract-selftest

buildcpm8080:
	$(MAKE) -C platforms/8080/cpm build

diskcpm8080:
	$(MAKE) -C platforms/8080/cpm disk

cpm8080-runner:
	$(MAKE) -C platforms/8080/cpm cpm-runner

runcpm8080:
	$(MAKE) -C platforms/8080/cpm run

testcpm8080: testcpm8080-memory-contract
	$(MAKE) -C platforms/8080/cpm test-runtime

testcpm8080-smoke: testcpm8080-runtime

testcpm8080-runtime: testcpm8080-memory-contract
	$(MAKE) -C platforms/8080/cpm test-runtime

testcpm8080-memory-contract:
	$(MAKE) -C platforms/8080/cpm test-memory-contract

testcpm8080-memory-contract-selftest:
	$(MAKE) -C platforms/8080/cpm test-memory-contract-selftest

# ── Release artifacts (all ten ports) ────────────────────
# Image freshness is owned by the sub-makefiles; these rules always delegate.
GPG         ?= gpg
GPG_SIGN_FLAGS ?= --armor --detach-sign
SHA256      ?= $(if $(SHASUM),$(SHASUM) -a 256,$(if $(shell command -v sha256sum 2>/dev/null),sha256sum,shasum -a 256))

BUILD       ?= build

DISK64_IMAGE       = $(BUILD)/moria8-c64.d64
CART64_IMAGE       = $(BUILD)/moria8-c64.crt
DISK128_D64_IMAGE  = $(BUILD)/moria8-c128.d64
DISK128_D71_IMAGE  = $(BUILD)/moria8-c128.d71
DISK128_D81_IMAGE  = $(BUILD)/moria8-c128.d81
CART128_IMAGE      = $(BUILD)/moria8-c128.crt
DISKPLUS4_IMAGE    = $(BUILD)/moria8-plus4.d64
CARTPLUS4_IMAGE    = $(BUILD)/moria8-plus4.crt
DISKAPPLE2_IMAGE   = $(BUILD)/moria8-apple2.po
DISKCX16_IMAGE     = $(BUILD)/moria8-cx16.zip
CARTCX16_IMAGE     = $(BUILD)/moria8-cx16.crt
DISKATARI8_IMAGE   = $(BUILD)/moria8-atari8.atr
CARTATARI8_IMAGE   = $(BUILD)/moria8-atari8.car
DISKBBCMASTER_IMAGE = $(BUILD)/moria8-bbcmaster.ssd
DISKCPM_ZIP_IMAGE   = $(BUILD)/moria8-cpm.zip
DISKCPM_KAYPRO2_IMAGE = $(BUILD)/moria8-cpm-kaypro2.dsk
DISKCPM_KAYPRO4_IMAGE = $(BUILD)/moria8-cpm-kaypro4.dsk
DISKCPM_C128_IMAGE  = $(BUILD)/moria8-cpm-c128.d71
DISKCPM8080_ZIP_IMAGE = $(BUILD)/moria8-cpm8080.zip
DISKCPM8080_8INCH_IMAGE = $(BUILD)/moria8-cpm8080-8inch.dsk
CARTVIC20_IMAGE    = $(BUILD)/moria8-vic20.crt
ZIPVIC20_IMAGE     = $(BUILD)/moria8-vic20.zip
DISKVIC20_P3_IMAGE = $(BUILD)/moria8-vic20-p3.d64
ZIPVIC20_P3_IMAGE  = $(BUILD)/moria8-vic20-p3.zip
RELEASE_DIR        = $(BUILD)/release
_RELEASE_VERSION  := $(or $(RELEASE_VERSION),$(shell python3 -B tools/version_info.py --print-release))
BUILD_ARTIFACTS    = $(DISK64_IMAGE) $(CART64_IMAGE) $(DISK128_D64_IMAGE) $(DISK128_D71_IMAGE) $(DISK128_D81_IMAGE) $(CART128_IMAGE) $(DISKPLUS4_IMAGE) $(CARTPLUS4_IMAGE) $(CARTVIC20_IMAGE) $(ZIPVIC20_IMAGE) $(DISKVIC20_P3_IMAGE) $(ZIPVIC20_P3_IMAGE) $(DISKAPPLE2_IMAGE) $(DISKCX16_IMAGE) $(CARTCX16_IMAGE) $(DISKATARI8_IMAGE) $(CARTATARI8_IMAGE) $(DISKBBCMASTER_IMAGE) $(DISKCPM_ZIP_IMAGE) $(DISKCPM_KAYPRO2_IMAGE) $(DISKCPM_KAYPRO4_IMAGE) $(DISKCPM_C128_IMAGE) $(DISKCPM8080_ZIP_IMAGE) $(DISKCPM8080_8INCH_IMAGE)
RELEASE_ARTIFACTS  = $(foreach f,$(notdir $(BUILD_ARTIFACTS)),$(RELEASE_DIR)/$(basename $(f))-$(_RELEASE_VERSION)$(suffix $(f)))
ARTIFACT_MANIFEST  = $(RELEASE_DIR)/SHA256SUMS
ARTIFACT_SIGNATURES = $(addsuffix .asc,$(RELEASE_ARTIFACTS) $(ARTIFACT_MANIFEST))

check-release-clean:
	python3 -B tools/version_info.py --check-release-clean

artifact-checksums: $(ARTIFACT_MANIFEST)

artifact artifacts: check-release-clean $(ARTIFACT_MANIFEST) $(ARTIFACT_SIGNATURES)

$(DISK64_IMAGE): FORCE
	$(MAKE) -C platforms/commodore disk64

$(CART64_IMAGE): FORCE
	$(MAKE) -C platforms/commodore cartridge64

$(DISK128_D64_IMAGE) $(DISK128_D71_IMAGE) $(DISK128_D81_IMAGE) &: FORCE
	$(MAKE) -C platforms/commodore disk128

$(CART128_IMAGE): FORCE
	$(MAKE) -C platforms/commodore cartridge128

$(DISKPLUS4_IMAGE): FORCE
	$(MAKE) -C platforms/commodore diskplus4

$(CARTPLUS4_IMAGE): FORCE
	$(MAKE) -C platforms/commodore cartridgeplus4

$(CARTVIC20_IMAGE) $(ZIPVIC20_IMAGE) &: FORCE
	$(MAKE) -C platforms/commodore cartridgevic20

$(DISKVIC20_P3_IMAGE) $(ZIPVIC20_P3_IMAGE) &: FORCE
	$(MAKE) -C platforms/commodore buildvic20-p3

$(DISKAPPLE2_IMAGE): FORCE
	$(MAKE) -C platforms/apple2 disk

$(DISKCX16_IMAGE) $(CARTCX16_IMAGE) &: FORCE
	$(MAKE) -C platforms/cx16 disk

$(DISKATARI8_IMAGE) $(CARTATARI8_IMAGE) &: FORCE
	$(MAKE) -C platforms/atari8 disk

$(DISKBBCMASTER_IMAGE): FORCE
	$(MAKE) -C platforms/bbcmaster disk

$(DISKCPM_ZIP_IMAGE) $(DISKCPM_KAYPRO2_IMAGE) $(DISKCPM_KAYPRO4_IMAGE) $(DISKCPM_C128_IMAGE) &: FORCE
	$(MAKE) -C platforms/z80/cpm disk

$(DISKCPM8080_ZIP_IMAGE): FORCE
	$(MAKE) -C platforms/8080/cpm disk

$(DISKCPM8080_8INCH_IMAGE): $(DISKCPM8080_ZIP_IMAGE)
	@test -f "$@"

$(RELEASE_ARTIFACTS): $(BUILD_ARTIFACTS)
	@test -n "$(_RELEASE_VERSION)" || { echo "ERROR: version.json versions disagree; set RELEASE_VERSION=vX.Y.Z" >&2; exit 1; }
	mkdir -p "$(RELEASE_DIR)"
	cp -f "$(BUILD)/$(subst -$(_RELEASE_VERSION),,$(notdir $@))" "$@"

$(ARTIFACT_MANIFEST): $(RELEASE_ARTIFACTS)
	cd "$(RELEASE_DIR)" && $(SHA256) $(notdir $(RELEASE_ARTIFACTS)) > "$(notdir $@)"

%.asc: %
	$(GPG) --yes $(GPG_SIGN_FLAGS) --output "$@" "$<"

FORCE:

test64-cartridge test64-cartridge-persistence test128-cartridge: tools-ready
	$(ISOLATED) $(MAKE) -C platforms/commodore $@
