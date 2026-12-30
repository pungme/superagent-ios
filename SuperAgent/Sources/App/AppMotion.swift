import SwiftUI
import UIKit

/// Motion is feedback, never a clock driving the page. Keep transactions off streaming text.
enum MotionPolicy: Equatable {
    case full, quiet

    init(reduceMotion: Bool, lowPower: Bool, voiceOver: Bool) {
        self = reduceMotion || lowPower || voiceOver ? .quiet : .full
    }

    func responds<Value: Equatable>(from old: Value?, to new: Value) -> Bool {
        self == .full && old != nil && old != new
    }
}

@MainActor
enum AppMotion {
    enum Pace: Double, CaseIterable {
        case press = 0.15, change = 0.22, navigation = 0.28, acknowledge = 0.32
    }

    static var policy: MotionPolicy {
        MotionPolicy(reduceMotion: UIAccessibility.isReduceMotionEnabled,
                     lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                     voiceOver: UIAccessibility.isVoiceOverRunning)
    }

    static func animation(_ pace: Pace) -> Animation? {
        guard policy == .full else { return nil }
        return .smooth(duration: pace.rawValue, extraBounce: 0)
    }
}

/// One vocabulary for deliberate actions. No haptics on polling, history loads or every token.
@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// Re-evaluate the policy when a person changes accessibility or power settings with the app open.
/// Clearing the inherited animation also covers existing custom transitions; system navigation keeps
/// its own accessibility behavior. Do not animate this modifier or give a transcript an animation.
struct MotionPreferences: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    func body(content: Content) -> some View {
        content
            .environment(\.motionPolicy, MotionPolicy(reduceMotion: reduceMotion, lowPower: lowPower, voiceOver: voiceOver))
            .transaction { transaction in
                // Not `disablesAnimations`: that also cuts the system's own push short, and a chat opened at launch
                // then grew out of the corner over a blank page.
                if reduceMotion || voiceOver || lowPower { transaction.animation = nil }
            }
            // iOS reports it on a background thread.
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

extension EnvironmentValues {
    @Entry var motionPolicy: MotionPolicy = .quiet
}

/// The digits roll when the number changes, never on first appearance. The animation follows the value itself: the
/// data behind these numbers is mostly replaced by a poll, with no animation of its own.
private struct MotionNumber: ViewModifier {
    let value: Double
    @Environment(\.motionPolicy) private var policy
    func body(content: Content) -> some View {
        content
            .contentTransition(policy == .full ? .numericText(value: value) : .identity)
            .animation(AppMotion.animation(.change), value: value)
    }
}

/// A finite wash on a real change, drawn over stable content. It never moves a hit target or repeats
/// when a lazy row returns to the screen. The first value is a baseline, including loaded history.
private struct MotionAcknowledgement<Value: Equatable>: ViewModifier {
    let value: Value
    let radius: CGFloat
    @Environment(\.motionPolicy) private var policy
    @State private var previous: Value?
    @State private var pulse = 0
    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.accent.opacity(0.10))
                    .phaseAnimator([false, true, false], trigger: pulse) { wash, active in
                        wash.opacity(active && policy == .full ? 1 : 0)
                    } animation: { _ in AppMotion.animation(.press) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onAppear { previous = value }
            .onChange(of: value) { _, next in
                if policy.responds(from: previous, to: next) { pulse += 1 }
                previous = next
            }
    }
}

/// Something new on screen fades in, and may rise a little. Drawing only: its place and height are final from the
/// first frame, so nothing that follows the layout (a transcript's scroll position) sees it, and the animation is
/// scoped so it reaches nothing else that changes in the same update.
private struct MotionArrival: ViewModifier {
    let rise: CGFloat
    @Environment(\.motionPolicy) private var policy
    @State private var here = false
    func body(content: Content) -> some View {
        let shown = here || policy == .quiet
        content
            .animation(AppMotion.animation(.change)) { $0.opacity(shown ? 1 : 0).offset(y: shown ? 0 : rise) }
            .onAppear { here = true }
    }
}

