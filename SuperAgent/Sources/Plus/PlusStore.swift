import CryptoKit
import Foundation
import StoreKit
import SwiftUI

/// Superagent Plus on iOS: one auto-renewable subscription, bought with StoreKit 2.
///
/// Dormant until a product exists in App Store Connect: `RelayUsage.plusForSale` is
/// false, `PlusConfig.productId` and `verifierURL` are empty, and nothing in the UI
/// reaches this. The purchase is tagged with an `appAccountToken` derived from the
/// machine id, so the verifier can tell which Mac it is for and a copied transaction
/// can't be replayed onto another one. The relay itself never sees a receipt.
enum PlusConfig {
    /// The subscription's product id. Planned id: the product is not created in App Store Connect yet.
    nonisolated(unsafe) static var productId = "dev.pungme.superagent.plus.monthly"
    /// Where the Plus verifier runs. Read from Info.plist (`PlusVerifierURL`, set in project.yml);
    /// empty until the verifier is deployed, which keeps buying off.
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

    func load() async {
        guard !PlusConfig.productId.isEmpty else { return }
        product = try? await Product.products(for: [PlusConfig.productId]).first
    }

    /// Buy Plus for `machineId`, then hand the signed transaction to the verifier.
    func buy(machineId: String) async {
        guard let product else { state = .failed("Plus isn't available right now."); return }
        state = .purchasing
        do {
            let result = try await product.purchase(options: [.appAccountToken(PlusToken.forMachine(machineId))])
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
            state = .failed("Couldn't complete the purchase. You weren't charged twice; try Restore.")
        }
    }

    /// Restore / renew: current entitlements go to the verifier again (it is idempotent).
    func restore(machineId: String) async {
        state = .verifying
        for await result in Transaction.currentEntitlements {
            guard case .verified(let tx) = result, tx.productID == PlusConfig.productId,
                  tx.appAccountToken == PlusToken.forMachine(machineId) else { continue }
            try? await send(result.jwsRepresentation, machineId: machineId)
        }
        state = .done
    }

    private func send(_ jws: String, machineId: String) async throws {
        guard let url = PlusConfig.verifierURL?.appendingPathComponent("apple/transaction") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["machineId": machineId, "signedTransaction": jws])
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    }
}

/// "Get Plus": the in-place upgrade in the Relay section. Never a dead end: it says
/// what happened, offers Restore, and the limit explanation stays above it.
struct PlusUpgradeButton: View {
    let machineId: String
    @State private var store = PlusStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await store.buy(machineId: machineId) }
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
            .disabled(store.state == .purchasing || store.state == .verifying)
            .accessibilityIdentifier("get-plus-button")
            if case .failed(let why) = store.state {
                Text(why).font(.footnote).foregroundStyle(Theme.danger)
            }
            Button("Restore purchase") { Task { await store.restore(machineId: machineId) } }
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
                            Text("Buying opens in the next update. Nothing is charged until then.")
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
