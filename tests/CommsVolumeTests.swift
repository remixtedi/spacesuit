import AppKit
import AVFoundation
import CoreAudio
import Foundation


final class CommsVolumeFixture {
    init() {}

    static var idleEntryConfig: StereoHFPTransitionConfig {
        var config = StereoHFPTransitionConfig.default
        config.fadeOutDuration = 0.01
        config.fadeOutSteps = 2
        config.fadeOutMaxDuration = 0.05
        config.postFadeOutSettle = 0
        config.entrySettleDelay = 0.08
        config.volumeSyncInterval = 0.01
        config.volumeSyncTimeout = 1.0
        config.rebalanceCheckDelays = [0.02]
        config.idleEntryReassertDelays = [0.05, 0.25, 0.45]
        config.idleEntrySpikeWindow = 0.10
        return config
    }
}


func test_comms_four_cc_selectors_match_bt_audio_hal_plugin() {
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProperty.stereoHFPSupported), "shsp")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProperty.stereoHFPEnabled), "shen")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProperty.stereoHFPAllowed), "shal")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProperty.format), "btfo")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProperty.currentAudioProfile), "avcp")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProfile.a2dp.rawValue), "tacl")
    checkEqual(BluetoothAudioProfile.fourCCString(BluetoothAudioProfile.sco.rawValue), "tsco")
}

func test_comms_discovery_carries_model_uid() {
    let mock = MockBluetoothAudioHardware()
    mock.modelUID = "202d 4c"
    let found = mock.discoverBluetoothHeadsets()
    checkEqual(found.first?.modelUID, "202d 4c")
    checkEqual(found.first?.isAirPodsMax, true)
}

func test_comms_explicit_stereo_channels_preferred_to_force_centered_balance() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.sco.rawValue
    mock.hasVirtualMainVolume = true
    mock.hasStereoChannels = true
    mock.channelVolumes = [1: 0.9, 2: 0.2]

    let ok = SystemAudioVolume.setOutputVolume(
        hardware: mock,
        deviceID: 100,
        volume: 0.45,
        expectedProfile: BluetoothAudioProfile.sco.rawValue
    )

    checkTrue(ok)
    checkEqual(mock.channelVolumes[1] ?? -1, 0.45, accuracy: 0.0001)
    checkEqual(mock.channelVolumes[2] ?? -1, 0.45, accuracy: 0.0001)
}

func test_comms_stereo_balance_rollback_when_profile_flips_mid_write() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.sco.rawValue
    mock.channelVolumes = [1: 0.7, 2: 0.7]
    mock.flipProfileAfterLeftWriteTo = BluetoothAudioProfile.a2dp.rawValue

    let ok = SystemAudioVolume.setOutputVolume(
        hardware: mock,
        deviceID: 100,
        volume: 0.2,
        expectedProfile: BluetoothAudioProfile.sco.rawValue
    )

    checkFalse(ok)
    // Profile flipped so rollback skips writing to wrong profile; next rebalance/sync handles it cleanly
    checkEqual(mock.currentProfile, BluetoothAudioProfile.a2dp.rawValue)
}

func test_comms_stereo_balance_rollback_when_right_channel_write_fails() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.sco.rawValue
    mock.channelVolumes = [1: 0.5, 2: 0.5]
    mock.failRightWriteWith = kAudioHardwareUnspecifiedError

    let ok = SystemAudioVolume.setOutputVolume(
        hardware: mock,
        deviceID: 100,
        volume: 0.9,
        expectedProfile: BluetoothAudioProfile.sco.rawValue
    )

    checkFalse(ok)
    checkEqual(mock.channelVolumes[1] ?? -1, 0.5, accuracy: 0.0001)
    checkEqual(mock.channelVolumes[2] ?? -1, 0.5, accuracy: 0.0001)
}

func test_comms_rebalance_equalizes_drifted_left_and_right_channels() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.sco.rawValue
    mock.channelVolumes = [1: 0.62, 2: 0.31]

    let fixed = SystemAudioVolume.rebalanceIfDrifted(
        hardware: mock,
        deviceID: 100,
        expectedProfile: BluetoothAudioProfile.sco.rawValue,
        preferredVolume: 0.62
    )

    checkTrue(fixed)
    checkEqual(mock.channelVolumes[1] ?? -1, 0.62, accuracy: 0.0001)
    checkEqual(mock.channelVolumes[2] ?? -1, 0.62, accuracy: 0.0001)
}

