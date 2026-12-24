import UIKit
import WebKit
import SafariServices
import Alamofire
import MixinServices

final class MixinWebViewController: WebViewController {
    
    // Only top 2 levels of the domain are matched
    // Be careful when adding country specific SLDs into this list
    // e.g. "anything.co.uk" will be matched if "something.co.uk" is added
    // See `loadURL(url:fraudulentWarning:)` for details
    private static let fraudulentWarningDisabledDomains = [
        "mixin.one",
        "zeromesh.net",
        "mixin.zone",
        "kraken.fm",
        "mixin.space",
        "mixinwallet.com",
        "ocean.one",
        "mvm.app",
        "mixin.dev",
        "mixwallet.app",
    ]
    
    private enum FradulentWarningBehavior {
        case byWhitelist // See `fraudulentWarningDisabledHosts`
        case disabled
    }
    
    @IBOutlet weak var loadFailLabel: UILabel!
    @IBOutlet weak var contactDeveloperButton: UIButton!
    
    weak var associatedClip: Clip?
    
    override var webViewConfiguration: WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = .all
        config.preferences = WKPreferences()
        config.preferences.minimumFontSize = 12
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .video
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.userContentController.addUserScript(Script.disableImageSelection)
        if let scripts = web3ProviderScripts {
            scripts.forEach(config.userContentController.addUserScript(_:))
        }
        for name in WebViewMessageHandler.Name.allCases.map(\.rawValue) {
            config.userContentController.add(messageHandler, name: name)
        }
        config.applicationNameForUserAgent = MixinWebContext.applicationNameForUserAgent
        return config
    }
    
    private let loadingIndicator = AppLoadingIndicatorView(frame: .zero)
    private let defaultEVMChain: Web3Chain = .ethereum
    
    private(set) var context: MixinWebContext
    
    private lazy var messageHandler = WebViewMessageHandler(delegate: self)
    private lazy var suspicousLinkView = R.nib.suspiciousLinkView(withOwner: self)!
    private lazy var loadingFailureView: UIView = {
        let view = R.nib.webLoadingFailureView(withOwner: self)!
        loadingFailureViewIfLoaded = view
        return view
    }()
    private lazy var clipSwitcher = UIApplication.shared.homeContainerViewController?.clipSwitcher
    
    private weak var loadingFailureViewIfLoaded: UIView?
    
    private var web3Worker: Web3Worker?
    private var isMessageHandlerAdded = true
    private var webViewTitleObserver: NSKeyValueObservation?
    private var hasSavedAsRecentSearch = false
    
    private var web3ProviderScripts: [WKUserScript]? {
        let evmConfig: Script.EVMConfig? = {
            guard let address = Web3Wallet.dappConnectionWalletAddress(chainID: ChainID.ethereum)?.destination else {
                return nil
            }
            let chain = defaultEVMChain
            guard case let .evm(chainID) = chain.specification else {
                assertionFailure()
                return nil
            }
            guard let rpcServerURL = chain.rpcServerURL else {
                return nil
            }
            return .init(address: address, chainID: chainID, rpcURL: rpcServerURL)
        }()
        let solanaConfig: Script.SolanaConfig? = {
            if Web3Wallet.dappConnectionWalletAddress(chainID: ChainID.solana) != nil,
               let rpcURL = Web3Chain.solana.rpcServerURL
            {
                Script.SolanaConfig(rpcURL: rpcURL)
            } else {
                nil
            }
        }()
        guard let web3Config = Script.web3Config(evm: evmConfig, solana: solanaConfig) else {
            return nil
        }
        return [Script.web3Provider, web3Config]
    }
    
    init(context: MixinWebContext) {
        self.context = context
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        #if DEBUG
        print("\(self) deinited")
        #endif
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.insertSubview(loadingIndicator, aboveSubview: webViewWrapperView)
        loadingIndicator.snp.makeConstraints { (make) in
            make.center.equalToSuperview()
        }
        loadingIndicator.startAnimating()
        showPageTitleConstraint.priority = context.isImmersive ? .defaultLow : .defaultHigh
        loadWebView()
    }
    
    override func reloadWebView() {
        super.reloadWebView()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if #available(iOS 16.4, *) {
            webView.isInspectable = DiagnoseSwitches.isWebViewInspectable
        }
        web3Worker = nil
        isMessageHandlerAdded = true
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
        if let clip = associatedClip {
            clip.updateProperties()
        } else {
            removeAllMessageHandlers()
        }
    }
    
    override func moreAction(_ sender: Any) {
        let floatAction: WebMoreMenuViewController.MenuItem
        if associatedClip == nil {
            floatAction = .float
        } else {
            floatAction = .cancelFloat
        }
        let sections: [[WebMoreMenuViewController.MenuItem]]
        if let app = context.appEnvironment?.app {
            sections = [[.share, floatAction, .refresh], [.about, .viewAuthorization(app.appId)]]
        } else {
            sections = [[.share, floatAction, .refresh], [.scanQRCode, .copyLink, .openInBrowser]]
        }
        let more = WebMoreMenuViewController(sections: sections)
        more.overrideStatusBarStyle = preferredStatusBarStyle
        more.titleView.titleLabel.text = titleLabel.text
        if let app = context.appEnvironment?.app {
            more.titleView.subtitleLabel.text = app.appNumber
            more.titleView.imageView.isHidden = false
            more.titleView.imageView.setImage(app: app)
        } else {
            more.titleView.subtitleLabel.text = (context.initialURL.host ?? "") + context.initialURL.path
            more.titleView.imageView.isHidden = true
        }
        more.delegate = self
        present(more, animated: true, completion: nil)
    }
    
    @IBAction func continueAction(_ sender: Any) {
        suspicousLinkView.removeFromSuperview()
        loadNormalUrl()
    }
    
    @IBAction func reloadAction(_ sender: Any) {
        loadingFailureViewIfLoaded?.removeFromSuperview()
        if let currentUrl = webView.url {
            let request = URLRequest(url: currentUrl,
                                     cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: 10)
            self.webView.load(request)
        } else {
            loadWebView()
        }
    }
    
    @IBAction func contactDeveloperAction(_ sender: Any) {
        guard let app = context.appEnvironment?.app else {
            return
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        DispatchQueue.global().async { [weak self] in
            guard let developerUserId = Self.syncUser(userId: app.appId, hud: hud)?.appCreatorId else {
                return
            }
            guard let developUser = Self.syncUser(userId: developerUserId, hud: hud) else {
               return
            }
            DispatchQueue.main.async {
                hud.hide()
                let conversation = ConversationViewController.instance(ownerUser: developUser)
                self?.navigationController?.pushViewController(afterRoot: conversation)
            }
        }
    }
    
    func removeAllMessageHandlers() {
        guard isViewLoaded && isMessageHandlerAdded else {
            return
        }
        let controller = webView.configuration.userContentController
        WebViewMessageHandler.Name.allCases.map(\.rawValue)
            .forEach(controller.removeScriptMessageHandler(forName:))
        isMessageHandlerAdded = false
    }
    
    func minimizeWithAnimation(completion: (() -> Void)? = nil) {
        guard
            let switcher = clipSwitcher,
            !switcher.isMaximumLimitReached,
            let container = UIApplication.shared.homeContainerViewController,
            let navigationController,
            let index = navigationController.viewControllers.firstIndex(of: self)
        else {
            completion?()
            return
        }
        
        let snapshotView = view.snapshotView(afterScreenUpdates: false)
        if let snapshotView {
            container.view.addSubview(snapshotView)
        }
        
        var viewControllers = navigationController.viewControllers
        viewControllers.remove(at: index)
        navigationController.setViewControllers(viewControllers, animated: false)
        
        let switcherController = container.minimizedClipSwitcherViewController
        if let snapshotView {
            CATransaction.begin()
            let fromPath = UIBezierPath(roundedRect: snapshotView.bounds, cornerRadius: 1)
            let dx = switcherController.horizontalContentMargin / 2
            let dy = switcherController.verticalContentMargin / 2
            let toRect = switcherController.view.frame.insetBy(dx: dx, dy: dy)
            let toPath = UIBezierPath(roundedRect: toRect, cornerRadius: toRect.size.height / 2)
            let pathAniamtion = CABasicAnimation(keyPath: "path")
            pathAniamtion.duration = 0.3
            pathAniamtion.fromValue = fromPath.cgPath
            pathAniamtion.toValue = toPath.cgPath
            pathAniamtion.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let maskLayer = CAShapeLayer()
            maskLayer.path = toPath.cgPath
            snapshotView.layer.mask = maskLayer
            CATransaction.setCompletionBlock {
                snapshotView.removeFromSuperview()
                switcher.appendClip(with: self)
                completion?()
            }
            maskLayer.add(pathAniamtion, forKey: "pathAnimation")
            CATransaction.commit()
        } else {
            switcher.appendClip(with: self)
            completion?()
        }
    }
    
}

