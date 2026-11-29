import SwiftUI

/// Opens the Agents list with one agent's row pulsed: what a receipt in Main does when tapped.
private struct OpenAgentKey: EnvironmentKey { static let defaultValue: @Sendable (String) -> Void = { _ in } }
extension EnvironmentValues {
    var openAgent: @Sendable (String) -> Void {
        get { self[OpenAgentKey.self] }
        set { self[OpenAgentKey.self] = newValue }
    }
}

/// How a session reads: its colour, its word, and where it sorts (needs you, working, the rest).
struct SessionLook {
    let tint: Color
    let word: String
    init(_ s: WireConductorSession) {
        tint = CD.color(s.group)
        word = s.group.label
    }
    /// The colour of a raw status, for a dot that just left it.
    static func tint(forStatus status: String) -> Color {
        switch status {
        case "needs-you": CD.needsYou
        case "working": CD.working
        default: CD.idle
        }
    }
    static func rank(_ s: WireConductorSession) -> Int { s.status == "needs-you" ? 0 : s.status == "working" ? 1 : 2 }
}

/// What Main has saved to remember, as the Mac's Main keeps it: decisions, data structures, plans.
/// Swipe an entry to make Main forget it.
struct ConductorMemorySheet: View {
    let connection: Connection
    let workspaceId: String
    @State private var entries: [WireMemoryEntry] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(e.key).superFont(14, weight: .semibold)
                            Text(e.kind).superFont(11, weight: .medium).foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.panel, in: Capsule())
                        }
                        Text(e.text).superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            Task { entries = (try? await connection.conductorMemory(workspaceId: workspaceId, forget: e.key)) ?? entries }
                        } label: { Label("Forget", systemImage: "trash") }
                    }
                }
                if loaded && entries.isEmpty {
                    Text("Nothing saved yet. Main keeps decisions, data structures and plans here as it learns them.")
                        .superFont(13).foregroundStyle(Theme.textSecondary)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Main's memory")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            entries = (try? await connection.conductorMemory(workspaceId: workspaceId)) ?? []
            loaded = true
        }
    }
}
