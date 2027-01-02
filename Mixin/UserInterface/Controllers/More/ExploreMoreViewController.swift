import UIKit
import MixinClient

final class ExploreMoreViewController: UIViewController, AssetChangeAccountRecoveryChecking {
    
    private enum Section: Int, CaseIterable, Hashable {
        case account
        case actions
        case contacts
        case bots
    }
    
    private let actions: [ExploreMoreAction] = [
        .buy, .trade, .membership, .referral, .linkDesktop, .customerService,
    ]
    private let contactsLimit = 3
    private let botsLimit = 5
    
    private var collectionView: UICollectionView!
    
    private var account: Account
    private var contacts: [UserItem] = []
    private var contactsCount = 0
    private var hasMoreContacts = false
    
    private var bots: [User] = []
    private var botsCount = 0
    private var hasMoreBots = false
    private var favoriteBotsCount = 0
    
    private var pendingSections: Set<Section> = [.contacts, .bots]
    private var reloadWorkItem: DispatchWorkItem?
    private var reloadTask: Task<Void, Never>?
    private var observationTasks: [Task<Void, Never>] = []
    private var isVisible = false
    private var isReloading = false
    
    deinit {
        reloadWorkItem?.cancel()
        reloadTask?.cancel()
        observationTasks.forEach { $0.cancel() }
        NotificationCenter.default.removeObserver(self)
    }
    
