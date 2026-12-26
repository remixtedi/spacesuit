import Foundation
import Observation

// "Connect an AI app" under the MCP switch: hands out the commands that add spacesuit-mcp to
// Claude Code and Codex, and runs them only when the user clicks Add or Remove. Spacesuit itself
// uses no network here, but `claude mcp get` does (it checks the server's health), so it is skipped
// when Claude Code's config file already shows our entry. The CLIs are run with an argument array,
// never through a shell.

/// An AI app with an `mcp add/remove/get` command line.
enum MCPClient: String, CaseIterable {
    case claudeCode = "claude", codex = "codex"

    static let serverName = "spacesuit"

    /// The CLI's file name.
    var executable: String { rawValue }

    func addArguments(helper: String) -> [String] {
        switch self {
        // User scope: without it Claude Code saves the server for the current folder only.
        case .claudeCode: ["mcp", "add", "--scope", "user", Self.serverName, "--", helper]
        // Codex only has a global config (~/.codex/config.toml).
        case .codex: ["mcp", "add", Self.serverName, "--", helper]
        }
    }

    var removeArguments: [String] {
        switch self {
        case .claudeCode: ["mcp", "remove", "--scope", "user", Self.serverName]
        case .codex: ["mcp", "remove", Self.serverName]
        }
    }

    var getArguments: [String] {
        switch self {
        case .claudeCode: ["mcp", "get", Self.serverName]
        case .codex: ["mcp", "get", Self.serverName, "--json"]
        }
    }

    /// What `get` printed and exited with, as a status. The helper path tells this copy of
    /// Spacesuit from another one (say /Applications against a build folder).
    func status(exitCode: Int32, output: String, helper: String) -> MCPClientStatus {
        guard exitCode == 0 else {
            // Both CLIs say "No MCP server named …" and exit non-zero when it isn't there.
            return output.contains("No MCP server named") ? .notAdded : .failed(Self.trimmed(output))
        }
        let command: String?
        switch self {
        case .claudeCode:
            // "  Command: /path/to/spacesuit-mcp"
            command = output.split(separator: "\n").lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("Command: ") }
                .map { String($0.dropFirst("Command: ".count)) }
        case .codex:
            // {"transport": {"type": "stdio", "command": "/path/to/spacesuit-mcp", …}, …}
            let json = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any]
            command = (json?["transport"] as? [String: Any])?["command"] as? String
        }
        guard let command else { return .added }
        return command == helper ? .added : .addedOtherPath(command)
    }

    static func trimmed(_ output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 400 ? String(text.prefix(400)) + "…" : text
    }
}

enum MCPClientStatus: Equatable {
    case notFound, notAdded, added
    /// Added, but pointing at another helper (another copy of Spacesuit).
    case addedOtherPath(String)
    /// The CLI's error output.
    case failed(String)

    var isAdded: Bool {
        switch self {
        case .added, .addedOtherPath: true
        default: false
        }
    }
}

/// Our entry in Claude Code's ~/.claude.json, only if it has exactly the fields `claude mcp add`
/// writes: Claude Code ignores an entry with a field it can't read. The file can hold secrets, so
/// no other server or setting is decoded.
private struct ClaudeConfig: Decodable {
    struct Servers: Decodable { var spacesuit: Entry }  // named as MCPClient.serverName
    struct Entry: Decodable {
        let type, command: String, args: [String], env: [String: Never]
        enum CodingKeys: CodingKey { case type, command, args, env }
        struct Skipped: Decodable {}

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            type = try fields.decode(String.self, forKey: .type)
            command = try fields.decode(String.self, forKey: .command)
            args = try fields.decode([String].self, forKey: .args)
            env = try fields.decode([String: Never].self, forKey: .env)
            guard try [String: Skipped](from: decoder).count == 4 else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "unknown field"))
            }
        }
    }
    var mcpServers: Servers
}

