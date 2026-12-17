import XCTest
@testable import SuperAgent

/// The phone's own dictation tidy (Apple's model): the same prompt and checks as the Mac's
/// shared/dictation-cleanup.ts.
final class DictationTidyTests: XCTestCase {
    func testPromptCarriesVocabularyConversationAndTranscript() {
        let p = DictationTidy.prompt(raw: "um fix super urgent", words: ["Superagent", "Superagent", " "],
                                     before: "Hi", context: "you: hello")
        XCTAssertTrue(p.contains("<vocabulary>\nSuperagent\n</vocabulary>"))
        XCTAssertTrue(p.contains("<conversation>\nyou: hello\n</conversation>"))
        XCTAssertTrue(p.contains("<already_typed>\nHi\n</already_typed>"))
        XCTAssertTrue(p.hasSuffix("<transcript>\num fix super urgent\n</transcript>"))
    }

    func testTakesARewriteAndRefusesAnAnswer() {
        XCTAssertEqual(DictationTidy.cleaned(raw: "um fix the uh header", answer: "Fix the header."), "Fix the header.")
        XCTAssertEqual(DictationTidy.cleaned(raw: "fix it", answer: "\"Fix it.\""), "Fix it.")
        XCTAssertEqual(DictationTidy.cleaned(raw: "um uh", answer: ""), "")
        XCTAssertNil(DictationTidy.cleaned(raw: "what is the plan for the header and the footer today",
                                           answer: ""))
        let essay = Array(repeating: "word", count: 40).joined(separator: " ")
        XCTAssertNil(DictationTidy.cleaned(raw: "what is the plan", answer: essay))
    }

    /// Without the entitlement the PCC model is never touched (iOS would end the app).
    @MainActor
    func testPCCStaysOffWithoutTheEntitlement() {
        XCTAssertFalse(PhoneModel.entitled)
        XCTAssertEqual(PhoneModel.shared.pccState, "notEntitled")
    }

    @MainActor
    func testPhoneModelAnswersOrSaysWhyNot() async {
        let m = PhoneModel.shared
        // The simulator has no Apple Intelligence: then there is simply no answer.
        guard m.onDeviceAvailable else {
            let a = await m.respond("hi", instructions: "Answer in one word.", preferPCC: true)
            XCTAssertNil(a)
            return
        }
        let a = await m.respond("Say hello in one word.", instructions: "Answer in one word.", preferPCC: true)
        XCTAssertNotNil(a)
        if a?.route == .onDevice { XCTAssertNotNil(a?.fallback) }
    }
}
