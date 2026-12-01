#!/usr/bin/env python3
"""Atari 8-bit MAME smoke harness for moria8 (docs/ATARI8_MEMORY_CONTRACT.md).

Drives headless MAME (a800xl / a130xe) against build/moria8-atari8.atr:
generates a per-scenario Lua script that polls RAM sentinels and 40x25
SCREEN_RAM ($0800-$0BE7), injects keys into atari_kbdbuf / atari_kbdbuf_len,
and prints ASSERT lines. Enforces a strict 30-second host wall-clock timeout
per scenario (AGENTS.md Rule 8) with -nothrottle -seconds_to_run 120 emulated
time.

Suite:
  17 behavioral scenarios on a800xl (64 KB disk-overlay baseline)
  + 5 dedicated 130XE cache/SIO coexistence scenarios on a130xe (22 total).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import catalog_disk  # noqa: E402
import catalog_lore  # noqa: E402  (the generated monster catalog's data)
import check_save_schema  # noqa: E402
import item_ids  # noqa: E402
from make_atr import AtrBuilder, build_blank_atr  # noqa: E402


LUA_ITEM_CONSTS = item_ids.lua_item_consts(
    "DAGGER",
    "MACE",
    "SPELLBOOK_MAGICK_I",
    "HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS",
    "CLOAK",
    "POTION_OF_GAIN_DEXTERITY",
    "POTION_OF_CHARISMA",
    "POTION_OF_CURE_CRITICAL_WOUNDS",
    "POTION_OF_NEUTRALIZE_POISON",
    "SCROLL_OF_MAGIC_MAPPING",
    "RING_OF_LORDLY_PROTECTION_FIRE",
    "POTION_OF_RESTORE_STRENGTH",
)

ATR_IMAGE = ROOT / "build" / "moria8-atari8.atr"
SYM_PATH = ROOT / "build" / "atari8" / "main.sym"
MAME_OUTPUT_ROOT = ROOT / "build" / "atari8" / "mame"
MAME_OUTPUT_DIRS = {
    "cfg": MAME_OUTPUT_ROOT / "cfg",
    "nvram": MAME_OUTPUT_ROOT / "nvram",
    "input": MAME_OUTPUT_ROOT / "inp",
    "state": MAME_OUTPUT_ROOT / "sta",
    "snapshot": MAME_OUTPUT_ROOT / "snap",
    "diff": MAME_OUTPUT_ROOT / "diff",
    "comment": MAME_OUTPUT_ROOT / "comments",
    "share": MAME_OUTPUT_ROOT / "share",
}

HOST_TIMEOUT_SECONDS = 30
EMULATED_SECONDS_LIMIT = 180

SCREEN_RAM = 0x0800
ROW18_ADDR = SCREEN_RAM + 18 * 40
ROW23_ADDR = SCREEN_RAM + 23 * 40

FAST_SMOKE_SCENARIOS = (
    "boot_title",
    "chargen_town",
    "save_load",
)

A800XL_SCENARIOS = (
    "boot_title",
    "chargen_town",
    "dungeon_descend",
    "help_overlay",
    "ui_modals",
    "item_actions",
    "mage_list",
    "priest_pray",
    "priest_map_area",
    "scroll_map",
    "wizard_flow",
    "balrog_victory",
    "death_flow",
    "save_load",
    "save_negative",
    "disk_setup",
    "catalog_spawn",
)

A130XE_SCENARIOS = (
    "xe_cache_verify",
    "town_to_dungeon_130xe",
    "save_load_130xe",
    "catalog_spawn_130xe",
    "help_overlay_130xe",
)

SCENARIOS = A800XL_SCENARIOS + A130XE_SCENARIOS


def parse_symbols(sym_path: Path) -> dict[str, int]:
    syms: dict[str, int] = {}
    if not sym_path.is_file():
        return syms
    label_re = re.compile(r"^\.label\s+([A-Za-z0-9_]+)\s*=\s*\$([0-9A-Fa-f]+)")
    for line in sym_path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = label_re.match(line.strip())
        if m:
            syms[m.group(1)] = int(m.group(2), 16)
    return syms


def build_lua_script(scenario: str, syms: dict[str, int], machine: str) -> str:
    kbdbuf = syms.get("atari_kbdbuf", 0x0D00)
    kbdbuf_len = syms.get("atari_kbdbuf_len", 0x0CFF)
    kbcode_table = syms.get("atari_kbcode_table", 0x1000)
    igk_char = syms.get("igk_char", 0x1080)
    # input_get_key, the window the playtester's bridge taps: a key is fed
    # only once the program reads the empty buffer from there. Without the
    # symbols every key wait fails (wait_for_key_poll), as it should.
    key_wait_start = syms.get("input_get_key", 0)
    key_wait_end = syms.get("igk_save_x", 1) - 1
    xe_present = syms.get("xe_present", 0x0D10)
    xe_slot_pop = syms.get("xe_slot_populated", 0x0D11)
    current_ovl = syms.get("current_overlay", 0x0D20)
    zp_px = syms.get("zp_player_x", 0x002B)
    zp_py = syms.get("zp_player_y", 0x002C)
    zp_mp = syms.get("zp_player_mp", 0x0031)
    zp_lvl = syms.get("zp_player_lvl", 0x0033)
    zp_dlvl = syms.get("zp_player_dlvl", 0x0034)
    zp_gflags = syms.get("zp_game_flags", 0x003C)
    zp_hp = syms.get("zp_player_hp_lo", 0x002D)
    zp_poison = syms.get("zp_eff_poison", 0x0050)
    player_data = syms.get("player_data", 0x1800)
    inv_item_id = syms.get("inv_item_id", 0x1900)
    inv_qty = syms.get("inv_qty", 0x1921)
    turn_lo = syms.get("zp_turn_lo", 0x0040)
    monster_table = syms.get("monster_table", 0x1A00)
    cr_level = syms.get("cr_level", 0x1B00)
    save_device = syms.get("save_device", 0x0D30)
    disk_setup_done = syms.get("disk_setup_done", 0x0D31)
    busy_addr = syms.get("generation_busy_active_api", 0x0D40)
    shuffles = syms.get("potion_shuffle", 0)
    id_known = syms.get("id_known_bits", 0)
    recall_data = syms.get("recall_data_start", 0)
    ovl_load_disk = syms.get("overlay_load_disk", 0)
    sio_sector_buf = syms.get("sio_sector_buf", 0)
    exit_sio = syms.get("ExitSio", 0)
    cat_ids = "\n".join(f"local {name.upper()}_ADDR = 0x{syms.get(name, 0):04X}" for name in (
        "cat_slot_id_lo", "cat_slot_id_hi", "cr_name_lo", "cr_name_hi", "cat_record", "cat_ext_record"))

    header = LUA_ITEM_CONSTS + f"""
local prog = manager.machine.devices[":maincpu"].spaces["program"]
local KBDBUF = 0x{kbdbuf:04X}
local KBDBUF_LEN = 0x{kbdbuf_len:04X}
local KBCODE_TABLE = 0x{kbcode_table:04X}
local IGK_CHAR = 0x{igk_char:04X}
local KEY_WAIT_START = 0x{key_wait_start:04X}
local KEY_WAIT_END = 0x{key_wait_end:04X}
local XE_PRESENT = 0x{xe_present:04X}
local XE_SLOT_POP = 0x{xe_slot_pop:04X}
local CURRENT_OVL = 0x{current_ovl:04X}
local OVL_LOAD_DISK_ADDR = 0x{ovl_load_disk:04X}
local PLAYER_X_ADDR = 0x{zp_px:04X}
local PLAYER_Y_ADDR = 0x{zp_py:04X}
local PLAYER_MP_ADDR = 0x{zp_mp:04X}
local PLAYER_LVL_ADDR = 0x{zp_lvl:04X}
local DLVL_ADDR = 0x{zp_dlvl:04X}
local GAME_FLAGS_ADDR = 0x{zp_gflags:04X}
local PLAYER_HP_ADDR = 0x{zp_hp:04X}
local POISON_ADDR = 0x{zp_poison:04X}
local PLAYER_DATA_ADDR = 0x{player_data:04X}
local INV_ITEM_ID_ADDR = 0x{inv_item_id:04X}
local INV_QTY_ADDR = 0x{inv_qty:04X}
local INV_STRIDE = INV_QTY_ADDR - INV_ITEM_ID_ADDR   -- TOTAL_INV_SLOTS (34)
local TURN_LO_ADDR = 0x{turn_lo:04X}
local MONSTER_TABLE_ADDR = 0x{monster_table:04X}
local CR_LEVEL_ADDR = 0x{cr_level:04X}
local SAVE_DEV_ADDR = 0x{save_device:04X}
local DISK_SETUP_DONE_ADDR = 0x{disk_setup_done:04X}
local BUSY_ADDR = 0x{busy_addr:04X}
local SIO_SECTOR_BUF_ADDR = 0x{sio_sector_buf:04X}
local EXIT_SIO_ADDR = 0x{exit_sio:04X}
local SHUFFLES_ADDR = 0x{shuffles:04X}   -- 174 bytes: potion, scroll, ring, wand, staff (Default RAM)
local ID_KNOWN_ADDR = 0x{id_known:04X}   -- 47 bytes (Default RAM)
local RECALL_ADDR = 0x{recall_data:04X}   -- 1116 bytes: 4 * 279 species (Default RAM)
local SCREEN_RAM = 0x{SCREEN_RAM:04X}
local ROW18 = 0x{ROW18_ADDR:04X}
local ROW23 = 0x{ROW23_ADDR:04X}
{cat_ids}
local BALROG_ID = {catalog_lore.const("CATALOG_BALROG_ID")}
local IGGY_ID = {catalog_lore.const("CATALOG_IGGY_ID")}

local function wait_frames(n)
    for _ = 1, n do emu.wait(1/60) end
end

local function sc_to_ascii(b)
    b = b & 0x7F
    if b == 0x00 then return "@" end
    if b >= 0x01 and b <= 0x1A then return string.char(0x60 + b) end
    if (b >= 0x1B and b <= 0x1F) or (b >= 0x5B and b <= 0x5F) then
        return string.char(0x40 + (b & 0x1F))
    end
    if b >= 0x20 and b <= 0x3F then return string.char(b) end
    if b == 0x40 then return "-" end
    if b >= 0x41 and b <= 0x5A then return string.char(b) end
    return "."
end

local function rowtext(r)
    local base = SCREEN_RAM + r * 40
    local chars = {{}}
    for c = 0, 39 do
        chars[c + 1] = sc_to_ascii(prog:read_u8(base + c))
    end
    return table.concat(chars)
end

local function screen_has(txt)
    for r = 0, 24 do
        if string.find(rowtext(r), txt, 1, true) then return true end
    end
    return false
end

local function assert_line(name, ok)
    print("ASSERT " .. (ok and "PASS " or "FAIL ") .. name)
end

-- key_polled: input_get_key has read the empty buffer since it was last
-- cleared. A modal prompt empties the buffer before it reads
-- (input_wait_release), so a key written as soon as the prompt's text shows
-- would be dropped. The tap is kept in a global, as the playtester's bridge
-- keeps its own: a tap Lua collects stops firing.
local cpu = manager.machine.devices[":maincpu"]
local key_polled = false
_G.harness_key_poll_tap = prog:install_read_tap(KBDBUF_LEN, KBDBUF_LEN, "harness_key_poll",
    function(offset, data, mask)
        if data ~= 0 then return end   -- the dequeue taking a key, not a wait
        local pc = cpu.state["PC"].value
        if pc >= KEY_WAIT_START and pc <= KEY_WAIT_END then key_polled = true end
    end)

