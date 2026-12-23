"""Builds the Sotto logo SVGs from the mark geometry and Host Grotesk outlines.

The wordmark is set in Host Grotesk at weight 580 with -12 units of tracking, then converted
to outlines so the SVGs do not depend on the font. Dev tool only; needs `pip install fonttools`.
Run: python3 design/logo/source/make_logo.py
"""

from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

HERE = Path(__file__).resolve().parent
OUT = HERE.parent
FONT = OUT.parent / "fonts/host-grotesk/HostGrotesk-Variable.ttf"

INK = "#000000"
PAPER = "#FFFFFF"
SIGNAL = "#F8D849"  # window.accent, dark
SIGNAL_ON_LIGHT = "#E8C21E"  # window.accent, light
WEIGHT = 520
TRACKING = -12


def num(n: float) -> str:
    return ("%.1f" % n).rstrip("0").rstrip(".")


def wordmark_path() -> tuple[str, float, float, float, float]:
    font = instantiateVariableFont(TTFont(FONT), {"wght": WEIGHT})
    glyphs = font.getGlyphSet()
    cmap = font.getBestCmap()
    hmtx = font["hmtx"]
    x = 0.0
    parts = []
    xmin = None
    for ch in "sotto":
        name = cmap[ord(ch)]
        pen = SVGPathPen(glyphs, ntos=num)
        glyphs[name].draw(TransformPen(pen, (1, 0, 0, -1, x, 0)))
        parts.append(pen.getCommands())
        if xmin is None:
            xmin = font["glyf"][name].xMin
        x += hmtx[name][0] + TRACKING
    last = cmap[ord("o")]
    width = x - TRACKING - hmtx[last][0] + font["glyf"][last].xMax
    glyf = font["glyf"]
    top = max(glyf[cmap[ord(c)]].yMax for c in "sotto")
    bottom = min(glyf[cmap[ord(c)]].yMin for c in "sotto")
    return " ".join(parts), float(xmin or 0), width, float(top), float(bottom)


# The mark, on a 64-unit grid: a voice line that swings once, rings down like a spring and settles
# into a point. Stroke 6, round caps and joins. The point sits on the line's resting axis (y 36), one
# stroke-width clear of the line's end. The ink box (5..59.5 x 15..49.5) is centred on the grid.
WAVE = "M8 36 C12 12 20 12 24 36 C26.5 50 32 50 35 36 L40 36"
AXIS = 36


def mark(ink: str, dot: str) -> str:
    return (
        f'<path d="{WAVE}" fill="none" stroke="{ink}" stroke-width="6" '
        f'stroke-linecap="round" stroke-linejoin="round"/>'
        f'<circle cx="54" cy="{AXIS}" r="5.5" fill="{dot}"/>'
    )


def svg(width: float, height: float, body: str, title: str) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {num(width)} {num(height)}" '
        f'role="img" aria-label="{title}"><title>{title}</title>{body}</svg>\n'
    )


def main() -> None:
    path, xmin, width, top, bottom = wordmark_path()
    # x-height 496 units; scale so it is 31 units, a little under the wave's 34.5-unit swing.
    scale = 0.0625
    word_w = (width - xmin) * scale
    baseline = AXIS + 496 * scale / 2  # centre the x-height on the point's axis
    word = lambda fill, dx: (
        f'<g transform="translate({num(dx - xmin * scale)} {num(baseline)}) scale({scale})" fill="{fill}">'
        f'<path d="{path}"/></g>'
    )

    variants = {
        "on-light": (INK, SIGNAL_ON_LIGHT),
        "on-dark": (PAPER, SIGNAL),
        "mono-black": (INK, INK),
        "mono-white": ("#FFFFFF", "#FFFFFF"),
    }
    for name, (ink, dot) in variants.items():
        (OUT / f"mark-{name}.svg").write_text(svg(64, 64, mark(ink, dot), "Sotto"))
        # Wordmark alone: tight to the outlines (top of the t to the overshoot of the o).
        wm_h = (top - bottom) * scale
        wm = f'<g transform="translate(0 {num(top * scale - baseline)})">{word(ink, 0)}</g>'
        (OUT / f"wordmark-{name}.svg").write_text(svg(word_w, wm_h, wm, "Sotto"))
        # the point's right edge (59.5) to the wordmark: 14 units, the gap the point keeps from the line
        gap = 14
        lock_w = 59.5 + gap + word_w + 4
        (OUT / f"lockup-{name}.svg").write_text(svg(lock_w, 64, mark(ink, dot) + word(ink, 59.5 + gap), "Sotto"))


if __name__ == "__main__":
    main()
