import AppKit
import AVFoundation
import CoreAudio
import Foundation


@MainActor
final class CommsPresetsAndIdleFixture {
    var hardware: ScriptedHeadsetHardware!

    var keeper: RecordingInputKeeper!

    var defaults: UserDefaults!

    var suiteName: String!

    static var fastTiming: HighStereoTimingConfig {
        HighStereoTimingConfig(
            inputIdlePollInterval: 0.01,
            inputIdleTimeout: 0.5,
            postInputIdleSettle: 0.01,
            a2dpPollInterval: 0.01,
            a2dpWaitTimeout: 0.5,
            scoPollInterval: 0.01,
            scoWaitTimeout: 0.5,
            postSCOSettle: 0.01,
            audioPauseRecheckDelay: 0.02,
            postEngageRefreshDelays: [0.05]
        )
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

    init() {
        hardware = ScriptedHeadsetHardware()
        keeper = RecordingInputKeeper(hardware: hardware)
        suiteName = "comms.tests.presets.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func makeController(
        micAuthorization: @escaping () -> AVAuthorizationStatus = { .authorized },
        requestMicAccess: @escaping (@escaping @Sendable (Bool) -> Void) -> Void = { _ in
            fatalError("tests must not ask the real system for mic access")
        },
        notificationsAllowed: @escaping @Sendable () async -> Bool = { false }
    ) -> Comms {
        let controller = Comms(
            hardware: hardware,
            inputKeeper: keeper,
            defaults: defaults,
            timing: CommsPresetsAndIdleFixture.fastTiming,
            volumeConfig: CommsPresetsAndIdleFixture.fastVolumeConfig,
            micAuthorization: micAuthorization,
            requestMicAccess: requestMicAccess,
            notificationsAllowed: notificationsAllowed,
            integratesWithSystem: false,
            hidLister: FakeHIDLister.hid()
        )
        waitUntil("initial discovery") { controller.selectedHeadset != nil }
        return controller
    }
}


@MainActor func test_comms_presets_apply_and_custom_detection_works() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    checkEqual(controller.activePreset, .balanced)

    controller.applyPreset(.alwaysReady)
    checkEqual(controller.activePreset, .alwaysReady)
    checkEqual(controller.idlePauseMode, .off)
    checkEqual(controller.idleTimeout, .never)
    checkTrue(controller.prewarmMic)

    controller.applyPreset(.batterySaver)
    checkEqual(controller.activePreset, .batterySaver)
    checkEqual(controller.idlePauseMode, .micActivity)
    checkEqual(controller.micIdleTimeoutMinutes, 15)
    checkTrue(controller.deferReleaseWhilePlaying)

    controller.prewarmMic = false
    checkNil(controller.activePreset)
    checkEqual(controller.activePresetLabel, "Custom")

    controller.applyPreset(.balanced)
    checkEqual(controller.activePreset, .balanced)
    checkEqual(controller.idlePauseMode, .userActivity)
    checkEqual(controller.idleTimeout, .tenMinutes)
}

@MainActor func test_comms_balanced_defers_while_playing_up_to30_minute_hard_cap() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.balanced)
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }

    // Simulate a paused browser tab keeping output IO running
    t.hardware.setOutputRunning(true)
    controller.refreshDevices()
    waitUntil("output running reflected") { controller.selectedHeadset?.isOutputRunning == true }

    // At 15 min idle: deferred because audio output is running
    controller.evaluateIdleState(userIdleSeconds: 15 * 60, externalMicActive: false)
    checkEqual(controller.state, .activeHighStereo)

    // At 30 min idle: hard deferral cap triggers release
    controller.evaluateIdleState(userIdleSeconds: 30 * 60, externalMicActive: false)
    waitUntil("paused for idle") { controller.state == .pausedForIdleOrLock(reason: "Idle") }
    waitUntil("btfo=0 written") { t.hardware.btfoWrites.last == 0 }
}

@MainActor func test_comms_battery_saver_waits_for_audio_pause_then_releases_and_wakes_on_mic_activity() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }

    let t0 = Date()
    controller.evaluateIdleState(now: t0, userIdleSeconds: 5, externalMicActive: true)
    checkEqual(controller.state, .activeHighStereo)

    // 16 min later with no mic use, while music is playing: defers silently
    t.hardware.setOutputRunning(true)
    controller.refreshDevices()
    waitUntil("output running reflected") { controller.selectedHeadset?.isOutputRunning == true }

    controller.evaluateIdleState(now: t0.addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)
    checkEqual(controller.state, .activeHighStereo)

    // Music pauses -> drops cleanly to A2DP without cutting out mid-song
    t.hardware.setOutputRunning(false)
    controller.refreshDevices()
    waitUntil("paused for mic idle") { controller.state == .pausedForIdleOrLock(reason: "Mic Idle") }
    waitUntil("btfo=0 written") { t.hardware.btfoWrites.last == 0 }

    // Another app opens the mic -> wakes back up
    controller.evaluateIdleState(now: t0.addingTimeInterval(20 * 60), userIdleSeconds: 2, externalMicActive: true)
    waitUntil("re-engaged 48 kHz on mic activity") { controller.state == .activeHighStereo }
    checkEqual(t.hardware.btfoWrites.last, 1)
}

