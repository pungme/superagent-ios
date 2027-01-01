import Foundation

/// Messages sent while a pasted picture of theirs is still on its way, each as it was at the send.
///
/// The words leave the box then, and what is typed next is the next message. A message goes once all its pictures are
/// here, in the order the messages were sent. If a picture never comes, its message and the ones after it go back to
/// the box: nothing is sent without its picture, and no words are lost.
struct WaitingSends {
    struct Message: Identifiable {
        let id = UUID()
        /// The conversation it was sent in, and the only one it may go to.
        var chatID: String
        var text: String
        var attachments: [Attachment] = []
        var files: [PickedFile] = []
        var agents: [AgentChips.Chip] = []
        var quote: ReplyQuote?
        /// The pictures still on their way to it.
        fileprivate(set) var pictures: Set<UUID> = []
        fileprivate(set) var failed = false

        init(chatID: String, text: String, attachments: [Attachment] = [], files: [PickedFile] = [],
             agents: [AgentChips.Chip] = [], quote: ReplyQuote? = nil) {
            (self.chatID, self.text, self.attachments) = (chatID, text, attachments)
            (self.files, self.agents, self.quote) = (files, agents, quote)
        }
    }

    /// Pictures on their way that no message has taken yet: they belong to what is in the box.
    private(set) var inBox: [UUID] = []
    private(set) var messages: [Message] = []

    /// A send now has to wait: for its own picture, or for the message before it.
    var mustWait: Bool { !inBox.isEmpty || !messages.isEmpty }
    /// Something can be taken with `takeDue`.
    var isDue: Bool { messages.first?.pictures.isEmpty == true || messages.contains(where: \.failed) }

    mutating func started(_ picture: UUID) { inBox.append(picture) }

    mutating func hold(_ message: Message) {
        var message = message
        message.pictures = Set(inBox)
        inBox = []
        messages.append(message)
    }

    enum Arrival { case box, message, unknown }

    /// `picture` is here, or (nil) will not come. `.box`: it belongs to what is in the box, and is the caller's to add.
    mutating func arrived(_ picture: UUID, _ attachment: Attachment?) -> Arrival {
        if let at = inBox.firstIndex(of: picture) {
            inBox.remove(at: at)
            return .box
        }
        guard let at = messages.firstIndex(where: { $0.pictures.contains(picture) }) else { return .unknown }
        messages[at].pictures.remove(picture)
        if let attachment { messages[at].attachments.append(attachment) } else { messages[at].failed = true }
        return .message
    }

    /// The messages that can go now, and those that go back to the box. Each comes out once.
    mutating func takeDue() -> (go: [Message], back: [Message]) {
        let go = Array(messages.prefix { $0.pictures.isEmpty && !$0.failed })
        messages.removeFirst(go.count)
        guard let at = messages.firstIndex(where: \.failed) else { return (go, []) }
        return (go, takeBack(from: at))
    }

    /// Everything back to the box: the chat is left, or the person asked for it.
    mutating func takeBack() -> [Message] { takeBack(from: 0) }

    private mutating func takeBack(from at: Int) -> [Message] {
        let back = Array(messages[at...])
        messages.removeSubrange(at...)
        // What is still on its way to them comes to the box now.
        inBox = back.flatMap(\.pictures) + inBox
        return back
    }

    /// The box's words with those of `messages` before them, in the order they were written.
    static func words(_ messages: [Message], before draft: String) -> String {
        (messages.map(\.text) + [draft])
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }
}
