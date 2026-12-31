import SwiftUI
import UIKit
import ImageIO

/// System document exporter ("Save to Files") without maintaining a duplicate copy inside the app.
struct SystemExporter: UIViewControllerRepresentable {
    let url: URL
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onDone() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onDone() }
    }
}

private struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// Hands vault files directly to external apps via the system "Open In" sheet (no in-app QuickLook preview).
@MainActor
final class ExternalFileOpener: NSObject, UIDocumentInteractionControllerDelegate {
    static let shared = ExternalFileOpener()
    private var controller: UIDocumentInteractionController?

    func open(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController
        else { return }

        var topVC = root
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        let view = topVC.view!
        let anchor = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)

        let doc = UIDocumentInteractionController(url: url)
        doc.delegate = self
        controller = doc
        if doc.presentOpenInMenu(from: anchor, in: view, animated: true) {
            return
        }

        controller = nil
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = anchor
        }
        topVC.present(activity, animated: true)
    }

    nonisolated func documentInteractionControllerDidDismissOpenInMenu(_ controller: UIDocumentInteractionController) {
        Task { @MainActor in
            if self.controller === controller {
                self.controller = nil
            }
        }
    }
}

private final class VaultThumbCache: @unchecked Sendable {
    static let shared = VaultThumbCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 64
        return c
    }()

    func thumbnail(for url: URL, maxPixel: Int) -> UIImage? {
        let key = "\(url.path)#\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Iconic unboxed iCloud blue folder silhouette matching Apple Files.
private struct FolderGlyph: View {
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(Color(red: 0.22, green: 0.62, blue: 0.98))
            .symbolRenderingMode(.hierarchical)
    }
}

struct VaultThumbnail: View {
    let url: URL
    let category: FileCategory
    var size: CGFloat = 40
    var cornerRadius: CGFloat = 8
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color(uiColor: .separator).opacity(0.35), lineWidth: 0.5)
                    )
            } else if category == .folder {
                FolderGlyph(size: size * 0.78)
                    .frame(width: size, height: size)
            } else {
                CategoryBadge(category: category, size: size, cornerRadius: cornerRadius)
            }
        }
        .task(id: url.path) {
            guard category == .image else { return }
            let targetURL = url
            let px = max(120, Int(size * 3))
            let loaded = await Task.detached(priority: .utility) {
                VaultThumbCache.shared.thumbnail(for: targetURL, maxPixel: px)
            }.value
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct CategoryBadge: View {
    let category: FileCategory
    var size: CGFloat = 40
    var cornerRadius: CGFloat? = nil

    var body: some View {
        if category == .folder {
            FolderGlyph(size: size * 0.78)
                .frame(width: size, height: size)
        } else {
            let r = cornerRadius ?? (size * 0.22)
            Image(systemName: category.symbol)
                .font(.system(size: size * 0.44, weight: .medium))
                .foregroundStyle(category.color)
                .frame(width: size, height: size)
                .background(category.color.opacity(0.11), in: RoundedRectangle(cornerRadius: r, style: .continuous))
        }
    }
}

/// Proportional inline search bar avoiding iOS 27's oversized `.searchable` box on grouped views.
private struct VaultSearchField: View {
    @Binding var text: String
    let placeholder: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
            TextField(placeholder, text: $text)
                .font(.system(size: 15))
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 38)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// Centered 52pt Vault header. Search pill sits beside ⋯ and expands right→left; title and ⋯ fade, 取消 slides in.
private struct VaultHeaderBar<MenuContent: View>: View {
    let title: String
    let backTitle: String?
    let onBack: () -> Void
    @Binding var searching: Bool
    @Binding var query: String
    let placeholder: String
    let cancelTitle: String
    @ViewBuilder let menu: () -> MenuContent
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 100)
                .opacity(searching ? 0 : 1)
                .scaleEffect(searching ? 0.96 : 1)

            HStack(spacing: 8) {
                if let backTitle, !searching {
                    Button(action: onBack) {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                            Text(backTitle).font(.system(size: 16))
                        }
                        .foregroundStyle(Color.brand)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
                Spacer(minLength: 0)
                searchPill
                if searching {
                    Button(cancelTitle) {
                        focused = false
                        query = ""
                        searching = false
                    }
                    .font(.system(size: 16))
                    .foregroundStyle(Color.brand)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    Menu { menu() } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 36, height: 36)
                            .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                            .contentShape(Circle())
                    }
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: searching)
        .onChange(of: searching) { open in
            if open {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { focused = true }
            } else {
                focused = false
            }
        }
    }

    private var searchPill: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(searching ? Color(uiColor: .secondaryLabel) : Color.primary)
            if searching {
                TextField(placeholder, text: $query)
                    .font(.system(size: 15))
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .transition(.opacity)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, searching ? 11 : 0)
        .frame(width: searching ? nil : 36, height: 36)
        .frame(maxWidth: searching ? .infinity : 36)
        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { if !searching { searching = true } }
        .accessibilityLabel("搜索")
    }
}

