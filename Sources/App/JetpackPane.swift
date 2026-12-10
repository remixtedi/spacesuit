import SwiftUI

struct JetpackPane: View {
    @Bindable var model: Jetpack
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PaneHeader(title: "Jetpack", subtitle: "Switches desktops instantly, or at the speed you choose.",
                       isOn: $model.enabled) {
                ToolIcon(kind: .jetpack, size: 52)
            }

            if model.enabled && !model.trusted {
                Banner(title: "Jetpack needs Accessibility permission",
                       message: "Turn on Spacesuit in Privacy & Security › Accessibility. Spacesuit restarts once to finish.",
                       action: "Open Settings", perform: Jetpack.openAccessibilitySettings)
            } else if model.enabled && model.needsRestart {
                Banner(title: "Permission granted",
                       message: "Restart Spacesuit so Jetpack can use it.",
                       action: "Restart Spacesuit", perform: state.relaunch)
            } else if let strip = model.desktops {
                DesktopStripView(strip: strip)
            }

            Group {
                SettingsGroup(title: "Switch with") {
                    SettingsRow(title: "Keyboard") {
                        HStack(spacing: 4) {
                            Keycap(key: "⌃"); Keycap(key: "←")
                            Text("/").font(.system(size: 12)).foregroundStyle(Theme.textTertiary).padding(.horizontal, 2)
                            Keycap(key: "⌃"); Keycap(key: "→")
                        }
                        .padding(.trailing, 16)
                        Switch(isOn: $model.keyboard)
                    }
                    SettingsRow(title: "Three-finger swipe",
                                caption: "Horizontal swipes only. Mission Control and App Exposé still work.") {
                        Switch(isOn: $model.swipe)
                    }
                    SettingsRow(title: "Transition speed") {
                        Slider(value: Binding(get: { Double(model.speed.rawValue) },
                                              set: { model.speed = JetpackSpeed(rawValue: Int($0.rounded())) ?? .instant }),
                               in: 0...Double(JetpackSpeed.allCases.count - 1), step: 1)
                            .frame(width: 140)
                        Text(model.speed.label).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                }
                SettingsGroup(title: "Behavior") {
                    SettingsRow(title: "Follow apps to their desktop",
                                caption: "⌘Tab or a Dock click on an app on another desktop takes you straight there.") {
                        Switch(isOn: $model.follow)
                    }
                    SettingsRow(title: "Stay on empty desktops",
                                caption: "Stops macOS from pulling you to another app's desktop.") {
                        Switch(isOn: $model.stayOnEmptyDesktops)
                    }
                    SettingsRow(title: "Turn off animated macOS shortcuts",
                                caption: "macOS's own ⌃← / ⌃→ take the keys first while on. Restored when Jetpack is off.") {
                        Switch(isOn: $model.turnOffSystemShortcuts)
                    }
                }
            }
            .disabled(!model.running)
            .opacity(model.running ? 1 : 0.45)

            if model.trusted {
                let allowed = Text("Accessibility allowed.").fontWeight(.medium).foregroundStyle(Theme.textPrimary)
                Footnote(systemImage: "checkmark.shield", tint: Theme.on, text:
                    Text("\(allowed) Jetpack only ever sees ⌃← / ⌃→, trackpad swipes and which app is in front. Nothing it sees leaves your Mac."))
            }
        }
        .onAppear(perform: model.refreshDesktops)
    }
}

private struct DesktopStripView: View {
    let strip: DesktopStrip

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionLabel(text: "You're on")
                Spacer()
                Text(strip.displayName).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 8) {
                ForEach(Array(strip.names.enumerated()), id: \.offset) { index, name in
                    let current = index == strip.current
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(current ? Theme.accent.opacity(0.18) : Theme.tile)
                            .overlay {
                                if current { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: 2) }
                            }
                            .frame(height: 46)
                        Text(name).font(.system(size: 11, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                    }
                    // Screen-shaped (16:10 at 46 high), shrinking only when many desktops share the row.
                    .frame(maxWidth: 74)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
    }
}

struct Banner: View {
    let title: String
    let message: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8).fill(Theme.accent).frame(width: 32, height: 32)
                .overlay { Image(systemName: "exclamationmark.shield").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action, action: perform).buttonStyle(.borderedProminent).tint(Theme.accent)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.bannerBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.bannerBorder))
    }
}
