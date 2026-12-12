import Combine
import Foundation

/// Gün içinde saat:dakika (ör. 09:00). Ayarlarda dakika cinsinden saklanır.
struct TimeOfDay: Equatable, Hashable, Sendable {
    var hour: Int
    var minute: Int

    init(hour: Int, minute: Int = 0) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    init(minutes: Int) {
        let clamped = min(max(minutes, 0), 24 * 60 - 1)
        self.init(hour: clamped / 60, minute: clamped % 60)
    }

    init(date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        self.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    var minutesSinceMidnight: Int { hour * 60 + minute }

    /// Verilen günün bu saatindeki `Date`.
    func date(on day: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }
}

/// "3, 7, 14" gibi virgüllü gün listesini ayrıştırır/biçimler (teklif takip günleri).
enum DayListFormat {
    /// Rakam olmayan her şey ayraçtır; 1–365 dışı ve tekrarlayan değerler atılır; artan sıralı döner.
    static func parse(_ text: String) -> [Int] {
        let numbers = text
            .split { !$0.isASCII || !$0.isNumber }
            .compactMap { Int($0) }
            .filter { (1...365).contains($0) }
        return Array(Set(numbers)).sorted()
    }

    static func format(_ days: [Int]) -> String {
        days.map(String.init).joined(separator: ", ")
    }
}

/// Kullanıcı ayarları. SPEC: UserDefaults, App Group altında (widget de okuyabilsin).
/// `ObservableObject`: Ayarlar ekranı ve ayara bağlı ekranlar değişiklikte yenilenir; her değişiklik
/// anında UserDefaults'a yazılır. Hiç ayarlanmamış değerler SPEC'teki varsayılanlardır.
final class AppSettings: ObservableObject {
    // MARK: Varsayılanlar (SPEC → Hatırlatma motoru ve ayarlar)

    /// İlk kullanıcının sorumlu bölgesi (SPEC → Amaç ve kapsam). Yeni kullanıcı kendi listesini ayarlar.
    static let defaultCities = [
        "Çanakkale", "Balıkesir", "Bursa", "Bilecik",
        "Yalova", "Eskişehir", "Kütahya", "Afyonkarahisar"
    ]
    static let defaultReminderTime = TimeOfDay(hour: 9)
    static let defaultMorningSummaryTime = TimeOfDay(hour: 8)
    static let defaultEndOfDayTime = TimeOfDay(hour: 18)
    static let defaultQuoteFollowUpDays = [3, 7]
    static let defaultQuoteExpiryWarningDays = 3
    static let defaultOpportunityCloseReminderDays = 7
    /// "Claude ile düzenle" talimatı (ham not ve bağlam bunun altına eklenir).
    static let defaultClaudeInstruction = """
    Aşağıdaki ham saha ziyareti notunu CRM'e girilecek hale getir. Cevabın yalnızca şu şablondan oluşsun; başka açıklama, selamlama veya biçimlendirme (kalın yazı, madde işareti, kod bloğu) ekleme:

    Konu: ...
    Özet: ...
    Sonraki adım: ...
    Takip tarihi: GG.AA.YYYY (yoksa boş)

    Kurallar:
    - Konu tek satırlık kısa bir başlık olsun.
    - Özet, CRM'e girilecek resmi ve kısa bir Türkçe paragraf olsun; ürün katalog numaraları korunsun (ör. 1756-L71).
    - Notta olmayan bilgi ekleme.
    - Sonraki adım yoksa boş bırak.
    - Takip tarihini GG.AA.YYYY biçiminde yaz; "haftaya salı" gibi ifadeleri bugünün tarihine göre hesapla; tarih yoksa boş bırak.
    """

