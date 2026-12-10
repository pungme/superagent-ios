import Foundation
import Testing
@testable import SuperAgent

struct MarkdownTests {
    @Test func parsesBlocks() {
        let md = """
        # Title
        Some **bold** text
        and more.

        - one
        - two
        1. first
        2. second

        ```swift
        let x = 1
        ```
        > quoted
        ---
        | a | b |
        |---|---|
        | 1 | 2 |
        """
        let blocks = MarkdownParser.parse(md)
        #expect(blocks[0] == .heading(level: 1, text: "Title"))
        #expect(blocks[1] == .paragraph("Some **bold** text and more."))
        #expect(blocks[2] == .bullets(["one", "two"], ordered: false))
        #expect(blocks[3] == .bullets(["first", "second"], ordered: true))
        #expect(blocks[4] == .code(language: "swift", text: "let x = 1"))
        #expect(blocks[5] == .quote("quoted"))
        #expect(blocks[6] == .rule)
        #expect(blocks[7] == .table(["| a | b |", "| 1 | 2 |"]))
    }

    @Test func imageOnItsOwnLineIsAnImageBlock() {
        let blocks = MarkdownParser.parse("Here it is:\n\n![The creators page](/Users/me/app/shot.png)\n\nLooks right.")
        #expect(blocks == [
            .paragraph("Here it is:"),
            .image(alt: "The creators page", src: "/Users/me/app/shot.png"),
            .paragraph("Looks right.")
        ])
        // A title after the path is allowed; text around it keeps it inline.
        #expect(MarkdownParser.parse("![a](x.png \"t\")") == [.image(alt: "a", src: "x.png")])
        // A path with a space in it, as "Application Support" has: plainly, or
        // in the angle brackets Markdown asks for.
        let spaced = "/Users/me/Library/Application Support/SuperAgent/desktop-chat/floorplan.png"
        #expect(MarkdownParser.parse("![Floor plan: kino top left](\(spaced))") == [.image(alt: "Floor plan: kino top left", src: spaced)])
        #expect(MarkdownParser.parse("![plan](<\(spaced)>)") == [.image(alt: "plan", src: spaced)])
        // Prose that only looks a little like one is still prose.
        #expect(MarkdownParser.parse("![a](not a path at all)") == [.paragraph("![a](not a path at all)")])
        #expect(MarkdownParser.parse("see ![a](x.png) here") == [.paragraph("see ![a](x.png) here")])
    }

    @Test func pdfLinkOnItsOwnLineIsAPdfBlock() {
        #expect(MarkdownParser.parse("[Report](/Users/me/app/report.pdf)") == [.pdf(label: "Report", src: "/Users/me/app/report.pdf")])
        #expect(MarkdownParser.parse("![Report](/a/b/Report.PDF)") == [.pdf(label: "Report", src: "/a/b/Report.PDF")])
        let spaced = "/Users/me/Library/Application Support/x/my report.pdf"
        #expect(MarkdownParser.parse("[r](<\(spaced)>)") == [.pdf(label: "r", src: spaced)])
        // A web address stays a link, and a PDF mentioned in a sentence stays prose.
        #expect(MarkdownParser.parse("[r](https://example.com/r.pdf)") == [.paragraph("[r](https://example.com/r.pdf)")])
        #expect(MarkdownParser.parse("open [r](/a/r.pdf) now") == [.paragraph("open [r](/a/r.pdf) now")])
    }

    @Test func unterminatedCodeFenceStillRenders() {
        let blocks = MarkdownParser.parse("Look:\n```\nstill streaming")
        #expect(blocks == [.paragraph("Look:"), .code(language: nil, text: "still streaming")])
    }

    @Test func extractsChoices() {
        let text = """
        Which theme?
        ```ask
        {"question": "Which theme?", "multiple": false, "options": [{"label": "Dark"}, {"label": "Light", "hint": "Default"}]}
        ```
        """
        let (body, choices) = MarkdownParser.extractChoices(text)
        #expect(body == "Which theme?")
        #expect(choices?.options.map(\.label) == ["Dark", "Light"])
        #expect(choices?.options[1].hint == "Default")
        #expect(MarkdownParser.extractChoices("plain").choices == nil)
    }
}