    let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        self.account = session.client.accountSnapshot
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.more()
        navigationItem.titleView = TransparentView()
        let titleLabel = UILabel()
        titleLabel.text = R.string.localizable.more()
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = R.color.text()
        let titleItem = UIBarButtonItem(customView: titleLabel)
        if #available(iOS 26.0, *) {
            titleItem.hidesSharedBackground = true
        }
        navigationItem.leftBarButtonItem = titleItem
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem.tintedIcon(
                image: R.image.ic_sticker_setting(),
                target: self,
                action: #selector(openSettings(_:)),
            ),
            UIBarButtonItem.tintedIcon(
                image: R.image.ic_app_category_scan(),
                target: self,
                action: #selector(scanQRCode(_:)),
            ),
            UIBarButtonItem.tintedIcon(
                image: R.image.ic_title_search(),
                target: self,
                action: #selector(search(_:)),
            ),
        ]
        view.backgroundColor = R.color.background_secondary()
        
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, _ in
            guard let section = Section(rawValue: sectionIndex) else {
                return nil
            }
            switch section {
            case .account:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(66),
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 16, bottom: 2, trailing: 16)
                return section
            case .actions:
                let heightDimension: NSCollectionLayoutDimension
                if #available(iOS 17.0, *) {
                    heightDimension = .uniformAcrossSiblings(estimate: 77)
                } else {
                    heightDimension = .estimated(77)
                }
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: heightDimension,
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(77),
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: groupSize,
                    subitem: item,
                    count: 2,
                )
                group.interItemSpacing = .fixed(12)
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 12
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 10, trailing: 16)
                return section
            case .contacts:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(50),
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.interGroupSpacing = 20
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1),
                        heightDimension: .absolute(56),
                    ),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top,
                )
                section.boundarySupplementaryItems = [header]
                if let self, self.hasMoreContacts {
                    let footer = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1),
                            heightDimension: .absolute(56),
                        ),
                        elementKind: UICollectionView.elementKindSectionFooter,
                        alignment: .bottom,
                    )
                    section.boundarySupplementaryItems.append(footer)
                } else if let self, !self.contacts.isEmpty {
                    section.contentInsets.bottom = 20
                }
                let background = NSCollectionLayoutDecorationItem.background(
                    elementKind: SectionBackgroundView.CornerRadius.small.rawValue,
                )
                background.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.decorationItems = [background]
                return section
            case .bots:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(50),
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.interGroupSpacing = 20
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1),
                        heightDimension: .absolute(56),
                    ),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top,
                )
                section.boundarySupplementaryItems = [header]
                if let self, self.hasMoreBots {
                    let footer = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1),
                            heightDimension: .absolute(56),
                        ),
                        elementKind: UICollectionView.elementKindSectionFooter,
                        alignment: .bottom,
                    )
                    section.boundarySupplementaryItems.append(footer)
                } else if let self, !self.bots.isEmpty {
                    section.contentInsets.bottom = 20
                }
                let background = NSCollectionLayoutDecorationItem.background(
                    elementKind: SectionBackgroundView.CornerRadius.small.rawValue,
                )
                background.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.decorationItems = [background]
                return section
            }
        }
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 10
        layout.configuration = configuration
        layout.register(
            SectionBackgroundView.self,
            forDecorationViewOfKind: SectionBackgroundView.CornerRadius.small.rawValue,
        )
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        collectionView.alwaysBounceVertical = true
        collectionView.register(R.nib.userCenterCell)
        collectionView.register(R.nib.exploreMoreActionCell)
        collectionView.register(
            ExploreContactCell.self,
            forCellWithReuseIdentifier: ExploreContactCell.reuseIdentifier,
        )
        collectionView.register(
            R.nib.tradeSectionHeaderView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
        )
        collectionView.register(
            ExploreMoreFooterView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: ExploreMoreFooterView.reuseIdentifier,
        )
        collectionView.dataSource = self
        collectionView.delegate = self
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.edges.equalTo(view)
        }
        collectionView.contentInset.bottom = 10
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(cancelSearchingSilently),
            name: dismissSearchNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadBots),
            name: UserStore.Users.favoriteAppsDidChangeNotification,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadActions(_:)),
            name: BadgeManager.viewedNotification,
            object: session.badges,
        )
        let client = session.client
        observationTasks.append(Task { [weak self] in
            for await account in await client.accountUpdates() {
                guard let self else {
                    return
                }
                self.account = account
                self.setNeedsReload(sections: [.account])
            }
        })
        observationTasks.append(Task { [weak self] in
            for await event in await client.events() {
                switch event {
                case let .usersUpdated(userIDs):
                    if !userIDs.allSatisfy({ $0 == client.userID }) {
                        self?.setNeedsReload(sections: [.contacts, .bots])
                    }
                case .extensionSessionChanged:
                    self?.setNeedsReload(sections: [.actions])
                default:
                    break
                }
            }
        })
        observationTasks.append(Task { [weak self] in
            for await event in await client.lifecycleEvents() {
                switch event {
                case .didResumeAccess:
                    self?.reloadPendingSections()
                default:
                    break
                }
            }
        })
        observationTasks.append(Task {
            do {
                let users = try await client.http.friends()
                try await client.users.upsertProfiles(users)
            } catch {
                MixinLogger.debug(category: "ExploreMore", message: "\(error)")
            }
        })
        observationTasks.append(Task { [weak self] in
            do {
                let apps = try await client.http.favoriteApps(userID: client.userID)
                try await client.users.replaceFavoriteApps(
                    userID: client.userID,
                    apps: apps.map { (id: $0.appID, createdAt: $0.createdAt ?? "") },
                )
                let appIDs = apps.map(\.appID)
                if !appIDs.isEmpty {
                    let users = try await client.http.fetchUsers(ids: appIDs)
                    try await client.users.upsertProfiles(users)
                    self?.setNeedsReload(sections: [.bots])
                }
            } catch {
                // Keep existing behavior of ignoring background refresh failures.
            }
        })
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        reloadPendingSections()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        reloadWorkItem?.cancel()
        reloadWorkItem = nil
    }
    
    @IBAction func search(_ sender: Any) {
        let searchViewController = ExploreAggregatedSearchViewController(session: session)
        navigationController?.pushViewController(searchViewController, animated: true)
    }
    
    @IBAction func scanQRCode(_ sender: Any) {
        UIApplication.shared.homeNavigationController?.pushQRCodeScannerViewController()
    }
    
    @IBAction func openSettings(_ sender: Any) {
        let settings = SettingsViewController(session: session)
        navigationController?.pushViewController(settings, animated: true)
    }
    
    @objc func cancelSearching(_ sender: Any) {
        navigationController?.popToViewController(self, animated: true)
    }
    
}

