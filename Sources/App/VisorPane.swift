import QuickLookThumbnailing
import SwiftUI

struct VisorPane: View {
    @Bindable var model: Visor
    @Environment(AppState.self) private var state
    /// "Custom" picked while the interval is still a preset, so the minutes field shows.
    @State private var customInterval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PaneHeader(title: "Visor",
                       subtitle: "Rotates your wallpaper and shows the same picture on every Space and display.",
                       isOn: $model.rotating) {
                ToolIcon(kind: .visor, size: 52)
            }

            NowShowing(model: model)

            if let error = model.error {
                Footnote(systemImage: "exclamationmark.triangle.fill", tint: Theme.accent, text: Text(error))
            }

            SettingsGroup(title: "Rotation") {
                SettingsRow(title: "Wallpapers folder") {
                    Text(model.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                    Button("Show in Finder", action: model.openFolder).controlSize(.small)
                    Button("Change…", action: chooseFolder).controlSize(.small)
                }
                SettingsRow(title: "Change picture every") {
                    if showsCustom {
                        TextField("", value: minutes, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 56)
                            .controlSize(.small)
                        Text("minutes").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                    Picker("", selection: intervalChoice) {
                        ForEach(Visor.intervals, id: \.0) { Text($0.1).tag($0.0) }
                        Divider()
                        Text("Custom").tag(-1.0)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                SettingsRow(title: "Shuffle order", caption: "Pick pictures at random instead of by name.") {
                    Switch(isOn: $model.shuffle)
                }
                SettingsRow(title: "Only use approved pictures",
                            caption: "Files that appear in the folder some other way wait for your approval.") {
                    Switch(isOn: Binding(get: { model.approvedOnly }, set: model.setApprovedOnly))
                }
                SettingsRow(title: "Add pictures", caption: "Copies pictures into your wallpapers folder and approves them.") {
                    Button("Add…", action: addPictures).controlSize(.small)
                }
                if FileManager.default.fileExists(atPath: WallpaperStore.backup.path) {
                    SettingsRow(title: "Previous wallpaper",
                                caption: "Puts back the pictures you had before Visor, per display and Space, and turns Visor off.") {
                        Button("Restore") { model.restore() }.controlSize(.small)
                    }
                }
            }

            if model.approvedOnly && !model.pending.isEmpty {
                PendingPictures(model: model)
            }

            WallhavenSection(model: model)

            Footnote(systemImage: "info.circle", text: Text(
                "macOS has no public API for one wallpaper across Spaces. Visor edits the wallpaper store directly, so a future macOS update may break it."))
        }
        // The folder may have changed in Finder or through a download.
        .task(id: state.folderChanges) { model.refreshPending() }
    }

    private func addPictures() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.jpeg, .png, .heic]
        panel.prompt = "Add"
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.folder
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url { model.choose(folder: url) }
    }
}

private struct NowShowing: View {
    let model: Visor
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 16) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Theme.tile
                }
            }
            .frame(width: 112, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 3) {
                SectionLabel(text: "Now showing")
                Text(model.current?.lastPathComponent ?? "Nothing set by Visor yet")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(details(now: context.date)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 8)
            Button(action: { model.next() }) {
                HStack(spacing: 8) {
                    Text("Next Wallpaper")
                    Text("⌘N").foregroundStyle(Theme.textTertiary)
                }
            }
            .keyboardShortcut("n")
            .searchTarget("Next Wallpaper")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
        .task(id: model.current) {
            guard let url = model.current else { thumbnail = nil; return }
            thumbnail = await loadThumbnail(url)
        }
    }

    private func details(now: Date) -> String {
        let counts = desktopAndDisplayCount()
        var parts = ["All \(counts.desktops) Spaces", "\(counts.displays) display\(counts.displays == 1 ? "" : "s")"]
        if let next = model.nextChange {
            let minutes = max(1, Int(next.timeIntervalSince(now) / 60))
            parts.append(minutes >= 120 ? "next in \(minutes / 60) h" : "next in \(minutes) min")
        } else {
            parts.append("rotation off")
        }
        return parts.joined(separator: " · ")
    }
}

