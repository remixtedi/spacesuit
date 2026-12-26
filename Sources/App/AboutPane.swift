import SwiftUI

struct AboutPane: View {
    @Environment(AppState.self) private var state
    private let repo = URL(string: "https://github.com/remixtedi/spacesuit")!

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
            if let version = state.updates.available {
                VStack(spacing: 8) {
                    Button(state.updates.installing ? "Updating…" : "Update to \(version)", action: state.updates.install)
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .disabled(state.updates.installing)
                    Text(state.updates.error ?? "Spacesuit closes and opens again when the update is ready.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center).frame(width: 340)
                }
            }
            HStack(spacing: 8) {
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
    }
}
