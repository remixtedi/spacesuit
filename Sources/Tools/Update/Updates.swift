import Foundation
import Observation

/// Looks for a newer release on GitHub once a day, and installs it when the user asks.
/// Installing runs the install.sh inside this copy of Spacesuit, which refuses a download that isn't signed
/// with the release certificate. Only release builds carry that script (see scripts/build.sh): updating a
/// build of your own would change its signature, and macOS would drop its permissions.
@MainActor
@Observable
final class Updates {
    static let latest = URL(string: "https://api.github.com/repos/remixtedi/spacesuit/releases/latest")!
    static let enabledKey = "update.check"

    /// On until the user turns it off in General › App.
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// The newer version that can be installed, such as "0.2.0".
    var available: String?
    private(set) var installing = false
    private(set) var error: String?

    @ObservationIgnored private let script: URL?
    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var timer: Timer?

    init(script: URL? = Bundle.main.url(forResource: "install", withExtension: "sh")) {
        self.script = script
    }

    /// False in a build of your own.
    var supported: Bool { script != nil }

    /// Checks now, then every hour whether a day has passed: a menu bar app stays open for days.
    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    func checkIfDue() {
        guard supported, Self.enabled, Date().timeIntervalSince(lastCheck) >= 86_400 else { return }
        if isTestBuild { fatalError("tests must never ask GitHub for a release") }
        Task {
            // A failed check isn't counted, so it is tried again within the hour.
            guard let (data, response) = try? await URLSession(configuration: Wallhaven.configuration).data(from: Self.latest),
                  (response as? HTTPURLResponse)?.statusCode == 200, Self.enabled else { return }
            lastCheck = Date()
            available = Self.newer(in: data, than: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        }
    }

    /// The user turned checking off: forget what was found, and check at once when it is turned on again.
    func forget() {
        available = nil
        lastCheck = .distantPast
    }

    /// The version in GitHub's description of a release, if it is newer than `current`.
    nonisolated static func newer(in release: Data, than current: String) -> String? {
        struct Release: Decodable { let tag_name: String }
        guard let tag = try? JSONDecoder().decode(Release.self, from: release).tag_name,
              tag.wholeMatch(of: #/v\d+\.\d+\.\d+/#) != nil else { return nil }
        let version = String(tag.dropFirst())
        return version.compare(current, options: .numeric) == .orderedDescending ? version : nil
    }

    /// The script downloads and checks the update first, then quits this process and opens the new version.
    /// Coming back here means it stopped before that, and its last line says why.
    func install() {
        guard let script, !installing else { return }
        installing = true
        error = nil
        // A file, not a pipe: the script outlives this process, and writing to a closed pipe would kill it.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("spacesuit-update.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = (try? FileHandle(forWritingTo: log)) ?? .nullDevice
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path]
        task.environment = ProcessInfo.processInfo.environment
            .merging(["INSTALL_DIR": Bundle.main.bundleURL.deletingLastPathComponent().path]) { $1 }
        task.standardOutput = output
        task.standardError = output
        task.terminationHandler = { [weak self] _ in
            let reason = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").last.map(String.init)
            Task { @MainActor in self?.stopped(reason) }
        }
        do { try task.run() } catch { stopped(error.localizedDescription) }
    }

    private func stopped(_ reason: String?) {
        installing = false
        error = reason ?? "The update stopped."
    }
}
