import CryptoKit
import Foundation
import StoreKit
import SwiftUI
import os

private let plusLog = Logger(subsystem: "dev.pungme.superagent.ios", category: "plus")

/// Superagent Plus on iOS: one auto-renewable subscription, bought with StoreKit 2.
///
/// The purchase is tagged with a machine-bound appAccountToken so the verifier
/// can grant the relay allowance to the right Mac. Purchases require both a
/// configured verifier and a product returned by StoreKit.
enum PlusConfig {
    /// The monthly subscription registered in App Store Connect.
    nonisolated(unsafe) static var productId = "dev.pungme.superagent.plus.monthly"
    /// Where the Plus verifier runs. Read from Info.plist (`PlusVerifierURL`, set in project.yml);
    /// An empty or invalid URL keeps buying off.
    nonisolated(unsafe) static var verifierURL: URL? = url(fromInfo: Bundle.main.object(forInfoDictionaryKey: "PlusVerifierURL") as? String)

    static func url(fromInfo raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty,
              let url = URL(string: raw), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
    /// Both set: Plus can be bought. Until then the sheet says so honestly and nothing can be purchased.
    static var isAvailable: Bool { !productId.isEmpty && verifierURL != nil }
}

enum PlusToken {
    /// Must match `appAccountTokenFor` in superagent-relay/src/plus/apple.ts.
    static func forMachine(_ machineId: String) -> UUID {
        var h = Array(SHA256.hash(data: Data("superagent-plus:\(machineId)".utf8)))
        h[6] = (h[6] & 0x0f) | 0x40
        h[8] = (h[8] & 0x3f) | 0x80
        let t: uuid_t = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15])
        return UUID(uuid: t)
    }
}

@MainActor
@Observable
final class PlusStore {
    enum State: Equatable { case idle, purchasing, verifying, failed(String) }
    private(set) var state: State = .idle
    private(set) var product: Product?
    private(set) var loading = false
    /// The App Store's answer for this Mac: does this Apple Account pay for Plus for it? `nil` until asked.
    private(set) var storeHasPlus: Bool?
    /// A purchase or fix was handed to the relay at this moment; "switching" until it confirms.
    private(set) var sentAt: Date?
    private var latest: VerificationResult<StoreKit.Transaction>?

    var busy: Bool { state == .purchasing || state == .verifying }
    var justSent: Bool { sentAt.map { Date().timeIntervalSince($0) < 20 } ?? false }

    func load() async {
        loading = true
        defer { loading = false }
        #if DEBUG
        // Exercise the StoreKit-unavailable recovery without changing a real product or account.
        if ProcessInfo.processInfo.arguments.contains("-plusProductUnavailable") { return }
        #endif
        guard !PlusConfig.productId.isEmpty else { return }
        product = try? await Product.products(for: [PlusConfig.productId]).first
    }

    /// Ask the App Store (on this device, no network needed) whether Plus is paid for this Mac.
    func refreshEntitlement(machineId: String) async {
        #if DEBUG
        // `-plusStore subscribed|none`: what the App Store says, for the harness.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-plusStore"), i + 1 < args.count { storeHasPlus = args[i + 1] == "subscribed"; return }
        #endif
        let found = await Self.entitlement(for: machineId)
        latest = found
        storeHasPlus = found != nil
    }

