import Foundation
import Testing
@testable import SuperAgent

/// A project renamed or given a new icon on the Mac (desktop shared/project-look.ts): the Mac sends
/// the project list again as a `tree` frame, and each project's `iconRev` changes with its icon, so
/// the icon cache (keyed on it) fetches the new one instead of showing the old picture.
@MainActor
struct ProjectLookTests {
    private let json = """
    {"t":"tree","tree":[{"id":"g1","name":"Projects","color":"","workspaces":[
      {"id":"w1","name":"opencrew","path":"/Users/x/HOBBY/supercrew","kind":"app","status":"idle","iconRev":"k3x9a2"},
      {"id":"w2","name":"wepush","path":"/Users/x/HOBBY/wepush","kind":"app","status":"idle"}
    ]}]}
    """

    @Test func decodesTheTreeFrame() throws {
        let f = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        guard case let .tree(groups) = f else { Issue.record("tree"); return }
        let ws = groups[0].workspaces
        #expect(ws[0].name == "opencrew" && ws[0].path == "/Users/x/HOBBY/supercrew" && ws[0].iconRev == "k3x9a2")
        #expect(ws[1].iconRev == nil)
    }

    @Test func iconCacheKeyFollowsTheIcon() throws {
        var w = WireWorkspace(id: "w1", name: "supercrew", path: "/p", kind: "app", status: .idle)
        let plain = ProjectIconCache.key(machine: "m", workspace: w)
        #expect(plain == "m|w1|/p")
        w.iconRev = ""
        #expect(ProjectIconCache.key(machine: "m", workspace: w) == plain)
        w.iconRev = "a1"
        let one = ProjectIconCache.key(machine: "m", workspace: w)
        w.iconRev = "b2"
        #expect(one != plain && one != ProjectIconCache.key(machine: "m", workspace: w))
        // A rename alone keeps the cached icon.
        w.name = "opencrew"
        #expect(ProjectIconCache.key(machine: "m", workspace: w) == "m|w1|/p|b2")
    }
}
