import Foundation
import Observation

/// Phone work package E. This Mac and your day: settings, statistics, calendar, routines (rows 8, 13, 19, 21, 22, 23, 26, 27).
/// The Mac's side is desktop `main/companion/mac-settings.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.macSettingsState` holds the one copy.
@MainActor
@Observable
final class MacSettingsState {
    var notifications: WireNotifications?
    var awake: WireAwake?
    var limits: WireLimits?
    var update: WireUpdate?
    var order: WireAccountsOrder?
    /// The version the Mac is restarting into, the one it had, since when, and whether it has gone quiet since.
    var restarting: (version: String, from: String, since: Date, dropped: Bool)?
    /// The Mac came back without the update: the version it still has.
    var notInstalled: String?
    /// The update Settings asks about before it installs, and what to say when something there failed.
    var confirming: WireUpdate?
    var error: String?
    /// The sidebar's notice was tapped: Settings scrolls to the update.
    var showUpdate = false
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.macSettings`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var macSettingsLevel: Int { info?.packages?.macSettings ?? 0 }

    private func mac<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type = JSONValue.self) async throws -> T {
        #if DEBUG
        if machine.id == "harness" { return try JSONDecoder().decode(T.self, from: try harnessUpdate("mac." + method)) }
        #endif
        return try await rpc("mac." + method, .object(params), as: T.self)
    }

    // MARK: Settings of the Mac

    /// What Settings shows of the Mac, read together.
    func loadMacSettings() async {
        guard macSettingsLevel >= 1 else { return }
        let s = macSettingsState
        async let n = try? mac("notifications", as: WireNotifications.self)
        async let a = try? mac("awake", as: WireAwake.self)
        async let l = try? mac("limits", as: WireLimits.self)
        async let u = try? mac("update", as: WireUpdate.self)
        let got = await (n, a, l, u)
        if let v = got.0 { s.notifications = v }
        if let v = got.1 { s.awake = v }
        if let v = got.2 { s.limits = v }
        if let v = got.3 { s.update = v }
    }

    func setNotifications(_ change: [String: JSONValue]) async throws {
        macSettingsState.notifications = try await mac("notifications", change, as: WireNotifications.self)
    }
    func setAwake(_ change: [String: JSONValue]) async throws {
        macSettingsState.awake = try await mac("awake", change, as: WireAwake.self)
    }
    func setLimits(_ change: [String: JSONValue]) async throws {
        macSettingsState.limits = try await mac("limits", change, as: WireLimits.self)
    }

    /// "Check for updates": the Mac starts looking and says where it stands (`macSettingsLevel` 2).
    func checkForUpdate() async throws {
        macSettingsState.notInstalled = nil
        macSettingsState.update = try await mac("updateCheck", as: WireUpdate.self)
    }

    func loadUpdate() async {
        guard macSettingsLevel >= 1 else { return }
        guard let u = try? await mac("update", as: WireUpdate.self) else {
            macSettingsState.restarting?.dropped = true
            return
        }
        let s = macSettingsState
        s.update = u
        if let v = s.notInstalled, u.current != v { s.notInstalled = nil }
        guard let r = s.restarting else { return }
        // Back with the old version: at once when the Mac was gone in between, else after the time a restart takes.
        let waited = Date.now.timeIntervalSince(r.since)
        if u.current != r.from {
            s.restarting = nil
        } else if waited > 180 || (r.dropped && waited > 20) {
            s.restarting = nil
            s.notInstalled = u.current
        }
    }
    /// `version`: the one the person was shown. The Mac refuses any other.
    func installUpdate(_ version: String) async throws {
        let from = macSettingsState.update?.current ?? info?.appVersion ?? ""
        macSettingsState.notInstalled = nil
        do { _ = try await mac("updateInstall", ["version": .string(version)]) }
        // The link may go before the answer does: the restart has begun.
        catch let e as RpcError where e.code == RpcError.dropped {}
        macSettingsState.restarting = (version, from, .now, false)
    }

    func loadAccountsOrder() async throws {
        macSettingsState.order = try await mac("accountsOrder", as: WireAccountsOrder.self)
    }
    func setAccountsOrder(_ change: [String: JSONValue]) async throws {
        macSettingsState.order = try await mac("accountsOrder", change, as: WireAccountsOrder.self)
        // The account a new chat starts on may be another one now.
        Task { await loadAccounts() }
    }

    func statistics(days: Int) async throws -> WireStatistics {
        try await mac("statistics", ["days": .number(Double(days))], as: WireStatistics.self)
    }

    func connections(again: Bool = false) async throws -> WireConnections {
        try await mac("connections", again ? ["again": .bool(true)] : [:], as: WireConnections.self)
    }

    // MARK: Skills

    func skills(provider: String, workspaceId: String?) async throws -> [WireSkill] {
        guard let workspaceId else { return try await listSkills(provider: provider) }
        return try await rpc("skills.list", .object(["provider": .string(provider), "workspaceId": .string(workspaceId)]), as: [WireSkill].self)
    }
    private func skillPlace(_ provider: String, _ workspaceId: String?) -> [String: JSONValue] {
        var p: [String: JSONValue] = ["provider": .string(provider)]
        if let workspaceId { p["workspaceId"] = .string(workspaceId) }
        return p
    }
    /// The Mac reads the link and checks it. Nothing is written yet.
    func prepareSkill(url: String, provider: String, workspaceId: String?) async throws -> WireSkillPreview {
        try await mac("skillPrepare", skillPlace(provider, workspaceId).merging(["url": .string(url)]) { $1 }, as: WireSkillPreview.self)
    }
    func installSkill(token: String, project: Bool, onConflict: String) async throws {
        _ = try await mac("skillInstall", ["token": .string(token), "where": .string(project ? "project" : "global"), "onConflict": .string(onConflict)])
    }
    func removeSkill(_ s: WireSkill, provider: String, workspaceId: String?) async throws {
        _ = try await mac("skillRemove", skillPlace(provider, workspaceId)
            .merging(["name": .string(s.name), "scope": .string(s.scope), "kind": .string(s.kind)]) { $1 })
    }

    // MARK: Calendar

    /// Events from the first day up to, not on, the last.
    func calendar(from: Date, to: Date) async throws -> [WireCalendarEvent] {
        try await mac("calendar", ["from": .string(MacDay.day(from)), "to": .string(MacDay.day(to))], as: [WireCalendarEvent].self)
    }
    func saveEvent(_ draft: EventDraft) async throws {
        _ = try await mac("calendarSave", draft.params)
    }
    func removeEvent(_ id: String) async throws {
        _ = try await mac("calendarRemove", ["id": .string(id)])
    }

    // MARK: Routines

    func addRoutine(key: String, workspaceId: String, prompt: String, minutes: Int) async throws {
        _ = try await mac("routineSave", ["key": .string(key), "workspaceId": .string(workspaceId), "prompt": .string(prompt), "intervalMinutes": .number(Double(minutes))])
    }
    func changeRoutine(_ id: String, prompt: String?, minutes: Int?) async throws {
        var p: [String: JSONValue] = ["id": .string(id)]
        if let prompt { p["prompt"] = .string(prompt) }
        if let minutes { p["intervalMinutes"] = .number(Double(minutes)) }
        _ = try await mac("routineSave", p)
    }
    func removeRoutine(_ id: String) async throws {
        _ = try await mac("routineRemove", ["id": .string(id)])
    }
    func routineRuns(_ id: String) async throws -> [WireRoutineRun] {
        try await mac("routineRuns", ["id": .string(id)], as: [WireRoutineRun].self)
    }
}

extension Error {
    /// What went wrong, in the Mac's words where it said them.
    var plainWords: String {
        switch (self as? RpcError)?.code {
        case RpcError.dropped, "timeout": "The Mac did not answer. Check the connection and try again."
        case RpcError.notConnected.code where (self as? RpcError) == .notConnected: "Not connected to the Mac."
        case "bad-params" where (self as? RpcError)?.message.hasPrefix("[") == true: "The Mac did not accept that."
        default: (self as? RpcError)?.message ?? localizedDescription
        }
    }
}
