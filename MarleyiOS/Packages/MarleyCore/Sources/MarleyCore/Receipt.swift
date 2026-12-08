import Foundation

/// Reads what matters from the text lines of a photographed receipt (OCR runs on the iPhone, nothing is sent anywhere).
public enum Receipt {
    public struct Result: Equatable, Sendable {
        public var merchant: String?
        public var total: Double?
        public var date: String?
    }

    static let totalWords = ["total ttc", "total a payer", "total à payer", "montant ttc", "net a payer", "net à payer", "a payer", "à payer",
                             "total", "montant", "valor total", "total a pagar", "amount due", "balance due", "cb", "carte"]
    static let skipMerchant = ["ticket", "facture", "recu", "reçu", "bienvenue", "welcome", "merci", "tel", "tél", "siret", "tva", "date", "caisse"]

    /// Money-looking tokens in a line ("23,40", "1 234,56 €", "EUR 7.00"), as values.
    static func amounts(in line: String) -> [Double] {
        let pattern = #"(?<![\d.,])\d{1,3}(?:[ .\x{00A0}\x{202F}]\d{3})*[.,]\d{2}(?![\d])"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = line as NSString
        return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap {
            Capture.parseAmount(ns.substring(with: $0.range).replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: "\u{202F}", with: ""))?.value
        }
    }

    public static func parse(lines raw: [String], today: String) -> Result {
        let lines = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var r = Result()

        // total: a linha com a palavra mais forte ("total ttc" > "total" > "cb"); sem nenhuma, o maior valor
        var best: (rank: Int, value: Double)?
        for (i, line) in lines.enumerated() {
            let low = Capture.normalize(line)
            guard let rank = totalWords.firstIndex(where: { low.contains(Capture.normalize($0)) }) else { continue }
            // o valor pode estar na mesma linha ou na seguinte
            let vals = amounts(in: line) + (i + 1 < lines.count && amounts(in: line).isEmpty ? amounts(in: lines[i + 1]) : [])
            guard let v = vals.max(), v > 0 else { continue }
            if best == nil || rank < best!.rank || (rank == best!.rank && v > best!.value) { best = (rank, v) }
        }
        r.total = best?.value ?? lines.flatMap(amounts).max()

        // data: dd/mm/aaaa, dd/mm/aa, dd.mm.aaaa, dd-mm-aaaa (não aceita datas no futuro)
        let datePattern = #"(?<!\d)(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2,4})(?!\d)"#
        if let re = try? NSRegularExpression(pattern: datePattern) {
            for line in lines {
                let ns = line as NSString
                for m in re.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    guard let d = Int(ns.substring(with: m.range(at: 1))), let mo = Int(ns.substring(with: m.range(at: 2))),
                          var y = Int(ns.substring(with: m.range(at: 3))), (1...31).contains(d), (1...12).contains(mo) else { continue }
                    if y < 100 { y += 2000 }
                    let s = String(format: "%04d-%02d-%02d", y, mo, d)
                    if s <= today && y >= 2020 { r.date = s; break }
                }
                if r.date != nil { break }
            }
        }

        // comerciante: a primeira linha "de nome" no topo (letras, sem cara de endereço/telefone/valor)
        for line in lines.prefix(6) {
            let low = Capture.normalize(line)
            let letters = line.filter(\.isLetter).count
            guard letters >= 3, Double(letters) / Double(max(line.count, 1)) > 0.5, amounts(in: line).isEmpty,
                  !skipMerchant.contains(where: { low.hasPrefix(Capture.normalize($0)) }) else { continue }
            r.merchant = Capture.prettyMerchant(line)
            break
        }
        return r
    }
}
