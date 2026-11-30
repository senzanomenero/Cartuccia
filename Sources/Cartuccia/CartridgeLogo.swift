import SwiftUI
import AppKit

/// Logo «C» di Cartuccia (da Design/Logo.svg, spazio 1000×1000, disegno in 186…813 × 179…820).
struct CartridgeShape: Shape {

    static func body() -> Path {
        var p = Path()
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: P(685.12, 560.63))
        p.addCurve(to: P(555.46, 691.46), control1: P(685.12, 632.24), control2: P(627.07, 691.46))
        p.addLine(to: P(500.56, 691.46))
        p.addCurve(to: P(370.90, 561.80), control1: P(428.95, 691.46), control2: P(370.90, 633.41))
        p.addLine(to: P(370.90, 438.19))
        p.addCurve(to: P(500.56, 308.53), control1: P(370.90, 366.58), control2: P(428.95, 308.53))
        p.addLine(to: P(561.45, 308.53))
        p.addCurve(to: P(685.12, 432.20), control1: P(629.75, 308.53), control2: P(685.12, 363.90))
        p.addLine(to: P(685.12, 432.20))
        p.addCurve(to: P(813.37, 432.20), control1: P(685.12, 432.20), control2: P(813.37, 432.20))
        p.addLine(to: P(813.37, 309.01))
        p.addCurve(to: P(683.71, 179.35), control1: P(813.37, 237.40), control2: P(755.32, 179.35))
        p.addLine(to: P(186.63, 179.35))
        p.addLine(to: P(186.63, 378.67))
        p.addCurve(to: P(188.82, 378.70), control1: P(187.37, 378.67), control2: P(188.10, 378.67))
        p.addCurve(to: P(241.74, 433.54), control1: P(218.36, 379.40), control2: P(241.74, 404.00))
        p.addLine(to: P(241.74, 647.93))
        p.addCurve(to: P(414.41, 820.60), control1: P(241.74, 743.29), control2: P(319.05, 820.60))
        p.addLine(to: P(684.60, 820.60))
        p.addLine(to: P(719.07, 820.53))
        p.addCurve(to: P(744.88, 820.60), control1: P(727.66, 820.56), control2: P(736.27, 820.59))
        p.addLine(to: P(760.58, 820.60))
        p.addCurve(to: P(781.80, 820.53), control1: P(767.66, 820.60), control2: P(774.74, 820.57))
        p.addLine(to: P(781.80, 797.72))
        p.addLine(to: P(813.17, 797.74))
        p.addLine(to: P(813.17, 600.43))
        p.addLine(to: P(748.69, 600.43))
        p.addLine(to: P(748.69, 571.49))
        p.addCurve(to: P(737.81, 560.61), control1: P(748.69, 565.48), control2: P(743.82, 560.61))
        p.closeSubpath()
        return p
    }
    static let bodyPath = body()

    func path(in rect: CGRect) -> Path { Self.bodyPath.applying(Self.fit(rect)) }

    /// Porta lo spazio del disegno (centro 499,5) nel riquadro, mantenendo le proporzioni.
    static func fit(_ rect: CGRect) -> CGAffineTransform {
        let s = min(rect.width, rect.height) / 660
        return CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: s, y: s).translatedBy(x: -499.5, y: -499.5)
    }
}

/// Contatti dorati della cartuccia (11 barre).
struct CartridgeContacts: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0..<11 {
            p.addRect(CGRect(x: 759.09, y: 615.11 + CGFloat(i) * 15.727, width: 43.94, height: 10.41))
        }
        return p.applying(CartridgeShape.fit(rect))
    }
}

/// I quattro tasti del logo (blu, rosso, giallo, verde).
struct CartridgeButtons: View {
    static let items: [(CGFloat, CGFloat, Color)] = [
        (706.09, 239.59, Color(red: 0, green: 0.357, blue: 0.604)), (742.15, 275.65, Color(red: 0.894, green: 0, blue: 0.106)),
        (706.09, 311.72, Color(red: 0.953, green: 0.78, blue: 0.016)), (670.03, 275.65, Color(red: 0, green: 0.588, blue: 0.251)),
    ]
    var body: some View {
        GeometryReader { g in
            let t = CartridgeShape.fit(CGRect(origin: .zero, size: g.size))
            ForEach(0..<4, id: \.self) { i in
                let it = Self.items[i]
                let c = CGPoint(x: it.0, y: it.1).applying(t)
                let r = 16.93 * t.a
                Circle().fill(it.2).frame(width: r * 2, height: r * 2).position(c)
            }
        }
    }
}

