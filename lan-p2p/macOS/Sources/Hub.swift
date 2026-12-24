import SwiftUI
import AppKit
import Darwin
import Network

struct Interface: Identifiable, Hashable {
    let name: String
    let ip: String
    var id: String { ip }
    static let port: UInt16 = 47831
    var address: String { "\(ip):\(Self.port)" }

    static func available() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var all = [Interface]()
        for node in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let row = node.pointee
            let name = String(cString: row.ifa_name)
            guard let addr = row.ifa_addr, addr.pointee.sa_family == AF_INET,
                  row.ifa_flags & UInt32(IFF_UP) != 0,
                  name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host,
                           socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !all.contains(where: { $0.ip == ip }) {
                    all.append(Interface(name: name, ip: ip))
                }
            }
        }
        return all.sorted { ($0.name.hasPrefix("en") ? "0" : "1") + $0.name <
                            ($1.name.hasPrefix("en") ? "0" : "1") + $1.name }
    }
}

struct Device: Identifiable, Decodable {
    let id: String
    let name: String
    let nickname: String
    let autoAccept: Bool
    let expires: Double
    let pending: String?
    let pendingSize: UInt64?

    var displayName: String { nickname.isEmpty ? name : nickname }
    var shortID: String { String(id.prefix(12)) }
    var expired: Bool { expires <= Date().timeIntervalSince1970 }
    var tintIndex: Int { (Int(id.prefix(2), radix: 16) ?? 0) % 6 }
}

struct Job: Identifiable {
    let id: Int
    let peer: String
    let sending: Bool
    let name: String
    let done: UInt64
    let total: UInt64
    let started: TimeInterval
    let firstByte: UInt64
    var fraction: Double { total == 0 ? 1 : min(1, Double(done) / Double(total)) }
    var speed: String {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        guard elapsed >= 0.25, done > firstByte else { return "计算速度中" }
        let rate = min(Double(Int64.max / 2), Double(done - firstByte) / elapsed)
        return fileSize(UInt64(rate)) + "/s"
    }
}

struct Outbound {
    let peer: String
    let file: URL
    let size: UInt64
}

struct Incoming: Identifiable {
    let id: Int
    let peer: String
    let name: String
    let size: UInt64
    // Engine job numbers restart at 1. A stale system action must never match a new request.
    let receiptID = UUID().uuidString
    let deadline = Date().addingTimeInterval(60)
}

@MainActor protocol ReceiptNotifications: AnyObject {
    func request(_ item: Incoming, from name: String)
    func withdraw(_ item: Incoming)
    func received(name: String, path: String, from sender: String)
}

