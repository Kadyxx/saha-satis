import XCTest
@testable import SahaSatis

/// Excel (.xlsx) ve genişletilmiş CSV içe aktarma: şablon başlıkları, sayfa seçimi, telefon, unvan/değerlendirme/not.
@MainActor
final class XLSXImportTests: XCTestCase {
    private let cities = ["Bursa", "Balıkesir", "Yalova"]

    // MARK: Sayfa seçimi ve hücreler

    func testReadsOnlyMusterilerSheetWhenPresent() throws {
        let sheet = try XLSXReader.read(XLSXFixtures.customersSheet)
        XCTAssertEqual(sheet.name, "Müşteriler")
        XCTAssertEqual(sheet.rows.first?.first, "Firma Adı *")
        XCTAssertFalse(sheet.rows.flatMap { $0 }.contains("Yanlış Firma"), "Özet sayfası okunmamalı")
    }

    func testFallsBackToFirstSheet() throws {
        let sheet = try XLSXReader.read(XLSXFixtures.firstSheetOnly)
        XCTAssertEqual(sheet.name, "Liste")
        XCTAssertEqual(sheet.rows.count, 2)
        XCTAssertFalse(sheet.rows.flatMap { $0 }.contains("Okunmaz"))
    }

    func testBlankRowsAreSkippedAndColumnsKeepPosition() throws {
        let sheet = try XLSXReader.read(XLSXFixtures.customersSheet)
        // Başlık + 4 veri satırı (boş satır atlandı)
        XCTAssertEqual(sheet.rows.count, 5)
        // "Üçüncü Döküm": İlçe..Adres boş, telefon 7. sütunda
        let third = try XCTUnwrap(sheet.rows.first { $0.first == "Üçüncü Döküm" })
        XCTAssertEqual(third[2], "")
        XCTAssertEqual(third[6], "5321234569")
    }

    func testPhoneTextKeepsLeadingZero() throws {
        let sheet = try XLSXReader.read(XLSXFixtures.customersSheet)
        let second = try XCTUnwrap(sheet.rows.first { $0.first == "Örnek Gıda Ltd. Şti." })
        XCTAssertEqual(second[6], "05321234568")
        let first = try XCTUnwrap(sheet.rows.first { $0.first == "Örnek Metal Sanayi A.Ş." })
        XCTAssertEqual(first[6], "0532 123 45 67")
    }

    func testNotAnExcelFileThrows() {
        XCTAssertThrowsError(try XLSXReader.read(Data("bu bir excel değil".utf8))) { error in
            XCTAssertEqual(error as? XLSXImportError, .notAnExcelFile)
        }
    }

    func testHelpers() {
        XCTAssertEqual(XLSXReader.columnIndex("A"), 0)
        XCTAssertEqual(XLSXReader.columnIndex("L"), 11)
        XCTAssertEqual(XLSXReader.columnIndex("AA"), 26)
        XCTAssertNil(XLSXReader.columnIndex(""))
        XCTAssertEqual(XLSXReader.numberText("5321234569"), "5321234569")
        XCTAssertEqual(XLSXReader.numberText("5321234569.0"), "5321234569")
        XCTAssertEqual(XLSXReader.numberText("5.321234569E9"), "5321234569")
        XCTAssertEqual(XLSXReader.numberText("12.5"), "12.5")
        XCTAssertEqual(XLSXReader.numberText("abc"), "abc")
    }

    // MARK: Oturum

    func testSessionFromExcelFile() throws {
        let session = try ImportSession.load(fileName: "musteriler.xlsx", data: XLSXFixtures.customersSheet)
        XCTAssertTrue(session.isExcel)
        XCTAssertEqual(session.sheetName, "Müşteriler")
        XCTAssertEqual(session.rows.count, 5)
    }

    func testOldXlsFormatGivesClearMessage() {
        XCTAssertThrowsError(try ImportSession.load(fileName: "eski.xls", data: Data([0xD0, 0xCF, 0x11, 0xE0]))) { error in
            XCTAssertTrue(error.localizedDescription.contains(".xlsx"))
        }
    }

    func testCSVStillWorksThroughLoad() throws {
        let session = try ImportSession.load(fileName: "a.csv", data: Data("Firma;Şehir\nA Ltd.;Bursa\n".utf8))
        XCTAssertFalse(session.isExcel)
        XCTAssertEqual(session.rows.count, 2)
    }

