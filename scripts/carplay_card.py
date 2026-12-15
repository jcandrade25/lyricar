#!/usr/bin/env python3
"""Says whether a card came up on the CarPlay dashboard, from pictures of it.

    python3 scripts/carplay_card.py before.bmp after.bmp [after.bmp ...]

The dashboard keeps its widgets in the right-hand part of the screen. Without a card, two
pictures of it differ only in the blur of the background, so a change the eye can see there
means a card came up. scripts/carplay-dashboard.sh takes the pictures; on a Mac,
`sips -s format bmp picture.png --out picture.bmp` turns a PNG into a bitmap.

Exit 0 when any of the later pictures has a card, 1 when none does. Standard library only.
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

WIDGETS = 0.57  # where the widgets start, as a share of the width
VISIBLE = 48  # difference in red, green and blue together that the eye notices
ENOUGH = 0.01  # share of the widgets' area that has to change


def widgets(path: str) -> tuple[bytes, int]:
    """The widgets' area of a bitmap, rows from top to bottom, and its bytes per pixel."""
    data = Path(path).read_bytes()
    start = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    step = struct.unpack_from("<H", data, 28)[0] // 8
    row = (width * step + 3) // 4 * 4
    lines = range(abs(height)) if height < 0 else reversed(range(height))
    left = int(width * WIDGETS) * step
    return b"".join(data[start + y * row + left : start + y * row + width * step] for y in lines), step


def changed(before: str, after: str) -> float:
    """Share of the widgets' area that looks different in the second picture."""
    (a, step), (b, other) = widgets(before), widgets(after)
    if len(a) != len(b) or step != other:
        raise ValueError(f"{after} is not a picture of the same screen as {before}")
    seen = sum(
        abs(a[i] - b[i]) + abs(a[i + 1] - b[i + 1]) + abs(a[i + 2] - b[i + 2]) > VISIBLE
        for i in range(0, len(a), step)
    )
    return seen * step / len(a)


def main(paths: list[str]) -> int:
    before, *after = paths
    cards = [path for path in after if changed(before, path) > ENOUGH]
    print(f"{len(cards)} of {len(after)} pictures show a card")
    return 0 if cards else 1


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1:]))
