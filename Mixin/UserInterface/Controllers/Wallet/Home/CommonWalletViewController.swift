import UIKit
import MixinClient
import OrderedCollections
import MixinFoundation

final class CommonWalletViewController: WalletViewController {
    
    private let maxNameUTF8Count = 32
    
    private var wallet: Web3Wallet
    private var importedSecret: CommonWalletImportedSecret?
    private var availability: Web3Wallet.Availability = .never
    private var supportedChainIDs: Set<String> = []
    private var tokens: OrderedDictionary<String, Web3TokenItem> = [:]
    private var transactions: OrderedDictionary<String, Web3Transaction> = [:]
    private var transactionTokenSymbols: [String: String] = [:]
    private var legacyRenaming: WalletDigest.LegacyClassicWalletRenaming?
    private var pendingTransactionObserver: CommonWalletPendingTransactionLoader?
    
    private weak var renamingInputController: UIAlertController?
    
    init(session: SignedInSession, wallet: Web3Wallet) {
        self.wallet = wallet
        super.init(session: session)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        titleLabel.text = ""
        switch wallet.category.knownCase {
        case .classic, .importedMnemonic, .importedPrivateKey, .none:
            break
        case .watchAddress:
            addIconIntoTitleView(image: R.image.watching_wallet())
        }
        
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
        
        collectionView.delegate = self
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
    
    override func searchAction(_ sender: Any) {
        let modelController = CommonWalletSearchModelController(session: session, wallet: wallet)
        modelController.delegate = self
        let search = WalletSearchViewController(session: session, modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    override func moreAction(_ sender: Any) {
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
        switch legacyRenaming {
        case .none, .required:
            break
        case .notInvolved, .done:
            sheet.addAction(UIAlertAction(title: R.string.localizable.rename_wallet(), style: .default, handler: { (_) in
                self.inputNewWalletName()
            }))
        }
        switch wallet.category.knownCase {
        case .classic, .none:
            break
        case .importedMnemonic:
            switch importedSecret {
            case .mnemonics(let mnemonics):
                sheet.addAction(UIAlertAction(title: R.string.localizable.show_mnemonic_phrase(), style: .default, handler: { (_) in
                    let introduction = AddWalletIntroductionViewController(
                        session: self.session,
                        action: .exportSecret(.mnemonics(mnemonics))
                    )
                    self.navigationController?.pushViewController(introduction, animated: true)
                }))
                sheet.addAction(UIAlertAction(title: R.string.localizable.show_private_key(), style: .default, handler: { (_) in
                    let introduction = ExportPrivateKeyNetworkSelectorViewController(session: self.session, wallet: wallet, mnemonics: mnemonics)
                    self.present(introduction, animated: true)
                }))
            default:
                break
            }
            sheet.addAction(UIAlertAction(title: R.string.localizable.delete_wallet(), style: .destructive, handler: { (_) in
                self.deleteWallet()
            }))
        case .importedPrivateKey:
            switch importedSecret {
            case let .privateKey(privateKey, kind):
                sheet.addAction(UIAlertAction(title: R.string.localizable.show_private_key(), style: .default, handler: { (_) in
                    let introduction = AddWalletIntroductionViewController(
                        session: self.session,
                        action: .exportSecret(.privateKey(privateKey, kind))
                    )
                    self.navigationController?.pushViewController(introduction, animated: true)
                }))
            default:
                break
            }
            sheet.addAction(UIAlertAction(title: R.string.localizable.delete_wallet(), style: .destructive, handler: { (_) in
                self.deleteWallet()
            }))
        case .watchAddress:
            sheet.addAction(UIAlertAction(title: R.string.localizable.delete_wallet(), style: .destructive, handler: { (_) in
                self.deleteWallet()
            }))
        }
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
    override func configure(tokenCell: TokenCell, withTokenOf assetID: String) {
        guard let token = tokens[assetID] else {
            return
        }
        tokenCell.load(web3Token: token, currency: session.client.fiatCurrency)
    }
    
    override func configure(transactionCell: TransactionCell, withTransactionOf id: String) {
        guard let transaction = transactions[id] else {
            return
        }
        transactionCell.load(transaction: transaction, symbols: transactionTokenSymbols)
    }
    
    override func viewAllTokens() {
        let tokens = Web3TokensViewController(session: self.session, wallet: wallet)
        navigationController?.pushViewController(tokens, animated: true)
    }
    
    override func viewAllTransactions() {
        let history = Web3TransactionHistoryViewController(
            session: self.session,
            wallet: wallet,
            type: nil,
            availability: availability,
        )
        self.navigationController?.pushViewController(history, animated: true)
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
        let displayItemsCount = itemsCount
        let hasMoreDeterminatingItemsCount = itemsCount + 1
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
                
                let availability = Web3Wallet.Availability(
                    wallet: wallet,
                    importedSecret: importedSecret,
                    supportedChainIDs: chainIDs,
                )
                
                let remoteBanners = try await AppBanner.loadFromCache(
                    client: session.client,
                    placement: .wallet,
                    chainIDs: chainIDs,
                )
                
                let tray: WalletOverview.Tray?
                if let watchingAddresses {
                    let description = R.string.localizable.you_are_watching_address(
                        watchingAddresses.prettyFormatted
                    )
                    tray = .watching(description: description)
                } else {
                    let pendingTransactions = try await session.web3Store.transactions.pendingTransactions(walletID: walletID)
                    if pendingTransactions.isEmpty {
                        tray = nil
                    } else {
                        tray = .pendingTransactions(pendingTransactions)
                    }
                }
                
                var snapshot = DataSourceSnapshot()
                
                let tokens = try await session.web3Store.tokens.notHiddenTokens(
                    walletID: walletID,
                    includesZeroBalanceItems: true,
                    limit: hasMoreDeterminatingItemsCount,
                )
                let hasMoreToken = tokens.count > displayItemsCount
                let hasPositiveBalanceToken = tokens.contains { item in
                    item.decimalBalance > 0
                }
                let displayTokens = tokens
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, item in
                        result[item.assetID] = item
                    }
                
                let transactions = try await session.web3Store.transactions.transactions(
                    walletID: walletID,
                    offset: nil,
                    filter: .init(),
                    order: .newest,
                    limit: hasMoreDeterminatingItemsCount,
                )
                let hasTransaction = !transactions.isEmpty
                let hasMoreTransactions = transactions.count > displayItemsCount
                let displayTransactions = transactions
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, item in
                        result[item.transactionHash] = item
                    }
                var assetIDs: Set<String> = []
                for tx in displayTransactions.values {
                    assetIDs.formUnion(tx.allAssetIDs)
                }
                let tokenSymbols = try await session.web3Store.tokens.tokenSymbols(ids: Array(assetIDs))
                    .mapValues { symbol in
                        TextTruncation.truncateTail(string: symbol, prefixCount: 8)
                    }
                
                let tokensValue = try await session.web3Store.tokens.notHiddenUSDBalanceSum(walletID: walletID)
                let currency = session.client.fiatCurrency
                let formattedTokensValue = CurrencyFormatter.localizedString(
                    from: tokensValue * currency.decimalRate,
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol(currency)
                )
                let btcPrice = try await session.client.usdPrice(assetID: AssetID.btc)
                let overview = WalletOverview(
                    currency: currency,
                    tokensValue: tokensValue,
                    perpsValue: 0,
                    cashValue: 0,
                    earnValue: 0,
                    btcPrice: btcPrice
                )
                
                let isAvailable = switch availability {
                case .always:
                    true
                case .never, .afterImportingMnemonics, .afterImportingPrivateKey:
                    false
                }
                if !isAvailable || hasPositiveBalanceToken || hasTransaction {
                    snapshot.appendSections([.overview])
                    snapshot.appendItems([.overview], toSection: .overview)
                } else {
                    snapshot.appendSections([.emptyWalletInstruction])
                    snapshot.appendItems([.emptyWalletInstruction], toSection: .emptyWalletInstruction)
                }
                
                if !tokens.isEmpty {
                    snapshot.appendSections([.tokens])
                    snapshot.appendItems(
                        displayTokens.values.map({ Item.token(assetID: $0.assetID) }),
                        toSection: .tokens
                    )
                }
                if !transactions.isEmpty {
                    snapshot.appendSections([.transactions])
                    snapshot.appendItems(
                        displayTransactions.values.map({ Item.transaction(id: $0.transactionHash) }),
                        toSection: .transactions
                    )
                }
                
                snapshot.appendSections([.support, .benefit])
                snapshot.appendItems(
                    [.support(.contactUs), .support(.helpCenter)],
                    toSection: .support
                )
                snapshot.appendItems(
                    [.benefit(.commonWallet)],
                    toSection: .benefit
                )
                
                let renaming = WalletDigest.LegacyClassicWalletRenaming(
                    wallet: .common(wallet),
                    hasLegacyAddress: addresses.contains { $0.path == nil }
                )
                
                guard let self = self else {
                    return
                }
                self.overview = overview
                self.overviewAction = action
                self.overviewTray = tray
                
                self.importedSecret = importedSecret
                self.availability = availability
                self.supportedChainIDs = chainIDs
                
                self.tokens = displayTokens
                self.tokensValue = formattedTokensValue
                self.hasMoreTokens = hasMoreToken
                
                self.transactions = displayTransactions
                self.transactionTokenSymbols = tokenSymbols
                self.hasMoreTransactions = hasMoreTransactions
                
                self.legacyRenaming = renaming
                switch renaming {
                case .required:
                    self.title = R.string.localizable.common_wallet()
                    self.titleLabel.text = R.string.localizable.common_wallet()
                    self.renameLegacyClassicWallet()
                case .notInvolved, .done:
                    self.title = wallet.name
                    self.titleLabel.text = wallet.name
                }
                self.walletActionHandler = CommonWalletOverviewActionHandler(
                    session: self.session,
                    wallet: wallet,
                    availability: availability,
                    supportedChainIDs: chainIDs,
                    watchingAddresses: watchingAddresses,
                    tradeSource: .walletHome,
                    responder: self
                )
                self.insertReferralSection(into: &snapshot)
                self.applySnapshot(snapshot, remoteBanners: remoteBanners, mode: .reloadData)
                self.reloadBannersIfAllowed(chainIDs: chainIDs)
                self.updateDappConnectionWalletIfNeeded()
            } catch {
                session.client.logs.reportWalletError(error, category: "CommonWalletViewController")
            }
        }
    }
    
