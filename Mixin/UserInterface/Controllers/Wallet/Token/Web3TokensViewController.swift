import UIKit
import MixinClient
import MixinFoundation

final class Web3TokensViewController: TokensViewController {
    
    private let wallet: Web3Wallet
    
    private var importedSecret: CommonWalletImportedSecret?
    private var supportedChainIDs: Set<String> = []
    private var overview: WalletOverview?
    private var overviewAction: WalletOverview.Action?
    private var overviewTray: WalletOverview.Tray?
    private var watchingAddresses: WatchingAddresses?
    private var tokens: [Web3TokenItem]?
    
    private var overviewActionHandler: CommonWalletOverviewActionHandler?
    private var pendingTransactionObserver: CommonWalletPendingTransactionLoader?
    
    private var availability: Web3Wallet.Availability {
        Web3Wallet.Availability(
            wallet: wallet,
            importedSecret: importedSecret,
            supportedChainIDs: supportedChainIDs
        )
    }
    
    init(session: SignedInSession, wallet: Web3Wallet) {
        self.wallet = wallet
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.assets(),
            wallet: .common(wallet)
        )
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(
                image: R.image.ic_title_more(),
                style: .plain,
                target: self,
                action: #selector(presentMoreMenu(_:))
            ),
            UIBarButtonItem(
                image: R.image.ic_title_search(),
                style: .plain,
                target: self,
                action: #selector(presentSearch(_:))
            ),
        ]
        collectionView.dataSource = self
        collectionView.delegate = self
        
        let notificationCenter: NotificationCenter = .default
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadDataIfWalletMatch(_:)),
            name: Web3TokenDAO.tokensDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: Web3TokenExtraDAO.tokenVisibilityDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadTokensFromRemote),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: Web3TransactionDAO.transactionDidUpdateNotification,
            object: nil
        )
        
        let pendingTransactionLoader = CommonWalletPendingTransactionLoader(
            session: session,
            walletID: wallet.walletID
        )
        self.pendingTransactionObserver = pendingTransactionLoader
        
        reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadTokensFromRemote()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pendingTransactionObserver?.start()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pendingTransactionObserver?.stop()
    }
    
    @objc private func reloadTokensFromRemote() {
        session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: wallet.walletID))
        session.managedTasks.submit(SyncWeb3TransactionTask(walletID: wallet.walletID))
    }
    
    @objc private func reloadDataIfWalletMatch(_ notification: Notification) {
        guard let id = notification.userInfo?[Web3TokenDAO.walletIDUserInfoKey] as? String else {
            return
        }
        guard id == wallet.walletID else {
            return
        }
        reloadData()
    }
    
    @objc private func reloadData() {
        Task { [weak self, session, wallet] in
            do {
                let walletID = wallet.walletID
                let addresses = try await session.web3Store.addresses.addresses(walletID: walletID)
                let chainIDs = Set(addresses.map(\.chainID))
                let importedSecret: CommonWalletImportedSecret?
                let action: WalletOverview.Action?
                let watchingAddresses: WatchingAddresses?
                switch wallet.category.knownCase {
                case .classic:
                    importedSecret = nil
                    action = .general
                    watchingAddresses = nil
                case .importedMnemonic:
                    let mnemonics = try await session.client.secrets { [walletID] store in
                        try store.importedMnemonics(walletID: walletID)
                    }
                    if let mnemonics {
                        importedSecret = .mnemonics(mnemonics)
                    } else {
                        importedSecret = nil
                    }
                    action = importedSecret == nil ? .importSecret(.importMnemonics) : .general
                    watchingAddresses = nil
                case .importedPrivateKey:
                    let privateKey = try await session.client.secrets { [walletID] store in
                        try store.importedPrivateKey(walletID: walletID)
                    }
                    if let privateKey {
                        let kind: Web3Chain.Kind? = .singleKindWallet(chainIDs: chainIDs)
                        switch kind {
                        case .bitcoin:
                            importedSecret = .privateKey(privateKey, .bitcoin)
                        case .pearl:
                            importedSecret = .privateKey(privateKey, .pearl)
                        case .evm:
                            importedSecret = .privateKey(privateKey, .evm)
                        case .solana:
                            importedSecret = .privateKey(privateKey, .solana)
                        case .none:
                            importedSecret = nil
                        }
                    } else {
                        importedSecret = nil
                    }
                    action = importedSecret == nil ? .importSecret(.importPrivateKey) : .general
                    watchingAddresses = nil
                case .watchAddress, .none:
                    importedSecret = nil
                    action = nil
                    watchingAddresses = WatchingAddresses(addresses: addresses)
                }
                
                let tray: WalletOverview.Tray?
                let pendingTransactions = try await session.web3Store.transactions.pendingTransactions(walletID: walletID)
                if let watchingAddresses {
                    let description = R.string.localizable.you_are_watching_address(
                        watchingAddresses.prettyFormatted
                    )
                    tray = .watching(description: description)
                } else if !pendingTransactions.isEmpty {
                    tray = .pendingTransactions(pendingTransactions)
                } else {
                    tray = nil
                }
                
                let tokensValue = try await session.web3Store.tokens.notHiddenUSDBalanceSum(walletID: walletID)
                let btcPrice = try await session.client.usdPrice(assetID: AssetID.btc)
                let overview = WalletOverview(
                    currency: session.client.fiatCurrency,
                    tokensValue: tokensValue,
                    perpsValue: 0,
                    cashValue: 0,
                    earnValue: 0,
                    btcPrice: btcPrice
                )
                let tokens = try await session.web3Store.tokens.notHiddenTokens(
                    walletID: walletID,
                    includesZeroBalanceItems: true,
                    limit: nil,
                )
                var sections: [Section] = [.overview]
                if tokens.isEmpty {
                    sections.append(.emptyIndicator)
                } else {
                    sections.append(.tokens)
                }
                guard let self = self else {
                    return
                }
                self.sections = sections
                self.overview = overview
                self.overviewAction = action
                self.overviewTray = tray
                self.importedSecret = importedSecret
                self.supportedChainIDs = chainIDs
                self.tokens = tokens
                self.watchingAddresses = watchingAddresses
                self.overviewActionHandler = CommonWalletOverviewActionHandler(
                    session: self.session,
                    wallet: wallet,
                    availability: self.availability,
                    supportedChainIDs: chainIDs,
                    watchingAddresses: watchingAddresses,
                    tradeSource: .tokenList,
                    responder: self
                )
                self.collectionView.reloadData()
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokensViewController")
            }
        }
    }
    
    @objc private func presentSearch(_ sender: Any) {
        let modelController = CommonWalletSearchModelController(
            session: session,
            wallet: wallet
        )
        modelController.delegate = self
        let search = WalletSearchViewController(session: session, modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    @objc private func presentMoreMenu(_ sender: Any) {
        let wallet = self.wallet
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.all_transactions(), style: .default, handler: { (_) in
            let history = Web3TransactionHistoryViewController(
                session: self.session,
                wallet: wallet,
                type: nil,
                availability: self.availability,
            )
            self.navigationController?.pushViewController(history, animated: true)
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.hidden_assets(), style: .default, handler: { (_) in
            let hidden = HiddenWeb3TokensViewController(session: self.session, wallet: wallet, availability: self.availability)
            self.navigationController?.pushViewController(hidden, animated: true)
        }))
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
}

extension Web3TokensViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch sections[section] {
        case .overview:
            1
        case .tokens:
            tokens?.count ?? 0
        case .emptyIndicator:
            1
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch sections[indexPath.section] {
        case .overview:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.wallet_overview, for: indexPath)!
            cell.load(overview: overview)
            cell.load(action: overviewAction, badges: session.badges)
            cell.load(tray: overviewTray)
            cell.delegate = overviewActionHandler
            return cell
        case .tokens:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.token, for: indexPath)!
            if let token = tokens?[indexPath.item] {
                cell.load(web3Token: token, currency: session.client.fiatCurrency)
            }
            return cell
        case .emptyIndicator:
            return collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.no_token_indicator, for: indexPath)!
        }
    }
    
}

extension Web3TokensViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let token = tokens?[indexPath.item] else {
            return
        }
        let viewController = Web3TokenViewController(
            session: session,
            wallet: wallet,
            token: token,
            availability: availability
        )
        navigationController?.pushViewController(viewController, animated: true)
    }
    
}

extension Web3TokensViewController: CommonWalletSearchModelController.Delegate {
    
    func commonWalletSearchModelController(
        _ controller: CommonWalletSearchModelController,
        didSelectToken token: Web3TokenItem,
    ) {
        let controller = Web3TokenViewController(
            session: session,
            wallet: wallet,
            token: token,
            availability: availability,
        )
        navigationController?.pushViewController(controller, animated: true)
    }
    
}
