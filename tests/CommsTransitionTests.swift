import AppKit
import AVFoundation
import CoreAudio
import Foundation


@MainActor
final class CommsHighStereoTransitionFixture {
    var teardowns: [() -> Void] = []

    var hardware: ScriptedHeadsetHardware!

    var keeper: RecordingInputKeeper!

    init() {
        hardware = ScriptedHeadsetHardware()
        keeper = RecordingInputKeeper(hardware: hardware)
    }

    static var fastVolumeConfig: StereoHFPTransitionConfig {
        var config = StereoHFPTransitionConfig.default
        config.fadeOutDuration = 0.01
        config.fadeOutSteps = 2
        config.fadeOutMaxDuration = 0.02
        config.postFadeOutSettle = 0
        config.entryFadeInDuration = 0.01
        config.entryFadeInSteps = 2
        config.entrySettleDelay = 0.05
        config.volumeSyncInterval = 0.01
        config.volumeSyncTimeout = 0.1
        config.rebalanceCheckDelays = []
        return config
    }

    static var timing: HighStereoTimingConfig {
        var timing = HighStereoTimingConfig.default
        timing.audioPauseRecheckDelay = 0.03
        timing.postEngageRefreshDelays = []
        timing.routedElsewhereRecheckInterval = 0.05
        return timing
    }

    func makeController() -> Comms {
        let suite = "CommsTransitionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        teardowns.append { defaults.removePersistentDomain(forName: suite) }
        let controller = Comms(
            hardware: hardware,
            inputKeeper: keeper,
            defaults: defaults,
            timing: CommsHighStereoTransitionFixture.timing,
            volumeConfig: CommsHighStereoTransitionFixture.fastVolumeConfig,
            micAuthorization: { .authorized },
            integratesWithSystem: false,
            hidLister: FakeHIDLister.hid()
        )
        waitUntil("first device scan") { controller.selectedHeadset != nil }
        return controller
    }

    func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    func index(of event: String, in events: [String], after start: Int = 0) -> Int? {
        events.indices.dropFirst(start).first { events[$0] == event }
    }

    func assertEngineWaitsForRoute() {
        let volume = StereoHFPVolumeController(hardware: hardware, config: CommsHighStereoTransitionFixture.fastVolumeConfig)
        let engine = HighStereoTransitionEngine(
            hardware: hardware,
            keeper: keeper,
            volume: volume,
            timing: CommsHighStereoTransitionFixture.timing,
            queue: DispatchQueue(label: "test.engine")
        )
        engine.noteRequest(generation: 1)

        let done = expectation(description: "engage outcome")
        engine.engage(
            outputID: ScriptedHeadsetHardware.outputID,
            inputID: ScriptedHeadsetHardware.inputID,
            holdInput: true,
            generation: 1
        ) { outcome in
            checkEqual(outcome, .routedElsewhere)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        checkEqual(hardware.btfoWrites, [])
        checkFalse(keeper.isHolding)
    }

    func assertLowSCOReturnRecovers(profileBecomesUnreadable: Bool) {
        hardware.latchesFormatWhileRoutedElsewhere = false
        let controller = makeController()
        controller.isEnabled = true
        waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }
        hardware.setRoutedElsewhere(true)
        waitUntil("takeover") { controller.state == .waitingForOtherDevice }
        if profileBecomesUnreadable {
            hardware.setProfileReadable(false)
        }
        waitUntil("release did not latch") {
            self.hardware.recordedEvents.contains("btfo=0 not latched (hnet)")
        }
        hardware.setProfile(.sco, sampleRate: 24_000)
        if profileBecomesUnreadable {
            hardware.setProfileReadable(true)
        }
        waitUntil("recovered") { controller.state == .activeHighStereo && controller.isKeeperHolding }
        checkEqual(hardware.btfoWrites, [1, 0, 0, 1])
        let events = hardware.recordedEvents
        guard let a2dp = index(of: "avcp=tacl", in: events),
              let engage = index(of: "btfo=1", in: events, after: a2dp) else {
            return checkFail("Expected A2DP before re-engage: \(events)")
        }
        checkLess(a2dp, engage)
    }

    func tearDown() { teardowns.forEach { $0() } }
}


