import CoreAudio
import Foundation

// Fake hardware for the Comms tests. Nothing here touches CoreAudio.

final class MockBluetoothAudioHardware: BluetoothAudioHardwareProviding, @unchecked Sendable {
    let lock = NSLock()

    var alive: Bool = true
    var running: Bool = true
    var currentProfile: UInt32? = BluetoothAudioProfile.a2dp.rawValue
    var hasMainVolume: Bool = false
    var hasVirtualMainVolume: Bool = true
    var hasStereoChannels: Bool = true
    var channelVolumes: [AudioObjectPropertyElement: Float] = [1: 0.6, 2: 0.6]
    var virtualMainVolume: Float = 0.6
    var modelUID: String?

    var flipProfileAfterLeftWriteTo: UInt32?
    var failRightWriteWith: OSStatus = noErr

    var recordedChannelWrites: [(AudioObjectPropertyElement, Float)] = []
    var recordedVirtualWrites: [Float] = []
    var recordedBtfoWrites: [UInt32] = []
    /// (left, right) after every volume write, in order.
    var volumeHistory: [(Float, Float)] = []
    var listenerBlocks: [@Sendable () -> Void] = []

    func allDevices() -> [AudioDeviceID] { [100] }
    func defaultOutputDeviceID() -> AudioDeviceID { 100 }
    func defaultInputDeviceID() -> AudioDeviceID { 101 }
    func isAlive(_ deviceID: AudioDeviceID) -> Bool { lock.withLock { alive } }
    func isRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool { lock.withLock { running } }
    func transportType(_ deviceID: AudioDeviceID) -> UInt32? { kAudioDeviceTransportTypeBluetooth }
    func deviceName(_ deviceID: AudioDeviceID) -> String? { "Mock AirPods Pro" }
    func deviceUID(_ deviceID: AudioDeviceID) -> String? { "AA-BB-CC:output" }
    func deviceModelUID(_ deviceID: AudioDeviceID) -> String? { lock.withLock { modelUID } }
    func nominalSampleRate(_ deviceID: AudioDeviceID) -> Double { 48_000 }
    func streamCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int { 1 }
    func relatedDevices(_ deviceID: AudioDeviceID) -> [AudioDeviceID] { [101] }
    func stereoHFPSupported(_ deviceID: AudioDeviceID) -> Bool { true }
    func stereoHFPAllowed(_ deviceID: AudioDeviceID) -> Bool? { true }
    func stereoHFPEnabled(_ deviceID: AudioDeviceID) -> Bool { true }
    func isFormatSettable(_ deviceID: AudioDeviceID) -> Bool { true }

    func currentAudioProfile(_ deviceID: AudioDeviceID) -> UInt32? {
        lock.withLock { currentProfile }
    }

    @discardableResult
    func setBluetoothFormat(_ deviceID: AudioDeviceID, format: UInt32) -> OSStatus {
        lock.withLock { recordedBtfoWrites.append(format) }
        return noErr
    }

    func getVirtualMainVolume(_ deviceID: AudioDeviceID) -> Float? {
        lock.withLock { virtualMainVolume }
    }

    func hasSettableVirtualMainVolume(_ deviceID: AudioDeviceID) -> Bool {
        lock.withLock { hasVirtualMainVolume }
    }

    func hasSettableVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool {
        lock.withLock {
            if element == kAudioObjectPropertyElementMain { return hasMainVolume }
            if element == 1 || element == 2 { return hasStereoChannels }
            return false
        }
    }

    func getChannelVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Float? {
        lock.withLock { channelVolumes[element] }
    }

