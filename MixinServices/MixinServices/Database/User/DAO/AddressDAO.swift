import Foundation
import GRDB

public final class AddressDAO: UserDatabaseDAO {
    
    public static let shared = AddressDAO()
    public static let addressDidChangeNotification = NSNotification.Name("one.mixin.services.AddressDAO.addressDidChange")
    
    private static let iso8601FractionalFormatStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let iso8601FormatStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
    private static let withdrawalSnapshotTypes = [
        SafeSnapshot.SnapshotType.snapshot.rawValue,
        SafeSnapshot.SnapshotType.transaction.rawValue,
        SafeSnapshot.SnapshotType.withdrawal.rawValue,
    ]
    
    private let addressItemSQL = """
        SELECT a.*, t.icon_url AS token_icon_url, c.icon_url AS token_chain_icon_url
        FROM addresses a
            LEFT JOIN tokens t ON a.asset_id = t.asset_id
            LEFT JOIN chains c ON t.chain_id = c.chain_id
        
    """
    
    public func getAddress(addressId: String) -> Address? {
        db.select(where: Address.column(of: .addressId) == addressId)
    }
    
    public func address(chainID: String, destination: String, tag: String) -> Address? {
        db.select(
            with: "SELECT * FROM addresses WHERE chain_id = ? AND destination = ? AND tag = ?",
            arguments: [chainID, destination, tag]
        )
    }
    
    public func getAddresses(chainId: String) -> [Address] {
        db.select(where: Address.column(of: .chainId) == chainId,
                  order: [Address.column(of: .updatedAt).desc])
    }
    
    public func addressItem(id: String) -> AddressItem? {
        db.select(with: addressItemSQL + "WHERE a.address_id = ?\nORDER BY a.updated_at DESC", arguments: [id])
    }
    
    public func addressItems() -> [AddressItem] {
        db.select(with: addressItemSQL + "ORDER BY a.last_used_at IS NULL, a.last_used_at DESC, a.updated_at DESC")
    }
    
    public func label(chainID: String, address: String) -> String? {
        db.select(
            with: "SELECT label FROM addresses WHERE chain_id = ? AND destination = ?",
            arguments: [chainID, address]
        )
    }
    
    public func insertOrUpdateAddress(addresses: [Address]) {
        guard !addresses.isEmpty else {
            return
        }
        // Server payloads never carry the local last used time, keep it when updating
        let columns = Address.CodingKeys.allCases.filter { key in
            key != .lastUsedAt
        }.map(\.rawValue)
        var addressesNeedingBackfillByID: [String: Address] = [:]
        let didWrite = db.write { db in
            let ids = addresses.map(\.addressId)
            let existingQuery: GRDB.SQL = """
            SELECT address_id, chain_id, destination, COALESCE(tag, '') AS tag
            FROM addresses
            WHERE address_id IN \(ids)
            """
            let (sql, arguments) = try existingQuery.build(db)
            var existingKeys: [String: (chainID: String, destination: String, tag: String)] = [:]
            for row in try Row.fetchAll(db, sql: sql, arguments: arguments) {
                let addressID: String = row["address_id"]
                existingKeys[addressID] = (row["chain_id"], row["destination"], row["tag"])
            }
            for address in addresses {
                if let existing = existingKeys[address.addressId] {
                    let isSameDestination = if ChainID.evmChainIDs.contains(address.chainId) {
                        existing.destination.lowercased() == address.destination.lowercased()
                    } else {
                        existing.destination == address.destination
                    }
                    let isSameKey = existing.chainID == address.chainId
                        && existing.tag == address.tag
                        && isSameDestination
                    if isSameKey {
                        try address.update(db, columns: columns)
                    } else {
                        try address.update(db)
                        addressesNeedingBackfillByID[address.addressId] = address
                    }
                } else {
                    try address.insert(db)
                    addressesNeedingBackfillByID[address.addressId] = address
                }
                existingKeys[address.addressId] = (address.chainId, address.destination, address.tag)
            }
        }
        guard didWrite else {
            return
        }
        let addressesNeedingBackfill = Array(addressesNeedingBackfillByID.values)
        if !addressesNeedingBackfill.isEmpty {
            let dates = try? db.read { db in
                try Self.lastUsedDates(for: addressesNeedingBackfill, withdrawalCondition: nil, db: db)
            }
            if let dates, !dates.isEmpty {
                db.write { db in
                    for (addressID, date) in dates {
                        guard let address = addressesNeedingBackfillByID[addressID] else {
                            continue
                        }
                        let usedAt = date.toUTCString()
                        try db.execute(
                            sql: """
                            UPDATE addresses
                            SET last_used_at = ?
                            WHERE address_id = ?
                                AND chain_id = ?
                                AND destination = ?
                                AND COALESCE(tag, '') = ?
                                AND (last_used_at IS NULL OR last_used_at < ?)
                            """,
                            arguments: [usedAt, addressID, address.chainId, address.destination, address.tag, usedAt]
                        )
                    }
                }
            }
        }
        NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
    }
    
