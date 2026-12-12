#!/usr/bin/env python3
"""Validate platform HAL capability/layout manifests."""

from __future__ import annotations

import json
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLATFORMS = ("c64", "c128", "plus4", "vic20", "apple2", "cx16", "atari8", "bbcmaster")
REQUIRED_TOP_KEYS = ("platform", "machine", "display", "storage", "memory", "capabilities")
REQUIRED_CAPABILITIES = (
    "reu_overlay_cache",
    "vdc_80_column",
    "ted_display",
    "sid_sound",
    "ted_sound",
    "two_drive_save",
)
REQUIRED_MEMORY_KEYS = (
    "banking",
    "map_base",
    "map_end",
    "banked_data_base",
    "banked_data_end",
    "io_hole_base",
    "io_hole_end",
)

EXPECTED = {
    "c64": {
        "columns": 40,
        "rows": 25,
        "viewport": {"x": 1, "y": 2, "width": 38, "height": 19},
        "display": "vic_ii",
        "banking": "$01",
        "map_base": "$c000",
        "requires_drives": {"1541"},
        "layout_file": "platforms/commodore/c64/hal/layout.s",
        "memory_file": "platforms/commodore/c64/memory.s",
        "screen_file": "platforms/commodore/c64/screen.s",
        "direct_display_consts": True,
    },
    "c128": {
        "columns": 80,
        "rows": 25,
        "viewport": {"x": 1, "y": 2, "width": 78, "height": 19},
        "display": "vdc",
        "banking": "$ff00+$01",
        "map_base": "$4000",
        "requires_drives": {"1541", "1571"},
        "layout_file": "platforms/commodore/c128/hal/layout.s",
        "memory_file": "platforms/commodore/c128/memory128.s",
        "screen_file": "platforms/commodore/c128/screen_vdc.s",
        "direct_display_consts": False,
    },
    "plus4": {
        "columns": 40,
        "rows": 25,
        "viewport": {"x": 1, "y": 2, "width": 38, "height": 19},
        "display": "ted",
        "banking": "$ff3e/$ff3f",
        "map_base": "$c800",
        "default_save_device": 9,
        "requires_drives": {"1541", "1551"},
        "manifest_file": "platforms/commodore/plus4/hal/manifest.json",
        "layout_file": "platforms/commodore/plus4/hal/layout.s",
        "memory_file": "platforms/commodore/plus4/memory.s",
        "screen_file": "platforms/commodore/plus4/screen.s",
        "direct_display_consts": True,
    },
    "vic20": {
        "columns": 40,
        "rows": 24,
        "viewport": {"x": 0, "y": 2, "width": 24, "height": 18},
        "display": "vic_i_bitmap_4x8",
        "banking": "$9ff0-$9fff",
        "map_base": "$a000",
        "default_program_device": 0,
        "default_save_device": 8,
        "requires_drives": {"ultimem_flash", "1541"},
        "manifest_file": "platforms/commodore/vic20/hal/manifest.json",
        "layout_file": "platforms/commodore/vic20/hal/layout.s",
        "memory_file": "platforms/commodore/vic20/memory.s",
        "screen_file": "platforms/commodore/vic20/screen.s",
        "direct_display_consts": False,
    },
    "apple2": {
        "columns": 80,
        "rows": 24,
        "viewport": {"x": 1, "y": 2, "width": 78, "height": 18},
        "display": "apple2e_80col_text",
        "banking": "soft_switches_ramrd_ramwrt_altzp_off",
        "map_base": "$0800",
        "default_save_device": 8,
        "requires_drives": {"disk_ii", "prodos_block_device"},
        "manifest_file": "platforms/apple2/hal/manifest.json",
        "layout_file": "platforms/apple2/hal/layout.s",
        "memory_file": "platforms/apple2/memory.s",
        "screen_file": "platforms/apple2/screen_a2.s",
        "direct_display_consts": False,
    },
    "cx16": {
        "columns": 80,
        "rows": 24,
        "viewport": {"x": 1, "y": 2, "width": 78, "height": 18},
        "display": "vera",
        "banking": "$00+$01",
        "map_base": "$2000",
        "default_save_device": 8,
        "requires_drives": {"hostfs", "sd"},
        "manifest_file": "platforms/cx16/hal/manifest.json",
        "layout_file": "platforms/cx16/hal/layout.s",
        "memory_file": "platforms/cx16/memory.s",
        "screen_file": "platforms/cx16/screen_vera.s",
        "direct_display_consts": False,
    },
    "atari8": {
        "columns": 40,
        "rows": 25,
        "viewport": {"x": 1, "y": 2, "width": 38, "height": 19},
        "display": "antic",
        "banking": "$d301",
        "map_base": "$c100",
        "default_save_device": 8,
        "requires_drives": {"1050", "xf551"},
        "manifest_file": "platforms/atari8/hal/manifest.json",
        "layout_file": "platforms/atari8/hal/layout.s",
        "memory_file": "platforms/atari8/memory.s",
        "screen_file": "platforms/atari8/screen.s",
        "direct_display_consts": False,
    },
    "bbcmaster": {
        "columns": 80,
        "rows": 24,
        "viewport": {"x": 1, "y": 2, "width": 78, "height": 18},
        "display": "crtc_mode0_lynne",
        "banking": "$fe30+$fe34",
        "map_base": "$8000",
        "default_save_device": 8,
        "requires_drives": {"dfs_1770", "ssd_80track"},
        "manifest_file": "platforms/bbcmaster/hal/manifest.json",
        "layout_file": "platforms/bbcmaster/hal/layout.s",
        "memory_file": "platforms/bbcmaster/memory.s",
        "screen_file": "platforms/bbcmaster/screen.s",
        "direct_display_consts": False,
    },
}