    @objc private func renamingInputChanged(_ sender: UITextField) {
        guard
            let controller = renamingInputController,
            let text = controller.textFields?.first?.text
        else {
            return
        }
        let count = text.utf8.count
        controller.actions[1].isEnabled = count > 0
            && count <= maxNameUTF8Count
            && text != wallet.name
    }
    
}

extension CommonWalletViewController: UITextFieldDelegate {
    
    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        let text = (textField.text ?? "") as NSString
        let newText = text.replacingCharacters(in: range, with: string)
        return newText.utf8.count <= maxNameUTF8Count
    }
    
}

extension CommonWalletViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else {
            return
        }
        switch item {
        case .overview, .emptyWalletInstruction, .cash, .earn, .perpsPosition, .collectible, .perpsTopMover, .referral, .benefit:
            break
        case let .banner(banner, _):
            bannerController.handleSelection(of: banner)
        case .token(let assetID):
            if let token = tokens[assetID] {
                let viewController = Web3TokenViewController(
                    session: self.session,
                    wallet: wallet,
                    token: token,
                    availability: availability
                )
                navigationController?.pushViewController(viewController, animated: true)
            }
        case .transaction(let id):
            if let transaction = transactions[id] {
                let viewController = Web3TransactionViewController(
                    session: session,
                    wallet: wallet,
                    transaction: transaction,
                    availability: availability,
                )
                navigationController?.pushViewController(viewController, animated: true)
            }
        case .support(let support):
           request(support: support)
        }
    }
    
}