@MainActor func test_comms_engaging_while_audio_plays_falls_back_to_waiting_for_pause_when_busy_engage_lands_low() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("busy engage lands low, releases and waits for a pause") {
        controller.state == .pendingAudioPause && t.hardware.btfoWrites == [1, 0]
    }
    checkEqual(controller.state.badgeText, "Pause audio for 48 kHz")

    t.hardware.fireListeners()
    t.spin(0.3)
    checkEqual(controller.state, .pendingAudioPause)
    checkEqual(t.hardware.btfoWrites, [1, 0])

    t.hardware.setOutputRunning(false)
    waitUntil("auto-engages once playback pauses") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
    checkEqual(t.hardware.currentSampleRate, 48_000)
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_engaging_while_audio_plays_engages48k_immediately_when_hardware_allows_it() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.busyEngageLandsHighStereo = true
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("engages while audio keeps playing") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(t.hardware.currentSampleRate, 48_000)

    t.hardware.fireListeners()
    t.spin(0.3)
    checkEqual(controller.state, .activeHighStereo)
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_air_pods_max2_falls_back_to_waiting_for_output_idle_then_engages48k() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.name = "don’s AirPods Max 2"
    t.hardware.modelUID = "202d 4c"
    t.hardware.setStereoHFPEnabledFlag(true)
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()
    checkEqual(controller.selectedHeadset?.isAirPodsMax, true)
    checkEqual(controller.selectedHeadset?.canUseStereoHFP, true)

    controller.isEnabled = true
    waitUntil("busy engage lands low and waits for output idle") {
        controller.state == .pendingAudioPause && t.hardware.btfoWrites == [1, 0]
    }

    t.hardware.setOutputRunning(false)
    waitUntil("engages once output IO stops") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
    checkEqual(t.hardware.currentSampleRate, 48_000)
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_busy_engage_race_starting_playback_before_hardware_queue_falls_back_to_waiting_for_pause() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    t.hardware.outputStartsAtNextIOCheck = true

    controller.isEnabled = true
    waitUntil("lands low, releases and waits for a pause") {
        controller.state == .pendingAudioPause && t.hardware.btfoWrites == [1, 0]
    }

    controller.isEnabled = false
    waitUntil("off") { controller.state == .off }
    controller.isEnabled = true
    checkEqual(controller.state, .pendingAudioPause)
    t.spin(0.3)
    checkEqual(t.hardware.btfoWrites, [1, 0])
}

@MainActor func test_comms_busy_engage_failure_persists_across_manual_toggles() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("busy engage lands low and falls back") {
        controller.state == .pendingAudioPause && t.hardware.btfoWrites == [1, 0]
    }

    for _ in 0..<2 {
        controller.isEnabled = false
        waitUntil("off") { controller.state == .off }
        controller.isEnabled = true
        checkEqual(controller.state, .pendingAudioPause)
        t.spin(0.2)
    }
    checkEqual(t.hardware.btfoWrites, [1, 0])

    t.hardware.setOutputRunning(false)
    waitUntil("engages once playback pauses") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

@MainActor func test_comms_successful_busy_engage_clears_busy_flag_so_later_low_stereo_does_not_disable_busy_engage() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.busyEngageLandsHighStereo = true
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("engages 48 kHz while audio plays") { controller.state == .activeHighStereo }

    t.hardware.dropToLowStereo()
    waitUntil("reports the 24 kHz drop") { controller.state == .activeLowOrDegraded(sampleRate: 24_000) }
    t.spin(0.2)
    checkEqual(t.hardware.btfoWrites, [1])

    controller.isEnabled = false
    waitUntil("off") { controller.state == .off }
    controller.isEnabled = true
    waitUntil("busy engage still allowed") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

@MainActor func test_comms_discovery_burst_when_input_appears_late_starts_keeper_once_without_exhausting_retries() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.keeper.startDelay = 0.3
    t.hardware.setInputPresent(false)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("reports High Stereo") { controller.state == .activeHighStereo }

    t.hardware.setInputPresent(true)
    for _ in 0..<10 {
        t.hardware.fireListeners()
        t.spin(0.02)
    }
    waitUntil("keeper holding") { controller.isKeeperHolding }
    t.spin(0.2)
    checkEqual(t.keeper.startCalls, 1)
    checkTrue(controller.isKeeperHolding)
}

