import SwiftUI

struct Presence: View {
    let device: Device
    let online: Bool
    @ObservedObject private var l10n = L10n.shared
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(online ? Color.online : Color.secondary.opacity(0.45)).frame(width: 6, height: 6)
            Text(device.expired ? l10n.t("授权已到期", "Expired") : online ? l10n.t("局域网在线", "Online") : l10n.t("离线", "Offline"))
                .font(.system(size: 11))
        }
        .foregroundStyle(online ? Color.secondary : Color.secondary.opacity(0.8))
    }
}

/// Compact 48px-style device row supporting one-click send, drag-and-drop, and inline details.
struct DeviceRow: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let device: Device
    let onDetail: () -> Void
    @State private var hovering = false
    @State private var targeted = false
    private var online: Bool { hub.isOnline(device) }
    private var work: Job? { hub.job(device) }
    private var pending: String? {
        device.pending ?? hub.outgoing[device.id]?.file.lastPathComponent
    }

    private var hasPendingDrop: Bool { !hub.pendingDropURLs.isEmpty && online }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if online { hub.pickAndSend(device) } else { onDetail() }
            } label: {
                HStack(spacing: 10) {
                    DeviceGlyph(name: hub.title(device), online: online)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(hub.title(device))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(online ? Color.primary : Color.secondary)
                                .lineLimit(1).truncationMode(.middle)
                            if device.autoAccept && online {
                                Text(l10n.t("自动接收", "Auto"))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.online)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.online.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        if let work {
                            HStack(spacing: 6) {
                                ProgressView(value: work.fraction).progressViewStyle(.linear).tint(Color.brand)
                                Text("\(Int(work.fraction * 100))%").font(.system(size: 10)).monospacedDigit().foregroundStyle(Color.brand)
                            }
                        } else if let filename = pending {
                            Text(l10n.t("等待对方接受 · \(filename)", "Waiting · \(filename)"))
                                .font(.system(size: 11)).foregroundStyle(Color.amber)
                                .lineLimit(1).truncationMode(.middle)
                        } else if hub.submitting?.peer == device.id {
                            Text(l10n.t("正在请求…", "Requesting…")).font(.system(size: 11)).foregroundStyle(Color.secondary)
                        } else if targeted {
                            Text(l10n.t("松开立即发送", "Drop to send")).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.brand)
                        } else {
                            let status = device.expired ? l10n.t("授权已到期", "Expired") : online ? l10n.t("局域网在线", "Online") : l10n.t("离线", "Offline")
                            let sub = (!device.nickname.isEmpty && device.nickname != device.name)
                                ? "\(status) · " + l10n.t("原名：\(device.name)", "Orig: \(device.name)")
                                : status
                            Text(sub)
                                .font(.system(size: 11)).foregroundStyle(Color.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hub.title(device))
            .accessibilityHint("传输文件")

            if online && (hovering || targeted || hasPendingDrop) && work == nil {
                Button(hasPendingDrop ? l10n.t("轻点发送", "Send Here") : l10n.t("发送", "Send")) { hub.pickAndSend(device) }
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(Color.brand.opacity(hasPendingDrop ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(Color.brand)
                    .buttonStyle(.plain)
            }

            Button(action: onDetail) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设备详情 · \(hub.title(device))")
            .help("设备详情")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(targeted ? Color.mist : hasPendingDrop ? Color.brand.opacity(0.06) : hovering ? Color.primary.opacity(0.04) : Color.clear)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(targeted ? Color.brand : Color.clear, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                .padding(2)
                .allowsHitTesting(false)
        )
        .opacity(online ? 1 : 0.62)
        .onHover { hovering = $0 }
        .dropDestination(for: URL.self) { urls, _ in hub.sendImmediately(urls, to: device) }
            isTargeted: { targeted = $0 }
    }
}

struct FileRow: View {
    let name: String
    let note: String
    var compact = false
    private var kind: (String, Color) {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "mov", "mp4", "webm", "mkv", "m4v": return ("play.fill", .brand)
        case "zip", "7z", "rar", "tar", "gz": return ("archivebox.fill", .amber)
        case "jpg", "jpeg", "png", "heic", "gif", "webp": return ("photo.fill", .online)
        case "apk", "ipa": return ("shippingbox.fill", .amber)
        default: return ("doc.fill", .brand)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            let iconSize: CGFloat = compact ? 28 : 34
            Image(systemName: kind.0)
                .font(.system(size: compact ? 12 : 14, weight: .medium))
                .foregroundStyle(kind.1)
                .frame(width: iconSize, height: iconSize)
                .background(kind.1.opacity(0.12), in: RoundedRectangle(cornerRadius: compact ? 7 : 8.5, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: compact ? 12 : 13, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1).truncationMode(.middle).help(name)
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1).truncationMode(.middle).help(note)
            }
            Spacer(minLength: 0)
        }
    }
}

struct RecordRow: View {
    @ObservedObject var hub: Hub
    let entry: Entry
    var compact = false
    @State private var hovering = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 8) {
            FileRow(name: entry.name, note: entry.note + " · "
                + entry.date.formatted(date: .omitted, time: .shortened), compact: compact)
            if let path = entry.path {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Text("Finder")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain).foregroundStyle(Color.brand)
                .opacity(hovering || !compact ? 1 : 0.7)
                .help("在 Finder 中显示")
            } else if let retry = entry.retry {
                Button("重发") {
                    if compact { dismiss() }
                    hub.prepare(retry.file, for: retry.peer)
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.plain).foregroundStyle(Color.brand)
            }
        }
        .padding(.horizontal, compact ? 10 : 0)
        .padding(.vertical, compact ? 7 : 0)
        .background(compact && hovering ? Color.primary.opacity(0.04) : Color.clear)
        .onHover { hovering = $0 }
    }
}
