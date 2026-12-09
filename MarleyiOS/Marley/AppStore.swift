import SwiftUI
import UIKit
import MarleyCore

enum AppTab: Hashable { case fluxo, contas, budget, reflect, ia }

/// Uma linha das listas: a transação, ou a compra dividida inteira (partes somadas).
struct DisplayRow: Identifiable {
    let txn: Txn
    var parts: [Txn]
    var balance: Double?
    var id: Int { txn.id }
    var net: Double { parts.reduce(0) { $0 + $1.net } }
}

enum SyncStatus: Equatable {
    case unconfigured, idle, syncing, synced, error(String), blocked([String])
}

struct CategoryImpact: Identifiable, Equatable {
    let id = UUID()
    let cat: String
    let before: Double
    let after: Double
    let beforeFunded: Double
    let afterFunded: Double
}

struct UndoState: Identifiable {
    let id = UUID()
    let label: String
    let before: AppData
    let version: Int
}

struct PendingQuestion: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirm: String
    let cancel: String
    let destructive: Bool
    let resume: (Bool) -> Void
}

/// App state. Every edit goes through `edit`, which saves to disk and schedules a push to the Gist.
@MainActor @Observable
final class AppStore {
    private(set) var data: AppData
    /// Muda sempre que `data` muda; as telas observam isto para refazer os cálculos guardados.
    private(set) var dataVersion = 0
    @ObservationIgnored private let derived = DerivedCache()
    var selectedMonth: String
    var syncStatus: SyncStatus = .idle
    var pendingQuestion: PendingQuestion?
    var impact: CategoryImpact?
    var showSettings = false
    var launchedOnce = false
    /// Aba aberta, e o que os widgets/atalhos pedem para abrir (marley://new, marley://review…).
    var selectedTab: AppTab = .fluxo
    var globalEditor: EditorTarget?
    var showReview = false
    /// "Desfazer" da última exclusão/edição (some se qualquer outra coisa mudar os dados).
    var undo: UndoState?
    @ObservationIgnored private let widgets = WidgetPublisher()

    @ObservationIgnored let local = LocalStore.appSupport()
    @ObservationIgnored private var syncState: SyncState
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private(set) var ai: AIChat!

    init() {
        let loaded = local.load()
        let d = loaded ?? AppData.emptyDocument()
        data = d
        syncState = local.loadState() ?? SyncState(lastSyncedTs: d.lastModified)
        let cm = String(Day.today().prefix(7))
        selectedMonth = d.months.contains(cm) ? cm : (d.months.last ?? cm)
        syncStatus = isConfigured ? .idle : .unconfigured
        let chatFile = local.directory.appendingPathComponent("ai-chat-v2.json")
        let saved = (try? String(contentsOf: chatFile, encoding: .utf8)).flatMap(AIConversation.fromJSON)
        ai = AIChat(streamer: KeychainAnthropicStreamer(), conversation: saved,
                    getData: { [unowned self] in self.data },
                    mutateData: { [unowned self] change in self.edit(change) })
        CaptureCenter.shared.onChange = { [unowned self] in self.publishWidgets() }
        Notifier.shared.changed = { [unowned self] in self.publishWidgets() }
        Notifier.shared.openURL = { [unowned self] url in self.open(url) }
        ai.persist = { conv in
            if let conv { try? Data(conv.toJSON().utf8).write(to: chatFile, options: .atomic) }
            else { try? FileManager.default.removeItem(at: chatFile) }
        }
    }

    /// O dia de hoje como dado observado: quando muda (app reaberto noutro dia, meia-noite, fuso), as telas se redesenham.
    /// Antes era calculado na hora, e as telas ficavam "presas" no dia em que foram desenhadas.
    private(set) var today: String = Day.today()

    /// Chamado ao voltar para o app e quando o iOS avisa que o dia ou a hora mudaram.
    func refreshDay() {
        let now = Day.today()
        guard now != today else { return }
        let oldMonth = String(today.prefix(7)), newMonth = String(now.prefix(7))
        today = now
        publishWidgets()
        // virou o mês e você estava no mês corrente: acompanha o mês novo
        if oldMonth != newMonth && selectedMonth == oldMonth && data.months.contains(newMonth) { selectedMonth = newMonth }
        runMonthMaintenance()
    }
    var hasData: Bool { !data.txns.isEmpty }

