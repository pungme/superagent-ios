import SwiftUI
import UIKit

@main
struct SuperAgentApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    @State private var app: AppState

    init() {
        let app = AppState()
        _app = State(initialValue: app)
        // Here and not on the first screen: iOS may start the app in the background for a card.
        WorkActivityFollower.watch(app)
        // Straight to the Mac on the same Wi-Fi. Set here and not in the share sheet.
        Connection.directEnabled = true
        Connection.inFront = { UIApplication.shared.applicationState == .active }
        #if DEBUG
        // Before any screen asks: `-hangChat <id>` says that conversation froze the app.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-hangChat"), i + 1 < args.count { HangGuard.markForTesting(args[i + 1]) }
        #endif
    }


    var body: some Scene {
        WindowGroup(makeContent: Self.sceneContent(app: app))
    }

    static func sceneContent(app: AppState) -> @Sendable () -> AppSceneRoot {
        // WindowGroup retains its builder in SwiftUI's LazyView, which can run
        // on AsyncRenderer. Construct the view here on the main actor; the
        // sendable builder must only return that value, never read app state.
        let root = AppSceneRoot(app: app)
        return { root }
    }
}

/// Lifecycle and presentation state belong to a View, so SwiftUI schedules
/// their evaluation through its normal dynamic-property / View body machinery.
struct AppSceneRoot: View {
    let app: AppState
    @Environment(\.scenePhase) private var scenePhase
    /// The chosen accent. Theme reads UserDefaults at render time; this is what
    /// makes a change render NOW — the root re-identifies and everything below
    /// re-evaluates with the new colour.
    @AppStorage("accent") private var accent = ""
    /// Something was shared into the inbox; ask where it should go.
    @State private var shareInboxShown = false
    /// After a crash or a long freeze (TestFlight builds): what to say, and Copy Report.
    @State private var crashNote: String?


    /// Shares the sheet aimed but could not deliver (Mac unreachable at the
    /// time): send them now, silently — the user already said where. Again on
    /// every reconnect (Connection.onConnected), so a Mac that wakes while
    /// the app is open gets them without the app being reopened.
    private func deliverQueuedShares() {
        Connection.onConnected = { conn in
            // Its chat was deleted meanwhile: ask where it goes instead.
            Task { if await ShareDelivery.deliverWaiting(via: conn), app.selected != nil { shareInboxShown = true } }
        }
        let waiting = Set(ShareInbox.items().compactMap { $0.workspaceId == nil ? nil : $0.machineId })
        for machine in app.machines where waiting.contains(machine.id) {
            let conn = app.connection(for: machine)
            conn.connect()
            Task {
                guard await conn.waitUntilConnected() else { return }
                if await ShareDelivery.deliverWaiting(via: conn), app.selected != nil { shareInboxShown = true }
            }
        }
    }

    var body: some View {
        Group {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-scrollHarness") {
                NavigationStack { ChatHarness() }
            } else if ProcessInfo.processInfo.arguments.contains("-remoteHarness") {
                // Control this Mac, with a made-up Mac behind it.
                RemoteHarness()
            } else if ProcessInfo.processInfo.arguments.contains("-sidebarHarness") {
                // The real RootView, with a made-up Mac behind it: the point
                // is to look at the actual layout, not a copy of it.
                RootView().onAppear { app.useHarness(); TouchProbe.start(); GlideProbe.watchList() }
            } else {
                RootView()
            }
            #else
            RootView()
            #endif
        }
            .forcedWidthForChecks()
            .background(FingerDown.Watch())
            .id(accent)
            .environment(app)
            // App Store renewals reach the relay from here, so Plus doesn't lapse at the end of a period.
            .task { await PlusStore.forwardRenewals { app.machines.map(\.id) } }
            .task { await WatchCompanion.shared.publishWhileActive() }
            .onAppear {
                WatchCompanion.shared.start(app)
                PushDelegate.app = app
                _ = AppIcon.shared   // tells the share sheet which icon this phone wears
                HangGuard.shared.start()
                // Asked a little after launch: MetricKit hands over its
                // reports shortly after the app starts.
                if PhoneDiagnostics.asksAfterCrash {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        let since = UserDefaults.standard.double(forKey: "diagnostics.askedAt")
                        if let note = PhoneDiagnostics.worthAsking(since: since) { crashNote = note }
                    }
                }
                #if DEBUG
                // `-freezeOnce`: hold the main thread 1.5 s, to see the freeze log write it down.
                if ProcessInfo.processInfo.arguments.contains("-freezeOnce") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Thread.sleep(forTimeInterval: 1.5) }
                }
                // `-freezeLong`: a stall long enough for the stack samples (HangGuard) to be taken.
                if ProcessInfo.processInfo.arguments.contains("-freezeLong") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        let until = Date().addingTimeInterval(7)
                        var n = 0.0
                        while Date() < until { n += sin(n) + 1 }   // busy, not asleep: a stack worth reading
                    }
                }
                #endif
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active:
                    PushDelegate.app = app
                    app.becameActive()
                    // Back after a freeze that iOS did not end: ask now, not
                    // only on the next fresh start (which may be days away).
                    if PhoneDiagnostics.asksAfterCrash, crashNote == nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            let since = UserDefaults.standard.double(forKey: "diagnostics.askedAt")
                            if crashNote == nil, let note = PhoneDiagnostics.worthAsking(since: since) { crashNote = note }
                        }
                    }
                    deliverQueuedShares()
                    // Only undecided items ask; anything the share sheet
                    // already aimed goes out above without a question.
                    if app.selected != nil && ShareInbox.items().contains(where: { $0.workspaceId == nil }) {
                        shareInboxShown = true
                    }
                case .inactive: app.leaving()
                case .background: app.wentToBackground()
                default: break
                }
            }
            .alert("Something went wrong", isPresented: Binding(get: { crashNote != nil }, set: { if !$0 { crashNote = nil } })) {
                Button("Copy Report") {
                    let since = UserDefaults.standard.double(forKey: "diagnostics.askedAt")
                    UIPasteboard.general.string = PhoneDiagnostics.report(since: since)
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "diagnostics.askedAt")
                }
                Button("Not Now", role: .cancel) {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "diagnostics.askedAt")
                }
            } message: {
                Text((crashNote ?? "") + " Copy the report to send it along. It says what was on screen and where the app was stuck, not what your chats say.")
            }
            .sheet(isPresented: $shareInboxShown) {
                if let machine = app.selected {
                    ShareInboxSheet(connection: app.connection(for: machine))
                }
            }
    }
}

extension View {
    /// `-forceWidth 300` (debug builds): the whole app in a column that wide, centred, so the narrow widths of the
    /// folded iPhone Duo's outer screen can be checked on any simulator (the Duo cannot fold in the simulator).
    @ViewBuilder func forcedWidthForChecks() -> some View {
        #if DEBUG
        let w = UserDefaults.standard.double(forKey: "forceWidth")
        if w > 0 {
            self.frame(width: w).frame(maxWidth: .infinity).background(Color.black.ignoresSafeArea())
        } else { self }
        #else
        self
        #endif
    }
}
