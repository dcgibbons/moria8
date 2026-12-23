#!/usr/bin/env python3
"""Curate and scrub community hardware photos for docs/gallery.html.

Converts an approved submission into EXIF/GPS-free Web-sized JPEG assets under
``docs/assets/gallery/`` and prepends its metadata entry to ``docs/gallery.json``.
"""

from __future__ import annotations

import argparse
from datetime import date
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

from PIL import Image, ImageOps, UnidentifiedImageError


REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_GALLERY_JSON = REPO_ROOT / "docs" / "gallery.json"
DEFAULT_ASSET_DIR = REPO_ROOT / "docs" / "assets" / "gallery"

PLATFORM_CHOICES = (
    "c64",
    "c128",
    "plus4",
    "vic20",
    "apple2",
    "cx16",
    "atari8",
    "bbcmaster",
    "cpm",
)

PLATFORM_LABELS = {
    "c64": "Commodore 64",
    "c128": "Commodore 128",
    "plus4": "Commodore Plus/4",
    "vic20": "Commodore VIC-20",
    "apple2": "Apple II",
    "cx16": "Commander X16",
    "atari8": "Atari 8-bit",
    "bbcmaster": "BBC Master 128",
    "cpm": "CP/M 2.2",
}

MAX_FULL_EDGE = 1600
MAX_THUMB_EDGE = 720


