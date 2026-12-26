import SwiftUI

/// One wallhaven result list: the search, the pages loaded so far, and loading state.
@MainActor @Observable
final class WallhavenFeed {
    var query = ""
    var sorting = "toplist"
    var fitsDisplay = true
    private(set) var results: [Wallhaven.Wallpaper] = []
    private(set) var meta: Wallhaven.Page.Meta?
    private(set) var searching = false
    private(set) var error: String?
    /// What these results keep in memory; every new search starts with nothing.
    @ObservationIgnored private(set) var thumbnails = WallhavenThumbnails()
    /// Bumped by every new search, so a late page from an older one is dropped.
    private var generation = 0

    /// Read once per feed: the lookup lists every display mode, too slow for each redraw.
    let displaySize = WallhavenFeed.largestDisplaySize

    /// The largest display's size in pixels, as wallhaven's "atleast" filter wants it.
    static var largestDisplaySize: String {
        let sizes = NSScreen.screens.map { screen in
            // Scaled modes report their backing-store size, so only the native mode gives the panel's pixels.
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
               let modes = CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode],
               let native = modes.first(where: { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }) {
                return (CGFloat(native.pixelWidth), CGFloat(native.pixelHeight))
            }
            return (screen.frame.width * screen.backingScaleFactor, screen.frame.height * screen.backingScaleFactor)
        }
        let size = sizes.max { $0.0 * $0.1 < $1.0 * $1.1 } ?? (1920, 1080)
        return "\(Int(size.0))x\(Int(size.1))"
    }

    /// A tile came into view. The next page loads as soon as the last one (24 pictures) starts to show, so
    /// scrolling doesn't stop at the end to wait. After an error only the very last tile tries again.
    func appeared(_ id: String) {
        guard let index = results.lastIndex(where: { $0.id == id }) else { return }
        let below = results.count - 1 - index
        if below == 0 || error == nil && below < 24 { search(more: true) }
    }

    /// A new search replaces the results; `more` appends the next page, once, if there is one.
    func search(more: Bool = false) {
        if more {
            guard !searching, let meta, meta.current_page < meta.last_page else { return }
        } else {
            results = []
            meta = nil
            thumbnails.close()
            thumbnails = WallhavenThumbnails()
        }
        generation += 1
        let mine = generation, page = (meta?.current_page ?? 0) + 1, seed = meta?.seed
        let query = query, sorting = sorting, atleast = fitsDisplay ? displaySize : nil
        searching = true
        error = nil
        Task {
            let result: Result<Wallhaven.Page, Error>
            do {
                result = .success(try await Wallhaven.search(query: query, sorting: sorting, page: page,
                                                             atleast: atleast, seed: seed))
            } catch {
                result = .failure(error)
            }
            guard mine == generation else { return }
            searching = false
            switch result {
            case .success(let page):
                // Pages can overlap when new pictures arrive between requests.
                let known = Set(results.map(\.id))
                results += page.data.filter { !known.contains($0.id) }
                thumbnails.results = results
                meta = page.meta
                if results.isEmpty { error = "No pictures found. Try other words or turn off the display size filter." }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }
}

/// The thumbnails one result list keeps, so scrolling back neither fetches nor waits. A new search,
/// turning Wallhaven off, and closing the window or page (the grid) all empty it.
@MainActor
final class WallhavenThumbnails {
    private typealias Drawn = [(id: String, image: NSImage)]
    /// Downloaded JPEGs by wallhaven id; 12 MB is about 350.
    private let jpegs = NSCache<NSString, NSData>()
    /// Pictures just off screen, about 1 MB each, newest at the end: of tiles that left last, and of neighbors drawn ahead.
    private var left: Drawn = [], ahead: Drawn = []
    private var inView: Set<String> = []
    /// Pictures on their way for neighbors.
    private var loads: [String: Task<NSImage?, Never>] = [:]
    /// Neighbors fetched ahead without having been seen: tried once, so a failing site isn't asked over and over.
    private var tried: Set<String> = []
    /// Every tile whose thumbnail has arrived, also after it outgrew `jpegs`.
    private var fetched: Set<String> = []
    /// Tiles leave after a new search or a closing window has emptied this: nothing of theirs is kept.
    private var closed = false
    /// All results in order, which tells a tile's neighbors.
    var results: [Wallhaven.Wallpaper] = []

    init() { jpegs.totalCostLimit = 12_000_000 }

    func open() { closed = false }
    func close() {
        closed = true
        jpegs.removeAllObjects()
        fetched = []
        tried = []
        loads.values.forEach { $0.cancel() }
        left = []
        ahead = []
    }

    /// A tile comes into view: its picture, if it is still here.
    func enter(_ id: String) -> NSImage? {
        inView.insert(id)
        defer {
            left.removeAll { $0.id == id }
            ahead.removeAll { $0.id == id }
        }
        return (left + ahead).first { $0.id == id }?.image
    }
    func leave(_ id: String, _ image: NSImage?) {
        inView.remove(id)
        guard !closed, let image else { return }
        left.append((id, image))
        left.removeFirst(max(0, left.count - inView.count / 2))
    }

    /// The picture of a tile in view. One already on its way is waited for, but if that fails or takes
    /// another two seconds the tile fetches its own.
    func picture(_ wallpaper: Wallhaven.Wallpaper, large: Bool) async -> NSImage? {
        guard let load = loads[wallpaper.id] else { return await fetch(wallpaper, large: large) }
        return await withTaskGroup(of: NSImage?.self) { group in
            group.addTask {
                if let image = await load.value { return image }
                return await self.fetch(wallpaper, large: large)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return await self.fetch(wallpaper, large: large)
            }
            let image = await group.next() ?? nil
            group.cancelAll()
            load.cancel() // also when the tile has left meanwhile
            return image
        }
    }

    /// Drawn from the kept JPEG or a new download.
    private func fetch(_ wallpaper: Wallhaven.Wallpaper, large: Bool) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let key = wallpaper.id as NSString
        if let jpeg = jpegs.object(forKey: key) { return await draw(jpeg as Data, large: large) }
        guard let data = try? await Wallhaven.thumbnailData(wallpaper, large: large),
              let image = await draw(data, large: large) else { return nil }
        // An exact-size copy: the downloaded Data can hold far more than its length.
        let jpeg = data.withUnsafeBytes { NSData(bytes: $0.baseAddress, length: $0.count) }
        if !closed {
            jpegs.setObject(jpeg, forKey: key, cost: jpeg.length)
            fetched.insert(wallpaper.id)
        }
        return image
    }

    /// Draws the neighbors of a tile in view, nearest first, so they come into view with their pictures.
    /// Fetches those seen before that outgrew `jpegs`, and in the window (`large`) also the next ones down, once this
    /// tile has its own picture: tiles flung past never get that far.
    func drawAhead(of wallpaper: Wallhaven.Wallpaper, large: Bool) async {
        guard let index = results.firstIndex(of: wallpaper) else { return }
        for near in (1...max(1, inView.count / 2)).flatMap({ [index - $0, index + $0] }) where results.indices.contains(near) {
            let id = results[near].id
            guard !Task.isCancelled else { return }
            guard !inView.contains(id), loads[id] == nil, !(left + ahead).contains(where: { $0.id == id }),
                  fetched.contains(id) || large && near > index && fetched.contains(wallpaper.id) && tried.insert(id).inserted
            else { continue }
            let next = results[near], load = Task { await fetch(next, large: large) }
            loads[id] = load
            // Scrolled away: nobody waits for it any more, unless it came into view meanwhile.
            let image = await withTaskCancellationHandler { await load.value } onCancel: {
                Task { @MainActor in if !inView.contains(id) { load.cancel() } }
            }
            loads[id] = nil
            guard !closed, !inView.contains(id), let image else { continue }
            ahead.append((id, image))
            ahead.removeFirst(max(0, ahead.count - inView.count))
        }
    }

    private func draw(_ jpeg: Data, large: Bool) async -> NSImage? {
        guard let file = try? await Wallhaven.drawable(jpeg) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) } // drawn: nothing left on disk
        return await loadThumbnail(file, size: large ? 240 : 168, cancels: true)
    }
}