    // MARK: Settings

    var isConfigured: Bool { Keychain.get(Keychain.githubToken) != nil && Keychain.get(Keychain.gistId) != nil }
    var transport: GitHubGist? {
        guard let t = Keychain.get(Keychain.githubToken), let g = Keychain.get(Keychain.gistId) else { return nil }
        return GitHubGist(token: t, gistId: g)
    }
    var hasAIKey: Bool { Keychain.get(Keychain.anthropicKey) != nil }

    /// Saves the GitHub settings after checking they can read the Gist.
    func configure(token: String, gistId: String) async throws {
        let t = GitHubGist(token: token.trimmingCharacters(in: .whitespacesAndNewlines), gistId: gistId.trimmingCharacters(in: .whitespacesAndNewlines))
        _ = try await t.fetch()
        Keychain.set(Keychain.githubToken, t.token)
        Keychain.set(Keychain.gistId, t.gistId)
        await syncNow()
    }

    // MARK: Editing

    /// The only way data changes: apply, stamp, save locally, push a few seconds later.
    func edit(_ change: (inout AppData) -> Void) {
        var d = data
        change(&d)
        guard d != data else { return }
        d.lastModified = (Date().timeIntervalSince1970 * 1000).rounded()
        setData(d)
        persist()
        schedulePush()
    }
    private func setData(_ d: AppData) {
        data = d
        dataVersion &+= 1
        if let u = undo, u.version != dataVersion { undo = nil } // outra mudança: o desfazer anterior não vale mais
        publishWidgets()
    }
    /// Roda uma ação do usuário guardando o estado anterior para o "Desfazer".
    private func undoable(_ label: String, _ action: () -> Void) {
        let before = data
        undo = nil
        action()
        guard data != before else { return }
        undo = UndoState(label: label, before: before, version: dataVersion)
    }
    func performUndo() {
        guard let u = undo, u.version == dataVersion else { undo = nil; return }
        undo = nil
        local.snapshot(data, reason: "antes-de-desfazer")
        edit { $0 = u.before }
        undo = nil
    }
    /// Atualiza o resumo que os widgets leem (A Alocar, saldo, categorias, atrasadas, a revisar).
    /// Também refaz as notificações locais, que dependem dos mesmos dados.
    func publishWidgets() {
        widgets.publish { [unowned self] in WidgetSnapshot.make(self.data, today: self.today, reviewCount: CaptureCenter.shared.drafts.count) }
        Notifier.shared.reschedule { [unowned self] in
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
            return Reminders.plan(self.data, today: Day.today(), nowMinutes: (c.hour ?? 0) * 60 + (c.minute ?? 0),
                                  reviewCount: CaptureCenter.shared.drafts.count, prefs: Notifier.shared.prefs)
        }
    }

    /// Links dos widgets e do controle da Central de Controle.
    func open(_ url: URL) {
        guard url.scheme == "marley" else { return }
        showSettings = false
        switch url.host() {
        case "new": selectedTab = .fluxo; globalEditor = .new(acct: nil)
        case "review": selectedTab = .fluxo; showReview = true
        case "budget": selectedTab = .budget
        case "contas": selectedTab = .contas
        default: selectedTab = .fluxo
        }
    }

    // MARK: Cálculos guardados (refeitos só quando os dados ou o dia mudam)

