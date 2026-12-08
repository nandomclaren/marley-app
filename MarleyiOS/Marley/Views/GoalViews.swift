import SwiftUI
import MarleyCore

/// Linha de meta no detalhe da categoria: progresso, quanto falta este mês, editar, atribuir.
struct GoalSection: View {
    @Environment(AppStore.self) private var store
    let cat: String
    @State private var editing = false

    var body: some View {
        let m = store.selectedMonth
        Section {
            if let s = store.goalStatus(cat, m) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(s.goal.isMonthly ? "\(Money.eur(s.goal.target)) por mês" : "\(Money.eur(s.goal.target)) até \(Day.short(s.goal.targetDate))")
                            .font(.headline)
                        Spacer()
                        Text(s.goal.isMonthly ? "Mensal" : "Objetivo").font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.marleyAccent.opacity(0.15), in: .capsule)
                            .foregroundStyle(Color.marleyAccent)
                    }
                    ProgressView(value: s.progress).tint(s.funded ? Color.moneyIn : Color.orange)
                    Text(detail(s)).font(.caption).foregroundStyle(.secondary)
                }
                if !s.funded {
                    let can = min(s.needed, max(0, store.aAlocarToday))
                    Button {
                        store.assign(cat: cat, amount: can)
                    } label: {
                        Label(can + 0.005 < s.needed ? "Atribuir \(Money.eur(can)) (o que há em A Alocar)" : "Atribuir \(Money.eur(s.needed))", systemImage: "arrow.down.to.line")
                    }
                    .disabled(can < 0.005)
                }
                Button("Editar meta") { editing = true }
            } else {
                Button { editing = true } label: { Label("Definir meta", systemImage: "target") }
            }
        } header: { Text("Meta") }
        .sheet(isPresented: $editing) { GoalEditor(cat: cat) }
    }

    func detail(_ s: Goals.Status) -> String {
        if s.goal.isMonthly {
            return s.funded ? "✓ Meta do mês atingida (\(Money.eur(s.have)) disponível)" : "Faltam \(Money.eur(s.needed)) este mês · \(Money.eur(s.have)) de \(Money.eur(s.goal.target))"
        }
        let pct = Int((s.progress * 100).rounded())
        let pace = "\(Money.eur(s.monthlyAmount))/mês por \(s.monthsLeft) \(s.monthsLeft == 1 ? "mês" : "meses")"
        return s.funded ? "✓ Este mês em dia · \(pct)% guardado · \(pace)" : "Faltam \(Money.eur(s.needed)) este mês · \(pct)% guardado · \(pace)"
    }
}

struct GoalEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let cat: String
    @State private var monthly = true
    @State private var targetText = ""
    @State private var date = Date()
    @State private var contribText = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tipo", selection: $monthly) { Text("Todo mês").tag(true); Text("Até uma data").tag(false) }.pickerStyle(.segmented)
                    HStack { Text("Meta"); Spacer(); AmountField(placeholder: "0,00", text: $targetText, alignment: .trailing).frame(maxWidth: 160) }
                    if !monthly {
                        DatePicker("Até", selection: $date, displayedComponents: .date)
                        HStack { Text("Por mês (opcional)"); Spacer(); AmountField(placeholder: "automático", text: $contribText, alignment: .trailing).frame(maxWidth: 160) }
                    }
                } footer: {
                    Text(monthly ? "Ter esse valor disponível na categoria todo mês, contando o que sobrou do mês anterior."
                                 : "Juntar o valor até a data. Sem valor por mês, o Marley divide o que falta pelos meses restantes.")
                }
                if store.data.goal(cat) != nil {
                    Section { Button("Remover meta", role: .destructive) { store.setGoal(cat, nil); dismiss() } }
                }
            }
            .keypadHost()
            .navigationTitle(Categories.name(cat))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salvar") { save() }.disabled((parseAmount(targetText) ?? 0) <= 0) }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let g = store.data.goal(cat) {
                    monthly = g.isMonthly; targetText = Calc.format(g.target)
                    date = Day.date(g.targetDate) ?? Date()
                    contribText = g.monthlyContrib > 0 ? Calc.format(g.monthlyContrib) : ""
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    func save() {
        guard let t = parseAmount(targetText), t > 0 else { return }
        store.setGoal(cat, Goal(type: monthly ? "monthly" : "target_date", target: t,
                                targetDate: monthly ? "" : Day.string(date), monthlyContrib: monthly ? 0 : (parseAmount(contribText) ?? 0)))
        dismiss()
    }
}
