import Foundation

/// Disk work and bounded payloads shared by Copy Report and background delivery.
/// Only reads diagnostics the app already records; never reads a transcript.
struct DiagnosticReports: Sendable {
    let directory: URL
    static let payloadLimit = 64_000

    private func files(in location: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    var files: [URL] {
        (pending + files(in: directory.appendingPathComponent("sent")))
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    var pending: [URL] { files(in: directory) }

    func markSent(_ url: URL) throws {
        let fm = FileManager.default
        let sent = directory.appendingPathComponent("sent", isDirectory: true)
        try fm.createDirectory(at: sent, withIntermediateDirectories: true)
        let target = sent.appendingPathComponent(url.lastPathComponent)
        // A previous acknowledgement may have moved the same report already.
        if fm.fileExists(atPath: target.path) {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        } else {
            try fm.moveItem(at: url, to: target)
        }
    }

    static func fields(_ url: URL) -> (kind: String, id: String)? {
        let p = url.deletingPathExtension().lastPathComponent.components(separatedBy: "__")
        guard p.count == 3 else { return nil }
        return (p[1], p[2])
    }

    static func body(_ url: URL, limit: Int = payloadLimit) throws -> String {
        let data = try Data(contentsOf: url)
        if data.count <= limit { return String(decoding: data, as: UTF8.self) }
        let object = try JSONSerialization.jsonObject(with: data)
        // MetricKit carries nested frame trees, including other threads. Prefer the
        // attributed thread; bound both branching and depth rather than slicing JSON.
        func bounded(_ value: Any, width: Int, depth: Int = 0, key: String = "") -> Any {
            if let s = value as? String { return String(s.prefix(width * 64)) }
            guard depth < 24 else { return "(deeper frames shortened)" }
            if let a = value as? [Any] {
                let attributed = a.filter { ($0 as? [String: Any])?["threadAttributed"] as? Bool == true }
                let selected = attributed.isEmpty ? a : attributed
                let items = key == "trail" ? Array(selected.suffix(width * 2)) : Array(selected.prefix(width))
                return items.map { bounded($0, width: width, depth: depth + 1) }
            }
            if let d = value as? [String: Any] {
                return d.reduce(into: [String: Any]()) { result, pair in
                    result[pair.key] = bounded(pair.value, width: width, depth: depth + 1, key: pair.key)
                }
            }
            return value
        }
        let keys = ["at", "app", "device", "os", "seconds", "ongoing", "what", "reason", "context", "trail", "stacks",
                    "timeStampBegin", "timeStampEnd", "metaData", "hangDiagnostics", "crashDiagnostics", "cpuExceptionDiagnostics", "diskWriteExceptionDiagnostics"]
        let original = object as? [String: Any] ?? [:]
        for width in [16, 8, 4, 2, 1] {
            var summary = original.filter { keys.contains($0.key) }.reduce(into: [String: Any]()) { result, pair in
                result[pair.key] = bounded(pair.value, width: width, key: pair.key)
            }
            summary["shortened"] = true
            summary["originalBytes"] = data.count
            summary["kind"] = fields(url)?.kind ?? "unknown"
            let encoded = try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys])
            if encoded.count <= limit { return String(decoding: encoded, as: UTF8.self) }
        }
        // Tiny caller budgets still explicitly identify what could not fit.
        return "{\"shortened\":true}"
    }

    func report(since: Double, header: String, limit: Int) -> String {
        var out = header
        let eligible = files.filter { (Double($0.lastPathComponent.components(separatedBy: "__")[0]) ?? 0) / 1000 > since }
        for (index, url) in eligible.enumerated() {
            let label = "\n--- \(Self.fields(url)?.kind ?? "unknown") ---\n"
            let remaining = limit - out.utf8.count - label.utf8.count - 100
            guard remaining >= 128 else {
                out += "\n(\(eligible.count - index) older reports left out: copy limit)\n"
                break
            }
            let body = (try? Self.body(url, limit: min(Self.payloadLimit, remaining)))
                ?? "{\"unreadable\":true}"
            out += label + body + "\n"
        }
        return out
    }
}

/// One uploader across connections: actor isolation keeps disk reads off the UI
/// and prevents two welcomes from sending the same queue concurrently.
actor DiagnosticDelivery {
    static let shared = DiagnosticDelivery()
    enum Failure: Error { case rejected }
    private var running = false

    func upload(from directory: URL,
                pause: @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(500)) },
                send: @Sendable (String, String, String) async throws -> Void) async {
        // A reconnect can arrive while the old RPC is failing. Wait for that
        // attempt to finish, then re-read disk; do not lose the new welcome.
        while running {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        running = true
        defer { running = false }
        let reports = DiagnosticReports(directory: directory)
        for url in reports.pending {
            guard !Task.isCancelled else { return }
            guard let fields = DiagnosticReports.fields(url),
                  let body = try? DiagnosticReports.body(url) else { continue }
            do {
                // At most one bounded report per half second, leaving room for
                // chat traffic even on the relay; the whole backlog drains here.
                try await pause()
                try await send(fields.kind, fields.id, body)
                try reports.markSent(url)
            } catch Failure.rejected {
                // An older Mac may not know exit reports. Keep it, but let the
                // rest through during this connection instead of blocking forever.
                continue
            } catch { return } // No acknowledgement: keep it for reconnect.
        }
    }
}
