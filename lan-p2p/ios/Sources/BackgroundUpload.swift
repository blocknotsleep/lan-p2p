import Foundation
import Security
import CryptoKit
import UserNotifications

/// One pending item per URLSession, shared by the host application and its extension.
/// The authorization token only travels in the HTTPS request, never in this journal.
struct UploadRecord: Identifiable, Codable {
    let id, name, peer, peerID, host: String
    let port: Int
    let size: UInt64
    let digest: String
    let certificate: Data
    let expires: TimeInterval
    let created: Date
    var sent: UInt64 = 0
    var failure: String?
    var sessionID: String { BackgroundUpload.prefix + id }
}

enum UploadStore {
    static var root: URL? {
        Native.sharedRoot?.appendingPathComponent("Library/Application Support/SystemUploads", isDirectory: true)
    }

    static func folder(_ id: String) -> URL? {
        guard UUID(uuidString: id)?.uuidString == id else { return nil }
        return root?.appendingPathComponent(id, isDirectory: true)
    }

    static func save(_ record: UploadRecord) throws {
        guard let folder = folder(record.id) else { throw TransferError("共享目录不可用") }
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent("record.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func read(_ id: String) -> UploadRecord? {
        guard let folder = folder(id),
              let data = try? Data(contentsOf: folder.appendingPathComponent("record.json")),
              let record = try? JSONDecoder().decode(UploadRecord.self, from: data),
              record.id == id else { return nil }
        return record
    }

    static func all() -> [UploadRecord] {
        guard let root, let keys = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return keys.compactMap(read).sorted { $0.created > $1.created }
    }

    static func remove(_ id: String) {
        if let directory = folder(id) { try? FileManager.default.removeItem(at: directory) }
    }

    // A killed extension or a user force-quit may never deliver a final callback.
    // Give the two-hour system timeout another hour before reclaiming its snapshot.
    static func pruneAbandoned() {
        let fm = FileManager.default
        guard let root, let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for key in names {
            guard let directory = folder(key) else { continue }
            if var record = read(key) {
                let age = Date().timeIntervalSince(record.created)
                if record.failure != nil {
                    if age > 7 * 86400 { remove(key) }
                } else if age > 3 * 3600 {
                    record.failure = "系统任务已超时，请核对电脑收件记录。"
                    try? save(record)
                    try? fm.removeItem(at: directory.appendingPathComponent("body"))
                }
            } else if let values = try? directory.resourceValues(forKeys: [.contentModificationDateKey]),
                      let changed = values.contentModificationDate, Date().timeIntervalSince(changed) > 3 * 3600 {
                remove(key)
            }
        }
    }

    /// Staging and hashing are done off the main actor. A same-volume APFS clone can
    /// avoid copying a second movie into RAM. No read grant is needed after this step.
    static func stage(_ source: URL, id: String, expected: UInt64) async throws -> (URL, String) {
        let worker = Task.detached(priority: .userInitiated) { () throws -> (URL, String) in
            guard var directory = folder(id) else { throw TransferError("请先配置共享容器") }
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            let out = directory.appendingPathComponent("body")
            let granted = source.startAccessingSecurityScopedResource()
            defer { if granted { source.stopAccessingSecurityScopedResource() } }
            let values = try source.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  !Native.isPrivateState(source) else {
                throw TransferError("请选择普通文件")
            }
            try fm.copyItem(at: source, to: out)
            try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: out.path)
            let handle = try FileHandle(forReadingFrom: out)
            defer { try? handle.close() }
            var hash = SHA256()
            var count: UInt64 = 0
            while let part = try handle.read(upToCount: 1024 * 1024), !part.isEmpty {
                try Task.checkCancellation()
                count += UInt64(part.count)
                hash.update(data: part)
            }
            guard count == expected else { throw TransferError("文件已变更，请重新选择") }
            return (out, hash.finalize().map { String(format: "%02x", $0) }.joined())
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value },
                                                     onCancel: { worker.cancel() })
    }
}

