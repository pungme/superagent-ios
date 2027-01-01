import SwiftUI

/// The Conductor's visual language, taken from the Mac's panel (main.css: .cr-dot, .cr-icon, .rv-chip,
/// .cd-grp-dot, the baton). Status colours are the Mac's: blue Working, green Done, grey Idle, amber Needs you.
enum CD {
    static let working = Color(red: 0.357, green: 0.553, blue: 0.937)   // #5b8def
    static let needsYou = Color(red: 0.878, green: 0.569, blue: 0.184)  // #e0912f
    static let done = Color(red: 0.243, green: 0.812, blue: 0.557)      // #3ecf8e
    static let idle = Color(red: 0.545, green: 0.561, blue: 0.600)       // #8b8f99
    /// Ready to check: its side is finished, it needs the person's eyes (the Mac's --agent-ready).
    static let ready = Color(red: 0.486, green: 0.424, blue: 0.941)      // #7c6cf0
    /// The colour of "just instructed" — the same in light and dark, and not an error colour.
    static let cue = Color(red: 0.561, green: 0.525, blue: 0.949)        // #8f86f2

    static func color(_ g: AgentGroup) -> Color {
        switch g {
        case .needsYou: needsYou
        case .working: working
        case .done: done
        case .ready: ready
        case .idle, .later, .stopped, .closed: idle
        }
    }

    /// A finished review that found problems (the Mac's --review-problems): the dot, and the pill's words, which are
    /// darker on light and lighter on dark so they read on their own tint.
    static let problems = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.898, green: 0.392, blue: 0.353, alpha: 1) : UIColor(red: 0.820, green: 0.271, blue: 0.231, alpha: 1) })
    static let problemsText = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.941, green: 0.541, blue: 0.510, alpha: 1) : UIColor(red: 0.733, green: 0.227, blue: 0.188, alpha: 1) })

    /// An agent's colour: its group's, except a finished review that found problems is never Done's green.
    static func color(_ s: WireConductorSession) -> Color {
        switch s.reviewOutcome {
        case .problems: problems
        case .replaced, .minorOpen: idle
        default: color(s.group)
        }
    }

    /// The approve button of the Mac: its accent (near-black in light, near-white in dark) with the inverse text.
    static let accent = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.94, alpha: 1) : UIColor(red: 0.09, green: 0.094, blue: 0.114, alpha: 1) })
    static let accentText = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.09, green: 0.094, blue: 0.114, alpha: 1) : .white })
}

extension AgentTopic {
    /// The tile's colour (`.cr-icon.bug` …); nil is the quiet grey tile.
    var tint: Color? {
        switch self {
        case .bug: Color(red: 0.851, green: 0.325, blue: 0.310)       // #d9534f
        case .design: Color(red: 0.608, green: 0.447, blue: 0.878)    // #9b72e0
        case .backend: CD.working
        case .test: Color(red: 0.184, green: 0.706, blue: 0.478)      // #2fb47a
        case .release: Color(red: 0.788, green: 0.541, blue: 0.0)     // #c98a00
        case .research: Color(red: 0.165, green: 0.616, blue: 0.690)  // #2a9db0
        case .chat: Color(red: 0.816, green: 0.353, blue: 0.565)      // #d05a90
        case .docs, .default: nil
        }
    }
}

extension EnvironmentValues {
    /// The longest agent id in the list on screen, in characters: every `AgentRefPill` is that wide,
    /// so the titles after them line up (the Mac's `--ar-ch`).
    @Entry var agentRefChars: Int = 0
}

/// An agent's id as a small pill after its topic tile (the Mac's `AgentRef`): the ticket it belongs
/// to ("WD-299") tinted like its tile, or the Conductor's own number ("#142") in neutral grey.
/// Monospaced, never cut: the title gives way.
struct AgentRefPill: View {
    let session: WireConductorSession
    @Environment(\.agentRefChars) private var chars
    @Environment(\.colorScheme) private var scheme
    /// One monospaced character of `.caption2`, scaled with Larger Text like the font.
    @ScaledMetric(relativeTo: .caption2) private var charWidth: CGFloat = 6.7

    var body: some View {
        if let ref = session.ref {
            let tint = session.refIsKey ? session.topic.tint : nil
            Text(ref)
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(tint ?? Theme.textSecondary)
                .brightness(tint == nil ? 0 : (scheme == .dark ? 0.12 : -0.16))
                .frame(minWidth: chars > 0 ? CGFloat(chars) * charWidth : nil)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill((tint ?? Color.gray).opacity(tint == nil ? 0.14 : (scheme == .dark ? 0.18 : 0.13)))
                )
                .fixedSize()
                .accessibilityLabel(session.refIsKey ? "Ticket \(ref)" : "Number \(ref.dropFirst())")
                .accessibilityIdentifier("agent-ref")
        }
    }
}

/// An agent's topic tile, before its title.
struct AgentTile: View {
    let topic: AgentTopic
    var size: CGFloat = 22
    var body: some View {
        let tint = topic.tint ?? Theme.textSecondary
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(topic.tint.map { $0.opacity(0.15) } ?? Theme.hover)
            .frame(width: size, height: size)
            .overlay(Image(systemName: topic.symbol).font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(tint))
            .accessibilityHidden(true)
    }
}