func test_comms_entry_clamps_loud_asymmetric_bluetoothd_spike_then_fades_in_centered() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.a2dp.rawValue
    mock.channelVolumes = [1: 0.35, 2: 0.35]
    mock.virtualMainVolume = 0.35

    var fastConfig = StereoHFPTransitionConfig.default
    fastConfig.fadeOutDuration = 0.01
    fastConfig.fadeOutSteps = 2
    fastConfig.postFadeOutSettle = 0.005
    fastConfig.entryFadeInDuration = 0.02
    fastConfig.entryFadeInSteps = 4
    fastConfig.entrySettleDelay = 0.08
    fastConfig.volumeSyncInterval = 0.01
    fastConfig.volumeSyncTimeout = 0.5
    fastConfig.rebalanceCheckDelays = [0.02]

    let controller = StereoHFPVolumeController(hardware: mock, config: fastConfig)

    // 1. Enter Stereo HFP from A2DP (0.35)
    controller.prepareForEntry(outputDeviceID: 100)

    // 2. Simulate bluetoothd pushing a loud, unbalanced cached HFP volume (L=0.95, R=0.50) during bringup!
    let (historyBeforeSpike, channelWritesBeforeSpike, virtualWritesBeforeSpike) = mock.lock.withLock {
        (mock.volumeHistory.count, mock.recordedChannelWrites.count, mock.recordedVirtualWrites.count)
    }
    mock.simulateBluetoothdLoudHFPVolumeSpike(left: 0.95, right: 0.50)

    // 3. Settle + fade-in must land both pods centered at 0.35. Poll rather than sleep a
    //    fixed time so a slow machine (CI) can't sample mid-fade.
    waitUntil("entry fade completes centered at 0.35") {
        mock.lock.withLock {
            abs((mock.channelVolumes[1] ?? -1) - 0.35) < 0.01 && abs((mock.channelVolumes[2] ?? -1) - 0.35) < 0.01
        }
    }

    let afterSpike = mock.lock.withLock { Array(mock.volumeHistory[historyBeforeSpike...]) }
    // Both pods were clamped to 0 during bringup...
    checkTrue(afterSpike.contains { $0.0 <= 0.001 && $0.1 <= 0.001 }, "spike was never clamped to 0: \(afterSpike)")
    // ...and nothing written after the spike was louder than the pre-entry A2DP volume.
    let written = mock.lock.withLock {
        mock.recordedChannelWrites[channelWritesBeforeSpike...].map(\.1) + mock.recordedVirtualWrites[virtualWritesBeforeSpike...]
    }
    checkLessOrEqual(written.max() ?? 0, 0.351, "wrote a louder volume than 0.35 after the spike: \(written)")

    // 4. Simulate manual volume change in HFP -> verify synced to A2DP on exit
    mock.lock.withLock {
        mock.channelVolumes = [1: 0.50, 2: 0.50]
        mock.virtualMainVolume = 0.50
    }

    let exitDone = expectation(description: "exit release completes")
    controller.fadeOutAndRelease(
        outputDeviceID: 100,
        releaseAction: {
            mock.setBluetoothFormat(100, format: BluetoothAudioProperty.formatA2DP)
            mock.lock.withLock {
                mock.channelVolumes = [1: 0.35, 2: 0.35]
                mock.virtualMainVolume = 0.35
                mock.currentProfile = BluetoothAudioProfile.a2dp.rawValue
            }
        },
        completion: {
            exitDone.fulfill()
        }
    )
    wait(for: [exitDone], timeout: 1.0)

    waitUntil("HFP volume synced back to A2DP") {
        mock.lock.withLock {
            abs((mock.channelVolumes[1] ?? -1) - 0.50) < 0.01 && abs((mock.channelVolumes[2] ?? -1) - 0.50) < 0.01
        }
    }

    checkEqual(mock.recordedBtfoWrites, [0])
    checkEqual(mock.channelVolumes[1] ?? -1, 0.50, accuracy: 0.01)
    checkEqual(mock.channelVolumes[2] ?? -1, 0.50, accuracy: 0.01)
}

