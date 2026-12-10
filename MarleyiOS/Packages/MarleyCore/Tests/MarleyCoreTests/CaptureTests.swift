import XCTest
@testable import MarleyCore

final class CaptureTests: XCTestCase {
    func testParseAmount() {
        func v(_ s: String) -> Double? { Capture.parseAmount(s)?.value }
        XCTAssertEqual(v("€12.50"), 12.5)
        XCTAssertEqual(v("12,50 €"), 12.5)
        XCTAssertEqual(v("1.234,56 €"), 1234.56)
        XCTAssertEqual(v("€1,234.56"), 1234.56)
        XCTAssertEqual(v("R$ 9,90"), 9.9)
        XCTAssertEqual(v("EUR 7"), 7)
        XCTAssertEqual(v("1.234"), 1234)
        XCTAssertEqual(v("0.990"), 0.99)
        XCTAssertEqual(v("12.5"), 12.5)
        XCTAssertNil(v("abc"))
        XCTAssertEqual(Capture.parseAmount("-3,20 €")?.negative, true)
        XCTAssertEqual(Capture.parseAmount("3,20 €")?.negative, false)
    }

    func testNormalizeAndPretty() {
        XCTAssertEqual(Capture.normalize("🛒 Intermarché"), "intermarche")
        XCTAssertEqual(Capture.normalize("AMZN Mktp FR*2K4"), "amazon 2k4")
        XCTAssertEqual(Capture.prettyMerchant("MONOPRIX PARIS 15"), "Monoprix Paris 15")
        XCTAssertEqual(Capture.prettyMerchant("eBay"), "eBay")
    }

    func data() -> AppData {
        makeData([
            T(1, "2026-11-02", "🛒 Monoprix", out: 20, cat: "🛒 Courses & Marché"),
            T(2, "2026-11-03", "Amazon", out: 30, cat: "💁🏻‍♂️ Nando"),
            T(3, "2026-12-06", "Pharmacie Dauriac", out: 12.4, cat: "💊 Santé"),
            T(4, "2026-12-01", "Swile resto", acct: "Swile", out: 9),
        ])
    }

    func testSuggestsPastDescriptionCategoryAndAccount() {
        let s = Capture.Suggester(data())
        let a = s.suggest(CaptureDraft(date: "2026-12-08", merchant: "MONOPRIX PARIS 15", amount: 8.3, card: "Revolut Metal", source: "wallet"))
        XCTAssertEqual(a.desc, "🛒 Monoprix")
        XCTAssertEqual(a.cat, "🛒 Courses & Marché")
        XCTAssertEqual(a.acct, "Revolut")
        XCTAssertNil(a.duplicate)

        let b = s.suggest(CaptureDraft(date: "2026-12-08", merchant: "AMZN Mktp FR", amount: 5, card: "Wise", source: "wallet"))
        XCTAssertEqual(b.desc, "Amazon")
        XCTAssertEqual(b.acct, "Wise")

        let c = s.suggest(CaptureDraft(date: "2026-12-08", merchant: "BOULANGERIE PAUL", amount: 3, source: "siri"))
        XCTAssertEqual(c.desc, "Boulangerie Paul")
        XCTAssertEqual(c.cat, "")
        XCTAssertEqual(c.acct, "Revolut") // conta mais usada
    }

    func testFlagsAlreadyEnteredPurchase() {
        let s = Capture.Suggester(data())
        let d = s.suggest(CaptureDraft(date: "2026-12-07", merchant: "PHARMACIE DAURIAC", amount: 12.4, source: "wallet"))
        XCTAssertEqual(d.duplicate?.id, 3)
        let notDup = s.suggest(CaptureDraft(date: "2026-12-07", merchant: "PHARMACIE DAURIAC", amount: 12.5, source: "wallet"))
        XCTAssertNil(notDup.duplicate)
    }

    func testInboxDropsRepeatsAndRemoves() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)")
        let inbox = CaptureInbox(directory: dir)
        let a = CaptureDraft(date: "2026-12-08", merchant: "Monoprix", amount: 8.3, source: "wallet")
        XCTAssertTrue(inbox.add(a))
        XCTAssertFalse(inbox.add(CaptureDraft(date: "2026-12-08", merchant: "MONOPRIX", amount: 8.3, source: "wallet")))
        XCTAssertTrue(inbox.add(CaptureDraft(date: "2026-12-08", merchant: "Monoprix", amount: 9, source: "wallet")))
        XCTAssertEqual(inbox.load().count, 2)
        // mesma loja e valor, outro cartão (parte no Swile, parte no Revolut): é outra compra
        XCTAssertTrue(inbox.add(CaptureDraft(date: "2026-12-08", merchant: "Monoprix", amount: 9, card: "Swile", source: "wallet")))
        inbox.remove(inbox.load().first { $0.card == "Swile" }!.id)
        inbox.log(CaptureLogEntry(amountText: "€9,00", merchant: "Monoprix", card: "Revolut", outcome: .saved))
        inbox.log(CaptureLogEntry(amountText: "x", merchant: "Y", card: "", outcome: .badAmount))
        XCTAssertEqual(inbox.loadLog().map(\.outcome), [.badAmount, .saved])
        inbox.remove(a.id)
        XCTAssertEqual(inbox.load().map(\.amount), [9])
        try? FileManager.default.removeItem(at: dir)
    }

    func testMakeTxnIsNotCleared() {
        let d = CaptureDraft(date: "2026-12-08", merchant: "x", amount: 4, source: "siri")
        let t = Capture.makeTxn(d, .init(desc: "X", cat: "c", acct: "Wise", duplicate: nil), id: 99)
        XCTAssertEqual(t.out, 4); XCTAssertFalse(t.cleared); XCTAssertEqual(t.acct, "Wise"); XCTAssertEqual(t.cat, "c")
    }
}

final class WidgetSnapshotTests: XCTestCase {
    func testMakePickAndRoundTrip() throws {
        let d = makeData([
            T(1, "2026-11-02", "Monoprix", out: 20, cat: "🛒 Courses & Marché"),
            T(2, "2026-11-03", "Resto", out: 30, cat: "🍕 Uber Eats & Restos"),
            T(3, "2026-11-01", "Esquecida", out: 5),
        ], budgets: [("2026-11", [("🛒 Courses & Marché", 100), ("🍕 Uber Eats & Restos", 10)])])
        let s = WidgetSnapshot.make(d, today: "2026-11-05", reviewCount: 2)
        XCTAssertEqual(s.month, "2026-11")
        XCTAssertEqual(s.overdueCount, 3)
        XCTAssertEqual(s.reviewCount, 2)
        XCTAssertEqual(s.categories.map(\.cat), ["🍕 Uber Eats & Restos", "🛒 Courses & Marché"])
        XCTAssertEqual(s.pick([], count: 5).first?.cat, "🍕 Uber Eats & Restos") // estourada primeiro
        XCTAssertEqual(s.pick(["🛒 Courses & Marché", "💊 Inexistente"], count: 5).map(\.available), [80, 0])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString)")
        s.save(to: dir)
        XCTAssertEqual(WidgetSnapshot.load(from: dir), s)
        try? FileManager.default.removeItem(at: dir)
    }
}
