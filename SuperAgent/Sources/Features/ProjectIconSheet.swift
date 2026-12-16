import PhotosUI
import SwiftUI
import UIKit

/// A project's icon, changed from the phone (the Mac's `ProjectLookSheet`): a picture, an emoji or
/// letters on a colour, or back to the folder's own; Undo puts the last one back. Display only: the
/// folder and git are never touched. The phone draws the badge itself (the Mac's `drawBadgePng` look)
/// and sends a PNG, so the Mac stores exactly what the preview shows (`project.setLook`, Mac level 13).
struct ProjectIconSheet: View {
    let connection: Connection
    let workspace: WireWorkspace
    @Environment(\.dismiss) private var dismiss

    enum Kind: String, CaseIterable, Identifiable {
        case picture = "Picture", emoji = "Emoji", letters = "Letters"
        var id: String { rawValue }
    }

    /// The Mac's `BADGE_COLORS`, in its order.
    static let colors: [(name: String, hex: String)] = [
        ("red", "#e5484d"), ("orange", "#f76b15"), ("yellow", "#f5b70a"), ("green", "#30a46c"),
        ("teal", "#12a594"), ("blue", "#0090ff"), ("indigo", "#3e63dd"), ("purple", "#8e4ec6"),
        ("pink", "#d6409f"), ("brown", "#a18072"), ("gray", "#6f6e77"), ("black", "#1c1c1f")
    ]

    @State private var kind: Kind = .emoji
    @State private var emoji = "🚀"
    @State private var letters = ""
    @State private var color = "#0090ff"
    @State private var picked: UIImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        preview
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                            .accessibilityIdentifier("icon-preview")
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    Picker("Icon", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("icon-kind")
                    switch kind {
                    case .picture:
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label(picked == nil ? "Choose a picture…" : "Choose another…", systemImage: "photo")
                        }
                        .accessibilityIdentifier("icon-choose-picture")
                    case .emoji:
                        TextField("Emoji", text: $emoji)
                            .font(.system(size: 28))
                            .accessibilityIdentifier("icon-emoji")
                    case .letters:
                        TextField("1 to 3 letters", text: $letters)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("icon-letters")
                    }
                    if kind != .picture { colorRow }
                }
                Section {
                    Button("Use the folder's own icon") { send(nil) }
                        .accessibilityIdentifier("icon-folder-own")
                    Button("Undo last change") { undo() }
                        .accessibilityIdentifier("icon-undo")
                } footer: {
                    Text("Only how Superagent shows the project changes; the folder and git are not touched.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle(workspace.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(busy || !ready)
                        .accessibilityIdentifier("icon-save")
                }
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        picked = img
                    }
                }
            }
            .onAppear { letters = Self.initials(workspace.name) }
        }
    }

    private var colorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Self.colors, id: \.hex) { c in
                    Button { color = c.hex } label: {
                        Circle().fill(Color(spaceHex: c.hex))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().strokeBorder(Color.primary, lineWidth: color == c.hex ? 2.5 : 0).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.name)
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 4)
        }
    }

    private var ready: Bool {
        switch kind {
        case .picture: return picked != nil
        case .emoji: return Self.cleanEmoji(emoji) != nil
        case .letters: return Self.cleanLetters(letters) != nil
        }
    }

    @ViewBuilder private var preview: some View {
        switch kind {
        case .picture:
            if let picked { Image(uiImage: picked).resizable().scaledToFill() }
            else { Color.gray.opacity(0.2).overlay(Image(systemName: "photo").font(.title).foregroundStyle(.secondary)) }
        case .emoji:
            Badge(text: Self.cleanEmoji(emoji) ?? "?", letters: false, hex: color)
        case .letters:
            Badge(text: Self.cleanLetters(letters) ?? "?", letters: true, hex: color)
        }
    }

    /// The Mac's `drawBadgePng`: a diagonal gradient of the colour, a soft shine on top, white text.
    struct Badge: View {
        let text: String
        let letters: Bool
        let hex: String
        var body: some View {
            GeometryReader { g in
                let s = g.size.width
                let count = text.count
                let scale: CGFloat = letters ? (count >= 3 ? 0.36 : count == 2 ? 0.46 : 0.56) : 0.58
                ZStack {
                    LinearGradient(colors: [Color(spaceHex: hex).mix(with: .white, by: 0.18),
                                            Color(spaceHex: hex).mix(with: .black, by: 0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.6))
                    Text(text)
                        .font(letters ? .system(size: s * scale, weight: .bold, design: .rounded) : .system(size: s * scale))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.26), radius: s * 0.03, y: letters ? 0 : s * 0.02)
                        .offset(y: s * (letters ? 0.03 : 0.05))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: Words (shared/project-look.ts cleanEmoji / cleanLetters)

    static func cleanEmoji(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first, t.count == 1 else { return nil }
        return first.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0xFF) } ? t : nil
    }

    static func cleanLetters(_ raw: String) -> String? {
        let t = raw.filter { $0.isLetter || $0.isNumber }.uppercased()
        return (1...3).contains(t.count) ? t : nil
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let s = words.count >= 2 ? words.prefix(2).compactMap(\.first).map(String.init).joined() : String(name.filter(\.isLetter).prefix(2))
        return s.uppercased()
    }

    // MARK: Sending

    @MainActor private func pngDataURI() -> String? {
        let size: CGFloat = 256
        let image: UIImage?
        switch kind {
        case .picture:
            guard let picked else { return nil }
            image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: {
                let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
            }()).image { _ in
                let r = picked.size, k = max(size / r.width, size / r.height)
                let w = r.width * k, h = r.height * k
                picked.draw(in: CGRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h))
            }
        case .emoji, .letters:
            let view = preview.frame(width: size, height: size)
            let r = ImageRenderer(content: view)
            r.scale = 1
            image = r.uiImage
        }
        guard let png = image?.pngData(), png.count < 290_000 else { return nil }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    private func save() {
        guard let uri = pngDataURI() else { error = "That picture could not be used."; return }
        send(uri)
    }

    private func send(_ uri: String?) {
        busy = true; error = nil
        Task {
            do {
                try await connection.setProjectIcon(workspaceId: workspace.id, dataUri: uri)
                Haptics.tap()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func undo() {
        busy = true; error = nil
        Task {
            do { try await connection.setProjectIcon(workspaceId: workspace.id, dataUri: nil, undo: true); dismiss() }
            catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