    func setChannelVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement, volume: Float) -> OSStatus {
        lock.withLock {
            if element == 2 && failRightWriteWith != noErr {
                return failRightWriteWith
            }
            channelVolumes[element] = volume
            recordedChannelWrites.append((element, volume))
            volumeHistory.append((channelVolumes[1] ?? 0, channelVolumes[2] ?? 0))
            if element == 1, let flipTo = flipProfileAfterLeftWriteTo {
                currentProfile = flipTo
                flipProfileAfterLeftWriteTo = nil
            }
            if let l = channelVolumes[1], let r = channelVolumes[2] {
                virtualMainVolume = (l + r) * 0.5
            }
            return noErr
        }
    }

    func setVirtualMainVolume(_ deviceID: AudioDeviceID, volume: Float) -> OSStatus {
        lock.withLock {
            virtualMainVolume = volume
            channelVolumes[1] = volume
            channelVolumes[2] = volume
            recordedVirtualWrites.append(volume)
            volumeHistory.append((volume, volume))
            return noErr
        }
    }

    func addPropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        block: @escaping @Sendable () -> Void
    ) -> CoreAudioListenerToken? {
        lock.withLock {
            listenerBlocks.append(block)
        }
        return nil
    }

    func simulateBluetoothdLoudHFPVolumeSpike(left: Float, right: Float) {
        let blocks: [@Sendable () -> Void] = lock.withLock {
            currentProfile = BluetoothAudioProfile.sco.rawValue
            channelVolumes[1] = left
            channelVolumes[2] = right
            virtualMainVolume = (left + right) * 0.5
            return listenerBlocks
        }
        for b in blocks { b() }
    }

    /// A volume change in the current profile (user keypress or bluetoothd push), with listeners fired.
    func simulateVolumeChange(left: Float, right: Float) {
        let blocks: [@Sendable () -> Void] = lock.withLock {
            channelVolumes[1] = left
            channelVolumes[2] = right
            virtualMainVolume = (left + right) * 0.5
            return listenerBlocks
        }
        for b in blocks { b() }
    }

    func levels() -> (left: Float, right: Float) {
        lock.withLock { (channelVolumes[1] ?? -1, channelVolumes[2] ?? -1) }
    }
}

/// Canned IORegistry HID names, so tests never depend on what's connected to this Mac.
final class FakeHIDLister: BluetoothHIDDeviceListing, @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String]?
    private var fetches = 0

    init(names: [String]? = []) {
        self.names = names
    }

    var fetchCount: Int { lock.withLock { fetches } }

    func setNames(_ names: [String]?) {
        lock.withLock { self.names = names }
    }

    func connectedHIDDeviceNames() -> [String]? {
        lock.withLock {
            fetches += 1
            return names
        }
    }

    static func hid(_ names: String...) -> FakeHIDLister {
        FakeHIDLister(names: names)
    }
}

/// A fake AirPods pair that reproduces the BTAudioHALPlugin behaviors Comms has to work around:
/// - btfo=1 while output IO is running lands in 24 kHz Low Stereo instead of 48 kHz High Stereo.
/// - btfo=0 is ignored while the input shim still has IO running.
/// - btfo=1 is ignored while already in 'tsco'.
/// - 'avcp' changes asynchronously after btfo writes.
/// - While another device owns the route ('hnet'), btfo writes are accepted but only take effect
///   once the route comes back, and the return doesn't necessarily fire a listener.
/// It also records any hardware call made on the main thread.
final class ScriptedHeadsetHardware: BluetoothAudioHardwareProviding, @unchecked Sendable {
    static let outputID: AudioDeviceID = 200
    static let inputID: AudioDeviceID = 201
    /// A second supported headset, present only after `connectOtherHeadset(profile:)`.
    static let otherOutputID: AudioDeviceID = 300

    private let lock = NSLock()
    private let linkQueue = DispatchQueue(label: "test.scriptedHeadset.link")

    private var profile: BluetoothAudioProfile = .a2dp
    private var btfoFormat: UInt32 = BluetoothAudioProperty.formatA2DP
    /// The profile and rate the route comes back in after another device lets go of it.
    private var returnProfile: BluetoothAudioProfile = .a2dp
    private var returnSampleRate: Double = 48_000
    /// Bumped for every btfo write that changes the link, so a delayed reconfigure that a later
    /// write superseded doesn't land on top of it.
    private var linkChangeToken = 0
    private var profileReadable = true
    private var otherHeadsetProfile: BluetoothAudioProfile?
    private var sampleRate: Double = 48_000
    private var outputRunning = false
    private var inputRunning = false
    private var events: [String] = []
    private var listeners: [@Sendable () -> Void] = []
    private var mainThreadCalls: [String] = []
    private var discoveryCount = 0
    private var allowed: Bool? = true
    private var shen = true
    private var inputPresent = true
    /// `nil`: no in-ear properties or ear detection off, like every test before in-ear support.
    private var budsInEar: Bool?
    private var externalMic = false

