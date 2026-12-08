import XCTest
@testable import MarleyCore

final class PayeesTests: XCTestCase {
    func testDuplicatesAndRename() throws {
        var d = makeData([
            T(1, "2026-10-01", "Intermarché", out: 10), T(2, "2026-10-02", "Intermarché", out: 10), T(3, "2026-10-03", "🛒 intermarché", out: 10),
            T(4, "2026-10-04", "Monoprix", out: 5), T(5, "2026-10-05", "eBay 1/4", out: 5), T(6, "2026-11-05", "eBay 2/4", out: 5),
            T(7, "2026-10-06", "netflix", out: 13, recurring: true, locked: true),
            T(8, "2026-10-07", "Netflix", out: 13, recurring: true),
        ])
        d.addSkipRecurring("2026-12", "netflix")
        let g = Payees.duplicates(d)
        XCTAssertEqual(g.map(\.key), ["intermarche", "netflix"])
        XCTAssertEqual(g[0].variants.map(\.desc), ["Intermarché", "🛒 intermarché"])
        let n = Payees.rename(&d, from: ["netflix", "Netflix"], to: "Netflix")
        XCTAssertEqual(n, 1)
        XCTAssertEqual(d.txn(7)?.desc, "Netflix")
        XCTAssertTrue(d.txn(7)!.locked)                      // só a descrição muda
        XCTAssertEqual(d.skipRecurring("2026-12"), ["Netflix"])
        XCTAssertEqual(Payees.duplicates(d).map(\.key), ["intermarche"])
    }

    func testSubscriptions() {
        let d = makeData([
            T(1, "2026-10-04", "Netflix", out: 13.49, recurring: true),
            T(2, "2026-11-04", "Netflix", out: 15.99, recurring: true),
            T(3, "2026-12-04", "Netflix", out: 15.99, recurring: true),
            T(4, "2026-11-01", "Aluguel", out: 1500, style: "fixed"),
            T(5, "2026-12-01", "Aluguel", out: 1500, style: "fixed"),
            T(6, "2026-06-01", "Antiga", out: 9, recurring: true),
            T(7, "2026-12-26", "Salário", in_: 3000, style: "salary"),
            T(8, "2027-01-04", "Netflix", out: 17.99, recurring: true),
        ], months: ["2026-10", "2026-11", "2026-12", "2027-01"])
        let s = Subscriptions.list(d, today: "2026-12-08")
        XCTAssertEqual(s.map(\.desc), ["Aluguel", "Netflix"])
        let n = s[1]
        XCTAssertEqual(n.amount, 15.99); XCTAssertEqual(n.previous, 15.99); XCTAssertFalse(n.increased)
        let jan = Subscriptions.list(d, today: "2027-01-05").first { $0.desc == "Netflix" }!
        XCTAssertEqual(jan.amount, 17.99); XCTAssertTrue(jan.increased)
        let nov = Subscriptions.list(d, today: "2026-11-05").first { $0.desc == "Netflix" }!
        XCTAssertTrue(nov.increased)  // 13,49 → 15,99
    }
}
