import Foundation

// The MCP socket and its messages. The socket lives in a short temp path (sun_path holds 104 bytes),
// never under the real home folder, and the tool calls reach a fake, never Jetpack, Comms or Visor.

func test_mcp_request_encodes_flat_and_round_trips() {
    let request = MCPRequest(tool: "switch_desktop", index: 2, direction: nil)
    let data = try! JSONEncoder().encode(request)
    let object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    check(Set(object.keys) == ["tool", "index"], "nil arguments are left out: \(object.keys.sorted())")
    check(try! JSONDecoder().decode(MCPRequest.self, from: data) == request, "decodes to the same request")
    let bare = try! JSONDecoder().decode(MCPRequest.self, from: Data(#"{"tool":"comms_status"}"#.utf8))
    check(bare == MCPRequest(tool: "comms_status"), "arguments are optional")
}

func test_mcp_tools_map_to_commands() {
    func command(_ tool: String, index: Int? = nil, direction: String? = nil, minutes: Int? = nil, shuffle: Bool? = nil) -> MCPCommand? {
        try? MCPCommand(MCPRequest(tool: tool, index: index, direction: direction, minutes: minutes, shuffle: shuffle))
    }
    check(command("list_desktops") == .listDesktops, "list_desktops")
    check(command("switch_desktop", index: 3) == .switchDesktop(.index(3)), "switch by index")
    check(command("switch_desktop", direction: "left") == .switchDesktop(.left), "switch left")
    check(command("switch_desktop", direction: "right") == .switchDesktop(.right), "switch right")
    check(command("comms_status") == .commsStatus, "comms_status")
    check(command("engage_high_stereo") == .engageHighStereo, "engage_high_stereo")
    check(Comms.engageResult(.noSupportedDevice) == "On, waiting for supported AirPods to connect", "engage with no AirPods says it waits")
    check(Comms.engageResult(.activeHighStereo) == CommsState.activeHighStereo.badgeText, "engage reports the state once engaged")
    check(command("release_high_stereo") == .releaseHighStereo, "release_high_stereo")
    check(command("visor_status") == .visorStatus, "visor_status")
    check(command("next_wallpaper") == .nextWallpaper, "next_wallpaper")
    check(command("restore_wallpaper") == .restoreWallpaper, "restore_wallpaper")
    check(command("set_wallpaper_interval", minutes: 4) == .setWallpaperInterval(minutes: 4), "set_wallpaper_interval")
    check(command("set_wallpaper_interval", minutes: 10080) == .setWallpaperInterval(minutes: 10080), "up to a week")
    check(command("set_wallpaper_interval") == nil, "interval needs minutes")
    check(command("set_wallpaper_interval", minutes: 0) == nil, "at least a minute")
    check(command("set_wallpaper_interval", minutes: 10081) == nil, "at most a week")
    check(command("set_wallpaper_shuffle", shuffle: true) == .setWallpaperShuffle(true), "shuffle on")
    check(command("set_wallpaper_shuffle", shuffle: false) == .setWallpaperShuffle(false), "shuffle off")
    check(command("set_wallpaper_shuffle") == nil, "shuffle needs a value")
    let needArguments: Set<MCPTool> = [.switchDesktop, .setWallpaperInterval, .setWallpaperShuffle]
    check(MCPTool.allCases.allSatisfy { needArguments.contains($0) || command($0.rawValue) != nil }, "every tool maps to a command")

    check(command("switch_desktop") == nil, "switch needs index or direction")
    check(command("switch_desktop", index: 0) == nil, "index starts at 1")
    check(command("switch_desktop", index: 2, direction: "left") == nil, "not both")
    check(command("switch_desktop", direction: "up") == nil, "only left or right")
    check(command("approve_pictures") == nil, "unknown tools are refused")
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
    let refused = send(#"{"tool":"approve_pictures"}"#)
    check(json(refused) == ["error": "Unknown tool: approve_pictures"], "an unknown tool gets an error, got \(refused)")
    check(seen == [.commsStatus], "an unknown tool runs nothing")

    mcp.enabled = false
    check(!FileManager.default.fileExists(atPath: socket.path), "turning it off removes the socket")
    check(send(#"{"tool":"comms_status"}"#) == .failure(MCPWire.Failure(MCPWire.notRunning)), "and calls say Spacesuit isn't listening")
    mcp.enabled = true
    mcp.stop()
    check(!FileManager.default.fileExists(atPath: socket.path), "quitting removes the socket")
    UserDefaults.standard.removeObject(forKey: MCP.enabledKey)
}
