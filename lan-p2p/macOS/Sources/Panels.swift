import SwiftUI

struct DetailsPanel: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let device: Device
    let close: () -> Void
    @State private var nickname: String
    @State private var autoAccept: Bool
    @State private var revoking = false

    init(hub: Hub, device: Device, close: @escaping () -> Void) {
        self.hub = hub
        self.device = device
        self.close = close
        self._nickname = State(initialValue: device.nickname)
        self._autoAccept = State(initialValue: device.autoAccept)
    }

    private var alias: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text(l10n.t("返回", "Back"))
                    }
                }.buttonStyle(.plain).foregroundStyle(Color.brand).keyboardShortcut(.cancelAction)
                Spacer()
                Text(l10n.t("设备设置", "Device Settings")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(l10n.t("保存", "Save")) {
                    hub.preferences(device, nickname: alias, autoAccept: autoAccept)
                    close()
                }
                .buttonStyle(.plain).foregroundStyle(Color.brand).fontWeight(.semibold)
                .disabled(!hub.listening || device.expired || alias.utf8.count > 128)
            }
            .padding(.horizontal, 12).frame(height: 44)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 11) {
                        DeviceGlyph(name: hub.title(device), online: hub.isOnline(device), size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hub.title(device)).font(.system(size: 14, weight: .semibold))
                            Presence(device: device, online: hub.isOnline(device))
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))

                    VStack(alignment: .leading, spacing: 10) {
                        Text(l10n.t("设备备注", "Nickname")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.secondary)
                        TextField(device.name, text: $nickname)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityLabel(l10n.t("设备备注", "Nickname"))

                        Text(l10n.t("接收此设备发来的文件", "Incoming File Permission")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.secondary).padding(.top, 2)
                        HStack(spacing: 3) {
                            option(false, l10n.t("点按接受", "Ask to Accept"))
                            option(true, l10n.t("完全接受", "Auto Accept"))
                        }.padding(3).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                        Text(autoAccept ? "自动静默保存到今日文件夹，大文件会在菜单栏显示进度，不会自动打开。" : "发来文件时自动提示，点「接受」后开始传输。")
                            .font(.system(size: 11)).foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ID \(device.shortID)").monospaced().textSelection(.enabled)
                            Text("有效期至 " + Date(timeIntervalSince1970: device.expires).formatted(date: .abbreviated, time: .omitted))
                        }.font(.system(size: 11)).foregroundStyle(Color.secondary)
                        Spacer()
                        Button(l10n.t("移除设备", "Remove Device"), role: .destructive) { revoking = true }
                            .buttonStyle(.plain).foregroundStyle(.red).font(.system(size: 12, weight: .medium))
                    }
                    .padding(12)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))

                    if alias.utf8.count > 128 {
                        Text("设备备注过长，请缩短后再保存。").font(.caption).foregroundStyle(.red)
                    } else if device.expired {
                        Text("请重新配对后修改设备详情。").font(.caption).foregroundStyle(Color.secondary)
                    }
                }
                .padding(12)
            }
        }
        .alert("移除设备？", isPresented: $revoking) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                hub.remove(device)
                close()
            }
        } message: {
            Text("将撤销 \(hub.title(device)) 的授权并清除待收任务。再次使用需重新配对。")
        }
    }

    private func option(_ value: Bool, _ text: String) -> some View {
        let selected = autoAccept == value
        return Button { autoAccept = value } label: {
            Text(text)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(selected ? Color.surface : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .shadow(color: selected ? .black.opacity(0.08) : .clear, radius: 2, y: 1)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PushSendPanel: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let device: Device
    let files: [Outbound]
    let back: () -> Void
    let close: () -> Void

    @State private var filesExpanded = false
    @State private var showOptions = false
    @State private var folderName = ""
    @State private var batchPrefix = ""
    @State private var singleBase: String

    private let originalSingleBase: String
    private let singleExt: String
    private var isMulti: Bool { files.count > 1 }
    private var totalBytes: UInt64 { files.reduce(0) { $0 + $1.size } }
    private var todayLabel: String { InboxLocation.day(Date()) }

    init(hub: Hub, device: Device, files: [Outbound], back: @escaping () -> Void, close: @escaping () -> Void) {
        self.hub = hub
        self.device = device
        self.files = files
        self.back = back
        self.close = close
        let first = files.first
        let parts = InboxLocation.splitExtension(first?.customName ?? first?.file.lastPathComponent ?? "")
        self.originalSingleBase = parts.base
        self._singleBase = State(initialValue: parts.base)
        self.singleExt = files.count == 1 ? parts.ext : ""
    }

    private var trimmedFolder: String { folderName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedPrefix: String { batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedSingleBase: String { singleBase.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var folderError: String? {
        guard !trimmedFolder.isEmpty else { return nil }
        return InboxLocation.validComponent(trimmedFolder) ? nil : l10n.t("文件夹名不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid folder name")
    }

    private var batchError: String? {
        guard isMulti && !trimmedPrefix.isEmpty else { return nil }
        return InboxLocation.validComponent(trimmedPrefix) ? nil : l10n.t("命名前缀不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid prefix")
    }

    private var singleError: String? {
        guard !isMulti && !trimmedSingleBase.isEmpty else { return nil }
        return InboxLocation.validComponent(trimmedSingleBase + singleExt) ? nil : l10n.t("文件名不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid filename")
    }

    private var validationError: String? {
        folderError ?? batchError ?? singleError
    }

    private var customizedSummary: String? {
        var tags: [String] = []
        if !trimmedFolder.isEmpty { tags.append(l10n.t("分组「\(trimmedFolder)」", "Folder: \(trimmedFolder)")) }
        if isMulti {
            if !trimmedPrefix.isEmpty { tags.append(l10n.t("前缀「\(trimmedPrefix)」", "Prefix: \(trimmedPrefix)")) }
        } else if !trimmedSingleBase.isEmpty && trimmedSingleBase != originalSingleBase {
            tags.append(l10n.t("改名「\(trimmedSingleBase)\(singleExt)」", "Rename: \(trimmedSingleBase)\(singleExt)"))
        }
        return tags.isEmpty ? nil : tags.joined(separator: " · ")
    }

    private func submit() {
        guard validationError == nil, hub.canSend(device) || (hub.isOnline(device) && !device.expired) else { return }
        let chosenFolder: String? = trimmedFolder.isEmpty ? nil : trimmedFolder
        let prepared: [Outbound] = files.enumerated().map { idx, item in
            let origName = item.file.lastPathComponent
            let parts = InboxLocation.splitExtension(origName)
            var updated = item
            updated.folder = chosenFolder
            if isMulti {
                if !trimmedPrefix.isEmpty {
                    updated.customName = String(format: "%@_%02d%@", trimmedPrefix, idx + 1, parts.ext)
                }
            } else if !trimmedSingleBase.isEmpty {
                let candidate = trimmedSingleBase + parts.ext
                updated.customName = candidate == origName ? nil : candidate
            }
            return updated
        }
        hub.sendBatch(prepared, to: device)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text(l10n.t("返回", "Back"))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.brand)
                .keyboardShortcut(.cancelAction)

                Spacer(minLength: 4)
                Text(l10n.t("发给 \(hub.title(device))", "Send to \(hub.title(device))"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).frame(height: 44)
            Divider()

            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: isMulti ? "doc.on.doc.fill" : "doc.fill")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.brand)
                            .frame(width: 34, height: 34)
                            .background(Color.brand.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isMulti ? l10n.t("\(files.count) 个文件", "\(files.count) files") : (files.first?.file.lastPathComponent ?? ""))
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                            Text(fileSize(totalBytes))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer(minLength: 0)
                        if isMulti {
                            Button(filesExpanded ? l10n.t("收起", "Hide") : l10n.t("明细", "Details")) {
                                withAnimation(.easeInOut(duration: 0.16)) { filesExpanded.toggle() }
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.brand)
                        }
                    }
                    .padding(10)

                    if isMulti && filesExpanded {
                        Divider()
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(Array(files.enumerated()), id: \.offset) { _, f in
                                    HStack(spacing: 6) {
                                        Text(f.file.lastPathComponent)
                                            .font(.system(size: 11))
                                            .lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 4)
                                        Text(fileSize(f.size))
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
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showOptions.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.secondary)
                        Text(showOptions
                             ? l10n.t("收起重命名与分组", "Hide rename & folder")
                             : l10n.t("重命名或分组存入", "Rename or group into folder"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 4)
                        if !showOptions, let summary = customizedSummary {
                            Text(summary)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.brand)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.brand.opacity(0.11), in: Capsule())
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.secondary.opacity(0.75))
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showOptions {
                    VStack(alignment: .leading, spacing: 10) {
                        if isMulti {
                            folderInputBlock(placeholder: l10n.t("在 \(todayLabel)/ 下新建子文件夹", "Subfolder under \(todayLabel)/"))
                            batchRenameInputBlock
                        } else {
                            singleRenameInputBlock
                            folderInputBlock(placeholder: l10n.t("留空存入 \(todayLabel)/", "Leave empty for \(todayLabel)/"))
                        }
                    }
                    .padding(11)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
                }

                if let err = validationError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !hub.isOnline(device) || device.expired {
                    Text(l10n.t("设备暂不可用，恢复在线后可继续发送。", "Device unavailable."))
                        .font(.system(size: 11)).foregroundStyle(Color.amber)
                }

                Button(action: submit) {
                    HStack(spacing: 6) {
                        Text(l10n.t("立即发送", "Send Now"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("↵")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(.white)
                    .background(Color.brand.opacity((validationError == nil && hub.isOnline(device) && !device.expired) ? 1 : 0.42),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(validationError != nil || !hub.isOnline(device) || device.expired)
            }
            .padding(12)
        }
    }

    private func folderInputBlock(placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l10n.t("分组文件夹（可选）", "Group folder (optional)"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondary)
            TextField(placeholder, text: $folderName)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 9).frame(height: 32)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(folderError == nil ? Color.subtle : Color.red, lineWidth: 0.9))
            if !trimmedFolder.isEmpty {
                Text(l10n.t("保存至：手机文件库 / \(todayLabel) / \(trimmedFolder)/", "Path: Vault / \(todayLabel) / \(trimmedFolder)/"))
                    .font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private var batchRenameInputBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l10n.t("统一命名前缀（可选）", "Batch prefix (optional)"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondary)
            TextField(l10n.t("自动追加 _01、_02 序号", "Adds _01, _02 automatically"), text: $batchPrefix)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 9).frame(height: 32)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(batchError == nil ? Color.subtle : Color.red, lineWidth: 0.9))
            if !trimmedPrefix.isEmpty {
                let firstExt = InboxLocation.splitExtension(files.first?.file.lastPathComponent ?? "").ext
                let secondExt = InboxLocation.splitExtension(files.dropFirst().first?.file.lastPathComponent ?? "").ext
                Text(l10n.t("预览：\(trimmedPrefix)_01\(firstExt)、\(trimmedPrefix)_02\(secondExt)…",
                            "Preview: \(trimmedPrefix)_01\(firstExt), \(trimmedPrefix)_02\(secondExt)…"))
                    .font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private var singleRenameInputBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l10n.t("主文件名", "Filename"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondary)
            HStack(spacing: 0) {
                TextField(l10n.t("留空保持原名", "Keep original"), text: $singleBase)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 9).frame(height: 32)
                if !singleExt.isEmpty {
                    Divider().frame(height: 18)
                    Text(singleExt)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 9).frame(height: 32)
                        .background(Color.primary.opacity(0.05))
                }
            }
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(singleError == nil ? Color.subtle : Color.red, lineWidth: 0.9))
            if !trimmedSingleBase.isEmpty && trimmedSingleBase != originalSingleBase {
                Text(l10n.t("预览：\(trimmedSingleBase)\(singleExt)", "Preview: \(trimmedSingleBase)\(singleExt)"))
                    .font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }
}
