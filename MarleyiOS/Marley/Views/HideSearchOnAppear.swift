import SwiftUI
import UIKit

/// Começa com a barra de busca da lista escondida; ela aparece quando você puxa a lista para baixo (como no Mail).
/// O iOS sempre mostra a barra ao abrir a tela; aqui a lista rola só a altura da barra, e o próprio iOS a recolhe.
/// Vai como `.background` de uma linha da lista. Não mexe em nada se você já tiver rolado ou se a barra não for encontrada.
struct HideSearchOnAppear: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ uiView: Probe, context: Context) {}

    final class Probe: UIView {
        private var done = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !done else { return }
            attempt(0)
        }

        /// Espera a lista e a barra terem tamanho (algumas tentativas logo depois de aparecer).
        private func attempt(_ n: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, !self.done, self.window != nil else { return }
                if !self.hide() && n < 8 { self.attempt(n + 1) }
            }
        }

        private func hide() -> Bool {
            var v: UIView? = superview
            while let cur = v, !(cur is UIScrollView) { v = cur.superview }
            guard let scroll = v as? UIScrollView else { return false }
            var r: UIResponder? = scroll
            while let cur = r, !(cur is UIViewController) { r = cur.next }
            guard let root = (r as? UIViewController)?.navigationController?.view ?? window,
                  let bar = Self.searchBar(in: root), bar.bounds.height > 1 else { return false }
            done = true
            let top = -scroll.adjustedContentInset.top
            guard abs(scroll.contentOffset.y - top) < 1 else { return true } // já rolou: não mexe
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top + bar.bounds.height), animated: false)
            return true
        }

        private static func searchBar(in v: UIView) -> UISearchBar? {
            if let s = v as? UISearchBar, !s.isHidden, s.window != nil { return s }
            for sub in v.subviews { if let s = searchBar(in: sub) { return s } }
            return nil
        }
    }
}
