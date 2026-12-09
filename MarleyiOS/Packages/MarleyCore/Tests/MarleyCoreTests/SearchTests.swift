import XCTest
@testable import MarleyCore

final class SearchTests: XCTestCase {
    func data() -> AppData {
        var a = T(1, "2026-10-03", "Botinalco", out: 38.45, cat: "🛒 Courses & Marché"); a.notes = "presente da Sá"
        let b = T(2, "2026-11-20", "Pharmacie Dauriac", out: 26.98)
        let c = T(3, "2026-11-25", "eBay 1/4", acct: "Wise", out: 16.99)
        let d = T(4, "2026-12-01", "Salário", in_: 38)
        return makeData([a, b, c, d])
    }
    func testByDescriptionIgnoringAccentsAndCase() {
        XCTAssertEqual(TxnSearch.run(data(), query: "pharmacie").map(\.id), [2])
        XCTAssertEqual(TxnSearch.run(data(), query: "SALARIO").map(\.id), [4])
    }
    func testByNotes() { XCTAssertEqual(TxnSearch.run(data(), query: "presente da sa").map(\.id), [1]) }
    func testByAmount() {
        XCTAssertEqual(TxnSearch.run(data(), query: "38,45").map(\.id), [1])
        XCTAssertEqual(TxnSearch.run(data(), query: "38.45 €").map(\.id), [1])
        XCTAssertEqual(TxnSearch.run(data(), query: "38").map(\.id), [4, 1])   // 38,00 a 38,99, mais recente primeiro
        XCTAssertEqual(TxnSearch.run(data(), query: "26,9").map(\.id), [])       // valor exato quando tem decimal
    }
    func testNumbersInsideDescriptionsStillMatchAsText() { XCTAssertEqual(TxnSearch.run(data(), query: "1/4").map(\.id), [3]) }
    func testAccountFilterAndEmptyQuery() {
        XCTAssertEqual(TxnSearch.run(data(), query: "e", acct: "Wise").map(\.id), [3])
        XCTAssertEqual(TxnSearch.run(data(), query: "  ").count, 0)
    }
    func testOverdue() {
        var d = makeData([
            T(1, "2026-10-03", "Esquecida", out: 5),                      // atrasada, outro mês
            T(2, "2026-12-07", "Ontem", out: 5),                           // atrasada
            T(3, "2026-12-08", "Hoje", out: 5),                            // hoje não conta
            T(4, "2026-12-01", "Cleared", out: 5, cleared: true),
            T(5, "2026-11-01", "Reconciliada", out: 5, locked: true),
            T(6, "2026-12-20", "Futura", out: 5),
            T(7, "2026-12-05", "Wise", acct: "Wise", out: 5),
        ])
        d.txns.append(T(9001, "2026-03-25", "ajuste", acct: "—", in_: 6600))  // conta interna não conta
        XCTAssertEqual(Ledger.overdue(d, today: "2026-12-08").map(\.id), [1, 7, 2])
        XCTAssertEqual(Ledger.overdue(d, today: "2026-12-08", acct: "Wise").map(\.id), [7])
        XCTAssertTrue(Ledger.isOverdue(d.txn(2)!, today: "2026-12-08"))
        XCTAssertFalse(Ledger.isOverdue(d.txn(3)!, today: "2026-12-08"))
    }
}

final class CategorySearchTests: XCTestCase {
    func data() -> AppData {
        makeData([
            T(1, "2026-10-03", "Amazon", out: 30, cat: "💁🏻‍♂️ Nando"),
            T(2, "2026-10-04", "Amazon", out: 20, cat: "🛒 Courses & Marché"),
            T(3, "2026-10-05", "Amazon", out: 10),
            T(4, "2026-10-06", "Uber", out: 12, cat: "🚖 Uber"),
            T(5, "2026-10-07", "Deliveroo", out: 25, cat: "🍕 Uber Eats & Restos"),
        ])
    }
    func ids(_ q: String) -> [Int] { TxnSearch.run(data(), query: q).map(\.id) }

    func testIncludeExcludeAndText() {
        XCTAssertEqual(ids("amazon @nando"), [1])
        XCTAssertEqual(ids("amazon !@nando"), [3, 2])
        XCTAssertEqual(ids("@courses-marche"), [2])
        XCTAssertEqual(ids("@marche"), [2])                       // começo de qualquer palavra
        XCTAssertEqual(ids("amazon @sem-categoria"), [3])
        XCTAssertEqual(ids("@nando @courses"), [2, 1])           // várias = qualquer uma delas
        XCTAssertEqual(ids("@uber"), [4])                         // nome exato não pega Uber Eats
        XCTAssertEqual(ids("@ube"), [5, 4])
        XCTAssertEqual(ids("@"), [])                              // ainda escolhendo
        XCTAssertEqual(ids("30 @nando"), [1])
    }
    func testSuggestions() {
        let s = TxnSearch.categorySuggestions("amazon @na")
        XCTAssertEqual(s.map(\.cat), ["💁🏻‍♂️ Nando"])
        XCTAssertEqual(s.first?.completion, "amazon @nando ")
        let ex = TxnSearch.categorySuggestions("amazon !@cour")
        XCTAssertEqual(ex.first?.completion, "amazon !@courses-marche ")
        XCTAssertTrue(ex.first!.exclude)
        XCTAssertEqual(TxnSearch.categorySuggestions("amazon @").count, Categories.all.count + 1)
        XCTAssertTrue(TxnSearch.categorySuggestions("amazon @nando ").isEmpty)  // já escolheu
        XCTAssertTrue(TxnSearch.categorySuggestions("amazon").isEmpty)
    }
}
