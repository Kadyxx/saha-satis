import XCTest
@testable import SahaSatis

/// Fırsat sonraki adım + takip tarihi: görev oluşumu, Bugün/widget görünürlüğü ve ziyaretten bağımsızlık.
@MainActor
final class OpportunityFollowUpTests: XCTestCase {
    private let cal = TestCalendar.utc
    private let now = TestCalendar.date(2026, 11, 25, 12)

    private func service(_ env: TestEnv) -> OpportunityService {
        OpportunityService(
            repositories: env.repos,
            reminderRules: OpportunityReminderRules(enabled: true, daysBefore: 7, reminderTime: TimeOfDay(hour: 9)),
            calendar: cal
        )
    }

    private func nextStepTasks(_ env: TestEnv) throws -> [FollowUpTask] {
        try env.repos.tasks.fetchAll().filter { $0.source == .opportunityNextStep }
    }

    private func draft(
        title: String = "Hat 3 yenileme", step: String = "", date: Date? = nil, stage: OpportunityStage = .lead
    ) -> OpportunityDraft {
        var draft = OpportunityDraft()
        draft.title = title
        draft.stage = stage
        draft.nextStep = step
        draft.nextStepDate = date
        return draft
    }

    func testDateCreatesAFollowUpTaskWithoutAQuote() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer("Örnek Makina A.Ş.")

        let opportunity = try service(env).save(
            draft(step: "Keşif tarihi netleştir", date: TestCalendar.date(2026, 11, 30, 0)),
            customer: customer, existing: nil, now: now
        )

