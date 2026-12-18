import Foundation
import Observation

// "Allow AI agents (MCP)": AI apps such as Claude Code start the spacesuit-mcp helper, which
// passes each tool call to this socket. The app does the work, so the permissions stay
// Spacesuit's and the helper needs none. Off by default; no socket exists while it is off.

/// A tool call, checked. Pure, so the tests cover the mapping without the app.
enum MCPCommand: Equatable {
    enum Target: Equatable { case index(Int), left, right }

    case listDesktops, switchDesktop(Target)
    case commsStatus, engageHighStereo, releaseHighStereo
    case visorStatus, nextWallpaper, restoreWallpaper
    case setWallpaperInterval(minutes: Int), setWallpaperShuffle(Bool)

    init(_ request: MCPRequest) throws {
        guard let tool = MCPTool(rawValue: request.tool) else { throw MCPWire.Failure("Unknown tool: \(request.tool)") }
        switch tool {
        case .listDesktops: self = .listDesktops
        case .switchDesktop:
            switch (request.index, request.direction) {
            case let (index?, nil) where index >= 1: self = .switchDesktop(.index(index))
            case (nil, "left"?): self = .switchDesktop(.left)
            case (nil, "right"?): self = .switchDesktop(.right)
            default: throw MCPWire.Failure("Give either index (1 for the first desktop) or direction (\"left\" or \"right\").")
            }
        case .commsStatus: self = .commsStatus
        case .engageHighStereo: self = .engageHighStereo
        case .releaseHighStereo: self = .releaseHighStereo
        case .visorStatus: self = .visorStatus
        case .nextWallpaper: self = .nextWallpaper
        case .restoreWallpaper: self = .restoreWallpaper
        case .setWallpaperInterval:
            guard let minutes = request.minutes, Visor.intervalRange.contains(TimeInterval(minutes) * 60) else {
                throw MCPWire.Failure("Give minutes, a whole number from 1 to 10080 (one week).")
            }
            self = .setWallpaperInterval(minutes: minutes)
        case .setWallpaperShuffle:
            guard let shuffle = request.shuffle else { throw MCPWire.Failure("Give shuffle: true or false.") }
            self = .setWallpaperShuffle(shuffle)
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
            let request = try JSONDecoder().decode(MCPRequest.self, from: line)
            let result = try await run(try MCPCommand(request))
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

    init(socket: URL, handle: @escaping @MainActor (Data) async -> Data) throws {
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
        guard bound == 0, chmod(socket.path, 0o600) == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            unlink(socket.path)
            throw MCPWire.Failure("Couldn't listen on \(socket.path) (errno \(code)).")
        }
        // Non-blocking, so a caller that hangs up before accept() can't stall the queue.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        self.fd = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "MCP"))
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            DispatchQueue.global().async { Self.serve(client, handle) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func stop() {
        source.cancel()
        unlink(socket.path)
    }

    private static func serve(_ client: Int32, _ handle: @escaping @MainActor (Data) async -> Data) {
        var uid = uid_t(), gid = gid_t()
        // BSD sockets inherit O_NONBLOCK from the listener; the reads below must wait.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        MCPWire.setTimeout(client, 5)
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid(), let line = MCPWire.readLine(client) else {
            close(client)
            return
        }
        Task { @MainActor in
            let reply = await handle(line)
            DispatchQueue.global().async {
                _ = MCPWire.writeAll(client, reply + Data("\n".utf8))
                close(client)
            }
        }
    }
}
