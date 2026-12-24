import MixinStorage

extension UserStore.AppsTable {
    
    public func fetch(id: String) async throws(Executor.DatabaseFailure) -> App? {
        try await database.readChat { try $0.app(App.self, id: id) }
    }
    
    public func fetch(userID: String) async throws(Executor.DatabaseFailure) -> App? {
        try await database.readChat { try $0.app(App.self, userID: userID) }
    }
    
    public func fetchBots(conversationID: String) async throws(Executor.DatabaseFailure) -> [App] {
        try await database.readChat { try $0.bots(App.self, conversationID: conversationID) }
    }
    
}
