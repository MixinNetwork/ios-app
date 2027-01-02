import UIKit
import MixinFoundation
import MixinClient

final class AddressInfoInputViewController: KeyboardBasedLayoutViewController {
    
    typealias ValuableOnChainToken = any ValuableToken & OnChainToken
    
    @IBOutlet weak var scrollView: UIScrollView!
    @IBOutlet weak var errorDescriptionLabel: UILabel!
    @IBOutlet weak var nextButton: StyledButton!
    
    @IBOutlet weak var stackViewBottomConstraint: NSLayoutConstraint!
    
    let session: SignedInSession
    
    private let token: ValuableOnChainToken
    private let intent: Intent
    private let inputContent: InputContent
    private let headerView = R.nib.addressInfoInputHeaderView(withOwner: nil)!
    
    private lazy var tagRegex = try? NSRegularExpression(pattern: "^[0-9]+$")
    
    private var switchableNetworks: [AddressBookNetwork] = []
    
    private init(session: SignedInSession, token: ValuableOnChainToken, intent: Intent, inputContent: InputContent) {
        self.session = session
        self.token = token
        self.intent = intent
        self.inputContent = inputContent
        let nib = R.nib.addressInfoInputView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    static func newAddress(
        session: SignedInSession,
        token: ValuableOnChainToken,
        switchableNetworks: [AddressBookNetwork],
        onFinish: (() -> Void)?,
    ) -> AddressInfoInputViewController {
        let controller = AddressInfoInputViewController(
            session: session,
            token: token,
            intent: .newAddress(onFinish: onFinish),
            inputContent: .destination,
        )
        controller.switchableNetworks = switchableNetworks
        return controller
    }
    
    // Returns non-nil result if memo/tag is needed
    static func oneTimeWithdraw(session: SignedInSession, token: MixinTokenItem, destination: String) -> AddressInfoInputViewController? {
        let content = InputContent(token: token, destination: destination)
        switch content {
        case .destination, .label:
            return nil
        case .memo, .tag:
            return AddressInfoInputViewController(
                session: session,
                token: token,
                intent: .oneTimeWithdraw,
                inputContent: content
            )
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = switch intent {
        case .newAddress:
            switch inputContent {
            case .destination:
                R.string.localizable.add_address()
            case .memo:
                R.string.localizable.memo()
            case .tag:
                R.string.localizable.tag()
            case .label:
                R.string.localizable.label()
            }
        case .oneTimeWithdraw:
            R.string.localizable.send()
        }
        
        let formStackView = UIStackView(arrangedSubviews: [headerView])
        formStackView.axis = .vertical
        formStackView.spacing = 10
        scrollView.addSubview(formStackView)
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        formStackView.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(scrollView.contentLayoutGuide)
            make.bottom.equalTo(scrollView.contentLayoutGuide).inset(11)
            make.width.equalTo(scrollView.frameLayoutGuide)
        }
        headerView.contentBottomConstraint.constant = 0
        headerView.delegate = self
        if case .newAddress = intent {
            headerView.contentTopConstraint.constant = 10
        }
        headerView.textView.becomeFirstResponder()
        let networkName = AddressBookNetwork.name(chainID: token.chainID, chain: token.chain)
        switch inputContent {
        case .destination:
            EventReporting.report(event: .addAddressStart)
            switch intent {
            case .newAddress:
                let networkSelector = headerView.loadNetworkSelectorView()
                networkSelector.name = networkName
                networkSelector.isEnabled = !switchableNetworks.isEmpty
                networkSelector.addTarget(self, action: #selector(switchNetwork(_:)), for: .touchUpInside)
            case .oneTimeWithdraw:
                headerView.loadTokenSummaryView().load(token: token)
            }
        case let .memo(destination), let .tag(destination):
            EventReporting.report(event: .addAddressMemo)
            switch intent {
            case .newAddress:
                formStackView.addArrangedSubview(makeInfoView(
                    title: R.string.localizable.network(),
                    content: networkName,
                    iconURL: token.chain?.iconURL,
                    minimumSpacing: 16,
                ))
                formStackView.addArrangedSubview(makeInfoView(
                    title: R.string.localizable.address(),
                    content: destination,
                    iconURL: nil,
                    minimumSpacing: 68,
                ))
            case .oneTimeWithdraw:
                headerView.loadTokenSummaryView().load(token: token)
                
                let titleLabel = UILabel()
                titleLabel.textColor = R.color.text_tertiary()
                titleLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
                titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                titleLabel.text = R.string.localizable.address()
                
                let addressLabel = UILabel()
                addressLabel.textColor = R.color.text_tertiary()
                addressLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
                addressLabel.numberOfLines = 0
                addressLabel.textAlignment = .right
                addressLabel.lineBreakMode = .byCharWrapping
                addressLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
                addressLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                addressLabel.text = destination
                
                let addressView = UIStackView(arrangedSubviews: [titleLabel, addressLabel])
                addressView.axis = .horizontal
                addressView.alignment = .top
                addressView.spacing = 16
                addressView.isLayoutMarginsRelativeArrangement = true
                addressView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                formStackView.addArrangedSubview(addressView)
            }
        case let .label(address):
            EventReporting.report(event: .addAddressLabel)
            formStackView.addArrangedSubview(makeInfoView(
                title: R.string.localizable.network(),
                content: networkName,
                iconURL: token.chain?.iconURL,
                minimumSpacing: 16,
            ))
            formStackView.addArrangedSubview(makeInfoView(
                title: R.string.localizable.address(),
                content: address.destination,
                iconURL: nil,
                minimumSpacing: 68,
            ))
            if !address.tag.isEmpty {
                let title = token.usesTag ? R.string.localizable.tag() : R.string.localizable.memo()
                formStackView.addArrangedSubview(makeInfoView(title: title, content: address.tag, iconURL: nil, minimumSpacing: 16))
            }
        }
        switch inputContent {
        case .destination:
            headerView.inputPlaceholder = R.string.localizable.hint_address()
            nextButton.isEnabled = false
        case .memo:
            headerView.inputPlaceholder = R.string.localizable.memo_placeholder()
            nextButton.isEnabled = true
        case .tag:
            headerView.inputPlaceholder = R.string.localizable.tag_placeholder()
            nextButton.isEnabled = true
        case .label:
            headerView.inputPlaceholder = R.string.localizable.withdrawal_label_placeholder()
            nextButton.isEnabled = false
        }
        nextButton.setTitle(R.string.localizable.next(), for: .normal)
        nextButton.style = .filled
        nextButton.applyDefaultContentInsets()
        if case .newAddress = intent {
            nextButton.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 16), adjustForContentSize: true)
            nextButton.contentEdgeInsets = UIEdgeInsets(top: 11, left: 0, bottom: 12, right: 0)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
        if !switchableNetworks.isEmpty {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(reloadSwitchableNetworks),
                name: UserStore.Chains.didChangeNotification,
                object: nil,
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(reloadSwitchableNetworks),
                name: Web3Store.Addresses.addressDidChangeNotification,
                object: nil,
            )
            reloadSwitchableNetworks()
        }
    }
    
