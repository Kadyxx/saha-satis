import SwiftUI

/// Değerlendirme rozeti: ad, renk ve yazı rengi Ayarlar'daki seçenekten gelir (`AppSettings.ratingOptions`).
/// `AppSettings` uygulama kökünde ortama konur; seçenek yeniden adlandırılınca/renklenince rozetler kendiliğinden güncellenir.
struct RatingBadge: View {
    let rating: CustomerRating

    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let option = settings.option(for: rating)
        let swatch = RatingPalette.swatch(for: option.colorKey)
        Text(option.name)
            .font(.caption.weight(.semibold))
            .foregroundStyle(swatch.foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(swatch.background, in: Capsule())
    }
}

/// Küçük etiket (ör. "Migrasyon fırsatı").
struct TagLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.onBrand)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.brand, in: Capsule())
    }
}
