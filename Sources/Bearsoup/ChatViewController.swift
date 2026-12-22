import UIKit
import WebKit

/// The chat screen: the session's WebView, with a spinner until it loads. The
/// WebView goes back to the session on close and stays alive for next time.
@MainActor
final class ChatViewController: UIViewController {
    private let session: ChatSession
    private let target: OpenTarget
    /// Called once, when the screen goes away (close, swipe down).
    var onDismiss: (() -> Void)?

    private let spinner = UIActivityIndicatorView(style: .medium)
    private var loadingObservation: NSKeyValueObservation?

    init(session: ChatSession, target: OpenTarget) {
        self.session = session
        self.target = target
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = session.backgroundColor
        session.onBackgroundChange = { [weak self] in self?.view.backgroundColor = $0 }

        let webView = session.mount()
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        // The page draws its own header: only the top and side safe areas are
        // left out; at the bottom, the text field follows the keyboard.
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        // WebKit notifies on the main thread.
        loadingObservation = webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] _, change in
            let isLoading = change.newValue == true
            MainActor.assumeIsolated {
                if isLoading { self?.spinner.startAnimating() } else { self?.spinner.stopAnimating() }
            }
        }
    }

    /// Only with the screen in the window: on open, the page focuses the text
    /// field.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasOpened else { return }
        hasOpened = true
        session.send(.open(target))
    }

    private var hasOpened = false

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || navigationController?.isBeingDismissed == true || isMovingFromParent
        else { return }
        loadingObservation = nil
        session.onBackgroundChange = nil
        session.send(.closed)
        onDismiss?()
        onDismiss = nil
    }
}
