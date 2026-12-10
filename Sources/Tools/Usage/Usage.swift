import Foundation

/// Anonymous daily usage count through TelemetryDeck (https://telemetrydeck.com), so the
/// developer can see how many people use Spacesuit. At most one signal a day, carrying only
/// a random ID made for this purpose. No settings, file names or device details.
enum Usage {
    static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/")!
    static let appID = "571C4BB5-F647-48A0-A82E-A3C5AE10824E"
    static let enabledKey = "usage.share", idKey = "usage.id", lastSentKey = "usage.lastSent"

    /// On until the user turns it off in General › Privacy.
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// A redirect is never followed, so no host other than TelemetryDeck's is contacted.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    private static let session = URLSession(configuration: Wallhaven.configuration, delegate: NoRedirects(),
                                            delegateQueue: nil)
    private static var timer: Timer?

    /// Sends today's signal if it is due, then checks every hour: a menu bar app stays open for days.
    static func start() {
        sendIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in sendIfDue() }
    }

    /// The calendar day in UTC, e.g. "2026-12-01".
    static func day(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }

    /// Everything a signal contains.
    static func body(id: String) -> Data {
        let signal: [String: Any] = ["appID": appID, "clientUser": id, "type": "Spacesuit.dailyUse", "payload": [:]]
        return (try? JSONSerialization.data(withJSONObject: [signal])) ?? Data()
    }

    static func sendIfDue(now: Date = Date()) {
        if isTestBuild { fatalError("tests must never send a usage signal") }
        let defaults = UserDefaults.standard
        let today = day(now)
        guard enabled, defaults.string(forKey: lastSentKey) != today else { return }
        let id = defaults.string(forKey: idKey) ?? UUID().uuidString
        defaults.set(id, forKey: idKey)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = body(id: id)
        session.dataTask(with: request) { _, response, _ in
            // Marked only on success, so a day spent offline is retried at the next hourly check.
            if (response as? HTTPURLResponse)?.statusCode == 200, enabled { defaults.set(today, forKey: lastSentKey) }
        }.resume()
    }

    /// Turning sharing off throws the random ID away; turning it on again starts with a new one.
    static func forget() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        UserDefaults.standard.removeObject(forKey: idKey)
        UserDefaults.standard.removeObject(forKey: lastSentKey)
    }
}
