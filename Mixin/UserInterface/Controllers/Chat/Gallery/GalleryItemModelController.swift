import MixinClient
import MessagingEngine
import UIKit

@MainActor
final class GalleryItemModelController: NSObject {
    
    enum Direction {
        case forward
        case backward
    }
    
    weak var galleryViewController: GalleryViewController?
    
    var direction = Direction.forward
    var conversationId: String? {
        didSet {
            didLoadEarliestItem = false
            didLoadLatestItem = false
        }
    }
    
    private let fetchItemsCount = 20
    let client: MixinClient
    private let pageSize = UIScreen.main.bounds.size
    
    private var eventTask: Task<Void, Never>?
    private var items = [GalleryItem]()
    private var reusableImageViewControllers = Set<GalleryImageItemViewController>()
    private var reusableVideoViewControllers = Set<GalleryVideoItemViewController>()
    private var didLoadEarliestItem = false
    private var didLoadLatestItem = false
    private var isLoadingBefore = false
    private var isLoadingAfter = false
    
    init(client: MixinClient) {
        self.client = client
        super.init()
        eventTask = Task { @MainActor [weak self, client] in
            for await event in await client.events() {
                guard !Task.isCancelled else {
                    return
                }
                self?.conversationDidChange(event)
            }
        }
    }
    
    deinit {
        eventTask?.cancel()
    }
    
    func dequeueReusableViewController(with items: [GalleryItem], index: Int) -> GalleryItemViewController {
        self.items = items
        fetchMoreItemsAfter()
        fetchMoreItemsBefore()
        return dequeueReusableViewController(of: index)!
    }
    
    func dequeueReusableViewController(of index: Int) -> GalleryItemViewController? {
        guard index >= 0 && index < items.count else {
            return nil
        }
        let item = items[index]
        let viewController: GalleryItemViewController
        
        switch item.category {
        case .image:
            if let vc = reusableImageViewControllers.first(where: { $0.isReusable }) {
                viewController = vc
            } else {
                let vc = GalleryImageItemViewController(client: client)
                reusableImageViewControllers.insert(vc)
                viewController = vc
            }
        case .video, .live:
            if let vc = reusableVideoViewControllers.first(where: { $0.isReusable }) {
                viewController = vc
            } else {
                let vc = GalleryVideoItemViewController(client: client)
                reusableVideoViewControllers.insert(vc)
                viewController = vc
            }
        }
        
        viewController.galleryViewController = galleryViewController
        viewController.prepareForReuse()
        viewController.item = item
        
        return viewController
    }
    
    private func conversationDidChange(_ event: MessagingEvent) {
        switch event {
        case let .messageMediaStatusUpdated(id, _, _, _):
            updateMessage(messageId: id, transcriptID: nil)
        case let .transcriptMediaStatusUpdated(transcriptID, id, _, _):
            updateMessage(messageId: id, transcriptID: transcriptID)
        case let .messageRecalled(id, _, _):
            removeItem(messageId: id)
        case let .messagesExpired(_, ids),
             let .messagesDeleted(_, ids):
            ids.forEach { removeItem(messageId: $0) }
        default:
            break
        }
    }
    
    private func fetchMoreItemsBefore() {
        guard let conversationId = conversationId else {
            return
        }
        guard !didLoadEarliestItem && !isLoadingBefore else {
            return
        }
        guard let location = items.first else {
            return
        }
        isLoadingBefore = true
        let fetchItemsCount = self.fetchItemsCount
        Task { [weak self, client] in
            let items = await GalleryItem.load(
                client: client,
                conversationID: conversationId,
                location: location,
                count: -fetchItemsCount,
            )
            DispatchQueue.main.async {
                guard let weakSelf = self, weakSelf.conversationId == conversationId else {
                    return
                }
                weakSelf.items.insert(contentsOf: items, at: 0)
                weakSelf.didLoadEarliestItem = items.count < fetchItemsCount
                weakSelf.isLoadingBefore = false
                weakSelf.galleryViewController?.modelController(weakSelf, didLoadItemsBefore: location)
            }
        }
    }
    
