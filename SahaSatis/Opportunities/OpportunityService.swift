import Foundation

/// Fırsat formunun ürettiği değerler.
struct OpportunityDraft: Equatable {
    var title = ""
    var details = ""
    var estimatedValue: Double = 0
    var currency: Currency = .tl
    var stage: OpportunityStage = .lead
    var expectedCloseDate: Date?
    /// Yalnızca `stage == .lost` iken kaydedilir.
    var lostReason = ""
    /// Sonraki adım ve takip tarihi (tarih seçilince açık fırsatlar için görev oluşur).
    var nextStep = ""
    var nextStepDate: Date?
}

/// Fırsat iş kuralları (Repository'lerin üstünde): kaydetme, aşama değiştirme, silme ve her birinde
/// kapanış hatırlatmasını eşitleme (`OpportunityReminderService`).
@MainActor
struct OpportunityService {
    let repositories: Repositories
    let reminderRules: OpportunityReminderRules
    var calendar: Calendar = .current

    private var reminders: OpportunityReminderService {
        OpportunityReminderService(repositories: repositories, rules: reminderRules, calendar: calendar)
    }

    @discardableResult
    func save(_ draft: OpportunityDraft, customer: Customer, existing: Opportunity?, now: Date = Date()) throws -> Opportunity {
        let opportunity: Opportunity
        if let existing {
            opportunity = existing
            apply(draft, to: opportunity)
            opportunity.customer = customer
            try repositories.opportunities.update(opportunity)
        } else {
            opportunity = Opportunity(title: "")
            apply(draft, to: opportunity)
            try repositories.opportunities.add(opportunity, customer: customer)
        }
        try reminders.refresh(opportunity, now: now)
        try syncNextStepTask(for: opportunity)
        return opportunity
    }

    /// Aşamayı değiştirir. `lost` için sebep kaydedilir; Kazanıldı/Kaybedildi olunca bekleyen kapanış
    /// hatırlatması silinir, açık bir aşamaya geri dönülürse (tarih gelecekteyse) yeniden kurulur.
    func setStage(_ opportunity: Opportunity, to stage: OpportunityStage, lostReason: String? = nil, now: Date = Date()) throws {
        let reason = lostReason.map(VisitText.singleLine)
        try repositories.opportunities.setStage(opportunity, to: stage, lostReason: reason)
        try reminders.refresh(opportunity, now: now)
        try syncNextStepTask(for: opportunity)
    }

    func delete(_ opportunity: Opportunity) throws {
        try repositories.opportunities.delete(opportunity)
    }

    private func apply(_ draft: OpportunityDraft, to opportunity: Opportunity) {
        opportunity.title = VisitText.singleLine(draft.title)
        opportunity.details = draft.details.trimmingCharacters(in: .whitespacesAndNewlines)
        opportunity.estimatedValue = max(draft.estimatedValue, 0)
        opportunity.currency = draft.currency
        opportunity.stage = draft.stage
        opportunity.expectedCloseDate = draft.expectedCloseDate
        opportunity.lostReason = draft.stage == .lost ? VisitText.singleLine(draft.lostReason) : ""
        opportunity.nextStep = VisitText.singleLine(draft.nextStep)
        opportunity.nextStepDate = draft.nextStepDate.map { calendar.startOfDay(for: $0) }
    }

    // MARK: - Sonraki adım takibi

    /// Takip görevinin başlığı: sonraki adım metni; boşsa fırsat başlığıyla genel bir ifade.
    static func nextStepTaskTitle(for opportunity: Opportunity) -> String {
        let step = VisitText.singleLine(opportunity.nextStep)
        if !step.isEmpty { return step }
        let name = VisitText.singleLine(opportunity.title)
        return name.isEmpty ? "Fırsat takibi" : "Fırsat takibi: \(name)"
    }

    /// Fırsatın takip tarihine göre tek bir açık `opportunityNextStep` görevi tutar:
    /// - tarih yok veya fırsat kapalı (Kazanıldı/Kaybedildi) → bekleyen görev silinir,
    /// - tarih var → görev oluşturulur / başlığı ve vadesi güncellenir (vade = gün + hatırlatma saati),
    /// - kullanıcı o vadenin görevini tamamladıysa aynı vade için yenisi açılmaz.
    /// Bu görev ziyaret oluşturmaz ve CRM aktarımına girmez (yalnızca takip hatırlatmasıdır).
    func syncNextStepTask(for opportunity: Opportunity) throws {
        let mine = try repositories.tasks.fetchAll().filter {
            $0.source == .opportunityNextStep && $0.opportunity?.id == opportunity.id
        }
        let open = mine.filter { !$0.isDone }

        guard opportunity.stage.isOpen, let day = opportunity.nextStepDate else {
            for task in open { try repositories.tasks.delete(task) }
            return
        }
        let due = reminderRules.reminderTime.date(on: day, calendar: calendar)
        let title = Self.nextStepTaskTitle(for: opportunity)

        if let first = open.first {
            for duplicate in open.dropFirst() { try repositories.tasks.delete(duplicate) }
            var changed = false
            if first.title != title { first.title = title; changed = true }
            if first.dueDate != due { first.dueDate = due; changed = true }
            if first.customer?.id != opportunity.customer?.id { first.customer = opportunity.customer; changed = true }
            if changed { try repositories.tasks.update(first) }
        } else if !mine.contains(where: { $0.dueDate == due }) {
            let task = FollowUpTask(title: title, dueDate: due, source: .opportunityNextStep)
            try repositories.tasks.add(task, customer: opportunity.customer, quote: nil, visit: nil, opportunity: opportunity)
        }
    }
}
