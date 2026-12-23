import UIKit
import MixinServices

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
        center.addObserver(self, selector: #selector(assetsDidChange(_:)), name: TokenDAO.tokensDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(chainsDidChange(_:)), name: ChainDAO.chainsDidChangeNotification, object: nil)
        ConcurrentJobQueue.shared.addJob(job: RefreshTokenJob(assetID: token.assetID))
        
        center.addObserver(self, selector: #selector(snapshotsDidSave(_:)), name: SafeSnapshotDAO.snapshotDidSaveNotification, object: nil)
        center.addObserver(self, selector: #selector(inscriptionDidRefresh(_:)), name: RefreshInscriptionJob.didFinishNotification, object: nil)
        reloadSnapshots()
        
        queue.async { [weak self, token] in
            let products = PropertiesDAO.shared.jsonObject(
                forKey: .earnProducts,
                type: [EarnProduct].self
            )
            let earning = TokenEarningViewModel(
                token: token,
                products: products ?? []
            )
            DispatchQueue.main.async {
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
                        name: RefreshEarnProductJob.earnProductsDidUpdateNotification,
                        object: nil
                    )
                    ConcurrentJobQueue.shared.addJob(
                        job: RefreshEarnProductJob(notificationQueue: self.queue)
                    )
                }
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if availableForEarning {
            ConcurrentJobQueue.shared.addJob(
                job: RefreshEarnProductJob(notificationQueue: queue)
            )
        }
    }
    
    override func send() {
        let receiver = MixinTokenReceiverViewController(token: token)
        navigationController?.pushViewController(receiver, animated: true)
    }
    
    override func setTokenHidden(_ hidden: Bool) {
        let extra = TokenExtra(
            assetID: token.assetID,
            kernelAssetID: token.kernelAssetID,
            isHidden: hidden,
            balance: token.balance,
            updatedAt: Date().toUTCString()
        )
        DispatchQueue.global().async {
            if hidden {
                reporter.report(event: .hideAsset, tags: ["wallet": "main", "source": "asset_detail"])
            } else {
                reporter.report(event: .showAsset, tags: ["wallet": "main"])
            }
            TokenExtraDAO.shared.insertOrUpdateHidden(extra: extra)
        }
    }
    
    override func updateBalanceCell(_ cell: TokenBalanceCell) {
        cell.reloadData(token: token)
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
        let market = MarketViewController(token: token)
        market.pushingViewController = self
        navigationController?.pushViewController(market, animated: true)
        reporter.report(
            event: .marketDetail,
            tags: ["type": "spot", "source": "token_detail"]
        )
    }
    
    override func view(transaction: SafeSnapshotItem) {
        let inscriptionItem: InscriptionItem? = if let hash = transaction.inscriptionHash {
            InscriptionDAO.shared.inscriptionItem(with: hash)
        } else {
            nil
        }
        let viewController = SafeSnapshotViewController(
            token: token,
            snapshot: transaction,
            messageID: nil,
            inscription: inscriptionItem
        )
        navigationController?.pushViewController(viewController, animated: true)
        reporter.report(event: .transactionDetail, tags: ["source": "asset_detail"])
    }
    
    override func viewAllTransactions() {
        let history = MixinTransactionHistoryViewController(token: token)
        navigationController?.pushViewController(history, animated: true)
        reporter.report(event: .allTransactions, tags: ["source": "asset_detail"])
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
        guard let id = notification.userInfo?[TokenDAO.UserInfoKey.assetId] as? String else {
            return
        }
        guard id == token.assetID else {
            return
        }
        reloadToken()
    }
    
    @objc private func chainsDidChange(_ notification: Notification) {
        guard let id = notification.userInfo?[ChainDAO.UserInfoKey.chainId] as? String else {
            return
        }
        guard id == token.chainID else {
            return
        }
        reloadToken()
    }
    
    @objc private func snapshotsDidSave(_ notification: Notification) {
        guard let snapshots = notification.userInfo?[SafeSnapshotDAO.snapshotsUserInfoKey] as? [SafeSnapshot] else {
            return
        }
        guard snapshots.contains(where: { $0.assetID == token.assetID }) else {
            return
        }
        reloadSnapshots()
    }
    
    @objc private func inscriptionDidRefresh(_ notification: Notification) {
        // Not the best approach, but since inscriptions don’t refresh frequently, simply reload it.
        reloadSnapshots()
    }
    
    @objc private func earnProductsDidUpdate(_ notification: Notification) {
        guard let products = notification.userInfo?[RefreshEarnProductJob.UserInfoKey.products] as? [EarnProduct] else {
            return
        }
        let token = Queue.main.autoSync {
            self.token
        }
        let earning = TokenEarningViewModel(token: token, products: products)
        DispatchQueue.main.async {
            self.earning = earning
            UIView.performWithoutAnimation {
                self.collectionView.reloadSections([Section.earning.rawValue])
            }
        }
    }
    
    private func reloadToken() {
        let assetID = token.assetID
        queue.async { [weak self] in
            guard let token = TokenDAO.shared.tokenItem(assetID: assetID) else {
                return
            }
            DispatchQueue.main.sync {
                guard let self = self else {
                    return
                }
                self.token = token
                UIView.performWithoutAnimation {
                    self.collectionView.reloadSections([Section.warning.rawValue, Section.balance.rawValue])
                }
            }
        }
    }
    
    private func reloadSnapshots() {
        queue.async { [limit=transactionsCount, assetID=token.assetID, weak self] in
            let dao: SafeSnapshotDAO = .shared
            
            let pendingSnapshots = dao.snapshots(assetID: assetID, pending: true, limit: nil)
            
            let limitExceededTransactionSnapshots = dao.snapshots(assetID: assetID, pending: false, limit: limit + 1)
            let hasMoreSnapshots = limitExceededTransactionSnapshots.count > limit
            let transactionSnapshots = Array(limitExceededTransactionSnapshots.prefix(limit))
            let transactionSections = TransactionSection.sections(
                transactions: transactionSnapshots,
                hasMore: hasMoreSnapshots,
                dateRepresentation: { snapshot in
                    DateFormatter.dateSimple.string(from: snapshot.createdAt.toUTCDate())
                },
            )
            
            DispatchQueue.main.async {
                self?.reloadTransactions(pending: pendingSnapshots, finished: transactionSections)
            }
        }
    }
    
}

extension MixinTokenViewController: TokenBalanceCellDelegate {
    
    func tokenBalanceCellWantsToRevealOutputs(_ cell: TokenBalanceCell) {
        let outputs = OutputsViewController(token: token)
        navigationController?.pushViewController(outputs, animated: true)
    }
    
}

extension MixinTokenViewController: TokenActionView.Delegate {
    
    func tokenActionView(_ view: TokenActionView, wantsToPerformAction action: TokenAction) {
        switch action {
        case .receive:
            let deposit = DepositViewController(token: token, switchingBetweenNetworks: true)
            withAccountRecoveryChecked { [weak self] in
                self?.navigationController?.pushViewController(deposit, animated: true)
            }
        case .send:
            withAccountRecoveryChecked { [weak self] in
                self?.send()
            }
        case .trade:
            UserOperationAnalytics.tradeSource = .assetDetail
            let trade = TradeViewController(
                wallet: .privacy,
                trading: nil,
                sendAssetID: token.assetID,
                receiveAssetID: AssetID.erc20USDT,
                referral: nil
            )
            guard let trade else {
                return
            }
            withAccountRecoveryChecked { [weak self] in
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
            snapshot.type != SafeSnapshot.SnapshotType.pending.rawValue,
            snapshot.type != SafeSnapshot.SnapshotType.withdrawal.rawValue,
            snapshot.deposit == nil,
            snapshot.withdrawal == nil,
            let userId = snapshot.opponentUserID
        else {
            return
        }
        DispatchQueue.global().async {
            guard let user = UserDAO.shared.getUser(userId: userId) else {
                return
            }
            DispatchQueue.main.async { [weak self] in
                let vc = UserProfileViewController(user: user)
                self?.present(vc, animated: true, completion: nil)
            }
        }
    }
    
}
