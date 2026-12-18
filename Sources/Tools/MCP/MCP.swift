import Foundation
import Observation

// "Allow AI agents (MCP)": AI apps such as Claude Code start the spacesuit-mcp helper, which
// passes each tool call to this socket. The app does the work, so the permissions stay
// Spacesuit's and the helper needs none. Off by default; no socket exists while it is off.

/// A tool call, checked: argument names against the tool's schema, values against what the
/// settings pages allow. Pure, so the tests cover the mapping without the app.
enum MCPCommand: Equatable {
    enum Target: Equatable { case index(Int), left, right }

    case listDesktops, switchDesktop(Target), jetpackSettings(MCPJetpackSettings)
    case commsStatus, engageHighStereo, releaseHighStereo, commsSettings(MCPCommsSettings)
    case visorStatus, nextWallpaper, restoreWallpaper, visorSettings(MCPVisorSettings)
    case approvePictures([String]), trashPictures([String]), addPictures([String])

    /// In JetpackSpeed's order, so a speed's rawValue is its index.
    static let speeds = JetpackSpeed.allCases.map { $0.label.lowercased() }
    /// The Comms page's "Pause when idle" choices.
    static let idleChoices = ["never"] + IdleTimeoutOption.allCases.filter { $0 != .never }.map(\.label) + ["15 min after mic"]

    /// One request line from the helper.
    init(_ line: Data) throws {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let name = object["tool"] as? String
        else { throw MCPWire.Failure("Spacesuit couldn't read the request.") }
        guard let tool = MCPTool(rawValue: name) else { throw MCPWire.Failure("Unknown tool: \(name)") }
        guard object["arguments"] == nil || object["arguments"] is NSNull || object["arguments"] is [String: Any] else {
            throw MCPWire.Failure("\(name): arguments must be an object.")
        }
        let arguments = object["arguments"] as? [String: Any] ?? [:]
        // 5.0 counts as the integer 5, as in JSON Schema and the helper (the MCP SDK reads it as 5);
        // 4.5 gets a clear message instead of JSONDecoder's.
        for (key, type) in tool.argumentTypes where type == "integer" {
            if let number = arguments[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
               number.doubleValue.rounded() != number.doubleValue {
                throw MCPWire.Failure("\(name): \(key) must be a whole number.")
            }
        }
        let unknown = Set(arguments.keys).subtracting(tool.argumentNames)
        guard unknown.isEmpty else {
            let takes = tool.argumentNames.isEmpty ? "no arguments" : tool.argumentNames.sorted().joined(separator: ", ")
            throw MCPWire.Failure("\(name) has no argument \(unknown.sorted().joined(separator: ", ")). It takes \(takes).")
        }
        func decode<T: Decodable>(_: T.Type) throws -> T {
            do {
                return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: arguments))
            } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context) {
                let key = context.codingPath.map(\.stringValue).joined(separator: ".")
                throw MCPWire.Failure("\(name): \(key) has the wrong type; see the tool's input schema.")
            } catch {
                throw MCPWire.Failure("Spacesuit couldn't read the arguments for \(name).")
            }
        }
        func oneOf(_ value: String?, _ allowed: [String], _ key: String) throws {
            if let value, !allowed.contains(value) {
                throw MCPWire.Failure("\(key) must be one of: \(allowed.joined(separator: ", ")).")
            }
        }
        switch tool {
        case .listDesktops: self = .listDesktops
        case .switchDesktop:
            let request = try decode(MCPSwitchArguments.self)
            switch (request.index, request.direction) {
            case let (index?, nil) where index >= 1: self = .switchDesktop(.index(index))
            case (nil, "left"?): self = .switchDesktop(.left)
            case (nil, "right"?): self = .switchDesktop(.right)
            default: throw MCPWire.Failure("Give either index (1 for the first desktop) or direction (\"left\" or \"right\").")
            }
        case .jetpackSettings:
            let settings = try decode(MCPJetpackSettings.self)
            try oneOf(settings.speed, Self.speeds, "speed")
            self = .jetpackSettings(settings)
        case .commsStatus: self = .commsStatus
        case .engageHighStereo: self = .engageHighStereo
        case .releaseHighStereo: self = .releaseHighStereo
        case .commsSettings:
            let settings = try decode(MCPCommsSettings.self)
            try oneOf(settings.preset, CommsPreset.allCases.map(\.rawValue), "preset")
            try oneOf(settings.pauseWhenIdle, Self.idleChoices, "pauseWhenIdle")
            self = .commsSettings(settings)
        case .visorStatus: self = .visorStatus
        case .nextWallpaper: self = .nextWallpaper
        case .restoreWallpaper: self = .restoreWallpaper
        case .visorSettings:
            let settings = try decode(MCPVisorSettings.self)
            if let minutes = settings.intervalMinutes, !Visor.intervalRange.contains(TimeInterval(minutes) * 60) {
                throw MCPWire.Failure("intervalMinutes must be a whole number from 1 to 10080 (one week).")
            }
            if let folder = settings.folder, !folder.hasPrefix("/") && !folder.hasPrefix("~") {
                throw MCPWire.Failure("folder must be an absolute path.")
            }
            self = .visorSettings(settings)
        case .approvePictures:
            // Names only: approving everything at once would let an agent wave through what it never looked at.
            guard let names = try decode(MCPPictureArguments.self).names, !names.isEmpty else {
                throw MCPWire.Failure("Give names: the pictures to approve, from visor_status' waiting list.")
            }
            self = .approvePictures(names)
        case .trashPictures:
            guard let names = try decode(MCPPictureArguments.self).names, !names.isEmpty else {
                throw MCPWire.Failure("Give names: the pictures to move to the Trash, from visor_status' waiting list.")
            }
            self = .trashPictures(names)
        case .addPictures:
            guard let paths = try decode(MCPPictureArguments.self).paths, !paths.isEmpty else {
                throw MCPWire.Failure("Give paths: absolute paths of the pictures to add.")
            }
            self = .addPictures(paths)
        }
    }
}

