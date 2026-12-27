import Foundation
import Testing
@testable import SuperAgent

@MainActor
@Suite struct PromptLibraryRecoveryTests {
    typealias P = WireLibraryPrompt

    @Test func droppedDeleteReplyStillHasUndoAfterRefresh() async throws {
        let mac = PromptHarnessMac("one")
        let original = mac.prompts[0]
        let lib = PromptLibrary(ask: { method, params in
            let reply = try mac.ask(method, params)
            if method == "prompts.remove" { throw RpcError(code: "dropped", message: "lost reply") }
            return reply
        })
        await lib.refresh()
        await #expect(throws: RpcError.self) { try await lib.remove(original) }
        #expect(mac.prompts.isEmpty)
        await lib.refresh()
        #expect(lib.prompts.isEmpty)
        #expect(lib.deleted == [original])
        try await lib.restoreLast()
        #expect(mac.prompts == [original])
        #expect(lib.prompts == [original] && lib.deleted.isEmpty)
    }

    @Test func unopenedLongPromptSurvivesMacRestartAfterDelete() async throws {
        var mac = PromptHarnessMac("huge")
        // Stored Mac prompts have already had outer whitespace normalized on save.
        mac.prompts[0].text = mac.prompts[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = mac.prompts[0]
        var methods: [String] = []
        let lib = PromptLibrary(ask: { method, params in
            methods.append(method)
            return try mac.ask(method, params)
        })
        await lib.refresh()
        let row = try #require(lib.prompts.first)
        #expect(row.isCut)
        try await lib.remove(row)
        #expect(methods.suffix(2) == ["prompts.get", "prompts.remove"])
        #expect(lib.deleted.first?.text == original.text)
        mac = PromptHarnessMac("empty")
        try await lib.restoreLast()
        #expect(mac.prompts.count == 1)
        #expect(mac.prompts.first?.text == original.text)
        #expect(lib.deleted.isEmpty)
    }

    @Test func failedFullTextFetchNeverDeletes() async throws {
        let mac = PromptHarnessMac("huge")
        var methods: [String] = []
        let lib = PromptLibrary(ask: { method, params in
            methods.append(method)
            if method == "prompts.get" { throw RpcError(code: "timeout", message: "no reply") }
            return try mac.ask(method, params)
        })
        await lib.refresh()
        let row = try #require(lib.prompts.first)
        await #expect(throws: RpcError.self) { try await lib.remove(row) }
        #expect(!methods.contains("prompts.remove"))
        #expect(mac.prompts.count == 1 && lib.prompts.count == 1 && lib.deleted.isEmpty)
    }

    @Test func timeoutAfterDeleteAndRestartRestoresCompleteText() async throws {
        var mac = PromptHarnessMac("huge")
        // Stored Mac prompts have already had outer whitespace normalized on save.
        mac.prompts[0].text = mac.prompts[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = mac.prompts[0]
        let lib = PromptLibrary(ask: { method, params in
            let reply = try mac.ask(method, params)
            if method == "prompts.remove" { throw RpcError(code: "timeout", message: "lost reply") }
            return reply
        })
        await lib.refresh()
        await #expect(throws: RpcError.self) { try await lib.remove(lib.prompts[0]) }
        mac = PromptHarnessMac("empty")
        await lib.refresh()
        try await lib.restoreLast()
        #expect(mac.prompts.first?.text == original.text)
        #expect(lib.deleted.isEmpty)
    }
}
