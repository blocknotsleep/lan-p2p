import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import CoreTransferable
import PhotosUI
import UserNotifications

extension Color {
    static let brand = Color(red: 0.03, green: 0.46, blue: 0.36)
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
    init(peer: Device, file: URL, media: PickedMedia? = nil) throws {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let info = try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size >= 0 else { throw TransferError("请选取普通文件") }
        self.peer = peer
        self.file = file
        self.size = UInt64(size)
        self.media = media
    }
}

struct Home: View {
    @ObservedObject var hub: Hub
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var onlineOnly = false

    private var available: [Device] {
        hub.peers.filter { hub.online.contains($0.id) && !$0.expired && !hub.denied.contains($0.id) }
    }

    var body: some View {
        TabView(selection: $hub.page) {
            devices.tabItem { Label("设备", systemImage: "square.grid.2x2") }.tag(Hub.Page.devices)
            TransferList(hub: hub).tabItem { Label("传输", systemImage: "arrow.up.arrow.down") }
                .badge(hub.pending.count + hub.running.count + hub.systemUploads.filter { $0.failure == nil }.count)
                .tag(Hub.Page.transfers)
            ReceivedList(hub: hub).tabItem { Label("已接收", systemImage: "folder") }.tag(Hub.Page.files)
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
                    if !hub.pending.isEmpty || !hub.running.isEmpty { taskBanner }
                    if hub.peers.isEmpty {
                        welcome
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack { sectionTitle.fixedSize(); Spacer(); filters.fixedSize() }
                            VStack(alignment: .leading) { sectionTitle; filters }
                        }
                        let minimum: CGFloat = typeSize.isAccessibilitySize ? 224 : 134
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 12)], spacing: 12) {
                            ForEach(onlineOnly ? available : hub.peers) { device in
                                DeviceCard(hub: hub, device: device)
                            }
                        }
                        if onlineOnly && available.isEmpty { emptyOnline }
                        if let latest = hub.history.first { recent(latest) }
                        if !Native.sharedAvailable {
                            Text("系统分享不可用，请直接点设备选择照片或文件。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button { hub.sheet = .localInfo } label: {
                        HStack(spacing: 6) {
                            Text("本机 · \(UIDevice.current.model)")
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }.font(.footnote).frame(minHeight: 44)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityIdentifier("currentDevice")
                }
                .frame(maxWidth: 730)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("局域互传").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { hub.sheet = .pair } label: {
                        Label("添加设备", systemImage: "plus.circle.fill").font(.title2)
                    }.accessibilityIdentifier("addDevice").disabled(hub.pairing)
                }
            }
        }
    }

    private var sectionTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("我的设备").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text("\(available.count) 台在线").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var filters: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { filter in
                let selected = onlineOnly == filter
                Button { onlineOnly = filter } label: {
                    Text(filter ? "在线" : "全部").font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(selected ? Color.paper : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier(filter ? "filterOnline" : "filterAll")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.horizontal, 3)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().stroke(Color.brand.opacity(0.16), lineWidth: 1)
                Circle().fill(Color.mint.opacity(0.13)).padding(15)
                PeerArt(deviceID: "", online: true).frame(width: 144, height: 110)
            }.frame(width: 188, height: 188)
            Text("连接你的第一台设备").font(.title2.bold())
            Text("在同一局域网的电脑上打开「局域互传」，点击「添加设备」获取二维码或配对码。")
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(4)
            PairActions(hub: hub) { hub.sheet = $0 == .paste ? .paste : .code }
                .padding(.top, 8)
        }.multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 16)
    }

    private var emptyOnline: some View {
        VStack(spacing: 12) {
            PeerArt(deviceID: "", online: false).frame(width: 110, height: 82)
            Text("暂无在线设备").font(.headline)
            Text("在电脑上打开「局域互传」，确认两台设备在同一局域网。")
                .foregroundStyle(.secondary).font(.subheadline).multilineTextAlignment(.center)
            Button("显示全部设备") { onlineOnly = false }
        }.padding(.vertical)
    }

    private var taskBanner: some View {
        Button { hub.page = .transfers } label: {
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "arrow.up.arrow.down")
                    if !hub.pending.isEmpty {
                        Text("\(hub.pending.count) 个文件待接受")
                    } else if hub.running.count == 1, let job = hub.running.first {
                        Text(job.status + " · " + job.filename).lineLimit(2).truncationMode(.middle)
                    } else {
                        Text("\(hub.running.count) 项传输进行中")
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                if let job = hub.running.first, job.started != nil {
                    ProgressView(value: job.fraction)
                }
            }.font(.subheadline.bold()).padding().background(.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain).accessibilityIdentifier("activeTransfers")
    }

    private func recent(_ latest: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近传输").font(.headline)
                Spacer()
                Button { hub.page = .transfers } label: {
                    Label("全部记录", systemImage: "clock").font(.subheadline).frame(minHeight: 44)
                }.accessibilityIdentifier("allHistory")
            }
            Button {
                if latest.received { hub.reveal(latest.name) }
                else { hub.page = .transfers }
            } label: {
                HistoryRow(entry: latest)
                    .padding().background(Color.paper, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
        }
    }
}