    private func fetchMoreItemsAfter() {
        guard let conversationId = conversationId else {
            return
        }
        guard !didLoadLatestItem && !isLoadingAfter else {
            return
        }
        guard let location = items.last else {
            return
        }
        isLoadingAfter = true
        let fetchItemsCount = self.fetchItemsCount
        Task { [weak self, client] in
            let items = await GalleryItem.load(
                client: client,
                conversationID: conversationId,
                location: location,
                count: fetchItemsCount,
            )
            DispatchQueue.main.async {
                guard let weakSelf = self, weakSelf.conversationId == conversationId else {
                    return
                }
                weakSelf.items.append(contentsOf: items)
                weakSelf.didLoadLatestItem = items.count < fetchItemsCount
                weakSelf.isLoadingAfter = false
                weakSelf.galleryViewController?.modelController(weakSelf, didLoadItemsAfter: location)
            }
        }
    }
    
    private func reusableViewController(of messageId: String) -> GalleryItemViewController? {
        return reusableImageViewControllers.first(where: { $0.item?.messageId == messageId })
            ?? reusableVideoViewControllers.first(where: { $0.item?.messageId == messageId })
    }
    
    private func updateMessage(messageId: String, transcriptID: String?) {
        guard items.contains(where: { $0.messageId == messageId && $0.transcriptId == transcriptID }) else {
            return
        }
        Task { [weak self, client] in
            guard let message = try? await client.messages.fetchItem(
                id: messageId,
                transcriptID: transcriptID,
            ),
                  let item = GalleryItem(transcriptId: transcriptID, message: message, attachments: client.attachments)
            else {
                return
            }
            DispatchQueue.main.async {
                guard let weakSelf = self else {
                    return
                }
                guard let index = weakSelf.items.firstIndex(where: { $0.messageId == message.messageId && $0.transcriptId == transcriptID }) else {
                    return
                }
                let previousItem = weakSelf.items[index]
                weakSelf.items[index] = item
                if let vc = weakSelf.reusableViewController(of: messageId), vc.item?.transcriptId == transcriptID {
                    vc.item = item
                    if previousItem.mediaStatus != .done && item.mediaStatus == .done, let controlView = (vc as? GalleryVideoItemViewController)?.controlView {
                        controlView.set(playControlsHidden: false, otherControlsHidden: true, animated: true)
                    }
                }
            }
        }
    }
    
    private func removeItem(messageId: String) {
        guard let index = items.firstIndex(where: { $0.messageId == messageId }) else {
            return
        }
        items.remove(at: index)
    }
    
    private func dequeueReusableViewController(before viewController: UIViewController) -> UIViewController? {
        guard let item = (viewController as? GalleryItemViewController)?.item, let index = items.firstIndex(of: item) else {
            return nil
        }
        if index <= 1 {
            fetchMoreItemsBefore()
        }
        return dequeueReusableViewController(of: index - 1)
    }
    
    private func dequeueReusableViewController(after viewController: UIViewController) -> UIViewController? {
        guard let item = (viewController as? GalleryItemViewController)?.item, let index = items.lastIndex(of: item) else {
            return nil
        }
        if index >= items.count - 2 {
            fetchMoreItemsAfter()
        }
        return dequeueReusableViewController(of: index + 1)
    }
    
}

extension GalleryItemModelController: UIPageViewControllerDataSource {
    
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        switch direction {
        case .forward:
            return dequeueReusableViewController(before: viewController)
        case .backward:
            return dequeueReusableViewController(after: viewController)
        }
    }
    
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        switch direction {
        case .forward:
            return dequeueReusableViewController(after: viewController)
        case .backward:
            return dequeueReusableViewController(before: viewController)
        }
    }
    
}
