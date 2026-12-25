import AppKit
import ImageIO
import Observation

// Visor inside Spacesuit: rotates one wallpaper across every Space and display.

@Observable
final class Visor {
    static let intervals: [(TimeInterval, String)] = [
        (5 * 60, "5 minutes"), (15 * 60, "15 minutes"), (30 * 60, "30 minutes"),
        (60 * 60, "1 hour"), (3 * 60 * 60, "3 hours"), (24 * 60 * 60, "1 day"),
    ]
    /// What a custom interval (settings page or MCP) may be: a minute to a week.
    static let intervalRange: ClosedRange<TimeInterval> = 60...(7 * 24 * 60 * 60)

    private let defaults = UserDefaults.standard

    var rotating: Bool {
        didSet {
            defaults.set(rotating, forKey: "visor.rotating")
            if rotating { next() } else { schedule() }
        }
    }
    var interval: TimeInterval {
        didSet { defaults.set(interval, forKey: "visor.interval"); schedule() }
    }
    var shuffle: Bool {
        didSet { defaults.set(shuffle, forKey: "visor.shuffle") }
    }
    /// Setting it approves nothing: an agent pointing Visor at a folder mustn't approve what's
    /// in it. The settings page uses `choose(folder:)`, which does.
    var folder: URL {
        didSet { defaults.set(folder.path, forKey: "visor.folder"); refreshPending() }
    }
    /// Only pictures approved in Spacesuit rotate; files that appear in the folder some other
    /// way wait in `pending` until the user approves or trashes them.
    /// Setting it approves nothing either; the settings page uses `setApprovedOnly(_:)`.
    var approvedOnly: Bool {
        didSet { defaults.set(approvedOnly, forKey: "visor.approvedOnly"); refreshPending() }
    }

    /// The settings page's folder choice: what the user picked is approved, as picking it says so.
    func choose(folder: URL) {
        self.folder = folder
        if approvedOnly { approveAll() }
    }

    /// The settings page's switch: turning it on approves what's there now, so a working rotation doesn't stop.
    func setApprovedOnly(_ on: Bool) {
        approvedOnly = on
        if on { approveAll() }
    }
    /// Pictures in the folder waiting for approval (empty while approval is off).
    private(set) var pending: [URL] = []
    /// The newest request to list `pending`, and the one it shows: they can finish in another order.
    @ObservationIgnored private var newestList = 0
    @ObservationIgnored private var shownList = 0
    /// Used only on `work`.
    @ObservationIgnored private let approvals: Approvals
    /// wallhaven.cc search and downloads. Turning it off also deletes the cached previews.
    var wallhaven: Bool {
        didSet {
            defaults.set(wallhaven, forKey: Wallhaven.enabledKey)
            if !wallhaven {
                Wallhaven.cancelAll()
                try? FileManager.default.removeItem(at: Wallhaven.cache)
            }
        }
    }

    private(set) var current: URL?
    private(set) var nextChange: Date?
    /// Last failure, shown in the settings pane until the next success.
    private(set) var error: String?

    private var timer: Timer?

    static let defaultFolder = userHome
        .appendingPathComponent("Pictures/Wallpapers", isDirectory: true)

