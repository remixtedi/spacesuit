import SwiftUI

/// Every version's changes, newest first. Opens after an update and from the About page.
struct ReleaseNotesView: View {
    @Environment(\.dismiss) private var dismiss
    var notes = ReleaseNotes.all

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What's New").font(.system(size: 22, weight: .bold)).tracking(-0.33)
                .foregroundStyle(Theme.textPrimary)
                .padding(EdgeInsets(top: 28, leading: 32, bottom: 16, trailing: 32))
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(notes) { version in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Version \(version.version)").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            ForEach(version.changes, id: \.self) { change in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").foregroundStyle(Theme.accent).accessibilityHidden(true)
                                    Text((try? AttributedString(markdown: change)) ?? AttributedString(change))
                                        .foregroundStyle(Theme.sidebarText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 13))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 0, leading: 32, bottom: 20, trailing: 32))
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 18, trailing: 20))
        }
        .frame(width: 480, height: 440)
        .background(Theme.windowBackground)
    }
}
