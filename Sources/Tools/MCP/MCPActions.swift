import Foundation

// What each MCP tool call does in the app: the same actions as the menu, the settings pages
// and the Shortcuts actions. Agents can change everything on the Jetpack, Comms and Visor pages
// (not General), on the live models, so the pages show each change at once. Turning Wallhaven
// downloads on stays a human step: it needs the user to accept wallhaven.cc's terms.

extension MCP {
    static func perform(_ command: MCPCommand, jetpack: Jetpack, visor: Visor, comms: Comms) async throws -> any Encodable {
        switch command {
        case .listDesktops:
            let displays = desktopStrips()
            guard let strip = desktopStrip() else { throw MCPWire.Failure("Couldn't read the desktops from macOS.") }
            return MCPDesktops(
                display: strip.displayName, current: strip.current + 1, count: strip.names.count, desktops: strip.names,
                displays: displays.map { .init(name: $0.displayName, current: $0.current + 1, desktops: $0.names) },
                jetpack: jetpackStatus(jetpack))
        case .switchDesktop(let target):
            guard let info = spaceInfo() else { throw MCPWire.Failure("Couldn't read the desktops from macOS.") }
            let count = info.ids.count
            // A wrong index is the caller's mistake whatever Jetpack's state, so say that first.
            if case .index(let index) = target, index > count {
                throw MCPWire.Failure("There are only \(count) desktops on this display.")
            }
            let status = jetpackStatus(jetpack)
            guard status == "on" else { throw MCPWire.Failure(jetpackProblem(status)) }
            let current = startIndex(info, now: Date())
            let to: Int
            switch target {
            case .index(let index):
                to = index - 1
                if to != current { _ = switchTo(space: info.ids[to]) }
            case .left, .right:
                let right = target == .right
                guard let next = nextIndex(current: current, count: count, right: right) else {
                    throw MCPWire.Failure("Already on the \(right ? "last" : "first") desktop.")
                }
                to = next
                switchSpace(right: right)
            }
            return MCPSwitched(from: current + 1, to: to + 1, count: count)
        case .commsStatus:
            return MCPComms(on: comms.isEnabled, status: comms.state.badgeText)
        case .engageHighStereo:
            let status = try await comms.engageHighStereo()
            return MCPComms(on: comms.isEnabled, status: status)
        case .releaseHighStereo:
            comms.isEnabled = false
            return MCPComms(on: false, status: comms.state.badgeText)
        case .visorStatus:
            await withCheckedContinuation { done in visor.refreshPending { done.resume() } }
            return visorStatus(visor)
        case .nextWallpaper:
            await withCheckedContinuation { done in visor.next { done.resume() } }
            if let error = visor.error { throw MCPWire.Failure(error) }
            return visorStatus(visor)
        case .restoreWallpaper:
            await withCheckedContinuation { done in visor.restore { done.resume() } }
            if let error = visor.error { throw MCPWire.Failure(error) }
            return visorStatus(visor)
        case .jetpackSettings(let new):
            // `on` first: turning Jetpack off before the rest means no hotkey or tap goes on in between.
            set(new.on, jetpack, \.enabled)
            set(new.keyboard, jetpack, \.keyboard)
            set(new.swipe, jetpack, \.swipe)
            set(new.speed.flatMap { MCPCommand.speeds.firstIndex(of: $0) }.flatMap(JetpackSpeed.init(rawValue:)), jetpack, \.speed)
            set(new.followApps, jetpack, \.follow)
            set(new.stayOnEmptyDesktops, jetpack, \.stayOnEmptyDesktops)
            set(new.turnOffAnimatedShortcuts, jetpack, \.turnOffSystemShortcuts)
            return jetpackSettings(jetpack)
        case .commsSettings(let new):
            var headsetUID: String?
            if let name = new.headset {
                guard let headset = comms.headsets.first(where: { $0.name == name || $0.outputUID == name }) else {
                    throw MCPWire.Failure("No connected headset named \(name). Connected: "
                        + (comms.headsets.isEmpty ? "none" : comms.headsets.map(\.name).joined(separator: ", ")) + ".")
                }
                headsetUID = headset.outputUID
            }
            if let preset = new.preset.flatMap(CommsPreset.init(rawValue:)) { comms.applyPreset(preset) }
            set(new.instantMic, comms, \.prewarmMic)
            if let choice = new.pauseWhenIdle {
                switch choice {
                case "never": set(.off, comms, \.idlePauseMode)
                case "15 min after mic": set(.micActivity, comms, \.idlePauseMode)
                default:
                    set(.userActivity, comms, \.idlePauseMode)
                    set(IdleTimeoutOption.allCases.first { $0.label == choice }, comms, \.idleTimeout)
                }
            }
            set(new.keepActiveWhilePlaying, comms, \.deferReleaseWhilePlaying)
            set(new.pauseOnSleep, comms, \.pauseOnSleep)
            set(new.pauseOnScreenLock, comms, \.pauseOnScreenLock)
            set(new.notifyIfAirPodsDrop, comms, \.notifyOnDisconnect)
            set(new.turnOnWhenAirPodsConnect, comms, \.autoEnableOnConnect)
            if let headsetUID, comms.selectedHeadset?.outputUID != headsetUID { comms.selectedOutputUID = headsetUID }
            return commsSettings(comms)
        case .visorSettings(let new):
            // Everything that can fail is checked before anything changes.
            var folder: URL?
            if let path = new.folder {
                let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
                    throw MCPWire.Failure("No folder at \(url.path).")
                }
                folder = url
            }
            if new.wallhaven == true && !visor.wallhaven {
                throw MCPWire.Failure("Wallhaven downloads can only be turned on in Spacesuit's Visor page: "
                    + "the user has to accept wallhaven.cc's terms first.")
            }
            let turningOn = new.on == true && !visor.rotating
            set(folder, visor, \.folder)
            set(new.intervalMinutes.map { TimeInterval($0) * 60 }, visor, \.interval)
            set(new.shuffle, visor, \.shuffle)
            set(new.onlyApprovedPictures, visor, \.approvedOnly)
            set(new.wallhaven, visor, \.wallhaven)
            // Last: turning rotation on shows the next picture from the folder set above.
            set(new.on, visor, \.rotating)
            // Visor's work queue is serial, so this also waits for the first picture turning on showed.
            await withCheckedContinuation { done in visor.refreshPending { done.resume() } }
            if turningOn, let error = visor.error { throw MCPWire.Failure("Rotation is on, but: \(error)") }
            return visorSettings(visor)
        case .approvePictures(let names):
            await withCheckedContinuation { done in visor.refreshPending { done.resume() } }
            let pictures = try waiting(names ?? visor.pending.map(\.lastPathComponent), in: visor)
            try await finish { done in visor.approve(pictures, then: done) }
            return visorStatus(visor)
        case .trashPictures(let names):
            await withCheckedContinuation { done in visor.refreshPending { done.resume() } }
            let pictures = try waiting(names, in: visor)
            try await finish { done in visor.trash(pictures, then: done) }
            return visorStatus(visor)
        case .addPictures(let paths):
            let files = paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            if let missing = files.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
                throw MCPWire.Failure("No file at \(missing.path).")
            }
            try await finish { done in visor.add(files, then: done) }
            return visorStatus(visor)
        }
    }

    private static func jetpackStatus(_ jetpack: Jetpack) -> String {
        !jetpack.enabled ? "off" : !jetpack.trusted ? "needs permission" : jetpack.needsRestart ? "needs restart" : "on"
    }

    private static func jetpackProblem(_ status: String) -> String {
        switch status {
        case "off": return "Jetpack is off. Turn it on in Spacesuit to switch desktops."
        case "needs permission":
            return "Spacesuit isn't allowed to control the Mac. Allow it in System Settings › Privacy & Security, "
                + "then restart Spacesuit from its Jetpack page."
        default: return "Restart Spacesuit from its Jetpack page so the new permission applies."
        }
    }

    private static func visorStatus(_ visor: Visor) -> MCPVisor {
        MCPVisor(on: visor.rotating, current: visor.current?.lastPathComponent,
                 waiting: visor.pending.map(\.lastPathComponent), error: visor.error)
    }

    /// Assigns only a given, different value: each setting's didSet does real work.
    private static func set<Object: AnyObject, Value: Equatable>(
        _ value: Value?, _ object: Object, _ key: ReferenceWritableKeyPath<Object, Value>
    ) {
        if let value, object[keyPath: key] != value { object[keyPath: key] = value }
    }

    private static func jetpackSettings(_ jetpack: Jetpack) -> MCPJetpackSettings {
        MCPJetpackSettings(on: jetpack.enabled, keyboard: jetpack.keyboard, swipe: jetpack.swipe,
                           speed: MCPCommand.speeds[jetpack.speed.rawValue], followApps: jetpack.follow,
                           stayOnEmptyDesktops: jetpack.stayOnEmptyDesktops,
                           turnOffAnimatedShortcuts: jetpack.turnOffSystemShortcuts)
    }

    private static func commsSettings(_ comms: Comms) -> MCPCommsSettings {
        let idle = switch comms.idlePauseMode {
        case .off: "never"
        case .micActivity: "15 min after mic"
        case .userActivity: comms.idleTimeout.label
        }
        return MCPCommsSettings(
            preset: comms.activePreset?.rawValue ?? "custom", instantMic: comms.prewarmMic, pauseWhenIdle: idle,
            keepActiveWhilePlaying: comms.deferReleaseWhilePlaying, pauseOnSleep: comms.pauseOnSleep,
            pauseOnScreenLock: comms.pauseOnScreenLock, notifyIfAirPodsDrop: comms.notifyOnDisconnect,
            turnOnWhenAirPodsConnect: comms.autoEnableOnConnect, headset: comms.selectedHeadset?.name,
            headsets: comms.headsets.map(\.name))
    }

    private static func visorSettings(_ visor: Visor) -> MCPVisorSettings {
        MCPVisorSettings(on: visor.rotating, folder: visor.folder.path, intervalMinutes: Int((visor.interval / 60).rounded()),
                         shuffle: visor.shuffle, onlyApprovedPictures: visor.approvedOnly, wallhaven: visor.wallhaven)
    }

    /// The waiting pictures with these file names, or an error naming the ones that aren't waiting.
    private static func waiting(_ names: [String], in visor: Visor) throws -> [URL] {
        let byName = Dictionary(visor.pending.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
        let unknown = names.filter { byName[$0] == nil }
        guard unknown.isEmpty else {
            throw MCPWire.Failure("Not waiting for approval: \(unknown.joined(separator: ", ")). Waiting: "
                + (byName.isEmpty ? "none" : byName.keys.sorted().joined(separator: ", ")) + ".")
        }
        return names.compactMap { byName[$0] }
    }

    /// Runs a Visor change that reports its failure, and throws it.
    private static func finish(_ start: (@escaping (String?) -> Void) -> Void) async throws {
        let failure: String? = await withCheckedContinuation { done in start { done.resume(returning: $0) } }
        if let failure { throw MCPWire.Failure(failure) }
    }
}
