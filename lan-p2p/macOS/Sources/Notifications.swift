import AppKit
import UserNotifications

/// Only local system notifications. An opaque, per-request ID binds an action to a live
/// consent prompt. Completion payloads contain only a filename and the date component.
@MainActor
final class Notifications: NSObject, ReceiptNotifications, UNUserNotificationCenterDelegate {
    private weak var hub: Hub?
    private let center: UNUserNotificationCenter
    private enum ID {
        static let incoming = "lanp2p.incoming"
        static let saved = "lanp2p.saved"
        static let accept = "lanp2p.accept"
        static let reject = "lanp2p.reject"
        static let reveal = "lanp2p.reveal"
    }

    init(hub: Hub) {
        self.hub = hub
        center = .current()
        super.init()
        center.delegate = self
        let allow = UNNotificationAction(identifier:ID.accept, title:"接受", options:[.authenticationRequired])
        let deny = UNNotificationAction(identifier:ID.reject, title:"拒绝", options:[.authenticationRequired])
        let show = UNNotificationAction(identifier:ID.reveal, title:"在 Finder 中显示", options:[.authenticationRequired])
        center.setNotificationCategories([
            UNNotificationCategory(identifier:ID.incoming, actions:[allow, deny], intentIdentifiers:[], options:[]),
            UNNotificationCategory(identifier:ID.saved, actions:[show], intentIdentifiers:[], options:[])
        ])
        hub.alerts = self
    }

    func setup(ask:Bool) {
        // A previous process may have crashed. Those approvals no longer exist.
        center.getDeliveredNotifications { [weak self] all in
            let ids = all.filter { $0.request.content.categoryIdentifier == ID.incoming }
                .map { $0.request.identifier }
            Task { @MainActor in
                guard let self else { return }
                let live = Set(self.hub?.requests.map(\.receiptID) ?? [])
                self.remove(ids.filter { !live.contains($0) })
            }
        }
        checkPermission(ask:ask)
    }

    func checkPermission(ask:Bool = false) {
        Task {
            var settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined && ask {
                do {
                    _ = try await center.requestAuthorization(options:[.alert,.sound])
                    settings = await center.notificationSettings()
                } catch {
                    hub?.notificationIssue = "通知授权失败，仍可从菜单栏接收。"
                    return
                }
            }
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                hub?.notificationIssue = settings.alertSetting == .disabled ? "未启用通知横幅，可从菜单栏接收。" : nil
            case .denied:
                hub?.notificationIssue = "通知未开启，可从菜单栏接收。"
            default: break
            }
        }
    }

    private func post(_ content: UNMutableNotificationContent, id:String, pending:Bool) {
        content.sound = .default
        let request = UNNotificationRequest(identifier:id, content:content, trigger:nil)
        center.add(request) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if error != nil {
                    self.hub?.notificationIssue = "系统通知不可用，可从菜单栏接收。"
                } else if pending && self.hub?.requests.contains(where: { $0.receiptID == id }) != true {
                    // The request was cancelled while macOS was delivering the banner.
                    self.remove([id])
                }
            }
        }
    }

    func request(_ item: Incoming, from name: String) {
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = ID.incoming
        content.title = "\(name) 发来文件"
        content.body = "\(item.name) · \(fileSize(item.size))\n展开通知以接受或拒绝"
        post(content, id:item.receiptID, pending:true)
    }

    private func remove(_ ids:[String]) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers:ids)
        center.removeDeliveredNotifications(withIdentifiers:ids)
    }

    func withdraw(_ item:Incoming) { remove([item.receiptID]) }

    func received(name:String, path:String, from sender:String) {
        guard let hub else { return }
        let url = URL(fileURLWithPath:path)
        let day = url.deletingLastPathComponent().lastPathComponent
        guard let file = InboxLocation.file(in:hub.inbox, day:day, name:name),
              file.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else { return }
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = ID.saved
        content.title = "已收到 \(sender) 的文件"
        content.body = "\(name)\n点按在 Finder 中显示"
        content.userInfo = ["day":day, "file":name]
        post(content, id:UUID().uuidString, pending:false)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                           willPresent notification: UNNotification,
                           withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner,.list,.sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                           didReceive response: UNNotificationResponse,
                           withCompletionHandler completion: @escaping () -> Void) {
        let request = response.notification.request
        let id = request.identifier
        let category = request.content.categoryIdentifier
        let action = response.actionIdentifier
        let day = request.content.userInfo["day"] as? String
        let name = request.content.userInfo["file"] as? String
        Task { @MainActor [weak self] in
            defer { completion() }
            guard let self, let hub = self.hub else { return }
            if category == ID.incoming {
                guard let item = hub.requests.first(where: { $0.receiptID == id }),
                      item.deadline > Date() else { self.remove([id]); return }
                switch action {
                case ID.accept: hub.decide(item, accept:true)
                case ID.reject: hub.decide(item, accept:false)
                case UNNotificationDefaultActionIdentifier:
                    hub.showingTransfers = true
                    hub.reopen?()
                default: break
                }
            } else if category == ID.saved, action == ID.reveal || action == UNNotificationDefaultActionIdentifier,
                      let day, let name, let url = InboxLocation.file(in:hub.inbox, day:day, name:name) {
                if FileManager.default.fileExists(atPath:url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else if !NSWorkspace.shared.open(url.deletingLastPathComponent()) {
                    hub.openInbox()
                }
            }
        }
    }
}
