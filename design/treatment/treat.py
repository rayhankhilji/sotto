"""Sotto image treatments: turn any base image into the brand's graphic language.

The base image only needs the right subject, light and colour. The treatment is what makes the series ours and
consistent, so prompts can stay short. Three treatments, each deterministic:

  dither   ordered (Bayer 8x8) dither on a coarse pixel grid, mapped to a fixed palette: the "pixel painting" look
  dots     a dot-matrix of circles: filled where the image is dark (or light), hollow rings elsewhere
  ascii    the image redrawn in monospace characters by brightness, tinted by the image's own colour

Usage:
  python3 -I design/treatment/treat.py dither in.png out.png [--cell 6] [--palette brand|image] [--colors 8]
  python3 -I design/treatment/treat.py dots   in.png out.png [--cell 18] [--ink 1767E6] [--paper FFFFFF] [--invert]
  python3 -I design/treatment/treat.py ascii  in.png out.png [--cell 14] [--paper 0F0F0F]
"""

from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

BAYER8 = (
    np.array(
        [
            [0, 32, 8, 40, 2, 34, 10, 42],
            [48, 16, 56, 24, 50, 18, 58, 26],
            [12, 44, 4, 36, 14, 46, 6, 38],
            [60, 28, 52, 20, 62, 30, 54, 22],
            [3, 35, 11, 43, 1, 33, 9, 41],
            [51, 19, 59, 27, 49, 17, 57, 25],
            [15, 47, 7, 39, 13, 45, 5, 37],
            [63, 31, 55, 23, 61, 29, 53, 21],
        ],
        dtype=np.float32,
    )
    + 0.5
) / 64.0

# The Air palette (design/IMAGES.md §2) plus ink and a deep cerulean so dithers keep their shadows.
BRAND = ["0B1A2B", "1767E6", "2F8CF0", "9AD6FF", "C8C2F4", "F5B9CB", "FFD8C2", "FFF1DA", "F7FAFF"]

MONO = "/usr/share/fonts/truetype/jetbrains-mono/JetBrainsMono-Medium.ttf"


def hex_rgb(h: str) -> tuple[int, int, int]:
    h = h.lstrip("#")
    return tuple(int(h[i : i + 2], 16) for i in (0, 2, 4))  # type: ignore[return-value]


def load(path: str) -> Image.Image:
    return Image.open(path).convert("RGB")


def image_palette(img: Image.Image, n: int) -> np.ndarray:
    q = img.resize((256, int(256 * img.height / img.width))).quantize(colors=n, method=Image.Quantize.MEDIANCUT)
    pal = np.array(q.getpalette()[: n * 3], dtype=np.float32).reshape(n, 3)
    return pal


def dither(img: Image.Image, cell: int, palette: str, colors: int) -> Image.Image:
    w, h = img.width // cell, img.height // cell
    small = np.asarray(img.resize((w, h), Image.Resampling.BOX), dtype=np.float32)
    pal = (
        np.array([hex_rgb(c) for c in BRAND], dtype=np.float32) if palette == "brand" else image_palette(img, colors)
    )
    # Spread: about the distance between neighbouring palette colours, so the pattern blends two of them.
    spread = 48.0
    yy, xx = np.mgrid[0:h, 0:w]
    t = (BAYER8[yy % 8, xx % 8] - 0.5)[..., None] * spread
    px = small + t
    d = ((px[:, :, None, :] - pal[None, None, :, :]) ** 2).sum(-1)
    out = pal[d.argmin(-1)].astype(np.uint8)
    return Image.fromarray(out).resize((w * cell, h * cell), Image.Resampling.NEAREST)


def stretch(lum: np.ndarray, lo: float = 2, hi: float = 98) -> np.ndarray:
    """Auto-contrast: map the 2nd..98th percentile to 0..1, so high-key and low-key images both use the full range."""
    a, b = np.percentile(lum, lo), np.percentile(lum, hi)
    return np.clip((lum - a) / max(b - a, 1e-3), 0.0, 1.0)


