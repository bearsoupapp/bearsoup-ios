import os
import UIKit
import WebKit

let log = Logger(subsystem: "app.bearsoup.sdk", category: "Bearsoup")

/// The window in use, in a SwiftUI app too.
@MainActor
func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes
        .filter { $0.activationState == .foregroundActive }
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
        ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
}

/// A project's conversation: a single WebView, created when first needed and
/// kept alive, so the unread counter keeps going with the conversation closed.
@MainActor
final class ChatSession: NSObject {
    let address: ChatAddress
    /// One per project: if the app switches projects, the flag doesn't carry
    /// over to the other.
    private let knownKey: String

    private(set) var webView: WKWebView?
    private var isReady = false
    private var waiting: [AppMessage] = []
    /// Resent on every page load, as the website does on every page it opens.
    private(set) var identity: Identity?
    /// Also on every load: the page registers the device with its own session.
    private(set) var pushDevice: PushDevice?

    private(set) var unreadCount = 0
    var onUnreadChange: ((Int) -> Void)?
    /// Around the page: the same as its own, light or dark. The system's until
    /// the page says which one it is.
    private(set) var backgroundColor: UIColor = .systemBackground
    var onBackgroundChange: ((UIColor) -> Void)?
    /// The page asked to close (the "Fechar" button or Esc on a keyboard).
    var onCloseRequest: (() -> Void)?
    /// Where to show what needs a screen: the share sheet for an attachment.
    var presenter: (() -> UIViewController?)?

    private var downloads: [ObjectIdentifier: URL] = [:]

    init(address: ChatAddress, defaults: UserDefaults = .standard) {
        self.address = address
        knownKey = "app.bearsoup.known.\(address.base.absoluteString)"
        self.defaults = defaults
        super.init()
    }

    private let defaults: UserDefaults

    /// Has chatted on this device before.
    var isKnown: Bool { defaults.bool(forKey: knownKey) }

    // MARK: - Page

    /// Creates the WebView and loads the conversation, if not loaded yet.
    @discardableResult
    func mount() -> WKWebView {
        if let webView { return webView }
        if let activation {
            NotificationCenter.default.removeObserver(activation)
            self.activation = nil
        }
        let configuration = WKWebViewConfiguration()
        // The visitor token lives in the page's localStorage: it has to last.
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(WeakHandler(self), name: "bearsoup")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // The recognizer that delays touches to check for a scroll crashes (nil
        // in a UIKit NSArray) on a WebView created before the chat screen. In a
        // conversation, touches can respond right away; scrolling is unchanged.
        webView.scrollView.delaysContentTouches = false
        webView.isOpaque = false
        webView.backgroundColor = backgroundColor
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        self.webView = webView
        load()
        return webView
    }

    private func load() {
        isReady = false
        webView?.load(URLRequest(url: address.chatURL))
    }

    func send(_ message: AppMessage) {
        if isReady { run(message) } else { waiting.append(message) }
        prepare()
    }

