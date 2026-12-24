import Foundation

struct HistoryEntry: Codable, Identifiable {
    let id: String
    let name: String
    let peer: String
    let received: Bool
    let date: Date
}

/// Independent atomic records let the app and sharing extension finish concurrently.
/// Store neither source URLs nor pairing material. A receipt survives deletion of a file.
enum TransferHistory {
    private static let limit = 30

    private static func entries(_ directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func record(name: String, peer: String, received: Bool) {
        guard let directory = Native.historyFolder else { return }
        let entry = HistoryEntry(id: UUID().uuidString, name: name, peer: peer,
                                 received: received, date: Date())
        let timestamp = UInt64(entry.date.timeIntervalSince1970 * 1_000_000)
        let file = directory.appendingPathComponent("\(timestamp)-\(entry.id).json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(entry).write(to: file,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            for old in entries(directory).dropFirst(limit) { try? FileManager.default.removeItem(at: old) }
        } catch {
            // Local history is not a second transfer receipt.
        }
    }

    static func recent() -> [HistoryEntry] {
        guard let directory = Native.historyFolder else { return [] }
        return entries(directory).prefix(limit).compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(HistoryEntry.self, from: data)
        }
    }
}