    private func cached<T>(_ key: String, _ make: () -> T) -> T {
        _ = dataVersion // registra a dependência para a tela que chamou
        return derived.value(key, version: dataVersion, day: today, make)
    }
    var runningRows: [Ledger.RunningRow] { cached("running") { Ledger.running(data) } }
    func monthRows(_ m: String) -> [Ledger.RunningRow] {
        cached("month:\(m)") { runningRows.filter { $0.txn.month == m && $0.txn.style != "opening" } }
    }
    var balancesToday: [String: Double] { cached("balances") { Ledger.balances(data, asOf: today) } }
    var aAlocarToday: Double { cached("aalocar") { Ledger.aAlocar(data, today: today) } }
    func categoryLines(_ m: String) -> [Ledger.CategoryLine] { cached("lines:\(m)") { Ledger.categoryLines(data, month: m) } }
    func accountSummary(_ a: String) -> Ledger.AccountSummary { cached("acct:\(a)") { Ledger.accountSummary(data, a, today: today) } }
    func accountRows(_ a: String, _ m: String) -> [Ledger.RunningRow] { cached("acctRows:\(a):\(m)") { Ledger.accountRows(data, a, month: m) } }
    func monthOverview(_ m: String) -> Ledger.MonthOverview { cached("overview:\(m)") { Ledger.monthOverview(data, month: m, today: today) } }
    // MARK: Metas
    func goalStatus(_ cat: String, _ m: String) -> Goals.Status? { cached("goals:\(m)") { Dictionary(uniqueKeysWithValues: Categories.all.compactMap { c in Goals.status(data, cat: c, month: m).map { (c, $0) } }) }[cat] }
    func goalPlan(_ m: String) -> [(cat: String, amount: Double)] { Goals.plan(data, month: m, today: today) }
    func assignUnderfunded(_ m: String) { let p = goalPlan(m); guard !p.isEmpty else { return }; undoable("Metas atribuídas") { edit { Goals.apply(&$0, month: m, plan: p) } } }
    func assign(cat: String, amount: Double) {
        guard amount > 0.004 else { return }
        let m = selectedMonth
        withImpact(cat: cat, month: m) { edit { Goals.apply(&$0, month: m, plan: [(cat, amount)]) } }
    }
    func setGoal(_ cat: String, _ g: Goal?) { edit { $0.setGoal(cat, g) } }

    var subscriptions: [Subscriptions.Item] { cached("subs") { Subscriptions.list(data, today: today) } }
    var tagSummaries: [Tags.Summary] { cached("tags") { Tags.summaries(data) } }
    /// Tags usadas por último primeiro (para as sugestões nas notas).
    var recentTags: [String] { tagSummaries.map(\.tag) }
    var payeeDuplicates: [Payees.Group] { cached("payees") { Payees.duplicates(data) } }
    func mergePayees(_ from: Set<String>, into to: String) { undoable("Descrições juntadas") { edit { Payees.rename(&$0, from: from, to: to) } } }

    func forecast(days: Int) -> Forecast.Result { cached("forecast:\(days)") { Forecast.run(data, today: today, days: days) } }
    func monthReview(_ m: String) -> MonthReview { cached("review:\(m)") { MonthReview.make(data, month: m, today: today) } }
    /// Abre a aba IA e manda a pergunta.
    func askAI(_ text: String) {
        selectedTab = .ia
        Task { await ai.send(text) }
    }
    /// Descrições já usadas, da mais recente para a mais antiga, sem repetir (para as sugestões do editor).
    var pastDescriptions: [(bare: String, desc: String)] {
        cached("descs") {
            var seen = Set<String>(), out: [(bare: String, desc: String)] = []
            for t in data.txns.sorted(by: { $0.date > $1.date }) where t.style != "opening" {
                let bare = displayDescription(t.desc).lowercased()
                if seen.insert(bare).inserted { out.append((bare: bare, desc: t.desc)) }
            }
            return out
        }
    }
    /// Última categoria usada para cada descrição.
    var lastCategoryByDesc: [String: String] {
        cached("descCats") {
            var m: [String: (date: String, cat: String)] = [:]
            for t in data.txns where !t.cat.isEmpty { if (m[t.desc]?.date ?? "") <= t.date { m[t.desc] = (t.date, t.cat) } }
            return m.mapValues { $0.cat }
        }
    }

    // MARK: A revisar (compras capturadas pela Carteira / Siri)