private struct DeviceCard: View {
    @ObservedObject var hub: Hub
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
        ZStack(alignment: .topTrailing) {
            Button { hub.sheet = .choose(device) } label: {
                VStack(spacing: 5) {
                    PeerArt(deviceID: device.id, online: available).frame(width: 108, height: 82)
                    Text(name).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Circle().fill(available ? Color.green : Color.secondary).frame(width: 7, height: 7)
                        Text(status)
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, 8).padding(.top, 22).padding(.bottom, 16)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(status)
                .accessibilityHint(available ? "选择要发送的文件" : "查看连接状态")
                .accessibilityIdentifier("deviceCard." + device.id)
            Button { hub.sheet = .details(device) } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("设备详情 · " + name)
                .accessibilityIdentifier("deviceDetails." + device.id)
        }
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color.secondary.opacity(0.12)).allowsHitTesting(false))
    }
}

private struct LocalInfo: View {
    @ObservedObject var hub: Hub
    var body: some View {
        NavigationStack {
            Form {
                Section("本机") {
                    LabeledContent("设备", value: UIDevice.current.model)
                    LabeledContent("已配对", value: "\(hub.peers.count) 台")
                    if !hub.localID.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("本机 ID").font(.footnote).foregroundStyle(.secondary)
                            Text(hub.localID).font(.footnote.monospaced()).textSelection(.enabled)
                        }.accessibilityElement(children: .combine)
                    }
                }
                Section("接收文件") {
                    Text("等待接收时，请将「局域互传」保持在前台。")
                    Button("查看已接收文件") { hub.sheet = nil; hub.page = .files }
                }
            }.navigationTitle("本机信息").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { hub.sheet = nil } }
        }.presentationDetents([.medium, .large])
    }
}

private extension View {
    func failure(_ hub: Hub, enabled: Bool = true) -> some View {
        alert("操作未完成",isPresented: Binding(get:{ enabled && hub.error != nil },set:{ if !$0 { hub.error = nil }})) {
            Button("知道了",role:.cancel) {}
        } message: { Text(hub.error ?? "请重试") }
    }
}

private enum PairMethod { case choose, code, paste }

private struct PairActions: View {
    @ObservedObject var hub: Hub
    let select: (PairMethod) -> Void
    @State private var scanning = false
    @State private var scannedInvite: String?

    var body: some View {
        VStack(spacing: 12) {
            Button { scanning = true } label: {
                Label("扫码配对", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).accessibilityIdentifier("pairScan")
            Button { select(.code) } label: {
                Text("输入配对码").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).accessibilityIdentifier("pairCode")
            Button("粘贴完整邀请") { select(.paste) }
                .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("pairPaste")
            if hub.pairing { ProgressView("正在配对…") }
        }
        .controlSize(.large).disabled(hub.pairing)
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            guard let scannedInvite else { return }
            self.scannedInvite = nil
            Task { await hub.pairInvite(scannedInvite) }
        }) {
            QRScanner(onCode: { raw in
                guard scanning else { return }
                scannedInvite = raw
                scanning = false
            }, onCancel: { scanning = false })
        }
    }
}

private struct Pair: View {
    @ObservedObject var hub: Hub
    @State var method: PairMethod
    @State private var address = ""
    @State private var code = ""
    @State private var invite = ""
    @FocusState private var editingCode: Bool

