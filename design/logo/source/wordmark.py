"""The lowercase "sotto" wordmark, outlined from Inter Display Medium (SIL OFL 1.1; outlining a font into a
logo is allowed by the OFL). SF Pro's licence only covers Apple-platform UI mockups, not a logo, so Inter Display,
which SF Pro Display is closest to in skeleton and weight, is the source; the letters are then spaced by hand.

Spacing is optical, in font units (UPM 2048): the round o's sit tighter than the straight t stems, and the
double t is pulled together until its crossbars touch, so the word reads as one shape at 16 pt.
"""
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

FONT = "/usr/share/fonts/opentype/inter/InterDisplay-Medium.otf"
TEXT = "sotto"
# Extra space after each letter (font units), tuned by eye at 16, 24 and 96 pt on the logo sheet.
# s|o  o|t  t|t  t|o
TRACK = [-14, -32, -118, -26]


def outline():
    font = TTFont(FONT)
    gs = font.getGlyphSet()
    cmap = font.getBestCmap()
    upm = font["head"].unitsPerEm
    os2 = font["OS/2"]
    x = 0.0
    parts = []
    for i, ch in enumerate(TEXT):
        name = cmap[ord(ch)]
        g = gs[name]
        pen = SVGPathPen(gs)
        # flip y: font units grow up, SVG grows down; baseline at y = 0
        g.draw(TransformPen(pen, (1, 0, 0, -1, x, 0)))
        parts.append(pen.getCommands())
        x += g.width + (TRACK[i] if i < len(TRACK) else 0)
    d = " ".join(parts)
    bp = BoundsPen(gs)
    x = 0.0
    for i, ch in enumerate(TEXT):
        g = gs[cmap[ord(ch)]]
        g.draw(TransformPen(bp, (1, 0, 0, -1, x, 0)))
        x += g.width + (TRACK[i] if i < len(TRACK) else 0)
    xmin, ymin, xmax, ymax = bp.bounds
    return {
        "d": d,
        "upm": upm,
        "xHeight": os2.sxHeight,
        "capHeight": os2.sCapHeight,
        "bounds": [xmin, ymin, xmax, ymax],
    }


if __name__ == "__main__":
    import json
    w = outline()
    print(json.dumps({k: v for k, v in w.items() if k != "d"}))
