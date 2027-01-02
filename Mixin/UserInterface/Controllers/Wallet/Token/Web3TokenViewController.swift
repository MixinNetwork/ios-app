import UIKit
import MixinClient
import MixinFoundation

final class Web3TokenViewController: TokenViewController<Web3TokenItem, Web3Transaction> {
    
    private let wallet: Web3Wallet
    private let availability: Web3Wallet.Availability
    
    private var transactionTokenSymbols: [String: String] = [:]
    
    init(session: SignedInSession, wallet: Web3Wallet, token: Web3TokenItem, availability: Web3Wallet.Availability) {
        self.wallet = wallet
        self.availability = availability
        super.init(session: session, token: token)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = NavigationTitleView(
            title: token.name,
            subtitle: token.depositNetworkName
        )
        collectionView.reloadData()
        
        let notificationCenter: NotificationCenter = .default
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadToken),
            name: Web3TokenDAO.tokensDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadSnapshots),
            name: Web3TokenDAO.tokensDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadIfContains(_:)),
            name: Web3TransactionDAO.transactionDidUpdateNotification,
            object: nil
        )
        
        reloadSnapshots()
        Task { [session, token] in
            do {
                guard let address = try await session.web3Store.addresses.address(
                    walletID: token.walletID,
                    chainID: token.chainID,
                ) else {
                    return
                }
                let refreshed = try await session.route.web3.asset(assetID: token.assetID, address: address.destination)
                try await session.web3Store.tokens.save(tokens: [refreshed], zeroOutOthers: false)
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenViewController")
            }
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let walletID = token.walletID
        session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
        session.managedTasks.submit(ReviewPendingWeb3RawTransactionTask(walletID: walletID))
        Task { [session] in
            let task = ReviewPendingWeb3TransactionTask(walletID: walletID)
            await session.client.managedTaskQueue.enqueue(task, in: session)
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let walletID = token.walletID
        Task { [session] in
            let key = ReviewPendingWeb3TransactionTask(walletID: walletID).key
            await session.client.managedTaskQueue.cancel(key: key)
        }
    }
    
    override func send() {
        Task {
            do {
                guard
                    let chain = Web3Chain.chain(chainID: token.chainID),
                    let wallet = try await session.web3Store.wallets.wallet(id: token.walletID),
                    let address = try await session.web3Store.addresses.address(walletID: token.walletID, chainID: chain.chainID)
                else {
                    return
                }
                let payment = Web3SendingTokenPayment(
                    wallet: wallet,
                    chain: chain,
                    token: token,
                    fromAddress: address
                )
                let selector = Web3TokenReceiverViewController(session: session, payment: payment)
                self.navigationController?.pushViewController(selector, animated: true)
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenViewController")
            }
        }

    }
    
    override func setTokenHidden(_ hidden: Bool) {
        Task { [token, session] in
            do {
                let dao = session.web3Store.tokens
                if hidden {
                    EventReporting.report(event: .hideAsset, tags: ["wallet": "web3", "source": "asset_detail"])
                    try await dao.hide(walletID: token.walletID, assetID: token.assetID)
                } else {
                    EventReporting.report(event: .showAsset, tags: ["wallet": "web3"])
                    try await dao.unhide(walletID: token.walletID, assetID: token.assetID)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenViewController")
            }
        }
    }
    
    override func updateBalanceCell(_ cell: TokenBalanceCell) {
        cell.reloadData(web3Token: token, currency: session.client.fiatCurrency)
        switch availability {
        case .always, .afterImportingMnemonics, .afterImportingPrivateKey:
            cell.showActionView()
            cell.actionView.delegate = self
        case .never:
            cell.hideActionView()
        }
        cell.delegate = self
    }
    
    override func collectionView(
        _ collectionView: UICollectionView,
        cellForTransaction transaction: Web3Transaction,
        at indexPath: IndexPath,
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: R.reuseIdentifier.transaction,
            for: indexPath,
        )!
        cell.load(transaction: transaction, symbols: transactionTokenSymbols)
        return cell
    }
    
    override func viewMarket() {
        let market = MarketViewController(session: session, token: token)
        market.pushingViewController = self
        navigationController?.pushViewController(market, animated: true)
        EventReporting.report(
            event: .marketDetail,
            tags: ["type": "spot", "source": "token_detail"]
        )
    }
    
    override func view(transaction: Web3Transaction) {
        let viewController = Web3TransactionViewController(
            session: session,
            wallet: wallet,
            transaction: transaction,
            availability: availability,
        )
        navigationController?.pushViewController(viewController, animated: true)
    }
    
    override func viewAllTransactions() {
        let history = Web3TransactionHistoryViewController(
            session: session,
            wallet: wallet,
            token: token,
            availability: availability,
        )
        navigationController?.pushViewController(history, animated: true)
    }
    
    @objc private func reloadToken() {
        Task { [session, token, weak self] in
            do {
                guard let token = try await session.web3Store.tokens.token(walletID: token.walletID, assetID: token.assetID) else {
                    return
                }
                guard let self = self else {
                    return
                }
                self.token = token
                UIView.performWithoutAnimation {
                    self.collectionView.reloadSections([Section.warning.rawValue, Section.balance.rawValue])
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenViewController")
            }
        }
    }
    
    @objc private func reloadSnapshots() {
        Task { [session, limit = transactionsCount, token, weak self] in
            do {
                let limitExceededTransactions = try await session.web3Store.transactions.transactions(
                    walletID: token.walletID,
                    assetID: token.assetID,
                    limit: limit + 1
                )
                let hasMoreTransactions = limitExceededTransactions.count > limit
                let transactions = Array(limitExceededTransactions.prefix(limit))
                let transactionSections = TransactionSection.sections(
                    transactions: transactions,
                    hasMore: hasMoreTransactions,
                    dateRepresentation: { transaction in
                        if let date = transaction.transactionAtDate {
                            DateFormatter.dateSimple.string(from: date)
                        } else {
                            transaction.transactionAt
                        }
                    },
                )
                var assetIDs: Set<String> = []
                for transaction in transactions {
                    assetIDs.formUnion(transaction.allAssetIDs)
                }
                let tokenSymbols = try await session.web3Store.tokens.tokenSymbols(ids: Array(assetIDs))
                    .mapValues { symbol in
                        TextTruncation.truncateTail(string: symbol, prefixCount: 8)
                    }
                guard let self else {
                    return
                }
                self.transactionTokenSymbols = tokenSymbols
                self.reloadTransactions(pending: [], finished: transactionSections)
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenViewController")
            }
        }
    }
    
    @objc private func reloadIfContains(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let transactions = userInfo[Web3TransactionDAO.UserInfoKey.transactions] as? [Web3Transaction],
            transactions.contains(where: { [$0.sendAssetID, $0.receiveAssetID].contains(token.assetID) })
        else {
            return
        }
        reloadSnapshots()
    }
    
}

extension Web3TokenViewController: TokenActionView.Delegate {
    
    func tokenActionView(_ view: TokenActionView, wantsToPerformAction action: TokenAction) {
        switch availability {
        case .always:
            break
        case .never:
            return
        case .afterImportingMnemonics:
            let tip = PopupTipViewController(session: session, tip: .importMnemonics(wallet))
            present(tip, animated: true)
            return
        case let .afterImportingPrivateKey(kind):
            let tip = PopupTipViewController(session: session, tip: .importPrivateKey(wallet, kind))
            present(tip, animated: true)
            return
        }
        switch action {
        case .receive:
            withAccountRecoveryChecked(session: session) { [weak self, session, wallet, token] in
                let selector = Web3TokenSenderSelectorViewController(
                    session: session,
                    receivingWallet: wallet,
                    receivingToken: token
                )
                self?.navigationController?.pushViewController(selector, animated: true)
            }
        case .send:
            withAccountRecoveryChecked(session: session) { [weak self] in
                self?.send()
            }
        case .trade:
            UserOperationAnalytics.tradeSource = .assetDetail
            let trade = TradeViewController(
                session: session,
                wallet: .common(wallet),
                trading: nil,
                sendAssetID: token.assetID,
                receiveAssetID: AssetID.erc20USDT,
                referral: nil
            )
            guard let trade else {
                return
            }
            withAccountRecoveryChecked(session: session) { [weak self] in
                self?.navigationController?.pushViewController(trade, animated: true)
            }
        case .buy:
            break
        }
    }
    
}

extension Web3TokenViewController: TokenBalanceCellDelegate {
    
    func tokenBalanceCellWantsToRevealOutputs(_ cell: TokenBalanceCell) {
        let outputs = Web3OutputsViewController(web3Store: session.web3Store, token: token)
        navigationController?.pushViewController(outputs, animated: true)
    }
    
}
