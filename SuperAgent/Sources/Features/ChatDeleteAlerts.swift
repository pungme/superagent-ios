import SwiftUI

/// Deleting a conversation, from wherever it is listed: "Delete it?", and when it has changes that were not kept,
/// the Mac's question about them. Swiped, tapped or left alone, nothing goes without Keep or Throw away.
private struct ChatDeleteAlerts: ViewModifier {
    let connection: Connection
    @Binding var chat: WireChat?
    @Binding var error: String?
    @State private var asking: (chat: WireChat, question: ChangesQuestion)?
    @State private var notKept: String?

    func body(content: Content) -> some View {
        content
            .alert("Delete \"\(chat?.title ?? "New chat")\"?", isPresented: Binding(get: { chat != nil }, set: { if !$0 { chat = nil } })) {
                Button("Delete", role: .destructive) {
                    if let chat { delete(chat, .ask) }
                    chat = nil
                }
                Button("Cancel", role: .cancel) { chat = nil }
            } message: { Text("A conversation is work; this can't be undone.") }
            .alert(asking?.question.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
                if a.question.canKeep { Button("Keep") { delete(a.chat, .keep) } }
                Button("Throw away", role: .destructive) { delete(a.chat, .throwAway) }
                Button("Cancel", role: .cancel) {}
            } message: { a in Text(a.question.message) }
            .alert("The changes were not kept", isPresented: Binding(get: { notKept != nil }, set: { if !$0 { notKept = nil } })) {
                Button("OK") {}
            } message: { Text("\(notKept ?? "")\n\nThe chat is still here.") }
    }

    private func delete(_ chat: WireChat, _ answer: ChangesAnswer) {
        Task {
            // The alert just answered is still closing; one put up in that moment is dropped by iOS.
            async let closed: Void? = try? Task.sleep(for: .milliseconds(450))
            do {
                let outcome = try await connection.deleteChat(chatId: chat.id, changes: answer)
                _ = await closed
                switch outcome {
                case .deleted: Haptics.tap()
                case .question(let q): asking = (chat, q); Haptics.warning()
                case .notKept(let why): notKept = why; Haptics.warning()
                }
            } catch {
                _ = await closed
                let noAnswer = ["timeout", RpcError.dropped].contains((error as? RpcError)?.code)
                self.error = answer == .keep && noAnswer
                    ? "The Mac hasn't said yet whether it kept the changes. The chat goes from the list once they are kept; until then it stays."
                    : error.localizedDescription
                Haptics.warning()
            }
        }
    }
}

extension View {
    func chatDeleteAlerts(_ connection: Connection, chat: Binding<WireChat?>, error: Binding<String?>) -> some View {
        modifier(ChatDeleteAlerts(connection: connection, chat: chat, error: error))
    }
}
