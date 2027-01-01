import AVFoundation
import Foundation
import Observation
import Speech

/// Dictation, Wispr Flow-style, the same flow as the Mac's (src/renderer/src/lib/dictation.ts
/// there): hold or tap the mic and speak, the words show as you say them, the moment you stop
/// they are all there, and about a second later a cleaned version replaces them (no "um", your
/// corrections applied, punctuation, lists, your project and agent names spelled right) with an
/// Undo back to the words as heard.
///
/// The engine is Apple's on-device SpeechTranscriber (iOS 26): the audio never leaves the phone.
/// Where it cannot run (a language it has no model for) the older SFSpeechRecognizer takes over.
/// The cleanup: Apple's Private Cloud Compute on the phone when this build may use it, else the
/// Mac's (Connection.dictationCleanup), else Apple's on-device model. To the Mac it sends the TEXT (never the
/// audio) to the Mac it is paired with (`dictation.cleanup`), which tidies it with Claude Haiku;
/// `cleaner` is that call, set by the chat. No Mac, an older Mac, or no answer in 5 s: the words
/// stay as heard.
@MainActor
@Observable
final class Dictation {
    private(set) var listening = false
    /// The words are with the Mac to be tidied. Tapping the mic then, or sending, takes them as heard.
    private(set) var polishing = false
    /// The first time, the system downloads the speech model for the language.
    private(set) var preparing = false
    /// What was said, so far or in the end (the cleaned text when there is one).
    private(set) var transcript = ""
    private(set) var error: String?
    /// The cue that just played, for ~0.45 s, so the mic can show a ring at the same moment.
    private(set) var cue: DictationCue?
    /// Every cue of this run, for tests and the accessibility value.
    private(set) var cueLog: [DictationCue] = []
    /// The cleaned text and the words as heard, until the next dictation or a send.
    private(set) var undo: Undo?
    struct Undo: Equatable { var raw: String; var text: String }

    /// Tidies what was heard, or nil when it cannot. Set by the chat (it knows the Mac and the names).
    @ObservationIgnored var cleaner: (@MainActor (String) async -> String?)?

    private let engine = AVAudioEngine()
    @ObservationIgnored private var run: SpeechRun?
    @ObservationIgnored private var feedTask: Task<Void, Never>?
    /// The scripted words of a UI test run (see `testWords`).
    @ObservationIgnored private var scripted: String?
    @ObservationIgnored private var skipNow: (() -> Void)?
    // The older engine, when SpeechTranscriber cannot run.
    private var recognizer: SFSpeechRecognizer? = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var usingLegacy = false

    var available: Bool { SpeechTranscriber.isAvailable || (recognizer?.isAvailable ?? false) }

