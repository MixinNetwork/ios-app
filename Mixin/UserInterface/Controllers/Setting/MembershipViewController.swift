import UIKit
import MixinServices

final class MembershipViewController: UIViewController {
    
    private enum Section: Int, CaseIterable {
        case invite
        case plan
        case invoices
    }
    
    private weak var tableView: UITableView!
    
    private var plan: User.Membership.Plan
    private var expiredAt: Date
    private var isInviteSectionVisible: Bool
    private let headerReuseIdentifier = "h"
    private let maxOrdersCount = 8
    
    private var orders: [MembershipOrder] = []
    private var hasMoreOrders = false
    
    init(plan: User.Membership.Plan, expiredAt: Date) {
        self.plan = plan
        self.expiredAt = expiredAt
        self.isInviteSectionVisible = expiredAt > Date()
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.mixin_one()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        
        let tableView = UITableView(frame: view.bounds, style: .insetGrouped)
        tableView.backgroundColor = R.color.background_secondary()
        tableView.alwaysBounceVertical = true
        tableView.estimatedRowHeight = 62
        tableView.separatorStyle = .none
        tableView.sectionFooterHeight = .leastNormalMagnitude
        tableView.sectionHeaderTopPadding = 10
        tableView.register(R.nib.membershipInviteCell)
        tableView.register(R.nib.membershipCell)
        tableView.register(R.nib.insetGroupedTitleCell)
        tableView.register(R.nib.membershipInvoiceCell)
        tableView.register(R.nib.membershipViewAllOrdersCell)
        tableView.register(
            MembershipOrdersHeaderView.self,
            forHeaderFooterViewReuseIdentifier: headerReuseIdentifier
        )
        view.addSubview(tableView)
        tableView.snp.makeEdgesEqualToSuperview()
        self.tableView = tableView
        tableView.dataSource = self
        tableView.delegate = self
        reloadFromLocal()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadFromLocal),
            name: MembershipOrderDAO.didUpdateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadMembership),
            name: LoginManager.accountDidChangeNotification,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationWillEnterForeground(_:)),
            name: UIApplication.willEnterForegroundNotification,
            object: nil,
        )
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshMembership()
    }
    
    @objc private func reloadMembership() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let membership = LoginManager.shared.account?.membership, let plan = membership.plan else {
                return
            }
            self.plan = plan
            expiredAt = membership.expiredAt
            isInviteSectionVisible = expiredAt > Date()
            tableView.reloadData()
        }
    }
    
    @objc private func applicationWillEnterForeground(_ notification: Notification) {
        refreshMembership()
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(reportingTags: nil)
    }
    
    @objc private func reloadFromLocal() {
        DispatchQueue.global().async { [limit=maxOrdersCount, weak self] in
            var orders = MembershipOrderDAO.shared.orders(limit: limit + 1)
            let hasMoreOrders: Bool
            if orders.count > limit {
                hasMoreOrders = true
                orders.removeLast()
            } else {
                hasMoreOrders = false
            }
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                let sections = IndexSet([Section.invoices.rawValue])
                self.orders = orders
                self.hasMoreOrders = hasMoreOrders
                UIView.performWithoutAnimation {
                    self.tableView.reloadSections(sections, with: .none)
                }
            }
        }
    }
    
    private func refreshMembership() {
        isInviteSectionVisible = expiredAt > Date()
        tableView.reloadData()
        ConcurrentJobQueue.shared.addJob(job: RefreshAccountJob())
        ConcurrentJobQueue.shared.addJob(job: ReloadMembershipOrderJob())
    }
    
}

extension MembershipViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .invite:
            isInviteSectionVisible ? 1 : 0
        case .plan:
            1
        case .invoices:
            if orders.isEmpty {
                0
            } else {
                1 + orders.count + (hasMoreOrders ? 1 : 0)
            }
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .invite:
            return tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.membership_invite, for: indexPath)!
        case .plan:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.membership, for: indexPath)!
            cell.load(plan: plan, expiredAt: expiredAt)
            cell.delegate = self
            return cell
        case .invoices:
            switch indexPath.row {
            case 0:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.inset_grouped_title, for: indexPath)!
                cell.label.text = R.string.localizable.invoices()
                cell.disclosureIndicatorView.isHidden = false
                return cell
            case 1...orders.count:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.membership_invoice, for: indexPath)!
                let order = orders[indexPath.row - 1]
                cell.load(order: order)
                let index = indexPath.row - 1
                let date = DateFormatter.iso8601Full.date(from: order.createdAt)
                let previousDate = index > 0 ? DateFormatter.iso8601Full.date(from: orders[index - 1].createdAt) : nil
                if let date, previousDate.map({ Calendar.current.isDate($0, inSameDayAs: date) }) != true {
                    cell.dateLabel.text = DateFormatter.dateSimple.string(from: date)
                    cell.dateLabel.isHidden = false
                }
                if order.status.knownCase == .initial, order.stars > 0 {
                    cell.starsCountLabel.text = "+\(order.stars)"
                    cell.starsUnitLabel.text = order.stars == 1 ? R.string.localizable.star() : R.string.localizable.stars()
                }
                return cell
            default:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.membership_view_all_orders, for: indexPath)!
                return cell
            }
        }
    }
    
}

