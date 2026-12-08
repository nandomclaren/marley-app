import Foundation

/// Balance projected day by day from today, using everything already scheduled (recurring copies, installments,
/// bills you entered ahead). Nothing is invented: the horizon stops at the last month that exists in the data.
public enum Forecast {
    public struct Point: Equatable, Sendable, Identifiable {
        public let day: String
        public let total: Double
        public let byAccount: [String: Double]
        public var id: String { day }
        public func value(_ acct: String?) -> Double { acct.map { byAccount[$0] ?? 0 } ?? total }
    }
    public struct Result: Equatable, Sendable {
        public let points: [Point]
        /// Where the line is lowest (first time it gets there), for the total or one account.
        public func low(_ acct: String? = nil) -> Point? { points.min { $0.value(acct) < $1.value(acct) } }
        public var end: Point? { points.last }
        /// Biggest scheduled outflows in the period, largest first.
        public let bigOutflows: [Txn]
    }

    public static func run(_ d: AppData, today: String, days: Int) -> Result {
        let lastMonth = d.months.sorted().last ?? String(today.prefix(7))
        let horizonEnd = min(Day.addDays(today, days), String(format: "%@-%02d", lastMonth, Day.lastDay(lastMonth)))
        var bal = Ledger.balances(d, asOf: today)
        var byDay: [String: [Txn]] = [:]
        for t in d.txns where t.date > today && t.date <= horizonEnd && t.style != "opening" && bal[t.acct] != nil { byDay[t.date, default: []].append(t) }
        var points = [Point(day: today, total: bal.values.reduce(0, +), byAccount: bal)]
        var day = today
        while day < horizonEnd {
            day = Day.addDays(day, 1)
            for t in byDay[day] ?? [] { bal[t.acct, default: 0] += t.net }
            points.append(Point(day: day, total: bal.values.reduce(0, +), byAccount: bal))
        }
        let outs = byDay.values.flatMap { $0 }.filter { $0.out > 0 && !$0.isTransfer }.sorted { $0.out > $1.out }
        return Result(points: points, bigOutflows: Array(outs.prefix(5)))
    }
}

/// "Revisão do mês": the numbers of one month next to the average of the three before it.
public struct MonthReview: Equatable, Sendable {
    public struct CategoryRow: Equatable, Sendable { public let cat: String; public let spent: Double; public let available: Double }
    public let month: String
    public let income: Double
    public let spending: Double
    public var net: Double { income - spending }
    /// Share of income left over (nil without income).
    public var savingsRate: Double? { income > 0.004 ? net / income : nil }
    public let startBalance: Double
    public let endBalance: Double
    public let topCategories: [CategoryRow]
    public let overspent: [CategoryRow]
    /// Average spending of the three previous months (only months with data).
    public let averageSpending: Double?
    /// Transactions that are only scheduled (the month is not over yet).
    public let isPartial: Bool

    public static func make(_ d: AppData, month m: String, today: String) -> MonthReview {
        func flows(_ mo: String) -> (inc: Double, out: Double) {
            var inc = 0.0, out = 0.0
            for t in d.txns where t.month == mo && t.style != "opening" && t.acct != "—" && !t.isTransfer {
                if t.cat.isEmpty { inc += t.in_; out += t.out } else { out += t.out - t.in_ } // refund in a category lowers spending
            }
            return (inc, out)
        }
        let f = flows(m)
        let lines = Ledger.categoryLines(d, month: m)
        let top = lines.filter { $0.spent > 0.004 }.sorted { $0.spent > $1.spent }.prefix(5).map { CategoryRow(cat: $0.cat, spent: $0.spent, available: $0.available) }
        let over = lines.filter { $0.available < -0.004 }.sorted { $0.available < $1.available }.map { CategoryRow(cat: $0.cat, spent: $0.spent, available: $0.available) }
        var prev: [Double] = []
        var mo = m
        for _ in 0..<3 {
            mo = Day.prevMonth(mo)
            guard d.months.contains(mo), mo != Ledger.startMonth else { break }
            prev.append(flows(mo).out)
        }
        let first = m + "-01", last = String(format: "%@-%02d", m, Day.lastDay(m))
        let start = Ledger.balances(d, asOf: Day.addDays(first, -1)).values.reduce(0, +)
        let end = Ledger.balances(d, asOf: last).values.reduce(0, +)
        return MonthReview(month: m, income: f.inc, spending: f.out, startBalance: start, endBalance: end, topCategories: Array(top),
                           overspent: over, averageSpending: prev.isEmpty ? nil : prev.reduce(0, +) / Double(prev.count), isPartial: last > today)
    }

    /// The month to review: the previous one during the first 10 days, otherwise the current one so far.
    public static func defaultMonth(today: String) -> String {
        Day.parts(today).d <= 10 ? Day.prevMonth(String(today.prefix(7))) : String(today.prefix(7))
    }

    /// What the "Pedir análise à IA" button sends to the advisor.
    public var aiPrompt: String {
        "Faça a revisão de \(Day.monthLabel(month, withYear: true))\(isPartial ? " (o mês ainda não acabou)" : ""): como foram entradas e saídas, "
            + "quais categorias estouraram e por quê, o que mudou em relação aos meses anteriores e 2 ou 3 ajustes concretos para o próximo mês."
    }
}
