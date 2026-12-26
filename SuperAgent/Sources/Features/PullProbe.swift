import SwiftUI
import UIKit

#if DEBUG
/// `-pullProbe` (debug builds, UI tests): what is where in the sidebar's top while the list is pulled. A UI test
/// cannot look during its own drag, so this looks at every frame, as drawn (presentation layers), and keeps the
/// worst it saw: the search box, the workspace row and the refresh spinner lying over each other.
/// `accessibilityValue` of "pull-probe": `frames=… pulled=… search/row=… spinner/row=… spinner/search=… moved=…` in points,
/// `scrolled`: how far down the list went; `moved`: how far the search box or the row left its place since the first pull.
/// `PULL_TRACE=<file>` in the environment also writes every frame there.
enum PullProbe {
    static let on = ProcessInfo.processInfo.arguments.contains("-pullProbe")
    @MainActor static weak var row: UIView?
    @MainActor static weak var first: UIView?

    /// Marks the workspace row, or the list's first section, for the probe.
    struct Mark: UIViewRepresentable {
        var isRow = true
        func makeUIView(context: Context) -> UIView {
            let v = UIView(); v.isUserInteractionEnabled = false
            if isRow { PullProbe.row = v } else { PullProbe.first = v }
            return v
        }
        func updateUIView(_ v: UIView, context: Context) {}
    }

    struct Watch: UIViewRepresentable {
        func makeUIView(context: Context) -> Eye { Eye() }
        func updateUIView(_ v: Eye, context: Context) {}
    }

    final class Eye: UIView {
        private var link: CADisplayLink?
        private var frames = 0, pulled: CGFloat = 0
        private var worst: [String: CGFloat] = [:]
        private var home: (row: CGFloat, search: CGFloat?)?, moved: CGFloat = 0, scrolled: CGFloat = 0
        private var trace: FileHandle?
        private weak var list: UIScrollView?
        private weak var search: UIView?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityIdentifier = "pull-probe"
            if let path = ProcessInfo.processInfo.environment["PULL_TRACE"] {
                FileManager.default.createFile(atPath: path, contents: nil)
                trace = FileHandle(forWritingAtPath: path)
            }
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            link?.invalidate(); link = nil
            guard window != nil else { return }
            let l = CADisplayLink(target: self, selector: #selector(look))
            l.add(to: .main, forMode: .common)
            link = l
        }

        /// Where a view is drawn now, and how visible it is; nil when it is not.
        private func drawn(_ v: UIView?) -> (CGRect, CGFloat)? {
            guard let v, let window, v.window === window else { return nil }
            var alpha: CGFloat = 1, p: UIView? = v
            while let q = p { if q.isHidden { return nil }; alpha *= CGFloat((q.layer.presentation() ?? q.layer).opacity); p = q.superview }
            let from = v.layer.presentation() ?? v.layer, to = window.layer.presentation() ?? window.layer
            let r = from.convert(from.bounds, to: to)
            return alpha > 0.05 && r.height > 1 ? (r, alpha) : nil
        }

        private func find<T: UIView>(_ type: T.Type, in v: UIView) -> T? {
            if let t = v as? T { return t }
            for s in v.subviews { if let t = find(type, in: s) { return t } }
            return nil
        }

        @objc private func look() {
            guard let window else { return }
            let markedRow = PullProbe.row
            if list?.window == nil {
                // The sidebar's own list: the one that holds or lies behind the row.
                var up: UIView? = superview
                while let u = up, list == nil { list = find(UICollectionView.self, in: u); up = u.superview }
            }
            if search?.window == nil { search = find(UISearchTextField.self, in: window) }
            guard let list else { return }
            let row = drawn(markedRow)?.0 // none without workspaces, or while an iPhone searches
            let box = drawn(search)?.0
            var spinner: CGRect?
            if let c = list.refreshControl, let (r, _) = drawn(c), c.isRefreshing || r.height > 30 {
                spinner = CGRect(x: r.midX - 14, y: r.midY - 14, width: 28, height: 28)
            }
            let first = drawn(PullProbe.first)?.0
            frames += 1
            let pull = max(0, -(list.contentOffset.y + list.adjustedContentInset.top))
            pulled = max(pulled, pull)
            scrolled = max(scrolled, list.contentOffset.y + list.adjustedContentInset.top)
            if let row, pulled < 1 || home == nil { home = (row.minY, box?.minY) }
            if let home, let row {
                moved = max(moved, abs(row.minY - home.row))
                if let was = home.search, let now = box?.minY { moved = max(moved, abs(now - was)) }
            }
            func over(_ name: String, _ a: CGRect?, _ b: CGRect?) {
                guard let a, let b else { return }
                let i = a.intersection(b)
                worst[name] = max(worst[name] ?? 0, i.isNull ? 0 : i.height)
            }
            over("search/row", box, row)
            // A heading scrolled up by hand passes under the box; one nobody scrolled must not. The test that asks knows which.
            over("search-heading", box, first)
            over("row-heading", row, first)
            over("spinner/row", spinner, row)
            over("spinner/search", spinner, box)
            func s(_ r: CGRect?) -> String { r.map { String(format: "%.1f-%.1f", $0.minY, $0.maxY) } ?? "none" }
            trace?.write(Data(String(format: "%.3f offset %.1f inset %.1f %@ search %@ spinner %@ row %@ first %@\n", CACurrentMediaTime(),
                                     list.contentOffset.y, list.adjustedContentInset.top, list.refreshControl?.isRefreshing == true ? "refreshing" : "-",
                                     s(box), s(spinner), s(row), s(first)).utf8))
            accessibilityValue = "frames=\(frames) pulled=\(Int(pulled)) scrolled=\(Int(scrolled)) moved=\(Int(moved.rounded(.up)))" + worst.keys.sorted().map { " \($0)=\(Int((worst[$0] ?? 0).rounded(.up)))" }.joined()
        }
    }
}
#else
/// Nothing to see in a release build.
enum PullProbe {
    static let on = false
    struct Mark: View { var isRow = true; var body: some View { EmptyView() } }
    struct Watch: View { var body: some View { EmptyView() } }
}
#endif