final class BackgroundUpload: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let prefix = "dev.lanp2p.put."
    static let threshold: UInt64 = 32 * 1024 * 1024
    static let shared = BackgroundUpload()
    static let changed = Notification.Name("dev.lanp2p.upload.changed")

    // All state is accessed on the main queue (including all delegate callbacks).
    private var sessions = [String:URLSession]()
    private var completions = [String:() -> Void]()
    private var lastWrite = [String:Date]()

    private func session(_ key: String) throws -> URLSession {
        dispatchPrecondition(condition: .onQueue(.main))
        if let current = sessions[key] { return current }
        guard let group = Bundle.main.object(forInfoDictionaryKey: "LanP2PAppGroup") as? String,
              Native.sharedAvailable else { throw TransferError("后台上传需要 App Group") }
        let configuration = URLSessionConfiguration.background(withIdentifier: key)
        configuration.sharedContainerIdentifier = group
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.allowsCellularAccess = false
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
        configuration.timeoutIntervalForResource = 2 * 60 * 60
        let value = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        sessions[key] = value
        return value
    }

    @MainActor
    func enqueue(id: String, peer: Device, title: String, file: URL, name: String, size: UInt64,
                 folder: String? = nil, waiting: () -> Void) async throws {
        guard !peer.expired, Native.sharedAvailable else { throw TransferError("设备已过期或共享容器不可用") }
        var submitted = false
        defer { if !submitted { UploadStore.remove(id) } }
        let (source, digest) = try await UploadStore.stage(file, id: id, expected: size)
        try Task.checkCancellation()
        waiting()
        // The LP01 mTLS control channel verifies the exact paired Mac and obtains
        // the user's decision before handing a single byte to the HTTP transport.
        var payload: [String: Any] = ["peerId": peer.id, "address": peer.address,
            "name": name, "size": size, "sha256": digest, "job": id]
        if let clean = folder?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty {
            payload["folder"] = clean
        }
        let reply = try await Native.call("reserve_upload", payload)
        try Task.checkCancellation()
        guard let token = reply.uploadToken, token.count == 64,
              token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let cert = reply.certificate, let pin = Data(base64Encoded: cert),
              SecCertificateCreateWithData(nil, pin as CFData) != nil,
              let port = reply.uploadPort, port > 0, let expires = reply.expires,
              expires > Date().timeIntervalSince1970,
              let endpoint = URLComponents(string: "https://" + peer.address),
              let host = endpoint.host, endpoint.port == Int(port), endpoint.user == nil,
              endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil,
              endpoint.path.isEmpty else { throw TransferError("电脑未提供有效的后台上传授权") }
        var address = endpoint
        address.path = "/v1/upload"
        guard let url = address.url else { throw TransferError("电脑地址无效") }
        let record = UploadRecord(id: id, name: name, peer: title, peerID: peer.id,
            host: host, port: Int(port), size: size, digest: digest, certificate: pin,
            expires: expires, created: Date())
        try UploadStore.save(record)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(size), forHTTPHeaderField: "Content-Length")
        let transfer = try session(record.sessionID).uploadTask(with: request, fromFile: source)
        transfer.taskDescription = id
        transfer.resume()
        submitted = true
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    private func record(for session: URLSession) -> UploadRecord? {
        guard let key = session.configuration.identifier, key.hasPrefix(Self.prefix) else { return nil }
        return UploadStore.read(String(key.dropFirst(Self.prefix.count)))
    }

    func resumeEvents(identifier: String, completion: @escaping () -> Void) {
        guard identifier.hasPrefix(Self.prefix), UUID(uuidString: String(identifier.dropFirst(Self.prefix.count))) != nil
        else { completion(); return }
        completions[identifier] = completion
        do { _ = try session(identifier) }
        catch { completions.removeValue(forKey: identifier)?() }
    }

    func cancel(_ id: String) {
        guard let record = UploadStore.read(id), let client = try? session(record.sessionID) else { return }
        client.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    private func trust(_ session: URLSession, _ challenge: URLAuthenticationChallenge,
                       _ answer: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let record = record(for: session), space.host == record.host, space.port == record.port,
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, SecCertificateCopyData(leaf) as Data == record.certificate else {
            answer(.cancelAuthenticationChallenge, nil)
            return
        }
        // Exact DER from the previously authenticated control channel, never
        // accept an arbitrary local certificate or disable verification globally.
        answer(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(session, challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(session, challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let key = session.configuration.identifier else { return }
        let now = Date()
        if let previous = lastWrite[key], now.timeIntervalSince(previous) < 0.6 { return }
        guard var record = record(for: session) else { return }
        lastWrite[key] = now
        record.sent = min(record.size, UInt64(clamping: totalBytesSent))
        try? UploadStore.save(record)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let key = session.configuration.identifier else { return }
        defer {
            lastWrite.removeValue(forKey: key)
            sessions.removeValue(forKey: key)?.finishTasksAndInvalidate()
        }
        guard var record = record(for: session) else { return }
        let response = task.response as? HTTPURLResponse
        let accepted = error == nil && response?.statusCode == 201 &&
            response?.value(forHTTPHeaderField: "Content-Length") == "0" &&
            response?.url == task.originalRequest?.url &&
            response?.value(forHTTPHeaderField: "X-LanP2P-SHA256") == record.digest
        if accepted {
            TransferHistory.record(name: record.name, peer: record.peer, received: false)
            UploadStore.remove(record.id)
        } else if (error as? URLError)?.code == .cancelled {
            UploadStore.remove(record.id)
        } else {
            record.failure = "后台发送未完成，请先检查电脑是否已收到，再从应用内重试。"
            try? UploadStore.save(record)
            if let folder = UploadStore.folder(record.id) { try? FileManager.default.removeItem(at: folder.appendingPathComponent("body")) }
        }
        NotificationCenter.default.post(name: Self.changed, object: nil)
        guard (error as? URLError)?.code != .cancelled else { return }
        let content = UNMutableNotificationContent()
        content.title = accepted ? "已送达 " + record.peer : "后台发送未完成"
        content.body = record.name
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: record.id, content: content, trigger: nil),
                                               withCompletionHandler: nil)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let key = session.configuration.identifier else { return }
        completions.removeValue(forKey: key)?()
    }
}
