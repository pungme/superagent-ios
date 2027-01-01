import Foundation
import Testing
@testable import SuperAgent

/// 64 agents, a dozen of them changing ten times a second: what one chat-list frame costs the main thread,
/// and what ordering 64 agents costs (the agents list did it several times per row).
@MainActor
struct StormCostTests {
    private func chats(_ tick: Int) -> [WireChat] {
        (0..<64).map { i in
            var c = WireChat(id: "s\(i)", workspaceId: "w-site", title: "WD-\(300 + i) Investigate the payment queue \(i)",
                             updatedAt: 1000 + Double(i), live: i >= 3 && i < 43, preview: "Reading step \(i < 12 ? tick : 0)", conductor: "session")
            c.ticket = 300 + i
            return c
        }
    }

    @Test func aRepeatedChatListIsNotAChange() {
        let c = Connection(machine: PairedMachine(id: "w-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid", deviceId: "d", secret: Data(count: 32), token: "t", pairedAt: Date()))
        var changes = 0
        c.onChatsChanged = { changes += 1 }
        let list = chats(0)
        let t0 = ContinuousClock.now
        for _ in 0..<100 { c._applyForTests(.chats(list)) }
        let same = ContinuousClock.now - t0
        #expect(changes == 1, "the same list 100 times is one change")
        let t1 = ContinuousClock.now
        for n in 1...100 { c._applyForTests(.chats(chats(n))) }
        let moving = ContinuousClock.now - t1
        #expect(changes == 101)
        print("StormCost chat-list frames on main: 100 identical \(same), 100 changing \(moving), changes \(changes)")
    }

    @Test func orderingSixtyFourAgents() {
        let sessions = Connection.stormAgents
        _ = orderAgents(sessions, filter: .active)
        let t = ContinuousClock.now
        for _ in 0..<100 { _ = orderAgents(sessions, filter: .active) }
        print("StormCost orderAgents(64) x100: \(ContinuousClock.now - t)")
    }
}
