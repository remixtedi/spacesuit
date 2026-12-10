import Cocoa

// App follow: Cmd+Tab or a Dock click on an app whose windows are all on another
// desktop jumps there with Jetpack's switch, before macOS starts its own slide.
// The technique and its guards follow Space Rabbit (see NOTICE); the code is ours.

// MARK: - Decisions (pure, tested)

/// One of the app's windows. `normal` is layer 0; `spaces` is every desktop it is on.
struct AppWindow {
    let normal: Bool
    let onScreen: Bool
    let spaces: [UInt64]
}

/// Desktop to jump to, or nil to stay. `windows` is front to back.
func followTarget(windows: [AppWindow], visibleSpaces: Set<UInt64>) -> UInt64? {
    let known = windows.filter { $0.onScreen || ($0.spaces.count > 0 && $0.spaces != [0]) }
    let normal = known.filter(\.normal)
    // Helper windows (Finder's desktop, menu bar items) only when there are no normal ones.
    let group = normal.isEmpty ? known.filter { !$0.normal } : normal
    // Visible right now, or on every desktop: activation needs no switch.
    if group.contains(where: { $0.onScreen || $0.spaces.count > 1 }) { return nil }
    // Off screen but its desktop is showing: minimized or hidden, macOS stays put too.
    if group.contains(where: { visibleSpaces.contains($0.spaces[0]) }) { return nil }
    return group.first?.spaces[0]
}

/// Keeps follow from chasing its own switch or a Ctrl+arrow switch.
struct FollowGate {
    static let echoWindow: TimeInterval = 0.3
    static let afterUserSwitch: TimeInterval = 0.3
    // activeSpaceDidChange arrives only once the switch settles, slides included.
    static let ownLanding: TimeInterval = 1.5

    private var lastPid: pid_t = -1
    private var lastFollow = Date.distantPast
    private var lastTarget: UInt64 = 0

    mutating func allows(pid: pid_t, now: Date, lastUserSwitch: Date) -> Bool {
        // macOS can announce the app again once our switch settles. Any other app
        // means the user moved on, so the echo guard ends there.
        if pid == lastPid {
            if now.timeIntervalSince(lastFollow) <= Self.echoWindow { return false }
        } else {
            lastPid = -1
        }
        return now.timeIntervalSince(lastUserSwitch) > Self.afterUserSwitch
    }

    mutating func followed(pid: pid_t, space: UInt64, now: Date) {
        lastPid = pid
        lastFollow = now
        lastTarget = space
    }

    /// A desktop change that is follow's own landing. Every other change counts as
    /// the user's, so follow does not chase the app macOS activates there.
    func isOwnSpaceChange(to space: UInt64, now: Date) -> Bool {
        space == lastTarget && now.timeIntervalSince(lastFollow) <= Self.ownLanding
    }
}

// MARK: - Live reads

/// Desktop showing on each display right now.
func visibleSpaces() -> Set<UInt64> {
    let displays = SLSCopyManagedDisplaySpaces(cid)?.takeRetainedValue() as? [[String: Any]] ?? []
    return Set(displays.compactMap { ($0["Current Space"] as? [String: Any])?["id64"] as? NSNumber }
        .map(\.uint64Value))
}

/// The app's windows front to back, with the desktops each one is on.
func appWindows(pid: pid_t) -> [AppWindow] {
    let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { window in
        guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
        let spaces = SLSCopySpacesForWindows(cid, 0x7, [NSNumber(value: id)] as CFArray)?
            .takeRetainedValue() as? [NSNumber] ?? []
        return AppWindow(normal: (window[kCGWindowLayer as String] as? Int ?? 0) == 0,
                         onScreen: (window[kCGWindowIsOnscreen as String] as? Bool) ?? false,
                         spaces: spaces.map(\.uint64Value))
    }
}

/// Mission Control or App Exposé is showing. It navigates on its own; a switch from
/// us would land back where it started.
func overviewOpen() -> Bool {
    if needsAugmentation {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let sizes = NSScreen.screens.compactMap { screen -> CGSize? in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
                .map { CGDisplayBounds($0).size }
        }
        return overviewWindowShowing(windows, displaySizes: sizes)
    }
    // macOS 26 still names the overview's Space.
    let spaces = SLSCopySpaces(cid, 1 | 8)?.takeRetainedValue() as? [NSNumber] ?? []
    return spaces.contains { space in
        let name = SLSSpaceCopyName(cid, space.uint64Value)?.takeRetainedValue() as String?
        return name == "mission-control" || name == "show-front"
    }
}

/// On macOS 27 the overview no longer has a named Space. It shows as a WindowManager
/// window at layer 19 covering a whole display (the technique from Space Rabbit).
func overviewWindowShowing(_ windows: [[String: Any]], displaySizes: [CGSize]) -> Bool {
    windows.contains { window in
        guard window[kCGWindowOwnerName as String] as? String == "WindowManager",
              (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 19,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
        return displaySizes.contains { abs($0.width - rect.width) <= 1 && abs($0.height - rect.height) <= 1 }
    }
}

/// The pointer is over one of the app's visible windows, at any layer.
func pointerInsideWindow(of pid: pid_t) -> Bool {
    guard let point = CGEvent(source: nil)?.location,
          let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
    else { return false }
    return list.contains { window in
        guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
        return rect.contains(point)
    }
}

/// A mouse button went down in the last half second.
func clickedJustNow() -> Bool {
    let since = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
    return min(since(.leftMouseDown), since(.rightMouseDown)) < 0.5
}
