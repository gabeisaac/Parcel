import Foundation

public enum ShareInbox {
    public static let groupIdentifier = "group.com.gabeisaac.Parcel"

    /// Moves files out of a share inbox. Each stored name is `uuid__filename`.
    public static func collect(from directory: URL) -> [URL] {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return [] }
        let staging = manager.temporaryDirectory
            .appendingPathComponent("parcel-share-\(UUID().uuidString)", isDirectory: true)
        guard (try? manager.createDirectory(at: staging, withIntermediateDirectories: true)) != nil else { return [] }
        var urls: [URL] = []
        for name in names.sorted() {
            let source = directory.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: source.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let clean = displayedName(name)
            guard let fileName = FolderRules.fileName(clean) else { continue }
            let dest = uniqueURL(fileName, in: staging, manager: manager)
            do {
                try manager.moveItem(at: source, to: dest)
                urls.append(dest)
            } catch {
                continue
            }
        }
        return urls
    }

    public static func groupDirectory() -> URL? {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
            return nil
        }
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        return inbox
    }

    private static func displayedName(_ stored: String) -> String {
        guard let range = stored.range(of: "__") else { return stored }
        return String(stored[range.upperBound...])
    }

    private static func uniqueURL(_ name: String, in folder: URL, manager: FileManager) -> URL {
        var dest = folder.appendingPathComponent(name)
        var number = 2
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while manager.fileExists(atPath: dest.path) {
            let next = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            dest = folder.appendingPathComponent(next)
            number += 1
        }
        return dest
    }
}
