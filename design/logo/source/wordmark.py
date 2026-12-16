"""The lowercase "sotto" wordmark (DIRECTION-v4 §7), drawn from Host Grotesk SemiBold (SIL OFL 1.1, which allows
outlining the font into a logo). Host Grotesk is the brand display face (design/IMAGES.md §3): a warm, slightly
squarish grotesk. SF Pro stays the app's UI face, but its licence covers Apple-platform UI only, so it can't be a
logo's source. Inter Display SemiBold was the other candidate on the sheet; Host's squared rounds and short
ascenders give the word more of a drawn character at the same weight.

It is tuned, not typed:
  - one crossbar for the double t: the two t's are pulled together until their bars meet, and the bars are
    joined into a single bar with a boolean union, so "tt" is one ligature and the word reads as one shape;
  - spacing is optical, in font units: rounds sit tighter than straights;
  - every overlap is resolved with skia-pathops, so the outline is one clean filled path with no overlaps, and
    every curve is exported as a cubic.
"""
import pathops
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

import geometry as g

import pathlib

FONTS = {
    "inter": ("/usr/share/fonts/opentype/inter/InterDisplay-SemiBold.otf", None),
    "host": (str(pathlib.Path(__file__).resolve().parents[2] / "fonts/host-grotesk/HostGrotesk-Variable.ttf"), 600),
}
FACE = "host"
TEXT = "sotto"
# Extra space after each letter (font units, UPM 1000), tuned by eye at 16, 24 and 96 pt on the logo sheet.
# s|o  o|t  t|t  t|o.  The t|t value is solved below so the crossbars meet; this entry is ignored.
TRACK = [-30, -36, 0, -30]


def _glyph(gs, name, x):
    p = pathops.Path()
    # font units grow up, SVG grows down; baseline at y = 0
    gs[name].draw(TransformPen(g.Cubic(p.getPen()), (1, 0, 0, -1, x, 0)))
    p.simplify(fix_winding=True)
    return p


def _bar(gs, name):
    """The t's crossbar: its left and right extremes and its top/bottom, read from the outline's points at the
    bar's height (the widest horizontal run between the x-height line and 200 units below it)."""
    bp = BoundsPen(gs)
    gs[name].draw(bp)
    p = _glyph(gs, name, 0)
    pts = [pt for _, seg in p.segments for pt in seg]
    return bp.bounds, pts


def _font(face):
    path, wght = FONTS[face]
    font = TTFont(path)
    if wght is not None:
        from fontTools.varLib import instancer
        font = instancer.instantiateVariableFont(font, {"wght": wght})
    return font


def outline(face=None, track=None, weight=None):
    face = face or FACE
    if weight is not None:
        FONTS[face] = (FONTS[face][0], weight)
    font = _font(face)
    gs = font.getGlyphSet()
    cmap = font.getBestCmap()
    os2 = font["OS/2"]
    t = cmap[ord("t")]
    (txmin, _, txmax, _), _ = _bar(gs, t)
    # The bars meet when the next t starts where this one's bar ends: advance - (right side bearing) etc.
    adv_t = gs[t].width
    tt_track = -(adv_t - txmax) - txmin  # bar end of t1 == bar start of t2
    track = list(track or TRACK)
    track[2] = tt_track
    x = 0.0
    parts = []
    xs = []
    for i, ch in enumerate(TEXT):
        name = cmap[ord(ch)]
        xs.append(x)
        parts.append(_glyph(gs, name, x))
        x += gs[name].width + (track[i] if i < len(track) else 0)
    # join the two t's bars: a rectangle across the seam at the bar's height (the bar's top is the x-height)
    xh = os2.sxHeight
    bar_top, bar_bot = _bar_span(gs, t)
    seam = xs[3] + txmin
    bridge = g.rect(seam - 40, bar_top, 80, bar_bot - bar_top)
    word = g.union(*parts, bridge)
    xmin, ymin, xmax, ymax = word.bounds
    return {
        "path": word,
        "d": g.svg_d(word),
        "upm": font["head"].unitsPerEm,
        "xHeight": xh,
        "capHeight": os2.sCapHeight,
        "bounds": [xmin, ymin, xmax, ymax],
        "o": _o_box(gs, cmap, xs),
        "nodes": g.nodes(word),
    }


def _bar_span(gs, name):
    """The crossbar's top and bottom (SVG y, baseline 0): the ink run at the bar's far right, where only the bar
    has ink, found to the font unit."""
    p = _glyph(gs, name, 0)
    xmin, ymin, xmax, ymax = p.bounds
    x = xmax - 4
    ys = [y for y in range(int(ymin), int(ymin / 2)) if p.contains((x, y + 0.5))]  # upper half: the foot also reaches x
    return min(ys), max(ys) + 1


def _o_box(gs, cmap, xs):
    """The first o's ink box in the word, so the lockup can size the mark's disc to it."""
    bp = BoundsPen(gs)
    gs[cmap[ord("o")]].draw(TransformPen(bp, (1, 0, 0, -1, xs[1], 0)))
    return list(bp.bounds)


if __name__ == "__main__":
    w = outline()
    print({k: v for k, v in w.items() if k not in ("d", "path")})
