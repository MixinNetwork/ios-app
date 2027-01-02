import MixinStorage

extension UserStore.ConversationsTable {
    
    public func fetchList(
        circleID: String?,
        limit: Int?,
    ) async throws(Executor.DatabaseFailure) -> sending (items: [ConversationItem], hasUnreadOutsideCircle: Bool) {
        try await database.readChat {
            try $0.conversationList(ConversationItem.self, circleID: circleID, limit: limit)
        }
    }
    
    public func search(
        keyword: String,
        limit: Int?,
    ) async throws(Executor.DatabaseFailure) -> sending [ConversationItem] {
        try await database.readChat {
            try $0.searchConversations(ConversationItem.self, keyword: keyword, limit: limit)
        }
    }
    
    public func fetchItem(id: String) async throws(Executor.DatabaseFailure) -> sending ConversationItem? {
        try await database.readChat { try $0.conversation(ConversationItem.self, id: id) }
    }
    
}
