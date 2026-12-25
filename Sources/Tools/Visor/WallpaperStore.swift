import Foundation

/// Reads and writes macOS's wallpaper settings file (undocumented format, macOS 14+).
///
/// The Wallpaper pane can only rotate a folder per Space, so each Space shows a different
/// picture. One image stored under AllSpacesAndDisplays, with no per-display or per-Space
/// overrides, makes every Space show the same picture.
enum WallpaperStore {
    static let file = userHome
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    /// The settings file as it was before Visor's first change, for restore().
    static let backup = userHome
        .appendingPathComponent("Library/Application Support/Spacesuit/Wallpaper Index backup.plist")

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic"]

    struct StoreError: LocalizedError {
        let errorDescription: String?
    }

    /// `store` changed so every Space and display shows `image`. Keeps other keys (e.g. screen saver).
    static func applying(_ image: URL, to store: [String: Any], now: Date = Date()) throws -> [String: Any] {
        let configuration = try PropertyListSerialization.data(
            fromPropertyList: ["type": "imageFile", "url": ["relative": image.absoluteString]],
            format: .binary, options: 0)
        let desktop: [String: Any] = [
            "Content": [
                "Choices": [[
                    "Configuration": configuration,
                    "Files": [Any](),
                    "Provider": "com.apple.wallpaper.choice.image",
                ]],
                "EncodedOptionValues": "$null",
                "Shuffle": "$null",
            ] as [String: Any],
            "LastSet": now,
            "LastUse": now,
        ]
        // macOS's own "nothing chosen" screen saver, as written on a fresh install.
        let defaultIdle: [String: Any] = [
            "Content": [
                "Choices": [["Configuration": Data(), "Files": [Any](), "Provider": "default"]],
                "EncodedOptionValues": "$null",
                "Shuffle": "$null",
            ] as [String: Any],
            "LastSet": now,
            "LastUse": now,
        ]
        var result = store
        for key in ["AllSpacesAndDisplays", "SystemDefault"] {
            var entry = store[key] as? [String: Any] ?? [:]
            // "linked" (fresh installs) keeps one "Linked" entry for desktop and screen saver.
            // "individual" needs an "Idle" entry, or WallpaperAgent rejects the whole file and
            // falls back to the default wallpaper. Keep the linked choice as the screen saver.
            let linked = entry.removeValue(forKey: "Linked")
            if entry["Idle"] == nil { entry["Idle"] = linked ?? defaultIdle }
            entry["Type"] = "individual"
            entry["Desktop"] = desktop
            result[key] = entry
        }
        result["Displays"] = [String: Any]()
        result["Spaces"] = [String: Any]()
        return result
    }

    /// Images in `folder`, sorted by name. Opens every picture in it.
    static func images(in folder: URL) -> [URL] {
        pictureFiles(in: folder).filter(looksLikeImage)
    }

    /// Files in `folder` named like a picture, sorted by name. Opens none: check `looksLikeImage` before using one.
    static func pictureFiles(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        return files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Whether `url` is a regular file (not a symlink or folder) that starts like a JPEG, PNG or HEIC.
    /// Reads the first bytes only: decoding a picture from a folder any app can write to would put
    /// a crafted image inside Spacesuit, which holds the Accessibility permission.
    static func looksLikeImage(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 12)) ?? Data())
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return true }                               // JPEG
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return true } // PNG
        // HEIC: an ISO media "ftyp" box at byte 4, then a HEIF brand.
        guard head.count == 12, Array(head[4..<8]) == Array("ftyp".utf8) else { return false }
        return ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"]
            .contains(String(decoding: head[8..<12], as: UTF8.self))
    }

    /// `files` in the order to try them for the next change: random, or by name from the one after `current`,
    /// wrapping around. `current` comes last, so it is shown again only if no other can be used.
    static func order(_ files: [URL], after current: URL?, shuffle: Bool) -> [URL] {
        guard let current, let i = files.firstIndex(of: current) else { return shuffle ? files.shuffled() : files }
        let others = files[(i + 1)...] + files[..<i]
        return (shuffle ? others.shuffled() : Array(others)) + [current]
    }

    /// The image `store` shows on all Spaces, if it holds one.
    static func currentImage(in store: [String: Any]) -> URL? {
        guard let desktop = (store["AllSpacesAndDisplays"] as? [String: Any])?["Desktop"] as? [String: Any],
              let choice = ((desktop["Content"] as? [String: Any])?["Choices"] as? [[String: Any]])?.first,
              let data = choice["Configuration"] as? Data,
              let config = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let relative = (config["url"] as? [String: Any])?["relative"] as? String
        else { return nil }
        return URL(string: relative)
    }

    /// The image currently shown on all Spaces, read from the settings file.
    static func currentImage() -> URL? {
        (try? readStore()).flatMap { currentImage(in: $0) }
    }

    static func readStore(_ file: URL = Self.file) throws -> [String: Any] {
        let data = try Data(contentsOf: file)
        guard let store = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw StoreError(errorDescription: "Unexpected format in \(file.path)")
        }
        return store
    }

    /// Shows `image` on every Space and display. Tests pass temp files and `restart: false`.
    static func set(_ image: URL, file: URL = Self.file, backup: URL = Self.backup, restart: Bool = true) throws {
        // applying() drops per-display and per-Space pictures; keep the user's own setup once.
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: backup)
        }
        let store = try readStore(file)
        let updated = try PropertyListSerialization.data(
            fromPropertyList: try applying(image, to: store), format: .binary, options: 0)
        try updated.write(to: file, options: .atomic)
        if restart { try restartAgent() }
    }

    /// Moves the backup back over the settings file. The next set() takes a fresh backup.
    static func restore(file: URL = Self.file, backup: URL = Self.backup, restart: Bool = true) throws {
        _ = try FileManager.default.replaceItemAt(file, withItemAt: backup)
        if restart { try restartAgent() }
    }

    // WallpaperAgent doesn't notice the file change; restarting it (launchd relaunches it) does.
    private static func restartAgent() throws {
        // The test build's store is a temp file (see Home.swift): restarting the real agent would only flash the desktop.
        if isTestBuild { return }
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["WallpaperAgent"]
        try killall.run()
        killall.waitUntilExit()
    }
}
