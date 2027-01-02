import Foundation
import MixinClient

@MainActor
final class PrivacyWalletPendingDepositObserver {
    
    @MainActor
    protocol Delegate: AnyObject {
        
        func privacyWalletPendingDepositObserver(
            _ observer: PrivacyWalletPendingDepositObserver,
            didUpdateWith tokens: [MixinToken],
            snapshots: [SafeSnapshot]
        )
        
    }
    
    weak var delegate: Delegate?
    
    private let client: MixinClient
    private var reloadTask: Task<Void, Never>?
    
    init(client: MixinClient) {
        self.client = client
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadPendingDeposits),
            name: UTXOService.balanceDidUpdateNotification,
            object: nil
        )
    }
    
    deinit {
        reloadTask?.cancel()
    }
    
    @objc func reloadPendingDeposits() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self, client] in
            do {
                let cached = try await client.pendingSnapshots()
                let cachedTokens = try await client.tokens(with: Set(cached.map(\.assetID)))
                try Task.checkCancellation()
                if let self {
                    self.delegate?.privacyWalletPendingDepositObserver(self, didUpdateWith: cachedTokens, snapshots: cached)
                }
                let deposits = try await client.http.safePendingDeposits(assetID: nil)
                try Task.checkCancellation()
                let snapshots = try await client.pendingSnapshots(
                    from: deposits,
                    token: nil,
                    userID: client.userID,
                )
                let ids = Set(snapshots.map(\.assetID))
                let missing = try await client.missingAssetIDs(in: ids)
                if !missing.isEmpty {
                    do {
                        let tokens = try await client.http.safeTokens(ids: missing)
                        try await client.tokens.save(tokens)
                    } catch {
                        guard !MixinClientError.isLifecycleInterruption(error) else {
                            return
                        }
                    }
                }
                try Task.checkCancellation()
                try await client.replaceSnapshots(pendingFor: nil, with: snapshots)
                guard !cached.isEmpty || !snapshots.isEmpty else {
                    return
                }
                let tokens = try await client.tokens(with: ids)
                try Task.checkCancellation()
                if let self {
                    self.delegate?.privacyWalletPendingDepositObserver(self, didUpdateWith: tokens, snapshots: snapshots)
                }
            } catch {
                client.logs.reportWalletError(error, category: "PrivacyWalletPendingDepositObserver")
            }
        }
    }
    
}
