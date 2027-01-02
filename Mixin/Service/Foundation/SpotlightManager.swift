import UIKit
import CoreSpotlight
import MobileCoreServices
import MixinClient

@MainActor
final class SpotlightManager: NSObject {
    
    private enum State {
        static let none = Data([0x00])
        static let finished = Data([0x01])
    }
    
    static let shared = SpotlightManager()
    
    static var isAvailable: Bool {
        CSSearchableIndex.isIndexingAvailable()
    }
    
    private let index = CSSearchableIndex(name: "one.mixin.messenger")
    
    private weak var client: MixinClient?
    private var observation: Task<Void, Never>?
    
    override init() {
        super.init()
        index.indexDelegate = self
    }
    
    func canContinue(activity: NSUserActivity) -> Bool {
        activity.activityType == CSSearchableItemActionType
    }
    
    func contiune(activity: NSUserActivity) {
        guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let client else {
            return
        }
        Task {
            guard let user = try? await client.users.fetchItem(id: id),
                  self.client === client,
                  let home = UIApplication.shared.homeContainerViewController else {
                return
            }
            if let presented = home.presentedViewController {
                if let profile = presented as? UserProfileViewController, profile.user.userId == id {
                    return
                }
                presented.dismiss(animated: true) {
                    home.presentUserProfile(user, refresh: true)
                }
            } else {
                home.presentUserProfile(user, refresh: true)
            }
        }
    }
    
    func indexIfNeeded(client: MixinClient) {
        guard self.client !== client else {
            return
        }
        observation?.cancel()
        self.client = client
        observation = Task {
            let events = await client.events()
            do {
                if try await index.fetchLastClientState() != State.finished {
                    await reindex(userIDs: nil)
                }
            } catch {
                client.logs.general.warning(category: "Spotlight", message: "Read index state: \(error)")
            }
            for await event in events {
                switch event {
                case .usersUpdated(let ids):
                    await reindex(userIDs: ids)
                default:
                    break
                }
            }
            if self.client === client, !Task.isCancelled {
                self.client = nil
                deleteAllIndexedItems()
            }
        }
    }
    
    func deleteAllIndexedItems() {
        index.beginBatch()
        index.deleteAllSearchableItems(completionHandler: nil)
        index.endBatch(withClientState: State.none) { error in
            if let error {
                MixinLogger.debug(category: "Spotlight", message: "Delete items: \(error)")
            }
        }
    }
    
    private func reindex(userIDs: [String]?) async {
        guard let client else {
            return
        }
        do {
            let users = try await client.users.searchableApps(
                userIDs: userIDs,
                recentAppIDs: client.userDefaults.user[.recentlyUsedAppIDs],
            )
            guard self.client === client, !Task.isCancelled else {
                return
            }
            let items = users.compactMap(searchableItem(user:))
            index.beginBatch()
            if let userIDs {
                let removed = Set(userIDs).subtracting(items.map(\.uniqueIdentifier))
                index.deleteSearchableItems(withIdentifiers: Array(removed), completionHandler: nil)
            } else {
                index.deleteAllSearchableItems(completionHandler: nil)
            }
            index.indexSearchableItems(items, completionHandler: nil)
            index.endBatch(withClientState: State.finished) { error in
                if let error {
                    client.logs.general.warning(category: "Spotlight", message: "Index apps: \(error)")
                }
            }
        } catch {
            if !MixinClientError.isLifecycleInterruption(error) {
                client.logs.general.warning(category: "Spotlight", message: "Load apps: \(error)")
            }
        }
    }
    
    private func searchableItem(user: User) -> CSSearchableItem? {
        guard let name = user.fullName else {
            return nil
        }
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = name
        attributes.keywords = [name]
        if let biography = user.biography {
            attributes.contentDescription = biography
        }
        if let avatarUrl = user.avatarURL {
            attributes.thumbnailURL = URL(string: avatarUrl)
        }
        return CSSearchableItem(uniqueIdentifier: user.userID, domainIdentifier: "app", attributeSet: attributes)
    }
    
}

extension SpotlightManager: CSSearchableIndexDelegate {
    
    nonisolated func searchableIndex(
        _ searchableIndex: CSSearchableIndex,
        reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void,
    ) {
        Task { @MainActor in
            await reindex(userIDs: nil)
            acknowledgementHandler()
        }
    }
    
    nonisolated func searchableIndex(
        _ searchableIndex: CSSearchableIndex,
        reindexSearchableItemsWithIdentifiers identifiers: [String],
        acknowledgementHandler: @escaping () -> Void,
    ) {
        Task { @MainActor in
            await reindex(userIDs: identifiers)
            acknowledgementHandler()
        }
    }
    
}
