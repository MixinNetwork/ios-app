import MixinClient

extension HTTPClient {
    
    func membershipPlans() async throws(HTTPClientError) -> SafeMembership {
        try await request(method: .get, path: "/safe/membership/plans")
    }
    
    func postMembershipOrder(detail: SafeMembership.PlanDetail) async throws(HTTPClientError) -> MembershipOrder {
        try await request(
            method: .post,
            path: "/safe/membership/orders",
            body: [
                "category": "SUB",
                "plan": detail.plan.rawValue,
                "amount": detail.amount,
                "source": "app_store",
                "fiat_source": "app_store",
                "subscription_id": detail.appleSubscriptionID,
            ],
        )
    }
    
    func cancelMembershipOrder(id: String) async throws(HTTPClientError) -> MembershipOrder {
        try await request(method: .post, path: "/safe/membership/orders/\(id)/cancel")
    }
    
    func membershipOrder(id: String) async throws(HTTPClientError) -> MembershipOrder {
        try await request(method: .get, path: "/safe/membership/orders/\(id)")
    }
    
    func membershipOrders() async throws(HTTPClientError) -> [MembershipOrder] {
        try await request(method: .get, path: "/safe/membership/orders")
    }
    
}
