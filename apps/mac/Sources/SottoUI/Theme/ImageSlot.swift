import AppKit
import SottoKit
import SwiftUI

/// A photograph in one of the window's defined slots (DIRECTION-v4 §6): set-up card covers, the onboarding
/// half, agent card headers, the plan strip, empty states. Shown as delivered, cropped to fill, clipped to the
/// slot's shape, with one inner hairline so it sits on its card, under the texture TEXTURES.md gives the slot
/// (`SlotTexture`). It never carries text. Until the photograph
/// exists the slot is a flat `control` panel with the mark at 10%.
struct ImageSlot<S: InsettableShape>: View {
    let slot: ImageCatalog.Slot
    let shape: S

    var body: some View {
        ZStack {
            if let image = SlotImages.shared.image(for: slot) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .modifier(SlotTexture(spec: TextureSpec.forSlot(slot, preview: SlotTextures.shared.preview)))
            } else {
                Theme.control
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height) * 0.4
                    SottoMark(color: Theme.text)
                        .frame(width: side, height: side)
                        .opacity(0.1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.line, lineWidth: Theme.hairline))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension ImageSlot where S == RoundedRectangle {
    /// A slot with the same continuous corner all round.
    init(_ slot: ImageCatalog.Slot, radius: CGFloat) {
        self.init(slot: slot, shape: Theme.shape(radius))
    }
}

extension ImageSlot where S == UnevenRoundedRectangle {
    /// A cover flush with the top of a card of `radius`: the card's corners on top, square at the bottom.
    init(cover slot: ImageCatalog.Slot, radius: CGFloat) {
        self.init(slot: slot, shape: UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0,
                                                             bottomTrailingRadius: 0, topTrailingRadius: radius,
                                                             style: .continuous))
    }
}

/// The user's photographs (`~/Library/Application Support/Sotto/Images/`) over the bundled ones
/// (`Contents/Resources/Images`), each decoded once.
@MainActor
final class SlotImages {
    static let shared = SlotImages()
    private var cache: [ImageCatalog.Slot: NSImage?] = [:]
    private let folders = [ImageCatalog.userFolder(), Bundle.main.resourceURL?.appendingPathComponent("Images")].compactMap { $0 }

    func image(for slot: ImageCatalog.Slot) -> NSImage? {
        if let hit = cache[slot] { return hit }
        let image = ImageCatalog.url(for: slot, in: folders).flatMap { NSImage(contentsOf: $0) }
        cache[slot] = image
        return image
    }
}
