import SwiftUI

/// The Mac's prompt library over a chat: find one, read it, put it in the message box; add, edit, delete.
/// Inserting never sends. A phone gets the list and each prompt on a page of its own; with the room
/// (an iPad, an open iPhone Duo) the two stand side by side.
struct PromptLibrarySheet: View {
    let library: PromptLibrary
    let connected: Bool
    /// No once the Mac came back on a version from before the library, with this open.
    var macHasIt = true
    /// What is typed in the message box, to keep as a prompt.
    var boxText = ""
    let insert: (WireLibraryPrompt) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var path: [String] = []
    /// Side by side: the prompt shown on the right.
    @State private var selected: String?
    @State private var form: PromptForm.Start?
    @State private var problem: String?
    /// The prompt whose whole text is on its way before it goes into the box.
    @State private var fetching: String?
    /// Deleted while this is open: "Undo" stands at the foot until used or closed.
    @State private var undoShown = false
    @State private var roomy = false
    @FocusState private var searching: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Two columns: with the room, words small enough for half of it, and something to show in both.
    private var wide: Bool { roomy && !typeSize.isAccessibilitySize && !library.prompts.isEmpty }

    private static let wideFrom: CGFloat = 640
    private var shown: [WireLibraryPrompt] { PromptRules.search(library.prompts, query) }

