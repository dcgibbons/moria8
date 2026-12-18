#!/usr/bin/env python3
"""Record non-wizard gameplay GIFs across all Moria8 platforms.

  tools/gifcapture/record.py c64        boot art + chargen (clip 1), Balrog Gnome Warrior DL7-9 (clips 2-4)
  tools/gifcapture/record.py plus4      Balrog Half-Troll Warrior DL9-11 (clips 1-4)
  tools/gifcapture/record.py c128       Balrog Half-Elf Mage DL26 on 80-col VDC (clips 1-4)
  tools/gifcapture/record.py vic20      VIC-20 UltiMem 24x24 color + 40x24 bitmap modals (clips 1-2)
  tools/gifcapture/record.py apple2     Balrog Dwarf Priest DL26-27 on Apple IIe (clips 1-4)
  tools/gifcapture/record.py cx16       Balrog Halfling Rogue DL12-13 on CX16 (clips 1-4)
  tools/gifcapture/record.py atari8     Balrog Human Ranger DL23-24 on Atari 130XE (clips 1-4)
  tools/gifcapture/record.py bbcmaster  Balrog Elf Rogue DL38 on BBC Master 128 (clips 1-4)
  tools/gifcapture/record.py cpm        CP/M 2.2 Z80 ANSI 16-Color + ADM-3A Green (clips 1-2)
  tools/gifcapture/record.py all        all 9 visual platforms

Output: docs/assets/moria8-<platform>-gameplay-<n>.gif. Frame dumps and emulator
scratch files go under build/gifcapture/ (override with GIFCAP_WORK).

Requires built disk images in build/ (make disk), ffmpeg, Python 3 + Pillow,
VICE (x64sc/x128/xplus4/xvic) for Commodore targets, x16emu + X16ROM for CX16,
MAME + A2ROMS / ATARI8ROMS / BBCMROMS for Apple IIe / Atari 8-bit / BBC Master,
and cpm_runner for CP/M 2.2 Z80.
Launch VICE/MAME/x16emu captures inside tools/isolated.sh so emulator monitor ports never collide.
"""

from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

CBM_PLATFORMS = ("c64", "plus4", "c128")
MAME_PLATFORMS = ("apple2", "atari8", "bbcmaster")
ALL_PLATFORMS = CBM_PLATFORMS + ("vic20", "cx16") + MAME_PLATFORMS + ("cpm",)


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else list(argv)
    if len(args) != 1 or args[0] not in (*ALL_PLATFORMS, "all"):
        sys.stderr.write(__doc__ or "")
        return 2

    target = args[0]
    targets = ALL_PLATFORMS if target == "all" else (target,)
    for plat in targets:
        if plat in CBM_PLATFORMS:
            import record_cbm

            rc = record_cbm.main([plat])
        elif plat == "vic20":
            import record_vic20

            rc = record_vic20.capture_vic20()
        elif plat in MAME_PLATFORMS:
            import record_mame

            rc = record_mame.main(["--platform", plat])
        elif plat == "cx16":
            import record_cx16

            rc = record_cx16.main([])
        elif plat == "cpm":
            import record_cpm

            rc = record_cpm.capture_cpm()
        else:
            raise AssertionError(plat)
        if rc != 0:
            return rc
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
