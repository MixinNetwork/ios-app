import Foundation
import GRDB

extension UserStore {
    
    public enum MarketList: Sendable {
        case all
        case favorite
        case category(Int)
        case other
    }
    
    // Snapshot the host's market model before crossing the database executor boundary.
    public struct MarketRecord: PersistableRecord, Sendable {
        
        public static let databaseTableName = "markets"
        
        fileprivate let coinID: String
        fileprivate let assetIDs: [String]
        
        private let columns: [String: DatabaseValue]
        
        public init(record: some EncodableRecord, coinID: String, assetIDs: [String]) throws {
            self.coinID = coinID
            self.assetIDs = assetIDs
            self.columns = try record.databaseDictionary
        }
        
        public func encode(to container: inout PersistenceContainer) {
            for (name, value) in columns {
                container[name] = value
            }
        }
        
    }
    
}

extension UserDatabaseExecutor {
    
    public func clearMarkets() async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(literal: """
                DELETE FROM markets;
                DELETE FROM market_cap_ranks;
                DELETE FROM market_categories;
                DELETE FROM market_ids;
                DELETE FROM market_favored;
                DELETE FROM properties WHERE key = \(Property.Key.globalMarket.rawValue);
                """)
        }
    }
    
    public func saveMarkets(
        _ markets: [UserStore.MarketRecord],
        list: UserStore.MarketList,
        createdAt: String,
    ) async throws(DatabaseFailure) {
        try await write { db in
            for market in markets {
                try market.save(db)
                try db.execute(sql: "DELETE FROM market_ids WHERE coin_id = ?", arguments: [market.coinID])
                for id in market.assetIDs {
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO market_ids (coin_id, asset_id, created_at) VALUES (?, ?, ?)",
                        arguments: [market.coinID, id, createdAt],
                    )
                }
            }
            switch list {
            case .other:
                break
            case .all:
                try db.execute(sql: "DELETE FROM market_cap_ranks")
                try db.execute(literal: """
                    INSERT INTO market_cap_ranks (coin_id, market_cap_rank, updated_at)
                    SELECT coin_id, market_cap_rank, updated_at FROM markets WHERE coin_id IN \(markets.map(\.coinID))
                    """)
            case .favorite:
                try db.execute(literal: "DELETE FROM market_favored WHERE coin_id NOT IN \(markets.map(\.coinID))")
                for market in markets {
                    try db.execute(
                        sql: """
                        INSERT INTO market_favored (coin_id, is_favored, created_at) VALUES (?, 1, ?)
                        ON CONFLICT (coin_id) DO UPDATE SET is_favored = 1
                        """,
                        arguments: [market.coinID, createdAt],
                    )
                }
            case .category(let category):
                try db.execute(sql: "DELETE FROM market_categories WHERE category = ?", arguments: [category])
                for market in markets {
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO market_categories (coin_id, category) VALUES (?, ?)",
                        arguments: [market.coinID, category],
                    )
                }
            }
        }
    }
    
}
