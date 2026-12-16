"""Builds every logo file from geometry.py and wordmark.py (DIRECTION-v4 §7):

    design/logo/mark-{on-dark,on-light,mono-white,mono-black}.svg     the mark on its 24 grid
    design/logo/lockup-{on-dark,on-light,mono-white,mono-black}.svg   the mark and the wordmark
    design/icon/icon.svg, design/icon/layers/*.svg                    the app icon and its Icon Composer layers
    design/icon/menubar/SottoTemplate.svg                             the menu bar template
    design/logo/source/marks.json                                     the six directions, for the sheet

    python3 -I design/logo/source/make.py      then  node design/icon/make-icon.cjs  (PNGs, iconset, .icon)
                                               then  python3 -I apps/mac/scripts/make-logo.py  (Swift)

Lockup rule: the mark's ink spans exactly the wordmark's x-height (the arc's top on the x-height line, the point's
foot on the baseline), and the ink gap between them is three quarters of the x-height.
"""
import json
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import geometry  # noqa: E402
import wordmark  # noqa: E402

DESIGN = here.parent.parent
CHOSEN = "fermata"
TOKENS = json.loads((DESIGN / "tokens.json").read_text())
DARK = {k: v["$value"] for k, v in TOKENS["color"]["dark"].items() if not v["$value"].startswith("{")}
LIGHT = {k: v["$value"] for k, v in TOKENS["color"]["light"].items() if not v["$value"].startswith("{")}
F = geometry.f
MARK = geometry.DIRECTIONS[CHOSEN]
STROKE = geometry.STROKE


def ink_box(direction):
    """The mark's ink box on the 24 grid (stroke and dots included). Read from the construction points."""
    xs, ys = [], []
    import re
    for d in direction["strokes"]:
        nums = [float(n) for n in re.findall(r"-?\d+\.?\d*", d)]
        xs += nums[0::2]
        ys += nums[1::2]
    h = STROKE / 2
    x0, x1, y0, y1 = min(xs) - h, max(xs) + h, min(ys) - h, max(ys) + h
    for cx, cy, r in direction["dots"]:
        x0, x1, y0, y1 = min(x0, cx - r), max(x1, cx + r), min(y0, cy - r), max(y1, cy + r)
    return x0, y0, x1, y1


def mark_body(ink, stroke=STROKE):
    s = "".join(
        f'<path d="{d}" fill="none" stroke="{ink}" stroke-width="{F(stroke)}" stroke-linecap="round" stroke-linejoin="round"/>'
        for d in MARK["strokes"]
    )
    c = "".join(f'<circle cx="{F(x)}" cy="{F(y)}" r="{F(r)}" fill="{ink}"/>' for x, y, r in MARK["dots"])
    return s + c


def mark_svg(ink, bg=None):
    rect = f'<rect width="24" height="24" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" role="img" aria-label="Sotto"><title>Sotto</title>'
            f"{rect}{mark_body(ink)}</svg>\n")


def lockup():
    """Geometry of the lockup, in units where the x-height is 100."""
    w = wordmark.outline()
    X = 100.0
    x0, y0, x1, y1 = ink_box(MARK)
    k = X / (y1 - y0)  # mark units → lockup units: ink height = x-height
    ws = X / w["xHeight"]  # font units → lockup units
    asc = -w["bounds"][1] * ws  # the t's top above the baseline
    desc = w["bounds"][3] * ws  # overshoot below the baseline
    height = asc + desc
    baseline = asc
    mark_left = 0.0
    mark_tx = mark_left - x0 * k
    mark_ty = baseline - y1 * k  # the point's foot on the baseline
    gap = 0.75 * X
    word_left = (x1 - x0) * k + gap
    word_tx = word_left - w["bounds"][0] * ws
    width = word_left + (w["bounds"][2] - w["bounds"][0]) * ws
    return {
        "w": w, "k": k, "ws": ws, "width": width, "height": height, "baseline": baseline,
        "mark": (mark_tx, mark_ty), "word": (word_tx, baseline), "xHeight": X,
    }


