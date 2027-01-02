import UIKit
import StoreKit
import MixinClient

final class MembershipPlansViewController: UIViewController {
    
    @IBOutlet weak var titleView: PopupTitleView!
    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var actionView: UIView!
    @IBOutlet weak var actionButton: UIButton!
    @IBOutlet weak var verifyingPaymentLabel: UILabel!
    
    @IBOutlet weak var actionStackViewBottomConstraint: NSLayoutConstraint!
    @IBOutlet weak var showActionViewConstraint: NSLayoutConstraint!
    @IBOutlet weak var hideActionViewConstraint: NSLayoutConstraint!
    
    private let headerFooterReuseIdentifier = "h"
    
    private var selectedIndex: Int
    private var currentPlan: SafeMembership.Plan?
    private var canRenewCurrentPlan = false
    private var pendingOrder: MembershipOrder?
    private var isPayingPendingOrder = false
    
    private var planDetails: [SafeMembership.PlanDetail] = []
    private var benefits: [[Benefit]] = Benefit.defaults()
    private var products: [String: Product] = [:] // Key is product.id
    
    private var selectedPlanDetails: SafeMembership.PlanDetail? {
        if !planDetails.isEmpty {
            planDetails[selectedIndex]
        } else {
            nil
        }
    }
    
    private var selectedBenefits: [Benefit] {
        if !benefits.isEmpty {
            benefits[selectedIndex]
        } else {
            []
        }
    }
    
    private let session: SignedInSession
    private var accountTask: Task<Void, Never>?
    
