"""Disk image helpers and Hall of Fame binary parsing for ``playtest-disk``.

Covers Apple IIe ProDOS (``.po`` via AppleCommander ``ac``), Atari 8-bit DOS 2.5
(``.atr``), Acorn BBC Master DFS (``.ssd``), and the cross-port ``MH\\x01`` Hall
of Fame record format.
"""

from __future__ import annotations

import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AC_BIN = ROOT / "tools" / "applecommander" / "ac"
MAKE_ATR = ROOT / "tools" / "make_atr.py"
MAKE_SSD = ROOT / "tools" / "make_ssd.py"

HISCORE_MAGIC = b"MH\x01"
HISCORE_MAX_ENTRIES = 10
HISCORE_ENTRY_SIZE = 23


def parse_hiscore(data: bytes) -> list[dict[str, int | str]]:
    """Parse a serialized Hall of Fame blob (``MH\\x01<count>`` + 23-byte entries)."""
    if len(data) < 4 or data[:3] != HISCORE_MAGIC:
        raise ValueError(f"invalid Hall of Fame header: {data[:4]!r}")
    count = data[3]
    if count > HISCORE_MAX_ENTRIES:
        raise ValueError(f"invalid Hall of Fame count {count}")
    expected_min = 4 + count * HISCORE_ENTRY_SIZE
    if len(data) < expected_min:
        raise ValueError(f"Hall of Fame truncated: got {len(data)} bytes, expected at least {expected_min}")
    entries: list[dict[str, int | str]] = []
    for idx in range(count):
        base = 4 + idx * HISCORE_ENTRY_SIZE
        raw_name = data[base : base + 16]
        name = raw_name.split(b"\x00", 1)[0].decode("latin1").rstrip()
        score = data[base + 16] | (data[base + 17] << 8) | (data[base + 18] << 16)
        entries.append({
            "name": name,
            "raw_name": raw_name,
            "score": score,
            "level": data[base + 19],
            "max_dlvl": data[base + 20],
            "race": data[base + 21],
            "cls": data[base + 22],
        })
    return entries


# -- Apple IIe ProDOS (.po) ----------------------------------------------------

def _run_ac(*args: str, capture: bool = False) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(
        [str(AC_BIN), *args],
        check=True,
        stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
        stderr=subprocess.PIPE if capture else subprocess.DEVNULL,
    )


def blank_po(path: Path, vol: str = "SAVE1") -> Path:
    path.unlink(missing_ok=True)
    _run_ac("-pro140", str(path), vol)
    return path


def po_files(image: Path) -> list[str]:
    listing = _run_ac("-ls", str(image), capture=True).stdout.decode("latin1")
    names: list[str] = []
    for line in listing.splitlines()[1:]:
        stripped = line.strip()
        if not stripped or stripped.startswith("ProDOS format"):
            continue
        names.append(stripped.split()[0])
    return names


def po_read(image: Path, name: str) -> bytes | None:
    if name not in po_files(image):
        return None
    return _run_ac("-g", str(image), name, capture=True).stdout


def po_delete_file(image: Path, name: str) -> None:
    _run_ac("-d", str(image), name)


def po_set_free_blocks(image: Path, keep_free: int) -> bytes:
    """Keep only ``keep_free`` free blocks in ProDOS volume bitmap block 6.

    Returns the original 512-byte bitmap block so callers can restore it.
    """
    raw = bytearray(image.read_bytes())
    off = 6 * 512
    orig = bytes(raw[off : off + 512])
    bm = bytearray(orig)
    free_blks = [b for b in range(7, 280) if bm[b >> 3] & (1 << (7 - (b & 7)))]
    for b in free_blks[keep_free:]:
        bm[b >> 3] &= (~(1 << (7 - (b & 7)))) & 0xFF
    raw[off : off + 512] = bm
    image.write_bytes(raw)
    return orig


# -- Atari 8-bit DOS 2.5 (.atr) -----------------------------------------------

ATR_HDR = 16
ATR_SEC = 128


