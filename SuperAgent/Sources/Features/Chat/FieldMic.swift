import SwiftUI

/// The mic for a text field that is not a chat's composer (an agent's card, Today's Ask, the Share
/// note): the same Dictation as the composer — words appear while you speak, the Mac tidies them —
/// written into the field's text after what was already there. The Mac's `FieldMic`.
struct FieldMic: View {
    let connection: Connection
    @Binding var text: String
    var size: CGFloat = 30
    @State private var dictation = Dictation()
    /// What the field held when dictation started; the words go after it.
    @State private var base = ""

    var body: some View {
        Button {
            if dictation.polishing { dictation.skipPolish(); return }
            Task { if dictation.listening { dictation.stop() } else { await dictation.start() } }
        } label: {
            ZStack {
                if dictation.polishing || dictation.preparing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: dictation.listening ? "waveform.circle.fill" : "mic")
                        .font(.system(size: size * 0.55, weight: .medium))
                        .foregroundStyle(dictation.listening ? Theme.danger : Theme.textSecondary)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .accessibilityLabel(dictation.listening ? "Stop dictation" : dictation.polishing ? "Use the words as heard" : "Dictate")
        .accessibilityValue(dictation.preparing ? "preparing" : dictation.polishing ? "polishing" : dictation.listening ? "listening" : "idle")
        .accessibilityIdentifier("field-mic")
        .onAppear {
            let c = connection
            dictation.cleaner = { raw in
                let projects = c.tree.flatMap(\.workspaces).map(\.name)
                return await c.dictationCleanup(raw: raw, words: DictationWords.vocabulary(projects: projects, chats: []),
                                                before: "", context: "")
            }
        }
        .onDisappear { if dictation.listening { dictation.stop() } }
        .onChange(of: dictation.listening) { _, on in if on { base = text } }
        .onChange(of: dictation.transcript) { _, t in
            if !t.isEmpty { text = DictationWords.joined(base: base, dictated: t) }
        }
    }
}
