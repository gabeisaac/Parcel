import AppKit
import ParcelCore
import ParcelKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: ParcelController
    @EnvironmentObject private var updater: MacUpdater
    @State private var targeted = false
    @State private var choosingFiles = false
    @State private var editing: Computer?
    @State private var pendingRemove: Computer?
    @State private var revokeOnRemove = false
    @State private var pendingDelete: RemoteFile?
    @State private var pendingUnzip: RemoteFile?
    @State private var makingFolder = false
    @State private var folderName = ""
    @State private var installingUnzip = false
    @State private var unzipPassword = ""
    @State private var draggingComputerID: UUID?
    @State private var pendingRename: RemoteFile?
    @State private var renameName = ""
    @State private var renameReplacement: RemoteFile?
    @State private var query = ""
    @State private var showAbout = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { acceptDrop($0) }
        .onAppear {
            updater.prepareToQuit = {
                model.showSettings = false
                model.showAdd = false
                editing = nil
                choosingFiles = false
                pendingRemove = nil
                makingFolder = false
                installingUnzip = false
            }
        }
        .toolbarBackground(Brand.gradient, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbarColorScheme(.dark, for: .windowToolbar)
        .toolbar { ParcelWindowTitle { showAbout = true } }
        .sheet(isPresented: $showAbout) {
            AboutGuide()
        }
        .toolbar {
            if updater.availableVersion != nil {
                UpdateToolbarItem()
            }
        }
        .modifier(RemoveAutomaticTitle())
        .background(WindowTitleHider())
        .background(QuickLookPresenter(url: model.previewURL))
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let computer = model.sendTarget, case .success(let urls) = result else { return }
            model.stageSend(to: computer, files: copiedFiles(from: urls))
        }
        .sheet(isPresented: $model.showAdd) {
            ComputerSheet(computer: nil) { computer, password in
                guard model.add(computer) else { return false }
                if !password.isEmpty { model.pair(computer, password: password) }
                return true
            }
        }
        .sheet(item: $editing) { computer in
            ComputerSheet(computer: computer) { updated, password in
                guard model.update(updated) else { return false }
                if !password.isEmpty { model.pair(updated, password: password) }
                return true
            }
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsSheet()
        }
        .alert("Couldn't update", isPresented: installAlertPresented) {
            Button("OK") { updater.dismissInstallError() }
        } message: {
            Text(updater.installError ?? "")
        }
        .confirmationDialog(sendTitle, isPresented: sendPresented, titleVisibility: .visible) {
            if conflicts.isEmpty {
                Button("Send") { model.commitSend(nil) }
            } else {
                Button("Replace") { model.commitSend(.replace) }
                Button("Skip Those") { model.commitSend(.skip) }
            }
            Button("Cancel", role: .cancel) { model.pendingSend = nil }
        } message: {
            Text(sendMessage)
        }
        .confirmationDialog(deleteTitle, isPresented: deletePresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let pendingDelete { model.delete(pendingDelete) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.isDirectory == true
                 ? "Removes this folder and everything inside it. This cannot be undone."
                 : "Removes it from this folder. This cannot be undone.")
        }
        .confirmationDialog(unzipTitle, isPresented: unzipPresented, titleVisibility: .visible) {
            Button("Unzip") {
                if let pendingUnzip { model.unzip(pendingUnzip) }
                pendingUnzip = nil
            }
            Button("Cancel", role: .cancel) { pendingUnzip = nil }
        } message: {
            Text("Extracts it into this folder. Files with the same name will be replaced.")
        }
        .alert("Rename", isPresented: renamePresented) {
            TextField("Name", text: $renameName)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) { pendingRename = nil }
        } message: {
            Text("The new name is used in this folder.")
        }
        .alert("Replace \(renameReplacement?.name ?? "that file")?", isPresented: renameReplacePresented) {
            Button("Replace", role: .destructive) {
                if let pendingRename {
                    model.rename(pendingRename, to: renameName, replacing: renameReplacement)
                }
                pendingRename = nil
                renameReplacement = nil
            }
            Button("Cancel", role: .cancel) {
                renameReplacement = nil
                pendingRename = nil
            }
        } message: {
            Text("That name is already in this folder.")
        }
        .sheet(item: $pendingRemove) { computer in
            VStack(alignment: .leading, spacing: 14) {
                Text("Remove \(computer.name)?").font(.title2.weight(.semibold))
                Text("Removes it from Parcel. The folder on the computer stays.")
                    .foregroundStyle(.secondary)
                Toggle(isOn: $revokeOnRemove) {
                    HelpLabel("Also remove the login key", help: "Removes the key Parcel installed on that computer. The folder and the files stay. The key on this Mac stays too.")
                }
                HStack {
                    Spacer()
                    Button("Cancel") { pendingRemove = nil }
                    Button("Remove", role: .destructive) {
                        model.remove(computer, revokeLoginKey: revokeOnRemove)
                        pendingRemove = nil
                    }
                }
            }
            .padding(24)
            .frame(width: 420)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            allDevicesRow
                .padding(.horizontal, 8)
                .padding(.top, 8)
            Divider()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            List(selection: $model.selectedID) {
                ForEach(model.computers) { computer in
                    HStack(spacing: 8) {
                        IconTile(icon: computer.icon, size: 14)
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(computer.name)
                            Text(computer.host)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if model.computers.count > 1 {
                            ReorderGrip(id: computer.id, draggingID: $draggingComputerID)
                        }
                    }
                    .tag(computer.id)
                    .computerDrop(id: computer.id, draggingID: $draggingComputerID) { dragging, target in
                        model.reorderComputer(dragging, before: target)
                    }
                    .contextMenu {
                        Button("Settings") { editing = computer }
                        Button("Move Up") { model.moveComputer(computer.id, by: -1) }
                            .disabled(model.computers.first?.id == computer.id)
                        Button("Move Down") { model.moveComputer(computer.id, by: 1) }
                            .disabled(model.computers.last?.id == computer.id)
                        Button("Remove", role: .destructive) {
                            revokeOnRemove = false
                            pendingRemove = computer
                        }
                    }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    model.showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add Computer")
                Spacer()
                Button {
                    model.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("Settings")
            }
            .padding(10)
        }
    }

    private var allDevicesRow: some View {
        let selected = model.selectedID == nil
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Brand.gradient)
                .frame(width: 3, height: 28)
                .opacity(selected ? 1 : 0)
            Image(systemName: "square.grid.2x2")
                .frame(width: 26, height: 26)
            Text("All devices")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { model.selectedID = nil }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.06) : Color.clear)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("All devices")
    }

    @ViewBuilder
    private var detail: some View {
        if let computer = model.selectedComputer {
            computerScreen(computer)
        } else if model.computers.isEmpty {
            empty
        } else {
            deviceGrid
        }
    }

    private var deviceGrid: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 16)],
                spacing: 16
            ) {
                ForEach(model.computers) { computer in
                    Button {
                        model.selectedID = computer.id
                    } label: {
                        VStack(spacing: 12) {
                            IconTile(icon: computer.icon, size: 28)
                                .frame(width: 56, height: 56)
                            VStack(spacing: 2) {
                                Text(computer.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                Text(computer.host)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                        .padding(.horizontal, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color(nsColor: .separatorColor))
                        )
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottomTrailing) {
                        if model.computers.count > 1 {
                            ReorderGrip(id: computer.id, draggingID: $draggingComputerID)
                                .padding(.trailing, 6)
                                .padding(.bottom, 30)
                        }
                    }
                    .computerDrop(id: computer.id, draggingID: $draggingComputerID) { dragging, target in
                        model.reorderComputer(dragging, before: target)
                    }
                    .contextMenu {
                        Button("Open") { model.selectedID = computer.id }
                        Button("Move Up") { model.moveComputer(computer.id, by: -1) }
                            .disabled(model.computers.first?.id == computer.id)
                        Button("Move Down") { model.moveComputer(computer.id, by: 1) }
                            .disabled(model.computers.last?.id == computer.id)
                    }
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func computerScreen(_ computer: Computer) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconTile(icon: computer.icon, size: 20)
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(computer.name).font(.title2)
                    Text("\(computer.user)@\(computer.host)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.busy {
                    Button("Stop") { model.stop() }
                }
                Button("Refresh") { model.refresh() }
                    .disabled(model.busy)
                Button("Settings") { editing = computer }
            }
            if let problem = model.hostKeyProblem {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(problem.message)
                    HelpMark(text: "Trust saves this computer's identity. Use it only if you expected the change, for example after reinstalling it.")
                    Spacer()
                    Button("Trust Host Key") { model.trustHostKey() }
                }
                .font(.callout)
            }
            if let banner = model.banner {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(banner)
                        .foregroundStyle(.secondary)
                    if model.canInstallUnzip {
                        Button("Install unzip") {
                            unzipPassword = ""
                            installingUnzip = true
                        }
                        .disabled(model.busy)
                        HelpMark(text: "Installs unzip on this computer so an archive can be opened there. The password is used once and is not saved.")
                    }
                }
                .font(.callout)
            }
            if let activity = model.activity {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(activity)
                }
                .font(.callout)
            }
            dropWell
            folderPath(computer)
            HStack {
                Button("Choose Files") { choosingFiles = true }
                    .disabled(model.busy)
                Button("Paste Note") {
                    model.stageNote(NSPasteboard.general.string(forType: .string) ?? "", to: computer)
                }
                .disabled(model.busy)
                Button {
                    folderName = ""
                    makingFolder = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .help("New Folder")
                .accessibilityLabel("New Folder")
                .disabled(model.busy)
                Spacer()
            }
            if model.listState == .ready, !model.files.isEmpty {
                FileSearchField(text: $query)
            }
            fileList
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.selectedID) { previous, _ in
            query = ""
            if previous != model.selectedID { model.clearPlace() }
            if !model.busy { model.refresh() }
        }
        .onAppear {
            if model.listState == .idle, !model.busy { model.refresh() }
        }
        .alert("New folder", isPresented: $makingFolder) {
            TextField("Name", text: $folderName)
            Button("Create") {
                model.createFolder(named: folderName)
                folderName = ""
            }
            Button("Cancel", role: .cancel) { folderName = "" }
        } message: {
            Text("Creates it in this folder.")
        }
        .sheet(isPresented: $installingUnzip) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Install unzip?").font(.title2.weight(.semibold))
                Text("The password is used once and is not saved. Leave it blank if this computer does not ask for one.")
                    .foregroundStyle(.secondary)
                SecureField("Password", text: $unzipPassword)
                HStack {
                    Spacer()
                    Button("Cancel") { installingUnzip = false }
                    Button("Install") {
                        model.installUnzip(password: unzipPassword)
                        unzipPassword = ""
                        installingUnzip = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 420)
        }
    }

    private var dropWell: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Brand.gradient, style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [7, 5]))
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Brand.gradient.opacity(targeted ? 0.12 : 0.05))
            )
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc")
                        .font(.title2)
                        .foregroundStyle(Brand.gradient)
                    Text("Drop files here")
                        .font(.headline)
                }
            }
            .frame(height: 140)
            .onDrop(of: [.fileURL], isTargeted: $targeted) { acceptDrop($0) }
    }

    private var shownFiles: [RemoteFile] {
        FolderRules.matching(model.files, query: query)
    }

    private var fileList: some View {
        Group {
            switch model.listState {
            case .idle, .loading:
                Text(model.listState == .loading ? "Opening the Parcel folder…" : "The Parcel folder loads when you open this computer.")
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text(message).foregroundStyle(.secondary)
            case .ready where model.files.isEmpty:
                Text(model.place.isEmpty ? "Nothing in the Parcel folder yet." : "Nothing in this folder yet.")
                    .foregroundStyle(.secondary)
            case .ready where shownFiles.isEmpty:
                Text("No matches.")
                    .foregroundStyle(.secondary)
            case .ready:
                List(shownFiles) { file in
                    fileLabel(file)
                }
                .listStyle(.inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            ParcelMark()
                .frame(width: 64, height: 64)
                .foregroundStyle(Brand.gradient)
            Text("Parcel")
                .font(.title2.weight(.semibold))
                .italic()
            Text("Send a file to a computer, then open that folder from here.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Add Computer") { model.showAdd = true }
            Text("The password is used once to install a login key and is not saved.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var deletePresented: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var deleteTitle: String {
        "Delete \(pendingDelete?.name ?? "this file")?"
    }

    private var sendPresented: Binding<Bool> {
        Binding(get: { model.pendingSend != nil }, set: { if !$0 { model.pendingSend = nil } })
    }

    private var conflicts: [String] {
        guard let pending = model.pendingSend else { return [] }
        return model.conflicts(for: pending)
    }

    private var sendTitle: String {
        guard let pending = model.pendingSend,
              let computer = model.computers.first(where: { $0.id == pending.computerID }) else {
            return "Send these files?"
        }
        if pending.files.count == 1 {
            return "Send \(pending.files[0].name) to \(computer.name)?"
        }
        return "Send \(pending.files.count) files to \(computer.name)?"
    }

    private var sendMessage: String {
        if conflicts.isEmpty {
            return model.place.isEmpty ? "They go in the Parcel folder." : "They go in this folder."
        }
        if conflicts.count == 1 {
            return "\(conflicts[0]) is already in the folder."
        }
        return "\(conflicts.count) files are already in the folder."
    }

    private func folderPath(_ computer: Computer) -> some View {
        HStack(spacing: 6) {
            if !model.place.isEmpty {
                Button { model.showPlace(model.place.count - 1) } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("Back")
                .disabled(model.busy)
            }
            pathButton(computer.folder, depth: 0)
            ForEach(Array(model.place.enumerated()), id: \.offset) { index, name in
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                pathButton(name, depth: index + 1)
            }
            Spacer()
        }
        .font(.callout)
    }

    private func pathButton(_ title: String, depth: Int) -> some View {
        Button(title) { model.showPlace(depth) }
            .buttonStyle(.borderless)
            .disabled(model.busy || depth == model.place.count)
    }

    private func fileLabel(_ file: RemoteFile) -> some View {
        HStack(spacing: 12) {
            if file.isDirectory {
                Button { model.openFolder(file) } label: {
                    HStack(spacing: 12) {
                        fileTitle(file)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(model.busy)
                fileButton("Download", systemImage: "square.and.arrow.down") { download(file) }
                fileButton("Delete", systemImage: "trash", role: .destructive) { pendingDelete = file }
            } else {
                fileTitle(file)
                Spacer()
                if FolderRules.archiveKind(file.name) != nil {
                    fileButton("Unzip", systemImage: "archivebox") { pendingUnzip = file }
                }
                fileButton("View", systemImage: "eye") { model.view(file) }
                fileButton("Download", systemImage: "square.and.arrow.down") { download(file) }
                fileButton("Delete", systemImage: "trash", role: .destructive) { pendingDelete = file }
            }
        }
        .contextMenu {
            Button("Rename") {
                renameName = file.name
                pendingRename = file
            }
            .disabled(model.busy)
        }
        .onDrag { dragItem(for: file) }
    }

    private func fileTitle(_ file: RemoteFile) -> some View {
        HStack(spacing: 12) {
            FileTypeIcon(name: file.name, isDirectory: file.isDirectory)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                Text(file.isDirectory ? "Folder" : file.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var installAlertPresented: Binding<Bool> {
        Binding(
            get: { updater.installError != nil && !model.showSettings },
            set: { if !$0 { updater.dismissInstallError() } }
        )
    }

    private var renamePresented: Binding<Bool> {
        Binding(get: { pendingRename != nil && renameReplacement == nil }, set: { if !$0 { pendingRename = nil } })
    }

    private var renameReplacePresented: Binding<Bool> {
        Binding(get: { renameReplacement != nil }, set: { if !$0 { renameReplacement = nil } })
    }

    private func commitRename() {
        guard let file = pendingRename else { return }
        guard let newName = FolderRules.fileName(renameName) else {
            pendingRename = nil
            model.rename(file, to: renameName, replacing: nil)
            return
        }
        if newName == file.name {
            pendingRename = nil
            return
        }
        if let existing = model.files.first(where: { $0.name == newName }) {
            renameReplacement = existing
            return
        }
        model.rename(file, to: newName, replacing: nil)
        pendingRename = nil
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let computer = model.sendTarget, !model.busy else { return false }
        Task {
            let files = await droppedFiles(from: providers)
            await MainActor.run {
                model.stageSend(to: computer, files: files)
            }
        }
        return true
    }

    private func dragItem(for file: RemoteFile) -> NSItemProvider {
        let provider = NSItemProvider()
        guard !model.busy else { return provider }
        provider.suggestedName = file.name
        let type: UTType = file.isDirectory
            ? .folder
            : (UTType(filenameExtension: (file.name as NSString).pathExtension) ?? .data)
        let file = file
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            let task = Task { @MainActor () throws -> URL in
                try await model.exportForDrag(file)
            }
            Task { @MainActor in
                model.attachDrag(task)
            }
            Task {
                do {
                    let url = try await task.value
                    completion(url, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return Progress(totalUnitCount: 1)
        }
        return provider
    }

    private var unzipPresented: Binding<Bool> {
        Binding(get: { pendingUnzip != nil }, set: { if !$0 { pendingUnzip = nil } })
    }

    private var unzipTitle: String {
        "Unzip \(pendingUnzip?.name ?? "this file")?"
    }

    private func fileButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
        .disabled(model.busy)
    }

    private func download(_ file: RemoteFile) {
        let panel = NSSavePanel()
        panel.title = "Download \(file.name)"
        panel.nameFieldStringValue = file.name
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.download(file, to: url)
    }

    private func copiedFiles(from urls: [URL]) -> [OutgoingFile] {
        urls.compactMap { url in
            guard !url.hasDirectoryPath, let name = FolderRules.fileName(url.lastPathComponent) else { return nil }
            return copyIn(url, name: name)
        }
    }

    private func copyIn(_ url: URL, name: String) -> OutgoingFile? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            return OutgoingFile(name: name, url: copy)
        } catch {
            return nil
        }
    }

    private func droppedFiles(from providers: [NSItemProvider]) async -> [OutgoingFile] {
        var files: [OutgoingFile] = []
        for provider in providers {
            if let file = await load(provider) { files.append(file) }
        }
        return files
    }

    private func load(_ provider: NSItemProvider) async -> OutgoingFile? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let found = item as? URL {
                    url = found
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                guard let url, !url.hasDirectoryPath, let name = FolderRules.fileName(url.lastPathComponent) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: copyIn(url, name: name))
            }
        }
    }
}

private struct ParcelHeading: View {
    var onAbout: () -> Void

    var body: some View {
        Button(action: onAbout) {
            HStack(spacing: 7) {
                ParcelMark()
                    .frame(width: 18, height: 18)
                Text("Parcel")
                    .font(.system(size: 16, weight: .semibold))
                    .italic()
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help("About Parcel")
        .accessibilityLabel("Parcel")
        .accessibilityHint("About and how to use Parcel")
    }
}

private struct ParcelWindowTitle: ToolbarContent {
    var onAbout: () -> Void

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) {
                ParcelHeading(onAbout: onAbout)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) {
                ParcelHeading(onAbout: onAbout)
            }
        }
    }
}

private struct WindowTitleHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { TitleWindowView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        guard let window = nsView.window else { return }
        window.titleVisibility = .hidden
        window.title = "Parcel"
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
    }
}

private final class TitleWindowView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.titleVisibility = .hidden
        window?.title = "Parcel"
        window?.titlebarAppearsTransparent = true
        window?.titlebarSeparatorStyle = .none
    }
}

