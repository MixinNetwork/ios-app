import UIKit
import MixinClient

final class SafeSnapshotViewController: TransactionViewController {
    
    override var viewOnExplorerURL: URL? {
        URL(string: "https://mixin.space/tx/\(snapshot.transactionHash)")
    }
    
    private let opponent: UserItem?
    private let tableHeaderView = R.nib.snapshotTableHeaderView(withOwner: nil)!
    
    private var token: MixinTokenItem
    private var snapshotItem: SafeSnapshotItem
    private var inscription: InscriptionItem?
    private var rows: [Row] = []
    
    private var snapshot: SafeSnapshot { snapshotItem.snapshot }
    
    private var iconView: BadgeIconView {
        tableHeaderView.iconView
    }
    
    private var amountLabel: UILabel {
        tableHeaderView.amountLabel
    }
    
    private var symbolLabel: UILabel {
        tableHeaderView.symbolLabel
    }
    
    private var fiatMoneyValueLabel: UILabel {
        tableHeaderView.fiatMoneyValueLabel
    }
    
    init(
        session: SignedInSession,
        token: MixinTokenItem,
        snapshot snapshotItem: SafeSnapshotItem,
    ) async throws {
        let inscriptionItem: InscriptionItem?
        if let hash = snapshotItem.snapshot.inscriptionHash {
            inscriptionItem = try await session.client.inscriptions.item(hash: hash)
        } else {
            inscriptionItem = nil
        }
        if let id = snapshotItem.opponentUserID, !id.isEmpty {
            self.opponent = try await session.client.users.fetchItem(id: id)
        } else {
            self.opponent = nil
        }
        self.token = token
        self.snapshotItem = snapshotItem
        self.inscription = inscriptionItem
        super.init(session: session)
        self.modalPresentationStyle = .custom
        self.transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.transaction()
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.transaction(),
            wallet: .privacy
        )
        tableView.tableHeaderView = tableHeaderView
        tableView.register(R.nib.paymentUserGroupCell)
        tableView.dataSource = self
        tableView.delegate = self
        if snapshot.isInscription {
            if let inscription {
                iconView.setIcon(content: inscription)
                switch inscription.inscriptionContent {
                case .image, .none:
                    break
                case let .text(collectionIconURL, textContentURL):
                    let dimension = round(tableHeaderView.iconViewDimensionConstraint.constant / 70 * 40)
                    let textContentView = TextInscriptionContentView(iconDimension: dimension, spacing: 4)
                    textContentView.label.numberOfLines = 1
                    textContentView.label.font = .systemFont(ofSize: 8, weight: .semibold)
                    tableHeaderView.addSubview(textContentView)
                    textContentView.snp.makeConstraints { make in
                        make.top.greaterThanOrEqualTo(iconView).offset(8)
                        make.leading.equalTo(iconView).offset(15)
                        make.trailing.equalTo(iconView).offset(-15)
                        make.bottom.lessThanOrEqualTo(iconView).offset(-8)
                        make.centerY.equalTo(iconView)
                    }
                    textContentView.reloadData(collectionIconURL: collectionIconURL,
                                               textContentURL: textContentURL)
                }
            } else {
                iconView.setIcon(content: snapshotItem)
            }
            let amount: Decimal = snapshot.decimalAmount > 0 ? 1 : -1
            amountLabel.text = CurrencyFormatter.localizedString(from: amount, format: .precision, sign: .always)
            symbolLabel.text = nil
            fiatMoneyValueLabel.text = nil
        } else {
            iconView.setIcon(token: token)
            amountLabel.text = CurrencyFormatter.localizedString(from: snapshot.decimalAmount, format: .precision, sign: .always)
            symbolLabel.text = token.symbol
            let value = fiatMoneyValue(amount: snapshot.decimalAmount, usdPrice: token.decimalUSDPrice)
            fiatMoneyValueLabel.text = R.string.localizable.value_now(value) + "\n "
        }
        amountLabel.textColor = snapshot.amountColor()
        layoutTableHeaderView()
        
