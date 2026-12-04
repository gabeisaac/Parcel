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

    func testASearchOnlyHidesNamesThatDoNotMatch() {
        let files = [
            RemoteFile(name: "Report.pdf", isDirectory: false, size: 1, modified: nil),
            RemoteFile(name: "Notes.txt", isDirectory: false, size: 1, modified: nil),
            RemoteFile(name: "Photos", isDirectory: true, size: 0, modified: nil)
        ]
        XCTAssertEqual(FolderRules.matching(files, query: "").map(\.name), ["Report.pdf", "Notes.txt", "Photos"])
        XCTAssertEqual(FolderRules.matching(files, query: "  ").map(\.name), ["Report.pdf", "Notes.txt", "Photos"])
        XCTAssertEqual(FolderRules.matching(files, query: "note").map(\.name), ["Notes.txt"])
        XCTAssertEqual(FolderRules.matching(files, query: "pho").map(\.name), ["Photos"])
        XCTAssertEqual(FolderRules.matching(files, query: "zip").map(\.name), [])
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

    func testASubfolderAndAnArchiveStayNamed() {
        XCTAssertEqual(FolderRules.located(root: "Parcel", place: ["Photos", "June"]), "Parcel/Photos/June")
        XCTAssertNil(FolderRules.located(root: "Parcel", place: ["../secret"]))
        XCTAssertEqual(FolderRules.archiveKind("Notes.zip"), .zip)
        XCTAssertEqual(FolderRules.archiveKind("Box.TAR.GZ"), .tarGz)
        XCTAssertEqual(FolderRules.archiveKind("page.gz"), .gzip)
        XCTAssertEqual(FolderRules.archiveKind("Photos.7z"), .sevenZip)
        XCTAssertNil(FolderRules.archiveKind("page.txt"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: true, name: "Photos"), .symbol("folder"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Notes.zip"), .letters("ZIP"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Box.TAR.GZ"), .letters("TAR"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Front.jpg"), .symbol("photo.fill"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Clip.mp4"), .symbol("film.fill"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Song.m4a"), .symbol("music.note"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Invoice.pdf"), .letters("PDF"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "page.txt"), .symbol("doc.text.fill"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "Budget.xlsx"), .symbol("tablecells.fill"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "App.swift"), .symbol("curlybraces"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "index.html"), .symbol("globe"))
        XCTAssertEqual(FileSymbol.mark(isDirectory: false, name: "mystery.bin"), .symbol("doc.fill"))
        XCTAssertEqual(FolderRules.expandedName("page.gz", kind: .gzip), "page")
        XCTAssertEqual(TransferProgress.percent(sent: 0, total: 400), 0)
        XCTAssertEqual(TransferProgress.percent(sent: 100, total: 400), 25)
        XCTAssertEqual(TransferProgress.percent(sent: 400, total: 400), 100)
        XCTAssertEqual(TransferProgress.status("Sending", name: "clip.mp4", sent: 42, total: 100), "Sending clip.mp4 · 42%")
        XCTAssertNil(FolderRules.expandedName(".hidden.gz", kind: .gzip))
        let quoted = ArchiveCommand.extract(folder: "Parcel/Photos", file: "it's.zip", kind: .zip)
        XCTAssertTrue(quoted?.contains("'it'\\''s.zip'") == true)
        XCTAssertNil(ArchiveCommand.extract(folder: "../Parcel", file: "a.zip", kind: .zip))
        XCTAssertNil(ArchiveCommand.extract(folder: "Parcel", file: "notes.txt", kind: .zip))
        XCTAssertTrue(quoted?.contains("find . -depth \\( -name '__MACOSX'") == true)
        XCTAssertEqual(ArchiveCommand.removeFolder(path: "Parcel/Photos"), "set -f\nrm -rf -- 'Parcel/Photos'")
        XCTAssertNil(ArchiveCommand.removeFolder(path: "../secret"))
        let archive = "/tmp/parcel-download-AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE.tar.gz"
        let packed = ArchiveCommand.packFolder(folder: "Parcel/Photos", name: "June", archive: archive)
        XCTAssertTrue(packed?.contains("tar -czf '/tmp/parcel-download-AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE.tar.gz' -- 'June'") == true)
        XCTAssertTrue(packed?.contains("cd -- 'Parcel/Photos'") == true)
        XCTAssertNil(ArchiveCommand.packFolder(folder: "Parcel", name: "June", archive: "Parcel/June.tar.gz"))
        XCTAssertNil(ArchiveCommand.removeTemporaryArchive("Parcel/June.tar.gz"))
    }

    func testAFolderDownloadPacksOutsideTheParcelFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = home.appendingPathComponent("Parcel")
        let photos = folder.appendingPathComponent("June")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("hello".utf8).write(to: photos.appendingPathComponent("note.txt"))
        let archive = "/tmp/parcel-download-\(UUID().uuidString).tar.gz"
        defer { try? FileManager.default.removeItem(atPath: archive) }
        guard let command = ArchiveCommand.packFolder(folder: "Parcel", name: "June", archive: archive) else {
            return XCTFail("Expected a pack command")
        }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.currentDirectoryURL = home
        shell.arguments = ["-c", command]
        try shell.run()
        shell.waitUntilExit()
        XCTAssertEqual(shell.terminationStatus, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("June.tar.gz").path))
        let listing = Process()
        listing.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        listing.arguments = ["-tzf", archive]
        let pipe = Pipe()
        listing.standardOutput = pipe
        try listing.run()
        listing.waitUntilExit()
        let names = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(names.contains("June/note.txt"))
        guard let cleanup = ArchiveCommand.removeTemporaryArchive(archive) else {
            return XCTFail("Expected a cleanup command")
        }
        let remove = Process()
        remove.executableURL = URL(fileURLWithPath: "/bin/sh")
        remove.arguments = ["-c", cleanup]
        try remove.run()
        remove.waitUntilExit()
        XCTAssertEqual(remove.terminationStatus, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive))
    }

    func testUnzipExtractsInsideTheFolderAndRefusesAPathEscape() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = home.appendingPathComponent("Parcel")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("hello".utf8).write(to: folder.appendingPathComponent("note.txt"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "notes.zip", "note.txt"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("note.txt"))
        let extra = Process()
        extra.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        extra.currentDirectoryURL = folder
        extra.arguments = ["-c", """
        import zipfile
        z = zipfile.ZipFile('notes.zip', 'a')
        z.writestr('__MACOSX/._note.txt', 'junk')
        z.writestr('_MACOSX/extra.txt', 'junk')
        z.writestr('._note.txt', 'junk')
        z.close()
        """]
        try extra.run()
        extra.waitUntilExit()
        XCTAssertEqual(extra.terminationStatus, 0)

        guard let command = ArchiveCommand.extract(folder: "Parcel", file: "notes.zip", kind: .zip) else {
            return XCTFail("Expected an unzip command")
        }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.currentDirectoryURL = home
        shell.arguments = ["-c", command]
        try shell.run()
        shell.waitUntilExit()
        XCTAssertEqual(shell.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("note.txt")), "hello")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("__MACOSX").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("_MACOSX").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("._note.txt").path))

        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.currentDirectoryURL = folder
        python.arguments = ["-c", "import zipfile; z=zipfile.ZipFile('bad.zip','w'); z.writestr('../escape.txt','nope'); z.close()"]
        try python.run()
        python.waitUntilExit()
        XCTAssertEqual(python.terminationStatus, 0)
        guard let bad = ArchiveCommand.extract(folder: "Parcel", file: "bad.zip", kind: .zip) else {
            return XCTFail("Expected a command for the bad archive")
        }
        let refuse = Process()
        refuse.executableURL = URL(fileURLWithPath: "/bin/sh")
        refuse.currentDirectoryURL = home
        refuse.arguments = ["-c", bad]
        try refuse.run()
        refuse.waitUntilExit()
        XCTAssertNotEqual(refuse.terminationStatus, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("escape.txt").path))
    }

    func testTheUnzipInstallQuotesThePasswordAndDoesNotSaveIt() {
        let command = ArchiveCommand.installUnzip(password: "it's secret")
        XCTAssertTrue(command.contains("password='it'\\''s secret'"))
        XCTAssertTrue(command.contains("sudo -S -p \"\""))
        XCTAssertFalse(command.contains("password=it's secret"))
        let blank = ArchiveCommand.installUnzip(password: "")
        XCTAssertTrue(blank.contains("password=''"))
        XCTAssertTrue(blank.contains("sudo -n \"$@\""))
    }

    func testAnUpdateCheckIsDueOnceEachDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 23))!
        let nextDay = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 0, minute: 1))!
        XCTAssertTrue(UpdateSchedule.isDue(lastCheck: nil, now: morning, calendar: calendar))
        XCTAssertFalse(UpdateSchedule.isDue(lastCheck: morning, now: evening, calendar: calendar))
        XCTAssertTrue(UpdateSchedule.isDue(lastCheck: evening, now: nextDay, calendar: calendar))
    }

    func testTheSameVersionIsNotNewer() {
        XCTAssertFalse(AppUpdate.isNewer("1.0.0", than: "1.0"))
        XCTAssertFalse(AppUpdate.isNewer("1.0", than: "1.0.0"))
        XCTAssertTrue(AppUpdate.sameVersion("v1.0.0", "1.0"))
    }

    func testALaterVersionIsNewer() {
        XCTAssertTrue(AppUpdate.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(AppUpdate.isNewer("1.10", than: "1.2"))
        XCTAssertFalse(AppUpdate.isNewer("1.2", than: "1.10"))
        XCTAssertFalse(AppUpdate.isNewer("not-a-version", than: "1.0"))
    }

    func testAStableMacReleaseIsAccepted() throws {
        let release = try AppUpdate.macRelease(from: Data(parcelReleaseJSON.utf8))
        XCTAssertEqual(release.version, "1.0.1")
        XCTAssertEqual(release.assetURL.absoluteString, "https://github.com/gabeisaac/Parcel/releases/download/1.0.1/Parcel-mac.zip")
    }

    func testAPrereleaseOrForeignDownloadIsRefused() {
        XCTAssertThrowsError(try AppUpdate.macRelease(from: Data(parcelReleaseJSON.replacingOccurrences(of: "\"prerelease\": false", with: "\"prerelease\": true").utf8))) { error in
            XCTAssertEqual(error as? AppUpdateError, .noRelease)
        }
        let foreign = parcelReleaseJSON.replacingOccurrences(
            of: "https://github.com/gabeisaac/Parcel/releases/download/1.0.1/Parcel-mac.zip",
            with: "https://example.com/Parcel-mac.zip"
        )
        XCTAssertThrowsError(try AppUpdate.macRelease(from: Data(foreign.utf8))) { error in
            XCTAssertEqual(error as? AppUpdateError, .noRelease)
        }
    }

    func testComputersKeepTheOrderYouDragAndAPairCardRoundTrips() throws {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        XCTAssertEqual(ComputerOrder.moving([a, b, c], b, by: -1), [b, a, c])
        XCTAssertNil(ComputerOrder.moving([a, b, c], a, by: -1))
        XCTAssertEqual(ComputerOrder.reordering([a, b, c], c, before: a), [c, a, b])
        XCTAssertEqual(ComputerOrder.reordering([a, b, c], a, before: c), [b, c, a])
        XCTAssertNil(ComputerOrder.reordering([a, b, c], a, before: a))

        let card = PairCard(name: "Studio", host: "studio.local", user: "gabe", port: 22, folder: "Parcel")
        let line = try XCTUnwrap(card).line
        let pasted = try XCTUnwrap(PairCard(line: line))
        XCTAssertEqual(pasted, card)
        XCTAssertNil(PairCard(line: "parcel://pair?name=&host=studio.local&user=gabe&port=22&folder=Parcel"))
        XCTAssertNil(PairCard(line: "https://example.com"))

        let inbox = FileManager.default.temporaryDirectory.appendingPathComponent("parcel-inbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let stored = inbox.appendingPathComponent(UUID().uuidString + "__Note.txt")
        try Data("hello".utf8).write(to: stored)
        let collected = ShareInbox.collect(from: inbox)
        XCTAssertEqual(collected.map(\.lastPathComponent), ["Note.txt"])
        XCTAssertEqual(try String(contentsOf: collected[0], encoding: .utf8), "hello")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inbox.path), [])
    }
}

private let parcelReleaseJSON = """
{
  "tag_name": "1.0.1",
  "draft": false,
  "prerelease": false,
  "assets": [
    {
      "name": "notes.txt",
      "browser_download_url": "https://github.com/gabeisaac/Parcel/releases/download/1.0.1/notes.txt"
    },
    {
      "name": "Parcel-mac.zip",
      "browser_download_url": "https://github.com/gabeisaac/Parcel/releases/download/1.0.1/Parcel-mac.zip"
    }
  ]
}
"""
