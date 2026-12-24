import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum PanelLayout {
    static let top: CGFloat = 20
    static let bottom: CGFloat = 16
    static let sectionSpacing: CGFloat = 16
    static let fileIcon: CGFloat = 52
    static let deviceRow: CGFloat = 132

    // Keep the initial and searching states close to the measured device strip.
    static let initialHeight = top + fileIcon + 2 * sectionSpacing + deviceRow + bottom + 1
}

final class ShareViewController: UIViewController {
    private let model = ShareSession()
    private var closed = false
    private var panelHeight = PanelLayout.initialHeight
    private weak var sheet: UISheetPresentationController?
    private var panelHeightConstraint: NSLayoutConstraint?
    private static let compactID = UISheetPresentationController.Detent.Identifier("LanP2P.share")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        preferredContentSize = CGSize(width: 400, height: panelHeight)
        model.onFinish = { [weak self] in self?.finish() }
        let host = UIHostingController(rootView: SharePanel(model: model, finish: { [weak self] in
            self?.finish()
        }, heightChanged: { [weak self] height in
            DispatchQueue.main.async { self?.resize(to: height) }
        }))
        host.view.backgroundColor = .systemBackground
        host.view.layer.cornerCurve = .continuous
        host.view.layer.cornerRadius = 24
        host.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        host.view.clipsToBounds = true
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        let backdrop = UIControl()
        backdrop.addTarget(self, action: #selector(dismissIfIdle), for: .touchUpInside)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, belowSubview: host.view)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: host.view.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        let height = host.view.heightAnchor.constraint(equalToConstant: panelHeight)
        height.priority = .defaultHigh
        panelHeightConstraint = height
        NSLayoutConstraint.activate([
            host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            host.view.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            height
        ])
        // The home-indicator inset is part of the surface, not a second card.
        let bottom = UIView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        bottom.backgroundColor = .systemBackground
        view.insertSubview(bottom, belowSubview: host.view)
        NSLayoutConstraint.activate([
            bottom.topAnchor.constraint(equalTo: host.view.bottomAnchor),
            bottom.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottom.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        model.start(items.flatMap { $0.attachments ?? [] })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureSheet()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureSheet()
        // In iOS 27 the remote sheet can be much taller than its preferred
        // size. Keep the extension's same-size backing surfaces transparent.
        // Never touch the window, source app, or the host's dimming layer.
        guard let window = view.window, view.bounds.height > panelHeight + view.safeAreaInsets.bottom + 1 else { return }
        var parentView = view.superview
        while let surface = parentView, surface !== window {
            if surface.bounds.size == view.bounds.size {
                surface.backgroundColor = .clear
                surface.isOpaque = false
            }
            parentView = surface.superview
        }
    }

    @objc private func dismissIfIdle() {
        if !model.sending { finish() }
    }

    private func configureSheet() {
        var current: UIViewController? = self
        while let controller = current {
            if let active = controller.activePresentationController as? UISheetPresentationController {
                if active === sheet { return }
                sheet = active
                active.detents = [.custom(identifier: Self.compactID) { [weak self] context in
                    min(self?.panelHeight ?? PanelLayout.initialHeight, context.maximumDetentValue)
                }]
                active.selectedDetentIdentifier = Self.compactID
                active.prefersGrabberVisible = false
                active.prefersScrollingExpandsWhenScrolledToEdge = false
                return
            }
            current = controller.parent
        }
    }

    private func resize(to height: CGFloat) {
        let value = ceil(height)
        guard value > 0, value != panelHeight else { return }
        panelHeight = value
        panelHeightConstraint?.constant = value
        preferredContentSize = CGSize(width: 400, height: value)
        sheet?.invalidateDetents()
    }

    private func finish() {
        guard !closed else { return }
        if model.sending {
            model.stop()
            return
        }
        closed = true
        let sent = model.delivered || model.handedOff
        model.cleanUp()
        if sent {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || parent?.isBeingDismissed == true { model.cleanUp() }
    }
}

/// The provider may remove its temporary URL immediately upon returning from its callback.
/// Copy inside the callback and retain this object for the full lifetime of the Rust call.
private final class SharedFile {
    let url: URL
    let name: String
    let size: UInt64
    private let directory: URL

    init(source: URL, suggested: String?, type: UTType, requireScope: Bool) throws {
        guard source.isFileURL else { throw TransferError("请选择本地文件") }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        // A raw URL supplied by another app must not become a private file read.
        guard (scoped || !requireScope), !Native.isPrivateState(source) else {
            throw TransferError("请从「文件」中重新选择可读取的文件")
        }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw TransferError("暂不支持发送文件夹")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("lp-share-" + UUID().uuidString, isDirectory: true)
        let destination = dir.appendingPathComponent("payload")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        do {
            try fm.copyItem(at: source, to: destination)
            let meta = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard meta.isRegularFile == true, meta.isSymbolicLink != true, let bytes = meta.fileSize else {
                throw TransferError("无法读取文件大小")
            }
            size = UInt64(bytes)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
        var fileName = (suggested as NSString?)?.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if fileName.isEmpty || fileName == "." || fileName == ".." { fileName = source.lastPathComponent }
        if (fileName as NSString).pathExtension.isEmpty {
            let ext = source.pathExtension.isEmpty ? type.preferredFilenameExtension : source.pathExtension
            if let ext, !ext.isEmpty { fileName += "." + ext }
        }
        name = fileName
        directory = dir
        url = destination
    }

    private var discarded = false
    func discard() {
        guard !discarded else { return }
        discarded = true
        try? FileManager.default.removeItem(at: directory)
    }

    deinit { discard() }
}

@MainActor
final class ShareSession: ObservableObject {
    @Published private(set) var online = [Device]()
    @Published private(set) var searching = false
    @Published private(set) var problem: String?
    @Published private(set) var recipient: Device?
    @Published private(set) var sending = false
    @Published private(set) var cancelling = false
    @Published private(set) var delivered = false
    @Published private(set) var handedOff = false
    @Published private(set) var preparingUpload = false
    @Published private(set) var offerDirect = false
    @Published private(set) var bytes: UInt64?
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var fileName = ""
    @Published private(set) var fileSize: UInt64?
    @Published private(set) var hint = "正在查找在线设备…"
    var onFinish: (() -> Void)?

    private var providers = [NSItemProvider]()
    private var current: SharedFile?
    private var providerLoad: Progress?
    private var loading = false
    private var loadID = 0
    private var discovery: Task<Void, Never>?
    private var job: String?
    private var handoff: Task<Void, Never>?
    private var started: Date?
    private var closed = false

    var speed: String? {
        guard let started, let bytes else { return nil }
        let seconds = Date().timeIntervalSince(started)
        guard seconds > 0.3 else { return nil }
        return sizeText(UInt64(Double(bytes) / seconds)) + "/s"
    }

    func start(_ providers: [NSItemProvider]) {
        guard !closed, total == 0 else { return }
        guard Bundle.main.bundleURL.pathExtension != "appex" || Native.sharedAvailable else {
            problem = "分享扩展未取得配对权限，请检查签名。"
            return
        }
        guard !providers.isEmpty else {
            problem = "请从「照片」或「文件」选择本地文件。"
            return
        }
        self.providers = providers
        total = providers.count
        refresh()
        // Only prefetch the first item. Additional videos are staged after the
        // preceding receipt, not all at once in the extension's limited storage.
        prepareCurrent()
    }

    func title(_ device: Device) -> String {
        online.contains { $0.id != device.id && $0.title == device.title }
            ? device.title + " · " + String(device.id.prefix(4)) : device.title
    }

    func refresh() {
        guard !closed, !sending, !delivered, !providers.isEmpty else { return }
        discovery?.cancel()
        searching = true
        discovery = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.probeComputers()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func probeComputers() async {
        defer { if !Task.isCancelled { searching = false } }
        do {
            let peers = try await Native.call("peers").peers ?? []
            guard !Task.isCancelled else { return }
            let active = peers.filter { !$0.expired }
            let ids = Set(active.map(\.id))
            online.removeAll { !ids.contains($0.id) }
            if active.isEmpty {
                hint = peers.isEmpty ? "请先在「局域互传」中配对电脑。" : "设备授权已到期，请重新配对。"
                return
            }
            await withTaskGroup(of: (String, Device?).self) { group in
                for peer in active {
                    group.addTask {
                        let result = await PeerDiscovery.probe(peer)
                        guard let result, result.reply.state == "online",
                              result.device.id == peer.id, !result.device.expired else { return (peer.id, nil) }
                        return (peer.id, result.device)
                    }
                }
                for await (id, device) in group {
                    guard !Task.isCancelled else { group.cancelAll(); return }
                    // Keep existing positions while later probes complete.
                    if let device {
                        if let index = online.firstIndex(where: { $0.id == id }) {
                            online[index] = device
                        } else {
                            online.append(device)
                        }
                    } else {
                        online.removeAll { $0.id == id }
                    }
                }
            }
            if !Task.isCancelled && online.isEmpty {
                hint = "暂无在线设备，请确认电脑已打开「局域互传」并连接同一局域网。"
            }
        } catch {
            guard !Task.isCancelled else { return }
            online = []
            hint = error.localizedDescription
        }
    }

    func send(_ device: Device, direct: Bool = false) {
        guard !closed, !sending, !delivered, !handedOff, completed < total,
              let verified = online.first(where: { $0.id == device.id && !$0.expired }) else { return }
        discovery?.cancel()
        searching = false
        recipient = verified
        offerDirect = direct
        sending = true
        cancelling = false
        problem = nil
        sendCurrent()
    }

    private func prepareCurrent() {
        guard !loading, !closed, completed < total else { return }
        let source = providers[completed]
        let types = source.registeredTypeIdentifiers.compactMap { UTType($0) }
        let preferred = types.first { $0.conforms(to: .movie) || $0.conforms(to: .image) }
            ?? types.first { $0.conforms(to: .data) && !$0.conforms(to: .url) && $0 != .data }
        let rawURL = preferred == nil && source.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        let type = preferred ?? .data
        let suggested = source.suggestedName
        fileName = (suggested as NSString?)?.lastPathComponent ?? ""
        fileSize = nil
        loading = true
        loadID += 1
        let ticket = loadID
        let loaded: @Sendable (URL?, Error?) -> Void = { [weak self] url, error in
            let result = Result<SharedFile, Error> {
                guard let url else { throw error ?? TransferError("无法读取文件，请重新选择") }
                return try SharedFile(source: url, suggested: suggested, type: type, requireScope: rawURL)
            }
            Task { @MainActor in
                guard let self, self.loadID == ticket, !self.closed else { return }
                self.providerLoad = nil
                self.loading = false
                switch result {
                case .success(let payload):
                    self.current = payload
                    self.fileName = payload.name
                    self.fileSize = payload.size
                    if self.sending { self.sendCurrent() }
                case .failure(let error):
                    self.failed(error.localizedDescription)
                }
            }
        }
        if rawURL {
            source.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                loaded(item as? URL, error)
            }
        } else {
            providerLoad = source.loadFileRepresentation(forTypeIdentifier: type.identifier, completionHandler: loaded)
        }
    }

    private func sendCurrent() {
        guard !closed, sending, job == nil, let recipient else { return }
        guard !recipient.expired else { failed("设备授权已到期，请重新配对。"); return }
        guard let file = current else { prepareCurrent(); return }
        let id = UUID().uuidString
        job = id
        started = nil
        bytes = nil
        if total == 1 && file.size >= BackgroundUpload.threshold && !offerDirect && Native.sharedAvailable {
            preparingUpload = true
            handoff = Task { [self] in
                defer { handoff = nil; preparingUpload = false }
                do {
                    try await BackgroundUpload.shared.enqueue(id: id, peer: recipient, title: title(recipient),
                        file: file.url, name: file.name, size: file.size) { self.preparingUpload = false }
                    job = nil
                    file.discard()
                    current = nil
                    handedOff = true
                    sending = false
                    if !closed { onFinish?() }
                } catch {
                    guard !closed, job == id else { return }
                    job = nil
                    offerDirect = !cancelling
                    failed(cancelling ? "已取消发送" : error.localizedDescription)
                }
            }
            return
        }
        Task { [self] in
            defer { withExtendedLifetime(file) {} }
            do {
                try await Native.call("send", ["peerId": recipient.id, "address": recipient.address,
                    "name": file.name, "path": file.url.path, "job": id]) { [weak self] count, _ in
                    DispatchQueue.main.async {
                        guard let self, self.job == id, !self.closed else { return }
                        if self.started == nil { self.started = Date() }
                        self.bytes = count
                    }
                }
                guard job == id else { return }
                job = nil
                // completeRequest can terminate the extension immediately. Unlink
                // this staging file before loading the next one or finishing.
                file.discard()
                TransferHistory.record(name: file.name, peer: title(recipient), received: false)
                completed += 1
                current = nil
                bytes = nil
                guard !closed else { return }
                if completed == total {
                    delivered = true
                    sending = false
                    cancelling = false
                    onFinish?()
                } else if cancelling {
                    failed("已取消发送")
                } else {
                    prepareCurrent()
                }
            } catch {
                guard !closed, job == id else { return }
                job = nil
                failed(cancelling ? "已取消发送" : error.localizedDescription)
            }
        }
    }

    private func failed(_ message: String) {
        problem = message
        recipient = nil
        sending = false
        cancelling = false
        bytes = nil
        if discovery == nil || discovery?.isCancelled == true { refresh() }
    }

    func stop() {
        guard sending, !cancelling else { return }
        cancelling = true
        handoff?.cancel()
        if let job {
            Task { _ = try? await Native.call("abort", ["job": job]) }
        } else {
            cancelLoad()
            failed("已取消发送")
        }
    }

    private func cancelLoad() {
        loadID += 1
        providerLoad?.cancel()
        providerLoad = nil
        loading = false
    }

    func cleanUp() {
        guard !closed else { return }
        closed = true
        discovery?.cancel()
        cancelLoad()
        stop()
        current = nil
        providers = []
        onFinish = nil
    }
}

struct SharePanel: View {
    @ObservedObject var model: ShareSession
    let finish: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }
    private let green = Color(red: 0.025, green: 0.46, blue: 0.355)
    private let tile = Color(uiColor: .secondarySystemBackground)
    @ScaledMetric(relativeTo: .footnote) private var recipientWidth: CGFloat = 108

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents.fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) { contents }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(green)
        .interactiveDismissDisabled(model.sending)
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: PanelLayout.sectionSpacing) {
            fileHeader.padding(.leading, 20).padding(.trailing, 12)
            Divider().padding(.horizontal, 20)
            if model.handedOff || model.delivered {
                Label(model.handedOff ? "已交给系统上传" : "已送达", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(green).padding(.horizontal, 20)
            } else if model.sending, let target = model.recipient {
                transfer(target).padding(.horizontal, 20)
            } else {
                if let problem = model.problem {
                    Text(problem).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                }
                if model.total > 0 { computers }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, PanelLayout.top).padding(.bottom, PanelLayout.bottom)
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { heightChanged(geo.size.height) }
                    .onChange(of: geo.size.height, perform: heightChanged)
            }
        }
    }

