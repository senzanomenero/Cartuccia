import SwiftUI

/// Firma dello sviluppatore: mascotte «sassolino» e scritta «senzanomenero.» come nella copertina Ko-fi
/// (Design/senzanomenero). Usate solo in punti discreti: Info su Cartuccia, avvio, inviti Ko-fi.

/// Corpo della mascotte (sassolino), dalle coordinate 512×512 del disegno originale.
struct MascotBody: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 512
        let ox = r.midX - 256 * k, oy = r.midY - 263 * k
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
        var path = Path()
        path.move(to: p(256, 128))
        path.addCurve(to: p(402, 270), control1: p(348, 128), control2: p(402, 190))
        path.addCurve(to: p(256, 398), control1: p(402, 350), control2: p(346, 398))
        path.addCurve(to: p(110, 270), control1: p(166, 398), control2: p(110, 350))
        path.addCurve(to: p(256, 128), control1: p(110, 190), control2: p(164, 128))
        path.closeSubpath()
        return path
    }
}

/// Mascotte a tinta unica: corpo pieno, occhi in negativo, leggermente inclinata.
struct Mascot: View {
    var body1: Color = Color(hex: 0x111113)
    var eyes: Color = Color(hex: 0xF5F4EF)

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height), k = s / 512
            ZStack {
                MascotBody().fill(body1)
                Ellipse().fill(eyes).frame(width: 38 * k, height: 66 * k).offset(x: (206 - 256) * k, y: (232 - 263) * k)
                Ellipse().fill(eyes).frame(width: 38 * k, height: 66 * k).offset(x: (300 - 256) * k, y: (232 - 263) * k)
            }
            .frame(width: s, height: s)
            .rotationEffect(.degrees(-8))
            .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(Text(verbatim: "senzanomenero"))
    }
}

/// Scritta «senzanome» sottile + «nero» pieno + punto lavanda (come la copertina Ko-fi).
/// Con `credit` la precede il credito dell'app: «Sviluppata da» in italiano, «developed by» in inglese.
struct AuthorWordmark: View {
    static var credit: String { L("Sviluppata da") }

    var size: CGFloat = 12
    var color: Color = .primary
    var dot: Color = Color(hex: 0x8A80D8)
    var credit = false

    var body: some View {
        let name = Text(verbatim: "senzanome").font(.system(size: size, weight: .light, design: .rounded))
            + Text(verbatim: "nero").font(.system(size: size, weight: .heavy, design: .rounded))
            + Text(verbatim: ".").font(.system(size: size, weight: .heavy, design: .rounded)).foregroundColor(dot)
        let full = credit
            ? Text(verbatim: Self.credit + " ").font(.system(size: size, weight: .regular, design: .rounded)) + name
            : name
        return full
            .kerning(-size / 56)
            .foregroundStyle(color)
            .accessibilityLabel(Text(verbatim: credit ? Self.credit + " senzanomenero" : "senzanomenero"))
    }
}
