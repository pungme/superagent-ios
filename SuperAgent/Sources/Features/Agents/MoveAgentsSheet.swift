import SwiftUI

/// Every agent stuck on a used-up account goes to another one at once, and carries on where it stopped.
struct MoveAgentsSheet: View {
    let connection: Connection
    let workspaceId: String
    /// The ones that are stuck now.
    let stuck: [WireConductorSession]
    var changed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var busy: String?
    @State private var result: String?

    /// The accounts of the agents that are stuck: a Codex agent cannot run on a Claude account.
    private var choices: [WireAccount] {
        guard let all = connection.accounts[""] else { return [] }
        let kinds = Set(stuck.map { s in connection.chats.first { $0.id == s.chatId }?.provider ?? "claude" })
        return ["claude", "codex", "antigravity"].filter { kinds.isEmpty || kinds.contains($0) }.flatMap { all.accounts(for: $0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let result {
                    Section { Text(result).superFont(15).foregroundStyle(Theme.textPrimary).accessibilityIdentifier("move-result") }
                }
                if stuck.isEmpty, result == nil {
                    Text("No agent here is on a used-up account.").superFont(14).foregroundStyle(Theme.textSecondary)
                }
                if !stuck.isEmpty {
                    Section(stuck.count == 1 ? "1 agent is stuck" : "\(stuck.count) agents are stuck") {
                        ForEach(stuck) { s in
                            HStack(spacing: 8) {
                                AgentTile(topic: s.topic, size: 22)
                                Text(s.titleWithoutKey).superFont(14).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(s.ref ?? "").superFont(12).foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                }
                if !stuck.isEmpty {
                    Section("Move them to") {
                        Button { move("best") } label: {
                            line("The account with the most room", "Superagent picks it for each agent", id: "best")
                        }
                        .accessibilityIdentifier("move-best")
                        ForEach(choices) { a in
                            Button { move(a.id) } label: { line(a.shortName, AccountWords.room(a), id: a.id) }
                                .disabled(a.isBlocked() || a.needsAuth != nil)
                                .accessibilityIdentifier("move-\(a.id)")
                        }
                    }
                    .disabled(busy != nil)
                }
            }
            .navigationTitle("Used-up account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await connection.loadAccounts() }
    }

    private func line(_ title: String, _ sub: String, id: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).superFont(15, weight: .medium)
                Text(sub).superFont(12.5).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if busy == id { ProgressView() }
        }
        .contentShape(Rectangle())
    }

    private func move(_ to: String) {
        busy = to
        Haptics.tap()
        Task {
            do { result = try await connection.moveAgents(workspaceId: workspaceId, to: to).words; Haptics.success() }
            catch { result = error.localizedDescription }
            busy = nil
            changed()
        }
    }
}

enum AccountWords {
    /// "41% used", "Used up until 18:40", "Signed out": what decides whether an agent can go there.
    static func room(_ a: WireAccount, now: Date = .now) -> String {
        if a.needsAuth != nil { return "Signed out on the Mac" }
        if a.isBlocked(now: now) {
            let reset = a.limitedUntil.flatMap { $0 / 1000 > now.timeIntervalSince1970 ? $0 : nil } ?? a.fullestWindow(now: now)?.resetsAt
            return reset.map { "Used up until \(usageResetLabel($0))" } ?? "Used up"
        }
        return a.fullest(now: now).map { "\($0)% used" } ?? "Usage not known yet"
    }
}

/// "Account" on an agent's menu: what it could run on, a check on the one it is on.
struct AgentAccountMenu: View {
    let connection: Connection
    let session: WireConductorSession
    let pick: (String) -> Void

    private var choices: [WireAccount] {
        connection.accounts[""]?.accounts(for: connection.chats.first { $0.id == session.chatId }?.provider ?? "claude") ?? []
    }

    var body: some View {
        if connection.agentsLevel >= 1, choices.count > 1 {
            Menu {
                ForEach(choices) { a in
                    Toggle(isOn: Binding(get: { a.id == session.accountId }, set: { if $0 { pick(a.id) } })) {
                        Text(a.shortName)
                        Text(AccountWords.room(a))
                    }
                    .disabled(a.id != session.accountId && (a.isBlocked() || a.needsAuth != nil))
                }
            } label: { Label("Account", systemImage: "person.crop.circle") }
        }
    }
}
