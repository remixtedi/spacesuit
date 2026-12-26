import AppKit
import Observation
import UserNotifications

/// Looks for a newer release on GitHub once a day, says so in a notification, and installs it when the user asks.
/// Installing runs the install.sh inside this copy of Spacesuit, which refuses a download that isn't signed
/// with the release certificate. Only release builds carry that script (see scripts/build.sh): updating a
/// build of your own would change its signature, and macOS would drop its permissions.
@MainActor
@Observable
final class Updates {
    nonisolated static let latest = URL(string: "https://api.github.com/repos/remixtedi/spacesuit/releases/latest")!
    static let enabledKey = "update.check", notifiedKey = "update.notified"
    nonisolated static let notificationID = "update"

    /// On until the user turns it off in General › App.
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// The newer version that can be installed, such as "0.2.0".
    var available: String?
    private(set) var checking = false
    private(set) var installing = false
    /// How the last check or update the user asked for ended.
    private(set) var message: String?

    @ObservationIgnored private let script: URL?
    @ObservationIgnored private let current: String
    @ObservationIgnored private let fetch: @Sendable () async -> Data?
    @ObservationIgnored private let mayNotify: @Sendable (_ ask: Bool) async -> Bool
    @ObservationIgnored private let notify: (_ version: String) -> Void
    @ObservationIgnored private var announcing = false
    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var timer: Timer?

    init(script: URL? = Bundle.main.url(forResource: "install", withExtension: "sh"),
         current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         fetch: @escaping @Sendable () async -> Data? = Updates.askGitHub,
         mayNotify: @escaping @Sendable (_ ask: Bool) async -> Bool = Updates.notificationsAllowed,
         notify: @escaping (_ version: String) -> Void = Updates.postNotification) {
        self.script = script
        self.current = current
        self.fetch = fetch
        self.mayNotify = mayNotify
        self.notify = notify
    }

    /// False in a build of your own.
    var supported: Bool { script != nil }

    /// Checks now, then every 10 minutes whether a day has passed: a menu bar app stays open for days.
    /// Asks to send notifications no sooner than the first of those: macOS takes quitting with its question
    /// still open for a no and never asks again, and Spacesuit restarts during setup and when it updates.
    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkIfDue()
                self?.announce(ask: true)
            }
        }
    }

    func checkIfDue() {
        guard supported, Self.enabled, Date().timeIntervalSince(lastCheck) >= 86_400 else { return }
        Task {
            // A failed check isn't counted, so it is tried again in 10 minutes.
            guard let release = await fetch(), Self.enabled else { return }
            received(release)
            announce(ask: false)
        }
    }

    /// Notifies about the version found, once: not every day until it is installed.
    func announce(ask: Bool) {
        guard supported, Self.enabled, !announcing else { return }
        announcing = true // the question can stay open for hours
        Task {
            let allowed = await mayNotify(ask)
            announcing = false
            guard allowed, let available, UserDefaults.standard.string(forKey: Self.notifiedKey) != available else { return }
            UserDefaults.standard.set(available, forKey: Self.notifiedKey)
            notify(available)
        }
    }

    /// The user asked, so this also runs with the daily check off, and always ends in an answer.
    func checkNow() {
        guard supported, !checking, !installing else { return }
        checking = true
        message = nil
        Task {
            let release = await fetch()
            checking = false
            guard let release else { return message = "Couldn't check GitHub for a new version. Try again later." }
            received(release)
            if available == nil { message = "You have the newest version." }
            // They are looking at it, so no notification for this one.
            else { UserDefaults.standard.set(available, forKey: Self.notifiedKey) }
        }
    }

    private func received(_ release: Data) {
        lastCheck = Date()
        available = Self.newer(in: release, than: current)
    }

    /// GitHub's description of the newest release, or nil if it didn't answer.
    nonisolated static func askGitHub() async -> Data? {
        if isTestBuild { fatalError("tests must never ask GitHub for a release") }
        guard let (data, response) = try? await URLSession(configuration: Wallhaven.configuration).data(from: latest),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// With `ask`, macOS asks the user if it hasn't before, and this returns once they answer.
    nonisolated static func notificationsAllowed(ask: Bool) async -> Bool {
        if isTestBuild { fatalError("tests must never ask for a permission") }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined where ask: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: return false
        }
    }

    static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    nonisolated static func postNotification(_ version: String) {
        if isTestBuild { fatalError("tests must never post a real notification") }
        let content = UNMutableNotificationContent()
        content.title = "Spacesuit \(version) is available"
        content.body = "Click to see it and update."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: notificationID, content: content, trigger: nil))
    }

    /// The user turned checking off: forget what was found, and check at once when it is turned on again.
    func forget() {
        available = nil
        message = nil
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
        message = nil
        // A file, not a pipe: the script outlives this process, and writing to a closed pipe would kill it.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("spacesuit-update.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = (try? FileHandle(forWritingTo: log)) ?? .nullDevice
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path]
        // Without the test address: `open` hands it on to an app installed with it, which would install that zip again.
        task.environment = ProcessInfo.processInfo.environment
            .merging(["INSTALL_DIR": Bundle.main.bundleURL.deletingLastPathComponent().path, "SPACESUIT_ZIP_URL": ""]) { $1 }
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
        message = reason ?? "The update stopped."
    }
}
