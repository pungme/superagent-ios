import SwiftUI

struct WidgetSettingsSection: View {
    @AppStorage(CompanionSummaryPublisher.activityKey) private var enabled = true
    @AppStorage(CompanionSummaryPublisher.titlesKey) private var titles = false
    var body: some View {
        Section {
            Toggle("Live Activity for running work", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await CompanionSummaryPublisher.shared.settingsChanged() } }
            Toggle("Show agent titles in widgets", isOn: $titles)
                .onChange(of: titles) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
        } header: { Text("Widgets & Live Activity") } footer: {
            Text("Widgets show the last sync with your Mac. Live Activity shows counts only and starts while Superagent is open. If the app is closed, open it again to refresh. Decisions always open in the app.\n\nTitles can be the first words of your own message, and widgets can be visible while this device is locked. Without titles, widgets show only how many agents need you, work or are ready. Titles stay off while Show Previews is set to Never in iOS Settings.")
        }
        .listRowBackground(Theme.card)
    }
}
