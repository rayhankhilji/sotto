import SwiftUI

/// Display prices. The real prices live in Stripe (STRIPE_PRICE_MONTHLY / YEARLY); keep these in sync.
enum Pricing {
    static let monthly = "$8"
    static let yearlyPerMonth = "$6"
    static let yearly = "$72"
}

/// Sotto Pro upgrade sheet.
struct PaywallView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var yearly = true
    @State private var licenseKey = ""
    @State private var showLicense = false
    @State private var working = false

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Brand.forest
                SceneArt(kind: .cloud).padding(30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("unlimited").font(Typo.hand(30)).foregroundStyle(Brand.lavender).rotationEffect(.degrees(-3))
                    Text("Brain to text, in seconds.").font(Typo.serif(24, italic: true)).foregroundStyle(Brand.cream)
                }
                .padding(26)
            }
            .frame(width: 300)

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Sotto Pro").font(Typo.serif(40)).foregroundStyle(Theme.ink)
                    Spacer()
                    IconButton(symbol: "xmark", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Benefit(symbol: "infinity", text: "Unlimited cloud dictation, every day")
                    Benefit(symbol: "sparkles", text: "Smart rewriting, Command mode and Chat")
                    Benefit(symbol: "bolt.fill", text: "Fastest transcription, any accent, 100+ languages")
                    Benefit(symbol: "laptopcomputer.and.iphone", text: "One license, up to 3 Macs")
                }
                HStack(spacing: 10) {
                    PlanOption(title: "Yearly", price: "\(Pricing.yearlyPerMonth)/mo", note: "\(Pricing.yearly) billed yearly · save 25%", selected: yearly) { yearly = true }
                    PlanOption(title: "Monthly", price: "\(Pricing.monthly)/mo", note: "Cancel anytime", selected: !yearly) { yearly = false }
                }
                Button {
                    working = true
                    Task { await app.cloud.upgrade(yearly: yearly); working = false }
                } label: {
                    HStack { if working { ProgressView().controlSize(.small) }; Text("Upgrade to Pro") }
                }
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
                Text("Prefer free? Switch to **On this Mac** in Settings: private, offline, free forever.")
                    .font(Typo.caption).foregroundStyle(Theme.inkMuted)
                VStack(alignment: .leading, spacing: 8) {
                    Button(showLicense ? "Hide" : "Already have a license key?") {
                        withAnimation(Motion.pick(Motion.snappy)) { showLicense.toggle() }
                    }
                    .buttonStyle(.plain).font(Typo.caption).foregroundStyle(Theme.highlightInk)
                    if showLicense {
                        HStack {
                            TextField("SOTTO-XXXX-XXXX-XXXX-XXXX", text: $licenseKey)
                                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                            Button("Activate") {
                                Task { if await app.cloud.activate(license: licenseKey) { dismiss() } }
                            }
                            .buttonStyle(.sotto(.secondary, size: .small))
                        }
                        .transition(.opacity)
                    }
                }
                if let err = app.cloud.lastError {
                    Text(err).font(Typo.caption).foregroundStyle(Brand.orange)
                }
                Spacer(minLength: 0)
            }
            .padding(28)
            .background(Theme.canvas)
        }
        .frame(width: 760, height: 520)
        .onChange(of: app.cloud.isPro) { if app.cloud.isPro { dismiss() } }
    }
}

private struct Benefit: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(Theme.highlight, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(Theme.highlightInk)
            Text(text).font(Typo.body).foregroundStyle(Theme.ink)
        }
    }
}

private struct PlanOption: View {
    let title: String
    let price: String
    let note: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.micro).foregroundStyle(Theme.inkMuted).textCase(.uppercase)
                Text(price).font(Typo.serif(28)).foregroundStyle(Theme.ink)
                Text(note).font(.system(size: 11)).foregroundStyle(Theme.inkMuted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.highlight : Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? Theme.ink : Theme.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.pick(Motion.snappy), value: selected)
    }
}

/// Compact usage meter for cloud mode (sidebar + settings).
struct CloudUsageMeter: View {
    @Environment(AppState.self) private var app
    var compact = false
    var body: some View {
        let acct = app.cloud.account
        VStack(alignment: .leading, spacing: 6) {
            if app.cloud.isPro {
                HStack(spacing: 6) {
                    Badge(text: "PRO", fill: Brand.lavender, ink: Brand.forest)
                    Text("Unlimited cloud").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.ink)
                }
            } else {
                let used = acct?.wordsUsed ?? 0
                let limit = acct?.wordsLimit ?? 2000
                HStack {
                    Text("\(used.formatted()) / \(limit.formatted()) words").font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.ink).monospacedDigit()
                    Spacer()
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surfaceSunk)
                        Capsule().fill(used >= limit ? Brand.orange : Brand.lavender)
                            .frame(width: geo.size.width * min(1, CGFloat(used) / CGFloat(max(1, limit))))
                    }
                }
                .frame(height: 5)
                .animation(Motion.soft, value: used)
                if !compact {
                    Text(acct?.resetsAt.map { "Resets \($0.formatted(.relative(presentation: .named)))" } ?? "Free every week")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.inkMuted)
                }
                Button("Upgrade to Pro") { app.showPaywall = true }
                    .buttonStyle(.sotto(.primary, size: .small, fullWidth: true))
                    .padding(.top, 2)
            }
        }
    }
}
