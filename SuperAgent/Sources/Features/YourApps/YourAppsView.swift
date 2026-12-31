import SwiftUI

/// The line in the sidebar's list, above Conductor as on the Mac. Nothing at all from a Mac that does not offer it.
struct YourAppsRow: View {
    let connection: Connection
    @Environment(\.inSidebar) private var inSidebar
    var body: some View {
        if YourApps.offered(connection) {
            Section {
                Button {
                    Haptics.tap()
                    YourApps.of(connection).isOpen = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2").superFont(15).foregroundStyle(Theme.textSecondary).frame(width: 22)
                        Text("Your agents").superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.hoverPlain)
                .listRowBackground(inSidebar ? Color.clear : Theme.card)
                .listRowInsets(EdgeInsets(top: 2, leading: 26, bottom: 2, trailing: 12))
                .accessibilityIdentifier("your-apps")
            }
        }
    }
}

/// On the sidebar's list: the screen itself, and what still waits for the Mac from an earlier time.
struct YourAppsLayer: ViewModifier {
    let connection: Connection
    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { YourApps.offered(connection) && YourApps.of(connection).isOpen },
                                                  set: { YourApps.of(connection).isOpen = $0 })) {
                YourAppsView(connection: connection, apps: YourApps.of(connection))
            }
            .task(id: connection.state == .connected && YourApps.offered(connection)) {
                guard connection.state == .connected, YourApps.offered(connection) else { return }
                YourApps.of(connection).sendLeftOver()
            }
    }
}

/// The app's amber is a dot's colour: as words on a light ground it cannot be read.
private let unsavedColor = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.941, green: 0.706, blue: 0.161, alpha: 1)
    : UIColor(red: 0.6, green: 0.35, blue: 0, alpha: 1) })

@MainActor private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

struct YourAppsView: View {
    let connection: Connection
    let apps: YourApps
    @Environment(\.scenePhase) private var phase
    @State private var removing: WireAppList.App?

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.panel)
                .navigationTitle("Your agents")
                .navigationBarTitleDisplayMode(.inline)
                // Also on the way back from an app: it can be gone from the Mac by then.
                .onAppear { Task { await apps.load() } }
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { apps.isOpen = false } } }
                .navigationDestination(for: WireAppList.App.self) { AppScreen(app: $0, apps: apps, session: apps.session($0.id)) }
        }
        .task(id: "\(apps.reachable) \(phase == .active)") { if phase == .active { await apps.load() } }
    }

    @ViewBuilder
    private var content: some View {
        if apps.list == nil {
            if !apps.reachable { note("Your Mac is offline", "Your agents are on your Mac. They show here once it is connected.") }
            else if let f = apps.failed { note("Could not load your agents", f) { Task { await apps.load() } } }
            else { ProgressView() }
        } else if apps.shown.isEmpty, apps.lost.isEmpty {
            note("No agents here yet", "Agents you make in Superagent on your Mac open here." + (others.map { "\n" + $0 } ?? ""))
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if !apps.reachable {
                Text("Your Mac is offline. Agents you opened on this \(device) before still work.")
                    .superFont(13).foregroundStyle(Theme.textSecondary).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Section {
                ForEach(apps.shown) { a in
                    NavigationLink(value: a) {
                        HStack(spacing: 12) {
                            YourAppTile(app: a)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                                if apps.sessions[a.id]?.isUnsaved == true {
                                    Text("Not saved on your Mac yet").superFont(12.5).foregroundStyle(unsavedColor)
                                }
                            }
                        }
                        .frame(minHeight: 48)
                    }
                }
            } footer: {
                if let others { Text(others).superFont(12.5).foregroundStyle(Theme.textSecondary) }
            }
            .listRowBackground(Theme.card)
            if !apps.lost.isEmpty { lostSection }
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 680)
        .refreshable { await apps.load() }
    }

    private var others: String? {
        guard let n = apps.list?.others, n > 0 else { return nil }
        return n == 1 ? "1 agent from someone else opens only on your Mac." : "\(n) agents from other people open only on your Mac."
    }

    private var lostSection: some View {
        Section {
            ForEach(apps.lost) { a in
                HStack(spacing: 12) {
                    YourAppTile(app: a).opacity(0.5)
                    Text(a.name).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Copy") { UIPasteboard.general.string = apps.session(a.id).unsavedText; Haptics.success() }
                    Button("Remove", role: .destructive) { removing = a }
                }
                .buttonStyle(.borderless).superFont(14).frame(minHeight: 48)
            }
        } header: {
            Text("Only on this \(device)").textCase(nil)
        } footer: {
            Text("These agents were deleted on your Mac or open only there now. What you added here last never reached them. Copy it before you remove it.").superFont(12.5).foregroundStyle(Theme.textSecondary)
        }
        .listRowBackground(Theme.card)
        .confirmationDialog("Remove what was not saved?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { a in
            Button("Remove", role: .destructive) { apps.discard(a.id) }
        } message: { Text("What you added in \($0.name) on this \(device) is deleted for good.") }
    }
}

@ViewBuilder
private func note(_ title: String, _ words: String, again: (() -> Void)? = nil) -> some View {
    VStack(spacing: 8) {
        Text(title).superFont(17, weight: .semibold).foregroundStyle(Theme.textPrimary)
        Text(words).superFont(14).foregroundStyle(Theme.textSecondary)
        if let again { Button("Try again", action: again).buttonStyle(.bordered).padding(.top, 6) }
    }
    .multilineTextAlignment(.center).padding(32).frame(maxWidth: 420)
}

/// One of the person's own apps, open.
struct AppScreen: View {
    let app: WireAppList.App
    let apps: YourApps
    let session: AppSession
    @Environment(\.scenePhase) private var phase
    @State private var page: LockedPage?
    @State private var notLocked: String?

