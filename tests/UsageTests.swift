import Foundation

// Pure checks only: nothing here calls Usage.sendIfDue, so the tests never send a signal.

func test_usage_signal_carries_only_the_random_id() {
    let signals = try? JSONSerialization.jsonObject(with: Usage.body(id: "abc")) as? [[String: Any]]
    check(signals?.count == 1, "one signal per request")
    let signal = signals?.first ?? [:]
    check(Set(signal.keys) == ["appID", "clientUser", "type", "payload"], "no extra fields: \(signal.keys.sorted())")
    check(signal["clientUser"] as? String == "abc", "the ID is sent as given")
    check((signal["payload"] as? [String: Any])?.isEmpty == true, "payload stays empty")
}

func test_usage_day_is_the_utc_calendar_day() {
    check(Usage.day(Date(timeIntervalSince1970: 86_399)) == "1970-01-01", "last second of the first day")
    check(Usage.day(Date(timeIntervalSince1970: 86_400)) == "1970-01-02", "first second of the second day")
}
