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
    var customName: String? = nil
    var folder: String? = nil
}

struct StagedSend {
    let peer: String
    let files: [Outbound]
}

struct OutboundBatchProgress {
    var totalCount: Int
    var completedCount: Int
    var totalBytes: UInt64
    var completedBytes: UInt64
    var folder: String?
    var lastName: String
}

struct Incoming: Identifiable {
    let id: Int
    let peer: String
    let name: String
    let size: UInt64
    var folder: String? = nil
    // Engine job numbers restart at 1. A stale system action must never match a new request.
    let receiptID = UUID().uuidString
    let deadline = Date().addingTimeInterval(60)
}

@MainActor protocol ReceiptNotifications: AnyObject {
    func request(_ item: Incoming, from name: String)
    func withdraw(_ item: Incoming)
    func received(name: String, path: String, from sender: String)
    func sent(count: Int, lastName: String, folder: String?, to receiver: String)
}

enum InboxLocation {
    static func day(_ date: Date, zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func validComponent(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 240,
              !name.hasPrefix("."), !name.hasSuffix("."),
              !name.contains(".."),
              name.trimmingCharacters(in: .whitespacesAndNewlines) == name else { return false }
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|\0")
        return name.unicodeScalars.allSatisfy { !forbidden.contains($0) && !CharacterSet.controlCharacters.contains($0) }
    }

    static func splitExtension(_ filename: String) -> (base: String, ext: String) {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else {
            return (filename, "")
        }
        return (String(filename[..<dot]), String(filename[dot...]))
    }

    // Only reveal saved files within the app's own date folders (and optional 1-level subfolder). Never execute a file.
    static func file(in root: URL, day: String, subfolder: String? = nil, name: String) -> URL? {
        guard day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil,
              !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              !name.contains("\0") else { return nil }
        let dayDir = root.appendingPathComponent(day, isDirectory: true)
        var dir = dayDir
        var expected = root.resolvingSymlinksInPath().appendingPathComponent(day)
        if let sub = subfolder, !sub.isEmpty {
            guard validComponent(sub) else { return nil }
            dir = dayDir.appendingPathComponent(sub, isDirectory: true)
            expected = expected.appendingPathComponent(sub)
        }
        let file = dir.appendingPathComponent(name)
        guard file.resolvingSymlinksInPath().standardizedFileURL.path ==
                expected.appendingPathComponent(name).path,
              (try? dayDir.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true,
              (try? dir.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true,
              (try? file.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink != true else { return nil }
        return file
    }
}

enum Panel {
    case send(String)
    case details(String)
    case confirm(Outbound)
    case confirmBatch(StagedSend)

    var peer: String {
        switch self {
        case .send(let id), .details(let id): return id
        case .confirm(let item): return item.peer
        case .confirmBatch(let batch): return batch.peer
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

