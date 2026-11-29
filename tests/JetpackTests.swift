import CoreGraphics
import Foundation

// Jetpack must only ever turn back on the macOS Ctrl+arrow shortcuts it turned off itself.

func test_never_restores_shortcuts_it_did_not_turn_off() {
    UserDefaults.standard.set(false, forKey: "jetpack.systemShortcutsTurnedOff")
    var calls: [Bool] = []
    let jetpack = Jetpack(setShortcutsOff: { calls.append($0) })
    jetpack.stop()
    check(calls.isEmpty, "quitting leaves shortcuts the user turned off alone, got \(calls)")
}

func test_restores_shortcuts_it_turned_off_once() {
    UserDefaults.standard.set(true, forKey: "jetpack.systemShortcutsTurnedOff")
    var calls: [Bool] = []
    let jetpack = Jetpack(setShortcutsOff: { calls.append($0) })
    jetpack.stop()
    jetpack.stop()
    check(calls == [false], "turns them back on exactly once, got \(calls)")
    check(!UserDefaults.standard.bool(forKey: "jetpack.systemShortcutsTurnedOff"), "remembers they are back on")
}

// A Dock swipe whose end arrives without the "horizontal" motion field must still end
// tracking; otherwise every later trackpad gesture is swallowed.
func test_swipe_end_without_motion_stops_tracking() {
    swipeActive = true
    defer { swipeActive = false; resetSwipeState() }
    func dock(_ phase: GesturePhase, motion: Int64) -> CGEvent {
        let ev = CGEvent(source: nil)!
        ev.setIntegerValueField(fieldCGSEventType, value: kCGSEventDockControl)
        ev.setIntegerValueField(fieldGestureHIDType, value: kIOHIDEventTypeDockSwipe)
        ev.setIntegerValueField(fieldGesturePhase, value: phase.rawValue)
        ev.setIntegerValueField(fieldSwipeMotion, value: motion)
        return ev  // zero progress and velocity: the tap never switches (posts nothing)
    }
    let proxy = OpaquePointer(bitPattern: 1)!
    _ = swipeCallback(proxy, .null, dock(.began, motion: kCGGestureMotionHorizontal), nil)
    check(swipeTracking, "a horizontal swipe starts tracking")
    _ = swipeCallback(proxy, .null, dock(.ended, motion: 0), nil)
    check(!swipeTracking, "its end stops tracking even without the motion field")
}

// Shortcuts the user already turned off must stay off after Jetpack quits.
func test_leaves_shortcuts_the_user_turned_off() {
    UserDefaults.standard.set(false, forKey: "jetpack.systemShortcutsTurnedOff")
    var calls: [Bool] = []
    let jetpack = Jetpack(setShortcutsOff: { calls.append($0) }, shortcutsOn: { false })
    jetpack.setSystemShortcutsOff(true)
    jetpack.stop()
    check(calls.isEmpty, "never touches shortcuts that were already off, got \(calls)")

    let live = Jetpack(setShortcutsOff: { calls.append($0) }, shortcutsOn: { true })
    live.setSystemShortcutsOff(true)
    live.stop()
    check(calls == [true, false], "turns live ones off, then back on at quit, got \(calls)")
}
