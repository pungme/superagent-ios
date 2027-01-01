import SwiftUI

/// What a project has out, what waits, and a release under way, as on the Mac's Builds tab. Read-only: the go for a
/// release is a question in the chat. Only a project that ships has it (`Connection.hasBuilds`).
struct BuildsView: View {
    let connection: Connection
    let workspace: WireWorkspace
    @State private var page: WireBuildsPage?
    @State private var asked = false
    @State private var unread: String?
    @Environment(\.scenePhase) private var scenePhase

    private var live: Bool { scenePhase == .active && connection.state == .connected }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { t in
            List {
                if let page {
                    if !page.checked { Section {} header: { stale(page, t.date) } }
                    ForEach(page.repos) { RepoBuildsSection(r: $0, checked: page.checked, now: t.date) }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .scrollContentBackground(.hidden)
        }
        .overlay { if page?.repos.isEmpty ?? true { empty } }
        .background(Theme.panel)
        .navigationTitle("Builds")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { PanelTitle(title: "Builds", subtitle: workspace.name) } }
        .task(id: live) {
            // The Mac answers with what it has and looks again behind it: soon once, then while the page is open.
            var wait = 4
            while live, !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(wait))
                wait = 20
            }
        }
        .refreshable { await load() }
    }

    private func stale(_ page: WireBuildsPage, _ now: Date) -> some View {
        Text(page.checkedAt.map { "GitHub couldn’t be fully checked. Last checked \(BuildWords.day($0, now: now))." }
            ?? "GitHub couldn’t be fully checked, so newer builds may be missing.")
            .superFont(12.5).foregroundStyle(Theme.textSecondary).textCase(nil)
    }

    @ViewBuilder
    private var empty: some View {
        if let unread {
            ContentUnavailableView {
                Label("Couldn’t load the builds", systemImage: "exclamationmark.triangle")
            } description: { Text(unread) } actions: { Button("Try again") { Task { await load() } } }
        } else if asked {
            ContentUnavailableView("No builds", systemImage: "shippingbox", description: Text("This project has nothing released any more."))
        } else {
            ProgressView()
        }
    }

    private func load() async {
        do {
            let p = try await connection.buildsPage(workspaceId: workspace.id)
            if page != p { page = p }
            asked = true
            unread = nil
        } catch is CancellationError {
        } catch { if page == nil { unread = error.localizedDescription } }
    }
}

private struct RepoBuildsSection: View {
    let r: WireRepoBuilds
    let checked: Bool
    let now: Date
    @State private var all = false
    @State private var past = false
    private static let short = 5

    var body: some View {
        Section {
            ForEach(r.out) { BuildRow(b: $0, now: now) }
            if let run = r.running { RunningRow(run: run, now: now) }
            if let f = r.failed { FailedRow(f: f, now: now) }
            waiting
            if !r.earlier.isEmpty {
                Button { withAnimation { past.toggle() } } label: { more(past ? "Hide earlier builds" : "Earlier builds") }
                    .accessibilityIdentifier("builds-earlier")
                if past { ForEach(r.earlier) { BuildRow(b: $0, now: now) } }
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(r.label).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                if r.label != r.repo { Text(r.repo).superFont(11.5).foregroundStyle(Theme.textTertiary) }
            }
            .lineLimit(1).textCase(nil)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private var waiting: some View {
        let shown = all ? r.waiting : Array(r.waiting.prefix(Self.short))
        VStack(alignment: .leading, spacing: 7) {
            Text(r.waitingWord(checked: checked)).superFont(13, weight: r.waitingTotal > 0 ? .medium : .regular)
                .foregroundStyle(r.waitingTotal > 0 ? Theme.textPrimary : Theme.textTertiary)
            ForEach(shown) { c in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(c.title).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    Spacer(minLength: 0)
                    ShortSha(sha: c.sha)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if r.waiting.count > Self.short {
            Button { withAnimation { all.toggle() } } label: { more(all ? "Show fewer" : "Show \(r.waiting.count - Self.short) more") }
        }
        if all, r.waitingTotal > r.waiting.count {
            Text("and \(r.waitingTotal - r.waiting.count) older ones").superFont(12.5).foregroundStyle(Theme.textTertiary)
        }
    }

    private func more(_ s: String) -> some View {
        Text(s).superFont(13).foregroundStyle(Theme.textSecondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

private struct ShortSha: View {
    let sha: String
    var body: some View { Text(sha.prefix(7)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.textTertiary) }
}

private struct StepDot: View {
    let state: String
    var body: some View {
        Group {
            switch state {
            case "next": Circle().strokeBorder(Theme.textTertiary, lineWidth: 1.5)
            case "now": Circle().fill(Color.blue)
            case "failed": Circle().fill(Color.red)
            default: Circle().fill(Color.green)
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
    }
}

/// "2.1.37 … Stable, Released today 09:24", with its page one tap away.
private struct BuildRow: View {
    let b: WireBuild
    let now: Date
    var body: some View {
        if let u = b.link { Link(destination: u) { label } } else { label }
    }
    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title).superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                if let n = b.note { Text(n).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(b.channelWord).superFont(12.5).foregroundStyle(Theme.textSecondary)
                Text("\(b.stateWord) \(BuildWords.day(b.at, now: now))").superFont(12)
                    .foregroundStyle(b.state == "failed" ? Color.red : Theme.textTertiary)
            }
            .lineLimit(1).fixedSize()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct FailedRow: View {
    let f: WireBuild
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                StepDot(state: "failed")
                Text(f.title).superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                if let u = f.link { Link("See why", destination: u).superFont(13, weight: .medium).buttonStyle(.borderless) }
            }
            Text("Failed \(BuildWords.day(f.at, now: now))" + (f.step.map { " at “\($0)”" } ?? ""))
                .superFont(12.5).foregroundStyle(Theme.textSecondary).padding(.leading, 15)
        }
    }
}

private struct RunningRow: View {
    let run: WireRepoBuilds.Running
    let now: Date
    private var left: String { BuildWords.left(run, now: now) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                StepDot(state: "now")
                Text(run.title).superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                if let u = BuildWords.link(run.url) { Link("Open", destination: u).superFont(13, weight: .medium).buttonStyle(.borderless) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(run.out == true ? "Is out, finishing up · \(left)" : run.queued == true ? "Waiting to start" : "Is being built · \(left)")
                    .superFont(12.5).foregroundStyle(Theme.textSecondary)
                ForEach(Array(run.steps.enumerated()), id: \.offset) { _, s in step(s) }
                if run.changes > 0 {
                    Text("\(run.changes) new \(run.changes == 1 ? "change" : "changes") in it").superFont(12.5).foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.leading, 15)
        }
    }

    private func step(_ s: WireRepoBuilds.Step) -> some View {
        HStack(spacing: 7) {
            StepDot(state: s.state)
            Text(s.name).superFont(12.5, weight: s.state == "now" ? .medium : .regular)
                .foregroundStyle(s.state == "next" ? Theme.textTertiary : s.state == "now" ? Theme.textPrimary : Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(["done": "done", "now": "running now", "failed": "failed"][s.state] ?? "not started")
    }
}
