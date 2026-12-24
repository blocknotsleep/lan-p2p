import SwiftUI

private struct Heading: View {
    let title: String
    let close: () -> Void

    var body: some View {
        HStack {
            Text(title).font(.system(size:18,weight:.semibold))
            Spacer()
            Button(action:close) {
                Image(systemName:"xmark").font(.system(size:12,weight:.medium))
                    .frame(width:27,height:27).background(Color.canvas,in:Circle())
            }
            .foregroundStyle(Color.muted).buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭")
        }
    }
}

private struct Profile: View {
    @ObservedObject var hub: Hub
    let device: Device

    var body: some View {
        HStack(spacing:16) {
            Phone(tone:device.tintIndex).scaleEffect(0.79).frame(width:44,height:60)
            VStack(alignment:.leading,spacing:5) {
                Text(hub.title(device)).font(.system(size:16,weight:.semibold))
                    .lineLimit(2).truncationMode(.middle)
                Presence(device:device,online:hub.isOnline(device))
            }
            Spacer(minLength:0)
        }
    }
}

private struct Summary: View {
    let name: String
    let size: UInt64

    var body: some View {
        FileRow(name:name,note:fileSize(size))
            .padding(12).background(Color.canvas,in:RoundedRectangle(cornerRadius:13))
    }
}

struct DetailsPanel: View {
    @ObservedObject var hub: Hub
    let device: Device
    @State private var nickname: String
    @State private var autoAccept: Bool
    @State private var revoking = false

    init(hub:Hub,device:Device) {
        self.hub = hub
        self.device = device
        self._nickname = State(initialValue:device.nickname)
        self._autoAccept = State(initialValue:device.autoAccept)
    }

