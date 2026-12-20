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
                        Text(why)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                            .accessibilityIdentifier("plus-error")
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Plus")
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

    /// The same card the sheet always opened with: the app's own sparkles, black and grey.
    private var hero: some View {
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
    }

    // MARK: Active

    @ViewBuilder private var activeSections: some View {
        Section {
            statusRow(icon: "checkmark.circle.fill", title: "Plus is on", line: "5 GB of relay data a day for this Mac.")
            if let until = connection?.relayUsage?.until {
                LabeledContent("Renews", value: until.formatted(date: .abbreviated, time: .omitted))
            }
            if let usage = connection?.relayUsage {
                LabeledContent("Used today", value: "\(RelayUsage.size(usage.bytes)) of \(RelayUsage.size(usage.limit))")
            }
            Button("Manage Subscription") { showManage = true }
                .foregroundStyle(Theme.accent)
        }
        .listRowBackground(Theme.card)
    }

    // MARK: Not subscribed

    @ViewBuilder private var offerSections: some View {
        Section("What you get") {
            Label("5 GB of relay data a day, instead of 500 MB", systemImage: "arrow.up.circle")
            Label("Mirror pages and the simulator all day", systemImage: "rectangle.on.rectangle")
            Label("For every phone paired with this Mac", systemImage: "iphone")
        }
        .listRowBackground(Theme.card)
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    Task { await store.buy(machineId: machineId) { try await purchase($0, options: $1) } }
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                        Text(store.busy ? "Working…" : "Get Superagent Plus").fontWeight(.semibold)
                        Spacer()
                        if let price = store.product?.displayPrice { Text("\(price) a month").opacity(0.7) }
                    }
                    // The accent is near-black in light and white in dark: the label takes the
                    // opposite of the page, so it reads on the button in both.
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(store.product == nil || !PlusConfig.isAvailable || machineId.isEmpty || store.busy)
                .accessibilityIdentifier("plus-subscribe")
                if store.product == nil {
                    Text(store.loading ? "Loading App Store price…" : "The App Store isn't answering right now. Nothing was charged.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("plus-product-unavailable")
                    if !store.loading {
                        Button("Try Again") { Task { await store.load() } }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                    }
                }
                Button("Restore Purchase") { Task { await store.fix(machineId: machineId, fromAppStore: true) } }
                    .disabled(store.busy)
                    .font(.footnote)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("plus-restore")
            }
        } footer: {
            Text("Renews monthly until you cancel. Cancel anytime in Settings.")
        }
        .listRowBackground(Theme.card)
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
                statusRow(icon: "wifi.slash", title: "Can't reach your Mac",
                          line: "Your subscription is safe. Plus shows as on once your Mac is back online.")
                Button("Try Again") { connection?.retryNow(); tick = Date() }
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("plus-retry")
            default:
                statusRow(icon: "exclamationmark.circle", title: "Not switched on yet",
                          line: "You're subscribed in the App Store, but your Mac is still on the free 500 MB.")
                Button {
                    Task { await store.fix(machineId: machineId, fromAppStore: true) }
                } label: {
                    HStack { Text("Switch Plus On"); if store.busy { Spacer(); ProgressView() } }
                }
                .foregroundStyle(Theme.accent)
                .disabled(store.busy)
                .accessibilityIdentifier("plus-fix")
            }
        }
        .listRowBackground(Theme.card)
    }

    private func statusRow(icon: String = "", progress: Bool = false, title: String, line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                if progress { ProgressView() } else { Image(systemName: icon).foregroundStyle(Theme.accent) }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold).accessibilityIdentifier("plus-status-title")
                Text(line).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
