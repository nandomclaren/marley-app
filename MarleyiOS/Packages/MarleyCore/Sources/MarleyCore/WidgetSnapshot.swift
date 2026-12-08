import Foundation

/// What the widgets show, computed by the app and saved in the shared App Group folder.
/// Widgets never read or write `marley-data.json`: they only read this small summary.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Category: Codable, Equatable, Sendable {
        public var cat: String
        public var available: Double
        public var funded: Double
        public var spent: Double
        public init(cat: String, available: Double, funded: Double, spent: Double) {
            self.cat = cat; self.available = available; self.funded = funded; self.spent = spent
        }
    }
    public var day: String
    public var month: String
    public var aAlocar: Double
    public var balanceToday: Double
    public var balances: [String: Double]
    public var overdueCount: Int
    public var reviewCount: Int
    /// Every category of the month that has money or spending, most active first.
    public var categories: [Category]

    public static let fileName = "widget-snapshot.json"

    public static func make(_ d: AppData, today: String, reviewCount: Int) -> WidgetSnapshot {
        let month = String(today.prefix(7))
        let bal = Ledger.balances(d, asOf: today)
        let lines = Ledger.categoryLines(d, month: month)
            .filter { abs($0.carry) > 0.004 || abs($0.budgeted) > 0.004 || abs($0.spent) > 0.004 }
            .sorted { ($0.spent, $0.budgeted) > ($1.spent, $1.budgeted) }
        return WidgetSnapshot(day: today, month: month, aAlocar: Ledger.aAlocar(d, today: today),
                              balanceToday: bal.values.reduce(0, +), balances: bal,
                              overdueCount: Ledger.overdue(d, today: today).count, reviewCount: reviewCount,
                              categories: lines.map { Category(cat: $0.cat, available: $0.available, funded: $0.carry + $0.budgeted, spent: $0.spent) })
    }

    /// Categories to show: the chosen ones (in that order) or, if none chosen, overspent first and then the most active.
    public func pick(_ chosen: [String], count: Int) -> [Category] {
        if !chosen.isEmpty {
            return chosen.prefix(count).map { c in categories.first { $0.cat == c } ?? Category(cat: c, available: 0, funded: 0, spent: 0) }
        }
        let over = categories.filter { $0.available < -0.004 }
        let rest = categories.filter { $0.available >= -0.004 }
        return Array((over + rest).prefix(count))
    }

    public static let placeholder = WidgetSnapshot(
        day: "2026-12-08", month: "2026-12", aAlocar: 120, balanceToday: 2450, balances: ["Revolut": 2100, "Wise": 300, "Swile": 50],
        overdueCount: 0, reviewCount: 0,
        categories: [Category(cat: "🛒 Courses & Marché", available: 180, funded: 450, spent: 270),
                     Category(cat: "🍕 Uber Eats & Restos", available: -12, funded: 100, spent: 112),
                     Category(cat: "🚇 RATP", available: 40, funded: 86, spent: 46)])

    public func save(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }
    public static func load(from directory: URL) -> WidgetSnapshot? {
        guard let d = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: d)
    }
}