    private var captureSuggester: Capture.Suggester { cached("suggester") { Capture.Suggester(data) } }
    func suggestion(for d: CaptureDraft) -> Capture.Suggestion { captureSuggester.suggest(d) }
    /// Lança uma compra como sugerida (com a pílula de impacto) e tira da caixa.
    func confirmDraft(_ d: CaptureDraft) {
        let s = suggestion(for: d)
        addTransaction(date: d.date, desc: s.desc, acct: s.acct, amount: d.amount, isIncome: d.isIncome, cat: s.cat, notes: "",
                       recurring: false, uncertain: false, installments: 1)
        CaptureCenter.shared.remove(d.id)
    }
    /// Lança várias de uma vez, numa só edição.
    func confirmDrafts(_ drafts: [CaptureDraft]) {
        let sg = captureSuggester
        edit { doc in for d in drafts { doc.txns.append(Capture.makeTxn(d, sg.suggest(d), id: doc.nextId)) } }
        for d in drafts { CaptureCenter.shared.remove(d.id) }
    }

    private func persist() {
        do { try local.save(data) } catch { syncStatus = .error("Não consegui salvar no aparelho: \(error.localizedDescription)") }
    }

    func selectMonth(_ m: String) {
        selectedMonth = m
        guard canTouchData else { return }
        var d = data
        if Ledger.generateRecurring(&d, month: m) > 0 { edit { $0 = d } }
    }
    /// Never generate anything on top of data that wasn't checked against the server this session.
    /// (An empty first-launch document is never touched, so it can't look "newer" than the real data.)
    private var canTouchData: Bool { isConfigured ? syncState.hasSyncedThisSession : hasData }

    /// Disponível de uma categoria num mês (com o saldo carregado), e quanto foi colocado nela.
    private func availability(_ cat: String, _ month: String) -> (available: Double, funded: Double)? {
        guard !cat.isEmpty, let l = Ledger.categoryLines(data, month: month).first(where: { $0.cat == cat }) else { return nil }
        return (l.available, l.carry + l.budgeted)
    }
    /// Roda uma edição vinda do editor e, se ela mexeu no disponível da categoria, mostra a pílula.
    private func withImpact(cat: String, month: String, _ change: () -> Void) {
        let before = availability(cat, month)
        change()
        guard let before, let after = availability(cat, month), abs(after.available - before.available) > 0.005 else { return }
        impact = CategoryImpact(cat: cat, before: before.available, after: after.available, beforeFunded: before.funded, afterFunded: after.funded)
    }

    /// "Data que gruda": ao lançar várias compras de outro dia seguidas, a próxima transação nova abre nesse dia.
    @ObservationIgnored private var lastNewDate: (day: String, savedAt: Date)?
    static let stickyDateWindow: TimeInterval = 10 * 60
    var stickyNewDate: Date? {
        guard let l = lastNewDate, Date().timeIntervalSince(l.savedAt) < Self.stickyDateWindow, l.day != today else { return nil }
        return Day.date(l.day)
    }

    func addTransaction(date: String, desc: String, acct: String, amount: Double, isIncome: Bool, cat: String, notes: String,
                        recurring: Bool, uncertain: Bool, installments: Int) {
        lastNewDate = (date, Date())
        withImpact(cat: cat, month: String(date.prefix(7))) { addTransactionNow(date: date, desc: desc, acct: acct, amount: amount, isIncome: isIncome,
                                                                             cat: cat, notes: notes, recurring: recurring, uncertain: uncertain, installments: installments) }
    }
    private func addTransactionNow(date: String, desc: String, acct: String, amount: Double, isIncome: Bool, cat: String, notes: String,
                                   recurring: Bool, uncertain: Bool, installments: Int) {
        edit { d in
            if installments > 1 {
                Installments.add(&d, total: amount, count: installments, date: date, desc: desc, acct: acct, isIncome: isIncome, cat: cat, notes: notes, uncertain: uncertain)
            } else {
                d.txns.append(Txn(id: d.nextId, date: date, desc: desc, acct: acct, out: isIncome ? 0 : amount, in_: isIncome ? amount : 0,
                                  notes: notes, cat: cat, recurring: recurring, warning: uncertain))
            }
        }
    }
    func delete(_ ids: Set<Int>) { undoable(ids.count == 1 ? "Transação apagada" : "\(ids.count) transações apagadas") { edit { Ledger.delete(&$0, ids: ids) } } }

    // MARK: Transferências e compras divididas

