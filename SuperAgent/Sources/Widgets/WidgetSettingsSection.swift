import SwiftUI

struct WidgetSettingsSection: View {
    @AppStorage(CompanionSummaryPublisher.activityKey) private var enabled = true
    @AppStorage(CompanionSummaryPublisher.titlesKey) private var titles = false
    @AppStorage(WorkActivityFollower.titlesKey) private var cardTitles = false
    var body: some View {
        Section {
            Toggle("Live Activity for running work", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await CompanionSummaryPublisher.shared.settingsChanged() } }
            Toggle("Show agent titles in the Live Activity", isOn: $cardTitles)
                .onChange(of: cardTitles) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
                .disabled(!enabled)
            Toggle("Show agent titles in widgets", isOn: $titles)
                .onChange(of: titles) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
        } header: { Text("Widgets & Live Activity") } footer: {
            Text("The Live Activity starts while the app is open. Without titles it shows counts and times only.\n\nTitles can be the first words of your own message, and can be read while this device is locked. When Show Previews is set to Never in iOS Settings, they go the next time you open Superagent.")
        }
        .listRowBackground(Theme.card)
    }
}
