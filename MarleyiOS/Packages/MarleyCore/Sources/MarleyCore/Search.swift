import Foundation

/// Busca de transações (Fluxo e Contas): por valor, descrição ou notas, em todos os meses.
public enum TxnSearch {
    static func norm(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")) }

    /// Valor digitado: "38,45" ou "38.45" busca o valor exato; "38" busca de 38,00 a 38,99.
    static func amountQuery(_ q: String) -> (value: Double, wholeOnly: Bool)? {
        let t = q.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00a0}", with: "")
        guard !t.isEmpty, t.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." || $0 == "-" || $0 == "−" }) else { return nil }
        let cleaned = t.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ",", with: ".")
        guard let v = Double(cleaned) else { return nil }
        return (v, !cleaned.contains("."))
    }

    // MARK: Filtro por categoria: "@nando" só essa categoria, "!@nando" todas menos ela

    /// O texto separado dos filtros de categoria.
    public struct Parsed: Equatable, Sendable {
        public var text: String
        public var include: [String]
        public var exclude: [String]
        public var isEmpty: Bool { text.isEmpty && include.isEmpty && exclude.isEmpty }
    }
    public static func parse(_ query: String) -> Parsed {
        var words: [String] = [], inc: [String] = [], exc: [String] = []
        for w in query.split(whereSeparator: \.isWhitespace).map(String.init) {
            if w.hasPrefix("!@") { let k = slug(String(w.dropFirst(2))); if !k.isEmpty { exc.append(k) } }
            else if w.hasPrefix("@") { let k = slug(String(w.dropFirst())); if !k.isEmpty { inc.append(k) } }
            else { words.append(w) }
        }
        return Parsed(text: words.joined(separator: " "), include: inc, exclude: exc)
    }
    /// "Courses & Marché" → "courses-marche"; sem categoria → "sem-categoria".
    public static func categoryKey(_ cat: String) -> String { cat.isEmpty ? "sem-categoria" : slug(Categories.name(cat)) }
    static func slug(_ s: String) -> String {
        norm(s).lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).joined(separator: "-")
    }
    static let allCategoryKeys: [String] = (Categories.all + [""]).map(categoryKey)
    /// Nome exato ganha ("@uber" é só Uber, não Uber Eats); senão vale o começo do nome ou de uma palavra dele.
    static func category(_ cat: String, matches token: String) -> Bool {
        let key = categoryKey(cat)
        if allCategoryKeys.contains(token) { return key == token }
        return key.hasPrefix(token) || key.contains("-" + token)
    }

    /// Categorias para tocar enquanto você digita "@…" ou "!@…" (a última palavra da busca).
    public struct CategorySuggestion: Identifiable, Equatable, Sendable {
        public let cat: String
        public let exclude: Bool
        /// A busca inteira já com o filtro escolhido.
        public let completion: String
        public var id: String { completion }
    }
    public static func categorySuggestions(_ query: String) -> [CategorySuggestion] {
        guard let last = query.split(separator: " ", omittingEmptySubsequences: false).last.map(String.init),
              last.hasPrefix("@") || last.hasPrefix("!@") else { return [] }
        let exclude = last.hasPrefix("!@")
        let partial = slug(String(last.dropFirst(exclude ? 2 : 1)))
        let base = String(query.dropLast(last.count))
        return (Categories.all + [""]).filter { partial.isEmpty || category($0, matches: partial) || categoryKey($0).contains(partial) }
            .map { CategorySuggestion(cat: $0, exclude: exclude, completion: base + (exclude ? "!@" : "@") + categoryKey($0) + " ") }
    }

    public static func matches(_ t: Txn, query: String) -> Bool {
        let p = parse(query)
        if !p.include.isEmpty && !p.include.contains(where: { category(t.cat, matches: $0) }) { return false }
        if p.exclude.contains(where: { category(t.cat, matches: $0) }) { return false }
        return matchesText(t, p.text)
    }

    static func matchesText(_ t: Txn, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        if let a = amountQuery(q) {
            let amt = t.amount
            if a.wholeOnly ? (amt >= a.value && amt < a.value + 1) : abs(amt - a.value) < 0.005 { return true }
        }
        let n = norm(q)
        return norm(t.desc).contains(n) || norm(t.notes).contains(n)
    }

    /// Resultados do mais recente para o mais antigo; `acct` limita a uma conta (tela Contas).
    public static func run(_ d: AppData, query: String, acct: String? = nil) -> [Txn] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !parse(q).isEmpty else { return [] }   // só "@" sem nada ainda: mostra as sugestões, não resultados
        return Ledger.sorted(d.txns.filter { $0.style != "opening" && (acct == nil || $0.acct == acct) && matches($0, query: q) }).reversed()
    }
}

extension Ledger {
    /// Transações já passadas (antes de hoje) que ainda não estão cleared nem reconciliadas, em qualquer mês.
    public static func overdue(_ d: AppData, today: String, acct: String? = nil) -> [Txn] {
        sorted(d.txns.filter { t in
            t.date < today && !t.cleared && !t.locked && t.style != "opening" && Accounts.all.contains(t.acct) && (acct == nil || t.acct == acct)
        })
    }
    public static func isOverdue(_ t: Txn, today: String) -> Bool {
        t.date < today && !t.cleared && !t.locked && t.style != "opening" && Accounts.all.contains(t.acct)
    }
}
