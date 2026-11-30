import Foundation

/// Lettore minimo del manifest binario di Android (AndroidManifest.xml dentro un APK, formato «AXML»):
/// serve solo a sapere pacchetto e versione di un APK senza installarlo.
public enum AXML {
    public struct Manifest: Sendable, Equatable {
        public var package: String
        public var versionCode: Int?
        public var versionName: String?
    }

    static let versionCodeRes: UInt32 = 0x0101_021B
    static let versionNameRes: UInt32 = 0x0101_021C

    public static func manifest(_ d: Data) -> Manifest? {
        let b = [UInt8](d)
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> UInt32 {
            o + 3 < b.count ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 : 0
        }
        guard b.count > 8, u16(0) == 0x0003 else { return nil }
        var strings: [String] = []
        var resIDs: [UInt32] = []
        var o = u16(2)   // dopo l'intestazione del file
        while o + 8 <= b.count {
            let type = u16(o), hsize = u16(o + 2), size = Int(u32(o + 4))
            guard size >= 8, o + size <= b.count else { break }
            switch type {
            case 0x0001:   // tabella delle stringhe
                let count = Int(u32(o + 8)), flags = u32(o + 16), start = Int(u32(o + 20))
                let utf8 = flags & 0x100 != 0
                for i in 0..<count {
                    let so = o + start + Int(u32(o + hsize + i * 4))
                    strings.append(readString(b, at: so, utf8: utf8))
                }
            case 0x0180:   // mappa delle risorse (id degli attributi)
                let n = (size - hsize) / 4
                resIDs = (0..<n).map { u32(o + hsize + $0 * 4) }
            case 0x0102:   // inizio di un elemento
                let nameIdx = Int(u32(o + 20))
                if nameIdx < strings.count, strings[nameIdx] == "manifest" {
                    let attrStart = u16(o + 24), attrSize = u16(o + 26), attrCount = u16(o + 28)
                    var m = Manifest(package: "")
                    for k in 0..<attrCount {
                        let a = o + 16 + attrStart + k * attrSize
                        let n = Int(u32(a + 4)), raw = u32(a + 8), dataType = b[min(a + 15, b.count - 1)], data = u32(a + 16)
                        let attrName = n < strings.count ? strings[n] : ""
                        let res = n < resIDs.count ? resIDs[n] : 0
                        func str() -> String? {
                            if raw != 0xFFFF_FFFF, Int(raw) < strings.count { return strings[Int(raw)] }
                            if dataType == 0x03, Int(data) < strings.count { return strings[Int(data)] }
                            return nil
                        }
                        if attrName == "package" { m.package = str() ?? "" }
                        else if attrName == "versionCode" || res == versionCodeRes {
                            if dataType == 0x10 || dataType == 0x11 { m.versionCode = Int(Int32(bitPattern: data)) }
                            else if let s = str() { m.versionCode = Int(s) }
                        } else if attrName == "versionName" || res == versionNameRes { m.versionName = str() }
                    }
                    return m.package.isEmpty ? nil : m
                }
            default: break
            }
            o += size
        }
        return nil
    }

    /// Un elemento di un XML binario con i suoi attributi (per manifest e icone adattive).
    public struct Element: Sendable {
        public struct Attr: Sendable {
            public let name: String
            public let resID: UInt32
            public let dataType: UInt8
            public let data: UInt32
            public let string: String?
        }
        public let name: String
        public let depth: Int
        public let attrs: [Attr]
        public func attr(_ name: String, res: UInt32 = 0) -> Attr? {
            attrs.first { $0.name == name || (res != 0 && $0.resID == res) }
        }
    }

    /// Tutti gli elementi del documento, nell'ordine, con la profondità.
    public static func elements(_ d: Data) -> [Element] {
        let b = [UInt8](d)
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> UInt32 {
            o + 3 < b.count ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 : 0
        }
        guard b.count > 8, u16(0) == 0x0003 else { return [] }
        var strings: [String] = [], resIDs: [UInt32] = [], out: [Element] = []
        var depth = 0
        var o = u16(2)
        while o + 8 <= b.count {
            let type = u16(o), hsize = u16(o + 2), size = Int(u32(o + 4))
            guard size >= 8, o + size <= b.count else { break }
            switch type {
            case 0x0001:
                let count = Int(u32(o + 8)), flags = u32(o + 16), start = Int(u32(o + 20))
                for i in 0..<count { strings.append(readString(b, at: o + start + Int(u32(o + hsize + i * 4)), utf8: flags & 0x100 != 0)) }
            case 0x0180:
                resIDs = (0..<((size - hsize) / 4)).map { u32(o + hsize + $0 * 4) }
            case 0x0102:
                let nameIdx = Int(u32(o + 20))
                let attrStart = u16(o + 24), attrSize = u16(o + 26), attrCount = u16(o + 28)
                var attrs: [Element.Attr] = []
                for k in 0..<attrCount {
                    let a = o + 16 + attrStart + k * attrSize
                    let n = Int(u32(a + 4)), raw = u32(a + 8), dt = b[min(a + 15, b.count - 1)], data = u32(a + 16)
                    var str: String?
                    if raw != 0xFFFF_FFFF, Int(raw) < strings.count { str = strings[Int(raw)] }
                    else if dt == 0x03, Int(data) < strings.count { str = strings[Int(data)] }
                    attrs.append(.init(name: n < strings.count ? strings[n] : "", resID: n < resIDs.count ? resIDs[n] : 0,
                                       dataType: dt, data: data, string: str))
                }
                out.append(Element(name: nameIdx < strings.count ? strings[nameIdx] : "", depth: depth, attrs: attrs))
                depth += 1
            case 0x0103:
                depth -= 1
            default: break
            }
            o += size
        }
        return out
    }

    static func readString(_ b: [UInt8], at o: Int, utf8: Bool) -> String {
        guard o < b.count else { return "" }
        if utf8 {
            var p = o
            // lunghezza in caratteri UTF-16, poi in byte UTF-8 (1 o 2 byte ciascuna)
            if b[p] & 0x80 != 0 { p += 2 } else { p += 1 }
            guard p < b.count else { return "" }
            var len = Int(b[p]); p += 1
            if len & 0x80 != 0, p < b.count { len = (len & 0x7F) << 8 | Int(b[p]); p += 1 }
            guard p + len <= b.count else { return "" }
            return String(decoding: b[p..<(p + len)], as: UTF8.self)
        } else {
            guard o + 1 < b.count else { return "" }
            var len = Int(b[o]) | Int(b[o + 1]) << 8
            var p = o + 2
            if len & 0x8000 != 0, p + 1 < b.count { len = (len & 0x7FFF) << 16 | Int(b[p]) | Int(b[p + 1]) << 8; p += 2 }
            guard p + len * 2 <= b.count else { return "" }
            var units: [UInt16] = []
            units.reserveCapacity(len)
            for i in 0..<len { units.append(UInt16(b[p + i * 2]) | UInt16(b[p + i * 2 + 1]) << 8) }
            return String(decoding: units, as: UTF16.self)
        }
    }
}
