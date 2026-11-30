import SwiftUI
import AppKit

/// Logo della Salute nel set di Pulizia e Salvataggi: un semplice cuore crema pieno, ombra corta.
struct HealthLogo: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            HeartShape().fill(SavesLogo.cream)
                .padding(s * 0.12)
                .shadow(color: .black.opacity(0.3), radius: s * 0.03, y: s * 0.02)
                .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Cuore pieno, proporzioni morbide.
struct HeartShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, x = r.minX, y = r.minY
        var p = Path()
        p.move(to: CGPoint(x: x + w * 0.5, y: y + h * 0.96))
        p.addCurve(to: CGPoint(x: x, y: y + h * 0.32), control1: CGPoint(x: x + w * 0.18, y: y + h * 0.74), control2: CGPoint(x: x, y: y + h * 0.56))
        p.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h * 0.16), control1: CGPoint(x: x, y: y + h * 0.02), control2: CGPoint(x: x + w * 0.38, y: y - h * 0.02))
        p.addCurve(to: CGPoint(x: x + w, y: y + h * 0.32), control1: CGPoint(x: x + w * 0.62, y: y - h * 0.02), control2: CGPoint(x: x + w, y: y + h * 0.02))
        p.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h * 0.96), control1: CGPoint(x: x + w, y: y + h * 0.56), control2: CGPoint(x: x + w * 0.82, y: y + h * 0.74))
        p.closeSubpath()
        return p
    }
}

/// Linea del battito: piatta, piccola onda P, picco QRS, onda T (ripetuta `peaks` volte nella larghezza).
struct PulseLine: Shape {
    var peaks = 1
    var phase: CGFloat = 0          // 0…1: scorrimento orizzontale (per l'animazione)
    var animatableData: CGFloat { get { phase } set { phase = newValue } }

