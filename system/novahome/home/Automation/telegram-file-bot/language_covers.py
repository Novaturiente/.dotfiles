"""Render a poster + backdrop for a Jellyfin language collection.

The collections are named in English ("Malayalam", "Tamil"), which on a TV grid
of blank tiles is hard to tell apart at a glance. Each cover carries the
language's name in its OWN script, large, on a colour unique to that language,
so the tile is identifiable from across the room without reading anything.

Rendered offline from the Noto fonts already installed on this host — no API,
no downloads, byte-identical every run.

    python3 language_covers.py                 # write every cover into covers/
    python3 language_covers.py Malayalam Tamil # just these
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
COVERS = HERE / "covers"
FONTS = Path("/usr/share/fonts")

POSTER = (1000, 1500)
BACKDROP = (1920, 1080)

# language -> (native name, font file, accent colour)
LANGUAGES = {
    "Malayalam": ("മലയാളം", "noto/NotoSansMalayalam-Bold.ttf", (14, 122, 90)),
    "Tamil":     ("தமிழ்",  "noto/NotoSansTamil-Bold.ttf",     (166, 38, 42)),
    "Hindi":     ("हिन्दी",   "noto/NotoSansDevanagari-Bold.ttf", (206, 110, 24)),
    "Japanese":  ("日本語",  "noto-cjk/NotoSansCJK-Bold.ttc",   (176, 32, 58)),
    "English":   ("English", "noto/NotoSans-Bold.ttf",          (34, 74, 138)),
    "Telugu":    ("తెలుగు",  "noto/NotoSansTelugu-Bold.ttf",    (108, 62, 152)),
    "Kannada":   ("ಕನ್ನಡ",   "noto/NotoSansKannada-Bold.ttf",   (176, 96, 26)),
    "Bengali":   ("বাংলা",   "noto/NotoSansBengali-Bold.ttf",   (24, 108, 116)),
    "Marathi":   ("मराठी",   "noto/NotoSansDevanagari-Bold.ttf", (150, 58, 96)),
    "Korean":    ("한국어",  "noto-cjk/NotoSansCJK-Bold.ttc",   (40, 84, 116)),
    "French":    ("Français", "noto/NotoSans-Bold.ttf",         (46, 62, 140)),
    "Spanish":   ("Español", "noto/NotoSans-Bold.ttf",          (170, 78, 24)),
    "German":    ("Deutsch", "noto/NotoSans-Bold.ttf",          (72, 72, 84)),
    # Not a language: OMDB reports "None" for a film with no spoken dialogue,
    # which is how The Red Turtle and Away ended up grouped together.
    "None":      ("No Dialogue", "noto/NotoSans-Bold.ttf",     (78, 88, 96)),
}

LATIN = "noto/NotoSans-Bold.ttf"


def _fallback(name: str) -> tuple[str, str, tuple[int, int, int]]:
    """An unlisted language still gets a stable, distinct colour."""
    h = sum(ord(c) * (i + 7) for i, c in enumerate(name))
    return name, LATIN, ((h * 37) % 150 + 40, (h * 61) % 150 + 40, (h * 89) % 150 + 40)


def _shade(rgb, factor: float):
    return tuple(max(0, min(255, int(c * factor))) for c in rgb)


def _gradient(size, top, bottom) -> Image.Image:
    """A one-pixel-wide column stretched to size — cheaper than per-pixel work."""
    w, h = size
    strip = Image.new("RGB", (1, h))
    px = strip.load()
    for y in range(h):
        t = y / max(1, h - 1)
        px[0, y] = tuple(int(a + (b - a) * t) for a, b in zip(top, bottom))
    return strip.resize(size, Image.BILINEAR)


def _fit(text: str, font_path: Path, target_w: int, start: int) -> ImageFont.FreeTypeFont:
    """Largest size whose rendered width still fits target_w."""
    size = start
    while size > 24:
        font = ImageFont.truetype(str(font_path), size)
        if ImageDraw.Draw(Image.new("RGB", (1, 1))).textbbox((0, 0), text, font=font)[2] <= target_w:
            return font
        size -= 4
    return ImageFont.truetype(str(font_path), 24)


def _draw(size, native: str, label: str, font_path: Path, accent, poster: bool) -> Image.Image:
    w, h = size
    img = _gradient(size, _shade(accent, 1.25), _shade(accent, 0.45))
    d = ImageDraw.Draw(img, "RGBA")

    inset = int(w * 0.045)
    d.rounded_rectangle([inset, inset, w - inset, h - inset], radius=inset,
                        outline=(255, 255, 255, 60), width=max(2, w // 340))

    big = _fit(native, font_path, int(w * (0.74 if poster else 0.52)),
               int(h * (0.30 if poster else 0.40)))
    bbox = d.textbbox((0, 0), native, font=big)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    cy = int(h * (0.46 if poster else 0.46))
    x, y = (w - tw) // 2 - bbox[0], cy - th // 2 - bbox[1]
    d.text((x + max(2, w // 260), y + max(2, w // 260)), native, font=big, fill=(0, 0, 0, 90))
    d.text((x, y), native, font=big, fill=(255, 255, 255, 245))

    if label.lower() != native.lower():
        small = ImageFont.truetype(str(FONTS / LATIN), int(h * (0.045 if poster else 0.055)))
        spaced = " ".join(label.upper())
        sb = d.textbbox((0, 0), spaced, font=small)
        d.text(((w - (sb[2] - sb[0])) // 2 - sb[0], int(h * (0.68 if poster else 0.70))),
               spaced, font=small, fill=(255, 255, 255, 190))

    return img


def render(name: str, out_dir: Path = COVERS) -> tuple[Path, Path]:
    native, font_rel, accent = LANGUAGES.get(name) or _fallback(name)
    font_path = FONTS / font_rel
    if not font_path.exists():                      # font uninstalled -> Latin name
        native, font_path = name, FONTS / LATIN
    out_dir.mkdir(parents=True, exist_ok=True)
    poster = out_dir / f"{name}.jpg"
    backdrop = out_dir / f"{name}-backdrop.jpg"
    _draw(POSTER, native, name, font_path, accent, True).save(poster, quality=92)
    _draw(BACKDROP, native, name, font_path, accent, False).save(backdrop, quality=92)
    return poster, backdrop


if __name__ == "__main__":
    for lang in sys.argv[1:] or sorted(LANGUAGES):
        p, b = render(lang)
        print(f"{lang:<12} {p.name}  {b.name}")
