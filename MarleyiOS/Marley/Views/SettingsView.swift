import SwiftUI
import MarleyCore

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var token = Keychain.get(Keychain.githubToken) ?? ""
    @State private var gistId = Keychain.get(Keychain.gistId) ?? ""
    @State private var aiKey = Keychain.get(Keychain.anthropicKey) ?? ""
    @State private var testing = false
    @State private var githubMessage: String?
    @State private var aiSaved = false
    @State private var confirmRestore = false
    @State private var restoringBackup: URL?
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Personal Access Token", text: $token).textContentType(.password).autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Gist ID", text: $gistId).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button {
                        testing = true; githubMessage = nil
                        Task {
                            do { try await store.configure(token: token, gistId: gistId); githubMessage = "✅ Conectado." }
                            catch { githubMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
                            testing = false
                        }
                    } label: { HStack { Text("Testar e salvar"); if testing { Spacer(); ProgressView() } } }
                    .disabled(token.isEmpty || gistId.isEmpty || testing)
                } header: { Text("Sincronização (GitHub Gist)") } footer: {
                    Text(githubMessage ?? "O mesmo token (scope gist) e Gist ID do Marley web. Ficam no Keychain do iPhone.")
                }

                Section {
                    LabeledContent("Estado", value: statusText)
                    Button("Sincronizar agora") { Task { await store.syncNow() } }.disabled(!store.isConfigured)
                }

                Section {
                    SecureField("sk-ant-…", text: $aiKey).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button(aiSaved ? "Salva ✓" : "Salvar chave") { Keychain.set(Keychain.anthropicKey, aiKey.trimmingCharacters(in: .whitespacesAndNewlines)); aiSaved = true }
                } header: { Text("Consultor (IA)") } footer: {
                    Text("Chave da API Anthropic (console.anthropic.com → API Keys). Fica só no Keychain deste iPhone.")
                }

                NotificationSettingsSection()

                LockSettingsSection()

                Section {
                    NavigationLink { PayeesView() } label: {
                        HStack { Label("Organizar descrições", systemImage: "text.badge.checkmark"); Spacer()
                            let n = store.payeeDuplicates.count
                            if n > 0 { Text("\(n)").foregroundStyle(.secondary) } }
                    }
                } header: { Text("Organização") }

                Section {
                    NavigationLink { CaptureSetupView() } label: { Label("Lançar compras do Apple Pay", systemImage: "creditcard.and.123") }
                } header: { Text("Captura automática") } footer: {
                    Text("Cada pagamento com cartão da Carteira cai em \"A revisar\" já com descrição, categoria e conta sugeridas.")
                }

                Section {
                    if let exportURL {
                        ShareLink(item: exportURL) { Label("Exportar backup (JSON)", systemImage: "square.and.arrow.up") }
                    } else {
                        Button { exportURL = store.exportFile() } label: { Label("Preparar backup (JSON)", systemImage: "square.and.arrow.up") }
                    }
                    Button(role: .destructive) { confirmRestore = true } label: { Label("Restaurar do Gist", systemImage: "arrow.down.circle") }
                        .disabled(!store.isConfigured)
                    NavigationLink { LocalBackupsView(restoring: $restoringBackup) } label: { Label("Backups neste iPhone", systemImage: "clock.arrow.circlepath") }
                } header: { Text("Backup") } footer: {
                    Text("Além do histórico de hora em hora no GitHub, o iPhone guarda uma cópia por dia e uma antes de cada substituição dos dados.")
                }

                Section {
                    LabeledContent("Transações", value: "\(store.data.txns.count)")
                    LabeledContent("Reconciliadas", value: "\(store.data.lockedCount)")
                    LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .keyboardDismissable()
            .onAppear { exportURL = store.exportFile() }
            .navigationTitle("Configurações")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .confirmationDialog("Substituir os dados deste iPhone pelos do Gist?", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Restaurar do Gist", role: .destructive) { Task { await store.restoreFromGist() } }
            } message: { Text("Uma cópia dos dados atuais fica guardada em Backups neste iPhone.") }
            .confirmationDialog("Restaurar este backup?", isPresented: Binding(get: { restoringBackup != nil }, set: { if !$0 { restoringBackup = nil } }), titleVisibility: .visible, presenting: restoringBackup) { url in
                Button("Restaurar", role: .destructive) { store.restoreLocalBackup(url); restoringBackup = nil }
            } message: { _ in Text("Ele passa a ser a versão mais recente e é enviado ao Gist (com as proteções de sempre). Os dados atuais ficam guardados antes.") }
        }
    }

    var statusText: String {
        switch store.syncStatus {
        case .unconfigured: return "Não configurado"
        case .idle: return "—"
        case .syncing: return "Sincronizando…"
        case .synced: return "Sincronizado"
        case .error: return "Erro"
        case .blocked: return "Envio bloqueado"
        }
    }
}

