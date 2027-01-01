import Testing
@testable import SuperAgent

struct SameWiFiIndicatorTests {
    @Test func onlyLiveDirectRouteShowsWiFi() {
        for state: Connection.State in [.idle, .connecting, .machineOffline, .quotaExhausted, .failed("Offline")] {
            for route: Connection.Route in [.sameWiFi, .relay] {
                #expect(!MacLinkLine.showsWiFi(state: state, route: route))
                #expect(MacLinkLine.symbol(state: state, route: route) == nil)
            }
        }
        #expect(MacLinkLine.showsWiFi(state: .connected, route: .sameWiFi))
        #expect(!MacLinkLine.showsWiFi(state: .connected, route: .relay))
        #expect(MacLinkLine.symbol(state: .connected, route: .sameWiFi) == "wifi")
        #expect(MacLinkLine.symbol(state: .connected, route: .relay) == "network")
        #expect(!MacLinkLine.showsWiFi(state: nil, route: nil))
        #expect(MacLinkLine.symbol(state: .connected, route: nil) == nil)
    }

    @Test func switchingNeverKeepsThePreviousIndicator() {
        let changes: [(Connection.State, Connection.Route, Bool)] = [
            (.connecting, .sameWiFi, false), (.connected, .sameWiFi, true),
            (.connected, .relay, false), (.connected, .sameWiFi, true),
            (.machineOffline, .sameWiFi, false), (.connecting, .relay, false),
            (.connected, .relay, false), (.connected, .sameWiFi, true), (.idle, .sameWiFi, false)
        ]
        for (state, route, visible) in changes {
            #expect(MacLinkLine.showsWiFi(state: state, route: route) == visible)
        }
    }
}
