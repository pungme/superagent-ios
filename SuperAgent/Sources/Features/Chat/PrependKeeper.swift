import SwiftUI
import UIKit

/// Keeps what the reader is looking at where it is on screen, whatever changes above it: older messages loaded, a
/// picture getting its real height, the oldest rows let go.
///
/// The transcript is a non-lazy stack, so a change of height above the reader slides every row on screen by that much
/// and leaves `contentOffset` alone. One rule covers all of it: remember where the rows sit in the CONTENT, and when a
/// layout moves the row the reader is at, move the offset by the same amount in that same layout pass (KVO on the
/// content's size and the rows' places, both before the frame is drawn). Text arriving at the end moves no row above
/// it, so it never moves the reader.
///
/// The offset is ASSIGNED, never set with `setContentOffset`: that ends a running glide on the spot, an assignment
/// carries on at the same speed from the new place, with the finger down and in the bounce at the top too (measured
/// 2026-12-28: 140 more frames of glide after an assignment, 1 after setContentOffset). "Sometimes the scrolling just
/// stopped working. The scrolling inertial" was exactly this: every flick that reached the older messages was cut off
/// as they loaded. And for up to 12 s after such a load everything that arrived at the END was taken for rows added
/// above, so it slid the page and stopped the next flicks ("when i scroll up it jumps for no reason").
@MainActor
final class PrependKeeper {
    private struct Held { weak var view: UIView?; let name: String?; let y: CGFloat; let height: CGFloat }
    private(set) weak var scrollView: UIScrollView?
    private var sizeObs: NSKeyValueObservation?
    /// Every row of the transcript (`RowAnchorProbe`), with the watch on its place.
    private let rows = NSMapTable<UIView, NSKeyValueObservation>.weakToStrongObjects()
    /// Where the rows sat in the content after the last settled layout.
    private var held: [Held] = []
    /// The row this layout pass is measured by, and how far the page has already followed it.
    private var reference: Held?
    private var followed: CGFloat = 0
    /// Where the page was when this pass began, less what the glide did since. Others move the page in the same pass: SwiftUI for a picture that got its real height, UIKit when the content got shorter than
    /// the page is down. Added on top of that, the row went twice as far (394 pt under a flick, iPad, 2026-12-29).
    private var start: CGFloat?
    private var capturePending = false
    /// Set by the chat: true while the reader's finger moves it, wherever that started.
    var mayHold: () -> Bool = { false }
    /// Set by the chat each time it is drawn: it shows, and the reader is not following the end. Plain values, because
    /// this asks in the middle of a layout, where a view's `@State` reads as it was at the start: the place was kept
    /// under a flick only, and a tap on "Try again" went to the top of what it brought (2026-12-28).
    var shown = false, away = false

    /// The row's name in the transcript, as the probe in it last said.
    private var names: [ObjectIdentifier: String] = [:]

    /// The first and last rows on screen, by name.
    var onScreen: (first: String?, last: String?) {
        guard let sv = scrollView else { return (nil, nil) }
        let top = sv.contentOffset.y + sv.adjustedContentInset.top, bottom = sv.contentOffset.y + sv.bounds.height
        let seen = live(sv).filter { $0.y + $0.view.bounds.height > top && $0.y < bottom }.sorted { $0.y < $1.y }
        return (seen.first.flatMap { names[ObjectIdentifier($0.view)] }, seen.last.flatMap { names[ObjectIdentifier($0.view)] })
    }

    /// Where the row's top is on screen now (for `-scrollProbe`). Nil while it is not laid out.
    func screenY(of name: String) -> CGFloat? {
        guard let sv = scrollView else { return nil }
        return live(sv).first { names[ObjectIdentifier($0.view)] == name }.map { $0.y - sv.contentOffset.y }
    }