extension ExploreMoreViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .account:
            1
        case .actions:
            actions.count
        case .contacts:
            contacts.count
        case .bots:
            bots.count
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .account:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.user_center, for: indexPath)!
            cell.load(account: account)
            cell.delegate = self
            return cell
        case .actions:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.explore_more_action, for: indexPath)!
            cell.load(
                action: actions[indexPath.item],
                badges: session.badges,
                isDesktopLoggedIn: session.client.userDefaults.account[.extensionSession]?.isEmpty == false,
            )
            return cell
        case .contacts:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ExploreContactCell.reuseIdentifier,
                for: indexPath,
            ) as! ExploreContactCell
            cell.peerInfoViewHeight = 42
            cell.load(user: contacts[indexPath.item])
            return cell
        case .bots:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ExploreContactCell.reuseIdentifier,
                for: indexPath,
            ) as! ExploreContactCell
            cell.peerInfoViewHeight = 42
            let user = bots[indexPath.item]
            cell.load(
                user: user,
                externalIndicator: indexPath.item < favoriteBotsCount,
            )
            return cell
        }
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath,
    ) -> UICollectionReusableView {
        if kind == UICollectionView.elementKindSectionHeader {
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: R.reuseIdentifier.trade_section_header,
                for: indexPath,
            )!
            let isSectionEmpty: Bool
            switch Section(rawValue: indexPath.section) {
            case .contacts:
                isSectionEmpty = contacts.isEmpty
                header.titleLabel.text = R.string.localizable.contact_title()
                header.subtitleLabel.text = contactsCount.formatted()
                header.onShowAll = { [weak self] _ in
                    self?.showContacts()
                }
            case .bots:
                isSectionEmpty = bots.isEmpty
                header.titleLabel.text = R.string.localizable.bots_title()
                header.subtitleLabel.text = botsCount.formatted()
                header.onShowAll = { [weak self] _ in
                    self?.showBots()
                }
            default:
                isSectionEmpty = false
            }
            header.contentView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            if isSectionEmpty {
                header.contentView.layer.maskedCorners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
            }
            header.subtitleLabel.textColor = R.color.text_tertiary()
            header.disclosureImageView.isHidden = false
            return header
        } else {
            let footer = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: ExploreMoreFooterView.reuseIdentifier,
                for: indexPath,
            ) as! ExploreMoreFooterView
            footer.onViewAll = { [weak self] _ in
                switch Section(rawValue: indexPath.section) {
                case .contacts:
                    self?.showContacts()
                case .bots:
                    self?.showBots()
                default:
                    break
                }
            }
            return footer
        }
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        didSelectItemAt indexPath: IndexPath,
    ) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .account:
            let userCenter = UserCenterViewController(session: session)
            navigationController?.pushViewController(userCenter, animated: true)
        case .actions:
            perform(action: actions[indexPath.item])
        case .contacts:
            let contact = contacts[indexPath.item]
            let profile = UserProfileViewController(session: session, user: contact)
            present(profile, animated: true, completion: nil)
        case .bots:
            let bot = bots[indexPath.item]
            if indexPath.item < favoriteBotsCount {
                let client = session.client
                Task { [weak self, session] in
                    guard let app = try? await client.apps.fetch(userID: bot.userID) else {
                        return
                    }
                    client.userDefaults.user.insertRecentlyUsedAppID(app.appId)
                    let appHome = MixinWebViewController(
                        session: session,
                        context: .init(conversationID: "", app: app, isAppVerified: bot.isVerified),
                    )
                    self?.navigationController?.pushViewController(appHome, animated: true)
                }
            } else {
                let item = UserItem.createUser(from: bot)
                let profile = UserProfileViewController(session: session, user: item)
                present(profile, animated: true, completion: nil)
            }
        }
    }
    
}

