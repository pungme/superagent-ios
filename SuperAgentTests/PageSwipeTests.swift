import Testing
import UIKit
@testable import SuperAgent

/// The swipe between two requests: how it goes, and that nothing is answered on the way.
@MainActor
struct PageSwipeTests {
    private func step(_ at: CGFloat, _ speed: CGFloat = 0, before: Bool = true, after: Bool = true) -> Int {
        PageSwipe.step(at, speed: speed, before: before, after: after)
    }

    @Test func pastHalfOrThrown() {
        #expect(step(0.6) == 1 && step(-0.6) == -1)
        #expect(step(0.4) == 0 && step(-0.4) == 0)
        #expect(step(0.1, 3) == 1 && step(-0.1, -3) == -1)
        #expect(step(0.7, -3) == 0, "thrown back to where it came from")
        #expect(step(0.1, -6) == 0, "never to the other side")
        #expect(step(0.9, 5, after: false) == 0 && step(-0.9, -5, before: false) == 0)
    }

    @Test func softAtTheEnds() {
        let s = PageSwipe()
        s.begin(before: false, after: true)
        s.drag(-0.5)
        #expect(s.at < 0 && s.at > -0.25, "it gives, less than the finger goes")
        s.drag(-50)
        #expect(s.at > -1)
        s.drag(50.5 + 0.3)
        #expect(abs(s.at - 0.3) < 0.0001, "and is back under the finger")
        s.drag(4)
        #expect(s.at == 1, "one at a time")
        #expect(abs(PageSwipe.pulled(PageSwipe.soft(0.4)) - 0.4) < 0.0001)
    }

    /// Locked from the finger taking hold until it stands, which is said once, after it is known who stands there.
    @Test func lockedUntilItStands() async throws {
        let s = PageSwipe()
        var said: [String] = []
        s.begin(before: true, after: true) { said.append("stands") }
        #expect(s.active)
        s.drag(0.6)
        s.release(speed: 0) { said.append("goes \($0)") }
        #expect(s.active && said == ["goes 1"])
        #expect(abs(s.at + 0.4) < 0.0001, "measured from the one it goes to, and drawn where it was")
        for _ in 0..<100 where s.active { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!s.active && s.at == 0 && said == ["goes 1", "stands"])
        s.release(speed: 9) { _ in said.append("again") }
        #expect(said.count == 2)
    }

    @Test func caughtOnItsWayItGoesOnFromThere() {
        let s = PageSwipe()
        s.begin(before: true, after: true)
        s.drag(0.6)
        s.release(speed: 0) { _ in }
        s.begin(before: true, after: true)
        #expect(s.active && abs(s.at + 0.4) < 0.0001)
        s.drag(-0.3)
        s.release(speed: 0) { #expect($0 == -1) }
    }

    @Test func reduceMotionSlidesNothing() {
        let s = PageSwipe()
        s.still = true
        var said: [Int] = [], stood = 0
        s.begin(before: true, after: true) { stood += 1 }
        s.drag(0.7)
        #expect(s.at == 0 && s.active)
        s.release(speed: 0) { said.append($0) }
        #expect(said == [1] && stood == 1 && s.at == 0 && !s.active)
    }

    @Test func settlesWithoutSwinging() {
        var last: CGFloat = -0.5
        for i in 1...60 {
            let x = PageSwipe.settling(from: -0.5, speed: 0, t: CGFloat(i) / 60)
            #expect(x >= last && x <= 0)
            last = x
        }
        #expect(abs(last) < 0.001)
    }

    /// The pause after a swipe counts from when the card stands, however long ago it was first drawn beside the other.
    @Test func noAnswerOnTheWayNorJustAfter() {
        let rest = AnswerRest(), t = Date()
        func at(_ s: Double) -> Date { t.addingTimeInterval(s) }
        rest.saw("b", request: "2", top: 100, bottom: 200, now: at(0))
        rest.held = true
        #expect(!rest.takesAnswer("b", now: at(5), down: nil), "held: not by VoiceOver either")
        #expect(!rest.takesAnswer("a card never seen", now: at(5), down: nil))
        rest.scrolling = true
        rest.arrived(now: at(6))
        rest.held = false
        #expect(!rest.scrolling, "the page that scrolled may be gone without a word")
        #expect(!rest.takesAnswer("b", now: at(6.3), down: nil))
        #expect(!rest.takesAnswer("b", now: at(9), down: at(6.2)), "the finger came down too soon, however long it rests")
        #expect(!rest.takesAnswer("a card never seen", now: at(6.3), down: nil))
    }

    @Test func lettersStillComeInWhileItMoves() {
        let was = AskDraft(writing: true, own: "After", picked: ["Date"])
        let new = AskDraft(writing: false, own: "After l", picked: ["Date", "Amount"])
        #expect(was.taking(new, held: true) == AskDraft(writing: true, own: "After l", picked: ["Date"]))
        #expect(was.taking(new, held: false) == new)
    }

    /// What scrolls sideways itself keeps its own; words being typed too.
    @Test func whatGoesSidewaysItselfKeepsIt() {
        let card = UIView(frame: .init(x: 0, y: 0, width: 300, height: 600))
        let page = UIScrollView(frame: card.bounds)
        page.contentSize = .init(width: 300, height: 2000)
        let code = UIScrollView(frame: .init(x: 0, y: 100, width: 300, height: 100))
        code.contentSize = .init(width: 900, height: 100)
        let words = UIView(frame: .init(x: 0, y: 0, width: 900, height: 100))
        code.addSubview(words); page.addSubview(code); card.addSubview(page)
        #expect(SidewaysPan.Coordinator.isFree(.init(x: 50, y: 50), in: card))
        #expect(!SidewaysPan.Coordinator.isFree(.init(x: 50, y: 150), in: card))
        code.contentSize.width = 300
        #expect(SidewaysPan.Coordinator.isFree(.init(x: 50, y: 150), in: card))
    }
}
