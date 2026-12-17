"""Commodore VIC-20 UltiMem 8 MB backend for Moria8 playtest."""

from __future__ import annotations

import struct
from pathlib import Path

from .game import Game, find_jsr
from .screen import ROWS
from .vice import CMD_MEM_SET, MEMSPACE_MAIN, StopInfo

ULTIMEM_CFG2 = 0x9FF2
ULTIMEM_BLK3_BANK_LO = 0x9FFC
ULTIMEM_BLK5_BANK_LO = 0x9FFE
ULTIMEM_CFG2_SRAM = 0xFF
ULTIMEM_CFG2_FLASH = 0x7F

VIC_BANK_BLK3_MAIN = 3
VIC_BANK_RUNTIME = 5
VIC_BANK_AUXDATA = 20

VIC_SCREEN_ROWS = 24

P3_BANK_REG = 0x9806
P3_BANK_ACTIVE = 0
P3_BANK_BLK3 = 1
P3_BANK_MAP_RUNTIME = 2
P3_BLK3_OFFSET = 0x4000
P3_RUNTIME_OFFSET = 0x8000


class Vic20Game(Game):
    """``Game`` driver for VIC-20 + UltiMem 8 MB cartridge under ``xvic``."""

    def arm(self, crash: bool = True) -> None:
        mon = self.mon
        if not mon.bank_ids:
            mon.load_bank_ids()
        self.ram = mon.bank("cpu" if "cpu" in mon.bank_ids else "ram")
        self.io = mon.bank("io") if "io" in mon.bank_ids else self.ram
        self.screen_bank = self.ram
        self.map_bank = self.ram
        self.reg_ids = mon.load_register_ids()
        for cp in mon.checkpoint_list():
            mon.checkpoint_delete(cp.number)
        self.input_cps = {mon.checkpoint_set(addr): addr for addr in self.key_stops()}
        self.input_cp = next(iter(self.input_cps))
        self.crash_cps = {}
        if crash:
            self.arm_crash()
        self.seed_cp = None
        self.stop_hooks = {}

    def _write_ultimem(self, addr: int, data: bytes) -> None:
        body = struct.pack("<BHHBH", 1, addr, addr + len(data) - 1, MEMSPACE_MAIN, self.ram) + data
        self.mon.wait(self.mon.send(CMD_MEM_SET, body), CMD_MEM_SET)

    def _with_blk5(self, cfg2: int, bank: int, op):
        saved = self.mon.mem_get(self.abi.vic_blk5_cfg, 2, self.ram)
        cfg, cur_bank = saved[0], saved[1]
        try:
            self._write_ultimem(ULTIMEM_CFG2, bytes([cfg2]))
            self._write_ultimem(ULTIMEM_BLK5_BANK_LO, bytes([bank, 0]))
            return op()
        finally:
            self._write_ultimem(ULTIMEM_CFG2, bytes([cfg]))
            self._write_ultimem(ULTIMEM_BLK5_BANK_LO, bytes([cur_bank, 0]))

    def _read_blk5(self, cfg2: int, bank: int, addr: int, length: int) -> bytes:
        return self._with_blk5(cfg2, bank, lambda: self.mon.mem_get(addr, length, self.ram))

    def _read_blk5_sram(self, bank: int, addr: int, length: int) -> bytes:
        return self._read_blk5(ULTIMEM_CFG2_SRAM, bank, addr, length)

    def _write_blk5_sram(self, bank: int, addr: int, data: bytes) -> None:
        self._with_blk5(ULTIMEM_CFG2_SRAM, bank, lambda: self.mon.mem_set(addr, data, self.ram))

    def read_blk5_flash(self, bank: int, addr: int, length: int) -> bytes:
        """Read UltiMem Flash bank mapped at BLK5 (``$A000-$BFFF``) and restore state."""
        return self._read_blk5(ULTIMEM_CFG2_FLASH, bank, addr, length)

    def _read_blk3_sram(self, bank: int, addr: int, length: int) -> bytes:
        cur_bank = self.mon.mem_get(self.abi.vic_blk3_bank, 1, self.ram)[0]
        try:
            self._write_ultimem(ULTIMEM_BLK3_BANK_LO, bytes([bank, 0]))
            return self.mon.mem_get(addr, length, self.ram)
        finally:
            self._write_ultimem(ULTIMEM_BLK3_BANK_LO, bytes([cur_bank, 0]))

    def game_loaded(self) -> bool:
        code = self._read_blk5_sram(VIC_BANK_RUNTIME, self.abi.vic_input_get_command_rt, 64)
        return any(bytes([0x20, entry & 0xFF, entry >> 8]) in code for entry in self.key_entries())

    def resolve_sites(self) -> None:
        abi = self.abi
        entries = self.key_entries()
        cmd_base = abi.vic_input_get_command_rt
        code = self._read_blk5_sram(VIC_BANK_RUNTIME, cmd_base, 64)
        self.command_ret = find_jsr(code, cmd_base, entries) - 1
        self.resident_prompts = {}
        offset = self.command_ret + 1 - cmd_base
        try:
            run_ret = find_jsr(code[offset:], self.command_ret + 1, entries) - 1
            self.resident_prompts[run_ret] = "run_direction"
        except RuntimeError:
            pass
        dir_code = self.mon.mem_get(abi.get_direction_target, 64, self.ram)
        direction_ret = find_jsr(dir_code, abi.get_direction_target, entries) - 1
        self.resident_prompts[direction_ret] = "direction"
        self.resolve_seed_site()

    def resolve_seed_site(self) -> None:
        code = self._read_blk3_sram(VIC_BANK_BLK3_MAIN, self.abi.game_new_start, 160)
        self.seed_site = find_jsr(code, self.abi.game_new_start, self.abi.rng_seed)

    def _apply_seed(self) -> None:
        if self.mon.mem_get(self.abi.vic_blk3_bank, 1, self.ram)[0] == VIC_BANK_BLK3_MAIN:
            super()._apply_seed()

    def _rom_status(self, stop: StopInfo) -> str | None:
        if self.port.rom_status == "always":
            return "KERNAL"
        return super()._rom_status(stop)

    def read_screen(self) -> bytes:
        cols = self.port.screen_cols
        raw = self.mon.mem_get(self.abi.SCREEN_RAM, cols * VIC_SCREEN_ROWS, self.screen_bank)
        pad = b"\x20" * (cols * max(0, ROWS - VIC_SCREEN_ROWS))
        return raw + pad

    def colors(self) -> bytes:
        return b"\x01" * (self.port.screen_cols * ROWS)

    def read_map(self) -> bytes:
        size = self.abi.hal_layout_map_cols * self.abi.hal_layout_map_rows
        return self._read_blk5_sram(VIC_BANK_AUXDATA, self.abi.MAP_BASE, size)

    def write_map_byte(self, offset: int, value: int) -> None:
        self._write_blk5_sram(VIC_BANK_AUXDATA, self.abi.MAP_BASE + offset, bytes([value]))

    def screenshot(self, path: Path) -> bool:
        self.mon.screenshot(path)
        return True


