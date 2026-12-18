#!/usr/bin/env python3
"""Pack Moria8 VIC-20 Penultimate+3dcr (280 KB + SD2IEC) bank files, .d64, and release .zip."""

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

LOAD_ADDR = 0x2000
MAX_PKG_PAYLOAD = 24 * 1024  # 24 KB ($2000-$7FFF) max per M8Bn.PRG


def strip_prg_header(raw: bytes, label: str, expected_addr: int | None = None) -> tuple[int, bytes]:
    if len(raw) < 2:
        raise ValueError(f"{label}: PRG file shorter than 2 bytes ({len(raw)})")
    load_addr = raw[0] | (raw[1] << 8)
    if expected_addr is not None and load_addr != expected_addr:
        raise ValueError(f"{label}: expected PRG load address ${expected_addr:04X}, got ${load_addr:04X}")
    return load_addr, raw[2:]


def raw_or_prg(raw: bytes, expected_addr: int | None = None) -> bytes:
    if len(raw) >= 2 and expected_addr is not None and (raw[0] | (raw[1] << 8)) == expected_addr:
        return raw[2:]
    return raw


def format_legal_asset(raw: bytes, label: str, max_bytes: int) -> bytes:
    text = raw.replace(b"\r\n", b"\n").replace(b"\n", b"\r") + b"\x00"
    if len(text) > max_bytes:
        raise ValueError(f"{label}: normalized size {len(text)} exceeds limit {max_bytes}")
    return text


def pack_bank_prg(pkg_name: str, chunks: list[tuple[str, int, int, bytes]]) -> bytes:
    """Pack (label, dst_bank, dst_addr, data) into a $2000-loaded M8Bn.PRG with 7-byte descriptors."""
    if not chunks:
        raise ValueError(f"{pkg_name}: empty chunk list")

    # Verify zero intra-bank address overlaps in this package
    placed_ranges: dict[int, list[tuple[int, int, str]]] = {}
    for label, dst_bank, dst_addr, data in chunks:
        if not data:
            raise ValueError(f"{pkg_name}/{label}: empty chunk")
        end_addr = dst_addr + len(data) - 1
        for p_start, p_end, p_lbl in placed_ranges.setdefault(dst_bank, []):
            if not (end_addr < p_start or dst_addr > p_end):
                raise ValueError(
                    f"{pkg_name}: Bank {dst_bank} overlap between {p_lbl} "
                    f"(${p_start:04X}-${p_end:04X}) and {label} (${dst_addr:04X}-${end_addr:04X})"
                )
        placed_ranges[dst_bank].append((dst_addr, end_addr, label))

    desc_table_len = len(chunks) * 7 + 1
    cur_off = desc_table_len
    descriptors = bytearray()
    payloads = bytearray()

    for label, dst_bank, dst_addr, data in chunks:
        descriptors.extend(struct.pack("<BHHH", dst_bank, cur_off, dst_addr, len(data)))
        payloads.extend(data)
        cur_off += len(data)
    descriptors.append(0xFF)

    body = bytes(descriptors) + bytes(payloads)
    if len(body) > MAX_PKG_PAYLOAD:
        raise ValueError(f"{pkg_name}: payload {len(body)} B exceeds {MAX_PKG_PAYLOAD} B (24 KB)")
    return struct.pack("<H", LOAD_ADDR) + body


