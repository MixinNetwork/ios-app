import Foundation
import GRDB
import MixinClient

final class UTXOService: Sendable {
    
    static let balanceDidUpdateNotification = Notification.Name("one.mixin.services.UTXOService.BalanceDidUpdate")
    static let assetIDUserInfoKey = "aid"
    
    let database: any UserDatabaseExecutor
    let logger: MixinLogger
    
    private let calculateBalancePageCount = 200
    
    init(database: some UserDatabaseExecutor, logger: MixinLogger) {
        self.database = database
        self.logger = logger
    }
    
    func updateBalances(for outputs: [Output], db: Database) throws {
        for kernelAssetID in Set(outputs.map(\.asset)) {
            if let assetID = try UserStore.Tokens.assetID(kernelAssetID: kernelAssetID, db: db) {
                try updateBalance(assetID: assetID, kernelAssetID: kernelAssetID, db: db)
            }
        }
    }
    
    func updateBalance(assetID: String, kernelAssetID: String, db: Database) throws {
        var totalAmount: Decimal = 0
        var offset = 0
        while true {
            let outputs = try UserStore.Outputs.availableOutputs(
                asset: kernelAssetID,
                offset: offset,
                limit: calculateBalancePageCount,
                db: db,
            )
            for output in outputs {
                if let amount = output.decimalAmount {
                    totalAmount += amount
                } else {
                    logger.error(category: "UTXOService", message: "Invalid output amount")
                }
            }
            guard outputs.count == calculateBalancePageCount else {
                break
            }
            offset += outputs.count
        }
        
        let extra = TokenExtra(
            assetID: assetID,
            kernelAssetID: kernelAssetID,
            isHidden: false,
            balance: TokenAmountFormatter.string(from: totalAmount),
            updatedAt: DateFormatter.iso8601Full.string(from: Date()),
        )
        try UserStore.Tokens.insertOrUpdateBalance(extra: extra, db: db)
        db.afterNextTransaction { [self] _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Self.balanceDidUpdateNotification,
                    object: self,
                    userInfo: [Self.assetIDUserInfoKey: assetID],
                )
            }
        }
    }
    
}
