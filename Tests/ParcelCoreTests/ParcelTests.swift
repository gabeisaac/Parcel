import Foundation
import ParcelCore
import XCTest

final class ParcelTests: XCTestCase {
    func testAFolderCannotLeaveHome() {
        XCTAssertEqual(FolderRules.normalizedFolder("Parcel"), "Parcel")
        XCTAssertEqual(FolderRules.normalizedFolder(" Incoming/Notes "), "Incoming/Notes")
        XCTAssertNil(FolderRules.normalizedFolder("../.ssh"))
        XCTAssertNil(FolderRules.normalizedFolder("/etc"))
        XCTAssertNil(FolderRules.normalizedFolder("Parcel/../secret"))
        XCTAssertNil(FolderRules.normalizedFolder(".hidden"))
        XCTAssertNil(FolderRules.childPath(folder: "Parcel", file: "../id_ed25519"))
        XCTAssertEqual(FolderRules.childPath(folder: "Parcel", file: "Report.pdf"), "Parcel/Report.pdf")
    }

    func testAFileNameStaysInTheFolder() {
        XCTAssertEqual(FolderRules.fileName(" Report.pdf "), "Report.pdf")
        XCTAssertNil(FolderRules.fileName(".bashrc"))
        XCTAssertNil(FolderRules.fileName("a/b"))
        XCTAssertNil(FolderRules.fileName(".."))
        XCTAssertNil(FolderRules.fileName(""))
    }

    func testANoteNameUsesTheClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 1_764_800_000)
        let name = FolderRules.noteName(at: date, calendar: calendar)
        XCTAssertTrue(name.hasPrefix("Note "))
        XCTAssertTrue(name.hasSuffix(".txt"))
        XCTAssertNotNil(FolderRules.fileName(name))
    }

    func testTheListHidesDotsAndLinksAndPutsTheNewestFirst() {
        let older = Date(timeIntervalSince1970: 10)
        let newer = Date(timeIntervalSince1970: 20)
        let files = FolderRules.visible([
            RawEntry(name: ".secret", longname: "-rw-------", permissions: 0o100600, size: 1, modified: newer),
            RawEntry(name: "..", longname: "drwxr-xr-x", permissions: 0o040755, size: 0, modified: newer),
            RawEntry(name: "link", longname: "lrwxrwxrwx", permissions: 0o120777, size: 4, modified: newer),
            RawEntry(name: "old.txt", longname: "-rw-r--r--", permissions: 0o100644, size: 2, modified: older),
            RawEntry(name: "new.txt", longname: "-rw-r--r--", permissions: 0o100644, size: 3, modified: newer),
            RawEntry(name: "box", longname: "drwxr-xr-x", permissions: 0o040755, size: 0, modified: nil)
        ])
        XCTAssertEqual(files.map(\.name), ["new.txt", "old.txt", "box"])
        XCTAssertTrue(files[2].isDirectory)
    }

    func testAConflictWaitsForReplaceOrSkip() {
        let names = ["a.txt", "b.txt", "a.txt"]
        XCTAssertNil(FolderRules.sending(names, existing: ["b.txt"], choice: nil))
        XCTAssertEqual(FolderRules.sending(names, existing: ["b.txt"], choice: .replace), ["a.txt", "b.txt"])
        XCTAssertEqual(FolderRules.sending(names, existing: ["b.txt"], choice: .skip), ["a.txt"])
        XCTAssertEqual(FolderRules.sending(["c.txt"], existing: [], choice: nil), ["c.txt"])
        XCTAssertEqual(FolderRules.conflicts(in: names, existing: ["b.txt"]), ["b.txt"])
    }

    func testAStoppedDownloadLeavesNoPartialFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("Report.pdf")
        let partial = PartialFile.url(for: destination)
        try Data("half".utf8).write(to: partial)
        PartialFile.discard(partial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        try Data("whole".utf8).write(to: partial)
        try Data("old".utf8).write(to: destination)
        try PartialFile.finish(partial: partial, destination: destination)
        XCTAssertEqual(try String(contentsOf: destination), "whole")
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        try? FileManager.default.removeItem(at: folder)
    }

    func testAnEd25519KeyRoundTrips() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let created = try ManagedKey.loadOrCreate(in: folder)
        let again = try ManagedKey.loadOrCreate(in: folder)
        XCTAssertEqual(created.privateKeyPath, again.privateKeyPath)
        XCTAssertEqual(created.publicKeyLine, again.publicKeyLine)
        XCTAssertTrue(created.publicKeyLine.hasPrefix("ssh-ed25519 "))
        let pem = try String(contentsOfFile: created.privateKeyPath)
        let key = try Ed25519OpenSSH.privateKey(fromPEM: pem)
        XCTAssertEqual(Ed25519OpenSSH.publicKeyLine(key, comment: "parcel"), created.publicKeyLine)
        XCTAssertNotNil(KeyMaterial.authorizedKeysCommand(publicKeyLine: created.publicKeyLine))
        XCTAssertNil(KeyMaterial.authorizedKeysCommand(publicKeyLine: "ssh-ed25519 $(rm -rf /)"))
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheStoreKeepsTheFolderAndLeavesThePasswordOut() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = Store(directory: folder)
        var state = PersistedState()
        state.computers = [Computer(name: "Office-PC", host: "office.example", user: "gabe")]
        try store.save(state)
        let loaded = store.load()
        XCTAssertEqual(loaded.computers[0].folder, "Parcel")
        XCTAssertEqual(loaded.computers[0].icon, ComputerIcon.pc.rawValue)
        XCTAssertTrue(loaded.settings.showMenuBar)
        let packaged = Computer(name: "Desk", host: "desk.example", user: "gabe", icon: ComputerIcon.package.rawValue)
        XCTAssertEqual(packaged.icon, "shippingbox")
        XCTAssertEqual(ComputerIcon.symbol(for: "not-an-icon"), ComputerIcon.pc.rawValue)
        let text = try String(contentsOf: store.fileURL)
        XCTAssertFalse(text.contains("password"))
        let older = """
        {"computers":[{"name":"Studio","host":"studio.example","user":"gabe","id":"22222222-2222-4222-8222-222222222222"}],"sshKeyPath":""}
        """.data(using: .utf8)!
        try older.write(to: store.fileURL)
        let decoded = store.load()
        XCTAssertEqual(decoded.computers[0].folder, "Parcel")
        XCTAssertEqual(decoded.settings.appearance, .system)
        XCTAssertTrue(decoded.settings.showMenuBar)
        try? FileManager.default.removeItem(at: folder)
    }
}
