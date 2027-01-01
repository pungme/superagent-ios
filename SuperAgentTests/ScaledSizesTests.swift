import SwiftUI
import Testing
import UIKit
@testable import SuperAgent

@MainActor
struct ScaledSizesTests {
    private func uikit(_ size: CGFloat, _ category: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection { $0.preferredContentSizeCategory = category }
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits)
    }

    @Test func asksUIKitOncePerSizeAndTypeSize() {
        var calls = 0
        let a = ScaledSizes.size(13.25, .large) { calls += 1; return 42 }
        let b = ScaledSizes.size(13.25, .large) { calls += 1; return 99 }
        let c = ScaledSizes.size(13.25, .xLarge) { calls += 1; return 50 }
        #expect(a == 42 && b == 42 && c == 50)
        #expect(calls == 2)
    }

    /// The numbers behind the change: a long chat lays out thousands of texts per pass.
    @Test func cachedLookupIsFarCheaperThanUIKit() {
        let n = 5000
        let t0 = ContinuousClock.now
        var sum: CGFloat = 0
        for _ in 0..<n { sum += uikit(17, .large) }
        let slow = ContinuousClock.now - t0
        let t1 = ContinuousClock.now
        for _ in 0..<n { sum += ScaledSizes.size(17.5, .large) { uikit(17, .large) } }
        let fast = ContinuousClock.now - t1
        print("ScaledSizes: uikit \(slow) vs cached \(fast) for \(n) lookups (\(sum))")
        #expect(fast < slow)
    }
}
