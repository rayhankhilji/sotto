import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            if app.prefs.onboardingComplete {
                MainView()
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                OnboardingFlow()
                    .transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.soft), value: app.prefs.onboardingComplete)
        .frame(minWidth: 860, minHeight: 600)
    }
}
