import LinkPresentation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Superagent" in any app's share sheet: what you shared goes to a project's
/// Conductor, as if typed there, with pictures as pictures.
///
/// One compact sheet: a preview of what is going, which Conductor gets it
/// (the last one used, with the app's own project and workspace pictures),
/// an optional note, and Send. Send delivers over the phone link right away.
/// What did not get through is kept, and the app sends it when it is next open
/// with the Mac reachable. The sheet says which of the two it was, and why:
/// "offline" only when the relay says the Mac is not there.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        let model = ShareModel(items: items) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: ShareSheet(model: model))
        addChild(host)
        view.addSubview(host.view)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
        // iPad: a form sheet the size of the content, not a full page.
        preferredContentSize = CGSize(width: 540, height: 620)
    }
}

// MARK: - What was shared

struct SharedContent {
    enum Kind { case link, images, text, file, mixed, empty }

    var url: URL?
    var linkTitle: String?
    var linkImage: UIImage?
    var text = ""
    /// JPEGs, already small enough for the relay.
    var images: [Data] = []
    var thumbnails: [UIImage] = []
    var files: [(name: String, data: Data)] = []

    var kind: Kind {
        let parts = [url != nil, !images.isEmpty, !text.isEmpty, !files.isEmpty].filter { $0 }.count
        if parts == 0 { return .empty }
        if parts > 1 && !(url != nil && !text.isEmpty && images.isEmpty && files.isEmpty) { return .mixed }
        if url != nil { return .link }
        if !images.isEmpty { return .images }
        if !files.isEmpty { return .file }
        return .text
    }

    /// The words the agent reads for what was shared (the note goes above it).
    var messageBody: String {
        var lines: [String] = []
        if let url {
            if let t = linkTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
               t != url.absoluteString { lines.append(t) }
            lines.append(url.absoluteString)
        }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Safari hands over the page title as text beside the link: once is enough.
        if !t.isEmpty, t != linkTitle, t != url?.absoluteString { lines.append(t) }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Model

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case composing, sending
        /// Still going after a while: the person may close, it is kept.
        case slow
        case ended(ShareDelivery.Ending)
        /// Nowhere to send it yet: the app asks.
        case keptForLater
        case failed(String)
    }

    let items: [NSExtensionItem]
    let close: () -> Void

    var content = SharedContent()
    var loaded = false
    var note = ""
    var phase: Phase = .composing

    let machines: [PairedMachine]
    let targets: [ConductorTarget]
    var target: ConductorTarget? { didSet { if oldValue?.machineId != target?.machineId { link() } } }
    private(set) var connection: Connection?

    init(items: [NSExtensionItem], close: @escaping () -> Void) {
        self.items = items
        self.close = close
        let machines = MachineStore.load()
        self.machines = machines
        let paired = Set(machines.map(\.id))
        targets = ConductorTargets.all(ShareSnapshot.load().filter { paired.contains($0.id) })
        target = ConductorTargets.preferred(targets, lastUsed: ConductorTargets.lastUsed)
        link()
        Task { await ingest() }
    }

    var machine: PairedMachine? {
        guard let id = target?.machineId else { return machines.first }
        return machines.first { $0.id == id }
    }

    enum Link: Equatable { case online, connecting, slow, noLine, offline, limit }
    var linkState: Link {
        switch connection?.state {
        case .connected: .online
        case .machineOffline: .offline
        case .quotaExhausted: .limit
        // Only the relay knows whether the Mac is there. Until it says no, a long wait is just that.
        default: !waitedLong ? .connecting : connection?.lineOpen == true ? .slow : .noLine
        }
    }
    /// Still "connecting" after a few seconds: say what it waits for.
    private var waitedLong = false

