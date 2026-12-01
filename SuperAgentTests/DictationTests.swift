import AVFoundation
import Foundation
import Testing
@testable import SuperAgent

/// Dictation's pure parts: the cue tones, the vocabulary and chat context the Mac's cleanup is
/// given, how dictated words join what was typed, and the stand-in Mac's tidy. (The engine, the
/// cues on screen and the cleanup round trip are DictationUITests.)
struct DictationTests {
    // MARK: Cues

    @Test func everyCueIsAShortQuietValidWave() throws {
        for cue in [DictationCue.start, .stop, .error] {
            let data = DictationCues.wav(cue)
            #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
            #expect(String(decoding: data[8..<12], as: UTF8.self) == "WAVE")
            let samples = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            let seconds = Double(samples.count) / Double(DictationCues.sampleRate)
            #expect(seconds > 0.1 && seconds < 0.3, "\(cue) lasts \(seconds) s")
            let peak = Double(samples.map { abs(Int($0)) }.max() ?? 0) / 32767
            // Quiet: under -24 dB full scale, and not silence.
            #expect(peak > 0.01 && peak < 0.07, "\(cue) peaks at \(peak)")
        }
    }

    @Test func startRisesStopFallsErrorIsOneLowNote() {
        let start = DictationCues.notes[.start]!, stop = DictationCues.notes[.stop]!
        #expect(start[1].hz > start[0].hz)
        #expect(stop[1].hz < stop[0].hz)
        #expect(DictationCues.notes[.error]!.count == 1 && DictationCues.notes[.error]![0].hz < 500)
    }

    @Test func theCueHasTheRightPitch() throws {
        // Zero crossings of the first note of "start" (784 Hz) over its first 60 ms, before the second begins.
        let data = DictationCues.wav(.start)
        let all = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let n = Int(0.055 * Double(DictationCues.sampleRate))
        var crossings = 0
        for i in 1..<n where (all[i - 1] < 0) != (all[i] < 0) { crossings += 1 }
        let hz = Double(crossings) / 2 / 0.055
        #expect(abs(hz - 784) < 60, "measured \(hz) Hz")
    }

    // MARK: Vocabulary and context

    @Test func vocabularyNamesProjectsAndAgentsOnce() {
        let w = DictationWords.vocabulary(
            projects: ["WePush", "superagent"],
            chats: [("Rebase the payment flow", 207), ("  Keyboard   shortcuts ", 216), (nil, nil), ("TestFlight", nil)])
        #expect(w.contains("WePush"))
        #expect(w.contains("#207 Rebase the payment flow"))
        #expect(w.contains("#216 Keyboard shortcuts"))
        #expect(w.filter { $0.lowercased() == "superagent" }.count == 1)
        #expect(w.filter { $0 == "TestFlight" }.count == 1)
    }

    @Test func vocabularyStaysWithinItsCapOnARealSizedStore() {
        let chats: [(title: String?, ticket: Int?)] = (0..<400).map { ("Agent work \($0)", 100 + $0) }
        #expect(DictationWords.vocabulary(projects: ["p"], chats: chats).count == 120)
    }

    @Test func contextIsTheLastFourMessagesCut() {
        let msgs: [(fromPerson: Bool, text: String)] = (1...6).map { ($0 % 2 == 1, "message \($0) " + String(repeating: "x", count: 600)) }
        let lines = DictationWords.context(msgs).split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        #expect(lines[0].hasPrefix("Person: message 3"))
        #expect(lines[3].hasPrefix("Agent: message 6"))
        #expect(lines.allSatisfy { $0.count <= 410 })
    }

    // MARK: Joining

    @Test func dictatedWordsGoAfterWhatWasTyped() {
        #expect(DictationWords.joined(base: "", dictated: "hello there") == "hello there")
        #expect(DictationWords.joined(base: "Hi,", dictated: " hello there ") == "Hi, hello there")
        #expect(DictationWords.joined(base: "Hi, ", dictated: "hello") == "Hi, hello")
        #expect(DictationWords.joined(base: "keep this", dictated: "") == "keep this")
    }

    // MARK: The stand-in Mac

    @Test func theStandInMacTidiesFillersAndPunctuation() {
        #expect(Connection.harnessTidy("um open the settings uh please") == "Open the settings please.")
        #expect(Connection.harnessTidy("Already fine.") == nil)
        #expect(Connection.harnessTidy("um uh") == nil)
    }
}