    static func beat(_ t: CGFloat) -> CGFloat {      // t 0…1 dentro un battito → altezza −1…1
        switch t {
        case 0.18..<0.26: return -0.18 * sin((t - 0.18) / 0.08 * .pi)          // P
        case 0.34..<0.38: return 0.25 * (t - 0.34) / 0.04                       // Q
        case 0.38..<0.43: return 0.25 - 1.25 * (t - 0.38) / 0.05               // R su
        case 0.43..<0.48: return -1 + 1.4 * (t - 0.43) / 0.05                  // R giù / S
        case 0.48..<0.52: return 0.4 - 0.4 * (t - 0.48) / 0.04
        case 0.62..<0.76: return -0.3 * sin((t - 0.62) / 0.14 * .pi)            // T
        default: return 0
        }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = 160
        for i in 0...n {
            let u = CGFloat(i) / CGFloat(n)
            var t = (u * CGFloat(peaks) + phase).truncatingRemainder(dividingBy: 1)
            if t < 0 { t += 1 }
            let pt = CGPoint(x: r.minX + u * r.width, y: r.midY + Self.beat(t) * r.height / 2)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// Minigioco durante il controllo: la linea del battito scorre, un omino salta i picchi; se ci sbatte
/// contro perde e il punteggio riparte. Gioca da solo (ogni tanto sbaglia); col mouse sopra il clic lo fa saltare.
@MainActor final class RunnerGame: ObservableObject {
    @Published var phase: CGFloat = 0          // scorrimento della linea (battiti)
    @Published var jump: CGFloat = 0           // altezza dell'omino (0 = a terra, 1 = metà altezza)
    @Published var score = 0
    @Published var best = 0
    @Published var crashed: Double = 0         // >0: game over in corso (secondi rimasti)
    @Published var deathY: CGFloat = 0         // spostamento verticale durante la morte (frazione dell'altezza)
    private var deathV: CGFloat = 0
    static let deathTime = 1.6
    var manual = false
    private var vy: CGFloat = 0
    private var last: Date?
    private var decidedBeat = -1
    private var willJump = true
    private var clearedBeat = -1
    static let peaks: CGFloat = 3, runnerX: CGFloat = 0.12, speed: CGFloat = 0.55   // battiti al secondo

    /// Punto del battito sotto l'omino (0…1) e numero del battito.
    func beatAtRunner() -> (t: CGFloat, n: Int) {
        let u = Self.runnerX * Self.peaks + phase
        return (u.truncatingRemainder(dividingBy: 1), Int(floor(u)))
    }

    func tap() { if jump <= 0.001 && crashed <= 0 { vy = 5.6; sound("jump", 0.22) } }

    // MARK: attesa (prima del controllo): ferma su un tratto PIATTO della linea, piccoli gesti a caso
    @Published var idleFace = "normal"
    @Published var idlePose = "stand"
    private var idleUntil = Date.distantPast
    private var nextIdle = Date().addingTimeInterval(1.5)
    /// Fase della linea con il personaggio su un tratto piatto (t ≈ 0,08 del battito: niente picchi sotto i piedi).
    static let flatPhase: CGFloat = 0.08 - runnerX * peaks
    var hovering = false

    func idleTick(_ now: Date) {
        let dt = CGFloat(min(0.05, last.map { now.timeIntervalSince($0) } ?? 0))
        last = now
        phase = Self.flatPhase
        // saltello: stessa fisica del gioco, più basso
        if jump > 0 || vy > 0 {
            jump += vy * dt; vy -= 15 * dt
            if jump <= 0 { jump = 0; vy = 0; if idlePose == "hop" { idlePose = "stand" } }
        }
        if idlePose == "wave1" || idlePose == "wave2" {     // la mano va su e giù
            idlePose = Int(now.timeIntervalSinceReferenceDate * 5) % 2 == 0 ? "wave1" : "wave2"
        }
        if now > idleUntil, idleFace != "normal" || (idlePose != "stand" && idlePose != "hop") {
            idleFace = "normal"; idlePose = "stand"
        }
        if hovering && idleFace == "normal" && idlePose == "stand" { idleFace = "happy" }   // col mouse sopra sorride
        guard now > nextIdle, jump <= 0.001 else { return }
        let r = Double.random(in: 0...1)
        var dur = 1.0
        switch r {
        case ..<0.28: idleFace = "blink"; dur = 0.16
        case ..<0.42: idleFace = Bool.random() ? "left" : "right"; dur = 1.1
        case ..<0.50: idleFace = "up"; dur = 0.9
        case ..<0.66: idlePose = "hop"; vy = 3.6; dur = 0.6
        case ..<0.76: idleFace = "happy"; idlePose = "wave1"; dur = 1.4
        case ..<0.86: idlePose = "sit"; dur = 2.6
        case ..<0.93: idlePose = "sit"; idleFace = "sleep"; dur = 3.2
        default: idlePose = "hop"; vy = 4.4; idleFace = "happy"; dur = 0.8
        }
        idleUntil = now.addingTimeInterval(dur)
        nextIdle = now.addingTimeInterval(dur + Double.random(in: 1.4...3.6))
    }

    /// Suoni 8-bit (Scripts/make_tool_sounds.py): solo con Cartuccia in primo piano e «Suoni» acceso, e SOLO quando
    /// gioca l'utente (mouse sopra): in automatico il minigioco è muto.
    func sound(_ name: String, _ volume: Float) {
        guard manual, NSApp?.isActive == true else { return }
        SplashSound.play(name, volume: volume, setting: "toolSounds")
    }

    func tick(_ now: Date) {
        let dt = CGFloat(min(0.05, last.map { now.timeIntervalSince($0) } ?? 0))
        last = now
        if crashed > 0 {
            crashed -= Double(dt)
            deathY += deathV * dt; deathV += 3.2 * dt          // saltello (velocità iniziale in su) e caduta
            if crashed <= 0 { deathY = 0; deathV = 0 }
            return
        }
        phase += Self.speed * dt
        let (t, n) = beatAtRunner()
        // gioco automatico: deciso una volta per battito se saltare (a volte no: si schianta)
        if !manual {
            if n != decidedBeat { decidedBeat = n; willJump = Double.random(in: 0...1) < 0.9 }
            if willJump, t > 0.26, t < 0.30, jump <= 0.001 { vy = 5.6; sound("jump", 0.14) }
        }
        // salto
        if jump > 0 || vy > 0 {
            jump += vy * dt; vy -= 15 * dt
            if jump <= 0 { jump = 0; vy = 0 }
        }
        // ostacolo: il picco (QRS) sotto l'omino
        let spike = max(0, -PulseLine.beat(t))
        if spike > 0.5, jump < spike * 0.85 {          // solo il picco alto (R) è un ostacolo
            crashed = Self.deathTime; best = max(best, score); score = 0; jump = 0; vy = 0
            deathY = 0; deathV = -1.1
            sound("gameover", 0.15)
            phase += 0.2                                  // riparte dopo il picco
        } else if t > 0.5, n != clearedBeat {
            clearedBeat = n; score += 1
            sound("coin", 0.18)
        }
    }
}

/// Personaggio originale in pixel art: una piccola cartuccia con occhi e gambette, nei colori di Cartuccia (estetica 8-bit,
/// NIENTE personaggi altrui). Fotogrammi 10×12: due passi, salto, caduta.
enum PixelBuddy {
    static let body = [
        "..KKKKK...",
        ".KCCCCCKK.",
        ".KCIIIICK.",
        ".KCIWIWCK.",
        ".KCIKIKCK.",
        ".KCIIIICK.",
        ".KCCCCCCK.",
        ".KCGCGCGK.",
        "..KKKKKK..",
    ]
    // gambe chiare (sullo sfondo scuro le scure sparivano)
    // gambe fisse ai lati che si alternano: una a terra col piede, l'altra sollevata (i passi di prima
    // spostavano le gambe e sembravano strani)
    static let walkA = ["..L...L...", "..L...LL..", ".LL......."]
    static let walkB = ["..L...L...", ".LL...L...", "......LL.."]
    static let jump  = ["..LL..LL..", "..........", ".........."]
    static let hurtBody = [
        "..KKKKK...",
        ".KCCCCCKK.",
        ".KCIIIICK.",
        ".KCKIKICK.",
        ".KCIKIKCK.",
        ".KCIIIICK.",
        ".KCCCCCCK.",
        ".KCGCGCGK.",
        "..KKKKKK..",
    ]
    // Attesa: in piedi, occhi che sbattono o guardano in giro, sorriso,
    // seduto, saluto con la mano, saltello. Solo righe 3–5 (lo schermo della cartuccia) cambiano per le facce.
    static let stand = ["..L...L...", "..L...L...", ".LL...LL.."]
    static let sitLegs = ["..........", ".LLL.LLL..", ".........."]
    static func face(_ f: String) -> [String] {
        var b = body
        switch f {
        case "blink": b[3] = ".KCIIIICK."; b[4] = ".KCWIWICK."
        case "left":  b[3] = ".KCWIWICK."; b[4] = ".KCKIKICK."
        case "right": b[3] = ".KCIIWIWK."; b[4] = ".KCIIKIKK."
        case "up":    b[3] = ".KCIKIKCK."; b[4] = ".KCIWIWCK."
        // sorriso ROSA (in crema non si vedeva sul corpo crema): angoli sullo schermo, curva sul corpo
        case "happy": b[3] = ".KCIWIWCK."; b[4] = ".KCIKIKCK."; b[5] = ".KCPIIPCK."; b[6] = ".KCCPPCCK."
        case "sleep": b[3] = ".KCIIIICK."; b[4] = ".KCKKIKKK."
        default: break
        }
        return b
    }
    static func idleFrame(face f: String, pose: String) -> [String] {
        var b = face(f)
        switch pose {
        case "wave1": b[2] = ".KCIIIICKL"; b[3] = String(b[3].prefix(9)) + "L"
        case "wave2": b[3] = String(b[3].prefix(9)) + "L"; b[4] = String(b[4].prefix(9)) + "L"
        default: break
        }
        switch pose {
        case "sit": return [".........."] + b + sitLegs.prefix(2)
        case "hop": return b + jump
        default: return b + stand
        }
    }

    static let palette: [Character: Color] = [
        "K": Color(hex: 0x1E1A40), "C": Color(hex: 0xF5F4EF), "I": Color(hex: 0x5C5294),
        "W": Color(hex: 0xF5F4EF), "G": Color(hex: 0xE2B33C), "L": Color(hex: 0xD3D0C6),
        "P": Color(hex: 0xFF7FA0),
    ]

    static func frame(_ state: String) -> [String] {
        switch state {
        case "jump": return body + jump
        case "hurt": return hurtBody + jump
        case "b": return body + walkB
        default: return body + walkA
        }
    }

    static func draw(_ ctx: GraphicsContext, rows: [String], at origin: CGPoint, px: CGFloat) {
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let c = palette[ch] else { continue }
                ctx.fill(Path(CGRect(x: origin.x + CGFloat(x) * px, y: origin.y + CGFloat(y) * px, width: px, height: px)), with: .color(c))
            }
        }
    }
}

struct RunnerMinigame: View {
    @StateObject private var game = RunnerGame()
    var color: Color = Color(hex: 0x5FD38E)
    /// In attesa (prima del controllo): la linea è ferma, il personaggio sta su un tratto piatto e fa piccoli gesti;
    /// un clic avvia la diagnosi (`onStart`).
    var paused = false
    var onStart: (() -> Void)? = nil