extension AppState {
    func isSaved(_ wallpaper: Wallhaven.Wallpaper) -> Bool {
        guard let file = Wallhaven.destination(for: wallpaper, in: visor.folder) else { return false }
        _ = folderChanges // redraw callers when the folder may have changed
        return FileManager.default.fileExists(atPath: file.path)
    }
}

/// The wallhaven window: search on top, results below, and the next page loads ahead of the scrolling.
struct WallhavenBrowser: View {
    static let windowID = "wallhaven"
    @Environment(AppState.self) private var state
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if state.visor.wallhaven {
                WallhavenResults()
            } else {
                Text("Wallhaven downloads are off. Turn them on in Spacesuit › Visor.")
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .background(Theme.windowBackground)
        .onChange(of: state.visor.wallhaven) { _, on in if !on { dismissWindow(id: Self.windowID) } }
    }
}

private struct WallhavenResults: View {
    @Environment(AppState.self) private var state
    @State private var feed = WallhavenFeed()

    var body: some View {
        @Bindable var feed = feed
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Search tags, e.g. mountains", text: $feed.query)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    .onSubmit { feed.search() }
                Picker("", selection: $feed.sorting) {
                    ForEach(Wallhaven.sortings, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().fixedSize()
                Toggle("At least \(feed.displaySize.replacingOccurrences(of: "x", with: " × "))", isOn: $feed.fitsDisplay)
                    .toggleStyle(.checkbox)
                Spacer(minLength: 8)
                Text("Saves to \(state.visor.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) · [Terms](https://wallhaven.cc/terms) · [Privacy](https://wallhaven.cc/privacy-policy)")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Theme.hairline.frame(height: 1)

            ScrollView {
                VStack(spacing: 14) {
                    WallhavenGrid(results: feed.results, thumbnails: feed.thumbnails, large: true, appeared: feed.appeared)
                    if feed.searching {
                        ProgressView().controlSize(.small)
                    }
                    if let error = feed.error {
                        Footnote(systemImage: "exclamationmark.triangle.fill", tint: Theme.accent, text: Text(error))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
        }
        .onChange(of: feed.sorting) { feed.search() }
        .onChange(of: feed.fitsDisplay) { feed.search() }
        .task { if feed.results.isEmpty { feed.search() } }
    }
}

/// Wallhaven results as tiles; clicking one opens its preview in a popover. `appeared` gets the id of each
/// tile that comes into view. `large` tiles (the browser window) use wallhaven's larger thumbnails.
struct WallhavenGrid: View {
    let results: [Wallhaven.Wallpaper]
    let thumbnails: WallhavenThumbnails
    let large: Bool
    let columns: [GridItem]
    var appeared: ((String) -> Void)?
    @Environment(AppState.self) private var state

    init(results: [Wallhaven.Wallpaper], thumbnails: WallhavenThumbnails, large: Bool = false,
         columns: [GridItem]? = nil, appeared: ((String) -> Void)? = nil) {
        self.results = results
        self.thumbnails = thumbnails
        self.large = large
        self.columns = columns ?? [GridItem(.adaptive(minimum: large ? 220 : 160), spacing: 10)]
        self.appeared = appeared
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(results) { wallpaper in
                WallhavenTile(wallpaper: wallpaper, saved: state.isSaved(wallpaper), large: large, thumbnails: thumbnails)
                    .onAppear { appeared?(wallpaper.id) }
            }
        }
        // SwiftUI keeps a closed window's views, and the feed with them.
        .onAppear { thumbnails.open() }
        .onDisappear { thumbnails.close() }
    }
}

/// A tile's drawn picture, shown in a layer SwiftUI knows nothing about. The grid keeps every tile it ever
/// showed, and once SwiftUI has been given a picture, a hidden tile can hold on to it.
@MainActor
private final class DrawnThumbnail {
    var image: NSImage? { didSet { view?.layer?.contents = image } }
    weak var view: NSView?
}

private struct DrawnThumbnailView: NSViewRepresentable {
    let thumbnail: DrawnThumbnail

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspectFill
        view.layer?.actions = ["contents": NSNull()] // appears at once, no fade
        view.layer?.contents = thumbnail.image
        thumbnail.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct WallhavenTile: View {
    let wallpaper: Wallhaven.Wallpaper
    let saved: Bool
    let large: Bool
    let thumbnails: WallhavenThumbnails
    @Environment(AppState.self) private var state
    @State private var thumbnail = DrawnThumbnail()
    @State private var previewing = false

    var body: some View {
        Button { previewing = true } label: {
            ZStack(alignment: .bottom) {
                // The color sets the size; the picture fills it as an overlay, so its own width
                // can't push the tile wider than its column.
                Theme.tile
                    .frame(maxWidth: .infinity).frame(height: large ? 150 : 90)
                    .overlay { DrawnThumbnailView(thumbnail: thumbnail).allowsHitTesting(false) }
                    .clipped()

                HStack {
                    Text(wallpaper.resolution.replacingOccurrences(of: "x", with: " × "))
                    Spacer()
                    if saved { Image(systemName: "checkmark.circle.fill") }
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(.black.opacity(0.45))
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(saved ? "In your wallpapers folder" : "Preview")
        // A popover, not a sheet: it closes when you click anywhere outside it.
        // Attached only while open: one on every tile doubled the work of scrolling through new pages.
        .background {
            if previewing {
                Color.clear.popover(isPresented: $previewing, arrowEdge: .bottom) {
                    WallhavenPreview(wallpaper: wallpaper, image: thumbnail.image).environment(state)
                }
            }
        }
        .onAppear { if let image = thumbnails.enter(wallpaper.id) { thumbnail.image = image } }
        .task(id: wallpaper.id) {
            if thumbnail.image == nil {
                let image = await thumbnails.picture(wallpaper, large: large)
                // Scrolled away or closed meanwhile: nothing would let go of the picture again.
                guard !Task.isCancelled else { return }
                thumbnail.image = image
            }
            await thumbnails.drawAhead(of: wallpaper, large: large)
        }
        .onDisappear {
            thumbnails.leave(wallpaper.id, thumbnail.image)
            thumbnail.image = nil
        }
    }
}

/// How many previews of each picture are open (by wallhaven id), so the delayed cleanup of one
/// that just closed doesn't delete the file under the same picture opened again. Main thread only.
private var openPreviews: [String: Int] = [:]

/// Shows the tile's picture at once, then the full picture when it arrives.
private struct WallhavenPreview: View {
    let wallpaper: Wallhaven.Wallpaper
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    /// Starts as the tile's picture; nil if the tile hasn't drawn one yet.
    @State var image: NSImage?
    @State private var full = false
    /// The downloaded full picture, once it's here.
    @State private var fullFile: URL?
    @State private var openedFullSize = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let saved = state.isSaved(wallpaper)
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                Theme.tile
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                }
                if !full {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 640, height: 360)
            .onTapGesture(count: 2) { openFullSize() }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(wallpaper.resolution.replacingOccurrences(of: "x", with: " × "))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    if let page = Wallhaven.page(for: wallpaper) {
                        Link(destination: page) {
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(wallpaper.file_size), countStyle: .file)) · wallhaven.cc/w/\(wallpaper.id)")
                        }
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                Button("Open Full Size", systemImage: "arrow.up.left.and.arrow.down.right", action: openFullSize)
                    .disabled(fullFile == nil)
                    .help("Opens the picture in Preview, where you can zoom in")
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saved ? "Downloaded" : "Download", action: download)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saved || saving || fullFile == nil) // copies the loaded picture, never fetches again
            }

            if let error {
                Footnote(systemImage: "exclamationmark.triangle.fill", tint: Theme.accent, text: Text(error))
            }
        }
        .padding(20)
        .onAppear { openPreviews[wallpaper.id, default: 0] += 1 }
        .onDisappear {
            openPreviews[wallpaper.id, default: 1] -= 1
            // Preview.app may still be opening the file (switching to it closes this popover).
            let wallpaper = wallpaper
            DispatchQueue.main.asyncAfter(deadline: .now() + (openedFullSize ? 10 : 0)) {
                guard openPreviews[wallpaper.id, default: 0] <= 0 else { return } // open again: its own close cleans up
                openPreviews[wallpaper.id] = nil
                Wallhaven.discardPreview(wallpaper)
            }
        }
        .task {
            if image == nil, let file = try? await Wallhaven.thumbnail(wallpaper, large: true) {
                image = await loadThumbnail(file, size: 640)
                try? FileManager.default.removeItem(at: file)
            }
            do {
                let file = try await Wallhaven.preview(wallpaper)
                fullFile = file
                if let sharp = await loadThumbnail(file, size: 640) { image = sharp }
            } catch {
                self.error = "Couldn't load the full picture: \(error.localizedDescription)"
            }
            // Closed while loading: a file that landed after onDisappear is deleted here, unless the picture is open again.
            if Task.isCancelled, openPreviews[wallpaper.id, default: 0] <= 0 { Wallhaven.discardPreview(wallpaper) }
            full = true
        }
    }

    /// In Preview (or the default image app): it decodes the picture in its own process.
    private func openFullSize() {
        guard let fullFile else { return }
        openedFullSize = true
        NSWorkspace.shared.open(fullFile)
    }

    private func download() {
        saving = true
        Task {
            do {
                let file = try await Wallhaven.download(wallpaper, to: state.visor.folder)
                state.visor.approve([file])
                state.folderChanges += 1
                dismiss()
            } catch {
                self.error = "Couldn't download: \(error.localizedDescription)"
            }
            saving = false
        }
    }
}
