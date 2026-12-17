// Sotto's image textures (design/treatment/treat.py; TEXTURES.md assigns them to slots): an ordered dither to a
// palette, a halftone of dots and rings, and the image redrawn in glyphs, each with an optional dissolve into the
// painting. SwiftUI applies them to ImageSlot with .layerEffect. TextureSpec (SottoKit) holds the parameters and
// the same arithmetic in Swift, which the tests check; keep the two in step.
//
// SwiftPM does not compile Metal, so bundle.sh builds Contents/Resources/Textures.metallib with xcrun metal and
// metallib. Without the metallib the slots show the plain painting.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

constant float bayer8[64] = {
    0, 32, 8, 40, 2, 34, 10, 42,
    48, 16, 56, 24, 50, 18, 58, 26,
    12, 44, 4, 36, 14, 46, 6, 38,
    60, 28, 52, 20, 62, 30, 54, 22,
    3, 35, 11, 43, 1, 33, 9, 41,
    51, 19, 59, 27, 49, 17, 57, 25,
    15, 47, 7, 39, 13, 45, 5, 37,
    63, 31, 55, 23, 61, 29, 53, 21
};

// The cell's threshold in (0, 1), as TextureSpec.bayer(x:y:).
static float bayer(float2 cell) {
    int x = int(cell.x) & 7;
    int y = int(cell.y) & 7;
    return (bayer8[y * 8 + x] + 0.5) / 64.0;
}

// The cell's average colour from four samples, unpremultiplied (treat.py averages each cell with a box filter).
static half4 cellColour(SwiftUI::Layer layer, float2 cell, float2 size) {
    float2 origin = cell * size;
    half4 sum = layer.sample(origin + size * float2(0.25, 0.25)) + layer.sample(origin + size * float2(0.75, 0.25))
              + layer.sample(origin + size * float2(0.25, 0.75)) + layer.sample(origin + size * float2(0.75, 0.75));
    half4 c = sum * 0.25h;
    return half4(c.rgb / max(c.a, 0.0001h), c.a);
}

// Rec. 601 luminance stretched so `low` maps to 0 and `high` to 1, as TextureSpec.stretched.
static float stretched(half3 c, float low, float high) {
    float l = dot(float3(c), float3(0.299, 0.587, 0.114));
    return clamp((l - low) / max(high - low, 0.001), 0.0, 1.0);
}

// Ordered dither on a grid of `cell` points to the nearest of `palette` (r, g, b triples), the threshold pushing
// each colour by up to `spread`. `drift` (0..<1) turns the threshold; cells whose threshold is under `dissolve`
// show the painting.
[[ stitchable ]] half4 sottoDither(float2 position, SwiftUI::Layer layer, float cell, float spread,
                                   device const float *palette, int count, float drift, float dissolve) {
    float2 size = float2(cell);
    float2 c = floor(position / size);
    float t = bayer(c);
    if (t < dissolve) return layer.sample(position);
    half4 src = cellColour(layer, c, size);
    float3 p = float3(src.rgb) + (fract(t + drift) - 0.5) * spread;
    float3 best = float3(0.0);
    float nearest = INFINITY;
    for (int i = 0; i + 2 < count; i += 3) {
        float3 q = float3(palette[i], palette[i + 1], palette[i + 2]);
        float3 d = p - q;
        float distance = dot(d, d);
        if (distance < nearest) {
            nearest = distance;
            best = q;
        }
    }
    return half4(half3(best), 1.0h) * src.a;
}

// Halftone on a grid of `cell` points: darkness in four steps, a hollow ring, then small, medium and full dots
// of `ink` on `paper` (TextureSpec.halftoneStep and halftoneRadius). `invert` > 0.5 puts the dots on the light.
[[ stitchable ]] half4 sottoHalftone(float2 position, SwiftUI::Layer layer, float cell, float low, float high,
                                     float invert, half4 ink, half4 paper, float dissolve) {
    float2 size = float2(cell);
    float2 c = floor(position / size);
    if (bayer(c) < dissolve) return layer.sample(position);
    half4 src = cellColour(layer, c, size);
    float l = stretched(src.rgb, low, high);
    if (invert > 0.5) l = 1.0 - l;
    float dark = 1.0 - l;
    int step = dark < 0.35 ? 0 : dark < 0.55 ? 1 : dark < 0.72 ? 2 : 3;
    float full = 0.34 * cell;
    float d = distance(position, (c + 0.5) * size);
    float cover;
    if (step == 0) {
        float half_width = max(0.045 * cell, 1.0) * 0.5;
        cover = 1.0 - smoothstep(half_width - 0.5, half_width + 0.5, abs(d - full));
    } else {
        float r = full * (step == 1 ? 0.55 : step == 2 ? 0.8 : 1.0);
        cover = 1.0 - smoothstep(r - 0.5, r + 0.5, d);
    }
    return mix(paper, ink, half(cover)) * src.a;
}

// The image in glyphs: cells `cell` tall and 0.6 `cell` wide, each drawn with the glyph for its brightness from
// `atlas` (`glyphs` tiles in a row, white on clear, darkest first), tinted with the cell's own colour on `paper`
// (TextureSpec.glyphIndex and glyphColour). With `overPaper` > 0.5, dissolved cells show bare paper instead of
// the layer, so the glyphs grow in from an empty card (the empty state's first show).
[[ stitchable ]] half4 sottoGlyphs(float2 position, SwiftUI::Layer layer, float cell, float low, float high,
                                   half4 paper, texture2d<half> atlas, float glyphs, float dissolve, float overPaper) {
    float2 size = float2(cell * 0.6, cell);
    float2 c = floor(position / size);
    if (bayer(c) < dissolve) return overPaper > 0.5 ? paper * layer.sample(position).a : layer.sample(position);
    half4 src = cellColour(layer, c, size);
    bool darkPaper = float(paper.r + paper.g + paper.b) < 384.0 / 255.0;
    float l = pow(stretched(src.rgb, low, high), 1.4);
    float v = darkPaper ? l : 1.0 - l;
    float index = min(glyphs - 1.0, floor(v * glyphs));
    float2 local = (position - c * size) / size;
    constexpr sampler atlasSampler(filter::linear, address::clamp_to_edge);
    half coverage = atlas.sample(atlasSampler, float2((index + local.x) / glyphs, local.y)).a;
    float3 colour = float3(src.rgb);
    float grey = (colour.r + colour.g + colour.b) / 3.0;
    float k = darkPaper ? 0.55 + 0.75 * v : 0.75;
    half3 glyph = half3(clamp(clamp(grey + (colour - grey) * 1.8, 0.0, 1.0) * k, 0.0, 1.0));
    return mix(paper, half4(glyph, 1.0h), coverage) * src.a;
}

// Onboarding's painting crossfade (MOTION.md §5.2): the new painting shows in cells of `cell` points whose Bayer
// threshold is under `progress`, over the old one beneath it. A colour effect, so it needs no samples beyond the
// pixel itself.
[[ stitchable ]] half4 sottoBayerReveal(float2 position, half4 color, float cell, float progress) {
    float t = bayer(floor(position / max(cell, 1.0)));
    return t < progress ? color : half4(0.0h);
}
