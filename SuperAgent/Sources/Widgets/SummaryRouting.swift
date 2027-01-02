import SwiftUI

extension AppState {
    func openSummaryURL(_ url: URL) -> Bool {
        guard url.scheme == "superagent", url.host == "summary" else { return false }
        guard let route = SummaryRoute(url), let machine = machines.first(where: { $0.id == route.machineId }) else { return true }
        selectedMachineId = machine.id
        summaryElsewhere = route.elsewhere
        let c = connection(for: machine)
        if route.sessions {
            // The one in front would keep the list from coming up. Closed, not answered: what it asks still waits, and
            // what was typed in it is there again (`TypedAnswers`).
            summaryRequest = nil
            workSessions = .init(machineId: machine.id, project: route.projectId)
            return true
        }
        workSessions = nil
        if route.everything {
            summaryRequest = RequestToAnswer(everythingOn: machine.id, chatId: route.chatId ?? "")
        } else if let chat = route.chatId {
            openChatId = chat
            // Use the existing request focus, never answer via a URL.
            focusRequestChatId = chat
            if let request = route.requestId {
                summaryRequest = RequestToAnswer(chatId: chat, approval: .init(requestId: request, preview: ""))
                summaryRequest?.machineId = machine.id
            }
        } else if let project = route.projectId {
            openChatId = c.chats.first { $0.workspaceId == project && $0.isConductorMain }?.id
        } else {
            openChatId = nil
            summaryOverviewOpens += 1
        }
        return true
    }
}

extension AppState {
    /// Those of them that are still paired, as the rows name them. Also what keeps the sheet open after its last answer.
    var waitingElsewhere: [WaitingElsewhereRows.Mac] {
        summaryElsewhere.compactMap { e in machines.first { $0.id == e.machine }.map { .init(name: $0.name, more: e) } }
    }
}

/// Under what waits on one Mac: a widget added up several. It leads there and answers nothing.
struct WaitingElsewhere: View {
    @Environment(AppState.self) private var app
    var body: some View {
        WaitingElsewhereRows(macs: app.waitingElsewhere) { there in
            app.selectedMachineId = there.machine
            app.summaryElsewhere.removeAll { $0.machine == there.machine }
            app.summaryRequest = RequestToAnswer(everythingOn: there.machine, chatId: there.chat ?? "")
        }
    }
}
struct WaitingElsewhereRows: View {
    struct Mac { var name: String; var more: SummaryRoute.Elsewhere }
    var macs: [Mac]
    var open: (SummaryRoute.Elsewhere) -> Void
    var body: some View {
        if !macs.isEmpty {
            VStack(spacing: 8) {
                ForEach(macs, id: \.more.machine) { mac in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("More on \(mac.name)").superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(2)
                            Text("\(mac.more.n) waiting when your widget last heard from it").superFont(13).foregroundStyle(Theme.textSecondary)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button("Open") { open(mac.more) }
                            .superFont(14, weight: .semibold).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.textPrimary).fixedSize()
                            .accessibilityLabel("Open \(mac.name)")
                    }
                    .padding(12)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.content)
        }
    }
}