    private enum Key {
        static let fullName = "profile.fullName"
        static let jobTitle = "profile.jobTitle"
        static let responsibleCities = "responsibleCities"
        static let reminderTime = "reminders.defaultTimeMinutes"
        static let morningEnabled = "reminders.morningSummary.enabled"
        static let morningTime = "reminders.morningSummary.timeMinutes"
        static let endOfDayEnabled = "reminders.endOfDay.enabled"
        static let endOfDayTime = "reminders.endOfDay.timeMinutes"
        static let weekend = "reminders.weekendNotifications"
        static let freqImportant = "reminders.visitFrequencyDays.important"
        static let freqPromising = "reminders.visitFrequencyDays.promising"
        static let freqWeak = "reminders.visitFrequencyDays.weak"
        static let ratingOptions = "ratings.options"
        static let followUpDays = "reminders.quoteFollowUpDays"
        static let expiryEnabled = "reminders.quoteExpiry.enabled"
        static let expiryDays = "reminders.quoteExpiry.daysBefore"
        static let oppCloseEnabled = "reminders.opportunityClose.enabled"
        static let oppCloseDays = "reminders.opportunityClose.daysBefore"
        static let currency = "general.defaultCurrency"
        static let crmEmail = "export.crmEmail"
        static let cityPlan = "weekPlan.cities"
        static let productFamilies = "installedBase.productFamilies"
        static let claudeInstruction = "assistant.claudeInstruction"
        static let lastBackupAt = "backup.lastAt"
    }

    private let defaults: UserDefaults

    // MARK: Profil (giriş gelene kadar yerel kayıt)

    @Published var fullName: String { didSet { defaults.set(fullName, forKey: Key.fullName) } }
    @Published var jobTitle: String { didSet { defaults.set(jobTitle, forKey: Key.jobTitle) } }

    // MARK: Bölge

    /// Sıralı şehir listesi. Boş liste bilinçli bir seçimdir ve boş olarak saklanır;
    /// yalnızca hiç ayarlanmamışsa `defaultCities` kullanılır.
    @Published var responsibleCities: [String] { didSet { defaults.set(responsibleCities, forKey: Key.responsibleCities) } }

    // MARK: Hatırlatmalar

    @Published var defaultReminderTime: TimeOfDay {
        didSet { defaults.set(defaultReminderTime.minutesSinceMidnight, forKey: Key.reminderTime) }
    }
    @Published var morningSummaryEnabled: Bool { didSet { defaults.set(morningSummaryEnabled, forKey: Key.morningEnabled) } }
    @Published var morningSummaryTime: TimeOfDay {
        didSet { defaults.set(morningSummaryTime.minutesSinceMidnight, forKey: Key.morningTime) }
    }
    @Published var endOfDayReminderEnabled: Bool { didSet { defaults.set(endOfDayReminderEnabled, forKey: Key.endOfDayEnabled) } }
    @Published var endOfDayReminderTime: TimeOfDay {
        didSet { defaults.set(endOfDayReminderTime.minutesSinceMidnight, forKey: Key.endOfDayTime) }
    }
    @Published var weekendNotificationsEnabled: Bool { didSet { defaults.set(weekendNotificationsEnabled, forKey: Key.weekend) } }

    /// Değerlendirme seçenekleri (ad, renk, ziyaret sıklığı; sıra = öncelik). Hiç kaydedilmemişse varsayılan üç seçenek
    /// (eski sıklık ayarları korunur). Müşteriler yalnızca seçeneğin `id`'sini tutar.
    @Published var ratingOptions: [RatingOption] {
        didSet { defaults.set(try? JSONEncoder().encode(ratingOptions), forKey: Key.ratingOptions) }
    }

    /// Teklif gönderiminden kaç gün sonra takip hatırlatılacağı (varsayılan 3 ve 7).
    @Published var quoteFollowUpDays: [Int] { didSet { defaults.set(quoteFollowUpDays, forKey: Key.followUpDays) } }
    @Published var quoteExpiryWarningEnabled: Bool { didSet { defaults.set(quoteExpiryWarningEnabled, forKey: Key.expiryEnabled) } }
    @Published var quoteExpiryWarningDays: Int { didSet { defaults.set(quoteExpiryWarningDays, forKey: Key.expiryDays) } }

