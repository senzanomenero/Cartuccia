import SwiftUI
import ADBKit

/// Barra laterale: solo il Thor. Memorie, cartella ROM, console (con icona, giochi e spazio), preferiti.
/// Le righe sono pulsanti (più affidabili della selezione di List) e accettano i rilasci.
struct SidebarView: View {
    @EnvironmentObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var library = ConsoleLibrary.shared
    @AppStorage("sidebarShowEmptyConsoles") private var showEmpty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Thor: fisso, non scorre (la barra di scorrimento non gli toglie spazio).
            VStack(alignment: .leading, spacing: 2) {
                SidebarHeader(title: L("Thor"))
                if let serial = model.serial {
                    ThorSidebarCard(model: model).padding(.bottom, 2)
                    ForEach(device.volumes) { v in
                        let p = Place(source: .device(serial), path: v.volume.path)
                        SidebarButton(model: model, place: p,
                                      title: v.volume.kind == .sdCard ? "microSD" : L("Memoria interna"),
                                      detail: v.info.map { L("\(Int((Double($0.free) / 1e9).rounded())) GB") },
                                      help: v.info.map { L("\(fmtSize($0.free)) liberi su \(fmtSize($0.total))") }, large: true) {
                            SidebarTileIcon(symbol: v.volume.kind == .sdCard ? "sdcard.fill" : "internaldrive.fill", tiled: true)
                        }
                    }
                    ForEach(device.volumes.compactMap(\.romRoot), id: \.self) { root in
                        SidebarButton(model: model, place: Place(source: .device(serial), path: root),
                                      title: L("Cartella ROM"), detail: L("\(library.nonEmpty.count) console"), large: true) {
                            CartridgeSlotIcon(tiled: true)
                        }
                    }
                    StreamSidebarRow(model: model)
                    CartucciaSidebarRow(model: model)   // sempre l'ultima prima delle console
                } else {
                    Label(statusText, systemImage: "cable.connector.slash")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 6)
            .padding(.bottom, 8)

            // Console e preferiti: solo questa parte scorre, con la freccetta e la dissolvenza delle schede del Thor.
            ScrollViewReader { proxy in
            ThorScroll {
            VStack(alignment: .leading, spacing: 2) {
                if let serial = model.serial, !library.folders.isEmpty {
                    // Intestazione come riga normale: «Tutte» finisce esattamente dove finiscono i numeri sotto.
                    HStack {
                        Text("Consoles").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button(showEmpty ? "Solo con giochi" : "Tutte") { showEmpty.toggle() }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 2).padding(.bottom, 2)
                    // Dalla console con più giochi a quella con meno.
                    ForEach(sortedConsoles) { f in
                        SidebarButton(model: model, place: Place(source: .device(serial), path: f.path),
                                      title: f.displayName,
                                      detail: f.games > 0 ? "\(f.games)" : nil,
                                      help: L("\(f.path)\n\(f.games) giochi · \(f.updates) update · \(f.dlcs) DLC · \(fmtSize(f.size))")) {
                            ConsoleIcon(folderName: f.name, size: 18)
                        }
                        .id(f.path)
                    }
                }

                let favs = model.favorites.filter(\.source.isDevice)
                if !favs.isEmpty, let serial = model.serial {
                    SidebarHeader(title: L("Preferiti"))
                        .padding(.horizontal, 6)
                        .padding(.top, 8)
                    ForEach(favs, id: \.self) { f in
                        SidebarButton(model: model, place: Place(source: .device(serial), path: f.path),
                                      title: RemotePath.name(f.path), detail: nil) {
                            Image(systemName: "star")
                        }
                        .id(f.path)
                        .contextMenu { Button("Rimuovi dai preferiti") { model.toggleFavorite(f) } }
                    }
                }
            }
            .padding(.horizontal, Self.sideInset)
            }
            // la riga con il fuoco della tastiera resta in vista
            .onChange(of: nav.sidebarFocus) { _, id in
                if let id, !id.hasPrefix("#") { withAnimation(.smooth(duration: 0.15)) { proxy.scrollTo(id) } }
            }
            }
        }
        .onChange(of: keyOrder, initial: true) { _, o in KeyNav.shared.sidebarOrder = o }
    }

    @ObservedObject private var nav = KeyNav.shared

    /// Dalla console con più giochi a quella con meno.
    var sortedConsoles: [ConsoleFolder] {
        (showEmpty ? library.consoles : library.nonEmpty)
            .sorted { $0.games != $1.games ? $0.games > $1.games : $0.displayName < $1.displayName }
    }

    /// Ordine delle righe per le frecce della tastiera (come appaiono dall'alto in basso).
    var keyOrder: [String] {
        guard model.serial != nil else { return [] }
        var ids = [KeyNav.thorID]
        ids += device.volumes.map(\.volume.path)
        ids += device.volumes.compactMap(\.romRoot)
        ids.append(KeyNav.streamID)
        ids.append(KeyNav.cartucciaID)
        if !library.folders.isEmpty { ids += sortedConsoles.map(\.path) }
        ids += model.favorites.filter(\.source.isDevice).map(\.path)
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Margine orizzontale delle righe fuori dalla lista, uguale a quello della lista della barra laterale.
    static let sideInset: CGFloat = 20

    var statusText: String {
        switch device.status {
        case .unauthorized: return L("Tocca «Consenti» sul Thor")
        case .adbMissing: return L("adb non installato")
        case .offline: return L("Thor offline")
        default: return L("Non collegato")
        }
    }
}

