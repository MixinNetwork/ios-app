import Foundation
import GRDB
import MixinClient

extension UserStore.Chat {
    
    func market(assetID: String) throws -> FavorableMarket? {
        try fetchAll(
            sql: """
                SELECT m.*, IFNULL(mf.is_favored, FALSE) AS is_favored
                FROM markets m JOIN market_ids mi ON m.coin_id = mi.coin_id
                LEFT JOIN market_favored mf ON m.coin_id = mf.coin_id
                WHERE mi.asset_id = ? LIMIT 1
                """,
            arguments: [assetID],
        ).first
    }
    
}

extension UserDatabaseExecutor {
    
    func currentPrices(assetIDs: [String]) async throws(DatabaseFailure) -> [String: String] {
        try await read { db in
            let query: SQL = """
                SELECT mi.asset_id, m.current_price
                FROM markets m JOIN market_ids mi ON m.coin_id = mi.coin_id
                WHERE mi.asset_id IN \(assetIDs)
                """
            let rows = try Row.fetchAll(db, SQLRequest<Row>(literal: query))
            return rows.reduce(into: [:]) { result, row in
                result[row["asset_id"]] = row["current_price"]
            }
        }
    }
    
    func priceChanges(assetIDs: [String]) async throws(DatabaseFailure) -> [String: String] {
        try await read { db in
            let query: SQL = """
                SELECT mi.asset_id, m.price_change_percentage_24h
                FROM markets m JOIN market_ids mi ON m.coin_id = mi.coin_id
                WHERE mi.asset_id IN \(assetIDs)
                """
            let rows = try Row.fetchAll(db, SQLRequest<Row>(literal: query))
            return rows.reduce(into: [:]) { result, row in
                result[row["asset_id"]] = row["price_change_percentage_24h"]
            }
        }
    }
    
    func priceHistory(
        assetID: String,
        period: String,
    ) async throws(DatabaseFailure) -> PriceHistoryStorage? {
        try await read { db in
            try PriceHistoryStorage.fetchOne(
                db,
                sql: """
                    SELECT hp.* FROM history_prices hp JOIN market_ids mi ON hp.coin_id = mi.coin_id
                    WHERE mi.asset_id = ? AND hp.type = ? LIMIT 1
                    """,
                arguments: [assetID, period],
            )
        }
    }
    
    func priceHistory(
        coinID: String,
        period: PriceHistoryPeriod,
    ) async throws(DatabaseFailure) -> PriceHistoryStorage? {
        let periodValue = period.rawValue
        return try await read { db in
            try PriceHistoryStorage.fetchOne(
                db,
                sql: """
                    SELECT hp.*
                    FROM history_prices hp
                    WHERE hp.coin_id = ? AND hp.type = ?
                    LIMIT 1
                    """,
                arguments: [coinID, periodValue],
            )
        }
    }
    
    func savePriceHistory(_ history: PriceHistoryStorage) async throws(DatabaseFailure) {
        try await write { db in
            try history.save(db)
        }
    }
    
