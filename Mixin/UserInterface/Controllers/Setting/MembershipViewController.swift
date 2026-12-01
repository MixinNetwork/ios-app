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
    private let headerReuseIdentifier = "h"
    private let maxOrdersCount = 8
    
    private var orders: [MembershipOrder] = []
    private var hasMoreOrders = false
    
    init(plan: User.Membership.Plan, expiredAt: Date) {
        self.plan = plan
        self.expiredAt = expiredAt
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
        let reloadOrders = ReloadMembershipOrderJob()
        ConcurrentJobQueue.shared.addJob(job: reloadOrders)
    }
    
    @objc private func reloadMembership() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let membership = LoginManager.shared.account?.membership, let plan = membership.plan else {
                return
            }
            self.plan = plan
            expiredAt = membership.expiredAt
            tableView.reloadData()
        }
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
    
}

extension MembershipViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .invite:
            expiredAt > Date() ? 1 : 0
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
        let sheet = UIAlertController(title: R.string.localizable.renew_plan(), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.wallet_buy_option_apple_pay_or_card(), style: .default) { [weak self] _ in
            self?.presentPlans()
        })
        sheet.addAction(UIAlertAction(title: R.string.localizable.membership_renew_option_crypto(), style: .default) { _ in
            _ = UrlWindow.checkUrl(url: .renewSafePlan)
        })
        sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
        sheet.popoverPresentationController?.sourceView = cell.renewPlanButton
        sheet.popoverPresentationController?.sourceRect = cell.renewPlanButton.bounds
        present(sheet, animated: true)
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
