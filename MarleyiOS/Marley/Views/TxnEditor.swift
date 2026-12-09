import SwiftUI
import PhotosUI
import MarleyCore

struct TxnEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: EditorTarget

    @State private var kind: Kind = .out
    @State private var toAcct = "Wise"
    @State private var splitting = false
    @State private var lines: [SplitLineState] = []
    // recibo
    @State private var receiptImage: UIImage?
    @State private var receiptChanged = false
    @State private var receiptNote: String?
    @State private var scanning = false
    @State private var photoItem: PhotosPickerItem?
    @State private var viewingReceipt = false
    @State private var amountText = ""
    @State private var desc = ""
    @State private var date = Date()
    @State private var acct = "Revolut"
    @State private var installments = 1
    @State private var recurring = false
    @State private var uncertain = false
    @State private var cat = ""
    @State private var notes = ""
    @State private var deleting: Txn?
    @State private var catTouched = false
    @State private var askScope = false
    @State private var confirmDiscard = false
    @State private var initial: Snapshot?

    /// O que está no formulário, para saber se algo mudou desde que ele abriu.
    enum Kind: Hashable { case out, income, transfer }
    /// Uma linha da divisão em categorias (o valor vazio recebe o restante).
    struct SplitLineState: Identifiable, Equatable {
        let id = UUID()
        var cat: String
        var amountText: String
    }
    var isIncome: Bool { kind == .income }

    struct Snapshot: Equatable {
        var kind: Kind, amountText: String, desc: String, date: Date, acct: String, toAcct: String, installments: Int
        var recurring: Bool, uncertain: Bool, cat: String, notes: String, splitting: Bool, lines: [SplitLineState]
    }
    var snapshot: Snapshot {
        Snapshot(kind: kind, amountText: amountText, desc: desc, date: date, acct: acct, toAcct: toAcct, installments: installments,
                 recurring: recurring, uncertain: uncertain, cat: cat, notes: notes, splitting: splitting, lines: lines)
    }
    var dirty: Bool { initial != nil && (snapshot != initial || receiptChanged) }
    @FocusState private var focus: Field?
    enum Field { case amount, desc, notes }

    var editing: Txn? { if case .edit(let t) = target { return t }; return nil }
    var draft: CaptureDraft? { if case .draft(let d) = target { return d }; return nil }
    var amount: Double? { parseAmount(amountText).flatMap { $0 > 0 ? $0 : nil } }
    var valid: Bool {
        guard amount != nil, !desc.trimmingCharacters(in: .whitespaces).isEmpty, !groupLocked else { return false }
        if kind == .transfer { return toAcct != acct }
        if splitting { return resolvedLines != nil }
        return installments <= 1 || Int(((amount ?? 0) * 100).rounded()) >= installments
    }
    /// As partes da transferência/compra dividida sendo editada (ou a transação sozinha).
    var members: [Txn] { current.map { Groups.members(store.data, $0) } ?? [] }
    var isGroupEdit: Bool { members.count > 1 }
    /// Parte reconciliada: valores, contas e datas de um grupo não podem mudar.
    var groupLocked: Bool { (kind == .transfer || splitting || isGroupEdit) && members.contains(where: \.locked) }

    /// Linhas finais da divisão: a linha sem valor recebe o restante. nil enquanto não fecha o total.
    var resolvedLines: [Groups.SplitLine]? {
        guard let total = amount, lines.count >= 2 else { return nil }
        var out: [Groups.SplitLine] = []
        var emptyIndex: Int?
        for (i, l) in lines.enumerated() {
            guard !l.cat.isEmpty else { return nil }
            if l.amountText.trimmingCharacters(in: .whitespaces).isEmpty {
                guard emptyIndex == nil else { return nil }
                emptyIndex = i; out.append(.init(cat: l.cat, amount: 0))
            } else {
                guard let v = parseAmount(l.amountText), v > 0 else { return nil }
                out.append(.init(cat: l.cat, amount: v))
            }
        }
        let rest = Groups.remaining(total: total, lines: out)
        if let i = emptyIndex { guard rest > 0.004 else { return nil }; out[i].amount = rest }
        else if abs(rest) > 0.004 { return nil }
        return out
    }
    var splitStatus: (text: String, ok: Bool) {
        guard let total = amount else { return ("preencha o valor total", false) }
        let filled = lines.compactMap { parseAmount($0.amountText) }.reduce(0, +)
        let empties = lines.filter { $0.amountText.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let rest = ((total - filled) * 100).rounded() / 100
        if lines.contains(where: { $0.cat.isEmpty }) { return ("escolha a categoria de cada linha", false) }
        if empties == 1 && rest > 0 { return ("restante \(Money.eur(rest))", true) }
        if empties == 0 && abs(rest) < 0.005 { return ("✓ fecha o total", true) }
        if empties > 1 { return ("deixe só uma linha sem valor", false) }
        return (rest > 0 ? "faltam \(Money.eur(rest))" : "passou \(Money.eur(-rest))", false)
    }

    var body: some View {
        NavigationStack {
          ScrollViewReader { proxy in
            Form {
                Section {
                    Picker("Tipo", selection: $kind) {
                        Text("Saída").tag(Kind.out)
                        Text("Entrada").tag(Kind.income)
                        Text("Transferência").tag(Kind.transfer)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                receiptSection
                Section {
                    TextField("Descrição", text: $desc).focused($focus, equals: .desc)
                        .submitLabel(.done).onSubmit { focus = nil }
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(suggestions, id: \.self) { s in
                                    Button { pick(s) } label: {
                                        Text(displayDescription(s)).font(.subheadline).foregroundStyle(.primary)
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .background(Color(.tertiarySystemFill), in: .capsule)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    HStack {
                        Text("€").foregroundStyle(.secondary)
                        AmountField(placeholder: installments > 1 ? "Valor total" : "Valor", text: $amountText,
                                    font: .title2.weight(.semibold))
                    }
                    DatePicker("Data", selection: $date, displayedComponents: .date)
                    // atalhos de um toque para os dias mais comuns; o calendário acima fica para o resto
                    HStack(spacing: 8) {
                        ForEach(quickDays, id: \.label) { q in
                            let selected = Day.string(date) == Day.string(q.date)
                            Button { date = q.date } label: {
                                Text(q.label).font(.subheadline.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(selected ? Color.marleyAccent : Color(.tertiarySystemFill), in: .capsule)
                            }
                            .buttonStyle(.borderless)
                        }
                        Spacer(minLength: 0)
                    }
                    if kind == .transfer {
                        LabeledContent("De") {
                            Picker("De", selection: $acct) { ForEach(Accounts.all, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                        }
                        LabeledContent("Para") {
                            Picker("Para", selection: $toAcct) { ForEach(Accounts.all, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                        }
                    } else {
                        Picker("Conta", selection: $acct) { ForEach(Accounts.all, id: \.self) { Text($0).tag($0) } }
                            .pickerStyle(.segmented)
                    }
                } footer: {
                    if kind == .transfer {
                        Text(toAcct == acct ? "Escolha contas diferentes em De e Para." : "Sai de \(acct) e entra em \(toAcct). Não é gasto nem receita: não mexe no A Alocar nem nas categorias.")
                    }
                }
                if kind == .transfer {
                    EmptyView()
                } else if splitting {
                    Section {
                        ForEach($lines) { $line in
                            VStack(alignment: .leading, spacing: 6) {
                                CategoryPicker(selection: $line.cat)
                                HStack {
                                    Text("€").foregroundStyle(.secondary)
                                    AmountField(placeholder: "restante", text: $line.amountText)
                                    if lines.count > 2 {
                                        Button { lines.removeAll { $0.id == line.id } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                                            .buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                        Button { lines.append(SplitLineState(cat: "", amountText: "")) } label: { Label("Categoria", systemImage: "plus") }
                        Toggle("A confirmar", isOn: $uncertain)
                    } header: {
                        HStack { Text("Divisão por categoria"); Spacer(); Button("Desfazer") { undoSplit() }.font(.caption) }
                    } footer: {
                        Text(splitStatus.text).foregroundStyle(splitStatus.ok ? Color.secondary : Color.moneyOut)
                    }
                } else {
                    Section {
                        CategoryPicker(selection: Binding(get: { cat }, set: { cat = $0; catTouched = true }))
                        if installments <= 1 && !(current?.isRecurringKind ?? false) {
                            Button { startSplit() } label: { Label("Dividir em categorias", systemImage: "square.split.2x1") }
                        }
                        Toggle("A confirmar", isOn: $uncertain)
                        if editing == nil {
                            Stepper(value: $installments, in: 1...Installments.max) {
                                HStack { Text("Parcelas"); Spacer(); Text(installments == 1 ? "à vista" : "\(installments)×").foregroundStyle(.secondary) }
                            }
                        }
                        Toggle("Recorrente (todo mês)", isOn: $recurring).disabled(installments > 1)
                    } footer: { if let hint = installmentHint { Text(hint) } }
                }
                if groupLocked {
                    Section { Label("Tem parte reconciliada 🔒: valores, contas e datas não podem mudar.", systemImage: "lock.fill").font(.footnote) }
                }
                Section {
                    TextField("Notas", text: $notes, axis: .vertical).focused($focus, equals: .notes)
                    // tags já usadas: um toque acrescenta "#tag" às notas
                    let used = Set(Tags.extract(notes))
                    let tags = store.recentTags.filter { !used.contains($0) }.prefix(8)
                    if focus == .notes && !tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(Array(tags), id: \.self) { t in
                                    Button { notes = (notes.trimmingCharacters(in: .whitespaces) + " #\(t)").trimmingCharacters(in: .whitespaces) } label: {
                                        Text("#\(t)").font(.subheadline).foregroundStyle(Color.marleyAccent)
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(Color.marleyAccent.opacity(0.12), in: .capsule)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } footer: { if focus == .notes { Text("Use #tags para somar viagens e eventos no Reflect.") } }
                .id("notes")
                if let t = editing {
                    Section {
                        Button("Apagar transação", role: .destructive) { deleting = t }
                    } footer: {
                        if t.locked { Text("Reconciliada 🔒") }
                    }
                }
            }
            // Notas é o último campo: depois que o teclado sobe, rola até ele para não ficar escondido
            .onChange(of: focus) { _, f in
                guard f == .notes else { return }
                Task { try? await Task.sleep(for: .milliseconds(350)); withAnimation { proxy.scrollTo("notes", anchor: .center) } }
            }
          }
            .keypadHost()
            .keyboardDismissable()
            .navigationTitle(editing != nil ? (kind == .transfer ? "Editar transferência" : "Editar") : draft != nil ? "Revisar compra" : kind == .transfer ? "Nova transferência" : "Nova transação")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { if dirty { confirmDiscard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Salvar") { save() }.disabled(!valid) }
            }
            .deleteConfirmation(for: $deleting) { dismiss() }
            .confirmationDialog("Transação recorrente", isPresented: $askScope, titleVisibility: .visible) {
                if let t = current {
                    let future = Recurring.others(store.data, t, .thisAndFuture).count
                    let all = Recurring.others(store.data, t, .all).count
                    Button("Só esta") { commit(.this) }
                    if future > 0 { Button("Esta e as futuras (\(future + 1))") { commit(.thisAndFuture) } }
                    Button("Todas (\(all + 1))") { commit(.all) }
                    Button("Cancelar", role: .cancel) {}
                }
            } message: {
                Text("Aplicar a alteração a quais lançamentos de \"\(displayDescription(current?.desc ?? ""))\"? Só os campos que você mudou passam para os outros meses. Reconciliadas 🔒 não mudam.")
            }
            .onAppear(perform: load)
            .confirmDismiss(when: dirty) { confirmDiscard = true }
            .confirmationDialog("Descartar alterações?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Descartar", role: .destructive) { dismiss() }
                Button("Continuar editando", role: .cancel) {}
            } message: { Text("O que você preencheu nesta transação será perdido.") }
            .onChange(of: installments) { _, n in if n > 1 { recurring = false } }
            .onChange(of: kind) { _, k in
                guard k == .transfer else { return }
                if splitting { undoSplit() }
                if toAcct == acct { toAcct = Accounts.all.first { $0 != acct } ?? toAcct }
            }
        }
    }

    // MARK: Recibo

    @ViewBuilder var receiptSection: some View {
        if kind != .transfer {
            Section {
                if let img = receiptImage {
                    HStack(spacing: 12) {
                        Button { viewingReceipt = true } label: {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Recibo").font(.subheadline.weight(.semibold))
                            Text(receiptNote ?? "Guardado só neste iPhone").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Button(role: .destructive) { receiptImage = nil; receiptChanged = true; receiptNote = nil } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                } else {
                    HStack {
                        if DocumentScanner.isSupported {
                            Button { scanning = true } label: { Label("Escanear recibo", systemImage: "doc.viewfinder") }.buttonStyle(.borderless)
                        }
                        Spacer()
                        PhotosPicker(selection: $photoItem, matching: .images) { Label("Foto", systemImage: "photo") }.buttonStyle(.borderless)
                    }
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                DocumentScanner { img in scanning = false; if let img { Task { await applyReceipt(img) } } }.ignoresSafeArea()
            }
            .sheet(isPresented: $viewingReceipt) { if let img = receiptImage { ReceiptViewer(image: img) } }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { await applyReceipt(img) }
                    photoItem = nil
                }
            }
        }
    }

    /// Lê o recibo e preenche o que ainda estiver vazio (valor, descrição, categoria e, numa transação nova, a data).
    func applyReceipt(_ img: UIImage) async {
        receiptImage = img; receiptChanged = true
        receiptNote = "Lendo…"
        let text = await ReceiptOCR.lines(from: img)
        let r = Receipt.parse(lines: text, today: store.today)
        var got: [String] = []
        if amountText.trimmingCharacters(in: .whitespaces).isEmpty, let t = r.total { amountText = Calc.format(t); got.append(Money.eur(t)) }
        if desc.trimmingCharacters(in: .whitespaces).isEmpty, let m = r.merchant {
            let s = store.suggestion(for: CaptureDraft(date: store.today, merchant: m, amount: r.total ?? 0, source: "recibo"))
            desc = s.desc; got.append(displayDescription(s.desc))
            if !catTouched && !s.cat.isEmpty { cat = s.cat }
        }
        if editing == nil, let d = r.date, let day = Day.date(d) { date = day; got.append(Day.short(d)) }
        receiptNote = got.isEmpty ? "Não consegui ler valores; preencha à mão." : "Lido: " + got.joined(separator: " · ")
    }

    /// Grava/remove a foto depois de salvar a transação.
    func commitReceipt(txnId: Int?) {
        guard receiptChanged, let txnId else { return }
        let old = store.data.txn(txnId)?.receiptId
        if let img = receiptImage {
            if let id = ReceiptStore.save(img) { store.setReceipt(txnId, id); if let old { ReceiptStore.delete(old) } }
        } else if let old {
            store.setReceipt(txnId, nil); ReceiptStore.delete(old)
        }
    }

    /// Hoje, ontem e anteontem, a partir do "hoje" do app.
    var quickDays: [(label: String, date: Date)] {
        let base = Day.date(store.today) ?? Date()
        return [("Hoje", 0), ("Ontem", -1), ("Anteontem", -2)].map { item in
            (item.0, Calendar.current.date(byAdding: .day, value: item.1, to: base) ?? base)
        }
    }

    var installmentHint: String? {
        guard installments > 1 else { return nil }
        guard let a = amount else { return "\(installments) parcelas mensais; a 1ª cai no mês da compra." }
        let p = Installments.plan(total: a, count: installments, date: Day.string(date))
        let each = Money.eur(p[1].amount)
        return p[0].amount == p[1].amount ? "\(installments)× \(each), a 1ª neste mês." : "\(installments)× \(each) (1ª \(Money.eur(p[0].amount))), a 1ª neste mês."
    }

    /// Past descriptions starting with what was typed, most recent first (like the web autocomplete).
    var suggestions: [String] {
        let typed = displayDescription(desc).lowercased()
        guard typed.count >= 3, focus == .desc else { return [] }
        return Array(store.pastDescriptions.lazy.filter { $0.bare.hasPrefix(typed) && $0.bare != typed }.prefix(6).map { $0.desc })
    }
    func pick(_ s: String) {
        desc = s
        if !catTouched, let last = store.lastCategoryByDesc[s] { cat = last }
        focus = nil
    }

    func load() {
        defer { if initial == nil { initial = snapshot } }
        guard initial == nil else { return } // onAppear pode repetir; só carrega uma vez
        if let t = editing, let sides = Groups.transferSides(store.data, store.data.txn(t.id) ?? t) {
            kind = .transfer
            amountText = Calc.format(sides.from.out > 0 ? sides.from.out : sides.to.in_)
            desc = sides.from.desc; date = Day.date(sides.from.date) ?? Date(); notes = sides.from.notes
            acct = sides.from.acct; toAcct = sides.to.acct; catTouched = true
        } else if let t = editing, t.isSplit {
            let parts = Groups.members(store.data, store.data.txn(t.id) ?? t)
            if let rid = Groups.splitReceipt(in: parts) { receiptImage = ReceiptStore.load(rid) }
            kind = t.isIncome ? .income : .out
            amountText = Calc.format(parts.reduce(0) { $0 + $1.amount })
            desc = t.desc; date = Day.date(t.date) ?? Date(); acct = Accounts.all.contains(t.acct) ? t.acct : "Revolut"
            uncertain = t.isUncertain; notes = t.notes; catTouched = true
            splitting = true
            lines = parts.map { SplitLineState(cat: $0.cat, amountText: Calc.format($0.amount)) }
        } else if let t = editing {
            if let rid = t.receiptId { receiptImage = ReceiptStore.load(rid) }
            kind = t.isIncome ? .income : .out
            amountText = t.amount < 0.005 ? "" : String(format: "%.2f", t.amount).replacingOccurrences(of: ".", with: ",")
            desc = t.desc; date = Day.date(t.date) ?? Date(); acct = Accounts.all.contains(t.acct) ? t.acct : "Revolut"
            recurring = t.recurring || t.style == "fixed"; uncertain = t.isUncertain; cat = t.cat; notes = t.notes; catTouched = true
        } else if let dr = draft {
            let s = store.suggestion(for: dr)
            kind = dr.isIncome ? .income : .out; amountText = Calc.format(dr.amount); desc = s.desc
            date = Day.date(dr.date) ?? Date(); acct = s.acct; cat = s.cat; catTouched = !s.cat.isEmpty
        } else {
            if case .new(let a?) = target { acct = a }
            // lançando várias de outro dia em sequência: abre no mesmo dia da anterior (por 10 minutos)
            if let sticky = store.stickyNewDate { date = sticky }
            // começa pela descrição (como no web); o valor abre a calculadora ao ser tocado
            Task { try? await Task.sleep(for: .milliseconds(450)); focus = .desc }
        }
    }

    /// A versão atual da transação editada (pode ter mudado por sync desde que o editor abriu).
    var current: Txn? { editing.map { store.data.txn($0.id) ?? $0 } }

    func save() {
        if kind == .transfer || splitting || isGroupEdit { commitGroup(); return }
        if let t = current, Recurring.hasOthers(store.data, t) { askScope = true; return }
        commit(.this)
    }

    /// Transferência, compra dividida, ou um grupo voltando a ser uma transação simples.
    func commitGroup() {
        guard let amount, !groupLocked else { return }
        let d = desc.trimmingCharacters(in: .whitespaces), n = notes.trimmingCharacters(in: .whitespaces), ds = Day.string(date)
        let existing = members
        if kind == .transfer {
            store.saveTransfer(replacing: existing, date: ds, from: acct, to: toAcct, amount: amount, desc: d, notes: n)
        } else {
            let final = splitting ? (resolvedLines ?? []) : [Groups.SplitLine(cat: cat, amount: amount)]
            guard !final.isEmpty else { return }
            let receipt: Groups.ReceiptEdit
            if !receiptChanged {
                receipt = .keep
            } else if let image = receiptImage {
                guard let id = ReceiptStore.save(image) else {
                    receiptNote = "Não consegui salvar a foto. Tente novamente."
                    return
                }
                receipt = .set(id)
            } else {
                receipt = .remove
            }
            // Não apague a foto anterior: o Desfazer e os backups ainda podem referenciá-la.
            store.saveSplit(replacing: existing, date: ds, desc: d, acct: acct, notes: n, isIncome: isIncome, uncertain: uncertain, lines: final,
                            recurring: !splitting && recurring, receipt: receipt)
        }
        if let dr = draft { CaptureCenter.shared.remove(dr.id) }
        dismiss()
    }

    func startSplit() {
        // 1ª linha com a categoria atual e o valor todo; a 2ª fica vazia e recebe o que você tirar da 1ª
        lines = [SplitLineState(cat: cat, amountText: amount.map(Calc.format) ?? ""), SplitLineState(cat: "", amountText: "")]
        installments = 1; recurring = false
        withAnimation { splitting = true }
    }
    func undoSplit() {
        if let first = lines.first, !first.cat.isEmpty { cat = first.cat }
        withAnimation { splitting = false }
        lines = []
    }

    func commit(_ scope: RecurringScope) {
        guard let amount else { return }
        let d = desc.trimmingCharacters(in: .whitespaces), n = notes.trimmingCharacters(in: .whitespaces), ds = Day.string(date)
        if let t = current {
            defer { commitReceipt(txnId: t.id) }
            store.updateTransaction(t, with: TxnEdit(date: ds, desc: d, acct: acct, amount: amount, isIncome: isIncome, cat: cat, notes: n,
                                                     recurring: recurring, uncertain: uncertain), scope: scope)
        } else {
            let newId = store.data.nextId
            store.addTransaction(date: ds, desc: d, acct: acct, amount: amount, isIncome: isIncome, cat: cat, notes: n,
                                 recurring: recurring, uncertain: uncertain, installments: installments)
            commitReceipt(txnId: store.data.txn(newId) != nil ? newId : nil)
            if let dr = draft { CaptureCenter.shared.remove(dr.id) }
        }
        dismiss()
    }
}
