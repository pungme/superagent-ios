import SwiftUI
import UIKit

/// A text file of the project, to change and save on the Mac. A save names the version that was opened: is the file
/// another by now, nothing is written, and what the person typed stays here.
struct FileEditor: View {
    let connection: Connection
    let ref: FileRef
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    /// What the Mac has, as far as this phone knows.
    @State private var saved: String?
    @State private var rev = ""
    @State private var why: String?
    @State private var saving = false
    @State private var discarding = false
    @State private var newer: String?
    @State private var error: String?

    private var dirty: Bool { saved != nil && text != saved }

    var body: some View {
        NavigationStack {
            Group {
                if saved != nil {
                    PlainTextEditor(text: $text)
                } else if let why {
                    ContentUnavailableView {
                        Label("Can’t edit it here", systemImage: "pencil.slash")
                    } description: { Text(why) } actions: { Button("Try again") { Task { await open() } } }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.content)
            .navigationTitle((ref.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(dirty ? "Cancel" : "Close") { if dirty { discarding = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Save", action: save).disabled(!dirty || connection.state != .connected)
                            .keyboardShortcut("s", modifiers: .command)
                            .accessibilityIdentifier("file-save")
                    }
                }
            }
        }
        .task { if saved == nil { await open() } }
        .alert("Discard your changes?", isPresented: $discarding) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        } message: { Text("What you changed in this file has not been saved.") }
        .alert(newer == "gone" ? "The file is gone" : "The file changed on the Mac",
               isPresented: Binding(get: { newer != nil }, set: { if !$0 { newer = nil } }), presenting: newer) { reason in
            if reason == "gone" {
                Button("Copy my text and close") { UIPasteboard.general.string = text; dismiss() }
            } else {
                Button("Copy my text, load the Mac’s") { UIPasteboard.general.string = text; Task { await open() } }
            }
            Button("Keep editing", role: .cancel) {}
        } message: { reason in
            Text(reason == "gone"
                ? "It was deleted or moved on the Mac, so nothing was saved. Your text is still here."
                : "Someone changed it after you opened it, so nothing was saved and the newer version is safe. Copy your text, then put your change into the Mac’s version.")
        }
        .alert("Couldn’t save it", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text((error ?? "") + "\nYour text is still here.") }
    }

    private func open() async {
        why = nil
        do {
            let f = try await connection.openFile(ref)
            guard f.ok, let t = f.text, let r = f.rev else {
                // While something is being edited it stays: only the reason is said.
                if saved == nil { why = f.why ?? "The Mac could not open it." } else { error = f.why }
                return
            }
            rev = r; saved = t; text = t
        } catch {
            if saved == nil { why = error.localizedDescription } else { self.error = error.localizedDescription }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let sent = text
        Task {
            defer { saving = false }
            do {
                let r = try await connection.writeFile(ref, rev: rev, text: sent)
                guard r.saved, let next = r.rev else { newer = r.reason ?? "changed"; return }
                rev = next; saved = sent
                Haptics.success()
                onSaved()
                // Typed on while it was saving: still open, with that to save.
                if text == sent { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// Text exactly as typed: no smart quotes, dashes, corrections or capitals, which would break code.
private struct PlainTextEditor: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.delegate = context.coordinator
        v.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        v.adjustsFontForContentSizeCategory = true
        v.textColor = UIColor(Theme.textPrimary)
        v.backgroundColor = .clear
        v.textContainerInset = UIEdgeInsets(top: 14, left: 10, bottom: 24, right: 10)
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.spellCheckingType = .no
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.smartInsertDeleteType = .no
        v.inlinePredictionType = .no
        v.keyboardDismissMode = .interactive
        v.isFindInteractionEnabled = true
        v.alwaysBounceVertical = true
        v.accessibilityIdentifier = "file-editor"
        v.text = text
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        if v.text != text { v.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        let parent: PlainTextEditor
        init(_ parent: PlainTextEditor) { self.parent = parent }
        func textViewDidChange(_ v: UITextView) { parent.text = v.text }
    }
}
