import SwiftUI

/// One card beside another under a finger, as Apple's own pages: it follows, settles on the next or springs back, and
/// gives softly where there is none. It only knows how far along it is; which request that is belongs to `DecisionWalk`.
@Observable @MainActor
final class PageSwipe {
    /// From the finger taking hold until the card stands still again. Nothing can be tapped meanwhile.
    private(set) var active = false
    /// How far towards the next (1 is there) or the one before (-1), as drawn.
    private(set) var at: CGFloat = 0
    /// Reduce Motion: nothing slides, the card changes when the finger lifts.
    @ObservationIgnored var still = false
    @ObservationIgnored private var raw: CGFloat = 0
    @ObservationIgnored private var edges = (before: false, after: false)
    @ObservationIgnored private var spring: Spring?
    /// It stands still again. Called, not watched for: a view that misses a change would leave the card locked.
    @ObservationIgnored private var stands: () -> Void = {}

    /// The finger took hold, also of a card that was still settling: from where it is drawn.
    func begin(before: Bool, after: Bool, stands: @escaping () -> Void = {}) {
        spring?.stop()
        spring = nil
        edges = (before, after)
        raw = isOpen(at) ? at : Self.pulled(at)
        self.stands = stands
        active = true
    }

    /// `pages`: how far the finger moved, in pages towards the next.
    func drag(_ pages: CGFloat) {
        guard active, pages.isFinite else { return }
        raw += pages
        if isOpen(raw) { raw = min(1, max(-1, raw)) }
        if !still { at = isOpen(raw) ? raw : Self.soft(raw) }
    }

    /// The finger lifted, `speed` in pages a second. `goes`: which way, 1, -1, or 0 back to its place. The one it goes to
    /// is the one it is measured from, from now on.
    func release(speed: CGFloat, goes: (Int) -> Void) {
        guard active else { return }
        let step = Self.step(raw, speed: speed, before: edges.before, after: edges.after)
        raw = 0
        goes(step)
        guard !still else { return stand() }
        let thrown = step != 0 || isOpen(at)
        at -= CGFloat(step)
        spring = Spring(from: at, speed: thrown ? speed : 0) { [weak self] x in
            if let x { self?.at = x } else { self?.stand() }
        }
    }
    private func stand() {
        (spring, at, active) = (nil, 0, false)
        stands()
        stands = {}
    }

    private func isOpen(_ x: CGFloat) -> Bool { x == 0 || (x > 0 ? edges.after : edges.before) }

    /// Past half, or thrown that way. A throw back to where it came from keeps it there.
    nonisolated static func step(_ at: CGFloat, speed: CGFloat, before: Bool, after: Bool) -> Int {
        let goes = at + speed * 0.2
        if at > 0, goes > 0.5, after { return 1 }
        if at < 0, goes < -0.5, before { return -1 }
        return 0
    }
    /// A scroll view's own give past its end, and back from it.
    nonisolated static func soft(_ x: CGFloat) -> CGFloat { (1 - 1 / (abs(x) * 0.55 + 1)) * (x < 0 ? -1 : 1) }
    nonisolated static func pulled(_ y: CGFloat) -> CGFloat { (1 / (1 - min(abs(y), 0.95)) - 1) / 0.55 * (y < 0 ? -1 : 1) }
    /// Where it is `t` seconds after the finger lifted: to its place, and not swinging about it.
    nonisolated static func settling(from x: CGFloat, speed: CGFloat, t: CGFloat) -> CGFloat {
        let w: CGFloat = 16
        return (x + (speed + w * x) * t) * exp(-w * t)
    }

    /// Frame by frame and no animation: what is drawn is where it really is, and its end is known.
    private final class Spring: NSObject {
        private let from: CGFloat, speed: CGFloat, move: (CGFloat?) -> Void
        private var began: CFTimeInterval?, link: CADisplayLink?
        init(from: CGFloat, speed: CGFloat, move: @escaping (CGFloat?) -> Void) {
            (self.from, self.speed, self.move) = (from, speed, move)
            super.init()
            link = CADisplayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        func stop() { link?.invalidate(); link = nil }
        @objc private func frame(_ l: CADisplayLink) {
            let start = began ?? l.timestamp
            began = start
            let t = l.targetTimestamp - start, x = PageSwipe.settling(from: from, speed: speed, t: t)
            if t > 0.15, abs(x) < 0.001 || t > 1 { stop(); move(nil) } else { move(min(1, max(-1, x))) }
        }
    }
}

/// A finger that goes sideways on a card. Up and down stays the card's, pulling down the sheet's; what scrolls sideways
/// itself, and the words being typed, keep their own.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    let allowed: () -> Bool
    let began: () -> Void
    /// Points to the right since the last call.
    let moved: (CGFloat) -> Void
    /// Points a second to the right; nil when it was broken off.
    let ended: (CGFloat?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        // Two fingers on an iPad's trackpad.
        g.allowedScrollTypesMask = .continuous
        g.delegate = context.coordinator
        context.coordinator.allowed = allowed
        return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) { context.coordinator.allowed = allowed }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        switch g.state {
        // What it took to see that it goes sideways is no part of the way.
        case .began: g.setTranslation(.zero, in: g.view); began()
        case .changed: moved(g.translation(in: g.view).x); g.setTranslation(.zero, in: g.view)
        case .ended: ended(g.velocity(in: g.view).x)
        case .cancelled, .failed: ended(nil)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var allowed: () -> Bool = { false }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let view = pan.view, allowed() else { return false }
            let v = pan.velocity(in: view)
            guard abs(v.x) > abs(v.y) * 1.2 else { return false }
            let now = pan.location(in: view), way = pan.translation(in: view)
            return Self.isFree(CGPoint(x: now.x - way.x, y: now.y - way.y), in: view)
        }
        /// Nothing under the finger has a sideways of its own.
        static func isFree(_ p: CGPoint, in view: UIView) -> Bool {
            var hit = view.hitTest(p, with: nil)
            while let v = hit {
                if let s = v as? UIScrollView, s.isScrollEnabled, s.contentSize.width > s.bounds.width + 1 { return false }
                if v.isFirstResponder, v is UITextInput { return false }
                if v === view { break }
                hit = v.superview
            }
            return true
        }
    }
}

/// Where a card stands: `index` pages from the one on screen. Read here and not in the sheet, so that a frame of the way
/// draws no card anew. For a parent that lays out left to right; `mirrored`: the next one comes from the left.
struct PagePlace: ViewModifier {
    let swipe: PageSwipe
    let index: Int
    let width: CGFloat
    let mirrored: Bool
    func body(content: Content) -> some View {
        content.offset(x: (CGFloat(index) - swipe.at) * width * (mirrored ? -1 : 1))
    }
}

/// One request in the bar over the sheet: the colour of the one on screen goes along with the finger.
struct PageMark: View {
    let swipe: PageSwipe
    /// Pages from the one on screen.
    let index: Int
    let color: Color
    let current: Color
    let ring: Bool
    var body: some View {
        let share = max(0, 1 - abs(CGFloat(index) - swipe.at))
        Capsule().fill(color).opacity(1 - share)
            .overlay { Capsule().fill(current).opacity(share) }
            .overlay { if ring { Capsule().stroke(Theme.textTertiary).opacity(1 - share) } }
    }
}
