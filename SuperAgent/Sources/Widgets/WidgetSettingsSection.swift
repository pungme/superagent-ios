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
            Text("The Live Activity starts while the app is open and shows counts only.\n\nTitles can be the first words of your own message, and can be read while this device is locked. They stay off while Show Previews is set to Never in iOS Settings.")
        }
        .listRowBackground(Theme.card)
    }
}
