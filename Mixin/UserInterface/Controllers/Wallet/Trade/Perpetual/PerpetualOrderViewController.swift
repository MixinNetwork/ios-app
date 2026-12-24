import UIKit
import MixinClient

final class PerpetualOrderViewController: UIViewController {
    
    private enum Section: Int, CaseIterable {
        case header
        case info
    }
    
    enum Info {
        
        enum Action {
            case margin
            case fee
        }
        
        case product(iconURL: URL?, name: String)
        case orderValue(token: String, fiatMoney: String)
        case general(title: String, content: String, action: Action?)
        case pnl(value: String, color: MarketColor)
        case wallet(Wallet)
        
    }
    
    let session: SignedInSession
    
    private let wallet: Wallet
    private let viewModel: PerpetualOrderViewModel
    private let infos: [Info]
    
    private weak var collectionView: UICollectionView!
    
    init(session: SignedInSession, wallet: Wallet, viewModel: PerpetualOrderViewModel) {
        self.session = session
        let order = viewModel.order
        lazy var fee: String? = if order.decimalFeeAmount == 0 {
            nil
        } else {
            order.decimalFeeAmount.formatted(
                PerpetualOrder.feeFormatStyle
            )
        }
        
        var infos: [Info] = []
        if let displaySymbol = order.displaySymbol {
            infos.append(.product(iconURL: order.iconURL, name: displaySymbol))
        }
        switch viewModel.status {
        case .normal:
            switch viewModel.type {
            case let .open(payAmount):
                infos.append(contentsOf: [
                    .general(
                        title: R.string.localizable.amount().uppercased(),
                        content: payAmount,
                        action: nil,
                    ),
                    .general(
                        title: R.string.localizable.margin().uppercased(),
                        content: viewModel.order.decimalMarginAmount.formatted(
                            PerpetualOrderViewModel.payAmountStyle
                        ),
                        action: .margin,
                    ),
                ])
                if let fee {
                    infos.append(.general(
                        title: R.string.localizable.fee().uppercased(),
                        content: fee,
                        action: .fee,
                    ))
                }
                infos.append(.general(
                    title: R.string.localizable.entry_price().uppercased(),
                    content: viewModel.entryPrice,
                    action: nil,
                ))
            case .increasePosition:
                infos.append(contentsOf: [
                    .general(
                        title: R.string.localizable.entry_price().uppercased(),
                        content: viewModel.entryPrice,
                        action: nil,
                    ),
                    .general(
                        title: R.string.localizable.amount().uppercased(),
                        content: viewModel.order.decimalPayAmount.formatted(
                            PerpetualOrderViewModel.payAmountStyle.sign(strategy: .always())
                        ),
                        action: nil,
                    ),
                ])
                if let fee {
                    infos.append(.general(
                        title: R.string.localizable.fee().uppercased(),
                        content: fee,
                        action: .fee,
                    ))
                }
            case .increaseMargin:
                infos.append(.general(
                    title: R.string.localizable.amount().uppercased(),
                    content: viewModel.order.decimalMarginAmount.formatted(
                        PerpetualOrderViewModel.payAmountStyle.sign(strategy: .always())
                    ),
                    action: nil,
                ))
            case .decreaseMargin:
                infos.append(.general(
                    title: R.string.localizable.amount().uppercased(),
                    content: viewModel.order.decimalMarginAmount.formatted(
                        PerpetualOrderViewModel.payAmountStyle.sign(strategy: .always())
                    ),
                    action: nil,
                ))
            case let .close(pnl, closePrice):
                infos.append(.pnl(value: pnl.aggregated, color: pnl.color))
                if let fee {
                    infos.append(.general(
                        title: R.string.localizable.fee().uppercased(),
                        content: fee,
                        action: .fee,
                    ))
                }
                infos.append(contentsOf: [
                    .general(
                        title: R.string.localizable.entry_price().uppercased(),
                        content: viewModel.entryPrice,
                        action: nil,
                    ),
                    .general(
                        title: R.string.localizable.close_price().uppercased(),
                        content: closePrice,
                        action: nil,
                    ),
                ])
            }
        case .rejected:
            break
        }
        infos.append(contentsOf: [
            .wallet(.privacy),
            .general(
                title: R.string.localizable.date().uppercased(),
                content: viewModel.date,
                action: nil,
            ),
        ])
        
        self.wallet = wallet
        self.viewModel = viewModel
        self.infos = infos
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = viewModel.title
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.interSectionSpacing = 10
        let layout = UICollectionViewCompositionalLayout(sectionProvider: { sectionIndex, _ in
            switch Section(rawValue: sectionIndex)! {
            case .header:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(275)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group: NSCollectionLayoutGroup = .vertical(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                return section
            case .info:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(40)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group: NSCollectionLayoutGroup = .vertical(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 20
                section.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)
                let background: NSCollectionLayoutDecorationItem = .background(
                    elementKind: SectionBackgroundView.CornerRadius.small.rawValue
                )
                background.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                section.decorationItems = [background]
                return section
            }
        }, configuration: config)
        layout.register(
            SectionBackgroundView.self,
            forDecorationViewOfKind: SectionBackgroundView.CornerRadius.small.rawValue
        )
        
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        view.addSubview(collectionView)
        self.collectionView = collectionView
        collectionView.snp.makeEdgesEqualToSuperview()
        collectionView.contentInset = UIEdgeInsets(top: 10, left: 0, bottom: 0, right: 0)
        collectionView.register(R.nib.perpetualPositionHeaderCell)
        collectionView.register(R.nib.perpetualPositionProductCell)
        collectionView.register(R.nib.perpetualPositionWalletCell)
        collectionView.register(R.nib.perpetualPositionInfoCell)
        collectionView.register(R.nib.perpetualPositionCompactInfoCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.reloadData()
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(session: session, reportingTags: ["source": "perps_position"])
    }
    
    private func viewMarket() {
        Task {
            do {
                if let market = try await session.perpsStore.markets.market(marketID: viewModel.order.marketID),
                   let navigationController
                {
                    let viewModel = PerpetualMarketViewModel(market: market)
                    let market = PerpetualMarketViewController(
                        session: session,
                        wallet: wallet,
                        viewModel: viewModel,
                    )
                    EventReporting.report(
                        event: .marketDetail,
                        tags: ["type": "perps", "source": "perps_position"]
                    )
                    var viewControllers = navigationController.viewControllers
                    viewControllers.removeAll { controller in
                        controller is PerpetualMarketViewController
                        || controller is PerpetualPositionsViewController
                        || controller is PerpetualActivitiesViewController
                        || controller is PerpetualOrderViewController
                    }
                    viewControllers.append(market)
                    navigationController.setViewControllers(viewControllers, animated: true)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PerpetualOrderViewController")
            }
        }

    }
    
}

extension PerpetualOrderViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .header:
            1
        case .info:
            infos.count
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .header:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_header, for: indexPath)!
            cell.load(viewModel: viewModel)
            cell.actionView.delegate = self
            cell.delegate = self
            return cell
        case .info:
            switch infos[indexPath.item] {
            case let .product(iconURL, name):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_product, for: indexPath)!
                cell.iconView.setIcon(tokenIconURL: iconURL)
                cell.nameLabel.text = name
                return cell
            case let .orderValue(token, fiatMoney):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_info, for: indexPath)!
                cell.titleLabel.text = R.string.localizable.position_size().uppercased()
                cell.primaryLabel.text = token
                cell.secondaryLabel.text = fiatMoney
                return cell
            case let .general(title, content, action):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_compact_info, for: indexPath)!
                cell.titleLabel.text = title
                cell.infoButton.isHidden = action == nil
                cell.contentLabel.text = content
                cell.contentLabel.textColor = R.color.text()
                cell.delegate = self
                return cell
            case let .pnl(value, color):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_compact_info, for: indexPath)!
                cell.titleLabel.text = R.string.localizable.perps_realized_pnl().uppercased()
                cell.infoButton.isHidden = true
                cell.contentLabel.text = value
                cell.contentLabel.marketColor = color
                return cell
            case let .wallet(wallet):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_position_wallet, for: indexPath)!
                cell.titleLabel.text = R.string.localizable.wallet().uppercased()
                switch wallet {
                case .privacy:
                    cell.nameLabel.text = R.string.localizable.privacy_wallet()
                    cell.iconImageView.isHidden = false
                case .common(let wallet):
                    cell.nameLabel.text = wallet.name
                    cell.iconImageView.isHidden = true
                case .safe(let wallet):
                    cell.nameLabel.text = wallet.name
                    cell.iconImageView.isHidden = true
                }
                return cell
            }
        }
    }
    
}

