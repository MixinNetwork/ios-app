import Foundation
import MixinClient

struct ReloadSafeWalletsTask: WalletTask {
    
    static let didUpdateNotification = Notification.Name("one.mixin.messenger.ReloadSafeWalletsJob.Update")
    static let failedToUpdateNotification = Notification.Name("one.mixin.messenger.ReloadSafeWalletsJob.Failed")
    
    let key = "reload-safewallets"
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let client = session.client
        do {
            let accounts = try await client.http.safeAccounts()
            let allAssetIDs = Set(accounts.flatMap(\.assets).map(\.mixinAssetID))
            var tokenTemplates = try await store.tokens.tokens(assetIDs: Array(allAssetIDs))
            let missingAssetIDs = allAssetIDs.subtracting(tokenTemplates.keys)
            if !missingAssetIDs.isEmpty {
                let missingTokens = try await client.http.safeTokens(ids: missingAssetIDs)
                for token in missingTokens {
                    tokenTemplates[token.assetID] = Web3Token(
                        walletID: "",
                        assetID: token.assetID,
                        chainID: token.chainID,
                        assetKey: token.assetKey,
                        kernelAssetID: token.kernelAssetID,
                        symbol: token.symbol,
                        name: token.name,
                        precision: token.precision,
                        iconURL: token.iconURL,
                        amount: "0",
                        usdPrice: token.usdPrice,
                        usdChange: token.usdChange,
                        level: Web3Reputation.Level.unknown.rawValue,
                    )
                }
            }
            
            var wallets: [SafeWallet] = []
            var tokens: [Web3Token] = []
            for account in accounts {
                guard let wallet = SafeWallet(account: account) else {
                    continue
                }
                let accountTokens = account.assets.compactMap { asset in
                    if let template = tokenTemplates[asset.mixinAssetID] {
                        Web3Token(
                            token: template,
                            replacingWalletID: account.accountID,
                            amount: asset.balance,
                            usdPrice: asset.usdPrice,
                        )
                    } else {
                        nil
                    }
                }
                wallets.append(wallet)
                tokens.append(contentsOf: accountTokens)
            }
            try Task.checkCancellation()
            try await store.safeWallets.replace(wallets: wallets, tokens: tokens)
            await MainActor.run {
                NotificationCenter.default.post(name: Self.didUpdateNotification, object: client)
            }
        } catch {
            if !MixinClientError.isLifecycleInterruption(error) {
                await MainActor.run {
                    NotificationCenter.default.post(name: Self.failedToUpdateNotification, object: client)
                }
            }
            throw error
        }
    }
    
}
