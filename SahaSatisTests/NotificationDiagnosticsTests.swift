import XCTest
@testable import SahaSatis

/// Bildirim tanı akışı (Ayarlar → Bildirimler) ve izin/saat dilimi davranışı.
@MainActor
final class NotificationDiagnosticsTests: XCTestCase {
    private let cal = TestCalendar.utc
    private let now = TestCalendar.date(2026, 11, 25, 12)

    private func makeSettings() -> SahaSatis.AppSettings {
        let name = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let settings = SahaSatis.AppSettings(defaults: defaults)
        settings.morningSummaryEnabled = false
        settings.endOfDayReminderEnabled = false
        return settings
    }

    private func makeScheduler(_ env: TestEnv, mock: MockNotificationScheduler, calendar: Calendar? = nil) -> ReminderScheduler {
        let fixedNow = now
        return ReminderScheduler(
            repositories: env.repos,
            settings: makeSettings(),
            scheduler: mock,
            calendar: calendar ?? cal,
            now: { fixedNow }
        )
    }

    private func addTask(_ env: TestEnv, _ title: String, due: Date, customer: Customer?) throws {
        let task = FollowUpTask(title: title, dueDate: due, source: .manual)
        try env.repos.tasks.add(task, customer: customer, quote: nil, visit: nil)
    }

    // MARK: İzin

    func testRefreshAsksForPermissionWhenFirstTaskExistsAndNeverAsked() async throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer(status: .passive)
        try addTask(env, "İlk takip", due: TestCalendar.date(2026, 11, 26, 9), customer: customer)
        // `start()` hiç çağrılmadı (ilk istek kaçtı gibi); izin sorulmamış.
        let mock = MockNotificationScheduler(state: .notDetermined)

        await makeScheduler(env, mock: mock).refresh()

