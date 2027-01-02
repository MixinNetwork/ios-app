import UIKit
import MixinClient

final class AddressViewController: UIViewController {
    
    private enum Section: Int, CaseIterable {
        case info
        case transactions
    }
    
    private struct Info {
        let title: String
        let value: String
    }
    
    private enum TransactionItem {
        case emptyIndicator
        case snapshot(SafeSnapshotItem)
        case web3Transaction(Web3Transaction)
    }
    
    private enum Source {
        case privacy
        case common(Web3Wallet, Web3Wallet.Availability)
    }
    
    private let displayTransactionsCount = 10
    private let infoReuseIdentifier = "info"
    
    private let session: SignedInSession
    private let address: AddressItem
    private let network: AddressBookNetwork?
    private let infos: [Info]
    
    private weak var collectionView: UICollectionView!
    
    private var source: Source?
    private var transactionItems: [TransactionItem] = []
    private var hasMoreTransactions = false
    private var transactionTokenSymbols: [String: String] = [:]
    
    init(session: SignedInSession, address: AddressItem, network: AddressBookNetwork?) {
        var infos: [Info] = [
            Info(title: R.string.localizable.label(), value: address.label),
            Info(title: R.string.localizable.address(), value: address.destination),
            Info(
                title: R.string.localizable.network(),
                value: network?.name ?? AddressBookNetwork.name(chainID: address.chainId, chain: nil),
            ),
        ]
        if !address.tag.isEmpty {
            infos.append(Info(title: R.string.localizable.memo(), value: address.tag))
        }
        self.session = session
        self.address = address
        self.network = network
        self.infos = infos
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.address()
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_title_more(),
            target: self,
            action: #selector(showMoreActions(_:))
        )
        
