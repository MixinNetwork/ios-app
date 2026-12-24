import UIKit
import MixinClient

class RecentAppsViewController: UIViewController {
    
    @IBOutlet weak var scrollView: UIScrollView!
    @IBOutlet weak var contentView: UIView!
    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var collectionLayout: UICollectionViewFlowLayout!
    
    @IBOutlet weak var collectionViewHeightConstraint: NSLayoutConstraint!
    
    private let cellCountPerRow = 4
    private let maxRowCount = 2
    private let cellMinWidth: CGFloat = 60
    
    var client: MixinClient?
    
    private var loadTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var loadedIDs: [String]?
    
    private var users = [UserItem]()
    private var needsReload = true
    
    deinit {
        eventsTask?.cancel()
        loadTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.delegate = self
        collectionView.dataSource = self
        collectionView.delegate = self
        eventsTask = Task { [weak self] in
            guard let client = self?.client else {
                return
            }
            for await event in await client.events() {
                switch event {
                case .usersUpdated(let ids):
                    if self?.loadedIDs?.contains(where: ids.contains) == true {
                        self?.needsReload = true
                        self?.reloadIfNeeded()
                    }
                default:
                    break
                }
            }
        }
        reloadIfNeeded()
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let cellsWidth = cellMinWidth * CGFloat(cellCountPerRow)
        let totalSpacing = view.bounds.width - cellsWidth
        let spacing = floor(totalSpacing / CGFloat(cellCountPerRow + 1))
        collectionLayout.itemSize = CGSize(width: cellMinWidth + spacing, height: 109)
        collectionLayout.sectionInset = UIEdgeInsets(top: 0, left: spacing / 2, bottom: 0, right: spacing / 2)
    }
    
    @IBAction func hideSearchAction() {
        (parent as? HomeAggregatedSearchViewController)?.homeViewController?.cancelSearching(self)
    }
    
    func reloadIfNeeded() {
        guard let client, isViewLoaded else {
            return
        }
        let ids = Array(client.userDefaults.user[.recentlyUsedAppIDs].prefix(maxRowCount * cellCountPerRow))
        guard needsReload || loadedIDs != ids else {
            return
        }
        loadedIDs = ids
        needsReload = false
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            do {
                let users = try await client.users.appUsers(ids: ids)
                try Task.checkCancellation()
                self?.reload(users: users)
            } catch {
                if !Task.isCancelled {
                    self?.needsReload = true
                }
            }
        }
    }
    
    private func reload(users: [UserItem]) {
        self.users = users
        contentView.isHidden = users.isEmpty
        if !users.isEmpty {
            let lineCount = users.count > cellCountPerRow ? 2 : 1
            let height = collectionLayout.itemSize.height * CGFloat(lineCount)
            collectionViewHeightConstraint.constant = height
            collectionView.reloadData()
            view.layoutIfNeeded()
        }
    }
    
}

extension RecentAppsViewController: UIGestureRecognizerDelegate {
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let location = gestureRecognizer.location(in: scrollView)
        return !contentView.frame.contains(location)
    }
    
}

extension RecentAppsViewController: UIScrollViewDelegate {
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView == self.scrollView else {
            return
        }
        if scrollView.panGestureRecognizer.velocity(in: scrollView).y < 0 {
            hideSearchAction()
        }
    }
    
}

extension RecentAppsViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return users.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.recent_app, for: indexPath)!
        cell.imageView.setImage(with: users[indexPath.row])
        cell.label.text = users[indexPath.row].fullName
        return cell
    }
    
}

extension RecentAppsViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let parent = parent as? HomeAggregatedSearchViewController else {
            return
        }
        parent.openRecentApp(users[indexPath.row])
    }
    
}
