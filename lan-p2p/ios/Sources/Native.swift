import Foundation

struct Device: Decodable, Identifiable {
    let id, name, nickname, peerTag: String
    var address: String
    let expires: TimeInterval
    let autoAccept: Bool
    var title: String { nickname.isEmpty ? name : nickname }
    var expired: Bool { Date().timeIntervalSince1970 >= expires }
}

struct Offer: Decodable, Equatable, Identifiable {
    let id, name: String
    let size: UInt64
    let folder: String?
}

struct Reply: Decodable {
    let ok: Bool
    let error: String?
    let peers: [Device]?
    let offer: Offer?
    let state, name, path, localId, peerName: String?
    let size: UInt64?
    let uploadToken, certificate: String?
    let uploadPort: UInt16?
    let expires: TimeInterval?
}

struct TransferError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private final class Callback {
    let report: (UInt64, UInt64) -> Void
    init(_ report: @escaping (UInt64, UInt64) -> Void) { self.report = report }
}

private let onBytes: LPProgress = { raw, done, total in
    guard let raw else { return }
    let receiver = Unmanaged<Callback>.fromOpaque(raw).takeUnretainedValue()
    receiver.report(done, total)
}

enum Native {
    static let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("已接收", isDirectory: true)

    static let sharedRoot: URL? = {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "LanP2PAppGroup") as? String,
              identifier.hasPrefix("group."), !identifier.contains("$") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }()
    static var sharedAvailable: Bool { sharedRoot != nil }

    static func isPrivateState(_ url: URL) -> Bool {
        guard let path = try? state.get() else { return true }
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let candidate = url.resolvingSymlinksInPath().path
        return candidate == root || candidate.hasPrefix(root + "/")
    }

    static var historyFolder: URL? {
        guard let path = try? state.get() else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("History", isDirectory: true)
    }

    private static let state: Result<String, Error> = Result {
        let manager = FileManager.default
        let base: URL
        if let sharedRoot {
            base = sharedRoot.appendingPathComponent("Library/Application Support", isDirectory: true)
        } else {
            guard Bundle.main.bundleURL.pathExtension != "appex" else {
                throw TransferError("分享扩展未取得共享容器，请在主应用选择文件发送")
            }
            base = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                   appropriateFor: nil, create: true)
        }
        var folder = base.appendingPathComponent("LanP2P", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder.path
    }

    /// Never occupy the main actor or block Swift's cooperative executor with socket I/O.
    @discardableResult
    static func call(_ operation: String, _ fields: [String: Any] = [:],
                     progress: ((UInt64, UInt64) -> Void)? = nil) async throws -> Reply {
        var payload = fields
        payload["op"] = operation
        let encoded = try JSONSerialization.data(withJSONObject: payload)
        let json = String(decoding: encoded, as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let directory = try state.get()
                    let box = progress.map(Callback.init)
                    let result = withExtendedLifetime(box) {
                        lp_call(directory, json, box == nil ? nil : onBytes,
                                box.map { Unmanaged.passUnretained($0).toOpaque() })
                    }
                    guard let result else { throw TransferError("传输内核暂不可用") }
                    defer { lp_free(result) }
                    let data = Data(bytes: result, count: strlen(result))
                    let reply = try JSONDecoder().decode(Reply.self, from: data)
                    guard reply.ok else { throw TransferError(reply.error ?? "操作失败，请重试") }
                    continuation.resume(returning: reply)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func inboxDirectory(subfolder: String? = nil) throws -> URL {
        let fm = FileManager.default
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let p = cal.dateComponents([.year, .month, .day], from: Date())
        let day = String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
        var dir = inbox.appendingPathComponent(day, isDirectory: true)
        if let raw = subfolder?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|\0")
            guard !raw.hasPrefix("."), !raw.hasSuffix("."), !raw.contains(".."),
                  raw.unicodeScalars.allSatisfy({ !forbidden.contains($0) && !CharacterSet.controlCharacters.contains($0) }) else {
                throw TransferError("文件夹名不合法")
            }
            dir = dir.appendingPathComponent(raw, isDirectory: true)
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func localFile(_ filename: String) -> URL? {
        guard !filename.isEmpty, !filename.hasPrefix("."), !filename.contains("/"),
              !filename.contains("\\") else { return nil }
        let candidate = inbox.appendingPathComponent(filename)
        guard let props = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              props.isRegularFile == true, props.isSymbolicLink != true,
              candidate.resolvingSymlinksInPath().deletingLastPathComponent().path ==
                inbox.resolvingSymlinksInPath().path else { return nil }
        return candidate
    }

    static func downloads() async -> [URL] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let list = (try? FileManager.default.contentsOfDirectory(at: inbox,
                    includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
                let files = list.compactMap { url -> (URL, Date)? in
                    guard let safe = localFile(url.lastPathComponent) else { return nil }
                    let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    return (safe, date ?? .distantPast)
                }
                continuation.resume(returning: files.sorted { $0.1 > $1.1 }.map(\.0))
            }
        }
    }
}

func sizeText(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
}
