import Foundation
import SwiftUI

/// Kullanıcı tanımlı müşteri değerlendirme seçeneği (Ayarlar → Değerlendirme seçenekleri).
/// `id`, müşteride saklanan anahtardır (`Customer.ratingRaw`); yeniden adlandırma/renk/sıklık değişince müşteriler
/// etkilenmez. Varsayılanlar eski sabit enum'un ham değerlerini (important / promising / weak) anahtar olarak kullanır,
/// bu yüzden mevcut veri olduğu gibi çalışır. Liste sırası öncelik sırasıdır (ilk = en öncelikli).
struct RatingOption: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    /// `RatingPalette` anahtarı.
    var colorKey: String
    /// Son ziyaretten kaç gün sonra ziyaret hatırlatması oluşacağı.
    var visitFrequencyDays: Int

    init(id: String = RatingOption.makeID(), name: String, colorKey: String, visitFrequencyDays: Int) {
        self.id = id
        self.name = name
        self.colorKey = colorKey
        self.visitFrequencyDays = visitFrequencyDays
    }

    var rating: CustomerRating { CustomerRating(id: id) }

    static let allowedDays = 1...730
    static let fallbackDays = 60

    static func makeID() -> String { UUID().uuidString.lowercased() }

    /// Varsayılan üç seçenek ve mevcut sıklıklar (Önemli 30, Potansiyelli 60, Zayıf 120 gün).
    static func defaults(important: Int = 30, promising: Int = 60, weak: Int = 120) -> [RatingOption] {
        [
            RatingOption(id: CustomerRating.important.id, name: "Önemli", colorKey: "orange", visitFrequencyDays: important),
            RatingOption(id: CustomerRating.promising.id, name: "Potansiyelli", colorKey: "teal", visitFrequencyDays: promising),
            RatingOption(id: CustomerRating.weak.id, name: "Zayıf", colorKey: "gray", visitFrequencyDays: weak)
        ]
    }

    /// Listede olmayan bir anahtar için (ör. başka bir yedekten gelen) yedek seçenek.
    static func unknown(_ rating: CustomerRating) -> RatingOption {
        RatingOption(id: rating.id, name: "Tanımsız", colorKey: "gray", visitFrequencyDays: fallbackDays)
    }

    /// Ad karşılaştırma anahtarı (büyük/küçük harf, Türkçe karakter ve boşluk duyarsız).
    static func nameKey(_ name: String) -> String {
        DistrictCatalog.normalize(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Ad boş değil ve diğer seçeneklerden biriyle aynı değil.
    static func isValidName(_ name: String, among others: [RatingOption]) -> Bool {
        let key = nameKey(name)
        return !key.isEmpty && !others.contains { nameKey($0.name) == key }
    }
}

/// Değerlendirme rozeti renk paleti (anahtar → zemin/yazı rengi). Beyaz/açık yazı ile okunur kontrast için koyu tonlar.
enum RatingPalette {
    struct Swatch: Identifiable, Equatable {
        let key: String
        let title: String
        let background: Color
        let foreground: Color
        var id: String { key }
    }

    static let swatches: [Swatch] = [
        Swatch(key: "orange", title: "Turuncu", background: Theme.action, foreground: Theme.onAction),
        Swatch(key: "teal", title: "Turkuaz", background: Theme.brand, foreground: Theme.onBrand),
        Swatch(key: "gray", title: "Gri", background: Theme.ratingWeak, foreground: Theme.onBrand),
        Swatch(key: "blue", title: "Mavi", background: Color(red: 0.11, green: 0.37, blue: 0.66), foreground: .white),
        Swatch(key: "green", title: "Yeşil", background: Color(red: 0.18, green: 0.49, blue: 0.20), foreground: .white),
        Swatch(key: "red", title: "Kırmızı", background: Color(red: 0.70, green: 0.15, blue: 0.12), foreground: .white),
        Swatch(key: "purple", title: "Mor", background: Color(red: 0.42, green: 0.25, blue: 0.63), foreground: .white),
        Swatch(key: "brown", title: "Kahverengi", background: Color(red: 0.45, green: 0.29, blue: 0.14), foreground: .white)
    ]

    static var keys: [String] { swatches.map(\.key) }

    /// Bilinmeyen anahtar gri döner.
    static func swatch(for key: String) -> Swatch {
        swatches.first { $0.key == key } ?? swatches[2]
    }
}
