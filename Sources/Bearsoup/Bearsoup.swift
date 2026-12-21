import UIKit
import UserNotifications

/// The Bearsoup chat for iOS apps.
///
/// ```swift
/// // At launch:
/// Bearsoup.configure(project: "acme")
///
/// // After sign-in, with a token your server signed:
/// Bearsoup.identify(token: identityToken)
///
/// // From a "Help" button:
/// Bearsoup.present()
///
/// // On sign-out:
/// Bearsoup.logout()
/// ```
///
/// The chat is the same conversation as your website's widget, with the same
/// look, AI and team, so changes in the dashboard reach the app right away.
@MainActor
public enum Bearsoup {
    /// The SDK version.
    public static let version = "0.1.0"

    /// Posted on the main thread when ``unreadCount`` changes.
    public static let unreadCountDidChangeNotification = Notification.Name("BearsoupUnreadCountDidChange")

    private static var session: ChatSession?
    private static weak var presented: ChatViewController?

    // MARK: - Setup

    /// Points the SDK at your project. Call it once at launch, before the other
    /// methods.
    ///
    /// - Parameters:
    ///   - project: Your project's slug, as in `acme.bearsoup.app`.
    ///   - host: Your help center's address, if it has a custom domain, such as
    ///     `https://help.acme.com`. By default, `https://<project>.bearsoup.app`.
    ///   - locale: The chat's language, such as "pt-BR". By default, the app's.
    public static func configure(project: String, host: URL? = nil, locale: String? = nil) {
        guard let address = ChatAddress(project: project, host: host, locale: locale) else {
            log.error("[Bearsoup] invalid project \"\(project, privacy: .public)\" or host: the chat is off.")
            return
        }
        if session?.address == address { return }
        presented?.dismiss(animated: false)
        let session = ChatSession(address: address)
        session.onUnreadChange = { _ in
            NotificationCenter.default.post(name: unreadCountDidChangeNotification, object: nil)
        }
        session.onCloseRequest = { dismiss() }
        session.presenter = { presented ?? topViewController() }
        self.session = session
        // Whoever has chatted here sees, on the app's own button, what arrived
        // while they were away.
        if session.isKnown { session.prepare() }
    }

    // MARK: - Who is chatting

    /// Identifies a signed-in person with a token signed by your server. Only
    /// this proves who they are: they see their conversations from any device,
    /// and your team sees them as verified.
    ///
    /// The token is an HS256 JWT your server signs with the project's identity
    /// key (Settings > Chat widget > Recognize signed-in customers), the same
    /// one the website widget uses. Call this again whenever the person changes.
    public static func identify(token: String) {
        guard let session = configured() else { return }
        session.identify(.token(token))
    }

    /// Tells your team who is chatting, without proof. See ``BearsoupUser``.
    public static func identify(user: BearsoupUser) {
        guard let session = configured() else { return }
        session.identify(.user(user))
    }

    /// Forgets the person on this device. Call it when they sign out, so the
    /// next person doesn't see their conversations.
    public static func logout() {
        guard let session = configured() else { return }
        presented?.dismiss(animated: true)
        session.logout()
    }

    // MARK: - Showing the chat

    /// Opens the chat.
    ///
    /// - Parameters:
    ///   - viewController: Where to present it. By default, the app's topmost
    ///     screen, which also works from SwiftUI.
    ///   - article: The slug of a help center article to show.
    ///   - message: Text to put in the message field for the person to send.
    ///   - about: The slug of the article that a new conversation is about.
    ///   - screen: Where the person is in your app, for your team and the AI.
    ///     By default, the title of the current screen.
    public static func present(
        from viewController: UIViewController? = nil,
        article: String? = nil,
        message: String? = nil,
        about: String? = nil,
        screen: String? = nil
    ) {
        open(
            from: viewController,
            target: OpenTarget(article: article, about: about, message: message, page: [:]),
            screen: screen
        )
    }

