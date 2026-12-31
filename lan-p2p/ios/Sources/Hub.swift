import SwiftUI
import UIKit
import UserNotifications

struct Incoming: Identifiable {
    let peer: String
    let sender: String
    let offer: Offer
    var id: String { offer.id }
}

struct Transfer: Identifiable {
    let id = UUID().uuidString
    var filename: String
    let peer: String
    let sender: String
    let receiving: Bool
    var size: UInt64
    var done: UInt64 = 0
    var started: Date?
    var cancelled = false
    var preparing = false
    var finished = false
    var failure: String?

    var status: String {
        if let failure { return failure }
        if finished { return receiving ? "已保存" : "已送达" }
        if cancelled { return "正在取消" }
        if preparing { return "正在准备后台上传" }
        guard started != nil else { return receiving ? "正在连接" : "等待对方接受" }
        return receiving ? "正在接收" : "正在发送"
    }
    var fraction: Double {
        if finished && failure == nil { return 1 }
        return size == 0 ? 0 : min(1, Double(done) / Double(size))
    }
}

@MainActor
final class Hub: ObservableObject {
    static let shared = Hub()
    enum Page { case devices, transfers, files }
    @Published var page = Page.devices
    @Published var peers = [Device]()
    @Published var localID = ""
    @Published var history = [HistoryEntry]()
    @Published var systemUploads = [UploadRecord]()
    @Published var online = Set<String>()
    @Published var denied = Set<String>()
    @Published var pending = [Incoming]()
    @Published var tasks = [Transfer]()
    @Published var downloads = [URL]()
    @Published var highlighted: String?
    @Published var notifications = false
    @Published var error: String?
    @Published var pairing = false
    @Published var sheet: Sheet?

    private var active = false
    private var polling: Task<Void, Never>?
    private var consumed = [String: String]()
    private var inFlight = Set<String>()
    private var response = [String: (offer: String, action: String)]()
    private var revision = 0
    private var permissionInFlight = false
    private var preparing = [String: Task<Void, Never>]()

    var running: [Transfer] { tasks.filter { !$0.finished } }
    func name(_ peer: Device) -> String {
        if peers.contains(where: { $0.id != peer.id && $0.title == peer.title }) {
            return peer.title + " · " + String(peer.id.prefix(4))
        }
        return peer.title
    }

