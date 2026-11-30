import SwiftUI

/// Primo avvio: invito (facoltativo) a collegare RetroAchievements e SteamGridDB.
/// «Salta» avvisa che si può fare dopo in Impostazioni → Fonti e account. Si mostra una sola volta
/// (`accountsIntroShown`) e mai se gli account sono già configurati. Prova: `--accounts-intro`.
struct AccountsIntroView: View {
    static let shownKey = "accountsIntroShown"
    @MainActor static var shouldShow: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--accounts-intro") { return true }
        #endif
        let s = ArtSources.shared
        return !UserDefaults.standard.bool(forKey: shownKey) && !s.raConfigured && s.keys.steamGridKey.isEmpty
    }

    @ObservedObject var sources = ArtSources.shared
    @Binding var isPresented: Bool
    @State private var skipped = false
    @State private var raUser = ""
    @State private var raKey = ""
    @State private var sgKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if skipped {
                Label("Nessun problema", systemImage: "checkmark.circle").font(.title3.weight(.semibold))
                Text("Puoi collegarli quando vuoi da Impostazioni → Fonti e account (⌘,).")
                    .foregroundStyle(.secondary)
                HStack { Spacer(); Button("OK") { close() }.keyboardShortcut(.defaultAction) }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Collega i tuoi account").font(.title2.weight(.semibold))
                    Text("Facoltativo: servono per gli obiettivi e per più immagini dei giochi.")
                        .foregroundStyle(.secondary)
                }
                card(icon: "trophy", title: L("RetroAchievements"),
                     text: L("Obiettivi sbloccati nel pannello di ogni gioco.")) {
                    TextField("Nome utente", text: $raUser)
                    SecureField("Web API Key", text: $raKey)
                    Link("Dove trovo la chiave?", destination: URL(string: "https://retroachievements.org/settings")!)
                        .font(.caption)
                }
                card(icon: "photo.on.rectangle", title: L("SteamGridDB"),
                     text: L("Icone, loghi e sfondi fatti dalla comunità.")) {
                    SecureField("Chiave API", text: $sgKey)
                    Link("Dove trovo la chiave?", destination: URL(string: "https://www.steamgriddb.com/profile/preferences/api")!)
                        .font(.caption)
                }
                Text("Le chiavi restano solo su questo Mac.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Salta") { UserDefaults.standard.set(true, forKey: Self.shownKey); withAnimation { skipped = true } }
                    Spacer()
                    Button("Salva") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(raUser.isEmpty && raKey.isEmpty && sgKey.isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func card<C: View>(icon: String, title: String, text: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func save() {
        let t = { (s: String) in s.trimmingCharacters(in: .whitespaces) }
        if !t(raUser).isEmpty { sources.keys.raUser = t(raUser) }
        if !t(raKey).isEmpty { sources.keys.raKey = t(raKey) }
        if !t(sgKey).isEmpty { sources.keys.steamGridKey = t(sgKey) }
        if sources.raConfigured { Task { await sources.loadRA(force: true) } }
        close()
    }

    private func close() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        isPresented = false
    }
}
