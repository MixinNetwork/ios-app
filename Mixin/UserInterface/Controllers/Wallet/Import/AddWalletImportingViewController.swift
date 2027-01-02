import UIKit
import MixinClient

final class AddWalletImportingViewController: IntroductionViewController, CheckSessionEnvironmentChild {
    
    enum ImportingWallet {
        case byCreating(request: CreateWalletRequest)
        case byMnemonics(mnemonics: EncryptedBIP39Mnemonics, wallets: [NamedWalletCandidate])
        case byPrivateKey(key: EncryptedPrivateKey, request: CreateWalletRequest)
    }
    
    let session: SignedInSession
    
    private let importingWallet: ImportingWallet
    private let busyIndicator = ActivityIndicatorView()
    
    init(session: SignedInSession, importingWallet: ImportingWallet) {
        self.session = session
        self.importingWallet = importingWallet
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        imageViewTopConstraint.constant = switch ScreenHeight.current {
        case .short:
            40
        case .medium:
            80
        case .long, .extraLong:
            120
        }
        imageView.image = R.image.mnemonic_login()
        titleLabel.text = R.string.localizable.importing_into_your_wallet()
        
        contentLabelTopConstraint.constant = 16
        contentTextView.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
        contentTextView.adjustsFontForContentSizeCategory = true
        contentTextView.textAlignment = .center
        
        busyIndicator.tintColor = R.color.outline_primary()
        actionStackView.addArrangedSubview(busyIndicator)
        busyIndicator.snp.makeConstraints { make in
            make.height.equalTo(48)
        }
        
        showLoading()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.retry(self)
        }
    }
    
    @objc private func retry(_ sender: Any) {
        switch importingWallet {
        case let .byCreating(request):
            createWallet(request: request)
        case let .byMnemonics(mnemonics, wallets):
            importWallets(mnemonics: mnemonics, wallets: wallets)
        case let .byPrivateKey(key, request):
            importWallet(key: key, request: request)
        }
    }
    
    private func showLoading() {
        busyIndicator.startAnimating()
        actionButton.isHidden = true
        contentTextView.textColor = R.color.text_tertiary()
        contentTextView.text = R.string.localizable.mnemonic_phrase_take_long()
        contentTextView.isHidden = false
    }
    
    private func showError(_ description: String) {
        busyIndicator.stopAnimating()
        actionButton.style = .filled
        actionButton.setTitle(R.string.localizable.retry(), for: .normal)
        actionButton.addTarget(self, action: #selector(retry(_:)), for: .touchUpInside)
        actionButton.isHidden = false
        contentTextView.textColor = R.color.error_red()
        contentTextView.text = description
        contentTextView.isHidden = false
    }
    
    private func createWallet(request: CreateWalletRequest) {
        showLoading()
        Task { [weak self, session] in
            do {
                session.client.logs.general.info(category: "AddWallet", message: "Request create wallet")
                let response = try await session.route.web3.createWallet(request)
                try Task.checkCancellation()
                session.client.logs.general.info(
                    category: "AddWallet",
                    message: "Response wallet \(response.wallet.debugDescription), addresses: \(response.addresses.count)",
                )
                try await session.web3Store.wallets.save(
                    wallets: [response.wallet],
                    addresses: response.addresses,
                )
                let walletID = response.wallet.walletID
                session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: walletID))
                session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
                _ = self?.navigationController?.popToRootViewController(animated: true)
            } catch BotAPIError.response(.tooManyWallets) {
                let error = AddWalletErrorViewController(session: session, error: .tooManyWallets(hasPartialSuccess: false))
                self?.navigationController?.pushViewController(replacingCurrent: error, animated: true)
            } catch {
                self?.showError(error.localizedDescription)
            }
        }
    }
    
    private func importWallets(mnemonics: EncryptedBIP39Mnemonics, wallets: [NamedWalletCandidate]) {
        showLoading()
        let userID = session.client.userID
        Task { [weak self, session] in
            var hasPartialSuccess = false
            var firstImportedWalletID: String?
            do {
                for wallet in wallets {
                    let bitcoinWallet = wallet.candidate.bitcoinWallet
                    let pearlWallet = wallet.candidate.pearlWallet
                    let evmWallet = wallet.candidate.evmWallet
                    let solanaWallet = wallet.candidate.solanaWallet
                    let request = try CreateSigningWalletRequest(
                        name: wallet.name,
                        category: .importedMnemonic,
                        addresses: [
                            .init(
                                destination: bitcoinWallet.address,
                                chainID: ChainID.bitcoin,
                                path: bitcoinWallet.path.string,
                                userID: userID
                            ) { message in
                                try Bitcoin.sign(
                                    message: message,
                                    with: bitcoinWallet.privateKey
                                )
                            },
                            .init(
                                destination: pearlWallet.address,
                                chainID: ChainID.pearl,
                                path: pearlWallet.path.string,
                                userID: userID
                            ) { message in
                                try Pearl.sign(
                                    message: message,
                                    with: pearlWallet.privateKey
                                )
                            },
                            .init(
                                destination: evmWallet.address,
                                chainID: ChainID.ethereum,
                                path: evmWallet.path.string,
                                userID: userID
                            ) { message in
                                try EVM.signPersonalMessage(
                                    message,
                                    privateKey: evmWallet.privateKey
                                )
                            },
                            .init(
                                destination: solanaWallet.address,
                                chainID: ChainID.solana,
                                path: solanaWallet.path.string,
                                userID: userID
                            ) { message in
                                try Solana.sign(
                                    message: message,
                                    withPrivateKeyFrom: solanaWallet.privateKey,
                                    format: .hex,
                                )
                            },
                        ]
                    )
                    session.client.logs.general.info(category: "AddWallet", message: "Request import \(wallet.name) by mnemonics")
                    let response = try await session.route.web3.createWallet(request)
                    try Task.checkCancellation()
                    session.client.logs.general.info(
                        category: "AddWallet",
                        message: "Response wallet \(response.wallet.debugDescription), addresses: \(response.addresses.count)",
                    )
                    try await session.web3Store.wallets.save(
                        wallets: [response.wallet],
                        addresses: response.addresses,
                    )
                    let walletID = response.wallet.walletID
                    session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: walletID))
                    session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
                    try await session.client.secrets { [mnemonics] store in
                        try store.setImportedMnemonics(mnemonics, forWalletID: walletID)
                    }
                    hasPartialSuccess = true
                    if firstImportedWalletID == nil {
                        firstImportedWalletID = walletID
                    }
                }
                guard let self else {
                    return
                }
                if let checker = self.sessionEnvironmentChecker {
                    checker.finishCheckingForBIP39Session(welcomeWalletID: firstImportedWalletID)
                } else {
                    self.navigationController?.popToRootViewController(animated: true)
                }
            } catch BotAPIError.response(.tooManyWallets) {
                guard let self else {
                    return
                }
                if let checker = self.sessionEnvironmentChecker {
                    // Not likely to be the first time sign up to have these many wallets
                    // Just let it pass
                    checker.finishCheckingForBIP39Session(welcomeWalletID: firstImportedWalletID)
                } else {
                    let error = AddWalletErrorViewController(session: session, error: .tooManyWallets(hasPartialSuccess: hasPartialSuccess))
                    self.navigationController?.pushViewController(replacingCurrent: error, animated: true)
                }
            } catch {
                self?.showError(error.localizedDescription)
            }
        }
    }
    
    private func importWallet(key: EncryptedPrivateKey, request: CreateWalletRequest) {
        showLoading()
        Task { [weak self, session] in
            do {
                session.client.logs.general.info(category: "AddWallet", message: "Request import wallet by private key")
                let response = try await session.route.web3.createWallet(request)
                try Task.checkCancellation()
                session.client.logs.general.info(
                    category: "AddWallet",
                    message: "Response wallet \(response.wallet.debugDescription), addresses: \(response.addresses.count)",
                )
                try await session.web3Store.wallets.save(
                    wallets: [response.wallet],
                    addresses: response.addresses,
                )
                let walletID = response.wallet.walletID
                session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: walletID))
                session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
                try await session.client.secrets { [key] store in
                    try store.setImportedPrivateKey(key, forWalletID: walletID)
                }
                _ = self?.navigationController?.popToRootViewController(animated: true)
            } catch BotAPIError.response(.tooManyWallets) {
                let error = AddWalletErrorViewController(session: session, error: .tooManyWallets(hasPartialSuccess: false))
                self?.navigationController?.pushViewController(replacingCurrent: error, animated: true)
            } catch {
                self?.showError(error.localizedDescription)
            }
        }
    }
    
}
