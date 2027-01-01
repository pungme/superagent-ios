import SwiftUI
import UIKit

/// A small block-level Markdown renderer: headings, paragraphs, lists, fenced
/// code, block quotes, rules and tables (as monospace). Inline styling inside
/// a block is left to AttributedString's Markdown parser. Good enough for what
/// the agent writes; nothing here tries to be CommonMark-complete.
enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullets([String], ordered: Bool)
    case code(language: String?, text: String)
    case quote(String)
    case rule
    case table([String])
    /// `![alt](src)` alone on a line: a picture the agent put in its reply.
    case image(alt: String, src: String)
    /// `[label](path.pdf)` or `![label](path.pdf)` alone on a line: a PDF to open.
    case pdf(label: String, src: String)
}

enum MarkdownParser {
    /// Parsed once per distinct text. A transcript re-renders far more often
    /// than its messages change, and each render of a reply parsed it again.
    // NSCache is thread-safe; the compiler cannot see that.
    // Bounded: a reply streaming in is a new text on every flush, and each
    // was kept for good.
    nonisolated(unsafe) private static let cache: NSCache<NSString, ParsedBlocks> = {
        let c = NSCache<NSString, ParsedBlocks>()
        c.countLimit = 400
        c.totalCostLimit = 4 << 20
        return c
    }()
    private final class ParsedBlocks: Sendable { let blocks: [MarkdownBlock]; init(_ b: [MarkdownBlock]) { blocks = b } }

    static func parse(_ source: String) -> [MarkdownBlock] {
        let key = source as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let blocks = parseUncached(source)
        cache.setObject(ParsedBlocks(blocks), forKey: key, cost: source.utf8.count)
        return blocks
    }

