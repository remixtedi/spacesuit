import Foundation

// Wallhaven tests never touch the network: they cover the request and what the app accepts back.

func test_wallhaven_search_url_is_guest_sfw() {
    let url = Wallhaven.searchURL(query: " blue sky ", sorting: "toplist", page: 2, atleast: "3024x1964", seed: "abc123")
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    let value = { (name: String) in items.first { $0.name == name }?.value }
    check(url.host == "wallhaven.cc" && url.path == "/api/v1/search", "search endpoint")
    check(value("purity") == "100", "safe-for-work only: guests can't ask for more")
    check(value("apikey") == nil, "no API key sent")
    check(value("q") == "blue sky", "query trimmed")
    check(value("sorting") == "toplist" && value("page") == "2", "sorting and page")
    check(value("atleast") == "3024x1964" && value("seed") == "abc123", "size filter and seed")
    check(url.absoluteString.contains("q=blue%20sky"), "query escaped")
}

func test_wallhaven_decodes_search_page() {
    let json = """
    {"data":[{"id":"94x38z","url":"https://wallhaven.cc/w/94x38z","resolution":"6742x3534","file_size":7560095,
      "path":"https://w.wallhaven.cc/full/94/wallhaven-94x38z.jpg","file_type":"image/jpeg",
      "thumbs":{"large":"https://th.wallhaven.cc/lg/94/94x38z.jpg","original":"https://th.wallhaven.cc/orig/94/94x38z.jpg",
      "small":"https://th.wallhaven.cc/small/94/94x38z.jpg"}}],
     "meta":{"current_page":1,"last_page":3,"per_page":24,"total":60,"query":{"id":1,"tag":"anime"},"seed":null}}
    """
    let page = try? JSONDecoder().decode(Wallhaven.Page.self, from: Data(json.utf8))
    check(page?.data.first?.id == "94x38z", "wallpaper decoded")
    check(page?.meta.last_page == 3 && page?.meta.seed == nil, "meta decoded, object query ignored")
}

func test_wallhaven_destination_rejects_untrusted() {
    let folder = URL(fileURLWithPath: "/tmp/walls", isDirectory: true)
    let thumbs = Wallhaven.Wallpaper.Thumbs(small: URL(string: "https://th.wallhaven.cc/small/94/94x38z.jpg")!,
                                            large: URL(string: "https://th.wallhaven.cc/lg/94/94x38z.jpg")!)
    func wallpaper(_ id: String, _ path: String) -> Wallhaven.Wallpaper {
        Wallhaven.Wallpaper(id: id, path: URL(string: path)!, resolution: "1x1", file_size: 1, thumbs: thumbs)
    }
    let good = Wallhaven.destination(for: wallpaper("94x38z", "https://w.wallhaven.cc/full/94/wallhaven-94x38z.PNG"), in: folder)
    check(good?.path == "/tmp/walls/wallhaven-94x38z.png", "saved by id with a lowercased extension")
    check(Wallhaven.destination(for: wallpaper("../evil", "https://w.wallhaven.cc/a.jpg"), in: folder) == nil, "id can't leave the folder")
    check(Wallhaven.destination(for: wallpaper("abc", "https://evil.example/a.jpg"), in: folder) == nil, "other hosts refused")
    check(Wallhaven.destination(for: wallpaper("abc", "https://evilwallhaven.cc/a.jpg"), in: folder) == nil, "look-alike host refused")
    check(Wallhaven.destination(for: wallpaper("abc", "http://w.wallhaven.cc/a.jpg"), in: folder) == nil, "plain http refused")
    check(Wallhaven.destination(for: wallpaper("abc", "https://w.wallhaven.cc/a.sh"), in: folder) == nil, "non-image refused")
    check(Wallhaven.page(for: wallpaper("94x38z", "https://w.wallhaven.cc/a.jpg"))?.absoluteString == "https://wallhaven.cc/w/94x38z", "page link built from the id")
    check(Wallhaven.page(for: wallpaper("../evil", "https://w.wallhaven.cc/a.jpg")) == nil, "no page link for a bad id")
}

func test_wallhaven_off_by_default_makes_no_requests() {
    UserDefaults.standard.removeObject(forKey: Wallhaven.enabledKey)
    check(!Visor().wallhaven && !Wallhaven.enabled, "off until the user agrees to wallhaven's terms")

    final class Outcome: @unchecked Sendable { var error: Error? }
    let outcome = Outcome(), done = DispatchSemaphore(value: 0)
    Task {
        do { _ = try await Wallhaven.search(query: "", sorting: "toplist") } catch { outcome.error = error }
        done.signal()
    }
    done.wait()
    check((outcome.error as? Wallhaven.WallhavenError)?.errorDescription == Wallhaven.off.errorDescription,
          "search refuses before any request while off")
}