def fail(errors: list[str], platform: str, message: str) -> None:
    errors.append(f"{platform}: {message}")


def source_const(path: Path, name: str) -> str | None:
    prefix = f".const {name}"
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if not stripped.startswith(prefix):
            continue
        value = stripped.split("=", 1)[1].split("//", 1)[0].strip().lower()
        if value.startswith("$"):
            return value
    return None


def source_const_int(path: Path, name: str) -> int | None:
    prefix = f".const {name}"
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if not stripped.startswith(prefix):
            continue
        value = stripped.split("=", 1)[1].split("//", 1)[0].strip().lower()
        try:
            if value.startswith("$"):
                return int(value[1:], 16)
            return int(value, 10)
        except ValueError:
            return None
    return None


def validate_manifest(platform: str, data: dict) -> list[str]:
    errors: list[str] = []
    for key in REQUIRED_TOP_KEYS:
        if key not in data:
            fail(errors, platform, f"missing top-level key {key}")
    if errors:
        return errors

    if data["platform"] != platform:
        fail(errors, platform, f"platform field is {data['platform']!r}")

    display = data["display"]
    expected = EXPECTED[platform]
    if display.get("hardware") != expected["display"]:
        fail(errors, platform, f"display.hardware must be {expected['display']}")
    if display.get("columns") != expected["columns"]:
        fail(errors, platform, f"display.columns must be {expected['columns']}")
    if display.get("rows") != expected["rows"]:
        fail(errors, platform, f"display.rows must be {expected['rows']}")
    for key in ("screen_ram", "color_ram"):
        if key not in display:
            fail(errors, platform, f"display missing {key}")
    viewport = display.get("viewport")
    if not isinstance(viewport, dict):
        fail(errors, platform, "display.viewport must be an object")
    else:
        for key, expected_value in expected["viewport"].items():
            if viewport.get(key) != expected_value:
                fail(errors, platform, f"display.viewport.{key} must be {expected_value}")
    screen_file = ROOT / expected["screen_file"]
    layout_file = ROOT / expected["layout_file"]
    layout_columns = source_const_int(layout_file, "hal_layout_screen_cols")
    if layout_columns is None:
        fail(errors, platform, f"missing hal_layout_screen_cols in {expected['layout_file']}")
    elif display.get("columns") != layout_columns:
        fail(errors, platform, f"display.columns differs from {expected['layout_file']} hal_layout_screen_cols")
    layout_rows = source_const_int(layout_file, "hal_layout_screen_rows")
    if layout_rows is None:
        fail(errors, platform, f"missing hal_layout_screen_rows in {expected['layout_file']}")
    elif display.get("rows") != layout_rows:
        fail(errors, platform, f"display.rows differs from {expected['layout_file']} hal_layout_screen_rows")
    if isinstance(viewport, dict):
        layout_viewport = {
            "x": source_const_int(layout_file, "hal_layout_viewport_x"),
            "y": source_const_int(layout_file, "hal_layout_viewport_y"),
            "width": source_const_int(layout_file, "hal_layout_viewport_w"),
            "height": source_const_int(layout_file, "hal_layout_viewport_h"),
        }
        for key, layout_value in layout_viewport.items():
            if layout_value is None:
                fail(errors, platform, f"missing layout viewport {key} in {expected['layout_file']}")
            elif viewport.get(key) != layout_value:
                fail(errors, platform, f"display.viewport.{key} differs from {expected['layout_file']}")
    source_columns = source_const_int(screen_file, "SCREEN_COLS")
    if source_columns is not None and display.get("columns") != source_columns:
        fail(errors, platform, f"display.columns differs from {expected['screen_file']} SCREEN_COLS")
    source_rows = source_const_int(screen_file, "SCREEN_ROWS")
    if source_rows is not None and display.get("rows") != source_rows:
        fail(errors, platform, f"display.rows differs from {expected['screen_file']} SCREEN_ROWS")
    if isinstance(viewport, dict):
        source_viewport = {
            "x": source_const_int(screen_file, "VIEWPORT_X"),
            "y": source_const_int(screen_file, "VIEWPORT_Y"),
            "width": source_const_int(screen_file, "VIEWPORT_W"),
            "height": source_const_int(screen_file, "VIEWPORT_H"),
        }
        for key, source_value in source_viewport.items():
            if source_value is not None and viewport.get(key) != source_value:
                fail(errors, platform, f"display.viewport.{key} differs from {expected['screen_file']}")

    storage = data["storage"]
    for key in ("bus", "program_media", "save_media", "default_program_device", "default_save_device", "compatible_drives"):
        if key not in storage:
            fail(errors, platform, f"storage missing {key}")
    expected_prog_dev = expected.get("default_program_device", 8)
    if storage.get("default_program_device") != expected_prog_dev:
        fail(errors, platform, f"default_program_device must be {expected_prog_dev}")
    expected_save_dev = expected.get("default_save_device", 9)
    if storage.get("default_save_device") != expected_save_dev:
        fail(errors, platform, f"default_save_device must be {expected_save_dev}")
    compatible = set(storage.get("compatible_drives", []))
    missing_drives = sorted(expected["requires_drives"] - compatible)
    if missing_drives:
        fail(errors, platform, f"compatible_drives missing {', '.join(missing_drives)}")

    memory = data["memory"]
    for key in REQUIRED_MEMORY_KEYS:
        if key not in memory:
            fail(errors, platform, f"memory missing {key}")
    if memory.get("banking") != expected["banking"]:
        fail(errors, platform, f"memory.banking must be {expected['banking']}")
    if memory.get("map_base") != expected["map_base"]:
        fail(errors, platform, f"memory.map_base must be {expected['map_base']}")
    memory_file = ROOT / expected["memory_file"]
    source_map_base = source_const(memory_file, "MAP_BASE")
    if source_map_base and memory.get("map_base") != source_map_base:
        fail(errors, platform, f"memory.map_base differs from {expected['memory_file']} MAP_BASE")
    source_map_end = source_const(memory_file, "MAP_END")
    if source_map_end and memory.get("map_end") != source_map_end:
        fail(errors, platform, f"memory.map_end differs from {expected['memory_file']} MAP_END")
    if expected["direct_display_consts"]:
        source_screen_ram = source_const(memory_file, "SCREEN_RAM")
        if source_screen_ram and display.get("screen_ram") != source_screen_ram:
            fail(errors, platform, f"display.screen_ram differs from {expected['memory_file']} SCREEN_RAM")
        source_color_ram = source_const(memory_file, "COLOR_RAM")
        if source_color_ram and display.get("color_ram") != source_color_ram:
            fail(errors, platform, f"display.color_ram differs from {expected['memory_file']} COLOR_RAM")

    capabilities = data["capabilities"]
    for key in REQUIRED_CAPABILITIES:
        if key not in capabilities:
            fail(errors, platform, f"capabilities missing {key}")
        elif not isinstance(capabilities[key], bool):
            fail(errors, platform, f"capabilities.{key} must be boolean")
    if platform == "plus4" and capabilities.get("reu_overlay_cache"):
        fail(errors, platform, "Plus/4 manifest must not advertise REU overlay cache")
    if platform == "plus4" and not capabilities.get("ted_display"):
        fail(errors, platform, "Plus/4 manifest must advertise TED display")
    if platform == "c128" and not capabilities.get("vdc_80_column"):
        fail(errors, platform, "C128 manifest must advertise VDC 80-column display")

    return errors


def main() -> int:
    errors: list[str] = []
    for platform in PLATFORMS:
        manifest_rel = EXPECTED[platform].get(
            "manifest_file", f"platforms/commodore/{platform}/hal/manifest.json"
        )
        path = ROOT / manifest_rel
        if not path.exists():
            errors.append(f"{platform}: missing {path.relative_to(ROOT)}")
            continue
        try:
            data = json.loads(path.read_text())
        except json.JSONDecodeError as exc:
            errors.append(f"{platform}: invalid JSON in {path.relative_to(ROOT)}: {exc}")
            continue
        errors.extend(validate_manifest(platform, data))

    if errors:
        print("HAL manifest check failed:")
        for error in errors:
            print(f"  {error}")
        return 1

    print(f"HAL manifest check passed ({len(PLATFORMS)} platforms).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
