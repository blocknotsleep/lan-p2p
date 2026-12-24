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

    static func completed(_ filename: String, from sender: String) {
        let content = UNMutableNotificationContent()
        content.title = "已收到 \(sender) 的文件"
        content.body = "\(filename) · 点此查看保存位置"
        content.categoryIdentifier = saved
        content.userInfo = ["filename": filename]
        content.sound = .default
        post(UUID().uuidString, content)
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
        completionHandler([.banner, .list, .sound])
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
