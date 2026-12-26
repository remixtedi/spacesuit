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
    /// Approved, but not in `file` yet.
    private var unsaved = false
    /// A picture's hash and the `stamp` its file had when it was read.
    private struct Hashed: Codable, Equatable { let stamp: [Int], hash: String }
    /// Hashes by path of the pictures read since launch, reused while the file's stamp stays the same,
    /// so listing the waiting pictures doesn't read every picture in the folder again.
    private var cache: [String: Hashed] = [:]
    /// The same from earlier launches, as they were in `hashesFile`. Used only by `seemsApproved`, so a wrong
    /// one can't approve or show a picture. Any problem reading the file: none.
    private lazy var saved = (try? Data(contentsOf: hashesFile))
        .flatMap { try? JSONDecoder().decode([String: Hashed].self, from: $0) } ?? [:]
    /// What `hashesFile` holds now.
    private lazy var written = saved
    private var hashesFile: URL { file.deletingLastPathComponent().appendingPathComponent("Picture hashes.json") }

    init(file: URL = defaultFile) {
        self.file = file
        hashes = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    /// `reread`: an approval counts only if the file's contents, read now, still match it. For a picture about to be shown.
    func isApproved(_ url: URL, reread: Bool = false) -> Bool {
        hash(of: url, reread: reread).map(hashes.contains) ?? false
    }

    /// Whether the hash known for `url` is approved, without reading the picture, or nil if none is known.
    /// Only for the waiting list: the hash may come from the file earlier launches saved.
    func seemsApproved(_ url: URL) -> Bool? {
        guard let hit = cache[url.path] ?? saved[url.path], hit.stamp == Self.stamp(of: url) else { return nil }
        return hashes.contains(hit.hash)
    }

    /// Whether approving `url` needn't read it.
    func wasRead(_ url: URL) -> Bool {
        cache[url.path].map { $0.stamp == Self.stamp(of: url) } ?? false
    }

    func approve(_ urls: [URL]) throws {
        urls.forEach(approveUntilQuit)
        guard unsaved else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(hashes.sorted()).write(to: file, options: .atomic)
        unsaved = false
    }

    /// Counts at once, but isn't written to `file` before the next `approve`.
    func approveUntilQuit(_ url: URL) {
        // Skips what is approved already, so approving a whole folder again needn't read it.
        guard seemsApproved(url) != true, let hash = hash(of: url) else { return }
        if hashes.insert(hash).inserted { unsaved = true }
    }

    /// Saves the hashes of `pictures`, the whole folder, for the next launch, and drops all others from the file.
    /// Failing only costs reading the pictures again.
    func saveHashes(of pictures: [URL]) {
        guard let first = pictures.first else { return } // maybe a disk that is away: keep its hashes
        // Other disks may keep no change date (exFAT) or only whole seconds (HFS+), and miss a swap.
        guard (try? first.resourceValues(forKeys: [.volumeTypeNameKey]))?.volumeTypeName == "apfs" else { return forgetHashes() }
        let new = Dictionary(pictures.compactMap { url in (cache[url.path] ?? saved[url.path]).map { (url.path, $0) } }) { $1 }
        guard new != written, let data = try? JSONEncoder().encode(new) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: hashesFile, options: .atomic)) != nil { written = new }
    }

    /// Deletes the saved hashes, which also hold the pictures' paths.
    func forgetHashes() {
        try? FileManager.default.removeItem(at: hashesFile)
        written = [:]
    }

    private func hash(of url: URL, reread: Bool = false) -> String? {
        guard let stamp = Self.stamp(of: url) else { return nil }
        // A picture known not to be approved is turned down without reading it again.
        if let hit = cache[url.path], hit.stamp == stamp,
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
        cache[url.path] = Hashed(stamp: stamp, hash: hash)
        return hash
    }

    /// Changes whenever the file does: a program can set the modification date back, but not the change date.
    /// nil if it isn't a regular file (reading a link or pipe could go anywhere, or never end).
    private static func stamp(of url: URL) -> [Int]? {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
        return [Int(s.st_size), Int(s.st_ino), s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec,
                s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec]
    }
}