-- wait_for_key_poll: until the program waits in input_get_key; a key fed any
-- earlier can be flushed, so not seeing the wait fails the scenario.
local function wait_for_key_poll(keys)
    key_polled = false
    for _ = 1, 300 do
        if key_polled then return end
        emu.wait(1/60)
    end
    assert_line("key_wait_seen_before_" .. keys, false)
end

local function send_key(petscii)
    for _ = 1, 300 do
        if prog:read_u8(KBDBUF_LEN) == 0 and prog:read_u8(0xD301) == 0xFE then break end
        emu.wait(1/60)
    end
    wait_for_key_poll(string.format("%02X", petscii))
    prog:write_u8(KBDBUF, petscii)
    prog:write_u8(KBDBUF_LEN, 1)
    for _ = 1, 300 do
        emu.wait(1/60)
        if prog:read_u8(KBDBUF_LEN) == 0 and prog:read_u8(0xD301) == 0xFE then break end
    end
    wait_frames(10)
end

local function send_int(n)
    local s = tostring(n)
    for i = 1, #s do send_key(string.byte(s, i)) end
    send_key(0x0D)
end

-- type_ahead: keys typed together while the program waits for one, as a
-- fast typist's would be queued by the keyboard IRQ.
local function type_ahead(keys)
    wait_for_key_poll("type_ahead")
    for i, k in ipairs(keys) do prog:write_u8(KBDBUF + i - 1, k) end
    prog:write_u8(KBDBUF_LEN, #keys)
    wait_frames(30)
end

local function wait_screen(txt, max_tenths)
    for _ = 1, (max_tenths or 60) do
        if screen_has(txt) then return true end
        emu.wait(0.1)
    end
    return screen_has(txt)
end

local function press_until(txt, petscii, tries)
    for _ = 1, (tries or 12) do
        if screen_has(txt) then return true end
        send_key(petscii)
        if wait_screen(txt, 50) then return true end
    end
    return screen_has(txt)
end

local function drain_more(max_presses)
    for _ = 1, (max_presses or 8) do
        if not screen_has("-more-") then break end
        send_key(0x20)
        wait_frames(20)
    end
end

local function in_town()
    if prog:read_u8(DLVL_ADDR) ~= 0 then return false end
    if screen_has("Character") or screen_has("Inventory") or screen_has("Equipment") or screen_has("Command Reference") then
        return false
    end
    local walls = 0
    for r = 2, 20 do
        local base = SCREEN_RAM + r * 40
        for c = 1, 38 do
            if prog:read_u8(base + c) == 0x23 then
                walls = walls + 1
            end
        end
    end
    return walls >= 20
end

local function wait_title()
    for _ = 1, 1000 do
        emu.wait(0.1)
        -- boot.s streams MORIA8.PKB through BOOT_STAGE_BUF ($0980, inside SCREEN_RAM),
        -- which briefly contains "N)ew  L)oad"; wait until entry_main has set CHBAS/PORTB.
        if prog:read_u8(0x02F4) == 0x04 and prog:read_u8(0xD301) == 0xFE
           and screen_has("N)ew") and screen_has("L)oad") then
            return true
        end
    end
    return false
end

local function start_new_game(class_key)
    if not wait_title() then
        assert_line("title_reached", false)
        manager.machine:exit()
        return false
    end
    press_until("Choose your race", 0x4E) -- 'N'
    press_until("Roll Statistics", 0x41)  -- 'A' (Human)
    press_until("Choose your class", 0x0D) -- RETURN (accept stats)
    press_until("Enter your name", string.byte(class_key or "A"))
    send_key(0x54) -- 'T'
    send_key(0x45) -- 'E'
    send_key(0x53) -- 'S'
    send_key(0x54) -- 'T'
    press_until("Choose your sex", 0x0D)
    press_until("Character Info", 0x41) -- 'A' (Male)
    for _ = 1, 200 do
        if screen_has("Character Info") then send_key(0x20) end
        wait_frames(20)
        drain_more(2)
        if in_town() and prog:read_u8(PLAYER_X_ADDR) > 0 and prog:read_u8(PLAYER_Y_ADDR) > 0 then
            return true
        end
    end
    return false
end

local function wizard_menu_open(tries)
    for _ = 1, (tries or 12) do
        if screen_has("Q to cancel") then return true end
        drain_more(2)
        if screen_has("WIZARD?") then
            send_key(0x59) -- 'Y'
            if wait_screen("Q to cancel", 60) then return true end
        else
            send_key(0x17) -- CTRL+W
            wait_frames(30)
            if screen_has("WIZARD?") then
                send_key(0x59)
                if wait_screen("Q to cancel", 60) then return true end
            end
            if wait_screen("Q to cancel", 60) then return true end
        end
    end
    return false
end

-- inv_seed(slot, fields): the 8 inventory fields of one slot
-- (id, qty, p1, to_hit, to_dam, to_ac, flags, ego).
local function inv_seed(slot, f)
    for k = 0, 7 do prog:write_u8(INV_ITEM_ID_ADDR + k * INV_STRIDE + slot, f[k + 1]) end
end
local function inv_field(slot, k)
    return prog:read_u8(INV_ITEM_ID_ADDR + k * INV_STRIDE + slot)
end

local function descend_to_dl1()
    for _ = 1, 12 do
        send_key(0x4C) -- 'L'
        wait_frames(20)
        drain_more(2)
        send_key(0x3E) -- '>'
        for _ = 1, 120 do
            wait_frames(10)
            if prog:read_u8(DLVL_ADDR) == 1 and prog:read_u8(BUSY_ADDR) == 0 and not screen_has("GENERATING") then
                return true
            end
        end
    end
    return prog:read_u8(DLVL_ADDR) == 1
end
"""

    if scenario == "boot_title":
        body = """
function run()
    local ok = wait_title()
    assert_line("boot_title_menu", ok)
    -- Centred from its length: a hard-coded 35 left it off centre (2026-11-12).
    local menu = "N)ew  L)oad  D)isk Setup  A)bout"
    local start = math.floor((40 - #menu) / 2)
    assert_line("title_menu_centred", string.sub(rowtext(18), start + 1, start + #menu) == menu)
    local portb = prog:read_u8(0xD301)
    assert_line("portb_game_ram", portb == 0xFE)
    local chbase = prog:read_u8(0x02F4)
    assert_line("chbase_0400", chbase == 0x04 and prog:read_u8(0x0402) ~= 0)
    local stairs_up = prog:read_u8(KBCODE_TABLE + 0x60) == 0x3C
    local stairs_dn = prog:read_u8(KBCODE_TABLE + 0x62) == 0x3E
    local tunnel_plus = prog:read_u8(KBCODE_TABLE + 0x4F) == 0x2B and prog:read_u8(KBCODE_TABLE + 0x77) == 0x2B
    assert_line("kbcode_pc_shifted_stairs_and_plus", stairs_up and stairs_dn and tunnel_plus)
    local brk_field = manager.machine.ioport.ports[":keyboard.0"].fields["Break"]
    brk_field:set_value(1)
    wait_frames(4)
    brk_field:set_value(0)
    wait_frames(4)
    assert_line("mame_backspace_break_queues_del", prog:read_u8(IGK_CHAR) == 0x14)
    manager.machine:exit()
end
"""
    elif scenario == "xe_cache_verify":
        expected_xe = 1 if machine == "a130xe" else 0
        body = f"""
function run()
    local ok = wait_title()
    assert_line("boot_title_menu", ok)
    local xe = prog:read_u8(XE_PRESENT)
    assert_line("xe_detect_{machine}", xe == {expected_xe})
    if {expected_xe} == 1 then
        -- All 17 cached slots (1..9 and 16, 0 gameplay overlays, 10..13 and 15
        -- the monster catalog's records, 14 TITLE.DAT; cold OVL.STA & OVL.TTL are uncached)
        -- must have bit 7 set
        local all_slots_hot = true
        for slot = 0, 16 do
            if (prog:read_u8(XE_SLOT_POP + slot) & 0x80) == 0 then
                all_slots_hot = false
                break
            end
        end
        assert_line("xe_all_17_slots_preloaded", all_slots_hot)
    end
    manager.machine:exit()
end
"""
    elif scenario in ("catalog_spawn", "catalog_spawn_130xe"):
        # The monster catalog (2026-11-05): DL1 holds VMS's population scaled
        # to 80x48 (5-7), every live species was fetched from MONSTER.CAT (a
        # sector read on the 800XL, the preloaded copy on the 130XE) with its
        # level and its name in the $D800 pool matching the catalog's, and from
        # DL50 one awake Evil Iggy or Balrog joins the level.
        count = catalog_lore.const("CATALOG_COUNT")
        levels = catalog_lore.field("cat_cr_level")
        names = [catalog_lore.name(cid) + [0] for cid in range(count)]
        ext_recs = [list(r) for r in catalog_disk.ext_records()]
        body = """
local LEVELS = {CAT_LEVELS}
local NAMES = {CAT_NAMES}
local EXT_RECS = {CAT_EXT_RECS}
local function slot_id(t)
    return prog:read_u8(CAT_SLOT_ID_LO_ADDR + t) + prog:read_u8(CAT_SLOT_ID_HI_ADDR + t) * 256
end
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    assert_line("dlvl_1_reached", descend_to_dl1())
    local mt = MONSTER_TABLE_ADDR
    local count, types = 0, {}
    for i = 0, 31 do
        local t = prog:read_u8(mt + i * 12 + 2)
        if t ~= 0xFF then count = count + 1 types[t] = true end
    end
    print("DIAG DL1 monsters: " .. count)
    assert_line("cat_population", count >= 5)
    local loaded, fields, names = true, true, true
    for t, _ in pairs(types) do
        if t >= 32 or prog:read_u8(CAT_SLOT_ID_HI_ADDR + t) == 0xFF then
            loaded = false
            print("DIAG type " .. t .. " has no species")
        else
            local cid = slot_id(t)
            if prog:read_u8(CR_LEVEL_ADDR + t) ~= LEVELS[cid + 1] then
                fields = false
                print("DIAG slot " .. t .. " id " .. cid .. " level " .. prog:read_u8(CR_LEVEL_ADDR + t))
            end
            local ptr = prog:read_u8(CR_NAME_LO_ADDR + t) + prog:read_u8(CR_NAME_HI_ADDR + t) * 256
            local want = NAMES[cid + 1]
            for k = 1, #want do
                if prog:read_u8(ptr + k - 1) ~= want[k] then
                    names = false
                    print("DIAG slot " .. t .. " id " .. cid .. " name byte " .. k)
                    break
                end
            end
        end
    end
    assert_line("cat_slots_loaded", loaded)
    assert_line("cat_fields", fields)
    assert_line("cat_names", names)
    assert_line("wizard_open", wizard_menu_open())
    assert_line("wizard_dlvl_prompt", press_until("DLVL", 0x4C))
    send_key(0x35) -- '5'
    send_key(0x30) -- '0'
    send_key(0x0D) -- RETURN
    local settled = 0
    for _ = 1, 200 do
        wait_frames(10)
        drain_more(2)
        if prog:read_u8(DLVL_ADDR) == 50 and prog:read_u8(BUSY_ADDR) == 0 and not screen_has("GENERATING") then
            settled = settled + 1
            if settled >= 3 then break end
        else
            settled = 0
        end
    end
    assert_line("cat_dl50", prog:read_u8(DLVL_ADDR) == 50)
    local winners, awake, seen = 0, false, ""
    for i = 0, 31 do
        local b = mt + i * 12
        local t = prog:read_u8(b + 2)
        if t < 32 then
            local cid = slot_id(t)
            seen = seen .. " " .. cid
            if cid == IGGY_ID or cid == BALROG_ID then
                winners = winners + 1
                awake = (prog:read_u8(b + 5) & 0x01) == 1 and prog:read_u8(b + 7) == 0
            end
        end
    end
    print("DIAG DL50 win creatures: " .. winners .. " ids:" .. seen)
    assert_line("cat_win_creature", winners == 1)
    assert_line("cat_win_awake", awake)
    local last_cid = prog:read_u8(CAT_RECORD_ADDR) + prog:read_u8(CAT_RECORD_ADDR + 1) * 256
    local ext_ok = (CAT_EXT_RECORD_ADDR == CAT_RECORD_ADDR + 49) and (last_cid >= 0 and last_cid < #EXT_RECS)
    if ext_ok then
        local want_ext = EXT_RECS[last_cid + 1]
        for k = 1, 8 do
            if prog:read_u8(CAT_EXT_RECORD_ADDR + k - 1) ~= want_ext[k] then
                ext_ok = false
                print("DIAG cat_ext_record mismatch at byte " .. k .. " for cid " .. last_cid)
                break
            end
        end
    end
    assert_line("cat_ext_record_57b", ext_ok)
    manager.machine:exit()
end
""".replace("{CAT_LEVELS}", "{" + ",".join(map(str, levels)) + "}").replace(
            "{CAT_NAMES}", "{" + ",".join("{" + ",".join(map(str, n)) + "}" for n in names) + "}").replace(
            "{CAT_EXT_RECS}", "{" + ",".join("{" + ",".join(map(str, r)) + "}" for r in ext_recs) + "}")
    elif scenario == "town_to_dungeon_130xe":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("town_130xe_ready", ok)
    assert_line("xe_active", prog:read_u8(XE_PRESENT) == 1)
    for i = 0, 31 do
        local base = MONSTER_TABLE_ADDR + i * 12
        if prog:read_u8(base + 2) ~= 0xFF and prog:read_u8(base + 0) == 51 and prog:read_u8(base + 1) == 16 then
            prog:write_u8(base + 2, 0xFF)
            local ma = 0xC100 + 16 * 80 + 51
            prog:write_u8(ma, prog:read_u8(ma) & 0xFE)
        end
    end
    prog:write_u8(PLAYER_X_ADDR, 51)
    prog:write_u8(PLAYER_Y_ADDR, 17)
    prog:write_u8(PLAYER_DATA_ADDR + 49, 51)
    prog:write_u8(PLAYER_DATA_ADDR + 50, 17)
    send_key(0x4B) -- 'K' north onto Home door (51, 16)
    assert_line("home_overlay_130xe_open", wait_screen("Home", 80))
    send_key(0x51) -- 'Q' exit Home back to Town
    wait_frames(40)
    assert_line("home_overlay_130xe_closed", in_town() and not screen_has("Home"))
    local dl1 = descend_to_dl1()
    assert_line("dungeon_130xe_dl1", dl1)
    manager.machine:exit()
end
"""
    elif scenario in ("save_load", "save_load_130xe"):
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    -- Cloak (slot 32) and Secondary weapon (slot 33); ring2 slot 31 stays empty.
    inv_seed(32, {ITEM_SLOT_CLOAK, 1, 0, 0, 0, 1, 0, ITEM_PAGE_CLOAK})
    inv_seed(33, {ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6})
    -- Flavour shuffles (174 B), known bits (47 B), and persistent recall[279]
    -- (1,116 B) live in Default RAM (< $C100) and serialize in Save V2 ($20).
    -- Mark both Page 0 and Page 1 known bits, plus recall head/tail.
    prog:write_u8(ID_KNOWN_ADDR + (ITEM_RING_OF_LORDLY_PROTECTION_FIRE >> 3),
        prog:read_u8(ID_KNOWN_ADDR + (ITEM_RING_OF_LORDLY_PROTECTION_FIRE >> 3)) | (1 << (ITEM_RING_OF_LORDLY_PROTECTION_FIRE & 7)))
    prog:write_u8(ID_KNOWN_ADDR + (ITEM_POTION_OF_RESTORE_STRENGTH >> 3),
        prog:read_u8(ID_KNOWN_ADDR + (ITEM_POTION_OF_RESTORE_STRENGTH >> 3)) | (1 << (ITEM_POTION_OF_RESTORE_STRENGTH & 7)))
    if RECALL_ADDR ~= 0 then
        prog:write_u8(RECALL_ADDR + 0, 0x5A)
        prog:write_u8(RECALL_ADDR + 1110, 0xA5)
    end
    local saved_shuf = {}
    local saved_known = {}
    for i = 0, 173 do saved_shuf[#saved_shuf + 1] = prog:read_u8(SHUFFLES_ADDR + i) end
    for i = 0, 46 do saved_known[#saved_known + 1] = prog:read_u8(ID_KNOWN_ADDR + i) end
    local saved_rec0 = RECALL_ADDR ~= 0 and prog:read_u8(RECALL_ADDR + 0) or 0
    local saved_rec1 = RECALL_ADDR ~= 0 and prog:read_u8(RECALL_ADDR + 1110) or 0
    send_key(0xD3) -- SHIFT+S (save & quit) -> prompts Disk Setup on first save
    assert_line("save_disk_setup_prompt", wait_screen("DISK SETUP", 80))
    send_key(0x33) -- 3) Done (default Save: D2:)
    assert_line("save_disk_init_prompt", wait_screen("Initialize this disk? (Y/N)", 80))
    send_key(0x59) -- 'Y' -> initialize blank Save Disk in D2:
    assert_line("save_slot_prompt", wait_screen("Select Slot 1-4", 120))
    send_key(0x31) -- Slot 1
    local overwrite_sent = false
    for _ = 1, 300 do
        wait_frames(15)
        if not overwrite_sent and screen_has("Overwrite?") then
            overwrite_sent = true
            send_key(0x59)
        end
        if screen_has("-more-") then send_key(0x20) end
        if screen_has("N)ew") and screen_has("L)oad") then break end
    end
    assert_line("title_after_save", screen_has("N)ew") and screen_has("L)oad"))
    inv_seed(32, {0xFF, 0, 0, 0, 0, 0, 0, 0}) -- only the load can bring them back
    inv_seed(33, {0xFF, 0, 0, 0, 0, 0, 0, 0})
    for i = 0, 173 do prog:write_u8(SHUFFLES_ADDR + i, saved_shuf[i + 1] ~ 0x55) end
    for i = 0, 46 do prog:write_u8(ID_KNOWN_ADDR + i, 0) end
    if RECALL_ADDR ~= 0 then
        prog:write_u8(RECALL_ADDR + 0, 0)
        prog:write_u8(RECALL_ADDR + 1110, 0)
    end
    send_key(0x4C) -- 'L' (load game)
    assert_line("load_slots_shown", wait_screen("Select Slot 1-4", 80))
    send_key(0x31) -- Slot 1
    for _ = 1, 300 do
        wait_frames(15)
        if prog:read_u8(PLAYER_X_ADDR) > 0 and screen_has("Welcome back") then break end
    end
    assert_line("save_load_resumed", prog:read_u8(PLAYER_X_ADDR) > 0)
    assert_line("save_load_secondary_restored",
        INV_STRIDE == 34
        and inv_field(33, 0) == ITEM_SLOT_DAGGER and inv_field(33, 3) == 3 and inv_field(33, 4) == 4
        and inv_field(33, 6) == 2 and inv_field(33, 7) == (ITEM_PAGE_DAGGER | 6)
        and inv_field(32, 0) == ITEM_SLOT_CLOAK and inv_field(32, 5) == 1
        and inv_field(32, 7) == ITEM_PAGE_CLOAK
        and inv_field(31, 0) == 0xFF)
    local same = SHUFFLES_ADDR ~= 0 and ID_KNOWN_ADDR ~= 0
    for i = 0, 173 do same = same and prog:read_u8(SHUFFLES_ADDR + i) == saved_shuf[i + 1] end
    for i = 0, 46 do same = same and prog:read_u8(ID_KNOWN_ADDR + i) == saved_known[i + 1] end
    assert_line("save_load_high_ram_restored", same)
    assert_line("save_load_recall_restored",
        RECALL_ADDR ~= 0
        and prog:read_u8(RECALL_ADDR + 0) == saved_rec0
        and prog:read_u8(RECALL_ADDR + 1110) == saved_rec1)
    manager.machine:exit()
end
"""
    elif scenario == "save_negative":
        body = """
local dirty_sectors = {}
_G.harness_sio_writeback_tap = prog:install_read_tap(0x0303, 0x0303, "harness_sio_writeback",
    function(offset, data, mask)
        local pc = cpu.state["PC"].value
        if pc < EXIT_SIO_ADDR or pc >= EXIT_SIO_ADDR + 0x50 then return end
        if data ~= 0x01 then return end
        local dcomnd = prog:read_u8(0x0302)
        if dcomnd ~= 0x50 and dcomnd ~= 0x57 then return end
        if prog:read_u8(0x0300) ~= 0x31 or prog:read_u8(0x0301) ~= 2 then return end
        local sec = prog:read_u8(0x030A) + prog:read_u8(0x030B) * 256
        if sec >= 1 and sec <= 1040 then
            local bytes = {}
            for i = 0, 127 do
                bytes[i + 1] = string.char(prog:read_u8(SIO_SECTOR_BUF_ADDR + i))
            end
            dirty_sectors[sec] = table.concat(bytes)
        end
    end)

local function flush_save_atr()
    local count = 0
    local f = assert(io.open("LEGAL_SAVE_IMAGE", "r+b"))
    for sec, payload in pairs(dirty_sectors) do
        f:seek("set", 16 + (sec - 1) * 128)
        f:write(payload)
        count = count + 1
    end
    f:flush()
    f:close()
    return count
end

local function read_atr()
    local f = assert(io.open("LEGAL_SAVE_IMAGE", "rb"))
    local data = f:read("a")
    f:close()
    return data
end

local function patch_atr(patches)
    local f = assert(io.open("LEGAL_SAVE_IMAGE", "r+b"))
    for _, p in ipairs(patches) do
        f:seek("set", p[1])
        f:write(p[2])
    end
    f:flush()
    f:close()
end

function run()
    local save_drive = nil
    for _, image in pairs(manager.machine.images) do
        if image.filename == "LEGAL_SAVE_IMAGE" then save_drive = image end
    end
    assert_line("neg_save_drive_found", save_drive ~= nil)

    local ok = start_new_game("A")
    assert_line("neg_chargen_town_ready", ok)
    send_key(0xD3) -- SHIFT+S -> Disk Setup
    assert_line("neg_disk_setup_prompt", wait_screen("DISK SETUP", 80))
    send_key(0x33) -- 3) Done (default Save: D2:)
    assert_line("neg_init_prompt", wait_screen("Initialize this disk? (Y/N)", 80))
    send_key(0x59) -- 'Y'
    assert_line("neg_slot_prompt", wait_screen("Select Slot 1-4", 120))
    send_key(0x31) -- Slot 1
    local overwrite_sent = false
    for _ = 1, 300 do
        wait_frames(15)
        if not overwrite_sent and screen_has("Overwrite?") then
            overwrite_sent = true
            send_key(0x59)
        end
        if screen_has("-more-") then send_key(0x20) end
        if screen_has("N)ew") and screen_has("L)oad") then break end
    end
    assert_line("neg_title_after_save", screen_has("N)ew") and screen_has("L)oad"))
    assert_line("neg_flushed_save_sectors", flush_save_atr() >= 55)
    save_drive:unload()

    local atr = read_atr()
    local start_sec = nil
    for idx = 0, 63 do
        local dir_sec = 361 + (idx // 8)
        local ent_off = 16 + (dir_sec - 1) * 128 + (idx % 8) * 16
        local flags = atr:byte(ent_off + 1)
        if flags == 0 then break end
        if (flags & 0x80) == 0 and atr:sub(ent_off + 6, ent_off + 16) == "SAVE0   SAV" then
            start_sec = atr:byte(ent_off + 4) + atr:byte(ent_off + 5) * 256
            break
        end
    end
    local sec = start_sec or 0
    local chain = {}
    local seen = {}
    while sec ~= 0 and not seen[sec] do
        seen[sec] = true
        local sec_off = 16 + (sec - 1) * 128
        local cnt = atr:byte(sec_off + 0x7D + 1)
        local nxt = ((atr:byte(sec_off + 0x7E + 1) & 3) << 8) | atr:byte(sec_off + 0x7F + 1)
        chain[#chain + 1] = {sec, cnt}
        sec = nxt
    end
    local sec0_off = 16 + (start_sec - 1) * 128
    local orig_sec0_cnt, orig_sec0_7e, orig_sec0_7f = atr:byte(sec0_off + 0x7D + 1, sec0_off + 0x7F + 1)
    local last_sec, last_cnt = chain[#chain][1], chain[#chain][2]
    local last_off = 16 + (last_sec - 1) * 128 + last_cnt - 1
    local orig_tail = atr:byte(last_off + 1)
    assert_line("neg_save0_v23_located",
        start_sec ~= nil and #chain >= 55 and atr:sub(sec0_off + 1, sec0_off + 8) == "M8SV\\x06\\x01\\x20\\x23")

    -- 1. Wrong version ($22 -> Unsupported save.)
    patch_atr({{sec0_off + 7, string.char(0x22)}})
    assert_line("neg_mount_v22", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_v22_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    assert_line("neg_v22_rejected", wait_screen("Unsupported save.", 100) and not in_town())
    send_key(0x20)
    assert_line("neg_v22_title_recovery", wait_title())

    -- 2. Corrupt checksum at exact full byte count (-> Save file corrupt!)
    save_drive:unload()
    patch_atr({
        {sec0_off + 7, string.char(0x23)},
        {last_off, string.char(orig_tail ~ 0xFF)},
    })
    assert_line("neg_mount_cksum", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_cksum_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    assert_line("neg_cksum_rejected", wait_screen("Save file corrupt!", 120) and not in_town())
    send_key(0x20)
    assert_line("neg_cksum_title_recovery", wait_title())

    -- 3. Truncated Save V2 ($22 header intact, DOS 2.5 EOF at 64 B -> Save file corrupt!)
    save_drive:unload()
    patch_atr({
        {last_off, string.char(orig_tail)},
        {sec0_off + 0x7D, string.char(64, orig_sec0_7e & 0xFC, 0)},
    })
    assert_line("neg_mount_trunc", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_trunc_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    assert_line("neg_trunc_rejected", wait_screen("Save file corrupt!", 100) and not in_town())
    send_key(0x20)
    assert_line("neg_trunc_title_recovery", wait_title())

    -- 4. Legacy Save V2 ("MORIA01\x22") loads via Save Slots and upgrades to M8SV $23 on re-save
    save_drive:unload()
    local ck_hi_off = last_off
    local ck_lo_off = (last_cnt >= 2) and (last_off - 1)
        or (16 + (chain[#chain - 1][1] - 1) * 128 + chain[#chain - 1][2] - 1)
    local v3_hdr = "M8SV\\x06\\x01\\x20\\x23"
    local v2_hdr = "MORIA01\\x22"
    local hdr_delta = 0
    for i = 1, 8 do hdr_delta = hdr_delta + v2_hdr:byte(i) - v3_hdr:byte(i) end
    local v2_ck = (atr:byte(ck_lo_off + 1) + atr:byte(ck_hi_off + 1) * 256 + hdr_delta) & 0xFFFF
    patch_atr({
        {sec0_off, v2_hdr},
        {sec0_off + 0x7D, string.char(orig_sec0_cnt, orig_sec0_7e, orig_sec0_7f)},
        {ck_lo_off, string.char(v2_ck & 0xFF)},
        {ck_hi_off, string.char((v2_ck >> 8) & 0xFF)},
    })
    assert_line("neg_mount_v2", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_v2_slots", wait_screen("Select Slot 1-4", 80) and wait_screen("test", 60))
    send_key(0x31)
    for _ = 1, 300 do
        wait_frames(15)
        if prog:read_u8(PLAYER_X_ADDR) > 0 and screen_has("Welcome back") then break end
    end
    assert_line("neg_v2_loaded", prog:read_u8(PLAYER_X_ADDR) > 0 and in_town())

    dirty_sectors = {}
    send_key(0xD3) -- SHIFT+S -> upgrade V2 in RAM back to V3 on disk
    assert_line("neg_v2_save_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    local overwrite_sent = false
    for _ = 1, 300 do
        wait_frames(15)
        if not overwrite_sent and screen_has("Overwrite?") then
            overwrite_sent = true
            send_key(0x59)
        end
        if screen_has("-more-") then send_key(0x20) end
        if screen_has("N)ew") and screen_has("L)oad") then break end
    end
    assert_line("neg_v2_upgraded_title", screen_has("N)ew") and screen_has("L)oad"))
    assert_line("neg_v2_upgraded_flushed", flush_save_atr() >= 55)
    save_drive:unload()
    local atr_up = read_atr()
    local up_sec = nil
    for idx = 0, 63 do
        local dir_sec = 361 + (idx // 8)
        local ent_off = 16 + (dir_sec - 1) * 128 + (idx % 8) * 16
        local flags = atr_up:byte(ent_off + 1)
        if flags == 0 then break end
        if (flags & 0x80) == 0 and atr_up:sub(ent_off + 6, ent_off + 16) == "SAVE0   SAV" then
            up_sec = atr_up:byte(ent_off + 4) + atr_up:byte(ent_off + 5) * 256
            break
        end
    end
    local up_off = up_sec and (16 + (up_sec - 1) * 128) or 0
    assert_line("neg_v2_upgraded_to_v3", up_sec ~= nil and atr_up:sub(up_off + 1, up_off + 8) == v3_hdr)

    -- Reload upgraded V3 save cleanly into town for Step 5 save-write checks
    assert_line("neg_mount_valid", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_valid_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    for _ = 1, 300 do
        wait_frames(15)
        if prog:read_u8(PLAYER_X_ADDR) > 0 and screen_has("Welcome back") then break end
    end
    assert_line("neg_valid_reload_ok", prog:read_u8(PLAYER_X_ADDR) > 0 and in_town())

    -- 5. Save-write failures (in town with D2: ready):
    --    (a) SAVE2.SAV missing/deleted in DOS 2.5 directory -> SAVE_OPEN failure
    --    (b) SAVE1.SAV truncated sector budget (4 sectors = 500 B) -> DISK_FULL mid-write
    --    (c) Restore directory and verify normal writable save + reload on Slot 1 succeeds
    save_drive:unload()
    local atr_wr = read_atr()
    local slot1_ent, slot2_ent = nil, nil
    for idx = 0, 63 do
        local dir_sec = 361 + (idx // 8)
        local ent_off = 16 + (dir_sec - 1) * 128 + (idx % 8) * 16
        local flags = atr_wr:byte(ent_off + 1)
        if flags == 0 then break end
        local fn = atr_wr:sub(ent_off + 6, ent_off + 16)
        if (flags & 0x80) == 0 and fn == "SAVE1   SAV" then slot1_ent = ent_off end
        if (flags & 0x80) == 0 and fn == "SAVE2   SAV" then slot2_ent = ent_off end
    end
    assert_line("neg_wr_slots_located", slot1_ent ~= nil and slot2_ent ~= nil)
    local orig_s1_cnt = atr_wr:sub(slot1_ent + 2, slot1_ent + 3)
    local orig_s2_flg = atr_wr:byte(slot2_ent + 1)
    patch_atr({
        {slot1_ent + 1, string.char(4, 0)},
        {slot2_ent, string.char(0x80)},
    })
    assert_line("neg_mount_wr_fail", save_drive:load("LEGAL_SAVE_IMAGE") == nil)

    send_key(0xD3) -- SHIFT+S -> Slot 3 (deleted SAVE2.SAV -> OPEN error)
    assert_line("neg_wr_open_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x33)
    assert_line("neg_wr_open_rejected", wait_screen("Disk error!", 100) and not screen_has("Game saved!") and not in_town())
    send_key(0x20)
    wait_frames(30)
    assert_line("neg_wr_open_recovery", in_town())

    send_key(0xD3) -- SHIFT+S -> Slot 2 (4-sector SAVE1.SAV -> DISK_FULL mid-write)
    assert_line("neg_wr_full_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x32)
    assert_line("neg_wr_full_rejected", wait_screen("Disk error!", 100) and not screen_has("Game saved!") and not in_town())
    send_key(0x20)
    wait_frames(30)
    assert_line("neg_wr_full_recovery", in_town())

    save_drive:unload()
    patch_atr({
        {slot1_ent + 1, orig_s1_cnt},
        {slot2_ent, string.char(orig_s2_flg)},
    })
    assert_line("neg_mount_wr_valid", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    dirty_sectors = {}
    send_key(0xD3) -- SHIFT+S -> Slot 1 (writable 68-sector SAVE0.SAV)
    assert_line("neg_wr_valid_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    assert_line("neg_wr_valid_overwrite", wait_screen("Overwrite?", 80))
    send_key(0x59)
    for _ = 1, 300 do
        wait_frames(15)
        if screen_has("-more-") then send_key(0x20) end
        if screen_has("N)ew") and screen_has("L)oad") then break end
    end
    assert_line("neg_wr_valid_save_ok", screen_has("N)ew") and screen_has("L)oad"))
    assert_line("neg_wr_flushed", flush_save_atr() >= 55)
    save_drive:unload()
    assert_line("neg_mount_wr_reload", save_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("neg_wr_valid_load_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    for _ = 1, 300 do
        wait_frames(15)
        if prog:read_u8(PLAYER_X_ADDR) > 0 and screen_has("Welcome back") then break end
    end
    assert_line("neg_wr_valid_load_ok", prog:read_u8(PLAYER_X_ADDR) > 0 and in_town())
    manager.machine:exit()
end
"""
    elif scenario == "chargen_town":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    local x0 = prog:read_u8(PLAYER_X_ADDR)
    local y0 = prog:read_u8(PLAYER_Y_ADDR)
    for _, k in ipairs({0x4C, 0x48, 0x4A, 0x4B}) do
        send_key(k)
        wait_frames(25)
        if prog:read_u8(PLAYER_X_ADDR) ~= x0 or prog:read_u8(PLAYER_Y_ADDR) ~= y0 then break end
    end
    assert_line("town_step_moved", prog:read_u8(PLAYER_X_ADDR) ~= x0 or prog:read_u8(PLAYER_Y_ADDR) ~= y0)
    manager.machine:exit()
end
"""
    elif scenario == "dungeon_descend":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    local dl1 = descend_to_dl1()
    assert_line("dlvl_1_reached", dl1 and prog:read_u8(DLVL_ADDR) == 1)
    assert_line("not_in_town", not in_town())
    manager.machine:exit()
end
"""
    elif scenario in ("help_overlay", "help_overlay_130xe"):
        body = """
function run()
    assert_line("legal_title_ready", wait_title())
    local game_drive = nil
    for _, image in pairs(manager.machine.images) do
        if image.filename == "LEGAL_GAME_IMAGE" then game_drive = image end
        if image.filename == "LEGAL_SAVE_IMAGE" then image:unload() end
    end
    assert_line("legal_game_drive", game_drive ~= nil)
    assert_line("legal_mount_save", game_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x41)
    assert_line("legal_load_prompt", wait_screen("Insert program disk", 100))
    send_key(0x1B)
    assert_line("legal_load_cancel", wait_screen("N)ew", 100))
    send_key(0x41) -- Successful retry must retain the same caller snapshot.
    assert_line("legal_title_retry_prompt", wait_screen("Insert program disk", 100))
    local title_saved = {}
    for i = 0, 141 do title_saved[i] = prog:read_u8(LEGAL_SAVE_ADDR + i) end
    assert_line("legal_restore_program", game_drive:load("LEGAL_GAME_IMAGE") == nil)
    send_key(0x20)
    assert_line("legal_title_entry", wait_screen("License & Source", 100))
    local title_stable = true
    for i = 0, 141 do
        if i ~= 0x17 and title_saved[i] ~= prog:read_u8(LEGAL_SAVE_ADDR + i) then title_stable = false end
    end
    assert_line("legal_successful_retry_snapshot", title_stable)
    send_key(0x51)
    assert_line("legal_title_return", wait_title())
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    send_key(0x3F) -- '?' (help)
    assert_line("help_opened", wait_screen("Command Reference", 80))
    assert_line("help_license_hint", screen_has("L:License"))
    send_key(0x20)
    assert_line("help_license_entry", wait_screen("L License / Source", 80))
    assert_line("legal_help_mount_save", game_drive:load("LEGAL_SAVE_IMAGE") == nil)
    send_key(0x4C)
    assert_line("legal_help_load_prompt", wait_screen("Insert program disk", 100))
    local saved = {}
    for i = 0, 141 do saved[i] = prog:read_u8(LEGAL_SAVE_ADDR + i) end
    send_key(0x20) -- Retry while the program disk remains unavailable.
    assert_line("legal_retry_prompt", wait_screen("Insert program disk", 100))
    local stable = true
    for i = 0, 141 do
        if i ~= 0x17 and saved[i] ~= prog:read_u8(LEGAL_SAVE_ADDR + i) then stable = false end
    end
    assert_line("legal_retry_snapshot", stable)
    local checked, restored = false, true
    local cpu = manager.machine.devices[":maincpu"]
    local cancel_tap = prog:install_write_tap(2, 2, "legal_cancel_zp",
        function(offset, data, mask)
            local pc = cpu.state["PC"].value
            if checked or pc < LEGAL_CANCEL_START or pc >= LEGAL_CANCEL_END then return end
            checked = true
            -- Write taps run before the store; all other bytes are restored.
            for i = 0, 141 do
                if i ~= 0x17 and (i < 0x6a or i > 0x6c) then
                    local actual = (i == 0) and data or prog:read_u8(2 + i)
                    if actual ~= saved[i] then restored = false end
                end
            end
        end)
    send_key(0x1B)
    for _ = 1, 100 do
        if in_town() then break end
        emu.wait(0.1)
    end
    cancel_tap:remove()
    assert_line("legal_help_cancel_gameplay", in_town())
    assert_line("legal_cancel_zp", checked and restored)
    assert_line("legal_help_restore_program", game_drive:load("LEGAL_GAME_IMAGE") == nil)
    send_key(0x3F)
    assert_line("help_reopened", wait_screen("Command Reference", 80))
    send_key(0x4C) -- 'L'
    assert_line("legal_menu", wait_screen("License & Source", 100))
    local notice_first = prog:read_u8(LEGAL_NOTICE_ADDR)
    prog:write_u8(LEGAL_NOTICE_ADDR, 0x58) -- request a file absent from this disk
    send_key(0x31)
    assert_line("legal_missing", wait_screen("Document read failed", 100))
    send_key(0x20)
    assert_line("legal_missing_return", wait_screen("1 License", 60))
    assert_line("legal_channel_closed", prog:read_u8(LEGAL_OPENED_ADDR) == 0)
    prog:write_u8(LEGAL_NOTICE_ADDR, notice_first)
    send_key(0x31)
    assert_line("legal_notice", wait_screen("MORIA8 LICENSE NOTICE", 100))
    send_key(0x52) -- restart
    assert_line("legal_restart", wait_screen("MORIA8 LICENSE NOTICE", 100))
    send_key(0x51)
    assert_line("legal_menu_again", wait_screen("1 License", 60))
    send_key(0x32)
    assert_line("legal_offer", wait_screen("MORIA8 SOURCE OFFER", 100))
    send_key(0x51)
    assert_line("legal_menu_final", wait_screen("1 License", 60))
    send_key(0x33) -- '3' System Info
    assert_line("legal_sysinfo_menu", wait_screen("Moria 8 - System Info", 100))
    send_key(0x51) -- 'Q'
    assert_line("legal_sysinfo_menu_back", wait_screen("1 License", 60))
    send_key(0x51)
    assert_line("legal_help_return", wait_screen("Command Reference", 100))
    send_key(0x20) -- SPACE -> Help Page 2
    wait_screen("L License / Source", 60)
    send_key(0x20) -- SPACE -> Help Page 3 Legend
    assert_line("help_page3_legend",
                wait_screen("Map Terrain", 60)
                and wait_screen("[ Armor", 20)
                and wait_screen("] Helm/Bt", 20)
                and wait_screen("[ Ammo", 20)
                and wait_screen("\\\\ Bow", 20))
    send_key(0x51) -- 'Q'
    wait_frames(40)
    assert_line("help_closed", in_town())
    send_key(0x56) -- 'V' System Info
    assert_line("gameplay_sysinfo", wait_screen("Moria 8 - System Info", 100) and screen_has("Turn 0  Town") and screen_has("RNG:"))
    send_key(0x51) -- 'Q'
    wait_frames(40)
    assert_line("gameplay_sysinfo_close", in_town())
    manager.machine:exit()
end
"""
    elif scenario == "ui_modals":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    send_key(0x49) -- 'I' (inventory)
    assert_line("inventory_modal", wait_screen("Inventory", 80))
    assert_line("inventory_burden", wait_screen("Burden:", 40))
    send_key(0x20)
    wait_frames(40)
    send_key(0x45) -- 'E' (equipment)
    assert_line("equipment_modal", wait_screen("Equipment", 80))
    assert_line("equipment_burden", wait_screen("Burden:", 40))
    send_key(0x20)
    wait_frames(40)
    send_key(0xC3) -- SHIFT+C (character sheet)
    assert_line("charsheet_modal", wait_screen("Character", 80))
    assert_line("charsheet_age", wait_screen("Age:", 40))
    send_key(0x20)
    wait_frames(40)
    send_key(0x10) -- CTRL+P (message history)
    assert_line("msg_history_modal", wait_screen("Message History", 80))
    send_key(0x20)
    wait_frames(40)
    assert_line("ui_modals_returned", in_town())
    -- SHIFT+Q with a 'Y' typed right after it: the prompt drops the Y (a
    -- move), so the question waits; 'N' then plays on.
    type_ahead({0xD1, 0x59})
    assert_line("quit_prompt_shown", wait_screen("Do you really want to quit?", 80))
    wait_frames(150)   -- time for a quit to leave the town screen
    assert_line("typed_ahead_y_ignored", screen_has("Do you really want to quit?") and in_town())
    send_key(0x4E) -- 'N'
    wait_frames(40)
    assert_line("quit_declined", in_town() and not screen_has("Do you really want to quit?"))
    -- Rollover, on POKEY's own scan: SHIFT+Q, then Y pressed while Q is
    -- still down, and Q let go first. POKEY reports the Y once the Q is up;
    -- the prompt waits for every key to come up before it listens, so the Y
    -- does not answer.
    local keys = manager.machine.ioport.ports
    local shift = keys[":fake"].fields["Shift"]
    local q = keys[":keyboard.5"].fields["q  Q"]
    local y = keys[":keyboard.5"].fields["y  Y"]
    wait_for_key_poll("rollover")
    shift:set_value(1)
    q:set_value(1)
    wait_frames(6)
    y:set_value(1)
    wait_frames(6)
    q:set_value(0)
    shift:set_value(0)
    wait_frames(6)
    y:set_value(0)
    assert_line("rollover_prompt_shown", wait_screen("Do you really want to quit?", 80))
    wait_frames(150)
    assert_line("rollover_y_ignored", screen_has("Do you really want to quit?") and in_town())
    send_key(0x4E) -- 'N'
    wait_frames(40)
    assert_line("rollover_declined", in_town() and not screen_has("Do you really want to quit?"))
    -- SHIFT still down after SHIFT+Q's Q is let go: the prompt waits for it
    -- too, so a Y pressed meanwhile (a shifted Y, which would say no) does
    -- not answer.
    wait_for_key_poll("shift_held")
    shift:set_value(1)
    q:set_value(1)
    wait_frames(6)
    q:set_value(0)
    wait_frames(6)
    y:set_value(1)
    wait_frames(6)
    y:set_value(0)
    wait_frames(6)
    shift:set_value(0)
    assert_line("shift_prompt_shown", wait_screen("Do you really want to quit?", 80))
    wait_frames(150)
    assert_line("shift_held_y_ignored", screen_has("Do you really want to quit?") and in_town())
    send_key(0x4E) -- 'N'
    wait_frames(40)
    assert_line("shift_declined", in_town() and not screen_has("Do you really want to quit?"))
    for i = 0, 31 do
        local base = MONSTER_TABLE_ADDR + i * 12
        if prog:read_u8(base + 2) ~= 0xFF and prog:read_u8(base + 0) == 51 and prog:read_u8(base + 1) == 16 then
            prog:write_u8(base + 2, 0xFF)
            local ma = 0xC100 + 16 * 80 + 51
            prog:write_u8(ma, prog:read_u8(ma) & 0xFE)
        end
    end
    prog:write_u8(PLAYER_X_ADDR, 51)
    prog:write_u8(PLAYER_Y_ADDR, 17)
    prog:write_u8(PLAYER_DATA_ADDR + 49, 51)
    prog:write_u8(PLAYER_DATA_ADDR + 50, 17)
    send_key(0x4B) -- 'K' north onto Home door (51, 16)
    assert_line("home_overlay_open", wait_screen("Home", 80))
    send_key(0x51) -- 'Q' exit Home back to Town
    wait_frames(40)
    assert_line("home_overlay_closed", in_town() and not screen_has("Home"))
    manager.machine:exit()
end
"""
    elif scenario == "item_actions":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    prog:write_u8(PLAYER_DATA_ADDR + 24, 14)   -- PL_DEX_BASE
    prog:write_u8(PLAYER_DATA_ADDR + 30, 14)   -- PL_DEX_CUR
    prog:write_u8(PLAYER_DATA_ADDR + 26, 13)   -- PL_CHR_BASE
    prog:write_u8(PLAYER_DATA_ADDR + 32, 13)   -- PL_CHR_CUR
    assert_line("wizard_open", wizard_menu_open())
    press_until("ITEM", 0x47) -- 'G'
    send_int(ITEM_POTION_OF_GAIN_DEXTERITY)
    assert_line("wizard_gain_ok", wait_screen("OK", 80))
    send_key(0x51) -- 'Q' (quaff)
    assert_line("quaff_prompt", wait_screen("Quaff which potion", 80))
    send_key(0x41) -- 'A'
    assert_line("quaff_gain_dex", wait_screen("more limber!", 80) and prog:read_u8(PLAYER_DATA_ADDR + 30) == 15)
    drain_more(4)
    wait_frames(30)

    inv_seed(0, {ITEM_SLOT_POTION_OF_CHARISMA, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CHARISMA})
    send_key(0x51) -- 'Q'
    assert_line("quaff_chr_prompt", wait_screen("Quaff which potion", 80))
    send_key(0x41) -- 'A'
    assert_line("quaff_gain_chr", wait_screen("ain't you cute!", 80) and prog:read_u8(PLAYER_DATA_ADDR + 32) == 14)
    drain_more(4)
    wait_frames(30)

    prog:write_u8(PLAYER_HP_ADDR, 1)
    prog:write_u8(PLAYER_DATA_ADDR + 33, 1)
    prog:write_u8(POISON_ADDR, 5)
    inv_seed(0, {ITEM_SLOT_POTION_OF_CURE_CRITICAL_WOUNDS, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CURE_CRITICAL_WOUNDS})
    send_key(0x51) -- 'Q'
    assert_line("quaff_ccw_prompt", wait_screen("Quaff which potion", 80))
    send_key(0x41) -- 'A'
    wait_frames(40)
    drain_more(4)
    assert_line("quaff_ccw", prog:read_u8(PLAYER_HP_ADDR) > 1 and prog:read_u8(POISON_ADDR) == 0)

    prog:write_u8(POISON_ADDR, 5)
    inv_seed(0, {ITEM_SLOT_POTION_OF_NEUTRALIZE_POISON, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_NEUTRALIZE_POISON})
    send_key(0x51) -- 'Q' (OVL_HELP) -> '?' (OVL_UI) -> 'A' (restores OVL_HELP)
    assert_line("quaff_neut_prompt", wait_screen("Quaff which potion", 80))
    send_key(0x3F) -- '?'
    assert_line("quaff_neut_inv_list", wait_screen("Inventory", 150) or wait_screen("Potion", 150))
    send_key(0x41) -- 'A'
    assert_line("quaff_neutralize", wait_screen("You feel better.", 80) and prog:read_u8(POISON_ADDR) == 0)
    -- SHIFT+X (KBCODE Shift+X normalizes to $D8): a cursed primary is
    -- refused with no turn; uncursed, the swap takes one turn and reports
    -- both slots (VMS moria.inc switch_weapon).
    assert_line("kbcode_shift_x_is_d8", prog:read_u8(KBCODE_TABLE + 0x56) == 0xD8)
    drain_more(4)
    wait_frames(60)                          -- the quaff's own turn ends first
    inv_seed(22, {ITEM_SLOT_MACE, 1, 0, 1, 0, 0, 3, ITEM_PAGE_MACE})
    inv_seed(33, {ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6})
    local turn0 = prog:read_u8(TURN_LO_ADDR)
    send_key(0xD8)
    assert_line("exchange_cursed_refused",
        wait_screen("You cannot remove it, it is cursed!", 60)
        and inv_field(22, 0) == ITEM_SLOT_MACE and (inv_field(22, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_MACE
        and inv_field(33, 0) == ITEM_SLOT_DAGGER and (inv_field(33, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_DAGGER
        and prog:read_u8(TURN_LO_ADDR) == turn0)
    prog:write_u8(INV_ITEM_ID_ADDR + 6 * INV_STRIDE + 22, 2) -- lift the curse
    send_key(0xD8)
    -- Each report line decodes its item name from ITEM.CAT on the 800XL's disk
    -- (~0.1 s per sector), so the second line and the turn's end come later.
    assert_line("exchange_report",
        wait_screen("Primary: Dagger (Defender) (+3,+4)", 60)
        and wait_screen("Secondary: Mace (+1,+0)", 60))
    assert_line("exchange_swapped",
        inv_field(22, 0) == ITEM_SLOT_DAGGER and inv_field(22, 3) == 3 and inv_field(22, 7) == (ITEM_PAGE_DAGGER | 6)
        and inv_field(33, 0) == ITEM_SLOT_MACE and inv_field(33, 3) == 1 and inv_field(33, 6) == 2
        and inv_field(33, 7) == ITEM_PAGE_MACE
        and inv_field(32, 0) == ITEM_SLOT_CLOAK and inv_field(31, 0) == 0xFF)
    for _ = 1, 60 do
        if prog:read_u8(TURN_LO_ADDR) == (turn0 + 1) % 256 then break end
        emu.wait(0.1)
    end
    assert_line("exchange_one_turn", prog:read_u8(TURN_LO_ADDR) == (turn0 + 1) % 256)
    manager.machine:exit()
end
"""
    elif scenario == "mage_list":
        body = """
function run()
    local ok = start_new_game("B")
    assert_line("chargen_mage_ready", ok)
    send_key(0x4D) -- 'M' (cast)
    assert_line("cast_book_prompt", wait_screen("Spell book", 80) or screen_has("Cast"))
    send_key(0x41) -- 'A'
    assert_line("cast_which_prompt", wait_screen("Cast which?", 80))
    send_key(0x3F) -- '?'
    assert_line("mage_book_title", wait_screen("Mage Book", 80))
    assert_line("mage_spell_mm", wait_screen("Magic Missile", 20))
    -- The book prompt's '?' list from a second book: the cast runs in
    -- OVL_SPELL and the list in OVL_HELP, and pm_select_book declared only
    -- OVL_UI (a spell gained) to restore. With 708f3df's stack probe gone
    -- the cast came back into OVL_HELP's bytes and hung (build queue,
    -- 2026-11-15). A level 1 Mage knows no Magick I spell: VMS's refusal.
    send_key(0x1B)
    wait_frames(60)
    drain_more(4)
    local free = nil
    for i = 0, 21 do if prog:read_u8(INV_ITEM_ID_ADDR + i) == 0xFF then free = i break end end
    inv_seed(free, {ITEM_SLOT_SPELLBOOK_MAGICK_I, 1, 0, 0, 0, 0, 2, ITEM_PAGE_SPELLBOOK_MAGICK_I})
    send_key(0x4D) -- 'M' (cast)
    assert_line("cast_book2_prompt", wait_screen("Spell book (a-b)?", 80))
    send_key(0x3F) -- '?': the book list
    assert_line("cast_book_list", wait_screen("Magick I", 200))
    assert_line("cast_book_list_ovl_ui", prog:read_u8(CURRENT_OVL) == 6)
    send_key(0x42) -- 'B'
    assert_line("cast_book2_refused", wait_screen("You don't know that spell.", 200))
    drain_more(4)
    -- OVL.UI (6) is still cached from Book-'?': another M -> '?' -> A -> '?'
    -- must execute both Book-'?' and Spell-'?' with 0 overlay_load_disk calls!
    local cpu = manager.machine.devices[":maincpu"]
    local ovl_hits = 0
    local ovl_tap = prog:install_read_tap(OVL_LOAD_DISK_ADDR, OVL_LOAD_DISK_ADDR, "ovl_ui_cache",
        function(offset, data, mask)
            if cpu.state["PC"].value == OVL_LOAD_DISK_ADDR then ovl_hits = ovl_hits + 1 end
        end)
    send_key(0x4D) -- 'M'
    assert_line("cast_cached_book_prompt", wait_screen("Spell book (a-b)?", 80))
    send_key(0x3F) -- Book-'?'
    assert_line("cast_cached_book_list", wait_screen("Magick I", 80))
    send_key(0x41) -- 'A' ([Beginners-Magick])
    assert_line("cast_cached_which", wait_screen("Cast which?", 80))
    send_key(0x3F) -- Spell-'?'
    assert_line("cast_cached_spell_list", wait_screen("Magic Missile", 80))
    send_key(0x1B) -- ESC
    wait_frames(30)
    ovl_tap:remove()
    assert_line("cast_book_and_spell_q_zero_reload", ovl_hits == 0 and prog:read_u8(CURRENT_OVL) == 6)
    local turn_c = prog:read_u8(TURN_LO_ADDR)
    send_key(0x53) -- 'S' (search)
    wait_frames(60)
    assert_line("cast_book2_play_goes_on", in_town() and prog:read_u8(TURN_LO_ADDR) ~= turn_c)
    manager.machine:exit()
end
"""
    elif scenario == "priest_pray":
        body = """
function run()
    local ok = start_new_game("C")
    assert_line("chargen_priest_ready", ok)
    send_key(0x50) -- 'P' (pray)
    assert_line("pray_book_prompt", wait_screen("Prayer book", 80))
    send_key(0x41) -- 'A'
    assert_line("pray_which_prompt", wait_screen("Pray which?", 80))
    send_key(0x3F) -- '?'
    assert_line("priest_book_title", wait_screen("Prayer Book", 80))
    assert_line("priest_names", wait_screen("Bless", 20) and screen_has("Detect Evil"))
    local turn0 = prog:read_u8(TURN_LO_ADDR)
    send_key(0x41) -- 'A'
    for _ = 1, 200 do
        wait_frames(10)
        if screen_has("-more-") then send_key(0x20) end
        if prog:read_u8(TURN_LO_ADDR) ~= turn0 and prog:read_u8(CURRENT_OVL) == 8 then break end
    end
    assert_line("pray_executed", not screen_has("Pray which?") and prog:read_u8(CURRENT_OVL) == 8)
    -- Repeat prayer & cancel while OVL.SPL (8) is warm: 0 overlay_load_disk hits.
    prog:write_u8(PLAYER_DATA_ADDR + 37, 50)
    prog:write_u8(PLAYER_DATA_ADDR + 38, 40)
    prog:write_u8(PLAYER_MP_ADDR, 50)
    prog:write_u8(PLAYER_MP_ADDR + 1, 40)
    local cpu = manager.machine.devices[":maincpu"]
    local ovl_hits = 0
    local ovl_tap = prog:install_read_tap(OVL_LOAD_DISK_ADDR, OVL_LOAD_DISK_ADDR, "ovl_spl_cache",
        function(offset, data, mask)
            if cpu.state["PC"].value == OVL_LOAD_DISK_ADDR then ovl_hits = ovl_hits + 1 end
        end)
    send_key(0x50) -- 'P'
    assert_line("pray_cancel_prompt", wait_screen("Prayer book", 80))
    send_key(0x1B) -- ESC cancel
    wait_frames(30)
    local turn1 = prog:read_u8(TURN_LO_ADDR)
    send_key(0x50) -- 'P'
    assert_line("pray_repeat_book", wait_screen("Prayer book", 80))
    send_key(0x41) -- 'A'
    assert_line("pray_repeat_which", wait_screen("Pray which?", 80))
    send_key(0x41) -- 'A'
    for _ = 1, 80 do
        wait_frames(5)
        if screen_has("-more-") then send_key(0x20) end
        if prog:read_u8(TURN_LO_ADDR) ~= turn1 then break end
    end
    ovl_tap:remove()
    assert_line("pray_repeat_zero_disk",
        ovl_hits == 0 and prog:read_u8(PLAYER_MP_ADDR) == 49 and prog:read_u8(CURRENT_OVL) == 8)
    manager.machine:exit()
end
"""
    elif scenario == "priest_map_area":
        body = """
function run()
    local ok = start_new_game("C")
    assert_line("chargen_priest_ready", ok)
    prog:write_u8(PLAYER_DATA_ADDR + 19, 33)
    prog:write_u8(PLAYER_LVL_ADDR, 33)
    prog:write_u8(PLAYER_DATA_ADDR + 37, 50)
    prog:write_u8(PLAYER_MP_ADDR, 50)
    prog:write_u8(PLAYER_DATA_ADDR + 63, prog:read_u8(PLAYER_DATA_ADDR + 63) | 0x40)
    for i = 0, 30 do
        if prog:read_u8(INV_ITEM_ID_ADDR + i) == 0xFF then
            prog:write_u8(INV_ITEM_ID_ADDR + i, ITEM_SLOT_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
            prog:write_u8(INV_QTY_ADDR + i, 1)
            prog:write_u8(INV_ITEM_ID_ADDR + 7 * INV_STRIDE + i, ITEM_PAGE_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
            break
        end
    end
    send_key(0x50) -- 'P'
    wait_screen("Prayer book", 80)
    send_key(0x42) -- 'B'
    wait_screen("Pray which?", 80)
    send_key(0x3F) -- '?'
    assert_line("sense_surroundings_listed", wait_screen("Sense Surroundings", 80))
    send_key(0x41) -- 'A'
    for _ = 1, 200 do
        emu.wait(0.1)
        if screen_has("-more-") then send_key(0x20) end
        if prog:read_u8(PLAYER_DATA_ADDR + 37) < 50 then break end
    end
    local mp_after = prog:read_u8(PLAYER_DATA_ADDR + 37)
    assert_line("map_mana_spent", mp_after >= 39 and mp_after <= 41)
    manager.machine:exit()
end
"""
    elif scenario == "scroll_map":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    assert_line("wizard_open", wizard_menu_open())
    press_until("ITEM", 0x47) -- 'G'
    send_int(ITEM_SCROLL_OF_MAGIC_MAPPING)
    assert_line("wizard_gain_ok", wait_screen("OK", 80))
    send_key(0x52) -- 'R' (read scroll)
    assert_line("read_prompt", wait_screen("Read which scroll", 80))
    send_key(0x41) -- 'A'
    assert_line("map_scroll_msg", wait_screen("map grow clearer", 150))
    manager.machine:exit()
end
"""
    elif scenario == "wizard_flow":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    assert_line("wizard_open", wizard_menu_open())
    send_key(0x58) -- 'X' (gain experience/level)
    for _ = 1, 150 do
        emu.wait(0.1)
        if screen_has("-more-") then send_key(0x20) end
        if prog:read_u8(PLAYER_LVL_ADDR) >= 2 then break end
    end
    assert_line("gain_level_lv2", screen_has("LV:2") or prog:read_u8(PLAYER_LVL_ADDR) >= 2)
    manager.machine:exit()
end
"""
    elif scenario == "balrog_victory":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    local dl1 = descend_to_dl1()
    assert_line("descended_dl1", dl1)
    local mt = MONSTER_TABLE_ADDR
    local base = mt
    for i = 0, 31 do
        local b = mt + i * 12
        if prog:read_u8(b + 2) ~= 0xFF then base = b break end
    end
    local px = prog:read_u8(PLAYER_X_ADDR)
    local py = prog:read_u8(PLAYER_Y_ADDR)
    local mx, my = px + 1, py
    local dirs = {
        {1, 0, 0x4C},  -- 'L' east
        {-1, 0, 0x48}, -- 'H' west
        {0, 1, 0x4A},  -- 'J' south
        {0, -1, 0x4B}, -- 'K' north
    }
    local atk_key = 0x4C
    for _, d in ipairs(dirs) do
        local cx, cy, k = px + d[1], py + d[2], d[3]
        local mbyte = prog:read_u8(0xC100 + cy * 80 + cx)
        if (mbyte & 0xF0) == 0 then
            mx, my, atk_key = cx, cy, k
            break
        end
    end
    local ox = prog:read_u8(base + 0)
    local oy = prog:read_u8(base + 1)
    if ox < 80 and oy < 48 then
        local oaddr = 0xC100 + oy * 80 + ox
        prog:write_u8(oaddr, prog:read_u8(oaddr) & 0xFE)
    end
    prog:write_u8(base + 0, mx)
    prog:write_u8(base + 1, py + (my - py))
    prog:write_u8(base + 2, 0)  -- species slot 0, made the Balrog's:
    prog:write_u8(CAT_SLOT_ID_LO_ADDR, BALROG_ID & 0xFF)
    prog:write_u8(CAT_SLOT_ID_HI_ADDR, BALROG_ID >> 8)
    prog:write_u8(base + 3, 1)  -- 1 HP
    prog:write_u8(base + 4, 0)
    prog:write_u8(base + 8, 0xFF) -- Stunned
    prog:write_u8(PLAYER_DATA_ADDR + 40, 127)
    local map_addr = 0xC100 + my * 80 + mx
    prog:write_u8(map_addr, prog:read_u8(map_addr) | 0x01)
    for _ = 1, 16 do
        send_key(atk_key)
        wait_frames(30)
        drain_more(4)
        if (prog:read_u8(GAME_FLAGS_ADDR) & 0x04) == 0x04 then break end
    end
    assert_line("balrog_winner_flag", (prog:read_u8(GAME_FLAGS_ADDR) & 0x04) == 0x04)
    send_key(0xD1) -- Shift+Q (retire after Balrog victory)
    assert_line("retire_veni_vidi", wait_screen("Veni, Vidi, Vici!", 100))
    send_key(0x20) -- SPACE -> triggers Disk Setup before High-Score / Winner screen
    assert_line("retire_disk_setup_open", wait_screen("DISK SETUP", 100))
    send_key(0x32) -- '2) Pick save drive'
    assert_line("retire_pick_drive", wait_screen("Save drive (1-4):", 60))
    send_key(0x32) -- '2' (D2: blank save disk)
    assert_line("retire_save_d2", wait_screen("Save:    D2:", 60))
    send_key(0x33) -- '3) Done'
    assert_line("retire_no_marker", wait_screen("No Save Disk marker found.", 80))
    send_key(0x59) -- 'Y' (initialize D2: and continue to winner screen)
    assert_line("retire_winner_screen", wait_screen("* Total Winner *", 150))
    manager.machine:exit()
end
"""
    elif scenario == "death_flow":
        body = """
function run()
    local ok = start_new_game("A")
    assert_line("chargen_town_ready", ok)
    local dl1 = descend_to_dl1()
    assert_line("descended_dl1", dl1)
    assert_line("wizard_open", wizard_menu_open())
    press_until("DLVL", 0x4C) -- 'L'
    send_key(0x31)
    send_key(0x30)
    send_key(0x0D)
    for _ = 1, 400 do   -- DL10 loads OVL.GEN, OVL.CHS (floor items) and more at ~3 s each
        emu.wait(0.1)
        if prog:read_u8(DLVL_ADDR) == 10 and prog:read_u8(BUSY_ADDR) == 0 and not screen_has("GENERATING") then break end
    end
    drain_more(4)
    assert_line("wizard_open2", wizard_menu_open())
    send_key(0x53) -- 'S' (summon monster)
    for _ = 1, 80 do
        emu.wait(0.1)
        if screen_has("OK") or screen_has("FAIL") then break end
    end
    drain_more(4)
    -- 1 HP + poison guarantees death on the next turn regardless of which
    -- monster DL10's RNG stream summoned (matching apple2/bbcmaster death_flow).
    prog:write_u8(PLAYER_HP_ADDR, 1)
    prog:write_u8(PLAYER_HP_ADDR + 1, 0)
    prog:write_u8(POISON_ADDR, 100)
    local slain = false
    for _ = 1, 200 do
        if screen_has("You have been slain") or screen_has("DISK SETUP") then slain = true break end
        if screen_has("-more-") then send_key(0x20) else send_key(0x35) end
        wait_frames(20)
    end
    assert_line("player_slain", slain)
    if not screen_has("DISK SETUP") then
        send_key(0x20) -- SPACE -> triggers Disk Setup before Death / High-Score screen
    end
    assert_line("death_disk_setup_open", wait_screen("DISK SETUP", 100))
    send_key(0x32) -- '2) Pick save drive'
    assert_line("death_pick_drive", wait_screen("Save drive (1-4):", 60))
    send_key(0x32) -- '2' (D2: blank save disk)
    assert_line("death_save_d2", wait_screen("Save:    D2:", 60))
    send_key(0x33) -- '3) Done'
    assert_line("death_no_marker", wait_screen("No Save Disk marker found.", 80))
    send_key(0x59) -- 'Y' (initialize D2: and continue to death screen)
    assert_line("player_died", wait_screen("* You have died *", 150))
    manager.machine:exit()
end
"""
    elif scenario == "disk_setup":
        body = """
function run()
    local ok = wait_title()
    assert_line("title_ready", ok)
    send_key(0x44) -- 'D' (Disk Setup)
    assert_line("disk_setup_open", wait_screen("DISK SETUP", 80))
    send_key(0x32) -- '2) Pick save drive'
    assert_line("disk_setup_pick_prompt", wait_screen("Save drive (1-4):", 60))
    send_key(0x51) -- 'Q' (cancel drive pick back to Disk Setup menu)
    assert_line("cancel_pick_returned_menu", wait_screen("1) Same as program", 60))
    send_key(0x31) -- '1) Same as program' (D1:)
    assert_line("insert_save_prompt", wait_screen("Insert a separate Save Disk", 60))
    send_key(0x20) -- SPACE with Program Disk still in D1:
    assert_line("prog_disk_rejected", wait_screen("Program disk cannot hold saves.", 80))
    send_key(0x51) -- 'Q' (cancel back to Disk Setup menu)
    assert_line("disk_setup_reopened", wait_screen("DISK SETUP", 60))
    send_key(0x32) -- '2) Pick save drive'
    wait_screen("Save drive (1-4):", 60)
    send_key(0x32) -- '2' (D2:)
    assert_line("save_d2_selected", wait_screen("Save:    D2:", 60))
    send_key(0x33) -- '3) Done'
    assert_line("no_marker_prompt", wait_screen("No Save Disk marker found.", 80))
    assert_line("init_ask_prompt", screen_has("Initialize this disk? (Y/N)"))
    send_key(0x59) -- 'Y'
    assert_line("returned_title", wait_screen("N)ew", 120) and screen_has("L)oad"))
    assert_line("save_dev_9", prog:read_u8(SAVE_DEV_ADDR) == 9)
    assert_line("disk_setup_done_1", prog:read_u8(DISK_SETUP_DONE_ADDR) == 1)
    manager.machine:exit()
end
"""
    else:
        raise ValueError(f"Unknown scenario: {scenario}")

    body = body.replace("LEGAL_SAVE_ADDR", hex(syms.get("legal_zp_save", 0)))
    body = body.replace("LEGAL_CANCEL_START", hex(syms.get("legal_cancel_restore", 0)))
    body = body.replace("LEGAL_CANCEL_END", hex(syms.get("legal_cancel_return", 0)))
    body = body.replace("LEGAL_NOTICE_ADDR", hex(syms.get("legal_notice_filename", 0)))
    body = body.replace("LEGAL_OPENED_ADDR", hex(syms.get("legal_opened", 0)))
    return header + body + "\nco = coroutine.create(run)\ncoroutine.resume(co)\n"


def _run_mame_lua(
    mame_bin: str,
    rompath: str,
    machine: str,
    flop1: Path,
    flop2: Path,
    lua_path: Path,
    label: str,
) -> tuple[bool, int]:
    """Run headless MAME with lua_path and report (ok, pass_count) across ASSERT lines."""
    cmd = [
        mame_bin,
        machine,
        "-rompath",
        rompath,
        "-cfg_directory",
        str(MAME_OUTPUT_DIRS["cfg"]),
        "-nvram_directory",
        str(MAME_OUTPUT_DIRS["nvram"]),
        "-input_directory",
        str(MAME_OUTPUT_DIRS["input"]),
        "-state_directory",
        str(MAME_OUTPUT_DIRS["state"]),
        "-snapshot_directory",
        str(MAME_OUTPUT_DIRS["snapshot"]),
        "-diff_directory",
        str(MAME_OUTPUT_DIRS["diff"]),
        "-comment_directory",
        str(MAME_OUTPUT_DIRS["comment"]),
        "-share_directory",
        str(MAME_OUTPUT_DIRS["share"]),
        "-flop1",
        str(flop1),
        "-flop2",
        str(flop2),
        "-autoboot_script",
        str(lua_path),
        "-video",
        "none",
        "-sound",
        "none",
        "-nothrottle",
        "-seconds_to_run",
        str(EMULATED_SECONDS_LIMIT),
    ]

    env = os.environ.copy()
    env["SDL_VIDEODRIVER"] = "dummy"
    env["SDL_AUDIODRIVER"] = "dummy"

    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
    )
    try:
        stdout, stderr = proc.communicate(timeout=HOST_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.communicate()
        print(f"[{machine}:{label}] FAIL: host timeout ({HOST_TIMEOUT_SECONDS}s)", file=sys.stderr)
        return False, 0

    out = (stdout or "") + (stderr or "")
    passes = 0
    fails = 0
    for line in out.splitlines():
        if line.startswith("ASSERT PASS "):
            passes += 1
        elif line.startswith("ASSERT FAIL "):
            fails += 1
            print(f"[{machine}:{label}] {line}", file=sys.stderr)

    if fails > 0 or passes == 0:
        for line in out.splitlines():
            if line.startswith("DIAG "):
                print(f"[{machine}:{label}] {line}", file=sys.stderr)
        if passes == 0 and out.strip():
            print(out.strip(), file=sys.stderr)
        print(f"[{machine}:{label}] FAIL (passes={passes}, fails={fails})", file=sys.stderr)
        return False, passes
    return True, passes


def run_scenario(
    scenario: str,
    rompath: str,
    disk_path: Path,
    sym_path: Path,
    mame_bin: str = "mame",
    machine: str = "a800xl",
) -> bool:
    syms = parse_symbols(sym_path)
    lua_code = build_lua_script(scenario, syms, machine)

    for output_dir in MAME_OUTPUT_DIRS.values():
        output_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp_atr = Path(tmpdir) / "work.atr"
        shutil.copy2(disk_path, tmp_atr)
        tmp_save_atr = Path(tmpdir) / "save.atr"
        build_blank_atr(tmp_save_atr)
        lua_path = Path(tmpdir) / "scenario.lua"
        lua_code = lua_code.replace("LEGAL_GAME_IMAGE", str(tmp_atr)).replace("LEGAL_SAVE_IMAGE", str(tmp_save_atr))
        lua_path.write_text(lua_code, encoding="utf-8")

        ok, passes = _run_mame_lua(mame_bin, rompath, machine, tmp_atr, tmp_save_atr, lua_path, scenario)
        if not ok:
            return False

        print(f"[{machine}:{scenario}] PASS ({passes} assertions)")
        if scenario == "save_load":
            return _run_atari8_v2_fixture_upgrade(mame_bin, rompath, disk_path, syms, machine)
        return True


def _extract_atr_save0(atr: bytes) -> bytes:
    start_sec = None
    for idx in range(64):
        dir_sec = 361 + (idx // 8)
        ent_off = 16 + (dir_sec - 1) * 128 + (idx % 8) * 16
        flags = atr[ent_off]
        if flags == 0:
            break
        if (flags & 0x80) == 0 and atr[ent_off + 5 : ent_off + 16] == b"SAVE0   SAV":
            start_sec = atr[ent_off + 3] | (atr[ent_off + 4] << 8)
            break
    assert start_sec is not None, "SAVE0   SAV not found in save ATR"
    out = bytearray()
    sec = start_sec
    seen: set[int] = set()
    while sec != 0:
        assert sec not in seen, f"sector cycle at {sec}"
        seen.add(sec)
        sec_off = 16 + (sec - 1) * 128
        cnt = atr[sec_off + 0x7D]
        nxt = ((atr[sec_off + 0x7E] & 3) << 8) | atr[sec_off + 0x7F]
        out.extend(atr[sec_off : sec_off + cnt])
        sec = nxt
    return bytes(out)


def _run_atari8_v2_fixture_upgrade(
    mame_bin: str,
    rompath: str,
    disk_path: Path,
    syms: dict[str, int],
    machine: str,
) -> bool:
    _, v2_bytes = check_save_schema.read_v2_fixture("atari8", ROOT)
    _, inv_check_lua = check_save_schema.v2_fixture_lua_check_block(
        "atari8", inv_fn="inv_field", label="v2_fixture_invariants", repo_root=ROOT
    )

    base_lua = build_lua_script("boot_title", syms, machine)
    base_lua = base_lua[: base_lua.index("\nfunction run()")]
    lua_code = base_lua + f"""
local dirty_sectors = {{}}
_G.harness_sio_writeback_tap = prog:install_read_tap(0x0303, 0x0303, "harness_sio_writeback",
    function(offset, data, mask)
        local pc = cpu.state["PC"].value
        if pc < EXIT_SIO_ADDR or pc >= EXIT_SIO_ADDR + 0x50 then return end
        if data ~= 0x01 then return end
        local dcomnd = prog:read_u8(0x0302)
        if dcomnd ~= 0x50 and dcomnd ~= 0x57 then return end
        if prog:read_u8(0x0300) ~= 0x31 or prog:read_u8(0x0301) ~= 2 then return end
        local sec = prog:read_u8(0x030A) + prog:read_u8(0x030B) * 256
        if sec >= 1 and sec <= 1040 then
            local bytes = {{}}
            for i = 0, 127 do
                bytes[i + 1] = string.char(prog:read_u8(SIO_SECTOR_BUF_ADDR + i))
            end
            dirty_sectors[sec] = table.concat(bytes)
        end
    end)

local function flush_save_atr()
    local count = 0
    local f = assert(io.open("LEGAL_SAVE_IMAGE", "r+b"))
    for sec, payload in pairs(dirty_sectors) do
        f:seek("set", 16 + (sec - 1) * 128)
        f:write(payload)
        count = count + 1
    end
    f:flush()
    f:close()
    return count
end

function run()
    assert_line("v2_fixture_title", wait_title())
    send_key(0x4C) -- 'L'
    assert_line("v2_fixture_disk_setup", wait_screen("DISK SETUP", 80))
    send_key(0x33) -- 3) Done (default Save: D2:, already has MORIA8.ID)
    assert_line("v2_fixture_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31) -- Slot 1
    for _ = 1, 300 do
        wait_frames(15)
        if prog:read_u8(PLAYER_X_ADDR) > 0 and screen_has("Welcome back") then break end
    end
    assert_line("v2_fixture_loaded", prog:read_u8(PLAYER_X_ADDR) > 0 and in_town())
{inv_check_lua}

    send_key(0xD3) -- SHIFT+S
    assert_line("v2_fixture_resave_slots", wait_screen("Select Slot 1-4", 80))
    send_key(0x31)
    local overwrite_sent = false
    for _ = 1, 300 do
        wait_frames(15)
        if not overwrite_sent and screen_has("Overwrite?") then
            overwrite_sent = true
            send_key(0x59)
        end
        if screen_has("-more-") then send_key(0x20) end
        if screen_has("N)ew") and screen_has("L)oad") then break end
    end
    assert_line("v2_fixture_resaved_title", screen_has("N)ew") and screen_has("L)oad"))
    assert_line("v2_fixture_flushed", flush_save_atr() >= 55)
    manager.machine:exit()
end
co = coroutine.create(run)
coroutine.resume(co)
"""

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp_atr = Path(tmpdir) / "work.atr"
        shutil.copy2(disk_path, tmp_atr)
        tmp_save_atr = Path(tmpdir) / "save.atr"
        builder = AtrBuilder()
        builder.add_file("MORIA8.ID", b"M8SAVE")
        builder.add_preallocated_empty_slot("HISCORE.DAT", 2)
        builder.add_file("SAVE0.SAV", v2_bytes, contiguous=True)
        for slot in range(1, 4):
            builder.add_preallocated_empty_slot(f"SAVE{slot}.SAV", 68)
        tmp_save_atr.write_bytes(builder.to_bytes())

        lua_path = Path(tmpdir) / "v2_fixture.lua"
        lua_path.write_text(lua_code.replace("LEGAL_SAVE_IMAGE", str(tmp_save_atr)), encoding="utf-8")
        ok, passes = _run_mame_lua(mame_bin, rompath, machine, tmp_atr, tmp_save_atr, lua_path, "save_load_v2_fixture")
        if not ok:
            return False

        upgraded_bytes = _extract_atr_save0(tmp_save_atr.read_bytes())
        v3_path = Path(tmpdir) / "upgraded_v3.bin"
        v3_path.write_bytes(upgraded_bytes)
        schema = json.loads((ROOT / "data" / "save_schema.json").read_text(encoding="utf-8"))
        v3_errs = check_save_schema.verify_upgraded_v3_save("atari8", v3_path, schema, ROOT)
        if v3_errs:
            print(f"[{machine}:save_load_v2_fixture] FAIL V3 upgrade: {v3_errs}", file=sys.stderr)
            return False
        print(f"[{machine}:save_load_v2_fixture] PASS ({passes} assertions + V3 upgrade verified)")
        return True


def selftest() -> int:
    assert HOST_TIMEOUT_SECONDS <= 30, "AGENTS.md Rule 8 requires timeout <= 30s"
    assert len(A800XL_SCENARIOS) == 17, f"Expected 17 a800xl scenarios, got {len(A800XL_SCENARIOS)}"
    assert len(A130XE_SCENARIOS) == 5, f"Expected 5 a130xe scenarios, got {len(A130XE_SCENARIOS)}"
    syms = parse_symbols(SYM_PATH)
    if syms:
        assert syms.get("zp_player_x") == 0x002B, f"zp_player_x != $002B: {syms.get('zp_player_x')}"
        assert syms.get("zp_player_y") == 0x002C, f"zp_player_y != $002C: {syms.get('zp_player_y')}"
        assert syms.get("zp_player_dlvl") == 0x0034, f"zp_player_dlvl != $0034: {syms.get('zp_player_dlvl')}"
    for sc in A800XL_SCENARIOS:
        lua_xl = build_lua_script(sc, syms, "a800xl")
        assert "assert_line(" in lua_xl and "coroutine.resume" in lua_xl
        assert "PLAYER_X_ADDR = 0x002B" in lua_xl
        assert "DLVL_ADDR = 0x0034" in lua_xl
    for sc in A130XE_SCENARIOS:
        lua_xe = build_lua_script(sc, syms, "a130xe")
        assert "assert_line(" in lua_xe and "coroutine.resume" in lua_xe
    print("Atari 8-bit harness_smoke.py self-test: PASS")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", nargs="?", default="boot_title", choices=SCENARIOS)
    parser.add_argument("--rompath", default=os.environ.get("ATARI8ROMS", ""))
    parser.add_argument("--disk", type=Path, default=ATR_IMAGE)
    parser.add_argument("--sym", type=Path, default=SYM_PATH)
    parser.add_argument("--mame", default="mame")
    parser.add_argument("--machine", default="a800xl", choices=("a800xl", "a130xe"))
    parser.add_argument("--fast-smoke", "--fast", dest="fast_smoke", action="store_true")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--selftest", action="store_true")
    args = parser.parse_args()

    if args.selftest:
        return selftest()

    if not args.rompath:
        print(
            "error: ATARI8ROMS env var or --rompath required",
            file=sys.stderr,
        )
        return 1

    if not args.disk.is_file():
        print(
            f"error: disk image missing: {args.disk} (run make diskatari8)",
            file=sys.stderr,
        )
        return 1

    if args.fast_smoke:
        for sc in FAST_SMOKE_SCENARIOS:
            if not run_scenario(sc, args.rompath, args.disk, args.sym, args.mame, "a800xl"):
                return 1
        return 0

    if args.all:
        for sc in A800XL_SCENARIOS:
            if not run_scenario(sc, args.rompath, args.disk, args.sym, args.mame, "a800xl"):
                return 1
        for sc in A130XE_SCENARIOS:
            if not run_scenario(sc, args.rompath, args.disk, args.sym, args.mame, "a130xe"):
                return 1
        return 0

    machine = "a130xe" if args.scenario in A130XE_SCENARIOS else args.machine
    ok = run_scenario(
        args.scenario, args.rompath, args.disk, args.sym, args.mame, machine
    )
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