    init(session: SignedInSession, selectedPlan: SafeMembership.Plan?) {
        self.session = session
        self.selectedIndex = if let selectedPlan {
            SafeMembership.Plan.allCases.firstIndex(of: selectedPlan) ?? 0
        } else {
            0
        }
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        accountTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleView.titleLabel.font = .scaledFont(ofSize: 18, weight: .semibold)
        titleView.titleLabel.text = R.string.localizable.mixin_one()
        titleView.closeButton.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
        let layoutConfiguration = UICollectionViewCompositionalLayoutConfiguration()
        layoutConfiguration.interSectionSpacing = 10
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] (sectionIndex, environment) in
            switch Section(rawValue: sectionIndex)! {
            case .planSelector:
                let itemSize = NSCollectionLayoutSize(widthDimension: .estimated(133), heightDimension: .estimated(38))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                item.edgeSpacing = NSCollectionLayoutEdgeSpacing(leading: .fixed(12), top: nil, trailing: .fixed(12), bottom: nil)
                let groupSize = NSCollectionLayoutSize(widthDimension: .estimated(133), heightDimension: .estimated(38))
                let group: NSCollectionLayoutGroup = .vertical(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
                section.orthogonalScrollingBehavior = .groupPaging
                return section
            case .introduction:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(223))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                return section
            case .badge:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.boundarySupplementaryItems = [
                    NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(14)),
                        elementKind: UICollectionView.elementKindSectionHeader,
                        alignment: .top
                    ),
                    NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(14)),
                        elementKind: UICollectionView.elementKindSectionFooter,
                        alignment: .bottom
                    ),
                ]
                return section
            case .benefits:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                if let benefits = self?.selectedBenefits, !benefits.isEmpty {
                    section.boundarySupplementaryItems = [
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(14)),
                            elementKind: UICollectionView.elementKindSectionHeader,
                            alignment: .top
                        ),
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(14)),
                            elementKind: UICollectionView.elementKindSectionFooter,
                            alignment: .bottom
                        ),
                    ]
                }
                return section
            }
        }, configuration: layoutConfiguration)
        collectionView.register(
            UICollectionReusableView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: headerFooterReuseIdentifier
        )
        collectionView.register(
            UICollectionReusableView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: headerFooterReuseIdentifier
        )
        collectionView.register(R.nib.membershipPlanSelectorCell)
        collectionView.register(R.nib.membershipPlanIntroductionCell)
        collectionView.register(R.nib.membershipPlanBadgeCell)
        collectionView.register(R.nib.membershipBenefitCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.reloadData()
        let indexPath = IndexPath(item: selectedIndex, section: Section.planSelector.rawValue)
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        verifyingPaymentLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        verifyingPaymentLabel.text = R.string.localizable.verifying_payment()
        accountTask = Task { [weak self, client = session.client] in
            for await account in await client.accountUpdates() {
                self?.applyCurrentPlan(account)
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadCurrentPlan),
            name: UIApplication.willEnterForegroundNotification,
            object: nil,
        )
        reloadCurrentPlan()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadPendingOrder),
            name: MixinClient.membershipOrdersDidChange,
            object: session.client
        )
        reloadPendingOrder()
        session.membershipTransactions.onStatusChange = { [weak self] in
            self?.updateActionButton()
        }
        updateActionButton()
        reloadPlans()
    }
    
    @IBAction func performAction(_ sender: Any) {
        if let order = pendingOrder {
            view(order: order)
        } else if selectedPlanDetails?.plan == currentPlan, !canRenewCurrentPlan {
            actionButton.layer.addShakeAnimation()
        } else if let detail = selectedPlanDetails, products[detail.appleSubscriptionID] != nil {
            buy(detail: detail)
        } else {
            CustomerServiceViewController.invoke(session: session, reportingTags: ["source": "membership_plans"])
        }
    }
    
    @objc private func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
    @objc private func reloadCurrentPlan() {
        Task { applyCurrentPlan(await session.client.account) }
    }
    
    private func applyCurrentPlan(_ account: Account) {
        if let membership = account.userMembership, let plan = membership.unexpiredPlan {
            currentPlan = SafeMembership.Plan(userMembershipPlan: plan)
            canRenewCurrentPlan = membership.expiredAt.timeIntervalSinceNow <= User.Membership.renewalInterval
        } else {
            currentPlan = nil
            canRenewCurrentPlan = false
        }
        updateActionButton()
    }
    
    @objc private func reloadPendingOrder() {
        Task {
            do {
                pendingOrder = try await session.client.lastPendingMembershipOrder()
                updateActionButton()
            } catch {
                session.client.logs.general.error(category: "Membership", message: "\(error)")
            }
        }
    }
    
    private func view(order: MembershipOrder) {
        guard let presentingViewController else {
            return
        }
        presentingViewController.dismiss(animated: true) {
            let viewController = MembershipOrderViewController(session: self.session, order: order)
            UIApplication.shared.homeNavigationController?.pushViewController(viewController, animated: true)
        }
    }
    
    private func buy(detail: SafeMembership.PlanDetail) {
        let transactions = session.membershipTransactions
        guard !transactions.isInvalidated else {
            return
        }
        isPayingPendingOrder = true
        updateActionButton()
        let client = session.client
        session.managedTasks.submit(AddBotIfNotFriendTask(userID: BotUserID.mixinSafe))
        Task { [products] in
            defer {
                isPayingPendingOrder = false
                if !transactions.isInvalidated {
                    updateActionButton()
                }
            }
            do {
                let order = try await client.http.postMembershipOrder(detail: detail)
                guard !transactions.isInvalidated else {
                    return
                }
                try await client.storeMembershipOrders([order])
                guard !transactions.isInvalidated else {
                    return
                }
                guard let productID = order.fiatOrder?.subscriptionID else {
                    client.logs.general.error(category: "Membership", message: "No fiat order")
                    return
                }
                guard let product = products[productID] else {
                    client.logs.general.error(category: "Membership", message: "No product: \(productID)")
                    return
                }
                let result = try await product.purchase(options: [.appAccountToken(order.orderID)])
                guard !transactions.isInvalidated else {
                    return
                }
                switch result {
                case .success(let verification):
                    switch verification {
                    case .verified(let transaction):
                        client.logs.general.info(category: "Membership", message: "Transaction verified: \(order.orderID)")
                        await transactions.handle(verifiedTransaction: transaction)?.value
                    case .unverified:
                        client.logs.general.info(category: "Membership", message: "Transaction unverified: \(order.orderID)")
                        throw BuyingError.unverifiedTransaction
                    }
                case .userCancelled:
                    client.logs.general.info(category: "Membership", message: "User cancelled: \(order.orderID)")
                    let id = order.orderID.uuidString.lowercased()
                    let order = try await client.http.cancelMembershipOrder(id: id)
                    try await client.storeMembershipOrders([order])
                    session.managedTasks.submit(ReloadMembershipOrdersTask())
                case .pending:
                    // StoreKit delivers the result through the app-wide transaction observer.
                    client.logs.general.info(category: "Membership", message: "Pending: \(order.orderID)")
                @unknown default:
                    break
                }
            } catch {
                if !transactions.isInvalidated && !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}

extension MembershipPlansViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .planSelector:
            SafeMembership.Plan.allCases.count
        case .introduction:
            1
        case .badge:
            2
        case .benefits:
            selectedBenefits.count
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .planSelector:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.membership_plan_selector, for: indexPath)!
            let plan = SafeMembership.Plan.allCases[indexPath.item]
            cell.load(plan: plan)
            return cell
        case .introduction:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.membership_plan_introduction, for: indexPath)!
            let plan = selectedPlanDetails?.plan ?? SafeMembership.Plan.allCases[selectedIndex]
            cell.load(plan: plan, isCurrent: plan == currentPlan)
            return cell
        case .badge:
            let plan = selectedPlanDetails?.plan ?? SafeMembership.Plan.allCases[selectedIndex]
            if indexPath.item == 0 {
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.membership_plan_badge, for: indexPath)!
                cell.load(plan: plan)
                return cell
            } else {
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.membership_benefit, for: indexPath)!
                cell.imageView.image = R.image.membership_benefit_card()
                cell.titleLabel.text = R.string.localizable.member_title_mixin_card()
                cell.descriptionLabel.attributedText = NSAttributedString(
                    string: plan == .basic
                        ? R.string.localizable.membership_benefit_mixin_card_platinum()
                        : R.string.localizable.membership_benefit_mixin_card_signature(),
                    attributes: [
                        .font: UIFont.preferredFont(forTextStyle: .footnote),
                        .foregroundColor: R.color.text_tertiary()!,
                    ]
                )
                return cell
            }
        case .benefits:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.membership_benefit, for: indexPath)!
            let benefit = selectedBenefits[indexPath.item]
            cell.imageView.image = benefit.icon
            cell.titleLabel.text = benefit.title
            cell.descriptionLabel.attributedText = benefit.description
            return cell
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: headerFooterReuseIdentifier,
            for: indexPath
        )
        view.backgroundColor = R.color.background()
        view.layer.cornerRadius = 8
        view.layer.masksToBounds = true
        view.layer.maskedCorners = if kind == UICollectionView.elementKindSectionHeader {
            [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        } else {
            [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        return view
    }
    
}

extension MembershipPlansViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch Section(rawValue: indexPath.section)! {
        case .planSelector:
            self.selectedIndex = indexPath.item
            reload(sections: [.introduction, .badge, .benefits])
            updateActionButton()
            collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
        case .introduction, .badge, .benefits:
            break
        }
    }
    
}

