import Foundation

/// Descriptions written in slightly different ways ("🛒 Intermarché", "intermarché") — found and merged into one,
/// so suggestions, categories and reports treat them as the same place.
public enum Payees {
    public struct Variant: Equatable, Sendable { public let desc: String; public let count: Int; public let last: String }
    public struct Group: Identifiable, Equatable, Sendable {
        public let key: String
        /// Most used first: that's the suggested name to keep.
        public let variants: [Variant]
        public var id: String { key }
        public var total: Int { variants.reduce(0) { $0 + $1.count } }
    }

    public static func duplicates(_ d: AppData) -> [Group] {
        var byKey: [String: [String: (count: Int, last: String)]] = [:]
        for t in d.txns where t.style != "opening" && Installments.parse(t.desc) == nil {
            let key = Capture.normalize(displayDescription(t.desc))
            guard key.count >= 2 else { continue }
            var v = byKey[key, default: [:]][t.desc] ?? (0, t.date)
            v.count += 1; v.last = max(v.last, t.date)
            byKey[key, default: [:]][t.desc] = v
        }
        return byKey.filter { $0.value.count > 1 }.map { key, vs in
            Group(key: key, variants: vs.map { Variant(desc: $0.key, count: $0.value.count, last: $0.value.last) }
                .sorted { ($0.count, $0.last) > ($1.count, $1.last) })
        }
        .sorted { $0.total > $1.total }
    }

    /// Renames every transaction with one of `from` to `to` (only the description changes) and keeps the
    /// "don't recreate this recurring" notes pointing at the new name. Returns how many transactions changed.
    @discardableResult
    public static func rename(_ d: inout AppData, from: Set<String>, to: String) -> Int {
        var n = 0
        for i in d.txns.indices where from.contains(d.txns[i].desc) && d.txns[i].desc != to { d.txns[i].desc = to; n += 1 }
        if var all = d.rest["skipRecurring"]?.objectValue {
            for (month, v) in all.pairs {
                guard let list = v.arrayValue else { continue }
                var out: [JSONValue] = []
                for item in list {
                    let s = item.stringValue.map { from.contains($0) ? to : $0 }
                    let val = s.map { JSONValue.string($0) } ?? item
                    if !out.contains(val) { out.append(val) }
                }
                all[month] = .array(out)
            }
            d.rest["skipRecurring"] = .object(all)
        }
        return n
    }
}

/// Recurring outflows (subscriptions and fixed bills): what each costs now, the monthly total and price changes.
public enum Subscriptions {
    public struct Item: Identifiable, Equatable, Sendable {
        public let desc: String
        public let acct: String
        public let cat: String
        public let amount: Double
        public let previous: Double?
        public let lastDate: String
        public var id: String { desc + "|" + acct }
        public var change: Double? { previous.map { amount - $0 } }
        /// Same rule as Rocket Money: more than €1.99 and more than 5%.
        public var increased: Bool { guard let p = previous, p > 0 else { return false }; return amount - p > 1.99 && (amount - p) / p > 0.05 }
    }

    public static func list(_ d: AppData, today: String) -> [Item] {
        let monthEnd = String(today.prefix(7)) + "-31"
        let recentFrom = Day.addMonths(String(today.prefix(7)) + "-01", -2)
        // parcelas ("2/4") não são assinatura, mesmo marcadas como recorrentes
        let isInstallment: (String) -> Bool = { $0.range(of: #"\d+\s*/\s*\d+"#, options: .regularExpression) != nil }
        let series = Dictionary(grouping: d.txns.filter { $0.isRecurringKind && $0.out > 0 && !$0.isTransfer && $0.date <= monthEnd && !isInstallment($0.desc) }) {
            Capture.normalize(displayDescription($0.desc)) + "|" + $0.acct
        }
        var out: [Item] = []
        for (_, inst) in series {
            let s = inst.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            guard let last = s.last, last.date >= recentFrom else { continue }   // série parada não conta
            guard Set(s.map(\.month)).count >= 2 else { continue }               // precisa ter se repetido
            let prev = s.dropLast().last { $0.month != last.month }
            out.append(Item(desc: last.desc, acct: last.acct, cat: last.cat, amount: last.out, previous: prev?.out, lastDate: last.date))
        }
        return out.sorted { $0.amount > $1.amount }
    }
}
