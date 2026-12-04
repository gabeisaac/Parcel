import AppKit
import Foundation
import ParcelCore

enum MacUpdateError: LocalizedError {
    case unreachable
    case noMacDownload
    case needsApplicationsFolder
    case couldNotInstall

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return "Could not check for updates. Try again."
        case .noMacDownload:
            return "The latest release has no Mac download."
        case .needsApplicationsFolder:
            return "Move Parcel to the Applications folder, then check again."
        case .couldNotInstall:
            return "The download could not be installed."
        }
    }
}

enum UpdatePhase: Equatable {
    case idle
    case checking
    case downloading
    case installing
}

@MainActor
final class MacUpdater: ObservableObject {
    @Published private(set) var availableVersion: String?
    @Published private(set) var status = ""
    @Published private(set) var installError: String?
    @Published private(set) var isBusy = false
    @Published private(set) var phase: UpdatePhase = .idle

    /// Settings and other sheets have to close first. A sheet left open keeps Parcel from quitting.
    var prepareToQuit: () -> Void = {}

    var buttonTitle: String {
        switch phase {
        case .downloading: return "Downloading…"
        case .installing: return "Installing…"
        case .idle, .checking: return "Update"
        }
    }

    private let session: URLSession
    private let redirectGate: UpdateRedirectGate
    private let defaults: UserDefaults
    private var started = false
    private var dayTimer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var updateTask: Task<Void, Never>?

