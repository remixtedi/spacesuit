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
    check((try? models.call("visor_settings", ["folder": missing, "intervalMinutes": 9]).get()) == nil, "a missing folder is refused")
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
    func waiting() -> [String]? { (try? models.call("visor_status").get())?["waiting"] as? [String] }

    // An agent pointing Visor at a folder, or turning approval on, approves nothing (the settings
    // page does, because the user picked the folder). Live test: a folder change approved everything.
    _ = models.call("visor_settings", ["folder": folder.path, "onlyApprovedPictures": true])
    check(waiting() == ["old.jpg"], "a folder an agent picked approves nothing, got \(String(describing: waiting()))")
    _ = models.call("visor_settings", ["onlyApprovedPictures": false])
    _ = models.call("visor_settings", ["onlyApprovedPictures": true])
    check(waiting() == ["old.jpg"], "turning approval off and on approves nothing")
    // The live repro: approval already on, then a folder change.
    let other = models.dir.appendingPathComponent("other")
    try! FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    _ = picture("planted.jpg", in: other)
    _ = models.call("visor_settings", ["folder": other.path])
    check(waiting() == ["planted.jpg"], "switching folders with approval on approves nothing, got \(String(describing: waiting()))")
    _ = models.call("visor_settings", ["folder": folder.path])
    _ = picture("new.jpg", in: folder)
    check(waiting()?.sorted() == ["new.jpg", "old.jpg"], "visor_status lists the waiting pictures, got \(String(describing: waiting()))")

    check(models.call("approve_pictures", ["names": ["new.jpg", "ghost.jpg"]])
          == .failure(MCPWire.Failure("Not waiting for approval: ghost.jpg. Waiting: new.jpg, old.jpg.")), "unknown names are refused")
    for name in ["../new.jpg", "/etc/hosts", "..", "new.jpg\u{0}", "new.jpg\n"] {
        check((try? models.call("approve_pictures", ["names": [name]]).get()) == nil, "a path or odd name is refused: \(name.debugDescription)")
    }
    check(waiting()?.count == 2, "and nothing was approved")
    check(models.call("approve_pictures") == .failure(MCPWire.Failure("Give names: the pictures to approve, from visor_status' waiting list.")),
          "there is no approve-all")
    check(notifies({ _ = visor.pending }) { _ = models.call("approve_pictures", ["names": ["new.jpg"]]) }
          && visor.pending.map(\.lastPathComponent) == ["old.jpg"], "approving one updates the page's waiting list")

    check(models.call("trash_pictures", ["names": ["new.jpg"]])
          == .failure(MCPWire.Failure("Not waiting for approval: new.jpg. Waiting: old.jpg.")),
          "only waiting pictures can be trashed, as on the page")
    check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("new.jpg").path), "and it is still there")

    // add_pictures copies real pictures only, and approves none of them.
    let outside = models.dir.appendingPathComponent("from-agent.jpg")
    FileManager.default.createFile(atPath: outside.path, contents: jpegBytes + Data("agent".utf8))
    let fake = models.dir.appendingPathComponent("fake.jpg") // a JPEG's first bytes, then text
    FileManager.default.createFile(atPath: fake.path, contents: Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data("not a picture".utf8))
    let huge = models.dir.appendingPathComponent("huge.jpg") // sparse: big on paper, nothing on disk
    FileManager.default.createFile(atPath: huge.path, contents: jpegBytes)
    let handle = try! FileHandle(forWritingTo: huge)
    try! handle.truncate(atOffset: UInt64(Visor.maxPictureBytes + 1))
    try! handle.close()
    let link = models.dir.appendingPathComponent("link.jpg")
    try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    let downloads = userHome.appendingPathComponent("Downloads")
    try! FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    let protected = downloads.appendingPathComponent("p.jpg")
    FileManager.default.createFile(atPath: protected.path, contents: jpegBytes)
    defer { try? FileManager.default.removeItem(at: downloads) }
    let gone = models.dir.appendingPathComponent("gone.jpg")
    let added = try? models.call("add_pictures", ["paths": [outside, fake, huge, link, protected, gone].map(\.path)]).get()
    check(added?["skipped"] as? [String] == [fake, huge, link, protected, gone].map(\.path),
          "fakes, oversized files, links, protected folders and missing files are skipped and listed, got \(String(describing: added))")
    check(added?["waiting"] as? [String] == ["from-agent.jpg", "old.jpg"], "the added picture waits for approval")
    check(try! FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["from-agent.jpg", "new.jpg", "old.jpg"],
          "only the real picture was copied")
    // A missing file and a non-picture get the same answer, so errors don't tell what exists.
    let nothing = "Added nothing. Give JPEG, PNG or HEIC files up to 200 MB outside Desktop, "
        + "Documents, Downloads, iCloud Drive, ~/Library and external volumes."
    check(models.call("add_pictures", ["paths": [gone.path]]) == .failure(MCPWire.Failure(nothing)), "a missing file")
    check(models.call("add_pictures", ["paths": [fake.path]]) == .failure(MCPWire.Failure(nothing)), "a fake picture, same answer")

    // trash_pictures trashes only what add_pictures added. Live test: an agent pointed Visor at a
    // folder, turned approval on and trashed a picture it never added. (Test builds delete, not trash.)
    check(models.call("trash_pictures", ["names": ["old.jpg", "from-agent.jpg"]])
          == .failure(MCPWire.Failure("trash_pictures only trashes pictures add_pictures added. "
                                      + "The user can trash old.jpg on Spacesuit's Visor page.")),
          "a picture the agent didn't add is refused, got \(models.call("trash_pictures", ["names": ["old.jpg"]]))")
    check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("from-agent.jpg").path), "and the whole call trashed nothing")
    // Adding a picture that is in the folder already copies nothing, so it doesn't make it trashable.
    check((try? models.call("add_pictures", ["paths": [folder.appendingPathComponent("old.jpg").path]]).get()) != nil, "re-adding old.jpg")
    check((try? models.call("trash_pictures", ["names": ["old.jpg"]]).get()) == nil, "re-adding doesn't make it trashable")
    check((try? models.call("trash_pictures", ["names": ["from-agent.jpg"]]).get())?["waiting"] as? [String] == ["old.jpg"],
          "the agent's own picture is trashed")
    check(try! FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["new.jpg", "old.jpg"], "only it is gone")
}

