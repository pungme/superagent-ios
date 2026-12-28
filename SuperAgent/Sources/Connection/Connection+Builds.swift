import Foundation
import Observation

/// The Builds page, read-only (Mac: desktop `main/companion/builds-rpc.ts`).
@MainActor
@Observable
final class BuildsState {
    /// The projects that have one, as the Mac last said: its list, or a page of it. The phone never decides this itself.
    var projects: Set<String> = []

    /// A page that came is newer than the list: a project that began or stopped to ship shows it at once.
    func heard(_ page: WireBuildsPage?, of id: String) {
        guard let page, projects.contains(id) == page.repos.isEmpty else { return }
        if page.repos.isEmpty { projects.remove(id) } else { projects.insert(id) }
    }
}

extension Connection {
    /// `machine.packages.builds`. 0 from a Mac from before: show nothing of it and ask nothing.
    var buildsLevel: Int { info?.packages?.builds ?? 0 }

    /// The one question every entry to the page asks.
    func hasBuilds(_ workspace: WireWorkspace) -> Bool { buildsLevel >= 1 && buildsState.projects.contains(workspace.id) }

    private func builds<T: Decodable>(_ method: String, _ params: [String: JSONValue], as type: T.Type) async throws -> T {
        #if DEBUG
        if machine.id == "harness" { return try JSONDecoder().decode(T.self, from: try await harnessBuilds(method, params)) }
        #endif
        return try await rpc(method, .object(params), as: T.self)
    }

    func buildsPage(workspaceId: String) async throws -> WireBuildsPage? {
        let page = try await builds("builds.get", ["workspaceId": .string(workspaceId)], as: WireBuildsAnswer.self).page
        buildsState.heard(page, of: workspaceId)
        return page
    }

    /// Asked while the app is open and connected: at once, soon again while the Mac still looks, else every ten minutes.
    func followBuildsProjects() async {
        while !Task.isCancelled, buildsLevel >= 1 {
            var wait = 60
            if let r = try? await builds("builds.projects", [:], as: WireBuildsProjects.self) {
                let ids = Set(r.ids)
                if buildsState.projects != ids { buildsState.projects = ids }
                wait = r.looking ? 15 : 600
            }
            try? await Task.sleep(for: .seconds(wait))
        }
    }
}
