import SwiftUI

struct Dashboard: View {
    @ObservedObject var hub: Hub
    @State private var showHistory = false

    var body: some View {
        ZStack {
            VStack(spacing:0) {
                header
                Divider()
                if let reason = hub.serverError {
                    HStack {
                        Label(reason,systemImage:"exclamationmark.triangle.fill").lineLimit(2)
                        Spacer()
                        Button("重试") { hub.refresh() }
                    }.padding(.horizontal,26).padding(.vertical,10).background(.orange.opacity(0.14))
                }
                if let request = hub.requests.first {
                    RequestRow(hub:hub, request:request, compact:true)
                        .padding(.horizontal,24).padding(.vertical,11).background(Color.mist)
                }
                if hub.devices.isEmpty {
                    empty.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    devices
                    recent
                }
            }
            .disabled(hub.presenting).allowsHitTesting(!hub.presenting)
            .accessibilityHidden(hub.presenting)
            if hub.showPair {
                Overlay(close:hub.dismiss) { Pairing(hub:hub) }
            } else if let panel = hub.panel, let device = hub.device(panel.peer) {
                Overlay(close:{ hub.panel = nil }) {
                    switch panel {
                    case .details: DetailsPanel(hub:hub,device:device).id(device.id)
                    case .send: SendPanel(hub:hub,device:device)
                    case .confirm(let request): ConfirmPanel(hub:hub,device:device,request:request)
                    }
                }
            }
        }
        .frame(minWidth:700,minHeight:548)
        .background(Color.canvas)
        .foregroundStyle(Color.ink)
        .tint(Color.brand)
        .ignoresSafeArea(edges:.top)
        .preferredColorScheme(.light)
        .overlay(alignment:.bottom) {
            if let notice = hub.notice, !hub.presenting {
                Text(notice).font(.system(size:13,weight:.medium)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal,17).padding(.vertical,11)
                    .background(Color.ink,in:RoundedRectangle(cornerRadius:11))
                    .shadow(color:.black.opacity(0.14),radius:6,y:3)
                    .padding(.horizontal,30).padding(.bottom,hub.devices.isEmpty ? 24 : 141)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of:hub.presenting) { active in
            if active { showHistory = false; hub.showingTransfers = false }
        }
        .alert("操作未完成",isPresented:Binding(get:{hub.error != nil}, set:{if !$0 { hub.error = nil }})) {
            Button("知道了") { hub.error = nil }
        } message: { Text(hub.error ?? "") }
    }

    private var header: some View {
        HStack(spacing:13) {
            Mark()
            Text("局域互传").font(.system(size:16,weight:.semibold))
            Menu {
                Text(hub.discoveryStatus)
                ForEach(hub.interfaces) { net in
                    Button { hub.refresh(net) } label: {
                        if hub.interface == net { Label("\(net.ip) · \(net.name)", systemImage:"checkmark") }
                        else { Text("\(net.ip) · \(net.name)") }
                    }
                }
                Divider()
                Button("刷新网络与设备") { hub.refresh() }
            } label: {
                Image(systemName:hub.listening ? "wifi" : "wifi.slash")
                    .foregroundStyle(hub.listening ? Color.muted : Color.amber)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("接收地址与网络")
                .help("\(hub.address) · \(hub.discoveryStatus)")
            Spacer()
            Button { hub.showingTransfers.toggle() } label: {
                HStack(spacing:5) {
                    Image(systemName:"arrow.down.circle")
                    Text(hub.transferCount == 0 ? "传输列表" : "传输列表 · \(hub.transferCount)")
                }
            }.buttonStyle(ActionStyle(primary:hub.transferCount > 0))
                .popover(isPresented:$hub.showingTransfers,arrowEdge:.bottom) {
                    TransferCenter(hub:hub)
                        .frame(width:410).preferredColorScheme(.light)
                }
            Button { showHistory.toggle() } label: {
                Image(systemName:"clock.arrow.circlepath").font(.system(size:15))
                    .frame(width:30,height:32).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.muted).help("本次传输记录")
                .accessibilityLabel("本次传输记录")
                .popover(isPresented:$showHistory,arrowEdge:.bottom) { History(hub:hub) }
            Button { hub.openInbox() } label: {
                Label("今日文件夹",systemImage:"folder")
            }.buttonStyle(ActionStyle()).help(hub.today.path)
            if !hub.devices.isEmpty { addButton }
        }
        .padding(.leading,88).padding(.trailing,23).frame(height:64)
        .background(Color.white)
    }

    private var addButton: some View {
        Button { hub.add() } label: { Label("添加设备",systemImage:"plus") }
            .buttonStyle(ActionStyle(primary:true)).disabled(!hub.listening)
    }

    private var empty: some View {
        VStack(spacing:13) {
            DeviceArt().padding(.bottom,12)
            Text("连接你的第一台设备").font(.system(size:21,weight:.semibold))
            Text("扫码或输入配对码，直接在手机和 Mac 之间传文件。").foregroundStyle(Color.muted)
            addButton.padding(.top,5)
        }.padding(.vertical,22)
    }

    private var devices: some View {
        VStack(spacing:0) {
            HStack(alignment:.center,spacing:10) {
                Text("我的设备").font(.system(size:23,weight:.semibold))
                Text("\(hub.onlineCount) 台在线").font(.system(size:13)).foregroundStyle(Color.muted)
                Spacer()
                Picker("筛选",selection:$hub.onlineOnly) {
                    Text("全部").tag(false)
                    Text("在线").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:122)
            }.padding(.horizontal,25).padding(.top,20).padding(.bottom,15)
            if hub.visible.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:"wifi.slash").font(.largeTitle).foregroundStyle(Color.muted)
                    Text("暂无在线设备").font(.headline)
                    Text("在同一局域网内打开手机上的局域互传。").foregroundStyle(Color.muted)
                    Button("显示全部设备") { hub.onlineOnly = false }.buttonStyle(.link)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:202, maximum:318),spacing:13)],
                              alignment:.leading,spacing:13) {
                        ForEach(hub.visible) { d in Tile(hub:hub,device:d) }
                    }.padding(.horizontal,25).padding(.vertical,2)
                }
            }
        }
    }

    private var recent: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("最近传输").font(.system(size:15,weight:.semibold))
                Spacer()
                Button { showHistory = true } label: {
                    HStack(spacing:4) {
                        Text("全部记录")
                        Image(systemName:"chevron.right").font(.caption)
                    }
                }.buttonStyle(.plain).font(.system(size:12))
                    .foregroundStyle(Color.muted).disabled(hub.entries.isEmpty)
            }
            Group {
                if let entry = hub.entries.first {
                    RecordRow(hub:hub,entry:entry)
                } else {
                    Label("点击在线设备发送，或把文件拖到设备卡片上",systemImage:"arrow.up.doc")
                        .font(.system(size:13)).foregroundStyle(Color.muted)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }
            }.padding(.horizontal,14).frame(minHeight:66)
                .background(Color.white,in: RoundedRectangle(cornerRadius:13))
                .overlay(RoundedRectangle(cornerRadius:13).stroke(Color.subtle))
        }.padding(.horizontal,25).padding(.top,16).padding(.bottom,21)
    }
}

private struct Overlay<Content: View>: View {
    let close: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Color.ink.opacity(0.30).ignoresSafeArea().onTapGesture { close?() }
            content()
                .background(Color.white,in: RoundedRectangle(cornerRadius:20,style:.continuous))
                .shadow(color:Color.ink.opacity(0.16),radius:26,y:12)
        }
    }
}
