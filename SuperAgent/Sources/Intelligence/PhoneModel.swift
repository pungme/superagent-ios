import Foundation
import FoundationModels

/// Apple's own language models on the phone (the Mac's twin is native/fm.swift there).
///
/// - Private Cloud Compute (`PrivateCloudComputeLanguageModel`, iOS 27+): 32K context, a daily
///   per-person quota, no API cost. Needs the managed entitlement
///   `com.apple.developer.private-cloud-compute` on the App ID (App Store Small Business Program,
///   requested by the account holder at developer.apple.com/contact/request/private-cloud-compute/).
///   Until Apple assigns it, every PCC request fails and is not tried again this launch.
/// - On-device (`SystemLanguageModel`, iOS 26+): offline, unlimited, 4-8K context.
///
/// Rules (Apple's "Adding server-side intelligence with Private Cloud Compute"): check availability
/// and the quota before a PCC request, and retry on-device when it fails. Every answer is nil when
/// no model can answer; callers keep their old path.
@MainActor
final class PhoneModel {
    static let shared = PhoneModel()

    enum Route: String, Sendable { case pcc, onDevice = "on-device" }

    struct Answer: Sendable {
        var text: String
        var route: Route
        /// Why PCC did not answer when it was wanted ("quota", "deviceNotEligible", "refused: …").
        var fallback: String?
    }

    /// PCC refused this build (no entitlement yet) or this device: on-device only until relaunch.
    private(set) var pccRefused: String?

    var onDeviceAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// The build carries the PCC entitlement. Touching `PrivateCloudComputeLanguageModel` without it
    /// is a fatal error on iOS ("Missing entitlement: com.apple.developer.private-cloud-compute",
    /// seen in the simulator 2026-12-17), so nothing below runs unless Info.plist says so:
    /// `SAPrivateCloudCompute` = YES, from the build setting SA_PRIVATE_CLOUD_COMPUTE (project.yml),
    /// switched on in the same change that adds the entitlement once Apple assigns it.
    nonisolated static var entitled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SAPrivateCloudCompute") as? String)?.uppercased() == "YES"
    }

    /// "available", or why PCC cannot take a request now.
    var pccState: String {
        guard Self.entitled else { return "notEntitled" }
        if let pccRefused { return "refused: " + pccRefused }
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let m = PrivateCloudComputeLanguageModel()
            switch m.availability {
            case .available: break
            case .unavailable(.deviceNotEligible): return "deviceNotEligible"
            case .unavailable(.systemNotReady): return "systemNotReady"
            case .unavailable: return "unavailable"
            }
            return m.quotaUsage.isLimitReached ? "quota" : "available"
        }
        #endif
        return "osTooOld"
    }

    /// One answer. `pccOnly`: PCC or nothing (the caller has a better fallback than on-device).
    func respond(_ prompt: String, instructions: String, preferPCC: Bool, pccOnly: Bool = false,
                 maxTokens: Int? = nil, timeout: Duration = .seconds(3)) async -> Answer? {
        var fallback: String?
        if preferPCC || pccOnly {
            let state = pccState
            if state == "available" {
                switch await Self.run(prompt, instructions: instructions, pcc: true, maxTokens: maxTokens, timeout: timeout) {
                case let .success(text): return Answer(text: text, route: .pcc)
                case let .failure(why):
                    fallback = why.reason
                    if why.permanent { pccRefused = why.reason }
                }
            } else {
                fallback = state
            }
            if pccOnly { return nil }
        }
        guard onDeviceAvailable else { return nil }
        guard case let .success(text) = await Self.run(prompt, instructions: instructions, pcc: false,
                                                        maxTokens: maxTokens, timeout: timeout) else { return nil }
        return Answer(text: text, route: .onDevice, fallback: fallback)
    }

    struct Failure: Error, Sendable {
        var reason: String
        /// Not about load or the network: do not ask PCC again this launch.
        var permanent: Bool
    }

    private nonisolated static func run(_ prompt: String, instructions: String, pcc: Bool,
                                        maxTokens: Int?, timeout: Duration) async -> Result<String, Failure> {
        await withTaskGroup(of: Result<String, Failure>?.self) { group in
            group.addTask {
                do {
                    let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: maxTokens)
                    let session: LanguageModelSession
                    #if compiler(>=6.4)
                    if pcc, entitled, #available(iOS 27.0, *) {
                        session = LanguageModelSession(model: PrivateCloudComputeLanguageModel(), instructions: instructions)
                    } else {
                        session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
                    }
                    #else
                    session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
                    #endif
                    let r = try await session.respond(to: prompt, options: options)
                    return .success(r.content)
                } catch {
                    return .failure(failure(error))
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return .failure(Failure(reason: "timeout", permanent: false))
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .failure(Failure(reason: "cancelled", permanent: false))
        }
    }

    private nonisolated static func failure(_ error: Error) -> Failure {
        #if compiler(>=6.4)
        if entitled, #available(iOS 27.0, *), let e = error as? PrivateCloudComputeLanguageModel.Error {
            switch e {
            case .quotaLimitReached: return Failure(reason: "quota", permanent: false)
            case .networkFailure: return Failure(reason: "network", permanent: false)
            case .serviceUnavailable: return Failure(reason: "serviceUnavailable", permanent: false)
            @unknown default: return Failure(reason: "other", permanent: true)
            }
        }
        #endif
        if let g = error as? LanguageModelSession.GenerationError {
            switch g {
            case .rateLimited: return Failure(reason: "rateLimited", permanent: false)
            case .exceededContextWindowSize: return Failure(reason: "context", permanent: false)
            default: return Failure(reason: "generation", permanent: false)
            }
        }
        // What an app without the entitlement gets (FoundationModels.LanguageModelError -1,
        // ModelManagerError 1046 underneath, measured on macOS 27.2): permanent for this launch.
        return Failure(reason: "refused (\((error as NSError).domain) \((error as NSError).code))", permanent: true)
    }
}