    /// Tests pass a temp `approvals` file, so the user's list is never touched.
    init(approvals: URL = Approvals.defaultFile) {
        self.approvals = Approvals(file: approvals)
        // Off until the user turns it on: it rewrites the wallpaper settings file.
        rotating = defaults.object(forKey: "visor.rotating") as? Bool ?? false
        interval = defaults.object(forKey: "visor.interval") as? TimeInterval ?? 30 * 60
        shuffle = defaults.bool(forKey: "visor.shuffle")
        approvedOnly = defaults.bool(forKey: "visor.approvedOnly")
        // Off until the user agrees to wallhaven.cc's terms.
        wallhaven = defaults.bool(forKey: Wallhaven.enabledKey)
        folder = defaults.string(forKey: "visor.folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Self.defaultFolder
        current = WallpaperStore.currentImage()
    }

    func start() {
        // Timers don't run while the Mac sleeps; catch up on wake.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.resume() }
        resume()
    }

    /// Continues the countdown saved before a quit or sleep, and changes the picture
    /// right away if it ran out meanwhile. Without this, every launch restarted the
    /// countdown and "1 day" never came for anyone who logs in daily.
    func resume() {
        guard rotating, let due = defaults.object(forKey: Self.nextChangeKey) as? Date else { return schedule() }
        if due > Date() { schedule(at: due) } else { next() }
    }

    /// A change is running on `work`; more requests wait for it (it reschedules).
    private(set) var changing = false
    /// Folder reads and the WallpaperAgent restart, off the main thread: a slow folder
    /// (network, iCloud) must not stall the app, whose swipe event tap runs on it.
    static let work = DispatchQueue(label: "Visor")

    /// `done` runs on the main thread once the picture changed or the change failed.
    func next(then done: (() -> Void)? = nil) {
        guard !changing else { done?(); return }
        changing = true
        let folder = folder, shuffle = shuffle, current = current
        let approvedOnly = approvedOnly, approvals = approvals
        Self.work.async {
            // Checked in the order they'd be shown, so only the pictures up to the pick are read.
            var found = false
            let files = WallpaperStore.pictureFiles(in: folder)
            let pick = WallpaperStore.order(files, after: current, shuffle: shuffle).first {
                guard WallpaperStore.looksLikeImage($0) else { return false }
                found = true
                return !approvedOnly || approvals.isApproved($0, reread: true)
            }
            let failure: String?
            if let pick {
                do { try WallpaperStore.set(pick); failure = nil }
                catch { failure = "Couldn't set the wallpaper: \(error.localizedDescription)" }
            } else if found {
                failure = "No approved pictures in \(folder.path). Approve the new ones below, or use Add pictures."
            } else {
                failure = "No images in \(folder.path). Add .jpg, .png or .heic files."
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                changing = false
                if failure == nil { self.current = pick }
                error = failure
                // Also after a failure: an empty folder must not stop rotation for good.
                if rotating { schedule() }
                done?()
            }
        }
    }

    /// Puts back the wallpaper setup from before Visor's first change, and turns Visor off.
    func restore(then done: (() -> Void)? = nil) {
        rotating = false
        Self.work.async {
            let failure: String?
            do { try WallpaperStore.restore(); failure = nil }
            catch { failure = "Couldn't restore the wallpaper: \(error.localizedDescription)" }
            DispatchQueue.main.async { [weak self] in
                self?.error = failure
                self?.current = WallpaperStore.currentImage()
                done?()
            }
        }
    }

    /// `done` gets the failure, if any (as `error` also shows it), on the main thread.
    func approve(_ pictures: [URL], then done: ((String?) -> Void)? = nil) {
        onWork("Couldn't approve the pictures", approving: pictures, then: done) { _, _ in }
    }

    /// Lists the pictures waiting for approval again (the folder may have changed in Finder).
    func refreshPending(then done: (() -> Void)? = nil) {
        onWork("", then: done.map { done in { _ in done() } }) { _, _ in }
    }

    func trash(_ pictures: [URL], then done: ((String?) -> Void)? = nil) {
        onWork("Couldn't move the picture to the Trash", then: done) { _, _ in
            for picture in pictures {
                // Tests: never put their files in the user's real Trash.
                if isTestBuild { try FileManager.default.removeItem(at: picture); continue }
                try FileManager.default.trashItem(at: picture, resultingItemURL: nil)
            }
        }
    }

    /// Copies `pictures` into the folder and, if `approving`, approves them. Files `canAdd`
    /// refuses are skipped; pictures already in the folder stay where they are.
    func add(_ pictures: [URL], approving: Bool = true, then done: ((String?) -> Void)? = nil) {
        onWork("Couldn't add the pictures", then: done) { folder, approvals in
            let copied = try Self.copy(pictures, into: folder)
            if approving { try approvals.approve(copied) }
        }
    }

    static let maxPictureBytes = 200 * 1024 * 1024

    /// A real JPEG, PNG or HEIC file (not a link) of at most `maxPictureBytes` that ImageIO can read.
    static func canAdd(_ picture: URL) -> Bool {
        guard WallpaperStore.imageExtensions.contains(picture.pathExtension.lowercased()),
              let size = (try? picture.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxPictureBytes,
              WallpaperStore.looksLikeImage(picture),
              let source = CGImageSourceCreateWithURL(picture as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        return (properties[kCGImagePropertyPixelWidth] as? Int ?? 0) > 0
    }

    static func copy(_ pictures: [URL], into folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try pictures.filter(canAdd).map { picture in
            if picture.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return picture }
            // Never overwrite: "dusk.jpg" becomes "dusk 2.jpg" if the name is taken.
            let base = picture.deletingPathExtension().lastPathComponent, ext = picture.pathExtension
            var target = folder.appendingPathComponent(picture.lastPathComponent)
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(base) \(n).\(ext)")
                n += 1
            }
            try FileManager.default.copyItem(at: picture, to: target)
            return target
        }
    }

    private func approveAll() {
        onWork("Couldn't approve the pictures") { folder, approvals in
            try approvals.approve(WallpaperStore.images(in: folder))
        }
    }

    /// Runs `change` on `work` (approvals live there), approves `pictures`, then lists the pictures still waiting.
    private func onWork(_ failureMessage: String, approving pictures: [URL] = [], then done: ((String?) -> Void)? = nil,
                        _ change: @escaping (URL, Approvals) throws -> Void) {
        let folder = folder, approvedOnly = approvedOnly, approvals = approvals
        newestList += 1
        let list = newestList
        Self.work.async {
            var failure: String?
            func attempt(_ step: () throws -> Void) {
                do { try step() } catch { failure = "\(failureMessage): \(error.localizedDescription)" }
            }
            attempt { try change(folder, approvals) }
            // Those read already at once, as they were asked for before what comes next on the queue.
            pictures.filter(approvals.wasRead).forEach(approvals.approveUntilQuit)
            Self.oneByOne(pictures.filter { !approvals.wasRead($0) }, approvals.approveUntilQuit) {
                if !pictures.isEmpty { attempt { try approvals.approve([]) } }
                let files = approvedOnly ? WallpaperStore.pictureFiles(in: folder) : []
                var pending: [URL] = []
                Self.oneByOne(files) {
                    let seems = approvals.seemsApproved($0)
                    if seems != true, WallpaperStore.looksLikeImage($0), !(seems ?? approvals.isApproved($0)) { pending.append($0) }
                } then: {
                    DispatchQueue.main.async { [weak self] in
                        if let self, list > shownList {
                            (self.pending, shownList) = (pending, list)
                            Self.work.async { approvedOnly ? approvals.saveHashes(of: files) : approvals.forgetHashes() }
                            readWaiting(pending)
                        }
                        if let failure { self?.error = failure }
                        done?(failure)
                    }
                }
            }
        }
    }

    /// Reads the pictures listed as waiting on the strength of a saved hash: approving them is then quick,
    /// and if a saved hash was wrong, the list is made again.
    private func readWaiting(_ pending: [URL]) {
        let approvals = approvals
        var wrong = false
        Self.work.async {
            Self.oneByOne(pending.filter { !approvals.wasRead($0) }) {
                if approvals.isApproved($0) { wrong = true }
            } then: {
                if wrong { DispatchQueue.main.async { [weak self] in self?.refreshPending() } }
            }
        }
    }

    /// Takes one picture per turn on `work`: a change of picture asked for meanwhile doesn't wait for the whole folder.
    private static func oneByOne(_ pictures: [URL], _ body: @escaping (URL) -> Void, then done: @escaping () -> Void) {
        var left = pictures[...]
        func next() {
            guard let picture = left.popFirst() else { return done() }
            body(picture)
            work.async(execute: next)
        }
        next()
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private static let nextChangeKey = "visor.nextChange"

    /// Starts the countdown to `date` (a full interval from now by default), saved so a
    /// quit or restart doesn't reset it. Clears it when rotation is off.
    private func schedule(at date: Date? = nil) {
        timer?.invalidate()
        timer = nil
        nextChange = rotating ? (date ?? Date().addingTimeInterval(interval)) : nil
        defaults.set(nextChange, forKey: Self.nextChangeKey)
        guard let nextChange else { return }
        let timer = Timer(fire: nextChange, interval: 0, repeats: false) { [weak self] _ in self?.next() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
