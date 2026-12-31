import Foundation

// Package E, this Mac and your day: the answers of `mac.*` (desktop shared/companion-protocol.ts).

/// Which agent events raise a banner on the Mac and a push on every phone.
struct WireNotifications: Codable, Hashable, Sendable {
    var done: Bool
    var needsYou: Bool
}

struct WireRoutineRun: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var startedAt: Double
    var endedAt: Double?
    /// "ok" | "error" | "running" | "skipped"
    var status: String
    var tokens: Int
    var summary: String?
}

struct WireAccountsOrder: Codable, Hashable, Sendable {
    struct Place: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var provider: String
        var name: String
        var needsAuth: Bool
    }
    /// "smart" (most allowance first) | "manual" (the person's order, top first)
    var order: String
    /// Every agent's accounts in the one order used when one runs out.
    var line: [Place]
    var custom: Bool
    /// Each agent's account ids in its order; its new chats start on the first.
    var accounts: [String: [String]]

    func places(_ provider: String) -> [Place] {
        (accounts[provider] ?? []).compactMap { id in line.first { $0.id == id } }
    }
}

struct WireAwake: Codable, Hashable, Sendable {
    var hasLid: Bool
    var on: Bool
    /// Off, and macOS would ask for a password at the Mac first.
    var needsMac: Bool
    var floor: Int
    var floors: [Int]
}

/// "none", "auto" or a number, as the Mac's limits are.
enum WireLimit: Codable, Hashable, Sendable {
    case none, auto, count(Int)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) { self = .count(n) } else { self = try c.decode(String.self) == "none" ? .none : .auto }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .none: try c.encode("none")
        case .auto: try c.encode("auto")
        case let .count(n): try c.encode(n)
        }
    }
    var json: JSONValue {
        switch self {
        case .none: .string("none")
        case .auto: .string("auto")
        case let .count(n): .number(Double(n))
        }
    }
}

struct WireLimits: Codable, Hashable, Sendable {
    var holdBack: Bool
    var maxAgents: WireLimit
    var slots: WireLimit
    var maxAgentChoices: [Int]
    var slotChoices: [Int]
    var autoSlots: Int
}

struct WireUpdate: Codable, Hashable, Sendable {
    var current: String
    /// Downloaded, and installed by a restart.
    var ready: String?
    /// Chats at work now.
    var working: Int
    /// Routines running now, cut off by a restart.
    var routines: Int?
    /// Incognito chats, deleted when Superagent quits.
    var incognito: Int?
    /// Where the update stands, from a Mac at `macSettings` 2: idle, checking, downloading, ready, upToDate, failed.
    var state: String?
    /// The version being downloaded, and how far (0–100).
    var next: String?
    var percent: Double?
    /// Why the check or the download failed, in the Mac's words.
    var problem: String?

    /// The Mac is checking or downloading: ask again soon.
    var busy: Bool { state == "checking" || state == "downloading" }

    /// What the person is told before the Mac restarts.
    func warning(mac: String, device: String) -> String {
        let agents = switch working {
        case 0: "No agent is working right now."
        case 1: "1 agent is working. It is stopped, and carries on after the restart."
        default: "\(working) agents are working. They are stopped, and carry on after the restart."
        }
        let runs = switch routines ?? 0 {
        case 0: ""
        case 1: " 1 routine is running. This run is cut off and not continued."
        default: " \(routines ?? 0) routines are running. These runs are cut off and not continued."
        }
        let secret = switch incognito ?? 0 {
        case 0: ""
        case 1: " 1 incognito chat is deleted."
        default: " \(incognito ?? 0) incognito chats are deleted."
        }
        return "Superagent on \(mac) quits and opens again as \(ready ?? "the new version"). \(agents)\(runs)\(secret) The link to \(device) is gone for a minute."
    }
}

struct WireSkillPreview: Codable, Hashable, Sendable {
    struct Exists: Codable, Hashable, Sendable { var global: Bool; var project: Bool }
    struct Skill: Codable, Hashable, Sendable {
        var name: String
        var description: String
        var hasScripts: Bool
        var extraFiles: Int
        var exists: Exists
    }
    var token: String
    var canProject: Bool
    var skills: [Skill]
}

struct WireConnections: Codable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable, Identifiable {
        var id: String
        /// "mac" | "cloud" | "claude"
        var group: String
        var name: String
        /// "connected" | "sign-in" | "off" | "missing" | "problem"
        var status: String
        var detail: String?
    }
    var items: [Item]
    /// Still being asked: ask again in a moment.
    var checking: Bool
}

