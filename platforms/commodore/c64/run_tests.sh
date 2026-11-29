#!/bin/bash
# run_tests.sh — Assemble and run all Phase 1 tests in VICE headless
#
# Usage: ./run_tests.sh
# Requires: Kick Assembler, VICE (x64sc)

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
RUN_TESTS64_DIR="${RUN_TESTS64_DIR:-$REPO_ROOT/platforms/commodore/c64}"
export PYTHONDONTWRITEBYTECODE=1
TEST_UNIT_TIMEOUT="${TEST_UNIT_TIMEOUT:-30}"
TEST_UNIT_TIMEOUT_RETRIES="${TEST_UNIT_TIMEOUT_RETRIES:-1}"

# c64_break_cmd <addr>: a monitor breakpoint on game code. Code under the BASIC
# ROM ($A000-$BFFF) or KERNAL ROM ($E000-$FFFF) shares its address with ROM
# code, which runs at boot: stop only while the RAM is banked in (CPU port $01).
c64_break_cmd() {
    local addr="$1" value
    value=$((16#$addr))
    if [ "$value" -ge $((0xa000)) ] && [ "$value" -lt $((0xc000)) ]; then
        echo "break \$${addr} if (@cpu:\$0001 & \$03) != \$03"
    elif [ "$value" -ge $((0xe000)) ]; then
        echo "break \$${addr} if (@cpu:\$0001 & \$02) == \$00"
    else
        echo "break \$${addr}"
    fi
}

# c64_exit_screen_note <png>: name the screen VICE saved (-exitscreenshot) when a
# timed-out run hit its cycle limit.
c64_exit_screen_note() {
    if [ -s "$1" ]; then
        echo "    Screen: $1"
    fi
}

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
    else
        command java "$@"
    fi
}

mktemp() {
    if [ "$1" = "-t" ] && [ $# -eq 2 ]; then
        case "$2" in
            *XXXXXX*) command mktemp "$@" ;;
            *) command mktemp -t "${2}.XXXXXX" ;;
        esac
    else
        command mktemp "$@"
    fi
}

