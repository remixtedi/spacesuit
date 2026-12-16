import AppIntents

// Shortcuts actions for Comms, so a calendar or meeting automation can warm the mic before a call.
// They drive the same main switch as the Comms page, and say so: no hidden "on" state.
// scripts/build.sh extracts their metadata with appintentsmetadataprocessor.

@MainActor private var comms: Comms? { AppDelegate.shared?.state.comms }

struct EngageHighStereoIntent: AppIntent {
    static let title: LocalizedStringResource = "Engage High Stereo"
    static let description = IntentDescription(
        "Turns Comms on, which switches the AirPods to 48 kHz High Stereo and keeps the mic ready. Returns the Comms status.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let comms else { return .result(value: "Spacesuit isn't ready") }
        comms.isEnabled = true
        // Switching takes about a second; report where it landed rather than "Switching…".
        for _ in 0..<50 where comms.state == .enabling || comms.state.isTransitioning {
            try await Task.sleep(for: .milliseconds(100))
        }
        return .result(value: comms.state.badgeText)
    }
}

struct ReleaseHighStereoIntent: AppIntent {
    static let title: LocalizedStringResource = "Release High Stereo"
    static let description = IntentDescription(
        "Turns Comms off, which returns the AirPods to normal audio and releases the mic.")

    @MainActor func perform() async throws -> some IntentResult {
        comms?.isEnabled = false
        return .result()
    }
}

struct CommsStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Comms Status"
    static let description = IntentDescription(
        "Returns what Comms is doing now, such as \"48 kHz High Stereo\" or \"Off\". Changes nothing.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: comms?.state.badgeText ?? "Spacesuit isn't ready")
    }
}
