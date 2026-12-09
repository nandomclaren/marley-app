import Foundation

/// Transfers and split transactions.
///
/// Both are stored as ordinary transactions linked by a key, so every calculation that already exists
/// (balances, budget, A Alocar, reconciliation, backups) keeps working even where the link is not understood:
/// - a **transfer** is a pair with the same `"transfer"` key: money out of one account, money in to another, no category
///   (the two halves cancel out in A Alocar);
/// - a **split** is one purchase saved as several transactions with the same `"split"` key, date, account and description,
///   one per category.
extension Txn {
    public var splitKey: String? {
        get { raw["split"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        set { raw["split"] = newValue.map { .string($0) } }
    }
    public var transferKey: String? {
        get { raw["transfer"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        set { raw["transfer"] = newValue.map { .string($0) } }
    }
    public var isTransfer: Bool { transferKey != nil }
    public var isSplit: Bool { splitKey != nil }
    public var receiptId: String? {
        get { raw["receipt"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        set { raw["receipt"] = newValue.map { .string($0) } }
    }
}

public enum Groups {
    public static func newKey() -> String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased() }

    /// Every transaction of the same split or transfer (just `t` when it is a plain transaction), in id order.
    public static func members(_ d: AppData, _ t: Txn) -> [Txn] {
        if let k = t.splitKey { return d.txns.filter { $0.splitKey == k }.sorted { $0.id < $1.id } }
        if let k = t.transferKey { return d.txns.filter { $0.transferKey == k }.sorted { $0.id < $1.id } }
        return [t]
    }

    // MARK: Transfers

    /// The two halves: money leaves `from`, arrives in `to`.
    public static func transferSides(_ d: AppData, _ t: Txn) -> (from: Txn, to: Txn)? {
        guard t.isTransfer else { return nil }
        let m = members(d, t)
        guard let out = m.first(where: { $0.out > 0 }) ?? m.first, let inn = m.first(where: { $0.id != out.id }) else { return nil }
        return (out, inn)
    }
    /// The other account of a transfer half, for display ("Revolut → Wise").
    public static func counterpart(_ d: AppData, _ t: Txn) -> Txn? {
        guard t.isTransfer else { return nil }
        return members(d, t).first { $0.id != t.id }
    }

    /// Creates or rewrites a transfer. `existing` is what is being replaced: nothing (new), one plain transaction
    /// (turned into a transfer) or the two halves of a transfer. Cleared stays on a half whose account did not change.
    public static func saveTransfer(_ d: inout AppData, replacing existing: [Txn], date: String, from: String, to: String,
                                    amount: Double, desc: String, notes: String) {
        let key = existing.lazy.compactMap(\.transferKey).first ?? newKey()
        let oldOut = existing.first { $0.out > 0 } ?? existing.first
        let oldIn = existing.first { $0.id != oldOut?.id }
        var out = oldOut ?? Txn(id: 0, date: date, desc: desc, acct: from, out: amount, in_: 0)
        var inn = oldIn ?? Txn(id: 0, date: date, desc: desc, acct: to, out: 0, in_: amount)
        func fill(_ t: inout Txn, acct: String, out o: Double, in i: Double) {
            if t.acct != acct { t.cleared = false }
            t.date = date; t.desc = desc; t.notes = notes; t.acct = acct; t.out = o; t.in_ = i
            t.cat = ""; t.recurring = false; t.warning = false
            t.style = "normal"
            t.splitKey = nil; t.transferKey = key
        }
        fill(&out, acct: from, out: amount, in: 0)
        fill(&inn, acct: to, out: 0, in: amount)
        replace(&d, existing, with: [out, inn])
    }

    // MARK: Splits

    public struct SplitLine: Equatable, Sendable {
        public var cat: String
        public var amount: Double
        public init(cat: String, amount: Double) { self.cat = cat; self.amount = amount }
    }

    /// What is left to distribute (positive) or over-assigned (negative).
    public static func remaining(total: Double, lines: [SplitLine]) -> Double {
        ((total - lines.reduce(0) { $0 + $1.amount }) * 100).rounded() / 100
    }

    public enum ReceiptEdit: Sendable {
        case keep
        case set(String)
        case remove
    }

    /// The receipt belongs to the purchase, not to the category part used to open it.
    public static func splitReceipt(in parts: [Txn]) -> String? {
        parts.lazy.compactMap(\.receiptId).first
    }

    /// Saves one purchase as one transaction per category line. `existing` is what is being replaced: nothing (new),
    /// a plain transaction, or the parts of a split. Ids are reused in order; with a single line it is a plain transaction again.
    public static func saveSplit(_ d: inout AppData, replacing existing: [Txn], date: String, desc: String, acct: String,
                                 notes: String, isIncome: Bool, uncertain: Bool, lines: [SplitLine], receipt: ReceiptEdit = .keep) {
        let receiptId: String?
        switch receipt {
        case .keep: receiptId = splitReceipt(in: existing)
        case .set(let id): receiptId = id
        case .remove: receiptId = nil
        }
        let key = lines.count > 1 ? (existing.lazy.compactMap(\.splitKey).first ?? newKey()) : nil
        let cleared = existing.first.map { $0.cleared && $0.acct == acct } ?? false
        var made: [Txn] = []
        for (i, l) in lines.enumerated() {
            var t = i < existing.count ? existing[i] : Txn(id: 0, date: date, desc: desc, acct: acct, out: 0, in_: 0)
            t.date = date; t.desc = desc; t.acct = acct; t.notes = notes; t.cat = l.cat
            t.out = isIncome ? 0 : l.amount; t.in_ = isIncome ? l.amount : 0
            t.warning = uncertain; t.recurring = false; t.cleared = cleared
            if t.style == "fixed" || t.style == "warning" { t.style = "normal" }
            t.transferKey = nil; t.splitKey = key
            t.receiptId = i == 0 ? receiptId : nil
            made.append(t)
        }
        replace(&d, existing, with: made)
    }

    /// Replaces `old` with `new` in place: transactions keep their id (and position) when reused; extra old ones are removed;
    /// new ones (id 0) get fresh ids.
    static func replace(_ d: inout AppData, _ old: [Txn], with new: [Txn]) {
        let oldIds = Set(old.map(\.id))
        var next = d.nextId
        var assigned: [Txn] = []
        for var t in new {
            if t.id == 0 || !oldIds.contains(t.id) || assigned.contains(where: { $0.id == t.id }) { t.id = next; next += 1 }
            assigned.append(t)
        }
        let keep = Set(assigned.map(\.id))
        for t in assigned {
            if let i = d.txns.firstIndex(where: { $0.id == t.id }) { d.txns[i] = t } else { d.txns.append(t) }
        }
        d.txns.removeAll { oldIds.contains($0.id) && !keep.contains($0.id) }
    }

    // MARK: Whole-group actions

    /// Deletes a split or transfer as a whole. Reconciled parts are never deleted.
    public static func delete(_ d: inout AppData, _ t: Txn) {
        Ledger.delete(&d, ids: Set(members(d, t).filter { !$0.locked }.map(\.id)))
    }
    /// Splits are cleared together (it's one bank line); each half of a transfer is cleared on its own account.
    public static func clearTargets(_ d: AppData, _ t: Txn) -> [Txn] { t.isSplit ? members(d, t) : [t] }
    public static func hasLocked(_ d: AppData, _ t: Txn) -> Bool { members(d, t).contains(where: \.locked) }

    /// For lists: one row per split (the first part stands for the group, with the summed amounts); everything else as is.
    public struct Row: Identifiable, Sendable {
        public let txn: Txn
        public let parts: [Txn]
        public var id: Int { txn.id }
        public var out: Double { parts.reduce(0) { $0 + $1.out } }
        public var in_: Double { parts.reduce(0) { $0 + $1.in_ } }
        public var net: Double { in_ - out }
    }
    public static func collapse(_ txns: [Txn]) -> [Row] {
        var out: [Row] = []
        var index: [String: Int] = [:]
        for t in txns {
            if let k = t.splitKey {
                if let i = index[k] { out[i] = Row(txn: out[i].txn, parts: out[i].parts + [t]); continue }
                index[k] = out.count
            }
            out.append(Row(txn: t, parts: [t]))
        }
        return out
    }
}