/// reviewing / verified / needs fixes (`.rv-chip`).
struct ReviewChip: View {
    let review: WireReview
    var body: some View {
        let tint: Color = switch review.resolved == true ? (review.minorOpen == nil ? "verified" : "minor-open") : review.state {
        case "reviewing": Color(red: 0.486, green: 0.424, blue: 0.941)   // #7c6cf0
        case "verified": Color(red: 0.184, green: 0.620, blue: 0.357)    // #2f9e5b
        case "minor-open": Theme.textSecondary
        case "needs-fixes": Color(red: 0.820, green: 0.271, blue: 0.231) // #d1453b
        default: Color(red: 0.780, green: 0.478, blue: 0.102)            // #c77a1a
        }
        Text(review.label).superFont(10.5, weight: .medium)
            .foregroundStyle(tint).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).frame(height: 17)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(tint, lineWidth: 1))
            .accessibilityLabel("Review: \(review.label)")
            .accessibilityIdentifier("review-chip")
    }
}

/// A small quiet pill: `#101`, a branch, an account.
struct CDChip: View {
    let text: String
    var systemImage: String? = nil
    var strong = false
    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .medium)) }
            Text(text).lineLimit(1).truncationMode(.middle)
        }
        .superFont(11, weight: strong ? .semibold : .regular).monospacedDigit()
        .foregroundStyle(strong ? Theme.textPrimary : Theme.textSecondary)
        .padding(.horizontal, 7).padding(.vertical, 1)
        .background(Theme.hover, in: Capsule())
    }
}


/// A card's title row: the title (with its tile and id) and the status pill (2026-12-10). Side by side while the
/// title keeps `minTitle` beside the pill; on a narrower card (iPad Slide Over, a small Stage Manager window, under
/// about 340 pt) the pill goes under the title instead of squeezing it into a few letters a line, broken mid-word.
/// The choice is made here, in the layout pass: it once sat in a width kept in @State, set after the row was drawn,
/// and the List kept the height it had measured first, so the taller row was clipped at the top.
/// The pill is proposed a narrow slot under `narrow` (a phone): a ViewThatFits pill then shows its number only, as
/// desktop's narrow `.cr-meter` does. Under the title it is proposed the whole row and shows the word too.
struct TitlePillRow: Layout {
    var minTitle: CGFloat = 180
    var gap: CGFloat = 8
    var below: CGFloat = 6
    var narrow: CGFloat = 460

    private struct Plan { var side: Bool; var lead: CGSize; var pill: CGSize; var width: CGFloat }

    private func plan(_ proposal: ProposedViewSize, _ subviews: Subviews) -> Plan {
        let lead = subviews[0]
        guard subviews.count > 1 else {
            let size = lead.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return Plan(side: true, lead: size, pill: .zero, width: proposal.width ?? size.width)
        }
        let pillView = subviews[1]
        let width: CGFloat = {
            if let w = proposal.width, w.isFinite { return w }
            return lead.sizeThatFits(.unspecified).width + gap + pillView.sizeThatFits(.unspecified).width
        }()
        let slot = width < narrow ? 60 : max(0, width - minTitle - gap)
        let pill = pillView.sizeThatFits(ProposedViewSize(width: slot, height: nil))
        if width - pill.width - gap >= minTitle {
            let leadSize = lead.sizeThatFits(ProposedViewSize(width: width - pill.width - gap, height: nil))
            return Plan(side: true, lead: leadSize, pill: pill, width: width)
        }
        let leadSize = lead.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let under = pillView.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return Plan(side: false, lead: leadSize, pill: CGSize(width: min(under.width, width), height: under.height), width: width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let p = plan(proposal, subviews)
        if subviews.count < 2 { return CGSize(width: p.width, height: p.lead.height) }
        return CGSize(width: p.width, height: p.side ? max(p.lead.height, p.pill.height) : p.lead.height + below + p.pill.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let p = plan(ProposedViewSize(width: bounds.width, height: nil), subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: p.lead.width, height: p.lead.height))
        guard subviews.count > 1 else { return }
        let origin = p.side ? CGPoint(x: bounds.maxX - p.pill.width, y: bounds.minY)
                            : CGPoint(x: bounds.minX, y: bounds.minY + p.lead.height + below)
        subviews[1].place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(width: p.pill.width, height: p.pill.height))
    }
}


/// A card is exactly as wide as the column it is offered, whatever it holds (2026-12-03, the Duo's split view:
/// a Ready to check card whose fixed-size pill was a sentence wide grew past the column and out of it on both
/// sides, while its neighbours stayed inside). The content is proposed the column's width and the card reports that
/// width, never the content's own: what does not fit truncates or is clipped inside the card, it cannot widen it.
struct BoundedWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? child.sizeThatFits(.unspecified).width
        return CGSize(width: width, height: child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

extension View {
    /// Never wider than the width offered (see `BoundedWidth`); clipped to it.
    func boundedWidth() -> some View { BoundedWidth { self.clipped() } }
}