script() {
    if [ "$(uname -s)" = "Linux" ] && [ "$1" = "-q" ] && [ $# -ge 3 ] && [ "$2" != "-c" ]; then
        local log_path="$2"
        shift 2
        local cmd_str=""
        local arg
        for arg in "$@"; do
            cmd_str="${cmd_str} $(printf '%q' "$arg")"
        done
        command script -e -q -c "${cmd_str# }" "$log_path"
    else
        command script "$@"
    fi
}

cleanup() {
    rm -f ./*.prg ./*.sym ./*.vs tests/*.prg tests/*.sym tests/*.vs
    if [ -n "${TMPDIR:-}" ] && [ -d "$TMPDIR" ]; then
        rm -rf "$TMPDIR"
    fi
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
            detected=4
        fi
        printf '%s\n' "$detected"
        return
    fi

    if [[ "$requested" =~ ^[0-9]+$ ]] && [ "$requested" -ge 1 ]; then
        printf '%s\n' "$requested"
        return
    fi

    printf '4\n'
}

# Images with the monster catalog: MONSTER.IDX's sector table for where
# MONSTER.CAT1-4 landed on this image (tools/catalog_disk.py fix).
c1541_catalog() {
    "$C1541" "$@" || return
    local img="" prev="" arg
    for arg in "$@"; do
        [ "$prev" = "-attach" ] && img="$arg"
        prev="$arg"
    done
    [ -n "$img" ] && python3 -B "$REPO_ROOT/tools/catalog_disk.py" fix "$img" && python3 -B "$REPO_ROOT/tools/catalog_disk.py" item-fix "$img"
}

suite_selected() {
    local name="$1"
    [ -z "$TEST_FILTER" ] || [[ "$name" =~ $TEST_FILTER ]]
}

suite_selected_any() {
    local name
    for name in "$@"; do
        if [ -n "$name" ] && suite_selected "$name"; then
            return 0
        fi
    done
    return 1
}

c64_suite_dir() {
    local name="$1"
    local dir="$C64_TEST_OUT/$name"
    rm -rf "$dir"
    mkdir -p "$dir"
    printf '%s\n' "$dir"
}

c64_variant_defines() {
    local key="$1"
    case "$key" in
        spell) printf '%s\n' -define C64_TEST_SCRIPTED_SPELL ;;
        book_overlay) printf '%s\n' -define C64_TEST_SCRIPTED_BOOK_OVERLAY ;;
        scroll_selector) printf '%s\n' -define C64_TEST_SCRIPTED_SCROLL_SELECTOR ;;
        spell_list_overlay) printf '%s\n' -define C64_TEST_SCRIPTED_SPELL_LIST_OVERLAY ;;
        dungeon_spell) printf '%s\n' -define C64_TEST_SCRIPTED_DUNGEON_SPELL ;;
        element_divisor) printf '%s\n' -define C64_TEST_SCRIPTED_ELEMENT_DIVISOR_PRODUCT ;;
        ego_damage) printf '%s\n' -define C64_TEST_SCRIPTED_EGO_DAMAGE_PRODUCT ;;
        detect_evil) printf '%s\n' -define C64_TEST_SCRIPTED_DETECT_EVIL_PRODUCT ;;
        dungeon_ascent) printf '%s\n' -define C64_TEST_SCRIPTED_DUNGEON_ASCENT_PRODUCT ;;
        wizard_reveal) printf '%s\n' -define C64_TEST_SCRIPTED_WIZARD_REVEAL_PRODUCT ;;
        wizard_item) printf '%s\n' -define C64_TEST_SCRIPTED_WIZARD_ITEM_PRODUCT ;;
        exchange) printf '%s\n' -define C64_TEST_SCRIPTED_EXCHANGE_PRODUCT ;;
        chest_open) printf '%s\n' -define C64_TEST_SCRIPTED_CHEST_OPEN_PRODUCT ;;
        retirement) printf '%s\n' -define C64_TEST_SCRIPTED_RETIREMENT_PRODUCT ;;
        game_over) printf '%s\n' -define C64_TEST_SCRIPTED_GAME_OVER_PRODUCT ;;
        disk_setup) printf '%s\n' -define C64_TEST_SCRIPTED_DISK_SETUP_PRODUCT ;;
        disk_setup_single_drive_return) printf '%s\n' -define C64_TEST_SCRIPTED_DISK_SETUP_SINGLE_DRIVE_RETURN_PRODUCT ;;
        disk_setup_then_load) printf '%s\n' -define C64_TEST_SCRIPTED_DISK_SETUP_THEN_LOAD_PRODUCT ;;
        slot2_load) printf '%s\n' -define C64_TEST_SCRIPTED_SLOT2_LOAD_PRODUCT ;;
        single_drive_load_return) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT ;;
        load_then_save_new_empty) printf '%s\n' -define C64_TEST_SCRIPTED_LOAD_THEN_SAVE_NEW_EMPTY_PRODUCT ;;
        change_save_drive) printf '%s\n' -define C64_TEST_SCRIPTED_CHANGE_SAVE_DRIVE_PRODUCT ;;
        single_drive_save_wrong_media) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_WRONG_MEDIA_PRODUCT ;;
        single_drive_load_wrong_media) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_WRONG_MEDIA_PRODUCT ;;
        single_drive_load_corrupt) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT ;;
        single_drive_fresh_save) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT ;;
        single_drive_fresh_save_no_init) printf '%s\n' -define C64_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT -define C64_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_NO_INIT ;;
        load_missing_save) printf '%s\n' -define C64_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT ;;
        save_media_fail) printf '%s\n' -define C64_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT ;;
        save_write) printf '%s\n' -define C64_TEST_SCRIPTED_SAVE_WRITE_PRODUCT ;;
        slot2_save) printf '%s\n' -define C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT ;;
        *)
            echo "Unknown C64 variant key: $key" >&2
            return 1
            ;;
    esac
}

c64_variant_spec_for_fn() {
    local fn="$1"
    case "$fn" in
        run_scripted_spell_cast_smoke) echo "spell" ;;
        run_scripted_book_overlay_smoke) echo "book_overlay" ;;
        run_scripted_scroll_selector_smoke) echo "scroll_selector" ;;
        run_scripted_spell_list_overlay_smoke) echo "spell_list_overlay" ;;
        run_scripted_dungeon_target_spell_smoke) echo "dungeon_spell" ;;
        run_scripted_element_divisor_smoke) echo "element_divisor" ;;
        run_scripted_ego_damage_smoke) echo "ego_damage" ;;
        run_scripted_detect_evil_smoke) echo "detect_evil" ;;
        run_dungeon_ascent_product_smoke|run_catalog_spawn_product_smoke|run_catalog_spawn_product_reu_smoke) echo "dungeon_ascent" ;;
        run_wizard_reveal_product_smoke) echo "wizard_reveal" ;;
        run_wizard_item_product_smoke) echo "wizard_item" ;;
        run_exchange_product_smoke) echo "exchange" ;;
        run_chest_open_product_smoke|run_chest_open_product_reu_smoke|run_chest_open_product_genfail_smoke) echo "chest_open" ;;
        run_retirement_royal_product_smoke) echo "retirement" ;;
        run_game_over_product_smoke) echo "game_over" ;;
        run_disk_setup_product_smoke) echo "disk_setup" ;;
        run_disk_setup_single_drive_return_product_smoke) echo "disk_setup_single_drive_return" ;;
        run_disk_setup_then_load_prompts_save_product_smoke) echo "disk_setup_then_load" ;;
        run_load_resume_product_smoke) echo "slot2_load" ;;
        run_single_drive_load_return_product_smoke) echo "single_drive_load_return" ;;
        run_load_then_save_new_empty_product_smoke) echo "load_then_save_new_empty" ;;
        run_change_save_drive_product_smoke) echo "change_save_drive" ;;
        run_single_drive_save_wrong_media_product_smoke) echo "single_drive_save_wrong_media" ;;
        run_single_drive_load_wrong_media_product_smoke) echo "single_drive_load_wrong_media" ;;
        run_single_drive_load_corrupt_product_smoke) echo "single_drive_load_corrupt" ;;
        run_single_drive_fresh_save_product_smoke) echo "single_drive_fresh_save" ;;
        run_single_drive_fresh_save_no_init_product_smoke) echo "single_drive_fresh_save_no_init" ;;
        run_load_missing_savefile_product_smoke) echo "load_missing_save" ;;
        run_save_media_fail_product_smoke) echo "save_media_fail" ;;
        run_save_write_product_smoke) echo "save_write" ;;
        run_slot2_save_product_smoke) echo "slot2_save slot2_load" ;;
        *) ;;
    esac
}

c64_suite_needs_disk64() {
    local fn="$1"
    case "$fn" in
        run_hot_residency_product_smoke|run_item_cat_level_entry_product_smoke|run_save_write_product_smoke)
            return 0
            ;;
        run_item_cat_level_entry_jiffydos1541_product_smoke)
            [ -n "${PLAYTEST_DOS1541:-}" ]
            return
            ;;
        *)
            return 1
            ;;
    esac
}

c64_build_smoke_disk() {
    local variant_dir="$1"
    local out_d64="$2"
    local log_file="$3"
    local assets_dir="$C64_SHARED_ASSETS_DIR"
    rm -f "$out_d64"
    c1541_catalog -format "moria8 c64,m8" d64 "$out_d64"         -attach "$out_d64"         -write "$assets_dir/boot.prg" "moria8"         -write "$assets_dir/boot.prg" "boot64"         -write "$assets_dir/bootart64.prg" "bootart64"         -write "$variant_dir/moria.prg" "moria64"         -write "$variant_dir/64.bank" "64.bank"         -write "$assets_dir/title" "t64"         -write "$assets_dir/monster.cat1" "monster.cat1"         -write "$assets_dir/monster.cat2" "monster.cat2"         -write "$assets_dir/monster.cat3" "monster.cat3"         -write "$assets_dir/monster.cat4" "monster.cat4"         -write "$assets_dir/monster.ext" "monster.ext"         -write "$assets_dir/monster.idx" "monster.idx"         -write "$assets_dir/item.cat" "item.cat"         -write "$assets_dir/item.idx" "item.idx"         -write "$variant_dir/ovl.start" "64.start"         -write "$variant_dir/ovl.town" "64.town"         -write "$variant_dir/ovl.death" "64.death"         -write "$variant_dir/ovl.modal" "64.modal"         -write "$variant_dir/ovl.gen" "64.gen"         -write "$variant_dir/ovl.help" "64.help"         -write "$variant_dir/ovl.ui" "64.ui"         -write "$variant_dir/ovl.items" "64.items"         -write "$variant_dir/ovl.spell" "64.spell"         -write "$variant_dir/ovl.chest" "64.chest"         -write "$variant_dir/ovl.home" "64.home"         -write "$variant_dir/ovl.storage" "64.storage"         -write "$variant_dir/ovl.title" "64.title" >>"$log_file" 2>&1
}

c64_prebuild_variant() {
    local key="$1"
    local variant_dir="$C64_VARIANTS_DIR/$key"
    local build_log="$variant_dir/build.log"
    local -a defines=()
    local tok
    while IFS= read -r tok; do
        [ -n "$tok" ] && defines+=("$tok")
    done < <(c64_variant_defines "$key")

    rm -rf "$variant_dir"
    mkdir -p "$variant_dir"

    if ! java -jar "$KICKASS" "${KICKASS_TRACE_DEFINE[@]}" main.s ":OVL_OUT=$variant_dir" -showmem -vicesymbols -symbolfiledir "$variant_dir" "${defines[@]}" -o "$variant_dir/moria.prg" >"$build_log" 2>&1; then
        echo "assembly" >"$variant_dir/build.failed"
        return 0
    fi

    if ! c64_build_smoke_disk "$variant_dir" "$variant_dir/base.d64" "$build_log"; then
        echo "disk" >"$variant_dir/build.failed"
        return 0
    fi
}

c64_prepare_smoke_suite() {
    local suite_name="$1"
    local key="$2"
    SUITE_DIR="$(c64_suite_dir "$suite_name")"
    VARIANT_DIR="$C64_VARIANTS_DIR/$key"
    MAIN_VS="$VARIANT_DIR/main.vs"
    SCRIPTED_D64="$SUITE_DIR/${suite_name}.d64"

    if [ -f "$VARIANT_DIR/build.failed" ]; then
        local reason
        reason="$(cat "$VARIANT_DIR/build.failed")"
        if [ "$reason" = "assembly" ]; then
            echo "FAIL (assembly error)"
            grep -i error "$VARIANT_DIR/build.log" | head -5
        else
            echo "FAIL (disk build error)"
            tail -20 "$VARIANT_DIR/build.log"
        fi
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi

    if ! cp "$VARIANT_DIR/base.d64" "$SCRIPTED_D64"; then
        echo "FAIL (disk copy error)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return 1
    fi
    return 0
}

run_suite_function() {
    local name="$1"
    local fn="$2"
    shift 2
    if ! suite_selected_any "$name" "$@"; then
        return
    fi
    if [ "${C64_COLLECT_MODE:-0}" = "1" ]; then
        C64_SMOKE_SPECS+=("${name}|${fn}")
        return
    fi
    "$fn"
}

run_disk_media_probe() {
    local name="$1"
    local suite_dir
    suite_dir="$(c64_suite_dir "$name")"

    echo -n "  $name: "
    if TMPDIR="$suite_dir" python3 -u ../disk_media_probe.py --scenario "$name" --platform c64 --c1541 "$C1541"; then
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

run_boot_error_smoke() {
    local name="boot_error_smoke"
    local suite_dir
    suite_dir="$(c64_suite_dir "$name")"

    echo -n "  $name: "
    if python3 -B -u "$RUN_TESTS64_DIR/tests/boot_error_smoke.py" --vice "$VICE" --c1541 "$C1541" --kickass "$KICKASS" --work-dir "$suite_dir"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

check_static_contract() {
    local name="$1"
    local file="$2"
    local pattern="$3"

    if ! suite_selected "$name"; then
        return
    fi

    echo -n "  $name: "
    if python3 - "$file" "$pattern" <<'PY'
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text()
needles = [part.strip() for part in sys.argv[2].split("|||") if part.strip()]
pos = 0
for needle in needles:
    idx = text.find(needle, pos)
    if idx < 0:
        raise SystemExit(1)
    pos = idx + len(needle)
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

check_static_absence_contract() {
    local name="$1"
    local file="$2"
    local pattern="$3"

    if ! suite_selected "$name"; then
        return
    fi

    echo -n "  $name: "
    if python3 -B - "$file" "$pattern" <<'PY'
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text()
needles = [part.strip() for part in sys.argv[2].split("|||") if part.strip()]
for needle in needles:
    if needle in text:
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

run_vice_resource_contract() {
    local name="vice_resource_contract"

    if ! suite_selected "$name"; then
        return
    fi

    echo -n "  $name: "
    if python3 - "$REPO_ROOT/platforms/commodore/c64/tests" "$REPO_ROOT/platforms/commodore/c64/run_tests.sh" <<'PY'
from pathlib import Path
import ast
import sys

root = Path(sys.argv[1])
runner = Path(sys.argv[2])
bad = []
for path in sorted(root.glob("*.py")):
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
        if "args.vice" not in values:
            continue
        if "-remotemonitor" not in values and "-nativemonitor" not in values:
            continue
        missing = [flag for flag in ("-config", "-default", "+saveres", "+autostart-delay-random") if flag not in values]
        if "-config" in values:
            config_index = values.index("-config")
            if config_index + 1 >= len(values) or values[config_index + 1] != "vice_config()":
                missing.append("-config vice_config(<vice>) (tools/vice_config.py)")
        if missing:
            bad.append(f"{path.name}: missing {', '.join(missing)}")

for lineno, line in enumerate(runner.read_text().splitlines(), start=1):
    stripped = line.strip()
    if not stripped.startswith('"$VICE" '):
        continue
    missing = [flag for flag in ('-config "$VICE_CONFIG"', "-default", "+saveres", "+autostart-delay-random") if flag not in line]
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

run_test() {
    if ! suite_selected "$1"; then
        return
    fi
    if [ "${C64_COLLECT_MODE:-0}" = "1" ]; then
        local idx="${#C64_UNIT_SPECS[@]}"
        local spec_file="$C64_UNIT_COLLECT_DIR/job_${idx}.spec"
        {
            printf 'JOB_KIND=unit\n'
            printf 'JOB_NAME=%q\n' "$1"
            printf 'JOB_ARGS=('
            local a
            for a in "$@"; do
                printf ' %q' "$a"
            done
            printf ' )\n'
        } > "$spec_file"
        C64_UNIT_SPECS+=("$1")
        return
    fi
    local prg_dir
    prg_dir="$(c64_suite_dir "$1")"
    local rc_before_fail="$FAIL"
    run_test_in "$prg_dir" "$@"
    rm -f -- "$prg_dir/test.prg" "$prg_dir/$(basename "${2%.s}").vs" "$prg_dir/$(basename "${2%.s}").sym"
    if [ "$FAIL" -eq "$rc_before_fail" ]; then
        rm -f -- "$prg_dir/mon" "$prg_dir/tty.log"
        rmdir -- "$prg_dir" 2>/dev/null || true
    fi
}

run_test_in() {
    local prg_dir="$1"
    local name="$2"
    local src="$3"
    local result_range="$4"   # e.g. "0400 040b"
    local expected_count="$5"
    local cycles="${6:-20000000}"  # Optional cycle limit (default 20M)

    echo -n "  $name: "

    local prg_file="$prg_dir/test.prg"

    # Assemble and capture output
    local asm_output
    asm_output=$(java -jar "$KICKASS" "${KICKASS_TRACE_DEFINE[@]}" -define C64_UNIT_TEST "$src" -showmem -vicesymbols -symbolfiledir "$prg_dir" -o "$prg_file" 2>&1)

    if ! echo "$asm_output" | grep -q "0 failed"; then
        echo "FAIL (assembly error)"
        echo "$asm_output" | grep -i error | head -3
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local test_code_line
    local test_code_count
    # Extract the stop address from exactly one "Test Code" memory-map segment.
    # Format: "$0810-$0B10 Test Code" — the end address is where BRK sits.
    test_code_line=$(echo "$asm_output" | grep -E '^[[:space:]]+\$[0-9A-Fa-f]+-\$[0-9A-Fa-f]+[[:space:]]+Test Code$')
    test_code_count=$(echo "$test_code_line" | grep -c .)

    if [ "$test_code_count" -ne 1 ]; then
        echo "FAIL (expected one Test Code segment, found $test_code_count)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local start_addr
    local end_addr
    start_addr=$(echo "$test_code_line" | sed 's/.*$\([0-9A-Fa-f]*\)-$\([0-9A-Fa-f]*\).*/\1/')
    end_addr=$(echo "$test_code_line" | sed 's/.*$\([0-9A-Fa-f]*\)-$\([0-9A-Fa-f]*\).*/\2/')

    local start_dec=$((16#$start_addr))
    local end_dec=$((16#$end_addr))
    if [ "$end_dec" -lt "$start_dec" ] || [ "$end_dec" -lt $((16#0801)) ] || [ "$end_dec" -ge $((16#C000)) ]; then
        echo "FAIL (invalid Test Code BRK address: \$$end_addr)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local load_lo load_hi load_addr offset brk_byte
    load_lo=$(od -An -N1 -tx1 -v "$prg_file" | tr -d ' \n')
    load_hi=$(od -An -j1 -N1 -tx1 -v "$prg_file" | tr -d ' \n')
    load_addr=$((16#$load_hi$load_lo))
    offset=$((end_dec - load_addr + 2))
    if [ "$offset" -lt 2 ]; then
        echo "FAIL (Test Code BRK address precedes PRG load address: \$$end_addr)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    brk_byte=$(dd if="$prg_file" bs=1 skip="$offset" count=1 2>/dev/null | od -An -tx1 -v | tr -d ' \n')
    if [ "$brk_byte" != "00" ]; then
        echo "FAIL (Test Code stop address is not BRK: \$$end_addr)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local sym_file
    local bootstrap_addr
    sym_file="$(dirname "$prg_file")/$(basename "${src%.s}").vs"
    if [ ! -f "$sym_file" ]; then
        echo "FAIL (missing VICE symbol file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    bootstrap_addr=$(awk '$3 == ".test_bootstrap" { split($2,a,":"); print toupper(a[2]); exit }' "$sym_file")
    if [ -z "$bootstrap_addr" ]; then
        bootstrap_addr=$(awk '$3 == ".bootstrap" { split($2,a,":"); print toupper(a[2]); exit }' "$sym_file")
    fi
    if [ -z "$bootstrap_addr" ]; then
        bootstrap_addr=$(awk '$3 == ".test_start" { split($2,a,":"); print toupper(a[2]); exit }' "$sym_file")
    fi
    # Entry points of code the test links but parks out of reach (the I/O
    # hole, or above MAP_BASE and unloaded): running one runs I/O or KERNAL
    # bytes, so each gets a breakpoint that fails the test (tools/parked_tripwire.py).
    local parked
    parked=$(python3 "$REPO_ROOT/tools/parked_tripwire.py" "$prg_file" "$sym_file")
    rm -f "$sym_file"
    if [[ "$bootstrap_addr" =~ ^[0-9A-Fa-f]{1,4}$ ]]; then
        bootstrap_addr=$(printf '%04X' "$((16#$bootstrap_addr))")
    fi
    if ! [[ "$bootstrap_addr" =~ ^[0-9A-Fa-f]{4}$ ]] || [ $((16#$bootstrap_addr)) -ge $((16#A000)) ]; then
        echo "FAIL (missing low test bootstrap below \$A000)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Arm the completion breakpoint only after autostart reaches low RAM.
    # Otherwise BASIC ROM can execute a high stop address before PRG injection.
    local mon_file="$prg_dir/mon"
    {
        echo "break exec \$${bootstrap_addr}"
        echo "g"
        echo "delete 1"
        echo "break exec \$${end_addr}"
        while read -r parked_addr _; do
            [ -n "$parked_addr" ] && echo "break exec ${parked_addr}"
        done <<< "$parked"
        echo "g"
        echo "m ${result_range}"
        echo "quit"
    } > "$mon_file"

    # Run in VICE with an all-in-one monitor script; piping monitor commands
    # can race VICE startup and leave suites hanging.
    c64_run_vice_with_timeout() {
        local log_path="$1"
        shift

        UNIT_TIMED_OUT=0
        UNIT_RETRIED=0
        local attempt=0
        local empty_retried=0
        local rc=0
        while :; do
            : > "$log_path"
            rc=0
            script -q "$log_path" \
                timeout --kill-after=5 "$TEST_UNIT_TIMEOUT" "$@" > /dev/null 2>&1 || rc=$?
            if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
                if [ "$attempt" -lt "$TEST_UNIT_TIMEOUT_RETRIES" ]; then
                    attempt=$((attempt + 1))
                    UNIT_RETRIED=1
                    continue
                fi
                UNIT_TIMED_OUT=1
                return "$rc"
            fi
            if ! grep -qa "^>C:0" "$log_path" && [ "$empty_retried" -eq 0 ]; then
                empty_retried=1
                continue
            fi
            return "$rc"
        done
    }

    local tty_log="$prg_dir/tty.log"
    c64_run_vice_with_timeout "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$prg_file" -moncommands "$mon_file" \
        -limitcycles "$cycles" +sound -sounddev dummy \
        +remotemonitor +binarymonitor

    if [ "$UNIT_TIMED_OUT" -ne 0 ]; then
        echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local result
    result=$(grep -a "^>C:0" "$tty_log")

    # Count $01 bytes (passes) in result
    local pass_count
    pass_count=$(echo "$result" | grep -o " 01" | wc -l | tr -d ' ')

    # A stop at a parked entry point: name it and fail, whatever the results.
    local stop_addr parked_hit=""
    # A hit reads "#2 (Stop on  exec ee7f)"; "BREAK: 2  C:$ee7f" only sets one.
    stop_addr=$(grep -a -oE '\(Stop on +exec [0-9a-fA-F]{4}\)' "$tty_log" | tail -1 | grep -oE '[0-9a-fA-F]{4}')
    if [ -n "$stop_addr" ] && [ -n "$parked" ]; then
        parked_hit=$(awk -v a="\$$(echo "$stop_addr" | tr 'a-f' 'A-F')" '$1 == a { print $2 " at " $1 }' <<< "$parked")
    fi

    if [ -n "$parked_hit" ]; then
        echo "FAIL (ran parked code: $parked_hit)"
        FAIL=$((FAIL + 1))
    elif [ "$pass_count" -ge "$expected_count" ]; then
        if [ "$UNIT_RETRIED" -ne 0 ]; then
            echo "PASS ($pass_count/$expected_count tests) [retry]"
        else
            echo "PASS ($pass_count/$expected_count tests)"
        fi
        PASS=$((PASS + 1))
    else
        echo "FAIL ($pass_count/$expected_count tests passed)"
        echo "    Raw: $result"
        if [ -z "$result" ]; then
            echo "    Log tail:"
            tail -40 "$tty_log" | sed 's/^/    /'
        fi
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_sound_monitor_test() {
    local name="sound"
    local src="tests/test_sound_monitor.s"
    local cycles="500000000"

    echo -n "  $name: "

    local prg_dir prg_file sym_file
    prg_dir="$(c64_suite_dir "$name")"
    prg_file="$prg_dir/test_sound_monitor.prg"
    sym_file="$prg_dir/test_sound_monitor.vs"

    local asm_output
    asm_output=$(java -jar "$KICKASS" "${KICKASS_TRACE_DEFINE[@]}" -define C64_UNIT_TEST "$src" -showmem -vicesymbols -symbolfiledir "$prg_dir" -o "$prg_file" 2>&1)

    if ! echo "$asm_output" | grep -q "0 failed"; then
        echo "FAIL (assembly error)"
        echo "$asm_output" | grep -i error | head -3
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file="$prg_dir/mon"
    local log_file="$prg_dir/tty.log"

    lookup_label() {
        local label="$1"
        awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$sym_file"
    }

    local stages=(init none invalid bump hit miss pickup death levelup spell spell_fail hunger_warn hunger_faint update_gateoff)

    {
        local stage addr
        for stage in "${stages[@]}"; do
            addr="$(lookup_label "sound_stage_${stage}")"
            if [ -z "$addr" ]; then
                echo "FAIL (missing sound stage label: $stage)"
                return 1
            fi
            echo "break exec \$${addr}"
            echo "g"
            echo "m d40e d414"
            echo "m d418 d418"
            echo "m 006c 006c"
        done
        echo "quit"
    } > "$mon_file" || {
        rm -f -- "$mon_file" "$log_file"
        rm -rf -- "$prg_dir"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    }

    script -q "$log_file" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$prg_file" -moncommands "$mon_file" \
        -limitcycles "$cycles" +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if python3 - "$log_file" <<'PY'
import re
import sys
from pathlib import Path

expected = [
    ("init",      ["00","00","00","00","00","00","00"], "0F", "FF"),
    ("none",      ["00","00","00","00","00","00","00"], "0F", "FF"),
    ("invalid",   ["00","00","00","00","00","00","00"], "0F", "FF"),
    ("bump",      ["00","04","00","00","81","08","00"], "0F", "00"),
    ("hit",       ["00","10","00","00","21","09","00"], "0F", "01"),
    ("miss",      ["00","20","00","00","81","05","00"], "0F", "02"),
    ("pickup",    ["00","18","00","00","11","0A","00"], "0F", "03"),
    ("death",     ["00","03","00","00","81","0F","09"], "0F", "04"),
    ("levelup",   ["00","1C","00","08","41","0C","00"], "0F", "05"),
    ("spell",     ["00","14","00","00","11","08","00"], "0F", "06"),
    ("spell_fail",["00","0C","00","00","81","06","00"], "0F", "07"),
    ("hunger_warn", ["00","08","00","02","41","27","00"], "0F", "08"),
    ("hunger_faint",["00","05","00","01","41","3A","00"], "0F", "09"),
    ("update_gateoff",["00","04","00","00","00","08","00"], "0F", "FF"),
]

lines = Path(sys.argv[1]).read_text(encoding="latin-1").splitlines()
d40e = []
d418 = []
snd = []

for line in lines:
    upper = line.upper()
    if upper.startswith(">C:D40E"):
        payload = line.split(None, 1)[1] if len(line.split(None, 1)) > 1 else ""
        d40e.append(re.findall(r"\b[0-9A-Fa-f]{2}\b", payload)[:7])
    elif upper.startswith(">C:D418"):
        payload = line.split(None, 1)[1] if len(line.split(None, 1)) > 1 else ""
        vals = re.findall(r"\b[0-9A-Fa-f]{2}\b", payload)
        d418.append(vals[:1])
    elif upper.startswith(">C:006C"):
        payload = line.split(None, 1)[1] if len(line.split(None, 1)) > 1 else ""
        vals = re.findall(r"\b[0-9A-Fa-f]{2}\b", payload)
        snd.append(vals[:1])

if not (len(d40e) == len(d418) == len(snd) == len(expected)):
    print(f"FAIL (unexpected dump counts d40e={len(d40e)} d418={len(d418)} snd={len(snd)})")
    sys.exit(1)

for index, (stage, exp_regs, exp_vol, exp_snd) in enumerate(expected):
    got_regs = [value.upper() for value in d40e[index]]
    got_vol = d418[index][0].upper() if d418[index] else ""
    got_snd = snd[index][0].upper() if snd[index] else ""
    if got_regs != exp_regs or got_vol != exp_vol or got_snd != exp_snd:
        print(f"FAIL ({stage}: regs={got_regs} vol={got_vol} snd={got_snd})")
        sys.exit(1)

print(f"PASS ({len(expected)}/{len(expected)} checkpoints)")
PY
    then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    rm -f -- "$prg_file" "$sym_file" "$prg_dir/test_sound_monitor.sym"
    TOTAL=$((TOTAL + 1))
}

run_scripted_spell_cast_smoke() {
    local name="scripted_spell_cast_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "spell" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_spell_fail_no_cast_sym"
        "c64_test_spell_fail_level_sym"
        "c64_test_spell_fail_known_sym"
        "c64_test_spell_fail_validate_sym"
        "c64_test_spell_fail_cancel_sym"
        "c64_test_spell_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_spell_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted spell pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    {
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (scripted spell hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (scripted spell flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (scripted spell flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted spell pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_scripted_book_overlay_smoke() {
    local name="scripted_book_overlay_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "book_overlay" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_book_overlay_fail_sym"
        "c64_test_book_overlay_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_book_overlay_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted book overlay pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    {
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (book overlay hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (book overlay flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (book overlay flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted book overlay pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_scripted_scroll_selector_smoke() {
    local name="scripted_scroll_selector_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "scroll_selector" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_scroll_selector_fail_sym"
        "c64_test_scroll_selector_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_scroll_selector_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted scroll selector pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    {
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (scroll selector hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (scroll selector flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (scroll selector flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted scroll selector pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_scripted_spell_list_overlay_smoke() {
    local name="scripted_spell_list_overlay_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "spell_list_overlay" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_spell_list_overlay_fail_sym"
        "c64_test_spell_list_overlay_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_spell_list_overlay_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted spell list overlay pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    {
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1
    local vice_rc=$?

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (spell list overlay hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (spell list overlay flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (spell list overlay flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted spell list overlay pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

# Kills one of each of the first 16 monster types only (c64_test_dungeon_spell_goal,
# core/6502/game_loop.s): all of them ran past the 30-second rule.

run_scripted_dungeon_target_spell_smoke() {
    local name="scripted_dungeon_target_spell_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "dungeon_spell" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_spell_fail_no_cast_sym"
        "c64_test_spell_fail_level_sym"
        "c64_test_spell_fail_known_sym"
        "c64_test_spell_fail_validate_sym"
        "c64_test_spell_fail_cancel_sym"
        "c64_test_spell_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_spell_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted spell pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    # The seed (a level-50 Mage) is monitor writes at c64_test_seed_point,
    # assembled into dungeon_spell_seed.mon: no seed code in the image.
    local seed_addr seed_file="$VARIANT_DIR/dungeon_spell_seed.mon"
    seed_addr=$(awk '$3 == ".c64_test_seed_point" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${seed_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing c64_test_seed_point or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    {
        c64_break_cmd "${seed_addr}"          # breakpoint 1
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "quit"
    } > "$mon_file"

    rm -f "$SUITE_DIR/${name}_exit.png"    # never name a stale screen
    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -reu -reusize 512 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor -exitscreenshot "$SUITE_DIR/${name}_exit.png" > /dev/null 2>&1

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    for idx in "${!fail_labels[@]}"; do
        addr="${fail_addrs[$idx]}"
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (scripted dungeon spell hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (scripted dungeon spell flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (scripted dungeon spell flow timed out)"
        echo "    Log: $tty_log"
        c64_exit_screen_note "$SUITE_DIR/${name}_exit.png"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted dungeon spell pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_scripted_element_divisor_smoke() {
    # The product's element divisor entry (tramp_element_divisor into the
    # $F000 runtime, MON-028): fire resisted twice is divided by 9, lightning
    # not at all; X, $01 and the I flag survive. Unit tests link the divisor
    # in place, so only a product image runs the trampoline.
    local name="scripted_element_divisor_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "element_divisor" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local call_addr after_addr pflags_addr eff_resist_addr divisor_addr
    local k_resist_fire k_breath_fire k_breath_lightning
    call_addr=$(awk '$3 == ".c64_test_element_call_sym" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    after_addr=$(awk '$3 == ".c64_test_element_after_sym" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    pflags_addr=$(awk '$3 == ".player_pflags" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    eff_resist_addr=$(awk '$3 == ".zp_eff_resist" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    divisor_addr=$(awk '$3 == ".mm_divisor" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    k_resist_fire=$(awk '$3 == ".c64_test_k_pflag_resist_fire" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    k_breath_fire=$(awk '$3 == ".c64_test_k_ms_breath_fire" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    k_breath_lightning=$(awk '$3 == ".c64_test_k_ms_breath_lightning" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${call_addr:-}" ] || [ -z "${after_addr:-}" ] || [ -z "${pflags_addr:-}" ] \
            || [ -z "${eff_resist_addr:-}" ] || [ -z "${divisor_addr:-}" ] \
            || [ -z "${k_resist_fire:-}" ] || [ -z "${k_breath_fire:-}" ] || [ -z "${k_breath_lightning:-}" ]; then
        echo "FAIL (missing element divisor symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file tty_log
    mon_file="$SUITE_DIR/mon"
    tty_log="$SUITE_DIR/tty.log"
    {
        c64_break_cmd "${call_addr}"          # breakpoint 1: entry after cli
        c64_break_cmd "${after_addr}"         # breakpoint 2: post-trampoline return
        echo "g"
        # Stop 0 at call_addr: capture entry CPU regs ($01, I=0), poke fire resist x2, call with fire breath
        echo "bank cpu"
        echo "r"
        echo "> \$${pflags_addr} \$${k_resist_fire}"
        echo "> \$${eff_resist_addr} \$03"
        echo "r a=01"
        echo "r x=${k_breath_fire}"
        echo "delete 1"
        echo "g"
        # Stop 1 at after_addr: capture post-fire regs + mm_divisor, then re-invoke for lightning breath
        echo "r"
        echo "m \$${divisor_addr} \$${divisor_addr}"
        echo "r a=01"
        echo "r x=${k_breath_lightning}"
        echo "r pc=${call_addr}"
        echo "g"
        # Stop 2 at after_addr: capture post-lightning regs + mm_divisor, restore state, quit
        echo "r"
        echo "m \$${divisor_addr} \$${divisor_addr}"
        echo "> \$${pflags_addr} \$00"
        echo "> \$${eff_resist_addr} \$00"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 300000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    local check_err
    if check_err=$(python3 -B - "$tty_log" "$call_addr" "$after_addr" "$divisor_addr" "$k_breath_fire" "$k_breath_lightning" <<'PY'
import re
import sys

tty_path, call_hex, after_hex, div_hex, fire_hex, light_hex = sys.argv[1:7]
call_pc = int(call_hex, 16)
after_pc = int(after_hex, 16)
div_addr = int(div_hex, 16)
fire_x = int(fire_hex, 16) & 0xFF
light_x = int(light_hex, 16) & 0xFF

text = open(tty_path, errors="replace").read()
if "cycle limit reached" in text.lower():
    print("element divisor smoke timed out")
    raise SystemExit(1)

stop_re = re.compile(r"\(Stop on +exec ([0-9a-fA-F]{4})\)")
# VICE 'r' output line:  .;xxxx aa xx yy sp 00 01 11100001 ... (NV-BDIZC bits)
reg_re = re.compile(
    r"^\.;([0-9a-fA-F]{4})\s+([0-9a-fA-F]{2})\s+([0-9a-fA-F]{2})\s+"
    r"([0-9a-fA-F]{2})\s+([0-9a-fA-F]{2})\s+([0-9a-fA-F]{2})\s+"
    r"([0-9a-fA-F]{2})\s+([01]{8})"
)
dump_re = re.compile(r"^>[A-Za-z0-9]+:([0-9a-fA-F]{4})((?:\s+[0-9a-fA-F]{2})+)")

stops = []
cur = None
started = False
for raw in text.splitlines():
    line = raw.strip()
    if "Monitor playback command: g" in line:
        started = True
        continue
    if not started:
        continue
    m_stop = stop_re.search(line)
    if m_stop:
        cur = {"pc": int(m_stop.group(1), 16), "reg": None, "mem": {}}
        stops.append(cur)
        continue
    if cur is None:
        continue
    m_reg = reg_re.match(line)
    if m_reg and cur["reg"] is None:
        cur["reg"] = {
            "x": int(m_reg.group(3), 16),
            "p01": int(m_reg.group(7), 16),
            "flags": m_reg.group(8),
        }
        continue
    m_dump = dump_re.match(line)
    if m_dump:
        base = int(m_dump.group(1), 16)
        vals = re.findall(r"\b([0-9a-fA-F]{2})\b", m_dump.group(2))[:16]
        for idx, val in enumerate(vals):
            cur["mem"][base + idx] = int(val, 16)

if len(stops) != 3 or [s["pc"] for s in stops] != [call_pc, after_pc, after_pc]:
    print(f"expected stops [{call_pc:04X}, {after_pc:04X}, {after_pc:04X}], got {[hex(s['pc']) for s in stops]}")
    raise SystemExit(1)

entry = stops[0]["reg"]
if entry is None:
    print("missing register dump at entry stop")
    raise SystemExit(1)
if entry["flags"][5] != "0":
    print(f"entry I flag not clear: {entry['flags']}")
    raise SystemExit(1)

for label, stop, exp_x, exp_div in (
    ("fire", stops[1], fire_x, 9),
    ("lightning", stops[2], light_x, 1),
):
    reg = stop["reg"]
    if reg is None:
        print(f"missing register dump after {label} call")
        raise SystemExit(1)
    if reg["flags"][5] != "0":
        print(f"{label}: I flag not preserved clear ({reg['flags']})")
        raise SystemExit(1)
    if reg["x"] != exp_x:
        print(f"{label}: X={reg['x']:02X}, expected {exp_x:02X}")
        raise SystemExit(1)
    if reg["p01"] != entry["p01"]:
        print(f"{label}: $01={reg['p01']:02X}, expected entry {entry['p01']:02X}")
        raise SystemExit(1)
    got_div = stop["mem"].get(div_addr)
    if got_div != exp_div:
        print(f"{label}: mm_divisor={got_div}, expected {exp_div}")
        raise SystemExit(1)
PY
    ); then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        echo "FAIL (${check_err:-element divisor trampoline check failed})"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_scripted_ego_damage_smoke() {
    # The product's ego damage entry (tramp_ego_apply_damage into the $F000
    # runtime), called from $E000 as OVL.ITEMS calls it for ego ammunition:
    # $01 and the I flag survive. It set BANK_NO_BASIC, the KERNAL over the
    # overlay, and the build queue's shots with ego arrows jammed the C64
    # (2026-11-15). Unit tests link ego_apply_damage in place.
    local name="scripted_ego_damage_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "ego_damage" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr fail_addr
    pass_addr=$(awk '/\.c64_test_ego_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_ego_fail_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing ego damage symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file tty_log
    mon_file="$SUITE_DIR/mon"
    tty_log="$SUITE_DIR/tty.log"
    {
        c64_break_cmd "${fail_addr}"
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 300000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if grep -qiE "Stop on  exec $(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
        echo "PASS"
        PASS=$((PASS + 1))
    elif grep -qiE "Stop on  exec $(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
        echo "FAIL (ego damage trampoline check failed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
    elif grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (ego damage smoke timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
    else
        echo "FAIL (did not reach the ego damage traps)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_scripted_detect_evil_smoke() {
    local name="scripted_detect_evil_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "detect_evil" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr
    local -a fail_labels=(
        "c64_test_spell_fail_no_cast_sym"
        "c64_test_spell_fail_level_sym"
        "c64_test_spell_fail_known_sym"
        "c64_test_spell_fail_validate_sym"
        "c64_test_spell_fail_cancel_sym"
        "c64_test_spell_fail_input_sym"
    )
    local -a fail_addrs=()
    local label addr

    pass_addr=$(awk '/\.c64_test_spell_pass_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    for label in "${fail_labels[@]}"; do
        addr=$(awk -v label="$label" '$3 == "." label { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
        if [ -z "${addr:-}" ]; then
            echo "FAIL (missing ${label} in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        fail_addrs+=("$addr")
    done
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing scripted spell pass symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc
    local pass_hit
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')

    # The seed is monitor writes at c64_test_seed_point (detect_evil_seed.mon),
    # and the detection checks are the runner's: the monster table and the
    # creature flags dumped at c64_test_detect_check_point (after the first
    # successful prayer) and at the pass, read by tools/c64_detect_evil_check.py.
    local seed_addr check_addr seed_file="$VARIANT_DIR/detect_evil_seed.mon"
    local table_addr mflags_addr table_end mflags_end
    seed_addr=$(awk '$3 == ".c64_test_seed_point" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    check_addr=$(awk '$3 == ".c64_test_detect_check_point" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    table_addr=$(awk '$3 == ".monster_table" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    mflags_addr=$(awk '$3 == ".cr_mflags" { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${seed_addr:-}" ] || [ -z "${check_addr:-}" ] || [ -z "${table_addr:-}" ] \
            || [ -z "${mflags_addr:-}" ] || [ ! -s "$seed_file" ]; then
        echo "FAIL (missing detect-evil probe symbols or $seed_file)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    table_end=$(printf '%04X' $((16#$table_addr + 32 * 12 - 1)))
    mflags_end=$(printf '%04X' $((16#$mflags_addr + 255)))
    {
        c64_break_cmd "${seed_addr}"          # breakpoint 1
        c64_break_cmd "${check_addr}"         # breakpoint 2
        for addr in "${fail_addrs[@]}"; do
            c64_break_cmd "${addr}"
        done
        c64_break_cmd "${pass_addr}"
        echo "g"
        cat "$seed_file"
        echo "delete 1"
        echo "g"
        echo "bank ram"
        echo "m \$${table_addr} \$${table_end}"
        echo "m \$${mflags_addr} \$${mflags_end}"
        echo "delete 2"
        echo "g"
        echo "m \$${table_addr} \$${table_end}"
        echo "m \$${mflags_addr} \$${mflags_end}"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$scripted_d64" -moncommands "$mon_file" \
        -limitcycles 700000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    pass_hit=0
    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        pass_hit=1
    fi

    if [ "$pass_hit" -eq 1 ]; then
        local detect_fail
        if ! detect_fail=$(python3 "$REPO_ROOT/tools/c64_detect_evil_check.py" "$main_vs" "$tty_log"); then
            echo "FAIL (scripted detect evil: $detect_fail)"
            echo "    Log: $tty_log"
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
        if grep -qiE "Stop on  exec $(echo "$addr" | tr '[:upper:]' '[:lower:]')" "$tty_log"; then
            echo "FAIL (scripted detect evil hit ${fail_labels[$idx]})"
            echo "    Log: $tty_log"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (scripted detect evil jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (scripted detect evil timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach scripted detect evil pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_dungeon_ascent_product_smoke() {
    local name="dungeon_ascent_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "dungeon_ascent" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local pass_addr fail_addr
    pass_addr=$(awk '/\.tramp_store_restock_all$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_dungeon_ascent_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing dungeon-ascent smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc fail_lc swap_lc
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')
    swap_lc=$(echo "$swap_addr" | tr '[:upper:]' '[:lower:]')

    {
        c64_break_cmd "${fail_addr}"
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -8 "$scripted_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        echo "FAIL (scripted input exhausted before ascent)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (dungeon ascent flow jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (dungeon ascent flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach dungeon-ascent pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}

# catalog_spawn_product_smoke — The monster catalog on the product build:
# the dungeon-ascent smoke's scripted new game, stopped where DL1's monsters
# are placed (item_spawn_level follows monster_spawn_level); the monster
# table, species table, levels and name pointers, and the hidden name pool
# (RAM under I/O) are checked against the catalog. $1 = 1 with an REU (the
# records preloaded at boot), else the drive (direct sector reads). Then the
# turn's wanderer through tramp_catalog_place_wanderer (the $F000 runtime):
# one more monster, awake, beyond max_sight (VMS alloc_monster).

run_catalog_spawn_product_smoke() {
    local reu="${1:-0}"
    local name="catalog_spawn_product_smoke"
    [ "$reu" = 1 ] && name="catalog_spawn_product_reu_smoke"
    echo -n "  $name: "
    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64 sym
    c64_prepare_smoke_suite "$name" "dungeon_ascent" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi
    local catalog_fetch_ext cat_id_lo cat_ext_record
    local tramp_catalog_place_wanderer zp_player_x zp_player_y zp_mon_count
    for sym in item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi catalog_fetch_ext cat_id_lo cat_ext_record \
            tramp_catalog_place_wanderer zp_player_x zp_player_y zp_mon_count; do
        printf -v "$sym" '%s' "$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")"
        if [ -z "${!sym}" ]; then
            echo "FAIL (missing $sym in $main_vs)"
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
    done
    local mon_file log_file check_log ext_id
    mon_file="$SUITE_DIR/mon"
    log_file="$SUITE_DIR/tty.log"
    check_log="$SUITE_DIR/check.log"
    local cfe_lo=$(( 16#$catalog_fetch_ext & 0xff ))
    local cfe_hi=$(( (16#$catalog_fetch_ext >> 8) & 0xff ))
    local cer_end
    cer_end=$(printf '%04x' $(( 16#$cat_ext_record + 7 )))
    {
        # The town's items first, then DL1's.
        echo "until \$${item_spawn_level}"
        echo "until \$${item_spawn_level}"
        printf 'm %s %04x\n' "$monster_table" $(( 16#$monster_table + 32 * 12 - 1 ))
        printf 'm %s %04x\n' "$cat_slot_id_lo" $(( 16#$cat_slot_id_lo + 63 ))
        printf 'm %s %04x\n' "$cr_level" $(( 16#$cr_level + 31 ))
        printf 'm %s %04x\n' "$cr_name_lo" $(( 16#$cr_name_lo + 31 ))
        printf 'm %s %04x\n' "$cr_name_hi" $(( 16#$cr_name_hi + 31 ))
        echo "bank ram"
        echo "m d000 d3ff"
        echo "bank cpu"
        printf '> 033c 20 %02x %02x ea\n' "$cfe_lo" "$cfe_hi"
        for ext_id in 0 31 255 256 278; do
            rm -f "$SUITE_DIR/ext_${name}_${ext_id}.bin"
            printf '> %s %02x %02x\n' "$cat_id_lo" $(( ext_id & 0xff )) $(( ext_id >> 8 ))
            echo "r pc=033c"
            echo "until \$033f"
            echo "bsave \"$SUITE_DIR/ext_${name}_${ext_id}.bin\" 0 \$${cat_ext_record} \$${cer_end}"
        done
        local mt_end
        mt_end=$(printf '%04x' $(( 16#$monster_table + 32 * 12 - 1 )))
        rm -f "$SUITE_DIR"/wand_"${name}"_*.bin
        echo "bsave \"$SUITE_DIR/wand_${name}_before.bin\" 0 \$${monster_table} \$${mt_end}"
        echo "bsave \"$SUITE_DIR/wand_${name}_zp.bin\" 0 \$0000 \$00ff"
        printf '> 033c 20 %02x %02x ea\n' $(( 16#$tramp_catalog_place_wanderer & 0xff )) $(( 16#$tramp_catalog_place_wanderer >> 8 ))
        echo "r pc=033c"
        echo "until \$033f"
        echo "bsave \"$SUITE_DIR/wand_${name}_after.bin\" 0 \$${monster_table} \$${mt_end}"
        echo "bsave \"$SUITE_DIR/wand_${name}_zp_after.bin\" 0 \$0000 \$00ff"
        echo "quit"
    } > "$mon_file"
    local reu_args=()
    [ "$reu" = 1 ] && reu_args=(-reu -reusize 512)
    "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        "${reu_args[@]}" -8 "$scripted_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1
    if ! python3 ../c128/tests/check_catalog128.py "$log_file" d000 5 >"$check_log" 2>&1; then
        echo "FAIL (catalog species check)"
        tail -3 "$check_log" | sed 's/^/    /'
        echo "    Log: $log_file"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 -B - "$REPO_ROOT" "$SUITE_DIR" "$name" >>"$check_log" 2>&1 <<'PY'
import sys
from pathlib import Path
repo, tmpdir, name = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, str(repo / "tools"))
import catalog_disk
ext = catalog_disk.ext_records()
for idx in (0, 31, 255, 256, 278):
    raw = (tmpdir / f"ext_{name}_{idx}.bin").read_bytes()
    assert raw == ext[idx], (idx, raw.hex(), ext[idx].hex())
PY
    then
        echo "FAIL (extended catalog MONSTER.EXT check)"
        tail -5 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! python3 -B - "$SUITE_DIR" "$name" $(( 16#$zp_player_x )) $(( 16#$zp_player_y )) $(( 16#$zp_mon_count )) >>"$check_log" 2>&1 <<'PY'
import sys
from pathlib import Path
tmpdir, name = Path(sys.argv[1]), sys.argv[2]
px_at, py_at, count_at = (int(a) for a in sys.argv[3:6])
def load(tag):
    return (tmpdir / f"wand_{name}_{tag}.bin").read_bytes()
before, after = load("before"), load("after")
zp, zp_after = load("zp"), load("zp_after")
px, py = zp[px_at], zp[py_at]
new = [i for i in range(32) if before[i * 12 + 2] == 0xFF and after[i * 12 + 2] != 0xFF]
assert zp[count_at] < 26, ("generation filled the reserve", zp[count_at])
assert len(new) == 1, ("new monsters", new)
assert zp_after[count_at] == zp[count_at] + 1, (zp[count_at], zp_after[count_at])
rec = after[new[0] * 12:new[0] * 12 + 12]
dist = max(abs(rec[0] - px), abs(rec[1] - py))
assert dist > 20, ("within max_sight", rec[0], rec[1], px, py)
assert rec[5] & 0x01 and rec[7] == 0, ("asleep", rec[5], rec[7])
print(f"PASS: wanderer type {rec[2]} at distance {dist}")
PY
    then
        echo "FAIL (wanderer through tramp_catalog_place_wanderer)"
        tail -5 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    rm -f "$SUITE_DIR"/ext_"${name}"_*.bin "$SUITE_DIR"/wand_"${name}"_*.bin
    echo "PASS ($(tail -2 "$check_log" | head -1 | sed 's/^PASS: //'); $(tail -1 "$check_log" | sed 's/^PASS: //'))"
    rm -f -- "$mon_file" "$log_file" "$check_log" "$scripted_d64"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}


run_catalog_spawn_product_reu_smoke() {
    run_catalog_spawn_product_smoke 1
}


run_wizard_reveal_product_smoke() {
    local name="wizard_reveal_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "wizard_reveal" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local fail_addr dlvl_addr vis_addr ovl_addr arm_addr
    fail_addr=$(awk '/\.c64_test_wizard_reveal_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    dlvl_addr=$(awk '/\.zp_player_dlvl$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    vis_addr=$(awk '/\.vis_room_revealed$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    ovl_addr=$(awk '/\.current_overlay$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    arm_addr=$(awk '/\.item_init_identification$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${fail_addr:-}" ] || [ -z "${dlvl_addr:-}" ] || [ -z "${vis_addr:-}" ] || [ -z "${ovl_addr:-}" ] || [ -z "${arm_addr:-}" ]; then
        echo "FAIL (missing wizard-reveal smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    fail_addr=$(printf '%04X' "$((16#$fail_addr))")
    dlvl_addr=$(printf '%04X' "$((16#$dlvl_addr))")
    vis_addr=$(printf '%04X' "$((16#$vis_addr))")
    ovl_addr=$(printf '%04X' "$((16#$ovl_addr))")
    arm_addr=$(printf '%04X' "$((16#$arm_addr))")

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local fail_lc
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')

    # VICE exec breakpoints match PC regardless of banking, so a raw break on
    # the brk address can fire during boot while BASIC ROM ($A000-$BFFF) is
    # banked in and the interpreter happens to execute that address; sampling
    # dlvl/current_overlay then reads boot-time garbage. Arm the brk break only
    # after the game is running: item_init_identification sits below $A000
    # (always RAM, never executed by boot/BASIC) and runs once at new-game
    # start, before the wizard reveal flow.
    {
        c64_break_cmd "${arm_addr}"
        echo "g"
        echo "delete 1"
        c64_break_cmd "${fail_addr}"
        echo "g"
        echo "m \$${dlvl_addr} \$${dlvl_addr}"
        echo "m \$${vis_addr} \$${vis_addr}"
        echo "m \$${ovl_addr} \$${ovl_addr}"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -8 "$scripted_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if ! grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
            echo "FAIL (wizard reveal flow jammed)"
        elif grep -qi "cycle limit reached" "$tty_log"; then
            echo "FAIL (wizard reveal flow timed out)"
        else
            echo "FAIL (did not reach scripted-input exhaustion)"
        fi
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Reaching scripted-input exhaustion means the reveal returned to the main
    # loop. Verify the invariants: still on dungeon level 1, and the wizard
    # menu overlay was restored after the spell overlay ran
    # (OVL_MODAL_MISC = 9). vis_room_revealed is per-turn transient and is
    # cleared by the follow-up visibility update, so it cannot be checked here.
    local dlvl_lc ovl_lc
    dlvl_lc=$(echo "$dlvl_addr" | tr '[:upper:]' '[:lower:]')
    ovl_lc=$(echo "$ovl_addr" | tr '[:upper:]' '[:lower:]')

    if ! grep -qiE "^>C:${dlvl_lc}  01" "$tty_log"; then
        echo "FAIL (player left dungeon level 1 after wizard reveal)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! grep -qiE "^>C:${ovl_lc}  09" "$tty_log"; then
        echo "FAIL (wizard menu overlay not restored after reveal)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}


run_wizard_item_product_smoke() {
    local name="wizard_item_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "wizard_item" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    # Wizard generate item (G 128, G 96, then G 127) exercises the modal flow
    # whose ego roll banks the $F000 runtime while returning through $E000.
    # The resident post-ego breakpoint arms the overlay-address redraw probe
    # only after the target item roll, avoiding earlier hits at the same
    # $E000 address during dungeon generation.
    # main_vs set by c64_prepare_smoke_suite
    local fail_addr redraw_addr ego_addr dlvl_addr ovl_addr arm_addr inv_addr
    fail_addr=$(awk '/\.c64_test_wizard_reveal_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    redraw_addr=$(awk '/\.c64_test_wizard_item_redraw_done_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    dlvl_addr=$(awk '/\.zp_player_dlvl$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    ovl_addr=$(awk '/\.current_overlay$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    arm_addr=$(awk '/\.item_init_identification$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    inv_addr=$(awk '/\.inv_item_id$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    ego_addr=$(awk '/\.c64_test_wizard_ego_bank_restored_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${fail_addr:-}" ] || [ -z "${redraw_addr:-}" ] || [ -z "${ego_addr:-}" ] || [ -z "${dlvl_addr:-}" ] || [ -z "${ovl_addr:-}" ] || [ -z "${arm_addr:-}" ] || [ -z "${inv_addr:-}" ]; then
        echo "FAIL (missing wizard-item smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    fail_addr=$(printf '%04X' "$((16#$fail_addr))")
    redraw_addr=$(printf '%04X' "$((16#$redraw_addr))")
    dlvl_addr=$(printf '%04X' "$((16#$dlvl_addr))")
    ovl_addr=$(printf '%04X' "$((16#$ovl_addr))")
    arm_addr=$(printf '%04X' "$((16#$arm_addr))")
    inv_addr=$(printf '%04X' "$((16#$inv_addr))")
    ego_addr=$(printf '%04X' "$((16#$ego_addr))")
    inv_end=$(printf '%04X' "$((16#$inv_addr + 5))")   # rations, book, spare torches, then the grants

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local fail_lc
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')

    # Same boot-time BASIC ROM breakpoint hazard as the reveal smoke; arm the
    # brk break only after item_init_identification runs at new-game start.
    {
        c64_break_cmd "${arm_addr}"
        echo "g"
        echo "delete"
        c64_break_cmd "${ego_addr}"
        echo "g"
        echo "delete"
        c64_break_cmd "${redraw_addr}"
        echo "g"
        echo "m 0001 0001"
        echo "m d800 dbe7"
        echo "delete"
        c64_break_cmd "${fail_addr}"
        echo "g"
        echo "m \$${dlvl_addr} \$${dlvl_addr}"
        echo "m \$${ovl_addr} \$${ovl_addr}"
        echo "m \$${inv_addr} \$${inv_end}"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -8 "$scripted_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if ! grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
            echo "FAIL (wizard item flow jammed)"
        elif grep -qi "cycle limit reached" "$tty_log"; then
            echo "FAIL (wizard item flow timed out)"
        else
            echo "FAIL (did not reach scripted-input exhaustion)"
        fi
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! grep -qiE "^>C:0001  35" "$tty_log"; then
        echo "FAIL (wizard item redraw ran without C64 I/O visible)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 - "$tty_log" <<'PY'
import re
import sys
from pathlib import Path

values = []
for line in Path(sys.argv[1]).read_text(errors="ignore").splitlines():
    if not re.match(r"^>C:d[89ab][0-9a-f]{2}\s", line, re.IGNORECASE):
        continue
    for token in line.split()[1:17]:
        if re.fullmatch(r"[0-9a-f]{2}", token, re.IGNORECASE):
            values.append(int(token, 16) & 0x0f)

if len(values) < 1000 or values.count(0x0b) < 8 or values.count(0x0f) < 8:
    raise SystemExit(1)
PY
    then
        echo "FAIL (wizard item redraw did not restore physical dungeon colors)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Reaching scripted-input exhaustion means all three generations, the overlay
    # restore, and the inventory view returned to the main loop. Verify
    # invariants: still on dungeon level 1, and the inventory display left its
    # owning overlay resident (OVL_UI = 6).
    local dlvl_lc ovl_lc
    dlvl_lc=$(echo "$dlvl_addr" | tr '[:upper:]' '[:lower:]')
    ovl_lc=$(echo "$ovl_addr" | tr '[:upper:]' '[:lower:]')

    if ! grep -qiE "^>C:${dlvl_lc}  01" "$tty_log"; then
        echo "FAIL (player left dungeon level 1 after wizard item generation)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! grep -qiE "^>C:${ovl_lc}  06" "$tty_log"; then
        echo "FAIL (inventory overlay not resident after inventory display)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    # Small wooden chest and the Healing potion / Staff of Remove Curse grants
    # must all land in inventory through the production grant path (starting
    # gear occupies the leading slots: rations, the book, the spare torches).
    local inv_lc wiz_chest_hex wiz_pot_hex wiz_staff_hex
    inv_lc=$(echo "$inv_addr" | tr '[:upper:]' '[:lower:]')
    read -r wiz_chest_hex wiz_pot_hex wiz_staff_hex < <(
        PYTHONPATH="$REPO_ROOT/tools" python3 -B -c '
import item_ids as I
print(f"{I.ITEM_SLOT_SMALL_WOODEN_CHEST:02x} {I.ITEM_SLOT_POTION_OF_HEALING:02x} {I.ITEM_SLOT_STAFF_OF_REMOVE_CURSE:02x}")
'
    )
    if ! grep -qiE "^>C:${inv_lc}.*${wiz_chest_hex}.*${wiz_pot_hex}[[:space:]]+${wiz_staff_hex}" "$tty_log"; then
        echo "FAIL (wizard smoke items ${wiz_chest_hex}/${wiz_pot_hex}/${wiz_staff_hex} not granted into inventory)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "PASS"
    PASS=$((PASS + 1))
    TOTAL=$((TOTAL + 1))
}


run_exchange_product_smoke() {
    local name="exchange_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "exchange" || return
    local boot_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local exch_mace_slot exch_dagger_slot exch_dagger_ego
    read -r exch_mace_slot exch_dagger_slot exch_dagger_ego < <(
        PYTHONPATH="$REPO_ROOT/tools" python3 -B -c '
import item_ids as I
EGO_DEFENDER = 6
print(f"0x{I.ITEM_SLOT_MACE:02x} 0x{I.ITEM_SLOT_DAGGER:02x} 0x{EGO_DEFENDER | I.ITEM_PAGE_DAGGER:02x}")
'
    )

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_script_exhausted_wait" \
            --start-symbol ".msg_init" \
            --until-pass \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --expect-byte-symbol ".exchange_product_presses=0x02" \
            --expect-byte-symbol ".exchange_product_refused_turns=0x00" \
            --expect-byte-symbol ".exchange_product_refused_primary=${exch_mace_slot}" \
            --expect-byte-symbol ".exchange_product_primary_id=${exch_dagger_slot}" \
            --expect-byte-symbol ".exchange_product_primary_ego=${exch_dagger_ego}" \
            --expect-byte-symbol ".exchange_product_secondary_id=${exch_mace_slot}" \
            --expect-byte-symbol ".exchange_product_secondary_hit=0x01" \
            --expect-byte-symbol ".exchange_product_ring2_id=0xff" \
            --expect-byte-symbol ".zp_turn_lo=0x01" \
            --expect-byte-symbol ".current_overlay=0x07" \
            --expect-screen-symbol ".exchange_product_expect_row0:0:0" \
            --expect-screen-symbol ".exchange_product_expect_row1:1:0" \
            --timeout 30 \
            --retry-timeouts 0 \
            --vice "$VICE" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_chest_open_product_smoke() {
    local name="chest_open_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "chest_open" || return
    local boot_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local chest_lw_slot
    chest_lw_slot=$(PYTHONPATH="$REPO_ROOT/tools" python3 -B -c 'import item_ids as I; print(f"0x{I.ITEM_SLOT_LARGE_WOODEN_CHEST:02x}")')

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_script_exhausted_wait" \
            --start-symbol ".msg_init" \
            --until-pass \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --expect-byte-symbol ".chest_product_path_stage=0x05" \
            --expect-byte-symbol ".chest_product_loot_placed=0x01" \
            --expect-byte-symbol ".zp_dirty_count=0x00" \
            --expect-byte-symbol ".turn_scene_dirty=0x00" \
            --expect-byte-symbol ".chest_product_runtime_state=0x36" \
            --expect-byte-symbol ".chest_loot_pending=0x00" \
            --expect-byte-symbol ".chest_pending_summons=0x00" \
            --expect-byte-symbol ".current_overlay=0x0a" \
            --expect-byte-symbol ".fi_item_id=${chest_lw_slot}" \
            --expect-byte-symbol ".fi_p1=0x80" \
            --expect-byte-symbol ".zp_player_dlvl=0x01" \
            --timeout 30 \
            --retry-timeouts 0 \
            --vice "$VICE" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

run_chest_open_product_reu_smoke() {
    local name="chest_open_product_reu_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "chest_open" || return
    local boot_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    local chest_lw_slot
    chest_lw_slot=$(PYTHONPATH="$REPO_ROOT/tools" python3 -B -c 'import item_ids as I; print(f"0x{I.ITEM_SLOT_LARGE_WOODEN_CHEST:02x}")')

    # Same scripted chest open, but with a 512K REU attached: overlays stash
    # into the REU at boot and the deferred GEN fetch (and CHEST load) come
    # from REU DMA rather than disk. Split the monitor phases at
    # .reu_stash_overlays (< $E000 RAM) so boot+catalog preload and 13-overlay
    # stash+REU gameplay each stay well under the 30s per-phase cap under load.
    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_script_exhausted_wait" \
            --start-symbol ".reu_stash_overlays" \
            --until-pass \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --autostart-only-drive8 \
            --vice-extra-arg=-reu \
            --vice-extra-arg=-reusize \
            --vice-extra-arg=512 \
            --expect-byte-symbol ".reu_overlays_stashed=0x01" \
            --expect-byte-symbol ".chest_product_path_stage=0x05" \
            --expect-byte-symbol ".chest_product_loot_placed=0x01" \
            --expect-byte-symbol ".zp_dirty_count=0x00" \
            --expect-byte-symbol ".turn_scene_dirty=0x00" \
            --expect-byte-symbol ".chest_product_runtime_state=0x36" \
            --expect-byte-symbol ".chest_loot_pending=0x00" \
            --expect-byte-symbol ".chest_pending_summons=0x00" \
            --expect-byte-symbol ".current_overlay=0x0a" \
            --expect-byte-symbol ".fi_item_id=${chest_lw_slot}" \
            --expect-byte-symbol ".fi_p1=0x80" \
            --expect-byte-symbol ".zp_player_dlvl=0x01" \
            --timeout 30 \
            --retry-timeouts 0 \
            --vice "$VICE" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_chest_open_product_genfail_smoke() {
    local name="chest_open_product_genfail_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "chest_open" || return
    local boot_d64="$SCRIPTED_D64"
    local nogen_d64="$SUITE_DIR/moria8-c64-nogen.d64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    # Swap target: every file except 64.gen. Under PICKER_IN_CHEST_OVERLAY
    # (c64/main.s), chest_open_command and deferred chest_fulfill_loot + picker
    # co-locate in OVL_CHEST (64.chest, 0x0a) rather than 64.gen, while
    # item_pickup_cache_warm_floor reads ITEM.CAT sectors across the hot-swapped
    # D64 media. Verify full stage-5 loot fulfillment completes without 64.gen.
    cp "$boot_d64" "$nogen_d64"
    if ! "$C1541" -attach "$nogen_d64" -delete "64.gen" >>"$build_log" 2>&1; then
        echo "FAIL (nogen disk image)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local chest_lw_slot
    chest_lw_slot=$(PYTHONPATH="$REPO_ROOT/tools" python3 -B -c 'import item_ids as I; print(f"0x{I.ITEM_SLOT_LARGE_WOODEN_CHEST:02x}")')

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_script_exhausted_wait" \
            --start-symbol ".msg_init" \
            --until-pass \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --swap-symbol ".tramp_chest_open" \
            --swap-attach8-d64 "$nogen_d64" \
            --swap-attach-after-hits 1 \
            --expect-byte-symbol ".chest_product_path_stage=0x05" \
            --expect-byte-symbol ".chest_product_loot_placed=0x01" \
            --expect-byte-symbol ".zp_dirty_count=0x00" \
            --expect-byte-symbol ".turn_scene_dirty=0x00" \
            --expect-byte-symbol ".chest_product_runtime_state=0x36" \
            --expect-byte-symbol ".chest_loot_pending=0x00" \
            --expect-byte-symbol ".chest_pending_summons=0x00" \
            --expect-byte-symbol ".current_overlay=0x0a" \
            --expect-byte-symbol ".fi_item_id=${chest_lw_slot}" \
            --expect-byte-symbol ".fi_p1=0x80" \
            --expect-byte-symbol ".zp_player_dlvl=0x01" \
            --timeout 30 \
            --retry-timeouts 0 \
            --vice "$VICE" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_disk_setup_product_smoke() {
    local name="disk_setup_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "disk_setup" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"
    local save_d64="$SUITE_DIR/moria_disk_setup_save.d64"
    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr
    pass_addr=$(awk '/\.c64_test_after_disk_setup_product$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ]; then
        echo "FAIL (missing disk-setup smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --save-d64 "$save_d64" \
            --enable-drive9-bus \
            --main-vs "$main_vs" \
            --pass-symbol ".c64_test_after_disk_setup_product" \
            --expect-byte-symbol ".disk_setup_done=2" \
            --expect-byte-symbol ".disk_status=0" \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (save disk listing error)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ'; then
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (save marker not present as SEQ)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
        TOTAL=$((TOTAL + 1))
        return
    fi
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_retirement_royal_product_smoke() {
    local name="retirement_royal_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "retirement" || return
    local boot_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_retirement_pass_sym" \
            --fail-symbol ".c64_test_retirement_fail_sym" \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --vice "$VICE" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

# Production game over (death overlay + high-score I/O) from the title: first
# with no save media configured (the Disk Setup "Back" path), then with a
# separate save disk in drive 9 that must receive HALL.OF.FAME.

run_game_over_product_smoke() {
    local name="game_over_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "game_over" || return
    local boot_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local save_d64="$SUITE_DIR/moria8-save.d64"
    local build_log="$SUITE_DIR/build.log"

    local marker_blob="$SUITE_DIR/MORIA8.ID"
    printf 'M8SAVE' >"$marker_blob"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --pass-symbol ".c64_test_game_over_pass_sym" \
            --fail-symbol ".c64_test_game_over_fail_sym" \
            --main-vs "$main_vs" \
            --boot-d64 "$boot_d64" \
            --save-d64 "$save_d64" \
            --vice "$VICE" \
            --screen-base 0x0400; then
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if "$C1541" -attach "$save_d64" -list 2>/dev/null | grep -qi '"hall.of.fame" *seq'; then
        PASS=$((PASS + 1))
    else
        echo "    FAIL (HALL.OF.FAME not written to the save disk)"
        "$C1541" -attach "$save_d64" -list 2>&1 | sed 's/^/      /'
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_save_write_product_smoke() {
    run_save_write_product_smoke_impl "save_write_product_smoke" \
        "C64_TEST_SCRIPTED_SAVE_WRITE_PRODUCT" \
        "the.game,s" \
        '"THE.GAME".*SEQ'
}


run_slot2_save_product_smoke() {
    run_save_write_product_smoke_impl "slot2_save_product_smoke" \
        "C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT" \
        "the.game2,s" \
        '"THE.GAME2".*SEQ'
}

# c64_load_written_save_check <name> <save_d64>: boot the slot-2 load build
# against a product-written save and check the secondary weapon came back
# through the 34-slot Save V2 loader.

c64_load_written_save_check() {
    local name="$1" save_d64="$2" suite_dir="$3"
    local load_ovl="$C64_VARIANTS_DIR/slot2_load"
    local build_log="$suite_dir/${name}_load.log"
    local load_d64="$suite_dir/${name}_load.d64"
    if [ -f "$load_ovl/build.failed" ]; then
        if [ "$(cat "$load_ovl/build.failed")" = "assembly" ]; then
            echo "FAIL (load build assembly error)"
            grep -i error "$load_ovl/build.log" | head -5
        else
            echo "FAIL (load disk build error)"
            tail -20 "$load_ovl/build.log"
        fi
        return 1
    fi
    if ! cp "$load_ovl/base.d64" "$load_d64"; then
        echo "FAIL (load disk copy error)"
        return 1
    fi
    local save_sec_id save_sec_ego
    read -r save_sec_id save_sec_ego < <(
        PYTHONPATH="$REPO_ROOT/tools" python3 -B -c '
import item_ids as I
EGO_DEFENDER = 6
print(f"0x{I.ITEM_SLOT_DAGGER:02x} 0x{EGO_DEFENDER | I.ITEM_PAGE_DAGGER:02x}")
'
    )
    if ! python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "${name}_load" \
            --exit-screenshot "$suite_dir/${name}_load_exit.png" \
            --pass-symbol ".c64_test_after_load_resume_game" \
            --fail-symbol ".c64_test_load_resume_fail_input_sym" \
            --main-vs "$load_ovl/main.vs" \
            --boot-d64 "$load_d64" \
            --save-d64 "$save_d64" \
            --expect-byte-symbol ".save_product_secondary_id=${save_sec_id}" \
            --expect-byte-symbol ".save_product_secondary_hit=0x03" \
            --expect-byte-symbol ".save_product_secondary_dam=0x04" \
            --expect-byte-symbol ".save_product_secondary_flags=0x02" \
            --expect-byte-symbol ".save_product_secondary_ego=${save_sec_ego}" \
            --expect-byte-symbol ".save_product_ring2_id=0xff" \
            --timeout 30 \
            --retry-timeouts 0 \
            --vice "$VICE" \
            --screen-base 0x0400 >>"$build_log" 2>&1; then
        echo "FAIL (written save did not load back with the secondary weapon)"
        tail -8 "$build_log" | sed 's/^/    /'
        return 1
    fi
    return 0
}


# c64_v2_fixture_upgrade_check <name> <suite_dir>: stage the archived C64 V2 ($22)
# save fixture from tests/fixtures/save_v2/c64_v2.bin on Drive 9, boot the current
# moria8-c64.d64 product build, load it, verify loaded RAM invariants against
# manifest.json, re-save, and verify the resulting V3 M8SV/$23 save file.
c64_v2_fixture_upgrade_check() {
    local name="$1" suite_dir="$2"
    local v2_fixture="$REPO_ROOT/tests/fixtures/save_v2/c64_v2.bin"
    local prod_d64="$REPO_ROOT/build/moria8-c64.d64"
    local prod_vs="$C64_BUILD_OUT/main.vs"
    local build_log="$suite_dir/${name}_v2.log"
    local boot_d64="$suite_dir/${name}_v2_boot.d64"
    local v2_save_d64="$suite_dir/${name}_v2_save.d64"
    local marker_blob="$suite_dir/${name}_v2_moria8.id"
    local mon_file="$suite_dir/${name}_v2_mon"
    local tty_log="$suite_dir/${name}_v2_tty.log"
    local v3_save="$suite_dir/${name}_v2_upgraded_the_game.seq"

    if [ ! -f "$v2_fixture" ]; then
        echo "FAIL (missing V2 fixture $v2_fixture)"
        return 1
    fi
    if [ ! -f "$prod_d64" ] || [ ! -f "$prod_vs" ]; then
        echo "FAIL (missing prebuilt disk64 artifacts)"
        return 1
    fi
    cp "$prod_d64" "$boot_d64" || return 1
    printf 'M8SAVE' > "$marker_blob"
    rm -f "$v2_save_d64" "$v3_save"
    if ! "$C1541" -format "moria8 v2,m8" d64 "$v2_save_d64" \
            -attach "$v2_save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$v2_fixture" "the.game,s" >"$build_log" 2>&1; then
        echo "FAIL (V2 save disk build error)"
        tail -15 "$build_log" | sed 's/^/    /'
        return 1
    fi

    c64_vs_hex4() {
        local sym="$1" raw
        raw=$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print a[2]; exit }' "$prod_vs")
        [ -n "${raw:-}" ] || return 1
        printf '%04X' "$((16#$raw))"
    }
    local igk_entry igk_rts main_loop title_loop pl_start pl_end inv_start inv_end mt_start mt_end
    igk_entry=$(c64_vs_hex4 "input_get_key") || { echo "FAIL (missing input_get_key in $prod_vs)"; return 1; }
    igk_rts=$(c64_vs_hex4 "igk_rts") || { echo "FAIL (missing igk_rts in $prod_vs)"; return 1; }
    main_loop=$(c64_vs_hex4 "main_loop") || { echo "FAIL (missing main_loop in $prod_vs)"; return 1; }
    title_loop=$(c64_vs_hex4 "title_menu_loop") || { echo "FAIL (missing title_menu_loop in $prod_vs)"; return 1; }
    pl_start=$(c64_vs_hex4 "player_data") || { echo "FAIL (missing player_data in $prod_vs)"; return 1; }
    inv_start=$(c64_vs_hex4 "inv_item_id") || { echo "FAIL (missing inv_item_id in $prod_vs)"; return 1; }
    mt_start=$(c64_vs_hex4 "monster_table") || { echo "FAIL (missing monster_table in $prod_vs)"; return 1; }
    pl_end=$(printf '%04X' "$((16#$pl_start + 113))")
    inv_end=$(printf '%04X' "$((16#$inv_start + 271))")
    mt_end=$(printf '%04X' "$((16#$mt_start + 383))")

    local title_lc
    title_lc=$(echo "$title_loop" | tr '[:upper:]' '[:lower:]')

    {
        echo "break \$${igk_entry}"
        echo "g"
        echo "r a=\$4c"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$33"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$20"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$31"
        echo "r pc=\$${igk_rts}"
        echo "del"
        c64_break_cmd "${main_loop}"
        echo "g"
        echo "m \$${pl_start} \$${pl_end}"
        echo "m \$${inv_start} \$${inv_end}"
        echo "m \$${mt_start} \$${mt_end}"
        echo "del"
        echo "break \$${igk_entry}"
        echo "g"
        echo "r a=\$d3"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$31"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$59"
        echo "r pc=\$${igk_rts}"
        echo "g"
        echo "r a=\$20"
        echo "r pc=\$${igk_rts}"
        echo "del"
        c64_break_cmd "${title_loop}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    rm -f "$suite_dir/${name}_v2_exit.png"
    local v2_rc=0
    script -q "$tty_log" \
        timeout --kill-after=5 "$TEST_UNIT_TIMEOUT" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -drive9type 1541 -8 "$boot_d64" -attach9rw -9 "$v2_save_d64" -autostart "$boot_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor -exitscreenshot "$suite_dir/${name}_v2_exit.png" > /dev/null 2>&1 || v2_rc=$?

    if [ "$v2_rc" -eq 124 ] || [ "$v2_rc" -eq 137 ]; then
        echo "FAIL (V2 fixture load/re-save timed out)"
        echo "    Log: $tty_log"
        c64_exit_screen_note "$suite_dir/${name}_v2_exit.png"
        return 1
    fi

    if ! grep -qiE "Stop on  exec ${title_lc}" "$tty_log"; then
        echo "FAIL (V2 fixture load/re-save did not return to title_menu_loop)"
        echo "    Log: $tty_log"
        c64_exit_screen_note "$suite_dir/${name}_v2_exit.png"
        return 1
    fi
    if ! python3 -B "$REPO_ROOT/tools/check_save_schema.py" \
            --verify-vice-dump c64 "$tty_log" "$pl_start" "$inv_start" "$mt_start" >>"$build_log" 2>&1; then
        echo "FAIL (V2 fixture loaded RAM invariants mismatch)"
        tail -10 "$build_log" | sed 's/^/    /'
        return 1
    fi
    if ! "$C1541" -attach "$v2_save_d64" -read "the.game,s" "$v3_save" >>"$build_log" 2>&1 \
            || ! python3 -B "$REPO_ROOT/tools/check_save_schema.py" --verify-v3 c64 "$v3_save" >>"$build_log" 2>&1; then
        echo "FAIL (V2->V3 upgraded save validation failed)"
        tail -10 "$build_log" | sed 's/^/    /'
        return 1
    fi
    return 0
}


run_save_write_product_smoke_impl() {
    local name="$1"
    local test_define="$2"
    local save_filename="$3"
    local expected_save_re="$4"
    echo -n "  $name: "

    local vkey="save_write"
    [ "$test_define" = "C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT" ] && vkey="slot2_save"
    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "$vkey" || return
    local scripted_d64="$SCRIPTED_D64"
    local build_log="$SUITE_DIR/build.log"

    local save_blob="$SUITE_DIR/THE.GAME"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local save_d64="$SUITE_DIR/${name}_save.d64"
    if ! python3 tests/make_load_resume_save64.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL (save generation error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "$save_filename" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local save_dir_type_offset=$(((357 + 1) * 256 + 2 + 32))
    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$save_dir_type_offset" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL (savefile directory patch error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local main_vs="$MAIN_VS"
    local pass_addr fail_addr prompt_addr
    pass_addr=$(awk '/\.c64_test_after_save_restart_start$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_save_write_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    prompt_addr=$(awk '/\.disk_prompt_game_required_error_shown$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ] || [ -z "${prompt_addr:-}" ]; then
        echo "FAIL (missing save-write smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc fail_lc prompt_lc
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')
    prompt_lc=$(echo "$prompt_addr" | tr '[:upper:]' '[:lower:]')

    {
        c64_break_cmd "${fail_addr}"
        c64_break_cmd "${prompt_addr}"
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    rm -f "$SUITE_DIR/${name}_exit.png"    # never name a stale screen
    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -drive9type 1541 -8 "$scripted_d64" -attach9rw -9 "$save_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor -exitscreenshot "$SUITE_DIR/${name}_exit.png" > /dev/null 2>&1

    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (save disk listing error)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi "$expected_save_re"; then
            # The written save carries the 34-slot Save V2 inventory with the
            # seeded secondary weapon (save_product_seed_secondary); slot 2's
            # save is then loaded back by the product loader.
            local save_seq="$SUITE_DIR/${name}_the_game.seq"
            rm -f "$save_seq"
            if ! "$C1541" -attach "$save_d64" -read "$save_filename" "$save_seq" >>"$build_log" 2>&1 \
                    || ! python3 -B tests/check_save_secondary.py "$save_seq" 0x23 >>"$build_log" 2>&1; then
                echo "FAIL (secondary weapon not in the written save)"
                tail -5 "$build_log" | sed 's/^/    /'
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
                return
            fi
            if [ "$test_define" = "C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT" ] && ! c64_load_written_save_check "$name" "$save_d64" "$SUITE_DIR"; then
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
                return
            fi
            if [ "$test_define" = "C64_TEST_SCRIPTED_SAVE_WRITE_PRODUCT" ] && ! c64_v2_fixture_upgrade_check "$name" "$SUITE_DIR"; then
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
                return
            fi
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (save file not present as SEQ)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${prompt_lc}" "$tty_log"; then
        echo "FAIL (unexpected post-save program-disk prompt in dual-drive mode)"
        tail -60 "$tty_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        echo "FAIL (scripted input exhausted)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (save-write flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (save-write flow timed out)"
        echo "    Log: $tty_log"
        c64_exit_screen_note "$SUITE_DIR/${name}_exit.png"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach save-write pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_save_media_fail_product_smoke() {
    local name="save_media_fail_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "save_media_fail" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"
    local save_d64="$SUITE_DIR/moria_save_media_fail_save.d64"
    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr fail_addr
    pass_addr=$(awk '/\.c64_test_after_save_media_fail$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.save_select_output_name_c64$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing save-media-fail smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --save-d64 "$save_d64" \
            --enable-drive9-bus \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_save_media_fail_wait_for_harness" \
            --resume-symbol ".c64_test_save_media_fail_before_save" \
            --pass-symbol ".c64_test_after_save_media_fail" \
            --fail-symbol ".c64_test_save_media_fail_unexpected_return" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_change_save_drive_product_smoke() {
    local name="change_save_drive_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "change_save_drive" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save10_d64="$SUITE_DIR/moria_change_save_drive_save10.d64"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker generation error)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    rm -f "$save10_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save10_d64" \
            -attach "$save10_d64" \
            -write "$marker_blob" "moria8.id,s" >"$build_log" 2>&1; then
        echo "FAIL (drive-10 save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --save10-d64 "$save10_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_change_save_drive_wait_for_harness" \
            --resume-symbol ".c64_test_change_save_drive_before_save" \
            --pass-symbol ".c64_test_change_save_drive_pass" \
            --fail-symbol ".c64_test_change_save_drive_unexpected_return" \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save10_d64" -list 2>&1); then
            echo "FAIL (drive-10 save disk listing error)"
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


run_disk_setup_single_drive_return_product_smoke() {
    local name="disk_setup_single_drive_return_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "disk_setup_single_drive_return" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_d64="$SUITE_DIR/moria_disk_setup_single_drive_return_save.d64"
    local program_d64="$SUITE_DIR/moria_disk_setup_single_drive_return_program.d64"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    rm -f "$save_d64" "$program_d64"
    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL (marker generation error)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$scripted_d64" "$program_d64"

    # main_vs set by c64_prepare_smoke_suite
    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_disk_setup_single_drive_return_wait_for_harness" \
            --resume-symbol ".c64_test_disk_setup_single_drive_return_before_disk_setup" \
            --pass-symbol ".c64_test_after_disk_setup_single_drive_return" \
            --swap-symbol ".disk_prompt_game_required_error_shown" \
            --swap-attach8-d64 "$program_d64" \
            --attach8-at-start-d64 "$save_d64" \
            --expect-screen-symbol ".title_menu_str:18:4" \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (save disk listing error)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
            TOTAL=$((TOTAL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ'; then
            echo "PASS"
            PASS=$((PASS + 1))
        else
            echo "FAIL (save marker not present as SEQ)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_disk_setup_then_load_prompts_save_product_smoke() {
    local name="disk_setup_then_load_prompts_save_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "disk_setup_then_load" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_d64="$SUITE_DIR/moria_disk_setup_then_load_save.d64"
    local program_d64="$SUITE_DIR/moria_disk_setup_then_load_program.d64"
    rm -f "$save_d64" "$program_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$scripted_d64" "$program_d64"

    # main_vs set by c64_prepare_smoke_suite
    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_disk_setup_single_drive_return_wait_for_harness" \
            --resume-symbol ".c64_test_disk_setup_single_drive_return_before_disk_setup" \
            --pass-symbol ".c64_test_disk_setup_then_load_save_prompt_seen" \
            --swap-symbol ".disk_prompt_game_required_error_shown" \
            --swap-attach8-d64 "$program_d64" \
            --attach8-at-start-d64 "$save_d64" \
            --screen-base 0x0400; then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_load_resume_product_smoke() {
    local name="load_resume_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "slot2_load" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"
    local save_blob="$SUITE_DIR/THE.GAME2"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local save_d64="$SUITE_DIR/moria_load_resume_save.d64"
    if ! python3 tests/make_load_resume_save64.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL (save generation error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game2,s" >>"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr fail_addr prompt_fail_addr
    pass_addr=$(awk '/\.c64_test_after_load_resume_game$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_load_resume_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    prompt_fail_addr=$(awk '/\.disk_prompt_game_required_error_shown$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ] || [ -z "${prompt_fail_addr:-}" ]; then
        echo "FAIL (missing load-resume smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc fail_lc prompt_fail_lc
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')
    prompt_fail_lc=$(echo "$prompt_fail_addr" | tr '[:upper:]' '[:lower:]')

    {
        c64_break_cmd "${fail_addr}"
        c64_break_cmd "${prompt_fail_addr}"
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    rm -f "$SUITE_DIR/${name}_exit.png"    # never name a stale screen
    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -drive9type 1541 -8 "$scripted_d64" -attach9rw -9 "$save_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor -exitscreenshot "$SUITE_DIR/${name}_exit.png" > /dev/null 2>&1

    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        echo "FAIL (scripted input exhausted)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${prompt_fail_lc}" "$tty_log"; then
        echo "FAIL (program-media verify prompt shown)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (load-resume flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (load-resume flow timed out)"
        echo "    Log: $tty_log"
        c64_exit_screen_note "$SUITE_DIR/${name}_exit.png"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not reach load-resume pass trap)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_single_drive_load_return_product_smoke() {
    local name="single_drive_load_return_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_load_return" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_blob="$SUITE_DIR/THE.GAME"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local save_d64="$SUITE_DIR/moria_single_drive_load_return_save.d64"
    if ! python3 tests/make_load_resume_save64.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL (save generation error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! "$C1541" -attach "$scripted_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (combined single-drive disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_load_return_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_load_return_resume_low" \
            --pass-symbol ".c64_test_single_drive_load_return_loaded_low" \
            --fail-symbol ".c64_test_single_drive_load_return_load_fail" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_load_then_save_new_empty_product_smoke() {
    local name="load_then_save_new_empty_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "load_then_save_new_empty" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_blob="$SUITE_DIR/THE.GAME"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local load_save_d64="$SUITE_DIR/lts_load.d64"
    local new_save_d64="$SUITE_DIR/lts_new.d64"
    local swap_program_d64="$SUITE_DIR/lts_prog.d64"
    if ! python3 tests/make_load_resume_save64.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL (save generation error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    rm -f "$load_save_d64" "$new_save_d64" "$swap_program_d64"
    if ! "$C1541" -format "moria8 load,m8" d64 "$load_save_d64" \
            -attach "$load_save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >>"$build_log" 2>&1; then
        echo "FAIL (load save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if ! "$C1541" -format "moria8 save,m8" d64 "$new_save_d64" >>"$build_log" 2>&1; then
        echo "FAIL (new save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! cp "$scripted_d64" "$swap_program_d64"; then
        echo "FAIL (program disk swap copy error)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_load_then_save_new_empty_wait_for_harness" \
            --resume-symbol ".c64_test_load_then_save_new_empty_resume_low" \
            --attach8-at-start-d64 "$load_save_d64" \
            --swap-symbol ".c64_test_load_then_save_new_empty_before_save" \
            --swap-attach8-d64 "$new_save_d64" \
            --swap2-symbol ".disk_prompt_game_required_error_shown" \
            --swap2-attach8-d64 "$swap_program_d64" \
            --pass-symbol ".c64_test_load_then_save_new_empty_done" \
            --fail-symbol ".c64_test_load_then_save_new_empty_fail" \
            --limitcycles 900000000 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$new_save_d64" -list 2>&1); then
            echo "FAIL (new save disk listing error)"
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
            echo "FAIL (new save disk missing marker or save file)"
            echo "$dir_list" | tail -20 | sed 's/^/    /'
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_single_drive_save_wrong_media_product_smoke() {
    local name="single_drive_save_wrong_media_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_save_wrong_media" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_save_wrong_media_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_save_wrong_media_before_save" \
            --pass-symbol ".title_menu_loop" \
            --fail-symbol ".c64_test_single_drive_save_wrong_media_unexpected_return" \
            --pass-on-script-exhausted \
            --expect-byte-symbol ".disk_test_program_warning_seen=1" \
            --expect-screen-symbol ".uds_insert_one_drive_str:3:8" \
            --expect-screen-symbol ".press_key_str:6:10" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_single_drive_load_wrong_media_product_smoke() {
    local name="single_drive_load_wrong_media_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_load_wrong_media" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_load_wrong_media_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_load_wrong_media_before_load" \
            --pass-symbol ".title_menu_loop" \
            --pass-on-script-exhausted \
            --expect-byte-symbol ".disk_test_program_warning_seen=1" \
            --expect-screen-symbol ".uds_program_disk_str:3:8" \
            --expect-screen-symbol ".press_key_str:5:10" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_single_drive_load_corrupt_product_smoke() {
    local name="single_drive_load_corrupt_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_load_corrupt" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_blob="$SUITE_DIR/THE.GAME"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local save_d64="$SUITE_DIR/moria_single_drive_load_corrupt_save.d64"
    local program_d64="$SUITE_DIR/moria_single_drive_load_corrupt_program.d64"
    if ! python3 ../c128/tests/make_load_resume_save.py "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL (c128 save generation error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    printf 'M8SAVE' > "$marker_blob"

    rm -f "$save_d64" "$program_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" \
            -write "$save_blob" "the.game,s" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$scripted_d64" "$program_d64"

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_load_corrupt_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_load_corrupt_before_load" \
            --pass-symbol ".title_menu_loop" \
            --fail-symbol ".main_loop" \
            --swap-symbol ".disk_prompt_game_required_error_shown" \
            --swap-attach8-d64 "$program_d64" \
            --attach8-at-start-d64 "$save_d64" \
            --pass-on-script-exhausted \
            --expect-screen-symbol ".title_menu_str:18:4" \
            --screen-base 0x0400; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_single_drive_fresh_save_product_smoke() {
    local name="single_drive_fresh_save_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_fresh_save" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"
    local save_d64="$SUITE_DIR/moria_single_drive_fresh_save.d64"
    local swap_program_d64="$SUITE_DIR/moria_single_drive_fresh_save_prog.d64"
    rm -f "$save_d64" "$swap_program_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    if ! cp "$scripted_d64" "$swap_program_d64"; then
        echo "FAIL (program disk copy error)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local start_addr resume_addr swap_addr pass_addr fail_addr
    start_addr=$(awk '/\.c64_test_single_drive_fresh_save_wait_for_harness$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    resume_addr=$(awk '/\.c64_test_single_drive_fresh_save_resume_low$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    swap_addr=$(awk '/\.disk_prompt_game_required_error_shown$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    pass_addr=$(awk '/\.c64_test_after_save_restart_start$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_single_drive_fresh_save_unexpected_return$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${start_addr:-}" ] || [ -z "${resume_addr:-}" ] || [ -z "${swap_addr:-}" ] || \
            [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing fresh-save smoke symbols in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_fresh_save_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_fresh_save_resume_low" \
            --swap-symbol ".c64_test_single_drive_fresh_save_before_save" \
            --swap-attach8-d64 "$save_d64" \
            --swap2-symbol ".disk_prompt_game_required_error_shown" \
            --swap2-attach8-d64 "$swap_program_d64" \
            --pass-symbol ".c64_test_after_save_restart_start" \
            --fail-symbol ".c64_test_single_drive_fresh_save_unexpected_return" \
            --limitcycles 900000000 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (save disk listing error)"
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


run_single_drive_fresh_save_no_init_product_smoke() {
    local name="single_drive_fresh_save_no_init_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "single_drive_fresh_save_no_init" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"


    local save_d64="$SUITE_DIR/moria_single_drive_fresh_save_no_init.d64"
    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if python3 -u ../plus4/tests/product_scripted_smoke.py \
            --name "$name" \
            --exit-screenshot "$SUITE_DIR/${name}_exit.png" \
            --vice "$VICE" \
            --boot-d64 "$scripted_d64" \
            --main-vs "$main_vs" \
            --start-symbol ".c64_test_single_drive_fresh_save_wait_for_harness" \
            --resume-symbol ".c64_test_single_drive_fresh_save_resume_low" \
            --swap-symbol ".c64_test_single_drive_fresh_save_before_save" \
            --swap-attach8-d64 "$save_d64" \
            --pass-symbol ".c64_test_single_drive_fresh_save_no_init_return" \
            --fail-symbol ".c64_test_single_drive_fresh_save_unexpected_return" \
            --limitcycles 900000000 \
            --screen-base 0x0400; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL (save disk listing error)"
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


run_load_missing_savefile_product_smoke() {
    local name="load_missing_savefile_product_smoke"
    echo -n "  $name: "

    local SUITE_DIR VARIANT_DIR MAIN_VS SCRIPTED_D64
    c64_prepare_smoke_suite "$name" "load_missing_save" || return
    local scripted_d64="$SCRIPTED_D64"
    local main_vs="$MAIN_VS"
    local build_log="$SUITE_DIR/build.log"
    local marker_blob="$SUITE_DIR/MORIA8.ID"
    local save_d64="$SUITE_DIR/moria_load_missing_save.d64"
    printf 'M8SAVE' >"$marker_blob"
    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,m8" d64 "$save_d64" \
            -attach "$save_d64" \
            -write "$marker_blob" "moria8.id,s" >"$build_log" 2>&1; then
        echo "FAIL (save disk build error)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local pass_addr fail_addr
    pass_addr=$(awk '/\.c64_test_after_load_missing_save_return$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    fail_addr=$(awk '/\.c64_test_load_missing_save_fail_input_sym$/ { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")
    if [ -z "${pass_addr:-}" ] || [ -z "${fail_addr:-}" ]; then
        echo "FAIL (missing load-missing-save smoke symbol in $main_vs)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local mon_file
    mon_file="$SUITE_DIR/mon"
    local tty_log
    tty_log="$SUITE_DIR/tty.log"
    local pass_lc fail_lc
    pass_lc=$(echo "$pass_addr" | tr '[:upper:]' '[:lower:]')
    fail_lc=$(echo "$fail_addr" | tr '[:upper:]' '[:lower:]')

    {
        c64_break_cmd "${fail_addr}"
        c64_break_cmd "${pass_addr}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -drive9type 1541 -8 "$scripted_d64" -attach9rw -9 "$save_d64" -autostart "$scripted_d64" \
        -moncommands "$mon_file" \
        -limitcycles 900000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if grep -qiE "Stop on  exec ${pass_lc}" "$tty_log"; then
        echo "PASS"
        PASS=$((PASS + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "Stop on  exec ${fail_lc}" "$tty_log"; then
        echo "FAIL (scripted input exhausted before single-prompt return)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qiE "JAM|Invalid opcode" "$tty_log"; then
        echo "FAIL (load-missing-save flow hung or jammed)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    if grep -qi "cycle limit reached" "$tty_log"; then
        echo "FAIL (load-missing-save flow timed out)"
        echo "    Log: $tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    echo "FAIL (did not return to title input after missing save)"
    echo "    Log: $tty_log"
    FAIL=$((FAIL + 1))
    TOTAL=$((TOTAL + 1))
}


run_hot_residency_product_smoke() {
    local name="hot_residency_product_smoke"
    echo -n "  $name: "

    local suite_dir smoke_log suite_d64
    suite_dir="$(c64_suite_dir "$name")"
    smoke_log="$suite_dir/smoke.log"
    suite_d64="$suite_dir/moria8-c64.d64"
    if [ ! -f "$REPO_ROOT/build/moria8-c64.d64" ] || [ ! -f "$C64_BUILD_OUT/main.vs" ]; then
        echo "FAIL (missing prebuilt disk64 artifacts)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$REPO_ROOT/build/moria8-c64.d64" "$suite_d64"

    if python3 -u "$RUN_TESTS64_DIR/tests/product_hot_residency_smoke.py" \
            --vice "$VICE" \
            --boot-d64 "$suite_d64" \
            --vs "$C64_BUILD_OUT/main.vs" >"$smoke_log" 2>&1; then
        echo "PASS ($(tail -1 "$smoke_log" | sed 's/^PASS: //'))"
        rm -f -- "$smoke_log" "$suite_d64"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        sed 's/^/    /' "$smoke_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

# item_cat_level_entry_product_smoke — ITEM.CAT on the stock disk path (no
# REU): each miss reads at most ICR_WINDOW bytes, and a stairs level change keeps
# the item pickup cache (tests/item_cat_level_entry_smoke.py).

run_item_cat_level_entry_product_smoke() {
    local name="item_cat_level_entry_product_smoke"
    echo -n "  $name: "

    local suite_dir smoke_log suite_d64
    suite_dir="$(c64_suite_dir "$name")"
    smoke_log="$suite_dir/smoke.log"
    suite_d64="$suite_dir/moria8-c64.d64"
    if [ ! -f "$REPO_ROOT/build/moria8-c64.d64" ] || [ ! -f "$C64_BUILD_OUT/main.vs" ]; then
        echo "FAIL (missing prebuilt disk64 artifacts)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$REPO_ROOT/build/moria8-c64.d64" "$suite_d64"

    if python3 -B -u "$RUN_TESTS64_DIR/tests/item_cat_level_entry_smoke.py" \
            --vice "$VICE" \
            --c1541 "$C1541" \
            --boot-d64 "$suite_d64" \
            --vs "$C64_BUILD_OUT/main.vs" >"$smoke_log" 2>&1; then
        echo "PASS ($(tail -1 "$smoke_log" | sed 's/^PASS: //'))"
        rm -f -- "$smoke_log" "$suite_d64"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        sed 's/^/    /' "$smoke_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}

# item_cat_level_entry_jiffydos1541_product_smoke — Optional stock-KERNAL +
# JiffyDOS-1541 parity check when PLAYTEST_DOS1541 is supplied by caller env.

run_item_cat_level_entry_jiffydos1541_product_smoke() {
    local name="item_cat_level_entry_jiffydos1541_product_smoke"
    echo -n "  $name: "

    if [ -z "${PLAYTEST_DOS1541:-}" ]; then
        echo "SKIP (PLAYTEST_DOS1541 not set)"
        return
    fi
    if [ ! -f "$PLAYTEST_DOS1541" ]; then
        echo "FAIL (PLAYTEST_DOS1541 not found: $PLAYTEST_DOS1541)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local suite_dir smoke_log suite_d64
    suite_dir="$(c64_suite_dir "$name")"
    smoke_log="$suite_dir/smoke.log"
    suite_d64="$suite_dir/moria8-c64.d64"
    if [ ! -f "$REPO_ROOT/build/moria8-c64.d64" ] || [ ! -f "$C64_BUILD_OUT/main.vs" ]; then
        echo "FAIL (missing prebuilt disk64 artifacts)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi
    cp "$REPO_ROOT/build/moria8-c64.d64" "$suite_d64"

    if python3 -B -u "$RUN_TESTS64_DIR/tests/item_cat_level_entry_smoke.py" \
            --vice "$VICE" \
            --c1541 "$C1541" \
            --boot-d64 "$suite_d64" \
            --vs "$C64_BUILD_OUT/main.vs" \
            --dos1541 "$PLAYTEST_DOS1541" >"$smoke_log" 2>&1; then
        echo "PASS ($(tail -1 "$smoke_log" | sed 's/^PASS: //'))"
        rm -f -- "$smoke_log" "$suite_d64"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        sed 's/^/    /' "$smoke_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


run_c64_command_status_byte1_timeout_smoke() {
    local name="c64_command_status_byte1_timeout_smoke"
    echo -n "  $name: "

    local main_vs="$C64_MAIN_ASM_DIR/main.vs"
    local main_prg="$C64_MAIN_ASM_DIR/moria.prg"
    if [ ! -s "$main_vs" ] || [ ! -s "$main_prg" ]; then
        echo "FAIL (missing compiled moria.prg/main.vs in $C64_MAIN_ASM_DIR)"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    local suite_dir mon_file tty_log
    suite_dir="$(c64_suite_dir "$name")"
    mon_file="$suite_dir/mon"
    tty_log="$suite_dir/tty.log"

    if ! python3 - "$main_vs" "$mon_file" <<'PY'
import sys

vs_path, mon_path = sys.argv[1], sys.argv[2]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

needed = [
    ".entry",
    ".c64_storage_read_command_status",
    ".c64_disk_clrchn",
    ".c64_disk_setnam",
    ".c64_disk_setlfs",
    ".c64_disk_open",
    ".c64_disk_chkout",
    ".c64_disk_chkin",
    ".c64_disk_chrin",
    ".c64_disk_readst",
    ".c64_disk_close",
    ".c64_restore_vic_bank0_after_serial",
    ".disk_status",
    ".cdrs_lost",
    ".save_device",
    ".disk_prompt_device",
]
missing = [k for k in needed if k not in syms]
if missing:
    raise SystemExit(f"missing symbols: {missing}")

def lh(addr):
    return f"{addr & 0xff:02x} {(addr >> 8) & 0xff:02x}"

lines = [
    f"break exec ${syms['.entry']:04x}",
    "g",
    "delete 1",
    "> 01 35",
    f"> 0280 20 {lh(syms['.c64_storage_read_command_status'])} 00",
    # Stub all non-read I/O calls with CLC; RTS (18 60)
]
for stub in (
    ".c64_disk_clrchn",
    ".c64_disk_setnam",
    ".c64_disk_open",
    ".c64_disk_chkout",
    ".c64_disk_chkin",
    ".c64_disk_close",
    ".c64_restore_vic_bank0_after_serial",
):
    lines.append(f"> {syms[stub]:04x} 18 60")

# Record X passed to c64_disk_setlfs at $028b before returning CLC; RTS.
lines.append(f"> {syms['.c64_disk_setlfs']:04x} 4c b0 02")
lines.append("> 02b0 8e 8b 02 18 60")

# Jump stubs for CHRIN -> $0290 and READST -> $02a8 (6-byte wrappers)
lines.append(f"> {syms['.c64_disk_chrin']:04x} 4c 90 02")
lines.append(f"> {syms['.c64_disk_readst']:04x} 4c a8 02")
lines.append("> 0290 8e 8a 02 ae 84 02 bd 87 02 8d 89 02 bd 85 02 ee 84 02 ae 8a 02 18 60")
lines.append("> 02a8 ad 89 02 18 60")
lines.append("break exec $0283")

ds = syms[".disk_status"]
lost = syms[".cdrs_lost"]
sdev = syms[".save_device"]
pdev = syms[".disk_prompt_device"]
cases = [
    # (b0, b1, st0, st1, chkout_fail, chkin_fail)
    (0x32, 0x36, 0x00, 0x02, False, False),  # 26 with byte-1 timeout -> ds=2, cdrs_lost=2
    (0x37, 0x33, 0x00, 0x02, False, False),  # 73 ghost digit with byte-1 timeout -> ds=2, cdrs_lost=2
    (0x32, 0x33, 0x00, 0x00, False, False),  # 23 clean READ ERROR -> ds=2, cdrs_lost=0
    (0x32, 0x36, 0x00, 0x00, False, False),  # 26 clean WRITE PROTECT -> ds=26 ($1a), cdrs_lost=0
    (0x58, 0x30, 0x00, 0x00, False, False),  # non-digit '$58' with ST=$00 -> ds=2, cdrs_lost=0
    (0x00, 0x00, 0x00, 0x00, True,  False),  # CHKOUT fail + stale disk_prompt_device=10 -> ds=2, lost=0, dev=8
    (0x00, 0x00, 0x00, 0x00, False, True),   # CHKIN fail + stale disk_prompt_device=10 -> ds=2, lost=0, dev=8
]
for b0, b1, st0, st1, chkout_fail, chkin_fail in cases:
    lines.append(f"> {syms['.c64_disk_chkout']:04x} {'38' if chkout_fail else '18'} 60")
    lines.append(f"> {syms['.c64_disk_chkin']:04x} {'38' if chkin_fail else '18'} 60")
    lines.extend([
        f"> {sdev:04x} 08",
        f"> {pdev:04x} 0a",
        "> 028b ff",
        f"> 0284 00 {b0:02x} {b1:02x} {st0:02x} {st1:02x}",
        "r sp = ff",
        "r pc = 0280",
        "g",
        f"m {ds:04x} {ds:04x}",
        f"m {lost:04x} {lost:04x}",
        "m 028b 028b",
    ])
lines.append("quit")
with open(mon_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PY
    then
        echo "FAIL (monitor script setup)"
        rm -f "$mon_file" "$tty_log"
        FAIL=$((FAIL + 1))
        TOTAL=$((TOTAL + 1))
        return
    fi

    script -q "$tty_log" \
        "$VICE" -warp -config "$VICE_CONFIG" -default +saveres +autostart-delay-random -console -nativemonitor -autostartprgmode 1 \
        -autostart "$main_prg" -moncommands "$mon_file" \
        -limitcycles 50000000 +sound -sounddev dummy \
        +remotemonitor +binarymonitor > /dev/null 2>&1

    if python3 - "$tty_log" "$main_vs" <<'PY'
import re, sys

log_path, vs_path = sys.argv[1], sys.argv[2]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

ds = f"{syms['.disk_status']:04x}"
lost = f"{syms['.cdrs_lost']:04x}"
with open(log_path, encoding="utf-8", errors="replace") as f:
    txt = f.read()

ds_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{ds}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
lost_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{lost}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
dev_vals = [int(m.group(1), 16) for m in re.finditer(r"^>C:028b\s+([0-9a-fA-F]{2})\b", txt, re.M)]
expected = [
    (0x02, 0x02, 0x08),  # 26 + byte1 ST=$02 -> ds=2, lost!=0, dev=save_device(8)
    (0x02, 0x02, 0x08),  # 73 + byte1 ST=$02 -> ds=2, lost!=0, dev=8
    (0x02, 0x00, 0x08),  # 23 + ST=$00       -> ds=2, lost==0, dev=8
    (0x1a, 0x00, 0x08),  # 26 + ST=$00       -> ds=26, lost==0, dev=8
    (0x02, 0x00, 0x08),  # $58 + ST=$00      -> ds=2, lost==0, dev=8
    (0x02, 0x00, 0x08),  # CHKOUT fail + stale prompt=10 -> ds=2, lost==0, dev=8
    (0x02, 0x00, 0x08),  # CHKIN fail + stale prompt=10 -> ds=2, lost==0, dev=8
]
got = list(zip(ds_vals, lost_vals, dev_vals))
if len(got) != 7 or got != expected:
    raise SystemExit(f"got {got}, expected {expected}")
PY
    then
        echo "PASS (7/7 cases: byte-1 timeout, non-digit, CHKOUT/CHKIN fail, save_device binding)"
        rm -f "$mon_file" "$tty_log"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        tail -n 30 "$tty_log"
        FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
}


c64_run_worker_job() {
    local jobs_dir="$1"
    local job_idx="$2"
    local spec_file="$jobs_dir/job_${job_idx}.spec"
    local out_file="$jobs_dir/job_${job_idx}.out"
    local counts_file="$jobs_dir/job_${job_idx}.counts"

    if [ ! -f "$spec_file" ]; then
        exit 1
    fi

    local JOB_KIND="" JOB_NAME="" JOB_FN=""
    local -a JOB_ARGS=()
    # shellcheck disable=SC1090
    source "$spec_file"

    PASS=0
    FAIL=0
    TOTAL=0
    C64_COLLECT_MODE=0
    if [ "$JOB_KIND" = "unit" ]; then
        run_test "${JOB_ARGS[@]}" >"$out_file" 2>&1
    else
        "$JOB_FN" >"$out_file" 2>&1
    fi
    printf '%s %s %s\n' "$PASS" "$FAIL" "$TOTAL" >"$counts_file"
}

register_all_suites() {
# Runtime tests
# Args: name, source, result memory range, expected pass count
run_test "math"   "tests/test_math.s"   "0400 0410" 17
run_test "rng"    "tests/test_rng.s"    "0400 0409" 10
run_test "memory" "tests/test_memory.s" "0400 0406" 7
run_test "config" "tests/test_config.s" "0400 0400" 1
run_test "input"  "tests/test_input.s"  "0400 040e" 15
run_test "main_loop" "tests/test_main_loop.s" "0400 043a" 59 500000000
run_test "run_visibility_bank" "tests/test_run_visibility_bank.s" "0400 0400" 1 500000000
run_test "turn" "tests/test_turn.s" "0400 0426" 39 500000000
run_test "player" "tests/test_player.s" "0400 040b" 12
run_test "dungeon" "tests/test_dungeon.s" "0400 0447" 72 500000000
run_test "monster" "tests/test_monster.s" "0400 0417" 24 500000000
run_test "monster_ai" "tests/test_monster_ai.s" "0400 0447" 72 500000000
run_test "monster_ai2" "tests/test_monster_ai2.s" "0400 0417" 24 500000000
run_test "combat" "tests/test_combat.s" "0400 042d" 46 500000000
run_test "msg_long" "tests/test_msg_long.s" "0400 0400" 1 20000000
run_test "monster_attack" "tests/test_monster_attack.s" "0400 043d" 62 500000000
run_test "monster_attack2" "tests/test_monster_attack2.s" "0400 0421" 34 500000000
run_test "monster_tier3" "tests/test_monster_tier3.s" "0400 0403" 4 20000000
run_test "effects" "tests/test_effects.s" "0400 042d" 46 1000000000
run_test "effects_magic" "tests/test_effects_magic.s" "0400 0433" 29 1000000000
run_test "cure_light_wounds" "tests/test_cure_light_wounds.s" "0400 0402" 3 500000000
run_test "confusion" "tests/test_confusion.s" "0400 0402" 3 500000000
run_test "lightning_bolt" "tests/test_lightning_bolt.s" "0400 0402" 3 500000000
run_test "frost_bolt" "tests/test_frost_bolt.s" "0400 0402" 3 500000000
run_test "turn_stone_to_mud" "tests/test_turn_stone_to_mud.s" "0400 0402" 3 500000000
run_test "create_food" "tests/test_create_food.s" "0400 0402" 3 500000000
run_test "recharge_item_i" "tests/test_recharge_item_i.s" "0400 0403" 4 500000000
run_test "recharge_item_ii" "tests/test_recharge_item_ii.s" "0400 0403" 4 500000000
run_test "trap_door_destruction" "tests/test_trap_door_destruction.s" "0400 0404" 5 500000000
run_test "sleep_i" "tests/test_sleep_i.s" "0400 0402" 3 500000000
run_test "sleep_ii" "tests/test_sleep_ii.s" "0400 0404" 5 500000000
run_test "sleep_iii" "tests/test_sleep_iii.s" "0400 0402" 3 500000000
run_test "cure_poison" "tests/test_cure_poison.s" "0400 0402" 3 500000000
run_test "fire_bolt" "tests/test_fire_bolt.s" "0400 0402" 3 500000000
run_test "slow_monster" "tests/test_slow_monster.s" "0400 0402" 3 500000000
run_test "polymorph_other" "tests/test_polymorph_other.s" "0400 0402" 3 500000000
run_test "identify_spell" "tests/test_identify_spell.s" "0400 0403" 4 500000000
run_test "teleport_self" "tests/test_teleport_self.s" "0400 0401" 2 500000000
run_test "remove_curse" "tests/test_remove_curse.s" "0400 0402" 3 500000000
run_test "find_hidden_traps_doors" "tests/test_find_hidden_traps_doors.s" "0400 0408" 9 500000000
run_test "chest_open" "tests/test_chest_open.s" "0400 040D" 14 500000000
run_test "chest_disarm" "tests/test_chest_disarm.s" "0400 0407" 8 500000000
run_test "chest_bash" "tests/test_chest_bash.s" "0400 0404" 5 500000000
run_test "chest_loot" "tests/test_chest_loot.s" "0400 0410" 17 500000000
run_test "balrog_victory" "tests/test_balrog_victory.s" "0400 0405" 6 500000000
run_test "stinking_cloud" "tests/test_stinking_cloud.s" "0400 0402" 3 500000000
run_test "frost_ball" "tests/test_frost_ball.s" "0400 0402" 3 500000000
run_test "teleport_other" "tests/test_teleport_other.s" "0400 0402" 3 500000000
run_test "haste_self" "tests/test_haste_self.s" "0400 0402" 3 500000000
run_test "fire_ball" "tests/test_fire_ball.s" "0400 0402" 3 500000000
run_test "word_of_destruction" "tests/test_word_of_destruction.s" "0400 0406" 7 500000000
run_test "light_area" "tests/test_light_area.s" "0400 0401" 2 500000000
run_test "phase_door" "tests/test_phase_door.s" "0400 0406" 7 500000000
run_test "genocide" "tests/test_genocide.s" "0400 0401" 2 500000000
run_test "directional_effects" "tests/test_directional_effects.s" "0400 0403" 4 500000000
run_test "overcast_ordering" "tests/test_overcast_ordering.s" "0400 0400" 1 500000000
run_test "ball_effects" "tests/test_ball_effects.s" "0400 0401" 2 500000000
run_test "utility_effects" "tests/test_utility_effects.s" "0400 040c" 13 500000000
run_test "detect_evil" "tests/test_detect_evil.s" "0400 0403" 4 500000000
run_test "cure_light_wounds_prayer" "tests/test_cure_light_wounds_prayer.s" "0400 0402" 3 500000000
run_test "bless_prayer" "tests/test_bless_prayer.s" "0400 0402" 3 500000000
run_test "remove_fear_prayer" "tests/test_remove_fear_prayer.s" "0400 0402" 3 500000000
run_test "call_light_prayer" "tests/test_call_light_prayer.s" "0400 0401" 2 500000000
run_test "find_traps_prayer" "tests/test_find_traps_prayer.s" "0400 0402" 3 500000000
run_test "detect_doors_stairs_prayer" "tests/test_detect_doors_stairs_prayer.s" "0400 0402" 3 500000000
run_test "slow_poison_prayer" "tests/test_slow_poison_prayer.s" "0400 0402" 3 500000000
run_test "blind_creature_prayer" "tests/test_blind_creature_prayer.s" "0400 0402" 3 500000000
run_test "portal_prayer" "tests/test_portal_prayer.s" "0400 0401" 2 500000000
run_test "cure_medium_wounds_prayer" "tests/test_cure_medium_wounds_prayer.s" "0400 0402" 3 500000000
run_test "cure_serious_wounds_prayer" "tests/test_cure_serious_wounds_prayer.s" "0400 0402" 3 500000000
run_test "sense_invisible_prayer" "tests/test_sense_invisible_prayer.s" "0400 0402" 3 500000000
run_test "protection_from_evil_prayer" "tests/test_protection_from_evil_prayer.s" "0400 0402" 3 500000000
run_test "earthquake_prayer" "tests/test_earthquake_prayer.s" "0400 0402" 3 500000000
run_test "sense_surroundings_prayer" "tests/test_sense_surroundings_prayer.s" "0400 0402" 3 500000000
run_test "cure_critical_wounds_prayer" "tests/test_cure_critical_wounds_prayer.s" "0400 0402" 3 500000000
run_test "turn_undead_prayer" "tests/test_turn_undead_prayer.s" "0400 0404" 5 500000000
run_test "prayer_prayer" "tests/test_prayer_prayer.s" "0400 0402" 3 500000000
run_test "dispel_undead_prayer" "tests/test_dispel_undead_prayer.s" "0400 0402" 3 500000000
run_test "dispel_evil_prayer" "tests/test_dispel_evil_prayer.s" "0400 0404" 5 500000000
run_test "glyph_of_warding_prayer" "tests/test_glyph_of_warding_prayer.s" "0400 0402" 3 500000000
run_test "holy_word_prayer" "tests/test_holy_word_prayer.s" "0400 0401" 2 500000000
run_test "heal_prayer" "tests/test_heal_prayer.s" "0400 0402" 3 500000000
run_test "chant_prayer" "tests/test_chant_prayer.s" "0400 0402" 3 500000000
run_test "sanctuary_prayer" "tests/test_sanctuary_prayer.s" "0400 0403" 4 500000000
run_test "neutralize_poison_prayer" "tests/test_neutralize_poison_prayer.s" "0400 0402" 3 500000000
run_test "create_food_prayer" "tests/test_create_food_prayer.s" "0400 0402" 3 500000000
run_test "remove_curse_prayer" "tests/test_remove_curse_prayer.s" "0400 0402" 3 500000000
run_test "orb_of_draining_prayer" "tests/test_orb_of_draining_prayer.s" "0400 0405" 6 500000000
    run_test "prayer_feedback" "tests/test_prayer_feedback.s" "0400 040c" 13 500000000
run_test "detect_feedback" "tests/test_detect_feedback.s" "0400 0403" 4 500000000
run_test "item" "tests/test_item.s" "0400 0449" 37 1000000000
run_test "item2" "tests/test_item2.s" "0400 0449" 37 1000000000
run_test "item_weight" "tests/test_item_weight.s" "0400 0404" 5 1000000000
run_test "item_exchange" "tests/test_item_exchange.s" "0400 040d" 14 1000000000
run_test "scroll_p3" "tests/test_scroll_p3.s" "0400 0412" 19 1000000000
run_test "item_desc" "tests/test_item_desc.s" "0400 040b" 12 500000000
run_test "item_catalog_vms" "tests/test_item_catalog_vms.s" "0400 0404" 5 1000000000
run_test "item_effects_vms" "tests/test_item_effects_vms.s" "0400 0404" 5 1000000000
run_test "item_ui" "tests/test_item_ui.s" "0400 040f" 16 1000000000
run_test "potion_cures" "tests/test_potion_cures.s" "0400 0410" 17 1000000000
run_test "timed_buffs" "tests/test_timed_buffs.s" "0400 0409" 10 1000000000
run_test "store" "tests/test_store.s" "0400 0437" 56 1000000000
run_test "ui_views" "tests/test_ui_views.s" "0400 0418" 25 500000000
run_test "ui_views_filters" "tests/test_ui_views_filters.s" "0400 0413" 7 500000000
run_test "subsystems" "tests/test_subsystems.s" "0400 040a" 11
run_suite_function "sound" run_sound_monitor_test
run_test "save"  "tests/test_save.s"  "0400 042c" 45 1000000000
run_test "score" "tests/test_score.s" "0400 040f" 16 500000000
run_test "wands_staves" "tests/test_wands_staves.s" "0400 0407" 8 100000000
run_test "monster_magic" "tests/test_monster_magic.s" "0400 0429" 22 500000000
run_test "monster_magic2" "tests/test_monster_magic2.s" "0400 0429" 20 500000000
run_test "monster_magic3" "tests/test_monster_magic3.s" "0400 041E" 31 50000000
run_test "tier" "tests/test_tier.s" "0400 0410" 17 500000000
run_test "disk_swap" "tests/test_disk_swap.s" "0400 040e" 15 500000000
run_test "render" "tests/test_render.s" "0400 0418" 25 500000000
run_test "ranged" "tests/test_ranged.s" "0400 040f" 16 500000000
run_test "ego" "tests/test_ego.s" "0400 0418" 25 500000000
run_test "throw" "tests/test_throw.s" "0400 040f" 16 500000000
run_test "bash" "tests/test_bash.s" "0400 040c" 13 500000000
run_test "tunnel" "tests/test_tunnel.s" "0400 0407" 8 500000000
run_test "background" "tests/test_background.s" "0400 0407" 8
run_test "look_trampoline" "tests/test_look_trampoline.s" "0400 0401" 2
run_suite_function "media_drive8_attach_read_write" run_media_drive8_attach_read_write
run_suite_function "media_drive9_attach_read_write" run_media_drive9_attach_read_write
run_suite_function "media_drive10_11_device_probe" run_media_drive10_11_device_probe "alternate_drive10_11_save_load_smoke"
run_suite_function "boot_error_smoke" run_boot_error_smoke
run_suite_function "scripted_spell_cast_smoke" run_scripted_spell_cast_smoke
run_suite_function "scripted_book_overlay_smoke" run_scripted_book_overlay_smoke
run_suite_function "scripted_scroll_selector_smoke" run_scripted_scroll_selector_smoke
run_suite_function "scripted_spell_list_overlay_smoke" run_scripted_spell_list_overlay_smoke
run_suite_function "scripted_dungeon_target_spell_smoke" run_scripted_dungeon_target_spell_smoke
run_suite_function "scripted_detect_evil_smoke" run_scripted_detect_evil_smoke
run_suite_function "scripted_element_divisor_smoke" run_scripted_element_divisor_smoke
run_suite_function "scripted_ego_damage_smoke" run_scripted_ego_damage_smoke
# The catalog spawn smokes reuse the dungeon-ascent build and disk.
run_suite_function "dungeon_ascent_product_smoke" run_dungeon_ascent_product_smoke catalog_spawn_product_smoke catalog_spawn_product_reu_smoke
run_suite_function "catalog_spawn_product_smoke" run_catalog_spawn_product_smoke
run_suite_function "catalog_spawn_product_reu_smoke" run_catalog_spawn_product_reu_smoke
run_suite_function "wizard_reveal_product_smoke" run_wizard_reveal_product_smoke
run_suite_function "wizard_item_product_smoke" run_wizard_item_product_smoke
run_suite_function "exchange_product_smoke" run_exchange_product_smoke
run_suite_function "chest_open_product_smoke" run_chest_open_product_smoke
run_suite_function "chest_open_product_reu_smoke" run_chest_open_product_reu_smoke
run_suite_function "chest_open_product_genfail_smoke" run_chest_open_product_genfail_smoke
run_suite_function "retirement_royal_product_smoke" run_retirement_royal_product_smoke "retirement_flow_product_smoke"
run_suite_function "game_over_product_smoke" run_game_over_product_smoke
run_suite_function "disk_setup_product_smoke" run_disk_setup_product_smoke
run_suite_function "title_disk_setup_single_drive_returns_program_prompt" run_disk_setup_single_drive_return_product_smoke "disk_setup_single_drive_return_product_smoke"
run_suite_function "disk_setup_then_load_prompts_save_disk" run_disk_setup_then_load_prompts_save_product_smoke "disk_setup_then_load_prompts_save_product_smoke"
run_suite_function "load_initialized_save" run_load_resume_product_smoke "load_resume_product_smoke"
run_suite_function "prompt_sequence_no_repeat" run_single_drive_load_return_product_smoke "single_drive_load_return_product_smoke"
run_suite_function "load_then_save_new_empty_disk" run_load_then_save_new_empty_product_smoke "load_then_save_new_empty_product_smoke"
run_suite_function "change_save_drive_after_save" run_change_save_drive_product_smoke "change_save_drive_product_smoke" "alternate_drive_change_smoke" "alternate_drive_prompt_no_repeat"
run_suite_function "single_drive_save_program_disk_rejected" run_single_drive_save_wrong_media_product_smoke "single_drive_save_wrong_media_product_smoke" "wrong_media_recovery"
run_suite_function "single_drive_load_program_disk_rejected" run_single_drive_load_wrong_media_product_smoke "single_drive_load_wrong_media_product_smoke" "wrong_media_recovery" "wrong_media_detection_selected_devices"
run_suite_function "single_drive_corrupt_save_recovery_requires_program_disk" run_single_drive_load_corrupt_product_smoke "single_drive_load_corrupt_product_smoke" "corrupt_save_file"
run_suite_function "new_save_empty_init_writes" run_single_drive_fresh_save_product_smoke "single_drive_fresh_save_product_smoke"
run_suite_function "new_save_empty_no_init_returns_setup" run_single_drive_fresh_save_no_init_product_smoke "single_drive_fresh_save_no_init_product_smoke" "cancel_supported_prompts"
run_suite_function "load_missing_savefile_product_smoke" run_load_missing_savefile_product_smoke "missing_device_or_no_disk"
run_suite_function "save_media_fail_product_smoke" run_save_media_fail_product_smoke "wrong_media_detection_selected_devices" "write_protected_or_forced_write_error"
run_suite_function "dual_drive_load_then_save_no_program_prompt" run_save_write_product_smoke "save_existing_overwrite" "save_write_product_smoke"
run_suite_function "slot2_save_product_smoke" run_slot2_save_product_smoke
run_suite_function "hot_residency_product_smoke" run_hot_residency_product_smoke
run_suite_function "item_cat_level_entry_product_smoke" run_item_cat_level_entry_product_smoke
run_suite_function "item_cat_level_entry_jiffydos1541_product_smoke" run_item_cat_level_entry_jiffydos1541_product_smoke
run_suite_function "c64_command_status_byte1_timeout_smoke" run_c64_command_status_byte1_timeout_smoke
}

# Worker / prebuild fast entrypoints (skip top-level setup and traps)
if [ "${1:-}" = "--worker" ]; then
    cd "$RUN_TESTS64_DIR"
    if [ "${DEBUG_FEAT_DISK_TRACE:-0}" = "1" ]; then
        KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE)
    else
        KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE=0)
    fi
    c64_run_worker_job "$2" "$3"
    exit 0
elif [ "${1:-}" = "--prebuild-variant" ]; then
    cd "$RUN_TESTS64_DIR"
    if [ "${DEBUG_FEAT_DISK_TRACE:-0}" = "1" ]; then
        KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE)
    else
        KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE=0)
    fi
    c64_prebuild_variant "$2"
    exit 0
fi

cd "$RUN_TESTS64_DIR"
C64_TEST_OUT="${C64_TEST_OUT:-../../../build/test/c64}"
mkdir -p "$C64_TEST_OUT"
C64_TEST_OUT="$(cd "$C64_TEST_OUT" && pwd)"
C64_BUILD_OUT="${C64_BUILD_OUT:-../../../build/c64}"
if [ -d "$C64_BUILD_OUT" ]; then
    C64_BUILD_OUT="$(cd "$C64_BUILD_OUT" && pwd)"
else
    C64_BUILD_OUT="$REPO_ROOT/build/c64"
fi
C64_SHARED_ASSETS_DIR="${C64_SHARED_ASSETS_DIR:-$C64_TEST_OUT/_shared_assets}"
C64_VARIANTS_DIR="${C64_VARIANTS_DIR:-$C64_TEST_OUT/_variants}"
C64_MAIN_ASM_DIR="${C64_MAIN_ASM_DIR:-$C64_TEST_OUT/_main_asm}"

# Temp files under build/, never the shared /tmp (AGENTS.md rule 9): each run
# gets its own directory, and runs older than six hours are cleared here, so
# leftovers cannot pile up (2026-11-01: /tmp held thousands of test images).
mkdir -p "$C64_TEST_OUT/tmp"
find "$C64_TEST_OUT/tmp" -mindepth 1 -maxdepth 1 -mmin +360 -exec rm -rf {} +
TMPDIR=$(cd "$C64_TEST_OUT/tmp" && mktemp -d "$(pwd)/run.XXXXXX")
export TMPDIR
trap cleanup EXIT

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

mkdir -p ../../../build/trampolines
python3 -B ../../../tools/gen_trampolines.py --port c64 --output ../../../build/trampolines/c64_trampolines.inc || exit 1
python3 -B ../../../tools/make_version_include.py ../../../version.json ../../../build/version_strings.inc || exit 1

DEBUG_FEAT_DISK_TRACE="${DEBUG_FEAT_DISK_TRACE:-0}"
if [ "$DEBUG_FEAT_DISK_TRACE" = "1" ]; then
    KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE)
else
    KICKASS_TRACE_DEFINE=(-define DEBUG_FEAT_DISK_TRACE=0)
fi

VICE="${VICE:-x64sc}"
# VICE reads this config (with the installed version tag) instead of the
# user's vicerc; /dev/null made VICE pop up "No version tag found" dialogs.
VICE_CONFIG="$(python3 "$REPO_ROOT/tools/vice_config.py" "$VICE")"
C1541="${C1541:-c1541}"
TEST_FILTER="${TEST_FILTER:-}"
TEST_JOBS="${TEST_JOBS:-4}"
TEST_JOBS_RESOLVED="$(resolve_test_jobs "$TEST_JOBS")"

export REPO_ROOT RUN_TESTS64_DIR C64_TEST_OUT C64_BUILD_OUT C64_SHARED_ASSETS_DIR C64_VARIANTS_DIR C64_MAIN_ASM_DIR
export TMPDIR KICKASS VICE VICE_CONFIG C1541 DEBUG_FEAT_DISK_TRACE PLAYTEST_DOS1541 TEST_UNIT_TIMEOUT TEST_UNIT_TIMEOUT_RETRIES

PASS=0
FAIL=0
TOTAL=0

echo "=== Moria Phase 1 Tests ==="
if [ "$TEST_JOBS" = "auto" ]; then
    echo "  jobs: auto -> $TEST_JOBS_RESOLVED"
else
    echo "  jobs: $TEST_JOBS_RESOLVED"
fi
echo ""

# Build main program first (compile-time asserts, also used by c64_command_status_byte1_timeout_smoke)
echo -n "  main.s assembly: "
cd "$RUN_TESTS64_DIR"
rm -rf "$C64_MAIN_ASM_DIR"
mkdir -p "$C64_MAIN_ASM_DIR"
asm_out=$(java -jar "$KICKASS" "${KICKASS_TRACE_DEFINE[@]}" main.s ":OVL_OUT=$C64_MAIN_ASM_DIR" -vicesymbols -symbolfiledir "$C64_MAIN_ASM_DIR" -o "$C64_MAIN_ASM_DIR/moria.prg" 2>&1)
assert_info=$(echo "$asm_out" | grep "asserts")
if echo "$asm_out" | grep -q "0 failed"; then
    echo "PASS ($assert_info)"
    PASS=$((PASS + 1))
else
    echo "FAIL (assembly errors)"
    echo "$asm_out" | grep -i error | head -5
    FAIL=$((FAIL + 1))
fi
TOTAL=$((TOTAL + 1))

check_static_contract "wizard_heal_contract" "../../../core/6502/ui_wizard.s" \
    "ui_wizard_cmd_heal_cure:|||lda player_data + PL_MAX_MANA|||sta player_data + PL_MANA|||sta zp_player_mp|||sta zp_player_mmp"
check_static_contract "wizard_footer_full_copy_contract" "../../../core/6502/ui_wizard.s" \
    "wiz_footer_str:|||.text \"Q to cancel\""
check_static_contract "wizard_cancel_text_contract" "../../../core/6502/ui_wizard.s" \
    "wiz_row4_str:|||.text \"Q to cancel\""
check_static_contract "wizard_menu_aligned_rows_contract" "../../../core/6502/ui_wizard.s" \
    "wiz_row1_str:|||.text \"L jump    A reveal    H heal\"|||wiz_row2_str:|||.text \"I ident   X level     G item\"|||wiz_row3_str:|||.text \"S summon  T tele      W wall\""
check_static_contract "wizard_item_prompt_range_contract" "../../../core/6502/ui_wizard.s" \
    "wiz_item_prompt_str:|||.text \"ITEM 0-\" + toIntString(ITEM_TYPE_COUNT - 1) + \": \""
check_static_contract "wizard_bad_prompt_cleanup_contract" "main.s" \
    "wizard_prompt_bad_value:|||jsr msg_print_ay|||jmp wizard_prompt_clear_digits"
check_static_contract "wizard_bad_prompt_loop_contract" "../../../core/6502/ui_wizard.s" \
    "ui_wizard_prompt_two_digit:|||jsr wizard_prompt_bad_value|||jmp !wiz_num_loop-"
check_static_contract "c64_disk_prompt_dismiss_clears_full_modal_contract" "../common/disk_swap.s" \
    "disk_prompt:|||jsr hal_input_get_key|||jsr ui_clear_full_screen_safe|||jsr msg_init|||jsr hal_storage_init_selected_drive"
check_static_contract "disk_setup_insert_dismiss_clears_modal_contract" "../../../core/6502/ui_disk_setup.s" \
    "uds_show_insert_prompt:|||jsr input_get_modal_dismiss_key|||lda #DISK_UI_RES_OK|||sta disk_ui_result|||jsr uds_clear_after_modal"
check_static_contract "load_resume_suppresses_tier_loading_message_contract" "../../../core/6502/game_loop.s" \
    "load_resume_game:|||jsr tier_invalidate_state|||jsr tier_restore_after_overlay"
check_static_contract "learn_spell_followup_contract" "../../../core/6502/player_gain_spell_impl.s" \
    "item_gain_spell:|||jsr input_prepare_modal_dismiss_key|||jsr spell_list_display|||jsr hal_input_get_key|||jsr pm_pick_visible_spell"
check_static_contract "book_prompt_fresh_key_contract" "../../../core/6502/player_item_select.s" \
    "piw_select_filtered_inv:|||jsr piw_prompt_filtered_inv|||jsr input_prepare_followup_key|||jsr hal_input_get_key|||piw_select_filtered_inv_key:|||jsr piw_pick_filtered_inv_key"
check_static_contract "c64_wait_release_physical_key_contract" "input.s" \
    "input_wait_release:|||!iwr_wait:|||lda KBDBUF_COUNT|||bne !iwr_drain-|||jsr input_run_key_held|||bne !iwr_wait-|||lda KBDBUF_COUNT"
check_static_contract "c64_charset_switch_locked_before_irq_input_contract" "input.s" \
    "input_get_key:|||lda #BANK_NO_BASIC|||sta \$01|||jsr c64_install_ram_irq_vectors|||jsr input_lock_charset_switch|||cli|||!igk_poll:"
check_static_contract "c64_charset_switch_locked_before_irq_release_contract" "input.s" \
    "input_wait_release:|||lda #BANK_NO_BASIC|||sta \$01|||jsr c64_install_ram_irq_vectors|||jsr input_lock_charset_switch|||cli|||!iwr_drain:"
# Nest gold calls random_floor_in_room in the dungeon-generation overlay after
# item_spawn_level has loaded OVL_CHEST, then restores the caller overlay.
check_static_contract "nest_gold_restores_generation_overlay_contract" "main.s" \
    "tramp_spawn_nest_gold:|||lda current_overlay|||pha|||lda #OVL_DUNGEON_GEN|||jsr overlay_load_no_kernal|||jsr spawn_nest_gold|||pla|||jsr overlay_load_no_kernal"
# Special rooms run in OVL.GEN (2026-11-08): monster population loads it back
# too, if anything replaced it after generation.
check_static_contract "special_room_monsters_restore_generation_overlay_contract" "../../../build/trampolines/c64_trampolines.inc" \
    "tramp_spawn_special_room_monsters:|||lda #OVL_DUNGEON_GEN|||jsr overlay_load|||jsr spawn_special_room_monsters"
check_static_contract "c64_input_restores_bank_before_irq_contract" "input.s" \
    "input_get_key:|||jsr KERNAL_GETIN|||sta igk_key|||sei|||pla|||sta \$01|||jsr c64_install_ram_irq_vectors|||plp|||lda igk_key"
check_static_contract "inventory_overlay_fresh_key_contract" "../../../core/6502/player_items.s" \
    "show_inv_and_select:|||jsr input_prepare_selectable_overlay_key|||jsr tramp_ui_inv_select_display|||jsr input_get_followup_key"
check_static_contract "inventory_overlay_items_reload_contract" "../../../core/6502/player_items.s" \
    "show_inv_and_select:|||jsr ui_view_restore_modal_overlay|||ldx piw_return_overlay|||lda #OVL_NONE|||sta piw_return_overlay|||txa|||beq !sias_no_overlay_reload+|||jsr overlay_load|||brk|||!sias_overlay_loaded:|||jsr hal_overlay_post_reload"
check_static_absence_contract "inventory_overlay_no_stack_probe_contract" "../../../core/6502/player_items.s" \
    "\$0102,x|||\$0104,x"
check_static_contract "c64_hal_overlay_post_reload_contract" "main.s" \
    "hal_overlay_post_reload:|||sei|||jsr hal_irq_install_runtime|||lda #BANK_NO_KERNAL|||sta hal_memory_cpu_port|||rts"
check_static_contract "levelup_magic_deferred_contract" "../../../core/6502/combat.s" \
    "combat_apply_levelup:|||#if HAL_PLATFORM_LEVELUP_MAGIC_USES_TRAMPOLINE|||lda #1|||sta levelup_magic_pending|||#else|||jsr magic_recalc_mana|||jmp msg_build_levelup"
check_static_contract "levelup_magic_main_loop_contract" "../../../core/6502/game_loop.s" \
    "main_loop:|||lsr levelup_magic_pending|||bcc !no_levelup_magic+|||jsr tramp_magic_recalc_mana|||jsr tramp_magic_check_new_spells|||jsr status_draw|||!no_levelup_magic:"
check_static_contract "item_action_inventory_overlay_hint_contract" "../../../core/6502/item_actions_overlay.s" \
    "item_action_select_filtered_inv:|||jsr item_action_get_key|||cmp #\$3f|||lda #OVL_ITEMS|||sta piw_return_overlay|||jmp piw_select_filtered_inv_key"
check_static_contract "orb_of_draining_holy_orb_contract" "../../../core/6502/player_magic_execute_overlay.s" \
    "ped_s17:|||jsr math_dice|||jmp eff_ball_holy"
check_static_contract "spell_recharge_inventory_overlay_hint_contract" "../../../core/6502/player_magic_execute_overlay.s" \
    "pmx_pick_recharge_item:|||jsr hal_input_get_key|||cmp #\$3f|||lda current_overlay|||sta piw_return_overlay|||jmp piw_select_filtered_inv_key"
check_static_contract "identify_scroll_resident_completion_contract" "../../../core/6502/item_actions_overlay.s" \
    "irs_effect_identify:|||jmp eff_identify_scroll_resident"
check_static_contract "itemdesc_armor_brackets_screen_code_contract" "../../../core/6502/item_desc_banked.s" \
    "!idps_ring:|||lda #\$1b                    // '[' screen code|||lda #\$1d                    // ']' screen code|||!idps_armor:|||lda #\$1b                    // '[' screen code|||lda #\$1d                    // ']' screen code|||!idps_ring_p1:"
check_static_contract "save_split_item_stats_contract" "../../shared/save.s" \
    "save_block_table_pre_inventory:|||save_block_desc_inventory:|||:save_block_desc(inv_item_id, 8 * TOTAL_INV_SLOTS)|||save_block_table_pre_inventory_end:|||:save_block_desc(si_item_id, 8 * STORE_TOTAL_SLOTS)|||save_block_table_floor_items_direct:|||:save_block_desc(fi_qty, MAX_FLOOR_ITEMS)|||:save_block_desc(fi_meta_hi, MAX_FLOOR_ITEMS)|||:save_block_desc(fi_to_hit, MAX_FLOOR_ITEMS)|||:save_block_desc(fi_to_dam, MAX_FLOOR_ITEMS)|||:save_block_desc(fi_to_ac, MAX_FLOOR_ITEMS)|||save_write_floor_items:|||lda #<save_block_table_floor_items_direct|||jsr save_write_block_table|||jsr floor_item_get_qty_hi_x|||jsr floor_item_get_p1_x|||lda #<SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE|||jsr save_write_block_table|||load_read_floor_items:|||lda #<save_block_table_floor_items_direct|||jsr load_read_block_table|||lda #<SAVE_BLOCK_FLOOR_ITEMS_STAT_TABLE|||jsr load_read_block_table|||jmp save_sanitize_floor_ids"
check_static_contract "item_action_messages_stat_desc_contract" "../../../core/6502/item.s" \
    "Build message: \"You picked up a <name>.\"|||lda fi_add_id|||jsr item_append_desc|||Build message: \"You drop a <name>.\"|||lda fi_add_id|||jsr item_append_desc|||item_append_desc:|||jsr item_append_name|||and #IF_IDENTIFIED"
check_static_contract "equip_action_messages_stat_desc_contract" "../../../core/6502/player_item_commands.s" \
    "Build message: \"YOU ARE WIELDING A <name>.\"|||jmp piw_report_item_use|||piw_report_item_use:|||lda piw_item_id|||jsr item_append_desc|||Build message: \"YOU TAKE OFF THE <name>.\"|||jmp piw_report_item_use"
check_static_contract "throw_action_messages_stat_desc_contract" "../../../core/6502/throw.s" \
    "tw_msg_item_prefix:|||jsr tw_stage_saved_item_fields|||lda tw_item_id|||jsr item_append_desc|||tw_stage_saved_item_fields:|||lda tw_save_to_hit|||sta fi_add_to_hit|||lda tw_save_to_dam|||sta fi_add_to_dam|||lda tw_save_flags|||sta fi_add_flags"
check_static_contract "equip_overlay_fresh_key_contract" "../../../core/6502/player_items.s" \
    "show_equip_and_select:|||jsr input_prepare_selectable_overlay_key|||jsr tramp_ui_equip_select_display|||jsr input_get_followup_key"
check_static_contract "spell_list_overlay_fresh_key_contract" "../../../core/6502/player_magic.s" \
    "!pm_psc_show_list:|||jsr input_prepare_selectable_overlay_key|||jsr tramp_spell_list_display|||jsr input_get_followup_key"
check_static_contract "overcast_faint_more_contract" "../../../core/6502/player_magic.s" \
    "ldx #HSTR_PM_NO_MANA|||jsr huff_print_msg|||jsr msg_show_more|||jsr hal_input_get_key"
check_static_contract "paralysis_final_tick_message_contract" "../../../core/6502/game_loop.s" \
    "lda zp_eff_paralyze|||beq !not_paralyzed+|||cmp #1|||bne !paralyzed_tick+|||jsr msg_clear|||!paralyzed_tick:|||jsr turn_post_action"
check_static_contract "earthquake_trampoline_no_hidden_kernal_load_contract" "main.s" \
    "tramp_eff_earthquake:|||sei|||lda #BANK_NO_KERNAL|||sta \$01|||jsr eff_earthquake_banked|||jmp c64_banked_ret|||tramp_item_exchange:"
check_static_contract "c64_banked_ret_restores_bank_contract" "main.s" \
    "c64_banked_ret:|||pla|||sta \$01|||plp|||rts"
check_static_contract "chest_loot_gen_overlay_no_hidden_kernal_contract" "../../../core/6502/chest_loot.s" \
    "chest_fulfill_loot:|||lda #OVL_DUNGEON_GEN|||#if HAL_PLATFORM_CHEST_LOOT_LOAD_NO_KERNAL|||jsr overlay_load_no_kernal|||jsr hal_platform_runtime_resync|||!cfl_loaded:|||jsr loot_generate_pending|||jsr hal_platform_runtime_resync"
check_static_contract "monster_drops_before_turn_contract" "../../../core/6502/game_loop_helpers.s" \
    "turn_post_action_searchable_or_die:|||jsr chest_fulfill_loot|||jsr turn_post_action"
check_static_contract "monster_drops_staged_on_kill_contract" "../../../core/6502/combat.s" \
    "combat_note_kill:|||ldx cmb_type|||jsr monster_death_stage|||lda zp_game_flags"
check_static_contract "chest_loot_c64_ego_overlay_return_contract" "../../../core/6502/chest_loot.s" \
    "jsr roll_enchantment|||#if HAL_PLATFORM_CHEST_LOOT_EGO_MODAL_TRAMP|||jsr tramp_roll_ego_type_modal|||sta fi_add_ego"
check_static_contract "chest_loot_object_drop_marks_redraw_contract" "../../../core/6502/chest_loot.s" \
    "!clpo_qty_done:|||jsr floor_item_add|||bcc !clpo_object_done+|||inc zp_dirty_count|||!clpo_object_done:|||jsr floor_item_add|||bcc !clpo_gold_done+|||inc zp_dirty_count|||!clpo_gold_done:"
check_static_contract "chest_search_vms_discovery_only_contract" "../../../core/6502/chest_search.s" \
    "and #CHEST_P1_TRAP_FOUND|||bne !csr_found+|||ldx #HSTR_CHEST_FOUND_TRAP|||jsr huff_print_msg|||!csr_found:"
check_static_contract "spell_execute_dedicated_overlay_contract" "../../../build/trampolines/c64_trampolines.inc" \
    "tramp_spell_execute_selected:|||lda #OVL_SPELL|||jsr overlay_load_no_kernal|||jsr spell_execute_selected|||jmp tramp_sr_epilogue"
check_static_contract "priest_sense_surroundings_dispatch_contract" "../../../core/6502/player_magic_execute_overlay.s" \
    "ped_tbl_lo:|||.byte <(ped_s20-1), <(PMX_EARTHQUAKE_TARGET-1), <(ped_s22-1), <(ped_s23-1)|||ped_tbl_hi:|||.byte >(ped_s20-1), >(PMX_EARTHQUAKE_TARGET-1), >(ped_s22-1), >(ped_s23-1)|||ped_s22:|||jmp PMX_MAP_AREA_TARGET"
check_static_contract "wizard_reveal_uses_spell_overlay_contract" "../../../build/trampolines/c64_trampolines.inc" \
    "tramp_reveal_floorplan:|||lda #OVL_SPELL|||jsr overlay_load_no_kernal|||jsr eff_reveal_floorplan|||jmp tramp_sr_epilogue"
check_static_contract "c64_game_over_returns_to_title_contract" "main.s" \
    "game_over_prompt:|||lda #OVL_DEATH|||jsr overlay_load|||bcc !overlay_ok+|||jmp title_enter_menu|||!overlay_ok:|||sei|||dec \$01|||jmp game_restart_overlay"
check_static_contract "title_screen_clear_ownership_contract" "../common/title_screen.s" \
    "title_clear_full_screen:|||jsr hal_screen_clear_row|||cmp #SCREEN_ROWS|||title_clear_below_menu:|||lda #TITLE_CLEAR_FIRST_ROW|||sta title_clear_row|||jsr hal_screen_clear_row|||cmp #TITLE_CLEAR_AFTER_LAST_ROW|||title_load_and_draw:|||jsr title_clear_full_screen|||jsr title_render_data|||title_fallback_render:|||jsr title_clear_full_screen"
check_static_contract "c64_title_enter_menu_calls_trampoline_contract" "main.s" \
    "title_enter_menu:|||jsr tramp_title_draw_screen|||jsr msg_init|||jsr title_show_sysinfo|||jsr title_draw_menu"
check_static_contract "c64_title_reentry_uses_owned_clear_contract" "main.s" \
    "c64_title_draw_entry:|||jsr title_clear_full_screen|||jsr title_load_and_draw|||jmp title_clear_below_menu"
check_static_contract "modal_restore_uses_safe_full_clear_contract" "../../../core/6502/ui_restore.s" \
    "ui_view_redraw_gameplay_view:|||jsr ui_reset_message_state|||#if HAL_PLATFORM_RESTORE_TIER_AFTER_OVERLAY|||jsr tier_restore_after_overlay|||#endif|||jsr ui_clear_full_screen_safe|||jsr viewport_update|||jsr render_viewport|||jmp status_draw"
check_static_contract "c64_look_overlay_cleanup_contract" "look_trampoline.s" \
    "tramp_do_look:|||lda #OVL_MODAL_MISC|||jsr overlay_load_no_kernal|||bcs !done+|||jsr do_look|||!done:|||jmp tramp_sr_epilogue"
check_static_contract "c64_hidden_kernal_irq_vector_contract" "main.s" \
    "c64_irq_hidden_rom:|||lda \$01|||pha|||lda #BANK_NO_KERNAL|||sta \$01|||lda \$dc0d|||lda \$dd0d|||lda \$d019|||sta \$d019|||pla|||sta \$01|||rti|||c64_install_ram_irq_vectors:|||lda #BANK_NO_KERNAL|||sta \$01|||sta \$fffa|||sta \$fffe|||sta \$fffb|||sta \$ffff|||overlay_load_no_kernal:|||pha|||lda #BANK_NO_BASIC|||sta \$01|||cli|||pla|||jsr overlay_load|||sei|||jsr c64_install_ram_irq_vectors|||lda #BANK_NO_KERNAL"
check_static_contract "c64_modal_ego_restores_io_contract" "main.s" \
    "tramp_roll_ego_type_modal:|||lda \$01|||pha|||lda #BANK_NO_ROMS|||jsr roll_ego_type|||pla|||sta \$01|||plp|||tya|||rts"
check_static_contract "c64_disk_call_preserves_args_contract" "main.s" \
    "c64_disk_call:|||lda \$01|||sta c64_disk_call_saved_bank|||lda #\$36|||sta \$01|||cli|||pla|||tay|||pla|||tax|||pla|||!cdc_jsr:|||jsr \$ffff"
check_static_contract "c64_safe_iec_eoi_vectors_contract" "main.s" \
    "jsr \$ff8a|||c64_disk_call:|||jsr c64_apply_safe_iec_vectors|||c64_basin_safe:|||lda KERNAL_DFLTN|||beq c64_acptr_safe|||c64_acptr_safe:|||!cas_vb:|||bit \$d011|||bpl !cas_vb-|||c64_acptr_eoi_resume:|||jmp \$ee20|||c64_iload_safe:|||jsr c64_acptr_safe|||c64_safe_iec_active:|||c64_apply_safe_iec_vectors:|||platform_main_loop_begin_c64:|||jsr c64_apply_safe_iec_vectors|||c64_boot_pre_test_init:|||jsr c64_safe_iec_install|||c64_safe_iec_install:"
check_static_contract "item_cat_sector0_magic_and_named_eoi_contract" "../common/item_catalog_records.s" \
    "lda icr_sec_idx|||bne !icr_u1_window+|||lda #4|||jsr icr_send_u1_bp|||jsr icr_verify_magic|||lda icr_bp_pos|||jsr icr_send_bp|||!icr_by_name:|||jsr icr_open_cmd|||jsr hal_storage_open|||bcs !icr_wrong_disk+|||jsr icr_drive_ok|||bcs !icr_wrong_disk+|||jsr icr_chkin_ok|||!icr_read_named:|||jsr icr_read_sector_buf"
check_static_contract "c64_game_over_overlay_exit_contract" "main.s" \
    "game_restart_overlay:|||lda #>(title_enter_menu - 1)|||pha|||lda #<(title_enter_menu - 1)|||pha|||jmp platform_runtime_resync_c64"
check_static_contract "c64_save_media_hal_contract" "../../shared/save.s" \
    "!save_wrong_media:|||jsr hal_storage_save_media_status|||cmp #HAL_STORAGE_STATUS_WRONG_MEDIA|||jsr tramp_disk_prepare_selected|||bcc !save_media_ok+"
check_static_contract "c64_storage_classifier_export_contract" "hal/storage.s" \
    ".label hal_storage_save_media_status = disk_save_media_status"
check_static_contract "c64_storage_diag_export_contract" "hal/storage.s" \
    ".label hal_storage_diag_code = disk_status|||.label hal_storage_diag_device = save_device"
check_static_contract "c64_save_stream_overlay_safe_io_contract" "hal/storage.s" \
    ".label hal_storage_chkout = c64_disk_chkout|||.label hal_storage_chrin = c64_disk_chrin|||.label hal_storage_chrout = c64_disk_chrout|||.label hal_storage_clrchn = c64_disk_clrchn|||.label hal_storage_readst = c64_disk_readst|||.label hal_storage_load = c64_disk_load"
check_static_contract "c64_save_trampoline_overlay_contract" "main.s" \
    "save_game:|||lda #OVL_STORAGE|||jsr overlay_load_no_kernal|||jsr save_game_impl|||load_game:|||lda #OVL_STORAGE|||jsr overlay_load_no_kernal|||jsr load_game_impl"
check_static_contract "c64_command_status_byte1_timeout_contract" "main.s" \
    "c64_read_open_cmd_status_cleared:|||jsr c64_disk_chrin|||pha|||jsr c64_disk_readst|||and #\$02|||sta cdrs_lost|||pla|||jsr c64_disk_chrin|||pha|||jsr c64_disk_readst|||and #\$02|||beq !crocs_d1_ok+|||sta cdrs_lost|||pla|||pla|||jmp !crocs_done+|||!crocs_d1_ok:|||jsr storage_status_from_dos_digits"
check_static_contract "save_slot_read_name_drains_cmd_status_contract" "../common/save_slot_menu.s" \
    "save_slot_read_name:|||lda #3|||sta save_slot_probe_tries|||jsr SAVE_CHRIN|||pha|||jsr SAVE_READST|||tax|||and #\$02|||sta save_slot_probe_lost|||txa|||bne !drained+|||!drain:|||jsr SAVE_CHRIN|||cmp #\$0d|||beq !drained+|||jsr SAVE_READST|||beq !drain-|||!drained:|||jsr save_restore_channels|||pla"
check_static_contract "c64_iload_safe_timeout_cleanup_contract" "main.s" \
    "c64_iload_safe:|||jsr c64_acptr_safe|||sta KERNAL_EAL|||lda #\$02|||bit KERNAL_STATUS|||bne !cis_fnf+|||jsr c64_acptr_safe|||sta KERNAL_EAH|||lda #\$02|||bit KERNAL_STATUS|||bne !cis_fnf+|||!cis_next:|||lda #8|||sta c64_iload_retries|||!cis_loop:|||jsr c64_acptr_safe|||bit KERNAL_STATUS|||beq !cis_store+|||dec c64_iload_retries|||bne !cis_loop-|||beq !cis_fnf+|||!cis_fnf:|||jsr \$edef|||jsr \$f642|||jmp \$f704"
run_vice_resource_contract

# Collect selected unit and smoke suites (respecting TEST_FILTER)
C64_UNIT_SPECS=()
C64_SMOKE_SPECS=()
C64_UNIT_COLLECT_DIR="$TMPDIR/unit_jobs"
mkdir -p "$C64_UNIT_COLLECT_DIR"
C64_COLLECT_MODE=1
register_all_suites
C64_COLLECT_MODE=0

# Pre-build shared C64 assets and deduplicated product variants needed by selected smokes
need_disk64=0
need_shared_assets=0
needed_variants=()
has_variant_key() {
    local needle="$1" v
    for v in "${needed_variants[@]}"; do
        [ "$v" = "$needle" ] && return 0
    done
    return 1
}

for spec in "${C64_SMOKE_SPECS[@]}"; do
    fn="${spec#*|}"
    if c64_suite_needs_disk64 "$fn"; then
        need_disk64=1
    fi
    for vkey in $(c64_variant_spec_for_fn "$fn"); do
        need_shared_assets=1
        if ! has_variant_key "$vkey"; then
            needed_variants+=("$vkey")
        fi
    done
done

if [ "$need_disk64" -eq 1 ]; then
    prebuild_log="$TMPDIR/prebuild_disk64.log"
    if ! make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" disk64 >"$prebuild_log" 2>&1; then
        echo "FAIL (prebuild disk64 error)"
        tail -30 "$prebuild_log"
        exit 1
    fi
elif [ "$need_shared_assets" -eq 1 ]; then
    prebuild_log="$TMPDIR/prebuild_assets.log"
    if ! make -s -C .. ../../build/c64/boot.prg ../../build/c64/bootart64.prg ../../build/c64/title ../../build/c64/monster.cat.stamp >"$prebuild_log" 2>&1; then
        echo "FAIL (prebuild shared C64 asset error)"
        tail -30 "$prebuild_log"
        exit 1
    fi
fi

if [ "$need_shared_assets" -eq 1 ]; then
    rm -rf "$C64_SHARED_ASSETS_DIR"
    mkdir -p "$C64_SHARED_ASSETS_DIR"
    cp -p "$C64_BUILD_OUT"/boot.prg "$C64_BUILD_OUT"/bootart64.prg "$C64_BUILD_OUT"/title "$C64_BUILD_OUT"/monster.* "$C64_BUILD_OUT"/item.* "$C64_SHARED_ASSETS_DIR"/
fi

if [ "${#needed_variants[@]}" -gt 0 ]; then
    mkdir -p "$C64_VARIANTS_DIR"
    if [ "$TEST_JOBS_RESOLVED" -eq 1 ] || [ "${#needed_variants[@]}" -eq 1 ]; then
        for vkey in "${needed_variants[@]}"; do
            c64_prebuild_variant "$vkey"
        done
    else
        if ! printf '%s\n' "${needed_variants[@]}" | xargs -P "$TEST_JOBS_RESOLVED" -n 1 bash "$RUN_TESTS64_DIR/run_tests.sh" --prebuild-variant; then
            echo "FAIL (prebuild variant worker aborted)"
            exit 1
        fi
    fi
fi

# Run unit tests
if [ "${#C64_UNIT_SPECS[@]}" -gt 0 ]; then
    if [ "$TEST_JOBS_RESOLVED" -eq 1 ]; then
        for ((idx = 0; idx < ${#C64_UNIT_SPECS[@]}; idx++)); do
            JOB_ARGS=()
            # shellcheck disable=SC1090
            source "$C64_UNIT_COLLECT_DIR/job_${idx}.spec"
            run_test "${JOB_ARGS[@]}"
        done
    else
        echo "  running ${#C64_UNIT_SPECS[@]} unit suites (jobs=$TEST_JOBS_RESOLVED)..."
        seq 0 $((${#C64_UNIT_SPECS[@]} - 1)) | xargs -P "$TEST_JOBS_RESOLVED" -n 1 bash "$RUN_TESTS64_DIR/run_tests.sh" --worker "$C64_UNIT_COLLECT_DIR"
        for ((idx = 0; idx < ${#C64_UNIT_SPECS[@]}; idx++)); do
            if [ -f "$C64_UNIT_COLLECT_DIR/job_${idx}.out" ]; then
                cat "$C64_UNIT_COLLECT_DIR/job_${idx}.out"
            fi
            if [ -s "$C64_UNIT_COLLECT_DIR/job_${idx}.counts" ]; then
                read -r w_pass w_fail w_total < "$C64_UNIT_COLLECT_DIR/job_${idx}.counts"
                PASS=$((PASS + w_pass))
                FAIL=$((FAIL + w_fail))
                TOTAL=$((TOTAL + w_total))
            else
                echo "  ${C64_UNIT_SPECS[$idx]}: FAIL (worker produced no result)"
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
            fi
        done
    fi
fi

# Run smoke tests
if [ "${#C64_SMOKE_SPECS[@]}" -gt 0 ]; then
    C64_SMOKE_COLLECT_DIR="$TMPDIR/smoke_jobs"
    mkdir -p "$C64_SMOKE_COLLECT_DIR"
    if [ "$TEST_JOBS_RESOLVED" -eq 1 ]; then
        for spec in "${C64_SMOKE_SPECS[@]}"; do
            fn="${spec#*|}"
            "$fn"
        done
    else
        for ((idx = 0; idx < ${#C64_SMOKE_SPECS[@]}; idx++)); do
            spec="${C64_SMOKE_SPECS[$idx]}"
            sname="${spec%%|*}"
            fn="${spec#*|}"
            {
                printf 'JOB_KIND=smoke\n'
                printf 'JOB_NAME=%q\n' "$sname"
                printf 'JOB_FN=%q\n' "$fn"
            } > "$C64_SMOKE_COLLECT_DIR/job_${idx}.spec"
        done
        echo "  running ${#C64_SMOKE_SPECS[@]} smoke suites (jobs=$TEST_JOBS_RESOLVED)..."
        seq 0 $((${#C64_SMOKE_SPECS[@]} - 1)) | xargs -P "$TEST_JOBS_RESOLVED" -n 1 bash "$RUN_TESTS64_DIR/run_tests.sh" --worker "$C64_SMOKE_COLLECT_DIR"
        for ((idx = 0; idx < ${#C64_SMOKE_SPECS[@]}; idx++)); do
            spec="${C64_SMOKE_SPECS[$idx]}"
            sname="${spec%%|*}"
            if [ -f "$C64_SMOKE_COLLECT_DIR/job_${idx}.out" ]; then
                cat "$C64_SMOKE_COLLECT_DIR/job_${idx}.out"
            fi
            if [ -s "$C64_SMOKE_COLLECT_DIR/job_${idx}.counts" ]; then
                read -r w_pass w_fail w_total < "$C64_SMOKE_COLLECT_DIR/job_${idx}.counts"
                PASS=$((PASS + w_pass))
                FAIL=$((FAIL + w_fail))
                TOTAL=$((TOTAL + w_total))
            else
                echo "  $sname: FAIL (worker produced no result)"
                FAIL=$((FAIL + 1))
                TOTAL=$((TOTAL + 1))
            fi
        done
    fi
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed (of $TOTAL suites) ==="
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
