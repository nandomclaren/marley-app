import SwiftUI
import MarleyCore

struct BudgetView: View {
    @Environment(AppStore.self) private var store
    @State private var moving = false
    @State private var confirmAssign = false

    var body: some View {
        let m = store.selectedMonth
        let lines = store.categoryLines(m)
        let byCat = Dictionary(uniqueKeysWithValues: lines.map { ($0.cat, $0) })
        let attention = lines.filter { $0.available < -0.005 }
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        StatCard(title: "A Alocar", value: store.aAlocarToday, tint: .marleyAccent)
                        HStack(spacing: 10) {
                            StatCard(title: "Orçado", value: lines.reduce(0) { $0 + $1.budgeted })
                            StatCard(title: "Gasto", value: lines.reduce(0) { $0 + $1.spent })
                            StatCard(title: "Disponível", value: lines.reduce(0) { $0 + $1.available })
                        }
                    }
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                let plan = store.goalPlan(m)
                if !plan.isEmpty {
                    Section {
                        Button { confirmAssign = true } label: {
                            HStack {
                                Label("Atribuir o que falta para as metas", systemImage: "target")
                                Spacer()
                                Text(Money.eur(plan.reduce(0) { $0 + $1.amount })).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                    .confirmationDialog("Atribuir o que falta?", isPresented: $confirmAssign, titleVisibility: .visible) {
                        Button("Atribuir \(Money.eur(plan.reduce(0) { $0 + $1.amount }))") { store.assignUnderfunded(m) }
                        Button("Cancelar", role: .cancel) {}
                    } message: {
                        Text(plan.prefix(6).map { "\(Categories.name($0.cat)): \(Money.eur($0.amount))" }.joined(separator: "\n")
                             + (plan.count > 6 ? "\n… e mais \(plan.count - 6)" : "")
                             + "\n\nSai de A Alocar, primeiro as metas mensais e depois as com data. Nunca passa do que há em A Alocar.")
                    }
                }
                if !attention.isEmpty {
                    Section("Precisa de atenção") { ForEach(attention) { line($0) } }
                }
                ForEach(Categories.groups, id: \.group) { g in
                    let gl = g.cats.compactMap { byCat[$0] }
                    Section {
                        ForEach(gl) { line($0) }
                    } header: {
                        HStack {
                            Text(g.group)
                            Spacer()
                            Text(Money.eur(gl.reduce(0) { $0 + $1.available })).monospacedDigit()
                        }
                    }
                }
            }
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { CategoryDetailView(cat: $0) }
            .toolbar {
                ToolbarItem(placement: .principal) { MonthMenu() }
                ToolbarItem(placement: .topBarLeading) { SyncButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { moving = true } label: { Image(systemName: "arrow.left.arrow.right") }.accessibilityLabel("Mover dinheiro")
                }
            }
            .refreshable { await store.syncNow() }
            .sheet(isPresented: $moving) { MoveMoneySheet() }
        }
    }

    func line(_ l: Ledger.CategoryLine) -> some View {
        NavigationLink(value: l.cat) {
            HStack(spacing: 12) {
                Text(Categories.emoji(l.cat)).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Categories.name(l.cat)).lineLimit(1)
                    Text("Orçado \(Money.eur(l.budgeted)) · Gasto \(Money.eur(l.spent))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let g = store.goalStatus(l.cat, store.selectedMonth) {
                        HStack(spacing: 6) {
                            ProgressView(value: g.progress).tint(g.funded ? Color.moneyIn : Color.orange).frame(width: 60)
                            Text(g.funded ? "meta ✓" : "faltam \(Money.eur(g.needed))").font(.caption2).foregroundStyle(g.funded ? Color.moneyIn : Color.orange)
                        }
                    }
                }
                Spacer()
                AvailablePill(value: l.available, funded: l.carry + l.budgeted)
            }
        }
    }
}

/// Same color rules as availClass() in the web app.
struct AvailablePill: View {
    let value: Double
    let funded: Double
    var body: some View {
        let color = availableColor(value, funded: funded)
        Text(Money.eur(value))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(abs(value) < 0.005 ? Color.secondary : color)
            .background(color.opacity(0.15), in: .capsule)
    }
}

struct CategoryDetailView: View {
    @Environment(AppStore.self) private var store
    let cat: String
    @State private var budgetText = ""
    @State private var editor: EditorTarget?

