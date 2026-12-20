import StoreKit
import SwiftUI

/// Superagent Plus for one Mac. It says where Plus truly stands (the relay is the only one that
/// can say it is on), and every state has one plain line and at most one button that moves it on.
struct PlusSheet: View {
    let connection: Connection?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @State private var store = PlusStore()
    @State private var showManage = false
    @State private var autoFixed = false
    /// Re-reads `justSent` as its 20 s window passes.
    @State private var tick = Date()

    private var machineId: String { connection?.machine.id ?? "" }

    private var status: PlusStatus {
        _ = tick
        return PlusStatus.resolve(relayTier: connection?.relayUsage?.tier,
                                  reachable: connection?.state == .connected,
                                  storeHasPlus: store.storeHasPlus, justSent: store.justSent)
    }

    var body: some View {
        NavigationStack {
            List {
                hero
                switch status {
                case .active: activeSections
                case .free: offerSections
                default: statusSection
                }
                if case .failed(let why) = store.state {
                    Section {
                        Label(why, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(Theme.danger)
                            .accessibilityIdentifier("plus-error")
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .safeAreaInset(edge: .bottom, spacing: 0) { if status == .free { subscribeBar } }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .manageSubscriptionsSheet(isPresented: $showManage)
            .task {
                await store.load()
                await store.refreshEntitlement(machineId: machineId)
            }
            .task(id: status) {
                // Paid but not on: hand the purchase to the relay once by itself, before asking anyone to tap.
                if status == .notOn && !autoFixed {
                    autoFixed = true
                    await store.fix(machineId: machineId)
                }
                // Refresh while waiting on the relay, so "switching" can't hang forever.
                while status == .switching || status == .checking {
                    try? await Task.sleep(for: .seconds(2))
                    if Task.isCancelled { return }
                    tick = Date()
                }
            }
        }
    }

    private var hero: some View {
        Section {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("Superagent Plus").font(.title2.weight(.bold))
                Text("10× the relay data, so your phone keeps reaching your Mac on a heavy day.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
        .listSectionSpacing(.compact)
    }

    // MARK: Active

    @ViewBuilder private var activeSections: some View {
        Section {
            statusRow(icon: "checkmark.circle.fill", tint: .green, title: "Plus is on",
                      line: "5 GB of relay data a day for this Mac.")
            if let until = connection?.relayUsage?.until {
                LabeledContent("Renews", value: until.formatted(date: .abbreviated, time: .omitted))
            }
            if let usage = connection?.relayUsage {
                LabeledContent("Used today", value: "\(RelayUsage.size(usage.bytes)) of \(RelayUsage.size(usage.limit))")
            }
        }
        .listRowBackground(Theme.card)
        Section {
            Button { showManage = true } label: { Text("Manage Subscription").foregroundStyle(.purple) }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: Not subscribed

    @ViewBuilder private var offerSections: some View {
        Section {
            benefit("arrow.up.circle", "5 GB of relay data a day", "Instead of 500 MB.")
            benefit("rectangle.on.rectangle", "Mirror all day", "Pages and the simulator, without running out.")
            benefit("iphone", "Every phone and iPad", "Paired with this Mac.")
        }
        .listRowBackground(Theme.card)
    }

    /// Subscribe, pinned under the list so it is always on screen (a short iPad sheet included).
    private var subscribeBar: some View {
        VStack(spacing: 10) {
            Button {
                Task { await store.buy(machineId: machineId) { try await purchase($0, options: $1) } }
            } label: {
                Group {
                    if store.busy { ProgressView().tint(.white) }
                    else if let price = store.product?.displayPrice { Text("Subscribe for \(price) a month") }
                    else { Text(store.loading ? "Loading price…" : "Subscribe") }
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            // Plus's own colour, not the app accent (which is white in dark mode).
            .tint(.purple)
            .disabled(store.product == nil || !PlusConfig.isAvailable || machineId.isEmpty || store.busy)
            .accessibilityIdentifier("plus-subscribe")
            Group {
                if store.product == nil && !store.loading {
                    HStack(spacing: 6) {
                        Text("The App Store isn't answering. Nothing was charged.")
                            .accessibilityIdentifier("plus-product-unavailable")
                        Button("Try Again") { Task { await store.load() } }.fontWeight(.semibold)
                    }
                } else {
                    Text("Renews monthly until you cancel. Cancel anytime in Settings.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button("Restore Purchase") { Task { await store.fix(machineId: machineId, fromAppStore: true) } }
                .font(.footnote.weight(.semibold))
                .disabled(store.busy)
                .accessibilityIdentifier("plus-restore")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Theme.panel)
    }

    // MARK: Everything in between: one line, one button

    @ViewBuilder private var statusSection: some View {
        Section {
            switch status {
            case .switching:
                statusRow(progress: true, title: "Switching Plus on…",
                          line: "Your purchase went through. Your Mac is getting the 5 GB.")
            case .checking:
                statusRow(progress: true, title: "Checking your plan…", line: "Asking the App Store and your Mac.")
            case .offline:
                statusRow(icon: "wifi.slash", tint: .orange, title: "Can't reach your Mac",
                          line: "Your subscription is safe. Plus shows as on once your Mac is back online.")
                Button { connection?.retryNow(); tick = Date() } label: {
                    Text("Try Again").fontWeight(.semibold).foregroundStyle(.purple)
                }
                    .accessibilityIdentifier("plus-retry")
            default:
                statusRow(icon: "exclamationmark.triangle.fill", tint: .orange, title: "Not switched on yet",
                          line: "You're subscribed in the App Store, but your Mac is still on the free 500 MB.")
                Button {
                    Task { await store.fix(machineId: machineId, fromAppStore: true) }
                } label: {
                    HStack { Text("Switch Plus On").fontWeight(.semibold); if store.busy { Spacer(); ProgressView() } }
                        .foregroundStyle(.purple)
                }
                .disabled(store.busy)
                .accessibilityIdentifier("plus-fix")
            }
        }
        .listRowBackground(Theme.card)
    }

    private func statusRow(icon: String = "", tint: Color = .secondary, progress: Bool = false,
                           title: String, line: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if progress { ProgressView() } else { Image(systemName: icon).foregroundStyle(tint) }
            }
            .font(.title3)
            .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).accessibilityIdentifier("plus-status-title")
                Text(line).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func benefit(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(.purple).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
