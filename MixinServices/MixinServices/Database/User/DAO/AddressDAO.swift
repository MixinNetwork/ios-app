import Foundation
import GRDB

public final class AddressDAO: UserDatabaseDAO {
    
    public static let shared = AddressDAO()
    public static let addressDidChangeNotification = NSNotification.Name("one.mixin.services.AddressDAO.addressDidChange")
    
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
        db.write { db in
            for address in addresses {
                if try address.exists(db) {
                    try address.update(db, columns: columns)
                } else {
                    try address.insert(db)
                }
            }
            _ = try backfillLastUsedAt(addresses: addresses, withdrawalCondition: nil, db: db)
            db.afterNextTransaction { _ in
                NotificationCenter.default.post(onMainThread: Self.addressDidChangeNotification, object: self)
            }
        }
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
    
    public func backfillLastUsedAt(withdrawalSnapshotIDs ids: [String], db: GRDB.Database) throws {
        guard !ids.isEmpty else {
            return
        }
        let addresses = try Address.fetchAll(db)
        let isChanged = try backfillLastUsedAt(
            addresses: addresses,
            withdrawalCondition: "s.snapshot_id IN \(ids)",
            db: db
        )
        if isChanged {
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
    
    // Privacy wallet withdrawals before the cutoff are history synced from server,
    // later ones are recorded by `markAddressUsed` when sent from this device.
    // Idempotent and only increases, so addresses and snapshots may arrive in any order.
    private func backfillLastUsedAt(
        addresses: [Address],
        withdrawalCondition: GRDB.SQL?,
        db: GRDB.Database,
    ) throws -> Bool {
        let cutoffString = try String.fetchOne(
            db,
            sql: "SELECT value FROM properties WHERE key = ?",
            arguments: [PropertiesDAO.Key.addressLastUsedCutoff.rawValue]
        )
        guard
            !addresses.isEmpty,
            let cutoffString,
            let cutoff = DateFormatter.iso8601Full.date(from: cutoffString)
        else {
            return false
        }
        // Keep the text index usable even for timestamps with an RFC 3339 offset.
        let cutoffUpperBound = cutoff.addingTimeInterval(24 * 60 * 60).toUTCString()
        var query: GRDB.SQL = """
        SELECT s.created_at, s.withdrawal, t.chain_id AS token_chain_id
        FROM safe_snapshots s
            LEFT JOIN tokens t ON s.asset_id = t.asset_id
        WHERE s.withdrawal IS NOT NULL AND s.created_at < \(cutoffUpperBound)
        """
        if let withdrawalCondition {
            query.append(literal: " AND \(withdrawalCondition)")
        }
        let (sql, arguments) = try query.build(db)
        var lastUsedDates: [String: Date] = [:]
        let withdrawalDecoder = SafeSnapshot.databaseJSONDecoder(for: SafeSnapshot.CodingKeys.withdrawal.rawValue)
        let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        while let row = try rows.next() {
            guard
                let createdAt = DateFormatter.iso8601Full.date(from: row["created_at"]),
                createdAt < cutoff
            else {
                continue
            }
            guard let withdrawal = try withdrawalDecoder.decode(SafeSnapshot.Withdrawal?.self, from: row["withdrawal"]) else {
                continue
            }
            let receiver = withdrawal.receiver
            // Snapshots of uncached tokens have no chain to compare, match them by receiver only
            let chainID: String? = row["token_chain_id"]
            for address in addresses where chainID == nil || chainID == address.chainId {
                // Receivers of tagged withdrawals are formatted as `destination:tag`
                let tagSuffix = address.tag.isEmpty ? "" : ":" + address.tag
                guard receiver.hasSuffix(tagSuffix) else {
                    continue
                }
                let destination = receiver.dropLast(tagSuffix.count)
                let matches = if ChainID.evmChainIDs.contains(address.chainId) {
                    destination.lowercased() == address.destination.lowercased()
                } else {
                    destination == address.destination
                }
                if matches, createdAt > lastUsedDates[address.addressId] ?? .distantPast {
                    lastUsedDates[address.addressId] = createdAt
                }
            }
        }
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
