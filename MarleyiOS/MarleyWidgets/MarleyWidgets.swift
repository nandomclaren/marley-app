import WidgetKit
import SwiftUI
import AppIntents
import MarleyCore

@main
struct MarleyWidgets: WidgetBundle {
    var body: some Widget {
        SummaryWidget()
        CategoriesWidget()
        QuickAddWidget()
        NewTransactionControl()
    }
}

// MARK: Dados

enum Shared {
    static var directory: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "MarleyAppGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)
    }
    static func snapshot() -> WidgetSnapshot? { directory.flatMap { WidgetSnapshot.load(from: $0) } }
}

struct MarleyEntry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot?
    var chosen: [String] = []
}

/// O app regrava o resumo a cada mudança e pede para redesenhar; aqui só relemos de hora em hora por garantia.
struct SummaryProvider: TimelineProvider {
    func placeholder(in context: Context) -> MarleyEntry { MarleyEntry(date: .now, snap: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (MarleyEntry) -> Void) {
        completion(MarleyEntry(date: .now, snap: context.isPreview ? (Shared.snapshot() ?? .placeholder) : Shared.snapshot()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MarleyEntry>) -> Void) {
        completion(Timeline(entries: [MarleyEntry(date: .now, snap: Shared.snapshot())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

// MARK: Visual

extension Color {
    static let wAccent = Color(red: 0.36, green: 0.35, blue: 0.85)
    static let wIn = Color(red: 0.13, green: 0.62, blue: 0.33)
    static let wOut = Color(red: 0.83, green: 0.24, blue: 0.32)
}
func eur(_ v: Double) -> String { Money.eur(v) }
func availableTint(_ v: Double) -> Color { v < -0.004 ? .wOut : v > 0.004 ? .wIn : .secondary }

struct NotConfigured: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "pawprint.fill").font(.title2).foregroundStyle(Color.wAccent)
            Text("Abra o Marley uma vez").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
    }
}

struct Badges: View {
    let snap: WidgetSnapshot
    var body: some View {
        HStack(spacing: 8) {
            if snap.reviewCount > 0 { Label("\(snap.reviewCount)", systemImage: "tray.and.arrow.down.fill").foregroundStyle(Color.wAccent) }
            if snap.overdueCount > 0 { Label("\(snap.overdueCount)", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange) }
        }
        .font(.caption2.weight(.semibold))
        .labelStyle(.titleAndIcon)
    }
}

struct CategoryLineView: View {
    let c: WidgetSnapshot.Category
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(Categories.emoji(c.cat)).font(.caption)
                Text(Categories.name(c.cat)).font(.caption).lineLimit(1)
                Spacer(minLength: 4)
                Text(eur(c.available)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(availableTint(c.available))
                    .minimumScaleFactor(0.7).lineLimit(1)
            }
            if !compact {
                ProgressView(value: min(max(c.spent, 0), max(c.funded, 0.01)), total: max(c.funded, 0.01))
                    .tint(c.available < -0.004 ? .wOut : .wAccent)
            }
        }
    }
}

// MARK: Resumo (A Alocar + saldo)

struct SummaryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MarleySummary", provider: SummaryProvider()) { e in
            SummaryView(entry: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Resumo")
        .description("A Alocar, saldo de hoje e o que está esperando você.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct SummaryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MarleyEntry
    var body: some View {
        if let s = entry.snap {
            switch family {
            case .accessoryInline:
                Text("A Alocar \(eur(s.aAlocar))")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text("A Alocar").font(.caption2).foregroundStyle(.secondary)
                    Text(eur(s.aAlocar)).font(.headline.monospacedDigit())
                    Text("Saldo \(eur(s.balanceToday))").font(.caption2.monospacedDigit())
                }
                .widgetURL(URL(string: "marley://budget"))
            case .systemMedium:
                HStack(alignment: .top, spacing: 14) {
                    main(s)
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(s.pick([], count: 3), id: \.cat) { CategoryLineView(c: $0) }
                    }
                }
                .widgetURL(URL(string: s.reviewCount > 0 ? "marley://review" : "marley://budget"))
            default:
                main(s).widgetURL(URL(string: s.reviewCount > 0 ? "marley://review" : "marley://fluxo"))
            }
        } else {
            NotConfigured()
        }
    }

    func main(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("A Alocar").font(.caption).foregroundStyle(.secondary)
            Text(eur(s.aAlocar)).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(availableTint(s.aAlocar))
                .minimumScaleFactor(0.6).lineLimit(1)
            Spacer(minLength: 0)
            Text("Saldo hoje").font(.caption2).foregroundStyle(.secondary)
            Text(eur(s.balanceToday)).font(.subheadline.weight(.semibold).monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
            Badges(snap: s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Categorias (configurável)

struct CategoryEntity: AppEntity {
    let id: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Categoria"
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
    static let defaultQuery = CategoryQuery()
}

struct CategoryQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CategoryEntity] { identifiers.map { CategoryEntity(id: $0) } }
    func suggestedEntities() async throws -> [CategoryEntity] { Categories.all.map { CategoryEntity(id: $0) } }
}

struct CategoriesConfig: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Categorias"
    static let description = IntentDescription("Escolha as categorias. Sem escolha, aparecem as estouradas e as mais movimentadas do mês.")
    @Parameter(title: "Categorias") var categories: [CategoryEntity]?
}

struct CategoriesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MarleyEntry { MarleyEntry(date: .now, snap: .placeholder) }
    func snapshot(for configuration: CategoriesConfig, in context: Context) async -> MarleyEntry {
        MarleyEntry(date: .now, snap: Shared.snapshot() ?? (context.isPreview ? .placeholder : nil), chosen: configuration.categories?.map(\.id) ?? [])
    }
    func timeline(for configuration: CategoriesConfig, in context: Context) async -> Timeline<MarleyEntry> {
        let e = MarleyEntry(date: .now, snap: Shared.snapshot(), chosen: configuration.categories?.map(\.id) ?? [])
        return Timeline(entries: [e], policy: .after(.now.addingTimeInterval(3600)))
    }
}

struct CategoriesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "MarleyCategories", intent: CategoriesConfig.self, provider: CategoriesProvider()) { e in
            CategoriesView(entry: e).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Categorias")
        .description("Quanto ainda há disponível nas categorias que você escolher.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CategoriesView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MarleyEntry
    var body: some View {
        if let s = entry.snap {
            let count = family == .systemLarge ? 9 : family == .systemMedium ? 4 : 3
            VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
                HStack {
                    Text("Disponível").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Badges(snap: s)
                }
                ForEach(s.pick(entry.chosen, count: count), id: \.cat) { CategoryLineView(c: $0, compact: family == .systemSmall) }
                Spacer(minLength: 0)
            }
            .widgetURL(URL(string: "marley://budget"))
        } else {
            NotConfigured()
        }
    }
}

// MARK: Adicionar (tela bloqueada) e controle (Central de Controle / botão de Ação)

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MarleyQuickAdd", provider: SummaryProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus").font(.title2.weight(.semibold))
            }
            .widgetURL(URL(string: "marley://new"))
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Nova transação")
        .description("Um toque na tela bloqueada abre o Marley já na transação nova.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct NewTransactionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "MarleyNewTransaction") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "marley://new")!)) {
                Label("Nova transação", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Nova transação")
        .description("Abre o Marley já na transação nova.")
    }
}