    override func layout(for keyboardFrame: CGRect) {
        stackViewBottomConstraint.constant = keyboardFrame.height
        view.layoutIfNeeded()
    }
    
    @IBAction func goNext(_ sender: Any) {
        let content = headerView.trimmedContent
        switch intent {
        case .newAddress:
            switch inputContent {
            case .destination:
                let destination = self.destination(bip21Unchecked: content)
                if !destination.isEmpty {
                    let nextInputContent = InputContent(token: token, destination: destination)
                    switch nextInputContent {
                    case .destination:
                        // Impossible, user just input the destination
                        break
                    case .memo, .tag:
                        nextButton.isBusy = true
                        AddressValidator.validateSkippingTag(
                            session: session,
                            chainID: token.chainID,
                            assetID: token.assetID,
                            destination: destination
                        ) { [weak self] in
                            guard let self else {
                                return
                            }
                            self.nextButton.isBusy = false
                            self.pushNext(inputContent: nextInputContent)
                        } onFailure: { [weak self] error in
                            guard let self else {
                                return
                            }
                            self.nextButton.isBusy = false
                            self.reportError(description: error.localizedDescription)
                        }
                    case let .label(address):
                        nextButton.isBusy = true
                        AddressValidator.validate(
                            session: session,
                            chainID: token.chainID,
                            assetID: token.assetID,
                            destination: address.destination,
                            tag: address.tag
                        ) { [weak self] destination in
                            guard let self else {
                                return
                            }
                            self.nextButton.isBusy = false
                            self.pushNext(inputContent: .label(destination.withdrawable))
                        } onFailure: { [weak self] error in
                            guard let self else {
                                return
                            }
                            self.nextButton.isBusy = false
                            self.reportError(description: error.localizedDescription)
                        }
                    }
                }
            case let .tag(destination):
                if isTagValid(content) {
                    fallthrough
                } else {
                    reportError(description: R.string.localizable.invalid_tag_description())
                }
            case let .memo(destination):
                nextButton.isBusy = true
                AddressValidator.validate(
                    session: session,
                    chainID: token.chainID,
                    assetID: token.assetID,
                    destination: destination,
                    tag: content
                ) { [weak self] destination in
                    guard let self else {
                        return
                    }
                    self.nextButton.isBusy = false
                    self.pushNext(inputContent: .label(destination.withdrawable))
                } onFailure: { [weak self] error in
                    guard let self else {
                        return
                    }
                    self.nextButton.isBusy = false
                    self.reportError(description: error.localizedDescription)
                }
            case let .label(address):
                if !content.isEmpty {
                    saveNewAddress(address: address, label: content)
                }
            }
        case .oneTimeWithdraw:
            switch inputContent {
            case .destination:
                assertionFailure("Only input memo/tag with this view controller when performing One-Time-Withdraw")
            case let .tag(destination):
                if isTagValid(content) {
                    fallthrough
                } else {
                    reportError(description: R.string.localizable.invalid_tag_description())
                }
            case let .memo(destination):
                withdraw(destination: destination, tag: content)
            case .label:
                assertionFailure("Only input memo/tag with this view controller when performing One-Time-Withdraw")
            }
        }
    }
    
