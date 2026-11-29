#!/usr/bin/env python3
"""Apple IIe MAME smoke harness for moria8 (docs/APPLE2_PORT.md, Test Harness).

Drives headless MAME (apple2ee) against build/moria8-apple2.po: generates a
per-scenario Lua script that polls RAM sentinels and prints ASSERT lines,
runs MAME, and parses the results. RAM-contract asserts only, never pixels.

Requires:
  A2ROMS  env var or --rompath: directory containing apple2ee.zip
  build/moria8-apple2.po (make diskapple2)

Scenarios:
  boot_title   ProDOS boot -> title screen: menu string bytes in both text
               halves at row 18, sysinfo row content, aux title-art presence.
  disk_setup_two_drive / disk_setup_swap: guided Disk Setup over a blank
               SAVE1 volume (created per run via AppleCommander); swap drives
               the single floppy through Lua image loads.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import build_catalog  # noqa: E402
import catalog_lore  # noqa: E402  (the generated monster catalog's data)
import check_save_schema  # noqa: E402
import item_ids  # noqa: E402


LUA_ITEM_CONSTS = item_ids.lua_item_consts(
    "CLOAK",
    "DAGGER",
    "MACE",
    "RING_OF_PROTECTION",
    "WAND_OF_LIGHTNING",
    "WAND_OF_STINKING_CLOUD",
    "HOLY_BOOK_OF_PRAYERS_BEGINNERS_HANDBOOK",
    "SPELLBOOK_MAGICK_I",
    "HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS",
    "POTION_OF_GAIN_DEXTERITY",
    "POTION_OF_CHARISMA",
    "POTION_OF_RESTORE_INTELLIGENCE",
    "POTION_OF_CURE_CRITICAL_WOUNDS",
    "POTION_OF_NEUTRALIZE_POISON",
    "SCROLL_OF_MAGIC_MAPPING",
    "SCROLL_OF_OBJECT_DETECTION",
    "SCROLL_OF_RECHARGING",
    "SCROLL_OF_RUNE_OF_PROTECTION",
    "RING_OF_RESIST_FIRE",
    "RING_OF_RESIST_COLD",
    "AMULET_OF_THE_MAGI",
    "GOLDEN_CROWN",
    "WAND_OF_FIRE_BOLTS",
    "WAND_OF_DRAIN_LIFE",
)
PO_IMAGE = ROOT / "build" / "moria8-apple2.po"
MAME_OUTPUT_ROOT = ROOT / "build" / "apple2" / "mame"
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

# Row 18 text-page base: $400 + (18&7)*$80 + (18>>3)*$28 = $550.
# The menu is centred on the 80 columns (main.s title_draw_menu).
# Even columns live in the aux half, odd columns in the main half; each half
# row holds 40 bytes, so column c maps to half-row offset c>>1.
ROW18_BASE = 0x550

# Expected Apple display codes for the complete title menu.
MENU_EXPECTED = [
    0xCE, 0xA9, 0xE5, 0xF7, 0xA0, 0xA0, 0xCC, 0xA9, 0xEF, 0xE1, 0xE4, 0xA0,
    0xA0, 0xC4, 0xA9, 0xE9, 0xF3, 0xEB, 0xA0, 0xD3, 0xE5, 0xF4, 0xF5, 0xF0,
    0xA0, 0xA0, 0xC1, 0xA9, 0xE2, 0xEF, 0xF5, 0xF4,
]
MENU_START_COL = (80 - len(MENU_EXPECTED)) // 2
# The menu's first ')' in an odd (main-half) column: the boot-title wait
# polls it, the half-row offset col>>1.
MENU_PAREN_OFF = next((MENU_START_COL + i) >> 1 for i, b in enumerate(MENU_EXPECTED)
                      if b == 0xA9 and (MENU_START_COL + i) % 2 == 1)

LUA_BOOT_TITLE = r"""
function run()
    local prog = manager.machine.devices[":maincpu"].spaces["program"]
    -- Poll for the menu to appear (the port may go through several
    -- crash-reboot cycles before the title flow completes).
    local ready = false
    local bootprog = 0
    for i = 1, WAIT_TENTHS do
        emu.wait(0.1)
        -- Boot progress line (boot.s): "MORIA8" at row 11 offset 4, count
        -- digit at offset 21. Track the highest digit seen.
        if prog:read_u8(0x05A8 + 4) == 0xCD and prog:read_u8(0x05A8 + 5) == 0xCF then
            local d = prog:read_u8(0x05A8 + 21)
            if d > bootprog then bootprog = d end
        end
        if prog:read_u8(ROW18_BASE + MENU_PAREN_OFF) == 0xA9 then
            ready = true
            break
        end
    end
    print(string.format("DUMP BOOTPROG %d", bootprog))
    if not ready then print("DUMP TIMEOUT") end
    local s = "DUMP MAIN "
    for a = ROW18_BASE, ROW18_BASE + 39 do
        s = s .. string.format("%02X", prog:read_u8(a))
    end
    print(s)
    local ram = emu.item(manager.machine.devices[":aux:ext80"].items["0/m_ram"])
    s = "DUMP AUX "
    for a = ROW18_BASE, ROW18_BASE + 39 do
        s = s .. string.format("%02X", ram:read(a))
    end
    print(s)
    s = "DUMP AUXR0 "
    for a = 0x0400, 0x0427 do
        s = s .. string.format("%02X", ram:read(a))
    end
    print(s)
    local nonzero = 0
    for a = 0x0800, 0x0bff do
        if ram:read(a) ~= 0 then nonzero = nonzero + 1 end
    end
    print("DUMP MAP " .. nonzero)
    s = "DUMP MAINR0 "
    for a = 0x0400, 0x0427 do
        s = s .. string.format("%02X", prog:read_u8(a))
    end
    print(s)
    s = "DUMP MAINR23 "
    local base23 = 0x400 + (23 % 8) * 0x80 + math.floor(23 / 8) * 0x28
    for a = base23, base23 + 39 do
        s = s .. string.format("%02X", prog:read_u8(a))
    end
    print(s)
end

co = coroutine.create(run)
coroutine.resume(co)
"""

LUA_HELPERS = LUA_ITEM_CONSTS + r"""
local prog = manager.machine.devices[":maincpu"].spaces["program"]
local aux = emu.item(manager.machine.devices[":aux:ext80"].items["0/m_ram"])
local keymap = {}
for tag, port in pairs(manager.machine.ioport.ports) do
    for name, field in pairs(port.fields) do keymap[name] = field end
end

local function findkey(ch)
    if ch == string.char(27) then return keymap["Esc"] end
    if ch == "\r" then return keymap["Return"] end
    if ch == " " then return keymap["Space"] end
    if ch == "?" then return keymap["/  ?"] end
    if ch == "/" then return keymap["/  ?"] end
    if ch == "." then return keymap[".  >"] end
    if ch == "," then return keymap[",  <"] end
    if string.match(ch, "%d") then
        for name, field in pairs(keymap) do
            if string.sub(name, 1, 1) == ch then return field end
        end
    end
    return keymap[string.lower(ch) .. "  " .. string.upper(ch)]
end
local function press(ch)
    local f = findkey(ch)
    if not f then print("NOKEY " .. string.format("%q", ch)) return end
    f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.12)
end
local function press_int(n)
    local s = tostring(n)
    for i = 1, #s do press(string.sub(s, i, i)) end
    press("\r")
end
-- Longer hold/release for prompts reached right after disk activity: under
-- -nothrottle a 0.03 s hold can vanish inside a single emulated frame while
-- the drive spins, dropping the keypress entirely.
local function press_slow(ch)
    local f = findkey(ch)
    if not f then print("NOKEY " .. string.format("%q", ch)) return end
    f:set_value(1) emu.wait(0.2) f:set_value(0) emu.wait(0.2)
end
local function shift(ch)
    local s = keymap["Left Shift"]
    local f = findkey(ch)
    if not f then print("NOKEY " .. string.format("%q", ch)) return end
    s:set_value(1) emu.wait(0.02)
    f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
    s:set_value(0) emu.wait(0.12)
end
local function ctrl(ch)
    local c = keymap["Control"]
    local f = findkey(ch)
    if not f then print("NOKEY " .. string.format("%q", ch)) return end
    c:set_value(1) emu.wait(0.02)
    f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
    c:set_value(0) emu.wait(0.12)
end

local function rowbase(r) return 0x400 + (r % 8) * 0x80 + math.floor(r / 8) * 0x28 end
local function cell(r, c)
    local base = rowbase(r)
    if c % 2 == 0 then return aux:read(base + math.floor(c / 2)) end
    return prog:read_u8(base + math.floor(c / 2))
end
local function asc(b)
    if b >= 0x80 then b = b - 0x80 end
    if b < 0x20 or b >= 0x7f then return "." end
    return string.char(b)
end
local function rowtext(r)
    local line = ""
    for c = 0, 79 do line = line .. asc(cell(r, c)) end
    return line
end
local function screen_has(txt)
    for r = 0, 23 do
        if string.find(rowtext(r), txt, 1, true) then return true end
    end
    return false
end
local function dump(tag)
    print("SCREEN " .. tag)
    for r = 0, 23 do print(string.format("ROW %02d %s", r, rowtext(r))) end
end
local function press_until(txt, ch, tries)
    for i = 1, (tries or 12) do
        press(ch)
        emu.wait(0.4)
        if screen_has(txt) then return true end
    end
    print("RETRY EXHAUSTED for: " .. txt)
    return false
end
local function wait_screen(txt, tries)
    for i = 1, (tries or 40) do
        emu.wait(0.5)
        if screen_has(txt) then return true end
    end
    return false
end
local function in_town()
    -- Town buildings give ~10 columns walled at both rows 2 and 3, while a
    -- dungeon room corner yields at most 2; require a clear majority so a
    -- room corner at the viewport top cannot false-positive as town.
    local n = 0
    for c = 0, 79 do
        if cell(2, c) == 0xA3 and cell(3, c) == 0xA3 then n = n + 1 end
    end
    return n >= 5
end
local function assert_line(name, ok, detail)
    if ok then
        print("ASSERT " .. name .. " PASS")
    else
        print("ASSERT " .. name .. " FAIL " .. (detail or ""))
    end
end

-- Enable wizard mode and open the wizard menu. The message system interposes
-- "-more-" prompts that swallow answers, so clear them between steps.
local function wizard_menu_open(tries)
    -- Patient version: after answering the WIZARD? prompt, wait for the menu
    -- to render before pressing ctrl+W again; a re-press while the menu is
    -- mid-render oscillates the prompt and starves the open.
    for i = 1, (tries or 12) do
        if screen_has("Q to cancel") then return true end
        if screen_has("-more-") then press(" ") emu.wait(0.6) end
        if screen_has("WIZARD?") then
            press("Y")
            for j = 1, 16 do
                emu.wait(0.25)
                if screen_has("Q to cancel") then return true end
            end
        else
            ctrl("W")
            emu.wait(1.2)
        end
    end
    return false
end

-- Level jumps and summons can overlap a running generation; fixed waits race
-- it. Give the busy screen a beat to appear, then wait for it to clear.
local function wait_generation(tries)
    emu.wait(1)
    for i = 1, (tries or 60) do
        if not screen_has("GENERATING") then return true end
        emu.wait(0.5)
    end
    return false
end
"""

LUA_CHARGEN = r"""
-- Title -> chargen -> town. CLASS_KEY substituted by the caller.
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
press_until("Choose your race", "N")
press_until("Roll Statistics", "A")
press_until("Choose your class", "\r")
press_until("Enter your name", "CLASS_KEY")
press("T") press("E") press("S") press("T")
press_until("Choose your sex", "\r")
for i = 1, 60 do
    press("A")
    emu.wait(0.3)
    press(" ")
    if in_town() then break end
end
assert_line("town_reached", in_town())
emu.wait(2)
"""

LUA_SCROLL_DELTA_BODY = r"""
-- Scroll-delta render path (dungeon_scroll_a2.s): after a 1-tile viewport
-- scroll, every cell outside the local redraw footprint must equal the
-- pre-scroll cell one column to its right (screen shifted left).
-- RNG is pinned post-chargen (zp_rng_0-3): new-game re-seeds from
-- input-loop timing counters, so the dungeon otherwise varies with
-- emulator speed and any rendering-performance change, and the strict
-- delta asserts are dungeon-sensitive. Level generation on is
-- deterministic.
prog:write_u8(0x1a, 0xDE) prog:write_u8(0x1b, 0xAD)
prog:write_u8(0x1c, 0xBE) prog:write_u8(0x1d, 0xEF)
local descended = false
for i = 1, 10 do
    press("l")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if screen_has("DL:1") then descended = true break end
end
assert_line("descended", descended, "status does not show DL:1")
local function wizard_menu_open(tries)
    -- Patient version: after answering the WIZARD? prompt, wait for the menu
    -- to render before pressing ctrl+W again; a re-press while the menu is
    -- mid-render oscillates the prompt and starves the open.
    for i = 1, (tries or 12) do
        if screen_has("Q to cancel") then return true end
        if screen_has("-more-") then press(" ") emu.wait(0.6) end
        if screen_has("WIZARD?") then
            press("Y")
            for j = 1, 16 do
                emu.wait(0.25)
                if screen_has("Q to cancel") then return true end
            end
        else
            ctrl("W")
            emu.wait(1.2)
        end
    end
    return false
end
-- Wizard teleport can strand the player in a sealed pocket or a corridor
-- trap where the fixed walk pattern never gains east ground; retry the
-- teleport until the landing allows at least 3 east steps out of 4.
local function east_mobile()
    local ok = 0
    for i = 1, 4 do
        local px = prog:read_u8(0x2b)
        press("l")
        emu.wait(0.7)
        if prog:read_u8(0x2b) > px then ok = ok + 1 end
        if screen_has("-more-") then press(" ") end
    end
    return ok >= 3