extension CommonWalletViewController: CommonWalletSearchModelController.Delegate {
    
    func commonWalletSearchModelController(
        _ controller: CommonWalletSearchModelController,
        didSelectToken token: Web3TokenItem,
    ) {
        let controller = Web3TokenViewController(
            session: self.session,
            wallet: wallet,
            token: token,
            availability: availability,
        )
        navigationController?.pushViewController(controller, animated: true)
    }
    
}

extension CommonWalletViewController {
    
    private func renameLegacyClassicWallet() {
        guard legacyRenaming == .required else {
            assertionFailure()
            return
        }
        // During the renaming process, the backend will check the state of the wallet.
        // If its category is classic and it has no path, the backend will assign
        // a default path with index 0. Therefore, after renaming, the wallet’s addresses
        // should be updated to avoid renaming it again.
        session.client.logs.web3.info(category: "WalletView", message: "Will rename legacy wallet")
        let walletID = wallet.walletID
        Task { [weak self, session] in
            do {
                let wallet = try await session.route.web3.renameWallet(
                    id: walletID,
                    name: R.string.localizable.common_wallet(),
                )
                try await session.web3Store.wallets.save(wallets: [wallet], addresses: [])
                let addresses = try await session.route.web3.addresses(walletID: walletID)
                try await session.web3Store.addresses.save(addresses: addresses)
                guard let self else {
                    return
                }
                self.wallet = wallet
                self.legacyRenaming = .done
                self.title = wallet.name
                self.titleLabel.text = wallet.name
            } catch {
                session.client.logs.web3.error(category: "WalletView", message: "Migrate: \(error)")
            }
        }
    }
    
