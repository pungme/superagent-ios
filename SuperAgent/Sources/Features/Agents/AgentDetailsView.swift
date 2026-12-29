import SwiftUI

/// What an agent did, as the Mac's opened card shows it: its last report whole, its last steps, what it was
/// told last, and the commits that are not on main.
struct AgentDetailsView: View {
    let connection: Connection
    let chatId: String
    /// Asked again when this changes (the agent wrote something).
    let stamp: Double
    @State private var details: WireAgentDetails?
    @State private var failed: String?
    @State private var toldOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let d = details {
                if d.isEmpty { quiet("Nothing yet.") }
                if let r = d.report {
                    section("Last report", age: r.at) {
                        MarkdownView(text: r.text).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if d.reportCut == true { quiet("The rest is too long to send here. Open the agent to read it.") }
                    }
                    .accessibilityIdentifier("agent-report")
                }
                if !d.steps.isEmpty {
                    section("Last steps") {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(d.steps.enumerated()), id: \.offset) { _, s in step(s) }
                        }
                        if d.background > 0 { quiet("\(d.background) still running in the background") }
                    }
                    .accessibilityIdentifier("agent-steps")
                }
                if !d.commits.isEmpty {
                    section("Not on main", count: d.unmerged) {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(d.commits, id: \.sha) { c in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(c.sha).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.textTertiary)
                                    Text(c.subject).superFont(13.5).foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 6)
                                    Text(AgentRow.age(c.at)).superFont(12).foregroundStyle(Theme.textTertiary).fixedSize()
                                }
                            }
                        }
                        if d.unmerged > d.commits.count { quiet("and \(d.unmerged - d.commits.count) older") }
                    }
                    .accessibilityIdentifier("agent-commits")
                }
                if let i = d.instruction {
                    section(i.notice == true ? "Superagent told it" : "What it was told last", age: i.at) {
                        Text(i.text).superFont(13.5).foregroundStyle(Theme.textSecondary)
                            .lineLimit(toldOpen ? nil : 4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if i.text.count > 180 {
                            Button(toldOpen ? "Show less" : "Show all") { toldOpen.toggle() }
                                .superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary).buttonStyle(.plain).frame(minHeight: 30)
                        }
                    }
                }
            } else if let failed {
                quiet(failed)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task(id: stamp) {
            do { let d = try await connection.agentDetails(chatId: chatId); if d != details { details = d }; failed = nil }
            catch { if details == nil, !Task.isCancelled { failed = "Could not load what it did: \(error.localizedDescription)" } }
        }
    }

    private func quiet(_ t: String) -> some View { Text(t).superFont(13).foregroundStyle(Theme.textTertiary) }

    private func section<C: View>(_ title: String, age: Double? = nil, count: Int? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).superFont(12, weight: .semibold).foregroundStyle(Theme.textSecondary)
                if let count { Text("\(count)").superFont(12).foregroundStyle(Theme.textTertiary) }
                Spacer(minLength: 0)
                if let age, age > 0 { Text(AgentRow.age(age)).superFont(12).foregroundStyle(Theme.textTertiary) }
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .accessibilityElement(children: .contain)
    }

    private func step(_ s: WireAgentDetails.Step) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Theme.textTertiary.opacity(0.7)).frame(width: 5, height: 5).offset(y: -2)
            (Text(s.tool.map { Self.toolName($0) + (s.text.isEmpty ? "" : "  ") } ?? "").foregroundStyle(Theme.textPrimary).fontWeight(.medium)
                + Text(s.text).foregroundStyle(Theme.textSecondary))
                .superFont(13).lineLimit(3).truncationMode(.tail)
        }
    }

    /// "mcp__cove-browser__browser_click" is a machine's name: "browser click".
    static func toolName(_ raw: String) -> String {
        guard raw.hasPrefix("mcp__") else { return raw }
        return (raw.components(separatedBy: "__").last ?? raw).replacingOccurrences(of: "_", with: " ")
    }
}