    /// Puts the row at the top of the screen, or as near as the end allows. False while it is not laid out.
    func show(_ name: String, below room: CGFloat = 0) -> Bool {
        guard let sv = scrollView, let row = live(sv).first(where: { names[ObjectIdentifier($0.view)] == name }) else { return false }
        let end = max(-sv.adjustedContentInset.top, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
        let y = min(end, max(-sv.adjustedContentInset.top, row.y - sv.adjustedContentInset.top - room - 16))
        sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: y), animated: false)
        // The page is kept there from now on, also when a layout pass is still open.
        capture()
        return true
    }

    private func live(_ sv: UIScrollView) -> [(view: UIView, y: CGFloat)] {
        (rows.keyEnumerator().allObjects as? [UIView] ?? [])
            .filter { $0.window != nil && $0.bounds.height > 0 && $0.isDescendant(of: sv) }
            .map { ($0, contentY($0, sv)) }
    }

    func register(_ row: UIView, name: String? = nil) {
        names[ObjectIdentifier(row)] = name
        guard rows.object(forKey: row) == nil else { return }
        rows.setObject(row.layer.observe(\.position, options: []) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.laidOut() }
        }, forKey: row)
        captureSoon()
    }

    func attach(_ view: UIScrollView) {
        guard scrollView !== view else { return }
        scrollView = view
        #if DEBUG
        GlideProbe.attach(view) { [weak self] in self?.rows.keyEnumerator().allObjects as? [UIView] ?? [] }
        #endif
        sizeObs = view.observe(\.contentSize, options: []) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.laidOut() }
        }
        capture()
    }

    /// A row went. SwiftUI may make the row the page is measured by anew, after all the others have moved: nothing
    /// changes place after that, so the next row takes over here, or the place is lost.
    fileprivate func left() { laidOut() }

    /// Something in the content changed place or size: keep the reader's row where it was on screen.
    private func laidOut() {
        captureSoon()
        guard let sv = scrollView else { return }
        let y = sv.contentOffset.y, from = start ?? y
        start = from
        guard shown, away || mayHold() else { return }
        if reference?.view?.window == nil { reference = pick(sv) }
        guard let r = reference, let v = r.view else { return }
        let moved = contentY(v, sv) - r.y
        let d = moved - followed
        // However far: one older message can be taller than many screens. But only while the view still shows the
        // row it was measured as; one that shows another now says nothing about where the reader was.
        guard abs(d) > 0.5, names[ObjectIdentifier(v)] == r.name else { return }
        // What moved the page since the last time: about as far as the row moved, it was made for the row; else it is
        // the glide or the finger, and stands. "About" is measured by the row's move: after a stall the glide goes
        // hundreds of points in one pass, and a row that changed by 1 must not take that back (355 pt).
        let since = y - (from + followed), glide = abs(since - d) <= abs(d) / 2 ? 0 : since
        start = from + glide
        followed = moved
        let to = from + glide + moved
        if abs(to - y) > 0.5 { sv.contentOffset.y = to }
    }

    /// The topmost row on screen that is still there; with none, the nearest one above it.
    private func pick(_ sv: UIScrollView) -> Held? {
        let top = (start ?? sv.contentOffset.y) + sv.adjustedContentInset.top
        let there = held.filter { $0.view?.window != nil && $0.view?.isDescendant(of: sv) == true }
        return there.filter { $0.y + $0.height > top + 1 }.min { $0.y < $1.y } ?? there.max { $0.y < $1.y }
    }

    /// Once this layout pass is over (new rows are not in their places before that).
    private func captureSoon() {
        guard !capturePending else { return }
        capturePending = true
        DispatchQueue.main.async { [weak self] in self?.capture() }
    }

    private func capture() {
        capturePending = false
        reference = nil
        followed = 0
        start = nil
        guard let sv = scrollView else { return }
        held = (rows.keyEnumerator().allObjects as? [UIView] ?? [])
            .filter { $0.window != nil && $0.bounds.height > 0 && $0.isDescendant(of: sv) }
            .map { Held(view: $0, name: names[ObjectIdentifier($0)], y: contentY($0, sv), height: $0.bounds.height) }
    }

    private func contentY(_ v: UIView, _ sv: UIScrollView) -> CGFloat { v.convert(CGPoint.zero, to: sv).y }
}

/// A zero-size view inside the scroll view's content, to find the UIScrollView that holds it.
struct PrependKeeperProbe: UIViewRepresentable {
    let keeper: PrependKeeper
    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ view: UIView, context: Context) { (view as? Probe)?.keeper = keeper }

    private final class Probe: UIView {
        var keeper: PrependKeeper?
        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        override func layoutSubviews() { super.layoutSubviews(); attach() }
        private func attach() {
            var v: UIView? = superview
            while let cur = v, !(cur is UIScrollView) { v = cur.superview }
            if let sv = v as? UIScrollView { keeper?.attach(sv) }
        }
    }
}

/// One per transcript row: lets the keeper find where a row sits in the content (see PrependKeeper).
struct RowAnchorProbe: UIViewRepresentable {
    let keeper: PrependKeeper?
    var name: String? = nil
    func makeUIView(context: Context) -> UIView { Row() }
    func updateUIView(_ view: UIView, context: Context) {
        guard let row = view as? Row else { return }
        row.keeper = keeper
        if row.name != name { row.name = name; row.tell() }
    }

    private final class Row: UIView {
        var keeper: PrependKeeper?
        var name: String?
        override func didMoveToWindow() { super.didMoveToWindow(); tell() }
        func tell() {
            if window == nil { keeper?.left() }
            guard window != nil, let keeper else { return }
            // Its host: that is the view SwiftUI moves, this one never changes place inside it.
            keeper.register(superview ?? self, name: name)
        }
    }
}

private struct PrependKeeperKey: EnvironmentKey { static let defaultValue: PrependKeeper? = nil }
extension EnvironmentValues {
    var rowAnchors: PrependKeeper? {
        get { self[PrependKeeperKey.self] }
        set { self[PrependKeeperKey.self] = newValue }
    }
}
