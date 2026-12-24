import SwiftUI
import AppKit
import Carbon

/// Own the receiver at application scope. Closing the last window must not stop it.
@MainActor
final class Delegate: NSObject, ObservableObject, NSApplicationDelegate {
    let hub = Hub()
    private var alerts: Notifications?
    private var launchHidden = false

    private func isLoginEvent() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue ==
            OSType(keyAELaunchedAsLogInItem) ||
            event.paramDescriptor(forKeyword:AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        launchHidden = isLoginEvent()
        if Bundle.main.bundleIdentifier == "dev.lanp2p.mac" {
            alerts = Notifications(hub: hub)
        } else {
            hub.notificationIssue = "请从应用包启动以使用系统通知。"
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        hub.start()
        launchHidden = launchHidden || isLoginEvent()
        alerts?.setup(ask: !launchHidden)
        if launchHidden {
            DispatchQueue.main.async {
                NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "局域互传" }?.close()
            }
        } else {
            NSApp.activate(ignoringOtherApps:true)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        alerts?.checkPermission()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, let reopen = hub.reopen {
            reopen()
            return false
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hub.finish()
    }
}

private struct MainWindow: View {
    @ObservedObject var hub: Hub
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Dashboard(hub:hub)
            .onAppear {
                let open = openWindow
                hub.reopen = {
                    open(id:"main")
                    NSApp.activate(ignoringOtherApps:true)
                }
            }
            .onDisappear {
                // Pairing QR must not remain valid in an invisible view.
                if hub.showPair { hub.dismiss() }
                hub.panel = nil
                hub.showingTransfers = false
            }
    }
}

private struct TrayIcon: View {
    @ObservedObject var hub: Hub

    var body: some View {
        HStack(spacing:3) {
            Image(systemName:hub.requests.isEmpty ? "arrow.left.arrow.right" : "arrow.down.circle.fill")
            if hub.transferCount > 0 { Text("\(hub.transferCount)").monospacedDigit() }
        }.accessibilityLabel("局域互传，\(hub.transferCount) 项传输")
    }
}

private struct TransferCommands: Commands {
    @ObservedObject var hub: Hub
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing:.newItem) {
            Button("打开主窗口") { openWindow(id:"main") }.keyboardShortcut("0")
        }
        CommandMenu("传输") {
            Button("传输列表") {
                openWindow(id:"main")
                hub.showingTransfers = true
            }.keyboardShortcut("t")
            Button("添加设备…") {
                openWindow(id:"main")
                hub.add()
            }.keyboardShortcut("n").disabled(!hub.listening || hub.presenting)
            Button("打开今日接收文件夹") { hub.openInbox() }.keyboardShortcut("j")
            Divider()
            Button("刷新设备与网络") { hub.refresh() }.keyboardShortcut("r").disabled(hub.presenting)
        }
    }
}

@main
struct LanP2P: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        Window("局域互传",id:"main") {
            MainWindow(hub:delegate.hub)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:812,height:636)
        .windowResizability(.contentMinSize)
        .commands { TransferCommands(hub:delegate.hub) }

        MenuBarExtra {
            TransferTray(hub:delegate.hub)
        } label: {
            TrayIcon(hub:delegate.hub)
        }
        .menuBarExtraStyle(.window)
    }
}
