#!/usr/bin/env python3
"""Pack Moria8 VIC-20 UltiMem 8 MB Flash image (.bin, .crt via cartconv -t um, and .zip)."""

from __future__ import annotations

import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

TOOLS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))
import version_info  # noqa: E402

BANK_SIZE = 0x2000  # 8 KB
TOTAL_BANKS = 1024  # 8 MB retail UltiMem Flash
IMAGE_SIZE = BANK_SIZE * TOTAL_BANKS  # 8,388,608 B

BANK0_BOOT_LIMIT = 0x0800
BANK0_FONT_L_OFF = 0x0800
BANK0_FONT_R_OFF = 0x0C00
BANK0_TITLE_OFF = 0x1000
BANK0_TITLE_LIMIT = 0x0400
BANK0_LICENSE_OFF = 0x1400
BANK0_LICENSE_LIMIT = 0x0200
BANK0_SRCOFFER_OFF = 0x1600
BANK0_SRCOFFER_LIMIT = 0x0300
BANK0_DESC_OFF = 0x1900
BANK0_DESC_LIMIT = 0x0100

RESIDENT_BANK_FIRST = 1
RESIDENT_BANK_LAST = 3
RESIDENT_FLASH_CAP = (RESIDENT_BANK_LAST - RESIDENT_BANK_FIRST + 1) * BANK_SIZE

BANK_BLK3_MON = 4
BANK_RUNTIME = 5
# Banks 6..15: Overlays 1..10 (8 KB each at $A000-$BFFF)
# Bank 16: HomeOverlay ($A000-$AFFF) + TitleOverlay ($B000-$BFFF)
# Bank 17: StorageOverlay ($A000-$BFFF)
# Bank 18: VicBlk3Aux ($6000-$7FFF)
OVERLAY_SLOTS: tuple[tuple[int, str, int, int], ...] = (
    (6, "ovl.start", 0xA000, 0x2000),
    (7, "ovl.town", 0xA000, 0x2000),
    (8, "ovl.death", 0xA000, 0x2000),
    (9, "ovl.gen", 0xA000, 0x2000),
    (10, "ovl.help", 0xA000, 0x2000),
    (11, "ovl.ui", 0xA000, 0x2000),
    (12, "ovl.items", 0xA000, 0x2000),
    (13, "ovl.spell", 0xA000, 0x2000),
    (14, "ovl.modal", 0xA000, 0x2000),
    (15, "ovl.chest", 0xA000, 0x2000),
    (16, "ovl.home", 0xA000, 0x1000),
    (16, "ovl.title", 0xB000, 0x1000),
    (17, "ovl.storage", 0xA000, 0x2000),
)
BANK_BLK3_AUX = 18
BANK_LEGAL_EXT = 19
BANK_AUXDATA = 20
BANK_HUFFDATA = 21
BANK_CATALOG = 22
BANK_ITEM_CAT = 23

BANK19_LEGAL_LIMIT = 0x1000
BANK19_EXT_OFF = 0x1000
BANK19_EXT_LIMIT = 0x1000


def strip_prg_header(raw: bytes, label: str, expected_addr: int | None = None) -> tuple[int, bytes]:
    if len(raw) < 2:
        raise ValueError(f"{label}: PRG file shorter than 2 bytes ({len(raw)})")
    load_addr = raw[0] | (raw[1] << 8)
    if expected_addr is not None and load_addr != expected_addr:
        raise ValueError(f"{label}: expected PRG load address ${expected_addr:04X}, got ${load_addr:04X}")
    return load_addr, raw[2:]


def format_legal_asset(raw: bytes, label: str, max_bytes: int) -> bytes:
    # Normalize LF -> CR ($0D) for core/6502/ui_legal.s and NUL-terminate.
    text = raw.replace(b"\r\n", b"\n").replace(b"\n", b"\r") + b"\x00"
    if len(text) > max_bytes:
        raise ValueError(f"{label}: normalized size {len(text)} exceeds limit {max_bytes}")
    return text


