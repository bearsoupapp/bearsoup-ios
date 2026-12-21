import UIKit
import WebKit

/// A tela da conversa: a WebView da sessão, com um indicador até ela carregar.
/// A WebView volta para a sessão ao fechar e segue viva para a próxima vez.
@MainActor
final class ChatViewController: UIViewController {
    private let session: ChatSession
    private let target: OpenTarget
    /// Chamado uma vez, quando a tela some (fechar, arrastar para baixo).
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
        view.backgroundColor = .systemBackground

        let webView = session.mount()
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        // A página desenha o próprio cabeçalho: só a área segura de cima e dos
        // lados fica de fora; embaixo, o campo de texto acompanha o teclado.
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
        // O WebKit avisa na thread principal.
        loadingObservation = webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] _, change in
            let isLoading = change.newValue == true
            MainActor.assumeIsolated {
                if isLoading { self?.spinner.startAnimating() } else { self?.spinner.stopAnimating() }
            }
        }
    }

    /// Só com a tela na janela: ao abrir, a página põe o foco no campo de texto.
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
        session.send(.closed)
        onDismiss?()
        onDismiss = nil
    }
}
