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

    public static func matches(_ t: Txn, query: String) -> Bool {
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
        guard !q.isEmpty else { return [] }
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
