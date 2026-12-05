// Disegna l'anteprima dei link del repository (Settings → Social preview), 1280×640:
// swiftc -O Scripts/make_social_preview.swift -o /tmp/social && /tmp/social assets/social-preview.png
// Con «kofi» dopo il percorso: copertina di Ko-fi, 1600×400 punti a 2x (Ko-fi la ingrandisce e la ritaglia), contenuto al centro (i lati si tagliano su mobile, in basso c'è l'avatar):
// /tmp/social Design/kofi-cover@2x.png kofi
import SwiftUI
import AppKit
func c(_ h: UInt32) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
let cd = "M685.12,560.63c0,71.61-58.05,130.83-129.66,130.83h-54.9c-71.61,0-129.66-58.05-129.66-129.66v-123.61c0-71.61,58.05-129.66,129.66-129.66h60.89c68.3,0,123.67,55.37,123.67,123.67h0s128.25,0,128.25,0v-123.19c0-71.61-58.05-129.66-129.66-129.66H186.63v199.32c.74,0,1.47,0,2.19.03,29.54.7,52.92,25.3,52.92,54.84v214.39c0,95.36,77.31,172.67,172.67,172.67h270.19l34.47-.07c8.59.03,17.2.06,25.81.07h15.7c7.08,0,14.16-.03,21.22-.07v-22.81l31.37.02v-197.31h-64.48v-28.94c0-6.01-4.87-10.88-10.88-10.88h0"
let pins = (0..<11).map { "<rect x='759.09' y='\(615.11 + Double($0) * 15.727)' width='43.94' height='10.41' fill='url(#p)'/>" }.joined()
let dots = "<circle fill='#0a69b0' cx='706.09' cy='239.59' r='19'/><circle fill='#e4001b' cx='742.15' cy='275.65' r='19'/><circle fill='#f3c704' cx='706.09' cy='311.72' r='19'/><circle fill='#009640' cx='670.03' cy='275.65' r='19'/>"
func svg(_ body: String, w: Int = 2000, box: String = "180 175 640 655") -> NSImage {
    let s = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='\(box)' width='\(w)' height='\(w * 655 / 640)'><defs><linearGradient id='b' x1='0' y1='0' x2='0' y2='1'><stop offset='0' stop-color='#F8F7F3'/><stop offset='1' stop-color='#CFCBC0'/></linearGradient><linearGradient id='p' x1='0' y1='0' x2='1' y2='0'><stop offset='0' stop-color='#F8DC7A'/><stop offset='1' stop-color='#C4941C'/></linearGradient></defs>\(body)</svg>"
    return NSImage(data: s.data(using: .utf8)!)!
}
let goldV = "<linearGradient id='gv' x1='0' y1='0' x2='0' y2='1'><stop offset='0' stop-color='#f8dc7a'/><stop offset='1' stop-color='#c4941c'/></linearGradient>"
let logoInk = svg("<defs><linearGradient id='ink' x1='0' y1='0' x2='0' y2='1'><stop offset='0' stop-color='#6A5FAE'/><stop offset='1' stop-color='#2f2860'/></linearGradient>" + goldV + "</defs><path d='\(cd)' fill='url(#ink)'/>" + pins.replacingOccurrences(of: "url(#p)", with: "url(#gv)") + dots)

struct Sign: View { var col: Color; var size: CGFloat = 26
    var body: some View {
        Text("\(Text(verbatim: "senzanome").fontWeight(.regular))\(Text(verbatim: "nero").fontWeight(.heavy))\(Text(verbatim: ".").fontWeight(.heavy).foregroundColor(c(0x8A80D8)))")
            .font(.system(size: size, design: .rounded)).foregroundStyle(col) } }


