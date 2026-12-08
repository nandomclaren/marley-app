import XCTest
@testable import MarleyCore

final class ReceiptTests: XCTestCase {
    func testFrenchSupermarket() {
        let lines = ["MONOPRIX", "71 RUE SAINT-DOMINIQUE", "75007 PARIS", "TEL 01 45 51 00 00", "LAIT DEMI ECREME   1,15", "PAIN COMPLET   2,40",
                     "FROMAGE   12,90", "TOTAL TTC   16,45", "CB   16,45", "TVA 5,5%   0,86", "05/12/2026 18:42", "MERCI DE VOTRE VISITE"]
        let r = Receipt.parse(lines: lines, today: "2026-12-08")
        XCTAssertEqual(r.merchant, "Monoprix")
        XCTAssertEqual(r.total, 16.45)
        XCTAssertEqual(r.date, "2026-12-05")
    }
    func testTotalOnNextLineAndThousands() {
        let r = Receipt.parse(lines: ["Ticket de caisse", "Boulangerie Paul", "Montant", "1 234,56 €", "Le 03.12.26"], today: "2026-12-08")
        XCTAssertEqual(r.merchant, "Boulangerie Paul")
        XCTAssertEqual(r.total, 1234.56)
        XCTAssertEqual(r.date, "2026-12-03")
    }
    func testFallbackLargestAndNoFutureDate() {
        let r = Receipt.parse(lines: ["Café", "Espresso 2,20", "Croissant 1,60", "31/12/2026"], today: "2026-12-08")
        XCTAssertEqual(r.total, 2.20)
        XCTAssertNil(r.date)
        XCTAssertEqual(r.merchant, "Café")
    }
}
