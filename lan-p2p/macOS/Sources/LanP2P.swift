import SwiftUI
import AppKit
import Carbon

/// Pure menu-bar accessory delegate: zero standalone desktop window, zero Dock icon.
@MainActor
final class Delegate: NSObject, ObservableObject, NSApplicationDelegate {
    let hub = Hub()
    private var alerts: Notifications?
    private var statusBar: StatusBarController?
    private var launchHidden = false

    private func isLoginEvent() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue ==
            OSType(keyAELaunchedAsLogInItem) ||
            event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        launchHidden = isLoginEvent()
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundleIdentifier == "dev.lanp2p.mac" {
            alerts = Notifications(hub: hub)
        } else {
            hub.notificationIssue = "请从应用包启动以使用系统通知。"
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        hub.start()
        let bar = StatusBarController(hub: hub)
        alerts?.isPopoverOpen = { [weak bar] in bar?.isShown ?? false }
        statusBar = bar
        hub.reopen = { [weak bar] in bar?.show() }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()

        launchHidden = launchHidden || isLoginEvent()
        alerts?.setup(ask: !launchHidden)
        if !launchHidden {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak bar] in
                bar?.show()
            }
        }
    }

    @objc func sendFilesFromService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        var urls = (pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if urls.isEmpty,
           let paths = pboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0) }
        }
        guard !urls.isEmpty else {
            error.pointee = "未找到可发送的本地文件" as NSString
            return
        }
        hub.stageExternalFiles(urls, sourceLabel: "来自访达")
        statusBar?.show()
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        var fileURLs: [URL] = []
        for url in urls {
            if url.scheme == "lanp2p-local", url.host == "share" {
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                for item in items where item.name == "p" {
                    if let path = item.value, path.hasPrefix("/") {
                        fileURLs.append(URL(fileURLWithPath: path))
                    }
                }
            } else if url.isFileURL {
                fileURLs.append(url)
            }
        }
        guard !fileURLs.isEmpty else { return }
        hub.stageExternalFiles(fileURLs, sourceLabel: "来自访达")
        statusBar?.show()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        alerts?.checkPermission()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        statusBar?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hub.finish()
    }
}

@main
struct LanP2P: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
