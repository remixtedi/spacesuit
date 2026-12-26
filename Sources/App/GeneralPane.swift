import AVFoundation
import ServiceManagement
import SwiftUI
import UserNotifications

struct GeneralPane: View {
    @Environment(AppState.self) private var state
    @AppStorage("showInMenuBar") private var showInMenuBar = true
    // SMAppService has no change notification; re-read when the pane appears.
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @AppStorage(Usage.enabledKey) private var shareUsage = true
    @AppStorage(Updates.enabledKey) private var checkForUpdates = true
    @State private var notifications: UNAuthorizationStatus?
    @State private var connections = MCPConnections()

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
                SettingsRow(title: "Check for updates",
                            caption: state.updates.supported
                                ? "Once a day, asks GitHub for the newest version and notifies you. Installs it only when you click Update."
                                : "You built this copy yourself, so it doesn't update itself.") {
                    Switch(isOn: $checkForUpdates).disabled(!state.updates.supported)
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
                SettingsRow(title: "Notifications", caption: "Used for new versions, and by Comms when your AirPods drop.") {
                    switch notifications {
                    case nil: EmptyView()
                    case .authorized, .provisional: StatusLabel(text: "Allowed", color: Theme.on)
                    case .notDetermined:
                        Button("Allow") {
                            Task { _ = await Updates.notificationsAllowed(ask: true); await readNotifications() }
                        }
                        .controlSize(.small)
                        StatusLabel(text: "Not asked yet", color: Theme.textTertiary)
                    default:
                        Button("Open Settings", action: Updates.openNotificationSettings).controlSize(.small)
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

            ConnectAIApps(connections: connections, enabled: state.mcp.enabled)

            SettingsGroup(title: "Privacy") {
                SettingsRow(title: "Share anonymous usage count",
                            caption: "Once a day, sends a random ID and nothing else, so the developer can count how many people use Spacesuit.") {
                    Switch(isOn: $shareUsage)
                }
            }
        }
        #if !SNAPSHOT // snapshots must not use the network
        .onChange(of: checkForUpdates) { _, on in if on { state.updates.checkIfDue() } else { state.updates.forget() } }
        .onChange(of: shareUsage) { _, on in if on { Usage.sendIfDue() } else { Usage.forget() } }
        #endif
        #if !SNAPSHOT // snapshots must not run the user's claude or codex
        .onChange(of: state.mcp.enabled) { _, on in if on { connections.refresh() } }
        #endif
        .task { await readNotifications() }
        // Back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await readNotifications() }
        }
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            state.comms.refreshMicrophoneAuthorizationStatus()
            #if !SNAPSHOT
            if state.mcp.enabled { connections.refresh() }
            #endif
        }
    }

    private func readNotifications() async {
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private static let mcpCaption = "Lets AI apps such as Claude Code switch desktops, control Comms and Visor, and "
        + "change the Jetpack, Comms and Visor settings. Not these General settings. Stays on this Mac: no network."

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

/// One row per AI app, each showing the exact command first. Nothing changes another app's
/// config until Add or Remove is clicked. Greyed out while the MCP switch is off.
struct ConnectAIApps: View {
    let connections: MCPConnections
    let enabled: Bool

    var body: some View {
        let helper = connections.helper
        SettingsGroup(title: "Connect an AI app") {
            SettingsRow(title: "Claude Code", caption: caption(.claudeCode, "Adds Spacesuit for all your projects."),
                        code: command(.claudeCode)) {
                cliButtons(.claudeCode)
            }
            SettingsRow(title: "Codex", caption: caption(.codex, "Adds Spacesuit to ~/.codex/config.toml."),
                        code: command(.codex)) {
                cliButtons(.codex)
            }
            SettingsRow(title: "Claude Desktop",
                        caption: desktopCaption ?? "Paste this into its config file, then restart Claude. Other MCP apps take the same JSON.",
                        code: MCPClients.desktopJSON(helper: helper)) {
                Button("Copy JSON") { copy(MCPClients.desktopJSON(helper: helper)) }.controlSize(.small)
                Button("Open config file", action: openDesktopConfig).controlSize(.small)
            }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .overlay(alignment: .topTrailing) {
            if !enabled {
                Text("Turn on Allow AI agents to connect").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    .padding(.trailing, 4)
            }
        }
    }

    @State private var desktopCaption: String?

    private func command(_ client: MCPClient) -> String {
        MCPClients.commandLine(client.executable, client.addArguments(helper: connections.helper))
    }

    private func caption(_ client: MCPClient, _ normal: String) -> String {
        switch connections.status[client] {
        case .notFound?: "Spacesuit couldn't find it. Install it, or paste the command into Terminal."
        case .addedOtherPath(let path)?: "Added, but for another copy of Spacesuit (\(path)). Remove, then Add, to use this one."
        case .failed(let output)?: output
        default: normal
        }
    }

    @ViewBuilder private func cliButtons(_ client: MCPClient) -> some View {
        let status = connections.status[client]
        let busy = connections.busy.contains(client)
        Button("Copy") { copy(command(client)) }.controlSize(.small)
        if status?.isAdded == true {
            Button("Remove") { connections.perform(.remove, client) }.controlSize(.small).disabled(busy)
        } else {
            Button("Add") { connections.perform(.add, client) }.controlSize(.small)
                .disabled(busy || status == nil || status == .notFound)
        }
        statusLabel(status, busy: busy, client)
    }

    @ViewBuilder private func statusLabel(_ status: MCPClientStatus?, busy: Bool, _ client: MCPClient) -> some View {
        switch (busy, status) {
        case (true, _), (_, nil): StatusLabel(text: enabled ? "Checking…" : "Off", color: Theme.textTertiary)
        case (_, .added?): StatusLabel(text: "Added", color: Theme.on)
        case (_, .addedOtherPath?): StatusLabel(text: "Added", color: Theme.accent)
        case (_, .notAdded?): StatusLabel(text: "Not added", color: Theme.textTertiary)
        case (_, .notFound?): StatusLabel(text: "\(client.executable) not found", color: Theme.accent)
        case (_, .failed?): StatusLabel(text: "Failed", color: Theme.accent)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Opens Claude Desktop's config, or its folder when the file isn't there yet. Never edits it.
    private func openDesktopConfig() {
        let file = MCPClients.claudeDesktopConfig, folder = file.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
            NSWorkspace.shared.open(file)
            desktopCaption = nil
        } else if FileManager.default.fileExists(atPath: folder.path) {
            NSWorkspace.shared.open(folder)
            desktopCaption = "No config file yet: create claude_desktop_config.json in this folder and paste the JSON."
        } else {
            desktopCaption = "Claude Desktop isn't installed (no \(folder.path))."
        }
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
