import Foundation
import WidgetKit
import MarleyCore

/// A pasta compartilhada com os widgets (App Group). O ID vem do Info.plist (`MarleyAppGroup`), definido no projeto.
enum AppGroup {
    static var id: String? { Bundle.main.object(forInfoDictionaryKey: "MarleyAppGroup") as? String }
    static var directory: URL? { id.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) } }
}

/// Grava o resumo dos widgets quando ele muda e pede para o iOS redesenhá-los.
@MainActor
final class WidgetPublisher {
    private var last: WidgetSnapshot?
    private var pending: Task<Void, Never>?

    func publish(_ make: @escaping @MainActor () -> WidgetSnapshot) {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))   // junta várias mudanças seguidas numa só
            guard !Task.isCancelled, let self, let dir = AppGroup.directory else { return }
            let snap = make()
            guard snap != self.last else { return }
            snap.save(to: dir)
            self.last = snap
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