    @objc private func switchNetwork(_ sender: Any) {
        guard !switchableNetworks.isEmpty else {
            return
        }
        let selector = AddressBookNetworkSelectorViewController(
            networks: switchableNetworks,
            selectedChainID: token.chainID
        )
        selector.onSelect = { [weak self, session, token] network in
            self?.dismiss(animated: true)
            guard network.chainID != token.chainID else {
                return
            }
            AddressBookTokenLoader.load(session: session, assetID: network.chainID, chain: network.chain) { token in
                guard let self, let navigationController = self.navigationController else {
                    return
                }
                let onFinish: (() -> Void)? = switch self.intent {
                case let .newAddress(onFinish):
                    onFinish
                case .oneTimeWithdraw:
                    nil
                }
                let input: AddressInfoInputViewController = .newAddress(
                    session: session,
                    token: token,
                    switchableNetworks: self.switchableNetworks,
                    onFinish: onFinish,
                )
                var viewControllers = navigationController.viewControllers
                if let index = viewControllers.firstIndex(of: self) {
                    viewControllers[index] = input
                    navigationController.setViewControllers(viewControllers, animated: false)
                }
            }
        }
        present(selector, animated: true)
    }
    
    @objc private func keyboardWillHide(_ notification: Notification) {
        stackViewBottomConstraint.constant = 0
        view.layoutIfNeeded()
    }
    
    @objc private func reloadSwitchableNetworks() {
        let session = self.session
        Task { [weak self] in
            let allChains = (try? await session.client.userStore { try await $0.chains.fetchAll() }) ?? [:]
            let supportedChainIDs = await AddressBookNetwork.currentWalletChainIDs(session: session)
            let networks = AddressBookNetwork.all(
                chains: allChains,
                supportedChainIDs: supportedChainIDs,
            )
            await MainActor.run {
                self?.switchableNetworks = networks
                self?.headerView.loadNetworkSelectorView().isEnabled = !networks.isEmpty
            }
        }
    }
    
    private func pushNext(inputContent: InputContent) {
        let next = AddressInfoInputViewController(
            session: session,
            token: token,
            intent: intent,
            inputContent: inputContent
        )
        navigationController?.pushViewController(next, animated: true)
    }
    
    private func makeInfoView(
        title: String,
        content: String,
        iconURL: String?,
        minimumSpacing: CGFloat,
    ) -> UIStackView {
        let titleLabel = UILabel()
        titleLabel.textColor = R.color.text_tertiary()
        titleLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        titleLabel.text = title
        
        let contentLabel = UILabel()
        contentLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        contentLabel.numberOfLines = 0
        contentLabel.textAlignment = .right
        contentLabel.lineBreakMode = .byCharWrapping
        contentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contentLabel.text = content
        
        contentLabel.textColor = R.color.text_secondary()
        contentLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        
        let contentStackView = UIStackView(arrangedSubviews: [contentLabel])
        contentStackView.axis = .horizontal
        contentStackView.alignment = .center
        contentStackView.spacing = 4
        if let iconURL {
            let iconView = PlainTokenIconView(frame: .zero)
            iconView.setIcon(urlString: iconURL)
            iconView.snp.makeConstraints { make in
                make.width.height.equalTo(20)
            }
            contentStackView.insertArrangedSubview(iconView, at: 0)
        } else {
            contentLabel.snp.makeConstraints { make in
                make.width.lessThanOrEqualTo(200)
            }
        }
        
        let stackView = UIStackView(arrangedSubviews: [titleLabel, contentStackView])
        stackView.axis = .horizontal
        stackView.distribution = .equalSpacing
        stackView.spacing = minimumSpacing
        stackView.isLayoutMarginsRelativeArrangement = true
        stackView.alignment = iconURL == nil ? .top : .center
        stackView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)
        return stackView
    }
    
}

