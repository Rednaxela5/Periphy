import AppKit
import os
import PeriphyCore
import UserNotifications

/// Shows notifications. macOS asks for permission when the first one is due, not at launch.
@MainActor
final class NotificationService: NSObject, ObservableObject {
    /// True while the user has turned notifications off for Periphy.
    @Published private(set) var isDenied = false

    private let center = UNUserNotificationCenter.current()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Periphy", category: "notifications")

    override init() {
        super.init()
        center.delegate = self
    }

    func show(_ notice: DeviceNotice) {
        let text = NoticeText(notice, now: Date())
        Task {
            do {
                // Asks only the first time. Later it just returns the user's answer.
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    logger.info("Notifications are not allowed")
                    isDenied = true
                    return
                }
                isDenied = false
                let content = UNMutableNotificationContent()
                content.title = text.title
                content.body = text.body
                content.sound = .default
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
                logger.info("Notification sent")
            } catch {
                logger.error("Could not show a notification: \(error.localizedDescription, privacy: .public)")
                await update()
            }
        }
    }

    /// Reads the current permission without asking for it.
    func update() async {
        isDenied = await center.notificationSettings().authorizationStatus == .denied
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension NotificationService: UNUserNotificationCenterDelegate {
    /// Without this, macOS hides notifications while the settings window is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
