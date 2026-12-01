import AudioToolbox
import Foundation
import UIKit

/// The small sounds dictation makes, the same ones the Mac makes (lib/dictation-sounds.ts
/// there): a soft rising pair of notes when listening starts, the same pair falling when it
/// stops, one low muted note when it could not. Generated here as sine waves with a soft
/// attack and tail, so there is no sound file to license, and quiet (about -26 dB).
///
/// They go out as system sounds, which means they follow the phone's own rules: silent with
/// the ring/silent switch down. A light haptic goes with each (the phone is often in a hand
/// that cannot hear it), and the mic button shows a ring at the same moment either way, so a
/// muted, haptics-off phone still sees it. "Dictation sounds" in Settings turns the sound and
/// the haptic off (`DictationCues.key`).
enum DictationCue: String, Sendable {
    case start, stop, error
}

enum DictationCues {
    static let key = "dictation.sounds"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    struct Note: Equatable { var hz: Double; var at: Double; var dur: Double }

    /// Each cue's notes (frequency, start, length in seconds); the Mac's table.
    static let notes: [DictationCue: [Note]] = [
        .start: [Note(hz: 784, at: 0, dur: 0.07), Note(hz: 1175, at: 0.06, dur: 0.11)],
        .stop: [Note(hz: 1175, at: 0, dur: 0.07), Note(hz: 784, at: 0.06, dur: 0.11)],
        .error: [Note(hz: 330, at: 0, dur: 0.12)],
    ]
    /// How loud each note peaks, 0...1. Soft; the error note softer still.
    static let peak: [DictationCue: Double] = [.start: 0.05, .stop: 0.045, .error: 0.035]

    static let sampleRate = 44_100

    /// A cue as a 16-bit mono WAV file in memory.
    static func wav(_ cue: DictationCue) -> Data {
        let notes = notes[cue] ?? []
        let total = (notes.map { $0.at + $0.dur }.max() ?? 0) + 0.03
        let count = Int(total * Double(sampleRate))
        var samples = [Int16](repeating: 0, count: count)
        let level = peak[cue] ?? 0.04
        for n in notes {
            let from = Int(n.at * Double(sampleRate))
            let len = Int(n.dur * Double(sampleRate))
            let attack = max(1, Int(0.012 * Double(sampleRate)))
            for i in 0..<len where from + i < count {
                // A soft attack, then an exponential tail: a tap, not a beep.
                let env = i < attack ? Double(i) / Double(attack) : pow(0.0001, Double(i - attack) / Double(max(1, len - attack)))
                let v = sin(2 * .pi * n.hz * Double(i) / Double(sampleRate)) * level * env
                samples[from + i] = Int16(max(-1, min(1, v + Double(samples[from + i]) / 32767)) * 32767)
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + count * 2))
        d.append(contentsOf: Array("WAVE".utf8)); d.append(contentsOf: Array("fmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(count * 2))
        for s in samples { u16(UInt16(bitPattern: s)) }
        return d
    }

    @MainActor private static var ids: [DictationCue: SystemSoundID] = [:]

    @MainActor private static func soundID(_ cue: DictationCue) -> SystemSoundID? {
        if let id = ids[cue] { return id }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(cue.rawValue).wav")
        do { try wav(cue).write(to: url, options: .atomic) } catch { return nil }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return nil }
        ids[cue] = id
        return id
    }

    /// Play a cue (sound and haptic) unless they are off in Settings. The ring on the mic button
    /// is the caller's, and shows regardless.
    @MainActor static func play(_ cue: DictationCue) {
        guard enabled else { return }
        if let id = soundID(cue) { AudioServicesPlaySystemSound(id) }
        switch cue {
        case .start: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
        case .stop: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}