def lockup_svg(ink_mark, ink_word, bg=None):
    L = lockup()
    mx, my = L["mark"]
    wx, wy = L["word"]
    rect = f'<rect width="{F(L["width"])}" height="{F(L["height"])}" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {F(L["width"])} {F(L["height"])}" role="img" aria-label="Sotto">'
            f"<title>Sotto</title>{rect}"
            f'<g transform="translate({F(mx)} {F(my)}) scale({F(L["k"])})">{mark_body(ink_mark)}</g>'
            f'<path d="{L["w"]["d"]}" fill="{ink_word}" transform="translate({F(wx)} {F(wy)}) scale({F(L["ws"])})"/></svg>\n')


# macOS 26 icon grid: 1024 canvas, 824 body (superellipse n = 5). The mark's 24 grid spans 448 (the system's
# glyph area), so its stroke is 33.6 at 1024: heavy enough for the Dock, never bold.
def squircle(cx, cy, size, n=5, steps=256):
    import math
    a = size / 2
    pts = []
    for i in range(steps):
        t = i / steps * 2 * math.pi
        c, s = math.cos(t), math.sin(t)
        pts.append(f"{cx + a * math.copysign(abs(c) ** (2 / n), c):.1f} {cy + a * math.copysign(abs(s) ** (2 / n), s):.1f}")
    return "M" + "L".join(pts) + "Z"


BODY = squircle(512, 512, 824)
GLYPH = 448
ICON_K = GLYPH / 24
ICON_O = 512 - 12 * ICON_K


def icon_svg():
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">'
            f'<path d="{BODY}" fill="{DARK["bgBase"]}"/>'
            f'<path d="{BODY}" fill="none" stroke="{DARK["lineRaised"]}" stroke-width="4"/>'
            f'<g transform="translate({F(ICON_O)} {F(ICON_O)}) scale({F(ICON_K)})">{mark_body(DARK["textPrimary"])}</g></svg>\n')


def layer_svg(kind):
    if kind == "background":
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><rect width="1024" height="1024" fill="{DARK["bgBase"]}"/></svg>\n')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
            f'<g transform="translate({F(ICON_O)} {F(ICON_O)}) scale({F(ICON_K)})">{mark_body("#FFFFFF")}</g></svg>\n')


def menubar_svg():
    """The template image: black on clear, the 24 grid cropped to the ink box plus half a unit, so AppKit can fit it."""
    x0, y0, x1, y1 = ink_box(MARK)
    pad = 0.5
    vb = (x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{" ".join(F(v) for v in vb)}">{mark_body("#000000")}</svg>\n')


def main():
    logo = DESIGN / "logo"
    icon = DESIGN / "icon"
    files = {
        logo / "mark-on-dark.svg": mark_svg(DARK["textPrimary"], DARK["bgBase"]),
        logo / "mark-on-light.svg": mark_svg(LIGHT["textPrimary"], LIGHT["bgPanel"]),
        logo / "mark-mono-white.svg": mark_svg("#FFFFFF"),
        logo / "mark-mono-black.svg": mark_svg("#000000"),
        logo / "lockup-on-dark.svg": lockup_svg(DARK["textPrimary"], DARK["textPrimary"], DARK["bgBase"]),
        logo / "lockup-on-light.svg": lockup_svg(LIGHT["textPrimary"], LIGHT["textPrimary"], LIGHT["bgPanel"]),
        logo / "lockup-mono-white.svg": lockup_svg("#FFFFFF", "#FFFFFF"),
        logo / "lockup-mono-black.svg": lockup_svg("#000000", "#000000"),
        icon / "icon.svg": icon_svg(),
        icon / "layers/0-background.svg": layer_svg("background"),
        icon / "layers/1-mark.svg": layer_svg("mark"),
        icon / "menubar/SottoTemplate.svg": menubar_svg(),
    }
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    L = lockup()
    meta = {"chosen": CHOSEN, "stroke": STROKE, "grid": geometry.GRID, "directions": geometry.DIRECTIONS,
            "wordmark": L["w"], "lockup": {k: L[k] for k in ("width", "height", "baseline", "k", "ws", "mark", "word", "xHeight")},
            "ink": ink_box(MARK)}
    (here / "marks.json").write_text(json.dumps(meta, indent=1) + "\n")
    print(f"wrote {len(files)} svgs and marks.json")


if __name__ == "__main__":
    main()
