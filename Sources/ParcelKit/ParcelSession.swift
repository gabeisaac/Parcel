import Citadel
import Foundation
import NIO
import ParcelCore

public enum ParcelTransferError: Error, Equatable {
    case needsPairing
    case hostKeyUnknown
    case hostKeyChanged
    case passwordRejected
    case folderIsFile
    case failed(String)

    public var message: String {
        switch self {
        case .needsPairing:
            return "Pair this computer to use its Parcel folder."
        case .hostKeyUnknown:
            return "Trust the host key before connecting."
        case .hostKeyChanged:
            return "The host key changed. Trust it only if you expected that."
        case .passwordRejected:
            return "The password was not accepted."
        case .folderIsFile:
            return "That folder name is already a file."
        case .failed(let message):
            return message
        }
    }
}

public final class ParcelSession: @unchecked Sendable {
    public let hostKeys: HostKeyStore

    public init(hostKeys: HostKeyStore) {
        self.hostKeys = hostKeys
    }

    public func pair(computer: Computer, password: String, keyPath: String, publicKeyLine: String) async throws {
        guard let command = KeyMaterial.authorizedKeysCommand(publicKeyLine: publicKeyLine) else {
            throw ParcelTransferError.failed("The SSH public key is not in a form Parcel can install.")
        }
        let client = try await connect(computer, acceptNew: true, password: password, keyPath: nil)
        do {
            let result = try await run(command, on: client)
            guard result.exitCode == 0 else {
                throw ParcelTransferError.failed(Self.firstLine(result.stderr) ?? "Couldn't install the login key.")
            }
        } catch {
            try? await client.close()
            throw error
        }
        try? await client.close()
        try await prepareFolder(computer: computer, keyPath: keyPath, acceptNew: false)
    }

