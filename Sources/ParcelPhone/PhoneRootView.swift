import ParcelCore
import ParcelKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct PhoneRootView: View {
    @EnvironmentObject private var model: ParcelController

    var body: some View {
        NavigationStack {
            Group {
                if model.computers.isEmpty {
                    empty
                } else {
                    List(model.computers) { computer in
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
                    ParcelMark()
                        .frame(width: 22, height: 20)
                    Text("Parcel")
                        .font(.system(size: 16, weight: .semibold))
                        .italic()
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
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var editing = false
    @State private var pendingRemove = false
    @State private var revokeOnRemove = false
    @State private var replacing: RemoteFile?
    @State private var pendingDelete: RemoteFile?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let banner = model.banner {
                Text(banner).font(.callout).foregroundStyle(.secondary)
            }
            if let activity = model.activity {
                HStack {
                    Text(activity).font(.callout)
                    Spacer()
                    Button("Stop") { model.stop() }
                }
            }
            if let problem = model.hostKeyProblem {
                Button(problem.message) { model.trustHostKey() }
            }
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Photo", systemImage: "photo")
                }
                .disabled(model.busy)
                Button("File") { choosing = true }
                    .disabled(model.busy)
                Spacer()
                Button("Refresh") { model.refresh() }
                    .disabled(model.busy)
            }
            fileList
            Text("Keep Parcel open until the send finishes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .navigationTitle(computer.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Settings") { editing = true }
                    Button("Remove", role: .destructive) {
                        revokeOnRemove = false
                        pendingRemove = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear {
            model.selectedID = computer.id
            if !model.busy { model.refresh() }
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
            Text(conflicts.isEmpty ? "They go in the Parcel folder." : "Some files are already in the folder.")
        }
        .confirmationDialog("Delete \(pendingDelete?.name ?? "this file")?", isPresented: deletePresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let pendingDelete { model.delete(pendingDelete) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Removes it from the Parcel folder. This cannot be undone.")
        }
        .sheet(item: previewItem) { item in
            PhonePreview(url: item.url)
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
                Toggle("Also remove the login key", isOn: $revokeOnRemove)
                Button("Remove", role: .destructive) {
                    model.remove(computer, revokeLoginKey: revokeOnRemove)
                    pendingRemove = false
                }
                Button("Cancel") { pendingRemove = false }
            }
            .padding(24)
        }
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
            Text("Nothing in the Parcel folder yet.").foregroundStyle(.secondary)
            Spacer()
        case .ready:
            List(model.files) { file in
                HStack {
                    Image(systemName: file.isDirectory ? "folder" : "doc")
                    VStack(alignment: .leading) {
                        Text(file.name)
                        Text(file.isDirectory ? "Folder" : ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if file.isDirectory {
                        Text("Can't open yet").font(.caption).foregroundStyle(.secondary)
                    } else {
                        fileButton("View", systemImage: "eye") { model.view(file) }
                        fileButton("Download", systemImage: "square.and.arrow.down") { download(file) }
                        fileButton("Delete", systemImage: "trash", role: .destructive) { pendingDelete = file }
                    }
                }
                .disabled(file.isDirectory || model.busy)
            }
            .listStyle(.plain)
        }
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
        guard !file.isDirectory else { return }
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
                Picker("Appearance", selection: appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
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
                TextField("Host", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("User", text: $user)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
                TextField("Folder in the home directory", text: $folder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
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
                SecureField("Password", text: $password)
                Text("The password is used once to install a login key and is not saved.")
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
                if let computer {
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

private struct PhonePreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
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
