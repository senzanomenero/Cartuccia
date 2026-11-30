import SwiftUI
import AppKit

/// Iconografia degli strumenti come CleanMyMac: NIENTE riquadri. Un disegno libero (simbolo pieno sfumato con
/// rilievo) e un piccolo distintivo tondo in basso a destra che racconta cosa c'è dentro.
struct ToolStyle {
    let symbol: String
    let top: Color
    let bottom: Color
    var badge: String? = nil
    var badgeTop: Color = .white
    var badgeBottom: Color = .gray
    let title: String

    /// Pulizia: nello stile delle icone dell'app (Memoria interna, Cartella ROM): riquadro indaco del logo e disegno
    /// nei bianchi della C. Le icone delle sezioni, dentro lo strumento, restano libere e colorate.
    static var cleanup: ToolStyle { ToolStyle(symbol: "logo:", top: Color(hex: 0xF5F4EF), bottom: Color(hex: 0x8A80D8), title: L("Pulizia")) }

    /// Una per sezione della Pulizia (stesso id dei gruppi).
    static func section(_ id: String) -> ToolStyle {
        switch id {
        // Sezioni della Salute, stessa veste di quelle della Pulizia
        case "h-integrity": return .init(symbol: "checkmark.shield.fill", top: Color(hex: 0x5FD38E), bottom: Color(hex: 0x009640), title: L("Integrità"))
        case "h-bios":      return .init(symbol: "memorychip.fill", top: Color(hex: 0xFFE45C), bottom: Color(hex: 0xF3C704), title: "BIOS")
        case "h-emu":       return .init(symbol: "gamecontroller.fill", top: Color(hex: 0x5AA8E6), bottom: Color(hex: 0x005B9A), title: L("Emulatori"))
        case "h-folders":   return .init(symbol: "folder.fill", top: Color(hex: 0xFF6B78), bottom: Color(hex: 0xE4001B), title: L("Cartelle e formati"))
        case "h-extras":    return .init(symbol: "square.stack.3d.up.fill", top: Color(hex: 0xFFD99A), bottom: Color(hex: 0xC9781E), title: L("Update e DLC"))
        case "h-discs":     return .init(symbol: "opticaldisc.fill", top: Color(hex: 0xD3C4FF), bottom: Color(hex: 0x7552E8), title: L("Più dischi"))
        case "h-ra":        return .init(symbol: "trophy.fill", top: Color(hex: 0xFFE27A), bottom: Color(hex: 0xD99A00), title: L("Obiettivi"))
        case "h-covers":    return .init(symbol: "photo.fill", top: Color(hex: 0x9EDCFF), bottom: Color(hex: 0x2B6FE0), title: L("Copertine"))
        case "cache":   // file temporanei: orologio che gira
            return .init(symbol: "clock.arrow.2.circlepath", top: Color(hex: 0x5FD38E), bottom: Color(hex: 0x009640),
                         badge: "app.fill", badgeTop: Color(hex: 0x8FD3FF), badgeBottom: Color(hex: 0x2B6FE0), title: L("Cache"))
        case "shader":
            return .init(symbol: "cube.fill", top: Color(hex: 0x5AA8E6), bottom: Color(hex: 0x005B9A),
                         badge: "paintbrush.pointed.fill", badgeTop: Color(hex: 0xFFB3D1), badgeBottom: Color(hex: 0xE0457B), title: L("Shader"))
        case "apk":
            return .init(symbol: "shippingbox.fill", top: Color(hex: 0xFFD99A), bottom: Color(hex: 0xC9781E),
                         badge: "arrow.down", badgeTop: Color(hex: 0x8CF2B4), badgeBottom: Color(hex: 0x14A35B), title: L("Installazioni"))
        case "media":
            return .init(symbol: "photo.fill", top: Color(hex: 0x9EDCFF), bottom: Color(hex: 0x2B6FE0),
                         badge: "questionmark", badgeTop: Color(hex: 0xFFE27A), badgeBottom: Color(hex: 0xF08A1C), title: L("Immagini"))
        case "switch":
            return .init(symbol: "key.fill", top: Color(hex: 0xFFE45C), bottom: Color(hex: 0xF3C704),
                         badge: "gamecontroller.fill", badgeTop: Color(hex: 0xFF8E8E), badgeBottom: Color(hex: 0xD21F3C), title: L("Switch"))
        case "left":
            return .init(symbol: "trash.fill", top: Color(hex: 0xC9D3E8), bottom: Color(hex: 0x5D6B8F),
                         badge: "app.dashed", badgeTop: Color(hex: 0xFF8E8E), badgeBottom: Color(hex: 0xD21F3C), title: L("Resti di app"))
        case "unplayed":
            return .init(symbol: "gamecontroller.fill", top: Color(hex: 0xD3C4FF), bottom: Color(hex: 0x7552E8),
                         badge: "moon.zzz.fill", badgeTop: Color(hex: 0xFFE27A), badgeBottom: Color(hex: 0xD99A00), title: L("Mai giocati"))
        case "dup":
            return .init(symbol: "doc.on.doc.fill", top: Color(hex: 0xFFC2A6), bottom: Color(hex: 0xE0607B),
                         badge: "equal", badgeTop: Color(hex: 0xD3C4FF), badgeBottom: Color(hex: 0x7552E8), title: L("Doppioni"))
        case "chd":     // ISO → CHD: il disco che si comprime
            return .init(symbol: "opticaldisc.fill", top: Color(hex: 0x7FE3D4), bottom: Color(hex: 0x0E8C86),
                         badge: "arrow.down.right.and.arrow.up.left", badgeTop: Color(hex: 0xD3C4FF), badgeBottom: Color(hex: 0x7552E8), title: L("Comprimi in CHD"))
        case "big":     // file pesanti: il documento sulla bilancia
            return .init(symbol: "doc.fill", top: Color(hex: 0xFF6B78), bottom: Color(hex: 0xE4001B),
                         badge: "scalemass.fill", badgeTop: Color(hex: 0xFFE27A), badgeBottom: Color(hex: 0xD99A00), title: L("Grandi e obsoleti"))
        default:
            return .init(symbol: "sparkles", top: .gray, bottom: .black, title: id)
        }
    }

