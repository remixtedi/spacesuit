#if SNAPSHOT
import CoreAudio
import SwiftUI

// Dev-only (scripts/build.sh --snapshot): renders every pane in light and dark,
// plus the menu bar dropdown, to PNGs in $SPACESUIT_SNAPSHOT_DIR, then quits.
// The app draws its own views, so no Screen Recording permission is needed.
@MainActor
enum Snapshot {
    /// Made-up headsets for the guide's AirPods check: waiting, blocked by a keyboard, unsupported.
    private static func guideCheckStates() -> [(String, Comms)] {
        func headset(_ name: String, supported: Bool, allowed: Bool) -> BluetoothHeadsetDevice {
            BluetoothHeadsetDevice(
                outputDeviceID: 1, inputDeviceID: 2, name: name, outputUID: "snapshot-\(name)",
                transportType: kAudioDeviceTransportTypeBluetooth, stereoHFPSupported: supported,
                stereoHFPAllowed: allowed, stereoHFPEnabled: false, formatSettable: supported,
                currentProfileRaw: BluetoothAudioProfile.a2dp.rawValue, nominalSampleRate: 48_000,
                isOutputRunning: false, isInputRunning: false, isDefaultOutput: true)
        }
        return [
            ("waiting", Comms(previewHeadset: nil, previewState: .noSupportedDevice, previewEnabled: false,
                              previewKeeperHolding: false)),
            ("blocked", Comms(previewHeadset: headset("AirPods Pro", supported: true, allowed: false),
                              previewState: .blockedByBluetoothHID(devices: ["Magic Keyboard"]), previewEnabled: false,
                              previewKeeperHolding: false, previewHIDDevices: ["Magic Keyboard"])),
            ("unsupported", Comms(previewHeadset: headset("AirPods (2nd generation)", supported: false, allowed: true),
                                  previewState: .noSupportedDevice, previewEnabled: false, previewKeeperHolding: false)),
        ]
    }