enum MCPClients {
    /// The helper inside this copy of Spacesuit, next to the app's own executable.
    static var helperPath: String {
        (Bundle.main.executableURL?.deletingLastPathComponent() ?? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS"))
            .appendingPathComponent("spacesuit-mcp").path
    }

    static let claudeDesktopConfig = userHome
        .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")

    /// A command line to paste into a terminal, each argument quoted for sh/zsh when needed.
    static func commandLine(_ executable: String, _ arguments: [String]) -> String {
        ([executable] + arguments).map(shellQuote).joined(separator: " ")
    }

    static func shellQuote(_ word: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(safe.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// The `mcpServers` entry Claude Desktop (and most other MCP apps) read.
    static func desktopJSON(helper: String) -> String {
        let object = ["mcpServers": [MCPClient.serverName: ["command": helper]]]
        let data = try? JSONSerialization.data(withJSONObject: object,
                                               options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Where the CLIs usually live. An app opened from Finder doesn't get the shell's PATH.
    static var searchFolders: [URL] {
        [".local/bin", ".claude/local", ".npm-global/bin", ".bun/bin", ".volta/bin", ".yarn/bin"]
            .map { userHome.appendingPathComponent($0) }
            + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
    }

    /// Finds a CLI in `folders`, then asks the login shell (nil skips that; the tests do).
    /// Blocking: call it off the main thread.
    static func find(_ name: String, in folders: [URL] = searchFolders,
                     loginShell: String? = isTestBuild ? nil : ProcessInfo.processInfo.environment["SHELL"]) -> URL? {
        let manager = FileManager.default
        if let found = folders.map({ $0.appendingPathComponent(name) }).first(where: { manager.isExecutableFile(atPath: $0.path) }) {
            return found
        }
        guard let shell = loginShell, !shell.isEmpty else { return nil }
        // `name` is one of MCPClient's fixed file names, never user text.
        let result = run(URL(fileURLWithPath: shell), ["-lc", "command -v \(name)"], timeout: 5)
        return result.output.split(separator: "\n").reversed().map(String.init)
            .first { $0.hasPrefix("/") && manager.isExecutableFile(atPath: $0) }
            .map(URL.init(fileURLWithPath:))
    }

    struct Result: Equatable {
        var exitCode: Int32
        var output: String
    }

    /// Runs `executable` with `arguments` from the home folder and returns its exit code and
    /// stdout and stderr together. Blocking: call it off the main thread.
    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval = 30) -> Result {
        // The tests only ever run fake CLIs from a temp folder, never the real claude or codex.
        if isTestBuild, !executable.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            fatalError("test tried to run \(executable.path)")
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = userHome
        var environment = ProcessInfo.processInfo.environment
        // npm-installed CLIs are `#!/usr/bin/env node` scripts; node usually sits beside them.
        let path = [executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                    environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]
        environment["PATH"] = path.joined(separator: ":")
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let lock = NSLock()
        var data = Data()
        let ended = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
        // Read as it comes, so a chatty CLI can't stall on a full pipe.
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil; drained.signal() } else { lock.withLock { data.append(chunk) } }
        }
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return Result(exitCode: -1, output: "Couldn't start \(executable.path): \(error.localizedDescription)")
        }
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = ended.wait(timeout: .now() + 2)
            pipe.fileHandleForReading.readabilityHandler = nil
            return Result(exitCode: -1, output: "\(executable.lastPathComponent) didn't finish within \(Int(timeout)) s.")
        }
        // A child the CLI started may hold the pipe open; don't wait on it for long.
        _ = drained.wait(timeout: .now() + 1)
        pipe.fileHandleForReading.readabilityHandler = nil
        return Result(exitCode: process.terminationStatus, output: lock.withLock { String(decoding: data, as: UTF8.self) })
    }

    /// Where an administrator's rules for Claude Code can be.
    static let claudeManagedPlaces: [URL] = {
        let library = isTestBuild ? userHome.appendingPathComponent("Managed") : URL(fileURLWithPath: "/Library")
        return ["Application Support/ClaudeCode"].map(library.appendingPathComponent)
            + ["", "\(NSUserName())/"].flatMap { user in
                ["claudecode", "claudefordesktop"].map {
                    library.appendingPathComponent("Managed Preferences/\(user)com.anthropic.\($0).plist")
                }
            }
    }()

