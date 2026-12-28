import Charts
import SwiftUI

/// Settings → Statistics, as the Mac counts it (main/store-reads.ts `getDashboard`): the same figures in the same words.
/// Plan usage is in Settings itself, under Usage.
struct StatisticsView: View {
    let connection: Connection
    @State private var stats: WireStatistics?
    @State private var days = 14
    @State private var error: String?
    @State private var loading = false
    @State private var pickedDay: Int?
    @State private var pickedHour: Int?
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 150

    var body: some View {
        List {
            if let s = stats { content(s) }
            else if let error { ContentUnavailableView("No statistics", systemImage: "chart.bar", description: Text(error)).listRowBackground(Color.clear) }
            else { HStack { Spacer(); ProgressView("Counting…"); Spacer() }.listRowBackground(Color.clear) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(days) \(connection.state == .connected)") { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard connection.state == .connected else { if stats == nil { error = "Not connected to the Mac." }; return }
        loading = true
        defer { loading = false }
        do { stats = try await connection.statistics(days: days); error = nil; pickedDay = nil }
        catch is DecodingError { error = "The Mac sent statistics this app can't read. Update the app." }
        catch { if stats == nil { self.error = error.plainWords } }
    }

    // MARK: The page

    @ViewBuilder
    private func content(_ s: WireStatistics) -> some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 8)], spacing: 8) {
                figure(s.turnsToday.formatted(), "Turns today")
                figure(Int(s.trends.turnsWeek).formatted(), "Turns in 7 days", StatWords.trend(s.trends.turnsWeek, s.trends.turnsPrevWeek))
                if let f = s.finished { figure(f.today.total.formatted(), "Finished today · \(f.week.total.formatted()) in 7 days") }
                figure("\(s.streak) \(s.streak == 1 ? "day" : "days")", "Streak · best \(s.longestStreak)")
                figure("\(s.activeDays30)/30", "Active days")
                if let b = s.busiestDay { figure(b.turns.formatted(), "Most turns in a day · \(b.date)") }
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        }
        if let words = s.conductor?.summary, !words.isEmpty {
            card("This week") { Text(words).superFont(15) }
        }
        tokens(s)
        bars("Tokens processed by project · 30 days", s.tokensByProject.map { ($0.name, $0.tokens) }, StatWords.tokens)
        bars("Finished by project · 7 days", (s.finishedByProject ?? []).map { ($0.name, $0.n) }) { Int($0).formatted() }
        if let c = s.conductor { conductor(c) }
        bars("Turns by project · 7 days", s.attention.map { ($0.name, $0.turns) }) { Int($0).formatted() }
        rhythm(s)
        card("All time") {
            figures([
                (s.totals.turns.formatted(), "turns"), (s.totals.messages.formatted(), "messages"), (s.totals.tasks.formatted(), "finished"),
                (s.totals.chats.formatted(), "chats"), (s.totals.projects.formatted(), "projects"), (StatWords.tokens(s.totals.tokens), "tokens processed"),
                (s.avgTurns30.formatted(), "turns / active day · 30 d"), (s.avgMsgsPerChat.formatted(), "messages / chat")
            ])
            if let first = s.firstTs {
                note("Since \(Date(timeIntervalSince1970: first / 1000).formatted(date: .long, time: .omitted))")
            }
        }
    }

    private func tokens(_ s: WireStatistics) -> some View {
        card("Tokens processed") {
            Picker("Days", selection: $days) { ForEach([7, 14, 30, 90], id: \.self) { Text("\($0) days").tag($0) } }
                .pickerStyle(.segmented)
            let shown = pickedDay.flatMap { s.spark.indices.contains($0) ? s.spark[$0] : nil }
            // One line, always there: the picked day's numbers, or how to get them.
            Text(shown.map { "\($0.date) · \(StatWords.tokens($0.tokens)) tokens · \($0.turns) turns" } ?? "Touch a bar for its day.")
                .superFont(13).foregroundStyle(shown == nil ? Theme.textTertiary : Theme.textPrimary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Chart(Array(s.spark.enumerated()), id: \.offset) { i, d in
                // Not BarMark: its `.ratio` width is nothing on a scale of numbers, which picking a day needs.
                RectangleMark(xStart: .value("Day", Double(i) - 0.32), xEnd: .value("Day", Double(i) + 0.32), yStart: .value("Tokens", 0), yEnd: .value("Tokens", d.tokens))
                    .cornerRadius(s.spark.count > 30 ? 1 : 3)
                    .foregroundStyle(Theme.accent.opacity(pickedDay == nil || pickedDay == i ? 1 : 0.35))
                    .accessibilityLabel(d.date).accessibilityValue("\(StatWords.tokens(d.tokens)) tokens, \(d.turns) turns")
            }
            .chartXScale(domain: -0.5...(Double(max(s.spark.count, 1)) - 0.5))
            .chartXSelection(value: $pickedDay)
            .chartXAxis {
                AxisMarks(values: ends(s.spark.count)) { v in
                    let i = v.as(Int.self) ?? 0
                    AxisValueLabel(anchor: i == 0 ? .topLeading : .topTrailing) { if s.spark.indices.contains(i) { Text(i == s.spark.count - 1 ? "Today" : s.spark[i].date) } }
                }
            }
            .chartYAxis { axis(StatWords.tokens) }
            .frame(height: 170)
            .opacity(loading ? 0.5 : 1)
            figures([
                (StatWords.tokens(s.tokens.today), "today"),
                (StatWords.tokens(s.tokens.week), "7 days" + (StatWords.trend(s.trends.tokensWeek, s.trends.tokensPrevWeek).map { " · \($0)" } ?? "")),
                (StatWords.tokens(s.tokens.month), "30 days"), (StatWords.tokens(s.totals.tokens), "all time")
            ])
            note("Counts every token each request carried. Most of it is the conversation re-read from cache at every step.")
        }
    }

    @ViewBuilder
    private func conductor(_ c: WireStatistics.Conductor) -> some View {
        if c.needed.count > 0 {
            let any = c.needed.answered > 0
            card("You were needed · 7 days") {
                figures([
                    (c.needed.count.formatted(), "questions and permissions"), (any ? StatWords.span(c.needed.medianWaitMs) : "—", "typical wait for you"),
                    (any ? StatWords.span(c.needed.longestWaitMs) : "—", "longest wait"), (any ? "\(Int(c.needed.within15))%" : "—", "answered within 15 min")
                ])
                barRows(c.needed.byProject.map { ($0.name, $0.n) }) { "\(Int($0))×" }
            }
        }
        if c.agentTime.hours > 0 {
            card("Agent time · 7 days") {
                figures([
                    ("\(Int(c.agentTime.hours.rounded()).formatted()) h", "of agent work"),
                    (c.agentTime.n > 0 ? StatWords.span(c.agentTime.medianToDoneMs) : "—", "typical time to Done"),
                    (c.agentTime.n > 0 ? StatWords.span(c.agentTime.longestToDoneMs) : "—", "longest to Done")
                ])
                barRows(c.agentTime.byProject.map { ($0.name, $0.hours) }) { $0 < 10 ? String(format: "%.1f h", $0) : "\(Int($0.rounded())) h" }
                note("Agents run side by side, so it can exceed a day.")
            }
        }
        if c.perFinished.n > 0 {
            card("Per finished agent · 7 days") {
                figures([
                    (StatWords.tokens(c.perFinished.tokensPer), "tokens processed"),
                    (c.perFinished.medianTurns > 0 ? c.perFinished.medianTurns.formatted() : "—", "turns to Done (typical)"),
                    (c.perFinished.n.formatted(), "agents finished")
                ])
            }
        }
    }

    private func rhythm(_ s: WireStatistics) -> some View {
        card("Rhythm") {
            Text(pickedHour.flatMap { s.hours.indices.contains($0) ? "\(String(format: "%02d:00", $0)) · \(Int(s.hours[$0])) turns" : nil } ?? "Busiest hours · 30 days")
                .superFont(13).foregroundStyle(pickedHour == nil ? Theme.textSecondary : Theme.textPrimary).monospacedDigit()
            Chart(Array(s.hours.enumerated()), id: \.offset) { h, n in
                RectangleMark(xStart: .value("Hour", Double(h) - 0.32), xEnd: .value("Hour", Double(h) + 0.32), yStart: .value("Turns", 0), yEnd: .value("Turns", n)).cornerRadius(2)
                    .foregroundStyle(Theme.accent.opacity(pickedHour == nil || pickedHour == h ? 1 : 0.35))
                    .accessibilityLabel("\(h):00").accessibilityValue("\(Int(n)) turns")
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXSelection(value: $pickedHour)
            .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 23]) { AxisValueLabel() } }
            .chartYAxis { axis { Int($0).formatted() } }
            .frame(height: 120)
            Text("Average turns by weekday · 8 weeks").superFont(13).foregroundStyle(Theme.textSecondary).padding(.top, 6)
            barRows(zip(["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"], s.weekdayAvg).map { ($0, $1) }) { $0.formatted(.number.precision(.fractionLength(0...1))) }
        }
    }

    // MARK: Pieces

    private func ends(_ n: Int) -> [Int] { n > 1 ? [0, n - 1] : [0] }

    private func axis(_ words: @escaping (Double) -> String) -> some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
            AxisGridLine().foregroundStyle(Theme.border)
            AxisValueLabel { Text(words(v.as(Double.self) ?? 0)) }
        }
    }

    private func card(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        Section { VStack(alignment: .leading, spacing: 12) { rows() }.padding(.vertical, 6) } header: { Text(title) }
            .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private func bars(_ title: String, _ items: [(String, Double)], _ words: @escaping (Double) -> String) -> some View {
        if !items.isEmpty { card(title) { barRows(items, words) } }
    }

    /// Names, a bar against the longest, a number: read across, so every value is in words too.
    private func barRows(_ items: [(String, Double)], _ words: @escaping (Double) -> String) -> some View {
        let most = max(items.map(\.1).max() ?? 1, 0.0001)
        return VStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.0).superFont(13).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(words(item.1)).superFont(13).monospacedDigit().foregroundStyle(Theme.textSecondary)
                    }
                    Capsule().fill(Theme.hover).frame(height: 5)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(Theme.accent).frame(width: item.1 > 0 ? max(5, g.size.width * item.1 / most) : 0) }
                        }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func figure(_ n: String, _ label: String, _ trend: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(n).superFont(22, weight: .semibold).monospacedDigit().foregroundStyle(Theme.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
                if let trend { Text(trend).superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary).fixedSize() }
            }
            Text(label).superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(2, reservesSpace: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func figures(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tile * 0.85), alignment: .topLeading)], alignment: .leading, spacing: 12) {
            ForEach(items, id: \.1) { n, label in
                VStack(alignment: .leading, spacing: 1) {
                    Text(n).superFont(17, weight: .semibold).monospacedDigit().foregroundStyle(Theme.textPrimary)
                    Text(label).superFont(12).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func note(_ words: String) -> some View { Text(words).superFont(12).foregroundStyle(Theme.textTertiary) }
}
