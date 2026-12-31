import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PanelLayout {
    static let top: CGFloat = 20
    static let bottom: CGFloat = 16
    static let sectionSpacing: CGFloat = 16
    static let fileIcon: CGFloat = 52
    static let deviceRow: CGFloat = 132

    // Keep the initial and searching states close to the measured device strip.
    static let initialHeight = top + fileIcon + 2 * sectionSpacing + deviceRow + bottom + 1
}

final class ShareViewController: UIViewController {
    private let model = ShareSession()
    private var closed = false
    private var panelHeight = PanelLayout.initialHeight
    private weak var sheet: UISheetPresentationController?
    private var panelHeightConstraint: NSLayoutConstraint?
    private static let compactID = UISheetPresentationController.Detent.Identifier("LanP2P.share")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        preferredContentSize = CGSize(width: 400, height: panelHeight)
        model.onFinish = { [weak self] in self?.finish() }
        let host = UIHostingController(rootView: SharePanel(model: model, finish: { [weak self] in
            self?.finish()
        }, heightChanged: { [weak self] height in
            DispatchQueue.main.async { self?.resize(to: height) }
        }))
        host.view.backgroundColor = .systemBackground
        host.view.layer.cornerCurve = .continuous
        host.view.layer.cornerRadius = 24
        host.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        host.view.clipsToBounds = true
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        let backdrop = UIControl()
        backdrop.addTarget(self, action: #selector(dismissIfIdle), for: .touchUpInside)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, belowSubview: host.view)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: host.view.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        let height = host.view.heightAnchor.constraint(equalToConstant: panelHeight)
        height.priority = .defaultHigh
        panelHeightConstraint = height
        NSLayoutConstraint.activate([
            host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            host.view.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            height
        ])
        // The home-indicator inset is part of the surface, not a second card.
        let bottom = UIView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        bottom.backgroundColor = .systemBackground
        view.insertSubview(bottom, belowSubview: host.view)
        NSLayoutConstraint.activate([
            bottom.topAnchor.constraint(equalTo: host.view.bottomAnchor),
            bottom.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bottom.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        model.start(items.flatMap { $0.attachments ?? [] })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureSheet()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureSheet()
        // In iOS 27 the remote sheet can be much taller than its preferred
        // size. Keep the extension's same-size backing surfaces transparent.
        // Never touch the window, source app, or the host's dimming layer.
        guard let window = view.window, view.bounds.height > panelHeight + view.safeAreaInsets.bottom + 1 else { return }
        var parentView = view.superview
        while let surface = parentView, surface !== window {
            if surface.bounds.size == view.bounds.size {
                surface.backgroundColor = .clear
                surface.isOpaque = false
            }
            parentView = surface.superview
        }
    }

    @objc private func dismissIfIdle() {
        if !model.sending { finish() }
    }

    private func configureSheet() {
        var current: UIViewController? = self
        while let controller = current {
            if let active = controller.activePresentationController as? UISheetPresentationController {
                if active === sheet { return }
                sheet = active
                active.detents = [.custom(identifier: Self.compactID) { [weak self] context in
                    min(self?.panelHeight ?? PanelLayout.initialHeight, context.maximumDetentValue)
                }]
                active.selectedDetentIdentifier = Self.compactID
                active.prefersGrabberVisible = false
                active.prefersScrollingExpandsWhenScrolledToEdge = false
                return
            }
            current = controller.parent
        }
    }

    private func resize(to height: CGFloat) {
        let value = ceil(height)
        guard value > 0, value != panelHeight else { return }
        panelHeight = value
        panelHeightConstraint?.constant = value
        preferredContentSize = CGSize(width: 400, height: value)
        sheet?.invalidateDetents()
    }

    private func finish() {
        guard !closed else { return }
        if model.sending {
            model.stop()
            return
        }
        closed = true
        let sent = model.delivered || model.handedOff
        model.cleanUp()
        if sent {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || parent?.isBeingDismissed == true { model.cleanUp() }
    }
}

/// The provider may remove its temporary URL immediately upon returning from its callback.
/// Copy inside the callback and retain this object for the full lifetime of the Rust call.
struct SharePanel: View {
    @ObservedObject var model: ShareSession
    @ObservedObject private var l10n = L10n.shared
    let finish: () -> Void
    var heightChanged: (CGFloat) -> Void = { _ in }
    private let green = Color.accentColor
    private let tile = Color(uiColor: .secondarySystemBackground)
    @ScaledMetric(relativeTo: .footnote) private var recipientWidth: CGFloat = 108

    var body: some View {
        ViewThatFits(in: .vertical) {
            contents.fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) { contents }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(green)
        .interactiveDismissDisabled(model.sending)
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: PanelLayout.sectionSpacing) {
            if model.handedOff || model.delivered {
                fileHeader.padding(.leading, 20).padding(.trailing, 12)
                Divider().padding(.horizontal, 20)
                VStack(alignment: .leading, spacing: 6) {
                    Label(model.handedOff ? "已交给系统上传" : "已送达", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(green).font(.headline)
                    if let folder = model.trimmedGroupFolder {
                        Text(l10n.t("分组：\(folder)/", "Folder: \(folder)/"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
            } else if model.sending, let target = model.recipient {
                fileHeader.padding(.leading, 20).padding(.trailing, 12)
                Divider().padding(.horizontal, 20)
                transfer(target).padding(.horizontal, 20)
            } else if let target = model.selectedDevice {
                pushConfirmView(target)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                VStack(alignment: .leading, spacing: PanelLayout.sectionSpacing) {
                    fileHeader.padding(.leading, 20).padding(.trailing, 12)
                    Divider().padding(.horizontal, 20)
                    if let problem = model.problem {
                        Text(problem).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 20)
                    }
                    if model.total > 0 {
                        computers
                    }
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, PanelLayout.top).padding(.bottom, PanelLayout.bottom)
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { heightChanged(geo.size.height) }
                    .onChange(of: geo.size.height, perform: heightChanged)
            }
        }
    }

    private func pushConfirmView(_ target: Device) -> some View {
        let type = UTType(filenameExtension: (model.fileName as NSString).pathExtension)
        let icon = model.total > 1 ? "doc.on.doc" : type?.conforms(to: .movie) == true ? "film"
            : type?.conforms(to: .image) == true ? "photo" : "doc"
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                        model.backToDevices()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.subheadline.weight(.semibold))
                        Text(l10n.t("返回", "Back")).font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(green)
                    .frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Text(l10n.t("发给 \(model.title(target))", "Send to \(model.title(target))"))
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button(action: finish) {
                    Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                        .frame(width: 30, height: 30).background(tile, in: Circle())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 20)

            Divider().padding(.horizontal, 20)

            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(green)
                    .frame(width: 40, height: 40)
                    .background(green.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.total > 1 ? "\(model.total) 个文件" : (model.fileName.isEmpty ? "局域互传" : model.fileName))
                        .font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    if let sz = model.fileSize {
                        Text(sizeText(sz)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(tile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 20)

            namingSection.padding(.horizontal, 20)

            if let err = model.namingError {
                Text(err).font(.caption).foregroundStyle(.red)
                    .padding(.horizontal, 20)
            } else if let problem = model.problem {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }

            Button {
                model.confirmSend()
            } label: {
                Text(actionTitle == "发送" ? l10n.t("立即发送", "Send Now") : actionTitle)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 48)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(!model.isNamingValid)
            .padding(.horizontal, 20)
        }
    }

    private var fileHeader: some View {
        let type = UTType(filenameExtension: (model.fileName as NSString).pathExtension)
        let icon = model.total > 1 ? "doc.on.doc" : type?.conforms(to: .movie) == true ? "film"
            : type?.conforms(to: .image) == true ? "photo" : "doc"
        return HStack(spacing: 14) {
            Image(systemName: icon).font(.title2.weight(.medium)).foregroundStyle(green)
                .frame(width: PanelLayout.fileIcon, height: PanelLayout.fileIcon)
                .background(green.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                if model.total > 1 {
                    Text("\(model.total) 个文件").font(.headline)
                    if model.completed > 0 {
                        Text("已送达 \(model.completed) 个")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Text(model.fileName.isEmpty ? "局域互传" : model.fileName)
                        .lineLimit(1).truncationMode(.middle).font(.headline)
                    if let size = model.fileSize {
                        Text(sizeText(size)).font(.footnote).foregroundStyle(.secondary)
                    } else if model.problem == nil {
                        Text("正在准备文件…").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if model.sending {
                Button("取消", action: model.stop).disabled(model.cancelling)
                    .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("share.cancel")
            } else {
                Button(action: finish) {
                    Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                        .frame(width: 30, height: 30).background(tile, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("关闭").accessibilityIdentifier("share.close")
            }
        }
    }

    private var actionTitle: String {
        if model.offerDirect { return "改用前台发送" }
        if model.completed > 0 { return "继续发送" }
        return model.problem == nil ? "发送" : "重试"
    }

    private var customizedSummary: String? {
        var parts: [String] = []
        let folder = model.groupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !folder.isEmpty { parts.append(l10n.t("分组「\(folder)」", "Folder: \(folder)")) }
        if model.total == 1 {
            let origBase = ShareSession.splitExtension(model.fileName).base
            let base = model.customSingleBase.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty && base != origBase {
                parts.append(l10n.t("改名「\(base)\(model.singleExtension)」", "Rename: \(base)\(model.singleExtension)"))
            }
        } else {
            let prefix = model.batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty { parts.append(l10n.t("前缀「\(prefix)」", "Prefix: \(prefix)")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var namingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.showOptions.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(model.showOptions
                         ? l10n.t("收起重命名与分组", "Hide rename & folder")
                         : l10n.t("重命名或分组存入", "Rename or group into folder"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    if !model.showOptions, let summary = customizedSummary {
                        Text(summary)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(green)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(green.opacity(0.12), in: Capsule())
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Image(systemName: model.showOptions ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(tile.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.secondary.opacity(0.12)))
            }
            .buttonStyle(.plain)

            if model.showOptions {
                let today = ShareSession.today()
                VStack(alignment: .leading, spacing: 11) {
                    if model.total == 1 {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(l10n.t("主文件名", "Filename"))
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            HStack(spacing: 0) {
                                TextField(l10n.t("留空保持原名", "Keep original"), text: $model.customSingleBase)
                                    .font(.subheadline)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .padding(.horizontal, 11).frame(height: 38)
                                if !model.singleExtension.isEmpty {
                                    Divider().frame(height: 18)
                                    Text(model.singleExtension)
                                        .font(.caption.weight(.semibold).monospaced())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).frame(height: 38)
                                        .background(Color(uiColor: .tertiarySystemBackground))
                                }
                            }
                            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            let base = model.customSingleBase.trimmingCharacters(in: .whitespacesAndNewlines)
                            let origBase = ShareSession.splitExtension(model.fileName).base
                            if !base.isEmpty && base != origBase {
                                Text(l10n.t("发送名称：\(base)\(model.singleExtension)", "Filename: \(base)\(model.singleExtension)"))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }

                        folderInputBlock(placeholder: l10n.t("留空存入 \(today)/", "Leave empty for \(today)/"), today: today)
                    } else {
                        folderInputBlock(placeholder: l10n.t("在 \(today)/ 下新建子文件夹", "Subfolder under \(today)/"), today: today)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(l10n.t("统一命名前缀（可选）", "Batch prefix (optional)"))
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            TextField(l10n.t("自动追加 _01、_02 序号", "Adds _01, _02 automatically"), text: $model.batchPrefix)
                                .font(.subheadline)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding(.horizontal, 11).frame(height: 38)
                                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            let prefix = model.batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !prefix.isEmpty {
                                let ext = ShareSession.splitExtension(model.fileName).ext
                                Text(l10n.t("命名预览：\(prefix)_01\(ext)、\(prefix)_02\(ext)…", "Preview: \(prefix)_01\(ext), \(prefix)_02\(ext)…"))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }
                .padding(13)
                .background(tile.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.secondary.opacity(0.10)))
            }
        }
    }

    private func folderInputBlock(placeholder: String, today: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(l10n.t("分组文件夹（可选）", "Group folder (optional)"))
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: $model.groupFolder)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 11).frame(height: 38)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            let folder = model.groupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            if !folder.isEmpty {
                Text(l10n.t("保存至：\(today) / \(folder)/", "Path: \(today) / \(folder)/"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func recipient(_ device: Device) -> some View {
        Button {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                model.selectDevice(device)
            }
        } label: {
            let symbol = model.title(device).lowercased().contains("imac") ? "desktopcomputer" : "laptopcomputer"
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(tile)
                    .frame(width: 60, height: 60)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(Color.green).frame(width: 10, height: 10)
                            .padding(2).background(Color(uiColor: .systemBackground), in: Circle())
                            .offset(x: 2, y: 2)
                    }
                Text(model.title(device))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).truncationMode(.middle)
                    .padding(.horizontal, 2)
            }
            .frame(width: min(recipientWidth, 120), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择" + model.title(device))
        .accessibilityIdentifier("share.device." + device.id)
    }

    @ViewBuilder private var computers: some View {
        if model.online.isEmpty {
            HStack(spacing: 12) {
                if model.searching { ProgressView() }
                Text(model.searching ? "查找中…" : model.hint)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, minHeight: PanelLayout.deviceRow).padding(.horizontal, 20)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(l10n.t("在线电脑", "Online"))
                    Spacer()
                    Text("\(model.online.count)").accessibilityIdentifier("share.onlineCount")
                }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(model.online) { device in
                            recipient(device)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                }.accessibilityIdentifier("share.devices")
            }
        }
    }

    private func transfer(_ target: Device) -> some View {
        let symbol = model.title(target).lowercased().contains("imac") ? "desktopcomputer" : "laptopcomputer"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(green.opacity(0.12))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(green)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("发送给 " + model.title(target)).lineLimit(1).font(.subheadline.weight(.semibold))
                    if model.total > 1 {
                        Text("\(min(model.completed + 1, model.total))/\(model.total)  " + model.fileName)
                            .font(.footnote).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                }
            }
            if model.cancelling {
                ProgressView("正在取消…")
            } else if model.total > 1 {
                ProgressView(value: model.batchProgress)
                HStack {
                    Text("\(model.completed)/\(model.total) · \(Int(model.batchProgress * 100))%")
                        .foregroundStyle(green).fontWeight(.semibold)
                    Spacer()
                    if let speed = model.speed { Text(speed).foregroundStyle(.secondary) }
                }.font(.footnote).monospacedDigit()
            } else if let bytes = model.bytes, let size = model.fileSize {
                ProgressView(value: model.batchProgress)
                HStack {
                    Text(sizeText(bytes) + " / " + sizeText(size))
                    Spacer()
                    if let speed = model.speed { Text(speed) }
                }.font(.footnote).monospacedDigit()
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.fileSize == nil || model.preparingUpload ? "正在准备文件…" : "等待对方接受…").font(.subheadline)
                }
            }
        }
    }
}