@MainActor func test_comms_mouse_ends_an_idle_pause_at_once_but_not_battery_savers() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    var watchers: [Int: @MainActor () -> Void] = [:]
    var started = 0
    controller.watchMouse = { body in
        started += 1
        let id = started
        watchers[id] = body
        return { watchers[id] = nil }
    }
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }
    checkEqual(started, 0, "no watching while High Stereo is on")

    func pause() {
        waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }
        controller.evaluateIdleState(userIdleSeconds: 10 * 60)
        checkEqual(controller.state, .pausedForIdleOrLock(reason: "Idle"))
        controller.evaluateIdleState(userIdleSeconds: 11 * 60)
        checkEqual(watchers.count, 1)
    }

    pause()
    for body in watchers.values { body() }
    checkEqual(watchers.count, 0)
    pause()
    controller.evaluateIdleState(userIdleSeconds: 5) // the idle timer got there first
    checkEqual(watchers.count, 0)
    pause()
    controller.isEnabled = false
    checkEqual(watchers.count, 0)
    controller.isEnabled = true
    pause()
    controller.applyPreset(.batterySaver)
    checkEqual(watchers.count, 0)
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }
    checkEqual(started, 4)

    // Battery Saver comes back for the mic, so the mouse is not watched at all.
    controller.evaluateIdleState(now: Date().addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)
    checkEqual(controller.state, .pausedForIdleOrLock(reason: "Mic Idle"))
    checkEqual(started, 4)
}

@MainActor func test_comms_battery_saver_resets_mic_idle_window_on_headset_reconnect() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }

    // Seed an old mic timestamp (>15 min ago), then disconnect the headset before an idle tick fires.
    let staleTime = Date().addingTimeInterval(-20 * 60)
    controller.evaluateIdleState(now: staleTime, userIdleSeconds: 5, externalMicActive: true)

    t.hardware.setConnected(false)
    waitUntil("headset disconnected") { controller.state == .noSupportedDevice }

    // Put AirPods back on: reconnect should reset the 15-min mic window so the next idle tick
    // does not drop back to Mic Idle seconds later.
    t.hardware.setConnected(true)
    waitUntil("re-engaged 48 kHz on reconnect") { controller.state == .activeHighStereo }

    controller.evaluateIdleState(now: Date().addingTimeInterval(15), userIdleSeconds: 5, externalMicActive: false)
    checkEqual(controller.state, .activeHighStereo)

    // After a full 15 min without mic use, it pauses to Mic Idle as expected.
    controller.evaluateIdleState(now: Date().addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)
    waitUntil("paused for mic idle after fresh window") {
        controller.state == .pausedForIdleOrLock(reason: "Mic Idle")
    }

    // Disconnecting while in Mic Idle and putting AirPods back on wakes into a fresh window too.
    t.hardware.setConnected(false)
    waitUntil("disconnected from mic idle") { controller.state == .noSupportedDevice }
    t.hardware.setConnected(true)
    waitUntil("woke from Mic Idle on reconnect") { controller.state == .activeHighStereo }
}

@MainActor func test_comms_battery_saver_resets_mic_idle_window_on_system_wake() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    controller.applyPreset(.batterySaver)
    controller.isEnabled = true
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }

    let sleepStart = Date()
    controller.evaluateIdleState(now: sleepStart, userIdleSeconds: 5, externalMicActive: true)

    let wakeTime = sleepStart.addingTimeInterval(2 * 60 * 60)
    controller.handleSystemDidWake(now: wakeTime)

    // 30s after wake should stay active in High Stereo, not drop immediately on the stale pre-sleep timestamp.
    controller.evaluateIdleState(now: wakeTime.addingTimeInterval(30), userIdleSeconds: 5, externalMicActive: false)
    checkEqual(controller.state, .activeHighStereo)

    // 16 min after wake with no mic activity drops to Mic Idle.
    controller.evaluateIdleState(now: wakeTime.addingTimeInterval(16 * 60), userIdleSeconds: 5, externalMicActive: false)
    waitUntil("paused for mic idle after wake window") {
        controller.state == .pausedForIdleOrLock(reason: "Mic Idle")
    }
}

@MainActor func test_comms_no_mic_prompt_while_setup_guide_is_open() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    var requests = 0
    let controller = t.makeController(micAuthorization: { .notDetermined }, requestMicAccess: { _ in requests += 1 })
    controller.prewarmMic = true
    controller.isEnabled = true
    checkTrue(controller.showingSetupGuide)
    waitUntil("engaged 48 kHz") { controller.state == .activeHighStereo }
    RunLoop.main.run(until: Date().addingTimeInterval(0.6)) // past the post-engage rescans
    checkEqual(requests, 0, "the guide asks for the mic, not a bare system prompt")
    controller.finishSetupGuide()
    controller.isEnabled = false
}

@MainActor func test_comms_setup_guide_opens_on_first_enable_only() {
    let t = CommsPresetsAndIdleFixture()
    defer { t.tearDown() }
    let controller = t.makeController()
    checkFalse(controller.isEnabled, "Comms is off until the user turns it on")
    checkFalse(controller.showingSetupGuide)

    controller.isEnabled = true
    checkTrue(controller.showingSetupGuide, "first enable opens the guide")
    controller.finishSetupGuide()
    checkFalse(controller.showingSetupGuide)

    controller.isEnabled = false
    controller.isEnabled = true
    checkFalse(controller.showingSetupGuide, "a seen guide doesn't open by itself")
    controller.showSetupGuide()
    checkTrue(controller.showingSetupGuide, "replay opens it again")
    controller.isEnabled = false

    let reloaded = t.makeController()
    reloaded.isEnabled = true
    checkFalse(reloaded.showingSetupGuide, "seen is remembered across launches")
    reloaded.isEnabled = false
}
