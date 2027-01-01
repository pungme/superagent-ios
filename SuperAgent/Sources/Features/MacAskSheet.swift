import SwiftUI

/// One of the Mac's own questions (Protocol/MacAsk.swift), whole, with its buttons in reach at the bottom.
struct MacAskSheet: View {
    let connection: Connection
    let ask: WireMacAsk
    /// Answered, or gone. With a question: it reads differently now.
    var done: (WireMacAsk?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var ticked: Set<String> = []
    @State private var sending: String?
    @State private var problem: String?
    /// The Mac can put another question in this one's place with the finger already on its way down.
    @State private var answerRest = AnswerRest()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(ask.title).superFont(20, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("mac-ask-title")
                    Text(ask.text).superFont(15).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mac-ask-text")
                    if let items = ask.items, !items.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(items) { i in
                                if i.id != items.first?.id { Divider() }
                                row(i)
                            }
                        }
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.border))
                    }
                    if let note = ask.note {
                        Text(note).superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let m = ask.menu { days(m) }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.content)
            .safeAreaInset(edge: .bottom) { foot }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Not an answer: the Mac's question stays, or (closing, deleting) nothing happens.
                    Button(ask.workspaceId == nil ? "Close" : "Cancel") { dismiss() }.accessibilityIdentifier("mac-ask-aside")
                }
            }
        }
        // Whole from the start when it would not fit: no answer in reach above words that are cut.
        .presentationDetents(ask.items == nil && ask.text.count < 330 && ask.buttons.count < 4 ? [.medium, .large] : [.large])
        .interactiveDismissDisabled(sending != nil)
    }

    @ViewBuilder
    private func row(_ i: WireMacAsk.Item) -> some View {
        let on = ticked.contains(i.id)
        let line = HStack(alignment: .top, spacing: 12) {
            if ask.pick == true {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").superFont(20)
                    .foregroundStyle(on ? Theme.accent : Theme.textTertiary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(i.title).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                if let t = i.text { Text(t).superFont(13).foregroundStyle(Theme.textSecondary) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let s = i.size { Text(s).superFont(13).foregroundStyle(Theme.textSecondary).monospacedDigit() }
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        if ask.pick == true {
            Button { if on { ticked.remove(i.id) } else { ticked.insert(i.id) } } label: { line }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("mac-ask-item-\(i.id)")
        } else {
            line.accessibilityElement(children: .combine)
        }
    }

    private func days(_ m: WireMacAsk.Menu) -> some View {
        HStack {
            Text(m.label).superFont(15).foregroundStyle(Theme.textPrimary)
            Spacer()
            Menu {
                ForEach(m.options) { o in
                    Button { send(o.id) } label: { if o.id == m.value { Label(o.label, systemImage: "checkmark") } else { Text(o.label) } }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(m.options.first { $0.id == m.value }?.label ?? "").superFont(15, weight: .medium)
                    Image(systemName: "chevron.up.chevron.down").superFont(11, weight: .semibold)
                }
                .foregroundStyle(Theme.accent).frame(minHeight: 44)
            }
            .accessibilityIdentifier("mac-ask-menu")
        }
        .disabled(sending != nil)
    }

    private var foot: some View {
        VStack(spacing: 8) {
            if let problem {
                Text(problem).superFont(13, weight: .medium).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mac-ask-problem")
            }
            ForEach(ask.buttons) { b in button(b) }
            if ask.buttons.contains(where: { $0.proof == true }) {
                Text("\(Image(systemName: "lock.fill")) asks for \(ApprovalKey.check == "Passcode" ? "your passcode" : ApprovalKey.check) first.")
                    .superFont(12).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Theme.content)
        .disabled(sending != nil)
        .modifier(AnswerPlace(rest: answerRest, key: ask.kind, request: ask.id))
        #if DEBUG
        .background { if TapWatch.arrive == "mac" { TapWatch.Mark(id: ask.id) } }
        #endif
    }

    /// The app's red is for dark surfaces and marks: as words on a pale button it needs a darker one.
    private static let danger = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.50, blue: 0.50, alpha: 1) : UIColor(red: 0.74, green: 0.11, blue: 0.11, alpha: 1) })

    private func button(_ b: WireMacAsk.Button) -> some View {
        let ready = ask.ready(b, ticked: ticked)
        return Button { send(b.id, proof: b.proof == true) } label: {
            HStack(spacing: 8) {
                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        if b.proof == true { Image(systemName: "lock.fill").superFont(11) }
                        Text(sending == b.id ? "Sending…" : ask.label(b, ticked: ticked)).superFont(16, weight: .semibold)
                    }
                    if let h = b.hint { Text(h).superFont(12.5).multilineTextAlignment(.center) }
                }
            }
            .foregroundStyle(b.look == "primary" ? Theme.accentFg : b.look == "danger" ? Self.danger : Theme.textPrimary)
            .padding(.vertical, 8).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(b.look == "primary" ? Theme.accent : b.look == "danger" ? Theme.danger.opacity(0.12) : Theme.hover,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .opacity(ready ? 1 : 0.45)
        .accessibilityIdentifier("mac-ask-\(b.id)")
    }

    private func send(_ id: String, proof: Bool = false) {
        guard answerRest.takesAnswer(ask.kind) else { return }
        problem = nil
        sending = id
        Task {
            defer { sending = nil }
            if proof {
                switch await FaceID.confirm(connection: connection, reason: "\(ask.title) Answer: \(ask.buttons.first { $0.id == id }?.label ?? "yes")") {
                case .ok: break
                case .cancelled: return
                case .unavailable: problem = "Set a passcode on this device to answer this here, or answer on your Mac."; return
                case .failed(let why): problem = why; return
                }
            }
            do {
                let next = try await connection.answerMacAsk(ask, button: id, ids: ask.items.map { $0.map(\.id).filter(ticked.contains) } ?? [])
                Haptics.success()
                done(next)
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Shows a question this phone started (Close, Delete agent…) over whatever view started it.
struct OwnMacAsk: ViewModifier {
    let connection: Connection
    @Binding var ask: WireMacAsk?
    var after: () -> Void = {}
    func body(content: Content) -> some View {
        content.sheet(item: $ask) { a in
            MacAskSheet(connection: connection, ask: a) { next in ask = next; after() }.id(a.id)
        }
    }
}

/// The clean-up questions the Mac shows by itself: a quiet bar over the app, and the sheet when it is tapped.
struct MacAskLayer: ViewModifier {
    let connection: Connection
    @State private var shown: String?

    private var asks: [WireMacAsk] { connection.macAsks }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if let ask = asks.first { bar(ask) }
            content
        }
        .animation(AppMotion.animation(.navigation), value: asks.first?.id)
        // By what it is about, not by id: reworded on the Mac, the sheet shows it as it reads now.
        .sheet(isPresented: Binding(get: { shown != nil && asks.contains { $0.kind == shown } }, set: { if !$0 { shown = nil } })) {
            if let ask = asks.first(where: { $0.kind == shown }) {
                MacAskSheet(connection: connection, ask: ask) { _ in
                    #if DEBUG
                    if TapWatch.arrive == "mac" { return }
                    #endif
                    shown = nil
                }.id(ask.id)
            }
        }
        // Another Mac is on screen: its questions are its own.
        .onChange(of: connection.machine.id) { shown = nil }
        #if DEBUG
        .task(id: connection.machine.id) {
            guard connection.machine.id == "harness" else { return }
            connection.harnessMacAskStart()
            if ProcessInfo.processInfo.arguments.contains("-macAskSheet") { shown = asks.first?.kind }
        }
        #endif
    }

    private func bar(_ ask: WireMacAsk) -> some View {
        Button { shown = nil; Task { @MainActor in shown = ask.kind } } label: {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").superFont(14).foregroundStyle(Theme.textSecondary)
                Text(ask.title).superFont(14, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Spacer(minLength: 8)
                Text("Review").superFont(14, weight: .semibold).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mac-ask-bar")
    }
}