extension MixinWebViewController: WKNavigationDelegate {
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if isViewLoaded && parent != nil && (UrlWindow.checkUrl(url: url, from: .webView(context)) || UrlWindow.checkWithdrawal(string: url.absoluteString)) {
            decisionHandler(.cancel)
        } else if "file" == url.scheme {
            decisionHandler(.allow)
        } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            decisionHandler(.allow)
        } else if ["about:blank", "about:srcdoc"].contains(url.absoluteString.lowercased()) {
            decisionHandler(.allow)
        } else if parent != nil {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        } else if parent == nil, let url = MixinURL(url: url), case .codes(let code) = url {
            // Call `AuthorizeAPI.authorize` with an empty scope will cancel the auth request
            // Cancel the request when webview is not visible, mostly because user has chosen to close it
            UserAPI.codes(codeId: code) { (result) in
                switch result {
                case let .success(code):
                    if let auth = code.authorization {
                        AuthorizeAPI.authorize(authorizationId: auth.authorizationId, scopes: [], pin: nil) { _ in }
                    }
                case .failure:
                    break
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
    
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard !loadingIndicator.isHidden else {
            return
        }
        loadingIndicator.stopAnimating()
        loadingIndicator.isHidden = true
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.isOpaque = true
        reloadTheme(webView: webView)
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard let failURL = nsError.userInfo["NSErrorFailingURLKey"] as? URL, let host = failURL.host else {
            return
        }
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            if loadingFailureView.superview == nil {
                view.insertSubview(loadingFailureView, belowSubview: pageControlView)
                loadingFailureView.snp.makeConstraints { make in
                    make.leading.trailing.equalToSuperview()
                    make.top.bottom.equalTo(view.safeAreaLayoutGuide)
                }
            }
            if let app = context.appEnvironment?.app {
                loadFailLabel.text = R.string.localizable.web_cannot_reached_desc(
                    app.name + " (\(app.appNumber))"
                )
                contactDeveloperButton.isHidden = false
            } else {
                loadFailLabel.text = R.string.localizable.web_cannot_reached_desc(host)
                contactDeveloperButton.isHidden = true
            }
        default:
            break
        }
    }
}