    /// UI tests (Debug builds): a recording fed in at speaking pace instead of the microphone.
    nonisolated static var testFile: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["DICTATION_TEST_FILE"].map { URL(fileURLWithPath: $0) }
        #else
        nil
        #endif
    }

    /// UI tests on a simulator, which has no speech model for SpeechTranscriber: what the engine
    /// "hears", revealed word by word while listening. The engine itself is checked on a Mac
    /// (superagent-desktop/app/scripts/dictation-bench/speechrun-check.swift), against real recordings.
    nonisolated static var testWords: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["DICTATION_TEST_WORDS"]
        #else
        nil
        #endif
    }

    // MARK: Start

    func start() async {
        guard !listening, !polishing, !preparing else { return }
        error = nil
        transcript = ""
        undo = nil
        cueLog = []
        let fromFile = Self.testFile != nil
        if let words = Self.testWords {
            startScripted(words)
            return
        }
        if !fromFile {
            guard await AVAudioApplication.requestRecordPermission() else {
                fail("Dictation isn't available. Check microphone permission in Settings.")
                return
            }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // playAndRecord, not record: the start and stop cues are system sounds, which a
            // record-only session mutes.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            if SpeechTranscriber.isAvailable, await startTranscriber(fromFile: fromFile) { return }
            try await startLegacy(fromFile: fromFile)
        } catch {
            fail("Couldn't start the microphone: \(error.localizedDescription)")
            stopCapture()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func startScripted(_ words: String) {
        scripted = words
        usingLegacy = false
        listening = true
        fire(.start)
        let all = words.split(separator: " ").map(String.init)
        feedTask = Task { @MainActor [weak self] in
            var shown: [String] = []
            for w in all {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let self, self.listening else { return }
                shown.append(w)
                self.transcript = shown.joined(separator: " ")
            }
        }
    }

    /// SpeechTranscriber. False when it cannot be used here (the caller falls back).
    private func startTranscriber(fromFile: Bool) async -> Bool {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        guard let locale else { return false }
        preparing = true
        defer { preparing = false }
        guard let made = try? await SpeechRun.make(locale: locale, onText: { [weak self] text in
            Task { @MainActor in
                guard let self, self.listening else { return }
                self.transcript = text
            }
        }) else { return false }
        run = made
        do {
            try beginCapture(fromFile: fromFile, feeder: made.feeder)
        } catch {
            await made.cancel()
            run = nil
            fail("Couldn't start the microphone: \(error.localizedDescription)")
            return true
        }
        usingLegacy = false
        listening = true
        fire(.start)
        return true
    }

    /// Mic (or the test recording) into the feeder.
    private func beginCapture(fromFile: Bool, feeder: SpeechRun.Feeder) throws {
        if let file = Self.testFile, fromFile {
            feedTask = Task.detached { await Self.play(file: file, into: feeder) }
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // A device with no usable input reports a zero format, and installTap raises an
        // Objective-C exception on one, which no Swift catch will save us from.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Dictation", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone is available on this device."])
        }
        // Removing first: a start that failed after installing would otherwise leave a tap
        // behind, and a second tap on the same bus is another uncatchable exception.
        input.removeTap(onBus: 0)
        Self.installTap(on: input, format: format, into: feeder)
        engine.prepare()
        try engine.start()
    }

    // MARK: Stop

    func stop() {
        guard listening else { return }
        listening = false
        stopCapture()
        fire(.stop)
        let legacy = usingLegacy
        let current = run
        let script = scripted
        run = nil
        scripted = nil
        Task {
            var raw = ""
            if let script {
                polishing = true
                raw = script
            } else if legacy {
                request?.endAudio()
                task?.cancel()
                task = nil
                request = nil
                raw = transcript
            } else if let current {
                polishing = true
                raw = await current.finish()
            }
            await settle(raw: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Take the words as heard now, without waiting for the Mac.
    func skipPolish() { skipNow?() }

    /// The last cleanup was taken or undone: the line goes.
    func clearUndo() { undo = nil }

    /// The raw words are in; tidy them (if the chat can) and finish.
    private func settle(raw: String) async {
        defer {
            polishing = false
            skipNow = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        guard !raw.isEmpty else { transcript = ""; return }
        transcript = raw
        guard cleaner != nil else { return }
        polishing = true
        if let tidy = await tidied(raw), !tidy.isEmpty, tidy != raw {
            transcript = tidy
            undo = Undo(raw: raw, text: tidy)
        }
    }

    @MainActor private final class Once { var done = false }

    /// The cleaner's answer, or nil after 5 s or when skipped. Whichever comes first.
    private func tidied(_ raw: String) async -> String? {
        guard let cleaner else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let once = Once()
            let end: (String?) -> Void = { v in
                guard !once.done else { return }
                once.done = true
                c.resume(returning: v)
            }
            skipNow = { end(nil) }
            Task { @MainActor in end(await cleaner(raw)) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                end(nil)
            }
        }
    }

    // MARK: Cues

    private func fire(_ c: DictationCue) {
        cue = c
        cueLog.append(c)
        DictationCues.play(c)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if cue == c { cue = nil }
        }
    }

    private func fail(_ message: String) {
        error = message
        fire(.error)
    }

    private func stopCapture() {
        feedTask?.cancel()
        feedTask = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    // MARK: Taps and files

    /// Built OUTSIDE the actor on purpose.
    ///
    /// A closure written inside a `@MainActor` type inherits that isolation, and the concurrency
    /// runtime checks it when the closure runs. Audio taps run on AVFAudio's realtime queue, so
    /// the check fails and traps the process: the microphone crashed the app as soon as the first
    /// buffer arrived. Made here, it carries no isolation.
    private nonisolated static func installTap(on input: AVAudioInputNode, format: AVAudioFormat, into feeder: SpeechRun.Feeder) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            feeder.feed(buffer)
        }
    }

    /// A recording as if it were being spoken: 100 ms at a time.
    private nonisolated static func play(file: URL, into feeder: SpeechRun.Feeder) async {
        guard let f = try? AVAudioFile(forReading: file) else { return }
        let chunk = AVAudioFrameCount(f.processingFormat.sampleRate / 10)
        while !Task.isCancelled, f.framePosition < f.length,
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) {
            guard (try? f.read(into: buf)) != nil, buf.frameLength > 0 else { break }
            feeder.feed(buf)
            try? await Task.sleep(for: .milliseconds(100))
        }
        // A real microphone goes on hearing silence after the words; the analyzer wants some
        // before it calls the last of them final.
        if let silence = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) {
            silence.frameLength = chunk
            for _ in 0..<5 where !Task.isCancelled { feeder.feed(silence); try? await Task.sleep(for: .milliseconds(100)) }
        }
    }

    // MARK: The older engine

    private func startLegacy(fromFile: Bool) async throws {
        guard await Self.speechAuthorized(), let recognizer, recognizer.isAvailable else {
            fail("Dictation isn't available. Check microphone and speech permissions in Settings.")
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("No microphone is available on this device.")
            return
        }
        input.removeTap(onBus: 0)
        Self.installLegacyTap(on: input, format: format, into: req)
        engine.prepare()
        try engine.start()
        usingLegacy = true
        listening = true
        fire(.start)
        task = Self.recognize(recognizer, req) { [weak self] text, finished in
            Task { @MainActor in
                guard let self else { return }
                if let text, self.listening { self.transcript = text }
                if finished, self.listening { self.stop() }
            }
        }
    }

    private nonisolated static func installLegacyTap(on input: AVAudioInputNode, format: AVAudioFormat, into request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated static func recognize(
        _ recognizer: SFSpeechRecognizer,
        _ request: SFSpeechAudioBufferRecognitionRequest,
        update: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(result?.bestTranscription.formattedString, error != nil || (result?.isFinal ?? false))
        }
    }

    /// Off the main actor on purpose. `requestAuthorization` answers on TCC's own queue, and a
    /// @MainActor-isolated completion there trips the concurrency runtime's executor check.
    private nonisolated static func speechAuthorized() async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }
}