    private static func parseUncached(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        var paragraph: [String] = []
        func flush() {
            let text = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph.removeAll()
        }
        while let line = lines.first {
            lines = lines.dropFirst()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flush()
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while let l = lines.first, !l.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(l); lines = lines.dropFirst()
                }
                if lines.first != nil { lines = lines.dropFirst() } // closing fence
                blocks.append(.code(language: lang.isEmpty ? nil : lang, text: code.joined(separator: "\n")))
                continue
            }
            if trimmed.isEmpty { flush(); continue }
            if let pdf = pdf(trimmed) { flush(); blocks.append(pdf); continue }
            if let img = image(trimmed) { flush(); blocks.append(img); continue }
            if let h = heading(trimmed) { flush(); blocks.append(h); continue }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" { flush(); blocks.append(.rule); continue }
            if trimmed.hasPrefix(">") {
                flush()
                var quote = [String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while let l = lines.first, l.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(String(l.trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces)); lines = lines.dropFirst()
                }
                blocks.append(.quote(quote.joined(separator: " ")))
                continue
            }
            if trimmed.hasPrefix("|") {
                flush()
                var rows = [trimmed]
                while let l = lines.first, l.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(l.trimmingCharacters(in: .whitespaces)); lines = lines.dropFirst()
                }
                blocks.append(.table(rows.filter { !isTableRule($0) }))
                continue
            }
            if let item = listItem(trimmed) {
                flush()
                var items = [item.text]
                let ordered = item.ordered
                while let l = lines.first {
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if let next = listItem(t), next.ordered == ordered { items.append(next.text); lines = lines.dropFirst() }
                    else if !t.isEmpty, l.hasPrefix("  "), !items.isEmpty { items[items.count - 1] += " " + t; lines = lines.dropFirst() }
                    else { break }
                }
                blocks.append(.bullets(items, ordered: ordered))
                continue
            }
            paragraph.append(trimmed)
        }
        flush()
        return blocks
    }

    /// A link or picture line whose target is a local .pdf (not a web address).
    private static func pdf(_ s: String) -> MarkdownBlock? {
        guard let m = s.wholeMatch(of: /!?\[([^\]]*)\]\(\s*<?([^<>()]+?\.[pP][dD][fF])>?\s*\)/) else { return nil }
        let src = String(m.2).trimmingCharacters(in: .whitespaces)
        if src.lowercased().hasPrefix("http://") || src.lowercased().hasPrefix("https://") { return nil }
        return .pdf(label: String(m.1), src: src)
    }

    private static func image(_ s: String) -> MarkdownBlock? {
        if let m = s.wholeMatch(of: /!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/) {
            return .image(alt: String(m.1), src: String(m.2))
        }
        // In angle brackets, which is how Markdown writes an address with a
        // space in it; and a path on the Mac written plainly with one
        // ("Application Support"), which agents do and which used to show as
        // the address in text instead of the picture.
        if let m = s.wholeMatch(of: /!\[([^\]]*)\]\(\s*<([^<>]+)>\s*\)/) {
            return .image(alt: String(m.1), src: String(m.2))
        }
        if let m = s.wholeMatch(of: /!\[([^\]]*)\]\(\s*((?:\/|~\/|file:\/\/)[^()<>"]*[^()<>"\s])\s*\)/) {
            return .image(alt: String(m.1), src: String(m.2))
        }
        return nil
    }

    private static func heading(_ s: String) -> MarkdownBlock? {
        var level = 0
        var idx = s.startIndex
        while idx < s.endIndex, s[idx] == "#", level < 6 { level += 1; idx = s.index(after: idx) }
        guard level > 0, idx < s.endIndex, s[idx] == " " else { return nil }
        return .heading(level: level, text: String(s[idx...]).trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ s: String) -> (text: String, ordered: Bool)? {
        if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") { return (String(s.dropFirst(2)), false) }
        if s.hasPrefix("- [ ] ") || s.hasPrefix("- [x] ") { return (String(s.dropFirst(2)), false) }
        var digits = 0
        var idx = s.startIndex
        while idx < s.endIndex, s[idx].isNumber, digits < 4 { digits += 1; idx = s.index(after: idx) }
        if digits > 0, idx < s.endIndex, s[idx] == ".", s.index(after: idx) < s.endIndex, s[s.index(after: idx)] == " " {
            return (String(s[s.index(idx, offsetBy: 2)...]), true)
        }
        return nil
    }

    private static func isTableRule(_ row: String) -> Bool {
        row.replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A ```ask block the desktop renders as buttons: `{question, multiple, options:[{label,hint}]}`.
    typealias Choices = AskChoices

    /// The message without its ask blocks, and the last one that reads (what is still open).
    static func extractChoices(_ text: String) -> (text: String, choices: Choices?) {
        let parts = AskBlock.split(text)
        let body = parts.compactMap { if case let .text(t) = $0 { t } else { nil } }
            .joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let last = parts.reversed().lazy.compactMap { if case let .ask(c) = $0 { c } else { nil } }.first
        return (last == nil ? text : body, last)
    }
}

// MARK: - Rendering

struct MarkdownView: View {
    let text: String
    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            InlineText(text)
                .font(level == 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.weight(.semibold))
                .padding(.top, 2)
        case let .paragraph(text):
            InlineText(text)
        case let .image(alt, src):
            MarkdownImage(alt: alt, src: src)
        case let .pdf(label, src):
            MarkdownPDF(label: label, src: src)
        case let .bullets(items, ordered):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(i + 1)." : "•")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                            .frame(minWidth: 14, alignment: .trailing)
                        InlineText(item)
                    }
                }
            }
        case let .code(language, text):
            CodeBlock(language: language, code: text)
        case let .quote(text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.borderStrong).frame(width: 3)
                InlineText(text).foregroundStyle(Theme.textSecondary)
            }
        case .rule:
            Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 2)
        case let .table(rows):
            MarkdownTable(rows: rows)
        }
    }
}

/// A table, styled like the desktop's (`.md table` in main.css): 12 pt, a
/// 1 px rule around every cell, a tinted header row, square corners — the
/// bubble around it already has the only rounding in the message. Up to three
/// columns share the width; wider tables keep a readable column and scroll.
struct MarkdownTable: View {
    let rows: [String]

    private static let wideColumn: CGFloat = 132

    private var cells: [[String]] {
        rows.map { row in
            var r = row.trimmingCharacters(in: .whitespaces)
            if r.hasPrefix("|") { r.removeFirst() }
            if r.hasSuffix("|") { r.removeLast() }
            return r.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
    }

    var body: some View {
        let table = cells
        let columns = table.map(\.count).max() ?? 0
        if columns > 3 {
            ScrollView(.horizontal, showsIndicators: false) { grid(table, columns: columns, column: MarkdownTable.wideColumn) }
        } else {
            grid(table, columns: columns, column: nil)
        }
    }

    private func grid(_ table: [[String]], columns: Int, column: CGFloat?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(table.enumerated()), id: \.offset) { i, row in
                HStack(spacing: 0) {
                    ForEach(0..<columns, id: \.self) { c in
                        InlineText(c < row.count ? row[c] : "")
                            .superFont(12, weight: i == 0 ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: column == nil ? .infinity : nil, alignment: .leading)
                            .padding(.vertical, 4).padding(.horizontal, 9)
                            .frame(width: column, alignment: .leading)
                            .frame(maxHeight: .infinity, alignment: .topLeading)
                            .background(i == 0 ? Theme.hover : Color.clear)
                            .border(Theme.border, width: 1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: column != nil, vertical: true)
        .padding(.bottom, 2)
    }
}

/// Inline Markdown (bold, italics, code, links) via Foundation's parser.
/// One paragraph's inline Markdown (bold, code, links). Styled once per
/// distinct text and kept: a row re-created on scroll used to style every
/// paragraph again. Not `.textSelection`: it made a long reply several times
/// slower to lay out (25 of 44 ms for 20,000 characters, measured), and the
/// message's long-press menu takes the press it needed anyway. "Select Text"
/// in that menu is how part of a message is picked.
struct InlineText: View {
    let text: String
    init(_ text: String) { self.text = text }
    // Always as tall as its text needs. Beside a bullet (an HStack) in a lazy
    // list, SwiftUI sometimes offered fewer lines than the text has and cut
    // it with "…" — list items lost their last words.
    var body: some View { Text(Self.styled(text)).fixedSize(horizontal: false, vertical: true) }

    // NSCache is thread-safe; the compiler cannot see that.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 2_000
        c.totalCostLimit = 8 << 20
        return c
    }()
    private final class Box: @unchecked Sendable { let value: AttributedString; init(_ v: AttributedString) { value = v } }

    static func styled(_ text: String) -> AttributedString {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        cache.setObject(Box(value), forKey: key, cost: text.utf8.count)
        return value
    }
}

/// A whole message as selectable text, for "Select Text" in its long-press
/// menu: a read-only text view, so a word or a line can be picked and copied.
struct SelectTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SelectableText(text: text)
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct SelectableText: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = .clear
        v.font = .preferredFont(forTextStyle: .body)
        v.adjustsFontForContentSizeCategory = true
        v.textColor = .label
        v.textContainerInset = UIEdgeInsets(top: 16, left: 14, bottom: 24, right: 14)
        v.dataDetectorTypes = [.link]
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) {
        if v.text != text { v.text = text }
    }
}

struct CodeBlock: View {
    let language: String?
    let code: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code").superFont(10, weight: .semibold).tracking(0.6)
                    .foregroundStyle(Theme.textTertiary).textCase(.uppercase)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Haptics.tap()
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .superFont(11, weight: .medium).labelStyle(.titleAndIcon)
                }
                .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .superFont(12.5, design: .monospaced)
                    .padding(.horizontal, 10).padding(.bottom, 10)
            }
        }
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
    }
}

// MARK: - Images

extension EnvironmentValues {
    /// Fetches the bytes of a picture a reply refers to by path — it lives on
    /// the Mac, so the chat sets this to ask the Mac for it. nil (a file
    /// viewer, a preview) shows the picture's name instead.
    @Entry var markdownImageLoader: (@Sendable (String) async -> Data?)? = nil
}

/// A picture in a reply, as a small preview — not the width of the bubble,
/// which pushed the text around it apart. Tap for full screen, with zoom.
struct MarkdownImage: View {
    let alt: String
    let src: String
    @Environment(\.markdownImageLoader) private var loader
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.chatGallery) private var gallery
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The most a preview takes: a phone keeps it small beside the words; an
    /// iPad has the room to show what is in it.
    private var maxBox: CGSize {
        sizeClass == .regular ? CGSize(width: 360, height: 280) : CGSize(width: 240, height: 200)
    }

    /// `size` scaled down to fit `box`, keeping its shape; never scaled up.
    static func fitted(_ size: CGSize, within box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 160, height: 100) }
        let s = min(1, box.width / size.width, box.height / size.height)
        return CGSize(width: (size.width * s).rounded(), height: (size.height * s).rounded())
    }

    var body: some View {
        Group {
            if let image {
                let size = MarkdownImage.fitted(image.size, within: maxBox)
                Image(uiImage: image).resizable().scaledToFill()
                    // The picture's own shape. It used to be fitted inside a
                    // fixed 220×160 box with the border drawn round the box, so
                    // a tall screenshot was a sliver on the left of a wide,
                    // empty frame.
                    // At most that size, and smaller when the bubble is narrower: the
                    // size class says "regular" for a whole iPad, but the Conductor's
                    // chat is a column of it, and a fixed width pushed the bubble out
                    // past the column's edge.
                    .frame(maxWidth: size.width, maxHeight: size.height)
                    .aspectRatio(size.width / max(size.height, 1), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.border))
                    .contentShape(Rectangle())
                    .onTapGesture { ImageViewer.present([image], gallery: gallery, sources: [.markdown(src)]) }
                    .draggable(Image(uiImage: image))
                    .accessibilityLabel(alt.isEmpty ? "Image" : alt)
            } else if failed {
                // One failed read (the connection was busy or just coming back)
                // used to leave this label for good. Tap to try again.
                Button {
                    failed = false
                    Task { await load() }
                } label: {
                    Label(alt.isEmpty ? (src as NSString).lastPathComponent : alt, systemImage: "arrow.clockwise")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.hover)
                    .frame(width: 160, height: 100)
                    .overlay(ProgressView())
            }
        }
        .task(id: src) { await load() }
    }

    /// Up to four tries, a little apart: a picture asked for while the phone
    /// was reconnecting, or before the reply was saved on the Mac, arrives on
    /// the second or third.
    private func load() async {
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt) * 1.5)) }
            if Task.isCancelled { return }
            var data: Data?
            if let url = URL(string: src), url.scheme == "https" || url.scheme == "http" {
                data = try? await URLSession.shared.data(from: url).0
            } else if let loader {
                let path = src.hasPrefix("file://") ? (URL(string: src)?.path ?? src) : src
                data = await loader(path)
            }
            if let data, let raw = UIImage(data: data) { image = await raw.byPreparingForDisplay() ?? raw; return }
        }
        failed = true
    }
}
