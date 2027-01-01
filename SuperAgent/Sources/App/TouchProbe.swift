#if DEBUG
import UIKit

/// "Which view gets a touch here?", for the UI tests on a screen where taps cannot be trusted (an unfolded iPhone Duo).
/// `TOUCH_PROBE_DIR`: the test writes `ask` ("x y" a line, in window points), the app answers in `answer`: for each
/// point the view `hitTest` returns, its frame in the window, and whether it is (or sits in) a menu's own control.
@MainActor
enum TouchProbe {
    static func start() {
        guard let dir = ProcessInfo.processInfo.environment["TOUCH_PROBE_DIR"] else { return }
        Task { @MainActor in
            while true {
                for w in windows where !(w.gestureRecognizers ?? []).contains(where: { $0 is TouchLog }) {
                    w.addGestureRecognizer(TouchLog(file: dir + "/touches"))
                }
                try? await Task.sleep(for: .milliseconds(200))
                let ask = dir + "/ask"
                guard let text = try? String(contentsOfFile: ask, encoding: .utf8) else { continue }
                try? FileManager.default.removeItem(atPath: ask)
                let lines = text.split(separator: "\n").compactMap { line -> String? in
                    let n = line.split(separator: " ").compactMap { Double($0) }
                    return n.count == 2 ? answer(CGPoint(x: n[0], y: n[1])) : nil
                }
                try? lines.joined(separator: "\n").write(toFile: dir + "/answer", atomically: true, encoding: .utf8)
            }
        }
    }

    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .filter { !$0.isHidden }.sorted { $0.windowLevel > $1.windowLevel }
    }

    /// Writes down where each finger landed, and takes no part in anything.
    private final class TouchLog: UIGestureRecognizer {
        let file: String
        init(file: String) {
            self.file = file
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            let old = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            let new = touches.map { "\(Int($0.location(in: nil).x)),\(Int($0.location(in: nil).y))" }.joined(separator: " ")
            try? (old + new + "\n").write(toFile: file, atomically: true, encoding: .utf8)
            state = .failed
        }
    }

    private static func answer(_ p: CGPoint) -> String {
        for w in windows {
            guard let v = w.hitTest(p, with: nil), v !== w else { continue }
            let chain = sequence(first: v, next: \.superview).prefix(4)
            let menu = chain.contains { ($0 as? UIControl)?.isContextMenuInteractionEnabled == true || ($0 as? UIButton)?.menu != nil }
            let f = v.convert(v.bounds, to: w)
            return "\(menu ? "MENU" : "OTHER") \(type(of: v)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) in \(type(of: w))"
        }
        return "NOTHING"
    }
}
#endif
