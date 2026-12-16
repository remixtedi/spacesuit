import AppKit
import AVFoundation
import CoreAudio
import Foundation


final class CommsBluetoothHeadsetFlagFixture {
    init() {}

    func headset(
        name: String = "AirPods Pro 3",
        modelUID: String? = nil,
        shsp: Bool,
        shal: Bool?,
        shen: Bool,
        btfo: Bool = true,
        isDefault: Bool = false
    ) -> BluetoothHeadsetDevice {
        BluetoothHeadsetDevice(
            outputDeviceID: 1,
            inputDeviceID: 2,
            name: name,
            outputUID: "\(name):output",
            modelUID: modelUID,
            transportType: kAudioDeviceTransportTypeBluetooth,
            stereoHFPSupported: shsp,
            stereoHFPAllowed: shal,
            stereoHFPEnabled: shen,
            formatSettable: btfo,
            currentProfileRaw: BluetoothAudioProfile.a2dp.rawValue,
            nominalSampleRate: 48_000,
            isOutputRunning: false,
            isInputRunning: false,
            isDefaultOutput: isDefault
        )
    }
}


// A Bluetooth keyboard/mouse is connected: BTAudioHALPlugin reports shsp=1, shal=0, shen=0.
func test_comms_hid_blocked_headset_is_not_reported_as_unsupported() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let d = t.headset(shsp: true, shal: false, shen: false)
    checkTrue(d.isBlockedByHID)
    checkFalse(d.canUseStereoHFP)
}

// shen=0 only means the current HFP codec isn't stereo (e.g. in A2DP); it must not block enabling.
func test_comms_shen_zero_does_not_block_when_allowed() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let d = t.headset(shsp: true, shal: true, shen: false)
    checkFalse(d.isBlockedByHID)
    checkTrue(d.canUseStereoHFP)
}

// AirPods Max 2 report shsp=1, shal=1 and, unlike AirPods Pro, shen=1 while still in A2DP.
func test_comms_air_pods_max2_flags_are_usable() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let d = t.headset(name: "don’s AirPods Max 2", modelUID: "202d 4c", shsp: true, shal: true, shen: true)
    checkTrue(d.canUseStereoHFP)
    checkFalse(d.isBlockedByHID)
    checkTrue(d.isAirPodsMax)
}

func test_comms_air_pods_max_detection_uses_product_id_then_name() {
    let t = CommsBluetoothHeadsetFlagFixture()
    // Renamed AirPods Max 2 are still recognized by product ID.
    checkTrue(t.headset(name: "Studio Cans", modelUID: "202D 4c", shsp: true, shal: true, shen: true).isAirPodsMax)
    // Unknown or missing model UID falls back to the name.
    checkTrue(t.headset(name: "AirPods Max", modelUID: nil, shsp: true, shal: true, shen: true).isAirPodsMax)
    checkFalse(t.headset(name: "AirPods Pro 3", modelUID: "2027 4c", shsp: true, shal: true, shen: false).isAirPodsMax)
    checkFalse(t.headset(name: "Studio Cans", modelUID: nil, shsp: true, shal: true, shen: false).isAirPodsMax)
}

func test_comms_headset_symbol_matches_model() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let max = t.headset(name: "AirPods Max 2", modelUID: "202d 4c", shsp: true, shal: true, shen: true)
    let pro = t.headset(name: "AirPods Pro 3", shsp: true, shal: true, shen: false)
    checkEqual(HeadsetSymbol.name(for: max), "airpodsmax")
    checkEqual(HeadsetSymbol.name(for: pro), "airpodspro")
    checkEqual(HeadsetSymbol.name(for: nil), "airpodspro")
}

func test_comms_missing_shal_falls_back_to_capability_flags() {
    let t = CommsBluetoothHeadsetFlagFixture()
    checkTrue(t.headset(shsp: true, shal: nil, shen: false).canUseStereoHFP)
    checkFalse(t.headset(shsp: true, shal: nil, shen: true).isBlockedByHID)
}

func test_comms_unsupported_headset_is_neither_usable_nor_hid_blocked() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let d = t.headset(shsp: false, shal: false, shen: false)
    checkFalse(d.isBlockedByHID)
    checkFalse(d.canUseStereoHFP)
    checkFalse(t.headset(shsp: true, shal: true, shen: true, btfo: false).canUseStereoHFP)
}