extension MixinWebViewController: WKUIDelegate {
    
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if prompt == WebViewMessageHandler.Name.mixinContext.rawValue + ".getContext()" {
            completionHandler(context.appContextString)
        } else {
            completionHandler("")
        }
    }
    
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if !(navigationAction.targetFrame?.isMainFrame ?? false) {
            webView.load(navigationAction.request)
        }
        return nil
    }
    
}

extension MixinWebViewController: WebViewMessageHandler.Delegate {
    
    func webViewMessageHander(_ handler: WebViewMessageHandler, didReceiveMessage message: WebViewMessageHandler.Message) {
        switch message {
        case .reloadTheme:
            reloadTheme(webView: webView)
        case .close:
            navigationController?.popViewController(animated: true)
        case .getTIPAddress(let callback):
            webView.evaluateJavaScript(callback)
        case .tipSign(let callback):
            webView.evaluateJavaScript(callback)
        case .getAssets(let assetIDs, let callback):
            reportAssetsIfVerified(ids: assetIDs, callback: callback)
        case .web3Bridge(let json, let host):
            let worker: Web3Worker
            if let existing = web3Worker {
                worker = existing
            } else {
                worker = Web3Worker(
                    webView: webView,
                    evmChain: defaultEVMChain,
                    solanaChain: .solana
                )
                web3Worker = worker
            }
            let proposer = Web3DappProposer(name: webView.title ?? "(no title)", host: host)
            worker.handleRequest(json: json, proposer: proposer)
        case .signBotSignature(let callback):
            webView.evaluateJavaScript(callback)
        case .openInBrowser(let url):
            present(SFSafariViewController(url: url), animated: true)
        }
    }
    
    func webViewMessageHander(_ handler: WebViewMessageHandler, allowsSignBotWith appID: String) -> Bool {
        if let environment = context.appEnvironment, environment.app.appId == appID {
            environment.isAppVerified
            || DiagnoseSwitches.botSigningWhitelist.contains(myUserId)
        } else {
            false
        }
    }
    
    func webViewMessageHanderGetCurrentURL(_ handler: WebViewMessageHandler) -> URL? {
        webView.url
    }
    
}

extension MixinWebViewController: WebMoreMenuControllerDelegate {
    