    static func entitlement(for machineId: String) async -> VerificationResult<StoreKit.Transaction>? {
        guard !machineId.isEmpty else { return nil }
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let tx) = result, tx.productID == PlusConfig.productId, tx.revocationDate == nil,
                  tx.appAccountToken == PlusToken.forMachine(machineId),
                  (tx.expirationDate ?? .distantFuture) > Date() else { continue }
            return result
        }
        return nil
    }

    /// How a purchase is started. The view passes SwiftUI's `PurchaseAction`, which knows the window
    /// to show Apple's confirmation in; a bare `product.purchase()` has to guess it, and on iPadOS
    /// (windowed apps, a sheet on a sheet) it can guess wrong and the purchase never starts.
    typealias Purchase = (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult

    /// Buy Plus for `machineId`, then hand the signed transaction to the relay. It is not "on" until
    /// the relay says so: this only marks it as on its way.
    func buy(machineId: String, purchase: Purchase? = nil) async {
        guard PlusConfig.isAvailable, !machineId.isEmpty, let product else {
            state = .failed("Plus can't be bought right now. Nothing was charged."); return
        }
        state = .purchasing
        do {
            let options: Set<Product.PurchaseOption> = [.appAccountToken(PlusToken.forMachine(machineId))]
            let result = if let purchase { try await purchase(product, options) } else { try await product.purchase(options: options) }
            switch result {
            case .success(let verification):
                guard case .verified(let tx) = verification else { state = .failed("The App Store couldn't confirm the purchase."); return }
                storeHasPlus = true
                latest = verification
                state = .verifying
                try await hand(verification, machineId: machineId)
                await tx.finish()
                state = .idle
            case .userCancelled: state = .idle
            case .pending: state = .failed("Waiting for approval. Plus switches on once it goes through.")
            @unknown default: state = .idle
            }
        } catch {
            plusLog.error("purchase failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.explain(error, what: "complete the purchase"))
        }
    }

    /// Hand the App Store's current purchase for this Mac to the relay again (it is idempotent).
    /// `fromAppStore`: sync with Apple first (Restore Purchase; it may ask to sign in).
    func fix(machineId: String, fromAppStore: Bool = false) async {
        guard PlusConfig.isAvailable, !machineId.isEmpty else {
            state = .failed("Plus can't be checked right now. Try again later."); return
        }
        state = .verifying
        do {
            if fromAppStore { try await AppStore.sync() }
            await refreshEntitlement(machineId: machineId)
            guard let latest else {
                state = fromAppStore ? .failed("No Plus subscription was found for this Mac on this Apple Account.") : .idle
                return
            }
            try await hand(latest, machineId: machineId)
            state = .idle
        } catch {
            plusLog.error("fix failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.explain(error, what: "switch Plus on"))
        }
    }

    private func hand(_ verification: VerificationResult<StoreKit.Transaction>, machineId: String) async throws {
        let tier = try await send(verification.jwsRepresentation, machineId: machineId)
        if tier == "free" {
            // The relay checked it with Apple and it has ended: say so, never "on".
            storeHasPlus = false
            throw VerifierError(status: 200, message: "subscription has ended")
        }
        sentAt = Date()
    }

    /// The relay's answer: the tier it granted.
    private func send(_ jws: String, machineId: String) async throws -> String? {
        guard let url = PlusConfig.verifierURL?.appendingPathComponent("apple/transaction") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["machineId": machineId, "signedTransaction": jws])
        let (body, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw VerifierError(status: status, message: VerifierError.message(in: body)) }
        struct Granted: Decodable { let tier: String? }
        return (try? JSONDecoder().decode(Granted.self, from: body))?.tier
    }

    /// Renewals arrive on the phone as StoreKit updates. Hand each one to the relay for the Mac it
    /// belongs to, so Plus doesn't lapse at the end of a period while the app is in use.
    static func forwardRenewals(machineIds: @escaping @MainActor () -> [String]) async {
        for await update in StoreKit.Transaction.updates {
            guard case .verified(let tx) = update, tx.productID == PlusConfig.productId else { continue }
            let id = machineIds().first { PlusToken.forMachine($0) == tx.appAccountToken }
            if let id { _ = try? await PlusStore().send(update.jwsRepresentation, machineId: id) }
            await tx.finish()
        }
    }

    /// Says what went wrong in words someone can act on, with the cause, instead of one fixed line
    /// for every failure (which hid why a TestFlight purchase failed on the iPad).
    nonisolated static func explain(_ error: Error, what: String) -> String {
        switch error {
        case let e as VerifierError where e.status == 200:
            return "Your App Store subscription for this Mac has ended. Subscribe again to switch Plus back on."
        case let e as VerifierError:
            return "Apple took the payment, but Superagent couldn't switch Plus on (\(e.detail)). Tap Try Again; you won't be charged twice."
        case let e as StoreKitError:
            switch e {
            case .networkError: return "Couldn't reach the App Store to \(what). Check your connection and try again."
            case .userCancelled: return "Cancelled. Nothing was charged."
            case .notAvailableInStorefront: return "Plus isn't sold in your App Store country yet. Nothing was charged."
            case .notEntitled: return "This Apple Account can't \(what) here. Nothing was charged."
            default: return "The App Store couldn't \(what) (\(e.localizedDescription)). Nothing was charged; try again."
            }
        case let e as Product.PurchaseError:
            return "The App Store couldn't \(what) (\(e.localizedDescription)). Nothing was charged; try again."
        default:
            return "Couldn't \(what) (\(error.localizedDescription)). You won't be charged twice; try Restore purchase."
        }
    }
}

/// The Plus verifier said no: its HTTP status and, when it gave one, its reason.
struct VerifierError: Error, Equatable {
    let status: Int
    let message: String?
    var detail: String { message.map { "\($0), \(status)" } ?? "error \(status)" }

    static func message(in body: Data) -> String? {
        struct Body: Decodable { let error: String? }
        return (try? JSONDecoder().decode(Body.self, from: body))?.error
    }
}