func test_comms_discovery_order_puts_usable_then_hid_blocked_then_unsupported() {
    let t = CommsBluetoothHeadsetFlagFixture()
    let unsupportedDefault = t.headset(name: "Beats", shsp: false, shal: nil, shen: false, isDefault: true)
    let blocked = t.headset(name: "AirPods Max", shsp: true, shal: false, shen: false)
    let usableB = t.headset(name: "B AirPods", shsp: true, shal: true, shen: false)
    let usableADefault = t.headset(name: "Z AirPods", shsp: true, shal: true, shen: true, isDefault: true)
    let usableA = t.headset(name: "A AirPods", shsp: true, shal: true, shen: false)

    let sorted = [unsupportedDefault, blocked, usableB, usableADefault, usableA]
        .sorted(by: BluetoothHeadsetDevice.discoveryOrder)
    checkEqual(sorted.map(\.name), ["Z AirPods", "A AirPods", "B AirPods", "AirPods Max", "Beats"])
}

func test_comms_blocked_state_badge() {
    let state = CommsState.blockedByBluetoothHID(devices: ["Magic Keyboard"])
    checkEqual(state.badgeText, "Blocked by BT HID")
    checkFalse(state.isTransitioning)
    checkFalse(state.isActivelyEngaged)
}

// The menu bar badge: on, but not in 48 kHz.
func test_comms_below_high_stereo_states() {
    checkTrue(CommsState.blockedByBluetoothHID(devices: []).isBelowHighStereo)
    checkTrue(CommsState.activeLowOrDegraded(sampleRate: 16_000).isBelowHighStereo)
    checkTrue(CommsState.activeLowOrDegraded(sampleRate: 24_000).isBelowHighStereo)
    checkFalse(CommsState.activeLowOrDegraded(sampleRate: 0).isBelowHighStereo, "rate not known yet")
    for state: CommsState in [.off, .enabling, .activeHighStereo, .pendingAudioPause, .noSupportedDevice,
                              .pausedForIdleOrLock(reason: "Idle")] {
        checkFalse(state.isBelowHighStereo)
    }
}

final class CommsBluetoothHIDRecordFixture {
    init() {}

    func record(_ product: String?, _ transport: String?, page: Int?, usage: Int?) -> HIDDeviceRecord {
        HIDDeviceRecord(product: product, transport: transport, primaryUsagePage: page, primaryUsage: usage)
    }
}


func test_comms_keeps_connected_bluetooth_input_devices_deduped_in_order() {
    let t = CommsBluetoothHIDRecordFixture()
    let records = [
        t.record("Alex’s Magic Keyboard", "Bluetooth", page: 1, usage: 6),
        t.record("Alex’s Magic Keyboard", "Bluetooth", page: 12, usage: 1), // consumer keys, same device
        t.record("Alex’s Magic Keyboard", "Bluetooth", page: 1, usage: 6),
        t.record("MX Master 3S", "BluetoothLowEnergy", page: 1, usage: 2),
        t.record("Magic Trackpad", "Bluetooth", page: 13, usage: 5),
        t.record("Xbox Wireless Controller", "BluetoothLowEnergy", page: 1, usage: 5),
        t.record("Arcade Stick", "bluetooth", page: 1, usage: 4),
        t.record("Pen Tablet", "Bluetooth", page: 1, usage: 1),
        t.record("Number Pad", "Bluetooth", page: 1, usage: 7),
    ]
    checkEqual(BluetoothHID.connectedDeviceNames(from: records), [
        "Alex’s Magic Keyboard",
        "MX Master 3S",
        "Magic Trackpad",
        "Xbox Wireless Controller",
        "Arcade Stick",
        "Pen Tablet",
        "Number Pad"
    ])
}

func test_comms_ignores_non_bluetooth_non_input_and_unnamed_devices() {
    let t = CommsBluetoothHIDRecordFixture()
    let records = [
        t.record("Apple Internal Keyboard / Trackpad", "SPI", page: 1, usage: 6),
        t.record("USB Keyboard", "USB", page: 1, usage: 6),
        t.record("Alex’s AirPods Pro 3", "Bluetooth", page: 12, usage: 1),
        t.record("Headset Controls", "BluetoothLowEnergy", page: 11, usage: 5),
        t.record("System Control", "Bluetooth", page: 1, usage: 0x80),
        t.record(nil, "Bluetooth", page: 1, usage: 6),
        t.record("  ", "Bluetooth", page: 1, usage: 2),
        t.record("No Transport", nil, page: 1, usage: 6),
        t.record("No Page", "Bluetooth", page: nil, usage: 6),
        t.record("No Usage", "Bluetooth", page: 1, usage: nil),
    ]
    checkEqual(BluetoothHID.connectedDeviceNames(from: records), [])
}

