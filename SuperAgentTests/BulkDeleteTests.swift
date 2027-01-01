import Foundation
import Testing
@testable import SuperAgent

/// The delete confirmation on the phone (Protocol/BulkDelete.swift), against the frames the desktop repo owns.
struct BulkDeleteTests {
    private final class Marker {}
    private struct Frames: Decodable { var server: [ServerFrame] }

    private func events() throws -> [BulkDeleteEvent] {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "frames", withExtension: "json"))
        return try JSONDecoder().decode(Frames.self, from: Data(contentsOf: url)).server.compactMap {
            if case .bulkDelete(let e) = $0 { e } else { nil }
        }
    }

    private func ask(_ outcomes: [String], found: [(Int, String)]? = nil, filter: String = "closed") -> WireBulkAsk {
        WireBulkAsk(requestId: "r", workspaceId: "w", filter: filter,
                    items: outcomes.enumerated().map { i, o in WireBulkItem(chatId: "c\(i)", ticket: 100 + i, title: "Agent \(i)", outcome: o) },
                    missing: [], sorted: found?.map { WireBulkFound(chatId: "c\($0.0)", verdict: $0.1, words: "words", details: []) })
    }

    @Test func theMacsFramesInOrder() throws {
        let e = try events()
        #expect(e.count == 7)
        var s = BulkDeleteState()
        s.apply(e[0])
        #expect(s.asks.map(\.requestId) == ["bulk-1"])
        #expect(s.asks[0].by == "agent")
        #expect(s.hiddenIds == ["z"])
        #expect(s.note?.undo == "bulk-0-b" && s.note?.text == "Deleting Old landing…")
        s.apply(e[1])
        #expect(s.asks.count == 2)
        s.apply(e[2])
        #expect(BulkDecision(ask: s.asks[0]).checkingLine == "Checking 1 of 1…")
        s.apply(e[3])
        #expect(BulkDecision(ask: s.asks[0]).yes == ["b"])
        s.apply(e[4])
        #expect(s.asks.map(\.requestId) == ["bulk-2"])
        s.apply(e[5])
        #expect(s.hiddenIds == ["z", "a", "b"] && s.note?.undo == "bulk-1-b")
        s.apply(e[6])
        #expect(s.hiddenIds == ["z"] && s.note?.text == "Deleted 2 agents" && s.note?.undo == nil)
        // Connected again: the Mac's word replaces what was held.
        s.apply(.state(asks: [], undo: []))
        #expect(s.asks.isEmpty && s.hiddenIds.isEmpty)
    }

    @Test func aNewerMacsEventIsLeftAlone() throws {
        let f = try JSONDecoder().decode(ServerFrame.self, from: Data(#"{"t":"bulkDelete","event":{"type":"later","x":1}}"#.utf8))
        guard case .bulkDelete(.unknown) = f else { Issue.record("unknown"); return }
    }

    @Test func theAnswerCarriesOnlyWhatMayGo() {
        // go, two questions, one cleared, one kept by the check, one running.
        var d = BulkDecision(ask: ask(["go", "tick", "tick", "tick", "tick", "refuse"], found: [(1, "ask"), (2, "ask"), (3, "clear"), (4, "keep")]))
        #expect(d.title == "Delete 5 closed agents?")
        #expect(d.headline == "Cleared 2 agents. 2 need a quick yes/no; 2 stay for now.")
        // Left open counts as yes: its work was saved first.
        #expect(d.yes == ["c1", "c2", "c3"] && d.count == 4 && d.tally == "4 to delete · 2 stay")
        #expect(d.next?.chatId == "c1")
        d.answers["c1"] = false
        #expect(d.yes == ["c2", "c3"] && d.next?.chatId == "c2")
        d.answerAll(true)
        #expect(d.next == nil && d.answers["c1"] == false && d.button == "Delete 3 agents")
        #expect(d.said(d.ask.items[1]) == "You kept it." && d.said(d.ask.items[2]) == "Work saved. Deleted.")
    }

    @Test func nothingIsSaidToGoWhileItIsChecked() {
        let d = BulkDecision(ask: ask(["go", "tick"]))
        #expect(d.checking && d.yes.isEmpty && d.button == "Delete" && d.checkingLine == "Checking it…")
        #expect(!BulkDecision(ask: ask(["go"], filter: "numbers")).checking)
        #expect(BulkDecision(ask: ask(["go"])).title == "Delete Agent 0 (#100)?")
    }

    @Test func whoEndedItSaysWhetherItIsNews() {
        var s = BulkDeleteState()
        s.apply(.ask(ask(["go"])))
        s.answering("r")
        s.apply(.settled(requestId: "r", how: "cancelled"))
        #expect(s.asks.isEmpty && s.note == nil)
        s.apply(.ask(ask(["go"])))
        s.apply(.settled(requestId: "r", how: "cancelled"))
        #expect(s.note?.text == "Cancelled on another device. Nothing was deleted.")
        s.apply(.ask(ask(["go"])))
        s.apply(.settled(requestId: "r", how: "expired"))
        #expect(s.note?.text == "Nobody answered in time. Nothing was deleted.")
    }
}
