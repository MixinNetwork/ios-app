import Foundation
import MixinClient

struct SaveWeb3TokenTask: WalletTask {
    
    let walletID: String
    let assetID: String
    
    var key: String {
        "save-web3token-\(walletID)-\(assetID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let client = session.client
        let token = try await client.http.safeToken(id: assetID)
        try Task.checkCancellation()
        let amount = try await store.tokens.amount(walletID: walletID, assetID: assetID)
        let item = Web3Token(
            walletID: walletID,
            assetID: token.assetID,
            chainID: token.chainID,
            assetKey: token.assetKey,
            kernelAssetID: token.kernelAssetID,
            symbol: token.symbol,
            name: token.name,
            precision: token.precision,
            iconURL: token.iconURL,
            amount: amount ?? "0",
            usdPrice: token.usdPrice,
            usdChange: token.usdChange,
            level: Web3Reputation.Level.unknown.rawValue,
        )
        try await store.tokens.save(tokens: [item], zeroOutOthers: false)
    }
    
}
