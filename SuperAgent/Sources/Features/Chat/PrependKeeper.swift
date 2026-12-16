import SwiftUI
import UIKit

/// Keeps what the reader is looking at where it is while older rows are added above it.
///
/// Cause of the jump (written down 2026-11-29): the transcript is a non-lazy stack in a bottom-anchored
/// ScrollView. Adding older rows grows `contentSize` and leaves `contentOffset` alone, so every row
/// slides down by the height of what was added — the reader loses their place. The "Show earlier"
/// button did nothing about it at all, and the scroll-to-top path corrected it from
/// `onScrollGeometryChange`, which can only run AFTER the frame with the wrong offset was laid out
/// (and from a Task, one more turn later): a visible jump and snap, and it double-counted when the
/// anchor role of `defaultScrollAnchor` had already moved the offset.
///
/// This does it the way a native "maintain visible content position" works: it watches the scroll
/// view's `contentSize` through KVO, which fires inside the same layout pass that added the rows and
/// before the frame is committed, and moves `contentOffset` by exactly the growth. Nothing is drawn
/// with the wrong offset. It is only armed by a request for older rows (and for a moment after,
/// while those rows settle to their real heights), so rows arriving at the bottom — a streaming
/// reply, the keyboard, a spinner — never move the reader.
@MainActor
final class PrependKeeper {
    private(set) weak var scrollView: UIScrollView?
    private var sizeObs: NSKeyValueObservation?
    private var offsetObs: NSKeyValueObservation?
    /// Where the reader was and how tall the content was when older rows were asked for. The
    /// offset that keeps their place is always `base.offset + (height now - base.height)`:
    /// one target, not a sum of deltas, so a second correction never double-counts, and anything
    /// else that moves the offset meanwhile (SwiftUI re-applying its own scroll position after
    /// the layout) is simply put back.
    private var base: (offset: CGFloat, height: CGFloat)?
    /// Armed until this moment; pushed on by each change so rows settling to their heights are followed.
    private var until: Date?
    private var hardStop: Date?
    private var writing = false
    private var lastHeight: CGFloat = 0

    // MARK: Row anchor (everything that is not a prepend)
    //
    // Found 2026-12-13 with real-shaped history (pictures in it): rows ABOVE the reader changing
    // height after the prepend had settled — a sent photo's row is one line of text until its
    // thumbnail is read and decoded, then a 130-270 pt grid; a markdown picture and a file card
    // do the same when the Mac's copy arrives — slid the page by up to 1500 pt, a few points a
    // frame, for seconds, and nothing was watching any more. A contentSize-only rule cannot tell
    // growth above the reader (must be cancelled) from growth at the end (a streaming reply: must
    // not move them), so it holds one real row instead: the topmost row on screen, remembered by
    // where it sits in the CONTENT. Whenever that row's place in the content changes, the offset
    // moves by the same amount in the same layout pass, so the row stays under the reader's eye.
    // Rows are found through `RowAnchorProbe`, one per transcript row.
    private let rows = NSHashTable<UIView>.weakObjects()
    private var anchor: (view: UIView, y: CGFloat)?
    private var anchorObs: NSKeyValueObservation?
    private var anchoredAtOffset: CGFloat = 0
    /// Set by the chat: true once it is showing and the reader is NOT following the end.
    var mayHold: () -> Bool = { false }

    func register(_ row: UIView) { rows.add(row) }

    var isArmed: Bool { base != nil && (until.map { Date() < $0 } ?? false) }

    private func contentY(_ v: UIView, _ sv: UIScrollView) -> CGFloat { v.convert(CGPoint.zero, to: sv).y }

    private func atEnd(_ sv: UIScrollView) -> Bool {
        sv.contentOffset.y + sv.bounds.height - sv.adjustedContentInset.bottom >= sv.contentSize.height - 40
    }

    /// Remember the topmost row that is on screen.
    private func captureAnchor(_ sv: UIScrollView) {
        let top = sv.contentOffset.y + sv.adjustedContentInset.top
        var best: (UIView, CGFloat)?
        for v in rows.allObjects where v.window != nil && v.bounds.height > 0 && v.isDescendant(of: sv) {
            let y = contentY(v, sv)
            guard y + v.bounds.height > top + 1 else { continue }
            if best == nil || y < best!.1 { best = (v, y) }
        }
        anchoredAtOffset = sv.contentOffset.y
        guard let (v, y) = best else { anchor = nil; anchorObs = nil; return }
        if anchor?.view !== v {
            anchorObs = v.layer.observe(\.position, options: []) { [weak self] _, _ in
                MainActor.assumeIsolated { if let sv = self?.scrollView { self?.holdPlace(sv) } }
            }
        }
        anchor = (v, y)
    }

