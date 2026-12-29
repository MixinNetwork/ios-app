import UIKit
import MixinClient
import MixinFoundation

final class MixinTokenViewController: TokenViewController<MixinTokenItem, SafeSnapshotItem> {
    
    private var availableForEarning = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = NavigationTitleView(
            title: token.name,
            subtitle: token.depositNetworkName
        )
        collectionView.reloadData()
        
        let center: NotificationCenter = .default
        center.addObserver(self, selector: #selector(balanceDidUpdate(_:)), name: UTXOService.balanceDidUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(assetsDidChange(_:)), name: UserStore.Tokens.didChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(chainsDidChange(_:)), name: UserStore.Chains.didChangeNotification, object: nil)
        session.managedTasks.submit(RefreshTokenTask(assetID: token.assetID))
        
        center.addObserver(self, selector: #selector(snapshotsDidSave(_:)), name: UserStore.SafeSnapshots.didSaveNotification, object: nil)
        center.addObserver(self, selector: #selector(inscriptionDidRefresh(_:)), name: RefreshInscriptionTask.didFinishNotification, object: nil)
        reloadSnapshots()
        
        Task { [weak self, token, session] in
            do {
                let products: [EarnProduct]? = try await session.client.properties.jsonObject(forKey: .earnProducts)
                let earning = TokenEarningViewModel(
                    token: token,
                    products: products ?? []
                )
                guard let self else {
                    return
                }
                self.earning = earning
                UIView.performWithoutAnimation {
                    self.collectionView.reloadSections([Section.earning.rawValue])
                }
                if earning != nil {
                    self.availableForEarning = true
                    center.addObserver(
                        self,
                        selector: #selector(self.earnProductsDidUpdate(_:)),
                        name: RefreshEarnProductTask.didUpdateNotification,
                        object: nil
                    )
                    self.session.managedTasks.submit(RefreshEarnProductTask())
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if availableForEarning {
            session.managedTasks.submit(RefreshEarnProductTask())
        }
    }
    
    override func send() {
        let receiver = MixinTokenReceiverViewController(session: session, token: token)
        navigationController?.pushViewController(receiver, animated: true)
    }
    
    override func setTokenHidden(_ hidden: Bool) {
        let extra = TokenExtra(
            assetID: token.assetID,
            kernelAssetID: token.kernelAssetID,
            isHidden: hidden,
            balance: token.balance,
            updatedAt: Date().rfc3339String()
        )
        Task { [session] in
            do {
                if hidden {
                    EventReporting.report(event: .hideAsset, tags: ["wallet": "main", "source": "asset_detail"])
                } else {
                    EventReporting.report(event: .showAsset, tags: ["wallet": "main"])
                }
                try await session.client.setTokenHidden(extra)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }
    }
    
    override func updateBalanceCell(_ cell: TokenBalanceCell) {
        cell.reloadData(token: token, currency: session.client.fiatCurrency)
        cell.actionView.delegate = self
        cell.delegate = self
    }
    
    override func collectionView(
        _ collectionView: UICollectionView,
        cellForTransaction transaction: SafeSnapshotItem,
        at indexPath: IndexPath,
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: R.reuseIdentifier.transaction,
            for: indexPath,
        )!
        cell.load(snapshot: transaction)
        cell.delegate = self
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
    
    override func view(transaction: SafeSnapshotItem) {
        Task {
            do {
                let viewController = try await SafeSnapshotViewController(
                    session: session,
                    token: token,
                    snapshot: transaction,
                )
                navigationController?.pushViewController(viewController, animated: true)
                EventReporting.report(event: .transactionDetail, tags: ["source": "asset_detail"])
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }

    }
    
    override func viewAllTransactions() {
        let history = MixinTransactionHistoryViewController(session: session, token: token)
        navigationController?.pushViewController(history, animated: true)
        EventReporting.report(event: .allTransactions, tags: ["source": "asset_detail"])
    }
    
    @objc private func balanceDidUpdate(_ notification: Notification) {
        guard let id = notification.userInfo?[UTXOService.assetIDUserInfoKey] as? String else {
            return
        }
        guard id == token.assetID else {
            return
        }
        reloadToken()
    }
    
    @objc private func assetsDidChange(_ notification: Notification) {
        guard let id = notification.userInfo?[UserStore.Tokens.assetIDUserInfoKey] as? String else {
            return
        }
        guard id == token.assetID else {
            return
        }
        reloadToken()
    }
    
    @objc private func chainsDidChange(_ notification: Notification) {
        guard let id = notification.userInfo?[UserStore.Chains.chainIDUserInfoKey] as? String else {
            return
        }
        guard id == token.chainID else {
            return
        }
        reloadToken()
    }
    
    @objc private func snapshotsDidSave(_ notification: Notification) {
        guard let snapshots = notification.userInfo?[UserStore.SafeSnapshots.snapshotsUserInfoKey] as? [SafeSnapshot] else {
            return
        }
        guard snapshots.isEmpty || snapshots.contains(where: { $0.assetID == token.assetID }) else {
            return
        }
        reloadSnapshots()
    }
    
    @objc private func inscriptionDidRefresh(_ notification: Notification) {
        // Not the best approach, but since inscriptions don’t refresh frequently, simply reload it.
        reloadSnapshots()
    }
    
    @objc private func earnProductsDidUpdate(_ notification: Notification) {
        guard let products = notification.userInfo?[RefreshEarnProductTask.UserInfoKey.products] as? [EarnProduct] else {
            return
        }
        earning = TokenEarningViewModel(token: token, products: products)
        UIView.performWithoutAnimation {
            collectionView.reloadSections([Section.earning.rawValue])
        }
    }
    
    private func reloadToken() {
        let assetID = token.assetID
        Task { [weak self, session] in
            do {
                guard let token = try await session.client.tokenItem(assetID: assetID) else {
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
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }
    }
    
    private func reloadSnapshots() {
        Task { [session, limit = transactionsCount, assetID = token.assetID, weak self] in
            do {
                let pendingSnapshots: [SafeSnapshotItem] = try await session.client.recentSnapshots(
                    assetID: assetID,
                    pending: true,
                    limit: nil,
                )
                let limitExceededTransactionSnapshots: [SafeSnapshotItem] = try await session.client.recentSnapshots(
                    assetID: assetID,
                    pending: false,
                    limit: limit + 1,
                )
                let hasMoreSnapshots = limitExceededTransactionSnapshots.count > limit
                let transactionSnapshots = Array(limitExceededTransactionSnapshots.prefix(limit))
                let transactionSections = TransactionSection.sections(
                    transactions: transactionSnapshots,
                    hasMore: hasMoreSnapshots,
                    dateRepresentation: { item in
                        DateFormatter.dateSimple.string(fromRFC3339: item.snapshot.createdAt) ?? ""
                    },
                )
                
                self?.reloadTransactions(pending: pendingSnapshots, finished: transactionSections)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }
    }
    
}

extension MixinTokenViewController: TokenBalanceCellDelegate {
    
    func tokenBalanceCellWantsToRevealOutputs(_ cell: TokenBalanceCell) {
        let outputs = OutputsViewController(session: session, kernelAssetID: token.kernelAssetID)
        navigationController?.pushViewController(outputs, animated: true)
    }
    
}

extension MixinTokenViewController: TokenActionView.Delegate {
    
    func tokenActionView(_ view: TokenActionView, wantsToPerformAction action: TokenAction) {
        switch action {
        case .receive:
            let deposit = DepositViewController(session: session, token: token, switchingBetweenNetworks: true)
            withAccountRecoveryChecked(session: session) { [weak self] in
                self?.navigationController?.pushViewController(deposit, animated: true)
            }
        case .send:
            withAccountRecoveryChecked(session: session) { [weak self] in
                self?.send()
            }
        case .trade:
            UserOperationAnalytics.tradeSource = .assetDetail
            let trade = TradeViewController(
                session: session,
                wallet: .privacy,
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

extension MixinTokenViewController: TransactionCell.Delegate {
    
    func transactionCellDidSelectIcon(_ cell: TransactionCell) {
        guard
            let indexPath = collectionView.indexPath(for: cell),
            case let .transaction(snapshot) = transactionRow(at: indexPath),
            let userId = snapshot.opponentUserID
        else {
            return
        }
        Task { [weak self, session] in
            do {
                guard let user = try await session.client.users.fetchItem(id: userId) else {
                    return
                }
                guard let self else {
                    return
                }
                let vc = UserProfileViewController(session: session, user: user)
                present(vc, animated: true, completion: nil)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenViewController")
            }
        }
    }
    
}
