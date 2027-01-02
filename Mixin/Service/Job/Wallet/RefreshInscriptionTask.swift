import Foundation
import MixinClient

struct RefreshInscriptionTask: WalletTask {
    
    enum UserInfoKey {
        static let item = "i"
        static let snapshotID = "s"
    }
    
    static let didFinishNotification = Notification.Name("one.mixin.service.RefreshInscirption")
    
    let hash: String
    
    var key: String {
        "refresh-inscription-\(hash)"
    }
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        try await client.withMessaging { engine in
            try await engine.refreshInscription(hash: hash)
        }
        let item = try await client.inscriptions.item(hash: hash)
        var userInfo: [String: Any]?
        if let item {
            userInfo = [UserInfoKey.item: item]
        }
        await MainActor.run {
            NotificationCenter.default.post(name: Self.didFinishNotification, object: client, userInfo: userInfo)
        }
    }
    
}
