import Foundation

// The MCP socket and its messages. The socket lives in a short temp path (sun_path holds 104 bytes),
// never under the real home folder, and the tool calls reach a fake, never Jetpack, Comms or Visor.

/// A request line as the helper sends it.
func mcpLine(_ tool: String, _ arguments: [String: Any]? = nil) -> Data {
    var object: [String: Any] = ["tool": tool]
    if let arguments { object["arguments"] = arguments }
    return try! JSONSerialization.data(withJSONObject: object)
}

func test_mcp_requests_check_argument_names_and_types() {
    func failure(_ line: Data) -> String? {
        do { _ = try MCPCommand(line); return nil } catch { return (error as? MCPWire.Failure)?.message ?? "\(error)" }
    }
    check((try? MCPCommand(Data(#"{"tool":"comms_status"}"#.utf8))) == .commsStatus, "arguments are optional")
    check(failure(Data("not json".utf8)) == "Spacesuit couldn't read the request.", "garbage is refused")
    check(failure(mcpLine("approve_everything")) == "Unknown tool: approve_everything", "unknown tools are refused")
    // A misspelt setting must fail loudly, not be dropped and reported as done.
    check(failure(mcpLine("visor_settings", ["shufle": true]))
          == "visor_settings has no argument shufle. It takes folder, intervalMinutes, on, onlyApprovedPictures, shuffle, wallhaven.",
          "unknown argument names are refused, got \(failure(mcpLine("visor_settings", ["shufle": true])) ?? "nil")")
    check(failure(mcpLine("comms_status", ["on": true])) == "comms_status has no argument on. It takes no arguments.",
          "tools without arguments refuse any")
    check(failure(mcpLine("visor_settings", ["shuffle": "yes"]))
          == "visor_settings: shuffle has the wrong type; see the tool's input schema.", "wrong types are refused")
    check(failure(mcpLine("jetpack_settings", ["on": 1])) != nil, "a number is not a boolean")
    // Raw text: JSONSerialization would write a Swift 5.0 as 5.
    // 5.0 is the integer 5 to JSON Schema, and the helper's MCP SDK already reads it as 5.
    check((try? MCPCommand(Data(#"{"tool":"visor_settings","arguments":{"intervalMinutes":5.0}}"#.utf8)))
          == .visorSettings(MCPVisorSettings(intervalMinutes: 5)), "5.0 is the whole number 5")
    check(failure(Data(#"{"tool":"visor_settings","arguments":{"intervalMinutes":4.5}}"#.utf8))
          == "visor_settings: intervalMinutes must be a whole number.", "4.5 is not a whole number")
    check(failure(Data(#"{"tool":"switch_desktop","arguments":{"index":1.5}}"#.utf8)) != nil, "nor is 1.5")
    check((try? MCPCommand(Data(#"{"tool":"visor_settings","arguments":{"intervalMinutes":5}}"#.utf8)))
          == .visorSettings(MCPVisorSettings(intervalMinutes: 5)), "5 is")
    for bad in [[1] as Any, "x"] {
        check(failure(try! JSONSerialization.data(withJSONObject: ["tool": "visor_settings", "arguments": bad]))
              == "visor_settings: arguments must be an object.", "arguments must be an object, not \(bad)")
    }
    check(failure(Data(#"{"tool":"visor_status","arguments":null}"#.utf8)) == nil, "null arguments are no arguments")
    // Every key a schema lists is a field the app decodes, or the app would accept it and do nothing.
    func fields(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }
    check(MCPTool.switchDesktop.argumentNames == fields(MCPSwitchArguments()), "switch_desktop schema matches")
    check(MCPTool.jetpackSettings.argumentNames == fields(MCPJetpackSettings()), "jetpack_settings schema matches")
    check(MCPTool.commsSettings.argumentNames == fields(MCPCommsSettings()).subtracting(["headsets"]), "comms_settings schema matches")
    check(MCPTool.visorSettings.argumentNames == fields(MCPVisorSettings()), "visor_settings schema matches")
    for tool in [MCPTool.approvePictures, .trashPictures, .addPictures] {
        check(tool.argumentNames.isSubset(of: fields(MCPPictureArguments())), "\(tool.rawValue) schema matches")
    }
}

func test_mcp_tools_map_to_commands() {
    func command(_ tool: String, _ arguments: [String: Any]? = nil) -> MCPCommand? { try? MCPCommand(mcpLine(tool, arguments)) }
    check(command("list_desktops") == .listDesktops, "list_desktops")
    check(command("switch_desktop", ["index": 3]) == .switchDesktop(.index(3)), "switch by index")
    check(command("switch_desktop", ["direction": "left"]) == .switchDesktop(.left), "switch left")
    check(command("switch_desktop", ["direction": "right"]) == .switchDesktop(.right), "switch right")
    check(command("comms_status") == .commsStatus, "comms_status")
    check(command("engage_high_stereo") == .engageHighStereo, "engage_high_stereo")
    check(Comms.engageResult(.noSupportedDevice) == "On, waiting for supported AirPods to connect", "engage with no AirPods says it waits")
    check(Comms.engageResult(.activeHighStereo) == CommsState.activeHighStereo.badgeText, "engage reports the state once engaged")
    check(command("release_high_stereo") == .releaseHighStereo, "release_high_stereo")
    check(command("visor_status") == .visorStatus, "visor_status")
    check(command("next_wallpaper") == .nextWallpaper, "next_wallpaper")
    check(command("restore_wallpaper") == .restoreWallpaper, "restore_wallpaper")

    check(command("switch_desktop") == nil, "switch needs index or direction")
    check(command("switch_desktop", ["index": 0]) == nil, "index starts at 1")
    check(command("switch_desktop", ["index": 2, "direction": "left"]) == nil, "not both")
    check(command("switch_desktop", ["direction": "up"]) == nil, "only left or right")

    // Settings tools: no arguments reads them; values are checked like the settings pages do.
    check(command("jetpack_settings") == .jetpackSettings(MCPJetpackSettings()), "jetpack_settings reads")
    check(command("jetpack_settings", ["speed": "faster", "swipe": false])
          == .jetpackSettings(MCPJetpackSettings(swipe: false, speed: "faster")), "jetpack_settings changes")
    check(command("jetpack_settings", ["speed": "warp"]) == nil, "only Jetpack's speeds")
    check(command("comms_settings", ["preset": "batterySaver", "pauseWhenIdle": "15 min after mic"])
          == .commsSettings(MCPCommsSettings(preset: "batterySaver", pauseWhenIdle: "15 min after mic")), "comms_settings")
    check(command("comms_settings", ["preset": "custom"]) == nil, "custom is read-only")
    check(command("comms_settings", ["pauseWhenIdle": "7 min"]) == nil, "only the page's idle choices")
    check(command("comms_settings", ["headsets": ["x"]]) == nil, "the headset list is read-only")
    check(command("visor_settings", ["intervalMinutes": 4, "shuffle": true])
          == .visorSettings(MCPVisorSettings(intervalMinutes: 4, shuffle: true)), "visor_settings")
    check(command("visor_settings", ["intervalMinutes": 10080]) != nil, "up to a week")
    check(command("visor_settings", ["intervalMinutes": 0]) == nil, "at least a minute")
    check(command("visor_settings", ["intervalMinutes": 10081]) == nil, "at most a week")
    check(command("visor_settings", ["folder": "Pictures"]) == nil, "the folder is an absolute path")

    check(command("approve_pictures") == nil && command("approve_pictures", ["names": []]) == nil,
          "no approve-all: an agent names each picture")
    check(command("approve_pictures", ["names": ["a.jpg"]]) == .approvePictures(["a.jpg"]), "approve some")
    check(command("trash_pictures", ["names": ["a.jpg"]]) == .trashPictures(["a.jpg"]), "trash")
    check(command("trash_pictures") == nil && command("trash_pictures", ["names": []]) == nil, "trash needs names")
    check(command("trash_pictures", ["paths": ["/a.jpg"]]) == nil, "trash takes names, not paths")
    check(command("add_pictures", ["paths": ["/a.jpg"]]) == .addPictures(["/a.jpg"]), "add")
    check(command("add_pictures") == nil, "add needs paths")

    // The schemas' allowed values are the ones the app accepts, and the pages' own.
    func allowed(_ tool: MCPTool, _ key: String) -> [String]? {
        let schema = (try? JSONSerialization.jsonObject(with: Data(tool.inputSchema.utf8))) as? [String: Any]
        return ((schema?["properties"] as? [String: Any])?[key] as? [String: Any])?["enum"] as? [String]
    }
    check(allowed(.jetpackSettings, "speed") == MCPCommand.speeds, "speed schema matches, got \(String(describing: allowed(.jetpackSettings, "speed")))")
    check(MCPCommand.speeds.count == JetpackSpeed.allCases.count, "one name per speed")
    check(allowed(.commsSettings, "pauseWhenIdle") == MCPCommand.idleChoices, "idle schema matches, got \(MCPCommand.idleChoices)")
    check(allowed(.commsSettings, "preset") == CommsPreset.allCases.map(\.rawValue), "preset schema matches")

    let needArguments: Set<MCPTool> = [.switchDesktop, .approvePictures, .trashPictures, .addPictures]
    check(MCPTool.allCases.allSatisfy { needArguments.contains($0) || command($0.rawValue) != nil }, "every tool maps to a command")
}

func test_mcp_catalog_is_valid() {
    check(Set(MCPTool.allCases.filter(\.readOnly).map(\.rawValue)) == ["list_desktops", "comms_status", "visor_status"],
          "only the status tools are read-only")
    for tool in MCPTool.allCases {
        let schema = try? JSONSerialization.jsonObject(with: Data(tool.inputSchema.utf8)) as? [String: Any]
        check(schema?["type"] as? String == "object", "\(tool.rawValue) has an object input schema")
        // Claude's API refuses tool schemas with these at the top level.
        check(schema.map { Set($0.keys).isDisjoint(with: ["oneOf", "anyOf", "allOf"]) } ?? false, "\(tool.rawValue): no top-level oneOf")
        check(!tool.summary.isEmpty, "\(tool.rawValue) has a description")
    }
}

@MainActor
func test_mcp_socket_exists_only_while_on_and_is_private() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ss-mcp-\(getpid())")
    let socket = dir.appendingPathComponent("MCP/s.sock")
    defer { try? FileManager.default.removeItem(at: dir) }
    var seen: [MCPCommand] = []
    let mcp = MCP(socket: socket) { command in
        seen.append(command)
        return MCPComms(on: true, status: "48 kHz High Stereo")
    }
    // Sends on another thread: the reply comes from the main actor, which this test runs on.
    func send(_ json: String) -> Result<String, MCPWire.Failure> {
        var reply: Result<String, MCPWire.Failure>?
        DispatchQueue.global().async {
            let result = Result { String(decoding: try MCPWire.send(Data(json.utf8), to: socket, timeout: 5), as: UTF8.self) }
            DispatchQueue.main.async { reply = result.mapError { $0 as? MCPWire.Failure ?? MCPWire.Failure("\($0)") } }
        }
        let deadline = Date().addingTimeInterval(10)
        while reply == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return reply ?? .failure(MCPWire.Failure("timed out"))
    }

    UserDefaults.standard.removeObject(forKey: MCP.enabledKey)
    let off = MCP(socket: socket) { _ in MCPComms(on: false, status: "") }
    off.start()
    check(!off.enabled, "off by default")
    check(!FileManager.default.fileExists(atPath: socket.path), "no socket while off")
    off.stop()

    mcp.start()
    check(send(#"{"tool":"comms_status"}"#) == .failure(MCPWire.Failure(MCPWire.notRunning)), "a call while off says so")
    mcp.enabled = true
    check(mcp.error == nil, "socket opened: \(mcp.error ?? "")")
    let mode = { (path: String) in ((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int) ?? -1 }
    check(mode(socket.path) == 0o600, "socket is owner-only, got \(String(mode(socket.path), radix: 8))")
    check(mode(socket.deletingLastPathComponent().path) == 0o700, "its folder is owner-only")

    // Compared as JSON objects: key order is the encoder's business.
    func json(_ reply: Result<String, MCPWire.Failure>) -> NSDictionary? {
        (try? reply.get()).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
    }
    check(json(send(#"{"tool":"comms_status"}"#)) == ["result": ["on": true, "status": "48 kHz High Stereo"]], "a call gets the result")
    check(seen == [.commsStatus], "the call ran the mapped command, got \(seen)")
    let refused = send(#"{"tool":"format_disk"}"#)
    check(json(refused) == ["error": "Unknown tool: format_disk"], "an unknown tool gets an error, got \(refused)")
    check(seen == [.commsStatus], "an unknown tool runs nothing")

    mcp.enabled = false
    check(!FileManager.default.fileExists(atPath: socket.path), "turning it off removes the socket")
    check(send(#"{"tool":"comms_status"}"#) == .failure(MCPWire.Failure(MCPWire.notRunning)), "and calls say Spacesuit isn't listening")
    mcp.enabled = true
    mcp.stop()
    check(!FileManager.default.fileExists(atPath: socket.path), "quitting removes the socket")
    UserDefaults.standard.removeObject(forKey: MCP.enabledKey)
}

/// Live test: 200 connections that never sent a line held every serving thread, so a real call
/// took 15 s. Now at most `maxClients` are served, the rest hear "busy" at once, and a client
/// gets `deadline` seconds for its whole line, however slowly it trickles bytes.
func test_mcp_socket_answers_busy_and_drops_slow_clients() {
    let dir = URL(fileURLWithPath: "/tmp/ss-flood-\(getpid())")
    let socket = dir.appendingPathComponent("s.sock")
    defer { try? FileManager.default.removeItem(at: dir) }
    let server = try! MCPSocketServer(socket: socket, maxClients: 3, deadline: 0.5) { _ in Data(#"{"result":{}}"#.utf8) }
    defer { server.stop() }
    func connect() -> Int32 {
        var addr = try! MCPWire.address(socket)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        MCPWire.setTimeout(fd, 3)
        return fd
    }
    // The handler runs on the main actor, so calls go out from another thread while this one pumps.
    func send() -> (String, TimeInterval) {
        var reply: (String, TimeInterval)?
        DispatchQueue.global().async {
            let start = Date()
            let text = (try? MCPWire.send(Data(#"{"tool":"visor_status"}"#.utf8), to: socket, timeout: 3))
                .map { String(decoding: $0, as: UTF8.self) } ?? "no reply"
            DispatchQueue.main.async { reply = (text, Date().timeIntervalSince(start)) }
        }
        while reply == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return reply!
    }

    let idle = (0..<10).map { _ in connect() } // connect, send nothing
    Thread.sleep(forTimeInterval: 0.1)
    let (busy, fast) = send()
    check(busy.contains(MCPWire.busy), "over the cap, a call hears busy, got \(busy)")
    check(fast < 1, "at once, took \(fast) s")
    // Live test: a caller that writes after the busy app hung up got a send error, not "busy".
    let late = try! MCPWire.connect(to: socket, timeout: 3)
    Thread.sleep(forTimeInterval: 0.3)
    let lateReply = (try? MCPWire.exchange(Data(#"{"tool":"visor_status"}"#.utf8), late)).map { String(decoding: $0, as: UTF8.self) }
    close(late)
    check(lateReply?.contains(MCPWire.busy) == true, "a call written after the hang-up still hears busy, got \(String(describing: lateReply))")
    idle.forEach { close($0) }

    // A client trickling one byte every 0.2 s is cut off at the deadline, not kept for good.
    let slow = connect()
    let start = Date()
    var cut = false
    for byte in #"{"tool":"visor_status""#.utf8 {
        var b = byte
        if write(slow, &b, 1) <= 0 { cut = true; break }
        Thread.sleep(forTimeInterval: 0.2)
        if Date().timeIntervalSince(start) > 3 { break }
    }
    var buffer = [UInt8](repeating: 0, count: 64)
    cut = cut || read(slow, &buffer, buffer.count) <= 0
    close(slow)
    check(cut && Date().timeIntervalSince(start) < 3, "the trickler was dropped near the deadline")

    let (answer, _) = send()
    check(answer == #"{"result":{}}"#, "after the flood, calls are answered again, got \(answer)")
}
