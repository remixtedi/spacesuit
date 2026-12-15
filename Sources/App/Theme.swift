import AppKit
import SwiftUI

// Colors from the Paper design ("spacesuit" file): light and dark value per token.
enum Theme {
    static let accent = Color(hex: 0xFF4F00)            // international orange
    static let on = Color(hex: 0x34C759)

    static let windowBackground = dynamic(0xFFFFFF, 0x1E1E20)
    static let sidebarBackground = dynamic(0xF4F4F5, 0x28282B)
    static let cardBackground = dynamic(0xF4F4F5, 0x2A2A2D)
    static let fieldBackground = dynamic(0xE4E4E7, 0x3A3A3D)
    static let hairline = dynamic(0xE4E4E7, 0x38383B)    // group borders, sidebar edge
    static let rowDivider = dynamic(0xF0F0F2, 0x2F2F32)
    static let controlBorder = dynamic(0xD4D4D8, 0x4A4A4E)
    static let tile = dynamic(0xE4E4E7, 0x3A3A3D)        // desktop strip tiles
    static let darkToolTile = dynamic(0x18181B, 0x3F3F46) // Jetpack icon background
    static let commsToolTile = dynamic(0x52525B, 0x71717A) // Comms icon background

    static let textPrimary = dynamic(0x18181B, 0xF4F4F5)
    static let textSecondary = dynamic(0x71717A, 0xA1A1AA)
    static let textTertiary = dynamic(0xA1A1AA, 0x71717A)
    static let sectionLabel = dynamic(0xA1A1AA, 0x8E8E93)
    static let sidebarText = dynamic(0x3F3F46, 0xD4D4D8)

    static let bannerBackground = dynamic(0xFFF3EC, 0x3A2418)
    static let bannerBorder = dynamic(0xFFD2BD, 0x5C3420)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}
