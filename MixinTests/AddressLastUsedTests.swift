import Foundation
import Testing
import GRDB
@testable import Mixin
@testable import MixinServices

@Suite(.serialized)
struct AddressLastUsedTests {
    
    private let cutoff = Date(timeIntervalSince1970: 1_780_000_000.15)
    
    init() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension("db")
        UserDatabase.reloadCurrent(with: try UserDatabase(url: url))
        let cutoff = cutoff.toUTCString()
        try UserDatabase.current.writeAndReturnError { db in
            try db.execute(
                sql: "UPDATE properties SET value = ? WHERE key = ?",
                arguments: [cutoff, PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
            )
        }
    }
    
    @Test func migrationAddsColumnAndCutoff() throws {
        let (columns, cutoffValue) = try UserDatabase.current.read { db in
            (
                try TableInfo.fetchAll(db, sql: "PRAGMA table_info(addresses)").map(\.name),
                try String.fetchOne(
                    db,
                    sql: "SELECT value FROM properties WHERE key = ?",
                    arguments: [PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
                )
            )
        }
        #expect(columns.contains("last_used_at"))
        #expect(cutoffValue == cutoff.toUTCString())
    }
    
    @Test func syncKeepsLastUsedAt() throws {
        let address = try makeAddress(
            id: "a1",
            chainID: ChainID.bitcoin,
            destination: "bc1qexample",
            tag: "",
            label: "Old",
        )
        AddressDAO.shared.insertOrUpdateAddress(addresses: [address])
        let usedAt = cutoff.addingTimeInterval(60)
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.bitcoin,
            destination: "bc1qexample",
            tag: "",
            usedAt: usedAt,
        )
        let updated = try makeAddress(
            id: "a1",
            chainID: ChainID.bitcoin,
            destination: "bc1qexample",
            tag: "",
            label: "New",
        )
        AddressDAO.shared.insertOrUpdateAddress(addresses: [updated])
        let item = try #require(AddressDAO.shared.addressItems().first)
        #expect(item.label == "New")
        #expect(item.lastUsedAt == usedAt.toUTCString())
    }
    