    private var valid: Bool {
        if method == .paste { return !invite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let digits = code.filter { !$0.isWhitespace && $0 != "-" }
        return !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            digits.count == 8 && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private func submit() {
        guard valid && !hub.pairing else { return }
        Task {
            if method == .code { await hub.pair(address: address, code: code) }
            else { await hub.pairInvite(invite) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if method == .choose {
                    ScrollView {
                        VStack(spacing: 24) {
                            PeerArt(deviceID: "", online: true).frame(width: 116, height: 86)
                            Text("在电脑上打开「局域互传」，点击「添加设备」。")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            PairActions(hub: hub) { method = $0 }
                        }.frame(maxWidth: 340).padding(24).frame(maxWidth: .infinity)
                    }
                } else {
                    Form {
                        Section {
                            if method == .code {
                                TextField("电脑地址，例如 192.168.1.8", text: $address)
                                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never)
                                    .autocorrectionDisabled().submitLabel(.next)
                                    .onSubmit { editingCode = true }
                                    .accessibilityIdentifier("pairAddress")
                                SecureField("8 位配对码", text: $code)
                                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                                    .focused($editingCode).onSubmit { submit() }
                                    .accessibilityIdentifier("pairDigits")
                            } else {
                                SecureField("粘贴完整邀请", text: $invite)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .submitLabel(.done).onSubmit { submit() }
                                    .accessibilityIdentifier("pairInvite")
                            }
                        } footer: {
                            Text(method == .code ? "在电脑的「添加设备」中查看地址和 8 位配对码。配对后 30 天内无需重新添加。"
                                 : "在电脑上复制完整的 lanp2p:// 邀请，再粘贴到这里。邀请仅可使用一次。")
                        }
                        Button(action: submit) {
                            HStack {
                                Spacer()
                                if hub.pairing { ProgressView() }
                                Text(hub.pairing ? "正在配对…" : "配对").bold()
                                Spacer()
                            }
                        }.disabled(!valid || hub.pairing).accessibilityIdentifier("pairSubmit")
                    }.disabled(hub.pairing)
                }
            }
            .navigationTitle(method == .choose ? "添加设备" : method == .code ? "输入配对码" : "粘贴邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { hub.sheet = nil }.disabled(hub.pairing)
                }
            }
        }.interactiveDismissDisabled(hub.pairing)
    }
}

private struct Details: View {
    @ObservedObject var hub: Hub
    let device: Device
    @State private var nickname: String
    @State private var automatic: Bool
    @State private var address: String
    @State private var removing = false
    @State private var saving = false

    init(hub: Hub, device: Device) {
        self.hub = hub
        self.device = device
        _nickname = State(initialValue: device.nickname)
        _automatic = State(initialValue: device.autoAccept)
        _address = State(initialValue: device.address)
    }

    private var unavailable: Bool { device.expired || hub.denied.contains(device.id) }

    private func permission(_ allow: Bool) -> some View {
        Button { automatic = allow } label: {
            HStack {
                Text(allow ? "完全接受" : "点按接受").foregroundStyle(.primary)
                Spacer()
                if automatic == allow { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .accessibilityIdentifier(allow ? "permissionAuto" : "permissionTap")
        .accessibilityAddTraits(automatic == allow ? .isSelected : [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("设备备注") {
                    TextField(device.name, text: $nickname).accessibilityIdentifier("detailsNickname")
                }.disabled(unavailable)
                Section {
                    permission(false)
                    permission(true)
                } header: { Text("接收权限") } footer: {
                    Text(automatic ? "自动保存这台设备发来的文件，不自动打开。"
                         : "收到这台设备的请求时，可通过通知或传输列表选择接受或拒绝。")
                }.disabled(unavailable)
                Section("连接") {
                    TextField("电脑地址", text: $address).keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .accessibilityIdentifier("detailsAddress").disabled(unavailable)
                    LabeledContent("设备 ID", value: String(device.id.prefix(12)))
                    LabeledContent("有效期至", value: Date(timeIntervalSince1970: device.expires)
                        .formatted(date: .abbreviated, time: .omitted))
                }
                Button("解除配对", role: .destructive) { removing = true }
                    .accessibilityIdentifier("detailsForget")
            }
            .navigationTitle("设备详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { hub.sheet = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            await hub.save(device, alias: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                                           automatic: automatic, endpoint: address)
                        }
                    }.disabled(unavailable || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("detailsSave")
                }
            }
            .confirmationDialog("解除与「\(hub.name(device))」的配对？", isPresented: $removing, titleVisibility: .visible) {
                Button("解除配对", role: .destructive) {
                    saving = true
                    Task {
                        defer { saving = false }
                        await hub.forget(device)
                    }
                }
            }
        }.interactiveDismissDisabled(saving).disabled(saving)
    }
}

private struct Send: View {
    @ObservedObject var hub: Hub
    let peer: Device
    @State private var picking = false
    @State private var selected: PhotosPickerItem?
    @State private var item: Outgoing?
    @State private var importing = false
    @State private var systemUpload = true

