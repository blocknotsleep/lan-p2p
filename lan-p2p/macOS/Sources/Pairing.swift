import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

struct Pairing: View {
    @ObservedObject var hub: Hub
    @ObservedObject private var l10n = L10n.shared
    var embedded = false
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
        VStack(spacing: 0) {
            if !embedded {
                HStack {
                    Button { hub.dismiss() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            Text(l10n.t("返回", "Back"))
                        }
                    }.buttonStyle(.plain).foregroundStyle(Color.brand).keyboardShortcut(.cancelAction)
                    Spacer()
                    Text(l10n.t("添加设备", "Add Device")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button { copied = false; hub.renew() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                    }.buttonStyle(.plain).foregroundStyle(Color.secondary).disabled(hub.invitation == nil).help("刷新邀请")
                }
                .padding(.horizontal, 12).frame(height: 44)
                Divider()
            }

            VStack(spacing: 14) {
                if embedded {
                    Text(l10n.t("配对你的第一台手机", "Pair your first phone"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(l10n.t("打开手机端「局域互传」扫一扫，30 天内免配对直传", "Scan from LAN P2P on your phone. Valid for 30 days."))
                        .font(.system(size: 12)).foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text(l10n.t("在同一局域网打开手机端「局域互传」，扫码或输码配对。", "Open LAN P2P on your phone on the same Wi-Fi to scan or enter the code."))
                        .font(.system(size: 12)).foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                }

                if let info = hub.invitation, seconds > 0 {
                    if let image = qr(info.token) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .frame(width: 148, height: 148)
                            .padding(10)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("8 位配对码 · \(String(format: "%02d:%02d", seconds / 60, seconds % 60))")
                                .font(.system(size: 11)).foregroundStyle(Color.secondary).monospacedDigit()
                            Text("\(info.code.prefix(4)) \(info.code.suffix(4))")
                                .font(.system(size: 22, weight: .bold, design: .monospaced))
                                .tracking(1.5).textSelection(.enabled)
                        }
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(info.token, forType: .string)
                            copied = true
                        } label: {
                            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }.buttonStyle(ActionStyle()).disabled(hub.isPreview)
                    }
                    .padding(11)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.subtle, lineWidth: 0.5))

                    Text("电脑地址 \(hub.address) · 仅限一台设备 · 30 天有效")
                        .font(.system(size: 11)).foregroundStyle(Color.secondary)
                        .monospacedDigit().textSelection(.enabled)
                } else {
                    VStack(spacing: 10) {
                        if hub.invitation == nil {
                            ProgressView().controlSize(.small)
                            Text("正在生成一次性邀请…").font(.system(size: 12)).foregroundStyle(Color.secondary)
                        } else {
                            Image(systemName: "clock.badge.exclamationmark").font(.title2).foregroundStyle(Color.secondary)
                            Text("邀请已过期").font(.system(size: 13, weight: .medium))
                            Button("刷新邀请") { copied = false; hub.renew() }.buttonStyle(ActionStyle(primary: true))
                        }
                    }.frame(height: 180)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, embedded ? 4 : 16)
            .padding(.bottom, 16)
            if !embedded {
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            if embedded && hub.invitation == nil && hub.listening { hub.renew() }
        }
    }
}
