import PhotosUI
import SwiftUI

/// A card's tags, to take off or add.
struct CardTags: View {
    let tags: [String]
    let onChange: ([String]) -> Void
    @State private var new = ""

    var body: some View {
        Section("Tags") {
            ForEach(tags, id: \.self) { t in
                HStack {
                    Text(t)
                    Spacer()
                    Button { onChange(tags.filter { $0 != t }) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary) }
                        .buttonStyle(.borderless).accessibilityLabel("Remove tag \(t)")
                }
            }
            if tags.count < Self.most {
                TextField("Add a tag", text: $new).submitLabel(.done).onSubmit(add).accessibilityIdentifier("card-tag")
            }
        }
    }

    private func add() {
        let next = Self.adding(new, to: tags)
        new = ""
        if next != tags { onChange(next) }
    }

    /// What the Mac keeps (`cleanTags`): the rest it cuts off without a word.
    static let most = 12, longest = 32

    /// One tag more, unless it is there already.
    static func adding(_ raw: String, to tags: [String]) -> [String] {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Counted as the Mac does: an emoji is two or more.
        while t.utf16.count > longest { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, tags.count < most, !tags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return tags }
        return tags + [t]
    }
}

/// A card's pictures: seen, added from the photo library, taken off.
struct CardPictures: View {
    let connection: Connection
    @Binding var card: WireCard
    let onError: (String) -> Void
    @State private var loaded: [String: UIImage] = [:]
    @State private var missing: Set<String> = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var adding = 0
    @State private var viewing: Picture?

    private struct Picture: Identifiable { let path: String; let image: UIImage; var id: String { path } }

    var body: some View {
        Section("Pictures") {
            if !card.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) { ForEach(card.images, id: \.self) { thumb($0) } }.padding(.vertical, 4)
                }
            }
            PhotosPicker(selection: $picked, maxSelectionCount: 5, matching: .images) {
                HStack {
                    Label("Add pictures", systemImage: "photo.badge.plus")
                    Spacer()
                    if adding > 0 { ProgressView() }
                }
            }
            .disabled(adding > 0)
            // On this one row: on the section they would be on every row of it, and none would open.
            .onChange(of: picked) { _, items in add(items) }
            .fullScreenCover(item: $viewing) { p in
                PictureCover(image: p.image) { remove(p.path) }
            }
        }
    }

    private func thumb(_ path: String) -> some View {
        Group {
            if let img = loaded[path] {
                Button { viewing = Picture(path: path, image: img) } label: {
                    Image(uiImage: img).resizable().scaledToFill().frame(width: 92, height: 92).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain).accessibilityLabel("Picture").accessibilityIdentifier("card-picture")
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.hover).frame(width: 92, height: 92)
                    .overlay {
                        if missing.contains(path) {
                            Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.textTertiary).accessibilityLabel("This picture is no longer on the Mac")
                        } else { ProgressView() }
                    }
            }
        }
        .task(id: path) {
            guard loaded[path] == nil else { return }
            do {
                let d = try await connection.cardPicture(card: card.id, path: path)
                if let i = UIImage(data: d) { loaded[path] = i } else { missing.insert(path) }
            } catch is CancellationError {} catch { missing.insert(path) }
        }
    }

    private func add(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        picked = []
        adding = items.count
        Task {
            for item in items {
                defer { adding -= 1 }
                guard let a = await ChatView.attachment(from: item) else { onError("That photo could not be read. If it is in iCloud, wait for it to download and try again."); continue }
                do { card = try await connection.addCardPicture(card: card.id, jpeg: a.jpeg(maxBytes: Attachment.messageBudget)); Haptics.tap() }
                catch { onError(error.localizedDescription) }
            }
        }
    }

    private func remove(_ path: String) {
        Task {
            do { card = try await connection.removeCardPicture(card: card.id, path: path); Haptics.tap() }
            catch { onError(error.localizedDescription) }
        }
    }
}

private struct PictureCover: View {
    let image: UIImage
    let onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false

    var body: some View {
        NavigationStack {
            ZoomableImage(image: image).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.content)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                    ToolbarItem(placement: .destructiveAction) {
                        Button { asking = true } label: { Image(systemName: "trash") }.accessibilityLabel("Remove picture")
                    }
                }
                .alert("Remove this picture?", isPresented: $asking) {
                    Button("Remove", role: .destructive) { onRemove(); dismiss() }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("It is deleted from the card, here and on the Mac.") }
        }
    }
}
