import Foundation
import Testing
@testable import SuperAgent

struct DiagnosticReportsTests {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func write(_ dir: URL, _ index: Int, kind: String = "hang", body: [String: Any] = ["seconds": 1.5]) throws -> URL {
        let url = dir.appendingPathComponent("\(1_800_000_000_000 + index)__\(kind)__id-\(index).json")
        try JSONSerialization.data(withJSONObject: body).write(to: url)
        return url
    }
    @Test func oversizedNewestRetainsEvidenceAndValidJSON() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        _ = try write(dir, 1)
        let url = try write(dir, 2, kind: "metrickit", body: [
            "at": "2027-01-01", "app": "1.0.19 (422)", "seconds": 1.8,
            "reason": "watchdog", "trail": (0..<40).map { "step-\($0)" },
            "crashDiagnostics": [["callStackTree": ["callStacks": [
                ["threadAttributed": false, "callStackRootFrames": [String(repeating: "unrelated", count: 100_000)]],
                ["threadAttributed": true, "callStackRootFrames": ["SwiftUI.layout", "ChatView"]]
            ]]]]
        ])
        #expect(try Data(contentsOf: url).count > 300_000)
        let body = try DiagnosticReports.body(url)
        let object = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(object["shortened"] as? Bool == true)
        for value in ["1.0.19 (422)", "2027-01-01", "watchdog", "SwiftUI.layout", "step-39", "1.8"] {
            #expect(body.contains(value))
        }
        #expect(!body.contains("unrelated"))
        let report = DiagnosticReports(directory: dir).report(since: 0, header: "now\n", limit: 300_000)
        #expect(report.utf8.count <= 300_000)
        #expect(report.range(of: "metrickit")!.lowerBound < report.range(of: "--- hang")!.lowerBound)
    }
    @Test func copyBudgetAndSinceAreHonoured() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<80 { _ = try write(dir, i, body: ["seconds": 1, "trail": [String(repeating: "😀", count: 20_000)]]) }
        let report = DiagnosticReports(directory: dir).report(since: 0, header: "now\n", limit: 300_000)
        #expect(report.utf8.count <= 300_000)
        #expect(report.contains("shortened"))
        #expect(DiagnosticReports(directory: dir).report(since: 1_900_000_000, header: "now", limit: 300_000) == "now")
    }
    actor Received {
        var ids: [String] = []
        func add(_ id: String) { ids.append(id) }
    }
    @Test func eightyReportsDrainNewestFirstAndAreNotResent() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<80 { _ = try write(dir, i, kind: i == 79 ? "exit" : "hang") }
        let received = Received()
        let delivery = DiagnosticDelivery()
        await delivery.upload(from: dir, pause: {}) { _, id, _ in await received.add(id) }
        #expect(await received.ids == (0..<80).reversed().map { "id-\($0)" })
        #expect(DiagnosticReports(directory: dir).pending.isEmpty)
        await delivery.upload(from: dir, pause: {}) { _, id, _ in await received.add(id) }
        #expect(await received.ids.count == 80)
        #expect(DiagnosticReports(directory: dir).files.count == 80)
    }
    @Test func rejectionDoesNotBlockOlderReportsAndDisconnectRetries() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<3 { _ = try write(dir, i) }
        let received = Received()
        let delivery = DiagnosticDelivery()
        await delivery.upload(from: dir, pause: {}) { _, id, _ in
            if id == "id-2" { throw DiagnosticDelivery.Failure.rejected }
            if id == "id-0" { throw CancellationError() }
            await received.add(id)
        }
        #expect(await received.ids == ["id-1"])
        #expect(DiagnosticReports(directory: dir).pending.count == 2)
        await delivery.upload(from: dir, pause: {}) { _, id, _ in await received.add(id) }
        #expect(await received.ids == ["id-1", "id-2", "id-0"])
    }
    @Test func reconnectWaitsForInFlightFailureThenDrains() async throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        _ = try write(dir, 1)
        let delivery = DiagnosticDelivery()
        let started = Received()
        let received = Received()
        let first = Task {
            await delivery.upload(from: dir, pause: {}) { _, _, _ in
                await started.add("started")
                try await Task.sleep(for: .milliseconds(200))
                throw CancellationError()
            }
        }
        for _ in 0..<100 where await started.ids.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await started.ids == ["started"])
        await delivery.upload(from: dir, pause: {}) { _, id, _ in await received.add(id) }
        await first.value
        #expect(await received.ids == ["id-1"])
        #expect(DiagnosticReports(directory: dir).pending.isEmpty)
    }
    @Test func repeatedAcknowledgementIsSafe() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write(dir, 0)
        let reports = DiagnosticReports(directory: dir)
        try reports.markSent(url)
        try reports.markSent(url)
        #expect(reports.files.count == 1)
    }
}