    /// Fırsatın beklenen kapanış tarihinden kaç gün önce hatırlatılacağı (varsayılan 7).
    @Published var opportunityCloseReminderEnabled: Bool { didSet { defaults.set(opportunityCloseReminderEnabled, forKey: Key.oppCloseEnabled) } }
    @Published var opportunityCloseReminderDays: Int { didSet { defaults.set(opportunityCloseReminderDays, forKey: Key.oppCloseDays) } }

    // MARK: Genel

    /// Yeni fırsat ve tekliflerin varsayılan para birimi.
    @Published var defaultCurrency: Currency { didSet { defaults.set(defaultCurrency.rawValue, forKey: Key.currency) } }

    // MARK: Dışa aktarma

    @Published var crmEmail: String { didSet { defaults.set(crmEmail, forKey: Key.crmEmail) } }

    // MARK: Haftalık şehir planı

    /// Gün anahtarı (`yyyy-MM-dd`) → o gün gidilecek şehirler. Boş/yok = plan yok. Eski haftalar silinir (`WeekPlan`).
    @Published var cityPlan: [String: [String]] { didSet { defaults.set(cityPlan, forKey: Key.cityPlan) } }

    // MARK: Kurulu baz

    /// Ürün aileleri (ad + varsayılan yaşam döngüsü). Hiç kaydedilmemişse örnek aileler; boş liste bilinçli seçimdir.
    @Published var productFamilies: [ProductFamily] {
        didSet { defaults.set(try? JSONEncoder().encode(productFamilies), forKey: Key.productFamilies) }
    }

    // MARK: Yedekleme

    /// Bu cihazda en son tamamlanan yedeklemenin zamanı (yedek dosyasına girmez).
    @Published var lastBackupAt: Date? { didSet { defaults.set(lastBackupAt, forKey: Key.lastBackupAt) } }

    // MARK: Yardımcı

    /// Claude'a gönderilen talimat. Varsayılana eşitse saklanmaz (ileride varsayılan iyileşirse kullanıcıya da gelsin).
    @Published var claudeInstruction: String {
        didSet {
            if claudeInstruction == Self.defaultClaudeInstruction {
                defaults.removeObject(forKey: Key.claudeInstruction)
            } else {
                defaults.set(claudeInstruction, forKey: Key.claudeInstruction)
            }
        }
    }

    // MARK: Başlatma

    init(defaults: UserDefaults = AppSettings.sharedDefaults) {
        self.defaults = defaults

        func time(_ key: String, _ fallback: TimeOfDay) -> TimeOfDay {
            (defaults.object(forKey: key) as? Int).map { TimeOfDay(minutes: $0) } ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            (defaults.object(forKey: key) as? Bool) ?? fallback
        }
        func number(_ key: String, _ fallback: Int) -> Int {
            (defaults.object(forKey: key) as? Int) ?? fallback
        }

        fullName = defaults.string(forKey: Key.fullName) ?? ""
        jobTitle = defaults.string(forKey: Key.jobTitle) ?? ""
        responsibleCities = defaults.stringArray(forKey: Key.responsibleCities) ?? Self.defaultCities
        defaultReminderTime = time(Key.reminderTime, Self.defaultReminderTime)
        morningSummaryEnabled = flag(Key.morningEnabled, true)
        morningSummaryTime = time(Key.morningTime, Self.defaultMorningSummaryTime)
        endOfDayReminderEnabled = flag(Key.endOfDayEnabled, true)
        endOfDayReminderTime = time(Key.endOfDayTime, Self.defaultEndOfDayTime)
        // Varsayılan kapalı: sabah özeti "her iş günü" ve görevler iş günlerine kayar (SPEC); açmak kullanıcıya bırakıldı.
        weekendNotificationsEnabled = flag(Key.weekend, false)
        // Eski sürümde sıklıklar üç ayrı anahtardaydı; seçenekler hiç kaydedilmediyse onlardan türetilir.
        ratingOptions = defaults.data(forKey: Key.ratingOptions)
            .flatMap { try? JSONDecoder().decode([RatingOption].self, from: $0) }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? RatingOption.defaults(
                important: number(Key.freqImportant, 30),
                promising: number(Key.freqPromising, 60),
                weak: number(Key.freqWeak, 120)
            )
        quoteFollowUpDays = (defaults.array(forKey: Key.followUpDays) as? [Int]) ?? Self.defaultQuoteFollowUpDays
        quoteExpiryWarningEnabled = flag(Key.expiryEnabled, true)
        quoteExpiryWarningDays = number(Key.expiryDays, Self.defaultQuoteExpiryWarningDays)
        opportunityCloseReminderEnabled = flag(Key.oppCloseEnabled, true)
        opportunityCloseReminderDays = number(Key.oppCloseDays, Self.defaultOpportunityCloseReminderDays)
        defaultCurrency = defaults.string(forKey: Key.currency).flatMap(Currency.init(rawValue:)) ?? .tl
        crmEmail = defaults.string(forKey: Key.crmEmail) ?? ""
        claudeInstruction = defaults.string(forKey: Key.claudeInstruction) ?? Self.defaultClaudeInstruction
        lastBackupAt = defaults.object(forKey: Key.lastBackupAt) as? Date
        cityPlan = (defaults.dictionary(forKey: Key.cityPlan) as? [String: [String]]) ?? [:]
        productFamilies = defaults.data(forKey: Key.productFamilies)
            .flatMap { try? JSONDecoder().decode([ProductFamily].self, from: $0) } ?? ProductFamily.defaults
    }