@MainActor
final class CommsBluetoothHIDControllerFixture {
    var teardowns: [() -> Void] = []

    var hardware: ScriptedHeadsetHardware!

    var keeper: RecordingInputKeeper!

    /// Notifications Comms posted, as "title: body".
    var notifications: [String] = []
    var notificationAccessGranted = true

    init() {
        hardware = ScriptedHeadsetHardware()
        keeper = RecordingInputKeeper(hardware: hardware)
    }

    func makeController(
        hidLister: FakeHIDLister,
        hidRefreshInterval: TimeInterval = 60
    ) -> Comms {
        let suite = "CommsHIDTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        teardowns.append { defaults.removePersistentDomain(forName: suite) }

        var volume = StereoHFPTransitionConfig.default
        volume.fadeOutDuration = 0.01
        volume.fadeOutSteps = 2
        volume.fadeOutMaxDuration = 0.02
        volume.postFadeOutSettle = 0
        volume.entryFadeInDuration = 0.01
        volume.entryFadeInSteps = 2
        volume.entrySettleDelay = 0.05
        volume.volumeSyncInterval = 0.01
        volume.volumeSyncTimeout = 0.1
        volume.rebalanceCheckDelays = []
        var timing = HighStereoTimingConfig.default
        timing.audioPauseRecheckDelay = 0.03
        timing.postEngageRefreshDelays = []

        let controller = Comms(
            hardware: hardware,
            inputKeeper: keeper,
            defaults: defaults,
            timing: timing,
            volumeConfig: volume,
            micAuthorization: { .authorized },
            requestNotificationAccess: { [unowned self] done in done(self.notificationAccessGranted) },
            postNotification: { [unowned self] title, body in self.notifications.append("\(title): \(body)") },
            integratesWithSystem: false,
            hidLister: hidLister,
            hidRefreshInterval: hidRefreshInterval
        )
        waitUntil("first device scan") { controller.selectedHeadset != nil }
        return controller
    }

    func tearDown() { teardowns.forEach { $0() } }
}


@MainActor func test_comms_blocked_by_hid_then_recovers_automatically_when_shal_returns() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    t.hardware.setStereoHFPAllowed(false)
    t.hardware.setStereoHFPEnabledFlag(false)
    let lister = FakeHIDLister.hid("Alex’s Magic Keyboard")
    let controller = t.makeController(hidLister: lister)

    controller.isEnabled = true
    waitUntil("reports HID block with device names") {
        controller.state == .blockedByBluetoothHID(devices: ["Alex’s Magic Keyboard"])
    }
    checkEqual(controller.connectedHIDDevices, ["Alex’s Magic Keyboard"])
    checkTrue(controller.selectedHeadset?.isBlockedByHID == true)
    checkEqual(t.hardware.btfoWrites, [], "btfo=1 must not be sent while shal=0")

    // Keyboard disconnects: BTAudioHALPlugin flips shal back to 1 and the 'shal' listener rescans.
    t.hardware.setStereoHFPAllowed(true)
    waitUntil("re-engages at 48 kHz") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(controller.connectedHIDDevices, [])
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_keyboard_connecting_while_engaged_releases_then_reengages() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    let lister = FakeHIDLister.hid("MX Keys")
    let controller = t.makeController(hidLister: lister)
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    t.hardware.setStereoHFPAllowed(false)
    waitUntil("blocked and released") {
        controller.state == .blockedByBluetoothHID(devices: ["MX Keys"]) && t.hardware.btfoWrites == [1, 0]
    }
    checkTrue(controller.isEnabled, "the user's toggle stays on so it can recover")
    checkFalse(controller.isKeeperHolding)

    // Let the release finish landing in 'tacl' before the keyboard goes away.
    waitUntil("back in A2DP") { t.hardware.profileName == "tacl" }
    t.hardware.setStereoHFPAllowed(true)
    waitUntil("re-engaged") { controller.state == .activeHighStereo && t.hardware.btfoWrites == [1, 0, 1] }
    checkFalse(t.hardware.recordedEvents.contains { $0.contains("ignored") }, "\(t.hardware.recordedEvents)")
}