/// Riga della barra laterale: apre la posizione al clic, evidenzia quella corrente, accetta rilasci.
struct SidebarButton<Icon: View>: View {
    @ObservedObject var model: ExplorerModel
    let place: Place
    let title: String
    let detail: String?
    var help: String? = nil
    var large = false
    @ViewBuilder let icon: () -> Icon
    @State private var targeted = false
    @State private var hovering = false

    /// Righe grandi in cima (Ayn Thor, memorie, Cartella ROM, Cartuccia): icona e testo più grandi.
    static var bigIcon: CGFloat { 30 }
    static var bigFont: Font { .system(size: 14, weight: .semibold) }

    var isCurrent: Bool { model.thorPanel == nil && model.place?.path == place.path && model.place?.source == place.source }

    var body: some View {
        Button { instant { model.navigate(to: place) } } label: {
            HStack(spacing: 8) {
                icon()
                    .frame(width: large ? Self.bigIcon : 20, height: large ? Self.bigIcon : 20)
                    .foregroundStyle(isCurrent ? Color.white : Color.cartuccia)
                Text(title).font(large ? Self.bigFont : .body).lineLimit(1).minimumScaleFactor(large ? 1 : 0.82).truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(isCurrent ? Color.white.opacity(0.85) : .secondary)
                }
            }
            .padding(.vertical, large ? 4 : 3)
            .padding(.horizontal, 6)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isCurrent ? Color.white : Color.primary)
            .background(isCurrent ? Color.cartuccia
                        : (targeted ? Color.cartuccia.opacity(0.2) : (hovering ? Color.primary.opacity(0.06) : .clear)),
                        in: RoundedRectangle(cornerRadius: large ? 9 : 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SidebarKeyFocus(id: place.path, radius: large ? 9 : 6))
        .onHover { hovering = $0 }
        .help(help ?? place.path)
        .itemDrop(model, targeted: $targeted) { model.handleDrop($0, into: place) }
    }
}


/// Intestazione di sezione della barra laterale (stesso stile per Thor, Console, Preferiti).
struct SidebarHeader: View {
    let title: String
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.bottom, 2)
    }
}

/// Voce «Cartuccia»: le impostazioni dell'app come pagina nella finestra (accanto ad Ayn Thor e alle memorie).
struct CartucciaSidebarRow: View {
    @ObservedObject var model: ExplorerModel
    @AppStorage(AppIconChoice.key) private var iconChoice = AppIconChoice.standard.rawValue
    @State private var hovering = false

    var body: some View {
        let current = model.thorPanel == .cartuccia
        Button { instant { model.thorPanel = .cartuccia } } label: {
            HStack(spacing: 8) {
                let _ = iconChoice
                Image(nsImage: AppIconChoice.current.image ?? NSApp.applicationIconImage)
                    .resizable().scaledToFit()
                    .frame(width: SidebarButton<EmptyView>.bigIcon, height: SidebarButton<EmptyView>.bigIcon)
                Text("Cartuccia").font(SidebarButton<EmptyView>.bigFont).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "gearshape.fill").font(.system(size: 13))
                    .foregroundStyle(current ? Color.white.opacity(0.85) : .secondary)
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .foregroundStyle(current ? Color.white : Color.primary)
            .background(current ? Color.cartuccia : (hovering ? Color.primary.opacity(0.06) : .clear),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SidebarKeyFocus(id: KeyNav.cartucciaID))
        .onHover { hovering = $0 }
        .help("Impostazioni di Cartuccia (⌘,)")
    }
}

/// Icona «da app» per le voci in cima alla barra laterale: stessa sagoma delle icone di Ayn Thor e Cartuccia
/// (il corpo occupa l'82% del riquadro, come nelle icone di macOS).
struct SidebarTile<Content: View>: View {
    /// Il riquadro dell'icona dell'app (Classica Indaco): fondo delle icone predefinite.
    static var indigo: (Color, Color) { (Color(hex: 0x5C5294), Color(hex: 0x2F2860)) }
    let colors: (Color, Color)
    @ViewBuilder var content: (CGFloat) -> Content
    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height) * 0.82
            RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [colors.0, colors.1], startPoint: .top, endPoint: .bottom))
                .overlay(content(side))
                .overlay(RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).stroke(.white.opacity(0.2), lineWidth: 0.5))
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.3), radius: side * 0.06, y: side * 0.03)
                .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Icona senza riquadro: solo il disegno, nei bianchi della C del logo (come la cartuccia della Cartella ROM).
