import Testing
import Foundation
@testable import SuperAgent

/// The Conductor's sends to an agent carry `via: "conductor"` (Mac 27a4d686): drawn as its own bubble.
struct FromConductorTests {
    private func decode(_ json: String) throws -> WireEventData {
        try JSONDecoder().decode(WireEventData.self, from: Data(json.utf8))
    }

    @Test func aConductorSendIsMarked() throws {
        let d = try decode(#"{"kind":"user","id":"u1","text":"Fix the header","from":"desktop","via":"conductor"}"#)
        guard case let .user(_, text, _, from, _) = d else { Issue.record("not a user message"); return }
        #expect(from == .conductor)
        #expect(text == "Fix the header")
    }

    @Test func thePersonsOwnAndOldMessagesStayAsTheyWere() throws {
        guard case let .user(_, _, _, a, _) = try decode(#"{"kind":"user","id":"u1","text":"typed","from":"ios"}"#),
              case let .user(_, _, _, b, _) = try decode(#"{"kind":"user","id":"u2","text":"typed","from":"desktop"}"#)
        else { Issue.record("not user messages"); return }
        #expect(a == .ios)
        #expect(b == .desktop)
    }

    @Test func theMarkSurvivesASavedTranscript() throws {
        let d = WireEventData.user(id: "u1", text: "brief", images: [], from: .conductor, replyTo: nil)
        let json = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
        #expect(json.contains(#""via":"conductor""#))
        #expect(json.contains(#""from":"desktop""#))
        guard case let .user(_, _, _, from, _) = try decode(json) else { Issue.record("not a user message"); return }
        #expect(from == .conductor)
    }
}