    /// The anchor row moved inside the content (or the content changed size): follow it.
    private func holdPlace(_ sv: UIScrollView) {
        guard !writing, base == nil else { return }
        guard mayHold(), !atEnd(sv) else { anchor = nil; anchorObs = nil; return }
        // A fling still gliding is the reader's: moving the offset now (setContentOffset is the only
        // write that sticks mid-glide) stops it dead, and the Conductor's chat, whose receipts and
        // notices above change height all the time, lost its momentum on every flick (2026-12-16,
        // "Sometimes the ios app lose scrolling inertia specially in conductor"). At glide speed a few
        // points of drift are not seen; hold the row where it is now and carry on after the glide.
        if sv.isDecelerating { captureAnchor(sv); return }
        guard let a = anchor, a.view.window != nil, a.view.isDescendant(of: sv) else { captureAnchor(sv); return }
        let y = contentY(a.view, sv)
        let d = y - a.y
        guard abs(d) > 0.5 else { return }
        // A row that did not move on screen but jumped by thousands of points is a rebuilt list
        // (the Mac re-sent the transcript): not ours to chase.
        guard abs(d) < 20_000 else { captureAnchor(sv); return }
        anchor = (a.view, y)
        write(sv, sv.contentOffset.y + d)
    }

    /// A row appeared: with nothing held yet, hold it.
    fileprivate func rowAppeared() {
        guard anchor == nil, base == nil, let sv = scrollView, mayHold(), !atEnd(sv) else { return }
        captureAnchor(sv)
    }

    func attach(_ view: UIScrollView) {
        guard scrollView !== view else { return }
        scrollView = view
        sizeObs = view.observe(\.contentSize, options: [.new]) { [weak self] sv, _ in
            MainActor.assumeIsolated { self?.enforce(sv, sizeChanged: true) }
        }
        offsetObs = view.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
            MainActor.assumeIsolated { self?.enforce(sv, sizeChanged: false) }
        }
    }

    /// Call before the rows are asked for.
    func arm() {
        guard let sv = scrollView else { return }
        base = (sv.contentOffset.y, sv.contentSize.height)
        anchor = nil; anchorObs = nil
        let now = Date()
        // NOT a short clock window from here: the rows are laid out in one non-lazy pass of
        // markdown, code and images that can take longer than 0.8 s on a loaded phone and on a
        // long real conversation, so the first contentSize change arrived after the keeper had
        // disarmed and nothing corrected the jump (2392 pt, builds 227/228). It waits for the
        // layout it asked for (up to `firstChangeWait`), then follows it until it settles.
        until = now.addingTimeInterval(Self.firstChangeWait)
        hardStop = now.addingTimeInterval(Self.firstChangeWait + 4)
    }

    private static let firstChangeWait: TimeInterval = 8

    private func enforce(_ sv: UIScrollView, sizeChanged: Bool) {
        let h = sv.contentSize.height
        defer { lastHeight = h }
        guard !writing else { return }
        guard let b = base else {
            if sizeChanged { holdPlace(sv) }
            else if anchor == nil || abs(sv.contentOffset.y - anchoredAtOffset) > 120 { if mayHold(), !atEnd(sv) { captureAnchor(sv) } }
            return
        }
        let now = Date()
        guard let until, let hardStop, now < until, now < hardStop else { base = nil; anchor = nil; return }
        if sizeChanged { self.until = min(now.addingTimeInterval(0.6), hardStop) }
        // Only a finger on the glass wins. A fling or bounce that is still running (the usual way
        // to reach the top) animates contentOffset towards where the OLD content's edge was, so it
        // overwrites the correction on the next frame: that was the 2131 pt jump on the
        // drag/auto-load path. It is stopped by `write` instead of being treated as the reader's.
        if sv.isTracking {
            // The reader's own finger wins: growth goes on top of where it put the page, and the
            // target follows the finger from there.
            if sizeChanged, h != lastHeight { write(sv, sv.contentOffset.y + (h - lastHeight)) }
            base = (sv.contentOffset.y - (h - b.height), b.height)
            return
        }
        write(sv, b.offset + (h - b.height))
    }

    private func write(_ sv: UIScrollView, _ y: CGFloat) {
        guard abs(sv.contentOffset.y - y) > 0.5 else { return }
        writing = true
        if sv.isDecelerating {
            // setContentOffset(animated: false) cancels the running deceleration/bounce; assigning
            // contentOffset does not, and the animation then pulls the page back.
            sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: y), animated: false)
        } else {
            sv.contentOffset.y = y
        }
        writing = false
    }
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
    func makeUIView(context: Context) -> UIView { Row() }
    func updateUIView(_ view: UIView, context: Context) { (view as? Row)?.keeper = keeper }

    private final class Row: UIView {
        var keeper: PrependKeeper?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let keeper else { return }
            keeper.register(self)
            keeper.rowAppeared()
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
