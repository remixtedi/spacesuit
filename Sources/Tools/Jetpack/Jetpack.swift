import Carbon.HIToolbox
import Cocoa
import Observation

// Jetpack inside Spacesuit: Ctrl+Left/Right hotkey and 3-finger swipe, both
// feeding switchSpace(right:). Ported from noswoosh (see NOTICE). Each part follows
// a setting and can be turned off without a restart.

@Observable
final class Jetpack {
    private let defaults = UserDefaults.standard

    var enabled: Bool { didSet { save(enabled, "jetpack.enabled"); apply() } }
    var keyboard: Bool { didSet { save(keyboard, "jetpack.keyboard"); apply() } }
    var swipe: Bool { didSet { save(swipe, "jetpack.swipe"); apply() } }
    var stayOnEmptyDesktops: Bool { didSet { save(stayOnEmptyDesktops, "jetpack.stayOnEmpty"); apply() } }
    var turnOffSystemShortcuts: Bool { didSet { save(turnOffSystemShortcuts, "jetpack.systemShortcutsOff"); apply() } }
    var follow: Bool { didSet { save(follow, "jetpack.follow") } }
    var speed: JetpackSpeed { didSet { defaults.set(speed.rawValue, forKey: "jetpack.speed"); apply() } }

    /// Accessibility permission, re-checked every 2 s so a grant or a removal shows up.
    private(set) var trusted = AXIsProcessTrusted()
    /// Permission was granted after launch. macOS checks it once at process start,
    /// so the swipe tap only works after a restart.
    private(set) var needsRestart = false
    private(set) var desktops: DesktopStrip?

    /// On and able to work.
    var running: Bool { enabled && trusted && !needsRestart }

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var hotKeyHandlerInstalled = false
    private var systemShortcutsOff = UserDefaults.standard.bool(forKey: "jetpack.systemShortcutsTurnedOff")
    private let applySystemShortcutsOff: (Bool) -> Void
    private let systemShortcutsOn: () -> Bool
    private var trustTimer: Timer?
    // Invisible 1-pixel window the yank guard puts on an empty desktop. Activating an
    // app pulls you to its windows unless it has one here, and Spacesuit's Settings
    // window may be open on another desktop.
    @ObservationIgnored private lazy var anchor: NSPanel = {
        let panel = AnchorPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                                styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Joins the desktop that is showing, not the one it last sat on.
        panel.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        return panel
    }()
    private var prompted = false
    private var followGate = FollowGate()
    // Desktop as of the last activeSpaceDidChange we handled.
    private var settledSpace: UInt64 = 0

