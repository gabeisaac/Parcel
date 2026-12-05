import ParcelCore
import ParcelKit
import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PhoneRootView: View {
    @EnvironmentObject private var model: ParcelController
    @State private var draggingComputerID: UUID?
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            Group {
                if model.computers.isEmpty {
                    empty
                } else {
                    List(model.computers) { computer in
                        HStack(spacing: 8) {
                            NavigationLink(value: computer.id) {
                                HStack(spacing: 12) {
                                    IconTile(icon: computer.icon, size: 18)
                                        .frame(width: 34, height: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(computer.name)
                                        Text(computer.host)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if model.computers.count > 1 {
                                ReorderGrip(id: computer.id, draggingID: $draggingComputerID)
                            }
                        }
                        .computerDrop(id: computer.id, draggingID: $draggingComputerID) { dragging, target in
                            model.reorderComputer(dragging, before: target)
                        }
                        .contextMenu {
                            Button("Move Up") { model.moveComputer(computer.id, by: -1) }
                                .disabled(model.computers.first?.id == computer.id)
                            Button("Move Down") { model.moveComputer(computer.id, by: 1) }
                                .disabled(model.computers.last?.id == computer.id)
                        }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let computer = model.computers.first(where: { $0.id == id }) {
                    PhoneComputerView(computer: computer)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        showAbout = true
                    } label: {
                        HStack(spacing: 8) {
                            ParcelMark()
                                .frame(width: 22, height: 20)
                            Text("Parcel")
                                .font(.system(size: 16, weight: .semibold))
                                .italic()
                        }
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Parcel")
                    .accessibilityHint("About and how to use Parcel")
                    Spacer()
                    Button {
                        model.showAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    Button {
                        model.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(Brand.gradient.ignoresSafeArea(edges: .top))
            }
        }
        .sheet(isPresented: $model.showAdd) {
            PhoneComputerSheet(computer: nil) { computer, password in
                guard model.add(computer) else { return false }
                if !password.isEmpty { model.pair(computer, password: password) }
                return true
            }
        }
        .sheet(isPresented: $model.showSettings) {
            PhoneSettingsSheet()
        }
        .sheet(isPresented: $showAbout) {
            AboutGuide()
        }
        .confirmationDialog("Send to which computer?", isPresented: sharePresented, titleVisibility: .visible) {
            if let files = model.sharedFiles {
                ForEach(model.computers) { computer in
                    Button(computer.name) {
                        model.stageSend(to: computer, files: files)
                        model.sharedFiles = nil
                    }
                }
            }
            Button("Cancel", role: .cancel) { model.sharedFiles = nil }
        }
    }

    private var sharePresented: Binding<Bool> {
        Binding(get: { model.sharedFiles != nil }, set: { if !$0 { model.sharedFiles = nil } })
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
            Button("Add Computer") { model.showAdd = true }
            Text("The password is used once to install a login key and is not saved.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PhoneComputerView: View {
    @EnvironmentObject private var model: ParcelController
    var computer: Computer
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var editing = false
    @State private var pendingRemove = false
    @State private var revokeOnRemove = false
    @State private var replacing: RemoteFile?
    @State private var pendingDelete: RemoteFile?
    @State private var pendingUnzip: RemoteFile?
    @State private var makingFolder = false
    @State private var folderName = ""
    @State private var installingUnzip = false
    @State private var unzipPassword = ""
    @State private var pendingRename: RemoteFile?
    @State private var renameName = ""
    @State private var renameReplacement: RemoteFile?
    @State private var query = ""

    private var folderScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let banner = model.banner {
                HStack(spacing: 10) {
                    Text(banner).foregroundStyle(.secondary)
                    if model.canInstallUnzip {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Button("Install unzip") {
                                unzipPassword = ""
                                installingUnzip = true
                            }
                            .disabled(model.busy)
                            HelpMark(text: "Installs unzip on this computer so an archive can be opened there. The password is used once and is not saved.")
                        }
                    }
                }
                .font(.callout)
            }
            if let activity = model.activity {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activity).font(.callout)
                        Text("Keep Parcel open until the send finishes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Stop") { model.stop() }
                }
            }
            if let problem = model.hostKeyProblem {
                HStack(alignment: .firstTextBaseline) {
                    Button(problem.message) { model.trustHostKey() }
                    HelpMark(text: "Trust saves this computer's identity. Use it only if you expected the change, for example after reinstalling it.")
                }
            }
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Photo", systemImage: "photo")
                }
                .disabled(model.busy)
                Button("File") { choosing = true }
                    .disabled(model.busy)
                Button {
                    folderName = ""
                    makingFolder = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("New Folder")
                .disabled(model.busy)
                Spacer()
                Button("Refresh") { model.refresh() }
                    .disabled(model.busy)
            }
            folderPath
            if model.listState == .ready, !model.files.isEmpty {
                FileSearchField(text: $query)
            }
            fileList
        }
    }

    private var sending: some View {
        folderScreen
        .padding(16)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            deviceBar
        }
        .background(PopGesture())
        .onAppear {
            if model.selectedID != computer.id {
                model.clearPlace()
                model.selectedID = computer.id
            }
            if !model.busy { model.refresh() }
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
            NavigationStack {
                Form {
                    SecureField("Password", text: $unzipPassword)
                    Text("The password is used once and is not saved. Leave it blank if this computer does not ask for one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .navigationTitle("Install unzip")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { installingUnzip = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Install") {
                            model.installUnzip(password: unzipPassword)
                            unzipPassword = ""
                            installingUnzip = false
                        }
                    }
                }
            }
        }
        .onChange(of: photo) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let name = "Photo \(FolderRules.noteName(at: Date()).dropFirst(5))"
                    let safe = name.hasSuffix(".txt") ? String(name.dropLast(4)) + ".jpg" : name + ".jpg"
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
                    try? data.write(to: url)
                    await MainActor.run {
                        model.stageSend(to: computer, files: [OutgoingFile(name: url.lastPathComponent, url: url)])
                    }
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let files = urls.compactMap { url -> OutgoingFile? in
                guard !url.hasDirectoryPath, let name = FolderRules.fileName(url.lastPathComponent) else { return nil }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return nil }
                return OutgoingFile(name: name, url: copy)
            }
            model.stageSend(to: computer, files: files)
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
            Text(conflicts.isEmpty
                 ? (model.place.isEmpty ? "They go in the Parcel folder." : "They go in this folder.")
                 : "Some files are already in the folder.")
        }
    }

    var body: some View {
        sending
        .confirmationDialog("Delete \(pendingDelete?.name ?? "this file")?", isPresented: deletePresented, titleVisibility: .visible) {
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
        .confirmationDialog("Unzip \(pendingUnzip?.name ?? "this file")?", isPresented: unzipPresented, titleVisibility: .visible) {
            Button("Unzip") {
                if let pendingUnzip { model.unzip(pendingUnzip) }
                pendingUnzip = nil
            }
            Button("Cancel", role: .cancel) { pendingUnzip = nil }
        } message: {
            Text("Extracts it into this folder. Files with the same name will be replaced.")
        }
        .sheet(item: previewItem) { item in
            PhonePreview(url: item.url) {
                model.previewURL = nil
            }
        }
        .confirmationDialog("Download \(replacing?.name ?? "this file")?", isPresented: replacePresented, titleVisibility: .visible) {
            Button("Replace") {
                if let replacing { save(replacing, replace: true) }
                replacing = nil
            }
            Button("Cancel", role: .cancel) { replacing = nil }
        } message: {
            Text("A file with that name is already in Files.")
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
        .sheet(isPresented: $editing) {
            PhoneComputerSheet(computer: computer) { updated, password in
                guard model.update(updated) else { return false }
                if !password.isEmpty { model.pair(updated, password: password) }
                return true
            }
        }
        .sheet(isPresented: $pendingRemove) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Remove \(computer.name)?").font(.title2.weight(.semibold))
                Text("Removes it from Parcel. The folder on the computer stays.")
                    .foregroundStyle(.secondary)
                Toggle(isOn: $revokeOnRemove) {
                    HelpLabel("Also remove the login key", help: "Removes the key Parcel installed on that computer. The folder and the files stay. The key on this iPhone stays too.")
                }
                Button("Remove", role: .destructive) {
                    model.remove(computer, revokeLoginKey: revokeOnRemove)
                    pendingRemove = false
                }
                Button("Cancel") { pendingRemove = false }
            }
            .padding(24)
        }
    }

    private var deviceBar: some View {
        ZStack {
            Text(computer.name)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 52)
            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
                Menu {
                    Button("Settings") { editing = true }
                    Button("Remove", role: .destructive) {
                        revokeOnRemove = false
                        pendingRemove = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Brand.gradient.ignoresSafeArea(edges: .top))
    }

    @ViewBuilder
    private var fileList: some View {
        switch model.listState {
        case .idle, .loading:
            Text("Opening the Parcel folder…").foregroundStyle(.secondary)
            Spacer()
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
            Spacer()
        case .ready where model.files.isEmpty:
            Text(model.place.isEmpty ? "Nothing in the Parcel folder yet." : "Nothing in this folder yet.")
                .foregroundStyle(.secondary)
            Spacer()
        case .ready where shownFiles.isEmpty:
            Text("No matches.")
                .foregroundStyle(.secondary)
            Spacer()
                .contentShape(Rectangle())
                .onTapGesture { dismissKeyboard() }
        case .ready:
            List(shownFiles) { file in
                fileLabel(file)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var shownFiles: [RemoteFile] {
        FolderRules.matching(model.files, query: query)
    }

    private var sendPresented: Binding<Bool> {
        Binding(
            get: { model.pendingSend?.computerID == computer.id },
            set: { if !$0 { model.pendingSend = nil } }
        )
    }

    private var deletePresented: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var previewItem: Binding<PreviewLink?> {
        Binding(
            get: { model.previewURL.map(PreviewLink.init(url:)) },
            set: { if $0 == nil { model.previewURL = nil } }
        )
    }

    private var replacePresented: Binding<Bool> {
        Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } })
    }

    private var conflicts: [String] {
        guard let pending = model.pendingSend else { return [] }
        return model.conflicts(for: pending)
    }

    private var sendTitle: String {
        guard let pending = model.pendingSend else { return "Send?" }
        if pending.files.count == 1 { return "Send \(pending.files[0].name)?" }
        return "Send \(pending.files.count) files?"
    }

    private var folderPath: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !model.place.isEmpty {
                    Button { model.showPlace(model.place.count - 1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(model.busy)
                }
                pathButton(computer.folder, depth: 0)
                ForEach(Array(model.place.enumerated()), id: \.offset) { index, name in
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    pathButton(name, depth: index + 1)
                }
            }
            .font(.callout)
        }
    }

    private func pathButton(_ title: String, depth: Int) -> some View {
        Button(title) { model.showPlace(depth) }
            .disabled(model.busy || depth == model.place.count)
    }

    private func fileLabel(_ file: RemoteFile) -> some View {
        HStack {
            if file.isDirectory {
                Button { model.openFolder(file) } label: {
                    HStack {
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
    }

    private func fileTitle(_ file: RemoteFile) -> some View {
        HStack {
            FileTypeIcon(name: file.name, isDirectory: file.isDirectory)
            VStack(alignment: .leading) {
                Text(file.name)
                Text(file.isDirectory ? "Folder" : ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var unzipPresented: Binding<Bool> {
        Binding(get: { pendingUnzip != nil }, set: { if !$0 { pendingUnzip = nil } })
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
        .accessibilityLabel(title)
        .disabled(model.busy)
    }

    private func download(_ file: RemoteFile) {
        let destination = ParcelController.documentsDirectory().appendingPathComponent(file.name)
        if FileManager.default.fileExists(atPath: destination.path) {
            replacing = file
        } else {
            save(file, replace: false)
        }
    }

    private func save(_ file: RemoteFile, replace: Bool) {
        let destination = ParcelController.documentsDirectory().appendingPathComponent(file.name)
        if !replace && FileManager.default.fileExists(atPath: destination.path) { return }
        model.download(file, to: destination)
    }
}

private struct PhoneSettingsSheet: View {
    @EnvironmentObject private var model: ParcelController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker(selection: appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                } label: {
                    HelpLabel("Appearance", help: "System matches the appearance chosen in Settings.")
                }
                Text("The computer list stays on this iPhone. The password is used once to install a login key and is not saved.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Settings")
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
    }

    private var appearance: Binding<AppAppearance> {
        Binding(get: { model.settings.appearance }, set: { model.setAppearance($0) })
    }
}

private struct PhoneComputerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: ParcelController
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

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                HStack(alignment: .firstTextBaseline) {
                    TextField("Host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HelpMark(text: "The computer Parcel connects to. A name or an address both work.")
                }
                HStack(alignment: .firstTextBaseline) {
                    TextField("User", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HelpMark(text: "The account on that computer. It needs permission to create the Parcel folder.")
                }
                HStack(alignment: .firstTextBaseline) {
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
                    HelpMark(text: "Use 22 unless SSH listens on another port.")
                }
                HStack(alignment: .firstTextBaseline) {
                    TextField("Folder in the home directory", text: $folder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HelpMark(text: "Created in that computer's home directory. Changing the name leaves the old folder where it is.")
                }
                Button {
                    showIcons = true
                } label: {
                    HStack(spacing: 12) {
                        ParcelGlyph(icon: icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Icon")
                            Text(ComputerIcon.title(for: icon))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    SecureField("Password", text: $password)
                    HelpMark(text: "Used once to install a login key, then forgotten. Later sends use the key.")
                }
                HStack(alignment: .firstTextBaseline) {
                    Button("Paste from Mac") { pasteFromMac() }
                    HelpMark(text: "Fills this form from a computer copied on the Mac. It does not bring a password or a key.")
                }
                Text("The password is used once to install a login key and is not saved. Paste does not bring a password or a key.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let message {
                    Text(message).foregroundStyle(.red)
                }
            }
            .navigationTitle(computer == nil ? "Add Computer" : "Settings")
            .toolbar {
                Button("Cancel") { dismiss() }
                Button(computer == nil ? "Pair" : "Save") { save() }
            }
            .onAppear {
                if let card = model.pendingPair, computer == nil {
                    apply(card)
                    model.pendingPair = nil
                } else if let computer {
                    name = computer.name
                    host = computer.host
                    user = computer.user
                    port = String(computer.port)
                    folder = computer.folder
                    icon = computer.icon
                }
            }
            .sheet(isPresented: $showIcons) {
                NavigationStack {
                    ParcelIconPicker(selected: icon) { picked in
                        icon = picked.rawValue
                        showIcons = false
                    }
                    .navigationTitle("Icon")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Close") { showIcons = false }
                    }
                }
            }
        }
    }

    private func pasteFromMac() {
        guard let card = PairCard(line: UIPasteboard.general.string ?? "") else {
            message = "That text is not a Parcel computer."
            return
        }
        apply(card)
        message = nil
    }

    private func apply(_ card: PairCard) {
        name = card.name
        host = card.host
        user = card.user
        port = String(card.port)
        folder = card.folder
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

private struct PreviewLink: Identifiable {
    var id: URL { url }
    var url: URL
}

private struct PhonePreview: View {
    let url: URL
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(url.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 72)
                HStack {
                    Button("Done", action: close)
                        .font(.body.weight(.semibold))
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .background(Brand.gradient.ignoresSafeArea(edges: .top))
            .zIndex(1)
            PreviewController(url: url, onClose: close)
                .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}

private struct PreviewController: UIViewControllerRepresentable {
    let url: URL
    var onClose: () -> Void

    func makeUIViewController(context: Context) -> ParcelPreviewController {
        let controller = ParcelPreviewController()
        controller.dataSource = context.coordinator
        controller.onClose = onClose
        return controller
    }

    func updateUIViewController(_ controller: ParcelPreviewController, context: Context) {
        let changed = context.coordinator.url != url
        context.coordinator.url = url
        controller.onClose = onClose
        if changed { controller.reloadData() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

/// Quick Look hides its close button for audio, video, and some other previews, so Done stays above them.
private final class ParcelPreviewController: QLPreviewController {
    var onClose: (() -> Void)?
    private static let doneTag = 1701

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        if let presented = presentedViewController { pinDone(on: presented) }
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        super.present(viewControllerToPresent, animated: flag) {
            self.pinDone(on: viewControllerToPresent)
            completion?()
        }
    }

    private func pinDone(on controller: UIViewController) {
        let button: UIButton
        if let existing = controller.view.viewWithTag(Self.doneTag) as? UIButton {
            button = existing
        } else {
            var configuration = UIButton.Configuration.plain()
            configuration.title = "Done"
            configuration.baseForegroundColor = .white
            configuration.background.backgroundColor = UIColor(white: 0, alpha: 0.45)
            configuration.background.cornerRadius = 14
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            button = UIButton(configuration: configuration)
            button.tag = Self.doneTag
            button.translatesAutoresizingMaskIntoConstraints = false
            button.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
            controller.view.addSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                button.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor, constant: 8)
            ])
        }
        controller.view.bringSubviewToFront(button)
    }
}

private struct PopGesture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
            gesture.isEnabled = true
            gesture.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