    /// Words in Claude Code's settings that can hide our server: an allowlist, a rule on its name or
    /// command, or an organization's lock. The last could spell any of them.
    private static let claudeBlockWords = [
        "allowedMcpServers", "\"\(MCPClient.serverName)\"", "serverCommand", "managedMcpServers",
        "disableLocalMcpServers", "strictPluginOnlyCustomization", "\\u",
    ]

    /// Whether Claude Code's config file proves that `claude mcp get` would show this copy's entry.
    /// False means "ask the CLI", never "not added". Never writes the file.
    static func claudeFileShowsAdded(helper: String) -> Bool {
        let files = FileManager.default, claude = userHome.appendingPathComponent(".claude")
        // These can move the config, outrank it or add rules: a .mcp.json or a git repository here or
        // in a folder above, the old config file name, an administrator.
        let folders = sequence(first: userHome) { $0.path == "/" ? nil : $0.deletingLastPathComponent() }
        let others = folders.flatMap { [$0.appendingPathComponent(".mcp.json"), $0.appendingPathComponent(".git")] }
            + [claude.appendingPathComponent(".config.json")] + claudeManagedPlaces
        guard !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("CLAUDE") }),
              !others.contains(where: { files.fileExists(atPath: $0.path) }) else { return false }
        for name in ["settings.json", "settings.local.json", "remote-settings.json"] {
            let file = claude.appendingPathComponent(name)
            guard files.fileExists(atPath: file.path) else { continue }
            guard let text = try? Data(contentsOf: file),
                  !claudeBlockWords.contains(where: { text.range(of: Data($0.utf8)) != nil }) else { return false }
        }
        // The name twice could be a second entry that wins, such as one for the home folder only.
        let name = Data("\"\(MCPClient.serverName)\"".utf8)
        guard let data = try? Data(contentsOf: userHome.appendingPathComponent(".claude.json")),
              let found = data.range(of: name), data.range(of: name, in: found.upperBound..<data.endIndex) == nil,
              let entry = try? JSONDecoder().decode(ClaudeConfig.self, from: data).mcpServers.spacesuit else { return false }
        return entry.type == "stdio" && entry.command == helper
    }

    enum Action { case check, add, remove }

    /// Finds `client`'s CLI, runs `action` with it, then reads the status back. Blocking.
    static func perform(_ action: Action, _ client: MCPClient, helper: String,
                        find: (String) -> URL? = { find($0) }) -> MCPClientStatus {
        guard let cli = find(client.executable) else { return .notFound }
        let arguments: [String]? = switch action {
        case .check: nil
        case .add: client.addArguments(helper: helper)
        case .remove: client.removeArguments
        }
        if let arguments {
            let result = run(cli, arguments)
            guard result.exitCode == 0 else { return .failed(MCPClient.trimmed(result.output)) }
        }
        if action == .check, client == .claudeCode, claudeFileShowsAdded(helper: helper) { return .added }
        let got = run(cli, client.getArguments)
        return client.status(exitCode: got.exitCode, output: got.output, helper: helper)
    }
}

/// The statuses the settings rows show. Every CLI call and config read runs off the main thread.
@MainActor
@Observable
final class MCPConnections {
    let helper: String
    private(set) var status: [MCPClient: MCPClientStatus] = [:]
    private(set) var busy: Set<MCPClient> = []
    @ObservationIgnored private let find: @Sendable (String) -> URL?

    init(helper: String = MCPClients.helperPath, find: @escaping @Sendable (String) -> URL? = { MCPClients.find($0) }) {
        self.helper = helper
        self.find = find
    }

    #if SNAPSHOT
    init(previewHelper: String, status: [MCPClient: MCPClientStatus]) {
        helper = previewHelper
        find = { _ in nil }
        self.status = status
    }
    #endif

    func refresh() { for client in MCPClient.allCases { perform(.check, client) } }

    func perform(_ action: MCPClients.Action, _ client: MCPClient) {
        guard !busy.contains(client) else { return }
        busy.insert(client)
        let helper = helper, find = find
        Task {
            let result = await Task.detached { MCPClients.perform(action, client, helper: helper, find: find) }.value
            status[client] = result
            busy.remove(client)
        }
    }
}