extension ExploreMoreViewController: UserCenterCellDelegate {
    
    func userCenterCellDidSelectQRCode(_ cell: UserCenterCell) {
        let client = session.client
        Task {
            let qrCode = QRCodeViewController(account: await client.account)
            present(qrCode, animated: true)
        }
    }
    
}

extension ExploreMoreViewController {
    
    private final class ExploreMoreFooterView: UICollectionReusableView {
        
        static let reuseIdentifier = "explore_more_footer"
        
        var onViewAll: ((UIView) -> Void)?
        
        private(set) weak var viewAllButton: UIButton!
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubviews()
        }
        
        required init?(coder: NSCoder) {
            super.init(coder: coder)
            addSubviews()
        }
        
        @objc private func viewAll(_ sender: UIButton) {
            onViewAll?(self)
        }
        
        private func addSubviews() {
            backgroundColor = R.color.background()
            layer.cornerRadius = 8
            layer.masksToBounds = true
            
            var config: UIButton.Configuration = .plain()
            config.titleAlignment = .center
            config.baseForegroundColor = R.color.theme()
            config.attributedTitle = AttributedString(
                string: R.string.localizable.view_all(),
                scalingByFontSize: 14,
                weight: .medium
            )
            let viewAllButton = UIButton(configuration: config)
            addSubview(viewAllButton)
            viewAllButton.snp.makeConstraints { make in
                make.height.width.greaterThanOrEqualTo(56)
                make.centerX.equalToSuperview()
                make.top.equalToSuperview()
            }
            viewAllButton.addTarget(self, action: #selector(viewAll(_:)), for: .touchUpInside)
            self.viewAllButton = viewAllButton
        }
        
    }
    
    @objc private func cancelSearchingSilently(_ notification: Notification) {
        guard let navigationController else {
            return
        }
        let viewControllers = navigationController.viewControllers.filter {
            !($0 is ExploreSearchViewController)
        }
        guard viewControllers.count != navigationController.viewControllers.count else {
            return
        }
        navigationController.setViewControllers(viewControllers, animated: false)
    }
    
    @objc private func reloadActions(_ notification: Notification) {
        if notification.name == BadgeManager.viewedNotification {
            guard let identifier = notification.userInfo?[BadgeManager.identifierUserInfoKey] as? BadgeIdentifier,
                  [.buy, .trade, .membership, .referral].contains(identifier)
            else {
                return
            }
        }
        setNeedsReload(sections: [.actions])
    }
    
    @objc private func reloadBots() {
        setNeedsReload(sections: [.bots])
    }
    
    private func setNeedsReload(sections: Set<Section>) {
        pendingSections.formUnion(sections)
        reloadWorkItem?.cancel()
        guard isVisible else {
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.reloadPendingSections()
        }
        reloadWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }
    
