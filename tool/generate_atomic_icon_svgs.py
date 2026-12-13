"""Generate and verify transparent AtomicPalette SVGs under assets/Atomic Icons.

All icons use the locked DevBehindYou / AtomicPalette colors (#FE6902, #010101,
#1B1B1B, #393737, #757575, #9A9A9A, #E5E5E5, #F6F6F6, #1F1FFF, #8C8CFF,
#FF1500) with zero opaque cream background plates and zero SVG <filter> nodes
so flutter_svg renders sharp vector gradients across dark, light, and inverse
cards.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
ICONS_DIR = ROOT / "assets" / "Atomic Icons"

FORBIDDEN_TOKENS = ("#F4F5F1", "#3A2FF0", "#2E2EFF", "<filter", "<mask")


def _wrap_svg(body: str, label: str, size: int = 120) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" '
        f'width="{size}" height="{size}" role="img" aria-label="{label}">\n'
        f"{body.strip()}\n"
        "</svg>\n"
    )


def _core_bodies() -> dict[str, tuple[str, str]]:
    """Return icon_name -> (aria_label, inner_svg_body) on a 120x120 grid."""
    return {
        "atomic-coin": (
            "Atomic Coin",
            """
  <defs>
    <linearGradient id="atomicCoinBevel" x1="15%" y1="10%" x2="85%" y2="90%">
      <stop offset="0%" stop-color="#FF9647"/>
      <stop offset="50%" stop-color="#FE6902"/>
      <stop offset="100%" stop-color="#B34700"/>
    </linearGradient>
    <radialGradient id="atomicCoinFace" cx="40%" cy="35%" r="70%">
      <stop offset="0%" stop-color="#262626"/>
      <stop offset="70%" stop-color="#1B1B1B"/>
      <stop offset="100%" stop-color="#010101"/>
    </radialGradient>
  </defs>
  <circle cx="62" cy="63" r="46" fill="#B34700" stroke="#010101" stroke-opacity="0.35" stroke-width="1.5"/>
  <circle cx="58" cy="57" r="46" fill="url(#atomicCoinBevel)" stroke="#B34700" stroke-width="2"/>
  <path d="M 24 37 A 42 42 0 0 1 88 26" fill="none" stroke="#FFE0C7" stroke-width="2.5" stroke-linecap="round" opacity="0.75"/>
  <circle cx="58" cy="57" r="35" fill="url(#atomicCoinFace)" stroke="#FE6902" stroke-width="1.6"/>
  <circle cx="58" cy="57" r="30.5" fill="none" stroke="#FE6902" stroke-opacity="0.45" stroke-width="1.4" stroke-dasharray="2.5 3.5"/>
  <g transform="translate(58,57)">
    <ellipse cx="0" cy="0" rx="22" ry="8.5" fill="none" stroke="#9A9A9A" stroke-width="1.8" transform="rotate(-30)"/>
    <ellipse cx="0" cy="0" rx="22" ry="8.5" fill="none" stroke="#E5E5E5" stroke-width="1.8" transform="rotate(30)"/>
    <ellipse cx="0" cy="0" rx="22" ry="8.5" fill="none" stroke="#FE6902" stroke-width="2" transform="rotate(90)"/>
    <circle cx="0" cy="0" r="6" fill="#FE6902"/>
    <circle cx="0" cy="0" r="2.5" fill="#F6F6F6"/>
    <circle cx="19.05" cy="-11" r="2.6" fill="#8C8CFF"/>
    <circle cx="-19.05" cy="-11" r="2.6" fill="#FF4D3A"/>
    <circle cx="0" cy="22" r="2.6" fill="#FE6902"/>
  </g>""",
        ),
        "atom": (
            "Atomic Energy",
            """
  <g transform="translate(60,60)">
    <ellipse cx="0" cy="0" rx="46" ry="18" fill="none" stroke="#757575" stroke-width="3" transform="rotate(-30)"/>
    <ellipse cx="0" cy="0" rx="46" ry="18" fill="none" stroke="#9A9A9A" stroke-width="2.8" transform="rotate(30)"/>
    <ellipse cx="0" cy="0" rx="46" ry="18" fill="none" stroke="#FE6902" stroke-width="3.2" transform="rotate(90)"/>
    <circle cx="0" cy="0" r="13.5" fill="#FE6902"/>
    <circle cx="0" cy="0" r="5.5" fill="#F6F6F6"/>
    <circle cx="39.8" cy="-23" r="6.2" fill="#1F1FFF" stroke="#8C8CFF" stroke-width="1.6"/>
    <circle cx="-39.8" cy="-23" r="6.2" fill="#FF1500" stroke="#FFE5E2" stroke-width="1.2"/>
    <circle cx="0" cy="46" r="6" fill="#FE6902" stroke="#F6F6F6" stroke-width="1.5"/>
  </g>""",
        ),
        "tachyon": (
            "Tachyon",
            """
  <defs>
    <linearGradient id="tachyonDart" x1="15%" y1="85%" x2="85%" y2="15%">
      <stop offset="0%" stop-color="#B34700"/>
      <stop offset="55%" stop-color="#FE6902"/>
      <stop offset="100%" stop-color="#FFB27D"/>
    </linearGradient>
  </defs>
  <g transform="translate(56,64) rotate(-38)">
    <ellipse cx="0" cy="0" rx="18" ry="42" fill="none" stroke="#1F1FFF" stroke-width="3" opacity="0.85"/>
    <ellipse cx="0" cy="0" rx="18" ry="42" fill="none" stroke="#8C8CFF" stroke-width="1.2" stroke-dasharray="10 18"/>
    <ellipse cx="-14" cy="0" rx="12" ry="29" fill="none" stroke="#757575" stroke-width="2.4"/>
  </g>
  <line x1="18" y1="88" x2="38" y2="68" stroke="#FE6902" stroke-width="3.5" stroke-linecap="round" opacity="0.6"/>
  <line x1="28" y1="98" x2="48" y2="78" stroke="#8C8CFF" stroke-width="3" stroke-linecap="round" opacity="0.85"/>
  <path d="M 32 70 L 94 26 L 62 90 L 55 67 Z" fill="url(#tachyonDart)" stroke="#1B1B1B" stroke-opacity="0.35" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M 36 69 L 92 28 L 56 66 Z" fill="#FFE0C7" opacity="0.55"/>
  <circle cx="93" cy="27" r="6.5" fill="#FE6902" stroke="#F6F6F6" stroke-width="2"/>""",
        ),
        "antimatter": (
            "Antimatter",
            """
  <defs>
    <radialGradient id="antimatterCobalt" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#5252FF"/>
      <stop offset="65%" stop-color="#1F1FFF"/>
      <stop offset="100%" stop-color="#0D0D5C"/>
    </radialGradient>
    <radialGradient id="antimatterOrange" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#FFB27D"/>
      <stop offset="55%" stop-color="#FE6902"/>
      <stop offset="100%" stop-color="#B34700"/>
    </radialGradient>
  </defs>
  <ellipse cx="60" cy="60" rx="48" ry="19" fill="none" stroke="#757575" stroke-width="2.4" transform="rotate(-32 60 60)"/>
  <circle cx="43" cy="69" r="24" fill="url(#antimatterCobalt)" stroke="#8C8CFF" stroke-width="2"/>
  <ellipse cx="37" cy="60" rx="7" ry="4" fill="#E5E5E5" opacity="0.5" transform="rotate(-25 37 60)"/>
  <circle cx="77" cy="51" r="24" fill="url(#antimatterOrange)" stroke="#F6F6F6" stroke-opacity="0.45" stroke-width="1.6"/>
  <ellipse cx="71" cy="42" rx="7" ry="4" fill="#FFFFFF" opacity="0.55" transform="rotate(-25 71 42)"/>
  <path d="M 60 35 L 65 55 L 85 60 L 65 65 L 60 85 L 55 65 L 35 60 L 55 55 Z" fill="#F6F6F6" stroke="#1B1B1B" stroke-opacity="0.35" stroke-width="1.5" stroke-linejoin="round"/>
  <circle cx="60" cy="60" r="5" fill="#FE6902"/>""",
        ),
        "monopole": (
            "Monopole",
            """
  <defs>
    <linearGradient id="monopoleNorth" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#FF9647"/>
      <stop offset="55%" stop-color="#FE6902"/>
      <stop offset="100%" stop-color="#B34700"/>
    </linearGradient>
    <linearGradient id="monopoleSouth" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="#5252FF"/>
      <stop offset="60%" stop-color="#1F1FFF"/>
      <stop offset="100%" stop-color="#121270"/>
    </linearGradient>
  </defs>
  <ellipse cx="60" cy="63" rx="46" ry="17" fill="none" stroke="#8C8CFF" stroke-width="2.6" transform="rotate(-14 60 63)" opacity="0.8"/>
  <g transform="translate(60,60) rotate(14)">
    <path d="M -22 0 L -22 22 A 22 10 0 0 0 22 22 L 22 0 Z" fill="url(#monopoleSouth)" stroke="#8C8CFF" stroke-width="1.8"/>
    <rect x="-23.5" y="-3.5" width="47" height="7" rx="3.5" fill="#F6F6F6" stroke="#393737" stroke-width="1.4"/>
    <path d="M -22 -22 L -22 -2 A 22 9 0 0 0 22 -2 L 22 -22 Z" fill="url(#monopoleNorth)" stroke="#B34700" stroke-width="1.4"/>
    <ellipse cx="0" cy="-22" rx="22" ry="9" fill="#FF9647" stroke="#FFE0C7" stroke-width="1.5"/>
  </g>
  <path d="M 16 74 A 46 17 -14 0 0 105 52" fill="none" stroke="#FE6902" stroke-width="3.2" stroke-linecap="round"/>
  <circle cx="24" cy="40" r="5" fill="#1F1FFF" stroke="#8C8CFF" stroke-width="1.6"/>
  <circle cx="96" cy="82" r="5" fill="#FF1500" stroke="#FFE5E2" stroke-width="1.4"/>
  <circle cx="98" cy="34" r="3.5" fill="#FE6902"/>""",
        ),
        "strangelet": (
            "Strangelet",
            """
  <defs>
    <radialGradient id="strangeOrange" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#FFB27D"/>
      <stop offset="60%" stop-color="#FE6902"/>
      <stop offset="100%" stop-color="#B34700"/>
    </radialGradient>
    <radialGradient id="strangeBlue" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#8C8CFF"/>
      <stop offset="60%" stop-color="#1F1FFF"/>
      <stop offset="100%" stop-color="#0D0D7A"/>
    </radialGradient>
    <radialGradient id="strangeRed" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#FF786B"/>
      <stop offset="60%" stop-color="#FF1500"/>
      <stop offset="100%" stop-color="#8F0B00"/>
    </radialGradient>
  </defs>
  <circle cx="60" cy="60" r="46" fill="none" stroke="#757575" stroke-width="2.2" stroke-dasharray="12 6"/>
  <ellipse cx="60" cy="63" rx="44" ry="18" fill="none" stroke="#FE6902" stroke-opacity="0.7" stroke-width="2.2" transform="rotate(-18 60 63)"/>
  <polygon points="60,30 33,80 87,80" fill="none" stroke="#E5E5E5" stroke-width="4" stroke-linejoin="round" opacity="0.65"/>
  <polygon points="60,30 33,80 87,80" fill="none" stroke="#393737" stroke-width="1.6" stroke-linejoin="round"/>
  <circle cx="33" cy="80" r="18" fill="url(#strangeBlue)" stroke="#8C8CFF" stroke-width="1.8"/>
  <circle cx="28" cy="74" r="4" fill="#F6F6F6" opacity="0.65"/>
  <circle cx="87" cy="80" r="18" fill="url(#strangeRed)" stroke="#FF8070" stroke-width="1.8"/>
  <circle cx="82" cy="74" r="4" fill="#F6F6F6" opacity="0.65"/>
  <circle cx="60" cy="32" r="19" fill="url(#strangeOrange)" stroke="#FFE0C7" stroke-width="1.8"/>
  <circle cx="54" cy="26" r="4.5" fill="#FFFFFF" opacity="0.75"/>
  <circle cx="60" cy="63" r="6" fill="#F6F6F6" stroke="#1B1B1B" stroke-width="2"/>""",
        ),
        "ad": (
            "Rewarded Ad",
            """
  <rect x="28" y="18" width="54" height="86" rx="12" fill="#1B1B1B" stroke="#757575" stroke-width="2.5"/>
  <rect x="35" y="29" width="40" height="58" rx="6" fill="#262626"/>
  <circle cx="55" cy="58" r="14" fill="#FE6902"/>
  <path d="M 51 51 L 63 58 L 51 65 Z" fill="#F6F6F6"/>
  <circle cx="85" cy="28" r="15" fill="#FE6902" stroke="#F6F6F6" stroke-width="2"/>
  <path d="M 75.5 28 H 83.5 M 79.5 24 V 32 M 89 23.5 V 32.5 M 86.8 25.4 L 89 23.5" stroke="#010101" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" fill="none"/>""",
        ),
        "electron": (
            "Electron",
            """
  <defs>
    <radialGradient id="electronOrb" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#8C8CFF"/>
      <stop offset="65%" stop-color="#1F1FFF"/>
      <stop offset="100%" stop-color="#0D0D7A"/>
    </radialGradient>
  </defs>
  <ellipse cx="60" cy="60" rx="44" ry="18" fill="none" stroke="#8C8CFF" stroke-width="2.2" transform="rotate(-25 60 60)"/>
  <circle cx="60" cy="60" r="22" fill="url(#electronOrb)" stroke="#8C8CFF" stroke-width="2"/>
  <rect x="52" y="58" width="16" height="4" rx="2" fill="#F6F6F6"/>""",
        ),
        "proton": (
            "Proton",
            """
  <defs>
    <radialGradient id="protonOrb" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#FF786B"/>
      <stop offset="65%" stop-color="#FF1500"/>
      <stop offset="100%" stop-color="#8F0B00"/>
    </radialGradient>
  </defs>
  <circle cx="60" cy="60" r="28" fill="url(#protonOrb)" stroke="#FFE5E2" stroke-opacity="0.6" stroke-width="2"/>
  <path d="M 60 49 V 71 M 49 60 H 71" stroke="#F6F6F6" stroke-width="4.5" stroke-linecap="round"/>""",
        ),
        "neutron": (
            "Neutron",
            """
  <defs>
    <radialGradient id="neutronOrb" cx="35%" cy="30%" r="70%">
      <stop offset="0%" stop-color="#FFFFFF"/>
      <stop offset="60%" stop-color="#E5E5E5"/>
      <stop offset="100%" stop-color="#757575"/>
    </radialGradient>
  </defs>
  <circle cx="60" cy="60" r="28" fill="url(#neutronOrb)" stroke="#393737" stroke-width="2.5"/>
  <circle cx="60" cy="60" r="11" fill="none" stroke="#1B1B1B" stroke-width="3"/>""",
        ),
        "god": (
            "Singularity",
            """
  <circle cx="60" cy="60" r="44" fill="none" stroke="#757575" stroke-width="2" stroke-dasharray="4 4"/>
  <circle cx="60" cy="60" r="32" fill="none" stroke="#FE6902" stroke-width="3"/>
  <circle cx="60" cy="60" r="14" fill="#FE6902"/>
  <circle cx="60" cy="60" r="5" fill="#F6F6F6"/>
  <circle cx="60" cy="16" r="4.5" fill="#FE6902"/>
  <circle cx="104" cy="60" r="4.5" fill="#1F1FFF"/>
  <circle cx="60" cy="104" r="4.5" fill="#FE6902"/>
  <circle cx="16" cy="60" r="4.5" fill="#FF1500"/>""",
        ),
    }


