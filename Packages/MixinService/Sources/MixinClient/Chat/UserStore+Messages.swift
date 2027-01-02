import MixinStorage

extension UserStore.MessagesTable {
    
    public func fetchItem(id: String) async throws(Executor.DatabaseFailure) -> sending MessageItem? {
        try await database.readChat { try $0.message(MessageItem.self, id: id) }
    }
    
    public func fetchItem(
        id: String,
        transcriptID: String?,
    ) async throws(Executor.DatabaseFailure) -> sending MessageItem? {
        if let transcriptID {
            return try await database.transcriptMessages.fetchItems(id: transcriptID, messageID: id).first
        }
        return try await fetchItem(id: id)
    }
    
    public func fetchItems(
        conversationID: String,
        anchorID: String?,
        older: Bool,
        limit: Int,
        categories: [String],
    ) async throws(Executor.DatabaseFailure) -> sending [MessageItem] {
        try await database.readChat {
            try $0.messages(
                MessageItem.self,
                conversationID: conversationID,
                anchorID: anchorID,
                older: older,
                limit: limit,
                categories: categories,
            )
        }
    }
    
    public func fetchGalleryItems(
        conversationID: String,
        userID: String,
        anchorID: String?,
        count: Int,
    ) async throws(Executor.DatabaseFailure) -> sending [MessageItem] {
        try await database.readChat {
            try $0.gallery(
                MessageItem.self,
                conversationID: conversationID,
                userID: userID,
                anchorID: anchorID,
                count: count,
            )
        }
    }
    
}
