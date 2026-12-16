import AVFoundation
import SwiftUI

/// Opens the first time Comms is turned on, and from "Setup guide" in its pane.
/// Steps: what it does, your AirPods, a preset, the mic.
struct CommsSetupGuide: View {
    @Bindable var model: Comms
    @State var step = 0
    private let steps = 4

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: airPods
                case 2: mode
                default: microphone
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(EdgeInsets(top: 32, leading: 36, bottom: 16, trailing: 36))

            HStack {
                if step > 0 { Button("Back") { step -= 1 } }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<steps, id: \.self) { i in
                        Circle().fill(i == step ? Theme.accent : Theme.controlBorder).frame(width: 6, height: 6)
                    }
                }
                Spacer()
                if step < steps - 1 {
                    Button("Skip", action: model.finishSetupGuide).buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        .foregroundStyle(Theme.textSecondary).padding(.trailing, 8)
                    Button("Continue") { step += 1 }
                        .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done", action: model.completeSetupGuide)
                        .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 18, trailing: 20))
        }
        .frame(width: 540, height: 460)
        .background(Theme.windowBackground)
        .onAppear(perform: model.refreshMicrophoneAuthorizationStatus)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            ToolIcon(kind: .comms, size: 64)
            heading("Full stereo, even with the mic on",
                    "When an app uses the AirPods mic, macOS drops their sound to narrow call audio. Comms keeps it at 48 kHz stereo.")
            HStack(spacing: 12) {
                compare(title: "Without Comms", line: "Call audio", detail: "Narrow · Mono", on: false)
                compare(title: "With Comms", line: "High Stereo", detail: "48 kHz · Stereo", on: true)
            }
            Text("Works with AirPods Pro 2, AirPods Pro 3, AirPods 4 and AirPods Max (USB-C).")
                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
        }
    }

    private var airPods: some View {
        VStack(spacing: 18) {
            Image(systemName: HeadsetSymbol.name(for: model.selectedHeadset))
                .font(.system(size: 44)).foregroundStyle(Theme.textPrimary).frame(height: 64)
            heading("Check your AirPods", "Comms checks the connected AirPods and anything that would block High Stereo.")
            let (ok, title, detail) = airPodsCheck
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 18)).foregroundStyle(ok ? Theme.on : Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
            Text("You can carry on without them; Comms switches once they connect.")
                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
        }
    }

    /// Live: updates as AirPods connect or a keyboard disconnects.
    private var airPodsCheck: (Bool, String, String) {
        guard let headset = model.selectedHeadset ?? model.headsets.first else {
            return (false, "Waiting for AirPods…", "Put in or connect your AirPods in macOS.")
        }
        if !headset.stereoHFPSupported || !headset.formatSettable {
            return (false, "\(headset.name) can't do High Stereo",
                    "High Stereo needs AirPods Pro 2, AirPods Pro 3, AirPods 4 or AirPods Max (USB-C).")
        }
        if headset.isBlockedByHID {
            let names = model.connectedHIDDevices.isEmpty ? "A Bluetooth keyboard or mouse"
                : model.connectedHIDDevices.joined(separator: ", ")
            return (false, "Blocked by a Bluetooth accessory",
                    "\(names) is connected. macOS turns High Stereo off while one is. Disconnect it or use it wired.")
        }
        return (true, "\(headset.name) is ready", "Ready for 48 kHz High Stereo and Instant Mic.")
    }

    private var mode: some View {
        VStack(spacing: 18) {
            heading("Choose a mode", "Instant mic against idle battery. You can change it any time in Comms settings.")
            VStack(spacing: 8) {
                ForEach(CommsPreset.allCases) { preset in
                    let selected = model.activePreset == preset
                    Button { model.applyPreset(preset) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: preset.symbolName).font(.system(size: 15))
                                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                                Text(preset.summary).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.accent.opacity(0.1) : Theme.cardBackground))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Instant Mic", "Keeps the mic link open, so the mic doesn't start with about 50 ms of silence after being idle. Nothing is recorded.")
            HStack(spacing: 12) {
                Image(systemName: "mic.fill").font(.system(size: 15)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Microphone access").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text("Optional. Without it Comms still switches, but the mic starts at normal speed.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                switch model.micAuthStatus {
                case .authorized:
                    Label("Allowed", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.on)
                case .notDetermined:
                    Button("Allow", action: model.requestMicrophonePermission)
                default:
                    Button("Open Settings", action: Comms.openMicrophoneSettings)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))

            SectionLabel(text: "Good to know").padding(.top, 4)
            CommsNotes()
        }
    }

    // MARK: Pieces

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 20, weight: .bold)).tracking(-0.3).foregroundStyle(Theme.textPrimary)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private func compare(title: String, line: String, detail: String, on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: title)
            Text(line).font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? Theme.accent : Theme.textPrimary)
            Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
    }
}