struct SidebarTileIcon: View {
    let symbol: String
    /// Barra laterale: sul riquadro indaco; altrove (barra del percorso) solo il disegno.
    var tiled = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let whites = [Color(hex: 0xF5F4EF), Color(hex: 0xD3D0C6)]
        if tiled {
            SidebarTile(colors: SidebarTile<EmptyView>.indigo) { side in
                Image(systemName: symbol).resizable().scaledToFit()
                    .foregroundStyle(LinearGradient(colors: whites, startPoint: .top, endPoint: .bottom))
                    .frame(width: side * 0.56, height: side * 0.56)
            }
        } else {
            // Su fondo chiaro il disegno passa all'indaco, altrimenti non si vedrebbe.
            let c: [Color] = scheme == .light ? [Color(hex: 0x6F65C2), Color(hex: 0x3B3473)] : whites
            GeometryReader { g in
                Image(systemName: symbol)
                    .resizable().scaledToFit()
                    .foregroundStyle(LinearGradient(colors: c, startPoint: .top, endPoint: .bottom))
                    .frame(width: g.size.width * 0.82, height: g.size.height * 0.82)
                    .frame(width: g.size.width, height: g.size.height)
            }
        }
    }
}

/// La cartuccia finale dell'animazione d'avvio (sagoma esatta, contatti dorati in basso), ritagliata sui suoi bordi.
struct FinalCartridge: View {
    nonisolated static let piece = PieceGeometry.path(turn: 1, extend: 1)
    static let pins: Path = {
        var p = Path()
        for i in 0..<11 { p.addRect(CGRect(x: 759.09, y: 615.11 + CGFloat(i) * 15.727, width: 43.94, height: 10.41)) }
        return p.applying(PieceGeometry.transform(turn: 1))
    }()
    nonisolated static let bounds = piece.boundingRect

    struct Fit: Shape {
        let path: Path
        func path(in r: CGRect) -> Path {
            let b = FinalCartridge.bounds
            let s = min(r.width / b.width, r.height / b.height)
            return path
                .applying(CGAffineTransform(translationX: -b.minX, y: -b.minY))
                .applying(CGAffineTransform(scaleX: s, y: s))
                .applying(CGAffineTransform(translationX: r.midX - b.width * s / 2, y: r.midY - b.height * s / 2))
        }
    }

    var body: some View {
        ZStack {
            // Stessi colori della C nell'icona dell'app (bianco caldo) e pin dorati: si abbina al logo.
            Fit(path: Self.piece).fill(LinearGradient(colors: [Color(hex: 0xF5F4EF), Color(hex: 0xD3D0C6)], startPoint: .top, endPoint: .bottom))
            Fit(path: Self.pins).fill(LinearGradient(colors: [Color(hex: 0xF8DC7A), Color(hex: 0xC4941C)], startPoint: .top, endPoint: .bottom))
        }
        .aspectRatio(Self.bounds.width / Self.bounds.height, contentMode: .fit)
        .shadow(color: .black.opacity(0.28), radius: 1.2, y: 0.8)
    }
}

/// Cartella ROM: la cartuccia finale dell'animazione d'avvio; con `tiled` sul riquadro indaco (barra laterale).
struct CartridgeSlotIcon: View {
    var tiled = false
    var body: some View {
        if tiled {
            SidebarTile(colors: SidebarTile<EmptyView>.indigo) { side in
                FinalCartridge().frame(width: side * 0.52, height: side * 0.52)
            }
        } else {
            GeometryReader { g in
                FinalCartridge()
                    .frame(width: g.size.width * 0.8, height: g.size.height * 0.8)
                    .frame(width: g.size.width, height: g.size.height)
            }
        }
    }
}

/// Cambio di pagina istantaneo: nessuna animazione (né del contenuto né della barra degli strumenti).
@MainActor func instant(_ change: () -> Void) {
    var t = Transaction()
    t.disablesAnimations = true
    t.animation = nil
    withTransaction(t, change)
}