    var name = "Test AirPods Pro"
    var modelUID: String?
    var isConnected = true
    var isStereoHFPSupported = true
    var scoDelay: TimeInterval = 0.05
    var a2dpDelay: TimeInterval = 0.05
    var inputStopDelay: TimeInterval = 0.04
    var discoveryDelay: TimeInterval = 0
    /// Number of upcoming btfo=1 writes that land in 24 kHz regardless of output IO.
    var forcedLowStereoEngages = 0
    var busyEngageLandsHighStereo = false
    var outputStartsAtNextIOCheck = false
    /// Whether btfo writes made while 'hnet' take effect when the route comes back. What
    /// BTAudioHALPlugin really does here is unverified, so tests run both ways.
    var latchesFormatWhileRoutedElsewhere = true
    /// Values returned, in order, by the next `currentAudioProfile` reads of the output device
    /// (engine reads only; discovery builds its snapshot directly). Then live state again.
    var scriptedProfileReads: [UInt32?] = []

    // MARK: Test controls and inspection

    var recordedEvents: [String] { lock.withLock { events } }
    var btfoWrites: [UInt32] {
        recordedEvents.compactMap { $0 == "btfo=1" ? 1 : ($0 == "btfo=0" ? 0 : nil) }
    }
    var currentSampleRate: Double { lock.withLock { sampleRate } }
    var callsOnMainThread: [String] { lock.withLock { mainThreadCalls } }
    var discoveries: Int { lock.withLock { discoveryCount } }

    func record(_ event: String) {
        lock.withLock { events.append(event) }
    }

    var profileName: String {
        lock.withLock { BluetoothAudioProfile.fourCCString(profile.rawValue) }
    }

    func setOutputRunning(_ running: Bool) {
        lock.withLock { outputRunning = running }
        fireListeners()
    }

    /// `'shal'`: false while a Bluetooth keyboard/mouse blocks Stereo HFP. Fires listeners like BTAudioHALPlugin.
    func setStereoHFPAllowed(_ value: Bool?) {
        lock.withLock { allowed = value }
        fireListeners()
    }

    /// `'shen'` only mirrors whether the current HFP codec is stereo: AirPods Pro read 0 in A2DP, AirPods Max 2 read 1.
    func setStereoHFPEnabledFlag(_ value: Bool) {
        lock.withLock { shen = value }
    }

    func setInputRunning(_ running: Bool) {
        lock.withLock { inputRunning = running }
    }

    func setConnected(_ connected: Bool) {
        lock.withLock { isConnected = connected }
        fireListeners()
    }

    func setProfile(_ newProfile: BluetoothAudioProfile, sampleRate newRate: Double) {
        lock.withLock {
            profile = newProfile
            sampleRate = newRate
        }
        fireListeners()
    }

    /// `'iesb'`: whether both buds are in an ear. Fires listeners like BTAudioHALPlugin.
    func setAllBudsInEar(_ inEar: Bool?) {
        lock.withLock { budsInEar = inEar }
        fireListeners()
    }

    /// Another app (a meeting) running audio input, on any device.
    func setExternalMicActive(_ active: Bool) {
        lock.withLock { externalMic = active }
    }

    func isExternalMicActive(excludingPID: pid_t) -> Bool { lock.withLock { externalMic } }

    func setInputPresent(_ present: Bool) {
        lock.withLock { inputPresent = present }
        fireListeners()
    }

    func dropToLowStereo() {
        lock.withLock { sampleRate = 24_000 }
        fireListeners()
    }

