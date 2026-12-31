import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable
import PhotosUI
import UserNotifications


extension Color {
    static let brand = Color.accentColor
    static let paper = Color(uiColor: .secondarySystemGroupedBackground)
}

enum Sheet: Identifiable {
    case pair, code, paste, localInfo
    case details(Device)
    case choose(Device)
    var id: String {
        switch self {
        case .pair: return "pair"
        case .code: return "code"
        case .paste: return "paste"
        case .localInfo: return "localInfo"
        case let .details(d): return "details-" + d.id
        case let .choose(d): return "choose-" + d.id
        }
    }
}

/// Photos only grants access to the selected item. Keep the original byte stream on
/// disk until the native upload has returned, including cancellation and failure.
final class PickedMedia: Transferable, Sendable {
    let file: URL
    private let folder: URL
    private init(_ source: URL) throws {
        let manager = FileManager.default
        let tmp = manager.temporaryDirectory.appendingPathComponent("lan-" + UUID().uuidString, isDirectory: true)
        let destination = tmp.appendingPathComponent(source.lastPathComponent)
        let info = try source.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw TransferError("无法读取所选照片或视频")
        }
        try manager.createDirectory(at:tmp,withIntermediateDirectories:false)
        do { try manager.copyItem(at:source,to:destination) }
        catch { try? manager.removeItem(at:tmp); throw error }
        self.folder = tmp
        self.file = destination
    }
    deinit { try? FileManager.default.removeItem(at:folder) }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType:.movie) { try PickedMedia($0.file) }
        FileRepresentation(importedContentType:.image) { try PickedMedia($0.file) }
    }
}

struct Outgoing {
    let peer: Device
    let file: URL
    let size: UInt64
    let media: PickedMedia?
    var customName: String? = nil
    init(peer: Device, file: URL, media: PickedMedia? = nil, customName: String? = nil) throws {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let info = try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size >= 0 else { throw TransferError("请选取普通文件") }
        self.peer = peer
        self.file = file
        self.size = UInt64(size)
        self.media = media
        self.customName = customName
    }
}

