import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// Finestra Impostazioni (usata quando il Thor non è collegato): la stessa pagina «Cartuccia» della barra laterale.
struct SettingsView: View {
    var body: some View {
        CartucciaPage()
            .background(ThorBackdrop())
            .frame(width: 940, height: 760)
            .preferredColorScheme(.dark)
    }
}

struct ConversionSettingsView: View {
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var center = ConversionCenter.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @State private var keysMessage: String?
    @State private var importing = false
    @State private var tempSize: Int64 = 0

    /// Quanto Cartuccia consiglia davvero ogni conversione, per gli emulatori più usati.
    static func advice(_ r: ConversionRule) -> String {
        switch r.id {
        case "switch-nsz": return L("necessaria · Eden non legge gli NSZ")
        case "switch-xcz": return L("necessaria · Eden non legge gli XCZ")
        case "ps2-chd": return L("consigliata · NetherSX2 legge i CHD e occupano meno")
        case "cd-chd": return L("consigliata · un file solo al posto di .cue e tracce")
        case "dolphin-rvz": return L("consigliata · formato nativo di Dolphin")
        case "psp-chd": return L("facoltativa")
        case "cart-zip": return L("facoltativa · solo dove la cartella accetta .zip")
        case "extract-7z": return L("solo se l'emulatore non legge l'archivio")
        default: return r.when == .unsupported ? L("necessaria") : L("facoltativa")
        }
    }