/// Google Drive–style hairline capsule chip: crisp white on white, zero muddy gray blobs.
private struct DriveCategoryChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(label)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Color.brand : Color(uiColor: .secondaryLabel))
            .padding(.horizontal, 12)
            .frame(height: 29)
            .background(
                selected ? Color.brand.opacity(0.11) : Color(uiColor: .systemBackground),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        selected ? Color.clear : Color(uiColor: .separator).opacity(0.55),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct ReceivedList: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var vault = VaultIndex.shared
    @ObservedObject private var l10n = L10n.shared
    @State private var folderPath: [String] = []
    @State private var query = ""
    @State private var searching = false
    @State private var category: FileCategory = .all
    @State private var sort: VaultSort = .newest
    @State private var isGrid = false
    @State private var exporting: ExportItem?
    @State private var renaming: VaultRecord?
    @State private var renameBase = ""
    @State private var renameExt = ""
    @State private var actionError: String?

    private var entries: [VaultRecord] {
        vault.entries(in: folderPath, query: query, category: category, sort: sort)
    }

    private var navTitle: String {
        if query.trimmingCharacters(in: .whitespaces).isEmpty, let current = folderPath.last {
            return current
        }
        return l10n.t("文件库", "Vault")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VaultHeaderBar(
                    title: navTitle,
                    backTitle: folderPath.isEmpty || !query.trimmingCharacters(in: .whitespaces).isEmpty ? nil : l10n.t("返回", "Back"),
                    onBack: { if !folderPath.isEmpty { folderPath.removeLast() } },
                    searching: $searching,
                    query: $query,
                    placeholder: l10n.t("搜索文件、文件夹或来源", "Search files, folders, sender"),
                    cancelTitle: l10n.t("取消", "Cancel")
                ) {
                    Section {
                        Picker(l10n.t("视图", "View"), selection: $isGrid) {
                            Label(l10n.t("列表", "List"), systemImage: "list.bullet").tag(false)
                            Label(l10n.t("图标", "Icons"), systemImage: "square.grid.2x2").tag(true)
                        }
                    }
                    Section {
                        Picker(l10n.t("排序", "Sort"), selection: $sort) {
                            ForEach(VaultSort.allCases) { s in
                                Text(s.label(l10n)).tag(s)
                            }
                        }
                    }
                }

                // Crisp hairline category filter strip (pinned under the header)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FileCategory.allCases) { cat in
                            DriveCategoryChip(
                                label: cat.label(l10n),
                                selected: category == cat
                            ) { category = cat }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 2)
                .padding(.bottom, 10)

                Divider().opacity(0.65)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    // Subtle breadcrumbs when inside a nested folder
                    if query.trimmingCharacters(in: .whitespaces).isEmpty && folderPath.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                Button(l10n.t("文件库", "Vault")) { folderPath = [] }
                                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.brand)
                                ForEach(Array(folderPath.enumerated()), id: \.offset) { idx, seg in
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Color(uiColor: .tertiaryLabel))
                                    Button(seg) {
                                        folderPath = Array(folderPath.prefix(idx + 1))
                                    }
                                    .font(.system(size: 13, weight: idx == folderPath.count - 1 ? .semibold : .medium))
                                    .foregroundStyle(idx == folderPath.count - 1 ? Color.primary : Color.brand)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }

                    if entries.isEmpty {
                        emptyState
                    } else if isGrid {
                        gridContent
                    } else {
                        listContent
                    }
                }
                .padding(.bottom, 96)
            }
            .scrollDismissesKeyboard(.interactively)
            }
            .background(Color(uiColor: .systemBackground))
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { vault.reconcile() }
            .task(id: hub.highlighted) {
                guard let target = hub.highlighted else { return }
                vault.reconcile()
                if let match = vault.items.first(where: { !$0.isDirectory && $0.name == target }) {
                    query = ""
                    searching = false
                    folderPath = match.parentComponents
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if !Task.isCancelled, hub.highlighted == target {
                    withAnimation(.easeOut(duration: 0.5)) { hub.highlighted = nil }
                }
            }
            .sheet(item: $exporting) { target in
                SystemExporter(url: target.url) { exporting = nil }
            }
            .alert(l10n.t("重命名", "Rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(l10n.t("输入新名称", "New name"), text: $renameBase)
                Button(l10n.t("取消", "Cancel"), role: .cancel) { renaming = nil }
                Button(l10n.t("保存", "Save")) {
                    guard let item = renaming else { return }
                    let finalName = renameBase.trimmingCharacters(in: .whitespacesAndNewlines) + renameExt
                    do { try vault.rename(item, to: finalName) }
                    catch { actionError = error.localizedDescription }
                    renaming = nil
                }
            } message: {
                if !renameExt.isEmpty {
                    Text(l10n.t("保留原后缀 \(renameExt)", "Extension \(renameExt) is preserved"))
                }
            }
            .alert(l10n.t("操作失败", "Error"), isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
                Button(l10n.t("知道了", "OK")) { actionError = nil }
            } message: { Text(actionError ?? "") }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            FolderGlyph(size: 52)
                .opacity(0.65)
            Text(query.isEmpty && category == .all
                 ? l10n.t("暂无文件", "No files")
                 : l10n.t("无匹配文件", "No matching files"))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 92)
    }

    private var listContent: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                row(item)
                    .id(item.name)
                    .background(hub.highlighted == item.name ? Color.brand.opacity(0.08) : Color.clear)
                if idx < entries.count - 1 {
                    Divider()
                        .padding(.leading, 68)
                        .opacity(0.6)
                }
            }
        }
    }

    private var gridContent: some View {
        let folders = entries.filter(\.isDirectory)
        let files = entries.filter { !$0.isDirectory }
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

        return VStack(alignment: .leading, spacing: 18) {
            if !folders.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    ForEach(folders) { folder in
                        Button {
                            query = ""
                            folderPath = folder.pathComponents
                        } label: {
                            VStack(spacing: 6) {
                                FolderGlyph(size: 52)
                                Text(folder.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(vault.childCount(of: folder)) " + l10n.t("项", "items"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !files.isEmpty {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(files) { item in
                        gridFileCard(item)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
    }

    private func gridFileCard(_ item: VaultRecord) -> some View {
        let itemURL = vault.url(for: item)
        return VStack(spacing: 0) {
            Button {
                ExternalFileOpener.shared.open(itemURL)
            } label: {
                ZStack {
                    item.category.color.opacity(0.08)
                    if item.category == .image {
                        VaultGridImage(url: itemURL, category: item.category)
                    } else {
                        Image(systemName: item.category.symbol)
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(item.category.color)
                    }
                }
                .frame(height: 118)
                .frame(maxWidth: .infinity)
                .clipped()
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Button {
                    ExternalFileOpener.shared.open(itemURL)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1).truncationMode(.middle)
                        Text(sizeText(item.size))
                            .font(.system(size: 11))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                fileMenu(item, url: itemURL, compact: true)
            }
            .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemBackground).opacity(0.5))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.6)
        )
    }

    private func beginRename(_ item: VaultRecord) {
        if item.isDirectory {
            renameBase = item.name
            renameExt = ""
        } else {
            let parts = VaultNaming.splitExtension(item.name)
            renameBase = parts.base
            renameExt = parts.ext
        }
        renaming = item
    }

    private func fileMenu(_ item: VaultRecord, url itemURL: URL, compact: Bool = false) -> some View {
        Menu {
            Button { ExternalFileOpener.shared.open(itemURL) } label: { Label(l10n.t("用其他应用打开", "Open in…"), systemImage: "arrow.up.forward.app") }
            Button { exporting = ExportItem(url: itemURL) } label: { Label(l10n.t("导出到…", "Export to…"), systemImage: "square.and.arrow.down") }
            ShareLink(item: itemURL) { Label(l10n.t("分享", "Share"), systemImage: "square.and.arrow.up") }
            Divider()
            Button { beginRename(item) } label: { Label(l10n.t("重命名", "Rename"), systemImage: "pencil") }
            Button(role: .destructive) {
                do { try vault.delete(item) }
                catch { actionError = error.localizedDescription }
            } label: { Label(l10n.t("移除", "Remove"), systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: compact ? 13 : 15, weight: .medium))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .frame(width: compact ? 28 : 34, height: compact ? 28 : 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ item: VaultRecord) -> some View {
        let itemURL = vault.url(for: item)
        let meta: String = {
            if item.isDirectory {
                let count = vault.childCount(of: item)
                return "\(count) " + l10n.t("项", "items") + " · \(sizeText(item.size))"
            }
            var parts = [sizeText(item.size)]
            if !item.sender.isEmpty { parts.append(item.sender) }
            if !query.isEmpty, !item.parentComponents.isEmpty {
                parts.append(item.parentComponents.joined(separator: "/"))
            }
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 12) {
            Button {
                if item.isDirectory {
                    query = ""
                    folderPath = item.pathComponents
                } else {
                    ExternalFileOpener.shared.open(itemURL)
                }
            } label: {
                HStack(spacing: 12) {
                    if item.isDirectory {
                        FolderGlyph(size: 32)
                            .frame(width: 40, height: 40)
                    } else {
                        VaultThumbnail(url: itemURL, category: item.category, size: 40, cornerRadius: 8)
                    }
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(item.name)
                            .font(.system(size: 15.5, weight: .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1).truncationMode(.middle)
                        Text(meta)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    .padding(.trailing, 4)
            } else {
                fileMenu(item, url: itemURL)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(minHeight: 60)
        .contextMenu {
            if !item.isDirectory {
                Button { ExternalFileOpener.shared.open(itemURL) } label: { Label(l10n.t("用其他应用打开", "Open in…"), systemImage: "arrow.up.forward.app") }
                Button { exporting = ExportItem(url: itemURL) } label: { Label(l10n.t("导出到…", "Export to…"), systemImage: "square.and.arrow.down") }
                ShareLink(item: itemURL) { Label(l10n.t("分享", "Share"), systemImage: "square.and.arrow.up") }
                Divider()
            }
            Button { beginRename(item) } label: { Label(l10n.t("重命名", "Rename"), systemImage: "pencil") }
            Button(role: .destructive) {
                do { try vault.delete(item) }
                catch { actionError = error.localizedDescription }
            } label: { Label(l10n.t("移除", "Remove"), systemImage: "trash") }
        }
    }
}

private struct VaultGridImage: View {
    let url: URL
    let category: FileCategory
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: category.symbol)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(category.color)
            }
        }
        .task(id: url.path) {
            let targetURL = url
            let loaded = await Task.detached(priority: .utility) {
                VaultThumbCache.shared.thumbnail(for: targetURL, maxPixel: 420)
            }.value
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// Reusable picker allowing users to select 1 or multiple files from the sandbox vault when sending.
struct VaultPickerView: View {
    @ObservedObject private var vault = VaultIndex.shared
    @ObservedObject private var l10n = L10n.shared
    let onConfirm: ([URL]) -> Void
    let onCancel: () -> Void

    @State private var folderPath: [String] = []
    @State private var query = ""
    @State private var searching = false
    @State private var category: FileCategory = .all
    @State private var selectedIDs: Set<String> = []

    private var entries: [VaultRecord] {
        vault.entries(in: folderPath, query: query, category: category, sort: .newest)
    }
    private var selectedItems: [VaultRecord] {
        vault.items.filter { selectedIDs.contains($0.id) && !$0.isDirectory }
    }
    private var totalBytes: UInt64 {
        selectedItems.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        VaultSearchField(
                            text: $query,
                            placeholder: l10n.t("搜索文件库", "Search vault")
                        )
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 10)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(FileCategory.allCases) { cat in
                                    DriveCategoryChip(
                                        label: cat.label(l10n),
                                        selected: category == cat
                                    ) { category = cat }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 8)

                        if query.isEmpty && !folderPath.isEmpty {
                            HStack(spacing: 5) {
                                Button(l10n.t("文件库", "Vault")) { folderPath = [] }
                                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.brand)
                                ForEach(Array(folderPath.enumerated()), id: \.offset) { idx, seg in
                                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                                    Button(seg) { folderPath = Array(folderPath.prefix(idx + 1)) }
                                        .font(.system(size: 13, weight: idx == folderPath.count - 1 ? .semibold : .medium))
                                        .foregroundStyle(idx == folderPath.count - 1 ? Color.primary : Color.brand)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 16).padding(.bottom, 6)
                        }

                        Divider().opacity(0.65)

                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                            let itemURL = vault.url(for: item)
                            Button {
                                if item.isDirectory {
                                    query = ""
                                    folderPath = item.pathComponents
                                } else if selectedIDs.contains(item.id) {
                                    selectedIDs.remove(item.id)
                                } else {
                                    selectedIDs.insert(item.id)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    if !item.isDirectory {
                                        Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedIDs.contains(item.id) ? Color.brand : Color(uiColor: .tertiaryLabel))
                                            .font(.system(size: 20))
                                    }
                                    if item.isDirectory {
                                        FolderGlyph(size: 28).frame(width: 36, height: 36)
                                    } else {
                                        VaultThumbnail(url: itemURL, category: item.category, size: 36, cornerRadius: 8)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).font(.system(size: 15)).foregroundStyle(.primary)
                                            .lineLimit(1).truncationMode(.middle)
                                        Text(sizeText(item.size)).font(.system(size: 12)).foregroundStyle(Color(uiColor: .secondaryLabel))
                                    }
                                    Spacer()
                                    if item.isDirectory {
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                                    }
                                }
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < entries.count - 1 {
                                Divider().padding(.leading, item.isDirectory ? 64 : 96).opacity(0.6)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)

                if !selectedItems.isEmpty {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(l10n.t("已选 \(selectedItems.count) 项", "\(selectedItems.count) selected"))
                                .font(.subheadline.weight(.semibold))
                            Text(sizeText(totalBytes)).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                        Spacer()
                        Button(l10n.t("确定", "Select")) {
                            onConfirm(selectedItems.map { vault.url(for: $0) })
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color(uiColor: .systemBackground))
                    .overlay(Divider(), alignment: .top)
                }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(l10n.t("从文件库选择", "Select from Vault"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t("取消", "Cancel"), action: onCancel)
                }
            }
            .onAppear { vault.reconcile() }
        }
    }
}
