#if DEBUG && !SHARE_EXTENSION
import Foundation

/// The made-up Mac's own questions, in a real Mac's words: `-macAskCleanup`, `-macAskChoose`, `-macAskOld` are up from the
/// start; Close and Delete agent… on any agent ask theirs. Nothing real is behind it.
extension Connection {
    func harnessMacAskStart() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-macAskCleanup") { macAsks = [Self.cleanupAsk] }
        if args.contains("-macAskChoose") { macAsks = [Self.chooseAsk] }
        if args.contains("-macAskOld") { macAsks = [Self.oldAsk(days: 30)] }
        if args.contains("-macAskAnswered") {
            Task { try? await Task.sleep(for: .seconds(4)); macAsks = [] }
        }
    }

    func harnessMacAskOpen(_ kind: String, workspaceId: String, chatId: String) -> MacAskReply {
        kind == "close" ? MacAskReply(ask: Self.closeAsk) : MacAskReply(ask: Self.deleteAsk(failed: false))
    }

    func harnessMacAskAnswer(_ ask: WireMacAsk, button: String, ids: [String]) -> MacAskReply {
        // Nothing is settled by an answer there: the next question comes by itself.
        if TapWatch.arrive == "mac" { TapWatch.shared.answered(ask.id, key: ask.kind); return MacAskReply() }
        macAsks.removeAll { $0.id == ask.id }
        switch (ask.kind, button) {
        case ("close", "close"): return MacAskReply(text: "Closed. Its folder and branch are still there.")
        case ("delete", "merge"): return MacAskReply(ask: Self.deleteAsk(failed: true))
        case ("delete", _): return MacAskReply(text: "Deleting WD-284 Tighten the hero copy…")
        case ("clean-up", "go"): return MacAskReply(text: "You said yes: freed 21.4 GB of disk.")
        case ("old-agents", "now"): return MacAskReply(text: "Cleaning up old agents.")
        case ("old-agents", let b) where b.hasPrefix("days:"):
            macAsks = [Self.oldAsk(days: Int(b.dropFirst(5)) ?? 30)]
            return MacAskReply()
        default: return MacAskReply()
        }
    }

    static let closeAsk = WireMacAsk(
        id: "mac-close", kind: "close", workspaceId: "w-site", title: "Close #101 WD-284 Tighten the hero copy?",
        text: "It has unmerged work: commits that are not on main yet. (commits that are not on main yet: storefront-web 2.) Closing keeps its folder and branch for now, but the folder is deleted by the clean-up after the days you set.",
        buttons: [.init(id: "keep", label: "Keep it open", look: "primary"), .init(id: "close", label: "Close anyway", look: "danger")])

    static func deleteAsk(failed: Bool) -> WireMacAsk {
        let question = "2 commits on conductor/101-tighten-the-hero-copy are not on main yet. What should happen to them?"
        return WireMacAsk(
            id: failed ? "mac-delete-2" : "mac-delete", kind: "delete", workspaceId: "w-site", title: "Delete WD-284 Tighten the hero copy?",
            text: failed ? "Its changes conflict with main. Nothing was merged or deleted.\n\n\(question)" : question,
            buttons: (failed ? [] : [.init(id: "merge", label: "Merge to Main & Delete", hint: "Lands the work on main, then deletes the agent", look: "primary", proof: true)]) + [
                .init(id: "keep", label: "Delete, Keep Branch", hint: "The chat goes; its folder and branch stay for later", look: "plain"),
                .init(id: "discard", label: "Delete & Discard Work", hint: "The chat, folder and branch go. The work is lost", look: "danger", proof: true)])
    }

    static let cleanupAsk = WireMacAsk(
        id: "mac-cleanup", kind: "clean-up", title: "Can any of these go?", text: "Tick what may go. Everything else stays.",
        items: [
            .init(id: "xcode:18.4", title: "iOS 18.4 device support", text: "Files Xcode copied from an iPhone you last plugged in in spring.\n~/Library/Developer/Xcode/iOS DeviceSupport, last changed 214 days ago", size: "12.8 GB"),
            .init(id: "cache:gradle", title: "Gradle cache", text: "Downloaded build parts for Android projects; fetched again when one is built.\n~/.gradle/caches, last changed 61 days ago", size: "8.6 GB"),
            .init(id: "sim:1", title: "Clear the iPad mini (A17 Pro) simulator", text: "A test iPad nobody has used this month.\nswitched off; 5.1 GB in all. Wallpaper previews and logs go, its apps and their data stay", size: "3.2 GB"),
            .init(id: "proc:88", title: "node", text: "A web server left running by an agent that finished.\nstarted 3 days ago in storefront-web", size: "1.1 GB memory"),
        ],
        pick: true,
        buttons: [.init(id: "go", label: "Clean up selected", look: "danger", proof: true, needsItems: true), .init(id: "none", label: "Keep all", look: "plain")])

    static let chooseAsk = WireMacAsk(
        id: "mac-choose", kind: "clean-up", title: "Should an agent clean up from time to time?",
        text: "The disk is getting full, and Gradle cache takes 8.6 GB. It could free about 6.2 GB by itself, and up to 25.7 GB more that it would ask you about. It removes only what is made again by itself, and asks you about everything else. With Ask me first, too, it clears the wallpaper previews and logs of unused simulators by itself. You can change this on your Mac in Settings → Advanced.",
        buttons: [.init(id: "auto", label: "Automatic", look: "primary"), .init(id: "ask", label: "Ask me first", look: "plain"),
                  .init(id: "off", label: "Off", look: "plain"), .init(id: "later", label: "Not now", look: "plain")])

    static func oldAsk(days: Int) -> WireMacAsk {
        let names = ["WD-284 Tighten the hero copy", "Darken the footer", "WD-301 Fix the invoice rounding", "Investigate the slow search",
                     "Fix the flaky auth test", "Release notes for 2.1.4", "Sidebar pinned chats keep their icon", "Relay reconnect after sleep"]
        return WireMacAsk(
            id: "mac-old-\(days)", kind: "old-agents", title: "Clean up old agents?",
            text: "\(names.count) agents have been closed or done for more than \(days) days. Removing them frees 3.4 GB. Each agent’s one-line history stays in the Conductor’s memory.",
            items: names.enumerated().map { .init(id: "o\($0.offset)", title: $0.element, text: $0.offset % 3 == 0 ? "storefront" : "superagent", size: "\(120 + $0.offset * 87) MB") },
            note: "Staying: 2 (commits not on main, …).",
            buttons: [.init(id: "now", label: "Clean up now", look: "danger", proof: true), .init(id: "keep", label: "Keep everything", look: "plain")],
            menu: .init(label: "Change days", value: "days:\(days)",
                        options: [(0, "Off"), (7, "7 days"), (14, "14 days"), (30, "30 days"), (60, "60 days"), (90, "90 days")].map { .init(id: "days:\($0.0)", label: $0.1) }))
    }
}
#endif
