"""Murmur's mark, for the scripts that draw images: the 13 bar heights and the violet of the disk
image and the social preview.

The heights are read from Sources/MurmurCore/Brand.swift, the copy the app draws in the menu bar,
the pill and the widget, so there is one place to change them.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND_SWIFT = ROOT / "Sources" / "MurmurCore" / "Brand.swift"

VIOLET = (108, 92, 231)


def bar_heights() -> list:
    """`Brand.barHeights`: the loudness of the word "murmur" in 13 slices, from 0 to 1."""
    text = BRAND_SWIFT.read_text()
    match = re.search(r"barHeights\s*:\s*\[Double\]\s*=\s*\[([^\]]*)\]", text)
    if not match:
        raise SystemExit(f"No barHeights array in {BRAND_SWIFT.relative_to(ROOT)}")
    return [float(value) for value in match.group(1).split(",") if value.strip()]


HEIGHTS = bar_heights()