    func webMoreMenuViewController(_ controller: WebMoreMenuViewController, didSelect item: WebMoreMenuViewController.MenuItem) {
        
        func handle() {
            let url = webView.url ?? .blank
            switch item {
            case .share:
                if context.appEnvironment == nil {
                    shareUrlAction(currentUrl: url)
                } else {
                    if context.isShareable ?? true {
                        shareAppCardAction(currentUrl: url)
                    } else {
                        presentGotItAlertController(title: R.string.localizable.link_shareable_false())
                    }
                }
            case .float:
                if let switcher = clipSwitcher {
                    if switcher.isMaximumLimitReached {
                        let text = R.string.localizable.floats_allows_up_to_count(ClipSwitcher.maxNumber)
                        showAutoHiddenHud(style: .error, text: text)
                    } else {
                        minimizeWithAnimation()
                    }
                }
            case .cancelFloat:
                if let clip = associatedClip,
                   let switcher = clipSwitcher,
                   let index = switcher.clips.firstIndex(of: clip) {
                    switcher.removeClip(at: index)
                }
                associatedClip = nil
            case .about:
                aboutAction()
            case .scanQRCode:
                scanQRCodeOnCurrentPage()
            case .copyLink:
                copyAction(currentUrl: url)
            case .refresh:
                reloadAction(controller)
            case .openInBrowser:
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            case .viewAuthorization(let appId):
                let vc = PermissionsViewController.instance(dataSource: .app(id: appId))
                navigationController?.pushViewController(vc, animated: true)
            }
        }
        
        controller.dismiss(animated: true, completion: handle)
    }
    
}

extension MixinWebViewController {
    
    private func saveAsRecentSearchIfNeeded() {
        guard !hasSavedAsRecentSearch && context.saveAsRecentSearch else {
            return
        }
        guard var title = webView.title, !title.isEmpty else {
            return
        }
        if title.count > 50 {
            title = title.prefix(49) + "…"
        }
        let item: RecentSearch = .link(title: title, url: context.initialURL)
        AppGroupUserDefaults.User.insertRecentSearch(item)
        hasSavedAsRecentSearch = true
    }
    
    private func loadNormalUrl() {
        webViewTitleObserver = webView.observe(\.title, options: [.initial, .new], changeHandler: { [weak self] (webView, _) in
            guard let self, self.context.appEnvironment == nil else {
                return
            }
            self.titleLabel.text = webView.title
            self.saveAsRecentSearchIfNeeded()
        })
        loadURL(url: context.initialURL, fraudulentWarning: .byWhitelist)
    }

    private func loadAppUrl(title: String, iconUrl: URL?, appID: String) {
        titleLabel.text = title
        if let iconUrl = iconUrl {
            titleImageView.isHidden = false
            titleImageView.sd_setImage(with: iconUrl, completed: nil)
        }
        let url: URL
        if !context.additionalURLQueries.isEmpty, var components = URLComponents(url: context.initialURL, resolvingAgainstBaseURL: true) {
            var queryItems: [URLQueryItem] = components.queryItems ?? []
            for item in context.additionalURLQueries {
                queryItems.append(URLQueryItem(name: item.key, value: item.value))
            }
            components.queryItems = queryItems
            url = components.url ?? context.initialURL
        } else {
            url = context.initialURL
        }
        DispatchQueue.global().async {
            let isVerified = UserDAO.shared.isVerified(userID: appID)
            DispatchQueue.main.async {
                self.loadURL(url: url, fraudulentWarning: isVerified ? .disabled : .byWhitelist)
            }
        }
    }
    
    private func loadURL(url: URL, fraudulentWarning: FradulentWarningBehavior) {
        let enabled: Bool
        switch fraudulentWarning {
        case .byWhitelist:
            if let host = url.host {
                let domainComponents = host.components(separatedBy: ".")
                if domainComponents.count < 2 {
                    enabled = true
                } else {
                    let topLevelDomain = domainComponents[domainComponents.count - 1]
                    let secondLevelDomain = domainComponents[domainComponents.count - 2]
                    let domainSuffix = secondLevelDomain + "." + topLevelDomain
                    enabled = !Self.fraudulentWarningDisabledDomains.contains(domainSuffix)
                }
            } else {
                enabled = true
            }
        case .disabled:
            enabled = false
        }
        webView.configuration.preferences.isFraudulentWebsiteWarningEnabled = enabled
        webView.load(URLRequest(url: url))
    }
    
