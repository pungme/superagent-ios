import SwiftUI

/// A technical question: first what it means, in the asking agent's plain words (`Ask.plainWords`), then ALWAYS the question
/// as it was written: a yes never rests on the summary alone. The Mac's PlainQuestion.tsx. Only a long one the Mac calls
/// harmless is cut, after three lines, with "Show all". The summary is the agent's text and says so; nothing in it is a link.
/// Opening and closing answers nothing.
struct PlainQuestion: View {
    let plain: PlainWords
    let question: String
    @State private var all = false
    @State private var whole: CGFloat = 0
    @State private var shown: CGFloat = 0
    private var cut: Bool { plain.mayCut && !all }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("In plain words, by the agent").superFont(12).foregroundStyle(Theme.textSecondary)
            Text(verbatim: plain.text).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ask-plain")
            VStack(alignment: .leading, spacing: 2) {
                Text("The question itself").superFont(12).foregroundStyle(Theme.textSecondary)
                words.lineLimit(cut ? 3 : nil)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shown = $0 }
                    .background(alignment: .top) {
                        // How tall it is uncut, at this very width and text size.
                        if plain.mayCut {
                            words.hidden().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { whole = $0 }.accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(question)
                    .accessibilityIdentifier("ask-original")
                if plain.mayCut, all || whole > shown + 1 {
                    Button { all.toggle() } label: {
                        Text(all ? "Show less" : "Show all").superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ask-plain-details")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Theme.textSecondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 6)
        }
    }

    private var words: some View {
        Text(verbatim: question).superFont(13).foregroundStyle(plain.mayCut ? Theme.textSecondary : Theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
