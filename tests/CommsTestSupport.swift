import Foundation

// Assert helpers for the Comms tests (XCTest-style). Each one reports through `check`.

func checkTrue(_ condition: Bool, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(condition, message.isEmpty ? "expected true" : message, file: file, line: line)
}

func checkFalse(_ condition: Bool, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(!condition, message.isEmpty ? "expected false" : message, file: file, line: line)
}

func checkEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(a == b, "\(a) != \(b) \(message)", file: file, line: line)
}

func checkEqual<T: FloatingPoint>(_ a: T, _ b: T, accuracy: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(abs(a - b) <= accuracy, "\(a) != \(b) ± \(accuracy) \(message)", file: file, line: line)
}

func checkNotEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(a != b, "\(a) == \(b) \(message)", file: file, line: line)
}

func checkLess<T: Comparable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(a < b, "\(a) is not < \(b) \(message)", file: file, line: line)
}

func checkLessOrEqual<T: Comparable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(a <= b, "\(a) is not <= \(b) \(message)", file: file, line: line)
}

func checkNil<T>(_ value: T?, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(value == nil, "expected nil, got \(String(describing: value)) \(message)", file: file, line: line)
}

func checkNotNil<T>(_ value: T?, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(value != nil, "expected a value \(message)", file: file, line: line)
}

func checkFail(_ message: String, file: String = #fileID, line: Int = #line) {
    check(false, message, file: file, line: line)
}

/// Spins the main run loop until `condition` holds, so timing tests don't depend on machine speed.
func waitUntil(_ description: String, timeout: TimeInterval = 5, file: String = #fileID, line: Int = #line,
               _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            check(false, "timed out waiting: \(description)", file: file, line: line)
            return
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.005))
    }
}

/// A one-shot flag a background completion sets and the test waits for.
final class Expectation: @unchecked Sendable {
    let description: String
    private let lock = NSLock()
    private var done = false
    init(description: String) { self.description = description }
    func fulfill() { lock.withLock { done = true } }
    var isFulfilled: Bool { lock.withLock { done } }
}

func expectation(description: String) -> Expectation { Expectation(description: description) }

func wait(for expectations: [Expectation], timeout: TimeInterval, file: String = #fileID, line: Int = #line) {
    for e in expectations {
        waitUntil(e.description, timeout: timeout, file: file, line: line) { e.isFulfilled }
    }
}
