import Foundation
import Testing
import UserNotifications
@testable import SuperAgent

/// A question's options as buttons on its notification (Shared/AskActions.swift).
struct AskActionsTests {
    private let three = PushAsk(question: "Ship the fix today or wait for review?",
                                options: ["Ship today", "Wait for review", "Other…"], at: 1_766_300_000_123)

    /// Sealed by the desktop's push-crypto.ts `sealPush` (a question push, category ASK).
    private let vector = (
        secretHex: "0707070707070707070707070707070707070707070707070707070707070707",
        machineId: "abababababababababababababababababababababababababababababababab",
        blob: "AQEBAQEBAQEBAQEBgRkvORth4qczu0J82BJ6oh+B9Ei9va4Bqb7yLGzH/vVRcNIzv/XURPQEoVWHalNjcu5Mmehl38W+hJofdTIEP9dMgdFYe51nJkPXnbqF96Fpx9200jOtOmBT7ZEQakgelbFd/cl3qICo3UkDrOmQ3WmK37k4jYc6p33WypyYlvmXzwKBLl86ioGKcSfbPMmGtbdJrmjZaJ//UEjTC2s7PrbOVZGa9js2VhXil0OJ5jnfrlmEnS7/iYqqArtWyGBS0tyD2QTBfTe2c/6yRGIRmOk/Kw4gA9sRI4JAn6GPIWSE5UMRevftx5sggRVY7lG6IGGc4fGa3PA3ztrb3W95m2IL9z/VyelsRXlBojddjHHVksFzeQuFQEacTQ0U2lSEQtv0Rh0lYXRg1fIlhiTlqK9zAR8sk9HWEh/IayAzg6znESu2EO8lopmm4hrzZWhdG8Gjio3ZiKzG7VPenYmp4x/71jBQ453iEtSzy1VojLqX+5SedP3iCgn16VhIEKzqO1g7MCpBPXRY+FaW25B/hA=="
    )

    @Test func eachOptionIsAButtonWithItsOwnWords() {
        let b = AskActions.buttons(three)
        #expect(b.map(\.title) == ["Ship today", "Wait for review", "Other…"])
        #expect(b.map(\.identifier) == ["ASKOPT.0", "ASKOPT.1", "ASKOPT.2"])
        // "Other…" wants the person's own words: it opens the app.
        #expect(b.map(\.opensApp) == [false, false, true])
    }

    @Test func fourFitAndMoreGetOpenOptions() {
        let four = PushAsk(question: "q", options: ["a", "b", "c", "d"], at: nil)
        #expect(AskActions.buttons(four).map(\.title) == ["a", "b", "c", "d"])
        let five = PushAsk(question: "q", options: ["a", "b", "c", "d", "e"], at: nil)
        let b = AskActions.buttons(five)
        #expect(b.count == AskActions.maxActions)
        #expect(b.map(\.title) == ["a", "b", "c", "Open options"])
        #expect(b.last?.identifier == AskActions.openOptions && b.last?.opensApp == true)
    }

    @Test func answeringButtonsNeedTheUnlockedPhone() {
        let c = AskActions.category(three)
        #expect(c.identifier == AskActions.categoryId(three))
        #expect(c.actions[0].options.contains(.authenticationRequired))
        #expect(!c.actions[0].options.contains(.foreground))
        #expect(c.actions[2].options.contains(.foreground))
    }

    @Test func buttonMapsBackToTheExactLabel() {
        #expect(AskActions.option(for: "ASKOPT.1", in: three) == "Wait for review")
        #expect(AskActions.option(for: "ASKOPT.7", in: three) == nil)
        #expect(AskActions.option(for: AskActions.openOptions, in: three) == nil)
        #expect(AskActions.option(for: "APPROVE", in: three) == nil)
    }

    @Test func categoryIdIsStablePerQuestion() {
        #expect(AskActions.categoryId(three) == AskActions.categoryId(PushAsk(question: three.question, options: three.options, at: 5)))
        #expect(AskActions.categoryId(three) != AskActions.categoryId(PushAsk(question: three.question, options: ["Ship today", "Wait"], at: nil)))
        #expect(AskActions.categoryId(three).hasPrefix("ASK."))
    }

