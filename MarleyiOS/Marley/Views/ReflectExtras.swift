import SwiftUI
import MarleyCore

/// Rota para o detalhe de uma tag no Reflect.
struct TagRoute: Hashable { let tag: String }

/// Assinaturas e contas fixas: quanto custam por mês e o que ficou mais caro.
struct SubscriptionsCard: View {
    @Environment(AppStore.self) private var store
    @State private var showAll = false

    var body: some View {
        let items = store.subscriptions
        let monthly = items.reduce(0) { $0 + $1.amount }
        ReflectCard(title: "Assinaturas e contas fixas", systemImage: "repeat.circle.fill") {
            if items.isEmpty {
                Text("Nenhuma recorrente ativa.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(Money.eur(monthly)).font(.title2.weight(.bold).monospacedDigit())
                    Text("por mês").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Money.eur(monthly * 12))/ano").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                let up = items.filter(\.increased)
                if !up.isEmpty {
                    Label("\(up.count) ficou mais cara\(up.count == 1 ? "" : "s")", systemImage: "arrow.up.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                ForEach(showAll ? items : Array((up + items.filter { !$0.increased }).prefix(6))) { s in
                    HStack(spacing: 8) {
                        Text(s.cat.isEmpty ? "🔁" : Categories.emoji(s.cat))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(displayDescription(s.desc)).font(.subheadline).lineLimit(1)
                            if s.increased, let p = s.previous {
                                Text("era \(Money.eur(p)) · +\(Int(((s.amount - p) / p * 100).rounded()))%").font(.caption2).foregroundStyle(.orange)
                            } else {
                                Text(s.acct).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(Money.eur(s.amount)).font(.subheadline.monospacedDigit()).foregroundStyle(s.increased ? Color.orange : .primary)
                    }
                }
                if items.count > 6 {
                    Button(showAll ? "Mostrar menos" : "Ver todas (\(items.count))") { withAnimation { showAll.toggle() } }.font(.subheadline)
                }
            }
        }
    }
}

/// Tags escritas nas notas (#viagem): total gasto por tag.
struct TagsCard: View {
    @Environment(AppStore.self) private var store
    let open: (String) -> Void

    var body: some View {
        let tags = store.tagSummaries
        ReflectCard(title: "Tags", systemImage: "number") {
            if tags.isEmpty {
                Text("Escreva #algo nas notas de uma transação (ex.: #lisboa2027) para somar viagens, eventos ou projetos, em qualquer categoria.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(tags.prefix(8)) { t in
                    Button { open(t.tag) } label: {
                        HStack {
                            Text("#\(t.tag)").font(.subheadline.weight(.semibold))
                            Text("\(t.count)×").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(Money.eur(-t.spent + t.received)).font(.subheadline.monospacedDigit())
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct TagDetailView: View {
    @Environment(AppStore.self) private var store
    let tag: String
    @State private var editor: EditorTarget?

    var body: some View {
        let txns = Tags.transactions(store.data, tag: tag)
        let cats = Tags.byCategory(store.data, tag: tag)
        let s = store.tagSummaries.first { $0.tag == tag }
        List {
            if let s {
                Section {
                    LabeledContent("Gasto", value: Money.eur(s.spent))
                    if s.received > 0.004 { LabeledContent("Entradas", value: Money.eur(s.received)) }
                    LabeledContent("Período", value: s.first == s.last ? Day.short(s.first) : "\(Day.short(s.first)) – \(Day.short(s.last))")
                }
            }
            if cats.count > 1 {
                Section("Por categoria") {
                    ForEach(cats, id: \.cat) { c in
                        HStack { Text(c.cat.isEmpty ? "Sem categoria" : c.cat).lineLimit(1); Spacer(); Text(Money.eur(c.total)).monospacedDigit() }
                    }
                }
            }
            Section("Transações") {
                ForEach(txns) { t in TxnRow(txn: t, showDate: true).contentShape(.rect).onTapGesture { editor = .edit(t) } }
            }
        }
        .navigationTitle("#\(tag)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { TxnEditor(target: $0) }
    }
}

/// Configurações → Organizar descrições: junta grafias diferentes do mesmo lugar.
struct PayeesView: View {
    @Environment(AppStore.self) private var store
    @State private var keep: [String: String] = [:]
    @State private var merging: Payees.Group?

    var body: some View {
        let groups = store.payeeDuplicates
        List {
            Section {
                Text("Descrições que são o mesmo lugar escrito de jeitos diferentes. Juntar deixa sugestões, categorias automáticas, buscas e relatórios certinhos. Só a descrição muda (valores, datas e reconciliação ficam como estão).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(groups) { g in
                Section {
                    Picker("Manter", selection: Binding(get: { keep[g.key] ?? g.variants[0].desc }, set: { keep[g.key] = $0 })) {
                        ForEach(g.variants, id: \.desc) { v in Text("\(v.desc)  (\(v.count)×)").tag(v.desc) }
                    }
                    Button("Juntar \(g.total) transações") { merging = g }
                }
            }
            if groups.isEmpty { ContentUnavailableView("Tudo organizado", systemImage: "checkmark.circle", description: Text("Nenhuma descrição duplicada.")) }
        }
        .navigationTitle("Organizar descrições")
        .confirmationDialog("Juntar descrições?", isPresented: Binding(get: { merging != nil }, set: { if !$0 { merging = nil } }), titleVisibility: .visible, presenting: merging) { g in
            let target = keep[g.key] ?? g.variants[0].desc
            Button("Renomear para \"\(target)\"") { store.mergePayees(Set(g.variants.map(\.desc)), into: target); merging = nil }
        } message: { g in
            Text(g.variants.map { "\($0.desc): \($0.count)×" }.joined(separator: "\n"))
        }
    }
}