    var body: some View {
        TimelineView(.animation) { tl in
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                let px = max(2, (h / 30).rounded())                 // dimensione del «pixel»
                let amp = h * 0.36
                let mid = (h * 0.62 / px).rounded() * px
                Canvas { ctx, size in
                    // onda a gradini: una colonna di pixel per passo, con i salti riempiti in verticale
                    let crashed = game.crashed > 0
                    let lineColor: Color = crashed ? ThorHome.red : color
                    var prev: CGFloat?
                    var x: CGFloat = 0
                    while x < size.width {
                        let u = x / size.width
                        var t = (u * RunnerGame.peaks + game.phase).truncatingRemainder(dividingBy: 1)
                        if t < 0 { t += 1 }
                        let y = ((mid + PulseLine.beat(t) * amp) / px).rounded() * px
                        let fade = min(1, min(u, 1 - u) * 8)        // sfuma ai bordi
                        let top = min(y, prev ?? y), bottom = max(y, prev ?? y)
                        ctx.fill(Path(CGRect(x: x, y: top, width: px, height: bottom - top + px)),
                                 with: .color(lineColor.opacity(Double(fade))))
                        prev = y
                        x += px
                    }
                    // personaggio: sui piedi alla quota della linea piatta, cammina (due passi) o salta
                    let state = crashed ? "hurt" : game.jump > 0.02 ? "jump" : (Int(game.phase * 14) % 2 == 0 ? "a" : "b")
                    let rows = paused ? PixelBuddy.idleFrame(face: game.idleFace, pose: game.jump > 0.02 ? "hop" : game.idlePose)
                                      : PixelBuddy.frame(state)
                    let spriteH = CGFloat(rows.count) * px
                    let lift = (game.jump * amp / px).rounded() * px
                    let ox = ((w * RunnerGame.runnerX) / px).rounded() * px - 5 * px
                    let oy = mid - spriteH + px - lift
                    // morte come nei vecchi platform: saltello in su e poi giù fuori dalla scena
                    let dy = crashed ? ((game.deathY * h) / px).rounded() * px : 0
                    PixelBuddy.draw(ctx, rows: rows, at: CGPoint(x: ox, y: oy + dy), px: px)
                }
                .overlay(alignment: .topTrailing) {
                    Text(String(format: "%03d", game.score))
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                        .foregroundStyle(Color(hex: 0xF5F4EF).opacity(0.8))
                        .padding(.trailing, 6)
                }
                .overlay {
                    if game.crashed > 0 {
                        Text("GAME OVER")
                            .font(.system(size: max(16, h * 0.2), weight: .black, design: .monospaced))
                            .foregroundStyle(Color(hex: 0xF5F4EF))
                            .shadow(color: ThorHome.red, radius: 0, x: 2, y: 2)
                            .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if paused { onStart?() } else { game.manual = true; game.tap() } }
                .onHover { game.manual = $0 && !paused; game.hovering = $0 }
                .onChange(of: tl.date) { _, d in if paused { game.idleTick(d) } else { game.tick(d) } }
            }
        }
        .help(paused ? "Clicca per avviare la diagnosi (solo lettura)" : "Passa col mouse e clicca per saltare i picchi")
    }
}

/// Scheda Salute nella panoramica (come la Pulizia): «Controlla la salute» → elettrocardiogramma → esito; a controllo
/// fatto tutta la scheda apre il resoconto.
struct HealthCard: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var integrity = IntegrityModel.shared
    @EnvironmentObject var device: DeviceManager
    @State private var hover = false