    var gradient: LinearGradient { LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom) }
}

/// Icona libera (niente riquadro, niente distintivi): simbolo pieno sfumato con un filo di luce in alto e ombra morbida.
struct ToolIcon: View {
    let style: ToolStyle
    var size: CGFloat = 44
    var dimmed = false

    var body: some View {
        Group {
            if style.symbol == "logo:" {
                CleanupLogo()
            } else if style.symbol.hasPrefix("tile:") {
                SidebarTileIcon(symbol: String(style.symbol.dropFirst(5)), tiled: true)
            } else {
                ZStack {
                    Image(systemName: style.symbol).resizable().scaledToFit().foregroundStyle(style.gradient)
                    Image(systemName: style.symbol).resizable().scaledToFit()
                        .foregroundStyle(LinearGradient(colors: [.white.opacity(0.55), .clear], startPoint: .top, endPoint: .center))
                        .blendMode(.screen)
                }
                .padding(size * 0.06)
            }
        }
        .frame(width: size, height: size)
        // Il logo della Pulizia ha già l'ombra corta comune ai loghi degli strumenti (come i Salvataggi): niente alone colorato.
        .shadow(color: style.symbol == "logo:" ? .clear : style.bottom.opacity(0.45), radius: size * 0.08, y: size * 0.05)
        .saturation(dimmed ? 0 : 1)
        .opacity(dimmed ? 0.35 : 1)
    }
}

// MARK: - Logo della Pulizia

/// Logo della Pulizia SENZA riquadro, nei bianchi della C con un filo di lavanda (come le icone dell'app).
/// Tre proposte da scegliere (chiave `cleanupLogo`): paletta (disegnata), pennello, scintilla.
struct CleanupLogo: View {
    enum Kind: String, CaseIterable { case paletta, pennello, scintilla }
    /// La scintilla. Le altre restano solo per l'anteprima.
    var kind: Kind = .scintilla

    /// Distanza tra il bordo del riquadro e il primo tratto visibile della scintilla (scintilla piccola in basso a sinistra).
    static func inset(_ size: CGFloat) -> CGFloat { size * 0.5 - size * 0.32 - size * 0.15 / 2 }

    static let whites = LinearGradient(colors: [Color(hex: 0xF5F4EF), Color(hex: 0xC9C3E6)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            Group {
                switch kind {
                case .paletta: Dustpan(s: s)
                case .pennello:
                    Image(systemName: "paintbrush.pointed.fill").resizable().scaledToFit()
                        .foregroundStyle(Self.whites).padding(s * 0.1)
                        .overlay(alignment: .topTrailing) { glint(s * 0.26).offset(x: -s * 0.02, y: s * 0.02) }
                case .scintilla:
                    // Nel set dei Salvataggi: stessa forma, ma crema piatta come le frecce, niente alone
                    // né bagliori; solo l'ombra corta comune ai loghi degli strumenti.
                    ZStack {
                        // scintilla disegnata, più piena del simbolo di sistema (come lo spessore delle frecce)
                        FatSparkle().fill(SavesLogo.cream).padding(s * 0.13)
                        glint(s * 0.24).offset(x: s * 0.3, y: -s * 0.3)
                        glint(s * 0.15).offset(x: -s * 0.32, y: s * 0.28)
                    }
                    .shadow(color: .black.opacity(0.3), radius: s * 0.03, y: s * 0.02)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    func glint(_ d: CGFloat) -> some View {
        FatSparkle().fill(SavesLogo.cream).frame(width: d, height: d)
    }

    /// Paletta disegnata: pala larga con bordo, manico che sale indietro, tre briciole che entrano.
    struct Dustpan: View {
        let s: CGFloat
        var body: some View {
            ZStack {
                // manico
                Capsule().fill(CleanupLogo.whites).frame(width: s * 0.12, height: s * 0.42)
                    .rotationEffect(.degrees(-38)).offset(x: s * 0.2, y: -s * 0.24)
                // pala
                PanShape().fill(CleanupLogo.whites)
                    .overlay(PanShape().stroke(Color(hex: 0x8A80D8).opacity(0.6), lineWidth: s * 0.02))
                    .frame(width: s * 0.78, height: s * 0.46).offset(y: s * 0.12)
                // briciole
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Color(hex: 0xB4ADDC)).frame(width: s * (0.07 - CGFloat(i) * 0.012))
                        .offset(x: -s * (0.42 + CGFloat(i) * 0.08), y: s * (0.26 - CGFloat(i) * 0.06))
                }
            }
            .rotationEffect(.degrees(-8))
        }
    }

    struct PanShape: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY))                         // bordo davanti, a terra
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX - r.width * 0.06, y: r.minY + r.height * 0.18))
            p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.22, y: r.minY + r.height * 0.05),
                           control: CGPoint(x: r.midX + r.width * 0.1, y: r.minY - r.height * 0.1))
            p.closeSubpath()
            return p
        }
    }
}