enum InboxLocation {
    static func day(_ date: Date, zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // Only reveal saved files within the app's own date folders. Never execute a file.
    static func file(in root: URL, day: String, name: String) -> URL? {
        guard day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil,
              !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              !name.contains("\0") else { return nil }
        let dir = root.appendingPathComponent(day, isDirectory:true)
        let file = dir.appendingPathComponent(name)
        guard file.resolvingSymlinksInPath().standardizedFileURL.path ==
                root.resolvingSymlinksInPath().appendingPathComponent(day).appendingPathComponent(name).path,
              (try? dir.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true,
              (try? file.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true else { return nil }
        return file
    }
}

enum Panel {
    case send(String)
    case details(String)
    case confirm(Outbound)

    var peer: String {
        switch self {
        case .send(let id), .details(let id): return id
        case .confirm(let item): return item.peer
        }
    }
}

struct Entry: Identifiable {
    let id = UUID()
    let date = Date()
    let name: String
    let note: String
    let path: String?
    let retry: Outbound?
}

func fileSize(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
}

struct Invitation {
    let token: String
    let code: String
    let deadline: Date
}

private struct Event: Decodable {
    let type: String
    let id, name, ip, address, token, code, error, path, tag: String?
    let job: Int?
    let done, total: UInt64?
    let sending: Bool?
    let devices: [Device]?
}

// A bundled, persistent Rust process owns identities, network I/O and the invitation.
// Serialized messages stay inside anonymous pipes. EOF ends the service.
final class Engine {
    private let process = Process()
    private let input = Pipe()
    private let queue = DispatchQueue(label: "dev.lanp2p.writer")
    private let output = Pipe()
    private let errors = Pipe()

    func start(address: String, inbox: URL, onLine: @escaping (Data) -> Void,
               onExit: @escaping (String) -> Void) throws {
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lan-p2p")
        process.arguments = ["desktop", "--bind", address, "--inbox", inbox.path,
                             "--name", Host.current().localizedName ?? "Mac"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let err = errors.fileHandleForReading
        process.terminationHandler = { _ in
            let text = String(decoding: err.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async { onExit(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        try process.run()
        let source = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data()
            while true {
                let chunk = source.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    DispatchQueue.main.async { onLine(line) }
                }
            }
        }
    }

    func send(_ fields: [String: String]) {
        let handle = input.fileHandleForWriting
        queue.async {
            guard var data = try? JSONSerialization.data(withJSONObject: fields) else { return }
            data.append(10)
            try? handle.write(contentsOf: data)
        }
    }

    func stop() {
        let handle = input.fileHandleForWriting
        if process.isRunning { send(["op":"stop"]) }
        queue.sync { try? handle.close() }
        if process.isRunning { process.waitUntilExit() }
    }
}

@MainActor
final class Hub: ObservableObject {
    weak var alerts: ReceiptNotifications?
    @Published var notificationIssue: String?
    @Published var showingTransfers = false
    var reopen: (() -> Void)?
    private var timer: Timer?
    @Published var devices = [Device]()
    @Published var panel: Panel?
    @Published private(set) var requests = [Incoming]()
    @Published private(set) var outgoing = [String: Outbound]()
    @Published private(set) var cancelling = Set<Int>()
    @Published private(set) var submitting: Outbound?
    private var closingRequests = Set<Int>()
    private var initialSnapshot = false
    @Published var onlineOnly = false
    @Published var invitation: Invitation?
    @Published var showPair = false
    @Published var entries = [Entry]()
    @Published var now = Date()
    @Published var notice: String?
    @Published var error: String?
    @Published var interfaces = [Interface]()
    @Published var interface: Interface?
    @Published var listening = false
    @Published var jobs = [Int: Job]()
    @Published var serverError: String?
    @Published private(set) var discoveryStatus = "自动发现未启动"
    @Published var seen = [String: Date]()
    @Published var ips = [String: String]()
    var isPreview = false
    private var engine: Engine?
    private let bonjour = BonjourPublisher()
    private let pathMonitor = NWPathMonitor()
    private var publishedTag: String?
    private var hints = AddressHints()
    private var nextPublish: Date?
    private var session = UUID()
    private var notificationID = UUID()
    private var sessionLog: FileHandle?
    private func record(_ message: String) {
        guard !isPreview else { return }
        if sessionLog == nil {
            let base = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/LanP2P", isDirectory: true)
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let path = base.appendingPathComponent("session.log")
            if FileManager.default.createFile(atPath: path.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
                sessionLog = try? FileHandle(forWritingTo: path)
            }
        }
        try? sessionLog?.write(contentsOf: Data("\(Date()) \(message)\n".utf8))
    }
    let inbox = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LAN P2P", isDirectory: true)
    func device(_ id: String) -> Device? { devices.first { $0.id == id } }
    func title(_ device: Device) -> String {
        if devices.contains(where: { $0.id != device.id && $0.displayName == device.displayName }) {
            return device.displayName + " · " + device.shortID.suffix(4)
        }
        return device.displayName
    }
    func title(for id: String) -> String { device(id).map(title) ?? "已配对设备" }
    var onlineCount: Int { devices.filter(isOnline).count }
    var visible: [Device] { onlineOnly ? devices.filter(isOnline) : devices }
    var address: String { interface?.address ?? "未连接局域网" }
    var presenting: Bool { panel != nil || showPair }
    var busy: Bool { !jobs.isEmpty || !requests.isEmpty }

    var today: URL { inbox.appendingPathComponent(InboxLocation.day(Date()), isDirectory:true) }
    var queued: [Device] {
        devices.filter { device in
            (device.pending != nil || outgoing[device.id] != nil || submitting?.peer == device.id) &&
            !jobs.values.contains(where: { $0.peer == device.id && $0.sending })
        }
    }
    var transferCount: Int { requests.count + jobs.count + queued.count }

    func canSend(_ device: Device) -> Bool {
        isOnline(device) && device.pending == nil && job(device) == nil && outgoing[device.id] == nil && submitting == nil
    }

    func job(_ device: Device) -> Job? {
        jobs.values.filter { $0.peer == device.id }.min { $0.id < $1.id }
    }

    func isOnline(_ device: Device) -> Bool {
        !device.expired && listening &&
        (job(device) != nil || now.timeIntervalSince(seen[device.id] ?? .distantPast) < 20)
    }

    func start() {
        guard !isPreview, timer == nil else { return }
        // The main window may be closed; discovery, deadlines and throughput must continue.
        let timer = Timer(timeInterval:1, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode:.common)
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.networkChanged() }
        }
        pathMonitor.start(queue: .main)
        refresh()
    }

    func finish() {
        timer?.invalidate()
        timer = nil
        pathMonitor.cancel()
        shutdown()
    }

    private func networkChanged() {
        guard !isPreview, !busy, Interface.available() != interfaces else { return }
        refresh()
    }

    private func advertise(_ tag: String) {
        guard listening, let interface else { return }
        publishedTag = tag
        nextPublish = nil
        discoveryStatus = "正在发布自动发现服务"
        bonjour.start(interface: interface, tag: tag) { [weak self] status in
            guard let self else { return }
            if status == 0 {
                self.discoveryStatus = "自动发现已启用"
                self.record("bonjour ready")
            } else {
                self.discoveryStatus = "自动发现不可用，可手动填写地址"
                self.record("bonjour error \(status)")
                self.nextPublish = Date().addingTimeInterval(30)
            }
        }
    }

    func refresh(_ preferred: Interface? = nil) {
        guard !isPreview else { return }
        guard !busy else { error = "传输中暂时无法切换网络"; return }
        let addresses = Interface.available()
        interfaces = addresses
        let prefs = UserDefaults.standard
        let target = preferred ?? addresses.first(where: { $0.ip == prefs.string(forKey: "ip") })
            ?? addresses.first(where: { $0.name == prefs.string(forKey: "interface") }) ?? addresses.first
        if let preferred {
            prefs.set(preferred.ip, forKey: "ip")
            prefs.set(preferred.name, forKey: "interface")
        }
        if listening && interface == target {
            engine?.send(["op":"list"])
            if nextPublish != nil, let publishedTag { advertise(publishedTag) }
            return
        }
        if showPair {
            showPair = false
            invitation = nil
            toast("网络已变化，请重新打开添加设备")
        }
        shutdown()
        interface = target
        serverError = nil
        guard let target else {
            serverError = "未找到可用网卡，请连接局域网后重试"
            return
        }
        record("starting receiver")
        let id = session
        let engine = Engine()
        self.engine = engine
        do {
            try engine.start(address:target.address, inbox:inbox, onLine:{ [weak self] data in
                guard let self, self.session == id else { return }
                self.handle(data)
            }, onExit:{ [weak self] text in
                guard let self, self.session == id else { return }
                self.listening = false
                self.stopPublishing()
                self.record("receiver stopped")
                self.clearTransientState()
                self.serverError = text.isEmpty ? "接收端已关闭，请重试" : text
            })
        } catch {
            serverError = "无法启动传输内核，\(error.localizedDescription)"
            self.engine = nil
        }
    }

    private func stopPublishing() {
        bonjour.stop()
        publishedTag = nil
        nextPublish = nil
        discoveryStatus = "自动发现未启动"
    }

    private func clearTransientState() {
        submitting = nil
        jobs.removeAll()
        requests.forEach { alerts?.withdraw($0) }
        requests.removeAll()
        cancelling.removeAll()
        closingRequests.removeAll()
        panel = nil
        showPair = false
        invitation = nil
    }

    private func shutdown() {
        clearTransientState()
        stopPublishing()
        session = UUID()
        listening = false
        seen.removeAll()
        ips.removeAll()
        engine?.stop()
        engine = nil
    }

    func handle(_ data: Data) {
        guard let e = try? JSONDecoder().decode(Event.self, from: data) else {
            error = "无法识别内核响应，请检查应用版本"
            return
        }
        // Never record message bodies, pairing credentials, filenames or local paths.
        if !["online","progress","peers"].contains(e.type) {
            record(e.type + (e.id.map { " " + String($0.prefix(12)) } ?? ""))
        }
        if let id = e.id, let ip = e.ip {
            let date = Date()
            seen[id] = date
            ips[id] = ip
            hints.note(id:id, ip:ip, at:date)
        }
        switch e.type {
        case "ready":
            listening = true
            initialSnapshot = true
            if let tag = e.tag { advertise(tag) }
        case "peers":
            devices = e.devices ?? []
            hints.retain(Set(devices.map(\.id)))
            if let panel, device(panel.peer) == nil { self.panel = nil }
            outgoing = outgoing.filter { id, request in
                guard let d = device(id) else { return false }
                return !initialSnapshot || d.pending == request.file.lastPathComponent
            }
            initialSnapshot = false
        case "invite":
            if let token = e.token, let code = e.code, showPair {
                invitation = Invitation(token:token, code:code, deadline:Date().addingTimeInterval(120))
            }
        case "paired":
            if showPair { dismiss() }
            onlineOnly = false
            toast("设备已添加")
        case "offered":
            if let request = submitting, request.peer == e.id {
                outgoing[request.peer] = request
                submitting = nil
            }
        case "incoming":
            guard let job = e.job, let id = e.id, let name = e.name, let size = e.total else { return }
            guard !requests.contains(where: { $0.id == job }) && jobs[job] == nil else { return }
            let item = Incoming(id: job, peer: id, name: name, size: size)
            requests.append(item)
            alerts?.request(item, from:title(for:id))
        case "reserved":
            if let job = e.job { completeJob(job) }
        case "progress":
            guard let id = e.id, let seq = e.job else { return }
            let previous = jobs[seq]
            let pending = removeRequest(seq)
            let sending = e.sending ?? false
            let offered = sending ? outgoing[id]?.file.lastPathComponent ?? device(id)?.pending : nil
            let name = e.name ?? previous?.name ?? pending?.name ?? offered ?? "文件"
            jobs[seq] = Job(id: seq, peer:id, sending:sending, name:name,
                            done:e.done ?? 0, total:e.total ?? 0,
                            started:previous?.started ?? ProcessInfo.processInfo.systemUptime,
                            firstByte:previous?.firstByte ?? e.done ?? 0)
        case "finished":
            if let seq = e.job { completeJob(seq) }
            guard let id = e.id, let name = e.name else { return }
            closeCompletedPanel(id)
            let sending = e.sending == true
            if sending { outgoing[id] = nil }
            let peer = title(for: id)
            let note = (sending ? "发给 " : "来自 ") + peer + " · " + fileSize(e.total ?? 0)
            addEntry(Entry(name: name, note: note, path: e.path, retry: nil))
            if !sending, let path = e.path { alerts?.received(name:name, path:path, from:peer) }
            toast(sending ? "已送达 · " + peer : "已保存 · " + name)
        case "declined", "timeout":
            guard let id = e.id else { return }
            failSending(id, reason: e.type == "declined" ? "对方已拒绝" : "对方未响应")
        case "failed":
            let oldJob = e.job.flatMap { jobs[$0] }
            let requested = e.job.flatMap { seq in requests.first { $0.id == seq } }
            let userCancelled = e.job.map { cancelling.contains($0) || closingRequests.contains($0) } ?? false
            if let seq = e.job { completeJob(seq) }
            let reason = userCancelled ? "已取消" : (e.error ?? "传输中断")
            if let id = oldJob?.peer { closeCompletedPanel(id) }
            if let id = e.id ?? oldJob?.peer, e.sending ?? oldJob?.sending ?? false {
                failSending(id, reason: reason)
            } else if !userCancelled {
                let source = (e.id ?? oldJob?.peer ?? requested?.peer).map { title(for: $0) }
                toast([source, reason].compactMap { $0 }.joined(separator: " · "))
            }
        case "error":
            submitting = nil
            error = e.error ?? "操作失败，请重试"
        default: break
        }
    }

    private func addEntry(_ entry: Entry) {
        entries.insert(entry, at: 0)
        if entries.count > 50 { entries.removeLast() }
    }

    private func completeJob(_ id: Int) {
        jobs[id] = nil
        removeRequest(id)
        cancelling.remove(id)
        closingRequests.remove(id)
    }

    private func failSending(_ id: String, reason: String) {
        closeCompletedPanel(id)
        let request = outgoing.removeValue(forKey: id)
        let label = title(for: id) + " · " + reason
        let filename = request?.file.lastPathComponent ?? device(id)?.pending ?? "发送未完成"
        addEntry(Entry(name: filename, note: label, path: nil, retry: request))
        toast(label)
    }

    private func closeCompletedPanel(_ id: String) {
        if case .send(let current) = panel, current == id, !jobs.values.contains(where: { $0.peer == id }) {
            panel = nil
        }
    }

    func tick() {
        let old = now
        now = Date()
        if Int(old.timeIntervalSince1970 / 5) != Int(now.timeIntervalSince1970 / 5) {
            networkChanged()
        }
        if let retry = nextPublish, now >= retry, let publishedTag { advertise(publishedTag) }
        if listening, let publishedTag, let interface, !isPreview {
            let allowed = Set(devices.filter { !$0.expired && job($0) == nil }.map(\.id))
            for ip in hints.due(at:now, active:allowed) {
                AddressHints.notify(ip, from:interface.ip, tag:publishedTag)
                record("address hint")
            }
        }
        for item in requests where item.deadline <= now { removeRequest(item.id) }
    }

    func toast(_ text: String) {
        let key = UUID()
        notificationID = key
        notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.notificationID == key { self?.notice = nil }
        }
    }

    func add() {
        guard listening, !presenting else { return }
        showPair = true
        renew()
    }

    func renew() {
        invitation = nil
        engine?.send(["op":"invite"])
    }

    func dismiss() {
        showPair = false
        invitation = nil
        engine?.send(["op":"dismiss"])
    }

    @discardableResult
    private func removeRequest(_ job: Int) -> Incoming? {
        guard let index = requests.firstIndex(where: { $0.id == job }) else { return nil }
        let item = requests.remove(at:index)
        alerts?.withdraw(item)
        return item
    }

    func decide(_ request: Incoming, accept: Bool) {
        guard requests.contains(where: { $0.receiptID == request.receiptID }),
              let item = removeRequest(request.id), item.deadline > Date() else { return }
        if !accept {
            closingRequests.insert(request.id)
            toast("已拒绝 · " + request.name)
        }
        if case .send(let current) = panel, current == request.peer { panel = nil }
        engine?.send(["op":accept ? "accept" : "reject", "job":String(request.id)])
    }

    func abort(_ job: Job) {
        guard jobs[job.id] != nil, cancelling.insert(job.id).inserted else { return }
        engine?.send(["op":"abort","job":String(job.id)])
    }

    func cancel(_ device: Device) {
        guard job(device) == nil, device.pending != nil || outgoing[device.id] != nil else { return }
        engine?.send(["op":"cancel","id":device.id])
        outgoing[device.id] = nil
        toast("已取消发送")
    }

    func remove(_ device: Device) {
        panel = nil
        engine?.send(["op":"revoke","id":device.id])
    }

    func preferences(_ device: Device, nickname: String, autoAccept: Bool) {
        panel = nil
        engine?.send(["op":"preferences", "id":device.id, "nickname":nickname,
                      "autoAccept":autoAccept ? "true" : "false"])
    }

    func select(_ device: Device) {
        guard !presenting else { return }
        panel = .send(device.id)
    }

    func choose(_ device: Device) {
        guard canSend(device) else { return }
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.message = "发给 " + title(device)
        picker.prompt = "选择文件"
        if picker.runModal() == .OK, let url = picker.url { prepare(url, for: device.id) }
    }

    @discardableResult
    func prepare(_ url: URL, for id: String) -> Bool {
        guard let device = device(id), canSend(device) else {
            error = "请确认设备在线、授权有效且没有待处理的文件。"
            return false
        }
        guard url.isFileURL, let attributes = try? url.resourceValues(forKeys:[.isRegularFileKey, .fileSizeKey]),
              attributes.isRegularFile == true, let size = attributes.fileSize else {
            error = "文件不存在或无法读取，请重新选择。"
            return false
        }
        panel = .confirm(Outbound(peer: id, file: url, size: UInt64(size)))
        return true
    }

    func send(_ request: Outbound) {
        guard let device = device(request.peer), canSend(device) else { return }
        let current = try? request.file.resourceValues(forKeys:[.fileSizeKey]).fileSize
        guard let current, current == request.size else {
            error = "文件已变更，请重新选择。"
            panel = .send(request.peer)
            return
        }
        submitting = request
        panel = nil
        engine?.send(["op":"offer", "id":request.peer, "path":request.file.path])
    }

    func drop(_ device: Device, _ urls: [URL]) -> Bool {
        guard !presenting else { return false }
        guard urls.count == 1, let url = urls.first else {
            error = "请一次拖入一个文件。"
            return false
        }
        return prepare(url, for: device.id)
    }

    func openInbox() {
        do {
            let dir = today
            guard (try? dir.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true else {
                error = "接收目录不能是符号链接"
                return
            }
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            NSWorkspace.shared.open(dir)
        } catch { self.error = error.localizedDescription }
    }
}