    var body: some View {
        let rules = center.config.rules
        let big = rules.first { $0.id == "cd-chd" }
        let optional = rules.filter { $0.when == .optional && $0.id != big?.id }
        let necessary = rules.filter { $0.when == .unsupported }
        return Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                SettingsCard(title: L("Strumenti"), symbol: "wrench.and.screwdriver", color: ThorHome.green,
                                 summary: L("Programmi sul Mac usati da Cartuccia"), index: 0) {
                ToolsCardContent()
            }
                VStack(spacing: 14) {
                    SettingsCard(title: L("Chiavi Switch"), symbol: "key.fill", color: ThorHome.yellow,
                                 summary: L("prod.keys per NSZ e XCZ"), index: 1) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        Image(systemName: center.keysPath == nil ? "key.slash" : "checkmark.circle.fill")
                            .foregroundStyle(center.keysPath == nil ? .orange : .green)
                        Text(center.keysPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? L("Nessun file prod.keys: serve per convertire NSZ/XCZ."))
                            .font(.caption).foregroundStyle(.white.opacity(0.7)).textSelection(.enabled)
                    }
                    HStack {
                        Button(importing ? L("Cerco…") : L("Importa dal Thor")) { importKeys() }
                            .disabled(device.client == nil || importing)
                            .help("Cerca prod.keys sul Thor (per esempio nella cartella switch) e lo copia nella cartella dati di Cartuccia")
                        Button("Scegli file…") { center.chooseKeys() }
                    }
                    .controlSize(.small)
                    if let m = keysMessage { Text(m).font(.caption).foregroundStyle(.white.opacity(0.6)) }
                    Text("Usa solo le chiavi della tua Switch: Cartuccia non ne include e non ne scarica. Restano sul Mac e vengono passate solo a nsz.")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                }
            }
                    .fixedSize(horizontal: false, vertical: true)   // alta quanto il suo contenuto
                    SettingsCard(title: L("Opzioni"), symbol: "slider.horizontal.3", color: ThorHome.blue,
                                          summary: L("Come lavorano le conversioni"), index: 3) {
            VStack(alignment: .leading, spacing: 10) {
                Stepper("Conversioni in parallelo: \(center.settings.parallel)",
                        value: $center.settings.parallel, in: 1...6)
                Toggle("Dopo conversione e trasferimento riusciti, sposta gli originali nel Cestino",
                       isOn: $center.settings.deleteOriginals).toggleStyle(.cartucciaSwitch)
                HStack {
                    Button("Modifica le regole…") {
                        _ = ConversionStore.loadConfig()
                        NSWorkspace.shared.open(ConversionStore.configURL)
                    }
                    Button("Ricarica le regole") { center.reloadConfig() }
                    Spacer()
                    Text("Temporanei: \(fmtSize(tempSize))").font(.caption).foregroundStyle(.white.opacity(0.6))
                    Button("Svuota") {
                        try? FileManager.default.removeItem(at: ConversionCenter.workRoot)
                        tempSize = 0
                    }
                }
                .controlSize(.small)
            }
        }
                }
            }
            GridRow {
                VStack(spacing: 14) {
                    ForEach(Array(necessary.enumerated()), id: \.element.id) { k, r in ruleCard(r, index: 4 + k, compact: true) { EmptyView() } }
                }
                VStack(spacing: 14) {
                    ForEach(Array(optional.enumerated()), id: \.element.id) { k, r in ruleCard(r, index: 4 + k, compact: true) { EmptyView() } }
                }
            }
            if let big {
                GridRow { cdCard(big).gridCellColumns(2) }
            }
        }
        .onAppear { tempSize = Self.folderSize(ConversionCenter.workRoot) }
    }

    // MARK: dischi CD: interruttore generale + caselle per console (ricordate)

    @AppStorage("convMaster-cd-chd") private var cdMaster = false
    @AppStorage("convSel-cd-chd") private var cdSelRaw = "\u{1}"   // \u{1} = mai scelto: la prima accensione le prende tutte

    func cdSelection(_ all: [String]) -> Set<String> {
        cdSelRaw == "\u{1}" ? Set(all) : Set(cdSelRaw.split(separator: ",").map(String.init))
    }

    /// Accende/spegne la regola sulle console scelte; le caselle restano in memoria tra un'accensione e l'altra.
    func applyCD(_ rule: ConversionRule, folders: [String], master: Bool, selection: Set<String>) {
        cdSelRaw = selection.sorted().joined(separator: ",")
        cdMaster = master
        for f in folders { center.setEnabled(rule, folder: f, master && selection.contains(f)) }
    }

    func cdCard(_ rule: ConversionRule) -> some View {
        let folders = library.consoles.filter { rule.applies(toSystem: $0.system) }
        let names = folders.map(\.name)
        let sel = cdSelection(names)
        let master = Binding(get: { cdMaster }, set: { applyCD(rule, folders: names, master: $0, selection: sel) })
        return SettingsCard(title: rule.name, symbol: "opticaldisc", color: Color(hex: 0x8A80D8),
                            summary: Self.advice(rule) + L(" · scegli le console"), index: 7,
                            accessory: AnyView(Toggle("", isOn: master).labelsHidden().toggleStyle(.cartucciaSwitchOnly))) {
            ThorScroll {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: 3),
                          alignment: .leading, spacing: 8) {
                    ForEach(folders) { f in
                        Toggle(isOn: Binding(get: { sel.contains(f.name) }, set: { on in
                            var s2 = sel
                            if on { s2.insert(f.name) } else { s2.remove(f.name) }
                            applyCD(rule, folders: names, master: cdMaster, selection: s2)
                        })) {
                            HStack(spacing: 6) {
                                ConsoleIcon(folderName: f.name, size: 18)
                                Text(f.displayName).font(.callout).lineLimit(1)
                                if f.games > 0 { Text("\(f.games)").font(.caption).foregroundStyle(.white.opacity(0.5)) }
                            }
                        }
                        .toggleStyle(.cartucciaCheckbox)
                        .opacity(cdMaster ? 1 : 0.5)
                    }
                }
            }
            .frame(height: 140)
        }
    }

    /// Blocco di una regola: interruttore nel titolo (accende/spegne la regola per le console del Thor a cui si applica,
    /// o per tutte quelle della regola se sul Thor non ce ne sono ancora), consiglio come sottotitolo.
    func ruleCard<C: View>(_ rule: ConversionRule, index: Int, compact: Bool = false, @ViewBuilder content: () -> C) -> some View {
        let present = consoles(for: rule).map(\.name)
        let keys = rule.systems.contains("*") ? ["*"] : (present.isEmpty ? rule.systems : present)
        let all = Binding(get: { keys.allSatisfy { center.settings.isEnabled(rule, folder: $0) } },
                          set: { on in keys.forEach { center.setEnabled(rule, folder: $0, on) } })
        return SettingsCard(title: rule.name, symbol: rule.when == .unsupported ? "exclamationmark.arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath",
                            color: rule.when == .unsupported ? ThorHome.red : Color(hex: 0x8A80D8),
                            summary: Self.advice(rule), index: index,
                            accessory: AnyView(Toggle("", isOn: all).labelsHidden().toggleStyle(.cartucciaSwitchOnly)),
                            compact: compact, content: content)
    }

    /// Console del Thor (con systeminfo.txt) a cui la regola si applica.
    func consoles(for rule: ConversionRule) -> [ConsoleFolder] {
        library.nonEmpty.filter { rule.applies(toSystem: $0.system) }   // solo console con giochi
    }

    @ViewBuilder
    func ruleToggle(_ rule: ConversionRule, folder: String, label: String, icon: String? = nil,
                    supported: [String] = []) -> some View {
        let on = Binding(get: { center.settings.isEnabled(rule, folder: folder) },
                         set: { center.setEnabled(rule, folder: folder, $0) })
        HStack {
            if let icon { ConsoleIcon(folderName: icon, size: 18) }
            Text(label).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: on).labelsHidden().toggleStyle(.cartucciaSwitchOnly).controlSize(.small)
        }
    }

    func importKeys() {
        guard let c = device.client else { return }
        importing = true
        Task {
            do {
                let from = try await center.importKeysFromThor(c)
                keysMessage = L("Importato da \(from).")
            } catch {
                keysMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
            importing = false
        }
    }

    static func folderSize(_ u: URL) -> Int64 {
        var t: Int64 = 0
        let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey])
        while let f = en?.nextObject() as? URL { t += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return t
    }
}


