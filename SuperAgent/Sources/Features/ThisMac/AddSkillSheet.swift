import SwiftUI

/// Add a skill from a link: the Mac reads it, the person sees what it is, then it is written. Its files are only copied, never run.
struct AddSkillSheet: View {
    let connection: Connection
    let provider: String
    let workspace: WireWorkspace?
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var preview: WireSkillPreview?
    @State private var inProject = false
    @State private var working = false
    @State private var error: String?
    @State private var clash = false
    @FocusState private var typing: Bool

    private var project: Bool { inProject && preview?.canProject == true }
    private var clashes: [String] { preview?.skills.filter { project ? $0.exists.project : $0.exists.global }.map(\.name) ?? [] }
    private var trimmed: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://github.com/…", text: $link)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .submitLabel(.go).focused($typing).onSubmit(read)
                        .onChange(of: link) { preview = nil; error = nil }
                        .accessibilityIdentifier("skill-link")
                } header: { Text("Link") } footer: {
                    Text("A GitHub folder or repository, a .zip or .skill file, or a SKILL.md. A folder on the Mac is added there.")
                }
                .listRowBackground(Theme.card)
                if let p = preview {
                    Section(p.skills.count == 1 ? "This skill" : "\(p.skills.count) skills") {
                        ForEach(p.skills, id: \.name) { s in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("/" + s.name).font(.body.monospaced())
                                if !s.description.isEmpty { Text(s.description).font(.footnote).foregroundStyle(.secondary).lineLimit(4) }
                                if s.hasScripts {
                                    Label("Contains scripts an agent can run", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.needsYou)
                                }
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                    if p.canProject, let workspace {
                        Section {
                            Picker("For", selection: $inProject) {
                                Text("All projects").tag(false)
                                Text(workspace.name).tag(true)
                            }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) }.listRowBackground(Theme.card) }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Add a skill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() }
                    else if preview == nil { Button("Read link", action: read).disabled(trimmed.isEmpty) }
                    else { Button("Add") { if clashes.isEmpty { add("none") } else { clash = true } } }
                }
            }
            .confirmationDialog("\(clashes.joined(separator: ", ")) \(clashes.count == 1 ? "is" : "are") already there", isPresented: $clash, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { add("replace") }
                Button("Keep both") { add("keep-both") }
            } message: { Text("The one it replaces goes to the Mac's Trash.") }
            .onAppear { typing = true; inProject = workspace != nil }
        }
    }

    private func read() {
        guard !trimmed.isEmpty, !working else { return }
        run { preview = try await connection.prepareSkill(url: trimmed, provider: provider, workspaceId: workspace?.id); typing = false }
    }
    private func add(_ onConflict: String) {
        guard let p = preview else { return }
        run { try await connection.installSkill(token: p.token, project: project, onConflict: onConflict); Haptics.success(); done(); dismiss() }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task { defer { working = false }; do { try await work() } catch { self.error = error.plainWords } }
    }
}
