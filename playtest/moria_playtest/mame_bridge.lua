-- Moria8 playtest bridge for MAME (playtest/moria_playtest/mame.py, §21.3).
--
-- MAME's debugger cannot be resumed from Lua once a breakpoint stops it, and
-- its 6502 fetches opcodes past memory taps, so the input checkpoint is a data
-- read: the game's key wait polling its key source (the Apple IIe's keyboard
-- latch, the Atari's and BBC's key buffers). The read tap blocks the emulator
-- there and serves the driver over two FIFOs until it feeds a key, which the
-- tap then hands to the game as the value read.
--
-- Configuration, from the environment:
--   MORIA8_BRIDGE_IN, MORIA8_BRIDGE_OUT  FIFO paths (driver -> MAME, MAME -> driver)
--   MORIA8_BRIDGE_ITEMS  name=<device tag>/<save item>;...  RAM readable by name
--   MORIA8_BRIDGE_TAPS   kind,<read address>,<pc low>,<pc high>[,<buffer>];...
--                        latch: return the key with bit 7 set (Apple IIe $C000)
--                        buffer: store the key at <buffer> and a count of 1 at
--                        the address read (the game decrements it), return 1
--   MORIA8_BRIDGE_HANG   emulated seconds without a key wait before reporting
--   MORIA8_BRIDGE_BOOT   text typed one emulated second after start (the BBC's *EXEC !BOOT)
--
-- Lines from MAME: "S|H pc sp a x y time" at a key wait (S) or a hang (H);
-- "D <hex>", "B <len>\n<raw bytes>", "O", "C <n> <names>", and "E <msg>" answer
-- commands. Lines from driver:
-- "R <space> <hex address> <length>", "B <space> <hex address> <length>",
-- "P <space> <hex base> <cols> <x0> <x1> <y0> <y1>",
-- "W <space> <hex address> <hex>",
-- "M <slot> <unload|load> [path]", "A <atr_path>",
-- "F <left> <len> <lo> <hi> <count> <patch> [substr]", "Q", "K <hex key>", "X" (exit).

local machine = manager.machine
local cpu = machine.devices[":maincpu"]
local program = cpu.spaces["program"]
local fin = assert(io.open(os.getenv("MORIA8_BRIDGE_IN"), "r"))
local fout = assert(io.open(os.getenv("MORIA8_BRIDGE_OUT"), "wb"))
local hang_s = tonumber(os.getenv("MORIA8_BRIDGE_HANG") or "300")

local spaces = {
  cpu = {
    read = function(addr, len) return program:read_range(addr, addr + len - 1, 8) end,
    write = function(addr, data)
      for i = 1, #data do program:write_u8(addr + i - 1, data:byte(i)) end
    end,
  },
}
for name, tag, item in (os.getenv("MORIA8_BRIDGE_ITEMS") or ""):gmatch("(%w+)=([^/;]+)/([^;]+)") do
  local it = emu.item(machine.devices[tag].items[item])
  spaces[name] = {
    read = function(addr, len) return it:read_block(addr, len) end,
    write = function(addr, data)
      for i = 1, #data do it:write(addr + i - 1, data:byte(i)) end
    end,
  }
end

local last_key_time = nil   -- the hang clock starts at the first key wait
local stopped = false

local function reg(name) return cpu.state[name].value end

local HEX = {}
for i = 0, 255 do HEX[i] = string.format("%02X", i) end

local function hex(data)
  local out = {}
  for i = 1, #data do out[i] = HEX[data:byte(i)] end
  return table.concat(out)
end

local function unhex(text)
  return (text:gsub("..", function(h) return string.char(tonumber(h, 16)) end))
end

local bbc_fdc = os.getenv("MORIA8_BRIDGE_BBC_FDC") == "1"
local dirty_sectors = {}

local function find_image(slot)
  for tag, img in pairs(manager.machine.images) do
    if img.brief_instance_name == slot or tag:find(slot, 1, true) then
      return img
    end
    if slot == "flop1" and tag:find("0:525", 1, true) then return img end
    if slot == "flop2" and tag:find("1:525", 1, true) then return img end
  end
  return nil
end

local fault_tap = nil
local fault_hi_tap = nil
local fault_failed = {}
local fault_patched_addr = nil
local fault_patched_orig = nil

local function fault_read(addr)
  if spaces.main ~= nil then
    return spaces.main.read(addr, 1):byte(1)
  end
  return program:read_u8(addr)
end

local function fault_write(addr, val)
  if spaces.main ~= nil then
    spaces.main.write(addr, string.char(val))
    return
  end
  program:write_u8(addr, val)
end

local function restore_fault_patch()
  if fault_patched_addr ~= nil then
    fault_write(fault_patched_addr, fault_patched_orig)
    fault_patched_addr, fault_patched_orig = nil, nil
  end
end

local function install_fault(spec)
  if fault_tap ~= nil then
    fault_tap:remove()
    fault_tap = nil
  end
  if fault_hi_tap ~= nil then
    fault_hi_tap:remove()
    fault_hi_tap = nil
  end
  restore_fault_patch()
  fault_failed = {}
  local left_s, len_s, lo_s, hi_s, cnt_s, patch_s, sub =
    spec:match("^(%x+)%s+(%x+)%s+(%x+)%s+(%x+)%s+(%d+)%s+(%x+)%s*(.*)$")
  if left_s == nil then return false end
  local a_left = tonumber(left_s, 16)
  local a_len = tonumber(len_s, 16)
  local a_lo = tonumber(lo_s, 16)
  local a_hi = tonumber(hi_s, 16)
  local count = tonumber(cnt_s)
  local a_patch = tonumber(patch_s, 16)
  local sub_l = (sub or ""):lower()
  local prev_left = -1
  fault_hi_tap = program:install_write_tap(a_hi, a_hi, "moria8_fault_hi", function(offset, data, mask)
    prev_left = -1
  end)
  fault_tap = program:install_write_tap(a_left, a_left, "moria8_fault", function(offset, data, mask)
    if data == prev_left then return end
    prev_left = data
    restore_fault_patch()
    if data > 0 and #fault_failed < count then
      local flen = program:read_u8(a_len)
      local faddr = program:read_u8(a_lo) + 256 * program:read_u8(a_hi)
      local fname = program:read_range(faddr, faddr + math.max(flen, 1) - 1, 8)
      if sub_l == "" or fname:lower():find(sub_l, 1, true) then
        local target = (a_patch ~= 0) and a_patch or faddr
        fault_failed[#fault_failed + 1] = fname
        fault_patched_addr = target
        fault_patched_orig = fault_read(target)
        fault_write(target, 0x21)
      end
    end
  end)
  return true
end

local atari_sio = os.getenv("MORIA8_BRIDGE_ATARI_SIO") or ""
if atari_sio ~= "" then
  local exit_s, buf_s, drv_s = atari_sio:match("^(%x+),(%x+),(%d+)$")
  if exit_s ~= nil then
    local exit_addr, buf_addr, drv_num = tonumber(exit_s, 16), tonumber(buf_s, 16), tonumber(drv_s)
    _G.moria8_sio_tap = program:install_read_tap(0x0303, 0x0303, "moria8_sio_writeback", function(offset, data, mask)
      local pc = reg("PC")
      if pc < exit_addr or pc >= exit_addr + 0x50 then return end
      if data ~= 0x01 then return end
      local dcomnd = program:read_u8(0x0302)
      if dcomnd ~= 0x50 and dcomnd ~= 0x57 then return end
      if program:read_u8(0x0300) ~= 0x31 or program:read_u8(0x0301) ~= drv_num then return end
      local sec = program:read_u8(0x030A) + program:read_u8(0x030B) * 256
      if sec >= 1 and sec <= 1040 then
        dirty_sectors[sec] = program:read_range(buf_addr, buf_addr + 127, 8)
      end
    end)
  end
end

local boot_fault = os.getenv("MORIA8_BRIDGE_FAULT") or ""
if boot_fault ~= "" then
  install_fault(boot_fault)
end

-- Report a stop and serve commands until a key is fed; nil on exit.
local function serve(kind)
  stopped = true
  fout:write(string.format("%s %04X %02X %02X %02X %02X %.6f\n", kind, reg("PC"), reg("SP") & 0xFF,
                           reg("A"), reg("X"), reg("Y"), machine.time:as_double()))
  fout:flush()
  while true do
    local line = fin:read("l")
    if line == nil then machine:exit() stopped = false return nil end
    local op, rest = line:match("^(%u)%s*(.*)$")
    if op == "R" then
      local a, b, c = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      fout:write("D " .. hex(spaces[a].read(tonumber(b, 16), tonumber(c))) .. "\n")
      fout:flush()
    elseif op == "B" then
      local a, b, c = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      local sp = spaces[a]
      local addr = b and tonumber(b, 16)
      local n = c and tonumber(c)
      if sp == nil or addr == nil or n == nil or n < 0 then
        fout:write("E bad block read\n")
      else
        local data = n > 0 and sp.read(addr, n) or ""
        fout:write("B ", tostring(#data), "\n", data)
      end
      fout:flush()
    elseif op == "P" then
      local a, base_s, cols_s, x0_s, x1_s, y0_s, y1_s =
        rest:match("^(%S+)%s+(%S+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)$")
      local sp = spaces[a]
      local base = base_s and tonumber(base_s, 16)
      local cols = cols_s and tonumber(cols_s)
      local x0, x1 = x0_s and tonumber(x0_s), x1_s and tonumber(x1_s)
      local y0, y1 = y0_s and tonumber(y0_s), y1_s and tonumber(y1_s)
      if sp == nil or base == nil or cols == nil or x0 == nil or x1 == nil or y0 == nil or y1 == nil
         or x1 <= x0 or y1 <= y0 then
        fout:write("E bad rect read\n")
      else
        local w = x1 - x0
        local parts = {}
        for y = y0, y1 - 1 do
          parts[#parts + 1] = sp.read(base + y * cols + x0, w)
        end
        local blob = table.concat(parts)
        fout:write("B ", tostring(#blob), "\n", blob)
      end
      fout:flush()
    elseif op == "W" then
      local a, b, c = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      spaces[a].write(tonumber(b, 16), unhex(c))
      fout:write("O\n")
      fout:flush()
    elseif op == "M" then
      local slot, mop, mpath = rest:match("^(%S+)%s+(%S+)%s*(.*)$")
      local img = find_image(slot)
      if img == nil then
        fout:write("E image not found: " .. tostring(slot) .. "\n")
      else
        if bbc_fdc then
          for _ = 1, 600 do
            if (program:read_u8(0xFE28) & 0x80) == 0 then break end
          end
        end
        if slot == "flop2" then dirty_sectors = {} end
        if mop == "unload" then
          img:unload()
          fout:write("O\n")
        elseif mop == "load" then
          local err = img:load(mpath)
          if err == nil then fout:write("O\n") else fout:write("E " .. tostring(err) .. "\n") end
        else
          fout:write("E unknown media op: " .. tostring(mop) .. "\n")
        end
      end
      fout:flush()
    elseif op == "A" then
      local count = 0
      local f, ferr = io.open(rest, "r+b")
      if f == nil then
        fout:write("E " .. tostring(ferr) .. "\n")
      else
        for sec, payload in pairs(dirty_sectors) do
          f:seek("set", 16 + (sec - 1) * 128)
          f:write(payload)
          count = count + 1
        end
        f:flush()
        f:close()
        dirty_sectors = {}
        fout:write("O " .. tostring(count) .. "\n")
      end
      fout:flush()
    elseif op == "F" then
      if install_fault(rest) then fout:write("O\n") else fout:write("E bad fault spec\n") end
      fout:flush()
    elseif op == "Q" then
      fout:write("C " .. tostring(#fault_failed) .. (#fault_failed > 0 and (" " .. table.concat(fault_failed, ",")) or "") .. "\n")
      fout:flush()
    elseif op == "K" then
      local a = rest:match("^(%S+)")
      last_key_time = machine.time:as_double()
      stopped = false
      return tonumber(a, 16)
    else   -- "X" or anything unknown
      machine:exit()
      stopped = false
      return nil
    end
  end
end

_G.moria8_taps = {}
for kind, addr, lo, hi, buffer in (os.getenv("MORIA8_BRIDGE_TAPS") or ""):gmatch(
    "(%a+),(%x+),(%x+),(%x+),?(%x*)") do
  addr, lo, hi = tonumber(addr, 16), tonumber(lo, 16), tonumber(hi, 16)
  buffer = tonumber(buffer, 16)
  local tap = program:install_read_tap(addr, addr, "moria8_" .. kind, function(offset, data, mask)
    local pc = reg("PC")
    if stopped or pc < lo or pc > hi then return end
    -- A buffer wait polls an empty buffer; a non-zero count is the game's own
    -- read-modify-write taking the key just fed (the Atari's dec).
    if kind == "buffer" and data ~= 0 then return end
    local key = serve("S")
    if key == nil then return end
    if kind == "latch" then return key | 0x80 end
    program:write_u8(buffer, key)
    program:write_u8(addr, 1)
    return 1
  end)
  table.insert(_G.moria8_taps, tap)
end

local boot_text = os.getenv("MORIA8_BRIDGE_BOOT") or ""

emu.register_periodic(function()
  if boot_text ~= "" and machine.time:as_double() > 1.0 then
    machine.natkeyboard:post(boot_text)
    boot_text = ""
  end
  if stopped or last_key_time == nil then return end
  if machine.time:as_double() - last_key_time > hang_s then
    serve("H")
  end
end)
