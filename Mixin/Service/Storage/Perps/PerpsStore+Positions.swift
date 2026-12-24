import Foundation
import GRDB
import MixinClient

extension PerpsStore {
    
    struct Positions: Sendable {
        
        private static let itemSQL = """
        SELECT p.*,
            m.token_symbol AS \(PerpetualPositionItem.JoinedQueryCodingKeys.tokenSymbol.rawValue),
            m.display_symbol AS \(PerpetualPositionItem.JoinedQueryCodingKeys.displaySymbol.rawValue),
            m.icon_url AS \(PerpetualPositionItem.JoinedQueryCodingKeys.iconURL.rawValue),
            m.price_scale AS \(PerpetualPositionItem.JoinedQueryCodingKeys.priceScale.rawValue),
            m.fee_rate AS \(PerpetualPositionItem.JoinedQueryCodingKeys.feeRate.rawValue)
        FROM positions p
            LEFT JOIN markets m ON p.market_id = m.market_id
        
        """
        
        let database: ManagedDatabaseExecutor
        
        func positionValue() async throws -> PerpetualPositionValue {
            let (margin, pnl) = try await database.read { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT margin, unrealized_pnl FROM positions",
                )
                var totalMargin: Decimal = 0
                var totalPnL: Decimal = 0
                for row in rows {
                    let margin: String = row["margin"]
                    let pnl: String = row["unrealized_pnl"]
                    totalMargin += Decimal(string: margin, locale: .enUSPOSIX) ?? 0
                    totalPnL += Decimal(string: pnl, locale: .enUSPOSIX) ?? 0
                }
                return (totalMargin, totalPnL)
            }
            return .open(margin: margin, pnl: pnl)
        }
        
        func hasPosition(marketID: String) async throws -> Bool {
            try await database.read { db in
                let value = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM positions WHERE market_id = ?",
                    arguments: [marketID],
                )
                return value == 1
            }
        }
        
        func position(positionID: String) async throws -> PerpetualPositionItem? {
            let sql = Self.itemSQL + "WHERE p.position_id = ?"
            return try await database.read { db in
                try PerpetualPositionItem.fetchOne(
                    db,
                    sql: sql,
                    arguments: [positionID],
                )
            }
        }
        
        func position(marketID: String) async throws -> PerpetualPositionItem? {
            let sql = Self.itemSQL + "WHERE p.market_id = ?"
            return try await database.read { db in
                try PerpetualPositionItem.fetchOne(
                    db,
                    sql: sql,
                    arguments: [marketID],
                )
            }
        }
        
        func save(position: PerpetualPosition) async throws -> PerpetualPositionItem? {
            let sql = Self.itemSQL + "WHERE p.position_id = ? LIMIT 1"
            return try await database.write { db in
                try position.save(db)
                return try PerpetualPositionItem.fetchOne(
                    db,
                    sql: sql,
                    arguments: [position.positionID],
                )
            }
        }
        
        func positionItems() async throws -> [PerpetualPositionItem] {
            let sql = Self.itemSQL + "ORDER BY created_at DESC"
            return try await database.read { db in
                try PerpetualPositionItem.fetchAll(db, sql: sql)
            }
        }
        
        func search(
            walletID: String,
            keyword: String,
            limit: Int?,
        ) async throws -> [PerpetualPositionItem] {
            var sql = """
            \(Self.itemSQL)
            WHERE (m.token_symbol LIKE :keyword ESCAPE '/') OR (m.tags LIKE :keyword ESCAPE '/')
            ORDER BY p.created_at DESC
            """
            if let limit {
                sql += "\nLIMIT \(limit)"
            }
            let querySQL = sql
            return try await database.read { db in
                try PerpetualPositionItem.fetchAll(
                    db,
                    sql: querySQL,
                    arguments: ["keyword": "%\(keyword.sqlEscaped)%"],
                )
            }
        }
        
        func replace(positions: [PerpetualPosition]) async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM positions")
                for position in positions {
                    try position.save(db)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsPositionDAO.perpsPositionDidChangeNotification,
                    object: self,
                )
            }
        }
        
    }
    
}