    private func link() {
        guard let machine else { return }
        if connection?.machine.id == machine.id { return }
        connection?.disconnect()
        let c = Connection(machine: machine)
        c.sendOnly = true
        connection = c
        waitedLong = false
        c.connect()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.waitedLong = true
        }
    }

    var canSend: Bool { loaded && target != nil && content.kind != .empty && phase == .composing }

    func send() {
        guard canSend, let target else { return }
        phase = .sending
        ConductorTargets.lastUsed = target.id
        // Into the inbox first, always: should the sheet be closed mid-send, the
        // app still has it, and its id makes a second delivery a no-op on the Mac.
        guard let item = ShareInbox.save(
            text: content.messageBody, imageDatas: content.images, sharedFiles: content.files,
            destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: target.machineId,
                               workspaceId: target.workspace.id, chatId: target.chatId,
                               note: note.trimmingCharacters(in: .whitespacesAndNewlines), conductor: true)
        ) else {
            phase = .failed("Superagent couldn't keep this to send. Try again.")
            Task {
                try? await Task.sleep(for: .seconds(2))
                phase = .composing
            }
            return
        }
        guard let connection else { return finish(.noLine) }
        let slow = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled, self?.phase == .sending { self?.phase = .slow }
        }
        Task {
            let ending = await ShareDelivery.sendNow(item, via: connection)
            slow.cancel()
            finish(ending)
        }
    }

    private func finish(_ ending: ShareDelivery.Ending) {
        phase = .ended(ending)
        Task {
            // Time to read it; Done is there for whoever is quicker.
            try? await Task.sleep(for: .seconds(ending == .sent ? 1 : 6))
            cancel()
        }
    }

    func cancel() {
        connection?.disconnect()
        close()
    }

    /// No Mac paired or no Conductor known: keep it for the app, which asks where it goes.
    func keepForLater() {
        ShareInbox.save(text: ShareInbox.message(note: note, shared: content.messageBody),
                        imageDatas: content.images, sharedFiles: content.files, destination: nil)
        phase = .keptForLater
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            close()
        }
    }

    // MARK: Reading what the other app handed over

    private func ingest() async {
        var c = SharedContent()
        var images: [UIImage] = []
        for item in items {
            if c.linkTitle == nil, let t = item.attributedContentText?.string, !t.isEmpty { c.linkTitle = t }
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.url.identifier), !p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL { c.url = c.url ?? url }
                } else if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let data = await loadData(p, type: UTType.image.identifier), let img = UIImage(data: data) {
                        images.append(img)
                    }
                } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let s = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                        // A link shared as text (Messages, Notes): treat it as the link it is.
                        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if c.url == nil, !trimmed.contains(" "), let u = URL(string: trimmed), u.scheme?.hasPrefix("http") == true {
                            c.url = u
                        } else {
                            c.text = [c.text, s].filter { !$0.isEmpty }.joined(separator: "\n")
                        }
                    }
                } else if let file = await loadFile(p) {
                    c.files.append(file)
                }
            }
        }
        // Safari's attributed text is the page title only when a link came with it.
        if c.url == nil { c.linkTitle = nil }
        let each = 480_000 / max(1, images.count)
        c.images = images.compactMap { Self.compress($0, maxBytes: each) }
        c.thumbnails = images.prefix(4).map { Self.resized($0, maxSide: 240) }
        content = c
        loaded = true
        if let url = c.url, url.scheme?.hasPrefix("http") == true { await fetchLinkLook(url) }
    }

    private func fetchLinkLook(_ url: URL) async {
        let provider = LPMetadataProvider()
        provider.timeout = 4
        guard let meta = try? await provider.startFetchingMetadata(for: url) else { return }
        if let title = meta.title, !title.isEmpty { content.linkTitle = title }
        let imageProvider = meta.imageProvider ?? meta.iconProvider
        if let imageProvider, let img = await Self.loadImage(imageProvider) {
            content.linkImage = Self.resized(img, maxSide: 240)
        }
    }

    private static func loadImage(_ p: NSItemProvider) async -> UIImage? {
        await withCheckedContinuation { cont in
            p.loadObject(ofClass: UIImage.self) { obj, _ in cont.resume(returning: obj as? UIImage) }
        }
    }

    private func loadData(_ p: NSItemProvider, type: String) async -> Data? {
        await withCheckedContinuation { cont in
            p.loadDataRepresentation(forTypeIdentifier: type) { data, _ in cont.resume(returning: data) }
        }
    }

    /// A PDF, a document, anything else with bytes: up to 20 MB, sent as a file the agent can open.
    private func loadFile(_ p: NSItemProvider) async -> (name: String, data: Data)? {
        guard let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true || UTType($0)?.conforms(to: .content) == true })
                ?? p.registeredTypeIdentifiers.first else { return nil }
        return await withCheckedContinuation { cont in
            p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url, let data = try? Data(contentsOf: url), data.count <= 20_000_000 else {
                    cont.resume(returning: nil); return
                }
                let name = p.suggestedName.map { n in
                    URL(fileURLWithPath: n).pathExtension.isEmpty ? n + "." + url.pathExtension : n
                } ?? url.lastPathComponent
                cont.resume(returning: (name: name, data: data))
            }
        }
    }

    static func compress(_ source: UIImage, maxBytes: Int) -> Data? {
        var image = resized(source, maxSide: 1600)
        var quality: CGFloat = 0.82
        var data = image.jpegData(compressionQuality: quality) ?? Data()
        while data.count > maxBytes, max(image.size.width, image.size.height) >= 200 {
            if quality > 0.5 { quality -= 0.12 } else {
                image = resized(image, maxSide: max(image.size.width, image.size.height) * 0.75)
                quality = 0.7
            }
            data = image.jpegData(compressionQuality: quality) ?? Data()
        }
        return data
    }

    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        guard scale < 1 else { return image }
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

