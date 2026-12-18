import Foundation

// What each MCP tool call does in the app: the same actions as the menu, the settings pages
// and the Shortcuts actions. Nothing here approves or trashes Visor pictures: approving pictures
// stays a human step. The only settings agents change are Visor's interval and shuffle.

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
        case .setWallpaperInterval(let minutes):
            visor.interval = TimeInterval(minutes) * 60
            return visorStatus(visor)
        case .setWallpaperShuffle(let shuffle):
            visor.shuffle = shuffle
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
                 pendingApproval: visor.pending.count, error: visor.error,
                 intervalMinutes: Int((visor.interval / 60).rounded()), shuffle: visor.shuffle)
    }
}
