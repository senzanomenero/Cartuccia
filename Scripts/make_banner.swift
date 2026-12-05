// Disegna le immagini di GitHub (README e release): swift Scripts/make_banner.swift <icona.png> <cartella>
//   banner.png     icona del Dock, titolo e sottotitolo, a filo a sinistra
//   banner-compact.png  lo stesso, per una larghezza di 480
//   signature.png  firma «senzanomenero.», per una larghezza di 140
//   developed-by.png  «Developed by senzanomenero.» su un'unica linea di base, per un'altezza di 44 (come il pulsante Ko-fi accanto)
//   download.png   pulsante «Download for macOS», per un'altezza di 44
// Le misure in pixel sono il doppio di quelle mostrate (144 dpi): anche senza «width» restano contenute.
// Sfondo trasparente e un solo file per i due temi di GitHub: i colori dei testi hanno lo stesso contrasto
// sul bianco e sul fondo scuro (0D1117), stampato a fine disegno.
import SwiftUI
import AppKit

func c(_ h: UInt32) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
let indigo: UInt32 = 0x786DCB, gray: UInt32 = 0x79798A, lavender: UInt32 = 0x8A80D8

struct Banner: View {
    let icon: NSImage
    var body: some View {
        HStack(spacing: 22) {
            // il riquadro occupa 823/1024 dell'icona: via i margini vuoti, così parte a filo (resta l'ombra in basso)
            Image(nsImage: icon).resizable().interpolation(.high)
                .frame(width: 168, height: 168).frame(width: 137, height: 148)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Text("Cartuccia").fontWeight(.bold))\(Text(" — for Mac").fontWeight(.medium))")
                    .font(.system(size: 58, design: .rounded)).foregroundStyle(c(indigo))
                Text("ROM manager for the AYN Thor · optimized for Cocoon")
                    .font(.system(size: 24.5, weight: .semibold, design: .rounded)).foregroundStyle(c(gray))
            }
            .fixedSize()
        }
        .padding(.trailing, 4)
    }
}

/// «senzanome» un po' più spesso dell'originale: a taglia ridotta il sottile sparirebbe.
struct Signature: View {
    var body: some View {
        Text("\(Text(verbatim: "senzanome").fontWeight(.medium))\(Text(verbatim: "nero").fontWeight(.heavy))\(Text(verbatim: ".").fontWeight(.heavy).foregroundColor(c(lavender)))")
            .font(.system(size: 36, design: .rounded)).kerning(-0.3).foregroundStyle(c(gray))
            .fixedSize().padding(.horizontal, 1)
    }
}

struct DevelopedBy: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: "Developed by").font(.system(size: 18, weight: .medium, design: .rounded)).foregroundStyle(c(gray))
            Text("\(Text(verbatim: "senzanome").fontWeight(.medium))\(Text(verbatim: "nero").fontWeight(.heavy))\(Text(verbatim: ".").fontWeight(.heavy).foregroundColor(c(lavender)))")
                .font(.system(size: 24, design: .rounded)).kerning(-0.2).foregroundStyle(c(gray))
        }
        .fixedSize()
        .frame(height: 44)
    }
}

struct DownArrow: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY * 0.66))
        p.move(to: CGPoint(x: r.maxX * 0.22, y: r.maxY * 0.38)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY * 0.66))
        p.addLine(to: CGPoint(x: r.maxX * 0.78, y: r.maxY * 0.38))
        p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

/// Stessi colori del riquadro dell'icona, stessa altezza e raggio del pulsante Ko-fi.
struct Download: View {
    var body: some View {
        HStack(spacing: 11) {
            DownArrow().stroke(.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)).frame(width: 15, height: 16)
            Text(verbatim: "Download for macOS").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        .fixedSize().padding(.horizontal, 18).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(LinearGradient(colors: [c(0x6F64B4), c(0x4A4085)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
    }
}

/// Toglie le righe e le colonne vuote attorno al disegno.
func trimmed(_ img: CGImage) -> CGImage {
    let rep = NSBitmapImageRep(cgImage: img)
    var x0 = rep.pixelsWide, x1 = 0, y0 = rep.pixelsHigh, y1 = 0
    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 {
        x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
    } }
    return img.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1))!
}

func scaled(_ img: CGImage, _ w: Int) -> CGImage {
    let h = Int((Double(img.height) * Double(w) / Double(img.width)).rounded())
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

func contrast(_ h: UInt32, _ bg: UInt32) -> Double {
    func lum(_ h: UInt32) -> Double {
        let v = [16, 8, 0].map { s -> Double in let x = Double(h >> UInt32(s) & 255) / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
    }
    let a = lum(h), b = lum(bg)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

MainActor.assumeIsolated {
    let a = CommandLine.arguments
    @MainActor func save(_ v: some View, _ scale: CGFloat, _ name: String, width: Int? = nil, trim: Bool = true) {
        let r = ImageRenderer(content: v); r.scale = scale; r.isOpaque = false
        var img = trim ? trimmed(r.cgImage!) : r.cgImage!
        if let width { img = scaled(img, width) }
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = NSSize(width: Double(img.width) / 2, height: Double(img.height) / 2)
        try! rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: a[2]).appendingPathComponent(name))
        print(name, img.width, "x", img.height)
    }
    save(Banner(icon: NSImage(contentsOfFile: a[1])!), 2, "banner.png")
    save(Banner(icon: NSImage(contentsOfFile: a[1])!), 2, "banner-compact.png", width: 960)
    save(Signature(), 4, "signature.png", width: 280)
    save(DevelopedBy(), 2, "developed-by.png", trim: false)
    save(Download(), 2, "download.png", trim: false)
    for (n, h) in [("indaco", indigo), ("grigio", gray), ("lavanda", lavender)] {
        print(n, String(format: "chiaro %.2f  scuro %.2f", contrast(h, 0xFFFFFF), contrast(h, 0x0D1117)))
    }
}
