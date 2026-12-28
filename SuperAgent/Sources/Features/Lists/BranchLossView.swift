import SwiftUI

/// A branch with no chat of its own: what is on it, then add it to the project or delete it. Deleting says what is lost.
struct BranchLossView: View {
    let connection: Connection
    let workspaceId: String
    let branch: String
    var changed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var info: WireBranchLoss?
    @State private var error: String?
    @State private var asking = false
    @State private var busy = false

    var body: some View {
        List {
            if let b = info {
                Section {
                    // The Mac could not read it: no count is better than a wrong one.
                    if b.unknown != true { fact("arrow.triangle.branch", b.commits == 0 ? "Everything on it is in \(b.base ?? "the project")" : "\(ListsWords.count(b.commits, "commit")) not in \(b.base ?? "another branch")") }
                    ForEach(Array((b.unknown == true ? [] : b.subjects).enumerated()), id: \.offset) { _, s in
                        Text(s).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(2).padding(.leading, 32).listRowBackground(Theme.card)
                    }
                    if b.unsaved > 0, b.unknown != true { fact("doc.badge.ellipsis", "\(ListsWords.count(b.unsaved, "file")) in its folder never committed") }
                    if let why = b.refused { fact("lock", why) }
                }
            } else if error == nil {
                HStack(spacing: 10) { ProgressView(); Text("Reading the branch…").superFont(14).foregroundStyle(Theme.textSecondary) }.listRowBackground(Color.clear)
            }
            if let error {
                Text(error).superFont(14).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true).listRowBackground(Theme.card)
                    .accessibilityIdentifier("branch-error")
            }
            if let b = info, b.refused == nil || b.canMerge == true {
                Section {
                    if b.canMerge == true, b.commits + b.unsaved > 0 {
                        Button { run { try await merge() } } label: {
                            Label("Merge into \(b.base ?? "the project")", systemImage: "arrow.triangle.merge").foregroundStyle(Theme.textPrimary)
                        }
                    }
                    if b.refused == nil {
                        Button(role: .destructive) { asking = true } label: { Label("Delete branch…", systemImage: "trash").foregroundStyle(Theme.danger) }
                            .accessibilityIdentifier("branch-delete")
                    }
                }
                .superFont(15, weight: .medium)
                .listRowBackground(Theme.card)
                .disabled(busy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle(branch)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await load() }
        .alert("Delete \(branch)?", isPresented: $asking) {
            Button("Delete", role: .destructive) { run { try await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: { if let b = info { Text(ListsWords.deleteBranch(b)) } }
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).superFont(14).foregroundStyle(Theme.textSecondary).frame(width: 22)
            Text(text).superFont(15).foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }

    private func load() async {
        do { info = try await connection.branchLoss(workspaceId, branch) } catch { self.error = error.localizedDescription }
    }

    private func run(_ work: @escaping () async throws -> String?) {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                if let why = try await work() { error = why; Haptics.warning(); await load() } else { Haptics.success(); changed(); dismiss() }
            } catch { self.error = error.localizedDescription; Haptics.warning() }
        }
    }

    private func merge() async throws -> String? {
        let r = try await connection.mergeBranch(workspaceId, branch, into: info?.base)
        return r.kept || r.nothing == true ? nil : r.why ?? "The Mac did not merge it."
    }

    private func delete() async throws -> String? {
        let r = try await connection.deleteBranch(workspaceId, branch, rev: info?.rev ?? "")
        return r.thrown ? nil : r.why ?? "The Mac did not delete it."
    }
}
