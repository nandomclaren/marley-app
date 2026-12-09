import XCTest
@testable import MarleyCore

final class GroupsTests: XCTestCase {
    func base() -> AppData {
        makeData([T(1, "2026-11-02", "Amazon", out: 60, cat: "💁🏻‍♂️ Nando"), T(2, "2026-11-03", "Mercado", out: 20, cat: "🛒 Courses & Marché")])
    }

    func testTransferCreateEditDelete() {
        var d = base()
        let aBefore = Ledger.aAlocar(d, today: "2026-11-30")
        Groups.saveTransfer(&d, replacing: [], date: "2026-11-05", from: "Revolut", to: "Swile", amount: 25, desc: "Recarga Swile", notes: "")
        XCTAssertEqual(d.txns.count, 4)
        let half = d.txns.last!
        let sides = Groups.transferSides(d, half)!
        XCTAssertEqual(sides.from.acct, "Revolut"); XCTAssertEqual(sides.from.out, 25)
        XCTAssertEqual(sides.to.acct, "Swile"); XCTAssertEqual(sides.to.in_, 25)
        XCTAssertEqual(sides.from.transferKey, sides.to.transferKey)
        XCTAssertTrue(sides.from.cat.isEmpty && sides.to.cat.isEmpty)
        // não mexe no A Alocar nem nos gastos por categoria
        XCTAssertEqual(Ledger.aAlocar(d, today: "2026-11-30"), aBefore, accuracy: 0.001)
        XCTAssertEqual(Ledger.balances(d, asOf: "2026-11-30")["Swile"]! - Ledger.balances(base(), asOf: "2026-11-30")["Swile"]!, 25, accuracy: 0.001)

        // editar: cleared fica no lado cuja conta não mudou
        d.update(sides.from.id) { $0.cleared = true }
        d.update(sides.to.id) { $0.cleared = true }
        Groups.saveTransfer(&d, replacing: Groups.members(d, half), date: "2026-11-06", from: "Revolut", to: "Wise", amount: 30, desc: "Para Wise", notes: "n")
        let s2 = Groups.transferSides(d, d.txn(sides.from.id)!)!
        XCTAssertEqual(s2.from.id, sides.from.id); XCTAssertEqual(s2.to.id, sides.to.id)
        XCTAssertTrue(s2.from.cleared); XCTAssertFalse(s2.to.cleared)
        XCTAssertEqual(s2.to.acct, "Wise"); XCTAssertEqual(s2.to.in_, 30); XCTAssertEqual(s2.from.date, "2026-11-06")
        XCTAssertEqual(d.txns.count, 4)

        Groups.delete(&d, s2.to)
        XCTAssertEqual(d.txns.map(\.id), [1, 2])
    }

    func testConvertPlainToTransferAndBack() {
        var d = base()
        Groups.saveTransfer(&d, replacing: [d.txn(2)!], date: "2026-11-03", from: "Revolut", to: "Wise", amount: 20, desc: "Mercado", notes: "")
        XCTAssertEqual(d.txns.count, 3)
        XCTAssertTrue(d.txn(2)!.isTransfer)
        XCTAssertEqual(d.txn(2)!.out, 20)
        // volta a ser uma saída normal (uma linha = sem divisão)
        Groups.saveSplit(&d, replacing: Groups.members(d, d.txn(2)!), date: "2026-11-03", desc: "Mercado", acct: "Revolut", notes: "",
                         isIncome: false, uncertain: false, lines: [.init(cat: "🛒 Courses & Marché", amount: 20)])
        XCTAssertEqual(d.txns.count, 2)
        XCTAssertFalse(d.txn(2)!.isTransfer); XCTAssertFalse(d.txn(2)!.isSplit)
        XCTAssertNil(d.txn(2)!.raw["transfer"])
    }

    func testSplitCreateEditCollapseDelete() {
        var d = base()
        let spentBefore = Ledger.spent(d, month: "2026-11")
        d.update(1) { $0.cleared = true }
        Groups.saveSplit(&d, replacing: [d.txn(1)!], date: "2026-11-02", desc: "Amazon", acct: "Revolut", notes: "pedido",
                         isIncome: false, uncertain: false,
                         lines: [.init(cat: "💁🏻‍♂️ Nando", amount: 25), .init(cat: "🪛 Entretien & Fournitures", amount: 35)])
        let parts = Groups.members(d, d.txn(1)!)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.map(\.out), [25, 35])
        XCTAssertTrue(parts.allSatisfy { $0.cleared && $0.notes == "pedido" && $0.splitKey == parts[0].splitKey })
        let spent = Ledger.spent(d, month: "2026-11")
        XCTAssertEqual(spent["💁🏻‍♂️ Nando"], 25)
        XCTAssertEqual(spent["🪛 Entretien & Fournitures"], 35)
        XCTAssertEqual(Ledger.balances(d, asOf: "2026-11-30"), Ledger.balances(base(), asOf: "2026-11-30"))
        XCTAssertNotEqual(spent["💁🏻‍♂️ Nando"], spentBefore["💁🏻‍♂️ Nando"])