/// What Settings → Statistics shows. Lenient: a Mac that counts less leaves its part out.
struct WireStatistics: Decodable, Sendable {
    struct Tally: Decodable, Sendable { var total: Int }
    struct Best: Decodable, Sendable { var date: String; var total: Int }
    struct Finished: Decodable, Sendable { var today: Tally; var week: Tally; var best: Best? }
    struct Day: Decodable, Sendable { var date: String; var turns: Int; var tokens: Double }
    struct ByTurns: Decodable, Sendable { var name: String; var turns: Double }
    struct ByCount: Decodable, Sendable { var name: String; var n: Double }
    struct ByTokens: Decodable, Sendable { var name: String; var tokens: Double }
    struct ByHours: Decodable, Sendable { var name: String; var hours: Double }
    struct Busiest: Decodable, Sendable { var date: String; var turns: Int }
    struct Tokens: Decodable, Sendable { var today: Double; var week: Double; var month: Double }
    struct Trends: Decodable, Sendable { var turnsWeek: Double; var turnsPrevWeek: Double; var tokensWeek: Double; var tokensPrevWeek: Double }
    struct Totals: Decodable, Sendable { var turns: Int; var tasks: Int; var chats: Int; var projects: Int; var messages: Int; var tokens: Double }
    struct Conductor: Decodable, Sendable {
        struct Needed: Decodable, Sendable { var count: Int; var answered: Int; var medianWaitMs: Double; var longestWaitMs: Double; var within15: Double; var byProject: [ByCount] }
        struct AgentTime: Decodable, Sendable { var hours: Double; var n: Int; var medianToDoneMs: Double; var longestToDoneMs: Double; var byProject: [ByHours] }
        struct PerFinished: Decodable, Sendable { var n: Int; var tokensPer: Double; var medianTurns: Double }
        struct Per: Decodable, Sendable { var day: String; var n: Int }
        var needed: Needed
        var agentTime: AgentTime
        var perFinished: PerFinished
        var finishedPerDay: [Per]
        var summary: String
    }
    var turnsToday: Int
    var finished: Finished?
    var finishedByProject: [ByCount]?
    var conductor: Conductor?
    var streak: Int
    var longestStreak: Int
    var spark: [Day]
    var attention: [ByTurns]
    var hours: [Double]
    var busiestDay: Busiest?
    var avgTurns30: Double
    var activeDays30: Int
    var firstTs: Double?
    var tokens: Tokens
    var trends: Trends
    var weekdayAvg: [Double]
    var tokensByProject: [ByTokens]
    var avgMsgsPerChat: Double
    var totals: Totals
}

enum StatWords {
    /// "842", "12k", "3.4M", "1.2B": the Mac's figures (renderer lib/format-tokens.ts).
    static func tokens(_ n: Double) -> String {
        func one(_ v: Double, _ unit: String) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "") + unit }
        if n >= 1e9 { return one(n / 1e9, "B") }
        if n >= 1e6 { return one(n / 1e6, "M") }
        return n >= 1e3 ? "\(Int((n / 1e3).rounded()))k" : String(Int(n))
    }

    /// "12 min", "3 h 5 min", "2 d 4 h" (shared/stats-extra.ts fmtSpan).
    static func span(_ ms: Double) -> String {
        let m = Int((ms / 60_000).rounded())
        if m < 1 { return ms > 0 ? "<1 min" : "0 min" }
        if m < 60 { return "\(m) min" }
        let h = m / 60
        if h < 24 { return m % 60 == 0 ? "\(h) h" : "\(h) h \(m % 60) min" }
        return h % 24 == 0 ? "\(h / 24) d" : "\(h / 24) d \(h % 24) h"
    }

    /// "▲ 23%" against the week before; nil with nothing to compare.
    static func trend(_ now: Double, _ before: Double) -> String? {
        guard before > 0 else { return nil }
        let p = Int(((now - before) / before * 100).rounded())
        return p == 0 ? nil : (p > 0 ? "▲ " : "▼ ") + "\(abs(p))%"
    }
}

/// How often a routine runs: the Mac's own choices.
enum RoutineEvery {
    static let choices: [(minutes: Int, label: String)] = [
        (60, "hour"), (120, "2 hours"), (240, "4 hours"), (360, "6 hours"), (720, "12 hours"), (1440, "day"), (10080, "week")
    ]
    /// One an agent set up that is not among them stays selectable.
    static func choices(with minutes: Int) -> [(minutes: Int, label: String)] {
        choices.contains { $0.minutes == minutes } ? choices : (choices + [(minutes, label(minutes))]).sorted { $0.minutes < $1.minutes }
    }
    static func label(_ minutes: Int) -> String {
        if let c = choices.first(where: { $0.minutes == minutes }) { return c.label }
        if minutes % 1440 == 0 { return "\(minutes / 1440) days" }
        return minutes % 60 == 0 ? "\(minutes / 60) hours" : "\(minutes) min"
    }
}

