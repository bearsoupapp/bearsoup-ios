import Foundation
import Testing
@testable import Bearsoup

@Suite("Endereço da conversa")
struct AddressTests {
    @Test func usaOSubdominioDoProjeto() throws {
        let address = try #require(ChatAddress(project: " Acme ", host: nil, locale: nil))
        #expect(address.chatURL.absoluteString == "https://acme.bearsoup.app/widget?app=ios")
    }

    @Test func levaOIdioma() throws {
        let address = try #require(ChatAddress(project: "acme", host: nil, locale: "pt-BR"))
        #expect(address.chatURL.absoluteString == "https://acme.bearsoup.app/widget?app=ios&locale=pt-BR")
    }

    @Test func aceitaDominioProprioEDesenvolvimento() throws {
        let custom = try #require(ChatAddress(project: "acme", host: URL(string: "https://ajuda.acme.com/qualquer"), locale: nil))
        #expect(custom.chatURL.absoluteString == "https://ajuda.acme.com/widget?app=ios")
        let local = try #require(ChatAddress(project: "acme", host: URL(string: "http://acme.localhost:3001"), locale: nil))
        #expect(local.chatURL.absoluteString == "http://acme.localhost:3001/widget?app=ios")
    }

    @Test func recusaSlugOuHostEstranho() {
        #expect(ChatAddress(project: "", host: nil, locale: nil) == nil)
        #expect(ChatAddress(project: "acme.evil.com/x", host: nil, locale: nil) == nil)
        #expect(ChatAddress(project: "acme", host: URL(string: "javascript:alert(1)"), locale: nil) == nil)
    }
}

@Suite("Links dentro da conversa")
struct LinkPolicyTests {
    let address = ChatAddress(project: "acme", host: nil, locale: nil)!

    private func policy(_ url: String, mainFrame: Bool = true) -> LinkPolicy {
        address.policy(for: URL(string: url)!, isMainFrame: mainFrame)
    }

    @Test func aConversaFicaNoApp() {
        #expect(policy("https://acme.bearsoup.app/widget?app=ios") == .allow)
        #expect(policy("blob:https://acme.bearsoup.app/123") == .allow)
    }

    @Test func oRestoAbreFora() {
        #expect(policy("https://acme.com/precos") == .openOutside)
        // The help center itself too: it's for reading in the browser, not in
        // the conversation.
        #expect(policy("https://acme.bearsoup.app/pt-BR/artigos/x") == .openOutside)
        #expect(policy("https://acme.bearsoup.app.evil.com/widget") == .openOutside)
        #expect(policy("http://acme.bearsoup.app/widget") == .openOutside)
        #expect(policy("mailto:ajuda@acme.com") == .openOutside)
    }

    @Test func outroSiteNaoCarregaEmQuadro() {
        #expect(policy("https://youtube.com/embed/x", mainFrame: false) == .ignore)
        #expect(policy("https://acme.bearsoup.app/qualquer", mainFrame: false) == .allow)
    }

    @Test func esquemaDesconhecidoNaoFazNada() {
        #expect(policy("javascript:alert(1)") == .ignore)
        #expect(policy("itms-services://?action=download") == .ignore)
    }
}

@Suite("Mensagens da página")
struct PageMessageTests {
    @Test func leAsConhecidas() {
        #expect(PageMessage(body: ["bearsoup": "ready"]) == .ready)
        #expect(PageMessage(body: ["bearsoup": "close"]) == .close)
        #expect(PageMessage(body: ["bearsoup": "unread", "data": 3]) == .unread(3))
        #expect(PageMessage(body: ["bearsoup": "unread", "data": -2]) == .unread(0))
        #expect(PageMessage(body: ["bearsoup": "known", "data": true]) == .known(true))
        #expect(PageMessage(body: ["bearsoup": "known", "data": "true"]) == .known(false))
        #expect(PageMessage(body: ["bearsoup": "warning", "data": "plan_required"]) == .warning("plan_required"))
        #expect(PageMessage(body: ["bearsoup": "theme", "data": "dark"]) == .theme(isDark: true))
        #expect(PageMessage(body: ["bearsoup": "theme", "data": "light"]) == .theme(isDark: false))
        #expect(PageMessage(body: ["bearsoup": "theme", "data": "sepia"]) == nil)
    }

    @Test func ignoraOResto() {
        #expect(PageMessage(body: "ready") == nil)
        #expect(PageMessage(body: ["type": "ready"]) == nil)
        #expect(PageMessage(body: ["bearsoup": "eval"]) == nil)
    }
}

