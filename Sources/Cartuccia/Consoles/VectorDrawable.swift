import AppKit
import CartucciaCore

/// Disegno minimo dei VectorDrawable di Android (icone delle app): <vector> con <group> (sposta, scala,
/// ruota) e <path> (pathData come negli SVG, colore di riempimento/contorno, trasparenza). Niente sfumature.
enum VectorDrawable {
    /// Disegna `xml` dentro `rect` del contesto corrente. `color` risolve i colori per riferimento (resources.arsc).
    static func draw(_ xml: Data, in rect: NSRect, color: (UInt32) -> UInt32?) {
        let els = AXML.elements(xml)
        guard let root = els.first, root.name == "vector", let ctx = NSGraphicsContext.current?.cgContext else { return }
        func num(_ e: AXML.Element, _ name: String, _ res: UInt32 = 0) -> CGFloat? {
            guard let a = e.attr(name, res: res) else { return nil }
            switch a.dataType {
            case 0x04: return CGFloat(Float(bitPattern: a.data))
            case 0x10, 0x11: return CGFloat(Int32(bitPattern: a.data))
            case 0x05: return CGFloat(Float(bitPattern: a.data & 0xFFFF_FF00)) // dimensione: approssimata
            default: return a.string.flatMap { Double($0) }.map { CGFloat($0) }
            }
        }
        func col(_ e: AXML.Element, _ name: String, _ res: UInt32) -> NSColor? {
            guard let a = e.attr(name, res: res) else { return nil }
            var c: UInt32?
            if (0x1C...0x1F).contains(a.dataType) { c = a.dataType == 0x1D || a.dataType == 0x1F ? a.data | 0xFF00_0000 : a.data }
            else if a.dataType == 0x01 { c = color(a.data) }
            else if let s = a.string, s.hasPrefix("#") { c = UInt32(s.dropFirst(), radix: 16).map { s.count <= 7 ? $0 | 0xFF00_0000 : $0 } }
            guard let c, c >> 24 != 0 || c != 0 else { return nil }
            return NSColor(srgbRed: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255,
                           blue: CGFloat(c & 0xFF) / 255, alpha: CGFloat((c >> 24) & 0xFF) / 255)
        }
        let vw = num(root, "viewportWidth", 0x0101_0402) ?? 108, vh = num(root, "viewportHeight", 0x0101_0403) ?? 108
        ctx.saveGState()
        // da coordinate Android (y verso il basso) a quelle del rettangolo
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: rect.width / vw, y: -rect.height / vh)
        var stack: [(depth: Int, transform: CGAffineTransform)] = [(0, .identity)]
        for e in els.dropFirst() {
            while let last = stack.last, last.depth >= e.depth, stack.count > 1 { stack.removeLast() }
            let parent = stack.last?.transform ?? .identity
            if e.name == "group" {
                let px = num(e, "pivotX") ?? 0, py = num(e, "pivotY") ?? 0
                var t = CGAffineTransform(translationX: (num(e, "translateX") ?? 0) + px, y: (num(e, "translateY") ?? 0) + py)
                t = t.rotated(by: (num(e, "rotation") ?? 0) * .pi / 180)
                t = t.scaledBy(x: num(e, "scaleX") ?? 1, y: num(e, "scaleY") ?? 1)
                t = t.translatedBy(x: -px, y: -py)
                stack.append((e.depth, t.concatenating(parent)))
            } else if e.name == "path", let d = e.attr("pathData", res: 0x0101_0405)?.string {
                let path = SVGPath.parse(d)
                ctx.saveGState()
                ctx.concatenate(parent)
                let fillAlpha = num(e, "fillAlpha", 0x0101_04CC) ?? 1
                if let f = col(e, "fillColor", 0x0101_0404) {
                    ctx.addPath(path)
                    ctx.setFillColor(f.withAlphaComponent(f.alphaComponent * fillAlpha).cgColor)
                    ctx.fillPath(using: (num(e, "fillType") ?? 0) == 1 ? .evenOdd : .winding)
                }
                if let sc = col(e, "strokeColor", 0x0101_0406), let w = num(e, "strokeWidth", 0x0101_0407), w > 0 {
                    ctx.addPath(path)
                    ctx.setStrokeColor(sc.cgColor); ctx.setLineWidth(w); ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
    }
}

/// Tracciati in sintassi SVG (M L H V C S Q T A Z, assoluti e relativi).
enum SVGPath {
    static func parse(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var toks: [String] = []
        var cur = ""
        func flush() { if !cur.isEmpty { toks.append(cur); cur = "" } }
        var prev: Character = " "
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" { flush(); toks.append(String(ch)) }
            else if ch == "," || ch == " " || ch == "\n" || ch == "\t" { flush() }
            else if ch == "-" && prev != "e" && prev != "E" { flush(); cur.append(ch) }
            else if ch == "." && cur.contains(".") { flush(); cur.append(ch) }
            else { cur.append(ch) }
            prev = ch
        }
        flush()
        var i = 0, cmd: Character = "M"
        var pt = CGPoint.zero, start = CGPoint.zero, ctrl = CGPoint.zero, lastCmd: Character = " "
        func n() -> CGFloat { defer { i += 1 }; return i < toks.count ? CGFloat(Double(toks[i]) ?? 0) : 0 }
        func isNum() -> Bool { i < toks.count && !(toks[i].first?.isLetter ?? false) }
        while i < toks.count {
            if let c = toks[i].first, c.isLetter { cmd = c; i += 1 }
            let rel = cmd.isLowercase
            let base = rel ? pt : .zero
            switch cmd.uppercased().first! {
            case "M":
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.move(to: pt); start = pt
                cmd = rel ? "l" : "L"
            case "L": pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addLine(to: pt)
            case "H": pt.x = (rel ? pt.x : 0) + n(); p.addLine(to: pt)
            case "V": pt.y = (rel ? pt.y : 0) + n(); p.addLine(to: pt)
            case "C":
                let c1 = CGPoint(x: base.x + n(), y: base.y + n()), c2 = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addCurve(to: pt, control1: c1, control2: c2); ctrl = c2
            case "S":
                let c1 = "CS".contains(lastCmd) ? CGPoint(x: 2 * pt.x - ctrl.x, y: 2 * pt.y - ctrl.y) : pt
                let c2 = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addCurve(to: pt, control1: c1, control2: c2); ctrl = c2
            case "Q":
                let c = CGPoint(x: base.x + n(), y: base.y + n())
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addQuadCurve(to: pt, control: c); ctrl = c
            case "T":
                let c = "QT".contains(lastCmd) ? CGPoint(x: 2 * pt.x - ctrl.x, y: 2 * pt.y - ctrl.y) : pt
                pt = CGPoint(x: base.x + n(), y: base.y + n()); p.addQuadCurve(to: pt, control: c); ctrl = c
            case "A":
                let rx = n(), ry = n(), rot = n(), large = n() != 0, sweep = n() != 0
                let to = CGPoint(x: base.x + n(), y: base.y + n())
                arc(p, from: pt, to: to, rx: rx, ry: ry, rot: rot, large: large, sweep: sweep); pt = to
            case "Z": p.closeSubpath(); pt = start
            default: i += 1
            }
            lastCmd = cmd.uppercased().first!
            if lastCmd == "Z" { while isNum() { i += 1 } }
        }
        return p
    }

    /// Arco ellittico SVG → curve di Bézier (conversione standard dal punto finale ai parametri del centro).
    static func arc(_ p: CGMutablePath, from: CGPoint, to: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat, rot: CGFloat, large: Bool, sweep: Bool) {
        var rx = abs(rx0), ry = abs(ry0)
        guard rx > 0, ry > 0, from != to else { p.addLine(to: to); return }
        let phi = rot * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (from.x - to.x) / 2, dy = (from.y - to.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let l = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if l > 1 { rx *= sqrt(l); ry *= sqrt(l) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        var co = sqrt(max(0, num / (rx * rx * y1 * y1 + ry * ry * x1 * x1)))
        if large == sweep { co = -co }
        let cx1 = co * rx * y1 / ry, cy1 = -co * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (from.x + to.x) / 2, cy = sp * cx1 + cp * cy1 + (from.y + to.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let t1 = ang(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dt = ang((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let segs = Int(ceil(abs(dt) / (.pi / 2)))
        let step = dt / CGFloat(segs), k = 4 / 3 * tan(step / 4)
        var a = t1
        func point(_ t: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(t) * cp - ry * sin(t) * sp, y: cy + rx * cos(t) * sp + ry * sin(t) * cp)
        }
        func deriv(_ t: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(t) * cp - ry * cos(t) * sp, y: -rx * sin(t) * sp + ry * cos(t) * cp)
        }
        for _ in 0..<segs {
            let b = a + step, p0 = point(a), p1 = point(b), d0 = deriv(a), d1 = deriv(b)
            p.addCurve(to: p1, control1: CGPoint(x: p0.x + k * d0.x, y: p0.y + k * d0.y),
                       control2: CGPoint(x: p1.x - k * d1.x, y: p1.y - k * d1.y))
            a = b
        }
    }
}
