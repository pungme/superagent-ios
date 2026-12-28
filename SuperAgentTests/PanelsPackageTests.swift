import CoreGraphics
import Foundation
import Testing
@testable import SuperAgent

/// Package D: a contact changed on two sides, the lists of contacts, tags, swipes, and saving a file.
@MainActor
struct PanelsPackageTests {
    private func contact(_ id: String, _ status: ContactStatus = .sent, follow: String = "", updated: Double = 1, notes: String = "", budget: String = "") -> WireContact {
        WireContact(id: id, workspaceId: "w", name: id, org: "", email: "", channel: "", ask: "", status: status, followUp: follow,
                    notes: notes, fields: ["budget": budget], history: [], createdAt: 0, updatedAt: updated)
    }
    private let defs = [WireContactField(key: "budget", label: "Budget", type: "number")]

    // MARK: Contacts

    @Test func onlyWhatChangedIsSentWithWhatItWas() {
        let base = ContactDraft(contact("Ada", notes: "old", budget: "10"), fields: defs)
        var d = base
        #expect(d.change(from: base).isEmpty)
        d.notes = "new"; d.status = .yes; d.fields["Budget"] = "20"; d.fields["Country"] = "NO"
        let c = d.change(from: base)
        #expect(c.set == .object(["notes": .string("new"), "status": .string("yes"), "fields": .object(["Budget": .string("20"), "Country": .string("NO")])]))
        #expect(c.was == .object(["notes": .string("old"), "status": .string("sent"), "fields": .object(["Budget": .string("10"), "Country": .string("")])]))
    }

    @Test func aChangeOnTheMacIsTakenInAndWhatWasTypedStays() {
        let base = ContactDraft(contact("Ada", notes: "old", budget: "10"), fields: defs)
        var d = base
        d.notes = "mine"
        let now = ContactDraft(contact("Ada", .replied, notes: "theirs", budget: "30"), fields: defs)
        #expect(d.rebase(from: base, onto: now) == ["Notes"])
        #expect(d.notes == "mine")
        #expect(d.status == .replied)
        #expect(d.fields["Budget"] == "30")
        // And the next save says what it replaces.
        #expect(d.change(from: now).was == .object(["notes": .string("theirs")]))
    }

    @Test func dueComesFirstAndClosedOnesAreNeverDue() {
        let all = [contact("a", updated: 9), contact("b", .yes, follow: "2026-01-01"), contact("c", follow: "2026-12-20"), contact("d", .notSent, follow: "2026-12-10"), contact("e", follow: "2027-01-05")]
        #expect(ContactFilter.list(all, filter: .all, query: "", today: "2026-12-27").map(\.id).prefix(3) == ["d", "c", "a"])
        #expect(ContactFilter.list(all, filter: .due, query: "", today: "2026-12-27").map(\.id) == ["d", "c"])
        #expect(ContactFilter.list(all, filter: .status(.yes), query: "B", today: "2026-12-27").map(\.id) == ["b"])
    }

    @Test func aContactSavedAgainstAStandInMac() async throws {
        let c = Connection.sidebarHarness()
        c.info?.packages = .init(panels: 1)
        var d = ContactDraft()
        d.name = "New Person"
        let r = try await c.saveContact(workspaceId: "w-site", id: nil, change: d.change(from: ContactDraft()), note: "Met at the fair", key: "k")
        #expect(r.saved && r.contact.name == "New Person" && r.contact.history.last?.text == "Met at the fair")
        try await c.removeContact(id: r.contact.id)
        #expect(try await !c.contacts(workspaceId: "w-site").contacts.contains { $0.id == r.contact.id })
    }

    // MARK: Files

    @Test func aSaveOfAnOlderVersionWritesNothing() async throws {
        let c = Connection.sidebarHarness()
        let ref = FileRef(workspaceId: "w-site", path: "README.md")
        let rev = try #require(try await c.openFile(ref).rev)
        #expect(try await c.writeFile(ref, rev: rev, text: "one").saved)
        let late = try await c.writeFile(ref, rev: rev, text: "two")
        #expect(!late.saved && late.reason == "changed")
        #expect(try await c.openFile(ref).text == "one")
    }

    // MARK: Board, simulator, browser

    @Test func tags() {
        #expect(CardTags.adding("  Bug ", to: ["iOS"]) == ["iOS", "Bug"])
        #expect(CardTags.adding("ios", to: ["iOS"]) == ["iOS"])
        #expect(CardTags.adding(" ", to: []) == [])
        // As much as the Mac keeps, 12 of 32 characters.
        #expect(CardTags.adding(String(repeating: "x", count: 40), to: []) == [String(repeating: "x", count: 32)])
        #expect(CardTags.adding(String(repeating: "👍", count: 20), to: []) == [String(repeating: "👍", count: 16)])
        let full = (1...12).map { "t\($0)" }
        #expect(CardTags.adding("one more", to: full) == full)
        #expect(CardLoss.words(pictures: 2, hasChat: true).contains("its 2 pictures"))
    }

    @Test func aSwipeSaysHowLargeThePictureIs() {
        let s = SimulatorMirror.swipe(from: CGPoint(x: 10.4, y: 900), to: CGPoint(x: 10, y: 100), seconds: 9, on: CGSize(width: 400, height: 868))
        #expect(s["width"] == .number(400) && s["height"] == .number(868) && s["x"] == .number(10) && s["toY"] == .number(100))
        #expect(s["duration"] == .number(1.2))
    }

    @Test func thePageOfAnotherBrowserIsNamed() throws {
        let b = try JSONDecoder().decode(WireBrowser.self, from: Data(#"{"chatId":"c","open":true,"url":"https://a.b","title":"","canGoBack":false,"canGoForward":false,"loading":false,"app":"Brave"}"#.utf8))
        #expect(b.app == "Brave")
        let old = try JSONDecoder().decode(WireBrowser.self, from: Data(#"{"chatId":"c","open":true,"url":"","title":"","canGoBack":false,"canGoForward":false,"loading":false}"#.utf8))
        #expect(old.app == nil)
    }

    @Test func simulatorsAreReadableToAPerson() {
        #expect(WireSimDevices.Device(udid: "", name: "", runtime: "iOS 27 0", on: true, mine: false, busy: false).system == "iOS 27.0")
    }

    @Test func anOlderMacOffersNothingNew() { #expect(Connection.sidebarHarness().panelsLevel == 0) }
}