struct MessageTimeGroupsTests {
    private func ev(_ seq: Int, _ ts: Double, _ data: WireEventData) -> WireEvent {
        WireEvent(chatId: "c", seq: seq, ts: ts, data: data)
    }

    @Test func onlyTheLastOfAQuickBurstShowsItsTimestamp() {
        let events = [
            ev(1, 0, .user(id: "u1", text: "a", images: [], from: .ios, replyTo: nil)),
            ev(2, 10_000, .assistant(id: "a1", text: "b")),
            ev(3, 20_000, .user(id: "u2", text: "c", images: [], from: .ios, replyTo: nil))
        ]
        // All three are within the 5-minute gap of the one after them, so
        // only the last (nothing follows it) shows its own timestamp.
        #expect(MessageTimeGroups.visibleIds(events) == ["c#3"])
    }

    @Test func aRealPauseShowsBothSidesOfIt() {
        let sixMinutes: Double = 6 * 60 * 1000
        let events = [
            ev(1, 0, .user(id: "u1", text: "a", images: [], from: .ios, replyTo: nil)),
            ev(2, sixMinutes, .assistant(id: "a1", text: "b"))
        ]
        #expect(MessageTimeGroups.visibleIds(events) == ["c#1", "c#2"])
    }

    @Test func nonMessageEventsAreIgnoredEntirely() {
        let events = [
            ev(1, 0, .user(id: "u1", text: "a", images: [], from: .ios, replyTo: nil)),
            ev(2, 1_000, .tool(id: "t1", name: "Bash", detail: "", task: nil)),
            ev(3, 2_000, .assistant(id: "a1", text: "b"))
        ]
        #expect(MessageTimeGroups.visibleIds(events) == ["c#3"])
    }
}

struct TurnTests {
    private func ev(_ seq: Int, _ data: WireEventData) -> WireEvent {
        WireEvent(chatId: "c", seq: seq, ts: Double(1_000 + seq * 1_000), data: data)
    }

    @Test func groupsConsecutiveStepsInsideATurn() {
        let events = [
            ev(1, .user(id: "u", text: "go", images: [], from: .ios, replyTo: nil)),
            ev(2, .session(claudeSessionId: "s", model: nil, commands: [], models: [])),
            ev(3, .assistant(id: "a1", text: "Looking.")),
            ev(4, .tool(id: "t1", name: "Bash", detail: "ls", task: nil)),
            ev(5, .toolResult(toolId: "t1", ok: true, summary: "", images: [])),
            ev(6, .tool(id: "t2", name: "Read", detail: "a.ts", task: nil)),
            ev(7, .diff(id: "t3", file: "a.ts", hunks: [])),
            ev(8, .assistant(id: "a2", text: "Done.")),
            ev(9, .turnEnd(ok: true, subtype: "success", costUsd: 0.1, tokens: 1234, contextTokens: 41_000))
        ]
        let turns = TurnBuilder.build(events)
        #expect(turns.count == 1)
        let items = turns[0].items
        #expect(items.count == 4) // user, assistant, steps, assistant
        guard case .steps(let g) = items[2] else { Issue.record("steps expected"); return }
        #expect(g.toolCount == 2 && g.editCount == 1)
        #expect(g.summary == "Running · Reading · Editing")
        #expect(turns[0].tokens == 1234)
        #expect(turns[0].duration == 8)
    }

    @Test func verbsAndFailures() {
        #expect(StepGroup.verb(for: "mcp__cove-browser__browser_click") == "Browsing")
        #expect(StepGroup.verb(for: "Write") == "Editing")
        let g = StepGroup(id: "g", events: [
            WireEvent(chatId: "c", seq: 1, ts: 0, data: .tool(id: "t", name: "Bash", detail: "", task: nil)),
            WireEvent(chatId: "c", seq: 2, ts: 0, data: .toolResult(toolId: "t", ok: false, summary: "boom", images: []))
        ])
        #expect(g.failed == 1)
    }
}

