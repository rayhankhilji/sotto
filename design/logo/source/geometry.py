"""Sotto's mark geometry on a 24-unit grid (DIRECTION-v4 §7).

Every curve is Apple's continuous corner (the squircle corner SwiftUI draws for `.continuous`), the same curve
the window, the panel and the cards use. Strokes are 1.8 units: the UI icon stroke (1.5 at 20) scaled to 24.
"""

STROKE = 1.8
GRID = 24

# Apple's continuous corner, from PaintCode's reverse-engineering of UIBezierPath(roundedRect:cornerRadius:):
# the curve leaves the edge 1.52866 r before the vertex. Each tuple is (back along the incoming edge, forward
# along the outgoing edge), in units of r.
_CORNER = [
    ((1.08849, 0), (0.86584, 0.02286), (0.63149, 0.07491)),
    ((0.31019, 0.14025), (0.14025, 0.31019), (0.07491, 0.63149)),
    ((0.02286, 0.86584), (0, 1.08849), (0, 1.52866)),
]
EXTENT = 1.52866


def f(v):
    s = f"{v:.3f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def _unit(a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    n = (dx * dx + dy * dy) ** 0.5
    return (dx / n, dy / n)


def rounded(points, radii, closed=False):
    """A polyline whose interior vertices get continuous corners. `radii[i]` is the radius at points[i]."""
    n = len(points)
    out = []
    first = True

    def length(a, b):
        return ((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2) ** 0.5

    def rad(i):
        if not closed and (i == 0 or i == n - 1):
            return 0
        return radii[i % n] if i % n < len(radii) else 0

    for i in range(n):
        p = points[i]
        r = rad(i)
        if r:
            # an edge shared with another corner gives each half; never let two curves overlap
            for j in (i - 1, i + 1):
                share = 2 if rad(j) else 1
                r = min(r, length(points[j % n], p) / (share * EXTENT))
        has_prev = closed or i > 0
        has_next = closed or i < n - 1
        if r and has_prev and has_next:
            u = _unit(points[i - 1], p)
            v = _unit(p, points[(i + 1) % n])
            at = lambda a, b: (p[0] - a * r * u[0] + b * r * v[0], p[1] - a * r * u[1] + b * r * v[1])
            s = at(EXTENT, 0)
            out.append(("M" if first else "L") + f"{f(s[0])} {f(s[1])}")
            for c1, c2, e in _CORNER:
                pts = [at(*c1), at(*c2), at(*e)]
                out.append("C" + " ".join(f"{f(x)} {f(y)}" for x, y in pts))
        else:
            out.append(("M" if first else "L") + f"{f(p[0])} {f(p[1])}")
        first = False
    if closed:
        out.append("Z")
    return "".join(out)


def capsule(x, y, w, h):
    """A capsule (r = half the short side) as two arcs: the r.capsule shape."""
    r = min(w, h) / 2
    if w >= h:
        return (f"M{f(x + r)} {f(y)}H{f(x + w - r)}A{f(r)} {f(r)} 0 0 1 {f(x + w - r)} {f(y + h)}"
                f"H{f(x + r)}A{f(r)} {f(r)} 0 0 1 {f(x + r)} {f(y)}Z")
    return (f"M{f(x)} {f(y + r)}A{f(r)} {f(r)} 0 0 1 {f(x + w)} {f(y + r)}V{f(y + h - r)}"
            f"A{f(r)} {f(r)} 0 0 1 {f(x)} {f(y + h - r)}Z")


# ---------- the six directions (DIRECTION-v4 §7) ----------
# Each: strokes (path data, stroked at STROKE with round caps and joins) and dots (cx, cy, r), on the 24 grid.

DIRECTIONS = {
    "meander": {
        "title": "Meander",
        "idea": "A ramble of continuous corners that decays into one straight line.",
        "strokes": [rounded([(3, 15), (3, 7), (8, 7), (8, 15), (11.5, 15), (11.5, 11), (14, 11), (14, 15), (21, 15)],
                            [0, 2.4, 2.4, 2.4, 1.4, 1.2, 1.2, 1.2, 0])],
        "dots": [],
    },
    "knot": {
        "title": "Knot",
        "idea": "The ramble is a loop; pulled straight it becomes the line.",
        "strokes": [rounded([(3, 17), (13, 17), (13, 6), (7, 6), (7, 13), (21, 13)], [0, 3.2, 3.2, 3.2, 3.2, 0])],
        "dots": [],
    },
    "field": {
        "title": "Field",
        "idea": "The overlay pill as a glyph: a capsule holding the caret.",
        "strokes": [capsule(2.9, 6.9, 18.2, 10.2), "M15.5 9.6V14.4"],
        "dots": [(8.6, 12, 1.5)],
    },
    "caret": {
        "title": "Caret",
        "idea": "A voice that flattens as it reaches the cursor.",
        "strokes": [rounded([(2.9, 12), (2.9, 8), (7, 8), (7, 14.5), (10.5, 14.5), (10.5, 12), (15, 12)],
                            [0, 2, 2, 1.6, 1, 1, 0]), "M19.5 5.5V18.5"],
        "dots": [],
    },
    "sline": {
        "title": "s, underlined",
        "idea": "A lowercase s whose tail runs on as the line beneath: sotto, under.",
        "strokes": [rounded([(15, 5.5), (7, 5.5), (7, 11), (15, 11), (15, 16.5), (3.5, 16.5)], [0, 2.75, 2.75, 2.75, 2.75, 0]),
                    "M3.5 20H20.5"],
        "dots": [],
    },
    "fermata": {
        "title": "Fermata",
        "idea": "Music's sign for hold: an arc over a point. The arc is the top half of a squircle cell, the point its centre.",
        # W = 17: the dome is two continuous corners of r = (W / 2) / EXTENT meeting at the top, so it is
        # exactly the upper half of a squircle W wide; the point sits at that squircle's centre, on the line
        # through the arc's ends. Shifted so the ink box is optically centred on the 24 grid.
        "strokes": [rounded([(3.5, 15.6), (3.5, 7.1), (20.5, 7.1), (20.5, 15.6)], [0, 8.5 / EXTENT, 8.5 / EXTENT, 0])],
        "dots": [(12, 15.6, 1.8)],
    },
}
