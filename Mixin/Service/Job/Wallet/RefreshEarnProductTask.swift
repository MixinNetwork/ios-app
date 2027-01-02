import Foundation
import MixinClient

struct RefreshEarnProductTask: WalletTask {
    
    enum UserInfoKey {
        static let products = "p"
    }
    
    static let didUpdateNotification = Notification.Name("one.mixin.messenger.RefreshEarnProduct.Update")
    
    let key = "refresh-earn-products"
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        let products = try await session.earn.products()
        try Task.checkCancellation()
        try await client.properties.set(jsonObject: products, forKey: .earnProducts)
        await MainActor.run {
            NotificationCenter.default.post(
                name: Self.didUpdateNotification,
                object: client,
                userInfo: [UserInfoKey.products: products],
            )
        }
    }
    
}
