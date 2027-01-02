import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import SuperAgent

/// A picture that takes its time to reach the clipboard must not hold the screen's thread.
@MainActor struct PastedPictureTests {
    private func png(_ side: CGFloat = 40) -> Data {
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
    private func provider(_ data: Data?, after seconds: Double) -> NSItemProvider {
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { done in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                done(data, data == nil ? CocoaError(.fileReadUnknown) : nil)
            }
            return nil
        }
        return p
    }

    @Test func aSlowPictureLeavesTheMainThreadFree() async {
        let slow = provider(png(), after: 1.5)
        let clock = ContinuousClock()
        var last = clock.now
        var worst: Duration = .zero
        var beats = 0
        let pulse = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                worst = max(worst, clock.now - last); last = clock.now; beats += 1
            }
        }
        let started = clock.now
        let picture = await PastedPicture.load([slow])
        pulse.cancel()
        #expect(picture != nil)
        #expect(clock.now - started >= .seconds(1.4))
        #expect(beats > 5)
        #expect(worst < .seconds(0.75), "the main thread stood still for \(worst)")
    }

    @Test func aPictureThatNeverComesIsGivenUp() async {
        #expect(await PastedPicture.load([provider(png(), after: 20)], patience: .milliseconds(200)) == nil)
    }

    @Test func wordsOrAnUnreadablePictureAttachNothing() async {
        #expect(await PastedPicture.load([NSItemProvider(object: "words" as NSString)]) == nil)
        #expect(await PastedPicture.load([provider(nil, after: 0)]) == nil)
        #expect(await PastedPicture.load([]) == nil)
    }

    @Test func aLargePictureIsScaledAsBefore() async throws {
        let a = try #require(await PastedPicture.load([provider(png(2400), after: 0)]))
        #expect(max(a.thumbnail.size.width, a.thumbnail.size.height) == 320)
    }
}
