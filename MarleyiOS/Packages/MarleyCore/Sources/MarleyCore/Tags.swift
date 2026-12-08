import Foundation

/// Tags are just "#words" written in the notes ("#portugal2027 #presente"): no new field, the web app and search
/// already see them. This turns them into totals across categories (a trip, an event, a project).
public enum Tags {
    /// Lowercased tags in a text, without the "#", in order, no repeats.
    public static func extract(_ text: String) -> [String] {
        var out: [String] = []
        var i = text.startIndex
        while let hash = text[i...].firstIndex(of: "#") {
            let start = text.index(after: hash)
            // "#" precisa estar no começo ou depois de espaço/pontuação (não pega "nº#2" nem URLs com âncora)
            let okBefore = hash == text.startIndex || !(text[text.index(before: hash)].isLetter || text[text.index(before: hash)].isNumber)
            var end = start
            while end < text.endIndex, text[end].isLetter || text[end].isNumber || text[end] == "_" || text[end] == "-" { end = text.index(after: end) }
            let word = String(text[start..<end]).lowercased()
            if okBefore, word.count >= 2, word.contains(where: \.isLetter), !out.contains(word) { out.append(word) }
            i = end > start ? end : start
            if i >= text.endIndex { break }
        }
        return out
    }

    public struct Summary: Identifiable, Equatable, Sendable {
        public let tag: String
        public let spent: Double
        public let received: Double
        public let count: Int
        public let first: String
        public let last: String
        public var id: String { tag }
        public var net: Double { received - spent }
    }

    /// Every tag with its totals, most recently used first. Transfers don't count as spending.
    public static func summaries(_ d: AppData) -> [Summary] {
        var acc: [String: (spent: Double, received: Double, count: Int, first: String, last: String)] = [:]
        for t in d.txns where !t.notes.isEmpty && !t.isTransfer {
            for tag in extract(t.notes) {
                var a = acc[tag] ?? (0, 0, 0, t.date, t.date)
                a.spent += t.out; a.received += t.in_; a.count += 1
                a.first = min(a.first, t.date); a.last = max(a.last, t.date)
                acc[tag] = a
            }
        }
        return acc.map { Summary(tag: $0.key, spent: $0.value.spent, received: $0.value.received, count: $0.value.count, first: $0.value.first, last: $0.value.last) }
            .sorted { ($0.last, $0.tag) > ($1.last, $1.tag) }
    }

    /// Transactions with a tag, newest first.
    public static func transactions(_ d: AppData, tag: String) -> [Txn] {
        d.txns.filter { extract($0.notes).contains(tag.lowercased()) }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// Spending of a tag per category, largest first.
    public static func byCategory(_ d: AppData, tag: String) -> [(cat: String, total: Double)] {
        var m: [String: Double] = [:]
        for t in transactions(d, tag: tag) where !t.isTransfer { m[t.cat, default: 0] += t.out - t.in_ }
        return m.map { ($0.key, $0.value) }.filter { abs($0.1) > 0.004 }.sorted { $0.1 > $1.1 }
    }
}
