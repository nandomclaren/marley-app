import AppIntents
import MarleyCore

/// "Registrar compra": guarda uma compra em "A revisar". Feito para a automação "Transação" da Carteira no app Atalhos
/// (Valor, Comerciante e Cartão vêm da Entrada do Atalho), e também funciona pela Siri e pelo botão de Ação.
struct LogPurchaseIntent: AppIntent {
    static let title: LocalizedStringResource = "Registrar compra"
    static let description = IntentDescription("Guarda uma compra na caixa \"A revisar\" do Marley. Nada entra nas transações até você confirmar no app.")
    static let openAppWhenRun = false

    @Parameter(title: "Valor", requestValueDialog: "Quanto foi?")
    var amount: String

    @Parameter(title: "Comerciante", requestValueDialog: "Onde foi?")
    var merchant: String

    @Parameter(title: "Cartão")
    var card: String?

    @Parameter(title: "Data")
    var date: Date?

    @Parameter(title: "É uma entrada (reembolso, pagamento recebido)", default: false)
    var isIncome: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Registrar \(\.$amount) em \(\.$merchant)") {
            \.$card
            \.$date
            \.$isIncome
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let parsed = Capture.parseAmount(amount), parsed.value > 0 else {
            CaptureCenter.shared.log(CaptureLogEntry(amountText: amount, merchant: merchant, card: card ?? "", outcome: .badAmount))
            throw CaptureIntentError(message: "Não entendi o valor \"\(amount)\".")
        }
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = CaptureDraft(date: Day.string(date ?? Date()), merchant: name.isEmpty ? "Compra" : name, amount: parsed.value,
                                 isIncome: isIncome || parsed.negative, card: card ?? "", source: card == nil ? "siri" : "carteira")
        let added = CaptureCenter.shared.add(draft)
        CaptureCenter.shared.log(CaptureLogEntry(amountText: amount, merchant: draft.merchant, card: draft.card, outcome: added ? .saved : .repeated))
        let label = "\(Money.eur(parsed.value)) · \(Capture.prettyMerchant(draft.merchant))"
        return .result(dialog: IntentDialog(stringLiteral: added ? "Guardado em A revisar: \(label)" : "Já estava em A revisar: \(label)"))
    }
}

struct CaptureIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

/// Frases da Siri e o atalho que aparece pronto no app Atalhos e na Spotlight.
struct MarleyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogPurchaseIntent(), phrases: [
            "Registrar compra no \(.applicationName)",
            "Anotar gasto no \(.applicationName)",
            "Lançar despesa no \(.applicationName)",
        ], shortTitle: "Registrar compra", systemImageName: "creditcard")
    }
}