        // uma linha a mais, depois uma a menos (ids reaproveitados)
        Groups.saveSplit(&d, replacing: parts, date: "2026-11-02", desc: "Amazon", acct: "Revolut", notes: "", isIncome: false, uncertain: false,
                         lines: [.init(cat: "a", amount: 10), .init(cat: "b", amount: 20), .init(cat: "c", amount: 30)])
        XCTAssertEqual(Groups.members(d, d.txn(1)!).count, 3)
        let rows = Groups.collapse(d.txns.sorted { $0.id < $1.id })
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.txn.id == 1 }?.out, 60)
        XCTAssertEqual(Groups.remaining(total: 60, lines: [.init(cat: "a", amount: 10.1), .init(cat: "b", amount: 20)]), 29.9)

        d.update(Groups.members(d, d.txn(1)!)[1].id) { $0.locked = true }
        Groups.delete(&d, d.txn(1)!)
        XCTAssertEqual(d.txns.filter(\.isSplit).count, 1) // a reconciliada fica
    }

    func testSplitReceiptSurvivesSavingAndReopeningFromEitherPart() throws {
        var d = base()
        let lines: [Groups.SplitLine] = [.init(cat: "a", amount: 12), .init(cat: "b", amount: 8)]
        let firstId = d.nextId
        Groups.saveSplit(&d, replacing: [], date: "2026-11-05", desc: "Teste", acct: "Revolut", notes: "",
                         isIncome: false, uncertain: false, lines: lines, receipt: .set("foto-1"))

        // Reopens from the stored document, not the editor's in-memory state.
        d = try AppData.parse(d.serialized())
        let first = try XCTUnwrap(d.txn(firstId))
        let parts = Groups.members(d, first)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.map(\.receiptId), ["foto-1", nil])
        for part in parts {
            XCTAssertEqual(Groups.splitReceipt(in: Groups.members(d, part)), "foto-1")
        }

        // Replacing and removing the photo affect the entire purchase; a prior snapshot stays valid.
        let previous = d
        Groups.saveSplit(&d, replacing: parts, date: first.date, desc: first.desc, acct: first.acct, notes: "",
                         isIncome: false, uncertain: false, lines: lines, receipt: .set("foto-2"))
        let edited = Groups.members(d, try XCTUnwrap(d.txn(firstId)))
        XCTAssertEqual(edited.map(\.receiptId), ["foto-2", nil])
        XCTAssertEqual(previous.txn(firstId)?.receiptId, "foto-1")
        Groups.saveSplit(&d, replacing: edited, date: first.date, desc: first.desc, acct: first.acct, notes: "",
                         isIncome: false, uncertain: false, lines: lines, receipt: .remove)
        XCTAssertNil(Groups.splitReceipt(in: Groups.members(d, try XCTUnwrap(d.txn(firstId)))))
    }

    func testReceiptStaysAttachedWhenSplittingAndCollapsingPurchase() throws {
        var d = base()
        d.update(2) { $0.receiptId = "foto-original" }
        let plain = try XCTUnwrap(d.txn(2))
        Groups.saveSplit(&d, replacing: [plain], date: plain.date, desc: plain.desc, acct: plain.acct, notes: "",
                         isIncome: false, uncertain: false, lines: [.init(cat: "a", amount: 12), .init(cat: "b", amount: 8)])
        let parts = Groups.members(d, try XCTUnwrap(d.txn(2)))
        XCTAssertEqual(parts.map(\.receiptId), ["foto-original", nil])
        Groups.saveSplit(&d, replacing: parts, date: plain.date, desc: plain.desc, acct: plain.acct, notes: "",
                         isIncome: false, uncertain: false, lines: [.init(cat: "a", amount: 20)])
        let collapsed = try XCTUnwrap(d.txn(2))
        XCTAssertFalse(collapsed.isSplit)
        XCTAssertEqual(collapsed.receiptId, "foto-original")
    }

    func testUnknownFieldsSurviveSerialization() throws {
        var d = base()
        Groups.saveTransfer(&d, replacing: [], date: "2026-11-05", from: "Revolut", to: "Swile", amount: 25, desc: "x", notes: "")
        let back = try AppData.parse(d.serialized())
        XCTAssertEqual(back, d)
        XCTAssertTrue(back.txns.last!.isTransfer)
    }
}
