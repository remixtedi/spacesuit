import AVFoundation
import ServiceManagement
import SwiftUI

struct GeneralPane: View {
    @Environment(AppState.self) private var state
    @AppStorage("showInMenuBar") private var showInMenuBar = true
    // SMAppService has no change notification; re-read when the pane appears.
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @AppStorage(Usage.enabledKey) private var shareUsage = true

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 28) {
            Text("General").font(.system(size: 22, weight: .bold)).tracking(-0.33)
                .foregroundStyle(Theme.textPrimary)

            SettingsGroup(title: "App") {
                SettingsRow(title: "Open at login", caption: loginCaption) {
                    Switch(isOn: Binding(get: { loginStatus == .enabled }, set: setOpenAtLogin))
                }
                SettingsRow(title: "Show in menu bar",
                            caption: "When hidden, open Spacesuit again from Applications to get here.") {
                    Switch(isOn: $showInMenuBar)
                }
                SettingsRow(title: "Appearance") {
                    Segmented(selection: $state.appearance,
                              options: [("auto", "Auto"), ("light", "Light"), ("dark", "Dark")])
                }
            }

            SettingsGroup(title: "Permissions") {
                SettingsRow(title: "Accessibility", caption: "Used by Jetpack for ⌃← / ⌃→ and swipes.") {
                    if state.jetpack.trusted {
                        StatusLabel(text: "Allowed", color: Theme.on)
                    } else {
                        Button("Open Settings", action: Jetpack.openAccessibilitySettings).controlSize(.small)
                        StatusLabel(text: "Not allowed", color: Theme.accent)
                    }
                }
                SettingsRow(title: "Microphone", caption: "Used by Comms for Instant Mic. Nothing is recorded.") {
                    switch state.comms.micAuthStatus {
                    case .authorized: StatusLabel(text: "Allowed", color: Theme.on)
                    case .notDetermined:
                        Button("Allow", action: state.comms.requestMicrophonePermission).controlSize(.small)
                        StatusLabel(text: "Not asked yet", color: Theme.textTertiary)
                    default:
                        Button("Open Settings", action: Comms.openMicrophoneSettings).controlSize(.small)
                        StatusLabel(text: "Not allowed", color: Theme.accent)
                    }
                }
                SettingsRow(title: "Wallpaper settings file", caption: "Used by Visor. No permission needed.") {
                    let path = WallpaperStore.file.path
                    if FileManager.default.isWritableFile(atPath: path) {
                        StatusLabel(text: "OK", color: Theme.on)
                    } else {
                        StatusLabel(text: FileManager.default.fileExists(atPath: path) ? "Can't write" : "Not found",
                                    color: Theme.accent)
                    }
                }
            }

            SettingsGroup(title: "AI agents") {
                SettingsRow(title: "Allow AI agents (MCP)", caption: state.mcp.error ?? Self.mcpCaption) {
                    Switch(isOn: Bindable(state.mcp).enabled)
                }
            }

            SettingsGroup(title: "Privacy") {
                SettingsRow(title: "Share anonymous usage count",
                            caption: "Once a day, sends a random ID and nothing else, so the developer can count how many people use Spacesuit.") {
                    Switch(isOn: $shareUsage)
                }
            }
        }
        #if !SNAPSHOT // snapshots must not use the network
        .onChange(of: shareUsage) { _, on in if on { Usage.sendIfDue() } else { Usage.forget() } }
        #endif
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            state.comms.refreshMicrophoneAuthorizationStatus()
        }
    }

    private static let mcpCaption = "Lets AI apps such as Claude Code switch desktops, check Comms and change the "
        + "wallpaper. They can't approve pictures or change settings. Stays on this Mac: no network."

    private var loginCaption: String {
        if let loginError { return "Couldn't change it: \(loginError)" }
        if loginStatus == .requiresApproval { return "Allow Spacesuit in System Settings › General › Login Items." }
        return "Keeps your tools running after a restart."
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

/// Segmented control drawn to the design: the system one colors its selection with the
/// macOS accent color (blue), which Spacesuit can't override without an asset catalog.
private struct Segmented: View {
    @Binding var selection: String
    let options: [(String, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let selected = selection == value
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 20)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5).fill(Theme.windowBackground)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.sidebarBackground))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.hairline))
    }
}

private struct StatusLabel: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textPrimary)
        }
    }
}
