import SwiftUI

/// Unified v4 lightweight Menu Bar Popover view.
struct Dashboard: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    @State private var showOffline = false
    @State private var pendingExpanded = false
    @State private var detailDeviceID: String?
    @State private var editingSelfName = false
    @State private var selfNameDraft = ""

    private var onlineDevices: [Device] { hub.devices.filter { hub.isOnline($0) } }
    private var offlineDevices: [Device] { hub.devices.filter { !hub.isOnline($0) } }

    var body: some View {
        ZStack(alignment: .top) {
            if hub.showPair {
                Pairing(hub: hub, embedded: false)
                    .transition(.move(edge: .trailing))
            } else if case .confirmBatch(let staged) = hub.panel, let device = hub.device(staged.peer) {
                PushSendPanel(
                    hub: hub,
                    device: device,
                    files: staged.files,
                    back: {
                        let urls = staged.files.map(\.file)
                        withAnimation(.easeInOut(duration: 0.22)) {
                            hub.panel = nil
                            hub.stageExternalFiles(urls, sourceLabel: hub.pendingSourceLabel ?? "已选择")
                        }
                    },
                    close: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            hub.panel = nil
                            hub.clearPendingFiles()
                        }
                    }
                )
                .id(device.id + ".batch")
                .transition(.move(edge: .trailing))
            } else if case .confirm(let outbound) = hub.panel, let device = hub.device(outbound.peer) {
                PushSendPanel(
                    hub: hub,
                    device: device,
                    files: [outbound],
                    back: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            hub.panel = nil
                            hub.stageExternalFiles([outbound.file], sourceLabel: hub.pendingSourceLabel ?? "已选择")
                        }
                    },
                    close: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            hub.panel = nil
                            hub.clearPendingFiles()
                        }
                    }
                )
                .id(device.id + ".single")
                .transition(.move(edge: .trailing))
            } else if let id = detailDeviceID, let device = hub.device(id) {
                DetailsPanel(hub: hub, device: device) { detailDeviceID = nil }
                    .id(device.id)
                    .transition(.move(edge: .trailing))
            } else if hub.devices.isEmpty && hub.requests.isEmpty && hub.jobs.isEmpty {
                VStack(spacing: 0) {
                    header
                    Divider()
                    Pairing(hub: hub, embedded: true)
                        .padding(.top, 10)
                    footer
                }
            } else {
                mainStream
            }
        }
        .frame(width: 368)
        .background(Color.clear)
        .foregroundStyle(Color.primary)
        .overlay(alignment: .bottom) {
            if let notice = hub.notice {
                Text(notice)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.black.opacity(0.84), in: Capsule())
                    .padding(.horizontal, 16).padding(.bottom, 48)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: hub.panel?.peer) { _ in
            if case .details(let id) = hub.panel {
                detailDeviceID = id
                hub.panel = nil
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { hub.error != nil }, set: { if !$0 { hub.error = nil } })) {
            Button("知道了") { hub.error = nil }
        } message: { Text(hub.error ?? "") }
    }

    private var mainStream: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let reason = hub.serverError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.amber)
                    Text(reason).font(.system(size: 11.5)).lineLimit(2)
                    Spacer()
                    Button("重试") { hub.refresh() }.buttonStyle(.link).font(.system(size: 11.5))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.amber.opacity(0.12))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if editingSelfName {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(l10n.t("本机名称（心跳同步给已配对设备）", "This Device Name (synced on heartbeat)"))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.brand)
                            HStack(spacing: 6) {
                                TextField(l10n.t("输入本机名称", "Enter device name"), text: $selfNameDraft)
                                    .textFieldStyle(.plain)
                                    .padding(.horizontal, 8).frame(height: 28)
                                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .onSubmit {
                                        if hub.renameSelf(selfNameDraft) { editingSelfName = false }
                                    }
                                Button(l10n.t("保存", "Save")) {
                                    if hub.renameSelf(selfNameDraft) { editingSelfName = false }
                                }
                                .buttonStyle(ActionStyle(primary: true))
                                Button(l10n.t("取消", "Cancel")) { editingSelfName = false }
                                    .buttonStyle(ActionStyle())
                            }
                        }
                        .padding(10)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.6))
                        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
                    }

                    if !hub.pendingDropURLs.isEmpty {
                        let totalBytes = hub.pendingDropURLs.reduce(UInt64(0)) { sum, url in
                            sum + UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                        }
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Image(systemName: hub.pendingDropURLs.count > 1 ? "doc.on.doc.fill" : "arrow.up.doc.fill")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Color.brand)
                                    .frame(width: 28, height: 28)
                                    .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) {
                                        Text(hub.pendingDropURLs.count > 1
                                             ? l10n.t("已选 \(hub.pendingDropURLs.count) 个文件", "\(hub.pendingDropURLs.count) files ready")
                                             : hub.pendingDropURLs[0].lastPathComponent)
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(1).truncationMode(.middle)
                                        if let src = hub.pendingSourceLabel, !src.isEmpty {
                                            Text(src)
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(Color.brand)
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Color.brand.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    Text(fileSize(totalBytes) + " · " + l10n.t("点选设备后可按需改名或分组", "Pick a device to send"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Color.secondary)
                                }
                                Spacer(minLength: 0)
                                if hub.pendingDropURLs.count > 1 {
                                    Button(pendingExpanded ? l10n.t("收起", "Hide") : l10n.t("明细", "Details")) {
                                        withAnimation(.easeInOut(duration: 0.16)) { pendingExpanded.toggle() }
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.brand)
                                }
                                Button {
                                    pendingExpanded = false
                                    hub.clearPendingFiles()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.secondary)
                                        .frame(width: 22, height: 22)
                                        .background(Color.primary.opacity(0.06), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help(l10n.t("清空待发", "Clear"))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)

                            if hub.pendingDropURLs.count > 1 && pendingExpanded {
                                Divider()
                                ScrollView {
                                    VStack(spacing: 4) {
                                        ForEach(hub.pendingDropURLs, id: \.self) { url in
                                            HStack(spacing: 6) {
                                                Text(url.lastPathComponent)
                                                    .font(.system(size: 11))
                                                    .lineLimit(1).truncationMode(.middle)
                                                Spacer(minLength: 4)
                                                let sz = UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                                                Text(fileSize(sz))
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(Color.secondary)
                                                    .monospacedDigit()
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                }
                                .frame(maxHeight: 96)
                            }
                        }
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.6))
                        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
                    }

                    // Inline Active Requests & Transfers (Zero Modal, anti-jitter threshold!)
                    let activeJobs = Array(hub.jobs.values)
                    let hasBatch = hub.outboundBatches.values.contains { $0.totalCount > 1 }
                    if !hub.requests.isEmpty || !hub.queued.isEmpty || shouldShowActiveJobs(activeJobs, hasBatch: hasBatch) {
                        InlineTransfers(hub: hub)
                    }

                    // Compact Online Device List
                    HStack {
                        Text(l10n.t("在线设备 (\(onlineDevices.count))", "Online Devices (\(onlineDevices.count))"))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondary)
                        Spacer()
                        Text(l10n.t("点按或拖入即发", "Click or drop to send"))
                            .font(.system(size: 10.5)).foregroundStyle(Color.secondary.opacity(0.75))
                    }
                    .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        if onlineDevices.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "wifi.slash").foregroundStyle(Color.secondary)
                                Text(l10n.t("暂无在线设备，在手机上打开局域互传即可自动发现",
                                            "No online devices. Open LAN P2P on your phone to discover it."))
                                    .font(.system(size: 12)).foregroundStyle(Color.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                        } else {
                            ForEach(Array(onlineDevices.enumerated()), id: \.element.id) { idx, d in
                                if idx > 0 { Divider().padding(.leading, 52) }
                                DeviceRow(hub: hub, device: d) { detailDeviceID = d.id }
                            }
                        }

                        if !offlineDevices.isEmpty {
                            Divider()
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) { showOffline.toggle() }
                            } label: {
                                HStack {
                                    Text(l10n.t("\(offlineDevices.count) 台离线设备", "\(offlineDevices.count) offline"))
                                        .font(.system(size: 11.5)).foregroundStyle(Color.secondary)
                                    Spacer()
                                    Image(systemName: showOffline ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.secondary)
                                }
                                .padding(.horizontal, 11).frame(height: 32)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)

                            if showOffline {
                                ForEach(offlineDevices) { d in
                                    Divider().padding(.leading, 52)
                                    DeviceRow(hub: hub, device: d) { detailDeviceID = d.id }
                                }
                            }
                        }
                    }
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.04), radius: 3, y: 1)

                    // Unified Recent Transfers
                    if !hub.entries.isEmpty {
                        HStack {
                            Text(l10n.t("最近传输", "Recent")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondary)
                            Spacer()
                            Button(l10n.t("今日文件夹 ›", "Today's Folder ›")) { hub.openInbox() }
                                .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.brand)
                        }
                        .padding(.horizontal, 4).padding(.top, 2)

                        VStack(spacing: 0) {
                            ForEach(Array(hub.entries.prefix(4).enumerated()), id: \.element.id) { idx, entry in
                                if idx > 0 { Divider().padding(.leading, 48) }
                                RecordRow(hub: hub, entry: entry, compact: true)
                            }
                        }
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
                    }
                }
                .padding(11)
            }
            .frame(maxHeight: 440)

            footer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Mark(size: 20)
            Text(l10n.t("局域互传", "LAN P2P")).font(.system(size: 13.5, weight: .semibold)).fixedSize()
            Menu {
                Text(hub.discoveryStatus)
                ForEach(hub.interfaces) { net in
                    Button { hub.refresh(net) } label: {
                        if hub.interface == net { Label("\(net.ip) · \(net.name)", systemImage: "checkmark") }
                        else { Text("\(net.ip) · \(net.name)") }
                    }
                }
                Divider()
                Button("刷新网络与设备") { hub.refresh() }
            } label: {
                HStack(spacing: 4) {
                    Circle().fill(hub.listening ? Color.online : Color.amber).frame(width: 6, height: 6)
                    Text(hub.interface?.ip ?? (hub.listening ? "在线" : "未就绪"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .fixedSize()
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("\(hub.address) · \(hub.discoveryStatus)")

            Spacer(minLength: 4)

            Button {
                selfNameDraft = hub.localName
                withAnimation(.easeInOut(duration: 0.16)) { editingSelfName.toggle() }
            } label: {
                HStack(spacing: 3) {
                    Text(hub.localName).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "pencil").font(.system(size: 9.5))
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 7).frame(height: 24)
                .background(Color.primary.opacity(0.05), in: Capsule())
                .frame(maxWidth: 110)
            }
            .buttonStyle(.plain)
            .help(l10n.t("点击修改本机名称", "Click to rename this Mac"))

            Button { hub.openInbox() } label: {
                Image(systemName: "folder").font(.system(size: 13.5))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.secondary).help("打开今日文件夹")

            Button { hub.add() } label: {
                Image(systemName: "plus").font(.system(size: 13.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.brand)
            .disabled(!hub.listening).help("添加设备")
        }
        .padding(.horizontal, 12).frame(height: 46)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                LoginItemToggle()
                Spacer()
                Menu {
                    ForEach(AppLanguage.allCases) { lang in
                        Button {
                            l10n.language = lang
                        } label: {
                            if l10n.language == lang {
                                Label(lang.label, systemImage: "checkmark")
                            } else {
                                Text(lang.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "globe").font(.system(size: 11))
                        Text(l10n.language.shortBadge).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(l10n.t("切换语言", "Switch Language"))

                Button(l10n.t("退出", "Quit")) { NSApp.terminate(nil) }
                    .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Color.secondary)
                    .help(l10n.t("退出后停止接收", "Quit to stop receiving"))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
}
