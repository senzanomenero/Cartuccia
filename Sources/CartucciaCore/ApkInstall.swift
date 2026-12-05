import Foundation
import ADBKit

/// App Android sul Thor: copie versionate sul Mac degli APK installati (base + split) e installazione via ADB di `.apk`,
/// `.apks` (bundle di split), `.xapk` (APKPure: split + OBB) e `.apkm` (APKMirror, solo se non cifrato).
/// Installazione con una SESSIONE di `pm` (install-create → install-write per ogni APK → install-commit): Android la
/// accetta tutta o niente, i dati dell'app restano; firme diverse o versioni più vecchie vengono rifiutate da Android.
public enum ApkInstall {
    public enum Kind: String, Sendable, CaseIterable { case apk, apks, xapk, apkm }

    public static func kind(of url: URL) -> Kind? { Kind(rawValue: url.pathExtension.lowercased()) }
    public static let extensions = Kind.allCases.map(\.rawValue)

    /// Cosa installare, dai percorsi relativi dei file estratti dal pacchetto.
    public struct Plan: Sendable, Equatable {
        /// APK da scrivere nella sessione, il base per primo.
        public let apks: [String]
        /// File OBB da copiare: percorso relativo nel pacchetto → percorso sul Thor.
        public let obb: [(entry: String, remote: String)]
        public static func == (a: Plan, b: Plan) -> Bool {
            a.apks == b.apks && a.obb.map(\.entry) == b.obb.map(\.entry) && a.obb.map(\.remote) == b.obb.map(\.remote)
        }
    }

    public enum InstallError: Error, LocalizedError, Equatable {
        case noApk, encrypted, sessionFailed(String), commitFailed(String)
        public var errorDescription: String? {
            switch self {
            case .noApk: return L("Nel pacchetto non c'è nessun APK da installare.")
            case .encrypted: return L("Questo .apkm è cifrato: si installa solo con l'app APKMirror Installer.")
            case .sessionFailed(let m): return L("Android non ha aperto l'installazione: \(m)")
            case .commitFailed(let m): return EmulatorUpdates.installMessage(m).message
            }
        }
    }

    /// Split per processori diversi da quello del Thor (ARM a 64 bit): Android li rifiuterebbe o sono inutili.
    static let foreignABI = ["x86", "x86_64", "mips", "mips64"]

    /// - Parameter entries: percorsi relativi (con «/») dei file estratti.
    public static func plan(entries: [String]) throws -> Plan {
        let files = entries.filter { !$0.hasSuffix("/") && !$0.split(separator: "/").contains { $0.hasPrefix("__MACOSX") || $0 == ".DS_Store" } }
        var apks = files.filter { $0.lowercased().hasSuffix(".apk") }.filter { e in
            let n = (e as NSString).lastPathComponent.lowercased()
            return !foreignABI.contains { n.contains("config.\($0).") || n.hasSuffix("_\($0).apk") || n.hasSuffix(".\($0).apk") }
        }
        guard !apks.isEmpty else { throw InstallError.noApk }
        // il base per primo: «base.apk», altrimenti quello senza «split»/«config.» nel nome, altrimenti il più corto
        func isBase(_ e: String) -> Bool { (e as NSString).lastPathComponent.lowercased() == "base.apk" }
        func isSplit(_ e: String) -> Bool {
            let n = (e as NSString).lastPathComponent.lowercased()
            return n.hasPrefix("split") || n.contains("config.")
        }
        let base = apks.first(where: isBase) ?? apks.first { !isSplit($0) } ?? apks.min { $0.count < $1.count }!
        apks.removeAll { $0 == base }
        apks.sort()
        // OBB delle .xapk: «Android/obb/<pacchetto>/main.<n>.<pacchetto>.obb»
        let obb = files.compactMap { e -> (String, String)? in
            guard e.lowercased().hasSuffix(".obb"), let r = e.range(of: "Android/obb/", options: .caseInsensitive) else { return nil }
            let rel = String(e[r.upperBound...])
            let parts = rel.split(separator: "/")
            guard parts.count == 2, AndroidShell.isValidPackage(String(parts[0])) else { return nil }
            return (e, "/sdcard/Android/obb/" + rel)
        }
        return Plan(apks: [base] + apks, obb: obb)
    }

