import os
import UIKit
import WebKit

let log = Logger(subsystem: "app.bearsoup.sdk", category: "Bearsoup")

/// A janela em uso, também num app SwiftUI.
@MainActor
func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes
        .filter { $0.activationState == .foregroundActive }
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
        ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
}

/// A conversa de um projeto: uma WebView só, criada na primeira necessidade e
/// mantida viva, para o contador de não lidas seguir com a conversa fechada.
@MainActor
final class ChatSession: NSObject {
    let address: ChatAddress
    /// Uma por projeto: se o app trocar de projeto, a marca não vale para o outro.
    private let knownKey: String

    private(set) var webView: WKWebView?
    private var isReady = false
    private var waiting: [AppMessage] = []
    /// Reenviada a cada carga da página, como o site faz a cada página aberta.
    private(set) var identity: Identity?
    /// Também a cada carga: a página registra o aparelho com a sessão dela.
    private(set) var pushDevice: PushDevice?

    private(set) var unreadCount = 0
    var onUnreadChange: ((Int) -> Void)?
    /// A página pediu para fechar (botão "Fechar" ou Esc num teclado).
    var onCloseRequest: (() -> Void)?
    /// Onde mostrar o que precisa de tela: o compartilhar de um anexo.
    var presenter: (() -> UIViewController?)?

    private var downloads: [ObjectIdentifier: URL] = [:]

    init(address: ChatAddress, defaults: UserDefaults = .standard) {
        self.address = address
        knownKey = "app.bearsoup.known.\(address.base.absoluteString)"
        self.defaults = defaults
        super.init()
    }

    private let defaults: UserDefaults

    /// Já conversou neste aparelho.
    var isKnown: Bool { defaults.bool(forKey: knownKey) }

    // MARK: - Página

    /// Cria a WebView e carrega a conversa, se ainda não carregou.
    @discardableResult
    func mount() -> WKWebView {
        if let webView { return webView }
        if let activation {
            NotificationCenter.default.removeObserver(activation)
            self.activation = nil
        }
        let configuration = WKWebViewConfiguration()
        // O token do visitante fica no localStorage da página: precisa durar.
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(WeakHandler(self), name: "bearsoup")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // O reconhecedor que segura o toque para ver se é rolagem quebra (nil
        // num NSArray do UIKit) na WebView criada antes da tela da conversa.
        // Numa conversa o toque pode responder na hora; a rolagem segue igual.
        webView.scrollView.delaysContentTouches = false
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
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

    /// Carrega a conversa assim que o app estiver ativo. Quem chama identify no
    /// init do App ou no didFinishLaunching não paga o WebKit na abertura: até
    /// lá, as mensagens esperam na fila.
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

    // MARK: - Pessoa

    func identify(_ identity: Identity) {
        self.identity = identity
        send(.identify(identity))
    }

    /// Não carrega a conversa só por isso: quem nunca conversou não tem o que
    /// receber. Vai na próxima carga, se houver.
    func setPushDevice(_ device: PushDevice) {
        guard device != pushDevice else { return }
        pushDevice = device
        if webView != nil { send(.push(device)) }
    }

    func logout() {
        identity = nil
        // Sem página e sem conversa antiga, não há o que esquecer lá dentro.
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
            // A página recarregou: o que ela sabia da pessoa ficou na anterior.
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
        }
    }
}

// MARK: - Ponte com a página

/// O WKUserContentController segura o handler com força: este intermediário
/// evita que a sessão nunca seja liberada.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var session: ChatSession?
    init(_ session: ChatSession) { self.session = session }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        MainActor.assumeIsolated {
            guard let session else { return }
            // Só a nossa página fala com o app, nunca um site aberto por engano.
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

// MARK: - Navegação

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

    /// target="_blank" e window.open: a conversa não abre outra janela.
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

    /// O sistema encerrou a página (memória): carrega de novo, sem perder a fila.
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

// MARK: - Anexos

extension ChatSession: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        // Uma pasta por download: dois anexos com o mesmo nome não se apagam.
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
        // Compartilhar: salvar em Arquivos, abrir em outro app, imprimir.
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
