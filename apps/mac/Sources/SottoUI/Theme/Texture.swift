import AppKit
import Observation
import SottoKit
import SwiftUI

/// What the image-slot textures share: the shaders in Textures.metallib (built by bundle.sh), the glyph atlas
/// for ASCII, and whether a window that shows slots is on screen. With no metallib every slot shows its plain
/// painting.
@MainActor @Observable
public final class SlotTextures {
    public static let shared = SlotTextures()

    /// Whether the main window or onboarding is on screen; the app sets it from their occlusion. Off, every
    /// texture clock stops, so a hidden window costs nothing.
    public var onScreen = true

    /// `defaults write <bundle id> SottoTexture dither|halftone|ascii` puts that texture on every slot, to tune
    /// the shaders before TEXTURES.md assigns them.
    @ObservationIgnored let preview = UserDefaults.standard.string(forKey: "SottoTexture")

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

    /// TextureSpec's glyphs, darkest first, white on clear in a row of tiles 0.6 as wide as tall: the layout
    /// `sottoGlyphs` samples.
    var atlas: Image {
        if let cachedAtlas { return cachedAtlas }
        let glyphs = Array(TextureSpec.glyphs)
        let height: CGFloat = 50, width = height * 0.6
        let font = NSFont.monospacedSystemFont(ofSize: height * 0.8, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let image = NSImage(size: NSSize(width: width * CGFloat(glyphs.count), height: height), flipped: true) { _ in
            for (i, glyph) in glyphs.enumerated() {
                let text = String(glyph) as NSString
                let size = text.size(withAttributes: attributes)
                text.draw(at: NSPoint(x: width * CGFloat(i) + (width - size.width) / 2, y: (height - size.height) / 2),
                          withAttributes: attributes)
            }
            return true
        }
        let atlas = Image(nsImage: image)
        cachedAtlas = atlas
        return atlas
    }
}

/// A slot image under its texture: still textures draw once; drift and dissolve run a clock only while motion
/// is allowed, the window is on screen and the motion isn't over. A finished dissolve leaves the plain painting.
struct SlotTexture: ViewModifier {
    let spec: TextureSpec?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = Date()
    @State private var dissolved = false

    func body(content: Content) -> some View {
        let textures = SlotTextures.shared
        if let spec, let library = textures.library, !finished(spec) {
            let running = spec.animates(reduceMotion: reduceMotion) && textures.onScreen
            TimelineView(.animation(paused: !running)) { context in
                let elapsed = context.date.timeIntervalSince(appeared)
                content.layerEffect(shader(spec, library: library, elapsed: elapsed),
                                    maxSampleOffset: CGSize(width: spec.cellSize.width, height: spec.cellSize.height))
            }
            .onAppear { appeared = Date() }
            .task(id: spec) {
                guard case .dissolve(let duration, let delay) = spec.motion else { return }
                try? await Task.sleep(for: .seconds(duration + delay))
                if !Task.isCancelled { dissolved = true }
            }
        } else {
            content
        }
    }

    /// A dissolve that has finished, or that Reduce Motion skips, shows the painting with no effect at all.
    private func finished(_ spec: TextureSpec) -> Bool {
        guard case .dissolve = spec.motion else { return false }
        return dissolved || reduceMotion
    }

    private func shader(_ spec: TextureSpec, library: ShaderLibrary, elapsed: Double) -> Shader {
        let dissolve = Float(spec.dissolve(after: elapsed, reduceMotion: reduceMotion))
        let function = ShaderFunction(library: library, name: spec.function)
        let arguments: [Shader.Argument] = switch spec.kind {
        case .dither:
            [.float(spec.cell), .float(spec.spread), .floatArray(spec.paletteFloats),
             .float(spec.drift(at: elapsed, reduceMotion: reduceMotion)), .float(dissolve)]
        case .halftone:
            [.float(spec.cell), .float(spec.low), .float(spec.high), .float(spec.invert ? 1 : 0),
             .color(spec.ink.color), .color(spec.paper.color), .float(dissolve)]
        case .ascii:
            [.float(spec.cell), .float(spec.low), .float(spec.high), .color(spec.paper.color),
             .image(SlotTextures.shared.atlas), .float(Float(TextureSpec.glyphs.count)), .float(dissolve)]
        }
        return Shader(function: function, arguments: arguments)
    }
}
