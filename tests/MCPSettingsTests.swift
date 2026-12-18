import Foundation
import Observation

// The settings and picture tools, run through MCPCommand and MCP.perform against real Jetpack,
// Comms and Visor models (with the tests' fakes, temp folders and temp settings), the way the
// app runs them. Each change must reach the live model and notify observers, because that is
// what the settings pages draw from: a value only written to UserDefaults would leave the page
// stale until a restart.

/// Runs one tool call as the app does and returns its reply as JSON, or the error message.
@MainActor
private func mcpCall(_ tool: String, _ arguments: [String: Any]? = nil,
                     jetpack: Jetpack, visor: Visor, comms: Comms) -> Result<NSDictionary, MCPWire.Failure> {
    var reply: Result<NSDictionary, MCPWire.Failure>?
    Task { @MainActor in
        do {
            let result = try await MCP.perform(try MCPCommand(mcpLine(tool, arguments)), jetpack: jetpack, visor: visor, comms: comms)
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as! NSDictionary
            reply = .success(json)
        } catch {
            reply = .failure(error as? MCPWire.Failure ?? MCPWire.Failure("\(error)"))
        }
    }
    let deadline = Date().addingTimeInterval(10)
    while reply == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return reply ?? .failure(MCPWire.Failure("timed out"))
}

/// Whether reading `read` registered an observation that `change` then fired, as a SwiftUI view would see it.
@MainActor
private func notifies(_ read: () -> Void, when change: () -> Void) -> Bool {
    final class Flag: @unchecked Sendable { var fired = false }
    let flag = Flag()
    withObservationTracking(read) { flag.fired = true }
    change()
    return flag.fired
}

/// The standard settings that differ between two snapshots.
private func changedKeys(_ before: [String: Any], _ after: [String: Any]) -> Set<String> {
    Set(before.keys).union(after.keys).filter { key in
        switch (before[key], after[key]) {
        case (nil, nil): false
        case let (a?, b?): !(a as AnyObject).isEqual(b)
        default: true
        }
    }
}

@MainActor
private struct Models {
    let jetpack: Jetpack
    let visor: Visor
    let comms: Comms
    let fixture: CommsPresetsAndIdleFixture
    let dir: URL

    init() {
        dir = emptyFolder()
        jetpack = Jetpack(setShortcutsOff: { _ in })
        visor = Visor(approvals: dir.appendingPathComponent("approved.json"))
        fixture = CommsPresetsAndIdleFixture()
        comms = fixture.makeController()
    }

    func call(_ tool: String, _ arguments: [String: Any]? = nil) -> Result<NSDictionary, MCPWire.Failure> {
        mcpCall(tool, arguments, jetpack: jetpack, visor: visor, comms: comms)
    }