    /// Another device (an iPhone) takes or gives back the AirPods' audio route. The Mac keeps a
    /// visible device whose 'avcp' reads 'hnet'; pass `notify: false` for a return that fires no listener.
    func setRoutedElsewhere(_ elsewhere: Bool, notify: Bool = true) {
        lock.withLock {
            if elsewhere {
                if profile != .routedElsewhere {
                    returnProfile = profile == .sco ? .sco : .a2dp
                    returnSampleRate = sampleRate
                }
                profile = .routedElsewhere
                events.append("avcp=hnet")
            } else if profile == .routedElsewhere {
                profile = returnProfile
                sampleRate = returnSampleRate
                events.append("avcp=\(BluetoothAudioProfile.fourCCString(profile.rawValue))")
            }
        }
        if notify { fireListeners() }
    }

    /// `'avcp'` can't be read (returns nil) while false.
    func setProfileReadable(_ readable: Bool, notify: Bool = true) {
        lock.withLock { profileReadable = readable }
        if notify { fireListeners() }
    }

    /// Adds a second supported headset to discovery, in the given profile.
    func connectOtherHeadset(profile otherProfile: BluetoothAudioProfile) {
        lock.withLock { otherHeadsetProfile = otherProfile }
        fireListeners()
    }

    /// IO stops asynchronously after AudioDeviceStop, like the real input shim's IO count.
    func stopInputSoon() {
        linkQueue.asyncAfter(deadline: .now() + inputStopDelay) { [self] in
            setInputRunning(false)
            fireListeners()
        }
    }

    func fireListeners() {
        let blocks = lock.withLock { listeners }
        for block in blocks { block() }
    }

    private func touch(_ name: String) {
        if Thread.isMainThread {
            lock.withLock { mainThreadCalls.append(name) }
        }
    }

    // MARK: BluetoothAudioHardwareProviding

    func allDevices() -> [AudioDeviceID] { touch("allDevices"); return [Self.outputID, Self.inputID] }
    func defaultOutputDeviceID() -> AudioDeviceID { touch("defaultOutputDeviceID"); return Self.outputID }
    func defaultInputDeviceID() -> AudioDeviceID { touch("defaultInputDeviceID"); return Self.inputID }
    func isAlive(_ deviceID: AudioDeviceID) -> Bool { touch("isAlive"); return true }