/// Disable while playing fades SCO to 0 before btfo=0, so bluetoothd caches ~0 as the HFP volume.
/// Re-enabling happens while idle (btfo=1 waits for a pause), and SCO must come back at the saved
/// A2DP volume, centered, not at bluetoothd's stale level.
func test_comms_idle_reenable_after_fade_out_restores_saved_volume_centered() {
    let mock = MockBluetoothAudioHardware()
    mock.currentProfile = BluetoothAudioProfile.a2dp.rawValue
    mock.running = false
    mock.channelVolumes = [1: 0.45, 2: 0.45]
    mock.virtualMainVolume = 0.45
    let controller = StereoHFPVolumeController(hardware: mock, config: CommsVolumeFixture.idleEntryConfig)

    // 1. First enable, idle. SCO comes up at the same level, so nothing needs restoring.
    controller.prepareForEntry(outputDeviceID: 100)
    mock.simulateBluetoothdLoudHFPVolumeSpike(left: 0.45, right: 0.45)
    waitUntil("first idle entry finishes") { !controller.isIdleEntryRestorePending }

    // 2. Audio starts; user disables. Release fades SCO to 0, then btfo=0.
    mock.lock.withLock { mock.running = true }
    let plan = controller.fadeOutForRelease(outputDeviceID: 100)
    checkNil(plan.manualHFPVolume)
    checkEqual(mock.levels().left, 0, accuracy: 0.0001, "release should fade SCO to 0")
    checkEqual(mock.levels().right, 0, accuracy: 0.0001)
    mock.lock.withLock {
        mock.recordedBtfoWrites.append(0)
        // Worst case: A2DP also reads back the faded level.
        mock.currentProfile = BluetoothAudioProfile.a2dp.rawValue
    }
    controller.completeRelease(outputDeviceID: 100, plan: plan)

    // 3. Audio pauses; user re-enables. The near-zero A2DP reading must not replace the saved 0.45.
    mock.lock.withLock { mock.running = false }
    controller.prepareForEntry(outputDeviceID: 100)
    checkTrue(controller.isIdleEntryRestorePending)
    let writesStart = mock.lock.withLock { mock.recordedChannelWrites.count }

    // 4. 'avcp' flips to 'tsco' and bluetoothd pushes its stale HFP volume.
    mock.simulateBluetoothdLoudHFPVolumeSpike(left: 0.05, right: 0.05)
    controller.applySavedVolumeForIdleEntry(outputDeviceID: 100)
    waitUntil("saved volume restored on tsco") {
        let (l, r) = mock.levels()
        return abs(l - 0.45) < 0.001 && abs(r - 0.45) < 0.001
    }

    // 5. Late bluetoothd re-push of the stale level, after the spike window: still re-asserted.
    Thread.sleep(forTimeInterval: 0.15)
    mock.simulateVolumeChange(left: 0.05, right: 0.05)
    waitUntil("idle entry restore finishes") { !controller.isIdleEntryRestorePending }

    let (left, right) = mock.levels()
    checkEqual(left, 0.45, accuracy: 0.001)
    checkEqual(right, 0.45, accuracy: 0.001)
    // Every restore is an explicit L+R pair at the same level, never louder than the saved volume.
    let writes = mock.lock.withLock { Array(mock.recordedChannelWrites[writesStart...]) }
    checkFalse(writes.isEmpty)
    checkEqual(writes.count % 2, 0, "unpaired channel write: \(writes)")
    for pair in stride(from: 0, to: writes.count - 1, by: 2) {
        checkEqual(writes[pair].0, 1)
        checkEqual(writes[pair + 1].0, 2)
        checkEqual(writes[pair].1, writes[pair + 1].1, "L/R written differently: \(writes)")
    }
    checkLessOrEqual(writes.map(\.1).max() ?? 0, 0.451, "restore overshot: \(writes)")
}

func test_comms_idle_entry_restore_centers_lopsided_bluetoothd_push() {
    let mock = MockBluetoothAudioHardware()
    mock.running = false
    mock.channelVolumes = [1: 0.3, 2: 0.3]
    mock.virtualMainVolume = 0.3
    let controller = StereoHFPVolumeController(hardware: mock, config: CommsVolumeFixture.idleEntryConfig)

    controller.prepareForEntry(outputDeviceID: 100)
    mock.simulateBluetoothdLoudHFPVolumeSpike(left: 0.0, right: 0.04)
    waitUntil("idle entry restore finishes") { !controller.isIdleEntryRestorePending }

    let (left, right) = mock.levels()
    checkEqual(left, 0.3, accuracy: 0.001)
    checkEqual(right, 0.3, accuracy: 0.001)
}

func test_comms_idle_entry_stops_reasserting_after_manual_volume_change() {
    let mock = MockBluetoothAudioHardware()
    mock.running = false
    mock.channelVolumes = [1: 0.4, 2: 0.4]
    mock.virtualMainVolume = 0.4
    let controller = StereoHFPVolumeController(hardware: mock, config: CommsVolumeFixture.idleEntryConfig)

    controller.prepareForEntry(outputDeviceID: 100)
    mock.simulateBluetoothdLoudHFPVolumeSpike(left: 0.02, right: 0.02)
    waitUntil("restored") { abs(mock.levels().left - 0.4) < 0.001 }

    // Outside bluetoothd's spike window, the user turns it up.
    Thread.sleep(forTimeInterval: 0.15)
    mock.simulateVolumeChange(left: 0.7, right: 0.7)
    waitUntil("idle entry restore finishes") { !controller.isIdleEntryRestorePending }

    checkEqual(mock.levels().left, 0.7, accuracy: 0.001)
    checkEqual(mock.levels().right, 0.7, accuracy: 0.001)
}