    private let lastCheckKey = "Parcel.lastUpdateCheck"
    private let lastAttemptKey = "Parcel.lastUpdateAttempt"
    private let offeredVersionKey = "Parcel.offeredUpdateVersion"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let gate = UpdateRedirectGate()
        redirectGate = gate
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        session = URLSession(configuration: configuration, delegate: gate, delegateQueue: nil)
    }

    /// One quiet check on launch, then one more each local day the app stays open.
    func startAutomaticChecks() {
        guard !started else { return }
        started = true
        restoreOffer()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.checkIfDue()
            }
        }
        scheduleNextDay()
        removeReplacedCopy()
        checkIfDue()
    }

    func checkFromSettings() {
        guard !isBusy else { return }
        installError = nil
        isBusy = true
        phase = .checking
        status = "Checking…"
        runUpdateTask { await self.finishLook(announce: true) }
    }

    func installOfferedUpdate() {
        guard !isBusy, let version = availableVersion else { return }
        installError = nil
        guard (try? requireApplicationsCopy()) != nil else {
            let message = MacUpdateError.needsApplicationsFolder.localizedDescription
            status = message
            installError = message
            return
        }
        isBusy = true
        phase = .downloading
        status = "Downloading \(version)…"
        runUpdateTask { await self.finishInstall() }
    }

    func dismissInstallError() {
        installError = nil
    }

    /// The button's own task is cancelled when its title changes. A detached task keeps the download going.
    private func runUpdateTask(_ body: @escaping @MainActor () async -> Void) {
        updateTask = Task.detached { @MainActor in
            await body()
        }
    }

    private func checkIfDue() {
        guard !isBusy else { return }
        restoreOffer()
        let now = Date()
        guard UpdateSchedule.isDue(lastCheck: lastCheckDate, now: now) else { return }
        if let lastAttemptDate, now.timeIntervalSince(lastAttemptDate) < 60 * 60 { return }
        defaults.set(now.timeIntervalSince1970, forKey: lastAttemptKey)
        isBusy = true
        phase = .checking
        runUpdateTask { await self.finishLook(announce: false) }
    }

    private func finishLook(announce: Bool) async {
        defer {
            if phase == .checking {
                isBusy = false
                phase = .idle
            }
        }
        do {
            let release = try await fetchRelease()
            recordCheck()
            let current = currentVersion
            if AppUpdate.isNewer(release.version, than: current) {
                rememberOffer(release.version)
                status = announce ? "Parcel \(release.version) is available." : ""
            } else {
                clearOffer()
                status = announce ? "Parcel \(current) is the current version." : ""
            }
        } catch let error as MacUpdateError {
            if announce { status = error.localizedDescription }
        } catch let error as AppUpdateError {
            if announce {
                status = error == .noRelease
                    ? MacUpdateError.noMacDownload.localizedDescription
                    : MacUpdateError.unreachable.localizedDescription
            }
        } catch {
            if announce { status = MacUpdateError.unreachable.localizedDescription }
        }
    }

    private func finishInstall() async {
        var willRestart = false
        defer {
            if !willRestart {
                isBusy = false
                phase = .idle
            }
        }
        do {
            let release = try await fetchRelease()
            let current = currentVersion
            guard AppUpdate.isNewer(release.version, than: current) else {
                clearOffer()
                status = "Parcel \(current) is the current version."
                return
            }
            rememberOffer(release.version)
            phase = .downloading
            status = "Downloading \(release.version)…"
            let zip = try await download(release.assetURL)
            phase = .installing
            status = "Installing \(release.version). Parcel will restart."
            try await install(zip: zip, expectedVersion: release.version)
            willRestart = true
            quitReplacedApp()
        } catch let error as MacUpdateError {
            failInstall(error.localizedDescription)
        } catch let error as AppUpdateError {
            failInstall(error == .noRelease
                ? MacUpdateError.noMacDownload.localizedDescription
                : MacUpdateError.unreachable.localizedDescription)
        } catch {
            failInstall(MacUpdateError.unreachable.localizedDescription)
        }
    }

    private func failInstall(_ message: String) {
        status = message
        installError = message
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private var lastCheckDate: Date? {
        storedDate(lastCheckKey)
    }

    private var lastAttemptDate: Date? {
        storedDate(lastAttemptKey)
    }

    private func storedDate(_ key: String) -> Date? {
        let interval = defaults.double(forKey: key)
        guard interval > 0 else { return nil }
        return Date(timeIntervalSince1970: interval)
    }

    private func recordCheck() {
        defaults.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
    }

    private func restoreOffer() {
        guard let stored = defaults.string(forKey: offeredVersionKey),
              AppUpdate.isNewer(stored, than: currentVersion) else {
            if defaults.object(forKey: offeredVersionKey) != nil {
                defaults.removeObject(forKey: offeredVersionKey)
            }
            availableVersion = nil
            return
        }
        availableVersion = stored
    }

    private func rememberOffer(_ version: String) {
        availableVersion = version
        defaults.set(version, forKey: offeredVersionKey)
    }

    private func clearOffer() {
        availableVersion = nil
        defaults.removeObject(forKey: offeredVersionKey)
    }

    private func scheduleNextDay() {
        dayTimer?.invalidate()
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? Date().addingTimeInterval(86_400)
        let timer = Timer(fire: tomorrow.addingTimeInterval(15), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.checkIfDue()
                self?.scheduleNextDay()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dayTimer = timer
    }

    private func fetchRelease() async throws -> AppRelease {
        var request = URLRequest(url: AppUpdate.metadataURL)
        request.timeoutInterval = 20
        request.setValue("Parcel", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let host = http.url?.host,
              AppUpdate.allowsMetadataHost(host) else {
            throw MacUpdateError.unreachable
        }
        do {
            return try AppUpdate.macRelease(from: data)
        } catch AppUpdateError.noRelease {
            throw MacUpdateError.noMacDownload
        } catch {
            throw MacUpdateError.unreachable
        }
    }

    private func download(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue("Parcel", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let host = http.url?.host,
              AppUpdate.allowsDownloadHost(host) else {
            throw MacUpdateError.couldNotInstall
        }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("Parcel-update-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: file, to: kept)
        let size = (try? FileManager.default.attributesOfItem(atPath: kept.path)[.size] as? Int) ?? 0
        guard size > 100_000, size < 100_000_000 else { throw MacUpdateError.couldNotInstall }
        return kept
    }

    private func requireApplicationsCopy() throws -> URL {
        let app = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        if app.path.contains("/AppTranslocation/") {
            throw MacUpdateError.needsApplicationsFolder
        }
        let parent = app.deletingLastPathComponent()
        let allowed = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ].map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        guard allowed.contains(parent), FileManager.default.isWritableFile(atPath: parent.path) else {
            throw MacUpdateError.needsApplicationsFolder
        }
        return app
    }

    private func install(zip: URL, expectedVersion: String) async throws {
        let destination = try requireApplicationsCopy()
        let unpacked = try await Task.detached {
            try MacUpdater.unpack(zip: zip, expectedVersion: expectedVersion)
        }.value
        let staged = destination.deletingLastPathComponent().appendingPathComponent("Parcel.app.update")
        let previous = destination.deletingLastPathComponent().appendingPathComponent("Parcel.app.previous")
        let files = FileManager.default
        if files.fileExists(atPath: staged.path) {
            try files.removeItem(at: staged)
        }
        try files.copyItem(at: unpacked, to: staged)
        try prepareForLaunch(staged, expectedVersion: expectedVersion)
        if files.fileExists(atPath: previous.path) {
            try? files.removeItem(at: previous)
        }
        do {
            try files.moveItem(at: destination, to: previous)
        } catch {
            try? files.removeItem(at: staged)
            throw MacUpdateError.couldNotInstall
        }
        do {
            try files.moveItem(at: staged, to: destination)
        } catch {
            try? files.moveItem(at: previous, to: destination)
            try? files.removeItem(at: staged)
            throw MacUpdateError.couldNotInstall
        }
        do {
            try await relaunch(destination)
        } catch {
            restorePrevious(previous, over: destination)
            throw MacUpdateError.couldNotInstall
        }
    }

    /// Open a second copy, then quit this one. Launch Services will not replace the running app by itself.
    private func relaunch(_ app: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        let running = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        guard running.processIdentifier > 0, !running.isTerminated else {
            throw MacUpdateError.couldNotInstall
        }
    }

    private func quitReplacedApp() {
        prepareToQuit()
        UpdateWindowCloser.closeSheets()
        DispatchQueue.main.async {
            NSApp.terminate(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                exit(0)
            }
        }
    }

    private func restorePrevious(_ previous: URL, over destination: URL) {
        let aside = destination.deletingLastPathComponent().appendingPathComponent("Parcel.app.failed")
        let files = FileManager.default
        try? files.removeItem(at: aside)
        do {
            try files.moveItem(at: destination, to: aside)
            do {
                try files.moveItem(at: previous, to: destination)
                try? files.removeItem(at: aside)
            } catch {
                try? files.moveItem(at: aside, to: destination)
            }
        } catch {
            return
        }
    }

    /// Quarantine on the new copy makes macOS refuse to open it. Provenance is left in place; it is on every local build.
    private func prepareForLaunch(_ app: URL, expectedVersion: String) throws {
        try stripDownloadMarks(app)
        guard signatureIsValid(app) || resign(app), signatureIsValid(app) else {
            throw MacUpdateError.couldNotInstall
        }
        try ensureNoDownloadMarks(app)
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              plist["CFBundleIdentifier"] as? String == "com.gabeisaac.Parcel",
              let found = plist["CFBundleShortVersionString"] as? String,
              AppUpdate.sameVersion(found, expectedVersion),
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Parcel").path) else {
            throw MacUpdateError.couldNotInstall
        }
    }

    private func stripDownloadMarks(_ app: URL) throws {
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-cr", app.path]
        try xattr.run()
        xattr.waitUntilExit()
        guard xattr.terminationStatus == 0 else { throw MacUpdateError.couldNotInstall }
        try ensureNoDownloadMarks(app)
    }

    private func ensureNoDownloadMarks(_ app: URL) throws {
        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        list.arguments = ["-lr", app.path]
        let pipe = Pipe()
        list.standardOutput = pipe
        list.standardError = FileHandle.nullDevice
        try list.run()
        list.waitUntilExit()
        let listed = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if listed.contains("com.apple.quarantine") {
            throw MacUpdateError.couldNotInstall
        }
    }

    private func signatureIsValid(_ app: URL) -> Bool {
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--verify", "--strict", app.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        guard (try? codesign.run()) != nil else { return false }
        codesign.waitUntilExit()
        return codesign.terminationStatus == 0
    }

    private func resign(_ app: URL) -> Bool {
        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", app.path]
        codesign.standardOutput = FileHandle.nullDevice
        codesign.standardError = FileHandle.nullDevice
        guard (try? codesign.run()) != nil else { return false }
        codesign.waitUntilExit()
        return codesign.terminationStatus == 0
    }

    private func removeReplacedCopy() {
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        for root in roots {
            let previous = root.appendingPathComponent("Parcel.app.previous")
            guard let plist = NSDictionary(contentsOf: previous.appendingPathComponent("Contents/Info.plist")),
                  plist["CFBundleIdentifier"] as? String == "com.gabeisaac.Parcel" else {
                continue
            }
            try? FileManager.default.removeItem(at: previous)
        }
    }

    nonisolated private static func unpack(zip: URL, expectedVersion: String) throws -> URL {
        let unpacked = FileManager.default.temporaryDirectory.appendingPathComponent("Parcel-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zip.path, unpacked.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw MacUpdateError.couldNotInstall }

        let app = unpacked.appendingPathComponent("Parcel.app")
        let executable = app.appendingPathComponent("Contents/MacOS/Parcel")
        let values = try app.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink != true,
              FileManager.default.fileExists(atPath: executable.path) else {
            throw MacUpdateError.couldNotInstall
        }
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              plist["CFBundleIdentifier"] as? String == "com.gabeisaac.Parcel",
              let found = plist["CFBundleShortVersionString"] as? String,
              AppUpdate.sameVersion(found, expectedVersion) else {
            throw MacUpdateError.couldNotInstall
        }
        return app
    }
}

private final class UpdateRedirectGate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url,
              url.scheme == "https",
              let host = url.host,
              AppUpdate.allowsMetadataHost(host) || AppUpdate.allowsDownloadHost(host) else {
            return nil
        }
        return request
    }
}