extension MembershipPlansViewController {
    
    private enum Section: Int, CaseIterable {
        case planSelector
        case introduction
        case badge
        case benefits
    }
    
    private enum BuyingError: Error {
        case unverifiedTransaction
    }
    
    private struct Benefit {
        
        let icon: UIImage
        let title: String
        let description: NSAttributedString
        
        init(icon: UIImage, title: String, description: String, highlights: [String]) {
            let attributedDescription = NSMutableAttributedString(
                string: description,
                attributes: [
                    .font: UIFont.preferredFont(forTextStyle: .footnote),
                    .foregroundColor: R.color.text_tertiary()!
                ]
            )
            let nsDescription = attributedDescription.string as NSString
            for highlight in highlights {
                var searchRange = NSRange(location: 0, length: nsDescription.length)
                var foundRange = NSRange(location: NSNotFound, length: 0)
                while searchRange.location < nsDescription.length {
                    searchRange.length = nsDescription.length - searchRange.location
                    foundRange = nsDescription.range(of: highlight, options: .literal, range: searchRange)
                    if foundRange.location == NSNotFound {
                        break
                    } else {
                        attributedDescription.setAttributes(
                            [
                                .font: UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 13, weight: .medium)),
                                .foregroundColor: R.color.text()!
                            ],
                            range: foundRange
                        )
                        searchRange.location = foundRange.location+foundRange.length
                    }
                }
            }
            
