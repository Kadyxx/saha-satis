import Foundation

enum NotificationAuthorization: Equatable, Sendable {
    case notDetermined
    case denied
    case authorized
}

/// Sistemde bekleyen bir bildirimin özeti (Ayarlar → Bildirimler listesi).
struct PendingNotificationInfo: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let body: String
    /// Tetiklenme zamanı (sistem bildirmezse nil).
    let fireDate: Date?

    /// Tanı amaçlı test bildirimi mi (listede ayrı gösterilir).
    var isTest: Bool { id == NotificationIdentifiers.testID }
}

/// Bildirim iznini ve bekleyen bildirimleri yöneten sistem katmanı. Testlerde ve ekran görüntülerinde
/// sahte/boş uygulamalar kullanılır; gerçek uygulama `SystemNotificationScheduler`'dır.
@MainActor
protocol NotificationScheduling: AnyObject {
    func authorization() async -> NotificationAuthorization
    func requestAuthorization() async -> Bool
    /// Bekleyen bildirimleri (tanı amaçlı test bildirimi hariç) silip verilenleri planlar.
    func replaceAll(with notifications: [PlannedNotification]) async
    /// Sistemde şu an bekleyen bildirimler (test bildirimi dahil), tetiklenme zamanına göre sıralı.
    func pendingNotifications() async -> [PendingNotificationInfo]
    /// `seconds` saniye sonra gelecek bir test bildirimi planlar; planlanabildiyse true.
    func scheduleTest(after seconds: TimeInterval) async -> Bool
    /// Son planlama hatası (sistem bildirimi reddettiyse); yoksa nil.
    var lastError: String? { get }
}

/// Hiçbir şey yapmaz (DEBUG ekran görüntüleri: izin penceresi görüntüyü kapatmasın).
@MainActor
final class NullNotificationScheduler: NotificationScheduling {
    var lastError: String? { nil }
    func authorization() async -> NotificationAuthorization { .authorized }
    func requestAuthorization() async -> Bool { true }
    func replaceAll(with notifications: [PlannedNotification]) async {}
    func pendingNotifications() async -> [PendingNotificationInfo] { [] }
    func scheduleTest(after seconds: TimeInterval) async -> Bool { true }
}

/// Bildirim kimlikleri ve aksiyonları (planlayıcı ile yanıt işleyicisi aynı sabitleri kullanır).
enum NotificationIdentifiers {
    static let taskCategory = "task"
    static let completeAction = "task.complete"
    static let postponeAction = "task.postpone"
    static let taskIDKey = "taskID"
    static let customerIDKey = "customerID"
    /// Ayarlar'daki "Test bildirimi gönder" düğmesinin bildirimi; yeniden planlama bunu silmez.
    static let testID = "debug.test"
}
