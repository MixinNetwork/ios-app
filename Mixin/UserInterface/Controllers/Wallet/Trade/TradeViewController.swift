import UIKit
import MixinClient

final class TradeViewController: UIViewController {
    
    enum Trading: Int, CaseIterable {
        case simpleSpot
        case advancedSpot
        case perpetualFutures
    }
    
    private struct Context {
        
        let sendAssetID: String?
        let sendAmount: Decimal?
        let receiveAssetID: String?
        let referral: String?
        
        var hasAssetID: Bool {
            sendAssetID != nil || receiveAssetID != nil
        }
        
    }
    
    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var containerView: UIView!
    
    let session: SignedInSession
    
    private let allTradings: [Trading]
    private let wallet: Wallet
    private let supportedChainIDs: Set<String>? // nil for all
    private let initialContext: Context
    
    private var trading: Trading
    private var tradingViewController: UIViewController?
    
    init?(
        session: SignedInSession,
        wallet: Wallet,
        supportedChainIDs: Set<String>? = nil, // nil for all
        trading: Trading?,
        sendAssetID: String?,
        receiveAssetID: String?,
        referral: String?,
    ) {
        self.session = session
        var trading = trading
        ?? Trading(rawValue: session.client.userDefaults.wallet[.tradeMode])
        ?? .simpleSpot
        let allTradings: [Trading]
        switch wallet {
        case .privacy:
            allTradings = [.simpleSpot, .advancedSpot, .perpetualFutures]
        case .common:
            allTradings = [.simpleSpot, .advancedSpot]
        case .safe:
            allTradings = []
        }
        if allTradings.isEmpty {
            assertionFailure("Unsupported wallet")
            return nil
        } else if !allTradings.contains(trading) {
            trading = allTradings[0]
        }
        
        self.allTradings = allTradings
        self.wallet = wallet
        self.supportedChainIDs = supportedChainIDs
        self.trading = trading
        self.initialContext = Context(
            sendAssetID: sendAssetID,
            sendAmount: nil,
            receiveAssetID: receiveAssetID,
            referral: referral
        )
        let nib = R.nib.tradeView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.trade()
        navigationItem.titleView = TradeTitleView(wallet: wallet)
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_title_more(),
            target: self,
            action: #selector(presentOrders(_:)),
        )
        
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .estimated(100),
            heightDimension: .estimated(38),
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 10
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 25, bottom: 0, trailing: 25)
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.scrollDirection = .horizontal
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout(
            section: section,
            configuration: configuration,
        )
        collectionView.register(R.nib.modernSegmentCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.reloadData()
        
        let defaultSelection = if let item = allTradings.firstIndex(of: trading) {
            IndexPath(item: item, section: 0)
        } else {
            IndexPath(item: 0, section: 0)
        }
        collectionView.selectItem(at: defaultSelection, animated: false, scrollPosition: .left)
        replaceChildViewController(trading: trading, focusOnInput: initialContext.hasAssetID)
    }
    
    func prepareForReuse() {
        if let spot = tradingViewController as? TradeSpotViewController {
            spot.prepareForReuse()
        }
    }
    
    func switchTo(trading: Trading) {
        guard let item = allTradings.firstIndex(of: trading) else {
            return
        }
        let indexPath = IndexPath(item: item, section: 0)
        collectionView.selectItem(at: indexPath, animated: true, scrollPosition: [])
        switchTo(trading: trading, indexPath: indexPath)
    }
    
    @objc private func presentOrders(_ sender: Any) {
        let menu = TradeMoreMenuViewController(session: session, wallet: wallet)
        let navigation = UINavigationController(rootViewController: menu)
        present(navigation, animated: true)
        let reportingTab = switch trading {
        case .simpleSpot:
            "swap"
        case .advancedSpot:
            "limit"
        case .perpetualFutures:
            "perps"
        }
        EventReporting.report(event: .tradeMoreMenu, tags: ["tab": reportingTab])
    }
    
}