def blank_atr(path: Path) -> Path:
    path.unlink(missing_ok=True)
    subprocess.run([sys.executable, "-B", str(MAKE_ATR), "--blank-disk", "-o", str(path)],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return path


def _atr_sec(data: bytes, sec: int) -> bytes:
    start = ATR_HDR + (sec - 1) * ATR_SEC
    return data[start : start + ATR_SEC]


def atr_list(image: Path) -> dict[str, tuple[int, int, int, int, int]]:
    """Return active DOS 2.5 directory entries: ``name -> (flags, count, start_sec, dir_sec, off)``."""
    data = image.read_bytes()
    out: dict[str, tuple[int, int, int, int, int]] = {}
    for dir_sec in range(361, 369):
        sec_bytes = _atr_sec(data, dir_sec)
        for idx in range(8):
            off = idx * 16
            flags, count, start_sec, raw8, raw3 = struct.unpack("<BHH8s3s", sec_bytes[off : off + 16])
            if flags == 0:
                return out
            if flags & 0x80:
                continue
            stem = raw8.decode("ascii", errors="replace").rstrip()
            ext = raw3.decode("ascii", errors="replace").rstrip()
            name = f"{stem}.{ext}" if ext else stem
            out[name] = (flags, count, start_sec, dir_sec, off)
    return out


def atr_read(image: Path, name: str) -> bytes | None:
    entries = atr_list(image)
    entry = entries.get(name.upper())
    if entry is None:
        return None
    data = image.read_bytes()
    _, count, sec, _, _ = entry
    out = bytearray()
    seen: set[int] = set()
    for _ in range(max(count, 1)):
        if sec <= 0 or sec > 1040 or sec in seen:
            break
        seen.add(sec)
        buf = _atr_sec(data, sec)
        nbytes = min(buf[0x7D], 125)
        if nbytes == 0 and len(out) == 0:
            return b""
        out.extend(buf[:nbytes])
        sec = ((buf[0x7E] & 0x03) << 8) | buf[0x7F]
    return bytes(out)


def atr_delete_file(image: Path, name: str) -> None:
    """Mark ``name`` deleted (`$80`) in its DOS 2.5 directory entry."""
    entries = atr_list(image)
    entry = entries.get(name.upper())
    if entry is None:
        raise FileNotFoundError(f"{name} not in {image}")
    _, _, _, dir_sec, off = entry
    raw = bytearray(image.read_bytes())
    byte_pos = ATR_HDR + (dir_sec - 1) * ATR_SEC + off
    raw[byte_pos] |= 0x80
    image.write_bytes(raw)


def atr_lock_file(image: Path, name: str) -> None:
    """Set DOS 2.5 read-only/locked bit (`$20`) on ``name``."""
    entries = atr_list(image)
    entry = entries.get(name.upper())
    if entry is None:
        raise FileNotFoundError(f"{name} not in {image}")
    _, _, _, dir_sec, off = entry
    raw = bytearray(image.read_bytes())
    byte_pos = ATR_HDR + (dir_sec - 1) * ATR_SEC + off
    raw[byte_pos] |= 0x20
    image.write_bytes(raw)


def atr_set_file_count(image: Path, name: str, count: int) -> int:
    """Override the sector-count field of ``name`` in DOS 2.5 directory; returns previous count."""
    entries = atr_list(image)
    entry = entries.get(name.upper())
    if entry is None:
        raise FileNotFoundError(f"{name} not in {image}")
    _, old_count, _, dir_sec, off = entry
    raw = bytearray(image.read_bytes())
    byte_pos = ATR_HDR + (dir_sec - 1) * ATR_SEC + off + 1
    struct.pack_into("<H", raw, byte_pos, count)
    image.write_bytes(raw)
    return old_count


# -- BBC Master Acorn DFS (.ssd) ----------------------------------------------

def blank_ssd(path: Path) -> Path:
    path.unlink(missing_ok=True)
    subprocess.run([sys.executable, "-B", str(MAKE_SSD), "--blank-disk", str(path)],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return path


def ssd_files(image: Path) -> dict[str, tuple[str, int, int, int]]:
    """Return Acorn DFS catalog entries: ``'DIR.NAME' -> (dir_flag, length, start_sec, idx)``."""
    data = image.read_bytes()
    count = data[0x105] // 8
    out: dict[str, tuple[str, int, int, int]] = {}
    for i in range(count):
        o0 = 8 + i * 8
        o1 = 0x108 + i * 8
        name = data[o0 : o0 + 7].decode("ascii", errors="replace").rstrip()
        dir_byte = data[o0 + 7]
        dir_ch = chr(dir_byte & 0x7F)
        b4, b5, b6, b7 = data[o1 + 4 : o1 + 8]
        length = b4 + (b5 << 8) + (((b6 >> 4) & 3) << 16)
        start_sec = b7 + ((b6 & 3) << 8)
        out[f"{dir_ch}.{name}"] = (chr(dir_byte & 0x7F), length, start_sec, i)
    return out


def ssd_read(image: Path, name: str) -> bytes | None:
    key = name if "." in name else f"$.{name}"
    entry = ssd_files(image).get(key.upper())
    if entry is None:
        return None
    _, length, start_sec, _ = entry
    data = image.read_bytes()
    off = start_sec * 256
    return data[off : off + length]


def ssd_make_image(entries: list[tuple[int, str, int, int, bytes]]) -> bytes:
    """Build an 800-sector Acorn DFS ``.ssd`` matching ``platforms/bbcmaster/harness_smoke.py``."""
    img = bytearray(800 * 256)
    img[:6] = b"M8SAVE"
    for idx, (dir_byte, name, length, start_sec, payload) in enumerate(entries):
        o0 = 8 + idx * 8
        img[o0 : o0 + 7] = name.ljust(7)[:7].encode("ascii")
        img[o0 + 7] = dir_byte
        o1 = 0x108 + idx * 8
        img[o1 + 4] = length & 0xFF
        img[o1 + 5] = (length >> 8) & 0xFF
        img[o1 + 6] = (3 << 6) | (((length >> 16) & 3) << 4) | (3 << 2) | ((start_sec >> 8) & 3)
        img[o1 + 7] = start_sec & 0xFF
        if payload:
            img[start_sec * 256 : start_sec * 256 + len(payload)] = payload
    img[0x105] = len(entries) * 8
    img[0x106] = (3 << 4) | 0x03
    img[0x107] = 0x20
    img[2 * 256 : 2 * 256 + 6] = b"M8SAVE"
    return bytes(img)


def ssd_lock_file(image: Path, name: str) -> None:
    key = name if "." in name else f"$.{name}"
    entry = ssd_files(image).get(key.upper())
    if entry is None:
        raise FileNotFoundError(f"{key} not in {image}")
    _, _, _, idx = entry
    raw = bytearray(image.read_bytes())
    raw[8 + idx * 8 + 7] |= 0x80
    image.write_bytes(raw)


# -- VIC-20 UltiMem Flash CRT (.crt) ------------------------------------------

VIC20_CRT_HDR_SIZE = 64
VIC20_CRT_CHIP_HDR_SIZE = 16
VIC20_FLASH_SLOT0_BANK = 24
VIC20_FLASH_BANK_STEP = 8
VIC20_FLASH_BANK_SIZE = 0x2000


def crt_read_bank(image: Path, bank: int) -> bytes | None:
    """Return the ROM/Flash payload for ``bank`` from a VIC-20 UltiMem ``.crt``."""
    data = image.read_bytes()
    if len(data) < VIC20_CRT_HDR_SIZE or not data.startswith(b"VIC20 CARTRIDGE"):
        return None
    pos = VIC20_CRT_HDR_SIZE
    while pos + VIC20_CRT_CHIP_HDR_SIZE <= len(data):
        magic, pkt_len, _chip_type, chip_bank, _load_addr, rom_size = struct.unpack(
            ">4sIHHHH", data[pos : pos + VIC20_CRT_CHIP_HDR_SIZE]
        )
        if magic != b"CHIP" or pkt_len < VIC20_CRT_CHIP_HDR_SIZE or pos + pkt_len > len(data):
            break
        payload_len = min(rom_size, pkt_len - VIC20_CRT_CHIP_HDR_SIZE)
        payload_start = pos + VIC20_CRT_CHIP_HDR_SIZE
        if chip_bank == bank:
            return data[payload_start : payload_start + payload_len]
        pos += pkt_len
    return None


def crt_write_banks(image: Path, start_bank: int, payload: bytes) -> None:
    """Patch contiguous 8 KB Flash banks starting at ``start_bank`` in-place in a
    private VIC-20 UltiMem ``.crt`` copy (validates all offsets before writing)."""
    if not payload or len(payload) % VIC20_FLASH_BANK_SIZE != 0:
        raise ValueError(
            f"UltiMem flash payload must be a positive multiple of {VIC20_FLASH_BANK_SIZE} bytes, got {len(payload)}"
        )
    bank_count = len(payload) // VIC20_FLASH_BANK_SIZE
    offsets: dict[int, int] = {}
    with image.open("r+b") as fh:
        file_size = fh.seek(0, 2)
        fh.seek(0)
        hdr = fh.read(VIC20_CRT_HDR_SIZE)
        if len(hdr) < VIC20_CRT_HDR_SIZE or not hdr.startswith(b"VIC20 CARTRIDGE"):
            raise ValueError(f"{image} is not a VIC-20 UltiMem .crt image")
        pos = VIC20_CRT_HDR_SIZE
        while True:
            chip_hdr = fh.read(VIC20_CRT_CHIP_HDR_SIZE)
            if len(chip_hdr) < VIC20_CRT_CHIP_HDR_SIZE:
                break
            magic, pkt_len, _chip_type, chip_bank, _load_addr, rom_size = struct.unpack(
                ">4sIHHHH", chip_hdr
            )
            if magic != b"CHIP" or pkt_len < VIC20_CRT_CHIP_HDR_SIZE or pos + pkt_len > file_size:
                break
            payload_len = min(rom_size, pkt_len - VIC20_CRT_CHIP_HDR_SIZE)
            payload_pos = pos + VIC20_CRT_CHIP_HDR_SIZE
            if start_bank <= chip_bank < start_bank + bank_count:
                if payload_len != VIC20_FLASH_BANK_SIZE:
                    raise ValueError(
                        f"UltiMem bank {chip_bank} in {image} has unexpected size {payload_len} "
                        f"(expected {VIC20_FLASH_BANK_SIZE})"
                    )
                offsets[chip_bank] = payload_pos
            pos += pkt_len
            fh.seek(pos)
        missing = [b for b in range(start_bank, start_bank + bank_count) if b not in offsets]
        if missing:
            raise ValueError(f"UltiMem CRT {image} missing bank(s) {missing}")
        for bank in range(start_bank, start_bank + bank_count):
            slice_off = (bank - start_bank) * VIC20_FLASH_BANK_SIZE
            fh.seek(offsets[bank])
            fh.write(payload[slice_off : slice_off + VIC20_FLASH_BANK_SIZE])
        fh.flush()


def crt_parse_flash_record(raw: bytes, magic: bytes) -> bytes | None:
    """Decode an UltiMem Flash sector header (8-byte magic + little-endian uint16 len)."""
    if len(raw) < 10 or raw[:8] != magic:
        return None
    (length,) = struct.unpack("<H", raw[8:10])
    if length == 0 or 10 + length > len(raw):
        return None
    return raw[10 : 10 + length]


def crt_read_slot(image: Path, slot: int) -> bytes | None:
    """Read Save V3 payload from UltiMem Flash slot ``0..3`` inside ``image``."""
    if not 0 <= slot < 4:
        raise ValueError(f"slot must be 0..3, got {slot}")
    raw = crt_read_bank(image, VIC20_FLASH_SLOT0_BANK + slot * VIC20_FLASH_BANK_STEP)
    if raw is None:
        return None
    payload = crt_parse_flash_record(raw, f"M8VCS{slot}".encode("ascii") + b"\x01\x00")
    if payload is None or not payload.startswith(b"M8SV"):
        return None
    return payload