end
-- A static scene: a creature that moves between the before and after views
-- reads as a mismatched cell, and which creatures DL1 holds follows the
-- boot-timing RNG (a 5-byte resident shift failed this, 2026-11-07). The
-- teleports below redraw the view (the X16's scroll test clears them too).
for i = 0, 31 do prog:write_u8(MONSTER_TABLE_ADDR + i * 12 + 2, 0xFF) end
prog:write_u8(MON_COUNT_ADDR, 0)
for t = 1, 10 do
    -- Pinned RNG makes every teleport land identically; re-seed per attempt
    -- so retries actually sample different destinations while the dungeon
    -- itself (already generated) stays fixed for the delta asserts.
    prog:write_u8(0x1a, 0xDE) prog:write_u8(0x1b, 0xAD + t)
    prog:write_u8(0x1c, 0xBE + t * 16) prog:write_u8(0x1d, 0xEF)
    wizard_menu_open()
    press("T")
    emu.wait(3)
    press("Q")
    emu.wait(2)
    if east_mobile() then break end
end
local function view_row(r) return string.sub(rowtext(r), 2, 79) end
local before = {}
local vx0 = prog:read_u8(0x60)
-- Greedy east-seek walk: accept the first of E/NE/SE/N/S that moves (no
-- west component, so east ground is never given up). A fixed direction
-- pattern can oscillate forever in a nook; the seek scrolls any open path.
local scrolled = false
local presses = 0
while presses < 250 and not scrolled do
    local p0 = prog:read_u8(0x2b) * 256 + prog:read_u8(0x2c)
    local advanced = false
    for _, d in ipairs({"l","u","n","k","j"}) do
        for r = 2, 19 do before[r] = view_row(r) end
        press(d)
        emu.wait(0.7)
        presses = presses + 1
        if screen_has("-more-") then press(" ") emu.wait(0.3) end
        if prog:read_u8(0x60) ~= vx0 then scrolled = true break end
        if prog:read_u8(0x2b) * 256 + prog:read_u8(0x2c) ~= p0 then
            advanced = true
            break
        end
    end
    if not advanced and not scrolled then break end
end
assert_line("scrolled", scrolled, "no horizontal scroll after east-seek walk")
local pvx = prog:read_u8(0x2b) - prog:read_u8(0x60)
local limit = math.max(1, pvx - 7)
local bad, checked = 0, 0
for r = 2, 19 do
    local a = view_row(r)
    for c = 1, limit do
        checked = checked + 1
        if string.sub(a, c, c) ~= string.sub(before[r], c+1, c+1) then
            bad = bad + 1
        end
    end
end
assert_line("delta_shift", bad == 0,
            bad .. " shifted cells mismatch of " .. checked)

-- V-scroll regression: a row copy that exceeds the 40-byte half-row
-- overflows into neighbouring (message/status) rows. After a vertical
-- scroll, no status text may leak outside the status rows.
local vy0 = prog:read_u8(0x61)
local vscrolled = false
local vdirs = {"k","j","k","k","j","k"}
for i = 1, 60 do
    press(vdirs[(i % #vdirs) + 1])
    emu.wait(0.7)
    if prog:read_u8(0x61) ~= vy0 then vscrolled = true break end
    if screen_has("-more-") then press(" ") end
end
local vleak = false
if vscrolled then
    for r = 0, 20 do
        local t = rowtext(r)
        if string.find(t, "MP:", 1, true) or string.find(t, "AU:", 1, true) then
            vleak = true
        end
    end
end
assert_line("v_no_status_leak", not vleak,
            "status text leaked outside status rows after vertical scroll")
print("SCENARIO DONE")
"""

LUA_PRIEST_PRAY_BODY = r"""
-- Precondition: the priest carries the Beginners Handbook.
press("I")
emu.wait(2)
assert_line("book_present", screen_has("Beginners Handbook"),
            "Beginners Handbook missing from starting inventory")
dump("inventory")
press(" ")
emu.wait(1)

-- Regression: 'p' must offer the prayer-book prompt, not
-- "You have nothing there."
press("P")
emu.wait(3)
assert_line("pray_prompt", screen_has("Prayer book"),
            "'p' did not show the prayer-book prompt")
assert_line("no_nothing_there", not screen_has("You have nothing there."),
            "'p' printed \"You have nothing there.\" despite the book")

-- Full activation: select the only book ('a'), open the list with '?',
-- verify names/mana/level render (aux/overlay-safe), then pick prayer 'a'.
press("A")
emu.wait(3)
assert_line("pray_list", screen_has("Pray which?"),
            "book selection did not reach the prayer list")
shift("/")
emu.wait(3)
assert_line("list_title", screen_has("Prayer Book"),
            "'?' list overlay did not render")
assert_line("list_names", screen_has("Detect Evil") and screen_has("Bless"),
            "'?' list shows garbled prayer names/mana/level")
press("A")
emu.wait(3)
assert_line("pray_executed",
            not screen_has("Prayer Book") and not screen_has("Pray which?"),
            "prayer selection did not consume the turn")
dump("after_p")
print("SCENARIO DONE")
"""

LUA_MAP_AREA_BODY = r"""
-- Relocated-engine proof: Sense Surroundings (priest 22, Chants and
-- Blessings) must cast through tramp_eff_map_area (resident) ->
-- OVL_DEATH swap -> eff_map_area -> OVL.SPELL restore.
-- Poke the priest into a castable state (level 33 beats the 45% fail
-- chance; mana 50 covers the 11 cost; learnt mask bit 22; the book).
local pd = PLAYER_DATA_ADDR
prog:write_u8(pd + 19, 33)              -- PL_LEVEL
prog:write_u8(0x33, 33)                 -- zp_player_lvl mirror
prog:write_u8(pd + 37, 50)              -- PL_MANA (save copy)
prog:write_u8(0x31, 50)                 -- zp_player_mp (live mana)
prog:write_u8(pd + 63, prog:read_u8(pd + 63) | 0x40)  -- learnt bit 22
local gave_book = false
local inv_stride = INV_QTY_ADDR - INV_ITEM_ID_ADDR
for i = 0, 30 do
    if prog:read_u8(INV_ITEM_ID_ADDR + i) == 0xff then
        prog:write_u8(INV_ITEM_ID_ADDR + i, ITEM_SLOT_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
        prog:write_u8(INV_QTY_ADDR + i, 1)
        prog:write_u8(INV_ITEM_ID_ADDR + 7 * inv_stride + i, ITEM_PAGE_HOLY_BOOK_OF_PRAYERS_CHANTS_AND_BLESSINGS)
        gave_book = true
        break
    end
end
assert_line("book_granted", gave_book, "no empty inventory slot for the book")

press("P")
emu.wait(3)
assert_line("pray_prompt", screen_has("Prayer book"),
            "'p' did not show the prayer-book prompt")
press("B")
emu.wait(3)
assert_line("pray_list", screen_has("Pray which?"),
            "book selection did not reach the prayer list")
shift("/")
emu.wait(3)
assert_line("list_names", screen_has("Sense Surroundings"),
            "'?' list missing Sense Surroundings")
press("A")
emu.wait(4)
if screen_has("-more-") then press(" ") emu.wait(1) end
assert_line("map_executed",
            not screen_has("Prayer Book") and not screen_has("Pray which?"),
            "prayer selection did not consume the turn")
-- Real-cast proof: pm_consume_mana wrote 50-11=39 to both mana mirrors
-- (the insufficient-mana faint path would have zeroed them; no cast would
-- leave 50). Regen may tick a point or two back by read time.
local mp_after = prog:read_u8(0x31)
local pl_after = prog:read_u8(pd + 37)
assert_line("map_mana_spent",
            mp_after >= 39 and mp_after <= 41 and pl_after >= 39 and pl_after <= 41,
            "mana mirrors not at 50-11 (+-regen): zp=" .. mp_after ..
            " save=" .. pl_after .. " (0 = faint path, 50 = no cast)")
assert_line("map_return", in_town(), "did not return to the town view")
dump("after_map_area")
print("SCENARIO DONE")
"""

LUA_LEGAL_INPUT_HELPER = r"""
local legal_key_polled = false
local legal_cpu = manager.machine.devices[":maincpu"]
_G.harness_legal_poll_tap = prog:install_read_tap(0xc000, 0xc000, "harness_legal_poll",
    function(offset, data, mask)
        if (data & 0x80) ~= 0 then return end
        local pc = legal_cpu.state["PC"].value
        if pc >= LEGAL_KEY_WAIT_START and pc < LEGAL_KEY_WAIT_END then
            legal_key_polled = true
        end
    end)
local function legal_wait_input()
    legal_key_polled = false
    for i = 1, 100 do
        if legal_key_polled then return end
        emu.wait(0.1)
    end
    assert_line("legal_input_ready", false, "viewer did not reach input_get_key")
end
local function legal_press(ch)
    legal_wait_input()
    press(ch)
end
"""

LUA_HELP_BODY = r"""
-- Help overlay: '?' from the command loop must render the command reference
-- and return to the town view on 'q'.
legal_wait_input()
shift("/")
for i = 1, 100 do
    if screen_has("Command Reference") and screen_has("L:License")
       and screen_has("SHIFT+F Fire") and screen_has("X Look")
       and screen_has("Z Use Staff") then break end
    emu.wait(0.1)
end
assert_line("help_open", screen_has("Command Reference"),
            "'?' did not open the help overlay")
assert_line("help_license_hint", screen_has("L:License"), "Help shortcut is not visible")
assert_line("help_fire_look_keys",
            screen_has("SHIFT+F Fire") and screen_has("X Look") and screen_has("Z Use Staff"),
            "Help Page 1 keybinds missing SHIFT+F Fire / X Look / Z Use Staff")
legal_press(" ")
for i = 1, 100 do
    if screen_has("L License / Source") then break end
    emu.wait(0.1)
end
assert_line("help_license_entry", screen_has("L License / Source"), "Help does not list the reader")
assert_line("legal_help_mount_save", game_drive:load("SAVE_IMAGE") == nil, "save disk did not mount")
legal_press("L")
for i = 1, 100 do
    if screen_has("Insert program disk") then break end
    emu.wait(0.1)
end
assert_line("legal_help_load_prompt", screen_has("Insert program disk"), "missing overlay did not prompt")
local saved = {}
for i = 0, 141 do saved[i] = prog:read_u8(LEGAL_SAVE_ADDR + i) end
legal_press(" ")
for i = 1, 100 do
    if screen_has("Insert program disk") then break end
    emu.wait(0.1)
end
local stable = true
for i = 0, 141 do
    if i ~= 0x17 and saved[i] ~= prog:read_u8(LEGAL_SAVE_ADDR + i) then stable = false end
end
assert_line("legal_retry_snapshot", stable, "retry replaced the caller snapshot")
local checked, restored = false, true
local cancel_tap = prog:install_write_tap(2, 2, "legal_cancel_zp",
    function(offset, data, mask)
        local pc = legal_cpu.state["PC"].value
        if checked or pc < LEGAL_CANCEL_START or pc >= LEGAL_CANCEL_END then return end
        checked = true
        for i = 0, 141 do
            if i ~= 0x17 and (i < 0x6a or i > 0x6c) then
                local actual = (i == 0) and data or prog:read_u8(2 + i)
                if actual ~= saved[i] then restored = false end
            end
        end
    end)
legal_press(string.char(27))
for i = 1, 100 do
    if in_town() then break end
    emu.wait(0.1)
end
cancel_tap:remove()
assert_line("legal_help_cancel_gameplay", in_town(), "cancel tried to reload Help")
assert_line("legal_cancel_zp", checked and restored, "cancel did not restore caller ZP")
assert_line("legal_help_restore_program", game_drive:load("GAME_IMAGE") == nil, "program disk did not mount")
legal_wait_input()
shift("/")
for i = 1, 100 do
    if screen_has("Command Reference") and screen_has("L:License") then break end
    emu.wait(0.1)
end
assert_line("help_reopened", screen_has("Command Reference"), "Help did not reopen")
legal_press("L")
for i = 1, 100 do
    if screen_has("License & Source") then break end
    emu.wait(0.1)
end
assert_line("legal_menu", screen_has("License & Source"), "Help L did not open legal viewer")
local notice_first = prog:read_u8(LEGAL_NOTICE_ADDR)
prog:write_u8(LEGAL_NOTICE_ADDR, 0x58)
legal_press("1")
for i = 1, 100 do
    if screen_has("Document read failed") then break end
    emu.wait(0.1)
end
assert_line("legal_missing", screen_has("Document read failed"), "missing file did not return an error")
legal_press(" ")
for i = 1, 100 do
    if screen_has("1 License") then break end
    emu.wait(0.1)
end
assert_line("legal_channel_closed", prog:read_u8(LEGAL_OPENED_ADDR) == 0, "failed channel remained open")
prog:write_u8(LEGAL_NOTICE_ADDR, notice_first)
legal_press("1")
for i = 1, 100 do
    if screen_has("MORIA8 LICENSE NOTICE") then break end
    emu.wait(0.1)
end
assert_line("legal_notice", screen_has("MORIA8 LICENSE NOTICE"), "existing LICENSE not shown")
legal_press("R")
for i = 1, 100 do
    if screen_has("MORIA8 LICENSE NOTICE") then break end
    emu.wait(0.1)
end
assert_line("legal_restart", screen_has("MORIA8 LICENSE NOTICE"), "notice did not restart")
legal_press("Q")
legal_press("2")
for i = 1, 100 do
    if screen_has("MORIA8 SOURCE OFFER") then break end
    emu.wait(0.1)
end
assert_line("legal_offer", screen_has("MORIA8 SOURCE OFFER"), "existing source offer not shown")
legal_press("Q")
legal_press("3")
for i = 1, 100 do
    if screen_has("Moria 8 - System Info") then break end
    emu.wait(0.1)
end
assert_line("legal_sysinfo_menu", screen_has("Moria 8 - System Info"), "key 3 did not open System Info")
legal_press("Q")
for i = 1, 100 do
    if screen_has("1 License") then break end
    emu.wait(0.1)
end
assert_line("legal_sysinfo_menu_back", screen_has("1 License"), "System Info did not return to legal menu")
legal_press("Q")
for i = 1, 100 do
    if screen_has("Command Reference") then break end
    emu.wait(0.1)
end
assert_line("legal_help_return", screen_has("Command Reference"), "Help owner was not restored")
legal_press(" ")
for i = 1, 100 do
    if screen_has("L License / Source") then break end
    emu.wait(0.1)
end
legal_press(" ")
for i = 1, 100 do
    if screen_has("Map Terrain") and screen_has("] / [ \\ Helm") and screen_has("a-z/A-Z Monsters") then break end
    emu.wait(0.1)
end
assert_line("help_page3_legend",
            screen_has("Map Terrain") and screen_has("] / [ \\ Helm") and screen_has("a-z/A-Z Monsters"),
            "Help Page 3 legend did not render expected aligned glyphs")
legal_press("Q")
emu.wait(2)
assert_line("help_close", in_town(), "help did not return to the town view")
legal_press("V")
for i = 1, 100 do
    if screen_has("Moria 8 - System Info") and screen_has("Turn 0  Town") and screen_has("RNG:") then break end
    emu.wait(0.1)
end
assert_line("gameplay_sysinfo", screen_has("Moria 8 - System Info") and screen_has("Turn 0  Town") and screen_has("RNG:"), "V did not open gameplay System Info")
legal_press("Q")
emu.wait(2)
assert_line("gameplay_sysinfo_close", in_town(), "System Info did not return to the town view")
dump("after_help")
print("SCENARIO DONE")
"""

LUA_WIZARD_BODY = r"""
-- Wizard mode: enable, open the menu, generate Beginners Handbook, see it carried.
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press_until("ITEM", "G")
press_int(ITEM_HOLY_BOOK_OF_PRAYERS_BEGINNERS_HANDBOOK)
emu.wait(2)
assert_line("wizard_gain", screen_has("OK"), "item generation did not report OK")
press("I")
-- First inventory open cold-loads OVL.HELP from floppy; poll for the
-- rendered content instead of asserting on a fixed timer.
local inv_up = false
for i = 1, 200 do
    emu.wait(0.1)
    if screen_has("Inventory") then inv_up = true break end
end
assert_line("inventory_open", inv_up, "inventory screen did not render")
local book_seen = false
for i = 1, 200 do
    emu.wait(0.1)
    if screen_has("Beginners Handbook") then book_seen = true break end
end
assert_line("gain_in_inventory", book_seen,
            "generated item not in inventory")
press(" ")
emu.wait(1)
-- Regression: gain level loads OVL.SPELL for mana/spell learning while the
-- wizard continuation lives in OVL.MODAL; the trampoline must restore
-- OVL.MODAL or the message line prints overlay bytes.
assert_line("wizard_menu2", wizard_menu_open(), "wizard menu did not reopen")
press("X")
emu.wait(2)
if screen_has("-more-") then press(" ") emu.wait(1) end
assert_line("gain_level_msg", screen_has("Welcome to level"),
            "gain level printed garbage instead of the level-up message")
assert_line("gain_level_lv", screen_has("LV:2"),
            "status line did not advance to LV:2")
dump("after_wizard")
print("SCENARIO DONE")
"""




LUA_WIZARD_SUMMON_TOWN_BODY = r"""
-- Wizard summon in town must draw from the always-resident town roster
-- (types 32-39: the catalog build keeps 32 dungeon rows). Regression: the picker fell back to dungeon index 0 while
-- no tier was loaded, whose zeroed rows render as '@' with a '?' name.
local mt = MONSTER_TABLE_ADDR
local crd = CR_DISPLAY_ADDR
local crnh = CR_NAME_HI_ADDR
local before = {}
for i = 0, 31 do
    if prog:read_u8(mt + i * 12 + 2) ~= 0xff then before[i] = true end
end
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press("S")
emu.wait(3)
if screen_has("-more-") then press(" ") emu.wait(1) end
local px = prog:read_u8(PLAYER_X_ADDR)
local py = prog:read_u8(PLAYER_Y_ADDR)
local found = false
local new_type = 0xff
local adjacent = false
for i = 0, 31 do
    local ty = prog:read_u8(mt + i * 12 + 2)
    if ty ~= 0xff and not before[i] then
        found = true
        new_type = ty
        local mx = prog:read_u8(mt + i * 12)
        local my = prog:read_u8(mt + i * 12 + 1)
        if math.abs(mx - px) <= 1 and math.abs(my - py) <= 1 then
            adjacent = true
        end
    end
end
assert_line("summon_spawned", found, "no new live monster slot after summon")
assert_line("summon_town_roster", new_type >= 32 and new_type <= 39,
            "summoned type " .. new_type .. " outside town roster")
assert_line("summon_glyph", new_type ~= 0xff and prog:read_u8(crd + new_type) ~= 0,
            "summoned creature has zero glyph (renders '@')")
assert_line("summon_name", new_type ~= 0xff and prog:read_u8(crnh + new_type) ~= 0,
            "summoned creature has null name pointer (shows '?')")
assert_line("summon_adjacent", adjacent, "summoned monster not adjacent")
dump("after_summon")
print("SCENARIO DONE")
"""


LUA_BALROG_BODY = r"""
-- Descend to DL:1 first, verified against zp_player_dlvl (the status line
-- can show DL:1 transiently before generation finishes).
local descended = false
for i = 1, 12 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if prog:read_u8(DLVL_ADDR) == 1 then descended = true break end
end
assert_line("descended", descended, "zp_player_dlvl never reached 1")
-- dlvl flips before generation finishes; the dungeon monster spawn happens
-- at the END and rewrites the table. Wait for the busy flag to clear AND the
-- "GENERATING..." screen to disappear: the busy flag can deassert before the
-- final spawn phase, and poking mid-generation gets wiped by the table
-- rewrite.
local settled = false
for i = 1, 120 do
    emu.wait(0.5)
    if prog:read_u8(DLVL_ADDR) == 1 and prog:read_u8(BUSY_ADDR) == 0
       and not screen_has("GENERATING") then
        settled = true break
    end
end
emu.wait(1)
assert_line("gen_settled", settled,
            "dlvl=" .. prog:read_u8(DLVL_ADDR) ..
            " busy=" .. prog:read_u8(BUSY_ADDR))

-- Balrog victory flow (deterministic, no wizard): take the first live
-- monster slot, relocate it to an adjacent floor tile (aux map occupied flag
-- set via the aux RAM item handle), rewrite it as a 1-HP stunned Balrog,
-- bump-attack until dead, then verify the winner flag and that save is
-- blocked with the retirement notice.
local mt = MONSTER_TABLE_ADDR

-- Force main-RAM banking before pokes: modal/overlay returns can leave
-- RAMRD/RAMWRT pointing at aux ($C003/$C005 select aux; $C002/$C004 main).
prog:write_u8(0xc002, 0)
prog:write_u8(0xc004, 0)

local slot = -1
local base = 0
for i = 0, 31 do
    local b = mt + i * 12
    if prog:read_u8(b + 2) ~= 0xff then slot = i base = b break end
end
assert_line("monster_found", slot >= 0, "no live monster on DL:1")

-- Relocate to an adjacent floor tile (A2 map stride is 198 columns).
local px0 = prog:read_u8(PLAYER_X_ADDR)
local py0 = prog:read_u8(PLAYER_Y_ADDR)
local mx, my = px0 + 1, py0
local cand = {{px0+1, py0}, {px0-1, py0}, {px0, py0+1}, {px0, py0-1}}
for _, c in ipairs(cand) do
    local a = 0x0800 + c[2]*198 + c[1]
    if aux:read(a) & 0xf0 == 0 then mx, my = c[1], c[2] break end
end
prog:write_u8(base + 0, mx)
prog:write_u8(base + 1, my)
local ma = 0x0800 + my*198 + mx
aux:write(ma, aux:read(ma) | 0x01)
assert_line("flag_set", aux:read(ma) & 0x01 == 1, "aux byte=" .. aux:read(ma))

-- Monster catalog: the monster's species slot becomes the Balrog's.
local btype = prog:read_u8(base + 2)
prog:write_u8(CAT_SLOT_ID_LO_ADDR + btype, BALROG_ID_LO)
prog:write_u8(CAT_SLOT_ID_HI_ADDR + btype, BALROG_ID_HI)
prog:write_u8(base + 3, 1)        -- MX_HP_LO
prog:write_u8(base + 4, 0)        -- MX_HP_HI
prog:write_u8(base + 8, 0xff)     -- MX_STUN: never acts
-- A level-1 warrior cannot hit a Balrog's AC; boost to-hit only (a level
-- poke desyncs the level-up thresholds against the Balrog XP award).
prog:write_u8(PLAYER_DATA_ADDR + 40, 127)  -- PL_TOHIT
assert_line("poke_landed", prog:read_u8(CAT_SLOT_ID_LO_ADDR + btype) == BALROG_ID_LO,
            "immediate readback=" .. prog:read_u8(base + 2) ..
            " hp=" .. prog:read_u8(base + 3) ..
            " stun=" .. prog:read_u8(base + 8))

-- Bump-attack the Balrog until dead. Layout-robust: re-locate the Balrog's
-- slot each try (coords go stale after trap teleports and spawn recycling),
-- re-relocate it adjacent whenever the player is not adjacent (teleport
-- traps can dislocate the player far away), and dismiss message prompts.
local dirkey = function(dx, dy)
    if dx > 0 and dy > 0 then return "n" end
    if dx > 0 and dy < 0 then return "u" end
    if dx < 0 and dy > 0 then return "b" end
    if dx < 0 and dy < 0 then return "y" end
    if dx > 0 then return "l" end
    if dx < 0 then return "h" end
    if dy > 0 then return "j" end
    return "k"
end
local find_balrog = function()
    for i = 0, 31 do
        local b = mt + i * 12
        if prog:read_u8(b + 2) == btype then return b end
    end
    return nil
end
local place_adjacent = function(b)
    local px = prog:read_u8(PLAYER_X_ADDR)
    local py = prog:read_u8(PLAYER_Y_ADDR)
    local cand = {{px+1, py}, {px-1, py}, {px, py+1}, {px, py-1},
                  {px+1, py+1}, {px-1, py-1}, {px+1, py-1}, {px-1, py+1}}
    for _, c in ipairs(cand) do
        local a = 0x0800 + c[2]*198 + c[1]
        if aux:read(a) & 0xf0 == 0 then
            local oa = 0x0800 + prog:read_u8(b + 1)*198 + prog:read_u8(b + 0)
            aux:write(oa, aux:read(oa) & 0xfe)
            prog:write_u8(b + 0, c[1])
            prog:write_u8(b + 1, c[2])
            aux:write(a, aux:read(a) | 0x01)
            return c[1], c[2]
        end
    end
    return nil
end
local dead = false
for tries = 1, 24 do
    if screen_has("-more-") then press(" ") emu.wait(0.4) end
    local b = find_balrog()
    if not b then
        -- Slot emptied or recycled; the winner flag is authoritative.
        dead = prog:read_u8(GAME_FLAGS_ADDR) & 0x04 == 0x04
        break
    end
    base = b
    local px = prog:read_u8(PLAYER_X_ADDR)
    local py = prog:read_u8(PLAYER_Y_ADDR)
    local bx = prog:read_u8(b + 0)
    local by = prog:read_u8(b + 1)
    if math.abs(px - bx) > 1 or math.abs(py - by) > 1 then
        local nx, ny = place_adjacent(b)
        if not nx then break end
        mx, my = nx, ny
        bx, by = nx, ny
    else
        mx, my = bx, by
    end
    press(dirkey(bx - px, by - py))
    emu.wait(0.8)
    if screen_has("-more-") then press(" ") emu.wait(0.4) end
    if prog:read_u8(b + 2) == 0xff then dead = true break end
end
local slotdump = "slots:"
for i = 0, 7 do
    local b = mt + i * 12
    local t = prog:read_u8(b + 2)
    if t ~= 0xff then
        slotdump = slotdump .. " [" .. i .. "]t" .. t ..
               "@" .. prog:read_u8(b) .. "," .. prog:read_u8(b + 1) ..
               "hp" .. prog:read_u8(b + 3)
    end
end
assert_line("balrog_killed", dead,
            slotdump .. " type=" .. prog:read_u8(base + 2) ..
            " hp=" .. prog:read_u8(base + 3) ..
            " px=" .. prog:read_u8(PLAYER_X_ADDR) ..
            " py=" .. prog:read_u8(PLAYER_Y_ADDR) ..
            " mx=" .. mx .. " my=" .. my ..
            " tile=" .. aux:read(ma) ..
            " dlvl=" .. prog:read_u8(DLVL_ADDR))
-- The kill's treasure drop is generated in OVL.GEN, loaded from disk, and
-- ProDOS borrows $3A-$4E (zp_game_flags among them) until a2_mli_end restores
-- them: read the flag once the command has finished, not mid-load (a drop
-- read $60 there; the flag was back to $04 once the load ended, 2026-11-13).
local won = false
for i = 1, 40 do
    if prog:read_u8(GAME_FLAGS_ADDR) & 0x04 == 0x04 then won = true break end
    emu.wait(0.25)
end
assert_line("winner_flag", won,
            "GAME_FLAG_WINNER not set after Balrog kill")

-- Post-kill message prompts: the -more- marker is not always visible on A2,
-- so press space slowly a few times to drain pending dismissals.
for i = 1, 4 do
    press_slow(" ")
    emu.wait(1)
end

-- Save must be blocked with the retirement notice. Use the proven
-- Left-Shift + S field pattern from the save scenarios. The A2
-- return-to-gameplay redraw erases the message row quickly, so the block is
-- proven by the save flow never proceeding: no slot picker, game alive.
local sft = keymap["Left Shift"]
local skey = findkey("S")
local blocked = false
for attempt = 1, 5 do
    if screen_has("-more-") then press(" ") emu.wait(0.5) end
    sft:set_value(1) emu.wait(0.02)
    skey:set_value(1) emu.wait(0.03) skey:set_value(0) emu.wait(0.02)
    sft:set_value(0) emu.wait(0.12)
    local picker = false
    for i = 1, 15 do
        emu.wait(0.2)
        if screen_has("Winner: Shift+Q") then blocked = true break end
        if screen_has("Select Slot") then picker = true break end
        if screen_has("Disk Setup") then picker = true break end
    end
    if blocked or picker then break end
    press(" ")
    emu.wait(0.5)
end
if not blocked then
    blocked = not picker and screen_has("DL:1")
end
assert_line("save_blocked", blocked, "save flow proceeded or game lost")
dump("after_balrog")
print("SCENARIO DONE")
"""


LUA_QUAFF_P3_BODY = r"""
-- Exercise Apple IIe Phase 3 potion dispatch (resident trampoline into
-- OVL.SPELL:iq_dispatch_p3_spell) across non-contiguous VMS Gain-Stat potions
-- (Gain Dexterity + Charisma), Cure Critical Wounds, and Neutralize Poison.
prog:write_u8(PLAYER_DATA_ADDR + 24, 14)   -- PL_DEX_BASE
prog:write_u8(PLAYER_DATA_ADDR + 30, 14)   -- PL_DEX_CUR
prog:write_u8(PLAYER_DATA_ADDR + 26, 13)   -- PL_CHR_BASE
prog:write_u8(PLAYER_DATA_ADDR + 32, 13)   -- PL_CHR_CUR
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press_until("ITEM", "G")
press_int(ITEM_POTION_OF_GAIN_DEXTERITY)
emu.wait(2)
assert_line("wizard_gain", screen_has("OK"), "item generation did not report OK")
press(" ")
emu.wait(1)
press("q")
emu.wait(1)
assert_line("quaff_prompt", screen_has("Quaff which potion"), "quaff prompt did not open")
press("a")
local dex_msg = wait_screen("more limber!", 20)
wait_idle(20)
assert_line("quaff_gain_dex", dex_msg and prog:read_u8(PLAYER_DATA_ADDR + 30) == 15,
            "Gain Dexterity failed: dex=" .. prog:read_u8(PLAYER_DATA_ADDR + 30))

inv_seed(0, {ITEM_SLOT_POTION_OF_CHARISMA, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CHARISMA})
press("q")
assert_line("quaff_chr_prompt", wait_screen("Quaff which potion", 20), "charisma quaff prompt missing")
press("a")
local chr_msg = wait_screen("ain't you cute!", 20)
wait_idle(20)
assert_line("quaff_gain_chr", chr_msg and prog:read_u8(PLAYER_DATA_ADDR + 32) == 14,
            "Charisma potion failed: chr=" .. prog:read_u8(PLAYER_DATA_ADDR + 32))

prog:write_u8(HP_LO_ADDR, 1)
prog:write_u8(PLAYER_DATA_ADDR + 33, 1)
prog:write_u8(POISON_ADDR, 5)
inv_seed(0, {ITEM_SLOT_POTION_OF_CURE_CRITICAL_WOUNDS, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_CURE_CRITICAL_WOUNDS})
press("q")
assert_line("quaff_ccw_prompt", wait_screen("Quaff which potion", 20), "ccw quaff prompt missing")
press("a")
wait_idle(25)
assert_line("quaff_ccw", prog:read_u8(HP_LO_ADDR) > 1 and prog:read_u8(POISON_ADDR) == 0,
            "Cure Critical Wounds failed: hp=" .. prog:read_u8(HP_LO_ADDR) .. " poison=" .. prog:read_u8(POISON_ADDR))

prog:write_u8(POISON_ADDR, 5)
inv_seed(0, {ITEM_SLOT_POTION_OF_NEUTRALIZE_POISON, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_NEUTRALIZE_POISON})
press("q")
assert_line("quaff_neut_prompt", wait_screen("Quaff which potion", 20), "neutralize quaff prompt missing")
press("a")
local neut_msg = wait_screen("You feel better.", 20)
wait_idle(20)
assert_line("quaff_neutralize", neut_msg and prog:read_u8(POISON_ADDR) == 0,
            "Neutralize Poison failed: poison=" .. prog:read_u8(POISON_ADDR))

-- Restore Intelligence (eff_item_extended.s ee_op_restore !eer_single):
-- player_calc_stats swaps overlays on Apple IIe and reloads OVL.HOME/OVL.SPELL,
-- which wiped eff_ext_tmp to 0 (STAT_STR) before the hardware-stack fix.
prog:write_u8(PLAYER_DATA_ADDR + 21, 16)   -- PL_STR_BASE
prog:write_u8(PLAYER_DATA_ADDR + 27, 10)   -- PL_STR_CUR (drained)
prog:write_u8(PLAYER_DATA_ADDR + 22, 16)   -- PL_INT_BASE
prog:write_u8(PLAYER_DATA_ADDR + 28, 10)   -- PL_INT_CUR (drained)
inv_seed(0, {ITEM_SLOT_POTION_OF_RESTORE_INTELLIGENCE, 1, 0, 0, 0, 0, 0, ITEM_PAGE_POTION_OF_RESTORE_INTELLIGENCE})
press("q")
assert_line("quaff_rest_int_prompt", wait_screen("Quaff which potion", 20), "restore int quaff prompt missing")
press("a")
wait_idle(25)
assert_line("quaff_restore_int_only",
            prog:read_u8(PLAYER_DATA_ADDR + 28) == 16 and prog:read_u8(PLAYER_DATA_ADDR + 27) == 10,
            "Restore INT failed across overlay swap: int=" .. prog:read_u8(PLAYER_DATA_ADDR + 28)
            .. " str=" .. prog:read_u8(PLAYER_DATA_ADDR + 27))
print("SCENARIO DONE")
"""



LUA_SCROLL_OBJDET_BODY = r"""
-- Wizard-generate a Scroll of Object Detection, read it, and verify
-- the effect runs and reports (no poison/death misdispatch). Regression for
-- the Apple IIe new-owner Phase 3 scroll handlers calling OVL.SPELL helpers
-- from OVL.DEATH (wild jump into uninitialized window memory).
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press_until("ITEM", "G")
press_int(ITEM_SCROLL_OF_OBJECT_DETECTION)
emu.wait(2)
assert_line("wizard_gain", screen_has("OK"), "item generation did not report OK")
press(" ")
emu.wait(1)
press("r")
emu.wait(1)
assert_line("read_prompt", screen_has("Read which scroll"), "read prompt did not open")
press("a")
local od_msg = false
for i = 1, 100 do
    emu.wait(0.1)
    if screen_has("sense treasure") then od_msg = true break end
end
assert_line("od_msg", od_msg, "object detection message missing")
assert_line("od_not_dead", not screen_has("slain"), "object detection slew the player")
if screen_has("-more-") then press(" ") emu.wait(1) end
assert_line("od_no_stray", not screen_has("tasted terrible"), "stray poison message after object detection")
print("SCENARIO DONE")
"""

LUA_SCROLL_MAP_BODY = r"""
-- Wizard-generate a Scroll of Magic Mapping, read it, and verify the
-- effect runs and reports. Companion to scroll_objdet (spell-overlay helper).
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press_until("ITEM", "G")
press_int(ITEM_SCROLL_OF_MAGIC_MAPPING)
emu.wait(2)
assert_line("wizard_gain", screen_has("OK"), "item generation did not report OK")
press(" ")
emu.wait(1)
press("r")
emu.wait(1)
assert_line("read_prompt", screen_has("Read which scroll"), "read prompt did not open")
press("a")
local map_msg = false
for i = 1, 100 do
    emu.wait(0.1)
    if screen_has("map grow clearer") then map_msg = true break end
end
assert_line("map_msg", map_msg, "magic mapping message missing")
assert_line("map_not_dead", not screen_has("slain"), "magic mapping slew the player")
print("SCENARIO DONE")
"""

LUA_SCROLL_RUNE_BODY = r"""
-- Wizard-generate a Scroll of Rune of Protection, read it, and verify
-- the effect runs: the glyph is created and its message prints. Regression
-- for the Apple IIe Phase 3 scroll overlay swaps (resident router/trampoline).
assert_line("wizard_menu", wizard_menu_open(), "wizard menu did not open")
press_until("ITEM", "G")
press_int(ITEM_SCROLL_OF_RUNE_OF_PROTECTION)
emu.wait(2)
assert_line("wizard_gain", screen_has("OK"), "item generation did not report OK")
press(" ")
emu.wait(1)
press("r")
emu.wait(1)
assert_line("read_prompt", screen_has("Read which scroll"), "read prompt did not open")
press("a")
-- The scroll router loads the cold OVL.DEATH from disk; reads taken while the
-- CPU is mid-load (or inside an aux-read thunk) see the wrong bank.
assert_line("rune_idle", wait_idle(20), "game did not return to the key wait")
assert_line("no_balrog", not screen_has("Balrog"), "Balrog appeared after rune scroll")
assert_line("rune_msg", screen_has("strange rune"), "rune effect message missing")
assert_line("rune_glyph", prog:read_u8(GLYPHADDR) == 1,
            "rune of protection did not create its glyph")
dump("after_rune")
print("SCENARIO DONE")
"""

LUA_DUNGEON_BODY = r"""
-- The player spawns left of the town stairs (classic Moria): step east onto
-- them, then descend. Retries the step+descend pair because transitions eat
-- pending keys. Dungeon level 1 must render and accept movement.
local descended = false
for i = 1, 10 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if screen_has("DL:1") then descended = true break end
end
assert_line("descended", descended, "status does not show DL:1")
assert_line("dungeon_render", not in_town(), "town map still visible after descent")
press("L") emu.wait(1)
press("L") emu.wait(1)
assert_line("move_ok", screen_has("DL:1"), "dungeon view lost after movement")
dump("after_descend")
print("SCENARIO DONE")
"""



LUA_DEEP_OBJDET_BODY = r"""
-- Descend, wizard-jump deep, summon a monster, read object detection, and
-- capture the message sequence (repro for the stray poison message).
for i = 1, 10 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if screen_has("DL:1") then break end
end
wizard_menu_open()
press_until("DLVL", "L")
press("1") press("0") press("\r")
wait_generation(90)
wizard_menu_open()
press("S")
wait_generation()
wizard_menu_open()
press_until("ITEM", "G")
press_int(ITEM_SCROLL_OF_OBJECT_DETECTION)
emu.wait(2)
press(" ")
emu.wait(1)
press("r")
emu.wait(1)
press("a")
local od_msg = false
for i = 1, 100 do
    if screen_has("-more-") then press(" ") end
    emu.wait(0.1)
    if screen_has("sense treasure") then od_msg = true break end
end
assert_line("od_msg", od_msg, "object detection message missing")
assert_line("od_not_dead", not screen_has("slain"), "object detection slew the player")
assert_line("od_no_terrible", not screen_has("tasted terrible"), "stray poison message appeared")
print("SCENARIO DONE")
"""

LUA_DEATH_BODY = r"""
-- Death flow: step onto the stairs, descend, wizard-jump deep, summon a
-- monster, rest until dead.
for i = 1, 10 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if screen_has("DL:1") then break end
end
if not wizard_menu_open() then print("ASSERT died FAIL wizard menu did not open") end
press_until("DLVL", "L")
press("1") press("0") press("\r")
-- A2 generation of a DL:10 level takes ~30 s; a fixed wait returns while the
-- machine is still generating and the wizard reopen then fails. Wait for the
-- banner to actually clear before summoning.
for i = 1, 120 do
    emu.wait(0.5)
    if not screen_has("GENERATING") then break end
end
-- 'S' summons an adjacent monster on the current (deep) level.
if not wizard_menu_open() then print("ASSERT died FAIL wizard menu did not reopen") end
press("S")
emu.wait(2)
-- The summon is random and the Apple seeds its RNG from keypress timing, so
-- any code change re-rolls it: a White Worm mass once sat beside the player
-- ~90 turns before biting, past the run's limit. 1 HP and poison (which also
-- stops regeneration) make the death certain within a turn or two whatever
-- was summoned; the death, disk setup and score flow below are the test.
prog:write_u8(HP_LO_ADDR, 1)
prog:write_u8(HP_HI_ADDR, 0)
prog:write_u8(POISON_ADDR, 100)
local died = false
-- disk_mode/disk_setup_done (main.vs) drive the state machine: the setup
-- menu stays on screen during prepare's slow disk work, so pixels alone
-- cannot distinguish "awaiting input" from "busy". The first death in a
-- session passes through Disk Setup before the score IO: open the pick
-- screen, choose /SAVE1 (drive 2), Done. Once setup commits, press space
-- each pass: the post-setup score flow has message prompts whose -more-
-- marker is not always visible, and the check-first ordering still catches
-- the death screen before any key can dismiss it.
local DISK_MODE = 0x0a05
local DISK_DONE = 0x0a06
for i = 1, 120 do
    if screen_has("You have died") then died = true break end
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Initialize this disk?") then
        press_slow("Y")
    elseif prog:read_u8(DISK_DONE) ~= 0 then
        press(" ")
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    elseif prog:read_u8(DISK_MODE) == 0 then
        press("5")
    end
    emu.wait(1)
end
assert_line("died", died, "death screen did not appear")
dump("after_death")
print("SCENARIO DONE")
"""


LUA_MAGE_LIST_BODY = r"""
-- Mage spell list: 'm', the only book, '?' list — names must be the mage
-- catalog's (regression: token-aliased name read from the wrong bank).
press("M")
emu.wait(3)
assert_line("cast_prompt", screen_has("Spell book") or screen_has("Cast"),
            "no cast book prompt")
press("A")
emu.wait(3)
assert_line("cast_list", screen_has("Cast which?"),
            "book selection did not reach the cast list")
shift("/")
emu.wait(3)
assert_line("list_title", screen_has("Mage Book"),
            "mage list title missing")
assert_line("name_mm", screen_has("Magic Missile"), "Magic Missile missing")
assert_line("name_dm", screen_has("Detect Monsters"),
            "Detect Monsters missing/garbled")
assert_line("name_pd", screen_has("Phase Door"), "Phase Door missing")
assert_line("no_priest_names", not screen_has("Protect"),
            "priest name leaked into mage list")
-- The book prompt's '?' list from a second book: the list's overlay must
-- give way to the caller's again (2026-11-15: the Atari's cast came back
-- into OVL_HELP's bytes). A level 1 Mage knows no Magick I spell.
press("\27")
assert_line("book2_idle", wait_idle(20), "game busy after the list")
local free = nil
for slot = 0, 21 do if inv_field(slot, 0) == 0xFF then free = slot break end end
inv_seed(free, {ITEM_SLOT_SPELLBOOK_MAGICK_I, 1, 0, 0, 0, 0, 2, ITEM_PAGE_SPELLBOOK_MAGICK_I})
press_slow("M")
assert_line("cast_book2_prompt", wait_screen("Spell book (a-b)?"), "no two-book prompt: " .. rowtext(0))
shift("/")
assert_line("cast_book_list", wait_screen("Magick I"), "no book list")
press_slow("B")
assert_line("cast_book2_refused", wait_screen("You don't know that spell."), "no refusal: " .. rowtext(0))
local turn_c = prog:read_u8(TURN_LO_ADDR)
press_slow("S")
emu.wait(1.0)
assert_line("cast_book2_play_goes_on", wait_idle(20) and prog:read_u8(TURN_LO_ADDR) ~= turn_c, "no turn")
dump("mage_list")
print("SCENARIO DONE")
"""

LUA_SAVE_LOAD_BODY = r"""
-- Save-and-quit then reload: the full storage roundtrip through the slot UI.
-- The first save in a session passes through Disk Setup (menu -> game disk ->
-- possible marker init) before the slot prompt appears.
local s = keymap["Left Shift"]
local f = findkey("S")
s:set_value(1) emu.wait(0.02)
f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
s:set_value(0)
local prompt_ok = false
-- Strict parity: saves go to a separate disk (SAVE1 in drive 2). Drive the
-- setup once: open the pick screen, choose /SAVE1, Done, init the marker.
-- disk_mode (main.vs $0a05) gates menu answers while prepare is busy.
local DISK_MODE = 0x0a05
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Initialize this disk?") then
        press_slow("Y")
    elseif screen_has("Select Slot 1-4") then
        prompt_ok = true
        break
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    end
end
assert_line("save_slot_prompt", prompt_ok, "save slot prompt did not appear")
press("1")
local started = false
for i = 1, 12 do
    emu.wait(0.5)
    if screen_has("Saving game") then started = true break end
    if screen_has("Overwrite?") then press("Y") end
end
assert_line("saving_msg", started, "save did not start")
local title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then title_ok = true break end
end
assert_line("save_completed", title_ok, "save did not complete")
assert_line("title_after_save", title_ok,
            "did not return to title after save-and-quit")
press("L")
local slots_ok = false
for i = 1, 20 do
    emu.wait(0.5)
    if screen_has("Save Slots:") then slots_ok = true break end
end
assert_line("load_slots", slots_ok, "load did not show the slot list")
local name_ok = false
for i = 1, 10 do
    emu.wait(0.3)
    if screen_has("test") then name_ok = true break end
end
assert_line("slot_has_name", name_ok,
            "saved character name missing from slot list")
-- Regression: eff_invuln_timer ($6f) is not persisted; a stale nonzero
-- value on load granted phantom invulnerability (Balrog hits, no damage).
prog:write_u8(0x6f, 0xC1)
press("1")
local loaded = false
for i = 1, 30 do
    emu.wait(0.5)
    if screen_has("Welcome back to Moria8!") then loaded = true break end
end
assert_line("loaded", loaded, "load did not resume the saved game")
assert_line("stats_restored", screen_has("test") and prog:read_u8(0x3c) == 0,
            "the restored character: name on the status line, race Human (zp_player_race; off the status line since 2026-11-12)")
assert_line("invuln_cleared", prog:read_u8(0x6f) == 0,
            "eff_invuln_timer not cleared on load: " .. prog:read_u8(0x6f))
dump("after_load")
print("SCENARIO DONE")
"""
LUA_SAVE_NEGATIVE_BODY = r"""
-- Negative Save V2 ($22) rejection tests: wrong-version ($21), corrupt
-- checksum, and truncated mid-stream ($22) must reject honestly without
-- entering town and recover cleanly for subsequent valid loads.
local flop2 = nil
for tag, img in pairs(manager.machine.images) do
    if string.find(tag, "diskiing:1:525") then flop2 = img end
end
assert_line("neg_flop2_found", flop2 ~= nil, "flop2 drive missing")

local s = keymap["Left Shift"]
local f = findkey("S")
s:set_value(1) emu.wait(0.02)
f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
s:set_value(0)
local prompt_ok = false
local DISK_MODE = 0x0a05
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Initialize this disk?") then
        press_slow("Y")
    elseif screen_has("Select Slot 1-4") then
        prompt_ok = true
        break
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    end
end
assert_line("neg_slot_prompt", prompt_ok, "save slot prompt did not appear")
press("1")
local title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then title_ok = true break end
end
assert_line("neg_title_after_save", title_ok, "save did not return to title")

local function read_po()
    local file = assert(io.open("SAVE_IMAGE", "rb"))
    local data = file:read("a")
    file:close()
    return data
end
local function patch_po(patches)
    local file = assert(io.open("SAVE_IMAGE", "r+b"))
    for _, p in ipairs(patches) do
        file:seek("set", p[1])
        file:write(p[2])
    end
    file:flush()
    file:close()
end
local function wait_title_menu()
    for i = 1, 40 do
        if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then return true end
        emu.wait(0.3)
    end
    return prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9
end

emu.wait(0.5)
flop2:unload()
local po = read_po()
local function find_the_game(po_bytes)
    local blk_num = 2
    local seen = {}
    while blk_num ~= 0 and not seen[blk_num] do
        seen[blk_num] = true
        local blk_off = blk_num * 512
        local next_blk = po_bytes:byte(blk_off + 2 + 1) + po_bytes:byte(blk_off + 3 + 1) * 256
        local start_slot = (blk_num == 2) and 1 or 0
        for slot = start_slot, 12 do
            local off = blk_off + 4 + slot * 39
            local tl = po_bytes:byte(off + 1)
            local st = tl >> 4
            local nl = tl & 0x0F
            if st ~= 0 and nl > 0 then
                local name = po_bytes:sub(off + 1 + 1, off + nl + 1)
                if name == "THE.GAME" then
                    local kp = po_bytes:byte(off + 0x11 + 1) + po_bytes:byte(off + 0x12 + 1) * 256
                    local feof = po_bytes:byte(off + 0x15 + 1) + po_bytes:byte(off + 0x16 + 1) * 256 + po_bytes:byte(off + 0x17 + 1) * 65536
                    return off, st, kp, feof
                end
            end
        end
        blk_num = next_blk
    end
    return nil, 0, 0, 0
end
local entry_off, stype, key_ptr, eof = find_the_game(po)

local idx_off = key_ptr * 512
local blk0 = (stype == 2) and (po:byte(idx_off + 1) + po:byte(idx_off + 256 + 1) * 256) or key_ptr
local last_i = math.floor((eof - 1) / 512)
local last_blk = (stype == 2) and (po:byte(idx_off + last_i + 1) + po:byte(idx_off + 256 + last_i + 1) * 256) or key_ptr
local hdr_off = blk0 * 512
local ver_off = hdr_off + 7
local tail_off = last_blk * 512 + ((eof - 1) % 512)
local orig_hdr = po:sub(hdr_off + 1, hdr_off + 8)
local orig_ver = po:byte(ver_off + 1)
local orig_tail = po:byte(tail_off + 1)
local orig_eof0, orig_eof1, orig_eof2 = po:byte(entry_off + 0x15 + 1, entry_off + 0x17 + 1)
assert_line("neg_located_save_v23", entry_off ~= nil and stype == 2 and orig_hdr == "M8SV\x04\x02\x30\x23" and eof > 1000,
            string.format("entry=%s stype=%d ver=%02X eof=%d", tostring(entry_off), stype, orig_ver, eof))

-- 1. Wrong Save version ($22 -> Unsupported save.)
patch_po({{ver_off, string.char(0x22)}})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
press("L")
assert_line("neg_v22_slots", wait_screen("Save Slots:", 15), "load did not show Save Slots")
press("1")
assert_line("neg_v22_rejected", wait_screen("Unsupported save.", 20) and not in_town(),
            "wrong version $22 was not rejected cleanly: " .. rowtext(0))
press(" ")
assert_line("neg_v22_title_recovery", wait_title_menu(), "did not return to title after $22 reject")

-- 2. Corrupt checksum at exact full file size (Save file corrupt!)
emu.wait(0.3)
flop2:unload()
patch_po({
    {ver_off, string.char(0x23)},
    {tail_off, string.char(orig_tail ~ 0xFF)},
})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
press("L")
assert_line("neg_cksum_slots", wait_screen("Save Slots:", 15), "load did not show Save Slots")
press("1")
assert_line("neg_cksum_rejected", wait_screen("Save file corrupt!", 30) and not in_town(),
            "corrupt checksum save not rejected: " .. rowtext(0))
press(" ")
assert_line("neg_cksum_title_recovery", wait_title_menu(), "did not return to title after checksum reject")

-- 3. Truncated Save V2 ($22 header intact, ProDOS EOF = 64 -> Save file corrupt!)
emu.wait(0.3)
flop2:unload()
patch_po({
    {tail_off, string.char(orig_tail)},
    {entry_off + 0x15, string.char(0x40, 0x00, 0x00)},
})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
press("L")
assert_line("neg_trunc_slots", wait_screen("Save Slots:", 15), "load did not show Save Slots")
press("1")
assert_line("neg_trunc_rejected", wait_screen("Save file corrupt!", 20) and not in_town(),
            "truncated save not rejected: " .. rowtext(0))
press(" ")
assert_line("neg_trunc_title_recovery", wait_title_menu(), "did not return to title after truncated reject")

-- 3b. Legacy Save V2 ("MORIA01\x22", 17,164 B, 32 monsters) loads via Save
--     Slots, pads monster slots 32..47 with $FF, and upgrades to V3 on re-save.
local MONSTER_TABLE_BASE = MONSTER_TABLE_ADDR
emu.wait(0.3)
flop2:unload()
local chunks = {}
for bi = 0, 33 do
    local b = po:byte(idx_off + bi + 1) + po:byte(idx_off + 256 + bi + 1) * 256
    chunks[#chunks + 1] = po:sub(b * 512 + 1, (b + 1) * 512)
end
local v3_bytes = table.concat(chunks):sub(1, eof)
assert_line("neg_v2_source_size", #v3_bytes == 17356, "unexpected V3 size " .. tostring(#v3_bytes))
local v2_body = "MORIA01\x22" .. v3_bytes:sub(9, 2019 + 384) .. v3_bytes:sub(2019 + 576 + 1, 17354)
assert_line("neg_v2_built_size", #v2_body + 2 == 17164, "unexpected V2 body " .. tostring(#v2_body))
local v2_ck = 0
for ci = 1, #v2_body do
    v2_ck = (v2_ck + v2_body:byte(ci)) & 0xFFFF
end
local v2_stream = v2_body .. string.char(v2_ck & 0xFF, (v2_ck >> 8) & 0xFF)
local v2_patches = {{entry_off + 0x15, string.char(0x0C, 0x43, 0x00)}}
for bi = 0, 33 do
    local s0 = bi * 512 + 1
    if s0 <= #v2_stream then
        local b = po:byte(idx_off + bi + 1) + po:byte(idx_off + 256 + bi + 1) * 256
        v2_patches[#v2_patches + 1] = {b * 512, v2_stream:sub(s0, math.min(s0 + 511, #v2_stream))}
    end
end
patch_po(v2_patches)
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
prog:write_u8(MONSTER_TABLE_BASE + 384 + 2, 0x77)
press("L")
assert_line("neg_v2_slots", wait_screen("Save Slots:", 15) and wait_screen("test", 15),
            "legacy MORIA01 $22 name missing from Save Slots")
press("1")
assert_line("neg_v2_loaded", wait_screen("Welcome back to Moria8!", 30) and in_town(),
            "legacy V2 save failed to load")
local v2_tail_ok = true
for mi = 0, 191 do
    if prog:read_u8(MONSTER_TABLE_BASE + 384 + mi) ~= 0xFF then
        v2_tail_ok = false
        break
    end
end
assert_line("neg_v2_monster_tail_padded", v2_tail_ok, "slots 32..47 not padded $FF on V2 load")
local function shift_s()
    local s_k = keymap["Left Shift"]
    local k_s = findkey("S")
    s_k:set_value(1) emu.wait(0.02) k_s:set_value(1) emu.wait(0.03) k_s:set_value(0) emu.wait(0.02) s_k:set_value(0)
end
shift_s()
assert_line("neg_v2_save_slots", wait_screen("Select Slot 1-4", 20), "save slot prompt missing after V2 load")
press("1")
local v2_title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then v2_title_ok = true break end
end
assert_line("neg_v2_upgraded_title", v2_title_ok, "re-save after V2 load did not return to title")
emu.wait(0.5)
flop2:unload()
local po_up = read_po()
local up_off, up_st, up_kp, up_eof = find_the_game(po_up)
local up_idx = up_kp * 512
local up_blk0 = (up_st == 2) and (po_up:byte(up_idx + 1) + po_up:byte(up_idx + 256 + 1) * 256) or up_kp
local up_hdr = po_up:sub(up_blk0 * 512 + 1, up_blk0 * 512 + 8)
assert_line("neg_v2_upgraded_to_v3", up_off ~= nil and up_eof == 17356 and up_hdr == "M8SV\x04\x02\x30\x23",
            string.format("eof=%d hdr=%s", up_eof, tostring(up_hdr)))

-- 4. Mount upgraded V3 save and verify clean subsequent reload into town
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
press("L")
assert_line("neg_valid_slots", wait_screen("Save Slots:", 15), "load did not show Save Slots")
press("1")
assert_line("neg_valid_reload_ok", wait_screen("Welcome back to Moria8!", 30) and screen_has("test"),
            "valid reload after negative rejections failed")

-- 5. Save-write failures (in town with writable MORIA8.ID on flop2):
--    (a) Full disk at SAVE_OPEN/CREATE (0 free blocks in ProDOS bitmap block 6)
--    (b) Full disk mid-map inside save_write_map_banked (10 free blocks -> A2ERR_DISK_FULL)
--    (c) Restore free blocks and verify normal writable save + reload still succeeds
emu.wait(0.3)
flop2:unload()
local po_saved = read_po()
local bm_orig = po_saved:sub(6 * 512 + 1, 7 * 512)
local bm = {}
local free_blks = {}
for i = 1, 512 do bm[i] = bm_orig:byte(i) end
for b = 7, 279 do
    local bi = (b >> 3) + 1
    local mask = 1 << (7 - (b & 7))
    if (bm[bi] & mask) ~= 0 then free_blks[#free_blks + 1] = b end
end
local function pack_bm(tbl)
    local t = {}
    for i = 1, 512 do t[i] = string.char(tbl[i]) end
    return table.concat(t)
end
local bm_zero = {}
for i = 1, 512 do bm_zero[i] = 0 end
patch_po({{6 * 512, pack_bm(bm_zero)}})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
shift_s()
assert_line("neg_wr_open_slots", wait_screen("Select Slot 1-4", 20), "slot prompt missing (0-free)")
press("2")
assert_line("neg_wr_open_rejected",
            wait_screen("Disk error!", 30) and not screen_has("Game saved!") and prog:read_u8(0x550 + MENU_PAREN_OFF) ~= 0xA9,
            "0-free save was not rejected cleanly: " .. rowtext(0) .. " | " .. rowtext(1))
press(" ")
emu.wait(0.5)
assert_line("neg_wr_open_recovery", in_town(), "did not recover to town after 0-free save reject")

-- Leave 10 free blocks so CREATE + pre-map writes pass and save_write_map_banked hits A2ERR_DISK_FULL.
emu.wait(0.3)
flop2:unload()
local bm_ten = {}
for i = 1, 512 do bm_ten[i] = bm[i] end
for idx = 11, #free_blks do
    local b = free_blks[idx]
    local bi = (b >> 3) + 1
    local mask = 1 << (7 - (b & 7))
    bm_ten[bi] = bm_ten[bi] & (~mask & 0xFF)
end
patch_po({{6 * 512, pack_bm(bm_ten)}})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
shift_s()
assert_line("neg_wr_full_slots", wait_screen("Select Slot 1-4", 20), "slot prompt missing (10-free)")
press("2")
assert_line("neg_wr_full_rejected",
            wait_screen("Disk error!", 30) and not screen_has("Game saved!") and prog:read_u8(0x550 + MENU_PAREN_OFF) ~= 0xA9,
            "mid-map full disk save was not rejected: " .. rowtext(0) .. " | " .. rowtext(1))
press(" ")
emu.wait(0.5)
assert_line("neg_wr_full_recovery", in_town(), "did not recover to town after mid-map full save reject")

-- Restore writable ProDOS bitmap, clear any partial Slot 2 write via normal save + reload.
emu.wait(0.3)
flop2:unload()
patch_po({{6 * 512, bm_orig}})
flop2:load("SAVE_IMAGE")
emu.wait(0.5)
shift_s()
assert_line("neg_wr_valid_slots", wait_screen("Select Slot 1-4", 20), "slot prompt missing (writable save)")
press("2")
local wr_title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then wr_title_ok = true break end
end
assert_line("neg_wr_valid_save_ok", wr_title_ok, "writable save after write errors failed")
press("L")
assert_line("neg_wr_valid_load_slots", wait_screen("Save Slots:", 15), "load did not show Save Slots after writable save")
press("2")
assert_line("neg_wr_valid_load_ok", wait_screen("Welcome back to Moria8!", 30) and in_town(),
            "reload of writable save after write errors failed")
print("SCENARIO DONE")
"""
LUA_DISK_SETUP_TWO_DRIVE_BODY = r"""
-- Disk Setup, two drives: pick the blank SAVE1 volume from the ON_LINE pick
-- list, initialize its marker, and return to title. Host-side check verifies
-- MORIA8.ID landed on the second disk image.
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
press("D")
assert_line("ds_menu", wait_screen("Pick save drive"),
            "disk setup menu did not appear")
assert_line("ds_program_vol", screen_has("Program: /MORIA8"),
            "program volume summary missing")
assert_line("ds_save_default", screen_has("Save:     (S6,D1)"),
            "default selection is not one-drive on the program unit")
press("2")
assert_line("ds_pick_list", wait_screen("/SAVE1"), "save volume not listed")
assert_line("ds_pick_unit", screen_has("(S6,D2)"),
            "save volume not shown on slot 6 drive 2")
press("2")
assert_line("ds_save_vol", wait_screen("Save:    /SAVE1"),
            "save volume summary did not update")
press("3")
assert_line("ds_init_prompt", wait_screen("Initialize this disk?"),
            "marker init prompt missing")
press("Y")
local back = false
for i = 1, 40 do
    emu.wait(0.5)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then back = true break end
end
assert_line("ds_done", back, "did not return to title after setup")
dump("after_ds_two_drive")
print("SCENARIO DONE")
"""

LUA_DISK_SETUP_SWAP_BODY = r"""
-- Disk Setup, one-drive swap: no second drive, so the save disk is selected
-- by physically swapping and rescanning. Exercises the pick-list rescan, the
-- program-media rejection, the insert-save prompt, marker init, and the
-- program-disk restore prompt. SAVE_IMAGE/GAME_IMAGE substituted by the host.
local flop1 = nil
for tag, img in pairs(manager.machine.images) do
    if string.find(tag, "diskiing:0:525") then flop1 = img end
end
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
press("D")
assert_line("sw_menu", wait_screen("Pick save drive"),
            "disk setup menu did not appear")
press("2")
assert_line("sw_only_game", wait_screen("/MORIA8") and not screen_has("/SAVE1"),
            "pick list should show only the game volume before the swap")
flop1:load("SAVE_IMAGE")
emu.wait(1)
press("R")
assert_line("sw_rescan", wait_screen("/SAVE1"),
            "rescan did not find the swapped save disk")
press("1")
assert_line("sw_save_vol", wait_screen("Save:    /SAVE1"),
            "save volume summary did not update")
-- Done with the game disk re-inserted: program-media rejection must fire.
flop1:load("GAME_IMAGE")
emu.wait(1)
press("3")
assert_line("sw_prog_reject", wait_screen("Program disk cannot hold saves."),
            "program-media rejection missing")
press(" ")
-- While the game disk stays mounted the rejection alternates with the
-- insert prompt, which cancels back to the menu on Q.
assert_line("sw_insert_alt", wait_screen("Insert save disk"),
            "rejection did not alternate to the insert prompt")
press("Q")
assert_line("sw_menu_escape", wait_screen("Pick save drive"),
            "Q did not return to the menu")
-- Done again with the game disk still mounted: same rejection, then swap.
press("3")
assert_line("sw_reject_sticky", wait_screen("Program disk cannot hold saves."),
            "rejection did not persist with the game disk mounted")
press(" ")
assert_line("sw_insert_save", wait_screen("Insert save disk"),
            "insert-save prompt missing")
flop1:load("SAVE_IMAGE")
emu.wait(1)
press(" ")
assert_line("sw_init_prompt", wait_screen("Initialize this disk?"),
            "marker init prompt missing")
press("Y")
assert_line("sw_restore", wait_screen("Insert program disk"),
            "program-disk restore prompt missing")
flop1:load("GAME_IMAGE")
emu.wait(1)
press(" ")
local back = false
for i = 1, 40 do
    emu.wait(0.5)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then back = true break end
end
assert_line("sw_done", back, "did not return to title after swap setup")
dump("after_ds_swap")
print("SCENARIO DONE")
"""
LUA_DISK_SETUP_ADOPT_BODY = r"""
-- Disk Setup, media changed after selection: the configured SAVE1 volume is
-- replaced by a different formatted disk (SAVE2), then by unreadable media.
-- Commodore semantics: the prepare flow adopts the inserted ProDOS volume
-- and offers init; unreadable media gets the init offer whose init fails
-- with the classified detail line. SAVE_IMAGE/SAVE2_IMAGE/BLANK_IMAGE and
-- GAME_IMAGE substituted by the host.
local flop2 = nil
for tag, img in pairs(manager.machine.images) do
    if string.find(tag, "diskiing:1:525") then flop2 = img end
end
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
press("D")
assert_line("ad_menu", wait_screen("Pick save drive"),
            "disk setup menu did not appear")
press("2")
assert_line("ad_pick", wait_screen("/SAVE1"), "SAVE1 not listed")
press("2")
assert_line("ad_save_vol", wait_screen("Save:    /SAVE1"),
            "save volume summary did not update")
-- Swap the selected disk for a different formatted one, then Done.
flop2:load("SAVE2_IMAGE")
emu.wait(1)
press("3")
assert_line("ad_init_offer", wait_screen("Initialize this disk?"),
            "init not offered for the inserted volume")
press("Y")
local back = false
for i = 1, 40 do
    emu.wait(0.5)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then back = true break end
end
assert_line("ad_commit", back, "did not return to title after adopting SAVE2")
-- Phase 2: unreadable media on the save unit. Setup runs again (D), Done
-- with a zeroed disk in drive 2: init is offered, init fails, the
-- classified failure screen shows, and the flow returns to the menu.
press("D")
assert_line("ad_menu2", wait_screen("Pick save drive"),
            "menu did not reappear for phase 2")
assert_line("ad_save_vol2", screen_has("Save:    /SAVE2"),
            "adopted volume missing from the summary")
flop2:load("BLANK_IMAGE")
emu.wait(2)
press("3")
assert_line("ad_init_offer2", wait_screen("Initialize this disk?", 80),
            "init not offered for unreadable media")
press("Y")
assert_line("ad_init_fail", wait_screen("Could not initialize disk.", 80),
            "init failure screen missing for unreadable media")
assert_line("ad_init_detail", screen_has("Check the disk and try again."),
            "generic detail line missing")
press(" ")
assert_line("ad_back_to_menu", wait_screen("Pick save drive"),
            "did not return to the menu after init failure")
-- Phase 3: unreadable media must still be listed/selectable as a drive
-- (Commodore parity); selecting it leads to the same honest init failure.
press("2")
assert_line("ad_np_listed", wait_screen("<not ProDOS>"),
            "unreadable disk not listed in the pick screen")
assert_line("ad_np_unit", screen_has("(S6,D2)"),
            "unreadable disk shown without its unit")
press("2")
press("3")
assert_line("ad_np_offer", wait_screen("Initialize this disk?", 80),
            "init not offered for the selected unreadable drive")
press("Y")
assert_line("ad_np_fail", wait_screen("Could not initialize disk.", 80),
            "init failure screen missing for selected unreadable drive")
press(" ")
assert_line("ad_np_menu", wait_screen("Pick save drive"),
            "did not return to the menu after unreadable init failure")
press("Q")
local home = false
for i = 1, 40 do
    emu.wait(0.5)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then home = true break end
end
assert_line("ad_quit", home, "did not return to title after Q")
dump("after_ds_adopt")
print("SCENARIO DONE")
"""
LUA_IDLE_HELPERS = r"""
-- wait_idle(max_s): true once the CPU has sat in the key-wait loop
-- (input_entropy_tick .. hal_input_get_key, plus hal_sound_update) for eight
-- consecutive 50 ms samples. Cold overlay loads (cold OVL.DEATH from disk, ~2.5 s)
-- and aux-read thunks make fixed sleeps and bank-dependent reads racy.
local idle_cpu = manager.machine.devices[":maincpu"]
local function wait_idle(max_s)
    local streak = 0
    for _ = 1, math.floor(max_s / 0.05) do
        emu.wait(0.05)
        local pc = idle_cpu.state["PC"].value
        if (pc >= IDLE_LO and pc < IDLE_HI) or (pc >= SND_LO and pc <= SND_LO + 1) then
            streak = streak + 1
        else
            streak = 0
        end
        if streak >= 8 then return true end
    end
    return false
end
"""
# inv_seed(slot, fields) / inv_field(slot, k): the 8 inventory fields of one
# slot (id, qty, p1, to_hit, to_dam, to_ac, flags, ego). The arrays are
# contiguous with a stride of TOTAL_INV_SLOTS (34); main RAM, as the CPU
# sees it between commands.
LUA_INV_HELPERS = r"""
local INV = INV_ITEM_ID_ADDR
local INV_STRIDE = INV_QTY_ADDR - INV_ITEM_ID_ADDR
local function inv_seed(slot, f)
    for k = 0, 7 do prog:write_u8(INV + k * INV_STRIDE + slot, f[k + 1]) end
end
local function inv_field(slot, k)
    return prog:read_u8(INV + k * INV_STRIDE + slot)
end
"""

LUA_WEAPON_EXCHANGE_BODY = r"""
-- SHIFT+X (VMS `x`, moria.inc switch_weapon): a cursed primary is refused
-- with no turn; uncursed, the swap takes one turn, moves all 8 fields and
-- reports both slots.
inv_seed(22, {ITEM_SLOT_MACE, 1, 0, 1, 0, 0, 3, ITEM_PAGE_MACE})
inv_seed(33, {ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6})
local turn0 = prog:read_u8(TURN_LO_ADDR)
shift("X")
local refused = wait_screen("You cannot remove it, it is cursed!", 20)
assert_line("exchange_cursed_refused", refused and inv_field(22, 0) == ITEM_SLOT_MACE
            and (inv_field(22, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_MACE
            and inv_field(33, 0) == ITEM_SLOT_DAGGER
            and (inv_field(33, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_DAGGER
            and prog:read_u8(TURN_LO_ADDR) == turn0,
            "refusal message, records or turn wrong")
prog:write_u8(INV + 6 * INV_STRIDE + 22, 2) -- lift the curse
shift("X")
local reported = wait_screen("Primary: Dagger (Defender) (+3,+4)", 20)
wait_idle(20)
assert_line("exchange_report", reported and screen_has("Secondary: Mace (+1,+0)"),
            "report lines missing: " .. rowtext(0) .. " / " .. rowtext(1))
assert_line("exchange_swapped",
            inv_field(22, 0) == ITEM_SLOT_DAGGER and inv_field(22, 3) == 3 and inv_field(22, 7) == (ITEM_PAGE_DAGGER | 6)
            and inv_field(33, 0) == ITEM_SLOT_MACE and inv_field(33, 3) == 1 and inv_field(33, 6) == 2
            and inv_field(33, 7) == ITEM_PAGE_MACE
            and inv_field(32, 0) == ITEM_SLOT_CLOAK and inv_field(31, 0) == 0xFF, "records not exchanged")
assert_line("exchange_one_turn", prog:read_u8(TURN_LO_ADDR) == (turn0 + 1) % 256,
            "turn " .. prog:read_u8(TURN_LO_ADDR) .. " from " .. turn0)
-- A Wand of Stinking Cloud aimed at nothing: the Phase 3 router runs it in
-- the death overlay and must return to the resident caller with no OVL.ITEMS
-- load first (2026-11-06: the BBC build queue's panic; the Apple IIe shares
-- the path). The game goes on: a search takes its turn.
for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
assert_line("aim_idle", wait_idle(20), "game busy before the aim")
inv_seed(0, {ITEM_SLOT_WAND_OF_STINKING_CLOUD, 1, 5, 0, 0, 0, 0, ITEM_PAGE_WAND_OF_STINKING_CLOUD})
press("A")
assert_line("aim_prompt", wait_screen("Aim which wand"), "aim prompt missing")
press("A")
assert_line("aim_direction", wait_screen("Direction?"), "direction prompt missing")
press("L")
emu.wait(0.5)
if screen_has("-more-") then press(" ") emu.wait(0.5) end
-- Missed, or a townsperson was in its path: either way the wand worked.
assert_line("cloud_dissipates", wait_screen("The cloud dissipates.") or screen_has("looks confused"),
            "no miss message: " .. rowtext(0) .. " / " .. rowtext(1))
for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
local turn1 = prog:read_u8(TURN_LO_ADDR)
press("S")
emu.wait(1.0)
assert_line("play_goes_on", in_town() and prog:read_u8(TURN_LO_ADDR) ~= turn1,
            "no turn after the aim: " .. rowtext(0))
-- The VMS Wands of Fire Bolts and Drain Life, MON-031: the death
-- overlay's router runs them in OVL.SPELL through irs_re_compact_call. Aimed
-- at nothing, each takes its turn and play goes on.
for _, w in ipairs({
    {ITEM_WAND_OF_FIRE_BOLTS, ITEM_SLOT_WAND_OF_FIRE_BOLTS, ITEM_PAGE_WAND_OF_FIRE_BOLTS},
    {ITEM_WAND_OF_DRAIN_LIFE, ITEM_SLOT_WAND_OF_DRAIN_LIFE, ITEM_PAGE_WAND_OF_DRAIN_LIFE},
}) do
    local id, slot_lo, page_bit = w[1], w[2], w[3]
    for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
    inv_seed(0, {slot_lo, 1, 5, 0, 0, 0, 0, page_bit})
    local turn_w = prog:read_u8(TURN_LO_ADDR)
    -- Right after the previous wand's overlay swap a quick press can vanish
    -- (2026-11-12: the Drain Life aim's 'A' was lost once): retried, held.
    assert_line("aim_prompt_" .. id, press_until("Aim which wand", "A", 8), "aim prompt missing")
    press_slow("A")
    assert_line("aim_direction_" .. id, wait_screen("Direction?"), "direction prompt missing")
    press_slow("L")
    emu.wait(1.0)
    for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
    assert_line("wand_returns_" .. id, in_town() and prog:read_u8(TURN_LO_ADDR) ~= turn_w
                and inv_field(0, 2) == 4, "wand " .. id .. ": " .. rowtext(0))
end
-- Settle before the next command: a bolt may have slain a townsperson (its
-- messages behind a late -more-), and a quick press right after the wands'
-- overlay swaps was dropped while the drive spun (2026-11-12: the ring's W).
for _ = 1, 8 do
    if screen_has("-more-") then press_slow(" ") end
    emu.wait(0.4)
end
emu.wait(2.0)
-- A Scroll of Recharging on an empty wand, through the '?' list: the spell
-- overlay's picker returns the slot in X, which tramp_restore_spell_overlay's
-- OVL.SPELL reload clobbered, so another slot was recharged, named or
-- "eaten", or a stale ego swapped OVL.ITEMS in under the spell overlay
-- (BBC build queue, 2026-11-12; the Apple IIe shares the trampoline).
inv_seed(0, {ITEM_SLOT_WAND_OF_LIGHTNING, 1, 0, 0, 0, 0, 0, ITEM_PAGE_WAND_OF_LIGHTNING})
inv_seed(1, {ITEM_SLOT_SCROLL_OF_RECHARGING, 1, 0, 0, 0, 0, 0, ITEM_PAGE_SCROLL_OF_RECHARGING})
local turn_r = prog:read_u8(TURN_LO_ADDR)
assert_line("recharge_read_prompt", press_until("Read which scroll", "R", 8), "read prompt missing")
press_slow("A")
assert_line("recharge_prompt", wait_screen("Recharge which item"), "recharge prompt missing: " .. rowtext(0))
shift("/")                                -- '?': SHIFT and the "/  ?" key
assert_line("recharge_list", wait_screen("Inventory"), "no list: " .. rowtext(0))
emu.wait(0.5)
press_slow("A")
assert_line("recharge_glows", wait_screen("glows briefly"), "no recharge message: " .. rowtext(0) .. " / " .. rowtext(1))
for _ = 1, 4 do if screen_has("-more-") then press_slow(" ") end emu.wait(0.3) end
assert_line("recharge_charged", inv_field(0, 0) == ITEM_SLOT_WAND_OF_LIGHTNING
            and (inv_field(0, 7) & ITEM_PAGE_BIT) == ITEM_PAGE_WAND_OF_LIGHTNING
            and inv_field(0, 2) > 0,
            "slot a: " .. inv_field(0, 0) .. " charges " .. inv_field(0, 2))
press_slow("S")
emu.wait(1.0)
assert_line("recharge_play_goes_on", in_town() and prog:read_u8(TURN_LO_ADDR) ~= turn_r,
            "no turn after the recharge: " .. rowtext(0))
for _ = 1, 8 do
    if screen_has("-more-") then press_slow(" ") end
    emu.wait(0.4)
end
emu.wait(2.0)
-- Wearing a ring or amulet rebuilds the equipment flags (player_pflags) at
-- once: on the compact play slot they stayed stale until the next stats
-- rebuild (2026-11-08 review). The Ring of Resist Fire sets
-- PFLAG_RESIST_FIRE ($01); a Ring of Protection worn over it clears it; the
-- Amulet of the Magi sets See Invisible ($08) and Free Action ($10).
local function wear_slot_a(slot_lo, page_bit, what)
    for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
    -- The previous turn (and any cold overlay load) must be over: a W typed
    -- while the game is busy is overwritten by the next key (the one-key
    -- latch), and the stray 'A' then runs the Aim command ("nothing there").
    assert_line(what .. "_idle", wait_idle(20), "game busy before the wear")
    inv_seed(0, {slot_lo, 1, 0, 0, 0, 0, 2, page_bit})
    press("W")
    assert_line(what .. "_wear_prompt", wait_screen("Wear which item"), "wear prompt missing: " .. rowtext(0))
    assert_line(what .. "_prompt_idle", wait_idle(20), "game busy at the wear prompt")
    press("A")
    assert_line(what .. "_worn", wait_screen("You are wearing"), "no wear message: " .. rowtext(0))
    assert_line(what .. "_done_idle", wait_idle(20), "game busy after the wear")
end
-- The Dagger (Defender) wielded since the exchange resists fire and cold
-- itself (MON-027, 2026-11-11): its ego cleared, the rings alone decide.
prog:write_u8(INV + 7 * INV_STRIDE + 22, inv_field(22, 7) & ITEM_PAGE_BIT)
prog:write_u8(PFLAGS_ADDR, 0)
wear_slot_a(ITEM_SLOT_RING_OF_RESIST_FIRE, ITEM_PAGE_RING_OF_RESIST_FIRE, "resist_fire_ring")
assert_line("resist_fire_flag", prog:read_u8(PFLAGS_ADDR) & 0x01 == 0x01, "pflags " .. prog:read_u8(PFLAGS_ADDR))
-- Two ring hands (VMS moria.inc:528, 2026-11-08): the left hand next, then
-- a third ring replaces the left-hand one
wear_slot_a(ITEM_SLOT_RING_OF_RESIST_COLD, ITEM_PAGE_RING_OF_RESIST_COLD, "resist_cold_ring")
assert_line("both_resist_flags", prog:read_u8(PFLAGS_ADDR) & 0x03 == 0x03, "pflags " .. prog:read_u8(PFLAGS_ADDR))
wear_slot_a(ITEM_SLOT_RING_OF_PROTECTION, ITEM_PAGE_RING_OF_PROTECTION, "protection_ring")
assert_line("left_ring_replaced", prog:read_u8(PFLAGS_ADDR) & 0x03 == 0x01, "pflags " .. prog:read_u8(PFLAGS_ADDR))
wear_slot_a(ITEM_SLOT_AMULET_OF_THE_MAGI, ITEM_PAGE_AMULET_OF_THE_MAGI, "magi_amulet")
assert_line("free_action_flag", prog:read_u8(PFLAGS_ADDR) & 0x18 == 0x18, "pflags " .. prog:read_u8(PFLAGS_ADDR))
-- A Golden Crown of the Magi (MON-030; INT +2, ego 14) through this
-- port's own player_adjust_equipment_stat: worn, INT +2 and fire, cold and
-- acid resisted ($23); taken off, INT back.
local PL_INT_CUR = 28
local int0 = prog:read_u8(PLAYER_DATA_ADDR + PL_INT_CUR)
for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
assert_line("magi_crown_idle", wait_idle(20), "game busy before the crown")
inv_seed(0, {ITEM_SLOT_GOLDEN_CROWN, 1, 2, 0, 0, 3, 2, ITEM_PAGE_GOLDEN_CROWN | 14})
press("W")
assert_line("magi_crown_wear_prompt", wait_screen("Wear which item"), "wear prompt missing: " .. rowtext(0))
assert_line("magi_crown_prompt_idle", wait_idle(20), "game busy at the wear prompt")
press("A")
assert_line("magi_crown_worn", wait_screen("You are wearing"), "no wear message: " .. rowtext(0))
assert_line("magi_crown_done_idle", wait_idle(20), "game busy after the wear")
assert_line("magi_crown_int", prog:read_u8(PLAYER_DATA_ADDR + PL_INT_CUR) == int0 + 2,
            "INT " .. prog:read_u8(PLAYER_DATA_ADDR + PL_INT_CUR) .. " from " .. int0)
assert_line("magi_crown_flags", prog:read_u8(PFLAGS_ADDR) & 0x23 == 0x23, "pflags " .. prog:read_u8(PFLAGS_ADDR))
-- Take it off: the equipment letters count the worn slots before the head.
for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
assert_line("magi_crown_off_idle", wait_idle(20), "game busy before the take-off")
local head_letter = 0
for slot = 22, 24 do if inv_field(slot, 0) ~= 0xFF then head_letter = head_letter + 1 end end
press("T")
assert_line("magi_crown_takeoff_prompt", wait_screen("Take off which item"), "take-off prompt missing: " .. rowtext(0))
press(string.char(65 + head_letter))
assert_line("magi_crown_taken_off", wait_screen("You take off"), "no take-off message: " .. rowtext(0))
assert_line("magi_crown_int_restored", prog:read_u8(PLAYER_DATA_ADDR + PL_INT_CUR) == int0,
            "INT " .. prog:read_u8(PLAYER_DATA_ADDR + PL_INT_CUR) .. " from " .. int0)
-- A store buy: the town overlay's copy of the weight-limit body
-- (inv_add_carried) had no rts and ran past OVL.TOWN's end into stale bytes
-- (2026-11-15: every BBC build-queue run's first buy panicked; the Apple IIe
-- shares the body). BRKs past the overlay's end in the window make a run-on
-- stop there. The Weaponsmith's door is (39, 6).
for _ = 1, 4 do if screen_has("-more-") then press(" ") emu.wait(0.3) end end
assert_line("buy_idle", wait_idle(20), "game busy before the store")
local function pack_count()
    local n = 0
    for slot = 0, 21 do if inv_field(slot, 0) ~= 0xFF then n = n + 1 end end
    return n
end
for slot = 0, 21 do inv_seed(slot, {0xFF, 0, 0, 0, 0, 0, 0, 0}) end
prog:write_u8(PLAYER_DATA_ADDR + 43, 0x50)   -- PL_GOLD: 50,000
prog:write_u8(PLAYER_DATA_ADDR + 44, 0xC3)
prog:write_u8(PLAYER_DATA_ADDR + 45, 0x00)
prog:write_u8(PLAYER_X_ADDR, 39)
prog:write_u8(PLAYER_Y_ADDR, 7)
press_slow("K")
assert_line("store_entered", wait_screen("B)uy", 40), "no store: " .. rowtext(0))
assert_line("store_idle", wait_idle(20), "store busy")
for a = OVL_TOWN_END_ADDR, 0xB9FF do prog:write_u8(a, 0x00) end
press_slow("B")
assert_line("buy_prompt", wait_screen("Buy which item"), "buy prompt missing: " .. rowtext(20))
press_slow("A")
-- The first item depends on the seed, which a build's disk timing moves: a
-- dear one is haggled over ("Your offer?"), a cheap one sold at its price
-- ("Buy? (Y/N)"). A 2 gp Iron Shot failed this step when it asked only for
-- an offer (2026-11-16).
local offer, fixed = false, false
for _ = 1, 40 do
    emu.wait(0.5)
    if screen_has("Your offer?") then offer = true break end
    if screen_has("Buy? (Y/N)") then fixed = true break end
end
assert_line("buy_asks", offer or fixed, "no offer or price prompt")
local ask = nil
for r = 0, 23 do
    local n = rowtext(r):match("Asks (%d+) gp") or rowtext(r):match("Price: (%d+) gp")
    if n then ask = n end
end
assert_line("buy_ask_read", ask ~= nil, "no asking price")
if offer then
    for i = 1, #(ask or "") do press_slow(ask:sub(i, i)) end
    press_slow("\r")
else
    press_slow("Y")
end
local bought = false
for _ = 1, 40 do
    emu.wait(0.5)
    if pack_count() == 1 and screen_has("B)uy") and screen_has("Gold: " .. (50000 - tonumber(ask or 0))) then
        bought = true break
    end
end
assert_line("buy_carried", bought, string.format("pc %04X pack %d", idle_cpu.state["PC"].value, pack_count()))
press_slow("Q")
assert_line("buy_left_store", wait_idle(20) and in_town(), "not back in town")
local turn_b = prog:read_u8(TURN_LO_ADDR)
press_slow("S")
emu.wait(1.0)
assert_line("buy_play_goes_on", wait_idle(20) and prog:read_u8(TURN_LO_ADDR) ~= turn_b, "no turn")
dump("after_exchange")
print("SCENARIO DONE")
"""

LUA_REBOOT_SAVE_BODY = r"""
-- Session A of save_reboot_load: chargen, then save slot 1 to the SAVE1
-- volume in drive 2 (same setup flow as save_load). The secondary weapon
-- slot (33) holds a Dagger (+3,+4) (Defender); slot 32 (cloak) & 31 stay empty.
inv_seed(33, {ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6})
local s = keymap["Left Shift"]
local f = findkey("S")
s:set_value(1) emu.wait(0.02)
f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
s:set_value(0)
local prompt_ok = false
local DISK_MODE = 0x0a05
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Initialize this disk?") then
        press_slow("Y")
    elseif screen_has("Select Slot 1-4") then prompt_ok = true break
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    end
end
assert_line("save_slot_prompt", prompt_ok, "save slot prompt did not appear")
press("1")
local started = false
for i = 1, 12 do
    emu.wait(0.5)
    if screen_has("Saving game") then started = true break end
    if screen_has("Overwrite?") then press("Y") end
end
assert_line("saving_msg", started, "save did not start")
local title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then title_ok = true break end
end
assert_line("save_completed", title_ok, "save did not complete")
print("SCENARIO DONE")
"""

LUA_REBOOT_LOAD_BODY = r"""
-- Session B of save_reboot_load: cold boot, then load the session-A save.
-- Regression: title_load_game must not call play-slot code before
-- a2_require_play has loaded the play payload (cold-boot crash).
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
press("L")
local DISK_MODE = 0x0a05
local slots_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Initialize this disk?") then
        press_slow("Y")
    elseif screen_has("Save Slots:") then slots_ok = true break
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    end
end
assert_line("load_slots", slots_ok, "load did not show the slot list")
local name_ok = false
for i = 1, 10 do
    emu.wait(0.3)
    if screen_has("test") then name_ok = true break end
end
assert_line("slot_has_name", name_ok,
            "saved character name missing from slot list")
press("1")
local loaded = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Welcome back to Moria8!") then loaded = true break end
end
assert_line("loaded", loaded, "reboot load did not resume the saved game")
assert_line("stats_restored", screen_has("test") and prog:read_u8(0x3c) == 0,
            "the restored character: name on the status line, race Human (zp_player_race; off the status line since 2026-11-12)")
local sec_ok = inv_field(31, 0) == 0xFF and inv_field(32, 0) == ITEM_SLOT_CLOAK
local expect = {ITEM_SLOT_DAGGER, 1, 0, 3, 4, 0, 2, ITEM_PAGE_DAGGER | 6}
for k = 0, 7 do
    if inv_field(33, k) ~= expect[k + 1] then sec_ok = false end
end
assert_line("secondary_restored", sec_ok, "slot 33/32/31 not restored from the save")
dump("after_load")
print("SCENARIO DONE")
"""
LUA_SLOT_TRACKING_BODY = r"""
-- Save-slot tracking: save slot 2, return to title, load slot 2, then save
-- again — the in-game save slot menu must mark the loaded slot with '*'.
-- Regression: save_slot_index must live outside the OVL.STORAGE window or
-- the marker is forgotten across the overlay swap.
local s = keymap["Left Shift"]
local f = findkey("S")
local function shift_s()
    s:set_value(1) emu.wait(0.02)
    f:set_value(1) emu.wait(0.03) f:set_value(0) emu.wait(0.02)
    s:set_value(0) emu.wait(0.12)
end
local DISK_MODE = 0x0a05
local function drive_setup_to_slots()
    for i = 1, 90 do
        emu.wait(0.5)
        if screen_has("R) Rescan") then
            press_slow("2")
        elseif screen_has("Initialize this disk?") then
            press_slow("Y")
        elseif screen_has("Select Slot 1-4") then return true
        elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
            if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
        end
    end
    return false
end
shift_s()
assert_line("st_slot_prompt", drive_setup_to_slots(),
            "save slot prompt did not appear")
press("2")
local title_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then title_ok = true break end
end
assert_line("st_saved", title_ok, "save to slot 2 did not complete")
press("L")
local slots_ok = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Save Slots:") then slots_ok = true break end
end
assert_line("st_load_slots", slots_ok, "load did not show the slot list")
press("2")
local loaded = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Welcome back to Moria8!") then loaded = true break end
end
assert_line("st_loaded", loaded, "load from slot 2 did not resume")
-- Descend to dungeon level 1: overlay and tier loads evict OVL.STORAGE from
-- the window. The loaded-slot marker must still survive to the next save.
local descended = false
for i = 1, 10 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if screen_has("DL:1") then descended = true break end
end
assert_line("st_descended", descended, "did not descend after load")
shift_s()
local marked = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Select Slot 1-4") then
        marked = screen_has("2) *")
        break
    end
end
assert_line("st_marker", marked,
            "loaded slot not marked with '*' in the save menu")
press("2")
local saved2 = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("Overwrite?") then press("Y") end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then saved2 = true break end
end
assert_line("st_resaved", saved2, "re-save to slot 2 did not complete")
dump("after_slot_tracking")
print("SCENARIO DONE")
"""


def _chargen_body(class_key: str) -> str:
    return LUA_HELPERS + LUA_CHARGEN.replace("CLASS_KEY", class_key)


def priest_pray_lua() -> str:
    return _chargen_body("C") + LUA_PRIEST_PRAY_BODY


def priest_map_area_lua() -> str:
    return (_chargen_body("C") + LUA_MAP_AREA_BODY
            ).replace("PLAYER_DATA_ADDR", hex(_sym_addr("player_data"))
            ).replace("INV_ITEM_ID_ADDR", hex(_sym_addr("inv_item_id"))
            ).replace("INV_QTY_ADDR", hex(_sym_addr("inv_qty")))


def help_overlay_lua() -> str:
    title_check = r"""
for i = 1, 300 do
    emu.wait(0.1)
    if screen_has("N)ew") then break end
end
local game_drive = nil
for _, image in pairs(manager.machine.images) do
    if image.filename == "GAME_IMAGE" then game_drive = image end
end
assert_line("legal_game_drive", game_drive ~= nil, "program drive not found")
assert_line("legal_mount_save", game_drive:load("SAVE_IMAGE") == nil, "save disk did not mount")
legal_press("A")
for i = 1, 100 do
    if screen_has("Insert program disk") then break end
    emu.wait(0.1)
end
assert_line("legal_load_prompt", screen_has("Insert program disk"), "optional overlay did not prompt")
legal_press(string.char(27))
for i = 1, 100 do
    if screen_has("N)ew") then break end
    emu.wait(0.1)
end
assert_line("legal_load_cancel", screen_has("N)ew"), "Escape did not cancel optional overlay")
legal_press("A")
for i = 1, 100 do
    if screen_has("Insert program disk") then break end
    emu.wait(0.1)
end
assert_line("legal_title_retry_prompt", screen_has("Insert program disk"), "retry prompt absent")
local title_saved = {}
for i = 0, 141 do title_saved[i] = prog:read_u8(LEGAL_SAVE_ADDR + i) end
assert_line("legal_restore_program", game_drive:load("GAME_IMAGE") == nil, "program disk did not mount")
legal_press(" ")
for i = 1, 100 do
    if screen_has("License & Source") then break end
    emu.wait(0.1)
end
assert_line("legal_title_entry", screen_has("License & Source"), "title A did not open legal viewer")
local title_stable = true
for i = 0, 141 do
    if i ~= 0x17 and title_saved[i] ~= prog:read_u8(LEGAL_SAVE_ADDR + i) then title_stable = false end
end
assert_line("legal_successful_retry_snapshot", title_stable, "successful retry replaced snapshot")
legal_press("Q")
for i = 1, 100 do
    emu.wait(0.2)
    if screen_has("N)ew") then break end
end
assert_line("legal_title_return", screen_has("N)ew"), "legal viewer did not return to title")
"""
    ready = (LUA_LEGAL_INPUT_HELPER
             .replace("LEGAL_KEY_WAIT_START", hex(_sym_addr("input_get_key")))
             .replace("LEGAL_KEY_WAIT_END", hex(_sym_addr("input_wait_release"))))
    return (LUA_HELPERS + ready + title_check.replace("LEGAL_SAVE_ADDR", hex(_sym_addr("legal_zp_save"))) + LUA_CHARGEN.replace("CLASS_KEY", "A")
            + LUA_HELP_BODY.replace("LEGAL_NOTICE_ADDR", hex(_sym_addr("legal_notice_filename")))
                           .replace("LEGAL_OPENED_ADDR", hex(_sym_addr("legal_opened")))
                           .replace("LEGAL_SAVE_ADDR", hex(_sym_addr("legal_zp_save")))
                           .replace("LEGAL_CANCEL_START", hex(_sym_addr("legal_cancel_restore")))
                           .replace("LEGAL_CANCEL_END", hex(_sym_addr("legal_cancel_return"))))


def wizard_flow_lua() -> str:
    return _chargen_body("A") + LUA_WIZARD_BODY


def wizard_summon_town_lua() -> str:
    body = (LUA_WIZARD_SUMMON_TOWN_BODY
            .replace("MONSTER_TABLE_ADDR", hex(_sym_addr("monster_table")))
            .replace("CR_DISPLAY_ADDR", hex(_sym_addr("cr_display")))
            .replace("CR_NAME_HI_ADDR", hex(_sym_addr("cr_name_hi")))
            .replace("PLAYER_X_ADDR", hex(_sym_addr("zp_player_x")))
            .replace("PLAYER_Y_ADDR", hex(_sym_addr("zp_player_y"))))
    return _chargen_body("A") + body



def _balrog_symbols(body: str) -> str:
    return (body
            .replace("MONSTER_TABLE_ADDR", hex(_sym_addr("monster_table")))
            .replace("CR_LEVEL_ADDR", hex(_sym_addr("cr_level")))
            .replace("CAT_SLOT_ID_LO_ADDR", hex(_sym_addr("cat_slot_id_lo")))
            .replace("CAT_SLOT_ID_HI_ADDR", hex(_sym_addr("cat_slot_id_hi")))
            .replace("BALROG_ID_LO", str(_catalog_const("CATALOG_BALROG_ID") & 0xFF))
            .replace("BALROG_ID_HI", str(_catalog_const("CATALOG_BALROG_ID") >> 8))
            .replace("PLAYER_X_ADDR", hex(_sym_addr("zp_player_x")))
            .replace("PLAYER_Y_ADDR", hex(_sym_addr("zp_player_y")))
            .replace("GAME_FLAGS_ADDR", hex(_sym_addr("zp_game_flags")))
            .replace("PLAYER_DATA_ADDR", hex(_sym_addr("player_data")))
            .replace("CMB_TYPE_ADDR", hex(_sym_addr("cmb_type")))
            .replace("MSGFLAGS_ADDR", hex(_sym_addr("zp_msg_flags")))
            .replace("DLVL_ADDR", hex(_sym_addr("zp_player_dlvl")))
            .replace("BUSY_ADDR", hex(_sym_addr("generation_busy_active_api"))))





def balrog_victory_lua() -> str:
    return _chargen_body("A") + _balrog_symbols(LUA_BALROG_BODY)


def quaff_p3_lua() -> str:
    return (
        _chargen_body("A") + _idle_helpers() + _inv_helpers() + LUA_QUAFF_P3_BODY
    ).replace("PLAYER_DATA_ADDR", hex(_sym_addr("player_data"))).replace(
        "HP_LO_ADDR", hex(_sym_addr("zp_player_hp_lo"))
    ).replace("POISON_ADDR", hex(_sym_addr("zp_eff_poison")))


def _catalog_const(name: str) -> int:
    return catalog_lore.const(name)


LUA_CATALOG_SPAWN_BODY = r"""
-- The monster catalog (2026-11-05): DL1 holds VMS's population (198x66, no
-- area scale), every live monster's species slot is loaded from the catalog
-- (its level and its name in the main-RAM pool match the catalog's), and from
-- DL50 one awake Evil Iggy or Balrog joins the level (VMS place_win_monster).
local descended = false
for i = 1, 12 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if prog:read_u8(DLVL_ADDR) == 1 then descended = true break end
end
assert_line("descended", descended, "zp_player_dlvl never reached 1")
assert_line("gen_settled", wait_generation(120), "DL1 generation never settled")
prog:write_u8(0xc002, 0)
prog:write_u8(0xc004, 0)

local LEVELS = {CAT_LEVELS}
local NAMES = {CAT_NAMES}
local mt = MONSTER_TABLE_ADDR
local function slot_id(t)
    return prog:read_u8(CAT_SLOT_ID_LO_ADDR + t) + prog:read_u8(CAT_SLOT_ID_HI_ADDR + t) * 256
end
local count, types = 0, {}
for i = 0, 31 do
    local t = prog:read_u8(mt + i * 12 + 2)
    if t ~= 0xff then count = count + 1 types[t] = true end
end
assert_line("cat_population", count >= 15, count .. " monsters (VMS 17-24 at DL1)")
local loaded, fields, names, low, detail = true, true, true, false, ""
for t, _ in pairs(types) do
    if t >= 32 or prog:read_u8(CAT_SLOT_ID_HI_ADDR + t) == 0xff then
        loaded = false
        detail = "type " .. t .. " has no catalog species"
    else
        local cid = slot_id(t)
        if LEVELS[cid + 1] < 8 then low = true end
        if prog:read_u8(CR_LEVEL_ADDR + t) ~= LEVELS[cid + 1] then
            fields = false
            detail = "slot " .. t .. " id " .. cid .. " level " .. prog:read_u8(CR_LEVEL_ADDR + t)
        end
        local ptr = prog:read_u8(CR_NAME_LO_ADDR + t) + prog:read_u8(CR_NAME_HI_ADDR + t) * 256
        local want = NAMES[cid + 1]
        for k = 1, #want do
            if prog:read_u8(ptr + k - 1) ~= want[k] then
                names = false
                detail = "slot " .. t .. " id " .. cid .. " name byte " .. k
            end
        end
    end
end
assert_line("cat_slots_loaded", loaded, detail)
assert_line("cat_fields", fields, detail)
assert_line("cat_names", names, detail)
assert_line("cat_low_levels", low, "no creature below level 8 on DL1")

wizard_menu_open()
press_until("DLVL", "L")
press("5") press("0") press("\r")
wait_generation(120)
prog:write_u8(0xc002, 0)
prog:write_u8(0xc004, 0)
assert_line("cat_dl50", prog:read_u8(DLVL_ADDR) == 50, "wizard jump missed DL50")
local winners, awake = 0, false
for i = 0, 31 do
    local b = mt + i * 12
    local t = prog:read_u8(b + 2)
    if t < 32 then
        local cid = slot_id(t)
        if cid == IGGY_ID or cid == BALROG_ID then
            winners = winners + 1
            awake = (prog:read_u8(b + 5) & 0x01) == 1 and prog:read_u8(b + 7) == 0
        end
    end
end
assert_line("cat_win_creature", winners == 1, winners .. " win creatures on DL50")
assert_line("cat_win_awake", awake, "the win creature is asleep or unaware")
dump("after_catalog")
print("SCENARIO DONE")
"""


def catalog_spawn_lua() -> str:
    count = catalog_lore.const("CATALOG_COUNT")
    levels = catalog_lore.field("cat_cr_level")
    names = [catalog_lore.name(cid) + [0] for cid in range(count)]
    body = (LUA_CATALOG_SPAWN_BODY
            .replace("{CAT_LEVELS}", "{" + ",".join(map(str, levels)) + "}")
            .replace("{CAT_NAMES}", "{" + ",".join("{" + ",".join(map(str, n)) + "}" for n in names) + "}")
            .replace("MONSTER_TABLE_ADDR", hex(_sym_addr("monster_table")))
            .replace("CAT_SLOT_ID_LO_ADDR", hex(_sym_addr("cat_slot_id_lo")))
            .replace("CAT_SLOT_ID_HI_ADDR", hex(_sym_addr("cat_slot_id_hi")))
            .replace("CR_LEVEL_ADDR", hex(_sym_addr("cr_level")))
            .replace("CR_NAME_LO_ADDR", hex(_sym_addr("cr_name_lo")))
            .replace("CR_NAME_HI_ADDR", hex(_sym_addr("cr_name_hi")))
            .replace("DLVL_ADDR", hex(_sym_addr("zp_player_dlvl")))
            .replace("IGGY_ID", str(catalog_lore.const("CATALOG_IGGY_ID")))
            .replace("BALROG_ID", str(catalog_lore.const("CATALOG_BALROG_ID"))))
    return _chargen_body("A") + body


def _sym_addr(name: str) -> int:
    for line in (ROOT / "build" / "apple2" / "main.vs").read_text().splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[0] == "al" and parts[2] == "." + name:
            return int(parts[1][2:], 16)
    raise KeyError(name)


def deep_objdet_lua() -> str:
    return _chargen_body("A") + LUA_DEEP_OBJDET_BODY


def scroll_objdet_lua() -> str:
    return _chargen_body("A") + LUA_SCROLL_OBJDET_BODY


def scroll_map_lua() -> str:
    return _chargen_body("A") + LUA_SCROLL_MAP_BODY


def _idle_helpers() -> str:
    return (LUA_IDLE_HELPERS
            .replace("IDLE_LO", hex(_sym_addr("input_entropy_tick")))
            .replace("IDLE_HI", hex(_sym_addr("hal_input_get_key") + 0x10))
            .replace("SND_LO", hex(_sym_addr("hal_sound_update"))))


def scroll_rune_lua() -> str:
    body = LUA_SCROLL_RUNE_BODY.replace("GLYPHADDR", hex(_sym_addr("glyph_active")))
    return _chargen_body("A") + _idle_helpers() + body


def dungeon_descend_lua() -> str:
    return _chargen_body("A") + LUA_DUNGEON_BODY


def death_flow_lua() -> str:
    return _chargen_body("A") + (LUA_DEATH_BODY
                                 .replace("HP_LO_ADDR", hex(_sym_addr("zp_player_hp_lo")))
                                 .replace("HP_HI_ADDR", hex(_sym_addr("zp_player_hp_hi")))
                                 .replace("POISON_ADDR", hex(_sym_addr("zp_eff_poison"))))


def _inv_helpers() -> str:
    return (LUA_INV_HELPERS
            .replace("INV_ITEM_ID_ADDR", hex(_sym_addr("inv_item_id")))
            .replace("INV_QTY_ADDR", hex(_sym_addr("inv_qty"))))


def weapon_exchange_lua() -> str:
    return (_chargen_body("A") + _idle_helpers() + _inv_helpers() + LUA_WEAPON_EXCHANGE_BODY
            ).replace("TURN_LO_ADDR", hex(_sym_addr("zp_turn_lo"))).replace(
            "PFLAGS_ADDR", hex(_sym_addr("player_pflags"))).replace(
            "PLAYER_DATA_ADDR", hex(_sym_addr("player_data"))).replace(
            "PLAYER_X_ADDR", hex(_sym_addr("zp_player_x"))).replace(
            "PLAYER_Y_ADDR", hex(_sym_addr("zp_player_y"))).replace(
            "OVL_TOWN_END_ADDR", hex(_sym_addr("ovl_town_end")))


def save_load_lua() -> str:
    return _chargen_body("A") + LUA_SAVE_LOAD_BODY


def _apple2_v2_fixture_upgrade_lua() -> tuple[str, dict]:
    exp, _ = check_save_schema.read_v2_fixture("apple2", ROOT)
    _, inv_check_lua = check_save_schema.v2_fixture_lua_check_block(
        "apple2", inv_fn="inv_field", label="v2_fixture_invariants", include_diag=True, repo_root=ROOT
    )
    body = f"""
local PLAYER_DATA_ADDR = {hex(_sym_addr("player_data"))}
local MONSTER_TABLE_ADDR = {hex(_sym_addr("monster_table"))}

for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
prog:write_u8(MONSTER_TABLE_ADDR + 384 + 2, 0x77)
press("L")
local DISK_MODE = 0x0a05
local slots_ok = false
for i = 1, 90 do
    emu.wait(0.5)
    if screen_has("R) Rescan") then
        press_slow("2")
    elseif screen_has("Save Slots:") then
        slots_ok = true
        break
    elseif screen_has("Pick save drive") and prog:read_u8(DISK_MODE) == 0 then
        if screen_has("/SAVE1") then press_slow("3") else press_slow("2") end
    end
end
assert_line("v2_fixture_load_slots", slots_ok, "V2 fixture load did not show Save Slots")
press("1")
local loaded = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Welcome back to Moria8!") and in_town() then loaded = true break end
end
assert_line("v2_fixture_loaded", loaded, "archived V2 fixture did not resume")
{inv_check_lua}

local tail_ok = true
for i = 0, 191 do
    if prog:read_u8(MONSTER_TABLE_ADDR + 384 + i) ~= 0xFF then tail_ok = false break end
end
assert_line("v2_fixture_monster_tail_padded", tail_ok, "slots 32..47 not padded $FF")

local flop2 = nil
for tag, img in pairs(manager.machine.images) do
    if string.find(tag, "diskiing:1:525") then flop2 = img end
end
shift("S")
local sp_ok = false
for i = 1, 40 do
    emu.wait(0.5)
    if screen_has("Select Slot 1-4") then sp_ok = true break end
end
assert_line("v2_fixture_resave_slots", sp_ok, "re-save slot prompt missing")
press("1")
local title_ok = false
local overwrite_sent = false
for i = 1, 90 do
    emu.wait(0.5)
    if not overwrite_sent and screen_has("Overwrite?") then
        overwrite_sent = true
        press("Y")
    end
    if screen_has("-more-") then press(" ") end
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then title_ok = true break end
end
assert_line("v2_fixture_resaved_title", title_ok, "re-save did not return to title")
if flop2 ~= nil then flop2:unload() end
print("SCENARIO DONE")
manager.machine:exit()
"""
    lua = (LUA_HELPERS + _inv_helpers() + body).replace(
        "MENU_PAREN_OFF", str(MENU_PAREN_OFF)
    )
    return lua, exp


def _run_apple2_v2_fixture_upgrade(args: argparse.Namespace) -> str:
    lua_v2, exp = _apple2_v2_fixture_upgrade_lua()
    SAVE_IMAGE.unlink(missing_ok=True)
    mk = subprocess.run([str(AC_BIN), "-pro140", str(SAVE_IMAGE), "SAVE1"], capture_output=True, text=True)
    if mk.returncode != 0:
        raise RuntimeError(f"could not create SAVE1 for V2 fixture: {mk.stderr}")
    put_id = subprocess.run(
        [str(AC_BIN), "-p", str(SAVE_IMAGE), "MORIA8.ID", "bin", "0x0000"],
        input=b"M8SAVE",
        capture_output=True,
    )
    if put_id.returncode != 0:
        raise RuntimeError(f"could not write MORIA8.ID: {put_id.stderr!r}")
    v2_bytes = (ROOT / "tests" / "fixtures" / "save_v2" / exp["file"]).read_bytes()
    put_sav = subprocess.run(
        [str(AC_BIN), "-p", str(SAVE_IMAGE), "THE.GAME", "bin", "0x0000"],
        input=v2_bytes,
        capture_output=True,
    )
    if put_sav.returncode != 0:
        raise RuntimeError(f"could not write THE.GAME V2 fixture: {put_sav.stderr!r}")

    out = _run_mame(args, lua_v2, True)
    get_res = subprocess.run([str(AC_BIN), "-g", str(SAVE_IMAGE), "THE.GAME"], capture_output=True)
    if get_res.returncode != 0:
        out += f"\nASSERT v2_fixture_upgraded_to_v3 FAIL ac -g failed\n"
    else:
        with tempfile.NamedTemporaryFile(delete=False) as tf:
            tf.write(get_res.stdout)
            tf_path = Path(tf.name)
        try:
            schema = json.loads((ROOT / "data" / "save_schema.json").read_text(encoding="utf-8"))
            errs = check_save_schema.verify_upgraded_v3_save("apple2", tf_path, schema, ROOT)
            if errs:
                out += f"\nASSERT v2_fixture_upgraded_to_v3 FAIL {'; '.join(errs)}\n"
            else:
                out += "\nASSERT v2_fixture_upgraded_to_v3 PASS\n"
        finally:
            tf_path.unlink(missing_ok=True)
    return out


def save_negative_lua() -> str:
    return (_chargen_body("A") + LUA_SAVE_NEGATIVE_BODY).replace(
        "MONSTER_TABLE_ADDR", hex(_sym_addr("monster_table"))
    )


def mage_list_lua() -> str:
    return (_chargen_body("B") + _idle_helpers() + _inv_helpers() + LUA_MAGE_LIST_BODY
            ).replace("TURN_LO_ADDR", hex(_sym_addr("zp_turn_lo")))


def disk_setup_two_drive_lua() -> str:
    return LUA_HELPERS + LUA_DISK_SETUP_TWO_DRIVE_BODY


def disk_setup_swap_lua() -> str:
    return (LUA_HELPERS + LUA_DISK_SETUP_SWAP_BODY)


def disk_setup_adopt_lua() -> str:
    return (LUA_HELPERS + LUA_DISK_SETUP_ADOPT_BODY)


def save_slot_tracking_lua() -> str:
    return _chargen_body("A") + LUA_SLOT_TRACKING_BODY


def aux_lc_spike_lua() -> str:
    """Build MAME apple2ee ALTZP=1 Aux LC ($D000-$FFF9) + A2.CATEXT + PAK post-check script."""
    igk_call = _sym_addr("igk_sound_call")
    snd_upd = _sym_addr("input_sound_update")
    xfer = _sym_addr("a2_aux_lc_bounce_xfer")
    fetch_ext = _sym_addr("catalog_fetch_ext")
    cat_id_lo_addr = _sym_addr("cat_id_lo")
    cat_id_hi_addr = _sym_addr("cat_id_hi")
    cat_ext_rec_addr = _sym_addr("cat_ext_record")
    nmi_rti = _sym_addr("a2_aux_nmi_rti")
    rst_stub = _sym_addr("a2_aux_reset_stub")
    bounce = 0x02E0
    arg_bank = 0x02F1
    arg_dir = 0x02F3
    # Match snd_upd's low byte inside free Title-Menu play-slot RAM ($8800-$9FFF,
    # above save_lc_base $8600-$86FF) so patching only igk_call+2 is 100% atomic
    # and can never dispatch a torn JSR target if emu.wait stops mid-instruction.
    drv_base = 0x8800 | (snd_upd & 0xFF)
    out_base = 0x8400
    ext_out_base = 0x8500
    save_lc_base = 0x8600
    sample_ids = (0, 32, 136, 256, 278)
    catext_raw = build_catalog.ext_row_major_bytes(
        build_catalog.load_spec()["creatures"]
    )

    code = bytearray()

    def w16(v: int) -> None:
        code.extend((v & 0xFF, (v >> 8) & 0xFF))

    def lda(imm: int) -> None:
        code.extend((0xA9, imm & 0xFF))

    def lda_abs(addr: int) -> None:
        code.append(0xAD)
        w16(addr)

    def sta_abs(addr: int) -> None:
        code.append(0x8D)
        w16(addr)

    def jsr_abs(addr: int) -> None:
        code.append(0x20)
        w16(addr)

    def snap_zp_stk(zp_page: int, stk_page: int) -> None:
        code.extend((0xA2, 0x00))  # ldx #0
        code.extend((0xBD, 0x00, 0x00))
        code.extend((0x9D, 0x00, zp_page))
        code.extend((0xBD, 0x00, 0x01))
        code.extend((0x9D, 0x00, stk_page))
        code.extend((0xE8, 0xD0, 0xF1))  # inx; bne -15

    def fill_xor(seed: int) -> None:
        code.extend((0xA2, 0x0F, 0x8A, 0x49, seed, 0x9D, bounce & 0xFF, bounce >> 8, 0xCA, 0x10, 0xF7))

    def zero_bounce(count: int) -> None:
        code.extend((0xA2, count - 1, 0xA9, 0x00, 0x9D, bounce & 0xFF, bounce >> 8, 0xCA, 0x10, 0xFA))

    def copy_bounce(dst: int, count: int) -> None:
        code.extend((0xA2, count - 1, 0xBD, bounce & 0xFF, bounce >> 8, 0x9D, dst & 0xFF, dst >> 8, 0xCA, 0x10, 0xF7))

    def load_bounce(src: int, count: int) -> None:
        code.extend((0xA2, count - 1, 0xBD, src & 0xFF, src >> 8, 0x9D, bounce & 0xFF, bounce >> 8, 0xCA, 0x10, 0xF7))

    def copy_mem(src: int, dst: int, count: int) -> None:
        code.extend((0xA2, count - 1, 0xBD, src & 0xFF, src >> 8, 0x9D, dst & 0xFF, dst >> 8, 0xCA, 0x10, 0xF7))

    def call_xfer(bank: int, direction: int, count: int, addr: int) -> None:
        lda(bank)
        sta_abs(arg_bank)
        lda(direction)
        sta_abs(arg_dir)
        lda(count)
        code.extend((0xA2, addr & 0xFF, 0xA0, (addr >> 8) & 0xFF, 0x20))
        w16(xfer)

    # Restore original jsr target high byte immediately so driver executes once
    # (low byte at igk_call+1 already equals snd_upd & 0xFF == drv_base & 0xFF).
    lda(snd_upd >> 8)
    sta_abs(igk_call + 2)

    lda_abs(0xC011); sta_abs(out_base + 0x60)
    lda_abs(0xC012); sta_abs(out_base + 0x61)
    lda_abs(0xC016); sta_abs(out_base + 0x62)
    code.append(0xBA)  # tsx
    code.extend((0x8E, 0x63, out_base >> 8))  # stx out_base+0x63
    snap_zp_stk(0x80, 0x81)

    zero_bounce(6)
    call_xfer(0x00, 0x00, 6, 0xFFFA)
    copy_bounce(out_base + 0x00, 6)

    # 1. Verify boot-preloaded Aux LC Bank 2 $D000-$D8B7 (A2.CATEXT) and
    #    production catalog_fetch_ext -> cat_ext_record[0..7] (ZP-free under guard!).
    zero_bounce(16); call_xfer(0x00, 0x00, 16, 0xD000); copy_bounce(ext_out_base + 0x00, 16)
    zero_bounce(8);  call_xfer(0x00, 0x00, 8,  0xD8B0); copy_bounce(ext_out_base + 0x10, 8)
    for idx, cid in enumerate(sample_ids):
        lda(cid & 0xFF); sta_abs(cat_id_lo_addr)
        lda(cid >> 8);   sta_abs(cat_id_hi_addr)
        jsr_abs(fetch_ext)
        copy_mem(cat_ext_rec_addr, ext_out_base + 0x20 + idx * 8, 8)

    # Save preloaded 16 B at Bank 1 $D000, Bank 2 $D000, and High $E000 before spike writes.
    call_xfer(0x08, 0x00, 16, 0xD000); copy_bounce(save_lc_base + 0x00, 16)
    call_xfer(0x00, 0x00, 16, 0xD000); copy_bounce(save_lc_base + 0x10, 16)
    call_xfer(0x00, 0x00, 16, 0xE000); copy_bounce(save_lc_base + 0x20, 16)

    fill_xor(0xB1); call_xfer(0x08, 0x01, 16, 0xD000)  # Aux LC Bank 1 $D000
    fill_xor(0xD2); call_xfer(0x00, 0x01, 16, 0xD000)  # Aux LC Bank 2 $D000
    fill_xor(0xE5); call_xfer(0x00, 0x01, 16, 0xE000)  # Aux LC $E000
    fill_xor(0xF9); call_xfer(0x00, 0x01, 16, 0xFFE9)  # Aux LC $FFE9-$FFF8

    zero_bounce(16); call_xfer(0x08, 0x00, 16, 0xD000); copy_bounce(out_base + 0x10, 16)
    zero_bounce(16); call_xfer(0x00, 0x00, 16, 0xD000); copy_bounce(out_base + 0x20, 16)
    zero_bounce(16); call_xfer(0x08, 0x00, 16, 0xE000); copy_bounce(out_base + 0x30, 16)
    zero_bounce(16); call_xfer(0x00, 0x00, 16, 0xFFE9); copy_bounce(out_base + 0x40, 16)
    zero_bounce(6);  call_xfer(0x00, 0x00, 6,  0xFFFA); copy_bounce(out_base + 0x50, 6)

    # Restore preloaded 16 B at Bank 1 $D000, Bank 2 $D000, and High $E000.
    load_bounce(save_lc_base + 0x00, 16); call_xfer(0x08, 0x01, 16, 0xD000)
    load_bounce(save_lc_base + 0x10, 16); call_xfer(0x00, 0x01, 16, 0xD000)
    load_bounce(save_lc_base + 0x20, 16); call_xfer(0x00, 0x01, 16, 0xE000)

    code.append(0xBA)  # tsx
    code.extend((0x8E, 0x64, out_base >> 8))  # stx out_base+0x64
    lda_abs(0xC011); sta_abs(out_base + 0x65)
    lda_abs(0xC012); sta_abs(out_base + 0x66)
    lda_abs(0xC016); sta_abs(out_base + 0x67)
    snap_zp_stk(0x82, 0x83)

    lda(0xA5)
    sta_abs(out_base + 0xFF)
    code.append(0x4C)
    w16(snd_upd)

    assert drv_base + len(code) <= 0xA000, f"aux_lc_spike driver too large: {len(code)}"
    bytes_lua = ", ".join(f"0x{b:02X}" for b in code)
    vec_expected = (
        nmi_rti & 0xFF, nmi_rti >> 8,
        rst_stub & 0xFF, rst_stub >> 8,
        nmi_rti & 0xFF, nmi_rti >> 8,
    )
    vec_lua = ", ".join(f"0x{b:02X}" for b in vec_expected)
    catext_head_lua = ", ".join(f"0x{b:02X}" for b in catext_raw[:16])
    catext_tail_lua = ", ".join(f"0x{b:02X}" for b in catext_raw[278 * 8 : 279 * 8])
    fetch_samples_bytes = b"".join(catext_raw[cid * 8 : (cid + 1) * 8] for cid in sample_ids)
    fetch_samples_lua = ", ".join(f"0x{b:02X}" for b in fetch_samples_bytes)

    body = f"""
for i = 1, 300 do
    emu.wait(0.1)
    if prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9 then break end
end
assert_line("lc_title_ready", prog:read_u8(0x550 + MENU_PAREN_OFF) == 0xA9,
            "title menu did not appear")

-- Fill Aux ZP ($0000-$00FF) and Aux Stack ($0100-$01FF) with deterministic guards.
local aux_guard = {{}}
for a = 0x0000, 0x01FF do
    local g = ((a * 37) ~ 0x5A) & 0xFF
    aux_guard[a] = g
    aux:write(a, g)
end

for a = 0x{out_base:04X}, 0x{ext_out_base + 0xFF:04X} do
    prog:write_u8(a, 0x00)
end
local drv = {{{bytes_lua}}}
for i, b in ipairs(drv) do
    prog:write_u8(0x{drv_base:04X} + i - 1, b)
end
assert_line("lc_pre_altzp_off", (prog:read_u8(0xC016) & 0x80) == 0,
            "RDALTZP unexpectedly active at title")
prog:write_u8(0x{igk_call + 2:04X}, 0x{drv_base >> 8:02X})

local done = false
for i = 1, 80 do
    emu.wait(0.05)
    if prog:read_u8(0x{out_base + 0xFF:04X}) == 0xA5 then done = true break end
end
assert_line("lc_driver_ran", done, "6502 Aux LC driver did not complete")

local function hex_slice(base, n)
    local s = ""
    for i = 0, n - 1 do s = s .. string.format("%02X", prog:read_u8(base + i)) end
    return s
end

local vec_exp = {{{vec_lua}}}
local vec_init_ok, vec_post_ok = true, true
for i = 1, 6 do
    if prog:read_u8(0x{out_base:04X} + i - 1) ~= vec_exp[i] then vec_init_ok = false end
    if prog:read_u8(0x{out_base + 0x50:04X} + i - 1) ~= vec_exp[i] then vec_post_ok = false end
end
assert_line("lc_aux_vectors_boot", vec_init_ok,
            "got " .. hex_slice(0x{out_base:04X}, 6) .. " exp " .. string.format("%02X%02X%02X%02X%02X%02X", table.unpack(vec_exp)))
assert_line("lc_aux_vectors_post", vec_post_ok, "got " .. hex_slice(0x{out_base + 0x50:04X}, 6))

local catext_head_exp = {{{catext_head_lua}}}
local catext_tail_exp = {{{catext_tail_lua}}}
local fetch_exp = {{{fetch_samples_lua}}}
local catext_head_ok, catext_tail_ok, fetch_ext_ok = true, true, true
for i = 1, 16 do
    if prog:read_u8(0x{ext_out_base:04X} + i - 1) ~= catext_head_exp[i] then catext_head_ok = false end
end
for i = 1, 8 do
    if prog:read_u8(0x{ext_out_base + 0x10:04X} + i - 1) ~= catext_tail_exp[i] then catext_tail_ok = false end
end
for i = 1, 40 do
    if prog:read_u8(0x{ext_out_base + 0x20:04X} + i - 1) ~= fetch_exp[i] then fetch_ext_ok = false end
end
assert_line("lc_catext_bank2_d000_head", catext_head_ok, "got " .. hex_slice(0x{ext_out_base:04X}, 16))
assert_line("lc_catext_bank2_d8b0_balrog", catext_tail_ok, "got " .. hex_slice(0x{ext_out_base + 0x10:04X}, 8))
assert_line("lc_catalog_fetch_ext_samples", fetch_ext_ok, "got " .. hex_slice(0x{ext_out_base + 0x20:04X}, 40))

local b1_ok, b2_ok, e0_ok, top_ok = true, true, true, true
for i = 0, 15 do
    if prog:read_u8(0x{out_base + 0x10:04X} + i) ~= (0xB1 ~ i) then b1_ok = false end
    if prog:read_u8(0x{out_base + 0x20:04X} + i) ~= (0xD2 ~ i) then b2_ok = false end
    if prog:read_u8(0x{out_base + 0x30:04X} + i) ~= (0xE5 ~ i) then e0_ok = false end
    if prog:read_u8(0x{out_base + 0x40:04X} + i) ~= (0xF9 ~ i) then top_ok = false end
end
assert_line("lc_bank1_d000_non_alias", b1_ok, "got " .. hex_slice(0x{out_base + 0x10:04X}, 16))
assert_line("lc_bank2_d000_non_alias", b2_ok, "got " .. hex_slice(0x{out_base + 0x20:04X}, 16))
assert_line("lc_e000_shared_upper", e0_ok, "got " .. hex_slice(0x{out_base + 0x30:04X}, 16))
assert_line("lc_ffe9_fff8_near_vec", top_ok, "got " .. hex_slice(0x{out_base + 0x40:04X}, 16))

local aux_zp_bad, aux_stk_bad = 0, 0
for a = 0x0000, 0x00FF do
    if aux:read(a) ~= aux_guard[a] then aux_zp_bad = aux_zp_bad + 1 end
end
for a = 0x0100, 0x01FF do
    if aux:read(a) ~= aux_guard[a] then aux_stk_bad = aux_stk_bad + 1 end
end
assert_line("lc_aux_zp_untouched", aux_zp_bad == 0, aux_zp_bad .. " Aux ZP bytes changed")
assert_line("lc_aux_stack_untouched", aux_stk_bad == 0, aux_stk_bad .. " Aux Stack bytes changed")

local main_zp_bad = 0
for i = 0, 255 do
    if prog:read_u8(0x8000 + i) ~= prog:read_u8(0x8200 + i) then main_zp_bad = main_zp_bad + 1 end
end
assert_line("lc_main_zp_preserved", main_zp_bad == 0, main_zp_bad .. " Main ZP bytes changed")

local sp_pre = prog:read_u8(0x{out_base + 0x63:04X})
local sp_post = prog:read_u8(0x{out_base + 0x64:04X})
assert_line("lc_main_sp_preserved", sp_pre == sp_post,
            string.format("SP pre=%02X post=%02X", sp_pre, sp_post))
local main_stk_bad = 0
for i = 0, 255 do
    -- jsr catalog_fetch_ext (2 B) -> php (1 B) -> jsr a2_aux_lc_bounce_xfer (2 B)
    -- uses scratch stack slots [sp_pre - 4 .. sp_pre]; active caller stack (i > sp_pre)
    -- and deeper unused stack (i < sp_pre - 4) must remain untouched.
    if (i > sp_pre or i < sp_pre - 4) and prog:read_u8(0x8100 + i) ~= prog:read_u8(0x8300 + i) then
        main_stk_bad = main_stk_bad + 1
    end
end
assert_line("lc_main_stack_preserved", main_stk_bad == 0, main_stk_bad .. " Main Stack bytes changed")

local bnk_pre = prog:read_u8(0x{out_base + 0x60:04X}) & 0x80
local ram_pre = prog:read_u8(0x{out_base + 0x61:04X}) & 0x80
local bnk_post = prog:read_u8(0x{out_base + 0x65:04X}) & 0x80
local ram_post = prog:read_u8(0x{out_base + 0x66:04X}) & 0x80
local alt_post = prog:read_u8(0x{out_base + 0x67:04X}) & 0x80
assert_line("lc_main_state_restored", bnk_pre == bnk_post and ram_pre == ram_post and alt_post == 0,
            string.format("C011=%02X->%02X C012=%02X->%02X C016=%02X",
                          bnk_pre, bnk_post, ram_pre, ram_post, alt_post))
"""
    return (
        LUA_HELPERS
        + body
        + LUA_CHARGEN.replace("CLASS_KEY", "A")
        + 'assert_line("post_aux_lc_mli_town", in_town(), "MORIA8.PAK load to town failed after Aux LC spike")\n'
        + 'print("SCENARIO DONE")\n'
    )


def scroll_delta_lua() -> str:
    return _chargen_body("A") + (LUA_SCROLL_DELTA_BODY
                                 .replace("MONSTER_TABLE_ADDR", hex(_sym_addr("monster_table")))
                                 .replace("MON_COUNT_ADDR", hex(_sym_addr("zp_mon_count"))))


LUA_ACID_BODY = r"""
-- A monster's acid damages worn armour and recalculates AC through the items
-- overlay (MON-015). player_recalc_equipment lives in OVL_ITEMS here: a
-- direct call from the resident acid code ran whatever overlay was loaded
-- (the X16 dropped the player into the town at (31, 18), M7 queue 2026-11-02).
local descended = false
for i = 1, 12 do
    press("L")
    emu.wait(1)
    shift(".")
    emu.wait(2)
    if prog:read_u8(DLVL_ADDR) == 1 then descended = true break end
end
assert_line("descended", descended, "zp_player_dlvl never reached 1")
local settled = false
for i = 1, 120 do
    emu.wait(0.5)
    if prog:read_u8(DLVL_ADDR) == 1 and prog:read_u8(BUSY_ADDR) == 0
       and not screen_has("GENERATING") then
        settled = true break
    end
end
emu.wait(1)
assert_line("gen_settled", settled, "dlvl=" .. prog:read_u8(DLVL_ADDR))
prog:write_u8(0xc002, 0)
prog:write_u8(0xc004, 0)

local mt = MONSTER_TABLE_ADDR
local base = 0
for i = 0, 31 do
    local b = mt + i * 12
    if prog:read_u8(b + 2) ~= 0xff then base = b break end
end
assert_line("monster_found", base ~= 0, "no live monster on DL:1")
local kind = prog:read_u8(base + 2)
local px0 = prog:read_u8(PLAYER_X_ADDR)
local py0 = prog:read_u8(PLAYER_Y_ADDR)
local mx, my = nil, nil
for _, c in ipairs({{px0+1, py0}, {px0-1, py0}, {px0, py0+1}, {px0, py0-1}}) do
    if aux:read(0x0800 + c[2]*198 + c[1]) & 0xf1 == 0 then mx, my = c[1], c[2] break end
end
assert_line("acid_spot", mx ~= nil, "no free square next to the player")
local oa = 0x0800 + prog:read_u8(base + 1)*198 + prog:read_u8(base + 0)
aux:write(oa, aux:read(oa) & 0xfe)
prog:write_u8(base + 0, mx)
prog:write_u8(base + 1, my)
local ma = 0x0800 + my*198 + mx
aux:write(ma, aux:read(ma) | 0x01)
prog:write_u8(base + 3, 200)               -- HP: it outlasts the test
prog:write_u8(base + 4, 0)
prog:write_u8(base + 5, 0x01)              -- MF_AWAKE
prog:write_u8(base + 7, 0)
prog:write_u8(CR_ATK0_TYPE_ADDR + kind, 6) -- ATK_ACID 1d2
prog:write_u8(CR_ATK0_DICE_ADDR + kind, 1)
prog:write_u8(CR_ATK0_SIDES_ADDR + kind, 2)
prog:write_u8(CR_ATK1_TYPE_ADDR + kind, 0)
prog:write_u8(CR_SPELL_CHANCE_ADDR + kind, 0)
prog:write_u8(CR_SPEED_ADDR + kind, 1)
prog:write_u8(CR_LEVEL_ADDR + kind, 40)    -- its blows land
prog:write_u8(PLAYER_DATA_ADDR + 40, 127)

local body = INV_TO_AC_ADDR + 23           -- EQUIP_BODY (Soft Leather Armor [4])
local cloak = INV_TO_AC_ADDR + 32          -- EQUIP_CLOAK (Cloak [1])
local to_ac_b0 = prog:read_u8(body)
local to_ac_c0 = prog:read_u8(cloak)
local ac0 = prog:read_u8(PLAYER_AC_ADDR)
for i = 1, 40 do
    if screen_has("-more-") then press(" ") emu.wait(0.4) end
    press("s")
    emu.wait(0.5)
    prog:write_u8(0xc002, 0)
    prog:write_u8(0xc004, 0)
    if prog:read_u8(body) ~= to_ac_b0 or prog:read_u8(cloak) ~= to_ac_c0 then break end
end
emu.wait(1)
local drop = ((to_ac_b0 - prog:read_u8(body)) & 0xff) + ((to_ac_c0 - prog:read_u8(cloak)) & 0xff)
assert_line("acid_damaged", drop >= 1 and drop <= 3, "to-AC drop=" .. drop)
assert_line("acid_ac_recalc", prog:read_u8(PLAYER_AC_ADDR) == (ac0 - drop) & 0xff,
            "AC " .. ac0 .. " -> " .. prog:read_u8(PLAYER_AC_ADDR))
local px, py = prog:read_u8(PLAYER_X_ADDR), prog:read_u8(PLAYER_Y_ADDR)
assert_line("acid_in_place", px == px0 and py == py0 and prog:read_u8(DLVL_ADDR) == 1,
            "player at (" .. px .. ", " .. py .. ") DL " .. prog:read_u8(DLVL_ADDR) ..
            ", was (" .. px0 .. ", " .. py0 .. ") DL 1")
dump("after_acid")
print("SCENARIO DONE")
"""


def acid_armour_lua() -> str:
    body = _balrog_symbols(LUA_ACID_BODY)
    for placeholder, name in (("CR_ATK0_TYPE_ADDR", "cr_atk0_type"), ("CR_ATK0_DICE_ADDR", "cr_atk0_dice"),
                              ("CR_ATK0_SIDES_ADDR", "cr_atk0_sides"), ("CR_ATK1_TYPE_ADDR", "cr_atk1_type"),
                              ("CR_SPELL_CHANCE_ADDR", "cr_spell_chance"), ("CR_SPEED_ADDR", "cr_speed"),
                              ("INV_TO_AC_ADDR", "inv_to_ac"), ("PLAYER_AC_ADDR", "zp_player_ac")):
        body = body.replace(placeholder, hex(_sym_addr(name)))
    return _chargen_body("A") + body


SCENARIO_LUA = {
    "priest_pray": priest_pray_lua,
    "priest_map_area": priest_map_area_lua,
    "help_overlay": help_overlay_lua,
    "wizard_flow": wizard_flow_lua,
    "wizard_summon_town": wizard_summon_town_lua,
    "scroll_rune": scroll_rune_lua,
    "balrog_victory": balrog_victory_lua,
    "quaff_p3": quaff_p3_lua,
    "scroll_objdet": scroll_objdet_lua,
    "deep_objdet": deep_objdet_lua,
    "scroll_map": scroll_map_lua,
    "dungeon_descend": dungeon_descend_lua,
    "catalog_spawn": catalog_spawn_lua,
    "death_flow": death_flow_lua,
    "save_load": save_load_lua,
    "save_negative": save_negative_lua,
    "mage_list": mage_list_lua,
    "scroll_delta": scroll_delta_lua,
    "disk_setup_two_drive": disk_setup_two_drive_lua,
    "disk_setup_swap": disk_setup_swap_lua,
    "disk_setup_adopt": disk_setup_adopt_lua,
    "save_slot_tracking": save_slot_tracking_lua,
    "weapon_exchange": weapon_exchange_lua,
    "acid_armour": acid_armour_lua,
    "aux_lc_spike": aux_lc_spike_lua,
}

# Scenarios that exercise a separate save disk (blank ProDOS image, volume
# SAVE1, created fresh per run); two_drive/adopt/save_load/death_flow mount
# it as -flop2, swap loads it into flop1 from Lua.
SAVE_DISK_SCENARIOS = ("disk_setup_two_drive", "disk_setup_swap",
                       "disk_setup_adopt", "save_load", "save_negative", "death_flow",
                       "save_reboot_load", "save_slot_tracking", "help_overlay")
FLOP2_SCENARIOS = ("disk_setup_two_drive", "disk_setup_adopt",
                   "save_load", "save_negative", "death_flow", "save_slot_tracking")
SAVE_IMAGE = ROOT / "build" / "apple2" / "save1.po"
SAVE2_IMAGE = ROOT / "build" / "apple2" / "save2.po"
BLANK_IMAGE = ROOT / "build" / "apple2" / "blank.po"
AC_BIN = ROOT / "tools" / "applecommander" / "ac"
# Host-side proofs: scenario -> (image, required file).
HOST_MARKER_IMAGES = {
    "disk_setup_two_drive": (SAVE_IMAGE, "MORIA8.ID"),
    "disk_setup_swap": (SAVE_IMAGE, "MORIA8.ID"),
    "disk_setup_adopt": (SAVE2_IMAGE, "MORIA8.ID"),
    "save_load": (SAVE_IMAGE, "THE.GAME"),
    "save_reboot_load": (SAVE_IMAGE, "THE.GAME"),
    "save_slot_tracking": (SAVE_IMAGE, "THE.GAME2"),
}

SCENARIOS = ("boot_title",) + tuple(SCENARIO_LUA) + ("save_reboot_load",)


def _run_mame(args, lua, flop2):
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        # Every scenario finds the title by the menu's ')' (MENU_PAREN_OFF).
        f.write(lua.replace("MENU_PAREN_OFF", str(MENU_PAREN_OFF)))
        lua_path = f.name

    for output_dir in MAME_OUTPUT_DIRS.values():
        output_dir.mkdir(parents=True, exist_ok=True)

    cmd = [
        args.mame, "apple2ee",
        "-rompath", args.rompath,
        "-cfg_directory", str(MAME_OUTPUT_DIRS["cfg"]),
        "-nvram_directory", str(MAME_OUTPUT_DIRS["nvram"]),
        "-input_directory", str(MAME_OUTPUT_DIRS["input"]),
        "-state_directory", str(MAME_OUTPUT_DIRS["state"]),
        "-snapshot_directory", str(MAME_OUTPUT_DIRS["snapshot"]),
        "-diff_directory", str(MAME_OUTPUT_DIRS["diff"]),
        "-comment_directory", str(MAME_OUTPUT_DIRS["comment"]),
        "-share_directory", str(MAME_OUTPUT_DIRS["share"]),
        "-flop1", str(args.image),
    ]
    if flop2:
        cmd += ["-flop2", str(SAVE_IMAGE)]
    cmd += [
        "-autoboot_script", lua_path,
        "-video", "none",
        "-sound", "none",
        "-nothrottle",
        "-seconds_to_run", str(args.seconds + 5),
    ]
    # Homebrew MAME on macOS opens an app window even with -video none.
    # SDL's dummy video driver prevents window creation entirely, so the
    # harness never takes focus or interrupts the user.
    env = os.environ.copy()
    env["SDL_VIDEODRIVER"] = "dummy"
    env["SDL_AUDIODRIVER"] = "dummy"
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True, env=env)
    try:
        stdout, stderr = proc.communicate(timeout=30)
    except subprocess.TimeoutExpired:
        proc.kill()
        stdout, stderr = proc.communicate()
        evidence = "\n".join(((stdout or "") + (stderr or "")).splitlines()[-15:])
        raise TimeoutError("Apple IIe runtime exceeded the 30-second host deadline.\n" + evidence) from None
    finally:
        Path(lua_path).unlink(missing_ok=True)
    return (stdout or "") + (stderr or "")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", nargs="?", default="boot_title",
                        choices=SCENARIOS)
    parser.add_argument("--rompath", default=os.environ.get("A2ROMS", ""))
    parser.add_argument("--seconds", type=float, default=20.0)
    parser.add_argument("--mame", default="mame")
    parser.add_argument("--image", type=Path, default=PO_IMAGE)
    args = parser.parse_args()

    if not args.rompath:
        print("error: A2ROMS env var or --rompath required (Apple IIe ROMs "
              "are not redistributable)", file=sys.stderr)
        return 1
    if not args.image.is_file():
        print(f"error: disk image missing: {args.image} (run make diskapple2)",
              file=sys.stderr)
        return 1

    if args.scenario != "boot_title" and args.seconds == 20.0:
        args.seconds = 240.0
    if args.scenario == "boot_title" and args.seconds == 20.0:
        # Boot goes through crash-reboot cycles before the title flow
        # completes; 20 s is marginal on a cold start.
        args.seconds = 30.0

    if args.scenario == "save_reboot_load":
        lua = None
    elif args.scenario != "boot_title":
        lua = SCENARIO_LUA[args.scenario]()
        lua = lua.replace("SAVE2_IMAGE", str(SAVE2_IMAGE))
        lua = lua.replace("BLANK_IMAGE", str(BLANK_IMAGE))
        lua = lua.replace("SAVE_IMAGE", str(SAVE_IMAGE))
        lua = lua.replace("GAME_IMAGE", str(args.image))
    else:
        table = "local MENU_EXPECTED = {%s}\n" % ",".join(
            str(b) for b in MENU_EXPECTED)
        lua = table + (
            LUA_BOOT_TITLE
            .replace("WAIT_TENTHS", str(int(args.seconds * 10)))
            .replace("MENU_START_COL", str(MENU_START_COL))
            .replace("MENU_PAREN_OFF", str(MENU_PAREN_OFF))
            .replace("ROW18_BASE", str(ROW18_BASE))
        )

    if args.scenario in SAVE_DISK_SCENARIOS:
        # Fresh blank SAVE1 volume every run for determinism.
        SAVE_IMAGE.unlink(missing_ok=True)
        mk = subprocess.run([str(AC_BIN), "-pro140", str(SAVE_IMAGE), "SAVE1"],
                            capture_output=True, text=True)
        if mk.returncode != 0:
            print(f"error: could not create save image: {mk.stderr}",
                  file=sys.stderr)
            return 1
    if args.scenario == "disk_setup_adopt":
        # SAVE1 (initial selection), SAVE2 (adoption target), and a zeroed
        # image that ProDOS cannot read at all.
        for path, vol in ((SAVE_IMAGE, "SAVE1"), (SAVE2_IMAGE, "SAVE2")):
            path.unlink(missing_ok=True)
            mk = subprocess.run([str(AC_BIN), "-pro140", str(path), vol],
                                capture_output=True, text=True)
            if mk.returncode != 0:
                print(f"error: could not create save image: {mk.stderr}",
                      file=sys.stderr)
                return 1
        BLANK_IMAGE.write_bytes(bytes(143360))

    if args.scenario == "save_reboot_load":
        # Session A: save to SAVE1. Session B: cold boot, load it back.
        lua_a = _chargen_body("A") + _inv_helpers() + LUA_REBOOT_SAVE_BODY
        lua_b = LUA_HELPERS + _inv_helpers() + LUA_REBOOT_LOAD_BODY
        out_runs = [_run_mame(args, lua_a, True), _run_mame(args, lua_b, True)]
    elif args.scenario == "save_load":
        out_runs = [_run_mame(args, lua, True), _run_apple2_v2_fixture_upgrade(args)]
    else:
        out_runs = [_run_mame(args, lua, args.scenario in FLOP2_SCENARIOS)]
    out = "".join(out_runs)

    if args.scenario != "boot_title":
        failures = 0
        asserts = 0
        seen = set()
        for line in out.splitlines():
            if not line.startswith("ASSERT "):
                continue
            body = line[7:]
            name, _, verdict = body.partition(" ")
            asserts += 1
            seen.add(name)
            if not verdict.startswith("PASS"):
                failures += 1
            print(line)
        for line in out.splitlines():
            if line.startswith(("NOKEY", "RETRY EXHAUSTED", "NO TOWN")):
                failures += 1
                print(f"HARNESS {line}")
        if args.scenario in HOST_MARKER_IMAGES:
            # Host-side proof: the file landed on the save volume image
            # (not the game disk).
            image, want = HOST_MARKER_IMAGES[args.scenario]
            ls = subprocess.run([str(AC_BIN), "-l", str(image)],
                                capture_output=True, text=True)
            ok = want in ls.stdout
            asserts += 1
            if not ok:
                failures += 1
            print(f"ASSERT host_marker {'PASS' if ok else 'FAIL'}")
        print(f"RESULT {asserts} asserts {failures} failures")
        # Every sub-run must print SCENARIO DONE; checking each run prevents an
        # earlier sub-run from masking a stall in a subsequent sub-run.
        for run_idx, run_out in enumerate(out_runs):
            if "SCENARIO DONE" not in run_out:
                print(f"HARNESS sub-run {run_idx} did not print SCENARIO DONE (stalled)")
                tail = [l for l in run_out.splitlines() if l.strip()][-15:]
                for l in tail:
                    print(f"HARNESS-OUT {l}")
                return 1
        if asserts == 0:
            # A scenario that produces no asserts did not run its script at
            # all (Lua load/runtime error, boot failure). Never pass silently:
            # show the harness output tail so the cause is visible.
            tail = [l for l in out.splitlines() if l.strip()][-15:]
            for l in tail:
                print(f"HARNESS-OUT {l}")
            return 1
        return 0 if failures == 0 else 1

    dumps = {}
    map_nonzero = -1
    bootprog = 0
    timed_out = False
    for line in out.splitlines():
        if line.startswith("DUMP MAINR0 "):
            dumps["main_row0"] = bytes.fromhex(line[12:])
        elif line.startswith("DUMP MAINR23 "):
            dumps["main_row23"] = bytes.fromhex(line[13:])
        elif line.startswith("DUMP MAIN "):
            dumps["main"] = bytes.fromhex(line[10:])
        elif line.startswith("DUMP AUXR0 "):
            dumps["aux_row0"] = bytes.fromhex(line[11:])
        elif line.startswith("DUMP AUX "):
            dumps["aux"] = bytes.fromhex(line[9:])
        elif line.startswith("DUMP MAP "):
            map_nonzero = int(line[9:])
        elif line.startswith("DUMP BOOTPROG "):
            bootprog = int(line[14:])
        elif line.startswith("DUMP TIMEOUT"):
            timed_out = True

    failures = 0
    asserts = 0

    def check(name, ok, detail=""):
        nonlocal failures, asserts
        asserts += 1
        if not ok:
            failures += 1
        print(f"ASSERT {name} {'PASS' if ok else 'FAIL ' + detail}")

    if "main" not in dumps:
        print("error: harness produced no dumps (MAME/Lua failure)")
        print(out[-2000:])
        return 1

    check("menu_reached", not timed_out, f"no menu after {args.seconds}s")

    # Boot progress line must have ticked at least once (0xB1 = '1').
    check("boot_progress", bootprog >= 0xB1,
          f"max count digit={bootprog:#04x}")

    # The menu string starts at MENU_START_COL (centred); each half
    # row holds 40 bytes at half-row offset col>>1.
    for half_name, parity in (("main", 1), ("aux", 0)):
        if half_name not in dumps:
            check(f"menu_{half_name}_half", False, "dump unavailable")
            continue
        half = dumps[half_name]
        bad = [
            (MENU_START_COL + i, half[(MENU_START_COL + i) >> 1], want)
            for i, want in enumerate(MENU_EXPECTED)
            if (MENU_START_COL + i) % 2 == parity
            and half[(MENU_START_COL + i) >> 1] != want
        ]
        check(f"menu_{half_name}_half", not bad,
              "".join(f" [col{c}: got{g:02X} want{w:02X}]" for c, g, w in bad[:6]))

    if map_nonzero >= 0:
        check("aux_title_art", map_nonzero > 32, f"nonzero={map_nonzero}")

    # Row 0 must be clean in both halves (gates the art-render bug class:
    # garbage rows from main-RAM reads of the aux art source).
    row0_main = dumps.get("main_row0")
    row0_aux = dumps.get("aux_row0")
    if row0_main is not None and row0_aux is not None:
        check("row0_clean",
              all(b == 0xA0 for b in row0_main) and all(b == 0xA0 for b in row0_aux),
              f"main[0:8]={row0_main[:8].hex()} aux[0:8]={row0_aux[:8].hex()}")

    # Sysinfo row (23) must contain the detected machine label, and the
    # ProDOS version when KVERSION is plausible. Screen bytes are Apple
    # display codes: normal video = ASCII | $80.
    def decode(bs):
        return "".join(chr(b - 0x80) if 0xA0 <= b <= 0xFE else "?" for b in bs)

    sysinfo = dumps.get("main_row23")
    if sysinfo is not None:
        text = decode(sysinfo)
        # Main half holds odd screen columns: "APPLE IIe" -> "PL I",
        # "PRODOS" -> "POO", version "." -> "."
        check("sysinfo_label", "PL I" in text, f"row23={text!r}")
        check("sysinfo_prodos", "POO" in text and "." in text, f"row23={text!r}")

    print(f"RESULT {asserts} asserts {failures} failures")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