func test_wallhaven_discard_preview_deletes_its_files() {
    let thumbs = Wallhaven.Wallpaper.Thumbs(small: URL(string: "https://th.wallhaven.cc/small/zz/zztest1.jpg")!,
                                            large: URL(string: "https://th.wallhaven.cc/lg/zz/zztest1.jpg")!)
    let wallpaper = Wallhaven.Wallpaper(id: "zztest1", path: URL(string: "https://w.wallhaven.cc/full/zz/wallhaven-zztest1.png")!,
                                        resolution: "1x1", file_size: 1, thumbs: thumbs)
    let fm = FileManager.default
    try? fm.createDirectory(at: Wallhaven.cache, withIntermediateDirectories: true)
    let full = Wallhaven.cache.appendingPathComponent("wallhaven-zztest1.png")
    let large = Wallhaven.cache.appendingPathComponent("zztest1-lg.jpg")
    let small = Wallhaven.cache.appendingPathComponent("zztest1-small.jpg")
    for file in [full, large, small] { fm.createFile(atPath: file.path, contents: Data([0])) }
    defer { try? fm.removeItem(at: small) }
    Wallhaven.discardPreview(wallpaper)
    check(!fm.fileExists(atPath: full.path) && !fm.fileExists(atPath: large.path), "full picture and large preview deleted")
    check(fm.fileExists(atPath: small.path), "grid thumbnail kept")
}

func test_wallhaven_session_keeps_no_identifiers() {
    let configuration = Wallhaven.configuration
    check(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies
          && configuration.httpCookieAcceptPolicy == .never, "no cookies, not even in memory")
    check(configuration.urlCache == nil && configuration.urlCredentialStorage == nil, "no cache or credentials")
    check(Wallhaven.searchLimit < Wallhaven.thumbnailLimit && Wallhaven.thumbnailLimit < Wallhaven.imageLimit,
          "every response has a size cap")
}

func test_wallhaven_refuses_redirects_off_wallhaven() {
    let guardian = Wallhaven.RedirectGuard()
    let task = URLSession.shared.dataTask(with: URL(string: "https://wallhaven.cc/api/v1/search")!) // never resumed
    let response = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!
    final class Results: @unchecked Sendable { var allowed: [String: Bool] = [:] }
    let results = Results(), done = DispatchSemaphore(value: 0)
    let targets = ["https://w.wallhaven.cc/full/a.jpg", "https://evil.example/a.jpg", "http://wallhaven.cc/a.jpg"]
    Task {
        for target in targets {
            let next = await guardian.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response,
                                                 newRequest: URLRequest(url: URL(string: target)!))
            results.allowed[target] = next != nil
        }
        done.signal()
    }
    done.wait()
    check(results.allowed[targets[0]] == true, "redirect within wallhaven followed")
    check(results.allowed[targets[1]] == false, "redirect to another host refused before it's followed")
    check(results.allowed[targets[2]] == false, "redirect to plain http refused")
}

/// Answers every request locally with `body` bytes of a JPEG, no Content-Length (like a chunked reply),
/// unless `status`, `redirect` or `silent` (never answers) say otherwise.
final class StubImageServer: URLProtocol {
    nonisolated(unsafe) static var body = 0
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var redirect: URL?
    nonisolated(unsafe) static var silent = false
    nonisolated(unsafe) static var stops = 0
    nonisolated(unsafe) static var hits = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hits += 1
        if Self.silent { return }
        if let target = Self.redirect {
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/jpeg"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        var left = Self.body
        while left > 0 {
            let chunk = min(left, 256_000)
            client?.urlProtocol(self, didLoad: Data(count: chunk))
            left -= chunk
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { Self.stops += 1 }
}

func test_wallhaven_size_cap_stops_oversized_downloads() {
    // Must run before anything else creates Wallhaven's session; the stub keeps it off the network.
    Wallhaven.configuration.protocolClasses = [StubImageServer.self]
    UserDefaults.standard.set(true, forKey: Wallhaven.enabledKey)
    defer { UserDefaults.standard.removeObject(forKey: Wallhaven.enabledKey) }
    func wallpaper(_ id: String) -> Wallhaven.Wallpaper {
        Wallhaven.Wallpaper(id: id, path: URL(string: "https://w.wallhaven.cc/full/zz/wallhaven-\(id).jpg")!,
                            resolution: "1x1", file_size: 1,
                            thumbs: .init(small: URL(string: "https://th.wallhaven.cc/small/zz/\(id).jpg")!,
                                          large: URL(string: "https://th.wallhaven.cc/lg/zz/\(id).jpg")!))
    }
    final class Outcome: @unchecked Sendable { var file: URL?; var error: Error? }
    func thumbnail(_ id: String, bytes: Int) -> Outcome {
        StubImageServer.body = bytes
        let outcome = Outcome(), done = DispatchSemaphore(value: 0)
        Task {
            do { outcome.file = try await Wallhaven.thumbnail(wallpaper(id)) } catch { outcome.error = error }
            done.signal()
        }
        done.wait()
        return outcome
    }

    let small = thumbnail("zzsmall1", bytes: 10_000)
    check(small.file.map { FileManager.default.fileExists(atPath: $0.path) } == true, "a normal thumbnail is saved")
    small.file.map { try? FileManager.default.removeItem(at: $0) }

    let huge = thumbnail("zzhuge1", bytes: Wallhaven.thumbnailLimit + 1)
    check((huge.error as? Wallhaven.WallhavenError)?.errorDescription == Wallhaven.tooLarge.errorDescription,
          "an oversized reply is refused")
    check(!FileManager.default.fileExists(atPath: Wallhaven.cache.appendingPathComponent("zzhuge1-small.jpg").path),
          "nothing of it reaches the disk")
    check(StubImageServer.hits == 2, "both requests went to the local stub, none to the network")

    // Tiles: the bytes come back without touching the disk, and each draw gets a file of its own.
    func files() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: Wallhaven.cache.path)) ?? []) }
    final class Tile: @unchecked Sendable { var data: Data?; var files: [URL] = []; var offError: Error? }
    let tile = Tile(), done = DispatchSemaphore(value: 0), before = files()
    StubImageServer.body = 10_000
    Task {
        tile.data = try? await Wallhaven.thumbnailData(wallpaper("zztile1"), large: true)
        done.signal()
    }
    done.wait()
    check(tile.data?.count == 10_000 && files() == before, "a tile's thumbnail is fetched without leaving a file")
    Task {
        for _ in 1...2 { if let file = try? await Wallhaven.drawable(tile.data ?? Data()) { tile.files.append(file) } }
        UserDefaults.standard.set(false, forKey: Wallhaven.enabledKey)
        do { _ = try await Wallhaven.drawable(Data(count: 1)) } catch { tile.offError = error }
        done.signal()
    }
    done.wait()
    check(Set(tile.files).count == 2, "two draws of one picture never share a file")
    tile.files.forEach { try? FileManager.default.removeItem(at: $0) }
    check(tile.offError != nil && files() == before, "nothing is written once Wallhaven is off")
}