extension AddressInfoInputViewController: UITextViewDelegate {
    
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        text != "\n"
    }
    
}

extension AddressInfoInputViewController: AddressInfoInputHeaderView.Delegate {
    
    func addressInfoInputHeaderView(_ headerView: AddressInfoInputHeaderView, didUpdateContent content: String) {
        errorDescriptionLabel.isHidden = true
        switch inputContent {
        case .destination, .label:
            nextButton.isEnabled = !content.isEmpty
        case .memo, .tag:
            nextButton.isEnabled = true
        }
    }
    
    func addressInfoInputHeaderViewWantsToScanContent(_ headerView: AddressInfoInputHeaderView) {
        let scanner = QRCodeScannerViewController()
        scanner.delegate = self
        navigationController?.pushViewController(scanner, animated: true)
    }
    
}

extension AddressInfoInputViewController: QRCodeScannerViewControllerDelegate {
    
    func qrCodeScannerViewController(_ controller: QRCodeScannerViewController, didScan string: String) {
        switch inputContent {
        case .destination:
            let destination = IBANAddress(string: string)?.standarizedAddress ?? string
            headerView.setContent(destination)
        case .memo, .tag, .label:
            headerView.setContent(string)
        }
    }
    
}

extension AddressInfoInputViewController {
    
    private enum Intent {
        case newAddress(onFinish: (() -> Void)?)
        case oneTimeWithdraw
    }
    
    private enum InputContent {
        
        case destination
        case memo(destination: String)
        case tag(destination: String)
        case label(WithdrawableAddress)
        
        init(token: any OnChainToken, destination: String) {
            switch token.memoPossibility {
            case .positive, .possible:
                if token.usesTag {
                    self = .tag(destination: destination)
                } else {
                    self = .memo(destination: destination)
                }
            case .negative:
                let address = TemporaryAddress(destination: destination, tag: "")
                self = .label(address)
            }
        }
        
    }
    
    private func destination(bip21Unchecked destination: String) -> String {
        if (token.chainID == ChainID.bitcoin || token.chainID == ChainID.pearl), let uri = BIP21(string: destination) {
            uri.destination
        } else {
            destination
        }
    }
    
    private func isTagValid(_ tag: String) -> Bool {
        let fullRange = NSRange(tag.startIndex..<tag.endIndex, in: tag)
        if let tagRegex,
           tagRegex.rangeOfFirstMatch(in: tag, range: fullRange) == fullRange,
           let number = Decimal(string: tag, locale: .enUSPOSIX),
           number != 0
        {
            return true
        } else {
            return false
        }
    }
    
    private func reportError(description: String) {
        errorDescriptionLabel.text = description
        errorDescriptionLabel.isHidden = false
        nextButton.isEnabled = false
    }
    
    private func saveNewAddress(address: any WithdrawableAddress, label: String) {
        let preview = EditAddressPreviewViewController(
            session: session,
            token: token,
            label: label,
            destination: address.destination,
            tag: address.tag,
            action: .add
        )
        let onFinish: (() -> Void)? = switch intent {
        case let .newAddress(onFinish):
            onFinish
        case .oneTimeWithdraw:
            nil
        }
        preview.onSavingSuccess = { [weak preview] in
            EventReporting.report(event: .addAddressEnd)
            guard let navigationController = self.navigationController else {
                return
            }
            var viewControllers = navigationController.viewControllers
            while viewControllers.last is AddressInfoInputViewController {
                viewControllers.removeLast()
            }
            navigationController.setViewControllers(viewControllers, animated: false)
            preview?.onDismiss = onFinish
        }
        present(preview, animated: true)
    }
    
    private func withdraw(destination: String, tag: String) {
        nextButton.isBusy = true
        let destination = self.destination(bip21Unchecked: destination)
        AddressValidator.validate(
            session: session,
            chainID: token.chainID,
            assetID: token.assetID,
            destination: destination,
            tag: tag
        ) { [weak self, token] (destination) in
            guard let self else {
                return
            }
            self.nextButton.isBusy = false
            if let token = token as? MixinTokenItem {
                let next = WithdrawInputAmountViewController(session: session, tokenItem: token, destination: destination)
                self.navigationController?.pushViewController(next, animated: true)
            }
        } onFailure: { [weak self] error in
            guard let self else {
                return
            }
            self.nextButton.isBusy = false
            self.reportError(description: error.localizedDescription)
        }
    }
    
}
