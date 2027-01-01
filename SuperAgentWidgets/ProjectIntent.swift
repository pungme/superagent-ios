import AppIntents
import WidgetKit

struct SummaryProject: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = SummaryProjectQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}
struct SummaryProjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SummaryProject] {
        // A project whose name was dropped with age stays chosen. Without this the widget would
        // fall back to all projects.
        let known = Dictionary(try await suggestedEntities().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.map { known[$0] ?? SummaryProject(id: $0, name: "Project") }
    }
    func suggestedEntities() async throws -> [SummaryProject] {
        CompanionSummaryStore.load().machines.flatMap { m in
            m.projects.map { SummaryProject(id: SummaryPresentation.key(m.id, $0.id), name: $0.name) }
        }
    }
}
struct AgentsIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Agents"
    static let description = IntentDescription("Choose a project, or leave empty for all projects.")
    @Parameter(title: "Project") var project: SummaryProject?
}
