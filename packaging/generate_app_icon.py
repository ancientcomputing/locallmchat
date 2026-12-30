#!/usr/bin/env python3
"""Render LocalLM Chat's app icon PNGs from Resources/app-icon.svg.

A violet tile with two speech bubbles (like the bubble.left.and.text.bubble.right symbol): a teal one behind and a
white one in front holding an SF Pro Bold "L" (violet and teal since 2026-12-09; it was LocalLM Lab's blue). Writes the macOS sizes into Resources/Assets.xcassets/AppIcon.appiconset;
build-and-sign.sh compiles that with actool into Assets.car and AppIcon.icns. The PNGs are
committed, so a build doesn't depend on how this Mac renders the SVG; run this after changing the SVG.
"""

from __future__ import annotations

import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE_SVG = HERE / "Resources" / "app-icon.svg"
APPICONSET = HERE / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

ICON_FILES = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="locallmchat-icon-") as tmp:
        tmp_path = Path(tmp)
        # sips, not Quick Look (qlmanage), which painted the corners outside the tile white.
        master = tmp_path / "master.png"
        subprocess.run(["sips", "-s", "format", "png", "-z", "1024", "1024", str(SOURCE_SVG), "--out", str(master)],
                       check=True, stdout=subprocess.DEVNULL)
        if not master.exists():
            raise SystemExit(f"sips did not render {SOURCE_SVG}")
        for filename, size in ICON_FILES:
            subprocess.run(["sips", "-z", str(size), str(size), str(master), "--out", str(APPICONSET / filename)],
                           check=True, stdout=subprocess.DEVNULL)
    print(f"Wrote {len(ICON_FILES)} icon images to {APPICONSET}")


if __name__ == "__main__":
    main()
