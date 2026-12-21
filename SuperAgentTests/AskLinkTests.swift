import Foundation
import Testing
@testable import SuperAgent

/// One question wherever it shows (AskLink, the Mac's shared/ask-link.ts): what the phone does with
/// the Mac's views of Main's relayed copies.
struct AskLinkTests {
    /// Main's relayed copy from the 2026-11-30 screenshot (#123, answered on its card).
    static let relayed = "The merge questions are open:\n\n```ask\n{\"question\":\"#123 WD-231 Recommendation score badge: Merge advertiser PR #132 (Top pick box without the 'Why Top pick?' heading)? Merging to main deploys advertiser.wepush.com.\",\"multiple\":false,\"options\":[{\"label\":\"Yes, merge and deploy\",\"hint\":\"Front end only, one heading removed\"},{\"label\":\"Not yet\",\"hint\":\"Keep it on the branch preview\"}]}\n```"

    private func view(_ json: String) throws -> AskLink.View {
        try JSONDecoder().decode(AskLink.View.self, from: Data(json.utf8))
    }

    @Test func answeredOnTheCardMarksTheCopyWithTheMacsLine() throws {
        let e = WireEvent(chatId: "main", seq: 1962, ts: 1_796_078_151_256, data: .assistant(id: "a1", text: Self.relayed))
        let asks = AskLink.asks(in: [e])
        #expect(asks.count == 1)
        #expect(asks[0].at == 1_796_078_151_256)
        let v = try view(#"{"state":"answered","choice":["Yes, merge and deploy"],"via":"card","agent":{"chatId":"w","ticket":123,"title":"WD-231 Recommendation score badge"}}"#)
        let m = AskLink.merge(asks, [v])
        #expect(m.answers["a1"]?[0] == ["Yes, merge and deploy"])
        #expect(m.notes["a1"]?[0] == "You chose: Yes, merge and deploy on its card")
    }

    @Test func openCopiesStayOpenAndGoneOnesSettleWithoutAPick() throws {
        let e = WireEvent(chatId: "main", seq: 1, ts: 1, data: .assistant(id: "a1", text: Self.relayed + "\n\n" + Self.relayed))
        let asks = AskLink.asks(in: [e])
        let open = try view(#"{"state":"open"}"#)
        let gone = try view(#"{"state":"gone","agent":{"chatId":"w","ticket":145,"title":"Android"}}"#)
        let m = AskLink.merge(asks, [open, gone])
        #expect(m.answers["a1"]?[0] == nil)
        #expect(m.answers["a1"]?[1] == [])
        #expect(m.notes["a1"]?[1] == "No longer open: #145 moved on")
    }

    /// 2026-12-21, #590: the Mac said "No longer open: #590 moved on" while #590 still asked. The
    /// phone keeps asking about such a copy, and the Mac's next "open" makes it clickable again.
    @Test func aGoneCopyIsAskedAgainAndReopens() throws {
        let e = WireEvent(chatId: "main", seq: 1, ts: 1, data: .assistant(id: "a1", text: Self.relayed))
        let asks = AskLink.asks(in: [e])
        let gone = try view(#"{"state":"gone","agent":{"chatId":"w","ticket":590,"title":"Landing"}}"#)
        let first = AskLink.merge(asks, [gone])
        #expect(first.notes["a1"]?[0] == "No longer open: #590 moved on")
        #expect(AskLink.stillAsking(asks, local: [:], mac: first.answers))
        let again = AskLink.merge(asks, [try view(#"{"state":"open","agent":{"chatId":"w","ticket":590,"title":"Landing"}}"#)])
        #expect(again.answers["a1"]?[0] == nil)
        #expect(again.notes["a1"]?[0] == nil)
        // Picked (here or on the Mac): final, nothing more to ask.
        let picked = AskLink.merge(asks, [try view(#"{"state":"answered","choice":["Not yet"],"via":"card"}"#)])
        #expect(!AskLink.stillAsking(asks, local: [:], mac: picked.answers))
        #expect(!AskLink.stillAsking(asks, local: ["a1": [0: ["Not yet"]]], mac: [:]))
    }

    @Test func linesMatchTheMac() throws {
        #expect(try view(#"{"state":"answered","choice":["Not yet"],"via":"agent","agent":{"chatId":"w","ticket":123,"title":"x"}}"#).line == "You chose: Not yet, sent to #123")
        #expect(try view(#"{"state":"answered","choice":["iOS","Android"],"via":"phone"}"#).line == "You chose: iOS, Android on your phone")
        #expect(try view(#"{"state":"answered","choice":[],"agent":{"chatId":"w","ticket":143,"title":"x"}}"#).line == "Answered in #143's chat")
        #expect(try view(#"{"state":"aside"}"#).line == nil)
    }

    @Test func theRequestCarriesTheQuestionAndItsTime() {
        guard case let .ask(c) = AskBlock.split(Self.relayed)[1] else { Issue.record("no ask"); return }
        guard case let .object(o) = AskLink.request(chatId: "main", at: 5, choices: c),
              case let .object(spec)? = o["spec"], case let .array(opts)? = spec["options"] else {
            Issue.record("shape"); return
        }
        #expect(o["chatId"] == .string("main"))
        #expect(o["at"] == .number(5))
        #expect(opts.count == 2)
    }
}
