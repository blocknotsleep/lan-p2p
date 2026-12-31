import AppKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: NSViewController {
    private var started = false
    private let statusLabel = NSTextField(labelWithString: "正在发送到局域互传…")

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 88))
        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.alignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -16)
        ])
        self.view = container
        self.preferredContentSize = NSSize(width: 260, height: 88)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !started else { return }
        started = true
        forwardSelectedFiles()
    }

    private func forwardSelectedFiles() {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }

        guard !providers.isEmpty else {
            cancel("未选择可发送的本地文件")
            return
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let resolved: URL?
                if let url = item as? URL {
                    resolved = url
                } else if let nsurl = item as? NSURL {
                    resolved = nsurl as URL
                } else if let data = item as? Data,
                          let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          let url = URL(string: text) {
                    resolved = url
                } else {
                    resolved = nil
                }
                if let resolved, resolved.isFileURL {
                    lock.lock()
                    urls.append(resolved)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            guard !urls.isEmpty else {
                self.cancel("未读取到本地文件路径")
                return
            }
            var components = URLComponents()
            components.scheme = "lanp2p-local"
            components.host = "share"
            components.queryItems = urls.map { URLQueryItem(name: "p", value: $0.path) }
            guard let handoffURL = components.url else {
                self.cancel("无法构造分享请求")
                return
            }
            let opened = NSWorkspace.shared.open(handoffURL)
            if opened {
                self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            } else {
                self.cancel("无法唤醒局域互传主应用")
            }
        }
    }

    private func cancel(_ message: String) {
        statusLabel.stringValue = message
        let err = NSError(
            domain: "dev.lanp2p.mac.share",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
        extensionContext?.cancelRequest(withError: err)
    }
}