func test_wallhaven_requests_fail_or_stop_once() {
    // Runs after the size cap test, which put the stub into Wallhaven's session.
    UserDefaults.standard.set(true, forKey: Wallhaven.enabledKey)
    defer { UserDefaults.standard.removeObject(forKey: Wallhaven.enabledKey) }
    StubImageServer.body = 10
    final class Outcome: @unchecked Sendable { var error: Error? }
    /// Runs one search, calls `meanwhile` once it started, and returns how it failed (nil: still waiting after 5 s).
    func failure(_ meanwhile: (Task<Void, Never>) -> Void = { _ in }) -> Error? {
        let outcome = Outcome(), done = DispatchSemaphore(value: 0)
        let task = Task {
            do { _ = try await Wallhaven.search(query: "", sorting: "toplist") } catch { outcome.error = error }
            done.signal()
        }
        meanwhile(task)
        check(done.wait(timeout: .now() + 5) == .success, "the caller always gets an answer")
        return outcome.error
    }
    func waitUntil(_ condition: () -> Bool) { for _ in 0..<500 where !condition() { usleep(10_000) } }

    StubImageServer.status = 429
    check(failure()?.localizedDescription.contains("45 requests a minute") == true, "only a 200 is accepted")
    StubImageServer.status = 200

    let hits = StubImageServer.hits
    StubImageServer.redirect = URL(string: "https://evil.example/a.jpg")!
    check(failure()?.localizedDescription == "Wallhaven answered with HTTP 302.", "a redirect to another host ends the request")
    check(StubImageServer.hits == hits + 1, "the other host is never asked")
    StubImageServer.redirect = nil

    StubImageServer.silent = true
    defer { StubImageServer.silent = false }
    for (way, cancel) in [("closing the preview", { (task: Task<Void, Never>) in task.cancel() }),
                          ("turning Wallhaven off", { _ in Wallhaven.cancelAll() })] {
        let hits = StubImageServer.hits, stops = StubImageServer.stops
        let error = failure { task in
            waitUntil { StubImageServer.hits > hits }
            cancel(task)
        }
        check((error as? URLError)?.code == .cancelled && error?.localizedDescription == "cancelled", "\(way) cancels a waiting request")
        waitUntil { StubImageServer.stops > stops }
        check(StubImageServer.stops == stops + 1, "\(way) stops the transfer itself")
    }
    for _ in 0..<200 { check(failure { $0.cancel() } != nil, "a cancel while the request starts isn't lost") }

    // The switch is turned off at the worst moment: after the check, before the request starts.
    let resume = class_getInstanceMethod(object_getClass(URLSession.shared.dataTask(with: Wallhaven.api)),
                                         #selector(URLSessionTask.resume))!
    let original = method_getImplementation(resume)
    let late: @convention(block) (URLSessionTask) -> Void = { task in
        UserDefaults.standard.set(false, forKey: Wallhaven.enabledKey)
        Wallhaven.cancelAll()
        usleep(50_000) // cancelAll() has looked for tasks by now
        unsafeBitCast(original, to: (@convention(c) (URLSessionTask, Selector) -> Void).self)(task, #selector(URLSessionTask.resume))
    }
    method_setImplementation(resume, imp_implementationWithBlock(late))
    defer { method_setImplementation(resume, original) }
    // The stub never answers, so a request that slips past the switch leaves its caller waiting.
    check(failure()?.localizedDescription == Wallhaven.off.errorDescription, "turning Wallhaven off while a request starts stops it")
}
