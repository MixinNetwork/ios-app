import UIKit
import MixinClient

final class CollectibleCollectionViewController: UIViewController {
    
    private let session: SignedInSession
    private let collectionViewLayout = LeftAlignedCollectionViewFlowLayout()
    
    private var collection: InscriptionCollectionPreview
    private var collectionView: UICollectionView!
    private var lastLayoutWidth: CGFloat?
    private var token: MixinTokenItem?
    private var items: [InscriptionOutput] = []
    
    init(session: SignedInSession, collection: InscriptionCollectionPreview) {
        self.session = session
        self.collection = collection
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = R.color.background()
        
        collectionViewLayout.minimumInteritemSpacing = 15
        collectionViewLayout.minimumLineSpacing = 15
        collectionViewLayout.sectionInset = UIEdgeInsets(top: 10, left: 20, bottom: 0, right: 20)
        collectionViewLayout.headerReferenceSize = CGSize(width: view.bounds.width, height: 195)
        
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: collectionViewLayout)
        view.addSubview(collectionView)
        collectionView.backgroundColor = R.color.background()
        collectionView.snp.makeEdgesEqualToSuperview()
        self.collectionView = collectionView
        
        collectionView.register(R.nib.collectibleCell)
        collectionView.register(R.nib.collectibleCollectionHeaderView,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader)
        collectionView.dataSource = self
        collectionView.delegate = self
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(reloadData),
                                               name: UserStore.Outputs.didSignOutputNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(reloadData),
                                               name: UserStore.Outputs.didInsertInscriptionOutputsNotification,
                                               object: nil)
        reloadData()
        let collectionHash = collection.collectionHash
        Task { [weak self, session] in
            do {
                let response = try await session.client.http.safeInscriptionCollections(hash: collectionHash)
                let fetched = InscriptionCollection(
                    collectionHash: response.collectionHash,
                    supply: response.supply,
                    unit: response.unit,
                    symbol: response.symbol,
                    name: response.name,
                    iconURL: response.iconURL,
                    createdAt: response.createdAt,
                    updatedAt: response.updatedAt,
                    description: response.description,
                )
                try await session.client.inscriptions.save(collection: fetched)
                guard let self else {
                    return
                }
                self.collection = self.collection.replacing(
                    name: fetched.name,
                    description: fetched.description,
                )
                let headerView = self.collectionView.supplementaryView(
                    forElementKind: UICollectionView.elementKindSectionHeader,
                    at: IndexPath(item: 0, section: 0),
                )
                if let view = headerView as? CollectibleCollectionHeaderView {
                    view.load(token: self.token, collection: self.collection)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "CollectibleCollectionViewController")
            }
        }
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let width = view.bounds.width
        - view.safeAreaInsets.horizontal
        - collectionViewLayout.sectionInset.horizontal
        if lastLayoutWidth != width {
            lastLayoutWidth = width
            let itemWidth = floor((width - collectionViewLayout.minimumInteritemSpacing) / 2)
            let itemHeight = ceil(itemWidth / 160 * 216)
            collectionViewLayout.itemSize = CGSize(width: itemWidth, height: itemHeight)
            collectionViewLayout.headerReferenceSize = CGSize(width: view.bounds.width, height: 195)
            collectionViewLayout.invalidateLayout()
        }
    }
    
    @objc private func reloadData() {
        let collection = self.collection
        Task { [weak self, session] in
            do {
                let token = try await session.client.tokenItem(kernelAssetID: collection.asset)
                let items = try await session.client.allInscriptionOutputs(
                    collectionHash: collection.collectionHash,
                    sortedBy: .recent,
                    limit: nil,
                )
                guard let self else {
                    return
                }
                if items.isEmpty, let navigationController = self.navigationController {
                    let animated = navigationController.viewControllers.last == self
                    var viewControllers = navigationController.viewControllers
                    viewControllers.removeAll(where: { $0 == self })
                    navigationController.setViewControllers(viewControllers, animated: animated)
                } else {
                    self.token = token
                    self.items = items
                    self.collectionView.reloadData()
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "CollectibleCollectionViewController")
            }
        }
    }
    
}

extension CollectibleCollectionViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.collectible, for: indexPath)!
        let item = items[indexPath.item]
        cell.render(item: item)
        return cell
    }
    
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: R.reuseIdentifier.collectible_collection, for: indexPath)!
        view.load(token: token, collection: collection)
        return view
    }
    
}

extension CollectibleCollectionViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let preview = InscriptionViewController(session: session, output: items[indexPath.item])
        navigationController?.pushViewController(preview, animated: true)
    }
    
}
