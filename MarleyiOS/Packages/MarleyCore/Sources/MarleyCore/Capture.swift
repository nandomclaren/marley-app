import Foundation

/// A purchase captured outside the app: from the Wallet "Transaction" automation in Shortcuts, from Siri,
/// or from the quick-add shortcut. It is saved locally (it never touches the Gist) and waits in "A revisar"
/// until you confirm or discard it, so nothing captured in the background can change your transactions.
public struct CaptureDraft: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var createdAt: Date
    public var date: String
    public var merchant: String
    public var amount: Double
    public var isIncome: Bool
    public var card: String
    public var source: String

    public init(id: String = UUID().uuidString, createdAt: Date = Date(), date: String, merchant: String, amount: Double,
                isIncome: Bool = false, card: String = "", source: String) {
        self.id = id; self.createdAt = createdAt; self.date = date; self.merchant = merchant
        self.amount = amount; self.isIncome = isIncome; self.card = card; self.source = source
    }
}

/// The "A revisar" inbox file on the device.
public struct CaptureInbox: Sendable {
    public let file: URL
    public init(directory: URL) { file = directory.appendingPathComponent("capture-inbox.json") }

    public func load() -> [CaptureDraft] {
        guard let d = try? Data(contentsOf: file) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        return (try? dec.decode([CaptureDraft].self, from: d)) ?? []
    }
    public func save(_ drafts: [CaptureDraft]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .millisecondsSince1970
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(drafts).write(to: file, options: .atomic)
    }
    /// Adds a draft unless the same purchase was just captured (the Wallet trigger can fire twice).
    @discardableResult
    public func add(_ draft: CaptureDraft) -> Bool {
        var all = load()
        if Capture.isRepeat(draft, of: all) { return false }
        all.append(draft)
        save(all)
        return true
    }
    public func remove(_ id: String) {
        var all = load()
        all.removeAll { $0.id == id }
        save(all)
    }

    // MARK: Registro: cada vez que a Carteira/Siri chamou o Marley, e o que aconteceu (últimas 50)

    public var logFile: URL { file.deletingLastPathComponent().appendingPathComponent("capture-log.json") }
    public func loadLog() -> [CaptureLogEntry] {
        guard let d = try? Data(contentsOf: logFile) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .millisecondsSince1970
        return (try? dec.decode([CaptureLogEntry].self, from: d)) ?? []
    }
    public func log(_ e: CaptureLogEntry) {
        var all = loadLog()
        all.insert(e, at: 0)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .millisecondsSince1970
        try? enc.encode(Array(all.prefix(50))).write(to: logFile, options: .atomic)
    }
}

public struct CaptureLogEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Outcome: String, Codable, Sendable { case saved, repeated, badAmount }
    public var id: String
    public var at: Date
    public var amountText: String
    public var merchant: String
    public var card: String
    public var outcome: Outcome
    public init(at: Date = Date(), amountText: String, merchant: String, card: String, outcome: Outcome) {
        id = UUID().uuidString; self.at = at; self.amountText = amountText; self.merchant = merchant; self.card = card; self.outcome = outcome
    }
}

public enum Capture {
    /// Same merchant and amount captured less than 5 minutes apart.
    static func isRepeat(_ d: CaptureDraft, of all: [CaptureDraft]) -> Bool {
        all.contains {
            abs($0.amount - d.amount) < 0.005 && $0.isIncome == d.isIncome && normalize($0.merchant) == normalize(d.merchant)
                && normalize($0.card) == normalize(d.card)   // mesma loja e valor, mas noutro cartão, é outra compra
                && abs($0.createdAt.timeIntervalSince(d.createdAt)) < 5 * 60
        }
    }

