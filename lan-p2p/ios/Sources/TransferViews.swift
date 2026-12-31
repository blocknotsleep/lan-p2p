import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable
import PhotosUI
import UserNotifications


struct Send: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let peer: Device
    @State private var picking = false
    @State private var pickingVault = false
    @State private var selected: PhotosPickerItem?
    @State private var item: Outgoing?
    @State private var renameBase = ""
    @State private var renameExt = ""
    @State private var importing = false
    @State private var systemUpload = true

    private var unavailable: Bool { peer.expired || hub.denied.contains(peer.id) }
    private var available: Bool { hub.online.contains(peer.id) && !unavailable }
    private var trimmedBase: String { renameBase.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var finalName: String {
        guard let item else { return "" }
        let orig = VaultNaming.splitExtension(item.file.lastPathComponent).base
        return (trimmedBase.isEmpty ? orig : trimmedBase) + renameExt
    }
    private var nameValid: Bool { trimmedBase.isEmpty || VaultNaming.validComponent(finalName) }

    private func stageSingle(_ outgoing: Outgoing) {
        let parts = VaultNaming.splitExtension(outgoing.file.lastPathComponent)
        renameBase = parts.base
        renameExt = parts.ext
        item = outgoing
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                let symbol = hub.name(peer).lowercased().contains("imac") ? "desktopcomputer" : "laptopcomputer"
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(available ? Color.brand : Color.secondary)
                    .frame(width: 56, height: 56)
                    .background(available ? Color.brand.opacity(0.12) : Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(hub.name(peer)).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                if let item {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            CategoryBadge(category: FileCategory.classify(extension: item.file.pathExtension), size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("发送前可改名（锁定后缀）", "Rename before sending (ext locked)"))
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                Text(sizeText(item.size)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        HStack(spacing: 0) {
                            TextField(l10n.t("输入便于检索的主文件名", "Base filename"), text: $renameBase)
                                .padding(.horizontal, 10).frame(height: 38)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            if !renameExt.isEmpty {
                                Divider().frame(height: 22)
                                Text(renameExt)
                                    .font(.footnote.weight(.semibold).monospaced())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10).frame(height: 38)
                                    .background(Color.secondary.opacity(0.08))
                            }
                        }
                        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(nameValid ? Color.secondary.opacity(0.22) : Color.red, lineWidth: 1))
                        if !nameValid {
                            Text(l10n.t("文件名不合法，请勿包含路径符号或以句点开头", "Invalid filename"))
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))

                    if !available { Text(l10n.t("等待设备重新上线…", "Waiting for device…")).foregroundStyle(.secondary) }
                    if item.size >= BackgroundUpload.threshold && Native.sharedAvailable {
                        Toggle(l10n.t("系统后台上传", "Background Upload"), isOn: $systemUpload)
                        Text(systemUpload ? l10n.t("请保持应用打开，直到电脑接受并交给系统上传。", "Keep open until accepted.") : l10n.t("使用原有直连协议，请保持应用在前台。", "Keep app in foreground."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        guard nameValid else { return }
                        var updated = item
                        updated.customName = finalName == item.file.lastPathComponent ? nil : finalName
                        hub.sheet = nil
                        hub.send(updated, allowSystemUpload: systemUpload)
                    } label: {
                        Label(l10n.t("确认发送", "Send Now"), systemImage: "paperplane.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(!available || !nameValid).accessibilityIdentifier("sendConfirm")
                } else if importing {
                    ProgressView(l10n.t("正在准备照片或视频…", "Preparing media…"))
                } else if !available {
                    Text(unavailable ? l10n.t("授权已失效，请重新配对。", "Authorization expired.") : l10n.t("设备离线，请确认电脑已启动「局域互传」。", "Device offline."))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    PhotosPicker(selection: $selected, matching: .any(of: [.images, .videos]),
                                 preferredItemEncoding: .current) {
                        Label(l10n.t("照片或视频", "Photos & Videos"), systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("sendMedia")
                    Button { picking = true } label: {
                        Label(l10n.t("系统文件", "System Files"), systemImage: "doc").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).accessibilityIdentifier("sendFile")
                    Button { pickingVault = true } label: {
                        Label(l10n.t("已接收文件库", "From Vault"), systemImage: "folder.badge.person.crop").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).accessibilityIdentifier("sendVault")
                }
                Button(l10n.t("取消", "Cancel"), role: .cancel) { hub.sheet = nil }
            }
            .controlSize(.large).frame(maxWidth: 420).padding(22).frame(maxWidth: .infinity)
        }
        .presentationDetents([.height(440), .large]).presentationDragIndicator(.visible)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            do { stageSingle(try Outgoing(peer: peer, file: result.get())) }
            catch CocoaError.userCancelled { }
            catch { hub.error = error.localizedDescription }
        }
        .sheet(isPresented: $pickingVault) {
            VaultPickerView(onConfirm: { urls in
                pickingVault = false
                if urls.count == 1, let only = urls.first {
                    do { stageSingle(try Outgoing(peer: peer, file: only)) }
                    catch { hub.error = error.localizedDescription }
                } else if urls.count > 1 {
                    hub.sheet = nil
                    for url in urls {
                        if let out = try? Outgoing(peer: peer, file: url) {
                            hub.send(out, allowSystemUpload: systemUpload)
                        }
                    }
                }
            }, onCancel: { pickingVault = false })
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
                stageSingle(try Outgoing(peer: peer, file: media.file, media: media))
            } catch {
                if !Task.isCancelled {
                    self.selected = nil
                    hub.error = error.localizedDescription
                }
            }
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    private var when: String {
        let date: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(entry.date) ? .omitted : .abbreviated
        return entry.date.formatted(date: date, time: .shortened)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.received ? "arrow.down.doc" : "arrow.up.doc")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(Color.brand)
                .frame(width: 40, height: 40).background(Color.brand.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text((entry.received ? "来自 " : "发给 ") + entry.peer + " · " + when)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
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

struct TransferList: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    @State private var batchSubfolder = ""

    private var trimmedFolder: String { batchSubfolder.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var folderValid: Bool { trimmedFolder.isEmpty || VaultNaming.validComponent(trimmedFolder) }

    var body: some View {
        NavigationStack {
            List {
                if !hub.pending.isEmpty {
                    Section("待接受") {
                        if hub.pending.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(l10n.t("存入今日子文件夹（可选）", "Save to subfolder under today (optional)"))
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                TextField(l10n.t("不填则直接存入 \(VaultNaming.today())/", "Leave empty for \(VaultNaming.today())/"), text: $batchSubfolder)
                                    .textFieldStyle(.roundedBorder)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                if !folderValid {
                                    Text(l10n.t("文件夹名不合法，请勿包含路径符号或以句点开头", "Invalid folder name"))
                                        .font(.caption).foregroundStyle(.red)
                                }
                                HStack {
                                    Button(l10n.t("全部拒绝", "Decline All"), role: .destructive) {
                                        let snapshot = hub.pending
                                        for entry in snapshot { hub.resolve(entry, accept: false) }
                                    }
                                    .buttonStyle(.bordered)
                                    Spacer()
                                    Button(l10n.t("全部接受 (\(hub.pending.count))", "Accept All (\(hub.pending.count))")) {
                                        guard folderValid else { return }
                                        let chosen = trimmedFolder.isEmpty ? nil : trimmedFolder
                                        let snapshot = hub.pending
                                        for entry in snapshot { hub.resolve(entry, accept: true, subfolder: chosen) }
                                        batchSubfolder = ""
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!folderValid)
                                }
                            }.padding(.vertical, 4)
                        }
                        ForEach(hub.pending) { entry in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(entry.offer.name).font(.headline).lineLimit(2).truncationMode(.middle)
                                let folderNote = entry.offer.folder.flatMap { $0.isEmpty ? nil : " · 分组：\($0)" } ?? ""
                                Text("来自 \(entry.sender) · \(sizeText(entry.offer.size))\(folderNote)")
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
                    .onAppear {
                        if batchSubfolder.isEmpty, let f = hub.pending.compactMap({ $0.offer.folder }).first(where: { !$0.isEmpty }) {
                            batchSubfolder = f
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
                        if hub.running.count > 1 {
                            let totalDone = hub.running.reduce(UInt64(0)) { $0 + $1.done }
                            let totalSize = hub.running.reduce(UInt64(0)) { $0 + $1.size }
                            let overall = totalSize == 0 ? 1.0 : min(1.0, Double(totalDone) / Double(totalSize))
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("总进度 · \(hub.running.count) 个文件").font(.headline)
                                    Spacer()
                                    Button("全部取消", role: .destructive) {
                                        let snapshot = hub.running
                                        for job in snapshot where !job.cancelled { hub.cancel(job.id) }
                                    }.buttonStyle(.borderless)
                                }
                                ProgressView(value: overall)
                                Text("\(sizeText(totalDone)) / \(sizeText(totalSize)) · \(Int(overall * 100))%")
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }.padding(.vertical, 6)
                        }
                        ForEach(hub.running) { job in
                            RunningRow(job: job) { hub.cancel(job.id) }
                        }
                    }
                } else if hub.pending.isEmpty && hub.systemUploads.isEmpty {
                    Text(l10n.t("暂无传输", "No transfers")).foregroundStyle(.secondary)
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
                    } footer: { Text(l10n.t("开启后可在通知栏处理新文件", "Handle incoming files from notifications")) }
                }
            }.navigationTitle("传输").navigationBarTitleDisplayMode(.inline)
        }
    }
}
