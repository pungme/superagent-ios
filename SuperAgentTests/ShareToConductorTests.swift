import XCTest
@testable import SuperAgent

/// The share sheet's rules: which Conductors it offers, in what order, which
/// one is picked for you, and what text the agent gets.
@MainActor
final class ShareToConductorTests: XCTestCase {
    private func machine(id: String = "mac", name: String = "MacBook Pro") -> ShareSnapshot.Machine {
        ShareSnapshot.Machine(
            id: id, name: name,
            workspaces: [
                .init(id: "w-portal", name: "wepush-portal", spaceId: "s-work"),
                .init(id: "w-app", name: "wepush-app", spaceId: "s-work"),
                .init(id: "w-site", name: "landing", spaceId: "s-hobby"),
                .init(id: "w-plain", name: "no-conductor", spaceId: "s-hobby"),
                .init(id: "computer", name: "This Mac", kind: "desktop")
            ],
            chats: [
                .init(id: "m-portal", workspaceId: "w-portal", title: "Conductor", updatedAt: 100, conductor: "main"),
                .init(id: "a-portal", workspaceId: "w-portal", title: "Fix header", updatedAt: 900, conductor: "session"),
                .init(id: "m-app", workspaceId: "w-app", title: "Conductor", updatedAt: 500, conductor: "main"),
                .init(id: "m-site", workspaceId: "w-site", title: "Conductor", updatedAt: 950, conductor: "main"),
                .init(id: "c-plain", workspaceId: "w-plain", title: "Chat", updatedAt: 999),
                .init(id: "m-computer", workspaceId: "computer", title: "Conductor", updatedAt: 1000, conductor: "main")
            ],
            spaces: [
                .init(id: "s-hobby", name: "Hobby", position: 1, iconKind: "letters", iconText: "H", iconColor: "#ff8800"),
                .init(id: "s-work", name: "WePush", position: 0, iconKind: "letters", iconText: "W")
            ]
        )
    }

    func testOnlyProjectsWithAConductorInWorkspaceOrderBusiestFirst() {
        let t = ConductorTargets.all([machine()])
        XCTAssertEqual(t.map(\.chatId), ["m-portal", "m-app", "m-site"])
        // The portal's agent worked at 900: the project counts as busier than the app.
        XCTAssertEqual(t.first?.updatedAt, 900)
        XCTAssertEqual(t.first?.space?.name, "WePush")
    }

    func testSectionsFollowWorkspacesAndSearch() {
        let t = ConductorTargets.all([machine()])
        let s = ConductorTargets.sections(t)
        XCTAssertEqual(s.map(\.title), ["WePush", "Hobby"])
        XCTAssertEqual(s[0].targets.map(\.name), ["wepush-portal", "wepush-app"])
        XCTAssertEqual(ConductorTargets.sections(t, query: "land").flatMap(\.targets).map(\.name), ["landing"])
        // A workspace's name finds its projects.
        XCTAssertEqual(ConductorTargets.sections(t, query: "hobby").flatMap(\.targets).map(\.name), ["landing"])
    }

    func testSeveralMacsNameTheirSections() {
        let t = ConductorTargets.all([machine(), machine(id: "mini", name: "Mac mini")])
        XCTAssertEqual(ConductorTargets.sections(t).first?.title, "MacBook Pro · WePush")
    }

    func testDefaultIsLastUsedElseBusiest() {
        let t = ConductorTargets.all([machine()])
        XCTAssertEqual(ConductorTargets.preferred(t, lastUsed: "mac|m-app")?.chatId, "m-app")
        XCTAssertEqual(ConductorTargets.preferred(t, lastUsed: "mac|gone")?.chatId, "m-site")
        XCTAssertEqual(ConductorTargets.preferred(t, lastUsed: nil)?.chatId, "m-site")
    }

    func testOlderSnapshotWithoutConductorsStillDecodes() throws {
        let json = #"[{"id":"mac","name":"Mac","workspaces":[{"id":"w","name":"p"}],"chats":[{"id":"c","workspaceId":"w","updatedAt":1}]}]"#
        let m = try JSONDecoder().decode([ShareSnapshot.Machine].self, from: Data(json.utf8))
        XCTAssertEqual(ConductorTargets.all(m), [])
    }

    func testMessagePutsTheNoteAboveWhatWasShared() {
        XCTAssertEqual(ShareInbox.message(note: " look at this ", shared: "https://example.com"), "look at this\n\nhttps://example.com")
        XCTAssertEqual(ShareInbox.message(note: "", shared: "https://example.com"), "https://example.com")
        XCTAssertEqual(ShareInbox.message(note: "only words", shared: ""), "only words")
    }

    func testQueuedItemRoundTripsItsFilesAndConductor() throws {
        guard ShareInbox.dir != nil else { throw XCTSkip("no app group in this test host") }
        let item = try XCTUnwrap(ShareInbox.save(
            text: "https://example.com", imageDatas: [Data([1, 2, 3])], sharedFiles: [(name: "brief.pdf", data: Data([9]))],
            destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: "mac", workspaceId: "w", chatId: "m", note: "n", conductor: true)))
        defer { ShareInbox.remove(item) }
        let back = try XCTUnwrap(ShareInbox.items().first { $0.id == item.id })
        XCTAssertEqual(back.conductor, true)
        XCTAssertEqual(back.chatId, "m")
        XCTAssertEqual(ShareInbox.fileDatas(back).map(\.name), ["brief.pdf"])
        XCTAssertEqual(ShareInbox.imageDatas(back), [Data([1, 2, 3])])
        XCTAssertEqual(ShareDelivery.localId(back), "share-" + item.id)
    }
}