    var body: some View {
        NavigationStack(path: $path) {
            HStack(spacing: 0) {
                list
                if wide {
                    Divider()
                    Group {
                        // Never an empty half: the one chosen, or the first in the list.
                        if let p = reading { detail(p).id(p.id) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.content)
                }
            }
            .navigationTitle("Prompt Library")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search prompts")
            .searchFocused($searching)
            // With a keyboard attached it opens in the search field: Close and New Prompt stay in sight all the same.
            .searchPresentationToolbarBehavior(KeyboardRoom.hardwareAttached ? .avoidHidingContent : .automatic)
            // Return on a keyboard takes the first one, as on the Mac; the on-screen Search key only searches.
            .onSubmit(of: .search) { if KeyboardRoom.hardwareAttached, let p = shown.first { use(p) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("prompts-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { form = .init() } label: { Label("New Prompt", systemImage: "plus") }
                        .accessibilityIdentifier("prompts-new")
                }
            }
            .navigationDestination(for: String.self) { id in
                if let p = prompt(id) {
                    detail(p).navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
                } else {
                    ContentUnavailableView("This prompt was deleted", systemImage: "trash")
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.wideFrom } action: { now in
            guard roomy != now else { return }
            roomy = now
            // Folded or unfolded over an open prompt: it stays the one being read.
            if now, let open = path.last { selected = open; path = [] } else if !now, let s = selected { path = [s]; selected = nil }
        }
        .sheet(item: $form) { start in
            PromptForm(library: library, start: start) { saved in
                query = ""
                if wide { selected = saved.id }
            }
        }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
        .presentationSizing(.page)
        .onAppear { library.onScreen += 1; if KeyboardRoom.hardwareAttached { searching = true } }
        .onDisappear { library.onScreen -= 1 }
        .task(id: connected) {
            library.readKept()
            if connected { await library.refresh() }
        }
    }

    /// Side by side: the prompt on the right.
    private var reading: WireLibraryPrompt? { shown.first { $0.id == selected } ?? shown.first }

    private func prompt(_ id: String?) -> WireLibraryPrompt? { id.flatMap { id in library.prompts.first { $0.id == id } } }

    // MARK: The list

    @ViewBuilder
    private var list: some View {
        List {
            if !connected || !macHasIt {
                Section {
                    Label {
                        Text(connected ? PromptLibrary.noLibrary + (library.kept == nil ? "" : " You can insert what is here.")
                             : library.kept == nil ? "Your Mac is not connected. Its prompts show here once it is."
                             : "Your Mac is not connected. You can insert what is here; changes need the Mac.")
                            .superFont(13).foregroundStyle(Theme.textSecondary)
                    } icon: { Image(systemName: connected ? "exclamationmark.circle" : "wifi.slash").foregroundStyle(Theme.textSecondary) }
                    .accessibilityIdentifier("prompts-offline")
                }
            }
            if query.isEmpty, let text = PromptRules.fromMessage(boxText), library.kept != nil {
                Section {
                    Button { form = .init(text: text) } label: {
                        Label("Save what is in the message box", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("prompts-save-box")
                }
            }
            if !shown.isEmpty {
                Section {
                    ForEach(shown) { row($0) }
                } footer: {
                    if let k = library.kept, k.total > k.prompts.count {
                        Text("The \(k.prompts.count.formatted()) used last, of \(k.total.formatted()). The others are on your Mac.")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("prompts-list")
        .overlay { placeholder }
        // Under the list, where the deleted one was: never over the open prompt's Insert.
        .safeAreaInset(edge: .bottom) { if undoShown, let p = library.deleted.last { undoBar(p) } }
        .frame(maxWidth: wide ? 330 : .infinity)
        .refreshable { await library.refresh() }
    }

    @ViewBuilder
    private var placeholder: some View {
        if shown.isEmpty {
            if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if library.kept != nil {
                ContentUnavailableView {
                    Label("No prompts yet", systemImage: "books.vertical")
                } description: {
                    Text("Keep the prompts you use again and again. They are here and on your Mac, in every project.")
                } actions: {
                    Button("New Prompt") { form = .init() }.buttonStyle(.borderedProminent)
                        .tint(Theme.accent).foregroundStyle(Theme.accentFg)
                    Button("Add the Examples") {
                        Task { do { try await library.addExamples() } catch { problem = "Not added. " + PromptLibrary.why(error) } }
                    }
                    .disabled(!connected)
                }
            } else if connected {
                ProgressView("Reading your Mac's prompts…")
            }
        }
    }

    private func row(_ p: WireLibraryPrompt) -> some View {
        HStack(spacing: 4) {
            Button { open(p) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    Text(PromptRules.preview(p)).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    if p.example == true {
                        Text("Example").superFont(11, weight: .medium).foregroundStyle(Theme.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("prompt-row")
            .accessibilityHint("Opens the whole prompt")
            Button { use(p) } label: {
                Group {
                    if fetching == p.id { ProgressView().controlSize(.small) } else {
                        Image(systemName: "text.insert").superFont(15, weight: .medium)
                    }
                }
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel("Insert \(p.name)")
            .accessibilityIdentifier("prompt-row-insert")
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 6))
        .listRowBackground(wide && reading?.id == p.id ? Theme.accentSoft : nil)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { delete(p) } label: { Label("Delete", systemImage: "trash") }
            Button { edit(p) } label: { Label("Edit", systemImage: "pencil") }
        }
        .contextMenu {
            Button { use(p) } label: { Label("Insert", systemImage: "text.insert") }
            Button { edit(p) } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { delete(p) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: One prompt

    private func detail(_ p: WireLibraryPrompt) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if wide { Text(p.name).superFont(20, weight: .semibold).foregroundStyle(Theme.textPrimary) }
                PromptWords(prompt: p)
                if p.isCut {
                    HStack(spacing: 8) {
                        if connected { ProgressView().controlSize(.small) }
                        Text(connected ? "Reading the rest…" : "The rest of this long prompt is on your Mac.")
                            .superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            Button { use(p) } label: {
                Text("Insert").superFont(16, weight: .semibold)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(Theme.accentFg)
            }
            .buttonStyle(.hoverPlain)
            .accessibilityHint("Puts it in the message box. Nothing is sent.")
            .accessibilityIdentifier("prompt-insert")
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Theme.content)
        }
        .background(Theme.content)
        .toolbar {
            // Beside the list, "New Prompt" keeps its place and these come before it.
            ToolbarItemGroup(placement: .primaryAction) {
                Button { edit(p) } label: { Label("Edit", systemImage: "pencil") }
                    .accessibilityIdentifier("prompt-edit")
                Button { delete(p) } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("prompt-delete")
            }
        }
        .task(id: "\(p.id) \(p.updatedAt) \(connected)") { if p.isCut, connected { _ = try? await library.whole(p) } }
    }

    private func undoBar(_ p: WireLibraryPrompt) -> some View {
        HStack(spacing: 12) {
            Text("Kept for Undo: “\(p.name)”").superFont(14).foregroundStyle(Theme.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo") {
                Task {
                    do { try await library.restoreLast(); undoShown = false }
                    catch { problem = "Not brought back. " + PromptLibrary.why(error) }
                }
            }
            .superFont(14, weight: .semibold)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityIdentifier("prompts-undo")
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
        .padding(.horizontal, 16).padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: What a tap does

    private func open(_ p: WireLibraryPrompt) { if wide { selected = p.id } else { path = [p.id] } }

    private func use(_ p: WireLibraryPrompt) {
        guard fetching == nil else { return }
        fetching = p.id
        Task {
            defer { fetching = nil }
            do {
                let full = try await library.whole(p)
                insert(full)
                library.used(full)
                Haptics.tap()
                dismiss()
            } catch { problem = "This long prompt is not all on this device. " + PromptLibrary.why(error) }
        }
    }

    private func edit(_ p: WireLibraryPrompt) {
        Task {
            do { form = .init(try await library.whole(p)) }
            catch { problem = "This long prompt is not all on this device. " + PromptLibrary.why(error) }
        }
    }

    private func delete(_ p: WireLibraryPrompt) {
        path = []
        if selected == p.id { selected = nil }
        Task {
            do {
                try await library.remove(p)
                withAnimation(AppMotion.animation(.change)) { undoShown = true }
            } catch {
                if library.deleted.contains(where: { $0.id == p.id }) {
                    undoShown = true
                    problem = "Your Mac did not confirm deletion. Your words are kept for Undo. " + PromptLibrary.why(error)
                } else { problem = "Not deleted. " + PromptLibrary.why(error) }
            }
        }
    }
}

/// A prompt's words, its blanks marked.
private struct PromptWords: View {
    let prompt: WireLibraryPrompt
    /// Laid out in one piece, a text of 200,000 characters holds the app for seconds: pieces, made as they show.
    private var pieces: [Substring] {
        guard prompt.text.count > 6000 else { return [prompt.text[...]] }
        var out: [Substring] = []
        var rest = prompt.text[...]
        while !rest.isEmpty {
            let limit = rest.index(rest.startIndex, offsetBy: 3000, limitedBy: rest.endIndex) ?? rest.endIndex
            let end = limit == rest.endIndex ? limit : rest[..<limit].lastIndex(of: "\n").map { rest.index(after: $0) } ?? limit
            out.append(rest[..<end])
            rest = rest[end...]
        }
        return out
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { i, piece in
                Text(marked(i == pieces.count - 1 ? String(piece) : piece.hasSuffix("\n") ? String(piece.dropLast()) : String(piece)))
                    .superFont(15).foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for r in PromptRules.standing(prompt.blanks ?? [], in: text) {
            if let a = Range(r, in: out) { out[a].backgroundColor = Theme.accentSoft }
        }
        return out
    }
}

/// A new prompt, or one to change. What is written stays until it is saved or the person throws it away.
struct PromptForm: View {
    struct Start: Identifiable {
        let id = UUID()
        var prompt: WireLibraryPrompt?
        var name = ""
        var text = ""
        init(_ p: WireLibraryPrompt) { prompt = p; name = p.name; text = p.text }
        init(text: String = "") { self.text = text }
    }
    private enum Problem: Equatable { case words(String), changed(WireLibraryPrompt), gone, existed(WireLibraryPrompt) }

    let library: PromptLibrary
    let start: Start
    var saved: (WireLibraryPrompt) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var text: String
    @State private var busy = false
    @State private var problem: Problem?
    @State private var asksDiscard = false
    @FocusState private var inText: Bool

    init(library: PromptLibrary, start: Start, saved: @escaping (WireLibraryPrompt) -> Void = { _ in }) {
        self.library = library; self.start = start; self.saved = saved
        _name = State(initialValue: start.name)
        _text = State(initialValue: start.text)
    }

    private var empty: Bool { text.allSatisfy(\.isWhitespace) }
    /// A form opened on words that are not kept anywhere yet has something to lose from the start.
    private var unsaved: Bool { name != start.name || text != start.text || (start.prompt == nil && !empty) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Taken from the first line if empty", text: $name)
                        .disabled(busy)
                        .accessibilityLabel("Name").accessibilityIdentifier("prompt-name")
                }
                Section {
                    TextEditor(text: $text)
                        .disabled(busy)
                        .superFont(15.5).frame(minHeight: 220).focused($inText)
                        .accessibilityLabel("Prompt").accessibilityIdentifier("prompt-text")
                } header: { Text("Prompt") } footer: {
                    Text("A word in square brackets, like [subject], is a blank to fill in after inserting.")
                }
            }
            // Over the form, not in it: with the keyboard up the form scrolls, and this must be seen.
            .safeAreaInset(edge: .top, spacing: 0) {
                if let problem {
                    VStack(alignment: .leading, spacing: 10) { said(problem) }
                        .superFont(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
            .navigationTitle(start.prompt == nil ? "New Prompt" : "Edit Prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if unsaved { asksDiscard = true } else { dismiss() } }
                        .accessibilityIdentifier("prompt-cancel")
                        .confirmationDialog("Your changes are not saved.", isPresented: $asksDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                            Button("Keep Editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Save") { save(asNew: false) }.disabled(empty).accessibilityIdentifier("prompt-save")
                    }
                }
            }
            .onAppear { if start.prompt == nil, start.text.isEmpty { inText = true } }
        }
        .interactiveDismissDisabled(unsaved || busy)
    }

    @ViewBuilder
    private func said(_ problem: Problem) -> some View {
        switch problem {
        case .words(let w):
            Text(w).foregroundStyle(Theme.danger).accessibilityIdentifier("prompt-problem")
        case .changed(let theirs):
            Text("This prompt was changed on your Mac since you opened it.").accessibilityIdentifier("prompt-problem")
            Button("Save Mine as a New Prompt") { save(asNew: true) }.fontWeight(.semibold).frame(minHeight: 32)
            Button("Use the Mac's") { saved(theirs); dismiss() }.fontWeight(.semibold).frame(minHeight: 32)
        case .gone:
            Text("This prompt was deleted on your Mac.").accessibilityIdentifier("prompt-problem")
            Button("Save as a New Prompt") { save(asNew: true) }.fontWeight(.semibold).frame(minHeight: 32)
        case .existed(let p):
            Text("This text is in your library already, as “\(p.name)”.").accessibilityIdentifier("prompt-problem")
            Button("Done") { saved(p); dismiss() }.fontWeight(.semibold).frame(minHeight: 32)
        }
    }

    private func save(asNew: Bool) {
        guard !busy, !empty else { return }
        let size = text.utf16.count
        guard size <= PromptRules.maxText else {
            problem = .words("This is too long for a prompt (\(size.formatted()) characters, the most is \(PromptRules.maxText.formatted())).")
            return
        }
        busy = true
        problem = nil
        let old = asNew ? nil : start.prompt
        Task {
            defer { busy = false }
            do {
                switch try await library.save(id: old?.id, base: old?.updatedAt, name: name, text: text) {
                case let .saved(p, existed):
                    if existed { problem = .existed(p) } else { Haptics.success(); saved(p); dismiss() }
                case .changedOnMac(let theirs): problem = .changed(theirs)
                case .goneOnMac: problem = .gone
                }
            } catch { problem = .words("Not saved. " + PromptLibrary.why(error) + " Your words are still here.") }
        }
    }
}
