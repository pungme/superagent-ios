import SwiftUI

/// Answering an agent's permission from a Conductor card: the same rules as in the agent's own chat.
@MainActor
enum AgentApproval {
    /// Keys, logins and the key box are answered on the whole card (RequestSheet), not on a Conductor's short one.
    nonisolated static func opensChat(_ a: WireConductorSession.Approval) -> Bool {
        a.openOnly == true || ["run_with_key", "sign_in", "ask_for_key"].contains { (a.toolName ?? "").hasSuffix("__\($0)") }
    }

    /// "Allow for this turn": only where the Mac's own card has it.
    nonisolated static func offersTurn(_ a: WireConductorSession.Approval) -> Bool {
        a.turnTrust == true && ApprovalCard.offersTurn(kind: "guardrail", toolName: a.toolName ?? "")
    }

    /// Send the answer, after Face ID where it takes one. What went wrong, or nil.
    static func answer(_ a: WireConductorSession.Approval, approve: Bool, turn: Bool = false, on connection: Connection,
                       cancelled: () -> Void = {}) async -> String? {
        if approve, ApprovalCard.isMacOnly(a.toolName ?? "") {
            switch await FaceID.confirm(connection: connection, reason: "Let an agent use your Mac") {
            case .ok: connection.noteFaceIdChecked(a.requestId)
            case .cancelled: cancelled(); return nil
            case let .unavailable(why), let .failed(why): return why
            }
        }
        do { try await connection.answerApproval(id: a.requestId, approve: approve, trustRest: turn); return nil }
        catch { return error.localizedDescription }
    }
}

extension View {
    /// An answer that did not count is said, never swallowed.
    func approvalProblem(_ problem: Binding<String?>) -> some View {
        alert("Not answered", isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK", role: .cancel) { problem.wrappedValue = nil }
        } message: { Text(problem.wrappedValue ?? "") }
    }
}

/// A tap answers the card drawn under the finger, or none (2026-12-30: while cards glided, Allow on one could
/// answer another: a list gives its rows their final place at once and only draws them gliding there).
/// `StandsWhileAsking` takes the glide away; this takes care of the jump that is left: a request that came,
/// or moved, less than `rest` ago takes no answer, because the finger was already on its way to something else.
/// Ago is counted from when the finger came DOWN (`FingerDown`): resting it on a button is not reading what is there.
/// One per list and one per chat; a request is followed under the place it shows in (`key`).
@MainActor
final class AnswerRest {
    static let rest: TimeInterval = 0.5
    /// A finger is moving the list: that is no jump, and the tap after it answers at once.
    var scrolling = false
    private struct Seen { var request: String; var top: CGFloat; var bottom: CGFloat; var since: Date; var mark: DrawnMark? }
    private var seen: [String: Seen] = [:]
    /// When each request was first on screen: one that scrolls back in is not new, one never seen before is.
    private var known: [String: Date] = [:]
    private var changedAt = Date.distantPast

    func saw(_ key: String, request: String?, top: CGFloat, bottom: CGFloat, mark: DrawnMark? = nil, now: Date = Date()) {
        guard let request else { seen[key] = nil; return }
        let name = key + "|" + request, first = known[name] ?? now
        known[name] = first
        let old = seen[key]
        // Steps too small to count add up: they are measured from where it last came to rest.
        if let old, old.request == request, abs(old.top - top) < 2, abs(old.bottom - bottom) < 2 {
            seen[key]?.mark = mark
            return
        }
        let scrolled = scrolling && (old == nil || old?.request == request)
        seen[key] = Seen(request: request, top: top, bottom: bottom, since: scrolled ? old?.since ?? first : now, mark: mark)
        if !scrolled, mark != nil { wait(for: key) }
    }

    /// A card is under a finger that moves it sideways, or still on its way: nothing is answered, whoever asks.
    var held = false
    /// Another card came to stand here, or the same one came back to its place: the half second starts now, however long
    /// ago it was first drawn beside the other. The page that scrolled may be gone without a word.
    func arrived(now: Date = Date()) {
        scrolling = false
        (arrivedAt, changedAt) = (now, now)
        wait(for: Self.all)
    }
    private var arrivedAt = Date.distantPast

    /// What the list holds changed while a finger moves it: a card may have come or changed place under cover of the scroll.
    func changed(now: Date = Date()) { if scrolling { changedAt = now; wait(for: Self.all) } }