    // Only increases, matches EVM destinations case-insensitively and tags exactly
    public func markAddressUsed(
        chainID: String,
        destination: String,
        tag: String,
        usedAt: Date,
    ) {
        let usedAt = usedAt.toUTCString()
        let destinationCondition = if ChainID.evmChainIDs.contains(chainID) {
            "destination = ? COLLATE NOCASE"
        } else {
            "destination = ?"
        }
        let sql = """
        UPDATE addresses SET last_used_at = ?
        WHERE chain_id = ? AND \(destinationCondition) AND COALESCE(tag, '') = ?
            AND (last_used_at IS NULL OR last_used_at < ?)
        """
        db.write { db in
            try db.execute(sql: sql, arguments: [usedAt, chainID, destination, tag, usedAt])
            if db.changesCount > 0 {
                db.afterNextTransaction { _ in
                    NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
                }
            }
        }
    }
    
    public func missingWithdrawalAssetIDsBeforeCutoff() -> [String] {
        try! db.read { db in
            let cutoffString = try String.fetchOne(
                db,
                sql: "SELECT value FROM properties WHERE key = ?",
                arguments: [PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
            )
            guard
                let cutoffString,
                let cutoff = Self.parseISO8601Date(cutoffString),
                try Address.fetchCount(db) > 0
            else {
                return []
            }
            // Keep the text index usable even for timestamps with an RFC 3339 offset.
            let cutoffUpperBound = cutoff.addingTimeInterval(24 * 60 * 60).toUTCString()
            let query: GRDB.SQL = """
            SELECT DISTINCT s.asset_id, s.created_at
            FROM safe_snapshots s
                LEFT JOIN tokens t ON s.asset_id = t.asset_id
                LEFT JOIN raw_transactions rt
                    ON s.type = \(SafeSnapshot.SnapshotType.withdrawal.rawValue)
                    AND rt.request_id = s.trace_id
                    AND rt.type = \(RawTransaction.TransactionType.withdrawal.rawValue)
                    AND rt.state = \(RawTransaction.State.signed.rawValue)
            WHERE s.type IN \(Self.withdrawalSnapshotTypes)
                AND s.withdrawal IS NOT NULL
                AND s.created_at < \(cutoffUpperBound)
                AND t.asset_id IS NULL
                AND (
                    (
                        s.type = \(SafeSnapshot.SnapshotType.withdrawal.rawValue)
                        AND rt.receiver_id IS NOT NULL
                        AND rt.receiver_id != ''
                    )
                    OR (
                        s.type != \(SafeSnapshot.SnapshotType.withdrawal.rawValue)
                        AND CASE
                            WHEN json_valid(s.withdrawal) THEN
                                CASE
                                    WHEN json_type(s.withdrawal, '$.receiver') = 'text' THEN
                                        json_extract(s.withdrawal, '$.receiver') != ''
                                    ELSE 0
                                END
                            ELSE 0
                        END
                    )
                )
            """
            let (sql, arguments) = try query.build(db)
            var assetIDs: Set<String> = []
            let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
            while let row = try rows.next() {
                let assetID: String = row["asset_id"]
                if assetIDs.contains(assetID) {
                    continue
                }
                guard
                    let createdAt = Self.parseISO8601Date(row["created_at"]),
                    createdAt < cutoff
                else {
                    continue
                }
                assetIDs.insert(assetID)
            }
            return Array(assetIDs)
        }
    }
    
    public func backfillLastUsedAt(withdrawalSnapshotIDs ids: [String], db: GRDB.Database) throws {
        guard !ids.isEmpty else {
            return
        }
        let addresses = try Address.fetchAll(db)
        let dates = try Self.lastUsedDates(
            for: addresses,
            withdrawalCondition: "s.snapshot_id IN \(ids)",
            db: db
        )
        if try Self.apply(lastUsedDates: dates, db: db) {
            db.afterNextTransaction { _ in
                NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
            }
        }
    }
    
    public func deleteAddress(addressId: String) {
        db.delete(Address.self, where: Address.column(of: .addressId) == addressId) { _ in
            NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
        }
    }
    
    static func backfillLastUsedAt(db: GRDB.Database) throws {
        let addresses = try Address.fetchAll(db)
        let dates = try lastUsedDates(for: addresses, withdrawalCondition: nil, db: db)
        _ = try apply(lastUsedDates: dates, db: db)
    }
    
    func backfillLastUsedAt(assetIDs: [String]) {
        guard !assetIDs.isEmpty else {
            return
        }
        let dates = try? db.read { db in
            let addresses = try Address.fetchAll(db)
            return try Self.lastUsedDates(
                for: addresses,
                withdrawalCondition: "s.asset_id IN \(assetIDs)",
                db: db
            )
        }
        guard let dates, !dates.isEmpty else {
            return
        }
        db.write { db in
            if try Self.apply(lastUsedDates: dates, db: db) {
                db.afterNextTransaction { _ in
                    NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
                }
            }
        }
    }
    
    func markWithdrawalAddressesUsed(requestIDs: [String], usedAt: Date, db: GRDB.Database) throws {
        guard !requestIDs.isEmpty else {
            return
        }
        let query: GRDB.SQL = """
        SELECT request_id, receiver_id
        FROM raw_transactions
        WHERE request_id IN \(requestIDs)
            AND type = \(RawTransaction.TransactionType.withdrawal.rawValue)
        """
        let (sql, arguments) = try query.build(db)
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        guard !rows.isEmpty else {
            return
        }
        let usedAtString = usedAt.toUTCString()
        var isChanged = false
        for row in rows {
            let traceID: String = row["request_id"]
            let receiver: String = row["receiver_id"]
            var chainID: String?
            if let snapshotID = try String.fetchOne(
                db,
                sql: "SELECT snapshot_id FROM traces WHERE trace_id = ?",
                arguments: [traceID]
            ) {
                chainID = try String.fetchOne(
                    db,
                    sql: """
                    SELECT t.chain_id
                    FROM safe_snapshots s
                        INNER JOIN tokens t ON t.asset_id = s.asset_id
                    WHERE s.snapshot_id = ? AND s.withdrawal IS NOT NULL
                    """,
                    arguments: [snapshotID]
                )
            }
            if chainID == nil {
                chainID = try String.fetchOne(
                    db,
                    sql: """
                    SELECT t.chain_id
                    FROM safe_snapshots s
                        INNER JOIN tokens t ON t.asset_id = s.asset_id
                    WHERE s.trace_id = ? AND s.withdrawal IS NOT NULL
                    LIMIT 1
                    """,
                    arguments: [traceID]
                )
            }
            guard let chainID else {
                continue
            }
            let addresses = try Address.fetchAll(
                db,
                sql: "SELECT * FROM addresses WHERE chain_id = ?",
                arguments: [chainID]
            )
            let isEVMChain = ChainID.evmChainIDs.contains(chainID)
            let lowercasedReceiver = receiver.lowercased()
            for address in addresses {
                let matches: Bool
                if isEVMChain {
                    if address.tag.isEmpty {
                        matches = lowercasedReceiver == address.destination.lowercased()
                    } else {
                        let tagSuffix = ":" + address.tag
                        matches = receiver.hasSuffix(tagSuffix)
                            && receiver.dropLast(tagSuffix.count).lowercased() == address.destination.lowercased()
                    }
                } else {
                    matches = receiver == Address.fullRepresentation(destination: address.destination, tag: address.tag)
                }
                guard matches else {
                    continue
                }
                try db.execute(
                    sql: """
                    UPDATE addresses
                    SET last_used_at = ?
                    WHERE address_id = ?
                        AND (last_used_at IS NULL OR last_used_at < ?)
                    """,
                    arguments: [usedAtString, address.addressId, usedAtString]
                )
                isChanged = isChanged || db.changesCount > 0
            }
        }
        if isChanged {
            db.afterNextTransaction { _ in
                NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
            }
        }
    }
    
    private static func parseISO8601Date(_ string: String) -> Date? {
        (try? iso8601FractionalFormatStyle.parse(string)) ?? (try? iso8601FormatStyle.parse(string))
    }
    
    // Privacy wallet withdrawals before the cutoff are history synced from server,
    // later ones are recorded by `markAddressUsed` or `markWithdrawalAddressesUsed` when sent from this device.
    // Idempotent and only increases, so addresses, snapshots, and tokens may arrive in any order.
    private static func lastUsedDates(
        for addresses: [Address],
        withdrawalCondition: GRDB.SQL?,
        db: GRDB.Database,
    ) throws -> [String: Date] {
        let cutoffString = try String.fetchOne(
            db,
            sql: "SELECT value FROM properties WHERE key = ?",
            arguments: [PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
        )
        guard
            !addresses.isEmpty,
            let cutoffString,
            let cutoff = parseISO8601Date(cutoffString)
        else {
            return [:]
        }
        var chainIDs: Set<String> = []
        var nonEVMLookup: [String: [String: [String]]] = [:]
        var evmUntaggedLookup: [String: [String: [String]]] = [:]
        var evmTaggedAddresses: [String: [(addressID: String, lowercasedDestination: String, tagSuffix: String)]] = [:]
        for address in addresses {
            chainIDs.insert(address.chainId)
            if ChainID.evmChainIDs.contains(address.chainId) {
                let lowercasedDestination = address.destination.lowercased()
                if address.tag.isEmpty {
                    evmUntaggedLookup[address.chainId, default: [:]][lowercasedDestination, default: []].append(address.addressId)
                } else {
                    evmTaggedAddresses[address.chainId, default: []].append((
                        addressID: address.addressId,
                        lowercasedDestination: lowercasedDestination,
                        tagSuffix: ":" + address.tag
                    ))
                }
            } else {
                let full = Address.fullRepresentation(destination: address.destination, tag: address.tag)
                nonEVMLookup[address.chainId, default: [:]][full, default: []].append(address.addressId)
            }
        }
        // Keep the text index usable even for timestamps with an RFC 3339 offset.
        let cutoffUpperBound = cutoff.addingTimeInterval(24 * 60 * 60).toUTCString()
        var query: GRDB.SQL = """
        SELECT
            s.created_at,
            t.chain_id AS token_chain_id,
            CASE
                WHEN s.type = \(SafeSnapshot.SnapshotType.withdrawal.rawValue) THEN rt.receiver_id
                WHEN json_valid(s.withdrawal) THEN
                    CASE
                        WHEN json_type(s.withdrawal, '$.receiver') = 'text' THEN json_extract(s.withdrawal, '$.receiver')
                        ELSE NULL
                    END
                ELSE NULL
            END AS effective_receiver
        FROM safe_snapshots s
            INNER JOIN tokens t ON s.asset_id = t.asset_id
            LEFT JOIN raw_transactions rt
                ON s.type = \(SafeSnapshot.SnapshotType.withdrawal.rawValue)
                AND rt.request_id = s.trace_id
                AND rt.type = \(RawTransaction.TransactionType.withdrawal.rawValue)
                AND rt.state = \(RawTransaction.State.signed.rawValue)
        WHERE s.type IN \(withdrawalSnapshotTypes)
            AND s.withdrawal IS NOT NULL
            AND s.created_at < \(cutoffUpperBound)
            AND t.chain_id IN \(Array(chainIDs))
        """
        if let withdrawalCondition {
            query.append(literal: "\n    AND (\(withdrawalCondition))")
        }
        let (sql, arguments) = try query.build(db)
        var lastUsedDates: [String: Date] = [:]
        let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        while let row = try rows.next() {
            guard
                let receiver: String = row["effective_receiver"],
                !receiver.isEmpty
            else {
                continue
            }
            let chainID: String = row["token_chain_id"]
            var matchedAddressIDs: [String] = []
            if ChainID.evmChainIDs.contains(chainID) {
                if let untagged = evmUntaggedLookup[chainID]?[receiver.lowercased()] {
                    matchedAddressIDs.append(contentsOf: untagged)
                }
                if let taggedCandidates = evmTaggedAddresses[chainID] {
                    for candidate in taggedCandidates where receiver.hasSuffix(candidate.tagSuffix) {
                        let destination = receiver.dropLast(candidate.tagSuffix.count)
                        if destination.lowercased() == candidate.lowercasedDestination {
                            matchedAddressIDs.append(candidate.addressID)
                        }
                    }
                }
            } else if let matched = nonEVMLookup[chainID]?[receiver] {
                matchedAddressIDs.append(contentsOf: matched)
            }
            guard
                !matchedAddressIDs.isEmpty,
                let createdAt = parseISO8601Date(row["created_at"]),
                createdAt < cutoff
            else {
                continue
            }
            for addressID in matchedAddressIDs where createdAt > lastUsedDates[addressID] ?? .distantPast {
                lastUsedDates[addressID] = createdAt
            }
        }
        return lastUsedDates
    }
    
    private static func apply(lastUsedDates: [String: Date], db: GRDB.Database) throws -> Bool {
        var isChanged = false
        for (addressID, date) in lastUsedDates {
            let usedAt = date.toUTCString()
            try db.execute(
                sql: "UPDATE addresses SET last_used_at = ? WHERE address_id = ? AND (last_used_at IS NULL OR last_used_at < ?)",
                arguments: [usedAt, addressID, usedAt]
            )
            isChanged = isChanged || db.changesCount > 0
        }
        return isChanged
    }
    
}