@MainActor
func test_mcp_refuses_folders_and_changes_that_would_show_a_permission_prompt() {
    let models = Models()
    defer { models.tearDown() }
    let visor = models.visor, comms = models.comms, jetpack = models.jetpack

    // Visor: reading Downloads (and the like) shows macOS's prompt and stalled Visor in the live test.
    let refused = { (path: String) in
        MCPWire.Failure("Can't use \(path) as the wallpapers folder. Give an existing folder outside "
            + "Desktop, Documents, Downloads, iCloud Drive, ~/Library and external volumes.")
    }
    let before = visor.folder
    for name in ["Downloads", "Desktop/x", "Documents", "Library/Mobile Documents", "Pictures/Photos Library.photoslibrary"] {
        let url = userHome.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        check(models.call("visor_settings", ["folder": url.path, "shuffle": !visor.shuffle]) == .failure(refused(url.path)),
              "\(name) is refused")
        try? FileManager.default.removeItem(at: url)
    }
    check(models.call("visor_settings", ["folder": "/Volumes/USB"]) == .failure(refused("/Volumes/USB")), "external volumes are refused")
    let missing = models.dir.appendingPathComponent("nope")
    check(models.call("visor_settings", ["folder": missing.path]) == .failure(refused(missing.path)),
          "a missing folder gets the same answer")
    check(visor.folder == before, "and the folder never changed")

    // Jetpack: turning it on without Accessibility shows the system prompt.
    if !jetpack.trusted {
        UserDefaults.standard.set(false, forKey: "jetpack.enabled")
        let off = Jetpack(setShortcutsOff: { _ in })
        check((try? mcpCall("jetpack_settings", ["on": true, "swipe": false], jetpack: off, visor: visor, comms: comms).get()) == nil,
              "Jetpack can't be turned on without Accessibility")
        check(!off.enabled && off.swipe, "and nothing in that call changed")
    }

    // Comms: notifications (the fixture says macOS hasn't allowed them).
    check((try? models.call("comms_settings", ["notifyIfAirPodsDrop": true, "pauseOnSleep": !comms.pauseOnSleep]).get()) == nil,
          "notifications can't be turned on before macOS allows them")
    check(!comms.notifyOnDisconnect, "and the option stays off")

    // Comms: Instant Mic, directly or through a preset, before the mic was allowed.
    let fixture = CommsPresetsAndIdleFixture()
    defer { fixture.tearDown() }
    let undecided = fixture.makeController(micAuthorization: { .notDetermined })
    undecided.prewarmMic = false
    func change(_ arguments: [String: Any]) -> Bool {
        (try? mcpCall("comms_settings", arguments, jetpack: jetpack, visor: visor, comms: undecided).get()) != nil
    }
    check(!change(["instantMic": true]) && !change(["preset": "balanced"]), "Instant Mic needs the mic allowed first")
    check(!undecided.prewarmMic, "and stays off")
    check(change(["pauseOnSleep": true]), "other settings still work")
    undecided.prewarmMic = true
    check((try? mcpCall("engage_high_stereo", jetpack: jetpack, visor: visor, comms: undecided).get()) == nil,
          "engaging with Instant Mic on would prompt for the mic")
    check(!undecided.isEnabled, "and Comms stays off")

    // Live test: a preset with instantMic false, while engaged, opened the mic for a moment, and an
    // undecided mic would have shown the prompt.
    var requests = 0
    let engaged = fixture.makeController(micAuthorization: { .notDetermined }, requestMicAccess: { _ in requests += 1 })
    engaged.prewarmMic = false
    engaged.isEnabled = true
    engaged.finishSetupGuide()
    waitUntil("engaged 48 kHz") { engaged.state == .activeHighStereo }
    check((try? mcpCall("comms_settings", ["preset": "balanced", "instantMic": false],
                        jetpack: jetpack, visor: visor, comms: engaged).get()) != nil, "a preset without Instant Mic is allowed")
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    check(requests == 0 && !engaged.prewarmMic, "and never asks for the mic, asked \(requests) times")
    engaged.isEnabled = false
}
