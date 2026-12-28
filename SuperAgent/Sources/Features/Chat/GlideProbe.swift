#if DEBUG
import UIKit

/// `-glideProbe` (UI tests only): what a flick through an open chat really did, frame by frame, written to
/// `GLIDE_PROBE_OUT`. Every frame notes the offset, the phase, and how far a row that was on screen moved ON SCREEN,
/// which is what the reader sees whatever the offset and the content's height did to get there. GlideTests reads it:
/// a glide that ends at speed was stopped, a frame that moves unlike the ones round it is a jump.
@MainActor
final class GlideProbe: NSObject {
    static let on = ProcessInfo.processInfo.arguments.contains("-glideProbe")
    private static var shared: GlideProbe?

    static func attach(_ sv: UIScrollView, rows: @escaping () -> [UIView]) {
        guard on, shared?.sv !== sv else { return }
        shared?.link?.invalidate()
        shared = GlideProbe(sv, rows)
    }

    /// `-glideProbe -glideList`: the list on screen (the agents, Today) in place of the chat, by its cells.
    static func watchList() {
        guard on, ProcessInfo.processInfo.arguments.contains("-glideList") else { return }
        func lists(_ v: UIView) -> [UICollectionView] { (v as? UICollectionView).map { [$0] } ?? v.subviews.flatMap(lists) }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                let shown = windows.flatMap(lists).filter { l in
                    !l.isHidden && l.window != nil && l.convert(l.bounds, to: nil).intersects(l.window!.bounds) && l.bounds.height > 300
                }
                if let l = shown.last { attach(l) { [weak l] in l?.visibleCells ?? [] } }
            }
        }
    }

    private struct Frame { var t: Double; var y: CGFloat; var h: CGFloat; var phase: Int; var moved: CGFloat?; var dt: Double }
    private weak var sv: UIScrollView?
    private let rows: () -> [UIView]
    private var link: CADisplayLink?
    private var held: [(view: UIView, y: CGFloat)] = []
    private var last: CFTimeInterval = 0
    private var start: CFTimeInterval = 0
    private var frames: [Frame] = []
    private var written: CFTimeInterval = 0

    private init(_ sv: UIScrollView, _ rows: @escaping () -> [UIView]) {
        self.sv = sv; self.rows = rows
        super.init()
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    private func screenY(_ v: UIView, _ sv: UIScrollView) -> CGFloat { v.convert(CGPoint.zero, to: sv).y - sv.contentOffset.y }

    @objc private func tick(_ l: CADisplayLink) {
        guard let sv, sv.window != nil else { return }
        if start == 0 { start = l.timestamp }
        // The rows of the last frame that are still there: where the median of them went is where the page went (a row
        // that itself changed place, a card arriving between two others, does not count as the page moving).
        let moves = held.compactMap { r -> CGFloat? in
            guard r.view.window != nil, r.view.isDescendant(of: sv) else { return nil }
            return screenY(r.view, sv) - r.y
        }.sorted()
        let phase = sv.isTracking ? 1 : sv.isDecelerating ? 2 : 0
        frames.append(Frame(t: l.timestamp - start, y: sv.contentOffset.y, h: sv.contentSize.height, phase: phase,
                            moved: moves.isEmpty ? nil : moves[moves.count / 2], dt: last > 0 ? l.timestamp - last : 0))
        last = l.timestamp
        held = rows().compactMap { v in
            guard v.window != nil, v.bounds.height > 0, v.isDescendant(of: sv) else { return nil }
            let y = screenY(v, sv)
            return y + v.bounds.height > sv.adjustedContentInset.top && y < sv.bounds.height ? (v, y) : nil
        }
        if phase == 0, l.timestamp - written > 0.5 { written = l.timestamp; write(sv) }
    }

    private func write(_ sv: UIScrollView) {
        guard let out = ProcessInfo.processInfo.environment["GLIDE_PROBE_OUT"] else { return }
        let raw = frames.map { f -> [Any] in
            [Int(f.t * 1000), Int(f.y.rounded()), Int(f.h.rounded()), f.phase, f.moved.map { Double(($0 * 10).rounded() / 10) } ?? NSNull(),
             Int(f.dt * 1000)]
        }
        let o: [String: Any] = ["view": Int(sv.bounds.height), "top": Int(-sv.adjustedContentInset.top),
                                "bottomInset": Int(sv.adjustedContentInset.bottom), "frames": raw]
        if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: URL(fileURLWithPath: out), options: .atomic) }
    }
}
#endif
