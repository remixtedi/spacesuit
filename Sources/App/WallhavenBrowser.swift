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
    /// The JPEGs of tiles already shown, so scrolling back doesn't fetch them again. A new search, turning
    /// Wallhaven off, and closing the window (the grid) all empty it. 16 MB is about 500 thumbnails.
    @ObservationIgnored let thumbnails: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 16_000_000
        return cache
    }()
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

    /// A new search replaces the results; `more` appends the next page, once, if there is one.
    func search(more: Bool = false) {
        if more {
            guard !searching, let meta, meta.current_page < meta.last_page else { return }
        } else {
            results = []
            meta = nil
            thumbnails.removeAllObjects()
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
                meta = page.meta
                if results.isEmpty { error = "No pictures found. Try other words or turn off the display size filter." }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }
}

extension AppState {
    func isSaved(_ wallpaper: Wallhaven.Wallpaper) -> Bool {
        guard let file = Wallhaven.destination(for: wallpaper, in: visor.folder) else { return false }
        _ = folderChanges // redraw callers when the folder may have changed
        return FileManager.default.fileExists(atPath: file.path)
    }
}

/// The wallhaven window: search on top, results below, and the next page loads on reaching the end.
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
                    WallhavenGrid(results: feed.results, thumbnails: feed.thumbnails, large: true) { feed.search(more: true) }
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

/// Wallhaven results as tiles; clicking one opens its preview in a popover. `reachedEnd` runs when the
/// last tile comes into view. `large` tiles (the browser window) use wallhaven's larger thumbnails.
struct WallhavenGrid: View {
    let results: [Wallhaven.Wallpaper]
    let thumbnails: NSCache<NSString, NSData>
    let large: Bool
    let columns: [GridItem]
    var reachedEnd: (() -> Void)?
    @Environment(AppState.self) private var state

    init(results: [Wallhaven.Wallpaper], thumbnails: NSCache<NSString, NSData>, large: Bool = false,
         columns: [GridItem]? = nil, reachedEnd: (() -> Void)? = nil) {
        self.results = results
        self.thumbnails = thumbnails
        self.large = large
        self.columns = columns ?? [GridItem(.adaptive(minimum: large ? 220 : 160), spacing: 10)]
        self.reachedEnd = reachedEnd
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(results) { wallpaper in
                WallhavenTile(wallpaper: wallpaper, saved: state.isSaved(wallpaper), large: large, thumbnails: thumbnails)
                    .onAppear { if wallpaper.id == results.last?.id { reachedEnd?() } }
            }
        }
        // SwiftUI keeps a closed window's views, and the feed with them.
        .onDisappear { thumbnails.removeAllObjects() }
    }
}

/// A tile's drawn picture, in a class so it is freed as soon as the tile scrolls away: the grid keeps
/// such tiles, and SwiftUI holds on to a hidden view's old @State value until it is drawn again.
@MainActor @Observable
private final class DrawnThumbnail { var image: NSImage? }

private struct WallhavenTile: View {
    let wallpaper: Wallhaven.Wallpaper
    let saved: Bool
    let large: Bool
    let thumbnails: NSCache<NSString, NSData>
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
                    .overlay {
                        if let image = thumbnail.image {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        }
                    }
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
        .popover(isPresented: $previewing, arrowEdge: .bottom) {
            WallhavenPreview(wallpaper: wallpaper, image: thumbnail.image).environment(state)
        }
        .task(id: wallpaper.id) {
            let key = wallpaper.id as NSString
            var data = thumbnails.object(forKey: key) as Data?
            if data == nil { data = try? await Wallhaven.thumbnailData(wallpaper, large: large) }
            guard let data, let file = try? await Wallhaven.drawable(data) else { return }
            let image = await loadThumbnail(file, size: large ? 240 : 168)
            try? FileManager.default.removeItem(at: file) // drawn: nothing left on disk
            // Scrolled away or closed meanwhile: nothing would let go of the picture again.
            guard !Task.isCancelled, let image else { return }
            // An exact-size copy: the downloaded Data can hold twice its length.
            let kept = data.withUnsafeBytes { NSData(bytes: $0.baseAddress, length: $0.count) }
            thumbnails.setObject(kept, forKey: key, cost: kept.length)
            thumbnail.image = image
        }
        .onDisappear { thumbnail.image = nil }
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
