import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

struct Pairing: View {
    @ObservedObject var hub: Hub
    @State private var copied = false

    private var seconds: Int {
        guard let invitation = hub.invitation else { return 0 }
        return max(0, min(120, Int(ceil(invitation.deadline.timeIntervalSince(hub.now)))))
    }

    private func qr(_ string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let data = filter.outputImage else { return nil }
        return CIContext().createCGImage(data, from: data.extent)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack {
                Text("添加设备").font(.system(size:21,weight:.semibold))
                Spacer()
                Button { hub.dismiss() } label: {
                    Image(systemName:"xmark.circle.fill").font(.system(size:20)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            Text("在同一局域网内打开手机上的「局域互传」，任选一种方式配对。")
                .foregroundStyle(.secondary).padding(.top,-12)
            if let info = hub.invitation, seconds > 0 {
                HStack(spacing:28) {
                    VStack(spacing:12) {
                        if let image = qr(info.token) {
                            Image(decorative:image,scale:1).interpolation(.none).resizable()
                                .frame(width:164,height:164).padding(15).background(.white)
                                .clipShape(RoundedRectangle(cornerRadius:12))
                                .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.subtle))
                        }
                        Label("扫码配对",systemImage:"qrcode.viewfinder").font(.headline)
                    }
                    Divider().frame(height:190)
                    VStack(alignment:.leading,spacing:9) {
                        Label("输入配对码",systemImage:"number.square").font(.headline)
                        Text("电脑地址").font(.caption).foregroundStyle(.secondary).padding(.top,10)
                        Text(hub.address).font(.system(size:15,weight:.medium,design:.monospaced))
                            .textSelection(.enabled)
                        Text("8 位配对码").font(.caption).foregroundStyle(.secondary).padding(.top,8)
                        Text("\(info.code.prefix(4)) \(info.code.suffix(4))")
                            .font(.system(size:33,weight:.bold,design:.monospaced))
                            .tracking(1.3).textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(info.token,forType:.string)
                            copied = true
                        } label: {
                            Label(copied ? "已复制完整邀请" : "复制完整邀请",systemImage:copied ? "checkmark" : "doc.on.doc")
                        }.buttonStyle(.link).disabled(hub.isPreview)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:230)
            } else {
                VStack(spacing:14) {
                    if hub.invitation == nil {
                        ProgressView().controlSize(.small)
                        Text("正在生成一次性邀请…")
                    } else {
                        Image(systemName:"clock.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                        Text("邀请已过期，请刷新后重试")
                    }
                }.frame(maxWidth:.infinity).frame(height:230)
            }
            Divider()
            HStack {
                Label(String(format:"%02d:%02d",seconds/60,seconds%60),systemImage:"clock")
                    .monospacedDigit().fontWeight(.medium)
                Text("仅限一台设备 · 配对后 30 天有效").foregroundStyle(.secondary)
                Spacer()
                Button { copied = false; hub.renew() } label: {
                    Label("刷新邀请",systemImage:"arrow.clockwise")
                }.buttonStyle(ActionStyle()).disabled(hub.invitation == nil)
            }
        }.padding(28).frame(width:595)
    }
}
