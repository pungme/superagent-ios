import Foundation
import UIKit
import UserNotifications
import WidgetKit

@MainActor
final class CompanionSummaryPublisher {
    static let shared = CompanionSummaryPublisher()
    private var polling: Task<Void, Never>?
    private var generation = 0
    private var lastPayload: CompanionSummary?
    private var redraw = WidgetRedraw()
    private weak var app: AppState?
    static let activityKey = "widgets.liveActivityEnabled"
    static var activityEnabled: Bool {
        UserDefaults.standard.object(forKey: activityKey) as? Bool ?? true
    }

    static let titlesKey = "widgets.showTitles"
    /// Titles only when the person turned them on here and iOS may show previews at all.
    static func showsTitles(chosen: Bool, previews: UNShowPreviewsSetting) -> Bool { chosen && previews != .never }
    /// The demo's made-up Mac is never published: a widget must not show it as a real one.
    static func published(_ machines: [PairedMachine]) -> [PairedMachine] { machines.filter { $0.id != "harness" } }

    func start(_ app: AppState) {
        stop()
        self.app = app
        let current = generation
        polling = Task { [weak app] in
            while !Task.isCancelled, let app {
                await refresh(app, generation: current)
                // A short visit must be enough to refresh after the foreground connection opens.
                let reconnecting = app.connections.values.contains { $0.state == .connecting || $0.state == .idle }
                try? await Task.sleep(for: .seconds(reconnecting ? 3 : 45))
            }
        }
    }
    /// Something a widget or the Live Activity may still show as waiting is over: read the Mac now, not in 45 s.
    func readAgain() {
        guard let app, polling != nil else { return }
        redraw.asked = true
        start(app)
    }
    func stop() { generation += 1; polling?.cancel(); polling = nil }

    func remove(machineId: String) {
        // In-flight RPCs may complete after unpair; generation prevents writing them back.
        stop()
        WorkActivityFollower.forgetRun()
        CardKeys.forget(machineId: machineId)
        try? CompanionSummaryStore.remove(machineId: machineId)
        lastPayload = nil
        NotificationCenter.default.post(name: CompanionSummary.didChange, object: CompanionSummaryStore.load())
        WidgetCenter.shared.reloadAllTimelines()
        Task { await WorkActivityFollower.end(app, immediate: true, off: false) }
    }

