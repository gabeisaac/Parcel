import Combine
import Foundation
import ParcelCore

public struct PendingSend: Identifiable, Equatable {
    public var id = UUID()
    public var computerID: UUID
    public var files: [OutgoingFile]

    public init(computerID: UUID, files: [OutgoingFile]) {
        self.computerID = computerID
        self.files = files
    }
}

public enum ListState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

@MainActor
public final class ParcelController: ObservableObject {
    @Published public private(set) var computers: [Computer] = []
    @Published public var selectedID: UUID?
    @Published public private(set) var files: [RemoteFile] = []
    @Published public private(set) var listState: ListState = .idle
    @Published public private(set) var banner: String?
    @Published public private(set) var busy = false
    @Published public private(set) var activity: String?
    @Published public var settings: AppSettings
    @Published public var showAdd = false
    @Published public var showSettings = false
    @Published public var pendingSend: PendingSend?
    @Published public var hostKeyProblem: ParcelTransferError?
    @Published public var previewURL: URL?

    public var selectedComputer: Computer? {
        computers.first { $0.id == selectedID }
    }

    private let directory: URL
    private let store: Store
    private let session: ParcelSession
    private var sshKeyPath = ""
    private var work: Task<Void, Never>?
    private var acceptNewOnce = false

    public init(directory: URL? = nil) {
        let folder = directory ?? ParcelController.supportDirectory()
        self.directory = folder
        store = Store(directory: folder)
        session = ParcelSession(hostKeys: HostKeyStore(directory: folder))
        let state = store.load()
        computers = state.computers
        sshKeyPath = state.sshKeyPath
        settings = state.settings
        selectedID = nil
    }

