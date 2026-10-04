import SwiftUI

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    var fill: Color = Theme.surface
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.hairline.opacity(0.7)))
    }
}

/// Pale yellow-cream hero card used at the top of Dictionary / Snippets, à la Wispr, with an illustration.
struct HeroCard: View {
    let title: String
    let message: AttributedString
    let buttonTitle: String
    var illustration: String?
    var tint: Color = Brand.lilac
    let action: () -> Void
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(Typo.display(28))
                    .foregroundStyle(Brand.forest)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(Typo.body)
                    .foregroundStyle(Brand.forest.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Button(buttonTitle, action: action)
                    .buttonStyle(SottoButtonStyle(kind: .primary))
                    .environment(\.colorScheme, .light)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            if let illustration {
                Illustration(name: illustration)
                    .frame(maxWidth: 210, maxHeight: 170)
            }
        }
        .padding(26)
        .background(tint, in: RoundedRectangle(cornerRadius: Theme.radiusXL, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if let onDismiss {
                IconButton(symbol: "xmark", help: "Hide", action: onDismiss)
                    .environment(\.colorScheme, .light)
                    .padding(10)
            }
        }
    }
}

struct SectionLabel: View {
    let text: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(text).font(Typo.micro).foregroundStyle(Theme.inkMuted).textCase(.uppercase).tracking(0.6)
            Spacer()
            if let trailing { Text(trailing).font(Typo.micro).foregroundStyle(Theme.inkFaint) }
        }
    }
}

struct Badge: View {
    let text: String
    var fill: Color = Brand.lavender
    var ink: Color = Brand.forest
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(ink)
            .background(fill, in: Capsule())
    }
}

/// Keycap glyph like "fn" or "esc".
struct Keycap: View {
    let text: String
    var dark = false
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 22)
            .foregroundStyle(dark ? Brand.cream : Theme.ink)
            .background(dark ? Color.white.opacity(0.12) : Theme.surfaceSunk, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(dark ? Color.white.opacity(0.14) : Theme.hairline))
    }
}

struct EmptyStateView: View {
    let illustration: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Illustration(name: illustration).frame(width: 150, height: 120)
            Text(title).font(Typo.title(17)).foregroundStyle(Theme.ink)
            Text(message).font(Typo.body).foregroundStyle(Theme.inkMuted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 320)
        .padding(.vertical, 30)
    }
}