    private func loadWebView() {
        guard let environment = context.appEnvironment else {
            loadNormalUrl()
            return
        }
        let appId = environment.app.appId
        let title = environment.app.name
        let iconUrl = URL(string: environment.app.iconUrl)
        if environment.isInitialURLAppHome {
            loadAppUrl(title: title, iconUrl: iconUrl, appID: appId)
        } else {
            let initialURL = context.initialURL
            DispatchQueue.global().async { [weak self] in
                var app = AppDAO.shared.getApp(appId: appId)
                if app == nil || !(app?.resourcePatterns(accepts: initialURL) ?? false) {
                    if case let .success(response) = UserAPI.showUser(userId: appId) {
                        UserDAO.shared.updateUsers(users: [response])
                        app = response.app
                    }
                }
                DispatchQueue.main.async {
                    guard let self = self else {
                        return
                    }
                    if app?.resourcePatterns(accepts: initialURL) ?? false {
                        self.loadAppUrl(title: title, iconUrl: iconUrl, appID: appId)
                    } else {
                        if self.suspicousLinkView.superview == nil {
                            self.view.insertSubview(
                                self.suspicousLinkView,
                                belowSubview: self.pageControlView
                            )
                            self.suspicousLinkView.snp.makeConstraints { make in
                                make.leading.trailing.equalToSuperview()
                                make.top.bottom.equalTo(self.view.safeAreaLayoutGuide)
                            }
                        }
                        self.context.appEnvironment = nil
                        self.context.isImmersive = false
                    }
                }
            }
        }
    }
    
    private func reloadTheme(webView: WKWebView) {
        webView.evaluateJavaScript(Script.getThemeColor) { [weak self] (result, error) in
            guard let colorString = result as? String else {
                return
            }
            let color = UIColor(hexString: colorString) ?? .background
            self?.updateBackground(pageThemeColor: color, measureDarknessWithUserInterfaceStyle: false)
        }
    }
    
    private func aboutAction() {
        guard let app = context.appEnvironment?.app else {
            return
        }
        let appId = app.appId
        DispatchQueue.global().async {
            var userItem = UserDAO.shared.getUser(userId: appId)
            var updateUserFromRemoteAfterReloaded = true
            
            if userItem == nil, case let .success(response) = UserAPI.showUser(userId: appId) {
                updateUserFromRemoteAfterReloaded = false
                userItem = UserItem.createUser(from: response)
                UserDAO.shared.updateUsers(users: [response])
            }
            
            guard let user = userItem else {
                return
            }
            DispatchQueue.main.async {
                let vc = UserProfileViewController(user: user)
                vc.updateUserFromRemoteAfterReloaded = updateUserFromRemoteAfterReloaded
                UIApplication.shared.homeContainerViewController?.present(vc, animated: true, completion: nil)
            }
        }
    }
    
    private func scanQRCodeOnCurrentPage() {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        let config = WKSnapshotConfiguration()
        config.rect = webView.frame
        config.snapshotWidth = NSNumber(value: Int(webView.frame.width))
        webView.takeSnapshot(with: config) { image, error in
            if let image {
                if let string = QRCodeDetector.detectString(image: image) {
                    hud.hide()
                    UrlWindow.checkQrCodeDetection(string: string, clearNavigationStack: false)
                } else {
                    hud.set(style: .warning, text: R.string.localizable.qr_code_not_found())
                    hud.scheduleAutoHidden()
                }
            } else if let error {
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            } else {
                hud.set(style: .error, text: R.string.localizable.qr_code_not_found())
                hud.scheduleAutoHidden()
            }
        }
    }
    
    private func copyAction(currentUrl: URL) {
        UIPasteboard.general.string = currentUrl.absoluteString
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }

    private func shareAppCardAction(currentUrl: URL) {
        guard let app = context.appEnvironment?.app else {
            return
        }
        let appId = app.appId
        let isShareable = context.isShareable
        var cardTitle = app.name
        if let webTitle = webView.title, !webTitle.trim().isEmpty {
            cardTitle = webTitle.trim()
        }

        DispatchQueue.global().async { [weak self] in
            var app = AppDAO.shared.getApp(appId: appId)
            if app == nil {
                if case let .success(response) = UserAPI.showUser(userId: appId) {
                    UserDAO.shared.updateUsers(users: [response])
                    app = response.app
                }
            }
            
            DispatchQueue.main.async {
                if let app = app,
                   let iconUrl = URL(string: app.iconUrl),
                   app.resourcePatterns(accepts: currentUrl)
                {
                    let content = AppCardData.V0Content(appId: app.appId,
                                                        iconUrl: iconUrl,
                                                        title: String(cardTitle.prefix(32)),
                                                        description: String(app.name.prefix(64)),
                                                        action: currentUrl,
                                                        updatedAt: nil,
                                                        isShareable: isShareable)
                    let vc = MessageReceiverViewController.instance(content: .appCard(.v0(content)))
                    self?.navigationController?.pushViewController(vc, animated: true)
                } else {
                    let vc = MessageReceiverViewController.instance(content: .text(currentUrl.absoluteString))
                    self?.navigationController?.pushViewController(vc, animated: true)
                }
            }
        }
    }

