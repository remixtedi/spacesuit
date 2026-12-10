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

    private var lastPid: pid_t = -1
    private var lastFollow = Date.distantPast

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

    mutating func followed(pid: pid_t, now: Date) {
        lastPid = pid
        lastFollow = now
    }
}
