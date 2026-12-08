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
        XCTAssertTrue(weekly.body.contains("em 1 compra "), weekly.body)

        var off = ReminderPrefs(); off.due = false; off.weekly = false; off.review = false; off.overdue = false
        XCTAssertTrue(Reminders.plan(d, today: "2026-12-08", nowMinutes: 600, reviewCount: 2, prefs: off).isEmpty)
        // 20h passou: o aviso de "amanhã" de hoje às 19h não entra mais
        XCTAssertFalse(Reminders.plan(d, today: "2026-12-08", nowMinutes: 20 * 60 + 30, reviewCount: 0, prefs: ReminderPrefs()).contains { $0.id == "due-2026-12-09" })
    }
}
