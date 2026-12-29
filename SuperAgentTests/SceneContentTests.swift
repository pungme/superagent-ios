import Testing
@testable import SuperAgent

struct SceneContentTests {
    @Test @MainActor
    func lazySceneBuilderCanRunOffMainActor() async {
        let app = AppState()
        let content = SuperAgentApp.sceneContent(app: app)
        // SwiftUI's AsyncRenderer calls this synchronously off the main actor.
        // Keep calling the actual builder, including in optimized test builds.
        let roots = await Task.detached {
            (0..<100).map { _ in content() }
        }.value
        #expect(roots.allSatisfy { $0.app === app })
    }
}
