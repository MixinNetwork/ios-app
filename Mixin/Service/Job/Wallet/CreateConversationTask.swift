import Foundation
import MixinClient

struct CreateConversationTask: WalletTask {
    
    let conversationID: String
    
    var key: String {
        "wallet-conversation-\(conversationID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        try await client.withMessaging { try await $0.createPendingConversation(conversationID: conversationID) }
    }
    
}
