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
    case jetpackSettings = "jetpack_settings"
    case commsStatus = "comms_status"
    case engageHighStereo = "engage_high_stereo"
    case releaseHighStereo = "release_high_stereo"
    case commsSettings = "comms_settings"
    case visorStatus = "visor_status"
    case nextWallpaper = "next_wallpaper"
    case restoreWallpaper = "restore_wallpaper"
    case visorSettings = "visor_settings"
    case approvePictures = "approve_pictures"
    case trashPictures = "trash_pictures"
    case addPictures = "add_pictures"

    var summary: String {
        switch self {
        case .listDesktops:
            return "Lists the desktops (Spaces) on each display and which one is showing. Read-only."
        case .switchDesktop:
            return "Switches to another desktop on the display under the pointer. Give either index (its 1-based "
                + "position in list_desktops) or direction (left or right). Needs Jetpack on and Spacesuit's input permission."
        case .jetpackSettings:
            return "Reads Jetpack's settings, or changes the ones you give, as on its settings page. "
                + "Returns all of them. Call it with no arguments to read them."
        case .commsStatus:
            return "Says what Comms is doing with the AirPods, such as \"48 kHz High Stereo\" or \"Off\". Read-only."
        case .engageHighStereo:
            return "Turns Comms on: switches the AirPods to 48 kHz High Stereo and keeps the mic ready. "
                + "Returns where it landed after up to 5 seconds. With no supported AirPods connected, "
                + "Comms stays on and engages when they connect."
        case .releaseHighStereo:
            return "Turns Comms off: the AirPods go back to normal audio and the mic is released."
        case .commsSettings:
            return "Reads Comms' settings, or changes the ones you give, as on its settings page. A preset is applied "
                + "first, then the other settings you give. Returns all of them, and the connected headsets."
        case .visorStatus:
            return "Says whether Visor rotates the wallpaper, which picture is showing and which new pictures "
                + "wait for approval. Read-only."
        case .nextWallpaper:
            return "Shows the next picture from Visor's wallpapers folder on every Space and display."
        case .restoreWallpaper:
            return "Puts back the wallpapers from before Visor's first change and turns Visor's rotation off. "
                + "Rotation stays off until it is turned on again; next_wallpaper shows one picture but doesn't restart it."
        case .visorSettings:
            return "Reads Visor's settings, or changes the ones you give, as on its settings page. Returns all of them. "
                + "Changing the folder or turning onlyApprovedPictures on approves nothing; use approve_pictures. "
                + "The folder can't be in Desktop, Documents, Downloads, iCloud Drive, ~/Library or an external volume. "
                + "wallhaven can only be turned off here: turning it on needs the user to accept wallhaven.cc's terms in Spacesuit."
        case .approvePictures:
            return "Approves the named pictures waiting in the wallpapers folder (names from visor_status), so Visor may show them."
        case .trashPictures:
            return "Moves pictures that add_pictures added and that wait for approval (names from visor_status) to the Trash. "
                + "Other pictures only the user can trash."
        case .addPictures:
            return "Copies picture files (JPEG, PNG or HEIC up to 200 MB, by absolute path) into the wallpapers folder. "
                + "With onlyApprovedPictures on they then wait for approve_pictures. The reply lists files it skipped."
        }
    }

    var readOnly: Bool { [.listDesktops, .commsStatus, .visorStatus].contains(self) }

    /// JSON Schema of the arguments, as JSON text (the helper decodes it into the SDK's type).
    /// The app refuses argument names that aren't in it.
    var inputSchema: String {
        switch self {
        case .switchDesktop:
            return #"""
            {"type": "object", "properties": {
                "index": {"type": "integer", "minimum": 1, "description": "1-based position in list_desktops' desktops list"},
                "direction": {"type": "string", "enum": ["left", "right"], "description": "One desktop left or right"}}}
            """#
        case .jetpackSettings:
            return #"""
            {"type": "object", "properties": {
                "on": {"type": "boolean", "description": "Jetpack on or off"},
                "keyboard": {"type": "boolean", "description": "Switch with Ctrl+Left / Ctrl+Right"},
                "swipe": {"type": "boolean", "description": "Switch with a three-finger swipe"},
                "speed": {"type": "string", "enum": ["fast", "faster", "fastest", "instant"], "description": "Transition speed"},
                "followApps": {"type": "boolean", "description": "Jump to an app's desktop on Cmd+Tab or a Dock click"},
                "stayOnEmptyDesktops": {"type": "boolean", "description": "Stay on empty desktops"},
                "turnOffAnimatedShortcuts": {"type": "boolean", "description": "Turn off macOS's own animated Ctrl+arrow shortcuts"}}}
            """#
        case .commsSettings:
            return #"""
            {"type": "object", "properties": {
                "preset": {"type": "string", "enum": ["balanced", "alwaysReady", "batterySaver"], "description": "Applied before the other settings"},
                "instantMic": {"type": "boolean", "description": "Keep the mic ready so dictation starts at once"},
                "pauseWhenIdle": {"type": "string", "enum": ["never", "5 min", "10 min", "30 min", "15 min after mic"], "description": "Back to normal audio after this"},
                "keepActiveWhilePlaying": {"type": "boolean", "description": "Wait for audio to stop before pausing"},
                "pauseOnSleep": {"type": "boolean"},
                "pauseOnScreenLock": {"type": "boolean"},
                "notifyIfAirPodsDrop": {"type": "boolean", "description": "Notify if AirPods drop during a call"},
                "turnOnWhenAirPodsConnect": {"type": "boolean"},
                "headset": {"type": "string", "description": "Name of a connected headset (see headsets) for Comms to use"}}}
            """#
        case .visorSettings:
            return #"""
            {"type": "object", "properties": {
                "on": {"type": "boolean", "description": "Rotate the wallpaper on a timer"},
                "folder": {"type": "string", "description": "Absolute path of an existing wallpapers folder"},
                "intervalMinutes": {"type": "integer", "minimum": 1, "maximum": 10080, "description": "Minutes between pictures"},
                "shuffle": {"type": "boolean", "description": "Random order instead of by name"},
                "onlyApprovedPictures": {"type": "boolean", "description": "Files that appear in the folder some other way wait for approval"},
                "wallhaven": {"type": "boolean", "description": "Wallhaven downloads; can only be turned off here"}}}
            """#
        case .approvePictures:
            return #"""
            {"type": "object", "required": ["names"], "properties": {
                "names": {"type": "array", "items": {"type": "string"}, "minItems": 1, "description": "File names from visor_status' waiting list"}}}
            """#
        case .trashPictures:
            return #"""
            {"type": "object", "required": ["names"], "properties": {
                "names": {"type": "array", "items": {"type": "string"}, "minItems": 1, "description": "File names from visor_status' waiting list"}}}
            """#
        case .addPictures:
            return #"""
            {"type": "object", "required": ["paths"], "properties": {
                "paths": {"type": "array", "items": {"type": "string"}, "minItems": 1, "description": "Absolute paths of picture files"}}}
            """#
        default:
            return #"{"type": "object", "properties": {}}"#
        }
    }

    /// Each argument its schema declares, and its JSON type ("boolean", "integer", ...).
    var argumentTypes: [String: String] {
        let schema = (try? JSONSerialization.jsonObject(with: Data(inputSchema.utf8))) as? [String: Any]
        return ((schema?["properties"] as? [String: [String: Any]]) ?? [:]).mapValues { $0["type"] as? String ?? "" }
    }

    var argumentNames: Set<String> { Set(argumentTypes.keys) }
}

// One tool call, from the helper to the app: {"tool": "visor_settings", "arguments": {...}}, the
// arguments as the AI app sent them. The app checks them (MCPCommand), so the helper needn't.

struct MCPSwitchArguments: Codable, Equatable, Sendable {
    var index: Int?
    var direction: String?
}

/// jetpack_settings' arguments (only those to change) and reply (all of them).
struct MCPJetpackSettings: Codable, Equatable, Sendable {
    var on: Bool?
    var keyboard: Bool?
    var swipe: Bool?
    var speed: String?
    var followApps: Bool?
    var stayOnEmptyDesktops: Bool?
    var turnOffAnimatedShortcuts: Bool?
}

/// comms_settings' arguments and reply. `headsets` is in the reply only; `preset` reads "custom"
/// when the settings match no preset.
struct MCPCommsSettings: Codable, Equatable, Sendable {
    var preset: String?
    var instantMic: Bool?
    var pauseWhenIdle: String?
    var keepActiveWhilePlaying: Bool?
    var pauseOnSleep: Bool?
    var pauseOnScreenLock: Bool?
    var notifyIfAirPodsDrop: Bool?
    var turnOnWhenAirPodsConnect: Bool?
    var headset: String?
    var headsets: [String]?
}

/// visor_settings' arguments and reply.
struct MCPVisorSettings: Codable, Equatable, Sendable {
    var on: Bool?
    var folder: String?
    var intervalMinutes: Int?
    var shuffle: Bool?
    var onlyApprovedPictures: Bool?
    var wallhaven: Bool?
}

/// approve_pictures', trash_pictures' and add_pictures' arguments.
struct MCPPictureArguments: Codable, Equatable, Sendable {
    var names: [String]?
    var paths: [String]?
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
    /// File names of the pictures that wait for approval.
    var waiting: [String]
    /// Visor's last error, if the last change failed.
    var error: String?
    /// add_pictures only: the paths it didn't copy.
    var skipped: [String]?
}

enum MCPWire {
    /// Read by the helper only, for tests: points it at another socket.
    static let socketVariable = "SPACESUIT_MCP_SOCKET"

    /// In a folder only the user can open. The app creates it while MCP is on.
    static func socket(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Spacesuit/MCP/spacesuit.sock")
    }

    static let busy = "Spacesuit is busy with other requests. Try again in a few seconds."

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
        let fd = try connect(to: socket, timeout: timeout)
        defer { close(fd) }
        return try exchange(request, fd)
    }

    /// A connection to the app's socket. Throws `notRunning` when no app listens.
    static func connect(to socket: URL, timeout: TimeInterval) throws -> Int32 {
        var addr = try address(socket)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure("Couldn't open a socket (errno \(errno)).") }
        setTimeout(fd, timeout)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        // No socket file (MCP off, or the app never ran) or nobody listening (the app quit).
        guard connected == 0 else { close(fd); throw Failure(notRunning) }
        return fd
    }

    /// Sends one request line on `fd` and returns the reply line.
    static func exchange(_ request: Data, _ fd: Int32) throws -> Data {
        // A busy app answers and hangs up without reading, so the write can fail with that answer waiting.
        let sent = writeAll(fd, request + Data("\n".utf8))
        guard let reply = readLine(fd) else {
            throw Failure(sent ? "Spacesuit didn't answer in time." : "Couldn't send the request to Spacesuit.")
        }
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

    /// Reads up to the first newline (or the end), at most `maxMessage` bytes; nil on timeout, overflow
    /// or once `deadline` passes (checked between reads, so a sender trickling bytes can't hold it open).
    static func readLine(_ fd: Int32, deadline: Date = .distantFuture) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= maxMessage, Date() < deadline {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 { return nil }
            if n == 0 { return data.isEmpty ? nil : data }
            data.append(contentsOf: buffer[0..<n])
            if let end = data.firstIndex(of: UInt8(ascii: "\n")) { return Data(data[..<end]) }
        }
        return nil
    }
}