@MainActor
@Observable
final class MCP {
    static let enabledKey = "mcp.enabled"

    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey); apply() }
    }
    /// Why the socket couldn't open, shown under the switch.
    private(set) var error: String?

    @ObservationIgnored private var server: MCPSocketServer?
    @ObservationIgnored private var started = false
    @ObservationIgnored private let socket: URL
    @ObservationIgnored private let run: @MainActor (MCPCommand) async throws -> any Encodable

    /// `run` does the work; tests pass a fake and a short `socket` path (sun_path holds 104 bytes).
    init(socket: URL = MCPWire.socket(home: userHome), run: @escaping @MainActor (MCPCommand) async throws -> any Encodable) {
        self.socket = socket
        self.run = run
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func start() { started = true; apply() }

    /// Removes the socket, so a quit Spacesuit leaves nothing to connect to.
    func stop() { started = false; apply() }

    private func apply() {
        let on = started && enabled
        if !on { error = nil }
        guard on != (server != nil) else { return }
        server?.stop()
        server = nil
        guard on else { return }
        do {
            server = try MCPSocketServer(socket: socket) { [weak self] line in
                await self?.reply(to: line) ?? Data()
            }
        } catch {
            self.error = (error as? MCPWire.Failure)?.message ?? error.localizedDescription
        }
    }

    func reply(to line: Data) async -> Data {
        let message: String
        do {
            let result = try await run(try MCPCommand(line))
            return try JSONEncoder().encode(Reply(result: result))
        } catch let failure as MCPWire.Failure {
            message = failure.message
        } catch {
            message = "Spacesuit couldn't read the request."
        }
        return (try? JSONEncoder().encode(["error": message])) ?? Data()
    }

    private struct Reply: Encodable {
        let result: any Encodable
        enum CodingKeys: CodingKey { case result }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(result, forKey: .result)
        }
    }
}

/// Listens on a Unix socket in a folder only this user can open, and answers each connection's
/// one request line with `handle`'s reply. Peers running as another user are refused.
final class MCPSocketServer {
    let socket: URL
    private let fd: Int32
    private let source: DispatchSourceRead
    /// Connections being served. Capped, so clients that connect and never finish a line can't use
    /// up the threads that answer everyone else; the ones over the cap are told Spacesuit is busy.
    private let open = Counter()
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func take(max: Int) -> Bool {
            lock.withLock {
                guard count < max else { return false }
                count += 1
                return true
            }
        }
        func release() { lock.withLock { count -= 1 } }
    }

    /// `deadline`: seconds a client has to send its whole request line.
    init(socket: URL, maxClients: Int = 16, deadline: TimeInterval = 5, handle: @escaping @MainActor (Data) async -> Data) throws {
        self.socket = socket
        let dir = socket.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Also when the folder was already there.
        guard chmod(dir.path, 0o700) == 0 else { throw MCPWire.Failure("Couldn't make \(dir.path) private.") }
        var addr = try MCPWire.address(socket)
        unlink(socket.path) // left by a crash
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MCPWire.Failure("Couldn't open a socket (errno \(errno)).") }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(socket.path, 0o600) == 0, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            unlink(socket.path)
            throw MCPWire.Failure("Couldn't listen on \(socket.path) (errno \(code)).")
        }
        // Non-blocking, so a caller that hangs up before accept() can't stall the queue.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        self.fd = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "MCP"))
        let open = open
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            guard open.take(max: maxClients) else {
                DispatchQueue.global().async {
                    _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                    MCPWire.setTimeout(client, 1)
                    _ = MCPWire.writeAll(client, Self.busyReply)
                    close(client)
                }
                return
            }
            DispatchQueue.global().async { Self.serve(client, deadline: deadline, handle) { open.release() } }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func stop() {
        source.cancel()
        unlink(socket.path)
    }

    private static let busyReply = ((try? JSONEncoder().encode(["error": MCPWire.busy])) ?? Data()) + Data("\n".utf8)

    private static func serve(_ client: Int32, deadline: TimeInterval, _ handle: @escaping @MainActor (Data) async -> Data,
                              done: @escaping @Sendable () -> Void) {
        var uid = uid_t(), gid = gid_t()
        // BSD sockets inherit O_NONBLOCK from the listener; the reads below must wait.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        // Short reads plus one deadline for the whole line: a client trickling a byte a second can't hold on.
        MCPWire.setTimeout(client, 1)
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid(),
              let line = MCPWire.readLine(client, deadline: Date().addingTimeInterval(deadline)) else {
            close(client)
            done()
            return
        }
        // The slot is held while the app works, so a flood of real requests is capped too.
        Task { @MainActor in
            let reply = await handle(line)
            DispatchQueue.global().async {
                MCPWire.setTimeout(client, 5)
                _ = MCPWire.writeAll(client, reply + Data("\n".utf8))
                close(client)
                done()
            }
        }
    }
}
