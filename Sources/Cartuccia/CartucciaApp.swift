import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import AppKit
import CartucciaCore
import ADBKit

@main
struct CartucciaApp: App {
    @StateObject private var device: DeviceManager
    @StateObject private var queue: TransferQueue
    @StateObject private var explorer: ExplorerModel
    @StateObject private var sorting: SortingModel
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        AppLanguage.applyAtLaunch()   // per prima: lingua dei testi (inglese salvo scelta)
        DiagnosticLog.shared.info("app", "launch \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
        // Colore d'accento di sistema SOLO per questa app (selezioni di liste e tabelle, controlli AppKit):
        // viola invece del blu, vicino all'indaco del logo. Le preferenze dell'app hanno la precedenza su quelle globali.
        // Liquid Glass del pannello Gioco e tema non sono più regolabili: tornano ai valori predefiniti.
        for k in [GlassLook.clearKey, GlassLook.tintKey, GlassLook.dimKey, "appTheme"] { UserDefaults.standard.removeObject(forKey: k) }
        UserDefaults.standard.set(5, forKey: "AppleAccentColor")
        UserDefaults.standard.set("0.968627 0.831373 1.000000 Purple", forKey: "AppleHighlightColor")
        #if DEBUG   // autotest sul Thor: solo nelle build di sviluppo, mai nell'app distribuita
        if CommandLine.arguments.contains("--selftest") {
            Task { @MainActor in exit(await SelfTest.run()) }
            RunLoop.main.run()
        }
        EmulatorIconGenerator.runIfAsked()   // `--icone-emulatori <cartella>`
        #endif
        ExplorerModel.cleanDragTemp()
        let d = DeviceManager()
        let q = TransferQueue()
        _device = StateObject(wrappedValue: d)
        _queue = StateObject(wrappedValue: q)
        let e = ExplorerModel(device: d, queue: q)
        let s = SortingModel(device: d, queue: q)
        s.explorer = e
        e.sorting = s
        #if DEBUG   // `--prova-kofi`: mostra l'invito Ko-fi in fondo allo Smistamento senza trasferire nulla
        if CommandLine.arguments.contains("--prova-kofi") { s.report = "Trasferiti 3 file (1,2 GB)"; s.showSupport = true }
        #endif
        _explorer = StateObject(wrappedValue: e)
        _sorting = StateObject(wrappedValue: s)
        ActiveWork.queue = q
        ActiveWork.sorting = s
        StatusPanel.shared.configure(device: d, explorer: e, sorting: s, queue: q)
    }

