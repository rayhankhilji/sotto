"""Builds every logo file from geometry.py and wordmark.py (DIRECTION-v4 §7). All filled outlines.

    design/logo/mark-{accent,on-dark,on-light,mono-black,mono-white}.svg   the mark on its 24 grid
    design/logo/wordmark-{on-dark,on-light,mono-black,mono-white}.svg      the wordmark
    design/logo/lockup-{accent,on-dark,on-light,mono-black,mono-white}.svg the mark and the wordmark
    design/icon/icon.svg, icon-small.svg                                   the app icon (regular, 16/32 px cut)
    design/icon/layers/*.svg, design/icon/Sotto.icon/                      Icon Composer layers and document
    design/icon/menubar/SottoTemplate.svg                                  the menu bar template (small cut)
    design/logo/source/marks.json                                          all six directions, for the sheet

    python3 -I design/logo/source/make.py     then  node design/icon/make-icon.cjs       (PNGs)
                                              then  node design/logo/sheet.cjs           (the direction sheet)
                                              then  python3 -I apps/mac/scripts/make-logo.py  (Swift)
                                              then  npx biome format --write design/logo/source/marks.json

The mark is the ghost: Breath's comma with two eye counters (geometry.ghost). Breath stays in marks.json so the sheet
can set the two side by side.

Lockup rule (v4.1, balanced): the mark's ink top sits on the t's top, its tail ends 0.25 x-height under the
baseline, and the ink gap to the s is 0.3 x-height. Under ~24 pt tall the lockup uses the small cut (markDSmall).
"""
import json
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import geometry as g  # noqa: E402
import wordmark  # noqa: E402

DESIGN = here.parent.parent
CHOSEN = "ghost"
TITLES = {
    "fermata": "Fermata",
    "bubble": "Aside",
    "monogram": "Monogram",
    "breath": "Breath",
    "ghost": "Ghost",
    "aside": "Sotto voce",
    "prompt": "Prompt",
}
IDEAS = {
    "fermata": "The musical hold over a point: hold the key, and it waits.",
    "bubble": "A speech bubble with a text caret cut through it: speech becomes text.",
    "monogram": "An s from two rings that share one stroke for a spine.",
    "breath": "A comma, music's breath mark: the pause where Sotto turns a ramble into sentences.",
    "ghost": "Breath's comma with two eyes cut through: a friendly ghost, its tail the trailing wisp. It writes prompts for you.",
    "aside": "A bracket turned toward a point: a voice turned aside, under the breath.",
    "prompt": "A chevron and a cursor: the prompt character a coding agent reads.",
}
TOKENS = json.loads((DESIGN / "tokens.json").read_text())
ACCENT = TOKENS["palette"]["accent"]["$value"]
WHITE, BLACK = "#FFFFFF", "#000000"
DARK_BG = TOKENS["color"]["dark"]["bgBase"]["$value"]
DARK_INK = TOKENS["color"]["dark"]["textPrimary"]["$value"]
LIGHT_BG = TOKENS["color"]["light"]["bgBase"]["$value"]
LIGHT_INK = TOKENS["color"]["light"]["textPrimary"]["$value"]
F = g.f
TITLE = "<title>Sotto</title>"


def svg(view, body, title=TITLE):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}" role="img" aria-label="Sotto">'
            f"{title}{body}</svg>\n")


def paths(m, ink, point=None):
    return "".join(f'<path d="{g.svg_d(p)}" fill="{point if (role == "point" and point) else ink}"/>'
                   for role, p in m["paths"])


def union_of(m):
    return g.union(*[p for _, p in m["paths"]])


# ---------- build ----------
directions = {}
for name, fn in g.DIRECTIONS.items():
    reg, sm = fn(False), fn(True)
    directions[name] = {
        "title": TITLES[name],
        "idea": IDEAS[name],
        "regular": [[role, g.svg_d(p)] for role, p in reg["paths"]],
        "small": [[role, g.svg_d(p)] for role, p in sm["paths"]],
        "guides": [[round(v, 3) for v in c] for c in reg["guides"]],
        "nodes": sum(g.nodes(p) for _, p in reg["paths"]),
        "box": [round(v, 3) for v in union_of(reg).bounds],
    }

W = wordmark.outline()
MARK = g.DIRECTIONS[CHOSEN](False)
SMALL = g.DIRECTIONS[CHOSEN](True)
mark_path = union_of(MARK)
small_path = union_of(SMALL)
mx0, my0, mx1, my1 = mark_path.bounds