@MainActor func test_comms_late_input_device_updates_active_input_id_even_when_prewarm_mic_is_off() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.inputStopDelay = 0.1
    t.hardware.setInputPresent(false)
    let controller = t.makeController()
    controller.prewarmMic = false

    controller.isEnabled = true
    waitUntil("reports High Stereo") { controller.state == .activeHighStereo }

    let scans = t.hardware.discoveries
    t.hardware.setInputPresent(true)
    waitUntil("input device discovered") {
        t.hardware.discoveries > scans && controller.selectedHeadset?.inputDeviceID != nil
    }

    t.hardware.setInputRunning(true)
    t.hardware.stopInputSoon()
    controller.isEnabled = false
    waitUntil("released") { controller.state == .off && t.hardware.profileName == "tacl" }
    let events = t.hardware.recordedEvents
    checkFalse(events.contains { $0.contains("ignored") }, "\(events)")
    checkEqual(t.hardware.btfoWrites, [1, 0])
}

@MainActor func test_comms_engine_rechecks_output_io_on_hardware_queue_before_btfo() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let volume = StereoHFPVolumeController(hardware: t.hardware, config: CommsHighStereoTransitionFixture.fastVolumeConfig)
    let engine = HighStereoTransitionEngine(
        hardware: t.hardware,
        keeper: t.keeper,
        volume: volume,
        timing: CommsHighStereoTransitionFixture.timing,
        queue: DispatchQueue(label: "test.engine")
    )
    // Playback started after the main actor's snapshot said idle.
    t.hardware.setOutputRunning(true)
    engine.noteRequest(generation: 1)

    let done = expectation(description: "engage outcome")
    engine.engage(
        outputID: ScriptedHeadsetHardware.outputID,
        inputID: ScriptedHeadsetHardware.inputID,
        holdInput: true,
        generation: 1
    ) { outcome in
        checkEqual(outcome, .outputBusy)
        done.fulfill()
    }
    wait(for: [done], timeout: 2)
    checkEqual(t.hardware.btfoWrites, [])
    checkFalse(t.keeper.isHolding)
}

// (b) A quick OFF -> ON must still run stopHolding + btfo=0, and wait for 'tacl' before btfo=1.
@MainActor func test_comms_rapid_off_on_completes_release_and_waits_for_a2_dp_before_reengaging() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.a2dpDelay = 0.15
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("first engage") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    controller.isEnabled = false
    checkEqual(controller.state, .disabling)
    controller.isEnabled = true

    waitUntil("re-engaged at 48 kHz", timeout: 5) {
        controller.state == .activeHighStereo && controller.isKeeperHolding && t.hardware.btfoWrites == [1, 0, 1]
    }

    let events = t.hardware.recordedEvents
    checkFalse(events.contains { $0.contains("ignored") }, "BTAudioHALPlugin would have ignored a write: \(events)")
    guard let firstStart = t.index(of: "keeper.start(avcp=tsco)", in: events),
          let stop = t.index(of: "keeper.stop", in: events, after: firstStart),
          let release = t.index(of: "btfo=0", in: events, after: stop),
          let backToA2DP = t.index(of: "avcp=tacl", in: events, after: release),
          let reengage = t.index(of: "btfo=1", in: events, after: backToA2DP),
          let secondStart = t.index(of: "keeper.start(avcp=tsco)", in: events, after: reengage)
    else {
        return checkFail("Unexpected transition order: \(events)")
    }
    checkLess(stop, release)
    checkLess(backToA2DP, reengage)
    checkLess(reengage, secondStart)
    checkEqual(t.hardware.callsOnMainThread, [])
}

// Turning off shows "Turning Off…" (and the menu spinner) until btfo=0 has landed in 'tacl'.
@MainActor func test_comms_disable_shows_disabling_until_release_finishes() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.a2dpDelay = 0.2
    let controller = t.makeController()

    controller.isEnabled = true
    checkEqual(controller.state, .enabling)
    checkTrue(controller.state.isTransitioning)
    waitUntil("engaged") { controller.state == .activeHighStereo }
    checkFalse(controller.state.isTransitioning)

    controller.isEnabled = false
    checkEqual(controller.state, .disabling)
    checkEqual(controller.state.badgeText, "Turning Off…")
    checkTrue(controller.state.isTransitioning)
    checkFalse(controller.state.isActivelyEngaged)

    waitUntil("release finished") { controller.state == .off }
    checkEqual(t.hardware.btfoWrites, [1, 0])
    checkEqual(t.hardware.profileName, "tacl")
    checkFalse(controller.state.isTransitioning)
}

