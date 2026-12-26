import Foundation

/// Search and download from wallhaven.cc (https://wallhaven.cc/help/api) as a guest:
/// no API key, so safe-for-work results only. Guests get 45 API calls a minute.
/// Off until the user agrees to wallhaven's terms; while off, nothing here touches the network.
enum Wallhaven {
    static let api = URL(string: "https://wallhaven.cc/api/v1/search")!

    static let enabledKey = "visor.wallhaven"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static let off = WallhavenError(errorDescription: "Wallhaven is turned off.")

    /// No cookies, cache or credentials, even in memory: wallhaven can't recognize the Mac
    /// between requests beyond its IP address. (An open page or window does keep the thumbnails it
    /// fetched, see WallhavenFeed.thumbnails; they only save requests and add nothing to one.)
    static let configuration: URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return configuration
    }()
    private static let session = URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)

    /// Largest response accepted, in bytes: a hostile server can't fill the disk or memory.
    static let searchLimit = 2_000_000, thumbnailLimit = 5_000_000, imageLimit = 100_000_000
    static let tooLarge = WallhavenError(errorDescription: "Wallhaven sent a file that is too large.")

    /// Refuses a redirect off wallhaven before it is followed, so no other host is contacted.
    final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url.map(Wallhaven.trusted) == true ? request : nil
        }
    }

    /// Stops every request in flight; used when the user turns Wallhaven off.
    static func cancelAll() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    static let sortings: [(String, String)] = [
        ("relevance", "Relevance"), ("toplist", "Top this month"), ("favorites", "Most favorited"),
        ("views", "Most viewed"), ("date_added", "Newest"), ("random", "Random"),
    ]

    struct Wallpaper: Decodable, Identifiable, Hashable {
        let id: String
        let path: URL
        let resolution: String
        let file_size: Int
        let thumbs: Thumbs

        struct Thumbs: Decodable, Hashable { let small: URL; let large: URL }
    }

    struct Page: Decodable {
        let data: [Wallpaper]
        let meta: Meta

        struct Meta: Decodable {
            let current_page: Int
            let last_page: Int
            let seed: String?
        }
    }

    struct WallhavenError: LocalizedError {
        let errorDescription: String?
    }

    /// `atleast` is a minimum size such as "3024x1964". `seed` keeps random pages from repeating.
    static func searchURL(query: String, sorting: String, page: Int = 1,
                          atleast: String? = nil, seed: String? = nil) -> URL {
        var items = [
            URLQueryItem(name: "q", value: query.trimmingCharacters(in: .whitespaces)),
            URLQueryItem(name: "categories", value: "111"),
            URLQueryItem(name: "purity", value: "100"), // sfw: anything more needs an API key
            URLQueryItem(name: "sorting", value: sorting),
            URLQueryItem(name: "page", value: String(page)),
        ]
        if let atleast { items.append(URLQueryItem(name: "atleast", value: atleast)) }
        if let seed { items.append(URLQueryItem(name: "seed", value: seed)) }
        var components = URLComponents(url: api, resolvingAgainstBaseURL: false)!
        components.queryItems = items
        return components.url!
    }

    static func search(query: String, sorting: String, page: Int = 1,
                       atleast: String? = nil, seed: String? = nil) async throws -> Page {
        let url = searchURL(query: query, sorting: sorting, page: page, atleast: atleast, seed: seed)
        let (data, _) = try await get(url, limit: searchLimit)
        return try JSONDecoder().decode(Page.self, from: data)
    }

    /// Where `wallpaper` goes in `folder`, or nil if the API sent something that isn't a
    /// wallhaven image (the id becomes a file name, the path is fetched).
    static func destination(for wallpaper: Wallpaper, in folder: URL) -> URL? {
        let ext = wallpaper.path.pathExtension.lowercased()
        guard trusted(wallpaper.path), ["jpg", "jpeg", "png"].contains(ext),
              !wallpaper.id.isEmpty, wallpaper.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return nil }
        return folder.appendingPathComponent("wallhaven-\(wallpaper.id).\(ext)")
    }

    /// Copies the full image into `folder` (Visor's rotation folder), fetching it unless
    /// a preview already did, and returns the new file.
    static func download(_ wallpaper: Wallpaper, to folder: URL) async throws -> URL {
        guard let target = destination(for: wallpaper, in: folder) else { throw unexpected }
        let source = try await preview(wallpaper)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: target)
        return target
    }

    /// The full image in the cache, for the preview window and download().
    static func preview(_ wallpaper: Wallpaper) async throws -> URL {
        guard let name = destination(for: wallpaper, in: cache)?.lastPathComponent else { throw unexpected }
        return try await cached(wallpaper.path, as: name, limit: imageLimit)
    }

    /// A preview cropped to 3:2: small is 300 px wide, large 432 px.
    static func thumbnail(_ wallpaper: Wallpaper, large: Bool = false) async throws -> URL {
        guard destination(for: wallpaper, in: cache) != nil else { throw unexpected }
        return try await cached(large ? wallpaper.thumbs.large : wallpaper.thumbs.small,
                                as: thumbnailName(wallpaper, large: large), limit: thumbnailLimit)
    }

    /// The same preview as bytes, never written to disk here: a tile keeps them while its page or window is open.
    static func thumbnailData(_ wallpaper: Wallpaper, large: Bool) async throws -> Data {
        guard destination(for: wallpaper, in: cache) != nil else { throw unexpected }
        return try await image(large ? wallpaper.thumbs.large : wallpaper.thumbs.small, limit: thumbnailLimit)
    }

    /// Writes a tile's thumbnail to a file of its own for QuickLook, so no other tile or preview of the
    /// same picture can delete it mid-draw. The caller deletes it once drawn. Async to stay off the main thread.
    static func drawable(_ thumbnail: Data) async throws -> URL {
        let file = cache.appendingPathComponent("\(UUID().uuidString).jpg")
        try write(thumbnail, to: file)
        return file
    }

    /// Deletes what the preview window cached for `wallpaper`: the full picture and the large preview.
    /// Thumbnails are already gone: tiles and previews delete them once drawn.
    static func discardPreview(_ wallpaper: Wallpaper) {
        guard let full = destination(for: wallpaper, in: cache) else { return }
        try? FileManager.default.removeItem(at: full)
        try? FileManager.default.removeItem(at: cache.appendingPathComponent(thumbnailName(wallpaper, large: true)))
    }

    /// Always .jpg (wallhaven thumbnails are JPEGs): an extension taken from the API could
    /// steer QuickLook to a different parser.
    private static func thumbnailName(_ wallpaper: Wallpaper, large: Bool) -> String {
        "\(wallpaper.id)-\(large ? "lg" : "small").jpg"
    }

    /// Downloaded images wait here so QuickLook can draw them outside the app.
    /// In the temporary folder, so macOS clears out previews nobody saved.
    static let cache = FileManager.default.temporaryDirectory
        .appendingPathComponent("Spacesuit-Wallhaven", isDirectory: true)

    private static let unexpected = WallhavenError(errorDescription: "Wallhaven sent an unexpected image address.")

    private static func cached(_ url: URL, as name: String, limit: Int) async throws -> URL {
        let target = cache.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: target.path) { try await fetch(url, to: target, limit: limit) }
        return target
    }

    /// The picture's page, built from the checked id: the API's own "url" is never opened.
    static func page(for wallpaper: Wallpaper) -> URL? {
        destination(for: wallpaper, in: cache) == nil ? nil : URL(string: "https://wallhaven.cc/w/\(wallpaper.id)")
    }

    static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "wallhaven.cc" || host.hasSuffix(".wallhaven.cc")
    }

    private static func fetch(_ url: URL, to target: URL, limit: Int) async throws {
        try write(try await image(url, limit: limit), to: target)
    }

    private static func image(_ url: URL, limit: Int) async throws -> Data {
        let (data, response) = try await get(url, limit: limit)
        guard response.mimeType?.hasPrefix("image/") == true else {
            throw WallhavenError(errorDescription: "Wallhaven didn't send an image.")
        }
        return data
    }

    private static func write(_ data: Data, to target: URL) throws {
        guard enabled else { throw off } // turned off mid-request: don't recreate the deleted cache
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
        // Turned off while writing: the cache was deleted before this file landed.
        if !enabled { try? FileManager.default.removeItem(at: cache); throw off }
    }

    /// Collects one response in the blocks URLSession delivers: reading it byte by byte costs 20 times the CPU.
    /// URLSession calls it on one serial queue. Only the first `finish` counts, and it also cancels the transfer.
    private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        typealias Answer = AsyncThrowingStream<(Data, URLResponse), Error>
        private let limit: Int
        private let answer: Answer.Continuation
        private var data: Data

        init(limit: Int, answer: Answer.Continuation) {
            self.limit = limit
            self.answer = answer
            // Memory is only used once written to. One size for every picture lets macOS reuse the last
            // one's buffer; buffers sized to each picture piled up to hundreds of MB.
            data = Data(capacity: limit)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            do {
                guard let final = response.url, trusted(final) else { throw unexpected }
                try checkStatus(response)
                guard response.expectedContentLength <= Int64(limit) else { throw tooLarge } // -1 when unknown
                completionHandler(.allow)
            } catch {
                answer.finish(throwing: error)
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive block: Data) {
            guard data.count + block.count <= limit else { return answer.finish(throwing: tooLarge) }
            data.append(block)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if error == nil, let response = task.response { answer.yield((data, response)) }
            answer.finish(throwing: error ?? URLError(.unknown)) // a refused redirect can end with neither
        }
    }

    /// One GET to wallhaven: only while on, only https on wallhaven (redirects included),
    /// only a 200, and never more than `limit` bytes, counted as they arrive.
    private static func get(_ url: URL, limit: Int) async throws -> (Data, URLResponse) {
        guard enabled else { throw off }
        guard trusted(url) else { throw unexpected }
        // A stream, not a continuation: it also keeps an answer that comes before anyone waits for it,
        // as when the request is cancelled while it starts.
        let answers = Receiver.Answer { answer in
            let task = session.dataTask(with: url)
            task.delegate = Receiver(limit: limit, answer: answer) // redirects still go to RedirectGuard
            answer.onTermination = { _ in task.cancel() }
            if !Task.isCancelled { task.resume() }
            // Turned off since the check above: cancelAll() only sees tasks already resumed, so it may have missed this one.
            if !enabled { answer.finish(throwing: off) }
        }
        for try await answer in answers { return answer }
        // Only a cancelled caller gets here. The text is URLSession's own.
        throw URLError(.cancelled, userInfo: [NSLocalizedDescriptionKey: "cancelled"])
    }

    private static func checkStatus(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return
        case 429: throw WallhavenError(errorDescription: "Wallhaven allows 45 requests a minute. Wait a moment and try again.")
        default: throw WallhavenError(errorDescription: "Wallhaven answered with HTTP \(status).")
        }
    }
}
