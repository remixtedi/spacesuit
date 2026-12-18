// swift-tools-version:6.2
// spacesuit-mcp: the stdio MCP server that AI apps start. It passes each tool call to the running
// Spacesuit app. A package of its own because it uses the MCP Swift SDK; the app has no dependencies.
// scripts/build.sh builds it and copies it into Spacesuit.app/Contents/MacOS.
import PackageDescription

let package = Package(
    name: "spacesuit-mcp",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "spacesuit-mcp", targets: ["spacesuit-mcp"])],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "1.0.0")],
    targets: [
        // MCPWire.swift is a symlink to Sources/Tools/MCP/MCPWire.swift, shared with the app.
        .executableTarget(name: "spacesuit-mcp", dependencies: [.product(name: "MCP", package: "swift-sdk")]),
    ]
)
