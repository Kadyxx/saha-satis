import SwiftUI

/// Ziyaret kaydı (SPEC → Ziyaret kaydı): müşteri, görüşülen kişiler, tip, tarih, sesli/yazılı not,
/// sonraki adım ve takip tarihi. `visit != nil` ise mevcut ziyareti düzenler.
struct VisitFormView: View {
    let context: AppContext
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var model: VisitFormModel
    @State private var shareText: ShareText?
    @State private var preview: SuggestionPreview?
    @State private var assistantMessage: String?
    @State private var promptCopied = false
    @State private var confirmingDiscard = false

    private struct ShareText: Identifiable {
        let id = UUID()
        let text: String
    }

    private let assistantAnchor = "assistant-anchor"

    init(
        context: AppContext,
        customer: Customer?,
        visit: Visit?,
        seed: VisitFormSeed = VisitFormSeed(),
        restoring draft: VisitFormDraft? = nil,
        onSaved: @escaping () -> Void = {}
    ) {
        self.context = context
        self.onSaved = onSaved
        _model = State(initialValue: VisitFormModel(
            repositories: context.repositories,
            reminderMinutes: context.settings.defaultReminderTime.minutesSinceMidnight,
            defaultCurrency: context.settings.defaultCurrency,
            engine: context.makeSpeechEngine(),
            customer: customer,
            visit: visit,
            seed: seed,
            draftStore: context.draftStore,
            restoring: draft
        ))
    }

