import SwiftUI

/// One editable binding: shows keycaps; click the pencil (or the field) to record a new combo.
struct ShortcutField: View {
    let action: ShortcutAction
    let combo: KeyCombo?
    var canDelete = true
    /// Fixed width in lists; nil stretches to fill.
    var width: CGFloat? = 236
    let onChange: (KeyCombo?) -> Void
    @Environment(AppState.self) private var app
    @State private var recording = false
    @State private var live: Mods = []
    @State private var recorder = ShortcutRecorder()
    @State private var hovering = false
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if recording {
                    if live.isEmpty {
                        Text(action.allowsModifierOnly ? "Press keys…" : "Press a shortcut…")
                            .font(Typo.callout).foregroundStyle(Theme.irisInk)
                    } else {
                        KeysView(keys: live.labels)
                    }
                } else if let combo {
                    KeyComboView(combo: combo)
                } else {
                    Text("Click to add a shortcut").font(Typo.callout).foregroundStyle(Theme.ink3)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            Spacer(minLength: 8)
            if recording {
                IconButton(symbol: "xmark", help: "Cancel", size: 22) { stop() }
            } else {
                Image(systemName: "pencil").font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(hovering ? Theme.ink : Theme.ink3)
                if combo != nil, canDelete {
                    IconButton(symbol: "trash", help: "Remove", size: 22) { onChange(nil) }
                }
            }
        }
        .padding(.leading, 8).padding(.trailing, 6)
        .frame(width: width, height: 36)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(recording ? Theme.surface : Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(recording ? Brand.violet.opacity(pulse ? 0.85 : 0.35) : (hovering ? Theme.lineStrong : .clear),
                              lineWidth: recording ? 1.5 : 1)
        }
        .shadow(color: recording ? Brand.violet.opacity(0.25) : .clear, radius: 8)
        .contentShape(Rectangle())
        .onTapGesture { recording ? stop() : start() }
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: recording)
        .animation(Motion.pick(Motion.pop), value: live)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        live = []
        app.hotkeys.isSuspended = true
        withAnimation(.easeInOut(duration: 0.7).repeatForever()) { pulse = true }
        recorder.begin(allowsModifierOnly: action.allowsModifierOnly, onUpdate: { mods in
            live = mods
        }, onFinish: { combo in
            stop()
            if let combo { onChange(combo) }
        })
    }

    private func stop() {
        recorder.end()
        recording = false
        pulse = false
        live = []
        app.hotkeys.isSuspended = false
    }
}

/// The full shortcuts editor (Settings → Shortcuts), modelled on Wispr's list.
struct ShortcutsEditor: View {
    @Environment(AppState.self) private var app
    @State private var conflict: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ShortcutAction.allCases) { action in
                ShortcutRow(action: action, conflict: $conflict)
            }
            if let conflict {
                Label(conflict, systemImage: "exclamationmark.triangle.fill")
                    .font(Typo.caption).foregroundStyle(Brand.ember)
                    .transition(.opacity)
            }
            HStack {
                Button("Reset to defaults") {
                    withAnimation(Motion.pick(Motion.glide)) { app.updateShortcuts(.defaults) }
                }
                .buttonStyle(.sotto(.secondary, size: .small))
                Spacer()
            }
            .padding(.top, 4)
        }
        .animation(Motion.pick(Motion.glide), value: conflict)
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    @Binding var conflict: String?
    @Environment(AppState.self) private var app

    var body: some View {
        let combos = app.prefs.shortcuts.editableCombos(action)
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(action.title).font(Typo.headline).foregroundStyle(Theme.ink)
                Text(action.detail).font(Typo.caption).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                if action == .handsFree {
                    HStack(spacing: 8) {
                        Text("Double-tap").font(Typo.callout).foregroundStyle(Theme.ink2)
                        KeysView(keys: app.prefs.shortcuts.glyphs(.pushToTalk))
                        Spacer(minLength: 0)
                        SottoSwitch(isOn: Binding(get: { app.prefs.shortcuts.doubleTapHandsFree },
                                                  set: { v in var s = app.prefs.shortcuts; s.doubleTapHandsFree = v; app.updateShortcuts(s) }))
                    }
                    .padding(.horizontal, 10)
                    .frame(width: 236, height: 36)
                    .background(Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                ForEach(Array(combos.enumerated()), id: \.element.id) { i, combo in
                    ShortcutField(action: action, combo: combo.isEmpty ? nil : combo,
                                  canDelete: !(action == .pushToTalk && combos.count == 1)) { new in
                        replace(at: i, with: new)
                    }
                }
                if combos.isEmpty {
                    ShortcutField(action: action, combo: nil) { new in replace(at: 0, with: new) }
                } else if combos.count < 3, action != .cancel {
                    Button {
                        // Opens an empty field to record another binding.
                        var s = app.prefs.shortcuts
                        s.bindings[action, default: []].append(KeyCombo(mods: [], keyCode: nil))
                        app.updateShortcuts(s)
                    } label: {
                        Label("Add", systemImage: "plus").font(Typo.caption).foregroundStyle(Theme.ink2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(Theme.surfaceMuted.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func replace(at index: Int, with combo: KeyCombo?) {
        var s = app.prefs.shortcuts
        var list = s.editableCombos(action)
        if let combo {
            if let other = s.conflict(for: combo, excluding: action) {
                conflict = "\(combo.display) is already used for \(other.title)."
                return
            }
            conflict = nil
            if index < list.count { list[index] = combo } else { list.append(combo) }
        } else if index < list.count {
            list.remove(at: index)
        }
        // Empty placeholder combos (from "Add") are dropped once replaced/removed.
        list.removeAll(where: \.isEmpty)
        s.bindings[action] = list
        withAnimation(Motion.pick(Motion.glide)) { app.updateShortcuts(s) }
    }
}