    func isRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        touch("isRunningSomewhere")
        let started: Bool = lock.withLock {
            guard deviceID == Self.outputID, outputStartsAtNextIOCheck else { return false }
            outputStartsAtNextIOCheck = false
            outputRunning = true
            return true
        }
        if started { fireListeners() }
        return lock.withLock {
            switch deviceID {
            case Self.outputID: return outputRunning
            case Self.inputID: return inputRunning
            default: return false
            }
        }
    }

    func transportType(_ deviceID: AudioDeviceID) -> UInt32? { touch("transportType"); return kAudioDeviceTransportTypeBluetooth }
    func deviceName(_ deviceID: AudioDeviceID) -> String? { touch("deviceName"); return name }
    func deviceModelUID(_ deviceID: AudioDeviceID) -> String? { touch("deviceModelUID"); return modelUID }
    func deviceUID(_ deviceID: AudioDeviceID) -> String? {
        touch("deviceUID")
        return deviceID == Self.outputID ? "TEST:output" : "TEST:input"
    }
    func nominalSampleRate(_ deviceID: AudioDeviceID) -> Double {
        touch("nominalSampleRate")
        return deviceID == Self.otherOutputID ? 48_000 : currentSampleRate
    }
    func streamCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int { touch("streamCount"); return 1 }
    func relatedDevices(_ deviceID: AudioDeviceID) -> [AudioDeviceID] { touch("relatedDevices"); return [Self.inputID] }
    func stereoHFPSupported(_ deviceID: AudioDeviceID) -> Bool { touch("stereoHFPSupported"); return true }
    func stereoHFPAllowed(_ deviceID: AudioDeviceID) -> Bool? { touch("stereoHFPAllowed"); return lock.withLock { allowed } }
    func stereoHFPEnabled(_ deviceID: AudioDeviceID) -> Bool { touch("stereoHFPEnabled"); return lock.withLock { shen } }
    func isFormatSettable(_ deviceID: AudioDeviceID) -> Bool { touch("isFormatSettable"); return true }

    func currentAudioProfile(_ deviceID: AudioDeviceID) -> UInt32? {
        touch("currentAudioProfile")
        return lock.withLock {
            if deviceID == Self.otherOutputID { return otherHeadsetProfile?.rawValue }
            if deviceID == Self.outputID, !scriptedProfileReads.isEmpty {
                return scriptedProfileReads.removeFirst()
            }
            return profileReadable ? profile.rawValue : nil
        }
    }

    @discardableResult
    func setBluetoothFormat(_ deviceID: AudioDeviceID, format: UInt32) -> OSStatus {
        touch("setBluetoothFormat")
        if deviceID == Self.otherOutputID {
            record("btfo@other=\(format)")
            return noErr
        }
        record("btfo=\(format)")
        let routedElsewhere: Bool = lock.withLock {
            guard profile == .routedElsewhere else { return false }
            // Accepted, but 'avcp' stays 'hnet' until the route comes back.
            guard latchesFormatWhileRoutedElsewhere else {
                events.append("btfo=\(format) not latched (hnet)")
                return true
            }
            if btfoFormat == format { return true }
            btfoFormat = format
            if format == BluetoothAudioProperty.formatA2DP && inputRunning {
                events.append("btfo=0 ignored (input IO running)")
                return true
            }
            linkChangeToken += 1
            if format == BluetoothAudioProperty.formatStereoHFP {
                returnProfile = .sco
                returnSampleRate = (outputRunning && !busyEngageLandsHighStereo) ? 24_000 : 48_000
            } else {
                returnProfile = .a2dp
                returnSampleRate = 48_000
            }
            return true
        }
        if routedElsewhere {
            return noErr
        }
        if format == BluetoothAudioProperty.formatStereoHFP {
            let (sameFormat, alreadySCO, lowStereo, token): (Bool, Bool, Bool, Int) = lock.withLock {
                if btfoFormat == format { return (true, false, false, linkChangeToken) }
                btfoFormat = format
                if profile == .sco { return (false, true, false, linkChangeToken) }
                let forced = forcedLowStereoEngages > 0
                if forced { forcedLowStereoEngages -= 1 }
                linkChangeToken += 1
                return (false, false, (outputRunning && !busyEngageLandsHighStereo) || forced, linkChangeToken)
            }
            if sameFormat {
                return noErr
            }
            if alreadySCO {
                record("btfo=1 ignored (already tsco)")
                return noErr
            }
            linkQueue.asyncAfter(deadline: .now() + scoDelay) { [self] in
                lock.withLock {
                    // A later btfo write superseded this reconfigure.
                    guard linkChangeToken == token else { return }
                    // Another device took the route before the reconfigure finished.
                    if profile == .routedElsewhere {
                        returnProfile = .sco
                        returnSampleRate = lowStereo ? 24_000 : 48_000
                        return
                    }
                    profile = .sco
                    sampleRate = lowStereo ? 24_000 : 48_000
                    events.append("avcp=tsco")
                }
                fireListeners()
            }
        } else {
            let (sameFormat, inputBusy, token): (Bool, Bool, Int) = lock.withLock {
                if btfoFormat == format { return (true, false, linkChangeToken) }
                btfoFormat = format
                if inputRunning { return (false, true, linkChangeToken) }
                linkChangeToken += 1
                return (false, false, linkChangeToken)
            }
            if sameFormat {
                record("btfo=0 ignored (currFormat already 0)")
                return noErr
            }
            if inputBusy {
                record("btfo=0 ignored (input IO running)")
                return noErr
            }
            linkQueue.asyncAfter(deadline: .now() + a2dpDelay) { [self] in
                lock.withLock {
                    guard linkChangeToken == token else { return }
                    if profile == .routedElsewhere {
                        returnProfile = .a2dp
                        returnSampleRate = 48_000
                        return
                    }
                    profile = .a2dp
                    sampleRate = 48_000
                    events.append("avcp=tacl")
                }
                fireListeners()
            }
        }
        return noErr
    }

    func getVirtualMainVolume(_ deviceID: AudioDeviceID) -> Float? { touch("getVirtualMainVolume"); return 0.5 }
    func hasSettableVirtualMainVolume(_ deviceID: AudioDeviceID) -> Bool { touch("hasSettableVirtualMainVolume"); return true }
    func hasSettableVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool { touch("hasSettableVolume"); return true }
    func getChannelVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Float? { touch("getChannelVolume"); return 0.5 }
    func setChannelVolume(_ deviceID: AudioDeviceID, element: AudioObjectPropertyElement, volume: Float) -> OSStatus {
        touch("setChannelVolume")
        return noErr
    }
    func setVirtualMainVolume(_ deviceID: AudioDeviceID, volume: Float) -> OSStatus { touch("setVirtualMainVolume"); return noErr }

    func addPropertyListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        queue: DispatchQueue,
        block: @escaping @Sendable () -> Void
    ) -> CoreAudioListenerToken? {
        touch("addPropertyListener")
        lock.withLock { listeners.append(block) }
        return nil
    }

    func discoverBluetoothHeadsets() -> [BluetoothHeadsetDevice] {
        touch("discoverBluetoothHeadsets")
        if discoveryDelay > 0 {
            Thread.sleep(forTimeInterval: discoveryDelay)
        }
        return lock.withLock {
            discoveryCount += 1
            guard isConnected else { return [] }
            var found = [BluetoothHeadsetDevice(
                outputDeviceID: Self.outputID,
                inputDeviceID: inputPresent ? Self.inputID : nil,
                name: name,
                outputUID: "TEST:output",
                modelUID: modelUID,
                transportType: kAudioDeviceTransportTypeBluetooth,
                stereoHFPSupported: isStereoHFPSupported,
                stereoHFPAllowed: allowed,
                stereoHFPEnabled: shen,
                formatSettable: isStereoHFPSupported,
                currentProfileRaw: profileReadable ? profile.rawValue : nil,
                nominalSampleRate: sampleRate,
                isOutputRunning: outputRunning,
                isInputRunning: inputRunning,
                isDefaultOutput: true,
                allBudsInEar: budsInEar
            )]
            if let otherHeadsetProfile {
                found.append(BluetoothHeadsetDevice(
                    outputDeviceID: Self.otherOutputID,
                    inputDeviceID: nil,
                    name: "Other AirPods",
                    outputUID: "TEST:other",
                    modelUID: modelUID,
                    transportType: kAudioDeviceTransportTypeBluetooth,
                    stereoHFPSupported: true,
                    stereoHFPAllowed: true,
                    stereoHFPEnabled: true,
                    formatSettable: true,
                    currentProfileRaw: otherHeadsetProfile.rawValue,
                    nominalSampleRate: 48_000,
                    isOutputRunning: false,
                    isInputRunning: false,
                    isDefaultOutput: false
                ))
            }
            return found
        }
    }
}

final class RecordingInputKeeper: InputKeeperControlling, @unchecked Sendable {
    private let hardware: ScriptedHeadsetHardware
    private let lock = NSLock()
    private var holding = false
    private var starts = 0

    var onDeviceDied: (@Sendable (AudioDeviceID) -> Void)?
    var startDelay: TimeInterval = 0

    init(hardware: ScriptedHeadsetHardware) {
        self.hardware = hardware
    }

    var isHolding: Bool { lock.withLock { holding } }
    var startCalls: Int { lock.withLock { starts } }

    func startHolding(inputDeviceID: AudioDeviceID) -> Bool {
        lock.withLock { starts += 1 }
        if startDelay > 0 { Thread.sleep(forTimeInterval: startDelay) }
        if lock.withLock({ holding }) { return true }
        hardware.record("keeper.start(avcp=\(hardware.profileName))")
        hardware.setInputRunning(true)
        lock.withLock { holding = true }
        return true
    }

    func stopHolding() {
        let wasHolding = lock.withLock {
            let was = holding
            holding = false
            return was
        }
        guard wasHolding else { return }
        hardware.record("keeper.stop")
        hardware.stopInputSoon()
    }
}