struct Home: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showOffline = false

    private var available: [Device] {
        hub.peers.filter { hub.online.contains($0.id) && !$0.expired && !hub.denied.contains($0.id) }
    }
    private var offlinePeers: [Device] {
        hub.peers.filter { !hub.online.contains($0.id) || $0.expired || hub.denied.contains($0.id) }
    }

    private var shouldShowBanner: Bool {
        if !hub.pending.isEmpty || hub.running.count > 1 { return true }
        return hub.running.contains { job in
            job.size >= 10 * 1024 * 1024 || (job.started.map { Date().timeIntervalSince($0) >= 0.5 } ?? false)
        }
    }

    var body: some View {
        TabView(selection: $hub.page) {
            devices.tabItem { Label(l10n.t("设备", "Devices"), systemImage: "square.grid.2x2") }.tag(Hub.Page.devices)
            TransferList(hub: hub).tabItem { Label(l10n.t("传输", "Transfers"), systemImage: "arrow.up.arrow.down") }
                .badge(hub.pending.count + hub.running.count + hub.systemUploads.filter { $0.failure == nil }.count)
                .tag(Hub.Page.transfers)
            ReceivedList(hub: hub).tabItem { Label(l10n.t("文件库", "Vault"), systemImage: "folder") }.tag(Hub.Page.files)
        }
        .sheet(item: $hub.sheet) { panel in
            Group {
                switch panel {
                case .pair: Pair(hub: hub, method: .choose)
                case .code: Pair(hub: hub, method: .code)
                case .paste: Pair(hub: hub, method: .paste)
                case .localInfo: LocalInfo(hub: hub)
                case let .details(device): Details(hub: hub, device: device)
                case let .choose(device): Send(hub: hub, peer: device)
                }
            }.tint(Color.brand).failure(hub)
        }
        .failure(hub, enabled: hub.sheet == nil)
    }

    private var devices: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if shouldShowBanner { taskBanner }
                    if hub.peers.isEmpty {
                        welcome
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            sectionTitle
                            Spacer()
                        }
                        VStack(spacing: 0) {
                            if available.isEmpty {
                                emptyOnline
                            } else {
                                ForEach(Array(available.enumerated()), id: \.element.id) { idx, device in
                                    if idx > 0 { Divider().padding(.leading, 58) }
                                    DeviceCard(hub: hub, device: device)
                                }
                            }
                            if !offlinePeers.isEmpty {
                                Divider()
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) { showOffline.toggle() }
                                } label: {
                                    HStack {
                                        Text(l10n.t("\(offlinePeers.count) 台离线设备", "\(offlinePeers.count) offline"))
                                            .font(.footnote).foregroundStyle(.secondary)
                                        Spacer()
                                        Image(systemName: showOffline ? "chevron.down" : "chevron.right")
                                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 14).frame(minHeight: 42).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("filterAll")
                                if showOffline {
                                    ForEach(offlinePeers) { device in
                                        Divider().padding(.leading, 58)
                                        DeviceCard(hub: hub, device: device)
                                    }
                                }
                            }
                        }
                        .background(Color.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.10)).allowsHitTesting(false))
                        if let latest = hub.history.first { recent(latest) }
                    }
                    Button { hub.sheet = .localInfo } label: {
                        HStack(spacing: 6) {
                            Text(l10n.t("本机 · \(LocalDeviceName.current)", "This Device · \(LocalDeviceName.current)"))
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }.font(.footnote).frame(minHeight: 44)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityIdentifier("currentDevice")
                }
                .frame(maxWidth: 730)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(l10n.t("局域互传", "LAN P2P")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { hub.sheet = .pair } label: {
                        Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                    }.accessibilityLabel("添加设备").accessibilityIdentifier("addDevice").disabled(hub.pairing)
                }
            }
        }
    }

    private var sectionTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(l10n.t("在线电脑", "Online Computers")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            Text("(\(available.count))").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.brand)
                .frame(width: 64, height: 64)
                .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.bottom, 4)
            Text("连接你的第一台电脑").font(.title3.bold())
            Text("打开 Mac 端扫码即可配对")
                .font(.subheadline).foregroundStyle(.secondary)
            PairActions(hub: hub) { hub.sheet = $0 == .paste ? .paste : .code }
                .padding(.top, 8)
        }.multilineTextAlignment(.center).frame(maxWidth: 320).padding(.top, 32)
    }

    private var emptyOnline: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.slash").foregroundStyle(.secondary)
            Text(l10n.t("暂无在线电脑", "No online computers"))
                .foregroundStyle(.secondary).font(.footnote)
            Spacer(minLength: 0)
        }.padding(14)
    }

    private var taskBanner: some View {
        let totalDone = hub.running.reduce(UInt64(0)) { $0 + $1.done }
        let totalSize = hub.running.reduce(UInt64(0)) { $0 + $1.size }
        let overall = totalSize == 0 ? 1.0 : min(1.0, Double(totalDone) / Double(totalSize))
        return Button { hub.page = .transfers } label: {
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "arrow.up.arrow.down")
                    if !hub.pending.isEmpty {
                        Text("\(hub.pending.count) 个文件待接受")
                    } else if hub.running.count == 1, let job = hub.running.first {
                        Text(job.status + " · " + job.filename).lineLimit(2).truncationMode(.middle)
                    } else {
                        Text("\(hub.running.count) 项传输进行中 · \(Int(overall * 100))%").monospacedDigit()
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                if hub.running.count > 1 {
                    ProgressView(value: overall)
                } else if let job = hub.running.first, job.started != nil {
                    ProgressView(value: job.fraction)
                }
            }.font(.subheadline.bold()).padding(14).background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain).accessibilityIdentifier("activeTransfers")
    }

    private func recent(_ latest: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(l10n.t("最近传输", "Recent")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { hub.page = .transfers } label: {
                    HStack(spacing: 3) {
                        Text(l10n.t("全部记录", "History"))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }.font(.footnote).foregroundStyle(Color.brand)
                }.accessibilityIdentifier("allHistory")
            }
            Button {
                if latest.received { hub.reveal(latest.name) }
                else { hub.page = .transfers }
            } label: {
                HistoryRow(entry: latest)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.10)).allowsHitTesting(false))
            }.buttonStyle(.plain)
        }
    }
}

