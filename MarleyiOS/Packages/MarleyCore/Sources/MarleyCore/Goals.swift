import Foundation

/// Category goals (`data.goals`, same shape as the web app): "monthly" (have X available every month)
/// or "target_date" (reach X by a date; `monthlyContrib` is the monthly amount you planned, when set).
public struct Goal: Equatable, Sendable {
    public var type: String
    public var target: Double
    public var targetDate: String
    public var monthlyContrib: Double
    public var isMonthly: Bool { type != "target_date" }
    public init(type: String, target: Double, targetDate: String = "", monthlyContrib: Double = 0) {
        self.type = type; self.target = target; self.targetDate = targetDate; self.monthlyContrib = monthlyContrib
    }
}

extension AppData {
    public func goal(_ cat: String) -> Goal? {
        guard let o = rest["goals"]?.objectValue?[cat]?.objectValue else { return nil }
        return Goal(type: o["type"]?.stringValue ?? "monthly", target: o["target"]?.doubleValue ?? 0,
                    targetDate: o["targetDate"]?.stringValue ?? "", monthlyContrib: o["monthlyContrib"]?.doubleValue ?? 0)
    }
    /// Saves a goal keeping any other field already stored for it (like the web's `note`); nil removes it.
    public mutating func setGoal(_ cat: String, _ g: Goal?) {
        var all = rest["goals"]?.objectValue ?? JSONObject()
        if let g {
            var o = all[cat]?.objectValue ?? JSONObject()
            o["type"] = .string(g.type); o["target"] = .number(g.target)
            o["targetDate"] = .string(g.targetDate); o["monthlyContrib"] = .number(g.monthlyContrib)
            all[cat] = .object(o)
        } else {
            all[cat] = nil
        }
        rest["goals"] = .object(all)
    }
}

public enum Goals {
    public struct Status: Equatable, Sendable, Identifiable {
        public let cat: String
        public let goal: Goal
        /// What this month should receive in total (monthly target, or this month's share of the date goal).
        public let monthlyAmount: Double
        /// Still to assign this month to be on track (0 when funded).
        public let needed: Double
        /// 0…1: funded this month (monthly) or saved towards the target (date goal).
        public let progress: Double
        /// Saved so far (date goal) or available this month (monthly).
        public let have: Double
        public let monthsLeft: Int
        public var id: String { cat }
        public var funded: Bool { needed < 0.005 }
    }

    /// Months from `month` to the goal's month, both included (at least 1).
    static func monthsLeft(_ month: String, _ targetDate: String) -> Int {
        guard targetDate.count >= 7 else { return 1 }
        let a = Day.parts(month), b = Day.parts(String(targetDate.prefix(7)))
        return max(1, (b.y - a.y) * 12 + (b.m - a.m) + 1)
    }

    public static func status(_ d: AppData, cat: String, month: String) -> Status? {
        guard let g = d.goal(cat), g.target > 0.004 else { return nil }
        let carry = Ledger.budgetCarry(d, month: month)[cat] ?? 0
        let budgeted = d.budget(month, cat)
        if g.isMonthly {
            // "ter X disponível no mês": completa até a meta, contando o que veio dos meses anteriores
            let have = carry + budgeted
            return Status(cat: cat, goal: g, monthlyAmount: g.target, needed: max(0, ((g.target - have) * 100).rounded() / 100),
                          progress: min(1, max(0, have / g.target)), have: have, monthsLeft: 1)
        }
        let left = monthsLeft(month, g.targetDate)
        let perMonth = g.monthlyContrib > 0.004 ? g.monthlyContrib : max(0, g.target - carry) / Double(left)
        let saved = carry + budgeted
        return Status(cat: cat, goal: g, monthlyAmount: perMonth, needed: max(0, ((perMonth - budgeted) * 100).rounded() / 100),
                      progress: min(1, max(0, saved / g.target)), have: saved, monthsLeft: left)
    }

    /// Goals still missing money this month: monthly ones first, then date goals by date (like YNAB's "Underfunded").
    public static func underfunded(_ d: AppData, month: String) -> [Status] {
        Categories.all.compactMap { status(d, cat: $0, month: month) }.filter { !$0.funded }
            .sorted { a, b in
                if a.goal.isMonthly != b.goal.isMonthly { return a.goal.isMonthly }
                return a.goal.targetDate < b.goal.targetDate
            }
    }

    /// What "Atribuir o que falta" would assign: in order, up to the money in A Alocar (never more).
    public static func plan(_ d: AppData, month: String, today: String) -> [(cat: String, amount: Double)] {
        var left = max(0, Ledger.aAlocar(d, today: today))
        var out: [(cat: String, amount: Double)] = []
        for s in underfunded(d, month: month) where left > 0.004 {
            let a = (min(s.needed, left) * 100).rounded() / 100
            guard a > 0.004 else { continue }
            out.append((s.cat, a)); left -= a
        }
        return out
    }
    public static func apply(_ d: inout AppData, month: String, plan: [(cat: String, amount: Double)]) {
        for p in plan { d.setBudget(month, p.cat, ((d.budget(month, p.cat) + p.amount) * 100).rounded() / 100) }
    }
}