    private var unavailable: Bool { peer.expired || hub.denied.contains(peer.id) }
    private var available: Bool { hub.online.contains(peer.id) && !unavailable }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PeerArt(deviceID: peer.id, online: available).frame(width: 114, height: 88)
                Text(hub.name(peer)).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                if let item {
                    HStack(spacing: 12) {
                        Image(systemName: "doc").font(.title2).foregroundStyle(Color.brand)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.file.lastPathComponent).lineLimit(2).truncationMode(.middle)
                            Text(sizeText(item.size)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.padding().background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    if !available { Text("等待设备重新上线…").foregroundStyle(.secondary) }
                    if item.size >= BackgroundUpload.threshold && Native.sharedAvailable {
                        Toggle("系统后台上传", isOn: $systemUpload)
                        Text(systemUpload ? "请保持应用打开，直到电脑接受并交给系统上传。" : "使用原有直连协议，请保持应用在前台。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        hub.sheet = nil
                        hub.send(item, allowSystemUpload: systemUpload)
                    } label: {
                        Label("确认发送", systemImage: "paperplane.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(!available).accessibilityIdentifier("sendConfirm")
                } else if importing {
                    ProgressView("正在准备照片或视频…")
                } else if !available {
                    Text(unavailable ? "授权已失效，请重新配对。" : "设备离线，请确认电脑已启动「局域互传」。")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    PhotosPicker(selection: $selected, matching: .any(of: [.images, .videos]),
                                 preferredItemEncoding: .current) {
                        Label("照片或视频", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("sendMedia")
                    Button { picking = true } label: {
                        Label("选择文件", systemImage: "folder").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).accessibilityIdentifier("sendFile")
                }
                Button("取消", role: .cancel) { hub.sheet = nil }
            }
            .controlSize(.large).frame(maxWidth: 420).padding(22).frame(maxWidth: .infinity)
        }
        .presentationDetents([.height(400), .large]).presentationDragIndicator(.visible)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            do { item = try Outgoing(peer: peer, file: result.get()) }
            catch CocoaError.userCancelled { }
            catch { hub.error = error.localizedDescription }
        }
        .task(id: selected) {
            guard let selected else { return }
            importing = true
            defer { importing = false }
            do {
                guard let media = try await selected.loadTransferable(type: PickedMedia.self) else {
                    throw TransferError("无法从相册读取文件")
                }
                try Task.checkCancellation()
                item = try Outgoing(peer: peer, file: media.file, media: media)
            } catch {
                if !Task.isCancelled {
                    self.selected = nil
                    hub.error = error.localizedDescription
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    private var when: String {
        let date: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(entry.date) ? .omitted : .abbreviated
        return entry.date.formatted(date: date, time: .shortened)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.received ? "arrow.down.doc" : "arrow.up.doc")
                .font(.title2).foregroundStyle(Color.brand)
                .frame(width: 44, height: 44).background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text((entry.received ? "来自 " : "发给 ") + entry.peer + " · " + when)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Text(entry.received ? "查看" : "已送达").foregroundStyle(Color.brand).font(.caption.weight(.medium))
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct RunningRow: View {
    let job: Transfer
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(job.filename).lineLimit(2).truncationMode(.middle).font(.headline)
                Spacer()
                Button("取消", action: cancel).buttonStyle(.borderless)
                    .disabled(job.cancelled).accessibilityLabel("取消传输 " + job.filename)
            }
            Text(job.status + " · " + job.sender).font(.subheadline).foregroundStyle(.secondary)
            if let start = job.started {
                ProgressView(value: job.fraction)
                TimelineView(.periodic(from: start, by: 1)) { time in
                    let interval = max(time.date.timeIntervalSince(start), 1.0)
                    let rate = UInt64(Double(job.done) / interval)
                    Text("\(sizeText(job.done)) / \(sizeText(job.size)) · \(Int(job.fraction * 100))% · \(sizeText(rate))/s")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                Text(sizeText(job.size)).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 6)
    }
}

private struct TransferList: View {
    @ObservedObject var hub: Hub

    var body: some View {
        NavigationStack {
            List {
                if !hub.pending.isEmpty {
                    Section("待接受") {
                        ForEach(hub.pending) { entry in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(entry.offer.name).font(.headline).lineLimit(2).truncationMode(.middle)
                                Text("来自 \(entry.sender) · \(sizeText(entry.offer.size))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                HStack {
                                    Button("拒绝", role: .destructive) { hub.resolve(entry, accept: false) }
                                        .buttonStyle(.bordered).accessibilityIdentifier("decline." + entry.id)
                                    Button("接受") { hub.resolve(entry, accept: true) }
                                        .buttonStyle(.borderedProminent).accessibilityIdentifier("accept." + entry.id)
                                }
                            }.padding(.vertical, 5)
                        }
                    }
                }
                if !hub.systemUploads.isEmpty {
                    Section("系统后台上传") {
                        ForEach(hub.systemUploads) { item in
                            VStack(alignment: .leading, spacing: 7) {
                                Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                Text(item.peer).font(.subheadline).foregroundStyle(.secondary)
                                if let reason = item.failure {
                                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                                    Button("移除记录") {
                                        UploadStore.remove(item.id)
                                        hub.refreshHistory()
                                    }
                                } else {
                                    if item.sent == 0 { ProgressView() }
                                    else { ProgressView(value: Double(item.sent), total: Double(item.size)) }
                                    HStack {
                                        Text(item.sent == 0 ? "等待系统传输" : sizeText(item.sent) + " / " + sizeText(item.size))
                                        Spacer()
                                        Button("取消", role: .destructive) { BackgroundUpload.shared.cancel(item.id) }
                                    }.font(.subheadline)
                                }
                            }.padding(.vertical, 6)
                        }
                    }
                }
                if !hub.running.isEmpty {
                    Section("传输中") {
                        ForEach(hub.running) { job in
                            RunningRow(job: job) { hub.cancel(job.id) }
                        }
                    }
                } else if hub.pending.isEmpty && hub.systemUploads.isEmpty {
                    Text("暂无进行中的传输").foregroundStyle(.secondary)
                }
                if hub.tasks.contains(where: { $0.failure != nil }) {
                    Section("未完成") {
                        ForEach(hub.tasks.filter { $0.failure != nil }) { job in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(job.filename).lineLimit(1).truncationMode(.middle)
                                Text(job.status + " · " + job.sender).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !hub.history.isEmpty {
                    Section("传输记录") {
                        ForEach(hub.history) { entry in
                            if entry.received {
                                Button { hub.reveal(entry.name) } label: { HistoryRow(entry: entry) }
                                    .buttonStyle(.plain)
                            } else { HistoryRow(entry: entry) }
                        }
                    }
                }
                if !hub.notifications {
                    Section {
                        Button("开启系统通知") {
                            Task {
                                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                                if status == .denied {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        await UIApplication.shared.open(url)
                                    }
                                } else { await hub.permission(prompt: true) }
                            }
                        }.accessibilityIdentifier("enableNotifications")
                    } footer: { Text("开启通知后，可在通知里接受或拒绝新文件。等待接收时请保持应用在前台。") }
                }
            }.navigationTitle("传输").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ReceivedList: View {
    @ObservedObject var hub: Hub
    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    Section {
                        ForEach(hub.downloads, id:\.lastPathComponent) { url in
                            HStack(spacing:10) {
                                Button { hub.preview = url } label: {
                                    Label(url.lastPathComponent,systemImage:"doc")
                                        .lineLimit(2).truncationMode(.middle)
                                }.buttonStyle(.borderless)
                                Spacer()
                                ShareLink(item:url) {
                                    Image(systemName:"square.and.arrow.up")
                                        .frame(width:44,height:44).accessibilityLabel("共享或导出 " + url.lastPathComponent)
                                }.buttonStyle(.borderless)
                            }.id(url.lastPathComponent)
                                .listRowBackground(hub.highlighted == url.lastPathComponent ? Color.brand.opacity(0.14) : Color.paper)
                        }
                        if hub.downloads.isEmpty { Text("暂无已接收文件").foregroundStyle(.secondary) }
                    } footer: {
                        Text("在「文件」中前往「我的 iPhone／iPad」→「局域互传」→「已接收」。点击文件可预览，分享按钮可另存。")
                    }
                }.onAppear { hub.refreshFiles() }
                    .task(id: hub.highlighted) {
                        if let name = hub.highlighted {
                            hub.downloads = await Native.downloads()
                            await Task.yield()
                            if hub.downloads.contains(where: { $0.lastPathComponent == name }) {
                                scroll.scrollTo(name,anchor:.center)
                            } else {
                                hub.error = "文件不存在，可能已在「文件」中移走"
                            }
                        }
                    }
                    .refreshable { hub.downloads = await Native.downloads() }
                    .quickLookPreview($hub.preview)
            }.navigationTitle("已接收").navigationBarTitleDisplayMode(.inline)
        }
    }
}