/// Chiusura della C: la punta in alto a destra scende fino al blocco dei contatti (in basso a destra).
/// `t` 0 → C aperta, 1 → cartuccia chiusa (il buco resta: è la finestra dell'etichetta).
struct CartridgeMouth: Shape {
    var t: CGFloat
    var animatableData: CGFloat {
        get { t }
        set { t = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let top: CGFloat = 432.0
        if t > 0.001 {
            // Bocca fino al bordo superiore della mascella (560,6) e, a destra, fino al blocco dei contatti (600,4).
            p.addRect(CGRect(x: 684.6, y: top, width: 813.37 - 684.6, height: (561.0 - top) * t))
            p.addRect(CGRect(x: 748.2, y: top, width: 813.37 - 748.2, height: (600.8 - top) * t))
        }
        return p.applying(CartridgeShape.fit(rect))
    }
}

/// Logo completo: corpo, chiusura animabile, contatti e tasti.
struct CartridgeMark: View {
    var body1: Color
    var body2: Color
    var closed: CGFloat = 0
    var buttons: Double = 1
    static let gold = LinearGradient(colors: [Color(hex: 0xF8DC7A), Color(hex: 0xC4941C)], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        let fill = LinearGradient(colors: [body1, body2], startPoint: .top, endPoint: .bottom)
        ZStack {
            CartridgeShape().fill(fill)
            CartridgeMouth(t: closed).fill(fill)
            CartridgeContacts().fill(Self.gold)
            CartridgeButtons().opacity(buttons)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    /// Accento dell'app: indaco del logo (più chiaro nell'aspetto scuro, per il contrasto).
    static let cartuccia = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0x8A / 255, green: 0x80 / 255, blue: 0xD8 / 255, alpha: 1)
            : NSColor(red: 0x5C / 255, green: 0x52 / 255, blue: 0x94 / 255, alpha: 1)
    })
}

// MARK: - Trasformazione dell'avvio (disegno originale)
// 1. la C rientra verso il blocco dei contatti (resta solo l'estremità in basso a destra: cartuccia schiacciata)
// 2. ruota di 90° coi contatti in basso e si porta al centro
// 3. si alzano i vertici superiori della sagoma (diventa una cartuccia quadrata) · 4. entra nella fessura

/// Cartuccia schiacciata e cartuccia finale ESATTE, da Design/«logo per animazione.svg» (stesso spazio 1000×1000
/// del logo). La finale è la schiacciata ruotata di 90° in senso orario (attorno a `pivot`) con il bordo sinistro
/// (che diventa quello in alto) spostato di 148,58: si alzano solo i vertici superiori.
enum PieceGeometry {
    enum Seg { case move(CGPoint), line(CGPoint), curve(CGPoint, CGPoint, CGPoint), close }
    /// Punti della schiacciata; `true` = vertice del bordo che si alza.
    static let squashed: [(Seg, Bool)] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [
            (.move(P(748.69, 571.51)), false),
            (.curve(P(737.81, 560.63), P(748.69, 565.50), P(743.82, 560.63)), false),
            (.line(P(685.12, 560.63)), true),
            (.curve(P(684.74, 570.68), P(685.12, 564.01), P(684.99, 567.36)), true),
            (.line(P(684.74, 820.63)), true),
            (.line(P(719.07, 820.56)), false),
            (.curve(P(744.88, 820.63), P(727.66, 820.59), P(736.27, 820.62)), false),
            (.line(P(760.58, 820.63)), false),
            (.curve(P(781.80, 820.56), P(767.66, 820.63), P(774.74, 820.60)), false),
            (.line(P(781.80, 797.75)), false),
            (.line(P(813.17, 797.77)), false),
            (.line(P(813.17, 600.46)), false),
            (.line(P(748.69, 600.46)), false),
            (.close, false),
        ]
    }()
    /// Centro della rotazione che porta la schiacciata esattamente sulla finale: (x, y) → (1183,22 − y, x − 36,35).
    static let pivot = CGPoint(x: 609.785, y: 573.435)
    static let rise: CGFloat = 148.58

    static func transform(turn: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(rotationAngle: .pi / 2 * turn))
            .concatenating(CGAffineTransform(translationX: pivot.x, y: pivot.y))
    }

    static func path(turn: CGFloat, extend: CGFloat) -> Path {
        let dx = -rise * extend
        var p = Path()
        for (seg, moves) in squashed {
            func m(_ q: CGPoint) -> CGPoint { moves ? CGPoint(x: q.x + dx, y: q.y) : q }
            switch seg {
            case .move(let q): p.move(to: m(q))
            case .line(let q): p.addLine(to: m(q))
            case .curve(let q, let c1, let c2): p.addCurve(to: m(q), control1: m(c1), control2: m(c2))
            case .close: p.closeSubpath()
            }
        }
        return p.applying(transform(turn: turn))
    }
}

