"""Tests for carplay_card.py. Run from the repository root:

    python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import contextlib
import io
import struct
import tempfile
import unittest
from pathlib import Path

from carplay_card import main

WIDTH, HEIGHT = 80, 48
BACKGROUND = (30, 40, 90)


def bmp(pixel, top_down=False):
    """A 32-bit bitmap, as `sips -s format bmp` writes them. pixel(x, y) gives red, green, blue."""
    rows = []
    for y in range(HEIGHT) if top_down else reversed(range(HEIGHT)):
        for x in range(WIDTH):
            red, green, blue = pixel(x, y)
            rows.append(bytes((blue, green, red, 255)))
    body = b"".join(rows)
    info = struct.pack("<IiiHHIIiiII", 40, WIDTH, -HEIGHT if top_down else HEIGHT, 1, 32, 0, len(body), 0, 0, 0, 0)
    return b"BM" + struct.pack("<IHHI", 54 + len(body), 0, 0, 54) + info + body


def plain(x, y):
    return BACKGROUND


def blurred(x, y):
    return tuple(c + 3 for c in BACKGROUND)


def clock(x, y):
    return (255, 255, 255) if x < 8 else BACKGROUND


def card(x, y):
    return (255, 184, 77) if 50 <= x < 75 and 30 <= y < 40 else BACKGROUND


def run_main(before, *after):
    with tempfile.TemporaryDirectory() as tmp:
        paths = []
        for number, picture in enumerate((before, *after)):
            path = Path(tmp) / f"{number}.bmp"
            path.write_bytes(picture)
            paths.append(str(path))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = main(paths)
    return code, out.getvalue()


class MainTests(unittest.TestCase):
    def test_a_card_in_the_widget_column_is_seen(self):
        code, out = run_main(bmp(plain), bmp(card))
        self.assertEqual(code, 0)
        self.assertIn("1 of 1", out)

    def test_the_same_dashboard_has_no_card(self):
        code, out = run_main(bmp(plain), bmp(plain))
        self.assertEqual(code, 1)
        self.assertIn("0 of 1", out)

    def test_a_slightly_different_blur_is_not_a_card(self):
        code, _ = run_main(bmp(plain), bmp(blurred))
        self.assertEqual(code, 1)

    def test_the_clock_of_the_side_bar_is_not_a_card(self):
        code, _ = run_main(bmp(plain), bmp(clock))
        self.assertEqual(code, 1)

    def test_one_picture_with_the_card_is_enough(self):
        code, out = run_main(bmp(plain), bmp(plain), bmp(card), bmp(plain))
        self.assertEqual(code, 0)
        self.assertIn("1 of 3", out)

    def test_both_row_orders_are_read(self):
        code, _ = run_main(bmp(plain), bmp(card, top_down=True))
        self.assertEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
