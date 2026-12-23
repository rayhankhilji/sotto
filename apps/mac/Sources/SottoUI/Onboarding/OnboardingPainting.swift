import AppKit
import SottoKit
import SwiftUI

/// The calm half of onboarding (MOTION.md §5.2). The next painting replaces the current one in Bayer order on a
/// 3 pt grid over 700 ms (cubic ease-out), and the painting drifts slowly the whole time: drawn oversized, it
/// moves 8 pt across and eases its scale over 24 s legs, back and forth. On first appear it develops out of the
/// window's background the same way over 900 ms. Text never sits on it.
/// Reduce Motion: a 300 ms cross-fade and no drift. Without the shader library, a cross-fade.
struct OnboardingPainting: View {
    let slot: ImageCatalog.Slot
    /// Shows the painting at rest with no develop, crossfade or drift (snapshots).
    var still = false
    @State private var current: ImageCatalog.Slot?
    @State private var previous: ImageCatalog.Slot?
    /// When the running crossfade (or the first develop) started, and how long it takes.
    @State private var fadeStart = Date.distantPast
    @State private var fadeLength = Tokens.Duration.crossfade
    /// Where the drift's clock starts; a crossfade resets it.
    @State private var driftStart = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let cell: Float = 3
    static let firstDevelop = 0.9
    static let firstDelay = 0.15
    static let reducedFade = 0.3

    var body: some View {
        let library = SlotTextures.shared.library
        let calm = reduceMotion || still
        let running = SlotTextures.shared.onScreen && !calm
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running)) { context in
            let now = context.date
            let progress = calm ? 1 : Self.eased((now.timeIntervalSince(fadeStart)) / fadeLength)
            let drift = Self.drift(calm ? 0 : now.timeIntervalSince(driftStart))
            ZStack {
                Theme.control
                if calm {
                    if let current { painting(current).id(current).transition(.opacity) }
                } else {
                    if let previous, progress < 1 { painting(previous) }
                    if let current {
                        if let library {
                            painting(current)
                                .colorEffect(Shader(function: ShaderFunction(library: library, name: "sottoBayerReveal"),
                                                arguments: [.float(Self.cell), .float(Float(progress))]),
                                             isEnabled: progress < 1)
                        } else {
                            painting(current).opacity(progress)
                        }
                    }
                }
            }
            .scaleEffect(drift.scale)
            .offset(x: drift.x)
        }
        .frame(width: OnboardingLayout.painting.width, height: OnboardingLayout.painting.height)
        .clipShape(Theme.shape(OnboardingLayout.paintingRadius))
        .overlay(Theme.shape(OnboardingLayout.paintingRadius).strokeBorder(Theme.line, lineWidth: Theme.hairline))
        .animation(reduceMotion && !still ? .easeInOut(duration: Self.reducedFade) : nil, value: current)
        .onAppear {
            guard current == nil else { return }
            current = slot
            fadeStart = Date().addingTimeInterval(Self.firstDelay)
            fadeLength = Self.firstDevelop
            driftStart = Date()
        }
        .onChange(of: slot) { old, new in
            guard new != current else { return }
            previous = current ?? old
            current = new
            fadeStart = Date()
            fadeLength = Tokens.Duration.crossfade
            driftStart = Date()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func painting(_ slot: ImageCatalog.Slot) -> some View {
        Color.clear.overlay {
            if let image = SlotImages.shared.image(for: slot) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            }
        }
        .clipped()
    }

    /// Cubic ease-out, clamped: 1 − (1 − x)³.
    static func eased(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return 1 - (1 - t) * (1 - t) * (1 - t)
    }

    /// The drift at `t` seconds: legs of `Duration.drift`, ease-in-out, alternating. Scale 1.08 → 1.04 (the
    /// painting is drawn oversized so the 4 pt either way never shows an edge) and x −4 → +4.
    static func drift(_ t: Double) -> (scale: CGFloat, x: CGFloat) {
        let leg = Tokens.Duration.drift
        let phase = (max(t, 0) / leg).truncatingRemainder(dividingBy: 2)
        let x = phase < 1 ? phase : 2 - phase
        let e = x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
        return (CGFloat(1.08 - 0.04 * e), CGFloat(-4 + 8 * e))
    }
}