class Vic20P3Game(Vic20Game):
    """``Game`` driver for VIC-20 + Penultimate+3dcr 280 KB under patched ``xvic``."""

    def _write_p3_bank(self, bank: int) -> None:
        self._write_ultimem(P3_BANK_REG, bytes([bank]))

    def _with_p3_bank(self, bank: int, op):
        try:
            self._write_p3_bank(bank)
            return op()
        finally:
            self._write_p3_bank(P3_BANK_ACTIVE)

    def _read_p3_bank(self, bank: int, addr: int, length: int) -> bytes:
        return self._with_p3_bank(bank, lambda: self.mon.mem_get(addr, length, self.ram))

    def _read_blk5_sram(self, bank: int, addr: int, length: int) -> bytes:
        if bank == VIC_BANK_RUNTIME:
            return self._read_p3_bank(P3_BANK_MAP_RUNTIME, addr - P3_RUNTIME_OFFSET, length)
        if bank == VIC_BANK_AUXDATA:
            return self._read_p3_bank(P3_BANK_MAP_RUNTIME, addr, length)
        raise ValueError(f"unsupported VIC-20 P3DCR BLK5 bank {bank}")

    def _write_blk5_sram(self, bank: int, addr: int, data: bytes) -> None:
        if bank == VIC_BANK_AUXDATA:
            self._with_p3_bank(P3_BANK_MAP_RUNTIME, lambda: self.mon.mem_set(addr, data, self.ram))
            return
        raise ValueError(f"unsupported VIC-20 P3DCR BLK5 bank {bank}")

    def _read_blk3_sram(self, bank: int, addr: int, length: int) -> bytes:
        if bank == VIC_BANK_BLK3_MAIN:
            return self._read_p3_bank(P3_BANK_BLK3, addr - P3_BLK3_OFFSET, length)
        raise ValueError(f"unsupported VIC-20 P3DCR BLK3 bank {bank}")