/// Cartuccia schiacciata come forma fissa (maschera della cancellazione: alla fine resta esattamente lei).
struct SquashedCartridge: Shape {
    func path(in rect: CGRect) -> Path {
        PieceGeometry.path(turn: 0, extend: 0).applying(CartridgeShape.fit(rect))
    }
}

struct CartridgePiece: Shape {
    var turn: CGFloat
    var extend: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(turn, extend) }
        set { turn = newValue.first; extend = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        PieceGeometry.path(turn: turn, extend: extend).applying(CartridgeShape.fit(rect))
    }
}

/// Contatti della cartuccia: stessi rettangoli del logo, ruotati con la sagoma (non si spostano quando si alza).
struct CartridgePieceContacts: Shape {
    var turn: CGFloat
    var animatableData: CGFloat {
        get { turn }
        set { turn = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0..<11 {
            p.addRect(CGRect(x: 759.09, y: 615.11 + CGFloat(i) * 15.727, width: 43.94, height: 10.41))
        }
        return p.applying(PieceGeometry.transform(turn: turn)).applying(CartridgeShape.fit(rect))
    }
}

/// Maschera della cancellazione: una striscia lungo la linea centrale della C, dalla punta in alto a destra
/// in senso antiorario (braccio alto → lato sinistro → base) fino ai contatti. `from` 0…1 = parte già cancellata.
/// Il blocco dei contatti (cartuccia schiacciata) resta sempre visibile.
struct CartridgeEraseMask: Shape {
    var from: CGFloat
    var animatableData: CGFloat {
        get { from }
        set { from = newValue }
    }
    /// Linea centrale della C: angolo in alto a sinistra a spigolo (giunzione a mitra) per coprire anche lo spigolo vivo.
    static let spine: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 870, y: 305))
        p.addLine(to: CGPoint(x: 306, y: 305))
        p.addLine(to: CGPoint(x: 306, y: 600))
        // Base: linea centrale a y 690 così la striscia (±145) copre tutta la mascella fino al suo bordo alto (560,6);
        // a 756 restava scoperta la fascia 560…611 accanto ai contatti.
        p.addQuadCurve(to: CGPoint(x: 500, y: 690), control: CGPoint(x: 306, y: 690))
        p.addLine(to: CGPoint(x: 720, y: 690))
        return p
    }()
    func path(in rect: CGRect) -> Path {
        // A riposo nessun ritaglio: il logo resta identico all'originale.
        if from <= 0.0005 { return Path(rect.insetBy(dx: -rect.width, dy: -rect.height)) }
        // Solo la striscia: il blocco dei contatti è una maschera a parte. Unire i due tracciati in uno solo
        // (versi opposti) lasciava una banda trasparente dove si sovrapponevano.
        guard from < 0.999 else { return Path() }
        return Self.spine.trimmedPath(from: from, to: 1)
            // Estremità rotonde: il fronte della cancellazione è una curva che scorre lungo la C (prima era un taglio
            // dritto, «un quadrato»). La giunzione resta a mitra per non intaccare lo spigolo in alto a sinistra.
            .strokedPath(StrokeStyle(lineWidth: 290, lineCap: .round, lineJoin: .miter, miterLimit: 4))
            .applying(CartridgeShape.fit(rect))
    }
}

/// Logo che si trasforma con le sfumature dell'icona e un'ombra appena accennata (niente alone): `retract` (cancellazione antioraria fino alla
/// cartuccia schiacciata), poi con `piece` attivo `turn` (rotazione e centratura) ed `extend` (vertici che si alzano).
struct CartridgeMorph: View {
    /// Sfumatura dei pin che ruota CON i pin: la stessa di `CartridgeMark.gold` (da sinistra a destra del riquadro)
    /// ma con la linea del gradiente trasformata come la cartuccia, così il colore dei pin non cambia ruotando.
    static func pinGradient(turn: CGFloat) -> LinearGradient {
        let t = PieceGeometry.transform(turn: turn)
        func unit(_ x: CGFloat) -> UnitPoint {
            let p = CGPoint(x: x, y: 690).applying(t)
            return UnitPoint(x: 0.5 + (p.x - 499.5) / 660, y: 0.5 + (p.y - 499.5) / 660)
        }
        return LinearGradient(colors: [Color(hex: 0xF8DC7A), Color(hex: 0xC4941C)],
                              startPoint: unit(499.5 - 330), endPoint: unit(499.5 + 330))
    }