// (c) InputKeeper must not race BTAudioHALPlugin's async SCO reconfigure.
@MainActor func test_comms_input_keeper_starts_only_after_profile_reaches_sco() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.scoDelay = 0.25
    let controller = t.makeController()

    controller.isEnabled = true
    checkEqual(controller.state, .enabling)
    waitUntil("keeper holding") { controller.isKeeperHolding }

    let events = t.hardware.recordedEvents
    guard let btfo = t.index(of: "btfo=1", in: events),
          let sco = t.index(of: "avcp=tsco", in: events),
          let start = events.firstIndex(where: { $0.hasPrefix("keeper.start") })
    else {
        return checkFail("Unexpected transition order: \(events)")
    }
    checkLess(btfo, sco)
    checkLess(sco, start)
    checkEqual(events[start], "keeper.start(avcp=tsco)")
    waitUntil("reports High Stereo") { controller.state == .activeHighStereo }
}

@MainActor func test_comms_instant_mic_starts_when_input_device_appears_after_engage() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setInputPresent(false)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("reports High Stereo") { controller.state == .activeHighStereo }
    t.spin(0.1)
    checkFalse(controller.isKeeperHolding)
    checkFalse(t.hardware.recordedEvents.contains { $0.hasPrefix("keeper.start") })

    t.hardware.setInputPresent(true)
    waitUntil("keeper holding") { controller.isKeeperHolding }
    checkTrue(t.hardware.recordedEvents.contains("keeper.start(avcp=tsco)"))
    checkEqual(t.hardware.btfoWrites, [1])
}

// AirPods come back to this Mac while an iPhone still owns their route, so 'avcp' reads 'hnet'.
// btfo=1 is accepted but never reaches 'tsco', and the route coming back may fire no listener.
@MainActor func test_comms_does_not_stick_on_switching_while_another_device_owns_the_air_pods() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    let controller = t.makeController()

    controller.isEnabled = true
    t.spin(2.0)
    checkNotEqual(controller.state, .enabling, "stuck on \"Switching…\" while another device owns the AirPods")

    t.hardware.setRoutedElsewhere(false, notify: false)
    waitUntil("engaged once the AirPods are back") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
}

// AirPods reconnect while an iPhone owns them: 'avcp' reads 'hnet', and btfo=1 would be accepted
// without ever reaching 'tsco', which used to leave the menu on "Switching…" until some unrelated
// property change happened to trigger a rescan.
@MainActor func test_comms_waits_while_another_device_owns_the_air_pods_then_engages_when_they_come_back() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("waiting for the other device") { controller.state == .waitingForOtherDevice }
    checkEqual(controller.state.badgeText, "In Use on Another Device")
    checkFalse(controller.state.isTransitioning)
    t.spin(0.3)
    checkEqual(t.hardware.btfoWrites, [])

    // The route coming back fires no listener; the slow recheck has to notice it.
    t.hardware.setRoutedElsewhere(false, notify: false)
    waitUntil("engaged once the AirPods are back") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(t.hardware.callsOnMainThread, [])
}

// The iPhone takes the AirPods while we're engaged and the Mac keeps a visible 'hnet' device.
@MainActor func test_comms_another_device_taking_over_releases_then_reengages_when_the_air_pods_come_back() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    t.hardware.setRoutedElsewhere(true)
    waitUntil("let go for the other device") {
        controller.state == .waitingForOtherDevice && !t.keeper.isHolding && t.hardware.btfoWrites == [1, 0]
    }
    let events = t.hardware.recordedEvents
    guard let stop = t.index(of: "keeper.stop", in: events),
          let release = t.index(of: "btfo=0", in: events, after: stop)
    else {
        return checkFail("Unexpected transition order: \(events)")
    }
    checkLess(stop, release)

    t.hardware.setRoutedElsewhere(false)
    waitUntil("re-engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
    checkFalse(t.hardware.recordedEvents.contains { $0.contains("ignored") })
}

// The route goes to another device right after btfo=1, before 'avcp' reaches 'tsco'.
@MainActor func test_comms_losing_the_route_mid_engage_does_not_stick_on_switching() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.scoDelay = 0.3
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("btfo=1 sent") { t.hardware.btfoWrites == [1] }
    t.hardware.setRoutedElsewhere(true)
    waitUntil("waiting for the other device instead of Switching…") {
        controller.state == .waitingForOtherDevice
    }

    t.hardware.setRoutedElsewhere(false, notify: false)
    waitUntil("engaged once the AirPods are back") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.profileName, "tsco")
}

@MainActor func test_comms_engine_sends_nothing_while_another_device_owns_the_air_pods() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    t.assertEngineWaitsForRoute()
}

