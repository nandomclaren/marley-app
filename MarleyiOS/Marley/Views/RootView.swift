import SwiftUI
import Combine
import UIKit
import MarleyCore

struct RootView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.selectedTab) {
            Tab("Fluxo", systemImage: "list.bullet.rectangle.portrait", value: AppTab.fluxo) { FluxoView() }
            Tab("Contas", systemImage: "building.columns", value: AppTab.contas) { ContasView() }
            Tab("Budget", systemImage: "chart.pie", value: AppTab.budget) { BudgetView() }
            Tab("Reflect", systemImage: "sparkles", value: AppTab.reflect) { ReflectView() }
            Tab("IA", systemImage: "bubble.left.and.text.bubble.right", value: AppTab.ia) { AIView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // meia-noite com o app aberto, ou mudança de data/fuso no iPhone
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in store.refreshDay() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in store.refreshDay() }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let u = store.undo { UndoPill(state: u) }
                if let impact = store.impact {
                    CategoryImpactPill(impact: impact) { if store.impact?.id == impact.id { store.impact = nil } }
                        .id(impact.id)
                }
            }
            .padding(.bottom, 70)
            .animation(.snappy, value: store.undo?.id)
        }
        .sheet(isPresented: $store.showSettings) { SettingsView() }
        .sheet(item: $store.globalEditor) { TxnEditor(target: $0) }
        .sheet(isPresented: $store.showReview) { ReviewSheet() }
        .onOpenURL { store.open($0) }
        .alert(store.pendingQuestion?.title ?? "", isPresented: Binding(get: { store.pendingQuestion != nil }, set: { _ in }), presenting: store.pendingQuestion) { q in
            Button(q.confirm, role: q.destructive ? .destructive : nil) { store.pendingQuestion = nil; q.resume(true) }
            Button(q.cancel, role: .cancel) { store.pendingQuestion = nil; q.resume(false) }
        } message: { q in Text(q.message) }
        .overlay {
            if !store.hasData && store.syncStatus == .unconfigured {
                ContentUnavailableView {
                    Label("Bem-vindo ao Marley", systemImage: "pawprint.fill")
                } description: {
                    Text("Conecte o Gist do GitHub para carregar os seus dados.")
                } actions: {
                    Button("Configurar") { store.showSettings = true }.buttonStyle(.glassProminent)
                }
                .background(.background)
            }
        }
    }
}

/// "Transação apagada · Desfazer", por alguns segundos.
struct UndoPill: View {
    @Environment(AppStore.self) private var store
    let state: UndoState
    var body: some View {
        HStack(spacing: 12) {
            Text(state.label).font(.subheadline.weight(.semibold))
            Button("Desfazer") { store.performUndo() }
                .font(.subheadline.weight(.bold)).foregroundStyle(.yellow)
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.85), in: .capsule)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task(id: state.id) {
            try? await Task.sleep(for: .seconds(7))
            if store.undo?.id == state.id { store.undo = nil }
        }
    }
}