@MainActor func test_comms_shen_zero_with_shal_one_engages_normally() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    t.hardware.setStereoHFPEnabledFlag(false)
    let lister = FakeHIDLister.hid()
    let controller = t.makeController(hidLister: lister)
    checkNotEqual(controller.state, .noSupportedDevice)

    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo }
    checkEqual(lister.fetchCount, 0, "no HID lookup when nothing is blocked")
}

@MainActor func test_comms_blocked_while_off_still_shows_blocked_state() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    t.hardware.setStereoHFPAllowed(false)
    let controller = t.makeController(hidLister: FakeHIDLister(names: nil))
    waitUntil("blocked with unknown names") { controller.state == .blockedByBluetoothHID(devices: []) }
    checkFalse(controller.isEnabled)
}

@MainActor func test_comms_hid_name_lookup_is_cached_across_listener_storms() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    t.hardware.setStereoHFPAllowed(false)
    let lister = FakeHIDLister.hid("Magic Mouse")
    let controller = t.makeController(hidLister: lister, hidRefreshInterval: 60)
    waitUntil("names fetched") { controller.connectedHIDDevices == ["Magic Mouse"] }

    for _ in 0..<20 {
        t.hardware.fireListeners()
        controller.refreshDevices()
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    checkEqual(lister.fetchCount, 1)
}

// The diagnostics readout names the profile in plain words; an unknown profile falls back to its FourCC.
func test_comms_audio_mode_label_names_profile_and_rate() {
    func device(_ profile: UInt32?, _ rate: Double) -> BluetoothHeadsetDevice {
        BluetoothHeadsetDevice(
            outputDeviceID: 1, inputDeviceID: 2, name: "AirPods Pro 3", outputUID: "out",
            transportType: kAudioDeviceTransportTypeBluetooth, stereoHFPSupported: true, stereoHFPAllowed: true,
            stereoHFPEnabled: true, formatSettable: true, currentProfileRaw: profile, nominalSampleRate: rate,
            isOutputRunning: false, isInputRunning: false, isDefaultOutput: true
        )
    }
    let sco = BluetoothAudioProfile.sco.rawValue
    checkEqual(device(sco, 48_000).audioModeLabel, "High Stereo")
    checkEqual(device(sco, 24_000).audioModeLabel, "Low Stereo")
    checkEqual(device(sco, 16_000).audioModeLabel, "Mono")
    checkEqual(device(BluetoothAudioProfile.a2dp.rawValue, 48_000).audioModeLabel, "Normal Audio")
    checkEqual(device(BluetoothAudioProfile.routedElsewhere.rawValue, 48_000).audioModeLabel, "Another Device (hnet)")
    checkEqual(device(nil, 0).audioModeLabel, "Unknown")
}

// The headset picker shows each headset's status after its name.
func test_comms_picker_status_per_headset() {
    func device(shsp: Bool = true, shal: Bool? = true, btfo: Bool = true, _ profile: BluetoothAudioProfile?, _ rate: Double = 48_000) -> BluetoothHeadsetDevice {
        BluetoothHeadsetDevice(
            outputDeviceID: 1, inputDeviceID: 2, name: "AirPods Pro 3", outputUID: "out",
            transportType: kAudioDeviceTransportTypeBluetooth, stereoHFPSupported: shsp, stereoHFPAllowed: shal,
            stereoHFPEnabled: true, formatSettable: btfo, currentProfileRaw: profile?.rawValue, nominalSampleRate: rate,
            isOutputRunning: false, isInputRunning: false, isDefaultOutput: true
        )
    }
    checkEqual(device(.sco).pickerStatus, "High Stereo · 48 kHz")
    checkEqual(device(.sco, 24_000).pickerStatus, "Low Stereo · 24 kHz")
    checkEqual(device(.a2dp).pickerStatus, "Normal Audio")
    checkEqual(device(shal: false, .a2dp).pickerStatus, "Blocked by a Bluetooth keyboard or mouse")
    checkEqual(device(shsp: false, btfo: false, .a2dp).pickerStatus, "Unsupported")
    checkEqual(device(.routedElsewhere).pickerStatus, "In use on another device")
}