    @Test func everyProcessBuildsTheSameSetFromTheRecentQuestions() {
        var recent: [PushAsk] = (0..<20).map { PushAsk(question: "q\($0)", options: ["a", "b"], at: nil) }.reversed()
        recent = AskActions.noteRecent(three, in: recent)
        // The same question again (a later push of it) is not kept twice.
        recent = AskActions.noteRecent(PushAsk(question: three.question, options: three.options, at: 9), in: recent)
        #expect(recent.count == AskActions.keep && AskActions.categoryId(recent[0]) == AskActions.categoryId(three))
        let ids = Set(AskActions.categories(recent: recent).map(\.identifier))
        #expect(ids.contains("APPROVAL") && ids.contains("DONE") && ids.contains(AskActions.categoryId(three)))
        #expect(ids.filter { $0.hasPrefix("ASK.") }.count == AskActions.keep)
        #expect(ids.contains(AskActions.categoryId(PushAsk(question: "q19", options: ["a", "b"], at: nil))))
        #expect(!ids.contains(AskActions.categoryId(PushAsk(question: "q0", options: ["a", "b"], at: nil))))
    }

    /// The app starting after a question arrived keeps that question's buttons.
    @Test func theAppsLaunchKeepsAQuestionTheExtensionAdded() async throws {
        let defaults = try #require(UserDefaults(suiteName: "test.askactions.\(UUID().uuidString)"))
        let center = UNUserNotificationCenter.current()
        await AskActions.register(three, center: center, defaults: defaults)
        AskActions.registerAll(center: center, defaults: defaults)
        let cats = await center.notificationCategories()
        #expect(cats.first { $0.identifier == AskActions.categoryId(three) }?.actions.count == 3)
        #expect(cats.contains { $0.identifier == "APPROVAL" })
    }

    @Test func freeTextOptionsAreRecognised() {
        #expect(AskActions.isFreeText("Other…"))
        #expect(AskActions.isFreeText("Something else"))
        #expect(!AskActions.isFreeText("Ship today"))
    }

    @Test func theMacsSealedQuestionBecomesButtons() throws {
        let content = UNMutableNotificationContent()
        content.title = "Superagent"
        content.body = "An agent needs you"
        content.userInfo = ["aps": ["alert": ["title": "Superagent", "body": "An agent needs you"], "mutable-content": 1],
                            "sa": ["v": 1, "e": vector.blob]]
        let opened = PushCrypto.process(content) { [(id: vector.machineId, secret: Data(hex: vector.secretHex)!)] }
        #expect(opened)
        #expect(content.categoryIdentifier == AskActions.categoryId(three))
        let ask = try #require(PushAsk(routing: content.userInfo))
        #expect(ask == three)
        let info = try #require(PushInfo(userInfo: content.userInfo, machines: { [] }))
        #expect(info.ask == three)
        #expect(info.chatId == "chat-9")
        #expect(info.machineId == vector.machineId)
    }

    @Test func aPushWithoutAQuestionHasNoButtons() {
        #expect(PushAsk(routing: ["sa": ["chatId": "c"]]) == nil)
        #expect(PushAsk(routing: ["sa": ["ask": ["question": "q", "options": ["only one"]]]]) == nil)
    }

    @Test func whatThePersonIsToldWhenAButtonCouldNotAnswer() {
        #expect(AskButtonOutcome.notice(.sent, question: "q") == nil)
        #expect(AskButtonOutcome.notice(.gone, question: "q")?.title == "Already answered")
        #expect(AskButtonOutcome.notice(.unreachable, question: "q")?.title == "Couldn't reach your Mac")
    }

    /// The real notification centre: the question's category is there (with its buttons) when
    /// `register` returns, and the app's own categories are kept.
    @Test func registeringReachesTheNotificationCentre() async {
        let center = UNUserNotificationCenter.current()
        await AskActions.register(three, center: center)
        let cats = await center.notificationCategories()
        let mine = cats.first { $0.identifier == AskActions.categoryId(three) }
        #expect(mine?.actions.map(\.title) == ["Ship today", "Wait for review", "Other…"])
        #expect(cats.contains { $0.identifier == "APPROVAL" })
    }
}