// MARK: - The sheet

struct ShareSheet: View {
    @Bindable var model: ShareModel
    @FocusState private var noteFocused: Bool
    /// The picker is pushed by value so it can be closed from here: its own
    /// dismiss() does nothing once its search has been active.
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.machines.isEmpty {
                    EmptyShareState(symbol: "macbook.and.iphone", title: "Pair your Mac first",
                                    message: "Open Superagent on this phone and scan the code on your Mac. We'll keep this for you until then.",
                                    action: "Keep for Later") { model.keepForLater() }
                } else if model.targets.isEmpty {
                    EmptyShareState(symbol: "point.3.connected.trianglepath.dotted", title: "No Conductor yet",
                                    message: "Turn on the Conductor for a project on your Mac. We'll keep this in Superagent and ask where it goes.",
                                    action: "Keep for Later") { model.keepForLater() }
                } else {
                    form
                }
            }
            .navigationTitle("Superagent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancel() }.disabled(model.phase != .composing)
                }
                if !model.targets.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        // No spinner: Send only writes to the queue (a blink), and the toolbar's
                        // cross-fade drew a spinner over the word. It dims until the result shows.
                        Button { model.send() } label: { Text("Send").bold() }
                        .disabled(!model.canSend)
                        .accessibilityIdentifier("share-send")
                    }
                }
            }
            .overlay { ResultOverlay(model: model) }
            .navigationDestination(for: String.self) { _ in
                ConductorPicker(model: model) { path = [] }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                PreviewCard(content: model.content, loaded: model.loaded)
                    .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
            }
            Section {
                NavigationLink(value: "picker") {
                    if let t = model.target { DestinationRow(target: t) }
                }
                .accessibilityIdentifier("share-destination")
            } header: {
                Text("To")
            } footer: {
                LinkStatus(state: model.linkState, macName: model.machine?.name ?? "your Mac")
            }
            Section {
                TextField("Add a note for the Conductor", text: $model.note, axis: .vertical)
                    .lineLimit(2...6)
                    .focused($noteFocused)
                    .accessibilityIdentifier("share-note")
            }
        }
        .disabled(model.phase != .composing)
    }
}

