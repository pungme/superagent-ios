import Testing
import Foundation
@testable import SuperAgent

/// The cards' mini "running" row: the Mac's `running` list decodes, and the chips fit like the Mac's.
struct RunningMiniTests {
    @Test func decodesTheMacsList() throws {
        let json = """
        {"chatId":"c","title":"WD-79 Creators discovery","ticket":109,"summary":"","status":"working","updatedAt":1,
         "running":[{"id":"a1","kind":"agent","label":"Refuse join when budget short","startedAt":1000,"toolUseId":"tu"},
                    {"id":"t1","kind":"task","label":"Wait for rc2 to finish test deploy","startedAt":0}]}
        """
        let s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        #expect(s.liveRunning.map(\.label) == ["Refuse join when budget short", "Wait for rc2 to finish test deploy"])
        #expect(s.liveRunning[0].isAgent)
        var closed = s
        closed.status = "closed"
        #expect(closed.liveRunning.isEmpty)
    }

    @Test func olderMacsSendNoList() throws {
        let json = #"{"chatId":"c","title":"x","summary":"","status":"working","updatedAt":1}"#
        let s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        #expect(s.liveRunning.isEmpty)
    }

    @Test func threeChipsThenTwoAndMore() {
        #expect(RunningMiniRow.fit(1) == (1, 0))
        #expect(RunningMiniRow.fit(3) == (3, 0))
        #expect(RunningMiniRow.fit(4) == (2, 2))
        #expect(RunningMiniRow.fit(6) == (2, 4))
    }

    @Test func agesLikeTheStrip() {
        let now = Date(timeIntervalSince1970: 10_000)
        #expect(RunningMiniRow.age(0, now: now) == nil)
        #expect(RunningMiniRow.age(10_000_000 - 40_000, now: now) == "40s")
        #expect(RunningMiniRow.age(10_000_000 - 240_000, now: now) == "4m")
    }
}
