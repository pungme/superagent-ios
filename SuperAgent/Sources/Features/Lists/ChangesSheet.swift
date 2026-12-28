import SwiftUI

/// What a chat changed in its own copy of the project, and what to do with it: keep it in the project, or throw it away.
/// The chat stays either way. Nothing goes without being asked, and a clash is explained, never forced.
struct ChangesSheet: View {
    let connection: Connection
    let chatId: String
    let open: (WireChat) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var changes: WireChatChanges?
    @State private var problem: String?
    @State private var clash: WireKeepResult?
    @State private var done: String?
    @State private var busy: String?
    @State private var asking = false

    private var chat: WireChat? { connection.chats.first { $0.id == chatId } }
    private var base: String { changes?.base ?? "the project" }

    var body: some View {
        NavigationStack {
            List {
                if let clash { clashSection(clash) } else if let problem { notice("That didn’t work", problem, icon: "exclamationmark.triangle") }
                if let done { notice(done, "The chat goes on from the project as it is now.", icon: "checkmark.circle") }
                if let c = changes {
                    if c.state == "unknown" {
                        notice("The Mac can’t tell what is new here", c.why ?? "Its folder could not be read.", icon: "questionmark.circle")
                    } else if c.state == "none" {
                        if done == nil { notice("No changes", "Everything in this chat’s copy is already in \(base).", icon: "checkmark.circle") }
                    } else {
                        files(c)
                    }
                } else if problem == nil {
                    HStack(spacing: 10) { ProgressView(); Text("Comparing with the project…").superFont(14).foregroundStyle(Theme.textSecondary) }
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .safeAreaInset(edge: .bottom) { if let c = changes, c.state == "changes" { foot(c) } }
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { PanelTitle(title: "Changes", subtitle: chat?.displayTitle ?? "") }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .refreshable { await load() }
            // Again when its agent stops: what is there is final then.
            .task(id: chat?.live) { await load() }
            .alert("Throw these changes away?", isPresented: $asking) {
                Button("Throw away", role: .destructive) { throwAway() }
                Button("Cancel", role: .cancel) {}
            } message: { if let c = changes { Text(ListsWords.throwAway(c)) } }
        }
        .interactiveDismissDisabled(busy != nil)
    }

    @ViewBuilder
    private func files(_ c: WireChatChanges) -> some View {
        Section {
            ForEach(c.files) { f in
                HStack(spacing: 10) {
                    Image(systemName: f.how == "added" ? "plus" : f.how == "deleted" ? "minus" : "pencil")
                        .superFont(12, weight: .semibold)
                        .foregroundStyle(f.how == "deleted" ? Theme.danger : Theme.textSecondary).frame(width: 18)
                    Text(f.path).superFont(14).foregroundStyle(Theme.textPrimary).strikethrough(f.how == "deleted")
                        .lineLimit(2).truncationMode(.middle)
                }
                .frame(minHeight: 30)
                .listRowBackground(Theme.card)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(f.path), \(f.how)")
            }
            if c.total > c.files.count {
                Text("and \(c.total - c.files.count) more").superFont(13).foregroundStyle(Theme.textTertiary).listRowBackground(Theme.card)
            }
        } header: {
            Text(ListsWords.size(c) + " not in \(base)").superFont(13).foregroundStyle(Theme.textSecondary).textCase(nil)
                .accessibilityIdentifier("changes-size")
        }
    }

    private func notice(_ title: String, _ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).superFont(16).foregroundStyle(Theme.textSecondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Text(text).superFont(14).foregroundStyle(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .listRowBackground(Theme.card)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func clashSection(_ r: WireKeepResult) -> some View {
        Section {
            notice(r.repo.map { "Not kept: a clash in \($0)" } ?? "Not kept: a clash", r.why ?? "The same lines were changed in the project.", icon: "arrow.triangle.merge")
            Button {
                connection.sendMessage(chatId: chatId, text: ListsWords.sortOut(repo: r.repo))
                dismiss()
                if let chat { open(chat) }
            } label: {
                Label("Ask the agent to sort it out", systemImage: "paperplane").superFont(15, weight: .semibold)
                    .foregroundStyle(Theme.textPrimary).frame(minHeight: 40)
            }
            .listRowBackground(Theme.card)
            .accessibilityIdentifier("changes-sort-out")
        }
    }

    private func foot(_ c: WireChatChanges) -> some View {
        let working = c.working == true || chat?.live == true
        return VStack(spacing: 10) {
            Text(working ? "The agent is working. You can keep or throw away once it is done."
                 : "Keep adds them to \(base) as one commit. The chat stays.")
                .superFont(13).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(role: .destructive) { asking = true } label: {
                    Text(busy == "throw" ? "Throwing away…" : "Throw away…").superFont(16, weight: .medium).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, minHeight: 48).background(Theme.hover, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("changes-throw")
                Button { keep() } label: {
                    Text(busy == "keep" ? "Keeping…" : "Keep").superFont(16, weight: .semibold).foregroundStyle(Theme.accentFg)
                        .frame(maxWidth: .infinity, minHeight: 48).background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("changes-keep")
            }
            .buttonStyle(.plain)
            .disabled(working || busy != nil || connection.state != .connected)
            .opacity(working || connection.state != .connected ? 0.45 : 1)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Theme.panel)
    }

    /// `said`: what an action just answered, still to be read after looking again.
    private func load(said: String? = nil) async {
        do { changes = try await connection.chatChanges(chatId); problem = said }
        catch { if !Task.isCancelled { problem = said ?? error.localizedDescription } }
    }

    private func keep() {
        busy = "keep"; problem = nil; clash = nil; done = nil
        Task {
            defer { busy = nil }
            do {
                let r = try await connection.keepChanges(chatId)
                var why: String?
                if r.kept || r.nothing == true {
                    done = r.nothing == true ? "Already in \(base)" : "Kept in \(r.repos.map { $0.joined(separator: ", ") } ?? base)"
                    Haptics.success()
                } else {
                    if r.clash == true { clash = r } else { why = r.why ?? "The Mac did not keep them." }
                    Haptics.warning()
                }
                await load(said: why)
            } catch { problem = late(error, "kept") }
        }
    }

    private func throwAway() {
        guard let rev = changes?.rev else { return }
        busy = "throw"; problem = nil; clash = nil; done = nil
        Task {
            defer { busy = nil }
            do {
                let r = try await connection.throwChanges(chatId, rev: rev)
                if r.thrown { done = "Thrown away"; Haptics.success() } else { Haptics.warning() }
                await load(said: r.thrown ? nil : r.why ?? "The Mac did not throw them away.")
            } catch { problem = late(error, "thrown away") }
        }
    }

    private func late(_ error: Error, _ what: String) -> String {
        ["timeout", RpcError.dropped].contains((error as? RpcError)?.code)
            ? "The Mac hasn’t said yet whether they were \(what). Pull down to look again." : error.localizedDescription
    }
}