    private func shareUrlAction(currentUrl: URL) {
        guard context.appEnvironment == nil else {
            return
        }
        let vc = MessageReceiverViewController.instance(content: .text(currentUrl.absoluteString))
        navigationController?.pushViewController(vc, animated: true)
    }
    
    private static func syncUser(userId: String, hud: Hud) -> UserItem? {
        if let user = UserDAO.shared.getUser(userId: userId) {
            return user
        } else {
            switch UserAPI.showUser(userId: userId) {
            case let .success(userItem):
                let user = UserItem.createUser(from: userItem)
                UserDAO.shared.updateUsers(users: [userItem])
                return user
            case let .failure(error):
                DispatchQueue.main.async {
                    let text = error.localizedDescription(overridingNotFoundDescriptionWith: R.string.localizable.user_not_found())
                    hud.set(style: .error, text: text)
                    hud.scheduleAutoHidden()
                }
                return nil
            }
        }
    }
    
    private func reportAssetsIfVerified(ids assetIDs: [String], callback: String) {
        let failureCallback = "\(callback)('[]');"
        guard
            let environment = context.appEnvironment,
            assetIDs.allSatisfy(UUID.isValidLowercasedUUIDString),
            let appHomeURL = URL(string: environment.app.homeUri),
            let currentURL = webView.url,
            appHomeURL.host == currentURL.host
        else {
            webView.evaluateJavaScript(failureCallback)
            return
        }
        if environment.isAppVerified {
            reportAssets(ids: assetIDs, successCallback: callback, failureCallback: failureCallback)
        } else {
            AuthorizeAPI.authorizations(appId: environment.app.appId) { [weak self, weak webView] result in
                switch result {
                case let .success(response):
                    if let scopes = response.first?.scopes, scopes.contains("ASSETS:READ") {
                        self?.reportAssets(ids: assetIDs, successCallback: callback, failureCallback: failureCallback)
                    } else {
                        webView?.evaluateJavaScript(failureCallback)
                    }
                case .failure:
                    webView?.evaluateJavaScript(failureCallback)
                }
            }
        }
    }
    
    private func reportAssets(
        ids assetIDs: [String],
        successCallback: String,
        failureCallback: String,
    ) {
        DispatchQueue.global().async { [weak webView] in
            let tokens = TokenDAO.shared.appTokens(ids: assetIDs)
            if let data = try? JSONEncoder.default.encode(tokens), let string = String(data: data, encoding: .utf8) {
                let assets = string.replacingOccurrences(of: "'", with: "\\'")
                DispatchQueue.main.async {
                    webView?.evaluateJavaScript("\(successCallback)('\(assets)');")
                }
            } else {
                DispatchQueue.main.async {
                    webView?.evaluateJavaScript(failureCallback)
                }
            }
        }
    }
    
}

extension MixinWebViewController {
    
    private enum Script {
        
        struct EVMConfig {
            let address: String
            let chainID: Int
            let rpcURL: URL
        }
        
        struct SolanaConfig {
            let rpcURL: URL
        }
        
        static let getThemeColor = """
            function getColor() {
                const metas = document.getElementsByTagName('meta');
                for (var i = metas.length - 1; i >= 0; i--) {
                    if (metas[i].getAttribute('name') === 'theme-color' && metas[i].hasAttribute('content')) {
                        return metas[i].getAttribute('content');
                    }
                }
                return '';
            }
            getColor();
        """
        
        static let disableImageSelection: WKUserScript = {
            let string = """
                var style = document.createElement('style');
                style.innerHTML = 'img { -webkit-user-select: none; -webkit-touch-callout: none; }';
                document.head.appendChild(style)
            """
            return WKUserScript(source: string,
                                injectionTime: .atDocumentEnd,
                                forMainFrameOnly: true)
        }()
        
