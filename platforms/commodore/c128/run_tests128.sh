#!/bin/bash
# run_tests128.sh — Assemble and run C128 runtime tests in VICE headless

set -u

REPO_ROOT="${REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"

java() {
    if [ "$1" = "-jar" ]; then
        local jar_path="$2"
        shift 2
        local has_symdir=0 a
        for a in "$@"; do
            [ "$a" = "-symbolfiledir" ] && has_symdir=1
        done
        local -a symdir_args=()
        if [ "$has_symdir" -eq 0 ] && [ -n "${TMPDIR:-}" ]; then
            symdir_args=(-symbolfiledir "$TMPDIR")
        fi
        # The product builds' wrapper: KickAssembler exits 0 on a failed .assert.
        "$REPO_ROOT/tools/kickass_java.sh" -jar "$jar_path" -libdir "$REPO_ROOT/core/6502" -libdir "$REPO_ROOT/platforms/commodore/common" -libdir "$REPO_ROOT/platforms/commodore" -afo "${symdir_args[@]}" "$@"
        local rc=$? prev="" arg
        if [ "$rc" -ne 0 ]; then
            # The assembler still wrote its -o file; left behind, the
            # staleness checks would reuse the failed build next run.
            for arg in "$@"; do
                [ "$prev" = "-o" ] && rm -f "$arg"
                prev="$arg"
            done
        fi
        return "$rc"
    else
        command java "$@"
    fi
}
RUN_TESTS128_DIR="${RUN_TESTS128_DIR:-$REPO_ROOT/platforms/commodore/c128}"
cd "$RUN_TESTS128_DIR"
# Temp files under build/, never the shared system temp dir (AGENTS.md rule 9):
# each run gets its own directory, and runs older than six hours are cleared
# here, so leftovers cannot pile up.
mkdir -p ../../../build/test/c128/tmp
find ../../../build/test/c128/tmp -mindepth 1 -maxdepth 1 -mmin +360 -exec rm -rf {} +
TMPDIR=$(cd ../../../build/test/c128/tmp && mktemp -d "$(pwd)/run.XXXXXX")
export TMPDIR
C128_TEST_OUT="${C128_TEST_OUT:-../../../build/test/c128}"
C128_BUILD_OUT="${C128_BUILD_OUT:-../../../build/c128}"
mkdir -p "$C128_TEST_OUT"
if [ -d "$C128_BUILD_OUT" ]; then
    cp -p "$C128_BUILD_OUT"/* "$C128_TEST_OUT"/ 2>/dev/null || true
fi
COMMODORE_MAKE=(make -s -C "$REPO_ROOT/platforms/commodore")

KICKASS_WAS_SET="${KICKASS+x}"
KICKASS="${KICKASS:-$REPO_ROOT/tools/kickass/KickAss.jar}"
case "$KICKASS" in
    /*) ;;
    *) KICKASS="$(pwd)/$KICKASS" ;;
esac
if [ -n "$KICKASS_WAS_SET" ]; then
    kickass_status=0
    "${COMMODORE_MAKE[@]}" KICKASS="$KICKASS" ensure-kickass || kickass_status=$?
else
    kickass_status=0
    "${COMMODORE_MAKE[@]}" ensure-kickass || kickass_status=$?
fi
if [ "$kickass_status" -ne 0 ]; then
    exit 1
fi
KICKASS="$(cd "$(dirname "$KICKASS")" && pwd)/$(basename "$KICKASS")"
python3 -B ../../../tools/gen_trampolines.py --port c128 --output ../../../build/trampolines/c128_trampolines.inc || exit 1
VICE="${VICE128:-$(command -v x128 2>/dev/null || printf 'x128')}"
# VICE reads this config (with the installed version tag) instead of the
# user's vicerc; passing an empty config made VICE pop up "No version tag found" dialogs.
VICE_CONFIG="$(python3 "$REPO_ROOT/tools/vice_config.py" "$VICE")"
# vice_keep_inputs.py stands in for x128: it keeps the files each run boots
# and the VICE seed (power-on RAM), so a failed suite can be replayed exactly.
C128_VICE_REAL="$VICE"
C128_KEEP_TOOL="$(pwd)/vice_keep_inputs.py"
VICE="$C128_KEEP_TOOL"
export C128_VICE_REAL
C1541="${C1541:-c1541}"
TEST_JOBS="${TEST_JOBS:-8}"
TEST_PHASE="${TEST_PHASE:-}"
TEST_FILTER="${TEST_FILTER:-}"
TEST_SKIP="${TEST_SKIP:-}"
TEST_RERUN_FROM="${TEST_RERUN_FROM:-}"
TEST_RERUN_LAST="${TEST_RERUN_LAST:-0}"
TEST_RERUN_STATUS="${TEST_RERUN_STATUS:-FAIL}"
TEST_RERUN_ONLY_LATEST="${TEST_RERUN_ONLY_LATEST:-0}"
TEST_RERUN_INVERT="${TEST_RERUN_INVERT:-0}"
TEST_RERUN_LIMIT="${TEST_RERUN_LIMIT:-0}"
TEST_RERUN_ORDER="${TEST_RERUN_ORDER:-forward}"
TEST_RERUN_SHUFFLE="${TEST_RERUN_SHUFFLE:-0}"
TEST_RERUN_SEED="${TEST_RERUN_SEED:-0}"
TEST_RERUN_STRIDE="${TEST_RERUN_STRIDE:-1}"
TEST_RERUN_OFFSET="${TEST_RERUN_OFFSET:-0}"
TEST_DESCRIBE="${TEST_DESCRIBE:-0}"
TEST_LIST="${TEST_LIST:-0}"
TEST_TIMINGS="${TEST_TIMINGS:-0}"
TEST_REPEAT="${TEST_REPEAT:-1}"
TEST_FAIL_FAST="${TEST_FAIL_FAST:-0}"
TEST_UNIT_TIMEOUT="${TEST_UNIT_TIMEOUT:-30}"
TEST_SOAK_TIMEOUT="${TEST_SOAK_TIMEOUT:-120}"
TEST_UNIT_TIMEOUT_RETRIES="${TEST_UNIT_TIMEOUT_RETRIES:-1}"
TEST_SUMMARY="${TEST_SUMMARY:-}"
TEST_SUMMARY_FILE="${TEST_SUMMARY_FILE:-}"
PASS=0
FAIL=0
TOTAL=0
TEST128_TMP_PARENT="${TEST128_TMP_PARENT:-$TMPDIR}"
TEST128_TMP_DIR="${TEST128_TMP_DIR:-$(mktemp -d "${TEST128_TMP_PARENT%/}/test128.$$.XXXXXX")}"
TEST128_TIMINGS_FILE="${TEST128_TMP_DIR}/timings.tsv"
TEST128_RESULTS_FILE="${TEST128_TMP_DIR}/results.tsv"
TEST128_RERUN_FILE="${TEST128_TMP_DIR}/rerun_suites.txt"
TEST128_LAST_SUMMARY_MARKER="../../../build/test/c128/.test128_last_summary_path"
TEST128_ITERATION=1
TEST128_RERUN_COUNT=0
C128_ACTIVE_VARIANT_FILE="../../../build/test/c128/.test128_active_variant"
BOOT_ASSETS_BUILT=0
PARTIAL_BOOT_ASSETS_BUILT=0
OVERLAY_PARTIAL_BOOT_ASSETS_BUILT=0
DEATH_BOOT_ASSETS_BUILT=0
OVERLAY_STATE_BOOT_ASSETS_BUILT=0
SCRIPTED_INPUT_BOOT_ASSETS_BUILT=0
SCRIPTED_SPELL_BOOT_ASSETS_BUILT=0
SCRIPTED_CHEST_OPEN_BOOT_ASSETS_BUILT=0
SCRIPTED_EXCHANGE_BOOT_ASSETS_BUILT=0
SCRIPTED_SPELL_CANCEL_BOOT_ASSETS_BUILT=0
SCRIPTED_BOOK_OVERLAY_BOOT_ASSETS_BUILT=0
SCRIPTED_SPELL_LIST_OVERLAY_BOOT_ASSETS_BUILT=0
SCRIPTED_PRAYER_BOOT_ASSETS_BUILT=0
SAVE_WRITE_PRODUCT_BOOT_ASSETS_BUILT=0
LOAD_RESUME_BOOT_ASSETS_BUILT=0
REAL_BOOT_DIAG_ASSETS_BUILT=0
TITLE_ART_BOOT_ASSETS_BUILT=0
TITLE_LOAD_MISSING_SAVE_ASSETS_BUILT=0
TITLE_LOAD_MOUNTED_SAVE_ASSETS_BUILT=0
OVERLAY_TRANSITION_DIAG_ASSETS_BUILT=0

KA_DEFINES=(-define C128 :OVL_OUT=../../../build/test/c128)

cleanup_test128_tmp() {
    rm -f ./*.prg ./*.sym ./*.vs tests/*.prg tests/*.sym tests/*.vs
    if [ "${TEST128_KEEP_TMP:-0}" = "1" ]; then
        return
    fi
    if [ -n "${TEST128_TMP_DIR:-}" ] && [ -d "$TEST128_TMP_DIR" ]; then
        rm -rf "$TEST128_TMP_DIR"
    fi
    if [ -n "${TMPDIR:-}" ] && [ -d "$TMPDIR" ]; then
        rm -rf "$TMPDIR"
    fi
}

trap cleanup_test128_tmp EXIT

test128_tmp_file() {
    printf '%s/%s\n' "$TEST128_TMP_DIR" "$1"
}

test128_abs_path() {
    python3 - "$1" <<'PY'
from pathlib import Path
import sys
print(Path(sys.argv[1]).resolve())
PY
}

test128_now_ms() {
    python3 - <<'PY'
import time
print(int(time.time() * 1000))
PY
}

record_suite_timing() {
    local suite_name="$1"
    local duration_ms="$2"
    if [ "$TEST_TIMINGS" = "0" ]; then
        return
    fi
    printf '%s\t%s\n' "$duration_ms" "$suite_name" >> "$TEST128_TIMINGS_FILE"
}

record_suite_result() {
    local status="$1"
    local suite_name="$2"
    local duration_ms="${3:-}"
    local detail="${4:-}"
    if [ "$TEST_LIST" != "0" ]; then
        return
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$status" "$suite_name" "$duration_ms" "$detail" "$TEST128_ITERATION" >> "$TEST128_RESULTS_FILE"
}

print_timing_summary() {
    if [ "$TEST_TIMINGS" = "0" ] || [ ! -f "$TEST128_TIMINGS_FILE" ]; then
        return
    fi

    echo "=== Timings (ms, slowest first) ==="
    sort -nr "$TEST128_TIMINGS_FILE" | while IFS=$'\t' read -r duration suite_name; do
        printf '  %s\t%s\n' "$duration" "$suite_name"
    done
}

emit_test_summary() {
    if [ -z "$TEST_SUMMARY" ] || [ ! -f "$TEST128_RESULTS_FILE" ]; then
        return
    fi

    local summary_file="$TEST_SUMMARY_FILE"
    if [ -z "$summary_file" ]; then
        summary_file="../../../build/test/c128/.test128_last_summary.${TEST_SUMMARY}"
    fi

    case "$TEST_SUMMARY" in
        tsv)
            {
                printf 'status\tsuite\tduration_ms\tdetail\titeration\n'
                cat "$TEST128_RESULTS_FILE"
            } > "$summary_file"
            ;;
        json)
            python3 - "$TEST128_RESULTS_FILE" "$summary_file" "$PASS" "$FAIL" "$TOTAL" "$TEST_FILTER" "$TEST_SKIP" "$TEST_PHASE" "${TEST128_RERUN_SOURCE:-}" "$TEST_RERUN_LAST" "$TEST_RERUN_STATUS" "$TEST_RERUN_ONLY_LATEST" "$TEST_RERUN_INVERT" "$TEST_RERUN_LIMIT" "$TEST_RERUN_ORDER" "$TEST_RERUN_SHUFFLE" "$TEST_RERUN_SEED" "$TEST_RERUN_STRIDE" "$TEST_RERUN_OFFSET" "$TEST_JOBS" "$TEST_JOBS_RESOLVED" "$TEST_REPEAT_RESOLVED" "$TEST_TIMINGS" "$TEST_FAIL_FAST" <<'PY'
import json
import sys
from pathlib import Path

results_path = Path(sys.argv[1])
summary_path = Path(sys.argv[2])
payload = {
    "pass": int(sys.argv[3]),
    "fail": int(sys.argv[4]),
    "total": int(sys.argv[5]),
    "filter": sys.argv[6],
    "skip": sys.argv[7],
    "phase": sys.argv[8],
    "rerun_from": sys.argv[9],
    "rerun_last": sys.argv[10] != "0",
    "rerun_status": sys.argv[11],
    "rerun_only_latest": sys.argv[12] != "0",
    "rerun_invert": sys.argv[13] != "0",
    "rerun_limit": int(sys.argv[14]),
    "rerun_order": sys.argv[15],
    "rerun_shuffle": sys.argv[16] != "0",
    "rerun_seed": int(sys.argv[17]),
    "rerun_stride": int(sys.argv[18]),
    "rerun_offset": int(sys.argv[19]),
    "jobs_requested": sys.argv[20],
    "jobs_resolved": int(sys.argv[21]),
    "repeat": int(sys.argv[22]),
    "timings": sys.argv[23] != "0",
    "fail_fast": sys.argv[24] != "0",
    "results": [],
}
for line in results_path.read_text().splitlines():
    status, suite, duration_ms, detail, iteration = (line.split("\t", 4) + ["", "", "", "", ""])[:5]
    payload["results"].append({
        "status": status,
        "suite": suite,
        "duration_ms": int(duration_ms) if duration_ms else None,
        "detail": detail,
        "iteration": int(iteration) if iteration else 1,
    })
summary_path.write_text(json.dumps(payload, indent=2) + "\n")
PY
            ;;
        *)
            echo "warning: unsupported TEST_SUMMARY='$TEST_SUMMARY' (expected json or tsv)" >&2
            return
            ;;
    esac

    local summary_file_abs
    summary_file_abs="$(test128_abs_path "$summary_file")"
    printf '%s\n' "$summary_file_abs" > "$TEST128_LAST_SUMMARY_MARKER"

    echo "=== Summary written: $summary_file ==="
}

resolve_rerun_source() {
    if [ -n "$TEST_RERUN_FROM" ]; then
        printf '%s\n' "$TEST_RERUN_FROM"
        return 0
    fi

    if [ "$TEST_RERUN_LAST" = "0" ]; then
        return 0
    fi

    if [ ! -f "$TEST128_LAST_SUMMARY_MARKER" ]; then
        echo "error: no recorded last summary path ($TEST128_LAST_SUMMARY_MARKER)" >&2
        return 1
    fi

    local last_summary
    last_summary="$(head -n 1 "$TEST128_LAST_SUMMARY_MARKER" | tr -d '\r')"
    if [ -z "$last_summary" ]; then
        echo "error: empty last summary path in $TEST128_LAST_SUMMARY_MARKER" >&2
        return 1
    fi

    printf '%s\n' "$last_summary"
}

load_rerun_selection() {
    TEST128_RERUN_SOURCE="$(resolve_rerun_source)" || return 1
    TEST128_RERUN_COUNT=0

    if [ -z "$TEST128_RERUN_SOURCE" ]; then
        return 0
    fi

    if [ ! -f "$TEST128_RERUN_SOURCE" ]; then
        echo "error: rerun summary file not found: $TEST128_RERUN_SOURCE" >&2
        return 1
    fi

    TEST128_RERUN_COUNT="$(
        python3 - "$TEST128_RERUN_SOURCE" "$TEST128_RERUN_FILE" "$TEST_RERUN_STATUS" "$TEST_RERUN_ONLY_LATEST" "$TEST_RERUN_LIMIT" "$TEST_RERUN_ORDER" "$TEST_RERUN_SHUFFLE" "$TEST_RERUN_SEED" "$TEST_RERUN_STRIDE" "$TEST_RERUN_OFFSET" <<'PY'
import json
import random
import re
import sys
from pathlib import Path

src = Path(sys.argv[1])
dst = Path(sys.argv[2])
status_pattern = sys.argv[3]
only_latest = sys.argv[4] != "0"
try:
    limit = int(sys.argv[5])
except ValueError:
    limit = 0
order_mode = sys.argv[6]
shuffle_mode = sys.argv[7] != "0"
try:
    shuffle_seed = int(sys.argv[8])
except ValueError:
    shuffle_seed = 0
try:
    stride = int(sys.argv[9])
except ValueError:
    stride = 1
if stride < 1:
    stride = 1
try:
    offset = int(sys.argv[10])
except ValueError:
    offset = 0
if offset < 0:
    offset = 0
text = src.read_text()
lines = [line for line in text.splitlines() if line.strip()]
suites = []
raw_suites = []

def add(name):
    if not name or name in raw_suites:
        return
    raw_suites.append(name)

def status_matches(value):
    return re.fullmatch(status_pattern, value or "") is not None

def emit_latest(entries):
    latest = {}
    for order, entry in enumerate(entries):
        suite = entry.get("suite", "")
        if not suite:
            continue
        iteration = entry.get("iteration")
        try:
            iteration_num = int(iteration)
        except (TypeError, ValueError):
            iteration_num = order + 1
        prev = latest.get(suite)
        current = (iteration_num, order, entry.get("status", ""))
        if prev is None or current[:2] >= prev[:2]:
            latest[suite] = current
    for suite, (_, _, status) in latest.items():
        if status_matches(status):
            add(suite)

if src.suffix.lower() == ".json" or (lines and lines[0].lstrip().startswith("{")):
    payload = json.loads(text)
    entries = payload.get("results", [])
    if only_latest:
        emit_latest(entries)
    else:
        for entry in entries:
            if status_matches(entry.get("status", "")):
                add(entry.get("suite", ""))
else:
    start = 0
    if lines and lines[0].startswith("status\t"):
        start = 1
    entries = []
    for line in lines[start:]:
        parts = (line.split("\t", 4) + ["", "", "", "", ""])[:5]
        entries.append({
            "status": parts[0],
            "suite": parts[1],
            "iteration": parts[4],
        })
    if only_latest:
        emit_latest(entries)
    else:
        for entry in entries:
            if entry.get("suite") and status_matches(entry.get("status", "")):
                add(entry["suite"])

if shuffle_mode:
    rng = random.Random(shuffle_seed)
    ordered = list(raw_suites)
    rng.shuffle(ordered)
elif order_mode == "reverse":
    ordered = list(reversed(raw_suites))
else:
    ordered = list(raw_suites)

if offset > 0:
    ordered = ordered[offset:]

if stride > 1:
    ordered = ordered[::stride]

if limit > 0:
    ordered = ordered[:limit]

dst.write_text("".join(f"{suite}\n" for suite in ordered))
print(len(ordered))
PY
    )" || return 1
}

suite_matches_rerun() {
    local suite_name="$1"
    if [ -z "${TEST128_RERUN_SOURCE:-}" ]; then
        return 0
    fi
    local matched=1
    if [ -f "$TEST128_RERUN_FILE" ] && grep -Fxq "$suite_name" "$TEST128_RERUN_FILE"; then
        matched=0
    fi
    if [ "$TEST_RERUN_INVERT" != "0" ]; then
        if [ "$matched" -eq 0 ]; then
            return 1
        fi
        return 0
    fi
    return "$matched"
}

resolve_test_jobs() {
    local requested="$1"
    local detected

    if [ "$requested" = "auto" ]; then
        detected="$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
        if [ -z "$detected" ] || ! [[ "$detected" =~ ^[0-9]+$ ]] || [ "$detected" -lt 1 ]; then
            detected="$(sysctl -n hw.ncpu 2>/dev/null || true)"
        fi
        if [ -z "$detected" ] || ! [[ "$detected" =~ ^[0-9]+$ ]] || [ "$detected" -lt 1 ]; then
            detected=8
        fi
        printf '%s\n' "$detected"
        return
    fi

    if [[ "$requested" =~ ^[0-9]+$ ]] && [ "$requested" -ge 1 ]; then
        printf '%s\n' "$requested"
        return
    fi

    printf '8\n'
}

TEST_JOBS_RESOLVED="$(resolve_test_jobs "$TEST_JOBS")"

resolve_test_repeat() {
    local requested="$1"
    if [[ "$requested" =~ ^[0-9]+$ ]] && [ "$requested" -ge 1 ]; then
        printf '%s\n' "$requested"
        return
    fi
    printf '1\n'
}

TEST_REPEAT_RESOLVED="$(resolve_test_repeat "$TEST_REPEAT")"

normalize_monitor_addr() {
    python3 - "$1" <<'PY'
import sys
addr = sys.argv[1].strip().upper()
if not addr:
    print("")
elif len(addr) > 4:
    print(addr[-4:])
else:
    print(addr.zfill(4))        # .vs writes C:937; VICE's stops say 0937
PY
}

c128_target_is_stale() {
    local target="$1"
    if [ ! -f "$target" ]; then
        return 0
    fi

    if find . -maxdepth 1 -type f -name 'Makefile' -newer "$target" -print -quit | grep -q .; then
        return 0
    fi
    # Every directory a C128 build includes from: one left out lets a stale payload be reused.
    if find . ../hal ../common ../c64 ../../shared ../../../core/6502 -type f -name '*.s' -newer "$target" -print -quit | grep -q .; then
        return 0
    fi

    return 1
}

c128_outputs_need_refresh() {
    local parsing_inputs=0
    local -a outputs=()
    local -a inputs=()
    local path output input

    for path in "$@"; do
        if [ "$path" = "--" ]; then
            parsing_inputs=1
            continue
        fi
        if [ "$parsing_inputs" -eq 0 ]; then
            outputs+=("$path")
        else
            inputs+=("$path")
        fi
    done

    # Every C128 main variant emits these mandatory Bank 1 side payloads.
    outputs+=(../../../build/test/c128/128.huff.prg ../../../build/test/c128/128.hvec.prg)

    if [ "${#outputs[@]}" -eq 0 ]; then
        return 0
    fi

    for output in "${outputs[@]}"; do
        if [ ! -f "$output" ]; then
            return 0
        fi
        if c128_target_is_stale "$output"; then
            return 0
        fi
    done

    for input in "${inputs[@]}"; do
        if [ ! -e "$input" ]; then
            return 0
        fi
        for output in "${outputs[@]}"; do
            if [ "$input" -nt "$output" ]; then
                return 0
            fi
        done
    done

    return 1
}

c128_active_variant_is() {
    local expected="$1"
    [ -f "$C128_ACTIVE_VARIANT_FILE" ] && [ "$(cat "$C128_ACTIVE_VARIANT_FILE")" = "$expected" ]
}

c128_set_active_variant() {
    local variant="$1"
    printf '%s\n' "$variant" > "$C128_ACTIVE_VARIANT_FILE"
}

# c128_disk_payload_args <dir>: the -write arguments for every file a C128 game
# disk carries besides its boot and main programs, from <dir>, in disk order;
# sets C128_DISK_PAYLOAD_ARGS.
c128_disk_payload_args() {
    local dir="$1" f
    if [ ! -f "$dir/128.cex.prg" ]; then
        python3 -B ../../../tools/build_catalog.py ext-rows --prg-addr 0xd000 --out "$dir/128.cex.prg" >/dev/null
    fi
    C128_DISK_PAYLOAD_ARGS=(-write "$dir/title" "t128")
    for f in cat cnm cex; do        # the monster catalog (no tier files)
        C128_DISK_PAYLOAD_ARGS+=(-write "$dir/128.$f.prg" "128.$f")
    done
    C128_DISK_PAYLOAD_ARGS+=(-write "$dir/item.cat" "item.cat")
    for f in town start death gen modal help ui items disarm chest home storage; do
        C128_DISK_PAYLOAD_ARGS+=(-write "$dir/ovl.$f" "128.$f")
    done
    for f in runtime input proj fdisk; do
        C128_DISK_PAYLOAD_ARGS+=(-write "$dir/128.$f.prg" "128.$f")
    done
    for f in huff hvec persist play bank; do
        C128_DISK_PAYLOAD_ARGS+=(-write "$dir/128.$f.prg" "128.$f")
    done
    C128_DISK_PAYLOAD_ARGS+=(-write "$dir/legalui" "legalui")
    # The shipping disk is the reference: a payload added there and not here
    # would be missing from every test disk.
    if [ -z "${C128_DISK_PAYLOAD_CHECKED:-}" ]; then
        local want have
        want=$( (
            awk '/^define C128_DISK_WRITE_FILES/ { p = 1; next } /^endef/ { p = 0 }
                p && /-write/ { split($0, q, "\""); if (take && q[4] !~ /,s$/ && q[4] !~ /^\$\(/) print q[4]; if (q[4] == "moria128") take = 1 }' ../Makefile
            awk -F= '/^C128_EXTRA_OVERLAY_PAIRS/ { for (i = 1; i <= split($2, pairs, /[[:space:]]+/); i++) if (split(pairs[i], kv, ":") == 2 && kv[2] !~ /,s$/) print kv[2] }' overlays.mk
        ) | sort)
        have=$(for ((f = 2; f < ${#C128_DISK_PAYLOAD_ARGS[@]}; f += 3)); do echo "${C128_DISK_PAYLOAD_ARGS[f]}"; done | sort)
        if [ "$want" != "$have" ]; then
            echo "c128_disk_payload_args: payloads differ from ../Makefile C128_DISK_WRITE_FILES" >&2
            diff <(echo "$want") <(echo "$have") >&2
            exit 1                  # every disk built from here would be wrong
        fi
        C128_DISK_PAYLOAD_CHECKED=1
    fi
}

# c128_disk_payload_delete_args: a -delete for every file c128_disk_payload_args
# writes (run it first), for a disk that replaces another build's payloads;
# sets C128_DISK_PAYLOAD_DELETE_ARGS.
c128_disk_payload_delete_args() {
    local f
    C128_DISK_PAYLOAD_DELETE_ARGS=()
    for ((f = 2; f < ${#C128_DISK_PAYLOAD_ARGS[@]}; f += 3)); do
        C128_DISK_PAYLOAD_DELETE_ARGS+=(-delete "${C128_DISK_PAYLOAD_ARGS[f]}")
    done
}

# c128_disk_payload_files <dir>: the payload source files c128_disk_payload_args
# writes, for freshness checks; sets C128_DISK_PAYLOAD_FILES.
c128_disk_payload_files() {
    local i
    c128_disk_payload_args "$1"
    C128_DISK_PAYLOAD_FILES=()
    for ((i = 1; i < ${#C128_DISK_PAYLOAD_ARGS[@]}; i += 3)); do
        C128_DISK_PAYLOAD_FILES+=("${C128_DISK_PAYLOAD_ARGS[i]}")
    done
}

c128_sync_build_out() {
    mkdir -p "$C128_TEST_OUT"
    if [ -d "$C128_BUILD_OUT" ]; then
        cp -p "$C128_BUILD_OUT"/* "$C128_TEST_OUT"/ 2>/dev/null || true
    fi
}

describe_phase_token() {
    local phase="$1"
    case "$phase" in
        all)
            printf 'all\tAll suites\n'
            ;;
        guards)
            printf 'guards\tmain128_asm,c128_artifact_budget,c128_symbol_placement,c128_user_visible_string_guard,c128_prompt_irq_guard,c128_item_overlay_key_guard,c128_input_run_guard,c128_look_overlay_guard,c128_80col_layout_guard,c128_ref_hal_guard,c128_save_load_guard,c128_item_catalog_guard\n'
            ;;
        units)
            printf 'units\tminimal128,config128,memory128,memory128_256k,db128,tier128,input128,disk_swap128,main_loop128,msg_prompt128,vdc_attr128,item_desc128,speed_equipment128,vdc_scroll_delta128,status_coherence128,dungeon128,look_trampoline128,soak128,monster128,detect_monsters128,detect_evil128,cure_light_wounds128,cure_poison128,cure_light_wounds_prayer128,bless_prayer128,remove_fear_prayer128,call_light_prayer128,find_traps_prayer128,detect_doors_stairs_prayer128,slow_poison_prayer128,blind_creature_prayer128,portal_prayer128,cure_medium_wounds_prayer128,cure_serious_wounds_prayer128,sense_invisible_prayer128,protection_from_evil_prayer128,earthquake_prayer128,sense_surroundings_prayer128,cure_critical_wounds_prayer128,turn_undead_prayer128,prayer_prayer128,dispel_undead_prayer128,dispel_evil_prayer128,glyph_of_warding_prayer128,holy_word_prayer128,heal_prayer128,chant_prayer128,sanctuary_prayer128,neutralize_poison_prayer128,create_food_prayer128,remove_curse_prayer128,resist_heat_cold_prayer128,orb_of_draining_prayer128,find_hidden_traps_doors128,stinking_cloud128,frost_ball128,teleport_other128,haste_self128,fire_ball128,word_of_destruction128,genocide128,confusion128,lightning_bolt128,trap_door_destruction128,sleep_i128,sleep_ii128,sleep_iii128,fire_bolt128,slow_monster128,polymorph_other128,identify128,teleport_self128,recharge_item_ii128\n'
            ;;
        smokes)
            printf 'smokes\tboot_d64_smoke,boot_title_idle_smoke,title_art_smoke,marker_init_d64_smoke,c128_command_status_byte1_timeout_smoke,boot_title_load_missing_savefile_smoke,boot_title_load_mounted_save_smoke,boot_title_save_write_product_smoke,boot_title_save_media_fail_product_smoke,boot_title_single_drive_save_wrong_media_smoke,boot_title_single_drive_load_wrong_media_smoke,boot_title_single_drive_load_corrupt_smoke,boot_title_single_drive_load_return_smoke,boot_title_single_drive_fresh_save_smoke,vic40_blanked_boot_smoke,new_key_stability_smoke,boot_title_newgame_smoke,boot_title_load_resume_smoke,boot_tier_transition_smoke,catalog_spawn_smoke,town_overlay_smoke,town_overlay_female_smoke,town_overlay_state_smoke,scroll_p3_return_smoke,scripted_summary_to_town_smoke,scripted_spell_cast_smoke,chest_open_product_smoke128,exchange_product_smoke128,scripted_book_overlay_smoke,scripted_spell_list_overlay_smoke,scripted_spell_list_cancel_smoke,scripted_prayer_cast_smoke,cache_survival_smoke,c128_256k_cache_smoke,hot_path_zero_disk_smoke,dungeon_attack_stability_smoke,death_overlay_smoke,restart_to_title_smoke,overlay_partial_failure_smoke\n'
            ;;
        boot)
            printf 'boot\tboot_d64_smoke,boot_title_idle_smoke,title_art_smoke,c128_command_status_byte1_timeout_smoke,boot_title_load_missing_savefile_smoke,boot_title_load_mounted_save_smoke,boot_title_save_write_product_smoke,boot_title_save_media_fail_product_smoke,vic40_blanked_boot_smoke,new_key_stability_smoke,boot_title_newgame_smoke,boot_title_load_resume_smoke,boot_tier_transition_smoke,boot_diag_copy\n'
            ;;
        town)
            printf 'town\ttown_overlay_smoke,town_overlay_female_smoke,town_overlay_state_smoke,scroll_p3_return_smoke,scripted_summary_to_town_smoke,scripted_spell_cast_smoke,chest_open_product_smoke128,exchange_product_smoke128,scripted_book_overlay_smoke,scripted_spell_list_overlay_smoke,scripted_spell_list_cancel_smoke,scripted_prayer_cast_smoke,real_input_town_move_diag,real_boot_crash_harness\n'
            ;;
        cache)
            printf 'cache\tcache_survival_smoke,c128_256k_cache_smoke,hot_path_zero_disk_smoke,overlay_partial_failure_smoke,overlay_data_transition_smoke\n'
            ;;
        diag)
            printf 'diag\treal_input_town_move_diag,real_boot_crash_harness,overlay_data_transition_smoke,boot_diag_copy\n'
            ;;
        *)
            printf '%s\t<unknown>\n' "$phase"
            ;;
    esac
}

suite_matches_phase_token() {
    local phase="$1"
    local suite_name="$2"
    case "$phase" in
        all)
            return 0
            ;;
        guards)
            case "$suite_name" in
                main128_asm|c128_artifact_budget|c128_symbol_placement|c128_user_visible_string_guard|c128_prompt_irq_guard|c128_item_overlay_key_guard|c128_input_run_guard|c128_look_overlay_guard|c128_80col_layout_guard|c128_ref_hal_guard|c128_save_load_guard|c128_item_catalog_guard) return 0 ;;
            esac
            ;;
        units)
            case "$suite_name" in
                look_trampoline128) return 0 ;;
                speed_equipment128) return 0 ;;
                minimal128|config128|memory128|memory128_256k|db128|tier128|input128|disk_swap128|main_loop128|msg_prompt128|vdc_attr128|item_desc128|vdc_scroll_delta128|status_coherence128|dungeon128|soak128|monster128|detect_monsters128|detect_evil128|cure_light_wounds128|cure_poison128|cure_light_wounds_prayer128|bless_prayer128|remove_fear_prayer128|call_light_prayer128|find_traps_prayer128|detect_doors_stairs_prayer128|slow_poison_prayer128|blind_creature_prayer128|portal_prayer128|cure_medium_wounds_prayer128|cure_serious_wounds_prayer128|sense_invisible_prayer128|protection_from_evil_prayer128|earthquake_prayer128|sense_surroundings_prayer128|cure_critical_wounds_prayer128|turn_undead_prayer128|prayer_prayer128|dispel_undead_prayer128|dispel_evil_prayer128|glyph_of_warding_prayer128|holy_word_prayer128|heal_prayer128|chant_prayer128|sanctuary_prayer128|neutralize_poison_prayer128|create_food_prayer128|remove_curse_prayer128|resist_heat_cold_prayer128|orb_of_draining_prayer128|find_hidden_traps_doors128|stinking_cloud128|frost_ball128|teleport_other128|haste_self128|fire_ball128|word_of_destruction128|genocide128|confusion128|lightning_bolt128|frost_bolt128|turn_stone_to_mud128|create_food128|recharge_item_i128|recharge_item_ii128|trap_door_destruction128|sleep_i128|sleep_ii128|sleep_iii128|fire_bolt128|slow_monster128|polymorph_other128|identify128|teleport_self128|remove_curse128) return 0 ;;
            esac
            ;;
        smokes)
            case "$suite_name" in
                boot_d64_smoke|boot_title_idle_smoke|title_art_smoke|marker_init_d64_smoke|c128_command_status_byte1_timeout_smoke|boot_title_load_missing_savefile_smoke|boot_title_load_mounted_save_smoke|boot_title_save_write_product_smoke|boot_title_save_media_fail_product_smoke|boot_title_single_drive_save_wrong_media_smoke|boot_title_single_drive_load_wrong_media_smoke|boot_title_single_drive_load_corrupt_smoke|boot_title_single_drive_load_return_smoke|boot_title_single_drive_fresh_save_smoke|vic40_blanked_boot_smoke|new_key_stability_smoke|boot_title_newgame_smoke|boot_title_load_resume_smoke|boot_tier_transition_smoke|catalog_spawn_smoke|town_overlay_smoke|town_overlay_female_smoke|town_overlay_state_smoke|scroll_p3_return_smoke|scripted_summary_to_town_smoke|scripted_spell_cast_smoke|chest_open_product_smoke128|exchange_product_smoke128|scripted_book_overlay_smoke|scripted_spell_list_overlay_smoke|scripted_spell_list_cancel_smoke|scripted_prayer_cast_smoke|cache_survival_smoke|c128_256k_cache_smoke|hot_path_zero_disk_smoke|dungeon_attack_stability_smoke|death_overlay_smoke|restart_to_title_smoke|overlay_partial_failure_smoke) return 0 ;;
            esac
            ;;
        boot)
            case "$suite_name" in
                boot_d64_smoke|boot_title_idle_smoke|title_art_smoke|c128_command_status_byte1_timeout_smoke|boot_title_load_missing_savefile_smoke|boot_title_load_mounted_save_smoke|boot_title_save_write_product_smoke|boot_title_save_media_fail_product_smoke|vic40_blanked_boot_smoke|new_key_stability_smoke|boot_title_newgame_smoke|boot_title_load_resume_smoke|boot_tier_transition_smoke|boot_diag_copy) return 0 ;;
            esac
            ;;
        town)
            case "$suite_name" in
                town_overlay_smoke|town_overlay_female_smoke|town_overlay_state_smoke|scroll_p3_return_smoke|scripted_summary_to_town_smoke|scripted_spell_cast_smoke|chest_open_product_smoke128|exchange_product_smoke128|scripted_book_overlay_smoke|scripted_spell_list_overlay_smoke|scripted_spell_list_cancel_smoke|scripted_prayer_cast_smoke|real_input_town_move_diag|real_boot_crash_harness) return 0 ;;
            esac
            ;;
        cache)
            case "$suite_name" in
                cache_survival_smoke|c128_256k_cache_smoke|hot_path_zero_disk_smoke|overlay_partial_failure_smoke|overlay_data_transition_smoke) return 0 ;;
            esac
            ;;
        diag)
            case "$suite_name" in
                real_input_town_move_diag|real_boot_crash_harness|overlay_data_transition_smoke|boot_diag_copy) return 0 ;;
            esac
            ;;
    esac
    return 1
}

describe_phases() {
    local phase_list phase
    if [ -n "$TEST_PHASE" ]; then
        IFS=',' read -r -a phase_list <<< "$TEST_PHASE"
    else
        phase_list=(all guards units smokes boot town cache diag)
    fi

    echo "=== C128 Harness Phases ==="
    for phase in "${phase_list[@]}"; do
        phase="${phase//[[:space:]]/}"
        [ -z "$phase" ] && continue
        describe_phase_token "$phase"
    done
}

suite_matches_phase() {
    local suite_name="$1"
    if [ -z "$TEST_PHASE" ]; then
        return 0
    fi

    local phase_list phase
    IFS=',' read -r -a phase_list <<< "$TEST_PHASE"
    for phase in "${phase_list[@]}"; do
        phase="${phase//[[:space:]]/}"
        [ -z "$phase" ] && continue
        if suite_matches_phase_token "$phase" "$suite_name"; then
            return 0
        fi
    done
    return 1
}

suite_matches_filter() {
    local suite_name="$1"
    local suite_aliases="${2:-}"
    local suite_alias
    if ! suite_matches_rerun "$suite_name"; then
        return 1
    fi
    if ! suite_matches_phase "$suite_name"; then
        local phase_match=1
        for suite_alias in $suite_aliases; do
            if [ -n "$suite_alias" ] && suite_matches_phase "$suite_alias"; then
                phase_match=0
                break
            fi
        done
        if [ "$phase_match" -ne 0 ]; then
            return 1
        fi
    fi

    if [ -z "$TEST_FILTER" ]; then
        :
    elif ! [[ "$suite_name" =~ $TEST_FILTER ]]; then
        local filter_match=1
        for suite_alias in $suite_aliases; do
            if [ -n "$suite_alias" ] && [[ "$suite_alias" =~ $TEST_FILTER ]]; then
                filter_match=0
                break
            fi
        done
        if [ "$filter_match" -ne 0 ]; then
            return 1
        fi
    fi

    if [ -n "$TEST_SKIP" ]; then
        if [[ "$suite_name" =~ $TEST_SKIP ]]; then
            return 1
        fi
        for suite_alias in $suite_aliases; do
            if [ -n "$suite_alias" ] && [[ "$suite_alias" =~ $TEST_SKIP ]]; then
                return 1
            fi
        done
    fi

    return 0
}

# Python smokes resolve these symbols only in their own overlay:
# royal_screen resident (OVL_NONE, 0); uds_show_insert_prompt resides in 128.persist.
C128_OVERLAY_COND_ARGS=(--overlay-cond ".royal_screen=0")

# c128_exit_png: the screen VICE saves when it exits (-exitscreenshot) for the
# running suite; run_named_suite names it when the suite fails, since a log
# that never reached a checkpoint says nothing about where the machine was.
C128_EXIT_SCREEN_DIR="../../../build/test/c128/exit"
C128_CURRENT_SUITE=""
c128_exit_png() {
    printf '%s/%s_exit.png\n' "$C128_EXIT_SCREEN_DIR" "${C128_CURRENT_SUITE:-unnamed}"
}

run_named_suite() {
    local suite_name="$1"
    local suite_aliases=""
    while [ "${2:-}" = "--alias" ]; do
        suite_aliases="$suite_aliases ${3:-}"
        shift 2
    done
    shift
    if ! suite_matches_filter "$suite_name" "$suite_aliases"; then
        return 0
    fi
    if [ "$TEST_LIST" != "0" ]; then
        echo "  $suite_name"
        TOTAL=$((TOTAL + 1))
        return 0
    fi
    local timing_start=""
    local total_before="$TOTAL"
    local fail_before="$FAIL"
    if [ "$TEST_TIMINGS" != "0" ] || [ -n "$TEST_SUMMARY" ]; then
        timing_start="$(test128_now_ms)"
    fi
    C128_CURRENT_SUITE="$suite_name"
    mkdir -p "$C128_EXIT_SCREEN_DIR"
    rm -f "$(c128_exit_png)"
    C128_KEEP_DIR="$(cd "$C128_EXIT_SCREEN_DIR" && pwd)/${suite_name}_inputs"
    "$C128_KEEP_TOOL" --keep-drop "$C128_KEEP_DIR"   # never keep a stale run
    export C128_KEEP_DIR
    "$@"
    local suite_rc=$?
    if [ "$FAIL" -gt "$fail_before" ] && [ -s "$(c128_exit_png)" ]; then
        echo "    Screen: $(c128_exit_png)"
    fi
    if [ "$FAIL" -gt "$fail_before" ] && [ -d "$C128_KEEP_DIR" ]; then
        echo "    Inputs: $C128_EXIT_SCREEN_DIR/${suite_name}_inputs"
        "$C128_KEEP_TOOL" --keep-check "$C128_KEEP_DIR"
    else
        "$C128_KEEP_TOOL" --keep-drop "$C128_KEEP_DIR"
    fi
    unset C128_KEEP_DIR
    if [ -n "$timing_start" ] && [ "$TOTAL" -gt "$total_before" ]; then
        local duration_ms="$(( $(test128_now_ms) - timing_start ))"
        record_suite_timing "$suite_name" "$duration_ms"
        if [ "$FAIL" -gt "$fail_before" ]; then
            record_suite_result "FAIL" "$suite_name" "$duration_ms" "see console log"
        else
            record_suite_result "PASS" "$suite_name" "$duration_ms" ""
        fi
    fi
    if [ "$TEST_FAIL_FAST" != "0" ] && [ "$FAIL" -gt "$fail_before" ]; then
        return 1
    fi
    return "$suite_rc"
}

run_vice_resource_contract128() {
    local name="vice_resource_contract128"
    echo -n "  $name: "
    if python3 - "$REPO_ROOT/platforms/commodore/c128" <<'PY'
from pathlib import Path
import ast
import sys

root = Path(sys.argv[1])
bad = []

def check_tokens(label: str, values: list[str]) -> None:
    # -VDC16KB: a stock C128's 16 KB VDC. VICE defaults to 64 KB (a C128DCR's)
    # and -default resets a config file's VDC64KB, so the flag must be on the
    # command line (maintainer, 2026-11-16: disk harness on 16 KB by default).
    missing = [flag for flag in ("-config", "-default", "+saveres", "-VDC16KB", "+autostart-delay-random") if flag not in values]
    if "-config" in values:
        config_index = values.index("-config")
        if config_index + 1 >= len(values) or values[config_index + 1] != "vice_config()":
            missing.append("-config vice_config(<vice>) (tools/vice_config.py)")
    if "-remotemonitor" in values and "-remotemonitoraddress" not in values:
        # Shared default port 6510 races under parallel jobs: only the first
        # VICE binds it and later connectors silently drive the wrong emulator.
        missing.append("-remotemonitoraddress (per-instance monitor port)")
    if missing:
        bad.append(f"{label}: missing {', '.join(missing)}")

for path in sorted((root / "tests").glob("*.py")) + [root / "harness128.py"]:
    tree = ast.parse(path.read_text(), filename=str(path))
    for node in ast.walk(tree):
        if not isinstance(node, ast.List):
            continue
        values = []
        for elt in node.elts:
            if isinstance(elt, ast.Constant) and isinstance(elt.value, str):
                values.append(elt.value)
            elif isinstance(elt, ast.Attribute) and elt.attr == "vice":
                values.append("args.vice")
            elif isinstance(elt, ast.Call) and isinstance(elt.func, ast.Name) and elt.func.id == "vice_config":
                values.append("vice_config()")
            elif isinstance(elt, ast.Name) and elt.id == "vice":
                values.append("vice")
        if "args.vice" not in values and "vice" not in values:
            continue
        if "-remotemonitor" not in values and "-nativemonitor" not in values:
            continue
        check_tokens(path.name, values)

for runner in (root / "run_tests128.sh", root / "run_test_internal_worker.sh"):
    for lineno, line in enumerate(runner.read_text().splitlines(), start=1):
        stripped = line.strip()
        if not stripped.startswith('"$VICE" '):
            continue
        missing = [flag for flag in ('-config "$VICE_CONFIG"', "-default", "+saveres", "-VDC16KB", "+autostart-delay-random") if flag not in line]
        if missing:
            bad.append(f"{runner.name}:{lineno}: missing {', '.join(missing)}")

if bad:
    print("; ".join(bad))
    raise SystemExit(1)
PY
    then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_c128_save_slot_overlay_guard_check() {
    local name="c128_save_slot_overlay_guard"
    echo -n "  $name: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

text = Path("main.s").read_text()

def require_order(label: str, tokens: list[str]) -> None:
    pos = 0
    for token in tokens:
        idx = text.find(token, pos)
        if idx < 0:
            raise SystemExit(f"{label}: missing ordered token {token!r}")
        pos = idx + len(token)

required = {
    "resident active slot byte": [
        "c128_active_save_slot: .byte $ff",
    ],
    "title entry clears active slot": [
        "title_enter_menu:",
        "lda #$ff",
        "sta c128_active_save_slot",
    ],
    "new game starts with title-cleared active slot": [
        "cmp #$4e                // 'N' — new game",
        "jsr c128_modal_require_play",
        "jmp game_new_start",
    ],
    "title load clears stale active slot before load prompt": [
        "title_load_game:",
        "lda #$ff",
        "sta save_slot_index",
        "jsr c128_modal_load_game",
    ],
    "modal save restores and updates active slot": [
        "c128_modal_save_game:",
        "jsr c128_modal_require_persist",
        "jsr c128_require_save_media",
        "lda c128_active_save_slot",
        "sta save_slot_index",
        "jsr save_select_slot_prompt",
        "jsr save_game",
        "bcc !save_done+",
        "lda save_slot_index",
        "sta c128_active_save_slot",
    ],
    "modal load restores and updates active slot": [
        "c128_modal_load_game:",
        "jsr c128_modal_require_persist",
        "jsr c128_require_save_media",
        "lda c128_active_save_slot",
        "sta save_slot_index",
        "jsr save_select_slot_prompt",
        "jsr load_game",
        "bcc !load_done+",
        "lda save_slot_index",
        "sta c128_active_save_slot",
    ],
}

for label, tokens in required.items():
    require_order(label, tokens)
PY
)
    if [ "$?" -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    else
        echo "PASS"
        PASS=$((PASS + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_c128_look_overlay_guard_check() {
    local name="c128_look_overlay_guard"
    echo -n "  $name: "

    if python3 - <<'PY'
from pathlib import Path

lines = Path("look_trampoline.s").read_text().splitlines()
tokens = [
    "tramp_do_look:",
    "jsr tramp_ui_enter",
    "lda #C128_HELP_OVERLAY_ID",
    "jsr overlay_load",
    "bcs !done+",
    "jsr do_look",
    "!done:",
    "jmp tramp_ui_exit",
]

try:
    pos = next(index for index, line in enumerate(lines) if tokens[0] in line) + 1
except StopIteration:
    raise SystemExit(f"C128 LOOK overlay cleanup contract missing token: {tokens[0]}")

for token in tokens[1:]:
    for index in range(pos, min(pos + 40, len(lines))):
        if token in lines[index]:
            pos = index + 1
            break
    else:
        raise SystemExit(f"C128 LOOK overlay cleanup contract missing ordered token: {token}")
PY
    then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_disk_media_probe() {
    local name="$1"

    echo -n "  $name: "
    if python3 -u ../disk_media_probe.py --scenario "$name" --platform c128 --c1541 "$C1541"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_media_drive8_attach_read_write() {
    run_disk_media_probe "media_drive8_attach_read_write"
}

run_media_drive9_attach_read_write() {
    run_disk_media_probe "media_drive9_attach_read_write"
}

run_media_drive10_11_device_probe() {
    run_disk_media_probe "media_drive10_11_device_probe"
}

run_main_assembly_check() {
    echo -n "  main128_asm: "

    local build_log
    build_log="$(test128_tmp_file test128_main_build.log)"
    local force_base_rebuild=0
    if ! c128_active_variant_is "base"; then
        force_base_rebuild=1
    fi

    # KickAssembler can return 0 even when .assert fails, so gate on both
    # process status and emitted failure markers.
    if [ "$force_base_rebuild" -eq 1 ]; then
        if ! "${COMMODORE_MAKE[@]}" -W c128/main.s -W c128/boot128.s KICKASS="$KICKASS" build128 >"$build_log" 2>&1 || grep -q "FAILED!" "$build_log"; then
            echo "FAIL"
            grep -E "assert|FAILED|ERROR" "$build_log" | tail -5 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    elif ! "${COMMODORE_MAKE[@]}" KICKASS="$KICKASS" build128 >"$build_log" 2>&1 || grep -q "FAILED!" "$build_log"; then
        echo "FAIL"
        grep -E "assert|FAILED|ERROR" "$build_log" | tail -5 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    c128_sync_build_out
    local assert_line
    assert_line=$(grep "Made .*asserts" "$build_log" | tail -1)
    if [ -n "${assert_line:-}" ]; then
        echo "PASS (${assert_line})"
    else
        echo "PASS"
    fi
    c128_set_active_variant "base"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_artifact_budget_check() {
    echo -n "  c128_artifact_budget: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path
import re
import sys

prg = Path("../../../build/test/c128/moria128.prg")
vs = Path("../../../build/test/c128/main.vs")
if not prg.exists() or not vs.exists():
    print("missing build outputs")
    raise SystemExit(1)

data = prg.read_bytes()
if len(data) < 2:
    print("short prg")
    raise SystemExit(1)
load = data[0] | (data[1] << 8)
end = load + len(data) - 2 - 1

labels = {}
for line in vs.read_text().splitlines():
    m = re.match(r"al\s+C:([0-9A-Fa-f]+)\s+\.([A-Za-z0-9_]+)$", line)
    if m:
        labels[m.group(2)] = int(m.group(1), 16)

required = ["banked_code_end", "first_banked_function"]
missing = [name for name in required if name not in labels]
if missing:
    print("missing:" + ",".join(missing))
    raise SystemExit(1)

bad = []
if end > 0xFFFF:
    bad.append(f"prg_end=${end:05X}")
if labels["banked_code_end"] > 0xFFFA:
    bad.append(f"banked_code_end=${labels['banked_code_end']:04X}")
if labels["first_banked_function"] < 0xF000:
    bad.append(f"first_banked_function=${labels['first_banked_function']:04X}")

groups = {
    "title/runtime": ["title_menu_ready", "game_new_start", "load_resume_game"],
    "movement/render": ["main_loop", "vp_render_status_loop", "update_visibility", "render_viewport", "player_try_move"],
    "combat": ["player_attack_monster", "combat_apply_damage", "monster_attack_player"],
    "commands": ["item_aim_wand", "item_use_staff", "item_gain_spell", "player_cast_spell", "player_pray", "spell_list_display", "spell_execute_selected", "magic_check_new_spells", "calc_spell_failure", "ranged_fire", "throw_item", "bash_command"],
}

for group, names in groups.items():
    rendered = []
    for name in names:
        addr = labels.get(name)
        if addr is None:
            rendered.append(f"{name}=MISSING")
            bad.append(f"missing:{name}")
            continue
        rendered.append(f"{name}=${addr:04X}")
        if 0xD000 <= addr < 0xE000:
            bad.append(f"io_hole:{name}=${addr:04X}")
    print(group + ": " + ", ".join(rendered))

if bad:
    print("failures: " + ", ".join(bad))
    raise SystemExit(1)

print(f"budgets: prg_end=${end:04X}, first_banked_function=${labels['first_banked_function']:04X}, banked_code_end=${labels['banked_code_end']:04X}")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    echo "$check_out" | sed 's/^/    /'
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_symbol_placement_check() {
    echo -n "  main128_layout: "

    local sym_file="../../../build/test/c128/main.vs"
    if [ ! -f "$sym_file" ]; then
        echo "FAIL (missing $sym_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path
import re
sym = Path("../../../build/test/c128/main.vs").read_text().splitlines()
main_text = Path("main.s").read_text()
trampolines_text = Path("../../../build/trampolines/c128_trampolines.inc").read_text()
trampoline_sources = main_text + "\n" + trampolines_text
contract_source = Path("io_contracts.s").read_text().splitlines()
labels = {}
for line in sym:
    m = re.match(r"al\s+C:([0-9A-Fa-f]+)\s+\.([A-Za-z0-9_]+)$", line)
    if not m:
        continue
    labels[m.group(2)] = int(m.group(1), 16)

contract_patterns = {
    "below_io_hole": re.compile(r':C128AuditBelowIo\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "out_of_io_hole": re.compile(r':C128AuditOutOfIo\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*,\s*\$(\w+)\s*\)'),
    "runtime_low_bank0": re.compile(r':C128AuditRuntimeLow\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "runtime_projectile_bank0": re.compile(r':C128AuditRuntimeProjectile\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "runtime_input_bank0": re.compile(r':C128AuditRuntimeInput\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "startup_overlay": re.compile(r':C128AuditStartupOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "town_overlay": re.compile(r':C128AuditTownOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "death_overlay": re.compile(r':C128AuditDeathOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "help_overlay": re.compile(r':C128AuditHelpOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "ui_overlay": re.compile(r':C128AuditUiOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "items_overlay": re.compile(r':C128AuditItemsOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "dungeon_overlay": re.compile(r':C128AuditDungeonOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "chest_overlay": re.compile(r':C128AuditChestOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "home_overlay": re.compile(r':C128AuditHomeOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "storage_overlay": re.compile(r':C128AuditStorageOverlay\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
    "banked_window": re.compile(r':C128AuditBanked\("([^"]+)",\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'),
}

contracts = []
for raw in contract_source:
    line = raw.strip()
    if not line or line.startswith("//") or line.startswith("#"):
        continue
    for kind, pattern in contract_patterns.items():
        m = pattern.match(line)
        if not m:
            continue
        display = m.group(1)
        symbol = m.group(2)
        arg = int(m.group(3), 16) if kind == "out_of_io_hole" else None
        contracts.append((kind, display, symbol, arg))
        break

if not contracts:
    print("io_contracts.s: no parsed residency contracts")
    raise SystemExit(1)

required_labels = [
    "banked_code_end",
    "runtime_projectile_data_start",
    "runtime_projectile_data_end",
    "runtime_input_data_start",
    "runtime_input_data_end",
    "runtime_low_data_start",
    "runtime_low_data_end",
    "ovl_start_end",
    "ovl_town_end",
    "ovl_death_end",
    "ovl_help_end",
    "ovl_ui_end",
    "ovl_items_end",
    "ovl_gen_end",
    "ovl_chest_end",
    "ovl_home_end",
    "ovl_storage_end",
]

below_io_data = [
    "title_menu_str",
    "ds_save_str",
    "ds_game_str",
    "game_over_prompt_end",
]

bad = []
missing = []

for name in required_labels:
    if name not in labels:
        missing.append(name)

for name in below_io_data:
    if name not in labels:
        missing.append(name)
        continue
    if labels[name] >= 0xD000:
        bad.append((name, labels[name], "below_io_hole"))

if "msg_history" not in labels or "msg_history_end" not in labels or "msg_hist_idx" not in labels:
    missing.append("msg_history/msg_history_end/msg_hist_idx")
else:
    if labels["msg_history_end"] - labels["msg_history"] != (8 * 80):
        bad.append(("msg_history_span", labels["msg_history_end"] - labels["msg_history"], "width"))

for name in ("help_title_str", "help_lines"):
    if name not in labels:
        missing.append(name)
        continue
    if labels[name] < 0xE000 or labels[name] >= 0xF000:
        bad.append((name, labels[name], "overlay_window"))

for runtime_name, expected_load in (
    ("128.runtime.prg", 0x1000),
    ("128.input.prg", 0x0B00),
    ("128.proj.prg", 0x0A80),
    ("128.fdisk.prg", 0x0D60),
    ("128.huff.prg", 0xF000),
    ("128.hvec.prg", 0xFFFA),
    ("128.persist.prg", 0xAF00),
    ("128.play.prg", 0xAF00),
    ("128.bank.prg", 0xF000),
):
    runtime_prg = Path("../../../build/test/c128") / runtime_name
    if not runtime_prg.exists():
        missing.append(f"../../../build/test/c128/{runtime_name}")
        continue
    data = runtime_prg.read_bytes()
    if len(data) < 2:
        bad.append((runtime_name, len(data), "short"))
        continue
    load = data[0] | (data[1] << 8)
    if load != expected_load:
        bad.append((f"{runtime_name} header", load, "load_header"))

if "runtime_low_data_start" in labels and labels["runtime_low_data_start"] != 0x1000:
    bad.append(("runtime_low_data_start", labels["runtime_low_data_start"], "runtime_low_base"))

overlay_limits = {
    "startup_overlay": labels.get("ovl_start_end"),
    "town_overlay": labels.get("ovl_town_end"),
    "death_overlay": labels.get("ovl_death_end"),
    "help_overlay": labels.get("ovl_help_end"),
    "ui_overlay": labels.get("ovl_ui_end"),
    "items_overlay": labels.get("ovl_items_end"),
    "dungeon_overlay": labels.get("ovl_gen_end"),
    "chest_overlay": labels.get("ovl_chest_end"),
    "home_overlay": labels.get("ovl_home_end"),
    "storage_overlay": labels.get("ovl_storage_end"),
}

for kind, _display, symbol, arg in contracts:
    if symbol not in labels:
        missing.append(symbol)
        continue
    addr = labels[symbol]
    if kind == "below_io_hole":
        if addr >= 0xD000:
            bad.append((symbol, addr, kind))
    elif kind == "out_of_io_hole":
        if 0xD000 <= addr < arg:
            bad.append((symbol, addr, kind))
    elif kind == "runtime_low_bank0":
        start = labels.get("runtime_low_data_start")
        end = labels.get("runtime_low_data_end")
        if start is None or end is None:
            missing.extend(name for name in ("runtime_low_data_start", "runtime_low_data_end") if name not in labels)
        elif not (start <= addr < end):
            bad.append((symbol, addr, kind))
    elif kind == "runtime_projectile_bank0":
        start = labels.get("runtime_projectile_data_start")
        end = labels.get("runtime_projectile_data_end")
        if start is None or end is None:
            missing.extend(name for name in ("runtime_projectile_data_start", "runtime_projectile_data_end") if name not in labels)
        elif not (start <= addr < end):
            bad.append((symbol, addr, kind))
    elif kind == "runtime_input_bank0":
        start = labels.get("runtime_input_data_start")
        end = labels.get("runtime_input_data_end")
        if start is None or end is None:
            missing.extend(name for name in ("runtime_input_data_start", "runtime_input_data_end") if name not in labels)
        elif not (start <= addr < end):
            bad.append((symbol, addr, kind))
    elif kind == "banked_window":
        end = labels.get("banked_code_end")
        if end is None:
            missing.append("banked_code_end")
        elif not (0xF000 <= addr < end):
            bad.append((symbol, addr, kind))
    else:
        end = overlay_limits.get(kind)
        if end is None:
            missing.append(kind)
        elif not (0xE000 <= addr < end):
            bad.append((symbol, addr, kind))

for label in (
    "tramp_ui_help_display",
    "tramp_ui_inv_display",
    "tramp_ui_inv_select_display",
    "tramp_ui_equip_display",
    "tramp_ui_recall",
):
    if f"{label}:" not in trampoline_sources:
        print(f"{label}: missing UI trampoline definition")
        raise SystemExit(1)
    if f"{label}:\n    jsr init_copy_banked" in trampoline_sources:
        print(f"{label}: stale per-entry init_copy_banked reload reintroduced")
        raise SystemExit(1)

if "tramp_ui_exit:\n    lda #$36                    // BANK_NO_BASIC\n    sta $01\n    lda #$3e                    // MMU_ALL_RAM\n    sta $ff00\n    jsr c128_restore_runtime_guards\n    cli" not in main_text:
    print("tramp_ui_exit: expected runtime guard restore before CLI")
    raise SystemExit(1)

if "ldx #21\n    jsr vdc_write_reg\n    lda #8\n    dex                         // 20\n    jsr vdc_write_reg" not in main_text:
    print("vdc_attr_base_init: expected reg21/reg20 init sequence with lda #8 for reg20")
    raise SystemExit(1)

if missing or bad:
    if missing:
        print("missing:" + ",".join(missing))
    for name, addr, kind in bad:
        if isinstance(addr, int):
            print(f"bad:{kind}:{name}=${addr:04X}")
        else:
            print(f"bad:{kind}:{name}={addr}")
    raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_user_visible_string_guard_check() {
    echo -n "  user_visible_string_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

main_text = Path("main.s").read_text()
common = Path("..") / "common"
reu_text = (common / "reu.s").read_text()
tier_text = Path("../../../core/6502/tier_manager.s").read_text()
overlay_text = (common / "overlay.s").read_text()
storage_overlay_text = (Path("hal") / "storage_overlay_names.s").read_text()
storage_tier_text = (Path("hal") / "storage_tier_names.s").read_text()
required = {
    "runtime_low_filename/display alias": 'runtime_low_filename:\nruntime_low_display_str:\n    .text "128.RUNTIME"\nruntime_low_filename_end:\n    .byte 0\n.const RUNTIME_LOW_FILENAME_LEN = runtime_low_filename_end - runtime_low_filename',
    "runtime_input null-terminated load filename": 'runtime_input_filename_end:\n    .byte 0\n.const RUNTIME_INPUT_FILENAME_LEN = runtime_input_filename_end - runtime_input_filename',
    "runtime_common null-terminated load filename": 'runtime_common_filename_end:\n    .byte 0\n.const RUNTIME_COMMON_FILENAME_LEN = runtime_common_filename_end - runtime_common_filename',
    "REU tier display points at HAL load filenames": '.label reu_fn_tier_lo = hal_storage_tier_name_lo',
    "REU overlay display points at HAL load filenames": '.label reu_fn_ovl_lo = hal_storage_overlay_name_lo',
}

sources = {
    "runtime_low_filename/display alias": main_text,
    "runtime_input null-terminated load filename": main_text,
    "runtime_common null-terminated load filename": main_text,
    "REU tier display points at HAL load filenames": reu_text,
    "REU overlay display points at HAL load filenames": reu_text,
}

missing = [name for name, token in required.items() if token not in sources[name]]
if missing:
    for name in missing:
        print(f"{name} must stay a single unshortened source string")
    raise SystemExit(1)

for forbidden in (
    'reu_fn_t1: .text',
    'reu_fn_o1: .text',
):
    if forbidden in reu_text:
        print(f"{forbidden} reintroduced a duplicate display filename")
        raise SystemExit(1)

for name in ("hal_storage_tier_1_name", "hal_storage_tier_2_name", "hal_storage_tier_3_name", "hal_storage_tier_4_name"):
    if f"{name}:" not in storage_tier_text or f"{name}_len" not in storage_tier_text:
        print(f"{name} must be a platform-owned C128 tier filename literal with explicit length")
        raise SystemExit(1)

for name in ("hal_storage_overlay_start_name", "hal_storage_overlay_town_name", "hal_storage_overlay_death_name", "hal_storage_overlay_gen_name", "hal_storage_overlay_help_name", "hal_storage_overlay_ui_name", "hal_storage_overlay_items_name"):
    if f"{name}:" not in storage_overlay_text or f"{name}_len" not in storage_overlay_text:
        print(f"{name} must be a platform-owned C128 overlay filename literal with explicit length")
        raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_80col_layout_guard_check() {
    echo -n "  layout80_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

root = Path("..").resolve()
core = root.parent.parent / "core" / "6502"
screen = (root / "c128" / "screen_vdc.s").read_text()
render = (root / "c128" / "dungeon_render_vdc.s").read_text()
main128 = (root / "c128" / "main.s").read_text()
msgs = (core / "ui_messages.s").read_text()
status = (core / "ui_status.s").read_text()
help_s = (core / "ui_help.s").read_text()
swap = (root / "common" / "disk_swap.s").read_text()
char_s = (core / "ui_character.s").read_text()
sysinfo = (core / "title_sysinfo_banked.s").read_text()

def must_contain(text: str, snippet: str, err: str):
    if snippet not in text:
        print(err)
        raise SystemExit(1)

def must_not_contain(text: str, snippet: str, err: str):
    if snippet in text:
        print(err)
        raise SystemExit(1)

must_contain(screen, '#import "hal/layout.s"', "screen_vdc must import layout HAL constants")
must_contain(screen, ".const SCREEN_COLS = hal_layout_screen_cols", "screen_vdc must alias SCREEN_COLS to layout HAL")
must_contain(screen, ".const VIEWPORT_X  = hal_layout_viewport_x", "screen_vdc must alias VIEWPORT_X to layout HAL")
must_contain(screen, ".const VIEWPORT_W  = hal_layout_viewport_w", "screen_vdc must alias VIEWPORT_W to layout HAL")
must_contain(screen, ".const VDC_ATTR_MODE = $80", "screen_vdc must keep VDC_ATTR_MODE=$80 (Set 1 charset)")
must_not_contain(screen, "SCREEN_COL_OFFSET", "screen_vdc must not use implicit SCREEN_COL_OFFSET")
must_not_contain(render, "VIEWPORT_X + SCREEN_COL_OFFSET", "dungeon_render_vdc must use explicit VIEWPORT_X only")

must_contain(msgs, ".const MSG_HIST_LEN   = SCREEN_COLS", "ui_messages must size history by SCREEN_COLS")
must_contain(status, ".const STS_ROW21_NAME_COL = hal_layout_status_row21_name_col", "ui_status must use compile-time HAL layout constants")
must_contain(help_s, ".const HELP_FRAME_RIGHT_COL = SCREEN_COLS - 1", "ui_help border must use SCREEN_COLS")
must_contain(swap, ".const DS_PROMPT_COL = (SCREEN_COLS - 19) / 2", "disk_swap prompt centering must use SCREEN_COLS math")
must_contain(main128, "lda #TITLE_MENU_COL", "title menu must use TITLE_MENU_COL")
must_contain(char_s, ".byte 10 | UCF_ALIGN9, 2, <char_gold_label,   >char_gold_label,   UC_OP_GOLD", "ui_character 80-col gold row must stay at row 10")
must_contain(char_s, ".byte 10, UCHAR_COL_L,   <char_gold_label,   >char_gold_label,   UC_OP_GOLD", "ui_character 40-col gold row must stay at row 10")
must_contain(char_s, ".const UCHAR_COL_L = hal_layout_character_col_l", "ui_character C128 columns must stay centered for 80-col")
must_contain(sysinfo, "ldx #((SCREEN_COLS - 15) / 2)", "title sysinfo baseline must be centered on C128")
must_contain(status, "lda #STS_ROW21_NAME_COL\n    sta zp_cursor_col", "status row 21 name must use dedicated C128 anchor")

for src_name, src_text in (
    ("ui_messages.s", msgs),
    ("ui_status.s", status),
    ("ui_help.s", help_s),
    ("disk_swap.s", swap),
):
    if "zp_machine_type" in src_text:
        print(f"{src_name} reintroduced runtime machine checks")
        raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_prompt_irq_guard_check() {
    echo -n "  prompt_irq_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path
import re

root = Path("..").resolve()
core = root.parent.parent / "core" / "6502"
screen = (root / "c128" / "screen_vdc.s").read_text().splitlines()
main_text = (root / "c128" / "main.s").read_text()
items = (core / "player_items.s").read_text().splitlines()
item_mod = ((core / "item.s").read_text() + "\n"
            + (core / "item_drop_cold.s").read_text()).splitlines()
item_cmd_mod = (core / "player_item_commands.s").read_text().splitlines()
item_actions_mod = (core / "item_actions_overlay.s").read_text().splitlines()
throw_mod = (core / "throw.s").read_text().splitlines()
loop_mod = (core / "game_loop.s").read_text().splitlines()
dfeat = (core / "dungeon_features.s").read_text().splitlines()
help_mod = (core / "ui_help.s").read_text().splitlines()
store_mod = (core / "ui_store.s").read_text().splitlines()
loop_helpers = ((core / "game_loop_helpers.s").read_text() + "\n"
                + (core / "ui_help_command.s").read_text() + "\n"
                + (core / "ui_help_cmd_cold.s").read_text()).splitlines()
player_magic_mod = (core / "player_magic.s").read_text().splitlines()
spell_effects_mod = ((core / "spell_effects.s").read_text() + "\n"
                     + (core / "eff_identify_prompt_cold.s").read_text()).splitlines()
ui_wizard_mod = (core / "ui_wizard.s").read_text().splitlines()
ui_messages_mod = (core / "ui_messages.s").read_text().splitlines()
input128_text = (root / "c128" / "input128.s").read_text()

def first_instructions_after(label: str, lines: list[str], count: int) -> list[str]:
    in_block = False
    out = []
    for ln in lines:
        s = ln.strip()
        if not in_block:
            if s.startswith(label):
                in_block = True
            continue
        if not s or s.startswith("//"):
            continue
        if s.endswith(":"):
            break
        out.append(s)
        if len(out) >= count:
            break
    return out

def has_pair(lines: list[str], token_a: str, token_b: str) -> bool:
    for i, ln in enumerate(lines):
        if token_a in ln:
            for j in range(i + 1, min(i + 8, len(lines))):
                if token_b in lines[j]:
                    return True
            return False
    return False

def has_ordered_chain(lines: list[str], tokens: list[str], window: int = 28) -> bool:
    for i, ln in enumerate(lines):
        if tokens[0] not in ln:
            continue
        pos = i
        ok = True
        for tok in tokens[1:]:
            found = False
            for j in range(pos + 1, min(pos + 1 + window, len(lines))):
                if tok in lines[j]:
                    pos = j
                    found = True
                    break
            if not found:
                ok = False
                break
        if ok:
            return True
    return False

def section_after(label: str, lines: list[str]) -> list[str]:
    out = []
    in_block = False
    for ln in lines:
        s = ln.strip()
        if not in_block:
            if s.startswith(label):
                in_block = True
            continue
        if s and s.endswith(":") and not s.startswith("!"):
            break
        out.append(s)
    return out

first2 = first_instructions_after("screen_put_string:", screen, 2)
if len(first2) < 2 or (not first2[0].lower().startswith("php")) or (not first2[1].lower().startswith("sei")):
    print(f"screen_put_string must start with php; sei, found: {first2!r}")
    raise SystemExit(1)

if not (
    has_pair(item_cmd_mod, "ldx #HSTR_PIW_TAKEOFF_PROMPT", "jsr huff_print_msg")
    or has_pair(item_cmd_mod, "ldx #HSTR_PIW_TAKEOFF_PROMPT", "jsr piw_print_prompt_with_count")
):
    print("item_takeoff prompt is not using Huffman-backed prompt path")
    raise SystemExit(1)

if not has_ordered_chain(items, [
    "piw_print_prompt_with_count:",
    "php",
    "sei",
    "jsr huff_decode_string",
], window=8) or not has_ordered_chain(items, [
    "!piw_prompt_print:",
    "plp",
    "jmp msg_print_current_ptr",
], window=8):
    print("piw_print_prompt_with_count is not preserving IRQ state around cached Huffman prompt rendering")
    raise SystemExit(1)

ui_wizard_confirm_prefix = first_instructions_after("ui_wizard_display:", ui_wizard_mod, 14)
if any("ui_wizard_restore_gameplay_view" in line for line in ui_wizard_confirm_prefix):
    print("C128 wizard confirmation must not redraw gameplay before WIZARD? prompt")
    raise SystemExit(1)
if not any('.text "Q to cancel"' in line for line in ui_wizard_mod):
    print("Wizard cancel text should be explicit: Q to cancel")
    raise SystemExit(1)
for bad_wizard_cancel_text in ('.text "Q cancel"', '.text "Q cancels"'):
    if any(bad_wizard_cancel_text in line for line in ui_wizard_mod):
        print(f"Wizard cancel text must not use inconsistent wording: {bad_wizard_cancel_text}")
        raise SystemExit(1)
# Two copies since 2026-11-07: wiz_row4_str and wiz_footer_str share one.
if sum(1 for line in ui_wizard_mod if '.text "Q to cancel"' in line) != 2:
    print("All ui_wizard cancel/footer strings should say: Q to cancel")
    raise SystemExit(1)

required_chains = [
    ("item_wear", item_cmd_mod, [
        "ldx #HSTR_PIW_WEAR_PROMPT",
        "jsr piw_select_filtered_inv",
    ]),
    ("item_takeoff", item_cmd_mod, [
        "ldx #HSTR_PIW_TAKEOFF_PROMPT",
        "jsr piw_print_prompt_with_count",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("item_quaff", item_cmd_mod, [
        "ldx #HSTR_PIQ_QUAFF_PROMPT",
        "jsr piw_select_filtered_inv",
    ]),
    ("item_read_scroll", item_actions_mod, [
        "ldx #HSTR_PIQ_READ_PROMPT",
        "jsr item_action_select_filtered_inv",
    ]),
    ("item_aim_wand", item_actions_mod, [
        "ldx #HSTR_PIW_AIM_PROMPT",
        "jsr item_action_select_filtered_inv",
    ]),
    ("item_use_staff", item_actions_mod, [
        "ldx #HSTR_PIW_USE_PROMPT",
        "jsr item_action_select_filtered_inv",
    ]),
    ("item_gain_spell", (core / "player_gain_spell_impl.s").read_text().splitlines(), [
        "!igs_have_choices:",
        "jsr input_prepare_modal_dismiss_key",
        "jsr spell_list_display",
        "jsr hal_input_get_key",
    ]),
    ("item_drop", item_mod, [
        "ldx #HSTR_IDR_PROMPT",
        "jsr piw_prompt_filtered_inv",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("throw_item", throw_mod, [
        "ldx #HSTR_TW_PROMPT",
        "jsr item_action_select_filtered_inv",   # ITEMS-overlay command, like read/aim/use
    ]),
    ("get_direction_target", dfeat, [
        "ldx #HSTR_DF_DIRECTION",
        "jsr huff_print_msg",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_inventory_dismiss", loop_helpers, [
        "cmd_show_inventory_view:",
        "jsr tramp_ui_inv_display",
        "jsr input_prepare_modal_dismiss_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_equipment_dismiss", loop_helpers, [
        "cmd_show_equipment_view:",
        "jsr tramp_ui_equip_display",
        "jsr input_prepare_modal_dismiss_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_help_dismiss", loop_helpers, [
        "cmd_show_help_view:",
        "jsr tramp_ui_help_display",
        "jsr input_prepare_modal_dismiss_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_char_info_dismiss", loop_helpers, [
        "cmd_show_character_view:",
        "jsr tramp_ui_char_display",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_recall_prompt", loop_helpers, [
        "cmd_recall_view:",
        "jsr hal_screen_put_string",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("cmd_recall_dismiss", loop_helpers, [
        "jsr tramp_ui_recall",
        "jsr input_prepare_modal_dismiss_key",
        "jmp hal_input_get_key",
    ]),
    ("store_buy_prompt", store_mod, [
        "ldx #MSG_BUY_WHICH",
        "jsr store_clear_show_msg",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("store_buy_confirm", store_mod, [
        "jsr sbuy_show_price",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("store_sell_prompt", store_mod, [
        "ldx #MSG_SELL_WHICH",
        "jsr show_msg",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("store_sell_confirm", store_mod, [
        "jsr ssell_show_offer",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("store_haggle_number", store_mod, [
        "input_read_number:",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("spell_prompt_choice", player_magic_mod, [
        "pm_prompt_visible_spell_choice:",
        "jsr input_prepare_followup_key",
        "jsr piw_print_prompt_with_count",
        "jsr input_get_followup_key",
    ]),
    ("identify_prompt_choice", spell_effects_mod, [
        "eff_identify_prompt:",
        "jsr piw_prompt_filtered_inv",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("inventory_overlay_select", (core / "player_items.s").read_text().splitlines(), [
        "show_inv_and_select:",
        "jsr input_prepare_selectable_overlay_key",
        "jsr tramp_ui_inv_select_display",
        "jsr input_get_followup_key",
    ]),
    ("spell_list_overlay_select", player_magic_mod, [
        "!pm_psc_show_list:",
        "jsr input_prepare_selectable_overlay_key",
        "jsr tramp_spell_list_display",
        "jsr input_get_followup_key",
    ]),
    ("study_list_overlay_select", (core / "player_gain_spell_impl.s").read_text().splitlines(), [
        "!igs_have_choices:",
        "jsr input_prepare_modal_dismiss_key",
        "jsr spell_list_display",
        "jsr hal_input_get_key",
    ]),
    ("wizard_confirm_prompt", ui_wizard_mod, [
        "ui_wizard_display:",
        "lda #<wiz_confirm_str",
        "jsr msg_print",
        "jsr input_prepare_followup_key",
        "jsr hal_input_get_key",
    ]),
    ("wizard_heal_choice", ui_wizard_mod, [
        "ui_wizard_cmd_heal_cure:",
        "lda player_data + PL_MAX_MANA",
        "sta player_data + PL_MANA",
        "sta zp_player_mp",
        "sta zp_player_mmp",
    ]),
    ("more_prompt_release_wait", ui_messages_mod, [
        "!show_more:",
        "jsr msg_show_more",
        "#if HAL_INPUT_MORE_WAITS_RELEASE",
        "jsr hal_input_wait_release",
        "jsr hal_input_get_key",
    ]),
    ("overcast_faint_more_release_wait", player_magic_mod, [
        "!pm_cm_more:",
        "jsr msg_show_more",
        "#if HAL_INPUT_MORE_WAITS_RELEASE",
        "jsr hal_input_wait_release",
        "jsr hal_input_get_key",
    ]),
    ("player_died_more_release_wait", loop_mod, [
        "player_died:",
        "jsr msg_show_more",
        "#if HAL_INPUT_MORE_WAITS_RELEASE",
        "jsr hal_input_wait_release",
        "jsr hal_input_get_key",
    ]),
]

if "#define HAL_INPUT_MORE_WAITS_RELEASE" not in input128_text:
    print("input128.s must enable HAL_INPUT_MORE_WAITS_RELEASE")
    raise SystemExit(1)

for name, lines, chain in required_chains:
    if not has_ordered_chain(lines, chain):
        print(f"{name} must gate with input_wait_release before input_get_key")
        raise SystemExit(1)

if not has_ordered_chain(item_actions_mod, [
    "item_action_get_key:",
    "jsr hal_input_get_key",
    "#if HAL_PLATFORM_ITEM_ACTION_KEY_RESTORES_BANK",
    "jmp hal_platform_item_action_restore_bank",
    "#else",
    "rts",
]):
    print("C128 item overlay key reads must restore overlay banking via hal_platform_item_action_restore_bank")
    raise SystemExit(1)

if not has_ordered_chain(main_text.splitlines(), [
    "hal_platform_item_action_restore_bank:",
    "pha",
    "lda #MMU_ALL_RAM",
    "sta hal_memory_mmu_config_register",
    "lda #BANK_NO_ROMS",
    "sta hal_memory_cpu_port",
    "pla",
    "rts",
]):
    print("C128 main.s must define hal_platform_item_action_restore_bank preserving A and banking")
    raise SystemExit(1)

if not has_ordered_chain(items, [
    "show_inv_and_select:",
    "ldx piw_return_overlay",
    "jsr overlay_load",
    "jsr hal_overlay_post_reload",
], window=35):
    print("core/6502/player_items.s show_inv_and_select must call hal_overlay_post_reload after overlay_load")
    raise SystemExit(1)

if any("$0102,x" in ln or "$0104,x" in ln for ln in items):
    print("core/6502/player_items.s must not hardcode $0102,x/$0104,x stack probing")
    raise SystemExit(1)

if not has_ordered_chain(main_text.splitlines(), [
    "hal_overlay_post_reload:",
    "jsr hal_platform_runtime_resync",
    "lda #MMU_ALL_RAM",
    "sta hal_memory_mmu_config_register",
    "sei",
    "lda #BANK_NO_KERNAL",
    "sta hal_memory_cpu_port",
    "rts",
]):
    print("C128 main.s must define hal_overlay_post_reload")
    raise SystemExit(1)

for name in ("item_read_scroll:", "item_aim_wand:", "item_use_staff:"):
    body = section_after(name, item_actions_mod)
    if any("jsr hal_input_get_key" in line for line in body):
        print(f"{name[:-1]} must use item_action_get_key, not direct input_get_key")
        raise SystemExit(1)

if not has_ordered_chain(help_mod, [
    "#if HAL_SCREEN_HELP_LINE_USES_API",
    "jsr hal_screen_put_char",
    "#else",
    "sta (zp_screen_lo),y",
]):
    print("ui_help_draw_line must use the HAL character API on C128 and keep direct RAM path only for C64")
    raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_item_overlay_key_guard_check() {
    echo -n "  item_overlay_key_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

root = Path("..").resolve()
core = root.parent.parent / "core" / "6502"
items = (core / "item_actions_overlay.s").read_text().splitlines()
c128_main = (root / "c128" / "main.s").read_text().splitlines()

def has_ordered_chain(lines: list[str], tokens: list[str], window: int = 28) -> bool:
    for i, ln in enumerate(lines):
        if tokens[0] not in ln:
            continue
        pos = i
        ok = True
        for tok in tokens[1:]:
            found = False
            for j in range(pos + 1, min(pos + 1 + window, len(lines))):
                if tok in lines[j]:
                    pos = j
                    found = True
                    break
            if not found:
                ok = False
                break
        if ok:
            return True
    return False

def section_after(label: str, lines: list[str]) -> list[str]:
    out = []
    in_block = False
    for ln in lines:
        s = ln.strip()
        if not in_block:
            if s.startswith(label):
                in_block = True
            continue
        if s and s.endswith(":") and not s.startswith("!"):
            break
        out.append(s)
    return out

player_items = (core / "player_items.s").read_text().splitlines()

if not has_ordered_chain(items, [
    "item_action_get_key:",
    "jsr hal_input_get_key",
    "#if HAL_PLATFORM_ITEM_ACTION_KEY_RESTORES_BANK",
    "jmp hal_platform_item_action_restore_bank",
    "#else",
    "rts",
]):
    print("C128 item overlay key reads must restore overlay banking via hal_platform_item_action_restore_bank")
    raise SystemExit(1)

if not has_ordered_chain(c128_main, [
    "hal_platform_item_action_restore_bank:",
    "pha",
    "lda #MMU_ALL_RAM",
    "sta hal_memory_mmu_config_register",
    "lda #BANK_NO_ROMS",
    "sta hal_memory_cpu_port",
    "pla",
    "rts",
]):
    print("C128 main.s must define hal_platform_item_action_restore_bank preserving A and banking")
    raise SystemExit(1)

if not has_ordered_chain(player_items, [
    "show_inv_and_select:",
    "ldx piw_return_overlay",
    "jsr overlay_load",
    "jsr hal_overlay_post_reload",
], window=35):
    print("core/6502/player_items.s show_inv_and_select must call hal_overlay_post_reload after overlay_load")
    raise SystemExit(1)

if any("$0102,x" in ln or "$0104,x" in ln for ln in player_items):
    print("core/6502/player_items.s must not hardcode $0102,x/$0104,x stack probing")
    raise SystemExit(1)

if not has_ordered_chain(c128_main, [
    "hal_overlay_post_reload:",
    "jsr hal_platform_runtime_resync",
    "lda #MMU_ALL_RAM",
    "sta hal_memory_mmu_config_register",
    "sei",
    "lda #BANK_NO_KERNAL",
    "sta hal_memory_cpu_port",
    "rts",
]):
    print("C128 main.s must define hal_overlay_post_reload")
    raise SystemExit(1)

if not has_ordered_chain(items, [
    "item_action_select_filtered_inv:",
    "jsr item_action_get_key",
    "cmp #$3f",
    "lda #OVL_ITEMS",
    "sta piw_return_overlay",
    "jmp piw_select_filtered_inv_key",
]):
    print("C128 item overlay must mark ?-opened inventory selectors as returning to OVL_ITEMS")
    raise SystemExit(1)

if not has_ordered_chain(items, [
    "irs_effect_p3_swap:",
    "#if HAL_PLATFORM_STAFF_SPEED_TRAMPOLINED",
    "cmp #ITEM_SLOT_STAFF_OF_SPEED",
    "beq !irsp3_staff_speed+",
    "!irsp3_staff_speed:",
    "jmp tramp_staff_speed_items",
], window=40):
    print("C128 Staff of Speed must leave the items overlay through its resident trampoline")
    raise SystemExit(1)

if not has_ordered_chain(c128_main, [
    "tramp_staff_speed_items:",
    "lda #OVL_DEATH",
    "jsr overlay_load",
    "jsr eff_staff_speed",
    "lda #OVL_ITEMS",
    "jsr overlay_load",
]):
    print("C128 Staff of Speed trampoline must run haste and restore OVL_ITEMS")
    raise SystemExit(1)

magic_execute = (core / "player_magic_execute_overlay.s").read_text().splitlines()
if not has_ordered_chain(magic_execute, [
    "pmx_pick_recharge_item:",
    "jsr hal_input_get_key",
    "cmp #$3f",
    "lda current_overlay",
    "sta piw_return_overlay",
    "jmp piw_select_filtered_inv_key",
]):
    # The overlay the picker runs in: OVL_DEATH on the C128, where a Scroll of
    # Recharging's '?' list came back to OVL_SPELL and jammed (2026-11-12).
    print("C128 ?-opened recharge selectors must return to the overlay the picker runs in (current_overlay)")
    raise SystemExit(1)

for name in ("item_read_scroll:", "item_aim_wand:", "item_use_staff:"):
    body = section_after(name, items)
    if any("jsr hal_input_get_key" in line for line in body):
        print(f"{name[:-1]} must use item_action_get_key, not direct input_get_key")
        raise SystemExit(1)
    if not (
        any("jsr item_action_get_key" in line for line in body)
        or any("jsr item_action_select_filtered_inv" in line for line in body)
    ):
        print(f"{name[:-1]} must use item_action_get_key or item_action_select_filtered_inv")
        raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_input_run_guard_check() {
    echo -n "  input_run_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

lines = (
    Path("input128.s").read_text().splitlines()
    + Path("input_run_raw128.s").read_text().splitlines()
)

def block(label: str) -> list[str]:
    out = []
    in_block = False
    for ln in lines:
        s = ln.strip()
        if not in_block:
            if s.startswith(label):
                in_block = True
            continue
        if s.endswith(":") and not s.startswith("!"):
            break
        out.append(s)
    return out

errors = []
scan_block = block("input_run_scan_held_raw:")
held_block = block("input_run_key_held:")

if not scan_block:
    errors.append("missing input_run_scan_held_raw block")
elif any("cia_scan_petscii" in ln for ln in scan_block):
    errors.append("input_run_scan_held_raw must not call cia_scan_petscii")

if not held_block and not any(".label input_run_key_held = input_run_scan_held_raw" in ln for ln in lines):
    errors.append("missing input_run_key_held block or raw-scan alias")
elif any("irk_neutral_latch" in ln for ln in held_block):
    errors.append("input_run_key_held still depends on irk_neutral_latch")

if not any("input_run_row_has_nonmodifier:" in ln for ln in lines):
    errors.append("missing input_run_row_has_nonmodifier helper")

if errors:
    print("\n".join(errors))
PY
)
    if [ -n "$check_out" ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_ref_hal_guard_check() {
    echo -n "  ref_hal_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path
import re

root = Path("..").resolve()
common = root.parent.parent / "core" / "6502"
helper = common / "input_ui_helpers.s"

runtime_exclusions = {}
runtime_counts = {}
runtime_leaks: list[str] = []
kbdbuf_leaks: list[str] = []
helper_raw_kbdbuf = 0


def code_lines(path: Path):
    for lineno, raw in enumerate(path.read_text().splitlines(), start=1):
        code = raw.split("//", 1)[0].strip()
        if code:
            yield lineno, code


for path in sorted(common.glob("*.s")):
    for lineno, code in code_lines(path):
        for token in ("c128_restore_runtime_guards", "c128_restore_runtime_vectors"):
            if token not in code:
                continue
            allowed = runtime_exclusions.get(path.name, {})
            if token in allowed:
                runtime_counts[path.name][token] += code.count(token)
            else:
                runtime_leaks.append(f"{path.name}:{lineno}: {token}")

        if re.search(r"\bKBDBUF_COUNT\b", code):
            if path.name == helper.name:
                helper_raw_kbdbuf += len(re.findall(r"\bKBDBUF_COUNT\b", code))
            else:
                kbdbuf_leaks.append(f"{path.name}:{lineno}: KBDBUF_COUNT")

if runtime_leaks:
    print("unexpected shared runtime-repair references:")
    for hit in runtime_leaks:
        print(f"  {hit}")
    raise SystemExit(1)

for path_name, token_counts in runtime_counts.items():
    for token, count in token_counts.items():
        expected = runtime_exclusions[path_name][token]
        if count != expected:
            print(f"{path_name} must contain exactly {expected} live {token} reference(s), found {count}")
            raise SystemExit(1)

if kbdbuf_leaks:
    print("unexpected raw KBDBUF_COUNT references in shared code:")
    for hit in kbdbuf_leaks:
        print(f"  {hit}")
    raise SystemExit(1)

if helper_raw_kbdbuf != 0:
    print(f"{helper.name} must keep KBDBUF_COUNT wrapped behind hal_input_kbdbuf_count, found {helper_raw_kbdbuf} raw use(s)")
    raise SystemExit(1)

helper_text = helper.read_text()
if "hal_input_kbdbuf_count" not in helper_text:
    print("input_ui_helpers.s must own the wrapped keyboard-buffer alias")
    raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_save_load_guard_check() {
    echo -n "  save_load_guard: "

    local check_out
    check_out=$(python3 - <<'PY'
from pathlib import Path

save = Path("../../shared/save.s").read_text().splitlines()

try:
    start = next(i for i, line in enumerate(save) if line.strip() == "load_read_byte:")
    end = next(i for i in range(start + 1, len(save)) if save[i].startswith("// ==="))
except StopIteration:
    print("could not locate load_read_byte body")
    raise SystemExit(1)

body = "\n".join(save[start:end])
if body.count("jsr SAVE_READST") < 1:
    print("load_read_byte must check SAVE_READST after SAVE_CHRIN")
    raise SystemExit(1)
if "jsr SAVE_READST\n#if HAL_STORAGE_STREAM_CHUNKED" not in body:
    print("load_read_byte must read status immediately after SAVE_CHRIN")
    raise SystemExit(1)
if "beq !lrby_read+" in body:
    print("load_read_byte must not use the old pre-read status gate")
    raise SystemExit(1)
if "jsr SAVE_CHRIN" not in body:
    print("load_read_byte lost the sequential byte read")
    raise SystemExit(1)
if "inc save_io_error" not in body:
    print("load_read_byte must flag save_io_error on read status failure")
    raise SystemExit(1)

required = [
    ("load_read_block:", "lda save_io_error\n    bne !lrb_c128_done+"),
    ("load_read_map_c128:", "lda save_io_error\n    bne !lrm_done+"),
    ("save_write_block:", "jsr c128_save_stream_chunk"),
    ("load_read_block:", "jsr c128_load_stream_chunk"),
    ("save_write_map_c128:", "jsr save_stage_map_c128"),
    ("load_read_map_c128:", "jsr load_unstage_map_c128"),
]
text = "\n".join(save)
save_fail = text[text.find("!save_media_fail:"):text.find("save_return_fail:")]
if "jsr huff_print_msg" not in save_fail:
    print("save media failure must display a message")
    raise SystemExit(1)
if "jsr input_get_modal_dismiss_key" not in save_fail:
    print("save media failure must wait for modal dismiss on C128")
    raise SystemExit(1)
if "#if !C128" in save_fail:
    print("save media failure must not compile out the C128 modal dismiss")
    raise SystemExit(1)
save_error = text[text.find("!save_error:"):text.find("    jmp save_return_fail", text.find("!save_error:"))]
if "jsr input_get_modal_dismiss_key" not in save_error:
    print("save write error must wait for modal dismiss on C128")
    raise SystemExit(1)
if "#if !C128" in save_error:
    print("save write error must not compile out the C128 modal dismiss")
    raise SystemExit(1)
for label, chain in required:
    idx = text.find(label)
    if idx == -1:
        print(f"could not locate {label}")
        raise SystemExit(1)
    window = text[idx:idx + 600]
    if chain not in window:
        print(f"{label} must stop once save_io_error is set")
        raise SystemExit(1)

print("ok")
PY
)
    if [ $? -ne 0 ]; then
        echo "FAIL"
        echo "$check_out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_c128_item_catalog_guard_check() {
    echo -n "  c128_item_catalog_guard: "

    if [ ! -f "$REPO_ROOT/build/c128/moria128.prg" ] || [ ! -f "$REPO_ROOT/build/c128/main.vs" ]; then
        if ! "${COMMODORE_MAKE[@]}" KICKASS="$KICKASS" build128 >/dev/null 2>&1; then
            echo "FAIL (build128)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    fi

    local check_out
    if check_out=$(python3 -B "$REPO_ROOT/tools/check_item_catalog_ports.py" --selftest 2>&1 && python3 -B "$REPO_ROOT/tools/check_item_catalog_ports.py" --port c128 --if-built c64 2>&1); then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        echo "$check_out" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

build_boot_assets() {
    if [ "$BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "base"; then
        return
    fi

    local force_base_rebuild=0
    if ! c128_active_variant_is "base"; then
        force_base_rebuild=1
    fi

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "base" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/boot128.prg ../../../build/test/c128/boot128.chain.prg ../../../build/test/c128/bootsect128.prg ../../../build/test/c128/bootart128.prg ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128.d71 "${C128_DISK_PAYLOAD_FILES[@]}" ../../../build/test/c128/main.vs -- \
            main.s boot128.s bootart128.s bootsect128.s Makefile ../version.json ../../../build/.version.stamp ../artwork/moria8_C128loadingart_tile_native.png ../tools/png_to_ppm.py ../tools/make_version_include.py ../tools/version_info.py ../tools/ppm_to_c128_bootart.py ../common/*.s ../c64/*.s; then
        BOOT_ASSETS_BUILT=1
        return
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_build.log)"
    if [ "$force_base_rebuild" -eq 1 ]; then
        if ! "${COMMODORE_MAKE[@]}" -W c128/main.s -W c128/boot128.s KICKASS="$KICKASS" build128 disk128 >"$build_log" 2>&1 || grep -q "FAILED!" "$build_log"; then
            echo "FAIL (build128/disk128 failed)"
            tail -20 "$build_log" | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return 1
        fi
    elif ! "${COMMODORE_MAKE[@]}" KICKASS="$KICKASS" build128 disk128 >"$build_log" 2>&1 || grep -q "FAILED!" "$build_log"; then
        echo "FAIL (build128/disk128 failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_sync_build_out

    local diag_asm
    diag_asm=$(java -jar "$KICKASS" boot128.s -define BOOT_DIAG :OVL_OUT=../../../build/test/c128 -o ../../../build/test/c128/boot128.diag.prg 2>&1)
    if [ $? -ne 0 ]; then
        echo "FAIL (boot128 diag assembly error)"
        echo "$diag_asm" | grep -i error | head -3 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=1
    c128_set_active_variant "base"
    return 0
}

run_vic40_blanked_boot_smoke() {
    local name="vic40_blanked_boot_smoke"
    echo -n "  $name: "

    local build_log
    build_log="$(test128_tmp_file "test128_${name}_build.log")"
    local c1541_bin="${C1541:-c1541}"
    local probe_main="../../../build/test/c128/moria128.vic40probe.prg"
    local probe_d64="../../../build/test/c128/moria128_vic40probe.d64"

    BOOT_ASSETS_BUILT=0
    c128_set_active_variant "force_base"
    build_boot_assets || return

    # The probe's payloads replace the base ones in the shared output.
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main_vic40probe.s -showmem -vicesymbols -libdir ../c64 \
            -define C128 :OVL_OUT=../../../build/test/c128 \
            -o "$probe_main" >"$build_log" 2>&1; then
        echo "FAIL (vic40 probe main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$probe_d64" \
            -attach "$probe_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$probe_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >"$(test128_tmp_file "test128_${name}_c1541.log")" 2>&1; then
        echo "FAIL (vic40 probe d64 creation failed)"
        tail -20 "$(test128_tmp_file "test128_${name}_c1541.log")" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local probe_vs="../../../build/test/c128/main_vic40probe.vs"
    local pass_addr fail_addr
    pass_addr=$(awk '/\.c128_vic40_boot_probe_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$probe_vs")
    fail_addr=$(awk '/\.c128_vic40_boot_probe_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$probe_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing vic40 probe symbols in ../../../build/test/c128/main_vic40probe.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_vic40probe.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "break \$${fail_addr}"
        echo "until \$${pass_addr}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 180000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if boot_log_has_stop_at "$log_file" "$fail_addr"; then
        echo "FAIL (vic40 boot probe reported invalid display state)"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "$pass_addr"; then
        boot_log_report_failure "did not reach vic40 boot probe pass" "$log_file" "c128_vic40_boot_probe_pass" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

build_real_boot_diag_assets() {
    if [ "$REAL_BOOT_DIAG_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "real_boot_diag"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "real_boot_diag" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.realdiag.prg ../../../build/test/c128/moria128_realdiag.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        REAL_BOOT_DIAG_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_real_boot_diag_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local diag_main="../../../build/test/c128/moria128.realdiag.prg"
    local diag_d64="../../../build/test/c128/moria128_realdiag.d64"

    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_REAL_BOOT_DIAG -define C128_TEST_FORCE_DUNGEON_MELEE \
            -o "$diag_main" >"$build_log" 2>&1; then
        echo "FAIL (real-boot diag main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if grep -q "ERROR IN ASSERTION" "$build_log"; then
        echo "FAIL (diag main assembly has assertion failures)"
        grep "ERROR IN ASSERTION" "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$diag_d64" \
            -attach "$diag_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$diag_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (real-boot diag disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    REAL_BOOT_DIAG_ASSETS_BUILT=1
    c128_set_active_variant "real_boot_diag"
    return 0
}

build_overlay_transition_diag_assets() {
    if [ "$OVERLAY_TRANSITION_DIAG_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "overlay_transition_diag"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "overlay_transition_diag" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.overlaydiag.prg ../../../build/test/c128/moria128_overlaydiag.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        OVERLAY_TRANSITION_DIAG_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_overlay_transition_diag_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local diag_main="../../../build/test/c128/moria128.overlaydiag.prg"
    local diag_d64="../../../build/test/c128/moria128_overlaydiag.d64"

    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_OVERLAY_TRANSITION_DIAG \
            -o "$diag_main" >"$build_log" 2>&1; then
        echo "FAIL (overlay-transition diag main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if grep -q "ERROR IN ASSERTION" "$build_log"; then
        echo "FAIL (diag main assembly has assertion failures)"
        grep "ERROR IN ASSERTION" "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$diag_d64" \
            -attach "$diag_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$diag_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (overlay-transition diag disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    OVERLAY_TRANSITION_DIAG_ASSETS_BUILT=1
    c128_set_active_variant "overlay_transition_diag"
    return 0
}

build_title_art_boot_assets() {
    if [ "$TITLE_ART_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "title_art"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "title_art" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.titleart.prg ../../../build/test/c128/moria128_titleart.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}" ../common/*.s ../c64/*.s; then
        TITLE_ART_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_title_art_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local title_main="../../../build/test/c128/moria128.titleart.prg"
    local title_d64="../../../build/test/c128/moria128_titleart.d64"

    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_TITLE_ART_CONTENT \
            -o "$title_main" >"$build_log" 2>&1; then
        echo "FAIL (title-art main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$title_d64" \
            -attach "$title_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$title_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (title-art disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    TITLE_ART_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "title_art"
    return 0
}

build_title_load_missing_save_assets() {
    if [ "$TITLE_LOAD_MISSING_SAVE_ASSETS_BUILT" -eq 1 ] && [ -f ../../../build/test/c128/moria128_missing_save.d64 ]; then
        return 0
    fi

    build_boot_assets || return 1

    local build_log
    build_log="$(test128_tmp_file test128_title_missing_save_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local missing_save_d64="../../../build/test/c128/moria128_missing_save.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local dir_type_offset=$(((357 + 1) * 256 + 2))

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker blob generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! "$c1541_bin" -format "moria128,m8" d64 "$missing_save_d64" \
            -attach "$missing_save_d64" \
            -write "$marker_blob" "moria8.id" >"$build_log" 2>&1; then
        echo "FAIL (missing-save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$missing_save_d64" bs=1 seek="$dir_type_offset" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (missing-save disk directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    local dir_list
    if ! dir_list=$("$c1541_bin" -attach "$missing_save_d64" -list 2>&1); then
        echo "FAIL (missing-save disk listing failed)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ'; then
        echo "FAIL (missing-save disk marker is not seq)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if echo "$dir_list" | grep -qi '"THE.GAME"'; then
        echo "FAIL (missing-save disk unexpectedly contains THE.GAME)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    TITLE_LOAD_MISSING_SAVE_ASSETS_BUILT=1
    return 0
}

build_title_load_mounted_save_assets() {
    if [ "$TITLE_LOAD_MOUNTED_SAVE_ASSETS_BUILT" -eq 1 ] && [ -f ../../../build/test/c128/moria128_mounted_save.d64 ]; then
        return 0
    fi

    build_boot_assets || return 1

    local build_log
    build_log="$(test128_tmp_file test128_title_mounted_save_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local mounted_save_d64="../../../build/test/c128/moria128_mounted_save.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local save_blob="../../../build/test/c128/THE.GAME"
    local dir_type_offset0=$(((357 + 1) * 256 + 2))
    local dir_type_offset1=$((dir_type_offset0 + 32))

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker blob generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (mounted-save save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! "$c1541_bin" -format "moria128,m8" d64 "$mounted_save_d64" \
            -attach "$mounted_save_d64" \
            -write "$marker_blob" "moria8.id" \
            -write "$save_blob" "the.game" >"$build_log" 2>&1; then
        echo "FAIL (mounted-save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$mounted_save_d64" bs=1 seek="$dir_type_offset0" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (mounted-save marker directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$mounted_save_d64" bs=1 seek="$dir_type_offset1" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (mounted-save savefile directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    local dir_list
    if ! dir_list=$("$c1541_bin" -attach "$mounted_save_d64" -list 2>&1); then
        echo "FAIL (mounted-save disk listing failed)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ'; then
        echo "FAIL (mounted-save disk marker is not seq)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
        echo "FAIL (mounted-save disk THE.GAME is not seq)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    TITLE_LOAD_MOUNTED_SAVE_ASSETS_BUILT=1
    return 0
}

build_save_write_product_assets() {
    if [ "$SAVE_WRITE_PRODUCT_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "save_write_product"; then
        return 0
    fi

    build_boot_assets || return 1

    local build_log
    build_log="$(test128_tmp_file test128_save_write_product_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local save_write_d64="../../../build/test/c128/moria128_savewrite_product.d64"
    local save_d64="../../../build/test/c128/moria128_savewrite_product_save.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local save_blob="../../../build/test/c128/THE.GAME"
    local dir_type_offset0=$(((357 + 1) * 256 + 2))
    local dir_type_offset1=$((dir_type_offset0 + 32))

    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SAVE_WRITE_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (save-write product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$save_write_d64" \
            -attach "$save_write_d64" \
            -write ../../../build/test/c128/boot128.prg "boot128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (save-write product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (save-write marker blob generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (save-write save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    # Lower case, as the game names them: c1541 stores "MORIA8.ID" as shifted
    # PETSCII, a name the game never opens.
    if ! "$c1541_bin" -format "moria128,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id" \
            -write "$save_blob" "the.game" >"$build_log" 2>&1; then
        echo "FAIL (save-write save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset0" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (save-write marker directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset1" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (save-write savefile directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SAVE_WRITE_PRODUCT_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "save_write_product"
    return 0
}

build_save_media_fail_product_assets() {
    if [ "$SAVE_WRITE_PRODUCT_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "save_media_fail_product"; then
        return 0
    fi

    build_boot_assets || return 1

    local build_log
    build_log="$(test128_tmp_file test128_save_media_fail_product_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local fail_d64="../../../build/test/c128/moria128_savemediafail_product.d64"
    local save_d64="../../../build/test/c128/moria128_savemediafail_product_save.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local save_blob="../../../build/test/c128/THE.GAME"
    local dir_type_offset0=$(((357 + 1) * 256 + 2))
    local dir_type_offset1=$((dir_type_offset0 + 32))

    if ! java -jar "$KICKASS" main_save_media_fail.s -showmem -vicesymbols -libdir ../c64 \
            -define C128 :OVL_OUT=../../../build/test/c128 \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (save-media-fail product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$fail_d64" \
            -attach "$fail_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (save-media-fail product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (save-media-fail marker blob generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (save-media-fail save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! "$c1541_bin" -format "moria128,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >"$build_log" 2>&1; then
        echo "FAIL (save-media-fail save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset0" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (save-media-fail marker directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset1" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (save-media-fail savefile directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SAVE_WRITE_PRODUCT_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "save_media_fail_product"
    return 0
}

build_overlay_partial_failure_boot_assets() {
    if [ "$OVERLAY_PARTIAL_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "overlay_partial_failure"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "overlay_partial_failure" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.skipovl2.prg ../../../build/test/c128/moria128_skipovl2.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        OVERLAY_PARTIAL_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_overlay_partial_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local partial_main="../../../build/test/c128/moria128.skipovl2.prg"
    local partial_d64="../../../build/test/c128/moria128_skipovl2.d64"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_CACHE_TEST_SKIP_OVERLAY -o "$partial_main" >"$build_log" 2>&1; then
        echo "FAIL (overlay-partial main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$partial_d64" \
            -attach "$partial_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$partial_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (overlay-partial disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    OVERLAY_PARTIAL_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "overlay_partial_failure"
    return 0
}

build_death_overlay_boot_assets() {
    if [ "$DEATH_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "death_overlay"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "death_overlay" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.death.prg ../../../build/test/c128/moria128_death.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        DEATH_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_death_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local death_main="../../../build/test/c128/moria128.death.prg"
    local death_d64="../../../build/test/c128/moria128_death.d64"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_FORCE_DEATH -o "$death_main" >"$build_log" 2>&1; then
        echo "FAIL (death-overlay main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$death_d64" \
            -attach "$death_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$death_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (death-overlay disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    DEATH_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "death_overlay"
    return 0
}

build_overlay_state_boot_assets() {
    if [ "$OVERLAY_STATE_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "overlay_state"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "overlay_state" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.overlaystate.prg ../../../build/test/c128/moria128_overlaystate.d64 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        OVERLAY_STATE_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_overlay_state_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local state_main="../../../build/test/c128/moria128.overlaystate.prg"
    local state_d64="../../../build/test/c128/moria128_overlaystate.d64"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_OVERLAY_STATE_CORRUPT -o "$state_main" >"$build_log" 2>&1; then
        echo "FAIL (overlay-state main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$state_d64" \
            -attach "$state_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write "$state_main" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (overlay-state disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    OVERLAY_STATE_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "overlay_state"
    return 0
}

c128_patch_scripted_boot_d71() {
    # Scripted variants can shift the Default layout versus the base build, so
    # EVERY overlay payload must be refreshed under its real 128.* disk name:
    # a stale overlay JSRs into shifted Default code and JAMs. (The
    # pre-2026-08-20 version patched ovl.* names that never existed on the
    # d71, leaving stale base 128.* overlays in place.)
    local target_d71="$1"
    local build_log="$2"
    local c1541_bin="${C1541:-c1541}"

    rm -f "$target_d71"
    if ! cp ../../../build/test/c128/moria128.d71 "$target_d71"; then
        return 1
    fi
    "$c1541_bin" -attach "$target_d71" \
        -delete "moria128" \
        -delete "128.start" \
        -delete "128.town" \
        -delete "128.death" \
        -delete "128.modal" \
        -delete "128.gen" \
        -delete "128.help" \
        -delete "128.ui" \
        -delete "128.items" \
        -delete "128.disarm" \
        -delete "128.chest" \
        -delete "128.home" \
        -delete "128.storage" \
        -delete "128.runtime" \
        -delete "128.input" \
        -delete "128.proj" \
        -delete "128.fdisk" \
        -delete "128.huff" \
        -delete "128.hvec" \
        -delete "128.persist" \
        -delete "128.play" \
        -delete "128.bank" \
        -write ../../../build/test/c128/moria128.prg "moria128" \
        -write ../../../build/test/c128/ovl.start "128.start" \
        -write ../../../build/test/c128/ovl.town "128.town" \
        -write ../../../build/test/c128/ovl.death "128.death" \
        -write ../../../build/test/c128/ovl.modal "128.modal" \
        -write ../../../build/test/c128/ovl.gen "128.gen" \
        -write ../../../build/test/c128/ovl.help "128.help" \
        -write ../../../build/test/c128/ovl.ui "128.ui" \
        -write ../../../build/test/c128/ovl.items "128.items" \
        -write ../../../build/test/c128/ovl.disarm "128.disarm" \
        -write ../../../build/test/c128/ovl.chest "128.chest" \
        -write ../../../build/test/c128/ovl.home "128.home" \
        -write ../../../build/test/c128/ovl.storage "128.storage" \
        -write ../../../build/test/c128/128.runtime.prg "128.runtime" \
        -write ../../../build/test/c128/128.input.prg "128.input" \
        -write ../../../build/test/c128/128.proj.prg "128.proj" \
        -write ../../../build/test/c128/128.fdisk.prg "128.fdisk" \
        -write ../../../build/test/c128/128.huff.prg "128.huff" \
        -write ../../../build/test/c128/128.hvec.prg "128.hvec" \
        -write ../../../build/test/c128/128.persist.prg "128.persist" \
        -write ../../../build/test/c128/128.play.prg "128.play" \
        -write ../../../build/test/c128/128.bank.prg "128.bank" >>"$build_log" 2>&1
}

build_scripted_input_boot_assets() {
    if [ "$SCRIPTED_INPUT_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_input"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_input" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedinput.d71 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_INPUT_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_input_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedinput.d71"

    # Compile to the standard ../../../build/test/c128/moria128.prg target so KickAssembler also
    # refreshes the companion ../../../build/test/c128/ovl.* overlay PRGs for this special build.
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 -define C128 -define C128_TEST_SCRIPTED_INPUT -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-input main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-input D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    # Force later builders back through build_boot_assets so subsequent smokes
    # do not accidentally reuse the scripted-input overlays.
    BOOT_ASSETS_BUILT=0
    SCRIPTED_INPUT_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_input"
    return 0
}

build_scripted_spell_boot_assets() {
    if [ "$SCRIPTED_SPELL_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_spell"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_spell" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedspell.d71 ../../../build/test/c128/main.vs ../../../build/test/c128/c128_spell_seed.mon -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_SPELL_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_spell_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedspell.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_SPELL -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-spell main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-spell D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_SPELL_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_spell"
    return 0
}

build_scripted_spell_cancel_boot_assets() {
    if [ "$SCRIPTED_SPELL_CANCEL_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_spell_cancel"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_spell_cancel" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedspellcancel.d71 ../../../build/test/c128/main.vs ../../../build/test/c128/c128_spell_seed.mon -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_SPELL_CANCEL_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_spell_cancel_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedspellcancel.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_SPELL_CANCEL -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-spell-cancel main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-spell-cancel D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_SPELL_CANCEL_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_spell_cancel"
    return 0
}

build_scripted_book_overlay_boot_assets() {
    if [ "$SCRIPTED_BOOK_OVERLAY_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_book_overlay"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_book_overlay" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedbookoverlay.d71 ../../../build/test/c128/main.vs ../../../build/test/c128/c128_spell_seed.mon -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_BOOK_OVERLAY_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_book_overlay_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedbookoverlay.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_BOOK_OVERLAY -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-book-overlay main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-book-overlay D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_BOOK_OVERLAY_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_book_overlay"
    return 0
}

build_scripted_spell_list_overlay_boot_assets() {
    if [ "$SCRIPTED_SPELL_LIST_OVERLAY_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_spell_list_overlay"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_spell_list_overlay" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedspelllistoverlay.d71 ../../../build/test/c128/main.vs ../../../build/test/c128/c128_spell_seed.mon -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_SPELL_LIST_OVERLAY_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_spell_list_overlay_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedspelllistoverlay.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_SPELL_LIST_OVERLAY -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-spell-list-overlay main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-spell-list-overlay D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_SPELL_LIST_OVERLAY_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_spell_list_overlay"
    return 0
}

build_scripted_prayer_boot_assets() {
    if [ "$SCRIPTED_PRAYER_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_prayer"; then
        return
    fi

    build_boot_assets || return 1

    c128_disk_payload_files "../../../build/test/c128"
    if c128_active_variant_is "scripted_prayer" && ! c128_outputs_need_refresh \
            ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedprayer.d71 ../../../build/test/c128/main.vs -- \
            main.s ../../../build/test/c128/boot128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        SCRIPTED_PRAYER_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_prayer_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedprayer.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_PRAYER -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-prayer main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-prayer D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_PRAYER_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_prayer"
    return 0
}

build_load_resume_boot_assets() {
    # Base first, even when the disk is built: a variant built since then left
    # its main.vs (the key-feed addresses) and payloads in the shared output.
    build_boot_assets || return 1
    if [ "$LOAD_RESUME_BOOT_ASSETS_BUILT" -eq 1 ]; then
        return
    fi

    c128_disk_payload_files "../../../build/test/c128"
    if ! c128_outputs_need_refresh \
            ../../../build/test/c128/THE.GAME ../../../build/test/c128/moria128_loadresume.d64 ../../../build/test/c128/moria128_loadresume_save.d64 -- \
            tests/make_load_resume_save.py ../../../build/test/c128/boot128.prg ../../../build/test/c128/moria128.prg "${C128_DISK_PAYLOAD_FILES[@]}"; then
        LOAD_RESUME_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_load_resume_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local loadresume_d64="../../../build/test/c128/moria128_loadresume.d64"
    local save_blob="../../../build/test/c128/THE.GAME"

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (load-resume save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$loadresume_d64" \
            -attach "$loadresume_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (load-resume disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    # The save goes on its own disk in drive 9: the product refuses the program
    # disk as a save disk ("Program disk cannot hold saves.").
    # C128 save disks carry the MORIA8.ID marker (SEQ "M8SAVE"; c1541 needs the
    # names in lowercase to store the game's unshifted PETSCII); a bare save
    # file is offered for initialization instead.
    local loadresume_save_d64="../../../build/test/c128/moria128_loadresume_save.d64"
    local loadresume_marker="../../../build/test/c128/MORIA8.ID.loadresume"
    printf 'M8SAVE' > "$loadresume_marker"
    if ! "$c1541_bin" -format "moria128 save,m8" d64 "$loadresume_save_d64" \
            -attach "$loadresume_save_d64" \
            -write "$loadresume_marker" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (load-resume save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    local dir_list
    if ! dir_list=$("$c1541_bin" -attach "$loadresume_save_d64" -list 2>&1); then
        echo "FAIL (load-resume disk listing failed)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
        echo "FAIL (save-seed disk missing THE.GAME)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    LOAD_RESUME_BOOT_ASSETS_BUILT=1
    return 0
}

c128_run_with_unit_timeout() {
    local log_file="$1"
    local exit_png="$2"
    shift 2

    UNIT_TIMED_OUT=0
    UNIT_RETRIED=0
    local attempt=0
    local rc=0
    while :; do
        [ -n "$log_file" ] && : > "$log_file"
        [ -n "$exit_png" ] && rm -f "$exit_png"
        rc=0
        timeout --kill-after=5 "$TEST_UNIT_TIMEOUT" "$@" || rc=$?
        if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
            if [ "$attempt" -lt "$TEST_UNIT_TIMEOUT_RETRIES" ]; then
                attempt=$((attempt + 1))
                UNIT_RETRIED=1
                continue
            fi
            UNIT_TIMED_OUT=1
            return "$rc"
        fi
        return "$rc"
    done
}

export -f normalize_monitor_addr
export -f c128_target_is_stale
export -f test128_tmp_file
export -f test128_now_ms
export -f c128_run_with_unit_timeout
export KICKASS VICE VICE_CONFIG TEST128_TMP_DIR TEST_JOBS TEST_JOBS_RESOLVED TEST_TIMINGS TEST128_TIMINGS_FILE TEST_UNIT_TIMEOUT TEST_SOAK_TIMEOUT TEST_UNIT_TIMEOUT_RETRIES

# c128_overlay_break <addr> <overlay id>: a breakpoint on an overlay address that
# stops only while that overlay is loaded. Every overlay shares $E000-$EFFF, so
# a bare breakpoint also stopped in other overlays' code at that address
# (store_enter is map_bulk_fill_all's address in the generation overlay).
c128_overlay_break() {
    local current
    current=$(awk '/\.current_overlay$/ { split($2,a,":"); print toupper(a[2]); exit }' ../../../build/test/c128/main.vs)
    # Callers write monitor scripts; a missing symbol would leave one silently
    # truncated, so stop the run here.
    [ -n "$current" ] || { echo "c128_overlay_break: no .current_overlay in main.vs" >&2; exit 1; }
    printf 'break $%s if @cpu:$%s == $%02X\n' "$1" "$current" "$2"
}

# c128_key_feed_cmds <keys>: monitor commands that type <keys> into the game.
# C128 input scans the keyboard matrix itself (input128.s), so VICE's -keybuf,
# which fills the KERNAL buffer, never reaches it. Stop at either key-wait
# loop's BEQ back to the poll and return the key through the strict loop's
# exit, whose tail matches the fast loop's (the playtest's key_feed "return").
# Ends with "del": the caller's own breakpoints follow.
c128_key_feed_cmds() {
    local keys="$1" vs="../../../build/test/c128/main.vs" strict fast exit_pc i
    strict=$(awk '/\.input_key_wait_strict$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs")
    fast=$(awk '/\.input_key_wait_fast$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs")
    if [ -z "$strict" ] || [ -z "$fast" ]; then
        echo "c128_key_feed_cmds: no .input_key_wait_strict/.input_key_wait_fast in $vs" >&2
        exit 1                  # as c128_overlay_break: never a truncated script
    fi
    exit_pc=$(printf '%04X' $((16#$strict + 2)))
    echo "break \$${strict}"
    echo "break \$${fast}"
    for ((i = 0; i < ${#keys}; i++)); do
        echo "g"
        printf 'r a=%02x\n' "'${keys:i:1}"
        echo "r pc=${exit_pc}"
    done
    echo "del"
}

run_parallel_unit_tests() {
    local test_list=(
        "minimal128 tests/test_minimal128.s 20000000"
        "config128 tests/test_config128.s 20000000"
        "memory128 tests/test_memory128.s 20000000"
        "db128 tests/test_db128.s 20000000"
        "tier128 tests/test_tier128.s 20000000"
        "input128 tests/test_input128.s 20000000"
        "disk_swap128 tests/test_disk_swap128.s 20000000"
        "main_loop128 tests/test_main_loop128.s 500000000"
        "msg_prompt128 tests/test_msg_prompt128.s 120000000"
        "vdc_attr128 tests/test_vdc_attr128.s 20000000"
        "item_desc128 tests/test_item_desc128.s 80000000"
        "speed_equipment128 tests/test_speed_equipment128.s 20000000"
        "vdc_scroll_delta128 tests/test_vdc_scroll_delta128.s 30000000"
        "status_coherence128 tests/test_status_coherence128.s 20000000"
        "dungeon128 tests/test_dungeon128.s 50000000"
        "look_trampoline128 tests/test_look_trampoline128.s 20000000"
        "soak128 tests/test_soak128.s 2000000000"
        "monster128 tests/test_monster128.s 20000000"
        "detect_monsters128 tests/test_detect_monsters128.s 20000000"
        "detect_evil128 tests/test_detect_evil128.s 20000000"
        "cure_light_wounds128 tests/test_cure_light_wounds128.s 20000000"
        "cure_poison128 tests/test_cure_poison128.s 20000000"
        "cure_light_wounds_prayer128 tests/test_cure_light_wounds_prayer128.s 20000000"
        "bless_prayer128 tests/test_bless_prayer128.s 20000000"
        "remove_fear_prayer128 tests/test_remove_fear_prayer128.s 20000000"
        "call_light_prayer128 tests/test_call_light_prayer128.s 20000000"
        "find_traps_prayer128 tests/test_find_traps_prayer128.s 20000000"
        "detect_doors_stairs_prayer128 tests/test_detect_doors_stairs_prayer128.s 20000000"
        "slow_poison_prayer128 tests/test_slow_poison_prayer128.s 20000000"
        "blind_creature_prayer128 tests/test_blind_creature_prayer128.s 20000000"
        "portal_prayer128 tests/test_portal_prayer128.s 20000000"
        "cure_medium_wounds_prayer128 tests/test_cure_medium_wounds_prayer128.s 20000000"
        "cure_serious_wounds_prayer128 tests/test_cure_serious_wounds_prayer128.s 20000000"
        "sense_invisible_prayer128 tests/test_sense_invisible_prayer128.s 20000000"
        "protection_from_evil_prayer128 tests/test_protection_from_evil_prayer128.s 20000000"
        "earthquake_prayer128 tests/test_earthquake_prayer128.s 20000000"
        "sense_surroundings_prayer128 tests/test_sense_surroundings_prayer128.s 20000000"
        "cure_critical_wounds_prayer128 tests/test_cure_critical_wounds_prayer128.s 20000000"
        "turn_undead_prayer128 tests/test_turn_undead_prayer128.s 20000000"
        "prayer_prayer128 tests/test_prayer_prayer128.s 20000000"
        "dispel_undead_prayer128 tests/test_dispel_undead_prayer128.s 20000000"
        "dispel_evil_prayer128 tests/test_dispel_evil_prayer128.s 20000000"
        "glyph_of_warding_prayer128 tests/test_glyph_of_warding_prayer128.s 20000000"
        "holy_word_prayer128 tests/test_holy_word_prayer128.s 20000000"
        "heal_prayer128 tests/test_heal_prayer128.s 20000000"
        "chant_prayer128 tests/test_chant_prayer128.s 20000000"
        "sanctuary_prayer128 tests/test_sanctuary_prayer128.s 20000000"
        "neutralize_poison_prayer128 tests/test_neutralize_poison_prayer128.s 20000000"
        "create_food_prayer128 tests/test_create_food_prayer128.s 20000000"
        "remove_curse_prayer128 tests/test_remove_curse_prayer128.s 20000000"
        "resist_heat_cold_prayer128 tests/test_resist_heat_cold_prayer128.s 20000000"
        "orb_of_draining_prayer128 tests/test_orb_of_draining_prayer128.s 20000000"
        "find_hidden_traps_doors128 tests/test_find_hidden_traps_doors128.s 20000000"
        "stinking_cloud128 tests/test_stinking_cloud128.s 20000000"
        "frost_ball128 tests/test_frost_ball128.s 20000000"
        "teleport_other128 tests/test_teleport_other128.s 20000000"
        "haste_self128 tests/test_haste_self128.s 20000000"
        "fire_ball128 tests/test_fire_ball128.s 20000000"
        "word_of_destruction128 tests/test_word_of_destruction128.s 20000000"
        "genocide128 tests/test_genocide128.s 20000000"
        "confusion128 tests/test_confusion128.s 20000000"
        "lightning_bolt128 tests/test_lightning_bolt128.s 20000000"
        "frost_bolt128 tests/test_frost_bolt128.s 20000000"
        "turn_stone_to_mud128 tests/test_turn_stone_to_mud128.s 20000000"
        "create_food128 tests/test_create_food128.s 20000000"
        "recharge_item_i128 tests/test_recharge_item_i128.s 20000000"
        "recharge_item_ii128 tests/test_recharge_item_ii128.s 20000000"
        "trap_door_destruction128 tests/test_trap_door_destruction128.s 20000000"
        "sleep_i128 tests/test_sleep_i128.s 20000000"
        "sleep_ii128 tests/test_sleep_ii128.s 20000000"
        "sleep_iii128 tests/test_sleep_iii128.s 20000000"
        "fire_bolt128 tests/test_fire_bolt128.s 20000000"
        "slow_monster128 tests/test_slow_monster128.s 20000000"
        "polymorph_other128 tests/test_polymorph_other128.s 20000000"
        "identify128 tests/test_identify128.s 20000000"
        "teleport_self128 tests/test_teleport_self128.s 20000000"
        "remove_curse128 tests/test_remove_curse128.s 20000000"
        "phase_door128 tests/test_phase_door128.s 20000000"
    )
    local filtered_tests=()
    local test_entry
    for test_entry in "${test_list[@]}"; do
        local test_name="${test_entry%% *}"
        if suite_matches_filter "$test_name"; then
            filtered_tests+=("$test_entry")
        fi
    done

    if [ "${#filtered_tests[@]}" -eq 0 ]; then
        return
    fi

    if [ "$TEST_LIST" != "0" ]; then
        local listed_entry
        for listed_entry in "${filtered_tests[@]}"; do
            echo "  ${listed_entry%% *}"
            TOTAL=$((TOTAL + 1))
        done
        return
    fi

    local result_file
    result_file="$(test128_tmp_file test128_results_unit.txt)"
    : > "$result_file"
    
    mkdir -p "$C128_TEST_OUT"
    if [ "$TEST_FAIL_FAST" != "0" ]; then
        echo "  running unit tests serially (fail-fast)..."
        local test_entry
        for test_entry in "${filtered_tests[@]}"; do
            : > "$result_file"
            bash "$RUN_TESTS128_DIR/run_test_internal_worker.sh" "$result_file" ${test_entry}
            if [ ! -s "$result_file" ]; then
                echo "  ${test_entry%% *}: FAIL (worker produced no result)"
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
                return 1
            fi
            while IFS=$'\t' read -r status name duration_ms detail; do
                echo -n "  $name: "
                if [ "$status" = "PASS" ]; then
                    local retry_note=""
                    [ -n "${detail:-}" ] && retry_note=" $detail"
                    if [ "$TEST_TIMINGS" != "0" ]; then
                        echo "PASS (${duration_ms}ms)${retry_note}"
                    else
                        echo "PASS${retry_note}"
                    fi
                    PASS=$((PASS + 1))
                    record_suite_timing "$name" "$duration_ms"
                else
                    if [ "$TEST_TIMINGS" != "0" ] && [ -n "${duration_ms:-}" ]; then
                        echo "FAIL ($detail; ${duration_ms}ms)"
                    else
                        echo "FAIL ($detail)"
                    fi
                    FAIL=$((FAIL + 1))
                    if [ -n "${duration_ms:-}" ]; then
                        record_suite_timing "$name" "$duration_ms"
                    fi
                    TOTAL=$((TOTAL + 1))
                    return 1
                fi
                TOTAL=$((TOTAL + 1))
            done < "$result_file"
        done
        return 0
    fi

    echo "  running unit tests in parallel..."

    printf "%s\n" "${filtered_tests[@]}" | xargs -P "$TEST_JOBS_RESOLVED" -n 3 bash "$RUN_TESTS128_DIR/run_test_internal_worker.sh" "$result_file"
    
    while IFS=$'\t' read -r status name duration_ms detail; do
        
        echo -n "  $name: "
        if [ "$status" = "PASS" ]; then
            local retry_note=""
            [ -n "${detail:-}" ] && retry_note=" $detail"
            if [ "$TEST_TIMINGS" != "0" ]; then
                echo "PASS (${duration_ms}ms)${retry_note}"
            else
                echo "PASS${retry_note}"
            fi
            PASS=$((PASS + 1))
            record_suite_timing "$name" "$duration_ms"
            record_suite_result "$status" "$name" "$duration_ms" "${detail:-}"
        else
            if [ "$TEST_TIMINGS" != "0" ] && [ -n "${duration_ms:-}" ]; then
                echo "FAIL ($detail; ${duration_ms}ms)"
            else
                echo "FAIL ($detail)"
            fi
            FAIL=$((FAIL + 1))
            if [ -n "${duration_ms:-}" ]; then
                record_suite_timing "$name" "$duration_ms"
            fi
            record_suite_result "$status" "$name" "$duration_ms" "$detail"
        fi
        TOTAL=$((TOTAL + 1))
    done < "$result_file"

    # A worker that died before writing its row must not vanish from the tally.
    local entry tname
    for entry in "${filtered_tests[@]}"; do
        tname="${entry%% *}"
        if ! cut -f2 "$result_file" | grep -qxF "$tname"; then
            echo "  $tname: FAIL (worker produced no result)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            record_suite_result "FAIL" "$tname" "" "worker produced no result"
        fi
    done
}

run_test() {
    local name="$1"
    local src="$2"
    local cycles="${3:-20000000}"
    local failed=0

    if ! suite_matches_filter "$name"; then
        return
    fi

    if [ "$TEST_LIST" != "0" ]; then
        echo "  $name"
        TOTAL=$((TOTAL + 1))
        return
    fi
    local start_ms
    start_ms="$(test128_now_ms)"

    echo -n "  $name: "

    local prg_file="${src%.s}.prg"
    local abs_prg
    abs_prg="$(cd "$(dirname "$prg_file")" && pwd)/$(basename "$prg_file")"
    local vs_file="${src%.s}.vs"

    if c128_target_is_stale "$prg_file" || c128_target_is_stale "$vs_file"; then
        local asm_output
        asm_output=$(java -jar "$KICKASS" "$src" -o "$prg_file" -libdir ../c64 "${KA_DEFINES[@]}" -vicesymbols 2>&1)
        if [ $? -ne 0 ]; then
            echo "FAIL (assembly error)"
            echo "$asm_output" | grep -i error | head -3
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            local duration_ms="$(( $(test128_now_ms) - start_ms ))"
            record_suite_timing "$name" "$duration_ms"
            record_suite_result "FAIL" "$name" "$duration_ms" "assembly error"
            failed=1
            if [ "$TEST_FAIL_FAST" != "0" ]; then
                return 1
            fi
            return
        fi
    fi

    if [ ! -f "$vs_file" ]; then
        echo "FAIL (missing .vs symbol file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        local duration_ms="$(( $(test128_now_ms) - start_ms ))"
        record_suite_timing "$name" "$duration_ms"
        record_suite_result "FAIL" "$name" "$duration_ms" "missing .vs symbol file"
        failed=1
        if [ "$TEST_FAIL_FAST" != "0" ]; then
            return 1
        fi
        return
    fi

    local start_addr pass_addr
    start_addr=$(awk '/\.test_start$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs_file")
    pass_addr=$(awk '/\.test_pass$/  { split($2,a,":"); print toupper(a[2]); exit }' "$vs_file")

    if [ -z "${start_addr:-}" ] || [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing test_start/test_pass labels in .vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        local duration_ms="$(( $(test128_now_ms) - start_ms ))"
        record_suite_timing "$name" "$duration_ms"
        record_suite_result "FAIL" "$name" "$duration_ms" "missing test_start/test_pass labels in .vs"
        failed=1
        if [ "$TEST_FAIL_FAST" != "0" ]; then
            return 1
        fi
        return
    fi

    start_addr=$(normalize_monitor_addr "$start_addr")
    pass_addr=$(normalize_monitor_addr "$pass_addr")

    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "load \"${abs_prg}\" 0"
        echo "r pc=${start_addr}"
        echo "until \$${pass_addr}"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    # -initbreak ready: the C128 powers up on its Z80, and monitor commands
    # run before the 8502 takes over set the Z80's PC, so the test never runs.
    # Every C128 launch whose monitor commands set the PC passes it.
    c128_run_with_unit_timeout "$log_file" "$(c128_exit_png)" \
        "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -initbreak ready \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles "$cycles" +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1

    local duration_ms
    duration_ms="$(( $(test128_now_ms) - start_ms ))"
    if [ "$UNIT_TIMED_OUT" -ne 0 ]; then
        if [ "$TEST_TIMINGS" != "0" ]; then
            echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s; ${duration_ms}ms)"
        else
            echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s)"
        fi
        FAIL=$((FAIL + 1))
        failed=1
        record_suite_result "FAIL" "$name" "$duration_ms" "timeout after ${TEST_UNIT_TIMEOUT}s"
    elif boot_log_has_stop_at "$log_file" "${pass_addr}"; then
        local retry_note=""
        [ "$UNIT_RETRIED" -ne 0 ] && retry_note=" [retry]"
        if [ "$TEST_TIMINGS" != "0" ]; then
            echo "PASS (${duration_ms}ms)${retry_note}"
        else
            echo "PASS${retry_note}"
        fi
        PASS=$((PASS + 1))
        record_suite_result "PASS" "$name" "$duration_ms" "${retry_note# }"
    else
        if [ "$TEST_TIMINGS" != "0" ]; then
            echo "FAIL (${duration_ms}ms)"
        else
            echo "FAIL"
        fi
        tail -3 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        failed=1
        record_suite_result "FAIL" "$name" "$duration_ms" "execution failed"
    fi

    record_suite_timing "$name" "$duration_ms"
    TOTAL=$((TOTAL + 1))
    if [ "$TEST_FAIL_FAST" != "0" ] && [ "$failed" -ne 0 ]; then
        return 1
    fi
}

boot_log_last_pc() {
    local log_file="$1"
    python3 - "$log_file" <<'PY'
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text(errors="ignore").splitlines()
last = ""
for line in text:
    m = re.search(r'C:\$([0-9A-Fa-f]{4})', line)
    if m:
        last = m.group(1).upper()
print(last)
PY
}

boot_log_report_failure() {
    local reason="$1"
    local log_file="$2"
    local target_name="$3"
    local target_addr="$4"
    local vice_rc="${5:-0}"

    local reached="no"
    local jam="no"
    local timeout="no"
    local last_pc=""

    if boot_log_has_stop_at "$log_file" "${target_addr}"; then
        reached="yes"
    fi
    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        jam="yes"
    fi
    if [ "$vice_rc" -ne 0 ] && [ "$reached" = "no" ] && [ "$jam" = "no" ]; then
        timeout="yes"
    fi
    last_pc=$(boot_log_last_pc "$log_file")

    echo "FAIL (${reason})"
    if [ -n "${last_pc:-}" ]; then
        echo "    last_pc: \$${last_pc}"
    fi
    echo "    target: ${target_name}=\$${target_addr} reached=${reached} jam=${jam} timeout=${timeout} vice_rc=${vice_rc}"
    tail -10 "$log_file" | sed 's/^/    /'
}

boot_log_report_crash_context() {
    local log_file="$1"
    echo "    crash context:"
    python3 - "$log_file" <<'PY'
from pathlib import Path
import sys

lines = Path(sys.argv[1]).read_text(errors="ignore").splitlines()
start = 0
for i, line in enumerate(lines):
    if line.startswith("(C:$") or line.startswith(".C:") or line.startswith(">C:") or line.startswith("  ADDR "):
        start = i
        break
for line in lines[start:]:
    if line.startswith("(C:$") or line.startswith(".C:") or line.startswith(">C:") or line.startswith("  ADDR "):
        print("    " + line)
PY
}

boot_log_has_crash() {
    local log_file="$1"
    grep -qi "JAM\\|Invalid opcode" "$log_file"
}

boot_stop_vice_process() {
    local vice_pid="$1"
    if kill -0 "$vice_pid" 2>/dev/null; then
        kill "$vice_pid" 2>/dev/null || true
        wait "$vice_pid" 2>/dev/null || true
    fi
}

boot_wait_for_until_or_crash() {
    local vice_pid="$1"
    local target_addr="$2"
    local log_file="$3"
    local deadline=$((SECONDS + 25))

    while :; do
        if boot_log_has_stop_at "$log_file" "${target_addr}"; then
            boot_stop_vice_process "$vice_pid"
            return 0
        fi
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_stop_vice_process "$vice_pid"
            return 1
        fi
        if ! kill -0 "$vice_pid" 2>/dev/null; then
            wait "$vice_pid" 2>/dev/null || true
            break
        fi
        if [ "$SECONDS" -ge "$deadline" ]; then
            boot_stop_vice_process "$vice_pid"
            return 1
        fi
        sleep 0.1
    done

    boot_log_has_stop_at "$log_file" "${target_addr}"
}

boot_log_has_stop_at() {
    local log_file="$1"
    local addr
    addr=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')
    python3 - "$log_file" "$addr" <<'PY'
from pathlib import Path
import re
import sys

# Only "#N (Stop on exec ADDR)": the CPU stopped there. "UNTIL: N C:$ADDR" and
# "BREAK: ..." are VICE echoing the command as it sets the breakpoint, and
# matched whether or not the address was ever reached. The worker,
# harness128.py and the save-media-fail check use the same rule.
text = Path(sys.argv[1]).read_text(errors="ignore")
addr = sys.argv[2].upper()
pattern = r"^#\d+ \(STOP ON\s+EXEC\s+" + re.escape(addr) + r"\)"
sys.exit(0 if re.search(pattern, text.upper(), re.M) else 1)
PY
}

boot_diag_dump_cmds() {
    cat <<'DUMP_CMDS'
r
bt
m 3400 340b
m 0314 0315
m fffa ffff
m 0c00 0c10
DUMP_CMDS
    # $1 = c128_stack_guard_stage address: dump expected/actual/stage/
    # fail_code/substage so single-trap failures stay attributable.
    if [ -n "${1:-}" ]; then
        printf 'm %04x %04x\n' $(( 16#$1 - 2 )) $(( 16#$1 + 8 ))
    fi
}

run_boot_d64_smoke() {
    local name="boot_d64_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local c1541_bin="${C1541:-c1541}"
    local scripted_d64="../../../build/test/c128/moria128_detectmonsters.d64"
    local build_log
    build_log="$(test128_tmp_file "test128_${name}_disk.log")"
    : > "$build_log"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$scripted_d64" \
            -attach "$scripted_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (disk build error)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local main_vs="../../../build/test/c128/main.vs"
    local entry_main
    entry_main=$(awk '/\.entry_main$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${entry_main:-}" ]; then
        echo "FAIL (missing entry_main in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "break \$${entry_main}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 120000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_stop_at "$log_file" "${entry_main}"; then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        boot_log_report_failure "did not reach entry_main" "$log_file" "entry_main" "$entry_main" "$vice_rc"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_newgame_smoke() {
    local name="boot_title_newgame_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local loop_top
    loop_top=$(awk '/\.c128_town_move_diag_loop_top$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${loop_top:-}" ]; then
        echo "FAIL (missing c128_town_move_diag_loop_top in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        # boot128's page copier bounces through $0c00, so KERNAL_NESTING_DEPTH
        # ($0c02) reaches entry_main as Bank 1 $fe02: power-on RAM, which VICE
        # seeds randomly. Non-zero, it crashed boot to the monitor (JSR $FF62
        # ran RAM) until entry_main cleared it. Plant one.
        echo "bank ram01"
        echo "> fe02 08"
        echo "bank cpu"
        c128_key_feed_cmds $'NA\rABOT\rA '
        echo "until \$${loop_top}"
        echo "g"
        boot_diag_dump_cmds
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "${loop_top}"; then
        boot_log_report_failure "did not reach first gameplay loop after character generation" "$log_file" "c128_town_move_diag_loop_top" "$loop_top" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_new_key_stability_smoke() {
    local name="new_key_stability_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local game_new_start
    game_new_start=$(awk '/\.game_new_start$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${game_new_start:-}" ]; then
        echo "FAIL (missing game_new_start in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'N'
        echo "until \$${game_new_start}"
        echo "g"
        boot_diag_dump_cmds
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 220000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop after New key)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "$game_new_start"; then
        boot_log_report_failure "did not reach game_new_start after New key" "$log_file" "game_new_start" "$game_new_start" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_title_art_smoke() {
    local name="title_art_smoke"
    echo -n "  $name: "

    build_title_art_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_art_pass title_art_fail
    title_art_pass=$(awk '/\.c128_test_title_art_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    title_art_fail=$(awk '/\.c128_test_title_art_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${title_art_pass:-}" ] || [ -z "${title_art_fail:-}" ]; then
        echo "FAIL (missing title art probe symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_titleart.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "break \$${title_art_fail}"
        echo "until \$${title_art_pass}"
        echo "g"
        boot_diag_dump_cmds
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 180000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if boot_log_has_stop_at "$log_file" "$title_art_fail"; then
        echo "FAIL (title art content probe failed)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "$title_art_pass"; then
        boot_log_report_failure "did not reach title art content pass probe" "$log_file" "c128_test_title_art_pass_sym" "$title_art_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_load_missing_savefile_smoke() {
    local name="boot_title_load_missing_savefile_smoke"
    echo -n "  $name: "

    build_title_load_missing_save_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_menu_ready
    title_menu_ready=$(awk '/\.title_menu_ready$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${title_menu_ready:-}" ]; then
        echo "FAIL (missing title_menu_ready in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_boot_d64 abs_save_d64 abs_main_vs
    abs_boot_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_missing_save.d64"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    abs_main_vs="$(cd ../../../build/test/c128 && pwd)/main.vs"

    if ! python3 -u tests/title_load_missing_save_smoke.py \
            --vice "$VICE" \
            --boot-d64 "$abs_boot_d64" \
            --save-d64 "$abs_save_d64" \
            --main-vs "$abs_main_vs" >"$log_file" 2>&1; then
        echo "FAIL"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_load_mounted_save_smoke() {
    local name="boot_title_load_mounted_save_smoke"
    echo -n "  $name: "

    build_title_load_mounted_save_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_menu_ready load_resume_game uds_show_insert_prompt disk_prompt_game
    title_menu_ready=$(awk '/\.title_menu_ready$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    load_resume_game=$(awk '/\.load_resume_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    uds_show_insert_prompt=$(awk '/\.uds_show_insert_prompt$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    disk_prompt_game=$(awk '/\.disk_prompt_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${title_menu_ready:-}" ] || [ -z "${load_resume_game:-}" ] || [ -z "${uds_show_insert_prompt:-}" ] || [ -z "${disk_prompt_game:-}" ]; then
        echo "FAIL (missing mounted-save smoke symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_boot_d64 abs_save_d64
    abs_boot_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_mounted_save.d64"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    if ! python3 -u tests/title_load_mounted_save_smoke.py \
            --vice "$VICE" \
            --boot-d64 "$abs_boot_d64" \
            --save-d64 "$abs_save_d64" \
            --main-vs "$(cd ../../../build/test/c128 && pwd)/main.vs" >"$log_file" 2>&1; then
        echo "FAIL"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_save_write_product_smoke() {
    local name="boot_title_save_write_product_smoke"
    echo -n "  $name: "

    build_save_write_product_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local pass_addr fail_addr diag_addr
    pass_addr=$(awk '/\.c128_test_after_save_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c128_test_unexpected_post_save_program_prompt$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    diag_addr=$(awk '/\.c128_test_post_save_prompt_diag$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ] || [ -z "${diag_addr:-}" ]; then
        echo "FAIL (missing save-write smoke symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_boot_d64 abs_save_d64
    abs_boot_d64="$(cd ../../../build/test/c128 && pwd)/moria128_savewrite_product.d64"
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_savewrite_product_save.d64"
    local mon_file log_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "until \$${pass_addr}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_boot_d64" \
        -drive9type 1541 -attach9rw -9 "$abs_save_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${pass_addr}"; then
        boot_log_report_failure "did not reach c128_test_after_save_game" "$log_file" \
            "c128_test_after_save_game" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during save-write product flow" "$log_file" \
            "c128_test_after_save_game" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local c1541_bin="${C1541:-c1541}"
    local dir_list
    if ! dir_list=$("$c1541_bin" -attach "$abs_save_d64" -list 2>&1); then
        echo "FAIL (save disk listing failed)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
        echo "FAIL (save file not present)"
        echo "$dir_list" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # The written save carries the 34-slot Save V2 inventory, written through
    # c128_save_stream_chunk, with the seeded secondary weapon
    # (save_product_seed_secondary).
    local save_seq check_log
    save_seq="$(test128_tmp_file "test128_${name}_the_game.seq")"
    check_log="$(test128_tmp_file "test128_${name}_check.log")"
    rm -f "$save_seq"
    if ! "$c1541_bin" -attach "$abs_save_d64" -read "the.game,s" "$save_seq" >"$check_log" 2>&1 \
            || ! python3 -B tests/check_save_secondary128.py "$save_seq" 0x23 >>"$check_log" 2>&1; then
        echo "FAIL (secondary weapon not in the written save)"
        tail -3 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Read side: the shipping build resumes that save from the title through
    # c128_load_stream_chunk (a misread inventory section misaligns every
    # later block and fails the load).
    build_boot_assets || return
    if ! python3 -u tests/title_load_mounted_save_smoke.py \
            --vice "$VICE" \
            --boot-d64 "$(cd ../../../build/test/c128 && pwd)/moria128.d71" \
            --save-d64 "$abs_save_d64" \
            --main-vs "$(cd ../../../build/test/c128 && pwd)/main.vs" >>"$check_log" 2>&1; then
        echo "FAIL (written save did not load back)"
        tail -10 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Legacy Save V2 ("MORIA01\x22", 17,164 B, 32 monsters) loads cleanly via
    # c128_load_stream_chunk, pads slots 32..47 with $FF, and upgrades to V3 on re-save.
    local v2_save_d64 v2_seq upgraded_seq upgraded_size v2_mon v2_log
    local strict_addr fast_addr modal_load_addr main_loop_addr modal_play_addr mon_table_addr
    v2_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_savewrite_product_save_v2.d64"
    v2_seq="$(test128_tmp_file "test128_${name}_v2_the_game.seq")"
    upgraded_seq="$(test128_tmp_file "test128_${name}_upgraded_the_game.seq")"
    v2_mon="$(test128_tmp_file "test128_${name}_v2.mon")"
    v2_log="$(test128_tmp_file "test128_${name}_v2.log")"
    cp -f "$abs_save_d64" "$v2_save_d64"
    rm -f "$v2_seq" "$upgraded_seq"
    : > "$v2_log"
    if ! python3 - "$save_seq" "$v2_seq" >>"$check_log" 2>&1 <<'PY'
import sys
from pathlib import Path

v3 = Path(sys.argv[1]).read_bytes()
mon_off = 2019
assert len(v3) == 17356, f"unexpected C128 V3 save length {len(v3)}"
v2_body = b"MORIA01\x22" + v3[8 : mon_off + 384] + v3[mon_off + 576 : -2]
assert len(v2_body) + 2 == 17164
ck = sum(v2_body) & 0xFFFF
Path(sys.argv[2]).write_bytes(v2_body + ck.to_bytes(2, "little"))
PY
    then
        echo "FAIL (could not synthesize V2 save fixture)"
        tail -10 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! "$c1541_bin" -attach "$v2_save_d64" -delete "the.game" -write "$v2_seq" "the.game,s" >>"$check_log" 2>&1; then
        echo "FAIL (failed writing V2 fixture to d64)"
        tail -10 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    local boot_main_vs
    boot_main_vs="$(cd ../../../build/test/c128 && pwd)/main.vs"
    strict_addr=$(awk '/\.input_key_wait_strict$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    fast_addr=$(awk '/\.input_key_wait_fast$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    modal_load_addr=$(awk '/\.c128_modal_load_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    main_loop_addr=$(awk '/\.main_loop$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    modal_play_addr=$(awk '/\.c128_modal_require_play$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    mon_table_addr=$(awk '/\.monster_table$/ { split($2,a,":"); print toupper(a[2]); exit }' "$boot_main_vs")
    if [ -z "$strict_addr" ] || [ -z "$fast_addr" ] || [ -z "$modal_load_addr" ] || [ -z "$main_loop_addr" ] || [ -z "$modal_play_addr" ] || [ -z "$mon_table_addr" ]; then
        echo "FAIL (missing V2 upgrade probe symbols in $boot_main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 - "$v2_mon" "$strict_addr" "$fast_addr" "$modal_load_addr" "$main_loop_addr" "$modal_play_addr" "$mon_table_addr" <<'PY'
import sys
from pathlib import Path

mon_path, strict_s, fast_s, modal_load_s, main_loop_s, modal_play_s, mon_tbl_s = sys.argv[1:8]
exit_pc = f"{int(strict_s, 16) + 2:04X}"
tail_start = int(mon_tbl_s, 16) + 384
tail_end = tail_start + 191

lines = []
def feed(keys):
    lines.append(f"break ${strict_s}")
    lines.append(f"break ${fast_s}")
    for kb in keys:
        lines.append("g")
        lines.append(f"r a={kb:02x}")
        lines.append(f"r pc={exit_pc}")
    lines.append("del")

feed((0x4C, 0x33, 0x20))  # 'L' -> Disk Setup '3' -> Insert Save Disk ' '
lines.append(f"until ${modal_load_s}")
lines.append(f"> ${tail_start + 2:04x} 77")
feed((0x31,))             # '1' -> Save Slot 1
lines.append(f"until ${main_loop_s}")
lines.append(f"m ${tail_start:04x} ${tail_end:04x}")
feed((0xD3, 0x31, 0x59, 0x20))  # Shift+S -> Slot '1' -> Overwrite 'Y' -> dismiss -more-
lines.append(f"until ${modal_play_s}")
lines.append("quit")
Path(mon_path).write_text("\n".join(lines) + "\n")
PY
    then
        echo "FAIL (could not build V2 monitor script)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random \
        -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col \
        -autostart "$(cd ../../../build/test/c128 && pwd)/moria128.d71" \
        -drive9type 1541 -attach9rw -9 "$v2_save_d64" \
        -moncommands "$v2_mon" -monlogname "$v2_log" -monlog \
        -limitcycles 420000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local v2_vice_rc=$?
    if ! boot_log_has_stop_at "$v2_log" "$modal_load_addr" \
            || ! boot_log_has_stop_at "$v2_log" "$main_loop_addr" \
            || ! boot_log_has_stop_at "$v2_log" "$modal_play_addr"; then
        boot_log_report_failure "V2 load/re-save flow did not reach all expected checkpoints" "$v2_log" "c128_modal_require_play" "$modal_play_addr" "$v2_vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if grep -qi "JAM\\|Invalid opcode" "$v2_log"; then
        boot_log_report_failure "jam during V2 load/upgrade flow" "$v2_log" "main_loop" "$main_loop_addr" "$v2_vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 - "$v2_log" "$mon_table_addr" >>"$check_log" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

log_text = Path(sys.argv[1]).read_text(errors="replace")
tail_start = int(sys.argv[2], 16) + 384
mem = {}
for line in log_text.splitlines():
    m = re.match(r"^>C:([0-9A-Fa-f]{4})\s+(.+)$", line.strip())
    if not m:
        continue
    addr = int(m.group(1), 16)
    for tok in m.group(2).split()[:16]:
        if len(tok) == 2 and all(c in "0123456789abcdefABCDEF" for c in tok):
            mem[addr] = int(tok, 16)
            addr += 1
        else:
            break
tail = [mem[tail_start + i] for i in range(192) if (tail_start + i) in mem]
assert tail == [0xFF] * 192, f"slots 32..47 not $FF (len={len(tail)}, head={tail[:12]})"
PY
    then
        echo "FAIL (monster slots 32..47 were not padded with $FF on V2 load)"
        tail -10 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! "$c1541_bin" -attach "$v2_save_d64" -read "the.game,s" "$upgraded_seq" >>"$check_log" 2>&1 \
            || ! python3 -B tests/check_save_secondary128.py "$upgraded_seq" 0x23 >>"$check_log" 2>&1; then
        echo "FAIL (V2 save did not upgrade to V3 with secondary weapon intact)"
        tail -10 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    upgraded_size=$(wc -c < "$upgraded_seq")
    if [ "$upgraded_size" -ne 17356 ]; then
        echo "FAIL (upgraded V3 save size=$upgraded_size, expected 17356)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_retirement_royal_smoke() {
    local name="retirement_royal_c128_smoke"
    echo -n "  $name: "

    local smoke_out smoke_c128 boot_d64 main_vs build_log
    smoke_out=$(mktemp -d "$TMPDIR/moria8-c128-retirement.XXXXXX")
    smoke_c128="$smoke_out/c128"
    boot_d64="$smoke_out/moria8-c128.d64"
    main_vs="$smoke_c128/main.vs"
    build_log="$(test128_tmp_file test128_retirement_royal_build.log)"

    if ! "${COMMODORE_MAKE[@]}" -B \
            KICKASS="$KICKASS" \
            OUT="$smoke_out" \
            KA_FLAGS128="-showmem -vicesymbols -libdir ../../core/6502 -libdir common -afo -libdir c64 -define C128" \
            build128 >"$build_log" 2>&1 || grep -q "FAILED!" "$build_log"; then
        echo "FAIL (retirement product build failed)"
        tail -40 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    c128_disk_payload_args "$smoke_c128"
    if ! "$C1541" -format "moria128,m8" d64 "$boot_d64" \
            -attach "$boot_d64" \
            -write "$smoke_c128/boot128.prg" "boot128" \
            -write "$smoke_c128/moria128.prg" "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >"$build_log" 2>&1; then
        echo "FAIL (retirement product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --main-vs "$main_vs" \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".title_menu_ready" \
            --resume-symbol ".tramp_winner_royal" \
            --pass-symbol ".royal_screen" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_marker_init_d64_smoke() {
    local name="marker_init_d64_smoke"
    echo -n "  $name: "

    local build_log
    build_log="$(test128_tmp_file "test128_${name}_build.log")"
    local prg_file="tests/test_marker_init_d64_128.prg"
    local save_d64="../../../build/test/c128/moria128_marker_init_d64_save.d64"

    if ! java -jar "$KICKASS" tests/test_marker_init_d64_128.s \
            -o "$prg_file" -libdir ../c64 -define C128 -vicesymbols \
            :OVL_OUT=../../../build/test/c128 >"$build_log" 2>&1; then
        echo "FAIL (marker-init D64 payload assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_prg abs_vs abs_save_d64 log_file
    abs_prg="$(cd "$(dirname "$prg_file")" && pwd)/$(basename "$prg_file")"
    abs_vs="$(cd "$(dirname "$prg_file")" && pwd)/test_marker_init_d64_128.vs"
    mkdir -p "$C128_TEST_OUT"
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/$(basename "$save_d64")"
    log_file="$(test128_tmp_file "test128_${name}.log")"

    if ! python3 -u tests/marker_init_d64_smoke.py \
            --vice "$VICE" \
            --c1541 "${C1541:-c1541}" \
            --prg "$abs_prg" \
            --vs "$abs_vs" \
            --save-d64 "$abs_save_d64" >"$log_file" 2>&1; then
        echo "FAIL"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_c128_command_status_byte1_timeout_smoke() {
    local name="c128_command_status_byte1_timeout_smoke"
    echo -n "  $name: "

    local tmp_out log_file mon_file main_prg main_vs
    tmp_out="$TMPDIR/cmd_status_build"
    mkdir -p "$tmp_out/c128"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    : > "$log_file"

    if ! "${COMMODORE_MAKE[@]}" -s \
            KICKASS="$KICKASS" \
            OUT="$tmp_out" \
            build128 >"$log_file" 2>&1; then
        echo "FAIL (build128 failed)"
        tail -n 20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    main_prg="$(cd "$tmp_out/c128" && pwd)/moria128.prg"
    persist_prg="$(cd "$tmp_out/c128" && pwd)/128.persist.prg"
    main_vs="$(cd "$tmp_out/c128" && pwd)/main.vs"
    if [ ! -s "$main_prg" ] || [ ! -s "$persist_prg" ] || [ ! -s "$main_vs" ]; then
        echo "FAIL (missing compiled moria128.prg, 128.persist.prg, or main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 - "$main_vs" "$main_prg" "$persist_prg" "$mon_file" <<'PY'
import sys

vs_path, prg_path, persist_path, mon_path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

needed = [
    ".c128_storage_read_command_status",
    ".c128_program_read_command_status",
    ".c128_status_lost",
    ".c128_program_status_lost",
    ".disk_diag_cmd_status0",
    ".disk_diag_cmd_status1",
    ".w_readst",
    ".w_setlfs",
    ".w_setnam",
    ".w_open",
    ".w_close",
    ".w_chkin",
    ".w_clrchn",
    ".w_chrin",
    ".uds_show_init_detail",
    ".uds_print_row4_ay",
    ".uds_dos_generic_str",
    ".hal_storage_setup_status",
]
missing = [k for k in needed if k not in syms]
if missing:
    raise SystemExit(f"missing symbols: {missing}")

def lh(addr):
    return f"{addr & 0xff:02x} {(addr >> 8) & 0xff:02x}"

lines = [
    "bank ram00",
    f"load \"{prg_path}\" 0",
    f"load \"{persist_path}\" 0",
    f"> 0b80 78 20 {lh(syms['.c128_storage_read_command_status'])} 00",
    f"> 0b85 78 20 {lh(syms['.c128_program_read_command_status'])} 00",
    f"> 0bd0 78 20 {lh(syms['.uds_show_init_detail'])} 00",
    # idx=$0b8a, bytes[0..1]=$0b8b..$0b8c, sts[0..1]=$0b8d..$0b8e, cur_st=$0b8f, saved_x=$0b90
    "> 0b98 8e 90 0b ae 8a 0b bd 8d 0b 8d 8f 0b bd 8b 0b ee 8a 0b ae 90 0b 18 60",
    "> 0bb4 ad 8f 0b 18 60",
]
for kaddr in (0xffcc, 0xffbd, 0xffba, 0xffc0, 0xffc6, 0xffc3):
    lines.append(f"> {kaddr:04x} 18 60")
lines.append("> ffcf 4c 98 0b")
lines.append("> ffb7 4c b4 0b")
for wstub in (".w_clrchn", ".w_setnam", ".w_setlfs", ".w_open", ".w_chkin", ".w_close"):
    lines.append(f"> {syms[wstub]:04x} 18 60")
lines.append(f"> {syms['.w_chrin']:04x} 4c 98 0b")
lines.append(f"> {syms['.w_readst']:04x} 4c b4 0b")
lines.append("bank cpu")
lines.append("> ff00 3f")
lines.append("break exec $0b84")
lines.append("break exec $0b89")
lines.append("break exec $0bd4")

d0 = syms[".disk_diag_cmd_status0"]
d1 = syms[".disk_diag_cmd_status1"]
sl = syms[".c128_status_lost"]
pl = syms[".c128_program_status_lost"]

for b0, b1, st0, st1, chkin_fail in (
    (0x36, 0x32, 0x00, 0x02, False),
    (0x58, 0x30, 0x02, 0x00, False),
    (0x36, 0x32, 0x00, 0x00, False),
    (0x00, 0x00, 0x00, 0x00, True),
):
    lines.append("bank ram00")
    if chkin_fail:
        lines.append("> ffc6 38 60")
        lines.append(f"> {syms['.w_chkin']:04x} 38 60")
    lines.extend([
        f"> 0b8a 00 {b0:02x} {b1:02x} {st0:02x} {st1:02x} 00",
        "bank cpu",
        "r sp = ff",
        "r pc = 0b80",
        "g",
        f"m {d0:04x} {d0:04x}",
        f"m {d1:04x} {d1:04x}",
        f"m {sl:04x} {sl:04x}",
    ])

# Restore w_chkin before running program_read and init-detail cases.
lines.extend([
    "bank ram00",
    "> ffc6 18 60",
    f"> {syms['.w_chkin']:04x} 18 60",
    f"> {syms['.hal_storage_setup_status']:04x} a9 ff 60",
    f"> {syms['.uds_print_row4_ay']:04x} 4c d8 0b",
    "> 0bd8 8d e0 0b 8c e1 0b 60",
])
if ".uds_show_c128_status_error" in syms:
    lines.extend([
        f"> {syms['.uds_show_c128_status_error']:04x} 4c e4 0b",
        "> 0be4 ee e2 0b 60",
    ])
for d0v, d1v in ((0xff, 0xff), (0x58, 0xff)):
    lines.extend([
        "bank ram00",
        f"> {d0:04x} {d0v:02x}",
        f"> {d1:04x} {d1v:02x}",
        "> 0be0 00 00 00 00",
        "bank cpu",
        "r sp = ff",
        "r pc = 0bd0",
        "g",
        "m 0be0 0be3",
    ])

for b0, b1, st0, st1 in (
    (0x30, 0x30, 0x00, 0x02),
    (0x30, 0x30, 0x00, 0x00),
):
    lines.extend([
        "bank ram00",
        f"> 0b8a 00 {b0:02x} {b1:02x} {st0:02x} {st1:02x} 00",
        "bank cpu",
        "r sp = ff",
        "r pc = 0b85",
        "g",
        f"m {d0:04x} {d0:04x}",
        f"m {d1:04x} {d1:04x}",
        f"m {pl:04x} {pl:04x}",
    ])

lines.append("quit")
with open(mon_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PY
    then
        echo "FAIL (monitor script setup)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    : > "$log_file"
    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -initbreak ready \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 50000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1

    if python3 - "$log_file" "$main_vs" <<'PY'
import re, sys

log_path, vs_path = sys.argv[1], sys.argv[2]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

d0 = f"{syms['.disk_diag_cmd_status0']:04x}"
d1 = f"{syms['.disk_diag_cmd_status1']:04x}"
sl = f"{syms['.c128_status_lost']:04x}"
pl = f"{syms['.c128_program_status_lost']:04x}"
gen = syms[".uds_dos_generic_str"]
txt = open(log_path, encoding="utf-8", errors="replace").read()

d0_v = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{d0}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
d1_v = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{d1}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
sl_v = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{sl}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
pl_v = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{pl}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
ui_v = [tuple(int(x, 16) for x in m.groups()) for m in re.finditer(r"^>C:0be0\s+([0-9a-fA-F]{2})\s+([0-9a-fA-F]{2})\s+[0-9a-fA-F]{2}\s+([0-9a-fA-F]{2})", txt, re.M)]

if (d0_v[:4], d1_v[:4], sl_v) != ([0x36, 0x58, 0x36, 0xff], [0xff, 0xff, 0x32, 0xff], [1, 1, 0, 0]):
    raise SystemExit(f"storage_read mismatch: d0={d0_v[:4]} d1={d1_v[:4]} sl={sl_v}")
if (d0_v[4:], d1_v[4:], pl_v) != ([0x30, 0x30], [0xff, 0x30], [1, 0]):
    raise SystemExit(f"program_read mismatch: d0={d0_v[4:]} d1={d1_v[4:]} pl={pl_v}")
want_ui = [(gen & 0xff, (gen >> 8) & 0xff, 0), (gen & 0xff, (gen >> 8) & 0xff, 0)]
if ui_v != want_ui:
    raise SystemExit(f"uds_show_init_detail mismatch: got {ui_v}, expected {want_ui}")
PY
    then
        echo "PASS (6/6 cmd-status incl. CHKIN fail + 2/2 init-detail cases)"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        tail -n 30 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_save_media_fail_product_smoke() {
    local name="boot_title_save_media_fail_product_smoke"
    echo -n "  $name: "

    build_save_media_fail_product_assets || return

    local main_vs="../../../build/test/c128/main_save_media_fail.vs"
    local fail_addr
    # The post-save drive-status check names a write-protected disk.
    fail_addr=$(awk '/\.save_print_storage_status$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing save-media-fail smoke symbols in ../../../build/test/c128/main_save_media_fail.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_boot_d64 abs_save_d64
    abs_boot_d64="$(cd ../../../build/test/c128 && pwd)/moria128_savemediafail_product.d64"
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_savemediafail_product_save.d64"
    local mon_file log_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "until \$${fail_addr}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_boot_d64" \
        -drive9type 1541 -attach9ro -9 "$abs_save_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 360000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${fail_addr}"; then
        boot_log_report_failure "save to the write-protected disk did not reach the write-error path" "$log_file" \
            "save_print_storage_status" "$fail_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # A = HAL_STORAGE_STATUS_WRITE_PROTECTED (3, core/6502/storage_status.s).
    local stop_a
    stop_a=$(awk -v addr="$(printf '%s' "$fail_addr" | tr '[:upper:]' '[:lower:]')" '
        tolower($0) ~ "stop on[[:space:]]+exec[[:space:]]+" addr "\\)" { want = 1; next }
        want && /^\.C:/ { if (match($0, /A:[0-9A-Fa-f][0-9A-Fa-f]/)) print toupper(substr($0, RSTART + 2, 2)); exit }' "$log_file")
    if [ "$stop_a" != "03" ]; then
        boot_log_report_failure "the save failed, but not as write-protected" "$log_file" \
            "save_print_storage_status" "$fail_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during save-media-fail product flow" "$log_file" \
            "save_print_storage_status" "$fail_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_change_save_drive_smoke() {
    local name="boot_title_change_save_drive_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_change_save_drive_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local boot_d64="../../../build/test/c128/moria128_change_save_drive.d64"
    local save10_d64="../../../build/test/c128/moria128_change_save_drive_save10.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local dir_type_offset0=$(((357 + 1) * 256 + 2))

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_CHANGE_SAVE_DRIVE_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (change-save-drive product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$boot_d64"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$boot_d64" \
            -attach "$boot_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (change-save-drive product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    rm -f "$save10_d64"
    if ! "$c1541_bin" -format "moria128 save,m8" d64 "$save10_d64" \
            -attach "$save10_d64" \
            -write "$marker_blob" "moria8.id" >>"$build_log" 2>&1; then
        echo "FAIL (drive-10 save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! printf '\201' | dd of="$save10_d64" bs=1 seek="$dir_type_offset0" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (drive-10 marker directory patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --save10-d64 "$save10_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_change_save_drive_wait_for_harness" \
            --resume-symbol ".c128_test_change_save_drive_before_save" \
            --pass-symbol ".c128_test_change_save_drive_pass" \
            --fail-symbol ".c128_test_change_save_drive_unexpected_return" \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$c1541_bin" -attach "$save10_d64" -list 2>&1); then
            echo "FAIL (drive-10 save disk listing failed)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        elif echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (drive-10 save disk missing THE.GAME)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_save_wrong_media_smoke() {
    local name="boot_title_single_drive_save_wrong_media_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_save_wrong_media_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local wrong_media_d64="../../../build/test/c128/moria128_single_drive_save_wrong_media.d64"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_WRONG_MEDIA_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive save wrong-media product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$wrong_media_d64"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$wrong_media_d64" \
            -attach "$wrong_media_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive save wrong-media product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr
    pass_addr=$(awk '/\.c128_test_single_drive_save_wrong_media_script_exhausted$/ { split($2,a,":"); print toupper(a[2]); exit }' ../../../build/test/c128/main.vs)
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing single-drive save wrong-media smoke symbols)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file log_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    {
        echo "until \$${pass_addr}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$wrong_media_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 360000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${pass_addr}"; then
        echo "FAIL"
        boot_log_report_failure "single-drive save wrong-media did not reach final insert prompt" "$log_file" \
            "script_exhausted" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_load_wrong_media_smoke() {
    local name="boot_title_single_drive_load_wrong_media_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_load_wrong_media_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local wrong_media_d64="../../../build/test/c128/moria128_single_drive_load_wrong_media.d64"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_WRONG_MEDIA_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive load wrong-media product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$wrong_media_d64"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$wrong_media_d64" \
            -attach "$wrong_media_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive load wrong-media product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr
    pass_addr=$(awk '/\.c128_test_single_drive_load_wrong_media_script_exhausted$/ { split($2,a,":"); print toupper(a[2]); exit }' ../../../build/test/c128/main.vs)
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing single-drive load wrong-media smoke symbols)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file log_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    {
        echo "until \$${pass_addr}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$wrong_media_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 360000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${pass_addr}"; then
        echo "FAIL"
        boot_log_report_failure "single-drive load wrong-media did not reach final insert prompt" "$log_file" \
            "script_exhausted" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_load_corrupt_smoke() {
    local name="boot_title_single_drive_load_corrupt_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_load_corrupt_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local boot_d64="../../../build/test/c128/moria128_single_drive_load_corrupt.d71"
    local save_d64="../../../build/test/c128/moria128_single_drive_load_corrupt_save.d64"
    local program_d64="../../../build/test/c128/moria128_single_drive_load_corrupt_program.d64"
    local save_blob="../../../build/test/c128/THE.GAME"
    local marker_blob="../../../build/test/c128/MORIA8.ID"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive load corrupt product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$boot_d64"
    cp ../../../build/test/c128/moria128.d71 "$boot_d64"
    # This variant's own payloads and overlays: the base disk's were built
    # against the base build's main, laid out differently.
    c128_disk_payload_args "../../../build/test/c128"
    c128_disk_payload_delete_args
    if ! "$c1541_bin" -attach "$boot_d64" \
            -delete "moria128" "${C128_DISK_PAYLOAD_DELETE_ARGS[@]}" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive load corrupt product disk patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (c128 save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 -c 'from pathlib import Path; import sys; p=Path(sys.argv[1]); b=bytearray(p.read_bytes()); b[0] ^= 0xff; p.write_bytes(b)' "$save_blob" >>"$build_log" 2>&1; then
        echo "FAIL (c128 corrupt save fixture patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    printf 'M8SAVE' > "$marker_blob"

    rm -f "$save_d64" "$program_d64"
    if ! "$c1541_bin" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive load corrupt save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$boot_d64" "$program_d64"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_single_drive_load_corrupt_wait_for_harness" \
            --resume-symbol ".c128_test_single_drive_load_corrupt_before_load" \
            --pass-symbol ".c128_test_single_drive_load_corrupt_program_ready" \
            --fail-symbol ".c128_test_load_corrupt_unexpected_success" \
            --require-hit-symbol ".c128_test_load_corrupt_detected" \
            --swap-symbol ".disk_prompt_game" \
            --swap-attach8-d64 "$program_d64" \
            --attach8-at-start-d64 "$save_d64" \
            --pass-on-script-exhausted \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_load_return_smoke() {
    local name="boot_title_single_drive_load_return_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_load_return_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local boot_d64="../../../build/test/c128/moria128_single_drive_load_return.d71"
    local save_d64="../../../build/test/c128/moria128_single_drive_load_return_save.d64"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local save_blob="../../../build/test/c128/THE.GAME"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive load return product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$boot_d64"
    cp ../../../build/test/c128/moria128.d71 "$boot_d64"
    # This variant's own payloads and overlays: the base disk's were built
    # against the base build's main, laid out differently.
    c128_disk_payload_args "../../../build/test/c128"
    c128_disk_payload_delete_args
    if ! "$c1541_bin" -attach "$boot_d64" \
            -delete "moria128" "${C128_DISK_PAYLOAD_DELETE_ARGS[@]}" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive load return product disk patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (single-drive load return save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    printf 'M8SAVE' > "$marker_blob"

    rm -f "$save_d64"
    if ! "$c1541_bin" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive load return save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_single_drive_load_return_wait_for_harness" \
            --resume-symbol ".c128_test_single_drive_load_return_before_load" \
            --pass-symbol ".c128_program_media_error_prompt" \
            --fail-symbol ".c128_test_single_drive_load_return_load_fail" \
            --attach8-at-start-d64 "$save_d64" \
            --reset8-after-attach \
            --require-hit-symbol ".c128_test_single_drive_load_return_loaded" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_load_then_save_new_empty_smoke() {
    local name="boot_title_load_then_save_new_empty_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_load_then_save_new_empty_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local boot_d64="../../../build/test/c128/moria128_load_then_save_new_empty.d71"
    local load_save_d64="../../../build/test/c128/moria128_load_then_save_new_empty_load.d64"
    local new_save_d64="../../../build/test/c128/moria128_load_then_save_new_empty_save.d64"
    local swap_program_d64="../../../build/test/c128/moria128_load_then_save_new_empty_program.d71"
    local marker_blob="../../../build/test/c128/MORIA8.ID"
    local save_blob="../../../build/test/c128/THE.GAME"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT -define C128_TEST_SCRIPTED_LOAD_THEN_SAVE_NEW_EMPTY_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (load-then-save-new-empty product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$boot_d64"
    cp ../../../build/test/c128/moria128.d71 "$boot_d64"
    # This variant's own payloads and overlays: the base disk's were built
    # against the base build's main, laid out differently.
    c128_disk_payload_args "../../../build/test/c128"
    c128_disk_payload_delete_args
    if ! "$c1541_bin" -attach "$boot_d64" \
            -delete "moria128" "${C128_DISK_PAYLOAD_DELETE_ARGS[@]}" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (load-then-save-new-empty product disk patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (load save generation failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    printf 'M8SAVE' > "$marker_blob"

    rm -f "$load_save_d64" "$new_save_d64" "$swap_program_d64"
    if ! "$c1541_bin" -format "moria8 save,m8" d64 "$load_save_d64" \
            -attach "$load_save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (load save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! "$c1541_bin" -format "moria128 save,m8" d64 "$new_save_d64" >"$build_log" 2>&1; then
        echo "FAIL (new empty save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$boot_d64" "$swap_program_d64"

    if python3 -u tests/load_then_save_new_empty_smoke.py \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            --load-save-d64 "$load_save_d64" \
            --new-save-d64 "$new_save_d64" \
            --program-d64 "$swap_program_d64" \
            --attach-delay 5.0 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$c1541_bin" -attach "$new_save_d64" -list 2>&1); then
            echo "FAIL (new save disk listing failed)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        elif echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ' && \
                echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (new save disk missing marker or save file)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_disk_setup_single_drive_return_smoke() {
    local name="boot_title_disk_setup_single_drive_return_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_disk_setup_single_drive_return_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local boot_d64="../../../build/test/c128/moria128_disk_setup_single_drive_return.d71"
    local save_d64="../../../build/test/c128/moria128_disk_setup_single_drive_return_save.d64"
    local program_d64="../../../build/test/c128/moria128_disk_setup_single_drive_return_program.d71"
    local marker_blob="../../../build/test/c128/MORIA8.ID"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_DISK_SETUP_SINGLE_DRIVE_RETURN_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (disk-setup single-drive return product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$boot_d64"
    cp ../../../build/test/c128/moria128.d71 "$boot_d64"
    # This variant's own payloads and overlays: the base disk's were built
    # against the base build's main, laid out differently.
    c128_disk_payload_args "../../../build/test/c128"
    c128_disk_payload_delete_args
    if ! "$c1541_bin" -attach "$boot_d64" \
            -delete "moria128" "${C128_DISK_PAYLOAD_DELETE_ARGS[@]}" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (disk-setup single-drive return product disk patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker generation failed)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    rm -f "$save_d64" "$program_d64"
    if ! "$c1541_bin" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" >>"$build_log" 2>&1; then
        echo "FAIL (disk-setup single-drive return save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$boot_d64" "$program_d64"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$boot_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_disk_setup_single_drive_return_wait_for_harness" \
            --resume-symbol ".c128_test_disk_setup_single_drive_return_before_disk_setup" \
            --pass-symbol ".c128_test_after_disk_setup_single_drive_return" \
            --swap-symbol ".c128_program_media_error_shown" \
            --swap-attach8-d64 "$program_d64" \
            --attach8-at-start-d64 "$save_d64" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_fresh_save_smoke() {
    local name="boot_title_single_drive_fresh_save_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_fresh_save_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local fresh_d64="../../../build/test/c128/moria128_single_drive_fresh_save.d64"
    local save_d64="../../../build/test/c128/moria128_single_drive_fresh_save_save.d64"
    local swap_program_d64="../../../build/test/c128/moria128_single_drive_fresh_save_program.d64"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$fresh_d64"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$fresh_d64" \
            -attach "$fresh_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$save_d64" "$swap_program_d64"
    if ! "$c1541_bin" -format "moria128 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save blank save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$fresh_d64" "$swap_program_d64"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$fresh_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_single_drive_fresh_save_wait_for_harness" \
            --resume-symbol ".c128_test_single_drive_fresh_save_before_save" \
            --attach-delay 5.0 \
            --swap-symbol ".uds_show_insert_prompt" \
            --swap-attach8-d64 "$save_d64" \
            --swap2-symbol ".disk_prompt_game" \
            --swap2-attach8-d64 "$swap_program_d64" \
            --pass-symbol ".c128_test_single_drive_fresh_save_after_restart" \
            --fail-symbol ".c128_test_single_drive_fresh_save_unexpected_return" \
            --limitcycles 0 \
            --reset8-after-attach \
            --autostart-only-drive8 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$c1541_bin" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (single-drive fresh-save disk listing failed)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ' && \
                echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (fresh save disk missing marker or save file)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_single_drive_fresh_save_no_init_smoke() {
    local name="boot_title_single_drive_fresh_save_no_init_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local build_log
    build_log="$(test128_tmp_file test128_single_drive_fresh_save_no_init_build.log)"
    local c1541_bin="${C1541:-c1541}"
    local fresh_d64="../../../build/test/c128/moria128_single_drive_fresh_save_no_init.d64"
    local save_d64="../../../build/test/c128/moria128_single_drive_fresh_save_no_init_save.d64"

    # main.vs and the payloads become this variant's; base smokes must rebuild
    c128_set_active_variant "${name}"
    if ! java -jar "$KICKASS" main.s :OVL_OUT=../../../build/test/c128 -showmem -vicesymbols -libdir ../c64 \
            -define C128 -define C128_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT \
            -define C128_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_NO_INIT \
            -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save no-init product main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$fresh_d64"
    c128_disk_payload_args "../../../build/test/c128"
    if ! "$c1541_bin" -format "moria128,m8" d64 "$fresh_d64" \
            -attach "$fresh_d64" \
            -write ../../../build/test/c128/boot128.prg "moria8.128" \
            -write ../../../build/test/c128/moria128.prg "moria128" \
            "${C128_DISK_PAYLOAD_ARGS[@]}" >>"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save no-init product disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$c1541_bin" -format "moria128 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (single-drive fresh-save no-init blank save disk build failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --vice "$VICE" \
            --boot-d64 "$fresh_d64" \
            --main-vs ../../../build/test/c128/main.vs \
            "${C128_OVERLAY_COND_ARGS[@]}" \
            --start-symbol ".c128_test_single_drive_fresh_save_wait_for_harness" \
            --resume-symbol ".c128_test_single_drive_fresh_save_before_save" \
            --attach-delay 5.0 \
            --swap-symbol ".uds_show_insert_prompt" \
            --swap-attach8-d64 "$save_d64" \
            --pass-symbol ".c128_test_single_drive_fresh_save_no_init_return" \
            --fail-symbol ".c128_test_single_drive_fresh_save_unexpected_return" \
            --limitcycles 0 \
            --reset8-after-attach \
            --autostart-only-drive8 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$c1541_bin" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (single-drive fresh-save no-init disk listing failed)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"THE.GAME"'; then
            echo "FAIL (no-init path wrote THE.GAME)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        else
            echo "PASS"
            PASS=$((PASS + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_boot_title_load_resume_smoke() {
    local name="boot_title_load_resume_smoke"
    echo -n "  $name: "

    build_load_resume_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local load_resume_game player_data pl_flags_addr
    load_resume_game=$(awk '/\.load_resume_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    player_data=$(awk '/\.player_data$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${load_resume_game:-}" ] || [ -z "${player_data:-}" ]; then
        echo "FAIL (missing load_resume_game/player_data in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    pl_flags_addr=$(printf '%04X' $((16#${player_data} + 54)))
    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_loadresume.d64"
    local abs_save_d64
    abs_save_d64="$(cd ../../../build/test/c128 && pwd)/moria128_loadresume_save.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'L3 1'    # L = load; 3 = Disk Setup done (program 8, save 9); insert prompt; slot 1
        echo "until \$${load_resume_game}"
        echo "m \$${pl_flags_addr} \$${pl_flags_addr}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -drive9type 1541 -attach9rw -9 "$abs_save_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 220000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${load_resume_game}"; then
        boot_log_report_failure "did not reach load_resume_game from title load flow" "$log_file" "load_resume_game" "$load_resume_game" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! grep -qiE "^>C:${pl_flags_addr}[[:space:]]+00([[:space:]]|$)" "$log_file"; then
        boot_log_report_failure "PL_FLAGS did not clear PLF_SEARCHING before load_resume_game" "$log_file" "pl_flags" "$pl_flags_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during title load/resume flow" "$log_file" "load_resume_game" "$load_resume_game" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_title_idle_smoke() {
    local name="boot_title_idle_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_show_sysinfo title_menu_ready game_over_prompt
    title_show_sysinfo=$(awk '/\.title_show_sysinfo$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    title_menu_ready=$(awk '/\.title_menu_ready$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    game_over_prompt=$(awk '/\.game_over_prompt$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${title_show_sysinfo:-}" ] || [ -z "${title_menu_ready:-}" ] || [ -z "${game_over_prompt:-}" ]; then
        echo "FAIL (missing title boot probe symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "until \$${title_show_sysinfo}"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 120000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${title_show_sysinfo}"; then
        boot_log_report_failure "did not reach title_show_sysinfo on idle boot" "$log_file" "title_show_sysinfo" "$title_show_sysinfo" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam before title_show_sysinfo on idle boot" "$log_file" "title_show_sysinfo" "$title_show_sysinfo" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    : > "$log_file"
    {
        echo "until \$${title_menu_ready}"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 120000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${title_menu_ready}"; then
        boot_log_report_failure "did not reach title_menu_ready on idle boot" "$log_file" "title_menu_ready" "$title_menu_ready" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam before title_menu_ready on idle boot" "$log_file" "title_menu_ready" "$title_menu_ready" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    : > "$log_file"
    {
        echo "break \$${game_over_prompt}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"
    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" \
        -monlogname "$log_file" -monlog \
        -limitcycles 220000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    vice_rc=$?

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during idle title soak" "$log_file" "title_show_sysinfo" "$title_show_sysinfo" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if boot_log_has_stop_at "$log_file" "$game_over_prompt"; then
        boot_log_report_failure "entered game_over_prompt during idle title soak" "$log_file" "game_over_prompt" "$game_over_prompt" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_tier_transition_smoke() {
    local name="boot_tier_transition_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local dungeon_generate position_player_dungeon
    dungeon_generate=$(awk '/\.dungeon_generate$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    position_player_dungeon=$(awk '/\.position_player_dungeon$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${dungeon_generate:-}" ] || [ -z "${position_player_dungeon:-}" ]; then
        echo "FAIL (missing dungeon-generation symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rA L>'
        c128_overlay_break "${position_player_dungeon}" 4
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "$position_player_dungeon"; then
        boot_log_report_failure "real dungeon overlay did not complete generation path" "$log_file" "position_player_dungeon" "$position_player_dungeon" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam after dungeon transition" "$log_file" "dungeon_generate" "$dungeon_generate" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_town_overlay_smoke() {
    local name="town_overlay_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local store_enter
    store_enter=$(awk '/\.store_enter$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${store_enter:-}" ]; then
        echo "FAIL (missing store_enter in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rA KHHHHK'
        c128_overlay_break "${store_enter}" 2
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${store_enter}"; then
        boot_log_report_failure "did not reach store_enter via town overlay flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during town overlay flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

# scroll_p3_return_smoke — Object Detection read through the shipping path:
# the items overlay's router, tramp_p3_dispatch_items, and the modal-misc
# overlay's irs_p3_object_detect / irs_p3_report. The handler must return to
# the trampoline (which restores OVL_ITEMS) with no overlay load first: a load
# from the modal overlay evicts it before its rts (2026-11-05 queue JAMs).
# The new character's pack is replaced by one Object Detection scroll, so the
# read prompt's "A" picks it.
run_scroll_p3_return_smoke() {
    local name="scroll_p3_return_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs" sym
    local irs_p3_report tramp_p3_dispatch_items_return overlay_load inv_item_id inv_qty inv_ego
    local input_key_wait_strict input_key_wait_fast
    for sym in irs_p3_report tramp_p3_dispatch_items_return overlay_load inv_item_id inv_qty inv_ego \
            input_key_wait_strict input_key_wait_fast; do
        printf -v "$sym" '%s' "$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")"
        if [ -z "${!sym}" ]; then
            echo "FAIL (missing $sym in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    local objdet_slot objdet_page
    read -r objdet_slot objdet_page < <(python3 -B -c 'import sys; sys.path.insert(0, "../../../tools"); from item_ids import ITEM_SLOT_SCROLL_OF_OBJECT_DETECTION as s, ITEM_PAGE_SCROLL_OF_OBJECT_DETECTION as p; print(f"{s:02x} {p:02x}")')

    local exit_pc
    exit_pc=$(printf '%04X' $((16#$input_key_wait_strict + 2)))
    {
        c128_key_feed_cmds $'NA\rABOT\rA '
        echo "break \$${input_key_wait_strict}"
        echo "break \$${input_key_wait_fast}"
        echo "g"                                        # the town's command prompt
        printf 'f %s %04x ff\n' "$inv_item_id" $(( 16#$inv_item_id + 21 ))
        printf '> %s %s\n' "$inv_item_id" "$objdet_slot" # ITEM_SLOT_SCROLL_OF_OBJECT_DETECTION
        printf '> %s 01\n' "$inv_qty"
        printf '> %s %s\n' "$inv_ego" "$objdet_page"    # ITEM_PAGE_SCROLL_OF_OBJECT_DETECTION
        echo "r a=52"                                   # R: read a scroll
        echo "r pc=${exit_pc}"
        echo "g"
        echo "r a=41"                                   # A: the only scroll
        echo "r pc=${exit_pc}"
        echo "del"
        c128_overlay_break "${irs_p3_report}" 9         # OVL_MODAL_MISC
        echo "g"
        echo "del"
        echo "break \$${overlay_load}"
        echo "break \$${tramp_p3_dispatch_items_return}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${irs_p3_report}"; then
        boot_log_report_failure "did not reach irs_p3_report in the modal overlay" "$log_file" "irs_p3_report" "$irs_p3_report" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if boot_log_has_stop_at "$log_file" "${overlay_load}"; then
        boot_log_report_failure "the modal overlay loaded an overlay before returning" "$log_file" "overlay_load" "$overlay_load" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! boot_log_has_stop_at "$log_file" "${tramp_p3_dispatch_items_return}"; then
        boot_log_report_failure "irs_p3_report did not return to tramp_p3_dispatch_items" "$log_file" "tramp_p3_dispatch_items_return" "$tramp_p3_dispatch_items_return" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during the Object Detection read" "$log_file" "tramp_p3_dispatch_items_return" "$tramp_p3_dispatch_items_return" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_town_overlay_female_smoke() {
    local name="town_overlay_female_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local store_enter
    store_enter=$(awk '/\.store_enter$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${store_enter:-}" ]; then
        echo "FAIL (missing store_enter in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rB KHHHHK'
        echo "break \$d000 \$dfff"
        c128_overlay_break "${store_enter}" 2
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${store_enter}"; then
        boot_log_report_failure "did not reach store_enter via female town overlay flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "^#1 \\(Stop on  exec d[0-9a-f][0-9a-f][0-9a-f]\\)" "$log_file"; then
        boot_log_report_failure "executed in I/O hole during female town overlay flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during female town overlay flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_town_overlay_state_smoke() {
    local name="town_overlay_state_smoke"
    echo -n "  $name: "

    build_overlay_state_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local store_enter
    store_enter=$(awk '/\.store_enter$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${store_enter:-}" ]; then
        echo "FAIL (missing store_enter in overlay-state .vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_overlaystate.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rB KHHHHK'
        echo "break \$d000 \$dfff"
        c128_overlay_break "${store_enter}" 2
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${store_enter}"; then
        boot_log_report_failure "did not reach store_enter with corrupted overlay state" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "^#1 \\(Stop on  exec d[0-9a-f][0-9a-f][0-9a-f]\\)" "$log_file"; then
        boot_log_report_failure "executed in I/O hole during corrupted overlay-state town flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during corrupted overlay-state town flow" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_scripted_summary_to_town_smoke() {
    local name="scripted_summary_to_town_smoke"
    echo -n "  $name: "

    build_scripted_input_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local c128_test_town_pass c128_test_town_fail
    c128_test_town_pass=$(awk '/\.c128_test_town_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    c128_test_town_fail=$(awk '/\.c128_test_town_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${c128_test_town_pass:-}" ] || [ -z "${c128_test_town_fail:-}" ]; then
        echo "FAIL (missing scripted summary/town pass/fail symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedinput.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "break \$${c128_test_town_fail}"
        echo "until \$${c128_test_town_pass}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -8 "$abs_d64" -9 "$abs_d64" -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_stop_at "$log_file" "$c128_test_town_fail"; then
        boot_log_report_failure "scripted summary-to-town hit fail trap" "$log_file" "c128_test_town_fail" "$c128_test_town_fail" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! boot_log_has_stop_at "$log_file" "$c128_test_town_pass"; then
        boot_log_report_failure "did not reach scripted town pass trap" "$log_file" "c128_test_town_pass" "$c128_test_town_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted summary-to-town flow" "$log_file" "c128_test_town_pass" "$c128_test_town_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_scripted_spell_cast_smoke() {
    local name="scripted_spell_cast_smoke"
    echo -n "  $name: "

    build_scripted_spell_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local c128_test_spell_pass
    local -a spell_fail_labels=(
        "c128_test_spell_fail_no_cast_sym"
        "c128_test_spell_fail_level_sym"
        "c128_test_spell_fail_known_sym"
        "c128_test_spell_fail_validate_sym"
        "c128_test_spell_fail_cancel_sym"
        "c128_test_spell_script_exhausted_sym"
    )
    local -a spell_fail_addrs=()
    local label addr
    c128_test_spell_pass=$(awk '/\.c128_test_spell_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${spell_fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        spell_fail_addrs+=("$addr")
    done
    local seed_addr seed_file="../../../build/test/c128/c128_spell_seed.mon"
    seed_addr=$(awk '$3 == ".c128_test_seed_scripted_spell_state" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${c128_test_spell_pass:-}" ] || [ -z "${seed_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing scripted spell pass/seed symbol or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedspell.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local pass_hit
    : > "$log_file"

    {
        echo "break \$${seed_addr}"
        for addr in "${spell_fail_addrs[@]}"; do
            echo "break \$${addr}"
        done
        echo "break \$${c128_test_spell_pass}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if boot_log_has_stop_at "$log_file" "$c128_test_spell_pass"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_log_report_failure "jam during scripted spell cast flow" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!spell_fail_labels[@]}"; do
        addr="${spell_fail_addrs[$idx]}"
        if boot_log_has_stop_at "$log_file" "$addr"; then
            boot_log_report_failure "scripted spell cast hit fail trap" "$log_file" "${spell_fail_labels[$idx]}" "$addr" "$vice_rc"
            echo "    fail_label: ${spell_fail_labels[$idx]}"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted spell cast flow" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    boot_log_report_failure "did not reach scripted spell pass trap" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

build_scripted_chest_open_boot_assets() {
    if [ "$SCRIPTED_CHEST_OPEN_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_chest_open"; then
        return
    fi

    build_boot_assets || return 1

    if c128_active_variant_is "scripted_chest_open" && ! c128_outputs_need_refresh             ../../../build/test/c128/moria128.prg ../../../build/test/c128/moria128_scriptedchestopen.d71 ../../../build/test/c128/main.vs --             main.s ../../../build/test/c128/boot128.prg ../../../build/test/c128/ovl.chest ../../../build/test/c128/ovl.gen ../../../build/test/c128/128.persist.prg ../../../build/test/c128/128.play.prg; then
        SCRIPTED_CHEST_OPEN_BOOT_ASSETS_BUILT=1
        return 0
    fi

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_chest_open_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedchestopen.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_CHEST_OPEN_PRODUCT -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-chest-open main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_chest_open_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-chest-open D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_CHEST_OPEN_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_chest_open"
    return 0
}

c128_patch_scripted_chest_open_d71() {
    c128_patch_scripted_boot_d71 "$@"
}

run_chest_open_product_smoke128() {
    local name="chest_open_product_smoke128"
    echo -n "  $name: "

    build_scripted_chest_open_boot_assets || return

    local abs_d71 chest_slot_hex
    abs_d71="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedchestopen.d71"
    chest_slot_hex="$(python3 -B -c 'import sys; sys.path.insert(0, "../../../tools"); from item_ids import ITEM_SLOT_LARGE_WOODEN_CHEST as s; print(f"0x{s:02x}")')"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".c128_test_chest_open_pass_sym" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "../../../build/test/c128/main.vs" \
        "${C128_OVERLAY_COND_ARGS[@]}" \
        --boot-d64 "$abs_d71" \
        --drive8-type 1571 \
        --autostart-only-drive8 \
        --expect-byte-symbol ".chest_product_path_stage=0x05" \
        --expect-byte-symbol ".chest_product_loot_placed=0x01" \
        --expect-byte-symbol ".chest_loot_pending=0x00" \
        --expect-byte-symbol ".chest_pending_summons=0x00" \
        --expect-byte-symbol ".current_overlay=0x0a" \
        --expect-byte-symbol ".fi_item_id=${chest_slot_hex}" \
        --expect-byte-symbol ".fi_p1=0x80" \
        --expect-byte-symbol ".zp_player_dlvl=0x01" \
        --timeout 30 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

build_scripted_exchange_boot_assets() {
    if [ "$SCRIPTED_EXCHANGE_BOOT_ASSETS_BUILT" -eq 1 ] && c128_active_variant_is "scripted_exchange"; then
        return
    fi

    build_boot_assets || return 1

    local build_log
    build_log="$(test128_tmp_file test128_boot_scripted_exchange_build.log)"
    local scripted_d71="../../../build/test/c128/moria128_scriptedexchange.d71"

    if ! java -jar "$KICKASS" main.s -showmem -vicesymbols -libdir ../c64 -define C128 :OVL_OUT=../../../build/test/c128 -define C128_TEST_SCRIPTED_EXCHANGE_PRODUCT -o ../../../build/test/c128/moria128.prg >"$build_log" 2>&1; then
        echo "FAIL (scripted-exchange main assembly failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! c128_patch_scripted_boot_d71 "$scripted_d71" "$build_log"; then
        echo "FAIL (scripted-exchange D71 patch failed)"
        tail -20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    BOOT_ASSETS_BUILT=0
    SCRIPTED_EXCHANGE_BOOT_ASSETS_BUILT=1
    c128_set_active_variant "scripted_exchange"
    return 0
}

# SHIFT+X through the real key map, dispatch, Items-overlay trampoline and
# message path: a cursed primary is refused with no turn, then the swap takes
# one turn and moves all 8 fields (fixture: core/6502/game_loop.s cmd_exchange).
run_exchange_product_smoke128() {
    local name="exchange_product_smoke128"
    echo -n "  $name: "

    build_scripted_exchange_boot_assets || return

    local abs_d71 mace_slot_hex dagger_slot_hex dagger_def_ego_hex empty_hex
    abs_d71="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedexchange.d71"
    read -r mace_slot_hex dagger_slot_hex dagger_def_ego_hex empty_hex < <(python3 -B -c 'import sys; sys.path.insert(0, "../../../tools"); from item_ids import FI_EMPTY, ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER, ITEM_SLOT_MACE; print(f"0x{ITEM_SLOT_MACE:02x} 0x{ITEM_SLOT_DAGGER:02x} 0x{ITEM_PAGE_DAGGER | 6:02x} 0x{FI_EMPTY:02x}")')

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".c128_test_exchange_pass_sym" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "../../../build/test/c128/main.vs" \
        "${C128_OVERLAY_COND_ARGS[@]}" \
        --boot-d64 "$abs_d71" \
        --drive8-type 1571 \
        --autostart-only-drive8 \
        --expect-byte-symbol ".exchange_product_presses=0x02" \
        --expect-byte-symbol ".exchange_product_refused_turns=0x00" \
        --expect-byte-symbol ".exchange_product_refused_primary=${mace_slot_hex}" \
        --expect-byte-symbol ".exchange_product_primary_id=${dagger_slot_hex}" \
        --expect-byte-symbol ".exchange_product_primary_ego=${dagger_def_ego_hex}" \
        --expect-byte-symbol ".exchange_product_secondary_id=${mace_slot_hex}" \
        --expect-byte-symbol ".exchange_product_secondary_hit=0x01" \
        --expect-byte-symbol ".exchange_product_ring2_id=${empty_hex}" \
        --expect-byte-symbol ".zp_turn_lo=0x01" \
        --expect-byte-symbol ".current_overlay=0x0c" \
        --timeout 30 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_scripted_book_overlay_smoke() {
    local name="scripted_book_overlay_smoke"
    echo -n "  $name: "

    build_scripted_book_overlay_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local pass_addr
    local -a fail_labels=(
        "c128_test_book_overlay_fail_sym"
    )
    local -a fail_addrs=()
    local label addr
    pass_addr=$(awk '/\.c128_test_book_overlay_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    local seed_addr seed_file="../../../build/test/c128/c128_spell_seed.mon"
    seed_addr=$(awk '$3 == ".c128_test_seed_scripted_spell_state" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${seed_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing scripted book overlay pass/seed symbol or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedbookoverlay.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local pass_hit
    : > "$log_file"

    {
        echo "break \$${seed_addr}"
        for addr in "${fail_addrs[@]}"; do
            echo "break \$${addr}"
        done
        echo "break \$${pass_addr}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "bank vdc"
        echo "m \$0000 \$07cf"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if boot_log_has_stop_at "$log_file" "$pass_addr"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_log_report_failure "jam during scripted book overlay flow" "$log_file" "c128_test_book_overlay_pass" "$pass_addr" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        local vdc_check_out
        if ! vdc_check_out=$(python3 -B harness128.py --check-vdc-log "$log_file" --at-stop "$pass_addr" \
                --expect-screen-str "0:35:Inventory" \
                --expect-screen-str "2:4:Spellbook Beginners-Magick"); then
            boot_log_report_failure "scripted book overlay VDC content mismatch" "$log_file" "c128_test_book_overlay_pass" "$pass_addr" "$vice_rc"
            echo "    ${vdc_check_out}"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if boot_log_has_stop_at "$log_file" "$addr"; then
            boot_log_report_failure "scripted book overlay hit fail trap" "$log_file" "${fail_labels[$idx]}" "$addr" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted book overlay flow" "$log_file" "c128_test_book_overlay_pass" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    boot_log_report_failure "did not reach scripted book overlay pass trap" "$log_file" "c128_test_book_overlay_pass" "$pass_addr" "$vice_rc"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

run_scripted_spell_list_overlay_smoke() {
    local name="scripted_spell_list_overlay_smoke"
    echo -n "  $name: "

    build_scripted_spell_list_overlay_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local pass_addr
    local -a fail_labels=(
        "c128_test_spell_list_overlay_fail_sym"
    )
    local -a fail_addrs=()
    local label addr
    pass_addr=$(awk '/\.c128_test_spell_list_overlay_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    local seed_addr seed_file="../../../build/test/c128/c128_spell_seed.mon"
    seed_addr=$(awk '$3 == ".c128_test_seed_scripted_spell_state" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${seed_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing scripted spell list overlay pass/seed symbol or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedspelllistoverlay.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local pass_hit
    : > "$log_file"

    {
        echo "break \$${seed_addr}"
        for addr in "${fail_addrs[@]}"; do
            echo "break \$${addr}"
        done
        echo "break \$${pass_addr}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "bank vdc"
        echo "m \$0000 \$07cf"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if boot_log_has_stop_at "$log_file" "$pass_addr"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_log_report_failure "jam during scripted spell list overlay flow" "$log_file" "c128_test_spell_list_overlay_pass" "$pass_addr" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        local vdc_check_out
        if ! vdc_check_out=$(python3 -B harness128.py --check-vdc-log "$log_file" --at-stop "$pass_addr" \
                --expect-screen-str "0:14:Mage Book" \
                --expect-screen-str "2:4:Magic Missile" \
                --expect-screen-str "24:5:Cast which? (a-a, esc)"); then
            boot_log_report_failure "scripted spell list overlay VDC content mismatch" "$log_file" "c128_test_spell_list_overlay_pass" "$pass_addr" "$vice_rc"
            echo "    ${vdc_check_out}"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if boot_log_has_stop_at "$log_file" "$addr"; then
            boot_log_report_failure "scripted spell list overlay hit fail trap" "$log_file" "${fail_labels[$idx]}" "$addr" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted spell list overlay flow" "$log_file" "c128_test_spell_list_overlay_pass" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    boot_log_report_failure "did not reach scripted spell list overlay pass trap" "$log_file" "c128_test_spell_list_overlay_pass" "$pass_addr" "$vice_rc"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

run_scripted_spell_list_cancel_smoke() {
    local name="scripted_spell_list_cancel_smoke"
    echo -n "  $name: "

    build_scripted_spell_cancel_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local c128_test_spell_pass
    local -a spell_fail_labels=(
        "c128_test_spell_fail_no_cast_sym"
        "c128_test_spell_fail_level_sym"
        "c128_test_spell_fail_known_sym"
        "c128_test_spell_fail_validate_sym"
        "c128_test_spell_fail_roll_sym"
        "c128_test_spell_fail_cancel_sym"
    )
    local -a spell_fail_addrs=()
    local label addr
    c128_test_spell_pass=$(awk '/\.c128_test_spell_cancel_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${spell_fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        spell_fail_addrs+=("$addr")
    done
    local seed_addr seed_file="../../../build/test/c128/c128_spell_seed.mon"
    seed_addr=$(awk '$3 == ".c128_test_seed_scripted_spell_state" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${c128_test_spell_pass:-}" ] || [ -z "${seed_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing scripted spell cancel pass/seed symbol or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedspellcancel.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local pass_hit
    : > "$log_file"

    {
        echo "break \$${seed_addr}"
        for addr in "${spell_fail_addrs[@]}"; do
            echo "break \$${addr}"
        done
        echo "break \$${c128_test_spell_pass}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if boot_log_has_stop_at "$log_file" "$c128_test_spell_pass"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_log_report_failure "jam during scripted spell list cancel flow" "$log_file" "c128_test_spell_cancel_pass" "$c128_test_spell_pass" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!spell_fail_labels[@]}"; do
        addr="${spell_fail_addrs[$idx]}"
        if boot_log_has_stop_at "$log_file" "$addr"; then
            boot_log_report_failure "scripted spell list cancel hit fail trap" "$log_file" "${spell_fail_labels[$idx]}" "$addr" "$vice_rc"
            echo "    fail_label: ${spell_fail_labels[$idx]}"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted spell list cancel flow" "$log_file" "c128_test_spell_cancel_pass" "$c128_test_spell_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    boot_log_report_failure "did not reach scripted spell list cancel pass trap" "$log_file" "c128_test_spell_cancel_pass" "$c128_test_spell_pass" "$vice_rc"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

run_scripted_prayer_cast_smoke() {
    local name="scripted_prayer_cast_smoke"
    echo -n "  $name: "

    build_scripted_prayer_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local c128_test_spell_pass
    local -a spell_fail_labels=(
        "c128_test_spell_fail_no_cast_sym"
        "c128_test_spell_fail_level_sym"
        "c128_test_spell_fail_known_sym"
        "c128_test_spell_fail_validate_sym"
        "c128_test_spell_fail_cancel_sym"
        "c128_test_spell_script_exhausted_sym"
    )
    local -a spell_fail_addrs=()
    local label addr
    c128_test_spell_pass=$(awk '/\.c128_test_spell_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${spell_fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        spell_fail_addrs+=("$addr")
    done
    if [ -z "${c128_test_spell_pass:-}" ]; then
        echo "FAIL (missing scripted prayer pass symbol in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_scriptedprayer.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local pass_hit
    : > "$log_file"

    {
        for addr in "${spell_fail_addrs[@]}"; do
            echo "break \$${addr}"
        done
        echo "until \$${c128_test_spell_pass}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if boot_log_has_stop_at "$log_file" "$c128_test_spell_pass"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
            boot_log_report_failure "jam during scripted prayer cast flow" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!spell_fail_labels[@]}"; do
        addr="${spell_fail_addrs[$idx]}"
        if boot_log_has_stop_at "$log_file" "$addr"; then
            boot_log_report_failure "scripted prayer cast hit fail trap" "$log_file" "${spell_fail_labels[$idx]}" "$addr" "$vice_rc"
            echo "    fail_label: ${spell_fail_labels[$idx]}"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during scripted prayer cast flow" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    boot_log_report_failure "did not reach scripted prayer pass trap" "$log_file" "c128_test_spell_pass" "$c128_test_spell_pass" "$vice_rc"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

run_real_input_town_move_diag() {
    local name="real_input_town_move_diag"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local -a stage_names=(
        "loop_top"
        "after_input_get_command"
        "before_player_try_move"
        "after_map_ptr_setup"
        "after_map_read"
        "before_walkable"
        "after_walkable"
        "before_occupied_read"
        "after_occupied_read"
        "move_success"
        "after_player_try_move"
        "after_trap_check"
        "after_turn_post_action"
        "before_status_draw"
        "after_status_draw"
    )
    local -a stage_labels=(
        "c128_town_move_diag_loop_top"
        "c128_town_move_diag_after_input_get_command"
        "c128_town_move_diag_before_player_try_move"
        "c128_town_move_diag_after_map_ptr_setup"
        "c128_town_move_diag_after_map_read"
        "c128_town_move_diag_before_walkable"
        "c128_town_move_diag_after_walkable"
        "c128_town_move_diag_before_occupied_read"
        "c128_town_move_diag_after_occupied_read"
        "c128_town_move_diag_move_success"
        "c128_town_move_diag_after_player_try_move"
        "c128_town_move_diag_after_trap_check"
        "c128_town_move_diag_after_turn_post_action"
        "c128_town_move_diag_before_status_draw"
        "c128_town_move_diag_after_status_draw"
    )
    local -a stage_addrs=()
    local idx
    for idx in "${!stage_labels[@]}"; do
        local addr
        addr=$(awk "/\\.${stage_labels[$idx]}\$/ { split(\$2,a,\":\"); print toupper(a[2]); exit }" "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${stage_labels[$idx]} in ../../../build/test/c128/main.vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        stage_addrs+=("$addr")
    done

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"
    {
        c128_key_feed_cmds $'NA\rABOT\rA L'
        for idx in "${!stage_addrs[@]}"; do
            echo "break \$${stage_addrs[$idx]}"
        done
        for idx in "${!stage_addrs[@]}"; do
            echo "g"
        done
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        echo "FAIL (jam during real-input town move diag)"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local last_stage="boot"
    for idx in "${!stage_names[@]}"; do
        if ! boot_log_has_stop_at "$log_file" "${stage_addrs[$idx]}"; then
            echo "FAIL (did not reach stage: ${stage_names[$idx]}; last reached: $last_stage; vice_rc=$vice_rc)"
            tail -20 "$log_file" | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        last_stage="${stage_names[$idx]}"
    done

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_real_boot_crash_harness() {
    local name="real_boot_crash_harness"
    echo -n "  $name: "

    build_real_boot_diag_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local c128_diag_fail
    c128_diag_fail=$(awk '/\.c128_diag_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${c128_diag_fail:-}" ]; then
        echo "FAIL (missing c128_diag_fail_sym in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    local -a diag_stage_breaks=()
    while IFS= read -r addr; do
        [ -n "$addr" ] && diag_stage_breaks+=("$addr")
    done < <(awk '/\.c128_diag_fail_sym$|\.c128_diag_fail_default$/ { split($2,a,":"); print toupper(a[2]); }' "$main_vs" | sort -u)
    if [ "${#diag_stage_breaks[@]}" -eq 0 ]; then
        echo "FAIL (missing diag fail trap symbol in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_realdiag.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    local stage_addr
    stage_addr=$(awk '/\.c128_stack_guard_stage$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    {
        c128_key_feed_cmds $'NA\rABOT\rA L>'
        local addr
        for addr in "${diag_stage_breaks[@]}"; do
            echo "break \$${addr}"
        done
        echo "g"
        boot_diag_dump_cmds "$stage_addr"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 520000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    local addr
    for addr in "${diag_stage_breaks[@]}"; do
        if boot_log_has_stop_at "$log_file" "$addr"; then
            echo "FAIL (captured diag guard failure at \$${addr})"
            boot_log_report_crash_context "$log_file"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_overlay_data_transition_smoke() {
    local name="overlay_data_transition_smoke"
    echo -n "  $name: "

    build_overlay_transition_diag_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local pass_addr
    pass_addr=$(awk '/\.c128_overlay_transition_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing c128_overlay_transition_pass_sym in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local -a diag_stage_breaks=()
    while IFS= read -r addr; do
        [ -n "$addr" ] && diag_stage_breaks+=("$addr")
    done < <(awk '/\.c128_diag_fail_sym$|\.c128_diag_fail_default$/ { split($2,a,":"); print toupper(a[2]); }' "$main_vs" | sort -u)

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_overlaydiag.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    local stage_addr
    stage_addr=$(awk '/\.c128_stack_guard_stage$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    {
        local addr
        for addr in "${diag_stage_breaks[@]}"; do
            echo "break \$${addr}"
        done
        echo "until \$${pass_addr}"
        echo "g"
        boot_diag_dump_cmds "$stage_addr"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 420000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    local addr
    for addr in "${diag_stage_breaks[@]}"; do
        if boot_log_has_stop_at "$log_file" "$addr"; then
            echo "FAIL (captured overlay/data transition diag failure at \$${addr})"
            boot_log_report_crash_context "$log_file"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "$pass_addr"; then
        boot_log_report_failure "did not complete overlay/data transition to title menu" "$log_file" "c128_overlay_transition_pass_sym" "$pass_addr" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_cache_survival_smoke() {
    local name="cache_survival_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_enter sheet_begin main_loop_addr cache_start cache_hi mmu_common
    local ovl_name_len df_found_addr cur_ovl_addr disk_load_addr load_fail_addr
    local tramp_pick_addr common_end_addr cache_failed_addr
    title_enter=$(awk '/\.title_enter_menu$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    sheet_begin=$(awk '/\.hal_platform_character_sheet_begin$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    main_loop_addr=$(awk '/\.main_loop$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    cache_start=$(awk '/\.c128_cache_enabled$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    cache_hi=$(awk '/\.c128_cache_overlay_bits_hi$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    mmu_common=$(awk '/\.mmu_common_irq$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    ovl_name_len=$(awk '/\.hal_storage_overlay_name_len$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    df_found_addr=$(awk '/\.df_found$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    cur_ovl_addr=$(awk '/\.current_overlay$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    disk_load_addr=$(awk '/\.overlay_load_disk$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    load_fail_addr=$(awk '/\.runtime_load_failed$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    tramp_pick_addr=$(awk '/\.tramp_door_pick_roll$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    common_end_addr=$(awk '/\.runtime_common_data_end$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    cache_failed_addr=$(awk '/\.c128_cache_failed$/ { split($2,a,":"); print tolower(a[2]); exit }' "$main_vs")
    if [ -z "${title_enter:-}" ] || [ -z "${sheet_begin:-}" ] || [ -z "${main_loop_addr:-}" ] || \
       [ -z "${cache_start:-}" ] || [ -z "${cache_hi:-}" ] || [ -z "${mmu_common:-}" ] || \
       [ -z "${ovl_name_len:-}" ] || [ -z "${df_found_addr:-}" ] || [ -z "${cur_ovl_addr:-}" ] || \
       [ -z "${disk_load_addr:-}" ] || [ -z "${load_fail_addr:-}" ] || \
       [ -z "${tramp_pick_addr:-}" ] || [ -z "${common_end_addr:-}" ] || \
       [ -z "${cache_failed_addr:-}" ]; then
        echo "FAIL (missing cache-survival monitor symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local stub_dec stub_base stub_ret disarm_len_addr mmu_common_end
    local tramp_dec tramp_lo tramp_hi
    stub_dec=$((16#$common_end_addr))
    if [ $((stub_dec + 4)) -gt $((16#1000)) ]; then
        echo "FAIL (runtime_common_data_end=$common_end_addr leaves <4 bytes below \$1000)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    stub_base=$(printf '%04x' "$stub_dec")
    stub_ret=$(printf '%04x' $((stub_dec + 3)))
    disarm_len_addr=$(printf '%04x' $((16#$ovl_name_len + 7)))
    mmu_common_end=$(printf '%04x' $((16#$mmu_common + 7)))
    tramp_dec=$((16#$tramp_pick_addr))
    tramp_lo=$(printf '%02x' $((tramp_dec & 255)))
    tramp_hi=$(printf '%02x' $(((tramp_dec >> 8) & 255)))

    local abs_d71
    abs_d71="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file log_file check_log
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    check_log="$(test128_tmp_file "test128_${name}_check.log")"
    : > "$log_file"

    {
        echo "bank ram01"
        echo "> fe02 08"
        echo "bank cpu"
        echo "break \$${title_enter}"
        echo "g"
        echo "del"
        echo "m ${mmu_common} ${mmu_common_end}"
        echo "bank ram01"
        echo "m 7e60 7e67"
        echo "m a000 a007"
        echo "m b000 b007"
        echo "m c000 c007"
        echo "m e000 e007"
        echo "m 9d00 9d07"
        echo "bank cpu"
        c128_key_feed_cmds $'NA\rABOT\rB'
        echo "break \$${sheet_begin}"
        echo "g"
        echo "del"
        c128_key_feed_cmds $' '
        echo "break \$${sheet_begin}"
        echo "break \$${main_loop_addr}"
        echo "g"
        echo "del"
        echo "m ${cache_start} ${cache_hi}"
        echo "m ${mmu_common} ${mmu_common_end}"
        echo "bank ram01"
        echo "m 7e60 7e67"
        echo "m a000 a007"
        echo "m b000 b007"
        echo "m c000 c007"
        echo "m e000 e007"
        echo "m 9d00 9d07"
        echo "bank cpu"
        echo "> ${disarm_len_addr} 00"
        echo "> ${df_found_addr} 7f"
        echo "> ${stub_base} 20 ${tramp_lo} ${tramp_hi} ea"
        echo "break \$${disk_load_addr}"
        echo "break \$${load_fail_addr}"
        echo "break \$${stub_ret}"
        echo "r pc=${stub_base}"
        echo "g"
        echo "r"
        echo "m ${cur_ovl_addr} ${cur_ovl_addr}"
        echo "m ${cache_failed_addr} ${cache_failed_addr}"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d71" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! python3 -B "$REPO_ROOT/tools/c128_cache_survival_check.py" "$main_vs" "$log_file" >"$check_log" 2>&1; then
        echo "FAIL ($(head -n 1 "$check_log"))"
        echo "    vice_rc=$vice_rc log=$log_file"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_memory128_256k() {
    local name="memory128_256k"
    echo -n "  $name: "

    local sym_dir="$REPO_ROOT/build/test/c128/sym_256k"
    mkdir -p "$sym_dir"
    local prg_file="$sym_dir/test_memory128_256k.prg"
    local asm_log
    asm_log="$(test128_tmp_file "test128_${name}_asm.log")"
    if ! "$REPO_ROOT/tools/kickass_java.sh" -jar "$KICKASS" tests/test_memory128.s -o "$prg_file" \
            -symbolfiledir "$sym_dir" \
            -libdir "$REPO_ROOT/core/6502" \
            -libdir "$REPO_ROOT/platforms/commodore/common" \
            -libdir "$REPO_ROOT/platforms/commodore" \
            -afo -libdir ../c64 -define C128 -define C128_TEST_EXPECT_256K -vicesymbols :OVL_OUT=../../../build/test/c128 >"$asm_log" 2>&1; then
        echo "FAIL (assembly error)"
        tail -20 "$asm_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    local vs_file="$sym_dir/test_memory128_256k.vs"
    [ -f "$vs_file" ] || vs_file="$sym_dir/test_memory128.vs"

    local abs_prg pass_addr start_addr fail_addr
    abs_prg="$(cd "$(dirname "$prg_file")" && pwd)/$(basename "$prg_file")"
    pass_addr=$(normalize_monitor_addr "$(awk '/\.test_pass$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs_file")")
    start_addr=$(normalize_monitor_addr "$(awk '/\.test_start$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs_file")")
    fail_addr=$(normalize_monitor_addr "$(awk '/\.test_fail$/ { split($2,a,":"); print toupper(a[2]); exit }' "$vs_file")")

    local mon_file log_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"
    {
        echo "f 0000 00FF 00"
        echo "> FF00 3E"
        echo "> D506 07"
        echo "load \"${abs_prg}\" 0"
        echo "break \$${fail_addr}"
        echo "r sp=ff"
        echo "r pc=\$${start_addr}"
        echo "until \$${pass_addr}"
        echo "quit"
    } > "$mon_file"

    c128_run_with_unit_timeout "$log_file" "$(c128_exit_png)" \
        "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB -c128fullbanks +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -initbreak ready \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 20000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1

    if [ "$UNIT_TIMED_OUT" -ne 0 ]; then
        echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "$pass_addr"; then
        echo "FAIL (did not reach test_pass under -c128fullbanks)"
        tail -20 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if [ "$UNIT_RETRIED" -ne 0 ]; then
        echo "PASS [retry]"
    else
        echo "PASS"
    fi
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_c128_256k_cache_smoke() {
    local name="c128_256k_cache_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local check_log
    check_log="$(test128_tmp_file "test128_${name}_check.log")"
    if ! python3 -B - "$REPO_ROOT" "$VICE" "${C1541:-c1541}" >"$check_log" 2>&1 <<'PY'
import argparse
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
vice_bin = sys.argv[2]
c1541_bin = sys.argv[3]

sys.path.insert(0, str(repo_root / "platforms/commodore/c128"))
import test_cartridge as tc  # noqa: E402
import catalog_disk  # noqa: E402
import make_c128_md128  # noqa: E402

build_dir = repo_root / "build/test/c128"
args = argparse.Namespace(
    crt=None,
    bin=None,
    symbols=build_dir / "main.sym",
    disk_image=build_dir / "moria128.d71",
    disk_symbols=build_dir / "main.sym",
    vice=vice_bin,
    c1541=c1541_bin,
    output=build_dir / "256k-smoke",
    ntsc=False,
)
tc.prepare_run(args)
save_d71 = tc.blank_d71(args, "blank-save-256k")
exp = tc.Experiment(args, name="disk-256k-zero-swap", disk_build=True, fullbanks=True)
try:
    assert exp.memory(exp.sym["c128_ram_256k"], 1) == b"\x01", "c128_ram_256k != 1"
    assert exp.memory(exp.sym["c128_cache_overlay_bits"], 1) == b"\xff", "expected all 8 low overlays cached"
    assert exp.memory(exp.sym["c128_cache_overlay_bits_hi"], 1) == b"\x0f", "expected all 4 high overlays cached"
    assert exp.memory(exp.sym["c128_bank2_flags"], 1) == b"\x07", "expected PLAY+PERSIST+LEGALUI cached in Bank 2"
    assert exp.memory(exp.sym["c128_load_progress_total"], 1) == b"\x1a", "expected 26 preload files on 256KB"
    assert exp.memory(exp.sym["c128_load_progress_count"], 1) == b"\x1a", "expected 26/26 loaded on 256KB"
    exp.vdc_has("C128  KERNAL R1  256KB")

    exp.key("A")
    exp.until(exp.sym["legal_menu_wait"])
    exp.key("3")
    exp.until(exp.sym["legal_sysinfo_wait"])
    exp.vdc_has("256KB (4x64KB Banks)")
    exp.key(" ")
    exp.until(exp.sym["legal_menu_wait"])
    exp.key("Q")
    exp.until(exp.sym["title_menu_loop"])

    # Remove Program Disk from Drive 8 and insert blank Save Disk.
    exp.cmd("detach 8")
    exp.cmd('resourceset "AttachDevice8d0Readonly" "0"')
    exp.cmd(f'attach "{save_d71.resolve()}" 8')
    exp.forbidden.update({
        exp.sym["overlay_load_disk"],
        exp.sym["c128_require_program_media"],
        exp.sym["disk_prompt_game"],
    })

    # Setup single-drive save disk (128.PERSIST from Bank 2, zero Program Disk).
    tc.setup_disk(exp, initialize=True, disk_build=False, drive=8)
    # Create character (OVL_STARTUP + OVL_CHEST + OVL_DUNGEON_GEN + Bank 2 PLAY).
    tc.create_character(exp)
    # In-game Shift+V (LEGALUI from Bank 2, zero disk).
    exp.key(b"\xd6")
    exp.until(exp.sym["legal_sysinfo_wait"])
    exp.vdc_has("256KB (4x64KB Banks)")
    exp.key(" ")
    exp.until(exp.sym["main_loop"])
    # Save game with live Play-tail byte ($C100-$CFFF) and resident gameplay timers/flags.
    exp.write(exp.sym["eff_fear_timer"], b"\x07")
    exp.write(exp.sym["light_tick_counter"], b"\x0b")
    exp.write(exp.sym["wizard_wall_walk_enabled"], b"\x01")
    exp.write(exp.sym["wizard_target_depth"], b"\x2a")
    saved = tc.save_character(exp)
    assert exp.memory(exp.sym["eff_fear_timer"], 1) == b"\x07", "eff_fear_timer clobbered across save"
    assert exp.memory(exp.sym["wizard_target_depth"], 1) == b"\x2a", "Bank 2 PERSIST copy clobbered $C100-$CFFF Play tail"

    # Wait until save completes c128_modal_require_play -> main_loop, verify resident timers survived Bank 2 restore.
    paused = exp.until(exp.sym["hal_input_get_key"], alternatives=(exp.sym["input_get_key_fast"],))
    assert exp.memory(exp.sym["eff_fear_timer"], 1) == b"\x07", "eff_fear_timer lost after post-save PLAY restore"
    assert exp.memory(exp.sym["light_tick_counter"], 1) == b"\x0b", "light_tick_counter lost after post-save PLAY restore"
    assert exp.memory(exp.sym["wizard_wall_walk_enabled"], 1) == b"\x01", "wizard_wall_walk_enabled lost after post-save PLAY restore"
    # Quit to Title and reload from Save Disk with zero Program Disk swaps.
    exp.cmd(f"r pc={paused:04x}")
    exp.key(b"\xd1")
    exp.key("Y")
    exp.until(exp.sym["title_menu_loop"])
    tc.load_character(exp, saved)
    assert exp.memory(exp.sym["eff_fear_timer"], 1) == b"\x07", "eff_fear_timer lost across save/load"

    # Simulate game-over score + death screen -> title return with Save Disk still active.
    exp.until(exp.sym["hal_input_get_key"], alternatives=(exp.sym["input_get_key_fast"],))
    exp.until(exp.sym["input_get_modal_dismiss_key"], start=exp.sym["game_over_finish"])
    exp.key(" ")
    exp.until(exp.sym["title_menu_loop"])
    assert exp.memory(exp.sym["c128_media_state"], 1) == b"\x02", "c128_media_state poisoned after game_over"
finally:
    exp.close()

exp2 = tc.Experiment(args, name="disk-256k-overlays", disk_build=True, fullbanks=True)
try:
    exp2.cmd("detach 8")
    exp2.forbidden.update({
        exp2.sym["overlay_load_disk"],
        exp2.sym["c128_require_program_media"],
        exp2.sym["disk_prompt_game"],
    })
    # Verify all 12 overlays (including Bank 2 MODAL_MISC, START, CHEST, HOME, STORAGE) load without disk.
    ovl_consts = catalog_disk.consts(repo_root / "platforms/commodore/common/overlay.s")
    for symbol, ovl_name in make_c128_md128.OVERLAYS:
        exp2.call_overlay_load(ovl_consts["OVL_" + symbol])
        expected = (build_dir / f"ovl.{ovl_name}").read_bytes()[2:]
        assert exp2.memory(0xE000, len(expected)) == expected, ovl_name
finally:
    exp2.close()
PY
    then
        echo "FAIL ($(tail -n 1 "$check_log"))"
        tail -20 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_hot_path_zero_disk_smoke() {
    local name="hot_path_zero_disk_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local abs_d71 mon_file log_file check_log
    abs_d71="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    check_log="$(test128_tmp_file "test128_${name}_check.log")"
    : > "$log_file"

    if ! python3 -B - "$main_vs" "$mon_file" >"$check_log" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path("../../../tools").resolve()))
from item_ids import FI_EMPTY, ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER

EGO_DEFENDER = 6
vs_path, mon_path = Path(sys.argv[1]), Path(sys.argv[2])
syms = {}
for line in vs_path.read_text().splitlines():
    m = re.match(r"al\s+C:([0-9A-Fa-f]+)\s+\.([A-Za-z0-9_]+)$", line)
    if m:
        syms[m.group(2)] = int(m.group(1), 16)

required = [
    "title_enter_menu", "hal_platform_character_sheet_begin", "main_loop",
    "input_key_wait_strict", "input_key_wait_fast",
    "w_open", "w_load", "overlay_load_disk", "runtime_load_failed",
    "zp_player_x", "zp_player_y", "zp_player_hp_lo", "zp_player_mhp_lo",
    "zp_player_lvl", "zp_player_dlvl", "zp_view_x", "zp_view_y",
    "player_data", "monster_table", "room_count",
    "door_state_count", "door_state_x", "door_state_y", "door_state_val",
    "trap_count", "trap_x", "trap_y", "trap_type",
    "fi_item_id", "fi_x", "fi_y", "fi_qty", "fi_p1", "fi_meta",
    "fi_to_hit", "fi_to_dam", "fi_to_ac", "fi_meta_hi",
    "inv_item_id", "inv_ego",
]
missing = [k for k in required if k not in syms]
if missing:
    raise SystemExit(f"missing monitor symbols: {', '.join(missing)}")

strict_pc = syms["input_key_wait_strict"]
fast_pc = syms["input_key_wait_fast"]
exit_pc = strict_pc + 2

def feed_ascii(chars: str) -> list[str]:
    out = [f"break ${strict_pc:04X}", f"break ${fast_pc:04X}"]
    for ch in chars:
        out.extend(["g", f"r a=${ord(ch):02x}", f"r pc=${exit_pc:04X}"])
    out.append("del")
    return out

def feed_hex(hex_bytes: list[int]) -> list[str]:
    out = []
    for b in hex_bytes:
        out.extend(["g", f"r a=${b:02x}", f"r pc=${exit_pc:04X}"])
    return out

p_data = syms["player_data"]
m_tab = syms["monster_table"]
fi_id = syms["fi_item_id"]

lines = [
    "bank ram01",
    "> fe02 08",
    "bank cpu",
    f"break ${syms['title_enter_menu']:04X}",
    "g",
    "del",
    *feed_ascii("NA\rABOT\rB"),
    f"break ${syms['hal_platform_character_sheet_begin']:04X}",
    "g",
    "del",
    *feed_ascii(" "),
    f"break ${syms['main_loop']:04X}",
    "g",
    "del",
    # Clear town NPCs so town down-stairs at (32, 18) is unobstructed, then descend '>' to DL 1.
    f"f {m_tab:04x} {m_tab + 383:04x} ff",
    *feed_ascii("L>"),
    f"break ${syms['main_loop']:04X}",
    "g",
    "del",
    # Stage deterministic East corridor at y=20 (Bank 1 $4000 + 20*198 = $4F78) on live DL 1:
    f"f {m_tab:04x} {m_tab + 383:04x} ff",
    f"> {syms['room_count']:04x} 00",
    "bank ram01",
    "f 4ebb 4ecc 14",
    "f 5047 5058 14",
    "> 4f81 14",
    "f 4f82 4f91 04",
    "> 4f92 14",
    "> 4f8b 84",
    "> 4f8d 84",
    "> 4f90 06",
    "bank cpu",
    f"> {syms['zp_player_x']:04x} 0b",
    f"> {syms['zp_player_y']:04x} 14",
    f"> {syms['zp_view_x']:04x} 00",
    f"> {syms['zp_view_y']:04x} 0b",
    f"> {syms['zp_player_hp_lo']:04x} 64 00",
    f"> {syms['zp_player_mhp_lo']:04x} 64 00",
    f"> {syms['zp_player_lvl']:04x} 28",
    f"> {p_data + 19:04x} 28",
    f"> {p_data + 28:04x} 76",
    f"> {p_data + 30:04x} 76",
    f"> {p_data + 33:04x} 64 00 64 00",
    f"> {syms['door_state_count']:04x} 01",
    f"> {syms['door_state_x']:04x} 15",
    f"> {syms['door_state_y']:04x} 14",
    f"> {syms['door_state_val']:04x} 01",
    f"> {syms['trap_count']:04x} 01",
    f"> {syms['trap_x']:04x} 17",
    f"> {syms['trap_y']:04x} 14",
    f"> {syms['trap_type']:04x} 00",
    f"f {fi_id:04x} {fi_id + 41:04x} {FI_EMPTY:02x}",
    f"> {fi_id:04x} {ITEM_SLOT_DAGGER:02x}",
    f"> {syms['fi_x']:04x} 18",
    f"> {syms['fi_y']:04x} 14",
    f"> {syms['fi_qty']:04x} 01",
    f"> {syms['fi_p1']:04x} 00",
    f"> {syms['fi_meta']:04x} 01",
    f"> {syms['fi_to_hit']:04x} 02",
    f"> {syms['fi_to_dam']:04x} 03",
    f"> {syms['fi_to_ac']:04x} 00",
    f"> {syms['fi_meta_hi']:04x} {ITEM_PAGE_DAGGER | EGO_DEFENDER:02x}",
    f"> {syms['inv_item_id'] + 21:04x} {FI_EMPTY:02x}",
    # Sentinel read of $FF00 to mark start of zero-disk hot-path gauntlet in monitor log:
    "m ff00 ff00",
    f"break ${syms['w_open']:04X}",
    f"break ${syms['w_load']:04X}",
    f"break ${syms['overlay_load_disk']:04X}",
    f"break ${syms['runtime_load_failed']:04X}",
    f"break ${strict_pc:04X}",
    f"break ${fast_pc:04X}",
    # 1. Normal moves: 'l' (11->12), 'l' (12->13)
    # 2. Shift+L ($CC) corridor run: (13->18, stops before plain door at 19)
    # 3. Plain door 'o'+'l' open, 'c'+'l' close, 'o'+'l' re-open, 'l','l' step to (20,20)
    # 4. Locked door at (21,20): 'o'+'l' pick & open (door_pick_roll), 'l','l' step to (22,20)
    # 5. Trap at (23,20): 'l' step onto pit trap (trap_trigger)
    # 6. Non-gold ego item at (24,20): 'l' step onto item + 'g' pickup!
    *feed_hex([
        0x4c, 0x4c,
        0xcc,
    ]),
    # Verify Shift+L ran all 5 corridor tiles (13 -> 18) and stopped before closed door at 19:
    "g",
    f"m {syms['zp_player_x']:04x} {syms['zp_player_y']:04x}",
    f"r a=$4f",
    f"r pc=${exit_pc:04X}",
    *feed_hex([
        0x4c, 0x43, 0x4c, 0x4f, 0x4c, 0x4c, 0x4c,
        0x4f, 0x4c, 0x20, 0x4c, 0x4c,
        0x4c,
        0x4c, 0x47,
    ]),
    # Wait for 'g' pickup turn to finish back at input_key_wait_strict/fast, while keeping w_open/w_load breakpoints armed!
    "g",
    "del",
    f"m {syms['zp_player_x']:04x} {syms['zp_player_dlvl']:04x}",
    f"m {syms['door_state_count']:04x} {syms['door_state_count']:04x}",
    f"m {fi_id:04x} {fi_id:04x}",
    f"m {syms['inv_item_id']:04x} {syms['inv_item_id'] + 21:04x}",
    f"m {syms['inv_ego']:04x} {syms['inv_ego'] + 21:04x}",
    "bank ram01",
    "m 4f8b 4f90",
    "m dcb8 df37",
    "bank cpu",
    "quit",
]
mon_path.write_text("\n".join(lines) + "\n")
PY
    then
        echo "FAIL ($(head -n 1 "$check_log"))"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d71" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! python3 -B - "$main_vs" "$log_file" >"$check_log" 2>&1 <<'PY'
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path("../../../tools").resolve()))
from item_ids import FI_EMPTY, ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER

EGO_DEFENDER = 6
vs_path, log_path = Path(sys.argv[1]), Path(sys.argv[2])
syms = {}
for line in vs_path.read_text().splitlines():
    m = re.match(r"al\s+C:([0-9A-Fa-f]+)\s+\.([A-Za-z0-9_]+)$", line)
    if m:
        syms[m.group(2)] = int(m.group(1), 16)

log = log_path.read_text(errors="replace")
marker = re.search(r">C:ff00\b", log, re.IGNORECASE)
if not marker:
    raise SystemExit("did not reach DL 1 hot-path gauntlet start")

gauntlet_log = log[marker.end():]
forbidden = {
    syms["w_open"]: "w_open",
    syms["w_load"]: "w_load",
    syms["overlay_load_disk"]: "overlay_load_disk",
    syms["runtime_load_failed"]: "runtime_load_failed",
}
for m in re.finditer(r"Stop on\s+exec\s+([0-9A-Fa-f]{4})", gauntlet_log):
    pc = int(m.group(1), 16)
    if pc in forbidden:
        raise SystemExit(f"floppy/disk routine {forbidden[pc]} (${pc:04X}) executed during hot-path gauntlet")

mem: dict[tuple[str, int], int] = {}
for line in gauntlet_log.splitlines():
    m = re.match(r">([A-Za-z0-9_]+):([0-9a-fA-F]{4})\s+((?:[0-9a-fA-F]{2}\s*)+)", line)
    if m:
        btag = m.group(1)
        base = int(m.group(2), 16)
        vals = [int(x, 16) for x in m.group(3).split()[:16]]
        for idx, v in enumerate(vals):
            mem[(btag, base + idx)] = v

def cbyte(addr: int) -> int:
    if ("C", addr) not in mem:
        raise SystemExit(f"missing CPU dump byte at ${addr:04X}")
    return mem[("C", addr)]

def r1byte(addr: int) -> int:
    for tag in ("1", "ram01", "C"):
        if (tag, addr) in mem:
            return mem[(tag, addr)]
    for (_tag, a), val in mem.items():
        if a == addr:
            return val
    raise SystemExit(f"missing Bank 1 dump byte at ${addr:04X}")

# First zp_player_x dump is right after Shift+L corridor run (expected x=18, y=20):
first_pos = re.search(rf">C:0*{syms['zp_player_x']:02x}\s+([0-9a-fA-F]{{2}})\s+([0-9a-fA-F]{{2}})", gauntlet_log, re.IGNORECASE)
if not first_pos or (int(first_pos.group(1), 16), int(first_pos.group(2), 16)) != (18, 20):
    got = (int(first_pos.group(1), 16), int(first_pos.group(2), 16)) if first_pos else None
    raise SystemExit(f"Shift+L corridor run did not stop at (18,20): got {got}")

px = cbyte(syms["zp_player_x"])
py = cbyte(syms["zp_player_y"])
hp = cbyte(syms["zp_player_hp_lo"])
dlvl = cbyte(syms["zp_player_dlvl"])
if (dlvl, px, py) != (1, 24, 20):
    raise SystemExit(f"unexpected end player state dlvl={dlvl} pos=({px},{py}), expected dlvl=1 pos=(24,20)")
if not (0 < hp < 100):
    raise SystemExit(f"pit trap did not apply expected non-lethal damage: hp={hp}")

if cbyte(syms["door_state_count"]) != 0:
    raise SystemExit(f"locked door was not unlocked by door_pick_roll: door_state_count={cbyte(syms['door_state_count'])}")
if (r1byte(0x4f8b) & 0xf0) != 0x70:
    raise SystemExit(f"plain door at (19,20) not open: tile=${r1byte(0x4f8b):02X}")
if (r1byte(0x4f8d) & 0xf0) != 0x70:
    raise SystemExit(f"locked door at (21,20) not open: tile=${r1byte(0x4f8d):02X}")
if (r1byte(0x4f8f) & 0xf0) != 0xe0:
    raise SystemExit(f"floor trap at (23,20) not revealed/triggered: tile=${r1byte(0x4f8f):02X}")
if (r1byte(0x4f90) & 0x02) != 0x00 or cbyte(syms["fi_item_id"]) != FI_EMPTY:
    raise SystemExit(f"floor item at (24,20) not picked up: tile=${r1byte(0x4f90):02X} fi0=${cbyte(syms['fi_item_id']):02X}")

picked = any(
    cbyte(syms["inv_item_id"] + i) == ITEM_SLOT_DAGGER
    and cbyte(syms["inv_ego"] + i) == (ITEM_PAGE_DAGGER | EGO_DEFENDER)
    for i in range(22)
)
if not picked:
    raise SystemExit("picked ego Dagger (Defender) not found in carried inventory")

hist_bytes = bytes(r1byte(a) for a in range(0xdcb8, 0xdf38))
def sc_to_ascii(b: int) -> str:
    if 1 <= b <= 26:
        return chr(ord("a") + b - 1)
    if 0x41 <= b <= 0x5a:
        return chr(b)
    if 0x20 <= b <= 0x3f:
        return chr(b)
    return " "
hist_text = "".join(sc_to_ascii(b) for b in hist_bytes).lower()
if "dagger" not in hist_text and "sword" not in hist_text:
    raise SystemExit(f"VDC ITEM.CAT decoded weapon name missing from msg_history: {hist_text!r}")
PY
    then
        echo "FAIL ($(head -n 1 "$check_log"))"
        echo "    vice_rc=$vice_rc log=$log_file"
        tail -25 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_dungeon_attack_stability_smoke() {
    local name="dungeon_attack_stability_smoke"
    echo -n "  $name: "

    build_real_boot_diag_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local player_attack monster_attack
    player_attack=$(awk '/\.player_attack_monster$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    monster_attack=$(awk '/\.monster_attack_player$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${player_attack:-}" ] || [ -z "${monster_attack:-}" ]; then
        echo "FAIL (missing combat symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_realdiag.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rA L>L'
        echo "until \$${player_attack}"
        echo "g"
        boot_diag_dump_cmds
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 620000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if boot_log_has_crash "$log_file"; then
        echo "FAIL (captured stop)"
        boot_log_report_crash_context "$log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "${player_attack}"; then
        boot_log_report_failure "did not reach player_attack_monster in dungeon attack flow" "$log_file" "player_attack_monster" "$player_attack" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_death_overlay_smoke() {
    local name="death_overlay_smoke"
    echo -n "  $name: "

    build_death_overlay_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local score_death_screen
    score_death_screen=$(awk '/\.score_death_screen$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${score_death_screen:-}" ]; then
        echo "FAIL (missing death-flow symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_death.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rA  Q'    # dismiss summary, -more-; Q = Disk Setup back
        c128_overlay_break "${score_death_screen}" 3
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 240000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${score_death_screen}"; then
        boot_log_report_failure "did not reach score_death_screen via death overlay flow" "$log_file" "score_death_screen" "$score_death_screen" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during death overlay flow" "$log_file" "score_death_screen" "$score_death_screen" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_restart_to_title_smoke() {
    local name="restart_to_title_smoke"
    echo -n "  $name: "

    build_death_overlay_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local title_show_sysinfo
    title_show_sysinfo=$(awk '/\.title_show_sysinfo$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${title_show_sysinfo:-}" ]; then
        echo "FAIL (missing title_show_sysinfo in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_death.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        c128_key_feed_cmds $'NA\rABOT\rA  Q '    # dismiss summary, -more-; Q = Disk Setup back; dismiss death screen
        echo "until \$${title_show_sysinfo}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 420000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${title_show_sysinfo}"; then
        boot_log_report_failure "did not return to title_show_sysinfo after restart flow" "$log_file" "title_show_sysinfo" "$title_show_sysinfo" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam during restart-to-title flow" "$log_file" "title_show_sysinfo" "$title_show_sysinfo" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_catalog_spawn_smoke() {
    local name="catalog_spawn_smoke"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs" sym
    local item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi
    for sym in item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi; do
        printf -v "$sym" '%s' "$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")"
        if [ -z "${!sym}" ]; then
            echo "FAIL (missing $sym in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d71"
    local mon_file log_file check_log
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    log_file="$(test128_tmp_file "test128_${name}.log")"
    check_log="$(test128_tmp_file "test128_${name}_check.log")"
    : > "$log_file"

    # New game, down to DL1; stop when its monsters are placed (item_spawn_level
    # follows monster_spawn_level), then dump the monster table, the species
    # table, cr_level and the name pointers (Bank 0), and the Bank 1 name pool.
    {
        echo "bank ram01"
        echo "> fe02 08"            # as boot_title_newgame_smoke: plant KERNAL_NESTING_DEPTH
        echo "bank cpu"
        c128_key_feed_cmds $'NA\rABOT\rA L>'
        echo "until \$${item_spawn_level}"
        printf 'm %s %04x\n' "$monster_table" $(( 16#$monster_table + 32 * 12 - 1 ))
        printf 'm %s %04x\n' "$cat_slot_id_lo" $(( 16#$cat_slot_id_lo + 63 ))
        printf 'm %s %04x\n' "$cr_level" $(( 16#$cr_level + 31 ))
        printf 'm %s %04x\n' "$cr_name_lo" $(( 16#$cr_name_lo + 31 ))
        printf 'm %s %04x\n' "$cr_name_hi" $(( 16#$cr_name_hi + 31 ))
        echo "bank ram01"
        echo "m 7a60 7e5f"
        echo "quit"
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${item_spawn_level}"; then
        boot_log_report_failure "did not reach DL1 monster placement" "$log_file" "item_spawn_level" "$item_spawn_level" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 tests/check_catalog128.py "$log_file" 7a60 >"$check_log" 2>&1; then
        echo "FAIL (catalog species check)"
        tail -3 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_overlay_partial_failure_smoke() {
    local name="overlay_partial_failure_smoke"
    echo -n "  $name: "

    build_overlay_partial_failure_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local store_enter overlay_load_disk c128_test_overlay_cache_fail
    store_enter=$(awk '/\.store_enter$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    overlay_load_disk=$(awk '/\.overlay_load_disk$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    c128_test_overlay_cache_fail=$(awk '/\.c128_test_overlay_cache_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${store_enter:-}" ] || [ -z "${overlay_load_disk:-}" ] || [ -z "${c128_test_overlay_cache_fail:-}" ]; then
        echo "FAIL (missing required symbols in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128_skipovl2.d64"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    local fail_lc
    : > "$log_file"
    fail_lc=$(echo "$c128_test_overlay_cache_fail" | tr '[:upper:]' '[:lower:]')

    {
        c128_key_feed_cmds $'NA\rABOT\rA KHHHHK'
        echo "break \$${c128_test_overlay_cache_fail}"
        echo "until \$${overlay_load_disk}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if grep -qiE "Stop on  exec ${fail_lc}" "$log_file"; then
        boot_log_report_failure "overlay partial-failure readiness isolation check failed" "$log_file" "c128_test_overlay_cache_fail" "$c128_test_overlay_cache_fail" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! boot_log_has_stop_at "$log_file" "${overlay_load_disk}"; then
        boot_log_report_failure "missing overlay preload did not fall back to overlay_load_disk" "$log_file" "overlay_load_disk" "$overlay_load_disk" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    : > "$log_file"
    {
        c128_key_feed_cmds $'NA\rABOT\rA KHHHHK'
        c128_overlay_break "${store_enter}" 2
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -autostart "$abs_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 320000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${store_enter}"; then
        boot_log_report_failure "missing overlay preload did not continue to store_enter" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "JAM\\|Invalid opcode" "$log_file"; then
        boot_log_report_failure "jam after missing-overlay fallback" "$log_file" "store_enter" "$store_enter" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_boot_diag_copy() {
    local name="boot_diag_copy"
    echo -n "  $name: "

    build_boot_assets || return

    local main_vs="../../../build/test/c128/main.vs"
    local entry_main
    entry_main=$(awk '/\.entry_main$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${entry_main:-}" ]; then
        echo "FAIL (missing entry_main in ../../../build/test/c128/main.vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local abs_d64 abs_diag_boot
    abs_d64="$(cd ../../../build/test/c128 && pwd)/moria128.d64"
    abs_diag_boot="$(cd ../../../build/test/c128 && pwd)/boot128.diag.prg"
    local mon_file
    mon_file="$(test128_tmp_file "test128_${name}.mon")"
    local log_file
    log_file="$(test128_tmp_file "test128_${name}.log")"
    : > "$log_file"

    {
        echo "attach \"${abs_d64}\" 8"
        echo "load \"${abs_diag_boot}\" 0"
        echo "r pc=1C0E"
        echo "break \$${entry_main}"
        echo "g"
        echo "quit"     # at the next stop: a stop after the last command waited forever
    } > "$mon_file"

    "$VICE" -config "$VICE_CONFIG" -default +saveres -VDC16KB +autostart-delay-random -exitscreenshot "$(c128_exit_png)" -console -nativemonitor -warp -80col -initbreak ready \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 120000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor >/dev/null 2>&1
    local vice_rc=$?

    if ! boot_log_has_stop_at "$log_file" "${entry_main}"; then
        boot_log_report_failure "did not reach entry_main" "$log_file" "entry_main" "$entry_main" "$vice_rc"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}

run_selected_suites() {
    run_named_suite vice_resource_contract128 run_vice_resource_contract128 || return 1
    run_named_suite c128_save_slot_overlay_guard run_c128_save_slot_overlay_guard_check || return 1
    run_named_suite main128_asm run_main_assembly_check || return 1
    run_named_suite c128_artifact_budget run_artifact_budget_check || return 1
    run_named_suite c128_symbol_placement run_symbol_placement_check || return 1
    run_named_suite c128_user_visible_string_guard run_user_visible_string_guard_check || return 1
    run_named_suite c128_prompt_irq_guard run_prompt_irq_guard_check || return 1
    run_named_suite c128_item_overlay_key_guard run_item_overlay_key_guard_check || return 1
    run_named_suite c128_input_run_guard run_input_run_guard_check || return 1
    run_named_suite c128_look_overlay_guard run_c128_look_overlay_guard_check || return 1
    run_named_suite c128_ref_hal_guard run_ref_hal_guard_check || return 1
    run_named_suite c128_save_load_guard run_save_load_guard_check || return 1
    run_named_suite c128_80col_layout_guard run_80col_layout_guard_check || return 1
    run_named_suite c128_item_catalog_guard run_c128_item_catalog_guard_check || return 1

    run_parallel_unit_tests || return 1
    run_named_suite memory128_256k run_memory128_256k || return 1

    run_named_suite media_drive8_attach_read_write run_media_drive8_attach_read_write || return 1
    run_named_suite media_drive9_attach_read_write run_media_drive9_attach_read_write || return 1
    run_named_suite media_drive10_11_device_probe --alias alternate_drive10_11_save_load_smoke run_media_drive10_11_device_probe || return 1

    run_named_suite boot_d64_smoke run_boot_d64_smoke || return 1

    run_named_suite boot_title_idle_smoke run_boot_title_idle_smoke || return 1
    run_named_suite title_art_smoke run_title_art_smoke || return 1
    run_named_suite marker_init_d64_smoke run_marker_init_d64_smoke || return 1
    run_named_suite c128_command_status_byte1_timeout_smoke run_c128_command_status_byte1_timeout_smoke || return 1
    run_named_suite boot_title_load_missing_savefile_smoke --alias missing_device_or_no_disk run_boot_title_load_missing_savefile_smoke || return 1
    run_named_suite boot_title_load_mounted_save_smoke run_boot_title_load_mounted_save_smoke || return 1
    run_named_suite dual_drive_load_then_save_no_program_prompt --alias save_existing_overwrite --alias boot_title_save_write_product_smoke run_boot_title_save_write_product_smoke || return 1
    run_named_suite retirement_royal_c128_smoke --alias retirement_flow_c128 run_retirement_royal_smoke || return 1
    run_named_suite change_save_drive_after_save --alias boot_title_change_save_drive_smoke --alias alternate_drive_change_smoke --alias alternate_drive_prompt_no_repeat run_boot_title_change_save_drive_smoke || return 1
    run_named_suite boot_title_save_media_fail_product_smoke --alias wrong_media_detection_selected_devices --alias write_protected_or_forced_write_error run_boot_title_save_media_fail_product_smoke || return 1
    run_named_suite single_drive_save_program_disk_rejected --alias boot_title_single_drive_save_wrong_media_smoke --alias wrong_media_recovery run_boot_title_single_drive_save_wrong_media_smoke || return 1
    run_named_suite single_drive_load_program_disk_rejected --alias boot_title_single_drive_load_wrong_media_smoke --alias wrong_media_recovery --alias wrong_media_detection_selected_devices run_boot_title_single_drive_load_wrong_media_smoke || return 1
    run_named_suite single_drive_corrupt_save_recovery_requires_program_disk --alias boot_title_single_drive_load_corrupt_smoke --alias corrupt_save_file run_boot_title_single_drive_load_corrupt_smoke || return 1
    run_named_suite prompt_sequence_no_repeat --alias boot_title_single_drive_load_return_smoke run_boot_title_single_drive_load_return_smoke || return 1
    run_named_suite load_then_save_new_empty_disk --alias boot_title_load_then_save_new_empty_smoke run_boot_title_load_then_save_new_empty_smoke || return 1
    run_named_suite title_disk_setup_single_drive_returns_program_prompt --alias boot_title_disk_setup_single_drive_return_smoke run_boot_title_disk_setup_single_drive_return_smoke || return 1
    run_named_suite new_save_empty_init_writes --alias boot_title_single_drive_fresh_save_smoke run_boot_title_single_drive_fresh_save_smoke || return 1
    run_named_suite new_save_empty_no_init_returns_setup --alias cancel_supported_prompts --alias boot_title_single_drive_fresh_save_no_init_smoke run_boot_title_single_drive_fresh_save_no_init_smoke || return 1
    run_named_suite vic40_blanked_boot_smoke run_vic40_blanked_boot_smoke || return 1
    run_named_suite new_key_stability_smoke run_new_key_stability_smoke || return 1
    run_named_suite boot_title_newgame_smoke run_boot_title_newgame_smoke || return 1
    run_named_suite load_initialized_save --alias boot_title_load_resume_smoke run_boot_title_load_resume_smoke || return 1
    run_named_suite boot_tier_transition_smoke run_boot_tier_transition_smoke || return 1
    run_named_suite catalog_spawn_smoke run_catalog_spawn_smoke || return 1
    run_named_suite town_overlay_smoke run_town_overlay_smoke || return 1
    run_named_suite town_overlay_female_smoke run_town_overlay_female_smoke || return 1
    run_named_suite town_overlay_state_smoke run_town_overlay_state_smoke || return 1
    run_named_suite scroll_p3_return_smoke run_scroll_p3_return_smoke || return 1
    run_named_suite scripted_summary_to_town_smoke run_scripted_summary_to_town_smoke || return 1
    run_named_suite scripted_spell_cast_smoke run_scripted_spell_cast_smoke || return 1
    run_named_suite scripted_book_overlay_smoke run_scripted_book_overlay_smoke || return 1
    run_named_suite scripted_spell_list_overlay_smoke run_scripted_spell_list_overlay_smoke || return 1
    run_named_suite scripted_spell_list_cancel_smoke run_scripted_spell_list_cancel_smoke || return 1
    run_named_suite scripted_prayer_cast_smoke run_scripted_prayer_cast_smoke || return 1
    run_named_suite chest_open_product_smoke128 run_chest_open_product_smoke128 || return 1
    run_named_suite exchange_product_smoke128 run_exchange_product_smoke128 || return 1
    run_named_suite real_input_town_move_diag run_real_input_town_move_diag || return 1
    run_named_suite real_boot_crash_harness run_real_boot_crash_harness || return 1
    run_named_suite overlay_data_transition_smoke run_overlay_data_transition_smoke || return 1
    run_named_suite cache_survival_smoke run_cache_survival_smoke || return 1
    run_named_suite c128_256k_cache_smoke run_c128_256k_cache_smoke || return 1
    run_named_suite hot_path_zero_disk_smoke run_hot_path_zero_disk_smoke || return 1
    run_named_suite dungeon_attack_stability_smoke run_dungeon_attack_stability_smoke || return 1
    run_named_suite death_overlay_smoke run_death_overlay_smoke || return 1
    run_named_suite restart_to_title_smoke run_restart_to_title_smoke || return 1
    run_named_suite overlay_partial_failure_smoke run_overlay_partial_failure_smoke || return 1
    run_named_suite boot_diag_copy run_boot_diag_copy || return 1
}

echo "=== Moria C128 Tests ==="
if [ -n "$TEST_PHASE" ]; then
    echo "  phase: $TEST_PHASE"
fi
if [ -n "$TEST_RERUN_FROM" ]; then
    echo "  rerun-from: $TEST_RERUN_FROM"
elif [ "$TEST_RERUN_LAST" != "0" ]; then
    echo "  rerun-last: ON"
fi
if [ -n "$TEST_RERUN_FROM" ] || [ "$TEST_RERUN_LAST" != "0" ]; then
    echo "  rerun-status: $TEST_RERUN_STATUS"
    if [ "$TEST_RERUN_ONLY_LATEST" != "0" ]; then
        echo "  rerun-only-latest: ON"
    fi
    if [ "$TEST_RERUN_INVERT" != "0" ]; then
        echo "  rerun-invert: ON"
    fi
    if [ "$TEST_RERUN_LIMIT" != "0" ]; then
        echo "  rerun-limit: $TEST_RERUN_LIMIT"
    fi
    if [ "$TEST_RERUN_STRIDE" != "1" ]; then
        echo "  rerun-stride: $TEST_RERUN_STRIDE"
    fi
    if [ "$TEST_RERUN_OFFSET" != "0" ]; then
        echo "  rerun-offset: $TEST_RERUN_OFFSET"
    fi
    if [ "$TEST_RERUN_SHUFFLE" != "0" ]; then
        echo "  rerun-shuffle: ON"
        echo "  rerun-seed: $TEST_RERUN_SEED"
    elif [ "$TEST_RERUN_ORDER" != "forward" ]; then
        echo "  rerun-order: $TEST_RERUN_ORDER"
    fi
fi
if [ "$TEST_DESCRIBE" != "0" ]; then
    echo "  describe: ON"
fi
if [ -n "$TEST_FILTER" ]; then
    echo "  filter: $TEST_FILTER"
fi
if [ -n "$TEST_SKIP" ]; then
    echo "  skip: $TEST_SKIP"
fi
if [ "$TEST_LIST" != "0" ]; then
    echo "  list-only: ON"
fi
if [ "$TEST_JOBS" = "auto" ]; then
    echo "  jobs: auto -> $TEST_JOBS_RESOLVED"
else
    echo "  jobs: $TEST_JOBS_RESOLVED"
fi
if [ "$TEST_TIMINGS" != "0" ]; then
    echo "  timings: ON"
fi
if [ -n "$TEST_SUMMARY" ]; then
    echo "  summary: $TEST_SUMMARY"
fi
if [ "$TEST_FAIL_FAST" != "0" ]; then
    echo "  fail-fast: ON"
fi
if [ "$TEST_REPEAT_RESOLVED" -gt 1 ] && [ "$TEST_LIST" = "0" ]; then
    echo "  repeat: $TEST_REPEAT_RESOLVED"
elif [ "$TEST_REPEAT_RESOLVED" -gt 1 ]; then
    echo "  repeat: $TEST_REPEAT_RESOLVED (list-only ignored)"
fi

if [ "$TEST_DESCRIBE" != "0" ]; then
    describe_phases
    exit 0
fi

if ! load_rerun_selection; then
    exit 1
fi
if [ -n "${TEST128_RERUN_SOURCE:-}" ]; then
    if [ "$TEST_RERUN_LAST" != "0" ] && [ -z "$TEST_RERUN_FROM" ]; then
        echo "  rerun-from: $TEST128_RERUN_SOURCE"
    fi
    if [ "$TEST_RERUN_INVERT" != "0" ]; then
        echo "  excluded rerun suites: $TEST128_RERUN_COUNT"
    else
        echo "  rerun suites: $TEST128_RERUN_COUNT"
    fi
fi

if [ "$TEST_LIST" != "0" ]; then
    run_selected_suites || exit 1
    echo "=== Selected: $TOTAL suites ==="
    exit 0
fi

stopped_early=0
repeat_idx=1
while [ "$repeat_idx" -le "$TEST_REPEAT_RESOLVED" ]; do
    TEST128_ITERATION="$repeat_idx"
    if [ "$TEST_REPEAT_RESOLVED" -gt 1 ]; then
        echo "--- Iteration $repeat_idx/$TEST_REPEAT_RESOLVED ---"
    fi
    if ! run_selected_suites; then
        stopped_early=1
        break
    fi
    repeat_idx=$((repeat_idx + 1))
done
echo "=== Results: $PASS passed, $FAIL failed (of $TOTAL suites) ==="
if [ "$stopped_early" -ne 0 ]; then
    echo "=== Stopped early after first failure ==="
fi
print_timing_summary
emit_test_summary

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