/// Files that appeared in the folder outside Spacesuit: they don't rotate until approved.
private struct PendingPictures: View {
    let model: Visor

    var body: some View {
        SettingsGroup(title: "New pictures") {
            SettingsRow(title: "Waiting for approval",
                        caption: "These appeared in your wallpapers folder outside Spacesuit and don't rotate until you approve them.") {
                Button("Approve All") { model.approve(model.pending) }.controlSize(.small)
            }
            // A folder can hold thousands of new pictures, so only the rows near the visible part are made.
            // Dividers are overlays so that all rows are equally tall, which the lazy stack needs to know its
            // full height; the first one lands on the divider SettingsGroup already draws.
            LazyVStack(spacing: 1) {
                ForEach(model.pending, id: \.self) { picture in
                    PendingRow(picture: picture, model: model)
                        .overlay(alignment: .top) { Theme.rowDivider.frame(height: 1).offset(y: -1) }
                }
            }
        }
    }
}

private struct PendingRow: View {
    let picture: URL
    let model: Visor
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Theme.tile
                }
            }
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(picture.lastPathComponent).font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Button("Move to Trash") { model.trash([picture]) }.controlSize(.small)
            Button("Approve") { model.approve([picture]) }.controlSize(.small)
        }
        .padding(.vertical, 8)
        .task(id: picture) { thumbnail = await loadThumbnail(picture, size: 128) }
    }
}

/// Wallhaven downloads: off by default. While off it shows a drawn sample of the feature
/// (no real pictures, so no network); turning it on asks the user to accept wallhaven's terms first.
private struct WallhavenSection: View {
    @Bindable var model: Visor
    @Environment(\.openWindow) private var openWindow
    @State private var askingConsent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsGroup(title: "Download from Wallhaven") {
                SettingsRow(title: "Wallhaven downloads",
                            caption: model.wallhaven
                                ? "Search safe-for-work pictures on wallhaven.cc and save them to your wallpapers folder."
                                : "Off. Spacesuit doesn't contact wallhaven.cc until you turn this on.") {
                    Switch(isOn: Binding(get: { model.wallhaven },
                                         set: { if $0 { askingConsent = true } else { model.wallhaven = false } }))
                }
                if model.wallhaven {
                    SettingsRow(title: "Browse Wallhaven", caption: "Opens a window to search, preview and download.") {
                        Button("Browse…") { openWindow(id: WallhavenBrowser.windowID) }.controlSize(.small)
                    }
                }
            }
            if model.wallhaven {
                WallhavenStrip()
                Footnote(systemImage: "globe", text: Text(
                    "Pictures come from wallhaven.cc and belong to their creators. Its [Terms of Service](https://wallhaven.cc/terms) and [Privacy Policy](https://wallhaven.cc/privacy-policy) apply."))
            } else {
                WallhavenSample()
            }
        }
        .sheet(isPresented: $askingConsent) {
            WallhavenConsent { model.wallhaven = true }
        }
    }
}

/// A taste of this month's wallhaven top list. The browser lives in its own window:
/// an endless list here would bury everything below it.
private struct WallhavenStrip: View {
    @State private var feed = WallhavenFeed()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !feed.results.isEmpty {
                SectionLabel(text: "Top this month").padding(.horizontal, 4)
                WallhavenGrid(results: Array(feed.results.prefix(10)), thumbnails: feed.thumbnails,
                              columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5))
            } else if feed.searching {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
            if let error = feed.error {
                Footnote(systemImage: "exclamationmark.triangle.fill", tint: Theme.accent, text: Text(error))
            }
        }
        #if !SNAPSHOT // snapshots must not depend on the network
        .task { if feed.results.isEmpty { feed.search() } }
        #endif
    }
}