    /// Reads an amount as Shortcuts hands it over: "€12.50", "12,50 €", "1.234,56", "R$ 9,90", "-3.20", "EUR 7".
    /// Returns the absolute value and whether it was negative (a refund).
    public static func parseAmount(_ input: String) -> (value: Double, negative: Bool)? {
        let negative = input.contains("-") || input.contains("−") || (input.contains("(") && input.contains(")"))
        var s = String(input.filter { $0.isNumber || $0 == "," || $0 == "." })
        guard s.contains(where: \.isNumber) else { return nil }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
        let commas = s.filter { $0 == "," }.count, dots = s.filter { $0 == "." }.count
        if commas > 0 && dots > 0 {
            // the last separator is the decimal one
            let lastComma = s.lastIndex(of: ",")!, lastDot = s.lastIndex(of: ".")!
            if lastComma > lastDot { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
            else { s = s.replacingOccurrences(of: ",", with: "") }
        } else if commas + dots > 0 {
            let sep: Character = commas > 0 ? "," : "."
            let parts = s.split(separator: sep, omittingEmptySubsequences: false)
            // "1.234" / "1,234,567" are thousands; "12,5" / "12.50" are decimals
            let thousands = parts.count > 2 || (parts.count == 2 && parts[1].count == 3 && parts[0].count <= 3 && parts[0] != "0")
            s = thousands ? parts.joined() : parts.dropLast().joined() + "." + parts.last!
        }
        guard let v = Double(s), v.isFinite else { return nil }
        return ((v * 100).rounded() / 100, negative)
    }

    /// Lowercase, no accents, no emoji or punctuation, single spaces.
    public static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")).lowercased()
        var out = ""
        var lastSpace = true
        for ch in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) {
                out.unicodeScalars.append(ch); lastSpace = false
            } else if !lastSpace { out.append(" "); lastSpace = true }
        }
        var r = out.trimmingCharacters(in: .whitespaces)
        for (from, to) in aliases where r == from || r.hasPrefix(from + " ") { r = to + r.dropFirst(from.count) }
        return r
    }
    /// Card-statement spellings → the name you use.
    static let aliases: [(String, String)] = [("amzn mktp", "amazon"), ("amzn", "amazon"), ("amazon fr", "amazon"), ("mcdonald s", "mcdo"), ("mcdonalds", "mcdo")]

    /// "MONOPRIX PARIS" → "Monoprix Paris"; mixed-case names are kept as they are.
    public static func prettyMerchant(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t == t.uppercased(), t.contains(where: \.isLetter) else { return t }
        return t.lowercased().split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// What the review screen proposes for a draft.
    public struct Suggestion: Equatable, Sendable {
        public var desc: String
        public var cat: String
        public var acct: String
        /// An existing transaction that looks like this same purchase (already entered by hand).
        public var duplicate: Txn?
    }

    /// Precomputes the description index once for a batch of drafts.
    public struct Suggester: Sendable {
        let descs: [(norm: String, desc: String)]
        let lastCat: [String: String]
        let defaultAcct: String
        let data: AppData

        public init(_ d: AppData) {
            data = d
            var seen = Set<String>(), list: [(String, String)] = []
            var cats: [String: (String, String)] = [:]
            var acctCount: [String: Int] = [:]
            for t in d.txns.sorted(by: { $0.date > $1.date }) where t.style != "opening" {
                let n = Capture.normalize(displayDescription(t.desc))
                if n.count >= 3, seen.insert(n).inserted { list.append((n, t.desc)) }
                if !t.cat.isEmpty, cats[t.desc] == nil { cats[t.desc] = (t.date, t.cat) }
                if t.out > 0 { acctCount[t.acct, default: 0] += 1 }
            }
            descs = list
            lastCat = cats.mapValues { $0.1 }
            defaultAcct = Accounts.all.max { (acctCount[$0] ?? 0) < (acctCount[$1] ?? 0) } ?? Accounts.all[0]
        }

        public func suggest(_ draft: CaptureDraft) -> Suggestion {
            let m = Capture.normalize(draft.merchant)
            var best: (score: Int, desc: String)?
            if !m.isEmpty {
                for (n, desc) in descs {
                    let score: Int
                    if n == m { score = 1000 }
                    else if m.hasPrefix(n + " ") { score = 500 + n.count }
                    else if (" " + m + " ").contains(" " + n + " ") { score = 300 + n.count }
                    else if m.count >= 4 && n.hasPrefix(m + " ") { score = 100 + m.count }
                    else { continue }
                    if score > (best?.score ?? 0) { best = (score, desc) }
                }
            }
            let desc = best?.desc ?? Capture.prettyMerchant(draft.merchant)
            let cat = best.flatMap { lastCat[$0.desc] } ?? ""
            let card = Capture.normalize(draft.card)
            let acct = Accounts.all.first { card.contains($0.lowercased()) } ?? defaultAcct
            return Suggestion(desc: desc, cat: cat, acct: acct, duplicate: duplicate(of: draft, desc: desc))
        }

        /// Same amount and direction within 3 days, with a matching description (or any description when the merchant is unknown).
        func duplicate(of draft: CaptureDraft, desc: String) -> Txn? {
            guard let day = Day.date(draft.date) else { return nil }
            let want = Capture.normalize(displayDescription(desc)), merchant = Capture.normalize(draft.merchant)
            return data.txns.first { t in
                guard t.style != "opening", abs(t.amount - draft.amount) < 0.005, t.isIncome == draft.isIncome,
                      let td = Day.date(t.date), abs(td.timeIntervalSince(day)) <= 3.5 * 86400 else { return false }
                let n = Capture.normalize(displayDescription(t.desc))
                return merchant.isEmpty || n == want || n.contains(merchant) || merchant.contains(n)
            }
        }
    }

    /// The transaction created when a draft is confirmed as suggested: not Cleared yet (you clear it against the bank, as usual).
    public static func makeTxn(_ draft: CaptureDraft, _ s: Suggestion, id: Int) -> Txn {
        Txn(id: id, date: draft.date, desc: s.desc, acct: s.acct, out: draft.isIncome ? 0 : draft.amount,
            in_: draft.isIncome ? draft.amount : 0, cat: s.cat)
    }
}