    var body: some Scene {
        // `Window` (macOS 13+): una finestra sola per definizione. Con WindowGroup ogni file aperto da fuori ne apriva un'altra.
        Window(L("Cartuccia"), id: MainWindow.sceneID) {
            ExplorerView()
                .environmentObject(device)
                .environmentObject(queue)
                .environmentObject(explorer)
                .environmentObject(sorting)
                .frame(minWidth: 900, minHeight: 520)
                .task { device.start() }
                .onAppear {
                    AppTheme.apply(); AppIconChoice.apply()
                    AppUpdater.shared.checkAtLaunchIfDue()
                }
                .tint(Color.cartuccia)
                // File aperti da fuori (icona nel Dock, «Apri con»).
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in IncomingFiles.shared.receive([url]) }
                .background(MainWindowHook())
                #if DEBUG   // `--anteprima-pannello <cartella>`: salva il pannello della barra dei menu come immagini
                .task { await PanelSnapshot.run(device: device, explorer: explorer, sorting: sorting, queue: queue) }
                #endif
        }
        .defaultSize(width: 1240, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand()
                UpdateCommand(explorer: explorer)
            }
            CommandGroup(after: .help) {
                Button(L("Esporta il registro diagnostico…")) { AppUpdater.exportLog() }
            }
            // ⌘, apre la pagina «Cartuccia» nella finestra; senza Thor (niente barra laterale) la finestra Impostazioni.
            CommandGroup(replacing: .appSettings) { SettingsCommand(explorer: explorer) }
            CommandGroup(after: .newItem) {
                Button(L("Nuova cartella")) { explorer.newFolderRequested = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(explorer.place == nil || explorer.deviceUnavailable)
                Divider()
                Button(L("Anteprima rapida")) { explorer.toggleQuickLook() }
                    .keyboardShortcut("y")
                    .disabled(explorer.selectedItems.count != 1 && explorer.quickLookURL == nil)
                Button(L("Crea playlist .m3u…")) { explorer.showPlaylists = true }
                    .disabled(explorer.place == nil || explorer.deviceUnavailable)
                Button(L("Applica una patch a una ROM…")) {
                    // Con il Thor collegato: pagina dedicata nel riquadro centrale; senza, i pannelli di scelta.
                    if explorer.serial != nil { RomPatchModel.shared.open(explorer: explorer); MainWindow.shared.show() }
                    else { RomPatcher.run() }
                }
                Button(L("Cambia immagine…")) { explorer.artItem = explorer.selectedItems.first }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .disabled(explorer.selectedItems.count != 1 || explorer.selectedItems.first?.isGame != true)
                Button(L("Mostra informazioni")) { explorer.infoItem = explorer.selectedItems.first }
                    .keyboardShortcut("i")
                    .disabled(explorer.selectedItems.count != 1)
                Button(L("Rinomina")) { explorer.beginRename() }
                    .disabled(explorer.selectedItems.count != 1)
                Button(L("Duplica")) { explorer.duplicateSelection() }
                    .keyboardShortcut("d")
                    .disabled(explorer.selectedItems.isEmpty)
                Button(explorer.isDevicePlace ? L("Elimina…") : L("Sposta nel Cestino")) { explorer.requestDelete() }
                    .keyboardShortcut(.delete)
                    .disabled(explorer.selectedItems.isEmpty)
                Divider()
                Button(L("Copia file dal Mac sul Thor…")) { explorer.chooseAndUpload() }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                    .disabled(!explorer.isDevicePlace || explorer.deviceUnavailable)
                Button(L("Copia la selezione sul Mac…")) { explorer.chooseAndDownload() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!explorer.isDevicePlace || explorer.selectedItems.isEmpty)
                Divider()
                Button(L("Apri le regole delle console…")) {
                    _ = RulesStore.load() // crea il file se manca
                    NSWorkspace.shared.open(RulesStore.url)
                }
                Button(L("Ricarica le regole")) { explorer.reloadRules() }
            }
            CommandMenu("Vai") {
                Button(L("Indietro")) { explorer.goBack() }
                    .keyboardShortcut("[")
                    .disabled(!explorer.canGoBack)
                Button(L("Avanti")) { explorer.goForward() }
                    .keyboardShortcut("]")
                    .disabled(!explorer.canGoForward)
                Button(L("Cartella superiore")) { explorer.goUp() }
                    .keyboardShortcut(.upArrow)
                    .disabled(!explorer.canGoUp)
                Button(L("Apri")) { explorer.openSelection() }
                    .keyboardShortcut(.downArrow)
                    .disabled(explorer.selectedItems.count != 1)
                Divider()
                // Le quattro pagine della barra laterale: ⌥⌘1–4 (⌘1–3 sono già della vista, come nel Finder)
                Button(L("AYN Thor")) { explorer.openThorPage() }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                    .disabled(explorer.serial == nil)
                if let s = explorer.serial {
                    Button(L("Memoria interna")) { explorer.navigate(to: .init(source: .device(s), path: "/sdcard")) }
                        .keyboardShortcut("2", modifiers: [.command, .option])
                    if let root = explorer.romRoots.first {
                        Button(L("Cartella ROM")) { explorer.navigate(to: .init(source: .device(s), path: root)) }
                            .keyboardShortcut("3", modifiers: [.command, .option])
                    }
                }
                Button(L("Cartuccia")) { explorer.thorPanel = .cartuccia }
                    .keyboardShortcut("4", modifiers: [.command, .option])
                Divider()
                // Strumenti del Thor: solo voci di menu, niente tasti singoli
                Button(L("Salute")) { explorer.openThorPage { HealthModel.shared.pageOpen = true } }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                    .disabled(explorer.serial == nil)
                Button(L("Pulizia")) { explorer.openThorPage { CleanupModel.shared.pageOpen = true } }
                    .disabled(explorer.serial == nil || CleanupModel.shared.lastScan == nil)
                Button(L("App e aggiornamenti")) { explorer.openThorPage { AppsModel.shared.pageOpen = true } }
                    .disabled(explorer.serial == nil)
                Button(L("Salvataggi")) { explorer.openThorPage { SavesModel.shared.pageOpen = true } }
                    .disabled(explorer.serial == nil)
                Menu(L("Gioca sul Mac")) { ScreenMirrorMenu(model: explorer) }
                    .disabled(explorer.serial == nil)
                Button(L("Spazio sul Thor")) { explorer.showSpace = true }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .disabled(device.client == nil)
                Button(L("Cerca…")) { explorer.searchPresented = true }
                    .keyboardShortcut("f")
                Divider()
                Button(L("Aggiorna")) { Task { await explorer.reload(); await device.refresh() } }
                    .keyboardShortcut("r")
            }
            CommandGroup(after: .toolbar) {
                Picker(L("Vista"), selection: $explorer.viewMode) {
                    Text("come Icone").tag(ExplorerModel.ViewMode.icons).keyboardShortcut("1")
                    Text("come Elenco").tag(ExplorerModel.ViewMode.list).keyboardShortcut("2")
                    Text(L("come Colonne")).tag(ExplorerModel.ViewMode.columns).keyboardShortcut("3")
                }
                .pickerStyle(.inline)
                Toggle(L("Mostra file nascosti"), isOn: $explorer.showHidden)
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                IconPackMenu()
                GameArtMenu()
                Divider()
            }
        }
        Window(L("Info su \(AppInfo.name)"), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        // Finestra delle impostazioni senza Thor. Non è una scena `Settings`: quella aggiunge da sé una seconda voce
        // «Impostazioni…» nel menu Cartuccia, accanto a quella di `SettingsCommand`.
        Window(L("Impostazioni"), id: AppSettings.windowID) {
            SettingsView()
                .environmentObject(device)
                .tint(Color.cartuccia)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Con «Resta nella barra dei menu» la finestra si nasconde soltanto; senza, chiuderla esce da Cartuccia.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !ThorMenuBar.keepsRunning }



    /// Uscita già confermata (o non da chiedere di nuovo, es. riavvio per il cambio di lingua).
    @MainActor static var quitConfirmed = false

    /// ⌘Q (o chiusura del Mac) con un lavoro in corso: si chiede, poi lo si ferma con ordine.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Self.quitConfirmed || ActiveWork.confirmQuit() else { return .terminateCancel }
        guard !ActiveWork.now.isEmpty else { return .terminateNow }
        Task {
            await ActiveWork.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Tasto destro sull'icona nel Dock: con lo schermo aperto, richiama le finestre del Thor e la tastiera.
    @MainActor func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard !MirrorState.shared.openScreens.isEmpty else { return nil }
        let m = NSMenu()
        // «Schermo superiore/inferiore» solo con «Due monitor»
        let screens = MirrorState.shared.bringable
        for sc in screens {
            let i = NSMenuItem(title: sc.title, action: #selector(dockBringScreen(_:)), keyEquivalent: "")
            i.target = self
            i.tag = sc.rawValue
            m.addItem(i)
        }
        if !screens.isEmpty { m.addItem(.separator()) }
        let k = NSMenuItem(title: L("Tastiera…"), action: #selector(dockKeyboard), keyEquivalent: "")
        k.target = self
        m.addItem(k)
        return m
    }

    @MainActor @objc func dockBringScreen(_ item: NSMenuItem) {
        if let sc = ScreenMirror.Screen(rawValue: item.tag) { ScreenMirror.bring(sc) }
    }
    @MainActor @objc func dockKeyboard() { KeyControlsHUD.show() }

    func applicationWillTerminate(_ notification: Notification) {
        ScreenMirror.closeForQuit()
        ADBServer.stopAtQuit()
    }

    /// Cartuccia riaperta dal Finder/Launchpad mentre è nascosta nella barra dei menu: torna la finestra.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindow.shared.show()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DragWatch.shared.start()
        StatusPanel.shared.start()
        // Con la barra dei menu, macOS può riaprire Cartuccia senza la finestra (ripristino dopo un'uscita con la
        // finestra nascosta): se dopo l'avvio non c'è, la si apre.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            #if DEBUG
            if CommandLine.arguments.contains("--selftest") { return }
            #endif
            if MainWindow.shared.window == nil { MainWindow.shared.show() }
        }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Clic su una notifica: quella delle immagini dei giochi nuovi apre l'elenco per sceglierle.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.categoryIdentifier
        Task { @MainActor in
            MainWindow.shared.show()
            if id == NewGameArt.notificationID {
                NewGameArt.shared.openFromNotification()
            }
        }
        completionHandler()
    }

    /// ROM o cartelle trascinate sull'icona nel Dock (o «Apri con» → Cartuccia): vanno nello Smistamento.
    func application(_ sender: NSApplication, open urls: [URL]) {
        IncomingFiles.shared.receive(urls)
    }

    /// Servizi del Finder: «Invia al Thor con Cartuccia».
    @MainActor @objc func sendToThor(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        IncomingFiles.shared.receive(urls)
    }
}

/// File arrivati da fuori (Dock, Servizi del Finder): restano in attesa finché la finestra non li prende.
@MainActor
final class IncomingFiles: ObservableObject {
    static let shared = IncomingFiles()
    @Published var pending: [URL] = []
    func receive(_ urls: [URL]) {
        // Il Finder può passare riferimenti «file:///.file/id=…»: si convertono nel percorso vero.
        let files = urls.filter(\.isFileURL).map { ($0 as NSURL).filePathURL ?? $0 }
        guard !files.isEmpty else { return }
        pending.append(contentsOf: files.filter { !pending.contains($0) })
        MainWindow.shared.show()       // nascosta, chiusa o dietro: torna davanti (sempre la stessa)
    }
    func take() -> [URL] { defer { pending = [] }; return pending }
}



/// Impostazioni, da un posto solo: con il Thor la pagina «Cartuccia» nella finestra, senza la finestra «Impostazioni».
@MainActor enum AppSettings {
    static let windowID = "settings"
    static weak var explorer: ExplorerModel?
    /// Impostato da `SettingsCommand` (openWindow esiste solo dentro le viste).
    static var windowOpener: (() -> Void)?