        XCTAssertTrue((opportunity.quotes ?? []).isEmpty, "Teklifsiz fırsat")
        let task = try XCTUnwrap(try nextStepTasks(env).first)
        XCTAssertEqual(task.title, "Keşif tarihi netleştir")
        XCTAssertEqual(task.dueDate, TestCalendar.date(2026, 11, 30, 9))
        XCTAssertEqual(task.customer?.id, customer.id)
        XCTAssertEqual(task.opportunity?.id, opportunity.id)
        XCTAssertFalse(task.isDone)
        XCTAssertEqual(opportunity.nextStep, "Keşif tarihi netleştir")
    }

    func testNoDateMeansNoTask() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        try service(env).save(draft(step: "Sadece not"), customer: customer, existing: nil, now: now)
        XCTAssertTrue(try nextStepTasks(env).isEmpty)
    }

    func testEmptyStepGetsGenericTitleWithOpportunityName() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        try service(env).save(draft(date: TestCalendar.date(2026, 12, 1, 0)), customer: customer, existing: nil, now: now)
        XCTAssertEqual(try nextStepTasks(env).first?.title, "Fırsat takibi: Hat 3 yenileme")
    }

    func testEditingUpdatesTheSameTaskAndClearingRemovesIt() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        let opportunity = try service(env).save(
            draft(step: "İlk", date: TestCalendar.date(2026, 11, 30, 0)), customer: customer, existing: nil, now: now
        )
        let first = try XCTUnwrap(try nextStepTasks(env).first)

        try service(env).save(
            draft(step: "İkinci", date: TestCalendar.date(2026, 12, 3, 0)), customer: customer, existing: opportunity, now: now
        )
        let all = try nextStepTasks(env)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.id, first.id)
        XCTAssertEqual(all.first?.title, "İkinci")
        XCTAssertEqual(all.first?.dueDate, TestCalendar.date(2026, 12, 3, 9))

        try service(env).save(draft(step: "İkinci", date: nil), customer: customer, existing: opportunity, now: now)
        XCTAssertTrue(try nextStepTasks(env).isEmpty)
        XCTAssertNil(opportunity.nextStepDate)
    }

    func testClosingTheOpportunityRemovesThePendingTask() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        let opportunity = try service(env).save(
            draft(step: "Ara", date: TestCalendar.date(2026, 11, 30, 0)), customer: customer, existing: nil, now: now
        )
        XCTAssertEqual(try nextStepTasks(env).count, 1)

        try service(env).setStage(opportunity, to: .won, now: now)
        XCTAssertTrue(try nextStepTasks(env).isEmpty)

        try service(env).setStage(opportunity, to: .qualified, now: now)
        XCTAssertEqual(try nextStepTasks(env).count, 1, "Açık aşamaya dönülünce takip geri gelir")
    }

    func testCompletedTaskIsNotRecreatedForTheSameDate() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        let opportunity = try service(env).save(
            draft(step: "Ara", date: TestCalendar.date(2026, 11, 30, 0)), customer: customer, existing: nil, now: now
        )
        let task = try XCTUnwrap(try nextStepTasks(env).first)
        try env.repos.tasks.complete(task, at: now)

        try service(env).save(
            draft(step: "Ara", date: TestCalendar.date(2026, 11, 30, 0)), customer: customer, existing: opportunity, now: now
        )
        XCTAssertEqual(try nextStepTasks(env).count, 1, "Tamamlanan görev yeniden açılmaz")
        XCTAssertTrue(try nextStepTasks(env).allSatisfy(\.isDone))
    }

    func testTaskShowsOnTodayAndInWidgetDataAndNotifications() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer("Örnek Makina A.Ş.", status: .passive)
        try service(env).save(
            draft(step: "Ara", date: TestCalendar.date(2026, 11, 25, 0)), customer: customer, existing: nil, now: now
        )
        let open = try env.repos.tasks.openTasks()

        let sections = TodaySections.make(from: open, now: TestCalendar.date(2026, 11, 25, 8), calendar: cal)
        XCTAssertEqual(sections.today.map(\.title), ["Ara"])

        let widget = try WidgetDataLoader.load(repositories: env.repos)
        XCTAssertEqual(widget.tasks.map(\.title), ["Ara"])
        XCTAssertEqual(widget.tasks.first?.customerName, "Örnek Makina A.Ş.")

        let snapshots = open.map {
            TaskSnapshot(id: $0.id, title: $0.title, customerName: $0.customer?.name, customerID: $0.customer?.id, dueDate: $0.dueDate)
        }
        let plan = ReminderPlanner.plan(
            tasks: snapshots, unexportedVisitsToday: 0,
            settings: ReminderSettingsSnapshot(morningSummaryEnabled: false, endOfDayEnabled: false),
            now: TestCalendar.date(2026, 11, 25, 8), calendar: cal
        )
        XCTAssertEqual(plan.map(\.body), ["Ara"])
    }

    // MARK: Fırsat ≠ ziyaret

    func testCreatingAnOpportunityCreatesNoVisitAndNothingForCRMExport() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()

        try service(env).save(
            draft(step: "Ara", date: TestCalendar.date(2026, 11, 30, 0)), customer: customer, existing: nil, now: now
        )

        XCTAssertTrue(try env.repos.visits.fetchAll().isEmpty)
        XCTAssertTrue(try env.repos.visits.unexportedVisits(on: now, calendar: cal).isEmpty)
        // Fırsat takibi görevi ziyaret değildir: ziyaret bağlantısı yok.
        XCTAssertNil(try nextStepTasks(env).first?.visit)
    }

    func testOpportunityWithoutQuotesAppearsInPipelineGroups() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        try service(env).save(draft(title: "Teklifsiz fırsat"), customer: customer, existing: nil, now: now)

        let groups = PipelineGrouping.groups(from: try env.repos.opportunities.fetchAll())

        XCTAssertEqual(groups.map(\.stage), [.lead])
        XCTAssertEqual(groups.first?.opportunities.map(\.title), ["Teklifsiz fırsat"])
    }

    func testFormModelRoundTripsNextStep() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer()
        let rules = OpportunityReminderRules(enabled: true, daysBefore: 7, reminderTime: TimeOfDay(hour: 9))
        let model = OpportunityFormModel(
            repositories: env.repos, reminderRules: rules, defaultCurrency: .tl, customer: customer, calendar: cal, now: now
        )
        model.title = "Yeni fırsat"
        model.nextStep = "Demo yap"
        model.hasNextStepDate = true
        model.nextStepDate = TestCalendar.date(2026, 12, 2, 15)
        XCTAssertTrue(model.save())

        let saved = try XCTUnwrap(model.savedOpportunity)
        XCTAssertEqual(saved.nextStep, "Demo yap")
        XCTAssertEqual(saved.nextStepDate, TestCalendar.date(2026, 12, 2, 0), "Yalnızca gün saklanır")
        XCTAssertEqual(try nextStepTasks(env).first?.dueDate, TestCalendar.date(2026, 12, 2, 9))

        let edit = OpportunityFormModel(
            repositories: env.repos, reminderRules: rules, defaultCurrency: .tl, opportunity: saved, calendar: cal, now: now
        )
        XCTAssertEqual(edit.nextStep, "Demo yap")
        XCTAssertTrue(edit.hasNextStepDate)
    }

    func testTaskSourceTitleAndIcon() {
        XCTAssertEqual(TaskSource.opportunityNextStep.title, "Fırsat sonraki adımı")
        XCTAssertFalse(TaskSource.opportunityNextStep.systemImage.isEmpty)
    }
}
