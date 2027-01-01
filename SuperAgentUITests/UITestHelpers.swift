import XCTest

extension XCUIElement {
    /// A Conductor card in the sidebar opens its Conductor from anywhere but its agent stack (each little card
    /// there opens that agent, as on the Mac): tap the name's line.
    func tapConductorRow() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.2)).tap()
    }
}

extension XCUIApplication {
    /// The message box. iOS 27 reports it as a TextField without the placeholder
    /// as its identifier, so it is found by the identifier the app gives it.
    var composerField: XCUIElement {
        let field = textFields["composer-field"]
        return field.exists ? field : textViews["composer-field"]
    }

    /// Lists only build the rows on screen, and the phone's first page now opens
    /// with Conductor and Pinned: scroll until `element` is there and on screen.
    @discardableResult
    func reveal(_ element: XCUIElement, swipes: Int = 8) -> XCUIElement {
        for _ in 0..<swipes {
            if element.waitForExistence(timeout: 1.5), element.isHittable { return element }
            scrollUp()
        }
        return element
    }

    /// The window lies as it is drawn. On an unfolded iPhone Duo XCTest holds the app itself for upright (669×951 for a
    /// window of 951×669), so a tap or swipe aimed at the app lands elsewhere.
    var drawn: XCUIElement { windows.firstMatch.exists ? windows.firstMatch : self }

    func scrollUp() { drawn.swipeUp() }

    /// The agent / model / mode pills fold behind the logo, and the app remembers
    /// the last choice between launches: put them back to folded.
    func foldComposerSettings() {
        let logo = buttons["composer-settings"]
        guard logo.waitForExistence(timeout: 10) else { return }
        if logo.label == "Hide agent, model and mode" { logo.tap() }
    }

    /// The pills open, whatever the last launch left behind.
    func openComposerSettings() {
        let logo = buttons["composer-settings"]
        guard logo.waitForExistence(timeout: 10) else { return }
        if logo.label == "Show agent, model and mode" { logo.tap() }
    }

    /// Files, Todo and the page live in the conversation's ⋯ menu: open it
    /// first when the item is not already on screen, then return the item.
    func moreMenuItem(_ name: String) -> XCUIElement {
        let item = buttons[name].firstMatch
        if item.exists && item.isHittable { return item }
        let more = buttons["chat-more"].firstMatch
        if more.waitForExistence(timeout: 10) { more.tap() }
        _ = item.waitForExistence(timeout: 5)
        return item
    }
}
