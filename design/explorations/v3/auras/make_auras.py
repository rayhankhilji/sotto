"""Sotto's aura images (DIRECTION-v3 §11): eight original landscapes, drawn procedurally (no photos, no stock),
saved as tiny JPEGs (64 x 40, under 3 KB). They are meant to be blurred hard and scrimmed at draw time
(tokens: aura.blur, aura.saturation, aura.scrim), so only colour and the big shapes matter: a sky, a horizon,
a ground, one light. `python3 -I design/auras/make_auras.py` rewrites them; the output is deterministic.
"""

import io
import math
import os

import numpy as np
from PIL import Image

W, H = 320, 200  # drawn at 5x, then reduced to 64 x 40
OUT_W, OUT_H = 64, 40
MAX_BYTES = 3072
HERE = os.path.dirname(os.path.abspath(__file__))

yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
u, v = xx / (W - 1), yy / (H - 1)  # 0..1, v down


def rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i : i + 2], 16) / 255 for i in (0, 2, 4)], np.float32)


def vgrad(stops):
    """Vertical gradient through (v, colour) stops."""
    out = np.zeros((H, W, 3), np.float32)
    for (v0, c0), (v1, c1) in zip(stops, stops[1:]):
        t = np.clip((v - v0) / max(v1 - v0, 1e-6), 0, 1)[..., None]
        m = ((v >= v0) & (v <= v1))[..., None]
        out = np.where(m, rgb(c0) * (1 - t) + rgb(c1) * t, out)
    return out


def blob(img, cx, cy, rx, ry, colour, strength=1.0):
    d = ((u - cx) / rx) ** 2 + ((v - cy) / ry) ** 2
    a = (np.exp(-d * 2.2) * strength)[..., None]
    return img * (1 - a) + rgb(colour) * a


def below(img, horizon, colour, soft=0.01, shade=None):
    """Fill below a horizon curve (an array over u) with a colour, optionally darkening toward the bottom."""
    a = np.clip((v - horizon[None, :]) / soft, 0, 1)[..., None]
    fill = np.broadcast_to(rgb(colour), img.shape).copy()
    if shade is not None:
        fill = fill * (1 - shade * np.clip((v - horizon[None, :]) / (1 - horizon[None, :] + 1e-6), 0, 1))[..., None]
    return img * (1 - a) + fill * a


def ridge(base, amp, freqs, phase):
    x = u[0]
    return base + sum(a * np.sin(2 * math.pi * f * x + p) for a, f, p in zip(amp, freqs, phase))


def dusk_desert():
    img = vgrad([(0, "#2a1449"), (0.32, "#8c2f5c"), (0.5, "#f0753a"), (0.58, "#ffc46b"), (1, "#ffc46b")])
    img = blob(img, 0.68, 0.55, 0.16, 0.12, "#fff0b8", 0.9)
    img = below(img, ridge(0.62, [0.03, 0.015], [0.9, 2.3], [0.4, 1.1]), "#b4492a", 0.02, shade=0.35)
    img = below(img, ridge(0.78, [0.05, 0.02], [0.6, 1.7], [2.0, 0.3]), "#7a2a24", 0.03, shade=0.5)
    return img


def sea_at_night():
    img = vgrad([(0, "#040b24"), (0.45, "#12305e"), (0.56, "#2a5a8c"), (1, "#2a5a8c")])
    img = blob(img, 0.3, 0.3, 0.07, 0.11, "#e6f0ff", 1.0)
    img = blob(img, 0.3, 0.32, 0.25, 0.3, "#3a6fb0", 0.45)
    img = below(img, np.full(W, 0.58, np.float32), "#062a3c", 0.006, shade=0.6)
    streak = np.exp(-(((u - 0.3) / 0.035) ** 2)) * np.clip((v - 0.58) * 6, 0, 1) * (0.6 + 0.4 * np.sin(v * 90) ** 2)
    img = img + (rgb("#bcd8ff") - img) * (0.55 * streak)[..., None]
    return img


def alpine_meadow():
    img = vgrad([(0, "#1f6fd1"), (0.5, "#8fc8f4"), (1, "#8fc8f4")])
    img = below(img, ridge(0.42, [0.1, 0.05, 0.02], [1.3, 3.1, 7.0], [0.2, 1.4, 0.7]), "#e9eef6", 0.01)
    img = below(img, ridge(0.5, [0.06, 0.03], [1.9, 4.2], [2.2, 0.5]), "#56708f", 0.01)
    img = below(img, ridge(0.62, [0.03, 0.012], [0.8, 2.6], [1.0, 2.0]), "#3fa84a", 0.02, shade=0.4)
    img = blob(img, 0.25, 0.85, 0.2, 0.08, "#f4d23c", 0.55)
    img = blob(img, 0.75, 0.92, 0.15, 0.06, "#f7f0a0", 0.4)
    return img


