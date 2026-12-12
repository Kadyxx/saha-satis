import Foundation

// SwiftData + CloudKit için modellerde bu enum'lar ham String olarak (`...Raw`) saklanır;
// modeller üzerinde güvenli erişim için `status`, `rating` gibi hesaplanan özellikler vardır.
// (`CustomerRating` istisnadır: kullanıcı tanımlı seçeneklerin anahtarıdır, bkz. `RatingOption`.)
// Arayüz metinleri (`title`) Türkçe, kod tanımlayıcıları İngilizcedir.

enum CustomerStatus: String, Codable, CaseIterable, Sendable {
    case current
    case potential
    case passive

    var title: String {
        switch self {
        case .current: return "Mevcut"
        case .potential: return "Aday"
        case .passive: return "Pasif"
        }
    }
}

/// Müşteri değerlendirmesinin anahtarı. Değerlendirme seçenekleri kullanıcı tarafından düzenlenebilir
/// (Ayarlar → Değerlendirme seçenekleri, `RatingOption`); müşteride yalnızca bu anahtar (`Customer.ratingRaw`) saklanır.
/// Varsayılan üç seçeneğin anahtarları eski sabit enum'un ham değerleriyle aynıdır (veri göçü gerekmez).
struct CustomerRating: Hashable, Identifiable, Sendable {
    let id: String

    init(id: String) { self.id = id }

    /// Anahtar (eski enum ile uyum için `rawValue` adı da var).
    var rawValue: String { id }

    static let important = CustomerRating(id: "important")
    static let promising = CustomerRating(id: "promising")
    static let weak = CustomerRating(id: "weak")
}

enum VisitType: String, Codable, CaseIterable, Sendable {
    case visit
    case phone
    case online

    var title: String {
        switch self {
        case .visit: return "Yüz yüze"
        case .phone: return "Telefon"
        case .online: return "Online"
        }
    }
}

enum Currency: String, Codable, CaseIterable, Sendable {
    case tl = "TRY"
    case usd = "USD"
    case eur = "EUR"

    var code: String { rawValue }

    /// Arayüzde gösterilen kısa ad: TL, USD, EUR.
    var displayName: String {
        switch self {
        case .tl: return "TL"
        case .usd: return "USD"
        case .eur: return "EUR"
        }
    }

    var symbol: String {
        switch self {
        case .tl: return "₺"
        case .usd: return "$"
        case .eur: return "€"
        }
    }
}

enum OpportunityStage: String, Codable, CaseIterable, Sendable {
    case lead
    case qualified
    case quoted
    case negotiation
    case won
    case lost

    var title: String {
        switch self {
        case .lead: return "Yeni"
        case .qualified: return "Nitelikli"
        case .quoted: return "Teklif verildi"
        case .negotiation: return "Pazarlık"
        case .won: return "Kazanıldı"
        case .lost: return "Kaybedildi"
        }
    }

    var isOpen: Bool { self != .won && self != .lost }
}

enum QuoteStatus: String, Codable, CaseIterable, Sendable {
    case draft
    case sent
    case followUp
    case won
    case lost

    var title: String {
        switch self {
        case .draft: return "Taslak"
        case .sent: return "Gönderildi"
        case .followUp: return "Takipte"
        case .won: return "Kazanıldı"
        case .lost: return "Kaybedildi"
        }
    }

    var isClosed: Bool { self == .won || self == .lost }

    /// Müşteriden yanıt beklenen durumlar (Gönderildi, Takipte): takip ve geçerlilik hatırlatmaları yalnızca bunlarda vardır.
    var isPending: Bool { self == .sent || self == .followUp }
}

enum LifecycleStatus: String, Codable, CaseIterable, Sendable {
    case active
    case activeMature
    case endOfLife
    case discontinued

    var title: String {
        switch self {
        case .active: return "Aktif"
        case .activeMature: return "Aktif (olgun)"
        case .endOfLife: return "Üretim sonu"
        case .discontinued: return "Üretimden kalktı"
        }
    }

    /// "Migrasyon fırsatı" etiketi için: ömrünü tamamlayan veya üretimi duran ürünler.
    var isMigrationCandidate: Bool { self == .endOfLife || self == .discontinued }
}

enum TaskSource: String, Codable, CaseIterable, Sendable {
    case manual
    case visitNextStep
    case quoteFollowUp
    case quoteExpiry
    case visitFrequency
    case opportunityClose
    /// Fırsatın "Sonraki adım" + "Takip tarihi" alanlarından doğan görev (teklifsiz fırsat takibi).
    case opportunityNextStep

    var title: String {
        switch self {
        case .manual: return "Elle eklendi"
        case .visitNextStep: return "Ziyaret sonraki adımı"
        case .quoteFollowUp: return "Teklif takibi"
        case .quoteExpiry: return "Teklif geçerlilik uyarısı"
        case .visitFrequency: return "Ziyaret sıklığı"
        case .opportunityClose: return "Fırsat kapanış tarihi"
        case .opportunityNextStep: return "Fırsat sonraki adımı"
        }
    }
}
