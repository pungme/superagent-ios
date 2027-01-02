import Testing
import Foundation
@testable import SuperAgent

/// Who wins when the Mac's composer and this one hold different words.
@MainActor
struct DraftSyncTests {
    @Test func theMacsWordsAreTakenWhenNothingHereIsUnsent() {
        // Opened the chat with an empty field; the Mac has half a sentence.
        #expect(DraftSync.incoming("started on the Mac", local: "", synced: "") == .take("started on the Mac"))
        // Both held the same words; the Mac's moved on.
        #expect(DraftSync.incoming("one two", local: "one", synced: "one") == .take("one two"))
        // The message was sent from the Mac: the field here empties too.
        #expect(DraftSync.incoming("", local: "one two", synced: "one two") == .take(""))
    }

    @Test func wordsTypedHereThatTheMacHasNotHadAreKept() {
        // Mid-sentence, the Mac's older copy arrives.
        #expect(DraftSync.incoming("one", local: "one two th", synced: "one") == .keepAndPush)
        // Written offline, or before drafts were shared at all.
        #expect(DraftSync.incoming("", local: "typed on the train", synced: "") == .keepAndPush)
    }

    @Test func sayingTheSameThingIsNotAChange() {
        #expect(DraftSync.incoming("same", local: "same", synced: "older") == .agree)
        // Only spaces is an empty field, here as on the Mac.
        #expect(DraftSync.incoming("", local: "  \n", synced: "") == .agree)
    }

    @Test func theMacsDraftArrivesAndCountsEachTime() throws {
        let c = Connection(machine: PairedMachine(id: "drafts", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 1, count: 32),
                                                  token: "t", pairedAt: .now))
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(#"{"t":"draft","chatId":"c1","text":"hello"}"#.utf8))
        c._applyForTests(frame)
        #expect(c.remoteDrafts["c1"] == .init(text: "hello", n: 1))
        // The same words after a reconnect still register as news.
        c._applyForTests(frame)
        #expect(c.remoteDrafts["c1"] == .init(text: "hello", n: 2))
    }

    @Test func whatTheMacHoldsIsRememberedPerChat() {
        let chat = "draft-test-\(UUID().uuidString)"
        #expect(DraftSync.synced(chat) == "")
        DraftSync.setSynced("abc", chatID: chat)
        #expect(DraftSync.synced(chat) == "abc")
        DraftSync.setSynced("", chatID: chat)
        #expect(DraftSync.synced(chat) == "")
    }
}

/// A message says which device it came from.
@MainActor
struct MessageOriginTests {
    @Test func aMessageSentHereSaysThisDevice() {
        let id = MessageOrigin.newId()
        #expect(id.hasPrefix("Li-") || id.hasPrefix("Lp-"))
        #expect(MessageOrigin.label(forMessage: id) == "from \(thisDevice)")
    }

    @Test func aMessageFromAnotherDeviceNamesItsKind() {
        #expect(MessageOrigin.label(forMessage: "Lp-zzzz-5E2AF2D5") == "from iPad")
        #expect(MessageOrigin.label(forMessage: "Li-zzzz-5E2AF2D5") == "from iPhone")
    }

    /// Sent by a build from before ids said where they came from.
    @Test func anOlderMessageKeepsTheOldWording() {
        #expect(MessageOrigin.label(forMessage: "L-5E2AF2D5") == "from \(thisDevice)")
    }

    // A message whose file did not reach the Mac.
    private func back(_ words: String, sent: Double, files: [PickedFile] = []) -> SentBack {
        SentBack(sent: Date(timeIntervalSince1970: sent), words: words, files: files, notice: "")
    }

    @Test func wordsThatDidNotGoComeBackBeforeWhatWasWrittenSince() {
        func box(_ words: String, _ written: String) -> String {
            var there: [SentBack] = []
            return DraftSync.putBack([back(words, sent: 1)], into: written, there: &there)
        }
        #expect(box("look at this", "") == "look at this")
        #expect(box("look at this", " \n") == "look at this")
        #expect(box("look at this", "and th") == "look at this\n\nand th")
        // A file alone had no words.
        #expect(box("", "and th") == "and th")
    }

    @Test func twoThatDidNotGoComeBackAsTheyWereSent() {
        // One after the other, and the later one first.
        for order in [[1.0, 2], [2, 1]] {
            var there: [SentBack] = [], box = "three"
            for n in order { box = DraftSync.putBack([back(n == 1 ? "one" : "two", sent: n)], into: box, there: &there) }
            #expect(box == "one\n\ntwo\n\nthree")
        }
        // Both at once, the chat was closed.
        var there: [SentBack] = []
        #expect(DraftSync.putBack([back("two", sent: 2), back("one", sent: 1)], into: "", there: &there) == "one\n\ntwo")
    }

    @Test func wordsChangedSinceTheyCameBackAreLeftAsTheyAre() {
        var there: [SentBack] = []
        _ = DraftSync.putBack([back("one", sent: 1)], into: "", there: &there)
        #expect(DraftSync.putBack([back("two", sent: 2)], into: "one more", there: &there) == "two\n\none more")
    }

    // Send pressed again, and the link is still down.
    @Test func aFileThatFailsAgainComesBackOnce() {
        let file = PickedFile(name: "notes.txt", data: Data())
        var there: [SentBack] = []
        for n in [1.0, 2, 3] {
            let box = SentBack.files([back("look", sent: n, files: [file])], into: [], there: &there)
            #expect(box.map(\.name) == ["notes.txt"], "failure \(Int(n))")
        }
        #expect(there.count == 1, "the earlier ones are let go of")
    }

    @Test func filesComeBackAsTheyWereSentBeforeThoseAddedSince() {
        func file(_ n: String) -> PickedFile { PickedFile(name: n, data: Data()) }
        let (a, b, new) = (file("a"), file("b"), file("new"))
        var there: [SentBack] = []
        var box = SentBack.files([back("", sent: 1, files: [a])], into: [new], there: &there)
        box = SentBack.files([back("", sent: 2, files: [b])], into: box, there: &there)
        #expect(box.map(\.name) == ["a", "b", "new"])
        // Sent together and back again, and once more: each once, in the same order.
        for n in [3.0, 4] {
            box = SentBack.files([back("", sent: n, files: [a, b])], into: [new], there: &there)
            #expect(box.map(\.name) == ["a", "b", "new"])
        }
        // One that came back was removed: it does not return with the next.
        there = []
        box = SentBack.files([back("", sent: 1, files: [a])], into: [], there: &there)
        box = SentBack.files([back("", sent: 2, files: [b])], into: [], there: &there)
        #expect(box.map(\.name) == ["b"])
    }
}
