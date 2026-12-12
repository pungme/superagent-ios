import XCTest
@testable import SuperAgent

final class RelayImageCacheTests: XCTestCase {
    private var dir: URL!
    private var saved: URL?

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("relay-img-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saved = RelayImageCache.root
        RelayImageCache.root = dir
    }

    override func tearDown() {
        RelayImageCache.root = saved
        try? FileManager.default.removeItem(at: dir)
    }

    func testKeyIsPerMachineChatAndPath() {
        let a = RelayImageCache.key(machine: "m", chatId: "c", path: "/x.png")
        XCTAssertEqual(a, RelayImageCache.key(machine: "m", chatId: "c", path: "/x.png"))
        XCTAssertNotEqual(a, RelayImageCache.key(machine: "m", chatId: "d", path: "/x.png"))
        XCTAssertNotEqual(a, RelayImageCache.key(machine: "n", chatId: "c", path: "/x.png"))
    }

    func testSecondLookComesFromThePhoneEvenAfterMemoryIsGone() async throws {
        let key = RelayImageCache.key(machine: "m", chatId: "c", path: "/shot.png")
        XCTAssertNil(RelayImageCache.get(key))
        let bytes = Data(repeating: 7, count: 5000)
        RelayImageCache.set(key, bytes)
        XCTAssertEqual(RelayImageCache.get(key), bytes)
        // The write is off the main actor; wait for the file, then drop the memory copy
        // (as a relaunch would) and read what the disk holds.
        let file = dir.appendingPathComponent(key)
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testTrimDropsOldestFirstAndKeepsBudget() throws {
        for i in 0..<5 {
            let u = dir.appendingPathComponent("f\(i)")
            try Data(repeating: 1, count: 1000).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i) * 100)], ofItemAtPath: u.path)
        }
        RelayImageCache.trim(budget: 2500)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path))
        XCTAssertEqual(left, ["f3", "f4"])
    }
}
