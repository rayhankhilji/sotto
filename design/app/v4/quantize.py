"""Shrink a mockup PNG to 255 colours plus transparency, keeping flat UI colours exact.

Median cut on RGB keeps every large flat area (surfaces, controls, hairline greys) as its own palette entry, which an
octree merges away (#EFF1F4 control on #FFFFFF panel became white). Floyd-Steinberg diffusion covers the paintings.
Pixels under half alpha (the window's rounded corners) take a reserved transparent index.
  python3 -I design/app/v4/quantize.py file.png [...]
"""

import sys

import numpy as np
from PIL import Image

for path in sys.argv[1:]:
    im = Image.open(path).convert("RGBA")
    alpha = np.asarray(im)[:, :, 3]
    q = im.convert("RGB").quantize(255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.FLOYDSTEINBERG)
    idx = np.asarray(q).copy()
    idx[alpha < 128] = 255
    out = Image.fromarray(idx, mode="P")
    pal = q.getpalette()[: 255 * 3] + [0, 0, 0]
    out.putpalette(pal)
    out.info["transparency"] = 255
    out.save(path, optimize=True, transparency=255)