/// Impostazioni → Aspetto: intensità del Liquid Glass del pannello Gioco.
/// Tema dell'app: segue macOS oppure sempre chiaro / sempre scuro.
enum AppTheme: String {
    case system, light, dark
    /// Tema scelto in Cartuccia → Aspetto: foglio delle cartelle e schermata senza Thor.
    /// La finestra con il Thor resta comunque scura (sfondo indaco).
    static let key = "sheetTheme"
    @MainActor static var current: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    @MainActor static func apply() {
        SystemAppearance.shared.update()
        switch current {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Icona dell'app scelta in Impostazioni → Aspetto. Le immagini stanno in `Contents/Resources/AppIcons/<id>.png`
/// (Scripts/make_app_icons.sh). Si applica al Dock subito e al Finder come icona personalizzata del bundle
/// (resta anche ad app chiusa; `build.sh` ricrea il bundle, quindi all'avvio si riapplica).
enum AppIconChoice: String, CaseIterable, Identifiable {
    case classicIndigo = "classic-indigo", classicLight = "classic-light", classicWarm = "classic-warm", classicNight = "classic-night"
    case thorRainbow = "thor-rainbow", thorWhite = "thor-white", thorBlack = "thor-black", thorPurple = "thor-purple"
    static let key = "appIcon"
    static let standard = AppIconChoice.classicIndigo
    var id: String { rawValue }
    var isThor: Bool { rawValue.hasPrefix("thor") }
    var label: String {
        switch self {
        case .classicIndigo: L("Indaco")
        case .classicLight: L("Chiaro")
        case .classicWarm: L("Grigio caldo")
        case .classicNight: L("Notte")
        case .thorRainbow: L("Rainbow")
        case .thorWhite: L("White")
        case .thorBlack: L("Black")
        case .thorPurple: L("Purple")
        }
    }
    /// Immagini lette una volta sola (prima si rileggevano 8 PNG da 1024 px a ogni ridisegno: navigazione lenta).
    @MainActor private static var imageMemo: [AppIconChoice: NSImage] = [:]
    @MainActor var image: NSImage? {
        if let m = Self.imageMemo[self] { return m }
        let img = Bundle.main.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons").flatMap { NSImage(contentsOf: $0) }
        if let img { Self.imageMemo[self] = img }
        return img
    }
    /// Colori dell'avvio: sfondo e logo come nell'icona scelta.
    var splash: (bg1: UInt32, bg2: UInt32, logo1: UInt32, logo2: UInt32) {
        switch self {
        case .classicIndigo: (0x5C5294, 0x2F2860, 0xF5F4EF, 0xD3D0C6)
        case .classicLight: (0xFBFBF8, 0xCFD0C9, 0x55595E, 0x1F2123)
        case .classicWarm: (0xDEDBD0, 0xB3AFA2, 0x5C5294, 0x2F2860)
        case .classicNight: (0x3A3366, 0x14112B, 0xD9D5EE, 0x9F99C4)
        case .thorRainbow, .thorWhite, .thorBlack, .thorPurple: (0x3D367A, 0x120F30, 0xF2F1EC, 0xC3C0D8)
        }
    }
    /// Testi chiari sugli sfondi scuri.
    var splashDark: Bool { ![.classicLight, .classicWarm].contains(self) }

    /// Icona del Dock: solo le classiche (una vecchia scelta «Ayn Thor» torna all'indaco).
    static var current: AppIconChoice {
        let c = AppIconChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? standard
        return c.isThor ? standard : c
    }
    /// Icona del Thor nella barra laterale e nella panoramica (solo le varianti Ayn Thor).
    static let thorKey = "thorIcon"
    @MainActor static var thor: AppIconChoice { ThorIconStore.shared.choice }

    /// Icona mentre l'app è aperta (Dock, ⌘Tab, Informazioni), riapplicata a ogni avvio. Il pacchetto dell'app NON si tocca mai:
    /// scriverci dentro ne romperebbe la firma.
    @MainActor static func apply() {
        guard let img = current.image else { return }   // es. `swift run` senza bundle: niente da fare
        NSApp.applicationIconImage = img
    }
}

struct AppIconPicker: View {
    @AppStorage(AppIconChoice.key) private var choice = AppIconChoice.standard.rawValue
    @ObservedObject var thorStore = ThorIconStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row(L("Icona nel Dock"), AppIconChoice.allCases.filter { !$0.isThor }, selected: AppIconChoice.current.rawValue) {
                choice = $0.rawValue
                AppIconChoice.apply()
            }
            Text("L'icona scelta vale mentre Cartuccia è aperta; nel Finder resta quella standard.")
                .font(.caption2).foregroundStyle(.white.opacity(0.4)).fixedSize(horizontal: false, vertical: true)
            row(L("Icona di AYN Thor"), AppIconChoice.allCases.filter(\.isThor), selected: thorStore.choice.rawValue) {
                thorStore.choice = $0
            }
        }
    }

    private func row(_ title: String, _ items: [AppIconChoice], selected: String, pick: @escaping (AppIconChoice) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.55)).textCase(.uppercase)
            HStack(spacing: 10) {
                ForEach(items) { c in
                    Button { pick(c) } label: {
                        VStack(spacing: 5) {
                            Group {
                                if let img = c.image { Image(nsImage: img).resizable().scaledToFit() }
                                else { RoundedRectangle(cornerRadius: 12).fill(.quaternary) }
                            }
                            .padding(4)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 110)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(selected == c.rawValue ? Color.cartuccia.opacity(0.22) : .clear))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selected == c.rawValue ? Color.cartuccia : .white.opacity(0.08), lineWidth: selected == c.rawValue ? 2 : 1))
                            Text(c.label).font(.caption)
                                .foregroundStyle(selected == c.rawValue ? .white : .white.opacity(0.6))
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}



/// Icona del Thor scelta (varianti Ayn Thor): immagini già caricate, così il cambio è istantaneo ovunque.
@MainActor
final class ThorIconStore: ObservableObject {
    static let shared = ThorIconStore()
    private let images: [AppIconChoice: NSImage]
    @Published var choice: AppIconChoice {
        didSet { UserDefaults.standard.set(choice.rawValue, forKey: AppIconChoice.thorKey) }
    }
    var image: NSImage? { images[choice] }
    func image(_ c: AppIconChoice) -> NSImage? { images[c] }

    private init() {
        var imgs: [AppIconChoice: NSImage] = [:]
        for c in AppIconChoice.allCases where c.isThor { imgs[c] = c.image }
        images = imgs
        let c = AppIconChoice(rawValue: UserDefaults.standard.string(forKey: AppIconChoice.thorKey) ?? "") ?? .thorRainbow
        choice = c.isThor ? c : .thorRainbow
    }
}
