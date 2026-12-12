import SwiftUI
import UIKit

/// Ayarlar → Bildirimler: izin durumu, "Test bildirimi gönder (10 sn sonra)" ve sistemde bekleyen bildirimler.
/// Gerçek cihazda "bildirim gelmiyor" sorununu ayırt etmek için: izin yok mu, plan boş mu, sistem reddetti mi?
struct NotificationSettingsSection: View {
    @EnvironmentObject private var context: AppContext

    var body: some View {
        NotificationSettingsContent(reminders: context.reminders, settings: context.settings)
    }
}

struct NotificationSettingsContent: View {
    @ObservedObject var reminders: ReminderScheduler
    @ObservedObject var settings: AppSettings

    @Environment(\.scenePhase) private var scenePhase
    @State private var isSending = false

    private static let listLimit = 20

    var body: some View {
        Group {
            statusSection
            pendingSection
        }
        .task { await reminders.loadPending() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await reminders.loadPending() } }
        }
    }

    // MARK: - İzin ve test

    private var statusSection: some View {
        Section {
            LabeledContent("İzin durumu") {
                Text(NotificationStatusText.title(for: reminders.authorization))
                    .foregroundStyle(reminders.authorization == .authorized ? Theme.brandText : Theme.overdue)
                    .fontWeight(.semibold)
            }
            switch reminders.authorization {
            case .denied:
                Button { openSystemSettings() } label: {
                    Label("Sistem ayarlarını aç", systemImage: "gear")
                }
            case .notDetermined:
                Button {
                    Task {
                        await reminders.ensureAuthorization()
                        await reminders.refresh()
                        await reminders.loadPending()
                    }
                } label: {
                    Label("Bildirim izni iste", systemImage: "bell.badge")
                }
            case .authorized:
                EmptyView()
            }

            Button {
                isSending = true
                Task {
                    await reminders.sendTestNotification(after: 10)
                    isSending = false
                }
            } label: {
                Label("Test bildirimi gönder (10 sn sonra)", systemImage: "paperplane")
            }
            .disabled(isSending)

            if let message = reminders.diagnosticMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            if let problem = reminders.problemDescription {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Theme.overdue)
            }
        } header: {
            Text("Bildirimler")
        } footer: {
            Text(NotificationStatusText.footer(weekendEnabled: settings.weekendNotificationsEnabled))
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: - Bekleyen bildirimler

    private var pendingSection: some View {
        let items = reminders.pending
        return Section {
            if items.isEmpty {
                Text("Bekleyen bildirim yok.")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(items.prefix(Self.listLimit)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.isTest ? "Test bildirimi" : item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if !item.isTest, !item.body.isEmpty {
                            Text(item.body)
                                .font(.footnote)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        Text(item.fireDate.map { AppFormat.dateTime($0) } ?? "Zaman bilinmiyor")
                            .font(.caption)
                            .foregroundStyle(Theme.brandText)
                    }
                }
                if items.count > Self.listLimit {
                    Text("+\(items.count - Self.listLimit) bildirim daha")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Button {
                Task { await reminders.loadPending() }
            } label: {
                Label("Listeyi yenile", systemImage: "arrow.clockwise")
            }
        } header: {
            Text("Bekleyen bildirimler (\(items.count))")
        }
        .listRowBackground(Theme.surface)
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Bildirim durumu metinleri (arayüzden bağımsız; testlenir).
enum NotificationStatusText {
    static func title(for status: NotificationAuthorization) -> String {
        switch status {
        case .authorized: return "Açık"
        case .denied: return "Kapalı (reddedildi)"
        case .notDetermined: return "Henüz sorulmadı"
        }
    }

    static func footer(weekendEnabled: Bool) -> String {
        var text = "Takip hatırlatmaları vade saatinde gelir; saati Hatırlatmalar bölümünden değiştirin."
        if !weekendEnabled {
            text += " Hafta sonu bildirimleri kapalı: Cumartesi/Pazar'a düşenler Pazartesi'ye kayar."
        }
        text += " Bildirimler uygulama açılınca ve veri değişince yeniden planlanır."
        return text
    }
}
