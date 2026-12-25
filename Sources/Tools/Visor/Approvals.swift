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
    /// A picture's hash and the `stamp` its file had when it was read.
    private struct Hashed: Codable, Equatable { let stamp: [Int], hash: String }
    /// Hashes by path of the pictures read since launch, reused while the file's stamp stays the same,
    /// so listing the waiting pictures doesn't read every picture in the folder again.
    private var cache: [String: Hashed] = [:]
    /// The same from earlier launches, as in `hashesFile`. Good enough to list what's waiting, never to
    /// approve or show a picture: a wrong entry can't let one through. Any problem reading it: none.
    private lazy var saved = (try? Data(contentsOf: hashesFile))
        .flatMap { try? JSONDecoder().decode([String: Hashed].self, from: $0) } ?? [:]
    private var hashesFile: URL { file.deletingLastPathComponent().appendingPathComponent("Picture hashes.json") }

    init(file: URL = defaultFile) {
        self.file = file
        hashes = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    /// `reread`: an approval counts only if the file's contents, read now, still match it. For a picture about to be shown.
    func isApproved(_ url: URL, reread: Bool = false) -> Bool {
        hash(of: url, reread: reread).map(hashes.contains) ?? false
    }

    func approve(_ urls: [URL]) throws {
        let new = Set(urls.compactMap { hash(of: $0, useSaved: false) }).subtracting(hashes)
        guard !new.isEmpty else { return }
        hashes.formUnion(new)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(hashes.sorted()).write(to: file, options: .atomic)
    }

    /// Saves the hashes of `pictures`, the whole folder, for the next launch, and drops all others from the file.
    /// Failing only costs reading the pictures again.
    func saveHashes(of pictures: [URL]) {
        guard !pictures.isEmpty else { return } // maybe a disk or share that is away: keep its hashes
        let paths = Set(pictures.map(\.path))
        let new = saved.merging(cache) { $1 }.filter { paths.contains($0.key) }
        guard new != saved, let data = try? JSONEncoder().encode(new) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: hashesFile, options: .atomic)) != nil { saved = new }
    }

    private func hash(of url: URL, reread: Bool = false, useSaved: Bool = true) -> String? {
        guard let stamp = Self.stamp(of: url) else { return nil }
        // A picture known not to be approved is turned down without reading it again.
        if let hit = cache[url.path] ?? (useSaved ? saved[url.path] : nil), hit.stamp == stamp,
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
    /// shortcut: exFAT and FAT disks have no change date, so there a swap that keeps size and date is missed.
    private static func stamp(of url: URL) -> [Int]? {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
        return [Int(s.st_size), Int(s.st_ino), s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec,
                s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec]
    }
}
