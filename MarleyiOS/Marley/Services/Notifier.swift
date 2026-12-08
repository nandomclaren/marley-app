import Foundation
import UserNotifications
import MarleyCore

/// Notificações locais (nada passa por servidor): contas de amanhã, passadas sem Cleared, compras a revisar e o resumo da semana.
/// Toda vez que os dados mudam, os avisos pendentes são refeitos a partir do zero.
@MainActor @Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "notify.enabled"); changed?() } }
    var prefs: ReminderPrefs { didSet { save(); changed?() } }
    private(set) var denied = false
    /// Abre um link marley:// quando você toca numa notificação.
    @ObservationIgnored var openURL: ((URL) -> Void)?
    /// Pede ao app para refazer os avisos (depois de mudar as opções).
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored private var pending: Task<Void, Never>?

    override private init() {
        enabled = UserDefaults.standard.bool(forKey: "notify.enabled")
        prefs = (UserDefaults.standard.data(forKey: "notify.prefs")).flatMap { try? JSONDecoder().decode(ReminderPrefs.self, from: $0) } ?? ReminderPrefs()
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(prefs), forKey: "notify.prefs") }

    /// Liga as notificações pedindo a permissão do iOS.
    func enable() async {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        denied = !ok
        enabled = ok
    }

    func reschedule(_ make: @escaping @MainActor () -> [PlannedReminder]) {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            guard self.enabled else { return }
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { self.denied = true; return }
            for r in make() {
                let p = Day.parts(r.day)
                var dc = DateComponents(); dc.year = p.y; dc.month = p.m; dc.day = p.d; dc.hour = r.hour; dc.minute = r.minute
                let content = UNMutableNotificationContent()
                content.title = r.title
                content.body = r.body
                content.sound = .default
                content.userInfo = ["link": r.link]
                content.threadIdentifier = r.id.hasPrefix("due") ? "due" : r.id
                try? await center.add(UNNotificationRequest(identifier: "marley.\(r.id)", content: content,
                                                            trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)))
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["link"] as? String
        Task { @MainActor in
            if let link, let url = URL(string: link) { self.openURL?(url) }
            completionHandler()
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
