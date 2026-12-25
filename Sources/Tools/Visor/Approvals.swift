import CryptoKit
import Foundation

/// Pictures the user approved for rotation, by SHA-256 of their contents, so a file swapped in
/// under an approved name isn't used. This guards against accidents (a browser saving into the
/// folder, a script dropping files there), not against software running as the user, which
/// could edit this file too. Not thread-safe: Visor uses it only on its work queue.
final class Approvals {
    static let defaultFile = userHome
        .appendingPathComponent("Library/Application Support/Spacesuit/Approved pictures.json")

    let file: URL
    private var hashes: Set<String>
    /// Hashes by path, reused while size and modification date stay the same, so listing the
    /// waiting pictures doesn't read every picture in the folder again.
    /// shortcut: a swap that keeps both size and modification date is missed there; accidents don't do that.
    private var cache: [String: (size: Int, modified: Date, hash: String)] = [:]

    init(file: URL = defaultFile) {
        self.file = file
        hashes = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    /// `reread`: an approval counts only if the file's contents, read now, still match it. For a picture about to be shown.
    func isApproved(_ url: URL, reread: Bool = false) -> Bool {
        hash(of: url, reread: reread).map(hashes.contains) ?? false
    }

    func approve(_ urls: [URL]) throws {
        let new = Set(urls.compactMap { hash(of: $0) }).subtracting(hashes)
        guard !new.isEmpty else { return }
        hashes.formUnion(new)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(hashes.sorted()).write(to: file, options: .atomic)
    }

    private func hash(of url: URL, reread: Bool = false) -> String? {
        var url = url
        url.removeAllCachedResourceValues() // URLs cache them; the file may have changed since
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        // A picture known not to be approved is turned down without reading it again.
        if let hit = cache[url.path], hit.size == size, hit.modified == modified,
           !reread || !hashes.contains(hit.hash) { return hit.hash }
        // In 1 MB blocks: mapping the file takes twice as long if it isn't in the disk cache, bigger blocks take more memory.
        var sha = SHA256()
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            while try autoreleasepool(invoking: {
                let block = try handle.read(upToCount: 1 << 20) ?? Data()
                sha.update(data: block)
                return !block.isEmpty
            }) {}
        } catch { return nil }
        let hash = sha.finalize().map { String(format: "%02x", $0) }.joined()
        cache[url.path] = (size, modified, hash)
        return hash
    }
}