// Cartuccia della Cartella ROM: geometria di PieceGeometry / FinalCartridge
let piece: Path = {
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 1183.22 - y, y: x - 36.35) }
    let d: CGFloat = -148.58
    var p = Path()
    p.move(to: P(748.69, 571.51)); p.addCurve(to: P(737.81, 560.63), control1: P(748.69, 565.5), control2: P(743.82, 560.63))
    p.addLine(to: P(685.12 + d, 560.63)); p.addCurve(to: P(684.74 + d, 570.68), control1: P(685.12 + d, 564.01), control2: P(684.99 + d, 567.36))
    p.addLine(to: P(684.74 + d, 820.63)); p.addLine(to: P(719.07, 820.56))
    p.addCurve(to: P(744.88, 820.63), control1: P(727.66, 820.59), control2: P(736.27, 820.62))
    p.addLine(to: P(760.58, 820.63)); p.addCurve(to: P(781.8, 820.56), control1: P(767.66, 820.63), control2: P(774.74, 820.6))
    p.addLine(to: P(781.8, 797.75)); p.addLine(to: P(813.17, 797.77)); p.addLine(to: P(813.17, 600.46)); p.addLine(to: P(748.69, 600.46)); p.closeSubpath()
    return p
}()
let pinPath: Path = {
    var p = Path()
    for i in 0..<11 { let x = 759.09, y = 615.11 + Double(i) * 15.727
        p.addRect(CGRect(x: 1183.22 - y - 10.41, y: x - 36.35, width: 10.41, height: 43.94)) }
    return p
}()
struct Fit: Shape { let path: Path; func path(in r: CGRect) -> Path {
    let b = piece.boundingRect, k = r.width / b.width
    return path.applying(CGAffineTransform(translationX: -b.minX, y: -b.minY)).applying(CGAffineTransform(scaleX: k, y: k)) } }
let ratio = piece.boundingRect.height / piece.boundingRect.width
/// Cartuccia larga `w` con l'etichetta (frazioni del corpo).
struct Cart<L: View>: View { let w: CGFloat; let lr: CGRect; @ViewBuilder var label: L
    /// Gradiente oro del logo, un contatto alla volta: va da un lato lungo all'altro, girato come la cartuccia (luce a destra).
    func pin(_ i: Int) -> some View {
        let b = piece.boundingRect, k = w / b.width, y = 615.11 + Double(i) * 15.727
        return LinearGradient(colors: [c(0xC4941C), c(0xF8DC7A)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 10.41 * k, height: 43.94 * k).offset(x: (1183.22 - y - 10.41 - b.minX) * k, y: (759.09 - 36.35 - b.minY) * k)
    }
    var body: some View {
        let h = w * ratio
        ZStack(alignment: .topLeading) {
            Fit(path: piece).fill(LinearGradient(colors: [c(0x454347), c(0x1C1B1D)], startPoint: .top, endPoint: .bottom))
            ForEach(0..<11, id: \.self) { i in pin(i) }
            // incavo della plastica: ombra in alto, filo di luce in basso
            RoundedRectangle(cornerRadius: w * 0.03, style: .continuous).fill(LinearGradient(colors: [c(0x0B0B0C), c(0x1B1A1C)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: w * 0.03, style: .continuous).strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.10)], startPoint: .center, endPoint: .bottom), lineWidth: 2))
                .frame(width: w * lr.width + 14, height: h * lr.height + 14).offset(x: w * lr.minX - 7, y: h * lr.minY - 7)
            label.frame(width: w * lr.width, height: h * lr.height)
                .shadow(color: .black.opacity(0.55), radius: 1.5, y: 1)
                .offset(x: w * lr.minX, y: h * lr.minY)
        }.frame(width: w, height: h).compositingGroup().shadow(color: .black.opacity(0.45), radius: 26, x: 0, y: 12)
    } }
struct Ind: View { var body: some View { ZStack {
    LinearGradient(colors: [c(0x3B3473), c(0x17132E)], startPoint: .top, endPoint: .bottom)
    RadialGradient(colors: [c(0x9A90E0).opacity(0.5), c(0x8A80D8).opacity(0.18), .clear], center: .init(x: 0.12, y: 0), startRadius: 0, endRadius: 900) } } }

