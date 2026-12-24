import Foundation
import GRDB

extension UserStore.Chains {
    
    public static let didChangeNotification = Notification.Name("one.mixin.services.ChainDAO.chainsDidChange")
    public static let chainIDUserInfoKey = "cid"
    
}

extension UserStore {
    
    public typealias Chains = ChainsTable<UserStore>
    
    public struct ChainsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func chainExists(id chainID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM chains WHERE chain_id = ? LIMIT 1",
                    arguments: [chainID],
                ) != nil
            }
        }
        
        public func fetch(id chainID: String) async throws(Executor.DatabaseFailure) -> Chain? {
            try await database.read { db in
                try Chain.fetchOne(
                    db,
                    sql: "SELECT * FROM chains WHERE chain_id = ? LIMIT 1",
                    arguments: [chainID],
                )
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [String: Chain] {
            try await database.read { db in
                let chains = try Chain.fetchAll(db, sql: "SELECT * FROM chains")
                return Dictionary(uniqueKeysWithValues: chains.map { ($0.chainID, $0) })
            }
        }
        
        public func save(_ chain: Chain) async throws(Executor.DatabaseFailure) {
            try await save([chain])
        }
        
        public func save(_ chains: [Chain]) async throws(Executor.DatabaseFailure) {
            guard !chains.isEmpty else {
                return
            }
            try await database.write { db in
                for chain in chains {
                    try chain.save(db)
                }
            }
            await MainActor.run {
                let center = NotificationCenter.default
                if chains.count == 1 {
                    center.post(
                        name: UserStore.Chains.didChangeNotification,
                        object: self,
                        userInfo: [UserStore.Chains.chainIDUserInfoKey: chains[0].chainID],
                    )
                } else {
                    center.post(name: UserStore.Chains.didChangeNotification, object: nil)
                }
            }
        }
        
    }
    
}
