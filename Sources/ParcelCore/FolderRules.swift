import Foundation

public enum EntryKind: Equatable, Sendable {
    case file
    case directory
    case link
}

public struct RawEntry: Equatable, Sendable {
    public var name: String
    public var longname: String
    public var permissions: UInt32?
    public var size: UInt64
    public var modified: Date?

    public init(name: String, longname: String, permissions: UInt32?, size: UInt64, modified: Date?) {
        self.name = name
        self.longname = longname
        self.permissions = permissions
        self.size = size
        self.modified = modified
    }
}

public struct RemoteFile: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    public var isDirectory: Bool
    public var size: UInt64
    public var modified: Date?

    public init(name: String, isDirectory: Bool, size: UInt64, modified: Date?) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
    }
}

public struct OutgoingFile: Equatable, Sendable {
    public var name: String
    public var url: URL

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
    }
}

public enum ExistingChoice: Equatable, Sendable {
    case replace
    case skip
}

public enum FolderRules {
    public static let defaultFolder = "Parcel"

    public static func normalizedFolder(_ value: String) -> String? {
        let trimmed = Validation.trimmed(value)
        guard !trimmed.isEmpty, trimmed.count <= 200, !trimmed.hasPrefix("/") else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy(isSafeSegment) else { return nil }
        return parts.joined(separator: "/")
    }

    public static func fileName(_ value: String) -> String? {
        let name = Validation.trimmed(value)
        guard !name.isEmpty, name.count <= 255 else { return nil }
        guard name != ".", name != ".." else { return nil }
        guard !name.hasPrefix(".") else { return nil }
        guard !name.contains("/"), !name.contains("\\") else { return nil }
        guard !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return name
    }

    public static func childPath(folder: String, file: String) -> String? {
        guard let folder = normalizedFolder(folder), let file = fileName(file) else { return nil }
        return folder + "/" + file
    }

    /// The folder being viewed. `place` is the path inside the Parcel folder.
    public static func located(root: String, place: [String]) -> String? {
        guard var folder = normalizedFolder(root) else { return nil }
        for part in place {
            guard let next = childPath(folder: folder, file: part) else { return nil }
            folder = next
        }
        return folder
    }

    public static func archiveKind(_ name: String) -> ArchiveKind? {
        let lower = name.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") { return .tarGz }
        if lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tbz2") || lower.hasSuffix(".tbz") { return .tarBz2 }
        if lower.hasSuffix(".tar.xz") || lower.hasSuffix(".txz") { return .tarXz }
        if lower.hasSuffix(".tar") { return .tar }
        if lower.hasSuffix(".zip") { return .zip }
        if lower.hasSuffix(".gz") { return .gzip }
        if lower.hasSuffix(".bz2") { return .bzip2 }
        if lower.hasSuffix(".xz") { return .xz }
        if lower.hasSuffix(".7z") { return .sevenZip }
        if lower.hasSuffix(".rar") { return .rar }
        return nil
    }

    /// The single file a gzip, bzip2, or xz archive expands to. Nil for archives that contain many files.
    public static func expandedName(_ name: String, kind: ArchiveKind) -> String? {
        let trimmed: String
        switch kind {
        case .gzip, .xz:
            guard name.count > 3 else { return nil }
            trimmed = String(name.dropLast(3))
        case .bzip2:
            guard name.count > 4 else { return nil }
            trimmed = String(name.dropLast(4))
        default:
            return nil
        }
        return fileName(trimmed)
    }

    public static func noteName(at date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "Note %04d-%02d-%02d %02d%02d.txt",
            parts.year ?? 0,
            parts.month ?? 0,
            parts.day ?? 0,
            parts.hour ?? 0,
            parts.minute ?? 0
        )
    }

    public static func kind(permissions: UInt32?, longname: String) -> EntryKind {
        if let permissions {
            switch permissions & 0o170000 {
            case 0o120000: return .link
            case 0o040000: return .directory
            default: return .file
            }
        }
        if longname.hasPrefix("l") { return .link }
        if longname.hasPrefix("d") { return .directory }
        return .file
    }

    /// Files and folders someone can see. Dot names and links stay out, so a download cannot follow a link.
    public static func visible(_ entries: [RawEntry]) -> [RemoteFile] {
        let files = entries.compactMap { entry -> RemoteFile? in
            guard let name = fileName(entry.name) else { return nil }
            let kind = kind(permissions: entry.permissions, longname: entry.longname)
            if kind == .link { return nil }
            return RemoteFile(
                name: name,
                isDirectory: kind == .directory,
                size: entry.size,
                modified: entry.modified
            )
        }
        return files.sorted { lhs, rhs in
            switch (lhs.modified, rhs.modified) {
            case let (left?, right?) where left != right:
                return left > right
            case (nil, .some):
                return false
            case (.some, nil):
                return true
            default:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    /// Names already on screen. An empty query leaves that list as it is.
    public static func matching(_ files: [RemoteFile], query: String) -> [RemoteFile] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return files }
        return files.filter { $0.name.localizedStandardContains(needle) }
    }

    /// Nil means the user still has to choose replace or skip. An empty array means nothing left to send.
    public static func sending(_ names: [String], existing: Set<String>, choice: ExistingChoice?) -> [String]? {
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0).inserted }
        let conflicts = unique.filter { existing.contains($0) }
        if conflicts.isEmpty { return unique }
        switch choice {
        case nil:
            return nil
        case .replace:
            return unique
        case .skip:
            return unique.filter { !existing.contains($0) }
        }
    }

    public static func conflicts(in names: [String], existing: Set<String>) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted && existing.contains($0) }
    }

    private static func isSafeSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
        guard !segment.hasPrefix(".") else { return false }
        guard segment.count <= 255 else { return false }
        guard !segment.contains("\\") else { return false }
        return !segment.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

public enum PartialFile {
    public static func url(for destination: URL) -> URL {
        destination
            .deletingLastPathComponent()
            .appendingPathComponent("." + destination.lastPathComponent + ".parcel-partial")
    }

    public static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    public static func finish(partial: URL, destination: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: partial, to: destination)
    }
}
