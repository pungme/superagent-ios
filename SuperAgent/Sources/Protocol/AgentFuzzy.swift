import SwiftUI

/// Fuzzy words for the agents search (2026-12-03, "Make it fuzzy"), line for line the Mac's
/// `shared/agent-fuzzy.ts`; both run the Mac's `fixtures/agent-search.json` (AgentSearchTests).
///
/// - Every query word must match, in any order, as the start of a word ("login fix" finds "Fix login",
///   "stat ic" "Statistics: project icons"); a word of 3+ letters may also sit inside a word, ranked lower.
/// - Typos: one edit (insert, delete, change, swap two neighbours) from 4 letters, two from 8, at the
///   start of a word whose first letter is right ("statstics", "fuzy"). Never inside a word or in a word with a digit.
/// - Letters and digits only, any case: "cmdk" finds "Cmd-K", "beta94" "beta.94", "ipad" "iPad". A word
///   starts after a separator, at a capital after a small letter (i|Pad) and where letters and digits meet.
/// - Rank: the field (title 3, summary 2, branch 1) of the weakest word, then start over inside, then fewer edits.
enum AgentFuzzy {
    /// A text ready to search: its letters and digits lower-cased, which character each came from, word starts.
    struct Prepared {
        var c: [Character] = []
        /// For each letter of `c`, its index among the original text's characters.
        var from: [Int] = []
        var start: [Bool] = []
    }

    struct Hit: Equatable {
        /// 2 = start of a word, 1 = inside one.
        var pos: Int
        var edits: Int
        /// [s, e) in `c`.
        var s: Int
        var e: Int
    }

    /// 0 other, 1 lower, 2 upper or uncased letter, 3 digit (the Mac's `kindOf`).
    private static func kind(_ ch: Character) -> Int {
        if let a = ch.asciiValue {
            switch a {
            case 48...57: return 3
            case 97...122: return 1
            case 65...90: return 2
            default: return 0
            }
        }
        if ch.isNumber { return 3 }
        if !ch.isLetter { return 0 }
        let s = String(ch), lo = s.lowercased(), up = s.uppercased()
        if lo == up { return 2 }
        return s == lo ? 1 : 2
    }

