import UIKit
import MixinClient
import MixinFoundation
import WebKit
import SafariServices

final class BuyTokenWebViewController: PopupTitledWebViewController {
    
    let session: SignedInSession
    
    private let currencyCode: String
    private let context: MixinWebContext
    
    private var isMessageHandlerAdded = true
    
    private lazy var messageHandler = WebViewMessageHandler(delegate: self, session: session)
    
    init(session: SignedInSession, currencyCode: String, tokenSymbol: String, url: URL) {
        self.session = session
        self.currencyCode = currencyCode
        self.context = MixinWebContext(conversationID: "", initialURL: url)
        super.init(
            title: R.string.localizable.buy_asset(tokenSymbol),
            subtitle: nil,
            url: url
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        MixinLogger.debug(category: "BuyToken", message: "WebViewController deinited")
    }
    
    override func replaceWebView(configuration: WKWebViewConfiguration) {
        configuration.allowsInlineMediaPlayback = true
        for name in WebViewMessageHandler.Name.allCases.map(\.rawValue) {
            configuration.userContentController.add(messageHandler, name: name)
        }
        configuration.applicationNameForUserAgent = MixinWebContext.applicationNameForUserAgent
        super.replaceWebView(configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isMessageHandlerAdded {
            for name in WebViewMessageHandler.Name.allCases.map(\.rawValue) {
                webView.configuration.userContentController.add(messageHandler, name: name)
            }
            isMessageHandlerAdded = true
        }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let webView, isMessageHandlerAdded {
            let controller = webView.configuration.userContentController
            WebViewMessageHandler.Name.allCases.map(\.rawValue)
                .forEach(controller.removeScriptMessageHandler(forName:))
            isMessageHandlerAdded = false
        }
    }
    
}

extension BuyTokenWebViewController: WKNavigationDelegate {
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // Buying is presented modally, so it has a presenter rather than a parent.
        let isPresented = presentingViewController != nil && !isBeingDismissed
        if isViewLoaded && isPresented,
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
        } else if let url = MixinURL(url: url), case .codes(let code) = url {
            // Cancel the authorization request when the web view is no longer visible, usually because the user closed it.
            // `declineAuthorization` sends an empty list of scopes to cancel the request.
            Task { [session] in
                do {
                    try await session.client.http.declineAuthorization(codeID: code)
                } catch {
                    session.client.logs.reportWalletError(error, category: "BuyTokenWebViewController")
                }
            }
            decisionHandler(.cancel)
        } else {
            decisionHandler(.cancel)
        }
    }
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(.allow)
    }
    
}

extension BuyTokenWebViewController: WKUIDelegate {
    
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if prompt == WebViewMessageHandler.Name.mixinContext.rawValue + ".getContext()" {
            completionHandler(context.appContextString(currencyCode: currencyCode))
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
        for name in WebViewMessageHandler.Name.allCases.map(\.rawValue) {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: name)
        }
        replaceWebView(configuration: configuration)
        self.webView.load(navigationAction.request)
        return nil
    }
    
}

extension BuyTokenWebViewController: WebViewMessageHandler.Delegate {
    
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
        case let .getAssets(assetIDs, callback):
            let failureCallback = "\(callback)('[]');"
            guard !assetIDs.isEmpty, assetIDs.allSatisfy(UUID.isValidLowercasedUUIDString) else {
                webView.evaluateJavaScript(failureCallback)
                return
            }
            Task { [session] in
                do {
                    let tokens = try await session.client.tokens.fetchAppTokens(AppToken.self, ids: assetIDs)
                    let data = try JSONEncoder.default.encode(tokens)
                    let assets = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "'", with: "\\'")
                    webView.evaluateJavaScript("\(callback)('\(assets)');", completionHandler: nil)
                } catch {
                    webView.evaluateJavaScript(failureCallback, completionHandler: nil)
                }
            }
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
