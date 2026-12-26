import Foundation

/// What changed in each version, from the CHANGELOG.md inside the app.
struct ReleaseNotes: Identifiable, Equatable {
    let version: String
    /// One per change, in Markdown.
    let changes: [String]
    var id: String { version }

    static let lastVersionKey = "update.lastVersion"

    static let all = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(parse) ?? []

    /// A "## 1.2.3" line starts a version and "- " a change; anything else is for people reading the file.
    static func parse(_ text: String) -> [ReleaseNotes] {
        text.components(separatedBy: "\n## ").dropFirst().map { section in
            let lines = section.components(separatedBy: "\n")
            return ReleaseNotes(version: lines[0].trimmingCharacters(in: .whitespaces),
                                changes: lines.dropFirst().filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) })
        }
    }

    /// True on the first launch of a version that replaced another. Remembers the version, so it is true once.
    static func isFirstLaunchAfterUpdate(to version: String, defaults: UserDefaults = .standard) -> Bool {
        let last = defaults.string(forKey: lastVersionKey)
        defaults.set(version, forKey: lastVersionKey)
        // 0.1.0 didn't keep its version, but a copy that has sent a usage signal isn't a new install.
        return last.map { $0 != version } ?? (defaults.string(forKey: Usage.lastSentKey) != nil)
    }
}
