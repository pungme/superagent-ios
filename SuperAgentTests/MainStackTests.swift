import SwiftUI
import Testing
import UIKit
@testable import SuperAgent

/// How deep opening a chat goes on the main thread's stack. An iPhone has 1008 KB of it and the simulator 8 MB, so a
/// chat that no longer fits a phone still opens here: the depth is measured, not waited for as a crash (1.0.20).
@MainActor
struct MainStackTests {
    /// The stack below this frame is filled with a mark, `work` runs, and the lowest place it wrote over is how deep it went.
    private static func depth(of work: () -> Void) -> Int {
        let span = 4 << 20, near = 64 << 10, mark: UInt64 = 0xA5A5_5A5A_C3C3_3C3C
        var here: UInt64 = 0
        let sp = withUnsafeMutablePointer(to: &here) { UInt(bitPattern: $0) } & ~UInt(15)
        let low = UnsafeMutablePointer<UInt64>(bitPattern: sp - UInt(span))!
        let count = (span - near) / 8
        for i in stride(from: count - 1, through: 0, by: -1) { low[i] = mark }
        work()
        var i = 0
        while i < count, low[i] == mark { i += 1 }
        return (span - i * 8) / 1024
    }

    @Test func openingAChatFitsAPhonesStack() async {
        let connection = Connection.scrollHarness()
        let workspace = WireWorkspace(id: "w", name: "harness", path: "/tmp/harness", kind: "repo", status: .idle,
                                      branch: "main", browserUrl: nil, subrepos: nil)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        defer { window.isHidden = true }
        let used = Self.depth {
            window.rootViewController = UIHostingController(rootView: NavigationStack {
                ChatView(connection: connection, chat: connection.chats[0], workspace: workspace)
            }.environment(AppState()))
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 1)
        }
        print("MainStack: opening a chat used \(used) KB")
        #expect(used > 100, "the chat was drawn")
        #expect(used < 1008, "a phone's main thread has 1008 KB in all")
    }
}