    var body: some View {
        let m = store.selectedMonth
        let line = store.categoryLines(m).first { $0.cat == cat }!
        let txns = Ledger.sorted(store.data.txns.filter { $0.cat == cat && $0.month == m }).reversed()
        let byDesc = Dictionary(grouping: txns, by: { displayDescription($0.desc) })
            .map { DescSum(desc: $0.key, total: $0.value.reduce(0) { acc, t in acc + t.net }, count: $0.value.count) }
            .sorted { $0.total < $1.total }
        List {
            Section {
                VStack(spacing: 6) {
                    Text("Disponível").font(.caption).foregroundStyle(.secondary)
                    Text(Money.eur(line.available)).font(.system(size: 36, weight: .bold).monospacedDigit())
                        .foregroundStyle(line.available < -0.005 ? Color.moneyOut : .primary)
                }
                .frame(maxWidth: .infinity)
                LabeledContent("Carregado dos meses anteriores", value: Money.eur(line.carry))
                HStack {
                    Text("Orçado em \(Day.monthLabel(m))")
                    Spacer()
                    AmountField(placeholder: "0,00", text: $budgetText, allowNegative: true, alignment: .trailing, onCommit: saveBudget)
                        .frame(maxWidth: 160)
                }
                LabeledContent("Gasto", value: Money.eur(line.spent))
            }
            GoalSection(cat: cat)
            if byDesc.count > 1 {
                Section("Por descrição") {
                    ForEach(byDesc) { d in
                        HStack { Text(d.desc).lineLimit(1); if d.count > 1 { Text("×\(d.count)").font(.caption).foregroundStyle(.secondary) }; Spacer(); AmountText(value: d.total, font: .callout) }
                    }
                }
            }
            Section("Transações") {
                ForEach(Array(txns)) { t in TxnRow(txn: t).contentShape(.rect).onTapGesture { editor = .edit(t) } }
                if txns.isEmpty { Text("Nenhuma neste mês.").foregroundStyle(.secondary) }
            }
        }
        .keypadHost()
        .keyboardDismissable()
        .navigationTitle(cat)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { budgetText = fmt(line.budgeted) }
        .onChange(of: store.selectedMonth) { _, _ in budgetText = fmt(store.data.budget(store.selectedMonth, cat)) }
        .sheet(item: $editor) { TxnEditor(target: $0) }
    }
    /// Zero fica vazio (o placeholder "0,00" aparece em cinza), para digitar direto sem apagar antes.
    func fmt(_ v: Double) -> String { abs(v) < 0.005 ? "" : String(format: "%.2f", v).replacingOccurrences(of: ".", with: ",") }
    func saveBudget() {
        let trimmed = budgetText.trimmingCharacters(in: .whitespaces)
        guard let v = trimmed.isEmpty ? 0 : parseAmount(trimmed) else { budgetText = fmt(store.data.budget(store.selectedMonth, cat)); return }
        store.setBudget(store.selectedMonth, cat, v)
        budgetText = fmt(v)
    }
}

struct DescSum: Identifiable { let desc: String; let total: Double; let count: Int; var id: String { desc } }

struct MoveMoneySheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var from = Categories.all[0]
    @State private var to = Categories.all[1]
    @State private var amountText = ""
    @State private var loaded = false

    var body: some View {
        let amount = parseAmount(amountText) ?? 0
        let avail = Dictionary(uniqueKeysWithValues: store.categoryLines(store.selectedMonth).map { ($0.cat, $0.available) })
        let fromNow = avail[from] ?? 0, toNow = avail[to] ?? 0
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Spacer(minLength: 0)
                        Text("€").font(.title2).foregroundStyle(.secondary)
                        AmountField(placeholder: "0,00", text: $amountText, font: .system(size: 40, weight: .bold), alignment: .center, autoActivate: true)
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                Section {
                    categoryRow("De", selection: $from, avail: avail, now: fromNow, after: fromNow - amount)
                    HStack {
                        Spacer()
                        Button { (from, to) = (to, from) } label: { Image(systemName: "arrow.up.arrow.down.circle.fill").font(.title2) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Inverter De e Para")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    categoryRow("Para", selection: $to, avail: avail, now: toNow, after: toNow + amount)
                } footer: {
                    Text(from == to ? "Escolha categorias diferentes." : "Move o orçado de \(Day.monthLabel(store.selectedMonth)) de uma categoria para a outra.")
                }

                if toNow < -0.004 && from != to {
                    Section {
                        Button { amountText = Calc.format(-toNow) } label: {
                            Label("Cobrir o estouro de \(Categories.name(to)) (\(Money.eur(-toNow)))", systemImage: "bandage")
                        }
                    }
                }
            }
            .keypadHost()
            .keyboardDismissable()
            .navigationTitle("Mover dinheiro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Mover") { store.moveMoney(from: from, to: to, amount: amount); dismiss() }.disabled(from == to || amount <= 0)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                // sugere: para a categoria mais estourada, da que tem mais disponível
                let lines = store.categoryLines(store.selectedMonth)
                if let worst = lines.filter({ $0.available < -0.004 }).min(by: { $0.available < $1.available }) { to = worst.cat }
                if let best = lines.filter({ $0.cat != to }).max(by: { $0.available < $1.available }) { from = best.cat }
            }
        }
        .presentationDetents([.large])
    }

    func categoryRow(_ title: String, selection: Binding<String>, avail: [String: Double], now: Double, after: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(title, selection: selection) {
                ForEach(Categories.all, id: \.self) { c in Text("\(c)  ·  \(Money.eur(avail[c] ?? 0))").tag(c) }
            }
            .pickerStyle(.navigationLink)
            HStack(spacing: 6) {
                Text("Disponível").font(.caption).foregroundStyle(.secondary)
                Text(Money.eur(now)).font(.caption.monospacedDigit()).foregroundStyle(now < -0.004 ? Color.moneyOut : .secondary)
                if abs(after - now) > 0.004 {
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                    Text(Money.eur(after)).font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(after < -0.004 ? Color.moneyOut : Color.moneyIn)
                }
            }
        }
    }
}
