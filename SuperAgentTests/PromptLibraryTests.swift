import Foundation
import Testing
@testable import SuperAgent

/// The Mac's prompt library on the phone: its rules for words, what the Mac's own code answers
/// (Fixtures/prompt-library.json, written by desktop companion/library-rpc.ts), and what happens to a
/// change when the Mac says no, says something newer, or says nothing.
@MainActor
@Suite struct PromptLibraryTests {
    final class Marker {}
    typealias P = WireLibraryPrompt

    static func p(_ id: String, _ text: String, name: String? = nil, cut: Bool? = nil, at: Double = 1) -> P {
        P(id: id, name: name ?? id, text: text, createdAt: 1, updatedAt: at, cut: cut)
    }

    /// A Mac that answers what it is told to, and keeps what it was asked.
    final class Mac {
        var asked: [(method: String, params: JSONValue)] = []
        var answers: [String: Result<String, RpcError>] = [:]
        var stored: PromptLibrary.Kept?
        /// Runs before an answer goes out.
        var meanwhile: (String) async -> Void = { _ in }
        @MainActor func library(_ kept: PromptLibrary.Kept? = nil) -> PromptLibrary {
            PromptLibrary(ask: { m, params in
                self.asked.append((m, params))
                await self.meanwhile(m)
                return Data(try (self.answers[m] ?? .failure(RpcError(code: "unavailable", message: "not connected"))).get().utf8)
            }, load: { kept }, store: { self.stored = $0 })
        }
    }

