import Foundation
import UserNotifications

/// A question answered from its notification (2026-12-21, the person: "also can the option be
/// right away in the push notification?").
///
/// The Mac puts one question's exact words and option labels in the sealed push (desktop
/// shared/push-digest.ts `PushAsk`, category `ASK`). The notification extension turns them into
/// buttons: a category of its own per question, registered before the notification shows. A
/// button answers in the background through the Mac (`asks.answer` with `deliver`), which claims
/// the question first, so a second tap, a second phone or an answer already given anywhere sends
/// nothing. Every button needs the phone unlocked (Face ID), as Allow / Deny do.
///
/// iOS shows a notification's buttons when it is pressed and held (or pulled down on a banner):
/// there is no room for them on the banner itself.
struct PushAsk: Codable, Equatable, Sendable {
    var question: String
    var options: [String]
    /// When the Mac's chat log wrote the question (ms): the Mac refuses a button once the person
    /// wrote in that chat after it.
    var at: Double?
}

extension PushAsk {
    /// The question a push's routing (`sa.ask`, Shared/PushCrypto.swift `routing`) carries.
    init?(routing userInfo: [AnyHashable: Any]) {
        guard let sa = userInfo["sa"] as? [String: Any], let d = sa["ask"] as? [String: Any],
              let q = d["question"] as? String, let o = d["options"] as? [String], o.count >= 2 else { return nil }
        self.init(question: q, options: o, at: d["at"] as? Double)
    }
}

enum AskActions {
    static let categoryPrefix = "ASK."
    static let optionPrefix = "ASKOPT."
    static let openOptions = "ASKOPEN"
    /// iOS lists up to four actions under a notification (more are cut off silently). Up to four
    /// options get a button each; a fifth would never come from the Mac, but if one does, three
    /// options and "Open options" show, and the app has them all.
    static let maxActions = 4
    /// Question categories kept registered at once (older notifications still on the lock screen
    /// keep their buttons); the oldest go first.
    static let keep = 12

    /// An option that asks for the person's own words: it opens the app instead of answering.
    static func isFreeText(_ label: String) -> Bool {
        let l = label.trimmingCharacters(in: .whitespaces).lowercased()
        return ["other", "something else", "my own", "own answer", "type", "write", "none of"].contains { l.hasPrefix($0) }
    }

    /// The same question, the same category id, on every phone and every launch (FNV-1a).
    static func categoryId(_ ask: PushAsk) -> String {
        var h: UInt32 = 0x811c9dc5
        for b in ([ask.question] + ask.options).joined(separator: "\u{1f}").utf8 {
            h ^= UInt32(b)
            h = h &* 0x01000193
        }
        return categoryPrefix + String(format: "%08x", h)
    }

    struct Button: Equatable {
        var identifier: String
        var title: String
        /// Opens the app (an "Other…" option, "Open options") instead of answering in the background.
        var opensApp: Bool
    }

    /// The buttons, in the order the agent wrote its options (its recommendation first).
    static func buttons(_ ask: PushAsk) -> [Button] {
        let fits = ask.options.count <= maxActions
        let shown = fits ? ask.options : Array(ask.options.prefix(maxActions - 1))
        var out = shown.enumerated().map { i, label in
            Button(identifier: optionPrefix + String(i), title: label, opensApp: isFreeText(label))
        }
        if !fits { out.append(Button(identifier: openOptions, title: "Open options", opensApp: true)) }
        return out
    }

    static func category(_ ask: PushAsk) -> UNNotificationCategory {
        let actions = buttons(ask).map { b in
            UNNotificationAction(identifier: b.identifier, title: b.title,
                                 options: b.opensApp ? [.foreground] : [.authenticationRequired])
        }
        return UNNotificationCategory(identifier: categoryId(ask), actions: actions, intentIdentifiers: [],
                                      hiddenPreviewsBodyPlaceholder: "A question for you", options: [])
    }

    /// The option a button stands for; nil for "Open options" or anything else.
    static func option(for action: String, in ask: PushAsk) -> String? {
        guard action.hasPrefix(optionPrefix), let i = Int(action.dropFirst(optionPrefix.count)),
              ask.options.indices.contains(i) else { return nil }
        return ask.options[i]
    }

    /// Every category, built the same way in the app and in the notification extension from the
    /// fixed ones (Allow / Deny) and the recent questions kept in the app group. Neither process reads
    /// the other's set and writes it back, so the app starting while a question arrives cannot drop
    /// that question's buttons (it did, on the simulator, before 2026-12-21).
    static func categories(recent: [PushAsk]) -> Set<UNNotificationCategory> {
        Set(NotificationCategory.fixed + recent.prefix(keep).map(category))
    }

    /// Newest first, one per question (its category id), at most `keep`.
    static func noteRecent(_ ask: PushAsk, in list: [PushAsk]) -> [PushAsk] {
        let id = categoryId(ask)
        return Array(([ask] + list.filter { categoryId($0) != id }).prefix(keep))
    }

    static func loadRecent(_ defaults: UserDefaults?) -> [PushAsk] {
        guard let data = defaults?.data(forKey: recentKey) else { return [] }
        return (try? JSONDecoder().decode([PushAsk].self, from: data)) ?? []
    }

    /// Registers the question's buttons and waits until iOS has them, so the notification shows
    /// with them. Keeps Allow / Deny and the recent questions' (still on the lock screen).
    static func register(_ ask: PushAsk, center: UNUserNotificationCenter = .current(),
                         defaults: UserDefaults? = AskActions.defaults) async {
        let recent = noteRecent(ask, in: loadRecent(defaults))
        if let data = try? JSONEncoder().encode(recent) { defaults?.set(data, forKey: recentKey) }
        center.setNotificationCategories(categories(recent: recent))
        // iOS applies the set asynchronously: read it back once so the category exists before the
        // notification is handed over.
        _ = await center.notificationCategories()
    }

    /// The app's own registration at launch: the same set, so questions keep their buttons.
    static func registerAll(center: UNUserNotificationCenter = .current(), defaults: UserDefaults? = AskActions.defaults) {
        center.setNotificationCategories(categories(recent: loadRecent(defaults)))
    }

    /// The question (exact words and labels) of the last `keep` question pushes, newest first. Only on
    /// this phone, in the app group the extension and the app share; iOS already keeps the same words
    /// with the notification itself.
    static let recentKey = "push.recentAsks"
    static var defaults: UserDefaults? { UserDefaults(suiteName: "group.dev.pungme.superagent.ios") }
}

/// Notification categories the Mac's pushes name (see desktop companion/push.ts). In Shared so the
/// extension registers the very same set as the app (AskActions.categories).
enum NotificationCategory {
    static let approval = "APPROVAL"
    static let done = "DONE"
    static let approve = "APPROVE"
    static let deny = "DENY"

    static var fixed: [UNNotificationCategory] {
        let approve = UNNotificationAction(identifier: approve, title: "Allow", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: deny, title: "Deny", options: [.destructive, .authenticationRequired])
        return [
            UNNotificationCategory(identifier: approval, actions: [approve, deny], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: "Claude wants to act", options: []),
            UNNotificationCategory(identifier: done, actions: [], intentIdentifiers: [], options: []),
        ]
    }

    static func register() { AskActions.registerAll() }
}