    func saveTransfer(replacing existing: [Txn], date: String, from: String, to: String, amount: Double, desc: String, notes: String) {
        let fresh = existing.compactMap { data.txn($0.id) }
        let save = { self.edit { Groups.saveTransfer(&$0, replacing: fresh, date: date, from: from, to: to, amount: amount, desc: desc, notes: notes) } }
        if fresh.isEmpty { save() } else { undoable("Transferência alterada", save) }
    }
    func saveSplit(replacing existing: [Txn], date: String, desc: String, acct: String, notes: String, isIncome: Bool, uncertain: Bool,
                   lines: [Groups.SplitLine], recurring: Bool = false, receipt: Groups.ReceiptEdit = .keep) {
        let fresh = existing.compactMap { data.txn($0.id) }
        let single = lines.count == 1 ? lines[0].cat : nil
        let change = {
            self.edit { d in
                Groups.saveSplit(&d, replacing: fresh, date: date, desc: desc, acct: acct, notes: notes, isIncome: isIncome, uncertain: uncertain, lines: lines, receipt: receipt)
                if recurring, lines.count == 1, let id = fresh.first?.id { d.update(id) { $0.recurring = true } }
            }
        }
        let run = { if let single { self.withImpact(cat: single, month: String(date.prefix(7)), change) } else { change() } }
        if fresh.isEmpty { run() } else { undoable("Alteração salva", run) }
    }
    /// Liga (ou desliga) a foto do recibo guardada neste iPhone a uma transação.
    func setReceipt(_ id: Int, _ receipt: String?) {
        edit { d in d.update(id) { $0.receiptId = receipt } }
    }
    func deleteGroup(_ t: Txn) { undoable(t.isTransfer ? "Transferência apagada" : "Compra dividida apagada") { edit { Groups.delete(&$0, t) } } }
    /// Partes de uma compra dividida (vazio para transações simples), para as listas.
    func splitParts(_ t: Txn) -> [Txn] {
        guard let k = t.splitKey else { return [] }
        return cached("splits") { Dictionary(grouping: data.txns.filter(\.isSplit), by: { $0.splitKey! }).mapValues { $0.sorted { $0.id < $1.id } } }[k] ?? []
    }
    /// A outra conta de uma transferência.
    func transferCounterpart(_ t: Txn) -> Txn? {
        guard let k = t.transferKey else { return nil }
        return cached("transfers") { Dictionary(grouping: data.txns.filter(\.isTransfer), by: { $0.transferKey! }) }[k]?.first { $0.id != t.id }
    }
    /// Uma linha por compra dividida (na posição da 1ª parte, com o saldo depois da última); o resto como está.
    func displayRows(_ rows: [Ledger.RunningRow]) -> [DisplayRow] {
        var out: [DisplayRow] = []
        var index: [String: Int] = [:]
        for r in rows {
            if let k = r.txn.splitKey {
                if let i = index[k] { out[i].parts.append(r.txn); out[i].balance = r.total; continue }
                index[k] = out.count
            }
            out.append(DisplayRow(txn: r.txn, parts: [r.txn], balance: r.total))
        }
        return out
    }
    /// Edição com escopo para recorrentes (só esta / esta e as futuras / todas).
    func updateTransaction(_ original: Txn, with e: TxnEdit, scope: RecurringScope) {
        // como no web: a categoria nova (ou a antiga, se ficou sem), no mês da transação
        undoable("Alteração salva") {
            withImpact(cat: e.cat.isEmpty ? original.cat : e.cat, month: String(e.date.prefix(7))) {
                edit { Recurring.applyEdit(&$0, original: original, edit: e, scope: scope) }
            }
        }
    }
    func deleteRecurring(_ t: Txn, scope: RecurringScope) { undoable(scope == .this ? "Transação apagada" : "Recorrentes apagadas") { edit { Recurring.delete(&$0, t, scope: scope) } } }
    /// toggleCleared(): returns false when the transaction is in the future and needs a date first.
    @discardableResult
    func toggleCleared(_ id: Int) -> Bool {
        guard let t = data.txn(id), !t.locked else { return true }
        if !t.cleared && t.date > today { return false }
        // compra dividida = uma linha no banco: as partes ficam cleared juntas
        let value = !t.cleared, targets = Groups.clearTargets(data, t).filter { !$0.locked }
        edit { d in for x in targets { d.update(x.id) { $0.cleared = value } } }
        return true
    }
    func clear(_ id: Int, on date: String) {
        guard let t = data.txn(id) else { return }
        let targets = Groups.clearTargets(data, t).filter { !$0.locked }
        edit { d in for x in targets { d.update(x.id) { $0.date = date; $0.cleared = true } } }
    }
    func setBudget(_ month: String, _ cat: String, _ value: Double) { edit { $0.setBudget(month, cat, value) } }
    func moveMoney(from: String, to: String, amount: Double) { edit { Ledger.moveMoney(&$0, month: selectedMonth, from: from, to: to, amount: amount) } }
    func reconcileConfirmed(_ acct: String) { edit { Ledger.lockCleared(&$0, acct) } }
    func reconcile(_ acct: String, bankBalance: Double) { edit { _ = Ledger.reconcileWithCorrection(&$0, acct, bankBalance: bankBalance, today: today) } }

