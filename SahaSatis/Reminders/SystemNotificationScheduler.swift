import Foundation
import UserNotifications

/// `UNUserNotificationCenter` ile gerçek yerel bildirim planlayıcısı.
@MainActor
final class SystemNotificationScheduler: NotificationScheduling {
    private let center: UNUserNotificationCenter
    private(set) var lastError: String?

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        registerCategories()
    }

    /// Görev bildirimlerindeki aksiyonlar: Tamamlandı, Yarına ertele.
    private func registerCategories() {
        let complete = UNNotificationAction(
            identifier: NotificationIdentifiers.completeAction,
            title: "Tamamlandı",
            options: []
        )
        let postpone = UNNotificationAction(
            identifier: NotificationIdentifiers.postponeAction,
            title: "Yarına ertele",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: NotificationIdentifiers.taskCategory,
            actions: [complete, postpone],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func authorization() async -> NotificationAuthorization {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        default: return .authorized
        }
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            lastError = "Bildirim izni istenemedi: \(error.localizedDescription)"
            return false
        }
    }

    func replaceAll(with notifications: [PlannedNotification]) async {
        // Test bildirimi (tanı) yeniden planlamada silinmez; aksi halde 10 sn beklerken uygulamaya dönmek onu yok ederdi.
        let stale = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0 != NotificationIdentifiers.testID }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        var failures: [String] = []
        for notification in notifications where notification.fireDate.timeIntervalSinceNow > 2 {
            do {
                try await center.add(request(for: notification))
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        lastError = failures.isEmpty ? nil : "\(failures.count) bildirim planlanamadı: \(failures[0])"
    }

    func pendingNotifications() async -> [PendingNotificationInfo] {
        let requests = await center.pendingNotificationRequests()
        return requests.map { request in
            let fire: Date?
            if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger {
                fire = trigger.nextTriggerDate()
            } else if let trigger = request.trigger as? UNCalendarNotificationTrigger {
                fire = trigger.nextTriggerDate()
            } else {
                fire = nil
            }
            return PendingNotificationInfo(
                id: request.identifier,
                title: request.content.title,
                body: request.content.body,
                fireDate: fire
            )
        }
        .sorted { ($0.fireDate ?? .distantFuture, $0.id) < ($1.fireDate ?? .distantFuture, $1.id) }
    }

    func scheduleTest(after seconds: TimeInterval) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = "Saha Satış"
        content.body = "Test bildirimi: bildirimler çalışıyor."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(seconds, 1), repeats: false)
        let request = UNNotificationRequest(identifier: NotificationIdentifiers.testID, content: content, trigger: trigger)
        do {
            try await center.add(request)
            return true
        } catch {
            lastError = "Test bildirimi planlanamadı: \(error.localizedDescription)"
            return false
        }
    }

    private func request(for notification: PlannedNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default

        var info: [AnyHashable: Any] = [:]
        if let taskID = notification.taskID {
            info[NotificationIdentifiers.taskIDKey] = taskID.uuidString
        }
        if let customerID = notification.customerID {
            info[NotificationIdentifiers.customerIDKey] = customerID.uuidString
        }
        content.userInfo = info
        if notification.kind == .task {
            content.categoryIdentifier = NotificationIdentifiers.taskCategory
        }

        // Saat dilimi/takvim bağımsız mutlak süre: Europe/Istanbul'da ya da başka bir diliminde duvar saati
        // bileşenlerinin yanlış yorumlanma riski yok. Her yeniden hesaplamada (açılış, öne gelme, veri değişimi)
        // kalan süre güncel `fireDate`'ten yeniden alınır.
        let interval = max(notification.fireDate.timeIntervalSinceNow, 1)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        return UNNotificationRequest(identifier: notification.id, content: content, trigger: trigger)
    }
}