        XCTAssertEqual(mock.requestCount, 1, "Plan doluysa ve izin hiç sorulmadıysa hesaplama izni ister")
        XCTAssertEqual(mock.lastPlan.count, 1)
    }

    func testRefreshDoesNotAskWhenDeniedOrPlanEmpty() async throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer(status: .passive)
        try addTask(env, "Takip", due: TestCalendar.date(2026, 11, 26, 9), customer: customer)
        let denied = MockNotificationScheduler(state: .denied)
        await makeScheduler(env, mock: denied).refresh()
        XCTAssertEqual(denied.requestCount, 0)

        let emptyEnv = try TestEnv()
        let undecided = MockNotificationScheduler(state: .notDetermined)
        await makeScheduler(emptyEnv, mock: undecided).refresh()
        XCTAssertEqual(undecided.requestCount, 0, "Planlanacak bildirim yoksa izin penceresi çıkmaz")
    }

    // MARK: Test bildirimi ve bekleyen liste

    func testTestNotificationNeedsPermission() async throws {
        let env = try TestEnv()
        let mock = MockNotificationScheduler(state: .denied)
        let scheduler = makeScheduler(env, mock: mock)

        await scheduler.sendTestNotification()

        XCTAssertTrue(mock.testCalls.isEmpty)
        XCTAssertEqual(scheduler.diagnosticMessage, "Bildirim izni verilmemiş: önce izni açın.")
    }

    func testTestNotificationIsScheduledTenSecondsAhead() async throws {
        let env = try TestEnv()
        let mock = MockNotificationScheduler(state: .authorized)
        let scheduler = makeScheduler(env, mock: mock)

        await scheduler.sendTestNotification()

        XCTAssertEqual(mock.testCalls, [10])
        XCTAssertTrue(scheduler.diagnosticMessage?.contains("10 saniye") == true)
        XCTAssertEqual(scheduler.pending.map(\.id), [NotificationIdentifiers.testID])
        XCTAssertTrue(scheduler.pending.first?.isTest == true)
    }

    func testTestNotificationFailureShowsSchedulerError() async throws {
        let env = try TestEnv()
        let mock = MockNotificationScheduler(state: .authorized)
        mock.scheduleTestSucceeds = false
        let scheduler = makeScheduler(env, mock: mock)

        await scheduler.sendTestNotification()

        XCTAssertEqual(scheduler.diagnosticMessage, "Test bildirimi planlanamadı: sahte hata")
        XCTAssertEqual(scheduler.problemDescription, "Test bildirimi planlanamadı: sahte hata")
    }

    func testPendingListShowsPlannedTasksInTimeOrder() async throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer("Örnek Makina A.Ş.", status: .passive)
        try addTask(env, "Sonra", due: TestCalendar.date(2026, 11, 27, 10), customer: customer)
        try addTask(env, "Önce", due: TestCalendar.date(2026, 11, 26, 9), customer: customer)
        let mock = MockNotificationScheduler()
        let scheduler = makeScheduler(env, mock: mock)

        await scheduler.refresh()
        await scheduler.loadPending()

        XCTAssertEqual(scheduler.pending.map(\.body), ["Önce", "Sonra"])
        XCTAssertEqual(scheduler.pending.first?.title, "Örnek Makina A.Ş.")
        XCTAssertEqual(scheduler.pending.first?.fireDate, TestCalendar.date(2026, 11, 26, 9))
    }

    // MARK: Saat / saat dilimi

    /// Europe/Istanbul (UTC+3): "09:00" takip saati 06:00 UTC'ye denk gelmeli; bildirim mutlak zamanla planlanır.
    func testNextStepDateCombinesWithReminderTimeInIstanbul() throws {
        var istanbul = Calendar(identifier: .gregorian)
        istanbul.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let env = try TestEnv()
        let customer = try env.makeCustomer(status: .passive)
        let service = VisitService(repositories: env.repos, reminderMinutes: 9 * 60, calendar: istanbul)
        var draft = VisitDraft()
        draft.nextStep = "Teklifi sor"
        // Kullanıcı tarih seçici: 14 Aralık 2026 (Pazartesi) 00:00 İstanbul = 13 Aralık 21:00 UTC
        draft.nextStepDate = istanbul.date(from: DateComponents(year: 2026, month: 12, day: 14))!

        try service.save(draft, customer: customer, contacts: [], existing: nil)

        let task = try XCTUnwrap(try env.repos.tasks.tasks(for: customer).first { $0.source == .visitNextStep })
        let expected = TestCalendar.utc.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 6))!
        XCTAssertEqual(task.dueDate, expected)
    }

    func testPlannedNotificationKeepsAbsoluteInstantInIstanbul() {
        var istanbul = Calendar(identifier: .gregorian)
        istanbul.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let due = TestCalendar.utc.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 6))! // 09:00 İstanbul
        let task = TaskSnapshot(id: UUID(), title: "T", customerName: "M", customerID: nil, dueDate: due)
        let nowUTC = TestCalendar.date(2026, 12, 12, 12)

        let plan = ReminderPlanner.plan(
            tasks: [task], unexportedVisitsToday: 0,
            settings: ReminderSettingsSnapshot(morningSummaryEnabled: false, endOfDayEnabled: false, weekendNotifications: false),
            now: nowUTC, calendar: istanbul
        )

        XCTAssertEqual(plan.map(\.fireDate), [due], "Pazartesi 09:00 İstanbul olduğu gibi kalır")
    }

    // MARK: Metinler

    func testStatusTexts() {
        XCTAssertEqual(NotificationStatusText.title(for: .authorized), "Açık")
        XCTAssertEqual(NotificationStatusText.title(for: .denied), "Kapalı (reddedildi)")
        XCTAssertEqual(NotificationStatusText.title(for: .notDetermined), "Henüz sorulmadı")
        XCTAssertTrue(NotificationStatusText.footer(weekendEnabled: false).contains("Pazartesi'ye kayar"))
        XCTAssertFalse(NotificationStatusText.footer(weekendEnabled: true).contains("Pazartesi'ye kayar"))
    }
}
