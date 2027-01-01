import Testing
import SwiftUI
import UIKit
@testable import SuperAgent

/// Agent cards keep the column's width (2026-12-03, the Duo's split view): a card with a long status pill, a branch
/// chip, a picture row or an open question drew wider than the column, ran to its edge and under the floating
/// toolbar, while its neighbours stayed inside. A card is never wider than the width it is offered, whatever it holds.
@MainActor
struct AgentCardWidthTests {
    private func connection() -> Connection {
        Connection(machine: PairedMachine(id: "w-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                          deviceId: "d", secret: Data(repeating: 1, count: 32),
                                          token: "t", pairedAt: .now))
    }

    /// The cards that used to grow: made-up ones, and the Mac's real agents when `CONDUCTOR_STATES` names a dump.
    private func sessions() -> [WireConductorSession] {
        let now = Date().timeIntervalSince1970 * 1000
        func make(_ id: String, _ title: String, state: String?, why: String?, status: String = "idle") -> WireConductorSession {
            var s = WireConductorSession(chatId: id, title: title, ticket: 185, summary: "Done. No resend, so Caspar keeps the email he already has, and nothing was sent after the rename.",
                                         status: status, updatedAt: now - 5 * 3_600_000, branch: "pung-asked-2-tickets-with-a-very-long-branch-name",
                                         unmerged: 17, files: Array(repeating: "a.ts", count: 117),
                                         images: ["/a.png", "/b.png", "/c.png", "/d.png"], messages: 35)
            s.state = state; s.stateWhy = why
            return s
        }
        var out = [
            make("a", "Caspar's confirmation email", state: "ready", why: "Not checked by eye: the signed-in page and the printed ticket were not opened"),
            make("b", "Newest ticket holder to the front of the queue", state: "waiting", why: nil),
            make("c", "Fix ticket start times", state: "done", why: "the corrected email in your w.mandatory-inbox", status: "idle"),
            make("d", "Stopped one", state: "stopped", why: "the Android 8.2.18 draft is waiting in Play Console for you to press Send for review"),
        ]
        // The Duo screenshot of 2026-12-03 20:19: research icon, long reason, 191 files / 20 unmerged, a Waiting card under it.
        var duo = make("f", "Per-person party scanning for the guest QR codes", state: "ready",
                       why: "Per-person party scanning built and tested, but it is not deployed")
        duo.ticket = 197; duo.icon = "research"; duo.branch = "guest-qr-7-4"; duo.files = Array(repeating: "a.ts", count: 191)
        duo.unmerged = 20; duo.summary = "The party door change is built and tested, but it is not deployed."; duo.images = nil; duo.messages = 10
        var untitled = duo; untitled.chatId = "g"; untitled.title = ""; untitled.ticket = 189
        var waiting = make("h", "Rottmann cinema still image", state: "waiting", why: nil)
        waiting.ticket = 196; waiting.icon = "design"; waiting.branch = "pung-needs-quick-still"; waiting.files = Array(repeating: "a.ts", count: 185); waiting.unmerged = 19
        out += [duo, untitled, waiting]
        var asking = make("e", "Which build first?", state: nil, why: nil, status: "needs-you")
        asking.ask = .init(question: "Which of the builds should go first?", multiple: false,
                           options: (1...4).map { .init(label: "Option number \($0) with a long label", hint: "a hint that is long enough to wrap onto a second line") })
        asking.askImages = (1...4).map { .init(src: "/p\($0).png", alt: "p") }
        out.append(asking)
        if let path = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"],
           let data = FileManager.default.contents(atPath: path),
           let real = try? JSONDecoder().decode([String: [WireConductorSession]].self, from: data) {
            out += real.values.flatMap { $0 }
        }
        return out
    }

    @Test("an agent card is never wider than the column it is offered", arguments: [300.0, 340.0, 380.0, 440.0, 560.0, 700.0])
    func cardStaysInTheColumn(width: Double) {
        let c = connection()
        var wide: [String] = []
        for s in sessions() {
            let row = AgentRow(connection: c, workspaceId: "w", session: s, isLast: false)
                .environment(\.agentRefChars, 6)
            let host = UIHostingController(rootView: row)
            let fit = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            if fit.width > width + 0.5 { wide.append("\(s.title) \(Int(fit.width))") }
        }
        #expect(wide.isEmpty, "wider than \(Int(width)) pt: \(wide)")
    }

    /// The measurement itself: a card holding a fixed-size sentence (what the pill used to be) is caught.
    @Test("the check sees a card that grows past its column")
    func checkSeesOverflow() {
        let grown = Text(String(repeating: "Ready to check · Not checked by eye ", count: 3)).lineLimit(1).fixedSize()
            .padding(12).frame(maxWidth: .infinity)
        let fit = UIHostingController(rootView: grown).sizeThatFits(in: CGSize(width: 340, height: CGFloat.greatestFiniteMagnitude))
        #expect(fit.width > 340)
    }

    /// Pictures of the Mac's real agents (`CONDUCTOR_STATES`) at a narrow phone's, the Duo's and an iPad's column.
    @Test("pictures of real cards, narrow and wide", arguments: [340.0, 450.0, 700.0])
    func picturesOfRealCards(width: Double) throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"], let path = env["CONDUCTOR_STATES"],
              let data = FileManager.default.contents(atPath: path) else { return }
        let real = try JSONDecoder().decode([String: [WireConductorSession]].self, from: data).values.flatMap { $0 }
        let c = connection()
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let column = VStack(spacing: 0) {
                ForEach(real.map { $0.normalized() }) { s in
                    AgentRow(connection: c, workspaceId: "w", session: s, isLast: false).environment(\.agentRefChars, 4)
                }
            }
            .frame(width: width).background(Theme.content).environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: column)
            r.scale = 2
            let png = try #require(r.uiImage?.pngData())
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("cards-real-\(Int(width))pt-\(mode).png"))
        }
    }

    /// Pictures of those cards at the Duo's right column (`SHOTS_DIR`, `CARDS_TAG`), light and dark, for a look.
    @Test("pictures of the cards in a narrow column")
    func picturesOfCards() throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let tag = ProcessInfo.processInfo.environment["CARDS_TAG"] ?? "after"
        let c = connection()
        for (mode, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let column = VStack(spacing: 0) {
                ForEach(sessions().prefix(9), id: \.chatId) { s in
                    AgentRow(connection: c, workspaceId: "w", session: s, isLast: false).environment(\.agentRefChars, 6)
                }
            }
            .frame(width: 450).background(Theme.content).environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: column)
            r.scale = 2
            if let png = r.uiImage?.pngData() {
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("cards-\(tag)-unit-450pt-\(mode).png"))
            }
        }
    }

    /// The old pill (a fixed-size sentence beside the ID) cannot widen a card that is bounded.
    @Test("a fixed-size pill inside a bounded card stays inside it", arguments: [340.0, 450.0])
    func boundedCardIgnoresItsContentsWidth(width: Double) {
        let pill = Text(String(repeating: "Ready to check · Per-person party scanning built a… ", count: 2)).lineLimit(1).fixedSize()
        let card = VStack(alignment: .leading) { HStack { Text("#197"); Text("Title").frame(maxWidth: .infinity, alignment: .leading); pill } }
        let grown = UIHostingController(rootView: card.padding(12).frame(maxWidth: .infinity))
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        #expect(grown.width > width, "without the bound the card grows")
        let bounded = UIHostingController(rootView: card.boundedWidth().padding(12).frame(maxWidth: .infinity))
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        #expect(bounded.width <= width + 0.5, "with the bound it is the column's width")
    }
}
