import Foundation
import Testing
@testable import SuperAgent

/// The ```ask block as the Mac reads it (shared/ask-block.ts, assistantSegments.ts).
struct AskBlockTests {
    /// The message from the user's screenshot (cove.db, Conductor Main, 30 Nov 2026), verbatim.
    static let real = "The design review's question above is still open, and it blocks beta.83:\n\n```ask\n{\"question\": \"#167 Design review for beta.83: Run the capture pass for the beta.83 review?\", \"multiple\": false, \"options\": [{\"label\": \"Yes, run it\", \"hint\": \"quiet e2e on a clone of the store copy, ~5–10 min\"}, {\"label\": \"Run it without deleting files\", \"hint\": \"keep the old PNGs\"}, {\"label\": \"Stop the review here\"}]}\n```"

    @Test func readsTheRealConductorQuestion() {
        let parts = AskBlock.split(Self.real)
        #expect(parts.count == 2)
        guard case let .ask(c) = parts[1] else { Issue.record("no ask"); return }
        #expect(c.question.hasPrefix("#167 Design review"))
        #expect(c.options.map(\.label) == ["Yes, run it", "Run it without deleting files", "Stop the review here"])
        #expect(c.options[0].hint == "quiet e2e on a clone of the store copy, ~5–10 min")
        #expect(!AskBlock.prose(parts).contains("```"))
    }

    @Test func everyBlockInOrder() {
        let text = "One?\n```ask\n{\"question\":\"A?\",\"options\":[{\"label\":\"a\"}]}\n```\nThen\n```ask\n{\"question\":\"B?\",\"multiple\":true,\"options\":[{\"label\":\"b1\"},{\"label\":\"b2\"}]}\n```"
        let parts = AskBlock.split(text)
        let asks = parts.compactMap { if case let .ask(c) = $0 { c } else { nil } }
        #expect(asks.map(\.question) == ["A?", "B?"])
        #expect(asks[1].multiple)
        #expect(AskBlock.prose(parts).split(whereSeparator: \.isWhitespace).joined(separator: " ") == "One? Then")
    }

    @Test func aBlockStillBeingWrittenIsAPlaceholderNeverJSON() {
        for cut in ["Pick one\n```ask", "Pick one\n```ask\n", "Pick one\n```ask\n{\"question\": \"#167 Design", "Pick one\n```ask\n{\"question\":\"x\",\"options\":[{\"label\":\"a\"}]}\n``"] {
            let parts = AskBlock.split(cut)
            #expect(parts.last == .pending, "\(cut)")
            #expect(AskBlock.prose(parts) == "Pick one", "\(cut)")
        }
    }

    @Test func aBrokenBlockIsNotShownAsJSON() {
        let parts = AskBlock.split("Hm\n```ask\n{\"question\": \"x\", options: nope}\n```\nafter")
        #expect(parts == [.text("Hm\n"), .unreadable, .text("\nafter")])
    }

    @Test func repairsAPayloadClosedEarly() {
        let c = AskBlock.parse("{\"question\":\"Q\",\"options\":[{\"label\":\"a\"},{\"label\":\"b\"}")
        #expect(c?.options.map(\.label) == ["a", "b"])
        #expect(AskBlock.parse("{\"question\":\"Q") == nil)
        #expect(AskBlock.parse("{\"options\":[]}") == nil)
    }

    @Test func extractChoicesStillGivesTheLastQuestion() {
        let (body, c) = MarkdownParser.extractChoices(Self.real)
        #expect(body == "The design review's question above is still open, and it blocks beta.83:")
        #expect(c?.options.count == 3)
    }

    // MARK: answered

    private func ev(_ seq: Int, _ d: WireEventData) -> WireEvent { WireEvent(chatId: "c", seq: seq, ts: Double(seq), data: d) }
    private func user(_ t: String, quote: String? = nil) -> WireEventData {
        .user(id: UUID().uuidString, text: t, images: [], from: .ios, replyTo: quote.map { ReplyQuote(role: .assistant, text: $0) })
    }

