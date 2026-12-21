import XCTest

/// Needs the help center at BEARSOUP_HOST, with a project whose plan includes
/// the SDK in BEARSOUP_PROJECT (see the SDK's README).
final class ChatUITests: XCTestCase {
    func testAbreMandaEFecha() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let host = environment["BEARSOUP_HOST"], let project = environment["BEARSOUP_PROJECT"] else {
            throw XCTSkip("Defina BEARSOUP_HOST e BEARSOUP_PROJECT.")
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["BEARSOUP_HOST": host, "BEARSOUP_PROJECT": project]
        app.launch()
        // The label gains the unread counter: "Falar com o suporte, 1".
        let support = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Falar com o suporte'")).firstMatch

        app.buttons["Perguntar sobre exportação"].tap()
        let field = app.webViews.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "a conversa não carregou")

        // The example opens with the question in the field: the person sends it.
        app.webViews.buttons["Enviar"].tap()
        let sent = app.webViews.staticTexts["Como exporto meus relatórios?"]
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "a mensagem não apareceu")

        app.webViews.buttons["Fechar"].tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5), "a conversa não fechou")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        // The AI replies while the chat is closed: the app gets the count from
        // the page.
        let badge = NSPredicate(format: "label MATCHES 'Falar com o suporte, [0-9]+'")
        expectation(for: badge, evaluatedWith: support)
        waitForExpectations(timeout: 30)

        // Again, in the same WebView: the conversation is still there and
        // responds to taps.
        support.tap()
        XCTAssertTrue(app.webViews.staticTexts["Como exporto meus relatórios?"].waitForExistence(timeout: 10))
        app.webViews.textViews.firstMatch.tap()
        app.webViews.buttons["Fechar"].tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5))
    }
}
