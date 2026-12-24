import Foundation
import GRDB
import MixinClient

extension PerpsStore {
    
    struct Markets: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        func market(marketID: String) async throws -> PerpetualMarket? {
            try await database.read { db in
                try PerpetualMarket.fetchOne(
                    db,
                    sql: "SELECT * FROM markets WHERE market_id = ?",
                    arguments: [marketID],
                )
            }
        }
        
        func price(marketID: String) async throws -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT last FROM markets WHERE market_id = ?",
                    arguments: [marketID],
                )
            }
        }
        
        func availableTopMovers(count: Int) async throws -> [PerpetualMarket] {
            try await database.read { db in
                let gainersSQL = Self.availableMarketsSQL(
                    category: .all,
                    ordering: PerpetualMarket.Ordering(field: .change, direction: .descending),
                    limit: count,
                )
                let losersSQL = Self.availableMarketsSQL(
                    category: .all,
                    ordering: PerpetualMarket.Ordering(field: .change, direction: .ascending),
                    limit: count,
                )
                let gainers = try FavorablePerpetualMarket.fetchAll(db, sql: gainersSQL)
                let losers = try FavorablePerpetualMarket.fetchAll(db, sql: losersSQL)
                return gainers + losers
            }
        }
        
        func availableMarkets(
            category: PerpetualMarket.QueryCategory,
            ordering: PerpetualMarket.Ordering,
            limit: Int?,
        ) async throws -> [FavorablePerpetualMarket] {
            let sql = Self.availableMarketsSQL(
                category: category,
                ordering: ordering,
                limit: limit,
            )
            return try await database.read { db in
                try FavorablePerpetualMarket.fetchAll(db, sql: sql)
            }
        }
        
        func watchlistRecommendations() async throws -> [FavorablePerpetualMarket] {
            let featuredCategory = Market.DatabaseCategory.featured.rawValue
            let sql = """
            SELECT m.*
            FROM markets m
                INNER JOIN market_categories mc ON mc.market_id = m.market_id
            WHERE mc.category = ?
            """
            return try await database.read { db in
                let markets = try PerpetualMarket.fetchAll(
                    db,
                    sql: sql,
                    arguments: [featuredCategory],
                )
                return markets.map { market in
                    FavorablePerpetualMarket(market: market, isFavorite: false)
                }
            }
        }
        
        func save(market: PerpetualMarket) async throws {
            let updatedMarket = try await database.write { db in
                try market.upsertAndFetch(db) { _ in
                    [Column(PerpetualMarket.CodingKeys.tradeVolumeScore1D.rawValue).noOverwrite]
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsMarketDAO.marketsDidUpdateNotification,
                    object: self,
                    userInfo: [PerpsMarketDAO.UserInfoKey.market: updatedMarket],
                )
            }
        }
        
        func save(
            markets: [PerpetualMarket],
            dataSource: PerpetualMarket.RequestCategory,
        ) async throws {
            let featuredCategory = Market.DatabaseCategory.featured.rawValue
            let now = DateFormatter.iso8601Full.string(from: Date())
            try await database.write { db in
                switch dataSource {
                case .all:
                    for market in markets {
                        try market.save(db)
                    }
                case .favorite:
                    if markets.isEmpty {
                        try db.execute(sql: "DELETE FROM favorites")
                    } else {
                        let ids = markets.map(\.marketID)
                        try db.execute(literal: "DELETE FROM favorites WHERE market_id NOT IN \(ids)")
                        for market in markets {
                            _ = try market.upsertAndFetch(db) { _ in
                                [Column(PerpetualMarket.CodingKeys.tradeVolumeScore1D.rawValue).noOverwrite]
                            }
                            let favorite = PerpetualMarket.FavoriteStorage(
                                marketID: market.marketID,
                                isFavorite: true,
                                createdAt: now,
                            )
                            _ = try favorite.upsertAndFetch(db) { _ in
                                [Column(PerpetualMarket.FavoriteStorage.CodingKeys.createdAt.rawValue).noOverwrite]
                            }
                        }
                    }
                case .featured:
                    try db.execute(
                        sql: "DELETE FROM market_categories WHERE category = ?",
                        arguments: [featuredCategory],
                    )
                    for market in markets {
                        _ = try market.upsertAndFetch(db) { _ in
                            [Column(PerpetualMarket.CodingKeys.tradeVolumeScore1D.rawValue).noOverwrite]
                        }
                        let category = PerpetualMarketCategory(
                            marketID: market.marketID,
                            category: .featured,
                        )
                        try category.save(db)
                    }
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsMarketDAO.marketsDidUpdateNotification,
                    object: self,
                    userInfo: [PerpsMarketDAO.UserInfoKey.dataSource: dataSource],
                )
            }
        }
        
        func isFavorite(marketID: String) async throws -> Bool {
            let sql = """
            SELECT ifnull(is_favored, FALSE)
            FROM favorites
            WHERE market_id = ?
            """
            return try await database.read { db in
                let value = try Int.fetchOne(db, sql: sql, arguments: [marketID])
                return value == 1
            }
        }
        
        func favorite(marketIDs: [String]) async throws {
            let now = DateFormatter.iso8601Full.string(from: Date())
            let favorites = marketIDs.map { marketID in
                PerpetualMarket.FavoriteStorage(
                    marketID: marketID,
                    isFavorite: true,
                    createdAt: now,
                )
            }
            try await database.write { db in
                for favorite in favorites {
                    try favorite.save(db)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsMarketDAO.favoriteNotification,
                    object: self,
                    userInfo: [PerpsMarketDAO.UserInfoKey.marketIDs: marketIDs],
                )
            }
        }
        
        func unfavorite(marketIDs: [String]) async throws {
            try await database.write { db in
                try db.execute(
                    literal: "UPDATE favorites SET is_favored = FALSE WHERE market_id IN \(marketIDs)",
                )
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: PerpsMarketDAO.unfavoriteNotification,
                    object: self,
                    userInfo: [PerpsMarketDAO.UserInfoKey.marketIDs: marketIDs],
                )
            }
        }
        
        func availableMarkets(
            keyword: String,
            limit: Int?,
        ) async throws -> [FavorablePerpetualMarket] {
            var sql = """
            SELECT m.*,
                ifnull(f.is_favored, FALSE) AS \(FavorablePerpetualMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
            FROM markets m
                LEFT JOIN favorites f ON m.market_id = f.market_id
            WHERE CAST(m.volume AS REAL) > 0
                AND (m.display_symbol LIKE :keyword OR m.token_symbol LIKE :keyword OR m.tags LIKE :keyword)
            ORDER BY CAST(m.volume AS REAL) DESC,
                m.token_symbol ASC,
                m.display_symbol ASC
            """
            if let limit {
                sql += "\nLIMIT \(limit)"
            }
            let querySQL = sql
            return try await database.read { db in
                try FavorablePerpetualMarket.fetchAll(
                    db,
                    sql: querySQL,
                    arguments: ["keyword": "%\(keyword)%"],
                )
            }
        }
        
        func favorableMarket(marketID: String) async throws -> FavorablePerpetualMarket? {
            let sql = """
            SELECT m.*,
                ifnull(f.is_favored, FALSE) AS \(FavorablePerpetualMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
            FROM markets m
                LEFT JOIN favorites f ON m.market_id = f.market_id
            WHERE m.market_id = ?
            LIMIT 1
            """
            return try await database.read { db in
                try FavorablePerpetualMarket.fetchOne(
                    db,
                    sql: sql,
                    arguments: [marketID],
                )
            }
        }
        
        func deleteAll() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM markets")
                try db.execute(sql: "DELETE FROM market_categories")
                try db.execute(sql: "DELETE FROM favorites")
            }
        }
        
        private static func availableMarketsSQL(
            category: PerpetualMarket.QueryCategory,
            ordering: PerpetualMarket.Ordering,
            limit: Int?,
        ) -> String {
            var sql = """
            SELECT m.*,
                ifnull(f.is_favored, FALSE) AS \(FavorablePerpetualMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
            FROM markets m
                LEFT JOIN favorites f ON m.market_id = f.market_id
            WHERE m.volume > 0
                
            """
            switch category {
            case .watchlist:
                sql.append("    AND f.is_favored")
            case .all:
                break
            case let .categorized(category):
                sql.append("    AND m.category = '\(category.rawValue)'")
            }
            let direction = ordering.direction.sql
            switch ordering.field {
            case .volume:
                sql += "\nORDER BY CAST(volume AS REAL) \(direction)"
            case .price:
                sql += "\nORDER BY CAST(last AS REAL) \(direction)"
            case .change:
                sql += "\nORDER BY CAST(change AS REAL) \(direction)"
            case .score:
                sql += "\nORDER BY trade_volume_score_1d \(direction), CAST(volume AS REAL) \(direction)"
            case .addedAt:
                sql += "\nORDER BY f.created_at \(direction), f.rowid ASC"
            }
            if let limit {
                sql += "\nLIMIT \(limit)"
            }
            return sql
        }
        
    }
    
}
