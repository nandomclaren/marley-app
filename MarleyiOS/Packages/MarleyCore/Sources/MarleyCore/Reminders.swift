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

        // 4. Resumo da semana: domingo às 19h, comparando o gasto do dia a dia com o normal.
        if prefs.weekly {
            var sunday = today
            while Day.weekday(sunday) != 1 || !notPast(sunday, weeklyHour) { sunday = Day.addDays(sunday, 1) }
            let w = weekSummary(d, sunday: sunday, today: today)
            out.append(PlannedReminder(id: "weekly", day: sunday, hour: weeklyHour, minute: 0, title: w.title, body: w.body, link: "marley://budget"))
        }
        return out.sorted { ($0.day, $0.hour, $0.id) < ($1.day, $1.hour, $1.id) }
    }

    // MARK: Resumo da semana

    public struct CategoryDelta: Equatable, Sendable { public let cat: String; public let delta: Double }
    public struct WeekSummary: Equatable, Sendable {
        public let monday: String
        /// Último dia contado: domingo, ou hoje se a semana ainda não acabou quando o aviso foi montado.
        public let through: String
        /// Gasto do dia a dia (com categoria, sem contas fixas/recorrentes, parcelas e transferências).
        public let spent: Double
        public let count: Int
        /// Média do mesmo trecho (segunda até o mesmo dia) nas semanas anteriores; nil com menos de 3 semanas de histórico.
        public let normal: Double?
        public let weeks: Int
        /// A categoria que mais passou do normal nesta semana.
        public let topRise: CategoryDelta?
        public let overspent: Int
        public let aAlocar: Double

        public var change: Double? { guard let n = normal, n > 0.5 else { return nil }; return (spent - n) / n }

        public var title: String {
            guard let c = change else { return "Resumo da semana" }
            let pct = Int((abs(c) * 100).rounded())
            if pct < 5 { return "Semana dentro do normal" }
            return c > 0 ? "Semana \(pct)% acima do normal" : "Semana \(pct)% abaixo do normal"
        }
        public var body: String {
            let partial = Day.weekday(through) != 1
            let span = partial ? " (até \(Self.weekdayName(through)))" : ""
            var b = count == 0 ? "Nenhum gasto do dia a dia nesta semana\(span)."
                : "\(Money.eur(spent)) no dia a dia\(span), em \(count) compra\(count == 1 ? "" : "s")"
            if count > 0 { b += normal.map { "; o normal é \(Money.eur($0))." } ?? "." }
            if let r = topRise { b += " Maior alta: \(Categories.name(r.cat)) +\(Money.eur(r.delta))." }
            b += " A Alocar \(Money.eur(aAlocar))"
            b += overspent > 0 ? " · \(overspent) categoria\(overspent == 1 ? "" : "s") estourada\(overspent == 1 ? "" : "s")." : "."
            return b
        }
        static func weekdayName(_ d: String) -> String {
            ["domingo", "segunda", "terça", "quarta", "quinta", "sexta", "sábado"][max(0, min(6, Day.weekday(d) - 1))]
        }
    }

    /// Gasto "do dia a dia": o que varia de semana para semana (contas fixas e parcelas distorcem a comparação).
    static func isDayToDay(_ t: Txn) -> Bool {
        t.style != "opening" && !t.cat.isEmpty && !t.isTransfer && !t.isRecurringKind && Installments.parse(t.desc) == nil
    }

    public static func weekSummary(_ d: AppData, sunday: String, today: String, weeksBack: Int = 8) -> WeekSummary {
        let monday = Day.addDays(sunday, -6)
        let through = min(sunday, max(today, monday))
        let span = Day.daysBetween(monday, through)
        let daily = d.txns.filter(isDayToDay)
        func spend(_ from: String, _ to: String) -> (total: Double, count: Int, byCat: [String: Double]) {
            var total = 0.0, count = 0, byCat: [String: Double] = [:]
            for t in daily where t.date >= from && t.date <= to {
                total += t.out - t.in_; byCat[t.cat, default: 0] += t.out - t.in_
                if t.out > 0 { count += 1 }
            }
            return (total, count, byCat)
        }
        let now = spend(monday, through)
        // histórico: só semanas inteiras depois do mês em que o app começou
        let firstMonth = d.months.sorted().first { $0 > Ledger.startMonth } ?? String(monday.prefix(7))
        let firstTxn = d.txns.filter { $0.style != "opening" }.map(\.date).min() ?? monday
        let historyStart = max(firstMonth + "-01", firstTxn)
        var totals: [Double] = [], cats: [String: Double] = [:]
        for k in 1...weeksBack {
            let m = Day.addDays(monday, -7 * k)
            guard m >= historyStart else { break }
            let w = spend(m, Day.addDays(m, span))
            totals.append(w.total)
            for (c, v) in w.byCat { cats[c, default: 0] += v }
        }
        let enough = totals.count >= 3
        let normal = enough ? totals.reduce(0, +) / Double(totals.count) : nil
        var top: CategoryDelta?
        if enough {
            for (c, v) in now.byCat {
                let delta = v - (cats[c] ?? 0) / Double(totals.count)
                if delta > 20, delta > (top?.delta ?? 0) { top = CategoryDelta(cat: c, delta: (delta * 100).rounded() / 100) }
            }
        }
        let over = Ledger.categoryLines(d, month: String(through.prefix(7))).filter { $0.available < -0.004 }.count
        return WeekSummary(monday: monday, through: through, spent: (now.total * 100).rounded() / 100, count: now.count,
                           normal: normal.map { ($0 * 100).rounded() / 100 }, weeks: totals.count, topRise: top,
                           overspent: over, aAlocar: Ledger.aAlocar(d, today: today))
    }
}
