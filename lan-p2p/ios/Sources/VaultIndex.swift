import Foundation
import SwiftUI

enum FileCategory: String, CaseIterable, Identifiable, Codable {
    case all
    case folder
    case image
    case video
    case audio
    case pdf
    case document
    case spreadsheet
    case presentation
    case code
    case archive
    case other

    var id: String { rawValue }

    static func classify(extension ext: String) -> FileCategory {
        switch ext.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "svg", "tif", "tiff", "raw", "dng", "ico", "avif":
            return .image
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv", "ts", "3gp":
            return .video
        case "mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "wma", "aiff":
            return .audio
        case "pdf":
            return .pdf
        case "doc", "docx", "rtf", "pages", "txt", "md", "markdown", "odt", "epub":
            return .document
        case "xls", "xlsx", "csv", "tsv", "numbers", "ods":
            return .spreadsheet
        case "ppt", "pptx", "key", "odp":
            return .presentation
        case "swift", "kt", "java", "rs", "py", "js", "tsx", "jsx", "c", "cpp", "h", "hpp", "go",
             "html", "css", "json", "yaml", "yml", "toml", "xml", "sql", "sh", "gradle", "plist", "ini", "conf", "log":
            return .code
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "apk", "ipa":
            return .archive
        default:
            return .other
        }
    }

    @MainActor
    func label(_ l10n: L10n) -> String {
        switch self {
        case .all: return l10n.t("全部", "All")
        case .folder: return l10n.t("文件夹", "Folders")
        case .image: return l10n.t("图片", "Images")
        case .video: return l10n.t("视频", "Videos")
        case .audio: return l10n.t("音频", "Audio")
        case .pdf: return "PDF"
        case .document: return l10n.t("文档", "Docs")
        case .spreadsheet: return l10n.t("表格", "Sheets")
        case .presentation: return l10n.t("演示", "Slides")
        case .code: return l10n.t("代码", "Code")
        case .archive: return l10n.t("压缩包", "Archives")
        case .other: return l10n.t("其他", "Other")
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .folder: return "folder.fill"
        case .image: return "photo.fill"
        case .video: return "play.rectangle.fill"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext.fill"
        case .document: return "doc.text.fill"
        case .spreadsheet: return "tablecells.fill"
        case .presentation: return "rectangle.on.rectangle.angled"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .archive: return "archivebox.fill"
        case .other: return "doc.fill"
        }
    }

    var color: Color {
        switch self {
        case .all, .folder: return .brand
        case .image: return .purple
        case .video: return .red
        case .audio: return .pink
        case .pdf: return Color(red: 0.90, green: 0.22, blue: 0.21)
        case .document: return .blue
        case .spreadsheet: return .green
        case .presentation: return .orange
        case .code: return .indigo
        case .archive: return .teal
        case .other: return .secondary
        }
    }
}

enum VaultSort: String, CaseIterable, Identifiable {
    case newest, name, size
    var id: String { rawValue }
    @MainActor
    func label(_ l10n: L10n) -> String {
        switch self {
        case .newest: return l10n.t("最新", "Newest")
        case .name: return l10n.t("名称", "Name")
        case .size: return l10n.t("大小", "Size")
        }
    }
}

struct VaultRecord: Codable, Identifiable, Equatable {
    var id: String { relativePath }
    var relativePath: String
    var name: String
    var size: UInt64
    var category: FileCategory
    var sender: String
    var receivedAt: Date
    var isDirectory: Bool

    var pathComponents: [String] {
        relativePath.split(separator: "/").map(String.init)
    }

    var parentComponents: [String] {
        Array(pathComponents.dropLast())
    }
}

enum VaultNaming {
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
}

@MainActor
final class VaultIndex: ObservableObject {
    static let shared = VaultIndex()
    @Published private(set) var items: [VaultRecord] = []

    private var metaByPath: [String: (sender: String, receivedAt: Date)] = [:]
    private let indexURL: URL

