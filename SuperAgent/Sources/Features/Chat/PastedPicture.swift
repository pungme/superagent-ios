import UIKit
import UniformTypeIdentifiers

/// The clipboard's picture, read without holding the screen.
///
/// `UIPasteboard.general.image` waits on the calling thread until the bytes are
/// here. They can be on another device (Universal Clipboard), or behind iOS's
/// own "Allow Paste" question, and the whole app stood still for two seconds or
/// more meanwhile. The clipboard's item provider hands the same picture over
/// when it has it.
enum PastedPicture {
    /// How long a picture may take before the paste is given up.
    static let patience: Duration = .seconds(30)

    /// The first picture among `providers`, ready to attach; nil when there is
    /// none, it cannot be read, or it did not come in time.
    @MainActor static func load(_ providers: [NSItemProvider], patience: Duration = patience) async -> Attachment? {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) })
        else { return nil }
        let data: Data? = await withCheckedContinuation { done in
            let once = Once(done)
            let progress = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                once.finish(data)
            }
            Task {
                try? await Task.sleep(for: patience)
                if once.finish(nil) { progress.cancel() }
            }
        }
        guard let data else { return nil }
        // Decoding and scaling a large picture is work too: not on the screen's thread.
        return await Task.detached(priority: .userInitiated) { Attachment(imageData: data) }.value
    }

    #if DEBUG
    /// `-slowPaste 15`: a made-up picture that takes fifteen seconds to come, as one on another device's clipboard can.
    /// With `-slowPasteFails YES` it does not come after that time.
    @MainActor static func slowForTesting(seconds: Double, fails: Bool = false) -> NSItemProvider {
        let side = CGRect(x: 0, y: 0, width: 300, height: 300)
        let data = UIGraphicsImageRenderer(bounds: side).pngData { c in UIColor.systemTeal.setFill(); c.fill(side) }
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { done in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done(fails ? nil : data, fails ? CocoaError(.fileReadUnknown) : nil) }
            return nil
        }
        return provider
    }
    #endif

    /// The picture or the end of patience, whichever is first: a continuation is answered once.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Data?, Never>?
        init(_ c: CheckedContinuation<Data?, Never>) { waiting = c }
        @discardableResult func finish(_ data: Data?) -> Bool {
            lock.lock()
            let c = waiting
            waiting = nil
            lock.unlock()
            c?.resume(returning: data)
            return c != nil
        }
    }
}
