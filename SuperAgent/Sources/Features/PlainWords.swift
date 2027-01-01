import Foundation

/// A technical question in the asking agent's own plain words (the Mac's shared/ask-plain.ts). Information only.
enum PlainWords {
    static let most = 400

    /// The summary as it may be shown, by the Mac's rules and done here again, as it is an agent's text: one run of plain
    /// text, nothing hidden in it, 400 UTF-16 units at most, cut between whole characters. nil when nothing is left to read.
    static func clean(_ plain: String, question: String) -> String? {
        let q = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !q.isEmpty else { return nil }
        var out = String.UnicodeScalarView(), marks = 0, readable = false
        for u in plain.unicodeScalars.prefix(4000) {
            let kind = u.properties.generalCategory
            switch kind {
            case .control, .lineSeparator, .paragraphSeparator: out.append(" "); marks = 0; continue
            case .format, .surrogate: continue
            default: break
            }
            // A blank that counts as a sign.
            if u == "\u{2800}" { out.append(" "); marks = 0; continue }
            // U+FE0F only colours the emoji before it.
            if u.properties.isDefaultIgnorableCodePoint, u != "\u{FE0F}" { continue }
            switch kind {
            // Two accents on a letter are writing, hundreds are a smear over the card.
            case .nonspacingMark, .spacingMark, .enclosingMark:
                marks += 1
                if marks > 2 { continue }
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber:
                marks = 0
                readable = true
            default: marks = 0
            }
            out.append(u)
        }
        let t = String(out).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard readable, t.lowercased() != q.lowercased() else { return nil }
        guard t.utf16.count > most else { return t }
        var short = "", n = 1
        for c in t {
            n += c.utf16.count
            if n > most { break }
            short.append(c)
        }
        while short.last == " " { short.removeLast() }
        return short + "…"
    }
}

extension WireConductorSession.Ask {
    /// The agent's summary as it may be shown. Beside the question, never in `choices`: those go on to pushes, the Watch and
    /// the answer.
    var plainWords: String? {
        guard let plain, let choices else { return nil }
        return PlainWords.clean(plain, question: choices.question)
    }
}
