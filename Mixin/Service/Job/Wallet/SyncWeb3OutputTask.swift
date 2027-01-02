import Foundation
import MixinClient

struct SyncWeb3OutputTask: WalletTask {
    
    let walletID: String
    let assetID: String
    
    var key: String {
        "sync-web3-output-\(walletID)-\(assetID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        guard let wallet = try await store.wallets.wallet(id: walletID) else {
            // The wallet may be deleted before this task runs
            return
        }
        switch wallet.category.knownCase {
        case .classic, .importedMnemonic, .importedPrivateKey:
            break
        case .watchAddress, .none:
            assertionFailure("Check wallet category before submitting this task")
            return
        }
        let chainID = assetID == AssetID.btc ? ChainID.bitcoin : ChainID.pearl
        guard let address = try await store.addresses.address(walletID: walletID, chainID: chainID) else {
            return
        }
        let outputs = try await session.route.web3.walletOutputs(assetID: assetID, address: address.destination)
        try Task.checkCancellation()
        try await store.outputs.replaceUnspentOutputs(
            walletID: walletID,
            address: address.destination,
            assetID: assetID,
            outputs: outputs.filter { $0.decimalAmount > 0 },
        )
    }
    
}
