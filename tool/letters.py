"""Makes assets/letters/*.pbf: the letters of the map from Bricolage Grotesque, drawn for small sizes.

    pip install freetype-py numpy scipy fonttools
    python3 tool/letters.py

The map engine breaks lines and spaces letters only for letters in this form, so our own font comes this way. Other scripts
come from the Noto files in assets/fonts, because they must be shaped.
"""

import io
import pathlib

import freetype
import numpy as np
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from scipy.ndimage import distance_transform_edt as edt

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIZE, EDGE, RADIUS, CUT, FINE = 24, 3, 8, 0.25, 16


def number(n):
    out = bytearray()
    while True:
        out.append(n & 127 | (128 if n > 127 else 0))
        n >>= 7
        if not n:
            return bytes(out)


def field(tag, v):
    if isinstance(v, bytes):
        return number(tag << 3 | 2) + number(len(v)) + v
    return number(tag << 3) + number(v)


def zigzag(n):
    return n * 2 if n >= 0 else -n * 2 - 1


def glyph(face, code):
    face.load_char(chr(code), freetype.FT_LOAD_RENDER | freetype.FT_LOAD_NO_HINTING)
    s = face.glyph
    b = s.bitmap
    advance = round(s.linearHoriAdvance / 65536 / FINE)
    out = field(1, code)
    if b.width and b.rows:
        ink = np.array(b.buffer, np.uint8).reshape(b.rows, b.pitch)[:, : b.width] > 127
        # Whole pixels of the small picture, so that every letter keeps its place.
        left, top = int(np.floor(s.bitmap_left / FINE)), int(np.ceil(s.bitmap_top / FINE))
        w = int(np.ceil((s.bitmap_left + b.width) / FINE)) - left
        h = top - int(np.floor((s.bitmap_top - b.rows) / FINE))
        big = np.zeros(((h + 2 * EDGE) * FINE, (w + 2 * EDGE) * FINE), bool)
        y, x = (top + EDGE) * FINE - s.bitmap_top, s.bitmap_left - (left - EDGE) * FINE
        big[y : y + b.rows, x : x + b.width] = ink
        far = (edt(~big) - edt(big)) / FINE
        mid = far[FINE // 2 :: FINE, FINE // 2 :: FINE]
        px = np.clip(255 - 255 * (mid / RADIUS + CUT), 0, 255).round().astype(np.uint8)
        out += field(2, px.tobytes()) + field(3, w) + field(4, h) + field(5, zigzag(left)) + field(6, zigzag(top - 26))
    else:
        out += field(3, 0) + field(4, 0) + field(5, 0) + field(6, 0)
    return out + field(7, advance)


def main():
    font = TTFont(ROOT / "packages/yf_kit/fonts/BricolageGrotesque.ttf")
    to = ROOT / "assets/letters"
    to.mkdir(exist_ok=True)
    for old in to.glob("*.pbf"):
        old.unlink()
    small = instantiateVariableFont(font, {"opsz": 12, "wght": 500, "wdth": 100})
    data = io.BytesIO()
    small.save(data)
    face = freetype.Face(io.BytesIO(data.getvalue()))
    face.set_pixel_sizes(0, SIZE * FINE)
    codes = sorted(small.getBestCmap())
    for start in sorted({c // 256 * 256 for c in codes}):
        name = f"{start}-{start + 255}"
        stack = field(1, b"Bricolage") + field(2, name.encode())
        for c in codes:
            if start <= c < start + 256:
                stack += field(3, glyph(face, c))
        (to / f"{name}.pbf").write_bytes(field(1, stack))
        print(name, (to / f"{name}.pbf").stat().st_size)


if __name__ == "__main__":
    main()