    static func run(_ state: AppState) {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SPACESUIT_SNAPSHOT_DIR"] ?? "/tmp")
        let panes: [(Pane, String)] = [(.jetpack, "jetpack"), (.visor, "visor"), (.comms, "comms"),
                                      (.general, "general"), (.about, "about")]
        var steps: [() -> Void] = [{ state.openSettings() }]
        for appearance in ["light", "dark"] {
            steps.append { state.appearance = appearance }
            for (pane, name) in panes {
                steps.append { state.pane = pane }
                steps.append { capture(window(), to: dir.appendingPathComponent("\(appearance)-\(name).png")) }
            }
            steps.append {
                let host = NSHostingView(rootView: MenuContent().environment(state)
                    .background(Theme.windowBackground))
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.appearance = NSApp.appearance
                capture(host, to: dir.appendingPathComponent("\(appearance)-menu.png"))
            }
            // The setup guide is a sheet (its own window), so each step is drawn on its own.
            for step in 0..<4 {
                steps.append {
                    let host = NSHostingView(rootView: CommsSetupGuide(model: state.comms, step: step).environment(state))
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.appearance = NSApp.appearance
                    capture(host, to: dir.appendingPathComponent("\(appearance)-comms-guide-\(step + 1).png"))
                }
            }
            // "Connect an AI app" with MCP on: one row added, one CLI missing. Made-up statuses;
            // the snapshot never runs the user's claude or codex.
            steps.append {
                let connections = MCPConnections(previewHelper: "/Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp",
                                                 status: [.claudeCode: .added, .codex: .notFound])
                let host = NSHostingView(rootView: ConnectAIApps(connections: connections, enabled: true)
                    .environment(state).padding(24).frame(width: 640).background(Theme.windowBackground))
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.appearance = NSApp.appearance
                capture(host, to: dir.appendingPathComponent("\(appearance)-general-connect.png"))
            }
            // The "Check your AirPods" step in the states other than ready.
            for (name, comms) in guideCheckStates() {
                steps.append {
                    let host = NSHostingView(rootView: CommsSetupGuide(model: comms, step: 1).environment(state))
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.appearance = NSApp.appearance
                    capture(host, to: dir.appendingPathComponent("\(appearance)-comms-guide-2-\(name).png"))
                }
            }
        }
        // A newer version is out: the sidebar, the About page and the menu offer it.
        for appearance in ["light", "dark"] {
            steps.append { state.appearance = appearance; state.pane = .visor; state.updates.available = "9.9.9" }
            steps.append { capture(window(), to: dir.appendingPathComponent("\(appearance)-sidebar-update.png")) }
        }
        steps.append {
            let views: [(AnyView, String)] = [(AnyView(AboutPane().frame(width: 640)), "about-update"), (AnyView(MenuContent()), "menu-update")]
                + [(AnyView(ReleaseNotesView()), "release-notes")]
            for (view, name) in views {
                let host = NSHostingView(rootView: view.environment(state).background(Theme.windowBackground))
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.appearance = NSApp.appearance
                capture(host, to: dir.appendingPathComponent("\(name).png"))
            }
            state.updates.available = nil
        }
        // Search results picked through the same call the button makes (steps are 0.4 s apart):
        // from another tool's page, then quickly another result back on the first page, then faded.
        steps.append { state.appearance = "light"; state.pane = .jetpack }
        steps.append { state.reveal("Shuffle order", in: .visor) }
        steps.append { expectTint(capture(window(), to: dir.appendingPathComponent("reveal-other-page.png"))) }
        steps.append { state.reveal("Stay on empty desktops", in: .jetpack) }
        steps.append { capture(window(), to: dir.appendingPathComponent("reveal-quick-second.png")) }
        // The fade starts 1.6 s after the search result was picked, later while other windows cover this one.
        for _ in 0..<8 { steps.append {} }
        // Not a capture: cacheDisplay still draws the tint after its fade, when the screen no longer shows it.
        steps.append { if state.highlight != nil { fail("reveal: search highlight did not fade") } }
        steps.append {
            for (image, name) in [(MenuBarIcon.lit, "menubar-icon"), (MenuBarIcon.unlit, "menubar-icon-off"),
                                  (MenuBarIcon.belowHighStereo, "menubar-icon-below-high-stereo")] {
                let url = dir.appendingPathComponent("\(name).png")
                if let tiff = image.tiffRepresentation {
                    try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
        // The window's close button must only close the window: tools keep running in the menu bar.
        // Only the close button is shown; minimize and zoom are hidden.
        steps.append {
            guard let window = settingsWindow() else { return fail("settings window not found") }
            if window.standardWindowButton(.miniaturizeButton)?.isHidden == false
                || window.standardWindowButton(.zoomButton)?.isHidden == false {
                return fail("minimize or zoom button is showing")
            }
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                   object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { if !finished { fail("closing the window quit the app") } }
            }
            window.standardWindowButton(.closeButton)?.performClick(nil)
        }
        steps.append {
            guard settingsWindow()?.isVisible != true else { return fail("window did not close") }
            print("ok: window closed, app still running")
        }
        steps.append { state.openSettings() } // what "Settings…" in the menu does
        steps.append {
            guard let window = settingsWindow(), window.isVisible else { return fail("Settings… did not reopen the window") }
            guard window.standardWindowButton(.zoomButton)?.isHidden == true,
                  window.standardWindowButton(.miniaturizeButton)?.isHidden == true
            else { return fail("reopened window shows minimize or zoom") }
            print("ok: Settings… reopened the window, close button only")
        }
        steps.append { finished = true; NSApp.terminate(nil) }
        for (i, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 0.4) { MainActor.assumeIsolated(step) }
        }
    }

    private static var finished = false

    private static func settingsWindow() -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains(AppState.settingsWindowID) == true }
    }

    private static func window() -> NSView? { settingsWindow()?.contentView }

    private static func fail(_ message: String) {
        print("FAIL \(message)")
        exit(1)
    }

    @discardableResult
    private static func capture(_ view: NSView?, to url: URL) -> NSBitmapImageRep? {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("snapshot: nothing to capture for \(url.lastPathComponent)")
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("snapshot: \(url.path)")
        return rep
    }

    /// Fails the run when the search tint is missing, so a regression like the withAnimation one
    /// in AppState.reveal is caught without looking.
    private static func expectTint(_ rep: NSBitmapImageRep?) {
        guard let rep, hasSearchTint(rep) else { return fail("reveal: search highlight not drawn") }
    }

    // Accent at 14% over the light window background, as measured in a capture (sRGB).
    private static func hasSearchTint(_ rep: NSBitmapImageRep) -> Bool {
        for y in stride(from: 0, to: rep.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 4) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(c.redComponent * 255 - 255) < 4, abs(c.greenComponent * 255 - 235) < 4,
                   abs(c.blueComponent * 255 - 225) < 4 { return true }
            }
        }
        return false
    }
}
#endif
