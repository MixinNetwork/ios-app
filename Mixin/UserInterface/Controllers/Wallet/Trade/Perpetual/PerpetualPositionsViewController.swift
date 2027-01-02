import UIKit
import MixinClient

final class PerpetualPositionsViewController: UIViewController {
    
    private enum Section {
        case summary
        case positions
    }
    
    let session: SignedInSession
    
    private let wallet: Wallet
    private let positionsLoader: PerpetualPositionLoader
    private let sections: [Section] = [.summary, .positions]
    
    private weak var collectionView: UICollectionView!
    private weak var trayView: AuthenticationPreviewSingleButtonTrayView?
    
    private var value: PerpetualPositionValue?
    private var viewModels: [PerpetualPositionViewModel]?
    
    init(session: SignedInSession, wallet: Wallet) {
        self.session = session
        self.wallet = wallet
        self.positionsLoader = PerpetualPositionLoader(
            session: session,
            walletID: wallet.tradingWalletID(userID: session.client.userID)
        )
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.positions()
        view.backgroundColor = R.color.background_secondary()
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.interSectionSpacing = 10
        let layout = UICollectionViewCompositionalLayout(
            sectionProvider: { [weak self] (sectionIndex, _) in
                switch self?.sections[sectionIndex] {
                case .none, .summary:
                    let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(97))
                    let item = NSCollectionLayoutItem(layoutSize: itemSize)
                    let group: NSCollectionLayoutGroup = .horizontal(layoutSize: itemSize, subitems: [item])
                    let section = NSCollectionLayoutSection(group: group)
                    section.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 0, trailing: 20)
                    return section
                case .positions:
                    let hasPositions = if let viewModels = self?.viewModels {
                        !viewModels.isEmpty
                    } else {
                        false
                    }
                    let itemSize = if hasPositions {
                        NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(50))
                    } else {
                        NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(200))
                    }
                    let item = NSCollectionLayoutItem(layoutSize: itemSize)
                    let group: NSCollectionLayoutGroup = .horizontal(layoutSize: itemSize, subitems: [item])
                    let section = NSCollectionLayoutSection(group: group)
                    section.contentInsets = NSDirectionalEdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20)
                    section.interGroupSpacing = 20
                    if hasPositions {
                        let background: NSCollectionLayoutDecorationItem = .background(
                            elementKind: SectionBackgroundView.CornerRadius.small.rawValue
                        )
                        background.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                        section.decorationItems = [background]
                    }
                    return section
                }
            },
            configuration: config
        )
        layout.register(
            SectionBackgroundView.self,
            forDecorationViewOfKind: SectionBackgroundView.CornerRadius.small.rawValue
        )
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        view.addSubview(collectionView)
        self.collectionView = collectionView
        reloadTrayView()
        collectionView.register(R.nib.perpetualPositionValueCell)
        collectionView.register(R.nib.perpetualMarketCell)
        collectionView.register(R.nib.perpetualActivityCell)
        collectionView.register(R.nib.perpetualPlaceholderCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.reloadData()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: PerpsPositionDAO.perpsPositionDidChangeNotification,
            object: nil
        )
        reloadData()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        positionsLoader.start()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        positionsLoader.stop()
    }
    
    @objc private func reloadData() {
        Task { [session, wallet, weak self] in
            do {
                let value = try await session.perpsStore.positions.positionValue()
                let viewModels = try await session.perpsStore.positions.positionItems().map { item in
                    PerpetualPositionViewModel(wallet: wallet, position: item)
                }
                guard let self else {
                    return
                }
                self.value = value
                self.viewModels = viewModels
                self.reloadTrayView()
                self.collectionView.reloadData()
            } catch {
                session.client.logs.reportWalletError(error, category: "PerpetualPositionsViewController")
            }
        }
    }
    
    @objc private func closeAllPositions(_ sender: ConfigurationBasedBusyButton) {
        guard
            let viewModels,
            let preview = ClosePerpetualPositionPreviewViewController(session: session, viewModels: viewModels)
        else {
            return
        }
        present(preview, animated: true)
        EventReporting.report(event: .tradePerpsCloseStart, tags: ["type": "multiple"])
    }
    
    private func reloadTrayView() {
        if let viewModels, !viewModels.isEmpty {
            let trayView: AuthenticationPreviewSingleButtonTrayView
            if let view = self.trayView {
                trayView = view
            } else {
                trayView = AuthenticationPreviewSingleButtonTrayView()
                trayView.backgroundColor = R.color.background_secondary()
                trayView.button.addTarget(
                    self,
                    action: #selector(closeAllPositions(_:)),
                    for: .touchUpInside
                )
                view.addSubview(trayView)
                trayView.snp.makeConstraints { make in
                    make.leading.trailing.equalToSuperview()
                    make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom)
                }
                collectionView.snp.remakeConstraints { make in
                    make.top.leading.trailing.equalToSuperview()
                    make.bottom.equalTo(trayView.snp.top)
                }
                self.trayView = trayView
            }
            if var config = trayView.button.configuration {
                config.title = R.string.localizable.close_all_positions(viewModels.count)
                config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 34, bottom: 11, trailing: 34)
                trayView.button.configuration = config
                if let label = trayView.button.titleLabel {
                    label.adjustsFontForContentSizeCategory = true
                    label.adjustsFontSizeToFitWidth = true
                    label.minimumScaleFactor = 0.5
                }
            }
        } else if let trayView {
            trayView.removeFromSuperview()
            self.trayView = nil
            collectionView.snp.remakeConstraints { make in
                make.edges.equalToSuperview()
            }
        }
    }
    
}