@MainActor func test_comms_landing_in_low_stereo_recovers_once_when_output_is_idle() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.forcedLowStereoEngages = 1
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("recovered to 48 kHz", timeout: 5) {
        controller.state == .activeHighStereo && t.hardware.btfoWrites == [1, 0, 1]
    }
    checkEqual(t.hardware.currentSampleRate, 48_000)
    checkFalse(t.hardware.recordedEvents.contains { $0.contains("ignored") })
}

@MainActor func test_comms_low_stereo_recovery_runs_at_most_once_per_enable() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.forcedLowStereoEngages = 2
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("settles in Low Stereo after one recovery", timeout: 5) {
        controller.state == .activeLowOrDegraded(sampleRate: 24_000) && t.hardware.btfoWrites == [1, 0, 1]
    }
    t.hardware.fireListeners()
    t.spin(0.5)
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

@MainActor func test_comms_listener_storm_coalesces_into_few_scans_off_main_thread() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.discoveryDelay = 0.05
    let controller = t.makeController()
    let before = t.hardware.discoveries

    for _ in 0..<50 {
        t.hardware.fireListeners()
        controller.refreshDevices()
    }
    t.spin(0.4)

    // One scan in flight plus one pending rescan.
    checkLessOrEqual(t.hardware.discoveries - before, 2)
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_shutdown_releases_synchronously() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    controller.shutdownForTermination()

    let events = t.hardware.recordedEvents
    checkEqual(t.hardware.btfoWrites, [1, 0])
    checkFalse(t.keeper.isHolding)
    checkFalse(events.contains { $0.contains("ignored") }, "\(events)")
}

@MainActor func test_comms_case_reconnect_adopts_already_active_high_stereo_sco() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1])

    // AirPods go into the case: device disappears while btfo=1 stays latched in BTAudioHALPlugin.
    t.hardware.setConnected(false)
    waitUntil("disconnected") { controller.state == .noSupportedDevice && !controller.isKeeperHolding }

    // AirPods come back out still in 48 kHz SCO, with the input shim initially absent.
    t.hardware.setInputPresent(false)
    t.hardware.setInputRunning(false)
    t.hardware.setConnected(true)
    waitUntil("adopted High Stereo on reconnect") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites, [1])

    // Once the input shim appears, InputKeeper starts automatically.
    t.hardware.setInputPresent(true)
    waitUntil("keeper resumed after reconnect") { controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1])

    // Disabling later still sends btfo=0 because the adopted session is tracked as engaged.
    controller.isEnabled = false
    waitUntil("released cleanly") { controller.state == .off }
    checkEqual(t.hardware.btfoWrites, [1, 0])
}

@MainActor func test_comms_orphaned_idle_low_sco_clears_btfo_and_recovers_high_stereo() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setProfile(.sco, sampleRate: 24_000)
    t.hardware.setInputRunning(false)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("cleared idle SCO and engaged High Stereo", timeout: 5) {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
    checkEqual(t.hardware.currentSampleRate, 48_000)
}

@MainActor func test_comms_external_mic_in_low_sco_waits_for_a2_dp() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setProfile(.sco, sampleRate: 16_000)
    t.hardware.setInputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("waits for active external mic session") { controller.state == .pendingMicReset }
    checkEqual(t.hardware.btfoWrites, [])

    // External call finishes and macOS drops back to A2DP.
    t.hardware.setInputRunning(false)
    t.hardware.setProfile(.a2dp, sampleRate: 48_000)
    waitUntil("engages High Stereo after call ends") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1])
}

