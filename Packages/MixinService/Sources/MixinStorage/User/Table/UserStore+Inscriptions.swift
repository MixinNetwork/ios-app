import Foundation
import GRDB

extension UserStore.Inscriptions {
    
    public static let didSaveCollectionNotification = Notification.Name("one.mixin.services.InscriptionDAO.DidSaveCollection")
    
}

extension UserStore {
    
    public typealias Inscriptions = InscriptionsTable<UserStore>
    
    public struct InscriptionsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchInscription(hash inscriptionHash: String) async throws(Executor.DatabaseFailure) -> Inscription? {
            try await database.read { db in
                try Inscription.fetchOne(
                    db,
                    sql: "SELECT * FROM inscription_items WHERE inscription_hash = ? LIMIT 1",
                    arguments: [inscriptionHash],
                )
            }
        }
        
        public func save(inscription: Inscription) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try inscription.save(db)
            }
        }
        
        public func fetchCollection(hash collectionHash: String) async throws(Executor.DatabaseFailure) -> InscriptionCollection? {
            try await database.read { db in
                try InscriptionCollection.fetchOne(
                    db,
                    sql: "SELECT * FROM inscription_collections WHERE collection_hash = ? LIMIT 1",
                    arguments: [collectionHash],
                )
            }
        }
        
        public func save(collection: InscriptionCollection) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try collection.save(db)
            }
            await MainActor.run {
                NotificationCenter.default.post(name: UserStore.Inscriptions.didSaveCollectionNotification, object: self)
            }
        }
        
    }
    
}