extension PerpetualPositionsViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch sections[section] {
        case .summary:
            1
        case .positions:
            if let viewModels, !viewModels.isEmpty {
                viewModels.count
            } else {
                1 // The placeholder cell
            }
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch sections[indexPath.section] {
        case .summary:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_positions_value, for: indexPath)!
            cell.loadOpenPositions(value: value)
            return cell
        case .positions:
            if let viewModels, !viewModels.isEmpty {
                let viewModel = viewModels[indexPath.item]
                switch viewModel.state {
                case .opening:
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_activity, for: indexPath)!
                    cell.load(viewModel: viewModel)
                    return cell
                case .none:
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_market, for: indexPath)!
                    cell.load(viewModel: viewModel)
                    return cell
                }
            } else {
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_placeholder, for: indexPath)!
                if viewModels == nil {
                    cell.activityIndicatorView.startAnimating()
                    cell.emptyIndicatorStackView.isHidden = true
                } else {
                    cell.activityIndicatorView.stopAnimating()
                    cell.emptyIndicatorStackView.isHidden = false
                    cell.titleLabel.text = R.string.localizable.no_position().uppercased()
                }
                cell.helpButton.isHidden = true
                cell.onHelp = { [weak self] in
                    let manual = PerpsManual.viewController()
                    self?.present(manual, animated: true)
                    EventReporting.report(event: .tradePerpsGuide, tags: ["source": "perps_all_positions"])
                }
                return cell
            }
        }
    }
    
}

extension PerpetualPositionsViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch sections[indexPath.section] {
        case .summary:
            break
        case .positions:
            guard let viewModels, !viewModels.isEmpty else {
                return
            }
            let viewModel = viewModels[indexPath.item]
            Task {
                do {
                    if let market = try await session.perpsStore.markets.market(marketID: viewModel.position.marketID) {
                        let viewModel = PerpetualMarketViewModel(market: market)
                        let market = PerpetualMarketViewController(
                            session: session,
                            wallet: wallet,
                            viewModel: viewModel,
                        )
                        EventReporting.report(
                            event: .marketDetail,
                            tags: ["type": "perps", "source": "all_perps_positions"]
                        )
                        navigationController?.pushViewController(market, animated: true)
                    }
                } catch {
                    session.client.logs.reportWalletError(error, category: "PerpetualPositionsViewController")
                }
            }
        }
    }
    
}
