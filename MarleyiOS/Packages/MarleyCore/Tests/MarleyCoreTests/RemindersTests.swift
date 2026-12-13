import XCTest
@testable import MarleyCore

final class RemindersTests: XCTestCase {
    func testDates() {
        XCTAssertEqual(Day.addDays("2026-12-31", 1), "2027-01-01")
        XCTAssertEqual(Day.addDays("2026-03-01", -1), "2026-02-28")
        XCTAssertEqual(Day.weekday("2026-12-13"), 1) // domingo
    }

    func testPlan() {
        // hoje: terça 2026-12-08, 10h
        let d = makeData([
            T(1, "2026-12-09", "Aluguel", out: 900),
            T(2, "2026-12-09", "Netflix", out: 13),
            T(3, "2026-12-15", "Salário", in_: 3000),
            T(4, "2026-12-30", "Longe demais", out: 5),
            T(5, "2026-12-10", "Já cleared", out: 5, cleared: true),
            T(6, "2026-12-05", "Esquecida", out: 7, cat: "🛒 Courses & Marché"),
            T(7, "2026-12-07", "Mercado", out: 20, cat: "🛒 Courses & Marché", cleared: true),
        ], months: ["2026-12"])
        let p = Reminders.plan(d, today: "2026-12-08", nowMinutes: 600, reviewCount: 2, prefs: ReminderPrefs())
        XCTAssertEqual(p.map(\.id), ["due-2026-12-09", "review", "overdue", "weekly", "due-2026-12-15"])
        let due = p[0]
        XCTAssertEqual(due.day, "2026-12-08"); XCTAssertEqual(due.hour, 19)
        XCTAssertEqual(due.title, "Amanhã: 2 lançamentos")
        XCTAssertTrue(due.body.hasPrefix("Aluguel"))
        XCTAssertEqual(p.first { $0.id == "overdue" }?.day, "2026-12-09") // 9h de hoje já passou
        XCTAssertEqual(p.first { $0.id == "review" }?.day, "2026-12-08")
        let weekly = p.first { $0.id == "weekly" }!
        XCTAssertEqual(weekly.day, "2026-12-13")
        XCTAssertTrue(weekly.body.contains("em 1 compra"), weekly.body)
        XCTAssertTrue(weekly.body.contains("(até terça)"), weekly.body)   // montado na terça

        var off = ReminderPrefs(); off.due = false; off.weekly = false; off.review = false; off.overdue = false
        XCTAssertTrue(Reminders.plan(d, today: "2026-12-08", nowMinutes: 600, reviewCount: 2, prefs: off).isEmpty)
        // 20h passou: o aviso de "amanhã" de hoje às 19h não entra mais
        XCTAssertFalse(Reminders.plan(d, today: "2026-12-08", nowMinutes: 20 * 60 + 30, reviewCount: 0, prefs: ReminderPrefs()).contains { $0.id == "due-2026-12-09" })
    }

    func testWeekSummaryComparesWithNormal() {
        // 4 semanas anteriores com 100 € no dia a dia (seg a qua); esta semana 150 €; aluguel e parcela não contam
        var txns: [Txn] = []
        var id = 1
        for monday in ["2026-11-09", "2026-11-16", "2026-11-23", "2026-11-30"] {
            txns.append(T(id, monday, "Mercado", out: 60, cat: "🛒 Courses & Marché")); id += 1
            txns.append(T(id, Day.addDays(monday, 2), "Resto", out: 40, cat: "🍕 Uber Eats & Restos")); id += 1
            txns.append(T(id, Day.addDays(monday, 5), "Sábado", out: 500, cat: "🛒 Courses & Marché")); id += 1   // fora do trecho seg–qua
        }
        txns.append(T(id, "2026-12-07", "Mercado", out: 60, cat: "🛒 Courses & Marché")); id += 1
        txns.append(T(id, "2026-12-08", "Resto", out: 90, cat: "🍕 Uber Eats & Restos")); id += 1
        txns.append(T(id, "2026-12-08", "Aluguel", out: 2800, cat: "💸 Bail", style: "fixed")); id += 1
        txns.append(T(id, "2026-12-09", "Sofá 2/6", out: 300, cat: "🛋️ Équipement Maison")); id += 1
        let d = makeData(txns, months: ["2026-11", "2026-12"])
        let w = Reminders.weekSummary(d, sunday: "2026-12-13", today: "2026-12-09")
        XCTAssertEqual(w.through, "2026-12-09")
        XCTAssertEqual(w.spent, 150); XCTAssertEqual(w.count, 2)
        XCTAssertEqual(w.weeks, 4); XCTAssertEqual(w.normal, 100)
        XCTAssertEqual(w.title, "Semana 50% acima do normal")
        XCTAssertEqual(w.topRise, Reminders.CategoryDelta(cat: "🍕 Uber Eats & Restos", delta: 50))
        XCTAssertTrue(w.body.hasPrefix("\(Money.eur(150)) no dia a dia (até quarta), em 2 compras; o normal é \(Money.eur(100)). Maior alta: Uber Eats & Restos +\(Money.eur(50))."), w.body)
        // pouco histórico: sem comparação
        let short = Reminders.weekSummary(makeData(Array(txns.suffix(4)), months: ["2026-12"]), sunday: "2026-12-13", today: "2026-12-13")
        XCTAssertNil(short.normal); XCTAssertEqual(short.title, "Resumo da semana")
    }
}
