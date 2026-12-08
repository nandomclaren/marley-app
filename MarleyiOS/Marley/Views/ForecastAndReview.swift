import SwiftUI
import Charts
import MarleyCore

/// Mesmo visual dos cards do Reflect.
struct ReflectCard<C: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage).font(.subheadline.weight(.semibold)).foregroundStyle(Color.marleyAccent)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.background, in: .rect(cornerRadius: 20))
    }
}

/// Saldo projetado dia a dia com o que já está agendado, destacando o ponto mais baixo.
struct ForecastCard: View {
    @Environment(AppStore.self) private var store
    @State private var days = 30
    @State private var acct = "Total"

    var body: some View {
        let r = store.forecast(days: days)
        let account: String? = acct == "Total" ? nil : acct
        ReflectCard(title: "Previsão de saldo", systemImage: "chart.line.downtrend.xyaxis") {
            HStack {
                Picker("Período", selection: $days) { Text("30 dias").tag(30); Text("60 dias").tag(60) }.pickerStyle(.segmented).frame(maxWidth: 170)
                Spacer()
                Picker("Conta", selection: $acct) { ForEach(["Total"] + Accounts.all, id: \.self) { Text($0).tag($0) } }.pickerStyle(.menu)
            }
            if r.points.count > 1, let low = r.low(account), let end = r.end {
                let lowValue = low.value(account)
                let danger = lowValue < 0 || (account == nil && lowValue < Ledger.MonthOverview.lowThreshold)
                Chart {
                    ForEach(r.points) { p in
                        if let x = Day.date(p.day) {
                            AreaMark(x: .value("Dia", x), y: .value("€", p.value(account)))
                                .foregroundStyle(LinearGradient(colors: [Color.marleyAccent.opacity(0.25), Color.marleyAccent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                            LineMark(x: .value("Dia", x), y: .value("€", p.value(account)))
                                .foregroundStyle(Color.marleyAccent).interpolationMethod(.stepEnd)
                        }
                    }
                    if let x = Day.date(low.day) {
                        PointMark(x: .value("Dia", x), y: .value("€", lowValue))
                            .foregroundStyle(danger ? Color.moneyOut : Color.orange)
                            .annotation(position: .bottom, alignment: .center) {
                                Text(Money.eur(lowValue)).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(danger ? Color.moneyOut : .secondary)
                            }
                    }
                    if r.points.contains(where: { $0.value(account) < 0 }) {
                        RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.moneyOut.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: days > 30 ? 14 : 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 170)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mais baixo").font(.caption).foregroundStyle(.secondary)
                        Text(Money.eur(lowValue)).font(.headline.monospacedDigit()).foregroundStyle(danger ? Color.moneyOut : .primary)
                        Text(low.day == store.today ? "hoje" : "em \(Day.short(low.day))").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Em \(Day.short(end.day))").font(.caption).foregroundStyle(.secondary)
                        Text(Money.eur(end.value(account))).font(.headline.monospacedDigit())
                        let delta = end.value(account) - (r.points.first?.value(account) ?? 0)
                        Text((delta >= 0 ? "+" : "") + Money.eur(delta)).font(.caption2.monospacedDigit()).foregroundStyle(delta < 0 ? Color.moneyOut : Color.moneyIn)
                    }
                }
                if !r.bigOutflows.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Maiores saídas agendadas").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(r.bigOutflows.prefix(3)) { t in
                            HStack {
                                Text(Day.short(t.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(displayDescription(t.desc)).font(.caption).lineLimit(1)
                                Spacer()
                                Text(Money.eur(-t.out)).font(.caption.monospacedDigit()).foregroundStyle(Color.moneyOut)
                            }
                        }
                    }
                }
                if end.day < Day.addDays(store.today, days) {
                    Text("Os dados vão até \(Day.short(end.day)) (os meses à frente são criados automaticamente).").font(.caption2).foregroundStyle(.tertiary)
                }
            } else {
                Text("Nada agendado à frente ainda.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// "Revisão do mês": entradas, saídas, o que sobrou, categorias estouradas e comparação com os meses anteriores.
struct MonthReviewCard: View {
    @Environment(AppStore.self) private var store
    @State private var month: String?

    var body: some View {
        let months = store.data.months.filter { $0 != Ledger.startMonth && $0 <= String(store.today.prefix(7)) }
        let m = month ?? MonthReview.defaultMonth(today: store.today)
        let r = store.monthReview(m)
        ReflectCard(title: "Revisão do mês", systemImage: "list.clipboard.fill") {
            HStack {
                Menu {
                    ForEach(months.reversed(), id: \.self) { mo in Button(Day.monthLabel(mo, withYear: true)) { month = mo } }
                } label: {
                    HStack(spacing: 4) { Text(Day.monthLabel(m, withYear: true)).font(.headline); Image(systemName: "chevron.down").font(.caption) }
                }
                if r.isPartial { Text("até hoje").font(.caption).foregroundStyle(.secondary) }
                Spacer()
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    stat("Entradas", r.income, tint: .moneyIn)
                    stat("Saídas", -r.spending, tint: .moneyOut)
                    stat("Sobrou", r.net, tint: r.net < 0 ? .moneyOut : .primary)
                }
            }
            if let rate = r.savingsRate {
                Text(LocalizedStringKey(rate >= 0 ? "Você guardou **\(Int((rate * 100).rounded()))%** do que entrou." : "Saiu **\(Int((-rate * 100).rounded()))%** a mais do que entrou.")).font(.subheadline)
            }
            if let avg = r.averageSpending, avg > 0 {
                let diff = (r.spending - avg) / avg
                let pct = Int((abs(diff) * 100).rounded())
                Text(LocalizedStringKey("Gastou **\(pct)% \(diff >= 0 ? "a mais" : "a menos")** que a média dos meses anteriores (\(Money.eur(avg)))."))
                    .font(.subheadline)
            }
            Text("Patrimônio: \(Money.eur(r.startBalance)) → \(Money.eur(r.endBalance))").font(.subheadline).foregroundStyle(.secondary)
            if !r.topCategories.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Onde mais gastou").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(r.topCategories.prefix(3), id: \.cat) { c in
                        HStack {
                            Text(c.cat).font(.caption).lineLimit(1)
                            Spacer()
                            Text(Money.eur(c.spent)).font(.caption.monospacedDigit())
                        }
                    }
                }
            }
            if !r.overspent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Estouradas").font(.caption.weight(.semibold)).foregroundStyle(Color.moneyOut)
                    ForEach(r.overspent.prefix(4), id: \.cat) { c in
                        HStack {
                            Text(c.cat).font(.caption).lineLimit(1)
                            Spacer()
                            Text(Money.eur(c.available)).font(.caption.monospacedDigit()).foregroundStyle(Color.moneyOut)
                        }
                    }
                }
            }
            Button {
                store.askAI(r.aiPrompt)
            } label: {
                Label("Pedir análise à IA", systemImage: "sparkles")
            }
            .buttonStyle(.glass)
            .disabled(!store.hasAIKey)
        }
    }

    func stat(_ title: String, _ v: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(Money.eur(v)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
