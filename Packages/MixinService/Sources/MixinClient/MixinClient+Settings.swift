import Foundation
import MixinStorage
import MixinTransport

extension MixinClient {
    
    public static let membershipOrdersDidChange = Notification.Name("one.mixin.service.MembershipOrderDAO.Update")
    
    public func storeMembershipOrders(_ orders: [MembershipOrder]) async throws {
        guard !orders.isEmpty else {
            return
        }
        try Task.checkCancellation()
        try await saveMembershipOrders(orders)
        await MainActor.run {
            NotificationCenter.default.post(name: Self.membershipOrdersDidChange, object: self)
        }
    }
    
    public func provisioningSecret(publicKey: String) async throws -> String {
        let runtime = try await waitForActiveRuntime()
        let code = try await runtime.http.provisioningCode()
        try Task.checkCancellation()
        return try await runtime.signalEngine.provisioningSecret(sessionID: sessionID, code: code, publicKey: publicKey)
    }
    
}
