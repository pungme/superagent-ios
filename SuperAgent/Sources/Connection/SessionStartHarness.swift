#if DEBUG
import Foundation

/// Stand-in for workspace.add only: the current Mac ignores the phone's spaceId and
/// returns a project in its own workspace. No socket, disk project or agent is created.
extension Connection {
    func seedSessionStartHarness(_ scenario: String, tag: String = "unit") {
        seedHarnessSpaces(now: 1)
        let repo = WireSubrepo(name: "Test mail repo", path: "/made-up/hobby/mail", branch: "main")
        let parent = WireWorkspace(id: "test-parent", name: "Test projects", path: "/made-up/hobby", kind: "app", status: .idle,
                                   subrepos: [repo], spaceId: "default")
        let target = WireWorkspace(id: "test-mail", name: "Test mail", path: repo.path, kind: "app", status: .idle,
                                   spaceId: "wepush", archived: scenario == "archived")
        let fullTree = [WireGroup(id: "test-group", name: "Session checks", color: "#888888", workspaces: [parent, target])]
        tree = fullTree
        chats = []
        selectSpace("default")
        var asks = 0
        var subscribed: [String] = []
        func audit(_ c: Connection) {
            let object: [String: Any] = ["scenario": scenario, "workspaceAdds": asks,
                "chatIds": c.chats.filter { $0.workspaceId == target.id }.map(\.id),
                "openedChatIds": subscribed, "selectedSpace": c.currentSpaceId ?? ""]
            guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                  let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted]) else { return }
            try? data.write(to: dir.appendingPathComponent("session-start-\(tag).json"))
        }
        audit(self)
        frameHook = { [weak self] frame in
            guard let self else { return }
            switch frame {
            case .req(let id, let method, _):
                let result: Result<Data, RpcError>
                switch method {
                case "workspace.add":
                    asks += 1
                    if scenario == "deleted-group" {
                        result = .failure(RpcError(code: "not-found", message: "That project group no longer exists. Choose a group and try again."))
                    } else {
                        // Deliberately ignore spaceId, matching Mac 2.1.38. The missing-id
                        // scenario is a malformed successful response, not a network error.
                        struct Reply: Encodable { var workspaceId: String?; var tree: [WireGroup] }
                        result = .success(try! JSONEncoder().encode(Reply(workspaceId: scenario == "missing-id" ? nil : target.id, tree: fullTree)))
                    }
                case "fs.dirs":
                    result = .success(Data(#"{"path":"/made-up/hobby/mail","dirs":[]}"#.utf8))
                default:
                    result = .failure(RpcError(code: "unavailable", message: "Not part of this stand-in Mac."))
                }
                _applyForTests(.res(id: id, result: result))
            case .subscribe(let id, _, _, _):
                subscribed.append(id)
            default: break
            }
            audit(self)
        }
    }
}
#endif
