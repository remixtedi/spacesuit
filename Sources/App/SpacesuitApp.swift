import CoreAudio
import SwiftUI
import UserNotifications

@main
struct SpacesuitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("showInMenuBar") private var showInMenuBar = true

    var body: some Scene {
        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuContent().environment(delegate.state)
        } label: {
            MenuBarIcon().environment(delegate.state)
        }
        .menuBarExtraStyle(.window)

        Window("Spacesuit", id: AppState.settingsWindowID) {
            SettingsView().environment(delegate.state)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 960, height: 640)
        // Menu bar apps open quietly; without the icon there is no other way in.
        .defaultLaunchBehavior(showInMenuBar ? .suppressed : .presented)

        Window("Wallhaven", id: WallhavenBrowser.windowID) {
            WallhavenBrowser().environment(delegate.state)
        }
        .defaultSize(width: 980, height: 720)
        .defaultLaunchBehavior(.suppressed)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let state = AppState()
    private var signalSources: [DispatchSourceSignal] = []
    /// Shortcuts actions reach the app through this: NSApp.delegate is SwiftUI's own adaptor object.
    private(set) static weak var shared: AppDelegate?

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.applyAppearance()
        // An open sheet (release notes, Comms' setup guide) would otherwise block quitting: updates would fail,
        // and so would logging out. The sheet is attached just after this notification.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            DispatchQueue.main.async { window?.attachedSheet?.preventsApplicationTerminationWhenModal = false }
        }
        #if SNAPSHOT
        // Renders only: never takes the keys, changes system shortcuts or the wallpaper.
        Snapshot.run(state)
        #else
        // Previews left by a crash or a quit with a preview open.
        try? FileManager.default.removeItem(at: Wallhaven.cache)
        // Comms' disconnect notification must show even while the settings window is in front.
        UNUserNotificationCenter.current().delegate = self
        state.jetpack.start()
        state.visor.start()
        state.mcp.start()
        // Before Usage.start, whose first signal would make a new install look like an updated one.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        if ReleaseNotes.isFirstLaunchAfterUpdate(to: version) { state.showReleaseNotes() }
        Usage.start()
        state.updates.start()
        // `kill`, `killall` and a closing Terminal skip applicationWillTerminate, which would
        // leave Ctrl+arrow off (see Jetpack.stop). Turn them into a normal quit.
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        #endif
    }

    // Closing settings must not quit: the tools live in the menu bar and keep running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        state.jetpack.stop()
        state.comms.shutdownForTermination() // AirPods back to normal audio
        state.mcp.stop()
        #if !SNAPSHOT
        try? FileManager.default.removeItem(at: Wallhaven.cache)
        #endif
    }

    // The user may have added or deleted pictures in Finder meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) {
        state.folderChanges += 1
    }

    // Opening Spacesuit again from Finder or Spotlight shows settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        state.openSettings()
        return false
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Clicking "Spacesuit 0.2.0 is available" shows the page with the Update button.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let isUpdate = response.notification.request.identifier == Updates.notificationID
        DispatchQueue.main.async { [self] in
            if isUpdate { state.pane = .about; state.openSettings() }
            completionHandler()
        }
    }
}

enum Pane: Hashable { case jetpack, visor, comms, general, about }

@MainActor
@Observable
final class AppState {
    static let settingsWindowID = "settings"

    let jetpack = Jetpack()
    let visor = Visor()
    #if SNAPSHOT
    // Drawn from a made-up headset: snapshots never touch CoreAudio or the mic.
    let comms = Comms(previewHeadset: BluetoothHeadsetDevice(
        outputDeviceID: 1, inputDeviceID: 2, name: "AirPods Pro", outputUID: "snapshot",
        transportType: kAudioDeviceTransportTypeBluetooth, stereoHFPSupported: true, stereoHFPAllowed: true,
        stereoHFPEnabled: true, formatSettable: true, currentProfileRaw: nil, nominalSampleRate: 48_000,
        isOutputRunning: true, isInputRunning: false, isDefaultOutput: true),
        previewState: .activeHighStereo, previewEnabled: true, previewKeeperHolding: true)
    #else
    let comms = Comms()
    #endif
    /// Tool calls from AI agents run the same actions as the menu and settings.
    @ObservationIgnored private(set) lazy var mcp = MCP { [unowned self] command in
        try await MCP.perform(command, jetpack: jetpack, visor: visor, comms: comms)
    }
    let updates = Updates()
    var showingReleaseNotes = false
    var pane: Pane = .jetpack
    /// The setting a search result points at; the pane scrolls to it and tints it briefly.
    var highlight: String?
    /// Bumped when the wallpapers folder may have changed (a download, or coming back from
    /// Finder), so views that check files on disk check again.
    var folderChanges = 0

