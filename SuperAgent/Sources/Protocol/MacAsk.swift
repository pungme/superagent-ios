import Foundation

/// A question of the Mac's own on the phone (the Mac's `conductor: 17`): closing an agent that holds work, deleting
/// one, and the clean-up questions. The Mac writes all of it (desktop `shared/mac-asks.ts`) and decides; the phone
/// says which button of that very question was pressed. Another wording is another id, and an id works once.
struct WireMacAsk: Codable, Hashable, Sendable, Identifiable {
    struct Button: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var label: String
        var hint: String?
        /// `primary`, `plain` or `danger`.
        var look: String
        /// Face ID, Touch ID or the passcode first.
        var proof: Bool?
        var needsItems: Bool?
    }
    struct Item: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var title: String
        var text: String?
        var size: String?
    }
    struct Menu: Codable, Hashable, Sendable {
        struct Option: Codable, Hashable, Sendable, Identifiable { var id: String; var label: String }
        var label: String
        var value: String
        var options: [Option]
    }
    var id: String
    var kind: String
    var workspaceId: String?
    var title: String
    var text: String
    var items: [Item]?
    var pick: Bool?
    var note: String?
    var buttons: [Button]
    var menu: Menu?

    /// The Mac answers `macAsk.open` and sends `macAsks` from this level on.
    static let level = 17

    func ready(_ b: Button, ticked: Set<String>) -> Bool { b.needsItems != true || !ticked.isEmpty }
    /// "Delete selected" with two ticked: "Delete selected (2)".
    func label(_ b: Button, ticked: Set<String>) -> String {
        b.needsItems == true && !ticked.isEmpty ? "\(b.label) (\(ticked.count))" : b.label
    }
}

/// What the Mac made of it. Neither: done, nothing to say.
struct MacAskReply: Codable, Sendable, Equatable {
    var text: String?
    /// It reads differently now (the work changed, the merge failed): asked anew.
    var ask: WireMacAsk?
}