@MainActor func test_comms_external_mic_ending_with_idle_low_sco_cycles_btfo_to_break_hang_timer() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    // After Battery Saver releases (btfo=0), currFormat is already 0 when an external app
    // opens the mic into 24 kHz SCO. Once the external mic stops, a bare btfo=0 would be
    // ignored by BTAudioHALPlugin; cycling btfo 1 -> 0 tears down eSCO immediately.
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    let t0 = Date()
    controller.evaluateIdleState(now: t0, userIdleSeconds: 5, externalMicActive: true)
    controller.evaluateIdleState(now: t0.addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)
    waitUntil("paused in Mic Idle with btfo=0") {
        controller.state == .pausedForIdleOrLock(reason: "Mic Idle") && t.hardware.profileName == "tacl"
    }
    checkEqual(t.hardware.btfoWrites, [1, 0])

    // External mic opens directly into 24 kHz SCO while currFormat is still 0.
    t.hardware.setInputRunning(true)
    t.hardware.setProfile(.sco, sampleRate: 24_000)
    controller.evaluateIdleState(now: t0.addingTimeInterval(17 * 60), userIdleSeconds: 1, externalMicActive: true)
    waitUntil("parks in pendingMicReset while external mic runs") { controller.state == .pendingMicReset }
    checkEqual(t.hardware.btfoWrites, [1, 0])

    // External mic stops, but BTAudioHALPlugin holds idle 24 kHz SCO on its ~2s hang timer.
    t.hardware.setInputRunning(false)
    t.hardware.fireListeners()
    waitUntil("breaks out of idle 24 kHz SCO and engages 48 kHz", timeout: 5) {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1, 0, 1])
    checkEqual(t.hardware.currentSampleRate, 48_000)
    checkFalse(t.hardware.recordedEvents.contains("btfo=0 ignored (currFormat already 0)"))
}

@MainActor func test_comms_external_mic_ending_with_latched_sco_retries_and_recovers() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setProfile(.sco, sampleRate: 16_000)
    t.hardware.setInputRunning(true)
    let controller = t.makeController()

    controller.isEnabled = true
    waitUntil("waits for active external mic session") { controller.state == .pendingMicReset }
    checkEqual(t.hardware.btfoWrites, [])

    // External call ends, but BTAudioHALPlugin stays in 16 kHz SCO because btfo=1 was latched.
    t.hardware.setInputRunning(false)
    t.hardware.fireListeners()
    waitUntil("recovers High Stereo once external mic stops", timeout: 5) {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

// Headset A is engaged; the user picks headset B, which an iPhone currently owns.
// A must be released, not left at btfo=1 with InputKeeper running behind B's "In Use" state.
@MainActor func test_comms_selecting_a_headset_owned_elsewhere_releases_the_engaged_one() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("A engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    t.hardware.connectOtherHeadset(profile: .routedElsewhere)
    controller.selectedOutputUID = "TEST:other"
    waitUntil("A released, B waiting for the other device") {
        controller.state == .waitingForOtherDevice && !t.keeper.isHolding && t.hardware.btfoWrites == [1, 0]
    }
    t.spin(0.2)
    checkEqual(t.hardware.btfoWrites, [1, 0])
    checkFalse(t.hardware.recordedEvents.contains { $0.hasPrefix("btfo@other") })
    checkEqual(controller.state, .waitingForOtherDevice)
    checkEqual(t.hardware.callsOnMainThread, [])
}

// An unreadable 'avcp' while waiting is not the route coming back: keep waiting, send nothing.
@MainActor func test_comms_unreadable_profile_while_waiting_keeps_waiting() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("waiting for the other device") { controller.state == .waitingForOtherDevice }

    t.hardware.setProfileReadable(false)
    t.spin(0.3)
    checkEqual(controller.state, .waitingForOtherDevice)
    checkEqual(t.hardware.btfoWrites, [])

    t.hardware.setRoutedElsewhere(false, notify: false)
    t.hardware.setProfileReadable(true, notify: false)
    waitUntil("engaged once 'avcp' reads 'tacl' again") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(t.hardware.callsOnMainThread, [])
}

// Engage starts in idle 24 kHz SCO; the route moves to another device during the settle sleep.
// The first read sees SCO, the post-settle read sees the takeover.
@MainActor func test_comms_engine_rereads_the_route_after_the_idle_sco_settle() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setProfile(.sco, sampleRate: 24_000)
    t.hardware.scriptedProfileReads = [
        BluetoothAudioProfile.sco.rawValue,
        BluetoothAudioProfile.routedElsewhere.rawValue
    ]
    t.assertEngineWaitsForRoute()
}

