import Foundation

/// Un file o una cartella sul dispositivo.
public struct RemoteEntry: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case file, directory, symlink, other }

    public var name: String
    /// Percorso assoluto sul dispositivo.
    public var path: String
    public var mode: UInt32
    public var size: Int64
    public var modified: Date

    public var id: String { path }

    public var kind: Kind {
        switch mode & 0o170000 {
        case 0o040000: return .directory
        case 0o100000: return .file
        case 0o120000: return .symlink
        default: return .other
        }
    }

    public var isDirectory: Bool { kind == .directory }
    public var isHidden: Bool { name.hasPrefix(".") }
    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    public init(name: String, path: String, mode: UInt32, size: Int64, modified: Date) {
        self.name = name
        self.path = path
        self.mode = mode
        self.size = size
        self.modified = modified
    }
}

/// Spazio di una memoria del dispositivo.
public struct StorageInfo: Sendable, Hashable {
    public var mountPoint: String
    public var total: Int64
    public var used: Int64
    public var free: Int64

    public init(mountPoint: String, total: Int64, used: Int64, free: Int64) {
        self.mountPoint = mountPoint
        self.total = total
        self.used = used
        self.free = free
    }

    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

/// Una memoria del dispositivo: interna o microSD.
public struct StorageVolume: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case internalStorage, sdCard }
    public var kind: Kind
    public var path: String
    public var name: String
    public var id: String { path }

    public init(kind: Kind, path: String, name: String) {
        self.kind = kind; self.path = path; self.name = name
    }
}

/// Percorsi remoti.
public enum RemotePath {
    public static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    public static func parent(_ path: String) -> String {
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    public static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}