/// The project's Conductor the share goes to: its picture, its name, its workspace.
struct DestinationRow: View {
    let target: ConductorTarget
    var body: some View {
        HStack(spacing: 12) {
            ProjectTile(workspace: target.workspace, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.name).font(.body.weight(.semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    ConductorMarkShape().frame(width: 11, height: 11)
                    Text("Conductor").lineLimit(1)
                    if let space = target.space {
                        Text("·")
                        SpaceDot(space: space, size: 14)
                        Text(space.name).lineLimit(1)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// How the Mac can be reached, and what that means for this share.
struct LinkStatus: View {
    let state: ShareModel.Link
    let macName: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(words)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .animation(.easeInOut(duration: 0.2), value: state)
        .accessibilityIdentifier("share-link-status")
    }
    private var color: Color {
        switch state {
        case .online: .green
        case .connecting, .slow: .secondary.opacity(0.6)
        case .noLine, .offline, .limit: .orange
        }
    }
    private var words: String {
        switch state {
        case .online: "\(macName) is online"
        case .connecting: "Reaching \(macName)…"
        case .slow: "\(macName) is slow to answer. You can send."
        case .noLine: "No connection yet. Send keeps trying."
        case .offline: "\(macName) is offline. Send keeps it, and it goes when you open Superagent with your Mac on."
        case .limit: "Today's connection limit is used up. Send keeps it for when you open Superagent."
        }
    }
}

// MARK: - Preview

struct PreviewCard: View {
    let content: SharedContent
    let loaded: Bool

    var body: some View {
        if !loaded {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill)).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(.tertiarySystemFill)).frame(width: 160, height: 12)
                    RoundedRectangle(cornerRadius: 3).fill(Color(.quaternarySystemFill)).frame(width: 100, height: 10)
                }
            }
            .redacted(reason: .placeholder)
        } else {
            switch content.kind {
            case .link: link
            case .images: images
            case .file: file
            case .text: quote(content.text)
            case .mixed: mixed
            case .empty:
                Label("Nothing this app shared can be sent", systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var link: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill))
                if let img = content.linkImage {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "safari").font(.system(size: 24)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(content.linkTitle ?? content.url?.host() ?? "Link")
                    .font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(content.url.map(Self.shortURL) ?? "")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share-preview")
    }

    private var images: some View {
        HStack(spacing: 14) {
            ImageStack(images: content.thumbnails)
            VStack(alignment: .leading, spacing: 3) {
                Text(content.images.count == 1 ? "1 picture" : "\(content.images.count) pictures")
                    .font(.subheadline.weight(.semibold))
                Text("Sent as pictures the agent can see").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share-preview")
    }

    private var file: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                Image(systemName: "doc.fill").font(.system(size: 40)).foregroundStyle(Color(.systemGray3))
                Text(fileExtension).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .padding(.bottom, 9)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(content.files.count == 1 ? content.files[0].name : "\(content.files.count) files")
                    .font(.subheadline.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                Text(ByteCountFormatter.string(fromByteCount: Int64(content.files.reduce(0) { $0 + $1.data.count }), countStyle: .file))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share-preview")
    }

    private var fileExtension: String {
        URL(fileURLWithPath: content.files.first?.name ?? "").pathExtension.uppercased().prefix(4).description
    }

    private func quote(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule().fill(Color.accentColor.opacity(0.7)).frame(width: 3)
            Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.subheadline).foregroundStyle(.primary).lineLimit(6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share-preview")
    }

    private var mixed: some View {
        VStack(alignment: .leading, spacing: 12) {
            if content.url != nil { link }
            if !content.images.isEmpty { images }
            if !content.files.isEmpty { file }
            if !content.text.isEmpty, content.url == nil { quote(content.text) }
        }
    }

    static func shortURL(_ url: URL) -> String {
        var s = url.absoluteString
        for p in ["https://", "http://", "www."] where s.hasPrefix(p) { s.removeFirst(p.count) }
        return s
    }
}

/// Up to four thumbnails, fanned like a small stack of prints.
struct ImageStack: View {
    let images: [UIImage]
    var body: some View {
        ZStack {
            ForEach(Array(images.prefix(3).enumerated().reversed()), id: \.offset) { i, img in
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color(.systemBackground), lineWidth: images.count > 1 ? 2 : 0))
                    .rotationEffect(.degrees(images.count > 1 ? Double(i) * 7 - 4 : 0))
                    .offset(x: CGFloat(i) * 5)
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
            }
        }
        .frame(width: 68, height: 60)
    }
}

// MARK: - Picker

struct ConductorPicker: View {
    @Bindable var model: ShareModel
    let done: () -> Void
    @State private var query = ""
    @State private var searching = false

    var body: some View {
        let sections = ConductorTargets.sections(model.targets, query: query)
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.targets) { t in
                        Button {
                            model.target = t
                            searching = false
                            done()
                        } label: {
                            HStack(spacing: 12) {
                                ProjectTile(workspace: t.workspace, size: 30)
                                Text(t.name).foregroundStyle(.primary).lineLimit(1)
                                Spacer()
                                if t.id == model.target?.id {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color(.systemBlue))
                                }
                            }
                        }
                        // A list row, not a link: names in the label colour, icons in their own.
                        .tint(Color(.label))
                        .accessibilityIdentifier("share-target-\(t.name)")
                    }
                } header: {
                    if let title = section.title {
                        HStack(spacing: 7) {
                            if let space = section.space { SpaceDot(space: space, size: 18) }
                            Text(title)
                        }
                    }
                }
            }
        }
        .overlay {
            if sections.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Projects")
        .navigationTitle("Send to Conductor")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Pictures

/// The project's picture as the app's Conductor rows draw it: its own icon on
/// a rounded tile with a hairline edge; a kind's glyph or a folder otherwise.
struct ProjectTile: View {
    let workspace: ShareSnapshot.Workspace
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        shape.fill(Color(.tertiarySystemFill))
            .frame(width: size, height: size)
            .overlay {
                if let img = picture {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    Image(systemName: glyph).font(.system(size: size * 0.48)).foregroundStyle(.secondary)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12), lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    private var picture: UIImage? {
        PushAvatarStore.png(workspaceId: workspace.id).flatMap(UIImage.init(data:))
    }
    private var glyph: String {
        switch workspace.kind {
        case "browser": "globe"
        case "desktop": "desktopcomputer"
        default: PushAvatarStore.kind(workspaceId: workspace.id).map(glyphSystemName(for:)) ?? "folder"
        }
    }
}

/// A workspace's round picture, as the app's switcher wears it.
struct SpaceDot: View {
    let space: ShareSnapshot.Space
    let size: CGFloat
    var body: some View {
        Group {
            if space.id == "default", AppIconColour.kept != .original {
                // Default wears the app icon chosen on this phone (the app draws the same: AppIconFace).
                Color(hex: AppIconColour.kept.hex).overlay {
                    RoundedRectangle(cornerRadius: size * AppIconColour.markCorner).fill(Color(hex: AppIconColour.markHex))
                        .frame(width: size * AppIconColour.markSide, height: size * AppIconColour.markSide)
                }
            } else if space.iconKind == "image", let uri = space.iconDataUri, let img = Self.decode(uri) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    space.iconKind == "letters" ? Color(hex: space.iconColor ?? "#6f6e77") : Color(.systemGray3)
                    Text(letters).font(.system(size: size * (letters.count > 1 ? 0.4 : 0.5), weight: .bold))
                        .foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
    private var letters: String {
        if let t = space.iconText, !t.isEmpty { return t }
        return space.name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }
    static func decode(_ uri: String) -> UIImage? {
        guard let comma = uri.firstIndex(of: ","),
              let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { return nil }
        return UIImage(data: data)
    }
}

/// The Conductor's mark: a root with three agents branching off it (as in the app).
struct ConductorMarkShape: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 12
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                ctx.fill(Path(ellipseIn: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k)), with: .foreground)
            }
            dot(2.4, 6, 1.7)
            var p = Path()
            p.move(to: pt(4.1, 6)); p.addLine(to: pt(8.7, 6))
            p.move(to: pt(5.5, 6)); p.addCurve(to: pt(8.7, 2.6), control1: pt(5.5, 3.4), control2: pt(6.5, 2.6))
            p.move(to: pt(5.5, 6)); p.addCurve(to: pt(8.7, 9.4), control1: pt(5.5, 8.6), control2: pt(6.5, 9.4))
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.1 * k, lineCap: .round))
            dot(10.1, 2.6, 1.1); dot(10.1, 6, 1.1); dot(10.1, 9.4, 1.1)
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x6f6e77
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