    /// `setShortcutsOff` changes macOS's own Ctrl+arrow shortcuts and `shortcutsOn` reads them; tests pass fakes.
    init(setShortcutsOff: @escaping (Bool) -> Void = { setCtrlArrowShortcuts(enabled: !$0) },
         shortcutsOn: @escaping () -> Bool = ctrlArrowShortcutsOn) {
        applySystemShortcutsOff = setShortcutsOff
        systemShortcutsOn = shortcutsOn
        func bool(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        enabled = bool("jetpack.enabled")
        keyboard = bool("jetpack.keyboard")
        swipe = bool("jetpack.swipe")
        stayOnEmptyDesktops = bool("jetpack.stayOnEmpty")
        turnOffSystemShortcuts = bool("jetpack.systemShortcutsOff")
        follow = bool("jetpack.follow")
        speed = JetpackSpeed.stored(UserDefaults.standard.object(forKey: "jetpack.speed"))
    }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.activeSpaceChanged() }
        // Once another app is in front the anchor has done its job; left behind, it
        // would stop Settings from bringing you to its window.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.anchor.orderOut(nil) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.appActivated(pid: app.processIdentifier)
        }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkTrust() }
        refreshDesktops()
        settledSpace = activeSpaceID()
        // The live state may not match the saved flag (a crash, then a new login), so
        // give the keys back first; apply() turns them off again if it should.
        setSystemShortcutsOff(false)
        apply()
    }

    /// Gives the keys back to macOS when Spacesuit quits.
    func stop() {
        setSystemShortcutsOff(false)
    }

    // MARK: - Applying settings

    private func apply() {
        let on = running
        switchSpeed = speed
        let hotKeys = setHotKeys(on && keyboard)
        setSwipe(on && swipe)
        // Only while our hotkey can take over; otherwise Ctrl+arrow would do nothing.
        setSystemShortcutsOff(hotKeys && turnOffSystemShortcuts)
        if enabled && !trusted && !prompted {
            // Adds Spacesuit to the Accessibility list and shows the system prompt, once per launch.
            prompted = true
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private func save(_ value: Bool, _ key: String) { defaults.set(value, forKey: key) }

    // Remembered across launches so we only ever turn back on what we turned off,
    // never shortcuts the user disabled. Internal for tests.
    func setSystemShortcutsOff(_ off: Bool) {
        guard systemShortcutsOff != off else { return }
        // Already off: the user did it, so there is nothing for us to give back later.
        // shortcut: one of the two off counts as on, and quitting turns both back on.
        if off && !systemShortcutsOn() { return }
        systemShortcutsOff = off
        defaults.set(off, forKey: "jetpack.systemShortcutsTurnedOff")
        applySystemShortcutsOff(off)
    }

    // MARK: - Accessibility

    private func checkTrust() {
        let now = AXIsProcessTrusted()
        guard now != trusted else { return }
        trusted = now
        // Granted: the swipe tap needs a fresh process. Removed: apply() turns
        // everything off and gives Ctrl+arrow back to macOS, so the keys never go dead.
        if now { needsRestart = true }
        apply()
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Empty-desktop yank guard

    // Landing on a Space with no normal windows makes macOS activate some other app.
    // If that app's window is on another Space, the Dock follows it there ~400 ms
    // later and you are pulled off the Space you chose. Taking activation ourselves
    // the moment we land on an empty Space stops it: we have no windows on it, so
    // there is nothing to follow. Needs activation policy .accessory.
    private func activeSpaceChanged() {
        settledSpace = activeSpaceID()
        refreshDesktops()
        anchor.orderOut(nil)
        // Covers slides and landings that end after switchSpace's own stamp.
        if !followGate.isOwnSpaceChange(to: activeSpaceID(), now: Date()) { lastUserSwitch = Date() }
        if running && stayOnEmptyDesktops && !spaceHasWindows(activeSpaceID()) {
            anchor.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            anchor.makeKey()
        }
    }

    func refreshDesktops() {
        desktops = desktopStrip()
    }

    // MARK: - App follow

    // Cheap checks first; the window census runs only when it might lead somewhere.
    private func appActivated(pid: pid_t) {
        let now = Date()
        // Spacesuit itself activates on empty desktops (stayOnEmptyDesktops); never chase our own window.
        guard running && follow, pid != getpid(),
              // Landing on a desktop, macOS activates some app before it tells us the
              // desktop changed. That activation is macOS's, not a Cmd+Tab: never chase it.
              activeSpaceID() == settledSpace,
              followGate.allows(pid: pid, now: now, lastUserSwitch: lastUserSwitch),
              !overviewOpen(),
              // The pointer is on a window of this app the user can see (a PiP video, a
              // palette): they clicked it, so no switch. Not gated on click timing: clicks
              // on Ardia's PiP never update the session's last-mouse-down time.
              !pointerInsideWindow(of: pid)
        else { return }
        let windows = appWindows(pid: pid)
        if restoresMinimized(windows: windows) { return restoreMinimizedWindow(pid: pid) }
        guard let target = followTarget(windows: windows, visibleSpaces: visibleSpaces()) else { return }
        // No app.activate(): the activation already under way brings the window forward.
        if switchTo(space: target) { followGate.followed(pid: pid, space: target, now: now) }
    }

    // MARK: - Ctrl+Left / Ctrl+Right hotkey

    // Carbon hotkeys: macOS delivers only these two key combinations to us.
    /// Returns whether both hotkeys are registered now.
    private func setHotKeys(_ on: Bool) -> Bool {
        if !on {
            hotKeyRefs.forEach { UnregisterEventHotKey($0) }
            hotKeyRefs = []
            return false
        }
        guard hotKeyRefs.isEmpty else { return true }
        if !hotKeyHandlerInstalled {
            hotKeyHandlerInstalled = true
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                          eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                  EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard hotKeyID.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }
                switchSpace(right: hotKeyID.id == 2)
                return noErr
            }, 1, &eventType, nil, nil)
        }
        for (id, keyCode) in [(UInt32(1), UInt32(kVK_LeftArrow)), (UInt32(2), UInt32(kVK_RightArrow))] {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: id)
            if RegisterEventHotKey(keyCode, UInt32(controlKey), hotKeyID,
                                   GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                hotKeyRefs.append(ref)
            }
        }
        // One key without the other: drop both, so the next apply() tries again and
        // macOS keeps its own shortcuts meanwhile.
        if hotKeyRefs.count < 2 {
            hotKeyRefs.forEach { UnregisterEventHotKey($0) }
            hotKeyRefs = []
        }
        return !hotKeyRefs.isEmpty
    }

    // MARK: - 3-finger swipe

    private func setSwipe(_ on: Bool) {
        swipeActive = on
        if on && swipeTap == nil { installSwipeTap() }
        if let tap = swipeTap { CGEvent.tapEnable(tap: tap, enable: on) }
        if !on { resetSwipeState() }
    }
}