def pack_stream_across_banks(
    image: bytearray,
    start_bank: int,
    end_bank: int,
    chunks: list[tuple[str, int, bytes]],
) -> bytes:
    """Pack (label, dst_addr, payload) into Flash banks [start_bank..end_bank] without crossing 8 KB boundaries."""
    cur_bank = start_bank
    cur_off = 0
    descriptors = bytearray()

    for label, dst_addr, data in chunks:
        pos = 0
        rem = len(data)
        dst = dst_addr
        while rem > 0:
            if cur_off >= BANK_SIZE:
                cur_bank += 1
                cur_off = 0
            if cur_bank > end_bank:
                raise ValueError(
                    f"{label}: resident payload overflowed Flash Banks {start_bank}..{end_bank} "
                    f"({rem} B remaining)"
                )
            avail = BANK_SIZE - cur_off
            take = min(rem, avail)
            flash_off = cur_bank * BANK_SIZE + cur_off
            image[flash_off : flash_off + take] = data[pos : pos + take]
            # Descriptor: src_bank(1), src_addr(2 LE in $A000-$BFFF), dst_addr(2 LE), length(2 LE)
            src_addr = 0xA000 + cur_off
            descriptors.extend(struct.pack("<BHHH", cur_bank, src_addr, dst, take))
            cur_off += take
            pos += take
            dst += take
            rem -= take

    descriptors.append(0xFF)
    if len(descriptors) > BANK0_DESC_LIMIT:
        raise ValueError(f"Boot copy descriptor table {len(descriptors)} B exceeds {BANK0_DESC_LIMIT} B")
    return bytes(descriptors)