        let backgroundKind = SectionBackgroundView.CornerRadius.small.rawValue
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, let section = Section(rawValue: sectionIndex) else {
                return nil
            }
            switch section {
            case .info:
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(62))
                let item = NSCollectionLayoutItem(layoutSize: size)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
                let infoSection = NSCollectionLayoutSection(group: group)
                infoSection.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 10, trailing: 20)
                let background = NSCollectionLayoutDecorationItem.background(elementKind: backgroundKind)
                background.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 0, trailing: 20)
                infoSection.decorationItems = [background]
                return infoSection
            case .transactions:
                let insets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                var config = UICollectionLayoutListConfiguration(appearance: .plain)
                config.backgroundColor = .clear
                config.showsSeparators = false
                config.headerMode = .supplementary
                config.headerTopPadding = 0
                config.footerMode = self.hasMoreTransactions ? .supplementary : .none
                
                let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                section.contentInsets = insets
                section.interGroupSpacing = 20
                
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(57)),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top,
                )
                header.contentInsets = insets
                section.boundarySupplementaryItems = [header]
                if self.hasMoreTransactions {
                    let footer = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(56)),
                        elementKind: UICollectionView.elementKindSectionFooter,
                        alignment: .bottom,
                    )
                    footer.contentInsets = insets
                    section.boundarySupplementaryItems.append(footer)
                } else {
                    section.contentInsets.bottom = 20
                }
                
                let background = NSCollectionLayoutDecorationItem.background(elementKind: backgroundKind)
                background.contentInsets = insets
                section.decorationItems = [background]
                return section
            }
        }
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 10
        layout.configuration = configuration
        layout.register(SectionBackgroundView.self, forDecorationViewOfKind: backgroundKind)
        
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        collectionView.alwaysBounceVertical = true
        collectionView.register(
            AddressBookInfoCell.self,
            forCellWithReuseIdentifier: infoReuseIdentifier
        )
        collectionView.register(
            R.nib.tradeSectionHeaderView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
        )
        collectionView.register(
            TradeViewAllFooterView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: TradeViewAllFooterView.reuseIdentifier,
        )
        collectionView.register(R.nib.noTransactionIndicatorCell)
        collectionView.register(R.nib.transactionCell)
        view.addSubview(collectionView)
        collectionView.snp.makeEdgesEqualToSuperview()
        self.collectionView = collectionView
        collectionView.dataSource = self
        collectionView.delegate = self
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(addressDidChange(_:)),
            name: UserStore.Addresses.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadTransactions),
            name: UserStore.SafeSnapshots.didSaveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadTransactions),
            name: Web3TransactionDAO.transactionDidUpdateNotification,
            object: nil
        )
        reloadTransactions()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let rawValue = session.client.userDefaults.wallet[.lastSelectedWalletRawValue]
        if case let .common(walletID) = Wallet.Identifier(rawValue: rawValue) {
            session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
        }
    }

    @objc private func showMoreActions(_ sender: Any) {
        let delete = UIAlertAction(
            title: R.string.localizable.delete_address(),
            style: .destructive
        ) { [session, address, network, weak self] _ in
            AddressBookTokenLoader.load(
                session: session,
                assetID: address.assetId,
                chain: network?.chain
            ) { [weak self] token in
                let preview = EditAddressPreviewViewController(
                    session: session,
                    token: token,
                    label: address.label,
                    destination: address.destination,
                    tag: address.tag,
                    action: .delete(id: address.addressId),
                )
                self?.navigationController?.present(preview, animated: true)
            }
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(delete)
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
    @objc private func addressDidChange(_ notification: Notification) {
        let addressID = address.addressId
        let session = self.session
        Task { [weak self] in
            guard (try? await session.client.userStore { try await $0.withdrawalAddress(id: addressID) }) == nil else {
                return
            }
            await MainActor.run { [weak self] in
                guard let self, let navigationController = self.navigationController else {
                    return
                }
                if navigationController.topViewController == self {
                    navigationController.popViewController(animated: true)
                } else {
                    navigationController.viewControllers.removeAll { $0 == self }
                }
            }
        }
    }
    
    @objc private func reloadTransactions() {
        let session = self.session
        let address = self.address
        let limit = displayTransactionsCount
        Task { [weak self] in
            let source: Source
            let transactions: [TransactionItem]
            let hasMore: Bool
            var tokenSymbols: [String: String] = [:]
            let rawValue = session.client.userDefaults.wallet[.lastSelectedWalletRawValue]
            if case let .common(walletID) = Wallet.Identifier(rawValue: rawValue),
               let wallet = try? await session.web3Store.wallets.wallet(id: walletID)
            {
                let supportedChainIDs = (try? await session.web3Store.addresses.chainIDs(walletID: wallet.walletID)) ?? []
                let hasSecret = (try? await wallet.hasSecret(client: session.client)) ?? false
                let availability: Web3Wallet.Availability = if hasSecret {
                    .always
                } else {
                    Web3Wallet.Availability(
                        wallet: wallet,
                        importedSecret: nil,
                        supportedChainIDs: supportedChainIDs
                    )
                }
                source = .common(wallet, availability)
                let items = (try? await session.web3Store.transactions.transactions(
                    walletID: wallet.walletID,
                    offset: nil,
                    filter: .init(addresses: [address]),
                    order: .newest,
                    limit: limit + 1
                )) ?? []
                hasMore = items.count > limit
                let displayItems = items.prefix(limit)
                var assetIDs: Set<String> = []
                for item in displayItems {
                    assetIDs.formUnion(item.allAssetIDs)
                }
                tokenSymbols = ((try? await session.web3Store.tokens.tokenSymbols(ids: Array(assetIDs))) ?? [:])
                    .mapValues { symbol in
                        TextTruncation.truncateTail(string: symbol, prefixCount: 8)
                    }
                transactions = displayItems.map { .web3Transaction($0) }
            } else {
                source = .privacy
                let items = (try? await session.client.userStore { store in
                    try await store.snapshotHistory(
                        offset: nil,
                        type: nil,
                        assetIDs: [],
                        userIDs: [],
                        addresses: [address],
                        startDate: nil,
                        endDate: nil,
                        order: .newest,
                        limit: limit + 1,
                    )
                }) ?? []
                hasMore = items.count > limit
                transactions = items.prefix(limit).map { .snapshot($0) }
            }
            await MainActor.run {
                guard let self else {
                    return
                }
                self.source = source
                self.transactionTokenSymbols = tokenSymbols
                self.transactionItems = transactions.isEmpty ? [.emptyIndicator] : transactions
                self.hasMoreTransactions = hasMore
                UIView.performWithoutAnimation {
                    self.collectionView.reloadSections(IndexSet(integer: Section.transactions.rawValue))
                }
            }
        }
    }
    
    private func showTransactionHistory() {
        switch source {
        case .privacy:
            let history = MixinTransactionHistoryViewController(session: session, address: address)
            navigationController?.pushViewController(history, animated: true)
        case let .common(wallet, availability):
            let history = Web3TransactionHistoryViewController(
                session: session,
                wallet: wallet,
                address: address,
                availability: availability,
            )
            navigationController?.pushViewController(history, animated: true)
        case .none:
            break
        }
    }
    
}

extension AddressViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .info:
            infos.count
        case .transactions:
            transactionItems.count
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .info:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: infoReuseIdentifier,
                for: indexPath,
            ) as! AddressBookInfoCell
            let item = infos[indexPath.item]
            cell.configure(title: item.title, value: item.value)
            return cell
        case .transactions:
            switch transactionItems[indexPath.item] {
            case .emptyIndicator:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.no_transaction_indicator,
                    for: indexPath,
                )!
                cell.backgroundColor = .clear
                return cell
            case let .snapshot(snapshot):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.transaction,
                    for: indexPath,
                )!
                cell.load(snapshot: snapshot)
                cell.iconButton.isUserInteractionEnabled = false
                return cell
            case let .web3Transaction(transaction):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.transaction,
                    for: indexPath,
                )!
                cell.load(transaction: transaction, symbols: transactionTokenSymbols)
                return cell
            }
        }
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath,
    ) -> UICollectionReusableView {
        switch kind {
        case UICollectionView.elementKindSectionHeader:
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: R.reuseIdentifier.trade_section_header,
                for: indexPath,
            )!
            header.titleLabel.text = R.string.localizable.transactions()
            header.subtitleLabel.text = nil
            let hasTransactions = transactionItems.contains { item in
                switch item {
                case .emptyIndicator: false
                case .snapshot, .web3Transaction: true
                }
            }
            header.disclosureImageView.isHidden = !hasTransactions
            header.onShowAll = hasTransactions ? { [weak self] _ in self?.showTransactionHistory() } : nil
            return header
        case UICollectionView.elementKindSectionFooter:
            let footer = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: TradeViewAllFooterView.reuseIdentifier,
                for: indexPath,
            ) as! TradeViewAllFooterView
            footer.onViewAll = { [weak self] _ in self?.showTransactionHistory() }
            return footer
        default:
            preconditionFailure("Unexpected supplementary view kind: \(kind)")
        }
    }
    
}