struct By: View { var col: Color; var size: CGFloat = 27; var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: "Developed by").font(.system(size: size * 0.8, weight: .medium, design: .rounded)).foregroundStyle(col)
        Sign(col: col, size: size) }.fixedSize() } }
let LW: CGFloat = 332, LH: CGFloat = 400 * (piece.boundingRect.height / piece.boundingRect.width) * 0.64, K: CGFloat = 3

// Rumore a valori, liscio
func hsh(_ x: Int, _ y: Int, _ s: Int) -> Double { var n = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263 &+ s &* 974634221); n = (n ^ (n >> 13)) &* 1274126177; n ^= n >> 16; return Double(n & 0xFFFFFF) / Double(0xFFFFFF) }
func vn(_ x: Double, _ y: Double, _ s: Int) -> Double { let xi = Int(floor(x)), yi = Int(floor(y)); var u = x - floor(x), v = y - floor(y); u = u * u * (3 - 2 * u); v = v * v * (3 - 2 * v)
    return (hsh(xi, yi, s) * (1 - u) + hsh(xi + 1, yi, s) * u) * (1 - v) + (hsh(xi, yi + 1, s) * (1 - u) + hsh(xi + 1, yi + 1, s) * u) * v }
func fbm(_ x: Double, _ y: Double, _ s: Int, _ o: Int = 4) -> Double { var a = 0.5, f = 1.0, r = 0.0; for i in 0..<o { r += a * (vn(x * f, y * f, s + i * 17) - 0.5); a *= 0.5; f *= 2.03 }; return r }
func sst(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }

/// Una piega, in frazioni dell'etichetta: da a a b, curva `bend`, altezza `amp`; `fade` = quanto si spegne verso b.
struct Crease { var ax, ay, bx, by, bend, amp: Double; var fade = 0.6; var wide = 1.0 }