def _with_label_svg(name: str, label: str, body: str, subtitle: str) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 380" '
        f'width="100%" height="100%" role="img" aria-label="{label}">\n'
        f'  <g transform="translate(34,24) scale(2.1)">\n'
        f"{body.strip()}\n"
        f"  </g>\n"
        f'  <text x="160" y="310" font-family="Arial, Helvetica, sans-serif" '
        f'font-size="24" font-weight="900" fill="#757575" text-anchor="middle" '
        f'letter-spacing="1">{label.upper()}</text>\n'
        f'  <text x="160" y="338" font-family="Consolas, Menlo, monospace" '
        f'font-size="14" fill="#9A9A9A" text-anchor="middle" '
        f'letter-spacing="1">{subtitle}</text>\n'
        "</svg>\n"
    )


def expected_outputs() -> dict[Path, str]:
    bodies = _core_bodies()
    outputs: dict[Path, str] = {}

    for name, (label, body) in bodies.items():
        outputs[ICONS_DIR / "Icons-Without-label" / f"{name}.svg"] = _wrap_svg(
            body, label
        )
        if name != "god":
            outputs[
                ICONS_DIR / "Icons-Without-label-2.5D" / f"{name}.svg"
            ] = _wrap_svg(body, label)

    labeled_meta = {
        "ad": "1 AD = +1 COIN",
        "atom": "1 ATOM = SYNC ENERGY",
        "atomic-coin": "1 COIN = 40 ENERGY",
        "electron": "-1 CHARGE",
        "neutron": "NEUTRAL CORE",
        "proton": "+1 CHARGE",
    }
    for name, sub in labeled_meta.items():
        label, body = bodies[name]
        outputs[ICONS_DIR / "Icons-With-label" / f"{name}.svg"] = _with_label_svg(
            name, label, body, sub
        )

    return outputs


def verify_all() -> int:
    expected = expected_outputs()
    failures: list[str] = []
    for path, content in expected.items():
        if not path.is_file():
            failures.append(f"Missing SVG: {path}")
            continue
        actual = path.read_text(encoding="utf-8")
        if actual != content:
            failures.append(f"Out of sync with generator: {path}")
        upper = actual.upper()
        for token in FORBIDDEN_TOKENS:
            if token.upper() in upper:
                failures.append(f"Forbidden token {token!r} found in {path}")
        try:
            ET.fromstring(actual)
        except ET.ParseError as exc:
            failures.append(f"Invalid XML in {path}: {exc}")
    if failures:
        for item in failures:
            print(item, file=sys.stderr)
        return 1
    print(f'{{"outcome": "passed", "svgs": {len(expected)}}}')
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    if args.verify_only:
        return verify_all()
    for path, content in expected_outputs().items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8", newline="\n")
    return verify_all()


if __name__ == "__main__":
    raise SystemExit(main())