    // MARK: Sync

    /// Fila das operações de sincronização: uma de cada vez, na ordem, sempre lendo o estado mais recente.
    /// (Rodar o envio automático e a sincronização de "voltei ao app" ao mesmo tempo, cada um com uma cópia velha
    /// do estado, fazia o iPhone ver o próprio envio como "mudança de outro aparelho" e mostrar o alerta de conflito.)
    @ObservationIgnored private var syncChain: Task<Void, Never>?
    private func serialized(_ op: @escaping @MainActor () async -> Void) async {
        let previous = syncChain
        let task = Task { @MainActor in
            await previous?.value
            await op()
        }
        syncChain = task
        await task.value
    }

    func syncNow() async { await serialized { await self.performSync() } }

    private func performSync() async {
        guard let transport else { syncStatus = .unconfigured; runMonthMaintenance(); return }
        syncing = true
        defer { syncing = false }
        pushTask?.cancel()
        syncStatus = .syncing
        let before = data
        var st = syncState
        do {
            let r = try await Sync.full(local: before, state: &st, transport: transport, ask: ask)
            if let nd = r.data {
                guard data == before else {
                    // edited while syncing: don't overwrite, try again
                    syncStatus = .error("Os dados mudaram durante a sincronização. Toque para tentar de novo.")
                    return
                }
                if r.outcome == .pulled { local.snapshot(before, reason: "antes-de-baixar") }
                setData(nd)
                persist()
            }
            syncState = st
            local.saveState(st)
            switch r.outcome {
            case .pulled, .pushed, .upToDate: syncStatus = .synced
            case .cancelled: syncStatus = .error("Sincronização cancelada. Nada foi alterado.")
            case .blocked(let issues): syncStatus = .blocked(issues)
            case .aborted(let m): syncStatus = .error(m)
            }
            if !data.months.contains(selectedMonth) { selectedMonth = data.months.last ?? selectedMonth }
            runMonthMaintenance()
        } catch {
            // guarda o que foi aprendido (ex.: a impressão digital de um envio cuja resposta se perdeu)
            syncState = st
            local.saveState(st)
            syncStatus = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Current month + 2 always exist; only after seeing the server this session.
    private func runMonthMaintenance() {
        guard canTouchData else { return }
        var d = data
        let added = Ledger.ensureMonthsAhead(&d, today: today)
        if !added.isEmpty { edit { $0 = d } }
        let cm = String(today.prefix(7))
        if !data.months.contains(selectedMonth) || (selectedMonth < cm && data.months.contains(cm) && !launchedOnce) { selectedMonth = cm }
        selectMonth(selectedMonth)
    }

    private func schedulePush() {
        guard transport != nil else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.autoPush()
        }
    }
    private func autoPush() async { await serialized { await self.performAutoPush() } }

    private func performAutoPush() async {
        guard let transport else { return }
        var st = syncState
        let o = await Sync.autoPush(local: data, state: &st, transport: transport)
        syncState = st
        local.saveState(st)
        switch o {
        case .pushed: syncStatus = .synced
        case .upToDate: break
        case .blocked(let issues): syncStatus = .blocked(issues)
        case .aborted(let m): syncStatus = .error(m)
        default: break
        }
    }
    /// Going to the background: send pending changes now, with extra time from iOS.
    func flushPendingPush() {
        guard pushTask != nil, data.lastModified > syncState.lastSyncedTs else { return }
        pushTask?.cancel()
        let bg = UIApplication.shared.beginBackgroundTask(withName: "marley-push", expirationHandler: nil)
        Task {
            await autoPush()
            UIApplication.shared.endBackgroundTask(bg)
        }
    }

    /// "Restaurar do Gist": replace this device's data with the server's (a snapshot is kept on the device).
    func restoreFromGist() async { await serialized { await self.performRestoreFromGist() } }

    private func performRestoreFromGist() async {
        guard let transport else { return }
        var st = syncState
        do {
            let d = try await Sync.forcePull(state: &st, transport: transport)
            local.snapshot(data, reason: "antes-de-restaurar")
            setData(d)
            persist()
            syncState = st
            local.saveState(st)
            syncStatus = .synced
        } catch {
            syncStatus = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
    /// Restore a snapshot kept on the device. It becomes the newest version and syncs with the usual guards.
    func restoreLocalBackup(_ url: URL) {
        guard let s = try? String(contentsOf: url, encoding: .utf8), let d = try? AppData.parse(s) else { return }
        local.snapshot(data, reason: "antes-de-restaurar")
        edit { $0 = d }
    }
    func exportFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marley-backup-\(today).json")
        try? Data(data.serialized().utf8).write(to: url, options: .atomic)
        return url
    }

    private func ask(_ q: SyncQuestion) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let fmt: (Double) -> String = { ts in
                ts > 0 ? Date(timeIntervalSince1970: ts / 1000).formatted(date: .abbreviated, time: .shortened) : "(desconhecido)"
            }
            var resumed = false
            let resume: (Bool) -> Void = { v in if !resumed { resumed = true; c.resume(returning: v) } }
            switch q {
            case .conflict(let l, let r):
                pendingQuestion = PendingQuestion(
                    title: "Conflito de dados",
                    message: "Este iPhone e outro aparelho mudaram os dados desde a última sincronização.\n\nNo iPhone: \(fmt(l))\nNo servidor: \(fmt(r))\n\nQual versão fica?",
                    confirm: "Manter a do iPhone", cancel: "Usar a do servidor", destructive: true, resume: resume)
            case .remoteHasFewerReconciled(let l, let r):
                pendingQuestion = PendingQuestion(
                    title: "Atenção",
                    message: "Os dados do servidor têm \(l - r) transação(ões) reconciliada(s) a menos que este iPhone. Adotar pode perder reconciliações.",
                    confirm: "Adotar mesmo assim", cancel: "Manter os do iPhone", destructive: true, resume: resume)
            case .pushLooksLikeDataLoss(let issues):
                pendingQuestion = PendingQuestion(
                    title: "Proteção de dados",
                    message: "Os dados deste iPhone parecem ter perdido coisas que estão no servidor:\n\n" + issues.map { "• \($0)" }.joined(separator: "\n") + "\n\nSe você não apagou isso de propósito, não envie.",
                    confirm: "Enviar mesmo assim", cancel: "Não enviar", destructive: true, resume: resume)
            }
        }
    }
}

/// Guarda resultados por chave; tudo é descartado quando a versão dos dados ou o dia mudam.
final class DerivedCache {
    private var version = -1
    private var day = ""
    private var values: [String: Any] = [:]
    func value<T>(_ key: String, version v: Int, day d: String, _ make: () -> T) -> T {
        if v != version || d != day { values.removeAll(); version = v; day = d }
        if let hit = values[key] as? T { return hit }
        let made = make()
        values[key] = made
        return made
    }
}

extension AppData {
    /// First launch before the Gist is configured.
    static func emptyDocument() -> AppData {
        let m = String(Day.today().prefix(7))
        let rest = JSONObject([
            ("_lastModified", .number(0)),
            ("balances", .object(JSONObject([("rev", .number(0)), ("wise", .number(0)), ("swile", .number(0))]))),
            ("budgets", .object(JSONObject())), ("goals", .object(JSONObject())),
            ("txns", .array([])), ("months", .array([.string(m)])),
        ])
        return AppData(rest: rest, txns: [])
    }
}