        reloadRows()
        updateTableViewContentInsetBottom()
        if let hash = snapshot.inscriptionHash {
            if inscription == nil {
                Task { [weak self, session, snapshot] in
                    do {
                        let client = session.client
                        try await client.withMessaging { engine in
                            try await engine.refreshInscription(hash: hash)
                        }
                        guard let inscription = try await client.inscriptions.item(hash: hash) else {
                            return
                        }
                        // The transaction list needs this even if the user has left this page
                        NotificationCenter.default.post(
                            name: RefreshInscriptionTask.didFinishNotification,
                            object: client,
                            userInfo: [
                                RefreshInscriptionTask.UserInfoKey.item: inscription,
                                RefreshInscriptionTask.UserInfoKey.snapshotID: snapshot.snapshotID,
                            ],
                        )
                        guard let self else {
                            return
                        }
                        self.inscription = inscription
                        iconView.setIcon(content: inscription)
                        reloadRows()
                    } catch {
                        session.client.logs.reportWalletError(error, category: "SafeSnapshotViewController")
                    }
                }
            }
            iconView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(revealInscription(_:))))
        } else {
            Task { [weak self, session, snapshot] in
                do {
                    let price = try await session.client.http.historicalUSDPrice(
                        assetID: snapshot.assetID,
                        offset: snapshot.createdAt,
                    )
                    guard let self else {
                        return
                    }
                    let nowValue = fiatMoneyValue(amount: snapshot.decimalAmount, usdPrice: token.decimalUSDPrice)
                    let thenValue = token.decimalUSDPrice > 0
                        ? fiatMoneyValue(amount: snapshot.decimalAmount, usdPrice: price)
                        : R.string.localizable.na()
                    fiatMoneyValueLabel.text = R.string.localizable.value_now(nowValue) + "\n" + R.string.localizable.value_then(thenValue)
                } catch {
                    session.client.logs.reportWalletError(error, category: "SafeSnapshotViewController")
                }
            }
            iconView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(revealToken(_:))))
        }
        reloadSnapshotIfNeeded()
    }
    
    @IBAction func longPressAmountAction(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else {
            return
        }
        becomeFirstResponder()
        (view.window as? Window)?.addDismissMenuResponder()
        UIMenuController.shared.showMenu(from: amountLabel, rect: amountLabel.bounds)
    }
    
    @objc private func revealToken(_ recognizer: UITapGestureRecognizer) {
        guard let viewControllers = navigationController?.viewControllers else {
            return
        }
        if let viewController = viewControllers
            .compactMap({ $0 as? MixinTokenViewController })
            .first(where: { $0.token.assetID == token.assetID })
        {
            navigationController?.popToViewController(viewController, animated: true)
        } else {
            let viewController = MixinTokenViewController(session: session, token: token)
            navigationController?.pushViewController(viewController, animated: true)
            EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "transaction_detail"])
        }
    }
    
    @objc private func revealInscription(_ recognizer: UITapGestureRecognizer) {
        guard let inscription else {
            return
        }
        Task { [session] in
            do {
                let outputs: [InscriptionOutput] = try await session.client.inscriptionOutputs(
                    hash: inscription.inscriptionHash,
                    keyword: nil,
                    limit: 1,
                )
                let preview: InscriptionViewController
                if let output = outputs.first {
                    preview = InscriptionViewController(session: session, output: output)
                } else {
                    preview = InscriptionViewController(session: session, inscription: inscription)
                }
                navigationController?.pushViewController(preview, animated: true)
            } catch {
                session.client.logs.reportWalletError(error, category: "SafeSnapshotViewController")
            }
        }
    }
    
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(copy(_:))
    }
    
    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = snapshot.amount
    }
    
}

extension SafeSnapshotViewController {
    
    private enum SnapshotKey {
        
        case transactionID
        case transactionHash
        case sender
        case receiver
        case depositHash
        case withdrawalHash
        case inscriptionHash
        case collectionName
        case id
        case depositProgress
        case createdAt
        case memo
        
