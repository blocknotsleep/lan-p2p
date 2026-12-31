import AppKit
import SwiftUI
import ServiceManagement

struct RequestRow: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let request: Incoming

    private var remaining: Int {
        max(0, min(60, Int(ceil(request.deadline.timeIntervalSince(hub.now)))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            let folderSuffix = request.folder.map { " · 分组：\($0)" } ?? ""
            FileRow(name: request.name,
                    note: "来自 \(hub.title(for: request.peer)) · \(fileSize(request.size))\(folderSuffix) · \(remaining)s",
                    compact: true)
            HStack(spacing: 7) {
                Button(l10n.t("拒绝", "Decline")) { hub.decide(request, accept: false) }
                    .buttonStyle(ActionStyle(prominent: true))
                Button(l10n.t("接受并保存", "Accept & Save")) { hub.decide(request, accept: true) }
                    .buttonStyle(ActionStyle(primary: true, prominent: true))
                    .disabled(remaining == 0)
            }
        }
        .padding(10)
        .background(Color.mist, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.brand.opacity(0.28), lineWidth: 1))
    }
}

private struct ActiveRow: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let job: Job
    private var batch: OutboundBatchProgress? {
        guard job.sending, let b = hub.outboundBatches[job.peer], b.totalCount > 1 else { return nil }
        return b
    }
    private var direction: String { job.sending ? "正在发送 · 发给" : "正在接收 · 来自" }
    private var isCancelling: Bool { hub.cancelling.contains(job.id) }
    private var overallDone: UInt64 { (batch?.completedBytes ?? 0) + job.done }
    private var overallTotal: UInt64 {
        guard let batch else { return job.total }
        return max(batch.totalBytes, overallDone)
    }
    private var overallFraction: Double {
        overallTotal == 0 ? 1 : min(1, Double(overallDone) / Double(overallTotal))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                if let batch {
                    FileRow(name: l10n.t("正在发送 \(batch.totalCount) 个文件 · \(min(batch.completedCount + 1, batch.totalCount))/\(batch.totalCount)",
                                         "Sending \(batch.totalCount) files · \(min(batch.completedCount + 1, batch.totalCount))/\(batch.totalCount)"),
                            note: job.name, compact: true)
                } else {
                    FileRow(name: job.name, note: "\(direction) \(hub.title(for: job.peer))", compact: true)
                }
                Button(isCancelling ? "取消中…" : "取消") { hub.abort(job) }
                    .font(.system(size: 11.5)).buttonStyle(.plain).foregroundStyle(Color.secondary)
                    .disabled(isCancelling)
                    .accessibilityLabel("取消传输 \(job.name)")
            }
            ProgressView(value: overallFraction).progressViewStyle(.linear).tint(Color.brand)
            HStack(spacing: 6) {
                Text(overallDone == overallTotal ? "校验中" : "\(Int(overallFraction * 100))%")
                    .foregroundStyle(Color.brand).fontWeight(.semibold)
                Spacer()
                Text("\(job.speed) · \(fileSize(overallDone)) / \(fileSize(overallTotal))")
                    .foregroundStyle(Color.secondary)
            }.font(.system(size: 10.5)).monospacedDigit()
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
    }
}

private struct WaitingRow: View {
    @ObservedObject var hub: Hub
    let device: Device

    var body: some View {
        let local = hub.outgoing[device.id] ?? hub.submitting
        let name = device.pending ?? local?.file.lastPathComponent ?? "文件"
        let bytes = (device.pendingSize ?? local?.size).map { " · " + fileSize($0) } ?? ""
        HStack {
            FileRow(name: name, note: "等待 \(hub.title(device)) 接受\(bytes)", compact: true)
            Button("取消") { hub.cancel(device) }
                .font(.system(size: 11.5)).buttonStyle(.plain).foregroundStyle(Color.secondary)
                .disabled(hub.submitting?.peer == device.id)
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
    }
}

private struct BatchRequestsCard: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    @State private var expanded = false
    @State private var subfolder = ""

    private var totalBytes: UInt64 {
        hub.requests.reduce(0) { $0 + $1.size }
    }
    private var trimmedFolder: String { subfolder.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var folderValid: Bool { trimmedFolder.isEmpty || InboxLocation.validComponent(trimmedFolder) }
    private var todayLabel: String { InboxLocation.day(Date()) }

    var body: some View {
        let count = hub.requests.count
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.brand)
                    .frame(width: 28, height: 28)
                    .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("收到 \(count) 个文件", "\(count) incoming files"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Text(l10n.t("共 \(fileSize(totalBytes))", "Total \(fileSize(totalBytes))"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                Button(expanded ? l10n.t("收起", "Hide") : l10n.t("查看", "View")) {
                    withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(Color.brand)
            }

            if expanded {
                VStack(spacing: 4) {
                    ForEach(hub.requests, id: \.receiptID) { item in
                        HStack(spacing: 8) {
                            Text(item.name)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(fileSize(item.size))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("存入今日子文件夹（可选）", "Save to subfolder under today (optional)"))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondary)
                TextField(l10n.t("不填则直接存入 \(todayLabel)/", "Leave empty for \(todayLabel)/"), text: $subfolder)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 9).frame(height: 30)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(folderValid ? Color.subtle : Color.red, lineWidth: 0.8))
                if !folderValid {
                    Text(l10n.t("文件夹名不能包含 / \\ : * ? \" < > | 或 ..，且不能以 . 开头或结尾", "Invalid folder name"))
                        .font(.system(size: 10.5)).foregroundStyle(.red)
                } else {
                    let preview = trimmedFolder.isEmpty ? "\(todayLabel)/" : "\(todayLabel)/\(trimmedFolder)/"
                    Text(l10n.t("保存至：下载 / LAN P2P / \(preview)", "Path: Downloads / LAN P2P / \(preview)"))
                        .font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }

            HStack(spacing: 7) {
                Button(l10n.t("全部拒绝", "Decline All")) {
                    let snapshot = hub.requests
                    for req in snapshot { hub.decide(req, accept: false) }
                }
                .buttonStyle(ActionStyle(prominent: true))

                Button(l10n.t("全部接受 (\(count))", "Accept All (\(count))")) {
                    guard folderValid else { return }
                    let snapshot = hub.requests
                    let chosen = trimmedFolder.isEmpty ? nil : trimmedFolder
                    for req in snapshot { hub.decide(req, accept: true, folder: chosen) }
                    subfolder = ""
                }
                .buttonStyle(ActionStyle(primary: true, prominent: true))
                .disabled(!folderValid)
            }
        }
        .padding(10)
        .background(Color.mist, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.brand.opacity(0.28), lineWidth: 1))
        .onAppear {
            if subfolder.isEmpty, let senderFolder = hub.requests.compactMap(\.folder).first(where: { !$0.isEmpty }) {
                subfolder = senderFolder
            }
        }
    }
}

private struct UnifiedActiveRow: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    let jobs: [Job]

