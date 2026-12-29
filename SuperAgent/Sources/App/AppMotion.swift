import SwiftUI
import UIKit

/// Motion is feedback, never a clock driving the page. Keep transactions off transcript layout.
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
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

extension EnvironmentValues {
    @Entry var motionPolicy: MotionPolicy = .quiet
}

/// Only the glyphs change, not the row, its height, or the scroll view. No initial appearance effect.
private struct MotionNumber: ViewModifier {
    let value: Double
    @Environment(\.motionPolicy) private var policy
    func body(content: Content) -> some View {
        content.animation(policy == .full ? AppMotion.animation(.change) : nil) { text in
            text.contentTransition(policy == .full ? .numericText(value: value) : .identity)
        }
    }
}

/// A finite wash on a real change, drawn over stable content. It never moves a hit target or repeats
/// when a lazy row returns to the screen. The first value is a baseline, including loaded history.
private struct MotionAcknowledgement<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.motionPolicy) private var policy
    @State private var previous: Value?
    @State private var pulse = 0
    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: Theme.bubbleRadius, style: .continuous)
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

extension View {
    func motionNumber(_ value: some BinaryInteger) -> some View {
        modifier(MotionNumber(value: Double(value)))
    }
    func motionAcknowledgement<Value: Equatable>(_ value: Value) -> some View {
        modifier(MotionAcknowledgement(value: value))
    }
}
