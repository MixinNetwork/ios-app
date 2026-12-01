import Foundation
import Testing
import GRDB
@testable import Mixin
@testable import MixinServices

@Suite(.serialized)
struct AddressLastUsedTests {
    
    private let cutoff = Date(timeIntervalSince1970: 1_780_000_000.15)
    private let dbURL: URL
    
    init() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension("db")
        self.dbURL = url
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
        let wholeSecondBeforeCutoff = Date(timeIntervalSince1970: 1_779_999_999)
        let atCutoff = cutoff.toUTCString()
        let afterCutoff = cutoff.addingTimeInterval(2 * 86400).toUTCString()
        let shortFraction = String(beforeCutoff.toUTCString().dropLast(3)) + "Z"
        let positiveOffset = String(beforeCutoff.addingTimeInterval(3600).toUTCString().dropLast()) + "+01:00"
        let wholeSecond = String(wholeSecondBeforeCutoff.toUTCString().dropLast(5)) + "Z"
        let withdrawals: [(id: String, assetID: String, receiver: String, createdAt: String)] = [
            ("s1", ChainID.ethereum, "0xABCDEF0000000000000000000000000000000002", cutoff.addingTimeInterval(-3600).toUTCString()),
            ("s2", ChainID.ethereum, "0xabcdef0000000000000000000000000000000002", shortFraction),
            ("s3", ChainID.ethereum, "0xabcdef0000000000000000000000000000000002", afterCutoff),
            ("s4", ChainID.solana, "memo-destination:456", positiveOffset),
            ("s5", ChainID.ethereum, "0xabcdef0000000000000000000000000000000002", atCutoff),
            ("s6", ChainID.bitcoin, "bc1qwhole", wholeSecond),
        ]
        try UserDatabase.current.writeAndReturnError { db in
            try makeToken(assetID: ChainID.ethereum, chainID: ChainID.ethereum).save(db)
            try makeToken(assetID: ChainID.solana, chainID: ChainID.solana).save(db)
            try makeToken(assetID: ChainID.bitcoin, chainID: ChainID.bitcoin).save(db)
            for withdrawal in withdrawals {
                let snapshot = SafeSnapshot(
                    id: withdrawal.id,
                    type: .snapshot,
                    assetID: withdrawal.assetID,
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
                    withdrawal: .init(hash: "tx-\(withdrawal.id)", receiver: withdrawal.receiver)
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
            try makeAddress(
                id: "btc-whole",
                chainID: ChainID.bitcoin,
                destination: "bc1qwhole",
                tag: "",
                label: "BTC Whole",
            ),
        ])
        #expect(try lastUsedAt(addressID: "evm") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "tagged") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "untagged") == nil)
        #expect(try lastUsedAt(addressID: "btc-whole") == wholeSecondBeforeCutoff.toUTCString())
        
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
    
    @Test func migrationBackfillsExistingLocalWithdrawals() throws {
        let beforeCutoff = Date(timeIntervalSince1970: 1_780_000_000)
        try UserDatabase.current.writeAndReturnError { db in
            try makeToken(assetID: ChainID.ethereum, chainID: ChainID.ethereum).save(db)
            let address = try makeAddress(
                id: "migrated-evm",
                chainID: ChainID.ethereum,
                destination: "0xAbCdEf0000000000000000000000000000000009",
                tag: "",
                label: "Migrated",
            )
            try address.insert(db)
            let snapshot = SafeSnapshot(
                id: "s-migrated",
                type: .snapshot,
                assetID: ChainID.ethereum,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: beforeCutoff.toUTCString(),
                traceID: nil,
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "h-migrated", receiver: "0xabcdef0000000000000000000000000000000009")
            )
            try snapshot.save(db)
            try db.execute(sql: "ALTER TABLE addresses DROP COLUMN last_used_at")
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'addresses_last_used_at'")
            try db.execute(
                sql: "DELETE FROM properties WHERE key = ?",
                arguments: [PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
            )
        }
        UserDatabase.reloadCurrent(with: try UserDatabase(url: dbURL))
        #expect(try lastUsedAt(addressID: "migrated-evm") == beforeCutoff.toUTCString())
    }
    
    @Test func backfillDefersUncachedTokenAndIsolatesChains() throws {
        let beforeCutoff = cutoff.addingTimeInterval(-600)
        let uncachedAssetID = "erc20-eth-uncached"
        let evmDestination = "0xAbCdEf0000000000000000000000000000000003"
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "eth-addr",
                chainID: ChainID.ethereum,
                destination: evmDestination,
                tag: "",
                label: "ETH",
            ),
            try makeAddress(
                id: "bsc-addr",
                chainID: ChainID.bnbSmartChain,
                destination: evmDestination,
                tag: "",
                label: "BSC",
            ),
        ])
        try UserDatabase.current.writeAndReturnError { db in
            let snapshot = SafeSnapshot(
                id: "s-uncached",
                type: .snapshot,
                assetID: uncachedAssetID,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: beforeCutoff.toUTCString(),
                traceID: nil,
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "h-uncached", receiver: evmDestination.lowercased())
            )
            try snapshot.save(db)
            try AddressDAO.shared.backfillLastUsedAt(withdrawalSnapshotIDs: ["s-uncached"], db: db)
        }
        #expect(try lastUsedAt(addressID: "eth-addr") == nil)
        #expect(try lastUsedAt(addressID: "bsc-addr") == nil)
        #expect(AddressDAO.shared.missingWithdrawalAssetIDsBeforeCutoff() == [uncachedAssetID])
        
        TokenDAO.shared.save(assets: [makeToken(assetID: uncachedAssetID, chainID: ChainID.ethereum)])
        #expect(try lastUsedAt(addressID: "eth-addr") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "bsc-addr") == nil)
        #expect(AddressDAO.shared.missingWithdrawalAssetIDsBeforeCutoff().isEmpty)
    }
    
    @Test func backfillSkipsUnverifiedLocalWithdrawalAndRecoversTagFromSignedRawTransaction() throws {
        let beforeCutoff = cutoff.addingTimeInterval(-600)
        let destination = "rRippleDestination123"
        try UserDatabase.current.writeAndReturnError { db in
            try makeToken(assetID: ChainID.ripple, chainID: ChainID.ripple).save(db)
        }
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "xrp-tagged",
                chainID: ChainID.ripple,
                destination: destination,
                tag: "12345",
                label: "Tagged",
            ),
            try makeAddress(
                id: "xrp-untagged",
                chainID: ChainID.ripple,
                destination: destination,
                tag: "",
                label: "Untagged",
            ),
        ])
        try UserDatabase.current.writeAndReturnError { db in
            let localSnapshot = SafeSnapshot(
                id: "s-local",
                type: .withdrawal,
                assetID: ChainID.ripple,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: beforeCutoff.toUTCString(),
                traceID: "trace-local",
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "", receiver: destination)
            )
            try localSnapshot.save(db)
            try AddressDAO.shared.backfillLastUsedAt(withdrawalSnapshotIDs: ["s-local"], db: db)
        }
        #expect(try lastUsedAt(addressID: "xrp-tagged") == nil)
        #expect(try lastUsedAt(addressID: "xrp-untagged") == nil)
        
        try UserDatabase.current.writeAndReturnError { db in
            let unspent = RawTransaction(
                requestID: "trace-local",
                rawTransaction: "raw",
                receiverID: "\(destination):12345",
                state: .unspent,
                type: .withdrawal,
                createdAt: beforeCutoff.toUTCString()
            )
            try unspent.save(db)
            try AddressDAO.shared.backfillLastUsedAt(withdrawalSnapshotIDs: ["s-local"], db: db)
        }
        #expect(try lastUsedAt(addressID: "xrp-tagged") == nil)
        #expect(try lastUsedAt(addressID: "xrp-untagged") == nil)
        
        try UserDatabase.current.writeAndReturnError { db in
            try db.execute(
                sql: "UPDATE raw_transactions SET state = ? WHERE request_id = ?",
                arguments: [RawTransaction.State.signed.rawValue, "trace-local"]
            )
            try AddressDAO.shared.backfillLastUsedAt(withdrawalSnapshotIDs: ["s-local"], db: db)
        }
        #expect(try lastUsedAt(addressID: "xrp-tagged") == beforeCutoff.toUTCString())
        #expect(try lastUsedAt(addressID: "xrp-untagged") == nil)
    }
    
    @Test func unchangedAddressRefreshSkipsHistoryBackfill() throws {
        let beforeCutoff = cutoff.addingTimeInterval(-600)
        let destination = "0xAbCdEf0000000000000000000000000000000004"
        try UserDatabase.current.writeAndReturnError { db in
            try makeToken(assetID: ChainID.ethereum, chainID: ChainID.ethereum).save(db)
        }
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "a1",
                chainID: ChainID.ethereum,
                destination: destination,
                tag: "",
                label: "Initial",
            ),
        ])
        try UserDatabase.current.writeAndReturnError { db in
            let snapshot = SafeSnapshot(
                id: "s-history",
                type: .snapshot,
                assetID: ChainID.ethereum,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: beforeCutoff.toUTCString(),
                traceID: nil,
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "h-history", receiver: destination.lowercased())
            )
            try snapshot.save(db)
        }
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "a1",
                chainID: ChainID.ethereum,
                destination: destination,
                tag: "",
                label: "Renamed",
            ),
        ])
        let refreshed = try #require(AddressDAO.shared.getAddress(addressId: "a1"))
        #expect(refreshed.label == "Renamed")
        #expect(refreshed.lastUsedAt == nil)
        
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "a2",
                chainID: ChainID.ethereum,
                destination: destination,
                tag: "",
                label: "New Entry",
            ),
        ])
        #expect(try lastUsedAt(addressID: "a2") == beforeCutoff.toUTCString())
        
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "a2",
                chainID: ChainID.ethereum,
                destination: "0x0000000000000000000000000000000000000005",
                tag: "",
                label: "Changed Key",
            ),
        ])
        #expect(try lastUsedAt(addressID: "a2") == nil)
    }
    
    @Test func signRawTransactionsMarksRecoveredWithdrawalUsed() throws {
        let afterCutoff = cutoff.addingTimeInterval(3600)
        let xrpDestination = "rRecoverDestination"
        let evmDestination = "0xAbCdEf0000000000000000000000000000000006"
        try UserDatabase.current.writeAndReturnError { db in
            try makeToken(assetID: ChainID.ripple, chainID: ChainID.ripple).save(db)
            try makeToken(assetID: ChainID.ethereum, chainID: ChainID.ethereum).save(db)
        }
        AddressDAO.shared.insertOrUpdateAddress(addresses: [
            try makeAddress(
                id: "xrp-tagged",
                chainID: ChainID.ripple,
                destination: xrpDestination,
                tag: "999",
                label: "XRP Tagged",
            ),
            try makeAddress(
                id: "xrp-untagged",
                chainID: ChainID.ripple,
                destination: xrpDestination,
                tag: "",
                label: "XRP Untagged",
            ),
            try makeAddress(
                id: "evm-addr",
                chainID: ChainID.ethereum,
                destination: evmDestination,
                tag: "",
                label: "EVM",
            ),
        ])
        try UserDatabase.current.writeAndReturnError { db in
            let xrpSnapshot = SafeSnapshot(
                id: "snap-xrp",
                type: .withdrawal,
                assetID: ChainID.ripple,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: afterCutoff.toUTCString(),
                traceID: "trace-xrp",
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "", receiver: xrpDestination)
            )
            let xrpTrace = Trace(
                traceId: "trace-xrp",
                assetId: ChainID.ripple,
                amount: "1",
                opponentId: nil,
                destination: xrpDestination,
                tag: "999",
                snapshotId: "snap-xrp",
                createdAt: afterCutoff.toUTCString()
            )
            let xrpRaw = RawTransaction(
                requestID: "trace-xrp",
                rawTransaction: "raw",
                receiverID: "\(xrpDestination):999",
                state: .unspent,
                type: .withdrawal,
                createdAt: afterCutoff.toUTCString()
            )
            let transferRaw = RawTransaction(
                requestID: "trace-transfer",
                rawTransaction: "raw",
                receiverID: xrpDestination,
                state: .unspent,
                type: .transfer,
                createdAt: afterCutoff.toUTCString()
            )
            let evmSnapshot = SafeSnapshot(
                id: "snap-evm",
                type: .withdrawal,
                assetID: ChainID.ethereum,
                amount: "-1",
                userID: "",
                opponentID: "",
                memo: "",
                transactionHash: "",
                createdAt: afterCutoff.toUTCString(),
                traceID: "trace-evm",
                confirmations: nil,
                openingBalance: nil,
                closingBalance: nil,
                deposit: nil,
                withdrawal: .init(hash: "", receiver: evmDestination.lowercased())
            )
            let evmRaw = RawTransaction(
                requestID: "trace-evm",
                rawTransaction: "raw",
                receiverID: evmDestination.lowercased(),
                state: .unspent,
                type: .withdrawal,
                createdAt: afterCutoff.toUTCString()
            )
            let feeRaw = RawTransaction(
                requestID: "fee-evm",
                rawTransaction: "raw",
                receiverID: evmDestination.lowercased(),
                state: .unspent,
                type: .fee,
                createdAt: afterCutoff.toUTCString()
            )
            try xrpSnapshot.save(db)
            try xrpTrace.save(db)
            try xrpRaw.save(db)
            try transferRaw.save(db)
            try evmSnapshot.save(db)
            try evmRaw.save(db)
            try feeRaw.save(db)
        }
        RawTransactionDAO.shared.signRawTransactions(requestIDs: ["trace-xrp", "trace-transfer", "trace-evm", "fee-evm"])
        #expect(try lastUsedAt(addressID: "xrp-tagged") != nil)
        #expect(try lastUsedAt(addressID: "xrp-untagged") == nil)
        #expect(try lastUsedAt(addressID: "evm-addr") != nil)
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
    
    private func makeToken(assetID: String, chainID: String) -> MixinToken {
        MixinToken(
            assetID: assetID,
            kernelAssetID: assetID,
            symbol: "SYM",
            name: "Token",
            iconURL: "",
            btcPrice: "0",
            usdPrice: "0",
            chainID: chainID,
            usdChange: "0",
            btcChange: "0",
            dust: "0",
            confirmations: 1,
            assetKey: "",
            precision: 8,
            collectionHash: nil,
            primitiveAssetID: nil
        )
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