/// Carta vera: un rilievo (ondulazione + pieghe a spigolo con le due facce diverse) illuminato da in alto a sinistra;
/// lungo lo spigolo l'inchiostro salta a tratti.
func paper(_ art: CGImage, _ creases: [Crease], seed: Int) -> NSImage {
    let W = art.width, H = art.height, w = Double(W), h = Double(H), u = Double(K)
    var px = [UInt8](repeating: 0, count: W * H * 4)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let cx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cx.draw(art, in: CGRect(x: 0, y: 0, width: W, height: H))
    var ht = [Double](repeating: 0, count: W * H), ink = ht
    for y in 0..<H { for x in 0..<W {
        let fx = Double(x), fy = Double(y)
        // le linee non sono mai dritte: coordinate spostate da un rumore lento e uno fine
        let wx = fx + u * (9 * fbm(fx / (46 * u), fy / (46 * u), seed) + 2.6 * fbm(fx / (9 * u), fy / (9 * u), seed + 5))
        let wy = fy + u * (9 * fbm(fx / (46 * u), fy / (46 * u), seed + 90) + 2.6 * fbm(fx / (9 * u), fy / (9 * u), seed + 95))
        var z = 3.2 * u * fbm(fx / (95 * u), fy / (95 * u), seed + 200, 3), k = 0.0
        for q in creases {
            let ax = q.ax * w, ay = q.ay * h, dx = q.bx * w - ax, dy = q.by * h - ay, l = (dx * dx + dy * dy).squareRoot()
            let t = ((wx - ax) * dx + (wy - ay) * dy) / (l * l)
            if t < -0.15 || t > 1.15 { continue }
            let d = ((wx - ax) * (-dy) + (wy - ay) * dx) / l - sin(max(0, min(1, t)) * .pi) * q.bend * u
            if abs(d) > 150 * u { continue }
            let tap = sst(-0.10, 0.03, t) * (1 - sst(1 - q.fade, 1.05, t)) * (0.72 + 0.9 * (vn(t * l / (22 * u), 3, seed + 31) - 0.35))
            let lo = (d < 0 ? 4.2 : 9.5) * q.wide * u
            z += q.amp * u * max(0, tap) * exp(-abs(d) / lo)
            k = max(k, max(0, tap) * min(1.2, q.amp / 2.2) * exp(-pow(d / (0.62 * u), 2)))
        }
        ht[y * W + x] = z; ink[y * W + x] = k
    } }
    func hg(_ x: Int, _ y: Int) -> Double { ht[max(0, min(H - 1, y)) * W + max(0, min(W - 1, x))] }
    let L = (-0.46, -0.62, 0.636)
    let R = 11 * u
    for y in 0..<H { for x in 0..<W {
        let i = (y * W + x) * 4, fx = Double(x), fy = Double(y)
        let gx = (hg(x + 1, y) - hg(x - 1, y)) / 2, gy = (hg(x, y + 1) - hg(x, y - 1)) / 2
        let n = (1 + gx * gx + gy * gy).squareRoot()
        let lit = (-gx * L.0 - gy * L.1 + L.2) / n - L.2
        let gr = fbm(fx / (1.1 * u), fy / (1.1 * u), seed + 400, 2) * 0.045 + fbm(fx / (70 * u), fy / (70 * u), seed + 500, 3) * 0.05
        let ex = min(fx, w - fx), ey = min(fy, h - fy), e = min(ex, ey) / u
        let crn = max(0, 1 - ((ex * ex + ey * ey).squareRoot()) / (26 * u))
        // inchiostro saltato: sullo spigolo a tratti, e un'ombra di consumo sul bordo e agli angoli
        let sp = vn(fx / (2.1 * u), fy / (2.1 * u), seed + 600) * 0.6 + vn(fx / (0.8 * u), fy / (0.8 * u), seed + 601) * 0.4
        var bare = ink[y * W + x] * sst(0.38, 0.62, sp) * 0.85
        bare = max(bare, (1 - sst(0, 1.5 + 2.2 * crn, e + (sp - 0.5) * 2.4)) * 0.55)
        for c in 0..<3 {
            var v = Double(px[i + c]) / 255
            let pc = [0.975, 0.955, 0.905][c]
            v += (pc - v) * bare
            v *= 1 + gr
            v *= 1 - (1 - sst(0, 30, e)) * [0.02, 0.045, 0.10][c]          // ingiallito ai bordi
            v = lit < 0 ? v * (1 + lit * 0.95) : v + (1 - v) * min(0.5, lit * 0.72)
            px[i + c] = UInt8(max(0, min(1, v)) * 255)
        }
        // angoli arrotondati (e appena consumati)
        let qx = max(0, R - ex), qy = max(0, R - ey), r = (qx * qx + qy * qy).squareRoot() + (sp - 0.5) * 1.1 * u * min(1, crn * 3)
        let al = qx > 0 && qy > 0 ? max(0, min(1, R - r + 0.5)) : 1
        for c in 0..<3 { px[i + c] = UInt8(Double(px[i + c]) * al) }
        px[i + 3] = UInt8(255 * al)
    } }
    let out = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    return NSImage(cgImage: out, size: NSSize(width: LW, height: LH))
}
extension Double { var i: Int { Int(self) } }

struct Pose { var size, rot, x, y: CGFloat }
struct Art: View { let p: Pose; var body: some View {
    LinearGradient(colors: [c(0xFBF9F2), c(0xF2EEE2)], startPoint: .topLeading, endPoint: .bottomTrailing).overlay(
        Image(nsImage: logoInk).resizable().interpolation(.high).frame(width: p.size, height: p.size * 655 / 640)
            .rotationEffect(.degrees(p.rot)).offset(x: p.x, y: p.y)).frame(width: LW, height: LH).clipped() } }

