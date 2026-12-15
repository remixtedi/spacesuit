import Foundation
import Synchronization


func test_comms_log_redacts_user_text_only_when_persisted() {
    let name = "Alex's AirPods Pro"
    let message: EventLogMessage = "Auto-enabling High Stereo for \(name) on device \(200)"
    checkEqual(message.verbatim, "Auto-enabling High Stereo for Alex's AirPods Pro on device 200")
    checkEqual(message.redacted, "Auto-enabling High Stereo for <redacted> on device 200")
}

func test_comms_log_keeps_public_text_numbers_and_booleans() {
    let reason = "screen locked"
    let status: Int32 = -10851
    let message: EventLogMessage = "Releasing (\(public: reason)) status \(status) idle \(true) rate \(24_000.0)"
    checkEqual(message.redacted, "Releasing (screen locked) status -10851 idle true rate 24000.0")
    checkEqual(message.redacted, message.verbatim)
}

func test_comms_log_concatenation_keeps_both_renderings() {
    let name = "Kitchen Keyboard"
    let message: EventLogMessage = "HID: \(name)" + "; recovery used"
    checkEqual(message.verbatim, "HID: Kitchen Keyboard; recovery used")
    checkEqual(message.redacted, "HID: <redacted>; recovery used")
}

func test_comms_log_persists_only_the_redacted_text() {
    let persisted = Mutex<[String]>([])
    let log = EventLog(persist: { line in persisted.withLock { $0.append(line) } })
    let name = "Alex's AirPods Pro"
    log.log("Connected \(name) on device \(200)")
    checkEqual(persisted.withLock { $0 }, ["Connected <redacted> on device 200"])
}

func test_comms_log_memory_keeps_verbatim_text() {
    let log = EventLog(persist: { _ in })
    let name = "Alex's AirPods Pro"
    log.log("Connected \(name)")
    checkEqual(log.snapshot().map(\.message), ["Connected Alex's AirPods Pro"])
}

func test_comms_log_clear_leaves_only_redacted_persisted_text() {
    let persisted = Mutex<[String]>([])
    let log = EventLog(persist: { line in persisted.withLock { $0.append(line) } })
    let names = ["Alex's AirPods", "Kitchen Keyboard"]
    let error = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Private error"])
    log.log("Devices: \(names.joined(separator: ", ")), error: \(error.localizedDescription)")
    checkTrue(log.formattedDump().contains("Alex's AirPods, Kitchen Keyboard, error: Private error"))
    log.clear()
    checkTrue(log.snapshot().isEmpty)
    checkEqual(persisted.withLock { $0 }, ["Devices: <redacted>, error: <redacted>"])
}