    /// App Group paylaşımlı UserDefaults. Grup kimliği Info.plist'teki `AppGroupID` anahtarından gelir
    /// (project.yml → APP_GROUP_ID; uygulama ve widget'ta tanımlı); bulunamazsa standart UserDefaults.
    static var sharedDefaults: UserDefaults {
        if let groupID = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String,
           !groupID.isEmpty,
           let shared = UserDefaults(suiteName: groupID) {
            return shared
        }
        return .standard
    }
}

// MARK: - Değerlendirme seçenekleri

extension AppSettings {
    /// Anahtara karşılık gelen seçenek; listede yoksa "Tanımsız" yedeği.
    func option(for rating: CustomerRating) -> RatingOption {
        ratingOptions.first { $0.id == rating.id } ?? RatingOption.unknown(rating)
    }

    /// Öncelik sırası (0 = en öncelikli); listede olmayan en sonda.
    func ratingRank(_ rating: CustomerRating) -> Int {
        ratingOptions.firstIndex { $0.id == rating.id } ?? ratingOptions.count
    }

    /// Seçici için seçenekler; müşterinin mevcut değerlendirmesi listede yoksa (silinmiş/bilinmeyen) o da eklenir.
    func pickerOptions(including rating: CustomerRating?) -> [RatingOption] {
        guard let rating, !ratingOptions.contains(where: { $0.id == rating.id }) else { return ratingOptions }
        return ratingOptions + [RatingOption.unknown(rating)]
    }

    func visitFrequencyDays(forRatingID id: String) -> Int? {
        ratingOptions.first { $0.id == id }?.visitFrequencyDays
    }

    func setVisitFrequencyDays(_ days: Int, forRatingID id: String) {
        guard let index = ratingOptions.firstIndex(where: { $0.id == id }) else { return }
        ratingOptions[index].visitFrequencyDays = days
    }

    /// Varsayılan seçeneklerin sıklıkları (kısayol; seçenekler düzenlendiyse ilgili seçenek yoksa varsayılan değer döner).
    var visitFrequencyImportantDays: Int {
        get { visitFrequencyDays(forRatingID: CustomerRating.important.id) ?? 30 }
        set { setVisitFrequencyDays(newValue, forRatingID: CustomerRating.important.id) }
    }
    var visitFrequencyPromisingDays: Int {
        get { visitFrequencyDays(forRatingID: CustomerRating.promising.id) ?? 60 }
        set { setVisitFrequencyDays(newValue, forRatingID: CustomerRating.promising.id) }
    }
    var visitFrequencyWeakDays: Int {
        get { visitFrequencyDays(forRatingID: CustomerRating.weak.id) ?? 120 }
        set { setVisitFrequencyDays(newValue, forRatingID: CustomerRating.weak.id) }
    }
}
