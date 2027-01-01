import SwiftUI

/// A technical question: first what it means, in the asking agent's plain words (`Ask.plainWords`), then ALWAYS the question
/// as it was written, whole: a yes never rests on the summary alone, and a long question explains first and asks last, so no
/// part of it is ever cut or folded (the sheet scrolls). The Mac's PlainQuestion.tsx. The summary is the agent's text and says
/// so; nothing in it is a link.
struct PlainQuestion: View {
    let plain: String
    let question: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("In plain words, by the agent").superFont(12).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: plain).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ask-plain")
            VStack(alignment: .leading, spacing: 2) {
                Text("The question itself").superFont(12).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: question).superFont(13).foregroundStyle(Theme.textPrimary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ask-original")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Theme.textSecondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 6)
        }
    }
}