    var appearance: String = UserDefaults.standard.string(forKey: "appearance") ?? "auto" {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance"); applyAppearance() }
    }

    /// Set by any SwiftUI view that has one, so AppKit callbacks can open the window.
    @ObservationIgnored var openWindow: OpenWindowAction? {
        didSet { if settingsWanted { openSettings() } }
    }
    /// Settings was asked for while the app was still starting, before any view could open it.
    @ObservationIgnored private var settingsWanted = false

    /// What clicking a search result does: show the pane, then the content scrolls to the setting and tints it.
    func reveal(_ setting: String, in pane: Pane) {
        self.pane = pane
        // Not animated: the setting's row is usually created in this same update (another pane),
        // and a row created under withAnimation never showed its tint. The fade-out still animates.
        highlight = setting
    }

    func openSettings() {
        settingsWanted = openWindow == nil
        NSApp.activate()
        openWindow?(id: Self.settingsWindowID)
    }

    func showReleaseNotes() {
        pane = .about
        showingReleaseNotes = true
        openSettings()
    }

    // Both open the About page, which shows how it goes.
    func checkForUpdates() {
        pane = .about
        openSettings()
        updates.checkNow()
    }

    func installUpdate() {
        pane = .about
        openSettings()
        updates.install()
    }

    func applyAppearance() {
        NSApp.appearance = switch appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    /// Starts a fresh copy once this one has exited, so the new one gets the
    /// Accessibility grant (macOS reads it at process start) and our hotkeys.
    func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"",
                          Bundle.main.bundlePath]
        // Couldn't start the helper: stay open rather than quit with nothing to bring us back.
        guard (try? task.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

/// The helmet in the menu bar, drawn as a template image so it follows the menu bar's color.
/// The visor goes hollow when every tool is off; a badge shows when Comms is on but the AirPods
/// aren't in High Stereo.
struct MenuBarIcon: View {
    @Environment(AppState.self) private var state
    @Environment(\.openWindow) private var openWindow

    /// Rendered once each from the same shape the About page uses.
    @MainActor static let lit = render(lit: true)
    @MainActor static let unlit = render(lit: false)
    @MainActor static let belowHighStereo = render(lit: true, badge: true)

    @MainActor private static func render(lit: Bool, badge: Bool = false) -> NSImage {
        // The badge sits on the helmet's top-right edge, with a gap cut around it so it reads as a
        // separate dot in a one-color template image.
        let helmet = HelmetMark(size: 18, lineWidth: 1.6, color: .black, lit: lit)
        let mark = ZStack(alignment: .topTrailing) {
            if badge {
                helmet.mask(BadgeGap().fill(style: FillStyle(eoFill: true)))
                Circle().frame(width: 4.5, height: 4.5).padding(1.25)
            } else {
                helmet
            }
        }
        let renderer = ImageRenderer(content: mark)
        renderer.scale = 2
        // Into a plain bitmap: nsImage draws through Metal, which takes over 100 MB for a 36 x 36 pixel icon.
        var bitmap: NSImage?
        renderer.render(rasterizationScale: 2) { size, draw in
            guard let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.scaleBy(x: 2, y: 2)
            draw(context)
            bitmap = context.makeImage().map { NSImage(cgImage: $0, size: size) }
        }
        let image = bitmap ?? renderer.nsImage ?? NSImage()
        image.isTemplate = true
        image.accessibilityDescription = badge ? "Spacesuit, AirPods not in High Stereo"
            : lit ? "Spacesuit" : "Spacesuit, all tools off"
        return image
    }

    private var image: NSImage {
        if state.comms.isEnabled && state.comms.state.isBelowHighStereo { return Self.belowHighStereo }
        return state.jetpack.enabled || state.visor.rotating || state.comms.isEnabled ? Self.lit : Self.unlit
    }

    var body: some View {
        Image(nsImage: image)
            .onAppear { state.openWindow = openWindow }
    }
}

/// Everything but a 7 pt circle in the top-right corner, centred on the badge.
private struct BadgeGap: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(r)
        p.addEllipse(in: CGRect(x: r.maxX - 7, y: r.minY, width: 7, height: 7))
        return p
    }
}
