import Foundation
@testable import SahaSatis

/// Sistem bildirim merkezi yerine geçen sahte planlayıcı: `replaceAll` çağrılarını kaydeder.
@MainActor
final class MockNotificationScheduler: NotificationScheduling {
    var state: NotificationAuthorization
    var grantsOnRequest: Bool
    private(set) var requestCount = 0
    /// Her `replaceAll` çağrısının listesi.
    private(set) var calls: [[PlannedNotification]] = []

    init(state: NotificationAuthorization = .authorized, grantsOnRequest: Bool = true) {
        self.state = state
        self.grantsOnRequest = grantsOnRequest
    }

    var lastPlan: [PlannedNotification] { calls.last ?? [] }

    var lastError: String?
    /// `scheduleTest` çağrılarının gecikmeleri.
    private(set) var testCalls: [TimeInterval] = []
    var scheduleTestSucceeds = true
    /// Bekleyen test bildirimi (gerçek planlayıcıda `replaceAll` silmez).
    private var testPending: PendingNotificationInfo?

    func pendingNotifications() async -> [PendingNotificationInfo] {
        var result = lastPlan.map {
            PendingNotificationInfo(id: $0.id, title: $0.title, body: $0.body, fireDate: $0.fireDate)
        }
        if let testPending { result.append(testPending) }
        return result.sorted { ($0.fireDate ?? .distantFuture) < ($1.fireDate ?? .distantFuture) }
    }

    func scheduleTest(after seconds: TimeInterval) async -> Bool {
        testCalls.append(seconds)
        guard scheduleTestSucceeds else {
            lastError = "Test bildirimi planlanamadı: sahte hata"
            return false
        }
        testPending = PendingNotificationInfo(
            id: NotificationIdentifiers.testID, title: "Saha Satış", body: "Test",
            fireDate: Date().addingTimeInterval(seconds)
        )
        return true
    }

    func authorization() async -> NotificationAuthorization { state }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        if grantsOnRequest { state = .authorized }
        return grantsOnRequest
    }

    func replaceAll(with notifications: [PlannedNotification]) async {
        calls.append(notifications)
    }
}
