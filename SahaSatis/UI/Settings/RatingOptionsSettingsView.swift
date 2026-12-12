import SwiftUI

private enum RatingEditTarget: Identifiable {
    case new
    case edit(RatingOption)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let option): return option.id
        }
    }
}

/// Ayarlar → Değerlendirme seçenekleri: ekle, yeniden adlandır, sil, sırala, renk seç ve ziyaret sıklığı (gün).
/// Kullanımdaki bir seçenek silinirken müşterilerin taşınacağı seçenek sorulur.
struct RatingOptionsSettingsView: View {
    @ObservedObject var settings: AppSettings

    @EnvironmentObject private var context: AppContext
    @State private var editing: RatingEditTarget?
    @State private var deleting: RatingOption?
    @State private var deletingCount = 0
    @State private var errorMessage: String?

    private var service: RatingOptionService {
        RatingOptionService(repositories: context.repositories, settings: settings)
    }

    var body: some View {
        List {
            Section {
                ForEach(settings.ratingOptions) { option in
                    Button { editing = .edit(option) } label: { row(option) }
                        .buttonStyle(.plain)
                }
                .onMove { settings.ratingOptions.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    if let index = offsets.first, settings.ratingOptions.indices.contains(index) {
                        requestDelete(settings.ratingOptions[index])
                    }
                }
            } header: {
                Text("Seçenekler")
            } footer: {
                Text("Sıra önceliktir: haftalık plan önerilerinde üstteki seçenekler önce gelir. Sıralamak için Düzenle'ye dokunup satırları sürükleyin.")
            }
            .listRowBackground(Theme.surface)

            Section {
                Button { editing = .new } label: {
                    Label("Seçenek ekle", systemImage: "plus.circle")
                }
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Değerlendirme seçenekleri")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(item: $editing) { target in
            RatingOptionEditorView(target: target, options: settings.ratingOptions, service: service)
        }
        .confirmationDialog(
            deleteTitle, isPresented: deleteBinding, titleVisibility: .visible, presenting: deleting
        ) { option in
            if deletingCount == 0 {
                Button("Sil", role: .destructive) { perform(option, target: nil) }
            } else {
                ForEach(settings.ratingOptions.filter { $0.id != option.id }) { target in
                    Button("\(target.name) seçeneğine taşı ve sil") { perform(option, target: target) }
                }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { option in
            if deletingCount == 0 {
                Text("\"\(option.name)\" seçeneğini kullanan müşteri yok.")
            } else {
                Text("\(deletingCount) müşteri \"\(option.name)\" seçeneğini kullanıyor. Hangi seçeneğe taşınsın?")
            }
        }
        .alert("Hata", isPresented: errorBinding) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func row(_ option: RatingOption) -> some View {
        let swatch = RatingPalette.swatch(for: option.colorKey)
        return HStack(spacing: 12) {
            Circle().fill(swatch.background).frame(width: 18, height: 18)
            Text(option.name).foregroundStyle(Theme.textPrimary)
            Spacer()
            Text("\(option.visitFrequencyDays) gün")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.textSecondary)
        }
        .contentShape(Rectangle())
    }

    private var deleteTitle: String { "Seçenek silinsin mi?" }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func requestDelete(_ option: RatingOption) {
        guard settings.ratingOptions.count > 1 else {
            errorMessage = RatingOptionError.lastOption.errorDescription
            return
        }
        do {
            deletingCount = try service.customerCount(for: option)
            deleting = option
        } catch {
            errorMessage = "Müşteriler okunamadı: \(error.localizedDescription)"
        }
    }

    private func perform(_ option: RatingOption, target: RatingOption?) {
        do {
            try service.delete(option, moveCustomersTo: target)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Seçenek ekleme/düzenleme formu: ad, renk (palet), ziyaret sıklığı.
private struct RatingOptionEditorView: View {
    let target: RatingEditTarget
    let options: [RatingOption]
    let service: RatingOptionService

    @Environment(\.dismiss) private var dismiss
    @State private var draft: RatingOption
    @State private var customerCount = 0
    @State private var errorMessage: String?

    init(target: RatingEditTarget, options: [RatingOption], service: RatingOptionService) {
        self.target = target
        self.options = options
        self.service = service
        switch target {
        case .new:
            _draft = State(initialValue: RatingOption(name: "", colorKey: "blue", visitFrequencyDays: 60))
        case .edit(let option):
            _draft = State(initialValue: option)
        }
    }

    private var isNew: Bool {
        if case .new = target { return true }
        return false
    }

    private var others: [RatingOption] { options.filter { $0.id != draft.id } }
    private var isValid: Bool { RatingOption.isValidName(draft.name, among: others) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ad") {
                    FormTextField(title: "Değerlendirme adı", text: $draft.name)
                    if !draft.name.trimmingCharacters(in: .whitespaces).isEmpty, !isValid {
                        Text("Bu ad başka bir seçenekte kullanılıyor.")
                            .font(.footnote)
                            .foregroundStyle(Theme.overdue)
                    }
                }
                .listRowBackground(Theme.surface)

                Section("Renk") {
                    colorGrid
                    preview
                }
                .listRowBackground(Theme.surface)

                Section {
                    Stepper(value: $draft.visitFrequencyDays, in: RatingOption.allowedDays, step: 5) {
                        Text("Ziyaret sıklığı: \(draft.visitFrequencyDays) gün")
                    }
                } header: {
                    Text("Ziyaret sıklığı")
                } footer: {
                    Text("Son ziyaretten bu kadar gün geçen müşteriler için ziyaret hatırlatması oluşur.")
                }
                .listRowBackground(Theme.surface)

                if !isNew {
                    Section {
                        LabeledContent("Kullanan müşteri", value: "\(customerCount)")
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(isNew ? "Yeni seçenek" : "Seçeneği düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") { save() }.disabled(!isValid)
                }
            }
            .task {
                if case .edit(let option) = target { customerCount = (try? service.customerCount(for: option)) ?? 0 }
            }
            .alert("Hata", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(Theme.brandText)
    }

    private var colorGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
            ForEach(RatingPalette.swatches) { swatch in
                Button { draft.colorKey = swatch.key } label: {
                    Circle()
                        .fill(swatch.background)
                        .frame(width: 36, height: 36)
                        .overlay {
                            if draft.colorKey == swatch.key {
                                Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(swatch.foreground)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(swatch.title)
                .accessibilityAddTraits(draft.colorKey == swatch.key ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private var preview: some View {
        let swatch = RatingPalette.swatch(for: draft.colorKey)
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        return LabeledContent("Önizleme") {
            Text(name.isEmpty ? "Ad" : name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(swatch.foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(swatch.background, in: Capsule())
        }
    }

    private func save() {
        do {
            if isNew {
                try service.add(name: draft.name, colorKey: draft.colorKey, days: draft.visitFrequencyDays)
            } else {
                try service.update(draft)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