/// Stella a quattro punte con i lati incurvati verso l'interno ma «cicciotta» (punto di controllo lontano dal centro).
struct FatSparkle: Shape {
    var fat: CGFloat = 0.21      // via di mezzo tra il simbolo di sistema e la versione «cicciotta»
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), R = min(r.width, r.height) / 2, k = R * fat
        let tips = [CGPoint(x: c.x, y: c.y - R), CGPoint(x: c.x + R, y: c.y), CGPoint(x: c.x, y: c.y + R), CGPoint(x: c.x - R, y: c.y)]
        let ctrl = [CGPoint(x: c.x + k, y: c.y - k), CGPoint(x: c.x + k, y: c.y + k), CGPoint(x: c.x - k, y: c.y + k), CGPoint(x: c.x - k, y: c.y - k)]
        var p = Path()
        p.move(to: tips[0])
        for i in 0..<4 { p.addQuadCurve(to: tips[(i + 1) % 4], control: ctrl[i]) }
        p.closeSubpath()
        return p
    }
}

/// Icona delle schede nello stile dei loghi di Pulizia e Salvataggi: simbolo pieno e spesso, crema piatta, ombra corta,
/// niente cerchio colorato né bagliori (set coerente in Ayn Thor e Cartuccia).
struct CreamGlyph: View {
    let symbol: String
    var size: CGFloat = 34
    static let box: CGFloat = 0.74

    /// Variante piena del simbolo, se esiste.
    var filled: String {
        if symbol.hasSuffix(".fill") { return symbol }
        return NSImage(systemSymbolName: symbol + ".fill", accessibilityDescription: nil) != nil ? symbol + ".fill" : symbol
    }

    var body: some View {
        // Stesso ingombro per tutte (lato maggiore = 74% del riquadro, come la scintilla e le frecce): con la sola
        // dimensione del carattere i simboli venivano di misure diverse.
        Image(systemName: filled)
            .resizable().scaledToFit()
            .fontWeight(.bold)
            .foregroundStyle(SavesLogo.cream)
            // i simboli larghi (Wi‑Fi, barra dei menu) possono allargarsi fino al 92%: a parità di altezza massima
            // sembravano più piccoli degli altri.
            .frame(width: size * 0.92, height: size * Self.box)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.3), radius: size * 0.03, y: size * 0.02)
    }
}

// MARK: - Logo dei Salvataggi (proposte)

/// Logo dei Salvataggi: frecce disegnate (non il simbolo di sistema), composte come la scintilla della Pulizia ma
/// SENZA bagliori: tre elementi con un loro ruolo. Bianchi della C per il Thor, lavanda per il Mac.
struct SavesLogo: View {
    enum Kind: String, CaseIterable {
        case sobria, sobriaAccento, soloFrecce, soloFrecceAccento, tuaCartuccia, tuaCartucciaGrande
        var label: String {
            switch self {
            case .sobria: return L("Sobria")
            case .sobriaAccento: return L("Sobria, punta lavanda")
            case .soloFrecce: return L("Solo frecce")
            case .soloFrecceAccento: return L("Solo frecce, punta lavanda")
            case .tuaCartuccia: return L("Con la tua cartuccia")
            case .tuaCartucciaGrande: return L("La tua cartuccia, frecce sottili")
            }
        }
    }
    /// «Solo frecce».
    var kind: Kind = .soloFrecce

    static let cream = LinearGradient(colors: [Color(hex: 0xF5F4EF), Color(hex: 0xD3D0C6)], startPoint: .top, endPoint: .bottom)
    static let lilac = LinearGradient(colors: [Color(hex: 0xC9C3F2), Color(hex: 0x8A80D8)], startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                switch kind {
                case .sobria:
                    // un solo colore, frecce più sottili: niente effetto «doppio»
                    arrows(width: 0.085, radius: 0.36, accent: false)
                    MiniCartridge().frame(width: s * 0.28, height: s * 0.32)
                case .sobriaAccento:
                    arrows(width: 0.085, radius: 0.36, accent: true)
                    MiniCartridge().frame(width: s * 0.28, height: s * 0.32)
                case .soloFrecce:
                    // in piccolo le frecce si perdevano: più spesse quanto più il logo è piccolo
                    arrows(width: s < 30 ? 0.17 : s < 60 ? 0.14 : 0.105, radius: s < 60 ? 0.3 : 0.32, accent: false)
                case .soloFrecceAccento:
                    arrows(width: 0.11, radius: 0.32, accent: true)
                case .tuaCartuccia:
                    arrows(width: 0.085, radius: 0.37, accent: false)
                    FinalCartridge().frame(width: s * 0.36, height: s * 0.36)
                case .tuaCartucciaGrande:
                    arrows(width: 0.06, radius: 0.42, accent: false)
                    FinalCartridge().frame(width: s * 0.5, height: s * 0.5)
                }
            }
            .shadow(color: .black.opacity(0.3), radius: s * 0.03, y: s * 0.02)
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    /// Due frecce che si inseguono nello stesso colore; con `accent` solo le punte in lavanda (Thor ⇄ Mac, discreto).
    @ViewBuilder func arrows(width: CGFloat, radius: CGFloat, accent: Bool) -> some View {
        ArcArrow(start: 200, end: 330, width: width, radius: radius).fill(Self.cream)
        ArcArrow(start: 20, end: 150, width: width, radius: radius).fill(Self.cream)
        if accent {
            ArcArrow(start: 312, end: 330, width: width, radius: radius).fill(Self.lilac)
            ArcArrow(start: 132, end: 150, width: width, radius: radius).fill(Self.lilac)
        }
    }

