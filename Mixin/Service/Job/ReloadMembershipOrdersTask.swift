import MixinClient

struct ReloadMembershipOrdersTask: ManagedTask {
    
    let key = "reload-membership-orders"
    let priority: TaskPriority = .utility
    let requirements: TaskRequirements = [.network, .database, .keychain]
    let retryPolicy: ManagedTaskQueue.RetryPolicy = .none
    
    func run(in session: SignedInSession) async throws {
        let orders = try await session.client.http.membershipOrders()
        try await session.client.storeMembershipOrders(orders)
    }
    
}