        static let web3Provider = WKUserScript(
            source: try! String(contentsOf: R.file.mixinMinJs()!),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        
        static func web3Config(evm: EVMConfig?, solana: SolanaConfig?) -> WKUserScript? {
            guard evm != nil || solana != nil else {
                return nil
            }
            var configs = ""
            if let evm {
                configs.append("""
                ethereum: {
                    address: "\(evm.address)",
                    chainId: "0x\(String(evm.chainID, radix: 16))",
                    rpcUrl: "\(evm.rpcURL.absoluteString)",
                    overwriteMetamask: true,
                },
                """)
            }
            if let solana {
                if !configs.isEmpty {
                    configs.append("\n")
                }
                configs.append("""
                solana: {
                    cluster: "\(solana.rpcURL.absoluteString)",
                    supportsV1Transactions: true,
                    nativeTransactionBroadcast: true,
                },
                """)
            }
            let source = """
                (function() {
                    var config = {
                        \(configs)
                        isDebug: false
                    };
                    let ethereum = null;
                    let solana = null;
                    const core = mixinwallet.core('CALLBACK', (params) => {
                        if (params.network === 'ethereum' && ethereum) {
                            params.chainId = ethereum.getChainId();
                        }
                        webkit.messageHandlers._mw_.postMessage(JSON.stringify(params));
                    });
                    const providers = [];
                    if (config.ethereum) {
                        ethereum = mixinwallet.ethereum(config.ethereum);
                        providers.push(ethereum);
                    }
                    if (config.solana) {
                        solana = mixinwallet.solana(config.solana);
                        Object.defineProperty(solana, 'isConnected', {
                            configurable: true,
                            enumerable: true,
                            get() {
                                return Boolean(this.publicKey);
                            },
                        });
                        const originalConnect = solana.connect.bind(solana);
                        const originalEmit = solana.emit.bind(solana);
                        let suppressPrematureConnectEmit = false;
                        solana.emit = function(event, ...args) {
                            if (event === 'connect' && suppressPrematureConnectEmit) {
                                return false;
                            }
                            return originalEmit(event, ...args);
                        };
                        solana.connect = async function(options) {
                            suppressPrematureConnectEmit = true;
                            try {
                                const result = await originalConnect(options);
                                suppressPrematureConnectEmit = false;
                                originalEmit('connect', this.publicKey);
                                return result;
                            } catch (error) {
                                suppressPrematureConnectEmit = false;
                                throw error;
                            }
                        };
                        solana.request = async function(payload) {
                            switch (payload?.method) {
                            case 'connect':
                                return await this.connect(payload.params);
                            case 'disconnect':
                                return await this.disconnect();
                            default:
                                throw new Error('Unsupported method');
                            }
                        };
                        providers.push(solana);
                    }
                    core.registerProviders(providers);
                    if (ethereum) {
                        ethereum.setAddress(config.ethereum.address);
                        Object.defineProperty(mixinwallet, 'ethereum', {
                            configurable: false,
                            enumerable: true,
                            writable: false,
                            value: ethereum,
                        });
                        window.ethereum = ethereum;
                    }
                    if (solana) {
                        Object.defineProperty(mixinwallet, 'solana', {
                            configurable: false,
                            enumerable: true,
                            writable: false,
                            value: solana,
                        });
                        window.solana = solana;
                    }
                    
                    const mixinLogoDataUrl = 'data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iNTEyIiBoZWlnaHQ9IjUxMiIgdmlld0JveD0iMCAwIDUxMiA1MTIiIGZpbGw9Im5vbmUiIHhtbG5zPSJodHRwOi8vd3d3LnczLm9yZy8yMDAwL3N2ZyI+CjxwYXRoIGQ9Ik0wIDExMkMwIDUwLjE0NDEgNTAuMTQ0MSAwIDExMiAwSDQwMEM0NjEuODU2IDAgNTEyIDUwLjE0NDEgNTEyIDExMlY0MDBDNTEyIDQ2MS44NTYgNDYxLjg1NiA1MTIgNDAwIDUxMkgxMTJDNTAuMTQ0MSA1MTIgMCA0NjEuODU2IDAgNDAwVjExMloiIGZpbGw9InVybCgjcGFpbnQwX2xpbmVhcl8yNzk1XzE3KSIvPgo8cGF0aCBmaWxsLXJ1bGU9ImV2ZW5vZGQiIGNsaXAtcnVsZT0iZXZlbm9kZCIgZD0iTTM4MS43NDkgMTU2QzM4My43NTggMTU2IDM4NS4zOTMgMTU3LjU5OCAzODUuNDU0IDE1OS41OTJMMzg1LjQ1NiAxNTkuNzA3VjM1MS4yOTJDMzg1LjQ1NiAzNTEuODQyIDM4NS4zMzMgMzUyLjM4NiAzODUuMDk3IDM1Mi44ODNDMzg0LjIzNiAzNTQuNjk2IDM4Mi4wOTQgMzU1LjQ4OCAzODAuMjY4IDM1NC42OUwzODAuMTU4IDM1NC42NEwzMzIuNjM0IDMzMi4wNTZDMzMwLjQyIDMzMS4wMDMgMzI4Ljk5MiAzMjguNzk1IDMyOC45MzMgMzI2LjM1M0wzMjguOTMxIDMyNi4xOTZWMTgxLjUzOEMzMjguOTMxIDE3OC45NDkgMzMwLjQ3IDE3Ni42MTMgMzMyLjgzNiAxNzUuNTg3TDMzMi45NzYgMTc1LjUyOEwzODAuMzU0IDE1Ni4yNzNDMzgwLjc5NyAxNTYuMDkzIDM4MS4yNzEgMTU2IDM4MS43NDkgMTU2Wk0xMjkuNzA3IDE1NkMxMzAuMTg1IDE1NiAxMzAuNjU5IDE1Ni4wOTMgMTMxLjEwMiAxNTYuMjczTDE3OC40OCAxNzUuNTI4QzE4MC45MjUgMTc2LjUyMiAxODIuNTI0IDE3OC44OTggMTgyLjUyNCAxODEuNTM4VjMyNi4xOTZDMTgyLjUyNCAzMjguNyAxODEuMDgzIDMzMC45ODEgMTc4LjgyMiAzMzIuMDU2TDEzMS4yOTcgMzU0LjY0QzEyOS40NDggMzU1LjUxOSAxMjcuMjM3IDM1NC43MzIgMTI2LjM1OSAzNTIuODgzQzEyNi4xMjMgMzUyLjM4NiAxMjYgMzUxLjg0MiAxMjYgMzUxLjI5MlYxNTkuNzA3QzEyNiAxNTcuNjYgMTI3LjY1OSAxNTYgMTI5LjcwNyAxNTZaTTI1OS44OTggMTk3Ljg0N0wzMDMuNzE5IDIyMy4xNTFDMzA2LjMgMjI0LjY0MSAzMDcuODg5IDIyNy4zOTUgMzA3Ljg4OSAyMzAuMzc1VjI4MC45ODJDMzA3Ljg4OSAyODMuOTYyIDMwNi4zIDI4Ni43MTYgMzAzLjcxOSAyODguMjA2TDI1OS44OTggMzEzLjUxQzI1Ny4zMTcgMzE0Ljk5OSAyNTQuMTM4IDMxNC45OTkgMjUxLjU1OCAzMTMuNTFMMjA3LjczNiAyODguMjA2QzIwNS4xNTYgMjg2LjcxNiAyMDMuNTY2IDI4My45NjIgMjAzLjU2NiAyODAuOTgyVjIzMC4zNzVDMjAzLjU2NiAyMjcuMzk1IDIwNS4xNTYgMjI0LjY0MSAyMDcuNzM2IDIyMy4xNTFMMjUxLjU1OCAxOTcuODQ3QzI1NC4xMzggMTk2LjM1NyAyNTcuMzE3IDE5Ni4zNTcgMjU5Ljg5OCAxOTcuODQ3WiIgZmlsbD0id2hpdGUiLz4KPGRlZnM+CjxsaW5lYXJHcmFkaWVudCBpZD0icGFpbnQwX2xpbmVhcl8yNzk1XzE3IiB4MT0iMTMuNSIgeTE9IjUxMiIgeDI9IjUxMiIgeTI9Ii0xLjYxODczZS0wNSIgZ3JhZGllbnRVbml0cz0idXNlclNwYWNlT25Vc2UiPgo8c3RvcCBzdG9wLWNvbG9yPSIjMkE1QkY2Ii8+CjxzdG9wIG9mZnNldD0iMSIgc3RvcC1jb2xvcj0iIzUyOUZGOSIvPgo8L2xpbmVhckdyYWRpZW50Pgo8L2RlZnM+Cjwvc3ZnPgo=';
                    const info = {
                        uuid: mixinwallet.randomUUID(),
                        name: 'Mixin',
                        icon: mixinLogoDataUrl,
                        rdns: 'one.mixin.messenger',
                    };

                    function initializeEIP6963(provider, options = {}) {
                        const providerDetail = {
                            info,
                            provider
                        };
                        Object.defineProperty(providerDetail, 'provider', {
                            get() {
                                options.onAccessProvider?.();
                                return provider;
                            },
                        });
                        const announceEvent = new CustomEvent('eip6963:announceProvider', {
                            detail: Object.freeze(providerDetail),
                        });
                        window.dispatchEvent(announceEvent);

                        window.addEventListener('eip6963:requestProvider', () => {
                            window.dispatchEvent(announceEvent);
                            options.onRequestProvider?.();
                        });
                    }
                    if (config.ethereum) {
                        initializeEIP6963(window.ethereum);
                    }
                })();
            """
            return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        }
        
    }
    
}
