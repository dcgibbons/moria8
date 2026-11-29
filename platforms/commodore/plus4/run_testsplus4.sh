#!/bin/bash
# run_testsplus4.sh — Assemble and run Plus/4 runtime smoke tests in VICE.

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
    else
        command java "$@"
    fi
}
PLUS4_DIR="${PLUS4_DIR:-$REPO_ROOT/platforms/commodore/plus4}"
cd "$PLUS4_DIR"
PLUS4_TEST_OUT="${PLUS4_TEST_OUT:-../../../build/test/plus4}"
mkdir -p "$PLUS4_TEST_OUT"
PLUS4_TEST_OUT="$(cd "$PLUS4_TEST_OUT" && pwd)"
# Temp files under build/, never the shared /tmp (AGENTS.md rule 9): each run
# gets its own directory, and runs older than six hours are cleared here, so
# leftovers cannot pile up (2026-11-01: /tmp held thousands of test images).
mkdir -p ../../../build/test/plus4/tmp
find ../../../build/test/plus4/tmp -mindepth 1 -maxdepth 1 -mmin +360 -exec rm -rf {} +
TMPDIR=$(cd ../../../build/test/plus4/tmp && mktemp -d "$(pwd)/run.XXXXXX")
export TMPDIR
export PYTHONDONTWRITEBYTECODE=1
cleanup() {
    rm -f ./*.prg ./*.sym ./*.vs tests/*.prg tests/*.sym tests/*.vs
    if [ -n "${TMPDIR:-}" ] && [ -d "$TMPDIR" ]; then
        rm -rf "$TMPDIR"
    fi
}
trap cleanup EXIT

KICKASS="${KICKASS:-$REPO_ROOT/tools/kickass/KickAss.jar}"
case "$KICKASS" in
    /*) ;;
    *) KICKASS="$(pwd)/$KICKASS" ;;
esac

make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" ensure-kickass || exit 1
python3 -B ../../../tools/gen_trampolines.py --port plus4 --output ../../../build/trampolines/plus4_trampolines.inc || exit 1

VICE="${VICEPLUS4:-$(command -v xplus4 2>/dev/null || printf 'xplus4')}"
C1541="${C1541:-$(command -v c1541 2>/dev/null || printf 'c1541')}"

# Images with the monster catalog: MONSTER.IDX's sector table for where
# MONSTER.CAT1-4 landed on this image (tools/catalog_disk.py fix).
c1541_catalog() {
    "$C1541" "$@" || return
    local img="" prev="" arg
    for arg in "$@"; do
        [ "$prev" = "-attach" ] && img="$arg"
        prev="$arg"
    done
    if [ -n "$img" ]; then
        python3 -B "$REPO_ROOT/tools/catalog_disk.py" fix "$img" && \
        python3 -B "$REPO_ROOT/tools/catalog_disk.py" item-fix "$img"
    fi
}

TEST_FILTER="${TEST_FILTER:-}"
TEST_UNIT_TIMEOUT="${TEST_UNIT_TIMEOUT:-30}"
TEST_UNIT_TIMEOUT_RETRIES="${TEST_UNIT_TIMEOUT_RETRIES:-1}"
PASS=0
FAIL=0
TOTAL=0

plus4_run_with_unit_timeout() {
    local log_file="$1"
    shift

    UNIT_TIMED_OUT=0
    UNIT_RETRIED=0
    local attempt=0
    local rc=0
    while :; do
        [ -n "$log_file" ] && : > "$log_file"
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

suite_selected() {
    local name
    if [ -z "$TEST_FILTER" ]; then
        return 0
    fi
    for name in "$@"; do
        if [ -n "$name" ] && [[ "$name" =~ $TEST_FILTER ]]; then
            return 0
        fi
    done
    return 1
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

run_vice_resource_contract_plus4() {
    local name="vice_resource_contract_plus4"
    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    if python3 - "$REPO_ROOT/platforms/commodore/plus4" <<'PY'
from pathlib import Path
import ast
import sys

root = Path(sys.argv[1])
bad = []

def check_tokens(label: str, values: list[str]) -> None:
    missing = [flag for flag in ("-config", "-default", "+saveres", "+autostart-delay-random") if flag not in values]
    if "-config" in values:
        config_index = values.index("-config")
        if config_index + 1 >= len(values) or values[config_index + 1] != "vice_config()":
            missing.append("-config vice_config(<vice>) (tools/vice_config.py)")
    if missing:
        bad.append(f"{label}: missing {', '.join(missing)}")

for path in sorted((root / "tests").glob("*.py")) + [root / "harnessplus4.py"]:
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
        check_tokens(path.name, values)

if bad:
    print("; ".join(bad))
    raise SystemExit(1)
PY
    then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        FAIL=$((FAIL + 1))
    fi
}

make_product_out() {
    mktemp -d "$TMPDIR/moria8-plus4-$1.XXXXXX"
}

run_test() {
    local name="$1"
    local source="$2"
    shift 2

    if ! suite_selected "$name"; then
        return
    fi

    local prg_dir base prg vs
    prg_dir=$(mktemp -d "$TMPDIR/test_${name}.XXXXXX")
    base="$(basename "${source%.s}")"
    prg="$prg_dir/${base}.prg"
    vs="$prg_dir/${base}.vs"

    TOTAL=$((TOTAL + 1))
    java -jar "$KICKASS" "$source" -libdir "$REPO_ROOT/platforms/commodore/c64" -define PLUS4 -symbolfiledir "$prg_dir" -vicesymbols -o "$prg" >/dev/null || {
        echo "FAIL: $name (assembly)"
        rm -rf -- "$prg_dir"
        FAIL=$((FAIL + 1))
        return
    }

    if python3 -u ./harnessplus4.py --name "$name" --prg "$prg" --vs "$vs" --vice "$VICE" --timeout 5 --connect-timeout 12 "$@"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    rm -rf -- "$prg_dir"
}

run_disk_media_probe() {
    local name="$1"
    shift

    if ! suite_selected "$name" "$@"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    if python3 -u ../disk_media_probe.py --scenario "$name" --platform plus4 --c1541 "$C1541"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_media_drive8_attach_read_write() {
    if ! suite_selected "media_drive8_attach_read_write"; then
        return
    fi
    run_disk_media_probe "media_drive8_attach_read_write"
}

run_media_drive9_attach_read_write() {
    if ! suite_selected "media_drive9_attach_read_write"; then
        return
    fi
    run_disk_media_probe "media_drive9_attach_read_write"
}

run_media_drive10_11_device_probe() {
    if ! suite_selected "media_drive10_11_device_probe" "alternate_drive10_11_save_load_smoke"; then
        return
    fi
    run_disk_media_probe "media_drive10_11_device_probe" "alternate_drive10_11_save_load_smoke"
}

run_plus4_static_contracts() {
    local name="plus4_static_contracts"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    if python3 - <<'PY'
from pathlib import Path

root = Path("../../..").resolve()
player_items = (root / "core" / "6502" / "player_items.s").read_text().splitlines()
item_actions_overlay = (root / "core" / "6502" / "item_actions_overlay.s").read_text().splitlines()
main = (root / "platforms" / "commodore" / "plus4" / "main.s").read_text().splitlines()
look_trampoline = (root / "platforms" / "commodore" / "plus4" / "look_trampoline.s").read_text().splitlines()

def has_ordered_chain(lines: list[str], tokens: list[str], window: int = 40) -> bool:
    for i, line in enumerate(lines):
        if tokens[0] not in line:
            continue
        pos = i
        for token in tokens[1:]:
            for j in range(pos + 1, min(pos + 1 + window, len(lines))):
                if token in lines[j]:
                    pos = j
                    break
            else:
                break
        else:
            return True
    return False

if any("$0102,x" in line or "$0104,x" in line for line in player_items):
    print("core/6502/player_items.s must not probe raw 6502 return addresses ($0102,x / $0104,x)")
    raise SystemExit(1)

if not has_ordered_chain(player_items, [
    "show_inv_and_select:",
    "ldx piw_return_overlay",
    "lda #OVL_NONE",
    "sta piw_return_overlay",
    "jsr overlay_load",
    "brk",
    "#if !HAL_PLATFORM_AUX_PERSISTENT_DATA",
    "jsr hal_overlay_post_reload",
], window=40):
    print("core/6502/player_items.s inventory selector must return to outer overlays and call hal_overlay_post_reload after reloading the caller overlay")
    raise SystemExit(1)

if not has_ordered_chain(main, [
    "hal_overlay_post_reload:",
    "jsr plus4_install_ram_irq_vectors",
    "plus4_bank_ram",
], window=6):
    print("Plus/4 hal_overlay_post_reload must install RAM IRQ vectors and bank RAM visible")
    raise SystemExit(1)

if not has_ordered_chain(item_actions_overlay, [
    "item_action_select_filtered_inv:",
    "jsr item_action_get_key",
    "cmp #$3f",
    "lda #OVL_ITEMS",
    "sta piw_return_overlay",
    "jmp piw_select_filtered_inv_key",
]):
    print("Plus/4 item overlay must mark ?-opened inventory selectors as returning to OVL_ITEMS")
    raise SystemExit(1)

if not has_ordered_chain(look_trampoline, [
    "tramp_do_look:",
    "lda #OVL_MODAL_MISC",
    "jsr overlay_load_no_kernal",
    "bcs !done+",
    "jsr do_look",
    "!done:",
    "jmp tramp_sr_epilogue",
]):
    print("Plus/4 LOOK must clean up through tramp_sr_epilogue after both overlay success and failure")
    raise SystemExit(1)
PY
    then
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        FAIL=$((FAIL + 1))
    fi
}

run_plus4_visibility_layout_contract() {
    local name="plus4_visibility_layout_contract"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    if make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" ../../build/plus4/moria4.prg >/dev/null && \
        python3 - "$REPO_ROOT/build/plus4/main.vs" <<'PY'
from pathlib import Path
import sys

symbols = {}
for raw in Path(sys.argv[1]).read_text().splitlines():
    parts = raw.split()
    if len(parts) >= 3 and parts[0] == "al":
        addr = parts[1].split(":")[-1]
        symbols[parts[2]] = int(addr, 16)

impl = symbols.get(".monster_update_visibility_all_impl")
wrapper = symbols.get(".monster_update_visibility_all")
if impl is None or wrapper is None:
    print("missing Plus/4 monster visibility symbols")
    raise SystemExit(1)
if not (0xF000 <= impl < 0xFFFA):
    print(f"monster_update_visibility_all_impl must live in RuntimeBanked, got ${impl:04x}")
    raise SystemExit(1)
if 0xF000 <= wrapper < 0xFFFA:
    print(f"monster_update_visibility_all wrapper must remain resident, got ${wrapper:04x}")
    raise SystemExit(1)
PY
    then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        FAIL=$((FAIL + 1))
    fi
}

run_plus4_item_catalog_contract() {
    local name="plus4_item_catalog_contract"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    local check_out
    if make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" diskplus4 >/dev/null && \
        check_out=$(python3 -B "$REPO_ROOT/tools/check_item_catalog_ports.py" --port plus4 --if-built c64 2>&1); then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        echo "${check_out:-diskplus4 failed}" | tail -20 | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    fi
}

run_boot_title_smoke() {
    local name="boot_title_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-boot-title-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4" \
        "$smoke_out_rel/plus4/boot4.prg" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/boot4.prg" "moria8" \
        -write "$smoke_plus4/boot4.prg" "boot4" \
        -write "$smoke_plus4/moria4.prg" "moria4" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".input_get_key_poll" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_new_game_to_town_smoke() {
    local name="new_game_to_town_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-new-game-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_NEW_GAME_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_dungeon_entry_smoke() {
    local name="dungeon_entry_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-dungeon-entry-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" && ! suite_selected catalog_spawn_plus4; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DUNGEON_ENTRY_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
    # catalog_spawn_plus4 checks this disk's DL1 monsters.
    DUNGEON_ENTRY_BOOT_D64="$boot_d64"
    DUNGEON_ENTRY_MAIN_VS="$main_vs"
}

# catalog_spawn_plus4 — The monster catalog on the product build: the
# dungeon-entry smoke's disk (its scripted new game goes down to DL1),
# stopped where DL1's monsters are placed (item_spawn_level follows
# monster_spawn_level); the monster table, species table, levels and name
# pointers, and the hidden name pool ($D800, RAM under the ROMs) are checked
# against the catalog. The records come from the drive (direct sector reads).
run_catalog_spawn_smoke() {
    local name="catalog_spawn_plus4"
    if ! suite_selected "$name"; then
        return
    fi
    TOTAL=$((TOTAL + 1))
    echo -n "  $name: "
    if [ -z "${DUNGEON_ENTRY_BOOT_D64:-}" ] || [ ! -f "$DUNGEON_ENTRY_BOOT_D64" ]; then
        echo "FAIL (needs the dungeon_entry_plus4 build)"
        FAIL=$((FAIL + 1))
        return
    fi
    local main_vs="$DUNGEON_ENTRY_MAIN_VS" sym
    local item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi
    local cat_id_lo cat_id_hi catalog_fetch_ext cat_ext_record
    for sym in item_spawn_level monster_table cat_slot_id_lo cr_level cr_name_lo cr_name_hi cat_id_lo cat_id_hi catalog_fetch_ext cat_ext_record; do
        printf -v "$sym" '%s' "$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print toupper(a[2]); exit }' "$main_vs")"
        if [ -z "${!sym}" ]; then
            echo "FAIL (missing $sym in $main_vs)"
            FAIL=$((FAIL + 1))
            return
        fi
    done
    local mon_file="$PLUS4_TEST_OUT/$name.mon" log_file="$PLUS4_TEST_OUT/$name.log"
    local check_log="$PLUS4_TEST_OUT/$name.check.log"
    local ext_dump="$PLUS4_TEST_OUT/$name.ext.bin"
    local cfe_lo="${catalog_fetch_ext:2:2}" cfe_hi="${catalog_fetch_ext:0:2}"
    rm -f "$ext_dump"
    : > "$log_file"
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
        echo "m d800 dbff"
        echo "bank cpu"
        # Exercise disk catalog_fetch_ext across sector & 9-bit ID boundaries (0, 30, 31, 255, 256, 278),
        # copying each 8-byte cat_ext_record slice to $C7A0 + k*8 in unused resident headroom (< $C800).
        printf 'f c7e0 c7e5 20 %s %s 4c e3 c7\n' "$cfe_lo" "$cfe_hi"
        local idx=0 cid cid_lo cid_hi dst_addr
        for cid in 0 30 31 255 256 278; do
            cid_lo=$(printf '%02x' $(( cid & 255 )))
            cid_hi=$(printf '%02x' $(( cid >> 8 )))
            dst_addr=$(printf '%04x' $(( 0xc7a0 + idx * 8 )))
            printf 'f %s %s %s\n' "$cat_id_lo" "$cat_id_lo" "$cid_lo"
            printf 'f %s %s %s\n' "$cat_id_hi" "$cat_id_hi" "$cid_hi"
            echo "r pc=c7e0"
            echo "until \$c7e3"
            printf 't %s %04x %s\n' "$cat_ext_record" $(( 16#$cat_ext_record + 7 )) "$dst_addr"
            idx=$(( idx + 1 ))
        done
        echo "bsave \"$ext_dump\" 0 c7a0 c7cf"
        echo "quit"
    } > "$mon_file"
    plus4_run_with_unit_timeout "$log_file" \
        "$VICE" -config "$(python3 -B "$REPO_ROOT/tools/vice_config.py" "$VICE")" \
        -default +saveres +autostart-delay-random -console -nativemonitor -warp +sound -sounddev dummy \
        -drive8truedrive -drive8type 1541 -attach8rw -8 "$DUNGEON_ENTRY_BOOT_D64" \
        +busdevice9 -drive9type 0 +busdevice10 -drive10type 0 \
        -autostart "$DUNGEON_ENTRY_BOOT_D64" \
        -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 900000000 +remotemonitor +binarymonitor > /dev/null 2>&1
    if [ "$UNIT_TIMED_OUT" -ne 0 ]; then
        echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s)"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! python3 -B ../c128/tests/check_catalog128.py "$log_file" d800 5 >"$check_log" 2>&1; then
        echo "FAIL (catalog species check)"
        tail -3 "$check_log" | sed 's/^/    /'
        echo "    Log: $log_file"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! python3 -B - "$REPO_ROOT" "$ext_dump" <<'PY' >>"$check_log" 2>&1
from pathlib import Path
import sys

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "tools"))
import catalog_disk  # noqa: E402

dump = Path(sys.argv[2]).read_bytes()
recs = catalog_disk.ext_records()
ids = (0, 30, 31, 255, 256, 278)
expected = b"".join(recs[i] for i in ids)
if dump != expected:
    raise SystemExit(f"MONSTER.EXT disk fetch mismatch: got {dump.hex()} want {expected.hex()}")
PY
    then
        echo "FAIL (MONSTER.EXT disk fetch check)"
        tail -3 "$check_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        return
    fi
    echo "PASS ($(tail -1 "$check_log" | sed 's/^PASS: //'))"
    PASS=$((PASS + 1))
}

run_exchange_product_smoke() {
    local name="exchange_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_EXCHANGE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    local mace_slot_hex dagger_slot_hex dagger_def_ego_hex empty_hex
    read -r mace_slot_hex dagger_slot_hex dagger_def_ego_hex empty_hex < <(python3 -B -c 'import sys; sys.path.insert(0, "'"$REPO_ROOT"'/tools"); from item_ids import FI_EMPTY, ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER, ITEM_SLOT_MACE; print(f"0x{ITEM_SLOT_MACE:02x} 0x{ITEM_SLOT_DAGGER:02x} 0x{ITEM_PAGE_DAGGER | 6:02x} 0x{FI_EMPTY:02x}")')

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --expect-byte-symbol ".exchange_product_presses=0x02" \
        --expect-byte-symbol ".exchange_product_refused_turns=0x00" \
        --expect-byte-symbol ".exchange_product_refused_primary=${mace_slot_hex}" \
        --expect-byte-symbol ".exchange_product_primary_id=${dagger_slot_hex}" \
        --expect-byte-symbol ".exchange_product_primary_ego=${dagger_def_ego_hex}" \
        --expect-byte-symbol ".exchange_product_secondary_id=${mace_slot_hex}" \
        --expect-byte-symbol ".exchange_product_secondary_hit=0x01" \
        --expect-byte-symbol ".exchange_product_ring2_id=${empty_hex}" \
        --expect-byte-symbol ".zp_turn_lo=0x01" \
        --expect-byte-symbol ".current_overlay=0x07" \
        --expect-byte-symbol ".exchange_product_r0c0=0x50" \
        --expect-byte-symbol ".exchange_product_r0c9=0x44" \
        --expect-byte-symbol ".exchange_product_r1c0=0x53" \
        --expect-byte-symbol ".exchange_product_r1c11=0x4d" \
        --timeout 30 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_chest_open_product_smoke() {
    local name="chest_open_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_CHEST_OPEN_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    local chest_slot_hex
    chest_slot_hex="$(python3 -B -c 'import sys; sys.path.insert(0, "'"$REPO_ROOT"'/tools"); from item_ids import ITEM_SLOT_LARGE_WOODEN_CHEST as s; print(f"0x{s:02x}")')"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --expect-byte-symbol ".chest_product_path_stage=0x05" \
        --expect-byte-symbol ".chest_product_loot_placed=0x01" \
        --expect-byte-symbol ".zp_dirty_count=0x00" \
        --expect-byte-symbol ".turn_scene_dirty=0x00" \
        --expect-byte-symbol ".chest_product_runtime_state=0x0f" \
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
}

run_balrog_product_smoke() {
    local name="balrog_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_BALROG_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --expect-byte-symbol ".zp_game_flags=0x04" \
        --expect-byte-symbol ".cmb_winner_pending=0x00" \
        --expect-byte-symbol ".zp_mon_count=0x00" \
        --expect-byte-symbol ".zp_player_dlvl=0x01" \
        --expect-screen-symbol ".winner_save_blocked_str:0:0" \
        --timeout 30 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_dungeon_ascent_smoke() {
    local name="dungeon_ascent_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-dungeon-ascent-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DUNGEON_ASCENT_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_disarm_smoke() {
    local name="disarm_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DISARM_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_script_exhausted_wait" \
        --start-symbol ".title_menu_loop" \
        --until-pass \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --expect-byte-symbol ".zp_player_dlvl=0x01" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_overlay_load_smoke() {
    local name="overlay_load_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-overlay-load-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_OVERLAY_LOAD_PRODUCT" \
        "$smoke_out_rel/plus4/boot4.prg" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/boot4.prg" "moria8" \
        -write "$smoke_plus4/boot4.prg" "boot4" \
        -write "$smoke_plus4/moria4.prg" "moria4" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_overlay_load_pass_sym" \
        --fail-symbol ".plus4_test_overlay_load_fail_sym" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_retirement_royal_smoke() {
    local name="retirement_royal_plus4"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$PLUS4_TEST_OUT/$name.build.log"

    if ! suite_selected "$name" "retirement_flow_plus4"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$PLUS4_TEST_OUT"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_RETIREMENT_PRODUCT" \
        buildplus4 >"$build_log" 2>&1; then
        echo "FAIL: $name (product build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/boot4.prg" "moria8" \
        -write "$smoke_plus4/boot4.prg" "boot4" \
        -write "$smoke_plus4/moria4.prg" "moria4" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_retirement_pass_sym" \
        --fail-symbol ".plus4_test_retirement_fail_sym" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_wand_selector_product_smoke() {
    local name="wand_selector_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_WAND_SELECTOR_PRODUCT" \
        "$smoke_out_rel/plus4/boot4.prg" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/boot4.prg" "moria8" \
        -write "$smoke_plus4/boot4.prg" "boot4" \
        -write "$smoke_plus4/moria4.prg" "moria4" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_wand_selector_pass_sym" \
        --fail-symbol ".plus4_test_wand_selector_fail_sym" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_marker_init_smoke() {
    local name="marker_init_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local save_d64="$out_dir/test-marker-init-save.d64"
    local main_vs="$REPO_ROOT/build/plus4/main.vs"
    local boot_d64="$REPO_ROOT/build/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" ../../build/plus4/moria4.prg >"$build_log" 2>&1 || \
       ! make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" diskplus4 >>"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u ./harnessplus4.py \
        --mode marker-init-smoke \
        --name "$name" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --save-device 9 \
        --vice "$VICE" \
        --timeout 30 \
        --connect-timeout 12 \
        --vice-arg=-drive8truedrive \
        --vice-arg=-drive8type \
        --vice-arg=1541 \
        --vice-arg=-drive9truedrive \
        --vice-arg=-drive9type \
        --vice-arg=1541; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_disk_setup_product_smoke() {
    local name="disk_setup_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-disk-setup-product-save.d64"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"
    local smoke_log="$out_dir/$name.run.log"

    if ! suite_selected "$name" "prompt_sequence_no_repeat"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DISK_SETUP_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/disk_setup_product_smoke.py \
        --vice "$VICE" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --main-vs "$main_vs" >"$smoke_log" 2>&1; then
        if "$C1541" -attach "$save_d64" -list 2>/dev/null | grep -qi '"MORIA8.ID".*SEQ'; then
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name (save marker not present)"
            tail -20 "$smoke_log"
            FAIL=$((FAIL + 1))
        fi
    else
        if "$C1541" -attach "$save_d64" -list 2>/dev/null | grep -qi '"MORIA8.ID".*SEQ'; then
            PASS=$((PASS + 1))
        else
            tail -20 "$smoke_log"
            FAIL=$((FAIL + 1))
        fi
    fi
}

run_disk_setup_missing_save_smoke() {
    local name="disk_setup_missing_save_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "missing_device_or_no_disk"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DISK_SETUP_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/disk_setup_product_smoke.py \
        --vice "$VICE" \
        --boot-d64 "$boot_d64" \
        --main-vs "$main_vs" \
        --expect setup-fail; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

# plus4_load_written_save_check <name> <save_d64>: boot the load-resume build
# against a product-written save and check the secondary weapon came back
# through the 33-slot loader (load_read_inventory_state).
plus4_load_written_save_check() {
    local name="$1" save_d64="$2"
    local load_name="${name}_load"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$load_name")"
    local smoke_plus4="$smoke_out/plus4"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$load_name.build.log"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_LOAD_RESUME_PRODUCT" \
        "$smoke_out/plus4/moria4.prg" \
        "$smoke_out/plus4/title" \
        "$smoke_out/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $load_name (product disk build)"
        tail -40 "$build_log"
        return 1
    fi
    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $load_name (product disk image)"
        return 1
    fi
    local dagger_slot_hex dagger_def_ego_hex empty_hex
    read -r dagger_slot_hex dagger_def_ego_hex empty_hex < <(python3 -B -c 'import sys; sys.path.insert(0, "'"$REPO_ROOT"'/tools"); from item_ids import FI_EMPTY, ITEM_PAGE_DAGGER, ITEM_SLOT_DAGGER; print(f"0x{ITEM_SLOT_DAGGER:02x} 0x{ITEM_PAGE_DAGGER | 6:02x} 0x{FI_EMPTY:02x}")')

    if ! python3 -u tests/product_scripted_smoke.py \
        --name "$load_name" \
        --pass-symbol ".main_loop" \
        --main-vs "$smoke_plus4/main.vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --expect-byte-symbol ".save_product_secondary_id=${dagger_slot_hex}" \
        --expect-byte-symbol ".save_product_secondary_hit=0x03" \
        --expect-byte-symbol ".save_product_secondary_dam=0x04" \
        --expect-byte-symbol ".save_product_secondary_flags=0x02" \
        --expect-byte-symbol ".save_product_secondary_ego=${dagger_def_ego_hex}" \
        --expect-byte-symbol ".save_product_ring2_id=${empty_hex}" \
        --timeout 20 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        echo "FAIL: $load_name (written save did not load back with the secondary weapon)"
        return 1
    fi
    return 0
}

plus4_v2_fixture_upgrade_check() {
    local name="$1" out_dir="$2"
    local v2_fixture="$REPO_ROOT/tests/fixtures/save_v2/plus4_v2.bin"
    local v2_out
    v2_out="$(make_product_out "${name}_v2")"
    local prod_d64="$v2_out/moria8-plus4.d64"
    local prod_vs="$v2_out/plus4/main.vs"
    local build_log="$out_dir/${name}_v2.log"
    local boot_d64="$out_dir/${name}_v2_boot.d64"
    local v2_save_template="$out_dir/${name}_v2_save.template.d64"
    local v2_save_d64="$out_dir/${name}_v2_save.d64"
    local marker_blob="$out_dir/${name}_v2_moria8.id"
    local mon_file="$out_dir/${name}_v2_mon"
    local mon_log="$out_dir/${name}_v2_mon.log"
    local v3_save="$out_dir/${name}_v2_upgraded_the_game.seq"

    if [ ! -f "$v2_fixture" ]; then
        echo "FAIL: $name (missing V2 fixture $v2_fixture)"
        return 1
    fi
    if ! make -s -C "$REPO_ROOT/platforms/commodore" KICKASS="$KICKASS" OUT="$v2_out" diskplus4 >"$build_log" 2>&1; then
        echo "FAIL: $name (diskplus4 isolated build)"
        tail -20 "$build_log"
        return 1
    fi
    cp "$prod_d64" "$boot_d64" || return 1
    printf 'M8SAVE' > "$marker_blob"
    rm -f "$v2_save_template" "$v2_save_d64" "$v3_save" "$mon_log"
    if ! "$C1541" -format "moria8 v2,s8" d64 "$v2_save_template" \
            -attach "$v2_save_template" \
            -write "$marker_blob" "moria8.id,seq" \
            -write "$v2_fixture" "the.game,seq" >"$build_log" 2>&1; then
        echo "FAIL: $name (V2 save disk fixture)"
        tail -15 "$build_log"
        return 1
    fi

    plus4_vs_hex4() {
        local sym="$1" raw
        raw=$(awk -v s=".$sym" '$3 == s { split($2,a,":"); print a[2]; exit }' "$prod_vs")
        [ -n "${raw:-}" ] || return 1
        printf '%04X' "$((16#$raw))"
    }
    local igk_entry igk_rts main_loop title_loop pl_start pl_end inv_start inv_end mt_start mt_end
    igk_entry=$(plus4_vs_hex4 "input_get_key") || { echo "FAIL: $name (missing input_get_key in $prod_vs)"; return 1; }
    igk_rts=$(plus4_vs_hex4 "igk_rts") || { echo "FAIL: $name (missing igk_rts in $prod_vs)"; return 1; }
    main_loop=$(plus4_vs_hex4 "main_loop") || { echo "FAIL: $name (missing main_loop in $prod_vs)"; return 1; }
    title_loop=$(plus4_vs_hex4 "title_menu_loop") || { echo "FAIL: $name (missing title_menu_loop in $prod_vs)"; return 1; }
    pl_start=$(plus4_vs_hex4 "player_data") || { echo "FAIL: $name (missing player_data in $prod_vs)"; return 1; }
    inv_start=$(plus4_vs_hex4 "inv_item_id") || { echo "FAIL: $name (missing inv_item_id in $prod_vs)"; return 1; }
    mt_start=$(plus4_vs_hex4 "monster_table") || { echo "FAIL: $name (missing monster_table in $prod_vs)"; return 1; }
    pl_end=$(printf '%04X' "$((16#$pl_start + 113))")
    inv_end=$(printf '%04X' "$((16#$inv_start + 271))")
    mt_end=$(printf '%04X' "$((16#$mt_start + 383))")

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
        echo "break \$${main_loop}"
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
        echo "break \$${title_loop}"
        echo "g"
        echo "quit"
    } > "$mon_file"

    local v2_attempt=0 v2_rc=0 v2_timed_out=0
    while :; do
        cp -f "$v2_save_template" "$v2_save_d64" || return 1
        : > "$mon_log"
        v2_rc=0
        timeout --kill-after=5 "$TEST_UNIT_TIMEOUT" \
            "$VICE" -config "$(python3 -B "$REPO_ROOT/tools/vice_config.py" "$VICE")" \
            -default +saveres +autostart-delay-random -console -nativemonitor -warp +sound -sounddev dummy \
            -drive8truedrive -drive8type 1541 -attach8rw -8 "$boot_d64" \
            -busdevice9 -drive9truedrive -drive9type 1541 -attach9rw -9 "$v2_save_d64" \
            +busdevice10 -drive10type 0 \
            -autostart "$boot_d64" \
            -moncommands "$mon_file" -monlogname "$mon_log" -monlog \
            -limitcycles 900000000 +remotemonitor +binarymonitor >/dev/null 2>&1 || v2_rc=$?
        if [ "$v2_rc" -eq 124 ] || [ "$v2_rc" -eq 137 ]; then
            if [ "$v2_attempt" -lt "$TEST_UNIT_TIMEOUT_RETRIES" ]; then
                v2_attempt=$((v2_attempt + 1))
                continue
            fi
            v2_timed_out=1
        fi
        break
    done

    local title_lc
    title_lc=$(echo "$title_loop" | tr '[:upper:]' '[:lower:]')
    if [ "$v2_timed_out" -ne 0 ]; then
        echo "FAIL: $name (V2 fixture load/re-save timed out)"
        return 1
    fi
    if ! grep -qiE "Stop on  exec ${title_lc}" "$mon_log"; then
        echo "FAIL: $name (V2 fixture load/re-save did not return to title_menu_loop)"
        tail -15 "$mon_log"
        return 1
    fi
    if ! python3 -B "$REPO_ROOT/tools/check_save_schema.py" \
            --verify-vice-dump plus4 "$mon_log" "$pl_start" "$inv_start" "$mt_start" >>"$build_log" 2>&1; then
        echo "FAIL: $name (V2 fixture loaded RAM invariants mismatch)"
        tail -10 "$build_log"
        return 1
    fi
    if ! "$C1541" -attach "$v2_save_d64" -read "the.game,s" "$v3_save" >>"$build_log" 2>&1 \
            || ! python3 -B "$REPO_ROOT/tools/check_save_schema.py" --verify-v3 plus4 "$v3_save" >>"$build_log" 2>&1; then
        echo "FAIL: $name (V2->V3 upgraded save validation failed)"
        tail -10 "$build_log"
        return 1
    fi
    return 0
}

run_save_write_product_smoke() {
    local name="save_write_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-save-write-product-save.d64"
    local save_blob="$out_dir/THE.GAME"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "dual_drive_load_then_save_no_program_prompt" "save_existing_overwrite"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SAVE_WRITE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save_plus4.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$save_blob" "the.game,seq" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_save_overwrite_prompt" \
        --pass-symbol ".plus4_test_after_save_game" \
        --fail-symbol ".disk_prompt_game_required_error_shown" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        if "$C1541" -attach "$save_d64" -list 2>/dev/null | grep -qi '"THE.GAME".*SEQ'; then
            # The written save carries the 34-slot Save V2 inventory with the seeded
            # secondary weapon (save_product_seed_secondary); load it back.
            local save_seq="$out_dir/$name.the_game.seq"
            rm -f "$save_seq"
            if ! "$C1541" -attach "$save_d64" -read "the.game,s" "$save_seq" >>"$build_log" 2>&1 \
                    || ! python3 -B tests/check_save_secondary_plus4.py "$save_seq" 0x23 >>"$build_log" 2>&1; then
                echo "FAIL: $name (secondary weapon not in the written save)"
                tail -3 "$build_log"
                FAIL=$((FAIL + 1))
            elif ! plus4_load_written_save_check "$name" "$save_d64"; then
                FAIL=$((FAIL + 1))
            elif ! plus4_v2_fixture_upgrade_check "$name" "$out_dir"; then
                FAIL=$((FAIL + 1))
            else
                PASS=$((PASS + 1))
            fi
        else
            echo "FAIL: $name (save file not present)"
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
}

run_save_media_fail_product_smoke() {
    local name="save_media_fail_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-save-media-fail-plus4.d64"
    local marker_blob="$out_dir/MORIA8.ID"
    local save_blob="$out_dir/THE.GAME"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"
    local dir_type_offset0=$(((357 + 1) * 256 + 2))
    local dir_type_offset1=$((dir_type_offset0 + 32))

    if ! suite_selected "$name" "write_protected_or_forced_write_error"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SAVE_MEDIA_FAIL_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL: $name (marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! python3 "$PLUS4_DIR/tests/make_load_resume_save_plus4.py" "$save_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,s" \
        -write "$save_blob" "the.game,s" >"$build_log" 2>&1; then
        echo "FAIL: $name (save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset0" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL: $name (marker directory patch)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! printf '\201' | dd of="$save_d64" bs=1 seek="$dir_type_offset1" conv=notrunc status=none 2>>"$build_log"; then
        echo "FAIL: $name (savefile directory patch)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_save_media_fail_wait_for_harness" \
        --resume-symbol ".plus4_test_save_media_fail_before_save" \
        --pass-symbol ".plus4_test_after_save_media_fail" \
        --fail-symbol ".plus4_test_save_media_fail_unexpected_return" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_change_save_drive_product_smoke() {
    local name="change_save_drive_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save10_d64="$out_dir/test-change-save-drive-plus4-save10.d64"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "change_save_drive_after_save" "alternate_drive_change_smoke" "alternate_drive_prompt_no_repeat"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_CHANGE_SAVE_DRIVE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL: $name (marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi
    rm -f "$save10_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save10_d64" \
        -attach "$save10_d64" \
        -write "$marker_blob" "moria8.id,s" >"$build_log" 2>&1; then
        echo "FAIL: $name (drive-10 save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_change_save_drive_wait_for_harness" \
        --resume-symbol ".plus4_test_change_save_drive_before_save" \
        --pass-symbol ".plus4_test_change_save_drive_pass" \
        --fail-symbol ".plus4_test_change_save_drive_unexpected_return" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save10-d64 "$save10_d64" \
        --vice "$VICE"; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save10_d64" -list 2>&1); then
            echo "FAIL: $name (drive-10 save disk listing)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        elif echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name (drive-10 save disk missing THE.GAME)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_save_return_product_smoke() {
    local name="single_drive_save_return_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-single-drive-save-return-plus4.d64"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_RETURN_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL: $name (marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    # This script intentionally passes when input is exhausted at the next
    # wait; avoid retrying while waiting for an unreachable target PC.
    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_before_save" \
        --pass-symbol ".plus4_test_single_drive_save_return_fail" \
        --fail-symbol ".plus4_test_single_drive_after_program_prompt" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach8-at-start-d64 "$save_d64" \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_fresh_save_product_smoke() {
    local name="single_drive_fresh_save_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local save_d64="$PLUS4_TEST_OUT/moria8-plus4-single-drive-fresh-save.d64"
    local swap_program_d64="$PLUS4_TEST_OUT/moria8-plus4-single-drive-fresh-program.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "new_save_empty_init_writes"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64" "$swap_program_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL: $name (save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi
    cp "$boot_d64" "$swap_program_d64"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_fresh_save_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_fresh_save_before_save" \
        --pass-symbol ".plus4_test_single_drive_fresh_save_after_restart" \
        --fail-symbol ".plus4_test_single_drive_fresh_save_unexpected_return" \
        --swap-symbol ".uds_show_insert_prompt" \
        --swap-attach8-d64 "$save_d64" \
        --swap2-symbol ".disk_prompt_game_required_error_shown" \
        --swap2-attach8-d64 "$swap_program_d64" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach-delay 5.0 \
        --startup-delay 2.0 \
        --vice "$VICE"; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL: $name (save disk listing)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ' && \
                echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name (fresh save disk missing marker or save file)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_fresh_save_no_init_product_smoke() {
    local name="single_drive_fresh_save_no_init_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local save_d64="$PLUS4_TEST_OUT/moria8-plus4-single-drive-fresh-save-no-init.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "new_save_empty_no_init_returns_setup" "cancel_supported_prompts"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_PRODUCT -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_FRESH_SAVE_NO_INIT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >>"$build_log" 2>&1; then
        echo "FAIL: $name (product disk fixture)"
        tail -40 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" >"$build_log" 2>&1; then
        echo "FAIL: $name (save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_fresh_save_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_fresh_save_before_save" \
        --pass-symbol ".plus4_test_single_drive_fresh_save_no_init_return" \
        --fail-symbol ".plus4_test_single_drive_fresh_save_unexpected_return" \
        --swap-symbol ".uds_show_insert_prompt" \
        --swap-attach8-d64 "$save_d64" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach-delay 5.0 \
        --startup-delay 2.0 \
        --vice "$VICE"; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$save_d64" -list 2>&1); then
            echo "FAIL: $name (save disk listing)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
            return
        fi
        if echo "$dir_list" | grep -qi '"THE.GAME"'; then
            echo "FAIL: $name (no-init path wrote THE.GAME)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        else
            PASS=$((PASS + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_save_wrong_media_product_smoke() {
    local name="single_drive_save_wrong_media_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "single_drive_save_program_disk_rejected" "wrong_media_recovery"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_WRONG_MEDIA_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_save_wrong_media_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_save_wrong_media_before_save" \
        --pass-symbol ".uds_insert_prompt_wait_key" \
        --fail-symbol ".plus4_test_single_drive_save_wrong_media_unexpected_return" \
        --require-hit-symbol ".uds_show_program_disk" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --expect-byte-symbol ".disk_test_program_warning_seen=1" \
        --expect-screen-symbol ".uds_insert_one_drive_str:3:8" \
        --expect-screen-symbol ".press_key_str:6:10" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_load_wrong_media_product_smoke() {
    local name="single_drive_load_wrong_media_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "single_drive_load_program_disk_rejected" "wrong_media_recovery" "wrong_media_detection_selected_devices"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_WRONG_MEDIA_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_load_wrong_media_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_load_wrong_media_before_load" \
        --pass-symbol ".title_menu_loop" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --expect-byte-symbol ".disk_test_program_warning_seen=1" \
        --expect-screen-symbol ".uds_program_disk_str:3:8" \
        --expect-screen-symbol ".press_key_str:5:10" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_disk_setup_single_drive_return_product_smoke() {
    local name="disk_setup_single_drive_return_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local save_d64="$smoke_out/moria8-plus4-save.d64"
    local program_d64="$smoke_out/moria8-plus4-program.d64"
    local marker_blob="$smoke_out/MORIA8.ID"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "title_disk_setup_single_drive_returns_program_prompt"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DISK_SETUP_SINGLE_DRIVE_RETURN_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64" "$save_d64" "$program_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    printf 'M8SAVE' > "$marker_blob"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,s" >"$build_log" 2>&1; then
        echo "FAIL: $name (save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi
    cp "$boot_d64" "$program_d64"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_disk_setup_single_drive_return_wait_for_harness" \
        --resume-symbol ".plus4_test_disk_setup_single_drive_return_before_disk_setup" \
        --pass-symbol ".plus4_test_after_disk_setup_single_drive_return" \
        --swap-symbol ".uds_show_insert_prompt" \
        --swap-attach8-d64 "$save_d64" \
        --swap2-symbol ".disk_prompt_game_required_error_shown" \
        --swap2-attach8-d64 "$program_d64" \
        --expect-screen-symbol ".title_menu_str:18:4" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach-delay 5.0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_load_wrong_media_product_smoke() {
    local name="load_wrong_media_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-load-wrong-media-product-save.d64"
    local marker_blob="$out_dir/WRONG.MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "wrong_media_detection_selected_devices"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_LOAD_WRONG_MEDIA_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 -c 'from pathlib import Path; import sys; Path(sys.argv[1]).write_bytes(b"BADM8!")' "$marker_blob"; then
        echo "FAIL: $name (wrong marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "wrong save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (wrong save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".plus4_test_load_media_fail" \
        --fail-symbol ".main_loop" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_load_resume_product_smoke() {
    local name="load_resume_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-load-resume-product-save.d64"
    local save_blob="$out_dir/THE.GAME"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "load_initialized_save"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save_plus4.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$save_blob" "the.game,seq" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --pass-symbol ".main_loop" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_death_hiscore_single_drive_product_smoke() {
    local name="death_hiscore_single_drive_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-death-hiscore-single-drive-plus4.d64"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_DEATH_RETURN_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL: $name (marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_death_return_wait_for_harness" \
        --resume-symbol ".plus4_test_death_return_before_prepare" \
        --pass-symbol ".plus4_test_death_return_after_score" \
        --fail-symbol ".disk_prompt_game_required_error_shown" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --swap-symbol ".plus4_test_death_return_after_prepare" \
        --swap-attach8-d64 "$save_d64" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_load_return_product_smoke() {
    local name="single_drive_load_return_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-single-drive-load-return-plus4.d64"
    local save_drive8_d64="$out_dir/test-single-drive-load-return-plus4-drive8.d64"
    local save_blob="$out_dir/THE.GAME"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "prompt_sequence_no_repeat"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_RETURN_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save_plus4.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$save_blob" "the.game,seq" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi
    cp "$save_d64" "$save_drive8_d64"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_load_return_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_load_return_before_load" \
        --pass-symbol ".disk_prompt_game_required_error_shown" \
        --fail-symbol ".main_loop" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --attach8-at-start-d64 "$save_drive8_d64" \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --expect-screen-symbol ".ds_game_str:10:10" \
        --expect-screen-symbol ".press_key_str:11:13" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_load_then_save_new_empty_product_smoke() {
    local name="load_then_save_new_empty_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local load_save_d64="$out_dir/test-load-then-save-new-empty-plus4-load.d64"
    local new_save_d64="$out_dir/test-load-then-save-new-empty-plus4-save.d64"
    local swap_program_d64="$out_dir/test-load-then-save-new-empty-plus4-program.d64"
    local save_blob="$out_dir/THE.GAME"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "load_then_save_new_empty_disk"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_LOAD_THEN_SAVE_NEW_EMPTY_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 tests/make_load_resume_save_plus4.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (load save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$load_save_d64" "$new_save_d64" "$swap_program_d64"
    if ! "$C1541" -format "moria8 load,s8" d64 "$load_save_d64" \
        -attach "$load_save_d64" \
        -write "$save_blob" "the.game,seq" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (load save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi
    if ! "$C1541" -format "moria8 save,s8" d64 "$new_save_d64" >"$build_log" 2>&1; then
        echo "FAIL: $name (new save disk fixture)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi
    cp "$boot_d64" "$swap_program_d64"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_load_then_save_new_empty_wait_for_harness" \
        --resume-symbol ".plus4_test_load_then_save_new_empty_before_load" \
        --attach8-at-start-d64 "$load_save_d64" \
        --swap-symbol ".plus4_test_load_then_save_new_empty_before_save" \
        --swap-attach8-d64 "$new_save_d64" \
        --swap2-symbol ".disk_prompt_game_required_error_shown" \
        --swap2-attach8-d64 "$swap_program_d64" \
        --swap3-symbol ".plus4_test_load_then_save_new_empty_prepare_insert_prompt" \
        --swap3-attach8-d64 "$new_save_d64" \
        --swap4-symbol ".disk_prompt_game_required_error_shown" \
        --swap4-attach8-d64 "$swap_program_d64" \
        --pass-symbol ".plus4_test_load_then_save_new_empty_done" \
        --fail-symbol ".plus4_test_load_then_save_new_empty_fail" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach-delay 5.0 \
        --startup-delay 2.0 \
        --vice "$VICE"; then
        local dir_list
        if ! dir_list=$("$C1541" -attach "$new_save_d64" -list 2>&1); then
            echo "FAIL: $name (new save disk listing)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        elif echo "$dir_list" | grep -qi '"MORIA8.ID".*SEQ' && \
                echo "$dir_list" | grep -qi '"THE.GAME".*SEQ'; then
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name (new save disk missing marker or save file)"
            echo "$dir_list" | tail -20
            FAIL=$((FAIL + 1))
        fi
    else
        FAIL=$((FAIL + 1))
    fi
}

run_single_drive_load_corrupt_product_smoke() {
    local name="single_drive_load_corrupt_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-single-drive-load-corrupt-plus4.d64"
    local program_d64="$out_dir/test-single-drive-load-corrupt-plus4-program.d64"
    local save_blob="$out_dir/THE.GAME"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "single_drive_corrupt_save_recovery_requires_program_disk" "corrupt_save_file"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_LOAD_CORRUPT_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! python3 ../c64/tests/make_load_resume_save64.py "$save_blob" "$marker_blob" >"$build_log" 2>&1; then
        echo "FAIL: $name (c64 save generation)"
        tail -20 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64" "$program_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$save_blob" "the.game,seq" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi
    cp "$boot_d64" "$program_d64"

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_single_drive_load_corrupt_wait_for_harness" \
        --resume-symbol ".plus4_test_single_drive_load_corrupt_before_load" \
        --pass-symbol ".title_menu_loop" \
        --fail-symbol ".main_loop" \
        --swap-symbol ".disk_prompt_game_required_error_shown" \
        --swap-attach8-d64 "$program_d64" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --attach8-at-start-d64 "$save_d64" \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --expect-screen-symbol ".title_menu_str:18:4" \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_load_missing_savefile_product_smoke() {
    local name="load_missing_savefile_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local save_d64="$out_dir/test-load-missing-savefile-product-save.d64"
    local marker_blob="$out_dir/MORIA8.ID"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name" "missing_device_or_no_disk"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_LOAD_MISSING_SAVE_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if ! printf 'M8SAVE' > "$marker_blob"; then
        echo "FAIL: $name (marker generation)"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$save_d64"
    if ! "$C1541" -format "moria8 save,s8" d64 "$save_d64" \
        -attach "$save_d64" \
        -write "$marker_blob" "moria8.id,seq" >/dev/null; then
        echo "FAIL: $name (save disk fixture)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/product_scripted_smoke.py \
        --name "$name" \
        --start-symbol ".plus4_test_load_notfound" \
        --pass-symbol ".title_enter_menu" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --save-d64 "$save_d64" \
        --enable-drive9-bus \
        --pass-on-script-exhausted \
        --timeout 10 \
        --retry-timeouts 0 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_hot_gameplay_zero_disk_smoke() {
    local name="hot_gameplay_zero_disk_product_plus4"
    local out_dir="$PLUS4_TEST_OUT"
    local smoke_out
    smoke_out="$(make_product_out "$name")"
    local smoke_out_rel="$smoke_out"
    local smoke_plus4="$smoke_out/plus4"
    local main_vs="$smoke_out/plus4/main.vs"
    local boot_d64="$smoke_out/moria8-plus4.d64"
    local build_log="$out_dir/$name.build.log"

    if ! suite_selected "$name"; then
        return
    fi

    TOTAL=$((TOTAL + 1))
    mkdir -p "$out_dir"

    if ! make -s -B -C "$REPO_ROOT/platforms/commodore" \
        KICKASS="$KICKASS" \
        OUT="$smoke_out_rel" \
        KA_FLAGSPLUS4="-showmem -vicesymbols -libdir c64 -define PLUS4 -define PLUS4_TEST_SCRIPTED_HOT_RES_PRODUCT" \
        "$smoke_out_rel/plus4/moria4.prg" \
        "$smoke_out_rel/plus4/title" \
        "$smoke_out_rel/plus4/monster.cat.stamp" >"$build_log" 2>&1; then
        echo "FAIL: $name (product disk build)"
        tail -80 "$build_log"
        FAIL=$((FAIL + 1))
        return
    fi

    rm -f "$boot_d64"
    if ! c1541_catalog -format "moria8 plus4,m8" d64 "$boot_d64" \
        -attach "$boot_d64" \
        -write "$smoke_plus4/moria4.prg" "moria8" \
        -write "$smoke_plus4/title" "t64" \
        -write "$smoke_plus4/monster.cat1" "monster.cat1" \
        -write "$smoke_plus4/monster.cat2" "monster.cat2" \
        -write "$smoke_plus4/monster.cat3" "monster.cat3" \
        -write "$smoke_plus4/monster.cat4" "monster.cat4" \
        -write "$smoke_plus4/monster.ext" "monster.ext" \
        -write "$smoke_plus4/monster.idx" "monster.idx" \
        -write "$smoke_plus4/item.cat" "item.cat" \
        -write "$smoke_plus4/item.idx" "item.idx" \
        -write "$smoke_plus4/ovl.start" "4.start" \
        -write "$smoke_plus4/ovl.town" "4.town" \
        -write "$smoke_plus4/ovl.death" "4.death" \
        -write "$smoke_plus4/ovl.modal" "4.modal" \
        -write "$smoke_plus4/ovl.gen" "4.gen" \
        -write "$smoke_plus4/ovl.help" "4.help" \
        -write "$smoke_plus4/ovl.ui" "4.ui" \
        -write "$smoke_plus4/ovl.items" "4.items" \
        -write "$smoke_plus4/ovl.spell" "4.spell" \
        -write "$smoke_plus4/ovl.chest" "4.chest" \
        -write "$smoke_plus4/ovl.home" "4.home" \
        -write "$smoke_plus4/ovl.storage" "4.storage" \
        -write "$smoke_plus4/ovl.title" "4.title" \
        -write "$smoke_plus4/4.bank" "4.bank" >/dev/null; then
        echo "FAIL: $name (product disk image)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 -u tests/hot_gameplay_zero_disk_smoke.py \
        --name "$name" \
        --main-vs "$main_vs" \
        --boot-d64 "$boot_d64" \
        --timeout 20 \
        --vice "$VICE"; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
    fi
}

run_plus4_static_contracts
run_plus4_visibility_layout_contract
run_plus4_item_catalog_contract
run_vice_resource_contract_plus4
run_test "minimalplus4" "tests/test_minimalplus4.s"
run_test "renderplus4" "tests/test_renderplus4.s"
run_test "visibility_renderplus4" "tests/test_visibility_renderplus4.s"
run_test "item_catalog_plus4" "tests/test_item_catalog_plus4.s"
run_test "dungeon_soakplus4" "tests/test_dungeon_soakplus4.s"
run_test "look_trampolineplus4" "tests/test_look_trampolineplus4.s"
run_test "storage_errorsplus4" "tests/test_storage_errorsplus4.s"
run_test "soundplus4" "tests/test_soundplus4.s" "--vice-arg=-sound"
run_plus4_command_status_byte1_timeout_smoke() {
    local name="plus4_command_status_byte1_timeout_smoke"
    if ! suite_selected "$name"; then
        return
    fi

    echo -n "  $name: "
    TOTAL=$((TOTAL + 1))
    local main_prg="$TMPDIR/main.prg"
    local main_vs="$TMPDIR/main.vs"
    local build_log="$TMPDIR/${name}_build.log"
    if ! java -jar "$KICKASS" main.s -libdir "$REPO_ROOT/platforms/commodore/c64" -define PLUS4 \
            :OVL_OUT="$TMPDIR" -symbolfiledir "$TMPDIR" -vicesymbols -o "$main_prg" >"$build_log" 2>&1 \
            || [ ! -s "$main_vs" ] || [ ! -s "$main_prg" ]; then
        echo "FAIL (assembly error)"
        tail -n 20 "$build_log" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        return
    fi

    local mon_file="$TMPDIR/${name}.mon"
    local log_file="$TMPDIR/${name}.log"
    local bank_prg="$TMPDIR/4.bank"
    local ovl_storage="$TMPDIR/ovl.storage"
    if ! python3 - "$main_vs" "$mon_file" "$bank_prg" "$ovl_storage" <<'PY'
import sys

vs_path, mon_path, bank_prg, ovl_storage = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

needed = [
    ".entry_main",
    ".plus4_disk_read_command_status",
    ".plus4_kernal_clrchn",
    ".plus4_kernal_setnam",
    ".plus4_kernal_setlfs",
    ".plus4_kernal_open",
    ".plus4_kernal_chkin",
    ".plus4_kernal_chrin",
    ".plus4_kernal_readst",
    ".plus4_kernal_close",
    ".disk_status",
    ".p4dcs_lost",
    ".disk_error_readst",
    ".disk_error_dos0",
    ".disk_error_dos1",
    ".disk_error_phase",
    ".save_append_disk_detail_plus4",
    ".uds_show_init_detail",
    ".zp_cursor_row",
    ".zp_cursor_col",
    ".zp_text_color",
]
missing = [k for k in needed if k not in syms]
if missing:
    raise SystemExit(f"missing symbols: {missing}")

def lh(addr):
    return f"{addr & 0xff:02x} {(addr >> 8) & 0xff:02x}"

lines = [
    f"break exec ${syms['.entry_main']:04x}",
    "g",
    "delete 1",
    f"> 0280 78 20 {lh(syms['.plus4_disk_read_command_status'])} 00",
]
for stub in (
    ".plus4_kernal_clrchn",
    ".plus4_kernal_setnam",
    ".plus4_kernal_setlfs",
    ".plus4_kernal_open",
    ".plus4_kernal_close",
):
    lines.append(f"> {syms[stub]:04x} 18 60")

# $028b = chkin_fail_st: 0 -> CLC/RTS; nonzero -> store into cur_st ($0289), A=5, SEC/RTS
lines.append(f"> {syms['.plus4_kernal_chkin']:04x} 4c b0 02")
lines.append(f"> {syms['.plus4_kernal_chrin']:04x} 4c 90 02")
lines.append(f"> {syms['.plus4_kernal_readst']:04x} 4c a8 02")
lines.append("> 0290 8e 8a 02 ae 84 02 bd 87 02 8d 89 02 bd 85 02 ee 84 02 ae 8a 02 18 60")
lines.append("> 02a8 ad 89 02 18 60")
lines.append("> 02b0 ad 8b 02 f0 07 8d 89 02 a9 05 38 60 18 60")
lines.append("break exec $0284")

ds = syms[".disk_status"]
lost = syms[".p4dcs_lost"]
rst = syms[".disk_error_readst"]
d0 = syms[".disk_error_dos0"]
d1 = syms[".disk_error_dos1"]
ph = syms[".disk_error_phase"]
crow = syms[".zp_cursor_row"]
ccol = syms[".zp_cursor_col"]
tcol = syms[".zp_text_color"]

cases = [
    # (b0, b1, st0, st1, chkin_fail_st)
    (0x32, 0x36, 0x00, 0x02, 0x00),  # 26 with byte-1 ST=$02 -> ds=2, lost=1, readst=$02
    (0x30, 0x30, 0x00, 0x02, 0x00),  # 00 with byte-1 ST=$02 -> ds=2, lost=1, readst=$02
    (0x32, 0x36, 0x01, 0x01, 0x00),  # 26 with bit-0 ST=$01 masked -> ds=26 ($1a), lost=0, readst=$01
    (0x58, 0x30, 0x03, 0x00, 0x00),  # 'X' with ST=$03 -> ds=2, lost=1, readst=$03
    (0x32, 0x33, 0x00, 0x00, 0x00),  # 23 clean -> ds=2, lost=0, readst=$00
    (0x00, 0x00, 0x00, 0x00, 0x80),  # CHKIN C=1 + ST=$80 -> ds=2, lost=0, readst=$80, dos0/1=$ff
]
for b0, b1, st0, st1, chk_st in cases:
    lines.extend([
        f"> 0284 00 {b0:02x} {b1:02x} {st0:02x} {st1:02x} 00",
        f"> 028b {chk_st:02x}",
        f"> {rst:04x} 00",
        "r sp = ff",
        "r pc = 0280",
        "g",
        f"m {ds:04x} {ds:04x}",
        f"m {lost:04x} {lost:04x}",
        f"m {rst:04x} {rst:04x}",
        f"m {d0:04x} {d0:04x}",
        f"m {d1:04x} {d1:04x}",
    ])

# Also verify save_append_disk_detail_plus4 and uds_show_init_detail never print $ff / $58 raw DOS bytes
lines.extend([
    "bank ram",
    f'load "{bank_prg}" 0',
    f'load "{ovl_storage}" 0',
    "bank cpu",
    f"> 02c0 78 20 {lh(syms['.save_append_disk_detail_plus4'])} 00",
    f"> 02d0 78 20 {lh(syms['.uds_show_init_detail'])} 00",
    "break exec $02c4",
    "break exec $02d4",
])
for d0v, d1v in ((0xff, 0xff), (0x58, 0xff)):
    lines.extend([
        "f 0c00 0c1f 20",
        f"> {crow:02x} 00",
        f"> {ccol:02x} 00",
        f"> {tcol:02x} 01",
        f"> {d0:04x} {d0v:02x}",
        f"> {d1:04x} {d1v:02x}",
        f"> {rst:04x} 80",
        f"> {ph:04x} 81",
        "r sp = ff",
        "r pc = 02c0",
        "g",
        "m 0c00 0c09",
    ])
lines.extend([
    "f 0ca0 0cc7 20",
    f"> {tcol:02x} 01",
    f"> {ds:04x} 02",
    f"> {d0:04x} ff",
    f"> {d1:04x} ff",
    f"> {rst:04x} 80",
    f"> {ph:04x} 81",
    "r sp = ff",
    "r pc = 02d0",
    "g",
    "m 0ca0 0cc7",
])
lines.append("quit")
with open(mon_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
PY
    then
        echo "FAIL (monitor script setup)"
        FAIL=$((FAIL + 1))
        return
    fi

    plus4_run_with_unit_timeout "$log_file" \
        "$VICE" -config "$(python3 -B "$REPO_ROOT/tools/vice_config.py" "$VICE")" \
        -default +saveres +autostart-delay-random -console -nativemonitor -warp -autostartprgmode 1 \
        -autostart "$main_prg" -moncommands "$mon_file" -monlogname "$log_file" -monlog \
        -limitcycles 50000000 +sound -sounddev dummy +remotemonitor +binarymonitor > /dev/null 2>&1
    if [ "$UNIT_TIMED_OUT" -ne 0 ]; then
        echo "FAIL (timeout after ${TEST_UNIT_TIMEOUT}s)"
        FAIL=$((FAIL + 1))
        return
    fi

    if python3 - "$log_file" "$main_vs" <<'PY'
import re, sys

log_path, vs_path = sys.argv[1], sys.argv[2]
syms = {}
with open(vs_path, encoding="utf-8", errors="replace") as f:
    for line in f:
        parts = line.strip().split()
        if len(parts) >= 3 and parts[0] == "al" and parts[1].startswith("C:"):
            syms[parts[2]] = int(parts[1][2:], 16)

ds = f"{syms['.disk_status']:04x}"
lost = f"{syms['.p4dcs_lost']:04x}"
rst = f"{syms['.disk_error_readst']:04x}"
d0 = f"{syms['.disk_error_dos0']:04x}"
d1 = f"{syms['.disk_error_dos1']:04x}"
txt = open(log_path, encoding="utf-8", errors="replace").read()
ds_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{ds}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
lost_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{lost}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
rst_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{rst}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
d0_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{d0}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
d1_vals = [int(m.group(1), 16) for m in re.finditer(rf"^>C:{d1}\s+([0-9a-fA-F]{{2}})\b", txt, re.M)]
expected = [
    (0x02, 0x01, 0x02, 0x32, 0x36),
    (0x02, 0x01, 0x02, 0x30, 0x30),
    (0x1a, 0x00, 0x01, 0x32, 0x36),
    (0x02, 0x01, 0x03, 0x58, 0xff),
    (0x02, 0x00, 0x00, 0x32, 0x33),
    (0x02, 0x00, 0x80, 0xff, 0xff),
]
got = list(zip(ds_vals, lost_vals, rst_vals, d0_vals, d1_vals))
if got != expected:
    raise SystemExit(f"got {got}, expected {expected}")

row0_dumps = re.findall(r"^>C:0c00\s+([0-9a-fA-F\s]+?)\s*(?:\S.*)?$", txt, re.M)
# Parse exact hex bytes from m 0c00 0c09 dumps
def extract_bytes(start_addr, count):
    out = []
    cur = start_addr
    for line in txt.splitlines():
        if line.startswith(f">C:{cur:04x} "):
            chunk = line.split()[1:]
            bs = []
            for tok in chunk:
                if re.fullmatch(r"[0-9a-fA-F]{2}", tok):
                    bs.append(int(tok, 16))
                else:
                    break
            out.append(bs)
    return out

# Actually VICE prints m 0c00 0c09 on one line (>C:0c00  20 24 38 30  2f 24 38 31  20 20 ...)
row0_lines = [l for l in txt.splitlines() if l.startswith(">C:0c00 ")]
if len(row0_lines) != 2:
    raise SystemExit(f"expected 2 row0 dumps, got {len(row0_lines)}")
expected_detail = [0x20, 0x24, 0x38, 0x30, 0x2f, 0x24, 0x38, 0x31, 0x20, 0x20]
for idx, line in enumerate(row0_lines):
    bs = [int(t, 16) for t in re.findall(r"\b[0-9a-fA-F]{2}\b", line[8:].split("   ", 1)[0])]
    if bs[:10] != expected_detail:
        raise SystemExit(f"detail dump {idx} mismatch: {bs[:10]} != {expected_detail}")

# Check row 4 dump ($0ca0..$0cc7): contains "Disk code $80 phase $81." and zero $ff bytes
row4_bytes = []
capture = False
for line in txt.splitlines():
    if line.startswith(">C:0ca0 "):
        capture = True
    if capture and line.startswith(">C:0c"):
        row4_bytes.extend(int(t, 16) for t in re.findall(r"\b[0-9a-fA-F]{2}\b", line[8:].split("   ", 1)[0]))
        if len(row4_bytes) >= 40:
            break
if 0xff in row4_bytes[:40]:
    raise SystemExit(f"row 4 contains raw $ff: {row4_bytes[:40]}")
# screencode for "Disk code $80 phase $81." ($44='D' in mixed screencode? wait D=$44, i=$09...)
def ch2sc(c):
    if 'A' <= c <= 'Z': return ord(c) - ord('A') + 0x41
    if 'a' <= c <= 'z': return ord(c) - ord('a') + 0x01
    return ord(c)
needle = [ch2sc(c) for c in "Disk code $80 phase $81."]
if not any(row4_bytes[i:i+len(needle)] == needle for i in range(40 - len(needle) + 1)):
    raise SystemExit(f"row 4 missing expected text {needle}: got {row4_bytes[:40]}")
PY
    then
        echo "PASS (6/6 cmd-status + 3/3 detail formatting cases)"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        tail -n 30 "$log_file" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
    fi
}
run_plus4_command_status_byte1_timeout_smoke
run_media_drive8_attach_read_write
run_media_drive9_attach_read_write
run_media_drive10_11_device_probe
run_boot_title_smoke
run_new_game_to_town_smoke
run_dungeon_entry_smoke
run_hot_gameplay_zero_disk_smoke
run_catalog_spawn_smoke
run_exchange_product_smoke
run_chest_open_product_smoke
run_balrog_product_smoke
run_dungeon_ascent_smoke
# Nest gold calls random_floor_in_room in the dungeon-generation overlay after
# item_spawn_level_gen has loaded the chest overlay (M5b round 33 code
# corruption), then restores the caller's overlay before returning.
check_static_contract "nest_gold_restores_generation_overlay_contract" "main.s" \
    "tramp_spawn_nest_gold:|||lda #RT_NEST|||jsr find_special_room|||lda current_overlay|||pha|||ldx #OVL_DUNGEON_GEN - 1|||jsr overlay_load_disk|||jsr spawn_nest_gold|||pla|||jsr overlay_load_disk|||sta current_overlay"
# Special rooms run in OVL.GEN (2026-11-08): monster population loads it back
# too, if anything replaced it after generation.
check_static_contract "special_room_monsters_restore_generation_overlay_contract" "../../../build/trampolines/plus4_trampolines.inc" \
    "tramp_spawn_special_room_monsters:|||ldx #OVL_DUNGEON_GEN - 1|||jsr overlay_load_disk|||jsr spawn_special_room_monsters"
check_static_contract "disarm_command_external_import_contract" "main.s" \
    "#define DISARM_COMMAND_EXTERNAL|||#import \"../../../core/6502/game_loop.s\"|||#undef DISARM_COMMAND_EXTERNAL"
run_disarm_smoke
run_overlay_load_smoke
run_retirement_royal_smoke
run_wand_selector_product_smoke
run_disk_setup_product_smoke
run_disk_setup_missing_save_smoke
run_load_wrong_media_product_smoke
run_save_write_product_smoke
run_save_media_fail_product_smoke
run_change_save_drive_product_smoke
run_single_drive_save_return_product_smoke
run_single_drive_fresh_save_product_smoke
run_single_drive_fresh_save_no_init_product_smoke
run_single_drive_save_wrong_media_product_smoke
run_single_drive_load_wrong_media_product_smoke
run_disk_setup_single_drive_return_product_smoke
run_death_hiscore_single_drive_product_smoke
run_load_resume_product_smoke
run_single_drive_load_return_product_smoke
run_load_then_save_new_empty_product_smoke
run_single_drive_load_corrupt_product_smoke
run_load_missing_savefile_product_smoke

echo "=== Plus/4 runtime summary: $PASS passed, $FAIL failed, $TOTAL total ==="
if [ "$FAIL" -ne 0 ]; then
    exit 1
fi
