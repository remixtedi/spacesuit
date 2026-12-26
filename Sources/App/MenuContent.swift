import SwiftUI

/// The menu bar dropdown: a switch per tool, quick actions, settings and quit.
struct MenuContent: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let hop = state.jetpack, wall = state.visor, comms = state.comms
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Spacesuit").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\([hop.enabled, wall.rotating, comms.isEnabled].filter { $0 }.count) of 3 tools on")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            .padding(EdgeInsets(top: 6, leading: 8, bottom: 8, trailing: 8))

            ToolMenuRow(kind: .jetpack, title: "Jetpack", status: hopStatus,
                        isOn: Binding(get: { hop.enabled }, set: { hop.enabled = $0 }))
            ToolMenuRow(kind: .visor, title: "Visor", status: wallStatus,
                        isOn: Binding(get: { wall.rotating }, set: { wall.rotating = $0 }))
            ToolMenuRow(kind: .comms, title: "Comms", status: comms.isEnabled ? comms.state.badgeText : "Off",
                        isOn: Binding(get: { comms.isEnabled }, set: { on in
                            comms.isEnabled = on
                            // First time on: the setup guide opens in Settings.
                            if on && comms.showingSetupGuide { close(); state.pane = .comms; state.openSettings() }
                        }))

            MenuSeparator()
            MenuItem(title: "Next Wallpaper", shortcut: "⌘N") { wall.next() }
                .keyboardShortcut("n")
            MenuItem(title: "Open Wallpapers Folder") { close(); wall.openFolder() }
            MenuSeparator()
            if let version = state.updates.available {
                // The About page shows how it goes.
                MenuItem(title: "Update to \(version)") {
                    close(); state.pane = .about; state.openSettings(); state.updates.install()
                }
            }
            MenuItem(title: "Settings…", shortcut: "⌘,") { close(); state.openSettings() }
                .keyboardShortcut(",")
            MenuItem(title: "Quit Spacesuit", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(6)
        .frame(width: 290)
    }

    private var hopStatus: String {
        let hop = state.jetpack
        if !hop.enabled { return "Off" }
        if !hop.trusted { return "Needs Accessibility permission" }
        if hop.needsRestart { return "Restart Spacesuit to finish" }
        return "⌃← / ⌃→ switch instantly"
    }

    private var wallStatus: String {
        guard let next = state.visor.nextChange else { return "Rotation off" }
        return "Next picture in \(max(1, Int(next.timeIntervalSinceNow / 60))) min"
    }

    private func close() { NSApp.keyWindow?.close() }
}

private struct ToolMenuRow: View {
    let kind: ToolKind
    let title: String
    let status: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            ToolIcon(kind: kind, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textPrimary)
                Text(status).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(Theme.on).controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }
}

private struct MenuItem: View {
    let title: String
    var shortcut: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(hovered ? .white : Theme.textPrimary)
                Spacer()
                if let shortcut {
                    Text(shortcut).foregroundStyle(hovered ? .white.opacity(0.85) : Theme.textTertiary)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovered ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct MenuSeparator: View {
    var body: some View {
        Color.primary.opacity(0.1).frame(height: 1).padding(.vertical, 5).padding(.horizontal, 8)
    }
}