    /// Prepared texts by text: the same titles and summaries are searched on every key.
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var map: [String: Prepared] = [:]
    }
    private static let cache = Cache()

    static func prepare(_ text: String) -> Prepared {
        cache.lock.lock()
        if let hit = cache.map[text] { cache.lock.unlock(); return hit }
        cache.lock.unlock()
        let p = build(text)
        cache.lock.lock()
        if cache.map.count > 5000 { cache.map.removeAll() }
        cache.map[text] = p
        cache.lock.unlock()
        return p
    }

    private static func build(_ text: String) -> Prepared {
        var p = Prepared()
        var prev = 0
        for (i, ch) in text.enumerated() {
            let k = kind(ch)
            if k != 0 {
                let isStart = prev == 0 || (prev == 1 && k == 2) || ((prev == 3) != (k == 3))
                if let a = ch.asciiValue {
                    p.c.append(Character(Unicode.Scalar(a >= 65 && a <= 90 ? a + 32 : a)))
                    p.from.append(i)
                    p.start.append(isStart)
                    prev = k
                    continue
                }
                var first = true
                for l in String(ch).lowercased() where l.isLetter || l.isNumber {
                    p.c.append(l)
                    p.from.append(i)
                    p.start.append(first && isStart)
                    first = false
                }
            }
            prev = k
        }
        return p
    }

    /// The query's words: split on spaces, then letters and digits only, lower case.
    static func words(_ query: String) -> [[Character]] {
        query.split(whereSeparator: { $0.isWhitespace }).map { prepare(String($0)).c }.filter { !$0.isEmpty }
    }

    /// None under 4 letters, one from 4, two from 8, none for a word with a digit ("beta94" is not "beta.93").
    static func typos(for w: [Character]) -> Int { w.contains(where: \.isNumber) ? 0 : w.count >= 8 ? 2 : w.count >= 4 ? 1 : 0 }
    private static let midMin = 3

    /// Fewest edits turning `w` into a prefix of `c` from `s`, and where that prefix ends; nil past `k`.
    private static func prefixEdits(_ w: [Character], _ c: [Character], _ s: Int, _ k: Int) -> (d: Int, end: Int)? {
        let m = w.count
        let n = min(c.count - s, m + k)
        if n <= 0 { return nil }
        var prev2: [Int] = []
        var prev = Array(0...n)
        for i in 1...m {
            var row = [Int](repeating: 0, count: n + 1)
            row[0] = i
            var low = i
            if n >= 1 {
                for j in 1...n {
                    let cost = w[i - 1] == c[s + j - 1] ? 0 : 1
                    var v = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost)
                    if i > 1 && j > 1 && w[i - 1] == c[s + j - 2] && w[i - 2] == c[s + j - 1] { v = min(v, prev2[j - 2] + 1) }
                    row[j] = v
                    if v < low { low = v }
                }
            }
            if low > k { return nil }
            prev2 = prev
            prev = row
        }
        var best = -1
        for j in 0...n where best < 0 || prev[j] < prev[best] || (prev[j] == prev[best] && abs(j - m) < abs(best - m)) { best = j }
        return prev[best] <= k ? (prev[best], s + best) : nil
    }

    private static func occurrences(_ w: [Character], in c: [Character]) -> [Int] {
        guard !w.isEmpty, w.count <= c.count else { return [] }
        var out: [Int] = []
        outer: for s in 0...(c.count - w.count) where c[s] == w[0] {
            for j in 1..<w.count where c[s + j] != w[j] { continue outer }
            out.append(s)
        }
        return out
    }

    /// The best place `w` is found in `p`: start of a word, then a typo at one, then inside one.
    static func find(_ w: [Character], in p: Prepared) -> Hit? {
        let c = p.c
        if w.isEmpty || c.isEmpty { return nil }
        let at = occurrences(w, in: c)
        if let s = at.first(where: { p.start[$0] }) { return Hit(pos: 2, edits: 0, s: s, e: s + w.count) }
        let k = typos(for: w)
        if k > 0 {
            var best: Hit?
            for s in 0..<c.count where p.start[s] && c[s] == w[0] {
                if let r = prefixEdits(w, c, s, best.map { $0.edits - 1 } ?? k), r.d > 0, best == nil || r.d < best!.edits {
                    best = Hit(pos: 2, edits: r.d, s: s, e: r.end)
                    if r.d == 1 { break }
                }
            }
            if let best { return best }
        }
        if let s = at.first, w.count >= midMin { return Hit(pos: 1, edits: 0, s: s, e: s + w.count) }
        return nil
    }

    /// How well the words find these fields, strongest first (title, summary, branch): 0 = not all of
    /// them; else weakest field × 1000 + weakest position × 100 + (99 − 10 × edits − the title's first match, capped).
    static func score(_ words: [[Character]], _ fields: [String?]) -> Int {
        if words.isEmpty { return 0 }
        let prepared = fields.map { $0.map(prepare) }
        var minField = 3, minPos = 2, edits = 0, firstInTitle = 99
        for w in words {
            var got: (f: Int, h: Hit)?
            for (i, p) in prepared.enumerated() {
                guard let p, let h = find(w, in: p) else { continue }
                let f = 3 - i
                if got == nil || f > got!.f || (f == got!.f && (h.pos > got!.h.pos || (h.pos == got!.h.pos && h.edits < got!.h.edits))) {
                    got = (f, h)
                }
                if f == 3 && h.pos == 2 && h.edits == 0 { break }
            }
            guard let got else { return 0 }
            minField = min(minField, got.f)
            minPos = min(minPos, got.h.pos)
            edits += got.h.edits
            if got.f == 3 { firstInTitle = min(firstInTitle, got.h.s) }
        }
        return minField * 1000 + minPos * 100 + max(1, 99 - edits * 10 - min(firstInTitle, 40))
    }

    /// Which characters of `text` the words found (offsets among its characters), to mark in a title.
    static func marked(_ text: String, query: String) -> Set<Int> {
        let ws = words(query)
        if ws.isEmpty || text.isEmpty { return [] }
        let p = prepare(text)
        var out = Set<Int>()
        for w in ws { if let h = find(w, in: p) { for k in h.s..<h.e { out.insert(p.from[k]) } } }
        return out
    }

    /// `text` with what the search found tinted (the Mac's MatchText): calm, no weight change.
    static func highlighted(_ text: String, query: String, tint: Color) -> AttributedString {
        let hits = marked(text, query: query)
        var out = AttributedString(text)
        if hits.isEmpty { return out }
        var i = out.startIndex
        var n = 0
        while i < out.endIndex {
            let next = out.characters.index(after: i)
            if hits.contains(n) { out[i..<next].backgroundColor = tint }
            i = next
            n += 1
        }
        return out
    }
}
