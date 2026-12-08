import SwiftUI
import LocalAuthentication

/// Bloqueio por Face ID (ou o código do iPhone): pede ao abrir e ao voltar para o app, e esconde a tela no seletor de apps.
@MainActor @Observable
final class AppLock {
    static let shared = AppLock()
    var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "lock.enabled") } }
    private(set) var locked: Bool
    private(set) var authenticating = false
    /// Pede sozinho só uma vez por abertura (cancelar não fica pedindo de novo; o botão Desbloquear pede).
    @ObservationIgnored private var autoPrompt = true

    private init() {
        let on = UserDefaults.standard.bool(forKey: "lock.enabled")
        enabled = on
        locked = on
    }

    /// Nome do que o iPhone usa (Face ID, Touch ID ou código).
    var biometryName: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType { case .faceID: return "Face ID"; case .touchID: return "Touch ID"; case .opticID: return "Optic ID"; default: return "código do iPhone" }
    }

    func appWentToBackground() { if enabled { locked = true; autoPrompt = true } }

    /// `manual`: o botão Desbloquear. Sem ele, só pede se ainda não pediu desde que o app voltou.
    func unlock(manual: Bool = false) async {
        guard locked, !authenticating, manual || autoPrompt else { return }
        autoPrompt = false
        if await authenticate(reason: "Desbloquear o Marley") { locked = false }
    }

    /// Liga o bloqueio só depois de confirmar que a autenticação funciona neste iPhone.
    func setEnabled(_ on: Bool) async {
        if !on { enabled = false; locked = false; return }
        if await authenticate(reason: "Ativar o bloqueio do Marley") { enabled = true }
    }

    private func authenticate(reason: String) async -> Bool {
        authenticating = true
        defer { authenticating = false }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return false }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Cobre o app quando bloqueado e no seletor de apps.
struct LockCover: View {
    @State private var lock = AppLock.shared
    let scenePhase: ScenePhase
    var body: some View {
        if lock.enabled && (lock.locked || scenePhase != .active) {
            ZStack {
                Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "pawprint.fill").font(.system(size: 44)).foregroundStyle(Color.marleyAccent)
                    Text("Marley").font(.title2.weight(.bold))
                    if lock.locked && scenePhase == .active {
                        Button { Task { await lock.unlock(manual: true) } } label: {
                            Label("Desbloquear", systemImage: lock.biometryName == "Face ID" ? "faceid" : "lock.open.fill")
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
            }
            .transition(.opacity)
        }
    }
}