    /// Nome di un file nella sessione di pm: solo lettere, cifre e punti (il comando lo vede così com'è).
    public static func sessionName(_ index: Int, _ entry: String) -> String {
        let n = (entry as NSString).lastPathComponent
        let clean = String(n.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" ? $0 : "_" })
        return "\(index)_\(clean)"
    }

    public static let createCommand = "pm install-create -r"

    /// «Success: created install session [1234567]» → 1234567.
    public static func sessionID(_ output: String) -> Int? {
        guard let r = output.range(of: #"\[(\d+)\]"#, options: .regularExpression) else { return nil }
        return Int(output[r].dropFirst().dropLast())
    }

    public static func writeCommand(session: Int, index: Int, entry: String, size: Int64, remote: String) -> String {
        "pm install-write -S \(size) \(session) \(AndroidShell.quote(sessionName(index, entry))) \(AndroidShell.quote(remote))"
    }

    public static func commitCommand(session: Int) -> String { "pm install-commit \(session)" }
    public static func abandonCommand(session: Int) -> String { "pm install-abandon \(session)" }

    // MARK: copie sul Mac

    /// `pm path <pacchetto>` → percorsi degli APK installati (base e split).
    public static func parsePmPath(_ output: String) -> [String] {
        output.split(separator: "\n").compactMap { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("package:"), t.hasSuffix(".apk") else { return nil }
            let p = String(t.dropFirst(8))
            return p.hasPrefix("/") && !p.contains("..") ? p : nil
        }
    }

    public static func pmPathCommand(_ package: String) -> String? {
        AndroidShell.isValidPackage(package) ? "pm path \(package)" : nil
    }

    /// `dumpsys package` → (versionName, versionCode).
    public static func parseVersion(_ dumpsys: String) -> (name: String, code: Int)? {
        var name: String?, code: Int?
        for raw in dumpsys.split(separator: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if name == nil, l.hasPrefix("versionName=") { name = String(l.dropFirst(12)) }
            if code == nil, let r = l.range(of: #"versionCode=\d+"#, options: .regularExpression) { code = Int(l[r].dropFirst(12)) }
        }
        guard let code else { return nil }
        return (name ?? String(code), code)
    }

    /// Cartella di una copia: «<versione> (<codice>)», senza caratteri che il Finder non accetta.
    public static func backupFolderName(versionName: String, versionCode: Int) -> String {
        let v = versionName.replacingOccurrences(of: #"[/:\\\p{Cc}]"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return "\(v.isEmpty ? "?" : v) (\(versionCode))"
    }

    /// versionCode di una copia dal nome della cartella («1.2 (345)» → 345).
    public static func backupCode(_ folderName: String) -> Int? {
        guard let r = folderName.range(of: #"\((\d+)\)$"#, options: .regularExpression) else { return nil }
        return Int(folderName[r].dropFirst().dropLast())
    }

    /// Reinstallare la copia sarebbe un ritorno a una versione più vecchia (Android lo rifiuta senza disinstallare).
    public static func isDowngrade(backup: Int?, installed: Int?) -> Bool {
        guard let backup, let installed else { return false }
        return backup < installed
    }

    /// Perché non si può e come si torna indietro.
    public static var downgradeExplanation: String {
        L("Android non permette di installare una versione più vecchia sopra una più nuova. Per tornare indietro: prima controlla o copia sul Mac i salvataggi dell'emulatore, poi disinstallalo dal Thor e infine reinstalla la copia salvata.")
    }

    /// Copie già fatte di un pacchetto (cartelle con almeno un .apk), dalla versione più alta.
    public static func backups(in root: URL, package: String) -> [URL] {
        let dir = root.appendingPathComponent(package, isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        func code(_ u: URL) -> Int {
            let n = u.lastPathComponent
            guard let r = n.range(of: #"\((\d+)\)$"#, options: .regularExpression) else { return 0 }
            return Int(n[r].dropFirst().dropLast()) ?? 0
        }
        return items.filter { u in
            ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? []).contains { $0.lowercased().hasSuffix(".apk") }
        }.sorted { code($0) > code($1) }
    }

    /// «APK salvati»: pacchetti con almeno una copia sul Mac ma NON più installati sul Thor (ordinati per nome).
    /// Cartelle nascoste (`.xxxx.partial` delle copie in corso) e pacchetti dal nome non valido esclusi.
    public static func savedNotInstalled(in root: URL, installed: Set<String>) -> [String] {
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return dirs.filter { !$0.hasPrefix(".") && !installed.contains($0) && AndroidShell.isValidPackage($0) }
            .filter { !backups(in: root, package: $0).isEmpty }
            .sorted()
    }
}