// MARK: - States

struct EmptyShareState: View {
    let symbol: String
    let title: String
    let message: String
    let action: String
    let run: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            Button(action, action: run).buttonStyle(.borderedProminent)
        }
    }
}

/// Sent, still going, or kept and why: said plainly, then the sheet closes by itself.
struct ResultOverlay: View {
    let model: ShareModel
    /// A send that takes a blink shows no "Sending": the word would only flash.
    @State private var showsSending = false

    var body: some View {
        ZStack {
            if let look {
                Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                VStack(spacing: 14) {
                    if let symbol = look.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(look.tint)
                            .symbolEffect(.bounce, value: symbol)
                    } else {
                        ProgressView().controlSize(.large).frame(height: 52)
                    }
                    VStack(spacing: 14) {
                        Text(look.title).font(.title3.weight(.semibold))
                        Text(look.detail).font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).frame(maxWidth: 300)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("share-result")
                    if let close = look.close {
                        Button(close) { model.cancel() }
                            .buttonStyle(.bordered).controlSize(.large).padding(.top, 6)
                            .accessibilityIdentifier("share-close")
                    }
                }
                .padding(28)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: look?.title)
        .task(id: model.phase) {
            guard model.phase == .sending else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { showsSending = true }
        }
    }

    private struct Look { var symbol: String?; var tint = Color.orange; var title: String; var detail: String; var close: String? }