    @Test func markUsedMatchesEVMCaseAndExactTagAndNeverGoesBack() throws {
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "evm",
                chainID: ChainID.ethereum,
                destination: "0xAbCdEf0000000000000000000000000000000001",
                tag: "",
                label: "EVM",
            ),
            try makeAddress(
                id: "btc",
                chainID: ChainID.bitcoin,
                destination: "bc1qCaseSensitive",
                tag: "",
                label: "BTC",
            ),
            try makeAddress(
                id: "tagged",
                chainID: ChainID.bitcoin,
                destination: "bc1qtagged",
                tag: "123",
                label: "Tagged",
            ),
        ])
        let usedAt = cutoff.addingTimeInterval(60)
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.ethereum,
            destination: "0xabcdef0000000000000000000000000000000001",
            tag: "",
            usedAt: usedAt,
        )
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.bitcoin,
            destination: "bc1qcasesensitive",
            tag: "",
            usedAt: usedAt,
        )
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.bitcoin,
            destination: "bc1qtagged",
            tag: "",
            usedAt: usedAt,
        )
        #expect(try lastUsedAt(addressID: "evm") == usedAt.toUTCString())
        #expect(try lastUsedAt(addressID: "btc") == nil)
        #expect(try lastUsedAt(addressID: "tagged") == nil)
        
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.bitcoin,
            destination: "bc1qtagged",
            tag: "123",
            usedAt: usedAt,
        )
        #expect(try lastUsedAt(addressID: "tagged") == usedAt.toUTCString())
        
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.ethereum,
            destination: "0xAbCdEf0000000000000000000000000000000001",
            tag: "",
            usedAt: usedAt.addingTimeInterval(-30),
        )
        #expect(try lastUsedAt(addressID: "evm") == usedAt.toUTCString())
    }
    
    @Test func backfillOnlyUsesWithdrawalsBeforeCutoffAndOnlyIncreases() throws {
        let beforeCutoff = Date(timeIntervalSince1970: 1_780_000_000.1)
        let atCutoff = cutoff.toUTCString()
        let afterCutoff = cutoff.addingTimeInterval(2 * 86400).toUTCString()
        let shortFraction = String(beforeCutoff.toUTCString().dropLast(3)) + "Z"
        let positiveOffset = String(beforeCutoff.addingTimeInterval(3600).toUTCString().dropLast()) + "+01:00"
        let withdrawals: [(id: String, receiver: String, createdAt: String)] = [
            ("s1", "0xABCDEF0000000000000000000000000000000002", cutoff.addingTimeInterval(-3600).toUTCString()),
            ("s2", "0xabcdef0000000000000000000000000000000002", shortFraction),
            ("s3", "0xabcdef0000000000000000000000000000000002", afterCutoff),
            ("s4", "memo-destination:456", positiveOffset),
            ("s5", "0xabcdef0000000000000000000000000000000002", atCutoff),
        ]
        try UserDatabase.current.writeAndReturnError { db in
            for withdrawal in withdrawals {
                let snapshot = SafeSnapshot(
                    id: withdrawal.id,
                    type: .withdrawal,
                    assetID: UUID().uuidString.lowercased(),
                    amount: "-1",
                    userID: "",
                    opponentID: "",
                    memo: "",
                    transactionHash: "",
                    createdAt: withdrawal.createdAt,
                    traceID: nil,
                    confirmations: nil,
                    openingBalance: nil,
                    closingBalance: nil,
                    deposit: nil,
                    withdrawal: .init(hash: "", receiver: withdrawal.receiver)
                )
                try snapshot.save(db)
            }
            try db.execute(sql: "UPDATE safe_snapshots SET withdrawal = 'invalid JSON' WHERE snapshot_id IN ('s3', 's5')")
        }
        
        // Addresses arriving after snapshots
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "evm",
                chainID: ChainID.ethereum,
                destination: "0xAbCdEf0000000000000000000000000000000002",
                tag: "",
                label: "EVM",
            ),
            try makeAddress(
                id: "tagged",
                chainID: ChainID.solana,
                destination: "memo-destination",
                tag: "456",
                label: "Tagged",
            ),
            try makeAddress(
                id: "untagged",
                chainID: ChainID.solana,
                destination: "memo-destination",
                tag: "",
                label: "Untagged",
            ),
        ])
        #expect(try lastUsedAt(addressID: "evm") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "tagged") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "untagged") == nil)
        
        // Snapshots arriving after addresses never move the value back
        let usedAt = cutoff.addingTimeInterval(60)
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.ethereum,
            destination: "0xabcdef0000000000000000000000000000000002",
            tag: "",
            usedAt: usedAt,
        )
        try UserDatabase.current.writeAndReturnError { db in
            try AddressDAO.shared.backfillLastUsedAt(withdrawalSnapshotIDs: ["s1", "s2", "s3", "s5"], db: db)
        }
        #expect(try lastUsedAt(addressID: "evm") == usedAt.toUTCString())
    }
    
    @Test func addressItemsSortedByLastUsedThenUpdated() throws {
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "never-new",
                chainID: ChainID.bitcoin,
                destination: "bc1qnevernew",
                tag: "",
                label: "Never New",
                updatedAt: cutoff.addingTimeInterval(500),
            ),
            try makeAddress(
                id: "never-old",
                chainID: ChainID.bitcoin,
                destination: "bc1qneverold",
                tag: "",
                label: "Never Old",
                updatedAt: cutoff.addingTimeInterval(100),
            ),
            try makeAddress(
                id: "used",
                chainID: ChainID.bitcoin,
                destination: "bc1qused",
                tag: "",
                label: "Used",
                updatedAt: cutoff,
            ),
        ])
        AddressDAO.shared.markAddressUsed(
            chainID: ChainID.bitcoin,
            destination: "bc1qused",
            tag: "",
            usedAt: cutoff.addingTimeInterval(60),
        )
        let ids = AddressDAO.shared.addressItems().map(\.addressId)
        #expect(ids == ["used", "never-new", "never-old"])
    }
    
    private func makeAddress(
        id: String,
        chainID: String,
        destination: String,
        tag: String,
        label: String,
    ) throws -> Address {
        try makeAddress(
            id: id,
            chainID: chainID,
            destination: destination,
            tag: tag,
            label: label,
            updatedAt: cutoff,
        )
    }
    
    private func makeAddress(
        id: String,
        chainID: String,
        destination: String,
        tag: String,
        label: String,
        updatedAt: Date,
    ) throws -> Address {
        let json: [String: String] = [
            "type": "address",
            "address_id": id,
            "chain_id": chainID,
            "asset_id": chainID,
            "destination": destination,
            "label": label,
            "tag": tag,
            "fee": "0",
            "dust": "0",
            "updated_at": updatedAt.toUTCString(),
        ]
        return try JSONDecoder.default.decode(Address.self, from: JSONEncoder.default.encode(json))
    }
    
    private func lastUsedAt(addressID: String) throws -> String? {
        try UserDatabase.current.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT last_used_at FROM addresses WHERE address_id = ?",
                arguments: [addressID]
            )
        }
    }
    
}
