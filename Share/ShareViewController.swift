import ParcelCore
import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        Task { await receive() }
    }

    private func receive() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
            .flatMap { $0.attachments ?? [] } ?? []
        if let inbox = ShareInbox.groupDirectory() {
            for provider in providers {
                await copy(provider, to: inbox)
            }
        }
        guard let url = URL(string: "parcel://inbox") else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        open(url)
    }

    private func copy(_ provider: NSItemProvider, to inbox: URL) async {
        let type = provider.registeredTypeIdentifiers.first ?? UTType.data.identifier
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                defer { continuation.resume() }
                guard let url else { return }
                let safe = FolderRules.fileName(url.lastPathComponent) ?? "File"
                let dest = inbox.appendingPathComponent(UUID().uuidString + "__" + safe)
                try? FileManager.default.copyItem(at: url, to: dest)
            }
        }
    }

    private func open(_ url: URL) {
        if let context = extensionContext {
            context.open(url) { _ in
                context.completeRequest(returningItems: nil)
            }
            return
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}
