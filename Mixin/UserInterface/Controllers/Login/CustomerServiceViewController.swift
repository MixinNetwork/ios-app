import UIKit
import SafariServices
import WebKit
import MixinClient
import MixinFoundation

final class CustomerServiceViewController: PopupTitledWebViewController {
    
    enum Environment {
        case login
        case signedIn(SignedInSession, MixinWebContext)
    }
    
    private let environment: Environment
    private let presentLoginLogsOnLongPressingTitle: Bool
    private let reportingTags: [String: String]?
    
    private lazy var messageHandler: WebViewMessageHandler = {
        let session: SignedInSession? = switch environment {
        case .login:
            nil
        case let .signedIn(session, _):
            session
        }
        return WebViewMessageHandler(delegate: self, session: session)
    }()
    
    init(
        environment: Environment,
        presentLoginLogsOnLongPressingTitle: Bool,
        reportingTags: [String: String]?
    ) {
        let url: URL
        if case .signedIn(_, let context) = environment,
           var components = URLComponents(url: context.initialURL, resolvingAgainstBaseURL: true)
        {
            var queryItems: [URLQueryItem] = components.queryItems ?? []
            for item in context.additionalURLQueries {
                queryItems.append(URLQueryItem(name: item.key, value: item.value))
            }
            components.queryItems = queryItems
            url = components.url ?? context.initialURL
        } else {
            url = .customerService
        }
        
        self.environment = environment
        self.presentLoginLogsOnLongPressingTitle = presentLoginLogsOnLongPressingTitle
        self.reportingTags = reportingTags
        super.init(
            title: R.string.localizable.mixin_support(),
            subtitle: R.string.localizable.real_people_real_support(),
            url: url
        )
        MixinLogger.debug(category: "CustomerService", message: "Init \(ObjectIdentifier(self))")
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        if let controller = webView?.configuration.userContentController {
            WebViewMessageHandler.Name.allCases.map(\.rawValue)
                .forEach(controller.removeScriptMessageHandler(forName:))
        }
        MixinLogger.debug(category: "CustomerService", message: "Deinit \(ObjectIdentifier(self))")
    }
    
    static func invoke(session: SignedInSession, reportingTags: [String: String]?) {
        invoke(session: session, presentLoginLogsOnLongPressingTitle: false, reportingTags: reportingTags)
    }
    
    static func invoke(
        session: SignedInSession,
        presentLoginLogsOnLongPressingTitle: Bool,
        reportingTags: [String: String]?,
    ) {
        let router = session.urlRouter
        guard router.home != nil else {
            // PIN setup can run before the home screen is installed.
            invoke(
                presentLoginLogsOnLongPressingTitle: presentLoginLogsOnLongPressingTitle,
                reportingTags: reportingTags,
            )
            return
        }
        router.openApp(
            userID: BotUserID.mixinSafe,
            action: .customerService(
                presentLoginLogsOnLongPressingTitle: presentLoginLogsOnLongPressingTitle,
                reportingTags: reportingTags,
            ),
        )
    }
    
    static func invoke(
        presentLoginLogsOnLongPressingTitle: Bool = false,
        reportingTags: [String: String]?
    ) {
        let controller = CustomerServiceViewController(
            environment: .login,
            presentLoginLogsOnLongPressingTitle: presentLoginLogsOnLongPressingTitle,
            reportingTags: reportingTags,
        )
        UIApplication.shared.firstWindowScene?.keyWindow?.rootViewController?
            .presentOnTopMostPresentedController(controller, animated: true)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        if let reportingTags {
            EventReporting.report(event: .customerServiceDialog, tags: reportingTags)
        }
        if presentLoginLogsOnLongPressingTitle {
            let presentLogRecognizer = UILongPressGestureRecognizer(
                target: self,
                action: #selector(presentLog(_:))
            )
            presentLogRecognizer.minimumPressDuration = 3
            titleView.addGestureRecognizer(presentLogRecognizer)
        }
    }
    
    override func replaceWebView(configuration: WKWebViewConfiguration) {
        if let configuration = webView?.configuration {
            WebViewMessageHandler.Name.allCases.map(\.rawValue)
                .forEach(configuration.userContentController.removeScriptMessageHandler(forName:))
        }
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        for name in WebViewMessageHandler.Name.allCases.map(\.rawValue) {
            configuration.userContentController.add(messageHandler, name: name)
        }
        configuration.applicationNameForUserAgent = MixinWebContext.applicationNameForUserAgent
        super.replaceWebView(configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }
    
    @objc private func presentLog(_ sender: UILongPressGestureRecognizer) {
        switch sender.state {
        case .began:
            presentOnTopMostPresentedController(LoginLogViewController(), animated: true)
        default:
            break
        }
    }
    
}

extension CustomerServiceViewController: WKNavigationDelegate {
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let isPresented = presentingViewController != nil && !isBeingDismissed
        if case let .signedIn(session, context) = environment, isPresented,
           session.urlRouter.open(url, from: .webView(context)) || session.urlRouter.openWithdrawal(url.absoluteString) {
            decisionHandler(.cancel)
        } else if "file" == url.scheme {
            decisionHandler(.allow)
        } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.allow)
        } else if ["about:blank", "about:srcdoc"].contains(url.absoluteString.lowercased()) {
            decisionHandler(.allow)
        } else if isPresented {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        } else if parent == nil, let url = MixinURL(url: url), case .codes(let code) = url {
            // Dismissing the web view cancels any pending OAuth request.
            if case let .signedIn(session, _) = environment, UUID(uuidString: code) != nil {
                Task {
                    try? await session.client.http.declineAuthorization(codeID: code)
                }
            }
            decisionHandler(.cancel)
        } else {
            decisionHandler(.cancel)
        }
    }
    
}

extension CustomerServiceViewController: WKUIDelegate {
    
    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        if prompt == WebViewMessageHandler.Name.mixinContext.rawValue + ".getContext()", case let .signedIn(session, context) = environment {
            completionHandler(context.appContextString(currencyCode: session.client.fiatCurrency.code))
        } else {
            completionHandler("")
        }
    }
    
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // XXX: Remove those handlers to prevent app crash from adding it later
        WebViewMessageHandler.Name.allCases.map(\.rawValue)
            .forEach(configuration.userContentController.removeScriptMessageHandler(forName:))
        replaceWebView(configuration: configuration)
        return self.webView
    }
    
}

extension CustomerServiceViewController: WebViewMessageHandler.Delegate {
    
    func webViewMessageHander(_ handler: WebViewMessageHandler, didReceiveMessage message: WebViewMessageHandler.Message) {
        switch message {
        case .reloadTheme:
            break
        case .close:
            presentingViewController?.dismiss(animated: true)
        case .getTIPAddress(let callback):
            webView.evaluateJavaScript(callback)
        case .tipSign(let callback):
            webView.evaluateJavaScript(callback)
        case .getAssets(_, let callback):
            webView.evaluateJavaScript("\(callback)('[]');")
        case .web3Bridge:
            break
        case .signBotSignature(let callback):
            webView.evaluateJavaScript(callback)
        case .openInBrowser(let url):
            present(SFSafariViewController(url: url), animated: true)
        }
    }
    
    func webViewMessageHander(_ handler: WebViewMessageHandler, allowsSignBotWith appID: String) -> Bool {
        true
    }
    
    func webViewMessageHanderGetCurrentURL(_ handler: WebViewMessageHandler) -> URL? {
        webView.url
    }
    
}