# Lockup, in font units. Balanced as an icon beside a word (v4.1): the mark's ink top sits on the t's top, its
# tail ends DROP x-heights under the baseline, and its ink is GAP x-heights from the s. The small cut gets the same
# transform (lockupMarkSmall: same disc, shorter tail), for lockups under ~24 pt tall such as the sidebar.
DROP, GAP = 0.25, 0.30
wx0, wy0, wx1, wy1 = W["bounds"]  # y down, baseline at 0; wy0 is the t's top
xh = W["xHeight"]
gap = GAP * xh
mark_right = wx0 - gap


_x0, _y0, _x1, _y1 = mark_path.bounds
_k = (-wy0 + DROP * xh) / (_y1 - _y0)


def place_in_lockup(p):
    """The regular mark's lockup transform. Every cut shares the disc on the 24 grid, so the small cut lands on the
    same disc and only its shorter tail differs."""
    return g.moved(g.moved(p, s=_k), mark_right - _x1 * _k, wy0 - _y0 * _k)


lm, lms = place_in_lockup(mark_path), place_in_lockup(small_path)
left = lm.bounds[0]
top = min(wy0, lm.bounds[1])
bottom = max(wy1, lm.bounds[3])
U = 10 / xh  # lockup units: the wordmark's x-height is 10
LW, LH = (wx1 - left) * U, (bottom - top) * U
lock_mark = g.moved(g.moved(lm, -left, -top), s=U)
lock_mark_small = g.moved(g.moved(lms, -left, -top), s=U)
lock_word = g.moved(g.moved(W["path"], -left, -top), s=U)
lock = {
    "width": round(LW, 3),
    "height": round(LH, 3),
    "xHeight": 10,
    "baseline": round(-top * U, 3),
    "markD": g.svg_d(lock_mark),
    "markDSmall": g.svg_d(lock_mark_small),
    "wordD": g.svg_d(lock_word),
}


def lockup_body(ink, mark_ink):
    return f'<path d="{lock["markD"]}" fill="{mark_ink}"/><path d="{lock["wordD"]}" fill="{ink}"/>'


def write(rel, text):
    p = DESIGN / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)


md = g.svg_d(mark_path)
VARIANTS = {
    "accent": (ACCENT, None, LIGHT_INK),
    "on-dark": (DARK_INK, DARK_BG, DARK_INK),
    "on-light": (LIGHT_INK, LIGHT_BG, LIGHT_INK),
    "mono-black": (BLACK, None, BLACK),
    "mono-white": (WHITE, None, WHITE),
}
for v, (ink, bg, word_ink) in VARIANTS.items():
    rect = f'<rect width="24" height="24" fill="{bg}"/>' if bg else ""
    write(f"logo/mark-{v}.svg", svg("0 0 24 24", f'{rect}<path d="{md}" fill="{ink}"/>'))
    lrect = f'<rect width="{F(LW)}" height="{F(LH)}" fill="{bg}"/>' if bg else ""
    mark_ink = ACCENT if v == "accent" else ink
    write(f"logo/lockup-{v}.svg", svg(f"0 0 {F(LW)} {F(LH)}", lrect + lockup_body(word_ink, mark_ink)))
    if v != "accent":
        ww, wh = (wx1 - wx0) * U, (wy1 - wy0) * U
        wrect = f'<rect width="{F(ww)}" height="{F(wh)}" fill="{bg}"/>' if bg else ""
        word_only = g.svg_d(g.moved(g.moved(W["path"], -wx0, -wy0), s=U))
        write(f"logo/wordmark-{v}.svg", svg(f"0 0 {F(ww)} {F(wh)}", f'{wrect}<path d="{word_only}" fill="{ink}"/>'))

# ---------- app icon ----------
# macOS grid: 1024 canvas, 824 body (superellipse n = 5). The mark's ink box is centred on the body, its height
# 50% of the body (the 448 glyph area of Apple's template, less the tail's descent), nudged up 1.5% because the
# disc carries the weight at the top and a centred comma reads low.
import math  # noqa: E402


def squircle(cx, cy, size, n=5, steps=256):
    a = size / 2
    pts = []
    for i in range(steps):
        t = i / steps * 2 * math.pi
        c, s = math.cos(t), math.sin(t)
        pts.append((cx + a * math.copysign(abs(c) ** (2 / n), c), cy + a * math.copysign(abs(s) ** (2 / n), s)))
    return "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in pts) + "Z"


BODY = squircle(512, 512, 824)


def place(path, h_frac, lift=0.015):
    x0, y0, x1, y1 = path.bounds
    s = 824 * h_frac / (y1 - y0)
    tx = 512 - (x0 + x1) / 2 * s
    ty = 512 - (y0 + y1) / 2 * s - 824 * lift
    return f"translate({F(tx)} {F(ty)}) scale({F(s)})", s


