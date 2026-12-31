import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable
import PhotosUI
import UserNotifications


extension View {
    func failure(_ hub: Hub, enabled: Bool = true) -> some View {
        alert("操作未完成",isPresented: Binding(get:{ enabled && hub.error != nil },set:{ if !$0 { hub.error = nil }})) {
            Button("知道了",role:.cancel) {}
        } message: { Text(hub.error ?? "请重试") }
    }
}

enum PairMethod { case choose, code, paste }

struct PairActions: View {
    @ObservedObject var hub: Hub
    let select: (PairMethod) -> Void
    @State private var scanning = false
    @State private var scannedInvite: String?

    var body: some View {
        VStack(spacing: 12) {
            Button { scanning = true } label: {
                Label("扫码配对", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).accessibilityIdentifier("pairScan")
            Button { select(.code) } label: {
                Text("输入配对码").frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).accessibilityIdentifier("pairCode")
            Button("粘贴完整邀请") { select(.paste) }
                .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("pairPaste")
            if hub.pairing { ProgressView("正在配对…") }
        }
        .controlSize(.large).disabled(hub.pairing)
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            guard let scannedInvite else { return }
            self.scannedInvite = nil
            Task { await hub.pairInvite(scannedInvite) }
        }) {
            QRScanner(onCode: { raw in
                guard scanning else { return }
                scannedInvite = raw
                scanning = false
            }, onCancel: { scanning = false })
        }
    }
}

struct Pair: View {
    @ObservedObject var hub: Hub
    @State var method: PairMethod
    @State private var address = ""
    @State private var code = ""
    @State private var invite = ""
    @FocusState private var editingCode: Bool

    private var valid: Bool {
        if method == .paste { return !invite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let digits = code.filter { !$0.isWhitespace && $0 != "-" }
        return !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            digits.count == 8 && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private func submit() {
        guard valid && !hub.pairing else { return }
        Task {
            if method == .code { await hub.pair(address: address, code: code) }
            else { await hub.pairInvite(invite) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if method == .choose {
                    ScrollView {
                        VStack(spacing: 24) {
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(Color.brand)
                                .frame(width: 56, height: 56)
                                .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            Text("在电脑上打开「局域互传」，点击「添加设备」。")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            PairActions(hub: hub) { method = $0 }
                        }.frame(maxWidth: 340).padding(24).frame(maxWidth: .infinity)
                    }
                } else {
                    Form {
                        Section {
                            if method == .code {
                                TextField("电脑地址，例如 192.168.1.8", text: $address)
                                    .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never)
                                    .autocorrectionDisabled().submitLabel(.next)
                                    .onSubmit { editingCode = true }
                                    .accessibilityIdentifier("pairAddress")
                                SecureField("8 位配对码", text: $code)
                                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                                    .focused($editingCode).onSubmit { submit() }
                                    .accessibilityIdentifier("pairDigits")
                            } else {
                                SecureField("粘贴完整邀请", text: $invite)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .submitLabel(.done).onSubmit { submit() }
                                    .accessibilityIdentifier("pairInvite")
                            }
                        } footer: {
                            Text(method == .code ? "在电脑的「添加设备」中查看地址和 8 位配对码。配对后 30 天内无需重新添加。"
                                 : "在电脑上复制完整的 lanp2p:// 邀请，再粘贴到这里。邀请仅可使用一次。")
                        }
                        Button(action: submit) {
                            HStack {
                                Spacer()
                                if hub.pairing { ProgressView() }
                                Text(hub.pairing ? "正在配对…" : "配对").bold()
                                Spacer()
                            }
                        }.disabled(!valid || hub.pairing).accessibilityIdentifier("pairSubmit")
                    }.disabled(hub.pairing)
                }
            }
            .navigationTitle(method == .choose ? "添加设备" : method == .code ? "输入配对码" : "粘贴邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { hub.sheet = nil }.disabled(hub.pairing)
                }
            }
        }.interactiveDismissDisabled(hub.pairing)
    }
}

struct Details: View {
    @ObservedObject var hub: Hub
    let device: Device
    @State private var nickname: String
    @State private var automatic: Bool
    @State private var address: String
    @State private var removing = false
    @State private var saving = false

    init(hub: Hub, device: Device) {
        self.hub = hub
        self.device = device
        _nickname = State(initialValue: device.nickname)
        _automatic = State(initialValue: device.autoAccept)
        _address = State(initialValue: device.address)
    }

    private var unavailable: Bool { device.expired || hub.denied.contains(device.id) }

    private func permission(_ allow: Bool) -> some View {
        Button { automatic = allow } label: {
            HStack {
                Text(allow ? "完全接受" : "点按接受").foregroundStyle(.primary)
                Spacer()
                if automatic == allow { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .accessibilityIdentifier(allow ? "permissionAuto" : "permissionTap")
        .accessibilityAddTraits(automatic == allow ? .isSelected : [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("设备备注") {
                    TextField(device.name, text: $nickname).accessibilityIdentifier("detailsNickname")
                }.disabled(unavailable)
                Section {
                    permission(false)
                    permission(true)
                } header: { Text("接收权限") } footer: {
                    Text(automatic ? "自动保存这台设备发来的文件，不自动打开。"
                         : "收到这台设备的请求时，可通过通知或传输列表选择接受或拒绝。")
                }.disabled(unavailable)
                Section("连接") {
                    TextField("电脑地址", text: $address).keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .accessibilityIdentifier("detailsAddress").disabled(unavailable)
                    LabeledContent("设备 ID", value: String(device.id.prefix(12)))
                    LabeledContent("有效期至", value: Date(timeIntervalSince1970: device.expires)
                        .formatted(date: .abbreviated, time: .omitted))
                }
                Button("解除配对", role: .destructive) { removing = true }
                    .accessibilityIdentifier("detailsForget")
            }
            .navigationTitle("设备详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { hub.sheet = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saving = true
                        Task {
                            defer { saving = false }
                            await hub.save(device, alias: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                                           automatic: automatic, endpoint: address)
                        }
                    }.disabled(unavailable || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("detailsSave")
                }
            }
            .confirmationDialog("解除与「\(hub.name(device))」的配对？", isPresented: $removing, titleVisibility: .visible) {
                Button("解除配对", role: .destructive) {
                    saving = true
                    Task {
                        defer { saving = false }
                        await hub.forget(device)
                    }
                }
            }
        }.interactiveDismissDisabled(saving).disabled(saving)
    }
}