    var body: some View {
        VStack(spacing: 0) {
            notice
            ZStack {
                Theme.content
                if session.stopped { note("This agent keeps stopping", "What you added is kept.") { session.showSaved() } }
                else if let page { LockedPageView(page: page) }
                else if let why = notLocked { note("Not opened", why) }
                else if session.canShow { ProgressView() }
                else if let why = session.cannotOpen { note("This agent did not open", why) { Task { await session.check() } } }
                else if !apps.reachable { note("Your Mac is offline", "\(app.name) was not opened on this \(device) before. It opens once your Mac is connected.") }
                else { ProgressView() }
            }
            .ignoresSafeArea(edges: .bottom)
        }
        // The page moves its own field above the keyboard.
        .ignoresSafeArea(.keyboard)
        .background(Theme.panel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(app.name).superFont(16, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text(status.words).superFont(11.5).foregroundStyle(status.bad ? unsavedColor : Theme.textSecondary)
                        .accessibilityIdentifier("your-app-status")
                }
            }
        }
        .onAppear { apps.opened(app.id) }
        .onDisappear {
            let page = page
            Task { await page?.close(); apps.left(app.id) }
        }
        .task(id: session.showing) { await show() }
        // Both have the app open now and then: the Mac is asked while this is looked at, and not otherwise.
        .task(id: phase == .active) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await session.check()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .onChange(of: phase) { _, now in if now != .active { finishInBackground() } }
    }

    private func show() async {
        guard session.showing > 0 else { return }
        if page == nil {
            do {
                let made = try await LockedPage.make(session)
                guard !Task.isCancelled || page == nil else { return }
                page = made
            } catch { notLocked = error.localizedDescription; return }
        }
        page?.show()
    }

    /// The app is left: iOS gives a few seconds, enough for what was entered last.
    private func finishInBackground() {
        let page = page, session = session
        var task = UIBackgroundTaskIdentifier.invalid
        let end = { @MainActor in if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid } }
        task = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated(end) }
        Task {
            await page?.putAway()
            for _ in 0..<40 where session.isUnsaved && apps.reachable { try? await Task.sleep(for: .milliseconds(250)) }
            end()
        }
    }

    // MARK: What is said about saving

    private var status: (words: String, bad: Bool) {
        if session.somethingLost, session.trouble == nil { return ("Not saved", true) }
        if case .unreadable = session.trouble, !session.isUnsaved { return ("Not up to date", true) }
        if session.trouble != nil { return (session.isUnsaved ? "Not saved" : "Not on your Mac", true) }
        if session.isUnsaved { return apps.reachable ? ("Saving…", false) : ("Not saved on your Mac yet", true) }
        if !apps.reachable { return ("Your Mac is offline", false) }
        return (session.checked ? "Saved on your Mac" : "Opening…", false)
    }

    @ViewBuilder
    private var notice: some View {
        switch session.trouble {
        case .both:
            bar("Not saved. This was changed on your Mac too. Which one stays?") {
                Button("Keep this \(device)'s") { Task { await session.settle(.phones) } }
                Button("Keep the Mac's") { Task { await session.settle(.macs) } }
            }
        case .full: bar("Not saved. This agent is full: it can keep 5 MB. Remove something in it first.") {}
        case .notSaved(let why): bar("Not saved on your Mac. It is kept on this \(device). \(why)") {}
        case .gone(let why): bar(session.isUnsaved ? "Not saved. \(why) What you added is kept on this \(device)." : why) {}
        case .unreadable(let why): bar(why) {}
        case .phoneFull: bar("Not saved. This \(device) has no room left. Keep this open, and free some space.") {}
        case nil:
            if session.somethingLost {
                bar("Something you just entered was not saved, though the agent may still show it.") {
                    Button("Show what is saved") { session.showSaved() }
                }
            } else if !apps.reachable, session.canShow {
                bar("Your Mac is offline. What you add stays on this \(device) and is saved when your Mac is back.") {}
            } else if session.hasNewer {
                bar("Changed on your Mac.") { Button("Show") { Task { await session.showNewer() } } }
            }
        }
    }

    private func bar<B: View>(_ words: String, @ViewBuilder _ buttons: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(words).superFont(13.5).foregroundStyle(Theme.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) { buttons() }.buttonStyle(.bordered).superFont(13.5, weight: .medium)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("your-app-notice")
    }
}

/// An app's coloured tile, as on the Mac (AppTile.tsx).
struct YourAppTile: View {
    let app: WireAppList.App
    private static let colors: [String: UInt32] = ["graphite": 0x1d1e23, "green": 0x146b49, "blue": 0x2c5590, "purple": 0x5b4396,
                                                   "red": 0xa13b3b, "orange": 0xa85a1c, "teal": 0x1d6a72, "pink": 0xa03d70]
    private static let icons = ["chart": "chart.bar", "check": "checkmark", "plane": "paperplane", "list": "list.bullet", "calendar": "calendar",
                                "clock": "clock", "book": "book", "heart": "heart", "home": "house", "cart": "cart", "music": "music.note",
                                "star": "star", "note": "note.text", "food": "fork.knife", "run": "figure.run", "gift": "gift", "camera": "camera",
                                "money": "eurosign", "leaf": "leaf"]
    var body: some View {
        let c = Self.colors[app.color] ?? 0x1d1e23
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(red: Double(c >> 16) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255))
            .frame(width: 38, height: 38)
            .overlay { Image(systemName: Self.icons[app.icon] ?? "square.grid.2x2").font(.system(size: 17, weight: .medium)).foregroundStyle(.white) }
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}