    static func fixture() throws -> [String: JSONValue] {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "prompt-library", withExtension: "json"))
        return try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
    }
    static func json(_ v: JSONValue?) throws -> String { String(decoding: try JSONEncoder().encode(#require(v)), as: UTF8.self) }

    // MARK: What the Mac sends

    @Test func readsWhatTheMacsOwnCodeAnswers() async throws {
        let f = try Self.fixture(), mac = Mac()
        mac.answers = ["prompts.list": .success(try Self.json(f["list"])), "prompts.get": .success(try Self.json(f["whole"]))]
        let lib = mac.library()
        await lib.refresh()
        #expect(lib.prompts.map(\.id) == ["long", "p1"])
        #expect(lib.prompts[1].blanks == ["[name]", "[company name]"], "the Mac left the one in code out")
        #expect(lib.prompts[0].isCut)
        let whole = try await lib.whole(lib.prompts[0])
        #expect(!whole.isCut && whole.blanks == ["[one]"])
        #expect(whole.text.utf16.count == lib.kept?.prompts[0].text.utf16.count)
        // The long one stays whole when the list comes again, and the next question names the version held.
        let rev = try #require(lib.kept?.rev)
        await lib.refresh()
        #expect(lib.prompts[0] == whole)
        #expect(mac.asked.last?.params == .object(["have": .string(rev)]))
        #expect(mac.stored == lib.kept)
        mac.answers["prompts.list"] = .success(try Self.json(f["same"]))
        await lib.refresh()
        #expect(lib.prompts.count == 2)

        func save(_ k: String) async throws -> PromptLibrary.Saved {
            mac.answers["prompts.save"] = .success(try Self.json(f[k]))
            return try await lib.save(id: "p1", base: 1_766_600_000_000, name: "Greeting", text: "Greet [name]")
        }
        guard case let .saved(p, false) = try await save("saved") else { Issue.record("saved"); return }
        #expect(p.name == "Greeting" && lib.prompts.contains(p))
        guard case .object(let sent) = mac.asked.last?.params else { return }
        #expect(sent["base"] == .number(1_766_600_000_000))
        #expect(try Self.json(sent["base"]) == "1766600000000", "a whole number, as the Mac compares it")
        guard case .saved(_, true) = try await save("existed") else { Issue.record("existed"); return }
        guard case .changedOnMac(let theirs) = try await save("conflict") else { Issue.record("conflict"); return }
        #expect(theirs.text == "Greet [name]")
        #expect(try await save("gone") == .goneOnMac)
        #expect(!lib.prompts.contains { $0.id == "p1" })
    }

    /// 2.1.37-beta.22 answers a method it does not have with these words.
    @Test func aMacFromBeforeTheLibrarySaysWhatToDo() async throws {
        let library = PromptLibrary(ask: { method, _ in throw RpcError(code: "bad-params", message: "unknown method \(method)") })
        await library.refresh()
        #expect(library.kept == nil)
        do {
            _ = try await library.save(id: nil, base: nil, name: "", text: "Kept words")
            Issue.record("saved")
        } catch { #expect(PromptLibrary.why(error) == PromptLibrary.noLibrary) }
    }

    @Test func anOlderMacSaysNothingOfItAndAnyMacIsUnderstood() throws {
        func info(_ s: String) throws -> WireMachine { try JSONDecoder().decode(WireMachine.self, from: Data(s.utf8)) }
        #expect(try info(#"{"name":"m","appVersion":"2.1.36","protocol":1,"conductor":14}"#).promptLibrary == nil)
        #expect(try info(#"{"name":"m","appVersion":"2.1.38","protocol":1,"conductor":14,"promptLibrary":1}"#).promptLibrary == 1)
        guard case .prompts("r2") = try JSONDecoder().decode(ServerFrame.self, from: Data(#"{"t":"prompts","rev":"r2"}"#.utf8))
        else { Issue.record("prompts"); return }
    }

    // MARK: Nothing written is lost

    @Test func aDeleteTheMacNeverHeardIsPutBackInItsPlace() async {
        let mac = Mac(), lib = mac.library(.init(rev: "r", total: 3, prompts: ["a", "b", "c"].map { Self.p($0, $0) }))
        lib.readKept()
        await #expect(throws: RpcError.self) { try await lib.remove(lib.prompts[1]) }
        #expect(lib.prompts.map(\.id) == ["a", "b", "c"])
        #expect(lib.deleted.isEmpty && lib.kept?.total == 3)
    }

    @Test func undoBringsBackEvenAfterTheMacForgot() async throws {
        let mac = Mac(), one = Self.p("a", "Words", name: "Mine")
        let lib = mac.library(.init(rev: "r", total: 1, prompts: [one]))
        lib.readKept()
        mac.answers["prompts.remove"] = .success("{}")
        try await lib.remove(one)
        #expect(lib.prompts.isEmpty && lib.deleted == [one])
        // Not reachable: still there to undo.
        await #expect(throws: RpcError.self) { try await lib.restoreLast() }
        #expect(lib.deleted == [one])
        // Restarted since: saved again from the words here.
        mac.answers["prompts.restore"] = .failure(RpcError(code: "gone", message: "no"))
        mac.answers["prompts.save"] = .success(#"{"prompt":{"id":"n","name":"Mine","text":"Words","createdAt":2,"updatedAt":2}}"#)
        try await lib.restoreLast()
        #expect(lib.prompts.map(\.name) == ["Mine"] && lib.deleted.isEmpty)
        #expect(mac.asked.last?.params == .object(["name": .string("Mine"), "text": .string("Words")]))
    }

    @Test func aListOnItsWayDoesNotBringADeletedOneBack() async throws {
        let mac = Mac(), a = Self.p("a", "A"), lib = mac.library(.init(rev: "r", total: 1, prompts: [a]))
        lib.readKept()
        mac.answers["prompts.remove"] = .success("{}")
        mac.answers["prompts.list"] = .success(#"{"rev":"r1","total":1,"prompts":[{"id":"a","name":"a","text":"A","createdAt":1,"updatedAt":1}]}"#)
        mac.meanwhile = { if $0 == "prompts.remove" { await lib.refresh() } }
        try await lib.remove(a)
        #expect(lib.prompts.isEmpty)
    }

    @Test func aChangeOnTheMacIsFetchedOnlyWhileTheLibraryIsOpen() async throws {
        let mac = Mac(), lib = mac.library()
        lib.heard(rev: "x")
        lib.onScreen = 1
        lib.heard(rev: "y")
        for _ in 0..<50 where mac.asked.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(mac.asked.map(\.method) == ["prompts.list"])
    }

    @Test func saysWhyInWords() {
        for c in ["dropped", "timeout"] { #expect(PromptLibrary.why(RpcError(code: c, message: "x")) == "Your Mac is not connected.") }
        #expect(PromptLibrary.why(RpcError(code: "unavailable", message: "The library is full.")) == "The library is full.")
    }

    // MARK: Words

    @Test func insertsAsItsOwnParagraphAndReplacesNothing() {
        func at(_ v: String, _ c: Int?) -> String { PromptRules.place("P", in: v, at: c).text }
        #expect(at("", nil) == "P")
        #expect(at("typed", nil) == "typed\n\nP")
        #expect(at("typed\n", nil) == "typed\n\nP")
        #expect(at("typed\n\n", 99) == "typed\n\nP")
        #expect(at("ab", 1) == "a\n\nP\n\nb")
        #expect(at("👩‍👩‍👧x", 1) == "👩‍👩‍👧\n\nP\n\nx")
        let r = PromptRules.place("two [x]", in: "one", at: nil)
        #expect(r.text.range(at: r.start).lowerBound == r.text.range(of: "two")?.lowerBound)
        #expect(r.end == r.text.count)
    }

    @Test func goesThroughTheBlanksThatStillStand() {
        let text = "Tell [name] about [thing], then [name] again [other]"
        let blanks = ["[name]", "[thing]"]
        func next(_ c: Range<Int>?, back: Bool = false) -> String? {
            PromptRules.next(blanks, in: text, from: c, back: back).map { "\(text[..<$0.lowerBound].count)\(text[$0])" }
        }
        #expect(next(nil) == "5[name]")
        #expect(next(5..<11) == "18[thing]")
        #expect(next(18..<25) == "32[name]")
        #expect(next(32..<38) == "5[name]", "round the end")
        #expect(next(5..<11, back: true) == "32[name]")
        #expect(next(32..<38, back: true) == "18[thing]")
        #expect(PromptRules.next(blanks, in: "Tell Ann about [other]", from: nil) == nil)
        // A cursor older than the text counts as its end.
        #expect(next(900..<900) == "5[name]")
    }

    @Test func findsEveryWordInNameOrText() {
        let list = [Self.p("1", "check the header on a phone", name: "Pages"), Self.p("2", "x", name: "Header check"), Self.p("3", "y", name: "Other")]
        #expect(PromptRules.search(list, " header  check ").map(\.id) == ["2", "1"])
        #expect(PromptRules.search(list, "").count == 3)
        #expect(PromptRules.search(list, "hdr").isEmpty)
    }

    @Test func keepsAMessageWithoutItsFilesAndNeverHalfOfOne() {
        #expect(PromptRules.fromMessage("Do it\n📎 a.pdf, b.pdf") == "Do it")
        #expect(PromptRules.fromMessage("  \n") == nil)
        #expect(PromptRules.fromMessage(WireText.clip(String(repeating: "a", count: 30_000))) == nil)
    }

    @Test func theSecondLineDoesNotRepeatTheName() {
        #expect(PromptRules.preview(Self.p("1", "Look at the page. Then fix it.", name: "Look at the page")) == "Then fix it.")
        #expect(PromptRules.preview(Self.p("1", "Look at it", name: "Look at it")) == "Look at it")
    }
}
