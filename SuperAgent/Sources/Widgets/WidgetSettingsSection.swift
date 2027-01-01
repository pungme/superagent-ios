import SwiftUI

struct WidgetSettingsSection: View {
    @AppStorage(CompanionSummaryPublisher.activityKey) private var enabled = true
    @AppStorage(CompanionSummaryPublisher.titlesKey) private var titles = false
    @AppStorage(WorkActivityFollower.titlesKey) private var cardTitles = false
    @AppStorage(WorkActivityFollower.projectsKey) private var cardProjects = true
    var body: some View {
        Section {
            Toggle("Live Activity for running work", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Task { await CompanionSummaryPublisher.shared.settingsChanged() } }
            Toggle("Show projects in the Live Activity", isOn: $cardProjects)
                .onChange(of: cardProjects) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
                .disabled(!enabled)
            Toggle("Show agent titles in the Live Activity", isOn: $cardTitles)
                .onChange(of: cardTitles) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
                .disabled(!enabled)
            Toggle("Show agent titles in widgets", isOn: $titles)
                .onChange(of: titles) { _, _ in CompanionSummaryPublisher.shared.titlesChanged() }
        } header: { Text("Widgets & Live Activity") } footer: {
            Text("The Live Activity starts while the app is open. With projects it shows their icons and names, without titles and projects only counts and times.\n\nThey can be read while this device is locked, and a title can be the first words of your own message. When Show Previews is set to Never in iOS Settings, they go the next time you open Superagent.")
        }
        .listRowBackground(Theme.card)
    }
}