    var body1: Color
    var body2: Color
    var retract: CGFloat
    var piece: Bool
    var turn: CGFloat
    var extend: CGFloat

    var body: some View {
        // Sfumatura sull'intero riquadro: identica prima e dopo il passaggio alla forma unica (niente stacchi).
        let fill = LinearGradient(colors: [body1, body2], startPoint: .top, endPoint: .bottom)
        ZStack {
            if piece {
                CartridgePiece(turn: turn, extend: extend).fill(fill)
                RotatingPins(turn: turn)
            } else {
                // Nessuna maschera: è il tracciato stesso della C che si accorcia, punto dopo punto, lungo i suoi bordi.
                ZStack {
                    ErasingCartridge(progress: retract).fill(fill)
                    CartridgeContacts().fill(Self.pinGradient(turn: 0))
                    // I tasti colorati spariscono quando il bordo che si ritira li supera.
                    CartridgeButtons().mask { ErasingCartridge(progress: retract) }
                }
            }
        }
        .shadow(color: .black.opacity(0.14), radius: 3, y: 2)   // appena accennata: niente alone in movimento
    }
}

/// Pin della cartuccia con sfumatura che ruota insieme a loro (interpolata fotogramma per fotogramma).
struct RotatingPins: View, @preconcurrency Animatable {
    var turn: CGFloat
    var animatableData: CGFloat {
        get { turn }
        set { turn = newValue }
    }
    var body: some View {
        CartridgePieceContacts(turn: turn).fill(CartridgeMorph.pinGradient(turn: turn))
    }
}


