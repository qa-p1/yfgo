"""Draws the four icons of the Android shortcuts from the icon font of yf_kit: python3 -I tool/shortcut_icons.py"""

from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

HERE = Path(__file__).resolve().parent.parent
ICONS = {"home": 0xE2C2, "parked": 0xE112, "departures": 0xE106, "search": 0xE30C}
XML = """<?xml version="1.0" encoding="utf-8"?>
<!-- Made by tool/shortcut_icons.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="48dp"
    android:height="48dp"
    android:viewportWidth="48"
    android:viewportHeight="48">
    <path
        android:fillColor="{paper}"
        android:pathData="M24,2a22,22 0 1,0 0,44a22,22 0 1,0 0,-44z"/>
    <path
        android:fillColor="{ink}"
        android:pathData="{path}"/>
</vector>
"""


def main() -> None:
    font = TTFont(next((HERE / "packages/yf_kit").rglob("Phosphor-Bold.ttf")))
    glyphs, names = font.getGlyphSet(), font.getBestCmap()
    em, top = font["head"].unitsPerEm, font["hhea"].ascent
    size = 24 / em
    for name, code in ICONS.items():
        pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.2f}".rstrip("0").rstrip("."))
        glyphs[names[code]].draw(TransformPen(pen, (size, 0, 0, -size, 12, 12 + top * size)))
        out = HERE / f"android/app/src/main/res/drawable/shortcut_{name}.xml"
        out.write_text(XML.format(paper="#FFF3F0E9", ink="#FF1C1B19", path=pen.getCommands()))


main()
