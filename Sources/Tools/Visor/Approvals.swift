import CryptoKit
import Foundation

/// Pictures the user approved for rotation, by SHA-256 of their contents, so a file swapped in
/// under an approved name isn't used. This guards against accidents (a browser saving into the
/// folder, a script dropping files there), not against software running as the user, which
/// could edit this file too. Not thread-safe: Visor uses it only on its work queue.
final class Approvals {
    static let defaultFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Spacesuit/Approved pictures.json")

    let file: URL
    private var hashes: Set<String>
    /// Hashes by path, reused while size and modification date stay the same, so a rotation
    /// doesn't read every picture in the folder again.
    /// shortcut: a swap that keeps both size and modification date is missed; accidents don't do that.
    private var cache: [String: (size: Int, modified: Date, hash: String)] = [:]

    init(file: URL = defaultFile) {
        self.file = file
        hashes = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    func isApproved(_ url: URL) -> Bool {
        hash(of: url).map(hashes.contains) ?? false
    }

    func approve(_ urls: [URL]) throws {
        let new = Set(urls.compactMap(hash(of:))).subtracting(hashes)
        guard !new.isEmpty else { return }
        hashes.formUnion(new)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(hashes.sorted()).write(to: file, options: .atomic)
    }

    private func hash(of url: URL) -> String? {
        var url = url
        url.removeAllCachedResourceValues() // URLs cache them; the file may have changed since
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        if let hit = cache[url.path], hit.size == size, hit.modified == modified { return hit.hash }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        cache[url.path] = (size, modified, hash)
        return hash
    }
}
