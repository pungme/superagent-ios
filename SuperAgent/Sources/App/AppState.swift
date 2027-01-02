import Foundation
import Observation
import SwiftUI

/// The app's root: paired Macs and a live connection to each while we're on screen.
@MainActor
@Observable
final class AppState {
    private(set) var machines: [PairedMachine]
    private(set) var connections: [String: Connection] = [:]
    /// Remembered, so the app reopens on the Mac you last picked rather than
    /// whichever was paired first.
    var selectedMachineId: String? {
        didSet { UserDefaults.standard.set(selectedMachineId, forKey: "selectedMachine") }
    }
    /// Bumped only when YOU switch Macs (the title menu, Settings), so the
    /// screens stacked on the old Mac's projects can be cleared. A notification
    /// also changes the Mac, but it is navigating to a chat at the same moment,
    /// and clearing on every change would close the chat it just opened.
    private(set) var machineSwitches = 0
    var pushToken: String?

    /// The composer's Model / Mode pills, remembered like the desktop's.
    var preferredModel: String = UserDefaults.standard.string(forKey: "composer.model") ?? "" {
        didSet { UserDefaults.standard.set(preferredModel, forKey: "composer.model") }
    }
    var preferredMode: String = UserDefaults.standard.string(forKey: "composer.mode") ?? "bypassPermissions" {
        didSet { UserDefaults.standard.set(preferredMode, forKey: "composer.mode") }
    }

    var selected: PairedMachine? {
        machines.first { $0.id == selectedMachineId } ?? machines.first
    }

    init(machines: [PairedMachine] = MachineStore.load()) {
        self.machines = machines
        let saved = UserDefaults.standard.string(forKey: "selectedMachine")
        selectedMachineId = machines.contains { $0.id == saved } ? saved : machines.first?.id
        #if DEBUG
        // `-openRealChat <id>`: open that conversation of the paired Mac as the
        // app starts, to profile a heavy one without tapping through to it.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-openRealChat"), i + 1 < args.count { openChatId = args[i + 1] }
        // `-firstScreenHarness`: as on a phone with no Mac paired. What is paired stays stored, and is not dialled.
        if args.contains("-firstScreenHarness") { self.machines = []; selectedMachineId = nil }
        #endif
    }

    /// Switch to another paired Mac by hand.
    func switchTo(_ id: String) {
        guard id != selected?.id else { return }
        selectedMachineId = id
        machineSwitches += 1
    }