    /// Laid out is not shown yet: on a busy phone the new place reaches the screen 0.1 s later (2026-12-30). The half
    /// second starts when it has, and until then nothing there is answered.
    private var unshown: [String: Int] = [:]
    private static let all = ""
    private var frames: Frames?
    private func wait(for key: String) {
        unshown[key] = 0
        if frames == nil { frames = Frames { [weak self] in self?.shown() ?? false } }
    }
    /// The first frame after the layout is being sent, the second finds it on screen.
    private func shown() -> Bool {
        for (key, n) in unshown {
            guard n >= 1 else { unshown[key] = n + 1; continue }
            unshown[key] = nil
            if key == Self.all { changedAt = Date() } else { seen[key]?.since = Date() }
        }
        if unshown.isEmpty { frames = nil }
        return !unshown.isEmpty
    }
    /// Calls back every frame until told no.
    private final class Frames: NSObject {
        private let more: () -> Bool
        init(_ more: @escaping () -> Bool) {
            self.more = more
            super.init()
            CADisplayLink(target: self, selector: #selector(frame)).add(to: .main, forMode: .common)
        }
        @objc private func frame(_ link: CADisplayLink) { if !more() { link.invalidate() } }
    }

    /// Only by the view that is on screen now: the same question is drawn by another one once its message is finished.
    func forget(_ key: String, mark: DrawnMark? = nil) { if seen[key]?.mark === mark { seen[key] = nil } }

    /// `down`: when the finger that is answering came down; nil for VoiceOver, a keyboard or a switch, which have none.
    /// Whatever came or moved after that is younger still, so it is refused too.
    func takesAnswer(_ key: String, now: Date = Date(), down: Date? = FingerDown.answering) -> Bool {
        let yes = decides(key, now: now, down: down)
        #if DEBUG
        if yes, TapWatch.on || TapWatch.arrive != nil { TapWatch.shared.letThrough(key, down: down) }
        #endif
        return yes
    }
    private func decides(_ key: String, now: Date, down: Date?) -> Bool {
        guard !held, min(now, down ?? now).timeIntervalSince(arrivedAt) >= Self.rest else { return false }
        guard let s = seen[key] else { return true }
        if s.mark != nil, unshown[key] != nil || unshown[Self.all] != nil { return false }
        guard min(now, down ?? now).timeIntervalSince(max(s.since, changedAt, settledAt)) >= Self.rest else { return false }
        // Where the screen really has it. A chat that follows its end can be scrolled for SwiftUI and not on screen: a tap
        // on the card you see then goes to the one below it (2026-12-30).
        guard let mark = s.mark, let drawn = mark.top, let placed = mark.place, max(abs(drawn - s.top), abs(placed - s.top)) > 4 else { return true }
        settledAt = now
        settle?(placed - s.top)
        #if DEBUG
        TapWatch.shared.away += 1
        #endif
        return false
    }
    /// Puts the screen where SwiftUI has the page already, by so many points down.
    var settle: ((CGFloat) -> Void)?
    private var settledAt = Date.distantPast
}

extension EnvironmentValues {
    /// The chat's own, for the requests and questions in it.
    @Entry var answerRest: AnswerRest? = nil
}

/// What became of the answers given on a sheet whose cards come and go, by request: a card looked at again still says that
/// its answer failed, and takes no second one while the first is on its way.
@Observable @MainActor
final class AnswersUnderWay {
    var busy: Set<String> = []
    var problems: [String: String] = [:]
    /// The Mac no longer waited for it (its place in the chat).
    var refused: [String: Int] = [:]
    /// A card is under a finger: what went wrong is said once it stands.
    var moving = false
}
extension EnvironmentValues {
    /// nil where a card stays as long as its answer takes: it keeps these itself.
    @Entry var answersUnderWay: AnswersUnderWay? = nil
}

/// Knows when each finger came down, for `AnswerRest`. It only listens: it never recognizes anything, holds no touch
/// back and stops no other gesture. One per window (`Watch`, at the root of the app).
final class FingerDown: UIGestureRecognizer {
    private struct Finger { weak var touch: UITouch?; let down: Date }
    private static var fingers: [Finger] = []
    private static var lifted: (down: Date, at: Date)?

    /// When the finger came down that is lifting now, or has just lifted. A button may hear of the lift before this does.
    static var answering: Date? {
        fingers.removeAll { $0.touch == nil || $0.touch?.phase == .cancelled }
        if let down = fingers.filter({ $0.touch?.phase == .ended }).map(\.down).min() { return down }
        if let lifted, Date().timeIntervalSince(lifted.at) < 1 { return lifted.down }
        return fingers.map(\.down).min()
    }

