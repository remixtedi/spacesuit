import SwiftUI

// Renders the 1024 px app icon to the path in argv[1]: the white helmet on the orange
// tile from the About page, on Apple's icon grid (824 px tile, 100 px margin).
// Built and run by scripts/make-icon.sh.
@main
enum MakeIcon {
    @MainActor static func main() {
        let icon = RoundedRectangle(cornerRadius: 185, style: .continuous)
            .fill(Theme.accent)
            .frame(width: 824, height: 824)
            .overlay { HelmetMark(size: 560, lineWidth: 38, color: .white) } // a bit larger than the About tile, like most macOS icons
            .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: icon)
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            fatalError("could not render the icon")
        }
        try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
