import Foundation

// A notification when the AirPods drop while worn and another app is using the mic.

@MainActor private func engagedController(_ t: CommsBluetoothHIDControllerFixture) -> Comms {
    t.hardware.setAllBudsInEar(true)
    let controller = t.makeController(hidLister: .hid())
    controller.isEnabled = true
    controller.notifyOnDisconnect = true
    waitUntil("engaged") { controller.state == .activeHighStereo }
    return controller
}

@MainActor func test_comms_notifies_when_worn_airpods_drop_during_a_call() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    let controller = engagedController(t)
    t.hardware.setExternalMicActive(true)
    controller.refreshDevices()
    waitUntil("scan saw the call") { t.hardware.discoveries >= 3 }

    t.hardware.setConnected(false)
    waitUntil("notified") { !t.notifications.isEmpty }
    checkEqual(t.notifications, ["AirPods disconnected: Test AirPods Pro disconnected while another app was using the mic."])
}

@MainActor func test_comms_no_notification_when_airpods_are_taken_off() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    let controller = engagedController(t)
    t.hardware.setExternalMicActive(true)

    // A bud comes out first; macOS removes the device once the last one is out.
    t.hardware.setAllBudsInEar(false)
    waitUntil("scan saw a bud out") { controller.selectedHeadset?.allBudsInEar == false }
    t.hardware.setConnected(false)
    waitUntil("headset gone") { controller.selectedHeadset == nil }
    checkEqual(t.notifications, [])
}

@MainActor func test_comms_no_notification_without_a_call_or_when_off() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    let controller = engagedController(t)
    t.hardware.setConnected(false)
    waitUntil("headset gone") { controller.selectedHeadset == nil }
    checkEqual(t.notifications, [], "no other app was using the mic")

    t.hardware.setConnected(true)
    waitUntil("back") { controller.selectedHeadset != nil }
    controller.notifyOnDisconnect = false
    t.hardware.setExternalMicActive(true)
    controller.refreshDevices()
    t.hardware.setConnected(false)
    waitUntil("headset gone again") { controller.selectedHeadset == nil }
    checkEqual(t.notifications, [], "the option is off")
}

@MainActor func test_comms_refused_notification_permission_turns_the_option_off() {
    let t = CommsBluetoothHIDControllerFixture()
    defer { t.tearDown() }
    t.notificationAccessGranted = false
    let controller = t.makeController(hidLister: .hid())
    controller.notifyOnDisconnect = true
    waitUntil("turned back off") { !controller.notifyOnDisconnect }
}