    private var look: Look? {
        let name = model.target?.name ?? "your project"
        let mac = model.machine?.name ?? "Your Mac"
        let later = "It's kept, and goes to \(name)'s Conductor when you open Superagent"
        switch model.phase {
        case .composing: return nil
        case .sending:
            return showsSending ? Look(title: "Sending…", detail: "To \(name)'s Conductor on \(mac).") : nil
        case .slow:
            return Look(title: "Still sending…", detail: "\(mac) is slow to answer. You can close this: it's kept, and Superagent finishes it when you open it.", close: "Close")
        case .ended(.sent):
            return Look(symbol: "checkmark.circle.fill", tint: .green, title: "Sent", detail: "In \(name)'s Conductor on \(mac).")
        case .ended(.offline):
            return Look(symbol: "clock.fill", title: "Your Mac is offline", detail: "\(mac) isn't connected. \(later) with your Mac on.", close: "Done")
        case .ended(.unconfirmed):
            return Look(symbol: "clock.fill", title: "Not confirmed yet", detail: "\(mac) is on, but didn't answer in time. \(later). It won't arrive twice.", close: "Done")
        case .ended(.noLine):
            return Look(symbol: "wifi.exclamationmark", title: "No connection", detail: "Superagent couldn't get through from here. \(later).", close: "Done")
        case .ended(.limit):
            return Look(symbol: "clock.fill", title: "Today's limit is used up", detail: "\(later) on your Mac's Wi-Fi, or tomorrow.", close: "Done")
        case .ended(.refused(let why)):
            return Look(symbol: "exclamationmark.triangle.fill", title: "Your Mac didn't take it", detail: "\(Self.plain(why)) \(later).", close: "Done")
        case .keptForLater:
            return Look(symbol: "tray.and.arrow.down.fill", tint: .accentColor, title: "Kept for later", detail: "It's waiting in Superagent.")
        case .failed(let why):
            return Look(symbol: "exclamationmark.triangle.fill", tint: .red, title: "Not sent", detail: why)
        }
    }

    private static func plain(_ why: String) -> String {
        switch why {
        case "unauthorized", "revoked": "This phone is no longer paired with it."
        case "version": "Superagent on your Mac and on this phone need the same version."
        case "no such chat": "That Conductor is no longer there."
        default: why.hasSuffix(".") ? why : why + "."
        }
    }
}