        var localized: String {
            switch self {
            case .transactionID:
                R.string.localizable.transaction_id()
            case .transactionHash:
                R.string.localizable.transaction_hash()
            case .sender:
                R.string.localizable.sender()
            case .receiver:
                R.string.localizable.receiver()
            case .depositHash:
                R.string.localizable.deposit_hash()
            case .withdrawalHash:
                R.string.localizable.withdrawal_hash()
            case .inscriptionHash:
                R.string.localizable.collectible_hash()
            case .collectionName:
                R.string.localizable.collection()
            case .id:
                R.string.localizable.id()
            case .depositProgress:
                R.string.localizable.status()
            case .createdAt:
                R.string.localizable.date()
            case .memo:
                R.string.localizable.memo()
            }
        }
        
    }
    
    private struct Row {
        
        enum Value {
            case plain(String)
            case unavailable(String)
            case disclosureIndicator(String)
            case user(UserItem)
        }
        
        let key: SnapshotKey
        let value: Value
        
        var copiableText: String? {
            switch value {
            case let .plain(text), let .disclosureIndicator(text):
                text
            case .unavailable, .user:
                nil
            }
        }
        
    }
    
}

extension SafeSnapshotViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rows[indexPath.row]
        let title = row.key.localized.localizedUppercase
        switch row.value {
        case let .plain(text):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: R.reuseIdentifier.snapshot_column,
                for: indexPath
            )!
            cell.titleLabel.text = title
            cell.subtitleLabel.text = text
            cell.subtitleLabel.textColor = R.color.text()
            cell.disclosureIndicatorImageView.isHidden = true
            return cell
        case let .unavailable(text):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: R.reuseIdentifier.snapshot_column,
                for: indexPath
            )!
            cell.titleLabel.text = title
            cell.subtitleLabel.text = text
            cell.subtitleLabel.textColor = R.color.text_tertiary()
            cell.disclosureIndicatorImageView.isHidden = true
            return cell
        case let .disclosureIndicator(text):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: R.reuseIdentifier.snapshot_column,
                for: indexPath
            )!
            cell.titleLabel.text = title
            cell.subtitleLabel.text = text
            cell.subtitleLabel.textColor = R.color.text()
            cell.disclosureIndicatorImageView.isHidden = false
            return cell
        case let .user(user):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: R.reuseIdentifier.payment_user_group,
                for: indexPath
            )!
            cell.captionLabel.text = title
            cell.contentLeadingConstraint.constant = 20
            cell.contentTrailingConstraint.constant = 20
            cell.contentStackView.isUserInteractionEnabled = false // The table view handles selection.
            cell.reloadUsers(with: [user], checkmarkCondition: .never)
            return cell
        }
    }
    
}

extension SafeSnapshotViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch rows[indexPath.row].key {
        case .sender, .receiver:
            guard let id = snapshotItem.opponentUserID, !id.isEmpty else {
                return
            }
            Task { [session] in
                do {
                    let user = try await session.client.localOrRemoteUser(id: id)
                    let profile = UserProfileViewController(session: session, user: user)
                    present(profile, animated: true)
                } catch {
                    session.client.logs.reportWalletError(error, category: "SafeSnapshotViewController")
                }
            }
        case .memo:
            guard !snapshot.memo.isEmpty, let utf8DecodedMemo = snapshot.utf8DecodedMemo else {
                return
            }
            let memo = MemoViewController(rawMemo: snapshot.memo, utf8DecodedMemo: utf8DecodedMemo)
            present(memo, animated: true, completion: nil)
        default:
            break
        }
    }
    
    func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
        rows[indexPath.row].copiableText != nil
    }
    
    func tableView(_ tableView: UITableView, canPerformAction action: Selector, forRowAt indexPath: IndexPath, withSender sender: Any?) -> Bool {
        rows[indexPath.row].copiableText != nil && action == #selector(copy(_:))
    }
    
    func tableView(_ tableView: UITableView, performAction action: Selector, forRowAt indexPath: IndexPath, withSender sender: Any?) {
        guard let text = rows[indexPath.row].copiableText else {
            return
        }
        UIPasteboard.general.string = text
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }
    
}

extension SafeSnapshotViewController {
    