extension AddressViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard Section(rawValue: indexPath.section) == .transactions else {
            return false
        }
        switch transactionItems[indexPath.item] {
        case .snapshot, .web3Transaction:
            return true
        case .emptyIndicator:
            return false
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .transactions else {
            return
        }
        switch transactionItems[indexPath.item] {
        case let .snapshot(snapshot):
            let session = self.session
            Task { [weak self] in
                guard let token = try? await session.client.userStore({ try await $0.tokenItem(assetID: snapshot.snapshot.assetID) }) else {
                    return
                }
                guard let viewController = try? await SafeSnapshotViewController(
                    session: session,
                    token: token,
                    snapshot: snapshot,
                ) else {
                    return
                }
                await MainActor.run {
                    self?.navigationController?.pushViewController(viewController, animated: true)
                }
            }
        case let .web3Transaction(transaction):
            guard case let .common(wallet, availability) = source else {
                return
            }
            let viewController = Web3TransactionViewController(
                session: session,
                wallet: wallet,
                transaction: transaction,
                availability: availability
            )
            navigationController?.pushViewController(viewController, animated: true)
        case .emptyIndicator:
            break
        }
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint,
    ) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let indexPath = indexPaths.first else {
            return nil
        }
        return copyMenu(for: indexPath)
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint,
    ) -> UIContextMenuConfiguration? {
        copyMenu(for: indexPath)
    }
    
    private func copyMenu(for indexPath: IndexPath) -> UIContextMenuConfiguration? {
        guard Section(rawValue: indexPath.section) == .info else {
            return nil
        }
        let value = infos[indexPath.item].value
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let action = UIAction(title: R.string.localizable.copy(), image: R.image.web.ic_action_copy()) { _ in
                UIPasteboard.general.string = value
                showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
            }
            return UIMenu(children: [action])
        }
    }
    
}