def neon_city_haze():
    img = vgrad([(0, "#12052e"), (0.45, "#5a1a7a"), (0.7, "#ff3d9a"), (1, "#ff3d9a")])
    img = blob(img, 0.78, 0.62, 0.3, 0.25, "#24d4ff", 0.65)
    img = blob(img, 0.2, 0.7, 0.25, 0.2, "#ff6a3d", 0.45)
    x = u[0]
    rng = np.random.default_rng(7)
    edges = np.cumsum(rng.uniform(0.04, 0.09, 30))
    heights = rng.uniform(0.45, 0.72, 30)
    sky = np.ones(W, np.float32) * 0.8
    for i, e in enumerate(edges):
        sky = np.where((x >= (edges[i - 1] if i else 0)) & (x < e), heights[i], sky)
    img = below(img, sky, "#0d0620", 0.004, shade=-0.2)
    return img


def forest_fog():
    img = vgrad([(0, "#0b2a22"), (0.35, "#3f7a62"), (0.55, "#d9e8d2"), (1, "#d9e8d2")])
    img = blob(img, 0.62, 0.42, 0.35, 0.18, "#f3f7e6", 0.75)
    rng = np.random.default_rng(3)
    x = u[0]
    for base, colour, n in [(0.52, "#4e7c66", 22), (0.64, "#24503f", 16), (0.78, "#0a2219", 11)]:
        tops = np.full(W, 1.0, np.float32)
        for cx, h, w in zip(rng.uniform(0, 1, n), rng.uniform(0.06, 0.2, n), rng.uniform(0.025, 0.05, n)):
            tops = np.minimum(tops, base - h + np.abs(x - cx) / w * h * 0.6)
        tops = np.minimum(tops, base + 0.04)
        img = below(img, tops, colour, 0.012)
        img = img + (rgb("#e4efe0") - img) * (0.3 * np.exp(-(((v - base - 0.06) / 0.07) ** 2)))[..., None]
    return img


def salt_flats():
    sky = vgrad([(0, "#6f9be0"), (0.5, "#f4c6d7"), (1, "#f4c6d7")])
    img = sky.copy()
    mirror = sky[::-1] * 0.92 + 0.08
    a = np.clip((v - 0.52) / 0.01, 0, 1)[..., None]
    img = img * (1 - a) + mirror * a
    img = blob(img, 0.5, 0.52, 0.6, 0.04, "#fff6f0", 0.85)
    img = blob(img, 0.82, 0.18, 0.12, 0.14, "#fffbe8", 0.5)
    return img


def aurora():
    img = vgrad([(0, "#030812"), (0.6, "#0a1f30"), (1, "#0a1f30")])
    for cx, col, s, w in [(0.3, "#2affb0", 0.85, 0.09), (0.55, "#1ad6c8", 0.7, 0.07), (0.75, "#9b5cff", 0.55, 0.08)]:
        cur = cx + 0.08 * np.sin(v * 7 + cx * 9)
        band = np.exp(-(((u - cur) / w) ** 2)) * np.clip(1 - v / 0.7, 0, 1) ** 0.7 * s
        img = img + (rgb(col) - img) * band[..., None]
    img = below(img, ridge(0.72, [0.04, 0.02], [1.1, 3.3], [0.5, 2.0]), "#02060a", 0.01)
    return img


def autumn():
    img = vgrad([(0, "#3a7bd5"), (0.35, "#f2b25c"), (1, "#f2b25c")])
    img = blob(img, 0.2, 0.35, 0.3, 0.25, "#ff8a1f", 0.8)
    img = blob(img, 0.65, 0.45, 0.35, 0.3, "#d8371f", 0.75)
    img = blob(img, 0.9, 0.3, 0.2, 0.2, "#ffcd3a", 0.7)
    img = below(img, ridge(0.78, [0.02, 0.01], [1.0, 3.0], [0.0, 1.0]), "#6b2a12", 0.03, shade=0.4)
    img = blob(img, 0.45, 0.82, 0.3, 0.05, "#ffb347", 0.4)
    return img


AURAS = {
    "dusk-desert": dusk_desert,
    "sea-at-night": sea_at_night,
    "alpine-meadow": alpine_meadow,
    "neon-city-haze": neon_city_haze,
    "forest-fog": forest_fog,
    "salt-flats": salt_flats,
    "aurora": aurora,
    "autumn": autumn,
}


def encode(img):
    im = Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8)).resize((OUT_W, OUT_H), Image.LANCZOS)
    for q in range(95, 40, -5):
        buf = io.BytesIO()
        im.save(buf, "JPEG", quality=q, optimize=True, progressive=False)
        if buf.tell() <= MAX_BYTES:
            return buf.getvalue(), q
    raise SystemExit("aura over budget")


if __name__ == "__main__":
    for name, draw in AURAS.items():
        data, q = encode(draw())
        with open(os.path.join(HERE, f"{name}.jpg"), "wb") as f:
            f.write(data)
        print(f"{name}.jpg {len(data)} B q{q}")
