import Foundation

/// Nome e icona di un'app dal suo APK (manifest + resources.arsc).
public enum ApkResources {
    public enum Layer: Sendable, Equatable { case file(String), color(UInt32), vector(Data), none }
    public enum Icon: Sendable, Equatable {
        case bitmap(String)                                   // png/webp pronto
        case adaptive(background: Layer, foreground: Layer)   // livelli da comporre (108 dp, visibili i 72 centrali)
    }

    static let labelRes: UInt32 = 0x0101_0001
    static let iconRes: UInt32 = 0x0101_0002
    static let drawableRes: UInt32 = 0x0101_0199

    public static func isBitmap(_ p: String) -> Bool { let l = p.lowercased(); return l.hasSuffix(".png") || l.hasSuffix(".webp") || l.hasSuffix(".jpg") }

    /// Etichetta dell'app (in italiano se c'è) e piano dell'icona. `fetch` legge un file dall'APK (per gli XML adattivi).
    public static func read(manifest: Data, arsc: ARSC?, fetch: (String) -> Data?) -> (label: String?, icon: Icon?) {
        let els = AXML.elements(manifest)
        guard let app = els.first(where: { $0.name == "application" }) else { return (nil, nil) }
        var label: String?
        if let a = app.attr("label", res: labelRes) {
            if let s = a.string, !s.isEmpty { label = s }
            else if a.dataType == 0x01, case .string(let s)? = arsc?.resolve(a.data) { label = s }
        }
        guard let arsc, let ia = app.attr("icon", res: iconRes), ia.dataType == 0x01,
              case .string(let path)? = arsc.resolve(ia.data, preferBitmap: true) else { return (label, nil) }
        if isBitmap(path) { return (label, .bitmap(path)) }
        // icona intera disegnata come vettore (senza livelli adattivi)
        if path.lowercased().hasSuffix(".xml"), let d = fetch(path), AXML.elements(d).first?.name == "vector" {
            return (label, .adaptive(background: .none, foreground: .vector(d)))
        }
        guard path.lowercased().hasSuffix(".xml"), let xml = fetch(path) else { return (label, nil) }
        let parts = AXML.elements(xml)
        func layer(_ name: String) -> Layer {
            guard let i = parts.firstIndex(where: { $0.name == name }) else { return .none }
            var a = parts[i].attr("drawable", res: drawableRes)
            // <foreground><inset android:drawable="…"/></foreground>: il disegno può stare nel figlio
            if a == nil, i + 1 < parts.count, parts[i + 1].depth > parts[i].depth { a = parts[i + 1].attr("drawable", res: drawableRes) }
            guard let a else { return .none }
            if (0x1C...0x1F).contains(a.dataType) { return .color(a.dataType == 0x1D || a.dataType == 0x1F ? a.data | 0xFF00_0000 : a.data) }
            guard a.dataType == 0x01 else { return .none }
            switch arsc.resolve(a.data, preferBitmap: true) {
            case .color(let c)?: return .color(c)
            case .string(let p)? where isBitmap(p): return .file(p)
            case .string(let p)? where p.lowercased().hasSuffix(".xml"):
                if let d = fetch(p), AXML.elements(d).first?.name == "vector" { return .vector(d) }
                return .none
            default: return .none
            }
        }
        let fg = layer("foreground"), bg = layer("background")
        if case .none = fg { return (label, nil) }
        return (label, .adaptive(background: bg, foreground: fg))
    }
}
