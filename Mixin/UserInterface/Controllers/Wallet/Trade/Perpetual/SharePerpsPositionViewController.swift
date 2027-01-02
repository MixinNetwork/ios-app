import UIKit
import MixinFoundation
import MixinClient

final class SharePerpsPositionViewController: UIViewController {
    
    @IBOutlet weak var styleSelectorCollectionView: UICollectionView!
    @IBOutlet weak var styleSelectorLayout: UICollectionViewFlowLayout!
    @IBOutlet weak var contentPreviewCollectionView: UICollectionView!
    @IBOutlet weak var contentPreviewLayout: SharePerpsPositionCarouselLayout!
    
    @IBOutlet weak var styleSelectorHeightConstraint: NSLayoutConstraint!
    
    private let appearance: MarketColorAppearance
    private let dataSource: SharePerpetualPositionDataSource
    private let obiContent: ShareObiView.Content
    
    private var style: SharePerpsPositionStyle = .roe
    private var styleSelectorSizeObserver: NSKeyValueObservation?
    private var layoutContentPreviewWidth: CGFloat?
    
    init(
        appearance: MarketColorAppearance,
        dataSource: SharePerpetualPositionDataSource,
        rebatingCode: Referral.RebatingCode?,
    ) {
        self.appearance = appearance
        self.dataSource = dataSource
        self.obiContent = if let rebatingCode {
            .referral(rebatingCode)
        } else {
            .installMixin
        }
        let nib = R.nib.sharePerpsPositionView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        styleSelectorLayout.itemSize = UICollectionViewFlowLayout.automaticSize
        styleSelectorCollectionView.register(R.nib.segmentCell)
        styleSelectorSizeObserver = styleSelectorCollectionView.observe(
            \.contentSize,
             options: [.new]
        ) { [weak self] (_, change) in
            guard let newValue = change.newValue, let self else {
                return
            }
            self.styleSelectorHeightConstraint.constant = newValue.height
            self.view.layoutIfNeeded()
        }
        styleSelectorCollectionView.dataSource = self
        styleSelectorCollectionView.delegate = self
        styleSelectorCollectionView.reloadData()
        styleSelectorCollectionView.selectItem(
            at: IndexPath(item: 0, section: 0),
            animated: false,
            scrollPosition: []
        )
        
        contentPreviewCollectionView.decelerationRate = .fast
        contentPreviewCollectionView.register(R.nib.sharePerpsPositionPreviewCell)
        contentPreviewCollectionView.dataSource = self
        contentPreviewCollectionView.delegate = self
        contentPreviewCollectionView.reloadData()
    }
    
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        updateContentPreviewContentInsetsIfNeeded()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateContentPreviewContentInsetsIfNeeded()
    }
    
    private func updateContentPreviewContentInsetsIfNeeded() {
        let width = contentPreviewCollectionView.bounds.width
        guard layoutContentPreviewWidth != width else {
            return
        }
        let horizontalInset = (width - contentPreviewLayout.itemSize.width) / 2
        contentPreviewLayout.sectionInset = UIEdgeInsets(
            top: 0,
            left: horizontalInset,
            bottom: 0,
            right: horizontalInset
        )
        layoutContentPreviewWidth = width
    }
    
    private func makeImage(padsToSquare: Bool) -> UIImage? {
        let visibleRect = CGRect(
            origin: contentPreviewCollectionView.contentOffset,
            size: contentPreviewCollectionView.frame.size
        )
        let focusCell = contentPreviewCollectionView.visibleCells.max { (one, another) -> Bool in
            let intersectionA = one.frame.intersection(visibleRect).size.width
            let intersectionB = another.frame.intersection(visibleRect).size.width
            return intersectionA < intersectionB
        }
        guard let cell = focusCell else {
            return nil
        }
        return ShareCardImage.render(
            view: cell.contentView,
            padsToSquare: padsToSquare
        )
    }
    
}

extension SharePerpsPositionViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        SharePerpsPositionStyle.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch collectionView {
        case styleSelectorCollectionView:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.explore_segment, for: indexPath)!
            let style = SharePerpsPositionStyle(rawValue: indexPath.item)!
            cell.label.text = switch style {
            case .pnl:
                R.string.localizable.perps_share_pnl()
            case .roe:
                R.string.localizable.perps_share_roe()
            }
            return cell
        case contentPreviewCollectionView:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.share_perps_position_preview, for: indexPath)!
            cell.load(
                appearance: appearance,
                dataSource: dataSource,
                obiContent: obiContent,
                style: style,
                mascotIndex: indexPath.item
            )
            return cell
        default:
            return UICollectionViewCell()
        }
    }
    
}

extension SharePerpsPositionViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        false
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch collectionView {
        case styleSelectorCollectionView:
            style = SharePerpsPositionStyle(rawValue: indexPath.item)!
            contentPreviewCollectionView.reloadData()
            collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
        case contentPreviewCollectionView:
            break
        default:
            break
        }
    }
    
}

extension SharePerpsPositionViewController: ModernShareContentViewController {
    
    func shareToMixinContact(session: SignedInSession) async throws {
        guard let image = makeImage(padsToSquare: true), let imageData = image.jpegData(compressionQuality: 0.9) else {
            throw URLError(.cannotDecodeContentData)
        }
        let client = session.client
        let coverURL = try await ShareCardImage.upload(client: client, imageData: imageData)
        try Task.checkCancellation()
        let symbol = dataSource.displaySymbol ?? dataSource.tokenSymbol ?? ""
        let description = [
            R.string.localizable.market_share_card_asset(symbol, R.string.localizable.perpetual()),
            R.string.localizable.perps_share_card_entry_time(dataSource.entryTime),
        ].joined(separator: "\n")
        let content = AppCardData.V1Content(
            appID: BotUserID.mixinRoute,
            cover: .plain(coverURL),
            title: R.string.localizable.market_share_card_title(symbol),
            description: description,
            actions: [
                .init(
                    action: "mixin://mixin.one/trade?type=perps&market=\(dataSource.marketID)&action=open&side=long",
                    color: "#00B86B",
                    label: R.string.localizable.long()
                ),
                .init(
                    action: "mixin://mixin.one/trade?type=perps&market=\(dataSource.marketID)&action=open&side=short",
                    color: "#F55666",
                    label: R.string.localizable.short()
                ),
                .init(
                    action: "mixin://mixin.one/trade?type=perps&market=\(dataSource.marketID)",
                    color: "#3D75E3",
                    label: R.string.localizable.market()
                ),
            ],
            updatedAt: nil,
            isShareable: true
        )
        try presentShareConfirmation(session: session, content: content)
    }
    
    func shareAsActivity() {
        guard let presentingViewController, let image = makeImage(padsToSquare: false) else {
            return
        }
        let item = QRCodeActivityItem(image: image, title: dataSource.title)
        let activity = UIActivityViewController(
            activityItems: [item],
            applicationActivities: nil
        )
        presentingViewController.dismiss(animated: true) {
            presentingViewController.present(activity, animated: true)
        }
    }
    
    func copyLink() {
        UIPasteboard.general.string = obiContent.url
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        presentingViewController?.dismiss(animated: true)
    }
    
    func savePhoto() {
        guard let image = makeImage(padsToSquare: false) else {
            return
        }
        PhotoLibrary.saveImage(source: .image(image)) { alert in
            self.present(alert, animated: true)
        }
    }
    
}