private final class AnchorPanel: NSPanel {
    // Borderless panels refuse key status by default; the anchor must hold it.
    override var canBecomeKey: Bool { true }
}

let hotKeySignature = OSType(0x5348_4F50) // 'SHOP'

// MARK: - Swipe tap (C callback, so its state is global)

// A real swipe's direction is the sign of its progress (on .changed) or velocity
// (on .ended): positive is right, on macOS 26 and 27, with Natural scrolling on
// or off (measured upstream on 27.0). This is deliberately NOT the sign we post
// on 27 (see makeAugmentedDockEvent): reading and posting use opposite
// conventions there. Do not "tidy" them to match; flipping this side inverts
// every trackpad swipe.
func isRightSwipe(_ direction: Double) -> Bool {
    direction > 0
}

var swipeActive = false
// Only a swipe turns the companion tap on, and every way out of a swipe turns it off.
var swipeTracking = false { didSet { enableCompanion(swipeTracking) } }
var swipeFired = false
var swipeTap: CFMachPort?
var companionTap: CFMachPort?
// A variable so tests can watch it without a real tap.
var enableCompanion: (Bool) -> Void = { on in
    if let t = companionTap { CGEvent.tapEnable(tap: t, enable: on) }
}

func resetSwipeState() { swipeTracking = false; swipeFired = false }

