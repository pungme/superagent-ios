import SwiftUI

/// Answering an agent's permission from a Conductor card: the same rules as in the agent's own chat.
@MainActor
enum AgentApproval {
    /// Keys, logins and the key box are answered in the agent's chat, where the whole card is.
    nonisolated static func opensChat(_ a: WireConductorSession.Approval) -> Bool {
        a.openOnly == true || ["run_with_key", "sign_in", "ask_for_key"].contains { (a.toolName ?? "").hasSuffix("__\($0)") }
    }

    /// "Allow for this turn": only where the Mac's own card has it.
    nonisolated static func offersTurn(_ a: WireConductorSession.Approval) -> Bool {
        a.turnTrust == true && ApprovalCard.offersTurn(kind: "guardrail", toolName: a.toolName ?? "")
    }

    /// Send the answer, after Face ID where it takes one. What went wrong, or nil.
    static func answer(_ a: WireConductorSession.Approval, approve: Bool, turn: Bool = false, on connection: Connection) async -> String? {
        if approve, ApprovalCard.isMacOnly(a.toolName ?? "") {
            switch await FaceID.confirm(connection: connection, reason: "Let an agent use your Mac") {
            case .ok: connection.noteFaceIdChecked(a.requestId)
            case .cancelled: return nil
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
    }

    /// What the list holds changed while a finger moves it: a card may have come or changed place under cover of the scroll.
    func changed(now: Date = Date()) { if scrolling { changedAt = now } }

    /// Only by the view that is on screen now: the same question is drawn by another one once its message is finished.
    func forget(_ key: String, mark: DrawnMark? = nil) { if seen[key]?.mark === mark { seen[key] = nil } }

    func takesAnswer(_ key: String, now: Date = Date()) -> Bool {
        guard let s = seen[key] else { return true }
        guard now.timeIntervalSince(max(s.since, changedAt, settledAt)) >= Self.rest else { return false }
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
        func makeUIView(context: Context) -> UIView {
            let v = UIView()
            v.isUserInteractionEnabled = false
            v.isAccessibilityElement = false
            return v
        }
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
