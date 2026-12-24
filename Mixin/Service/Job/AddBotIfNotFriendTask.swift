import Foundation
import MixinClient

struct AddBotIfNotFriendTask: ManagedTask {
    
    let key: String
    let priority: TaskPriority = .utility
    let requirements: TaskRequirements = [.network, .database, .keychain]
    let retryPolicy = ManagedTaskQueue.RetryPolicy(
        maxAttempts: nil,
        shouldRetry: { ($0 as? HTTPClient.HTTPClientError)?.worthRetrying == true },
    )
    
    private let userID: String
    
    init(userID: String) {
        self.userID = userID
        self.key = "add-bot-if-not-friend-\(userID)"
    }
    
    func run(in session: SignedInSession) async throws {
        guard UUID(uuidString: userID) != nil else {
            assertionFailure("Invalid user ID")
            return
        }
        let client = session.client
        let relationship = try await client.users.fetch(id: userID)?.relationship
        guard relationship != User.Relationship.me.rawValue, relationship != User.Relationship.friend.rawValue else {
            return
        }
        try Task.checkCancellation()
        let bot = try await client.http.addContact(userID: userID)
        try Task.checkCancellation()
        try await client.users.upsertProfiles([bot])
    }
    
}