    private var totalDone: UInt64 { jobs.reduce(0) { $0 + $1.done } }
    private var totalBytes: UInt64 { jobs.reduce(0) { $0 + $1.total } }
    private var overallFraction: Double {
        totalBytes == 0 ? 1.0 : min(1.0, Double(totalDone) / Double(totalBytes))
    }
    private var allSending: Bool { jobs.allSatisfy(\.sending) }
    private var allReceiving: Bool { jobs.allSatisfy { !$0.sending } }
    private var heading: String {
        if allReceiving { return l10n.t("正在接收 \(jobs.count) 个文件", "Receiving \(jobs.count) files") }
        if allSending { return l10n.t("正在发送 \(jobs.count) 个文件", "Sending \(jobs.count) files") }
        return l10n.t("传输中 · \(jobs.count) 个文件", "Transferring \(jobs.count) files")
    }
    private var isCancellingAll: Bool { jobs.allSatisfy { hub.cancelling.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                FileRow(name: heading, note: jobs.last?.name ?? "", compact: true)
                Button(isCancellingAll ? "取消中…" : "全部取消") {
                    for job in jobs where !hub.cancelling.contains(job.id) {
                        hub.abort(job)
                    }
                }
                .font(.system(size: 11.5)).buttonStyle(.plain).foregroundStyle(Color.secondary)
                .disabled(isCancellingAll)
            }
            ProgressView(value: overallFraction).progressViewStyle(.linear).tint(Color.brand)
            HStack(spacing: 6) {
                Text(totalDone == totalBytes ? "校验中" : "\(Int(overallFraction * 100))%")
                    .foregroundStyle(Color.brand).fontWeight(.semibold)
                Spacer()
                Text("\(fileSize(totalDone)) / \(fileSize(totalBytes))")
                    .foregroundStyle(Color.secondary)
            }.font(.system(size: 10.5)).monospacedDigit()
        }
        .padding(10)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))
    }
}

/// Shared anti-jitter predicate: hide transient progress bars for tiny sub-0.5s transfers.
func shouldShowActiveJobs(_ jobs: [Job], hasBatch: Bool = false) -> Bool {
    guard !jobs.isEmpty else { return false }
    if hasBatch || jobs.count > 1 { return true }
    let totalBytes = jobs.reduce(UInt64(0)) { $0 + $1.total }
    if totalBytes >= 10 * 1024 * 1024 { return true }
    let earliest = jobs.map(\.started).min() ?? ProcessInfo.processInfo.systemUptime
    return ProcessInfo.processInfo.systemUptime - earliest >= 0.5
}

/// Inline active transfers & incoming requests rendered directly inside the popover.
struct InlineTransfers: View {
    @ObservedObject var hub: Hub
    private var active: [Job] { hub.jobs.values.sorted { $0.id < $1.id } }
    private var hasBatch: Bool { hub.outboundBatches.values.contains { $0.totalCount > 1 } }
    private var showActive: Bool { shouldShowActiveJobs(active, hasBatch: hasBatch) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hub.requests.count > 1 {
                BatchRequestsCard(hub: hub)
            } else if let single = hub.requests.first {
                RequestRow(hub: hub, request: single)
            }
            if showActive {
                if active.count > 1 {
                    UnifiedActiveRow(hub: hub, jobs: active)
                } else if let single = active.first {
                    ActiveRow(hub: hub, job: single)
                }
            }
            ForEach(hub.queued) { device in
                WaitingRow(hub: hub, device: device)
            }
        }
    }
}

struct TransferTray: View {
    @ObservedObject var hub: Hub

    var body: some View {
        Dashboard(hub: hub)
    }
}

struct LoginItemToggle: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var status = SMAppService.mainApp.status
    @State private var issue: String?

    private func update(_ enabled: Bool) {
        issue = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            issue = "无法更新登录项，请确认应用已安装到「应用程序」目录。"
        }
        status = SMAppService.mainApp.status
    }

    var body: some View {
        HStack(spacing: 6) {
            Toggle(l10n.t("登录时启动", "Launch at Login"), isOn: Binding(get: {
                status == .enabled || status == .requiresApproval
            }, set: update))
            .toggleStyle(.checkbox)
            .font(.system(size: 11.5))
            .foregroundStyle(Color.secondary)
            if status == .requiresApproval {
                Button("前往允许") { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.link).font(.system(size: 11))
            }
        }
        .help(issue ?? "登录 macOS 时自动在菜单栏启动接收")
        .onAppear { status = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }
}
