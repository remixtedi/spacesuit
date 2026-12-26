import SwiftUI

struct AboutPane: View {
    @Environment(AppState.self) private var state
    private let repo = URL(string: "https://github.com/remixtedi/spacesuit")!

    private var updates: Updates { state.updates }

    private var note: String? {
        if let message = updates.message { return message }
        if updates.available != nil { return "Spacesuit closes and reopens when it's ready." }
        return updates.supported ? nil : "You built this copy yourself, so it doesn't update itself."
    }

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.accent)
                    .frame(width: 96, height: 96)
                    .shadow(color: Theme.accent.opacity(0.28), radius: 12, y: 8)
                    .overlay { HelmetMark(size: 54, lineWidth: 3.7, color: .white) }
                VStack(spacing: 4) {
                    Text("Spacesuit").font(.system(size: 28, weight: .bold)).tracking(-0.56)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
                Text("Small tools that fix the parts of macOS that get in your way. Free and open source, MIT license.")
                    .font(.system(size: 13)).foregroundStyle(Theme.sidebarText)
                    .multilineTextAlignment(.center).frame(width: 340)
            }
            VStack(spacing: 8) {
                if let version = updates.available {
                    Button(updates.installing ? "Updating…" : "Update to \(version)", action: updates.install)
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .disabled(updates.installing)
                } else {
                    Button(updates.checking ? "Checking…" : "Check for Updates", action: updates.checkNow)
                        .disabled(updates.checking || !updates.supported)
                }
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center).frame(width: 340)
                }
            }
            HStack(spacing: 8) {
                Button("Release Notes") { state.showingReleaseNotes = true }
                Link("View on GitHub", destination: repo)
                Link("Report an Issue", destination: repo.appendingPathComponent("issues"))
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)

            VStack(spacing: 4) {
                SectionLabel(text: "Credits")
                Text("Jetpack is an audited port of noswoosh by Max Mathys.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 28)
        }
        .frame(maxWidth: .infinity, minHeight: 520)
        .sheet(isPresented: Bindable(state).showingReleaseNotes) { ReleaseNotesView() }
        // The menu can switch pages under an open sheet, which would leave this on and open it again later.
        .onDisappear { state.showingReleaseNotes = false }
    }
}
