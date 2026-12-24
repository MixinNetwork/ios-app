import MixinStorage

extension UserStore.ParticipantsTable {
    
    public func fetchUserItems(conversationID: String) async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.participants(UserItem.self, conversationID: conversationID) }
    }
    
}