// Sees only gesture (29) and Dock-control (30) events; never keys or the mouse.
// Horizontal Dock swipes are swallowed and replaced by the instant switch.
// Vertical swipes (Mission Control, App Exposé) and everything else pass through.
let swipeCallback: CGEventTapCallBack = { _, type, ev, _ in
    let pass = Unmanaged.passUnretained(ev)

    if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
        resetSwipeState()
        if swipeActive, AXIsProcessTrusted(), let t = swipeTap { CGEvent.tapEnable(tap: t, enable: true) }
        return pass
    }
    guard swipeActive else { return pass }

    let et = ev.getIntegerValueField(fieldCGSEventType)

    // Our own synthetic events: let them through.
    if (et == kCGSEventDockControl || et == kCGSEventGesture)
        && ev.getIntegerValueField(.eventSourceUserData) == jetpackEventTag {
        return pass
    }

    // Once tracking, every Dock swipe event is ours whatever its motion field says, so an
    // end that arrives without "horizontal" still ends tracking. Otherwise swipeTracking
    // would stay on and every trackpad gesture below would be swallowed.
    if et == kCGSEventDockControl
        && ev.getIntegerValueField(fieldGestureHIDType) == kIOHIDEventTypeDockSwipe
        && (swipeTracking || ev.getIntegerValueField(fieldSwipeMotion) == kCGGestureMotionHorizontal) {
        switch ev.getIntegerValueField(fieldGesturePhase) {
        case GesturePhase.began.rawValue:
            swipeTracking = true; swipeFired = false
            return nil
        case GesturePhase.changed.rawValue:
            if swipeTracking && !swipeFired {
                let p = ev.getDoubleValueField(fieldSwipeProgress)
                if p != 0 { swipeFired = true; switchSpace(right: isRightSwipe(p)) }
            }
            return swipeTracking ? nil : pass
        case GesturePhase.ended.rawValue:
            let wasTracking = swipeTracking
            if swipeTracking && !swipeFired {
                let v = ev.getDoubleValueField(fieldSwipeVelocityX)
                if v != 0 { switchSpace(right: isRightSwipe(v)) }
            }
            resetSwipeState()
            // On 27, let the real end event through with its motion zeroed so the
            // Dock can close its own gesture state after our switch.
            if needsAugmentation && wasTracking {
                ev.setDoubleValueField(fieldSwipeVelocityX, value: 0)
                ev.setDoubleValueField(fieldSwipeVelocityY, value: 0)
                ev.setDoubleValueField(fieldSwipeProgress, value: 0)
                return pass
            }
            return wasTracking ? nil : pass
        case GesturePhase.cancelled.rawValue:
            resetSwipeState()
            return nil
        default:
            return swipeTracking ? nil : pass
        }
    }

    // Companion gesture events of a swipe we are replacing.
    if et == kCGSEventGesture && swipeTracking { return nil }
    return pass
}

// The companion tap has its own callback: macOS also reports a tap we turned off ourselves,
// and a late report must not reset the next swipe.
let companionCallback: CGEventTapCallBack = { proxy, type, ev, info in
    if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
        if swipeTracking, AXIsProcessTrusted() { enableCompanion(true) }
        return Unmanaged.passUnretained(ev)
    }
    // macOS can turn the swipe tap off without a word. Until the timer below repairs it, nobody
    // sees the swipe end, so gesture events must not be swallowed.
    if let t = swipeTap, !CGEvent.tapIsEnabled(tap: t) { return Unmanaged.passUnretained(ev) }
    return swipeCallback(proxy, type, ev, info)
}

private func addTap(_ types: [Int64], _ callback: @escaping CGEventTapCallBack) -> CFMachPort? {
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                      eventsOfInterest: types.reduce(0) { $0 | CGEventMask(1) << $1 },
                                      callback: callback, userInfo: nil) else { return nil }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    return tap
}

func installSwipeTap() {
    // Every touch on the trackpad makes gesture events, and macOS holds each one until a tap
    // answers. They matter only during a swipe, so their tap is off the rest of the time.
    companionTap = companionTap ?? addTap([kCGSEventGesture], companionCallback)
    enableCompanion(false)
    // Made second, so it sits in front: gesture events behind a swipe's start wait for our
    // answer to it, and by then the companion tap is on.
    // No companion tap: one tap for both.
    guard let tap = addTap(companionTap == nil ? [kCGSEventGesture, kCGSEventDockControl] : [kCGSEventDockControl],
                           swipeCallback) else {
        return // Fails until Accessibility is granted and Spacesuit restarted.
    }
    swipeTap = tap
    // macOS can disable a tap under load without telling the callback. Check every
    // 5 s so swipes don't silently stop until the next restart.
    Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { _ in
        if swipeActive, AXIsProcessTrusted(), !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }
}