    private func reloadPendingSections() {
        reloadWorkItem?.cancel()
        reloadWorkItem = nil
        guard isVisible, !isReloading, !pendingSections.isEmpty else {
            return
        }
        let sections = pendingSections
        pendingSections.removeAll()
        let immediateSections = sections.intersection([.account, .actions])
        if !immediateSections.isEmpty {
            reload(sections: immediateSections)
        }
        let dataSections = sections.intersection([.contacts, .bots])
        guard !dataSections.isEmpty else {
            return
        }
        isReloading = true
        let client = session.client
        let contactsLimit = self.contactsLimit
        let botsLimit = self.botsLimit
        reloadTask = Task { [weak self] in
            do {
                let result: (
                    contacts: (users: [UserItem], count: Int)?,
                    bots: (users: [User], count: Int, favoritesCount: Int)?,
                ) = try await client.readChat { db in
                    let contacts: (users: [UserItem], count: Int)? = if dataSections.contains(.contacts) {
                        (
                            try db.contactsWithoutApp(UserItem.self, limit: contactsLimit),
                            try db.contactsWithoutAppCount(),
                        )
                    } else {
                        nil
                    }
                    let bots: (users: [User], count: Int, favoritesCount: Int)?
                    if dataSections.contains(.bots) {
                        let favorites = try db.favoriteAppUsers(userID: client.userID)
                        let allBots = if favorites.count < botsLimit {
                            favorites + (try db.friendAppUsers(limit: botsLimit - favorites.count))
                        } else {
                            favorites
                        }
                        let count = try db.friendAppUsersCount()
                        bots = (allBots, count, favorites.count)
                    } else {
                        bots = nil
                    }
                    return (contacts, bots)
                }
                guard let self, !Task.isCancelled else {
                    return
                }
                self.isReloading = false
                if self.isVisible {
                    if let contacts = result.contacts {
                        self.contacts = contacts.users
                        self.contactsCount = contacts.count
                        self.hasMoreContacts = contacts.count > contactsLimit
                    }
                    if let bots = result.bots {
                        self.bots = bots.users
                        self.botsCount = bots.count
                        self.hasMoreBots = bots.count > botsLimit
                        self.favoriteBotsCount = bots.favoritesCount
                    }
                    self.reload(sections: dataSections)
                    self.reloadPendingSections()
                } else {
                    self.pendingSections.formUnion(dataSections)
                }
            } catch {
                guard let self, !Task.isCancelled else {
                    return
                }
                self.isReloading = false
                self.pendingSections.formUnion(dataSections)
                if !MixinClientError.isLifecycleInterruption(error) {
                    MixinLogger.debug(category: "ExploreMore", message: "Failed to reload sections: \(error)")
                }
            }
        }
    }
    
    private func perform(action: ExploreMoreAction) {
        switch action {
        case .buy:
            let buy = BuyTokenInputAmountViewController(session: session, wallet: .privacy)
            navigationController?.pushViewController(buy, animated: true)
            session.badges.markViewed(.buy)
            EventReporting.report(event: .buyStart, tags: ["wallet": "main", "source": "explore"])
        case .trade:
            session.badges.markViewed(.trade)
            UserOperationAnalytics.tradeSource = .moreExplore
            let trade = TradeViewController(
                session: session,
                wallet: .privacy,
                trading: nil,
                sendAssetID: nil,
                receiveAssetID: nil,
                referral: nil
            )
            guard let trade else {
                return
            }
            withAccountRecoveryChecked(session: session) { [weak self] in
                self?.navigationController?.pushViewController(trade, animated: true)
            }
        case .membership:
            Task {
                if let membership = await session.client.account.userMembership, let plan = membership.plan {
                    let membership = MembershipViewController(session: session, plan: plan, expiredAt: membership.expiredAt)
                    navigationController?.pushViewController(membership, animated: true)
                } else {
                    let buy = MembershipPlansViewController(session: session, selectedPlan: nil)
                    present(buy, animated: true)
                }
                session.badges.markViewed(.membership)
            }
        case .referral:
            UIApplication.shared.homeNavigationController?.presentReferralPage()
            session.badges.markViewed(.referral)
        case .linkDesktop:
            let desktop = DesktopViewController(session: session)
            navigationController?.pushViewController(desktop, animated: true)
        case .customerService:
            CustomerServiceViewController.invoke(session: session, reportingTags: nil)
        }
    }
    
    private func showContacts() {
        let contacts = ContactsViewController(session: session, showAddContactButton: true)
        navigationController?.pushViewController(contacts, animated: true)
    }
    
    private func showBots() {
        let bots = BotsViewController(session: session)
        navigationController?.pushViewController(bots, animated: true)
    }
    
    private func reload(sections: Set<Section>) {
        UIView.performWithoutAnimation {
            collectionView.reloadSections(IndexSet(sections.map(\.rawValue)))
        }
    }
    
}
