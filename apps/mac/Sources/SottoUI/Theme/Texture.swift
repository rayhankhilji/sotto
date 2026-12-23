import AppKit
import CoreText
import Observation
import SottoKit
import SwiftUI

/// What the image-slot textures share: the shaders in Textures.metallib (built by bundle.sh), the glyph atlas
/// in JetBrains Mono (bundled for the atlas only), and whether a window that shows slots is on screen. With no
/// metallib every slot shows its plain painting.
@MainActor @Observable
public final class SlotTextures {
    public static let shared = SlotTextures()

    /// Whether the main window or onboarding is on screen; the app sets it from their occlusion. Off, every
    /// texture clock stops, so a hidden window costs nothing.
    public var onScreen = true

    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var cachedLibrary: ShaderLibrary?
    @ObservationIgnored private var cachedAtlas: Image?

    /// The compiled shaders, or nil when the bundle has none (a `swift run` build, or a failed metal step).
    var library: ShaderLibrary? {
        if !loaded {
            loaded = true
            if let url = Bundle.main.url(forResource: "Textures", withExtension: "metallib"),
               FileManager.default.fileExists(atPath: url.path) {
                cachedLibrary = ShaderLibrary(url: url)
            }
        }
        return cachedLibrary
    }

    /// TextureSpec's 11 glyphs, darkest first, white on clear in a row of tiles 0.6 as wide as tall, the font
    /// size the tile's height and each glyph's top 6% down (TEXTURES.md §2.5): the layout `sottoGlyphs` samples.
    var atlas: Image {
        if let cachedAtlas { return cachedAtlas }
        let glyphs = Array(TextureSpec.glyphs)
        let height: CGFloat = 40, width = height * 0.6
        let font = Self.glyphFont(size: height)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let image = NSImage(size: NSSize(width: width * CGFloat(glyphs.count), height: height), flipped: true) { _ in
            for (i, glyph) in glyphs.enumerated() {
                let text = String(glyph) as NSString
                let size = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: width * CGFloat(i) + (width - size.width) / 2, y: height * 0.06), withAttributes: attributes)
            }
            return true
        }
        let atlas = Image(nsImage: image)
        cachedAtlas = atlas
        return atlas
    }

    /// JetBrains Mono Medium from `Contents/Resources/Fonts`, registered for this process; SF Mono without it.
    private static func glyphFont(size: CGFloat) -> NSFont {
        if let url = Bundle.main.url(forResource: "JetBrainsMono-Medium", withExtension: "ttf", subdirectory: "Fonts") {
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "JetBrainsMono-Medium", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
    }
}

/// A slot's painting under its texture (TEXTURES.md §3). The veil (how much texture shows) and, on agent
/// headers, the glyph veil move on a cubic ease-out when the inputs change. A clock runs only while one of them
/// moves or the mic test listens, and only while a window is visible; at rest the effect draws once. Under
/// Reduce Motion each change is a 150 ms cross-fade between the still states, and the mic test stays raw.
struct SlotTexture: ViewModifier {
    let slot: ImageCatalog.Slot
    let inputs: SlotTreatment.Inputs
    var micTest = false
    /// The user's own image: no palette was built for it, so it shows raw.
    var raw = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var veil: TextureTransition?
    @State private var glyphs = TextureTransition(at: 0)
    @State private var wake = 0

    private var treatment: SlotTreatment { SlotTreatment.forSlot(slot, micTest: micTest) }

    func body(content: Content) -> some View {
        let t = treatment
        if raw || t.texture == nil {
            content
        } else if let library = SlotTextures.shared.library {
            if reduceMotion { still(content, t, library: library) } else { moving(content, t, library: library) }
        } else {
            content
        }
    }

    // MARK: Moving

