import SwiftUI

struct WidgetSettingsSection: View {
    @AppStorage(CompanionSummaryPublisher.activityKey) private var enabled = true
    var body: some View {
        Section {
            Toggle("Live Activity for running work", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await CompanionSummaryPublisher.shared.settingsChanged() } }
        } header: { Text("Widgets & Live Activity") } footer: {
            Text("Widgets show the last sync with your Mac. Live Activity shows counts only and starts while Superagent is open. If the app is closed, open it again to refresh. Decisions always open in the app.")
        }
    }
}
