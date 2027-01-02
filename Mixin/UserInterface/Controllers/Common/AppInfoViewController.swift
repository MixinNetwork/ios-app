import UIKit
import WebKit
import MixinAuth
import MixinFoundation
import MixinTransport

final class AppInfoViewController: UIViewController {
    
    private let session: SignedInSession
    
    private weak var collectionView: UICollectionView!
    
    private var cellRegistration: UICollectionView.CellRegistration<ItemCell, Item>!
    private var sections: [[Item]] = []
    private var userAgentWebView: WKWebView?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
        modalPresentationStyle = .custom
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = R.color.background_secondary()
        view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.layer.masksToBounds = true
        view.layer.cornerRadius = 13
        
        let titleView = PopupTitleView()
        titleView.titleLabel.text = R.string.localizable.info()
        titleView.closeButton.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
        
        let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
            var listConfiguration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            listConfiguration.backgroundColor = R.color.background_secondary()
            listConfiguration.showsSeparators = true
            listConfiguration.headerTopPadding = 0
            let section = NSCollectionLayoutSection.list(
                using: listConfiguration,
                layoutEnvironment: layoutEnvironment,
            )
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 0,
                leading: 20,
                bottom: 12,
                trailing: 20,
            )
            return section
        }
        
        cellRegistration = UICollectionView.CellRegistration<ItemCell, Item> { cell, _, item in
            cell.load(item: item)
        }
        
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        self.collectionView = collectionView
        
        var copyTitleAttributes = AttributeContainer()
        copyTitleAttributes.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 16, weight: .medium)
        )
        var copyConfiguration = UIButton.Configuration.filled()
        copyConfiguration.attributedTitle = AttributedString(
            R.string.localizable.copy(),
            attributes: copyTitleAttributes,
        )
        copyConfiguration.baseBackgroundColor = R.color.theme()
        copyConfiguration.baseForegroundColor = .white
        copyConfiguration.cornerStyle = .capsule
        copyConfiguration.contentInsets = NSDirectionalEdgeInsets(
            top: 12,
            leading: 0,
            bottom: 11,
            trailing: 0,
        )
        let copyButton = UIButton(configuration: copyConfiguration)
        copyButton.titleLabel?.adjustsFontForContentSizeCategory = true
        copyButton.addTarget(self, action: #selector(copyAll(_:)), for: .touchUpInside)
        
        for subview in [titleView, collectionView, copyButton] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            titleView.topAnchor.constraint(equalTo: view.topAnchor),
            titleView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            titleView.heightAnchor.constraint(equalToConstant: 70),
            collectionView.topAnchor.constraint(equalTo: titleView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            copyButton.topAnchor.constraint(equalTo: collectionView.bottomAnchor, constant: 8),
            copyButton.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 36),
            copyButton.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -36),
            copyButton.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -16),
        ])
        
        sections = makeSections()
        loadWeb3Addresses()
        loadWebViewUserAgent()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updatePreferredContentSizeHeight()
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updatePreferredContentSizeHeight()
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updatePreferredContentSizeHeight()
    }
    
    @objc private func close(_ sender: Any) {
        dismiss(animated: true)
    }
    
    @objc private func copyAll(_ sender: Any) {
        let content = sections
            .flatMap { $0 }
            .map { "\($0.title): \($0.value)" }
            .joined(separator: "\n")
        UIPasteboard.general.string = content
        dismiss(animated: true) {
            showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        }
    }
    
    private func updatePreferredContentSizeHeight() {
        let totalHeight = presentationController?.containerView?.bounds.height
            ?? view.window?.bounds.height
            ?? presentingViewController?.view.window?.bounds.height
            ?? UIScreen.main.bounds.height
        let height = max(0, totalHeight - view.windowSafeAreaInsets.top - 56)
        guard abs(preferredContentSize.height - height) > 0.5 else {
            return
        }
        preferredContentSize.height = height
    }
    
    private func makeSections() -> [[Item]] {
        let pushDescription = PushNotificationDiagnostic.global.description
            .replacingOccurrences(of: "\n", with: ", ")
        let deviceItems = [
            Item(title: "Model", value: Device.current.machineName),
            Item(title: "OS Version", value: ProcessInfo.processInfo.operatingSystemVersionString),
            Item(title: "App Version", value: Bundle.main.fullVersion),
            Item(title: "App ID", value: Bundle.main.bundleIdentifier ?? ""),
            Item(title: "Device ID", value: session.client.deviceID),
            Item(title: "Push Notification", value: pushDescription),
            Item(title: "User-Agent", value: ClientHeaders.defaultUserAgent()),
        ]
        var result = [deviceItems]
        
        let account = session.client.account
        let hasPhone = !(account.phone ?? "").isEmpty
        let accountItems = [
            Item(title: "User ID", value: account.userID),
            Item(title: "Is Anonymous", value: String(account.isAnonymous)),
            Item(title: "Has Phone", value: String(hasPhone)),
            Item(title: "Phone Verified At", value: account.phoneVerifiedAt ?? ""),
            Item(title: "Salt Exported", value: String(account.hasSaltExported)),
            Item(title: "Has Safe", value: String(account.hasSafe)),
        ]
        result.append(accountItems)
        
        return result
    }
    
    private func loadWeb3Addresses() {
        let session = self.session
        Task { [weak self] in
            let walletID = session.client.userDefaults.wallet[.dappConnectionWalletID]
            let addresses = session.web3Store.addresses
            let solanaAddress = (try? await addresses.selectedWalletAddress(walletID: walletID, chainID: ChainID.solana))?.destination ?? ""
            let evmAddress = (try? await addresses.selectedWalletAddress(walletID: walletID, chainID: ChainID.ethereum))?.destination ?? ""
            let btcAddress = (try? await addresses.selectedWalletAddress(walletID: walletID, chainID: ChainID.bitcoin))?.destination ?? ""
            guard let self else {
                return
            }
            let web3Items = [
                Item(title: "Solana Address", value: solanaAddress),
                Item(title: "EVM Address", value: evmAddress),
                Item(title: "BTC Address", value: btcAddress),
            ]
            self.sections.append(web3Items)
            self.collectionView.insertSections(IndexSet(integer: self.sections.count - 1))
        }
    }
    
    private func loadWebViewUserAgent() {
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = MixinWebContext.applicationNameForUserAgent
        let webView = WKWebView(frame: .zero, configuration: configuration)
        // Retain temporary WKWebView until JavaScript evaluation completes.
        userAgentWebView = webView
        webView.evaluateJavaScript("navigator.userAgent") { [weak self] result, _ in
            guard let self else {
                return
            }
            self.userAgentWebView = nil
            guard let userAgent = result as? String, !userAgent.isEmpty else {
                return
            }
            let item = Item(title: "WebView User-Agent", value: userAgent)
            let indexPath = IndexPath(item: self.sections[0].count, section: 0)
            self.sections[0].append(item)
            self.collectionView.insertItems(at: [indexPath])
        }
    }
    
}

