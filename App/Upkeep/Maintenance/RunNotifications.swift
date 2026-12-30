import Foundation
import UserNotifications

enum RunNotifications {
    static let key = "notifyOnCompletion"

    @MainActor static func send(project: String, result: String) {
        guard UserDefaults.standard.bool(forKey: key) else { return }

        Task {
            let content = UNMutableNotificationContent()
            content.title = project
            content.body = result
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}

extension StatusMenu: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
