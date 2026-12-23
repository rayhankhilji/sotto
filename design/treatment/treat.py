"""Sotto image treatments: turn any base image into the brand's graphic language.

The base image only needs the right subject, light and colour. The treatment is what makes the series ours and
consistent, so prompts can stay short. Three treatments, each deterministic:

  dither   ordered (Bayer 8x8) dither on a coarse pixel grid, mapped to the image's own palette: the "pixel painting"
           look. The palette is a k-means in OKLab seeded with the image's brightest and most saturated colours, so the
           sun and the blues survive (a 12-colour median cut washed them out to brown); TEXTURES.md has the numbers.
  dots     a dot-matrix of circles: filled where the image is dark (or light), hollow rings elsewhere
  ascii    the image redrawn in monospace characters by brightness, tinted by the image's own colour

Usage:
  python3 -I design/treatment/treat.py dither in.png out.png [--cell 4] [--palette image|brand] [--colors 24] [--spread 20]
  python3 -I design/treatment/treat.py palettes design/images design/treatment/palettes.json [--colors 24]
  python3 -I design/treatment/treat.py dots   in.png out.png [--cell 18] [--ink 1767E6] [--paper FFFFFF] [--invert]
  python3 -I design/treatment/treat.py ascii  in.png out.png [--cell 14] [--paper 0F0F0F]
"""

from __future__ import annotations

import argparse
import json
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


# ---------- palette: k-means in OKLab, seeded with the extremes ----------


def srgb_to_lin(c):
    c = c / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def lin_to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055) * 255


M1 = np.array(
    [
        [0.4122214708, 0.5363325363, 0.0514459929],
        [0.2119034982, 0.6806995451, 0.1073969566],
        [0.0883024619, 0.2817188376, 0.6299787005],
    ]
)
M2 = np.array(
    [
        [0.2104542553, 0.7936177850, -0.0040720468],
        [1.9779984951, -2.4285922050, 0.4505937099],
        [0.0259040371, 0.7827717662, -0.8086757660],
    ]
)


def to_oklab(rgb):
    lms = srgb_to_lin(rgb) @ M1.T
    return np.cbrt(lms) @ M2.T


def from_oklab(lab):
    lms = (lab @ np.linalg.inv(M2).T) ** 3
    return lin_to_srgb(lms @ np.linalg.inv(M1).T)


def image_palette(
    img: Image.Image, n: int = 24, seeds_bright: int = 3, seeds_sat: int = 5, iters: int = 24
) -> np.ndarray:
    """The image's own n colours, sorted dark to light. Seeds: the mean of the brightest 1%, 2% and 3% bands (the
    sun), the most chromatic 3% split into hue sextants (up to five: poppies, sky, sea), and the darkest pixel; the
    rest by k-means++. Lloyd iterations move the seeds only half way, so they keep their extremity."""
    small = img.convert("RGB").resize((160, max(1, int(160 * img.height / img.width))), Image.Resampling.BOX)
    px = np.asarray(small, dtype=np.float64).reshape(-1, 3)
    lab = to_oklab(px)
    L, C = lab[:, 0], np.hypot(lab[:, 1], lab[:, 2])
    seeds = []
    # brightest: mean of top 1% by L, then next bands
    order = np.argsort(-L)
    k = max(4, len(px) // 100)
    for b in range(seeds_bright):
        seeds.append(lab[order[b * k : (b + 1) * k]].mean(0))
    # most saturated, spread over hue: take top 3% chroma, split into hue sextants, seed each non-empty one
    top = np.argsort(-C)[: max(8, len(px) * 3 // 100)]
    hue = np.arctan2(lab[top, 2], lab[top, 1])
    bins = ((hue + np.pi) / (2 * np.pi) * 6).astype(int) % 6
    hb = sorted(set(bins), key=lambda b: -(bins == b).sum())[:seeds_sat]
    for b in hb:
        seeds.append(lab[top[bins == b]].mean(0))
    seeds.append(lab[np.argmin(L)])  # darkest
    cent = list(seeds)
    rng = np.random.default_rng(7)
    while len(cent) < n:  # k-means++ for the rest
        c = np.array(cent)
        d = ((lab[:, None] - c[None]) ** 2).sum(-1).min(1)
        cent.append(lab[rng.choice(len(lab), p=d / d.sum())])
    cent = np.array(cent)
    ns = len(seeds)
    for _ in range(iters):
        a = ((lab[:, None] - cent[None]) ** 2).sum(-1).argmin(1)
        for j in range(n):
            m = a == j
            if m.any():
                new = lab[m].mean(0)
                # seeds keep their extremity: move at most half way toward the mean
                cent[j] = new if j >= ns else 0.5 * cent[j] + 0.5 * new
    rgb = np.clip(np.round(from_oklab(cent)), 0, 255)
    return rgb[np.argsort(to_oklab(rgb)[:, 0])]


def dither(img: Image.Image, cell: int, palette: str, colors: int, spread: float = 20.0) -> Image.Image:
    w, h = img.width // cell, img.height // cell
    small = np.asarray(img.resize((w, h), Image.Resampling.BOX), dtype=np.float32)
    pal = (
        np.array([hex_rgb(c) for c in BRAND], dtype=np.float32)
        if palette == "brand"
        else image_palette(img, colors).astype(np.float32)
    )
    # Spread (0-255): about the distance between neighbouring palette colours, so the pattern blends two of them.
    # 24 colours sit closer than the old 12, so 20 (was 48): a light grain, not a screen.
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
    p.add_argument("mode", choices=["dither", "dots", "ascii", "palettes"])
    p.add_argument("src")
    p.add_argument("dst")
    p.add_argument("--cell", type=int)
    p.add_argument("--palette", default="image", choices=["image", "brand"])
    p.add_argument("--colors", type=int, default=24)
    p.add_argument("--spread", type=float, default=20.0)
    p.add_argument("--ink", default="1767E6")
    p.add_argument("--paper", default=None)
    p.add_argument("--invert", action="store_true")
    a = p.parse_args()
    if a.mode == "palettes":
        # Per image: its palette as hex, dark to light (the dither's `palette`), and the 2nd and 98th percentile of
        # its Rec. 601 luminance in 0-1 (the `low`/`high` that halftone and glyphs stretch by).
        pals = {}
        for f in sorted(Path(a.src).glob("*.jpg")):
            if f.stem == "contact-sheet":
                continue
            im = load(str(f))
            lum = np.asarray(im.convert("L"), dtype=np.float32) / 255.0
            pals[f.stem] = {
                "palette": ["".join(f"{int(v):02X}" for v in c) for c in image_palette(im, a.colors)],
                "low": round(float(np.percentile(lum, 2)), 3),
                "high": round(float(np.percentile(lum, 98)), 3),
            }
        Path(a.dst).write_text(json.dumps(pals, indent=2) + "\n")
        return
    img = load(a.src)
    if a.mode == "dither":
        out = dither(img, a.cell or 4, a.palette, a.colors, a.spread)
    elif a.mode == "dots":
        out = dots(img, a.cell or 18, a.ink, a.paper or "FFFFFF", a.invert)
    else:
        out = ascii_art(img, a.cell or 14, a.paper or "0F0F0F")
    Path(a.dst).parent.mkdir(parents=True, exist_ok=True)
    out.save(a.dst)


if __name__ == "__main__":
    main()
