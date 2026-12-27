import SwiftUI

/// Your own order: drag a project within its group or into another, or a group by its name. The Mac's list follows.
struct ArrangeSheet: View {
    let connection: Connection
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        let rows = ArrangeRules.rows(connection.visibleTree)
        NavigationStack {
            List {
                ForEach(rows) { row in
                    line(row).moveDisabled(isFixed(row))
                }
                .onMove { from, to in if let i = from.first { move(rows, i, to) } }
            }
            .environment(\.editMode, .constant(.active))
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Arrange projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("The order was not changed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func isFixed(_ row: ArrangeRow) -> Bool { if case let .group(_, name) = row { name.isEmpty } else { false } }

    @ViewBuilder
    private func line(_ row: ArrangeRow) -> some View {
        switch row {
        case let .group(_, name):
            Text(name.isEmpty ? "Projects" : name).font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 36, alignment: .bottomLeading)
                .listRowBackground(Theme.panel)
                .accessibilityAddTraits(.isHeader)
        case let .project(ws):
            HStack(spacing: 10) {
                ProjectGlyph(connection: connection, workspace: ws)
                Text(ws.name).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
            }
            .frame(minHeight: 36)
            .listRowBackground(Theme.card)
        }
    }

    private func move(_ rows: [ArrangeRow], _ from: Int, _ to: Int) {
        guard let m = ArrangeRules.move(rows, from: from, to: to) else { return }
        connection.tree = ArrangeRules.apply(m, to: connection.tree)
        Task {
            do {
                switch m {
                case let .project(id, group, next): try await connection.moveProject(id, group: group, before: next)
                case let .group(id, next): try await connection.moveGroup(id, before: next)
                }
            } catch {
                self.error = error.localizedDescription
                // The Mac's own order again.
                await connection.refreshTree()
            }
        }
    }
}