struct FixtureFieldTests {
    private final class Marker {}
    @Test func decodesBranchPreviewAndCommands() throws {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "frames", withExtension: "json"))
        struct Frames: Decodable { var server: [ServerFrame]; var events: [WireEvent] }
        let f = try JSONDecoder().decode(Frames.self, from: Data(contentsOf: url))
        guard case let .welcome(_, tree, chats) = f.server[0] else { Issue.record("welcome"); return }
        #expect(tree[0].workspaces[0].branch == "main")
        #expect(tree[0].workspaces[1].isBrowser && tree[0].workspaces[1].host == "en.wikipedia.org")
        #expect(chats[0].preview == "Done — tests pass.")
        guard case let .session(_, _, commands, _) = f.events[0].data else { Issue.record("session"); return }
        #expect(commands == ["compact", "review"])
    }
}

@Test func decodesModelsReportedByCodexSession() throws {
    let json = #"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"session","claudeSessionId":"thread-1","model":"gpt-5.6-codex","models":[{"id":"gpt-5.6-codex","label":"GPT-5.6 Codex","hint":"Best coding model"}]}}"#
    let event = try JSONDecoder().decode(WireEvent.self, from: Data(json.utf8))
    guard case let .session(_, model, _, models) = event.data else {
        Issue.record("expected session")
        return
    }
    #expect(model == "gpt-5.6-codex")
    #expect(models == [.init(id: "gpt-5.6-codex", label: "GPT-5.6 Codex", hint: "Best coding model")])
}

@Test func decodesAToolResultsScreenshot() throws {
    let json = #"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"tool_result","toolId":"t1","ok":true,"summary":"","images":[{"mediaType":"image/png","size":3}]}}"#
    let event = try JSONDecoder().decode(WireEvent.self, from: Data(json.utf8))
    guard case let .toolResult(toolId, ok, _, images) = event.data else {
        Issue.record("expected tool_result")
        return
    }
    #expect(toolId == "t1" && ok)
    #expect(images == [ImageMeta(mediaType: "image/png", size: 3)])
}

@Test func groupsAModelListedOncePerEffort() {
    let o = { (id: String, label: String, hint: String) in WireModelOption(id: id, label: label, hint: hint) }
    let list = [
        o("", "Default", "Whatever your account uses"),
        o("gemini-4-neon-high", "Gemini 4 Neon", "High"),
        o("gemini-4-neon-xhigh", "Gemini 4 Neon", "XHigh"),
        o("gemini-4-neon-low", "Gemini 4 Neon", "Low"),
        o("gemini-pro-orchestrator-neon", "Orchestrator", "Neon"),
        o("gpt-oss-120b-medium", "GPT-OSS 120B", "Medium"),
    ]
    let rows = ModelRow.group(list)
    #expect(rows.map(\.id) == ["one-", "efforts-Gemini 4 Neon", "one-gemini-pro-orchestrator-neon", "one-gpt-oss-120b-medium"])
    guard case let .efforts(_, options) = rows[1] else { Issue.record("expected efforts"); return }
    #expect(options.map(\.hint) == ["Low", "High", "XHigh"])
    #expect(ModelRow.pillLabel(list, id: "gemini-4-neon-xhigh") == "Gemini 4 Neon · XHigh")
    #expect(ModelRow.pillLabel(list, id: "gpt-oss-120b-medium") == "GPT-OSS 120B")
}