private struct UpdateToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .primaryAction) {
                UpdateToolbarButton()
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) {
                UpdateToolbarButton()
            }
        }
    }
}

private struct UpdateToolbarButton: View {
    @EnvironmentObject private var updater: MacUpdater

    var body: some View {
        Button {
            updater.installOfferedUpdate()
        } label: {
            Text(updater.buttonTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.purple)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(updater.isBusy)
        .help(updater.status.isEmpty ? "Install Parcel \(updater.availableVersion ?? "") and restart." : updater.status)
        .accessibilityLabel(updater.buttonTitle)
    }
}

private struct SettingsSheet: View {
    @EnvironmentObject private var model: ParcelController
    @EnvironmentObject private var updater: MacUpdater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings").font(.title2.weight(.semibold))
            Picker(selection: appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            } label: {
                HelpLabel("Appearance", help: "System matches the appearance chosen in System Settings.")
            }
            .pickerStyle(.segmented)
            Toggle(isOn: menuBar) {
                HelpLabel("Show menu bar icon", help: "The menu bar can send the clipboard as a note and open this window. Closing the window leaves Parcel running. Quit is what quits.")
            }
            Text("The menu bar can send the clipboard and open this window. Closing the window leaves Parcel running.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button("Check for Updates") { updater.checkFromSettings() }
                    .disabled(updater.isBusy)
                HelpMark(text: "Parcel also checks when it opens, and once a day if it stays open. A newer release puts Update on the title bar. This button checks now.")
            }
            Text("Parcel checks when it opens, and once a day if it stays open.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let version = updater.availableVersion {
                Button(updater.buttonTitle) { updater.installOfferedUpdate() }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.purple)
                    .disabled(updater.isBusy)
                Text(updater.isBusy ? updater.status : "Installs Parcel \(version) and restarts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if !updater.status.isEmpty {
                Text(updater.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("The computer list stays on this Mac. The password is used once to install a login key and is not saved.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .alert("Couldn't update", isPresented: settingsInstallAlert) {
            Button("OK") { updater.dismissInstallError() }
        } message: {
            Text(updater.installError ?? "")
        }
    }

    private var settingsInstallAlert: Binding<Bool> {
        Binding(
            get: { updater.installError != nil },
            set: { if !$0 { updater.dismissInstallError() } }
        )
    }

    private var appearance: Binding<AppAppearance> {
        Binding(get: { model.settings.appearance }, set: { model.setAppearance($0) })
    }

    private var menuBar: Binding<Bool> {
        Binding(get: { model.settings.showMenuBar }, set: { model.setShowMenuBar($0) })
    }
}

private struct ComputerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var computer: Computer?
    var onSave: (Computer, String) -> Bool