/// The calendar's days and times are the Mac's own wall clock, as text: "2026-12-29" or "2026-12-29T09:00".
enum MacDay {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = .current
        c.firstWeekday = Calendar.current.firstWeekday
        return c
    }()
    static func day(_ d: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func time(_ d: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return day(d) + String(format: "T%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    static func date(_ text: String) -> Date? {
        let n = text.split { "-T:".contains($0) }.compactMap { Int($0) }
        guard n.count >= 3 else { return nil }
        return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n.count > 4 ? n[3] : 0, minute: n.count > 4 ? n[4] : 0))
    }
    /// The six weeks around a month, from the first day of the week.
    static func grid(_ month: Date) -> [Date] {
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
        let back = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - back, to: first) }
    }
}

extension WireCalendarEvent {
    /// Whether any of it is on this day ("2026-12-29"). Text compares as time does.
    func isOn(_ day: String) -> Bool { start.prefix(10) <= day && max(end ?? start, start).prefix(10) >= day }

    /// "All day", "09:00 – 09:30", or the part of it on this day when it runs over midnight.
    func hours(on day: String) -> String {
        if allDay { return "All day" }
        let from = start.prefix(10) == day ? String(start.suffix(5)) : nil
        let to = (end ?? "").prefix(10) == day ? String((end ?? "").suffix(5)) : nil
        switch (from, to) {
        case let (f?, t?): return f == t ? f : "\(f) – \(t)"
        case let (f?, nil): return end == nil ? f : "from \(f)"
        case let (nil, t?): return "until \(t)"
        default: return "All day"
        }
    }
}

/// An event being written: dates to pick with, turned back into the Mac's text to send.
struct EventDraft: Equatable, Identifiable {
    static let colours = ["#3b82f6", "#22c55e", "#ef4444", "#f59e0b", "#a855f7", "#14b8a6", "#ec4899"]
    static let colourNames = ["#3b82f6": "Blue", "#22c55e": "Green", "#ef4444": "Red", "#f59e0b": "Amber", "#a855f7": "Purple", "#14b8a6": "Teal", "#ec4899": "Pink"]

    /// The event's own id, or this draft's key: a second try after a lost answer adds nothing twice.
    var id = UUID().uuidString
    var isNew = true
    var base: Double?
    var title = ""
    var allDay = false
    var start: Date
    var end: Date
    var notes = ""
    var colour: String? = EventDraft.colours[0]

    /// A new one, always on the day it was asked for: the next full hour today (late in the evening the next five
    /// minutes), nine o'clock on another day.
    init(on day: Date, now: Date = .now) {
        let c = MacDay.calendar
        if c.isDate(day, inSameDayAs: now) {
            let minute = c.dateInterval(of: .minute, for: now)?.start ?? now
            let soon = c.date(byAdding: .minute, value: 5 - c.component(.minute, from: minute) % 5, to: minute) ?? minute
            start = [c.dateInterval(of: .hour, for: now)?.end, soon].compactMap(\.self).first { c.isDate($0, inSameDayAs: day) } ?? minute
        } else {
            start = c.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        }
        let hour = start.addingTimeInterval(3600)
        end = c.isDate(hour, inSameDayAs: start) ? hour : c.date(bySettingHour: 23, minute: 59, second: 0, of: start) ?? start
    }

    init(_ e: WireCalendarEvent) {
        id = e.id
        isNew = false
        base = e.updatedAt
        title = e.title
        allDay = e.allDay
        notes = e.notes
        colour = e.color
        let from = MacDay.date(e.start) ?? .now
        start = from
        end = e.end.flatMap(MacDay.date) ?? (e.allDay ? from : from.addingTimeInterval(1800))
        // Times to start from if it is made a timed one.
        if e.allDay {
            start = MacDay.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start) ?? start
            end = MacDay.calendar.date(bySettingHour: 10, minute: 0, second: 0, of: end) ?? end
        }
    }

    /// The end moves with the start, so the event keeps its length.
    mutating func move(start new: Date) {
        end = end.addingTimeInterval(new.timeIntervalSince(start))
        start = new
    }

    private var texts: (start: String, end: String) {
        allDay ? (MacDay.day(start), MacDay.day(end)) : (MacDay.time(start), MacDay.time(end))
    }
    var endsBeforeItStarts: Bool { texts.end < texts.start }
    var canSave: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !endsBeforeItStarts }

    var params: [String: JSONValue] {
        var p: [String: JSONValue] = [
            isNew ? "key" : "id": .string(id),
            "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines).cut(200)),
            "start": .string(texts.start), "end": .string(texts.end), "allDay": .bool(allDay),
            "notes": .string(notes.cut(4000)), "color": colour.map { .string($0) } ?? .null
        ]
        if let base { p["base"] = .number(base) }
        return p
    }
}

extension String {
    /// To `n` as the Mac counts (UTF-16, an emoji is two or more), whole characters only.
    func cut(_ n: Int) -> String {
        guard utf16.count > n else { return self }
        var out = "", used = 0
        for c in self {
            used += c.utf16.count
            if used > n { break }
            out.append(c)
        }
        return out
    }
}