    static func open() {
        NSApp.activate()
        if let e = explorer, e.serial != nil {
            e.thorPanel = .cartuccia
            MainWindow.shared.show()
        } else {
            windowOpener?()
        }
    }
}

/// «Controlla aggiornamenti…»: apre Cartuccia → Altro (dove si vede l'esito) e controlla.
struct UpdateCommand: View {
    @ObservedObject var explorer: ExplorerModel

    var body: some View {
        Button(L("Controlla aggiornamenti…")) {
            AppSettings.open()
            Task { await AppUpdater.shared.check() }
        }
    }
}

/// L'unica voce «Impostazioni…» (⌘,) del menu Cartuccia.
struct SettingsCommand: View {
    @ObservedObject var explorer: ExplorerModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = AppSettings.explorer = explorer
        let _ = AppSettings.windowOpener = { openWindow(id: AppSettings.windowID) }
        Button { AppSettings.open() } label: { Label(L("Impostazioni…"), systemImage: "gearshape") }
            .keyboardShortcut(",", modifiers: .command)
    }
}

#if DEBUG
@MainActor enum PanelSnapshot {
    static func run(device: DeviceManager, explorer: ExplorerModel, sorting: SortingModel, queue: TransferQueue) async {
        guard let i = CommandLine.arguments.firstIndex(of: "--anteprima-pannello"), i + 1 < CommandLine.arguments.count else { return }
        let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        // Controllo della Pulizia (solo lettura) se non è già partito dalla panoramica.
        while device.client == nil || device.volumes.compactMap(\.romRoot).first == nil { try? await Task.sleep(for: .seconds(1)) }
        if CleanupModel.shared.lastScan == nil, !CleanupModel.shared.scanning, let c = device.client,
           let r = device.volumes.compactMap(\.romRoot).first {
            await CleanupModel.shared.scan(client: c, root: r)
        }
        while CleanupModel.shared.lastScan == nil || CleanupModel.shared.scanning { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(2))
        func save<V: View>(_ v: V, _ name: String) {
            let r = ImageRenderer(content: v.environment(\.colorScheme, .dark))
            r.scale = 2
            if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(name))
            }
        }
        save(ThorMenuBarPanel(device: device, explorer: explorer, sorting: sorting, queue: queue), "pannello.png")
        CleanupModel.shared.phase = .results
        save(MenuCleanupPage(device: device, width: ThorMenuBarPanel.width, height: 600) {}
                .background(LinearGradient(colors: [Color(hex: 0x3B3180), Color(hex: 0x17123A)], startPoint: .top, endPoint: .bottom)),
             "pulizia.png")
        save(CleanupManager(cleanup: .shared, section: CleanupModel.shared.groups.first?.id ?? "cache", compact: true) {}
                .frame(width: 380, height: 580), "approfondisci.png")
        NSLog("Cartuccia: anteprima del pannello salvata in %@", dir.path)
    }
}
#endif
