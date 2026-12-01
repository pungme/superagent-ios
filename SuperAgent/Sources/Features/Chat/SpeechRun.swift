import AVFoundation
import Foundation
import Speech

/// One SpeechTranscriber run: audio in through `feeder`, the words so far out through `onText`.
/// Nothing here is main-actor: audio arrives on a realtime queue and results on the analyzer's.
final class SpeechRun: @unchecked Sendable {
    /// Audio in, converted to what the analyzer wants.
    final class Feeder: @unchecked Sendable {
        private let target: AVAudioFormat
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private var converter: AVAudioConverter?
        private var converterFrom: AVAudioFormat?
        private let lock = NSLock()

        init(target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
            self.target = target
            self.continuation = continuation
        }

        func feed(_ buffer: AVAudioPCMBuffer) {
            if buffer.format == target {
                continuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            lock.lock(); defer { lock.unlock() }
            if converterFrom != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: target)
                converterFrom = buffer.format
            }
            guard let converter else { return }
            let ratio = target.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var given = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            if err == nil, out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
        }

        func finish() { continuation.finish() }
    }

    let feeder: Feeder
    private let analyzer: SpeechAnalyzer
    private var reader: Task<Void, Never>?
    private let state = NSLock()
    private var done = ""
    private var volatile = ""

    private init(feeder: Feeder, analyzer: SpeechAnalyzer) {
        self.feeder = feeder
        self.analyzer = analyzer
    }

    private var text: String { (done + volatile).replacingOccurrences(of: "  ", with: " ") }

    /// Installs the language's model if the system lacks it (once), then starts listening.
    static func make(locale: Locale, onText: @escaping @Sendable (String) -> Void) async throws -> SpeechRun {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await req.downloadAndInstall()
        }
        let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
            ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false)!
        let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let run = SpeechRun(feeder: Feeder(target: target, continuation: continuation), analyzer: analyzer)
        run.reader = Task {
            do {
                for try await r in transcriber.results {
                    let piece = String(r.text.characters)
                    let now: String = run.state.withLock {
                        if r.isFinal { run.done += piece; run.volatile = "" } else { run.volatile = piece }
                        return run.text
                    }
                    onText(now.trimmingCharacters(in: .whitespaces))
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: input)
        return run
    }

    /// Everything heard, once the analyzer has settled the last words.
    func finish() async -> String {
        feeder.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await reader?.value
        return state.withLock { text }
    }

    func cancel() async {
        feeder.finish()
        await analyzer.cancelAndFinishNow()
        reader?.cancel()
    }
}
