import ActivityKit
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
    private var lastReload = Date.distantPast
    private weak var app: AppState?
    private let runKey = "widgets.lastAutomaticRun"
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
    func stop() { generation += 1; polling?.cancel(); polling = nil }

    func remove(machineId: String) {
        // In-flight RPCs may complete after unpair; generation prevents writing them back.
        stop()
        UserDefaults.standard.removeObject(forKey: runKey)
        try? CompanionSummaryStore.remove(machineId: machineId)
        lastPayload = nil
        NotificationCenter.default.post(name: CompanionSummary.didChange, object: CompanionSummaryStore.load())
        WidgetCenter.shared.reloadAllTimelines()
        Task { await endActivities(immediate: true) }
    }

    private func refresh(_ app: AppState, generation expected: Int) async {
        let previews = await UNUserNotificationCenter.current().notificationSettings().showPreviewsSetting
        let titles = Self.showsTitles(chosen: UserDefaults.standard.bool(forKey: Self.titlesKey), previews: previews)
        guard !Task.isCancelled, generation == expected else { return }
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
            await endActivities(immediate: true)
            return
        }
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
        if Date().timeIntervalSince(lastReload) >= 30 || lastPayload == nil || connectionChanged {
            WidgetCenter.shared.reloadAllTimelines()
            lastReload = Date()
        }
        lastPayload = snapshot
        NotificationCenter.default.post(name: CompanionSummary.didChange, object: snapshot)
        await updateActivity(snapshot)
    }

    /// Off takes the titles away at once; on reads them again from the Mac.
    func titlesChanged() {
        lastPayload = nil
        lastReload = .distantPast
        if let app { start(app) }
    }
    func settingsChanged() async {
        if !Self.activityEnabled { await endActivities(immediate: true) }
        else if let lastPayload { UserDefaults.standard.removeObject(forKey: runKey); await updateActivity(lastPayload) }
    }
    private func updateActivity(_ snapshot: CompanionSummary) async {
        guard Self.activityEnabled else { await endActivities(immediate: true); return }
        // Partial / failed reads never announce completion.
        guard !snapshot.machines.isEmpty, snapshot.machines.allSatisfy({ $0.isFresh(at: Date()) }) else { return }
        let items = snapshot.machines.flatMap(\.items)
        let working = items.filter { $0.state == .working }
        let needs = items.filter { $0.state == .needsYou }
        let target = snapshot.machines.lazy.compactMap { m -> URL? in
            guard let item = m.items.first(where: { $0.state == .needsYou }) ?? m.items.first(where: { $0.state == .working }) else { return nil }
            return CompanionSummary.route(machineId: m.id, item: item)
        }.first
        let progress = working.count == 1 ? working.first : nil
        let state = WorkActivityAttributes.ContentState(needsYou: needs.count, working: working.count,
            ready: items.filter { $0.state == .ready }.count, observedAt: snapshot.generatedAt,
            completedSteps: progress?.completedSteps, totalSteps: progress?.totalSteps, route: target)
        let content = ActivityContent(state: state, staleDate: snapshot.generatedAt.addingTimeInterval(120))
        if working.isEmpty && needs.isEmpty {
            UserDefaults.standard.removeObject(forKey: runKey)
            await endActivities(immediate: false)
            return
        }
        let run = snapshot.machines.flatMap { m in
            m.items.filter { $0.state == .working || $0.state == .needsYou }
                .map { SummaryPresentation.key(m.id, $0.id) }
        }.sorted().joined(separator: "|")
        let activities = Activity<WorkActivityAttributes>.activities
        if let activity = activities.first {
            await activity.update(content)
            for duplicate in activities.dropFirst() { await duplicate.end(nil, dismissalPolicy: .immediate) }
        } else if UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled {
            // A dismissed activity stays dismissed for this set of work, including across relaunches.
            guard UserDefaults.standard.string(forKey: runKey) != run else { return }
            if (try? Activity.request(attributes: WorkActivityAttributes(startedAt: Date()), content: content, pushType: nil)) != nil {
                UserDefaults.standard.set(run, forKey: runKey)
            }
        }
    }
    private func endActivities(immediate: Bool) async {
        for activity in Activity<WorkActivityAttributes>.activities {
            var state = activity.content.state
            state.ended = true; state.working = 0; state.needsYou = 0
            await activity.end(ActivityContent(state: state, staleDate: nil),
                               dismissalPolicy: immediate ? .immediate : .after(Date().addingTimeInterval(60)))
        }
    }
}
