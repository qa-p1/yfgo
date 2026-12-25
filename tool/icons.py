"""Draws the icons of all systems from assets/icon/icon.svg.   pip install cairosvg pillow ; python3 tool/icons.py"""

import io
import pathlib
import re

import cairosvg
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
SVG = {n: (ROOT / f"assets/icon/{n}.svg").read_text() for n in ("icon", "option-b", "option-c")}


def draw(svg, size):
    return Image.open(io.BytesIO(cairosvg.svg2png(svg.encode(), output_width=size, output_height=size))).convert("RGBA")


def rounded(img, share, inset=0.0):
    """A plate with round corners, with free space around it as the system wants."""
    n = img.width
    big = Image.new("L", (n * 4, n * 4))
    ImageDraw.Draw(big).rounded_rectangle((0, 0, n * 4 - 1, n * 4 - 1), n * 4 * share, 255)
    img = img.copy()
    img.putalpha(big.resize((n, n), Image.LANCZOS))
    if not inset:
        return img
    out, m = Image.new("RGBA", (n, n)), round(n * inset)
    out.alpha_composite(img.resize((n - 2 * m, n - 2 * m), Image.LANCZOS), (m, m))
    return out


def save(img, path):
    path = ROOT / path
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path)


def wide(svg):
    """The drawing without its plate, on a field of 108 where the middle 72 is always seen."""
    inner = re.sub(r"<rect[^>]*/>", "", svg, count=1)
    return inner.replace('viewBox="0 0 100 100"', 'viewBox="-25 -25 150 150"')


def main():
    icon = SVG["icon"]
    for f in (ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset").glob("*.png"):
        n = Image.open(f).width
        draw(icon, n).convert("RGB").save(f)
    for f in (ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset").glob("*.png"):
        n = Image.open(f).width
        rounded(draw(icon, max(n, 256)), 0.225, 0.095).resize((n, n), Image.LANCZOS).save(f)
    ico = rounded(draw(icon, 256), 0.18)
    ico.save(ROOT / "windows/runner/resources/app_icon.ico", sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    for n in (64, 128, 256, 512):
        save(rounded(draw(icon, n), 0.2), f"linux/icons/{n}.png")
    save(rounded(draw(icon, 512), 0.2), "assets/icon/icon-round.png")
    for sign, svg in SVG.items():
        save(draw(svg, 512).convert("RGB"), f"assets/icon/{sign}.png")
    res = "android/app/src/main/res"
    for name, k in dict(mdpi=1, hdpi=1.5, xhdpi=2, xxhdpi=3, xxxhdpi=4).items():
        for sign, svg in SVG.items():
            s = "ic_launcher" if sign == "icon" else "ic_launcher_" + sign[-1]
            save(rounded(draw(svg, round(48 * k)), 0.22), f"{res}/mipmap-{name}/{s}.png")
            save(draw(wide(svg), round(108 * k)), f"{res}/mipmap-{name}/{s}_front.png")
        one = wide(icon)
        one = re.sub(r'stroke="#0F0F11"', 'stroke="none"', one)
        save(draw(one, round(108 * k)), f"{res}/mipmap-{name}/ic_launcher_one.png")
        # The small sign in the bar on top: white on nothing.
        save(draw(re.sub(r"<rect[^>]*/>", "", re.sub(r'stroke="#0F0F11"', 'stroke="none"', icon)),
                  round(24 * k)), f"{res}/drawable-{name}/ic_note.png")
    for sign, svg in SVG.items():
        s = "ic_launcher" if sign == "icon" else "ic_launcher_" + sign[-1]
        plate = re.search(r'<rect[^>]*fill="(#\w+)"', svg).group(1)
        one = '\n    <monochrome android:drawable="@mipmap/ic_launcher_one"/>' if sign == "icon" else ""
        (ROOT / res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
        (ROOT / res / f"mipmap-anydpi-v26/{s}.xml").write_text(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <background><color android:color="{plate}"/></background>\n'
            f'    <foreground android:drawable="@mipmap/{s}_front"/>{one}\n</adaptive-icon>\n'
        )


if __name__ == "__main__":
    main()
