import Foundation

// Turns the system's own animated "Move left/right a space" shortcuts
// (Ctrl+Left/Right, symbolic hotkeys 79 and 81) off or back on. While they are on
// they take Ctrl+arrow before Jetpack sees it. Ported from noswoosh (see
// NOTICE) without the `defaults` and `killall` calls.
//
// Live state only, never the saved com.apple.symbolichotkeys preferences: the change
// ends at logout, so a crash or deleting Spacesuit can't leave Ctrl+arrow dead for good.
// Spacesuit turns them off again each time it starts.

@_silgen_name("SLSSetSymbolicHotKeyEnabled")
func SLSSetSymbolicHotKeyEnabled(_ hotKey: Int32, _ enabled: Bool) -> Int32

@_silgen_name("SLSIsSymbolicHotKeyEnabled")
func SLSIsSymbolicHotKeyEnabled(_ hotKey: Int32) -> Bool

/// Either shortcut is live right now. Both off means the user turned them off, not us.
func ctrlArrowShortcutsOn() -> Bool {
    SLSIsSymbolicHotKeyEnabled(79) || SLSIsSymbolicHotKeyEnabled(81)
}

/// Turning off remembers which of the two were on, so turning on gives back only those:
/// a shortcut the user had switched off stays off.
func setCtrlArrowShortcuts(enabled: Bool) {
    if isTestBuild { fatalError("tests must pass Jetpack(setShortcutsOff:) a fake; this changes the real shortcuts") }
    let key = "jetpack.systemShortcutsWeTurnedOff"
    let both: [Int] = [79, 81]
    if enabled {
        // Nothing saved (turned off by an older version): both, as before.
        let ours = UserDefaults.standard.array(forKey: key) as? [Int] ?? both
        for hotKey in ours where both.contains(hotKey) {
            _ = SLSSetSymbolicHotKeyEnabled(Int32(hotKey), true)
        }
        UserDefaults.standard.removeObject(forKey: key)
    } else {
        let ours = both.filter { SLSIsSymbolicHotKeyEnabled(Int32($0)) }
        UserDefaults.standard.set(ours, forKey: key)
        for hotKey in ours {
            _ = SLSSetSymbolicHotKeyEnabled(Int32(hotKey), false)
        }
    }
}