    static func watch(_ window: UIWindow) {
        guard window.gestureRecognizers?.contains(where: { $0 is FingerDown }) != true else { return }
        let g = FingerDown(target: nil, action: nil)
        g.cancelsTouchesInView = false
        g.delaysTouchesBegan = false
        g.delaysTouchesEnded = false
        window.addGestureRecognizer(g)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // The touch's own time, not when this heard of it: a busy app hears late.
        for t in touches { Self.fingers.append(Finger(touch: t, down: Date(timeIntervalSinceNow: t.timestamp - ProcessInfo.processInfo.systemUptime))) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let up = Self.fingers.filter { f in touches.contains { $0 === f.touch } }
        if let down = up.map(\.down).min() { Self.lifted = (down, Date()) }
        leave(touches)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches) }
    private func leave(_ touches: Set<UITouch>) {
        Self.fingers.removeAll { f in f.touch == nil || touches.contains { $0 === f.touch } }
        if Self.fingers.isEmpty { state = .failed }
    }

    struct Watch: UIViewRepresentable {
        func makeUIView(context: Context) -> Spot { Spot() }
        func updateUIView(_ view: Spot, context: Context) {}
        final class Spot: UIView {
            override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; isAccessibilityElement = false }
            required init?(coder: NSCoder) { nil }
            override func didMoveToWindow() { super.didMoveToWindow(); if let window { FingerDown.watch(window) } }
        }
    }
}

/// An empty view behind a card, to ask the screen itself where the card is.
@MainActor
final class DrawnMark {
    private weak var view: UIView?
    /// As drawn at this moment, a glide halfway included.
    var top: CGFloat? {
        guard let view, let window = view.window, let l = view.layer.presentation(), let root = window.layer.presentation() else { return nil }
        return l.convert(l.bounds, to: root).minY
    }
    var place: CGFloat? { view.flatMap { v in v.window.map { v.convert(v.bounds, to: $0).minY } } }

    struct Spot: UIViewRepresentable {
        let mark: DrawnMark
        func makeUIView(context: Context) -> UIView { FingerDown.Watch.Spot() }
        func updateUIView(_ view: UIView, context: Context) { mark.view = view }
    }
}

/// Tells `AnswerRest` where a card with a request is. A card without one is not followed.
struct AnswerPlace: ViewModifier {
    let rest: AnswerRest?
    let key: String
    let request: String?
    @State private var mark = DrawnMark()
    private struct Place: Equatable { var request: String?; var top: CGFloat = 0; var bottom: CGFloat = 0 }
    func body(content: Content) -> some View {
        let request = rest == nil ? nil : request
        content
            .onGeometryChange(for: Place.self) { proxy in
                guard request != nil else { return Place() }
                let f = proxy.frame(in: .global)
                return Place(request: request, top: f.minY, bottom: f.maxY)
            } action: { rest?.saw(key, request: $0.request, top: $0.top, bottom: $0.bottom, mark: mark) }
            .background { if request != nil { DrawnMark.Spot(mark: mark) } }
            .onDisappear { rest?.forget(key, mark: mark) }
    }
}

/// No motion at all in a list while a card in it waits for an answer, nor in the change that ends that:
/// what is drawn is then always where it can be tapped.
struct StandsWhileAsking: ViewModifier {
    private final class Memory { var asking = false }
    let asking: Bool
    @State private var memory = Memory()
    func body(content: Content) -> some View {
        let stands = asking || memory.asking
        content
            .transaction { if stands { $0.animation = nil; $0.disablesAnimations = true } }
            .onChange(of: asking, initial: true) { _, now in memory.asking = now }
    }
}

extension WireConductorSession {
    /// Which request the card shows, nil when it shows none.
    var requestKey: String? {
        if let a = approval { return a.requestId }
        return ask?.choices.map { "\($0.question):\($0.options.count)" }
    }
}

/// "careful · force push": why a request deserves a careful look, as on the Mac's cards.
struct CarefulTag: View {
    let risk: String
    var body: some View {
        Text("careful · \(risk)").superFont(12, weight: .semibold).foregroundStyle(Theme.danger)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.danger.opacity(0.12), in: Capsule())
            .accessibilityLabel("Careful: \(risk)")
            .accessibilityIdentifier("approval-risk")
    }
}