ICON_T, _ = place(mark_path, 0.5)
ICON_T_SMALL, _ = place(small_path, 0.62)
RIM = '<path d="{b}" fill="none" stroke="#FFFFFF" stroke-opacity=".14" stroke-width="4"/>'


def icon(t, p):
    return svg("0 0 1024 1024", (
        f'<path d="{BODY}" fill="{ACCENT}"/>' + RIM.format(b=BODY) +
        f'<g transform="{t}"><path d="{g.svg_d(p)}" fill="{WHITE}"/></g>'), "<title>Sotto app icon</title>")


write("icon/icon.svg", icon(ICON_T, mark_path))
write("icon/icon-small.svg", icon(ICON_T_SMALL, small_path))
layers = DESIGN / "icon/layers"
layers.mkdir(parents=True, exist_ok=True)
for f in layers.iterdir():
    f.unlink()
mark_layer = svg("0 0 1024 1024", f'<g transform="{ICON_T}"><path d="{md}" fill="{WHITE}"/></g>',
                 "<title>Mark layer</title>")
write("icon/layers/0-background.svg", svg("0 0 1024 1024", f'<rect width="1024" height="1024" fill="{ACCENT}"/>',
                                          "<title>Background layer</title>"))
write("icon/layers/1-mark.svg", mark_layer)
assets = DESIGN / "icon/Sotto.icon/Assets"
assets.mkdir(parents=True, exist_ok=True)
for f in assets.iterdir():
    f.unlink()
write("icon/Sotto.icon/Assets/mark.svg", mark_layer)
r, gg, b = (int(ACCENT[i:i + 2], 16) / 255 for i in (1, 3, 5))
icon_json = {
    "fill": {"solid": f"srgb:{r:.5f},{gg:.5f},{b:.5f},1.00000"},
    "groups": [{
        "layers": [{"image-name": "mark.svg", "name": "mark", "glass": True}],
        "shadow": {"kind": "neutral", "opacity": 0.5},
        "translucency": {"enabled": True, "value": 0.4},
    }],
    "supported-platforms": {"squares": ["macOS"]},
}
text = json.dumps(icon_json, indent=2)
import re  # noqa: E402

text = re.sub(r'\[\s+("[^"]*")\s+\]', r"[\1]", text)
write("icon/Sotto.icon/icon.json", text + "\n")

# Menu bar template: the small cut, one ink, cropped to its ink box plus half a unit.
sx0, sy0, sx1, sy1 = small_path.bounds
pad = g.TEMPLATE_PAD
SB = [sx0 - pad, sy0 - pad, sx1 - sx0 + 2 * pad, sy1 - sy0 + 2 * pad]
write("icon/menubar/SottoTemplate.svg", svg(" ".join(F(v) for v in SB),
                                           f'<path d="{g.svg_d(small_path)}" fill="#000000"/>'))

# ---------- marks.json: for the sheet, the mockups and make-logo.py ----------
out = {
    "chosen": CHOSEN,
    "accent": ACCENT,
    "directions": directions,
    "mark": {"d": md, "small": g.svg_d(small_path), "box": [round(v, 3) for v in mark_path.bounds],
             "smallBox": [round(v, 3) for v in SB], "nodes": g.nodes(mark_path)},
    "wordmark": {"d": W["d"], "bounds": W["bounds"], "xHeight": W["xHeight"], "nodes": W["nodes"],
                 "font": "Host Grotesk SemiBold"},
    "lockup": lock,
    # the plain comma, for the sheet's side-by-side (same box, so the same lockup transform)
    "compare": {"name": "breath", "d": g.svg_d(union_of(g.breath(False))), "small": g.svg_d(union_of(g.breath(True))),
                "lockupMarkD": g.svg_d(g.moved(g.moved(place_in_lockup(union_of(g.breath(False))), -left, -top),
                                               s=U))},
    "eyes": {"regular": [[round(v, 3) for v in e] for e in g.eyes(False)],
             "small": [[round(v, 3) for v in e] for e in g.eyes(True)], "ratios": g.EYES},
    "icon": {"transform": ICON_T, "transformSmall": ICON_T_SMALL, "body": BODY},
}
write("logo/source/marks.json", json.dumps(out, indent=2) + "\n")
print(f"chosen {CHOSEN}: {g.nodes(mark_path)} nodes; wordmark {W['nodes']} nodes; lockup {F(LW)} x {F(LH)}")