@Suite("Mensagens do app")
struct AppMessageTests {
    private func json(_ script: String) throws -> [String: Any] {
        let prefix = "window.bearsoupApp && window.bearsoupApp("
        #expect(script.hasPrefix(prefix) && script.hasSuffix(");"))
        let literal = script.dropFirst(prefix.count).dropLast(2)
        let object = try JSONSerialization.jsonObject(with: Data(literal.utf8))
        return try #require(object as? [String: Any])
    }

    @Test func abreComOndeAPessoaEsta() throws {
        let target = OpenTarget(article: nil, about: "exportar", message: "Oi", page: ["screen": "Relatórios"])
        let message = try json(AppMessage.open(target).script())
        #expect(message["bearsoup"] as? String == "open")
        let data = try #require(message["data"] as? [String: Any])
        #expect(data["about"] as? String == "exportar")
        #expect(data["message"] as? String == "Oi")
        #expect(data["article"] == nil)
        #expect((data["page"] as? [String: String])?["screen"] == "Relatórios")
    }

    @Test func identificaComTokenOuSemProva() throws {
        let token = try json(AppMessage.identify(.token("eyJ.abc.def")).script())
        #expect((token["data"] as? [String: Any])?["identityToken"] as? String == "eyJ.abc.def")

        let user = BearsoupUser(id: "42", email: "ana@acme.com")
        let loose = try json(AppMessage.identify(.user(user)).script())
        let data = try #require((loose["data"] as? [String: Any])?["user"] as? [String: Any])
        #expect(data["id"] as? String == "42")
        #expect(data["email"] as? String == "ana@acme.com")
        #expect(data["name"] == nil)
    }

    @Test func textoDaPessoaNaoViraCodigo() throws {
        let evil = "</script>\"); alert(1); (\"\u{2028}"
        let target = OpenTarget(message: evil, page: [:])
        let message = try json(AppMessage.open(target).script())
        #expect((message["data"] as? [String: Any])?["message"] as? String == evil)
    }

    @Test func fecharESairNaoLevamDados() throws {
        #expect(try json(AppMessage.closed.script())["bearsoup"] as? String == "closed")
        let logout = try json(AppMessage.logout.script())
        #expect(logout["bearsoup"] as? String == "logout")
        #expect(logout["data"] == nil)
    }
}

@Suite("Push")
struct PushTests {
    /// A profile like Xcode's: the signature's binary bytes around the plist.
    private func provision(aps: String?) -> Data {
        let entitlements = aps.map { "<key>aps-environment</key><string>\($0)</string>" } ?? ""
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>Name</key><string>Équipe</string>\
        <key>Entitlements</key><dict>\(entitlements)</dict></dict></plist>
        """
        return Data([0x30, 0x82, 0xFF, 0x00]) + Data(plist.utf8) + Data([0xA0, 0x00, 0x31])
    }

    @Test func leOAmbienteDoPerfil() {
        #expect(PushEnvironment(provision: provision(aps: "development")) == .sandbox)
        #expect(PushEnvironment(provision: provision(aps: "production")) == .production)
        // App Store builds have no profile; a profile without push also goes to
        // production.
        #expect(PushEnvironment(provision: nil) == .production)
        #expect(PushEnvironment(provision: provision(aps: nil)) == .production)
        #expect(PushEnvironment(provision: Data("lixo".utf8)) == .production)
    }

    @Test func mandaOTokenEmHexadecimal() throws {
        let device = PushDevice(token: Data([0x00, 0xAB, 0x10, 0xFF]), environment: .sandbox)
        #expect(device.token == "00ab10ff")
        let script = try AppMessage.push(device).script()
        #expect(script.contains(#"{"bearsoup":"push","data":{"environment":"sandbox","platform":"ios","token":"00ab10ff"}}"#))
    }

    @Test func achaAConversaSoNoPushDoBearsoup() {
        let id = "0B8E4A52-2F0F-4F7E-8F43-5F0A5A0F7A10"
        #expect(PushPayload.conversation(in: ["bearsoup": ["conversation": id]]) == id.lowercased())
        #expect(PushPayload.conversation(in: ["bearsoup": ["conversation": "../x"]]) == nil)
        #expect(PushPayload.conversation(in: ["aps": ["alert": "Oi"]]) == nil)
    }

    @Test func abreAConversaDoPush() throws {
        let target = OpenTarget(conversation: "abc", page: [:])
        #expect(try AppMessage.open(target).script().contains(#""conversation":"abc""#))
    }
}