    /// Arco spesso con la punta: angoli in gradi (0 = destra, senso orario), raggio e spessore in frazioni del lato.
    struct ArcArrow: Shape {
        let start: Double, end: Double
        var width: CGFloat = 0.12
        var radius: CGFloat = 0.34
        func path(in r: CGRect) -> Path {
            let s = min(r.width, r.height), c = CGPoint(x: r.midX, y: r.midY)
            let R = s * radius, w = s * width
            let clockwise = end > start
            // punta lunga e larga in proporzione allo spessore (in piccolo restava un accenno)
            let head = max(14, Double(width) * 150)
            let a0 = Angle.degrees(start), a1 = Angle.degrees(end - (clockwise ? head : -head))
            var p = Path()
            p.addArc(center: c, radius: R + w / 2, startAngle: a0, endAngle: a1, clockwise: !clockwise)
            p.addArc(center: c, radius: R - w / 2, startAngle: a1, endAngle: a0, clockwise: clockwise)
            p.closeSubpath()
            // punta: triangolo tangente all'arco
            let ae = Angle.degrees(end).radians, ab = a1.radians
            func pt(_ rad: CGFloat, _ ang: Double) -> CGPoint { CGPoint(x: c.x + rad * cos(ang), y: c.y + rad * sin(ang)) }
            var t = Path()
            t.move(to: pt(R + w * 1.15, ab))
            t.addLine(to: pt(R, ae))
            t.addLine(to: pt(R - w * 1.15, ab))
            t.closeSubpath()
            p.addPath(t)
            return p
        }
    }

    /// Cartuccia piccola nei bianchi della C con i contatti dorati (come la Cartella ROM).
    struct MiniCartridge: View {
        var body: some View {
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack(alignment: .bottom) {
                    UnevenRoundedRectangle(topLeadingRadius: w * 0.12, bottomLeadingRadius: w * 0.12,
                                           bottomTrailingRadius: w * 0.12, topTrailingRadius: w * 0.38, style: .continuous)
                        .fill(SavesLogo.cream)
                    RoundedRectangle(cornerRadius: w * 0.06).fill(Color(hex: 0x5C5294))
                        .frame(width: w * 0.62, height: h * 0.34).offset(y: -h * 0.36)
                    HStack(spacing: w * 0.07) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 1).fill(Color(hex: 0xE2B33C)).frame(width: w * 0.1, height: h * 0.16)
                        }
                    }
                    .padding(.bottom, h * 0.07)
                }
            }
        }
    }
}

// MARK: - Thor con il minigioco dei rifiuti

/// Stato del minigioco: rifiuti (file) che cadono sullo schermo del Thor e un cestino che li raccoglie.
/// Gioca da solo; passando col mouse sullo schermo il cestino segue il puntatore (si può giocare davvero).
/// `emptying`: durante la pulizia il cestino si rovescia e lascia cadere quello che ha raccolto.
@MainActor final class TrashGame: ObservableObject {
    struct Junk: Identifiable { let id = UUID(); var x: CGFloat; var y: CGFloat; var vx: CGFloat; var vy: CGFloat; let kind: Int; var spin: Double }
    struct Pop: Identifiable { let id = UUID(); let x: CGFloat; var y: CGFloat; var life: Double }

    @Published var junk: [Junk] = []
    @Published var pops: [Pop] = []
    @Published var binX: CGFloat = 0.5
    @Published var binY: CGFloat = 0.84
    @Published var binTilt: Double = 0
    @Published var caught = 0
    var pointer: CGFloat?
    var emptying = false
    private var last: Date?
    private var spawn: Double = 0
    private var t: Double = 0

    static let kinds = ["doc.fill", "photo.fill", "shippingbox.fill", "trash.fill", "cube.fill", "key.fill"]