    private var fileHeader: some View {
        let type = UTType(filenameExtension: (model.fileName as NSString).pathExtension)
        let icon = model.total > 1 ? "doc.on.doc" : type?.conforms(to: .movie) == true ? "film"
            : type?.conforms(to: .image) == true ? "photo" : "doc"
        return HStack(spacing: 14) {
            Image(systemName: icon).font(.title2.weight(.medium)).foregroundStyle(green)
                .frame(width: PanelLayout.fileIcon, height: PanelLayout.fileIcon)
                .background(green.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                if model.total > 1 {
                    Text("\(model.total) 个文件").font(.headline)
                    Text(model.completed > 0 ? "已送达 \(model.completed) 个" : "按选择顺序依次发送")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(model.fileName.isEmpty ? "局域互传" : model.fileName)
                        .lineLimit(1).truncationMode(.middle).font(.headline)
                    if let size = model.fileSize {
                        Text(sizeText(size)).font(.footnote).foregroundStyle(.secondary)
                    } else if model.problem == nil {
                        Text("正在准备文件…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if model.sending {
                Button("取消", action: model.stop).disabled(model.cancelling)
                    .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("share.cancel")
            } else {
                Button(action: finish) {
                    Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                        .frame(width: 30, height: 30).background(tile, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("关闭").accessibilityIdentifier("share.close")
            }
        }
    }

    private var actionTitle: String {
        if model.offerDirect { return "改用前台发送" }
        if model.completed > 0 { return "继续发送" }
        return model.problem == nil ? "发送" : "重试"
    }

    private func recipient(_ device: Device) -> some View {
        Button {
            model.send(device, direct: model.offerDirect)
        } label: {
            VStack(spacing: 8) {
                PeerArt(deviceID: device.id, online: true)
                    .frame(width: 64, height: 49)
                    .frame(width: 76, height: 76)
                    .background(tile, in: Circle())
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(Color.green).frame(width: 11, height: 11)
                            .padding(2).background(Color(uiColor: .systemBackground), in: Circle())
                            .padding(4)
                    }
                Text(model.title(device))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).truncationMode(.middle)
                    .padding(.horizontal, 2)
            }
            .frame(width: min(recipientWidth, 176), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(actionTitle + "给" + model.title(device))
        .accessibilityIdentifier("share.device." + device.id)
    }

    @ViewBuilder private var computers: some View {
        if model.online.isEmpty {
            HStack(spacing: 12) {
                if model.searching { ProgressView() }
                Text(model.searching ? "正在查找在线设备…" : model.hint)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !model.searching {
                    Button("刷新", action: model.refresh).font(.subheadline).fixedSize()
                }
            }.frame(maxWidth: .infinity, minHeight: PanelLayout.deviceRow).padding(.horizontal, 20)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("轻点设备" + actionTitle)
                    Spacer()
                    Text("\(model.online.count) 台在线").accessibilityIdentifier("share.onlineCount")
                }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(model.online) { device in
                            recipient(device)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                }.accessibilityIdentifier("share.devices")
            }
        }
    }

    private func transfer(_ target: Device) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PeerArt(deviceID: target.id, online: true).frame(width: 48, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("发送给 " + model.title(target)).lineLimit(1).font(.subheadline.weight(.semibold))
                    if model.total > 1 {
                        Text("\(model.completed + 1)/\(model.total)  " + model.fileName)
                            .font(.footnote).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                }
            }
            if model.cancelling {
                ProgressView("正在取消…")
            } else if let bytes = model.bytes, let size = model.fileSize {
                ProgressView(value: size == 0 ? 1 : min(1, Double(bytes) / Double(size)))
                HStack {
                    Text(sizeText(bytes) + " / " + sizeText(size))
                    Spacer()
                    if let speed = model.speed { Text(speed) }
                }.font(.footnote).monospacedDigit()
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.fileSize == nil || model.preparingUpload ? "正在准备文件…" : "等待电脑接受…").font(.subheadline)
                }
            }
            let background = model.total == 1 && (model.fileSize ?? 0) >= BackgroundUpload.threshold
                && !model.offerDirect && Native.sharedAvailable
            Text(background ? "电脑接受并交给系统上传后，面板会自动关闭。" : "请保持分享面板打开，送达后会自动关闭。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
