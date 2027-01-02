import Foundation
import GRDB
import MixinClient
import Testing
@testable import Mixin

struct PerpsStoreTests {
    
    @Test func schemaMatchesFreshMigration() throws {
        let queue = try DatabaseQueue()
        try PerpsStore.makeMigrator().migrate(queue)
        let snapshot = try queue.read { db in
            try DatabaseSchema.snapshot(in: db)
        }
        #expect(snapshot == PerpsStore.schema)
    }
    
    @Test func descriptorMatchesExpectedLocation() {
        #expect(PerpsStore.descriptor.label == "Perps")
        #expect(PerpsStore.descriptor.fileName == "perps.db")
        #expect(!PerpsStore.descriptor.foreignKeysEnabled)
    }
    
}