@Test func decodesAStepsPlainDescription() throws {
    let json = #"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"tool","id":"t1","name":"Bash","detail":"ls -la","about":"List files"}}"#
    let event = try JSONDecoder().decode(WireEvent.self, from: Data(json.utf8))
    guard case let .tool(_, name, detail, _, about, _) = event.data else {
        Issue.record("expected tool")
        return
    }
    #expect(name == "Bash" && detail == "ls -la" && about == "List files")
    // A Mac that predates `about` still decodes, with no description.
    let old = try JSONDecoder().decode(WireEvent.self, from: Data(#"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"tool","id":"t1","name":"Bash","detail":"ls"}}"#.utf8))
    guard case let .tool(_, _, _, _, none, _) = old.data else { Issue.record("expected tool"); return }
    #expect(none == nil)
}

@Test func outboxRetiredByEcho() throws {
    var t = Transcript()
    t.outbox.append(Outgoing(id: "L-1", chatId: "c1", text: "hi", images: [], ts: 0, model: nil, mode: nil, replyTo: nil))
    t.outbox.append(Outgoing(id: "L-2", chatId: "c1", text: "again", images: [], ts: 0, model: nil, mode: nil, replyTo: nil))
    let echo = try JSONDecoder().decode(WireEvent.self, from: Data(#"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"user","id":"L-1","text":"hi","from":"ios"}}"#.utf8))
    let applied = t.apply(echo)
    #expect(applied)
    #expect(t.outbox.map(\.id) == ["L-2"])
}

/// The typing bubble's state. `active` is what the rest of the conversation
/// reads, so it must flip only at a reply's start and end — never per word.
@MainActor @Test func liveStreamFlipsActiveOnlyAtEdges() {
    let s = LiveStream()
    #expect(!s.active)
    s.append("")
    #expect(!s.active)  // nothing arrived, nothing is typing
    s.append("Hel")
    s.append("lo")
    #expect(s.active)
    #expect(s.text == "Hello")
    s.clear()
    #expect(!s.active)
    #expect(s.text.isEmpty)
}

/// Replaying a conversation you already have must not append it twice.
@Test func duplicateEventIsIgnoredNotAppended() throws {
    var t = Transcript()
    let e = try JSONDecoder().decode(WireEvent.self, from: Data(#"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"user","id":"u1","text":"hi","from":"ios"}}"#.utf8))
    let first = t.apply(e)
    let again = t.apply(e)  // already have it: fine, not a gap
    #expect(first)
    #expect(again)
    #expect(t.events.count == 1)
}

@Test func offlineCacheRoundTrip() throws {
    let id = "test-" + UUID().uuidString.prefix(8)
    defer { OfflineCache.remove(id) }
    let chats = [WireChat(id: "c1", workspaceId: "w1", title: "Hi", updatedAt: 1, live: true, preview: "p")]
    OfflineCache.save(id, "chats", chats)
    // Save writes off-thread; give it a moment.
    var loaded: [WireChat]? = nil
    for _ in 0..<50 {
        loaded = OfflineCache.load(id, "chats", as: [WireChat].self)
        if loaded != nil { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    #expect(loaded == chats)
    #expect(OfflineCache.load(id, "missing", as: [WireChat].self) == nil)
}

@Test func newSessionClearsPreviousAgentsModel() throws {
    var t = Transcript()
    let old = try JSONDecoder().decode(WireEvent.self, from: Data(#"{"chatId":"c1","seq":1,"ts":1,"data":{"kind":"session","claudeSessionId":"old","model":"claude-opus-5-5","models":[{"id":"opus","label":"Opus","hint":""}]}}"#.utf8))
    let next = try JSONDecoder().decode(WireEvent.self, from: Data(#"{"chatId":"c1","seq":2,"ts":2,"data":{"kind":"session","claudeSessionId":"new","models":[]}}"#.utf8))
    let appliedOld = t.apply(old)
    #expect(appliedOld)
    #expect(t.model == "claude-opus-5-5")
    let appliedNext = t.apply(next)
    #expect(appliedNext)
    #expect(t.model == nil)
    #expect(t.models.isEmpty)
}

@MainActor @Test func agentChangeClearsModelBeforeNextSession() async throws {
    let c = Connection(machine: PairedMachine(id: "agent-change-\(UUID().uuidString)", name: "Mac",
        relay: "wss://example.invalid", deviceId: "d", secret: Data(repeating: 1, count: 32),
        token: "t", pairedAt: .now))
    var chat = WireChat(id: "c", workspaceId: "w", title: "Chat", updatedAt: 1, live: true, preview: "")
    c._applyForTests(.chats([chat]))
    c.subscribe(chatId: "c")
    c._applyForTests(.event(WireEvent(chatId: "c", seq: 1, ts: 1,
        data: .session(claudeSessionId: "old", model: "claude-opus-5-5", commands: [], models: []))))
    try await Task.sleep(for: .milliseconds(80))
    #expect(c.transcripts["c"]?.model == "claude-opus-5-5")
    chat.provider = "antigravity"
    c._applyForTests(.chats([chat]))
    #expect(c.transcripts["c"]?.model == nil)
    #expect(c.transcripts["c"]?.models.isEmpty == true)
    #expect(c.transcripts["c"]?.events.count == 1)
}
