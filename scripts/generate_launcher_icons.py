#!/usr/bin/env python3
"""Regenerate the macOS launcher's PNG and ICNS resources on a Mac."""
import math
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def render_iconset(source, iconset):
    for points in (16, 32, 128, 256, 512):
        for scale, suffix in ((1, ""), (2, "@2x")):
            pixels = points * scale
            # Snap the 100 px inset on the 1024 px canvas to a whole pixel at each resolution.
            inset = math.floor(pixels * 100 / 1024 + 0.5)
            artwork = str(pixels - 2 * inset)
            target = iconset / f"icon_{points}x{points}{suffix}.png"
            subprocess.run(["sips", "-z", artwork, artwork, "-p", str(pixels), str(pixels),
                            source, "--out", target], check=True, stdout=subprocess.DEVNULL)


def main():
    gui = ROOT / "gui"
    resources = gui / "Resources"
    appearances = ("Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark")
    with tempfile.TemporaryDirectory(dir=resources) as temp:
        iconset = Path(temp) / "AppIcon.iconset"
        iconset.mkdir()
        output = Path(temp) / "Resources"
        output.mkdir()
        for appearance in appearances:
            source = gui / "Icons" / f"NxNative_Launcher-iOS-{appearance}-1024@1x.png"
            png = output / f"AppIcon-{appearance}.png"
            render_iconset(source, iconset)
            shutil.copyfile(iconset / "icon_512x512@2x.png", png)
            subprocess.run(["iconutil", "-c", "icns", iconset, "-o", png.with_suffix(".icns")], check=True)

        aliases = {"AppIcon": "Default", "AppIcon-Light": "Default", "AppIcon-Mono": "TintedDark"}
        for name, appearance in aliases.items():
            for suffix in (".png", ".icns"):
                shutil.copyfile(output / f"AppIcon-{appearance}{suffix}", output / f"{name}{suffix}")

        for asset in output.iterdir():
            asset.replace(resources / asset.name)


if __name__ == "__main__":
    main()