/// Rows of a list arrive, leave and change place with a glide. Not the first time the list fills, not when it shows
/// something else altogether (`scope`: another workspace), and never while it is being scrolled:
/// a row batch under a flick is what used to cost the flick its glide. A list that changes several times a second
/// does not glide either: nobody follows that, and the next touch would find it still moving.
private struct MotionRows<ID: Hashable>: ViewModifier {
    final class Memory { var filled = false; var scope = ""; var scrolling = false; var changed = Date.distantPast }
    let ids: [ID]
    let scope: String
    @State private var memory = Memory()
    func body(content: Content) -> some View {
        let glides = memory.filled && memory.scope == scope && !memory.scrolling && memory.changed.timeIntervalSinceNow < -0.8
        content
            .animation(glides ? AppMotion.animation(.navigation) : nil, value: ids)
            .onScrollPhaseChange { _, phase in memory.scrolling = phase != .idle }
            .onChange(of: ids, initial: true) { _, now in memory.filled = !now.isEmpty; memory.changed = Date() }
            .onChange(of: scope, initial: true) { _, now in memory.scope = now }
    }
}

extension View {
    func motionNumber(_ value: some BinaryInteger) -> some View {
        modifier(MotionNumber(value: Double(value)))
    }
    func motionAcknowledgement<Value: Equatable>(_ value: Value, radius: CGFloat = Theme.bubbleRadius) -> some View {
        modifier(MotionAcknowledgement(value: value, radius: radius))
    }
    func motionArrival(rise: CGFloat = 0) -> some View {
        modifier(MotionArrival(rise: rise))
    }
    func motionRows<ID: Hashable>(_ ids: [ID], scope: String = "") -> some View {
        modifier(MotionRows(ids: ids, scope: scope))
    }
}

/// An agent at work: a turning ring, or a dot that breathes. Core Animation runs it in the system's own process, so
/// it costs the app no work per frame, whatever the list around it does. Not for the transcript.
/// Under the quiet policy both are a plain full dot: a ring that stands still reads as something that hangs.
struct WorkingSign: View {
    enum Look { case ring, dot }
    let look: Look
    let color: Color
    let size: CGFloat
    @Environment(\.motionPolicy) private var policy
    var body: some View {
        Group {
            if policy == .full { WorkingLayer(look: look, color: UIColor(color)) } else { Circle().fill(color) }
        }
        .frame(width: size, height: size)
        // Beside text it stands on the line, as a Circle does; a UIView's own first baseline is its top.
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct WorkingLayer: UIViewRepresentable {
    let look: WorkingSign.Look
    let color: UIColor

    func makeUIView(context: Context) -> Sign { Sign(look: look, color: color) }
    func updateUIView(_ view: Sign, context: Context) { view.tint(color) }

    final class Sign: UIView {
        private let look: WorkingSign.Look
        /// The part that moves, filled with the colour itself: a view's own colour follows light and dark.
        private let mover = UIView()
        private let track = UIView()
        private static let line: CGFloat = 1.4

        init(look: WorkingSign.Look, color: UIColor) {
            self.look = look
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            if look == .ring { addSubview(track) }
            addSubview(mover)
            tint(color)
            // iOS drops running animations from an app in the background.
            NotificationCenter.default.addObserver(self, selector: #selector(run), name: UIApplication.willEnterForegroundNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }

        func tint(_ color: UIColor) {
            mover.backgroundColor = color
            track.backgroundColor = color.withAlphaComponent(0.25)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // By bounds and centre: `frame` of a view that is being turned means nothing.
            for v in [track, mover] { v.bounds = bounds; v.center = CGPoint(x: bounds.midX, y: bounds.midY) }
            guard look == .ring else { mover.layer.cornerRadius = bounds.width / 2; return }
            track.layer.mask = arc(1)
            mover.layer.mask = arc(0.7)
        }

        private func arc(_ part: CGFloat) -> CAShapeLayer {
            let l = CAShapeLayer()
            l.frame = bounds
            l.path = UIBezierPath(ovalIn: bounds.insetBy(dx: Self.line / 2, dy: Self.line / 2)).cgPath
            l.fillColor = nil
            l.strokeColor = UIColor.black.cgColor
            l.lineWidth = Self.line
            l.lineCap = .round
            l.strokeEnd = part
            return l
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            run()
        }

        @objc private func run() {
            mover.layer.removeAnimation(forKey: "working")
            guard window != nil else { return }
            let a: CABasicAnimation
            switch look {
            case .ring:
                a = CABasicAnimation(keyPath: "transform.rotation.z")
                a.fromValue = 0; a.toValue = 2 * Double.pi
                a.duration = 1.1
            case .dot:
                a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 1; a.toValue = 0.35
                a.duration = 0.9
                a.autoreverses = true
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            }
            a.repeatCount = .infinity
            // Calm: 20 frames a second is plenty for something this small, and each one costs the system a drawing.
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20)
            mover.layer.add(a, forKey: "working")
        }
    }
}
