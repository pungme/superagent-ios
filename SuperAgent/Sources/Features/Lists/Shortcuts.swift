import SwiftUI

/// The iPad's keyboard shortcuts, the Mac's where they mean the same (desktop shared/shortcuts.ts). One table: the ⌘/ list
/// is drawn from it and `ShortcutKeys` answers to it, so the two cannot drift apart.
struct Shortcut: Identifiable {
    enum Kind: String, CaseIterable { case go = "Go", split = "Split", agents = "Conductor and agents", message = "Message box" }
    let id: String
    let label: String
    let kind: Kind
    let key: KeyEquivalent
    let mods: EventModifiers
    /// How the key is written: "⌃⌘S".
    let keys: String
    /// Answered by the screen it belongs to (a split's window, the message box), not by ShortcutKeys.
    var elsewhere = false

    static let all: [Shortcut] = [
        .init(id: "palette", label: "Go to a chat or project, or run an action", kind: .go, key: "k", mods: .command, keys: "⌘K", elsewhere: true),
        .init(id: "new-chat", label: "New chat", kind: .go, key: "n", mods: .command, keys: "⌘N", elsewhere: true),
        .init(id: "new-chat-here", label: "New chat in this project", kind: .go, key: "t", mods: .command, keys: "⌘T"),
        .init(id: "new-group", label: "New group", kind: .go, key: "n", mods: [.command, .shift], keys: "⇧⌘N"),
        .init(id: "sidebar", label: "Show or hide the sidebar", kind: .go, key: "s", mods: [.control, .command], keys: "⌃⌘S"),
        .init(id: "settings", label: "Settings", kind: .go, key: ",", mods: .command, keys: "⌘,"),
        .init(id: "shortcuts", label: "Keyboard shortcuts", kind: .go, key: "/", mods: .command, keys: "⌘/"),
        .init(id: "tile", label: "Go to window 1–4", kind: .split, key: "1", mods: .command, keys: "⌘1–4", elsewhere: true),
        .init(id: "next-tile", label: "Next window", kind: .split, key: "]", mods: [.command, .shift], keys: "⇧⌘]"),
        .init(id: "prev-tile", label: "Previous window", kind: .split, key: "[", mods: [.command, .shift], keys: "⇧⌘["),
        .init(id: "conductor", label: "Open this project’s Conductor", kind: .agents, key: "c", mods: [.command, .shift], keys: "⇧⌘C"),
        .init(id: "prev-conductor", label: "Previous project’s Conductor", kind: .agents, key: .upArrow, mods: [.option, .command], keys: "⌥⌘↑"),
        .init(id: "next-conductor", label: "Next project’s Conductor", kind: .agents, key: .downArrow, mods: [.option, .command], keys: "⌥⌘↓"),
        .init(id: "back-agents", label: "Back to the agents list", kind: .agents, key: "[", mods: .command, keys: "⌘[", elsewhere: true),
        .init(id: "stop", label: "Stop the agent", kind: .agents, key: ".", mods: .command, keys: "⌘."),
        .init(id: "aside", label: "Set the message aside", kind: .message, key: "s", mods: .command, keys: "⌘S", elsewhere: true),
        .init(id: "prompts", label: "Prompt library", kind: .message, key: "p", mods: .command, keys: "⌘P", elsewhere: true)
    ]

    /// The one before or after `current` in the list, round the ends; the first (or last) when none is open.
    static func step<T: Equatable>(_ list: [T], from current: T?, by n: Int) -> T? {
        guard !list.isEmpty else { return nil }
        guard let current, let i = list.firstIndex(of: current) else { return n > 0 ? list.first : list.last }
        return list[(i + n + list.count) % list.count]
    }
}

/// Buttons the eye never sees and the keyboard does; holding ⌘ lists them too. Only what can be done now is there.
struct ShortcutKeys: View {
    let act: [String: () -> Void]

    var body: some View {
        ForEach(Shortcut.all.filter { !$0.elsewhere && act[$0.id] != nil }) { s in
            Button(s.label) { act[s.id]?() }
                .keyboardShortcut(s.key, modifiers: s.mods)
                .opacity(0).frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// ⌘/: every shortcut.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Shortcut.Kind.allCases, id: \.self) { kind in
                    Section {
                        ForEach(Shortcut.all.filter { $0.kind == kind }) { s in
                            HStack {
                                Text(s.label).superFont(15).foregroundStyle(Theme.textPrimary)
                                Spacer(minLength: 12)
                                Text(s.keys).superFont(14, weight: .medium).foregroundStyle(Theme.textSecondary)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Theme.hover, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .listRowBackground(Theme.card)
                            .accessibilityElement(children: .combine)
                        }
                    } header: { Text(kind.rawValue).textCase(nil) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Keyboard shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) } }
        }
    }
}
