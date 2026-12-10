import Cocoa

// App follow decisions: where to go when an app becomes active, and when to stay quiet.

func w(_ normal: Bool, _ onScreen: Bool, _ spaces: [UInt64], minimized: Bool = false) -> AppWindow {
    AppWindow(normal: normal, onScreen: onScreen, spaces: spaces, minimized: minimized)
}

func test_follow_target_offscreen_elsewhere_goes() {
    check(followTarget(windows: [w(true, false, [5]), w(true, false, [6])], visibleSpaces: [1]) == 5, "frontmost off-screen")
}

func test_follow_target_onscreen_stays() {
    check(followTarget(windows: [w(true, true, [1]), w(true, false, [5])], visibleSpaces: [1]) == nil, "already visible")
}

func test_follow_target_all_desktops_stays() {
    check(followTarget(windows: [w(true, false, [1, 2, 3])], visibleSpaces: [1]) == nil, "all desktops")
}

func test_follow_target_minimized_here_stays() {
    check(followTarget(windows: [w(true, false, [1]), w(true, false, [5])], visibleSpaces: [1]) == nil, "minimized here")
}

func test_follow_target_no_normal_windows_uses_others() {
    check(followTarget(windows: [w(false, false, [4])], visibleSpaces: [1]) == 4, "helper window desktop")
    check(followTarget(windows: [], visibleSpaces: [1]) == nil, "no windows")
    check(followTarget(windows: [w(true, false, []), w(true, false, [0])], visibleSpaces: [1]) == nil, "unknown spaces ignored")
}

func test_follow_gate_echo_and_suppression() {
    var gate = FollowGate(); let t = Date()
    gate.followed(pid: 42, space: 5, now: t)
    check(!gate.allows(pid: 42, now: t + 0.2, lastUserSwitch: .distantPast), "echo of own follow")
    check(gate.allows(pid: 42, now: t + 0.4, lastUserSwitch: .distantPast), "after echo window")
    check(!gate.allows(pid: 7, now: t + 1, lastUserSwitch: t + 0.8), "right after Ctrl+arrow")
}

func test_follow_gate_other_app_clears_echo() {
    var gate = FollowGate(); let t = Date()
    gate.followed(pid: 42, space: 5, now: t)
    check(gate.allows(pid: 7, now: t + 0.1, lastUserSwitch: .distantPast), "other app allowed")
    check(gate.allows(pid: 42, now: t + 0.2, lastUserSwitch: .distantPast), "echo cleared by other app")
}

func test_follow_gate_knows_its_own_space_change() {
    var gate = FollowGate(); let t = Date()
    gate.followed(pid: 42, space: 5, now: t)
    check(gate.isOwnSpaceChange(to: 5, now: t + 1), "follow's own landing")
    check(!gate.isOwnSpaceChange(to: 6, now: t + 1), "another desktop")
    check(!gate.isOwnSpaceChange(to: 5, now: t + 2), "too late to be ours")
}

// macOS 27 names no Space "mission-control"; the overview shows as a WindowManager
// window at layer 19 the size of a display.
func test_overview_window_marks_mission_control() {
    let screen = CGSize(width: 1512, height: 982)
    func win(_ owner: String, _ layer: Int, _ size: CGSize) -> [String: Any] {
        [kCGWindowOwnerName as String: owner, kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowBounds as String: CGRect(origin: .zero, size: size).dictionaryRepresentation]
    }
    check(overviewWindowShowing([win("WindowManager", 19, screen)], displaySizes: [screen]), "overview overlay")
    check(!overviewWindowShowing([win("WindowManager", 14, screen)], displaySizes: [screen]), "spaces bar alone")
    check(!overviewWindowShowing([win("Finder", 19, screen)], displaySizes: [screen]), "other owner")
    check(!overviewWindowShowing([win("WindowManager", 19, CGSize(width: 300, height: 200))], displaySizes: [screen]), "not display-sized")
}

// Minimized windows look like windows on another desktop to CGWindowList.
// Cmd+Tab to an app whose windows are all minimized stays and restores one here.
func test_follow_minimized_elsewhere_stays_and_restores() {
    let discord = [w(true, false, [3], minimized: true), w(false, false, [3])]
    check(followTarget(windows: discord, visibleSpaces: [1]) == nil, "no jump to a minimized window's desktop")
    check(restoresMinimized(windows: discord), "restore it here instead")
    check(restoresMinimized(windows: [w(true, false, [], minimized: true)]), "minimized with no known desktop")
}

func test_follow_minimized_plus_real_window_goes() {
    let windows = [w(true, false, [3], minimized: true), w(true, false, [5])]
    check(followTarget(windows: windows, visibleSpaces: [1]) == 5, "jump to the window that is not minimized")
    check(!restoresMinimized(windows: windows), "no restore")
    check(!restoresMinimized(windows: []), "no windows, nothing to restore")
    check(!restoresMinimized(windows: [w(true, true, [1])]), "visible window, nothing to restore")
}