    /// 2026-12-01, WePush #109: asked A or B, then the person wrote two other messages (one quoting
    /// the agent). Neither is a pick: the question stays open in the agent's chat, and the Mac's view
    /// of the Conductor's copy (asks.views) is "open", so the phone shows the options there too.
    @Test func followUpsAndAQuotedQuestionLeaveItOpen() throws {
        let ask = "NEEDS YOU: pick the database plan.\n\n```ask\n{\"question\": \"Which database plan with every feature kept?\", \"options\": [{\"label\": \"A: 23 columns\"}, {\"label\": \"B: 27 columns\"}]}\n```"
        let events = [
            ev(1, .assistant(id: "a1", text: ask)),
            ev(2, user("will we spam advertiser with this or we bundle it")),
            ev(3, .assistant(id: "a2", text: "The mail's own text says \"only once until read\".")),
            ev(4, user("what are the 27 columns?", quote: "The creator login on Ingenia test works now.")),
        ]
        #expect(AskAnswers.build(events)["a1"] == nil)
        // The relayed copy, as the Mac now answers for it: open, so nothing is merged over it.
        let open = try JSONDecoder().decode(AskLink.View.self, from: Data(#"{"state":"open"}"#.utf8))
        let copy = WireEvent(chatId: "main", seq: 9, ts: 9, data: .assistant(id: "m1", text: ask))
        let merged = AskLink.merge(AskLink.asks(in: [copy]), [open])
        #expect(merged.answers.isEmpty)
        #expect(merged.notes.isEmpty)
    }

    @Test func aPickedOptionAnswersItsQuestion() {
        let m = AskAnswers.build([ev(1, .assistant(id: "a1", text: Self.real)), ev(2, user("Yes, run it"))])
        #expect(m["a1"]?[0] == ["Yes, run it"])
    }

    @Test func somethingElseSaidLeavesItOpen() {
        let m = AskAnswers.build([ev(1, .assistant(id: "a1", text: Self.real)), ev(2, user("what does it cost?"))])
        #expect(m["a1"] == nil)
    }

    @Test func aRepeatedQuestionIsAnsweredWithItsCopy() {
        let m = AskAnswers.build([
            ev(1, .assistant(id: "a1", text: Self.real)),
            ev(2, user("and the TestFlight builds?")),
            ev(3, .assistant(id: "a2", text: Self.real)),
            ev(4, user("Stop the review here"))
        ])
        #expect(m["a2"]?[0] == ["Stop the review here"])
        #expect(m["a1"]?[0] == ["Stop the review here"])
    }

    @Test func aLateAnswerFindsItsQuestionByTheQuote() {
        let ship = "```ask\n{\"question\":\"Ship it?\",\"options\":[{\"label\":\"Yes\"},{\"label\":\"No\"}]}\n```"
        let merge = "```ask\n{\"question\":\"Merge it?\",\"options\":[{\"label\":\"Yes\"},{\"label\":\"No\"}]}\n```"
        let m = AskAnswers.build([
            ev(1, .assistant(id: "a1", text: ship)), ev(2, user("hold on")),
            ev(3, .assistant(id: "a2", text: merge)),
            ev(4, user("No", quote: "Ship it?"))
        ])
        #expect(m["a1"]?[0] == ["No"])
        #expect(m["a2"] == nil)
    }

    @Test func severalPicksAnswerAMultipleQuestion() {
        let t = "```ask\n{\"question\":\"Which?\",\"multiple\":true,\"options\":[{\"label\":\"A\"},{\"label\":\"B\"},{\"label\":\"C\"}]}\n```"
        let m = AskAnswers.build([ev(1, .assistant(id: "a1", text: t)), ev(2, user("A, C"))])
        #expect(m["a1"]?[0] == ["A", "C"])
    }

    // MARK: Conductor: needs you only with something to click

    private func session(_ status: String, approval: Bool = false, ask: Bool = false) -> WireConductorSession {
        WireConductorSession(chatId: "x", title: "t", ticket: 1, summary: "", status: status, updatedAt: 0,
                             approval: approval ? .init(requestId: "r", preview: "Edit a.ts") : nil,
                             ask: ask ? .init(question: "Q?", multiple: false, options: [.init(label: "Yes", hint: nil)]) : nil)
    }

    @Test func needsYouOnlyWithARequest() {
        #expect(session("needs-you").normalized().status == "idle")
        #expect(session("needs-you", approval: true).normalized().status == "needs-you")
        #expect(session("idle", ask: true).normalized().status == "needs-you")
        #expect(session("closed", ask: true).normalized().status == "closed")
        #expect(session("working", ask: true).normalized().status == "working")
    }

    @Test func decodesTheMacsAsk() throws {
        let json = #"{"chatId":"c","title":"t","summary":"","status":"needs-you","updatedAt":1,"ask":{"question":"Q?","options":[{"label":"Yes","hint":"h"},{"label":"No"}],"fromText":true}}"#
        let s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        #expect(s.ask?.choices?.options.map(\.label) == ["Yes", "No"])
        #expect(s.ask?.choices?.fromText == true)
        #expect(s.normalized().status == "needs-you")
    }

    private final class Marker {}
    private func ask(_ o: [String: Any]) throws -> WireConductorSession.Ask {
        try JSONDecoder().decode(WireConductorSession.Ask.self, from: JSONSerialization.data(withJSONObject: o))
    }

    /// A technical question in plain words (2027-01-01): beside the question, cleaned here too; none from an older Mac.
    @Test func plainWordsStandBesideTheQuestion() throws {
        let q: [String: Any] = ["question": "Rebase `x`?", "options": [["label": "Yes"]]]
        func of(_ plain: String) throws -> String? { try ask(q.merging(["plain": plain]) { $1 }).plainWords?.text }
        #expect(try of("Two\n\nlines \u{202E}here\u{200B}.") == "Two lines here.")
        #expect(try ask(q.merging(["plain": "Words"]) { $1 }).choices == ask(q).choices)
        #expect(try ask(q).plainWords == nil)
        for none in [" ", "rebase `x`?", "\u{3164}", "\u{2800}\u{2800}", "…", "😀", "\u{301}"] { #expect(try of(none) == nil, "\(none.debugDescription)") }
        // The smear of accents, and the cut between whole characters.
        #expect(try of("a" + String(repeating: "\u{301}", count: 3000))?.unicodeScalars.count == 3)
        for n in 390...402 {
            for e in ["😀", "🇩🇪", "👍🏽", "e\u{301}"] {
                let t = try #require(try of(String(repeating: "a", count: n) + e + String(repeating: "b", count: 40)))
                #expect(t.utf16.count <= 400 && t.hasSuffix("…"))
                #expect(t.dropLast().allSatisfy { "ab".contains($0) || String($0) == e })
            }
        }
    }

    /// The question under the summary may be cut only on the Mac's word, and never where it lets something out.
    @Test func theQuestionIsCutOnlyOnTheMacsWord() throws {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "plain-questions", withExtension: "json"))
        let all = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [[String: Any]]])
        let risky = try #require(all["risky"]), calm = try #require(all["harmless"])
        #expect(risky.count > 20 && calm.count > 2)
        // As the Mac sends a risky one, and as an older Mac sends any: without a verdict.
        for q in risky + calm {
            #expect(try ask(q.merging(["plain": "Soft words."]) { $1 }).plainWords == PlainWords(text: "Soft words.", mayCut: false))
        }
        for q in calm { #expect(try ask(q.merging(["plain": "Soft words.", "harmless": true]) { $1 }).plainWords?.mayCut == true) }
        // Even then not where this phone itself reads a release, a merge or a deletion.
        let merge: [String: Any] = ["question": "Merge feat/x into main?", "options": [["label": "Yes"]], "plain": "Soft words.", "harmless": true]
        #expect(try ask(merge).plainWords?.mayCut == false)
    }

