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
        try await suggestedEntities().filter { identifiers.contains($0.id) }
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
