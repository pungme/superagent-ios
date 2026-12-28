import Foundation
import Testing
@testable import SuperAgent

/// The phone work packages: nothing of one shows until the Mac says it answers for it.
@MainActor
struct PackagesTests {
    private func info(_ json: String) throws -> WireMachine { try JSONDecoder().decode(WireMachine.self, from: Data(json.utf8)) }

    @Test func anOlderMacHasNone() throws {
        #expect(try info(#"{"name":"m","appVersion":"2.1.37","protocol":1,"conductor":16,"promptLibrary":1}"#).packages == nil)
    }

    @Test func eachPackageHasItsOwnLevel() throws {
        let m = try info(#"{"name":"m","appVersion":"2.1.38","protocol":1,"packages":{"lists":2,"somethingNewer":1}}"#)
        #expect(m.packages?.lists == 2)
        #expect(m.packages?.panels == nil)
    }
}
