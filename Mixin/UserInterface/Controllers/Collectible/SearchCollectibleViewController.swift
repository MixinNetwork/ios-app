import UIKit
import MixinClient

final class SearchCollectibleViewController: UIViewController, SearchNavigationAnimating {
    
    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var collectionViewLayout: LeftAlignedCollectionViewFlowLayout!
    
    private let session: SignedInSession
    private let searchBoxView = SearchBoxView()
    private let interitemSpacing: CGFloat = 15
    
    private var searchTask: Task<Void, Never>?
    private var lastLayoutWidth: CGFloat?
    private var searchResults: [InscriptionOutput] = []
    private var lastKeyword: String?
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.searchCollectibleView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        searchBoxView.textField.placeholder = R.string.localizable.search_placeholder_collectible()
        searchBoxView.textField.addTarget(self, action: #selector(searchKeyword(_:)), for: .editingChanged)
        navigationItem.hidesBackButton = true
        navigationItem.standardAppearance = .backgroundColored
        navigationItem.scrollEdgeAppearance = .backgroundColored
        navigationItem.compactAppearance = .backgroundColored
        navigationItem.compactScrollEdgeAppearance = .backgroundColored
        navigationItem.titleView = searchBoxView
        navigationItem.rightBarButtonItem = .cancelSearch(
            target: self,
            action: #selector(cancelSearching(_:))
        )
        
        collectionViewLayout.minimumInteritemSpacing = interitemSpacing
        collectionViewLayout.minimumLineSpacing = 15
        collectionViewLayout.sectionInset = UIEdgeInsets(top: 20, left: 20, bottom: 0, right: 20)
        collectionView.register(R.nib.collectibleCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(dismissSearch),
            name: dismissSearchNotification,
            object: nil,
        )
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let width = view.bounds.width
        - view.safeAreaInsets.horizontal
        - collectionViewLayout.sectionInset.horizontal
        if lastLayoutWidth != width {
            lastLayoutWidth = width
            let itemWidth = floor((width - interitemSpacing) / 2)
            let itemHeight = ceil(itemWidth / 160 * 216)
            collectionViewLayout.itemSize = CGSize(width: itemWidth, height: itemHeight)
            collectionViewLayout.invalidateLayout()
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isMovingToParent {
            searchBoxView.textField.becomeFirstResponder()
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        searchBoxView.textField.resignFirstResponder()
    }
    
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            cancelSearchOperations()
        }
    }
    
    @IBAction func cancelSearching(_ sender: Any) {
        navigationController?.popViewController(animated: true)
    }
    
    @objc private func dismissSearch() {
        guard let navigationController else {
            return
        }
        let viewControllers = navigationController.viewControllers.filter { $0 !== self }
        guard viewControllers.count != navigationController.viewControllers.count else {
            return
        }
        navigationController.setViewControllers(viewControllers, animated: false)
    }
    
    @objc private func searchKeyword(_ sender: Any) {
        guard let keyword = searchBoxView.spacesTrimmedText?.lowercased() else {
            cancelSearchOperations()
            lastKeyword = nil
            searchBoxView.isBusy = false
            reloadData(with: [])
            return
        }
        guard keyword != lastKeyword else {
            searchBoxView.isBusy = false
            return
        }
        cancelSearchOperations()
        searchTask = Task { [weak self, session] in
            do {
                try await Task.sleep(for: .milliseconds(200))
                let searchResults = try await session.client.inscriptionOutputs(
                    hash: nil,
                    keyword: keyword,
                    limit: nil,
                )
                try Task.checkCancellation()
                guard let self else {
                    return
                }
                self.lastKeyword = keyword
                self.reloadData(with: searchResults)
                self.searchBoxView.isBusy = false
            } catch is CancellationError {
                return
            } catch {
                session.client.logs.reportWalletError(error, category: "SearchCollectibleViewController")
                self?.searchBoxView.isBusy = false
            }
        }
        searchBoxView.isBusy = true
    }
    
    private func cancelSearchOperations() {
        searchTask?.cancel()
        searchTask = nil
    }
    
    private func reloadData(with searchResults: [InscriptionOutput]) {
        self.searchResults = searchResults
        collectionView.reloadData()
        collectionView.checkEmpty(dataCount: searchResults.count,
                                  text: R.string.localizable.no_results(),
                                  photo: R.image.emptyIndicator.ic_search_result()!)
    }
    
}

extension SearchCollectibleViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        searchResults.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.collectible, for: indexPath)!
        let item = searchResults[indexPath.item]
        cell.render(item: item)
        return cell
    }
    
}

extension SearchCollectibleViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let item = searchResults[indexPath.item]
        let preview = InscriptionViewController(session: session, output: item)
        navigationController?.pushViewController(preview, animated: true)
    }
    
}
