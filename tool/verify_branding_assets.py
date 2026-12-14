"""Verify committed Android brand assets in CI without Pillow or installation.

Only bounded committed files are inspected. Console and proof contain a fixed
schema with no exception text, absolute paths or raw image/decoder diagnostics.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
import zlib
import struct

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
LIB = ASSETS / "new-atomic-icons"
SRC = LIB / "source"
RES = ROOT / "android/app/src/main/res"
A = "{http://schemas.android.com/apk/res/android}"

SVG_SOURCES = {
    "atomic-Icon-light.svg": "6ce608ec3f28eb6ff88504fbc25773324405104f64ba37097594ec771fd2ba1a",
    "atomic-icon-dark.svg": "84f73adb7844df62b7043f7433b8b5c35a3777452fad575ede3de8e1ae8acb68",
    "Atomic-Icon-Transparent Dark-Mode.svg": "f9268603f54e8fc07fd4847463c2b694ae2215c5ecebd952b27d0ade626f2d9b",
    "Atomic-Icon-Transparent Light-Mode.svg": "68e9832b56be3883139709a7b2c5412090eb55cb340877daa3907e1a8ec61e0b",
}
SOURCES = {
    "atomic-icon.jpg": "3114c97ad9fe8ce43d5760e9399be135c0a0a1608b528e3aab6f4155bfa546e9",
    "Atomic Icons/devbehindyou-worker.gif": "e5993ff1ada52aa281a720d0307d53a7cffccc48839cfccca142041b8783c96a",
    "Atomic Icons/dotgrid-blink-transparent.gif": "208a81c983c0060f4a16252e9fabf97353c272269f639c2c0134cdac6f119377",
}
CASE_CODES = (
    "source_assets",
    "library_integrity",
    "adaptive_layers",
    "android_launcher",
    "native_splash",
    "store_icon",
    "mascots",
    "notification",
    "atomic_theme_launcher_style",
)
MAX_FILE = 8 * 1024 * 1024
MAX_DECODED = 16 * 1024 * 1024


def bounded(path: Path) -> bytes:
    if path.stat().st_size > MAX_FILE:
        raise ValueError("file bound")
    data = path.read_bytes()
    if len(data) > MAX_FILE:
        raise ValueError("file bound")
    return data


def png(path: Path) -> tuple[int, int, bytes, bool]:
    data = bounded(path)
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("PNG signature")
    pos = 8
    compressed = bytearray()
    header = None
    srgb = False
    end = False
    while pos < len(data):
        if pos + 12 > len(data):
            raise ValueError("PNG chunk length")
        length = struct.unpack_from(">I", data, pos)[0]
        kind = data[pos + 4 : pos + 8]
        payload = data[pos + 8 : pos + 8 + length]
        if (
            pos + 12 + length > len(data)
            or zlib.crc32(kind + payload) & 0xFFFFFFFF
            != struct.unpack_from(">I", data, pos + 8 + length)[0]
        ):
            raise ValueError("PNG chunk integrity")
        if kind == b"IHDR":
            if header is not None or pos != 8 or length != 13:
                raise ValueError("PNG header")
            header = struct.unpack(">IIBBBBB", payload)
        elif kind == b"sRGB":
            if payload != b"\x00" or srgb:
                raise ValueError("PNG sRGB")
            srgb = True
        elif kind == b"IDAT":
            compressed.extend(payload)
        elif kind == b"IEND":
            if length != 0 or pos + 12 != len(data):
                raise ValueError("PNG end")
            end = True
        pos += 12 + length
    if header is None or not end:
        raise ValueError("PNG completeness")
    width, height, bits, color, compression, filtering, interlace = header
    if not (0 < width <= 2048 and 0 < height <= 2048) or (
        bits,
        color,
        compression,
        filtering,
        interlace,
    ) != (8, 6, 0, 0, 0):
        raise ValueError("PNG RGBA format")
    stride = width * 4
    expected = (stride + 1) * height
    if expected > MAX_DECODED:
        raise ValueError("PNG decode bound")
    decoder = zlib.decompressobj()
    rows = decoder.decompress(compressed, expected + 1)
    if (
        len(rows) != expected
        or not decoder.eof
        or decoder.unconsumed_tail
        or decoder.unused_data
    ):
        raise ValueError("PNG decoded length")
    previous = bytearray(stride)
    pixels = bytearray(stride * height)
    for y in range(height):
        start = y * (stride + 1)
        mode = rows[start]
        row = bytearray(rows[start + 1 : start + 1 + stride])
        if mode not in (0, 1, 2, 3, 4):
            raise ValueError("PNG filter")
        for i in range(stride):
            left = row[i - 4] if i >= 4 else 0
            up = previous[i]
            upper_left = previous[i - 4] if i >= 4 else 0
            if mode == 1:
                predictor = left
            elif mode == 2:
                predictor = up
            elif mode == 3:
                predictor = (left + up) // 2
            elif mode == 4:
                base = left + up - upper_left
                distances = (abs(base - left), abs(base - up), abs(base - upper_left))
                predictor = (
                    left
                    if distances[0] <= min(distances[1:])
                    else up
                    if distances[1] <= distances[2]
                    else upper_left
                )
            else:
                predictor = 0
            row[i] = (row[i] + predictor) & 255
        pixels[y * stride : (y + 1) * stride] = row
        previous = row
    return width, height, bytes(pixels), srgb


def source_assets() -> None:
    for name, expected in SVG_SOURCES.items():
        data = bounded(SRC / name)
        assert hashlib.sha256(data).hexdigest() == expected
        ET.fromstring(data)
    for name, expected in SOURCES.items():
        assert hashlib.sha256(bounded(ASSETS / name)).hexdigest() == expected


def library_integrity() -> None:
    manifest = json.loads(bounded(LIB / "manifest.json"))
    assert manifest["version"] == 2 and manifest["supportedConfiguredReleasePlatforms"] == ["android"]
    names = set()
    for file in manifest["files"]:
        path = Path(file["path"])
        assert not path.is_absolute() and ".." not in path.parts and path.parts[0] == "new-atomic-icons"
        assert file["path"] not in names
        names.add(file["path"])
        data = bounded(ASSETS / path)
        assert len(data) == file["bytes"] and hashlib.sha256(data).hexdigest() == file["sha256"]
    assert {
        p.relative_to(ASSETS).as_posix()
        for p in LIB.rglob("*")
        if p.is_file() and p.name not in ("manifest.json", "README.md")
    } == names
    for library in (LIB / "android/native").rglob("*.xml"):
        content = bounded(library)
        ET.fromstring(content)
        assert content == bounded(RES / library.relative_to(LIB / "android/native"))
    for vector in (LIB / "svg").glob("*.svg"):
        ET.fromstring(bounded(vector))


def radius_check(path: Path, size: int, max_radius: float) -> bytes:
    width, height, pixels, _ = png(path)
    assert (width, height) == (size, size)
    visible = False
    for i in range(0, len(pixels), 4):
        if pixels[i + 3] >= 128:
            visible = True
            pixel = i // 4
            assert math.hypot(pixel % size + 0.5 - size / 2, pixel // size + 0.5 - size / 2) <= max_radius + 1
    assert visible and min(pixels[3::4]) == 0 and max(pixels[3::4]) == 255
    return pixels


def adaptive_layers() -> None:
    radius_check(LIB / "android/adaptive-foreground.png", 432, 132)
    radius_check(LIB / "android/dark/adaptive-foreground.png", 432, 132)
    pixels = radius_check(LIB / "android/adaptive-monochrome.png", 432, 132)
    assert all(pixels[i : i + 3] == b"\xff\xff\xff" for i in range(0, len(pixels), 4) if pixels[i + 3])
    for name in ("atomic_launcher_foreground", "atomic_launcher_dark_foreground", "atomic_launcher_monochrome"):
        root = ET.fromstring(bounded(RES / "drawable" / (name + ".xml")))
        assert root.tag == "vector" and root.get(A + "viewportWidth") == "108" and root.get(A + "viewportHeight") == "108"
        assert root.get(A + "width") == "108dp" and root.get(A + "height") == "108dp"
        group = root.find("group")
        assert group is not None and group.get(A + "translateX") == "54" and group.get(A + "translateY") == "54"
        assert float(group.get(A + "scaleX", "0")) * 54.8 <= 33.0
        assert group.get(A + "scaleX") == group.get(A + "scaleY")
    mono = ET.fromstring(bounded(RES / "drawable/atomic_launcher_monochrome.xml"))
    colors = {node.get(A + key) for node in mono.iter() for key in ("fillColor", "strokeColor") if node.get(A + key) is not None}
    assert colors == {"#FFFFFF", "#00000000"}
    assert any(node.get(A + "fillType") == "evenOdd" for node in mono.iter())


def android_launcher() -> None:
    expected_adaptive = {
        "launcher_icon": ("@color/ic_launcher_background", "@drawable/atomic_launcher_foreground", "@drawable/atomic_launcher_monochrome"),
        "ic_launcher": ("@color/ic_launcher_background", "@drawable/atomic_launcher_foreground", "@drawable/atomic_launcher_monochrome"),
        "launcher_icon_dark": ("@color/ic_launcher_dark_background", "@drawable/atomic_launcher_dark_foreground", "@drawable/atomic_launcher_monochrome"),
    }
    for name, (bg, fg, mono) in expected_adaptive.items():
        node = ET.fromstring(bounded(RES / "mipmap-anydpi-v26" / (name + ".xml")))
        assert node.tag == "adaptive-icon"
        assert {child.tag: child.get(A + "drawable") for child in node} == {
            "background": bg,
            "foreground": fg,
            "monochrome": mono,
        }
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        for name in ("launcher_icon", "ic_launcher"):
            width, height, _, _ = png(RES / ("mipmap-" + density) / (name + ".png"))
            assert (width, height) == (size, size)
            assert bounded(RES / ("mipmap-" + density) / (name + ".png")) == bounded(LIB / "android/legacy" / (f"launcher-{size}.png"))
        w_d, h_d, _, _ = png(RES / ("mipmap-" + density) / "launcher_icon_dark.png")
        assert (w_d, h_d) == (size, size)
        assert bounded(RES / ("mipmap-" + density) / "launcher_icon_dark.png") == bounded(LIB / "android/dark/legacy" / (f"launcher-{size}.png"))

    manifest = ET.fromstring(bounded(ROOT / "android/app/src/main/AndroidManifest.xml"))
    app = manifest.find("application")
    assert app is not None and app.get(A + "icon") == "@mipmap/launcher_icon"
    aliases = {alias.get(A + "name"): alias for alias in app.findall("activity-alias")}
    expected = {
        "Light": "launcher_icon",
        "Dark": "launcher_icon_dark",
        "Ember": "launcher_icon_ember",
        "Obsidian": "launcher_icon_obsidian",
    }
    assert len(app.findall("activity-alias")) == len(expected)
    assert set(aliases) == {"${applicationId}.LauncherIcon" + name for name in expected}
    for name, resource in expected.items():
        alias = aliases["${applicationId}.LauncherIcon" + name]
        assert alias.get(A + "icon") == "@mipmap/" + resource
        assert alias.get(A + "enabled") == ("true" if name == "Light" else "false")
        assert alias.get(A + "targetActivity") == "com.notes.atomic.MainActivity"
        assert alias.get(A + "exported") == "true"
        intent = alias.find("intent-filter")
        assert intent is not None
        assert {a.get(A + "name") for a in intent.findall("action")} == {"android.intent.action.MAIN"}
        assert {c.get(A + "name") for c in intent.findall("category")} == {"android.intent.category.LAUNCHER"}

    for name in ("ember", "obsidian"):
        resource = "launcher_icon_" + name
        preview = ASSETS / "launcher-choices" / "preview" / f"app-icon-{name}.png"
        assert png(preview)[:2] == (192, 192)
        assert bounded(preview) == bounded(RES / "mipmap-xxxhdpi" / f"{resource}.png")
        adaptive = ET.fromstring(bounded(RES / "mipmap-anydpi-v26" / f"{resource}.xml"))
        assert adaptive.tag == "adaptive-icon"
        assert {child.tag: child.get(A + "drawable") for child in adaptive} == {
            "background": f"@drawable/{resource}_background",
            "foreground": f"@drawable/{resource}_foreground",
        }
        for layer in ("background", "foreground"):
            width, height, rgba, srgb = png(RES / "drawable-nodpi" / f"{resource}_{layer}.png")
            assert (width, height) == (432, 432) and srgb
            if layer == "foreground":
                assert rgba[3] == 0 and rgba[4 * (216 * width + 216) + 3] == 255
            else:
                assert all(alpha == 255 for alpha in rgba[3::4])


def native_splash() -> None:
    for qualifier, variant, expected_bg in (("drawable", "on-light", "#F6F6F6"), ("drawable-night", "on-dark", "#010101")):
        node = ET.fromstring(bounded(RES / qualifier / "atomic_splash_logo.xml"))
        assert node.get(A + "viewportWidth") == "288" and node.get(A + "viewportHeight") == "288"
        group = node.find("group")
        assert group is not None and group.get(A + "translateX") == "144" and group.get(A + "translateY") == "144"
        assert float(group.get(A + "scaleX", "0")) * 54.8 <= 96.0
        assert group.get(A + "scaleX") == group.get(A + "scaleY")
        radius_check(LIB / "splash" / ("atomic-splash-" + variant + ".png"), 576, 192)
        c_qual = "values" if qualifier == "drawable" else "values-night"
        color_xml = ET.fromstring(bounded(RES / c_qual / "atomic_brand_colors.xml"))
        assert color_xml.find("color").text == expected_bg
    for qualifier in ("values-v31", "values-night-v31"):
        styles = ET.fromstring(bounded(RES / qualifier / "styles.xml"))
        items = {node.get("name"): node.text for node in styles.find("style")}
        assert items == {
            "android:windowBackground": "@drawable/launch_background",
            "android:windowSplashScreenBackground": "@color/atomic_splash_background",
            "android:windowSplashScreenAnimatedIcon": "@drawable/atomic_splash_logo",
        }
    for qualifier in ("drawable", "drawable-v21"):
        background = ET.fromstring(bounded(RES / qualifier / "launch_background.xml"))
        assert [child.get(A + "drawable") for child in background] == ["@color/atomic_splash_background", "@drawable/atomic_splash_logo"]


def store_icon() -> None:
    for path in (LIB / "android/google-play-512.png", LIB / "android/dark/google-play-512.png"):
        width, height, pixels, srgb = png(path)
        assert (width, height) == (512, 512) and len(bounded(path)) < 1024 * 1024 and srgb and set(pixels[3::4]) == {255}


def atomic_theme_launcher_style() -> None:
    colors = {node.get("name"): node.text for node in ET.fromstring(bounded(RES / "values/ic_launcher_background.xml")).findall("color")}
    assert colors == {"ic_launcher_background": "#F6F6F6", "ic_launcher_dark_background": "#010101"}
    config = bounded(ROOT / "pubspec.yaml").decode("utf-8")
    assert 'adaptive_icon_background: "#F6F6F6"' in config
    light_fg = ET.fromstring(bounded(RES / "drawable/atomic_launcher_foreground.xml"))
    dark_fg = ET.fromstring(bounded(RES / "drawable/atomic_launcher_dark_foreground.xml"))
    assert any(p.get(A + "strokeColor") == "#1B1B1B" for p in light_fg.iter("path"))
    assert any(p.get(A + "strokeColor") == "#E5E5E5" for p in dark_fg.iter("path"))
    assert any(p.get(A + "strokeColor") == "#FE6902" for p in light_fg.iter("path"))
    assert any(p.get(A + "strokeColor") == "#FE6902" for p in dark_fg.iter("path"))


def mascots() -> None:
    for name, size in (("devbehindyou-worker-static", (1285, 1285)), ("dotgrid-static", (400, 480))):
        width, height, pixels, _ = png(LIB / "png" / (name + ".png"))
        assert (width, height) == size and min(pixels[3::4]) == 0 and max(pixels[3::4]) == 255


def notification() -> None:
    node = ET.fromstring(bounded(RES / "drawable/atomic_notification.xml"))
    assert node.get(A + "width") == "24dp" and node.get(A + "height") == "24dp"
    colors = {child.get(A + key) for child in node.iter() for key in ("fillColor", "strokeColor") if child.get(A + key) is not None}
    assert colors == {"#FFFFFFFF", "#00000000"}
    for size in (24, 36, 48, 72, 96):
        width, height, pixels, _ = png(LIB / "android/notification" / (f"notification-{size}.png"))
        assert (width, height) == (size, size) and min(pixels[3::4]) == 0 and max(pixels[3::4]) == 255
        assert all(pixels[i : i + 3] == b"\xff\xff\xff" for i in range(0, len(pixels), 4) if pixels[i + 3])


def run() -> dict:
    cases = {}
    for code in CASE_CODES:
        try:
            globals()[code]()
            cases[code] = "pass"
        except Exception:
            cases[code] = "fail"
    good = all(value == "pass" for value in cases.values())
    return {
        "version": 2,
        "scope": "committed Android branding assets; no device or release claim",
        "phase": "complete" if good else "verification",
        "outcome": "pass" if good else "fail",
        "cases": cases,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--proof", type=Path)
    args = parser.parse_args()
    proof = run()
    if args.proof:
        args.proof.parent.mkdir(parents=True, exist_ok=True)
        args.proof.write_text(json.dumps(proof, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(proof))
    sys.exit(0 if proof["outcome"] == "pass" else 1)


if __name__ == "__main__":
    main()
