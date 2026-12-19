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
    enum State: Equatable { case idle, purchasing, verifying, done, failed(String) }
    private(set) var state: State = .idle
    private(set) var product: Product?
    private(set) var loading = false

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

    /// How a purchase is started. The view passes SwiftUI's `PurchaseAction`, which knows the window
    /// to show Apple's confirmation in; a bare `product.purchase()` has to guess it, and on iPadOS
    /// (windowed apps, a sheet on a sheet) it can guess wrong and the purchase never starts.
    typealias Purchase = (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult

    /// Buy Plus for `machineId`, then hand the signed transaction to the verifier.
    func buy(machineId: String, purchase: Purchase? = nil) async {
        guard PlusConfig.isAvailable, !machineId.isEmpty, let product else {
            state = .failed("Plus is unavailable. Try again later; relay access resets at midnight UTC."); return
        }
        state = .purchasing
        do {
            let options: Set<Product.PurchaseOption> = [.appAccountToken(PlusToken.forMachine(machineId))]
            let result = if let purchase { try await purchase(product, options) } else { try await product.purchase(options: options) }
            switch result {
            case .success(let verification):
                guard case .verified(let tx) = verification else { state = .failed("The purchase couldn't be verified."); return }
                state = .verifying
                try await send(verification.jwsRepresentation, machineId: machineId)
                await tx.finish()
                state = .done
            case .userCancelled: state = .idle
            case .pending: state = .failed("Waiting for approval. Plus turns on once it goes through.")
            @unknown default: state = .idle
            }
        } catch {
            plusLog.error("purchase failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.explain(error, what: "complete the purchase"))
        }
    }

    /// Restore / renew: current entitlements go to the verifier again (it is idempotent).
    func restore(machineId: String) async {
        guard PlusConfig.isAvailable, !machineId.isEmpty else {
            state = .failed("Restore is unavailable right now. Try again later."); return
        }
        state = .verifying
        do {
            try await AppStore.sync()
            var restored = false
            for await result in Transaction.currentEntitlements {
                guard case .verified(let tx) = result, tx.productID == PlusConfig.productId,
                      tx.appAccountToken == PlusToken.forMachine(machineId) else { continue }
                try await send(result.jwsRepresentation, machineId: machineId)
                restored = true
            }
            state = restored ? .done : .failed("No Plus purchase was found for this Mac and Apple Account.")
        } catch {
            plusLog.error("restore failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.explain(error, what: "restore Plus"))
        }
    }

    private func send(_ jws: String, machineId: String) async throws {
        guard let url = PlusConfig.verifierURL?.appendingPathComponent("apple/transaction") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["machineId": machineId, "signedTransaction": jws])
        let (body, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw VerifierError(status: status, message: VerifierError.message(in: body)) }
    }

    /// Says what went wrong in words someone can act on, with the cause, instead of one fixed line
    /// for every failure (which hid why a TestFlight purchase failed on the iPad).
    nonisolated static func explain(_ error: Error, what: String) -> String {
        switch error {
        case let e as VerifierError:
            return "Apple took the payment, but Superagent couldn't switch Plus on (\(e.detail)). Tap Restore purchase to try again; you won't be charged twice."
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

/// "Get Plus": the in-place upgrade in the Relay section. Never a dead end: it says
/// what happened, offers Restore, and the limit explanation stays above it.
struct PlusUpgradeButton: View {
    let machineId: String
    @State private var store = PlusStore()
    /// Knows which window this button is in, so Apple's confirmation opens there (iPad windows).
    @Environment(\.purchase) private var purchase

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await store.buy(machineId: machineId) { try await purchase($0, options: $1) } }
            } label: {
                HStack {
                    Image(systemName: "sparkles")
                    Text(store.state == .purchasing || store.state == .verifying ? "Working…" : "Get Superagent Plus")
                        .fontWeight(.semibold)
                    Spacer()
                    Text(store.product?.displayPrice ?? "5 GB a day").opacity(0.7)
                }
                // The accent is near-black in light and white in dark: the label takes the
                // opposite of the page, so it reads on the button in both.
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(store.product == nil || !PlusConfig.isAvailable || store.state == .purchasing || store.state == .verifying)
            .accessibilityIdentifier("get-plus-button")
            if store.product == nil {
                Text(store.loading ? "Loading App Store price…" : "Plus is unavailable in the App Store right now. Relay access resets at midnight UTC; you can keep working on your Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("plus-product-unavailable")
                Button("Try again") { Task { await store.load() } }
                    .disabled(store.loading)
            }
            if case .failed(let why) = store.state {
                Text(why).font(.footnote).foregroundStyle(Theme.danger)
            }
            if store.state == .done {
                Text("Plus is active. The relay will reconnect automatically.").font(.footnote)
            }
            Button("Restore purchase") { Task { await store.restore(machineId: machineId) } }
                .disabled(store.state == .purchasing || store.state == .verifying)
                .font(.footnote)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .task { await store.load() }
    }
}

/// What "Upgrade to Plus" opens. Never a dead end: it says what Plus gives, and
/// either sells it or says plainly that it can't be bought yet, with Done to go back.
struct PlusSheet: View {
    let machineId: String
    @Environment(\.dismiss) private var dismiss
    @State private var product: Product?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                        Text("Superagent Plus").font(.title2.weight(.bold))
                        Text("More room on the relay, so your phone keeps reaching your Mac on a heavy day.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Theme.card)
                Section("What you get") {
                    Label("5 GB of relay data a day, instead of 500 MB", systemImage: "arrow.up.circle")
                    Label("Mirror pages and the simulator all day", systemImage: "rectangle.on.rectangle")
                    Label("For every phone paired with this Mac", systemImage: "iphone")
                }
                .listRowBackground(Theme.card)
                Section {
                    if PlusConfig.isAvailable && !machineId.isEmpty {
                        PlusUpgradeButton(machineId: machineId)
                    } else if let price = product?.displayPrice {
                        // The product is real and loaded; buying opens once the server that
                        // turns a purchase into 5 GB is running, so nobody is charged for nothing.
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Superagent Plus · \(price) a month", systemImage: "sparkles")
                                .font(.headline)
                            Text("Buying is unavailable right now. Relay access resets at midnight UTC; you can keep working on your Mac. Nothing is charged.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("plus-coming")
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Not available yet", systemImage: "clock")
                                .font(.headline)
                            Text("Plus can't be bought right now. The free 500 MB a day resets at midnight UTC, and nothing is charged.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("plus-not-available")
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Plus")
            .task { product = try? await Product.products(for: [PlusConfig.productId]).first }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
