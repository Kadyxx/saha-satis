import Combine
import Foundation

/// Hatırlatma motoru. Tüm `FollowUpTask` kayıtlarından yerel bildirimleri üretir (SPEC → Hatırlatma motoru):
/// her seferinde bekleyen bildirimlerin hepsini silip en yakın 64'ü yeniden planlar.
///
/// Yeniden hesaplama zamanları: uygulama açılışı / öne gelişi, her veri değişikliği (`appDataDidChange`,
/// kısa bir bekleme ile birleştirilir), ayar değişikliği ve `BGAppRefreshTask`.
/// Her hesaplamada önce ziyaret sıklığı görevleri (`VisitFrequencyService`) ve fırsat kapanış hatırlatmaları
/// (`OpportunityReminderService`) ve teklif takip/geçerlilik görevleri (`QuoteReminderService`) eşitlenir.
@MainActor
final class ReminderScheduler: ObservableObject {
    let repositories: Repositories
    let settings: AppSettings
    private let scheduler: NotificationScheduling
    private let calendar: Calendar
    private let now: () -> Date

    /// Bugün ekranının "bildirimler kapalı" uyarısı için.
    @Published private(set) var authorization: NotificationAuthorization = .notDetermined
    /// Son hesaplanan plan (testler ve hata ayıklama için).
    private(set) var lastPlan: [PlannedNotification] = []
    private(set) var lastErrorMessage: String?
    /// Ayarlar → Bildirimler: sistemde bekleyen bildirimler (`loadPending` ile yenilenir).
    @Published private(set) var pending: [PendingNotificationInfo] = []
    /// Ayarlar → Bildirimler: test bildirimi sonucu / son hata metni.
    @Published private(set) var diagnosticMessage: String?

    private var inFlight: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var dataObserver: NSObjectProtocol?
    private var settingsObserver: AnyCancellable?

    init(
        repositories: Repositories,
        settings: AppSettings,
        scheduler: NotificationScheduling,
        calendar: Calendar = .current,
        now: @escaping () -> Date = { Date() }
    ) {
        self.repositories = repositories
        self.settings = settings
        self.scheduler = scheduler
        self.calendar = calendar
        self.now = now
    }

    // MARK: - Yaşam döngüsü

    /// Uygulama açılışı: değişiklikleri dinlemeye başla, izin iste (ilk seferde), yeniden planla.
    func start() async {
        observeChanges()
        await ensureAuthorization()
        await refresh()
    }

    /// İzin hiç sorulmadıysa sorar. Yalnızca açılışta değil, her hesaplamada denenir: ilk istek (ör. sistem penceresi
    /// açılmadan uygulama kapandıysa) kaçarsa ilk takip kaydında yeniden sorulur. Reddedilmişse yeniden sorulmaz.
    @discardableResult
    func ensureAuthorization() async -> NotificationAuthorization {
        var status = await scheduler.authorization()
        if status == .notDetermined {
            _ = await scheduler.requestAuthorization()
            status = await scheduler.authorization()
        }
        authorization = status
        return status
    }

    // MARK: - Ayarlar → Bildirimler (tanı)

    /// Sistemde bekleyen bildirimleri okur.
    func loadPending() async {
        pending = await scheduler.pendingNotifications()
        authorization = await scheduler.authorization()
    }

    /// Önce izni kontrol eder; `delay` saniye sonra test bildirimi gönderir. Sonuç `diagnosticMessage`'a yazılır.
    func sendTestNotification(after delay: TimeInterval = 10) async {
        let status = await ensureAuthorization()
        guard status == .authorized else {
            diagnosticMessage = "Bildirim izni verilmemiş: önce izni açın."
            return
        }
        if await scheduler.scheduleTest(after: delay) {
            diagnosticMessage = "Test bildirimi \(Int(delay)) saniye sonra gelecek. Uygulamayı arka plana alıp (Ana Ekran) bekleyin."
        } else {
            diagnosticMessage = scheduler.lastError ?? "Test bildirimi planlanamadı."
        }
        await loadPending()
    }

    /// Son hesaplama/planlama hatası (varsa); Ayarlar'da gösterilir.
    var problemDescription: String? {
        [lastErrorMessage, scheduler.lastError].compactMap { $0 }.first
    }

    private func observeChanges() {
        guard dataObserver == nil else { return }
        dataObserver = NotificationCenter.default.addObserver(
            forName: .appDataDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor in self?.dataDidChange() }
        }
        settingsObserver = settings.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.dataDidChange() }
        }
    }

    /// Art arda gelen değişiklikleri (ör. ziyaret kaydı + görev) tek hesaplamaya indirir.
    /// Hesaplamanın kendi yazdığı görevler yeni bir hesaplamayı tetikler; ikinci hesaplama bir şey
    /// yazmadığı için döngü orada biter.
    private func dataDidChange() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: - Hesaplama

    /// Ziyaret sıklığı görevlerini eşitler, planı hesaplar ve sisteme uygular. Çağrılar sıraya girer.
    func refresh() async {
        let previous = inFlight
        let work = Task { @MainActor [self] in
            await previous?.value
            await self.performRefresh()
        }
        inFlight = work
        await work.value
    }

    private func performRefresh() async {
        let current = now()
        // Her eşitleme ayrı denenir: birinin hatası (ör. bozuk bir kayıt) diğerlerini ve bildirim planlamasını
        // engellemesin. Eskiden ilk hata tüm planlamayı sessizce atlatıyordu.
        var problems: [String] = []
        func attempt(_ name: String, _ work: () throws -> Void) {
            do { try work() } catch { problems.append("\(name): \(error.localizedDescription)") }
        }
        attempt("Ziyaret sıklığı") {
            try VisitFrequencyService(
                repositories: repositories,
                rules: settings.visitFrequencyRules,
                calendar: calendar
            ).sync(now: current)
        }
        attempt("Fırsat hatırlatmaları") {
            try OpportunityReminderService(
                repositories: repositories,
                rules: settings.opportunityReminderRules,
                calendar: calendar
            ).sync(now: current)
        }
        attempt("Teklif hatırlatmaları") {
            try QuoteReminderService(
                repositories: repositories,
                rules: settings.quoteReminderRules,
                calendar: calendar
            ).sync(now: current)
        }

        let plan: [PlannedNotification]
        do {
            plan = try makePlan(now: current)
        } catch {
            problems.append("Plan: \(error.localizedDescription)")
            lastErrorMessage = "Hatırlatmalar hesaplanamadı: " + problems.joined(separator: "; ")
            return
        }
        lastErrorMessage = problems.isEmpty ? nil : "Hatırlatmalar eksik hesaplandı: " + problems.joined(separator: "; ")

        // Planda bildirim varsa ve izin hiç sorulmadıysa şimdi sor (ilk takip kaydı).
        if !plan.isEmpty { _ = await ensureAuthorization() }
        lastPlan = plan
        await scheduler.replaceAll(with: plan)
        authorization = await scheduler.authorization()
    }

    func makePlan(now: Date) throws -> [PlannedNotification] {
        let snapshots = try repositories.tasks.openTasks().map { task in
            TaskSnapshot(
                id: task.id,
                title: task.title,
                customerName: task.customer?.name,
                customerID: task.customer?.id,
                dueDate: task.dueDate
            )
        }
        let unexported = try repositories.visits.unexportedVisits(on: now, calendar: calendar).count
        return ReminderPlanner.plan(
            tasks: snapshots,
            unexportedVisitsToday: unexported,
            settings: settings.reminderSnapshot,
            now: now,
            calendar: calendar
        )
    }
}
