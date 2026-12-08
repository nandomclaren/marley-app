import XCTest
@testable import MarleyCore

final class ForecastTests: XCTestCase {
    func data() -> AppData {
        var d = makeData([
            T(1, "2026-11-02", "Salário", in_: 3000),
            T(2, "2026-11-05", "Aluguel", out: 1500, cat: "💸 Bail"),
            T(3, "2026-11-20", "Mercado", out: 300, cat: "🛒 Courses & Marché"),
            T(4, "2026-12-03", "Mercado", out: 250, cat: "🛒 Courses & Marché"),
            T(5, "2026-12-10", "Aluguel", out: 1500, cat: "💸 Bail"),
            T(6, "2026-12-15", "Para Wise", out: 200),
            T(7, "2026-12-15", "Para Wise", acct: "Wise", in_: 200),
            T(8, "2026-12-28", "Salário", in_: 3000),
        ], months: ["2026-11", "2026-12"], budgets: [("2026-11", [("🛒 Courses & Marché", 250), ("💸 Bail", 1500)])])
        d.txns[5].transferKey = "k"; d.txns[6].transferKey = "k"
        return d
    }

    func testForecastWalksScheduledItemsAndStopsAtLastMonth() {
        let d = data()
        let r = Forecast.run(d, today: "2026-12-05", days: 60)
        XCTAssertEqual(r.points.first?.day, "2026-12-05")
        XCTAssertEqual(r.points.last?.day, "2026-12-31")       // não passa do último mês existente
        XCTAssertEqual(r.points.first?.total, 1250 + 3000 - 1500 - 300 - 250)
        let low = r.low()!
        XCTAssertEqual(low.day, "2026-12-10"); XCTAssertEqual(low.total, 700)
        XCTAssertEqual(r.low("Wise")?.value("Wise"), 200)
        XCTAssertEqual(r.end?.total, 3700)
        XCTAssertEqual(r.points.first { $0.day == "2026-12-15" }?.byAccount["Wise"], 400)
        XCTAssertEqual(r.bigOutflows.map(\.id), [5])          // transferência não é saída
        XCTAssertEqual(Forecast.run(d, today: "2026-12-05", days: 10).points.last?.day, "2026-12-15")
    }

    func testMonthReview() {
        let r = MonthReview.make(data(), month: "2026-11", today: "2026-12-05")
        XCTAssertEqual(r.income, 3000); XCTAssertEqual(r.spending, 1800); XCTAssertEqual(r.net, 1200)
        XCTAssertEqual(r.savingsRate!, 0.4, accuracy: 0.0001)
        XCTAssertEqual(r.topCategories.map(\.cat), ["💸 Bail", "🛒 Courses & Marché"])
        XCTAssertEqual(r.overspent.map(\.cat), ["🛒 Courses & Marché"])
        XCTAssertEqual(r.startBalance, 1250); XCTAssertEqual(r.endBalance, 2450)
        XCTAssertNil(r.averageSpending)
        XCTAssertFalse(r.isPartial)
        let dec = MonthReview.make(data(), month: "2026-12", today: "2026-12-05")
        XCTAssertTrue(dec.isPartial)
        XCTAssertEqual(dec.averageSpending, 1800)
        XCTAssertEqual(dec.income, 3000)          // a entrada da transferência não conta
        XCTAssertEqual(dec.spending, 1750)        // nem a saída
        XCTAssertEqual(MonthReview.defaultMonth(today: "2026-12-05"), "2026-11")
        XCTAssertEqual(MonthReview.defaultMonth(today: "2026-12-20"), "2026-12")
        XCTAssertTrue(r.aiPrompt.contains("Novembro 2026"))
    }
}
