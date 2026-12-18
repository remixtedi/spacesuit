import AVFoundation
import SwiftUI

struct CommsPane: View {
    @Bindable var model: Comms

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PaneHeader(title: "Comms",
                       subtitle: "Keeps AirPods in 48 kHz High Stereo while the mic is on, and the mic ready for dictation.",
                       isOn: $model.isEnabled) {
                ToolIcon(kind: .comms, size: 52)
            }

            if model.isEnabled && model.prewarmMic && model.micAuthStatus != .authorized {
                if model.micAuthStatus == .notDetermined {
                    Banner(title: "Instant Mic needs microphone access",
                           message: "Comms keeps the mic link open without recording, so dictation starts at once.",
                           action: "Allow", perform: model.requestMicrophonePermission)
                } else {
                    Banner(title: "Microphone access is off",
                           message: "Turn on Spacesuit in Privacy & Security › Microphone, or turn off Instant Mic.",
                           action: "Open Settings", perform: Comms.openMicrophoneSettings)
                }
            }

            HeadsetCard(model: model)

            Group {
                SettingsGroup(title: "Mode") {
                    SettingsRow(title: "Preset", caption: model.activePreset?.summary ?? "Your own mix of the settings below.") {
                        Picker("", selection: Binding(get: { model.activePreset }, set: { $0.map { model.applyPreset($0) } })) {
                            ForEach(CommsPreset.allCases) { Text($0.title).tag(Optional($0)) }
                            if model.activePreset == nil { Text("Custom").tag(CommsPreset?.none) }
                        }
                        .labelsHidden().fixedSize().controlSize(.small)
                    }
                    SettingsRow(title: "Instant Mic",
                                caption: "Removes about 50 ms of silence when the mic starts after being idle. Nothing is recorded.") {
                        Switch(isOn: $model.prewarmMic)
                    }
                    SettingsRow(title: "Pause when idle", caption: "Back to normal audio after a while, to save battery.") {
                        Picker("", selection: idleChoice) {
                            ForEach(IdleTimeoutOption.allCases) { Text($0.label).tag($0.rawValue) }
                            Text("15 min after mic").tag(-1)
                        }
                        .labelsHidden().fixedSize().controlSize(.small)
                    }
                    SettingsRow(title: "Keep active while playing", caption: "Waits for audio to stop before pausing.") {
                        Switch(isOn: $model.deferReleaseWhilePlaying)
                    }
                    .disabled(model.idlePauseMode == .off)
                }
                SettingsGroup(title: "Options") {
                    SettingsRow(title: "Pause on sleep") {
                        Switch(isOn: $model.pauseOnSleep)
                    }
                    SettingsRow(title: "Pause on screen lock", caption: "Off by default, so locking doesn't cut a call or song short.") {
                        Switch(isOn: $model.pauseOnScreenLock)
                    }
                    SettingsRow(title: "Notify if AirPods drop during a call",
                                caption: "When they disconnect while worn and another app is using the mic.") {
                        Switch(isOn: $model.notifyOnDisconnect)
                    }
                }
            }
            .disabled(!model.isEnabled)
            .opacity(model.isEnabled ? 1 : 0.45)

            // Outside the disabled group: it only acts while Comms is off.
            SettingsGroup(title: "Startup") {
                    SettingsRow(title: "Turn on when AirPods connect") {
                        Switch(isOn: $model.autoEnableOnConnect)
                    }
            }

            SettingsGroup(title: "Help") {
                SettingsRow(title: "Setup guide", caption: "Checks your AirPods and walks through the choices again.") {
                    Button("Show Again", action: model.showSetupGuide).controlSize(.small)
                }
                SettingsRow(title: "Event log", caption: "What Comms switched and why, for bug reports. Stays on this Mac.") {
                    Button("Copy", action: model.copyDiagnosticsLog).controlSize(.small)
                    Button("Clear", action: model.clearDiagnosticsLog).controlSize(.small)
                }
            }

            // Read-only; Copy above puts these lines at the top of the log.
            SettingsGroup(title: "Diagnostics") {
                ForEach(model.diagnostics, id: \.label) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.label).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 12)
                        Text(item.value).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.trailing).textSelection(.enabled)
                    }
                    .padding(.vertical, 7)
                }
            }

            VStack(alignment: .leading, spacing: 10) { CommsNotes() }
        }
        .onAppear(perform: model.refreshMicrophoneAuthorizationStatus)
        // Back from System Settings › Microphone: show the new answer.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshMicrophoneAuthorizationStatus()
        }
        // Settings closed with the guide open: don't leave mic prompts held back; it opens again next time.
        .onDisappear { model.showingSetupGuide = false }
        .sheet(isPresented: Binding(get: { model.showingSetupGuide },
                                    set: { if !$0 { model.finishSetupGuide() } })) {
            CommsSetupGuide(model: model)
        }
    }

    /// Never, minutes away, or minutes after the last mic use (-1), as one menu.
    private var idleChoice: Binding<Int> {
        Binding(get: {
            switch model.idlePauseMode {
            case .off: IdleTimeoutOption.never.rawValue
            case .userActivity: model.idleTimeout.rawValue
            case .micActivity: -1
            }
        }, set: { value in
            if value == -1 {
                model.idlePauseMode = .micActivity
            } else if let option = IdleTimeoutOption(rawValue: value) {
                model.idlePauseMode = option == .never ? .off : .userActivity
                model.idleTimeout = option
            }
        })
    }
}

/// The headset Comms drives and what it's doing now.
private struct HeadsetCard: View {
    @Bindable var model: Comms

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: HeadsetSymbol.name(for: model.selectedHeadset))
                .font(.system(size: 26)).foregroundStyle(Theme.textPrimary)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedHeadset?.name ?? "No AirPods connected")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(statusLine).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                if let hint = model.hint {
                    Text(hint).font(.system(size: 12)).foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if model.headsets.count > 1 {
                Picker("", selection: Binding(get: { model.selectedHeadset?.outputUID },
                                              set: { model.selectedOutputUID = $0 })) {
                    ForEach(model.headsets) { Text("\($0.name) (\($0.pickerStatus))").tag(Optional($0.outputUID)) }
                }
                .labelsHidden().fixedSize().controlSize(.small)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
    }

    private var statusLine: String {
        guard model.isEnabled else { return "Comms is off" }
        let mic = model.isKeeperHolding ? " · Mic ready"
            : model.selectedHeadset?.isInputRunning == true ? " · Mic active" : ""
        return model.state.badgeText + mic
    }
}

/// Setup facts shown on the Comms page and in its setup guide.
struct CommsNotes: View {
    var body: some View {
        Footnote(systemImage: "keyboard", text: Text(
            "macOS turns High Stereo off while a Bluetooth keyboard, mouse or game controller is connected."))
        Footnote(systemImage: "hand.pinch", text: Text(
            "In High Stereo, squeezing the AirPods stem mutes and unmutes the mic, as in a call."))
        Footnote(systemImage: "dot.radiowaves.left.and.right", text: Text(
            "Spatial Audio is off while High Stereo is on."))
    }
}
