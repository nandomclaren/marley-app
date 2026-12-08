import XCTest
@testable import MarleyCore

final class GoalsTests: XCTestCase {
    func data() -> AppData {
        var d = makeData([
            T(1, "2026-11-01", "Salário", in_: 2000),
            T(2, "2026-11-05", "Mercado", out: 300, cat: "🛒 Courses & Marché"),
        ], months: ["2026-11", "2026-12"], budgets: [("2026-11", [("🛒 Courses & Marché", 400), ("🎒 Open Sky", 500)])])
        d.setGoal("🛒 Courses & Marché", Goal(type: "monthly", target: 450))
        d.setGoal("🎒 Open Sky", Goal(type: "target_date", target: 3500, targetDate: "2027-06-30"))
        d.setGoal("💸 Bail", Goal(type: "monthly", target: 900))
        return d
    }

    func testGoalRoundTripKeepsOtherFields() throws {
        var d = try AppData.parse(#"{"_lastModified":1,"months":["2026-11"],"balances":{},"budgets":{},"goals":{"🎒 Open Sky":{"type":"target_date","target":30658,"targetDate":"2027-06-30","monthlyContrib":2252,"note":"École"}},"txns":[]}"#)
        XCTAssertEqual(d.goal("🎒 Open Sky")?.monthlyContrib, 2252)
        var g = d.goal("🎒 Open Sky")!; g.target = 31000
        d.setGoal("🎒 Open Sky", g)
        XCTAssertEqual(d.rest["goals"]?.objectValue?["🎒 Open Sky"]?.objectValue?["note"]?.stringValue, "École")
        d.setGoal("🎒 Open Sky", nil)
        XCTAssertNil(d.goal("🎒 Open Sky"))
    }

    func testStatusAndUnderfunded() {
        let d = data()
        // dezembro: Courses carrega 100 (400-300) → faltam 350 para 450
        let c = Goals.status(d, cat: "🛒 Courses & Marché", month: "2026-12")!
        XCTAssertEqual(c.have, 100); XCTAssertEqual(c.needed, 350)
        // Open Sky: 500 guardados, faltam 3000 em 7 meses (dez→jun)
        let o = Goals.status(d, cat: "🎒 Open Sky", month: "2026-12")!
        XCTAssertEqual(o.monthsLeft, 7); XCTAssertEqual(o.monthlyAmount, 3000.0 / 7, accuracy: 0.001)
        XCTAssertEqual(o.progress, 500.0 / 3500, accuracy: 0.0001)
        XCTAssertEqual(Goals.underfunded(d, month: "2026-12").map(\.cat), ["💸 Bail", "🛒 Courses & Marché", "🎒 Open Sky"].sorted { a, b in
            // mensais primeiro, na ordem das categorias; depois as por data
            let order = Categories.all; return (order.firstIndex(of: a) ?? 0) < (order.firstIndex(of: b) ?? 0)
        }.filter { $0 != "🎒 Open Sky" } + ["🎒 Open Sky"])
    }

    func testPlanNeverAssignsMoreThanAAlocar() {
        var d = data()
        let aa = Ledger.aAlocar(d, today: "2026-12-01")   // 2000 recebidos − 900 orçados = 1100
        XCTAssertEqual(aa, 1100)
        let p = Goals.plan(d, month: "2026-12", today: "2026-12-01")
        XCTAssertEqual(p.reduce(0) { $0 + $1.amount }, 1100, accuracy: 0.001)
        Goals.apply(&d, month: "2026-12", plan: p)
        XCTAssertEqual(Ledger.aAlocar(d, today: "2026-12-01"), 0, accuracy: 0.001)
        XCTAssertEqual(d.budget("2026-12", "🛒 Courses & Marché"), 350) // na ordem das categorias
        XCTAssertEqual(d.budget("2026-12", "💸 Bail"), 750) // só o que sobrou
        XCTAssertTrue(Goals.plan(d, month: "2026-12", today: "2026-12-01").isEmpty)
    }
}