struct Preview: View { let label: NSImage; var body: some View {
    ZStack { Ind()
        RadialGradient(colors: [c(0x9A90E0).opacity(0.5), c(0x8A80D8).opacity(0.18), .clear], center: .init(x: 0.8, y: 0.5), startRadius: 60, endRadius: 500)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Text("Cartuccia").fontWeight(.heavy))\(Text(" — for Mac").fontWeight(.light))").font(.system(size: 75.5, design: .rounded)).kerning(-0.8)
                Text("ROM manager for the AYN Thor · optimized for Cocoon").font(.system(size: 27.8, weight: .medium, design: .rounded)).opacity(0.88).padding(.top, 8)
                By(col: .white.opacity(0.75), size: 28).padding(.top, 44)
            }.foregroundStyle(c(0xF5F4EF)).fixedSize()
            Spacer(minLength: 0)
            Cart(w: 400, lr: CGRect(x: 0.085, y: 0.075, width: 0.83, height: 0.64)) { Image(nsImage: label).resizable().interpolation(.high) }.rotationEffect(.degrees(-8))
        }.padding(.leading, 62).padding(.trailing, 60)
    }.frame(width: 1280, height: 640).clipped() } }

/// Copertina di Ko-fi: stesso sfondo, testi e cartuccia, tra x 220 e 1380 e con almeno 50 punti liberi in basso.
struct KofiCover: View { let label: NSImage; var body: some View {
    ZStack { Ind()
        RadialGradient(colors: [c(0x9A90E0).opacity(0.5), c(0x8A80D8).opacity(0.18), .clear], center: .init(x: 0.745, y: 0.45), startRadius: 60, endRadius: 500)
        HStack(spacing: 56) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Text("Cartuccia").fontWeight(.heavy))\(Text(" — for Mac").fontWeight(.light))").font(.system(size: 82, design: .rounded)).kerning(-0.9)
                Text("ROM manager for the AYN Thor · optimized for Cocoon").font(.system(size: 30.2, weight: .medium, design: .rounded)).opacity(0.88).padding(.top, 8)
            }.foregroundStyle(c(0xF5F4EF)).fixedSize()
            Cart(w: 400, lr: CGRect(x: 0.085, y: 0.075, width: 0.83, height: 0.64)) { Image(nsImage: label).resizable().interpolation(.high) }
                .rotationEffect(.degrees(-8)).scaleEffect(0.68).frame(width: 310, height: 324)
        }.offset(y: -18)
    }.frame(width: 1600, height: 400).clipped() } }

// Pieghe dell'etichetta
let creases = [Crease(ax: 1.0, ay: 0.30, bx: 0.66, by: -0.02, bend: 5, amp: 3.0, fade: 0.2), Crease(ax: 0, ay: 0.70, bx: 0.40, by: 0.90, bend: -8, amp: 2.4, fade: 0.8, wide: 1.2),
    Crease(ax: 0.30, ay: 1.0, bx: 0.36, by: 0.78, bend: 3, amp: 1.5), Crease(ax: 1, ay: 0.72, bx: 0.84, by: 0.66, bend: -3, amp: 1.5)]
func flat(_ i: CGImage) -> CGImage {
    let x = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    x.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return x.makeImage()! }
MainActor.assumeIsolated {
    let r = ImageRenderer(content: Art(p: Pose(size: 312, rot: 13, x: -22, y: 44))); r.scale = K
    let label = paper(r.cgImage!, creases, seed: 37)
    @MainActor func save(_ v: some View, _ scale: CGFloat) {
        let out = ImageRenderer(content: v); out.scale = scale
        try! NSBitmapImageRep(cgImage: flat(out.cgImage!)).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
    if CommandLine.arguments.last == "kofi" { save(KofiCover(label: label), 2) } else { save(Preview(label: label), 1) }
}
