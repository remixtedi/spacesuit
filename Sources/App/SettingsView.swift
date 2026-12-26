import SwiftUI

/// The settings window: sidebar with search on the left, the selected pane on the right.
struct SettingsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 232)
                .background(Theme.sidebarBackground)
            Theme.hairline.frame(width: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        switch state.pane {
                        case .jetpack: JetpackPane(model: state.jetpack)
                        case .visor: VisorPane(model: state.visor)
                        case .comms: CommsPane(model: state.comms)
                        case .general: GeneralPane()
                        case .about: AboutPane()
                        }
                    }
                    .padding(EdgeInsets(top: 44, leading: 40, bottom: 32, trailing: 40))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Theme.windowBackground)
                .onChange(of: state.highlight) { _, id in
                    guard let id else { return }
                    // Next turn, so a pane that just switched is laid out before scrolling.
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        guard state.highlight == id else { return } // another result was picked since
                        withAnimation(.easeOut(duration: 0.6)) { state.highlight = nil }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 600)
        .onAppear {
            state.openWindow = openWindow
            // Settings closes back to the menu bar, so only the close button makes sense.
            DispatchQueue.main.async {
                let window = NSApp.windows.first { $0.identifier?.rawValue.contains(AppState.settingsWindowID) == true }
                window?.standardWindowButton(.miniaturizeButton)?.isHidden = true
                window?.standardWindowButton(.zoomButton)?.isHidden = true
            }
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            searchField
                .padding(.top, 40) // clears the traffic lights

            if query.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    SectionLabel(text: "Tools").padding(EdgeInsets(top: 4, leading: 8, bottom: 6, trailing: 8))
                    toolRow(.jetpack)
                    toolRow(.visor)
                    toolRow(.comms)
                }
            } else {
                searchResults
            }

            Spacer(minLength: 0)

            if let version = state.updates.available { updateCard(version) }

            VStack(spacing: 2) {
                SidebarRow(selected: state.pane == .general, title: "General") {
                    state.pane = .general
                } icon: { selected in
                    Image(systemName: "gearshape").foregroundStyle(selected ? .white : Theme.textSecondary)
                } trailing: { _ in EmptyView() }
                SidebarRow(selected: state.pane == .about, title: "About Spacesuit") {
                    state.pane = .about
                } icon: { selected in
                    Image(systemName: "info.circle").foregroundStyle(selected ? .white : Theme.textSecondary)
                } trailing: { selected in
                    Text(appVersion).font(.system(size: 11))
                        .foregroundStyle(selected ? .white.opacity(0.8) : Theme.textTertiary)
                }
            }
            .padding(.top, 10)
            .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 12))
        .background {
            // ⌘F focuses search.
            Button("") { searchFocused = true }.keyboardShortcut("f").opacity(0)
        }
    }

    /// In the sidebar, so it shows on every page.
    private func updateCard(_ version: String) -> some View {
        Button(action: state.installUpdate) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.updates.installing ? "Updating…" : "Update to \(version)")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text("A new version is available").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.bannerBackground))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.bannerBorder) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.updates.installing)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onKeyPress(.escape) { query = ""; return .handled }
            if query.isEmpty {
                Text("⌘F").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            } else {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(searchFocused ? Theme.windowBackground : Theme.fieldBackground))
        .overlay {
            if searchFocused {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.accent)
                RoundedRectangle(cornerRadius: 7).inset(by: -3).strokeBorder(Theme.accent.opacity(0.2), lineWidth: 3)
            }
        }
    }

    private func toolRow(_ pane: Pane) -> some View {
        let (kind, title, subtitle): (ToolKind, String, String) = switch pane {
        case .visor: (.visor, "Visor", "Wallpaper rotation")
        case .comms: (.comms, "Comms", "AirPods sound and mic")
        default: (.jetpack, "Jetpack", "Desktop switching")
        }
        return SidebarRow(selected: state.pane == pane, title: title, subtitle: subtitle) {
            state.pane = pane
        } icon: { selected in
            ToolIcon(kind: kind, inverted: selected)
        } trailing: { selected in
            if let color = statusColor(pane) {
                Circle().fill(selected ? .white : color).frame(width: 6, height: 6)
            }
        }
    }

    /// Green when working, orange when on but blocked (permission), nothing when off.
    private func statusColor(_ pane: Pane) -> Color? {
        switch pane {
        case .jetpack:
            let hop = state.jetpack
            return hop.running ? Theme.on : (hop.enabled ? Theme.accent : nil)
        case .visor:
            return state.visor.rotating ? Theme.on : nil
        case .comms:
            let comms = state.comms
            guard comms.isEnabled else { return nil }
            if case .blockedByBluetoothHID = comms.state { return Theme.accent }
            return comms.state.isActivelyEngaged ? Theme.on : Theme.textTertiary
        default:
            return nil
        }
    }

    // MARK: Search

    @ViewBuilder private var searchResults: some View {
        let tools = SearchIndex.tools.filter { $0.matches(query) }
        let settings = SearchIndex.settings.filter { $0.matches(query) }
        if !tools.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(text: "Tools").padding(EdgeInsets(top: 4, leading: 8, bottom: 6, trailing: 8))
                ForEach(tools) { toolRow($0.pane) }
            }
        }
        if !settings.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(text: "Settings").padding(EdgeInsets(top: 4, leading: 8, bottom: 6, trailing: 8))
                ForEach(settings) { item in
                    Button { state.reveal(item.title, in: item.pane) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(highlighted(item.title)).font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                            Text(item.location).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                        .padding(.leading, 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if tools.isEmpty && settings.isEmpty {
            Text("No results for “\(query)”").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 8)
        }
    }

    private func highlighted(_ title: String) -> AttributedString {
        var text = AttributedString(title)
        if let range = text.range(of: query.trimmingCharacters(in: .whitespaces), options: .caseInsensitive) {
            text[range].font = .system(size: 13, weight: .bold)
        }
        return text
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

private struct SidebarRow<Icon: View, Trailing: View>: View {
    let selected: Bool
    let title: String
    var subtitle: String? = nil // plain-words line under a tool's made-up name
    let action: () -> Void
    @ViewBuilder let icon: (Bool) -> Icon
    @ViewBuilder let trailing: (Bool) -> Trailing

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon(selected).frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? .white : Theme.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(selected ? .white.opacity(0.8) : Theme.textSecondary)
                    }
                }
                Spacer(minLength: 4)
                trailing(selected)
            }
            .padding(.horizontal, 8)
            .frame(height: subtitle == nil ? 30 : 40)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Search index

