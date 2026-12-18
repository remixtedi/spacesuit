import SwiftUI

// Building blocks of the settings window, matching the Paper design.

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.66)
            .foregroundStyle(Theme.sectionLabel)
    }
}

/// A titled, bordered group of rows separated by hairlines.
struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title).padding(.horizontal, 4)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        row
                        if index < rows.count - 1 {
                            Theme.rowDivider.frame(height: 1)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var caption: String?
    /// A command or snippet shown in full under the row, selectable.
    var code: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
                    if let caption {
                        Text(caption).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 12)
                trailing
            }
            if let code {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.sidebarBackground))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .searchTarget(title)
    }
}

extension View {
    /// A setting search can jump to, found by `id` (its title in SearchIndex).
    func searchTarget(_ id: String) -> some View { modifier(SearchTarget(id: id)) }
}

private struct SearchTarget: ViewModifier {
    @Environment(AppState.self) private var state
    let id: String

    func body(content: Content) -> some View {
        content
            .id(id)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Theme.accent.opacity(state.highlight == id ? 0.14 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, 3)
                    .allowsHitTesting(false)
            }
    }
}

struct Switch: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(Theme.on)
    }
}

struct PaneHeader<Icon: View>: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 16) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 22, weight: .bold)).tracking(-0.33)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Switch(isOn: $isOn)
        }
    }
}

struct Footnote: View {
    let systemImage: String
    var tint: Color = Theme.textTertiary
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage).font(.system(size: 12)).foregroundStyle(tint)
            text.font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }
}

struct Keycap: View {
    let key: String
    var body: some View {
        Text(key)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.sidebarText)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.windowBackground))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.controlBorder))
            // Heavier bottom edge, like a physical key.
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.controlBorder).offset(y: 1))
    }
}

// MARK: - Tool icons

enum ToolKind { case jetpack, visor, comms }

/// Rounded tile with the tool's glyph. `inverted` is the look on a selected (orange) sidebar row.
struct ToolIcon: View {
    let kind: ToolKind
    var size: CGFloat = 20
    var inverted = false

    var body: some View {
        let tile: Color = switch kind {
        case .jetpack: Theme.darkToolTile
        case .visor: Theme.accent
        case .comms: Theme.commsToolTile
        }
        let background: Color = inverted ? .white : tile
        let foreground: Color = inverted ? Theme.accent : .white
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(background)
            .frame(width: size, height: size)
            .overlay {
                Group {
                    switch kind {
                    case .jetpack: HopGlyph().stroke(foreground, style: StrokeStyle(lineWidth: size / 13, lineCap: .round, lineJoin: .round))
                    case .visor: Image(systemName: "photo").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(foreground)
                    case .comms: Image(systemName: "airpodspro").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(foreground)
                    }
                }
                .frame(width: size * 0.55, height: size * 0.55)
            }
    }
}

/// "‹ ›": two chevrons pointing apart.
struct HopGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.move(to: CGPoint(x: r.minX + w * 0.28, y: r.minY + h * 0.2))
        p.addLine(to: CGPoint(x: r.minX + w * 0.02, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + w * 0.28, y: r.minY + h * 0.8))
        p.move(to: CGPoint(x: r.minX + w * 0.72, y: r.minY + h * 0.2))
        p.addLine(to: CGPoint(x: r.minX + w * 0.98, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + w * 0.72, y: r.minY + h * 0.8))
        return p
    }
}