    /// A picture for each option, and how tall it is (2027-01-01): only when every option has one this phone can show.
    @Test func picturesStandWithTheirOptions() throws {
        func s(_ pictures: String) throws -> WireConductorSession {
            try JSONDecoder().decode(WireConductorSession.self, from: Data(#"{"chatId":"c","title":"t","summary":"","status":"needs-you","updatedAt":1,"askImages":[\#(pictures)]}"#.utf8))
        }
        let both = try s(#"{"src":"/m/b.png","option":1,"w":1206,"h":2622},{"src":"/m/a.png","option":0,"w":1440,"h":900},{"src":"/m/all.png"}"#)
        #expect(both.optionImages(2).mapValues(\.src) == [0: "/m/a.png", 1: "/m/b.png"])
        #expect(both.localAskImages.map(\.tall) == [true, false, false])
        #expect(both.optionImages(3).isEmpty)
        #expect(try s(#"{"src":"https://x.test/a.png","option":0},{"src":"/m/b.png","option":1}"#).optionImages(2).isEmpty)
        #expect(try s(#"{"src":"/m/a.png"},{"src":"/m/b.png"}"#).optionImages(2).isEmpty)
    }

    /// The pictures shown with a question (2026-12-01): only the asking message's, with alt text;
    /// web addresses are left to the Mac; an older Mac sends none.
    @Test func decodesTheQuestionsPictures() throws {
        let json = #"{"chatId":"c","title":"t","summary":"","status":"needs-you","updatedAt":1,"images":["/old/1.png","/old/2.png"],"ask":{"question":"Build it?","options":[{"label":"Yes"}]},"askImages":[{"src":"/m/before.png","alt":"Before"},{"src":"/m/after.png"},{"src":"https://x.test/a.png"}]}"#
        let s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        #expect(s.localAskImages.map(\.src) == ["/m/before.png", "/m/after.png"])
        #expect(s.localAskImages.first?.alt == "Before")
        let old = #"{"chatId":"c","title":"t","summary":"","status":"needs-you","updatedAt":1,"ask":{"question":"Q?","options":[{"label":"Yes"}]}}"#
        #expect(try JSONDecoder().decode(WireConductorSession.self, from: Data(old.utf8)).localAskImages.isEmpty)
    }
}
