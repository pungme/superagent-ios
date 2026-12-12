import SwiftUI
import UIKit

/// What a PDF card needs from the Mac, kept for the session: the transcript is
/// lazy, so a card scrolled off and back on must not ask again.
private final class PDFInfoBox: Sendable {
    let info: WirePdfInfo?
    let missing: Bool
    init(_ info: WirePdfInfo?, missing: Bool = false) { self.info = info; self.missing = missing }
}

private enum PDFInfoCache {
    nonisolated(unsafe) static let cache: NSCache<NSString, PDFInfoBox> = {
        let c = NSCache<NSString, PDFInfoBox>(); c.countLimit = 100; return c
    }()
}

extension EnvironmentValues {
    /// Where a PDF a reply points at is opened from. nil (a preview) draws the
    /// card without asking the Mac.
    @Entry var markdownPdfConnection: Connection? = nil
    @Entry var markdownPdfChatId: String? = nil
}

/// A PDF in the chat, as a card: first page, name, pages and size. Tap opens it
/// in the viewer (PDFKit: zoom, page scroll, search, share), and the back button
/// returns to the chat. A file that is gone or not a PDF says so on the card.
struct PDFCard: View {
    let connection: Connection
    let chatId: String
    let path: String
    var title: String? = nil

    private enum Phase { case loading, missing, failed(String), info(WirePdfInfo) }
    @State private var phase: Phase = .loading

    private var workspaceId: String? { connection.chats.first(where: { $0.id == chatId })?.workspaceId }
    private var name: String {
        let n = (path as NSString).lastPathComponent
        return (n.removingPercentEncoding ?? n)
    }

    var body: some View {
        Group {
            if case let .info(info) = phase, info.state == .ok || info.state == .locked, let workspaceId {
                NavigationLink(value: FileRef(workspaceId: workspaceId, path: path, chatId: chatId)) {
                    card(chevron: true)
                }
                .buttonStyle(.plain)
            } else {
                card(chevron: false)
            }
        }
        .task(id: path) { await load() }
    }

    private var subtitle: String {
        switch phase {
        case .loading: return "Reading…"
        case .missing: return "File not found"
        case let .failed(why): return why
        case let .info(i):
            switch i.state {
            case .invalid: return "Not a readable PDF"
            case .tooBig:
                return FileHandoffCard.humanSize(i.size) + " · too large for the phone (25 MB), open it on the Mac"
            case .ok, .locked:
                var parts: [String] = []
                if let p = i.pages { parts.append(p == 1 ? "1 page" : "\(p) pages") }
                parts.append(FileHandoffCard.humanSize(i.size))
                if i.state == .locked { parts.append("password protected") }
                return parts.joined(separator: " · ")
            }
        }
    }

    private var thumb: UIImage? {
        if case let .info(i) = phase, let t = i.thumb, let d = Data(base64Encoded: t) { return UIImage(data: d) }
        return nil
    }

    private func card(chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Group {
                if let thumb {
                    Image(uiImage: thumb).resizable().scaledToFill()
                        .frame(width: 52, height: 68, alignment: .top).clipped()
                } else {
                    ZStack {
                        Theme.hover
                        if case .loading = phase { ProgressView() }
                        else { Image(systemName: "doc.richtext").superFont(18).foregroundStyle(Theme.textTertiary) }
                    }
                    .frame(width: 52, height: 68)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.border))
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? name).superFont(13.5, weight: .medium)
                    .foregroundStyle(Theme.textPrimary).lineLimit(2)
                Text(subtitle).superFont(11.5).foregroundStyle(Theme.textTertiary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right").superFont(11, weight: .semibold).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(8)
        .frame(maxWidth: 380, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
        .opacity(chevron || { if case .loading = phase { return true } else { return false } }() ? 1 : 0.75)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("PDF \(title ?? name). \(subtitle)")
        .accessibilityIdentifier("pdf-card")
    }

    private func load() async {
        let key = "\(chatId)|\(path)" as NSString
        if let hit = PDFInfoCache.cache.object(forKey: key) {
            phase = hit.missing ? .missing : (hit.info.map { .info($0) } ?? .missing)
            return
        }
        // On this phone from an earlier look (another launch): no relay trip.
        let diskKey = RelayImageCache.key(machine: connection.machine.id, chatId: chatId, path: "pdf:" + path)
        if let saved = RelayImageCache.get(diskKey), let info = try? JSONDecoder().decode(WirePdfInfo.self, from: saved) {
            PDFInfoCache.cache.setObject(PDFInfoBox(info), forKey: key)
            phase = .info(info)
            return
        }
        guard let workspaceId else { phase = .failed("This chat isn't on the Mac any more"); return }
        RelayFetchLog.note("pdf-first-page", path)
        do {
            let info = try await connection.pdfInfo(workspaceId: workspaceId, path: path, chatId: chatId)
            PDFInfoCache.cache.setObject(PDFInfoBox(info), forKey: key)
            if let saved = try? JSONEncoder().encode(info) { RelayImageCache.set(diskKey, saved) }
            phase = .info(info)
        } catch let e as RpcError {
            if e.code == "not-found" {
                PDFInfoCache.cache.setObject(PDFInfoBox(nil, missing: true), forKey: key)
                phase = .missing
            } else if e.code == "bad-params" {
                phase = .failed("Outside the project, so the phone can't open it")
            } else {
                phase = .failed(e.message)
            }
        } catch {
            phase = .failed("Couldn't reach the Mac")
        }
    }
}

/// The card for a PDF that Markdown found, wired to the chat it is in.
struct MarkdownPDF: View {
    let label: String
    let src: String
    @Environment(\.markdownPdfConnection) private var connection
    @Environment(\.markdownPdfChatId) private var chatId

    var body: some View {
        let path = src.hasPrefix("file://") ? (URL(string: src)?.path ?? src) : src
        if let connection, let chatId {
            PDFCard(connection: connection, chatId: chatId, path: path,
                    title: label.isEmpty || label == src ? nil : label)
        } else {
            Label(label.isEmpty ? (src as NSString).lastPathComponent : label, systemImage: "doc.richtext")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
    }
}
