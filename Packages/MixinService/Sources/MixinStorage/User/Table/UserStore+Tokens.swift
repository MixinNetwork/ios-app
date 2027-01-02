import Foundation
import GRDB

extension UserStore.Tokens {
    
    public static let didChangeNotification = Notification.Name("one.mixin.services.TokenDAO.TokensDidChange")
    public static let assetIDUserInfoKey = "aid"
    
}

extension UserStore {
    
    public typealias Tokens = TokensTable<UserStore>
    
    public struct TokensTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func search(keyword: String, limit: Int?) async throws(Executor.DatabaseFailure) -> [MixinTokenItem] {
            try await database.read { db in
                try MixinTokenItem.fetchAll(
                    db,
                    sql: """
                    \(MixinTokenItem.itemSQL)
                    WHERE IFNULL(t.primitive_asset_id, '') = '' AND te.balance > 0
                        AND (t.name LIKE :keyword OR t.symbol LIKE :keyword)
                    ORDER BY CASE WHEN t.symbol LIKE :keyword THEN 1 ELSE 0 END DESC,
                        \(MixinTokenItem.ordering) LIMIT :limit
                    """,
                    arguments: ["keyword": "%\(keyword)%", "limit": limit ?? -1],
                )
            }
        }
        
        public func fetchAppTokens<T: FetchableRecord & Sendable>(
            _ type: T.Type,
            ids: [String],
        ) async throws(Executor.DatabaseFailure) -> [T] {
            try await database.read { db in
                var query: SQL = """
                    SELECT t.asset_id, IFNULL(te.balance, '0') AS balance, t.chain_id, t.symbol, t.name, t.icon_url
                    FROM tokens t LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
                    """
                if !ids.isEmpty {
                    query.append(literal: " WHERE t.asset_id IN \(ids)")
                }
                return try T.fetchAll(db, SQLRequest<T>(literal: query))
            }
        }
        
        public func fetch(assetID: String) async throws(Executor.DatabaseFailure) -> MixinToken? {
            try await database.read { db in
                try MixinToken.fetchOne(
                    db,
                    sql: "SELECT * FROM tokens WHERE asset_id = ? LIMIT 1",
                    arguments: [assetID],
                )
            }
        }
        
        public func fetchChainID(assetID: String) async throws(Executor.DatabaseFailure) -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT chain_id FROM tokens WHERE asset_id = ? LIMIT 1",
                    arguments: [assetID],
                )
            }
        }
        
        /// Includes hidden tokens and excludes derivatives of primitive assets.
        public func positiveBalancedTokens() async throws(Executor.DatabaseFailure) -> [MixinTokenItem] {
            try await database.read { db in
                try MixinTokenItem.fetchAll(
                    db,
                    sql: """
                    \(MixinTokenItem.itemSQL)
                    WHERE IFNULL(t.primitive_asset_id, '') = '' AND te.balance > 0
                    ORDER BY \(MixinTokenItem.ordering)
                    """,
                )
            }
        }
        
        public func totalUSDBalance() async throws(Executor.DatabaseFailure) -> Decimal {
            try await database.read { db in
                let balance = try Double.fetchOne(
                    db,
                    sql: """
                        SELECT SUM(te.balance * t.price_usd)
                        FROM tokens t
                        JOIN tokens_extra te ON t.asset_id = te.asset_id
                        WHERE IFNULL(t.primitive_asset_id, '') = ''
                        """,
                )
                return Decimal(balance ?? 0)
            }
        }
        
        public func save(_ token: MixinToken) async throws(Executor.DatabaseFailure) {
            try await save([token])
        }
        
        public func save(_ tokens: [MixinToken]) async throws(Executor.DatabaseFailure) {
            guard !tokens.isEmpty else {
                return
            }
            try await database.write { db in
                for token in tokens {
                    try token.save(db)
                }
            }
            await MainActor.run {
                let center = NotificationCenter.default
                if tokens.count == 1 {
                    center.post(
                        name: UserStore.Tokens.didChangeNotification,
                        object: self,
                        userInfo: [UserStore.Tokens.assetIDUserInfoKey: tokens[0].assetID],
                    )
                } else {
                    center.post(name: UserStore.Tokens.didChangeNotification, object: nil)
                }
            }
        }
        
    }
    
}
