import ObjectiveC
import WatchConnectivity
import XCTest

/// Runs the Watch app's own WatchStore against the real WCSession class, with an iPhone that answers on a background
/// queue as WatchConnectivity does. A simulator without a paired iPhone never gets that far, which hid the crash.
/// It has to be WCSession itself: Swift only checks the queue of closures given to an Objective-C API.
/// When it breaks, the test process ends (EXC_BREAKPOINT in WatchStore.exchange) instead of failing an assertion.
final class WatchStoreTests: XCTestCase {
    private typealias Reply = @convention(block) (Data) -> Void
    private typealias Failed = @convention(block) (NSError) -> Void
    private nonisolated(unsafe) static var answer: Result<Data, NSError> = .success(Data())
    private nonisolated(unsafe) static var originals: [(Method, IMP)] = []

    override func setUp() {
        let reachable: @convention(block) (AnyObject) -> Bool = { _ in true }
        let activated: @convention(block) (AnyObject) -> Int = { _ in WCSessionActivationState.activated.rawValue }
        let send: @convention(block) (AnyObject, Data, @escaping Reply, @escaping Failed) -> Void = { _, _, reply, failed in
            nonisolated(unsafe) let reply = reply, failed = failed
            DispatchQueue.global().async {
                switch Self.answer {
                case .success(let data): reply(data)
                case .failure(let error): failed(error)
                }
            }
        }
        replace(#selector(getter: WCSession.isReachable), reachable)
        replace(#selector(getter: WCSession.activationState), activated)
        replace(#selector(WCSession.sendMessageData(_:replyHandler:errorHandler:)), send)
    }
    override func tearDown() {
        for (method, original) in Self.originals { method_setImplementation(method, original) }
        Self.originals = []
    }
    private func replace(_ name: Selector, _ block: Any) {
        guard let method = class_getInstanceMethod(WCSession.self, name) else { return XCTFail("WCSession has no \(name)") }
        Self.originals.append((method, method_setImplementation(method, imp_implementationWithBlock(block))))
    }

    @MainActor func testTheIPhonesAnswerOnABackgroundQueueShowsItsAgents() async throws {
        let now = Date()
        let summary = CompanionSummary(generatedAt: now, machines: [.init(id: "fake-mac", observedAt: now, connection: .connected,
            projects: [.init(id: "garden", name: "Community garden")],
            items: [.init(id: "agent", projectId: "garden", state: .needsYou, updatedAt: now, title: "Made-up agent")])])
        Self.answer = .success(try JSONEncoder().encode(WatchReply(outcome: .snapshot, summary: summary)))
        let store = WatchStore()
        await store.refresh()
        XCTAssertEqual(store.summary, summary)
        XCTAssertTrue(store.phoneReachable)
    }
    @MainActor func testAFailedSendOnABackgroundQueueKeepsTheMessagePending() async {
        Self.answer = .failure(NSError(domain: WCErrorDomain, code: WCError.messageReplyTimedOut.rawValue))
        let store = WatchStore()
        let request = WatchRequest(operation: .message, id: UUID(), machineId: "fake-mac", projectId: "garden",
                                   chatId: "agent", text: "Plan the garden", createdAt: Date())
        await store.send(request)
        XCTAssertEqual(store.pending, request)
        XCTAssertEqual(store.note, "Delivery not confirmed. Check again with the same message.")
        XCTAssertFalse(store.busy)
    }
}