    private func moving(_ content: Content, _ t: SlotTreatment, library: ShaderLibrary) -> some View {
        let now = Date().timeIntervalSinceReferenceDate
        let v = veil ?? TextureTransition(at: t.startingVeil(inputs))
        let listening = t.drifts && inputs.listening != nil
        let running = SlotTextures.shared.onScreen && (listening || !v.settled(at: now) || !glyphs.settled(at: now))
        _ = wake
        return TimelineView(.animation(paused: !running)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            layered(content, t, library: library, veil: v.value(at: time), glyph: glyphs.value(at: time), time: time)
        }
        .onAppear {
            let start = TextureTransition(at: t.startingVeil(inputs))
            let target = t.veil(inputs, appeared: true)
            veil = target == start.to ? start : start.retargeted(target, at: now, move: t.appear ?? SlotTreatment.Move(0))
            glyphs = TextureTransition(at: t.glyphVeil(inputs))
        }
        .onChange(of: inputs) { old, new in
            let time = Date().timeIntervalSinceReferenceDate
            let current = veil ?? v
            let target = t.veil(new, appeared: true)
            if target != current.to {
                veil = current.retargeted(target, at: time, move: t.move(from: old, to: new, current: current.value(at: time), target: target))
            }
            let glyphTarget = t.glyphVeil(new)
            if glyphTarget != glyphs.to { glyphs = glyphs.retargeted(glyphTarget, at: time, move: t.glyphMove(toward: glyphTarget)) }
        }
        // Wakes the view once the last move lands, so the clock pauses.
        .task(id: max(veil?.end ?? 0, glyphs.end)) {
            let wait = max(veil?.end ?? 0, glyphs.end) - Date().timeIntervalSinceReferenceDate
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait + 0.02))
            if !Task.isCancelled { wake &+= 1 }
        }
    }

    // MARK: Reduce Motion

    private func still(_ content: Content, _ t: SlotTreatment, library: ShaderLibrary) -> some View {
        var calm = inputs
        calm.listening = nil
        let veil = t.veil(calm, appeared: true)
        let glyph = t.glyphVeil(calm)
        return ZStack {
            content
            layered(content, t, library: library, veil: 1, glyph: 0, time: 0).opacity(veil)
            if t.hoverGlyphs != nil {
                layered(content, t, library: library, veil: 1, glyph: 1, time: 0).opacity(glyph)
            }
        }
        .animation(.easeInOut(duration: SlotTreatment.reducedFade), value: veil)
        .animation(.easeInOut(duration: SlotTreatment.reducedFade), value: glyph)
    }

    // MARK: Effects

    /// The texture with `dissolve = 1 − veil`, then, on agent headers, the glyphs over it with `1 − glyph`.
    private func layered(_ content: Content, _ t: SlotTreatment, library: ShaderLibrary, veil: Double, glyph: Double, time: Double) -> some View {
        let texture = t.texture ?? TextureSpec.preset(.dither, for: slot)
        let over = t.hoverGlyphs ?? texture
        return content
            .layerEffect(shader(texture, library: library, dissolve: 1 - veil, overPaper: t.overPaper, drift: drift(t, time), spread: spread(t, texture)),
                         maxSampleOffset: offset(texture), isEnabled: veil > 0)
            .layerEffect(shader(over, library: library, dissolve: 1 - glyph, overPaper: false, drift: 0, spread: over.spread),
                         maxSampleOffset: offset(over), isEnabled: t.hoverGlyphs != nil && glyph > 0)
    }

    private func drift(_ t: SlotTreatment, _ time: Double) -> Double {
        guard t.drifts, inputs.listening != nil else { return 0 }
        let turns = time / SlotTreatment.driftPeriod
        return turns - turns.rounded(.down)
    }

    private func spread(_ t: SlotTreatment, _ texture: TextureSpec) -> Double {
        t.drifts ? SlotTreatment.listeningSpread(level: inputs.listening ?? 0) : texture.spread
    }

    private func offset(_ spec: TextureSpec) -> CGSize {
        CGSize(width: spec.cellSize.width, height: spec.cellSize.height)
    }

    private func shader(_ spec: TextureSpec, library: ShaderLibrary, dissolve: Double, overPaper: Bool, drift: Double, spread: Double) -> Shader {
        let function = ShaderFunction(library: library, name: spec.function)
        let arguments: [Shader.Argument] = switch spec.kind {
        case .dither:
            [.float(spec.cell), .float(spread), .floatArray(spec.paletteFloats), .float(drift), .float(dissolve)]
        case .halftone:
            [.float(spec.cell), .float(spec.low), .float(spec.high), .float(spec.invert ? 1 : 0),
             .color(spec.ink.color), .color(spec.paper.color), .float(dissolve)]
        case .ascii:
            [.float(spec.cell), .float(spec.low), .float(spec.high), .color(spec.paper.color),
             .image(SlotTextures.shared.atlas), .float(Float(TextureSpec.glyphs.count)), .float(dissolve), .float(overPaper ? 1 : 0)]
        }
        return Shader(function: function, arguments: arguments)
    }
}
