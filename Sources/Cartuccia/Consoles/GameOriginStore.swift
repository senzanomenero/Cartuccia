import Foundation
import CartucciaCore

/// Nomi originali (con versione e regione) dei giochi rinominati da Cartuccia. Solo sul Mac: sul Thor non si scrive nulla.
@MainActor
final class GameOriginStore: ObservableObject {
    static let shared = GameOriginStore()
    @Published private(set) var data = GameOrigins()

    private static var fileURL: URL { AppFolders.supportBase.appendingPathComponent(AppFolders.name, isDirectory: true).appendingPathComponent("nomi-originali.json") }

    private init() {
        if let d = try? Data(contentsOf: Self.fileURL), let s = try? JSONDecoder().decode(GameOrigins.self, from: d) { data = s }
    }
    private func save() {
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(data) { try? d.write(to: Self.fileURL, options: .atomic) }
    }

    func note(_ games: [(path: String, original: String?, size: Int64)]) {
        let games = games.filter { !$0.path.contains("SelfTest/") }
        guard !games.isEmpty else { return }
        var d = data
        for g in games { d.note(path: g.path, original: g.original, size: g.size) }
        if d != data { data = d; save() }
    }
    func moved(from old: String, to new: String) {
        var d = data
        if d.moved(from: old, to: new) { data = d; save() }
    }
    nonisolated static func noteRename(from old: String, to new: String, size: Int64) {
        Task { @MainActor in
            let original = shared.data.original(path: old, size: size) ?? (old as NSString).lastPathComponent
            shared.note([(new, original, size)])
        }
    }

    func original(_ item: FileItem) -> String? {
        item.source.isDevice ? data.original(path: item.path, size: item.size) : nil
    }
    func details(_ item: FileItem) -> GameDetails { GameDetails(original(item) ?? item.name) }
}