def build_ultimem_image(
    build_dir: Path,
    data_dir: Path,
    out_bin: Path,
    out_crt: Path | None = None,
    cartconv: str = "cartconv",
    cart_name: str = "MORIA8 VIC-20",
) -> dict[str, int]:
    """Assemble the 8 MB UltiMem binary and optionally convert to .crt via cartconv."""
    image = bytearray([0xFF] * IMAGE_SIZE)

    boot_raw = (build_dir / "boot.bin").read_bytes()
    if len(boot_raw) > BANK0_BOOT_LIMIT:
        raise ValueError(f"boot.bin ({len(boot_raw)} B) exceeds ${BANK0_BOOT_LIMIT:04X}")
    image[0 : len(boot_raw)] = boot_raw

    font_l = (build_dir / "font_4x8_left.bin").read_bytes()
    font_r = (build_dir / "font_4x8_right.bin").read_bytes()
    if len(font_l) != 1024 or len(font_r) != 1024:
        raise ValueError(f"Invalid 4x8 font sizes: left={len(font_l)}, right={len(font_r)}")
    image[BANK0_FONT_L_OFF : BANK0_FONT_L_OFF + 1024] = font_l
    image[BANK0_FONT_R_OFF : BANK0_FONT_R_OFF + 1024] = font_r

    _, title_data = strip_prg_header((build_dir / "title.prg").read_bytes(), "title.prg")
    if len(title_data) > BANK0_TITLE_LIMIT:
        raise ValueError(f"title.prg payload ({len(title_data)} B) exceeds {BANK0_TITLE_LIMIT}")
    image[BANK0_TITLE_OFF : BANK0_TITLE_OFF + len(title_data)] = title_data

    lic_bytes = format_legal_asset((data_dir / "LICENSE").read_bytes(), "LICENSE", BANK0_LICENSE_LIMIT)
    src_bytes = format_legal_asset((data_dir / "SOURCE-OFFER").read_bytes(), "SOURCE-OFFER", BANK0_SRCOFFER_LIMIT)
    image[BANK0_LICENSE_OFF : BANK0_LICENSE_OFF + len(lic_bytes)] = lic_bytes
    image[BANK0_SRCOFFER_OFF : BANK0_SRCOFFER_OFF + len(src_bytes)] = src_bytes

    low_addr, low_data = strip_prg_header((build_dir / "vic.lowtramp").read_bytes(), "vic.lowtramp", 0x0B00)
    res_addr, res_data = strip_prg_header((build_dir / "moria8.res.prg").read_bytes(), "moria8.res.prg", 0x2400)
    b3_addr, b3_data = strip_prg_header((build_dir / "vic.blk3main").read_bytes(), "vic.blk3main", 0x6000)
    descs = pack_stream_across_banks(
        image,
        RESIDENT_BANK_FIRST,
        RESIDENT_BANK_LAST,
        [
            ("vic.lowtramp", low_addr, low_data),
            ("moria8.res.prg", res_addr, res_data),
            ("vic.blk3main", b3_addr, b3_data),
        ],
    )
    image[BANK0_DESC_OFF : BANK0_DESC_OFF + len(descs)] = descs

    stats: dict[str, int] = {
        "boot.bin": len(boot_raw),
        "title.prg": len(title_data),
        "vic.lowtramp": len(low_data),
        "moria8.res.prg": len(res_data),
        "vic.blk3main": len(b3_data),
    }

    def place_bank_prg(bank: int, filename: str, expected_addr: int = 0xA000, max_size: int = BANK_SIZE, bank_off: int = 0) -> None:
        _, payload = strip_prg_header((build_dir / filename).read_bytes(), filename, expected_addr)
        if len(payload) > max_size:
            raise ValueError(f"{filename} ({len(payload)} B) exceeds {max_size} B slot in bank {bank}")
        off = bank * BANK_SIZE + bank_off
        image[off : off + len(payload)] = payload
        stats[filename] = len(payload)

    place_bank_prg(BANK_BLK3_MON, "vic.blk3mon", 0x6000)
    place_bank_prg(BANK_RUNTIME, "vic.bank", 0xA000)
    for bank, ovl_name, expected_addr, max_size in OVERLAY_SLOTS:
        place_bank_prg(bank, ovl_name, expected_addr, max_size=max_size, bank_off=expected_addr - 0xA000)
    place_bank_prg(BANK_BLK3_AUX, "vic.blk3aux", 0x6000)

    _, legal_data = strip_prg_header((build_dir / "legalui").read_bytes(), "legalui", 0xA000)
    if len(legal_data) > BANK19_LEGAL_LIMIT:
        raise ValueError(f"legalui ({len(legal_data)} B) exceeds {BANK19_LEGAL_LIMIT}")
    b19_off = BANK_LEGAL_EXT * BANK_SIZE
    image[b19_off : b19_off + len(legal_data)] = legal_data
    stats["legalui"] = len(legal_data)

    ext_raw = (build_dir / "monster.ext").read_bytes()
    # monster.ext may be raw binary or PRG; accept $B000 PRG or raw 2,232 B
    if len(ext_raw) >= 2 and (ext_raw[0] | (ext_raw[1] << 8)) == 0xB000:
        ext_data = ext_raw[2:]
    else:
        ext_data = ext_raw
    if len(ext_data) > BANK19_EXT_LIMIT:
        raise ValueError(f"monster.ext ({len(ext_data)} B) exceeds {BANK19_EXT_LIMIT}")
    image[b19_off + BANK19_EXT_OFF : b19_off + BANK19_EXT_OFF + len(ext_data)] = ext_data
    stats["monster.ext"] = len(ext_data)

    _, aux_data = strip_prg_header((build_dir / "vic.auxdata").read_bytes(), "vic.auxdata", 0xAF00)
    if len(aux_data) > 0x1100:
        raise ValueError(f"vic.auxdata ({len(aux_data)} B) exceeds Bank 20 $AF00-$BFFF ($1100 B)")
    a_off = BANK_AUXDATA * BANK_SIZE + 0x0F00
    image[a_off : a_off + len(aux_data)] = aux_data
    stats["vic.auxdata"] = len(aux_data)
    place_bank_prg(BANK_HUFFDATA, "vic.huffdata", 0xA000)

    cat_raw = (build_dir / "monster.cat").read_bytes()
    if len(cat_raw) >= 2 and (cat_raw[0] | (cat_raw[1] << 8)) == 0xA000:
        cat_data = cat_raw[2:]
    else:
        cat_data = cat_raw
    if len(cat_data) > BANK_SIZE:
        raise ValueError(f"monster.cat ({len(cat_data)} B) exceeds 8 KB")
    c_off = BANK_CATALOG * BANK_SIZE
    image[c_off : c_off + len(cat_data)] = cat_data
    stats["monster.cat"] = len(cat_data)

    icat_raw = (build_dir / "item.cat").read_bytes()
    if len(icat_raw) >= 2 and (icat_raw[0] | (icat_raw[1] << 8)) == 0xA000:
        icat_data = icat_raw[2:]
    else:
        icat_data = icat_raw
    if len(icat_data) > BANK_SIZE:
        raise ValueError(f"item.cat ({len(icat_data)} B) exceeds 8 KB")
    i_off = BANK_ITEM_CAT * BANK_SIZE
    image[i_off : i_off + len(icat_data)] = icat_data
    stats["item.cat"] = len(icat_data)

    out_bin.parent.mkdir(parents=True, exist_ok=True)
    out_bin.write_bytes(image)

    if out_crt is not None:
        out_crt.parent.mkdir(parents=True, exist_ok=True)
        res = subprocess.run(
            [cartconv, "-b", "-t", "um", "-n", cart_name, "-i", str(out_bin), "-o", str(out_crt)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"cartconv failed ({res.returncode}): {res.stdout}{res.stderr}")

    return stats


def build_release_zip(out_zip: Path, out_crt: Path, out_bin: Path, data_dir: Path) -> None:
    resolved = version_info.resolve_versions(REPO_ROOT / "version.json", ports=("vic20",))
    ver = resolved.port("vic20").display
    readme = (
        f"Moria8 {ver} - Commodore VIC-20 (UltiMem 8 MB)\n"
        "\n"
        "Requirements:\n"
        "  - Commodore VIC-20 (stock unexpanded 5 KB or larger, NTSC or PAL)\n"
        "  - UltiMem 8 MB (or VICE xvic -cartcrt moria8-vic20.crt -umwriteback)\n"
        "\n"
        "Persistence:\n"
        "  - Diskless default: 4 Save Slots + Hall of Fame stored in UltiMem Flash.\n"
        "  - Optional IEC Floppy: press 'D' on the Title screen to select Drive 8-11 (.d64).\n"
        "\n"
        "Controls:\n"
        "  - Standard Moria8 keyboard commands (hjklyubn / cursors, '?' Help).\n"
    ).encode("ascii")

    out_zip.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.write(out_crt, arcname="moria8-vic20.crt")
        zf.write(out_bin, arcname="moria8-vic20.bin")
        zf.write(data_dir / "LICENSE", arcname="LICENSE")
        zf.write(data_dir / "SOURCE-OFFER", arcname="SOURCE-OFFER")
        zf.writestr("README.TXT", readme)


def _make_prg(load_addr: int, payload: bytes) -> bytes:
    return struct.pack("<H", load_addr) + payload


class _SelfTest(unittest.TestCase):
    def test_pack_and_bounds(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bdir = root / "build"
            ddir = root / "data"
            bdir.mkdir()
            ddir.mkdir()
            (ddir / "LICENSE").write_text("MIT License\nLine 2\n", encoding="utf-8")
            (ddir / "SOURCE-OFFER").write_text("Source Offer\nLine 2\n", encoding="utf-8")

            (bdir / "boot.bin").write_bytes(b"\xEA" * 256)
            (bdir / "font_4x8_left.bin").write_bytes(b"\xF0" * 1024)
            (bdir / "font_4x8_right.bin").write_bytes(b"\x0F" * 1024)
            (bdir / "title.prg").write_bytes(_make_prg(0x2000, b"\x01\x02\x03\xFF"))
            (bdir / "vic.lowtramp").write_bytes(_make_prg(0x0B00, b"\x60" * 400))
            (bdir / "moria8.res.prg").write_bytes(_make_prg(0x2400, b"\x60" * 12000))
            (bdir / "vic.blk3main").write_bytes(_make_prg(0x6000, b"\x60" * 6000))
            (bdir / "vic.blk3mon").write_bytes(_make_prg(0x6000, b"\x60" * 4096))
            (bdir / "vic.blk3aux").write_bytes(_make_prg(0x6000, b"\x60" * 4096))
            (bdir / "vic.bank").write_bytes(_make_prg(0xA000, b"\x60" * 4096))
            for _, ovl, expected_addr, _ in OVERLAY_SLOTS:
                (bdir / ovl).write_bytes(_make_prg(expected_addr, b"\x60" * 2048))
            (bdir / "legalui").write_bytes(_make_prg(0xA000, b"\x60" * 1024))
            (bdir / "monster.ext").write_bytes(b"\x11" * 2232)
            (bdir / "vic.auxdata").write_bytes(_make_prg(0xAF00, b"\x22" * 2048))
            (bdir / "vic.huffdata").write_bytes(_make_prg(0xA000, b"\x33" * 4096))
            (bdir / "monster.cat").write_bytes(b"\x44" * 5976)
            (bdir / "item.cat").write_bytes(b"\x55" * 7478)

            out_bin = root / "out.bin"
            out_crt = root / "out.crt" if shutil.which("cartconv") else None
            stats = build_ultimem_image(bdir, ddir, out_bin, out_crt=out_crt)
            raw = out_bin.read_bytes()
            self.assertEqual(len(raw), IMAGE_SIZE)
            self.assertEqual(stats["moria8.res.prg"], 12000)
            self.assertEqual(stats["vic.blk3main"], 6000)
            self.assertEqual(raw[BANK0_LICENSE_OFF : BANK0_LICENSE_OFF + 20], b"MIT License\rLine 2\r\x00")
            # Banks 24..1023 must remain $FF
            self.assertEqual(raw[24 * BANK_SIZE :], b"\xFF" * ((TOTAL_BANKS - 24) * BANK_SIZE))
            if out_crt is not None:
                self.assertTrue(out_crt.is_file())
                self.assertGreater(out_crt.stat().st_size, IMAGE_SIZE)

    def test_rejects_overflow_resident(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bdir = root / "build"
            ddir = root / "data"
            bdir.mkdir()
            ddir.mkdir()
            (ddir / "LICENSE").write_text("L\n", encoding="utf-8")
            (ddir / "SOURCE-OFFER").write_text("S\n", encoding="utf-8")
            (bdir / "boot.bin").write_bytes(b"\xEA" * 64)
            (bdir / "font_4x8_left.bin").write_bytes(b"\x00" * 1024)
            (bdir / "font_4x8_right.bin").write_bytes(b"\x00" * 1024)
            (bdir / "title.prg").write_bytes(_make_prg(0x2000, b"\xFF"))
            (bdir / "vic.lowtramp").write_bytes(_make_prg(0x0B00, b"\x60" * 500))
            (bdir / "moria8.res.prg").write_bytes(_make_prg(0x2400, b"\x60" * (RESIDENT_FLASH_CAP)))
            (bdir / "vic.blk3main").write_bytes(_make_prg(0x6000, b"\x60" * 512))
            with self.assertRaises(ValueError):
                build_ultimem_image(bdir, ddir, root / "out.bin")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run internal self-tests.")
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--data-dir", type=Path, default=REPO_ROOT / "data")
    parser.add_argument("--out-bin", type=Path)
    parser.add_argument("--out-crt", type=Path)
    parser.add_argument("--out-zip", type=Path)
    parser.add_argument("--cartconv", default="cartconv")
    args = parser.parse_args()

    if args.selftest:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(_SelfTest)
        res = unittest.TextTestRunner(verbosity=1).run(suite)
        return 0 if res.wasSuccessful() else 1

    if not args.build_dir or not args.out_bin:
        parser.error("--build-dir and --out-bin are required unless --selftest is given")

    stats = build_ultimem_image(args.build_dir, args.data_dir, args.out_bin, args.out_crt, args.cartconv)
    if args.out_zip:
        if not args.out_crt:
            parser.error("--out-zip requires --out-crt")
        build_release_zip(args.out_zip, args.out_crt, args.out_bin, args.data_dir)
    print(f"UltiMem 8 MB packed OK: resident={stats['moria8.res.prg']} B, lowtramp={stats['vic.lowtramp']} B")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