            self.icon = icon
            self.title = title
            self.description = NSAttributedString(attributedString: attributedDescription)
        }
        
        static func defaults() -> [[Benefit]] {
            [
                SafeMembership.PlanDetail(
                    plan: .basic,
                    accountQuota: 2,
                    transactionQuota: 2,
                    accountantsQuota: 3,
                    membersQuota: 3,
                    amount: "100",
                    discountAmount: "100",
                    paymentAmount: "100",
                    appleSubscriptionID: ""
                ),
                SafeMembership.PlanDetail(
                    plan: .standard,
                    accountQuota: 5,
                    transactionQuota: 5,
                    accountantsQuota: 5,
                    membersQuota: 10,
                    amount: "1000",
                    discountAmount: "1000",
                    paymentAmount: "1000",
                    appleSubscriptionID: ""
                ),
                SafeMembership.PlanDetail(
                    plan: .premium,
                    accountQuota: 100,
                    transactionQuota: 20,
                    accountantsQuota: 10,
                    membersQuota: 100,
                    amount: "10000",
                    discountAmount: "10000",
                    paymentAmount: "10000",
                    appleSubscriptionID: ""
                ),
            ].map(Benefit.benefits(detail:))
        }
        
        static func benefits(detail: SafeMembership.PlanDetail) -> [Benefit] {
            var benefits = [
                Benefit(
                    icon: R.image.membership_benefit_safe()!,
                    title: .mixinSafe,
                    description: R.string.localizable.membership_benefit_create_safe(detail.accountQuota),
                    highlights: [
                        NSNumber(value: detail.accountQuota).description(withLocale: Locale.current),
                    ]
                ),
                Benefit(
                    icon: R.image.membership_benefit_star()!,
                    title: .mixinStar,
                    description: R.string.localizable.membership_benefit_get_stars(detail.transactionQuota),
                    highlights: [
                        NSNumber(value: detail.transactionQuota).description(withLocale: Locale.current),
                    ]
                ),
                Benefit(
                    icon: R.image.membership_benefit_members()!,
                    title: R.string.localizable.safe_members(),
                    description: R.string.localizable.membership_benefit_safe_members(detail.accountantsQuota, detail.membersQuota),
                    highlights: [
                        NSNumber(value: detail.accountantsQuota).description(withLocale: Locale.current),
                        NSNumber(value: detail.membersQuota).description(withLocale: Locale.current),
                    ]
                ),
            ]
            switch detail.plan {
            case .basic:
                let recoveryFee = NSDecimalNumber(decimal: 2)
                benefits.append(
                    Benefit(
                        icon: R.image.membership_benefit_paid_recovery()!,
                        title: R.string.localizable.paid_recovery_service(),
                        description: R.string.localizable.membership_benefit_paid_recovery_service(recoveryFee.intValue),
                        highlights: [
                            recoveryFee.description(withLocale: Locale.current),
                        ]
                    )
                )
            case .standard, .premium:
                benefits.append(
                    Benefit(
                        icon: R.image.membership_benefit_recovery()!,
                        title: R.string.localizable.free_recovery_service(),
                        description: R.string.localizable.membership_benefit_free_recovery_service(),
                        highlights: []
                    )
                )
                benefits.append(
                    Benefit(
                        icon: R.image.membership_benefit_inheritance()!,
                        title: R.string.localizable.free_inheritance_service(),
                        description: R.string.localizable.membership_benefit_free_inheritance_service(),
                        highlights: [],
                    )
                )
            }
            return benefits
        }
        
    }
    
    private func reload(sections: [Section]) {
        let set = IndexSet(sections.map(\.rawValue))
        UIView.performWithoutAnimation {
            collectionView.reloadSections(set)
        }
    }
    
    private func reloadPlans() {
        Task { [weak self, client = session.client] in
            do {
                let membership = try await client.http.membershipPlans()
                self?.reloadData(membership: membership)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "Membership", message: "\(error)")
                }
                try? await Task.sleep(for: .seconds(3))
                self?.reloadPlans()
            }
        }
    }
    
    private func reloadData(membership: SafeMembership) {
        planDetails = membership.plans
        benefits = membership.plans.map(Benefit.benefits(detail:))
        reload(sections: [.introduction, .badge, .benefits])
        session.client.runTaskIgnoringLifecycleInterruption(category: "Membership") { [weak self] in
            let productIDs = membership.plans.map(\.appleSubscriptionID)
            let products = try await Product.products(for: productIDs)
                .reduce(into: [:]) { result, product in
                    result[product.id] = product
                }
            await MainActor.run {
                guard let self else {
                    return
                }
                self.products = products
                self.updateActionButton()
            }
        }
    }
    
    private func hideActionView() {
        hideActionViewConstraint.priority = .almostRequired
        showActionViewConstraint.priority = .almostInexist
        actionView.isHidden = true
    }
    
    private func showActionView(showVerifyPaymentLabel: Bool) {
        hideActionViewConstraint.priority = .almostInexist
        showActionViewConstraint.priority = .almostRequired
        actionView.isHidden = false
        if showVerifyPaymentLabel {
            verifyingPaymentLabel.isHidden = false
            actionStackViewBottomConstraint.constant = 10
        } else {
            verifyingPaymentLabel.isHidden = true
            actionStackViewBottomConstraint.constant = 20
        }
    }
    
    private func updateActionButton() {
        var configuration: UIButton.Configuration = .filled()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 0, bottom: 15, trailing: 0)
        configuration.cornerStyle = .capsule
        
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 16, weight: .medium)
        )
        
        lazy var busyIndicator = {
            let indicator = ActivityIndicatorView()
            indicator.tintColor = .white
            indicator.isAnimating = true
            return indicator
        }()
        
        if isPayingPendingOrder {
            showActionView(showVerifyPaymentLabel: false)
            titleAttributes.foregroundColor = .clear
            configuration.attributedTitle = AttributedString(
                " ",
                attributes: titleAttributes
            )
            configuration.background.backgroundColor = R.color.button_background_disabled()
            configuration.background.customView = busyIndicator
            actionButton.configuration = configuration
            actionButton.isUserInteractionEnabled = false
        } else if let order = pendingOrder, order.status.knownCase == .initial {
            showActionView(showVerifyPaymentLabel: true)
            configuration.background.backgroundColor = R.color.theme()
            titleAttributes.foregroundColor = .white
            configuration.attributedTitle = AttributedString(
                R.string.localizable.view_invoice(),
                attributes: titleAttributes
            )
            actionButton.configuration = configuration
            actionButton.isUserInteractionEnabled = true
        } else {
            if planDetails.isEmpty, let currentPlan, SafeMembership.Plan.allCases[selectedIndex] < currentPlan {
                hideActionView()
            } else if session.membershipTransactions.isRunning {
                showActionView(showVerifyPaymentLabel: false)
                titleAttributes.foregroundColor = .white
                configuration.attributedTitle = AttributedString(
                    R.string.localizable.upgrading_plan(),
                    attributes: titleAttributes
                )
                configuration.background.backgroundColor = R.color.button_background_disabled()
                actionButton.configuration = configuration
                actionButton.isUserInteractionEnabled = false
            } else if let detail = selectedPlanDetails {
                if detail.plan == currentPlan, !canRenewCurrentPlan {
                    showActionView(showVerifyPaymentLabel: false)
                    titleAttributes.foregroundColor = .white
                    configuration.attributedTitle = AttributedString(
                        R.string.localizable.current_plan(),
                        attributes: titleAttributes
                    )
                    configuration.image = R.image.smile()
                    configuration.imagePlacement = .leading
                    configuration.imagePadding = 4
                    configuration.background.backgroundColor = R.color.market_green()
                    actionButton.configuration = configuration
                    actionButton.isUserInteractionEnabled = true
                } else if let currentPlan, detail.plan < currentPlan {
                    hideActionView()
                } else if let product = products[detail.appleSubscriptionID] {
                    showActionView(showVerifyPaymentLabel: false)
                    titleAttributes.foregroundColor = .white
                    let title = if detail.plan == currentPlan {
                        R.string.localizable.renew_plan()
                    } else {
                        R.string.localizable.upgrade_plan_for(product.displayPrice)
                    }
                    configuration.attributedTitle = AttributedString(
                        title,
                        attributes: titleAttributes
                    )
                    configuration.background.backgroundColor = R.color.theme()
                    actionButton.configuration = configuration
                    actionButton.isUserInteractionEnabled = true
                } else {
                    showActionView(showVerifyPaymentLabel: false)
                    titleAttributes.foregroundColor = .white
                    configuration.attributedTitle = AttributedString(
                        R.string.localizable.contact_support(),
                        attributes: titleAttributes
                    )
                    configuration.background.backgroundColor = R.color.theme()
                    actionButton.configuration = configuration
                    actionButton.isUserInteractionEnabled = true
                }
            } else {
                showActionView(showVerifyPaymentLabel: false)
                titleAttributes.foregroundColor = .clear
                configuration.attributedTitle = AttributedString(
                    " ",
                    attributes: titleAttributes
                )
                configuration.background.backgroundColor = R.color.button_background_disabled()
                configuration.background.customView = busyIndicator
                actionButton.configuration = configuration
                actionButton.isUserInteractionEnabled = false
            }
        }
        actionButton.titleLabel?.adjustsFontForContentSizeCategory = true
        UIView.performWithoutAnimation(view.layoutIfNeeded)
    }
    
}
