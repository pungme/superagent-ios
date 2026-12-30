import SwiftUI

/// "3 of 7 done" on an agent's card, with a thin bar (desktop's `card-todos-chip`): from the agent's own
/// to-do list (`agent_todos`), shown only when it keeps one.
struct AgentTodosChip: View {
    let progress: WireProgress

    var body: some View {
        if let words = progress.todoWords {
            let frac = CGFloat(progress.done ?? 0) / CGFloat(max(1, progress.total ?? 1))
            HStack(spacing: 6) {
                Capsule().fill(Theme.border).frame(width: 28, height: 3)
                    .overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: 28 * min(1, frac), height: 3)
                            .animation(AppMotion.animation(.change), value: frac) }
                Text(words).motionNumber(progress.done ?? 0).superFont(11.5).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Theme.border.opacity(0.45), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("agent-todos-chip")
        }
    }
}

/// The whole list in the opened agent: "3 of 7 done" on top, a tap opens the steps (done struck through,
/// the one in progress in the text colour).
struct AgentTodosList: View {
    let progress: WireProgress
    @State private var open = false

    var body: some View {
        if let words = progress.todoWords {
            VStack(alignment: .leading, spacing: 6) {
                Button { withAnimation(AppMotion.animation(.change)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(words).motionNumber(progress.done ?? 0).superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        if !open, let now = progress.items?.first(where: { $0.status == "in_progress" }) {
                            Text("· now: \(now.text)").superFont(12.5).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    // The whole row is the button: without this the gap between the words and the chevron took no
                    // tap, so a finger on the middle of the row (an iPad's wide sheet) did nothing.
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agent-todos-head")
                if open, let items = progress.items {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().strokeBorder(t.status == "in_progress" ? Theme.accent : Theme.textSecondary, lineWidth: 1.5)
                                    .background(Circle().fill(t.status == "pending" ? Color.clear : (t.status == "in_progress" ? Theme.accent : Theme.textSecondary)))
                                    .frame(width: 7, height: 7)
                                Text(t.text).superFont(12.5)
                                    .strikethrough(t.status == "completed")
                                    .foregroundStyle(t.status == "in_progress" ? Theme.textPrimary : Theme.textSecondary)
                            }
                        }
                    }
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("agent-todos-list")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
