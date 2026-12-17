import AppKit
import SottoKit
import SwiftUI

/// Shortcuts (DIRECTION-v3 §8): the talk key, recorded by pressing it, hands-free, and the card's keys.
struct ShortcutsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Page(title: "Shortcuts", subtitle: "Keys for talking and for the card.") {
            CardGroup {
                SettingRow(title: "Talk", detail: "Hold to talk, let go to write the prompt.") {
                    KeyRecorder(model: model)
                }
                SettingRow(title: "Hands-free", detail: "Double-tap the talk key to keep listening. Tap it again to finish.", last: true) {
                    RowSwitch(label: "Hands-free", isOn: Binding(get: { model.settings.doubleTapHandsFree },
                                                                 set: { on in model.update { $0.doubleTapHandsFree = on } }))
                }
            }
            GroupHeader("On the card").padding(.top, 32)
            CardGroup {
                keys("Confirm", "↵")
                SettingRow(title: "Ask follow up", detail: "Hold ⌘ with the talk key and say what to change.") {
                    Keycap("⌘").accessibilityLabel("⌘")
                }
                keys("Insert and send", "⌘", "↵")
                keys("Insert what I said", "⌥", "↵")
                keys("Switch agent", "⇥")
                keys("Edit the prompt", "E")
                keys("Copy the prompt", "C")
                keys("Write it again", "R")
                keys("Close", "esc", last: true)
            }
        }
    }

    private func keys(_ title: String, _ keys: String..., last: Bool = false) -> some View {
        SettingRow(title: title, last: last) {
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { Keycap($0) }
            }
            .accessibilityLabel(keys.joined(separator: " "))
        }
    }
}

/// Click, then press fn or a right-hand modifier: that key becomes the talk key. Escape or a click outside cancels.
struct KeyRecorder: View {
    @Bindable var model: AppModel
    @State private var monitor: Any?
    @State private var refused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            if refused {
                Text("Use fn, or the right ⌥, ⌘ or ⌃ key")
                    .font(Theme.font(.label))
                    .foregroundStyle(Theme.textSecondary)
                    .transition(.blurIn(reduceMotion, blur: 0, scale: 1))
            }
            Button(action: toggle) {
                Text(model.recordingKey ? "Press a key" : model.settings.hotkey.label)
                    .font(Theme.font(.label, weight: .medium))
                    .foregroundStyle((model.recordingKey ? Theme.textSecondary : Theme.text))
                    .contentTransition(.opacity)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 96, minHeight: 30)
                    .background(Theme.control, in: Capsule())
                    .overlay {
                        if model.recordingKey { Capsule().strokeBorder(Theme.accent, lineWidth: Tokens.Stroke.focus) }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.recordingKey ? "Press the new talk key" : "Talk key, \(model.settings.hotkey.spokenLabel). Change")
        }
        .animation(Motion.settle(reduceMotion), value: model.recordingKey)
        .animation(Motion.settle(reduceMotion), value: refused)
        .onDisappear(perform: stop)
    }

    private func toggle() {
        model.recordingKey ? stop() : start()
    }

    private func start() {
        refused = false
        model.recordingKey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown]) { event in
            let type = event.type, code = event.keyCode
            // Local monitors run on the main thread.
            let swallow = MainActor.assumeIsolated { handle(type, code) }
            return swallow ? nil : event
        }
    }

    /// Returns whether the event is used up.
    private func handle(_ type: NSEvent.EventType, _ code: UInt16) -> Bool {
        switch type {
        case .flagsChanged:
            guard let key = Hotkey.allCases.first(where: { $0.matches(keyCode: code) }) else {
                refused = true
                return true
            }
            model.update { $0.hotkey = key }
            stop()
            return true
        case .keyDown:
            if code == CardKeys.Code.escape { stop() } else { refused = true }
            return true
        default:
            stop()
            return false
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.recordingKey = false
    }
}
