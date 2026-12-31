import AppKit
import UserNotifications

/// Only local system notifications. An opaque, per-request ID binds an action to a live
/// consent prompt. Completion payloads contain only a filename and the date component.
@MainActor
final class Notifications: NSObject, ReceiptNotifications, UNUserNotificationCenterDelegate {
    private struct SavedBatch {
        var count: Int
        var lastName: String
        var day: String
        var subfolder: String?
        var task: Task<Void, Never>?
    }
    private weak var hub: Hub?
    private let center: UNUserNotificationCenter
    private var pendingSaved: [String: SavedBatch] = [:]
    var isPopoverOpen: () -> Bool = { false }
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
        let parent = url.deletingLastPathComponent()
        let parentName = parent.lastPathComponent
        let grandParentName = parent.deletingLastPathComponent().lastPathComponent
        let day: String
        let subfolder: String?
        if parentName.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil {
            day = parentName
            subfolder = nil
        } else {
            day = grandParentName
            subfolder = parentName
        }
        guard let file = InboxLocation.file(in:hub.inbox, day:day, subfolder:subfolder, name:name),
              file.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else { return }
        var batch = pendingSaved[sender] ?? SavedBatch(count: 0, lastName: name, day: day, subfolder: subfolder, task: nil)
        batch.task?.cancel()
        batch.count += 1
        batch.lastName = name
        batch.day = day
        batch.subfolder = subfolder
        batch.task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            var waited = 0
            while waited < 30, self.hub?.jobs.values.contains(where: { !$0.sending }) == true {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                waited += 1
            }
            guard !Task.isCancelled, let ready = self.pendingSaved.removeValue(forKey: sender) else { return }
            let content = UNMutableNotificationContent()
            content.categoryIdentifier = ID.saved
            content.sound = .default
            var info: [AnyHashable: Any] = ["day": ready.day, "file": ready.lastName]
            if let sub = ready.subfolder { info["subfolder"] = sub }
            let locationLabel = ready.subfolder.map { "\(ready.day)/\($0)" } ?? ready.day
            if ready.count == 1 {
                content.title = "已收到 \(sender) 的文件"
                content.body = "\(ready.lastName)\n\(locationLabel) · 点按在 Finder 中显示"
            } else {
                content.title = "已收到 \(sender) 的 \(ready.count) 个文件"
                content.body = "位置：\(locationLabel)\n点按打开文件夹"
                info["batch"] = true
            }
            content.userInfo = info
            let req = UNNotificationRequest(identifier: "lanp2p.saved.\(sender)", content: content, trigger: nil)
            _ = try? await self.center.add(req)
        }
        pendingSaved[sender] = batch
    }

    func sent(count: Int, lastName: String, folder: String?, to receiver: String) {
        let content = UNMutableNotificationContent()
        content.sound = .default
        let location = folder.map { "，存入「\($0)」" } ?? ""
        if count > 1 {
            content.title = "已发送到 \(receiver)"
            content.body = "共 \(count) 个文件已送达\(location)"
        } else {
            content.title = "已发送到 \(receiver)"
            content.body = "「\(lastName)」已送达\(location)"
        }
        let req = UNNotificationRequest(identifier: "lanp2p.sent.\(UUID().uuidString)", content: content, trigger: nil)
        center.add(req) { _ in }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                           willPresent notification: UNNotification,
                           withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in
            // Suppress redundant system banner/sound when the menu bar popover is already open.
            let open = self.isPopoverOpen()
            completion(open ? [] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                           didReceive response: UNNotificationResponse,
                           withCompletionHandler completion: @escaping () -> Void) {
        let request = response.notification.request
        let id = request.identifier
        let category = request.content.categoryIdentifier
        let action = response.actionIdentifier
        let day = request.content.userInfo["day"] as? String
        let subfolder = request.content.userInfo["subfolder"] as? String
        let name = request.content.userInfo["file"] as? String
        let isBatch = request.content.userInfo["batch"] as? Bool == true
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
                      let day, let name, let url = InboxLocation.file(in:hub.inbox, day:day, subfolder:subfolder, name:name) {
                if isBatch {
                    let folder = url.deletingLastPathComponent()
                    if !NSWorkspace.shared.open(folder) {
                        hub.openInbox()
                    }
                } else if FileManager.default.fileExists(atPath:url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else if !NSWorkspace.shared.open(url.deletingLastPathComponent()) {
                    hub.openInbox()
                }
            }
        }
    }
}