private struct DeviceCard: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let device: Device

    private var status: String {
        if device.expired { return "已过期" }
        if hub.denied.contains(device.id) { return "已解除" }
        if hub.pending.contains(where: { $0.peer == device.id }) { return "有文件待收" }
        return hub.online.contains(device.id) ? "在线" : "离线"
    }

    var body: some View {
        let available = hub.online.contains(device.id) && !device.expired && !hub.denied.contains(device.id)
        let name = hub.name(device)
        let symbol = name.lowercased().contains("imac") ? "desktopcomputer" : "laptopcomputer"
        HStack(spacing: 12) {
            Button { hub.sheet = .choose(device) } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(available ? Color.brand.opacity(0.12) : Color.secondary.opacity(0.10))
                            .frame(width: 38, height: 38)
                            .overlay(
                                Image(systemName: symbol)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(available ? Color.brand : Color.secondary)
                            )
                        if available {
                            Circle().fill(Color.green).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.paper, lineWidth: 1.5))
                                .offset(x: 1.5, y: 1.5)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(available ? .primary : .secondary)
                            .lineLimit(1).truncationMode(.middle)
                        let hasAlias = !device.nickname.isEmpty && device.nickname != device.name
                        let hasPending = hub.pending.contains(where: { $0.peer == device.id })
                        if hasAlias {
                            Text(available ? l10n.t("原名：\(device.name)", "Orig: \(device.name)") : "\(status) · \(device.name)")
                                .font(.caption).foregroundStyle(available ? .secondary : .tertiary)
                                .lineLimit(1).truncationMode(.middle)
                        } else if !available || hasPending {
                            Text(status).font(.caption).foregroundStyle(hasPending ? Color.orange : Color(uiColor: .tertiaryLabel))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name).accessibilityValue(status)
            .accessibilityHint(available ? "选择要发送的文件" : "查看连接状态")
            .accessibilityIdentifier("deviceCard." + device.id)

            Button { hub.sheet = .details(device) } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设备详情 · " + name)
            .accessibilityIdentifier("deviceDetails." + device.id)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .opacity(available ? 1 : 0.65)
    }
}

private struct LocalInfo: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    @State private var deviceName = LocalDeviceName.current
    @State private var savedToast = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(l10n.t("输入本机名称", "Device name"), text: $deviceName)
                        Button(l10n.t("保存", "Save")) {
                            if LocalDeviceName.save(deviceName) {
                                deviceName = LocalDeviceName.current
                                savedToast = true
                                hub.poll()
                            } else {
                                hub.error = l10n.t("设备名称无效（1–64 字节）", "Invalid device name")
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    LabeledContent(l10n.t("已配对", "Paired"), value: "\(hub.peers.count) " + l10n.t("台", ""))
                    if !hub.localID.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l10n.t("本机 ID", "Device ID")).font(.footnote).foregroundStyle(.secondary)
                            Text(hub.localID).font(.footnote.monospaced()).textSelection(.enabled)
                        }.accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(l10n.t("本机名称", "This Device Name"))
                } footer: {
                    Text(savedToast
                         ? l10n.t("已保存，正在通过心跳同步给已配对电脑。", "Saved. Syncing to paired computers on heartbeat.")
                         : l10n.t("保存后通过心跳自动同步给已配对电脑（若对方未设手工备注）。", "Synced automatically on heartbeat."))
                }
                Section(l10n.t("语言", "Language")) {
                    Picker(l10n.t("显示语言", "Display Language"), selection: $l10n.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }
                }
                Section(l10n.t("接收文件", "Receive Files")) {
                    Text(l10n.t("等待接收时，请将「局域互传」保持在前台。", "Keep LAN P2P in foreground while receiving."))
                    Button(l10n.t("查看文件库", "Open Vault")) { hub.sheet = nil; hub.page = .files }
                }
            }.navigationTitle(l10n.t("本机信息", "This Device")).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(l10n.t("完成", "Done")) { hub.sheet = nil } }
        }.presentationDetents([.medium, .large])
    }
}

