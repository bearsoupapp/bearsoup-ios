import XCTest

/// Precisa do help center em BEARSOUP_HOST, com um projeto que tenha o SDK no
/// plano em BEARSOUP_PROJECT (veja o README do SDK).
final class ChatUITests: XCTestCase {
    func testAbreMandaEFecha() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let host = environment["BEARSOUP_HOST"], let project = environment["BEARSOUP_PROJECT"] else {
            throw XCTSkip("Defina BEARSOUP_HOST e BEARSOUP_PROJECT.")
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["BEARSOUP_HOST": host, "BEARSOUP_PROJECT": project]
        app.launch()
        // O nome ganha o contador de não lidas: "Falar com o suporte, 1".
        let support = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Falar com o suporte'")).firstMatch

        app.buttons["Perguntar sobre exportação"].tap()
        let field = app.webViews.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "a conversa não carregou")

        // O exemplo abre com a pergunta no campo: quem envia é a pessoa.
        app.webViews.buttons["Enviar"].tap()
        let sent = app.webViews.staticTexts["Como exporto meus relatórios?"]
        XCTAssertTrue(sent.waitForExistence(timeout: 15), "a mensagem não apareceu")

        app.webViews.buttons["Fechar"].tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5), "a conversa não fechou")
        XCTAssertFalse(app.webViews.firstMatch.exists)

        // A IA responde com o chat fechado: o app recebe a contagem pela página.
        let badge = NSPredicate(format: "label MATCHES 'Falar com o suporte, [0-9]+'")
        expectation(for: badge, evaluatedWith: support)
        waitForExpectations(timeout: 30)

        // De novo, na mesma WebView: a conversa continua lá e responde ao toque.
        support.tap()
        XCTAssertTrue(app.webViews.staticTexts["Como exporto meus relatórios?"].waitForExistence(timeout: 10))
        app.webViews.textViews.firstMatch.tap()
        app.webViews.buttons["Fechar"].tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5))
    }
}
