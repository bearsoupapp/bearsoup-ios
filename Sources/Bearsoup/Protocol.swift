import Foundation

// The conversation is the help center's /widget page, the same as the website
// chat. This file is the protocol with it, without UIKit, so tests run without
// a screen. The page's side is in apps/helpcenter/app/widget/protocol.ts.

/// Where the conversation goes and in which language.
struct ChatAddress: Equatable {
    let base: URL
    let locale: String?

    /// `project` is the project's slug; `host`, the help center on a custom
    /// domain or in development (`http://acme.localhost:3001`).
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

    /// The conversation page, in SDK mode.
    var chatURL: URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = "/widget"
        components.queryItems = [URLQueryItem(name: "app", value: "ios")]
        if let locale, !locale.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "locale", value: locale))
        }
        return components.url!
    }

    /// An address on the help center itself: the page and what it loads.
    func isOwn(_ url: URL) -> Bool {
        url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && url.port == base.port
    }
}

/// What to do with a WebView navigation.
enum LinkPolicy: Equatable {
    /// Stays in the conversation.
    case allow
    /// Opens outside the app: in Safari, or in the link's app (mailto:, tel:).
    case openOutside
    /// Ignored: a scheme that leads nowhere for someone in the chat.
    case ignore
}

extension ChatAddress {
    /// The conversation only navigates within the help center. An article link
    /// to another site opens in Safari, and no other site runs inside the app.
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

/// Messages from the page to the app.
enum PageMessage: Equatable {
    case ready
    case close
    case unread(Int)
    /// Has chatted on this device: worth loading the conversation on the next
    /// launch for the unread counter.
    case known(Bool)
    case warning(String)
    /// Whether the page is dark, for the color around it.
    case theme(isDark: Bool)

    /// Nil for anything we don't recognize. Nothing here becomes code.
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
        case "theme":
            guard let theme = data as? String, theme == "dark" || theme == "light" else { return nil }
            self = .theme(isDark: theme == "dark")
        default: return nil
        }
    }
}

/// What to open along with the conversation.
struct OpenTarget: Encodable, Equatable {
    /// One of the person's conversations, such as the one from the push they
    /// tapped.
    var conversation: String?
    var article: String?
    var about: String?
    var message: String?
    /// Where the person is in the app, for the team and the AI.
    var page: [String: String]
}

/// Who the person is: verified with a token from the app's server, or unverified.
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

/// Which APNs this device's pushes go to.
enum PushEnvironment: String, Encodable {
    /// App installed from Xcode.
    case sandbox
    /// App Store, TestFlight and Ad Hoc.
    case production

    /// The `aps-environment` of the profile the app shipped with. No profile
    /// means App Store.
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

/// The app's phone, as the page registers it with the API.
struct PushDevice: Encodable, Equatable {
    let platform = "ios"
    let token: String
    let environment: PushEnvironment

    init(token: Data, environment: PushEnvironment) {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        self.environment = environment
    }
}

/// What a Bearsoup push carries besides the text.
enum PushPayload {
    /// The push's conversation, or nil if it isn't from Bearsoup.
    static func conversation(in userInfo: [AnyHashable: Any]) -> String? {
        guard let data = userInfo["bearsoup"] as? [String: Any],
              let id = data["conversation"] as? String,
              UUID(uuidString: id) != nil
        else { return nil }
        return id.lowercased()
    }
}

/// Messages from the app to the page.
enum AppMessage {
    case open(OpenTarget)
    case closed
    case identify(Identity)
    case push(PushDevice)
    case logout

    /// A JavaScript call. JSON is a valid JavaScript literal, so the person's
    /// text never becomes code.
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

/// Warnings from the page, explained for whoever is integrating (in English,
/// like widget.js's: they go to the Xcode console of any customer).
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
