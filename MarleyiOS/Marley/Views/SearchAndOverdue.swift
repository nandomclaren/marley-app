import SwiftUI
import MarleyCore

/// Linha discreta no topo do Fluxo/Contas quando há transações passadas ainda sem Cleared.
struct OverdueBanner: View {
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
                Text("\(count) transaç\(count == 1 ? "ão passada" : "ões passadas") sem Cleared")
                    .font(.subheadline).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Lista das atrasadas: deslizar marca Cleared, tocar edita.
struct OverdueSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var acct: String? = nil
    @State private var editor: EditorTarget?

    var body: some View {
        let today = store.today
        let items = Ledger.overdue(store.data, today: today, acct: acct)
        let days = Dictionary(grouping: items, by: \.date)
        NavigationStack {
            List {
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(dayTitle(day, today: today)) {
                        ForEach(days[day]!) { t in
                            TxnRow(txn: t, isOverdue: true)
                                .contentShape(.rect)
                                .onTapGesture { editor = .edit(t) }
                                .swipeActions(edge: .leading) {
                                    Button { store.toggleCleared(t.id) } label: { Label("Cleared", systemImage: "checkmark.circle") }.tint(.moneyIn)
                                }
                        }
                    }
                }
                if items.isEmpty { ContentUnavailableView("Tudo em dia", systemImage: "checkmark.circle", description: Text("Nenhuma transação passada sem Cleared.")) }
            }
            .navigationTitle("Sem Cleared")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .sheet(item: $editor) { TxnEditor(target: $0) }
        }
    }
}

/// Resultados da busca, do mais recente para o mais antigo, separados por mês.
struct SearchResultsSections<Row: View>: View {
    let results: [Txn]
    @ViewBuilder let row: (Txn) -> Row
    var body: some View {
        let months = Dictionary(grouping: results, by: \.month)
        if results.isEmpty {
            ContentUnavailableView.search
        } else {
            ForEach(months.keys.sorted(by: >), id: \.self) { m in
                Section {
                    ForEach(months[m]!) { t in row(t) }
                } header: {
                    HStack { Text(Day.monthLabel(m, withYear: true)); Spacer(); Text("\(months[m]!.count)") }
                }
            }
        }
    }
}

/// Ao digitar "@" (filtrar) ou "!@" (excluir), as categorias aparecem para tocar.
struct CategorySearchSuggestions: View {
    let query: String
    var body: some View {
        ForEach(TxnSearch.categorySuggestions(query)) { s in
            HStack(spacing: 8) {
                Text(s.cat.isEmpty ? "⚠️" : Categories.emoji(s.cat))
                Text(s.cat.isEmpty ? "Sem categoria" : Categories.name(s.cat))
                if s.exclude { Spacer(); Text("excluir").font(.caption).foregroundStyle(.secondary) }
            }
            .searchCompletion(s.completion)
        }
    }
}