    private var alias: String { nickname.trimmingCharacters(in:.whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            Heading(title:"设备详情") { hub.panel = nil }
            Profile(hub:hub,device:device)
            VStack(alignment:.leading,spacing:7) {
                Text("设备备注").fontWeight(.medium)
                TextField(device.name,text:$nickname).textFieldStyle(.plain)
                    .padding(11).background(Color.canvas,in:RoundedRectangle(cornerRadius:9))
                    .accessibilityLabel("设备备注")
            }
            VStack(alignment:.leading,spacing:8) {
                Text("接收权限").fontWeight(.medium)
                HStack(spacing:4) {
                    option(false, "点按接受")
                    option(true, "完全接受")
                }.padding(4).background(Color.canvas,in:RoundedRectangle(cornerRadius:12))
                Text(autoAccept ? "自动保存这台设备发来的文件，不会自动打开。" : "这台设备发来文件时，点「接受」才开始传输。")
                    .font(.system(size:12)).foregroundStyle(Color.muted).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("ID  \(device.shortID)").monospaced().textSelection(.enabled)
                    Text("有效期至 " + Date(timeIntervalSince1970: device.expires)
                        .formatted(date:.abbreviated,time:.omitted))
                }.font(.system(size:11)).foregroundStyle(Color.muted)
                Spacer()
                Button("移除设备",role:.destructive) { revoking = true }
                    .buttonStyle(.plain).foregroundStyle(.red)
            }
            HStack(spacing:10) {
                Button("取消") { hub.panel = nil }.buttonStyle(ActionStyle(prominent:true))
                Button("保存") { hub.preferences(device,nickname:alias,autoAccept:autoAccept) }
                    .buttonStyle(ActionStyle(primary:true,prominent:true))
                    .disabled(!hub.listening || device.expired || alias.utf8.count > 128)
            }
            if alias.utf8.count > 128 {
                Text("设备备注过长，请缩短后再保存。").font(.caption).foregroundStyle(.red)
            } else if device.expired {
                Text("请重新配对后修改设备详情。").font(.caption).foregroundStyle(Color.muted)
            }
        }.padding(22).frame(width:382)
        .alert("移除设备？",isPresented:$revoking) {
            Button("取消",role:.cancel) {}
            Button("移除",role:.destructive) { hub.remove(device) }
        } message: {
            Text("将撤销 \(hub.title(device)) 的授权并清除待收任务。再次使用需重新配对。")
        }
    }

    private func option(_ value:Bool, _ text:String) -> some View {
        let selected = autoAccept == value
        return Button { autoAccept = value } label: {
            HStack(spacing:6) {
                if selected { Image(systemName:"checkmark").fontWeight(.semibold) }
                Text(text).fontWeight(.medium)
            }
            .foregroundStyle(selected ? Color.brand : Color.ink)
            .frame(maxWidth:.infinity).frame(height:34)
            .background(selected ? Color.white : .clear,in:RoundedRectangle(cornerRadius:9))
            .shadow(color:selected ? .black.opacity(0.06) : .clear,radius:2,y:1)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SendPanel: View {
    @ObservedObject var hub: Hub
    let device: Device

    var body: some View {
        VStack(spacing:12) {
            HStack {
                Spacer()
                Button { hub.panel = nil } label: {
                    Image(systemName:"xmark").font(.system(size:12,weight:.medium))
                        .frame(width:27,height:27).background(Color.canvas,in:Circle())
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("关闭")
            }
            Phone(tone:device.tintIndex).padding(.top,-24)
            Text(hub.title(device)).font(.system(size:20,weight:.semibold))
            if let job = hub.job(device) {
                Text(job.sending ? "正在发送" : "正在接收").foregroundStyle(Color.muted)
                ProgressView(value:job.fraction).progressViewStyle(.linear)
                Text("\(fileSize(job.done)) / \(fileSize(job.total))").font(.caption).monospacedDigit()
                Button(hub.cancelling.contains(job.id) ? "正在取消…" : "取消传输") { hub.abort(job) }
                    .buttonStyle(ActionStyle(prominent:true)).disabled(hub.cancelling.contains(job.id))
            } else if let pending = device.pending ?? hub.outgoing[device.id]?.file.lastPathComponent {
                Text("等待对方接受").foregroundStyle(Color.amber)
                let size = device.pendingSize ?? hub.outgoing[device.id]?.size
                FileRow(name:pending, note:size.map(fileSize) ?? "等待接收")
                    .padding(12).background(Color.canvas,in:RoundedRectangle(cornerRadius:13))
                Button("取消发送") { hub.cancel(device); hub.panel = nil }
                    .buttonStyle(ActionStyle(prominent:true))
            } else if hub.isOnline(device) {
                Presence(device:device,online:true)
                Button { hub.choose(device) } label: {
                    Label("传输文件",systemImage:"paperplane.fill")
                }.buttonStyle(ActionStyle(primary:true,prominent:true)).disabled(!hub.canSend(device))
                    .padding(.top,7)
            } else {
                Text(device.expired ? "授权已到期，请重新配对。" : "设备离线，请在对方设备上打开局域互传。")
                    .foregroundStyle(Color.muted)
                Button(device.expired ? "重新配对" : "知道了") {
                    hub.panel = nil
                    if device.expired { hub.add() }
                }.buttonStyle(ActionStyle(prominent:true))
            }
        }.padding(22).frame(width:370)
    }
}

struct ConfirmPanel: View {
    @ObservedObject var hub: Hub
    let device: Device
    let request: Outbound

    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Heading(title:"发送文件？") { hub.panel = nil }
            Profile(hub:hub,device:device)
            Summary(name:request.file.lastPathComponent,size:request.size)
            if !hub.canSend(device) {
                Text("设备暂不可用，恢复在线后可继续发送。").font(.caption).foregroundStyle(Color.amber)
            }
            HStack(spacing:10) {
                Button("取消") { hub.panel = nil }.buttonStyle(ActionStyle(prominent:true))
                Button { hub.send(request) } label: {
                    Label("确认发送",systemImage:"paperplane.fill")
                }.buttonStyle(ActionStyle(primary:true,prominent:true)).disabled(!hub.canSend(device))
            }
        }.padding(22).frame(width:370)
    }
}