// Battery Saver: the iPhone held the AirPods past the mic idle timeout. When they come back,
// Comms re-engages and must get a fresh idle window instead of releasing on the next tick.
@MainActor func test_comms_battery_saver_starts_a_fresh_idle_window_when_the_air_pods_come_back() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    // Last mic use was 16 minutes ago (Battery Saver releases after 15).
    controller.evaluateIdleState(now: Date().addingTimeInterval(-16 * 60), userIdleSeconds: 5, externalMicActive: true)

    t.hardware.setRoutedElsewhere(true)
    waitUntil("let go for the other device") {
        controller.state == .waitingForOtherDevice && t.hardware.btfoWrites == [1, 0]
    }
    t.hardware.setRoutedElsewhere(false)
    waitUntil("re-engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    controller.evaluateIdleState(now: Date(), userIdleSeconds: 5, externalMicActive: false)
    t.spin(0.2)
    checkEqual(controller.state, .activeHighStereo)
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

// While waiting for the route, a Bluetooth keyboard blocks Stereo HFP. Engaging isn't possible,
// so the 'hnet' recheck must stop instead of rescanning every interval, and re-arm afterwards.
@MainActor func test_comms_waiting_for_the_route_stops_polling_while_blocked_and_re_arms_afterwards() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("waiting for the other device") { controller.state == .waitingForOtherDevice }

    t.hardware.setStereoHFPAllowed(false)
    waitUntil("blocked by Bluetooth HID") {
        if case .blockedByBluetoothHID = controller.state { return true }
        return false
    }
    t.spin(0.2)
    let before = t.hardware.discoveries
    t.spin(0.6)
    checkLessOrEqual(t.hardware.discoveries - before, 1, "kept rescanning for 'hnet' while blocked")

    t.hardware.setStereoHFPAllowed(true)
    waitUntil("waiting again") { controller.state == .waitingForOtherDevice }
    t.hardware.setRoutedElsewhere(false, notify: false)
    waitUntil("engaged once the route is back (recheck re-armed)") {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.btfoWrites, [1])
    checkEqual(t.hardware.callsOnMainThread, [])
}

// Whether BTAudioHALPlugin latches btfo=0 written during 'hnet' is unverified. If it doesn't,
// the route comes back in 48 kHz SCO with btfo=1 still set, and Comms must adopt it rather
// than stick on "Switching…".
@MainActor func test_comms_takeover_and_return_when_btfo_written_during_hnet_is_not_latched() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.latchesFormatWhileRoutedElsewhere = false
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engaged") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    t.hardware.setRoutedElsewhere(true)
    waitUntil("let go for the other device") {
        controller.state == .waitingForOtherDevice && !t.keeper.isHolding && t.hardware.btfoWrites == [1, 0]
    }
    t.hardware.setRoutedElsewhere(false)
    waitUntil("back in 48 kHz High Stereo", timeout: 5) {
        controller.state == .activeHighStereo && controller.isKeeperHolding
    }
    checkEqual(t.hardware.currentSampleRate, 48_000)
    t.spin(0.2)
    checkEqual(t.hardware.btfoWrites, [1, 0], "adopted without another btfo=1")

    controller.isEnabled = false
    waitUntil("adopted session released on disable") { t.hardware.btfoWrites == [1, 0, 0] }
}

// Fake fidelity: a delayed btfo=1 reconfigure that a later btfo=0 superseded must not decide
// the profile the route comes back in.
@MainActor func test_comms_fake_drops_a_superseded_reconfigure() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.scoDelay = 0.2
    t.hardware.setRoutedElsewhere(false)
    t.hardware.setBluetoothFormat(ScriptedHeadsetHardware.outputID, format: BluetoothAudioProperty.formatStereoHFP)
    t.hardware.setRoutedElsewhere(true, notify: false)
    t.hardware.setBluetoothFormat(ScriptedHeadsetHardware.outputID, format: BluetoothAudioProperty.formatA2DP)
    t.spin(0.35)
    t.hardware.setRoutedElsewhere(false, notify: false)
    checkEqual(t.hardware.profileName, "tacl")
    checkEqual(t.hardware.currentSampleRate, 48_000)
}

@MainActor func test_comms_mid_engage_takeover_survives_unreadable_profile_and_silent_return() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.scoDelay = 0.4
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engage write") { t.hardware.btfoWrites == [1] }

    t.hardware.setRoutedElsewhere(true)
    waitUntil("observed hnet") { controller.selectedHeadset?.isRoutedElsewhere == true }
    t.hardware.setProfileReadable(false)
    waitUntil("released despite unreadable profile") {
        controller.selectedHeadset?.currentProfileRaw == nil && t.hardware.btfoWrites == [1, 0]
    }
    checkEqual(controller.state, .waitingForOtherDevice)

    t.hardware.setRoutedElsewhere(false, notify: false)
    t.hardware.setProfileReadable(true, notify: false)
    waitUntil("polling detects silent return") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1])
}