extension TradeViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        allTradings.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.modern_segment, for: indexPath)!
        switch allTradings[indexPath.item] {
        case .simpleSpot:
            cell.label.text = R.string.localizable.trade_simple()
            cell.badgeView.isHidden = true
        case .advancedSpot:
            cell.label.text = R.string.localizable.trade_advanced()
            cell.badgeView.isHidden = session.badges.hasViewed(.advancedTrade)
        case .perpetualFutures:
            cell.label.text = R.string.localizable.perpetual()
            cell.badgeView.isHidden = session.badges.hasViewed(.perps)
        }
        return cell
    }
    
}

extension TradeViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        false
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let trading = allTradings[indexPath.item]
        switchTo(trading: trading, indexPath: indexPath)
        collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
    }
    
}

extension TradeViewController {
    
    private func switchTo(trading: Trading, indexPath: IndexPath) {
        switch trading {
        case .simpleSpot:
            break
        case .advancedSpot:
            session.badges.markViewed(.advancedTrade)
        case .perpetualFutures:
            session.badges.markViewed(.perps)
        }
        if let cell = collectionView.cellForItem(at: indexPath) as? ModernSegmentCell {
            cell.badgeView.isHidden = true
        }
        session.client.userDefaults.wallet[.tradeMode] = trading.rawValue
        self.trading = trading
        replaceChildViewController(trading: trading, focusOnInput: false)
    }
    
    private func replaceChildViewController(trading: Trading, focusOnInput: Bool) {
        var context: Context?
        if let tradingViewController {
            tradingViewController.willMove(toParent: nil)
            tradingViewController.view.removeFromSuperview()
            tradingViewController.removeFromParent()
            if let trading = tradingViewController as? TradeSpotViewController {
                context = Context(
                    sendAssetID: trading.sendToken?.assetID,
                    sendAmount: trading.pricingModel.sendAmount,
                    receiveAssetID: trading.receiveToken?.assetID,
                    referral: initialContext.referral
                )
            }
        } else {
            context = initialContext
        }
        
        let tradingViewController: UIViewController
        switch wallet {
        case .safe:
            assertionFailure("Unsupported wallet")
            return
        case .privacy:
            switch trading {
            case .simpleSpot:
                tradingViewController = TradeMixinSpotViewController(
                    session: session,
                    mode: .simple,
                    sendAssetID: context?.sendAssetID,
                    sendAmount: context?.sendAmount,
                    receiveAssetID: context?.receiveAssetID,
                    referral: context?.referral,
                    focusOnInput: focusOnInput,
                )
            case .advancedSpot:
                tradingViewController = TradeMixinSpotViewController(
                    session: session,
                    mode: .advanced,
                    sendAssetID: context?.sendAssetID,
                    sendAmount: context?.sendAmount,
                    receiveAssetID: context?.receiveAssetID,
                    referral: context?.referral,
                    focusOnInput: focusOnInput,
                )
            case .perpetualFutures:
                tradingViewController = TradePerpetualViewController(
                    session: session,
                    wallet: .privacy
                )
            }
        case .common(let wallet):
            switch trading {
            case .simpleSpot:
                tradingViewController = TradeWeb3SpotViewController(
                    session: session,
                    wallet: wallet,
                    mode: .simple,
                    supportedChainIDs: supportedChainIDs,
                    sendAssetID: context?.sendAssetID,
                    sendAmount: context?.sendAmount,
                    receiveAssetID: context?.receiveAssetID,
                    focusOnInput: focusOnInput,
                )
            case .advancedSpot:
                tradingViewController = TradeWeb3SpotViewController(
                    session: session,
                    wallet: wallet,
                    mode: .advanced,
                    supportedChainIDs: supportedChainIDs,
                    sendAssetID: context?.sendAssetID,
                    sendAmount: context?.sendAmount,
                    receiveAssetID: context?.receiveAssetID,
                    focusOnInput: focusOnInput,
                )
            case .perpetualFutures:
                assertionFailure("Unsupported combination")
                return
            }
        }
        self.tradingViewController = tradingViewController
        
        addChild(tradingViewController)
        containerView.insertSubview(tradingViewController.view, at: 0)
        tradingViewController.view.snp.makeEdgesEqualToSuperview()
        tradingViewController.didMove(toParent: self)
    }
    
}
