import XCTest
@testable import MarleyCore

final class TagsTests: XCTestCase {
    func testExtract() {
        XCTAssertEqual(Tags.extract("jantar #Portugal2027 com #família, #portugal2027"), ["portugal2027", "família"])
        XCTAssertEqual(Tags.extract("nº#2 e #1 e # solto e #ok"), ["ok"])
        XCTAssertEqual(Tags.extract("#a #viagem-lisboa"), ["viagem-lisboa"])
        XCTAssertEqual(Tags.extract(""), [])
    }
    func testSummaries() {
        var a = T(1, "2026-10-03", "Hotel", out: 300, cat: "🏝️ Vacances"); a.notes = "#lisboa"
        var b = T(2, "2026-10-04", "Jantar", out: 60, cat: "🍕 Uber Eats & Restos"); b.notes = "#Lisboa #família"
        var c = T(3, "2026-10-05", "Reembolso", in_: 50, cat: "🏝️ Vacances"); c.notes = "volta #lisboa"
        var e = T(4, "2026-11-01", "Presente", out: 20); e.notes = "#família"
        let d = makeData([a, b, c, e])
        let s = Tags.summaries(d)
        XCTAssertEqual(s.map(\.tag), ["família", "lisboa"])
        let l = s.first { $0.tag == "lisboa" }!
        XCTAssertEqual(l.spent, 360); XCTAssertEqual(l.received, 50); XCTAssertEqual(l.count, 3)
        XCTAssertEqual(l.first, "2026-10-03"); XCTAssertEqual(l.last, "2026-10-05")
        XCTAssertEqual(Tags.transactions(d, tag: "LISBOA").map(\.id), [3, 2, 1])
        XCTAssertEqual(Tags.byCategory(d, tag: "lisboa").map(\.cat), ["🏝️ Vacances", "🍕 Uber Eats & Restos"])
        XCTAssertEqual(Tags.byCategory(d, tag: "lisboa").first?.total, 250)
    }
}
