import SwiftUI
import MarleyCore

/// Linha no topo do Fluxo quando há compras capturadas esperando revisão.
struct ReviewBanner: View {
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill").foregroundStyle(Color.marleyAccent)
                Text("\(count) compra\(count == 1 ? "" : "s") a revisar").font(.subheadline).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// "A revisar": tocar abre o editor preenchido; deslizar lança como sugerido ou descarta.
struct ReviewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editor: EditorTarget?
    @State private var discarding: CaptureDraft?

    var body: some View {
        let drafts = CaptureCenter.shared.drafts
        let items = drafts.map { (draft: $0, s: store.suggestion(for: $0)) }
        // prontas = têm categoria e não parecem repetidas
        let ready = items.filter { !$0.s.cat.isEmpty && $0.s.duplicate == nil }.map(\.draft)
        NavigationStack {
            List {
                Section {
                    ForEach(items, id: \.draft.id) { item in
                        ReviewRow(draft: item.draft, s: item.s, today: store.today)
                            .contentShape(.rect)
                            .onTapGesture { editor = .draft(item.draft) }
                            .swipeActions(edge: .leading) {
                                Button { store.confirmDraft(item.draft) } label: { Label("Lançar", systemImage: "checkmark") }.tint(.moneyIn)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { discarding = item.draft } label: { Label("Descartar", systemImage: "trash") }.tint(.red)
                            }
                    }
                } footer: {
                    if !items.isEmpty {
                        Text("Toque para conferir e editar. Deslize → para lançar como está, ← para descartar. Entram sem Cleared, como qualquer lançamento.")
                    }
                }
                if items.isEmpty {
                    ContentUnavailableView("Nada a revisar", systemImage: "tray", description: Text("Compras registradas pela Carteira ou pela Siri aparecem aqui."))
                }
            }
            .navigationTitle("A revisar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("OK") { dismiss() } }
                if !ready.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Lançar \(ready.count)") { store.confirmDrafts(ready) }
                    }
                }
            }
            .sheet(item: $editor) { TxnEditor(target: $0) }
            .confirmationDialog("Descartar esta compra?", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                                titleVisibility: .visible, presenting: discarding) { d in
                Button("Descartar", role: .destructive) { CaptureCenter.shared.remove(d.id); discarding = nil }
            } message: { d in Text("\(Capture.prettyMerchant(d.merchant)) · \(Money.eur(d.amount)). Ela sai de A revisar e não vira transação.") }
        }
    }
}

struct ReviewRow: View {
    let draft: CaptureDraft
    let s: Capture.Suggestion
    let today: String

    var body: some View {
        HStack(spacing: 12) {
            Text(s.cat.isEmpty ? "⚠️" : Categories.emoji(s.cat))
                .font(.title3)
                .frame(width: 38, height: 38)
                .background(.background.secondary, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayDescription(s.desc)).lineLimit(1)
                Text("\(dayTitle(draft.date, today: today)) · \(s.acct) · \(s.cat.isEmpty ? "sem categoria" : Categories.name(s.cat))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if Capture.normalize(draft.merchant) != Capture.normalize(displayDescription(s.desc)) {
                    Text("No cartão: \(draft.merchant)").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
                if let dup = s.duplicate {
                    Label("Parece já lançada: \(displayDescription(dup.desc)), \(dayTitle(dup.date, today: today))", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            AmountText(value: draft.isIncome ? draft.amount : -draft.amount, font: .callout.weight(.semibold))
        }
    }
}
