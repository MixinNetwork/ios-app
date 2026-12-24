import Foundation
import MixinClient

@MainActor
final class BadgeManager {
    
    static let viewedNotification = Notification.Name("one.mixin.messenger.BadgeManager.Viewed")
    static let identifierUserInfoKey = "i"
    
    private let client: MixinClient
    
    private var viewed: Set<BadgeIdentifier> = []
    private var pendingWrite: Task<Void, Never>?
    
    init(client: MixinClient) {
        self.client = client
    }
    
    func load() async {
        do {
            viewed = try await client.properties.viewedBadges()
        } catch {
            if !MixinClientError.isLifecycleInterruption(error) {
                client.logs.general.error(category: "BadgeManager", message: String(describing: error))
            }
        }
    }
    
    func hasViewed(_ identifier: BadgeIdentifier) -> Bool {
        viewed.contains(identifier)
    }
    
    func markViewed(_ identifier: BadgeIdentifier) {
        guard viewed.insert(identifier).inserted else {
            return
        }
        persist { properties in
            try await properties.set(true, forKey: identifier.propertyKey)
        }
        NotificationCenter.default.post(
            name: Self.viewedNotification,
            object: self,
            userInfo: [Self.identifierUserInfoKey: identifier],
        )
    }
    
    func resetAll() {
        viewed.removeAll()
        persist { properties in
            try await properties.resetViewedBadges()
        }
    }
    
    // A reset must not race a previous mark or erase a subsequent one.
    private func persist(
        _ update: @escaping @Sendable (UserStore.PropertiesTable<MixinClient>) async throws -> Void,
    ) {
        pendingWrite = Task { [pendingWrite, client] in
            await pendingWrite?.value
            do {
                try await update(client.properties)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "BadgeManager", message: String(describing: error))
                }
            }
        }
    }
    
}