/// What the feature looks like, drawn here: gradients stand in for wallpapers.
private struct WallhavenSample: View {
    private static let tiles: [([Color], String)] = [
        ([Color(red: 0.16, green: 0.22, blue: 0.40), Color(red: 0.95, green: 0.64, blue: 0.45)], "3840 × 2160"),
        ([Color(red: 0.05, green: 0.30, blue: 0.45), Color(red: 0.35, green: 0.80, blue: 0.80)], "5120 × 2880"),
        ([Color(red: 0.10, green: 0.28, blue: 0.18), Color(red: 0.60, green: 0.75, blue: 0.40)], "3840 × 2400"),
        ([Color(red: 0.55, green: 0.35, blue: 0.25), Color(red: 0.98, green: 0.85, blue: 0.62)], "6016 × 3384"),
        ([Color(red: 0.08, green: 0.06, blue: 0.20), Color(red: 0.55, green: 0.30, blue: 0.70)], "3456 × 2234"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Preview").padding(.horizontal, 4)
            HStack(spacing: 10) {
                ForEach(Self.tiles, id: \.1) { colors, resolution in
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(maxWidth: .infinity).frame(height: 90)
                        .overlay(alignment: .bottomLeading) {
                            Text(resolution).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.black.opacity(0.45))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
            }
            .opacity(0.75)
            .accessibilityHidden(true)
            Footnote(systemImage: "sparkles", text: Text(
                "Turn on Wallhaven downloads to browse this month's top pictures, search by tag, preview any picture and add it to your rotation."))
        }
    }
}

/// Shown before Wallhaven downloads turn on: what changes, and whose terms apply.
private struct WallhavenConsent: View {
    let agree: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ToolIcon(kind: .visor, size: 40)
                Text("Turn on Wallhaven downloads?").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            VStack(alignment: .leading, spacing: 10) {
                point("network", "Spacesuit will connect to wallhaven.cc, a third-party website, when you open Visor or the Wallhaven window. Like any website, it sees your IP address.")
                point("checkmark.shield", "Only safe-for-work pictures are shown. Spacesuit saves a picture only when you press Download.")
                point("doc.text", "wallhaven.cc's Terms of Service and Privacy Policy apply. Its Privacy Policy allows only people aged 18 or older to use the service.")
                point("power", "Turn it off here any time: Spacesuit stops contacting wallhaven.cc and deletes its cached previews.")
            }
            HStack(spacing: 14) {
                Link("Terms of Service", destination: URL(string: "https://wallhaven.cc/terms")!)
                Link("Privacy Policy", destination: URL(string: "https://wallhaven.cc/privacy-policy")!)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Agree and Turn On") { agree(); dismiss() }.keyboardShortcut(.defaultAction)
            }
            .font(.system(size: 13))
        }
        .padding(24)
        .frame(width: 520)
    }

    private func point(_ systemImage: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(Theme.accent).frame(width: 18)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small thumbnail, made by QuickLook in its own process: the image file comes from a folder
/// any app can write to, and decoding it here would put a crafted image inside Spacesuit,
/// which holds the Accessibility permission.
/// `cancels`: give up when the task is cancelled. QuickLook draws a few at a time, so Wallhaven tiles
/// scrolled past must not keep the visible ones waiting.
func loadThumbnail(_ url: URL, size: CGFloat = 168, cancels: Bool = false) async -> NSImage? {
    guard url.isFileURL, !(cancels && Task.isCancelled) else { return nil }
    let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                               scale: 2, representationTypes: .thumbnail)
    return await withTaskCancellationHandler {
        try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    } onCancel: {
        if cancels { QLThumbnailGenerator.shared.cancel(request) }
    }
}

extension VisorPane {
    private var showsCustom: Bool { customInterval || !Visor.intervals.contains { $0.0 == model.interval } }

    /// A preset's interval, or -1 for "Custom".
    private var intervalChoice: Binding<TimeInterval> {
        Binding(get: { showsCustom ? -1 : model.interval }) { choice in
            customInterval = choice == -1
            if choice != -1 { model.interval = choice }
        }
    }

    /// The custom interval in whole minutes, kept between a minute and a week.
    private var minutes: Binding<Int> {
        Binding(get: { Int((model.interval / 60).rounded()) }) { minutes in
            let range = Visor.intervalRange
            model.interval = min(max(TimeInterval(minutes) * 60, range.lowerBound), range.upperBound)
        }
    }
}
