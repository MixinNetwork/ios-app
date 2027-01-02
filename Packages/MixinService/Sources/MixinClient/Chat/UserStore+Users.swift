import MixinStorage

extension UserStore.UsersTable {
    
    public func fetchItem(id: String) async throws(Executor.DatabaseFailure) -> UserItem? {
        try await database.readChat { try $0.user(UserItem.self, id: id) }
    }
    
    public func fetchItems(ids: [String]) async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.users(UserItem.self, ids: ids) }
    }
    
    public func searchContacts(keyword: String, limit: Int?) async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.searchContacts(UserItem.self, keyword: keyword, limit: limit) }
    }
    
    public func appUsers(keyword: String, limit: Int?) async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.appUsers(UserItem.self, keyword: keyword, limit: limit) }
    }
    
    public func appUsers(ids: [String]) async throws(Executor.DatabaseFailure) -> [UserItem] {
        let users = try await database.readChat { try $0.appUsers(UserItem.self, ids: ids) }
        let byID = Dictionary(uniqueKeysWithValues: users.map { ($0.userId, $0) })
        return ids.compactMap { byID[$0] }
    }
    
    public func fetchBlockedUsers() async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.blockedUsers(UserItem.self) }
    }
    
    public func fetchContactItems() async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat { try $0.contacts(UserItem.self) }
    }
    
    public func fetchMentionCandidates(
        conversationID: String,
        userID: String,
        keyword: String?,
        since: String,
    ) async throws(Executor.DatabaseFailure) -> [UserItem] {
        try await database.readChat {
            try $0.mentionCandidates(
                UserItem.self,
                conversationID: conversationID,
                userID: userID,
                keyword: keyword,
                since: since,
            )
        }
    }
    
}
