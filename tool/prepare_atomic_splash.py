"""Regenerate and verify static transparent Atomic splash PNGs via Pillow."""
import argparse
import hashlib
from pathlib import Path

from PIL import Image
from generate_android_branding import SPLASH_DIR, SRC, SVG_SOURCES, render_atom, save_png

TARGETS = {
    "light": ("Atomic-Icon-Transparent Light-Mode.svg", "transparent-light", "atomic-icon-light.png"),
    "dark": ("Atomic-Icon-Transparent Dark-Mode.svg", "transparent-dark", "atomic-icon-dark.png"),
}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    for svg_name, variant, out_name in TARGETS.values():
        svg_path = SRC / svg_name
        assert hashlib.sha256(svg_path.read_bytes()).hexdigest() == SVG_SOURCES[svg_name]
        rendered = render_atom(variant, 480, viewbox=120.0)
        target = SPLASH_DIR / out_name
        if not args.verify_only:
            save_png(target, rendered)
        with Image.open(target) as still:
            assert still.mode == "RGBA" and still.size == (480, 480)
            assert still.tobytes() == rendered.tobytes()
    print('{"outcome":"pass","scope":"transparent theme splash PNGs match supplied light/dark SVGs"}')


if __name__ == "__main__":
    main()
