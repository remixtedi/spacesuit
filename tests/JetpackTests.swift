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

private let proxy = OpaquePointer(bitPattern: 1)!

private func dock(_ phase: GesturePhase, motion: Int64) -> CGEvent {
    let ev = CGEvent(source: nil)!
    ev.setIntegerValueField(fieldCGSEventType, value: kCGSEventDockControl)
    ev.setIntegerValueField(fieldGestureHIDType, value: kIOHIDEventTypeDockSwipe)
    ev.setIntegerValueField(fieldGesturePhase, value: phase.rawValue)
    ev.setIntegerValueField(fieldSwipeMotion, value: motion)
    return ev  // zero progress and velocity: the tap never switches (posts nothing)
}

// A Dock swipe whose end arrives without the "horizontal" motion field must still end
// tracking; otherwise every later trackpad gesture is swallowed.
func test_swipe_end_without_motion_stops_tracking() {
    swipeActive = true
    defer { swipeActive = false; resetSwipeState() }
    _ = swipeCallback(proxy, .null, dock(.began, motion: kCGGestureMotionHorizontal), nil)
    check(swipeTracking, "a horizontal swipe starts tracking")
    _ = swipeCallback(proxy, .null, dock(.ended, motion: 0), nil)
    check(!swipeTracking, "its end stops tracking even without the motion field")
}

// The companion tap must be on exactly while the callback would swallow gesture events. Off too
// early leaks them to apps; left on, every touch on the trackpad waits for us again.
func test_companion_tap_is_on_only_during_a_swipe() {
    let realEnable = enableCompanion
    var on = false
    enableCompanion = { on = $0 }
    swipeActive = true
    defer { swipeActive = false; resetSwipeState(); enableCompanion = realEnable }
    let gesture = CGEvent(source: nil)!
    gesture.setIntegerValueField(fieldCGSEventType, value: kCGSEventGesture)
    func send(_ phase: GesturePhase, _ motion: Int64) { _ = swipeCallback(proxy, .null, dock(phase, motion: motion), nil) }
    func expect(_ wanted: Bool, _ what: String) {
        check(on == wanted, "\(what): companion tap \(wanted ? "on" : "off")")
        check((swipeCallback(proxy, .null, gesture, nil) == nil) == wanted, "\(what): gesture events \(wanted ? "swallowed" : "passed")")
    }
    let horizontal = kCGGestureMotionHorizontal, vertical: Int64 = 2

    send(.began, vertical); expect(false, "vertical swipe")
    let waysOut: [(String, () -> Void)] = [
        ("end", { send(.ended, horizontal) }),
        ("end without motion", { send(.ended, 0) }),
        ("cancel", { send(.cancelled, horizontal) }),
        ("swipe tap timed out", { _ = swipeCallback(proxy, .tapDisabledByTimeout, gesture, nil) }),
        ("setting off", {
            let jetpack = Jetpack(setShortcutsOff: { _ in })
            jetpack.enabled = false // applies the settings, as every switch on the page does
            swipeActive = true
        }),
    ]
    defer { UserDefaults.standard.removeObject(forKey: "jetpack.enabled") }
    for (name, leave) in waysOut {
        send(.began, horizontal); expect(true, "swipe before \(name)")
        send(.changed, horizontal); expect(true, "moving before \(name)")
        // macOS reporting the companion tap off, even late, must not end the swipe.
        _ = companionCallback(proxy, .tapDisabledByUserInput, gesture, nil); expect(true, "companion report before \(name)")
        leave(); expect(false, name)
    }

    // A lost end: the next swipe starts normally and its end cleans up.
    send(.began, horizontal); send(.began, horizontal); expect(true, "swipe after a lost end")
    send(.ended, horizontal); expect(false, "end after a lost end")
}

// macOS can turn the swipe tap off without telling us. Gesture events must get through while it is off.
func test_gestures_pass_while_the_swipe_tap_is_silently_off() {
    swipeActive = true
    defer { swipeActive = false; resetSwipeState(); swipeTap = nil }
    let gesture = CGEvent(source: nil)!
    gesture.setIntegerValueField(fieldCGSEventType, value: kCGSEventGesture)
    _ = swipeCallback(proxy, .null, dock(.began, motion: kCGGestureMotionHorizontal), nil)
    check(companionCallback(proxy, .null, gesture, nil) == nil, "swallowed during a swipe")
    swipeTap = CFMachPortCreate(nil, { _, _, _, _ in }, nil, nil) // not a tap, so it reads as off
    check(companionCallback(proxy, .null, gesture, nil) != nil, "passed while the swipe tap is off")
    check(swipeTracking, "the swipe goes on once the tap is back")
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
