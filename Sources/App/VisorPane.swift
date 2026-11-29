import QuickLookThumbnailing
import SwiftUI

struct VisorPane: View {
    @Bindable var model: Visor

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
                    Button("Change…", action: chooseFolder).controlSize(.small)
                }
                SettingsRow(title: "Change picture every") {
                    Picker("", selection: $model.interval) {
                        ForEach(Visor.intervals, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
                SettingsRow(title: "Shuffle order", caption: "Pick pictures at random instead of by name.") {
                    Switch(isOn: $model.shuffle)
                }
                if FileManager.default.fileExists(atPath: WallpaperStore.backup.path) {
                    SettingsRow(title: "Previous wallpaper",
                                caption: "Puts back the pictures you had before Visor, per display and Space, and turns Visor off.") {
                        Button("Restore", action: model.restore).controlSize(.small)
                    }
                }
            }

            Footnote(systemImage: "info.circle", text: Text(
                "macOS has no public API for one wallpaper across Spaces. Visor edits the wallpaper store directly, so a future macOS update may break it."))
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.folder
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url { model.folder = url }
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
            Button(action: model.next) {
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

/// A small thumbnail, made by QuickLook in its own process: the image file comes from a folder
/// any app can write to, and decoding it here would put a crafted image inside Spacesuit,
/// which holds the Accessibility permission.
private func loadThumbnail(_ url: URL) async -> NSImage? {
    guard url.isFileURL else { return nil }
    let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 168, height: 168),
                                               scale: 2, representationTypes: .thumbnail)
    return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
}
