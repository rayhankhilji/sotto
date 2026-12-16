"""Sotto's mark: filled outlines built from circles, tangents and one module (DIRECTION-v4 §7).

Every direction is constructed, not drawn: circles, squares and capsules on a 24-unit grid, combined with real
boolean operations (skia-pathops, the boolean engine Skia and fontmake use), then simplified to the fewest nodes.
Nothing here is a stroke, so the SVGs, the Swift and the icon carry plain filled paths.

The module is M = 1 unit of the 24 grid. Weights are whole or half modules so the marks hold the pixel grid at
16 pt (1 unit = 2/3 px) and 32 pt (1 unit = 4/3 px).

Each direction has a regular cut and a small cut (16 px, the menu bar): the small cut opens the counters and
thickens the thin ends, the way a type designer makes an optical size.
"""
import math

import pathops
from fontTools.pens.basePen import BasePen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

GRID = 24
K = 0.5522847498  # the cubic handle length of a quarter circle, per unit radius


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


# ---------- primitives ----------

def circle(cx, cy, r):
    p = pathops.Path()
    k = K * r
    p.moveTo(cx + r, cy)
    p.cubicTo(cx + r, cy + k, cx + k, cy + r, cx, cy + r)
    p.cubicTo(cx - k, cy + r, cx - r, cy + k, cx - r, cy)
    p.cubicTo(cx - r, cy - k, cx - k, cy - r, cx, cy - r)
    p.cubicTo(cx + k, cy - r, cx + r, cy - k, cx + r, cy)
    p.close()
    return p