    // MARK: Başlık eşleme

    func testTemplateHeadersMapIgnoringStarAndSpaces() {
        let headers = ["Firma Adı *", "Şehir *", "İlçe", "OSB", "Sektör", "Adres", "Telefon", "E-posta",
                       "Yetkili Kişi", "Yetkili Unvanı", "Değerlendirme", "Not"]
        let mapping = ColumnMapper.autoMap(headers: headers)
        XCTAssertEqual(mapping[.name], 0)
        XCTAssertEqual(mapping[.city], 1)
        XCTAssertEqual(mapping[.district], 2)
        XCTAssertEqual(mapping[.zone], 3)
        XCTAssertEqual(mapping[.sector], 4)
        XCTAssertEqual(mapping[.address], 5)
        XCTAssertEqual(mapping[.phone], 6)
        XCTAssertEqual(mapping[.email], 7)
        XCTAssertEqual(mapping[.contact], 8)
        XCTAssertEqual(mapping[.contactTitle], 9)
        XCTAssertEqual(mapping[.rating], 10)
        XCTAssertEqual(mapping[.note], 11)
    }

    func testContactTitleColumnIsNotTakenAsContactOrName() {
        // Yalnızca "Yetkili Unvanı" olan dosyada kişi/firma sütunu sanılmamalı.
        let mapping = ColumnMapper.autoMap(headers: ["Firma", "Şehir", "Yetkili Unvanı"])
        XCTAssertEqual(mapping[.contactTitle], 2)
        XCTAssertNil(mapping[.contact])
        XCTAssertEqual(mapping[.name], 0)
    }

    // MARK: Uçtan uca (Excel → kayıtlar)

    private func importFixture(
        policy: ConflictPolicy = .skip, selected: CustomerRating = .promising, env: TestEnv
    ) throws -> ImportResult {
        let session = try ImportSession.load(fileName: "musteriler.xlsx", data: XLSXFixtures.customersSheet)
        let mapping = ColumnMapper.autoMap(headers: session.headers)
        let records = CustomerImporter.records(rows: session.rows, mapping: mapping)
        let items = CustomerImporter.plan(records: records, existing: try env.repos.customers.fetchAll(), regionCities: cities)
        return try CustomerImporter.apply(
            items, policy: policy, rating: selected, regionCities: cities, repositories: env.repos
        )
    }

    func testExcelImportCreatesCustomersContactsRatingsAndNotes() throws {
        let env = try TestEnv()
        let result = try importFixture(env: env)
        XCTAssertEqual(result.added, 4)

        let all = try env.repos.customers.fetchAll()
        let metal = try XCTUnwrap(all.first { $0.name == "Örnek Metal Sanayi A.Ş." })
        XCTAssertEqual(metal.rating, .important)
        XCTAssertEqual(metal.notes, "Yıllık bakım anlaşması görüşülecek")
        XCTAssertEqual(metal.district, "Nilüfer")
        let contact = try XCTUnwrap(try env.repos.contacts.contacts(for: metal).first)
        XCTAssertEqual(contact.fullName, "Ali Veli")
        XCTAssertEqual(contact.title, "Satın alma müdürü")
        XCTAssertEqual(contact.phone, "0532 123 45 67")
        XCTAssertEqual(contact.email, "info@ornek-metal.example")

        let gida = try XCTUnwrap(all.first { $0.name == "Örnek Gıda Ltd. Şti." })
        XCTAssertEqual(gida.rating, .weak)
        XCTAssertEqual(try env.repos.contacts.contacts(for: gida).first?.phone, "05321234568")
    }

    func testUnknownOrEmptyRatingUsesPreviewSelection() throws {
        let env = try TestEnv()
        _ = try importFixture(selected: .weak, env: env)
        let all = try env.repos.customers.fetchAll()
        let third = try XCTUnwrap(all.first { $0.name == "Üçüncü Döküm" })
        XCTAssertEqual(third.rating, .weak, "Tanınmayan değer → önizlemede seçilen")
        XCTAssertEqual(third.notes, "Not var")
        // Sayı hücresindeki telefonun baştaki 0'ı geri gelir.
        let phone = try env.repos.contacts.contacts(for: third).first?.phone
        XCTAssertEqual(phone, "05321234569")
        // Büyük harf + Türkçe İ eşleşir
        let fourth = try XCTUnwrap(all.first { $0.name == "Dördüncü Makina" })
        XCTAssertEqual(fourth.rating, .promising)
    }

