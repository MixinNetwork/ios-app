import Foundation
import MixinClient

struct RefreshWeb3WalletTokenTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "refresh-web3token-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let tokens = try await session.route.web3.assets(walletID: walletID)
        try Task.checkCancellation()
        try await store.tokens.save(tokens: tokens, zeroOutOthers: true)
    }
    
}