def ellipse(cx, cy, rx, ry):
    """An axis-aligned ellipse: four nodes, the circle's quarter-arc handles scaled per axis."""
    p = pathops.Path()
    kx, ky = K * rx, K * ry
    p.moveTo(cx + rx, cy)
    p.cubicTo(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
    p.cubicTo(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
    p.cubicTo(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
    p.cubicTo(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
    p.close()
    return p


def poly(*pts):
    p = pathops.Path()
    p.moveTo(*pts[0])
    for q in pts[1:]:
        p.lineTo(*q)
    p.close()
    return p


def rect(x, y, w, h):
    return poly((x, y), (x + w, y), (x + w, y + h), (x, y + h))


def capsule(ax, ay, bx, by, w):
    """A capsule of width w from point a to point b: two circles and the tangent band between them."""
    dx, dy = bx - ax, by - ay
    n = math.hypot(dx, dy) or 1
    ox, oy = -dy / n * w / 2, dx / n * w / 2
    band = poly((ax + ox, ay + oy), (bx + ox, by + oy), (bx - ox, by - oy), (ax - ox, ay - oy))
    return union(band, circle(ax, ay, w / 2), circle(bx, by, w / 2))


def wedge(cx, cy, a0, a1, r=40):
    """The angular sector from a0 to a1 (degrees, y down, clockwise from +x), as a polygon reaching past r."""
    steps = max(2, int(abs(a1 - a0) / 10) + 1)
    pts = [(cx, cy)]
    for i in range(steps + 1):
        a = math.radians(a0 + (a1 - a0) * i / steps)
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return poly(*pts)


def _op(a, b, kind):
    return pathops.op(a, b, kind, fix_winding=True, keep_starting_points=False)


def union(*ps):
    out = ps[0]
    for p in ps[1:]:
        out = _op(out, p, pathops.PathOp.UNION)
    return out


def minus(a, *bs):
    for b in bs:
        a = _op(a, b, pathops.PathOp.DIFFERENCE)
    return a


def meet(a, b):
    return _op(a, b, pathops.PathOp.INTERSECTION)


def moved(p, dx=0, dy=0, s=1):
    out = pathops.Path()
    p.draw(TransformPen(out.getPen(), (s, 0, 0, s, dx, dy)))
    return out


class Cubic(BasePen):
    """Passes outlines through with every quadratic raised to its exact cubic. TrueType outlines are quadratic,
    and Skia's boolean ops fold exact cubics back into quadratics, so every export goes through this: the files
    and the Swift carry cubics and lines only."""

    def __init__(self, out):
        super().__init__(None)
        self.out = out

    def _moveTo(self, p):
        self.out.moveTo(p)

    def _lineTo(self, p):
        self.out.lineTo(p)

    def _curveToOne(self, a, b, c):
        self.out.curveTo(a, b, c)

    def _qCurveToOne(self, a, b):
        p0 = self._getCurrentPoint()
        c1 = (p0[0] + 2 / 3 * (a[0] - p0[0]), p0[1] + 2 / 3 * (a[1] - p0[1]))
        c2 = (b[0] + 2 / 3 * (a[0] - b[0]), b[1] + 2 / 3 * (a[1] - b[1]))
        self.out.curveTo(c1, c2, b)

    def _closePath(self):
        self.out.closePath()

    def _endPath(self):
        self.out.endPath()


def svg_d(p):
    pen = SVGPathPen(None, ntos=f)
    p.draw(Cubic(pen))
    return pen.getCommands()


def nodes(p):
    """On-curve points: the count a designer means by 'nodes'."""
    return sum(1 for verb, _ in p.segments if verb in ("moveTo", "lineTo", "curveTo", "qCurveTo"))


def bounds(p):
    return p.bounds  # (xmin, ymin, xmax, ymax)


# ---------- the six directions ----------
# Each builder takes `small` and returns {"paths": [(role, Path)], ...}. Roles are "ink" and "point"; the colour
# versions paint "point" in the accent, the mono versions paint both in one ink.


def fermata(small=False):
    """The hold. A crescent cut from two circles, heavy at the crown and tapering to its feet, over a point.

    Construction: outer circle O (12, 16) r 9.5; inner circle I sits 2.4 lower with r 7.2, so the crown is 4.7
    and the band thins to 2.2 at the feet (a 2:1 taper, the way a broad pen draws a fermata), cut on O's
    horizontal diameter. The point sits on that diameter, the feet line, as in the engraved sign; r 2.6: a touch heavier than the crown's half-weight, because a dot
    reads lighter than a bar of the same width.
    Small cut: I rises 0.4 and the point grows, so the feet stay over a pixel at 16 pt.
    """
    oy, R = 16.0, 9.5
    iy, r = (18.0, 7.0) if small else (18.4, 7.2)
    arc = minus(meet(circle(12, oy, R), rect(0, 0, 24, oy)), circle(12, iy, r))
    dot = circle(12, oy, 2.9 if small else 2.6)
    return {"paths": [("ink", arc), ("point", dot)], "guides": [(12, oy, R), (12, iy, r), (12, oy, 2.6)]}


def bubble(small=False):
    """The aside. A speech disc whose lower-left quadrant is square, the classic bubble from one circle and one
    square, with a text caret cut through it: speech becomes text. The caret is a capsule one module right of
    centre (optical centre of a disc with a heavy corner), 3 wide, 9 tall.
    """
    R = 9.0
    body = union(circle(12, 12, R), rect(3, 12, 9, 9))
    w = 3.4 if small else 3.0
    caret = capsule(12.6, 7.9, 12.6, 16.1, w)
    return {"paths": [("ink", minus(body, caret))], "guides": [(12, 12, R), (12.6, 7.9, w / 2), (12.6, 16.1, w / 2)]}


def monogram(small=False):
    """The s. Two rings of one circle stacked on one axis, overlapping by exactly one weight so the top ring's
    lower stroke is the bottom ring's upper stroke: the spine is shared and meets itself tangent, with no join.
    Each ring is opened by a radial cut at 32 degrees past the vertical. Rings r 5.6, weight 3.6.
    Small cut: weight 3.2, so the counters stay open at 16 pt.
    """
    R, w = 5.6, (3.2 if small else 3.6)
    gap = R - w / 2  # centre distance / 2: the top ring's lower stroke IS the bottom ring's upper stroke
    c1, c2 = (12, 12 - gap), (12, 12 + gap)
    ring = lambda c: minus(circle(c[0], c[1], R), circle(c[0], c[1], R - w))
    top = minus(ring(c1), wedge(c1[0], c1[1], -32, 90))  # open on the right, down to the spine
    bot = minus(ring(c2), wedge(c2[0], c2[1], 148, 270))  # open on the left, up to the spine
    return {"paths": [("ink", union(top, bot))], "guides": [(*c1, R), (*c1, R - w), (*c2, R), (*c2, R - w)]}


def _tangent_center(disc, rd, tip, x):
    """The centre (x, y) of the circle through `tip` that touches the disc (centre `disc`, radius rd) from
    outside: |c - disc| - |c - tip| = rd, solved for y by bisection."""
    g = lambda y: math.dist((x, y), disc) - math.dist((x, y), tip) - rd
    lo, hi = disc[1], 40.0
    for _ in range(80):
        mid = (lo + hi) / 2
        if (g(lo) > 0) == (g(mid) > 0):
            lo = mid
        else:
            hi = mid
    return (x, (lo + hi) / 2)


def breath(small=False, tip=None):
    """The breath. A comma, the breath mark of written music: one disc, and a tail cut from two circles that
    leaves the disc on tangents and closes to a point. The pause a speaker takes, and the mark Sotto puts into
    speech when it turns a ramble into sentences.

    Disc D r 6.2 at (12, 8.6), the module. Tip T at (8, 22), one module left of D's left edge's vertical, so the
    tail hooks back under the disc. Outer edge: circle A, centred on D's horizontal axis, tangent to D at its
    rightmost point and passing through T. Inner edge: circle B through T and touching D from outside, so the
    inside of the tail runs out of the disc concave, then turns convex into the hook. 7 nodes.
    Small cut: B's centre moves left, so the tail stays a pixel wide at 16 pt for longer before it tapers.
    """
    D, rd = (12.0, 8.6), 6.2
    tip = tip or (8.0, 22.0)
    edge = D[0] + rd
    ax = (edge**2 - tip[0] ** 2 - (tip[1] - D[1]) ** 2) / (2 * (edge - tip[0]))
    a = circle(ax, D[1], edge - ax)
    bc = _tangent_center(D, rd, tip, 1.0 if small else 2.0)
    rb = math.dist(bc, tip)
    b = circle(*bc, rb)
    # the tangent point of B and D; A's far side, left of it, is not part of the tail
    px = D[0] + rd * (bc[0] - D[0]) / (rd + rb)
    tail = meet(minus(a, b), rect(px, D[1], 24 - px, 24 - D[1]))
    return {"paths": [("ink", union(circle(*D, rd), tail))], "guides": [(*D, rd), (ax, D[1], edge - ax), (*bc, rb)]}


# The ghost's eyes (the user's brief: "make the comma a ghost by adding 2 holes as eyes"). Regular, in units of the
# disc radius rd = 6.2: width 0.26 rd, height 1.7 x width, gap 1.1 x width, centred 0.16 rd above the disc's centre
# and 0.12 rd toward the hook. Small cut: snapped to whole pixels of the 16 pt menu bar template, 2 px wide, 3 px
# tall, 1 px apart, the top of the pair on the row nearest 0.2 rd above centre (see small_eyes).
EYES = {"w": 0.26, "h": 1.7, "gap": 1.1, "dx": -0.12, "dy": -0.16}
SMALL_TIP = (8.3, 21.0)  # the small cut's tail, a unit shorter, so it doesn't crowd the eyes at 16 px
TEMPLATE_PAD = 0.5  # the menu bar template's margin around the ink, in grid units


def template_scale(pt=16):
    """Pixels per grid unit, and the ink box's origin, for the small cut drawn in the menu bar template at pt."""
    D, rd = (12.0, 8.6), 6.2
    x0, x1, y0, y1 = D[0] - rd, D[0] + rd, D[1] - rd, SMALL_TIP[1]
    vw, vh = x1 - x0 + 2 * TEMPLATE_PAD, y1 - y0 + 2 * TEMPLATE_PAD
    w = round(pt * vw / vh)
    s = min(w / vw, pt / vh)
    return s, x0 - TEMPLATE_PAD - (w - vw * s) / 2 / s, y0 - TEMPLATE_PAD - (pt - vh * s) / 2 / s


def small_eyes(pt=16):
    """Eyes for the small cut on whole pixels at pt: columns [c, c+2) and [c+3, c+5), rows [r, r+3)."""
    D, rd = (12.0, 8.6), 6.2
    s, ox, oy = template_scale(pt)
    cx = (D[0] + EYES["dx"] * rd - ox) * s  # the pair's centre, in px
    c = round(cx - 2.5)
    r = round((D[1] - 0.2 * rd - oy) * s - 1.5)
    u = lambda px, o: px / s + o
    return [((u(c, ox) + u(c + 2, ox)) / 2, (u(r, oy) + u(r + 3, oy)) / 2, 1 / s, 1.5 / s),
            ((u(c + 3, ox) + u(c + 5, ox)) / 2, (u(r, oy) + u(r + 3, oy)) / 2, 1 / s, 1.5 / s)]


def eyes(small=False):
    """Two upright ovals side by side, above the disc's centre and leaning toward the hook, so the ghost looks
    the way its wisp curls. Returns [(cx, cy, rx, ry)] in grid units."""
    if small:
        return small_eyes()
    D, rd = (12.0, 8.6), 6.2
    w = EYES["w"] * rd
    h, gap = EYES["h"] * w, EYES["gap"] * w
    cx, cy = D[0] + EYES["dx"] * rd, D[1] + EYES["dy"] * rd
    off = (gap + w) / 2
    return [(cx - off, cy, w / 2, h / 2), (cx + off, cy, w / 2, h / 2)]


EYE_SHAPE = {"small": "capsule"}


def _eye(cx, cy, rx, ry, shape):
    if shape == "capsule":
        return capsule(cx, cy - ry + rx, cx, cy + ry - rx, 2 * rx)
    return ellipse(cx, cy, rx, ry)


def ghost(small=False):
    """The ghost. Breath's comma, unchanged, with two eyes cut out of the disc as true counters: the disc becomes
    a head, the tail its trailing wisp. No mouth, no outline. Small cut: bigger, rounder-shouldered eyes with
    more room between them, and the tail a unit shorter so it doesn't crowd them at 16 px.
    """
    base = breath(small, tip=SMALL_TIP if small else None)
    holes = [_eye(*e, EYE_SHAPE.get("small" if small else "regular", "oval")) for e in eyes(small)]
    body = minus(base["paths"][0][1], *holes)
    return {"paths": [("ink", body)], "guides": base["guides"] + [(e[0], e[1], e[2]) for e in eyes(small)]}


def aside(small=False):
    """Sotto voce. A heavy open bracket, cut from two circles like the fermata turned on its side, leaning in to
    a point: a voice turned aside. Outer r 9 at (13, 12), inner r 7.5 two units right; the point sits in the
    bracket's mouth on the optical centre (a hair above geometric).
    """
    R, r = 9.0, (7.0 if small else 7.5)
    ox, ix = 13.0, (14.5 if small else 15.0)
    arc = minus(meet(circle(ox, 12, R), rect(0, 0, 11.5, 24)), circle(ix, 12, r))
    dot = circle(15.6, 11.7, 2.5 if small else 2.35)
    return {"paths": [("ink", arc), ("point", dot)], "guides": [(ox, 12, R), (ix, 12, r), (15.6, 11.7, 2.35)]}


def prompt(small=False):
    """For agents. A chevron from two capsules on a 45 degree tangent, and a cursor bar beneath it: the prompt
    character a coding agent reads. Capsule weight 3.4, arms 6.5 long; the bar ends where the chevron's tip
    projects, so the two read as one sign.
    """
    w = 3.8 if small else 3.4
    tip = (11.5, 11.0)
    chev = union(capsule(5.5, 5.0, *tip, w), capsule(5.5, 17.0, *tip, w))
    bar = capsule(14.0, 18.2, 19.0, 18.2, w)
    return {"paths": [("ink", chev), ("point", bar)], "guides": [(5.5, 5, w / 2), (*tip, w / 2), (5.5, 17, w / 2), (14, 18.2, w / 2), (19, 18.2, w / 2)]}


DIRECTIONS = {
    "fermata": fermata,
    "bubble": bubble,
    "monogram": monogram,
    "breath": breath,
    "ghost": ghost,
    "aside": aside,
    "prompt": prompt,
}
