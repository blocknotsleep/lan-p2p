import Foundation
import UniformTypeIdentifiers

final class SharedFile {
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
    @Published private(set) var hint = "未发现在线电脑"
    @Published var selectedDevice: Device?
    @Published var showOptions = false
    @Published var customSingleBase = ""
    @Published var groupFolder = ""
    @Published var batchPrefix = ""
    var onFinish: (() -> Void)?

    static func today() -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let p = cal.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    static func splitExtension(_ filename: String) -> (base: String, ext: String) {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else {
            return (filename, "")
        }
        return (String(filename[..<dot]), String(filename[dot...]))
    }

    static func validComponent(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 240,
              !name.hasPrefix("."), !name.hasSuffix("."),
              !name.contains(".."),
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { return false }
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|\0")
        return name.unicodeScalars.allSatisfy { !forbidden.contains($0) && !CharacterSet.controlCharacters.contains($0) }
    }

    var singleExtension: String {
        total == 1 ? Self.splitExtension(fileName).ext : ""
    }

    var trimmedGroupFolder: String? {
        let t = groupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var namingError: String? {
        let folder = groupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !folder.isEmpty && !Self.validComponent(folder) {
            return "名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾"
        }
        if total == 1 {
            let base = customSingleBase.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty && !Self.validComponent(base + singleExtension) {
                return "名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾"
            }
        } else if total > 1 {
            let prefix = batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty && !Self.validComponent(prefix) {
                return "名称不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾"
            }
        }
        return nil
    }

    var isNamingValid: Bool {
        namingError == nil
    }

    func selectDevice(_ device: Device) {
        guard !closed, !sending, !delivered, !handedOff,
              let verified = online.first(where: { $0.id == device.id && !$0.expired }) else { return }
        selectedDevice = verified
        problem = nil
    }

    func backToDevices() {
        selectedDevice = nil
        problem = nil
    }

    func confirmSend() {
        guard let target = selectedDevice, isNamingValid else { return }
        send(target, direct: offerDirect)
    }

    private func effectiveName(for original: String, index: Int) -> String {
        let parts = Self.splitExtension(original)
        if total == 1 {
            let base = customSingleBase.trimmingCharacters(in: .whitespacesAndNewlines)
            return (base.isEmpty ? parts.base : base) + parts.ext
        }
        let prefix = batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prefix.isEmpty {
            return String(format: "%@_%02d%@", prefix, index + 1, parts.ext)
        }
        return original
    }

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

    var batchProgress: Double {
        if total > 1 {
            let currentFrac = (bytes != nil && (fileSize ?? 0) > 0)
                ? min(1, Double(bytes!) / Double(fileSize!)) : 0
            return min(1, (Double(completed) + currentFrac) / Double(total))
        }
        guard let bytes, let size = fileSize else { return 0 }
        return size == 0 ? 1 : min(1, Double(bytes) / Double(size))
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
                hint = "未发现在线电脑"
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
                    if self.total == 1 && self.customSingleBase.isEmpty {
                        self.customSingleBase = Self.splitExtension(payload.name).base
                    }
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
        let targetName = effectiveName(for: file.name, index: completed)
        let targetFolder = trimmedGroupFolder
        if total == 1 && file.size >= BackgroundUpload.threshold && !offerDirect && Native.sharedAvailable {
            preparingUpload = true
            handoff = Task { [self] in
                defer { handoff = nil; preparingUpload = false }
                do {
                    try await BackgroundUpload.shared.enqueue(id: id, peer: recipient, title: title(recipient),
                        file: file.url, name: targetName, size: file.size, folder: targetFolder) { self.preparingUpload = false }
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
                var body: [String: Any] = ["peerId": recipient.id, "address": recipient.address,
                    "name": targetName, "path": file.url.path, "job": id]
                if let targetFolder { body["folder"] = targetFolder }
                try await Native.call("send", body) { [weak self] count, _ in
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
                TransferHistory.record(name: targetName, peer: title(recipient), received: false)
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

