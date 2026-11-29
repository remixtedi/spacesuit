import SwiftUI

// The Spacesuit helmet: menu bar icon, About tile and app icon (scripts/make-icon.sh).
// Kept free of app state so make-icon.sh can compile it on its own.

/// `lit` is false when every tool is off: the visor goes hollow and loses its glint.
struct HelmetMark: View {
    let size: CGFloat
    let lineWidth: CGFloat
    let color: Color
    var lit = true

    var body: some View {
        ZStack {
            HelmetGlyph().stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
            if lit {
                HelmetVisor().fill(color, style: FillStyle(eoFill: true))
            } else {
                HelmetVisor(lit: false).stroke(color, lineWidth: lineWidth * 0.7)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The helmet's dome. Drawn in a 16×16 box.
struct HelmetGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 16
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var p = Path()
        p.move(to: pt(2.5, 9.5))
        p.addCurve(to: pt(8, 2.5), control1: pt(2.5, 5.6), control2: pt(4.9, 2.5))
        p.addCurve(to: pt(13.5, 9.5), control1: pt(11.1, 2.5), control2: pt(13.5, 5.6))
        p.addLine(to: pt(13.5, 11.7))
        p.addQuadCurve(to: pt(11.9, 13.3), control: pt(13.5, 13.3))
        p.addLine(to: pt(4.1, 13.3))
        p.addQuadCurve(to: pt(2.5, 11.7), control: pt(2.5, 13.3))
        p.closeSubpath()
        return p
    }
}

/// Lit: solid visor with the glint as a second subpath (cut out by an even-odd fill).
/// Unlit: just an outline, inset so its stroke's outer edge matches the lit visor.
struct HelmetVisor: Shape {
    var lit = true

    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 16
        func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: r.minX + x * s, y: r.minY + y * s, width: w * s, height: h * s),
                 cornerRadius: h / 2 * s)
        }
        guard lit else { return pill(5.1, 6.7, 5.8, 2.8) }
        var p = pill(4.6, 6.2, 6.8, 3.8)
        p.addPath(pill(8.65, 7.1, 1.9, 0.9))
        return p
    }
}
