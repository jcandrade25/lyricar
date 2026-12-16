#!/usr/bin/env python3
"""Make Shared/Fonts/LyricarStep.ttf, the font that lets the Live Activity change lines by itself.

Of the things a Live Activity can draw only timers change on their own. In this font the digit 1
is a solid block and every other character of a timer is empty and takes no room, so a timer one
second long shows nothing and then a block, or a block and then nothing. Used as a mask it shows
or hides a line at an exact moment (`Block` in Shared/SungLines.swift).

The font is in the repository, so this is only needed to change it:

  pip install fonttools
  python3 scripts/make_step_font.py Shared/Fonts/LyricarStep.ttf
"""
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen


def block(width):
    pen = TTGlyphPen(None)
    if width:
        pen.moveTo((0, -200))
        pen.lineTo((0, 800))
        pen.lineTo((width, 800))
        pen.lineTo((width, -200))
        pen.closePath()
    return pen.glyph()


def make(path):
    font = FontBuilder(1000, isTTF=True)
    font.setupGlyphOrder([".notdef", "blank", "block"])
    font.setupCharacterMap({**{ord(character): "blank" for character in " 023456789:.,-"}, ord("1"): "block"})
    font.setupGlyf({".notdef": block(0), "blank": block(0), "block": block(1000)})
    font.setupHorizontalMetrics({".notdef": (0, 0), "blank": (0, 0), "block": (1000, 0)})
    font.setupHorizontalHeader(ascent=800, descent=-200)
    font.setupNameTable({
        "familyName": "Lyricar Step", "styleName": "Regular", "psName": "LyricarStep",
        "fullName": "Lyricar Step", "uniqueFontIdentifier": "LyricarStep", "version": "Version 1.0",
    })
    font.setupOS2(sTypoAscender=800, sTypoDescender=-200, usWinAscent=800, usWinDescent=200, fsType=0)
    font.setupPost()
    # Fixed dates, so the same script always makes the same file.
    font.font["head"].created = font.font["head"].modified = 0
    font.save(path)


if __name__ == "__main__":
    make(sys.argv[1])
