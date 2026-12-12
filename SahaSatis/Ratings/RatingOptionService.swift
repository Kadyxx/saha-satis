import Foundation

enum RatingOptionError: Error, Equatable, LocalizedError {
    case invalidName
    case lastOption
    case needsTarget
    case invalidTarget
    case unknownOption

    var errorDescription: String? {
        switch self {
        case .invalidName: return "Ad boş olamaz ve başka bir seçenekle aynı olamaz."
        case .lastOption: return "Son değerlendirme seçeneği silinemez."
        case .needsTarget: return "Bu seçeneği kullanan müşteriler var; önce hangi seçeneğe taşınacağını seçin."
        case .invalidTarget: return "Müşterilerin taşınacağı seçenek geçerli değil."
        case .unknownOption: return "Seçenek bulunamadı."
        }
    }
}

/// Değerlendirme seçenekleri iş kuralları (Ayarlar → Değerlendirme seçenekleri): ekleme, düzenleme, silme.
/// Seçenekler `AppSettings.ratingOptions` içindedir; müşteriler yalnızca seçeneğin anahtarını (`ratingRaw`) tutar.
/// Kullanımdaki bir seçenek silinirken müşteriler seçilen başka bir seçeneğe taşınır, veri kaybolmaz.
@MainActor
struct RatingOptionService {
    let repositories: Repositories
    let settings: AppSettings

    /// Bu seçeneği kullanan müşteri sayısı.
    func customerCount(for option: RatingOption) throws -> Int {
        try repositories.customers.fetchAll().filter { $0.ratingRaw == option.id }.count
    }

    /// Listenin sonuna yeni seçenek ekler.
    @discardableResult
    func add(name: String, colorKey: String, days: Int) throws -> RatingOption {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RatingOption.isValidName(trimmed, among: settings.ratingOptions) else { throw RatingOptionError.invalidName }
        let option = RatingOption(
            name: trimmed,
            colorKey: RatingPalette.keys.contains(colorKey) ? colorKey : "gray",
            visitFrequencyDays: Self.clampDays(days)
        )
        settings.ratingOptions.append(option)
        return option
    }

    /// Ad, renk ve sıklığı günceller (anahtar değişmez; müşteriler etkilenmez).
    func update(_ edited: RatingOption) throws {
        guard let index = settings.ratingOptions.firstIndex(where: { $0.id == edited.id }) else {
            throw RatingOptionError.unknownOption
        }
        let others = settings.ratingOptions.filter { $0.id != edited.id }
        let trimmed = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RatingOption.isValidName(trimmed, among: others) else { throw RatingOptionError.invalidName }
        var option = edited
        option.name = trimmed
        option.visitFrequencyDays = Self.clampDays(edited.visitFrequencyDays)
        if !RatingPalette.keys.contains(option.colorKey) { option.colorKey = "gray" }
        settings.ratingOptions[index] = option
    }

    /// Seçeneği siler. Kullanan müşteri varsa `target` zorunludur ve müşteriler ona taşınır (tek kayıt işleminde);
    /// taşıma başarısız olursa seçenek silinmez. Son seçenek silinemez.
    func delete(_ option: RatingOption, moveCustomersTo target: RatingOption?) throws {
        guard settings.ratingOptions.contains(where: { $0.id == option.id }) else { throw RatingOptionError.unknownOption }
        guard settings.ratingOptions.count > 1 else { throw RatingOptionError.lastOption }

        let affected = try repositories.customers.fetchAll().filter { $0.ratingRaw == option.id }
        if !affected.isEmpty {
            guard let target else { throw RatingOptionError.needsTarget }
            guard target.id != option.id, settings.ratingOptions.contains(where: { $0.id == target.id }) else {
                throw RatingOptionError.invalidTarget
            }
            let now = Date()
            for customer in affected {
                customer.ratingRaw = target.id
                customer.updatedAt = now
            }
            // Tek kayıt: bağlam değişikliklerin hepsini birlikte yazar.
            try repositories.customers.update(affected[0])
        }
        settings.ratingOptions.removeAll { $0.id == option.id }
    }

    static func clampDays(_ days: Int) -> Int {
        min(max(days, RatingOption.allowedDays.lowerBound), RatingOption.allowedDays.upperBound)
    }
}