struct LocalBackupsView: View {
    @Environment(AppStore.self) private var store
    @Binding var restoring: URL?
    var body: some View {
        let files = store.local.backups()
        List {
            ForEach(files, id: \.self) { url in
                let d = (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? AppData.parse($0) }
                Button { restoring = url } label: {
                    VStack(alignment: .leading) {
                        Text(url.deletingPathExtension().lastPathComponent)
                        Text(d.map { "\($0.txns.count) transações · \($0.lockedCount) reconciliadas" } ?? "arquivo ilegível").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(d == nil)
            }
            if files.isEmpty { Text("Nenhum backup ainda.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Backups neste iPhone")
    }
}

/// Passo a passo da automação "Transação" no app Atalhos.
struct CaptureSetupView: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        List {
            Section {
                step(1, "Abra o app **Atalhos** → aba **Automação** → **+** (Nova automação).")
                step(2, "Escolha **Transação**. Marque os cartões (Revolut, Wise, Swile…) e selecione **Executar imediatamente**.")
                step(3, "Toque em **Nova automação em branco**, procure **Marley** e adicione **Registrar compra**.")
                step(4, "Toque em **Valor** → Entrada do Atalho → **Valor**. Em **Comerciante** → Entrada do Atalho → **Comerciante**. Em **Cartão** (toque em \"mostrar mais\") → Entrada do Atalho → **Cartão**.")
                step(5, "Pronto. A cada pagamento aparece um aviso rápido, e a compra fica em **A revisar** no topo do Fluxo.")
                Button { if let u = URL(string: "shortcuts://") { openURL(u) } } label: { Label("Abrir o app Atalhos", systemImage: "arrow.up.forward.app") }
            } header: { Text("Automação da Carteira") } footer: {
                Text("A compra fica só neste iPhone até você confirmar: nada é lançado nem enviado ao Gist sozinho. Se um pagamento for recusado, a automação às vezes dispara mesmo assim — é só descartar.")
            }
            Section {
                let log = CaptureCenter.shared.recentLog
                if log.isEmpty { Text("Nenhuma chamada ainda.").foregroundStyle(.secondary) }
                ForEach(log.prefix(15)) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(Capture.prettyMerchant(e.merchant)).lineLimit(1)
                            Spacer()
                            Text(e.amountText).monospacedDigit()
                        }
                        Text("\(e.at.formatted(date: .abbreviated, time: .shortened)) · \(e.card.isEmpty ? "Siri" : e.card) · \(label(e.outcome))")
                            .font(.caption).foregroundStyle(e.outcome == .saved ? Color.secondary : Color.orange)
                    }
                }
            } header: { Text("Últimas chamadas") } footer: {
                Text("Cada vez que a Carteira (ou a Siri) chamou o Marley. Se um pagamento não está aqui, o iOS não chegou a rodar a automação.")
            }
            Section {
                Text("Diga **\"Registrar compra no Marley\"** e responda o valor e o lugar. Também dá para pôr no **botão de Ação** (Ajustes → Botão de Ação → Atalho → Registrar compra).")
            } header: { Text("Pela Siri ou pelo botão de Ação") }
        }
        .navigationTitle("Apple Pay → Marley")
        .navigationBarTitleDisplayMode(.inline)
    }
    func label(_ o: CaptureLogEntry.Outcome) -> String {
        switch o { case .saved: return "guardada"; case .repeated: return "repetida (ignorada)"; case .badAmount: return "valor não entendido" }
    }
    func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Color.marleyAccent, in: .circle)
            Text(text).font(.subheadline)
        }
    }
}

/// Liga/desliga as notificações locais e escolhe quais.
struct NotificationSettingsSection: View {
    @State private var notifier = Notifier.shared
    var body: some View {
        Section {
            Toggle("Notificações", isOn: Binding(get: { notifier.enabled }, set: { on in
                if on { Task { await notifier.enable() } } else { notifier.enabled = false }
            }))
            if notifier.enabled {
                Toggle("Contas de amanhã (19h da véspera)", isOn: $notifier.prefs.due)
                Toggle("Passadas sem Cleared (9h)", isOn: $notifier.prefs.overdue)
                Toggle("Compras a revisar (20h)", isOn: $notifier.prefs.review)
                Toggle("Resumo da semana (domingo, 19h)", isOn: $notifier.prefs.weekly)
            }
        } header: { Text("Avisos") } footer: {
            Text(notifier.denied ? "O iOS bloqueou as notificações do Marley. Ative em Ajustes → Notificações → Marley."
                                 : "Gerados no próprio iPhone a partir dos seus dados; nada passa por servidor.")
        }
    }
}

struct LockSettingsSection: View {
    @State private var lock = AppLock.shared
    var body: some View {
        Section {
            Toggle("Bloquear com \(lock.biometryName)", isOn: Binding(get: { lock.enabled }, set: { on in Task { await lock.setEnabled(on) } }))
        } header: { Text("Privacidade") } footer: {
            Text("Pede \(lock.biometryName) ao abrir o Marley e esconde os valores no seletor de apps.")
        }
    }
}
