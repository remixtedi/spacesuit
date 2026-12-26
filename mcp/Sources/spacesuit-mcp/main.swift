import Foundation
import MCP

// An MCP server over stdio that relays each tool call to the running Spacesuit app through its
// owner-only socket (see Sources/Tools/MCP). It has no permissions of its own and opens no
// network connection: Spacesuit does the work, or the call returns an error the model can read.

let socket = ProcessInfo.processInfo.environment[MCPWire.socketVariable].map { URL(fileURLWithPath: $0) }
    ?? MCPWire.socket(home: FileManager.default.homeDirectoryForCurrentUser)

/// The app's answer: {"result": {...}} or {"error": "..."}.
struct Reply: Decodable {
    let result: Value?
    let error: String?
}

/// {"tool": ..., "arguments": {...}}: the app checks the arguments against the tool's schema.
struct Request: Encodable {
    let tool: String
    let arguments: [String: Value]
}

func call(_ request: Request) async -> CallTool.Result {
    // The socket calls block; keep them off Swift's shared threads.
    let reply: Result<Data, Error> = await withCheckedContinuation { done in
        DispatchQueue.global().async {
            done.resume(returning: Result { try MCPWire.send(JSONEncoder().encode(request), to: socket) })
        }
    }
    do {
        let decoded = try JSONDecoder().decode(Reply.self, from: reply.get())
        if let error = decoded.error { return .error(error) }
        guard let result = decoded.result else { return .error("Spacesuit sent an empty reply.") }
        let text = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        return .structured(result, content: [.text(text)])
    } catch let failure as MCPWire.Failure {
        return .error(failure.message)
    } catch {
        return .error("Spacesuit sent a reply this helper can't read. Update Spacesuit and its helper together.")
    }
}

/// Spacesuit's own version: the helper sits in Spacesuit.app/Contents/MacOS, so Bundle.main is the app.
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

let server = Server(
    info: Implementation(name: "spacesuit", version: version, title: "Spacesuit"),
    instructions: "Controls the Spacesuit menu bar app on this Mac: desktops (Jetpack), AirPods audio (Comms) "
        + "and wallpaper (Visor). Spacesuit must be running with \"Allow AI agents (MCP)\" on.")

for tool in MCPTool.allCases {
    let schema = try JSONDecoder().decode(Value.self, from: Data(tool.inputSchema.utf8))
    await server.addTool(Tool(
        name: tool.rawValue, description: tool.summary, inputSchema: schema,
        annotations: tool.readOnly ? [.readOnly, .closedWorld]
            : tool == .trashPictures ? [.destructive, .closedWorld] : [.nonDestructive, .closedWorld])
    ) { arguments, _ in
        await call(Request(tool: tool.rawValue, arguments: arguments))
    }
}

try await server.start(transport: StdioTransport())
do {
    // Returns when the client closes standard input.
    try await server.waitUntilFinished()
} catch {
    FileHandle.standardError.write(Data("spacesuit-mcp: \(error)\n".utf8))
    exit(1)
}