    func tearDown() {
        fixture.tearDown()
        try? FileManager.default.removeItem(at: dir)
        for key in UserDefaults.standard.dictionaryRepresentation().keys
        where key.hasPrefix("jetpack.") || key.hasPrefix("visor.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

@MainActor
func test_mcp_settings_tools_change_the_live_models() {
    // Jetpack stays off: turned on in the (untrusted) test binary it would show the Accessibility prompt.
    UserDefaults.standard.set(false, forKey: "jetpack.enabled")
    let models = Models()
    defer { models.tearDown() }
    let jetpack = models.jetpack, visor = models.visor, comms = models.comms
    let before = UserDefaults.standard.dictionaryRepresentation()

    // Jetpack
    var reply = models.call("jetpack_settings", ["keyboard": false, "swipe": false, "speed": "faster", "followApps": false,
                                                 "stayOnEmptyDesktops": false, "turnOffAnimatedShortcuts": false])
    check(!jetpack.keyboard && !jetpack.swipe && jetpack.speed == .faster && !jetpack.follow
          && !jetpack.stayOnEmptyDesktops && !jetpack.turnOffSystemShortcuts, "Jetpack's live settings changed")
    check((try? reply.get()) == ["on": false, "keyboard": false, "swipe": false, "speed": "faster", "followApps": false,
                                 "stayOnEmptyDesktops": false, "turnOffAnimatedShortcuts": false] as NSDictionary,
          "jetpack_settings returns them all, got \(reply)")
    check(UserDefaults.standard.integer(forKey: "jetpack.speed") == JetpackSpeed.faster.rawValue, "and saves them")
    check(notifies({ _ = jetpack.swipe }) { _ = models.call("jetpack_settings", ["swipe": true]) }, "the Jetpack page sees the change")
    check((try? models.call("jetpack_settings").get())?["swipe"] as? Bool == true, "no arguments reads the settings")

    // Comms
    let headset = comms.selectedHeadset?.name ?? ""
    reply = models.call("comms_settings", ["preset": "alwaysReady", "pauseWhenIdle": "10 min", "instantMic": false,
                                           "keepActiveWhilePlaying": false, "pauseOnSleep": false, "pauseOnScreenLock": true,
                                           "turnOnWhenAirPodsConnect": false, "headset": headset])
    check(!comms.prewarmMic && comms.idlePauseMode == .userActivity && comms.idleTimeout == .tenMinutes
          && !comms.deferReleaseWhilePlaying && !comms.pauseOnSleep && comms.pauseOnScreenLock && !comms.autoEnableOnConnect,
          "Comms' live settings changed, the preset first and then the rest")
    let commsReply = try? reply.get()
    check(commsReply?["pauseWhenIdle"] as? String == "10 min" && commsReply?["instantMic"] as? Bool == false
          && commsReply?["preset"] as? String == (comms.activePreset?.rawValue ?? "custom")
          && commsReply?["headset"] as? String == headset && commsReply?["headsets"] as? [String] == comms.headsets.map(\.name),
          "comms_settings returns them all, got \(reply)")
    check(notifies({ _ = comms.idlePauseMode }) { _ = models.call("comms_settings", ["pauseWhenIdle": "15 min after mic"]) }
          && comms.idlePauseMode == .micActivity, "the Comms page sees the change")
    check(notifies({ _ = comms.activePreset }) { _ = models.call("comms_settings", ["preset": "batterySaver"]) }
          && comms.activePreset == .batterySaver, "a preset alone applies it")
    let pauseOnSleep = comms.pauseOnSleep
    check(models.call("comms_settings", ["headset": "Nobody's AirPods", "pauseOnSleep": !pauseOnSleep])
          == .failure(MCPWire.Failure("No connected headset named Nobody's AirPods. Connected: \(comms.headsets.map(\.name).joined(separator: ", ")).")),
          "an unknown headset is refused")
    check(comms.pauseOnSleep == pauseOnSleep, "and nothing else in that call changed")

    // Visor
    let folder = models.dir.appendingPathComponent("pictures")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    reply = models.call("visor_settings", ["folder": folder.path, "intervalMinutes": 4, "shuffle": true, "onlyApprovedPictures": true])
    check(visor.folder.path == folder.path && visor.interval == 240 && visor.shuffle && visor.approvedOnly, "Visor's live settings changed")
    check((try? reply.get()) == ["on": false, "folder": folder.path, "intervalMinutes": 4, "shuffle": true,
                                 "onlyApprovedPictures": true, "wallhaven": false] as NSDictionary, "visor_settings returns them all, got \(reply)")
    check(UserDefaults.standard.double(forKey: "visor.interval") == 240, "and saves them")
    // The bug that started this: an agent set 4 minutes, the page kept showing 15.
    check(notifies({ _ = visor.interval }) { _ = models.call("visor_settings", ["intervalMinutes": 7]) } && visor.interval == 420,
          "the Visor page sees a new interval at once")
    check(notifies({ _ = visor.shuffle }) { _ = models.call("visor_settings", ["shuffle": false]) } && !visor.shuffle,
          "and a new shuffle")
    check(models.call("visor_settings", ["wallhaven": true, "intervalMinutes": 9])
          == .failure(MCPWire.Failure("Wallhaven downloads can only be turned on in Spacesuit's Visor page: "
                                      + "the user has to accept wallhaven.cc's terms first.")), "agents can't accept wallhaven.cc's terms")
    check(!visor.wallhaven && visor.interval == 420, "and nothing in that call changed")
    let missing = models.dir.appendingPathComponent("nope").path
    check(models.call("visor_settings", ["folder": missing, "intervalMinutes": 9]) == .failure(MCPWire.Failure("No folder at \(missing).")),
          "a missing folder is refused")
    check(visor.folder.path == folder.path && visor.interval == 420, "and nothing in that call changed")

    // Turning rotation on with nothing to show says so, instead of a plain success.
    let empty = models.dir.appendingPathComponent("empty")
    try! FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    check(models.call("visor_settings", ["folder": empty.path, "on": true])
          == .failure(MCPWire.Failure("Rotation is on, but: No images in \(empty.path). Add .jpg, .png or .heic files.")),
          "a failed first picture is reported, got \(models.call("visor_status"))")
    check(visor.rotating, "and rotation stays on, as on the page")
    _ = models.call("visor_settings", ["on": false])

    // Only the tools' own settings: never General's (appearance, menu bar, MCP, usage count).
    let changed = changedKeys(before, UserDefaults.standard.dictionaryRepresentation())
    check(changed.allSatisfy { $0.hasPrefix("jetpack.") || $0.hasPrefix("visor.") }, "only tool settings changed, got \(changed.sorted())")
    check(changed.isDisjoint(with: ["appearance", "showInMenuBar", MCP.enabledKey, Usage.enabledKey]), "General is untouched")
}

@MainActor
func test_mcp_picture_tools_approve_add_and_refuse_unknown_names() {
    let models = Models()
    defer { models.tearDown() }
    let visor = models.visor
    let folder = models.dir.appendingPathComponent("pictures")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    _ = picture("old.jpg", in: folder)
    _ = models.call("visor_settings", ["folder": folder.path, "onlyApprovedPictures": true])
    drain()
    _ = picture("new.jpg", in: folder)
    _ = picture("other.jpg", in: folder)
    func waiting() -> [String]? { (try? models.call("visor_status").get())?["waiting"] as? [String] }
    check(waiting()?.sorted() == ["new.jpg", "other.jpg"], "visor_status lists the waiting pictures, got \(String(describing: waiting()))")

    check(models.call("approve_pictures", ["names": ["new.jpg", "ghost.jpg"]])
          == .failure(MCPWire.Failure("Not waiting for approval: ghost.jpg. Waiting: new.jpg, other.jpg.")), "unknown names are refused")
    check(waiting()?.count == 2, "and nothing was approved")
    check(models.call("trash_pictures", ["names": ["old.jpg"]])
          == .failure(MCPWire.Failure("Not waiting for approval: old.jpg. Waiting: new.jpg, other.jpg.")),
          "only waiting pictures can be trashed, as on the page")
    check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("old.jpg").path), "and it is still there")

    check(notifies({ _ = visor.pending }) { _ = models.call("approve_pictures", ["names": ["new.jpg"]]) }
          && visor.pending.map(\.lastPathComponent) == ["other.jpg"], "approving one updates the page's waiting list")
    check((try? models.call("approve_pictures").get())?["waiting"] as? [String] == [], "no names approves the rest")

    let outside = models.dir.appendingPathComponent("from-agent.jpg")
    FileManager.default.createFile(atPath: outside.path, contents: jpegBytes + Data("agent".utf8))
    check((try? models.call("add_pictures", ["paths": [outside.path]]).get())?["waiting"] as? [String] == [],
          "an added picture is approved")
    check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("from-agent.jpg").path), "and copied into the folder")
    let gone = models.dir.appendingPathComponent("gone.jpg").path
    check(models.call("add_pictures", ["paths": [gone]]) == .failure(MCPWire.Failure("No file at \(gone).")), "a missing file is refused")
    // shortcut: trash_pictures' success path isn't run, because it would put the temp file in the real Trash.
}
