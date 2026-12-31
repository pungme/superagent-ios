import SwiftUI

/// "Delete 31 closed agents?" on the iPhone and iPad: the Mac's own confirmation (desktop BulkDelete.tsx), answered
/// from here. See Protocol/BulkDelete.swift for whose question it is and what the answer may do.
struct BulkDeleteSheet: View {
    let connection: Connection
    let ask: WireBulkAsk
    var done: () -> Void

    @State private var answers: [String: Bool] = [:]
    @State private var showFacts = false
    @State private var showList = false
    @State private var showEdits = false
    /// Delete was pressed while the Mac was still saving: it goes the moment the check is done.
    @State private var pressed = false
    @State private var sending = false
    @State private var error: String?

    private var d: BulkDecision { BulkDecision(ask: ask, answers: answers) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(d.title)
                            .superFont(20, weight: .semibold).foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("bulk-delete-title")
                        Text(d.intro).superFont(15).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if d.checking {
                        checking
                    } else {
                        if let line = d.headline {
                            Text(line).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("bulk-delete-headline")
                        }
                        if let q = d.next { question(q) } else if !d.asks.isEmpty {
                            Text("Thanks, that is everything.").superFont(14).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if let line = d.editsLine {
                        folding(line, label: "View", open: $showEdits) {
                            ForEach(ask.projectEdits?.files ?? [], id: \.self) { fact($0) }
                        }
                    }
                    if !ask.missing.isEmpty {
                        Text("No agent #\(ask.missing.map(String.init).joined(separator: ", #")).")
                            .superFont(13).foregroundStyle(Theme.textTertiary)
                    }
                    details
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.content)
            .safeAreaInset(edge: .bottom) { foot }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { send(nil) }.disabled(sending).accessibilityIdentifier("bulk-delete-cancel")
                }
            }
        }
        // Whole when it may ask something: at half height its answers were under the fold, with only Delete in reach.
        .presentationDetents(d.needsCheck ? [.large] : [.medium, .large])
        // Asked again after the link came back; the Mac repeats what it has.
        .task(id: connection.state == .connected) {
            guard d.checking, connection.state == .connected else { return }
            await connection.bulkDeleteCheck(ask.requestId)
        }
        .onChange(of: d.checking) { _, checking in if !checking, pressed { send(d.yes) } }
    }

    private var checking: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: ask.progress.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0.04 } ?? 0.04)
                .tint(Theme.accent)
            Text(d.checkingLine).superFont(14).foregroundStyle(Theme.textSecondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bulk-delete-checking")
    }

    private func question(_ q: WireBulkFound) -> some View {
        let n = (d.asks.firstIndex(of: q) ?? 0) + 1
        let left = d.asks.count - n
        let item = ask.items.first { $0.chatId == q.chatId }
        return VStack(alignment: .leading, spacing: 10) {
            if d.asks.count > 1 {
                Text("Question \(n) of \(d.asks.count)").superFont(12, weight: .semibold).foregroundStyle(Theme.textTertiary)
            }
            if let item {
                Text(BulkDeleteWords.name(item)).superFont(16, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(q.words).superFont(14).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            // The one the Mac recommends first.
            if q.recommend == "keep" { keep(q); delete(q) } else { delete(q); keep(q) }
            Button(showFacts ? "Hide" : "Show me") { showFacts.toggle() }
                .superFont(14, weight: .medium).foregroundStyle(Theme.accent).buttonStyle(.plain)
                .frame(minHeight: 32)
                .accessibilityIdentifier("bulk-delete-show")
            if showFacts {
                if q.details.isEmpty { fact("Nothing more to show.") } else { ForEach(q.details, id: \.self) { fact($0) } }
            }
            if left > 0 {
                Divider()
                Text("The same for the other \(left):").superFont(13).foregroundStyle(Theme.textTertiary)
                HStack(spacing: 18) {
                    Button("Delete them") { answer { $0.answerAll(true) } }.accessibilityIdentifier("bulk-delete-all-delete")
                    Button("Keep them") { answer { $0.answerAll(false) } }.accessibilityIdentifier("bulk-delete-all-keep")
                }
                .superFont(14, weight: .medium).foregroundStyle(Theme.accent).buttonStyle(.plain)
                .frame(minHeight: 32)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.borderStrong))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk-delete-question")
    }

    private func delete(_ q: WireBulkFound) -> some View {
        choice("Delete (work is saved)", first: q.recommend != "keep") { answer { $0.answers[q.chatId] = true } }
            .accessibilityIdentifier("bulk-delete-answer-delete")
    }
    private func keep(_ q: WireBulkFound) -> some View {
        choice("Keep it", first: q.recommend == "keep") { answer { $0.answers[q.chatId] = false } }
            .accessibilityIdentifier("bulk-delete-answer-keep")
    }
    private func choice(_ title: String, first: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).superFont(15, weight: .medium)
                .foregroundStyle(first ? Theme.accentFg : Theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(first ? Theme.accent : Theme.hover, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(showList ? "Hide details" : "Details") { showList.toggle() }
                .superFont(14, weight: .medium).foregroundStyle(Theme.accent).buttonStyle(.plain)
                .frame(minHeight: 32)
                .accessibilityIdentifier("bulk-delete-details")
            if showList {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(ask.items) { i in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if let t = i.ticket { Text("#\(String(t))").superFont(13).foregroundStyle(Theme.textTertiary).monospacedDigit() }
                                Text(i.title.isEmpty ? "Untitled" : i.title).superFont(14).foregroundStyle(Theme.textPrimary).lineLimit(1)
                            }
                            Text(d.said(i)).superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var foot: some View {
        VStack(spacing: 8) {
            if let error {
                Text(error).superFont(13).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                    .accessibilityIdentifier("bulk-delete-error")
            }
            Text(d.checking ? (pressed ? "Saving its work first…" : "Checking…") : d.tally)
                .superFont(13).foregroundStyle(Theme.textSecondary).monospacedDigit()
                .accessibilityIdentifier("bulk-delete-tally")
            Button(role: .destructive) {
                if d.checking { pressed = true } else { send(d.yes) }
            } label: {
                Text(sending ? "Sending…" : d.button)
                    .superFont(16, weight: .semibold)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(pressed || sending)
            .accessibilityIdentifier("bulk-delete-confirm")
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        .background(Theme.content)
    }

    private func fact(_ s: String) -> some View {
        Text(s).superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func folding(_ line: String, label: String, open: Binding<Bool>, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line).superFont(13).foregroundStyle(Theme.textTertiary).fixedSize(horizontal: false, vertical: true)
            Button(open.wrappedValue ? "Hide" : label) { open.wrappedValue.toggle() }
                .superFont(13, weight: .medium).foregroundStyle(Theme.accent).buttonStyle(.plain).frame(minHeight: 28)
            if open.wrappedValue { content() }
        }
    }

    private func answer(_ change: (inout BulkDecision) -> Void) {
        var next = d
        change(&next)
        answers = next.answers
        showFacts = false
    }

    private func send(_ ids: [String]?) {
        sending = true
        error = nil
        Task {
            let r = await connection.bulkDeleteAnswer(ask.requestId, ids: ids)
            sending = false
            pressed = false
            switch r {
            case .sent, .gone: done()
            case .checking: error = "Your Mac is still saving their work. Try again in a moment."
            case .failed(let why): error = why
            }
        }
    }
}

/// Over the whole app: the sheet when a question comes up, a bar while it is put aside, and the line with Undo after.
struct BulkDeleteLayer: ViewModifier {
    let connection: Connection
    @State private var shown: String?
    /// Swiped down: not an answer. The bar keeps it in reach.
    @State private var aside: Set<String> = []

    private var ask: WireBulkAsk? { connection.bulkDelete.asks.first }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if let ask { bar(ask) }
            content
        }
        .overlay(alignment: .bottom) {
            if let n = connection.bulkDelete.note {
                toast(n).transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: n) {
                        try? await Task.sleep(for: .seconds(max(0.5, n.until.timeIntervalSinceNow) + (n.undo == nil ? 0 : 3)))
                        if !Task.isCancelled, connection.bulkDelete.note == n { connection.bulkDelete.note = nil }
                    }
            }
        }
        .animation(AppMotion.animation(.navigation), value: connection.bulkDelete.note)
        .animation(AppMotion.animation(.navigation), value: ask?.requestId)
        .sheet(isPresented: Binding(get: { shown != nil && shown == ask?.requestId }, set: { open in
            guard !open else { return }
            if let id = shown { aside.insert(id) }
            shown = nil
        })) {
            if let ask { BulkDeleteSheet(connection: connection, ask: ask) { shown = nil }.id(ask.requestId) }
        }
        .onChange(of: ask?.requestId, initial: true) { _, id in
            if let id, !aside.contains(id) { shown = id } else { shown = nil }
        }
        #if DEBUG
        .task(id: connection.machine.id) { if connection.machine.id == "harness" { connection.harnessBulkStart() } }
        #endif
    }

    private func bar(_ ask: WireBulkAsk) -> some View {
        Button {
            // Another sheet may have kept ours from coming up: let go of it first, then ask for it again.
            shown = nil
            Task { @MainActor in shown = ask.requestId }
        } label: {
            HStack(spacing: 10) {
                Circle().fill(Theme.needsYou).frame(width: 8, height: 8)
                Text(BulkDecision(ask: ask).title).superFont(14, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Spacer(minLength: 8)
                Text("Review").superFont(14, weight: .semibold).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bulk-delete-bar")
    }

    private func toast(_ n: BulkDeleteState.Note) -> some View {
        HStack(spacing: 12) {
            Text(n.text).superFont(14).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 8)
            if let batch = n.undo {
                Button("Undo") { Task { await connection.bulkDeleteUndo(batch) } }
                    .superFont(14, weight: .semibold).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("bulk-delete-undo")
            }
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 8)
        .frame(maxWidth: 460)
        .background(Color(white: 0.13).opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .padding(.horizontal, 16).padding(.bottom, 64)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk-delete-toast")
    }
}