    func tick(_ now: Date) {
        let dt = min(0.05, last.map { now.timeIntervalSince($0) } ?? 0.016)
        last = now
        t += dt
        spawn -= dt
        if emptying {
            // il cestino sale al centro, si rovescia e scuote fuori i rifiuti, che cadono per gravità
            binX += (0.5 - binX) * min(1, CGFloat(dt) * 5)
            binY += (0.3 - binY) * min(1, CGFloat(dt) * 5)
            binTilt += (165 + 8 * sin(t * 14) - binTilt) * min(1, dt * 6)
            if spawn <= 0, binTilt > 120 {
                spawn = Double.random(in: 0.06...0.14)
                junk.append(Junk(x: binX + .random(in: -0.04...0.04), y: binY + 0.06, vx: .random(in: -0.25...0.25),
                                 vy: .random(in: -0.1...0.15), kind: Int.random(in: 0..<Self.kinds.count), spin: .random(in: -1...1)))
                if caught > 0 { caught -= 1 }
            }
            junk = junk.compactMap { j in
                var j = j
                j.vy += CGFloat(dt) * 1.6
                j.x += j.vx * CGFloat(dt); j.y += j.vy * CGFloat(dt); j.spin += dt * 5
                return j.y < 1.15 ? j : nil
            }
        } else {
            if spawn <= 0 {
                spawn = Double.random(in: 0.35...0.7)
                junk.append(Junk(x: .random(in: 0.08...0.92), y: -0.1, vx: 0, vy: .random(in: 0.35...0.55),
                                 kind: Int.random(in: 0..<Self.kinds.count), spin: .random(in: -1...1)))
            }
            binY += (0.84 - binY) * min(1, CGFloat(dt) * 6)
            binTilt += (0 - binTilt) * min(1, dt * 8)
            let target = pointer ?? junk.filter { $0.y < 0.86 }.max(by: { $0.y < $1.y })?.x ?? 0.5
            binX += (target - binX) * min(1, CGFloat(dt) * (pointer == nil ? 5 : 14))
            var keep: [Junk] = []
            for var j in junk {
                j.y += j.vy * CGFloat(dt)
                j.spin += dt * 2
                if j.y > 0.78 && j.y < 0.92 && abs(j.x - binX) < 0.1 {
                    caught += 1
                    pops.append(Pop(x: binX, y: 0.7, life: 1))
                    continue
                }
                if j.y < 1.1 { keep.append(j) }
            }
            junk = keep
        }
        pops = pops.compactMap { p in
            var p = p; p.life -= dt * 1.4; p.y -= CGFloat(dt) * 0.18
            return p.life > 0 ? p : nil
        }
    }
}

/// Ayn Thor disegnato come quello vero (a conchiglia): metà alta con lo schermo 16:9 e cornici sottili; metà bassa
/// con il secondo schermo quasi quadrato al centro, croce e levetta a sinistra, i quattro tasti e la levetta a destra.
struct ThorTrashGame: View {
    var width: CGFloat = 150
    var emptying = false
    @StateObject private var game = TrashGame()
    /// Colori della scocca come l'icona di Ayn Thor scelta in Impostazioni (stessa tavolozza di Scripts/logo_thor.py):
    /// solo colori, niente immagini da caricare.
    @ObservedObject private var thorIcon = ThorIconStore.shared

    struct Shell { let a: Color; let b: Color; let edge: Color; let ctrl: Color; let ctrlDark: Color; let bezel: Color }
    var shell: Shell {
        switch thorIcon.choice {
        case .thorWhite:  return Shell(a: Color(hex: 0xFBFBF8), b: Color(hex: 0xD6D7D1), edge: .white, ctrl: Color(hex: 0xF4F4F1), ctrlDark: Color(hex: 0xC4C5BF), bezel: Color(hex: 0x1A1A1F))
        case .thorBlack:  return Shell(a: Color(hex: 0x3A3C40), b: Color(hex: 0x16171A), edge: Color(hex: 0x6A6D73), ctrl: Color(hex: 0x2C2E33), ctrlDark: Color(hex: 0x0B0C0E), bezel: Color(hex: 0x0B0C0E))
        case .thorPurple: return Shell(a: Color(hex: 0x9B7FE6), b: Color(hex: 0x4B2C9E), edge: Color(hex: 0xD4C6FF), ctrl: Color(hex: 0x8C6FE0), ctrlDark: Color(hex: 0x4A2C9C), bezel: Color(hex: 0x1A1240))
        default:          return Shell(a: Color(hex: 0xE2DFD4), b: Color(hex: 0xAEAA9C), edge: Color(hex: 0xF6F4EC), ctrl: Color(hex: 0x4E4F55), ctrlDark: Color(hex: 0x1E1F23), bezel: Color(hex: 0x1A1A1F))
        }
    }