    /// Put a made-up Mac in front of the real RootView: the screenshots and the
    /// layout checks use it, and so does the demo in the Welcome screen, which is
    /// how someone without a Mac (App Review, a curious download) can look around.
    func useHarness() {
        // An explicit flag wins even on a phone with a real Mac paired: the
        // point is to look at the app with known contents. Nothing here is
        // written to disk — MachineStore is only touched by add/remove — so the
        // real pairing is still there next launch.
        guard !machines.contains(where: { $0.id == "harness" }) else { return }
        let c = Connection.sidebarHarness()
        // Nothing of the made-up Mac is kept, but for looking at what a second launch shows.
        if ProcessInfo.processInfo.arguments.contains("-keepUnsent") { c.keepUnsentOnDisk() }
        machines = [c.machine]
        #if DEBUG
        // `-twoMacs`: a second one is paired, to look at where they are switched.
        if ProcessInfo.processInfo.arguments.contains("-twoMacs") { var m = c.machine; m.id = "harness-2"; m.name = "Mac mini"; machines.append(m) }
        #endif
        connections[c.machine.id] = c
        selectedMachineId = c.machine.id
        // `-openChat <id>` lands straight in a conversation. Touch injection is
        // not always available on a simulator, and a layout you cannot reach is
        // a layout you cannot check.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-openChat"), i + 1 < args.count { openChatId = args[i + 1] }
        #if DEBUG
        HarnessPlainAsk.start(self, c)
        #endif
        // `-tapNotification <id>`: a notification about that conversation is
        // tapped a few seconds in, as the simulator cannot be sent a real one
        // without notification permission.
        if let i = args.firstIndex(of: "-tapNotification"), i + 1 < args.count {
            let chatId = args[i + 1]
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(3))
                if let info = PushInfo(userInfo: ["sa": Self.harnessPush(chatId, args)]) {
                    self?.openFromPush(info)
                }
            }
        }
    }

    /// `-buriedKey`: the notification is about a request; `-tapNamed <id>` names it, as a newer Mac does.
    private static func harnessPush(_ chatId: String, _ args: [String]) -> [String: Any] {
        var sa: [String: Any] = ["kind": "done", "chatId": chatId]
        #if DEBUG
        if args.contains("-buriedKey") || args.contains("-watchCard") { sa["kind"] = "approval" }
        if let i = args.firstIndex(of: "-tapNamed"), i + 1 < args.count { sa["approvalId"] = args[i + 1] }
        #endif
        return sa
    }

    /// Back to the Welcome screen: the demo's made-up Mac goes, nothing was saved for it.
    func leaveDemo(_ machine: PairedMachine) {
        guard machine.id == "harness" else { return }
        CompanionSummaryPublisher.shared.remove(machineId: machine.id)
        connections[machine.id] = nil
        machines.removeAll { $0.id == machine.id }
        selectedMachineId = machines.first?.id
        if !machines.isEmpty { CompanionSummaryPublisher.shared.start(self) }
    }

    func connection(for machine: PairedMachine) -> Connection {
        if let c = connections[machine.id] { return c }
        let c = Connection(machine: machine)
        c.onChatsChanged = { [weak self] in self?.chatsVersion += 1 }
        connections[machine.id] = c
        return c
    }

    // MARK: Foreground / background

    func becameActive() {
        CompanionSummaryPublisher.shared.start(self)
        // Notifications only make sense once a Mac is paired — ask then, not on first launch.
        // Not for the harness: it is a made-up Mac, and the prompt lands over
        // whatever is being looked at.
        if !machines.isEmpty, machines.first?.id != "harness" {
            Task { await PushDelegate.requestAuthorization() }
        }
        for m in machines {
            let c = connection(for: m)
            // The harness has no Mac to dial. Left to try, it spends the whole
            // session behind a "could not be found" banner.
            if m.id == "harness" { continue }
            c.connect()
            c.reportPresence(active: true, pushToken: pushToken)
        }
    }

    /// The app is about to be left, and still counts as open: the last moment in which it may start a Live Activity
    /// itself. For work that began since the last look; what begins later, the Mac starts a card for.
    @discardableResult
    func leaving() -> Task<Void, Never>? {
        guard connections.values.contains(where: { $0.state == .connected && $0.workActivityOn }) else { return nil }
        return Task { await WorkActivityFollower.update(self, snapshot: .empty, useSnapshot: false) }
    }

    func wentToBackground() {
        CompanionSummaryPublisher.shared.stop()
        for c in connections.values {
            c.lendList()
            c.reportPresence(active: false)
            c.disconnect()
        }
    }

    // MARK: Pairing / removal

    func add(_ machine: PairedMachine) {
        // Re-pairing the same Mac changes its secret, token or relay: a cached
        // connection would keep using the old record.
        // Its unsent words are on disk and the new one loads them.
        connections[machine.id]?.retire()
        connections[machine.id] = nil
        MachineStore.upsert(machine)
        machines = MachineStore.load()
        selectedMachineId = machine.id
        let c = connection(for: machine)
        c.connect()
        c.reportPresence(active: true, pushToken: pushToken)
        Task { await PushDelegate.requestAuthorization() }
    }

    func remove(_ machine: PairedMachine) {
        WatchCompanion.shared.invalidate(machineId: machine.id)
        let last = WorkActivityFollower.farewell(to: machine.id)
        // Retired first, so nothing it still finishes writes into the folder taken away below.
        connections[machine.id]?.retire(saying: last)
        connections[machine.id] = nil
        MachineStore.remove(id: machine.id)
        OfflineCache.remove(machine.id)
        ShareSnapshot.remove(machineId: machine.id)
        TypedAnswers.forget(machine: machine.id)
        CompanionSummaryPublisher.shared.remove(machineId: machine.id)
        machines = MachineStore.load()
        if selectedMachineId == machine.id { selectedMachineId = machines.first?.id }
        if !machines.isEmpty { CompanionSummaryPublisher.shared.start(self) }
    }

    /// A notification was tapped: switch to that Mac and remember where to go.
    var openChatId: String?
    /// An agent opened from its Needs you card: its conversation shows the open request (the
    /// question or the permission) at once, highlighted. Cleared by the chat once shown.
    var focusRequestChatId: String?
    var summaryRequest: RequestToAnswer?
    /// What a tapped widget counted on other Macs than the one that opened.
    var summaryElsewhere: [SummaryRoute.Elsewhere] = []
    var summaryOverviewOpens = 0
    /// A tap on a Conductor's row of the Live Activity: every session.
    var workSessions: WorkSessionsRequest?
    /// Which request that is, when it was named. Set before `focusRequestChatId`, each time.
    var focusRequestId: String?
    /// Bumped when a connection's chat list changes, so a pending push open can retry.
    var chatsVersion = 0
    func openFromPush(_ info: PushInfo) {
        if let id = info.machineId, machines.contains(where: { $0.id == id }) {
            selectedMachineId = id
        } else if let ws = info.workspaceId, let m = machines.first(where: { connections[$0.id]?.tree.flatMap(\.workspaces).contains { $0.id == ws } ?? false }) {
            selectedMachineId = m.id
        }
        // An agent that asks: its chat shows the request, wherever it stands in it.
        if info.kind == "approval" {
            focusRequestId = info.approvalId
            focusRequestChatId = info.chatId
        }
        openChatId = info.chatId
    }

    func registerPushToken(_ token: String) {
        pushToken = token
        for c in connections.values where c.state == .connected {
            c.reportPresence(active: true, pushToken: token)
        }
    }
}