    public static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Parcel", isDirectory: true)
    }

    public static func documentsDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    public func add(_ computer: Computer) -> Bool {
        guard Validation.computerMessage(computer) == nil else {
            banner = Validation.computerMessage(computer)
            return false
        }
        computers.append(computer)
        selectedID = computer.id
        files = []
        listState = .idle
        save()
        return true
    }

    public func update(_ computer: Computer) -> Bool {
        guard let index = computers.firstIndex(where: { $0.id == computer.id }) else { return false }
        guard Validation.computerMessage(computer) == nil else {
            banner = Validation.computerMessage(computer)
            return false
        }
        computers[index] = computer
        save()
        return true
    }

    public func remove(_ computer: Computer, revokeLoginKey: Bool) {
        perform { [self] in
            if revokeLoginKey {
                guard !sshKeyPath.isEmpty else { throw ParcelTransferError.needsPairing }
                let line = try ManagedKey.publicKeyLine(at: sshKeyPath)
                try await session.revoke(computer: computer, keyPath: sshKeyPath, publicKeyLine: line)
            }
            computers.removeAll { $0.id == computer.id }
            if selectedID == computer.id {
                selectedID = nil
                files = []
                listState = .idle
            }
            save()
        }
    }

    public func pair(_ computer: Computer, password: String) {
        let password = password
        perform { [self] in
            let key = try ManagedKey.loadOrCreate(in: directory)
            sshKeyPath = key.privateKeyPath
            save()
            try await session.pair(
                computer: computer,
                password: password,
                keyPath: key.privateKeyPath,
                publicKeyLine: key.publicKeyLine
            )
            banner = "Paired"
            try await reload(computer)
        }
    }

    public func refresh() {
        guard let computer = selectedComputer else { return }
        perform { [self] in
            try await reload(computer)
        }
    }

    public func trustHostKey() {
        guard let computer = selectedComputer else { return }
        let host = computer.port == 22 ? computer.host : "[\(computer.host)]:\(computer.port)"
        session.hostKeys.forget(host)
        acceptNewOnce = true
        hostKeyProblem = nil
        refresh()
    }

    public func setAppearance(_ appearance: AppAppearance) {
        settings.appearance = appearance
        save()
    }

    public func setShowMenuBar(_ shown: Bool) {
        guard settings.showMenuBar != shown else { return }
        settings.showMenuBar = shown
        save()
    }

    public func stageSend(to computer: Computer, files outgoing: [OutgoingFile]) {
        guard !busy else { return }
        selectedID = computer.id
        let usable = outgoing.compactMap { file -> OutgoingFile? in
            guard let name = FolderRules.fileName(file.name) else { return nil }
            return OutgoingFile(name: name, url: file.url)
        }
        guard !usable.isEmpty else {
            banner = "Choose a file to send."
            return
        }
        pendingSend = PendingSend(computerID: computer.id, files: usable)
    }

    public func stageNote(_ text: String, to computer: Computer) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            banner = "The clipboard is empty."
            return
        }
        let name = FolderRules.noteName(at: Date())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try Data(trimmed.utf8).write(to: url, options: .atomic)
        } catch {
            banner = "Couldn't read that note."
            return
        }
        stageSend(to: computer, files: [OutgoingFile(name: name, url: url)])
    }

    public func commitSend(_ choice: ExistingChoice?) {
        guard let pending = pendingSend,
              let computer = computers.first(where: { $0.id == pending.computerID }) else { return }
        pendingSend = nil
        let request = pending
        selectedID = computer.id
        perform { [self] in
            try await reload(computer)
            let existing = Set(files.map(\.name))
            guard let names = FolderRules.sending(request.files.map(\.name), existing: existing, choice: choice) else {
                pendingSend = request
                return
            }
            if names.isEmpty {
                banner = "Nothing new to send."
                return
            }
            let chosen = request.files.filter { names.contains($0.name) }
            for file in chosen {
                try Task.checkCancellation()
                activity = "Sending \(file.name)"
                try await session.upload(computer: computer, keyPath: sshKeyPath, file: file)
            }
            try await reload(computer)
            banner = "Sent"
        }
    }

    public func download(_ file: RemoteFile, to destination: URL) {
        guard let computer = selectedComputer, !file.isDirectory else { return }
        perform { [self] in
            activity = "Downloading \(file.name)"
            try await session.download(
                computer: computer,
                keyPath: sshKeyPath,
                fileName: file.name,
                to: destination
            )
            banner = "Saved \(file.name)"
        }
    }

    public func view(_ file: RemoteFile) {
        guard let computer = selectedComputer, !file.isDirectory else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Parcel-preview-\(UUID().uuidString)", isDirectory: true)
        let destination = folder.appendingPathComponent(file.name)
        perform { [self] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            activity = "Opening \(file.name)"
            try await session.download(computer: computer, keyPath: sshKeyPath, fileName: file.name, to: destination)
            previewURL = destination
        }
    }

    public func delete(_ file: RemoteFile) {
        guard let computer = selectedComputer, !file.isDirectory else { return }
        let name = file.name
        perform { [self] in
            activity = "Deleting \(name)"
            try await session.remove(computer: computer, keyPath: sshKeyPath, fileName: name)
            try await reload(computer)
            if files.contains(where: { $0.name == name }) {
                throw ParcelTransferError.failed("Couldn't delete \(name).")
            }
            banner = "Deleted \(name)"
        }
    }

    public func stop() {
        work?.cancel()
    }

    public func conflicts(for pending: PendingSend) -> [String] {
        FolderRules.conflicts(in: pending.files.map(\.name), existing: Set(files.map(\.name)))
    }

    private func reload(_ computer: Computer) async throws {
        listState = .loading
        let acceptNew = acceptNewOnce
        acceptNewOnce = false
        do {
            let listed = try await session.list(computer: computer, keyPath: sshKeyPath, acceptNew: acceptNew)
            guard selectedID == computer.id else { return }
            files = listed
            listState = .ready
            hostKeyProblem = nil
        } catch is CancellationError {
            if listState == .loading {
                listState = files.isEmpty ? .idle : .ready
            }
            throw CancellationError()
        } catch {
            if selectedID == computer.id {
                files = []
                listState = .failed((error as? ParcelTransferError)?.message ?? "Couldn't open the Parcel folder.")
            }
            throw error
        }
    }

    private func perform(_ body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        hostKeyProblem = nil
        if banner?.hasPrefix("Failed") == true {
            banner = nil
        }
        work = Task { @MainActor in
            do {
                try await body()
            } catch is CancellationError {
                if banner == nil { banner = nil }
            } catch let error as ParcelTransferError {
                switch error {
                case .hostKeyUnknown, .hostKeyChanged:
                    hostKeyProblem = error
                    banner = error.message
                case .needsPairing:
                    banner = error.message
                default:
                    banner = "Failed. \(error.message)"
                }
            } catch {
                banner = "Failed. Couldn't finish the transfer."
            }
            busy = false
            activity = nil
            work = nil
        }
    }

    private func save() {
        do {
            try store.save(PersistedState(computers: computers, sshKeyPath: sshKeyPath, settings: settings))
        } catch {
            banner = "Couldn't save the computer list."
        }
    }

    public func saveSettings() {
        save()
    }
}