    private func reloadSnapshotIfNeeded() {
        let type = SafeSnapshot.SnapshotType(rawValue: snapshot.type)
        let needsReloadWithdrawalInfo: Bool
        if type == .withdrawal {
            // All snapshots come from remote are in type of `snapshot`
            // A `withdrawal` typed snapshot indicates that one is made locally
            needsReloadWithdrawalInfo = true
        } else if let withdrawal = snapshot.withdrawal, withdrawal.hash.isEmpty {
            needsReloadWithdrawalInfo = true
        } else {
            needsReloadWithdrawalInfo = false
        }
        guard needsReloadWithdrawalInfo || type == .pending else {
            return
        }
        Task { [weak self, session, token, id = snapshot.snapshotID] in
            do {
                let client = session.client
                if needsReloadWithdrawalInfo {
                    let updated = try await client.http.safeSnapshot(id: id)
                    try await client.safeSnapshots.save(updated)
                } else {
                    let deposits = try await client.http.safePendingDeposits(assetID: token.assetID)
                    try Task.checkCancellation()
                    let snapshots = try await client.pendingSnapshots(
                        from: deposits,
                        token: token.token,
                        userID: client.userID,
                    )
                    try await client.replaceSnapshots(pendingFor: token.assetID, with: snapshots)
                }
                guard let self, let item: SafeSnapshotItem = try await client.snapshotItem(id: id) else {
                    return
                }
                snapshotItem = item
                amountLabel.textColor = snapshot.amountColor()
                reloadRows()
            } catch {
                session.client.logs.reportWalletError(error, category: "SafeSnapshotViewController")
            }
        }
    }
    
    private func reloadRows() {
        var rows: [Row] = []
        
        if snapshot.type == SafeSnapshot.SnapshotType.pending.rawValue {
            if var completed = snapshot.confirmations {
                completed = min(token.confirmations, completed)
                let value = R.string.localizable.pending_confirmations(completed, token.confirmations)
                rows.append(Row(key: .depositProgress, value: .plain(value)))
            }
        } else {
            rows.append(Row(key: .transactionID, value: .plain(snapshot.snapshotID)))
            rows.append(Row(key: .transactionHash, value: .plain(snapshot.transactionHash)))
        }
        
        if let deposit = snapshot.deposit {
            let sender: Row.Value = if deposit.sender.isEmpty {
                .unavailable(.notApplicable)
            } else {
                .plain(deposit.sender)
            }
            rows.append(Row(key: .sender, value: sender))
            rows.append(Row(key: .depositHash, value: .plain(deposit.hash)))
        } else if let withdrawal = snapshot.withdrawal {
            let receiver: Row.Value = if withdrawal.receiver.isEmpty {
                .unavailable(.notApplicable)
            } else {
                .plain(withdrawal.receiver)
            }
            rows.append(Row(key: .receiver, value: receiver))
            
            let withdrawalHash: Row.Value = if withdrawal.hash.isEmpty {
                .unavailable(R.string.localizable.withdrawal_pending())
            } else {
                .plain(withdrawal.hash)
            }
            rows.append(Row(key: .withdrawalHash, value: withdrawalHash))
        } else {
            if let inscriptionHash = snapshot.inscriptionHash {
                rows.append(Row(key: .inscriptionHash, value: .plain(inscriptionHash)))
                if let inscription = inscription {
                    rows.append(Row(key: .collectionName, value: .plain(inscription.collectionName)))
                    rows.append(Row(key: .id, value: .plain(inscription.sequenceRepresentation)))
                }
            }
            let key: SnapshotKey = snapshot.amount.hasMinusPrefix ? .receiver : .sender
            if let user = opponent {
                rows.append(Row(key: key, value: .user(user)))
            } else if let name = snapshotItem.opponentFullname {
                rows.append(Row(key: key, value: .plain(name)))
            } else {
                rows.append(Row(key: key, value: .unavailable(.notApplicable)))
            }
        }
        if !snapshot.memo.isEmpty {
            let value: Row.Value = if let utf8DecodedMemo = snapshot.utf8DecodedMemo {
                .disclosureIndicator(utf8DecodedMemo)
            } else {
                .plain(snapshot.memo)
            }
            rows.append(Row(key: .memo, value: value))
        }
        let date = DateFormatter.dateFull.string(fromRFC3339: snapshot.createdAt) ?? ""
        rows.append(Row(key: .createdAt, value: .plain(date)))
        self.rows = rows
        tableView.reloadData()
    }
    
}