extension AppInfoViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].count
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        collectionView.dequeueConfiguredReusableCell(
            using: cellRegistration,
            for: indexPath,
            item: sections[indexPath.section][indexPath.item],
        )
    }
    
}

extension AppInfoViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let item = sections[indexPath.section][indexPath.item]
        guard !item.value.isEmpty else {
            return
        }
        UIPasteboard.general.string = item.value
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }
    
}

extension AppInfoViewController {
    
    private struct Item {
        
        let title: String
        let value: String
        
    }
    
    private final class ItemCell: UICollectionViewListCell {
        
        private weak var titleLabel: UILabel!
        private weak var valueLabel: UILabel!
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            let titleLabel = UILabel()
            titleLabel.font = .scaledFont(ofSize: 12, weight: .regular)
            titleLabel.textColor = R.color.text_tertiary()
            titleLabel.numberOfLines = 1
            titleLabel.adjustsFontForContentSizeCategory = true
            self.titleLabel = titleLabel
            
            let valueLabel = UILabel()
            valueLabel.font = .scaledFont(ofSize: 14, weight: .regular)
            valueLabel.textColor = R.color.text()
            valueLabel.numberOfLines = 0
            valueLabel.lineBreakMode = .byCharWrapping
            valueLabel.adjustsFontForContentSizeCategory = true
            self.valueLabel = valueLabel
            
            let stackView = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
            stackView.axis = .vertical
            stackView.alignment = .fill
            stackView.spacing = 4
            stackView.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(stackView)
            NSLayoutConstraint.activate([
                stackView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
                stackView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
                stackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
                stackView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            ])
        }
        
        required init?(coder: NSCoder) {
            fatalError("Storyboard is not supported")
        }
        
        override func prepareForReuse() {
            super.prepareForReuse()
            titleLabel.text = nil
            valueLabel.text = nil
            accessibilityLabel = nil
            accessibilityTraits = []
        }
        
        override func updateConfiguration(using state: UICellConfigurationState) {
            var background = UIBackgroundConfiguration.listGroupedCell()
            background.backgroundColor = if state.isHighlighted || state.isSelected {
                R.color.background_selection()
            } else {
                R.color.background()
            }
            backgroundConfiguration = background
        }
        
        func load(item: Item) {
            titleLabel.text = item.title
            if item.value.isEmpty {
                valueLabel.text = "-"
                valueLabel.textColor = R.color.text_tertiary()
                accessibilityTraits = []
            } else {
                valueLabel.text = item.value
                valueLabel.textColor = R.color.text()
                accessibilityTraits = .button
            }
            isAccessibilityElement = true
            accessibilityLabel = "\(item.title), \(valueLabel.text ?? "")"
        }
        
    }
    
}