/// La C del logo che si «cancella» seguendo il suo stesso tracciato (Design/Logo.svg): il contorno è diviso in due bordi
/// che partono dalla punta in alto a destra — esterno (sopra, a sinistra con la tacca, sotto) e interno (l'occhiello) —
/// e i loro punti spariscono uno dopo l'altro, in senso antiorario, fino a lasciare il blocco dei contatti (la cartuccia
/// schiacciata). Con `progress` 0 il disegno è identico all'originale.
struct ErasingCartridge: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    enum Seg { case line(CGPoint), curve(CGPoint, CGPoint, CGPoint) }
    static func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Punti fitti (ogni ~1,5 unità del disegno) lungo una sequenza di segmenti.
    static func sample(from start: CGPoint, _ segs: [Seg]) -> [CGPoint] {
        var out = [start]
        var cur = start
        for seg in segs {
            switch seg {
            case .line(let q):
                let n = max(1, Int(hypot(q.x - cur.x, q.y - cur.y) / 1.5))
                for i in 1...n {
                    let t = CGFloat(i) / CGFloat(n)
                    out.append(CGPoint(x: cur.x + (q.x - cur.x) * t, y: cur.y + (q.y - cur.y) * t))
                }
                cur = q
            case .curve(let q, let c1, let c2):
                let approx = hypot(c1.x - cur.x, c1.y - cur.y) + hypot(c2.x - c1.x, c2.y - c1.y) + hypot(q.x - c2.x, q.y - c2.y)
                let n = max(2, Int(approx / 1.5))
                for i in 1...n {
                    let t = CGFloat(i) / CGFloat(n), u = 1 - t
                    let x = u*u*u*cur.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*q.x
                    let y = u*u*u*cur.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*q.y
                    out.append(CGPoint(x: x, y: y))
                }
                cur = q
            }
        }
        return out
    }

    /// Bordo esterno: dalla punta (813,37; 432,20) fino al lato sinistro del blocco dei contatti (684,60; 820,60).
    static let outer: [CGPoint] = sample(from: P(813.37, 432.20), [
        .line(P(813.37, 309.01)),
        .curve(P(683.71, 179.35), P(813.37, 237.40), P(755.32, 179.35)),
        .line(P(186.63, 179.35)),
        .line(P(186.63, 378.67)),
        .curve(P(188.82, 378.70), P(187.37, 378.67), P(188.10, 378.67)),
        .curve(P(241.74, 433.54), P(218.36, 379.40), P(241.74, 404.00)),
        .line(P(241.74, 647.93)),
        .curve(P(414.41, 820.60), P(241.74, 743.29), P(319.05, 820.60)),
        .line(P(684.60, 820.60)),
    ])

    /// Bordo interno (l'occhiello della C): dalla punta (685,12; 432,20) fino al blocco (685,12; 560,63).
    static let inner: [CGPoint] = sample(from: P(685.12, 432.20), [
        .curve(P(561.45, 308.53), P(685.12, 363.90), P(629.75, 308.53)),
        .line(P(500.56, 308.53)),
        .curve(P(370.90, 438.19), P(428.95, 308.53), P(370.90, 366.58)),
        .line(P(370.90, 561.80)),
        .curve(P(500.56, 691.46), P(370.90, 633.41), P(428.95, 691.46)),
        .line(P(555.46, 691.46)),
        .curve(P(685.12, 560.63), P(627.07, 691.46), P(685.12, 632.24)),
    ])

    /// Il blocco dei contatti (resta sempre): dall'estremo del bordo esterno a quello del bordo interno.
    static let block: [CGPoint] = sample(from: P(684.60, 820.60), [
        .line(P(719.07, 820.53)),
        .curve(P(744.88, 820.60), P(727.66, 820.56), P(736.27, 820.59)),
        .line(P(760.58, 820.60)),
        .curve(P(781.80, 820.53), P(767.66, 820.60), P(774.74, 820.57)),
        .line(P(781.80, 797.72)),
        .line(P(813.17, 797.74)),
        .line(P(813.17, 600.43)),
        .line(P(748.69, 600.43)),
        .line(P(748.69, 571.49)),
        .curve(P(737.81, 560.61), P(748.69, 565.48), P(743.82, 560.61)),
        .line(P(685.12, 560.63)),
    ])

    /// Linea centrale della C (dalla punta ai contatti): misura dell'avanzamento comune ai due bordi, così si consumano
    /// sempre alla stessa altezza e il taglio resta trasversale alla forma (non in diagonale).
    static let spine: [CGPoint] = sample(from: P(870, 305), [
        .line(P(306, 305)), .line(P(306, 600)),
        .curve(P(500, 690), P(306, 660), P(380, 690)),
        .line(P(720, 690)),
    ])

    /// Per ogni punto di un bordo: posizione (0…1) lungo la linea centrale, resa crescente.
    static func spineFractions(_ pts: [CGPoint]) -> [CGFloat] {
        let sp = spine
        var out: [CGFloat] = []
        var running: CGFloat = 0
        for q in pts {
            var best = 0, bestD = CGFloat.infinity
            for (k, s) in sp.enumerated() {
                let d = (s.x - q.x) * (s.x - q.x) + (s.y - q.y) * (s.y - q.y)
                if d < bestD { bestD = d; best = k }
            }
            running = max(running, CGFloat(best) / CGFloat(sp.count - 1))
            out.append(running)
        }
        return out
    }
    static let outerFrac = spineFractions(outer)
    static let innerFrac = spineFractions(inner)

    static func cutIndex(_ fr: [CGFloat], _ t: CGFloat) -> Int {
        var lo = 0, hi = fr.count - 1
        while lo < hi { let m = (lo + hi) / 2; if fr[m] < t { lo = m + 1 } else { hi = m } }
        return lo
    }

    func path(in rect: CGRect) -> Path {
        if progress <= 0.0005 { return CartridgeShape().path(in: rect) }   // a riposo: il tracciato originale, identico
        let t = min(max(progress, 0), 1)
        let o = Self.outer, i = Self.inner
        let oi = t >= 1 ? o.count - 1 : Self.cutIndex(Self.outerFrac, t)
        let ii = t >= 1 ? i.count - 1 : Self.cutIndex(Self.innerFrac, t)
        var p = Path()
        // Bordo esterno rimasto → blocco dei contatti → bordo interno rimasto (al contrario) → chiusura sul punto di partenza.
        p.move(to: o[oi])
        for k in (oi + 1)..<o.count { p.addLine(to: o[k]) }
        for q in Self.block.dropFirst() { p.addLine(to: q) }
        for k in stride(from: i.count - 2, through: ii, by: -1) { p.addLine(to: i[k]) }
        p.closeSubpath()
        return p.applying(CartridgeShape.fit(rect))
    }
}
