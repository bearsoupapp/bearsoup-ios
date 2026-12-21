import Foundation

// A conversa é a página /widget do help center, a mesma do chat dos sites. Este
// arquivo é o protocolo com ela, sem UIKit, para os testes rodarem sem tela.
// O lado da página está em apps/helpcenter/app/widget/protocol.ts.

/// Para onde vai a conversa e com que idioma.
struct ChatAddress: Equatable {
    let base: URL
    let locale: String?

    /// `project` é o slug do projeto; `host`, o help center num domínio próprio
    /// ou em desenvolvimento (`http://acme.localhost:3001`).
    init?(project: String, host: URL?, locale: String?) {
        if let host {
            guard let scheme = host.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  host.host != nil
            else { return nil }
            base = host
        } else {
            let slug = project.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !slug.isEmpty,
                  slug.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  let url = URL(string: "https://\(slug).bearsoup.app")
            else { return nil }
            base = url
        }
        self.locale = locale
    }

    /// A página da conversa, no modo do SDK.
    var chatURL: URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = "/widget"
        components.queryItems = [URLQueryItem(name: "app", value: "ios")]
        if let locale, !locale.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "locale", value: locale))
        }
        return components.url!
    }

    /// Endereço do próprio help center: a página e o que ela carrega.
    func isOwn(_ url: URL) -> Bool {
        url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && url.port == base.port
    }
}

/// O que fazer com uma navegação da WebView.
enum LinkPolicy: Equatable {
    /// Fica na conversa.
    case allow
    /// Abre fora do app: no Safari, ou no app do link (mailto:, tel:).
    case openOutside
    /// Ignora: esquema que não leva a lugar nenhum para quem está no chat.
    case ignore
}

extension ChatAddress {
    /// A conversa só navega dentro do help center. Link de artigo para outro
    /// site abre no Safari, e nenhum outro site roda dentro do app.
    func policy(for url: URL, isMainFrame: Bool) -> LinkPolicy {
        switch url.scheme?.lowercased() {
        case "about", "blob", "data":
            return .allow
        case "http", "https":
            if isOwn(url) && (!isMainFrame || url.path.hasPrefix("/widget")) {
                return .allow
            }
            return isMainFrame ? .openOutside : .ignore
        case "mailto", "tel", "sms":
            return .openOutside
        default:
            return .ignore
        }
    }
}

/// Mensagens da página para o app.
enum PageMessage: Equatable {
    case ready
    case close
    case unread(Int)
    /// Já conversou neste aparelho: vale carregar a conversa no próximo início
    /// para o contador de não lidas.
    case known(Bool)
    case warning(String)

    /// Null no que não reconhecemos. Nada daqui vira código.
    init?(body: Any) {
        guard let body = body as? [String: Any],
              let type = body["bearsoup"] as? String
        else { return nil }
        let data = body["data"]
        switch type {
        case "ready": self = .ready
        case "close": self = .close
        case "unread":
            let count = (data as? NSNumber)?.intValue ?? 0
            self = .unread(max(0, count))
        case "known": self = .known((data as? Bool) == true)
        case "warning":
            let code = (data as? String) ?? "unknown"
            self = .warning(String(code.prefix(100)))
        default: return nil
        }
    }
}

/// O que abrir junto com a conversa.
struct OpenTarget: Encodable, Equatable {
    /// Uma conversa da pessoa, como a do push que ela tocou.
    var conversation: String?
    var article: String?
    var about: String?
    var message: String?
    /// Onde a pessoa está no app, para o time e para a IA.
    var page: [String: String]
}

/// Quem é a pessoa: com token (provado pelo servidor do app) ou solto.
enum Identity: Equatable {
    case token(String)
    case user(BearsoupUser)
}

extension Identity: Encodable {
    private enum Keys: String, CodingKey { case identityToken, user }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .token(let token): try container.encode(token, forKey: .identityToken)
        case .user(let user): try container.encode(user, forKey: .user)
        }
    }
}

/// Para qual APNs vai o push deste aparelho.
enum PushEnvironment: String, Encodable {
    /// App instalado pelo Xcode.
    case sandbox
    /// App Store, TestFlight e Ad Hoc.
    case production

    /// O `aps-environment` do perfil que veio no app. Sem perfil é App Store.
    init(provision: Data?) {
        guard let provision,
              let start = provision.range(of: Data("<?xml".utf8)),
              let end = provision.range(of: Data("</plist>".utf8), in: start.upperBound..<provision.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: provision.subdata(in: start.lowerBound..<end.upperBound), format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else {
            self = .production
            return
        }
        self = entitlements["aps-environment"] as? String == "development" ? .sandbox : .production
    }
}

/// O celular do app, como a página registra na API.
struct PushDevice: Encodable, Equatable {
    let platform = "ios"
    let token: String
    let environment: PushEnvironment

    init(token: Data, environment: PushEnvironment) {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
    }
}

/// O que o push do Bearsoup traz além do texto.
enum PushPayload {
    /// A conversa do push, ou nil se não é do Bearsoup.
    static func conversation(in userInfo: [AnyHashable: Any]) -> String? {
        guard let data = userInfo["bearsoup"] as? [String: Any],
              let id = data["conversation"] as? String,
              UUID(uuidString: id) != nil
        else { return nil }
        return id.lowercased()
    }
}

/// Mensagens do app para a página.
enum AppMessage {
    case open(OpenTarget)
    case closed
    case identify(Identity)
    case push(PushDevice)
    case logout

    /// Uma chamada de JavaScript. JSON é literal válido em JavaScript, então o
    /// texto da pessoa não vira código.
    func script() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json: Data
        switch self {
        case .open(let target): json = try encoder.encode(Envelope(bearsoup: "open", data: target))
        case .identify(let identity): json = try encoder.encode(Envelope(bearsoup: "identify", data: identity))
        case .push(let device): json = try encoder.encode(Envelope(bearsoup: "push", data: device))
        case .closed: json = try encoder.encode(Envelope<Empty>(bearsoup: "closed", data: nil))
        case .logout: json = try encoder.encode(Envelope<Empty>(bearsoup: "logout", data: nil))
        }
        let literal = String(decoding: json, as: UTF8.self)
        return "window.bearsoupApp && window.bearsoupApp(\(literal));"
    }

    private struct Envelope<T: Encodable>: Encodable {
        let bearsoup: String
        let data: T?
    }

    private struct Empty: Encodable {}
}

/// Avisos da página, explicados para quem está instalando (em inglês, como os
/// do widget.js: vão para o console do Xcode de qualquer cliente).
func explain(warning code: String) -> String {
    switch code {
    case "plan_required":
        return "This project's plan does not include the mobile SDK. See Settings > Plan in the Bearsoup dashboard."
    case "not_found":
        return "Project not found. Check the slug passed to Bearsoup.configure(project:)."
    case "invalid_identity":
        return "The identityToken was rejected: check its signature and expiry (exp). The person continued as an anonymous visitor."
    default:
        return code
    }
}
