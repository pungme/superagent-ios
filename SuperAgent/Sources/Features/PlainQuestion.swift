import SwiftUI

/// A technical question: first what it means, in the asking agent's plain words (`Ask.plainWords`), then the question as it
/// was written, one tap away. The Mac's PlainQuestion.tsx. The summary is the agent's text and says so; nothing in it is a
/// link. Opening and closing answers nothing.
struct PlainQuestion: View {
    let plain: String
    let choices: AskChoices
    /// What lets something out or takes something away is read as it was written, without a tap.
    @State private var open: Bool

    init(plain: String, choices: AskChoices) {
        self.plain = plain
        self.choices = choices
        _open = State(initialValue: Decision.letsOut(choices))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("In plain words, by the agent").superFont(12).foregroundStyle(Theme.textSecondary)
            Text(verbatim: plain).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ask-plain")
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Text(open ? "Hide the original question" : "Show the original question").superFont(13, weight: .medium)
                    Image(systemName: open ? "chevron.up" : "chevron.down").superFont(10, weight: .semibold)
                }
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ask-plain-details")
            if open {
                Text(verbatim: choices.question).superFont(14).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Theme.textSecondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityIdentifier("ask-original")
            }
        }
    }
}
