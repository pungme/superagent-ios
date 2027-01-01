import Foundation

extension AppState {
    func openSummaryURL(_ url: URL) -> Bool {
        guard url.scheme == "superagent", url.host == "summary" else { return false }
        guard let route = SummaryRoute(url), let machine = machines.first(where: { $0.id == route.machineId }) else { return true }
        selectedMachineId = machine.id
        let c = connection(for: machine)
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
