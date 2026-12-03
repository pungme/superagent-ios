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
        let tint: Color = switch review.state {
        case "reviewing": Color(red: 0.486, green: 0.424, blue: 0.941)   // #7c6cf0
        case "verified": Color(red: 0.184, green: 0.620, blue: 0.357)    // #2f9e5b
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


/// The one progress mark of a working agent (`ProgressInline`, agent-progress.css `.ap-inline`): a short thin bar
/// with its number beside it. A guess is fainter; needs-you is amber. Nothing for an agent that is done or closed.
struct AgentProgressInline: View {
    let progress: WireProgress
    let needsYou: Bool
    var body: some View {
        let tint = needsYou ? CD.needsYou : CD.working
        let pct = CGFloat(min(100, max(0, progress.pct))) / 100
        HStack(spacing: 6) {
            Capsule().fill(Theme.textTertiary.opacity(0.22)).frame(width: 44, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(tint.opacity(progress.approx == true ? 0.6 : 1)).frame(width: 44 * pct, height: 3)
                }
            Text(progress.label).superFont(11.5, weight: progress.approx == true ? .medium : .semibold).monospacedDigit()
                .foregroundStyle(progress.approx == true ? Theme.textSecondary : tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress \(progress.words)")
        .accessibilityIdentifier("agent-progress")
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
