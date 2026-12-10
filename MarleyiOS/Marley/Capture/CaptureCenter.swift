import SwiftUI
import MarleyCore

/// A caixa "A revisar": compras capturadas fora do app (Carteira/Apple Pay, Siri, Atalhos).
/// Ficam só neste iPhone, num arquivo separado, até você confirmar — nada capturado em segundo plano mexe nas transações.
@MainActor @Observable
final class CaptureCenter {
    static let shared = CaptureCenter()

    private(set) var drafts: [CaptureDraft] = []
    /// Avisado quando a caixa muda (para atualizar o widget).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let inbox = CaptureInbox(directory: LocalStore.appSupport().directory)

    private init() { reload() }

    /// Relê o arquivo (chamado ao voltar para o app).
    func reload() {
        let d = inbox.load().sorted { $0.createdAt > $1.createdAt }
        if d != drafts { drafts = d; onChange?() }
    }
    /// false quando é a mesma compra capturada há instantes (a automação da Carteira às vezes dispara duas vezes).
    @discardableResult
    func add(_ draft: CaptureDraft) -> Bool {
        let added = inbox.add(draft)
        reload()
        return added
    }
    /// Registro das últimas chamadas da Carteira/Siri (para entender quando uma compra não aparece).
    func log(_ e: CaptureLogEntry) { inbox.log(e) }
    var recentLog: [CaptureLogEntry] { inbox.loadLog() }

    func remove(_ id: String) {
        inbox.remove(id)
        reload()
    }
}
