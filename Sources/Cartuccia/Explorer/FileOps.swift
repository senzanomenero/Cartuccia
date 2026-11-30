import Foundation
import CryptoKit
import ADBKit

/// Operazioni sui file con la stessa interfaccia per Thor e Mac.
/// Tutte bloccanti: chiamarle tramite `FileOps.run { … }` (in background).
enum FileOps {
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }

    // MARK: elenco

    static func list(_ place: Place) throws -> [FileItem] {
        switch place.source {
        case .device(let serial):
            let s = try SyncSession(serial: serial)
            defer { s.close() }
            return try listDevice(s, serial: serial, path: place.path)
        case .local:
            return try listLocal(place.path)
        }
    }

    static func listDevice(_ s: SyncSession, serial: String, path: String) throws -> [FileItem] {
        var out: [FileItem] = []
        for e in try s.list(path) {
            var isDir = e.isDirectory
            var size = e.size
            var mod = e.modified
            // I link simbolici (es. /sdcard) vengono risolti per sapere se sono cartelle.
            if e.kind == .symlink, let t = try? s.stat(e.path) {
                isDir = t.isDirectory
                size = t.size
                mod = t.modified
            }
            out.append(FileItem(source: .device(serial), name: e.name, path: e.path,
                                isDirectory: isDir, size: isDir ? 0 : size, modified: mod))
        }
        return out
    }

    static func listLocal(_ path: String) throws -> [FileItem] {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
        } catch {
            throw ADBError.localFile(error.localizedDescription)
        }
        return urls.map { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isDir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
            return FileItem(source: .local, name: u.lastPathComponent, path: u.path, isDirectory: isDir,
                            size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate ?? .distantPast)
        }
    }

    // MARK: ricerca ricorsiva

    /// Cerca per nome nelle sottocartelle. `isCancelled` viene controllato a ogni cartella.
    static func search(_ place: Place, query: String, limit: Int = 5000,
                       isCancelled: @Sendable () -> Bool) throws -> [FileItem] {
        // Ogni parola deve comparire nel nome o nel percorso sotto la cartella di partenza (es. «pokemon gba»).
        func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = fold(query).split(whereSeparator: { $0 == " " }).map(String.init).filter { !$0.isEmpty }
        let base = place.path
        func matches(_ name: String, path: String? = nil) -> Bool {
            let rel = path.map { $0.hasPrefix(base) ? String($0.dropFirst(base.count)) : $0 } ?? name
            let hay = fold(rel)
            return !words.isEmpty && words.allSatisfy { hay.contains($0) } && words.contains { fold(name).contains($0) }
        }
        var out: [FileItem] = []
        switch place.source {
        case .device(let serial):
            let s = try SyncSession(serial: serial)
            defer { s.close() }
            var queue = [place.path]
            while let dir = queue.first, out.count < limit {
                queue.removeFirst()
                if isCancelled() { break }
                guard let items = try? listDevice(s, serial: serial, path: dir) else { continue }
                for it in items {
                    if matches(it.name, path: it.path) { out.append(it) }
                    // Android/data e obb non sono leggibili via adb: inutile entrarci.
                    if it.isDirectory && !it.path.hasSuffix("/Android/data") && !it.path.hasSuffix("/Android/obb") {
                        queue.append(it.path)
                    }
                }
            }
        case .local:
            let url = URL(fileURLWithPath: place.path)
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
            guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { return [] }
            for case let u as URL in en {
                if out.count >= limit || isCancelled() { break }
                guard matches(u.lastPathComponent, path: u.path) else { continue }
                let v = try? u.resourceValues(forKeys: Set(keys))
                out.append(FileItem(source: .local, name: u.lastPathComponent, path: u.path,
                                    isDirectory: v?.isDirectory ?? false, size: Int64(v?.fileSize ?? 0),
                                    modified: v?.contentModificationDate ?? .distantPast))
            }
        }
        return out
    }

    // MARK: modifiche

    static func exists(_ place: Place) throws -> Bool {
        switch place.source {
        case .device(let s): return try ADBClient(serial: s).exists(place.path)
        case .local: return FileManager.default.fileExists(atPath: place.path)
        }
    }

    static func makeDirectory(_ place: Place) throws {
        if try exists(place) { throw ADBError.remote(path: place.path, errno: 17) }
        switch place.source {
        case .device(let s): try ADBClient(serial: s).makeDirectory(place.path)
        case .local:
            do { try FileManager.default.createDirectory(atPath: place.path, withIntermediateDirectories: false) }
            catch { throw ADBError.localFile(error.localizedDescription) }
        }
    }

    /// Rinomina o sposta (stessa sorgente). Non sovrascrive mai.
    static func move(_ item: FileItem, to path: String) throws {
        switch item.source {
        case .device(let s): try ADBClient(serial: s).move(item.path, to: path)
        case .local:
            do { try FileManager.default.moveItem(atPath: item.path, toPath: path) }
            catch { throw ADBError.localFile(error.localizedDescription) }
        }
    }

    /// Copia nella stessa sorgente. Non sovrascrive mai.
    static func copy(_ item: FileItem, to path: String) throws {
        switch item.source {
        case .device(let s): try ADBClient(serial: s).copy(item.path, to: path)
        case .local:
            do { try FileManager.default.copyItem(atPath: item.path, toPath: path) }
            catch { throw ADBError.localFile(error.localizedDescription) }
        }
    }

    /// Thor: eliminazione definitiva. Mac: sposta nel Cestino.
    static func delete(_ item: FileItem) throws {
        switch item.source {
        case .device(let s): try ADBClient(serial: s).remove(item.path)
        case .local:
            do { try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil) }
            catch { throw ADBError.localFile(error.localizedDescription) }
        }
    }

    /// Nome libero nella cartella: "nome copia.ext", "nome copia 2.ext"…
    static func freeName(for name: String, in dir: Place, suffix: String = L("copia")) throws -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        func make(_ n: Int) -> String {
            let b = n == 1 ? "\(base) \(suffix)" : "\(base) \(suffix) \(n)"
            return ext.isEmpty ? b : "\(b).\(ext)"
        }
        var n = 1
        while try exists(Place(source: dir.source, path: RemotePath.join(dir.path, make(n)))) { n += 1 }
        return make(n)
    }

    // MARK: informazioni

    static func folderSize(_ item: FileItem) throws -> Int64 {
        switch item.source {
        case .device(let s):
            let o = try ADBClient(serial: s).run("du -sk \(AndroidShell.quote(item.path))", timeout: ADBClient.longTimeout)
            return (Int64(o.split(whereSeparator: { $0 == "\t" || $0 == " " }).first ?? "") ?? 0) * 1024
        case .local:
            var total: Int64 = 0
            let en = FileManager.default.enumerator(at: URL(fileURLWithPath: item.path),
                                                    includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            while let u = en?.nextObject() as? URL {
                total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            return total
        }
    }

    static func sha1(_ item: FileItem) throws -> String {
        switch item.source {
        case .device(let s):
            return try ADBClient(serial: s).sha1(item.path)
        case .local:
            guard let h = FileHandle(forReadingAtPath: item.path) else { throw ADBError.localFile(L("file illeggibile")) }
            defer { try? h.close() }
            var hasher = Insecure.SHA1()
            while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    static func localStorage(_ path: String) -> StorageInfo? {
        let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                                          .volumeAvailableCapacityForImportantUsageKey])
        guard let total = v?.volumeTotalCapacity, let free = v?.volumeAvailableCapacityForImportantUsage else { return nil }
        return StorageInfo(mountPoint: path, total: Int64(total), used: Int64(total) - free, free: free)
    }
}
