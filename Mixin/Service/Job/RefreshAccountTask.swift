import MixinClient

struct RefreshAccountTask: ManagedTask {
    
    let key = "refresh-account"
    let priority: TaskPriority = .utility
    let requirements: TaskRequirements = [.network, .database, .keychain]
    let retryPolicy: ManagedTaskQueue.RetryPolicy = .none
    
    func run(in session: SignedInSession) async throws {
        try await session.client.refreshAccount()
    }
    
}