    @State private var name = ""
    @State private var host = ""
    @State private var user = ""
    @State private var port = "22"
    @State private var folder = FolderRules.defaultFolder
    @State private var icon = ComputerIcon.pc.rawValue
    @State private var showIcons = false
    @State private var password = ""
    @State private var message: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(computer == nil ? "Add Computer" : "Computer Settings")
                .font(.title2.weight(.semibold))
            TextField("Name", text: $name)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Host", text: $host)
                HelpMark(text: "The computer Parcel connects to. A name or an address both work.")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("User", text: $user)
                HelpMark(text: "The account on that computer. It needs permission to create the Parcel folder.")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Port", text: $port)
                HelpMark(text: "Use 22 unless SSH listens on another port.")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Folder in the home directory", text: $folder)
                HelpMark(text: "Created in that computer's home directory. Changing the name leaves the old folder where it is.")
            }
            HStack(spacing: 10) {
                ParcelGlyph(icon: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Icon")
                    Text(ComputerIcon.title(for: icon))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Choose Icon") { showIcons = true }
            }
            .popover(isPresented: $showIcons, arrowEdge: .bottom) {
                ParcelIconPicker(selected: icon) { picked in
                    icon = picked.rawValue
                    showIcons = false
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                SecureField("Password", text: $password)
                HelpMark(text: "Used once to install a login key, then forgotten. Later sends use the key.")
            }
            Text("The password is used once to install a login key and is not saved.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button(copied ? "Copied" : "Copy for iPhone") { copyForPhone() }
                HelpMark(text: "Copies the computer so you can paste it into Parcel on the iPhone. The password and the key stay on this Mac.")
            }
            Text("Paste it into Parcel on the iPhone. The password and the key stay on this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let message {
                Text(message).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(computer == nil ? "Pair" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            if let computer {
                name = computer.name
                host = computer.host
                user = computer.user
                port = String(computer.port)
                folder = computer.folder
                icon = computer.icon
            }
        }
    }

    private func copyForPhone() {
        guard let portNumber = Int(port),
              let card = PairCard(name: name, host: host, user: user, port: portNumber, folder: folder) else {
            copied = false
            message = "Enter the computer before copying it."
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(card.line, forType: .string)
        copied = true
        message = nil
    }

    private func save() {
        guard let portNumber = Int(port) else {
            message = InputError.port.description
            return
        }
        let draft = Computer(
            id: computer?.id ?? UUID(),
            name: name,
            host: host,
            user: user,
            port: portNumber,
            icon: icon,
            folder: folder
        )
        if let problem = Validation.computerMessage(draft) {
            message = problem
            return
        }
        if onSave(draft, password) { dismiss() }
    }
}

private struct QuickLookPresenter: NSViewRepresentable {
    var url: URL?

    func makeNSView(context: Context) -> NSView {
        let view = PreviewAnchor()
        view.url = url
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let anchor = nsView as? PreviewAnchor else { return }
        let changed = anchor.url != url
        anchor.url = url
        guard changed, url != nil else { return }
        DispatchQueue.main.async {
            anchor.window?.makeFirstResponder(anchor)
            guard let panel = QLPreviewPanel.shared() else { return }
            panel.updateController()
            panel.makeKeyAndOrderFront(nil)
        }
    }
}

private final class PreviewAnchor: NSView, QLPreviewPanelDataSource {
    var url: URL?

    override var acceptsFirstResponder: Bool { true }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { url != nil }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem {
        (url ?? URL(fileURLWithPath: "/")) as NSURL
    }
}

private extension RemoteFile {
    var detail: String {
        let sizeText: String
        if size < 1024 {
            sizeText = "\(size) B"
        } else if size < 1024 * 1024 {
            sizeText = String(format: "%.1f KB", Double(size) / 1024)
        } else {
            sizeText = String(format: "%.1f MB", Double(size) / 1024 / 1024)
        }
        guard let modified else { return sizeText }
        let date = modified.formatted(date: .abbreviated, time: .shortened)
        return "\(sizeText) · \(date)"
    }
}