extension MembershipViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        .leastNormalMagnitude
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        nil
    }
    
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        nil
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch Section(rawValue: indexPath.section)! {
        case .invite:
            UIApplication.shared.homeNavigationController?.presentReferralPage()
            BadgeManager.shared.setHasViewed(identifier: .referral)
        case .plan:
            break
        case .invoices:
            switch indexPath.row {
            case 0:
                let allOrders = AllMembershipOrdersViewController(orders: orders)
                navigationController?.pushViewController(allOrders, animated: true)
            case 1...orders.count:
                let order = orders[indexPath.row - 1]
                let viewController = MembershipOrderViewController(order: order)
                navigationController?.pushViewController(viewController, animated: true)
            default:
                let allOrders = AllMembershipOrdersViewController(orders: orders)
                navigationController?.pushViewController(allOrders, animated: true)
            }
        }
    }
    
}

extension MembershipViewController: MembershipCell.Delegate {
    
    func membershipCellDidSelectRenewPlan(_ cell: MembershipCell) {
        let selector = MembershipRenewalMethodViewController()
        selector.onSelect = { [weak self] method in
            switch method {
            case .card:
                self?.presentPlans()
            case .crypto:
                _ = UrlWindow.checkUrl(url: .renewSafePlan)
            }
        }
        present(selector, animated: true)
    }
    
    func membershipCellDidSelectViewPlan(_ cell: MembershipCell) {
        presentPlans()
    }
    
    private func presentPlans() {
        let plan = SafeMembership.Plan(userMembershipPlan: plan)
        let plans = MembershipPlansViewController(selectedPlan: plan)
        present(plans, animated: true)
    }
    
}

private final class MembershipRenewalMethodViewController: PopupSelectorViewController, UITableViewDataSource, UITableViewDelegate {
    
    enum Method: Int, CaseIterable {
        case card
        case crypto
    }
    
    var onSelect: ((Method) -> Void)?
    
    private let presentationManager = BackgroundDismissablePopupPresentationManager(dimmingAlpha: 0.4)
    
    override init() {
        super.init()
        transitioningDelegate = presentationManager
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleView.titleLabel.text = R.string.localizable.renew_plan()
        titleView.titleStackView.alignment = .leading
        view.backgroundColor = R.color.background_quaternary()
        titleView.backgroundColor = view.backgroundColor
        tableView.backgroundColor = view.backgroundColor
        tableViewTopConstraint.constant = 5
        tableView.isScrollEnabled = true
        tableView.alwaysBounceVertical = false
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 95
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.register(R.nib.buyTokenMethodCell)
        tableView.dataSource = self
        tableView.delegate = self
    }
    
    override func updatePreferredContentHeight() {
        tableView.contentInset.bottom = 35 + (presentingViewController?.view.safeAreaInsets.bottom ?? view.safeAreaInsets.bottom)
        super.updatePreferredContentHeight()
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Method.allCases.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.buy_token_method, for: indexPath)!
        cell.apyLabel.isHidden = true
        cell.cardTopConstraint.constant = 5
        cell.cardBottomConstraint.constant = 5
        cell.minimumCardHeightConstraint.constant = 85
        cell.isAccessibilityElement = true
        cell.accessibilityTraits = .button
        switch Method.allCases[indexPath.row] {
        case .card:
            cell.iconImageView.image = R.image.membership_renew_card()
            cell.titleLabel.text = R.string.localizable.wallet_buy_option_apple_pay_or_card()
            cell.subtitleLabel.text = R.string.localizable.membership_renew_option_apple_pay_or_card_desc()
        case .crypto:
            cell.iconImageView.image = R.image.membership_renew_crypto()
            cell.titleLabel.text = R.string.localizable.membership_renew_option_crypto()
            cell.subtitleLabel.text = R.string.localizable.membership_renew_option_crypto_desc()
        }
        cell.accessibilityLabel = cell.titleLabel.text
        cell.accessibilityHint = cell.subtitleLabel.text
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let method = Method.allCases[indexPath.row]
        dismiss(animated: true) { [onSelect] in onSelect?(method) }
    }
    
}
