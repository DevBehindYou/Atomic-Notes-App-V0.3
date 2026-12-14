"""Generate the Android-only launcher choices from the supplied SVGs.

Run python tool/generate_launcher_choices.py with Pillow and resvg-py.
The original figures, colors and shadows come from the SVGs.
"""
from io import BytesIO
from pathlib import Path
import xml.etree.ElementTree as ET

from PIL import Image
from resvg_py import svg_to_bytes

from generate_android_branding import ASSETS, RES, save_png, write

SVG = "{http://www.w3.org/2000/svg}"
ART = ASSETS / "launcher-choices"
CHOICES = {"ember": "atomic-notes-dark.svg", "obsidian": "atomic-notes-light.svg"}
ET.register_namespace("", SVG)


def raster(root: ET.Element, pixels: int) -> Image.Image:
    encoded = ET.tostring(root, encoding="unicode")
    with Image.open(BytesIO(svg_to_bytes(svg_string=encoded, width=pixels,
                                      height=pixels, skip_system_fonts=True))) as img:
        return img.convert("RGBA")


def generate(name: str, source: Path) -> None:
    root = ET.fromstring(source.read_bytes())
    if root.get("viewBox") != "0 0 512 512":
        raise ValueError("Expected square 512 by 512 artwork")
    defs, backdrop, *art = list(root)
    if defs.tag != SVG + "defs" or backdrop.tag != SVG + "rect" or not art:
        raise ValueError("Expected a full backdrop followed by the artwork")
    if (backdrop.get("width"), backdrop.get("height")) != ("512", "512"):
        raise ValueError("Expected a full-bleed backdrop")

    resource = f"launcher_icon_{name}"
    tile = raster(root, 192)
    save_png(ART / "preview" / f"app-icon-{name}.png", tile)
    save_png(RES / "mipmap-xxxhdpi" / f"{resource}.png", tile)

    # The center 66 dp of this 108 dp canvas contains the original note figure.
    # The outer area lets Android apply its launcher mask and movement.
    for layer, children in (("background", [backdrop]), ("foreground", art)):
        split = ET.Element(root.tag, root.attrib)
        split.extend([defs, *children])
        (RES / "drawable-nodpi").mkdir(exist_ok=True)
        save_png(RES / "drawable-nodpi" / f"{resource}_{layer}.png", raster(split, 432))

    write(RES / "mipmap-anydpi-v26" / f"{resource}.xml", f"""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/{resource}_background"/>
    <foreground android:drawable="@drawable/{resource}_foreground"/>
</adaptive-icon>
""")


if __name__ == "__main__":
    for name, file in CHOICES.items():
        generate(name, ART / "source" / file)