    public func revoke(computer: Computer, keyPath: String, publicKeyLine: String) async throws {
        guard let command = KeyMaterial.revokeAuthorizedKeyCommand(publicKeyLine: publicKeyLine) else {
            throw ParcelTransferError.failed("The SSH public key is not in a form Parcel can remove.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            let result = try await self.run(command, on: client)
            guard result.exitCode == 0 else {
                throw ParcelTransferError.failed("The login key is still on \(computer.name).")
            }
        }
    }

    public func list(computer: Computer, keyPath: String, acceptNew: Bool, relativePath: [String]) async throws -> [RemoteFile] {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath) else {
            throw ParcelTransferError.failed("Enter a folder inside the home directory.")
        }
        return try await withClient(computer, acceptNew: acceptNew, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                try await self.prepare(folder: root, sftp: sftp)
                let names: [SFTPMessage.Name]
                do {
                    names = try await sftp.listDirectory(atPath: folder)
                } catch {
                    if relativePath.isEmpty { throw error }
                    throw ParcelTransferError.failed("That folder is no longer there.")
                }
                let entries = names.flatMap(\.components).map { component in
                    RawEntry(
                        name: component.filename,
                        longname: component.longname,
                        permissions: component.attributes.permissions,
                        size: component.attributes.size ?? 0,
                        modified: component.attributes.accessModificationTime?.modificationTime
                    )
                }
                return FolderRules.visible(entries)
            }
        }
    }

    public func upload(
        computer: Computer,
        keyPath: String,
        file: OutgoingFile,
        relativePath: [String],
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let remote = FolderRules.childPath(folder: folder, file: file.name) else {
            throw ParcelTransferError.failed("That file name cannot be sent.")
        }
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                let remoteFile = try await sftp.openFile(filePath: remote, flags: [.write, .create, .truncate])
                do {
                    var offset: UInt64 = 0
                    var reported = -1
                    await Self.report(onProgress, sent: 0, total: size, lastPercent: &reported)
                    while offset < size {
                        try Task.checkCancellation()
                        let chunk = try handle.read(upToCount: 32 * 1024) ?? Data()
                        if chunk.isEmpty { break }
                        var buffer = ByteBufferAllocator().buffer(capacity: chunk.count)
                        buffer.writeBytes(chunk)
                        try await remoteFile.write(buffer, at: offset)
                        offset += UInt64(chunk.count)
                        await Self.report(onProgress, sent: offset, total: size, lastPercent: &reported)
                    }
                    // Closing can fail after the bytes are already on the computer.
                    try? await remoteFile.close()
                } catch {
                    try? await remoteFile.close()
                    throw error
                }
            }
        }
    }

    public func remove(computer: Computer, keyPath: String, fileName: String, relativePath: [String], isDirectory: Bool) async throws {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let remote = FolderRules.childPath(folder: folder, file: fileName) else {
            throw ParcelTransferError.failed("That file cannot be deleted.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            if isDirectory {
                guard let command = ArchiveCommand.removeFolder(path: remote) else {
                    throw ParcelTransferError.failed("That folder cannot be deleted.")
                }
                let result = try await self.run(command, on: client)
                guard result.exitCode == 0 else {
                    throw ParcelTransferError.failed(Self.firstLine(result.stderr) ?? "Couldn't delete \(fileName).")
                }
                return
            }
            try await self.withQuietSFTP(client) { sftp in
                try await sftp.remove(at: remote)
            }
        }
    }

    public func rename(
        computer: Computer,
        keyPath: String,
        from: String,
        to: String,
        relativePath: [String],
        replacingDirectory: Bool?
    ) async throws {
        guard from != to,
              let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let oldPath = FolderRules.childPath(folder: folder, file: from),
              let newPath = FolderRules.childPath(folder: folder, file: to) else {
            throw ParcelTransferError.failed("That name cannot be used.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            if let replacingDirectory {
                if replacingDirectory {
                    guard let command = ArchiveCommand.removeFolder(path: newPath) else {
                        throw ParcelTransferError.failed("That name cannot be used.")
                    }
                    let result = try await self.run(command, on: client)
                    guard result.exitCode == 0 else {
                        throw ParcelTransferError.failed(Self.firstLine(result.stderr) ?? "Couldn't rename \(from).")
                    }
                } else {
                    try await self.withQuietSFTP(client) { sftp in
                        try await sftp.remove(at: newPath)
                    }
                }
            }
            try await self.withQuietSFTP(client) { sftp in
                try await sftp.rename(at: oldPath, to: newPath)
            }
        }
    }

    public func download(
        computer: Computer,
        keyPath: String,
        fileName: String,
        relativePath: [String],
        to destination: URL,
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let remote = FolderRules.childPath(folder: folder, file: fileName) else {
            throw ParcelTransferError.failed("That file cannot be downloaded.")
        }
        let partial = PartialFile.url(for: destination)
        PartialFile.discard(partial)
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let output = try FileHandle(forWritingTo: partial)
        do {
            try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
                try await self.withQuietSFTP(client) { sftp in
                    try await self.transfer(remote, to: output, sftp: sftp, onProgress: onProgress)
                }
            }
            try output.close()
            try PartialFile.finish(partial: partial, destination: destination)
        } catch {
            try? output.close()
            PartialFile.discard(partial)
            throw error
        }
    }

    public func downloadDirectory(
        computer: Computer,
        keyPath: String,
        fileName: String,
        relativePath: [String],
        to destination: URL,
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let remote = FolderRules.childPath(folder: folder, file: fileName) else {
            throw ParcelTransferError.failed("That folder cannot be downloaded.")
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("parcel-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let unpacked = staging.appendingPathComponent(fileName)
        #if os(macOS)
        try await downloadPackedFolder(
            computer: computer,
            keyPath: keyPath,
            folder: folder,
            name: fileName,
            to: unpacked,
            onProgress: onProgress
        )
        #else
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                try await self.copyDirectory(remote, to: unpacked, sftp: sftp, depth: 0, onProgress: onProgress)
            }
        }
        #endif
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        do {
            try FileManager.default.moveItem(at: unpacked, to: destination)
        } catch {
            try FileManager.default.copyItem(at: unpacked, to: destination)
        }
    }

    #if os(macOS)
    /// Packs the folder in /tmp on the computer, downloads that archive, then removes it there.
    private func downloadPackedFolder(
        computer: Computer,
        keyPath: String,
        folder: String,
        name: String,
        to unpacked: URL,
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        let archive = "/tmp/parcel-download-\(UUID().uuidString).tar.gz"
        guard let pack = ArchiveCommand.packFolder(folder: folder, name: name, archive: archive),
              let cleanup = ArchiveCommand.removeTemporaryArchive(archive) else {
            throw ParcelTransferError.failed("That folder cannot be downloaded.")
        }
        let localArchive = FileManager.default.temporaryDirectory.appendingPathComponent("parcel-download-\(UUID().uuidString).tar.gz")
        defer { try? FileManager.default.removeItem(at: localArchive) }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            let packed = try await self.run(pack, on: client)
            guard packed.exitCode == 0 else {
                _ = try? await self.run(cleanup, on: client)
                throw ParcelTransferError.failed(Self.firstLine(packed.stderr) ?? "Couldn't download that folder.")
            }
            do {
                FileManager.default.createFile(atPath: localArchive.path, contents: nil)
                let output = try FileHandle(forWritingTo: localArchive)
                do {
                    try await self.withQuietSFTP(client) { sftp in
                        try await self.transfer(archive, to: output, sftp: sftp, onProgress: onProgress)
                    }
                    try output.close()
                } catch {
                    try? output.close()
                    throw error
                }
            } catch {
                _ = try? await self.run(cleanup, on: client)
                throw error
            }
            _ = try? await self.run(cleanup, on: client)
        }
        try Self.unpackFolder(localArchive, named: name, to: unpacked)
    }

    private static func unpackFolder(_ archive: URL, named name: String, to destination: URL) throws {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("parcel-unpack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", staging.path]
        try tar.run()
        tar.waitUntilExit()
        let unpacked = staging.appendingPathComponent(name)
        var isDirectory: ObjCBool = false
        guard tar.terminationStatus == 0,
              FileManager.default.fileExists(atPath: unpacked.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ParcelTransferError.failed("Couldn't download that folder.")
        }
        try FileManager.default.moveItem(at: unpacked, to: destination)
    }
    #endif

    #if !os(macOS)
    private func copyDirectory(
        _ remote: String,
        to destination: URL,
        sftp: SFTPClient,
        depth: Int,
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        if depth > 32 {
            throw ParcelTransferError.failed("That folder is too deep.")
        }
        let names: [SFTPMessage.Name]
        do {
            names = try await sftp.listDirectory(atPath: remote)
        } catch {
            throw ParcelTransferError.failed("That folder is no longer there.")
        }
        let entries = names.flatMap(\.components).map { component in
            RawEntry(
                name: component.filename,
                longname: component.longname,
                permissions: component.attributes.permissions,
                size: component.attributes.size ?? 0,
                modified: component.attributes.accessModificationTime?.modificationTime
            )
        }
        for file in FolderRules.visible(entries) {
            try Task.checkCancellation()
            guard let child = FolderRules.childPath(folder: remote, file: file.name) else { continue }
            let local = destination.appendingPathComponent(file.name)
            if file.isDirectory {
                try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
                try await copyDirectory(child, to: local, sftp: sftp, depth: depth + 1, onProgress: onProgress)
            } else {
                let partial = PartialFile.url(for: local)
                PartialFile.discard(partial)
                FileManager.default.createFile(atPath: partial.path, contents: nil)
                let output = try FileHandle(forWritingTo: partial)
                do {
                    try await transfer(child, to: output, sftp: sftp, onProgress: onProgress)
                    try output.close()
                    try PartialFile.finish(partial: partial, destination: local)
                } catch {
                    try? output.close()
                    PartialFile.discard(partial)
                    throw error
                }
            }
        }
    }
    #endif

    private func transfer(
        _ remote: String,
        to output: FileHandle,
        sftp: SFTPClient,
        onProgress: (@Sendable (UInt64, UInt64) async -> Void)? = nil
    ) async throws {
        let remoteFile = try await sftp.openFile(filePath: remote, flags: .read)
        do {
            let attributes = try await remoteFile.readAttributes()
            var offset: UInt64 = 0
            let total = attributes.size ?? 0
            var reported = -1
            await Self.report(onProgress, sent: 0, total: total, lastPercent: &reported)
            while true {
                try Task.checkCancellation()
                if total > 0, offset >= total { break }
                let chunk = try await remoteFile.read(from: offset, length: 32 * 1024)
                if chunk.readableBytes == 0 { break }
                try output.write(contentsOf: Data(chunk.readableBytesView))
                offset += UInt64(chunk.readableBytes)
                await Self.report(onProgress, sent: offset, total: total, lastPercent: &reported)
                if total > 0, offset >= total { break }
            }
            try? await remoteFile.close()
        } catch {
            try? await remoteFile.close()
            throw error
        }
    }

    /// Reports a new whole-number percent. Repeated calls at the same percent do not hop back to the interface.
    private static func report(
        _ onProgress: (@Sendable (UInt64, UInt64) async -> Void)?,
        sent: UInt64,
        total: UInt64,
        lastPercent: inout Int
    ) async {
        guard let onProgress, total > 0 else { return }
        let percent = TransferProgress.percent(sent: sent, total: total)
        guard percent != lastPercent else { return }
        lastPercent = percent
        await onProgress(sent, total)
    }

    public func unzip(computer: Computer, keyPath: String, fileName: String, relativePath: [String]) async throws {
        guard let kind = FolderRules.archiveKind(fileName),
              let root = FolderRules.normalizedFolder(computer.folder),
              let folder = FolderRules.located(root: root, place: relativePath),
              let command = ArchiveCommand.extract(folder: folder, file: fileName, kind: kind) else {
            throw ParcelTransferError.failed("Parcel can't unzip that file.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            let result = try await self.run(command, on: client)
            guard result.exitCode == 0 else {
                throw ParcelTransferError.failed(Self.firstLine(result.stderr) ?? "Couldn't unzip \(fileName).")
            }
        }
    }

    public func installUnzip(computer: Computer, keyPath: String, password: String) async throws {
        let command = ArchiveCommand.installUnzip(password: password)
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            let result = try await self.run(command, on: client)
            guard result.exitCode == 0 else {
                let line = Self.firstLine(result.stderr) ?? ""
                let lower = line.lowercased()
                if lower.contains("sorry") || lower.contains("password") || lower.contains("a terminal is required") {
                    throw ParcelTransferError.failed("The password was not accepted.")
                }
                throw ParcelTransferError.failed(line.isEmpty ? "Couldn't install unzip." : line)
            }
        }
    }

    public func makeFolder(computer: Computer, keyPath: String, name: String, relativePath: [String]) async throws {
        guard let root = FolderRules.normalizedFolder(computer.folder),
              let parent = FolderRules.located(root: root, place: relativePath),
              let remote = FolderRules.childPath(folder: parent, file: name) else {
            throw ParcelTransferError.failed("That folder name cannot be used.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                if let attributes = try? await sftp.getAttributes(at: remote) {
                    if FolderRules.kind(permissions: attributes.permissions, longname: "") == .directory {
                        return
                    }
                    throw ParcelTransferError.failed("That name is already a file.")
                }
                var attributes = SFTPFileAttributes()
                attributes.permissions = 0o755
                do {
                    try await sftp.createDirectory(atPath: remote, attributes: attributes)
                } catch {
                    if let attributes = try? await sftp.getAttributes(at: remote),
                       FolderRules.kind(permissions: attributes.permissions, longname: "") == .directory {
                        return
                    }
                    throw ParcelTransferError.failed("Couldn't create that folder.")
                }
            }
        }
    }

    public func prepareFolder(computer: Computer, keyPath: String, acceptNew: Bool) async throws {
        guard let folder = FolderRules.normalizedFolder(computer.folder) else {
            throw ParcelTransferError.failed("Enter a folder inside the home directory.")
        }
        try await withClient(computer, acceptNew: acceptNew, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                try await self.prepare(folder: folder, sftp: sftp)
            }
        }
    }

    /// The transfer itself is done before the SFTP channel closes. A close error is not a failed send.
    private func withQuietSFTP<T>(_ client: SSHClient, _ body: (SFTPClient) async throws -> T) async throws -> T {
        let sftp = try await client.openSFTP()
        do {
            let value = try await body(sftp)
            try? await sftp.close()
            return value
        } catch {
            try? await sftp.close()
            throw error
        }
    }

    private func prepare(folder: String, sftp: SFTPClient) async throws {
        var built = ""
        for part in folder.split(separator: "/").map(String.init) {
            built = built.isEmpty ? part : built + "/" + part
            if let attributes = try? await sftp.getAttributes(at: built) {
                if FolderRules.kind(permissions: attributes.permissions, longname: "") == .directory {
                    continue
                }
                throw ParcelTransferError.folderIsFile
            }
            do {
                var attributes = SFTPFileAttributes()
                attributes.permissions = 0o755
                try await sftp.createDirectory(atPath: built, attributes: attributes)
            } catch ParcelTransferError.folderIsFile {
                throw ParcelTransferError.folderIsFile
            } catch {
                if let attributes = try? await sftp.getAttributes(at: built),
                   FolderRules.kind(permissions: attributes.permissions, longname: "") == .directory {
                    continue
                }
                throw ParcelTransferError.failed("Couldn't create the Parcel folder.")
            }
        }
    }

    private func withClient<T>(
        _ computer: Computer,
        acceptNew: Bool,
        password: String?,
        keyPath: String?,
        _ body: (SSHClient) async throws -> T
    ) async throws -> T {
        let client = try await connect(computer, acceptNew: acceptNew, password: password, keyPath: keyPath)
        do {
            let value = try await body(client)
            try? await client.close()
            return value
        } catch {
            try? await client.close()
            throw Self.mapped(error)
        }
    }

    private static func mapped(_ error: Error) -> Error {
        if error is CancellationError || error is ParcelTransferError { return error }
        if let sftp = error as? SFTPError {
            switch sftp {
            case .errorStatus:
                return ParcelTransferError.failed("The computer refused that file.")
            case .connectionClosed:
                return ParcelTransferError.failed("The connection closed during the transfer.")
            default:
                return ParcelTransferError.failed("Couldn't finish the transfer.")
            }
        }
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == "The operation couldn’t be completed." {
            return ParcelTransferError.failed("Couldn't finish the transfer.")
        }
        return ParcelTransferError.failed(text)
    }

    private func connect(
        _ computer: Computer,
        acceptNew: Bool,
        password: String?,
        keyPath: String?
    ) async throws -> SSHClient {
        guard Validation.computerMessage(computer) == nil else {
            throw ParcelTransferError.failed(Validation.computerMessage(computer) ?? "Check this computer's settings.")
        }
        let authentication: SSHAuthenticationMethod
        if let password {
            authentication = .passwordBased(username: computer.user, password: password)
        } else if let keyPath, !keyPath.isEmpty {
            let pem = try String(contentsOfFile: keyPath, encoding: .utf8)
            let key = try Ed25519OpenSSH.privateKey(fromPEM: pem)
            authentication = .ed25519(username: computer.user, privateKey: key)
        } else {
            throw ParcelTransferError.needsPairing
        }
        let gate = HostKeyGate(
            host: computer.port == 22 ? computer.host : "[\(computer.host)]:\(computer.port)",
            acceptNew: acceptNew,
            store: hostKeys
        )
        do {
            return try await SSHClient.connect(
                host: computer.host,
                port: computer.port,
                authenticationMethod: authentication,
                hostKeyValidator: .custom(gate),
                reconnect: .never,
                connectTimeout: .seconds(Int64(computer.connectTimeoutSeconds))
            )
        } catch let error as HostKeyTrustError {
            switch error {
            case .changed: throw ParcelTransferError.hostKeyChanged
            case .unknown, .unreadable: throw ParcelTransferError.hostKeyUnknown
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Self.connectionError(error, usedPassword: password != nil)
        }
    }

    private func run(_ command: String, on client: SSHClient) async throws -> (exitCode: Int32, stderr: String) {
        var stderr = ""
        do {
            let stream = try await client.executeCommandStream(command)
            for try await chunk in stream {
                try Task.checkCancellation()
                if case .stderr(var buffer) = chunk {
                    stderr += buffer.readString(length: buffer.readableBytes) ?? ""
                }
            }
            return (0, stderr)
        } catch let failed as SSHClient.CommandFailed {
            return (Int32(failed.exitCode), stderr)
        }
    }

    private static func connectionError(_ error: Error, usedPassword: Bool) -> ParcelTransferError {
        let text = String(describing: error) + "\n" + error.localizedDescription
        let lower = text.lowercased()
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return .hostKeyChanged
        }
        if text.contains("Host key verification failed") || text.contains("InvalidHostKey") {
            return .hostKeyUnknown
        }
        if usedPassword && (lower.contains("authentication") || lower.contains("permission denied")) {
            return .passwordRejected
        }
        if lower.contains("authentication") || lower.contains("permission denied") {
            return .needsPairing
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return .failed("The connection timed out.")
        }
        if lower.contains("connection refused") {
            return .failed("The connection was refused.")
        }
        if lower.contains("resolve") || lower.contains("nodename") || lower.contains("dns") {
            return .failed("Couldn't find that computer.")
        }
        return .failed("Couldn't connect.")
    }

    private static func firstLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) }.flatMap {
            $0.isEmpty ? nil : $0
        }
    }
}