    func setActive(_ enabled: Bool) {
        guard enabled != active else { return }
        active = enabled
        polling?.cancel()
        if !enabled {
            return
        }
        polling = Task {
            await reload()
            UploadStore.pruneAbandoned()
            refreshHistory()
            await permission(prompt: !peers.isEmpty)
            while !Task.isCancelled {
                if !systemUploads.isEmpty { refreshHistory() }
                poll()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        refreshFiles()
    }

    func permission(prompt: Bool) async {
        guard !permissionInFlight else { return }
        permissionInFlight = true
        notifications = await InboxNotifications.permission(requestIfNeeded: prompt)
        permissionInFlight = false
    }

    private func reload() async {
        revision += 1
        let ticket = revision
        do {
            let devices = try await Native.call("peers").peers ?? []
            let local = try await Native.call("status").localId
            guard ticket == revision else { return }
            localID = local ?? ""
            peers = devices
            online.formIntersection(devices.map(\.id))
            for incoming in pending where !devices.contains(where: { $0.id == incoming.peer && !$0.expired }) {
                removePending(peer: incoming.peer)
            }
            poll()
        } catch { self.error = error.localizedDescription }
    }

    func pair(address: String, code: String) async {
        guard !pairing else { return }
        let digits = code.filter { !$0.isWhitespace && $0 != "-" }
        let ip = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.count == 8, digits.allSatisfy({ $0.isNumber && $0.isASCII }), !ip.isEmpty else {
            error = "请输入电脑地址和 8 位配对码"
            return
        }
        let host = ip.contains(":") ? ip : ip + ":47831"
        await connect("pair_code", ["address": host, "code": digits])
    }

    func pairInvite(_ raw: String) async {
        let invite = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard invite.hasPrefix("lanp2p://"), invite.utf8.count <= 512 else {
            error = "请使用电脑上的局域互传邀请"
            return
        }
        await connect("pair", ["invite": invite])
    }

    private func connect(_ operation: String, _ fields: [String: String]) async {
        guard !pairing else { return }
        pairing = true
        defer { pairing = false }
        do {
            var values = fields
            values["name"] = LocalDeviceName.current
            try await Native.call(operation, values)
            sheet = nil
            await reload()
            await permission(prompt: true)
        } catch { self.error = error.localizedDescription }
    }

    func save(_ peer: Device, alias: String, automatic: Bool, endpoint: String) async {
        do {
            let text = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            if text != peer.address {
                let host = text.contains(":") ? text : text + ":47831"
                let result = try await Native.call("ping", ["peerId":peer.id, "address":host])
                guard result.state == "online" else { throw TransferError("连接失败，请检查电脑地址") }
            }
            try await Native.call("preferences", ["peerId":peer.id, "nickname":alias,
                                                    "autoAccept":automatic])
            sheet = nil
            await reload()
        } catch { self.error = error.localizedDescription }
    }

    func forget(_ peer: Device) async {
        do {
            try await Native.call("revoke", ["peerId":peer.id])
            sheet = nil
            removePending(peer: peer.id)
            await reload()
        } catch { self.error = error.localizedDescription }
    }

    func poll() {
        guard active else { return }
        for peer in peers {
            if peer.expired {
                online.remove(peer.id)
                removePending(peer: peer.id)
                continue
            }
            guard inFlight.insert(peer.id).inserted else { continue }
            let ticket = revision
            Task {
                defer { inFlight.remove(peer.id) }
                let result = await PeerDiscovery.probe(peer)
                guard active, revision == ticket else { return }
                let reply = result?.reply
                let decision = response.removeValue(forKey: peer.id)
                guard let reply, reply.state == "online" else {
                    if reply?.state == "denied" || reply?.state == "expired" {
                        if !denied.contains(peer.id) { denied.insert(peer.id) }
                    }
                    if online.contains(peer.id) { online.remove(peer.id) }
                    removePending(peer: peer.id)
                    if decision != nil { error = "无法验证文件请求，请检查发送方是否在线" }
                    return
                }
                if !online.contains(peer.id) { online.insert(peer.id) }
                if denied.contains(peer.id) { denied.remove(peer.id) }
                if let newAddress = result?.device.address, newAddress != peer.address,
                   let idx = peers.firstIndex(where: { $0.id == peer.id }) {
                    peers[idx].address = newAddress
                }
                if reply.peerName != nil {
                    if let updated = try? await Native.call("peers").peers {
                        peers = updated
                    }
                }
                if let decision, decision.offer != reply.offer?.id {
                    error = "这份请求已过期或被替换"
                }
                guard let offer = reply.offer, consumed[peer.id] != offer.id else {
                    removePending(peer: peer.id)
                    return
                }
                let request = Incoming(peer:peer.id, sender:name(peer), offer:offer)
                if let decision, decision.offer == offer.id {
                    resolve(request, accept: decision.action == InboxNotifications.accept)
                } else if peer.autoAccept {
                    resolve(request, accept: true)
                } else if !pending.contains(where: { $0.id == offer.id }) {
                    removePending(peer: peer.id)
                    pending.append(request)
                    if notifications { InboxNotifications.request(request) }
                }
            }
        }
    }

    private func removePending(peer: String) {
        for request in pending where request.peer == peer {
            InboxNotifications.clear(request.id)
        }
        pending.removeAll { $0.peer == peer }
    }

    func respond(peer: String, offer: String, action: String) {
        sheet = nil
        page = .transfers
        InboxNotifications.clear(offer)
        if action == InboxNotifications.accept || action == InboxNotifications.decline {
            // A notification may have survived process termination. Only a freshly
            // authenticated poll for this same peer and offer can authorize it.
            response[peer] = (offer, action)
        }
        poll()
    }

    func resolve(_ request: Incoming, accept: Bool, subfolder: String? = nil) {
        guard let peer = peers.first(where: { $0.id == request.peer }),
              !peer.expired, consumed[peer.id] != request.id else { return }
        consumed[peer.id] = request.id
        removePending(peer: peer.id)
        let fields = ["address": peer.address, "peerId": peer.id, "offerId": request.id]
        if !accept {
            Task {
                do { try await Native.call("decline", fields) }
                catch { self.error = error.localizedDescription }
            }
            return
        }
        let job = Transfer(filename: request.offer.name, peer: peer.id, sender: name(peer),
                           receiving: true, size: request.offer.size)
        let effectiveFolder = (subfolder?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? subfolder?.trimmingCharacters(in: .whitespacesAndNewlines)
            : request.offer.folder
        transfer(job, fields: fields, file: nil, subfolder: effectiveFolder)
    }

    func send(_ item: Outgoing, allowSystemUpload: Bool = true) {
        guard let peer = peers.first(where: { $0.id == item.peer.id }),
              online.contains(peer.id), !peer.expired else {
            error = "设备不在线，请重新选择"
            return
        }
        let displayName = item.customName ?? item.file.lastPathComponent
        let job = Transfer(filename: displayName, peer: peer.id, sender: name(peer),
                           receiving: false, size: item.size)
        let useSystem = allowSystemUpload && Native.sharedAvailable && item.size >= BackgroundUpload.threshold
        transfer(job, fields: ["peerId": peer.id, "address": peer.address], file: item.file, media: item.media,
                 systemPeer: useSystem ? peer : nil)
        page = .transfers
    }

    func cancel(_ id: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == id && !$0.finished && !$0.cancelled }) else { return }
        tasks[idx].cancelled = true
        preparing[id]?.cancel()
        Task {
            do { try await Native.call("abort", ["job": id]) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func transfer(_ job: Transfer, fields: [String:String], file: URL?, media: PickedMedia? = nil,
                          systemPeer: Device? = nil, subfolder: String? = nil) {
        tasks.insert(job, at:0)
        let id = job.id
        tasks[0].preparing = systemPeer != nil
        let operation = Task { [self] in
            defer { preparing.removeValue(forKey: id) }
            let app = UIApplication.shared
            var background = UIBackgroundTaskIdentifier.invalid
            func finishBackground() {
                guard background != .invalid else { return }
                let token = background
                background = .invalid
                app.endBackgroundTask(token)
            }
            background = app.beginBackgroundTask(withName:"局域互传") { [weak self] in
                self?.cancel(id)
                finishBackground()
            }
            defer { finishBackground(); withExtendedLifetime(media) {} }
            let granted = file?.startAccessingSecurityScopedResource() ?? false
            defer { if granted { file?.stopAccessingSecurityScopedResource() } }
            var body = fields
            body["job"] = id
            var targetDir = Native.inbox
            if let file {
                body["name"] = job.filename
                body["path"] = file.path
            } else {
                do {
                    targetDir = try Native.inboxDirectory(subfolder: subfolder)
                    body["dir"] = targetDir.path
                } catch {
                    if let idx = tasks.firstIndex(where: { $0.id == id }) {
                        tasks[idx].finished = true
                        tasks[idx].failure = error.localizedDescription
                    }
                    return
                }
            }
            do {
                if let systemPeer, let file {
                    try await BackgroundUpload.shared.enqueue(id: id, peer: systemPeer, title: job.sender,
                        file: file, name: job.filename, size: job.size) {
                        if let index = self.tasks.firstIndex(where: { $0.id == id }) {
                            self.tasks[index].preparing = false
                        }
                    }
                    tasks.removeAll { $0.id == id }
                    refreshHistory()
                    return
                }
                let reply = try await Native.call(job.receiving ? "receive" : "send", body) { done,total in
                    DispatchQueue.main.async { self.progress(id, done, total) }
                }
                guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
                tasks[idx].finished = true
                tasks[idx].done = reply.size ?? job.size
                tasks[idx].size = reply.size ?? job.size
                if job.receiving, let filename = reply.name {
                    tasks[idx].filename = filename
                    let savedURL = targetDir.appendingPathComponent(filename)
                    VaultIndex.shared.record(url: savedURL, sender: job.sender)
                    refreshFiles()
                    if notifications { InboxNotifications.completed(filename, from:job.sender) }
                }
                TransferHistory.record(name: tasks[idx].filename, peer: job.sender, received: job.receiving)
                refreshHistory()
            } catch {
                if let idx = tasks.firstIndex(where: { $0.id == id }) {
                    tasks[idx].finished = true
                    tasks[idx].failure = tasks[idx].cancelled ? "已取消" : error.localizedDescription
                }
            }
            if tasks.count > 60, let last = tasks.lastIndex(where: { $0.finished }) { tasks.remove(at:last) }
        }
        if systemPeer != nil { preparing[id] = operation }
    }

    private func progress(_ id: String, _ done: UInt64, _ total: UInt64) {
        guard let idx = tasks.firstIndex(where: { $0.id == id && !$0.finished }) else { return }
        if tasks[idx].started == nil { tasks[idx].started = Date() }
        tasks[idx].done = done
        tasks[idx].size = total
    }

    func refreshFiles() {
        Task { downloads = await Native.downloads() }
    }

    func refreshHistory() {
        history = TransferHistory.recent()
        systemUploads = UploadStore.all()
    }

    func reveal(_ name: String) {
        sheet = nil
        page = .files
        highlighted = name
        refreshFiles()
    }
}
