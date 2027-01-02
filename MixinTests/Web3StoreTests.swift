import Foundation
import GRDB
import MixinClient
import Testing
@testable import Mixin

struct Web3StoreTests {
    
    @Test func schemaMatchesFreshMigration() throws {
        let queue = try DatabaseQueue()
        try Web3Store.makeMigrator().migrate(queue)
        let snapshot = try queue.read { db in
            try DatabaseSchema.snapshot(in: db)
        }
        #expect(snapshot == Web3Store.schema)
    }
    
    @Test func descriptorMatchesExpectedLocation() {
        #expect(Web3Store.descriptor.label == "Web3")
        #expect(Web3Store.descriptor.fileName == "web3.db")
        #expect(!Web3Store.descriptor.foreignKeysEnabled)
    }
    
}
