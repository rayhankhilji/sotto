import AppKit
import SottoKit
import SwiftUI

/// A photograph in one of the window's defined slots (DIRECTION-v4 §6): set-up card covers, the onboarding
/// half, agent card headers, the plan strip, empty states. Shown as delivered, cropped to fill, clipped to the
/// slot's shape, with one inner hairline so it sits on its card, under the texture TEXTURES.md gives the slot
/// (`SlotTexture`; `inputs` say whether its card is hovered, its step done, or the mic test listening). It never
/// carries text. Until the photograph
/// exists the slot is a flat `control` panel with the mark at 10%.
struct ImageSlot<S: InsettableShape>: View {
    let slot: ImageCatalog.Slot
    let shape: S
    var inputs = SlotTreatment.Inputs()
    var micTest = false

    var body: some View {
        // The slot takes the size it's offered; the photograph fills it from an overlay, so cropping to fill can't
        // grow the slot past its frame, and the clip and the hairline sit on the slot's own edge.
        Color.clear
            .overlay {
                if let image = SlotImages.shared.image(for: slot) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .modifier(SlotTexture(slot: slot, inputs: inputs, micTest: micTest, raw: SlotImages.shared.isUsers(slot)))
                } else {
                    ZStack {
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
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: Theme.hairline))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension ImageSlot where S == RoundedRectangle {
    /// A slot with the same continuous corner all round.
    init(_ slot: ImageCatalog.Slot, radius: CGFloat, inputs: SlotTreatment.Inputs = .init(), micTest: Bool = false) {
        self.init(slot: slot, shape: Theme.shape(radius), inputs: inputs, micTest: micTest)
    }
}

extension ImageSlot where S == UnevenRoundedRectangle {
    /// A cover flush with the top of a card of `radius`: the card's corners on top, square at the bottom.
    init(cover slot: ImageCatalog.Slot, radius: CGFloat, inputs: SlotTreatment.Inputs = .init()) {
        self.init(slot: slot, shape: UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0,
                                                             bottomTrailingRadius: 0, topTrailingRadius: radius,
                                                             style: .continuous), inputs: inputs)
    }
}

/// The user's photographs (`~/Library/Application Support/Sotto/Images/`) over the bundled ones
/// (`Contents/Resources/Images`), each decoded once.
@MainActor
final class SlotImages {
    static let shared = SlotImages()
    private var cache: [ImageCatalog.Slot: NSImage?] = [:]
    private var users: Set<ImageCatalog.Slot> = []
    private let user = ImageCatalog.userFolder()
    private var folders: [URL] { [user, Bundle.main.resourceURL?.appendingPathComponent("Images")].compactMap { $0 } }

    func image(for slot: ImageCatalog.Slot) -> NSImage? {
        if let hit = cache[slot] { return hit }
        let url = ImageCatalog.url(for: slot, in: folders)
        let image = url.flatMap { NSImage(contentsOf: $0) }
        if let url, let user, url.standardizedFileURL.path.hasPrefix(user.standardizedFileURL.path) { users.insert(slot) }
        cache[slot] = image
        return image
    }

    /// Whether the slot shows the user's own image, which has no palette of its own: it shows raw.
    func isUsers(_ slot: ImageCatalog.Slot) -> Bool {
        _ = image(for: slot)
        return users.contains(slot)
    }
}
