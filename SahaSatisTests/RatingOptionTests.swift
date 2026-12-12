import SwiftUI
import XCTest
@testable import SahaSatis

/// Düzenlenebilir değerlendirme seçenekleri: varsayılanlar/göç, kalıcılık, ekleme-silme-taşıma ve kullanım yerleri.
@MainActor
final class RatingOptionTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeSettings(_ defaults: UserDefaults? = nil) -> SahaSatis.AppSettings {
        SahaSatis.AppSettings(defaults: defaults ?? makeDefaults())
    }

    // MARK: Varsayılanlar ve göç

    func testDefaultsMatchOldEnumAndFrequencies() {
        let options = makeSettings().ratingOptions
        XCTAssertEqual(options.map(\.id), ["important", "promising", "weak"])
        XCTAssertEqual(options.map(\.name), ["Önemli", "Potansiyelli", "Zayıf"])
        XCTAssertEqual(options.map(\.visitFrequencyDays), [30, 60, 120])
    }

    func testLegacyFrequencySettingsAreMigratedIntoOptions() {
        let defaults = makeDefaults()
        defaults.set(21, forKey: "reminders.visitFrequencyDays.important")
        defaults.set(45, forKey: "reminders.visitFrequencyDays.promising")
        defaults.set(90, forKey: "reminders.visitFrequencyDays.weak")

        let settings = makeSettings(defaults)

        XCTAssertEqual(settings.ratingOptions.map(\.visitFrequencyDays), [21, 45, 90])
        XCTAssertEqual(settings.visitFrequencyImportantDays, 21)
    }

    func testExistingCustomerKeysKeepWorking() throws {
        let env = try TestEnv()
        let customer = try env.makeCustomer("Eski Veri", rating: .important)
        XCTAssertEqual(customer.ratingRaw, "important")
        XCTAssertEqual(makeSettings().option(for: customer.rating).name, "Önemli")
    }

    func testOptionsPersistAndReload() {
        let defaults = makeDefaults()
        let settings = makeSettings(defaults)
        settings.ratingOptions = [
            RatingOption(id: "vip", name: "VIP", colorKey: "red", visitFrequencyDays: 14),
            RatingOption(id: "important", name: "Önemli", colorKey: "blue", visitFrequencyDays: 30)
        ]

        let reloaded = makeSettings(defaults)

        XCTAssertEqual(reloaded.ratingOptions, settings.ratingOptions)
        XCTAssertEqual(reloaded.ratingRank(CustomerRating(id: "vip")), 0)
        XCTAssertEqual(reloaded.ratingRank(.weak), 2, "Listede olmayan en sonda")
    }

    func testUnknownRatingFallsBackToPlaceholder() {
        let option = makeSettings().option(for: CustomerRating(id: "silinmis"))
        XCTAssertEqual(option.name, "Tanımsız")
        XCTAssertEqual(option.visitFrequencyDays, RatingOption.fallbackDays)
        let picker = makeSettings().pickerOptions(including: CustomerRating(id: "silinmis"))
        XCTAssertEqual(picker.count, 4)
        XCTAssertEqual(makeSettings().pickerOptions(including: .weak).count, 3)
    }

    func testPaletteHasDefaultsAndFallsBackToGray() {
        for option in RatingOption.defaults() {
            XCTAssertTrue(RatingPalette.keys.contains(option.colorKey))
        }
        XCTAssertEqual(RatingPalette.swatch(for: "yok").key, "gray")
        XCTAssertEqual(Set(RatingPalette.keys).count, RatingPalette.keys.count)
    }

    func testNameValidation() {
        let others = RatingOption.defaults()
        XCTAssertFalse(RatingOption.isValidName("  ", among: others))
        XCTAssertFalse(RatingOption.isValidName("ÖNEMLİ", among: others), "Büyük/küçük harf ve Türkçe karakter duyarsız")
        XCTAssertTrue(RatingOption.isValidName("Stratejik", among: others))
    }

    // MARK: Servis

    private func makeService(_ env: TestEnv) -> (RatingOptionService, SahaSatis.AppSettings) {
        let settings = makeSettings()
        return (RatingOptionService(repositories: env.repos, settings: settings), settings)
    }

    func testAddRenameReorderAndColor() throws {
        let env = try TestEnv()
        let (service, settings) = makeService(env)

        let vip = try service.add(name: "  VIP ", colorKey: "purple", days: 14)
        XCTAssertEqual(settings.ratingOptions.last, vip)
        XCTAssertEqual(vip.name, "VIP")
        XCTAssertThrowsError(try service.add(name: "vip", colorKey: "red", days: 10)) {
            XCTAssertEqual($0 as? RatingOptionError, .invalidName)
        }

        var edited = vip
        edited.name = "Çok Önemli"
        edited.colorKey = "green"
        edited.visitFrequencyDays = 7
        try service.update(edited)
        XCTAssertEqual(settings.option(for: vip.rating).name, "Çok Önemli")
        XCTAssertEqual(settings.option(for: vip.rating).visitFrequencyDays, 7)
        XCTAssertEqual(settings.option(for: vip.rating).colorKey, "green")
        XCTAssertEqual(vip.id, settings.option(for: vip.rating).id, "Yeniden adlandırma anahtarı değiştirmez")

        settings.ratingOptions.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(settings.ratingOptions.first?.id, vip.id)
        XCTAssertEqual(settings.ratingRank(vip.rating), 0)
    }

    func testRenameKeepsCustomersOnTheSameOption() throws {
        let env = try TestEnv()
        let (service, settings) = makeService(env)
        let customer = try env.makeCustomer("Müşteri", rating: .weak)
        var weak = settings.option(for: .weak)
        weak.name = "Düşük öncelik"
        try service.update(weak)
        XCTAssertEqual(settings.option(for: customer.rating).name, "Düşük öncelik")
    }

    func testDeleteUnusedOptionNeedsNoTarget() throws {
        let env = try TestEnv()
        let (service, settings) = makeService(env)
        try env.makeCustomer("A", rating: .important)

        try service.delete(settings.option(for: .weak), moveCustomersTo: nil)

        XCTAssertEqual(settings.ratingOptions.map(\.id), ["important", "promising"])
    }

    func testDeleteUsedOptionRequiresTargetAndMovesCustomers() throws {
        let env = try TestEnv()
        let (service, settings) = makeService(env)
        let a = try env.makeCustomer("A", rating: .weak)
        let b = try env.makeCustomer("B", rating: .weak)
        let other = try env.makeCustomer("C", rating: .important)
        let weak = settings.option(for: .weak)
        XCTAssertEqual(try service.customerCount(for: weak), 2)

        XCTAssertThrowsError(try service.delete(weak, moveCustomersTo: nil)) {
            XCTAssertEqual($0 as? RatingOptionError, .needsTarget)
        }
        XCTAssertThrowsError(try service.delete(weak, moveCustomersTo: weak)) {
            XCTAssertEqual($0 as? RatingOptionError, .invalidTarget)
        }
        XCTAssertEqual(settings.ratingOptions.count, 3, "Hata varsa hiçbir şey değişmez")
        XCTAssertEqual(a.rating, .weak)

        try service.delete(weak, moveCustomersTo: settings.option(for: .promising))

        XCTAssertEqual(settings.ratingOptions.map(\.id), ["important", "promising"])
        XCTAssertEqual(a.rating, .promising)
        XCTAssertEqual(b.rating, .promising)
        XCTAssertEqual(other.rating, .important)
        XCTAssertEqual(try service.customerCount(for: settings.option(for: .promising)), 2)
    }

    func testLastOptionCannotBeDeleted() throws {
        let env = try TestEnv()
        let (service, settings) = makeService(env)
        settings.ratingOptions = [RatingOption(id: "tek", name: "Tek", colorKey: "gray", visitFrequencyDays: 30)]
        XCTAssertThrowsError(try service.delete(settings.ratingOptions[0], moveCustomersTo: nil)) {
            XCTAssertEqual($0 as? RatingOptionError, .lastOption)
        }
    }

    // MARK: Kullanım yerleri

    func testVisitFrequencyRulesUseOptionDaysAndOrder() {
        let options = [
            RatingOption(id: "vip", name: "VIP", colorKey: "red", visitFrequencyDays: 10),
            RatingOption(id: "important", name: "Önemli", colorKey: "orange", visitFrequencyDays: 30)
        ]
        let rules = VisitFrequencyRules(options: options, reminderTime: TimeOfDay(hour: 9))
        XCTAssertEqual(rules.days(for: CustomerRating(id: "vip")), 10)
        XCTAssertEqual(rules.days(for: .important), 30)
        XCTAssertEqual(rules.days(for: .weak), RatingOption.fallbackDays, "Listede olmayan için yedek")
        XCTAssertEqual(rules.rank(CustomerRating(id: "vip")), 0)
        XCTAssertEqual(rules.rank(.weak), 2)
    }

    func testVisitFrequencyTaskUsesCustomOptionDays() async throws {
        let env = try TestEnv()
        let settings = makeSettings()
        settings.ratingOptions = [RatingOption(id: "vip", name: "VIP", colorKey: "red", visitFrequencyDays: 10)]
        let customer = Customer(name: "VIP Müşteri", city: "Bursa", status: .current, rating: CustomerRating(id: "vip"))
        customer.createdAt = TestCalendar.date(2026, 11, 1)
        try env.repos.customers.add(customer)
        customer.createdAt = TestCalendar.date(2026, 11, 1)

        try VisitFrequencyService(repositories: env.repos, rules: settings.visitFrequencyRules, calendar: TestCalendar.utc)
            .sync(now: TestCalendar.date(2026, 11, 5))

        let task = try XCTUnwrap(try env.repos.tasks.tasks(for: customer).first)
        XCTAssertEqual(task.dueDate, TestCalendar.date(2026, 11, 11, 9), "1 Kasım + 10 gün, 09:00")
    }

    func testCustomerSearchAndRegionFilterUseCustomRating() throws {
        let env = try TestEnv()
        let vip = CustomerRating(id: "vip")
        try env.makeCustomer("Sıradan", rating: .promising)
        let special = try env.makeCustomer("Özel", rating: vip)

        XCTAssertEqual(try env.repos.customers.search(CustomerFilter(rating: vip)).map(\.name), ["Özel"])

        var filter = RegionFilter()
        filter.rating = vip
        let context = RegionContext(rules: VisitFrequencyRules())
        XCTAssertTrue(filter.matches(special, context: context))
    }

    func testBackupRoundTripKeepsOptions() {
        let source = makeSettings()
        source.ratingOptions = [
            RatingOption(id: "vip", name: "VIP", colorKey: "red", visitFrequencyDays: 14),
            RatingOption(id: "weak", name: "Zayıf", colorKey: "gray", visitFrequencyDays: 99)
        ]
        let backup = BackupSettings(source)

        let target = makeSettings()
        backup.apply(to: target)

        XCTAssertEqual(target.ratingOptions, source.ratingOptions)
        XCTAssertEqual(BackupSettings(target), backup)
    }

    func testOldBackupWithoutOptionsLeavesThemUnchanged() {
        let target = makeSettings()
        target.ratingOptions = [RatingOption(id: "vip", name: "VIP", colorKey: "red", visitFrequencyDays: 14)]
        BackupSettings().apply(to: target)
        XCTAssertEqual(target.ratingOptions.map(\.id), ["vip"])
    }
}
