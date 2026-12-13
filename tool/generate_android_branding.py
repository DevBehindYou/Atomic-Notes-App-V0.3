"""Package the supplied Atomic Notes SVG brand icons across all required resolutions.

Deterministic generation using only the standard library and Pillow (zero network,
no Cairo/Inkscape/ImageMagick runtime requirement).
Run from any directory: python tool/generate_android_branding.py
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops, ImageDraw
from PIL.PngImagePlugin import PngInfo

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
LIB = ASSETS / "new-atomic-icons"
SRC = LIB / "source"
SPLASH_DIR = ASSETS / "atomic-splash"
RES = ROOT / "android/app/src/main/res"
ANDROID = "http://schemas.android.com/apk/res/android"
SVG = "http://www.w3.org/2000/svg"

# Palette from the supplied 4 Atomic SVGs.
LIGHT_RIM = "#E5E5E5"
LIGHT_BG = "#F6F6F6"
LIGHT_ORBIT_DARK = "#1B1B1B"
DARK_RIM = "#1B1B1B"
DARK_BG = "#010101"
DARK_BORDER = "#262626"
DARK_ORBIT_LIGHT = "#E5E5E5"
ORBIT_GRAY = "#393737"
ORANGE = "#FE6902"
BLUE = "#1F1FFF"
RED = "#FF1500"

SVG_SOURCES = {
    "atomic-Icon-light.svg": "6ce608ec3f28eb6ff88504fbc25773324405104f64ba37097594ec771fd2ba1a",
    "atomic-icon-dark.svg": "84f73adb7844df62b7043f7433b8b5c35a3777452fad575ede3de8e1ae8acb68",
    "Atomic-Icon-Transparent Dark-Mode.svg": "f9268603f54e8fc07fd4847463c2b694ae2215c5ecebd952b27d0ade626f2d9b",
    "Atomic-Icon-Transparent Light-Mode.svg": "68e9832b56be3883139709a7b2c5412090eb55cb340877daa3907e1a8ec61e0b",
}
MASCOT_HASHES = {
    "atomic-icon.jpg": "3114c97ad9fe8ce43d5760e9399be135c0a0a1608b528e3aab6f4155bfa546e9",
    "Atomic Icons/devbehindyou-worker.gif": "e5993ff1ada52aa281a720d0307d53a7cffccc48839cfccca142041b8783c96a",
    "Atomic Icons/dotgrid-blink-transparent.gif": "208a81c983c0060f4a16252e9fabf97353c272269f639c2c0134cdac6f119377",
}

NODES = ((41.57, -24.0, BLUE), (-41.57, -24.0, RED), (0.0, 48.0, ORANGE))
ORBIT_RX = 48.0
ORBIT_RY = 18.5
# Max extent from center including outer node stroke (48 + 5.8 + 1.0 = 54.8).
MAX_EXTENT = 54.8
CUTOUT_RADIUS = 7.2
LAUNCHER_ADAPTIVE_RADIUS_DP = 30.0  # Inside Android's 33 dp (66 dp) safe circle.
SPLASH_ARTWORK_RADIUS_DP = 80.0     # Inside Android 12+ 96 dp (192 dp) center circle.


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def save_png(path: Path, image: Image.Image) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    info = PngInfo()
    info.add(b"sRGB", b"\x00")
    image.save(path, format="PNG", optimize=True, compress_level=9, pnginfo=info)


def rgba(color: str) -> tuple[int, int, int, int]:
    return tuple(int(color[i : i + 2], 16) for i in (1, 3, 5)) + (255,)


def ellipse_point(rx: float, ry: float, deg: float, theta: float) -> tuple[float, float]:
    rad = math.radians(deg)
    x = rx * math.cos(theta)
    y = ry * math.sin(theta)
    return (
        x * math.cos(rad) - y * math.sin(rad),
        x * math.sin(rad) + y * math.cos(rad),
    )


def in_cutout(px: float, py: float, radius: float = CUTOUT_RADIUS) -> bool:
    return any(math.hypot(px - nx, py - ny) < radius for nx, ny, _ in NODES)


def trimmed_orbit_segments(deg: float, radius: float = CUTOUT_RADIUS, steps: int = 240) -> list[list[tuple[float, float]]]:
    """Return contiguous ellipse polylines outside circular node cutouts."""
    thetas = [i * math.tau / steps for i in range(steps)]
    pts = [ellipse_point(ORBIT_RX, ORBIT_RY, deg, t) for t in thetas]
    out = [not in_cutout(x, y, radius) for x, y in pts]
    if all(out):
        return [pts + [pts[0]]]

    def bisect_edge(t_out: float, t_in: float) -> tuple[float, float]:
        for _ in range(20):
            mid = 0.5 * (t_out + t_in)
            mx, my = ellipse_point(ORBIT_RX, ORBIT_RY, deg, mid)
            if in_cutout(mx, my, radius):
                t_in = mid
            else:
                t_out = mid
        return ellipse_point(ORBIT_RX, ORBIT_RY, deg, t_out)

    # Rotate so index 0 starts inside a cutout cleanly.
    start = out.index(False)
    segments: list[list[tuple[float, float]]] = []
    current: list[tuple[float, float]] = []
    for k in range(steps):
        idx = (start + k) % steps
        next_idx = (idx + 1) % steps
        if out[idx]:
            if not out[(idx - 1) % steps]:
                current = [bisect_edge(thetas[idx], thetas[(idx - 1) % steps])]
            current.append(pts[idx])
            if not out[next_idx]:
                current.append(bisect_edge(thetas[idx], thetas[next_idx]))
                segments.append(current)
                current = []
    return segments


def render_atom(
    variant: str,
    size: int,
    *,
    viewbox: float = 160.0,
    target_extent: float | None = None,
    tile: str | None = None,
    opaque_bg: str | None = None,
    monochrome: str | None = None,
    aa: int = 4,
) -> Image.Image:
    """Supersampled deterministic renderer matching the 4 supplied SVGs."""
    hi = size * aa
    if opaque_bg is not None:
        base = Image.new("RGBA", (hi, hi), rgba(opaque_bg))
    else:
        base = Image.new("RGBA", (hi, hi), (0, 0, 0, 0))

    draw = ImageDraw.Draw(base)
    cx = cy = hi / 2.0
    scale = (hi / viewbox) if target_extent is None else ((size * target_extent / MAX_EXTENT) * aa / 2.0)

    def sc(v: float) -> float:
        return v * scale

    if tile == "light":
        r_outer = round(sc(34))
        draw.rounded_rectangle((0, 0, hi - 1, hi - 1), radius=r_outer, fill=rgba(LIGHT_RIM))
        inset = sc(6)
        r_inner = round(sc(28))
        draw.rounded_rectangle(
            (inset, inset, hi - 1 - inset, hi - 1 - inset),
            radius=r_inner,
            fill=rgba(LIGHT_BG),
        )
    elif tile == "dark":
        r_outer = round(sc(34))
        draw.rounded_rectangle((0, 0, hi - 1, hi - 1), radius=r_outer, fill=rgba(DARK_RIM))
        inset = sc(6)
        r_inner = round(sc(28))
        draw.rounded_rectangle(
            (inset, inset, hi - 1 - inset, hi - 1 - inset),
            radius=r_inner,
            fill=rgba(DARK_BG),
            outline=rgba(DARK_BORDER),
            width=max(1, round(sc(1.5))),
        )

    is_dark = "dark" in variant
    has_outer_ring = variant in ("tile-light", "tile-dark", "adaptive-light", "adaptive-dark")
    if has_outer_ring and monochrome is None:
        ring_color = LIGHT_RIM if not is_dark else DARK_RIM
        rw = max(1, round(sc(1.5)))
        rr = sc(52)
        draw.ellipse((cx - rr, cy - rr, cx + rr, cy + rr), outline=rgba(ring_color), width=rw)

    orbits_spec = (
        (-30.0, monochrome or ORBIT_GRAY, 2.75),
        (30.0, monochrome or (DARK_ORBIT_LIGHT if is_dark else LIGHT_ORBIT_DARK), 2.5),
        (90.0, monochrome or ORANGE, 2.5),
    )

    use_transparent_cutout = variant == "transparent-dark" and monochrome is None
    orbit_layer = Image.new("RGBA", (hi, hi), (0, 0, 0, 0)) if use_transparent_cutout else base
    odraw = ImageDraw.Draw(orbit_layer)

    for deg, col, sw in orbits_spec:
        rad = math.radians(deg)
        edges: tuple[list[tuple[float, float]], list[tuple[float, float]]] = ([], [])
        for idx in range(1440):
            t = idx * math.tau / 1440
            x = ORBIT_RX * math.cos(t)
            y = ORBIT_RY * math.sin(t)
            nx = math.cos(t) / ORBIT_RX
            ny = math.sin(t) / ORBIT_RY
            nlen = math.hypot(nx, ny)
            for edge, sign in zip(edges, (1.0, -1.0)):
                ex = x + sign * (sw / 2.0) * nx / nlen
                ey = y + sign * (sw / 2.0) * ny / nlen
                px = cx + sc(ex * math.cos(rad) - ey * math.sin(rad))
                py = cy + sc(ex * math.sin(rad) + ey * math.cos(rad))
                edge.append((px, py))
        odraw.polygon(edges[0] + edges[1][::-1], fill=rgba(col))

    if use_transparent_cutout:
        alpha = orbit_layer.getchannel("A")
        cut_mask = Image.new("L", (hi, hi), 255)
        cm_draw = ImageDraw.Draw(cut_mask)
        cr = sc(CUTOUT_RADIUS)
        for nx, ny, _ in NODES:
            px, py = cx + sc(nx), cy + sc(ny)
            cm_draw.ellipse((px - cr, py - cr, px + cr, py + cr), fill=0)
        orbit_layer.putalpha(ImageChops.multiply(alpha, cut_mask))
        base = Image.alpha_composite(base, orbit_layer)
        draw = ImageDraw.Draw(base)

    # Nucleus
    nr1 = sc(11.0)
    draw.ellipse((cx - nr1, cy - nr1, cx + nr1, cy + nr1), fill=rgba(monochrome or ORANGE))
    nr2 = sc(4.5)
    if monochrome is not None:
        # Punch transparent nucleus core for monochrome adaptive/notification icons.
        alpha = base.getchannel("A")
        core_mask = Image.new("L", (hi, hi), 255)
        ImageDraw.Draw(core_mask).ellipse((cx - nr2, cy - nr2, cx + nr2, cy + nr2), fill=0)
        base.putalpha(ImageChops.multiply(alpha, core_mask))
        draw = ImageDraw.Draw(base)
    else:
        draw.ellipse((cx - nr2, cy - nr2, cx + nr2, cy + nr2), fill=rgba(LIGHT_BG))

    # Neural Nodes
    for nx, ny, ncol in NODES:
        px, py = cx + sc(nx), cy + sc(ny)
        if use_transparent_cutout:
            r = sc(5.0)
            draw.ellipse((px - r, py - r, px + r, py + r), fill=rgba(ncol))
        elif monochrome is not None:
            r = sc(5.8)
            draw.ellipse((px - r, py - r, px + r, py + r), fill=rgba(monochrome))
        else:
            stroke_c = DARK_BG if is_dark else LIGHT_BG
            r_outer = sc(5.8 + 1.0)
            r_inner = sc(5.8 - 1.0)
            draw.ellipse((px - r_outer, py - r_outer, px + r_outer, py + r_outer), fill=rgba(stroke_c))
            draw.ellipse((px - r_inner, py - r_inner, px + r_inner, py + r_inner), fill=rgba(ncol))

    return base.resize((size, size), Image.Resampling.LANCZOS)


def android_vector(
    variant: str,
    canvas_dp: int,
    artwork_radius_dp: float,
    *,
    monochrome: bool = False,
) -> str:
    """Emit crisp Android VectorDrawable XML matching our 4 supplied SVGs."""
    scale = artwork_radius_dp / MAX_EXTENT
    is_dark = "dark" in variant
    has_outer_ring = variant in ("adaptive-light", "adaptive-dark") and not monochrome
    cutout_orbits = variant == "transparent-dark" and not monochrome
    half = canvas_dp / 2.0

    circle_path = lambda x, y, r: f"M{x - r:g},{y:g}a{r:g},{r:g} 0,1 0,{2 * r:g},0a{r:g},{r:g} 0,1 0,{-2 * r:g},0Z"
    ellipse_path = f"M-{ORBIT_RX:g},0A{ORBIT_RX:g},{ORBIT_RY:g} 0,1 0,{ORBIT_RX:g},0A{ORBIT_RX:g},{ORBIT_RY:g} 0,1 0,-{ORBIT_RX:g},0Z"

    lines: list[str] = []
    if has_outer_ring:
        rc = DARK_RIM if is_dark else LIGHT_RIM
        lines.append(
            f'        <path android:pathData="{circle_path(0, 0, 52)}" '
            f'android:fillColor="#00000000" android:strokeColor="{rc}" android:strokeWidth="1.5"/>'
        )

    orbits_spec = (
        (-30.0, "#FFFFFF" if monochrome else ORBIT_GRAY, 2.75),
        (30.0, "#FFFFFF" if monochrome else (DARK_ORBIT_LIGHT if is_dark else LIGHT_ORBIT_DARK), 2.5),
        (90.0, "#FFFFFF" if monochrome else ORANGE, 2.5),
    )
    for deg, col, sw in orbits_spec:
        if cutout_orbits:
            for seg in trimmed_orbit_segments(deg):
                d = "M" + "L".join(f"{x:.2f},{y:.2f}" for x, y in seg)
                lines.append(
                    f'        <path android:pathData="{d}" '
                    f'android:fillColor="#00000000" android:strokeColor="{col}" '
                    f'android:strokeWidth="{sw:g}" android:strokeLineCap="butt"/>'
                )
        else:
            lines.append(
                f'        <group android:rotation="{deg:g}">'
                f'<path android:pathData="{ellipse_path}" '
                f'android:fillColor="#00000000" android:strokeColor="{col}" '
                f'android:strokeWidth="{sw:g}"/></group>'
            )

    if monochrome:
        lines.append(
            f'        <path android:pathData="{circle_path(0, 0, 11)}{circle_path(0, 0, 4.5)}" '
            'android:fillType="evenOdd" android:fillColor="#FFFFFF"/>'
        )
    else:
        lines.append(f'        <path android:pathData="{circle_path(0, 0, 11)}" android:fillColor="{ORANGE}"/>')
        lines.append(f'        <path android:pathData="{circle_path(0, 0, 4.5)}" android:fillColor="{LIGHT_BG}"/>')

    for nx, ny, ncol in NODES:
        if monochrome:
            lines.append(f'        <path android:pathData="{circle_path(nx, ny, 5.8)}" android:fillColor="#FFFFFF"/>')
        elif cutout_orbits:
            lines.append(f'        <path android:pathData="{circle_path(nx, ny, 5.0)}" android:fillColor="{ncol}"/>')
        else:
            halo = DARK_BG if is_dark else LIGHT_BG
            lines.append(
                f'        <path android:pathData="{circle_path(nx, ny, 5.8)}" '
                f'android:fillColor="{ncol}" android:strokeColor="{halo}" android:strokeWidth="2"/>'
            )

    return (
        f'<?xml version="1.0" encoding="utf-8"?>\n'
        f'<vector xmlns:android="{ANDROID}" android:width="{canvas_dp}dp" '
        f'android:height="{canvas_dp}dp" android:viewportWidth="{canvas_dp}" '
        f'android:viewportHeight="{canvas_dp}">\n'
        f'    <group android:translateX="{half:g}" android:translateY="{half:g}" '
        f'android:scaleX="{scale:.9f}" android:scaleY="{scale:.9f}">\n'
        + "\n".join(lines)
        + "\n    </group>\n</vector>\n"
    )


def save_res_and_archive(relative: str, content: str) -> None:
    write(LIB / "android/native" / relative, content)
    write(RES / relative, content)


def verify_sources() -> dict:
    provenance = {}
    for name, expected in SVG_SOURCES.items():
        path = SRC / name
        if not path.is_file():
            raise ValueError(f"Missing source SVG: {path}")
        digest = sha(path)
        if digest != expected:
            raise ValueError(f"Source SVG hash mismatch for {name}: {digest} != {expected}")
        ET.parse(path)
        provenance["new-atomic-icons/source/" + name] = {"sha256": digest, "operation": "unchanged supplied SVG"}
    for name, expected in MASCOT_HASHES.items():
        path = ASSETS / name
        digest = sha(path)
        if digest != expected:
            raise ValueError(f"Named source hash differs for {name}: {digest} != {expected}")
        provenance[name] = {"sha256": digest, "operation": "unchanged copy"}
    return provenance


def build() -> None:
    # 1. Clean editable SVG library copies matching source SVGs
    for src_name, dst_name in (
        ("atomic-Icon-light.svg", "atomic-icon-light.svg"),
        ("atomic-icon-dark.svg", "atomic-icon-dark.svg"),
        ("Atomic-Icon-Transparent Light-Mode.svg", "atomic-icon-on-light.svg"),
        ("Atomic-Icon-Transparent Dark-Mode.svg", "atomic-icon-on-dark.svg"),
    ):
        (LIB / "svg").mkdir(parents=True, exist_ok=True)
        shutil.copyfile(SRC / src_name, LIB / "svg" / dst_name)

    # 2. Flutter resolution-aware transparent brand logos (1x=120, 2x=240, 3x=360, 4x=480)
    for variant, filename in (("transparent-light", "atomic-icon-on-light.png"), ("transparent-dark", "atomic-icon-on-dark.png")):
        for folder, px in (("", 120), ("2.0x", 240), ("3.0x", 360), ("4.0x", 480)):
            out = LIB / "png" / folder / filename if folder else LIB / "png" / filename
            save_png(out, render_atom(variant, px, viewbox=120.0))

    # 3. Settings UI tile previews (exact rounded square app tiles: 1x=48, 2x=96, 3x=144, 4x=192)
    for variant, filename in (("tile-light", "app-icon-light.png"), ("tile-dark", "app-icon-dark.png")):
        tile = "light" if variant == "tile-light" else "dark"
        for folder, px in (("", 48), ("2.0x", 96), ("3.0x", 144), ("4.0x", 192)):
            out = LIB / "png" / folder / filename if folder else LIB / "png" / filename
            save_png(out, render_atom(variant, px, viewbox=160.0, tile=tile))

    # 4. Flutter splash static marks (480x480 transparent light/dark)
    save_png(SPLASH_DIR / "atomic-icon-light.png", render_atom("transparent-light", 480, viewbox=120.0))
    save_png(SPLASH_DIR / "atomic-icon-dark.png", render_atom("transparent-dark", 480, viewbox=120.0))
    save_png(LIB / "splash/atomic-splash-on-light.png", render_atom("transparent-light", 576, viewbox=120.0, target_extent=SPLASH_ARTWORK_RADIUS_DP / 144.0))
    save_png(LIB / "splash/atomic-splash-on-dark.png", render_atom("transparent-dark", 576, viewbox=120.0, target_extent=SPLASH_ARTWORK_RADIUS_DP / 144.0))

    # 5. Android adaptive launchers: Light (default) & Dark (user-selectable activity-alias)
    save_res_and_archive("drawable/atomic_launcher_foreground.xml", android_vector("adaptive-light", 108, LAUNCHER_ADAPTIVE_RADIUS_DP))
    save_res_and_archive("drawable/atomic_launcher_dark_foreground.xml", android_vector("adaptive-dark", 108, LAUNCHER_ADAPTIVE_RADIUS_DP))
    save_res_and_archive("drawable/atomic_launcher_monochrome.xml", android_vector("adaptive-light", 108, LAUNCHER_ADAPTIVE_RADIUS_DP, monochrome=True))

    save_png(LIB / "android/adaptive-foreground.png", render_atom("adaptive-light", 432, target_extent=LAUNCHER_ADAPTIVE_RADIUS_DP / 54.0))
    save_png(LIB / "android/dark/adaptive-foreground.png", render_atom("adaptive-dark", 432, target_extent=LAUNCHER_ADAPTIVE_RADIUS_DP / 54.0))
    save_png(LIB / "android/adaptive-monochrome.png", render_atom("adaptive-light", 432, target_extent=LAUNCHER_ADAPTIVE_RADIUS_DP / 54.0, monochrome="#FFFFFF"))

    write(LIB / "android/adaptive-background.svg", f'<svg xmlns="{SVG}" width="108" height="108" viewBox="0 0 108 108"><path fill="{LIGHT_BG}" d="M0 0h108v108H0z"/></svg>\n')
    write(LIB / "android/dark/adaptive-background.svg", f'<svg xmlns="{SVG}" width="108" height="108" viewBox="0 0 108 108"><path fill="{DARK_BG}" d="M0 0h108v108H0z"/></svg>\n')

    save_res_and_archive(
        "values/ic_launcher_background.xml",
        f'<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        f'    <color name="ic_launcher_background">{LIGHT_BG}</color>\n'
        f'    <color name="ic_launcher_dark_background">{DARK_BG}</color>\n</resources>\n',
    )

    adaptive_light = (
        f'<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="{ANDROID}">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@drawable/atomic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@drawable/atomic_launcher_monochrome"/>\n</adaptive-icon>\n'
    )
    adaptive_dark = (
        f'<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="{ANDROID}">\n'
        '    <background android:drawable="@color/ic_launcher_dark_background"/>\n'
        '    <foreground android:drawable="@drawable/atomic_launcher_dark_foreground"/>\n'
        '    <monochrome android:drawable="@drawable/atomic_launcher_monochrome"/>\n</adaptive-icon>\n'
    )
    for name in ("launcher_icon", "ic_launcher"):
        save_res_and_archive(f"mipmap-anydpi-v26/{name}.xml", adaptive_light)
    save_res_and_archive("mipmap-anydpi-v26/launcher_icon_dark.xml", adaptive_dark)

    # Legacy density-bucket launcher PNGs (48..192) matching rounded SVG tiles
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        img_light = render_atom("tile-light", size, viewbox=160.0, tile="light")
        save_png(LIB / f"android/legacy/launcher-{size}.png", img_light)
        for name in ("launcher_icon", "ic_launcher"):
            save_png(RES / f"mipmap-{density}/{name}.png", img_light)

        img_dark = render_atom("tile-dark", size, viewbox=160.0, tile="dark")
        save_png(LIB / f"android/dark/legacy/launcher-{size}.png", img_dark)
        save_png(RES / f"mipmap-{density}/launcher_icon_dark.png", img_dark)

    # Play Store & full-bleed opaque squares (no rounded outer corner holes!)
    play_light = render_atom("tile-light", 512, viewbox=160.0, opaque_bg=LIGHT_BG)
    save_png(LIB / "android/google-play-512.png", play_light)
    save_png(LIB / "android/launcher-source-1024.png", render_atom("tile-light", 1024, viewbox=160.0, opaque_bg=LIGHT_BG))
    save_png(LIB / "android/dark/google-play-512.png", render_atom("tile-dark", 512, viewbox=160.0, opaque_bg=DARK_BG))
    save_png(LIB / "android/dark/launcher-source-1024.png", render_atom("tile-dark", 1024, viewbox=160.0, opaque_bg=DARK_BG))

    # 6. Android native splash vectors & day/night colors
    save_res_and_archive("drawable/atomic_splash_logo.xml", android_vector("transparent-light", 288, SPLASH_ARTWORK_RADIUS_DP))
    save_res_and_archive("drawable-night/atomic_splash_logo.xml", android_vector("transparent-dark", 288, SPLASH_ARTWORK_RADIUS_DP))
    for qualifier, color in (("values", LIGHT_BG), ("values-night", DARK_BG)):
        save_res_and_archive(
            f"{qualifier}/atomic_brand_colors.xml",
            f'<?xml version="1.0" encoding="utf-8"?>\n<resources><color name="atomic_splash_background">{color}</color></resources>\n',
        )
    launch_bg = (
        f'<?xml version="1.0" encoding="utf-8"?>\n<layer-list xmlns:android="{ANDROID}">\n'
        '    <item android:drawable="@color/atomic_splash_background"/>\n'
        '    <item android:gravity="center" android:drawable="@drawable/atomic_splash_logo"/>\n</layer-list>\n'
    )
    for qualifier in ("drawable", "drawable-v21"):
        save_res_and_archive(f"{qualifier}/launch_background.xml", launch_bg)
    for qualifier, parent in (("values-v31", "Theme.Light.NoTitleBar"), ("values-night-v31", "Theme.Black.NoTitleBar")):
        style = (
            '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
            f'    <style name="LaunchTheme" parent="@android:style/{parent}">\n'
            '        <item name="android:windowBackground">@drawable/launch_background</item>\n'
            '        <item name="android:windowSplashScreenBackground">@color/atomic_splash_background</item>\n'
            '        <item name="android:windowSplashScreenAnimatedIcon">@drawable/atomic_splash_logo</item>\n'
            '    </style>\n</resources>\n'
        )
        save_res_and_archive(f"{qualifier}/styles.xml", style)

    # 7. Mascot static fallbacks (unchanged first-frame contract)
    for name, fallback in (("devbehindyou-worker", "devbehindyou-worker-static"), ("dotgrid-blink-transparent", "dotgrid-static")):
        with Image.open(ASSETS / "Atomic Icons" / f"{name}.gif") as animation:
            save_png(LIB / f"png/{fallback}.png", animation.convert("RGBA"))

    # 8. Notification small monochrome drawable + rasters
    notification = (
        f'<?xml version="1.0" encoding="utf-8"?>\n<vector xmlns:android="{ANDROID}" '
        'android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">\n'
        '    <path android:pathData="M3,12a9,4 0,1 0,18,0a9,4 0,1 0,-18,0Z" android:fillColor="#00000000" android:strokeColor="#FFFFFFFF" android:strokeWidth="2"/>\n'
        '    <group android:rotation="60" android:pivotX="12" android:pivotY="12"><path android:pathData="M3,12a9,4 0,1 0,18,0a9,4 0,1 0,-18,0Z" android:fillColor="#00000000" android:strokeColor="#FFFFFFFF" android:strokeWidth="2"/></group>\n'
        '    <path android:pathData="M9.5,12a2.5,2.5 0,1 0,5,0a2.5,2.5 0,1 0,-5,0Z" android:fillColor="#FFFFFFFF"/>\n</vector>\n'
    )
    save_res_and_archive("drawable/atomic_notification.xml", notification)
    notify = Image.new("RGBA", (96, 96), (0, 0, 0, 0))
    nd = ImageDraw.Draw(notify)
    for rot in (0, 60):
        pts = []
        for i in range(361):
            t, a = math.radians(i), math.radians(rot)
            x, y = 36 * math.cos(t), 16 * math.sin(t)
            pts.append((48 + x * math.cos(a) - y * math.sin(a), 48 + x * math.sin(a) + y * math.cos(a)))
        nd.line(pts, fill="white", width=8, joint="curve")
    nd.ellipse((38, 38, 58, 58), fill="white")
    for s in (24, 36, 48, 72, 96):
        save_png(LIB / f"android/notification/notification-{s}.png", notify.resize((s, s), Image.Resampling.LANCZOS))

    # 9. Cross-platform scaffolds (Web, iOS opaque, macOS rounded tile, Windows .ico, docs)
    save_png(ROOT / "web/favicon.png", render_atom("tile-light", 64, viewbox=160.0, tile="light"))
    for s in (192, 512):
        save_png(ROOT / f"web/icons/Icon-{s}.png", render_atom("tile-light", s, viewbox=160.0, tile="light"))
        save_png(ROOT / f"web/icons/Icon-maskable-{s}.png", render_atom("tile-light", s, viewbox=160.0, opaque_bg=LIGHT_BG))
    save_png(ROOT / "docs/assets/atomic-icon.png", render_atom("tile-light", 256, viewbox=160.0, tile="light"))

    ios_dir = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    if (ios_dir / "Contents.json").is_file():
        contents = json.loads((ios_dir / "Contents.json").read_text(encoding="utf-8"))
        for entry in contents["images"]:
            base_s = float(entry["size"].split("x")[0])
            scale_s = int(entry["scale"].rstrip("x"))
            px = round(base_s * scale_s)
            save_png(ios_dir / entry["filename"], render_atom("tile-light", px, viewbox=160.0, opaque_bg=LIGHT_BG))

    mac_dir = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    if (mac_dir / "Contents.json").is_file():
        for px in (16, 32, 64, 128, 256, 512, 1024):
            save_png(mac_dir / f"app_icon_{px}.png", render_atom("tile-light", px, viewbox=160.0, tile="light"))

    win_ico = ROOT / "windows/runner/resources/app_icon.ico"
    if win_ico.parent.is_dir():
        ico_base = render_atom("tile-light", 256, viewbox=160.0, tile="light")
        ico_base.save(win_ico, format="ICO", sizes=[(16, 16), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])

    preview()


def preview() -> None:
    board = Image.new("RGB", (1460, 680), "#DFE2DC")
    draw = ImageDraw.Draw(board)
    items = (
        ("Light circle", "adaptive-light", LIGHT_BG, "circle", None),
        ("Light rounded", "adaptive-light", LIGHT_BG, "round", None),
        ("Dark circle", "adaptive-dark", DARK_BG, "circle", None),
        ("Dark rounded", "adaptive-dark", DARK_BG, "round", None),
        ("Themed dark", "adaptive-dark", DARK_BG, "circle", "#FFFFFF"),
    )
    for i, (label, var, bg, shape, mono) in enumerate(items):
        x = 30 + i * 280
        layer = render_atom(var, 324, opaque_bg=bg, target_extent=LAUNCHER_ADAPTIVE_RADIUS_DP / 54.0, monochrome=mono)
        icon = layer.crop((54, 54, 270, 270))
        mask = Image.new("L", (216, 216), 0)
        md = ImageDraw.Draw(mask)
        if shape == "round":
            md.rounded_rectangle((0, 0, 215, 215), radius=48, fill=255)
        else:
            md.ellipse((0, 0, 215, 215), fill=255)
        board.paste(icon.convert("RGB"), (x, 55), mask)
        draw.text((x, 24), label, fill="#1B1B1B")

    for i, (title, var, bg) in enumerate((
        ("Light 108dp adaptive (red=66dp safe)", "adaptive-light", LIGHT_BG),
        ("Dark 108dp adaptive (red=66dp safe)", "adaptive-dark", DARK_BG),
    )):
        ox = 30 + i * 380
        adaptive = render_atom(var, 324, opaque_bg=bg, target_extent=LAUNCHER_ADAPTIVE_RADIUS_DP / 54.0)
        board.paste(adaptive.convert("RGB"), (ox, 320))
        draw.rectangle((ox, 320, ox + 323, 643), outline="#555555", width=1)
        draw.ellipse((ox + 63, 383, ox + 261, 581), outline="#CE4A4A", width=2)
        draw.text((ox, 295), title, fill="#1B1B1B")

    splash_l = render_atom("transparent-light", 288, viewbox=120.0, opaque_bg=LIGHT_BG, target_extent=SPLASH_ARTWORK_RADIUS_DP / 144.0)
    splash_d = render_atom("transparent-dark", 288, viewbox=120.0, opaque_bg=DARK_BG, target_extent=SPLASH_ARTWORK_RADIUS_DP / 144.0)
    board.paste(splash_l.convert("RGB"), (800, 320))
    draw.ellipse((848, 368, 1040, 560), outline="#CE4A4A", width=2)
    draw.text((800, 295), "Splash Light (red=192dp)", fill="#1B1B1B")
    board.paste(splash_d.convert("RGB"), (1130, 320))
    draw.ellipse((1178, 368, 1370, 560), outline="#CE4A4A", width=2)
    draw.text((1130, 295), "Splash Dark (red=192dp)", fill="#1B1B1B")
    save_png(LIB / "previews/android-masks-safe-zones.png", board)


def verify(provenance: dict) -> dict:
    for name, expected in SVG_SOURCES.items():
        assert sha(SRC / name) == expected, f"Source SVG differs: {name}"
    for name, expected in MASCOT_HASHES.items():
        assert sha(ASSETS / name) == expected, f"Named mascot/artwork differs: {name}"

    checked = []
    for path in sorted(LIB.rglob("*")):
        if not path.is_file() or path.name in ("manifest.json", "README.md"):
            continue
        row = {"path": path.relative_to(ASSETS).as_posix(), "bytes": path.stat().st_size, "sha256": sha(path)}
        if path.suffix.lower() in (".png", ".gif"):
            with Image.open(path) as image:
                row.update({"width": image.width, "height": image.height, "mode": image.mode, "frames": getattr(image, "n_frames", 1)})
                if path.suffix == ".png":
                    row["alphaRange"] = list(image.convert("RGBA").getchannel("A").getextrema())
        elif path.suffix in (".svg", ".xml"):
            ET.parse(path)
        checked.append(row)

    for fg_path in (LIB / "android/adaptive-foreground.png", LIB / "android/dark/adaptive-foreground.png"):
        alpha = Image.open(fg_path).convert("RGBA").getchannel("A")
        max_r = max(math.hypot(x + 0.5 - 216, y + 0.5 - 216) for y in range(432) for x in range(432) if alpha.getpixel((x, y)) >= 128)
        assert max_r <= 132, f"Adaptive artwork outside central 66dp safe circle: {fg_path}"
    for library in (LIB / "android/native").rglob("*.xml"):
        assert library.read_bytes() == (RES / library.relative_to(LIB / "android/native")).read_bytes(), "Native/library drift"

    return {
        "version": 2,
        "supportedConfiguredReleasePlatforms": ["android"],
        "sources": provenance,
        "android": {
            "adaptiveCanvasDp": 108,
            "adaptiveSafeDiameterDp": 66,
            "adaptiveArtworkRadiusDp": LAUNCHER_ADAPTIVE_RADIUS_DP,
            "nativeSplashCanvasDp": 288,
            "nativeSplashSafeDiameterDp": 192,
            "nativeSplashArtworkRadiusDp": SPLASH_ARTWORK_RADIUS_DP,
            "launcherModes": ["light", "dark"],
        },
        "files": checked,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    provenance = verify_sources()
    if not args.verify_only:
        build()
    manifest = verify(provenance)
    manifest_path = LIB / "manifest.json"
    if args.verify_only:
        stored = json.loads(manifest_path.read_text(encoding="utf-8"))
        assert stored == manifest, "Generated manifest differs; run generator to update"
    else:
        write(manifest_path, json.dumps(manifest, indent=2, ensure_ascii=True) + "\n")
    print(json.dumps({"outcome": "passed", "files": len(manifest["files"]), "platforms": ["android", "ios", "macos", "windows", "web"]}))


if __name__ == "__main__":
    main()
