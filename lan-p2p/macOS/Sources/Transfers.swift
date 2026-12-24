import AppKit
import SwiftUI
import ServiceManagement

struct RequestRow: View {
    @ObservedObject var hub: Hub
    let request: Incoming
    var compact = false

    private var remaining: Int {
        max(0, min(60, Int(ceil(request.deadline.timeIntervalSince(hub.now)))))
    }

    private var actions: some View {
        HStack(spacing:9) {
            Button("拒绝") { hub.decide(request,accept:false) }
                .buttonStyle(ActionStyle(prominent:!compact))
            Button("接受") { hub.decide(request,accept:true) }
                .buttonStyle(ActionStyle(primary:true,prominent:!compact))
                .disabled(remaining == 0)
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack(spacing:10) {
                FileRow(name:request.name,
                        note:"来自 \(hub.title(for:request.peer)) · \(fileSize(request.size)) · \(remaining) 秒")
                if compact {
                    if hub.requests.count > 1 {
                        Button("另有 \(hub.requests.count - 1) 项") { hub.showingTransfers = true }
                            .buttonStyle(.link)
                    }
                    actions
                }
            }
            if !compact { actions }
        }
    }
}

private struct ActiveRow: View {
    @ObservedObject var hub: Hub
    let job: Job
    private var direction: String { job.sending ? "发给" : "来自" }
    private var isCancelling: Bool { hub.cancelling.contains(job.id) }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                FileRow(name:job.name, note:"\(direction) \(hub.title(for:job.peer))")
                Button(isCancelling ? "正在取消…" : "取消") { hub.abort(job) }
                    .buttonStyle(.plain).foregroundStyle(Color.brand).disabled(isCancelling)
                    .accessibilityLabel("取消传输 \(job.name)")
            }
            ProgressView(value:job.fraction).progressViewStyle(.linear).tint(Color.brand)
            HStack(spacing:7) {
                Text(job.done == job.total ? "正在确认" : "\(Int(job.fraction * 100))%")
                    .foregroundStyle(Color.brand)
                Text("\(fileSize(job.done)) / \(fileSize(job.total))")
                Spacer()
                Text(job.speed)
            }.font(.system(size:11)).monospacedDigit().foregroundStyle(Color.muted)
        }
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
            FileRow(name:name, note:"发给 \(hub.title(device))\(bytes)")
            Button("取消发送") { hub.cancel(device) }
                .buttonStyle(.plain).foregroundStyle(Color.brand)
                .disabled(hub.submitting?.peer == device.id)
        }
    }
}

struct TransferCenter: View {
    @ObservedObject var hub: Hub
    private var active: [Job] { hub.jobs.values.sorted { $0.id < $1.id } }
    private var height: CGFloat {
        let rows = hub.requests.count * 147 + hub.jobs.count * 131 + hub.queued.count * 90
        return min(380, CGFloat(rows + 20))
    }

    private func heading(_ value:String) -> some View {
        Text(value).font(.system(size:12,weight:.semibold)).foregroundStyle(Color.muted)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Text("传输列表").font(.system(size:17,weight:.semibold))
                if hub.transferCount > 0 {
                    Text("\(hub.transferCount)").font(.system(size:13,weight:.medium))
                        .foregroundStyle(Color.brand).padding(.horizontal,7).padding(.vertical,2)
                        .background(Color.mist,in:Capsule())
                }
                Spacer()
                PresenceIndicator(hub:hub)
            }
            if let warning = hub.notificationIssue {
                HStack {
                    Text(warning).foregroundStyle(Color.amber)
                        .fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:1)
                    Button("通知设置") {
                        if let url = URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.link)
                }.font(.caption)
            }
            if hub.transferCount == 0 {
                HStack { Spacer(); Text("暂无进行中的传输").foregroundStyle(Color.muted); Spacer() }
                    .frame(height:46)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if !hub.requests.isEmpty {
                            heading("待接收")
                            ForEach(hub.requests, id:\.receiptID) { item in
                                RequestRow(hub:hub,request:item)
                                Divider()
                            }
                        }
                        if !hub.jobs.isEmpty {
                            heading("传输中")
                            ForEach(active) { job in
                                ActiveRow(hub:hub,job:job)
                                Divider()
                            }
                        }
                        if !hub.queued.isEmpty {
                            heading("等待对方接受")
                            ForEach(hub.queued) { device in
                                WaitingRow(hub:hub,device:device)
                            }
                        }
                    }.padding(.trailing,6)
                }.frame(height:height)
            }
        }.padding(18)
            .foregroundStyle(Color.ink).background(Color.white).tint(Color.brand)
    }
}

private struct PresenceIndicator: View {
    @ObservedObject var hub: Hub

    var body: some View {
        HStack(spacing:5) {
            Circle().fill(hub.listening ? Color.brand : Color.amber).frame(width:7,height:7)
            Text(hub.listening ? "接收已就绪" : "接收未启动").font(.caption).foregroundStyle(Color.muted)
        }.help(hub.serverError ?? hub.address)
    }
}

struct TransferTray: View {
    @ObservedObject var hub: Hub
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            TransferCenter(hub:hub)
            if let file = hub.entries.first(where: { $0.path != nil }) {
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    Text("最近收到").font(.caption).foregroundStyle(Color.muted)
                    RecordRow(hub:hub,entry:file,compact:true)
                }.padding(.horizontal,18).padding(.vertical,12)
            }
            Divider()
            LoginItemToggle().padding(.horizontal,18).padding(.vertical,10)
            Divider()
            HStack(spacing:10) {
                Button { hub.openInbox() } label: { Label("今日文件夹",systemImage:"folder") }
                    .buttonStyle(ActionStyle()).help(hub.today.path)
                Button("打开主窗口") {
                    openWindow(id:"main")
                    NSApp.activate(ignoringOtherApps:true)
                }.buttonStyle(ActionStyle())
                Spacer()
                Button("退出") { NSApp.terminate(nil) }.buttonStyle(.plain)
                    .foregroundStyle(Color.muted).help("退出后停止接收")
            }.padding(.horizontal,18).padding(.vertical,12)
        }
        .frame(width:400)
        .foregroundStyle(Color.ink).background(Color.canvas)
        .preferredColorScheme(.light)
    }
}

private struct LoginItemToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var issue: String?

    private func update(_ enabled: Bool) {
        issue = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            issue = "无法更新登录项。请确认应用已签名，并尝试从「应用程序」目录打开。"
        }
        status = SMAppService.mainApp.status
    }

    var body: some View {
        VStack(alignment:.leading, spacing:6) {
            HStack {
                Text("登录时启动").font(.system(size:13))
                Spacer()
                if status == .requiresApproval {
                    Button("前往系统设置允许") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link).font(.caption)
                }
                Toggle("登录时启动", isOn:Binding(get:{
                    status == .enabled || status == .requiresApproval
                },set:update)).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if let issue, status != .requiresApproval {
                Text(issue).font(.caption).foregroundStyle(Color.amber)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
        .onAppear { status = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
    }
}
