import AppKit
import Observation

// Visor inside Spacesuit: rotates one wallpaper across every Space and display.

@Observable
final class Visor {
    static let intervals: [(TimeInterval, String)] = [
        (5 * 60, "5 minutes"), (15 * 60, "15 minutes"), (30 * 60, "30 minutes"),
        (60 * 60, "1 hour"), (3 * 60 * 60, "3 hours"), (24 * 60 * 60, "1 day"),
    ]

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
    var folder: URL {
        didSet { defaults.set(folder.path, forKey: "visor.folder") }
    }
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

    static let defaultFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/Wallpapers", isDirectory: true)

    init() {
        // Off until the user turns it on: it rewrites the wallpaper settings file.
        rotating = defaults.object(forKey: "visor.rotating") as? Bool ?? false
        interval = defaults.object(forKey: "visor.interval") as? TimeInterval ?? 30 * 60
        shuffle = defaults.bool(forKey: "visor.shuffle")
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
    private static let work = DispatchQueue(label: "Visor")

    func next() {
        guard !changing else { return }
        changing = true
        let folder = folder, shuffle = shuffle, current = current
        Self.work.async {
            let images = WallpaperStore.images(in: folder)
            let pick = shuffle ? WallpaperStore.pick(from: images, excluding: current)
                               : WallpaperStore.next(in: images, after: current)
            let failure: String?
            if let pick {
                do { try WallpaperStore.set(pick); failure = nil }
                catch { failure = "Couldn't set the wallpaper: \(error.localizedDescription)" }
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
            }
        }
    }

    /// Puts back the wallpaper setup from before Visor's first change, and turns Visor off.
    func restore() {
        rotating = false
        Self.work.async {
            let failure: String?
            do { try WallpaperStore.restore(); failure = nil }
            catch { failure = "Couldn't restore the wallpaper: \(error.localizedDescription)" }
            DispatchQueue.main.async { [weak self] in
                self?.error = failure
                self?.current = WallpaperStore.currentImage()
            }
        }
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