    /// Loads the conversation as soon as the app is active. Calling identify in
    /// the App's init or in didFinishLaunching doesn't pay for WebKit at launch:
    /// until then, messages wait in the queue.
    func prepare() {
        guard webView == nil, activation == nil else { return }
        if UIApplication.shared.applicationState == .active {
            mount()
            return
        }
        activation = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let activation = self.activation {
                    NotificationCenter.default.removeObserver(activation)
                }
                self.activation = nil
                self.mount()
            }
        }
    }

    private var activation: NSObjectProtocol?

    private func run(_ message: AppMessage) {
        do {
            webView?.evaluateJavaScript(try message.script())
        } catch {
            log.error("[Bearsoup] could not encode a message: \(error.localizedDescription)")
        }
    }

    // MARK: - Person

    func identify(_ identity: Identity) {
        self.identity = identity
        send(.identify(identity))
    }

    /// Doesn't load the conversation just for this: someone who never chatted
    /// has nothing to receive. It goes on the next load, if there is one.
    func setPushDevice(_ device: PushDevice) {
        guard device != pushDevice else { return }
        pushDevice = device
        if webView != nil { send(.push(device)) }
    }

    func logout() {
        identity = nil
        // No page and no past conversation: nothing in there to forget.
        if webView != nil || isKnown { send(.logout) }
        defaults.removeObject(forKey: knownKey)
        setUnread(0)
    }

    private func setUnread(_ count: Int) {
        guard count != unreadCount else { return }
        unreadCount = count
        onUnreadChange?(count)
    }

    fileprivate func receive(_ message: PageMessage) {
        switch message {
        case .ready:
            isReady = true
            // The page reloaded: what it knew about the person stayed in the old
            // one.
            let pending = waiting.filter {
                switch $0 {
                case .identify, .push: return false
                default: return true
                }
            }
            waiting = []
            if let identity { run(.identify(identity)) }
            if let pushDevice { run(.push(pushDevice)) }
            pending.forEach(run)
        case .close:
            onCloseRequest?()
        case .unread(let count):
            setUnread(count)
        case .known(let value):
            if value { defaults.set(true, forKey: knownKey) } else { defaults.removeObject(forKey: knownKey) }
        case .warning(let code):
            log.warning("[Bearsoup] \(explain(warning: code), privacy: .public)")
        case .theme(let isDark):
            // #1c1917, as in the page's stylesheet.
            backgroundColor = isDark
                ? UIColor(red: 28 / 255, green: 25 / 255, blue: 23 / 255, alpha: 1)
                : .white
            webView?.backgroundColor = backgroundColor
            onBackgroundChange?(backgroundColor)
        }
    }
}

// MARK: - Bridge to the page

/// WKUserContentController holds the handler strongly: this middleman keeps
/// the session from never being released.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var session: ChatSession?
    init(_ session: ChatSession) { self.session = session }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        MainActor.assumeIsolated {
            guard let session else { return }
            // Only our page talks to the app, never a site opened by mistake.
            let origin = message.frameInfo.securityOrigin
            var components = URLComponents()
            components.scheme = origin.protocol
            components.host = origin.host
            if origin.port != 0 { components.port = origin.port }
            guard message.frameInfo.isMainFrame,
                  let url = components.url,
                  session.address.isOwn(url),
                  let parsed = PageMessage(body: message.body)
            else { return }
            session.receive(parsed)
        }
    }
}

// MARK: - Navigation

extension ChatSession: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if action.shouldPerformDownload { return decisionHandler(.download) }
        let isMainFrame = action.targetFrame?.isMainFrame ?? true
        switch address.policy(for: url, isMainFrame: isMainFrame) {
        case .allow:
            decisionHandler(.allow)
        case .openOutside:
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
        case .ignore:
            decisionHandler(.cancel)
        }
    }

    /// target="_blank" and window.open: the conversation doesn't open another
    /// window.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url,
           address.policy(for: url, isMainFrame: true) != .ignore {
            UIApplication.shared.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// The system killed the page (memory): load again, without losing the
    /// queue.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        load()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        log.warning("[Bearsoup] chat failed to load: \(error.localizedDescription, privacy: .public)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        log.warning("[Bearsoup] chat failed to load: \(error.localizedDescription, privacy: .public)")
    }
}

// MARK: - Attachments

extension ChatSession: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        // One folder per download: two attachments with the same name don't
        // overwrite each other.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Bearsoup", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let name = (suggestedFilename as NSString).lastPathComponent
        let file = folder.appendingPathComponent(name.isEmpty ? "file" : name)
        downloads[ObjectIdentifier(download)] = file
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: ObjectIdentifier(download)),
              let presenter = presenter?()
        else { return }
        // Share: save to Files, open in another app, print.
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = presenter.view
        share.popoverPresentationController?.sourceRect = CGRect(
            x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0
        )
        presenter.present(share, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        log.warning("[Bearsoup] attachment download failed: \(error.localizedDescription, privacy: .public)")
    }
}