    func testUnrecognizedRatingCountForPreview() throws {
        let session = try ImportSession.load(fileName: "m.xlsx", data: XLSXFixtures.customersSheet)
        let records = CustomerImporter.records(rows: session.rows, mapping: ColumnMapper.autoMap(headers: session.headers))
        let items = CustomerImporter.plan(records: records, existing: [], regionCities: cities)
        XCTAssertEqual(CustomerImporter.unrecognizedRatingCount(items, options: RatingOption.defaults()), 1)
    }

    func testRatingResolvesCustomOptionNames() {
        let options = RatingOption.defaults() + [RatingOption(id: "vip", name: "VIP Müşteri", colorKey: "red", visitFrequencyDays: 14)]
        XCTAssertEqual(CustomerImporter.resolveRating("vip müşteri", options: options), CustomerRating(id: "vip"))
        XCTAssertEqual(CustomerImporter.resolveRating("ÖNEMLİ", options: options), .important)
        XCTAssertNil(CustomerImporter.resolveRating("", options: options))
        XCTAssertNil(CustomerImporter.resolveRating("Hiçbiri", options: options))
    }

    func testUpdatePolicyOverwritesRatingAndAppendsNote() throws {
        let env = try TestEnv()
        let existing = Customer(name: "Örnek Metal Sanayi A.Ş.", city: "Bursa", rating: .weak, notes: "Eski not")
        try env.repos.customers.add(existing)

        let result = try importFixture(policy: .update, env: env)

        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(existing.rating, .important)
        XCTAssertEqual(existing.notes, "Eski not\nYıllık bakım anlaşması görüşülecek")
    }

    // MARK: CSV'de yeni sütunlar ve telefon

    func testCSVSupportsTitleRatingAndNote() throws {
        let csv = "Firma;Şehir;Yetkili Kişi;Yetkili Unvanı;Değerlendirme;Not;Telefon\nCSV Metal;Bursa;Veli Kaya;Mühendis;Önemli;Acele;5551112233\n"
        let rows = CSVParser.parse(csv, delimiter: ";")
        let records = CustomerImporter.records(rows: rows, mapping: ColumnMapper.autoMap(headers: rows[0]))
        XCTAssertEqual(records.first?.contactTitle, "Mühendis")
        XCTAssertEqual(records.first?.ratingText, "Önemli")
        XCTAssertEqual(records.first?.note, "Acele")
        XCTAssertEqual(records.first?.phone, "05551112233")

        let env = try TestEnv()
        let items = CustomerImporter.plan(records: records, existing: [], regionCities: cities)
        try CustomerImporter.apply(items, policy: .skip, rating: .weak, regionCities: cities, repositories: env.repos)
        let customer = try XCTUnwrap(try env.repos.customers.fetchAll().first)
        XCTAssertEqual(customer.rating, .important)
        XCTAssertEqual(customer.notes, "Acele")
        XCTAssertEqual(try env.repos.contacts.contacts(for: customer).first?.title, "Mühendis")
    }

    func testNormalizePhone() {
        XCTAssertEqual(CustomerImporter.normalizePhone("5321234569"), "05321234569")
        XCTAssertEqual(CustomerImporter.normalizePhone("05321234569"), "05321234569")
        XCTAssertEqual(CustomerImporter.normalizePhone("0532 123 45 69"), "0532 123 45 69")
        XCTAssertEqual(CustomerImporter.normalizePhone("+90 532 123 45 69"), "+90 532 123 45 69")
        XCTAssertEqual(CustomerImporter.normalizePhone("123456"), "123456")
        XCTAssertEqual(CustomerImporter.normalizePhone(""), "")
    }

    func testTemplateIncludesNewColumns() throws {
        let session = try XCTUnwrap(ImportSession.make(fileName: "t.csv", data: CustomerCSVTemplate.data))
        let mapping = ColumnMapper.autoMap(headers: session.headers)
        XCTAssertNotNil(mapping[.contactTitle])
        XCTAssertNotNil(mapping[.rating])
        XCTAssertNotNil(mapping[.note])
    }
}
