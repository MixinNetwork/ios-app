import Foundation
import GRDB
import MixinClient

extension PerpsStore {
    
    struct Orders: Sendable {
        
        private static let itemSQL = """
        SELECT po.*,
            m.token_symbol AS \(PerpetualOrderItem.JoinedQueryCodingKeys.tokenSymbol.rawValue),
            m.display_symbol AS \(PerpetualOrderItem.JoinedQueryCodingKeys.displaySymbol.rawValue),
            m.icon_url AS \(PerpetualOrderItem.JoinedQueryCodingKeys.iconURL.rawValue),
            m.price_scale AS \(PerpetualPositionItem.JoinedQueryCodingKeys.priceScale.rawValue)
        FROM perps_orders po
            LEFT JOIN markets m ON po.market_id = m.market_id
        WHERE po.status != '\(PerpetualOrder.Status.processing.rawValue)'
        
        """
        
        let database: ManagedDatabaseExecutor
        
        func hasPositionHistory() async throws -> Bool {
            try await database.read { db in
                let value = try Int.fetchOne(db, sql: "SELECT 1 FROM perps_orders LIMIT 1")
                return value == 1
            }
        }
        
        func orderItems(
            marketID: String,
            limit: Int,
        ) async throws -> [PerpetualOrderItem] {
            let sql = Self.itemSQL + "AND po.market_id = ? ORDER BY po.created_at DESC LIMIT ?"
            return try await database.read { db in
                try PerpetualOrderItem.fetchAll(
                    db,
                    sql: sql,
                    arguments: [marketID, limit],
                )
            }
        }
        
        func orderItems(
            offsetCreatedAt: String?,
            limit: Int?,
        ) async throws -> [PerpetualOrderItem] {
            try await database.read { db in
                var sql = Self.itemSQL
                var arguments: [any DatabaseValueConvertible] = []
                if let offsetCreatedAt {
                    sql += "AND po.created_at < ?\n"
                    arguments.append(offsetCreatedAt)
                }
                sql += "ORDER BY po.created_at DESC\n"
                if let limit {
                    sql += "LIMIT ?"
                    arguments.append(limit)
                }
                return try PerpetualOrderItem.fetchAll(
                    db,
                    sql: sql,
                    arguments: StatementArguments(arguments),
                )
            }
        }
        
        func activitiesValue() async throws -> PerpetualPositionValue {
            let sql = """
            SELECT net_realized_pnl, realized_pnl
            FROM perps_orders
            WHERE order_type = 'close'
            """
            let pnl: Decimal = try await database.read { db in
                let values = try Row.fetchAll(db, sql: sql).map { row -> Decimal in
                    let netRealizedPnL: String = row["net_realized_pnl"]
                    if !netRealizedPnL.isEmpty,
                       let netPnL = Decimal(string: netRealizedPnL, locale: .enUSPOSIX)
                    {
                        return netPnL
                    } else {
                        let realizedPnL: String = row["realized_pnl"]
                        return Decimal(string: realizedPnL, locale: .enUSPOSIX) ?? 0
                    }
                }
                return values.reduce(0, +)
            }
            return .closed(pnl: pnl)
        }
        
        func latestUpdatedAt() async throws -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT updated_at FROM perps_orders ORDER BY updated_at DESC LIMIT 1",
                )
            }
        }
        
        func save(orders: [PerpetualOrder]) async throws {
            try await database.write { db in
                for order in orders {
                    try order.save(db)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsOrderDAO.perpsOrdersDidSaveNotification,
                    object: self,
                    userInfo: nil,
                )
            }
        }
        
        func deleteAll() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM perps_orders")
            }
        }
        
    }
    
}