    func markets(
        category: Market.QueryCategory,
        order: Market.Ordering,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [FavorableMarket] {
        let marketColumns: [String] = Market.CodingKeys.allCases.compactMap { key in
            if key == .marketCapRank {
                nil
            } else {
                "m." + key.rawValue
            }
        }
        var sql = """
        SELECT \(marketColumns.joined(separator: ", ")),
            ifnull(mcr.market_cap_rank, m.market_cap_rank) AS \(Market.CodingKeys.marketCapRank.rawValue),
            ifnull(mf.is_favored, FALSE) AS \(FavorableMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
        FROM markets m
            LEFT JOIN market_favored mf ON m.coin_id = mf.coin_id
            
        """
        switch category {
        case .watchlist, .trending, .topGainer, .topLoser, .stock:
            sql.append("LEFT JOIN market_cap_ranks mcr ON m.coin_id = mcr.coin_id")
        case .all:
            sql.append("INNER JOIN market_cap_ranks mcr ON m.coin_id = mcr.coin_id")
        }
        switch category {
        case .watchlist:
            sql.append("\nWHERE mf.is_favored")
        case .trending:
            sql.append("""
            
            INNER JOIN market_categories mc ON mc.coin_id = m.coin_id AND mc.category = \(Market.DatabaseCategory.trending.rawValue)
            """)
        case .topGainer:
            sql.append("""
            
            WHERE EXISTS (
                SELECT 1 FROM market_categories mc 
                WHERE mc.coin_id = m.coin_id AND mc.category = \(Market.DatabaseCategory.topGainer.rawValue)
            )
            """)
        case .topLoser:
            sql.append("""
            
            WHERE EXISTS (
                SELECT 1 FROM market_categories mc 
                WHERE mc.coin_id = m.coin_id AND mc.category = \(Market.DatabaseCategory.topLoser.rawValue)
            )
            """)
        case .stock:
            sql.append("""
            
            INNER JOIN market_categories mc ON mc.coin_id = m.coin_id AND mc.category = \(Market.DatabaseCategory.stock.rawValue)
            """)
        case .all:
            break
        }
        let direction = order.direction.sql
        switch order.field {
        case .marketCap:
            sql.append("\nORDER BY CAST(market_cap AS REAL) \(direction)")
        case .volume:
            sql.append("\nORDER BY CAST(total_volume AS REAL) \(direction)")
        case .price:
            sql.append("\nORDER BY CAST(current_price AS REAL) \(direction)")
        case .change(let period):
            switch period {
            case .sevenDays:
                sql.append("\nORDER BY CAST(price_change_percentage_7d AS REAL) \(direction)")
            case .twentyFourHours:
                sql.append("\nORDER BY CAST(price_change_percentage_24h AS REAL) \(direction)")
            }
        case .rowid:
            sql.append("\nORDER BY mc.rowid \(direction)")
        case .addedAt:
            sql.append("\nORDER BY mf.created_at \(direction), mf.rowid ASC")
        }
        if let limit {
            sql.append("\nLIMIT \(limit)")
        }
        let querySQL = sql
        return try await read { db in
            try FavorableMarket.fetchAll(db, sql: querySQL)
        }
    }
    
    func watchlistMarketRecommendations() async throws(DatabaseFailure) -> [FavorableMarket] {
        let sql = """
        SELECT m.*
        FROM markets m
            INNER JOIN market_categories mc ON mc.coin_id = m.coin_id
        WHERE mc.category = \(Market.DatabaseCategory.featured.rawValue)
        """
        return try await read { db in
            let markets = try Market.fetchAll(db, sql: sql)
            return markets.map { market in
                FavorableMarket(market: market, isFavorite: false)
            }
        }
    }
    
    func markets(
        keyword: String,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [FavorableMarket] {
        var sql = """
        SELECT m.*, ifnull(mf.is_favored, FALSE) AS \(FavorableMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
        FROM markets m
            LEFT JOIN market_favored mf ON m.coin_id = mf.coin_id
        WHERE (m.name LIKE :keyword OR m.symbol LIKE :keyword)
        ORDER BY CAST(m.total_volume AS REAL) DESC,
            m.symbol ASC,
            m.name ASC
        """
        if let limit {
            sql += "\nLIMIT \(limit)"
        }
        let querySQL = sql
        let pattern = "%\(keyword)%"
        return try await read { db in
            try FavorableMarket.fetchAll(db, sql: querySQL, arguments: ["keyword": pattern])
        }
    }
    
    func market(coinID: String) async throws(DatabaseFailure) -> FavorableMarket? {
        try await read { db in
            try FavorableMarket.fetchOne(
                db,
                sql: """
                    SELECT m.*, ifnull(mf.is_favored, FALSE) AS \(FavorableMarket.JoinedQueryCodingKeys.isFavorite.rawValue)
                    FROM markets m
                        LEFT JOIN market_favored mf ON m.coin_id = mf.coin_id
                    WHERE m.coin_id = ?
                    LIMIT 1
                    """,
                arguments: [coinID],
            )
        }
    }
    
    func allMarketAlertCoins() async throws(DatabaseFailure) -> [MarketAlertCoin] {
        try await read { db in
            try MarketAlertCoin.fetchAll(
                db,
                sql: "SELECT m.coin_id, m.name, m.symbol, m.icon_url, m.current_price FROM markets m",
            )
        }
    }
    
    func marketAlertCoins(coinIDs ids: [String]) async throws(DatabaseFailure) -> [MarketAlertCoin] {
        guard !ids.isEmpty else {
            return try await allMarketAlertCoins()
        }
        return try await read { db in
            let query: SQL = """
                SELECT m.coin_id, m.name, m.symbol, m.icon_url, m.current_price
                FROM markets m
                WHERE m.coin_id IN \(ids)
                """
            return try MarketAlertCoin.fetchAll(db, SQLRequest<MarketAlertCoin>(literal: query))
        }
    }
    
    func favoriteMarkets(coinIDs: [String]) async throws(DatabaseFailure) {
        let now = Date().rfc3339String()
        let favorites = coinIDs.map { coinID in
            Market.FavoriteStorage(
                coinID: coinID,
                isFavored: true,
                createdAt: now,
            )
        }
        try await write { db in
            for favorite in favorites {
                try favorite.save(db)
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: MarketDAO.favoriteNotification,
                object: nil,
                userInfo: [MarketDAO.UserInfoKey.coinIDs: coinIDs],
            )
        }
    }
    
    func unfavoriteMarkets(coinIDs: [String]) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(
                literal: "UPDATE market_favored SET is_favored = FALSE WHERE coin_id IN \(coinIDs)",
            )
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: MarketDAO.unfavoriteNotification,
                object: nil,
                userInfo: [MarketDAO.UserInfoKey.coinIDs: coinIDs],
            )
        }
    }
    
    func deleteMarket(coinID: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: "DELETE FROM markets WHERE coin_id = ?", arguments: [coinID])
            try db.execute(sql: "DELETE FROM market_ids WHERE coin_id = ?", arguments: [coinID])
            try db.execute(sql: "DELETE FROM market_cap_ranks WHERE coin_id = ?", arguments: [coinID])
            try db.execute(sql: "DELETE FROM market_favored WHERE coin_id = ?", arguments: [coinID])
            try db.execute(sql: "DELETE FROM market_categories WHERE coin_id = ?", arguments: [coinID])
        }
    }
    
    func deleteOrphanMarkets() async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: """
                DELETE FROM markets
                WHERE coin_id NOT IN (SELECT coin_id FROM market_cap_ranks)
                    AND coin_id NOT IN (SELECT DISTINCT coin_id FROM market_categories)
                    AND NOT EXISTS (
                        SELECT 1 
                        FROM market_favored 
                        WHERE market_favored.coin_id = markets.coin_id AND is_favored = TRUE
                    )
                """)
        }
    }
    
    func allMarketAlerts() async throws(DatabaseFailure) -> [MarketAlert] {
        try await read { db in
            try MarketAlert.fetchAll(db, sql: "SELECT * FROM market_alerts")
        }
    }
    
    func marketAlerts(coinIDs: [String]) async throws(DatabaseFailure) -> [MarketAlert] {
        try await read { db in
            let query: SQL = "SELECT * FROM market_alerts WHERE coin_id IN \(coinIDs)"
            return try MarketAlert.fetchAll(db, SQLRequest<MarketAlert>(literal: query))
        }
    }
    
    func alertExists(coinID: String) async throws(DatabaseFailure) -> Bool {
        try await read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS (SELECT 1 FROM market_alerts WHERE coin_id = ?)",
                arguments: [coinID],
            ) ?? false
        }
    }
    
    func saveMarketAlert(_ alert: MarketAlert) async throws(DatabaseFailure) {
        try await write { db in
            try alert.save(db)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: MarketAlertDAO.didChangeNotification,
                object: nil,
            )
        }
    }
    
    func updateMarketAlert(id: String, status: MarketAlert.Status) async throws(DatabaseFailure) {
        let rawStatus = status.rawValue
        try await write { db in
            try db.execute(
                sql: "UPDATE market_alerts SET status = ? WHERE alert_id = ?",
                arguments: [rawStatus, id],
            )
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: MarketAlertDAO.didChangeNotification,
                object: nil,
            )
        }
    }
    
    func deleteMarketAlert(id: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(
                sql: "DELETE FROM market_alerts WHERE alert_id = ?",
                arguments: [id],
            )
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: MarketAlertDAO.didChangeNotification,
                object: nil,
            )
        }
    }
    
}