    var body: some View {
        let w = width
        let topH = w * 0.6, botH = w * 0.58
        let bezel = w * 0.035
        let sh = shell
        VStack(spacing: w * 0.012) {
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.06, style: .continuous)
                    .fill(LinearGradient(colors: [sh.a, sh.b], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: w * 0.06, style: .continuous).strokeBorder(sh.edge.opacity(0.6), lineWidth: 0.8)
                RoundedRectangle(cornerRadius: w * 0.035, style: .continuous).fill(sh.bezel)
                    .frame(width: w - bezel * 1.2, height: (w - bezel * 1.2) * 9 / 16 + bezel * 0.8)
                screen
                    .frame(width: w - bezel * 2, height: (w - bezel * 2) * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: w * 0.03, style: .continuous))
            }
            .frame(width: w, height: topH)
            // cerniera
            Capsule().fill(sh.ctrlDark).frame(width: w * 0.7, height: w * 0.025)
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.06, style: .continuous)
                    .fill(LinearGradient(colors: [sh.a, sh.b], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: w * 0.06, style: .continuous).strokeBorder(sh.edge.opacity(0.6), lineWidth: 0.8)
                // secondo schermo (3,9", quasi quadrato): il punteggio
                RoundedRectangle(cornerRadius: w * 0.02, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x3D367A), Color(hex: 0x120F30)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: w * 0.02, style: .continuous).strokeBorder(sh.bezel, lineWidth: bezel * 0.5))
                    .overlay(VStack(spacing: 0) {
                        Image(systemName: "trash.fill").font(.system(size: botH * 0.16)).foregroundStyle(ThorHome.green.opacity(0.85))
                        Text("\(game.caught)").font(.system(size: botH * 0.2, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(hex: 0xB4ADDC)).contentTransition(.numericText()).monospacedDigit()
                    })
                    .frame(width: botH * 0.86, height: botH * 0.76)
                // Comandi disegnati come nell'icona di Ayn Thor (logo_thor.py): incavi, tasti a sfera, croce con frecce.
                VStack(spacing: botH * 0.1) {
                    ThorStick(shell: sh).frame(width: botH * 0.26, height: botH * 0.26)
                    ThorDPad(shell: sh).frame(width: botH * 0.26, height: botH * 0.26)
                }
                .offset(x: -w * 0.36)
                VStack(spacing: botH * 0.1) {
                    ThorABXY().frame(width: botH * 0.27, height: botH * 0.27)
                    ThorStick(shell: sh).frame(width: botH * 0.26, height: botH * 0.26)
                }
                .offset(x: w * 0.36)
            }
            .frame(width: w, height: botH)
        }
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
        .onChange(of: emptying, initial: true) { _, e in game.emptying = e }
    }

    func stick(_ d: CGFloat, _ sh: Shell) -> some View {
        Circle().fill(RadialGradient(colors: [sh.ctrl, sh.ctrlDark], center: .init(x: 0.4, y: 0.35),
                                     startRadius: 0, endRadius: d * 0.6))
            .overlay(Circle().strokeBorder(.white.opacity(0.15)))
            .frame(width: d, height: d)
    }

    var screen: some View {
        TimelineView(.animation) { tl in
            GeometryReader { g in
                let W = g.size.width, H = g.size.height
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x2A2160), Color(hex: 0x120E2E)], startPoint: .top, endPoint: .bottom)
                    Rectangle().fill(Color(hex: 0x3B2F86).opacity(0.6)).frame(height: H * 0.08).position(x: W / 2, y: H * 0.96)
                    ForEach(game.junk) { j in
                        Image(systemName: TrashGame.kinds[j.kind])
                            .font(.system(size: H * 0.14, weight: .bold))
                            .foregroundStyle([ThorHome.blue, ThorHome.green, ThorHome.yellow, ThorHome.red, Color(hex: 0xB4ADDC), .white][j.kind % 6])
                            .rotationEffect(.radians(j.spin))
                            .position(x: j.x * W, y: j.y * H)
                    }
                    ForEach(game.pops) { p in
                        Text("+1").font(.system(size: H * 0.12, weight: .heavy, design: .rounded))
                            .foregroundStyle(ThorHome.yellow).opacity(p.life)
                            .position(x: p.x * W, y: p.y * H)
                    }
                    Image(systemName: "trash.fill")
                        .font(.system(size: H * 0.22, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: 0x8CF2B4), Color(hex: 0x14A35B)], startPoint: .top, endPoint: .bottom))
                        .shadow(color: ThorHome.green.opacity(0.6), radius: 4)
                        .rotationEffect(.degrees(game.binTilt))
                        .position(x: game.binX * W, y: game.binY * H)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): game.pointer = min(0.95, max(0.05, p.x / max(W, 1)))
                    case .ended: game.pointer = nil
                    }
                }
                .onChange(of: tl.date) { _, d in game.tick(d) }
            }
        }
    }
}

// MARK: - Comandi del Thor (come nell'icona di Ayn Thor)

/// Incavo nella scocca: ombra in alto, luce in basso.
private let wellGradient = LinearGradient(colors: [.black.opacity(0.35), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom)

/// I quattro tasti a sfera (blu in alto, rosso a destra, giallo in basso, verde a sinistra), nei colori dell'icona.
struct ThorABXY: View {
    static let balls: [(CGFloat, CGFloat, UInt32, UInt32)] = [
        (0, -1, 0x1A6EAB, 0x004F87), (1, 0, 0xEA2236, 0xC80018), (0, 1, 0xF6D02A, 0xDCB300), (-1, 0, 0x14A251, 0x008338),
    ]
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height), d = s * 0.33, off = s * 0.34
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    let b = Self.balls[i]
                    ZStack {
                        Circle().fill(wellGradient).frame(width: d * 1.25, height: d * 1.25)
                        Circle().fill(RadialGradient(colors: [Color(hex: b.2), Color(hex: b.3)], center: .init(x: 0.42, y: 0.38),
                                                     startRadius: 0, endRadius: d * 0.6))
                            .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: max(0.5, d * 0.06)))
                            .overlay(Ellipse().fill(.white.opacity(0.18)).frame(width: d * 0.5, height: d * 0.22).offset(y: -d * 0.22))
                            .frame(width: d, height: d)
                            .shadow(color: .black.opacity(0.3), radius: d * 0.05, y: d * 0.04)
                    }
                    .offset(x: b.0 * off, y: b.1 * off)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Croce direzionale: incavo, croce sfumata nei colori dei comandi, frecce incise e centro concavo.