    /// Yarım kalan taslaktan açar. Düzenlenen ziyaret bu arada silindiyse yeni ziyaret olarak açılır.
    init(context: AppContext, resuming draft: VisitFormDraft) {
        let visit = draft.existingVisitID.flatMap { try? context.repositories.visits.visit(id: $0) }
        self.init(context: context, customer: nil, visit: visit, restoring: draft)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    customerSection
                    contactsSection
                    VoiceNoteSection(controller: model.voice, note: $model.note)
                    assistantSection
                    topicSection
                    nextStepSection
                    opportunitySection
                    detailsSection
                }
                .task {
                    // Yalnızca ekran görüntüsü senaryosu: Claude düğmelerine kaydır.
                    guard model.seed.scrollToAssistant else { return }
                    try? await Task.sleep(for: .milliseconds(800))
                    proxy.scrollTo(assistantAnchor, anchor: .center)
                }
            }
            .scrollContentBackground(.hidden)
            .onChange(of: model.customer?.id) { model.customerChanged() }
            .background(Theme.background)
            .navigationTitle(model.isEditing ? "Ziyareti düzenle" : "Yeni ziyaret")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") {
                        model.voice.stop()
                        if model.hasUnsavedChanges {
                            confirmingDiscard = true
                        } else {
                            model.discardDraft()
                            dismiss()
                        }
                    }
                    .confirmationDialog(
                        "Kaydedilmemiş ziyaret notu silinsin mi?",
                        isPresented: $confirmingDiscard,
                        titleVisibility: .visible
                    ) {
                        Button("Sil ve çık", role: .destructive) {
                            model.discardDraft()
                            dismiss()
                        }
                        Button("Düzenlemeye dön", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        if model.save() {
                            onSaved()
                            dismiss()
                        }
                    }
                    .disabled(!model.canSave)
                }
            }
            .alert("Kaydedilemedi", isPresented: errorBinding) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
            .task {
                if model.seed.autoStartRecording {
                    await model.voice.start()
                }
                if let reply = model.seed.pastedReply {
                    try? await Task.sleep(for: .milliseconds(800))
                    preview = SuggestionPreview(suggestion: ClaudeReplyParser.parse(reply))
                }
            }
            .onDisappear { model.voice.stop() }
            .sheet(item: $shareText) { item in
                ShareSheet(text: item.text, subject: "Ziyaret notu")
            }
            .sheet(item: $preview) { item in
                ClaudePreviewView(suggestion: item.suggestion) { model.apply(item.suggestion) }
            }
        }
        .tint(Theme.brandText)
        // Kaydedilmemiş not kaydırarak yanlışlıkla kapatılmasın; çıkış "İptal" veya "Kaydet" ile.
        .interactiveDismissDisabled(model.hasUnsavedChanges)
        // Tüm taslağı her çizimde kurup karşılaştırmak yerine alan başına ucuz karşılaştırma.
        .onChange(of: model.note) { model.scheduleDraftSave() }
        .onChange(of: model.topic) { model.scheduleDraftSave() }
        .onChange(of: model.nextStep) { model.scheduleDraftSave() }
        .onChange(of: model.rawTranscript) { model.scheduleDraftSave() }
        .onChange(of: model.voice.partialText) { model.scheduleDraftSave() }
        .onChange(of: model.date) { model.scheduleDraftSave() }
        .onChange(of: model.type) { model.scheduleDraftSave() }
        .onChange(of: model.nextStepDate) { model.scheduleDraftSave() }
        .onChange(of: model.hasNextStepDate) { model.scheduleDraftSave() }
        .onChange(of: model.selectedContactIDs) { model.scheduleDraftSave() }
        .onChange(of: model.opportunityLink) { model.scheduleDraftSave() }
        .onChange(of: model.customer?.id) { model.scheduleDraftSave() }
        // Claude uygulamasına geçerken olduğu gibi arka plana gidişte beklemeden yaz.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            model.flushDraft()
        }
        // Form "Kaydet"/"İptal" dışında kapandıysa (ör. altındaki ekran kapandı) taslak sorulsun.
        .onDisappear {
            guard !model.isFinished else { return }
            model.voice.stop()
            model.flushDraft()
            context.checkForPendingDraft()
        }
    }

    // MARK: - Bölümler

    private var customerSection: some View {
        Section {
            if model.isEditing {
                LabeledContent("Müşteri", value: model.customer?.name ?? "—")
            } else {
                NavigationLink {
                    CustomerPickerView(repository: context.repositories.customers, selection: $model.customer)
                } label: {
                    LabeledContent("Müşteri", value: model.customer?.name ?? "Seçiniz")
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private var contactsSection: some View {
        if model.customer != nil {
            Section("Görüşülen kişiler") {
                if model.contacts.isEmpty {
                    Text("Bu müşteride kayıtlı kişi yok.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(model.contacts) { contact in
                        Button {
                            model.toggleContact(contact)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(contact.fullName)
                                        .foregroundStyle(Theme.textPrimary)
                                    if !contact.title.isEmpty {
                                        Text(contact.title)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: model.selectedContactIDs.contains(contact.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(model.selectedContactIDs.contains(contact.id) ? Theme.brandText : Theme.textSecondary)
                            }
                        }
                        .accessibilityAddTraits(model.selectedContactIDs.contains(contact.id) ? .isSelected : [])
                    }
                }
            }
            .listRowBackground(Theme.surface)
        }
    }

    /// Görüşme notunun altı: "Claude ile düzenle" (paylaş + panoya kopyala) ve "Claude cevabını yapıştır".
    private var assistantSection: some View {
        Section {
            Button { askAssistant() } label: {
                Label("Claude ile düzenle", systemImage: "sparkles")
            }
            .disabled(!model.canAskAssistant)
            Button { pasteReply() } label: {
                Label("Claude cevabını yapıştır", systemImage: "doc.on.clipboard")
            }
            .id(assistantAnchor)
            if let assistantMessage {
                Text(assistantMessage)
                    .font(.callout)
                    .foregroundStyle(Theme.overdue)
            }
            if !model.rawTranscript.isEmpty && model.rawTranscript != model.note {
                DisclosureGroup("Ham not (saklanıyor)") {
                    Text(model.rawTranscript)
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
            }
        } footer: {
            Text(promptCopied
                 ? "Metin panoya da kopyalandı. Claude'un cevabını kopyalayıp \"Claude cevabını yapıştır\"a dokunun."
                 : "Paylaşım menüsünden Claude uygulamasını seçin; cevabı kopyalayıp buraya yapıştırın. Müşteri seçilmeli ve not dolu olmalı.")
        }
        .listRowBackground(Theme.surface)
    }

    private func askAssistant() {
        model.voice.stop()
        assistantMessage = nil
        let input = model.assistantInput(instruction: context.settings.claudeInstruction)
        Task { @MainActor in
            do {
                switch try await context.noteAssistant.request(input) {
                case .handoff(let text):
                    UIPasteboard.general.string = text
                    promptCopied = true
                    shareText = ShareText(text: text)
                case .suggestion(let suggestion):
                    preview = SuggestionPreview(suggestion: suggestion)
                }
            } catch {
                assistantMessage = "Not düzenlenemedi: \(error.localizedDescription)"
            }
        }
    }

    private func pasteReply() {
        let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            assistantMessage = "Panoda metin yok. Claude'un cevabını kopyalayıp tekrar deneyin."
        } else if ShareToClaudeAssistant.isOwnPrompt(text) {
            assistantMessage = "Panoda hâlâ Claude'a gönderilen metin var. Önce Claude'un cevabını kopyalayın."
        } else {
            assistantMessage = nil
            preview = SuggestionPreview(suggestion: ClaudeReplyParser.parse(text))
        }
    }

    private var topicSection: some View {
        Section {
            FormTextField(title: "Konu", text: $model.topic)
            let suggestions = model.topicSuggestions
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Önceki konular")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { suggestion in
                                Button { model.topic = suggestion } label: {
                                    Text(suggestion)
                                        .font(.footnote)
                                        .foregroundStyle(Theme.brandText)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Theme.brand.opacity(0.2), in: Capsule())
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Konu")
        } footer: {
            Text("İsteğe bağlı. CRM raporunda \"Konu\" satırına yazılır.")
        }
        .listRowBackground(Theme.surface)
    }

    /// "Fırsata bağla": müşterinin açık fırsatlarından biriyle ilişki kurar; kayıt oluşturmaz.
    @ViewBuilder
    private var opportunitySection: some View {
        if model.customer != nil {
            Section {
                Picker("Fırsat", selection: $model.opportunityLink) {
                    Text("Bağlama").tag(OpportunityLink.none)
                    ForEach(model.availableOpportunities) { opportunity in
                        Text(opportunity.title).tag(OpportunityLink.existing(opportunity.id))
                    }
                }
            } header: {
                Text("Fırsat")
            } footer: {
                Text("İsteğe bağlı. Ziyareti var olan bir fırsata bağlarsanız fırsatın detayında görünür; yeni fırsat oluşturmaz. Fırsatlar Fırsat/Teklif sekmesinden açılır.")
            }
            .listRowBackground(Theme.surface)
        }
    }

    private var detailsSection: some View {
        Section("Ziyaret") {
            Picker("Ziyaret tipi", selection: $model.type) {
                ForEach(VisitType.allCases, id: \.self) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)
            DatePicker("Tarih", selection: $model.date)
        }
        .listRowBackground(Theme.surface)
    }


    private var nextStepSection: some View {
        Section {
            FormMultilineField(title: "Sonraki adım", text: $model.nextStep, lines: 1...3)
            Toggle("Takip tarihi belirle", isOn: $model.hasNextStepDate)
            if model.hasNextStepDate {
                DatePicker("Takip tarihi", selection: $model.nextStepDate, displayedComponents: .date)
            }
        } header: {
            Text("Sonraki adım")
        } footer: {
            if model.hasNextStepDate {
                Text("Seçilen günde hatırlatma saatinde bir takip görevi oluşur.")
            }
        }
        .listRowBackground(Theme.surface)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}
/// Görüşme notu: büyük mikrofon butonu (başlat / duraklat / devam / bitir), canlı metin, izin/durum mesajları ve
/// altında not metni. Sesli not parçaları nota eklenir; metin istenildiği gibi düzenlenir.
struct VoiceNoteSection: View {
    let controller: VoiceNoteController
    @Binding var note: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            micControl
            if controller.isRecording {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Theme.action)
                        .frame(width: 10, height: 10)
                    Text(controller.partialText.isEmpty ? "Dinleniyor…" : controller.partialText)
                        .foregroundStyle(controller.partialText.isEmpty ? Theme.textSecondary : Theme.textPrimary)
                }
                .accessibilityElement(children: .combine)
            }
            statusMessage
            FormMultilineField(title: "Görüşme notu", text: $note, lines: 5...14)
        } header: {
            Text("Görüşme notu")
        } footer: {
            Text("Mikrofon izni vermeseniz de notu klavyeyle yazabilirsiniz.")
        }
        .listRowBackground(Theme.surface)
    }

    /// Ortada büyük, yuvarlak mikrofon butonu; kayıt sırasında halkalı (aktif) ve yanında Duraklat / Bitir.
    @ViewBuilder
    private var micControl: some View {
        VStack(spacing: 10) {
            micButton
            Text(micCaption)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(controller.isRecording ? Theme.overdue : Theme.textPrimary)
            if controller.state == .recording || controller.state == .paused {
                HStack(spacing: 12) {
                    if controller.state == .recording {
                        Button { controller.pause() } label: {
                            Label("Duraklat", systemImage: "pause.fill")
                                .fixedSize()
                        }
                        .buttonStyle(.bordered)
                    }
                    Button { controller.stop() } label: {
                        Label("Bitir", systemImage: "stop.fill")
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var micButton: some View {
        Button {
            switch controller.state {
            case .recording: controller.pause()
            default: Task { await controller.start() }
            }
        } label: {
            ZStack {
                if controller.isRecording {
                    Circle()
                        .stroke(Theme.action.opacity(0.35), lineWidth: 6)
                        .frame(width: 88, height: 88)
                }
                Circle()
                    .fill(Theme.action)
                    .frame(width: 72, height: 72)
                Image(systemName: "mic.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.onAction)
            }
            .frame(width: 92, height: 92)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(micCaption)
    }

    private var micCaption: String {
        switch controller.state {
        case .recording: return "Dinleniyor — duraklatmak için dokunun"
        case .paused: return "Devam etmek için dokunun"
        default: return "Konuşmaya başlamak için dokunun"
        }
    }

    @ViewBuilder
    private var statusMessage: some View {
        switch controller.state {
        case .permissionDenied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Mikrofon veya konuşma tanıma izni verilmedi. Notu klavyeyle yazabilirsiniz.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                Button("İzinleri Ayarlar'dan aç") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.borderless)
            }
        case .unavailable:
            Text("Konuşma tanıma bu cihazda şu anda kullanılamıyor. Notu klavyeyle yazabilirsiniz.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
        case .failed(let message):
            Text("Sesli not durdu: \(message). Notu klavyeyle yazabilir veya tekrar deneyebilirsiniz.")
                .font(.callout)
                .foregroundStyle(Theme.overdue)
        case .idle, .recording, .paused:
            EmptyView()
        }
    }
}