struct SearchItem: Identifiable {
    let title: String
    let location: String
    let pane: Pane
    var keywords = ""
    var id: String { location + title }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && (title + " " + keywords).localizedCaseInsensitiveContains(q)
    }
}

enum SearchIndex {
    static let tools = [
        SearchItem(title: "Jetpack", location: "", pane: .jetpack,
                   keywords: "desktop switching space instant animation"),
        SearchItem(title: "Visor", location: "", pane: .visor,
                   keywords: "wallpaper rotation background picture rotate"),
        SearchItem(title: "Comms", location: "", pane: .comms,
                   keywords: "airpods microphone mic high stereo 48 khz dictation bluetooth audio headset"),
    ]

    // Each title must match the SettingsRow title (or searchTarget id) it points at.
    static let settings = [
        SearchItem(title: "Keyboard", location: "Jetpack › Switch with", pane: .jetpack, keywords: "ctrl control arrow shortcut"),
        SearchItem(title: "Three-finger swipe", location: "Jetpack › Switch with", pane: .jetpack, keywords: "trackpad gesture"),
        SearchItem(title: "Transition speed", location: "Jetpack › Switch with", pane: .jetpack, keywords: "animation slide fast instant"),
        SearchItem(title: "Follow apps to their desktop", location: "Jetpack › Behavior", pane: .jetpack, keywords: "cmd tab command app switcher dock"),
        SearchItem(title: "Stay on empty desktops", location: "Jetpack › Behavior", pane: .jetpack),
        SearchItem(title: "Turn off animated macOS shortcuts", location: "Jetpack › Behavior", pane: .jetpack),
        SearchItem(title: "Next Wallpaper", location: "Visor › Now showing", pane: .visor),
        SearchItem(title: "Wallpapers folder", location: "Visor › Rotation", pane: .visor),
        SearchItem(title: "Change picture every", location: "Visor › Rotation", pane: .visor, keywords: "interval minutes"),
        SearchItem(title: "Shuffle order", location: "Visor › Rotation", pane: .visor, keywords: "random"),
        SearchItem(title: "Only use approved pictures", location: "Visor › Rotation", pane: .visor,
                   keywords: "approve allow trust new unknown files safe"),
        SearchItem(title: "Add pictures", location: "Visor › Rotation", pane: .visor, keywords: "import copy images files"),
        SearchItem(title: "Wallhaven downloads", location: "Visor › Download from Wallhaven", pane: .visor,
                   keywords: "download search online internet images pictures"),
        SearchItem(title: "Preset", location: "Comms › Mode", pane: .comms, keywords: "balanced always ready battery saver"),
        SearchItem(title: "Instant Mic", location: "Comms › Mode", pane: .comms, keywords: "microphone dictation prewarm warm"),
        SearchItem(title: "Pause when idle", location: "Comms › Mode", pane: .comms, keywords: "idle timeout battery"),
        SearchItem(title: "Keep active while playing", location: "Comms › Mode", pane: .comms, keywords: "music audio"),
        SearchItem(title: "Turn on when AirPods connect", location: "Comms › Startup", pane: .comms, keywords: "auto enable connect"),
        SearchItem(title: "Pause on sleep", location: "Comms › Options", pane: .comms),
        SearchItem(title: "Pause on screen lock", location: "Comms › Options", pane: .comms),
        SearchItem(title: "Setup guide", location: "Comms › Help", pane: .comms, keywords: "onboarding welcome tour"),
        SearchItem(title: "Event log", location: "Comms › Help", pane: .comms, keywords: "diagnostics debug copy"),
        SearchItem(title: "Open at login", location: "General › App", pane: .general, keywords: "startup launch"),
        SearchItem(title: "Show in menu bar", location: "General › App", pane: .general, keywords: "icon"),
        SearchItem(title: "Check for updates", location: "General › App", pane: .general, keywords: "update upgrade version new release github network internet"),
        SearchItem(title: "Appearance", location: "General › App", pane: .general, keywords: "dark light mode theme"),
        SearchItem(title: "Accessibility", location: "General › Permissions", pane: .general, keywords: "permission privacy"),
        SearchItem(title: "Notifications", location: "General › Permissions", pane: .general, keywords: "permission alert banner update"),
        SearchItem(title: "Wallpaper settings file", location: "General › Permissions", pane: .general),
        SearchItem(title: "Microphone", location: "General › Permissions", pane: .general, keywords: "permission privacy mic"),
        SearchItem(title: "Allow AI agents (MCP)", location: "General › AI agents", pane: .general,
                   keywords: "mcp claude agent automation model context protocol"),
        SearchItem(title: "Claude Code", location: "General › Connect an AI app", pane: .general,
                   keywords: "mcp connect add agent command terminal"),
        SearchItem(title: "Codex", location: "General › Connect an AI app", pane: .general,
                   keywords: "mcp connect add agent openai command terminal"),
        SearchItem(title: "Claude Desktop", location: "General › Connect an AI app", pane: .general,
                   keywords: "mcp connect json config agent"),
        SearchItem(title: "Share anonymous usage count", location: "General › Privacy", pane: .general,
                   keywords: "telemetry analytics statistics network internet"),
    ]
}
