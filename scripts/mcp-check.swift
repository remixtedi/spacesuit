import Foundation

// Talks MCP to the spacesuit-mcp helper over stdio, like an AI app would. Built by scripts/build.sh
// together with Sources/Tools/MCP/MCPWire.swift, so it knows the tool list.
//
//   mcp-check <helper>                  scripts/build.sh --test: point SPACESUIT_MCP_SOCKET at a
//                                       missing socket; checks the tool list and that every call
//                                       says Spacesuit isn't running
//   mcp-check <helper> <tool>...        calls the named read-only tools against the running app
//                                       and prints what they return

@main
struct MCPCheck {
    static var failures = 0

    static func check(_ ok: Bool, _ message: String) {
        if !ok { failures += 1; print("FAIL mcp-check: \(message)") }
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else { print("usage: mcp-check <helper> [read-only tool...]"); exit(2) }
        let helper = Helper(path: args[1])
        let tools = Array(args.dropFirst(2))
        // This script only ever calls tools that change nothing, so it is safe on a Mac in use.
        let writing = tools.filter { MCPTool(rawValue: $0)?.readOnly != true }
        guard writing.isEmpty else { print("mcp-check calls only read-only tools, not: \(writing)"); exit(2) }

        let initialize = try helper.request("initialize", [
            "protocolVersion": "2025-11-25", "capabilities": [:] as [String: Any],
            "clientInfo": ["name": "mcp-check", "version": "1"],
        ])
        check((initialize["serverInfo"] as? [String: Any])?["name"] as? String == "spacesuit", "initialize: \(initialize)")
        try helper.notify("notifications/initialized")

        let listed = try helper.request("tools/list", [:])["tools"] as? [[String: Any]] ?? []
        let names = listed.compactMap { $0["name"] as? String }
        check(names.sorted() == MCPTool.allCases.map(\.rawValue).sorted(), "tools/list returned \(names)")
        for tool in listed {
            let readOnly = (tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true
            let name = tool["name"] as? String ?? ""
            check(readOnly == (MCPTool(rawValue: name)?.readOnly ?? false), "\(name): readOnlyHint is \(readOnly)")
        }

        if tools.isEmpty {
            for tool in MCPTool.allCases {
                let result = try helper.request("tools/call", ["name": tool.rawValue, "arguments": [:] as [String: Any]])
                let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
                check(result["isError"] as? Bool == true && text == MCPWire.notRunning,
                      "\(tool.rawValue) without the app returned \(result)")
            }
        } else {
            for tool in tools {
                let result = try helper.request("tools/call", ["name": tool, "arguments": [:] as [String: Any]])
                let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "\(result)"
                print("\(tool)\(result["isError"] as? Bool == true ? " (error)" : ""): \(text)")
            }
        }
        helper.close()
        guard failures == 0 else { exit(1) }
        print("mcp helper lists \(names.count) tools over stdio" + (tools.isEmpty ? ", and says when Spacesuit isn't running" : ""))
    }
}

/// The helper as a child process, one JSON-RPC message per line each way.
final class Helper {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private var nextID = 1

    init(path: String) {
        process.executableURL = URL(fileURLWithPath: path)
        process.standardInput = input
        process.standardOutput = output
        do { try process.run() } catch { print("FAIL mcp-check: can't start \(path): \(error)"); exit(1) }
    }

    func notify(_ method: String) throws {
        try send(["jsonrpc": "2.0", "method": method])
    }

    func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        while true {
            let message = try readMessage()
            guard message["id"] as? Int == id else { continue } // a notification or log line
            if let error = message["error"] { throw NSError(domain: "mcp-check", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(method): \(error)"]) }
            return message["result"] as? [String: Any] ?? [:]
        }
    }

    func close() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
    }

    private func send(_ message: [String: Any]) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }

    private func readMessage() throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                if let message = try JSONSerialization.jsonObject(with: line) as? [String: Any] { return message }
                continue
            }
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { break } // the helper exited
            buffer.append(chunk)
        }
        print("FAIL mcp-check: no answer from the helper")
        exit(1)
    }
}