def slugify(value: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", value.lower()).strip("-")
    return slug[:48] or "setup"


def _to_clean_rgb(img: Image.Image) -> Image.Image:
    oriented = ImageOps.exif_transpose(img)
    if oriented.mode in ("RGBA", "LA") or (oriented.mode == "P" and "transparency" in oriented.info):
        rgba = oriented.convert("RGBA")
        bg = Image.new("RGB", rgba.size, (8, 7, 4))
        bg.paste(rgba, mask=rgba.split()[3])
        return bg
    if oriented.mode != "RGB":
        return oriented.convert("RGB")
    return oriented.copy()


def _save_clean_jpeg(img: Image.Image, max_edge: int, out_path: Path, quality: int) -> tuple[int, int]:
    copy = img.copy()
    copy.thumbnail((max_edge, max_edge), Image.Resampling.LANCZOS)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    # Build a fresh pixel-only Image so zero EXIF/XMP/IPTC/GPS chunks remain.
    clean = Image.new("RGB", copy.size)
    clean.paste(copy)
    clean.save(out_path, format="JPEG", quality=quality, optimize=True, progressive=True)
    return clean.size


def _open_image_rgb(src_image: Path) -> Image.Image:
    try:
        with Image.open(src_image) as raw_img:
            return _to_clean_rgb(raw_img)
    except UnidentifiedImageError as exc:
        ffmpeg_bin = shutil.which("ffmpeg")
        if not ffmpeg_bin:
            raise RuntimeError(
                f"Pillow could not decode {src_image.name} and ffmpeg is not installed."
            ) from exc
        proc = subprocess.run(
            [
                ffmpeg_bin,
                "-v",
                "error",
                "-i",
                str(src_image),
                "-frames:v",
                "1",
                "-f",
                "image2pipe",
                "-vcodec",
                "png",
                "-",
            ],
            capture_output=True,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout:
            stderr = proc.stderr.decode("utf-8", errors="replace").strip()
            raise RuntimeError(
                f"ffmpeg fallback failed for {src_image.name} (rc={proc.returncode}): {stderr}"
            ) from exc
        with Image.open(io.BytesIO(proc.stdout)) as decoded_img:
            return _to_clean_rgb(decoded_img)


def _write_gallery_data_js(gallery_json: Path, data: dict[str, object]) -> Path:
    data_js = gallery_json.with_name("gallery-data.js")
    payload = json.dumps(data, indent=2)
    data_js.write_text(f"window.MORIA8_GALLERY = {payload};\n", encoding="utf-8")
    return data_js


def add_photo(
    src_image: Path,
    *,
    platform: str,
    title: str,
    caption: str,
    credit: str = "Anonymous",
    credit_url: str = "",
    photo_id: str | None = None,
    photo_date: str | None = None,
    alt: str | None = None,
    rotate_cw: int = 0,
    focal: str = "",
    gallery_json: Path = DEFAULT_GALLERY_JSON,
    asset_dir: Path = DEFAULT_ASSET_DIR,
    docs_root: Path | None = None,
) -> dict[str, object]:
    if platform not in PLATFORM_CHOICES:
        raise ValueError(f"Unsupported platform {platform!r}")
    if rotate_cw not in (0, 90, 180, 270):
        raise ValueError(f"Unsupported rotation {rotate_cw!r} (expected 0, 90, 180, or 270)")
    if not src_image.is_file():
        raise FileNotFoundError(f"Source image not found: {src_image}")

    effective_date = photo_date or date.today().isoformat()
    effective_id = photo_id or f"{effective_date}-{platform}-{slugify(title)}"
    effective_alt = alt or f"{title} running Moria8 on {PLATFORM_LABELS[platform]}"
    effective_docs_root = docs_root if docs_root is not None else gallery_json.parent

    rgb = _open_image_rgb(src_image)
    if rotate_cw == 90:
        rgb = rgb.transpose(Image.Transpose.ROTATE_270)
    elif rotate_cw == 180:
        rgb = rgb.transpose(Image.Transpose.ROTATE_180)
    elif rotate_cw == 270:
        rgb = rgb.transpose(Image.Transpose.ROTATE_90)

    full_path = asset_dir / f"{effective_id}.jpg"
    thumb_path = asset_dir / f"{effective_id}-thumb.jpg"
    full_w, full_h = _save_clean_jpeg(rgb, MAX_FULL_EDGE, full_path, quality=88)
    thumb_w, thumb_h = _save_clean_jpeg(rgb, MAX_THUMB_EDGE, thumb_path, quality=84)

    if gallery_json.is_file():
        data = json.loads(gallery_json.read_text(encoding="utf-8"))
    else:
        data = {"schema_version": 1, "photos": []}
    if not isinstance(data.get("photos"), list):
        data["photos"] = []

    entry: dict[str, object] = {
        "id": effective_id,
        "platform": platform,
        "title": title,
        "caption": caption,
        "credit": credit,
        "credit_url": credit_url,
        "date": effective_date,
        "src": full_path.relative_to(effective_docs_root).as_posix(),
        "thumb": thumb_path.relative_to(effective_docs_root).as_posix(),
        "width": full_w,
        "height": full_h,
        "thumb_width": thumb_w,
        "thumb_height": thumb_h,
        "alt": effective_alt,
    }
    if focal.strip():
        entry["object_position"] = focal.strip()

    data["photos"] = [entry] + [p for p in data["photos"] if p.get("id") != effective_id]
    gallery_json.parent.mkdir(parents=True, exist_ok=True)
    gallery_json.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    _write_gallery_data_js(gallery_json, data)
    return entry


class _SelfTest(unittest.TestCase):
    def test_strips_exif_and_updates_manifest(self) -> None:
        with tempfile.TemporaryDirectory(prefix="moria8_gallery_test_") as td:
            root = Path(td)
            docs_dir = root / "docs"
            asset_dir = docs_dir / "assets" / "gallery"
            manifest = docs_dir / "gallery.json"
            src = root / "raw.jpg"

            img = Image.new("RGB", (2400, 1800), (200, 120, 30))
            exif = Image.Exif()
            exif[0x010F] = "TestCameraMaker"
            exif[0x8825] = {1: "N", 2: (37, 0, 0)}  # GPSInfo
            img.save(src, format="JPEG", exif=exif.tobytes())

            entry = add_photo(
                src,
                platform="vic20",
                title="VIC-20 + Penultimate+3dcr",
                caption="Stock VIC-20 running v2.1.0 on a Commodore 1702 CRT.",
                credit="Chad",
                photo_date="2026-12-18",
                gallery_json=manifest,
                asset_dir=asset_dir,
                docs_root=docs_dir,
            )

            self.assertEqual(entry["width"], 1600)
            self.assertEqual(entry["height"], 1200)
            self.assertEqual(entry["thumb_width"], 720)
            self.assertEqual(entry["thumb_height"], 540)

            out_full = docs_dir / str(entry["src"])
            out_thumb = docs_dir / str(entry["thumb"])
            self.assertTrue(out_full.is_file() and out_thumb.is_file())
            with Image.open(out_full) as verified:
                self.assertEqual(len(verified.getexif()), 0)
                self.assertNotIn("exif", verified.info)

            loaded = json.loads(manifest.read_text(encoding="utf-8"))
            self.assertEqual(len(loaded["photos"]), 1)
            self.assertEqual(loaded["photos"][0]["id"], entry["id"])
            data_js = manifest.with_name("gallery-data.js")
            self.assertTrue(data_js.is_file())
            self.assertIn(str(entry["id"]), data_js.read_text(encoding="utf-8"))

            rotated = add_photo(
                src,
                platform="vic20",
                title="Rotated Rig",
                caption="90-degree clockwise test.",
                photo_id="rotated-test",
                photo_date="2026-12-23",
                rotate_cw=90,
                gallery_json=manifest,
                asset_dir=asset_dir,
                docs_root=docs_dir,
            )
            self.assertEqual((rotated["width"], rotated["height"]), (1200, 1600))


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selftest", action="store_true", help="Run internal self-tests.")
    parser.add_argument("image", nargs="?", type=Path, help="Source image path.")
    parser.add_argument("--platform", choices=PLATFORM_CHOICES)
    parser.add_argument("--title")
    parser.add_argument("--caption", default="")
    parser.add_argument("--credit", default="Anonymous")
    parser.add_argument("--credit-url", default="")
    parser.add_argument("--id", default=None)
    parser.add_argument("--date", default=None)
    parser.add_argument("--alt", default=None)
    parser.add_argument("--rotate", type=int, choices=(0, 90, 180, 270), default=0, help="Clockwise rotation in degrees.")
    parser.add_argument("--focal", default="", help="Optional CSS object-position for thumbnail framing (e.g. 'center 18%%').")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    if args.selftest:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(_SelfTest)
        res = unittest.TextTestRunner(verbosity=1).run(suite)
        return 0 if res.wasSuccessful() else 1

    if not args.image or not args.platform or not args.title:
        raise SystemExit("Usage: add_gallery_photo.py IMAGE --platform PLATFORM --title TITLE [options]")

    entry = add_photo(
        args.image,
        platform=args.platform,
        title=args.title,
        caption=args.caption,
        credit=args.credit,
        credit_url=args.credit_url,
        photo_id=args.id,
        photo_date=args.date,
        alt=args.alt,
        rotate_cw=args.rotate,
        focal=args.focal,
    )
    print(f"Added {entry['id']} -> {entry['src']} ({entry['width']}x{entry['height']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
