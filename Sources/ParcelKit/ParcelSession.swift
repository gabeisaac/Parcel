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

    public func list(computer: Computer, keyPath: String, acceptNew: Bool) async throws -> [RemoteFile] {
        guard let folder = FolderRules.normalizedFolder(computer.folder) else {
            throw ParcelTransferError.failed("Enter a folder inside the home directory.")
        }
        return try await withClient(computer, acceptNew: acceptNew, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                try await self.prepare(folder: folder, sftp: sftp)
                let names = try await sftp.listDirectory(atPath: folder)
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

    public func upload(computer: Computer, keyPath: String, file: OutgoingFile) async throws {
        guard let remote = FolderRules.childPath(folder: computer.folder, file: file.name) else {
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
                    while offset < size {
                        try Task.checkCancellation()
                        let chunk = try handle.read(upToCount: 32 * 1024) ?? Data()
                        if chunk.isEmpty { break }
                        var buffer = ByteBufferAllocator().buffer(capacity: chunk.count)
                        buffer.writeBytes(chunk)
                        try await remoteFile.write(buffer, at: offset)
                        offset += UInt64(chunk.count)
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

    public func remove(computer: Computer, keyPath: String, fileName: String) async throws {
        guard let remote = FolderRules.childPath(folder: computer.folder, file: fileName) else {
            throw ParcelTransferError.failed("That file cannot be deleted.")
        }
        try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
            try await self.withQuietSFTP(client) { sftp in
                try await sftp.remove(at: remote)
            }
        }
    }

    public func download(computer: Computer, keyPath: String, fileName: String, to destination: URL) async throws {
        guard let remote = FolderRules.childPath(folder: computer.folder, file: fileName) else {
            throw ParcelTransferError.failed("That file cannot be downloaded.")
        }
        let partial = PartialFile.url(for: destination)
        PartialFile.discard(partial)
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let output = try FileHandle(forWritingTo: partial)
        do {
            try await withClient(computer, acceptNew: false, password: nil, keyPath: keyPath) { client in
                try await self.withQuietSFTP(client) { sftp in
                    let remoteFile = try await sftp.openFile(filePath: remote, flags: .read)
                    do {
                        let attributes = try await remoteFile.readAttributes()
                        var offset: UInt64 = 0
                        let total = attributes.size
                        while true {
                            try Task.checkCancellation()
                            if let total, offset >= total { break }
                            let length = UInt32(32 * 1024)
                            let chunk = try await remoteFile.read(from: offset, length: length)
                            if chunk.readableBytes == 0 { break }
                            let data = Data(chunk.readableBytesView)
                            try output.write(contentsOf: data)
                            offset += UInt64(chunk.readableBytes)
                            if let total, offset >= total { break }
                        }
                        try? await remoteFile.close()
                    } catch {
                        try? await remoteFile.close()
                        throw error
                    }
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