def dots(img: Image.Image, cell: int, ink: str, paper: str, invert: bool, ss: int = 3) -> Image.Image:
    w, h = img.width // cell, img.height // cell
    lum = stretch(np.asarray(img.convert("L").resize((w, h), Image.Resampling.BOX), dtype=np.float32) / 255.0)
    if invert:
        lum = 1.0 - lum
    S = cell * ss
    canvas = Image.new("RGB", (w * S, h * S), hex_rgb(paper))
    d = ImageDraw.Draw(canvas)
    inkc = hex_rgb(ink)
    # Quantise darkness into 4 steps: ring, small dot, medium dot, full dot. Steps read as designed, not noisy.
    r_full = S * 0.34
    ring_w = max(1, round(S * 0.045))
    for j in range(h):
        for i in range(w):
            dark = 1.0 - lum[j, i]
            cx, cy = i * S + S / 2, j * S + S / 2
            step = 0 if dark < 0.35 else 1 if dark < 0.55 else 2 if dark < 0.72 else 3
            if step == 0:
                d.ellipse([cx - r_full, cy - r_full, cx + r_full, cy + r_full], outline=inkc, width=ring_w)
            else:
                r = r_full * (0.55, 0.8, 1.0)[step - 1]
                d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=inkc)
    return canvas.resize((w * cell, h * cell), Image.Resampling.LANCZOS)


def ascii_art(img: Image.Image, cell: int, paper: str, ss: int = 2) -> Image.Image:
    chars = " .·:-=+*%#@"
    cw, ch = cell * 0.6, cell
    w, h = int(img.width / cw), int(img.height / ch)
    small = img.resize((w, h), Image.Resampling.BOX)
    lum = stretch(np.asarray(small.convert("L"), dtype=np.float32) / 255.0) ** 1.4
    col = np.asarray(small, dtype=np.float32)
    # Lift saturation so tinted glyphs read as colour, not grey, on dark paper.
    g = col.mean(-1, keepdims=True)
    col = np.clip(g + (col - g) * 1.8, 0, 255)
    dark_paper = sum(hex_rgb(paper)) < 384
    font = ImageFont.truetype(MONO, int(cell * ss))
    canvas = Image.new("RGB", (int(w * cw * ss), int(h * ch * ss)), hex_rgb(paper))
    d = ImageDraw.Draw(canvas)
    for j in range(h):
        for i in range(w):
            v = lum[j, i] if dark_paper else 1.0 - lum[j, i]
            c = chars[min(len(chars) - 1, int(v * len(chars)))]
            if c == " ":
                continue
            k = (0.55 + 0.75 * v) if dark_paper else 0.75
            rgb = tuple(int(x) for x in np.clip(col[j, i] * k, 0, 255))
            d.text((i * cw * ss, j * ch * ss), c, font=font, fill=rgb)
    return canvas.resize((int(w * cw), int(h * ch)), Image.Resampling.LANCZOS)


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=["dither", "dots", "ascii"])
    p.add_argument("src")
    p.add_argument("dst")
    p.add_argument("--cell", type=int)
    p.add_argument("--palette", default="brand", choices=["brand", "image"])
    p.add_argument("--colors", type=int, default=8)
    p.add_argument("--ink", default="1767E6")
    p.add_argument("--paper", default=None)
    p.add_argument("--invert", action="store_true")
    a = p.parse_args()
    img = load(a.src)
    if a.mode == "dither":
        out = dither(img, a.cell or 6, a.palette, a.colors)
    elif a.mode == "dots":
        out = dots(img, a.cell or 18, a.ink, a.paper or "FFFFFF", a.invert)
    else:
        out = ascii_art(img, a.cell or 14, a.paper or "0F0F0F")
    Path(a.dst).parent.mkdir(parents=True, exist_ok=True)
    out.save(a.dst)


if __name__ == "__main__":
    main()