extension PerpetualOrderViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch Section(rawValue: indexPath.section)! {
        case .info:
            switch infos[indexPath.item] {
            case .product:
                viewMarket()
            default:
                break
            }
        default:
            break
        }
    }
    
}

extension PerpetualOrderViewController: PillActionView.Delegate {
    
    func pillActionView(_ view: PillActionView, didSelectActionAtIndex index: Int) {
        switch viewModel.actions[index] {
        case .viewMarket, .tradeAgain:
            viewMarket()
        case .share:
            let dataSource: SharePerpetualPositionDataSource
            switch viewModel.type {
            case .open, .increasePosition, .increaseMargin, .decreaseMargin:
                return
            case .close(let pnl, let closePrice):
                dataSource = SharePerpetualPositionDataSource(
                    viewModel: viewModel,
                    pnl: pnl,
                    closePrice: closePrice
                )
            }
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task { [weak self, session] in
                let code = try? await session.reward.referral().availableRebatingCode
                hud.hide()
                let share = PopupShareViewController(
                    session: session,
                    contentViewController: SharePerpsPositionViewController(
                        appearance: session.client.userDefaults.user.marketColorAppearance,
                        dataSource: dataSource,
                        rebatingCode: code
                    ),
                    rebatingCode: code,
                )
                self?.present(share, animated: true)
            }
        }
    }
    
}

extension PerpetualOrderViewController: PerpetualPositionHeaderCell.Delegate {
    
    func perpetualPositionHeaderCellRequestToViewMarket(_ cell: PerpetualPositionHeaderCell) {
        viewMarket()
    }
    
}

extension PerpetualOrderViewController: PerpetualPositionCompactInfoCell.Delegate {
    
    func perpetualPositionCompactInfoCellDidSelectInfo(_ cell: PerpetualPositionCompactInfoCell) {
        guard
            let indexPath = collectionView.indexPath(for: cell),
            Section(rawValue: indexPath.section) == .info
        else {
            return
        }
        switch infos[indexPath.item] {
        case let .general(_, _, action):
            switch action {
            case .margin:
                present(PopupAlertViewController.perpsMargin(), animated: true)
            case .fee:
                let manual = PerpsManual.viewController(initialPage: .tradingFee)
                present(manual, animated: true)
                EventReporting.report(event: .tradePerpsGuide, tags: ["source": "perps_order"])
            case nil:
                break
            }
        default:
            break
        }
    }
    
}
