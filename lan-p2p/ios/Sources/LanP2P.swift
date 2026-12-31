import SwiftUI
import UserNotifications
import UIKit

@main
struct LanP2P: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scene
    @StateObject private var hub = Hub.shared

    var body: some Scene {
        WindowGroup {
            Home(hub: hub)
                .tint(.brand)
                .onAppear { hub.setActive(scene == .active) }
                .onReceive(NotificationCenter.default.publisher(for: BackgroundUpload.changed)) { _ in
                    hub.refreshHistory()
                }
                .onChange(of: scene) { phase in hub.setActive(phase == .active) }
        }
    }
}

enum InboxNotifications {
    static let incoming = "INCOMING"
    static let accept = "ACCEPT"
    static let decline = "DECLINE"
    static let saved = "SAVED"

    static func register() {
        // Explicit actions foreground the app so iOS can give the user and transfer UI time.
        let actions = [
            UNNotificationAction(identifier: accept, title: "接受",
                                 options: [.foreground, .authenticationRequired]),
            UNNotificationAction(identifier: decline, title: "拒绝",
                                 options: [.foreground, .authenticationRequired, .destructive])
        ]
        let category = UNNotificationCategory(identifier: incoming, actions: actions,
                                               intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    static func permission(requestIfNeeded: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined && requestIfNeeded {
            return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
        }
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    static func request(_ pending: Incoming) {
        let content = UNMutableNotificationContent()
        content.title = "\(pending.sender) 发来文件"
        content.body = "\(pending.offer.name) · \(sizeText(pending.offer.size))"
        content.categoryIdentifier = incoming
        content.userInfo = ["peer": pending.peer, "offer": pending.id]
        content.sound = .default
        post(pending.id, content)
    }

    private struct SavedBatch {
        var count: Int
        var lastName: String
        var task: Task<Void, Never>?
    }
    @MainActor private static var pendingSaved: [String: SavedBatch] = [:]

    @MainActor
    static func completed(_ filename: String, from sender: String) {
        var batch = pendingSaved[sender] ?? SavedBatch(count: 0, lastName: filename, task: nil)
        batch.task?.cancel()
        batch.count += 1
        batch.lastName = filename
        batch.task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            var waited = 0
            while waited < 30, Hub.shared.running.contains(where: { $0.receiving }) {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                waited += 1
            }
            guard !Task.isCancelled, let ready = pendingSaved.removeValue(forKey: sender) else { return }
            let content = UNMutableNotificationContent()
            content.sound = .default
            content.categoryIdentifier = saved
            if ready.count == 1 {
                content.title = "已收到 \(sender) 的文件"
                content.body = "\(ready.lastName) · 点此查看保存位置"
            } else {
                content.title = "已收到 \(sender) 的 \(ready.count) 个文件"
                content.body = "\(ready.lastName) 等 · 点此查看保存位置"
            }
            content.userInfo = ["filename": ready.lastName]
            let req = UNNotificationRequest(identifier: "lanp2p.saved.\(sender)", content: content, trigger: nil)
            _ = try? await UNUserNotificationCenter.current().add(req)
        }
        pendingSaved[sender] = batch
    }

    private static func post(_ identifier: String, _ content: UNMutableNotificationContent) {
        let center = UNUserNotificationCenter.current()
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil),
                   withCompletionHandler: nil)
    }

    static func clear(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        BackgroundUpload.shared.resumeEvents(identifier: identifier, completion: completionHandler)
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        InboxNotifications.register()
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in
            let active = UIApplication.shared.applicationState == .active
            completionHandler(active ? [] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void) {
        let payload = response.notification.request.content
        let category = payload.categoryIdentifier
        let file = payload.userInfo["filename"] as? String
        let peer = payload.userInfo["peer"] as? String
        let offer = payload.userInfo["offer"] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            if category == InboxNotifications.saved, let file {
                Hub.shared.reveal(file)
            } else if category == InboxNotifications.incoming, let peer, let offer {
                Hub.shared.respond(peer: peer, offer: offer, action: action)
            }
            completionHandler()
        }
    }
}