extension UserStore.Chat {
    
    enum RecommendationOrder: Sendable {
        case listed
        case change24H(ascending: Bool)
        case change7D(ascending: Bool)
    }
    
    func recommendedMarkets(
        category: Int,
        order: RecommendationOrder,
    ) throws -> [FavorableMarket] {
        let ordering: String = switch order {
        case .listed:
            "mc.rowid ASC"
        case .change24H(let ascending):
            "CAST(m.price_change_percentage_24h AS REAL) " + (ascending ? "ASC" : "DESC")
        case .change7D(let ascending):
            "CAST(m.price_change_percentage_7d AS REAL) " + (ascending ? "ASC" : "DESC")
        }
        return try fetchAll(
            sql: """
                SELECT IFNULL(mcr.market_cap_rank, m.market_cap_rank) AS market_cap_rank,
                    IFNULL(mf.is_favored, FALSE) AS is_favored, m.*
                FROM markets m
                    JOIN market_categories mc ON mc.coin_id = m.coin_id
                    LEFT JOIN market_cap_ranks mcr ON m.coin_id = mcr.coin_id
                    LEFT JOIN market_favored mf ON m.coin_id = mf.coin_id
                WHERE mc.category = ?
                ORDER BY \(ordering)
                """,
            arguments: [category],
        )
    }
    
}
