import Foundation

// "Connect an AI app". The CLIs here are fake shell scripts in a temp folder that record their
// arguments; MCPClients.run refuses anything outside the temp folder in the test build, and the
// login shell lookup is off, so no test can reach the real claude, codex or their configs.

/// A helper path with a space and a quote, as an app copied into an odd folder would have.
private let oddHelper = "/Users/x/My Apps/Space's suit.app/Contents/MacOS/spacesuit-mcp"

func test_mcp_clients_build_quoted_commands() {
    check(MCPClient.claudeCode.addArguments(helper: oddHelper)
          == ["mcp", "add", "--scope", "user", "spacesuit", "--", oddHelper], "claude adds for every project")
    check(MCPClient.claudeCode.removeArguments == ["mcp", "remove", "--scope", "user", "spacesuit"], "claude remove")
    check(MCPClient.claudeCode.getArguments == ["mcp", "get", "spacesuit"], "claude get")
    check(MCPClient.codex.addArguments(helper: oddHelper) == ["mcp", "add", "spacesuit", "--", oddHelper], "codex add")
    check(MCPClient.codex.removeArguments == ["mcp", "remove", "spacesuit"], "codex remove")
    check(MCPClient.codex.getArguments == ["mcp", "get", "spacesuit", "--json"], "codex get")

    let plain = "/Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp"
    check(MCPClients.commandLine("claude", MCPClient.claudeCode.addArguments(helper: plain))
          == "claude mcp add --scope user spacesuit -- /Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp",
          "a plain path stays unquoted")
    let odd = MCPClients.commandLine("codex", MCPClient.codex.addArguments(helper: oddHelper))
    check(odd == #"codex mcp add spacesuit -- '/Users/x/My Apps/Space'\''s suit.app/Contents/MacOS/spacesuit-mcp'"#,
          "spaces and quotes are quoted for the shell, got \(odd)")
    // The shell reads the quoted command back as the same arguments.
    let echoed = Process()
    echoed.executableURL = URL(fileURLWithPath: "/bin/sh")
    echoed.arguments = ["-c", "printf '%s\\n' " + MCPClients.shellQuote(oddHelper) + " " + MCPClients.shellQuote(#"a"b$c`d"#)]
    let pipe = Pipe()
    echoed.standardOutput = pipe
    try? echoed.run()
    echoed.waitUntilExit()
    let words = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    check(words == oddHelper + "\n" + #"a"b$c`d"# + "\n", "sh reads the quoted words back unchanged, got \(words)")
    check(MCPClients.shellQuote("") == "''", "an empty word is still a word")

    let json = MCPClients.desktopJSON(helper: #"/odd "dir"/spacesuit-mcp"#)
    let parsed = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? NSDictionary
    check(parsed == ["mcpServers": ["spacesuit": ["command": #"/odd "dir"/spacesuit-mcp"#]]], "desktop JSON, got \(json)")
    check(json.contains("/odd"), "slashes aren't escaped: \(json)")
    check(MCPClients.claudeDesktopConfig.path.hasPrefix(userHome.path), "Claude Desktop's config is under the home folder")
}

func test_mcp_clients_parse_status() {
    let helper = "/Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp"
    // Real output of `claude mcp get spacesuit` (Claude Code 2.1).
    let claudeAdded = """
        spacesuit:
          Scope: User config (available in all your projects)
          Status: ✔ Connected
          Type: stdio
          Command: /Applications/Spacesuit.app/Contents/MacOS/spacesuit-mcp

        To remove this server, run: claude mcp remove spacesuit -s user
        """
    check(MCPClient.claudeCode.status(exitCode: 0, output: claudeAdded, helper: helper) == .added, "claude: added")
    check(MCPClient.claudeCode.status(exitCode: 0, output: claudeAdded, helper: "/elsewhere/spacesuit-mcp")
          == .addedOtherPath(helper), "claude: another copy's helper")
    let claudeMissing = #"No MCP server named "spacesuit". Configured servers: notion, paper"#
    check(MCPClient.claudeCode.status(exitCode: 1, output: claudeMissing, helper: helper) == .notAdded, "claude: not added")
    check(MCPClient.claudeCode.status(exitCode: 1, output: "boom\n", helper: helper) == .failed("boom"), "claude: other errors show")

    // `codex mcp get spacesuit --json`, from codex-rs/cli/src/mcp_cmd.rs.
    let codexAdded = #"{"name": "spacesuit", "enabled": true, "transport": {"type": "stdio", "command": "\#(helper)", "args": []}}"#
    check(MCPClient.codex.status(exitCode: 0, output: codexAdded, helper: helper) == .added, "codex: added")
    check(MCPClient.codex.status(exitCode: 0, output: codexAdded, helper: "/x") == .addedOtherPath(helper), "codex: other copy")
    check(MCPClient.codex.status(exitCode: 1, output: "Error: No MCP server named 'spacesuit' found.", helper: helper)
          == .notAdded, "codex: not added")
    check(MCPClientStatus.addedOtherPath("x").isAdded && !MCPClientStatus.notAdded.isAdded, "isAdded")
    let long = String(repeating: "x", count: 1000)
    check(MCPClient.codex.status(exitCode: 2, output: long, helper: helper) == .failed(String(long.prefix(400)) + "…"),
          "long errors are cut")
}

/// A temp folder with fake `claude` and `codex` that keep their one entry in a file and log
/// every call's arguments as `[arg][arg]…` lines.
private func fakeCLIs() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ss-clients-\(UUID().uuidString)/bin")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let common = #"""
        #!/bin/sh
        dir=$(dirname "$0")
        for a in "$@"; do printf '[%s]' "$a"; last=$a; done >> "$dir/$NAME.log"; echo >> "$dir/$NAME.log"
        state="$dir/$NAME.entry"
        case "$2" in
        add) [ -f "$state" ] && { echo "MCP server spacesuit already exists" >&2; exit 1; }
             printf '%s' "$last" > "$state"; echo "Added";;
        remove) [ -f "$state" ] || { echo "No MCP server found with name: spacesuit" >&2; exit 1; }
             rm "$state";;
        get) [ -f "$state" ] || { echo "No MCP server named spacesuit" >&2; exit 1; }
             GET;;
        esac
        """#
    let claudeGet = #"printf 'spacesuit:\n  Scope: User config\n  Command: %s\n' "$(cat "$state")""#
    let codexGet = #"printf '{"transport": {"type": "stdio", "command": "%s"}}' "$(cat "$state")""#
    for (name, get) in [("claude", claudeGet), ("codex", codexGet)] {
        let url = dir.appendingPathComponent(name)
        try! common.replacingOccurrences(of: "$NAME", with: name).replacingOccurrences(of: "GET", with: get)
            .write(to: url, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    return dir
}

func test_mcp_clients_add_remove_and_status_run_the_cli() {
    let bin = fakeCLIs()
    defer { try? FileManager.default.removeItem(at: bin.deletingLastPathComponent()) }
    let find = { (name: String) in MCPClients.find(name, in: [bin], loginShell: nil) }
    func log(_ name: String) -> [String] {
        ((try? String(contentsOf: bin.appendingPathComponent("\(name).log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    for client in MCPClient.allCases {
        let name = client.executable
        check(MCPClients.perform(.check, client, helper: oddHelper, find: find) == .notAdded, "\(name): not added at first")
        check(MCPClients.perform(.add, client, helper: oddHelper, find: find) == .added, "\(name): added")
        check(MCPClients.perform(.check, client, helper: "/other/spacesuit-mcp", find: find) == .addedOtherPath(oddHelper),
              "\(name): another copy sees this one's entry")
        let again = MCPClients.perform(.add, client, helper: oddHelper, find: find)
        check(again == .failed("MCP server spacesuit already exists"), "\(name): the CLI's error shows, got \(again)")
        check(MCPClients.perform(.remove, client, helper: oddHelper, find: find) == .notAdded, "\(name): removed")
        let expected = ([client.getArguments, client.addArguments(helper: oddHelper), client.getArguments,
                         client.getArguments, client.addArguments(helper: oddHelper), client.removeArguments, client.getArguments])
            .map { $0.map { "[\($0)]" }.joined() }
        check(log(name) == expected, "\(name) got exactly these arguments, got \(log(name))")
    }

    let empty = bin.deletingLastPathComponent().appendingPathComponent("empty")
    check(MCPClients.find("claude", in: [empty, bin], loginShell: nil) == bin.appendingPathComponent("claude"), "found in a later folder")
    check(MCPClients.perform(.add, .claudeCode, helper: oddHelper, find: { MCPClients.find($0, in: [empty], loginShell: nil) })
          == .notFound, "no CLI: nothing runs")

    // The login shell fallback: a fake shell that prints profile noise, then the path.
    let shell = bin.deletingLastPathComponent().appendingPathComponent("fake-shell")
    try! "#!/bin/sh\necho 'welcome'\n[ \"$1\" = -lc ] && [ \"$2\" = 'command -v claude' ] && echo '\(bin.path)/claude'\n"
        .write(to: shell, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
    check(MCPClients.find("claude", in: [empty], loginShell: shell.path) == bin.appendingPathComponent("claude"),
          "the login shell's answer is used")
    check(MCPClients.find("codex", in: [empty], loginShell: shell.path) == nil, "and nothing when it has none")

    // A CLI that hangs is stopped.
    let slow = bin.appendingPathComponent("slow")
    try! "#!/bin/sh\necho started\nexec sleep 30\n".write(to: slow, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
    let start = Date()
    let hung = MCPClients.run(slow, [], timeout: 1)
    check(hung == MCPClients.Result(exitCode: -1, output: "slow didn't finish within 1 s."), "timed out, got \(hung)")
    check(Date().timeIntervalSince(start) < 5, "stopped promptly")
}

func test_mcp_claude_status_is_read_from_its_config_file() {
    let bin = fakeCLIs(), manager = FileManager.default
    let file = userHome.appendingPathComponent(".claude.json"), claudeFolder = userHome.appendingPathComponent(".claude")
    unsetenv("CLAUDE_CONFIG_DIR")
    defer {
        for url in [bin.deletingLastPathComponent(), file, claudeFolder] { try? manager.removeItem(at: url) }
    }
    let log = bin.appendingPathComponent("claude.log")
    /// The status, and whether the fake CLI (which has no entry, so says "not added") was asked.
    func status(_ json: String?, _ action: MCPClients.Action = .check) -> (MCPClientStatus, askedCLI: Bool) {
        try? manager.removeItem(at: log)
        try? manager.removeItem(at: file)
        if let json { try! json.write(to: file, atomically: true, encoding: .utf8) }
        let status = MCPClients.perform(action, .claudeCode, helper: oddHelper) { MCPClients.find($0, in: [bin], loginShell: nil) }
        return (status, manager.fileExists(atPath: log.path))
    }
    func config(user: Any? = nil, local: Any? = nil) -> String {
        var object: [String: Any] = ["numStartups": 3, "mcpServers": ["other": ["command": 5, "env": ["TOKEN": "s3cret"]]]]
        if let user { object["mcpServers"] = [MCPClient.serverName: user, "other": ["type": "http", "url": "https://x.test"]] }
        if let local {
            object["projects"] = [userHome.resolvingSymlinksInPath().path: ["mcpServers": [MCPClient.serverName: local]],
                                  "/elsewhere": ["mcpServers": [MCPClient.serverName: ["command": "/not/here"]]]]
        }
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
    let ours: [String: Any] = ["type": "stdio", "command": oddHelper, "args": [String](), "env": [String: String]()]
    let another = ["command": "/other/spacesuit-mcp"]

    for (name, json, expected) in [
        ("user scope", config(user: ours), MCPClientStatus.added),
        ("another copy, no type", config(user: another), .addedOtherPath("/other/spacesuit-mcp")),
        ("local scope wins", config(user: ours, local: another), .addedOtherPath("/other/spacesuit-mcp")),
        ("local scope only", config(local: ours), .added),
        ("other servers only", config(), .notAdded),
        ("no servers", "{}", .notAdded),
    ] {
        let got = status(json)
        check(got == (expected, false), "\(name): answered from the file, got \(got)")
    }
    for (name, json) in [
        ("missing", nil), ("empty", ""), ("cut short", String(config(user: ours).dropLast(9))), ("not an object", "[]"),
        ("servers of another shape", #"{"mcpServers": [1]}"#),
        ("another type", config(user: ["type": "http", "url": "https://x.test", "command": oddHelper])),
        ("no command", config(user: ["type": "stdio"])), ("a command that isn't text", config(user: ["command": 5])),
    ] as [(String, String?)] {
        let got = status(json)
        check(got == (.notAdded, true), "\(name): the CLI is asked, got \(got)")
    }

    // Anything that can outrank or move the file sends the question to the CLI.
    try! manager.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
    for url in [userHome.appendingPathComponent(".mcp.json"), claudeFolder.appendingPathComponent(".config.json"),
                MCPClients.claudeManagedFolder] {
        try! Data("{}".utf8).write(to: url)
        check(status(config(user: ours)) == (.notAdded, true), "\(url.lastPathComponent): the CLI is asked")
        try! manager.removeItem(at: url)
    }
    setenv("CLAUDE_CONFIG_DIR", "/elsewhere", 1)
    check(status(config(user: ours)) == (.notAdded, true), "CLAUDE_CONFIG_DIR: the CLI is asked")
    unsetenv("CLAUDE_CONFIG_DIR")

    check(status(config(user: ours), .add) == (.added, true), "Add runs the CLI, then reads the file")
    check(MCPClients.perform(.check, .claudeCode, helper: oddHelper, find: { _ in nil }) == .notFound,
          "no CLI: not found, whatever the file says")
}

@MainActor
func test_mcp_connections_check_off_the_main_thread() {
    let bin = fakeCLIs()
    defer { try? FileManager.default.removeItem(at: bin.deletingLastPathComponent()) }
    let model = MCPConnections(helper: oddHelper) { name in
        name == "claude" ? MCPClients.find(name, in: [bin], loginShell: nil) : nil
    }
    func settle() {
        let deadline = Date().addingTimeInterval(10)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } while !model.busy.isEmpty && Date() < deadline
    }
    model.refresh()
    check(model.busy == Set(MCPClient.allCases), "both rows show they're checking")
    settle()
    check(model.status == [.claudeCode: .notAdded, .codex: .notFound], "statuses, got \(model.status)")
    model.perform(.add, .claudeCode)
    settle()
    check(model.status[.claudeCode] == .added, "added")
    model.perform(.remove, .claudeCode)
    settle()
    check(model.status[.claudeCode] == .notAdded, "removed")
}
