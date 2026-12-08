import Foundation

/// Which local notifications are on (stored on the device, not in the Gist).
public struct ReminderPrefs: Codable, Equatable, Sendable {
    public var due = true
    public var overdue = true
    public var review = true
    public var weekly = true
    public init() {}
    public var any: Bool { due || overdue || review || weekly }
}

/// A notification the app should have scheduled. The app replaces all of them each time the data changes.
public struct PlannedReminder: Equatable, Sendable {
    public let id: String
    public let day: String
    public let hour: Int
    public let minute: Int
    public let title: String
    public let body: String
    public let link: String
}

public enum Reminders {
    public static let dueHour = 19, morningHour = 9, reviewHour = 20, weeklyHour = 19
    public static let dueDaysAhead = 14

    /// - Parameter nowMinutes: minutes since midnight now (a reminder for a time already gone today is skipped or moved to tomorrow).
    public static func plan(_ d: AppData, today: String, nowMinutes: Int, reviewCount: Int, prefs: ReminderPrefs) -> [PlannedReminder] {
        var out: [PlannedReminder] = []
        func notPast(_ day: String, _ hour: Int) -> Bool { day > today || (day == today && hour * 60 > nowMinutes) }

        // 1. Contas que vencem amanhã: um aviso por dia, às 19h da véspera.
        if prefs.due {
            let last = Day.addDays(today, dueDaysAhead)
            let upcoming = d.txns.filter { $0.date > today && $0.date <= last && !$0.cleared && !$0.locked && $0.style != "opening"
                && Accounts.all.contains($0.acct) && $0.amount > 0.004 }
            for (date, items) in Dictionary(grouping: upcoming, by: \.date) {
                let eve = Day.addDays(date, -1)
                guard notPast(eve, dueHour) else { continue }
                let sorted = items.sorted { $0.amount > $1.amount }
                let names = sorted.prefix(3).map { "\(displayDescription($0.desc)) \(Money.eur($0.isIncome ? $0.amount : -$0.amount))" }
                let more = sorted.count > 3 ? " e mais \(sorted.count - 3)" : ""
                out.append(PlannedReminder(id: "due-\(date)", day: eve, hour: dueHour, minute: 0,
                                           title: sorted.count == 1 ? "Amanhã" : "Amanhã: \(sorted.count) lançamentos",
                                           body: names.joined(separator: ", ") + more, link: "marley://fluxo"))
            }
        }

        // 2. Passadas sem Cleared: um lembrete às 9h (hoje, se ainda não passou; senão amanhã).
        if prefs.overdue {
            let n = Ledger.overdue(d, today: today).count
            if n > 0 {
                let day = notPast(today, morningHour) ? today : Day.addDays(today, 1)
                out.append(PlannedReminder(id: "overdue", day: day, hour: morningHour, minute: 0, title: "Sem Cleared",
                                           body: "\(n) transaç\(n == 1 ? "ão passada" : "ões passadas") ainda sem Cleared. Confira com o banco.",
                                           link: "marley://fluxo"))
            }
        }

        // 3. Compras capturadas esperando revisão: às 20h.
        if prefs.review && reviewCount > 0 {
            let day = notPast(today, reviewHour) ? today : Day.addDays(today, 1)
            out.append(PlannedReminder(id: "review", day: day, hour: reviewHour, minute: 0, title: "A revisar",
                                       body: "\(reviewCount) compra\(reviewCount == 1 ? "" : "s") do Apple Pay esperando você.", link: "marley://review"))
        }

        // 4. Resumo da semana: domingo às 19h.
        if prefs.weekly {
            var sunday = today
            while Day.weekday(sunday) != 1 || !notPast(sunday, weeklyHour) { sunday = Day.addDays(sunday, 1) }
            let monday = Day.addDays(sunday, -6)
            let week = d.txns.filter { $0.date >= monday && $0.date <= min(sunday, today) && $0.style != "opening" && !$0.cat.isEmpty && $0.out > 0 }
            let spent = week.reduce(0) { $0 + $1.out }
            let month = String(sunday.prefix(7))
            let over = Ledger.categoryLines(d, month: month).filter { $0.available < -0.004 }.map { Categories.name($0.cat) }
            var body = week.isEmpty ? "Nenhum gasto lançado nesta semana até agora." : "\(Money.eur(spent)) em \(week.count) compra\(week.count == 1 ? "" : "s") desde segunda."
            body += " A Alocar: \(Money.eur(Ledger.aAlocar(d, today: today)))."
            if !over.isEmpty { body += " Estouradas: \(over.prefix(3).joined(separator: ", "))\(over.count > 3 ? "…" : "")." }
            out.append(PlannedReminder(id: "weekly", day: sunday, hour: weeklyHour, minute: 0, title: "Resumo da semana", body: body, link: "marley://budget"))
        }
        return out.sorted { ($0.day, $0.hour, $0.id) < ($1.day, $1.hour, $1.id) }
    }
}
