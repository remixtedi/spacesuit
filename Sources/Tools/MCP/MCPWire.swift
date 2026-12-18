import Foundation

// What the app and the spacesuit-mcp helper (mcp/) share: the tool list and the messages they
// send over the local socket. The helper links this same file (mcp/Sources/spacesuit-mcp is a
// symlink to it), so it must stay Foundation-only and compile in Swift 5 and 6 mode.
//
// One connection per call: the helper writes one JSON request line, the app answers with one
// JSON line, {"result": {...}} or {"error": "..."}, and closes.

enum MCPTool: String, CaseIterable, Sendable {
    case listDesktops = "list_desktops"
    case switchDesktop = "switch_desktop"
    case commsStatus = "comms_status"
    case engageHighStereo = "engage_high_stereo"
    case releaseHighStereo = "release_high_stereo"
    case visorStatus = "visor_status"
    case nextWallpaper = "next_wallpaper"
    case restoreWallpaper = "restore_wallpaper"
    case setWallpaperInterval = "set_wallpaper_interval"
    case setWallpaperShuffle = "set_wallpaper_shuffle"

    var summary: String {
        switch self {
        case .listDesktops:
            return "Lists the desktops (Spaces) on each display and which one is showing. Read-only."
        case .switchDesktop:
            return "Switches to another desktop on the display under the pointer. Give either index (its 1-based "
                + "position in list_desktops) or direction (left or right). Needs Jetpack on and Spacesuit's input permission."
        case .commsStatus:
            return "Says what Comms is doing with the AirPods, such as \"48 kHz High Stereo\" or \"Off\". Read-only."
        case .engageHighStereo:
            return "Turns Comms on: switches the AirPods to 48 kHz High Stereo and keeps the mic ready. "
                + "Returns where it landed after up to 5 seconds. With no supported AirPods connected, "
                + "Comms stays on and engages when they connect."
        case .releaseHighStereo:
            return "Turns Comms off: the AirPods go back to normal audio and the mic is released."
        case .visorStatus:
            return "Says whether Visor rotates the wallpaper, which picture is showing and how many new pictures "
                + "wait for the user's approval. Read-only."
        case .nextWallpaper:
            return "Shows the next picture from Visor's wallpapers folder on every Space and display."
        case .restoreWallpaper:
            return "Puts back the wallpapers from before Visor's first change and turns Visor's rotation off. "
                + "Rotation stays off until the user turns it on in Spacesuit; next_wallpaper shows one "
                + "picture but doesn't restart it."
        case .setWallpaperInterval:
            return "Sets how often Visor changes the wallpaper, in minutes (1 to 10080, one week). "
                + "The countdown starts again from now. The Visor page shows the new value at once."
        case .setWallpaperShuffle:
            return "Turns Visor's shuffle on (pictures in random order) or off (in order by name)."
        }
    }

    var readOnly: Bool { [.listDesktops, .commsStatus, .visorStatus].contains(self) }

    /// JSON Schema of the arguments, as JSON text (the helper decodes it into the SDK's type).
    var inputSchema: String {
        switch self {
        case .switchDesktop:
            return #"""
            {"type": "object", "properties": {
                "index": {"type": "integer", "minimum": 1, "description": "1-based position in list_desktops' desktops list"},
                "direction": {"type": "string", "enum": ["left", "right"], "description": "One desktop left or right"}}}
            """#
        case .setWallpaperInterval:
            return #"""
            {"type": "object", "required": ["minutes"], "properties": {
                "minutes": {"type": "integer", "minimum": 1, "maximum": 10080, "description": "Minutes between pictures"}}}
            """#
        case .setWallpaperShuffle:
            return #"""
            {"type": "object", "required": ["shuffle"], "properties": {
                "shuffle": {"type": "boolean", "description": "true for random order, false for order by name"}}}
            """#
        default:
            return #"{"type": "object", "properties": {}}"#
        }
    }
}

/// One tool call, from the helper to the app. Arguments are flat, each named as in its tool's schema.
struct MCPRequest: Codable, Equatable, Sendable {
    var tool: String
    var index: Int?
    var direction: String?
    var minutes: Int?
    var shuffle: Bool?
}

// The results the app sends back, one shape per tool.
struct MCPDesktops: Codable, Equatable, Sendable {
    struct Display: Codable, Equatable, Sendable {
        var name: String
        /// 1-based position of the desktop showing on this display.
        var current: Int
        /// "Desktop 1", "Desktop 2", "Full Screen", in Mission Control's order.
        var desktops: [String]
    }
    /// The display switch_desktop acts on (the one under the pointer).
    var display: String
    var current: Int
    var count: Int
    var desktops: [String]
    var displays: [Display]
    /// "on", "off", "needs permission" or "needs restart": whether switch_desktop can work now.
    var jetpack: String
}

struct MCPSwitched: Codable, Equatable, Sendable {
    var from: Int
    var to: Int
    var count: Int
}

struct MCPComms: Codable, Equatable, Sendable {
    var on: Bool
    var status: String
}

struct MCPVisor: Codable, Equatable, Sendable {
    /// Rotating on a timer.
    var on: Bool
    /// File name of the picture showing, if Visor can tell.
    var current: String?
    /// Pictures that wait for the user to approve them in Spacesuit.
    var pendingApproval: Int
    /// Visor's last error, if the last change failed.
    var error: String?
    /// Minutes between pictures.
    var intervalMinutes: Int
    /// Random order instead of by name.
    var shuffle: Bool
}

enum MCPWire {
    /// Read by the helper only, for tests: points it at another socket.
    static let socketVariable = "SPACESUIT_MCP_SOCKET"

    /// In a folder only the user can open. The app creates it while MCP is on.
    static func socket(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Spacesuit/MCP/spacesuit.sock")
    }

    static let notRunning = "Spacesuit isn't running, or \"Allow AI agents (MCP)\" is off. "
        + "Open Spacesuit and turn it on in Settings › General."

    /// Requests and replies are small; anything longer is not ours.
    static let maxMessage = 64 * 1024

    struct Failure: Error, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// Fills a sockaddr_un, or fails if the path doesn't fit (sun_path holds 104 bytes).
    static func address(_ socket: URL) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socket.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw Failure("The socket path is too long for macOS (\(socket.path)).")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        return addr
    }

    /// Sends one request line and returns the app's reply line. Throws `notRunning` when no app listens.
    static func send(_ request: Data, to socket: URL, timeout: TimeInterval = 15) throws -> Data {
        var addr = try address(socket)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure("Couldn't open a socket (errno \(errno)).") }
        defer { close(fd) }
        setTimeout(fd, timeout)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // No socket file (MCP off, or the app never ran) or nobody listening (the app quit).
        guard connected == 0 else { throw Failure(notRunning) }
        guard writeAll(fd, request + Data("\n".utf8)) else { throw Failure("Couldn't send the request to Spacesuit.") }
        guard let reply = readLine(fd) else { throw Failure("Spacesuit didn't answer in time.") }
        return reply
    }

    static func setTimeout(_ fd: Int32, _ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        // A peer that hangs up mid-write must not kill the process with SIGPIPE.
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    /// Reads up to the first newline (or the end), at most `maxMessage` bytes; nil on timeout or overflow.
    static func readLine(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= maxMessage {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 { return nil }
            if n == 0 { return data.isEmpty ? nil : data }
            data.append(contentsOf: buffer[0..<n])
            if let end = data.firstIndex(of: UInt8(ascii: "\n")) { return Data(data[..<end]) }
        }
        return nil
    }
}
