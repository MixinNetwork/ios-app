import Foundation
import MixinClient
import GRDB

extension Web3Store.Orders {
    
    enum Offset: CustomDebugStringConvertible {
        
        case before(offset: TradeOrderViewModel, includesOffset: Bool)
        case after(offset: TradeOrderViewModel, includesOffset: Bool)
        
        var debugDescription: String {
            switch self {
            case .before(let offset, let includesOffset):
                "<Offset before: \(offset.createdAt), include: \(includesOffset)>"
            case .after(let offset, let includesOffset):
                "<Offset after: \(offset.createdAt), include: \(includesOffset)>"
            }
        }
        
    }
    
    // The returned data will be ordered according to its display sequence.
    // For example, when requesting `newest`, the first item will be the most recent;
    // When requesting `biggestAmount`, the first item will have the largest amount.
    func orders(
        offset: Offset?,
        userID: String,
        filter: TradeOrder.Filter,
        sorting: TradeOrder.Sorting,
        limit: Int
    ) async throws -> [TradeOrder] {
        var query = GRDB.SQL(sql: "SELECT * FROM orders\n")
        
        var conditions: [GRDB.SQL] = []
        
        if !filter.wallets.isEmpty {
            let walletIDs = filter.wallets.map { $0.tradingWalletID(userID: userID) }
            conditions.append("wallet_id IN \(walletIDs)")
        }
        
        if let type = filter.type {
            switch type {
            case .swap:
                conditions.append("order_type = \(TradeOrder.OrderType.swap.rawValue)")
            case .limit:
                conditions.append("order_type = \(TradeOrder.OrderType.limit.rawValue)")
            }
        }
        
        if let states = filter.status?.states {
            conditions.append("state IN \(states.map(\.rawValue))")
        }
        
        if !filter.tokens.isEmpty {
            let assetIDs = filter.tokens.map(\.assetID)
            conditions.append("(pay_asset_id IN \(assetIDs)) OR (receive_asset_id IN \(assetIDs))")
        }
        
        if let startDate = filter.startDate?.rfc3339String() {
            conditions.append("created_at >= \(startDate)")
        }
        if let endDate = filter.endDate?.rfc3339String() {
            conditions.append("created_at <= \(endDate)")
        }
        
        if let offset {
            switch (sorting, offset) {
            case let (.oldest, .after(offset, includesOffset)), let (.newest, .before(offset, includesOffset)):
                if includesOffset {
                    conditions.append("created_at >= \(offset.createdAt)")
                } else {
                    conditions.append("created_at > \(offset.createdAt)")
                }
            case let (.oldest, .before(offset, includesOffset)), let (.newest, .after(offset, includesOffset)):
                if includesOffset {
                    conditions.append("created_at <= \(offset.createdAt)")
                } else {
                    conditions.append("created_at < \(offset.createdAt)")
                }
            }
        }
        if !conditions.isEmpty {
            query.append(literal: "WHERE \(conditions.joined(operator: .and))\n")
        }
        
        let reverseResults: Bool
        switch (sorting, offset) {
        case (.newest, .after), (.newest, .none):
            query.append(sql: "ORDER BY created_at DESC")
            reverseResults = false
        case (.newest, .before):
            query.append(sql: "ORDER BY created_at ASC")
            reverseResults = true
        case (.oldest, .after), (.oldest, .none):
            query.append(sql: "ORDER BY created_at ASC")
            reverseResults = false
        case (.oldest, .before):
            query.append(sql: "ORDER BY created_at DESC")
            reverseResults = true
        }
        
        query.append(literal: "\nLIMIT \(limit)")
        
        let request = query
        let results = try await database.read { db in
            try TradeOrder.fetchAll(db, SQLRequest<TradeOrder>(literal: request))
        }
        if reverseResults {
            return results.reversed()
        } else {
            return results
        }
    }
    
}