def decode_itm2_strings(icat_bytes: bytes) -> tuple[int, list[bytes]]:
    """Decode all NUL-terminated raw screencode strings from 'ITM2' ITEM.CAT."""
    (
        magic,
        _total_size,
        item_count,
        ego_count,
        flav_count,
        _tok_count,
        stride,
        _num_costs,
        _num_weights,
        _num_dmgs,
        _num_wds,
        _num_flags,
        _num_bonuses,
        _num_effects,
        canon_max_len,
        canon_num_syms,
        blk_count,
        _off_records,
        _off_costs,
        off_blk_index,
        off_canon,
        off_stream,
    ) = struct.unpack_from("<4sHHBBBBBBBBBBBBBBHHHHH", icat_bytes, 0)
    if magic != b"ITM2":
        raise ValueError(f"ITEM.CAT bad magic: {magic!r}")

    blk_bitpos = struct.unpack_from(f"<{blk_count}H", icat_bytes, off_blk_index)
    canon_counts = icat_bytes[off_canon : off_canon + canon_max_len + 1]
    canon_syms = icat_bytes[off_canon + canon_max_len + 1 : off_canon + canon_max_len + 1 + canon_num_syms]
    stream = icat_bytes[off_stream:]

    def read_entry(entry_id: int) -> list[int]:
        bp = blk_bitpos[entry_id // stride]
        skip = entry_id % stride

        def read_sym(cur_bp: int) -> tuple[int, int]:
            code = 0
            idx = 0
            for bl in range(1, canon_max_len + 1):
                bit = (stream[cur_bp >> 3] >> (7 - (cur_bp & 7))) & 1
                cur_bp += 1
                code = (code << 1) | bit
                cnt = canon_counts[bl]
                if code < cnt:
                    return canon_syms[idx + code], cur_bp
                code -= cnt
                idx += cnt
            raise ValueError(f"Corrupt canonical Huffman stream at bit {cur_bp}")

        for _ in range(skip):
            while True:
                sym, bp = read_sym(bp)
                if sym == 0:
                    break
        out: list[int] = []
        while True:
            sym, bp = read_sym(bp)
            if sym == 0:
                return out
            out.append(sym)

    base_tok = item_count + ego_count + flav_count
    result: list[bytes] = []
    for entry_id in range(base_tok):
        expanded: list[int] = []
        for sym in read_entry(entry_id):
            if sym >= 0x80:
                expanded.extend(read_entry(base_tok + (sym - 0x80)))
            else:
                expanded.append(sym)
        result.append(bytes(expanded) + b"\x00")
    return off_blk_index, result


def build_p3_uncompressed_item_cat(icat_bytes: bytes) -> tuple[bytes, bytes]:
    """Emit uncompressed Bank 5 (hi=$A000-$BFFF tables+ptrs+strs, lo=$6400-$7FFF str spill)."""
    off_blk_index, strings = decode_itm2_strings(icat_bytes)
    prefix = icat_bytes[:off_blk_index]
    ptr_tbl_size = len(strings) * 2
    hi_str_base = 0xA000 + off_blk_index + ptr_tbl_size
    hi_rem = 0xC000 - hi_str_base
    if hi_rem < 0:
        raise ValueError(f"Bank 5 $A000 table+ptrs overflow ($A000 + {off_blk_index + ptr_tbl_size})")

    ptrs: list[int] = []
    hi_strs = bytearray()
    lo_strs = bytearray()
    for s in strings:
        if len(hi_strs) + len(s) <= hi_rem:
            ptrs.append(hi_str_base + len(hi_strs))
            hi_strs.extend(s)
        else:
            ptrs.append(0x6400 + len(lo_strs))
            lo_strs.extend(s)

    if len(lo_strs) > (0x8000 - 0x6400):
        raise ValueError(f"Bank 5 string spill {len(lo_strs)} B exceeds $6400-$7FFF ({0x8000 - 0x6400} B)")

    ptr_bytes = b"".join(struct.pack("<H", p) for p in ptrs)
    hi_blob = prefix + ptr_bytes + bytes(hi_strs)
    assert len(hi_blob) <= 8192
    return hi_blob, bytes(lo_strs)


def build_p3_bundle(
    build_dir: Path,
    data_dir: Path,
    sd_dir: Path,
    out_d64: Path | None = None,
    out_zip: Path | None = None,
    c1541: str = "c1541",
) -> dict[str, int]:
    """Assemble MORIA8.PRG, M8B0.PRG..M8B6.PRG, optional .d64, and Rule-7 .zip."""
    sd_dir.mkdir(parents=True, exist_ok=True)
    loader_bytes = (build_dir / "loader.prg").read_bytes()
    (sd_dir / "MORIA8.PRG").write_bytes(loader_bytes)

    def prg_payload(name: str, expected_addr: int) -> bytes:
        _, payload = strip_prg_header((build_dir / name).read_bytes(), name, expected_addr)
        return payload

    title_data = prg_payload("title.prg", 0x2000)
    if len(title_data) > 0x0400:
        raise ValueError(f"title.prg ({len(title_data)} B) exceeds 1024 B")
    lic_data = format_legal_asset((data_dir / "LICENSE").read_bytes(), "LICENSE", 0x0200)
    src_data = format_legal_asset((data_dir / "SOURCE-OFFER").read_bytes(), "SOURCE-OFFER", 0x0300)

    font_l = (build_dir / "font_4x8_left.bin").read_bytes()
    font_r = (build_dir / "font_4x8_right.bin").read_bytes()
    if len(font_l) != 1024 or len(font_r) != 1024:
        raise ValueError(f"Invalid font sizes: {len(font_l)}, {len(font_r)}")

    ext_data = raw_or_prg((build_dir / "monster.ext").read_bytes(), 0xB000)
    mcat_data = raw_or_prg((build_dir / "monster.cat").read_bytes(), 0xA000)
    icat_data = raw_or_prg((build_dir / "item.cat").read_bytes(), 0xA000)
    icat_p3_hi, icat_p3_lo = build_p3_uncompressed_item_cat(icat_data)

    packages: list[tuple[str, list[tuple[str, int, int, bytes]]]] = [
        (
            "M8B0",
            [
                ("p3.fixedb", 0, 0x0293, prg_payload("p3.fixedb", 0x0293)),
                ("p3.fixeda", 0, 0x0334, prg_payload("p3.fixeda", 0x0334)),
                ("vic.lowtramp", 0, 0x09C0, prg_payload("vic.lowtramp", 0x09C0)),
                ("moria8.res.prg", 0, 0x2400, prg_payload("moria8.res.prg", 0x2400)),
            ],
        ),
        (
            "M8B1",
            [
                ("vic.blk3main", 1, 0x2000, prg_payload("vic.blk3main", 0x6000)),
                ("vic.blk3mon", 1, 0x4000, prg_payload("vic.blk3mon", 0x6000)),
                ("vic.blk3aux", 1, 0x6000, prg_payload("vic.blk3aux", 0x6000)),
                ("p3.bank1", 1, 0xA000, prg_payload("p3.bank1", 0xA000)),
                ("font_4x8_left", 1, 0xA800, font_l),
                ("font_4x8_right", 1, 0xAC00, font_r),
            ],
        ),
        (
            "M8B2",
            [
                ("p3.bank2", 2, 0x0900, prg_payload("p3.bank2", 0x0900)),
                ("vic.bank", 2, 0x2000, prg_payload("vic.bank", 0xA000)),
                ("ovl.start", 2, 0x4000, prg_payload("ovl.start", 0xA000)),
                ("ovl.town", 2, 0x6000, prg_payload("ovl.town", 0xA000)),
                ("vic.auxdata", 2, 0xAF00, prg_payload("vic.auxdata", 0xAF00)),
            ],
        ),
        (
            "M8B3",
            [
                ("p3.bank3", 3, 0x0400, prg_payload("p3.bank3", 0x0400)),
                ("ovl.death", 3, 0x2000, prg_payload("ovl.death", 0xA000)),
                ("ovl.gen", 3, 0x4000, prg_payload("ovl.gen", 0xA000)),
                ("ovl.help", 3, 0x6000, prg_payload("ovl.help", 0xA000)),
                ("vic.huffdata", 3, 0xA000, prg_payload("vic.huffdata", 0xA000)),
            ],
        ),
        (
            "M8B4",
            [
                ("ovl.ui", 4, 0x2000, prg_payload("ovl.ui", 0xA000)),
                ("ovl.items", 4, 0x4000, prg_payload("ovl.items", 0xA000)),
                ("ovl.spell", 4, 0x6000, prg_payload("ovl.spell", 0xA000)),
                ("monster.cat", 4, 0xA000, mcat_data),
                ("ovl.modal", 5, 0x2000, prg_payload("ovl.modal", 0xA000)),
            ],
        ),
        (
            "M8B5",
            [
                ("ovl.chest", 5, 0x4000, prg_payload("ovl.chest", 0xA000)),
                ("p3.bank5", 5, 0x6000, prg_payload("p3.bank5", 0x6000)),
                ("item_p3_lo", 5, 0x6400, icat_p3_lo),
                ("item_p3_hi", 5, 0xA000, icat_p3_hi),
            ],
        ),
        (
            "M8B6",
            [
                ("title.prg", 6, 0x0400, title_data),
                ("LICENSE", 6, 0x0800, lic_data),
                ("SOURCE-OFFER", 6, 0x0A00, src_data),
                ("ovl.storage", 6, 0x2000, prg_payload("ovl.storage", 0xA000)),
                ("legalui", 6, 0x4000, prg_payload("legalui", 0xA000)),
                ("ovl.home", 6, 0x6000, prg_payload("ovl.home", 0xA000)),
                ("ovl.title", 6, 0x7000, prg_payload("ovl.title", 0xB000)),
                ("monster.ext", 6, 0xB000, ext_data),
            ],
        ),
    ]

    # Cross-package bank overlap check across all packages
    global_ranges: dict[int, list[tuple[int, int, str]]] = {}
    for pkg_name, chunks in packages:
        for label, dst_bank, dst_addr, data in chunks:
            end_addr = dst_addr + len(data) - 1
            for p_start, p_end, p_lbl in global_ranges.setdefault(dst_bank, []):
                if not (end_addr < p_start or dst_addr > p_end):
                    raise ValueError(
                        f"Cross-package Bank {dst_bank} overlap: {p_lbl} "
                        f"(${p_start:04X}-${p_end:04X}) vs {pkg_name}/{label} (${dst_addr:04X}-${end_addr:04X})"
                    )
            global_ranges[dst_bank].append((dst_addr, end_addr, f"{pkg_name}/{label}"))

    stats: dict[str, int] = {"MORIA8.PRG": len(loader_bytes)}
    pkg_files: list[tuple[str, Path]] = []
    for pkg_name, chunks in packages:
        prg = pack_bank_prg(pkg_name, chunks)
        p_path = sd_dir / f"{pkg_name}.PRG"
        p_path.write_bytes(prg)
        stats[pkg_name] = len(prg)
        pkg_files.append((pkg_name, p_path))

    d64_written = False
    if out_d64 is not None and shutil.which(c1541):
        out_d64.parent.mkdir(parents=True, exist_ok=True)
        out_d64.unlink(missing_ok=True)
        with tempfile.TemporaryDirectory(prefix="vic20_p3_seq_") as seq_tmp:
            seq_dir = Path(seq_tmp)
            lic_seq = seq_dir / "license.seq"
            src_seq = seq_dir / "source-offer.seq"
            lic_seq.write_bytes((data_dir / "LICENSE").read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r"))
            src_seq.write_bytes((data_dir / "SOURCE-OFFER").read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r"))
            args = [
                c1541,
                "-format", "moria8 p3,m8", "d64", str(out_d64),
                "-attach", str(out_d64),
                "-write", str(sd_dir / "MORIA8.PRG"), "moria8",
            ]
            for pkg_name, p_path in pkg_files:
                args.extend(["-write", str(p_path), pkg_name.lower()])
            args.extend([
                "-write", str(lic_seq), "license,s",
                "-write", str(src_seq), "source-offer,s",
            ])
            res = subprocess.run(args, capture_output=True)
            if res.returncode != 0:
                out = res.stdout.decode("latin1", errors="replace")
                err = res.stderr.decode("latin1", errors="replace")
                raise RuntimeError(f"c1541 failed ({res.returncode}): {out}{err}")
        d64_written = True

    if out_zip is not None:
        resolved = version_info.resolve_versions(REPO_ROOT / "version.json", ports=("vic20",))
        ver = resolved.port("vic20").display
        readme = (
            f"Moria8 {ver} - Commodore VIC-20 (Penultimate+3dcr 280 KB + SD2IEC)\n"
            "\n"
            "Requirements:\n"
            "  - Commodore VIC-20 (stock 5 KB or larger, NTSC or PAL)\n"
            "  - Penultimate+3dcr cartridge in 280K RAM mode\n"
            "\n"
            "How to Run (SD Card):\n"
            "  1. Copy MORIA8.PRG and M8B0.PRG..M8B6.PRG into a folder on your SD card\n"
            "     (or mount moria8-vic20-p3.d64).\n"
            "  2. In the Penultimate+3dcr menu, cycle RAM ('R') to 280K BASIC.\n"
            "  3. Enter the folder (@CD:MORIA8 or @CD:MORIA8-VIC20-P3.D64).\n"
            '  4. Run LOAD"MORIA8",8 (or /MORIA8) then RUN.\n'
            "\n"
            "Saves:\n"
            "  - Uses your SD2IEC / IEC Drive 8..11 (select D for Disk Setup).\n"
        ).encode("ascii")
        out_zip.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.write(sd_dir / "MORIA8.PRG", arcname="MORIA8.PRG")
            for pkg_name, p_path in pkg_files:
                zf.write(p_path, arcname=f"{pkg_name}.PRG")
            if d64_written and out_d64 is not None:
                zf.write(out_d64, arcname=out_d64.name)
            zf.write(data_dir / "LICENSE", arcname="LICENSE")
            zf.write(data_dir / "SOURCE-OFFER", arcname="SOURCE-OFFER")
            zf.writestr("README.TXT", readme)

    return stats


def _make_prg(load_addr: int, payload: bytes) -> bytes:
    return struct.pack("<H", load_addr) + payload


class _SelfTest(unittest.TestCase):
    def test_pack_p3_bundle_and_descriptors(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bdir = root / "build"
            ddir = root / "data"
            sddir = root / "sd"
            bdir.mkdir()
            ddir.mkdir()
            (ddir / "LICENSE").write_text("MIT\n", encoding="utf-8")
            (ddir / "SOURCE-OFFER").write_text("Source\n", encoding="utf-8")

            (bdir / "loader.prg").write_bytes(_make_prg(0x1201, b"\xEA" * 512))
            (bdir / "title.prg").write_bytes(_make_prg(0x2000, b"\x01" * 600))
            (bdir / "font_4x8_left.bin").write_bytes(b"\xAA" * 1024)
            (bdir / "font_4x8_right.bin").write_bytes(b"\x55" * 1024)
            (bdir / "p3.fixedb").write_bytes(_make_prg(0x0293, b"\x60" * 70))
            (bdir / "p3.fixeda").write_bytes(_make_prg(0x0334, b"\x60" * 140))
            (bdir / "p3.bank1").write_bytes(_make_prg(0xA000, b"\x60" * 200))
            (bdir / "p3.bank2").write_bytes(_make_prg(0x0900, b"\x60" * 200))
            (bdir / "p3.bank3").write_bytes(_make_prg(0x0400, b"\x60" * 200))
            (bdir / "vic.lowtramp").write_bytes(_make_prg(0x09C0, b"\x60" * 700))
            (bdir / "moria8.res.prg").write_bytes(_make_prg(0x2400, b"\x60" * 14000))
            (bdir / "vic.blk3main").write_bytes(_make_prg(0x6000, b"\x60" * 7000))
            (bdir / "vic.blk3mon").write_bytes(_make_prg(0x6000, b"\x60" * 4000))
            (bdir / "vic.blk3aux").write_bytes(_make_prg(0x6000, b"\x60" * 4500))
            (bdir / "vic.bank").write_bytes(_make_prg(0xA000, b"\x60" * 5000))
            for ovl, addr in (
                ("ovl.start", 0xA000),
                ("ovl.town", 0xA000),
                ("ovl.death", 0xA000),
                ("ovl.gen", 0xA000),
                ("ovl.help", 0xA000),
                ("ovl.ui", 0xA000),
                ("ovl.items", 0xA000),
                ("ovl.spell", 0xA000),
                ("ovl.modal", 0xA000),
                ("ovl.chest", 0xA000),
                ("ovl.home", 0xA000),
                ("ovl.title", 0xB000),
                ("ovl.storage", 0xA000),
            ):
                (bdir / ovl).write_bytes(_make_prg(addr, b"\x60" * 2048))
            (bdir / "legalui").write_bytes(_make_prg(0xA000, b"\x60" * 1800))
            (bdir / "monster.ext").write_bytes(b"\x11" * 2232)
            (bdir / "vic.auxdata").write_bytes(_make_prg(0xAF00, b"\x22" * 4000))
            (bdir / "vic.huffdata").write_bytes(_make_prg(0xA000, b"\x33" * 7000))
            (bdir / "monster.cat").write_bytes(b"\x44" * 5976)
            import json  # noqa: E402
            import build_item_catalog  # noqa: E402
            spec_path = REPO_ROOT / "platforms/shared/item_catalog/item_catalog_spec.json"
            icat_blob, _ = build_item_catalog.build_item_cat(json.loads(spec_path.read_text(encoding="utf-8")))
            (bdir / "item.cat").write_bytes(icat_blob)
            (bdir / "p3.bank5").write_bytes(_make_prg(0x6000, b"\x60" * 300))

            out_zip = root / "p3.zip"
            out_d64 = (root / "p3.d64") if shutil.which("c1541") else None
            stats = build_p3_bundle(bdir, ddir, sddir, out_d64=out_d64, out_zip=out_zip)
            # Verify all 590 uncompressed Bank-5 item/ego/flavour string pointers round-trip
            hi_blob, lo_blob = build_p3_uncompressed_item_cat(icat_blob)
            off_blk_idx, expected_strs = decode_itm2_strings(icat_blob)
            self.assertEqual(len(expected_strs), 590)
            for idx, exp in enumerate(expected_strs):
                ptr = struct.unpack_from("<H", hi_blob, off_blk_idx + idx * 2)[0]
                if ptr >= 0xA000:
                    off = ptr - 0xA000
                    end = hi_blob.index(0, off) + 1
                    self.assertEqual(hi_blob[off:end], exp)
                else:
                    off = ptr - 0x6400
                    end = lo_blob.index(0, off) + 1
                    self.assertEqual(lo_blob[off:end], exp)
            self.assertEqual(stats["MORIA8.PRG"], 514)
            m8b0 = (sddir / "M8B0.PRG").read_bytes()
            self.assertEqual(struct.unpack_from("<H", m8b0, 0)[0], LOAD_ADDR)
            # First descriptor points to dst_bank=0, dst_addr=$0293
            bk, src_off, dst_addr, ln = struct.unpack_from("<BHHH", m8b0, 2)
            self.assertEqual((bk, dst_addr, ln), (0, 0x0293, 70))
            self.assertEqual(m8b0[2 + src_off : 2 + src_off + 4], b"\x60" * 4)
            with zipfile.ZipFile(out_zip) as zf:
                expected_zip = {"MORIA8.PRG", "M8B0.PRG", "M8B6.PRG", "LICENSE", "SOURCE-OFFER", "README.TXT"}
                if out_d64 is not None:
                    expected_zip.add("p3.d64")
                self.assertTrue(expected_zip <= set(zf.namelist()))
            if out_d64 is not None:
                res = subprocess.run(["c1541", "-attach", str(out_d64), "-list"], capture_output=True, text=True)
                self.assertEqual(res.returncode, 0, res.stderr)
                self.assertIn('"license"', res.stdout)
                self.assertIn('"source-offer"', res.stdout)

    def test_rejects_overlap_and_overflow(self) -> None:
        with self.assertRaises(ValueError):
            pack_bank_prg("OVLP", [("a", 1, 0x2000, b"\x00" * 100), ("b", 1, 0x2050, b"\x00" * 10)])
        with self.assertRaises(ValueError):
            pack_bank_prg("BIG", [("a", 1, 0x2000, b"\x00" * (MAX_PKG_PAYLOAD + 1))])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run internal self-tests.")
    parser.add_argument("--build-dir", type=Path)
    parser.add_argument("--data-dir", type=Path, default=REPO_ROOT / "data")
    parser.add_argument("--sd-dir", type=Path)
    parser.add_argument("--out-d64", type=Path)
    parser.add_argument("--out-zip", type=Path)
    parser.add_argument("--c1541", default="c1541")
    args = parser.parse_args()

    if args.selftest:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(_SelfTest)
        res = unittest.TextTestRunner(verbosity=1).run(suite)
        return 0 if res.wasSuccessful() else 1

    if not args.build_dir or not args.sd_dir:
        parser.error("--build-dir and --sd-dir are required unless --selftest is given")

    stats = build_p3_bundle(args.build_dir, args.data_dir, args.sd_dir, args.out_d64, args.out_zip, args.c1541)
    total = sum(stats.values())
    print(f"Penultimate+3dcr 280K packed OK: {total:,} B across 8 PRGs (M8B0={stats['M8B0']} B, M8B1={stats['M8B1']} B, M8B6={stats['M8B6']} B)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
