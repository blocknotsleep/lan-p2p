import SwiftUI
import AppKit
import Combine
import Carbon

/// Overlay view on `NSStatusItem.button` to accept Finder file drops while forwarding clicks.
private final class StatusBarDropView: NSView {
    var onClick: (() -> Void)?
    var onDragHover: (() -> Void)?
    var onDropFiles: (([URL]) -> Bool)?
    var onHighlight: ((Bool) -> Void)?
    private var hoverTimer: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    private func fileURLs(from info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(from: sender).isEmpty else { return [] }
        onHighlight?(true)
        hoverTimer?.cancel()
        hoverTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.onDragHover?()
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        hoverTimer?.cancel()
        hoverTimer = nil
        onHighlight?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        hoverTimer?.cancel()
        hoverTimer = nil
        onHighlight?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hoverTimer?.cancel()
        hoverTimer = nil
        onHighlight?(false)
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        return onDropFiles?(urls) ?? false
    }
}

/// Manages the pure Menu Bar icon (`NSStatusItem`) and frosted-glass popover (`NSPopover`).
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let hub: Hub
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var cancellables = Set<AnyCancellable>()
    private var revealTimer: Task<Void, Never>?

    var isShown: Bool { popover.isShown }

    init(hub: Hub) {
        self.hub = hub
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let controller = NSHostingController(rootView: TransferTray(hub: hub))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick)
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.setAccessibilityLabel("局域互传")

            let dropView = StatusBarDropView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onClick = { [weak self] in self?.toggle() }
            dropView.onHighlight = { [weak button] highlighted in
                button?.highlight(highlighted)
            }
            dropView.onDragHover = { [weak self] in
                guard let self else { return }
                let online = self.hub.devices.filter { self.hub.isOnline($0) && !$0.expired }
                if online.count > 1 && !self.popover.isShown {
                    self.popover.behavior = .applicationDefined
                    self.show()
                }
            }
            dropView.onDropFiles = { [weak self] urls in
                guard let self else { return false }
                let online = self.hub.devices.filter { self.hub.isOnline($0) && !$0.expired }
                self.popover.behavior = .transient
                if online.count == 1 {
                    let ok = self.hub.stageAndConfirm(urls, to: online[0])
                    if ok { self.show() }
                    return ok
                } else if online.count > 1 {
                    self.hub.stageExternalFiles(urls, sourceLabel: "已拖入")
                    self.show()
                    return true
                } else {
                    self.show()
                    self.hub.notice = "暂无在线设备，请先打开手机端「局域互传」"
                    return false
                }
            }
            button.addSubview(dropView)
        }

        hub.onSuspendPopover = { [weak self] suspend in
            self?.popover.behavior = suspend ? .applicationDefined : .transient
        }

        updateStatusButton()
        hub.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.updateStatusButton() }
            }
            .store(in: &cancellables)
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }
        let symbol = hub.requests.isEmpty ? "arrow.left.arrow.right" : "arrow.down.circle.fill"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "局域互传")
        img?.isTemplate = true
        button.image = img

        let activeJobs = hub.jobs.values.sorted { $0.id < $1.id }
        if !activeJobs.isEmpty {
            let batchOut = activeJobs.first(where: { $0.sending }).flatMap { hub.outboundBatches[$0.peer] }
            let totalDone: UInt64
            let totalBytes: UInt64
            let isBatch: Bool
            if activeJobs.count == 1, let single = activeJobs.first, single.sending, let batch = batchOut, batch.totalCount > 1 {
                totalDone = batch.completedBytes + single.done
                totalBytes = max(batch.totalBytes, totalDone)
                isBatch = true
            } else {
                totalDone = activeJobs.reduce(UInt64(0)) { $0 + $1.done }
                totalBytes = activeJobs.reduce(UInt64(0)) { $0 + $1.total }
                isBatch = activeJobs.count > 1
            }
            let earliestStarted = activeJobs.map(\.started).min() ?? ProcessInfo.processInfo.systemUptime
            let elapsed = ProcessInfo.processInfo.systemUptime - earliestStarted
            let shouldShow = isBatch || totalBytes >= 10 * 1024 * 1024 || elapsed >= 0.5
            if shouldShow {
                revealTimer?.cancel()
                revealTimer = nil
                let overall = totalBytes == 0 ? 1.0 : min(1.0, Double(totalDone) / Double(totalBytes))
                button.title = " \(Int(overall * 100))%"
            } else {
                button.title = ""
                if revealTimer == nil {
                    revealTimer = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard !Task.isCancelled else { return }
                        self?.revealTimer = nil
                        self?.updateStatusButton()
                    }
                }
            }
        } else {
            revealTimer?.cancel()
            revealTimer = nil
            if !hub.requests.isEmpty {
                button.title = " \(hub.requests.count)"
            } else {
                button.title = ""
            }
        }
        button.setAccessibilityLabel("局域互传，\(hub.transferCount) 项传输")
    }

    @objc private func handleClick() {
        toggle()
    }

    func toggle() {
        if popover.isShown {
            close()
        } else {
            show()
        }
    }

    func show() {
        guard !popover.isShown, let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if hub.showPair { hub.dismiss() }
        hub.panel = nil
        popover.behavior = .transient
    }
}