struct ThorDPad: View {
    let shell: ThorTrashGame.Shell
    struct Cross: Shape {
        func path(in r: CGRect) -> Path {
            let s = min(r.width, r.height), a = s / 2, w = s * 0.34, c = CGPoint(x: r.midX, y: r.midY)
            var p = Path()
            p.addRoundedRect(in: CGRect(x: c.x - w / 2, y: c.y - a, width: w, height: s), cornerSize: CGSize(width: w * 0.2, height: w * 0.2))
            p.addRoundedRect(in: CGRect(x: c.x - a, y: c.y - w / 2, width: s, height: w), cornerSize: CGSize(width: w * 0.2, height: w * 0.2))
            return p
        }
    }
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Cross().fill(wellGradient).scaleEffect(1.14)
                Cross().fill(LinearGradient(colors: [shell.ctrl, shell.ctrlDark], startPoint: .top, endPoint: .bottom))
                    .overlay(Cross().stroke(.white.opacity(0.18), lineWidth: max(0.4, s * 0.02)))
                    .shadow(color: .black.opacity(0.3), radius: s * 0.03, y: s * 0.03)
                ForEach(0..<4, id: \.self) { i in
                    Image(systemName: "triangle.fill").font(.system(size: s * 0.11)).foregroundStyle(.black.opacity(0.35))
                        .offset(y: -s * 0.36).rotationEffect(.degrees(Double(i) * 90))
                }
                Circle().fill(RadialGradient(colors: [.black.opacity(0.3), .white.opacity(0.1)], center: .center, startRadius: 0, endRadius: s * 0.1))
                    .frame(width: s * 0.17, height: s * 0.17)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Levetta: incavo, base con bordo zigrinato accennato e cappuccio concavo.
struct ThorStick: View {
    let shell: ThorTrashGame.Shell
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Circle().fill(wellGradient)
                Circle().stroke(.white.opacity(0.3), lineWidth: max(0.4, s * 0.02)).offset(y: s * 0.02)
                Circle().fill(RadialGradient(colors: [shell.ctrl, shell.ctrlDark], center: .init(x: 0.4, y: 0.35), startRadius: 0, endRadius: s * 0.45))
                    .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: max(0.4, s * 0.02)))
                    .overlay(Circle().stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: s * 0.05, dash: [s * 0.03, s * 0.04])).padding(s * 0.04))
                    .frame(width: s * 0.75, height: s * 0.75)
                    .shadow(color: .black.opacity(0.35), radius: s * 0.04, y: s * 0.04)
                Circle().fill(RadialGradient(colors: [.black.opacity(0.28), .white.opacity(0.08)], center: .init(x: 0.5, y: 0.45), startRadius: 0, endRadius: s * 0.28))
                    .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: max(0.3, s * 0.015)))
                    .frame(width: s * 0.52, height: s * 0.52)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Ciambella della composizione: un arco per sezione nei colori delle icone, al centro il totale.
/// Ogni sezione ha il consigliato ACCESO e il resto TENUE (non scelto di
/// base, es. giochi mai giocati); le lunghezze seguono la radice quadrata dei GB, così i giochi pesano ma non
/// cancellano le cache.
struct CompositionDonut: View {
    struct Part: Hashable {
        let id: String
        let recommended: Int64
        let other: Int64
        var total: Int64 { recommended + other }
    }
    let parts: [Part]
    var lineWidth: CGFloat = 16
    var center: String
    var caption: String
    @State private var drawn = false

    /// Solo il consigliato (pannello della barra dei menu e chi non distingue).
    init(parts: [(id: String, size: Int64)], lineWidth: CGFloat = 16, center: String, caption: String) {
        self.parts = parts.map { Part(id: $0.id, recommended: $0.size, other: 0) }
        self.lineWidth = lineWidth; self.center = center; self.caption = caption
    }
    init(sections: [Part], lineWidth: CGFloat = 16, center: String, caption: String) {
        self.parts = sections; self.lineWidth = lineWidth; self.center = center; self.caption = caption
    }

    struct Arc: Identifiable {
        let id: String; let section: String; let lit: Bool; let from: Double; let to: Double
        /// Il tratto pieno si assottiglia verso il resto (solo dove confina con un tratto tenue).
        var taperStart = false, taperEnd = false
    }

    /// Prima i tratti consigliati (accesi), poi il resto (tenue). Le lunghezze seguono la radice dei GB; ai consigliati
    /// spetta almeno il 40% del cerchio, così una cache da 500 MB si vede accanto a 90 GB di giochi mai giocati.
    var arcs: [Arc] {
        let lit = parts.filter { $0.recommended > 0 }.map { ($0.id, sqrt(Double($0.recommended))) }
        let dim = parts.filter { $0.other > 0 }.map { ($0.id, sqrt(Double($0.other))) }
        let sl = lit.map(\.1).reduce(0, +), sd = dim.map(\.1).reduce(0, +)
        guard sl + sd > 0 else { return [] }
        let litShare = sd == 0 ? 1 : sl == 0 ? 0 : max(0.4, sl / (sl + sd))
        var a = 0.0, out: [Arc] = []
        for (i, (id, w)) in lit.enumerated() {
            let f = w / sl * litShare
            out.append(Arc(id: "l-" + id, section: id, lit: true, from: a, to: a + f,
                           taperStart: i == 0 && !dim.isEmpty, taperEnd: i == lit.count - 1 && !dim.isEmpty))
            a += f
        }
        for (id, w) in dim { let f = w / sd * (1 - litShare); out.append(Arc(id: "d-" + id, section: id, lit: false, from: a, to: a + f)); a += f }
        return out
    }