    private func updateDappConnectionWalletIfNeeded() {
        switch availability {
        case .always:
            if session.client.userDefaults.wallet[.dappConnectionWalletID] != wallet.walletID {
                session.client.userDefaults.wallet[.dappConnectionWalletID] = wallet.walletID
                UIApplication.shared.homeContainerViewController?.clipSwitcher.reloadWebViews()
                session.walletConnect.updateSessions(with: wallet)
            }
        case .never, .afterImportingMnemonics, .afterImportingPrivateKey:
            break
        }
    }
    
    private func inputNewWalletName() {
        let input = UIAlertController(title: R.string.localizable.rename_wallet(), message: nil, preferredStyle: .alert)
        input.addTextField { textField in
            textField.text = self.wallet.name
            textField.addTarget(self, action: #selector(self.renamingInputChanged(_:)), for: .editingChanged)
            textField.delegate = self
        }
        input.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        let saveAction = UIAlertAction(title: R.string.localizable.save(), style: .default) { _ in
            self.renameWallet()
        }
        saveAction.isEnabled = false
        input.addAction(saveAction)
        renamingInputController = input
        present(input, animated: true)
    }
    
    private func renameWallet() {
        guard let name = renamingInputController?.textFields?.first?.text else {
            return
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task { [weak self, session, wallet] in
            do {
                let updated = try await session.route.web3.renameWallet(id: wallet.walletID, name: name)
                try await session.web3Store.wallets.save(wallets: [updated], addresses: [])
                self?.wallet = updated
                self?.title = updated.name
                self?.titleLabel.text = updated.name
                hud.set(style: .notification, text: R.string.localizable.changed())
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
    private func deleteWallet() {
        let deleteWallet = DeleteWalletViewController(session: session, wallet: wallet) { [weak self] in
            guard let self else {
                return
            }
            self.switchFromWallets(self)
        }
        let authentication = AuthenticationViewController(session: session, intent: deleteWallet)
        present(authentication, animated: true)
    }
    
}