    var done: Bool { health.fullRun != nil && !health.fullRunning }
    var problems: Int { health.problemCount + (integrity.broken.isEmpty ? 0 : 1) + ((health.biosMissing?.isEmpty ?? true) ? 0 : 1) }
    var hints: Int { health.issues.count - health.problemCount }

    var summary: String {
        if health.fullRunning { return L("controllo in corso, solo lettura…") }
        guard let d = health.fullRun else { return L("libreria, BIOS e integrità delle ROM") }
        return L("controllato alle \(d.formatted(date: .omitted, time: .shortened))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HealthLogo().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Salute").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                    Text(summary).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer()
                if done {
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(hover ? 0.9 : 0.4)).offset(x: hover ? 3 : 0)
                }
            }
            Spacer(minLength: 0)
            Group {
                // Prima del controllo il minigioco è già lì, FERMO, con lo «start» che avvia
                // la diagnosi: stessa vista durante il controllo, così il gioco parte da dove era fermo.
                if done && !health.fullRunning { result } else { game }
            }
            Spacer(minLength: 0)
            // In attesa: «Solo lettura» e «Diagnosi» sul fondo della scheda, a 16 pt dal bordo come il logo dall'alto
            if !done && !health.fullRunning { waitingBar }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 230, maxHeight: 230, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(hover && done ? 0.1 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(hover && done ? 0.2 : 0.1)))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { if done { withAnimation(.smooth(duration: 0.42)) { health.pageOpen = true } } }
        .overlay(alignment: .bottomTrailing) {
            if done {
                Button { Task { await health.runAll(device: device) } } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Controlla di nuovo"))
                .padding(10)
            }
        }
        .scaleEffect(hover && done ? 1.01 : 1)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .animation(.smooth(duration: 0.35), value: health.fullRunning)
    }

    var game: some View {
        let paused = !health.fullRunning
        return VStack(alignment: .leading, spacing: 8) {
            // In attesa il gioco resta dietro, fermo e appena attenuato (niente sfocatura); partita la diagnosi si gioca.
            RunnerMinigame(paused: paused)
                .frame(height: 96)
                .opacity(paused ? 0.75 : 1)
                .allowsHitTesting(!paused)
            if !paused {
                Text(integrity.running ? L("Integrità delle ROM · \(integrity.done) di \(integrity.total)") : health.fullStep)
                    .font(.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    var waitingBar: some View {
        HStack {
            Text("Solo lettura: non cambia nulla sul Thor").font(.caption).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            Spacer()
            Button(action: start) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 14, weight: .bold))
                    Text("Diagnosi").font(.system(size: 14, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18).frame(height: 34)
                .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x948AE0), Color(hex: 0x5C5294)], startPoint: .top, endPoint: .bottom)))
                .overlay(Capsule().stroke(.white.opacity(0.2)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(device.client == nil)
            .help("Libreria, BIOS e integrità delle ROM (solo lettura)")
        }
        .transition(.opacity)
    }

    func start() { if device.client != nil { Task { await health.runAll(device: device) } } }

    /// Esito: problemi in rosso/giallo; SENZA problemi ma con suggerimenti → «N suggerimenti» in grande con la lampadina e
    /// un invito ad aprirli («Tutto a posto» li nascondeva); tutto pulito → «Tutto a posto».
    var result: some View {
        let ok = problems == 0
        let tips = ok && hints > 0
        let color: Color = !ok ? ThorHome.yellow : ThorHome.green
        return HStack(spacing: 16) {
            if tips {
                // stesso simbolo di «fatto», BIANCO; ogni pochi secondi si accende di giallo per un attimo
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4)
                    let glow = t < 1 ? sin(t * .pi) : 0           // 1 s acceso ogni 4 s, entra ed esce morbido
                    ZStack {
                        Circle().fill(Color.white.opacity(0.1 + 0.06 * glow)).frame(width: 84, height: 84)
                        Circle().fill(ThorHome.yellow.opacity(0.25 * glow)).frame(width: 84, height: 84).blur(radius: 6)
                        // dissolvenza bianco → giallo (Color.mix esiste solo da macOS 15: Cartuccia parte da macOS 14)
                        Image(systemName: "checkmark").font(.system(size: 34, weight: .heavy)).foregroundStyle(.white)
                        Image(systemName: "checkmark").font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(ThorHome.yellow).opacity(glow)
                    }
                }
                .frame(width: 84, height: 84)
            } else {
                ZStack {
                    Circle().fill(color.opacity(0.18)).frame(width: 84, height: 84)
                    Image(systemName: ok ? "checkmark" : "exclamationmark").font(.system(size: 34, weight: .heavy))
                        .foregroundStyle(!ok ? Color(hex: 0xFFD27A) : Color(hex: 0x9BE7B4))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(!ok ? "\(problems) da sistemare" : tips ? "\(hints) \(hints == 1 ? L("suggerimento") : L("suggerimenti"))" : "Tutto a posto")
                    .font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                if tips {
                    Text("Niente di rotto, ma si può fare meglio").font(.caption).foregroundStyle(.white.opacity(0.65))
                } else if !ok, hints > 0 {
                    Text("e \(hints) \(hints == 1 ? L("suggerimento") : L("suggerimenti"))").font(.caption).foregroundStyle(.white.opacity(0.65))
                }
                HStack(spacing: 10) {
                    status(L("Libreria"), health.problemCount == 0)
                    status("BIOS", health.biosMissing?.isEmpty ?? true)
                    status(L("Integrità"), integrity.broken.isEmpty)
                }
                .padding(.top, 4)
                if !ok || tips {
                    // invito esplicito ad aprire il resoconto
                    HStack(spacing: 6) {
                        Text(tips ? "Vedi i suggerimenti" : "Vedi cosa sistemare").font(.callout.weight(.semibold))
                        Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(Color(hex: 0x2A2400))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(ThorHome.yellow))   // stesso giallo di «Appena caricati»
                    .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
    }

    func status(_ t: String, _ ok: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? ThorHome.green : ThorHome.yellow).frame(width: 7, height: 7)
            Text(t).font(.caption).foregroundStyle(.white.opacity(0.7))
        }
    }
}
