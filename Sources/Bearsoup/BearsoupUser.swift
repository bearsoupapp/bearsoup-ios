import Foundation

/// The person using your app, without proof of identity.
///
/// Anyone can make these values up on a device, so your team sees this person
/// as "unverified", and they don't see conversations from other devices. To
/// prove who they are, sign an identity token on your server and call
/// ``Bearsoup/identify(token:)`` instead.
public struct BearsoupUser: Encodable, Equatable, Sendable {
    /// The person's id in your system.
    public var id: String?
    public var email: String?
    public var name: String?
    public var phone: String?
    /// The person's language, such as "pt-BR".
    public var locale: String?

    public init(
        id: String? = nil,
        email: String? = nil,
        name: String? = nil,
        phone: String? = nil,
        locale: String? = nil
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.phone = phone
        self.locale = locale
    }
}