    private func refresh(_ app: AppState, generation expected: Int) async {
        let previews = await UNUserNotificationCenter.current().notificationSettings().showPreviewsSetting
        let titles = Self.showsTitles(chosen: UserDefaults.standard.bool(forKey: Self.titlesKey), previews: previews)
        guard !Task.isCancelled, generation == expected else { return }
        let onCard = Self.showsTitles(chosen: UserDefaults.standard.bool(forKey: WorkActivityFollower.titlesKey), previews: previews)
        if onCard { WorkActivityFollower.titles = true } else { await WorkActivityFollower.hideTitles() }
        await WorkActivityFollower.showProjects(Self.showsTitles(chosen: WorkActivityFollower.projectsChosen, previews: previews))
        let saved = CompanionSummaryStore.load()
        var snapshot = saved.titled(titles)
        let machines = Self.published(app.machines)
        let paired = Set(machines.map(\.id))
        snapshot.machines.removeAll { !paired.contains($0.id) }
        // What may no longer be shown goes at once, without waiting for a Mac to answer.
        if snapshot != saved, !(snapshot.machines.isEmpty && saved.machines.isEmpty) {
            try? CompanionSummaryStore.save(snapshot)
            NotificationCenter.default.post(name: CompanionSummary.didChange, object: snapshot)
            WidgetCenter.shared.reloadAllTimelines()
        }
        guard !machines.isEmpty else {
            lastPayload = nil
            await WorkActivityFollower.end(app, immediate: true)
            return
        }
        // Give the card its own fresh read before potentially slow or failed per-project widget reads.
        // Reconnecting a card's push token must not depend on loading every project's agents.
        // The saved snapshot is not a new observation: the early read uses only activity.facts.
        await WorkActivityFollower.update(app, snapshot: snapshot, useSnapshot: false)
        guard !Task.isCancelled, generation == expected else { return }
        for machine in machines {
            let c = app.connection(for: machine)
            let previous = snapshot.machines.first { $0.id == machine.id }
            var slice = previous ?? .init(id: machine.id, observedAt: .distantPast, connection: .unknown, projects: [], items: [])
            if c.state == .connected {
                // Unlike the UI's optimistic fallback, a snapshot must know the RPC succeeded.
                do {
                    struct Overview: Decodable { var projects: [WireConductorOverview] }
                    let rows = try await c.rpc("conductor.overview", as: Overview.self).projects
                    var projects: [CompanionSummary.Project] = []
                    var items: [CompanionSummary.Item] = []
                    for row in rows {
                        try Task.checkCancellation()
                        let state = try await c.conductorState(workspaceId: row.workspaceId)
                        projects.append(.init(id: row.workspaceId, name: String(row.name.prefix(80)), symbol: "folder"))
                        items += state.sessions.compactMap { CompanionSummaryBuilder.item($0, projectId: row.workspaceId) }
                    }
                    slice = .init(id: machine.id, observedAt: Date(), connection: .connected, projects: projects, items: items)
                } catch { slice.connection = .unknown }
            } else { slice.connection = c.state == .machineOffline ? .offline : .unknown }
            guard !Task.isCancelled, generation == expected else { return }
            snapshot.machines.removeAll { $0.id == machine.id }
            snapshot.machines.append(slice)
        }
        guard !Task.isCancelled, generation == expected else { return }
        // The choice may have changed while the Macs were answering.
        snapshot = snapshot.titled(titles && UserDefaults.standard.bool(forKey: Self.titlesKey))
        snapshot.generatedAt = Date()
        do { try CompanionSummaryStore.save(snapshot) } catch { return }
        // Foreground writes refresh the file; reload requests are throttled to the polling cadence.
        let connectionChanged = lastPayload?.machines.map(\.connection) != snapshot.machines.map(\.connection)
        if redraw.isDue(now: Date(), changed: lastPayload == nil || connectionChanged) { WidgetCenter.shared.reloadAllTimelines() }
        lastPayload = snapshot
        NotificationCenter.default.post(name: CompanionSummary.didChange, object: snapshot)
        await WorkActivityFollower.update(app, snapshot: snapshot)
    }

    /// Off takes the titles away at once; on reads them again from the Mac.
    func titlesChanged() {
        lastPayload = nil
        redraw = WidgetRedraw()
        if !UserDefaults.standard.bool(forKey: WorkActivityFollower.titlesKey) {
            // Before anything waits: a push may be drawn in between.
            WorkActivityFollower.titles = false
            Task { await WorkActivityFollower.hideTitles() }
        }
        if !WorkActivityFollower.projectsChosen { Task { await WorkActivityFollower.showProjects(false) } }
        if let app { start(app) }
    }
    func settingsChanged() async {
        if !Self.activityEnabled { await WorkActivityFollower.end(app, immediate: true) }
        else {
            // Enabling is an explicit new start, even if no widget refresh has ever succeeded.
            WorkActivityFollower.forgetRun()
            if let app {
                await WorkActivityFollower.update(app, snapshot: lastPayload ?? .empty, useSnapshot: false)
                start(app)
            }
        }
    }
}

/// When the widgets are drawn anew: at most every 30 s, but at once, and one time, after an answer. The app is often left
/// right then, and a widget that still says "waiting" may stand for 15 minutes.
struct WidgetRedraw {
    var asked = false
    private var last = Date.distantPast
    mutating func isDue(now: Date, changed: Bool) -> Bool {
        guard asked || changed || now.timeIntervalSince(last) >= 30 else { return false }
        (asked, last) = (false, now)
        return true
    }
}
