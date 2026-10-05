import SwiftUI

/// Display prices. Real prices live in Stripe (STRIPE_PRICE_MONTHLY / YEARLY); keep in sync.
enum Pricing {
    static let monthly = "$8"
    static let yearlyPerMonth = "$6"
    static let yearly = "$72"
}

struct PaywallView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var yearly = true
    @State private var licenseKey = ""
    @State private var showLicense = false
    @State private var working = false
    @State private var demo = DemoDriver(.handsFree(written: "Unlimited. Every app. Every day."))

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                ArtBackdrop(plate: .dusk, drift: true)
                LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
                VStack(alignment: .leading, spacing: 8) {
                    Wordmark(size: 16, color: .white)
                    Spacer()
                    Text("Sotto Pro").font(.system(size: 34, weight: .semibold)).tracking(-0.8).foregroundStyle(.white)
                    Text("Talk as much as you like, in every app.").font(.system(size: 15)).foregroundStyle(.white.opacity(0.85))
                    Spacer().frame(height: 90)
                }
                .padding(28)
                SottoBarView(model: demo.bar)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 16)
                    .allowsHitTesting(false)
            }
            .frame(width: 330)
            .clipped()
            .onAppear { demo.start() }
            .onDisappear { demo.stop() }

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Spacer()
                    IconButton(symbol: "xmark", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Benefit(symbol: "infinity", text: "Unlimited cloud dictation")
                    Benefit(symbol: "wand.and.sparkles", text: "Smart rewriting, Command mode and Chat")
                    Benefit(symbol: "bolt.fill", text: "Fastest, most accurate transcription in 100+ languages")
                    Benefit(symbol: "laptopcomputer", text: "One license for up to 3 Macs")
                }
                HStack(spacing: 10) {
                    PlanOption(title: "Yearly", price: "\(Pricing.yearlyPerMonth)/mo", note: "\(Pricing.yearly) a year · save 25%", selected: yearly) { yearly = true }
                    PlanOption(title: "Monthly", price: "\(Pricing.monthly)/mo", note: "Cancel anytime", selected: !yearly) { yearly = false }
                }
                Button {
                    working = true
                    Task { await app.cloud.upgrade(yearly: yearly); working = false }
                } label: {
                    HStack(spacing: 8) { if working { ProgressView().controlSize(.small) }; Text("Continue to checkout") }
                }
                .buttonStyle(.sotto(.primary, size: .large, fullWidth: true))
                .keyboardShortcut(.defaultAction)
                Text("Prefer free? **On this Mac** mode is private, offline and free forever.")
                    .font(Typo.caption).foregroundStyle(Theme.ink2)
                VStack(alignment: .leading, spacing: 8) {
                    Button(showLicense ? "Hide" : "Have a license key?") {
                        withAnimation(Motion.pick(Motion.glide)) { showLicense.toggle() }
                    }
                    .buttonStyle(.plain).font(Typo.caption).foregroundStyle(Theme.accentInk)
                    if showLicense {
                        HStack {
                            TextField("SOTTO-XXXX-XXXX-XXXX-XXXX", text: $licenseKey)
                                .font(.system(size: 12.5, design: .monospaced)).sottoField(focused: false)
                            Button("Activate") { Task { if await app.cloud.activate(license: licenseKey) { dismiss() } } }
                                .buttonStyle(.sotto(.secondary, size: .small))
                        }
                        .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                }
                if let err = app.cloud.lastError { Text(err).font(Typo.caption).foregroundStyle(Theme.danger) }
                Spacer(minLength: 0)
            }
            .padding(26)
            .background(Theme.surface)
        }
        .frame(width: 780, height: 520)
        .onChange(of: app.cloud.isPro) { if app.cloud.isPro { dismiss() } }
        .onAppear { app.cloud.clearError() }
    }
}

private struct Benefit: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.irisInk)
                .frame(width: 28, height: 28).background(Theme.irisWash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
    @State private var hovering = false
    var body: some View {
        Button(action: { withAnimation(Motion.pick(Motion.pop)) { action() } }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
                    Spacer()
                    CheckCircle(selected: selected, size: 18)
                }
                Text(price).font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.ink)
                Text(note).font(.system(size: 11.5)).foregroundStyle(Theme.ink2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .optionCard(selected: selected, radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.98))
    }
}