    /// Tratto pieno complessivo (se c'è anche del resto sottile): la mezzaluna si stende su tutto.
    var litSwell: ClosedRange<Double>? {
        let l = arcs.filter(\.lit), d = arcs.filter { !$0.lit }
        guard let a = l.first, let b = l.last, !d.isEmpty else { return nil }
        return a.from...b.to
    }

    var body: some View {
        // Una sola figura centrata sul binario: il resto è più sottile e lascia vedere
        // il binario sotto da entrambi i lati (effetto trasparenza); il tratto pieno si raccorda al resto assottigliandosi a poco a poco.
        // Estremità piatte che combaciano, nessun tratto sopra l'altro.
        let thin = lineWidth * 0.42
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(.white.opacity(0.07), lineWidth: lineWidth)
            ZStack {
                ForEach(arcs) { a in
                    let style = ToolStyle.section(a.section)
                    TaperedArc(from: a.from, to: a.to, full: a.lit ? lineWidth : thin, thin: thin,
                               swell: a.lit ? litSwell : nil, track: lineWidth)
                        .fill(a.lit ? AnyShapeStyle(style.gradient) : AnyShapeStyle(style.bottom.opacity(0.42)))
                }
            }
            .mask(
                Circle().inset(by: lineWidth / 2).trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(.white, style: StrokeStyle(lineWidth: lineWidth + 2, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            )
            VStack(spacing: 0) {
                Text(center).font(.system(size: lineWidth * 1.45, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(caption).font(.caption2).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, lineWidth * 1.6)
        }
        .onAppear { withAnimation(.smooth(duration: 0.9)) { drawn = true } }
    }
}

/// Tratto di corona circolare CENTRATO sulla linea mediana del binario: lo spessore può calare dolcemente alle
/// estremità (da `full` a `thin`, curva smoothstep) e i due bordi convergono insieme verso il centro (
/// il resto sottile lascia vedere il binario da entrambi i lati).
struct TaperedArc: Shape {
    let from: Double, to: Double
    let full: CGFloat, thin: CGFloat
    var taperStart = false, taperEnd = false
    /// Mezzaluna: TUTTO il tratto pieno (anche fatto di più sezioni) è un'unica onda di spessore che
    /// parte sottile, si gonfia al centro e torna sottile, senza parti dritte — «un anello che si restringe».
    var swell: ClosedRange<Double>? = nil
    /// Spessore del binario: la linea mediana sta a metà di questo dal bordo del riquadro.
    var track: CGFloat

    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), mid = min(r.width, r.height) / 2 - track / 2
        let len = to - from
        guard len > 0 else { return Path() }
        // Raccordo LUNGO e morbido («come un anello che si restringe»): fino a 0,16 giri, metà del tratto
        // al massimo, curva smootherstep (parte e arriva senza scalini).
        let taper = min(0.16, len * 0.5)
        func width(_ t: Double) -> CGFloat {
            if let sw = swell, sw.upperBound > sw.lowerBound {
                let u = min(max((t - sw.lowerBound) / (sw.upperBound - sw.lowerBound), 0), 1)
                return thin + (full - thin) * CGFloat(pow(sin(.pi * u), 1.3))
            }
            var k = 1.0
            func ease(_ x: Double) -> Double { let x = min(max(x, 0), 1); return x * x * x * (x * (x * 6 - 15) + 10) }
            if taperStart { k = min(k, ease((t - from) / taper)) }
            if taperEnd { k = min(k, ease((to - t) / taper)) }
            return thin + (full - thin) * CGFloat(k)
        }
        func pt(_ t: Double, _ rad: CGFloat) -> CGPoint {
            let a = t * 2 * .pi - .pi / 2
            return CGPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a)))
        }
        let n = max(8, Int(len * 360))
        var p = Path()
        p.move(to: pt(from, mid + width(from) / 2))
        for i in 1...n { let t = from + len * Double(i) / Double(n); p.addLine(to: pt(t, mid + width(t) / 2)) }
        for i in stride(from: n, through: 0, by: -1) {
            let t = from + len * Double(i) / Double(n)
            p.addLine(to: pt(t, mid - width(t) / 2))
        }
        p.closeSubpath()
        return p
    }
}

/// Le sezioni della Pulizia una dopo l'altra: spente da fare, quella in corso che pulsa, le finite accese.
struct ScanSteps: View {
    let index: Int
    var size: CGFloat = 22
    /// Distribuite su tutta la larghezza disponibile.
    var spread = false
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: spread ? 0 : 7) {
                ForEach(Array(CleanupModel.stepIDs.enumerated()), id: \.offset) { i, id in
                    if spread && i > 0 { Spacer(minLength: 3) }
                    ToolIcon(style: .section(id), size: size, dimmed: i > index)
                        .scaleEffect(i == index ? 1.12 + 0.06 * sin(t * 6) : 1)
                        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: index)
                }
            }
        }
    }
}

/// Barra della composizione: un tratto per sezione, lungo quanto lo spazio che occupa.
struct CompositionBar: View {
    let parts: [(id: String, size: Int64)]
    var height: CGFloat = 10
    var body: some View {
        let total = max(1, parts.map(\.size).reduce(0, +))
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(parts, id: \.id) { p in
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(ToolStyle.section(p.id).gradient)
                        .frame(width: max(height, (g.size.width - CGFloat(parts.count - 1) * 2) * CGFloat(p.size) / CGFloat(total)))
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
    }
}