    private static func open(from viewController: UIViewController?, target: OpenTarget, screen: String?) {
        guard let session = configured() else { return }
        // Already open: only change what it shows, such as another push's
        // conversation.
        if presented != nil {
            if target.conversation != nil { session.send(.open(target)) }
            return
        }
        guard let presenter = viewController ?? topViewController() else {
            log.error("[Bearsoup] no screen to present the chat from.")
            return
        }
        let title = screen ?? presenter.navigationItem.title ?? presenter.title
        let target = OpenTarget(
            conversation: target.conversation,
            article: target.article,
            about: target.about,
            message: target.message,
            page: title.map { ["screen": String($0.prefix(500))] } ?? [:]
        )
        let chat = ChatViewController(session: session, target: target)
        chat.modalPresentationStyle = .pageSheet
        if let sheet = chat.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = false
        }
        presented = chat
        presenter.present(chat, animated: true)
    }

    // MARK: - Push notifications

    /// Sends replies from the AI and your team to this device as push
    /// notifications. Call it from
    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    ///
    /// Pushes go out with the APNs key in the dashboard (Settings › Channels ›
    /// iOS app). Builds installed from Xcode use the APNs sandbox; App Store,
    /// TestFlight and Ad Hoc builds use production. The SDK reads which one
    /// from the app's provisioning profile.
    public static func setDeviceToken(_ deviceToken: Data) {
        guard let session = configured() else { return }
        session.setPushDevice(PushDevice(token: deviceToken, environment: pushEnvironment))
    }

    /// Whether a notification came from Bearsoup. Safe to call from any
    /// thread, like the `UNUserNotificationCenterDelegate` methods.
    public nonisolated static func isBearsoupNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        PushPayload.conversation(in: userInfo) != nil
    }

    /// Opens the conversation of a Bearsoup notification the person tapped.
    /// Call it from `userNotificationCenter(_:didReceive:)`; safe from any
    /// thread. Returns false, doing nothing, for notifications that aren't
    /// from Bearsoup.
    @discardableResult
    public nonisolated static func handleNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let conversation = PushPayload.conversation(in: userInfo) else { return false }
        Task { @MainActor in
            // Tapped with the app closed: the window doesn't exist yet.
            whenActive {
                open(from: nil, target: OpenTarget(conversation: conversation, page: [:]), screen: nil)
            }
        }
        return true
    }

    /// How to show a Bearsoup notification that arrives with the app open:
    /// nothing while the chat is on screen, a banner otherwise. Return it from
    /// `userNotificationCenter(_:willPresent:)`.
    public nonisolated static func presentationOptions() async -> UNNotificationPresentationOptions {
        await MainActor.run { isPresented } ? [] : [.banner, .list, .sound]
    }

    /// Read once: the profile doesn't change while the app is open.
    private static let pushEnvironment: PushEnvironment = {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        return PushEnvironment(provision: url.flatMap { try? Data(contentsOf: $0) })
        #endif
    }()

    private static var whileInactive: [@MainActor () -> Void] = []
    private static var activation: NSObjectProtocol?

    private static func whenActive(_ action: @escaping @MainActor () -> Void) {
        if UIApplication.shared.applicationState == .active, keyWindow() != nil {
            action()
            return
        }
        whileInactive.append(action)
        guard activation == nil else { return }
        activation = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if let activation { NotificationCenter.default.removeObserver(activation) }
                activation = nil
                let actions = whileInactive
                whileInactive = []
                actions.forEach { $0() }
            }
        }
    }

    /// Closes the chat, if it is open.
    public static func dismiss() {
        presented?.dismiss(animated: true)
    }

    /// Whether the chat is on screen.
    public static var isPresented: Bool { presented != nil }

    /// Replies the person hasn't read yet, for a badge on your help button.
    /// Updates while the app is open; observe
    /// ``unreadCountDidChangeNotification`` to follow it.
    public static var unreadCount: Int { session?.unreadCount ?? 0 }

    // MARK: - Internals

    private static func configured() -> ChatSession? {
        if session == nil {
            log.error("[Bearsoup] call Bearsoup.configure(project:) first.")
        }
        return session
    }

    private static func topViewController() -> UIViewController? {
        var top = keyWindow()?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}
