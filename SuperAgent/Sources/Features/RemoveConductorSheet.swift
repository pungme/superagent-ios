import SwiftUI

/// "Remove Conductor" on the phone (the Conductor list's swipe or long-press, a project's long-press): the same calm
/// sheet as the Mac's (desktop RemoveConductor.tsx). It names the project, says what stops and what stays, and lists
/// the agents that keep working. Cancel is the default; the Mac does the removing; the list offers Undo after.
struct RemoveConductorSheet: View {
    let preview: WireRemovePreview
    var remove: () async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    private var words: ConductorRemove.Words {
        ConductorRemove.words(name: preview.name, agents: preview.agents, running: preview.running.count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(words.title)
                        .superFont(20, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    group("Stops", lines: words.stops, mark: "stop.fill", tint: Theme.textTertiary)
                    group("Stays", lines: words.stays, mark: "checkmark", tint: Theme.working)
                    if let head = words.runningHead {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(head).superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary)
                            ForEach(preview.running.prefix(8)) { a in
                                HStack(spacing: 8) {
                                    Circle().fill(Color.blue).frame(width: 7, height: 7)
                                    if !a.ref.isEmpty {
                                        Text(a.ref).font(.caption2.monospaced()).foregroundStyle(Theme.textSecondary)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Theme.hover, in: RoundedRectangle(cornerRadius: 4))
                                    }
                                    Text(a.title).superFont(14).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                }
                            }
                            if preview.running.count > 8 {
                                Text("+\(preview.running.count - 8) more").superFont(13).foregroundStyle(Theme.textTertiary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.border))
                        .accessibilityIdentifier("remove-conductor-running")
                    }
                }
                .padding(20)
            }
            .background(Theme.content)
            // The decision stays in reach at the sheet's first height, under the words.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let error { Text(error).superFont(13).foregroundStyle(Theme.danger) }
                    Button(role: .destructive) {
                        busy = true
                        Task {
                            let failed = await remove()
                            busy = false
                            if let failed { error = failed } else { dismiss() }
                        }
                    } label: {
                        Text(busy ? "Removing…" : words.confirm)
                            .superFont(16, weight: .semibold)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(busy)
                    .accessibilityIdentifier("remove-conductor-confirm")
                }
                .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
                .background(Theme.content)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("remove-conductor-cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("remove-conductor")
    }

    private func group(_ label: String, lines: [String], mark: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(.caption.weight(.semibold)).tracking(0.5).foregroundStyle(Theme.textTertiary)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: mark).font(.system(size: 9, weight: .bold)).foregroundStyle(tint).frame(width: 14)
                    Text(line).superFont(15).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// After a removal: one line and Undo, for a few seconds.
struct RemovedConductorToast: View {
    let text: String
    var undo: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(text).superFont(14).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 8)
            Button("Undo", action: undo)
                .superFont(14, weight: .semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("remove-conductor-undo")
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .background(Color(white: 0.13).opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        // A hairline so it stands apart from a dark list behind it.
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .padding(.horizontal, 16).padding(.bottom, 12)
        // A container: its own id must not replace the Undo button's.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("remove-conductor-toast")
    }
}