@MainActor func test_comms_engine_detects_takeover_during_sco_start_without_listener_notification() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.scoDelay = 0.5
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("engage write") { t.hardware.btfoWrites == [1] }
    t.hardware.setRoutedElsewhere(true, notify: false)
    waitUntil("engine reports takeover") {
        controller.state == .waitingForOtherDevice && t.hardware.btfoWrites == [1, 0]
    }
    checkEqual(t.keeper.startCalls, 0)
}

@MainActor func test_comms_hid_recovery_keeps_waiting_until_profile_is_readable() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true)
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("waiting") { controller.state == .waitingForOtherDevice }

    t.hardware.setStereoHFPAllowed(false)
    waitUntil("blocked") {
        if case .blockedByBluetoothHID = controller.state { return true }
        return false
    }
    t.hardware.setProfileReadable(false)
    t.hardware.setStereoHFPAllowed(true)
    waitUntil("re-armed without a profile") {
        controller.selectedHeadset?.currentProfileRaw == nil && controller.state == .waitingForOtherDevice
    }
    checkEqual(t.hardware.btfoWrites, [])

    t.hardware.setRoutedElsewhere(false, notify: false)
    t.hardware.setProfileReadable(true, notify: false)
    waitUntil("polling resumed") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1])
}

@MainActor func test_comms_returning_high_stereo_session_can_be_adopted_after_busy_engage_failure() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.latchesFormatWhileRoutedElsewhere = false
    t.hardware.setOutputRunning(true)
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("busy engage landed low") { controller.state == .pendingAudioPause && t.hardware.btfoWrites == [1, 0] }
    t.hardware.setOutputRunning(false)
    waitUntil("high") { controller.state == .activeHighStereo && controller.isKeeperHolding }

    t.hardware.setOutputRunning(true)
    t.hardware.setRoutedElsewhere(true)
    waitUntil("released") {
        controller.state == .waitingForOtherDevice && t.hardware.recordedEvents.contains("btfo=0 not latched (hnet)")
    }
    t.hardware.setRoutedElsewhere(false)
    waitUntil("adopted during playback") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    checkEqual(t.hardware.btfoWrites, [1, 0, 1, 0])
}

@MainActor func test_comms_input_appearing_on_takeover_drains_before_release() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setInputPresent(false)
    let controller = t.makeController()
    controller.isEnabled = true
    waitUntil("high without input") { controller.state == .activeHighStereo }

    t.hardware.setInputRunning(true)
    t.hardware.setRoutedElsewhere(true, notify: false)
    t.hardware.setInputPresent(true)
    t.hardware.inputStopDelay = 0.15
    t.hardware.stopInputSoon()
    waitUntil("released") { t.hardware.btfoWrites == [1, 0] }
    checkFalse(t.hardware.recordedEvents.contains("btfo=0 ignored (input IO running)"), "\(t.hardware.recordedEvents)")
    checkEqual(t.hardware.callsOnMainThread, [])
}

@MainActor func test_comms_takeover_supersedes_deferred_battery_saver_release() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("active") { controller.state == .activeHighStereo && controller.isKeeperHolding }
    t.hardware.setOutputRunning(true)
    waitUntil("playing") { controller.selectedHeadset?.isOutputRunning == true }
    controller.evaluateIdleState(now: Date().addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)

    t.hardware.setRoutedElsewhere(true, notify: false)
    t.hardware.setOutputRunning(false)
    waitUntil("released") { t.hardware.btfoWrites == [1, 0] }
    checkEqual(controller.state, .waitingForOtherDevice)
    t.hardware.setRoutedElsewhere(false, notify: false)
    waitUntil("back from takeover") { controller.state == .activeHighStereo && controller.isKeeperHolding }
}

@MainActor func test_comms_engine_rechecks_ownership_after_volume_preparation() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.hardware.setRoutedElsewhere(true, notify: false)
    // Both initial checks see A2DP. Volume preparation and the final check see hnet.
    t.hardware.scriptedProfileReads = [BluetoothAudioProfile.a2dp.rawValue, BluetoothAudioProfile.a2dp.rawValue]
    t.assertEngineWaitsForRoute()
}

@MainActor func test_comms_low_sco_return_retries_interrupted_release_before_new_engage() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.assertLowSCOReturnRecovers(profileBecomesUnreadable: false)
}

@MainActor func test_comms_release_remembers_takeover_when_profile_is_unreadable_during_input_drain() {
    let t = CommsHighStereoTransitionFixture()
    defer { t.tearDown() }
    t.assertLowSCOReturnRecovers(profileBecomesUnreadable: true)
}
