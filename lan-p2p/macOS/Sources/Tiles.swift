import SwiftUI

struct Presence: View {
    let device: Device
    let online: Bool
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(online ? Color(rgb:0x16af79) : Color(rgb:0xadb6b3)).frame(width:7,height:7)
            Text(device.expired ? "授权已到期" : online ? "在线" : "离线")
                .font(.system(size:12))
        }
        .foregroundStyle(online ? Color(rgb:0x337263) : Color.muted)
    }
}

struct Tile: View {
    @ObservedObject var hub: Hub
    let device: Device
    @State private var hovering = false
    @State private var targeted = false
    private var online: Bool { hub.isOnline(device) }
    private var work: Job? { hub.job(device) }
    private var pending: String? {
        device.pending ?? hub.outgoing[device.id]?.file.lastPathComponent
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { hub.select(device) } label: {
                VStack(spacing:0) {
                    Phone(tone:device.tintIndex)
                        .saturation(online ? 1 : 0.22).opacity(online ? 1 : 0.66)
                    Text(hub.title(device)).font(.system(size:15,weight:.semibold))
                        .foregroundStyle(online ? Color.ink : Color.muted)
                        .lineLimit(1).truncationMode(.middle).padding(.top,11)
                    if let work {
                        HStack(spacing:6) {
                            Text(work.sending ? "发送" : "接收")
                            ProgressView(value:work.fraction).progressViewStyle(.linear)
                            Text("\(Int(work.fraction*100))%").monospacedDigit()
                        }
                        .font(.caption).foregroundStyle(Color.brand).padding(.horizontal,10)
                        .padding(.top,7)
                    } else if let filename = pending {
                        Label("等待对方接受",systemImage:"clock")
                            .font(.system(size:12)).foregroundStyle(Color.amber)
                            .padding(.top,5).help(filename)
                    } else if hub.submitting?.peer == device.id {
                        Text("正在请求…").font(.caption).foregroundStyle(Color.muted).padding(.top,5)
                    } else {
                        Presence(device:device,online:online).padding(.top,5)
                    }
                }
                .padding(.horizontal,12)
                .frame(maxWidth:.infinity,minHeight:171,maxHeight:171)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hub.title(device))
            .accessibilityHint("传输文件")
            Button { hub.panel = .details(device.id) } label: {
                Image(systemName:"ellipsis").font(.system(size:15,weight:.semibold))
                    .frame(width:32,height:32).contentShape(Circle())
            }
            .padding(.top,7).padding(.trailing,8)
            .buttonStyle(.plain).foregroundStyle(Color.muted)
            .accessibilityLabel("设备详情 · \(hub.title(device))")
            .help("设备详情")
        }
        .background(targeted ? Color.mist : hovering ? Color(rgb:0xf3fbf7) : Color.white)
        .clipShape(RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(
            (hovering || targeted) ? Color(rgb:0x68b09c) : Color.subtle,
            lineWidth: targeted ? 2 : hovering ? 1.4 : 1).allowsHitTesting(false))
        .shadow(color:.black.opacity(0.02),radius:3,y:2)
        .onHover { hovering = $0 }
        .dropDestination(for:URL.self) { urls, _ in hub.drop(device, urls) }
            isTargeted: { targeted = $0 }
    }
}

struct FileRow: View {
    let name: String
    let note: String
    private var kind: (String, Color) {
        switch URL(fileURLWithPath:name).pathExtension.lowercased() {
        case "mov", "mp4", "webm", "mkv", "m4v": return ("play.fill", .brand)
        case "zip", "7z", "rar", "tar", "gz": return ("archivebox.fill", .amber)
        case "jpg", "jpeg", "png", "heic", "gif", "webp": return ("photo.fill", .blue)
        case "apk", "ipa": return ("square.grid.2x2.fill", .brand)
        default: return ("doc.fill", .indigo)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName:kind.0).font(.system(size:18,weight:.medium))
                .foregroundStyle(kind.1).frame(width:42,height:42)
                .background(kind.1.opacity(0.10), in: RoundedRectangle(cornerRadius:10))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(name).font(.system(size:14,weight:.medium)).foregroundStyle(Color.ink)
                    .lineLimit(1).truncationMode(.middle).help(name)
                Text(note).font(.system(size:12)).foregroundStyle(Color.muted)
                    .lineLimit(2).truncationMode(.middle).help(note)
            }
            Spacer(minLength:0)
        }
    }
}

struct RecordRow: View {
    @ObservedObject var hub: Hub
    let entry: Entry
    var compact = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            FileRow(name:entry.name, note:entry.note + " · "
                + entry.date.formatted(date:.omitted,time:.shortened))
            if let path = entry.path {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)])
                } label: {
                    if compact { Image(systemName:"folder") }
                    else { Label("在 Finder 中显示",systemImage:"folder") }
                }
                .buttonStyle(.plain).foregroundStyle(Color.brand)
                .help("在 Finder 中显示")
            } else if let retry = entry.retry {
                Button("重新发送") {
                    if compact { dismiss() }
                    hub.prepare(retry.file, for:retry.peer)
                }.buttonStyle(.plain).foregroundStyle(Color.brand)
            }
        }
    }
}

struct History: View {
    @ObservedObject var hub: Hub

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("本次传输记录").font(.headline)
            if hub.entries.isEmpty {
                Text("暂无记录").foregroundStyle(Color.muted).frame(height:52)
            } else {
                ScrollView {
                    LazyVStack(spacing:12) {
                        ForEach(hub.entries) { entry in
                            RecordRow(hub:hub,entry:entry,compact:true)
                        }
                    }
                }.frame(height:min(300,CGFloat(hub.entries.count)*62))
            }
        }.padding(18).frame(width:380,alignment:.leading)
    }
}
