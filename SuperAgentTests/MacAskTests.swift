import Foundation
import Security
import Testing
@testable import SuperAgent

/// The Mac's own questions on the phone (Protocol/MacAsk.swift), as desktop shared/mac-asks.ts writes them.
struct MacAskTests {
    static let frame = #"{"t":"macAsks","asks":[{"id":"mac-1","kind":"clean-up","title":"Can any of these go?","text":"Tick what may go. Everything else stays.","items":[{"id":"cache:1","title":"Gradle cache","text":"Build files.\nlast changed 40 days ago","size":"5.6 GB"}],"pick":true,"buttons":[{"id":"go","label":"Delete selected","look":"danger","proof":true,"needsItems":true},{"id":"none","label":"Keep all","look":"plain"}],"somethingNewer":1}]}"#

    @Test func readsTheMacsFrame() throws {
        guard case .macAsks(let asks) = try JSONDecoder().decode(ServerFrame.self, from: Data(Self.frame.utf8)) else { Issue.record("not macAsks"); return }
        let ask = try #require(asks.first)
        #expect(ask.pick == true && ask.items?.first?.size == "5.6 GB")
        let go = ask.buttons[0]
        #expect(go.proof == true)
        #expect(!ask.ready(go, ticked: []))
        #expect(ask.ready(go, ticked: ["cache:1"]))
        #expect(ask.label(go, ticked: ["cache:1"]) == "Delete selected (1)")
        #expect(ask.ready(ask.buttons[1], ticked: []))
    }

    @Test func anEmptyListTakesThemAway() throws {
        guard case .macAsks(let asks) = try JSONDecoder().decode(ServerFrame.self, from: Data(#"{"t":"macAsks","asks":[]}"#.utf8)) else { Issue.record("not macAsks"); return }
        #expect(asks.isEmpty)
    }

    @Test func aReplyWithNothingIsDone() throws {
        #expect(try JSONDecoder().decode(MacAskReply.self, from: Data("{}".utf8)) == MacAskReply())
    }

    /// A locked device must not cost the key the Mac trusts: only "no such item" lets a new one be made.
    @Test func onlyAMissingKeyIsMissing() {
        #expect(ApprovalKey.kept(errSecItemNotFound, nil) == .none)
        #expect(ApprovalKey.kept(errSecSuccess, Data([1])) == .found(Data([1])))
        for s in [errSecInteractionNotAllowed, errSecNotAvailable, errSecAuthFailed, errSecMissingEntitlement] {
            #expect(ApprovalKey.kept(s, nil) == .failed)
        }
        #expect(ApprovalKey.kept(errSecSuccess, nil) == .failed)
    }
}