    private struct StoredEntry: Codable {
        let relativePath: String
        let sender: String
        let receivedAt: Date
    }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LanP2P", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.indexURL = base.appendingPathComponent("vault_index.json")
        loadMeta()
    }

    private func loadMeta() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([StoredEntry].self, from: data) else { return }
        metaByPath = Dictionary(uniqueKeysWithValues: list.map { ($0.relativePath, ($0.sender, $0.receivedAt)) })
    }

    private func saveMeta() {
        let list = metaByPath.map { StoredEntry(relativePath: $0.key, sender: $0.value.sender, receivedAt: $0.value.receivedAt) }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }

    func url(for item: VaultRecord) -> URL {
        item.pathComponents.reduce(Native.inbox) { $0.appendingPathComponent($1) }
    }

    func record(url: URL, sender: String) {
        let root = Native.inbox.resolvingSymlinksInPath().standardizedFileURL.path
        let full = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard full.hasPrefix(root + "/") else { return }
        let rel = String(full.dropFirst(root.count + 1))
        metaByPath[rel] = (sender, Date())
        saveMeta()
        reconcile()
    }

    private nonisolated static func scanDirectory(
        rootURL: URL,
        metaSnapshot: [String: (sender: String, receivedAt: Date)]
    ) -> (items: [VaultRecord], livePaths: Set<String>) {
        let rootPath = rootURL.path
        let fm = FileManager.default
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var found: [VaultRecord] = []
        var livePaths = Set<String>()

        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
                      vals.isSymbolicLink != true else { continue }
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolved.hasPrefix(rootPath + "/") else { continue }
                let rel = String(resolved.dropFirst(rootPath.count + 1))
                livePaths.insert(rel)
                let isDir = vals.isDirectory == true
                if !isDir && vals.isRegularFile != true { continue }
                let saved = metaSnapshot[rel]
                let size = isDir ? UInt64(0) : UInt64(max(0, vals.fileSize ?? 0))
                let cat: FileCategory = isDir ? .folder : FileCategory.classify(extension: url.pathExtension)
                found.append(VaultRecord(
                    relativePath: rel,
                    name: url.lastPathComponent,
                    size: size,
                    category: cat,
                    sender: saved?.sender ?? "",
                    receivedAt: saved?.receivedAt ?? vals.contentModificationDate ?? .distantPast,
                    isDirectory: isDir
                ))
            }
        }

        let files = found.filter { !$0.isDirectory }
        let computed = found.map { item -> VaultRecord in
            guard item.isDirectory else { return item }
            let prefix = item.relativePath + "/"
            let total = files.filter { $0.relativePath.hasPrefix(prefix) }.reduce(UInt64(0)) { $0 + $1.size }
            var copy = item
            copy.size = total
            return copy
        }
        return (computed, livePaths)
    }

    func reconcile() {
        let rootURL = Native.inbox.resolvingSymlinksInPath().standardizedFileURL
        let metaSnapshot = metaByPath
        Task.detached(priority: .utility) {
            let result = Self.scanDirectory(rootURL: rootURL, metaSnapshot: metaSnapshot)
            await MainActor.run {
                self.metaByPath = self.metaByPath.filter { result.livePaths.contains($0.key) }
                if self.items != result.items {
                    self.items = result.items
                }
            }
        }
    }

    func entries(in folderPath: [String], query: String, category: FileCategory, sort: VaultSort) -> [VaultRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list: [VaultRecord]
        if !q.isEmpty {
            list = items.filter {
                $0.name.lowercased().contains(q) ||
                $0.relativePath.lowercased().contains(q) ||
                $0.sender.lowercased().contains(q)
            }
        } else {
            list = items.filter { $0.parentComponents == folderPath }
        }
        if category != .all {
            list = list.filter { $0.category == category }
        }
        list.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch sort {
            case .newest:
                if lhs.receivedAt != rhs.receivedAt { return lhs.receivedAt > rhs.receivedAt }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .name:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .size:
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        return list
    }

    func rename(_ item: VaultRecord, to newName: String) throws {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard VaultNaming.validComponent(clean) else {
            throw TransferError("名称不合法，请勿包含路径符号或以句点开头")
        }
        guard clean != item.name else { return }
        let oldURL = url(for: item)
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(clean)
        guard !FileManager.default.fileExists(atPath: newURL.path) else {
            throw TransferError("同名文件或文件夹已存在")
        }
        try FileManager.default.moveItem(at: oldURL, to: newURL)

        let oldRel = item.relativePath
        let newRel = (item.parentComponents + [clean]).joined(separator: "/")
        if item.isDirectory {
            let prefix = oldRel + "/"
            var next: [String: (sender: String, receivedAt: Date)] = [:]
            for (k, v) in metaByPath {
                if k == oldRel {
                    next[newRel] = v
                } else if k.hasPrefix(prefix) {
                    next[newRel + "/" + k.dropFirst(prefix.count)] = v
                } else {
                    next[k] = v
                }
            }
            metaByPath = next
        } else if let saved = metaByPath.removeValue(forKey: oldRel) {
            metaByPath[newRel] = saved
        }
        saveMeta()
        reconcile()
    }

    func delete(_ item: VaultRecord) throws {
        let target = url(for: item)
        try FileManager.default.removeItem(at: target)
        let prefix = item.relativePath + "/"
        metaByPath = metaByPath.filter { $0.key != item.relativePath && !$0.key.hasPrefix(prefix) }
        saveMeta()
        reconcile()
    }

    func childCount(of directory: VaultRecord) -> Int {
        let prefix = directory.relativePath + "/"
        return items.filter { !$0.isDirectory && $0.relativePath.hasPrefix(prefix) }.count
    }
}
