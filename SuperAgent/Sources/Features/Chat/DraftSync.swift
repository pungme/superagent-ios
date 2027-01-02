import Foundation

/// What is typed in a conversation and not sent, shared with the Mac.
///
/// The words live on this phone (so they are there offline and after the app
/// is closed) and the Mac keeps a copy that its own composer and any other
/// device read and write. Two strings per chat decide who wins when they
/// differ: what is in the field, and what the Mac was last known to hold. If
/// those two match, nothing here is unsent to the Mac, so the Mac's version is
/// taken. If they differ, something was typed here that the Mac has not had
/// yet (mid-sentence, or written offline): it stays, and is sent.
enum DraftSync {
    enum Outcome: Equatable {
        /// Both already say the same thing.
        case agree
        /// Show the Mac's text.
        case take(String)
        /// Keep what is here and send it to the Mac.
        case keepAndPush
    }

    /// A field holding only spaces or newlines is an empty one; the Mac
    /// stores it that way too.
    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
    }

    static func incoming(_ remote: String, local: String, synced: String) -> Outcome {
        let mine = normalized(local)
        if mine == remote { return .agree }
        if mine == synced { return .take(remote) }
        return .keepAndPush
    }

    /// The words of `new`, which did not go, back into the box: before anything written since, and behind those of
    /// messages sent earlier that came back before (`there`, as long as they still begin the box).
    static func putBack(_ new: [SentBack], into box: String, there: inout [SentBack]) -> String {
        func joined(_ list: [SentBack]) -> String { list.map(\.words).joined(separator: "\n\n") }
        let new = new.filter { !normalized($0.words).isEmpty }
        guard !new.isEmpty else { return box }
        let before = joined(there)
        var rest = box
        if !there.isEmpty, box == before || box.hasPrefix(before + "\n\n") { rest = String(box.dropFirst(before.count + 2)) } else { there = [] }
        there = SentBack.inOrder(there + new)
        return normalized(rest).isEmpty ? joined(there) : joined(there) + "\n\n" + rest
    }

    private static func syncedKey(_ chatID: String) -> String { "draftSynced:" + chatID }

    /// What the Mac holds for this chat, as far as this phone knows. Empty
    /// for a chat never synced — so a draft from before syncing existed reads
    /// as unsent and is kept.
    static func synced(_ chatID: String) -> String {
        UserDefaults.standard.string(forKey: syncedKey(chatID)) ?? ""
    }

    static func setSynced(_ text: String, chatID: String) {
        if text.isEmpty { UserDefaults.standard.removeObject(forKey: syncedKey(chatID)) }
        else { UserDefaults.standard.set(text, forKey: syncedKey(chatID)) }
    }
}

/// A message whose file did not reach the Mac, on its way back into the box.
struct SentBack: Equatable {
    let sent: Date
    let words: String
    let files: [PickedFile]
    let notice: String

    /// For the box's words alone, which need not hold on to the files.
    var withoutFiles: SentBack { SentBack(sent: sent, words: words, files: [], notice: notice) }

    static func inOrder(_ list: [SentBack]) -> [SentBack] { list.sorted { $0.sent < $1.sent } }

    /// The files in the box with those of `new` among them: as they were sent, before any added since.
    static func files(_ new: [SentBack], into box: [PickedFile], there: inout [SentBack]) -> [PickedFile] {
        // Sent again and back again: a file counts for the message it was last sent with.
        let again = Set(new.flatMap(\.files).map(\.id))
        there = inOrder(there.filter { !$0.files.contains { again.contains($0.id) } } + new)
        let old = Set(there.flatMap(\.files).map(\.id)), kept = Set(box.map(\.id))
        // One taken out of the box meanwhile stays out.
        return there.flatMap(\.files).filter { kept.contains($0.id) || again.contains($0.id) } + box.filter { !old.contains($0.id) }
    }
}
